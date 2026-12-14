function m = decode(text)
% m = stimgen.calibration.manifest.decode(text)
% JSON text as a manifest struct. jsondecode does the parsing; this fixes what
% it cannot know: an array-valued field comes back as a cell array whatever
% its length (jsondecode turns a one-element array of objects into a bare
% struct, and an empty one into []). JSON null stays [].
%
% The array-valued fields are the ones the manifest defines: locations,
% equipmentSets, calibrations, stateHistory, verifications, edits,
% notAvailable and tables.
%
% Errors:
%   stimgen:calibration:manifest:badJson - text is not valid JSON
arguments
    text (1,1) string
end
try
    m = jsondecode(char(text));
catch err
    error('stimgen:calibration:manifest:badJson', ...
        'The manifest is not valid JSON: %s', err.message);
end
if ~isstruct(m) || ~isscalar(m)
    error('stimgen:calibration:manifest:badJson', ...
        'The manifest must be a JSON object.');
end
m = canon_(m);
end


function x = canon_(x)
persistent arrayFields
if isempty(arrayFields)
    arrayFields = ["locations", "equipmentSets", "calibrations", "stateHistory", ...
                   "verifications", "edits", "notAvailable", "tables"];
end
if isstruct(x)
    for e = 1:numel(x)
        names = fieldnames(x);
        for k = 1:numel(names)
            f = names{k};
            v = x(e).(f);
            if any(strcmp(f, arrayFields))
                v = stimgen.calibration.manifest.as_cell(v);
                v = cellfun(@canon_, v, 'UniformOutput', false);
            else
                v = canon_(v);
            end
            x(e).(f) = v;
        end
    end
elseif iscell(x)
    x = cellfun(@canon_, x, 'UniformOutput', false);
end
end
