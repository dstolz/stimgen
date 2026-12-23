function tf = is_inactive_property_(obj, propName)
% tf = is_inactive_property_(obj, propName)
% True for a user property the stimulus, as it is set now, does not use.
%
% A vector left in such a property must not be a variant axis: the waveform
% does not depend on it, so every value gives the same stimulus, the
% combinations multiply into duplicates, and the Reps are shared among them
% with nothing on screen to say why. get_variant_source_values_,
% current_parameter_summary and active_user_properties skip what this names.
%
% The base class knows the Background* settings the current Background does
% not use (is_inactive_background_property_). A subclass whose propMeta hides
% a property in some mode overrides this, starting from the base call, and
% names the same property under the same condition -- Noise does for
% SpectralSlope and the IRN delay and gain, TORC for the modulation depth of
% the envelope scale not in use. Hidden in the panel and inactive here should
% be one rule; a property this returns true for is still serialized.
%
% Parameters:
%   propName - property name (char or string)
tf = obj.is_inactive_background_property_(propName);
end
