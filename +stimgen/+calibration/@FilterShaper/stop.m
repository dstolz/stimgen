function stop(obj)
% stop(obj)
% Stop the fit early and keep the best filter so far.
%
% The measurement in progress completes, no further filter is designed, and
% the best iteration measured is stored (Engine.finish_early). Pressed before
% any filter has been measured, the run ends with the speaker's response
% alone. abort() is the one that discards a run.
if obj.IsRunning
    obj.Engine.finish_early();
    obj.set_status_("Stopping after this measurement; the best filter so far is kept.", false);
end
end
