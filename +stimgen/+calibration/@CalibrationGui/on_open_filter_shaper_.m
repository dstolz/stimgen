function on_open_filter_shaper_(obj)
% Open stimgen.calibration.FilterShaper on this window's engine, or raise
% the one already open.
%
% The shaper measures through the same engine and the same hardware, so its
% runs go through with_busy_state_ (its RunGuard): this window's controls
% lock, its Stop button stops the fit, a second run cannot start on top of
% it, and a fit that changes the calibration marks it unsaved here like any
% other run.
if obj.Busy_
    obj.set_status_(['Another operation is still running. Wait for it ' ...
        'to finish, or press Stop.'], true);
    return
end

fs = obj.FilterShaper_;
if ~isempty(fs) && isvalid(fs) && fs.Engine == obj.Engine
    fs.show();
    return
end
% A load swaps the engine; a shaper left on the old one is closed.
if ~isempty(fs) && isvalid(fs)
    delete(fs);
end

% The drive voltage and the rest of the controls column reach the engine
% before every action; the shaper's probe defaults to that voltage.
if ~obj.apply_controls_to_engine_()
    return
end

obj.FilterShaper_ = stimgen.calibration.FilterShaper(obj.Engine, ...
    RunGuard=@(fcn, msg) obj.with_busy_state_(fcn, msg, true));
end
