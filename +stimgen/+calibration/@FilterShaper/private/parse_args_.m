function a = parse_args_(args)
% a = parse_args_(args)
% Sort FilterShaper constructor arguments by type, then by name.
a = struct('Engine', [], 'Adapter', [], 'Host', [], 'Target', [], ...
    'RunGuard', [], 'Show', true);

k = 1;
while k <= numel(args)
    v = args{k};

    % A Name,Value pair starts where the positional arguments stop being
    % recognizable objects.
    if (ischar(v) && isrow(v)) || (isstring(v) && isscalar(v))
        name = string(v);
        if k == numel(args)
            error('stimgen:calibration:FilterShaper:badArgs', ...
                'The "%s" argument has no value after it.', name);
        end
        value = args{k + 1};
        switch lower(name)
            case "engine",   a.Engine   = value;
            case "adapter",  a.Adapter  = value;
            case "host",     a.Host     = value;
            case "target",   a.Target   = value;
            case "runguard", a.RunGuard = value;
            case "show",     a.Show     = logical(value);
            otherwise
                error('stimgen:calibration:FilterShaper:badArgs', ...
                    ['"%s" is not a stimgen.calibration.FilterShaper argument. ' ...
                     'Expected Engine, Adapter, Host, Target, RunGuard or Show.'], name);
        end
        k = k + 2;
        continue
    end

    if isa(v, 'stimgen.calibration.Engine')
        a.Engine = v;
    elseif isa(v, 'stimgen.calibration.HwAdapter')
        a.Adapter = v;
    elseif isa(v, 'stimgen.HardwareHost')
        a.Host = v;
    elseif isa(v, 'stimgen.calibration.TargetShape')
        a.Target = v;
    elseif isempty(v)
        % Tolerated so a caller can pass through an unset handle.
    else
        error('stimgen:calibration:FilterShaper:badArgs', ...
            ['Unrecognized argument of class %s. Expected an Engine, an HwAdapter, ' ...
             'a HardwareHost or a TargetShape.'], class(v));
    end
    k = k + 1;
end

if ~isempty(a.Target) && ~isa(a.Target, 'stimgen.calibration.TargetShape')
    error('stimgen:calibration:FilterShaper:badArgs', ...
        'Target must be a stimgen.calibration.TargetShape.');
end
if ~isempty(a.Engine) && ~isa(a.Engine, 'stimgen.calibration.Engine')
    error('stimgen:calibration:FilterShaper:badArgs', ...
        'Engine must be a stimgen.calibration.Engine.');
end
end
