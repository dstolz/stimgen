function m = migrate(m)
% m = stimgen.calibration.manifest.migrate(m)
% Bring a decoded manifest to the current format major version.
%
% The format is "<major>.<minor>". A reader accepts its own major with any
% minor and ignores fields it does not know, so a minor step needs no
% migration. A major step is a function in the table below, applied in order
% until the current major is reached: the table holds one entry per step and
% is empty while there is only major 1. A manifest from a major this code
% does not know (higher, or lower with no step) is refused.
%
% Errors:
%   stimgen:calibration:manifest:unsupportedFormat
current = stimgen.calibration.manifest.current_major();
major = stimgen.calibration.manifest.format_major(m);
steps = cell(1, 0);                 % steps{k} migrates major k to major k+1
while major < current
    if major < 1 || major > numel(steps) || isempty(steps{major})
        error('stimgen:calibration:manifest:unsupportedFormat', ...
            'No migration exists from manifest format major %d.', major);
    end
    m = steps{major}(m);
    major = major + 1;
end
if major > current
    error('stimgen:calibration:manifest:unsupportedFormat', ...
        ['The manifest is format major %d; this stimgen reads up to %d. ' ...
         'Open it with a newer stimgen.'], major, current);
end
end
