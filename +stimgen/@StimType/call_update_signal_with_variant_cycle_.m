function call_update_signal_with_variant_cycle_(obj)
% call_update_signal_with_variant_cycle_(obj)
% Wrap update_signal() to ensure exactly one deterministic variant selection
% per signal update call. Re-entrant calls (already inside a cycle) pass through.
%
% A failure leaves the object as it was found, with no waveform:
%   - The cycle lock is released whatever failed. Selecting the combination
%     can fail as well as generating it (a CustomSelector that is missing or
%     raises), and begin_variant_cycle_ takes the lock before it selects, so
%     it runs inside the try. A lock left on would make every later
%     update_signal() skip selection and every property edit skip
%     regeneration, with nothing reported.
%   - Signal is emptied. update_signal assigns Signal before it normalizes,
%     calibrates and gates, so an error part-way leaves a waveform that is
%     none of those things, and callers that regenerate only when Signal is
%     empty would play it. MATLAB downgrades an error raised under a property
%     listener to a warning, so the emptied Signal is also the only trace a
%     failed edit leaves on the object.

cycleWasActive = obj.variantCycleActive_;
try
    if ~cycleWasActive
        obj.begin_variant_cycle_();
    end
    obj.update_signal;
catch ME
    if ~cycleWasActive
        obj.end_variant_cycle_();
    end
    obj.Signal = [];
    rethrow(ME)
end
if ~cycleWasActive
    obj.end_variant_cycle_();
end
