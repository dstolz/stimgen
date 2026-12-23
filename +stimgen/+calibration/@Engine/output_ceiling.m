function v = output_ceiling(obj)
% v = output_ceiling(obj)
% The largest drive voltage this rig can reproduce: MaxOutputVoltage, lowered
% to the attached adapter's full_scale() when it reports one.
%
% The ceiling a sweep judges its excitation against, the one the live monitor
% draws during a run, and -- through this method -- the one every view of a
% committed table draws. Those views read MaxOutputVoltage on its own, so on
% a sound card (full scale 1) the ceiling line jumped from 1 V to 10 V as a
% sweep ended and its "unreachable" marks disappeared. With no adapter
% attached (a calibration loaded offline) it is MaxOutputVoltage.
%
% Returns:
%   v - (1,1) double volts
v = obj.output_ceiling_();
end
