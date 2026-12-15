function stop(obj)
% stop(obj)
% Ask the engine to stop the measurement in progress. It stops at the next
% acquisition, and nothing from the stopped run is stored.
if obj.IsRunning
    obj.Engine.cancel();
    obj.set_status_("Stopping...", false);
end
end
