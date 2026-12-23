function problems = validate(m)
% problems = stimgen.calibration.manifest.validate(m)
% Structural checks of a decoded manifest, as a list of plain-language
% problems; empty means valid. It checks what the batch layer relies on --
% required fields, enumerations, unique and cross-referenced IDs, a state
% history that ends where the record's state says it does -- and nothing that
% needs a file on disk (the integrity table in design note 4.4 is the
% loader's). Unknown extra fields are fine within a major version.
%
% Returns:
%   problems - string column
problems = strings(0, 1);
problems = check_(m, problems);
end


function problems = check_(m, problems)
states = ["InProgress", "MeasurementComplete", "VerificationPending", ...
          "Verified", "Failed", "Superseded"];
isId = @(x) (ischar(x) || isstring(x)) && ~isempty(regexp(char(x), '^[0-9a-fA-F-]{8,64}$', 'once'));

top = ["format", "formatVersion", "revision", "nextSequence", "writtenAt", ...
       "batch", "arena", "locations", "equipmentSets", "calibrations"];
for f = top
    if ~isfield(m, f)
        problems(end+1, 1) = "missing top-level field " + f; %#ok<AGROW>
    end
end
if ~isempty(problems), return; end

if ~(isnumeric(m.revision) && isscalar(m.revision) && m.revision >= 1)
    problems(end+1, 1) = "revision must be a positive integer";
end
if ~(isnumeric(m.nextSequence) && isscalar(m.nextSequence) && m.nextSequence >= 1)
    problems(end+1, 1) = "nextSequence must be a positive integer";
end

% Batch and arena.
b = m.batch;
for f = ["batchId", "name", "createdAt", "operator"]
    if ~isstruct(b) || ~isfield(b, f) || isempty(b.(f))
        problems(end+1, 1) = "batch." + f + " is required"; %#ok<AGROW>
    end
end
a = m.arena;
for f = ["arenaId", "name", "originCorner", "xAxisAlong", "yAxisAlong", "units"]
    if ~isstruct(a) || ~isfield(a, f) || isempty(a.(f))
        problems(end+1, 1) = "arena." + f + " is required"; %#ok<AGROW>
    end
end
if isstruct(a) && isfield(a, 'units') && ~isempty(a.units) ...
        && ~any(strcmp(string(a.units), ["mm", "cm", "m"]))
    problems(end+1, 1) = "arena.units must be mm, cm or m";
end

% Locations.
locs = stimgen.calibration.manifest.as_cell(m.locations);
locIds = strings(0, 1);
for k = 1:numel(locs)
    L = locs{k};
    if ~isstruct(L) || ~isfield(L, 'locationId') || ~isId(L.locationId)
        problems(end+1, 1) = sprintf("locations[%d] has no valid locationId", k); %#ok<AGROW>
        continue
    end
    % Blank by content, not by isempty: "" is a 1-by-1 string, so a manifest
    % still in memory passed with a label that reads back from JSON as ''
    % and fails -- the same manifest, valid when written and not when read.
    if ~isfield(L, 'label') || isempty(L.label) ...
            || ~(ischar(L.label) || isstring(L.label)) ...
            || all(strlength(strip(string(L.label))) == 0)
        problems(end+1, 1) = sprintf("location %s has no label", L.locationId); %#ok<AGROW>
    end
    if any(locIds == string(L.locationId))
        problems(end+1, 1) = "duplicate locationId " + string(L.locationId); %#ok<AGROW>
    end
    locIds(end+1, 1) = string(L.locationId); %#ok<AGROW>
end

% Equipment sets.
eqs = stimgen.calibration.manifest.as_cell(m.equipmentSets);
eqIds = strings(0, 1);
for k = 1:numel(eqs)
    if ~isstruct(eqs{k}) || ~isfield(eqs{k}, 'equipmentSetId') || ~isId(eqs{k}.equipmentSetId)
        problems(end+1, 1) = sprintf("equipmentSets[%d] has no valid equipmentSetId", k); %#ok<AGROW>
    else
        eqIds(end+1, 1) = string(eqs{k}.equipmentSetId); %#ok<AGROW>
    end
end

% Calibrations.
cals = stimgen.calibration.manifest.as_cell(m.calibrations);
calIds = strings(0, 1);
seqs = zeros(0, 1);
for k = 1:numel(cals)
    c = cals{k};
    if ~isstruct(c) || ~isfield(c, 'calibrationId') || ~isId(c.calibrationId)
        problems(end+1, 1) = sprintf("calibrations[%d] has no valid calibrationId", k); %#ok<AGROW>
        continue
    end
    id = string(c.calibrationId);
    tag = "calibration " + extractBefore(id + "        ", 9);
    if any(calIds == id)
        problems(end+1, 1) = "duplicate calibrationId " + id; %#ok<AGROW>
    end
    calIds(end+1, 1) = id; %#ok<AGROW>
    for f = ["state", "stateHistory", "origin", "sequence", "operator", "createdAt"]
        if ~isfield(c, f)
            problems(end+1, 1) = tag + " is missing " + f; %#ok<AGROW>
        end
    end
    if ~isfield(c, 'state') || ~isfield(c, 'stateHistory'), continue; end
    if ~any(strcmp(string(c.state), states))
        problems(end+1, 1) = tag + " has unknown state " + string(c.state); %#ok<AGROW>
    end
    if isfield(c, 'origin') && ~any(strcmp(string(c.origin), ["measured", "imported"]))
        problems(end+1, 1) = tag + " has unknown origin " + string(c.origin); %#ok<AGROW>
    end
    if isfield(c, 'sequence') && isnumeric(c.sequence) && isscalar(c.sequence)
        if any(seqs == c.sequence)
            problems(end+1, 1) = tag + " reuses sequence " + c.sequence; %#ok<AGROW>
        end
        seqs(end+1, 1) = c.sequence; %#ok<AGROW>
    end
    hist = stimgen.calibration.manifest.as_cell(c.stateHistory);
    if isempty(hist)
        problems(end+1, 1) = tag + " has an empty state history"; %#ok<AGROW>
    elseif ~strcmp(string(hist{end}.to), string(c.state))
        problems(end+1, 1) = tag + " state " + string(c.state) ...
            + " disagrees with the end of its history (" + string(hist{end}.to) + ")"; %#ok<AGROW>
    end
    if ~isempty(c.locationId) && ~any(locIds == string(c.locationId))
        problems(end+1, 1) = tag + " names a location that is not in the manifest"; %#ok<AGROW>
    end
    if isempty(c.locationId) && isfield(c, 'origin') && ~strcmp(string(c.origin), "imported")
        problems(end+1, 1) = tag + " has no location and is not an import"; %#ok<AGROW>
    end
    if isfield(c, 'equipmentSetId') && ~isempty(c.equipmentSetId) ...
            && ~any(eqIds == string(c.equipmentSetId))
        problems(end+1, 1) = tag + " names an equipment set that is not in the manifest"; %#ok<AGROW>
    end
    hasFile = isfield(c, 'esgc') && ~isempty(c.esgc);
    needsFile = any(strcmp(string(c.state), ["MeasurementComplete", "VerificationPending", "Verified"]));
    if needsFile && ~hasFile
        problems(end+1, 1) = tag + " is " + string(c.state) + " but records no .esgc file"; %#ok<AGROW>
    end
    if hasFile
        for f = ["path", "checksum", "schemaVersion"]
            if ~isfield(c.esgc, f) || isempty(c.esgc.(f))
                problems(end+1, 1) = tag + " esgc." + f + " is missing"; %#ok<AGROW>
            end
        end
    end
end

% Successor references.
for k = 1:numel(cals)
    c = cals{k};
    if isstruct(c) && isfield(c, 'supersededBy') && ~isempty(c.supersededBy) ...
            && ~any(calIds == string(c.supersededBy))
        problems(end+1, 1) = "a calibration names a successor that is not in the manifest"; %#ok<AGROW>
    end
end
if ~isempty(seqs) && isnumeric(m.nextSequence) && m.nextSequence <= max(seqs)
    problems(end+1, 1) = "nextSequence is not above the highest sequence in use";
end
end

