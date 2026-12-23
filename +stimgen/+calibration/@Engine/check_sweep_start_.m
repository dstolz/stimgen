function check_sweep_start_(obj, what, excV)
% check_sweep_start_(obj, what, excV)
% What a calibration sweep has to know before it plays anything.
%
% The drive must fit the output. A sweep solves each point as "excV volts
% produced this level"; an excitation above the ceiling is clipped by the
% converter, or clamped by an adapter that does not refuse it, and the table
% then credits excV volts with what a smaller voltage produced -- every
% stimulus scaled from it plays too loud. The sound-card adapter refuses such
% an excitation itself; this refuses it for every adapter, before the first
% record rather than part-way through.
%
% And the scale should be a measured one. Without a reference the microphone
% sensitivity is the 1 V/Pa placeholder, so the levels the sweep stores are
% not dB SPL, and the voltages it solves for the normative level are wrong by
% however far the microphone is from 1 V/Pa (26 dB for a 50 mV/Pa one). That
% is allowed -- a rig may be swept before its reference, and a shape is still
% a shape -- but it is said, once per sweep.
%
% Parameters:
%   what - the sweep's name for the messages ("tone", "click", "swept sine")
%   excV - the excitation voltage the sweep will play at
ceilV = obj.output_ceiling_();
if excV > ceilV * (1 + 1e-9)
    error('stimgen:calibration:Engine:excitationAboveCeiling', ...
        ['ExcitationVoltage (%.4g V) is above the %.4g V output ceiling, so the %s ' ...
         'sweep would be clipped and its table would credit %.4g V with the level a ' ...
         'smaller voltage produced. Lower ExcitationVoltage, or raise MaxOutputVoltage ' ...
         'if the rig (and its adapter) allow it.'], excV, ceilV, what, excV);
end
if ~obj.MicSensitivityKnown
    stimgen.util.vprintf(0, 1, ...
        ['The %s sweep is running with no measured microphone sensitivity (the ' ...
         '%.4g V/Pa placeholder). Its levels are not dB SPL, and its voltages will ' ...
         'be wrong by the microphone''s distance from that figure. Measure the ' ...
         'reference, then sweep again.'], what, obj.MicSensitivity);
end
end
