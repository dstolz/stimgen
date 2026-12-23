function rec = generation_record(obj)
% rec = generation_record(obj)
% What the waveform currently in Signal was generated from: the base record
% (see stimgen.StimType/generation_record) plus what each node of the graph
% DREW when it rendered -- the part of the waveform that no property value
% determines.
%
% Two components draw. A NoiseSource with Seed 0 takes a fresh token from the
% global random generator on every render, and a TORC node with Seed 0 draws
% its carrier and ripple phases afresh; neither was recorded anywhere, so a
% presentation log could say which patch a trial played and not which
% waveform. Every other component is a function of its parameters, which the
% bank (toStruct) and the variant values already give.
%
% The node fields are the ones update_signal captured when it made Signal,
% not values read from the components now: a copy() of a patch has fresh
% components that never rendered. Generated is false, and Nodes is empty,
% when no waveform has been generated.
%
% Returns rec with the base fields and:
%   Generated             - true when the fields below describe Signal
%   GeneratedVariantIndex - the combination update_signal had locked
%   OutputNode            - label of the node whose output is the stimulus
%   LevelReference        - "absmax" | "rms" | "peak"
%   Nodes                 - struct, one field per node that drew something,
%                           named by the node's label. Each has Kind and:
%       NoiseSource  Seed, NumSamples; and for Seed 0 the global generator
%                    as it stood before the draw: RngType, RngSeed,
%                    NormalTransform, RngState. The token is
%                      s = RandStream(RngType, 'Seed', RngSeed, ...
%                                     'NormalTransform', NormalTransform);
%                      s.State = RngState;
%                      x = randn(s, 1, NumSamples);
%                    before the node's band-pass filter and amplitude.
%       TORC         the node's LastRipples: Rates, Densities, Phases,
%                    Amplitude, Period, CarrierFrequencies, CarrierPhases,
%                    OctaveAxis, Fs, NumSamples.
%
% See also: stimgen.StimType/generation_record, stimgen.components.Component/render_info
rec = generation_record@stimgen.StimType(obj);

rec.OutputNode     = string(obj.OutputNode);
rec.LevelReference = string(obj.LevelReference);

rr = obj.renderRecord_;
rec.Generated = isstruct(rr) && isscalar(rr) && isfield(rr, 'Nodes') && ~isempty(obj.Signal);
if rec.Generated
    rec.GeneratedVariantIndex = rr.VariantIndex;
    rec.Nodes = rr.Nodes;
else
    rec.GeneratedVariantIndex = NaN;
    rec.Nodes = struct();
end
end
