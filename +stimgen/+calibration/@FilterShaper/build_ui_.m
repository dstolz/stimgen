function build_ui_(obj)
% build_ui_(obj) - Build the Filter Shaper uifigure and all its components.
%
% Layout: a header line across the top; on the left the target, the fit
% settings, the protection limits, the actions and a text report; on the
% right the response plot, the filter's gain and impulse response, and the
% error and convergence plots; a status line along the bottom.

tip = @(key) stimgen.util.tooltip('FilterShaper', key);

f = uifigure('Name', 'Filter Shaper', 'Position', [120 60 1280 880]);
f.DeleteFcn = @(~,~) delete(obj);
obj.Figure = f;

g = uigridlayout(f);
g.ColumnWidth = {350, '1x'};
g.RowHeight   = {24, '1x', 22};
g.Padding     = [6 6 6 6];
g.RowSpacing  = 4;
g.ColumnSpacing = 6;

h = uilabel(g, 'Text', '', 'FontWeight', 'bold', 'FontSize', 13);
h.Layout.Row    = 1;
h.Layout.Column = [1 2];
obj.handles.HeaderLabel = h;

% ---- Left column ----
left = uigridlayout(g);
left.Layout.Row    = 2;
left.Layout.Column = 1;
left.ColumnWidth   = {'1x'};
left.RowHeight     = {162, 213, 266, 60, '1x'};
left.Padding       = [0 0 0 0];
left.RowSpacing    = 6;

edit = @(~,~) on_edit_(obj);

% Target
pg = panel_grid_(left, 'Target shape', 5);
uilabel(pg, 'Text', 'Shape', 'Tooltip', tip('Type'));
obj.handles.TypeDrop = uidropdown(pg, ...
    'Items', {'Low-pass', 'High-pass', 'Band-pass'}, ...
    'ItemsData', {'lowpass', 'highpass', 'bandpass'}, ...
    'Tooltip', tip('Type'), 'ValueChangedFcn', edit);
obj.handles.LowCorner  = number_row_(pg, 'Low corner (Hz)',  tip('LowCorner'),  500,  [1 1e6], edit);
obj.handles.HighCorner = number_row_(pg, 'High corner (Hz)', tip('HighCorner'), 8000, [1 1e6], edit);
obj.handles.Slope      = number_row_(pg, 'Slope (dB/octave)', tip('Slope'), 24, [1 200], edit);
obj.handles.Floor      = number_row_(pg, 'Floor (dB)', tip('Floor'), -60, [-200 -1], edit);

% Fit
pg = panel_grid_(left, 'Fit', 7);
opt = struct();
opt.NumCoefficients = text_row_(pg, 'Filter taps',        tip('NumCoefficients'), edit);
opt.MaxCoefficients = text_row_(pg, 'Fewest taps up to',  tip('MaxCoefficients'), edit);
obj.handles.BandLo  = text_row_(pg, 'Band low (Hz)',      tip('BandLo'),          edit);
obj.handles.BandHi  = text_row_(pg, 'Band high (Hz)',     tip('BandHi'),          edit);
opt.ToleranceDb     = text_row_(pg, 'Tolerance (dB)',     tip('ToleranceDb'),     edit);
opt.MaxIterations   = text_row_(pg, 'Max iterations',     tip('MaxIterations'),   edit);
opt.RepeatCount     = text_row_(pg, 'Repeats',            tip('RepeatCount'),     edit);

% Protection
pg = panel_grid_(left, 'Speaker protection', 9);
opt.ProbeVoltage    = text_row_(pg, 'Probe voltage (V)',     tip('ProbeVoltage'),    edit);
opt.MaxDriveVoltage = text_row_(pg, 'Max drive voltage (V)', tip('MaxDriveVoltage'), edit);
opt.MaxBoostDb      = text_row_(pg, 'Max boost (dB)',        tip('MaxBoostDb'),      edit);
opt.MaxCutDb        = text_row_(pg, 'Max cut (dB)',          tip('MaxCutDb'),        edit);
opt.NoBoostBelowHz  = text_row_(pg, 'No boost below (Hz)',   tip('NoBoostBelowHz'),  edit);
opt.NoBoostAboveHz  = text_row_(pg, 'No boost above (Hz)',   tip('NoBoostAboveHz'),  edit);
opt.MaxStepDb       = text_row_(pg, 'Max step (dB)',         tip('MaxStepDb'),       edit);
opt.MaxSplDb        = text_row_(pg, 'Max level (dB SPL)',    tip('MaxSplDb'),        edit);
uilabel(pg, 'Text', 'Abort on clipping', 'Tooltip', tip('AbortOnClipping'));
obj.handles.AbortCheck = uicheckbox(pg, 'Text', '', ...
    'Tooltip', tip('AbortOnClipping'), 'ValueChangedFcn', edit);
obj.handles.Opt = opt;

% Actions
bg = uigridlayout(left);
bg.ColumnWidth = {'1.5x', '0.8x', '1x', '1x'};
bg.RowHeight   = {26, 26};
bg.Padding     = [0 0 0 0];
bg.RowSpacing  = 4;
bg.ColumnSpacing = 4;
obj.handles.MeasureBtn = uibutton(bg, 'Text', 'Measure Speaker', ...
    'Tooltip', tip('MeasureBtn'), 'ButtonPushedFcn', @(~,~) on_run_(obj, true));
obj.handles.FitBtn = uibutton(bg, 'Text', 'Fit', 'FontWeight', 'bold', ...
    'Tooltip', tip('FitBtn'), 'ButtonPushedFcn', @(~,~) on_run_(obj, false));
