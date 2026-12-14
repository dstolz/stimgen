classdef StreamNoiseTest < matlab.unittest.TestCase
    % The noise stream (stimgen.stream.NoiseGenerator): that successive blocks
    % are one stationary Gaussian process with the level the plan predicts.
    %
    %   - the blocks are the overlap-save of one filter over one white input:
    %     they equal fftfilt of the concatenated white input after start-up
    %     (the white input regenerated here from the stated RNG contract)
    %   - no periodicity at the block length, no seam artifacts, windowed rms
    %     stable, no fade-in at the start of a segment
    %   - Gaussian: skewness 0, kurtosis 3, and the clipped count agrees with
    %     erfc(C/sqrt(2))
    %   - sigma_y against Parseval and norm(h); stream rms against g*sigma_y
    %   - anchored stream = what one-shot Noise targets; integrated = anchored
    %     on a flat table and different on a tilted one by the amount the
    %     design note predicts (closed form for a sqrt(f) table), and the
    %     predicted integrated level confirmed from the generated samples'
    %     own spectrum
    %   - the planned-end ramp lands on the planned sample count across segments
    %
    % Every statistical tolerance is a stated number of standard deviations of
    % the estimator, with fixed seeds, so a run is deterministic. For noise of
    % noise-equivalent bandwidth B over T seconds the estimator of the rms has
    % relative standard deviation 1/(2*sqrt(B*T)); the effective number of
    % independent samples is 2*B*T. The limits (10 V, crest margin 6) are TEST
    % VALUES.
    %
    % Run from the repository root:
    %   addpath(pwd); results = runtests('tests');
    % See tests/README.md.

    properties (Constant)
        Fs = 48000
        LongSeconds = 60
        Block = 1024
    end

    properties (Access = private)
        Long   % one 60 s stream, 1-8 kHz, shared by the statistical tests
    end

    methods (TestClassSetup)
        function addPathsAndBuildLongStream(testCase)
            root = fileparts(fileparts(mfilename('fullpath')));
            testCase.applyFixture(matlab.unittest.fixtures.PathFixture(root));

            cal  = flat_calibration_();
            stim = make_noise_(cal, 'HighPass', 1000, 'LowPass', 8000);
            gen  = open_(stim, BlockLength = testCase.Block, Seed = 20261214, RampOn = 0, RampOff = 0);
            gen.begin_segment("start");
            nb = ceil(testCase.LongSeconds * testCase.Fs / testCase.Block);
            y  = fill_(gen, nb);
            testCase.Long = struct('y', y, 'gen', gen, 'plan', gen.Plan, 'stim', stim, 'cal', cal);
        end
    end

    % ------------------------------------------------------------------ %
    methods (Test)

        function blocksEqualFftfiltOfTheConcatenatedWhiteInput(testCase)
            % The stream is overlap-save of one cascade over one white input:
            % delivered sample i of segment 1 is fftfilt(h, white)(P*B + i + 1),
            % times the gain, once the L-1 start-up samples are behind it (the
            % P pre-roll blocks hold them). The white input is rebuilt here
            % from the contract: Threefry4x64_20, Inversion, Substream =
            % s*2^28 + j + 1. fftfilt and the stream's FFT differ by rounding
            % only (about 1e-15 relative to 0.2 V); 1e-11 V is a wide bound.
            B = 512;
            M = 40;
            for withEq = [false true]
                cal = flat_calibration_();
                if withEq
                    cal.Engine.design_filter("tone", SampleRate = testCase.Fs, ShowResponse = false, ...
                        NumCoefficients = 129);
                    testCase.assertNotEmpty(cal.CalibrationData.filter);
                end
                stim = make_noise_(cal, 'HighPass', 1000, 'LowPass', 8000);
                gen = open_(stim, BlockLength = B, Seed = 17, RampOn = 0, RampOff = 0);
                gen.begin_segment("start");
                y = fill_(gen, M);

                h = conv(stim.band_filter_taps(), 1);
                if withEq, h = conv(h(:), double(tf(cal.CalibrationData.filter))); end
                h = h(:);
                testCase.verifyEqual(gen.Cascade, h, 'AbsTol', 1e-15);
                testCase.verifyEqual(gen.Plan.CascadeLength, numel(h));
                P = ceil((numel(h) - 1) / B);
                testCase.verifyEqual(gen.PreRollBlocks, P);
                testCase.assertGreaterThan(P, 1);

                rs = RandStream('Threefry4x64_20', 'Seed', 17, 'NormalTransform', 'Inversion');
                white = zeros((P + M) * B, 1);
                for j = 0:P + M - 1
                    rs.Substream = 1 * 2^28 + j + 1;
                    white(j * B + (1:B)) = randn(rs, B, 1);
                end
                ref = fftfilt(h, white);
                expected = gen.Gain * ref(P * B + (1:M * B)).';
                testCase.verifyEqual(y, expected, 'AbsTol', 1e-11, sprintf('equalizer %d', withEq));
            end
        end

        function noPeriodicityAtTheBlockLength(testCase)
            % The normalized autocorrelation at lags of one, two and three
            % blocks (and two others) stays inside five standard deviations
            % of the chance level, sqrt((1 + 2*sum rho^2)/N) with rho the
            % stream's own autocorrelation up to the filter length. A stream
            % that repeats its block would have r(B) = 1.
            x = testCase.Long.y(:);
            r = acf_(x, 8 * testCase.Block);
            N = numel(x);
            K = 3000;
            bound = 5 * sqrt((1 + 2 * sum(r(2:K + 1) .^ 2)) / N);
            B = testCase.Block;
            lags = [B, 2*B, 3*B, 4096, 8192];
            for k = lags
                testCase.verifyLessThan(abs(r(k + 1)), bound, sprintf('lag %d', k));
            end
            % The same check on a repeated block finds it at once.
            rep = repmat(x(1:B).', 1, 50).';
            rr = acf_(rep, 2 * B);
            testCase.verifyGreaterThan(rr(B + 1), 0.9);
        end

        function seamsCarryNoExtraEnergyOrOutliers(testCase)
            % The first difference across each block seam against the first
            % difference everywhere else: the rms ratio is 1 to within five
            % standard deviations (1/sqrt(2*n) for n independent seam
            % differences, which are a block apart and so independent), and
            % no seam difference reaches 5.5 interior standard deviations.
            y = testCase.Long.y(:);
            B = testCase.Block;
            d = diff(y);                              % d(k) = y(k+1) - y(k)
            seamIdx = B:B:numel(y) - 1;               % across the boundary after sample k*B
            isSeam = false(size(d));  isSeam(seamIdx) = true;
            sd = sqrt(mean(d(~isSeam) .^ 2));
            ratio = sqrt(mean(d(isSeam) .^ 2)) / sd;
            n = numel(seamIdx);
            testCase.verifyEqual(ratio, 1, 'AbsTol', 5 / sqrt(2 * n));
            testCase.verifyLessThan(max(abs(d(isSeam))), 5.5 * sd);
            % And the seam differences are as Gaussian as the rest: the
            % fraction beyond 3 sd is that of the interior to within five
            % binomial standard deviations.
            pin = mean(abs(d(~isSeam)) > 3 * sd);
            pse = mean(abs(d(isSeam)) > 3 * sd);
            testCase.verifyLessThan(abs(pse - pin), 5 * sqrt(pin * (1 - pin) / n));
        end

        function windowedRmsIsStableWithNoTrend(testCase)
            % One-second windows: each within five standard deviations of
            % g*sigma_y, and the first third and last third of the stream
            % agree to within five standard errors of their difference.
            y = testCase.Long.y(:);
            plan = testCase.Long.plan;
            win = testCase.Fs;
            nw = floor(numel(y) / win);
            w = sqrt(mean(reshape(y(1:nw * win), win, nw) .^ 2, 1));
            sigmaRel = 1 / (2 * sqrt(plan.Validation.NoiseBandwidthHz * 1));
            testCase.verifyLessThan(max(abs(w / plan.VrmsOut - 1)), 5 * sigmaRel);
            k = floor(nw / 3);
            diffRel = mean(w(1:k)) / mean(w(end-k+1:end)) - 1;
            testCase.verifyLessThan(abs(diffRel), 5 * sigmaRel * sqrt(2 / k));
        end

        function noFadeInAtTheStartOfASegment(testCase)
            % The pre-roll gives sample 0 a full filter history. A filter
            % started from rest would ramp up over its own 37 ms; the first
            % 1024 samples (21 ms) are at full level to within five standard
            % deviations (about 20 %), where a start from rest would be ~50 %.
            y = testCase.Long.y(1:1024);
            plan = testCase.Long.plan;
            sigmaRel = 1 / (2 * sqrt(plan.Validation.NoiseBandwidthHz * 1024 / testCase.Fs));
            testCase.verifyEqual(sqrt(mean(y .^ 2)) / plan.VrmsOut, 1, 'AbsTol', 5 * sigmaRel);
            % A resumed segment starts the same way.
            gen = open_(testCase.Long.stim, BlockLength = 1024, Seed = 3, RampOn = 0, RampOff = 0);
            gen.begin_segment("start");  gen.next_block();  gen.end_segment(0, "pause");
            gen.begin_segment("resume");
            r = gen.next_block();
            testCase.verifyEqual(sqrt(mean(r .^ 2)) / plan.VrmsOut, 1, 'AbsTol', 5 * sigmaRel);
        end

        function amplitudeDistributionIsGaussian(testCase)
            % Skewness 0 and kurtosis 3. For N_eff = 2*B*T = 8e5 independent-
            % equivalent samples the standard deviations are sqrt(6/N_eff) =
            % 0.0027 and sqrt(24/N_eff) = 0.0055; correlation between
            % neighbouring samples inflates them somewhat, so the bounds are
            % 0.025 and 0.04 (about nine and seven of the white-case values).
            [sk, ku] = moments_(testCase.Long.y);
            testCase.verifyEqual(sk, 0, 'AbsTol', 0.025);
            testCase.verifyEqual(ku, 3, 'AbsTol', 0.04);
        end

        function clippedCountAgreesWithTheGaussianTail(testCase)
            % A limit at 3 rms (crest margin 3 passes the open check). The
            % expected fraction of samples at or beyond it is erfc(3/sqrt(2)),
            % 2.7e-3; exceedances of a correlated process arrive a few at a
            % time, so the count is tested to 10 %, several times its
            % standard deviation (about 1.5 %).
            cal = flat_calibration_();
            stim = make_noise_(cal, 'HighPass', 1000, 'LowPass', 8000);
            free = open_(stim, Limits = stimgen.stream.OutputLimits(1e3, 6));
            vrms = free.Plan.VrmsOut;
            gen = open_(stim, BlockLength = 4096, Seed = 77, RampOn = 0, RampOff = 0, ...
                Limits = stimgen.stream.OutputLimits(3 * vrms, 3));
            gen.begin_segment("start");
            nb = ceil(30 * testCase.Fs / 4096);
            fill_(gen, nb);
            N = nb * 4096;
            expected = N * erfc(3 / sqrt(2));
            testCase.verifyEqual(gen.ClippedSamples, expected, 'RelTol', 0.10);
            perHour = gen.ClippedSamples / (N / testCase.Fs) * 3600;
            testCase.verifyEqual(perHour, gen.Plan.ExpectedClippedPerHour, 'RelTol', 0.10);
            testCase.verifyEqual(gen.PeakSeen, 3 * vrms);
        end

        function sigmaYAgainstParsevalAndTheTaps(testCase)
            plan = testCase.Long.plan;
            h = testCase.Long.gen.Cascade;
            testCase.verifyEqual(plan.SigmaY, norm(h), 'RelTol', 1e-14);
            % Independent Parseval: integrate (2/Fs)|H(f)|^2 over 0..Fs/2 on a
            % dense grid (freqz on a power-of-two grid is exact for a filter
            % shorter than the grid, so only the trapezoid's rounding remains).
            Nf = 2^16;
            f = (0:Nf / 2) * testCase.Fs / Nf;
            H = freqz(h, 1, f, testCase.Fs);
            parseval = sqrt(trapz(f, (2 / testCase.Fs) * abs(H) .^ 2));
            testCase.verifyEqual(parseval, plan.SigmaY, 'RelTol', 1e-8);
            testCase.verifyEqual(plan.Validation.SigmaYParseval, plan.SigmaY, 'RelTol', 1e-9);
            % And the ideal brick-wall band power (no equalizer here): the
            % design note measured 0.39913 against 0.39936 for the default band.
            testCase.verifyEqual(plan.Validation.BandPowerRatio, 1, 'AbsTol', 0.005);
            testCase.verifyEqual(plan.SigmaY ^ 2, (8000 - 1000) / (testCase.Fs / 2), 'RelTol', 0.005);
        end

        function streamRmsIsGainTimesSigmaY(testCase)
            % 60 s of a 7 kHz band: relative standard deviation of the rms
            % estimate 1/(2*sqrt(B*T)) = 0.08 %; the bound is five of them.
            y = testCase.Long.y;
            plan = testCase.Long.plan;
            T = numel(y) / testCase.Fs;
            tol = 5 / (2 * sqrt(plan.Validation.NoiseBandwidthHz * T));
            testCase.verifyEqual(sqrt(mean(y .^ 2)) / (plan.Gain * plan.SigmaY), 1, 'AbsTol', tol);
            testCase.verifyEqual(plan.VrmsOut, plan.Gain * plan.SigmaY, 'RelTol', 1e-14);
            % The noise-equivalent bandwidth is the band's: 7 kHz.
            testCase.verifyEqual(plan.Validation.NoiseBandwidthHz, 7000, 'RelTol', 0.02);
        end

        function preflightMeasuresWhatThePlanPromises(testCase)
            cal = flat_calibration_();
            stim = make_noise_(cal, 'HighPass', 1000, 'LowPass', 8000);
            gen = open_(stim, BlockLength = 4096, Seed = 8, PreflightSeconds = 10);
            pf = gen.Plan.Validation.Preflight;
            testCase.verifyLessThan(abs(pf.RelativeError), pf.ToleranceRel);
            testCase.verifyLessThan(pf.ToleranceRel, 0.01);         % 4 x 0.19 % at 10 s
            % N_eff = 2*7000*10 = 1.4e5: sd(skew) 0.0065, sd(kurtosis) 0.013.
            testCase.verifyEqual(pf.Skewness, 0, 'AbsTol', 0.04);
            testCase.verifyEqual(pf.Kurtosis, 3, 'AbsTol', 0.08);
            testCase.verifyGreaterThan(pf.PeakOverRms, 3.5);
            testCase.verifyLessThan(pf.PeakOverRms, 6);
        end

        function anchoredStreamMatchesTheOneShotTarget(testCase)
            % One-shot Noise scales its record to rms V0*LutRmsPerVolt, V0 the
            % tone voltage at ReferenceFrequency; the anchored stream's
            % g*sigma_y is that number exactly, with and without an
            % equalizer, and 20 s of it measures to within five standard
            % deviations.
            for withEq = [false true]
                cal = flat_calibration_();
                if withEq
                    cal.Engine.design_filter("tone", SampleRate = testCase.Fs, ShowResponse = false, ...
                        NumCoefficients = 129);
                end
                stim = make_noise_(cal, 'HighPass', 1000, 'LowPass', 8000, ...
                    'Duration', 1, 'ApplyWindow', false);
                stim.update_signal();
                oneShot = sqrt(mean(stim.Signal .^ 2));
                gen = open_(stim, LevelModel = "anchored", BlockLength = 4096, Seed = 9, RampOn = 0, RampOff = 0);
                plan = gen.Plan;
                testCase.verifyEqual(plan.Gain * plan.SigmaY, oneShot, 'RelTol', 1e-9);
                testCase.verifyEqual(plan.PredictedSplAnchored, 60);
                gen.begin_segment("start");
                y = fill_(gen, ceil(20 * testCase.Fs / 4096));
                tol = 5 / (2 * sqrt(plan.Validation.NoiseBandwidthHz * numel(y) / testCase.Fs));
                testCase.verifyEqual(sqrt(mean(y .^ 2)) / oneShot, 1, 'AbsTol', tol, sprintf('equalizer %d', withEq));
            end
        end

        function integratedEqualsAnchoredOnAFlatTable(testCase)
            % Flat required voltage and flat cascade: the two gains agree.
            cal = flat_calibration_();
            stim = make_noise_(cal, 'HighPass', 1000, 'LowPass', 8000);
            a = open_(stim, LevelModel = "anchored");
            i = open_(stim, LevelModel = "integrated");
            testCase.verifyEqual(i.Plan.LevelModelDifferenceDb, 0, 'AbsTol', 0.01);
            testCase.verifyEqual(i.Gain, a.Gain, 'RelTol', 1e-3);
            testCase.verifyEqual(i.Plan.PredictedSplAnchored, 60, 'AbsTol', 0.01);
            testCase.verifyEqual(a.Plan.PredictedSplIntegrated, 60, 'AbsTol', 0.01);
            testCase.verifyEqual(i.Plan.LevelModel, "integrated");
            testCase.verifyEqual(i.Plan.LevelBasis, "predicted:integrated");
            testCase.verifyEqual(a.Plan.LevelBasis, "predicted:anchored");
            % The default is the laboratory's decision: integrated.
            d = open_(stim);
            testCase.verifyEqual(d.Plan.LevelModel, "integrated");
        end

        function integratedDiffersFromAnchoredOnATiltedTable(testCase)
            % Required tone voltage V(f) = 0.1*sqrt(f/1000) V at 70 dB (the
            % speaker needs less drive at low frequencies). For an ideal band
            % [f1 f2], the gains of design note 3.2 give in closed form
            %   g_i/g_a = sqrt((f2 - f1) / (1000*ln(f2/f1)))
            % (the 0.1 V and the level cancel), here 500-8000 Hz: 4.32 dB.
            % The Kaiser band filter and the table's makima interpolation
            % differ from that ideal by far less than the 0.05 dB allowed.
            cal = tilted_calibration_();
            stim = make_noise_(cal, 'HighPass', 500, 'LowPass', 8000);
            f1 = 500; f2 = 8000;
            expected = 10 * log10((f2 - f1) / (1000 * log(f2 / f1)));
            a = open_(stim, LevelModel = "anchored",   BlockLength = 4096, Seed = 5);
            i = open_(stim, LevelModel = "integrated", BlockLength = 4096, Seed = 5);
            fprintf('STREAMLEVEL tilted table: LevelModelDifferenceDb = %.4f dB (closed form %.4f dB)\n', ...
                i.Plan.LevelModelDifferenceDb, expected);
            testCase.verifyEqual(i.Plan.LevelModelDifferenceDb, expected, 'AbsTol', 0.05);
            testCase.verifyEqual(a.Plan.LevelModelDifferenceDb, i.Plan.LevelModelDifferenceDb, 'AbsTol', 1e-12);
            testCase.verifyEqual(20 * log10(i.Gain / a.Gain), i.Plan.LevelModelDifferenceDb, 'AbsTol', 1e-9);
            % What each chosen gain predicts under the other model.
            testCase.verifyEqual(i.Plan.PredictedSplIntegrated, 60, 'AbsTol', 1e-9);
            testCase.verifyEqual(i.Plan.PredictedSplAnchored, 60 + expected, 'AbsTol', 0.05);
            testCase.verifyEqual(a.Plan.PredictedSplAnchored, 60, 'AbsTol', 1e-9);
            testCase.verifyEqual(a.Plan.PredictedSplIntegrated, 60 - expected, 'AbsTol', 0.05);
            testCase.verifyEqual(a.Plan.LevelModel, "anchored");

            % The prediction, checked against the generated samples' own
            % spectrum: integrating 2*S_v(f)/V_t(f)^2 over the stream's
            % pwelch estimate gives the level the plan says it predicts.
            for g = [a, i]
                g.begin_segment("start");
                y = fill_(g, ceil(20 * testCase.Fs / 4096));
                measured = predicted_level_(y, testCase.Fs, cal, 60);
                testCase.verifyEqual(measured, g.Plan.PredictedSplIntegrated, 'AbsTol', 0.1, ...
                    char(g.Plan.LevelModel));
            end
        end

        function integratedLevelHoldsWithAnEqualizerOnATiltedTable(testCase)
            % The same spectral check with the speaker's equalizer in the
            % cascade (designed from the tilted table): the cascade is longer,
            % the gain is the integral over its response, the prediction
            % still matches the samples.
            cal = tilted_calibration_();
            cal.Engine.design_filter("tone", SampleRate = testCase.Fs, ShowResponse = false, ...
                NumCoefficients = 257);
            stim = make_noise_(cal, 'HighPass', 500, 'LowPass', 8000);
            g = open_(stim, BlockLength = 4096, Seed = 6);
            testCase.verifyEqual(g.Plan.CascadeLength, numel(stim.band_filter_taps()) + 256);
            g.begin_segment("start");
            y = fill_(g, ceil(20 * testCase.Fs / 4096));
            measured = predicted_level_(y, testCase.Fs, cal, 60);
            fprintf('STREAMLEVEL tilted table with equalizer: integrated model, predicted-from-samples %.3f dB (asked 60)\n', ...
                measured);
            testCase.verifyEqual(measured, 60, 'AbsTol', 0.1);
            testCase.verifyEqual(g.Plan.PredictedSplIntegrated, 60, 'AbsTol', 1e-9);
        end

        function plannedEndRampLandsOnThePlannedCountForNoise(testCase)
            % 20000 samples planned, 480-sample ramps; segment 1 generates
            % three blocks and the output takes 5000; the resume asks for the
            % 15000 that are left. The ramped waveform is the unramped one
            % (same seed, same segments) times the window: onset at 0 and at
            % 5000, planned-end ramp over the last 480, final sample 0.
            cal = flat_calibration_();
            stim = make_noise_(cal, 'HighPass', 1000, 'LowPass', 8000);
            run = @(ramp) planned_run_(stim, ramp);
            plain = run(0);
            ramped = run(0.01);
            testCase.verifyEqual(numel(ramped), 20000);
            testCase.verifyEqual(numel(plain), 20000);
            w = hann(960).';
            ref = plain;
            ref(1:480)          = ref(1:480) .* w(1:480);
            ref(5001:5480)      = ref(5001:5480) .* w(1:480);
            ref(end-479:end)    = ref(end-479:end) .* w(481:960);
            testCase.verifyEqual(ramped, ref, 'AbsTol', 1e-15);
            testCase.verifyEqual(ramped(1), 0);
            testCase.verifyEqual(ramped(5001), 0);
            testCase.verifyEqual(ramped(end), 0, 'AbsTol', 1e-15);
            testCase.verifyGreaterThan(abs(plain(end)), 0);        % the zero is the ramp's
        end

    end
end


% ====================================================================== %

function cal = flat_calibration_()
% Offline calibration whose tone table is 1 V for 70 dB at every frequency
% (the LUT voltage is a sine's peak), on a 50 mV/Pa microphone.
cal = calibration_from_voltage_(@(f) ones(size(f)));
end


function cal = tilted_calibration_()
% A speaker that needs 0.1*sqrt(f/1000) V peak for 70 dB at f: a synthetic
% table, not a measurement.
cal = calibration_from_voltage_(@(f) 0.1 * sqrt(f / 1000));
end


function cal = calibration_from_voltage_(vfun)
f = (50 * 2 .^ (0:0.25:8.5)).';                      % 50 Hz .. ~18 kHz
t = struct('frequency', f, ...
           'measurement', 0.05 * 20e-6 * 10^(70/20) * ones(size(f)), ...
           'spl_db', 70 * ones(size(f)), ...
           'voltage', vfun(f), ...
           'normative_db', 70);
calData = struct('tone', t, 'swept_sine', t, 'filter', [], 'filterGrpDelay', 0);
s = struct('version', 3, 'CalibrationData', calData, 'NormativeValue', 70, ...
           'MicSensitivity', 0.05, 'ReferenceFrequency', 1000, ...
           'ExcitationVoltage', 1);
cal = stimgen.StimCalibration.loadobj(s);
end


function s = make_noise_(cal, varargin)
s = stimgen.Noise('Fs', 48000, 'Duration', 0.1, 'SoundLevel', 60, varargin{:});
s.Calibration = cal;
s.ApplyCalibration = true;
end


function gen = open_(stim, varargin)
% open_block_generator with TEST limits (10 V, crest margin 6), no preflight
% and no speed benchmark unless asked: a test depends on neither the clock
% nor a 10 s generation.
o = struct('Limits', stimgen.stream.OutputLimits(10, 6), 'PreflightSeconds', 0, 'SpeedCheck', false);
for k = 1:2:numel(varargin)
    o.(varargin{k}) = varargin{k + 1};
end
c = [fieldnames(o), struct2cell(o)].';
gen = stim.open_block_generator(c{:});
end


function y = fill_(gen, nBlocks)
% nBlocks successive blocks of the open segment as one preallocated row.
B = gen.BlockLength;
y = zeros(1, nBlocks * B);
for k = 1:nBlocks
    y((k - 1) * B + (1:B)) = gen.next_block();
end
end


function y = planned_run_(stim, rampSeconds)
% The two-segment planned run of plannedEndRampLandsOnThePlannedCountForNoise,
% returning the delivered waveform (segment 1's first 5000, then segment 2).
gen = open_(stim, BlockLength = 2048, Seed = 12, PlannedSamples = 20000, ...
    RampOn = rampSeconds, RampOff = rampSeconds);
gen.begin_segment("start");
y1 = fill_(gen, 3);
gen.end_segment(5000, "pause");
gen.begin_segment("resume", Remaining = 15000);
y2 = [];
while true
    [b, info] = gen.next_block();
    y2 = [y2, b]; %#ok<AGROW>
    if info.Last, break; end
end
y = [y1(1:5000), y2];
end


function r = acf_(x, maxLag)
% Normalized autocorrelation r(1) = 1 at lag 0, to maxLag, by FFT.
x = x(:) - mean(x);
nfft = 2 ^ nextpow2(2 * numel(x));
c = ifft(abs(fft(x, nfft)) .^ 2, 'symmetric');
r = c(1:maxLag + 1) / c(1);
end


function [sk, ku] = moments_(x)
x = x(:) - mean(x);
m2 = mean(x .^ 2);
sk = mean(x .^ 3) / m2 ^ 1.5;
ku = mean(x .^ 4) / m2 ^ 2;
end


function level = predicted_level_(y, fs, cal, askedLevel)
% The level the calibration predicts for the waveform y (volts): the stream's
% own pwelch spectrum S_v(f) (V^2/Hz, one-sided) integrated as 2*S_v/V_t^2
% over the band the table covers, V_t(f) the tone voltage that gives the
% asked level at f (design note 3.2). Resolution 11.7 Hz.
[S, f] = pwelch(y(:), hann(4096), 2048, 4096, fs);
use = f >= 50 & f <= 18000;
Vt = cal.compute_adjusted_voltage("tone", f(use), askedLevel);
level = askedLevel + 10 * log10(2 * trapz(f(use), S(use) ./ Vt(:) .^ 2));
end
