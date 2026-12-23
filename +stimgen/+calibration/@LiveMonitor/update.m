function update(obj, d)
% update(obj, d)
% Render one live-update payload.
%
% Intermediate updates are dropped when they arrive faster than MinInterval;
% "start" and "done" always render, so the panels are correct at every run
% boundary no matter how fast the measurements came in.
%
% Rendering is guarded: a listener that throws is caught by MATLAB and
% re-warned on every notify, which for a per-measurement event means a console
% full of the same stack by the end of a sweep. A render error is instead
% logged once and rendering is suspended until the next run's "start" re-arms
% it -- the sweep itself is never at risk either way.
%
% Parameters:
%   d - stimgen.calibration.LiveUpdate
arguments
    obj
    d (1,1) stimgen.calibration.LiveUpdate
end

if d.Phase == "start"
    % A new run owns the panels it draws on: drop the previous run's traces
    % rather than leaving them to be silently overwritten point by point.
    % Only those panels, though -- a sweep starting must not take a
    % background analysis or a delay probe with it when the host has given
    % those views panels of their own.
    %
    % On every start, not only when the stage changes: a second run of the
    % same sweep drew its points over the committed curve the first one
    % left. And only the panels this stage DRAWS on: a reference or
    % background measurement puts nothing on a sweep panel, yet stage_panel
    % maps any stage it does not know to "tone", so starting one erased the
    % committed tone curve.
    obj.clear_for_("response");
    switch d.Stage
        case "latency"
            obj.clear_for_("latency");
        case {"reference", "background"}
            % The response panels only.
        otherwise
            obj.clear_for_(stimgen.calibration.LiveMonitor.stage_panel(d.Stage));
    end
    obj.LastStage_ = d.Stage;
    obj.PrevSpectrum_ = {[], [], NaN};
    obj.CurrSpectrum_ = {[], [], NaN};
    obj.LastRecord_ = [];
    obj.drop_('spec_ghost');
    obj.RenderFailed_ = false;
elseif obj.RenderFailed_
    return
else
    now_ = toc(obj.Timer_);
    if d.Phase == "measure" && (now_ - obj.LastDraw_) < obj.MinInterval
        return
    end
end

try
    obj.render_(d);
catch ME
    obj.RenderFailed_ = true;
    stimgen.util.vprintf(0, 1, ...
        'LiveMonitor render failed; live plotting is suspended for this run.');
    stimgen.util.vprintf(0, 1, ME);
    return
end
obj.LastDraw_ = toc(obj.Timer_);

if d.Phase == "measure"
    drawnow limitrate;
else
    drawnow;
end
end
