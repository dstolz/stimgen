function set_target(obj, target)
% set_target(obj, target)
% Choose the shape the next fit aims for.
%
% Parameters:
%   target - stimgen.calibration.TargetShape
arguments
    obj
    target (1,1) stimgen.calibration.TargetShape
end
if obj.IsRunning
    error('stimgen:calibration:FilterShaper:busy', ...
        'A measurement is running. Stop it before changing the target.');
end
obj.Target = target;
obj.refresh_ui_();
obj.redraw_();
end
