function read_controls_(obj, strict)
% read_controls_(obj)
% read_controls_(obj, strict)
% Take the window's controls into Target and FitOptions. No-op headless.
%
% Only the options the window has a field for are written; anything else in
% FitOptions (StepFraction, Duration, ...) is left as the caller set it. A
% blank option field removes the option, so the engine's default applies.
%
% strict (default true) is how a run reads them: a fit band with one end
% given is an error. An edit reads them with strict = false, because the two
% ends are two fields and one is always committed before the other: judged
% then, the first end typed raised "give both ends" and the refresh that
% followed blanked it, so a band could never be entered. A half-entered band
% is kept as typed (BandDraft_) and is not a fit band until it has both ends.
if nargin < 2
    strict = true;
end
h = obj.handles;
if ~isfield(h, 'TypeDrop') || ~isvalid(h.TypeDrop)
    return
end

lo    = h.LowCorner.Value;
hi    = h.HighCorner.Value;
slope = h.Slope.Value;
floorDb = h.Floor.Value;
switch string(h.TypeDrop.Value)
    case "lowpass"
        target = stimgen.calibration.TargetShape.lowpass(hi, slope, FloorDb=floorDb);
    case "highpass"
        target = stimgen.calibration.TargetShape.highpass(lo, slope, FloorDb=floorDb);
    otherwise
        if hi <= lo
            error('stimgen:calibration:FilterShaper:badCorners', ...
                'A band-pass needs its high corner above its low corner.');
        end
        target = stimgen.calibration.TargetShape.bandpass([lo hi], slope, FloorDb=floorDb);
end

o = obj.FitOptions;
keys = fieldnames(h.Opt);
for k = 1:numel(keys)
    o = set_or_clear_(o, keys{k}, parse_(h.Opt.(keys{k}).Value, keys{k}));
end
o.AbortOnClipping = logical(h.AbortCheck.Value);

bLo = parse_(h.BandLo.Value, 'Band low');
bHi = parse_(h.BandHi.Value, 'Band high');
draft = [NaN NaN];
if isempty(bLo) && isempty(bHi)
    if isfield(o, 'FrequencyRange'), o = rmfield(o, 'FrequencyRange'); end
elseif isempty(bLo) || isempty(bHi)
    if strict
        error('stimgen:calibration:FilterShaper:badOption', ...
            'Give both ends of the fit band, or leave both blank for the default.');
    end
    % One end so far: not a band yet. The default applies until the other
    % end arrives, and the end that was typed stays on screen.
    if isfield(o, 'FrequencyRange'), o = rmfield(o, 'FrequencyRange'); end
    if ~isempty(bLo), draft(1) = bLo; end
    if ~isempty(bHi), draft(2) = bHi; end
else
    o.FrequencyRange = [bLo bHi];
end
obj.BandDraft_ = draft;

obj.Target = target;
obj.FitOptions = o;
end


% ------------------------------------------------------------------------ %
function v = parse_(txt, name)
% Text of an option field as a number; [] when blank.
txt = strtrim(char(txt));
if isempty(txt)
    v = [];
    return
end
v = str2double(txt);
if isnan(v)
    error('stimgen:calibration:FilterShaper:badOption', ...
        '"%s" is not a number (%s). Leave the field blank for the default.', txt, name);
end
end

function o = set_or_clear_(o, key, v)
if isempty(v)
    if isfield(o, key), o = rmfield(o, key); end
else
    o.(key) = v;
end
end
