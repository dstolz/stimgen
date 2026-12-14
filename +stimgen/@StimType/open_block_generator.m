function gen = open_block_generator(obj, varargin) %#ok<STOUT>
% gen = open_block_generator(obj, Name = Value, ...)
% Open a successive-block generator for this stimulus (design note
% docs/design/stimgen_streaming.md, section 2), the state a continuing
% waveform needs: see stimgen.stream.BlockGenerator for the interface and the
% options (Limits is required).
%
% The default for every class is that the stimulus cannot be streamed: it is a
% one-shot synthesis with no block API. stimgen.Noise and stimgen.Tone
% override this. Nothing else in the class changes.
%
% Raises stimgen:stream:NotStreamable.
%
% See also: stimgen.stream.BlockGenerator, stimgen.stream.ToneGenerator,
%           stimgen.stream.NoiseGenerator
error('stimgen:stream:NotStreamable', ...
    ['%s cannot be streamed: it generates one record at a time and has no block ' ...
     'generator. Only stimgen.Noise and stimgen.Tone do.'], class(obj));
end
