function calibrate_tones(obj, freqs, repeatCount, options)
% calibrate_tones(obj)
% calibrate_tones(obj, freqs)
% calibrate_tones(obj, freqs, repeatCount)
% calibrate_tones(obj, freqs, repeatCount, Name=Value)
%
% Sweep across frequencies and build the tone calibration LUT.
% An abort (error or cancel) leaves any prior tone table untouched. A
% successful run replaces it and drops what was derived from it (see
% drop_stale_dependents_).
%
% The sweep is pregenerated as one train of gated tone bursts separated by
% silence and played with a single play_and_record per repeat, instead of one
% hardware transaction per frequency. Each burst is then recovered from the
% recording at its known position -- offset by the rig's conduction delay,
% measured from a probe click embedded at the head of that same acquisition
% (see add_click_probe_/click_latency_) -- and measured spectrally over its
% steady-state middle with the same flat-top periodogram estimate the
% per-frequency version used, so the LUT stays on its original scale. The
% probe rides in the record it corrects because acquisition latency is only
% guaranteed within a record; it can differ with record length and buffer
% size. If a record's probe cannot be trusted (no click response above the
% noise), that record falls back to whole-record cross-correlation.
%
% Because the bursts are separated in time rather than in frequency, the
% analysis holds for any frequency list: adjacent points may sit closer
% together than their spectral lobes are wide.
%
% Long sweeps are split into consecutive trains no longer than
% MaxSequenceDuration. The excitation has to fit the hardware output buffer,
% which for an RPvds circuit is a fixed allocation sized in the .rcx.
%
% Parameters:
%   freqs       - (1,:) double frequency vector in Hz (default: 50-point
%                 log sweep from 100 Hz to Nyquist)
%   repeatCount - (1,1) double positive integer number of times each train
%                 is played; per-frequency measurements are averaged
%   BurstDuration       - (1,1) double burst length in seconds (default 0.1)
%   GapDuration         - (1,1) double silence between bursts in seconds
%                         (default 0.05). Doubles as the bound on the delay
%                         search, so raise it for a device whose round-trip
%                         latency exceeds it.
%   MaxSequenceDuration - (1,1) double longest single train in seconds
%                         (default 2)
arguments
    obj
    freqs (1,:) double = []
    repeatCount (1,1) double {mustBeInteger,mustBePositive,mustBeFinite} = 1
    options.BurstDuration (1,1) double {mustBePositive,mustBeFinite} = 0.1
    options.GapDuration (1,1) double {mustBePositive,mustBeFinite} = 0.05
    options.MaxSequenceDuration (1,1) double {mustBePositive,mustBeFinite} = 2
end
obj.assert_adapter_();
obj.reset_cancel_();
fs = obj.Fs;

usedDefault = isempty(freqs);
if usedDefault
    freqs = 100 .* 2.^(linspace(0, 9, 50));
end

% A tone at or above Fs/2 cannot be produced: the samples describe its alias,
% and the reading taken "at" the frequency asked for is of whatever sits in
% that bin. The default list was always trimmed; a list handed in was played
% as given and its points stored, which also widened the table's apparent
% span, so a lookup there raised no extrapolation warning either.
unusable = ~(freqs > 0) | ~isfinite(freqs) | freqs >= fs * 0.5;
if any(unusable)
    if ~usedDefault
        stimgen.util.vprintf(0, 1, ...
            ['Tone calibration: dropped %d frequency(ies) outside 0 < f < Fs/2 ' ...
             '(%g Hz), which cannot be produced at this rate: %s'], ...
            nnz(unusable), fs * 0.5, mat2str(freqs(unusable), 6));
    end
    freqs = freqs(~unusable);
end
if isempty(freqs)
    error('stimgen:calibration:Engine:noUsableFrequencies', ...
        'No tone calibration frequency lies below Fs/2 (%g Hz).', fs * 0.5);
end

% One table row per frequency, in ascending order. compute_adjusted_voltage
% interpolates the table with makima, which needs distinct abscissae, so a
% repeated frequency would build a table that cannot be looked up at all --
% after the whole sweep had been played. The repeat adds nothing a higher
% repeatCount does not do properly, so it is dropped up front and said so.
nAsked = numel(freqs);
freqs  = unique(freqs);
if numel(freqs) < nAsked
    stimgen.util.vprintf(0, 1, ...
        'Tone calibration: dropped %d duplicate frequency(ies); %d distinct remain.', ...
        nAsked - numel(freqs), numel(freqs));
