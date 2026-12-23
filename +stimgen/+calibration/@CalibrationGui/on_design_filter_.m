function on_design_filter_(obj)
% The fields on screen first, as every run does: the design's level
% reference is anchored to the Normative value shown.
if ~obj.apply_controls_to_engine_()
    return
end
[source, opts, wasCancelled] = obj.prompt_filter_parameters_();
if wasCancelled
    obj.set_status_('Filter design cancelled.', false);
    return
end
obj.with_busy_state_(@() obj.run_design_filter_(source, opts), 'Designing filter...');
end
