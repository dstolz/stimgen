function apply_calibration(obj)
% apply_calibration(obj)
% Apply either scalar (LUT) calibration or filter+gain calibration to obj.Signal.
% Sets Signal to the voltage-scaled waveform. Has no effect when
% ApplyCalibration is false or temporarilyDisableSignalMods is true.

if ~obj.ApplyCalibration || obj.temporarilyDisableSignalMods
    return
end

C = obj.Calibration;

if ~isa(C,'stimgen.StimCalibration') || isempty(C.CalibrationData)
    if obj.calibrationWarningIssued
        stimgen.util.vprintf(2,1,'No calibration data available for stim');
    else
        stimgen.util.vprintf(0,1,'No calibration data available for stim');
        obj.calibrationWarningIssued = true;
    end
    return
end

type  = obj.CalibrationType;
level = double(obj.get_selected_property_value_("SoundLevel"));

% Resolve LUT "value" where relevant
switch type
    case "tone"
        value = double(obj.get_selected_property_value_("Frequency"));
    case "click"
        value = double(obj.get_selected_property_value_("ClickDuration"));
        % The duration played, not the one typed: a click is a whole number
        % of samples, and the click table is keyed the same way.
        fsClick = double(obj.Fs);
        if round(fsClick * value) >= 1
            value = round(fsClick * value) / fsClick;
        end
    case "swept_sine"
        % Use geometric mean of start/stop as the representative frequency for LUT lookup.
        f1 = double(obj.get_selected_property_value_("StartFrequency"));
        f2 = double(obj.get_selected_property_value_("StopFrequency"));
        value = sqrt(f1 * f2);
    otherwise
        value = NaN;
end

% Start with the generated signal; may be replaced by filtered version.
y = obj.Signal;

% --- Filter-based calibration: equalize spectrum + apply level gain ---
% commit_cal_data_ creates the field as [] before any filter is designed, so
% an empty one means "tone LUT only" exactly as an absent one does.
%
% Which filter is the stimulus's own choice (OutputFilter): the equalizer, or
% the shaped filter fit_shaped_filter stored. output_filter_view hands back
% the calibration data with the chosen one in the equalizer's place, so the
% rest of this reads it the same way; asking for a shaped filter the
% calibration does not hold raises there. The waveform is dropped as well as
% raising, for the reason given at the rate check below.
calData = C.CalibrationData;
if type == "filter" && ~obj.suppressCalFilter_
    try
        calData = stimgen.util.output_filter_view(calData, obj.OutputFilter);
    catch ME
        obj.Signal = [];
        rethrow(ME);
    end
end

if type == "filter" && isfield(calData,'filter') && ~isempty(calData.filter) ...
        && ~obj.suppressCalFilter_

    Hd = calData.filter;

    % The taps realize their designed response only at the rate they were
    % fitted for, and a mismatch is invisible in the output. Drop the waveform
    % as well as raising: MATLAB downgrades an error raised under a property
    % listener to a warning, and the half-finished signal left behind would
    % otherwise be played -- uncalibrated -- by callers that regenerate only
    % when Signal is empty.
    try
        stimgen.util.assert_filter_rate(calData, double(obj.Fs));
    catch ME
        obj.Signal = [];
        rethrow(ME);
    end

    % Equalize in place: same length, same onset sample as the ungated signal.
    y = stimgen.util.filter_aligned(Hd, obj.Signal, ...
        round(calData.filterGrpDelay));
end

% A LUT voltage is the peak of the sine that defined the table's level, so a
% peak-normalized waveform is scaled to it directly and an rms-normalized one
% is given that sine's rms (Engine.LutRmsPerVolt): both then play at the same
% rms dB SPL for the same SoundLevel.
switch obj.Normalization
    case "absmax"
        y = y ./ max(abs(y));
    case "max"
        y = y ./ max(y);
    case "min"
        y = y ./ min(y);
    case "rms"
        y = y ./ sqrt(mean(y.^2)) .* stimgen.calibration.Engine.LutRmsPerVolt;
end

% Apply level (scalar) calibration for the filtered waveform
v = C.compute_adjusted_voltage(type,value,level);

% What clips is the waveform's peak, not the table voltage: v is the peak of
% a sine, and an rms-normalized waveform (noise, TORC, DMR) scaled to that
% sine's rms peaks several times higher. Judging v alone let those through
% without a word.
obj.Signal = v .* y;

peakV = max(abs(obj.Signal));
if peakV > stimgen.StimType.OutputRangeVolts
    warning('stimgen:StimType:apply_calibration:OutOfRange', ...
        ['%s at %.1f dB peaks at %.2f V (table voltage %.2f V), beyond the ' ...
         '+/-%g V output range. Reduce Sound Level or check the calibration.'], ...
        class(obj), level, peakV, v, stimgen.StimType.OutputRangeVolts);
end
