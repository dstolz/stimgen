function abort(obj)
% abort(obj)
% Abort the measurement in progress and discard it. It stops at the next
% acquisition, and the calibration is left exactly as it was. stop() is the
% one that ends a fit early and keeps its best filter.
if obj.IsRunning
    obj.Engine.cancel();
    obj.set_status_("Aborting...", false);
end
end
