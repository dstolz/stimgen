classdef StimTypeTest < matlab.unittest.TestCase
    % Serialization round trips, variant combination tables and variant
    % selection state for the concrete stimgen.StimType subclasses. No GUI,
    % no audio device, no hardware.
    %
    % Run from the repository root:
    %   addpath(pwd); results = runtests('tests');
    % See tests/README.md.

    methods (TestClassSetup)
        function addPackageRoot(testCase)
            root = fileparts(fileparts(mfilename('fullpath')));
            testCase.applyFixture(matlab.unittest.fixtures.PathFixture(root));
        end
    end

    % ------------------------------------------------------------------ %
    methods (Test)

        function listOffersOnlyConcreteStimTypes(testCase)
            names = stimgen.StimType.list();
            testCase.verifyNotEmpty(names);
            testCase.verifyTrue(any(strcmp(names, 'Tone')));
            base = ?stimgen.StimType;
            for k = 1:numel(names)
                mc = meta.class.fromName(['stimgen.' names{k}]);
                testCase.verifyFalse(isempty(mc), names{k});
                testCase.verifyFalse(mc.Abstract, names{k});
                testCase.verifyTrue(mc < base, names{k});
            end
            % CapturedSignal is a StimType kept out of the list by being
            % declared Hidden; the helper classes are not StimTypes at all.
            % Patch shows that a class folder is reached like a loose file.
            testCase.verifyFalse(any(strcmp(names, 'CapturedSignal')));
            testCase.verifyTrue(any(strcmp(names, 'Patch')));
            testCase.verifyFalse(any(strcmp(names, 'StimPlay')));
            testCase.verifyFalse(any(strcmp(names, 'HardwareHost')));
        end

        function everyStimTypeRoundTripsThroughStruct(testCase)
            % toStruct -> fromStruct -> toStruct reproduces the struct, for
            % every class StimType.list() offers, at its defaults.
            % Calibration off so the restore never looks for a calibration
            % table that a default stimulus does not have. Generated once
            % first, because the restored object has been (fromStruct
            % generates it once, after the last property), so both sides are
            % compared after a generation.
            names = stimgen.StimType.list();
            for k = 1:numel(names)
                cls = ['stimgen.' names{k}];
                obj = feval(cls, 'ApplyCalibration', false);
                obj.update_signal();
                testCase.verifyNotEmpty(obj.Signal, sprintf('%s generated no signal', cls));
                verify_round_trip_(testCase, obj, cls);
            end
        end

        function vectorizedToneRoundTripsWithVariantPolicy(testCase)
            t = stimgen.Tone('Fs', 48000, 'ApplyCalibration', false, ...
                'Duration', 0.05, 'Frequency', [1000 2000 4000], ...
                'SoundLevel', [40 50 60], 'OnsetPhase', 90, ...
                'VariantCombinationMode', "PairwiseStrict", ...
                'VariantSelectionMode', "ShuffleLeastUsed", ...
                'DisplayName', "round trip");
            S = verify_round_trip_(testCase, t, 'stimgen.Tone');
            testCase.verifyEqual(S.Frequency, [1000 2000 4000]);
            testCase.verifyEqual(S.VariantCombinationMode, "PairwiseStrict");

            t2 = stimgen.StimType.fromStruct(S);
            testCase.verifyEqual(t2.get_variant_info().NumCombinations, 3);
        end

        function soundFileRoundTripsWithAFile(testCase)
            % A short wav written to a temporary folder, so the catalog has
            % an entry and the regenerated waveform can be compared sample
            % for sample.
            tmp = testCase.applyFixture(matlab.unittest.fixtures.TemporaryFolderFixture);
            ffn = fullfile(tmp.Folder, 'tone_1k.wav');
            fsFile = 48000;
            tt = (0:round(0.1 * fsFile) - 1)' / fsFile;
            audiowrite(ffn, 0.5 * sin(2*pi*1000*tt), fsFile);

            s = stimgen.SoundFile('Fs', 48000, 'ApplyCalibration', false);
            s.add_files(string(ffn));
            testCase.verifyEqual(s.NFiles, 1);
            s.update_signal();
            testCase.verifyEqual(s.Duration, 0.1, 'AbsTol', 1 / 48000);

            S  = verify_round_trip_(testCase, s, 'stimgen.SoundFile');
            s2 = stimgen.StimType.fromStruct(S);
            s2.update_signal();
            testCase.verifyEqual(s2.Signal, s.Signal, 'AbsTol', 1e-12);
        end

        function cartesianCombinationTable(testCase)
            % The first vectorized property (in UserProperties order) varies
            % fastest: ndgrid order.
            t = stimgen.Tone('Fs', 48000, 'ApplyCalibration', false, 'Duration', 0.01, ...
                'Frequency', [1000 2000 4000], 'SoundLevel', [50 60]);
            info = t.get_variant_info();
            testCase.verifyEqual(info.NumCombinations, 6);
            testCase.verifyEqual(sort(info.PropertyNames), sort(["Frequency" "SoundLevel"]));

            [freq, level] = combination_table_(t);
            testCase.verifyEqual(freq,  [1000 2000 4000 1000 2000 4000]);
            testCase.verifyEqual(level, [  50   50   50   60   60   60]);
        end

        function pairwiseStrictCombinationTable(testCase)
            t = stimgen.Tone('Fs', 48000, 'ApplyCalibration', false, 'Duration', 0.01, ...
                'Frequency', [1000 2000 4000], 'SoundLevel', [50 60 70], ...
                'VariantCombinationMode', "PairwiseStrict");
            testCase.verifyEqual(t.get_variant_info().NumCombinations, 3);
            [freq, level] = combination_table_(t);
            testCase.verifyEqual(freq,  [1000 2000 4000]);
            testCase.verifyEqual(level, [  50   60   70]);
        end

        function pairwiseStrictRejectsUnequalLengths(testCase)
            t = stimgen.Tone('Fs', 48000, 'ApplyCalibration', false, 'Duration', 0.01, ...
                'Frequency', [1000 2000 4000], 'SoundLevel', [50 60], ...
                'VariantCombinationMode', "PairwiseStrict");
            testCase.verifyError(@() t.get_variant_info(), ...
                'stimgen:StimType:PairwiseLengthMismatch');
        end

        function pairwiseScalarExpandCombinationTable(testCase)
            % A scalar property is not a variant axis at all, so it is simply
            % absent from the table; unequal vectors are still rejected.
            t = stimgen.Tone('Fs', 48000, 'ApplyCalibration', false, 'Duration', 0.01, ...
                'Frequency', [1000 2000 4000], 'SoundLevel', 60, ...
                'VariantCombinationMode', "PairwiseScalarExpand");
            info = t.get_variant_info();
            testCase.verifyEqual(info.NumCombinations, 3);
            testCase.verifyEqual(info.PropertyNames, "Frequency");

            t2 = stimgen.Tone('Fs', 48000, 'ApplyCalibration', false, 'Duration', 0.01, ...
                'Frequency', [1000 2000 4000], 'SoundLevel', [50 60], ...
                'VariantCombinationMode', "PairwiseScalarExpand");
            testCase.verifyError(@() t2.get_variant_info(), ...
                'stimgen:StimType:PairwiseLengthMismatch');
        end

        function activeVariantValuesDoesNotAdvance(testCase)
            t = stimgen.Tone('Fs', 48000, 'ApplyCalibration', false, 'Duration', 0.01, ...
                'Frequency', [1000 2000 4000]);   % Serial selection (default)
            t.update_signal();                   % generates combination 1

            v1 = t.active_variant_values();
            v2 = t.active_variant_values();
            testCase.verifyEqual(v1.Frequency, 1000);
            testCase.verifyEqual(v2.Frequency, 1000);
            testCase.verifyEqual(t.get_variant_info().ActiveIndex, 1);

            % selected_value outside a cycle is the call that DOES advance --
            % the contrast the read-only accessor exists for.
            testCase.verifyEqual(double(t.selected_value("Frequency")), 2000);
            v3 = t.active_variant_values();
            testCase.verifyEqual(v3.Frequency, 2000);
            v4 = t.active_variant_values();
            testCase.verifyEqual(v4.Frequency, 2000);
        end

        function pinnedCopyLeavesTheSourceAlone(testCase)
            % How StimPlayer's Play All, CombinationViewer and capture
            % generate: copy once, reselection off, then set_variant_index on
            % the copy. The source keeps its combination, its Signal and the
            % order its next update_signal selects in.
            t = stimgen.Tone('Fs', 48000, 'ApplyCalibration', false, 'Duration', 0.01, ...
                'Frequency', [1000 2000 4000]);
            t.update_signal();                    % combination 1
            sig = t.Signal;

            c = copy(t);
            c.VariantReselectOnUpdate = false;
            for k = 1:3
                c.set_variant_index(k);
                testCase.verifyEqual(c.active_variant_values().Frequency, ...
                    1000 * 2^(k - 1));
            end

            testCase.verifyTrue(t.VariantReselectOnUpdate);
            testCase.verifyEqual(t.get_variant_info().ActiveIndex, 1);
            testCase.verifyEqual(t.active_variant_values().Frequency, 1000);
            testCase.verifyEqual(t.Signal, sig);
            t.update_signal();                    % Serial: the next is 2, as before
            testCase.verifyEqual(t.active_variant_values().Frequency, 2000);
        end

        function activeVariantValuesIsEmptyWithoutVariants(testCase)
            t = stimgen.Tone('Fs', 48000, 'ApplyCalibration', false, 'Duration', 0.01);
            t.update_signal();
            testCase.verifyEmpty(fieldnames(t.active_variant_values()));
        end

        function generationRecordDescribesTheSignalOnHand(testCase)
            % The record names the active combination and measures the
            % samples in Signal, and reading it selects nothing.
            t = stimgen.Tone('Fs', 48000, 'ApplyCalibration', false, 'Duration', 0.01, ...
                'Frequency', [1000 2000 4000]);   % Serial selection (default)
            t.update_signal();                    % combination 1
            t.update_signal();                    % combination 2

            r = t.generation_record();
            testCase.verifyEqual(r.RecordVersion, 1);
            testCase.verifyEqual(r.Class, "stimgen.Tone");
            testCase.verifyEqual(r.Fs, 48000);
            testCase.verifyEqual(r.N, numel(t.Signal));
            testCase.verifyEqual(r.VariantIndex, 2);
            testCase.verifyEqual(r.NumCombinations, 3);
            testCase.verifyEqual(r.VariantProperties, "Frequency");
            testCase.verifyEqual(r.VariantValues.Frequency, 2000);
            testCase.verifyEqual(r.CalibrationType, "tone");
            testCase.verifyFalse(r.ApplyCalibration);
            testCase.verifyEqual(r.SignalRms, sqrt(mean(t.Signal .^ 2)), 'RelTol', 1e-12);
            testCase.verifyEqual(r.SignalPeak, max(abs(t.Signal)), 'RelTol', 1e-12);

            % Reading it again changes nothing, and the next generation is
            % the one Serial order would have made anyway.
            testCase.verifyEqual(t.generation_record().VariantIndex, 2);
            t.update_signal();
            testCase.verifyEqual(t.generation_record().VariantIndex, 3);
        end

        function holdUpdatesSuspendsRegeneration(testCase)
            t = stimgen.Tone('Fs', 48000, 'ApplyCalibration', false, 'Duration', 0.01);
            t.update_signal();
            n = numel(t.Signal);
            testCase.assertEqual(n, 480);

            testCase.verifyFalse(t.hold_updates(true));   % returns the state it found
            t.Duration = 0.02;
            testCase.verifyEqual(numel(t.Signal), n, 'a held assignment regenerated');

            % Releasing does not regenerate; the caller does.
            testCase.verifyTrue(t.hold_updates(false));
            testCase.verifyEqual(numel(t.Signal), n);
            t.update_signal();
            testCase.verifyEqual(numel(t.Signal), 960);

            % Live again: an assignment regenerates as before.
            t.Duration = 0.03;
            testCase.verifyEqual(numel(t.Signal), 1440);
        end

        function restoreGeneratesOnce(testCase)
            % fromStruct holds regeneration while it assigns and generates
            % once at the end, so a restored stimulus with a variant axis
            % sits on the first combination its selection mode picks -- not
            % wherever one generation per restored property left it.
            t = stimgen.Tone('Fs', 48000, 'ApplyCalibration', false, 'Duration', 0.01, ...
                'Frequency', [1000 2000 4000], 'SoundLevel', 55, 'OnsetPhase', 90);
            t2 = stimgen.StimType.fromStruct(t.toStruct());

            testCase.verifyEqual(numel(t2.Signal), 480);
            testCase.verifyEqual(t2.get_variant_info().ActiveIndex, 1);
            testCase.verifyEqual(t2.active_variant_values().Frequency, 1000);

            % That generation was the first Serial selection: the next is 2.
            t2.update_signal();
            testCase.verifyEqual(t2.active_variant_values().Frequency, 2000);

            % The hold was released: an edit regenerates.
            t2.Duration = 0.02;
            testCase.verifyEqual(numel(t2.Signal), 960);
        end

        function restoreSurvivesAFailingGeneration(testCase)
            % One stimulus that cannot be generated must not cost a bank the
            % rest: it is returned, ungenerated, with one critical log line.
            % A TORC whose band reaches Nyquist at the saved rate cannot be.
            previous = stimgen.util.logSink();
            testCase.addTeardown(@() stimgen.util.logSink(previous));
            records = containers.Map('KeyType', 'double', 'ValueType', 'any');
            stimgen.util.logSink(stimgen.FcnLogSink( ...
                @(level, red, msg, args) capture_(records, level, msg), ...
                @(level) level <= 0));

            src = stimgen.TORC('Fs', 48000, 'ApplyCalibration', false);
            S = src.toStruct();
            S.Fs = 8000;   % 125 Hz * 2^5 = 4000 Hz = Fs/2

            o = stimgen.StimType.fromStruct(S);
            testCase.verifyClass(o, 'stimgen.TORC');
            testCase.verifyEqual(o.Fs, 8000);
            testCase.verifyEmpty(o.Signal);
            testCase.verifyEqual(double(records.Count), 1);
            testCase.verifySubstring(char(records(1).msg), 'could not be generated');

            % The object is live: a rate it can be generated at generates it.
            o.Fs = 48000;
            testCase.verifyNotEmpty(o.Signal);
        end

        function assigningACalibrationDropsTheWaveform(testCase)
            % A waveform is valid only for the calibration it was scaled by.
            % Calibration is not an observable property (assigning one must
            % not select the next variant), so the assignment drops the
            % waveform instead, and whatever regenerates on an empty Signal
            % then does so against the new calibration. It used to leave the
            % old waveform to be played and measured as the new one's.
            t = stimgen.Tone('Fs', 48000, 'ApplyCalibration', false, 'Duration', 0.01);
            t.update_signal();
            testCase.assertNumElements(t.Signal, 480);

            t.Calibration = stimgen.StimCalibration();
            testCase.verifyEmpty(t.Signal);
            t.update_signal();
            testCase.verifyNumElements(t.Signal, 480);
        end

        function failedGenerationLeavesNoWaveform(testCase)
            % update_signal assigns Signal before it normalizes, calibrates
            % and gates, and a failure used to leave whatever it had got to
            % -- or the previous settings' waveform -- in place, to be
            % played by anything that regenerates only when Signal is empty.
            n = stimgen.Noise('Fs', 48000, 'ApplyCalibration', false, 'Duration', 0.1, ...
                'HighPass', 1000, 'LowPass', 8000);
            n.update_signal();
            testCase.assertNumElements(n.Signal, 4800);

            % Held, so the assignment does not itself generate (and fail, as
            % a warning, under the property listener).
            n.hold_updates(true);
            n.LowPass = 30000;                       % above Fs/2
            n.hold_updates(false);
            testCase.verifyError(@() n.update_signal(), 'stimgen:Noise:InvalidBand');
            testCase.verifyEmpty(n.Signal, 'the previous waveform outlived a failed generation');

            % Pinning a combination fails the same way.
            testCase.verifyError(@() n.set_variant_index(1), 'stimgen:Noise:InvalidBand');
            testCase.verifyEmpty(n.Signal);

            % The object is still live: a band that fits generates on assignment.
            n.LowPass = 8000;
            testCase.verifyNumElements(n.Signal, 4800);
        end

        function failedVariantSelectionReleasesTheLock(testCase)
            % Selecting the combination can fail as well as generating it.
            % The variant-cycle lock is taken before the selection, and a
            % failure there used to leave it on for good: every later
            % update_signal() then skipped selection and regenerated one
            % combination, and property edits stopped regenerating at all.
            t = stimgen.Tone('Fs', 48000, 'ApplyCalibration', false, 'Duration', 0.01, ...
                'Frequency', [1000 2000 4000]);
            t.update_signal();
            t.VariantSelectionMode = "CustomSelector";      % and no VariantSelectorClass
            testCase.verifyError(@() t.update_signal(), 'stimgen:StimType:MissingSelectorClass');
            testCase.verifyEmpty(t.Signal);

            t.VariantSelectionMode = "Serial";
            t.update_signal();
            first = t.active_variant_values().Frequency;
            t.update_signal();
            second = t.active_variant_values().Frequency;
            testCase.verifyNotEqual(first, second, 'selection did not resume after a failed one');

            t.Duration = 0.02;                              % an edit regenerates again
            testCase.verifyNumElements(t.Signal, 960);
        end

        function summarySkipsBulkDataAndReleasesItsLock(testCase)
            % A struct held in UserProperties (here a noise spectrum table)
            % has no one-line form. The parameter summary used to raise on
            % it, after taking the variant-cycle lock and before giving it
            % back, with the consequences above.
            n = stimgen.Noise('Fs', 48000, 'ApplyCalibration', false, 'Duration', 0.1, ...
                'SoundLevel', [50 60]);
            n.set_spectrum_table([200 1000 4000 16000], [0 -10 -10 -30]);
            n.update_signal();

            s = n.current_parameter_summary();
            testCase.verifyClass(s, 'string');
            testCase.verifyTrue(isscalar(s));

            n.update_signal();
            first = n.active_variant_values().SoundLevel;
            n.update_signal();
            second = n.active_variant_values().SoundLevel;
            testCase.verifyNotEqual(first, second, 'the summary left the variant-cycle lock on');
        end

        function clickTrainHoldsThePeriodsItsRateAndDurationDescribe(testCase)
            % The click period is a whole number of samples. The count used
            % to be whole periods of that ROUNDED period, so a train whose
            % period rounds up lost its last click -- at the class defaults
            % (97656.25 Hz, 10 Hz, 1 s) nine clicks, not ten.
            onsets = @(y) find(diff([0 abs(y)]) > 0);

            c = stimgen.ClickTrain('ApplyCalibration', false);
            c.update_signal();
            on = onsets(c.Signal);
            testCase.verifyNumElements(on, 10);
            testCase.verifyNumElements(c.Signal, c.N);
            % Every click the old count made is where it was: one rounded
            % period (9766 samples) apart, starting at sample 1.
            testCase.verifyEqual(on, 1 + 9766 .* (0:9));
            testCase.verifyEqual(c.RealizedRate, 97656.25 / 9766, 'RelTol', 1e-12);

            %         Fs        Rate  Duration  clicks
            cases = [ 48000     10    0.3       3       % 0.3/0.1 lands under 3 in floating point
                      97656.25  20    0.2       4       % period rounds up
                      97656.25  10    0.25      2       % a partial last period holds no click
                      97656.25  2200  1         2219    % period rounds DOWN: unchanged
                      97656.25  1000  1         997 ];  % 98-sample period, 996.49 Hz
            for k = 1:size(cases, 1)
                c = stimgen.ClickTrain('Fs', cases(k, 1), 'Rate', cases(k, 2), ...
                    'Duration', cases(k, 3), 'ApplyCalibration', false);
                c.update_signal();
                testCase.verifyNumElements(onsets(c.Signal), cases(k, 4), ...
                    sprintf('%g Hz for %g s at %g Hz', cases(k, 2), cases(k, 3), cases(k, 1)));
            end

            % Alternating clicks keep their order: +, -, +, ...
            c = stimgen.ClickTrain('Fs', 48000, 'Rate', 10, 'Duration', 0.3, ...
                'Polarity', 0, 'ApplyCalibration', false);
            c.update_signal();
            on = onsets(c.Signal);
            testCase.verifyEqual(sign(c.Signal(on)), [1 -1 1]);

            % The single click the calibration sweep plays is untouched:
            % one click, 10 ms in, in a 50 ms record.
            c = stimgen.ClickTrain('Fs', 48000, 'ClickDuration', 1e-4, 'Duration', 0.05, ...
                'Rate', 1, 'WindowFcn', "", 'OnsetDelay', 0.01, 'ApplyCalibration', false);
            c.update_signal();
            testCase.verifyEqual(find(c.Signal ~= 0), 481:485);
            testCase.verifyNumElements(c.Signal, 2400);
        end

        function frequencyAtOrAboveNyquistIsRefused(testCase)
            % A sinusoid at or above Fs/2 is its alias once sampled. The
            % classes that synthesize from a frequency used to generate it
            % under the requested frequency's name; Noise, TORC and DMR
            % always raised.
            args = {'Fs', 48000, 'ApplyCalibration', false, 'Duration', 0.05};
            id = 'stimgen:StimType:FrequencyAboveNyquist';

            t = stimgen.Tone(args{:}, 'Frequency', 30000);
            testCase.verifyError(@() t.update_signal(), id);
            testCase.verifyEmpty(t.Signal);
            t.Frequency = 20000;                    % fits: generates on assignment
            testCase.verifyNumElements(t.Signal, 2400);
            atNyquist = stimgen.Tone(args{:}, 'Frequency', 24000);
            testCase.verifyError(@() atNyquist.update_signal(), id);

            % FM: the peak instantaneous frequency, carrier plus deviation.
            f = stimgen.FMtone(args{:}, 'CarrierFrequency', 23000, ...
                'ModulationFrequency', 10, 'ModulationDepth', 2000);
            testCase.verifyError(@() f.update_signal(), id);
            f.ModulationDepth = 500;
            testCase.verifyNumElements(f.Signal, 2400);

            % The class default stops at 20 kHz, above Nyquist at 32 kHz.
            s = stimgen.SweptSine('Fs', 32000, 'ApplyCalibration', false, 'Duration', 0.05);
            testCase.verifyError(@() s.update_signal(), id);
            s.StopFrequency = 12000;
            testCase.verifyNumElements(s.Signal, 1600);

            c = stimgen.ContinuousTone('ApplyCalibration', false, 'Frequency', 30000);
            testCase.verifyError(@() c.update_signal(), id);
        end

        function hiddenPropertyIsNotAVariantAxis(testCase)
            % A vector left in a property the current mode does not use (and
            % the panel hides) changes nothing in the waveform, so it must
            % not multiply the combinations. Only the Background settings
            % followed that rule.
            args = {'Fs', 48000, 'ApplyCalibration', false, 'Duration', 0.05, ...
                'HighPass', 1000, 'LowPass', 8000};
            combos = @(x) x.get_variant_info().NumCombinations;

            n = stimgen.Noise(args{:}, 'Spectrum', "pink", 'SpectralSlope', [-3 -6]);
            testCase.verifyEqual(combos(n), 1, 'SpectralSlope is unused under "pink"');
            testCase.verifyFalse(any(n.active_user_properties() == "SpectralSlope"));
            n.Spectrum = "custom";
            testCase.verifyEqual(combos(n), 2);
            testCase.verifyTrue(any(n.active_user_properties() == "SpectralSlope"));

            m = stimgen.Noise(args{:}, 'IRNDelay', [0.002 0.004 0.008]);
            testCase.verifyEqual(combos(m), 1, 'the IRN delay is unused with no iteration');
            m.IRNIterations = 4;
            testCase.verifyEqual(combos(m), 3);

            % The value is still there, and still serialized.
            S = n.toStruct();
            n2 = stimgen.StimType.fromStruct(S);
            testCase.verifyEqual(n2.SpectralSlope, [-3 -6]);

            t = stimgen.TORC('Fs', 48000, 'ApplyCalibration', false, ...
                'ModulationFraction', [0.3 0.6 0.9]);
            testCase.verifyEqual(combos(t), 1, 'the linear depth is unused on the dB scale');
            t.EnvelopeScale = "Linear";
            testCase.verifyEqual(combos(t), 3);

            % A real axis beside an inactive one is still an axis.
            n.Spectrum = "pink";
            n.SoundLevel = [50 60];
            testCase.verifyEqual(combos(n), 2);
        end

        function removingASoundFileRenumbersTheSelection(testCase)
            % FileIndex names files by position. Removing an earlier file
            % shifts the rest down, and the selection has to shift with
            % them: it used to keep its numbers and so name other files.
            tmp = testCase.applyFixture(matlab.unittest.fixtures.TemporaryFolderFixture);
            fsFile = 48000;
            files = strings(1, 4);
            for k = 1:4
                files(k) = fullfile(tmp.Folder, sprintf('sound_%d.wav', k));
                tt = (0:round(0.01 * k * fsFile) - 1)' / fsFile;   % 10, 20, 30, 40 ms
                audiowrite(char(files(k)), 0.5 * sin(2*pi*1000*tt), fsFile);
            end
            s = stimgen.SoundFile('Fs', 48000, 'ApplyCalibration', false, 'ApplyWindow', false);
            s.add_files(files);
            s.FileIndex = [2 3];
            was = s.Labels(s.FileIndex);

            s.remove_files(1);
            testCase.verifyEqual(s.NFiles, 3);
            testCase.verifyEqual(s.FileIndex, [1 2]);
            testCase.verifyEqual(s.Labels(s.FileIndex), was, ...
                'the selection named other files after the removal');

            % A selected file that is removed drops out; the rest keep theirs.
            s.remove_files(was(1));
            testCase.verifyEqual(s.Labels(s.FileIndex), was(2));
            testCase.verifyEqual(s.Duration, 0.03, 'AbsTol', 1 / 48000);
        end

        function lowSeverityStimulusFixesHold(testCase)
            % A vector Rate has an interval per value.
            c = stimgen.ClickTrain('Fs', 48000, 'ApplyCalibration', false, 'Rate', [10 20]);
            testCase.verifyEqual(c.ClickInterval, [0.1 0.05], 'RelTol', 1e-12);

            % The attack-modulated envelope repeats at AMRate itself, not at
            % the rate a whole-sample period gives, and runs to the end.
            fs = 48000;
            a = stimgen.AttackModNoise('Fs', fs, 'ApplyCalibration', false, ...
                'ApplyWindow', false, 'Duration', 0.5, 'AMRate', 7, 'EnvelopeOnly', true);
            a.update_signal();
            e = a.Signal;
            testCase.verifyNumElements(e, round(0.5 * fs));
            k = round(fs / 7 * 3);                       % three periods on
            n = 1:2000;
            ph = @(i) mod((i - 1) / fs * 7, 1);
            testCase.verifyEqual(ph(n + k), ph(n), 'AbsTol', 1e-3);
            testCase.verifyEqual(e(n + k), e(n), 'AbsTol', 0.02 * max(e));
            testCase.verifyGreaterThan(max(e(end - 3000:end)), 0.5 * max(e));

            % The energy a cos2 gate removes from an rms-measured stimulus is
            % expected, not a level error.
            n1 = stimgen.Noise('Fs', fs, 'ApplyCalibration', false, 'Duration', 0.02, ...
                'WindowDuration', 0.01, 'HighPass', 1000, 'LowPass', 8000);
            req = stimgen.util.level_request(n1);
            testCase.verifyEqual(req.mode, "rms");
            testCase.verifyEqual(req.expected_offset_db, 10 * log10((960 - 480 + 0.375 * 480) / 960), ...
                'AbsTol', 0.02);
            n1.ApplyWindow = false;
            testCase.verifyEqual(stimgen.util.level_request(n1).expected_offset_db, 0);
        end

        function everyStimTypeGivesAGenerationRecord(testCase)
            % At its defaults no class has a variant axis, so the record is
            % one combination with no variant values, sized to the Signal.
            names = stimgen.StimType.list();
            for k = 1:numel(names)
                cls = ['stimgen.' names{k}];
                obj = feval(cls, 'ApplyCalibration', false);
                obj.update_signal();
                r = obj.generation_record();
                testCase.verifyEqual(r.Class, string(cls), cls);
                testCase.verifyEqual(r.N, numel(obj.Signal), cls);
                testCase.verifyEqual(r.VariantIndex, 1, cls);
                testCase.verifyEqual(r.NumCombinations, 1, cls);
                testCase.verifyEmpty(fieldnames(r.VariantValues), cls);
                testCase.verifyEqual(r.SignalPeak, max(abs(double(obj.Signal))), ...
                    'RelTol', 1e-12, cls);
            end
        end

    end
