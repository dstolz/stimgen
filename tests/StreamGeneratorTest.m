classdef StreamGeneratorTest < matlab.unittest.TestCase
    % The block generators (stimgen.stream.ToneGenerator and NoiseGenerator,
    % opened by StimType.open_block_generator): the options and open errors of
    % design note 2.3, tone samples from the integer index, ramps, the voltage
    % limit and its counting, the plan and the record, the random-number
    % contract and regeneration from a record alone. No output, no device, no
    % timer: a generator is a pure source of blocks, so every check here is
    % deterministic (fixed seeds, no timing). The noise statistics and level
    % are in StreamNoiseTest.
    %
    % The limits used here (10 V, crest margin 6) are TEST VALUES chosen for
    % these tests; stimgen has no default for either and nothing here suggests
    % a laboratory value.
    %
    % Run from the repository root:
    %   addpath(pwd); results = runtests('tests');
    % See tests/README.md.

    properties (Constant)
        Fs = 48000
    end

    methods (TestClassSetup)
        function addPaths(testCase)
            root = fileparts(fileparts(mfilename('fullpath')));
            testCase.applyFixture(matlab.unittest.fixtures.PathFixture(root));
        end
    end

    % ------------------------------------------------------------------ %
    methods (Test)

        function toneOpensAndStreamsAtItsPlan(testCase)
            % 5 s of 1 kHz at 60 dB on a flat 1 V-at-70-dB table. A block of
            % 4800 samples is 100 whole cycles, so the rms is exact.
            cal = flat_calibration_();
            tone = make_tone_(cal, 'Frequency', 1000, 'SoundLevel', 60);
            gen = open_(tone, BlockLength = 4800, RampOn = 0, RampOff = 0);
            plan = gen.Plan;
            A = 10 ^ ((60 - 70) / 20);
            testCase.verifyEqual(plan.Class, "stimgen.Tone");
            testCase.verifyEqual(plan.Gain, A, 'RelTol', 1e-12);
            testCase.verifyEqual(plan.VrmsOut, A / sqrt(2), 'RelTol', 1e-12);
            testCase.verifyEqual(plan.Level, 60);
            testCase.verifyEqual(plan.LevelModelDifferenceDb, 0);
            testCase.verifyEqual(plan.PlanVersion, 1);

            gen.begin_segment("start");
            y = run_blocks_(gen, 50);
            testCase.verifyEqual(numel(y), 5 * testCase.Fs);
            testCase.verifyEqual(sqrt(mean(y .^ 2)), plan.VrmsOut, 'RelTol', 1e-9);
            testCase.verifyEqual(max(abs(y)), A, 'RelTol', 1e-9);
            testCase.verifyEqual(gen.ClippedSamples, 0);
        end

        function noiseOpensAndStreamsNearItsPlan(testCase)
            % The rms of 5 s of noise is within five standard deviations of
            % an rms estimate, 1/(2*sqrt(B_eff*T)) relative, of g*sigma_y.
            cal = flat_calibration_();
            noise = make_noise_(cal, 'HighPass', 1000, 'LowPass', 6000);
            gen = open_(noise, BlockLength = 2048, Seed = 11);
            gen.begin_segment("start");
            y = run_blocks_(gen, ceil(5 * testCase.Fs / 2048));
            T = numel(y) / testCase.Fs;
            tol = 5 / (2 * sqrt(gen.Plan.Validation.NoiseBandwidthHz * T));
            testCase.verifyEqual(sqrt(mean(y .^ 2)) / gen.Plan.VrmsOut, 1, 'AbsTol', tol);
            testCase.verifyEqual(gen.Plan.Class, "stimgen.Noise");
        end

        function unsupportedClassesRaiseNotStreamable(testCase)
            names = string(stimgen.StimType.list());
            testCase.verifyTrue(ismember("AMnoise", names));     % inherits Noise's override: must still refuse
            names = names(~ismember(names, ["Tone", "Noise"]));
            testCase.assertNotEmpty(names);
            for name = names(:).'
                s = feval("stimgen." + name);
                testCase.verifyError(@() open_(s), ...
                    'stimgen:stream:NotStreamable', char(name));
            end
        end

        function vectorizedParametersRaise(testCase)
            cal = flat_calibration_();
            tone = make_tone_(cal, 'SoundLevel', [50 60]);
            testCase.verifyError(@() open_(tone), ...
                'stimgen:stream:VariantsNotSupported');
            noise = make_noise_(cal, 'HighPass', [500 1000], 'LowPass', 4000);
            testCase.verifyError(@() open_(noise), ...
                'stimgen:stream:VariantsNotSupported');
        end

        function calibrationIsRequired(testCase)
            tone = stimgen.Tone('Fs', testCase.Fs);
            testCase.verifyError(@() open_(tone), ...
                'stimgen:stream:CalibrationRequired');
            cal = flat_calibration_();
            tone = make_tone_(cal);
            tone.ApplyCalibration = false;
            testCase.verifyError(@() open_(tone), ...
                'stimgen:stream:CalibrationRequired');
        end

        function limitsAreRequiredAndHaveNoDefault(testCase)
            cal = flat_calibration_();
            tone  = make_tone_(cal);
            noise = make_noise_(cal);
            testCase.verifyError(@() tone.open_block_generator(), 'stimgen:stream:LimitsNotSupplied');
            testCase.verifyError(@() noise.open_block_generator('PreflightSeconds', 0), ...
                'stimgen:stream:LimitsNotSupplied');
            testCase.verifyError(@() stimgen.stream.OutputLimits(), 'stimgen:stream:LimitsNotSupplied');
            testCase.verifyError(@() stimgen.stream.OutputLimits(OutputVoltage = 5), ...
                'stimgen:stream:LimitsNotSupplied');
            % Validated: positive voltage, crest ratio of at least 1.
            testCase.verifyError(@() stimgen.stream.OutputLimits(0, 6), ?MException);
            testCase.verifyError(@() stimgen.stream.OutputLimits(5, 0.5), ?MException);
            lim = stimgen.stream.OutputLimits(CrestMargin = 5, OutputVoltage = 4);
            testCase.verifyEqual([lim.OutputVoltage lim.CrestMargin], [4 5]);
            testCase.verifyEqual(lim.effective_voltage(NaN), 4);
            testCase.verifyEqual(lim.effective_voltage(1), 1);
            testCase.verifyEqual(lim.effective_voltage(9), 4);
            % A wrong type is not mistaken for "not supplied".
            testCase.verifyError(@() tone.open_block_generator('Limits', 5), 'stimgen:stream:BadOption');
        end

        function badOptionsAreRefused(testCase)
            cal = flat_calibration_();
            tone = make_tone_(cal);
            lim = {'Limits', stimgen.stream.OutputLimits(10, 6)};
            bad = {{'Seed', -1}, {'Seed', 2^32}, {'Seed', 1.5}, {'RampOn', -0.1}, {'RampOff', 'x'}, ...
                   {'PlannedSamples', 0}, {'PlannedSamples', 10.5}, {'OutputFullScale', -1}};
            for k = 1:numel(bad)
                testCase.verifyError(@() tone.open_block_generator(lim{:}, bad{k}{:}), ...
                    'stimgen:stream:BadOption', sprintf('%s', bad{k}{1}));
            end
            testCase.verifyError(@() tone.open_block_generator(lim{:}, 'BlockLength', 0), ?MException);
            testCase.verifyError(@() tone.open_block_generator(lim{:}, 'LevelModel', 'both'), ?MException);
            testCase.verifyError(@() tone.open_block_generator(lim{:}, 'NoSuchOption', 1), ?MException);
            testCase.verifyError(@() tone.open_block_generator(lim{:}, 'RampFcn', "no_such_window_fcn"), ...
                'stimgen:StimType:UnknownWindowFcn');
        end

        function toneAboveNyquistIsRefused(testCase)
            cal = flat_calibration_();
            tone = make_tone_(cal, 'Frequency', 20000, 'Fs', 30000);
            testCase.verifyError(@() open_(tone), ...
                'stimgen:stream:FrequencyAboveNyquist');
        end

        function toneBlocksEqualOneLongBlock(testCase)
            % A tone is a function of the integer sample index, so blocks of
            % any length concatenate to the same samples bit for bit, ramps
            % included (they depend on the position in the segment only).
            cal = flat_calibration_();
            n = 14400;
            for pol = [1 -1]
                tone = make_tone_(cal, 'Frequency', 1234.5, 'OnsetPhase', 30, 'Polarity', pol);
                ref = [];
                for B = [n, 480, 1000, 7777]
                    gen = open_(tone, BlockLength = B);
                    gen.begin_segment("start");
                    y = run_blocks_(gen, ceil(n / B));
                    y = y(1:n);
                    if isempty(ref)
                        ref = y;
                    else
                        % A = 0.316 V; rounding in n*f/Fs is ~1e-12 cycle, far inside 1e-12 V.
                        testCase.verifyEqual(y, ref, 'AbsTol', 1e-12);
                    end
                end
                if pol == 1, positive = ref; else, testCase.verifyEqual(ref, -positive, 'AbsTol', 1e-15); end
            end
        end

        function toneEqualsOneShotForAWholeCycleRecord(testCase)
            % 1 kHz at 48 kHz for 0.1 s is 100 whole cycles, so the one-shot
            % tone's peak normalization finds the sine's peak and its level
            % is the table voltage A. With the stimulus's own gate as the
            % ramps and PlannedSamples = its length the stream is the one-shot
            % waveform, sample for sample.
            cal = flat_calibration_();
            for pol = [1 -1]
                tone = make_tone_(cal, 'Frequency', 1000, 'Duration', 0.1, 'SoundLevel', 63, ...
                    'ApplyWindow', true, 'WindowDuration', 0.01, 'Polarity', pol);
                tone.update_signal();
                N = numel(tone.Signal);
                gen = open_(tone, BlockLength = 1000, PlannedSamples = N);
                gen.begin_segment("start");
                y = run_to_end_(gen);
                testCase.verifyEqual(numel(y), N);
                testCase.verifyEqual(y, tone.Signal, 'AbsTol', 1e-12);  % A = 0.45 V; rounding ~1e-16 V
                testCase.verifyEqual(y(1), 0);
                testCase.verifyEqual(y(end), 0, 'AbsTol', 1e-15);
            end
            % And the one-shot level the plan promises.
            testCase.verifyEqual(gen.Plan.Gain, max(abs(tone.Signal)), 'RelTol', 1e-12);
        end

        function rampsHaveTheirOwnLengthsAndShape(testCase)
            % RampOn and RampOff are independent, in seconds, and RampFcn can
            % be any window function.
            cal = flat_calibration_();
            tone = make_tone_(cal, 'Frequency', 1000);
            gen = open_(tone, BlockLength = 500, PlannedSamples = 3000, ...
                RampOn = 0.001, RampOff = 0.002, RampFcn = "hamming");
            gen.begin_segment("start");
            y = run_to_end_(gen);
            A = gen.Plan.Gain;
            n = (0:2999);
            ref = A * sin(2 * pi * mod(n * 1000 / testCase.Fs, 1));
            wOn = hamming(96).';  wOff = hamming(192).';
            ref(1:48)     = ref(1:48) .* wOn(1:48);
            ref(end-95:end) = ref(end-95:end) .* wOff(97:192);
            testCase.verifyEqual(y, ref, 'AbsTol', 1e-12);
            rec = gen.record();
            testCase.verifyEqual([rec.Ramps.RampOn rec.Ramps.RampOff], [48 96]);
            testCase.verifyEqual(rec.Ramps.Shape, "hamming");

            % A segment can override the onset ramp.
            gen2 = open_(tone, BlockLength = 500, RampOn = 0.001, RampOff = 0);
            gen2.begin_segment("start", RampOn = 0.002);
            y2 = gen2.next_block();
            testCase.verifyEqual(y2(97), A * sin(2 * pi * 96 * 1000 / testCase.Fs), 'AbsTol', 1e-12);  % past a 96-sample ramp
            testCase.verifyLessThan(abs(y2(50)), abs(A * sin(2 * pi * 49 * 1000 / testCase.Fs)));      % still inside it
            testCase.verifyEqual(gen2.record().Segments.RampOnSamples, 96);
        end

        function noGateMeansNoRamps(testCase)
            cal = flat_calibration_();
            tone = make_tone_(cal, 'ApplyWindow', false);
            gen = open_(tone, BlockLength = 480);
            gen.begin_segment("start");
            y = gen.next_block();
            testCase.verifyEqual(y(1), 0, 'AbsTol', 1e-15);   % sin(0) only
            testCase.verifyEqual(y(2), gen.Plan.Gain * sin(2*pi*1000/testCase.Fs), 'AbsTol', 1e-12);
            testCase.verifyEqual(gen.record().Ramps.RampOn, 0);
        end

        function plannedEndRampLandsOnThePlannedCountAcrossSegments(testCase)
            % 10000 samples planned; segment 1 generates 3000 and the output
            % delivers 2500; the resume asks for what is left (7500). The
            % delivered waveform is 10000 samples, onset ramps at samples 0
            % and 2500, and the last 240 samples are the falling ramp ending
            % at exactly zero on sample 10000.
            cal = flat_calibration_();
            tone = make_tone_(cal, 'Frequency', 1000);
            gen = open_(tone, BlockLength = 1000, PlannedSamples = 10000, ...
                RampOn = 0.005, RampOff = 0.005);
            gen.begin_segment("start");
            y1 = run_blocks_(gen, 3);
            gen.end_segment(2500, "pause");
            gen.begin_segment("resume", Remaining = 10000 - 2500);
            [y2, infos] = run_to_end_(gen);
            testCase.verifyTrue(infos{end}.Last);
            testCase.verifyEqual(infos{end}.Samples, 500);      % 7500 = 7 x 1000 + 500
            delivered = [y1(1:2500), y2];
            testCase.verifyEqual(numel(delivered), 10000);
            testCase.verifyEqual(delivered(end), 0, 'AbsTol', 1e-15);
            testCase.verifyEqual(delivered(1), 0);
            testCase.verifyEqual(y2(1), 0);

            A = gen.Plan.Gain;
            w = hann(480).';
            seg2 = A * sin(2 * pi * mod((2500:9999) * 1000 / testCase.Fs, 1));   % phase continues
            seg2(1:240)       = seg2(1:240) .* w(1:240);
            seg2(end-239:end) = seg2(end-239:end) .* w(241:480);
            testCase.verifyEqual(y2, seg2, 'AbsTol', 1e-12);
            % Nothing is ramped between the ends: a sample on a peak (index
            % 5004 = 12 + 104 x 48) carries the full amplitude.
            testCase.verifyEqual(abs(delivered(5005)), A, 'RelTol', 1e-9);
            % The segment is over.
            testCase.verifyError(@() gen.next_block(), 'stimgen:stream:SegmentComplete');
        end

        function toneResumeContinuesOrRestartsItsPhase(testCase)
            cal = flat_calibration_();
            tone = make_tone_(cal, 'Frequency', 1100, 'OnsetPhase', 45);
            gen = open_(tone, BlockLength = 400, RampOn = 0, RampOff = 0);
            gen.begin_segment("start");
            y1 = run_blocks_(gen, 2);
            gen.end_segment(700, "pause");
            gen.begin_segment("resume");               % default: continue after the 700 delivered
            y2 = gen.next_block();
            gen.end_segment(400, "pause");
            gen.begin_segment("resume", ToneStart = 0);   % restart
            y3 = gen.next_block();
            gen.end_segment(NaN, "stop");               % delivered unknown
            gen.begin_segment("underrun");              % continues after the GENERATED 400
            y4 = gen.next_block();

            A = gen.Plan.Gain;
            at = @(idx) A * sin(2 * pi * mod(idx * 1100 / testCase.Fs + 45 / 360, 1));
            testCase.verifyEqual(y1, at(0:799), 'AbsTol', 1e-12);
            testCase.verifyEqual(y2, at(700 + (0:399)), 'AbsTol', 1e-12);
            testCase.verifyEqual(y3, at(0:399), 'AbsTol', 1e-12);
            testCase.verifyEqual(y4, at(400 + (0:399)), 'AbsTol', 1e-12);
            rec = gen.record();
            testCase.verifyEqual(rec.Segments.ToneStartIndex, [0; 700; 0; 400]);
            testCase.verifyEqual(rec.Segments.Reason, ["start"; "resume"; "resume"; "underrun"]);
        end

        function resumeNeedsRemainingWhenThePlanIsFixed(testCase)
            cal = flat_calibration_();
            tone = make_tone_(cal);
            gen = open_(tone, BlockLength = 400, PlannedSamples = 2000);
            gen.begin_segment("start");
            gen.next_block();
            gen.end_segment(400, "pause");
            testCase.verifyError(@() gen.begin_segment("resume"), 'stimgen:stream:RemainingRequired');
            testCase.verifyError(@() gen.begin_segment("resume", Remaining = 0), 'stimgen:stream:BadOption');
            testCase.verifyError(@() gen.begin_segment("resume", Bogus = 1), 'stimgen:stream:BadOption');
            testCase.verifyError(@() gen.begin_segment("sleep"), 'stimgen:stream:BadOption');
            gen.begin_segment("resume", struct('Remaining', 1600));      % a struct works too
            testCase.verifyEqual(gen.record().Segments.RemainingAtStart, [2000; 1600]);
        end

        function segmentBookkeepingIsEnforced(testCase)
            cal = flat_calibration_();
            tone = make_tone_(cal);
            gen = open_(tone, BlockLength = 400);
            testCase.verifyError(@() gen.next_block(), 'stimgen:stream:NoSegment');
            testCase.verifyError(@() gen.end_segment(0, "stop"), 'stimgen:stream:NoSegment');
            testCase.verifyEqual(gen.SegmentIndex, 0);
            gen.begin_segment("start");
            testCase.verifyError(@() gen.begin_segment("resume"), 'stimgen:stream:SegmentOpen');
            gen.next_block();
            testCase.verifyEqual(gen.Generated, 400);
            testCase.verifyError(@() gen.end_segment(401, "pause"), 'stimgen:stream:DeliveredExceedsGenerated');
            testCase.verifyError(@() gen.end_segment(10, "sleep"), 'stimgen:stream:BadOption');
            gen.end_segment(300, "pause", 250);
            seg = gen.record().Segments;
            testCase.verifyEqual(seg.GeneratedSamples, 400);
            testCase.verifyEqual(seg.DeliveredSamples, 300);
            testCase.verifyEqual(seg.EndReason, "pause");
            testCase.verifyEqual(seg.GateRampStartPlayed, 250);
            testCase.verifyTrue(isnan(seg.StartPlayedSamples));
            gen.begin_segment("resume", StartPlayedSamples = 300);
            testCase.verifyEqual(gen.record().Segments.StartPlayedSamples, [NaN; 300]);
            testCase.verifyEqual(gen.Generated, 0);
            gen.close();
            testCase.verifyError(@() gen.begin_segment("resume"), 'stimgen:stream:Closed');
            testCase.verifyEqual(height(gen.record().Segments), 2);     % the record survives close
        end

        function headroomRefusesAtTheBoundary(testCase)
            % The limit is the effective voltage; a peak that fits it exactly
            % is accepted and one that exceeds it by a part in 1e9 is not.
            cal = flat_calibration_();
            for kind = ["tone", "noise"]
                stim = make_kind_(kind, cal);
                big = open_(stim, Limits = stimgen.stream.OutputLimits(1e3, 6));
                need = big.Plan.VpeakRequired;
                testCase.verifyGreaterThan(need, big.Plan.VrmsOut);
                ok = open_(stim, Limits = stimgen.stream.OutputLimits(need, 6));
                testCase.verifyEqual(ok.Plan.VoltageLimit, need);
                testCase.verifyError(@() open_(stim,  ...
                    Limits = stimgen.stream.OutputLimits(need * (1 - 1e-9), 6)), ...
                    'stimgen:stream:HeadroomExceeded', char(kind));
                % The effective limit is the lower of the limit and the output's full scale.
                testCase.verifyError(@() open_(stim,  ...
                    Limits = stimgen.stream.OutputLimits(1e3, 6), OutputFullScale = need * (1 - 1e-9)), ...
                    'stimgen:stream:HeadroomExceeded', char(kind));
                fs = open_(stim,  ...
                    Limits = stimgen.stream.OutputLimits(1e3, 6), OutputFullScale = need);
                testCase.verifyEqual(fs.VoltageLimit, need);
                testCase.verifyEqual(fs.record().Limits.EffectiveLimit, need);
            end
            % The refusal names the numbers and the level that would pass.
            stim = make_kind_("tone", cal);
            try
                open_(stim, Limits = stimgen.stream.OutputLimits(0.5, 6));
                testCase.verifyFail('expected HeadroomExceeded');
            catch ME
                testCase.verifyEqual(ME.identifier, 'stimgen:stream:HeadroomExceeded');
                need = 6 * 10^((60-70)/20) / sqrt(2);
                testCase.verifyTrue(contains(ME.message, sprintf('%.4g V peak', need)));
                testCase.verifyTrue(contains(ME.message, sprintf('%.2f dB SPL', 60 + 20*log10(0.5/need))));
            end
            % Tone: the peak is A when that is the larger (crest margin 1).
            tone = make_kind_("tone", cal);
            g = open_(tone, Limits = stimgen.stream.OutputLimits(1e3, 1));
            testCase.verifyEqual(g.Plan.VpeakRequired, g.Plan.Gain, 'RelTol', 1e-12);
        end

        function clippedSamplesAreCountedThenClamped(testCase)
            % A limit of 1.5 rms with a (test) crest margin of 1.2 passes the
            % open check and clips often. The count is that of an independent
            % recount on the same seed without the limit, the output is that
            % stream clamped, and nothing exceeds the limit.
            cal = flat_calibration_();
            noise = make_noise_(cal, 'HighPass', 1000, 'LowPass', 8000);
            args = {'BlockLength', 1024, 'Seed', 5};
            free = open_(noise, args{:}, Limits = stimgen.stream.OutputLimits(1e3, 6));
            vrms = free.Plan.VrmsOut;
            V = 1.5 * vrms;
            lim = open_(noise, args{:}, Limits = stimgen.stream.OutputLimits(V, 1.2));
            free.begin_segment("start");
            lim.begin_segment("start");
            yf = run_blocks_(free, 40);
            [yl, infos] = run_blocks_(lim, 40);

            recount = nnz(abs(yf) >= V);
            testCase.assertGreaterThan(recount, 1000);
            testCase.verifyEqual(lim.ClippedSamples, recount);
            testCase.verifyEqual(sum(cellfun(@(s) s.Clipped, infos)), recount);
            testCase.verifyEqual(yl, max(min(yf, V), -V));
            testCase.verifyLessThanOrEqual(max(abs(yl)), V);
            testCase.verifyEqual(lim.PeakSeen, V);
            testCase.verifyEqual(lim.record().Segments.ClippedSamples, recount);
            testCase.verifyEqual(free.ClippedSamples, 0);
            % regenerate returns the clamped waveform too.
            y = stimgen.stream.regenerate(lim.record(), Segment = 1, Samples = [1 40 * 1024]);
            testCase.verifyEqual(y, yl);
        end

        function recordCarriesWhatRegenerationNeeds(testCase)
            cal = flat_calibration_();
            noise = make_noise_(cal, 'HighPass', 1000, 'LowPass', 8000);
            ident = struct('CalibrationId', 'cal-A', 'Checksum', 'abc');
            gen = open_(noise, BlockLength = 1024, Seed = 99, ...
                StimgenCommit = "d1d545c", CalibrationIdentity = ident, ...
                Limits = stimgen.stream.OutputLimits(8, 5));
            gen.begin_segment("start");
            gen.next_block();
            rec = gen.record();
            testCase.verifyEqual(rec.RecordVersion, 1);
            testCase.verifyEqual(rec.Class, "stimgen.Noise");
            testCase.verifyEqual(rec.Fs, testCase.Fs);
            testCase.verifyEqual(rec.Stimulus.Class, "stimgen.Noise");
            testCase.verifyEqual(rec.Stimulus.HighPass, 1000);
            testCase.verifyEqual(rec.RNG.Algorithm, "Threefry4x64_20");
            testCase.verifyEqual(rec.RNG.Seed, uint32(99));
            testCase.verifyEqual(rec.RNG.NormalTransform, "Inversion");
            testCase.verifyEqual(rec.RNG.SubstreamRule, "s*2^28+j+1");
            testCase.verifyEqual(rec.RNG.PreRollBlocks, ceil((rec.Generator.CascadeLength - 1) / 1024));
            testCase.verifyEqual(rec.Generator.BlockLength, 1024);
            testCase.verifyEqual(rec.Generator.Nfft, 2 ^ nextpow2(1024 + rec.Generator.CascadeLength - 1));
            testCase.verifyEqual(rec.Generator.LevelModel, "integrated");
            testCase.verifyEqual(strlength(rec.Generator.CascadeHash), 64);
            testCase.verifyEqual(strlength(rec.Generator.BandTapsHash), 64);
            testCase.verifyEqual(rec.Generator.EqTapsHash, "");          % no equalizer on this calibration
            testCase.verifyEqual(rec.Generator.Gain, gen.Plan.Gain);
            testCase.verifyEqual(rec.Software.StimgenCommit, "d1d545c");  % supplied, recorded as given
            testCase.verifyEqual(rec.Software.Release, string(version('-release')));
            testCase.verifyEqual(rec.Calibration.Identity, ident);
            testCase.verifyEqual(rec.Calibration.NormativeValue, 70);
            testCase.verifyEqual(rec.Calibration.ReferenceFrequency, 1000);
            testCase.verifyEqual(rec.Calibration.LutRmsPerVolt, 1 / sqrt(2));
            testCase.verifyEqual(rec.Limits.OutputVoltage, 8);
            testCase.verifyEqual(rec.Limits.CrestMargin, 5);
            testCase.verifyEqual(rec.Limits.EffectiveLimit, 8);
            testCase.verifyEqual(rec.Segments.Index, 1);
            testCase.verifyEqual(rec.Segments.GeneratedSamples, 1024);
            testCase.verifyEqual(rec.Segments.EndReason, "");           % still open
            testCase.verifyEmpty(rec.Gaps);
            testCase.verifyEmpty(rec.Events);
            testCase.verifyEqual(rec.Plan, gen.Plan);
            % An open without a calibration identity or commit records none.
            g2 = open_(noise);
            testCase.verifyEqual(g2.record().Software.StimgenCommit, "");
            testCase.verifyEmpty(g2.record().Calibration.Identity);
            testCase.verifyEqual(height(g2.record().Segments), 0);
        end

        function regenerationAcrossAPauseEqualsWhatWasGenerated(testCase)
            % Two segments, as after a pause and resume: segment 1 generated
            % five blocks and the output took 3400 samples of them; segment 2
            % the rest of a planned exposure. regenerate, from the record
            % alone, returns what each block was, any range, and the delivered
            % waveform. Same machine and release, so the difference is far
            % under the 1e-12 note 4.4 allows across machines.
            cal = flat_calibration_();
            for kind = ["tone", "noise"]
                stim = make_kind_(kind, cal);
                B = 1000;
                N = 9000;
                gen = open_(stim, BlockLength = B, Seed = 3, ...
                    PlannedSamples = N, RampOn = 0.002, RampOff = 0.002);
                gen.begin_segment("start");
                y1 = run_blocks_(gen, 5);
                gen.end_segment(3400, "pause");
                gen.begin_segment("resume", Remaining = N - 3400);
                y2 = run_to_end_(gen);
                gen.end_segment(numel(y2), "complete");
                rec = gen.record();
                gen.close();            % the record alone from here
                testCase.assertEqual(numel(y2), N - 3400);

                r1 = stimgen.stream.regenerate(rec, Segment = 1, Samples = [1 5000]);
                r2 = stimgen.stream.regenerate(rec, Segment = 2);
                testCase.verifyEqual(r1, y1, 'AbsTol', 1e-12, char(kind));
                testCase.verifyEqual(r2, y2, 'AbsTol', 1e-12, char(kind));

                % The delivered waveform: segment 1's first 3400, then segment 2.
                d1 = stimgen.stream.regenerate(rec, Segment = 1, Delivered = true);
                testCase.verifyEqual([d1, r2], [y1(1:3400), y2], 'AbsTol', 1e-12);
                testCase.verifyEqual(numel([d1, r2]), N);

                % Random access: a few samples in the middle, across a block seam.
                [mid, info] = stimgen.stream.regenerate(rec, Segment = 2, Samples = [1990 2012]);
                testCase.verifyEqual(mid, y2(1990:2012), 'AbsTol', 1e-12);
                testCase.verifyEqual(info.Samples, [1990 2012]);
                % A single sample, and the very last (the planned-end ramp lands on zero).
                last = stimgen.stream.regenerate(rec, Segment = 2, Samples = [numel(y2) numel(y2)]);
                testCase.verifyEqual(last, 0, 'AbsTol', 1e-15);
                testCase.verifyEqual(stimgen.stream.regenerate(rec, Segment = 1, Samples = [5000 5000]), ...
                    y1(5000), 'AbsTol', 1e-12);
            end
        end

        function regenerateRefusesWhatItCannotMake(testCase)
            cal = flat_calibration_();
            tone = make_tone_(cal);
            gen = open_(tone, BlockLength = 500);
            gen.begin_segment("start");
            gen.next_block();
            rec = gen.record();
            testCase.verifyError(@() stimgen.stream.regenerate(rec), 'stimgen:stream:NoSuchSegment');
            testCase.verifyError(@() stimgen.stream.regenerate(rec, Segment = 2), 'stimgen:stream:NoSuchSegment');
            testCase.verifyError(@() stimgen.stream.regenerate(rec, Segment = 1, Samples = [1 501]), ...
                'stimgen:stream:RangeNotGenerated');
            testCase.verifyError(@() stimgen.stream.regenerate(rec, Segment = 1, Delivered = true), ...
                'stimgen:stream:RangeNotGenerated');        % no delivered count recorded yet
            bad = rec;  bad.RecordVersion = 2;
            testCase.verifyError(@() stimgen.stream.regenerate(bad, Segment = 1), 'stimgen:stream:BadRecord');
            % A record whose recorded gain this machine does not reproduce.
            bad = rec;  bad.Generator.Gain = 2 * bad.Generator.Gain;
            testCase.verifyError(@() stimgen.stream.regenerate(bad, Segment = 1), 'stimgen:stream:RecordMismatch');
        end

        function randomNumberContract(testCase)
            previous = rng;
            testCase.addTeardown(@() rng(previous));
            cal = flat_calibration_();
            noise = make_noise_(cal, 'HighPass', 1000, 'LowPass', 6000);
            open = @(varargin) open_(noise, varargin{:});

            % Same seed and block length reproduce, bit for bit.
            testCase.verifyEqual(first_block_(open(BlockLength = 1024, Seed = 7)), ...
                first_block_(open(BlockLength = 1024, Seed = 7)));
            % Another seed differs; so does another block length, with the same seed.
            testCase.verifyNotEqual(first_block_(open(BlockLength = 1024, Seed = 7)), ...
                first_block_(open(BlockLength = 1024, Seed = 8)));
            y1 = first_block_(open(BlockLength = 1024, Seed = 7));
            y2 = first_block_(open(BlockLength = 2048, Seed = 7));
            testCase.verifyGreaterThan(max(abs(y1 - y2(1:1024))), 1e-3 * max(abs(y1)));

            % The global stream is neither read nor changed, with a drawn seed.
            rng(123, 'twister');
            before = rng;
            g = open(BlockLength = 1024);
            g.begin_segment("start");  run_blocks_(g, 3);
            g.end_segment(1024, "pause");
            g.begin_segment("resume"); run_blocks_(g, 3);
            stimgen.stream.regenerate(g.record(), Segment = 1, Samples = [1 100]);
            testCase.verifyEqual(rng, before);
            % (and so the next draw is the first one after that seed)
            after = rand(1, 3);
            rng(123, 'twister');
            testCase.verifyEqual(after, rand(1, 3));

            % Two opens without a seed draw different ones, recorded as uint32.
            s1 = open().record().RNG.Seed;
            s2 = open().record().RNG.Seed;
            testCase.verifyClass(s1, 'uint32');
            testCase.verifyNotEqual(s1, s2);

            % Segments are distinct: segment 2 is not a repeat of segment 1 and
            % is uncorrelated with it. The correlation of two independent
            % records of 8192 samples with noise bandwidth B has standard
            % deviation 1/sqrt(2*B*T); the bound is five of them.
            g = open(BlockLength = 2048, Seed = 4);
            g.begin_segment("start");  ya = run_blocks_(g, 4);
            g.end_segment(0, "pause");
            g.begin_segment("resume"); yb = run_blocks_(g, 4);
            r = sum(ya .* yb) / sqrt(sum(ya .^ 2) * sum(yb .^ 2));
            T = numel(ya) / testCase.Fs;
            testCase.verifyLessThan(abs(r), 5 / sqrt(2 * g.Plan.Validation.NoiseBandwidthHz * T));
            testCase.verifyNotEqual(ya, yb);
            testCase.verifyEqual(g.record().Segments.Index, [1; 2]);
        end

        function stateStaysTheSizeOfOneBlock(testCase)
            % The state that persists between blocks is the L-1 history, the
            % cascade and the spectrum, however long the stream runs.
            cal = flat_calibration_();
            noise = make_noise_(cal, 'HighPass', 1000, 'LowPass', 8000);
            gen = open_(noise, BlockLength = 2048, Seed = 2);
            gen.begin_segment("start");
            gen.next_block();
            bytes0 = gen.state_size().Bytes;
            run_blocks_(gen, 300);
            testCase.verifyEqual(gen.state_size().Bytes, bytes0);
            L = gen.Plan.CascadeLength;
            testCase.verifyEqual(bytes0, 8 * (L - 1) + 16 * gen.Plan.Nfft + 8 * L);
            testCase.verifyEqual(gen.Plan.Nfft, 2 ^ nextpow2(2048 + L - 1));
            % The record does not grow with the blocks either.
            testCase.verifyEqual(height(gen.record().Segments), 1);
            testCase.verifyEqual(open_(make_tone_(cal)).state_size().Bytes, 0);
        end

        function filterRateMismatchRefusesUnlessAllowed(testCase)
            % An equalizer designed at 48 kHz run at 32 kHz.
            cal = flat_calibration_();
            cal.Engine.design_filter("tone", SampleRate=48000, ShowResponse=false, NumCoefficients=129);
            noise = make_noise_(cal, 'Fs', 32000, 'HighPass', 1000, 'LowPass', 6000);
            testCase.verifyError(@() open_(noise), ...
                'stimgen:stream:FilterRateMismatch');
            gen = open_(noise, AllowFilterRateMismatch = true);
            fr = gen.Plan.FilterRate;
            testCase.verifyTrue(fr.Mismatch);
            testCase.verifyEqual([fr.DesignRate fr.RunRate fr.Ratio], [48000 32000 32000/48000]);
            testCase.verifyTrue(any(contains(gen.Plan.Warnings, "not designed for")));
            % The equalizer is used as stored: the cascade is band taps * equalizer taps.
            testCase.verifyEqual(gen.Plan.CascadeLength, numel(noise.band_filter_taps()) + 128);
            % At the design rate there is no mismatch and no warning.
            g48 = open_(make_noise_(cal, 'HighPass', 1000, 'LowPass', 6000));
            testCase.verifyFalse(g48.Plan.FilterRate.Mismatch);
            testCase.verifyEmpty(g48.Plan.Warnings);
            testCase.verifyEqual(strlength(g48.record().Generator.EqTapsHash), 64);
        end

        function lutSpanIsEnforcedUnlessExtrapolationIsAllowed(testCase)
            % A table that stops near 3.8 kHz: an 8 kHz tone, and a 1-6 kHz
            % band (44 % of its power above 3.8 kHz), both extrapolate.
            cal = flat_calibration_(50 * 2 .^ (0:0.25:6.3));
            tone = make_tone_(cal, 'Frequency', 8000);
            testCase.verifyError(@() open_(tone), 'stimgen:stream:LutExtrapolation');
            g = open_(tone, AllowLutExtrapolation = true);
            testCase.verifyEqual(g.Plan.LutExtrapolatedFraction, 1);
            testCase.verifyNotEmpty(g.Plan.Warnings);

            noise = make_noise_(cal, 'HighPass', 1000, 'LowPass', 6000);
            testCase.verifyError(@() open_(noise), 'stimgen:stream:LutExtrapolation');
            g = open_(noise, AllowLutExtrapolation = true);
            testCase.verifyGreaterThan(g.Plan.LutExtrapolatedFraction, 0.1);
            testCase.verifyNotEmpty(g.Plan.Warnings);
            % In span: nothing to report.
            ok = open_(make_noise_(cal, 'HighPass', 500, 'LowPass', 2000));
            testCase.verifyLessThan(ok.Plan.LutExtrapolatedFraction, 1e-3);
            testCase.verifyEqual(ok.Plan.LutSpan(1), 50);
        end

        function cascadeLimitRefusesAsTooSlow(testCase)
            % Deterministic: the cascade is longer than the configured limit.
            % (The timing benchmark itself is off in every test.)
            cal = flat_calibration_();
            noise = make_noise_(cal, 'HighPass', 1000, 'LowPass', 6000);
            testCase.verifyError(@() open_(noise, MaxCascadeLength = 100), ...
                'stimgen:stream:GeneratorTooSlow');
        end

        function speedBenchmarkRunsWhenEnabled(testCase)
            % The open-time benchmark (20 blocks against 25 % of a block's
            % duration) is on by default and off in every other test. Here it
            % runs on a block of 65536 samples (1.4 s), whose budget of 0.34 s
            % is about a hundred times what generating it takes, so the check
            % is exercised without the result depending on the machine's speed.
            cal = flat_calibration_();
            noise = make_noise_(cal, 'HighPass', 1000, 'LowPass', 6000);
            gen = noise.open_block_generator('Limits', stimgen.stream.OutputLimits(10, 6), ...
                'BlockLength', 65536, 'Seed', 1, 'PreflightSeconds', 0);
            testCase.verifyEqual(gen.BlockLength, 65536);
        end

        function preflightIsReportedAndCanBeDisabled(testCase)
            cal = flat_calibration_();
            noise = make_noise_(cal, 'HighPass', 1000, 'LowPass', 6000);
            off = open_(noise, Seed = 1);
            testCase.verifyEmpty(off.Plan.Validation.Preflight);
            on = open_(noise, Seed = 1, PreflightSeconds = 2);
            pf = on.Plan.Validation.Preflight;
            testCase.verifyGreaterThanOrEqual(pf.Seconds, 2);
            testCase.verifyLessThan(abs(pf.RelativeError), pf.ToleranceRel);
            testCase.verifyEqual(pf.ExpectedRms, on.Plan.VrmsOut, 'RelTol', 1e-12);
            % The preflight runs on scratch segment 0: the exposure's own
            % blocks are the same with or without it.
            off.begin_segment("start");  on.begin_segment("start");
            testCase.verifyEqual(off.next_block(), on.next_block());
            testCase.verifyEqual(on.SegmentIndex, 1);
        end

    end
