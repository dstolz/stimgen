function value = anchor_frequency_(obj, y, fs)
% value = anchor_frequency_(obj, y, fs)
% Resolve the LUT lookup frequency for calibration mode "Tone".
%
% A non-zero AnchorFrequency wins. Otherwise the anchor is taken from the
% AUDIO path: the highest-frequency Oscillator or Sweep whose output is part
% of the sound -- the output node itself, or a node patched into a Mixer
% input that is. If no such node exists (a pure noise or file patch), fall
% back to the measured spectral centroid.
%
% A node that only MODULATES -- one routed into another node's Amplitude,
% Frequency or any other parameter that is not a Mixer input -- is not on the
% audio path, whatever its own frequency. Counting every ancestor of the
% output, as this did, made the 5 Hz LFO of an amplitude-modulated noise the
% "carrier": the patch was anchored at 5 Hz and the tone table extrapolated
% far below its range.
%
% Returns NaN when nothing can be determined, which the calibration Engine
% treats as "use ReferenceFrequency".

value = double(obj.AnchorFrequency);
if value > 0
    return
end

% Walk the graph backwards from the output node to collect its ancestors.
labels  = obj.node_labels();
conns   = obj.Graph.Connections;
inChain = false(1, numel(labels));
outIdx  = find(labels == obj.OutputNode, 1);
if isempty(outIdx)
    value = NaN;
    return
end

inChain(outIdx) = true;
changed = true;
while changed
    changed = false;
    for k = 1:numel(conns)
        s = find(labels == conns(k).From, 1);
        t = find(labels == conns(k).To,   1);
        if ~isempty(s) && ~isempty(t) && inChain(t) && ~inChain(s) ...
                && is_audio_input_(obj.Graph.Nodes(t).Kind, conns(k).Param)
            inChain(s) = true;
            changed    = true;
        end
    end
end

% Among contributing nodes, prefer the highest carrier frequency: for a
% modulated tone that is the carrier, not the modulator.
best = NaN;
for i = find(inChain)
    kind  = obj.Graph.Nodes(i).Kind;
    label = obj.Graph.Nodes(i).Label;
    switch kind
        case "Oscillator"
            f = double(obj.selected_value(stimgen.Patch.flat_name_(label, "Frequency")));
        case "Sweep"
            % Geometric mean of the endpoints, matching how StimType handles
            % CalibrationType "swept_sine".
            f1 = double(obj.selected_value(stimgen.Patch.flat_name_(label, "StartFrequency")));
            f2 = double(obj.selected_value(stimgen.Patch.flat_name_(label, "StopFrequency")));
            f  = sqrt(f1 * f2);
        otherwise
            continue
    end
    if isfinite(f) && f > 0 && (isnan(best) || f > best)
        best = f;
    end
end

if ~isnan(best)
    value = best;
    return
end

value = stimgen.util.spectral_centroid(y, fs);
end


function tf = is_audio_input_(kind, param)
% A connection carries audio, rather than a modulation, when it feeds one of
% a Mixer's inputs: that is the only parameter whose value becomes part of a
% node's output as sound.
tf = string(kind) == "Mixer" && startsWith(string(param), "In");
end
