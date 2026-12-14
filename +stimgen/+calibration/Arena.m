classdef Arena
    % stimgen.calibration.Arena
    % The physical space a calibration batch is made in, as a value.
    %
    % The coordinate convention is the laboratory's decision 11 and nothing
    % more: the origin is at a named corner of the arena, X and Y run along
    % the walls, Z is up from the floor. This class therefore records WHICH
    % corner and WHICH walls, as free text the operator writes, and the units;
    % it encodes no angle convention and no handedness. Every Location's
    % Position and SpeakerPosition are in this frame, in these units.
    %
    % An arena is owned by whoever keeps the arena registry (the host
    % application); a batch embeds a snapshot, identified by ArenaId and
    % Revision, so a batch stays meaningful when the registry moves on.
    %
    % Construction (all Name=Value; Name, OriginCorner, XAxisAlong,
    % YAxisAlong and Units are required, Units has no default):
    %   a = stimgen.calibration.Arena(Name="Arena A", ...
    %         OriginCorner="corner nearest the door", ...
    %         XAxisAlong="the wall with the door", ...
    %         YAxisAlong="the wall adjoining it", Units="cm", ...
    %         Dimensions=[80 80 70])
    %
    % See also: stimgen.calibration.Location, stimgen.calibration.Batch

    properties (Constant)
        ZAxis = "up from the floor"   % fixed by decision 11
    end

    properties
        ArenaId       (1,1) string = ""
        Revision      (1,1) double {mustBeInteger, mustBePositive} = 1
        Name          (1,1) string = ""
        OriginCorner  (1,1) string = ""      % which corner is (0,0,0), in words
        XAxisAlong    (1,1) string = ""      % which wall X runs along
        YAxisAlong    (1,1) string = ""      % which wall Y runs along
        Units         (1,1) string = ""      % "mm" | "cm" | "m"
        Dimensions    (1,3) double = [NaN NaN NaN]   % [x y z] extent, NaN where unknown
        Description   (1,1) string = ""
    end

    methods
        function obj = Arena(options)
            arguments
                options.ArenaId (1,1) string = ""
                options.Revision (1,1) double {mustBeInteger, mustBePositive} = 1
                options.Name (1,1) string = ""
                options.OriginCorner (1,1) string = ""
                options.XAxisAlong (1,1) string = ""
                options.YAxisAlong (1,1) string = ""
                options.Units (1,1) string = ""
                options.Dimensions (1,3) double = [NaN NaN NaN]
                options.Description (1,1) string = ""
            end
            required = ["Name", "OriginCorner", "XAxisAlong", "YAxisAlong", "Units"];
            for f = required
                if strlength(strip(options.(f))) == 0
                    error('stimgen:calibration:Arena:missingField', ...
                        ['Arena %s is required: decision 11 puts the origin at a ' ...
                         'named corner, with X and Y along named walls, in stated units.'], f);
                end
            end
            if ~any(options.Units == ["mm", "cm", "m"])
                error('stimgen:calibration:Arena:badUnits', ...
                    'Arena Units must be "mm", "cm" or "m", not "%s".', options.Units);
            end
            names = fieldnames(options);
            for k = 1:numel(names)
                obj.(names{k}) = options.(names{k});
            end
            if obj.ArenaId == ""
                obj.ArenaId = stimgen.util.new_uuid();
            end
        end

        function s = toStruct(obj)
            % s = toStruct(obj)
            % The manifest's "arena" object.
            s = struct('arenaId', obj.ArenaId, 'revision', obj.Revision, ...
                'name', obj.Name, 'originCorner', obj.OriginCorner, ...
                'xAxisAlong', obj.XAxisAlong, 'yAxisAlong', obj.YAxisAlong, ...
                'zAxis', obj.ZAxis, 'units', obj.Units, ...
                'dimensions', struct('x', obj.Dimensions(1), 'y', obj.Dimensions(2), ...
                                     'z', obj.Dimensions(3)), ...
                'description', obj.Description);
        end
    end

    methods (Static)
        function obj = fromStruct(s)
            % obj = Arena.fromStruct(s)
            % Rebuild from the manifest's "arena" object (decoded JSON).
            as = @stimgen.calibration.manifest.as_string;
            dims = [NaN NaN NaN];
            axisNames = 'xyz';
            if isfield(s, 'dimensions') && isstruct(s.dimensions)
                for k = 1:3
                    f = axisNames(k);
                    if isfield(s.dimensions, f) && ~isempty(s.dimensions.(f))
                        dims(k) = double(s.dimensions.(f));
                    end
                end
            end
            obj = stimgen.calibration.Arena(ArenaId=as(s.arenaId), ...
                Revision=double(s.revision), Name=as(s.name), ...
                OriginCorner=as(s.originCorner), XAxisAlong=as(s.xAxisAlong), ...
                YAxisAlong=as(s.yAxisAlong), Units=as(s.units), ...
                Dimensions=dims, Description=as(getfield_(s, 'description')));
        end
    end
end

function v = getfield_(s, f)
if isfield(s, f), v = s.(f); else, v = []; end
end
