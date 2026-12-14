function missing = equipment_missing(es, calibratorUsed)
% missing = stimgen.calibration.manifest.equipment_missing(es, calibratorUsed)
% Required equipment fields (design note section 3.5) that are neither filled
% in nor deliberately marked "not available". An explicit mark is accepted; a
% forgotten field is not.
%
% Required: microphone make, model, serial, capsuleDiameter, sensitivity;
% preamplifier make, model, serial, gainDb; acquisition model or id, and
% channel; speaker make, model, labId; amplifier make, model, serial, gainDb;
% DAC model or id, and channel; and the reference calibrator's make, model
% and serial when calibratorUsed is true.
%
% Returns:
%   missing - string column of dotted paths; empty when nothing is missing
arguments
    es struct
    calibratorUsed (1,1) logical = false
end
na = string(stimgen.calibration.manifest.as_cell(es.notAvailable));
missing = strings(0, 1);

req = { ...
    "measurement.microphone", ["make" "model" "serial" "capsuleDiameter" "sensitivity"]; ...
    "measurement.preamplifier", ["make" "model" "serial" "gainDb"]; ...
    "playback.speaker", ["make" "model" "labId"]; ...
    "playback.amplifier", ["make" "model" "serial" "gainDb"]};
for g = 1:size(req, 1)
    for f = req{g, 2}
        if ~filled_(es, req{g, 1}, f) && ~any(na == req{g, 1} + "." + f)
            missing(end+1, 1) = req{g, 1} + "." + f; %#ok<AGROW>
        end
    end
end

% "model or id" groups, each with a channel.
for grp = ["measurement.acquisition", "playback.dac"]
    if ~(filled_(es, grp, "model") || filled_(es, grp, "id") ...
            || any(na == grp + ".model") || any(na == grp + ".id"))
        missing(end+1, 1) = grp + ".model"; %#ok<AGROW>
    end
    if ~filled_(es, grp, "channel") && ~any(na == grp + ".channel")
        missing(end+1, 1) = grp + ".channel"; %#ok<AGROW>
    end
end

if calibratorUsed
    rc = es.referenceCalibrator;
    for f = ["make" "model" "serial"]
        ok = isstruct(rc) && isfield(rc, f) && value_filled_(rc.(f));
        if ~ok && ~any(na == "referenceCalibrator." + f)
            missing(end+1, 1) = "referenceCalibrator." + f; %#ok<AGROW>
        end
    end
end
end


function tf = filled_(es, path, field)
parts = split(path, ".");
node = es;
for k = 1:numel(parts)
    node = node.(parts(k));
end
tf = isfield(node, field) && value_filled_(node.(field));
end


function tf = value_filled_(v)
if isstruct(v)
    tf = isfield(v, 'value') && ~isempty(v.value) && all(isfinite(double(v.value)));
elseif isnumeric(v)
    tf = ~isempty(v) && all(isfinite(v));
else
    tf = ~isempty(v) && all(strlength(string(v)) > 0);
end
end
