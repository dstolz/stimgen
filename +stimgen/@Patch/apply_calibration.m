function apply_calibration(obj)
% apply_calibration(obj)
% Apply calibration according to CalibrationMode.
%
% The base implementation picks the LUT lookup key by switching on
% CalibrationType and reading a hardcoded property name (Frequency,
% ClickDuration, StartFrequency/StopFrequency). A patch has no fixed property
% layout, so it overrides the whole method the way stimgen.SoundFile does, and
% like SoundFile it reaches the tone LUT through
% compute_adjusted_voltage("filter", value, level), which substitutes
% ReferenceFrequency when value is not finite.
%
% Modes:
%   "Filtered" - equalize with the measured FIR, then scale to the level.
%                Right for broadband or composite patches.
%   "Tone"     - scalar LUT lookup at AnchorFrequency. When AnchorFrequency is
%                0 the anchor is taken from the output chain's dominant
%                oscillator, falling back to the spectral centroid.
%   "None"     - leave the normalized waveform alone.

if ~obj.ApplyCalibration || obj.temporarilyDisableSignalMods
    return
end
if obj.CalibrationMode == "None" || isempty(obj.Signal)
    return
end

C = obj.Calibration;
if ~isa(C, 'stimgen.StimCalibration') || isempty(C.CalibrationData)
    if obj.calibrationWarningIssued
        stimgen.util.vprintf(2, 1, 'No calibration data available for stim');
    else
        stimgen.util.vprintf(0, 1, 'No calibration data available for stim');
        obj.calibrationWarningIssued = true;
    end
    return
end

fs    = double(obj.selected_value("Fs"));
level = double(obj.get_selected_property_value_("SoundLevel"));
y     = obj.Signal;

switch obj.CalibrationMode
    case "Filtered"
        % The equalizer, or the shaped filter when the stimulus chose it
        % (stimgen.util.output_filter_view).
        try
            calData = stimgen.util.output_filter_view(C.CalibrationData, obj.OutputFilter);
        catch ME
            obj.Signal = [];
            rethrow(ME);
        end
        if ~isfield(calData, 'filter') || isempty(calData.filter)
            obj.Signal = [];   % not the uncalibrated waveform
            error('stimgen:Patch:NoEqualizer', ...
                ['Calibration mode "Filtered" needs an equalization filter, but the ' ...
                 'loaded calibration has none. Use "Tone" or "None", or load a ' ...
                 'calibration that includes a filter.']);
        end

        % The taps realize their designed response only at the rate they were
        % fitted for. Drop the waveform as well as raising, for the reason
        % given in StimType.apply_calibration.
        try
            stimgen.util.assert_filter_rate(calData, fs);
        catch ME
            obj.Signal = [];
            rethrow(ME);
        end

        % Equalize in place: same length, same onset sample.
        y = stimgen.util.filter_aligned(calData.filter, y, ...
            round(calData.filterGrpDelay));

        % NaN -> the Engine anchors the level to ReferenceFrequency, the
        % right anchor once the spectrum is flat.
        value = NaN;

    case "Tone"
        value = obj.anchor_frequency_(y, fs);

    otherwise
        error('stimgen:Patch:UnknownCalibrationMode', ...
            'Unknown calibration mode "%s".', obj.CalibrationMode);
end

% Filtering changes the amplitude, so renormalize before scaling to volts.
% This is why gating must come after calibration everywhere in this package.
% The LUT voltage is a sine's peak: a peak-referenced patch is scaled to it
% as it stands, an rms-referenced one is given that sine's rms.
y = normalize_to_reference_(y, obj.LevelReference);
if obj.LevelReference == "rms"
    y = y .* stimgen.calibration.Engine.LutRmsPerVolt;
end

v = C.compute_adjusted_voltage("filter", value, level);

obj.Signal = v .* y;

% The waveform's peak is what clips, not the table voltage: an rms-referenced
% patch scaled to the table sine's rms peaks higher by its crest factor.
peakV = max(abs(obj.Signal));
if peakV > stimgen.StimType.OutputRangeVolts
    warning('stimgen:Patch:apply_calibration:OutOfRange', ...
        ['The patch peaks at %.2f V (table voltage %.2f V) for %.1f dB SPL, beyond the ' ...
         '+/-%g V output range. Reduce Sound Level or check the calibration.'], ...
        peakV, v, level, stimgen.StimType.OutputRangeVolts);
end
end
