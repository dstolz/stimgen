classdef PatchTest < matlab.unittest.TestCase
    % stimgen.Patch as a member of the package: found by StimType.list,
    % constructed and restored like any stimulus, carrying a background,
    % described by the tooltip catalog, and on the package's level scale.
    % No GUI, no audio device, no hardware.
    %
    % The graph mathematics (connection modes, component waveforms) is not
    % pinned here; this covers the places a Patch meets code it shares with
    % every other stimulus class.
    %
    % Run from the repository root:
    %   addpath(pwd); results = runtests('tests');
    % See tests/README.md.

    properties (Constant)
        Fs = 48000
    end

    methods (TestClassSetup)
        function addPackageRoot(testCase)
            root = fileparts(fileparts(mfilename('fullpath')));
            testCase.applyFixture(matlab.unittest.fixtures.PathFixture(root));
        end
    end

    methods (TestMethodSetup)
        function seed(testCase)
            previous = rng;
            testCase.addTeardown(@() rng(previous));
            rng(20261214, 'twister');
        end
    end

    % ------------------------------------------------------------------ %
    methods (Test)

        function listFindsAClassFolderAndSkipsAHiddenClass(testCase)
            names = stimgen.StimType.list();
            testCase.verifyTrue(any(strcmp(names, 'Patch')));
            testCase.verifyFalse(any(strcmp(names, 'CapturedSignal')));
            testCase.verifyFalse(any(strcmp(names, 'PatchEditor')));
            testCase.verifyFalse(any(strcmp(names, 'StimPlayer')));
            % Hidden is not inherited: StimType is Hidden, its subclasses
            % are not, and CapturedSignal says so itself.
            testCase.verifyTrue(meta.class.fromName('stimgen.StimType').Hidden);
            testCase.verifyFalse(meta.class.fromName('stimgen.Tone').Hidden);
            testCase.verifyTrue(meta.class.fromName('stimgen.CapturedSignal').Hidden);
        end

        function constructorDefaults(testCase)
            p = stimgen.Patch('ApplyCalibration', false);
            testCase.verifyEqual(p.DisplayName, "Patch");
            testCase.verifyEqual(p.node_labels(), "Osc1");
            testCase.verifyEqual(p.OutputNode, "Osc1");
            testCase.verifyTrue(isprop(p, 'Osc1_Frequency'));
            % Nothing is generated at construction, as for any stimulus.
            testCase.verifyEmpty(p.Signal);
            p.update_signal();
            testCase.verifyNumElements(p.Signal, p.N);
        end

        function callerArgumentsWinOverDefaults(testCase)
            p = stimgen.Patch('ApplyCalibration', false, 'DisplayName', "mine", ...
                'Duration', 0.3, 'Osc1_Frequency', 2500);
            testCase.verifyEqual(p.DisplayName, "mine");
            testCase.verifyEqual(p.Duration, 0.3);
            testCase.verifyEqual(p.Osc1_Frequency, 2500);

            % A caller's graph is kept, not replaced by the default one.
            g = stimgen.Patch.empty_graph();
            g.Nodes(1) = struct('Label', "N1", 'Kind', "NoiseSource", 'Position', [0.2 0.5]);
            q = stimgen.Patch('ApplyCalibration', false, 'Graph', g, 'N1_LowPass', 8000);
            testCase.verifyEqual(q.node_labels(), "N1");
            testCase.verifyEqual(q.OutputNode, "N1");
            testCase.verifyEqual(q.N1_LowPass, 8000);
            testCase.verifyFalse(isprop(q, 'Osc1_Frequency'));
        end

        function unknownConstructorNameIsRefused(testCase)
            testCase.verifyError(@() stimgen.Patch('Osc9_Frequency', 1000), ...
                'stimgen:StimType:unknownProperty');
            testCase.verifyError(@() stimgen.Patch('Signal', 1), ...
                'stimgen:StimType:unknownProperty');
        end

        function backgroundSurvivesGraphEdits(testCase)
            % rebuild_params_ rewrites UserProperties on every topology
            % change; the Background* names must still be on it.
            bg = stimgen.StimType.BackgroundProperties;
            p  = stimgen.Patch('ApplyCalibration', false);
            testCase.verifyTrue(all(ismember(bg, p.UserProperties)));
            p.add_node("LFO1", "Oscillator", 'Frequency', 10);
            p.add_connection("LFO1", "Osc1", "Amplitude", 'Mode', "AM", 'Depth', 1);
            testCase.verifyTrue(all(ismember(bg, p.UserProperties)));
            testCase.verifyEqual(p.UserProperties(1:2), ["Graph" "OutputNode"]);
            testCase.verifyNumElements(unique(p.UserProperties), numel(p.UserProperties));

            p.Background      = "Noise";
            p.BackgroundLevel = 45;
            q = stimgen.StimType.fromStruct(p.toStruct());
            testCase.verifyEqual(q.Background, "Noise");
            testCase.verifyEqual(q.BackgroundLevel, 45);
        end

        function presetsRoundTripThroughStruct(testCase)
            % Deterministic presets regenerate the same waveform from their
            % struct; every preset restores its graph and parameters.
            names = stimgen.Patch.preset_names();
            for name = names
                p = stimgen.Patch.preset(name);
                p.Fs = testCase.Fs;
                p.ApplyCalibration = false;
                p.Duration = 0.1;
                p.update_signal();
                testCase.verifyNotEmpty(p.Signal, name);
                testCase.verifyTrue(all(isfinite(p.Signal)), name);

                S = p.toStruct();
                q = stimgen.StimType.fromStruct(S);
                testCase.verifyClass(q, 'stimgen.Patch');
                testCase.verifyEqual(q.node_labels(), p.node_labels(), name);
                testCase.verifyEqual(q.OutputNode, p.OutputNode, name);
                testCase.verifyEqual(numel(q.Graph.Connections), numel(p.Graph.Connections), name);
                for prop = p.UserProperties
                    if prop == "Graph", continue; end
                    testCase.verifyEqual(q.(prop), p.(prop), name + "." + prop);
                end
                if ~any(string({p.Graph.Nodes.Kind}) == "NoiseSource")
                    testCase.verifyEqual(q.Signal, p.Signal, 'AbsTol', 1e-12, name);
                end
            end
        end

        function copyIsIndependent(testCase)
            p = stimgen.Patch.preset("AMTone");
            p.ApplyCalibration = false;
            c = copy(p);
            testCase.verifyEqual(c.Osc1_Frequency, p.Osc1_Frequency);
            testCase.verifyNotSameHandle(c.component("Osc1"), p.component("Osc1"));
            c.Osc1_Frequency = 1234;
            testCase.verifyEqual(p.Osc1_Frequency, 4000);
            c.update_signal();
            testCase.verifyNumElements(c.Signal, c.N);
        end

        function everyComponentKindHasTooltipsAndRenders(testCase)
            % The catalog keys are built at run time (Kind_Param), which the
            % source scan in TooltipCatalogTest cannot see, so every kind is
            % put in a patch here.
            kinds = stimgen.components.list();
            testCase.verifyNotEmpty(kinds);
            for kind = kinds
                g = stimgen.Patch.empty_graph();
                g.Nodes(1) = struct('Label', "Node1", 'Kind', kind, 'Position', [0.2 0.5]);
                p = stimgen.Patch('Fs', testCase.Fs, 'ApplyCalibration', false, ...
                    'Duration', 0.25, 'Graph', g);
                m  = p.get_prop_meta();
                fn = fieldnames(m);
                testCase.verifyTrue(any(startsWith(fn, 'Node1_')), kind);
                for k = 1:numel(fn)
                    e = m.(fn{k});
                    testCase.verifyTrue(isfield(e, 'tooltip') && ~isempty(e.tooltip), ...
                        sprintf('%s: propMeta entry "%s" has no tooltip', kind, fn{k}));
                end
                p.update_signal();
                testCase.verifyNumElements(p.Signal, p.N, kind);
                testCase.verifyTrue(all(isfinite(p.Signal)), kind);
            end
        end

        function nodeSectionsSitBetweenWaveformAndLevel(testCase)
            p = stimgen.Patch.preset("AMTone");
            p.Background = "Noise";
            sections = stimgen.StimType.group_prop_meta(p.get_prop_meta());
            names = string(cellfun(@(s) s{1}, sections, 'UniformOutput', false));
            testCase.verifyEqual(names, ["Waveform", "Osc1 (Oscillator)", ...
                "LFO1 (Oscillator)", "Level", "Timing", "Background", "Variant"]);
        end

        function generationRecordHoldsWhatTheRenderDrew(testCase)
            % A NoiseSource with Seed 0 takes a fresh token on every render.
            % The record keeps the generator as it stood before the draw,
            % which is what lets the token be drawn again.
            p = stimgen.Patch('Fs', 48000, 'Duration', 0.05, 'ApplyCalibration', false, ...
                'ApplyWindow', false, 'Graph', stimgen.Patch.empty_graph());
            p.add_node("Noise1", "NoiseSource", HighPass = 1000, LowPass = 8000);
            p.OutputNode = "Noise1";
            p.update_signal();

            rec = p.generation_record();
            testCase.verifyTrue(rec.Generated);
            testCase.verifyEqual(rec.OutputNode, "Noise1");
            testCase.verifyTrue(isfield(rec.Nodes, 'Noise1'));
            d = rec.Nodes.Noise1;
            testCase.verifyEqual(d.Kind, "NoiseSource");
            testCase.verifyEqual(d.Seed, 0);
            testCase.verifyEqual(d.NumSamples, 2400);

            % The token drawn again, through the node's own filter, is the
            % waveform.
            first = p.Signal;
            testCase.verifyEqual(first, redraw_noise_(d), 'AbsTol', 1e-9);

            % A second render draws another token, and the record follows it.
            p.update_signal();
            testCase.verifyNotEqual(p.Signal, first);
            d2 = p.generation_record().Nodes.Noise1;
            testCase.verifyNotEqual(d2.RngState, d.RngState);
            testCase.verifyEqual(p.Signal, redraw_noise_(d2), 'AbsTol', 1e-9);

            % A copy's record describes the waveform the copy holds.
            c = copy(p);
            if ~isempty(c.Signal)
                testCase.verifyEqual(c.Signal, ...
                    redraw_noise_(c.generation_record().Nodes.Noise1), 'AbsTol', 1e-9);
            end

            % A patch that draws nothing has nothing to add.
            t = stimgen.Patch.preset("AMTone");
            t.update_signal();
            testCase.verifyEmpty(fieldnames(t.generation_record().Nodes));
        end

        function peakReferenceTakesEitherSign(testCase)
            % "peak" normalized by max(y), the largest POSITIVE excursion: a
            % waveform whose large excursion is negative was scaled by a
            % smaller positive one.
            p = stimgen.Patch('Fs', 48000, 'Duration', 0.05, 'ApplyCalibration', false, ...
                'ApplyWindow', false, 'LevelReference', "peak", ...
                'Graph', stimgen.Patch.empty_graph());
            p.add_node("Pulse1", "PulseTrain", Rate = 100, Width = 1e-3, ...
                Shape = "rect", Polarity = -1, Amplitude = 0.5);
            p.OutputNode = "Pulse1";
            p.update_signal();
            % Half-amplitude negative pulses: max(y) is 0, so nothing was
            % normalized and the pulses stayed at -0.5.
            testCase.verifyEqual(min(p.Signal), -1, 'AbsTol', 1e-12);
            testCase.verifyEqual(max(abs(p.Signal)), 1, 'AbsTol', 1e-12);
        end

        function levelFollowsThePackageConvention(testCase)
            % Flat 1 V table at 70 dB: a table voltage is a sine's peak, so
            % a patch at a given SoundLevel carries the rms of a Tone at that
            % level whichever LevelReference it is normalized to.
            cal   = flat_calibration_();
            level = 64;
            v     = cal.compute_adjusted_voltage("tone", 1000, level);

            tone = stimgen.Tone('Fs', testCase.Fs, 'Duration', 1, 'SoundLevel', level, ...
                'ApplyWindow', false, 'Frequency', 1000);
            tone.Calibration = cal;
            tone.update_signal();
            toneRms = rms_(tone.Signal);
            testCase.assertEqual(toneRms, v / sqrt(2), 'RelTol', 1e-9);

            for ref = ["absmax", "rms", "peak"]
                p = stimgen.Patch('Fs', testCase.Fs, 'Duration', 1, 'SoundLevel', level, ...
                    'ApplyWindow', false, 'CalibrationMode', "Tone", ...
                    'LevelReference', ref, 'Osc1_Frequency', 1000);
                p.Calibration = cal;
                p.update_signal();
                testCase.verifyEqual(rms_(p.Signal), toneRms, 'RelTol', 1e-6, ...
                    "LevelReference " + ref);
            end

            % Band-limited noise, rms-referenced: the same rms as the tone.
            g = stimgen.Patch.empty_graph();
            g.Nodes(1) = struct('Label', "N1", 'Kind', "NoiseSource", 'Position', [0.2 0.5]);
            n = stimgen.Patch('Fs', testCase.Fs, 'Duration', 1, 'SoundLevel', level, ...
                'ApplyWindow', false, 'CalibrationMode', "Tone", 'LevelReference', "rms", ...
                'Graph', g, 'N1_HighPass', 500, 'N1_LowPass', 8000);
            n.Calibration = cal;
            n.update_signal();
            testCase.verifyEqual(rms_(n.Signal), toneRms, 'RelTol', 1e-9);

            % Filtered mode with no equalizer in the calibration is refused.
            f = stimgen.Patch('Fs', testCase.Fs, 'ApplyWindow', false);
            f.Calibration = cal;
            testCase.verifyError(@() f.update_signal(), 'stimgen:Patch:NoEqualizer');
        end

    end
end


% ====================================================================== %

function r = rms_(y)
r = sqrt(mean(double(y).^2));
end


function cal = flat_calibration_()
% Offline calibration whose tone table is 1 V for 70 dB at every frequency,
% on a 50 mV/Pa microphone (as in LevelConventionTest).
f = [125; 250; 500; 1000; 2000; 4000; 8000; 16000];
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


function y = redraw_noise_(d)
% The waveform of a one-NoiseSource patch (1-8 kHz, order 40, absmax, no gate)
% rebuilt from the node's generation record alone.
s = RandStream(d.RngType, 'Seed', d.RngSeed, 'NormalTransform', d.NormalTransform);
s.State = d.RngState;
token = randn(s, 1, d.NumSamples);
Hd = designfilt('bandpassfir', 'FilterOrder', 40, ...
    'CutoffFrequency1', 1000, 'CutoffFrequency2', 8000, 'SampleRate', 48000);
y = filter(Hd, token);
y = y ./ max(abs(y));
end
