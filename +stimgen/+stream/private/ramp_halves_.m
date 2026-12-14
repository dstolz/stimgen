function [rise, fall] = ramp_halves_(fcn, r)
% [rise, fall] = ramp_halves_(fcn, r)
% The two halves of a window of 2*r samples, as row vectors: the rising half
% is the onset ramp, the falling half the planned-end ramp. This is how
% apply_gate reads StimType.Window (a gate of n samples ramps the first n/2
% samples up and the last n/2 down), so a ramp of the stimulus's own length
% and function is the one-shot gate.
%
% fcn is a window function name as StimType.WindowFcn holds it: "" is no
% shaping (ones), "cos2" is hann, anything else is called as fcn(n).
fcn = string(fcn);
if r < 1
    rise = zeros(1, 0);
    fall = zeros(1, 0);
    return
end
n = 2 * r;
switch fcn
    case ""
        w = ones(n, 1);
    case "cos2"
        w = hann(n);
    otherwise
        name = char(fcn);
        if isempty(which(name))
            error('stimgen:StimType:UnknownWindowFcn', ...
                'Window function "%s" was not found on the MATLAB path.', name);
        end
        w = feval(name, n);
        if numel(w) ~= n
            error('stimgen:StimType:UnknownWindowFcn', ...
                'Window function "%s" returned %d samples where %d were requested.', ...
                name, numel(w), n);
        end
end
w = w(:).';
rise = w(1:r);
fall = w(r + 1:n);
end
