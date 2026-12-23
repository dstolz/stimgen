function y = normalize_to_reference_(y, reference)
% y = normalize_to_reference_(y, reference)
% Scale a waveform to unit level by a stimgen.Patch LevelReference.
%
% The one copy of the rule, shared by Patch.apply_normalization and
% Patch.apply_calibration (which renormalizes after equalizing).
%
% Parameters:
%   y         - (1,:) double waveform
%   reference - "absmax" (largest magnitude), "rms", or "peak" (largest
%               magnitude as well: the two differ in what the level MEANS --
%               a "peak" patch is measured at its peak, in dB peSPL -- not
%               in how the waveform is normalized)
%
% Returns:
%   y - the waveform divided by that statistic; unchanged when the statistic
%       is zero or not finite (silence), so silence stays silence.
switch string(reference)
    case "rms"
        d = sqrt(mean(y.^2));
    case "peak"
        % The largest excursion of either sign, as stimgen.SoundFile's
        % "peak" and the measuring side (stimgen.util.level_as_calibrated)
        % take it. This was max(y), the largest POSITIVE excursion: a
        % waveform whose big excursion is negative -- a negative-polarity
        % click -- was scaled by a smaller positive one, or not at all.
        d = max(abs(y));
    otherwise % "absmax"
        d = max(abs(y));
end
if isfinite(d) && d > 0
    y = y ./ d;
end
end
