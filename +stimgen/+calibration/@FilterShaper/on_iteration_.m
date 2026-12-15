function on_iteration_(obj, run)
% on_iteration_(obj, run)
% Engine.fit_shaped_filter's IterationFcn: draw the step just taken. It is
% called after the speaker is measured, then twice per iteration -- when the
% filter has been designed, and when it has been measured.
if ~isvalid(obj) || isempty(obj.Figure) || ~isvalid(obj.Figure)
    return
end
obj.redraw_(run);

% During a tap search, say which length this is.
lead = '';
if isfield(run, 'search_step') && run.search_step > 0
    lead = sprintf('Tap search, length %d (%d taps). ', run.search_step, run.num_coefficients);
end
switch string(run.phase)
    case "speaker"
        obj.set_status_([lead sprintf('Speaker alone: worst error %.1f dB against the target.', ...
            run.unfiltered_max_error_db)], false);
    case "designed"
        obj.set_status_([lead sprintf( ...
            'Iteration %d of %d: filter designed (%d taps, %.1f dB gain span). Measuring...', ...
            run.iteration, run.max_iterations, numel(run.coefficients), ...
            max(run.filter_db) - min(run.filter_db))], false);
    otherwise
        obj.set_status_([lead sprintf( ...
            'Iteration %d of %d: worst error %.1f dB (tolerance %.1f dB).', ...
            run.iteration, run.max_iterations, run.max_error_db, run.tolerance_db)], false);
end
end
