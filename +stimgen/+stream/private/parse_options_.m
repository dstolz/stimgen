function o = parse_options_(options)
% o = parse_options_(Name, Value, ...)
% The options of stimgen.StimType/open_block_generator (design note 2.3),
% validated once for every generator. Called as parse_options_(varargin{:});
% an unknown name is refused by the arguments block.
%
% Limits has no default: an empty Limits is reported by the caller as
% stimgen:stream:LimitsNotSupplied, so the refusal names the missing limits
% rather than an argument.
%
% Options beyond the note, all inputs the generator cannot know itself:
%   OutputFullScale    the output's reported full scale (NaN = none); the
%                      effective voltage limit is min(Limits.OutputVoltage, it)
%   SpeedCheck         false disables the GeneratorTooSlow benchmark
%   MaxCascadeLength   longest cascade (taps) accepted
%   StimgenCommit, CalibrationIdentity
%                      supplied by the host application, recorded as given
arguments
    options.BlockLength (1,1) double {mustBeInteger, mustBePositive} = 4096
    options.Seed = []
    options.Limits = []
    options.LevelModel (1,1) string {mustBeMember(options.LevelModel, ["integrated","anchored"])} = "integrated"
    options.RampOn = []
    options.RampOff = []
    options.RampFcn = []
    options.AllowFilterRateMismatch (1,1) logical = false
    options.AllowLutExtrapolation (1,1) logical = false
    options.PreflightSeconds (1,1) double {mustBeNonnegative, mustBeFinite} = 10
    options.PlannedSamples = []
    options.OutputFullScale (1,1) double = NaN
    options.SpeedCheck (1,1) logical = true
    options.MaxCascadeLength (1,1) double {mustBeInteger, mustBePositive} = 2^18
    options.StimgenCommit (1,1) string = ""
    options.CalibrationIdentity = []
end
o = options;

for name = ["RampOn", "RampOff"]
    v = o.(name);
    if ~isempty(v) && ~(isnumeric(v) && isscalar(v) && isfinite(v) && v >= 0)
        error('stimgen:stream:BadOption', '%s must be a non-negative number of seconds.', name);
    end
end
if ~isempty(o.RampFcn)
    if ~(isstring(o.RampFcn) || ischar(o.RampFcn)) || ~isscalar(string(o.RampFcn))
        error('stimgen:stream:BadOption', 'RampFcn must be a window function name.');
    end
    o.RampFcn = string(o.RampFcn);
end
if ~isempty(o.PlannedSamples)
    v = o.PlannedSamples;
    if ~(isnumeric(v) && isscalar(v) && isfinite(v) && v >= 1 && v == fix(v))
        error('stimgen:stream:BadOption', 'PlannedSamples must be a positive integer.');
    end
    o.PlannedSamples = double(v);
end
if ~isempty(o.Seed)
    v = o.Seed;
    if ~(isnumeric(v) && isscalar(v) && isfinite(v) && v >= 0 && v == fix(v) && v < 2^32)
        error('stimgen:stream:BadOption', 'Seed must be an integer from 0 to 2^32 - 1.');
    end
    o.Seed = uint32(v);
end
if ~isnan(o.OutputFullScale) && ~(o.OutputFullScale > 0)
    error('stimgen:stream:BadOption', 'OutputFullScale must be positive (or NaN for none).');
end
end
