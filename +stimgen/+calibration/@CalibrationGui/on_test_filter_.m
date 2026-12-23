function on_test_filter_(obj)
% The fields on screen first, as every run does: the test's levels are read
% on the Mic Sensitivity shown.
if ~obj.apply_controls_to_engine_()
    return
end
obj.with_busy_state_(@() obj.run_test_filter_(), 'Testing filter...', true);
end