end

burstDur = options.BurstDuration;
gapDur   = options.GapDuration;

% Smallest possible train is the leading gap plus one burst and its own gap.
strideDur = burstDur + gapDur;
if gapDur + strideDur > options.MaxSequenceDuration
    error('stimgen:calibration:Engine:sequenceTooLong', ...
        ['MaxSequenceDuration (%g s) cannot hold one %g s burst with its %g s ' ...
         'gaps. Raise MaxSequenceDuration or shorten BurstDuration.'], ...
        options.MaxSequenceDuration, burstDur, gapDur);
end
burstsPerTrain = floor((options.MaxSequenceDuration - gapDur) / strideDur);

n         = numel(freqs);
tone_data = obj.empty_table_(n);
% Every abscissa up front, levels still NaN: that is what lets the monitor
% draw the points still to come alongside the ones already measured.
tone_data.x = freqs(:).';
toneMeasAll = nan(repeatCount, n);
toneSnrAll = nan(repeatCount, n);
toneNoiseFloorAll = nan(repeatCount, n);
toneThdAll = nan(repeatCount, n);
toneH2All = nan(repeatCount, n);
toneH3All = nan(repeatCount, n);
toneHeadroomAll = repmat(stimgen.calibration.Engine.empty_headroom_(), repeatCount, n);

maxLag = max(round(gapDur * fs), 1);

% Axis metadata for the live table; identical on every update of this run.
axisMeta = {'XLabel', "frequency (Hz)", 'XScale', "log", 'XFactor', 1};

% The drive for this whole sweep, read once. ExcitationVoltage is a setting,
% and the engine pumps the event queue between measurements (throw_if_cancelled_),
% so a host can change it while the sweep runs. Every excitation is played at
% this value and every point is solved from it; a change made meanwhile
% applies to the next sweep.
excV = obj.ExcitationVoltage;
obj.check_sweep_start_("tone", excV);

obj.begin_run_();
obj.emit_live_("tone", "start", 'Table', tone_data, 'Total', n, ...
    'RepeatTotal', repeatCount, axisMeta{:});

