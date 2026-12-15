function tf = uses_output_filter_(obj)
% tf = uses_output_filter_(obj)
% True when OutputFilter changes what this stimulus plays, which is when its
% panel offers the choice.
%
% That is a stimulus calibrated through a filter (CalibrationType "filter",
% unless the class suppresses the filter, as stimgen.AM does), and any
% stimulus embedded in a noise background, whose noise is equalized the same
% way and follows the stimulus's choice. A class that applies the filter by
% another route overrides this (stimgen.ContinuousNoise).
tf = (string(obj.CalibrationType) == "filter" && ~obj.suppressCalFilter_) ...
    || (obj.supports_background_() && string(obj.Background) == "Noise");
end
