function update_buffer(obj)
% update_buffer(obj) - Write the current stimulus signal to the hardware buffer.
% Uses double-buffering: TrigBufferID alternates 0/1 based on trialCount_.
% The signal is multiplied by nextPolarity_, which claim_polarity_ sets to -1
% on every other presentation of a stimulus that alternates polarity.
% No-op for a run without hardware output. A hardware run whose parameters
% have gone, or whose buffer write fails, raises instead: carrying on would
% trigger whatever the slot last held, or nothing, while the log recorded
% the intended stimulus. The timer callbacks catch it and stop the session.
% The same goes for a waveform that is not there (a stimulus whose generation
% failed leaves Signal empty) or that peaks beyond the output range: the
% converter would clip it, and the log would record the requested level.

if ~obj.HardwareAvailable
    obj.require_run_hardware_;   % errors when a hardware run lost its hardware
    return
end

sp = obj.CurrentSPObj;
if isempty(sp)
    return
end

% Continuous stimuli drive their own sound-card stream and have no
% one-shot buffer semantics; the trial scheduler skips them too.
if stimgen.StimPlayer.is_continuous(sp.CurrentStimObj)
    return
end

obj.TrigBufferID = mod(obj.trialCount_, 2);
bid = obj.TrigBufferID;

% One rate for the bank: a waveform generated at another rate would be
% clocked out at the hardware's, at the wrong pitch and duration, and logged
% as what it was meant to be.
itemFs = double(sp.CurrentStimObj.Fs);
if abs(itemFs - obj.Fs) > 1e-6 * obj.Fs
    error('stimgen:StimPlayer:RunRateMismatch', ...
        'Bank item "%s" is generated at %.10g Hz but the session runs at %.10g Hz.', ...
        char(sp.Name), itemFs, obj.Fs);
end

signal = sp.Signal;
if isempty(signal)
    error('stimgen:StimPlayer:RunSignalEmpty', ...
        'Bank item "%s" has no waveform to load: its stimulus could not be generated.', ...
        char(sp.Name));
end
peakV = max(abs(double(signal)));
if peakV > stimgen.StimType.OutputRangeVolts
    error('stimgen:StimPlayer:RunVoltageOutOfRange', ...
        'Bank item "%s" peaks at %.2f V, beyond the +/-%g V output range.', ...
        char(sp.Name), peakV, stimgen.StimType.OutputRangeVolts);
end

% Zero-pad first and last sample (required by RPvds SerSource components)
buffer = [0, obj.nextPolarity_ .* signal, 0];
nSamps = numel(buffer);

try
    obj.PARAMS.("BufferSize_" + string(bid)).Value = nSamps;
    obj.PARAMS.("BufferData_" + string(bid)).Value = buffer;
catch ME
    stimgen.util.vprintf(0, 1, 'StimPlayer:update_buffer: failed to write buffer %d', bid);
    stimgen.util.vprintf(0, 1, ME);
    error('stimgen:StimPlayer:HardwareWriteFailed', ...
        'Could not write hardware buffer %d: %s', bid, ME.message);
end

stimgen.util.vprintf(4, 'StimPlayer:update_buffer: slot=%d  nSamps=%d', bid, nSamps);
end
