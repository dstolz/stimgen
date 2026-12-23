function results = run_(obj, measureOnly)
% results = run_(obj, measureOnly)
% The one path to the engine, behind measure() and fit().
%
% Errors propagate to the caller; the window's buttons catch and show them.
% With a RunGuard the host runs the engine call under its own busy state.
% The host reports an error in its own window, so the error is captured here
% as well and rethrown, to leave this object in the same state either way.
if obj.IsRunning
    error('stimgen:calibration:FilterShaper:busy', ...
        'A measurement is already running.');
end
eng = obj.Engine;
if isempty(eng.Adapter)
    error('stimgen:calibration:FilterShaper:noAdapter', ...
        'No hardware adapter is attached, so nothing can be measured.');
end

obj.read_controls_();
opts = obj.FitOptions;
opts.IterationFcn = @(r) obj.on_iteration_(r);
if measureOnly
    opts.MaxIterations = 0;
    busyText = 'Measuring the speaker response...';
else
    busyText = 'Fitting the shaped filter...';
end
args   = namedargs2cell(opts);
target = obj.Target;

out = [];
err = [];
ran = false;

obj.IsRunning = true;
finish = onCleanup(@() finish_(obj));
obj.refresh_ui_();
obj.set_status_(busyText, false);

if isempty(obj.RunGuard)
    eng.run_cancellable(@job_);
else
    guard = obj.RunGuard;
    guard(@job_, busyText);
end

if ~isempty(err)
    % The run drew its iterations as it went. Put the window back on the
    % fit it still holds, so the aborted run's curves are not left beside
    % the previous fit's report.
    if isvalid(obj)
        try
            finish_(obj);
            obj.redraw_();
        catch redrawErr
            stimgen.util.vprintf(1, 1, redrawErr);
        end
    end
    rethrow(err);
end
if ~ran
    error('stimgen:calibration:FilterShaper:busy', ...
        'The calibration window is busy with another operation.');
end

results = out;
if isvalid(obj)
    obj.Results = out;
    finish_(obj);    % IsRunning off before the final redraw; the onCleanup repeats it harmlessly
    obj.redraw_();
    f = out.fit;
    if f.stopReason == "stoppedEarly" && isempty(out.filter)
        obj.set_status_("Stopped before any filter was measured. Nothing was stored.", false);
    elseif f.stopReason == "stoppedEarly"
        obj.set_status_(sprintf( ...
            ['Stopped early: iteration %d of %d kept and stored, worst error %.1f dB ' ...
             '(tolerance %.1f dB, was %.1f dB).'], f.iteration, f.iterations, ...
            f.max_error_db, out.design.toleranceDb, f.unfiltered_max_error_db), false);
    elseif measureOnly
        obj.set_status_(sprintf( ...
            'Speaker alone is within %.1f dB of the target. Press Fit to correct it.', ...
            f.unfiltered_max_error_db), false);
    elseif f.passed
        msg = sprintf('PASS: worst error %.1f dB (was %.1f dB), iteration %d of %d kept.', ...
            f.max_error_db, f.unfiltered_max_error_db, f.iteration, f.iterations);
        if isfield(out, 'search') && out.search.stopped
            msg = sprintf(['%s Tap search stopped early: %d taps is the shortest that ' ...
                'passed so far (tried %s); a shorter one may also pass.'], msg, ...
                out.design.numCoefficients, mat2str(out.search.tried));
        elseif isfield(out, 'search')
            msg = sprintf('%s Fewest taps that pass: %d (tried %s).', msg, ...
                out.design.numCoefficients, mat2str(out.search.tried));
        end
        obj.set_status_(msg, false);
    else
        msg = sprintf('FAIL (%s): worst error %.1f dB against %.1f dB (was %.1f dB).', ...
            f.stopReason, f.max_error_db, out.design.toleranceDb, f.unfiltered_max_error_db);
        if ~isempty(f.limitsHit)
            msg = sprintf('%s Held by: %s.', msg, strjoin(string(f.limitsHit), ', '));
        end
        obj.set_status_(msg, true);
    end
end

    function job_()
        ran = true;
        try
            out = eng.fit_shaped_filter(target, args{:});
        catch ME
            err = ME;
            rethrow(ME);
        end
    end
end


% ------------------------------------------------------------------------ %
function finish_(obj)
% Runs from an onCleanup, so it must not throw; the window may be gone.
if isvalid(obj)
    obj.IsRunning = false;
    try
        obj.refresh_ui_();
    catch
    end
end
end
