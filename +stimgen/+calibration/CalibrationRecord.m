classdef CalibrationRecord
    % stimgen.calibration.CalibrationRecord
    % One calibration -- one measurement at one location: its identity, state
    % history, equipment, the .esgc file it points at and the evidence that
    % verified it -- as a value.
    %
    % A record is what the batch manifest holds about a calibration. The .esgc
    % file is authoritative for the tables; Content and EngineSettings are
    % derived summaries for display and review, never edited independently.
    % There is no subject or animal property, on purpose: a calibration says
    % nothing about who was exposed to it.
    %
    % Times are ISO 8601 UTC strings ("" = not set). The nested structs
    % (StateHistory, Esgc, Content, EngineSettings, Stimgen, Verifications,
    % ImportedFrom) have the layout of the manifest (design note 3.3/3.4), with
    % [] for null, so a record round-trips through the manifest unchanged.
    %
    % State is one of InProgress, MeasurementComplete, VerificationPending,
    % Verified, Failed, Superseded; the transitions are enforced by
    % stimgen.calibration.Batch, not here.
    %
    % See also: stimgen.calibration.Batch, stimgen.calibration.CalibrationSession

    properties (Constant)
        States = ["InProgress", "MeasurementComplete", "VerificationPending", ...
                  "Verified", "Failed", "Superseded"]
    end

    properties
        CalibrationId     (1,1) string = ""
        BatchId           (1,1) string = ""
        LocationId        (1,1) string = ""     % "" only for an imported file not yet assigned
        Sequence          (1,1) double = NaN
        Origin            (1,1) string = "measured"   % "measured" | "imported"
        State             (1,1) string = "InProgress"
        StateHistory      = struct('at', {}, 'from', {}, 'to', {}, 'by', {}, 'reason', {})
        CreatedAt         (1,1) string = ""
        MeasuredAt        (1,1) string = ""
        CompletedAt       (1,1) string = ""
        Operator          (1,1) string = ""
        OperatorSource    (1,1) string = "caller"
        RepeatOf          (1,1) string = ""
        SampleRateHz      (1,1) double = NaN
        EquipmentRecorded (1,1) logical = false
        EquipmentSetId    (1,1) string = ""
        Esgc              = []     % struct(path, schemaVersion, sizeBytes, checksum) or []
        Content           = []     % struct or []
        EngineSettings    = []     % struct or []
        Stimgen           = struct('measuredWith', [], 'savedWith', [])
        Verifications     = struct([])   % struct array, see Batch.verify
        SupersededBy      (1,1) string = ""
        ImportedFrom      = []     % struct or []
        Notes             (1,1) string = ""
    end

    properties (Dependent)
        EsgcPath        % relative path of the .esgc ("" when there is no file)
        Checksum        % SHA-256 hex of the file as recorded ("" when none)
    end

    methods
        function p = get.EsgcPath(obj)
            if isstruct(obj.Esgc) && isfield(obj.Esgc, 'path')
                p = string(obj.Esgc.path);
            else
                p = "";
            end
        end

        function c = get.Checksum(obj)
            if isstruct(obj.Esgc) && isfield(obj.Esgc, 'checksum') && isstruct(obj.Esgc.checksum)
                c = string(obj.Esgc.checksum.value);
            else
                c = "";
            end
        end

        function s = toStruct(obj)
            % s = toStruct(obj)
            % The manifest's calibration object (design note 3.3), arrays as
            % cells and unknowns as [] so stimgen.calibration.manifest.encode
            % writes them as arrays and null.
            nul = @(x) nullable_(x);
            hist = cell(1, numel(obj.StateHistory));
            for k = 1:numel(obj.StateHistory)
                h = obj.StateHistory(k);
                hist{k} = struct('at', h.at, 'from', nul(h.from), 'to', h.to, ...
                    'by', h.by, 'reason', h.reason);
            end
            s = struct('calibrationId', obj.CalibrationId, 'batchId', obj.BatchId, ...
                'locationId', nul(obj.LocationId), 'sequence', obj.Sequence, ...
                'origin', obj.Origin, 'state', obj.State, ...
                'createdAt', obj.CreatedAt, 'measuredAt', nul(obj.MeasuredAt), ...
                'completedAt', nul(obj.CompletedAt), ...
                'operator', obj.Operator, 'operatorSource', obj.OperatorSource, ...
                'repeatOf', nul(obj.RepeatOf), 'sampleRateHz', obj.SampleRateHz, ...
                'equipmentRecorded', obj.EquipmentRecorded, ...
                'equipmentSetId', nul(obj.EquipmentSetId), ...
                'esgc', {obj.Esgc}, 'content', {obj.Content}, ...
                'engineSettings', {obj.EngineSettings}, 'stimgen', obj.Stimgen, ...
                'verifications', {num2cell(obj.Verifications(:).')}, ...
                'supersededBy', nul(obj.SupersededBy), ...
                'importedFrom', {obj.ImportedFrom}, 'notes', obj.Notes, ...
                'stateHistory', {hist});
        end
    end

    methods (Static)
        function obj = fromStruct(s)
            % obj = CalibrationRecord.fromStruct(s)
            % Rebuild from a manifest calibration object (decoded JSON).
            as = @stimgen.calibration.manifest.as_string;
            g = @(f) get_(s, f);
            obj = stimgen.calibration.CalibrationRecord();
            obj.CalibrationId = as(g('calibrationId'));
            obj.BatchId = as(g('batchId'));
            obj.LocationId = as(g('locationId'));
            seq = g('sequence');
            if ~isempty(seq), obj.Sequence = double(seq); end
            obj.Origin = as(g('origin'), "measured");
            obj.State = as(g('state'));
            obj.CreatedAt = as(g('createdAt'));
            obj.MeasuredAt = as(g('measuredAt'));
            obj.CompletedAt = as(g('completedAt'));
            obj.Operator = as(g('operator'));
            obj.OperatorSource = as(g('operatorSource'), "caller");
            obj.RepeatOf = as(g('repeatOf'));
            sr = g('sampleRateHz');
            if isempty(sr), sr = NaN; end
            obj.SampleRateHz = double(sr);
            er = g('equipmentRecorded');
            obj.EquipmentRecorded = ~isempty(er) && logical(er);
            obj.EquipmentSetId = as(g('equipmentSetId'));
            obj.Esgc = g('esgc');
            obj.Content = g('content');
            obj.EngineSettings = g('engineSettings');
            sg = g('stimgen');
            if ~isstruct(sg), sg = struct('measuredWith', [], 'savedWith', []); end
            obj.Stimgen = sg;
            obj.Verifications = cells_to_structs_(stimgen.calibration.manifest.as_cell(g('verifications')));
            obj.SupersededBy = as(g('supersededBy'));
            obj.ImportedFrom = g('importedFrom');
            obj.Notes = as(g('notes'));
            hist = cells_to_structs_(stimgen.calibration.manifest.as_cell(g('stateHistory')));
            H = struct('at', {}, 'from', {}, 'to', {}, 'by', {}, 'reason', {});
            for k = 1:numel(hist)
                h = hist(k);
                H(end+1) = struct('at', as(get_(h, 'at')), 'from', as(get_(h, 'from')), ...
                    'to', as(get_(h, 'to')), 'by', as(get_(h, 'by')), ...
                    'reason', as(get_(h, 'reason'))); %#ok<AGROW>
            end
            obj.StateHistory = H;
        end
    end
end


function v = nullable_(x)
if strlength(x) == 0, v = []; else, v = x; end
end

function v = get_(s, f)
if isstruct(s) && isfield(s, f), v = s.(f); else, v = []; end
end

function S = cells_to_structs_(c)
% A cell array of structs as a struct array (fields of the first element, any
% missing ones in later elements filled with []); a 0x0 struct for none.
if isempty(c)
    S = struct([]);
    return
end
names = {};
for k = 1:numel(c)
    names = union(names, fieldnames(c{k}), 'stable');
end
S = struct();
for k = 1:numel(c)
    e = c{k};
    for j = 1:numel(names)
        if isfield(e, names{j})
            S(k).(names{j}) = e.(names{j});
        else
            S(k).(names{j}) = [];
        end
    end
end
S = S(:).';
end
