classdef Batch < handle
    % stimgen.calibration.Batch
    % A calibration batch: one folder, one JSON manifest, one write-once .esgc
    % per calibration. The batch owns the folder, the manifest and the rules;
    % nothing else writes there.
    %
    %   <folder>/calibration_batch.json   the manifest, the only file replaced
    %   <folder>/manifest_history/        write-once copy of each earlier revision
    %   <folder>/calibrations/            write-once .esgc files
    %   <folder>/verification/            write-once sidecar evidence (.mat)
    %   <folder>/_partial/                this layer's own temporary files
    %
    % Identity (CalibrationId, LocationId, BatchId), the equipment chain, the
    % state history and each file's checksum live in the manifest, never in the
    % .esgc, which stays identity-free and is never rewritten once its
    % calibration is MeasurementComplete. Recalibrating makes a new record and
    % a new file; superseded and failed records are kept. There is no subject
    % or animal anywhere: a calibration says nothing about who hears it.
    %
    % Every method that changes anything persists the manifest before it
    % returns: the new manifest is encoded and validated in memory, the
    % previous one copied to manifest_history, the new one written to _partial
    % and moved over the old in one step. A failed write leaves the manifest
    % and this object as they were. Two Batch objects on one folder are
    % detected (the revision on disk is checked before each replace, error
    % conflict); this is not a lock.
    %
    % State machine (design note 2.5). A record is created InProgress and ends
    % in Failed or Superseded; only a Verified record can be selected:
    %
    %   InProgress          -> MeasurementComplete (session complete), Failed
    %   MeasurementComplete -> VerificationPending, Failed, Superseded
    %   VerificationPending -> Verified, Failed, MeasurementComplete (cancel)
    %   Verified            -> Superseded
    %
    % Anything else raises stimgen:calibration:Batch:badTransition.
    %
    % Example:
    %   arena = stimgen.calibration.Arena(Name="Arena A", ...
    %       OriginCorner="corner by the door", XAxisAlong="door wall", ...
    %       YAxisAlong="adjoining wall", Units="cm");
    %   b = stimgen.calibration.Batch.create(folder, Name="Dec 2026", ...
    %       Operator="jdoe", Arena=arena);
    %   loc  = b.add_location("centre", Position=[40 40 12]);
    %   sess = b.start_calibration(loc.LocationId, Adapter=adapter, ...
    %       Equipment=equipment);
    %   % ... sess.Engine.calibrate_reference(); calibrate_tones(...) ...
    %   rec  = sess.complete();
    %
    % See also: stimgen.calibration.CalibrationSession,
    %           stimgen.calibration.check_compatibility,
    %           documentation/stimgen_calibration.md

    properties (SetAccess = private)
        Folder              (1,1) string = ""
        ManifestFile        (1,1) string = ""
        BatchId             (1,1) string = ""
        Name                (1,1) string = ""
        CreatedAt           (1,1) string = ""     % ISO 8601 UTC
        Operator            (1,1) string = ""
        OperatorSource      (1,1) string = "caller"
        RigId               (1,1) string = ""
        Setup               (1,1) string = ""
        Notes               (1,1) string = ""
        DefaultEquipmentSetId (1,1) string = ""
        Arena               = []    % stimgen.calibration.Arena
        % Revision of the manifest this object last read or wrote.
        Revision            (1,1) double = 0
        % What Batch.load found: see load.
        LoadReport          = struct()
    end

    properties (Dependent)
        Locations       % Location array (replaced locations stay, with their successors' ReplacesLocationId)
        Records         % CalibrationRecord array, in sequence order
        EquipmentSets   % cell array of equipment-set structs (immutable, de-duplicated)
        Orphans         % string column: files in calibrations/ the manifest does not list
    end

    % Injection points for tests; never needed in use.
    properties (Hidden)
        IdGenerator = @stimgen.util.new_uuid      % function handle returning an ID string
        Clock       = @() datetime('now', 'TimeZone', 'UTC')   % function handle returning a datetime
        FileOps     = []                          % struct(write, replace) for stimgen.util.atomic_write
    end

    properties (Access = private)
        S_              % struct: Locations, Equipment (cell), Records, NextSequence
        Recovered_ (1,1) logical = false   % loaded from manifest_history after the manifest failed
    end

    % ------------------------------------------------------------------ %
    methods (Access = private)
        function obj = Batch()
            obj.S_ = struct( ...
                'Locations', stimgen.calibration.Location.empty(1, 0), ...
                'Equipment', {{}}, ...
                'Records', stimgen.calibration.CalibrationRecord.empty(1, 0), ...
                'NextSequence', 1);
        end
    end

    methods (Static)
        function obj = create(folder, options)
            % b = stimgen.calibration.Batch.create(folder, Name=, Operator=, Arena=, ...)
            % Make a new batch folder and write its first manifest.
            %
            % Name=Value:
            %   Name             - (required) what this batch is called
            %   Operator         - (required) who runs it; the host passes the
            %                      authenticated login
            %   Arena            - (required) a stimgen.calibration.Arena
            %   OperatorSource   - "caller" (default) or "os-user"
            %   RigId, Setup, Notes - text recorded with the batch
            %   DefaultEquipment - equipment struct that pre-fills each session
            %   IdGenerator      - function handle returning an ID (tests)
            %   Clock            - function handle returning a datetime (tests)
            %   FileOps          - atomic-write injection struct (tests)
            %
            % The folder must not exist or must be empty (folderNotEmpty).
            arguments
                folder (1,1) string
                options.Name (1,1) string = ""
                options.Operator (1,1) string = ""
                options.Arena stimgen.calibration.Arena = stimgen.calibration.Arena.empty
                options.OperatorSource (1,1) string {mustBeMember(options.OperatorSource, ["caller", "os-user"])} = "caller"
                options.RigId (1,1) string = ""
                options.Setup (1,1) string = ""
                options.Notes (1,1) string = ""
                options.DefaultEquipment = []
                options.IdGenerator = []
                options.Clock = []
                options.FileOps = []
            end
            if strlength(strip(options.Name)) == 0 || strlength(strip(options.Operator)) == 0 ...
                    || isempty(options.Arena)
                error('stimgen:calibration:Batch:missingField', ...
                    'A batch needs a Name, an Operator and an Arena.');
            end
            % Absolute from here on. A relative folder was stored as given, so
            % after a cd every commit resolved it against the new directory
            % and wrote a second manifest (and calibrations) there.
            folder = absolute_folder_(folder);
            if isfolder(folder)
                listing = dir(folder);
                if any(~ismember({listing.name}, {'.', '..'}))
                    error('stimgen:calibration:Batch:folderNotEmpty', ...
                        'Folder "%s" is not empty.', folder);
                end
            end
            obj = stimgen.calibration.Batch();
            obj.inject_(options);
            obj.Folder = folder;
            obj.ManifestFile = fullfile(folder, 'calibration_batch.json');
            for sub = ["calibrations", "verification", "manifest_history", "_partial"]
                mkdir(fullfile(folder, sub));
            end
            obj.BatchId = obj.new_id_();
            obj.Name = options.Name;
            obj.CreatedAt = obj.iso_now_();
            obj.Operator = options.Operator;
            obj.OperatorSource = options.OperatorSource;
            obj.RigId = options.RigId;
            obj.Setup = options.Setup;
            obj.Notes = options.Notes;
            obj.Arena = options.Arena;
            S = obj.S_;
            if ~isempty(options.DefaultEquipment)
                [S, setId] = obj.store_equipment_(S, ...
                    stimgen.calibration.manifest.equipment_normalize(options.DefaultEquipment));
                obj.DefaultEquipmentSetId = setId;
            end
            obj.commit_(S);
        end

        function [obj, report] = load(folder, options)
            % [b, report] = stimgen.calibration.Batch.load(folder, Verify="files", Recover=false)
            % Open an existing batch folder.
            %
            % Name=Value:
            %   Verify  - "files" (default): hash every .esgc and compare with
            %             the manifest. "manifest": only check that each file
            %             exists; hashing is skipped.
            %   Recover - false (default). When true and the manifest cannot be
            %             read, the newest valid file in manifest_history is
            %             loaded instead and report.LostRevision says what was
            %             lost.
            %   IdGenerator, Clock, FileOps - injection points (tests)
            %
            % Returns:
            %   b      - the Batch
            %   report - struct (also b.LoadReport): Verify, Recovered,
            %            LostRevision, Revision, Files (CalibrationId, Path,
            %            FileStatus = "ok" | "missing" | "checksum-mismatch" |
            %            "not-checked" | "no-file"), Orphans, Warnings. A
            %            missing or changed file never stops the batch opening;
            %            it is flagged here and refused by select.
            %
            % Errors: badManifest, unsupportedFormat.
            arguments
                folder (1,1) string
                options.Verify (1,1) string {mustBeMember(options.Verify, ["files", "manifest"])} = "files"
                options.Recover (1,1) logical = false
                options.IdGenerator = []
                options.Clock = []
                options.FileOps = []
            end
            folder = absolute_folder_(folder);   % see create
            manifestFile = fullfile(folder, 'calibration_batch.json');
            warnings = strings(0, 1);
            recovered = false;
            lostRevision = [];
            try
                m = stimgen.calibration.Batch.read_manifest_(manifestFile);
            catch err
                if ~options.Recover || strcmp(err.identifier, 'stimgen:calibration:Batch:unsupportedFormat')
                    rethrow(err);
                end
                [m, lostRevision] = stimgen.calibration.Batch.recover_(folder, manifestFile, err);
                recovered = true;
                warnings(end+1, 1) = sprintf( ...
                    ['The manifest was unreadable (%s); loaded manifest_history revision %d ' ...
                     'instead. Revision %s was lost.'], err.message, m.revision, ...
                    revision_text_(lostRevision));
            end

            % A manifest of a newer minor version is readable, but this
            % version writes back only the fields it knows.
            if isfield(m, 'formatVersion') && string(m.formatVersion) ...
                    ~= stimgen.calibration.manifest.current_version()
                warnings(end+1, 1) = sprintf( ...
                    ['The manifest is format %s; this stimgen writes %s. Any change made ' ...
                     'from this session rewrites it without the fields this version does ' ...
                     'not know.'], string(m.formatVersion), ...
                    stimgen.calibration.manifest.current_version());
                stimgen.util.vprintf(0, 1, char(warnings(end)));
            end

            obj = stimgen.calibration.Batch();
            obj.inject_(options);
            obj.Folder = folder;
            obj.ManifestFile = manifestFile;
            obj.apply_manifest_(m);
            obj.Recovered_ = recovered;
            if recovered
                % The next revision must not reuse a number a history file
                % already carries.
                obj.Revision = max([m.revision, history_revisions_(folder)]);
            end

            % A manifest older than a history file points at a manual restore.
            hist = history_revisions_(folder);
            if ~recovered && ~isempty(hist) && max(hist) >= m.revision
                warnings(end+1, 1) = sprintf( ...
                    ['The manifest is revision %d but manifest_history holds revision %d: ' ...
                     'it may have been restored by hand.'], m.revision, max(hist));
            end

            files = struct('CalibrationId', {}, 'Path', {}, 'FileStatus', {});
            recs = obj.S_.Records;
            for k = 1:numel(recs)
                r = recs(k);
                status = "no-file";
                if r.EsgcPath ~= ""
                    f = fullfile(folder, r.EsgcPath);
                    if ~isfile(f)
                        status = "missing";
                        warnings(end+1, 1) = "Calibration " + short_(r.CalibrationId) ...
                            + ": its .esgc file " + r.EsgcPath + " is missing."; %#ok<AGROW>
                    elseif options.Verify == "manifest"
                        status = "not-checked";
                    elseif stimgen.util.file_checksum(f) == r.Checksum
                        status = "ok";
                    else
                        status = "checksum-mismatch";
                        warnings(end+1, 1) = "Calibration " + short_(r.CalibrationId) ...
                            + ": its .esgc file " + r.EsgcPath ...
                            + " no longer matches the checksum in the manifest."; %#ok<AGROW>
                    end
                elseif r.State == "InProgress"
                    warnings(end+1, 1) = "Calibration " + short_(r.CalibrationId) ...
                        + " is still InProgress with no session; if its measurement was lost, mark it failed."; %#ok<AGROW>
                end
                files(end+1) = struct('CalibrationId', r.CalibrationId, ...
                    'Path', r.EsgcPath, 'FileStatus', status); %#ok<AGROW>
            end
            for w = warnings(:).'
                stimgen.util.vprintf(0, 1, char(w));
            end
            report = struct('Verify', options.Verify, 'Recovered', recovered, ...
                'LostRevision', lostRevision, 'Revision', obj.Revision, ...
                'Files', files, 'Orphans', obj.Orphans, 'Warnings', warnings);
            obj.LoadReport = report;
        end

        function t = allowed_transitions()
            % t = stimgen.calibration.Batch.allowed_transitions()
            % The state machine as a struct array with fields From and To
            % (string): every move a record may make, by any method.
            pairs = [ ...
                "InProgress", "MeasurementComplete"
                "InProgress", "Failed"
                "MeasurementComplete", "VerificationPending"
                "MeasurementComplete", "Failed"
                "MeasurementComplete", "Superseded"
                "VerificationPending", "Verified"
                "VerificationPending", "Failed"
                "VerificationPending", "MeasurementComplete"
                "Verified", "Superseded"];
            t = struct('From', cellstr(pairs(:, 1)), 'To', cellstr(pairs(:, 2)));
            for k = 1:numel(t)
                t(k).From = string(t(k).From);
                t(k).To = string(t(k).To);
            end
        end
    end

    % ------------------------------------------------------------------ %
    % Dependent views of the manifest content
    methods
        function v = get.Locations(obj)
            v = obj.S_.Locations;
        end

        function v = get.Records(obj)
            v = obj.S_.Records;
        end

        function v = get.EquipmentSets(obj)
            v = obj.S_.Equipment;
        end

        function v = get.Orphans(obj)
            % Files in calibrations/ that no record names: what a crash
            % between writing a file and recording it leaves. Never deleted;
            % import_esgc can adopt one.
            v = strings(0, 1);
            if obj.Folder == "" || ~isfolder(fullfile(obj.Folder, 'calibrations'))
                return
            end
            d = dir(fullfile(obj.Folder, 'calibrations', '*.esgc'));
            known = strings(1, 0);
            if ~isempty(obj.S_.Records)
                known = lower(arrayfun(@(r) r.EsgcPath, obj.S_.Records));
            end
            for k = 1:numel(d)
                rel = "calibrations/" + string(d(k).name);
                if ~any(known == lower(rel))
                    v(end+1, 1) = rel; %#ok<AGROW>
                end
            end
        end
    end

    % ------------------------------------------------------------------ %
    % Locations
    methods
        function loc = add_location(obj, label, options)
            % loc = b.add_location(label, Position=[nan nan nan], Description="", ...)
            % Add a location to this batch's arena. Only the label is
            % required, so a place with no coordinates is still usable.
            % Position and SpeakerPosition are [x y z] in the arena's units
            % and frame (decision 11); NaN where not given.
            arguments
                obj
                label (1,1) string
                options.Position (1,3) double = [NaN NaN NaN]
                options.Description (1,1) string = ""
                options.SpeakerPosition (1,3) double = [NaN NaN NaN]
                options.MicOrientation (1,1) string = ""
                options.SpeakerOrientation (1,1) string = ""
                options.RigGeometryRef (1,1) string = ""
                options.Notes (1,1) string = ""
            end
            loc = stimgen.calibration.Location(LocationId=obj.new_id_(), Label=label, ...
                Description=options.Description, ArenaId=obj.Arena.ArenaId, ...
                ArenaRevision=obj.Arena.Revision, Position=options.Position, ...
                SpeakerPosition=options.SpeakerPosition, ...
                MicOrientation=options.MicOrientation, ...
                SpeakerOrientation=options.SpeakerOrientation, ...
                RigGeometryRef=options.RigGeometryRef, Notes=options.Notes, ...
                CreatedAt=obj.iso_now_());
            S = obj.S_;
            S.Locations(end+1) = loc;
            obj.commit_(S);
        end

        function loc = adopt_location(obj, location)
            % loc = b.adopt_location(location)
            % Take a Location defined elsewhere (another batch, the host's
            % library) into this batch, keeping its LocationId so
            % calibrations at one physical place share one identity. It must
            % be in this batch's arena: the same ArenaId, and if the location
            % records the arena revision it was defined against, the same
            % Revision.
            arguments
                obj
                location (1,1) stimgen.calibration.Location
            end
            if location.ArenaId ~= obj.Arena.ArenaId ...
                    || (isfinite(location.ArenaRevision) && location.ArenaRevision ~= obj.Arena.Revision)
                error('stimgen:calibration:Batch:arenaMismatch', ...
                    ['Location "%s" belongs to another arena or another revision of it ' ...
                     '(its positions are in a different frame); it cannot be adopted here.'], ...
                    location.Label);
            end
            if any(strs_(obj.S_.Locations, 'LocationId') == location.LocationId)
                error('stimgen:calibration:Batch:locationExists', ...
                    'Location %s is already in this batch.', location.LocationId);
            end
            if strlength(strip(string(location.Label))) == 0
                error('stimgen:calibration:Location:missingLabel', 'A location needs a Label.');
            end
            loc = location;
            if loc.CreatedAt == "", loc.CreatedAt = obj.iso_now_(); end
            S = obj.S_;
            S.Locations(end+1) = loc;
            obj.commit_(S);
        end

        function loc = edit_location(obj, locationId, varargin)
            % loc = b.edit_location(locationId, Label=, Description=, Notes=, RigGeometryRef=, Operator=)
            % Change a location's descriptive fields; each change is logged
            % in its Edits. The material geometry -- Position, SpeakerPosition,
            % MicOrientation, SpeakerOrientation -- can be edited only while no
            % calibration refers to the location (geometryCommitted
            % otherwise); after that use revise_location.
            opts = parse_nv_(varargin, ["Label", "Description", "Notes", "RigGeometryRef", ...
                "Position", "SpeakerPosition", "MicOrientation", "SpeakerOrientation", "Operator"]);
            S = obj.S_;
            idx = obj.location_index_(locationId);
            loc = S.Locations(idx);
            op = obj.operator_(get_(opts, 'Operator', ""));
            committed = any(strs_(S.Records, 'LocationId') == string(locationId));
            names = setdiff(fieldnames(opts), {'Operator'}, 'stable');
            for k = 1:numel(names)
                f = names{k};
                if any(strcmp(f, stimgen.calibration.Location.GeometryProperties)) && committed
                    error('stimgen:calibration:Batch:geometryCommitted', ...
                        ['Location "%s" already has calibrations, so its %s cannot change ' ...
                         'in place. Use revise_location to make a new location.'], loc.Label, f);
                end
                if strcmp(f, 'Label') && strlength(strip(string(opts.Label))) == 0
                    error('stimgen:calibration:Location:missingLabel', 'A location needs a Label.');
                end
                old = loc.(f);
                loc.(f) = opts.(f);
                if ~isequaln(old, loc.(f))
                    loc.Edits(end+1) = struct('at', obj.iso_now_(), 'operator', op, ...
                        'field', string(f), 'old', text_(old), 'new', text_(loc.(f)));
                end
            end
            S.Locations(idx) = loc;
            obj.commit_(S);
        end

        function loc = revise_location(obj, locationId, varargin)
            % loc = b.revise_location(locationId, Position=, SpeakerPosition=, ...
            %           MicOrientation=, SpeakerOrientation=, Label=, Description=, Notes=)
            % A changed place: a new location with a new LocationId whose
            % ReplacesLocationId names the old one and whose Revision is one
            % higher. The old location and its calibrations are kept as they
            % were. At least one of the changes must be given.
            opts = parse_nv_(varargin, ["Label", "Description", "Notes", "RigGeometryRef", ...
                "Position", "SpeakerPosition", "MicOrientation", "SpeakerOrientation"]);
            if isempty(fieldnames(opts))
                error('stimgen:calibration:Batch:nothingToRevise', ...
                    'revise_location needs at least one change.');
            end
            S = obj.S_;
            old = S.Locations(obj.location_index_(locationId));
            loc = old;
            loc.LocationId = obj.new_id_();
            loc.ReplacesLocationId = old.LocationId;
            loc.Revision = old.Revision + 1;
            loc.CreatedAt = obj.iso_now_();
            loc.Edits = struct('at', {}, 'operator', {}, 'field', {}, 'old', {}, 'new', {});
            names = fieldnames(opts);
            for k = 1:numel(names)
                % As edit_location checks. A blank label written here is ""
                % in memory, which the manifest check used to pass, and ''
                % once the file is read back, which it does not: the batch
                % could then be neither committed to nor opened.
                if strcmp(names{k}, 'Label') && strlength(strip(string(opts.Label))) == 0
                    error('stimgen:calibration:Location:missingLabel', 'A location needs a Label.');
                end
                loc.(names{k}) = opts.(names{k});
            end
            S.Locations(end+1) = loc;
            obj.commit_(S);
        end

        function remove_location(obj, locationId)
            % b.remove_location(locationId)
            % Remove a location that no calibration refers to (any state).
            % Once a record exists the location is part of its history and
            % stays (locationInUse).
            S = obj.S_;
            idx = obj.location_index_(locationId);
            if any(strs_(S.Records, 'LocationId') == string(locationId))
                error('stimgen:calibration:Batch:locationInUse', ...
                    'Location "%s" has calibration records and cannot be removed.', ...
                    S.Locations(idx).Label);
            end
            S.Locations(idx) = [];
            obj.commit_(S);
        end

        function st = location_status(obj, locationId)
            % st = b.location_status(locationId)
            % Where a location stands, as a struct: State ("NotStarted" when
            % it has no record), CalibrationId of the record that decides it,
            % HasVerified, Count. The deciding record is the newest Verified
            % one if there is one, otherwise the newest that is not Failed or
            % Superseded, otherwise the newest of all.
            obj.location_index_(locationId);
            recs = obj.records_at(locationId);
            st = struct('State', "NotStarted", 'CalibrationId', "", ...
                'HasVerified', false, 'Count', numel(recs));
            if isempty(recs), return; end
            states = strs_(recs, 'State');
            st.HasVerified = any(states == "Verified");
            pick = find(states == "Verified", 1, 'last');
            if isempty(pick)
                pick = find(~ismember(states, ["Failed", "Superseded"]), 1, 'last');
            end
            if isempty(pick), pick = numel(recs); end
            st.State = recs(pick).State;
            st.CalibrationId = recs(pick).CalibrationId;
        end
    end

    % ------------------------------------------------------------------ %
    % Records and lookup
    methods
        function rec = record(obj, calibrationId)
            % rec = b.record(calibrationId)
            % One record, by ID (unknownCalibration if there is none).
            rec = obj.S_.Records(obj.record_index_(calibrationId));
        end

        function recs = records_at(obj, locationId)
            % recs = b.records_at(locationId)
            % Every record at a location, oldest first (a 1xN array, empty
            % for none).
            recs = obj.S_.Records(strs_(obj.S_.Records, 'LocationId') == string(locationId));
        end

        function recs = find_by_checksum(obj, hexDigest)
            % recs = b.find_by_checksum(hexDigest)
            % The records whose recorded .esgc checksum is hexDigest (case
            % does not matter): how a loose file is traced to its record.
            % Empty when none match.
            arguments
                obj
                hexDigest (1,1) string
            end
            sums = strs_(obj.S_.Records, 'Checksum');
            recs = obj.S_.Records(sums == lower(strip(hexDigest)) & sums ~= "");
        end

        function es = equipment_for(obj, record)
            % es = b.equipment_for(record)
            % The equipment-set struct a record (or a calibration ID) names,
            % or [] when it names none.
            if ~isa(record, 'stimgen.calibration.CalibrationRecord')
                record = obj.record(string(record));
            end
            es = [];
            if record.EquipmentSetId == "", return; end
            for k = 1:numel(obj.S_.Equipment)
                if string(obj.S_.Equipment{k}.equipmentSetId) == record.EquipmentSetId
                    es = obj.S_.Equipment{k};
                    return
                end
            end
        end

        function setId = add_equipment_set(obj, equipment)
            % setId = b.add_equipment_set(equipment)
            % Store an equipment description in the manifest and return its
            % ID. Sets are immutable and de-duplicated by content: the same
            % description gives the same ID, a changed field a new set.
            S = obj.S_;
            [S, setId] = obj.store_equipment_(S, ...
                stimgen.calibration.manifest.equipment_normalize(equipment));
            if ~isequal(S.Equipment, obj.S_.Equipment)
                obj.commit_(S);
            end
        end

        function save(obj)
            % b.save()
            % Rewrite the manifest as it stands. Every method that changes
            % something already persists, so this is for the caller who wants
            % an explicit checkpoint (it advances the revision).
            obj.commit_(obj.S_);
        end
    end

    % ------------------------------------------------------------------ %
    % Starting measurements, importing
    methods
        function sess = start_calibration(obj, locationId, options)
            % sess = b.start_calibration(locationId, Adapter=, Equipment=, Operator=, ...
            %           FromRecord="", CarryMicSensitivity=false)
            % Create a record at a location (state InProgress, its sequence
            % number taken) and return the CalibrationSession that measures it.
            %
            % Name=Value:
            %   Adapter   - stimgen.calibration.HwAdapter for the hardware
            %               ([] for an offline engine)
            %   Equipment - the equipment for this run: a struct (manifest
            %               field names, partial is fine), the ID of a stored
            %               set, or [] to use FromRecord's set, else the batch
            %               default, else none. It is a draft the session can
            %               edit until complete.
            %   Operator  - default the batch's
            %   FromRecord - a calibration ID whose .esgc SETTINGS (not its
            %               tables) start the new engine
            %   CarryMicSensitivity - also carry FromRecord's microphone
            %               sensitivity, its Known flag and its source into
            %               the new engine, so the reference step need not be
            %               repeated. Only done when FromRecord has a known
            %               sensitivity and the measurement equipment set is
            %               unchanged; otherwise nothing is carried and the
            %               reason is logged. A carried sensitivity is noted in
            %               the record's Notes.
            arguments
                obj
                locationId (1,1) string
                options.Adapter = []
                options.Equipment = []
                options.Operator (1,1) string = ""
                options.FromRecord (1,1) string = ""
                options.CarryMicSensitivity (1,1) logical = false
            end
            sess = obj.begin_session_(locationId, options, "");
        end

        function sess = repeat_calibration(obj, locationId, options)
            % sess = b.repeat_calibration(locationId, Adapter=, Equipment=, Operator=, ...
            %           CarryMicSensitivity=false)
            % Measure a location again: like start_calibration, with RepeatOf
            % set to the newest record there and that record's settings and
            % (unless Equipment is given) equipment set as the starting point.
            % The earlier record and its file are untouched.
            arguments
                obj
                locationId (1,1) string
                options.Adapter = []
                options.Equipment = []
                options.Operator (1,1) string = ""
                options.CarryMicSensitivity (1,1) logical = false
            end
            prior = obj.records_at(locationId);
            if isempty(prior)
                error('stimgen:calibration:Batch:noPreviousRecord', ...
                    'Location %s has no calibration to repeat.', locationId);
            end
            options.FromRecord = "";
            if prior(end).EsgcPath ~= "" && isfile(fullfile(obj.Folder, prior(end).EsgcPath))
                options.FromRecord = prior(end).CalibrationId;
            end
            sess = obj.begin_session_(locationId, options, prior(end).CalibrationId);
        end

        function rec = import_esgc(obj, esgcFile, options)
            % rec = b.import_esgc(esgcFile, Location="", Operator=, Equipment=[], Notes="")
            % Bring an existing single-location .esgc into the batch. The file
            % is copied under the batch's naming scheme (the source is never
            % modified, its path and checksum are recorded as provenance) and
            % becomes a record in MeasurementComplete with origin "imported",
            % no equipment record unless Equipment is given, and Location
            % optional. An import is never Verified by default; it can be
            % verified like any record. Orphans in calibrations/ are imported
            % the same way.
            arguments
                obj
                esgcFile (1,1) string
                options.Location (1,1) string = ""
                options.Operator (1,1) string = ""
                options.Equipment = []
                options.Notes (1,1) string = ""
            end
            if ~isfile(esgcFile) || ~strcmpi(extractAfter(esgcFile, strlength(esgcFile) - 5), ".esgc")
                error('stimgen:calibration:Batch:notEsgc', '"%s" is not an existing .esgc file.', esgcFile);
            end
            probe = load(esgcFile, '-mat');
            if ~isfield(probe, 'version')
                error('stimgen:calibration:Batch:notEsgc', ...
                    '"%s" has no schema version, so it is not a calibration file.', esgcFile);
            end
            locLabel = "imported";
            if options.Location ~= ""
                locLabel = obj.S_.Locations(obj.location_index_(options.Location)).Label;
            end
            op = obj.operator_(options.Operator);
            sourceSum = stimgen.util.file_checksum(esgcFile);

            S = obj.S_;
            calId = obj.new_id_();
            seq = S.NextSequence;
            S.NextSequence = seq + 1;
            when = obj.iso_now_();
            name = esgc_name_(seq, locLabel, when, calId);
            target = fullfile(obj.Folder, 'calibrations', name);
            partial = fullfile(obj.Folder, '_partial', name);
            obj.refuse_existing_(target);
            copyfile(esgcFile, partial);
            stimgen.util.atomic_move(partial, target, Overwrite=false);
            copySum = stimgen.util.file_checksum(target);
            if copySum ~= sourceSum
                delete(target);
                error('stimgen:calibration:Batch:copyMismatch', ...
                    'The copy of "%s" does not match its source.', esgcFile);
            end

            eng = stimgen.calibration.Engine.load(char(target));
            rec = stimgen.calibration.CalibrationRecord();
            rec.CalibrationId = calId;
            rec.BatchId = obj.BatchId;
            rec.LocationId = options.Location;
            rec.Sequence = seq;
            rec.Origin = "imported";
            rec.CreatedAt = when;
            rec.CompletedAt = when;
            rec.Operator = op;
            rec.OperatorSource = obj.OperatorSource;
            rec.Notes = options.Notes;
            rec.MeasuredAt = stimgen.calibration.manifest.iso_time(utc_(eng.CalibrationTimestamp));
            rec.SampleRateHz = import_rate_(eng);
            rec.Esgc = esgc_info_(target, obj.Folder, double(probe.version), copySum);
            rec.Content = content_from_engine_(eng);
            rec.EngineSettings = settings_from_engine_(eng);
            rec.Stimgen = struct('measuredWith', vrec_(eng.MeasuredWith), ...
                                 'savedWith', vrec_(stimgen.util.version_info()));
            rec.ImportedFrom = struct('path', char(esgcFile), 'importedAt', char(when), ...
                'checksum', checksum_(sourceSum));
            if ~isempty(options.Equipment)
                [S, setId] = obj.store_equipment_(S, ...
                    obj.resolve_equipment_(options.Equipment));
                rec.EquipmentSetId = setId;
                rec.EquipmentRecorded = isempty(stimgen.calibration.manifest.equipment_missing( ...
                    obj.equipment_in_(S, setId), false));
            end
            rec.StateHistory = struct('at', when, 'from', "", 'to', "MeasurementComplete", ...
                'by', op, 'reason', "imported");
            rec.State = "MeasurementComplete";
            S.Records(end+1) = rec;
            obj.commit_(S);
        end
    end

    % ------------------------------------------------------------------ %
    % State transitions
    methods
        function rec = begin_verification(obj, calibrationId, options)
            % rec = b.begin_verification(calibrationId, Operator=)
            % MeasurementComplete -> VerificationPending.
            arguments
                obj
                calibrationId (1,1) string
                options.Operator (1,1) string = ""
            end
            S = obj.S_;
            idx = obj.record_index_(calibrationId);
            S = obj.transition_(S, idx, "VerificationPending", obj.operator_(options.Operator), "");
            obj.commit_(S);
            rec = S.Records(idx);
        end

        function rec = cancel_verification(obj, calibrationId, options)
            % rec = b.cancel_verification(calibrationId, Operator=)
            % VerificationPending -> MeasurementComplete: no result was
            % produced.
            arguments
                obj
                calibrationId (1,1) string
                options.Operator (1,1) string = ""
            end
            S = obj.S_;
            idx = obj.record_index_(calibrationId);
            % InProgress -> MeasurementComplete is the session's move, not this one's.
            if S.Records(idx).State ~= "VerificationPending"
                error('stimgen:calibration:Batch:badTransition', ...
                    'Calibration %s is %s; only a VerificationPending one has a verification to cancel.', ...
                    short_(calibrationId), S.Records(idx).State);
            end
            S = obj.transition_(S, idx, "MeasurementComplete", obj.operator_(options.Operator), ...
                "verification cancelled");
            obj.commit_(S);
            rec = S.Records(idx);
        end

        function rec = verify(obj, calibrationId, options)
            % rec = b.verify(calibrationId, Outcome=, Method=, Result=, Evidence=, ...
            %           Operator=, Note="", Criteria=, SupersedePrevious=true)
            % Record a verification of a record in VerificationPending:
            % "passed" -> Verified, "failed" -> Failed. The .esgc is not
            % touched; the evidence goes in the manifest and, for a result
            % too big to summarise, a write-once sidecar file.
            %
            % Name=Value:
            %   Outcome  - "passed" or "failed" (required)
            %   Method   - what was done: "Engine.test_tones", "Engine.test_filter",
            %              "SpotCheck", "operator-attestation" (required)
            %   Result   - struct summarising the result (numbers, text)
            %   Criteria - struct of the thresholds applied
            %   Evidence - [] (none), or a struct with Kind:
            %              "embedded-esgc" (Field = where in the .esgc, e.g.
            %              "CalibrationData.toneTest": the test ran before the
            %              file was completed) or "sidecar-mat" (Data = struct
            %              saved as verification/<id>_<id>_<method>.mat with
            %              its checksum recorded)
            %   Note     - free text
            %   SupersedePrevious - when passing, the older Verified records at
            %              the same location become Superseded in the same
            %              write
            %   AllowChecksumMismatch - false (default). "passed" needs the
            %              record's .esgc: a missing file is fileMissing and
            %              one that no longer matches its recorded checksum
            %              is checksumMismatch, unless this is true. A pass
            %              supersedes the location's earlier Verified
            %              record, so passing a file that is not there left
            %              the location with no usable calibration.
            arguments
                obj
                calibrationId (1,1) string
                options.Outcome (1,1) string {mustBeMember(options.Outcome, ["passed", "failed"])}
                options.Method (1,1) string
                options.Result = struct()
                options.Criteria = struct()
                options.Evidence = []
                options.Operator (1,1) string = ""
                options.Note (1,1) string = ""
                options.SupersedePrevious (1,1) logical = true
                options.AllowChecksumMismatch (1,1) logical = false
            end
            S = obj.S_;
            idx = obj.record_index_(calibrationId);
            r = S.Records(idx);
            to = "Verified";
            if options.Outcome == "failed", to = "Failed"; end
            obj.require_transition_(r, to);
            if to == "Verified"
                view = obj.record(calibrationId);
                file = obj.esgc_file_(view);                 % fileMissing
                found = stimgen.util.file_checksum(file);
                if found ~= view.Checksum && ~options.AllowChecksumMismatch
                    error('stimgen:calibration:Batch:checksumMismatch', ...
                        ['The .esgc file of calibration %s no longer matches its recorded ' ...
                         'checksum (recorded %s, found %s), so it is not the file that was ' ...
                         'measured. Pass AllowChecksumMismatch=true to verify it anyway.'], ...
                        short_(view.CalibrationId), short_(view.Checksum), short_(found));
                end
            end
            op = obj.operator_(options.Operator);
            when = obj.iso_now_();
            verId = obj.new_id_();
            evidence = obj.write_evidence_(r, verId, options.Method, options.Evidence);
            entry = struct('verificationId', verId, 'performedAt', when, 'operator', op, ...
                'method', options.Method, 'outcome', options.Outcome, ...
                'criteria', json_safe_(options.Criteria), 'result', json_safe_(options.Result), ...
                'evidence', evidence, 'note', options.Note);
            if isempty(r.Verifications)
                r.Verifications = entry;
            else
                r.Verifications(end+1) = entry;
            end
            S.Records(idx) = r;
            reason = options.Note;
            if to == "Failed" && reason == ""
                reason = "verification by " + options.Method + " failed";
            end
            S = obj.transition_(S, idx, to, op, reason);
            if to == "Verified" && options.SupersedePrevious
                others = find(strs_(S.Records, 'LocationId') == r.LocationId ...
                    & strs_(S.Records, 'State') == "Verified" ...
                    & [S.Records.Sequence] < r.Sequence & r.LocationId ~= "");
                for k = others
                    S.Records(k).SupersededBy = r.CalibrationId;
                    S = obj.transition_(S, k, "Superseded", op, ...
                        "superseded by " + short_(r.CalibrationId) + " on verification");
                end
            end
            obj.commit_(S);
            rec = S.Records(idx);
        end

        function rec = mark_failed(obj, calibrationId, reason, options)
            % rec = b.mark_failed(calibrationId, reason, Operator=)
            % InProgress, MeasurementComplete or VerificationPending -> Failed.
            % A reason is required. A failed record is kept, with its file.
            arguments
                obj
                calibrationId (1,1) string
                reason (1,1) string
                options.Operator (1,1) string = ""
            end
            S = obj.S_;
            idx = obj.record_index_(calibrationId);
            S = obj.transition_(S, idx, "Failed", obj.operator_(options.Operator), reason);
            obj.commit_(S);
            rec = S.Records(idx);
        end

        function rec = supersede(obj, calibrationId, options)
            % rec = b.supersede(calibrationId, Reason=, By="", Operator=)
            % MeasurementComplete or Verified -> Superseded. By names the
            % record that replaces it; empty means invalidated with no
            % successor. A reason is required.
            arguments
                obj
                calibrationId (1,1) string
                options.Reason (1,1) string = ""
                options.By (1,1) string = ""
                options.Operator (1,1) string = ""
            end
            S = obj.S_;
            idx = obj.record_index_(calibrationId);
            if options.By ~= ""
                obj.record_index_(options.By);       % must exist
                S.Records(idx).SupersededBy = options.By;
            end
            S = obj.transition_(S, idx, "Superseded", obj.operator_(options.Operator), options.Reason);
            obj.commit_(S);
            rec = S.Records(idx);
        end
    end

    % ------------------------------------------------------------------ %
    % Using a calibration
    methods
        function sel = select(obj, calibrationId, options)
            % sel = b.select(calibrationId, Target=[], AllowChecksumMismatch=false)
            % Choose a Verified calibration for use. Selection is a use, not a
            % state: nothing in the manifest changes. It errors unless the
            % record is Verified (notVerified), whatever the state of the other
            % locations, and always hashes the file it returns.
            %
            % Returns a struct:
            %   Calibration          stimgen.StimCalibration restored from the .esgc
            %   Record               the CalibrationRecord
            %   EsgcFile             absolute path
            %   Checksum             SHA-256 of the file as found
            %   ChecksumVerified     true when it matches the manifest
            %   Warnings             struct array (kind, expected, actual, message,
            %                        field): check_compatibility's, plus a
            %                        "checksum-mismatch" one when the mismatch was
            %                        allowed
            %   CompatibilityChecked false when no Target was given, so a missing
            %                        check is never read as "compatible"
            %   SelectedAt           ISO 8601 UTC time of the call
            %
            % Target is a struct from stimgen.calibration.TargetHardware. A
            % missing file is fileMissing; a changed one checksumMismatch
            % unless AllowChecksumMismatch, which turns it into a warning for
            % the operator to acknowledge.
            arguments
                obj
                calibrationId (1,1) string
                options.Target = []
                options.AllowChecksumMismatch (1,1) logical = false
            end
            rec = obj.record(calibrationId);
            if rec.State ~= "Verified"
                error('stimgen:calibration:Batch:notVerified', ...
                    'Calibration %s is %s; only a Verified calibration can be selected.', ...
                    short_(rec.CalibrationId), rec.State);
            end
            file = obj.esgc_file_(rec);
            sum = stimgen.util.file_checksum(file);
            ok = (sum == rec.Checksum);
            warnings = empty_warnings_();
            if ~ok
                if ~options.AllowChecksumMismatch
                    error('stimgen:calibration:Batch:checksumMismatch', ...
                        ['The file for calibration %s no longer matches its recorded ' ...
                         'checksum (recorded %s, found %s).'], short_(rec.CalibrationId), ...
                        short_(rec.Checksum), short_(sum));
                end
                warnings(end+1, 1) = struct('kind', "checksum-mismatch", ...
                    'expected', rec.Checksum, 'actual', sum, ...
                    'message', "The calibration file has changed since it was recorded " ...
                    + "(checksum " + short_(rec.Checksum) + " recorded, " + short_(sum) + " found).", ...
                    'field', "esgc.checksum");
            end
            cal = stimgen.StimCalibration();
            cal.load_calibration(char(file));
            checked = ~isempty(options.Target);
            if checked
                w = stimgen.calibration.check_compatibility(rec, options.Target, ...
                    EquipmentSet=obj.equipment_for(rec));
                warnings = [warnings; w(:)];
            end
            sel = struct('Calibration', cal, 'Record', rec, 'EsgcFile', file, ...
                'Checksum', sum, 'ChecksumVerified', ok, 'Warnings', warnings, ...
                'CompatibilityChecked', checked, 'SelectedAt', obj.iso_now_());
        end

        function [cal, info] = load_calibration(obj, calibrationId)
            % [cal, info] = b.load_calibration(calibrationId)
            % The calibration of a record in ANY state, as a
            % stimgen.StimCalibration, for inspection. A missing file is
            % fileMissing; a file whose checksum differs loads with a warning
            % in the log and info.ChecksumVerified = false. info also has
            % EsgcFile. Use select to choose a calibration for an exposure.
            rec = obj.record(calibrationId);
            file = obj.esgc_file_(rec);
            sum = stimgen.util.file_checksum(file);
            ok = (sum == rec.Checksum);
            if ~ok
                stimgen.util.vprintf(0, 1, char("Calibration " + short_(rec.CalibrationId) ...
                    + ": the file no longer matches its recorded checksum; loading it anyway."));
            end
            cal = stimgen.StimCalibration();
            cal.load_calibration(char(file));
            info = struct('EsgcFile', file, 'ChecksumVerified', ok, 'Checksum', sum);
        end
    end

    % ------------------------------------------------------------------ %
    % Called by CalibrationSession only
    methods (Access = {?stimgen.calibration.CalibrationSession})
        function rec = complete_session_(obj, sess, requireEquipment)
            % Save the session's engine as the record's .esgc and move the
            % record InProgress -> MeasurementComplete.
            S = obj.S_;
            idx = obj.record_index_(sess.CalibrationId);
            r = S.Records(idx);
            obj.require_transition_(r, "MeasurementComplete");
            eng = sess.Engine;
            if ~eng.IsCalibrated
                error('stimgen:calibration:Batch:notCalibrated', ...
                    'Nothing to complete: the engine holds no calibration data.');
            end
            % A record is something an exposure can be played from. Calibration
            % data alone is not that: a background capture or a delay probe
            % makes the engine "calibrated" with no lookup table in it, and a
            % table swept with no measured sensitivity is on the 1 V/Pa
            % placeholder -- its levels are not dB SPL. Both used to complete,
            % and select did not warn.
            C = eng.CalibrationData;
            tables = ["tone", "click", "swept_sine"];
            has = false(size(tables));
            for t = 1:numel(tables)
                has(t) = isstruct(C) && isfield(C, tables(t)) && ~isempty(C.(tables(t)));
            end
            if ~any(has)
                error('stimgen:calibration:Batch:notCalibrated', ...
                    ['Nothing to complete: the engine holds no lookup table (tone, click or ' ...
                     'swept sine). A background or delay measurement alone is not a calibration.']);
            end
            if ~eng.MicSensitivityKnown
                error('stimgen:calibration:Batch:noMicSensitivity', ...
                    ['This session has no measured microphone sensitivity, so its tables are ' ...
                     'on the %.4g V/Pa placeholder and their levels are not dB SPL. Measure the ' ...
                     'reference (or carry or enter the sensitivity), sweep again, then complete.'], ...
                    eng.MicSensitivity);
            end
            for t = find(has)
                T = C.(tables(t));
                if isfield(T, 'mic_sensitivity') && isscalar(T.mic_sensitivity) ...
                        && isfinite(T.mic_sensitivity) && T.mic_sensitivity > 0 ...
                        && abs(20 * log10(eng.MicSensitivity / T.mic_sensitivity)) > 0.05
                    error('stimgen:calibration:Batch:staleTables', ...
                        ['The %s table was swept with a microphone sensitivity of %.6g V/Pa, but ' ...
                         'the session''s is now %.6g V/Pa: its levels are %.2f dB off that scale. ' ...
                         'Sweep it again after the reference, then complete.'], ...
                        strrep(tables(t), "_", " "), T.mic_sensitivity, eng.MicSensitivity, ...
                        abs(20 * log10(eng.MicSensitivity / T.mic_sensitivity)));
                end
            end

            % Equipment: normalise the draft, fill in what the engine knows
            % about the calibrator, and require the rest (or an explicit "not
            % available").
            es = stimgen.calibration.manifest.equipment_normalize(sess.Equipment);
            calibratorUsed = eng.MicSensitivitySource == "calibrator" ...
                && ~(isfinite(sess.CarriedMicSensitivity) ...
                     && eng.MicSensitivity == sess.CarriedMicSensitivity);
            if calibratorUsed
                es = fill_calibrator_(es, eng);
                % The reference was measured in this session, so a note that
                % the sensitivity was carried over from an earlier record is
                % no longer true of what the file holds.
                if contains(r.Notes, "carried over from calibration")
                    r.Notes = strtrim(r.Notes + " That carried value was then replaced: " ...
                        + "the reference was measured again in this session.");
                end
            end
            missing = stimgen.calibration.manifest.equipment_missing(es, calibratorUsed);
            if requireEquipment && ~isempty(missing)
                error('stimgen:calibration:Batch:equipmentIncomplete', ...
                    ['The equipment record is incomplete. Missing: %s. Fill them in, or mark a ' ...
                     'field as not available (equipment.notAvailable).'], join(missing, ", "));
            end
            hasEquipment = ~isequal(es, stimgen.calibration.manifest.equipment_template());
            if hasEquipment
                [S, setId] = obj.store_equipment_(S, es);
            else
                setId = "";
            end

            when = obj.iso_now_();
            loc = S.Locations(obj.location_index_(r.LocationId));
            name = esgc_name_(r.Sequence, loc.Label, when, r.CalibrationId);
            target = fullfile(obj.Folder, 'calibrations', name);
            partial = fullfile(obj.Folder, '_partial', name);
            obj.refuse_existing_(target);

            eng.save(char(partial));                       % Engine.save, into _partial
            stimgen.util.atomic_move(partial, target, Overwrite=false);
            sum = stimgen.util.file_checksum(target);

            rate = eng.Fs;
            if isfinite(eng.MeasurementSampleRate) && rate > 0 ...
                    && abs(eng.MeasurementSampleRate - rate) > 1e-6 * rate
                % The record describes the file, and the file's tables were
                % measured at the engine's MeasurementSampleRate.
                stimgen.util.vprintf(0, 1, ...
                    ['The adapter now runs at %g Hz but the tables were measured at %g Hz; ' ...
                     'recording the rate they were measured at.'], rate, eng.MeasurementSampleRate);
                rate = eng.MeasurementSampleRate;
            end
            if rate <= 0, rate = eng.MeasurementSampleRate; end

            r.MeasuredAt = stimgen.calibration.manifest.iso_time(utc_(eng.CalibrationTimestamp));
            r.CompletedAt = when;
            r.SampleRateHz = rate;
            r.EquipmentRecorded = hasEquipment && isempty(missing);
            r.EquipmentSetId = setId;
            r.Esgc = esgc_info_(target, obj.Folder, eng.SchemaVersion, sum);
            r.Content = content_from_engine_(eng);
            r.EngineSettings = settings_from_engine_(eng);
            r.Stimgen = struct('measuredWith', vrec_(eng.MeasuredWith), ...
                               'savedWith', vrec_(stimgen.util.version_info()));
            S.Records(idx) = r;
            S = obj.transition_(S, idx, "MeasurementComplete", sess.Operator, "");
            obj.commit_(S);
            rec = S.Records(idx);
        end

        function rec = abandon_session_(obj, sess, reason)
            % InProgress -> Failed for a session that gave up.
            S = obj.S_;
            idx = obj.record_index_(sess.CalibrationId);
            S = obj.transition_(S, idx, "Failed", sess.Operator, reason);
            obj.commit_(S);
            rec = S.Records(idx);
        end
    end

    % ------------------------------------------------------------------ %
    methods (Access = private)
        function sess = begin_session_(obj, locationId, options, repeatOf)
            % Shared body of start_calibration and repeat_calibration.
            locIdx = obj.location_index_(locationId);
            op = obj.operator_(options.Operator);
            if ~isempty(options.Adapter)
                mustBeA(options.Adapter, 'stimgen.calibration.HwAdapter');
            end

            % The equipment the run starts from.
            from = [];
            if options.FromRecord ~= ""
                from = obj.record(options.FromRecord);
            end
            if ~isempty(options.Equipment)
                draft = obj.resolve_equipment_(options.Equipment);
            elseif ~isempty(from) && from.EquipmentSetId ~= ""
                draft = obj.resolve_equipment_(char(from.EquipmentSetId));
            elseif obj.DefaultEquipmentSetId ~= ""
                draft = obj.resolve_equipment_(char(obj.DefaultEquipmentSetId));
            else
                draft = stimgen.calibration.manifest.equipment_template();
            end
            % A draft built from a stored set describes the hardware of the
            % run that set was recorded for; an Equipment argument describes
            % this one. Only the first is corrected from what the adapter
            % attached now says about itself.
            inherited = isempty(options.Equipment);
            draft = prefill_from_adapter_(draft, options.Adapter, inherited);

            eng = stimgen.calibration.Engine();
            if ~isempty(options.Adapter)
                eng.set_adapter(options.Adapter);
            end
            carried = NaN;
            carryNote = "";
            if ~isempty(from)
                prior = obj.load_prior_engine_(from);
                if ~isempty(prior)
                    copy_settings_(eng, prior);
                    if options.CarryMicSensitivity
                        [ok, why] = obj.can_carry_(from, prior, draft);
                        if ok
                            eng.restore(struct('MicSensitivity', prior.MicSensitivity, ...
                                'MicSensitivityKnown', prior.MicSensitivityKnown, ...
                                'MicSensitivitySource', prior.MicSensitivitySource));
                            carried = prior.MicSensitivity;
                            carryNote = "Microphone sensitivity " + sprintf('%.6g', carried) ...
                                + " V/Pa carried over from calibration " + short_(from.CalibrationId) + ".";
                        else
                            stimgen.util.vprintf(0, 1, char("Microphone sensitivity not carried over: " + why));
                        end
                    end
                elseif options.CarryMicSensitivity
                    stimgen.util.vprintf(0, 1, ...
                        'Microphone sensitivity not carried over: the earlier calibration file is not available.');
                end
            elseif options.CarryMicSensitivity
                stimgen.util.vprintf(0, 1, ...
                    'Microphone sensitivity not carried over: no FromRecord was given.');
            end

            S = obj.S_;
            calId = obj.new_id_();
            when = obj.iso_now_();
            rec = stimgen.calibration.CalibrationRecord();
            rec.CalibrationId = calId;
            rec.BatchId = obj.BatchId;
            rec.LocationId = obj.S_.Locations(locIdx).LocationId;
            rec.Sequence = S.NextSequence;
            S.NextSequence = S.NextSequence + 1;
            rec.Origin = "measured";
            rec.CreatedAt = when;
            rec.Operator = op;
            rec.OperatorSource = obj.OperatorSource;
            rec.RepeatOf = repeatOf;
            rec.Notes = carryNote;
            rec.Stimgen = struct('measuredWith', [], 'savedWith', vrec_(stimgen.util.version_info()));
            rec.StateHistory = struct('at', when, 'from', "", 'to', "InProgress", 'by', op, 'reason', "");
            rec.State = "InProgress";
            S.Records(end+1) = rec;
            obj.commit_(S);

            sess = stimgen.calibration.CalibrationSession(obj, calId, rec.LocationId, eng, ...
                draft, op, carried);
        end

        function eng = load_prior_engine_(obj, from)
            % The engine in an earlier record's file, or [] when it cannot be read.
            eng = [];
            if from.EsgcPath == "", return; end
            f = fullfile(obj.Folder, from.EsgcPath);
            if ~isfile(f), return; end
            try
                eng = stimgen.calibration.Engine.load(char(f));
            catch err
                stimgen.util.vprintf(0, 1, char("The earlier calibration file could not be read: " + err.message));
                eng = [];
            end
        end

        function [ok, why] = can_carry_(obj, from, prior, draft)
            % May the earlier record's microphone sensitivity be reused?
            ok = false;
            if ~prior.MicSensitivityKnown
                why = "the earlier calibration's sensitivity is not a known one.";
                return
            end
            % A run marked Failed is one somebody decided not to trust; the
            % reason may well have been its reference step (a calibrator not
            % seated on the microphone).
            if string(from.State) == "Failed"
                why = "the earlier calibration is marked Failed.";
                return
            end
            prev = obj.equipment_for(from);
            if isempty(prev)
                why = "the earlier calibration has no equipment record, so an unchanged microphone chain cannot be shown.";
                return
            end
            a = stimgen.calibration.manifest.encode(strip_identity_(prev).measurement);
            b = stimgen.calibration.manifest.encode(draft.measurement);
            if a ~= b
                why = "the measurement equipment differs from the earlier calibration's.";
                return
            end
            ok = true;
            why = "";
        end

        function resolved = resolve_equipment_(obj, equipment)
            % An Equipment argument -- struct or stored-set ID -- as a
            % normalised draft without identity.
            if ischar(equipment) || isstring(equipment)
                found = [];
                for k = 1:numel(obj.S_.Equipment)
                    if string(obj.S_.Equipment{k}.equipmentSetId) == string(equipment)
                        found = obj.S_.Equipment{k};
                    end
                end
                if isempty(found)
                    error('stimgen:calibration:Batch:unknownEquipmentSet', ...
                        'No equipment set %s in this batch.', string(equipment));
                end
                equipment = found;
            end
            resolved = stimgen.calibration.manifest.equipment_normalize(equipment);
        end

        function es = equipment_in_(~, S, setId)
            es = [];
            for k = 1:numel(S.Equipment)
                if string(S.Equipment{k}.equipmentSetId) == setId
                    es = S.Equipment{k};
                end
            end
        end

        function [S, setId] = store_equipment_(obj, S, es)
            % Add an equipment set unless an identical one is stored.
            key = stimgen.calibration.manifest.encode(es);
            for k = 1:numel(S.Equipment)
                if stimgen.calibration.manifest.encode(strip_identity_(S.Equipment{k})) == key
                    setId = string(S.Equipment{k}.equipmentSetId);
                    return
                end
            end
            setId = obj.new_id_();
            stored = struct('equipmentSetId', setId, 'createdAt', obj.iso_now_());
            names = fieldnames(es);
            for k = 1:numel(names)
                stored.(names{k}) = es.(names{k});
            end
            S.Equipment{end+1} = stored;
        end

        function evidence = write_evidence_(obj, r, verId, method, ev)
            % The manifest's evidence object; a sidecar is written first.
            if isempty(ev)
                evidence = [];
                return
            end
            kind = string(get_(ev, 'Kind', ""));
            switch kind
                case "embedded-esgc"
                    evidence = struct('kind', 'embedded-esgc', 'field', char(string(get_(ev, 'Field', ""))));
                case "sidecar-mat"
                    data = get_(ev, 'Data', struct());
                    if ~isstruct(data) || ~isscalar(data)
                        error('stimgen:calibration:Batch:badEvidence', ...
                            'Sidecar evidence needs Data as a scalar struct.');
                    end
                    slug = slug_(method, 24);
                    name = short_(r.CalibrationId) + "_" + short_(verId) + "_" + slug + ".mat";
                    target = fullfile(obj.Folder, 'verification', name);
                    partial = fullfile(obj.Folder, '_partial', name);
                    obj.refuse_existing_(target);
                    save(char(partial), '-struct', 'data');
                    stimgen.util.atomic_move(partial, target, Overwrite=false);
                    evidence = struct('kind', 'sidecar-mat', ...
                        'path', char("verification/" + name), ...
                        'checksum', checksum_(stimgen.util.file_checksum(target)));
                otherwise
                    error('stimgen:calibration:Batch:badEvidence', ...
                        'Evidence.Kind must be "embedded-esgc" or "sidecar-mat".');
            end
        end

        function S = transition_(obj, S, idx, to, operator, reason)
            % Move record idx to state `to` and log it, or badTransition.
            r = S.Records(idx);
            obj.require_transition_(r, to);
            if any(to == ["Failed", "Superseded"]) && strlength(strip(reason)) == 0
                error('stimgen:calibration:Batch:reasonRequired', ...
                    'A reason is required to move a calibration to %s.', to);
            end
            entry = struct('at', obj.iso_now_(), 'from', r.State, 'to', to, ...
                'by', operator, 'reason', reason);
            if isempty(r.StateHistory)
                r.StateHistory = entry;
            else
                r.StateHistory(end+1) = entry;
            end
            r.State = to;
            S.Records(idx) = r;
        end

        function require_transition_(~, r, to)
            t = stimgen.calibration.Batch.allowed_transitions();
            if ~any([t.From] == r.State & [t.To] == to)
                error('stimgen:calibration:Batch:badTransition', ...
                    'Calibration %s cannot move from %s to %s.', short_(r.CalibrationId), r.State, to);
            end
        end

        function idx = record_index_(obj, calibrationId)
            idx = find(strs_(obj.S_.Records, 'CalibrationId') == string(calibrationId), 1);
            if isempty(idx)
                error('stimgen:calibration:Batch:unknownCalibration', ...
                    'No calibration %s in this batch.', string(calibrationId));
            end
        end

        function idx = location_index_(obj, locationId)
            idx = find(strs_(obj.S_.Locations, 'LocationId') == string(locationId), 1);
            if isempty(idx)
                error('stimgen:calibration:Batch:unknownLocation', ...
                    'No location %s in this batch.', string(locationId));
            end
        end

        function file = esgc_file_(obj, rec)
            if rec.EsgcPath == ""
                error('stimgen:calibration:Batch:fileMissing', ...
                    'Calibration %s has no .esgc file.', short_(rec.CalibrationId));
            end
            file = string(fullfile(obj.Folder, rec.EsgcPath));
            if ~isfile(file)
                error('stimgen:calibration:Batch:fileMissing', ...
                    'The .esgc file of calibration %s is missing: %s', short_(rec.CalibrationId), file);
            end
        end

        function refuse_existing_(~, target)
            if isfile(target)
                error('stimgen:calibration:Batch:fileExists', ...
                    'Refusing to overwrite the existing file "%s".', target);
            end
        end

        function op = operator_(obj, op)
            if strlength(strip(op)) == 0, op = obj.Operator; end
        end

        function id = new_id_(obj)
            id = string(obj.IdGenerator());
        end

        function t = iso_now_(obj)
            t = stimgen.calibration.manifest.iso_time(obj.Clock());
        end

        function inject_(obj, options)
            if ~isempty(options.IdGenerator), obj.IdGenerator = options.IdGenerator; end
            if ~isempty(options.Clock), obj.Clock = options.Clock; end
            if ~isempty(options.FileOps), obj.FileOps = options.FileOps; end
        end

        function commit_(obj, S)
            % Persist state S as the next manifest revision and, only when
            % that succeeded, make it this object's state.
            newRevision = obj.Revision + 1;
            m = obj.manifest_from_(S, newRevision);
            problems = stimgen.calibration.manifest.validate(m);
            if ~isempty(problems)
                error('stimgen:calibration:Batch:invalidManifest', ...
                    'The manifest would be invalid: %s', join(problems, "; "));
            end
            text = stimgen.calibration.manifest.encode(m);

            partialFolder = fullfile(obj.Folder, '_partial');
            if ~isfolder(partialFolder), mkdir(partialFolder); end
            histFolder = fullfile(obj.Folder, 'manifest_history');
            if ~isfolder(histFolder), mkdir(histFolder); end

            if isfile(obj.ManifestFile)
                diskRevision = NaN;
                try
                    diskRevision = stimgen.calibration.Batch.read_manifest_(obj.ManifestFile).revision;
                catch
                    % unreadable: handled below
                end
                if isnan(diskRevision)
                    if ~obj.Recovered_
                        error('stimgen:calibration:Batch:badManifest', ...
                            ['The manifest on disk can no longer be read, so it is not being ' ...
                             'overwritten. Reopen the batch with Recover=true.']);
                    end
                    % Keep what was lost, then go on with the recovered state.
                    copyfile(obj.ManifestFile, fullfile(histFolder, ...
                        "calibration_batch.unreadable." + short_(string(obj.new_id_())) + ".json"));
                elseif diskRevision ~= obj.Revision
                    error('stimgen:calibration:Batch:conflict', ...
                        ['The manifest on disk is revision %d but this Batch last saw %d: ' ...
                         'another session changed the folder. Reopen it.'], diskRevision, obj.Revision);
                else
                    histFile = fullfile(histFolder, sprintf('calibration_batch.r%06d.json', diskRevision));
                    % A history file of this number that differs from the
                    % manifest being replaced means the folder was restored
                    % by hand to an older revision and has moved on again:
                    % the manifest is kept under a name of its own rather
                    % than dropped because the number is taken.
                    if isfile(histFile) && stimgen.util.file_checksum(histFile) ...
                            ~= stimgen.util.file_checksum(obj.ManifestFile)
                        histFile = fullfile(histFolder, sprintf( ...
                            'calibration_batch.r%06d.%s.json', diskRevision, ...
                            extractBefore(obj.new_id_() + "00000000", 9)));
                    end
                    if ~isfile(histFile)
                        tmp = fullfile(partialFolder, "." + obj.new_id_() + ".tmp");
                        copyfile(obj.ManifestFile, tmp);
                        stimgen.util.atomic_move(tmp, histFile, Overwrite=false);
                    end
                end
            end

            stimgen.util.atomic_write(obj.ManifestFile, text, ...
                TempFolder=partialFolder, Ops=obj.FileOps);
            obj.S_ = S;
            obj.Revision = newRevision;
            obj.Recovered_ = false;
        end

        function m = manifest_from_(obj, S, revision)
            % The manifest struct for state S (arrays as cells, unknowns [],
            % ready for manifest.encode).
            wb = vrec_(stimgen.util.version_info());
            wb.matlab = version('-release');
            m = struct('format', "stimgen-calibration-batch", ...
                'formatVersion', stimgen.calibration.manifest.current_version(), ...
                'revision', revision, 'nextSequence', S.NextSequence, ...
                'writtenAt', obj.iso_now_(), 'writtenBy', wb);
            nul = @(x) nullable_(x);
            m.batch = struct('batchId', obj.BatchId, 'name', obj.Name, ...
                'createdAt', obj.CreatedAt, 'operator', obj.Operator, ...
                'operatorSource', obj.OperatorSource, 'rigId', nul(obj.RigId), ...
                'setup', obj.Setup, 'notes', obj.Notes, ...
                'defaultEquipmentSetId', nul(obj.DefaultEquipmentSetId));
            m.arena = obj.Arena.toStruct();
            locs = cell(1, numel(S.Locations));
            for k = 1:numel(S.Locations), locs{k} = S.Locations(k).toStruct(); end
            m.locations = locs;
            m.equipmentSets = S.Equipment;
            recs = cell(1, numel(S.Records));
            for k = 1:numel(S.Records), recs{k} = S.Records(k).toStruct(); end
            m.calibrations = recs;
        end

        function apply_manifest_(obj, m)
            % Make a decoded, validated manifest this object's state.
            as = @stimgen.calibration.manifest.as_string;
            b = m.batch;
            obj.BatchId = as(b.batchId);
            obj.Name = as(b.name);
            obj.CreatedAt = as(b.createdAt);
            obj.Operator = as(b.operator);
            obj.OperatorSource = as(get_(b, 'operatorSource'), "caller");
            obj.RigId = as(get_(b, 'rigId'));
            obj.Setup = as(get_(b, 'setup'));
            obj.Notes = as(get_(b, 'notes'));
            obj.DefaultEquipmentSetId = as(get_(b, 'defaultEquipmentSetId'));
            obj.Arena = stimgen.calibration.Arena.fromStruct(m.arena);
            S = struct('Locations', stimgen.calibration.Location.empty(1, 0), ...
                'Equipment', {{}}, ...
                'Records', stimgen.calibration.CalibrationRecord.empty(1, 0), ...
                'NextSequence', double(m.nextSequence));
            locs = stimgen.calibration.manifest.as_cell(m.locations);
            for k = 1:numel(locs)
                S.Locations(end+1) = stimgen.calibration.Location.fromStruct(locs{k});
            end
            S.Equipment = stimgen.calibration.manifest.as_cell(m.equipmentSets);
            recs = stimgen.calibration.manifest.as_cell(m.calibrations);
            for k = 1:numel(recs)
                S.Records(end+1) = stimgen.calibration.CalibrationRecord.fromStruct(recs{k});
            end
            obj.S_ = S;
            obj.Revision = double(m.revision);
        end
    end

    % ------------------------------------------------------------------ %
    methods (Static, Access = private)
        function m = read_manifest_(file)
            % Read, decode, migrate and validate the manifest, or raise
            % badManifest / unsupportedFormat.
            if ~isfile(file)
                error('stimgen:calibration:Batch:badManifest', ...
                    'There is no calibration_batch.json at "%s".', file);
            end
            try
                text = read_text_(file);
                m = stimgen.calibration.manifest.decode(text);
                m = stimgen.calibration.manifest.migrate(m);
            catch err
                if strcmp(err.identifier, 'stimgen:calibration:manifest:unsupportedFormat')
                    error('stimgen:calibration:Batch:unsupportedFormat', '%s', err.message);
                end
                error('stimgen:calibration:Batch:badManifest', ...
                    'The manifest "%s" cannot be read: %s', file, err.message);
            end
            problems = stimgen.calibration.manifest.validate(m);
            if ~isempty(problems)
                error('stimgen:calibration:Batch:badManifest', ...
                    'The manifest "%s" is not valid: %s', file, join(problems, "; "));
            end
        end

        function [m, lostRevision] = recover_(folder, manifestFile, firstError)
            % The newest valid manifest_history file, and the revision lost.
            lostRevision = [];
            try
                % The top-level revision is the first one in the file, so it
                % can be read even when the rest of the text is cut off.
                tok = regexp(char(read_text_(manifestFile)), '"revision":\s*(\d+)', 'tokens', 'once');
                if ~isempty(tok), lostRevision = str2double(tok{1}); end
            catch
                % unknown
            end
            revs = sort(history_revisions_(folder), 'descend');
            for r = revs
                f = fullfile(folder, 'manifest_history', sprintf('calibration_batch.r%06d.json', r));
                try
                    m = stimgen.calibration.Batch.read_manifest_(f);
                    return
                catch
                    % try an older one
                end
            end
            error('stimgen:calibration:Batch:badManifest', ...
                '%s No valid manifest_history file exists to recover from.', firstError.message);
        end
    end
end


% ---------------------------------------------------------------------- %
% Local helpers
% ---------------------------------------------------------------------- %

function t = read_text_(file)
% A file as UTF-8 text.
fid = fopen(file, 'r');
if fid < 0
    error('stimgen:calibration:Batch:badManifest', 'Cannot open "%s".', file);
end
closer = onCleanup(@() fclose(fid));
bytes = fread(fid, Inf, '*uint8');
t = string(native2unicode(bytes(:).', 'UTF-8'));
end

function revs = history_revisions_(folder)
% Revision numbers of the files in manifest_history.
revs = zeros(1, 0);
d = dir(fullfile(folder, 'manifest_history', 'calibration_batch.r*.json'));
for k = 1:numel(d)
    tok = regexp(d(k).name, '^calibration_batch\.r(\d+)\.json$', 'tokens', 'once');
    if ~isempty(tok), revs(end+1) = str2double(tok{1}); end %#ok<AGROW>
end
end

function s = revision_text_(r)
if isempty(r), s = "(unknown)"; else, s = string(r); end
end

function s = short_(id)
% First eight characters of an ID or checksum, for messages and file names.
id = string(id);
s = extractBefore(id + "        ", 9);
s = strip(s);
end

function v = strs_(objs, prop)
% A string row of one text property across an object array (empty-safe, which
% [objs.Prop] is not: it gives [] and string comparison then errors).
if isempty(objs)
    v = strings(1, 0);
else
    v = reshape(string(arrayfun(@(o) string(o.(prop)), objs)), 1, []);
end
end

function v = get_(s, f, default)
if nargin < 3, default = []; end
if isstruct(s) && isfield(s, f), v = s.(f); else, v = default; end
end

function v = nullable_(x)
if strlength(x) == 0, v = []; else, v = x; end
end

function opts = parse_nv_(args, allowed)
% Name=Value pairs as a struct of only the ones given; unknown names error.
if mod(numel(args), 2) ~= 0
    error('stimgen:calibration:Batch:badOption', 'Options must be Name=Value pairs.');
end
opts = struct();
for k = 1:2:numel(args)
    name = string(args{k});
    hit = allowed(strcmpi(allowed, name));
    if isempty(hit)
        error('stimgen:calibration:Batch:badOption', ...
            'Unknown option "%s". Allowed: %s.', name, join(allowed, ", "));
    end
    opts.(char(hit)) = args{k + 1};
end
end

function t = text_(x)
% A value as text for the edit log.
if isnumeric(x)
    t = string(mat2str(x));
else
    t = string(x);
end
end

function s = slug_(label, maxLen)
% ASCII [a-z0-9-] of at most maxLen characters.
s = lower(char(label));
s = regexprep(s, '[^a-z0-9]+', '-');
s = regexprep(s, '^-+|-+$', '');
if isempty(s), s = 'x'; end
s = string(s(1:min(end, maxLen)));
s = regexprep(s, '-+$', '');
if strlength(s) == 0, s = "x"; end
end

function name = esgc_name_(seq, label, whenIso, calId)
% <NNNN>_<label slug>_<UTC yyyyMMddTHHmmssZ>_<first 8 of the ID>.esgc
stamp = regexprep(char(whenIso), '[-:]', '');
stamp = regexprep(stamp, '\.\d+', '');
name = sprintf('%04d_%s_%s_%s.esgc', seq, slug_(label, 24), stamp, short_(calId));
name = string(name);
end

function dt = utc_(t)
% A naive datetime from the engine (local time) as a UTC datetime.
if isnat(t)
    dt = NaT;
    return
end
if isempty(t.TimeZone)
    t.TimeZone = 'local';
end
t.TimeZone = 'UTC';
dt = t;
end

function c = checksum_(hex)
c = struct('algorithm', 'SHA-256', 'encoding', 'hex', 'value', char(hex));
end

function e = esgc_info_(file, folder, schemaVersion, sum)
d = dir(file);
rel = strrep(char(extractAfter(string(file), strlength(string(folder)))), filesep, '/');
rel = regexprep(rel, '^/', '');
e = struct('path', rel, 'schemaVersion', schemaVersion, 'sizeBytes', d.bytes, ...
    'checksum', checksum_(sum));
end

function v = vrec_(v)
% A version_info record, or [], in manifest form.
if isempty(v) || ~isstruct(v), v = []; return; end
end

function c = content_from_engine_(eng)
% The derived summary of an engine's tables.
cd = eng.CalibrationData;
tables = strings(1, 0);
freqs = [];
for name = ["tone", "click", "swept_sine"]
    if isstruct(cd) && isfield(cd, name) && isstruct(cd.(name))
        tables(end+1) = name; %#ok<AGROW>
        if isfield(cd.(name), 'frequency') && ~isempty(cd.(name).frequency)
            freqs = [freqs; double(cd.(name).frequency(:))]; %#ok<AGROW>
        end
    end
end
c = struct();
c.tables = cellstr(tables);
c.toneLutSource = char(eng.ToneLutSource);
if isempty(freqs)
    c.frequencyRangeHz = [];
else
    c.frequencyRangeHz = [min(freqs) max(freqs)];
end
eq = struct('designed', false, 'sampleRateHz', [], 'frequencyRangeHz', []);
if isstruct(cd) && isfield(cd, 'filter') && ~isempty(cd.filter)
    eq.designed = true;
    if isfield(cd, 'filterDesign') && isstruct(cd.filterDesign)
        if isfield(cd.filterDesign, 'sampleRate') && ~isempty(cd.filterDesign.sampleRate)
            eq.sampleRateHz = double(cd.filterDesign.sampleRate);
        end
        if isfield(cd.filterDesign, 'frequencyRange') && ~isempty(cd.filterDesign.frequencyRange)
            eq.frequencyRangeHz = double(cd.filterDesign.frequencyRange(:).');
        end
    end
end
c.equalizer = eq;
end

function s = settings_from_engine_(eng)
% The .esgc scalars that matter for review, mirrored read-only.
s = struct('micSensitivityVPerPa', eng.MicSensitivity, ...
    'micSensitivityKnown', eng.MicSensitivityKnown, ...
    'micSensitivitySource', char(eng.MicSensitivitySource), ...
    'referenceLevelDb', eng.ReferenceLevel, ...
    'referenceFrequencyHz', eng.ReferenceFrequency, ...
    'normativeDb', eng.NormativeValue, ...
    'excitationVoltage', eng.ExcitationVoltage, ...
    'maxOutputVoltage', eng.MaxOutputVoltage, ...
    'adcGainDb', eng.AdcGain, 'dacAttenuationDb', eng.DacAttenuation, ...
    'ambientTemperatureC', eng.AmbientTemperature, ...
    'toneLutSource', char(eng.ToneLutSource));
end

function r = import_rate_(eng)
% Sample rate of an imported calibration: the recorded measurement rate, else
% the equaliser's design rate, else unknown (NaN).
r = NaN;
if isfinite(eng.MeasurementSampleRate)
    r = eng.MeasurementSampleRate;
elseif isstruct(eng.CalibrationData) && isfield(eng.CalibrationData, 'filterDesign') ...
        && isstruct(eng.CalibrationData.filterDesign) ...
        && isfield(eng.CalibrationData.filterDesign, 'sampleRate') ...
        && ~isempty(eng.CalibrationData.filterDesign.sampleRate)
    r = double(eng.CalibrationData.filterDesign.sampleRate);
end
end

function folder = absolute_folder_(folder)
% A batch folder as an absolute path, resolved against the current directory
% once, when the batch is created or opened.
folder = string(folder);
f = char(folder);
isAbsolute = startsWith(f, '/') || startsWith(f, '\\') ...
    || ~isempty(regexp(f, '^[A-Za-z]:[\\/]', 'once'));
if ~isAbsolute
    folder = string(fullfile(pwd, f));
end
end

function es = fill_calibrator_(es, eng)
% A session that ran the reference step used a calibrator at the engine's
% ReferenceFrequency and ReferenceLevel; those are not typed twice.
rc = es.referenceCalibrator;
if isempty(rc), rc = struct(); end
if ~isfield(rc, 'make'), rc.make = []; end
if ~isfield(rc, 'model'), rc.model = []; end
if ~isfield(rc, 'serial'), rc.serial = []; end
% Written from the engine, not only when empty: these are the frequency and
% level the sensitivity in this record was computed from. A repeat inherits the
% earlier record's equipment set, and a value kept from it (a 94 dB calibrator
% where this session used 114) made the record contradict its own
% engineSettings.
for pair = {'frequencyHz', eng.ReferenceFrequency; 'levelDbSpl', eng.ReferenceLevel}.'
    name = pair{1};
    used = pair{2};
    if isfield(rc, name) && ~isempty(rc.(name)) && isnumeric(rc.(name)) ...
            && isscalar(rc.(name)) && rc.(name) ~= used
        stimgen.util.vprintf(0, 1, ...
            ['Equipment record: referenceCalibrator.%s was %g; the reference step in this ' ...
             'session used %g, which is what is recorded.'], name, rc.(name), used);
    end
    rc.(name) = used;
end
if ~isfield(rc, 'reference'), rc.reference = []; end
es.referenceCalibrator = orderfields(rc, {'make', 'model', 'serial', 'frequencyHz', 'levelDbSpl', 'reference'});
end

function es = prefill_from_adapter_(es, adapter, inherited)
% Fill empty acquisition and DAC identity from what the adapter says about
% its device; anything the operator entered for this session stays.
%
% inherited says the draft was not entered for this session but copied from a
% stored set (the earlier record's, or the batch default). There the adapter's
% own account of the converter and input it is using replaces what the set
% recorded: the set describes the hardware of an earlier run, and a repeat
% made through another input or another card used to be written into the
% manifest under the old one. It also made can_carry_ compare the earlier set
% with a copy of itself, so a microphone sensitivity was carried across to an
% input it was never measured on; with the draft corrected here, that
% comparison sees the difference and refuses.
if nargin < 3
    inherited = false;
end
if isempty(adapter), return; end
try
    d = adapter.describe_device();
catch
    return
end
id = "";
if isfield(d, 'Device') && strlength(string(d.Device)) > 0
    id = string(d.Device);
end
if id ~= ""
    if isempty(es.measurement.acquisition.id) || inherited
        es.measurement.acquisition.id = char(id);
    end
    if isempty(es.playback.dac.id) || inherited
        es.playback.dac.id = char(id);
    end
end
if isfield(d, 'InputChannel') && ~isempty(d.InputChannel) ...
        && (isempty(es.measurement.acquisition.channel) || inherited)
    es.measurement.acquisition.channel = char(string(d.InputChannel));
end
end

function copy_settings_(eng, prior)
% The earlier file's settings (not its tables, not its microphone
% sensitivity, not its notes) as the new engine's starting point.
eng.set_configuration( ...
    ReferenceLevel=prior.ReferenceLevel, ReferenceFrequency=prior.ReferenceFrequency, ...
    NormativeValue=prior.NormativeValue, ExcitationVoltage=prior.ExcitationVoltage, ...
    MaxOutputVoltage=prior.MaxOutputVoltage, AdcGain=prior.AdcGain, ...
    DacAttenuation=prior.DacAttenuation, AcCoupleResponse=prior.AcCoupleResponse, ...
    AcCoupleFrequency=prior.AcCoupleFrequency, ToneRampDuration=prior.ToneRampDuration, ...
    AmbientTemperature=prior.AmbientTemperature, SpectralWindow=prior.SpectralWindow, ...
    SpectralFftLength=prior.SpectralFftLength, ToneLutSource=prior.ToneLutSource);
end

function es = strip_identity_(es)
% An equipment set without its ID and creation time, for content comparison.
for f = ["equipmentSetId", "createdAt"]
    if isfield(es, f), es = rmfield(es, f); end
end
end

function w = empty_warnings_()
w = struct('kind', {}, 'expected', {}, 'actual', {}, 'message', {}, 'field', {});
w = w(:);
end

function x = json_safe_(x)
% Reduce a result struct to what the manifest can hold: numbers, logicals,
% text, nested structs and cells; datetimes become ISO strings and anything
% else its class name.
if isstruct(x)
    for e = 1:numel(x)
        for f = fieldnames(x).'
            x(e).(f{1}) = json_safe_(x(e).(f{1}));
        end
    end
elseif iscell(x)
    x = cellfun(@json_safe_, x, 'UniformOutput', false);
elseif isdatetime(x)
    x = char(stimgen.calibration.manifest.iso_time(x(1)));
elseif isnumeric(x) || islogical(x) || ischar(x) || isstring(x)
    return
elseif iscategorical(x)
    x = cellstr(string(x));
else
    x = ['(' class(x) ')'];
end
end
