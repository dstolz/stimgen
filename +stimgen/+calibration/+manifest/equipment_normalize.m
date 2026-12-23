function es = equipment_normalize(in)
% es = stimgen.calibration.manifest.equipment_normalize(in)
% A caller's (possibly partial) equipment struct as a full equipment set.
%
% The input uses the manifest's field names (measurement.microphone.make, ...)
% and may leave out anything it does not know; the result has every field of
% equipment_template. Empty strings and empty arrays become null ([]), so
% "not typed" and "unknown" are one thing. A field the template does not have
% is an error (unknownEquipmentField), so a misspelt name is not silently
% dropped. notAvailable is a list of dotted paths ("playback.speaker.serial")
% the operator marked "not available" on purpose.
%
% A gainDb is a number: numeric text ('20') is converted, anything else
% ('20 dB', a vector) is badEquipmentValue.
%
% Errors:
%   stimgen:calibration:manifest:unknownEquipmentField
%   stimgen:calibration:manifest:badEquipmentValue
es = stimgen.calibration.manifest.equipment_template();
if isempty(in)
    return
end
if ~isstruct(in) || ~isscalar(in)
    error('stimgen:calibration:manifest:unknownEquipmentField', ...
        'Equipment must be a scalar struct.');
end
es = merge_(es, in, "");
% Whatever the caller put in the identity fields of a stored set is theirs to
% keep out of the content: the identity belongs to the batch.
es = rmfield_if_(es, ["equipmentSetId", "createdAt"]);
na = stimgen.calibration.manifest.as_cell(es.notAvailable);
es.notAvailable = cellfun(@char, na, 'UniformOutput', false);
es.notAvailable = sort_unique_(es.notAvailable);
end


function t = merge_(t, in, path)
names = fieldnames(in);
for k = 1:numel(names)
    f = names{k};
    if any(strcmp(f, {'equipmentSetId', 'createdAt'}))
        t.(f) = in.(f);
        continue
    end
    here = f;
    if path ~= "", here = path + "." + f; end
    if ~isfield(t, f)
        error('stimgen:calibration:manifest:unknownEquipmentField', ...
            'Unknown equipment field "%s".', here);
    end
    v = in.(f);
    if isstruct(t.(f)) && isstruct(v) && isscalar(v)
        t.(f) = merge_(t.(f), v, here);
    elseif strcmp(f, 'notAvailable')
        t.(f) = stimgen.calibration.manifest.as_cell(v);
    else
        t.(f) = clean_(v);
        if strcmp(f, 'gainDb')
            t.(f) = gain_(t.(f), here);
        end
    end
end
end


function v = gain_(v, where)
% A gain is one number, in dB. Text was accepted as it came and compared as
% its character codes: '5' was 53 dB, and '20' (two codes) made select error.
% Text that is a number becomes that number; anything else is refused here,
% where it is entered, rather than at an exposure.
if isempty(v)
    return
end
if ischar(v) || isstring(v)
    x = str2double(string(v));
    if isscalar(x) && isfinite(x)
        v = x;
        return
    end
elseif (isnumeric(v) || islogical(v)) && isscalar(v) && isfinite(double(v))
    v = double(v);
    return
end
error('stimgen:calibration:manifest:badEquipmentValue', ...
    'Equipment field "%s" must be one number (a gain in dB), without a unit.', where);
end


function v = clean_(v)
if (ischar(v) || isstring(v)) && all(strlength(string(v)) == 0)
    v = [];
elseif isstring(v) && isscalar(v)
    v = char(v);
elseif isstruct(v) && isscalar(v)
    names = fieldnames(v);
    for k = 1:numel(names)
        v.(names{k}) = clean_(v.(names{k}));
    end
end
end


function s = rmfield_if_(s, names)
for k = 1:numel(names)
    if isfield(s, names(k)), s = rmfield(s, names(k)); end
end
end


function c = sort_unique_(c)
if isempty(c)
    c = {};
else
    c = cellstr(unique(string(c), 'sorted')).';
end
end
