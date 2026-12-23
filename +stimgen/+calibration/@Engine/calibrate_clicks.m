function calibrate_clicks(obj, durs, repeatCount, options)
% calibrate_clicks(obj)
% calibrate_clicks(obj, durs)
% calibrate_clicks(obj, durs, repeatCount)
%
% Sweep across click durations and build the click calibration LUT.
% An abort (error or cancel) leaves any prior click table untouched. A
% successful run replaces it and drops what was derived from it (see
% drop_stale_dependents_).
%
% Durations shorter than one sample at the current Fs cannot be rendered, so
% they are dropped with a message rather than aborting the sweep partway
% through on ClickTrain's assertion.
%
% Parameters:
%   durs - (1,:) double click durations in seconds
%          (default: 10-point octave series, 10 us .. 5.12 ms)
%   repeatCount - (1,1) double positive integer number of
%                 measurements to average per duration
%   RecordDuration - (1,1) double length of each record in seconds (default
%                    0.05). The click is played 10 ms in, so the record
%                    holds the response only if the rig's round-trip latency
%                    is under RecordDuration less 10 ms and the click.
%                    Raise it for a device with more latency than that; a
%                    click that is not in the record is refused (below).
arguments
    obj
    durs (1,:) double = []
    repeatCount (1,1) double {mustBeInteger,mustBePositive,mustBeFinite} = 1
    options.RecordDuration (1,1) double {mustBeFinite, ...
        mustBeGreaterThan(options.RecordDuration, 0.02)} = 0.05
end

% A response whose peak does not stand this far above the peak its record's
% own noise would reach (click_snr_) is not a measured click.
MIN_CLICK_SNR_DB = 6;
obj.assert_adapter_();
obj.reset_cancel_();
fs = obj.Fs;

if isempty(durs)
    % Fixed durations rather than sample counts, so the same sweep is
    % requested regardless of the rig's sample rate.
    durs = 2.^(0:9) .* 10e-6;
end

% Distinct and ascending, for the same reason calibrate_tones uniques its
% frequencies: the LUT is interpolated with makima, which cannot take a
% repeated abscissa.
%
% A click is a whole number of samples (ClickTrain renders round(fs*dur)), so
% the table is keyed on the duration actually played. Keyed on the duration
% typed, 30 us at 48 kHz was one 20.8 us sample stored as the voltage "for
% 30 us". Durations under half a sample stay as typed; they are dropped below.
nAsked = numel(durs);
playable = round(fs .* durs) >= 1;
durs(playable) = round(fs .* durs(playable)) ./ fs;
durs   = unique(durs);
if numel(durs) < nAsked
    stimgen.util.vprintf(0, 1, ...
        'Click calibration: dropped %d duplicate duration(s); %d distinct remain.', ...
        nAsked - numel(durs), numel(durs));
end

% ClickTrain renders round(fs*dur) samples and requires at least one.
minDur     = 0.5 / fs;
resolvable = round(fs .* durs) >= 1;
if ~any(resolvable)
    error('stimgen:calibration:Engine:unresolvableClickDurations', ...
        'No requested click duration reaches one sample at Fs = %.0f Hz (minimum %.2f us).', ...
        fs, minDur*1e6);
