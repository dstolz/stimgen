function n = format_major(m)
% n = stimgen.calibration.manifest.format_major(m)
% Major number of a decoded manifest's formatVersion; errors (unsupportedFormat)
% when the field is missing or malformed, or format names another file type.
if ~isfield(m, 'format') || ~strcmp(string(m.format), "stimgen-calibration-batch")
    error('stimgen:calibration:manifest:unsupportedFormat', ...
        'This is not a stimgen calibration batch manifest.');
end
if ~isfield(m, 'formatVersion')
    error('stimgen:calibration:manifest:unsupportedFormat', ...
        'The manifest has no formatVersion.');
end
tok = regexp(char(string(m.formatVersion)), '^(\d+)\.(\d+)$', 'tokens', 'once');
if isempty(tok)
    error('stimgen:calibration:manifest:unsupportedFormat', ...
        'The manifest formatVersion "%s" is not major.minor.', string(m.formatVersion));
end
n = str2double(tok{1});
end
