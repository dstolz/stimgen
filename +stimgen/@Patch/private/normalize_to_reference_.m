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
%               positive excursion)
%
% Returns:
%   y - the waveform divided by that statistic; unchanged when the statistic
%       is zero or not finite (silence), so silence stays silence.
switch string(reference)
    case "rms"
        d = sqrt(mean(y.^2));
    case "peak"
        d = max(y);
    otherwise % "absmax"
        d = max(abs(y));
end
if isfinite(d) && d > 0
    y = y ./ d;
end
end
