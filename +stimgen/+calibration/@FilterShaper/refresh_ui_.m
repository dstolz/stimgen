function refresh_ui_(obj)
% refresh_ui_(obj)
% Bring the controls, their enabled state, the header and the report into
% line with Target, FitOptions, Results and the engine. No-op headless.
h = obj.handles;
if isempty(obj.Figure) || ~isvalid(obj.Figure) || ~isfield(h, 'StatusLabel')
    return
end

% ---- Header: what the measurement will go through ----
eng = obj.Engine;
online = ~isempty(eng.Adapter);
if online
    h.HeaderLabel.Text = sprintf('%s at %.10g Hz', class(eng.Adapter), eng.Fs);
else
    h.HeaderLabel.Text = 'Offline -- no hardware adapter attached. Measure and Fit are unavailable.';
end

% ---- Target ----
t = obj.Target;
h.TypeDrop.Value = char(t.Type);
switch t.Type
    case "lowpass"
        h.HighCorner.Value = t.Corner(1);
    case "highpass"
        h.LowCorner.Value = t.Corner(1);
    otherwise
        h.LowCorner.Value  = t.Corner(1);
        h.HighCorner.Value = t.Corner(2);
end
h.Slope.Value = t.SlopeDbPerOctave;
h.Floor.Value = t.FloorDb;

idle = ~obj.IsRunning;
h.TypeDrop.Enable   = on_off_(idle);
h.LowCorner.Enable  = on_off_(idle && t.Type ~= "lowpass");
h.HighCorner.Enable = on_off_(idle && t.Type ~= "highpass");
h.Slope.Enable      = on_off_(idle);
h.Floor.Enable      = on_off_(idle);

% ---- Options ----
o = obj.FitOptions;
keys = fieldnames(h.Opt);
for k = 1:numel(keys)
    fld = h.Opt.(keys{k});
    if isfield(o, keys{k}) && isscalar(o.(keys{k})) && ~isnan(o.(keys{k}))
        fld.Value = sprintf('%.10g', double(o.(keys{k})));
    else
        fld.Value = '';
    end
    fld.Enable = on_off_(idle);
end
if isfield(o, 'FrequencyRange') && numel(o.FrequencyRange) == 2
    h.BandLo.Value = sprintf('%.10g', o.FrequencyRange(1));
    h.BandHi.Value = sprintf('%.10g', o.FrequencyRange(2));
else
    % No band set. An end typed on its own is still shown, so the other can
    % be typed after it (read_controls_ keeps it in BandDraft_).
    h.BandLo.Value = draft_text_(obj.BandDraft_(1));
    h.BandHi.Value = draft_text_(obj.BandDraft_(2));
end
h.BandLo.Enable = on_off_(idle);
h.BandHi.Enable = on_off_(idle);
h.AbortCheck.Value  = ~isfield(o, 'AbortOnClipping') || logical(o.AbortOnClipping);
h.AbortCheck.Enable = on_off_(idle);

% ---- Actions ----
hasFilter = ~isempty(obj.Results) && ~isempty(obj.Results.filter);
h.MeasureBtn.Enable = on_off_(idle && online);
h.FitBtn.Enable     = on_off_(idle && online);
h.StopBtn.Enable    = on_off_(~idle);
h.AbortBtn.Enable   = on_off_(~idle);
h.ExportBtn.Enable  = on_off_(idle && hasFilter);
h.CopyBtn.Enable    = on_off_(idle && hasFilter);
h.SaveBtn.Enable    = on_off_(idle && eng.IsCalibrated);

% ---- Report ----
if isempty(obj.Results)
    h.Report.Value = {'No measurement yet.'};
else
    h.Report.Value = cellstr(stimgen.calibration.Engine.shaped_filter_report(obj.Results));
end
end


% ------------------------------------------------------------------------ %
function s = on_off_(tf)
if tf
    s = 'on';
else
    s = 'off';
end
end


function t = draft_text_(v)
% A half-entered band end as field text; blank when there is none.
if isfinite(v)
    t = sprintf('%.10g', v);
else
    t = '';
end
end