try
    trainStarts = 1:burstsPerTrain:n;
    % Conduction delays actually used, one per acquisition, for the
    % committed metrics. NaN marks an acquisition that fell back to
    % whole-record cross-correlation.
    delayAll = nan(repeatCount, numel(trainStarts));

    for b = 1:numel(trainStarts)
        obj.throw_if_cancelled_();
        idx = trainStarts(b) : min(trainStarts(b) + burstsPerTrain - 1, n);

        [seq, schedule] = obj.build_tone_sequence_(freqs(idx), burstDur, gapDur);
        % The probe click at the head of the record is what measures the
        % conduction delay for this acquisition. Embedded rather than
        % measured once up front because acquisition latency is only
        % guaranteed within a record: it can differ with record length and
        % buffer size, so a delay from a separate short probe record need
        % not hold for this train. GapDuration bounds the delay search --
        % it is the largest delay the segmentation can absorb.
        [seq, xClick, schedule, regionEnd] = obj.add_click_probe_(seq, schedule, maxLag);
        x = excV .* seq;
        obj.ExcitationSignal = x;

        stimgen.util.vprintf(1, '[%d/%d] Tone train: %d bursts, %.3f-%.3f kHz, %.2f s', ...
            b, numel(trainStarts), numel(idx), ...
            freqs(idx(1))/1000, freqs(idx(end))/1000, numel(x)/fs);

        for rep = 1:repeatCount
            obj.throw_if_cancelled_();
            response = obj.Adapter.play_and_record(x);
            response = obj.ac_couple_response_(response(:).');
            obj.ResponseSignal = response;

            % This record's own probe click sets the lag its windows are
            % cut with; nothing is assumed about any other record.
            delayInfo = obj.click_latency_(xClick, response, maxLag, regionEnd);
            obj.ConductionDelay = delayInfo;
            if delayInfo.valid
                lag = delayInfo.delay_samples;
                delayAll(rep, b) = delayInfo.delay_s;
                stimgen.util.vprintf(2, 'Train %d rep %d: conduction delay %.2f ms', ...
                    b, rep, delayInfo.delay_s * 1e3);
            else
                stimgen.util.vprintf(0, 1, ...
                    ['Train %d rep %d: the probe click could not measure the ' ...
                     'conduction delay; falling back to whole-record ' ...
                     'cross-correlation. Analysis windows may include ' ...
                     'pre-response samples. If the delay exceeds the %.1f ms ' ...
                     'search bound, increase GapDuration.'], b, rep, gapDur * 1e3);
                [lag, atBound] = obj.align_response_(x, response, maxLag);
                if atBound
                    stimgen.util.vprintf(0, 1, ...
                        ['Response delay reached the %.1f ms search bound; burst ' ...
                         'segmentation may be off. Increase GapDuration.'], gapDur * 1e3);
                end
            end
            % Marked so the waveform panel scales to the bursts rather than
            % to the click, which plays at the full excitation voltage.
            obj.ResponseProbeSpan = obj.probe_response_span_(regionEnd, lag, numel(response));

            for k = 1:numel(idx)
                obj.throw_if_cancelled_();
                i = idx(k);
                s = schedule(k);

                [exBurst, rsBurst, rsSteady, steadySpan] = ...
                    obj.extract_burst_(x, response, s, lag);

                toneMeasAll(rep, i) = stimgen.calibration.Engine.spectral_rms( ...
                    rsSteady, freqs(i), fs, Spectral=obj.spectral_options());
                [toneNoiseFloorAll(rep, i), toneSnrAll(rep, i)] = ...
                    obj.estimate_noise_snr_(rsSteady, fs, freqs(i));
                [toneThdAll(rep, i), toneH2All(rep, i), toneH3All(rep, i)] = ...
                    obj.estimate_harmonics_(rsSteady, fs, freqs(i));
                toneHeadroomAll(rep, i) = obj.estimate_headroom_(exBurst, rsBurst);

                % One update per burst, carrying the span it was measured
                % over. A whole train is a single record, so without the span
                % the waveform panel could not show which burst a level came
                % from -- and mis-segmentation is the failure this sweep is
                % most prone to.
                %
                % Trains are measured train-major, not point-major, so the
                % progress is stated outright rather than inferred from the
                % point index. RunProgress is published whether or not live
                % plots are on: a host shows "point i of n" either way.
                done = (b - 1) * repeatCount + (rep - 1) + k / numel(idx);
                obj.note_progress_("tone", "measure", 'Index', i, 'Total', n, ...
                    'Repeat', rep, 'RepeatTotal', repeatCount, ...
                    'Progress', done / (numel(trainStarts) * repeatCount));
                if obj.ShowLivePlots
                    mAvg = mean(toneMeasAll(1:rep, i), 'omitnan');
                    [splRep, voltRep] = obj.compute_spl_voltage_(mAvg, "specfreq", excV);
                    tone_data.measurement(i) = mAvg;
                    tone_data.spl_db(i)      = splRep;
                    tone_data.voltage(i)     = voltRep;
                    tone_data.sd_db          = obj.level_sd_db_(toneMeasAll);

                    obj.emit_live_("tone", "measure", 'Table', tone_data, ...
                        'Span', steadySpan, ...
                        'Markers', freqs(i) .* [1 2 3], ...
                        'MarkerLabels', ["f0" "2f0" "3f0"], ...
                        'Index', i, 'Total', n, ...
                        'Repeat', rep, 'RepeatTotal', repeatCount, ...
                        'Progress', done / (numel(trainStarts) * repeatCount), ...
                        axisMeta{:}, ...
                        'Metrics', struct('spl_db', splRep, 'voltage', voltRep, ...
                                          'clipping', toneHeadroomAll(rep, i).responseClippingLikely, ...
                                          'snr_db', toneSnrAll(rep, i), ...
                                          'thd_db', toneThdAll(rep, i), ...
                                          'h2_db', toneH2All(rep, i), ...
                                          'h3_db', toneH3All(rep, i)));
                end
            end
        end
    end

    for i = 1:n
        m = mean(toneMeasAll(:, i), 'omitnan');
        [spl, volt] = obj.compute_spl_voltage_(m, "specfreq", excV);
        tone_data.measurement(i) = m;
        tone_data.spl_db(i)      = spl;
        tone_data.voltage(i)     = volt;
    end
catch ME
    % Abort: discard this run's partial data. Nothing above writes
    % CalibrationData, so the table from before the run stays as it was.
    stimgen.util.vprintf(0, 2, 'Tone calibration aborted; any previous tone table is unchanged: %s', ME.message);
    rethrow(ME);
end

% Commit only on full success.
% Median and spread over acquisitions: the spread is the record of how much
% the latency actually moved between records, which is the very thing the
% embedded probe exists to absorb. NaN means every acquisition fell back to
% cross-correlation.
conductionDelayS   = median(delayAll(:), 'omitnan');
conductionDelaySdS = std(delayAll(:), 'omitnan');
stimgen.util.vprintf(1, ...
    'Conduction delay over %d acquisition(s): median %.2f ms, sd %.3f ms', ...
    nnz(isfinite(delayAll)), conductionDelayS * 1e3, conductionDelaySdS * 1e3);
cd_out = obj.commit_cal_data_();
toneSensitivity = tone_data.spl_db(:) - 20*log10(max(excV, eps));
toneRepeatability = obj.repeatability_stats_(toneMeasAll);
toneHeadroom = obj.aggregate_headroom_(toneHeadroomAll(:));
toneNoiseFloor = mean(toneNoiseFloorAll, 1, 'omitnan');
toneSnr = mean(toneSnrAll, 1, 'omitnan');
toneThd = mean(toneThdAll, 1, 'omitnan');
toneH2 = mean(toneH2All, 1, 'omitnan');
toneH3 = mean(toneH3All, 1, 'omitnan');

% One train mixes every frequency, so a whole-record thd() is meaningless
% here; summarize the per-burst figures instead.
obj.ResponseTHD = median(toneThd, 'omitnan');

cd_out.tone = struct( ...
    'frequency',   freqs(:), ...
    'measurement', tone_data.measurement(:), ...
    'spl_db',      tone_data.spl_db(:), ...
    'voltage',     tone_data.voltage(:), ...
    'normative_db', obj.NormativeValue, ...
    'mic_sensitivity', obj.MicSensitivity, ...
    'mic_sensitivity_known', obj.MicSensitivityKnown, ...
    'measured_on', datetime('now'), ...
    'sample_rate', fs, ...
    'burst_duration', burstDur, ...
    'gap_duration',   gapDur, ...
    'conduction_delay_s',    conductionDelayS, ...
    'conduction_delay_sd_s', conductionDelaySdS, ...
    'metrics', struct( ...
        'frequency_response_hz', freqs(:), ...
        'frequency_response_db_spl', tone_data.spl_db(:), ...
        'calibrated_level_sensitivity_db_per_v', toneSensitivity, ...
        'noise_floor_db', toneNoiseFloor(:), ...
        'snr_db', toneSnr(:), ...
        'thd_db', toneThd(:), ...
        'h2_db', toneH2(:), ...
        'h3_db', toneH3(:), ...
        'repeatability', toneRepeatability, ...
        'clipping_headroom', toneHeadroom));
cd_out = obj.drop_stale_dependents_(cd_out, "tone");
obj.CalibrationData = cd_out;
obj.CalibrationTimestamp = datetime('now');
obj.stamp_measurement_();
obj.report_sweep_clipping_("tone", toneHeadroom);

tone_data.sd_db = obj.level_sd_db_(toneMeasAll);
obj.emit_live_("tone", "done", 'Table', tone_data, ...
    'Index', n, 'Total', n, 'Repeat', repeatCount, 'RepeatTotal', repeatCount, ...
    'Progress', 1, axisMeta{:});

stimgen.util.vprintf(1, 'Tone calibration complete. %d points over %g-%g Hz in %d train(s) x %d repeat(s)', ...
    n, freqs(1), freqs(end), numel(trainStarts), repeatCount);
end
