classdef Engine < handle
    % stimgen.calibration.Engine
    % Core calibration engine: SPL-to-voltage lookup table generator.
    %
    % Orchestrates reference measurement, tone and click sweeps, and provides
    % compute_adjusted_voltage() for real-time stimulus scaling. An optional
    % equalization filter can be designed as a post-calibration step.
    %
    % Uses a unified SPL/voltage model for both tones and clicks: peak
    % measurements are converted to RMS equivalent before computing dB SPL.
    % All calibration runs are atomic - a failure aborts the run and no
    % partial data is retained. calibrate_tones/calibrate_clicks/
    % calibrate_swept_sine poll cancel() between measurements and abort the
    % same way when it has been called.
    %
    % CalibrationData is empty ([]) until a successful run completes.
    % After a successful run it is a struct with fields:
    %   tone             - struct: frequency, measurement, spl_db, voltage (Nx1); normative_db;
    %                      metrics sub-struct
    %   click            - struct: duration, measurement, spl_db, voltage (Nx1); normative_db;
    %                      metrics sub-struct
    %   swept_sine       - struct: frequency, measurement, spl_db, voltage (Nx1); normative_db;
    %                      metrics sub-struct.
    %                      normative_db is the level (dB SPL) the voltage
    %                      column produces: NormativeValue when the sweep
    %                      committed the table. compute_adjusted_voltage
    %                      scales from it, never from the live NormativeValue,
    %                      so changing that setting afterwards moves only the
    %                      next sweep. See lut_normative_db.
    %                      Its metrics also carry a full acoustic characterization
    %                      derived from the deconvolved impulse response: phase and
    %                      group delay (with the minimum-phase/excess split),
    %                      reflection arrival times and levels, reverberation time
    %                      per octave band, clarity/definition, and time-gated
    %                      harmonic distortion. See
    %                      documentation/stimgen_SweptSineCalibration.md
    %                      Each of tone/click/swept_sine may also carry a
    %                      refinement sub-struct once refine_tones/refine_clicks
    %                      has iteratively corrected it against measured levels;
    %                      the next sweep of that table replaces both together.
    %   filter           - digitalFilter | [] (populated by design_filter)
    %   filterGrpDelay   - int (group delay samples; 0 until design_filter runs)
    %   filterSource     - "tone" | "swept_sine" (which LUT the filter came from)
    %   filterDesign     - struct of the design options and the achieved
    %                      correction span, so a saved filter records how it
    %                      was made (see design_filter)
    %   filterTest       - struct recording a test_filter verification run
    %   toneTest         - struct recording a test_tones verification run, so
    %                      a saved calibration carries the evidence that its
    %                      tone LUT reproduces the levels it promises
    %   clickTest        - struct recording a test_clicks verification run,
    %                      the same evidence for the click LUT
    %   shapedFilter     - struct recording a fit_shaped_filter run: an FIR
    %                      fitted in a closed loop so the measured response
    %                      follows a low-pass, high-pass or band-pass target,
    %                      with the target, the limits it ran under and how
    %                      well it matched. Separate from filter, which it
    %                      never modifies
    %   background       - struct recording a measure_background capture: the
    %                      noise floor, in band levels and tonal components,
    %                      that the rest of the tables were measured over
    %
    % Usage:
    %   adapter = stimgen.calibration.WindowsSoundCardAdapter();
    %   eng = stimgen.calibration.Engine(adapter);
    %   eng.set_configuration(ReferenceFrequency=1000);  % parameters are
    %                                    % SetAccess = protected; use this
    %   eng.calibrate_reference();      % records an acoustic calibrator held
    %                                   % on the mic; nothing is played
    %   eng.calibrate_tones([], 3);     % 3 passes over the burst train
    %   eng.calibrate_clicks([], 3);
    %   eng.refine_tones();             % optional: test-and-correct at the
    %   eng.refine_clicks();            % LUT's own points until levels land
    %                                   % within tolerance (default 1 dB)
    %   eng.design_filter();            % optional; see design_filter for
    %                                   % length/interpolation/smoothing options
    %   eng.set_configuration(Notes="Rig B, ES1 at 10 cm on axis");
    %   eng.describe();                 % what was measured, and how well
    %   eng.save('my_cal.esgc');
    %
    %   % offline use (no adapter needed):
    %   eng = stimgen.calibration.Engine.load('my_cal.esgc');
    %   v   = eng.compute_adjusted_voltage("tone", 4000, 70);
    %
    % While a run is in progress the engine broadcasts a LiveUpdate event
    % carrying a stimgen.calibration.LiveUpdate payload for every measurement,
    % gated by ShowLivePlots. stimgen.calibration.LiveMonitor renders that
    % stream; a host application can listen to it instead to log or forward
    % progress. Nothing in this class draws.
    %
    % See also: stimgen.calibration.HwAdapter,
    %           stimgen.calibration.WindowsSoundCardAdapter,
    %           stimgen.calibration.LiveMonitor, stimgen.calibration.LiveUpdate,
    %           documentation/stimgen_calibration.md

    properties (Constant)
        % Schema version to_struct writes into a .esgc (see to_struct for what
        % each version changed). Tests and the calibration batch layer read it
        % here rather than hard-coding the number.
        SchemaVersion = 5

        % 0 dB SPL, in pascals. The reference every level in this package is
        % measured against, and the only constant in the conversion from
        % volts to dB SPL.
        %
        % This is NOT ReferenceLevel. ReferenceLevel is a property of the
        % acoustic calibrator on the bench -- 94 dB on one, 114 dB on
        % another -- and it belongs in the measurement of MicSensitivity,
        % where calibrate_reference uses it. It is not part of the scale.
        % Treating it as though it were is exactly the error that made a
        % 114 dB calibrator report every level 20 dB high; see
        % volts_to_spl.
        ReferencePressurePa = 20e-6

        % rms, in volts, of the waveform one volt of LUT voltage stands for.
        %
        % Every tone/swept-sine table voltage is the PEAK of a sine:
        % calibrate_tones plays ExcitationVoltage times a unit-amplitude tone,
        % measures the rms that comes back, and solves for the drive that
        % gives the table's normative_db. A Tone scaled to that voltage
        % (absmax normalization) therefore carries V/sqrt(2) rms. A stimulus
        % normalized to its rms has to carry the same V/sqrt(2) to play at
        % the same rms dB SPL; scaling it to V put it 3.01 dB high.
        % apply_calibration, SoundFile and filter_level_reference all read
        % this constant; nothing else should restate it.
        LutRmsPerVolt = 1/sqrt(2)
    end

    % --- Persistent calibration parameters ---
    properties (SetAccess = protected, SetObservable, AbortSet)
        MicSensitivity      (1,1) double {mustBePositive,mustBeFinite}      = 1     % V/Pa
        % Output level of the acoustic calibrator used by calibrate_reference,
        % in dB SPL -- 94 on a B&K 4231 at its low setting, 114 at its high
        % one. Read ONLY there, to turn the recorded volts into a sensitivity
        % in V/Pa. It is not an offset in the dB SPL scale and must never be
        % added to one; ReferencePressurePa is what defines that scale.
        ReferenceLevel      (1,1) double {mustBePositive,mustBeFinite}      = 94    % dB SPL
        ReferenceFrequency  (1,1) double {mustBePositive,mustBeFinite}      = 1000  % Hz
        NormativeValue      (1,1) double {mustBePositive,mustBeFinite}      = 80    % dB SPL
        ExcitationVoltage   (1,1) double {mustBePositive}                   = 1     % V (<=10)
        MaxOutputVoltage    (1,1) double {mustBePositive,mustBeFinite}      = 10    % V full scale
        % Hardware gain settings, recorded for the log and nothing else.
        % Neither enters any calculation here: a calibration measures the
        % chain as it was configured, so these settings are already inside
        % every voltage and level in the tables, and applying them again
        % would double-count them. They exist so a saved calibration states
        % which knob positions produced it -- the one thing a table cannot
        % be checked against afterwards. Both default to 0 dB, the neutral
        % setting, which is also what a calibration saved before these
        % fields existed restores as.
        AdcGain             (1,1) double {mustBeReal,mustBeFinite}          = 0     % dB, input stage
        DacAttenuation      (1,1) double {mustBeReal,mustBeFinite}          = 0     % dB, output stage
        % AC-couple every acquired record before it is analyzed: a zero-phase
        % high-pass at AcCoupleFrequency. A DC offset on the input stage adds
        % to the RMS, biases the cross-correlation that segments a burst
        % train, and puts a spike at 0 Hz that leaks into the lowest analysis
        % bins; slow baseline drift does all three while averaging to nearly
        % nothing, so a filter catches what subtracting a mean cannot. Off by
        % default so a rig's existing numbers do not change underneath it.
        AcCoupleResponse    (1,1) logical                                   = false
        % Corner of that high-pass, in Hz. Well below anything a calibration
        % measures, but above the drift and mains-adjacent rumble it is there
        % to block.
        AcCoupleFrequency   (1,1) double {mustBePositive,mustBeFinite}      = 20    % Hz
        % Per-edge rise/fall (onset/offset ramp) time applied to every tone
        % burst this class plays: calibrate_tones, test_tones (and therefore
        % refine_tones), and the burst the conduction-delay probe is embedded
        % ahead of. build_tone_sequence_ hands twice this value to the
        % excitation Tone's WindowDuration -- a raised-cosine (cos^2) window
        % split evenly across onset and offset -- clamped so the two ramps
        % never overlap on a very short burst. Longer suppresses broadband
        % click transients at the burst edges at the cost of less steady-state
        % signal to average over; shorter recovers signal on very short
        % bursts. The default is the fixed 5 ms edge this class used before
        % the setting existed.
        ToneRampDuration    (1,1) double {mustBePositive,mustBeFinite}      = 0.005 % s, per edge
        % Air temperature in the test space, in degrees Celsius. It sets
        % SpeedOfSound, and through it every distance this class derives from
        % a time of flight: the air path a conduction delay implies and the
        % path difference of each reflection in a swept-sine impulse
        % response. Nothing about a level depends on it. The default is the
        % 20 C the fixed 343 m/s stood for before it was settable, so a rig
        % that never sets it keeps the numbers it always reported.
        AmbientTemperature  (1,1) double {mustBeFinite, ...
            mustBeGreaterThan(AmbientTemperature, -273.15)}                 = 20    % deg C
        % Analysis window every spectral estimator here applies to a record,
        % and the transform length it runs over. "auto" and 0 leave each
        % estimator with the choice it makes for itself -- flat top over the
        % next power of two for the single-record periodograms that measure a
        % level, Hann for the Welch averages that measure a noise floor -- so
        % the defaults are the behavior these settings were added underneath.
        % Naming a window applies it to all of them, and a nonzero length
        % raises their transform length without ever lowering it. Both change
        % what the next measurement reports; nothing already measured moves.
        % See stimgen.calibration.SpectralOptions for what each window trades.
        SpectralWindow      (1,1) string {mustBeMember(SpectralWindow, ...
            ["auto", "flattop", "hann", "hamming", "blackman", ...
             "blackmanharris", "rectangular"])}                            = "auto"
        SpectralFftLength   (1,1) double {mustBeNonnegative,mustBeInteger,mustBeFinite} = 0
        ShowLivePlots       (1,1) logical                                   = false
        % Which LUT serves "tone" lookups (and the "filter" lookups anchored to
        % them). "swept_sine" overrides any direct tone calibration whenever
        % swept sine data exists, falling back to the tone LUT when it does not.
        % Both LUTs stay stored either way; this only redirects the lookup.
        ToneLutSource       (1,1) string {mustBeMember(ToneLutSource, ["tone", "swept_sine"])} = "tone"
        % Whatever the operator wants recorded about this calibration in
        % their own words: which speaker and microphone, where they stood,
        % what was wrong with the rig that day. Free text, multi-line,
        % never parsed. Saved into the .esgc and restored with it, because
        % everything else in the file describes the measurement and nothing
        % describes what was measured -- a table cannot say which speaker
        % produced it. describe() prints it alongside the tables.
        Notes               (1,1) string {mustBeNonmissing}                 = ""
        CalibrationTimestamp (1,1) datetime = datetime("")
        % True when MicSensitivity is a real sensitivity rather than the
        % 1 V/Pa placeholder every engine starts with: calibrate_reference
        % measured it, set_configuration was handed a different value (a
        % datasheet figure, a sensitivity measured elsewhere), or restore()
        % read it from a calibration where it was known. MicSensitivity is
        % validated positive and finite, so it can never itself say "not
        % measured"; without this flag a level read on a fresh engine is off
        % by 20*log10(1/trueSensitivity) and looks like a calibration fault.
        % known_mic_sensitivity() is the read that respects it.
        MicSensitivityKnown (1,1) logical = false
        % How MicSensitivity was obtained: "calibrator" (calibrate_reference
        % measured it), "manual" (set_configuration was handed a different
        % value, so it is a datasheet or other external figure -- which must
        % then be the effective chain sensitivity, preamplifier included), or
        % "unknown" (the 1 V/Pa placeholder, or a calibration saved before this
        % field existed). MicSensitivityKnown cannot tell the first two apart.
        MicSensitivitySource (1,1) string {mustBeMember(MicSensitivitySource, ...
            ["calibrator", "manual", "unknown"])} = "unknown"
        % Sample rate, Hz, the tables were measured at: the adapter's rate at
        % the moment tone, click or swept-sine data was committed. NaN for a
        % calibration with no such measurement and for files saved before
        % schema 4. A copy embedded in a bank has Fs = 0 (no adapter), so
        % this is the only place the rate survives.
        MeasurementSampleRate (1,1) double = NaN
        % stimgen.util.version_info() record of the code that took the
        % measurement, stamped where the tables are committed (not at save,
        % so re-saving old data does not claim a newer version). [] for a
        % file saved before schema 4.
        MeasuredWith = []
    end

    events
        % Broadcast per measurement while ShowLivePlots is true. Event data is
        % a stimgen.calibration.LiveUpdate.
        LiveUpdate
    end

    % --- Calibration results and transient signals ---
    properties (SetAccess = protected)
        CalibrationData = []    % struct (see class doc) or [] if uncalibrated
        % Schema version of the file or struct restore() last read; NaN for an
        % engine that was never restored. Session state, never saved: a file
        % written by a newer stimgen than this one reports its own number
        % here, so a caller can tell that unknown fields were dropped.
        LoadedSchemaVersion (1,1) double = NaN
        % Count of assignments to CalibrationData, bumped by its set method.
        % Lets a host tell "a run changed the calibration" from "a run left it
        % alone" without comparing two struct trees -- CalibrationGui marks a
        % calibration unsaved by it. Session state; never saved.
        DataRevision (1,1) double = 0
        Adapter                 % stimgen.calibration.HwAdapter | []
        ExcitationSignal (1,:) double = []
        ResponseSignal   (1,:) double = []
        ResponseTHD      (1,1) double = nan

        % [first last] samples of ResponseSignal that belong to a
        % conduction-delay probe embedded in the record rather than to the
        % stimulus being measured; [] when the record carries none. Set by
        % calibrate_tones/test_tones once each record's delay is known, and
        % cleared by every other assignment to ResponseSignal (see its set
        % method), so it can never describe a record it was not measured on.
        % A renderer scales to the samples outside it: the probe plays at
        % the excitation voltage and can dwarf a quiet burst after it.
        ResponseProbeSpan (1,:) double = []
    end

    properties (SetAccess = protected, SetObservable)
        % Acquisition latency: acoustic propagation from the speaker to the
        % microphone plus the converters' round-trip latency, as one bulk
        % delay. Measured from a click embedded at the head of every tone
        % acquisition (each play_and_record of a burst train), because the
        % latency is only guaranteed within a record -- it need not carry
        % across records of different lengths. Updated per acquisition, and
        % observable so a host GUI reports it as it lands. Not persisted in
        % a .esgc -- it describes the rig at measurement time, not the LUTs
        % -- but the tone tables record the values their windows were cut
        % with. measure_conduction_delay fills it from a standalone probe.
        %
        % path_m is the air path the delay implies, carried alongside the
        % temperature and speed of sound it was computed at: the same delay
        % means a different distance in a cold room, and a reading kept
        % without the conditions it was interpreted under cannot be checked
        % against the tape measure afterwards.
        ConductionDelay (1,1) struct = struct( ...
            'delay_s', nan, 'delay_samples', nan, 'fs', nan, ...
            'peak_v', nan, 'noise_v', nan, 'corr', nan, ...
            'at_bound', false, 'valid', false, 'measuredOn', NaT, ...
            'temperature_c', nan, 'speed_of_sound_ms', nan, 'path_m', nan)

        % Where the run in progress has got to, published per measurement
        % whether or not ShowLivePlots is on, so a host can keep a progress
        % line ("Tone 12/40") without paying for -- or asking the operator to
        % turn on -- the live plots. stage is the LiveUpdate stage name;
        % index/total the point, repeat/repeatTotal the pass, fraction the
        % share of the whole run done (NaN when unknown). Observable for that
        % host; nothing here reads it back. Not persisted.
        RunProgress (1,1) struct = struct('stage', "", 'phase', "", ...
            'index', 0, 'total', 0, 'repeat', 0, 'repeatTotal', 0, 'fraction', nan)
    end

    properties (Access = private)
        CancelRequested_ (1,1) logical = false   % set by cancel(); consumed by throw_if_cancelled_
        ShapedSearchActive_ (1,1) logical = false   % true while fit_shaped_filter searches tap counts; its inner fits then leave FinishRequested_ alone
        FinishRequested_ (1,1) logical = false   % set by finish_early(); read and cleared by fit_shaped_filter
        CancelScopeDepth_ (1,1) double = 0      % >0 inside run_cancellable/refine_lut_; nested reset_cancel_ calls are then no-ops
        RunTic_                     % tic id of the run in progress; [] outside one
        LiveHookFailed_ (1,1) logical = false  % latched by emit_live_ so a broken listener logs once, not per measurement
        ToneLutRedirectWarned_ (1,1) logical = false  % latched by resolve_tone_lut_ so a redirect announces itself once per change, not per lookup
        LastDcRemoved_ (1,1) double = nan   % DC ac_couple_response_ took off the current record; NaN when it took none
        LastAcCoupleHz_ (1,1) double = nan  % corner it high-passed that record at; NaN when it did not filter
        AcCoupleFilter_ = []                % cached high-pass design for the current (fs, corner)
        ExtrapolationWarned_ (1,1) struct = struct()  % LUT names compute_adjusted_voltage has reported extrapolating; cleared with CalibrationData
    end

    properties (Dependent)
        Fs          % sample rate from adapter (0 if no adapter)
        IsCalibrated % true when CalibrationData is a non-empty struct
        SpeedOfSound % m/s in dry air at AmbientTemperature
    end

    methods
        function obj = Engine(adapter)
            % obj = stimgen.calibration.Engine()
            % obj = stimgen.calibration.Engine(adapter)
            %
            % Construct a calibration engine. Supply an HwAdapter to enable
            % live measurement; omit it for offline compute_adjusted_voltage
            % use only.
            %
            % Parameters:
            %   adapter - stimgen.calibration.HwAdapter | [] (default [])
            arguments
                adapter = []
            end
            if ~isempty(adapter)
                if ~isa(adapter, 'stimgen.calibration.HwAdapter')
                    error('stimgen:calibration:Engine:badAdapter', ...
                        'adapter must be a stimgen.calibration.HwAdapter.');
                end
            end
            obj.Adapter = adapter;
        end

        set_configuration(obj, options) % Update engine calibration parameters.
        set_adapter(obj, adapter) % Attach, replace, or detach the hardware adapter.
        calibrate_reference(obj) % Measure microphone sensitivity by recording an acoustic calibrator (plays nothing).
        [info, diagnostics] = measure_conduction_delay(obj, options) % Measure speaker-to-mic conduction delay with a click probe.
        results = measure_background(obj, duration, repeatCount, options) % Capture and characterize the background with nothing presented.
        capture = play_and_capture(obj, signal, options) % Play an arbitrary waveform and return the microphone record aligned to it.
        v = output_ceiling(obj) % Largest drive the rig reproduces: min(MaxOutputVoltage, adapter full scale).
        calibrate_tones(obj, freqs, repeatCount, options) % Build tone calibration LUT.
        calibrate_clicks(obj, durs, repeatCount, options) % Build click calibration LUT.
        calibrate_swept_sine(obj, duration, freqs, repeatCount, tailDuration) % Run swept-sine calibration.
        design_filter(obj, source, options) % Design equalization filter from a frequency LUT.
        results = test_filter(obj, options) % Verify the designed filter flattens the measured response.
        results = fit_shaped_filter(obj, target, options) % Iteratively fit an FIR so the measured response matches a target shape.
        y = apply_shaped_filter(obj, x, fs) % Run a waveform through the fitted shaped filter.
        results = test_tones(obj, freqs, levels, options) % Verify the tone LUT reproduces requested levels at discrete tones.
        results = test_clicks(obj, durs, levels, options) % Verify the click LUT reproduces requested levels at discrete clicks.
        results = refine_tones(obj, options) % Iteratively test and correct the tone LUT until levels land within tolerance.
        results = refine_clicks(obj, options) % Iteratively test and correct the click LUT until levels land within tolerance.
        v = compute_adjusted_voltage(obj, type, value, level) % Interpolate LUT voltage.
        r = filter_level_reference(obj, x) % Level reference for running the equalization filter in hardware.
        s = describe(obj) % Describe the calibration in words; prints to the command window when nothing takes the output.
        ffn = save(obj, ffn) % Save calibration to .esgc file; returns the resolved path.
        restore(obj, s, options) % Restore engine state from a serialized struct.
        s = to_struct(obj) % Persistent engine state as a struct (.esgc contents).
        cancel(obj) % Request cancellation of an in-progress calibration run.
        finish_early(obj) % Ask a shaped-filter fit to stop now and keep its best iteration.
        varargout = run_cancellable(obj, fcn) % Run fcn() as one cancellable operation, however many runs it makes.
        reset_calibration(obj) % Discard acquired calibration data; keeps adapter and parameters.

        function Fs = get.Fs(obj)
            % Return adapter sample rate or 0 when no adapter is attached.
            if isempty(obj.Adapter)
                Fs = 0;
            else
                Fs = obj.Adapter.sample_rate();
            end
        end

        function tf = get.IsCalibrated(obj)
            % True when CalibrationData is a non-empty struct.
            tf = isstruct(obj.CalibrationData) && ~isempty(obj.CalibrationData);
        end

        function c = get.SpeedOfSound(obj)
            % Speed of sound in air at the configured ambient temperature.
            c = stimgen.calibration.Engine.speed_of_sound(obj.AmbientTemperature);
        end

        function set.ToneLutSource(obj, src)
            % Re-arm resolve_tone_lut_'s one-shot redirect notice.
            %
            % The notice is latched so a table consulted once per variant does
            % not shout once per variant, which leaves it owing an answer to
            % "when does it become loud again?" -- here, whenever the source
            % actually changes. AbortSet means an assignment of the value
            % already in force never reaches this, so restoring a .esgc or
            % re-running set_configuration with the same options is not a
            % change and does not re-arm.
            % MCSUP warns about a set method touching another property, which
            % matters for a value class whose construction order is undefined.
            % Engine is a handle class and this flag is private state with a
            % default, so there is nothing to order.
            obj.ToneLutSource = src;
            obj.ToneLutRedirectWarned_ = false; %#ok<MCSUP>
        end

        function set.CalibrationData(obj, cd)
            % Re-arm compute_adjusted_voltage's one-shot extrapolation notice:
            % a new or restored table has a new span, and the first lookup
            % outside it deserves saying again; and count the change for
            % DataRevision. See set.ToneLutSource on MCSUP.
            obj.CalibrationData = cd;
            obj.ExtrapolationWarned_ = struct(); %#ok<MCSUP>
            obj.DataRevision = obj.DataRevision + 1; %#ok<MCSUP>
        end

        function set.ResponseSignal(obj, y)
            % A new record has no probe until the method that embedded one
            % says so, which it does after this assignment. Clearing here
            % rather than at each call site means a record from any other
            % measurement -- the standalone delay probe included, whose
            % whole record IS the probe and should be scaled to it -- can
            % never inherit the previous tone record's span.
            % Engine is a handle class; see set.ToneLutSource on MCSUP.
            obj.ResponseSignal = y;
            obj.ResponseProbeSpan = []; %#ok<MCSUP>
        end

        function spl = spl_from_volts(obj, vrms)
            % spl = spl_from_volts(obj, vrms)
            % Measured rms volts as a level in dB SPL, on this engine's scale.
            %
            % The one conversion the whole package reads a level through.
            % Every site that turns a measured voltage into a level goes
            % through here or through the static volts_to_spl behind it:
            % compute_spl_voltage_ building a LUT, analyze_background_
            % reducing a noise floor, LiveMonitor drawing a dB SPL spectrum,
            % stimgen.SpotCheck measuring a stimulus. They were once eight
            % separate copies of the expression, which is how one of them
            % came to be wrong without the others disagreeing loudly enough
            % to notice.
            %
            % Parameters:
            %   vrms - (1,:) double measured rms amplitude(s) in volts
            %
            % Returns:
            %   spl  - (1,:) double level(s) in dB SPL; -Inf for a silent input
            arguments
                obj
                vrms (1,:) double
            end
            spl = stimgen.calibration.Engine.volts_to_spl(vrms, obj.MicSensitivity);
        end

        function s = known_mic_sensitivity(obj)
            % s = known_mic_sensitivity(obj)
            % MicSensitivity when it is a real sensitivity, NaN otherwise.
            %
            % What a caller that turns an arbitrary recording into dB SPL --
            % stimgen.SpotCheck, StimPlayer.capture_stim -- should read
            % instead of MicSensitivity: NaN is what
            % stimgen.util.level_as_calibrated and
            % stimgen.CapturedSignal.from_capture take to mean "no scale,
            % report volts", and the 1 V/Pa placeholder is not a scale.
            %
            % Returns:
            %   s - (1,1) double V/Pa, or NaN when MicSensitivityKnown is false
            if obj.MicSensitivityKnown
                s = obj.MicSensitivity;
            else
                s = NaN;
            end
        end

        function s = spectral_options(obj)
            % s = spectral_options(obj)
            % The window and transform length every spectral estimator here
            % resolves through, as one value object.
            %
            % Public because it is also what a caller needs to reproduce a
            % measurement outside the engine -- spectral_rms takes it, and
            % the live-update context carries it so a renderer analyses a
            % record the same way the engine did.
            %
            % Returns:
            %   s - stimgen.calibration.SpectralOptions
            s = stimgen.calibration.SpectralOptions( ...
                obj.SpectralWindow, obj.SpectralFftLength);
        end
    end

    % ------------------------------------------------------------------ %
    % Live-update plumbing. stimgen.calibration.LiveMonitor is the only
    % outside caller: it asks for a snapshot when it needs to draw the
    % engine's state outside a run.
    methods (Access = {?stimgen.calibration.Engine, ?stimgen.calibration.LiveMonitor})

        function d = live_snapshot_(obj, stage, phase, varargin)
            % d = live_snapshot_(obj, stage, phase)
            % d = live_snapshot_(obj, stage, phase, Name, Value, ...)
            %
            % Build one stimgen.calibration.LiveUpdate describing the engine's
            % current state. Everything a renderer can derive from the engine
            % itself -- sample rate, the excitation/response pair, the
            % parameters needed to turn volts into dB SPL, elapsed run time --
            % is filled in here, so a caller only supplies what is specific to
            % the measurement it just took (Table, Span, Index, Markers, ...).
            %
            % A Metrics struct passed by the caller is merged onto the
            % engine-derived one rather than replacing it, so naming spl_db
            % does not silently discard peak_v and the clipping flag.
            args            = struct();
            args.Fs         = obj.Fs;
            args.Excitation = obj.ExcitationSignal;
            args.Response   = obj.ResponseSignal;
            args.ProbeSpan  = obj.ResponseProbeSpan;
            args.Context    = obj.live_context_();
            args.Elapsed    = obj.run_elapsed_();

            metrics = obj.live_metrics_();
            recordClipped = metrics.clipping;
            for k = 1:2:numel(varargin)
                if strcmp(varargin{k}, 'Metrics')
                    metrics = obj.merge_struct_(metrics, varargin{k+1});
                else
                    args.(varargin{k}) = varargin{k+1};
                end
            end
            % A caller that judged its own segment (one burst of a train)
            % adds to the whole-record verdict, it does not replace it.
            metrics.clipping = logical(metrics.clipping) || recordClipped;
            args.Metrics = metrics;

            nv = namedargs2cell(args);
            d  = stimgen.calibration.LiveUpdate(stage, phase, nv{:});
        end
    end

    methods (Access = private)
        function emit_live_(obj, stage, phase, varargin)
            % emit_live_(obj, stage, phase, Name, Value, ...)
            % Broadcast one LiveUpdate, gated by ShowLivePlots so a headless
            % run pays nothing for the payload it would not render.
            %
            % Listener errors are caught by MATLAB itself (warned, not
            % propagated), so the guard here is for payload construction:
            % live_snapshot_ runs before notify, and every calibrate_ method
            % treats an error as an aborted run and discards the partial data.
            % Display is not worth a measurement: a snapshot failure is logged
            % once per run and the sweep carries on. LiveMonitor.update guards
            % its own rendering the same way, so a plotting bug is one log
            % line rather than a per-measurement warning storm.
            obj.note_progress_(stage, phase, varargin{:});
            if ~obj.ShowLivePlots, return; end
            try
                notify(obj, 'LiveUpdate', obj.live_snapshot_(stage, phase, varargin{:}));
            catch ME
                if ~obj.LiveHookFailed_
                    obj.LiveHookFailed_ = true;
                    stimgen.util.vprintf(0, 1, ...
                        'A LiveUpdate listener failed; live plotting may be incomplete for this run.');
                    stimgen.util.vprintf(0, 1, ME);
                end
            end
        end

        function note_progress_(obj, stage, phase, varargin)
            % note_progress_(obj, stage, phase, Name, Value, ...)
            % Publish RunProgress from the progress fields of a LiveUpdate
            % argument list (Index, Total, Repeat, RepeatTotal, Progress);
            % every other name is ignored. Called by emit_live_ ahead of its
            % ShowLivePlots gate, and directly by the sweeps' per-measurement
            % updates, which sit inside that gate. Never throws: progress is
            % worth less than the measurement it reports on.
            try
                p = struct('stage', string(stage), 'phase', string(phase), ...
                    'index', 0, 'total', 0, 'repeat', 0, 'repeatTotal', 0, ...
                    'fraction', nan);
                map = {'Index', 'index'; 'Total', 'total'; 'Repeat', 'repeat'; ...
                       'RepeatTotal', 'repeatTotal'; 'Progress', 'fraction'};
                for k = 1:2:numel(varargin) - 1
                    name = varargin{k};
                    if ~(ischar(name) || (isstring(name) && isscalar(name)))
                        continue
                    end
                    hit = strcmp(map(:, 1), char(name));
                    v = varargin{k + 1};
                    if any(hit) && isnumeric(v) && isscalar(v)
                        p.(map{hit, 2}) = double(v);
                    end
                end
                obj.RunProgress = p;
            catch ME
                stimgen.util.vprintf(3, 'RunProgress update skipped: %s', ME.message);
            end
        end

        function begin_run_(obj)
            % Start the clock that feeds LiveUpdate.Elapsed, from which the
            % monitor derives its time-remaining estimate. Also re-arms the
            % broken-listener warning, so a fault is reported once per run
            % rather than once per session.
            obj.RunTic_ = tic;
            obj.LiveHookFailed_ = false;
        end

        function s = run_elapsed_(obj)
            % Seconds since begin_run_, or 0 outside a run.
            if isempty(obj.RunTic_)
                s = 0;
            else
                s = toc(obj.RunTic_);
            end
        end

        function c = live_context_(obj)
            % Engine parameters a renderer needs to interpret a payload.
            % The spectral settings ride along so a renderer transforms the
            % record the same way the engine measured it: the peak drawn on
            % the spectrum panel is then the number that went into the LUT,
            % which is the whole point of drawing it.
            c = struct( ...
                'ReferenceLevel',    obj.ReferenceLevel, ...
                'MicSensitivity',    obj.MicSensitivity, ...
                'MicSensitivityKnown', obj.MicSensitivityKnown, ...
                'NormativeValue',    obj.NormativeValue, ...
                'ExcitationVoltage', obj.ExcitationVoltage, ...
                'MaxOutputV',        obj.output_ceiling_(), ...
                'SpectralWindow',    obj.SpectralWindow, ...
                'SpectralFftLength', obj.SpectralFftLength);
        end

        function m = live_metrics_(obj)
            % Scalars derivable from the response record alone. Clipping is
            % judged by estimate_headroom_, the same test whose verdict is
            % stored in the calibration metrics -- over the WHOLE record
            % here. A sweep that judges each burst of a train on its own
            % (the flat-top test is relative to the segment it is given, so
            % a burst can trip it where the record, diluted by the gaps,
            % does not) passes that burst's verdict in its Metrics, and
            % live_snapshot_ ORs the two: what is stored as clipped is then
            % always shown as clipped.
            m = stimgen.calibration.LiveUpdate.default_metrics();
            % The response panel draws its clipping rails at the input's
            % range, the ceiling the response is actually judged against.
            m.full_scale_v = obj.input_ceiling_();

            y = obj.ResponseSignal;
            if isempty(y), return; end

            h = obj.estimate_headroom_(obj.ExcitationSignal, y);
            m.peak_v   = h.responsePeakV;
            m.rms_v    = sqrt(mean(y .^ 2));
            m.clipping = h.responseClippingLikely;

            % What the record still carries, and what AC coupling took off it.
            % Reported together so the waveform panel can say which of the two
            % it is showing rather than leaving it to be judged by eye.
            m.dc_v          = mean(y);
            m.dc_removed_v  = obj.LastDcRemoved_;
            m.ac_coupled_hz = obj.LastAcCoupleHz_;
        end

        function tf = extrapolation_warned_(obj, lutType)
            % tf = extrapolation_warned_(obj, lutType)
            % False the first time it is asked about lutType since
            % CalibrationData last changed, and latches; true after that.
            f = char(lutType);
            tf = isfield(obj.ExtrapolationWarned_, f);
            obj.ExtrapolationWarned_.(f) = true;
        end

        function v = output_ceiling_(obj)
            % v = output_ceiling_(obj)
            % The largest drive the rig can reproduce: MaxOutputVoltage,
            % lowered to the adapter's full_scale() when it reports one. An
            % adapter that does not (HwAdapter's NaN default) leaves
            % MaxOutputVoltage in charge, as it always was.
            v = obj.MaxOutputVoltage;
            if ~isempty(obj.Adapter)
                a = double(obj.Adapter.full_scale());
                if isscalar(a) && isfinite(a) && a > 0
                    v = min(v, a);
                end
            end
        end

        function v = input_ceiling_(obj)
            % v = input_ceiling_(obj)
            % The largest response the input can record: the adapter's
            % input_range(), or MaxOutputVoltage when it does not report one
            % -- the ceiling every response was judged against before the
            % adapter could say, and still the only assumption available.
            v = obj.MaxOutputVoltage;
            if ~isempty(obj.Adapter)
                a = double(obj.Adapter.input_range());
                if isscalar(a) && isfinite(a) && a > 0
                    v = a;
                end
            end
        end

        function assert_adapter_(obj)
            % Raise an error when no hardware adapter is attached.
            if isempty(obj.Adapter)
                error('stimgen:calibration:Engine:noAdapter', ...
                    'No HwAdapter attached. Provide an adapter to run calibrations.');
            end
        end

        r = measure_(obj, signal, mode, options) % Acquire and compute measurement metric.
        [y, schedule] = build_tone_sequence_(obj, freqs, burstDur, gapDur) % Assemble one gated tone-burst train.
        [y, xClick, schedule, regionEnd] = add_click_probe_(obj, seq, schedule, maxLagN) % Prepend a delay probe click to a tone train.
        [info, diagnostics] = click_latency_(obj, xClick, y, maxLagN, regionEnd) % Latency of a click's response within its own record.
        span = probe_response_span_(obj, regionEnd, lag, nResponse) % Samples of a record that belong to its embedded delay probe.
        [lag, atBound, curve] = align_response_(obj, x, y, maxLag) % Bulk acquisition delay by cross-correlation.
        [exBurst, rsBurst, rsSteady, steadySpan] = extract_burst_(obj, x, response, s, lag) % Cut one scheduled burst from an excitation/response pair.
        [name, lut] = resolve_tone_lut_(obj) % Which LUT serves tone lookups, and its contents.
        [spl_db, voltage] = compute_spl_voltage_(obj, measurement, mode, excitationV) % Convert measurement to SPL and normative voltage.
        [noiseFloorDb, snrDb] = estimate_noise_snr_(obj, y, fs, toneFreq) % Estimate noise floor and SNR.
        snrDb = click_snr_(obj, excitation, response) % A click's peak over the peak of its record's noise.
        check_sweep_start_(obj, what, excV) % Refuse a drive above the ceiling; say when the mic sensitivity is unmeasured.
        report_sweep_clipping_(obj, what, h) % Log a committed sweep's clipping flags.
        results = analyze_background_(obj, records, fs, options) % Reduce silent records to the background analysis.
        [thdDb, h2Db, h3Db] = estimate_harmonics_(obj, y, fs, fundamentalFreq) % Estimate THD and harmonic levels.
        A = analyze_sweep_response_(obj, x, y, fs, sweep) % Full swept-sine analysis from one deconvolution.
        [H, freqHz, h, nfft] = deconvolve_sweep_(obj, x, y, fs) % Regularized sweep deconvolution.
        loc = locate_impulse_(obj, h, fs, searchLast) % Direct arrival, usable extent, noise crossing.
        metrics = estimate_transfer_metrics_(obj, hg, fs, band, bulkDelaySamples, perOctave) % Magnitude, phase, group delay.
        m = estimate_impulse_metrics_(obj, h, fs, loc, band, searchLast) % Reflections, decay, clarity.
        m = estimate_sweep_harmonics_(obj, h, fs, loc, sweep, geom) % Time-gated harmonic distortion.
        g = harmonic_geometry_(obj, sweep, maxOrder) % Where the harmonic products wrap, and where the linear response ends.
        y = zero_phase_bandpass_(obj, x, filt) % filtfilt padded to the filter's own settling time.
        r = estimate_reflections_(obj, h, fs, loc, maxCount) % Discrete arrivals after the direct sound.
        d = decay_times_(obj, h, fs, noisePower, inrDb) % Schroeder EDC, EDT/T20/T30.
        out = smooth_to_log_grid_(obj, fax, vals, grid, fracOct, mode) % Fractional-octave average onto a log grid.
        stats = repeatability_stats_(obj, values) % Summarize repeatability statistics.
        m = estimate_headroom_(obj, excitation, response) % Estimate clipping and headroom margins.
        out = aggregate_headroom_(obj, metricsArray) % Aggregate headroom metrics over repeats.
        m = sweep_transfer_rms_(obj, x, y, freqs, fs, band) % Equivalent steady-tone RMS from a swept-sine pair.
        y = trim_response_(obj, y) % Trim trailing response buffer padding.
        y = ac_couple_response_(obj, y) % Zero-phase high-pass when AcCoupleResponse is set.
        cd = commit_cal_data_(obj) % Build calibration output struct.
        [filt, gd, nPoints] = arbmag_fir_(obj, freqHz, amplitude, order, fs, method) % Arbitrary-magnitude linear-phase FIR from a frequency grid.
        stamp_measurement_(obj) % Record the sample rate and stimgen version of the measurement just committed.
        results = refine_lut_(obj, which, options) % Measure-correct-remeasure loop behind refine_tones/refine_clicks.
        reset_cancel_(obj) % Clear any pending cancellation request before starting a new run.
        scope = enter_cancel_scope_(obj) % Clear the request once and hold it across nested runs until scope is cleared.
        leave_cancel_scope_(obj) % Close one enter_cancel_scope_ level.
        cd = drop_stale_dependents_(obj, cd, table) % Remove tests/filter derived from a table being replaced.
        throw_if_cancelled_(obj) % Pump the event queue and abort the run if cancel() was called.

        function d = ac_couple_filter_(obj, fs, fc)
            % d = ac_couple_filter_(obj, fs, fc)
            % Second-order Butterworth high-pass for this sample rate and
            % corner, as a digitalFilter.
            %
            % A designfilt object rather than butter's b/a pair for two
            % reasons. It carries second-order sections, which the normalized
            % corner needs -- 20 Hz against a 200 kHz TDT rate is 2e-4 of
            % Nyquist, and a direct form at that ratio loses its poles to
            % rounding. And filtfilt takes it as one argument, where the
            % (sections, gain) pair is ambiguous with a transfer function and
            % warns per call.
            %
            % Cached because a sweep designs the same filter once per
            % acquisition and neither input changes within a run.
            %
            % [] when there is no filter to design: an engine with no adapter
            % has no sample rate, and a corner at or above Nyquist has no
            % high-pass. Both are rig configuration rather than a fault in the
            % measurement, so the record goes on unfiltered -- and because the
            % verdict is cached with everything else, a sweep says so once
            % rather than once per acquisition.
            c = obj.AcCoupleFilter_;
            if ~isempty(c) && isequaln(c.fs, fs) && isequaln(c.fc, fc)
                d = c.d;
                return
            end
            if ~isfinite(fs) || fs <= 0
                d = [];
                stimgen.util.vprintf(0, 1, ...
                    'AC coupling skipped: no sample rate is available from the adapter.');
            elseif fc >= fs / 2
                d = [];
                stimgen.util.vprintf(0, 1, ...
                    'AC coupling skipped: the %.4g Hz corner is at or above Nyquist for %.10g Hz.', ...
                    fc, fs);
            else
                d = designfilt('highpassiir', FilterOrder=2, ...
                    HalfPowerFrequency=fc, SampleRate=fs);
            end
            obj.AcCoupleFilter_ = struct('fs', fs, 'fc', fc, 'd', d);
        end

        function t = empty_table_(~, n)
            % Allocate a calibration table struct for in-progress runs.
            % sd_db is the across-repeat spread of the level, NaN until a
            % second pass exists to compute one from; LiveUpdate.Table carries
            % it so the monitor can draw the convergence ribbon.
            t = struct('x', nan(1,n), 'measurement', nan(1,n), ...
                       'spl_db', nan(1,n), 'voltage', nan(1,n), ...
                       'sd_db', nan(1,n));
        end

    end

    methods (Static)
        [eng, ffn] = load(ffn) % Load engine calibration from .esgc file; returns the resolved path.
        r = spectral_rms(x, freq, fs, options) % Estimate RMS amplitude at a frequency.
        % Report text for a single measurement, kept next to describe (the
        % whole calibration in words) rather than in the GUI that shows it.
        s = background_summary(r) % One-line summary of a measure_background result.
        s = background_report(r) % Full text of a measure_background result.
        s = conduction_delay_summary(d) % One-line summary of a measure_conduction_delay result.
        s = conduction_delay_report(d, maxDelayMs) % Full text of a measure_conduction_delay result.
        s = shaped_filter_report(r) % Full text of a fit_shaped_filter result.

        function spl = volts_to_spl(vrms, micSensitivity)
            % spl = stimgen.calibration.Engine.volts_to_spl(vrms, micSensitivity)
            % Measured rms volts as a level in dB SPL.
            %
            %   pressure = vrms / micSensitivity            (V / (V/Pa) = Pa)
            %   spl      = 20*log10(pressure / 20e-6 Pa)
            %
            % Static so a caller holding a sensitivity but no engine gets the
            % same number the engine would -- stimgen.calibration.LiveMonitor
            % converts a spectrum without one. Same pattern, and same reason,
            % as speed_of_sound below.
            %
            % ReferenceLevel is deliberately absent. The scale is defined by
            % the 20 uPa reference and nothing else; the calibrator's own
            % output level enters once, in calibrate_reference, where it
            % turns recorded volts into micSensitivity. Adding it here as
            % well -- which this package did until it was caught -- counts it
            % twice, and reports every level (ReferenceLevel - 94) dB high.
            % On a 114 dB calibrator that is a 20 dB error in the direction
            % that makes a rig play too quietly.
            %
            % Parameters:
            %   vrms           - (1,:) double measured rms amplitude(s), volts
            %   micSensitivity - (1,1) double microphone sensitivity, V/Pa
            %
            % Returns:
            %   spl - (1,:) double level(s) in dB SPL; -Inf for a silent input
            arguments
                vrms (1,:) double
                micSensitivity (1,1) double
            end
            pa  = max(vrms, 0) ./ max(micSensitivity, eps);
            spl = 20 * log10(pa ./ stimgen.calibration.Engine.ReferencePressurePa);
        end

        function n = lut_normative_db(lut, fallbackDb)
            % n = stimgen.calibration.Engine.lut_normative_db(lut, fallbackDb)
            % The level, in dB SPL, a lookup table's voltage column produces.
            %
            % Every stored LUT voltage is solved for one level, the engine's
            % NormativeValue at the moment the sweep committed the table, and
            % the table records it as normative_db. Scaling a voltage to any
            % other level has to start from that number: NormativeValue
            % itself is a setting for the next sweep and may have moved since.
            %
            % fallbackDb answers for a table with no record, which only a
            % struct assembled by hand can be by now -- tables are stamped
            % when they are committed, and restore() stamps those from files
            % written before the field existed with the NormativeValue those
            % files were saved with.
            %
            % Parameters:
            %   lut        - tone/click/swept_sine table struct
            %   fallbackDb - (1,1) double level to assume when lut has none
            %
            % Returns:
            %   n - (1,1) double dB SPL
            n = fallbackDb;
            if isstruct(lut) && isfield(lut, 'normative_db') ...
                    && isscalar(lut.normative_db) && isfinite(lut.normative_db)
                n = double(lut.normative_db);
            end
        end

        function pa = spl_to_pressure(spl)
            % pa = stimgen.calibration.Engine.spl_to_pressure(spl)
            % A level in dB SPL as a pressure in pascals -- the inverse of
            % volts_to_spl's second half.
            %
            % calibrate_reference needs exactly this: the calibrator states a
            % level, and the sensitivity is the recorded volts divided by the
            % pressure that level represents.
            %
            % Parameters:
            %   spl - (1,:) double level(s) in dB SPL
            %
            % Returns:
            %   pa  - (1,:) double pressure(s) in pascals
            arguments
                spl (1,:) double
            end
            pa = stimgen.calibration.Engine.ReferencePressurePa .* 10 .^ (spl ./ 20);
        end

        function c = speed_of_sound(tempC)
            % c = stimgen.calibration.Engine.speed_of_sound(tempC)
            % Speed of sound in dry air, in m/s, at tempC degrees Celsius.
            %
            % c = 331.3 * sqrt(1 + T/273.15), the standard ideal-gas form:
            % ~0.6 m/s per degree, so the 5 C between a cold morning and a
            % warm afternoon is 1% of a measured distance. Humidity adds at
            % most another ~0.3% at room temperature and is not modelled --
            % it would need a second setting to buy less than the
            % thermometer's own error.
            %
            % Static so a caller with a temperature but no engine -- a GUI
            % converting a delay for display, a script checking a rig -- gets
            % the same number the engine would use.
            %
            % Parameters:
            %   tempC - (1,1) double air temperature, degrees Celsius
            %
            % Returns:
            %   c - (1,1) double speed of sound, m/s
            arguments
                tempC (1,1) double {mustBeFinite, mustBeGreaterThan(tempC, -273.15)}
            end
            c = 331.3 * sqrt(1 + tempC / 273.15);
        end
    end

    methods (Static, Access = private)
        function m = empty_headroom_()
            % m = empty_headroom_()
            % The estimate_headroom_ record with nothing measured. One
            % definition, so the struct arrays the sweeps preallocate and the
            % records assigned into them cannot disagree about their fields.
            m = struct( ...
                'assumedFullScaleV', nan, ...
                'assumedInputFullScaleV', nan, ...
                'excitationPeakV', nan, ...
                'excitationHeadroomDb', nan, ...
                'excitationClippingLikely', false, ...
                'responsePeakV', nan, ...
                'responseHeadroomDb', nan, ...
                'responseFlatTopFraction', nan, ...
                'responseClippingLikely', false);
        end

        function s = merge_struct_(s, add)
            % Overlay the fields of add onto s. Used to let a caller name only
            % the metrics it knows without dropping the engine-derived rest.
            if ~isstruct(add), return; end
            f = fieldnames(add);
            for k = 1:numel(f)
                s.(f{k}) = add.(f{k});
            end
        end

        function sd = level_sd_db_(measurements)
            % sd = level_sd_db_(measurements)
            % Across-repeat standard deviation of a level, in dB, for each
            % column of a repeats-by-points measurement matrix. 0 for a single
            % pass, which the monitor reads as "no spread measured" and skips.
            n  = size(measurements, 2);
            sd = nan(1, n);
            for i = 1:n
                v = measurements(:, i);
                v = v(isfinite(v) & v > 0);
                if numel(v) < 2, continue; end
                sd(i) = std(20 * log10(v));
            end
        end

        function s = rmfield_safe_(s, fname)
            % Remove struct field only when present.
            if isstruct(s) && isfield(s, fname)
                s = rmfield(s, fname);
            end
        end
    end
end
