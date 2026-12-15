function redraw_(obj, view)
% redraw_(obj)
% redraw_(obj, view)
% Draw the plots. No-op headless.
%
% view is the running record Engine.fit_shaped_filter hands its IterationFcn,
% or a finished result reduced to the same fields (stored_view_). With none,
% the last result is drawn when it was fitted to the target now on screen;
% otherwise the target alone, over the band the next fit will use.
%
% Earlier iterations stay on screen, faded, under the current one, so the
% response can be watched closing on the target and the filter taking shape.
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
        view = stored_view_(r);
    end
end
if ~isempty(view)
    view = complete_(view);
    tol  = view.tolerance_db;
end

RED   = [0.85 0.25 0.15];
GREEN = [0.15 0.55 0.25];
BLUE  = [0.20 0.45 0.80];
GREY  = [0.6 0.6 0.6];

% ---- Response -----------------------------------------------------------
ax = h.AxResponse;
cla(ax);
hold(ax, 'on');
if isempty(view)
    f = logspace(log10(preview_band_(obj, 1)), log10(preview_band_(obj, 2)), 300).';
    T = obj.Target.gain_db(f);
    plot(ax, f, T + tol, '--', 'Color', GREY, 'DisplayName', 'tolerance');
    plot(ax, f, T - tol, '--', 'Color', GREY, 'HandleVisibility', 'off');
    plot(ax, f, T, 'k', 'LineWidth', 1.6, 'DisplayName', 'target');
    title(ax, sprintf('Response -- target: %s', obj.Target.describe()));
else
    f = view.frequency(:);
    T = view.target_db(:);
    band = nan(size(T));
    band(logical(view.two_sided(:))) = tol;
    plot(ax, f, T + band, '--', 'Color', GREY, 'DisplayName', 'tolerance');
    plot(ax, f, T - band, '--', 'Color', GREY, 'HandleVisibility', 'off');
    plot(ax, f, T, 'k', 'LineWidth', 1.6, 'DisplayName', 'target');
    plot(ax, f, view.speaker_db(:), 'Color', BLUE, 'DisplayName', 'speaker alone');

    ghosts_(ax, f, view.history_achieved_db, view.achieved_db, RED, 'earlier iterations');
    if any(isfinite(view.achieved_db))
        a = view.achieved_db(:);
        plot(ax, f, a, 'Color', RED, 'LineWidth', 1.6, 'DisplayName', 'speaker + filter');
        lim = logical(view.limited(:));
        if any(lim)
            plot(ax, f(lim), a(lim), 'o', 'Color', RED, 'MarkerSize', 4, ...
                'DisplayName', 'held by a limit');
        end
    end
    title(ax, response_title_(view));
end
hold(ax, 'off');
xlim(ax, [f(1) f(end)]);
ylim(ax, [max(min(T) - 12, -90), 12]);
legend(ax, 'Location', 'southwest');

% ---- Filter gain: asked for, allowed, realized ----------------------------
ax = h.AxFilter;
cla(ax);
if ~isempty(view) && any(isfinite(view.filter_db))
    hold(ax, 'on');
    g = view.filter_db(:);
    if any(isfinite(view.ceiling_db))
        plot(ax, f, view.ceiling_db(:), '--', 'Color', [0.90 0.55 0.10], ...
            'DisplayName', 'limit');
    end
    ghosts_(ax, f, view.history_filter_db, g, GREEN, 'earlier iterations');
    if any(isfinite(view.required_db))
        plot(ax, f, view.required_db(:), 'k:', 'LineWidth', 1.2, 'DisplayName', 'asked for');
    end
    plot(ax, f, g, 'Color', GREEN, 'LineWidth', 1.6, 'DisplayName', 'filter');
    hold(ax, 'off');
    xlim(ax, [f(1) f(end)]);
    lo = min(g(isfinite(g)));
    ylim(ax, [max(lo - 6, -120), 6]);
    legend(ax, 'Location', 'southwest');
    title(ax, sprintf('Filter gain -- %.1f dB span', max(g) - min(g)));
else
    title(ax, 'Filter gain');
end

% ---- Filter impulse response ----------------------------------------------
ax = h.AxTaps;
cla(ax);
if ~isempty(view) && ~isempty(view.coefficients)
    b = double(view.coefficients(:));
    k = (0:numel(b) - 1).' - (numel(b) - 1) / 2;     % centred on the main tap
    if isfinite(view.sample_rate) && view.sample_rate > 0
        t = k / view.sample_rate * 1e3;
        xlabel(ax, 'time (ms)');
    else
        t = k;
        xlabel(ax, 'tap');
    end
    plot(ax, t, b, 'Color', GREEN);
    xlim(ax, [t(1) t(end)]);
    span = max(abs(b));
    ylim(ax, [-span span] * 1.1 + [-eps eps]);
    title(ax, sprintf('Filter impulse response -- %d taps', numel(b)));