obj.handles.StopBtn = uibutton(bg, 'Text', 'Stop', ...
    'Tooltip', tip('StopBtn'), 'ButtonPushedFcn', @(~,~) obj.stop());
obj.handles.AbortBtn = uibutton(bg, 'Text', 'Abort', ...
    'Tooltip', tip('AbortBtn'), 'ButtonPushedFcn', @(~,~) obj.abort());
obj.handles.ExportBtn = uibutton(bg, 'Text', 'Export Filter...', ...
    'Tooltip', tip('ExportBtn'), 'ButtonPushedFcn', @(~,~) on_action_(obj, @() obj.export_filter()));
obj.handles.CopyBtn = uibutton(bg, 'Text', 'Copy Taps', ...
    'Tooltip', tip('CopyBtn'), 'ButtonPushedFcn', @(~,~) on_action_(obj, @() copy_taps_(obj)));
obj.handles.SaveBtn = uibutton(bg, 'Text', 'Save...', ...
    'Tooltip', tip('SaveBtn'), 'ButtonPushedFcn', @(~,~) on_action_(obj, @() obj.save_calibration()));

% Report
obj.handles.Report = uitextarea(left, 'Editable', 'off', ...
    'FontName', 'Consolas', 'FontSize', 11, 'Tooltip', tip('Report'));

% ---- Right column: plots ----
% Top: the response being matched. Middle: the filter being made -- its gain
% against what was asked of it and the ceiling the limits allow, and its
% taps. Bottom: how far off the match is, across frequency and by iteration.
% All six redraw as each filter is designed and again as it is measured.
right = uigridlayout(g);
right.Layout.Row    = 2;
right.Layout.Column = 2;
right.ColumnWidth   = {'3x', '2x'};
right.RowHeight     = {'2x', '1.4x', '1x'};
right.Padding       = [0 0 0 0];
right.RowSpacing    = 4;

obj.handles.AxResponse = axes_(right, 1, [1 2], true, ...
    'Response', 'frequency (Hz)', 'dB re passband');
obj.handles.AxFilter = axes_(right, 2, 1, true, ...
    'Filter gain', 'frequency (Hz)', 'dB re filter peak');
obj.handles.AxTaps = axes_(right, 2, 2, false, ...
    'Filter impulse response', 'time (ms)', 'tap value');
obj.handles.AxError = axes_(right, 3, 1, true, ...
    'Error (measured - target)', 'frequency (Hz)', 'dB');
obj.handles.AxConverge = axes_(right, 3, 2, false, ...
    'Convergence', 'iteration', 'worst error (dB)');

% ---- Status ----
s = uilabel(g, 'Text', '', 'FontColor', [0.35 0.35 0.35]);
s.Layout.Row    = 3;
s.Layout.Column = [1 2];
obj.handles.StatusLabel = s;
end


% ------------------------------------------------------------------------ %
function pg = panel_grid_(parent, titleText, nRows)
% A titled panel holding a two-column label/field grid of nRows rows.
p  = uipanel(parent, 'Title', titleText, 'FontWeight', 'bold');
pg = uigridlayout(p);
pg.ColumnWidth = {'1x', 110};
pg.RowHeight   = repmat({22}, 1, nRows);
pg.Padding     = [6 4 6 4];
pg.RowSpacing  = 3;
end

function ax = axes_(parent, row, col, logX, titleText, xText, yText)
% One plot of the right-hand column.
ax = uiaxes(parent);
ax.Layout.Row    = row;
ax.Layout.Column = col;
if logX
    ax.XScale = 'log';
end
grid(ax, 'on'); box(ax, 'on');
title(ax, titleText);
xlabel(ax, xText);
ylabel(ax, yText);
end

function h = number_row_(pg, labelText, tipText, value, limits, callback)
% A label and a numeric field that always holds a value.
uilabel(pg, 'Text', labelText, 'Tooltip', tipText);
h = uieditfield(pg, 'numeric', 'Value', value, 'Limits', limits, 'ValueDisplayFormat', '%.10g', ...
    'Tooltip', tipText, 'ValueChangedFcn', callback);
end

function h = text_row_(pg, labelText, tipText, callback)
% A label and a text field for an option: blank means "the default".
uilabel(pg, 'Text', labelText, 'Tooltip', tipText);
h = uieditfield(pg, 'text', 'HorizontalAlignment', 'right', ...
    'Tooltip', tipText, 'ValueChangedFcn', callback);
end


% ------------------------------------------------------------------------ %
function on_edit_(obj)
% A control changed: take the controls into Target/FitOptions and show the
% new target. A fit already on screen no longer describes these settings.
try
    obj.read_controls_(false);
    obj.refresh_ui_();
    obj.redraw_();
    if any(isfinite(obj.BandDraft_))
        obj.set_status_("Fit band: enter the other end too, or clear this one for the default band.", false);
    else
        obj.set_status_("Settings changed. Press Fit to measure against them.", false);
    end
catch ME
    obj.report_error_(ME);
    obj.refresh_ui_();
end
end

function on_run_(obj, measureOnly)
try
    obj.run_(measureOnly);
catch ME
    obj.report_error_(ME);
end
end

function on_action_(obj, fcn)
try
    fcn();
catch ME
    obj.report_error_(ME);
end
end

function copy_taps_(obj)
r = obj.Results;
if isempty(r) || isempty(r.filter)
    error('stimgen:calibration:FilterShaper:noFilter', ...
        'There is no fitted filter to copy. Press Fit first.');
end
clipboard('copy', mat2str(double(r.filter.Coefficients), 17));
obj.set_status_(sprintf('%d filter taps copied to the clipboard (Fs = %.10g Hz).', ...
    numel(r.filter.Coefficients), r.design.sampleRate), false);
end
