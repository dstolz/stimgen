function results = fit(obj)
% results = fit(obj)
% Fit the output filter to the target, iterating until the measured response
% is within tolerance or the iterations run out.
%
% Runs Engine.fit_shaped_filter with Target and FitOptions. The result is
% stored in the engine's CalibrationData.shapedFilter and in Results.
%
% Returns:
%   results - struct from Engine.fit_shaped_filter
results = obj.run_(false);
end
