classdef ShapedFilterTest < matlab.unittest.TestCase
    % stimgen.calibration.TargetShape, Engine.fit_shaped_filter and the
    % headless half of stimgen.calibration.FilterShaper, on the simulated rig.
    %
    % The simulated speaker is far from flat (a +5.5 dB resonance near
    % 3.2 kHz, a -5 dB suckout at 9 kHz, ripple, and a booth behind it), so a
    % fit has real work to do and a limit has something to refuse.

    properties (Constant)
        % Short chirps and a coarse grid: seconds per fit, not tens of them.
        Fast = {'FrequencyRange', [500 16000], 'Duration', 0.5, ...
                'TailDuration', 0.2, 'RepeatCount', 1, 'NumPoints', 60}
    end

    methods (TestClassSetup)
        function addPaths(testCase)
            root = fileparts(fileparts(mfilename('fullpath')));
            testCase.applyFixture(matlab.unittest.fixtures.PathFixture(root));
            testCase.applyFixture(matlab.unittest.fixtures.PathFixture( ...
                fullfile(root, 'documentation', 'tools')));
        end
    end

    methods (Test)
        % ---------------------------------------------------------- shape
        function cornerIsMinusThreeDb(testCase)
            T = 'stimgen.calibration.TargetShape';
            lp = stimgen.calibration.TargetShape.lowpass(4000, 24);
            hp = stimgen.calibration.TargetShape.highpass(4000, 24);
            bp = stimgen.calibration.TargetShape.bandpass([1000 8000], 24);
            testCase.verifyClass(lp, T);
            testCase.verifyEqual(lp.gain_db(4000), -10*log10(2), 'AbsTol', 1e-9);
            testCase.verifyEqual(hp.gain_db(4000), -10*log10(2), 'AbsTol', 1e-9);
            testCase.verifyEqual(bp.gain_db([1000 8000]), -10*log10(2) * [1 1], 'AbsTol', 1e-3);
            testCase.verifyEqual(bp.gain_db(sqrt(8e6)), 0, 'AbsTol', 0.01);
            testCase.verifyEqual(lp.gain_db(100), 0, 'AbsTol', 1e-6);
            testCase.verifyEqual(hp.gain_db(48000), 0, 'AbsTol', 1e-6);
        end

        function skirtFollowsTheSlopeDownToTheFloor(testCase)
            lp = stimgen.calibration.TargetShape.lowpass(1000, 24);
            g = lp.gain_db([2000 4000]);
            testCase.verifyEqual(g(1) - g(2), 24, 'AbsTol', 0.1);
            lp = stimgen.calibration.TargetShape.lowpass(1000, 24, FloorDb=-50);
            testCase.verifyEqual(lp.gain_db(64000), -50);
            hp = stimgen.calibration.TargetShape.highpass(8000, 12);
            g = hp.gain_db([1000 2000]);
            testCase.verifyEqual(g(2) - g(1), 12, 'AbsTol', 0.2);
            testCase.verifyEqual(hp.gain_db(0), -60);
        end

        function shapeRoundTripsThroughAStruct(testCase)
            shapes = {stimgen.calibration.TargetShape.lowpass(3000, 18, FloorDb=-45), ...
                      stimgen.calibration.TargetShape.highpass(700, 36), ...
                      stimgen.calibration.TargetShape.bandpass([9000 1200], 12)};
            f = logspace(2, 4.3, 50);
            for k = 1:numel(shapes)
                back = stimgen.calibration.TargetShape.from_struct(shapes{k}.to_struct());
                testCase.verifyEqual(back.gain_db(f), shapes{k}.gain_db(f));
                testCase.verifyEqual(back.describe(), shapes{k}.describe());
            end
            % Corners are sorted; a degenerate band and an unknown type are refused.
            testCase.verifyEqual(shapes{3}.Corner, [1200 9000]);
            testCase.verifyError(@() stimgen.calibration.TargetShape.bandpass([500 500]), ...
                'stimgen:calibration:TargetShape:badCorners');
            s = shapes{1}.to_struct();
            s.Type = "notch";
            testCase.verifyError(@() stimgen.calibration.TargetShape.from_struct(s), ...
                'stimgen:calibration:TargetShape:badType');
        end

        % ------------------------------------------------------------ fit
        function lowpassConverges(testCase)
            testCase.verifyFit_(stimgen.calibration.TargetShape.lowpass(4000, 24));
        end

        function highpassConverges(testCase)
            testCase.verifyFit_(stimgen.calibration.TargetShape.highpass(2000, 12));
        end

        function bandpassConverges(testCase)
            testCase.verifyFit_(stimgen.calibration.TargetShape.bandpass([2000 8000], 12));
        end

        function feedbackConvergesOverSeveralIterations(testCase)
            % The rig's response tilts by 2 dB/octave after the speaker has
            % been measured: +/-5 dB across the five-octave band, unknown to
            % the first design. Only the measure-and-correct loop can remove
            % it, half of what is left per pass (StepFraction 0.5).
            [eng, rig] = testCase.engine_();
            rig.TiltDbPerOctave = 2;
            rig.TiltAfterPlays  = 1;
            target = stimgen.calibration.TargetShape.bandpass([2000 8000], 12);
            tol = 1.5;
            r = eng.fit_shaped_filter(target, testCase.Fast{:}, 'ToleranceDb', tol, ...
                'StepFraction', 0.5, 'MaxIterations', 8);
            f = r.fit;
            h = f.history_max_error_db;
            note = sprintf('history [%s] dB, stop "%s", limits [%s]', ...
                num2str(h, '%.2f '), f.stopReason, strjoin(f.limitsHit, ', '));

            % The first filter is off by about the tilt it could not know of.
            testCase.verifyGreaterThan(h(1), 3.5, note);
            testCase.verifyLessThan(h(1), 7, note);
            % It took several passes, each better than the last, to converge.
            testCase.verifyGreaterThanOrEqual(f.iterations, 3, note);
            testCase.verifyLessThan(f.iterations, 8, note);
            testCase.verifyTrue(all(diff(h) < 0), note);
            testCase.verifyGreaterThan(h(2), tol, note);
            testCase.verifyEqual(f.stopReason, "converged", note);
            testCase.verifyTrue(f.passed, note);
            % The last pass is the one kept, and the only one within tolerance.
            testCase.verifyEqual(f.iteration, f.iterations, note);
            testCase.verifyEqual(f.max_error_db, h(end), note);
            testCase.verifyLessThanOrEqual(h(end), tol, note);
            testCase.verifyTrue(all(h(1:end-1) > tol), note);
            % One acquisition for the speaker and one per iteration.
            testCase.verifyEqual(rig.PlayCount, 1 + f.iterations);
            testCase.verifyEmpty(f.limitsHit, note);
            testCase.verifyLessThanOrEqual(rig.PeakPlayed, eng.ExcitationVoltage * (1 + 1e-9));
        end

        function callbackSeesEachFilterAsItIsMade(testCase)
            % What a live display is drawn from: the speaker, then for every
            % iteration the filter as designed and the response as measured.
            [eng, rig] = testCase.engine_();
            rig.TiltDbPerOctave = 2;
            seen = containers.Map('KeyType', 'double', 'ValueType', 'any');
            r = eng.fit_shaped_filter( ...
                stimgen.calibration.TargetShape.bandpass([2000 8000], 12), ...
                testCase.Fast{:}, 'ToleranceDb', 1.5, 'StepFraction', 0.5, ...
                'MaxIterations', 4, 'IterationFcn', @(run) keep_(seen, run));
            k = r.fit.iterations;
            n = numel(r.fit.frequency);
            testCase.assertGreaterThanOrEqual(k, 2);
            testCase.assertEqual(double(seen.Count), 1 + 2 * k);

            first = seen(1);
            testCase.verifyEqual(first.phase, "speaker");
            testCase.verifyEmpty(first.coefficients);
            testCase.verifyTrue(all(isfinite(first.speaker_db)));
            testCase.verifyTrue(all(isnan(first.filter_db)));
            testCase.verifyEqual(first.max_iterations, 4);
            testCase.verifyEqual(first.sample_rate, rig.sample_rate());

            for it = 1:k
                d = seen(2 * it);
                m = seen(2 * it + 1);
                testCase.verifyEqual(d.phase, "designed");
                testCase.verifyEqual(d.iteration, it);
                testCase.verifyNumElements(d.coefficients, 513);
                % A linear-phase FIR: the taps are symmetric.
                testCase.verifyEqual(d.coefficients, fliplr(d.coefficients), 'AbsTol', 1e-9);
                testCase.verifyTrue(all(isfinite(d.filter_db)));
                % Asked for, allowed and realized, all re the filter's peak.
                testCase.verifyEqual(max(d.required_db), 0, 'AbsTol', 1e-9);
                testCase.verifyTrue(all(d.required_db <= d.ceiling_db + 1e-6));
                testCase.verifyLessThanOrEqual(max(d.filter_db), 0.5);
                testCase.verifyLessThan(max(abs(d.filter_db - d.required_db)), 6);
                % Designed, not yet measured.
                testCase.verifyTrue(all(isnan(d.achieved_db)));
                testCase.verifySize(d.history_achieved_db, [n, it - 1]);

                testCase.verifyEqual(m.phase, "measured");
                testCase.verifyEqual(m.iteration, it);
                testCase.verifyEqual(m.coefficients, d.coefficients);
                testCase.verifyTrue(all(isfinite(m.achieved_db)));
                testCase.verifySize(m.history_achieved_db, [n, it]);
                testCase.verifySize(m.history_filter_db, [n, it]);
                testCase.verifyEqual(m.history_achieved_db(:, it), m.achieved_db);
                testCase.verifyEqual(m.history_filter_db(:, it), d.filter_db);
                testCase.verifyEqual(m.max_error_db, r.fit.history_max_error_db(it));
            end

            % The stored record keeps every iteration, and its kept one.
            f = r.fit;
            testCase.verifySize(f.history_achieved_db, [n, k]);
            testCase.verifyEqual(f.history_filter_db(:, f.iteration), f.filter_db);
            testCase.verifyEqual(f.history_achieved_db(:, f.iteration), f.achieved_db);
            testCase.verifyTrue(all(isfinite(f.required_db)));
            testCase.verifyTrue(all(isfinite(f.ceiling_db)));
            kept = seen(2 * f.iteration);
            testCase.verifyEqual(double(r.filter.Coefficients(:)).', kept.coefficients);
        end

        function measureOnlyStoresNothing(testCase)
            [eng, rig] = testCase.engine_();
            r = eng.fit_shaped_filter(stimgen.calibration.TargetShape.lowpass(4000, 24), ...
                testCase.Fast{:}, 'MaxIterations', 0);
            testCase.verifyEmpty(r.filter);
            testCase.verifyEqual(r.fit.stopReason, "measureOnly");
            testCase.verifyTrue(all(isfinite(r.fit.speaker_db)));
            testCase.verifyTrue(all(isnan(r.fit.achieved_db)));
            testCase.verifyGreaterThan(r.fit.unfiltered_max_error_db, 3);
            testCase.verifyEqual(rig.PlayCount, 1);
            testCase.verifyFalse(eng.IsCalibrated);
        end

        function equalizerIsLeftAlone(testCase)
            [eng, rig] = testCase.engine_();
            rig.CalibratorOn = true;
            eng.calibrate_reference();
            rig.CalibratorOn = false;
            eng.calibrate_tones([1000 2000 4000 8000], 1);
            eng.design_filter("tone", ShowResponse=false, NumCoefficients=65);
            before = eng.CalibrationData;

            eng.fit_shaped_filter(stimgen.calibration.TargetShape.lowpass(4000, 24), ...
                testCase.Fast{:}, 'MaxIterations', 2);
            after = eng.CalibrationData;
            testCase.verifyEqual(after.filter.Coefficients, before.filter.Coefficients);
            testCase.verifyEqual(after.filterDesign, before.filterDesign);
            testCase.verifyEqual(after.tone, before.tone);
            testCase.verifyTrue(isfield(after, 'shapedFilter'));

            % describe() reports it beside the equalizer.
            txt = text_(eng.describe());
            testCase.verifySubstring(txt, 'Shaped filter');
            testCase.verifySubstring(txt, 'Equalization filter');
        end

        % --------------------------------------------------------- limits
        function nothingAboveTheDriveLimitIsPlayed(testCase)
            [eng, rig] = testCase.engine_();
            t = stimgen.calibration.TargetShape.lowpass(4000, 24);

            % A probe above the limit is refused before anything is played.
            testCase.verifyError(@() eng.fit_shaped_filter(t, testCase.Fast{:}, ...
                'ProbeVoltage', 2, 'MaxDriveVoltage', 1), ...
                'stimgen:calibration:Engine:driveLimit');
            testCase.verifyEqual(rig.PlayCount, 0);

            % So is one above the rig's own ceiling, whatever the limit asked for.
            eng.set_configuration(MaxOutputVoltage=0.5);
            testCase.verifyError(@() eng.fit_shaped_filter(t, testCase.Fast{:}, ...
                'ProbeVoltage', 1, 'MaxDriveVoltage', 5), ...
                'stimgen:calibration:Engine:driveLimit');
            testCase.verifyEqual(rig.PlayCount, 0);
            testCase.verifyFalse(eng.IsCalibrated);

            % A whole fit stays under it, and records what it ran at.
            r = eng.fit_shaped_filter(t, testCase.Fast{:}, 'ProbeVoltage', 0.25, ...
                'MaxIterations', 3);
            testCase.verifyGreaterThan(rig.PlayCount, 1);
            testCase.verifyLessThanOrEqual(rig.PeakPlayed, 0.25 * (1 + 1e-9));
            testCase.verifyEqual(r.fit.probeVoltage, 0.25);
            testCase.verifyEqual(r.fit.maxDriveVoltage, 0.25);
            testCase.verifyLessThanOrEqual(r.fit.driveScale, 1);
            % The filter itself only attenuates.
            testCase.verifyLessThanOrEqual(max(r.fit.filter_db), 0.5);
        end

        function boostLimitHoldsAndIsReported(testCase)
            % A flat-topped target over the speaker's 9 kHz suckout needs
            % about 5 dB of lift there; 1 dB is all it is allowed.
            eng = testCase.engine_();
            t = stimgen.calibration.TargetShape.lowpass(12000, 24);
            r = eng.fit_shaped_filter(t, testCase.Fast{:}, 'MaxBoostDb', 1, ...
                'ToleranceDb', 1, 'MaxIterations', 5);
            pass = r.fit.target_db >= -3;
            lift = r.fit.filter_db(pass) - mean(r.fit.filter_db(pass));
            testCase.verifyLessThanOrEqual(max(lift), 1 + 0.75, ...
                sprintf('filter lifts %.2f dB above its mean passband gain', max(lift)));
            testCase.verifyTrue(any(r.fit.limited));
            testCase.verifyTrue(ismember("MaxBoostDb", r.fit.limitsHit));
            testCase.verifyFalse(r.fit.passed);
            testCase.verifyTrue(ismember(r.fit.stopReason, ["limited", "maxIterations"]));
            testCase.verifyGreaterThan(r.fit.max_error_db, 1);
            % A failed fit is still stored, and says so.
            testCase.verifyFalse(eng.CalibrationData.shapedFilter.fit.passed);
            testCase.verifySubstring( ...
                text_(stimgen.calibration.Engine.shaped_filter_report(r)), 'FAILED');
        end

        function noBoostBandOnlyCuts(testCase)
            eng = testCase.engine_();
            t = stimgen.calibration.TargetShape.lowpass(12000, 24);
            r = eng.fit_shaped_filter(t, testCase.Fast{:}, 'NoBoostAboveHz', 6000, ...
                'MaxIterations', 3);
            pass = r.fit.target_db >= -3;
            zone = r.fit.frequency > 6000;
            lift = r.fit.filter_db(zone) - mean(r.fit.filter_db(pass));
            testCase.verifyLessThanOrEqual(max(lift), 0.75, ...
                sprintf('filter lifts %.2f dB inside the no-boost band', max(lift)));
            testCase.verifyTrue(ismember("NoBoost band", r.fit.limitsHit));
        end

        function levelLimitAbortsAndStoresNothing(testCase)
            [eng, rig] = testCase.engine_();
            t = stimgen.calibration.TargetShape.lowpass(4000, 24);

            % Without a measured sensitivity the limit cannot be applied, and
            % the record says it was not.
            r = eng.fit_shaped_filter(t, testCase.Fast{:}, 'MaxSplDb', 60, 'MaxIterations', 0);
            testCase.verifyFalse(r.design.maxSplEnforced);

            rig.CalibratorOn = true;
            eng.calibrate_reference();
            rig.CalibratorOn = false;
            rev = eng.DataRevision;
            testCase.verifyError(@() eng.fit_shaped_filter(t, testCase.Fast{:}, 'MaxSplDb', 60), ...
                'stimgen:calibration:Engine:splLimit');
            testCase.verifyEqual(eng.DataRevision, rev);
            testCase.verifyFalse(isstruct(eng.CalibrationData) ...
                && isfield(eng.CalibrationData, 'shapedFilter'));

            % Well above what a 1 V chirp produces (about 90 dB SPL) it runs.
            r = eng.fit_shaped_filter(t, testCase.Fast{:}, 'MaxSplDb', 120, 'MaxIterations', 1);
            testCase.verifyTrue(r.design.maxSplEnforced);
            testCase.verifyGreaterThan(r.fit.peakLevelDb, 70);
            testCase.verifyLessThan(r.fit.peakLevelDb, 120);
        end

        function clippedRecordingAborts(testCase)
            [eng, rig] = testCase.engine_();
            rig.ClipAt = 0.005;
            t = stimgen.calibration.TargetShape.lowpass(4000, 24);
            testCase.verifyError(@() eng.fit_shaped_filter(t, testCase.Fast{:}), ...
                'stimgen:calibration:Engine:clipping');
            testCase.verifyFalse(eng.IsCalibrated);
            % Opting out measures anyway.
            r = eng.fit_shaped_filter(t, testCase.Fast{:}, 'AbortOnClipping', false, ...
                'MaxIterations', 0);
            testCase.verifyFalse(r.design.abortOnClipping);
        end

        function cancelLeavesTheCalibrationUntouched(testCase)
            eng = testCase.engine_();
            t = stimgen.calibration.TargetShape.lowpass(4000, 24);
            first = eng.fit_shaped_filter(t, testCase.Fast{:}, 'MaxIterations', 1);
            rev = eng.DataRevision;
            testCase.verifyError(@() eng.fit_shaped_filter(t, testCase.Fast{:}, ...
                'IterationFcn', @(~) eng.cancel()), ...
                'stimgen:calibration:Engine:cancelled');
            testCase.verifyEqual(eng.DataRevision, rev);
            testCase.verifyEqual(eng.CalibrationData.shapedFilter.fit.fittedOn, first.fit.fittedOn);

            % A callback that throws costs nothing.
            r = eng.fit_shaped_filter(t, testCase.Fast{:}, 'MaxIterations', 1, ...
                'IterationFcn', @(~) error('test:boom', 'boom'));
            testCase.verifyNotEmpty(r.filter);
        end

        function stoppingEarlyKeepsTheBestSoFar(testCase)
            % A rig this fit needs four iterations on (see
            % feedbackConvergesOverSeveralIterations), stopped after two.
            [eng, rig] = testCase.engine_();
            rig.TiltDbPerOctave = 2;
            target = stimgen.calibration.TargetShape.bandpass([2000 8000], 12);
            opts = [testCase.Fast, {'ToleranceDb', 1.5, 'StepFraction', 0.5, 'MaxIterations', 8}];

            r = eng.fit_shaped_filter(target, opts{:}, ...
                'IterationFcn', @(run) finish_at_(eng, run, "measured", 2));
            f = r.fit;
            testCase.verifyEqual(f.stopReason, "stoppedEarly");
            testCase.verifyEqual(f.iterations, 2);
            testCase.verifyEqual(rig.PlayCount, 3);          % speaker + two filters
            testCase.verifyFalse(f.passed);
            testCase.verifyGreaterThan(f.max_error_db, 1.5);
            % What was measured is kept and stored, like any other fit.
            testCase.verifyNotEmpty(r.filter);
            testCase.verifyEqual(f.max_error_db, min(f.history_max_error_db));
            testCase.verifyLessThan(f.max_error_db, f.unfiltered_max_error_db);
            got = eng.CalibrationData.shapedFilter;
            testCase.verifyEqual(got.fit.stopReason, "stoppedEarly");
            testCase.verifyEqual(got.filter.Coefficients, r.filter.Coefficients);
            testCase.verifySubstring( ...
                text_(stimgen.calibration.Engine.shaped_filter_report(r)), 'stoppedEarly');

            % Asked for when a filter is designed but not yet measured, that
            % measurement still completes and is the one kept.
            rig.PlayCount = 0;
            r = eng.fit_shaped_filter(target, opts{:}, ...
                'IterationFcn', @(run) finish_at_(eng, run, "designed", 1));
            testCase.verifyEqual(r.fit.stopReason, "stoppedEarly");
            testCase.verifyEqual(r.fit.iterations, 1);
            testCase.verifyEqual(rig.PlayCount, 2);
            testCase.verifyTrue(all(isfinite(r.fit.achieved_db)));

            % The request does not outlive its run: the next fit runs on. (The
            % count is reset so the rig tilts after this run's speaker
            % measurement, as it did for the two above.)
            rig.PlayCount = 0;
            eng.finish_early();
            r = eng.fit_shaped_filter(target, opts{:}, 'MaxIterations', 2);
            testCase.verifyEqual(r.fit.stopReason, "maxIterations");
            testCase.verifyEqual(r.fit.iterations, 2);
        end

        function stoppingBeforeAnyFilterStoresNothing(testCase)
            [eng, rig] = testCase.engine_();
            target = stimgen.calibration.TargetShape.lowpass(4000, 24);
            r = eng.fit_shaped_filter(target, testCase.Fast{:}, ...
                'IterationFcn', @(run) finish_at_(eng, run, "speaker", 0));
            testCase.verifyEqual(r.fit.stopReason, "stoppedEarly");
            testCase.verifyEmpty(r.filter);
            testCase.verifyEqual(r.fit.iterations, 0);
            testCase.verifyEqual(rig.PlayCount, 1);
            testCase.verifyTrue(all(isfinite(r.fit.speaker_db)));
            testCase.verifyFalse(eng.IsCalibrated);

            % Headless window: stop and abort are no-ops when nothing runs.
            fs = stimgen.calibration.FilterShaper(eng, Show=false);
            testCase.addTeardown(@() delete(fs));
            fs.stop();
            fs.abort();
            testCase.verifyFalse(fs.IsRunning);
        end

        function fewestTapsSearchKeepsTheShortestThatPasses(testCase)
            [eng, rig] = testCase.engine_();
            target = stimgen.calibration.TargetShape.lowpass(4000, 24);
            rev = eng.DataRevision;
            r = eng.fit_shaped_filter(target, testCase.Fast{:}, 'ToleranceDb', 3, ...
                'MaxCoefficients', 513);
            q = r.search;
            note = sprintf('tried [%s], passed [%s], errors [%s] dB', num2str(q.tried), ...
                num2str(double(q.passed)), num2str(q.max_error_db, '%.2f '));

            testCase.verifyEqual(q.candidates, [33 65 129 257 513]);
            testCase.verifyEqual(q.maxCoefficients, 513);
            % The longest is tried first, and it passes (it does without a search).
            testCase.verifyEqual(q.tried(1), 513, note);
            testCase.verifyTrue(q.passed(1), note);
            testCase.verifyTrue(q.found, note);
            testCase.verifyFalse(q.stopped);
            % Bisection: at most 1 + log2(lengths) whole fits, none repeated.
            testCase.verifyLessThanOrEqual(numel(q.tried), 4, note);
            testCase.verifyNumElements(unique(q.tried), numel(q.tried));
            testCase.verifyTrue(all(ismember(q.tried, q.candidates)));

            % What is kept passes, every shorter length tried failed, every
            % longer one passed.
            kept = r.design.numCoefficients;
            testCase.verifyTrue(r.fit.passed, note);
            testCase.verifyTrue(ismember(kept, q.tried), note);
            testCase.verifyNumElements(r.filter.Coefficients, kept);
            testCase.verifyFalse(any(q.passed(q.tried < kept)), note);
            testCase.verifyTrue(all(q.passed(q.tried >= kept)), note);
            testCase.verifyEqual(r.fit.max_error_db, q.max_error_db(q.tried == kept));

            % Stored once, the search with it; one speaker measurement per length
            % and never above the probe.
            testCase.verifyEqual(eng.DataRevision, rev + 1);
            got = eng.CalibrationData.shapedFilter;
            testCase.verifyEqual(got.search, q);
            testCase.verifyEqual(got.design.numCoefficients, kept);
            testCase.verifyGreaterThanOrEqual(rig.PlayCount, 2 * numel(q.tried));
            testCase.verifyLessThanOrEqual(rig.PeakPlayed, eng.ExcitationVoltage * (1 + 1e-9));
            testCase.verifySubstring( ...
                text_(stimgen.calibration.Engine.shaped_filter_report(r)), 'Tap search');
            fprintf('SHAPEDTAPS kept %d taps; %s\n', kept, note);
        end

        function tapSearchThatCannotPassKeepsTheLongest(testCase)
            % A 500 Hz wide band-pass is beyond 33 taps at 48 kHz.
            [eng, rig] = testCase.engine_();
            target = stimgen.calibration.TargetShape.bandpass([2000 2500], 48);
            r = eng.fit_shaped_filter(target, testCase.Fast{:}, 'ToleranceDb', 1, ...
                'MaxIterations', 2, 'MaxCoefficients', 34);
            % An even limit is never exceeded: 33, not 35.
            testCase.verifyEqual(r.search.candidates, 33);
            testCase.verifyEqual(r.search.tried, 33);
            testCase.verifyFalse(r.search.found);
            testCase.verifyFalse(r.fit.passed);
            testCase.verifyEqual(r.design.numCoefficients, 33);
            testCase.verifyNumElements(r.filter.Coefficients, 33);
            testCase.verifyEqual(rig.PlayCount, 3);
            testCase.verifyFalse(eng.CalibrationData.shapedFilter.search.found);
            testCase.verifySubstring( ...
                text_(stimgen.calibration.Engine.shaped_filter_report(r)), 'no length up to 34 passed');

            % Measure-only ignores the search; a limit below 3 taps is refused.
            r = eng.fit_shaped_filter(stimgen.calibration.TargetShape.lowpass(4000, 24), ...
                testCase.Fast{:}, 'MaxCoefficients', 513, 'MaxIterations', 0);
            testCase.verifyFalse(isfield(r, 'search'));
            testCase.verifyError(@() eng.fit_shaped_filter(target, testCase.Fast{:}, ...
                'MaxCoefficients', 2), 'stimgen:calibration:Engine:badFilterLength');
        end

        function tapSearchStopsEarlyWithWhatItHas(testCase)
            [eng, rig] = testCase.engine_();
            target = stimgen.calibration.TargetShape.lowpass(4000, 24);
            % Stop asked for during the first length's first measurement.
            r = eng.fit_shaped_filter(target, testCase.Fast{:}, 'ToleranceDb', 3, ...
                'MaxCoefficients', 513, ...
                'IterationFcn', @(run) finish_at_(eng, run, "measured", 1));
            testCase.verifyEqual(r.search.tried, 513);
            testCase.verifyTrue(r.search.stopped);
            testCase.verifyEqual(r.design.numCoefficients, 513);
            testCase.verifyNotEmpty(r.filter);
            testCase.verifyEqual(rig.PlayCount, 2);
            testCase.verifyEqual(eng.CalibrationData.shapedFilter.search.tried, 513);
            % It does not claim 513 is the fewest: nothing shorter was tried.
            txt = text_(stimgen.calibration.Engine.shaped_filter_report(r));
            testCase.verifySubstring(txt, 'seen to pass: 513');
            testCase.verifySubstring(txt, 'search stopped early');
            testCase.verifyFalse(contains(txt, 'fewest of'));

            % The callback is told where the search stands.
            seen = containers.Map('KeyType', 'double', 'ValueType', 'any');
            eng.fit_shaped_filter(target, testCase.Fast{:}, 'ToleranceDb', 3, ...
                'MaxCoefficients', 65, 'MinCoefficients', 65, 'Store', false, ...
                'IterationFcn', @(run) keep_(seen, run));
            first = seen(1);
            testCase.verifyEqual(first.search_step, 1);
            testCase.verifyEqual(first.search_candidates, 65);
            testCase.verifyEqual(first.num_coefficients, 65);

            % The stop request does not outlive the search, and Store=false
            % left the stored fit alone.
            testCase.verifyEqual(eng.CalibrationData.shapedFilter.design.numCoefficients, 513);
            r = eng.fit_shaped_filter(target, testCase.Fast{:}, 'Store', false);
            testCase.verifyEqual(r.fit.stopReason, "converged");
            testCase.verifyFalse(isfield(r, 'search'));
        end

        function badRequestsAreRefused(testCase)
            [eng, rig] = testCase.engine_();
            testCase.verifyError(@() eng.fit_shaped_filter( ...
                stimgen.calibration.TargetShape.lowpass(50, 24), testCase.Fast{:}), ...
                'stimgen:calibration:Engine:targetOutOfBand');
            testCase.verifyError(@() eng.fit_shaped_filter( ...
                stimgen.calibration.TargetShape.lowpass(4000, 24), 'FrequencyRange', [8000 500]), ...
                'stimgen:calibration:Engine:badFrequencyRange');
            testCase.verifyEqual(rig.PlayCount, 0);
            offline = stimgen.calibration.Engine();
            testCase.verifyError(@() offline.fit_shaped_filter( ...
                stimgen.calibration.TargetShape.lowpass(4000, 24)), ...
                'stimgen:calibration:Engine:noAdapter');
        end

        % ---------------------------------------------------- persistence
        function savedFilterLoadsAndApplies(testCase)
            tmp = testCase.applyFixture(matlab.unittest.fixtures.TemporaryFolderFixture);
            [eng, rig] = testCase.engine_();
            t = stimgen.calibration.TargetShape.bandpass([2000 8000], 12);
            r = eng.fit_shaped_filter(t, testCase.Fast{:}, 'MaxIterations', 2);

            ffn = eng.save(fullfile(tmp.Folder, 'shaped.esgc'));
            loaded = stimgen.calibration.Engine.load(ffn);
            got = loaded.CalibrationData.shapedFilter;
            testCase.verifyEqual(got.filter.Coefficients, r.filter.Coefficients);
            testCase.verifyEqual(got.fit.max_error_db, r.fit.max_error_db);
            testCase.verifyEqual(got.fit.limitsHit, r.fit.limitsHit);
            back = stimgen.calibration.TargetShape.from_struct(got.target);
            testCase.verifyEqual(back.describe(), t.describe());

            % The filter runs offline at its own rate, aligned and no louder.
            fs = rig.sample_rate();
            x = sin(2*pi*4000*(0:4799)/fs);
            y = loaded.apply_shaped_filter(x, fs);
            testCase.verifySize(y, size(x));
            testCase.verifyLessThanOrEqual(max(abs(y)), 1.1);
            testCase.verifyEqual(y, eng.apply_shaped_filter(x), 'AbsTol', 1e-12);
            % In the passband it passes; far down the skirt it does not.
            lo = loaded.apply_shaped_filter(sin(2*pi*500*(0:4799)/fs), fs);
            testCase.verifyLessThan(rms(lo(1000:3800)), 0.5 * rms(y(1000:3800)));

            testCase.verifyError(@() loaded.apply_shaped_filter(x, 44100), ...
                'stimgen:calibration:Engine:filterRateMismatch');
            testCase.verifyError(@() stimgen.calibration.Engine().apply_shaped_filter(x, fs), ...
                'stimgen:calibration:Engine:noShapedFilter');
        end

        % ------------------------------------------------ headless window
        function shaperRunsHeadless(testCase)
            tmp = testCase.applyFixture(matlab.unittest.fixtures.TemporaryFolderFixture);
            [eng, rig] = testCase.engine_();
            t = stimgen.calibration.TargetShape.highpass(2000, 12);
            fs = stimgen.calibration.FilterShaper(eng, t, Show=false);
            testCase.addTeardown(@() delete(fs));
            testCase.verifyEqual(fs.Target.describe(), t.describe());
            testCase.verifyEmpty(fs.Results);

            o = fs.FitOptions;
            o.FrequencyRange = [500 16000];
            o.Duration = 0.5;  o.TailDuration = 0.2;  o.RepeatCount = 1;
            o.NumPoints = 60;  o.MaxIterations = 2;
            fs.FitOptions = o;

            m = fs.measure();
            testCase.verifyEmpty(m.filter);
            testCase.verifyFalse(eng.IsCalibrated);

            r = fs.fit();
            testCase.verifyFalse(fs.IsRunning);
            testCase.verifyEqual(fs.Results.fit.max_error_db, r.fit.max_error_db);
            testCase.verifyEqual(eng.CalibrationData.shapedFilter.fit.fittedOn, r.fit.fittedOn);
            testCase.verifySubstring(text_(fs.describe()), 'highpass at 2000 Hz');

            ffn = fs.export_filter(fullfile(tmp.Folder, 'taps.mat'));
            s = load(ffn);
            testCase.verifyEqual(s.coefficients, double(r.filter.Coefficients(:)).');
            testCase.verifyEqual(s.sampleRate, rig.sample_rate());
            ffn = fs.save_calibration(fullfile(tmp.Folder, 'cal.esgc'));
            testCase.verifyTrue(isfile(ffn));

            % A second window on the same engine opens on the stored fit.
            again = stimgen.calibration.FilterShaper(eng, Show=false);
            testCase.addTeardown(@() delete(again));
            testCase.verifyEqual(again.Target.describe(), t.describe());
            testCase.verifyEqual(again.Results.fit.fittedOn, r.fit.fittedOn);
        end

        function shaperHonoursAHostRunGuard(testCase)
            eng = testCase.engine_();
            calls = containers.Map({'n'}, {0});
            fs = stimgen.calibration.FilterShaper(eng, Show=false, ...
                RunGuard=@(fcn, ~) count_and_run_(calls, fcn));
            testCase.addTeardown(@() delete(fs));
            o = fs.FitOptions;
            o.FrequencyRange = [500 16000];
            o.Duration = 0.5;  o.TailDuration = 0.2;  o.RepeatCount = 1;  o.NumPoints = 60;
            fs.FitOptions = o;
            m = fs.measure();
            testCase.verifyEqual(calls('n'), 1);
            testCase.verifyEqual(m.fit.stopReason, "measureOnly");

            % A host that swallows the engine's error, as CalibrationGui does,
            % still leaves the caller with it; one that declines to run says so.
            fs.RunGuard = @(fcn, ~) swallow_(fcn);
            fs.FitOptions.MaxDriveVoltage = 0.1;
            testCase.verifyError(@() fs.fit(), 'stimgen:calibration:Engine:driveLimit');
            testCase.verifyFalse(fs.IsRunning);
            fs.RunGuard = @(~, ~) [];
            testCase.verifyError(@() fs.measure(), 'stimgen:calibration:FilterShaper:busy');
            testCase.verifyFalse(fs.IsRunning);
        end

        function shaperOfflineRefusesToMeasure(testCase)
            fs = stimgen.calibration.FilterShaper(Show=false);
            testCase.addTeardown(@() delete(fs));
            testCase.verifyError(@() fs.fit(), 'stimgen:calibration:FilterShaper:noAdapter');
            testCase.verifyError(@() fs.export_filter('x.mat'), ...
                'stimgen:calibration:FilterShaper:noFilter');
            testCase.verifyError(@() stimgen.calibration.FilterShaper(Show=false, Colour="red"), ...
                'stimgen:calibration:FilterShaper:badArgs');
            fs.set_target(stimgen.calibration.TargetShape.bandpass([1000 4000]));
            testCase.verifyEqual(fs.Target.Type, "bandpass");
        end
    end

    methods (Access = private)
        function [eng, rig] = engine_(~)
            rig = ShapedFilterRig();
            eng = stimgen.calibration.Engine(rig);
        end

        function verifyFit_(testCase, target)
            % A fit must pass its tolerance, improve on the bare speaker, and
            % describe itself consistently.
            [eng, rig] = testCase.engine_();
            r = eng.fit_shaped_filter(target, testCase.Fast{:}, 'ToleranceDb', 3);
            f = r.fit;
            note = sprintf('%s: unfiltered %.2f dB, history [%s] dB, stop "%s", limits [%s]', ...
                target.describe(), f.unfiltered_max_error_db, ...
                num2str(f.history_max_error_db, '%.2f '), f.stopReason, ...
                strjoin(f.limitsHit, ', '));

            testCase.verifyTrue(f.passed, note);
            testCase.verifyEqual(f.stopReason, "converged", note);
            testCase.verifyLessThanOrEqual(f.max_error_db, 3, note);
            testCase.verifyLessThan(f.max_error_db, f.unfiltered_max_error_db, note);
            testCase.verifyEqual(f.max_error_db, min(f.history_max_error_db), note);
            testCase.verifyEqual(numel(f.history_max_error_db), f.iterations);

            % The stored record is the returned one, at the hardware's rate.
            got = eng.CalibrationData.shapedFilter;
            testCase.verifyEqual(got.fit.max_error_db, f.max_error_db);
            testCase.verifyEqual(r.design.sampleRate, rig.sample_rate());
            testCase.verifyEqual(r.design.numCoefficients, 513);
            testCase.verifyEqual(numel(r.filter.Coefficients), 513);
            testCase.verifyEqual(r.targetText, target.describe());

            % Its own account of the error is the rule the header states.
            two = f.two_sided;
            testCase.verifyLessThanOrEqual(max(abs(f.error_db(two))), f.max_error_db + 1e-9);
            testCase.verifyLessThanOrEqual(rig.PeakPlayed, eng.ExcitationVoltage * (1 + 1e-9));
        end
    end
end


% ------------------------------------------------------------------------ %
function swallow_(fcn)
try
    fcn();
catch
end
end

function count_and_run_(calls, fcn)
calls('n') = calls('n') + 1;
fcn();
end

function t = text_(lines)
% A column of report lines as one char vector.
t = char(strjoin(reshape(string(lines), 1, []), newline));
end

function keep_(seen, run)
seen(double(seen.Count) + 1) = run;
end

function finish_at_(eng, run, phase, iteration)
% Ask the fit to stop early once it reaches the given step.
if string(run.phase) == phase && run.iteration == iteration
    eng.finish_early();
end
end
