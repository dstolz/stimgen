function t = TargetHardware(options)
% t = stimgen.calibration.TargetHardware(Name=Value)
% Describe the hardware an exposure will run on, in the shape
% check_compatibility compares against. Anything not given is unknown
% ("" / NaN) and is reported as unrecorded rather than guessed.
%
% Name=Value:
%   Speaker       - struct with any of Make, Model, LabId, Serial
%   OutputChannel - channel name or number
%   Amplifier     - struct with any of Make, Model, Serial, GainDb
%   SampleRateHz  - device sample rate, Hz
%   Dac           - struct with AttenuationDb (read only when the
%                   "output-attenuation" kind is enabled)
%
% Returns a struct with fields Speaker, OutputChannel, Amplifier,
% SampleRateHz, Dac.
arguments
    options.Speaker = struct()
    options.OutputChannel = ""
    options.Amplifier = struct()
    options.SampleRateHz (1,1) double = NaN
    options.Dac = struct()
end
t = struct();
t.Speaker = fill_(options.Speaker, ["Make", "Model", "LabId", "Serial"], "");
t.OutputChannel = string(options.OutputChannel);
if isempty(t.OutputChannel), t.OutputChannel = ""; end
t.Amplifier = fill_(options.Amplifier, ["Make", "Model", "Serial"], "");
t.Amplifier.GainDb = num_(options.Amplifier, "GainDb");
if ~isnan(options.SampleRateHz) && ~(options.SampleRateHz > 0)
    error('stimgen:calibration:TargetHardware:badRate', 'SampleRateHz must be positive.');
end
t.SampleRateHz = options.SampleRateHz;
t.Dac = struct('AttenuationDb', num_(options.Dac, "AttenuationDb"));
end

function s = fill_(in, names, default)
s = struct();
for n = names
    if isstruct(in) && isfield(in, n) && ~isempty(in.(n))
        s.(n) = string(in.(n));
    else
        s.(n) = string(default);
    end
end
end

function v = num_(in, name)
v = NaN;
if isstruct(in) && isfield(in, name) && ~isempty(in.(name))
    x = in.(name);
    if ischar(x) || isstring(x)
        x = str2double(string(x));    % '5' is 5, not the character code 53
    end
    if (isnumeric(x) || islogical(x)) && isscalar(x)
        v = double(x);
    end
end
end
