function span = lut_span_(cal)
% span = lut_span_(cal)
% [fmin fmax] in Hz of the table that serves tone lookups on this calibration
% (the one compute_adjusted_voltage reads: the swept sine table when
% ToneLutSource asks for it and it exists, else the tone table).
%
% Engine.resolve_tone_lut_ is private to the engine and announces a redirect
% on every call, so the same two-line choice is restated here; the voltages
% themselves always come from compute_adjusted_voltage.
C = cal.CalibrationData;
name = "tone";
if cal.ToneLutSource == "swept_sine" && isfield(C, 'swept_sine') && ~isempty(C.swept_sine)
    name = "swept_sine";
end
if ~isfield(C, name) || isempty(C.(name))
    error('stimgen:stream:CalibrationRequired', ...
        'The calibration has no "%s" table, so no level can be promised.', name);
end
f = double(C.(name).frequency(:));
span = [min(f), max(f)];
end
