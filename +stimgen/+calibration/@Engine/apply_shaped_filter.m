function y = apply_shaped_filter(obj, x, fs)
% y = apply_shaped_filter(obj, x)
% y = apply_shaped_filter(obj, x, fs)
% Run a waveform through the filter fit_shaped_filter stored.
%
% The filter is applied as apply_calibration applies the equalizer: through
% stimgen.util.filter_aligned, which takes the linear-phase group delay back
% out so y lines up with x. Nothing is renormalized or scaled -- the filter
% is referenced to 0 dB at its largest gain, so y is never larger than x at
% any frequency, and the level it is then played at is the caller's to set.
%
% An FIR realizes its fitted magnitude only at the rate it was fitted at, so
% a waveform at any other rate is refused rather than filtered wrong.
%
% Parameters:
%   x  - (1,:) double waveform
%   fs - sample rate of x in Hz. Default: the attached adapter's rate, or the
%        filter's own when no adapter is attached (which checks nothing).
%
% Returns:
%   y  - (1,:) double filtered waveform, aligned to x
%
% See also: stimgen.calibration.Engine/fit_shaped_filter,
%           stimgen.util.filter_aligned
arguments
    obj
    x  (1,:) double
    fs (1,1) double {mustBeNonnegative, mustBeFinite} = 0
end

cal = obj.CalibrationData;
if ~isstruct(cal) || ~isfield(cal, 'shapedFilter') || isempty(cal.shapedFilter) ...
        || isempty(cal.shapedFilter.filter)
    error('stimgen:calibration:Engine:noShapedFilter', ...
        'No shaped filter to apply. Run fit_shaped_filter first.');
end
rec = cal.shapedFilter;

designFs = double(rec.design.sampleRate);
if fs <= 0
    fs = obj.Fs;
    if fs <= 0
        fs = designFs;
    end
end
if abs(designFs - fs) > 1e-6 * fs
    error('stimgen:calibration:Engine:filterRateMismatch', ...
        ['The shaped filter was fitted at Fs = %.4f Hz but the waveform runs at ' ...
         '%.4f Hz. Fit it again at that rate.'], designFs, fs);
end

y = stimgen.util.filter_aligned(rec.filter, x, round(rec.grpDelay));
end
