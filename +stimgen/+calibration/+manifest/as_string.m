function s = as_string(x, default)
% s = stimgen.calibration.manifest.as_string(x)
% s = stimgen.calibration.manifest.as_string(x, default)
% A manifest value as a string scalar: a null ([]) gives default ("" if not
% given), anything else string(x).
if nargin < 2, default = ""; end
if isempty(x) && ~(ischar(x) || isstring(x))
    s = string(default);
elseif isstring(x) && ~isscalar(x)
    s = join(x(:), newline);
elseif isstring(x) && ismissing(x)
    s = string(default);
else
    s = string(x);
end
end
