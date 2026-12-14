classdef ContinuousTest < matlab.unittest.TestCase
    % The continuous stimuli (stimgen.ContinuousTone, stimgen.ContinuousNoise,
    % the stimgen.continuous.Playable mixin) and stimgen.AM, as far as they
    % can be checked WITHOUT an audio device: the loop blocks, the settings,
    % calibration, serialization and copies.
    %
    % Nothing here calls start(): that opens the sound card and would play
    % through the speakers of whoever runs the suite. The stream engine's
    % device path (stimgen.continuous.Stream start/stop, the crossfade) is
    % verified by ear, not here.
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
            rng(20261215, 'twister');
        end
    end

    % ------------------------------------------------------------------ %
    methods (Test)

        function listedAsStimuli(testCase)
            names = string(stimgen.StimType.list());
            testCase.verifyTrue(all(ismember(["AM", "ContinuousTone", "ContinuousNoise"], names)));
            % The mixin and the engine live in a subpackage the list never reaches.
            testCase.verifyFalse(any(ismember(["Playable", "Stream"], names)));
            testCase.verifyTrue(stimgen.StimPlayer.is_continuous(stimgen.ContinuousTone));
            testCase.verifyTrue(stimgen.StimPlayer.is_continuous(stimgen.ContinuousNoise));
            testCase.verifyFalse(stimgen.StimPlayer.is_continuous(stimgen.Tone));
            testCase.verifyFalse(stimgen.StimPlayer.is_continuous([]));
        end

        function constructorDefaultsAndOverrides(testCase)
            for cls = ["stimgen.ContinuousTone", "stimgen.ContinuousNoise"]
                s = feval(cls);
                testCase.verifyEqual(s.Fs, 48000, cls);
                testCase.verifyEqual(s.Duration, 1, cls);
                testCase.verifyFalse(s.ApplyWindow, cls);
                testCase.verifyFalse(s.IsRunning, cls);
                testCase.verifyTrue(startsWith(s.DisplayName, "Continuous"), cls);
                testCase.verifyTrue(all(ismember( ...
                    stimgen.continuous.Playable.ContinuousProperties, s.UserProperties)), cls);
                % Itself the ongoing sound: it carries no background.
                testCase.verifyFalse(any(ismember( ...
                    stimgen.StimType.BackgroundProperties, s.UserProperties)), cls);
                testCase.verifyEmpty(s.get_background(), cls);

                % A caller's value wins over the class default.
                s = feval(cls, 'Fs', 44100, 'Duration', 0.5, 'DisplayName', "mine", ...
                    'RampDuration', 0.05);
                testCase.verifyEqual(s.Fs, 44100, cls);
                testCase.verifyEqual(s.Duration, 0.5, cls);
                testCase.verifyEqual(s.DisplayName, "mine", cls);
                testCase.verifyEqual(s.RampDuration, 0.05, cls);
            end
        end

        function toneBlockLoopsWithoutASeam(testCase)
            t = stimgen.ContinuousTone('ApplyCalibration', false, 'Frequency', 1000.3);
            t.update_signal();
            n = numel(t.Signal);
            testCase.verifyEqual(n, 48000);
            % Snapped to whole cycles per block.
            testCase.verifyEqual(t.RealizedFrequency, 1000, 'AbsTol', 1e-9);
            % Periodic in the block: all the energy sits in one FFT bin.
            X = abs(fft(double(t.Signal))) / n;
            [peak, k] = max(X(1:n/2));
            testCase.verifyEqual(k - 1, 1000);
            testCase.verifyEqual(peak, 0.5, 'AbsTol', 1e-9);
            X(k) = 0; X(n - k + 2) = 0;
            testCase.verifyLessThan(max(X), 1e-9);
            % The sample after the last is the first.
            next = sin(2*pi*t.RealizedFrequency*n/t.Fs);
            testCase.verifyEqual(next, double(t.Signal(1)), 'AbsTol', 1e-9);

            % OnsetPhase is in degrees, as for stimgen.Tone.
            t.OnsetPhase = 90;
            t.update_signal();
            testCase.verifyEqual(double(t.Signal(1)), 1, 'AbsTol', 1e-12);

            % A short block snaps further.
            t = stimgen.ContinuousTone('ApplyCalibration', false, ...
                'Duration', 0.25, 'Frequency', 1001);
            t.update_signal();
            testCase.verifyEqual(t.RealizedFrequency, 1000, 'AbsTol', 1e-9);
        end

        function noiseBlockIsBandLimitedAndPeriodic(testCase)
            n = stimgen.ContinuousNoise('ApplyCalibration', false, ...
                'HighPass', 2000, 'LowPass', 8000);
            n.update_signal();
            N = numel(n.Signal);
            testCase.verifyEqual(N, 48000);
            testCase.verifyEqual(sqrt(mean(double(n.Signal).^2)), 1, 'RelTol', 1e-12);

            % Built from a line spectrum, so the block is exactly periodic
            % and has nothing outside the band: the edges are exact to a bin.
            X = abs(fft(double(n.Signal))) / N;
            f = (0:N-1) * (n.Fs / N);
            half = f <= n.Fs / 2;
            inBand = half & f >= 2000 & f <= 8000;
            outBand = half & ~inBand;
            testCase.verifyLessThan(max(X(outBand)), 1e-9);
            testCase.verifyGreaterThan(min(X(inBand)), 1e-6);
            % Equal magnitude at every in-band bin (random phase only).
            testCase.verifyEqual(max(X(inBand)) / min(X(inBand)), 1, 'RelTol', 1e-6);
        end

        function noiseLoopIsReproducibleFromAStream(testCase)
            a = stimgen.ContinuousNoise('ApplyCalibration', false);
            b = stimgen.ContinuousNoise('ApplyCalibration', false);
            a.RandomStream = RandStream('mt19937ar', 'Seed', 7);
            b.RandomStream = RandStream('mt19937ar', 'Seed', 7);
            before = rng;
            a.update_signal();
            b.update_signal();
            after = rng;
            testCase.verifyEqual(a.Signal, b.Signal);
            testCase.verifyEqual(after.State, before.State, 'the global stream was drawn from');
        end

        function noiseBandErrors(testCase)
            n = stimgen.ContinuousNoise('ApplyCalibration', false, ...
                'HighPass', 4000, 'LowPass', 3000);
            testCase.verifyError(@() n.update_signal(), 'stimgen:ContinuousNoise:InvalidBand');
            % 10 ms block: bins 100 Hz apart, none inside 1010-1090 Hz.
            n = stimgen.ContinuousNoise('ApplyCalibration', false, ...
                'Duration', 0.01, 'HighPass', 1010, 'LowPass', 1090);
            testCase.verifyError(@() n.update_signal(), 'stimgen:ContinuousNoise:EmptyBand');
        end

        function levelFollowsThePackageConvention(testCase)
            % Flat 1 V table at 70 dB: a continuous tone, a continuous noise
            % and the AM envelope all carry a Tone's rms at the same level.
            cal   = flat_calibration_();
            level = 64;
            v     = cal.compute_adjusted_voltage("tone", 1000, level);
            for cls = ["stimgen.ContinuousTone", "stimgen.ContinuousNoise", "stimgen.AM"]
                s = feval(cls, 'Fs', testCase.Fs, 'SoundLevel', level, 'ApplyWindow', false);
                s.Calibration = cal;
                s.update_signal();
                testCase.verifyEqual(sqrt(mean(double(s.Signal).^2)), v / sqrt(2), ...
                    'RelTol', 1e-9, cls);
            end
        end

        function noiseFoldsTheEqualizerIntoItsSpectrum(testCase)
            % An equalizer with a known step: 1 below 4 kHz, 0.5 above 5 kHz.
            fs  = testCase.Fs;
            Hd  = designfilt('arbmagfir', 'FilterOrder', 400, ...
                'Frequencies', [0 4000 5000 fs/2], 'Amplitudes', [1 1 0.5 0.5], ...
                'SampleRate', fs);
            cal = flat_calibration_(Hd, fs);

            n = stimgen.ContinuousNoise('Fs', fs, 'HighPass', 1000, 'LowPass', 10000);
            n.Calibration = cal;
            n.update_signal();
            testCase.assertNotEmpty(n.Signal);
            N = numel(n.Signal);
            X = abs(fft(double(n.Signal)));
            f = (0:N-1) * (fs / N);
            low  = mean(X(f >= 2000 & f <= 3000));
            high = mean(X(f >= 7000 & f <= 9000));
            testCase.verifyEqual(high / low, 0.5, 'RelTol', 0.02);
            % The loop is still seamless: nothing outside the band.
            testCase.verifyLessThan(max(X(f < 990 | (f > 10010 & f <= fs/2))) / max(X), 1e-9);

            % The same taps at another rate would correct other frequencies:
            % refused, and no waveform is left behind.
            m = stimgen.ContinuousNoise('Fs', 44100, 'HighPass', 1000, 'LowPass', 10000);
            m.Calibration = cal;
            testCase.verifyError(@() m.update_signal(), 'stimgen:util:filterRateMismatch');
            testCase.verifyEmpty(m.Signal);
        end

        function envelopeSourceIsBuiltAtTheCarrierRate(testCase)
            n = stimgen.ContinuousNoise('ApplyCalibration', false, 'Fs', 44100);
            testCase.verifyEmpty(n.EnvelopeSource);
            n.EnvelopeSourceClass = "AM";
            testCase.verifyClass(n.EnvelopeSource, 'stimgen.AM');
            testCase.verifyEqual(n.EnvelopeSource.Fs, 44100);
            testCase.verifyFalse(n.EnvelopeSource.ApplyCalibration);
            testCase.verifyNotEmpty(n.EnvelopeSource.Signal);

            % A name that cannot be built is refused and not kept.
            testCase.verifyError(@() set_source_(n, "NoSuchStimulus"), ...
                'stimgen:continuous:Playable:BadEnvelopeSource');
            testCase.verifyEqual(n.EnvelopeSourceClass, "AM");
            testCase.verifyClass(n.EnvelopeSource, 'stimgen.AM');

            n.EnvelopeSourceClass = "None";
            testCase.verifyEmpty(n.EnvelopeSource);
            testCase.verifyFalse(n.IsRunning);
        end

        function settingsRoundTripThroughStruct(testCase)
            t = stimgen.ContinuousTone('ApplyCalibration', false, 'Frequency', 2000, ...
                'RampDuration', 0.1, 'EnvelopeSourceClass', "AM", 'EnvelopeMode', "Loop", ...
                'EnvelopeMethod', "Hilbert", 'EnvelopeLowpass', 30, 'EnvelopeDepth', 0.5);
            q = stimgen.StimType.fromStruct(t.toStruct());
            testCase.verifyClass(q, 'stimgen.ContinuousTone');
            for prop = ["Frequency", "Fs", "Duration", stimgen.continuous.Playable.ContinuousProperties]
                testCase.verifyEqual(q.(prop), t.(prop), prop);
            end
            testCase.verifyClass(q.EnvelopeSource, 'stimgen.AM');
            testCase.verifyFalse(q.ApplyWindow);
            testCase.verifyFalse(q.IsRunning);
        end

        function copyDetachesTheStreamAndTheModulator(testCase)
            t = stimgen.ContinuousTone('ApplyCalibration', false, 'EnvelopeSourceClass', "AM");
            c = copy(t);
            testCase.verifyClass(c, 'stimgen.ContinuousTone');
            testCase.verifyFalse(c.IsRunning);
            testCase.verifyClass(c.EnvelopeSource, 'stimgen.AM');
            testCase.verifyNotSameHandle(c.EnvelopeSource, t.EnvelopeSource);
            c.EnvelopeSource.AMRate = 11;
            testCase.verifyEqual(t.EnvelopeSource.AMRate, 5);
        end

        function panelRows(testCase)
            t = stimgen.ContinuousTone('ApplyCalibration', false);
            m = t.get_prop_meta();
            gone = ["WindowDuration", "WindowFcn", "ApplyWindow", "WindowMethod", "Polarity", "Background"];
            testCase.verifyFalse(any(isfield(m, cellstr(gone))));
            testCase.verifyTrue(all(isfield(m, {'Frequency', 'OnsetPhase', 'Duration', ...
                'RampDuration', 'EnvelopeSourceClass', 'StreamControl', 'EditEnvelopeSource'})));
            % The two action rows follow the package's button contract: a
            % caption and the name of a public no-argument method.
            testCase.verifyEqual(m.StreamControl.widget, 'button');
            testCase.verifyEqual(m.StreamControl.text, 'Start');
            testCase.verifyTrue(ismethod(t, m.StreamControl.callback));
            testCase.verifyTrue(ismethod(t, m.EditEnvelopeSource.callback));
            testCase.verifyEqual(m.Duration.label, 'Loop Block (ms)');

            n = stimgen.ContinuousNoise('ApplyCalibration', false);
            m = n.get_prop_meta();
            testCase.verifyFalse(any(isfield(m, {'TransitionWidth', 'StopbandAttenuation', ...
                'FilterOrder', 'WindowDuration', 'ApplyWindow', 'Background'})));
            testCase.verifyTrue(all(isfield(m, {'HighPass', 'LowPass', 'StreamControl'})));
        end

        function notStreamableAsABlockGenerator(testCase)
            % The hardware streaming path (stimgen.stream) takes a plain Tone
            % or Noise only; these are a different mechanism.
            for cls = ["stimgen.ContinuousTone", "stimgen.ContinuousNoise", "stimgen.AM"]
                s = feval(cls);
                testCase.verifyError(@() s.open_block_generator(), ...
                    'stimgen:stream:NotStreamable', cls);
            end
        end

        function streamRefusesBadCarriersBeforeTouchingTheDevice(testCase)
            s = stimgen.continuous.Stream;
            testCase.addTeardown(@() delete(s));
            testCase.verifyFalse(s.IsRunning);
            % No carrier: start() raises before a device is opened.
            testCase.verifyError(@() s.start(), 'stimgen:continuous:Stream:NoCarrier');
            testCase.verifyError(@() s.set_carrier([1 NaN 0], 48000), ...
                'stimgen:continuous:Stream:InvalidCarrier');
            testCase.verifyFalse(s.IsRunning);
            testCase.verifyEmpty(timerfindall('Tag', 'stimgenContinuousStream'));
        end

        function amEnvelope(testCase)
            a = stimgen.AM('Fs', testCase.Fs, 'ApplyCalibration', false, 'ApplyWindow', false, ...
                'AMDepth', 0.6, 'AMRate', 4);
            a.update_signal();
            t = a.Time;
            e = stimgen.AM.envelope(t, 0.6, 4, 180);
            testCase.verifyEqual(min(e), 0.4, 'AbsTol', 1e-9);
            testCase.verifyEqual(max(e), 1, 'AbsTol', 1e-6);
            testCase.verifyEqual(e(1), 0.4, 'AbsTol', 1e-12);       % 180 deg: starts at the trough
            % The stimulus is that envelope, rms-normalized.
            testCase.verifyEqual(double(a.Signal), e ./ sqrt(mean(e.^2)), 'AbsTol', 1e-12);
        end

        function amNoiseUsesTheSameEnvelopeAndHasNoEnvelopeOnly(testCase)
            testCase.verifyFalse(isprop(stimgen.AMnoise, 'EnvelopeOnly'));
            % A bank saved while the switch existed still loads.
            S = stimgen.AMnoise('Fs', testCase.Fs, 'ApplyCalibration', false).toStruct();
            S.UserProperties(end+1) = "EnvelopeOnly";
            S.EnvelopeOnly = true;
            q = stimgen.StimType.fromStruct(S);
            testCase.verifyClass(q, 'stimgen.AMnoise');
            testCase.verifyNotEmpty(q.Signal);

            % Full depth, trough at t = 0: the modulated noise starts at zero.
            n = stimgen.AMnoise('Fs', testCase.Fs, 'ApplyCalibration', false, ...
                'ApplyWindow', false, 'AMDepth', 1, 'AMRate', 5, 'OnsetPhase', 180);
            n.update_signal();
            e = stimgen.AM.envelope(n.Time, 1, 5, 180);
            testCase.verifyEqual(double(n.Signal(1)), 0, 'AbsTol', 1e-12);
            % Where the envelope is zero the signal is zero, and nowhere else by design.
            testCase.verifyLessThan(max(abs(double(n.Signal(e < 1e-9)))), 1e-6);
        end

    end
