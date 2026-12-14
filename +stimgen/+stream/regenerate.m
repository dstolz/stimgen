function [y, info] = regenerate(rec, options)
% y = stimgen.stream.regenerate(record, Segment = k, Samples = [i0 i1])
% y = stimgen.stream.regenerate(record, Segment = k, Delivered = true)
% [y, info] = ...
%
% Make again the samples a stream generated, from its StreamRecord alone
% (design note 4.4). The stimulus is rebuilt from record.Stimulus, the
% generator is opened again with the recorded options (same seed, block
% length, level model, limits and ramps) and checked against the record (the
% hash of the filter cascade and the gain must match), and the requested range
% of the requested segment is rendered by random access: every block is a pure
% function of (seed, segment, block), and a noise block's filter history is
% rebuilt from the P blocks before it, so nothing before the range is
% generated beyond that.
%
%   Segment    segment index, as in record.Segments.Index (required)
%   Samples    [i0 i1], 1-based and inclusive, positions in the segment's
%              generated samples; default all of them
%   Delivered  true: the first DeliveredSamples of the segment, what the output
%              took (the engine passes it to end_segment); a pause-and-resume
%              stream's delivered waveform is these, segment after segment
%
% y is a 1 x n row of volts after gain, ramps and limiting, equal to what
% next_block returned. Reproduction is bit-exact on the same MATLAB release,
% platform and block length; across them the filtered output is expected to
% agree to about 1e-12 relative (the white input is bit-identical).
%
% Errors: stimgen:stream:BadRecord, stimgen:stream:NoSuchSegment,
% stimgen:stream:RangeNotGenerated, stimgen:stream:RecordMismatch (this
% machine does not reproduce the recorded filter or gain).
%
% See also: stimgen.stream.BlockGenerator/record
arguments
    rec (1,1) struct
    options.Segment (1,1) double = NaN
    options.Samples (1,:) double {mustBeInteger, mustBePositive} = []
    options.Delivered (1,1) logical = false
end

if ~isfield(rec, 'RecordVersion') || rec.RecordVersion ~= 1
    error('stimgen:stream:BadRecord', 'Not a StreamRecord of version 1.');
end
if ~(options.Segment >= 1 && options.Segment == fix(options.Segment))
    error('stimgen:stream:NoSuchSegment', 'regenerate needs Segment = k, a segment index from 1.');
end
row = rec.Segments(rec.Segments.Index == options.Segment, :);
if height(row) ~= 1
    error('stimgen:stream:NoSuchSegment', ...
        'The record has no segment %d (it has %d).', options.Segment, height(rec.Segments));
end
seg = table2struct(row);

if options.Delivered
    if isnan(seg.DeliveredSamples)
        error('stimgen:stream:RangeNotGenerated', ...
            'Segment %d has no recorded delivered count.', options.Segment);
    end
    range = [1, seg.DeliveredSamples];
elseif ~isempty(options.Samples)
    if numel(options.Samples) ~= 2 || options.Samples(2) < options.Samples(1)
        error('stimgen:stream:RangeNotGenerated', 'Samples must be [i0 i1] with i0 <= i1.');
    end
    range = options.Samples;
else
    range = [1, seg.GeneratedSamples];
end
if range(2) > seg.GeneratedSamples
    error('stimgen:stream:RangeNotGenerated', ...
        'Segment %d generated %d samples; samples up to %d were asked for.', ...
        options.Segment, seg.GeneratedSamples, range(2));
end
if range(2) < range(1)
    y = zeros(1, 0);
    info = struct('Segment', options.Segment, 'Samples', range, 'Fs', rec.Fs);
    return
end

% Rebuilding the stimulus generates its one-shot waveform once, which draws
% from the global random stream (Noise); put the stream back as it was.
gs = RandStream.getGlobalStream();
state = gs.State;
restore = onCleanup(@() restore_stream_(gs, state)); %#ok<NASGU>
stim = stimgen.StimType.fromStruct(rec.Stimulus);
o = rec.Options;
args = {'Limits', stimgen.stream.OutputLimits(rec.Limits.OutputVoltage, rec.Limits.CrestMargin), ...
    'BlockLength', o.BlockLength, 'LevelModel', o.LevelModel, ...
    'RampOn', o.RampOn, 'RampOff', o.RampOff, 'RampFcn', o.RampFcn, ...
    'AllowFilterRateMismatch', o.AllowFilterRateMismatch, ...
    'AllowLutExtrapolation', o.AllowLutExtrapolation, ...
    'OutputFullScale', o.OutputFullScale, ...
    'PreflightSeconds', 0, 'SpeedCheck', false};
if ~isempty(o.Seed), args = [args, {'Seed', o.Seed}]; end
if ~isempty(o.PlannedSamples), args = [args, {'PlannedSamples', o.PlannedSamples}]; end
gen = stim.open_block_generator(args{:});
cleanup = onCleanup(@() gen.close());

made = gen.record().Generator;
want = rec.Generator;
if made.CascadeHash ~= want.CascadeHash || abs(made.Gain - want.Gain) > 1e-12 * abs(want.Gain)
    error('stimgen:stream:RecordMismatch', ...
        ['This machine does not reproduce the recorded stream: the filter cascade or the gain ' ...
         'differs from the record (filter design or calibration restore changed).']);
end

y = gen.render_range_(seg, range(1), range(2));
info = struct('Segment', options.Segment, 'Samples', range, 'Fs', rec.Fs);
end


function restore_stream_(gs, state)
gs.State = state;
end
