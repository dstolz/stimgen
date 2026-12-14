function id = new_uuid()
% id = stimgen.util.new_uuid()
% A random (version 4) UUID as a lowercase string, 8-4-4-4-12 hex digits.
%
% Uses java.util.UUID where the JVM is available. Without it, falls back to
% 128 random bits drawn from a private stream seeded from the clock and the
% process, with the version and variant bits set; never the global stream, so
% generating an ID does not disturb a seeded experiment.
%
% Returns:
%   id - (1,1) string
try
    id = lower(string(char(java.util.UUID.randomUUID().toString())));
    return
catch
    % No JVM (matlab -nojvm): fall through to the pure-MATLAB generator.
end
persistent stream
if isempty(stream)
    seed = mod(round(now * 864e5) + 7919 * feature('getpid'), 2^32 - 1);
    stream = RandStream('twister', 'Seed', seed);
end
b = randi(stream, [0 255], 1, 16);
b(7) = bitor(bitand(b(7), 15), 64);     % version 4
b(9) = bitor(bitand(b(9), 63), 128);    % variant 10xx
h = lower(sprintf('%02x', b));
id = string([h(1:8) '-' h(9:12) '-' h(13:16) '-' h(17:20) '-' h(21:32)]);
end
