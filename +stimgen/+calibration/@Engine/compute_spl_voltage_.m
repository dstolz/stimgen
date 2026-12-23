function [spl_db, voltage] = compute_spl_voltage_(obj, measurement, mode, excitationV)
% [spl_db, voltage] = compute_spl_voltage_(obj, measurement, mode)
% [spl_db, voltage] = compute_spl_voltage_(obj, measurement, mode, excitationV)
% Unified SPL and normative voltage calculation.
%
% For "peak" mode, converts peak amplitude to RMS equivalent
% (÷sqrt(2)) before computing dB SPL, giving a consistent reference.
%
% Parameters:
%   measurement - double scalar measured by the microphone
%   mode        - "rms" | "peak" | "specfreq"
%   excitationV - the drive, in volts, the measurement was made at. A sweep
%                 passes the value it captured when it started, so that every
%                 point is solved from the drive it was actually played at:
%                 ExcitationVoltage is a live setting, and one changed while
%                 a sweep was running used to be applied to the points
%                 already measured at the old one. Defaults to the current
%                 ExcitationVoltage.
%
% Returns:
%   spl_db  - double measured sound level in dB SPL
%   voltage - double output voltage to produce NormativeValue SPL
if nargin < 4
    excitationV = obj.ExcitationVoltage;
end
if mode == "peak"
    m_rms = measurement / sqrt(2);
else
    m_rms = measurement;
end

spl_db  = obj.spl_from_volts(m_rms);
voltage = excitationV * 10 ^ ((obj.NormativeValue - spl_db) / 20);
end
