function on_iteration_(obj, run)
% on_iteration_(obj, run)
% Engine.fit_shaped_filter's IterationFcn: draw the measurement just taken.
if ~isvalid(obj) || isempty(obj.Figure) || ~isvalid(obj.Figure)
    return
end
obj.redraw_(run);
if run.iteration == 0
    obj.set_status_(sprintf('Speaker alone: worst error %.1f dB against the target.', ...
        run.unfiltered_max_error_db), false);
else
    obj.set_status_(sprintf('Iteration %d: worst error %.1f dB (tolerance %.1f dB).', ...
        run.iteration, run.max_error_db, run.tolerance_db), false);
end
end