end
if ~all(resolvable)
    stimgen.util.vprintf(0, 1, ...
        'Skipping %d click duration(s) below one sample at Fs = %.0f Hz (minimum %.2f us): %s', ...
        sum(~resolvable), fs, minDur*1e6, ...
        char(strjoin(compose('%.2f us', durs(~resolvable)*1e6).', ', ')));
    durs = durs(resolvable);
end

% Everything is set at construction, before the listeners attach: the class
% default ClickDuration (20 us) is less than one sample at the lower TDT
% rates, so assigning Fs to an already-listening object would fail
% update_signal -- downgraded under the listener to one warning per property
% assigned here -- until the first real duration lands.
so = stimgen.ClickTrain('Fs', fs, 'ClickDuration', durs(1), ...
    'Duration', options.RecordDuration, 'Rate', min(1, 1 / (2 * options.RecordDuration)), ...
    'WindowFcn', "", 'OnsetDelay', 0.01);

n          = numel(durs);
click_data = obj.empty_table_(n);
% Every abscissa up front, levels still NaN: that is what lets the monitor
% draw the points still to come alongside the ones already measured.
click_data.x = durs(:).';
clickMeasAll = nan(repeatCount, n);
clickSnrAll = nan(repeatCount, n);
clickNoiseFloorAll = nan(repeatCount, n);
clickHeadroomAll = repmat(stimgen.calibration.Engine.empty_headroom_(), repeatCount, n);

% Axis metadata for the live table; identical on every update of this run.
axisMeta = {'XLabel', "click duration (\mus)", 'XScale', "log", 'XFactor', 1e6};

% The drive for this whole sweep, read once. ExcitationVoltage is a setting,
% and the engine pumps the event queue between measurements (throw_if_cancelled_),
% so a host can change it while the sweep runs. Every excitation is played at
% this value and every point is solved from it; a change made meanwhile
% applies to the next sweep.
excV = obj.ExcitationVoltage;
obj.check_sweep_start_("click", excV);

obj.begin_run_();
obj.emit_live_("click", "start", 'Table', click_data, 'Total', n, ...
    'RepeatTotal', repeatCount, axisMeta{:});

try
    for i = 1:n
        obj.throw_if_cancelled_();
        stimgen.util.vprintf(1, '[%d/%d] Calibrating click %.2f μs', i, n, durs(i)*1e6);
        so.ClickDuration = durs(i);
        so.update_signal();

        y = excV .* so.Signal;
        obj.ExcitationSignal = y;

        m = 0;
        for rep = 1:repeatCount
            obj.throw_if_cancelled_();
            mRep = obj.measure_(y, "peak");
            m = m + mRep;
            clickMeasAll(rep, i) = mRep;
            response = obj.ResponseSignal;
            % The noise floor is the record's spectral median, as for the
            % other tables. The SNR is not taken from that spectrum: with no
            % tone to look for, estimate_noise_snr_ returns how peaked the
            % spectrum is, which says nothing about a click (see click_snr_).
            clickNoiseFloorAll(rep, i) = obj.estimate_noise_snr_(response, fs, nan);
            clickSnrAll(rep, i) = obj.click_snr_(y, response);
            clickHeadroomAll(rep, i) = obj.estimate_headroom_(y, response);

            % Publish the running average rather than waiting for the point to
            % finish: on a many-pass run that is the difference between a curve
            % that grows steadily and one that stalls for seconds at a time.
            % Progress is published regardless of live plots; points are
            % measured point-major, every pass of one before the next.
            obj.note_progress_("click", "measure", 'Index', i, 'Total', n, ...
                'Repeat', rep, 'RepeatTotal', repeatCount, ...
                'Progress', ((i - 1) * repeatCount + rep) / (n * repeatCount));
            if obj.ShowLivePlots
                mAvg = mean(clickMeasAll(1:rep, i), 'omitnan');
                [splRep, voltRep] = obj.compute_spl_voltage_(mAvg, "peak", excV);
                click_data.measurement(i) = mAvg;
                click_data.spl_db(i)      = splRep;
                click_data.voltage(i)     = voltRep;
                click_data.sd_db          = obj.level_sd_db_(clickMeasAll);
                obj.emit_live_("click", "measure", 'Table', click_data, ...
                    'Index', i, 'Total', n, ...
                    'Repeat', rep, 'RepeatTotal', repeatCount, axisMeta{:}, ...
                    'Metrics', struct('spl_db', splRep, 'voltage', voltRep, ...
                                      'snr_db', clickSnrAll(rep, i)));
            end
        end
        % The level is the record's peak, whatever that peak is. If the
        % click is not in the record -- the rig's latency carried it past
        % the end, or nothing came back at all -- the peak is the noise's,
        % and it used to be stored as the click's level and solved into a
        % voltage. Refuse instead; the abort below leaves any earlier table
        % as it was.
        snrPoint = mean(clickSnrAll(:, i), 'omitnan');
        if isfinite(snrPoint) && snrPoint < MIN_CLICK_SNR_DB
            error('stimgen:calibration:Engine:noClickResponse', ...
                ['No response to the %.4g us click stands out of its record''s noise ' ...
                 '(peak %.1f dB over the noise''s; %g dB is the least taken as a click). ' ...
                 'Either the response did not come back -- check the speaker, the ' ...
                 'microphone and ExcitationVoltage -- or the rig''s latency carried it ' ...
                 'past the end of the %.0f ms record: raise RecordDuration.'], ...
                durs(i) * 1e6, snrPoint, MIN_CLICK_SNR_DB, options.RecordDuration * 1e3);
        end

        m = m ./ repeatCount;
        [spl, volt] = obj.compute_spl_voltage_(m, "peak", excV);

        click_data.measurement(i) = m;
        click_data.spl_db(i)      = spl;
        click_data.voltage(i)     = volt;
    end
catch ME
    % Abort: discard this run's partial data. Nothing above writes
    % CalibrationData, so the table from before the run stays as it was.
    stimgen.util.vprintf(0, 2, 'Click calibration aborted; any previous click table is unchanged: %s', ME.message);
    rethrow(ME);
end

cd_out = obj.commit_cal_data_();
clickSensitivity = click_data.spl_db(:) - 20*log10(max(excV, eps));
clickRepeatability = obj.repeatability_stats_(clickMeasAll);
clickHeadroom = obj.aggregate_headroom_(clickHeadroomAll(:));
clickNoiseFloor = mean(clickNoiseFloorAll, 1, 'omitnan');
clickSnr = mean(clickSnrAll, 1, 'omitnan');
% No distortion figures: a click is an impulse, with no fundamental for a
% THD to be referred to, so thd() on its record measured nothing a click table
% can use. Tables saved before this carry thd_db/h2_db/h3_db; they load
% unchanged and are not displayed.
cd_out.click = struct( ...
    'duration',    durs(:), ...
    'measurement', click_data.measurement(:), ...
    'spl_db',      click_data.spl_db(:), ...
    'voltage',     click_data.voltage(:), ...
    'normative_db', obj.NormativeValue, ...
    'mic_sensitivity', obj.MicSensitivity, ...
    'mic_sensitivity_known', obj.MicSensitivityKnown, ...
    'measured_on', datetime('now'), ...
    'sample_rate', fs, ...
    'metrics', struct( ...
        'calibrated_level_sensitivity_db_per_v', clickSensitivity, ...
        'noise_floor_db', clickNoiseFloor(:), ...
        'snr_db', clickSnr(:), ...
        'repeatability', clickRepeatability, ...
        'clipping_headroom', clickHeadroom));
cd_out = obj.drop_stale_dependents_(cd_out, "click");
obj.CalibrationData = cd_out;
obj.CalibrationTimestamp = datetime('now');
obj.stamp_measurement_();
obj.report_sweep_clipping_("click", clickHeadroom);

click_data.sd_db = obj.level_sd_db_(clickMeasAll);
obj.emit_live_("click", "done", 'Table', click_data, ...
    'Index', n, 'Total', n, 'Repeat', repeatCount, 'RepeatTotal', repeatCount, ...
    'Progress', 1, axisMeta{:});
end
