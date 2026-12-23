function results = fit_shaped_filter(obj, target, options)
% results = fit_shaped_filter(obj, target)
% results = fit_shaped_filter(obj, target, Name=Value)
% Iteratively fit an output FIR so the measured response matches a target shape.
%
% design_filter equalizes toward flat, open loop, from a lookup table. This
% is the closed-loop counterpart for a stated shape -- a low-pass, high-pass
% or band-pass magnitude (stimgen.calibration.TargetShape) -- and it needs no
% lookup table and no microphone sensitivity, because only the SHAPE of the
% response is fitted:
%
%   1. A log-sine chirp is played raw and the speaker's response measured.
%   2. The filter gain the target needs is that target minus the measured
%      response, clamped to the protection limits below, and fitted as a
%      linear-phase FIR (the same design design_filter uses).
%   3. The chirp is played through the FIR and the response measured again.
%      Both are deconvolved against the RAW chirp, as test_filter does, so
%      the second measurement is the filter+speaker chain.
%   4. The error left over, after removing the one level offset that best
%      aligns the two curves, is fed back into the required gain (damped by
%      StepFraction, bounded by MaxStepDb) and the filter is redesigned.
%
% Steps 3-4 repeat until the error is within ToleranceDb or MaxIterations
% filters have been tried. The best iteration is the one kept, and the record
% says whether it passed.
%
% STOPPING EARLY. finish_early() ends the loop after the measurement in
% progress and keeps the best iteration so far, stored as usual with
% stopReason "stoppedEarly" -- for when the match on screen is already good
% enough. cancel() is the other way out: it aborts and stores nothing.
%
% HOW THE ERROR IS JUDGED. Where the target is within JudgeDepthDb of its
% passband the measured shape must be within +/-ToleranceDb of it. Deeper in
% the stopband the measurement is limited by the noise floor and by the
% speaker's own distortion products, so there the response only has to stay
% below -JudgeDepthDb (+ToleranceDb).
%
% PROTECTION. The designed filter is referenced to 0 dB at its largest gain,
% so it only ever attenuates the probe, and nothing is played above
% MaxDriveVoltage: a waveform that would exceed it is scaled down first, and
% a probe that already exceeds it is refused before anything is played.
% MaxBoostDb caps how far the filter may lift any frequency above its mean
% passband gain -- which is what bounds the drive a stimulus needs once it is
% renormalized after filtering -- and NoBoostBelowHz/NoBoostAboveHz forbid
% any lift outside the band the speaker is meant to work in. A point where a
% limit bound the correction is reported in fit.limited rather than hidden,
% and a target the limits put out of reach finishes with passed = false.
%
% The run is atomic: an error or cancel() leaves CalibrationData untouched.
% On completion the fit is stored in CalibrationData.shapedFilter, beside
% the equalizer (CalibrationData.filter), which this never modifies.
%
% FEWEST TAPS. With MaxCoefficients = N the fit is run at N taps first. If
% that fails, no shorter filter is tried and the N-tap fit is the result. If
% it passes, shorter lengths -- 33, 65, 129, ... below N -- are bisected for
% the shortest that still passes, which is the one stored. Each length tried
% is a whole fit, speaker measurement included: about 1 + log2(lengths)
% fits. Every length is fitted over the same band (by default the band N
% taps would get), so a short filter is judged on what the long one was.
% Bisection assumes a longer filter never does worse; results.search lists
% every length tried and how it did. finish_early() ends the search with the
% shortest passing length found so far.
%
% Parameters:
%   target - stimgen.calibration.TargetShape
%
% Name-Value Parameters (fit):
%   NumCoefficients  - filter length in taps (default 513). Forced odd.
%   MaxCoefficients  - 0 (default) fits at NumCoefficients. A positive N
%                      instead searches for the FEWEST taps, no more than N,
%                      that meet the tolerance; NumCoefficients is then
%                      ignored. See "Fewest taps" below.
%   MinCoefficients  - shortest filter that search will try (default 33)
%   DesignMethod     - "freqsamp" (default) or "ls"; see design_filter.
%   FrequencyRange   - [lo hi] Hz measured and fitted. Default: from the
%                      lowest frequency the filter length resolves
%                      (2*Fs/NumCoefficients, at least 100 Hz) to 0.9*Nyquist.
%   ToleranceDb      - pass criterion in dB (default 2)
%   JudgeDepthDb     - depth below the passband to which the shape is judged
%                      two-sided (default 40)
%   MaxIterations    - filters to try (default 6). 0 measures the speaker's
%                      response only: nothing is designed or stored.
%   StepFraction     - fraction of the error corrected per iteration, in
%                      (0, 1] (default 0.7)
%   SmoothingOctaves - smoothing of the measured response and of the error
%                      before they are inverted (default 1/6; 0 disables)
%   Duration, TailDuration, RepeatCount, NumPoints - chirp length (s),
%                      trailing silence (s), captures averaged per
%                      measurement, and points across the band (defaults
%                      1, 0.5, 2, 120)
%
% Name-Value Parameters (protection):
%   ProbeVoltage     - chirp amplitude in volts (default: ExcitationVoltage)
%   MaxDriveVoltage  - largest |sample| ever played (default: ProbeVoltage,
%                      and never above the rig's output ceiling)
%   MaxBoostDb       - largest filter gain above its mean passband gain
%                      (default 12)
%   MaxCutDb         - largest attenuation below the filter's peak
%                      (default 60)
%   NoBoostBelowHz, NoBoostAboveHz - outside these the filter may cut but
%                      never lifts above its mean passband gain (default NaN:
%                      no such zone inside the fitted band; outside the
%                      fitted band the filter never lifts regardless)
%   MaxStepDb        - largest change at any frequency per iteration
%                      (default 6)
%   MaxSplDb         - abort when the recording's peak-equivalent level
%                      exceeds this (default Inf). Needs a measured
%                      microphone sensitivity; without one it is not
%                      enforced, and the run says so.
%   AbortOnClipping  - abort when the response looks clipped (default true)
%
% Name-Value Parameters (other):
%   Store            - true (default) stores the result in
%                      CalibrationData.shapedFilter. false only returns it.
%   IterationFcn     - function handle called with the running record, for
%                      a host to draw progress: once after the speaker is
%                      measured (phase "speaker"), then for every iteration
%                      once when its filter has been designed ("designed":
%                      filter_db, required_db, ceiling_db, coefficients) and
%                      once when it has been measured ("measured":
%                      achieved_db, error_db and the histories). Its errors
%                      are logged and ignored.
%
% Returns:
%   results - struct, also stored as CalibrationData.shapedFilter:
%     search - only after a MaxCoefficients search: maxCoefficients,
%              candidates (every length it could have tried), tried, passed
%              and max_error_db (one entry per length tried, in the order
%              tried), found (true when a length passed) and stopped
%     filter, grpDelay - digitalFilter and its group delay in samples
%     target, targetText - TargetShape.to_struct() and describe()
%     design - taps, method, band, sampleRate and every tolerance and limit
%              the fit ran under
%     fit    - frequency, target_db, speaker_db, achieved_db, error_db,
%              filter_db, required_db, ceiling_db (the gain asked of the
%              filter and the ceiling the limits put on it, dB re the
%              filter's peak), limited, two_sided (all (N,1));
%              history_achieved_db, history_filter_db ((N,iterations): every
%              iteration's measured response and filter); max_error_db,
%              rms_error_db, unfiltered_max_error_db; iteration (the one
%              kept), iterations (run), history_max_error_db,
%              history_rms_error_db; passed, stopReason, limitsHit;
%              probeVoltage, maxDriveVoltage, driveScale, peakLevelDb;
%              fittedOn, measuredWith
%
% Example:
%   t = stimgen.calibration.TargetShape.bandpass([2000 16000], 24);
%   r = eng.fit_shaped_filter(t, ToleranceDb=1.5, MaxBoostDb=9);
%   fprintf('%s: worst error %.1f dB\n', r.fit.stopReason, r.fit.max_error_db);
%   y = eng.apply_shaped_filter(x, eng.Fs);
%
% See also: stimgen.calibration.TargetShape, stimgen.calibration.FilterShaper,
%           stimgen.calibration.Engine/apply_shaped_filter,
%           stimgen.calibration.Engine/design_filter
arguments
    obj
    target (1,1) stimgen.calibration.TargetShape
    options.NumCoefficients  (1,1) double {mustBeInteger, mustBeGreaterThanOrEqual(options.NumCoefficients, 3)} = 513
    options.DesignMethod     (1,1) string {mustBeMember(options.DesignMethod, ["freqsamp", "ls"])} = "freqsamp"
    options.FrequencyRange   (1,:) double = []
    options.ToleranceDb      (1,1) double {mustBePositive, mustBeFinite} = 2
    options.JudgeDepthDb     (1,1) double {mustBePositive, mustBeFinite} = 40
    options.MaxIterations    (1,1) double {mustBeInteger, mustBeNonnegative, mustBeFinite} = 6
    options.StepFraction     (1,1) double {mustBePositive, mustBeLessThanOrEqual(options.StepFraction, 1)} = 0.7
    options.SmoothingOctaves (1,1) double {mustBeNonnegative, mustBeFinite} = 1/6
    options.Duration         (1,1) double {mustBePositive, mustBeFinite} = 1
    options.TailDuration     (1,1) double {mustBeNonnegative, mustBeFinite} = 0.5
    options.RepeatCount      (1,1) double {mustBeInteger, mustBePositive, mustBeFinite} = 2
    options.NumPoints        (1,1) double {mustBeInteger, mustBeGreaterThanOrEqual(options.NumPoints, 10)} = 120
    options.ProbeVoltage     (1,1) double = NaN
    options.MaxDriveVoltage  (1,1) double = NaN
    options.MaxBoostDb       (1,1) double {mustBeNonnegative, mustBeFinite} = 12
    options.MaxCutDb         (1,1) double {mustBePositive, mustBeFinite} = 60
    options.NoBoostBelowHz   (1,1) double = NaN
    options.NoBoostAboveHz   (1,1) double = NaN
    options.MaxStepDb        (1,1) double {mustBePositive, mustBeFinite} = 6
    options.MaxSplDb         (1,1) double = Inf
    options.AbortOnClipping  (1,1) logical = true
    options.IterationFcn     = []
    options.MaxCoefficients  (1,1) double {mustBeInteger, mustBeNonnegative} = 0
    options.MinCoefficients  (1,1) double {mustBeInteger, mustBeGreaterThanOrEqual(options.MinCoefficients, 3)} = 33
    options.Store            (1,1) logical = true
end

% Same margin calibrate_swept_sine and test_filter use: a point sampled at the
% chirp's stop frequency is read off the roll-off shoulder.
SWEEP_MARGIN_OCT = 1/6;

obj.assert_adapter_();
cancelScope = obj.enter_cancel_scope_(); %#ok<NASGU>

if options.MaxCoefficients > 0 && options.MaxIterations > 0
    results = search_taps_(obj, target, options);
    return
end

% A request left over from an earlier run must not end this one. Inside a tap
% search the request belongs to the search, which clears it itself.
if ~obj.ShapedSearchActive_
    obj.FinishRequested_ = false;
end

fs = obj.Fs;
if ~isfinite(fs) || fs <= 0
    error('stimgen:calibration:Engine:noSampleRate', ...
        'Fitting a shaped filter needs a sample rate, which comes from the hardware adapter.');
end
nyq       = fs / 2;
maxUsable = 0.95 * nyq;

nCoef = options.NumCoefficients;
if mod(nCoef, 2) == 0
    nCoef = nCoef + 1;   % Type I linear phase; see design_filter
end

% --- Fitted band ------------------------------------------------------------
if isempty(options.FrequencyRange)
    band = [max(100, 2 * fs / nCoef), 0.9 * nyq];
else
    if numel(options.FrequencyRange) ~= 2
        error('stimgen:calibration:Engine:badFrequencyRange', ...
            'FrequencyRange must be a two-element [lo hi] vector in Hz.');
    end
    band = double(options.FrequencyRange);
    band(1) = max(band(1), fs / 1e6);
    band(2) = min(band(2), maxUsable);
end
if ~all(isfinite(band)) || band(2) <= band(1)
    error('stimgen:calibration:Engine:badFrequencyRange', ...
        'FrequencyRange must be increasing and fall between 0 and %g Hz at this sample rate.', ...
        maxUsable);
end

freqs = logspace(log10(band(1)), log10(band(2)), options.NumPoints);

% --- Target on the measurement grid -----------------------------------------
T = target.gain_db(freqs);
if max(T) < -20
    error('stimgen:calibration:Engine:targetOutOfBand', ...
        ['The target (%s) has no passband inside the fitted band %g-%g Hz. ' ...
         'Move its corner frequency or widen FrequencyRange.'], ...
        target.describe(), band(1), band(2));
end
T    = T - max(T);
two  = T >= -options.JudgeDepthDb;      % judged two-sided
pass = T >= -3;                         % the passband, for the boost reference
bound = max(T, -options.JudgeDepthDb);  % what the response is held to

% --- Drive limits -----------------------------------------------------------
ceilingV = obj.output_ceiling_();
probeV = options.ProbeVoltage;
if isnan(probeV)
    probeV = obj.ExcitationVoltage;
end
maxDrive = options.MaxDriveVoltage;
if isnan(maxDrive)
    maxDrive = probeV;
end
if ~(isfinite(probeV) && probeV > 0) || ~(isfinite(maxDrive) && maxDrive > 0)
    error('stimgen:calibration:Engine:driveLimit', ...
        'ProbeVoltage and MaxDriveVoltage must be positive and finite.');
end
if maxDrive > ceilingV
    stimgen.util.vprintf(1, 1, ...
        'MaxDriveVoltage %.4g V is above the rig''s %.4g V output ceiling; using the ceiling.', ...
        maxDrive, ceilingV);
    maxDrive = ceilingV;
end
if probeV > maxDrive * (1 + 1e-9)
    error('stimgen:calibration:Engine:driveLimit', ...
        ['ProbeVoltage %.4g V exceeds the %.4g V drive limit (MaxDriveVoltage, or ' ...
         'the rig''s output ceiling). Nothing was played.'], probeV, maxDrive);
end

sens = obj.known_mic_sensitivity();
splEnforced = isfinite(options.MaxSplDb) && isfinite(sens);
if isfinite(options.MaxSplDb) && ~splEnforced
    stimgen.util.vprintf(0, 1, ...
        ['MaxSplDb is not enforced: the microphone sensitivity has not been measured, ' ...
         'so a recording cannot be read in dB SPL. Run calibrate_reference first.']);
end

lim = struct( ...
    'MaxBoostDb',     options.MaxBoostDb, ...
    'MaxCutDb',       options.MaxCutDb, ...
    'NoBoostBelowHz', options.NoBoostBelowHz, ...
    'NoBoostAboveHz', options.NoBoostAboveHz);

% --- Probe ------------------------------------------------------------------
startFreq = max(band(1) * 2^(-SWEEP_MARGIN_OCT), eps);
stopFreq  = min(band(2) * 2^( SWEEP_MARGIN_OCT), maxUsable);

so = stimgen.SweptSine;
% Held while it is configured: assigned live, each property regenerated the
% sweep from a half-set object, and the class's default 20 kHz stop is above
% Nyquist at a low hardware rate until StopFrequency is assigned.
soHeld = so.hold_updates(true);
so.Fs             = fs;
so.Duration       = options.Duration;
so.StartFrequency = startFreq;
so.StopFrequency  = stopFreq;
so.ChirpType      = "log-sine";
so.ApplyCalibration = false;
so.hold_updates(soHeld);
so.update_signal();

base = reshape(so.Signal, 1, []);
pad  = zeros(1, round(options.TailDuration * fs));
xRaw = [probeV .* base, pad];

cap = struct('freqs', freqs, 'fs', fs, 'sweepBand', [startFreq stopFreq], ...
    'nReps', options.RepeatCount, 'maxDrive', maxDrive, ...
    'maxSplDb', options.MaxSplDb, 'splEnforced', splEnforced, ...
    'abortOnClipping', options.AbortOnClipping, ...
    'total', (1 + options.MaxIterations) * options.RepeatCount, 'done', 0, ...
    'iteration', 0, 'maxIterations', options.MaxIterations, 'peakLevelDb', nan);

% Dense log grid the FIR is fitted on, as design_filter lays its own out.
nGrid = min(1024, max(256, 8 * nCoef));
fGrid = logspace(log10(band(1)), log10(band(2)), nGrid);

n = numel(freqs);
run = struct('frequency', freqs(:), 'target_db', T(:), 'two_sided', two(:), ...
    'speaker_db', nan(n, 1), 'achieved_db', nan(n, 1), 'error_db', nan(n, 1), ...
    'filter_db', nan(n, 1), 'limited', false(n, 1), ...
    'max_error_db', nan, 'rms_error_db', nan, 'unfiltered_max_error_db', nan, ...
    'iteration', 0, 'iterations', 0, ...
    'history_max_error_db', zeros(1, 0), 'history_rms_error_db', zeros(1, 0), ...
    'passed', false, 'stopReason', "", 'limitsHit', strings(1, 0), ...
    'tolerance_db', options.ToleranceDb, 'judge_depth_db', options.JudgeDepthDb, ...
    'phase', "speaker", 'max_iterations', options.MaxIterations, 'sample_rate', fs, ...
    'required_db', nan(n, 1), 'ceiling_db', nan(n, 1), 'coefficients', zeros(1, 0), ...
    'history_achieved_db', zeros(n, 0), 'history_filter_db', zeros(n, 0), ...
    'num_coefficients', nCoef, 'search_step', 0, 'search_candidates', zeros(1, 0));

obj.begin_run_();
best = [];

try
    % --- 1. The speaker alone ------------------------------------------------
    stimgen.util.vprintf(1, 'Shaped filter: measuring the unfiltered response over %g-%g Hz...', ...
        band(1), band(2));
    [S, cap] = capture_(obj, xRaw, xRaw, cap);

    [Es, offS] = shape_error_(S, T, two, false(1, n));
    run.speaker_db = S(:) - offS;
    run.unfiltered_max_error_db = judged_max_(S - offS, T, bound, two);
    run.error_db = Es(:);
    report_(options.IterationFcn, run);

    Ssm = smooth_(S, freqs, options.SmoothingOctaves);

    % --- 2-4. Design, measure, correct ----------------------------------------
    [C, limited, hit, top] = clamp_(T - Ssm, freqs, pass, lim);
    stopReason = "measureOnly";

    % Asked to stop while the speaker was being measured: there is no filter
    % to keep yet, so the run ends as a measurement.
    nIterations = options.MaxIterations;
    obj.throw_if_cancelled_();          % pumps the event queue
    if obj.FinishRequested_ && nIterations > 0
        nIterations = 0;
        stopReason  = "stoppedEarly";
    end

    for it = 1:nIterations
        cap.iteration = it;
        [filt, gd] = design_(obj, C, freqs, fGrid, pass, nCoef, fs, nyq, options.DesignMethod);
        filterDb = filter_db_(filt, freqs, fs);

        % The host is shown each filter as it is made, before the measurement
        % that judges it: the gain asked for, the ceiling the limits put on
        % it, and what the FIR realizes, all referenced to the filter's peak.
        run.phase        = "designed";
        run.iteration    = it;
        run.filter_db    = filterDb;
        run.required_db  = C(:) - max(C);
        run.ceiling_db   = top(:) - max(C);
        run.coefficients = double(filt.Coefficients(:)).';
        run.limited      = limited(:);
        run.limitsHit    = hit;
        run.achieved_db  = nan(n, 1);
        report_(options.IterationFcn, run);

        % The filter is peak-referenced, so this is normally a no-op; a design
        % that overshoots its own specification is scaled back, never played.
        xf = stimgen.util.filter_aligned(filt, base, gd);
        driveScale = min(1, maxDrive / max(probeV * max(abs(xf)), eps));
        x = [probeV .* driveScale .* xf, pad];

        stimgen.util.vprintf(1, 'Shaped filter: iteration %d of %d...', it, options.MaxIterations);
        [A, cap] = capture_(obj, x, xRaw, cap);

        [E, offA] = shape_error_(A, T, two, limited);
        Aal    = A - offA;
        maxErr = judged_max_(Aal, T, bound, two);
        rmsErr = sqrt(mean(E(two) .^ 2));

        run.iterations = it;
        run.history_max_error_db(end + 1) = maxErr;
        run.history_rms_error_db(end + 1) = rmsErr;

        if isempty(best) || maxErr < best.max_error_db
            best = struct('filter', filt, 'grpDelay', gd, 'iteration', it, ...
                'achieved_db', Aal(:), 'error_db', E(:), 'limited', limited(:), ...
                'filter_db', filterDb, 'required_db', run.required_db, ...
                'ceiling_db', run.ceiling_db, ...
                'max_error_db', maxErr, 'rms_error_db', rmsErr, ...
                'limitsHit', hit, 'driveScale', driveScale);
        end

        % The host sees the iteration just measured, not the best so far: it
        % is watching the loop, and the kept one is reported at the end.
        run.phase        = "measured";
        run.achieved_db  = Aal(:);
        run.error_db     = E(:);
        run.max_error_db = maxErr;
        run.rms_error_db = rmsErr;
        run.history_achieved_db(:, end + 1) = Aal(:);
        run.history_filter_db(:, end + 1)   = filterDb;
        run.passed       = maxErr <= options.ToleranceDb;
        report_(options.IterationFcn, run);

        % Before the loop decides anything: a cancel() that arrived while
        % this measurement was playing has to end the run here. Checked only
        % after the two breaks below, as it once was, a cancel during the
        % LAST measurement -- the one that converges, or the MaxIterations-th
        % -- was never seen and the filter was stored, where cancel is
        % documented to store nothing.
        obj.throw_if_cancelled_();      % pumps the event queue

        if maxErr <= options.ToleranceDb
            stopReason = "converged";
            break
        end
        if it == options.MaxIterations
            stopReason = "maxIterations";
            break
        end
        if obj.FinishRequested_
            % The operator has what they want: keep the best so far.
            stopReason = "stoppedEarly";
            break
        end

        % Feed the error back. Two-sided points follow the smoothed error;
        % stopband points are only ever pushed down, and only while they sit
        % above the depth they are held to.
        step = options.StepFraction .* smooth_(E, freqs, options.SmoothingOctaves);
        over = max(Aal - bound, 0);
        step(~two) = options.StepFraction .* over(~two);
        step = max(min(step, options.MaxStepDb), -options.MaxStepDb);

        [Cnew, limited, hit, top] = clamp_(C - step, freqs, pass, lim);
        if max(abs(Cnew - C)) < 0.05
            % Nothing left to change: the limits hold every point that is
            % still in error.
            if any(limited)
                stopReason = "limited";
            else
                stopReason = "stalled";
            end
            break
        end
        C = Cnew;
    end
catch ME
    if ~obj.ShapedSearchActive_
        obj.FinishRequested_ = false;
    end
    stimgen.util.vprintf(0, 2, 'Shaped filter fit aborted: %s', ME.message);
    rethrow(ME);
end
if ~obj.ShapedSearchActive_
    obj.FinishRequested_ = false;
end

% --- Record -------------------------------------------------------------------
design = struct( ...
    'numCoefficients',  nCoef, ...
    'designMethod',     options.DesignMethod, ...
    'frequencyRange',   band, ...
    'sampleRate',       fs, ...
    'toleranceDb',      options.ToleranceDb, ...
    'judgeDepthDb',     options.JudgeDepthDb, ...
    'maxIterations',    options.MaxIterations, ...
    'stepFraction',     options.StepFraction, ...
    'smoothingOctaves', options.SmoothingOctaves, ...
    'duration',         options.Duration, ...
    'tailDuration',     options.TailDuration, ...
    'repeatCount',      options.RepeatCount, ...
    'maxBoostDb',       options.MaxBoostDb, ...
    'maxCutDb',         options.MaxCutDb, ...
    'noBoostBelowHz',   options.NoBoostBelowHz, ...
    'noBoostAboveHz',   options.NoBoostAboveHz, ...
    'maxStepDb',        options.MaxStepDb, ...
    'maxSplDb',         options.MaxSplDb, ...
    'maxSplEnforced',   splEnforced, ...
    'abortOnClipping',  options.AbortOnClipping);

fit = struct( ...
    'frequency',  run.frequency, ...
    'target_db',  run.target_db, ...
    'two_sided',  run.two_sided, ...
    'speaker_db', run.speaker_db, ...
    'achieved_db', nan(n, 1), ...
    'error_db',    nan(n, 1), ...
    'filter_db',   nan(n, 1), ...
    'required_db', nan(n, 1), ...
    'ceiling_db',  nan(n, 1), ...
    'limited',     false(n, 1), ...
    'history_achieved_db', run.history_achieved_db, ...
    'history_filter_db',   run.history_filter_db, ...
    'max_error_db', nan, ...
    'rms_error_db', nan, ...
    'unfiltered_max_error_db', run.unfiltered_max_error_db, ...
    'iteration',  0, ...
    'iterations', run.iterations, ...
    'history_max_error_db', run.history_max_error_db, ...
    'history_rms_error_db', run.history_rms_error_db, ...
    'passed',     false, ...
    'stopReason', stopReason, ...
    'limitsHit',  strings(1, 0), ...
    'probeVoltage',    probeV, ...
    'maxDriveVoltage', maxDrive, ...
    'driveScale',      1, ...
    'peakLevelDb',     cap.peakLevelDb, ...
    'fittedOn',        datetime('now'), ...
    'measuredWith',    stimgen.util.version_info());

results = struct('filter', [], 'grpDelay', 0, ...
    'target', target.to_struct(), 'targetText', target.describe(), ...
    'design', design, 'fit', fit);

if isempty(best)
    % MaxIterations = 0: a look at the speaker, with nothing to store.
    stimgen.util.vprintf(1, ...
        'Unfiltered response is within %.1f dB of the target (%s) over %g-%g Hz.', ...
        run.unfiltered_max_error_db, target.describe(), band(1), band(2));
    return
end

results.filter   = best.filter;
results.grpDelay = best.grpDelay;
for f = ["achieved_db", "error_db", "filter_db", "required_db", "ceiling_db", ...
         "limited", "max_error_db", ...
         "rms_error_db", "iteration", "limitsHit", "driveScale"]
    results.fit.(f) = best.(f);
end
results.fit.passed = best.max_error_db <= options.ToleranceDb;

if options.Store
    cd = obj.commit_cal_data_();
    cd.shapedFilter = results;
    obj.CalibrationData = cd;
end

if results.fit.passed
    verdict = 'PASS';
else
    verdict = 'FAIL';
end
stimgen.util.vprintf(1, ...
    ['Shaped filter %s (%s): %s, worst error %.1f -> %.1f dB against a %.1f dB ' ...
     'tolerance over %g-%g Hz, %d taps, iteration %d of %d kept.'], ...
    verdict, stopReason, target.describe(), ...
    results.fit.unfiltered_max_error_db, results.fit.max_error_db, options.ToleranceDb, ...
    band(1), band(2), nCoef, best.iteration, run.iterations);
if ~isempty(best.limitsHit)
    stimgen.util.vprintf(1, 1, ...
        'Shaped filter: the correction was held by %s at %d of %d points.', ...
        strjoin(best.limitsHit, ', '), nnz(best.limited), n);
end
end


% ------------------------------------------------------------------------ %
function [lvl, cap] = capture_(obj, x, xRaw, cap)
% Play x RepeatCount times and return the averaged transfer level in dB at
% cap.freqs, deconvolved against the raw chirp. Every protection check that
% concerns a single acquisition lives here.
pk = max(abs(x));
if pk > cap.maxDrive * (1 + 1e-9)
    error('stimgen:calibration:Engine:driveLimit', ...
        'A %.4g V waveform exceeds the %.4g V drive limit. Nothing was played.', ...
        pk, cap.maxDrive);
end

obj.ExcitationSignal = x;
m = nan(cap.nReps, numel(cap.freqs));
for rep = 1:cap.nReps
    obj.throw_if_cancelled_();
    raw = obj.Adapter.play_and_record(x);
    response = obj.ac_couple_response_(obj.trim_response_(raw));
    obj.ResponseSignal = response;

    h = obj.estimate_headroom_(x, response);
    if cap.abortOnClipping && h.responseClippingLikely
        error('stimgen:calibration:Engine:clipping', ...
            ['The recording looks clipped (peak %.4g V against a %.4g V input range). ' ...
             'Lower ProbeVoltage or the input gain.'], ...
            h.responsePeakV, h.assumedInputFullScaleV);
    end

    if cap.splEnforced
        % A chirp is a sinusoid at every instant, so its peak over sqrt(2)
        % is the rms of its loudest moment.
        lvlNow = obj.spl_from_volts(max(abs(response)) / sqrt(2));
        cap.peakLevelDb = max([cap.peakLevelDb, lvlNow], [], 'omitnan');
        if lvlNow > cap.maxSplDb
            error('stimgen:calibration:Engine:splLimit', ...
                ['The recording reached %.1f dB SPL, above the %.1f dB SPL limit ' ...
                 '(MaxSplDb). Lower ProbeVoltage.'], lvlNow, cap.maxSplDb);
        end
    end

    m(rep, :) = obj.sweep_transfer_rms_(xRaw, response, cap.freqs, cap.fs, cap.sweepBand);

    cap.done = cap.done + 1;
    obj.note_progress_("shaped_filter", "measure", ...
        'Index', cap.iteration, 'Total', cap.maxIterations, ...
        'Repeat', rep, 'RepeatTotal', cap.nReps, 'Progress', cap.done / cap.total);
end
lvl = 20 * log10(max(mean(m, 1, 'omitnan'), eps));
end


% ------------------------------------------------------------------------ %
function [E, offset] = shape_error_(A, T, two, limited)
% Error of a measured shape against the target after removing the one level
% offset that minimizes the worst two-sided error. Points a limit is holding
% are left out of the alignment, so an unreachable corner does not drag the
% rest of the curve off the target to split the difference.
use = two & ~limited;
if ~any(use)
    use = two;
end
d = A(use) - T(use);
offset = (max(d) + min(d)) / 2;
E = A - offset - T;
end


% ------------------------------------------------------------------------ %
function e = judged_max_(Aal, T, bound, two)
% Worst error by the rule in the header: two-sided where the target is
% judged, one-sided against the judging depth below it.
err = abs(Aal - T);
err(~two) = max(Aal(~two) - bound(~two), 0);
e = max(err);
end


% ------------------------------------------------------------------------ %
function y = smooth_(y, freqs, octaves)
% Fractional-octave moving mean; SamplePoints in log2(Hz) keeps the window a
% constant fraction of an octave.
if octaves > 0
    y = movmean(y, octaves, 'SamplePoints', log2(freqs));
end
end


% ------------------------------------------------------------------------ %
function [C, limited, hit, top] = clamp_(C, freqs, pass, lim)
% Apply the protection limits to a required filter gain (dB, relative).
%
% The boost ceiling is stated against the mean passband gain of the filter
% that results, which the ceiling itself lowers, so the two are settled
% together: the mean only falls from one pass to the next and is bounded
% below, so a few passes reach it.
noBoost = freqs < lim.NoBoostBelowHz | freqs > lim.NoBoostAboveHz;   % NaN: no zone
c1 = C;
for k = 1:25
    cRef = mean(c1(pass));
    top  = cRef + lim.MaxBoostDb + zeros(size(C));
    top(noBoost) = cRef;
    cNext = min(C, top);
    if max(abs(cNext - c1)) < 1e-3
        c1 = cNext;
        break
    end
    c1 = cNext;
end
c2 = max(c1, max(c1) - lim.MaxCutDb);

TOL = 0.01;
hit = strings(1, 0);
if any(C(~noBoost) - c1(~noBoost) > TOL), hit(end + 1) = "MaxBoostDb"; end
if any(C(noBoost)  - c1(noBoost)  > TOL), hit(end + 1) = "NoBoost band"; end
if any(c2 - c1 > TOL),                    hit(end + 1) = "MaxCutDb"; end

limited = abs(c2 - C) > TOL;
C = c2;
end


% ------------------------------------------------------------------------ %
function [filt, gd] = design_(obj, C, freqs, fGrid, pass, nCoef, fs, nyq, method)
% Required gain (dB on the measurement grid) -> FIR. Outside the fitted band
% the filter holds its edge value, but never above the mean passband gain: no
% lift where nothing was measured.
cRef = mean(C(pass));
cg   = interp1(log2(freqs), C, log2(fGrid), 'pchip');
cg(1)   = C(1);
cg(end) = C(end);

f = [0, fGrid, nyq];
g = [min(cg(1), cRef), cg, min(cg(end), cRef)];
g = g - max(g);                       % peak-referenced: the filter only attenuates

[filt, gd] = obj.arbmag_fir_(f(:), 10 .^ (g(:) / 20), nCoef - 1, fs, method);
end


% ------------------------------------------------------------------------ %
function report_(fcn, run)
% Hand the running record to the host's callback, which must not be able to
% cost a measurement.
if isempty(fcn)
    return
end
try
    fcn(run);
catch ME
    stimgen.util.vprintf(0, 1, 'Shaped filter: the IterationFcn callback failed.');
    stimgen.util.vprintf(0, 1, ME);
end
end


% ------------------------------------------------------------------------ %
function g = filter_db_(filt, freqs, fs)
% The designed filter's own magnitude at the measurement grid, in dB.
h = freqz(filt, freqs, fs);
g = 20 * log10(max(abs(h(:)), eps));
end


% ------------------------------------------------------------------------ %
function results = search_taps_(obj, target, options)
% The MaxCoefficients search: the fewest taps, no more than N, that pass.
% Each candidate is a whole fit made by fit_shaped_filter itself with
% Store=false; the one chosen is stored here, once.
fs = obj.Fs;
if ~isfinite(fs) || fs <= 0
    error('stimgen:calibration:Engine:noSampleRate', ...
        'Fitting a shaped filter needs a sample rate, which comes from the hardware adapter.');
end

nMax = options.MaxCoefficients;
if mod(nMax, 2) == 0
    nMax = nMax - 1;        % odd, and never more than was allowed
end
if nMax < 3
    error('stimgen:calibration:Engine:badFilterLength', ...
        'MaxCoefficients must be at least 3.');
end
ladder = 2 .^ (1:24) + 1;
ladder = ladder(ladder >= options.MinCoefficients & ladder < nMax);
cands  = [ladder, nMax];

inner = options;
inner.MaxCoefficients = 0;
inner.Store = false;
if isempty(inner.FrequencyRange)
    % One band for every length: the one the longest filter would get.
    inner.FrequencyRange = [max(100, 2 * fs / nMax), 0.9 * fs / 2];
end

obj.FinishRequested_ = false;
obj.ShapedSearchActive_ = true;
done = onCleanup(@() end_search_(obj));

res     = cell(1, numel(cands));
tried   = zeros(1, 0);
stopped = false;

% The longest first: if it cannot pass, nothing shorter is worth the time.
k = numel(cands);
[res{k}, stopped] = fit_candidate_(obj, target, inner, cands, k, numel(tried) + 1);
tried(end + 1) = k;

if ~stopped && res{k}.fit.passed
    lo = 1;
    hi = k;
    while lo < hi
        mid = floor((lo + hi) / 2);
        [res{mid}, stopped] = fit_candidate_(obj, target, inner, cands, mid, numel(tried) + 1);
        tried(end + 1) = mid; %#ok<AGROW>
        if stopped
            break
        end
        if res{mid}.fit.passed
            hi = mid;
        else
            lo = mid + 1;
        end
    end
end

% The shortest that passed; failing that, the longest, which is the best
% answer there is to "can this be done in N taps".
passedAt = false(1, numel(cands));
for i = tried
    passedAt(i) = ~isempty(res{i}.filter) && res{i}.fit.passed;
end
pick = find(passedAt, 1, 'first');
if isempty(pick)
    pick = k;
end
results = res{pick};

results.search = struct( ...
    'maxCoefficients', options.MaxCoefficients, ...
    'candidates',      cands, ...
    'tried',           cands(tried), ...
    'passed',          passedAt(tried), ...
    'max_error_db',    cellfun(@(r) r.fit.max_error_db, res(tried)), ...
    'found',           any(passedAt), ...
    'stopped',         stopped);

if isempty(results.filter)
    return      % stopped before any filter was measured: nothing to store
end
if options.Store
    cd = obj.commit_cal_data_();
    cd.shapedFilter = results;
    obj.CalibrationData = cd;
end

if results.search.found && stopped
    % Stopped before the shorter lengths were all tried: this is the shortest
    % seen to pass, not necessarily the shortest that would.
    stimgen.util.vprintf(1, 1, ...
        ['Shaped filter tap search stopped early: %d taps is the shortest length that ' ...
         'passed so far (tried %s of %s). A shorter one may also pass.'], ...
        results.design.numCoefficients, mat2str(results.search.tried), ...
        mat2str(results.search.candidates));
elseif results.search.found
    stimgen.util.vprintf(1, ...
        'Shaped filter tap search: %d taps is the fewest of %d or less that passes (tried %s).', ...
        results.design.numCoefficients, options.MaxCoefficients, mat2str(results.search.tried));
else
    stimgen.util.vprintf(1, 1, ...
        ['Shaped filter tap search: no length up to %d taps met the tolerance ' ...
         '(worst error %.1f dB at %d taps). That fit was kept.'], ...
        options.MaxCoefficients, results.fit.max_error_db, results.design.numCoefficients);
end
end


% ------------------------------------------------------------------------ %
function [r, stopped] = fit_candidate_(obj, target, inner, cands, k, step)
% One length of the search, as a whole fit. The host's callback is handed the
% same record as ever, with where the search stands added.
inner.NumCoefficients = cands(k);
userFcn = inner.IterationFcn;
if ~isempty(userFcn)
    inner.IterationFcn = @(run) userFcn(tag_search_(run, step, cands));
end
stimgen.util.vprintf(1, 'Shaped filter tap search: trying %d taps...', cands(k));
args = namedargs2cell(inner);
r = obj.fit_shaped_filter(target, args{:});
% A stop asked for during this fit ended it; it ends the search too, even
% when the fit happened to converge in the same measurement.
stopped = obj.FinishRequested_ || r.fit.stopReason == "stoppedEarly";
end


% ------------------------------------------------------------------------ %
function run = tag_search_(run, step, cands)
run.search_step = step;
run.search_candidates = cands;
end


% ------------------------------------------------------------------------ %
function end_search_(obj)
% Runs from an onCleanup, so it must not throw.
if isvalid(obj)
    obj.ShapedSearchActive_ = false;
    obj.FinishRequested_ = false;
end
end
