classdef Location
    % stimgen.calibration.Location
    % A stable physical position in an arena where a calibration is made, as a
    % value.
    %
    % LocationId is the identity and is reused: across recalibrations at the
    % place, and across batches when the definition is unchanged
    % (Batch.adopt_location). Changing the material geometry of a location
    % that a calibration already refers to makes a different location --
    % Batch.revise_location gives a new LocationId with ReplacesLocationId
    % pointing at the old one -- so a calibration never silently describes a
    % place it was not made at. Material geometry is the arena, Position,
    % SpeakerPosition, MicOrientation and SpeakerOrientation (the laboratory's
    % question 6 default); label, description, notes and the geometry
    % reference are editable and logged in Edits.
    %
    % Position and SpeakerPosition are [x y z] in the units and frame of the
    % arena (decision 11: origin at its named corner, X and Y along the walls,
    % Z up from the floor); NaN where not given. Measurement height is
    % Position(3). The two orientations are free text: decision 11 fixes no
    % angle convention.
    %
    % See also: stimgen.calibration.Arena, stimgen.calibration.Batch

    properties (Constant)
        % Properties whose change makes a different place (see above).
        GeometryProperties = ["Position", "SpeakerPosition", "MicOrientation", "SpeakerOrientation"]
    end

    properties
        LocationId          (1,1) string = ""
        Revision            (1,1) double {mustBeInteger, mustBePositive} = 1
        ReplacesLocationId  (1,1) string = ""      % "" = replaces nothing
        Label               (1,1) string = ""      % required; always present
        Description         (1,1) string = ""
        ArenaId             (1,1) string = ""
        ArenaRevision       (1,1) double = NaN     % revision of the arena the position is in; NaN if not recorded
        Position            (1,3) double = [NaN NaN NaN]
        SpeakerPosition     (1,3) double = [NaN NaN NaN]
        MicOrientation      (1,1) string = ""
        SpeakerOrientation  (1,1) string = ""
        RigGeometryRef      (1,1) string = ""
        Notes               (1,1) string = ""
        CreatedAt           (1,1) string = ""      % ISO 8601 UTC
        % Append-only log of non-geometry edits: a struct array with fields
        % at, operator, field, old, new (all strings).
        Edits = struct('at', {}, 'operator', {}, 'field', {}, 'old', {}, 'new', {})
    end

    methods
        function obj = Location(options)
            % obj = stimgen.calibration.Location(Label=..., Name=Value...)
            % Label is required. LocationId defaults to a new UUID.
            arguments
                options.LocationId (1,1) string = ""
                options.Revision (1,1) double {mustBeInteger, mustBePositive} = 1
                options.ReplacesLocationId (1,1) string = ""
                options.Label (1,1) string = ""
                options.Description (1,1) string = ""
                options.ArenaId (1,1) string = ""
                options.ArenaRevision (1,1) double = NaN
                options.Position (1,3) double = [NaN NaN NaN]
                options.SpeakerPosition (1,3) double = [NaN NaN NaN]
                options.MicOrientation (1,1) string = ""
                options.SpeakerOrientation (1,1) string = ""
                options.RigGeometryRef (1,1) string = ""
                options.Notes (1,1) string = ""
                options.CreatedAt (1,1) string = ""
            end
            if strlength(strip(options.Label)) == 0
                error('stimgen:calibration:Location:missingLabel', ...
                    'A location needs a Label, so one without coordinates is still usable.');
            end
            names = fieldnames(options);
            for k = 1:numel(names)
                obj.(names{k}) = options.(names{k});
            end
            if obj.LocationId == ""
                obj.LocationId = stimgen.util.new_uuid();
            end
        end

        function s = toStruct(obj)
            % s = toStruct(obj)
            % The manifest's location object (design note 3.3).
            nul = @(x) nullable_(x);
            s = struct('locationId', obj.LocationId, 'revision', obj.Revision, ...
                'replacesLocationId', nul(obj.ReplacesLocationId), ...
                'label', obj.Label, 'description', obj.Description, ...
                'arenaId', obj.ArenaId, 'arenaRevision', obj.ArenaRevision, ...
                'position', xyz_(obj.Position), ...
                'speakerPosition', xyz_(obj.SpeakerPosition), ...
                'micOrientation', nul(obj.MicOrientation), ...
                'speakerOrientation', nul(obj.SpeakerOrientation), ...
                'rigGeometryRef', nul(obj.RigGeometryRef), ...
                'notes', obj.Notes, 'createdAt', obj.CreatedAt, ...
                'edits', {num2cell(obj.Edits(:).')});
        end
    end

    methods (Static)
        function obj = fromStruct(s)
            % obj = Location.fromStruct(s)
            % Rebuild from a manifest location object (decoded JSON).
            as = @stimgen.calibration.manifest.as_string;
            g = @(f) get_(s, f);
            edits = stimgen.calibration.manifest.as_cell(g('edits'));
            E = struct('at', {}, 'operator', {}, 'field', {}, 'old', {}, 'new', {});
            for k = 1:numel(edits)
                e = edits{k};
                E(end+1) = struct('at', as(get_(e, 'at')), 'operator', as(get_(e, 'operator')), ...
                    'field', as(get_(e, 'field')), 'old', as(get_(e, 'old')), ...
                    'new', as(get_(e, 'new'))); %#ok<AGROW>
            end
            ar = g('arenaRevision');
            if isempty(ar), ar = NaN; end
            obj = stimgen.calibration.Location(LocationId=as(g('locationId')), ...
                Revision=double(g('revision')), ...
                ReplacesLocationId=as(g('replacesLocationId')), ...
                Label=as(g('label')), Description=as(g('description')), ...
                ArenaId=as(g('arenaId')), ArenaRevision=double(ar), ...
                Position=pos_(g('position')), SpeakerPosition=pos_(g('speakerPosition')), ...
                MicOrientation=as(g('micOrientation')), ...
                SpeakerOrientation=as(g('speakerOrientation')), ...
                RigGeometryRef=as(g('rigGeometryRef')), Notes=as(g('notes')), ...
                CreatedAt=as(g('createdAt')));
            obj.Edits = E;
        end
    end
end


function v = nullable_(x)
% "" is how an unset optional text field is held; the manifest writes null.
if strlength(x) == 0, v = []; else, v = x; end
end

function s = xyz_(p)
s = struct('x', p(1), 'y', p(2), 'z', p(3));
end

function p = pos_(s)
p = [NaN NaN NaN];
if isstruct(s)
    axisNames = 'xyz';
    for k = 1:3
        f = axisNames(k);
        if isfield(s, f) && ~isempty(s.(f)), p(k) = double(s.(f)); end
    end
end
end

function v = get_(s, f)
if isstruct(s) && isfield(s, f), v = s.(f); else, v = []; end
end
