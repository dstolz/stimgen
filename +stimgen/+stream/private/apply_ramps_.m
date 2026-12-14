function y = apply_ramps_(y, i0, remaining, rise, fall)
% y = apply_ramps_(y, i0, remaining, rise, fall)
% Multiply the onset and planned-end ramps onto one block.
%
% y         row of samples, the first at position i0 (0-based) in its segment
% remaining samples the segment will deliver if it runs to its planned end
%           (Inf = no planned end)
% rise      onset ramp: position p < numel(rise) is scaled by rise(p+1)
% fall      planned-end ramp: it occupies the last numel(fall) positions
%           before `remaining`, so the segment's last sample carries
%           fall(end) and a window that ends at zero ends there on the
%           planned sample count
n = numel(y);
R = numel(rise);
if R > 0 && i0 < R
    k = 1:min(n, R - i0);
    y(k) = y(k) .* rise(i0 + k);
end
F = numel(fall);
if F > 0 && isfinite(remaining)
    first = remaining - F;               % position of the fall's first sample
    p = i0:(i0 + n - 1);
    sel = p >= first;
    if any(sel)
        y(sel) = y(sel) .* fall(p(sel) - first + 1);
    end
end
end