end


% ====================================================================== %

function S = verify_round_trip_(testCase, obj, cls)
% Serialize, restore, serialize again; every field must survive unchanged.
S  = obj.toStruct();
o2 = stimgen.StimType.fromStruct(S);
testCase.verifyClass(o2, cls);
S2 = o2.toStruct();

testCase.verifyEqual(sort(fieldnames(S2)), sort(fieldnames(S)), ...
    sprintf('%s: serialized field set changed', cls));
fn = fieldnames(S);
for k = 1:numel(fn)
    if isfield(S2, fn{k})
        % isequaln: an unset calibration timestamp is NaT, and NaN-valued
        % defaults must compare equal to themselves.
        testCase.verifyTrue(isequaln(S.(fn{k}), S2.(fn{k})), ...
            sprintf('%s: field "%s" did not survive toStruct/fromStruct', cls, fn{k}));
    end
end
end


function capture_(records, level, msg)
% Log sink callback: one record per message, keyed in arrival order.
% records is a containers.Map, a handle, so the caller sees the addition.
records(records.Count + 1) = struct('level', level, 'msg', {msg}); %#ok<NASGU>
end


function [freq, level] = combination_table_(t)
% Walk every combination by index and read it back without advancing.
n = t.get_variant_info().NumCombinations;
freq  = zeros(1, n);
level = zeros(1, n);
for i = 1:n
    t.set_variant_index(i);
    v = t.active_variant_values();
    freq(i)  = v.Frequency;
    level(i) = v.SoundLevel;
end
end