else
    title(ax, 'Filter impulse response');
end

% ---- Error against frequency ----------------------------------------------
ax = h.AxError;
cla(ax);
if ~isempty(view) && any(isfinite(view.error_db))
    hold(ax, 'on');
    plot(ax, f, view.error_db(:), 'Color', RED);
    plot(ax, f([1 end]), [tol tol],   '--', 'Color', GREY);
    plot(ax, f([1 end]), [-tol -tol], '--', 'Color', GREY);
    hold(ax, 'off');
    xlim(ax, [f(1) f(end)]);
    two = logical(view.two_sided(:));
    span = max([3 * tol; abs(view.error_db(two))], [], 'omitnan');
    ylim(ax, [-span span] * 1.1);
end

% ---- Worst error per iteration ----------------------------------------------
ax = h.AxConverge;
cla(ax);
if ~isempty(view) && ~isempty(view.history_max_error_db)
    e = view.history_max_error_db(:);
    hold(ax, 'on');
    plot(ax, 1:numel(e), e, '-o', 'Color', RED, 'MarkerSize', 4, 'MarkerFaceColor', RED);
    plot(ax, [0.5, numel(e) + 0.5], [tol tol], '--', 'Color', GREY);
    hold(ax, 'off');
    xlim(ax, [0.5, max(numel(e), view.max_iterations) + 0.5]);
    ylim(ax, [0, max([e; tol]) * 1.15 + eps]);
end
drawnow limitrate
end


% ------------------------------------------------------------------------ %
function ghosts_(ax, f, history, current, colour, name)
% Earlier iterations of a curve, oldest faintest. The newest column is left
% out when it is the curve about to be drawn in full on top of it.
if isempty(history)
    return
end
n = size(history, 2);
if any(isfinite(current)) && isequaln(history(:, n), current(:))
    n = n - 1;
end
for k = 1:n
    w = 0.25 + 0.45 * k / max(n, 1);            % weight of the colour over white
    c = w * colour + (1 - w) * [1 1 1];
    if k == n
        plot(ax, f, history(:, k), 'Color', c, 'DisplayName', name);
    else
        plot(ax, f, history(:, k), 'Color', c, 'HandleVisibility', 'off');
    end
end
end


% ------------------------------------------------------------------------ %
function txt = response_title_(view)
switch string(view.phase)
    case "speaker"
        txt = sprintf('Response -- speaker alone, worst error %.1f dB', ...
            view.unfiltered_max_error_db);
    case "designed"
        txt = sprintf('Response -- iteration %d of %d: measuring the new filter...', ...
            view.iteration, view.max_iterations);
    case "measured"
        txt = sprintf('Response -- iteration %d of %d, worst error %.1f dB', ...
            view.iteration, view.max_iterations, view.max_error_db);
    otherwise
        if any(isfinite(view.achieved_db))
            txt = sprintf('Response -- fitted, worst error %.1f dB (iteration %d of %d kept)', ...
                view.max_error_db, view.iteration, view.iterations);
        else
            txt = sprintf('Response -- speaker alone, worst error %.1f dB', ...
                view.unfiltered_max_error_db);
        end
end
end


% ------------------------------------------------------------------------ %
function view = stored_view_(r)
% A finished result in the layout of the running record.
view = r.fit;
view.phase          = "stored";
view.tolerance_db   = r.design.toleranceDb;
view.max_iterations = r.design.maxIterations;
view.sample_rate    = r.design.sampleRate;
if ~isempty(r.filter)
    view.coefficients = double(r.filter.Coefficients(:)).';
end
end


% ------------------------------------------------------------------------ %
function view = complete_(view)
% Fill what a record may lack, so the drawing code reads every field plainly.
n = numel(view.frequency);
defaults = struct('phase', "stored", 'tolerance_db', 2, 'max_iterations', 0, ...
    'sample_rate', NaN, 'coefficients', zeros(1, 0), ...
    'required_db', nan(n, 1), 'ceiling_db', nan(n, 1), ...
    'history_achieved_db', zeros(n, 0), 'history_filter_db', zeros(n, 0), ...
    'iterations', 0);
names = fieldnames(defaults);
for k = 1:numel(names)
    if ~isfield(view, names{k})
        view.(names{k}) = defaults.(names{k});
    end
end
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
