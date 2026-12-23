function report_sweep_clipping_(~, what, h)
% report_sweep_clipping_(obj, what, h)
% Say that a committed sweep clipped, rather than only store that it did.
%
% The flags have always been kept in the table's metrics, where describe()
% and the quality panel show them. A sweep that ended with nothing but
% "calibration complete" left the operator to go and look, and a clipped
% point is a wrong point: a clipped response reads low, so its voltage is
% solved too high.
%
% Parameters:
%   what - the sweep's name for the message
%   h    - aggregate_headroom_ over the sweep's records
if ~isstruct(h) || isempty(h)
    return
end
if isfield(h, 'responseClippingLikely') && any(h.responseClippingLikely)
    stimgen.util.vprintf(0, 1, ...
        ['The %s sweep''s response clipped at one or more points (peak %.4g V ' ...
         'against an input range of %.4g V). A clipped response reads low, so those ' ...
         'points'' voltages are too high. Lower ExcitationVoltage or the microphone ' ...
         'gain and sweep again.'], what, h.responsePeakV, h.assumedInputFullScaleV);
end
if isfield(h, 'excitationClippingLikely') && any(h.excitationClippingLikely)
    stimgen.util.vprintf(0, 1, ...
        ['The %s sweep''s excitation exceeded the output ceiling (peak %.4g V against ' ...
         '%.4g V). Lower ExcitationVoltage and sweep again.'], ...
        what, h.excitationPeakV, h.assumedFullScaleV);
end
end