end


% ====================================================================== %

function cal = flat_calibration_(freqs)
% Offline calibration whose tone table is 1 V for 70 dB at every frequency
% (the LUT voltage is a sine's peak), on a 50 mV/Pa microphone.
if nargin < 1, freqs = 50 * 2 .^ (0:0.25:8.5); end      % 50 Hz .. ~18 kHz
f = freqs(:);
t = struct('frequency', f, ...
           'measurement', 0.05 * 20e-6 * 10^(70/20) * ones(size(f)), ...
           'spl_db', 70 * ones(size(f)), ...
           'voltage', ones(size(f)), ...
           'normative_db', 70);
calData = struct('tone', t, 'swept_sine', t, 'filter', [], 'filterGrpDelay', 0);
s = struct('version', 3, 'CalibrationData', calData, 'NormativeValue', 70, ...
           'MicSensitivity', 0.05, 'ReferenceFrequency', 1000, ...
           'ExcitationVoltage', 1);
cal = stimgen.StimCalibration.loadobj(s);
end


function s = make_tone_(cal, varargin)
s = stimgen.Tone('Fs', 48000, 'Duration', 0.1, 'SoundLevel', 60, 'Frequency', 1000, varargin{:});
s.Calibration = cal;
s.ApplyCalibration = true;
end


function s = make_noise_(cal, varargin)
s = stimgen.Noise('Fs', 48000, 'Duration', 0.1, 'SoundLevel', 60, ...
    'HighPass', 1000, 'LowPass', 8000, varargin{:});
s.Calibration = cal;
s.ApplyCalibration = true;
end


function s = make_kind_(kind, cal)
if kind == "tone", s = make_tone_(cal); else, s = make_noise_(cal); end
end


function c = open_args_(opts)
% Name-value options of open_block_generator as a cell: TEST limits (10 V,
% crest margin 6), no preflight and no speed benchmark so a test depends on
% neither the clock nor a 10 s generation. Any option can be overridden; an
% option left empty is not passed.
arguments
    opts.Limits = stimgen.stream.OutputLimits(10, 6)
    opts.PreflightSeconds = 0
    opts.SpeedCheck = false
    opts.BlockLength = 4096
    opts.Seed = []
    opts.LevelModel = []
    opts.RampOn = []
    opts.RampOff = []
    opts.RampFcn = []
    opts.AllowFilterRateMismatch = []
    opts.AllowLutExtrapolation = []
    opts.PlannedSamples = []
    opts.OutputFullScale = []
    opts.MaxCascadeLength = []
    opts.StimgenCommit = []
    opts.CalibrationIdentity = []
end
c = {};
for name = string(fieldnames(opts)).'
    v = opts.(name);
    if isempty(v), continue; end
    c = [c, {char(name), v}]; %#ok<AGROW>
end
end


function [y, infos] = run_blocks_(gen, nBlocks)
y = [];
infos = cell(1, nBlocks);
for k = 1:nBlocks
    [b, infos{k}] = gen.next_block();
    y = [y, b]; %#ok<AGROW>
end
end


function [y, infos] = run_to_end_(gen)
y = [];
infos = {};
while true
    [b, info] = gen.next_block();
    y = [y, b]; %#ok<AGROW>
    infos{end + 1} = info; %#ok<AGROW>
    if info.Last, break; end
end
end


function y = first_block_(gen)
gen.begin_segment("start");
y = gen.next_block();
end


function gen = open_(stim, varargin)
% stim.open_block_generator with the test options of open_args_.
c = open_args_(varargin{:});
gen = stim.open_block_generator(c{:});
end
