function redraw_(obj, view)
% redraw_(obj)
% redraw_(obj, view)
% Draw the three plots. No-op headless.
%
% view is the running record Engine.fit_shaped_filter hands its IterationFcn,
% or the fit half of a finished result -- the two share their field names.
% With none, the last result is drawn when it was fitted to the target now on
% screen; otherwise the target alone, over the band the next fit will use.
h = obj.handles;
if isempty(obj.Figure) || ~isvalid(obj.Figure) || ~isfield(h, 'AxResponse')
    return
end

tol = 2;
if isfield(obj.FitOptions, 'ToleranceDb'), tol = obj.FitOptions.ToleranceDb; end

if nargin < 2 || isempty(view)
    view = [];
    r = obj.Results;
    if ~isempty(r) && isequaln(r.target, obj.Target.to_struct())
        view = r.fit;
        tol  = r.design.toleranceDb;
    end
elseif isfield(view, 'tolerance_db')
    tol = view.tolerance_db;
end

ax = h.AxResponse;
cla(ax);
hold(ax, 'on');
if isempty(view)
    f = logspace(log10(preview_band_(obj, 1)), log10(preview_band_(obj, 2)), 300).';
    T = obj.Target.gain_db(f);
    plot(ax, f, T + tol, '--', 'Color', [0.6 0.6 0.6], 'DisplayName', 'tolerance');
    plot(ax, f, T - tol, '--', 'Color', [0.6 0.6 0.6], 'HandleVisibility', 'off');
    plot(ax, f, T, 'k', 'LineWidth', 1.6, 'DisplayName', 'target');
else
    f = view.frequency(:);
    T = view.target_db(:);
    band = nan(size(T));
    band(view.two_sided(:)) = tol;
    plot(ax, f, T + band, '--', 'Color', [0.6 0.6 0.6], 'DisplayName', 'tolerance');
    plot(ax, f, T - band, '--', 'Color', [0.6 0.6 0.6], 'HandleVisibility', 'off');
    plot(ax, f, T, 'k', 'LineWidth', 1.6, 'DisplayName', 'target');
    plot(ax, f, view.speaker_db(:), 'Color', [0.20 0.45 0.80], 'DisplayName', 'speaker alone');
    if any(isfinite(view.filter_db))
        g = view.filter_db(:);
        plot(ax, f, g - max(g), ':', 'Color', [0.20 0.60 0.25], 'LineWidth', 1.2, ...
            'DisplayName', 'filter gain');
    end
    if any(isfinite(view.achieved_db))
        a = view.achieved_db(:);
        plot(ax, f, a, 'Color', [0.85 0.25 0.15], 'LineWidth', 1.4, ...
            'DisplayName', 'speaker + filter');
        lim = logical(view.limited(:));
        if any(lim)
            plot(ax, f(lim), a(lim), 'o', 'Color', [0.85 0.25 0.15], ...
                'MarkerSize', 4, 'DisplayName', 'held by a limit');
        end
    end
end
hold(ax, 'off');
xlim(ax, [f(1) f(end)]);
ylim(ax, [max(min(T) - 12, -90), 12]);
legend(ax, 'Location', 'southwest');

% ---- Error against frequency ----
ax = h.AxError;
cla(ax);
if ~isempty(view) && any(isfinite(view.error_db))
    hold(ax, 'on');
    plot(ax, f, view.error_db(:), 'Color', [0.85 0.25 0.15]);
    plot(ax, f([1 end]), [tol tol],   '--', 'Color', [0.6 0.6 0.6]);
    plot(ax, f([1 end]), [-tol -tol], '--', 'Color', [0.6 0.6 0.6]);
    hold(ax, 'off');
    xlim(ax, [f(1) f(end)]);
    two = logical(view.two_sided(:));
    span = max([3 * tol; abs(view.error_db(two))], [], 'omitnan');
    ylim(ax, [-span span] * 1.1);
end

% ---- Worst error per iteration ----
ax = h.AxConverge;
cla(ax);
if ~isempty(view) && ~isempty(view.history_max_error_db)
    e = view.history_max_error_db(:);
    hold(ax, 'on');
    plot(ax, 1:numel(e), e, '-o', 'Color', [0.85 0.25 0.15], 'MarkerSize', 4);
    plot(ax, [0.5, numel(e) + 0.5], [tol tol], '--', 'Color', [0.6 0.6 0.6]);
    hold(ax, 'off');
    xlim(ax, [0.5, numel(e) + 0.5]);
    ylim(ax, [0, max([e; tol]) * 1.15 + eps]);
end
drawnow limitrate
end


% ------------------------------------------------------------------------ %
function v = preview_band_(obj, k)
% The band the target is previewed over before anything is measured: the fit
% band when it is stated, otherwise 100 Hz to the lower of 20 kHz and what
% the attached hardware can reproduce.
o = obj.FitOptions;
if isfield(o, 'FrequencyRange') && numel(o.FrequencyRange) == 2 ...
        && o.FrequencyRange(2) > o.FrequencyRange(1) && o.FrequencyRange(1) > 0
    b = double(o.FrequencyRange);
else
    b = [100 20000];
    fs = obj.Engine.Fs;
    if fs > 0
        b(2) = 0.9 * fs / 2;
    end
end
v = b(k);
end
