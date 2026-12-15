function s = shaped_filter_report(r)
% s = stimgen.calibration.Engine.shaped_filter_report(r)
% Full text of a fit_shaped_filter result, one line per string.
%
% Kept beside describe, which prints it as part of the whole calibration,
% rather than in the window that shows it.
%
% Parameters:
%   r - struct returned by fit_shaped_filter (CalibrationData.shapedFilter)
%
% Returns:
%   s - (N,1) string
arguments
    r (1,1) struct
end
d = r.design;
f = r.fit;
row = @(name, value) string(sprintf('%-20s %s', name, string(value)));

s = strings(0, 1);
if isempty(r.filter)
    s(end+1,1) = sprintf('Shaped filter -- not fitted (%s measured only)', r.targetText);
    if f.stopReason == "stoppedEarly"
        s(end+1,1) = row("  Stopped", "before any filter was measured");
    end
else
    s(end+1,1) = sprintf('Shaped filter -- %s, %d taps', r.targetText, d.numCoefficients);
end
s(end+1,1) = row("  Fitted band", sprintf('%.10g to %.10g Hz at %.10g Hz', ...
    d.frequencyRange(1), d.frequencyRange(2), d.sampleRate));

if ~isempty(r.filter)
    if f.passed
        verdict = 'PASSED';
    else
        verdict = 'FAILED';
    end
    s(end+1,1) = row("  Match", sprintf( ...
        '%s -- worst error %.1f -> %.1f dB against a %.1f dB tolerance (rms %.2f dB)', ...
        verdict, f.unfiltered_max_error_db, f.max_error_db, d.toleranceDb, f.rms_error_db));
    s(end+1,1) = row("  Iterations", sprintf('%d run, iteration %d kept (%s)', ...
        f.iterations, f.iteration, f.stopReason));
    if isfield(r, 'search') && ~isempty(r.search)
        q = r.search;
        parts = strings(1, numel(q.tried));
        for i = 1:numel(q.tried)
            if q.passed(i)
                parts(i) = sprintf('%d pass', q.tried(i));
            else
                parts(i) = sprintf('%d fail (%.1f dB)', q.tried(i), q.max_error_db(i));
            end
        end
        if q.found && q.stopped
            head = string(sprintf('shortest of %d or less seen to pass: %d', ...
                q.maxCoefficients, d.numCoefficients));
        elseif q.found
            head = string(sprintf('fewest of %d or less that passes: %d', ...
                q.maxCoefficients, d.numCoefficients));
        else
            head = string(sprintf('no length up to %d passed; %d kept', ...
                q.maxCoefficients, d.numCoefficients));
        end
        if q.stopped
            head = head + " (search stopped early; shorter lengths untried)";
        end
        s(end+1,1) = row("  Tap search", sprintf('%s -- tried %s', head, strjoin(parts, ', ')));
    end
    s(end+1,1) = row("  Filter gain", sprintf('%.1f dB span, group delay %d samples', ...
        max(f.filter_db) - min(f.filter_db), round(r.grpDelay)));
    if isempty(f.limitsHit)
        s(end+1,1) = row("  Limits", "none reached");
    else
        s(end+1,1) = row("  Limits", sprintf('%s held the correction at %d of %d points', ...
            strjoin(string(f.limitsHit), ', '), nnz(f.limited), numel(f.limited)));
    end
else
    s(end+1,1) = row("  Unfiltered", sprintf('worst error %.1f dB against the target', ...
        f.unfiltered_max_error_db));
end

s(end+1,1) = row("  Protection", sprintf( ...
    'probe %.4g V, drive limit %.4g V, boost <= %.4g dB, cut <= %.4g dB', ...
    f.probeVoltage, f.maxDriveVoltage, d.maxBoostDb, d.maxCutDb));
if d.maxSplEnforced
    s(end+1,1) = row("  Level limit", sprintf('%.1f dB SPL; loudest recording %.1f dB SPL', ...
        d.maxSplDb, f.peakLevelDb));
elseif isfinite(d.maxSplDb)
    s(end+1,1) = row("  Level limit", sprintf( ...
        '%.1f dB SPL requested, NOT enforced (no measured microphone sensitivity)', d.maxSplDb));
end
s(end+1,1) = row("  Fitted", string(datetime(f.fittedOn, Format='dd-MMM-yyyy HH:mm')));
end
