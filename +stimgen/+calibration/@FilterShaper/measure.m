function results = measure(obj)
% results = measure(obj)
% Measure the speaker's unfiltered response against the target.
%
% One chirp at the probe voltage, under the same protection limits a fit
% runs under. Nothing is designed and nothing is stored in the calibration;
% it answers "how far is the rig from this shape as it stands".
%
% Returns:
%   results - struct from Engine.fit_shaped_filter with MaxIterations = 0
results = obj.run_(true);
end