end


% ====================================================================== %

function set_source_(obj, name)
obj.EnvelopeSourceClass = name;
end


function cal = flat_calibration_(Hd, fsDesign)
% Offline calibration whose tone table is 1 V for 70 dB at every frequency,
% on a 50 mV/Pa microphone (as in LevelConventionTest), optionally with an
% equalization filter designed at fsDesign.
f = [125; 250; 500; 1000; 2000; 4000; 8000; 16000];
t = struct('frequency', f, ...
           'measurement', 0.05 * 20e-6 * 10^(70/20) * ones(size(f)), ...
           'spl_db', 70 * ones(size(f)), ...
           'voltage', ones(size(f)), ...
           'normative_db', 70);
calData = struct('tone', t, 'swept_sine', t, 'filter', [], 'filterGrpDelay', 0);
if nargin >= 1
    calData.filter         = Hd;
    calData.filterGrpDelay = round(mean(grpdelay(Hd)));
    calData.filterDesign   = struct('sampleRate', fsDesign);
end
s = struct('version', 3, 'CalibrationData', calData, 'NormativeValue', 70, ...
           'MicSensitivity', 0.05, 'ReferenceFrequency', 1000, ...
           'ExcitationVoltage', 1);
cal = stimgen.StimCalibration.loadobj(s);
end
