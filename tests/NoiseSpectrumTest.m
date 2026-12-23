classdef NoiseSpectrumTest < matlab.unittest.TestCase
    % The kind of noise stimgen.Noise draws: Spectrum (white, pink, brown,
    % blue, violet, custom slope), Distribution (gaussian, uniform) and IRN
    % (iterated rippled noise), in Noise, the classes built on it and
    % ContinuousNoise. Prints NOISESPECTRUM lines with the measured slopes.

    properties (Constant)
        Fs = 48000
    end

    methods (TestClassSetup)
        function addPaths(testCase)
            root = fileparts(fileparts(mfilename('fullpath')));
            testCase.applyFixture(matlab.unittest.fixtures.PathFixture(root));
        end
    end

    methods (Test)
        function defaultIsTheNoiseItAlwaysWas(testCase)
            % White and Gaussian by default, draw for draw: the same seed
            % gives randn through the band-pass with its start-up dropped,
            % which is all this class did before it had these settings.
            n = noise_(testCase, 11, 'Duration', 0.25);
            testCase.verifyEqual(n.Spectrum, "white");
            testCase.verifyEqual(n.Distribution, "gaussian");
            testCase.verifyEqual(n.IRNIterations, 0);
            testCase.verifyTrue(n.has_default_spectrum());

            b  = n.FilterCoefficients;
            nb = numel(b);
            N  = round(0.25 * testCase.Fs);
            x  = randn(RandStream('mt19937ar', 'Seed', 11), N + nb - 1, 1);
            y  = fftfilt(b, x);
            y  = y(nb:end).';
            testCase.verifyEqual(n.Signal, y ./ sqrt(mean(y .^ 2)), 'AbsTol', 1e-12);
        end

        function gainIsTheSlopeInsideTheBandAndFlatOutside(testCase)
            band  = [500 16000];
            shape = shape_(-3, 0, 0.004, 1);
            g = @(f) 20 * log10(abs(stimgen.Noise.spectral_gain(f, shape, band)));
            testCase.verifyEqual(g(4000) - g(2000), -3, 'AbsTol', 1e-9);
            testCase.verifyEqual(g(8000) - g(1000), -9, 'AbsTol', 1e-9);
            % Referenced to the band's geometric centre.
            testCase.verifyEqual(g(sqrt(500 * 16000)), 0, 'AbsTol', 1e-9);
            % Held at the edge values outside the band, DC included.
            testCase.verifyEqual(g([0 10 250]), g(500) * [1 1 1], 'AbsTol', 1e-9);
            testCase.verifyEqual(g(23000), g(16000), 'AbsTol', 1e-9);

            % The IRN network: (1+g)^n on the harmonics of 1/delay, (1-g)^n
            % midway between them.
            shape = shape_(0, 3, 0.004, 0.5);
            G = abs(stimgen.Noise.spectral_gain([250 500 1000 125 375], shape, band));
            testCase.verifyEqual(G(1:3), 1.5 ^ 3 * [1 1 1], 'RelTol', 1e-9);
            testCase.verifyEqual(G(4:5), 0.5 ^ 3 * [1 1], 'RelTol', 1e-9);
        end

        function eachColourHasItsSlope(testCase)
            names  = ["white", "pink", "brown", "blue", "violet"];
            slopes = [0 -1 -2 1 2] * 10 * log10(2);
            for k = 1:numel(names)
                n = noise_(testCase, 3, 'Spectrum', names(k));
                got = psd_slope_(n.Signal, testCase.Fs);
                fprintf('NOISESPECTRUM %-6s slope %+.2f dB/octave (expected %+.2f)\n', ...
                    names(k), got, slopes(k));
                testCase.verifyEqual(got, slopes(k), 'AbsTol', 0.35, names(k));
                % Length and normalization are untouched by the colour.
                testCase.verifyNumElements(n.Signal, n.N);
                testCase.verifyEqual(sqrt(mean(n.Signal .^ 2)), 1, 'RelTol', 1e-9);
                testCase.verifyEqual(n.has_default_spectrum(), names(k) == "white");
            end

            n = noise_(testCase, 3, 'Spectrum', "custom", 'SpectralSlope', -4.5);
            testCase.verifyEqual(psd_slope_(n.Signal, testCase.Fs), -4.5, 'AbsTol', 0.35);
            % SpectralSlope is read only by the custom spectrum.
            n = noise_(testCase, 3, 'Spectrum', "white", 'SpectralSlope', -4.5);
            testCase.verifyEqual(psd_slope_(n.Signal, testCase.Fs), 0, 'AbsTol', 0.35);
            testCase.verifyTrue(n.has_default_spectrum());
        end

        function speechShapedIsTheSimplifiedLtass(testCase)
            % Flat to 500 Hz and -9 dB/octave above: the stated
            % approximation, not a published table.
            testCase.verifyEqual(stimgen.Noise.LtassCornerHz, 500);
            testCase.verifyEqual(stimgen.Noise.LtassSlopeDbPerOctave, -9);
            shape = shape_(0, 0, 0.004, 1);
            shape.Curve = "ltass";
            g = @(f) 20 * log10(abs(stimgen.Noise.spectral_gain(f, shape, [100 16000])));
            testCase.verifyEqual(g([125 250 500]), g(500) * [1 1 1], 'AbsTol', 1e-9);
            testCase.verifyEqual(g([1000 2000 8000]) - g(500), [-9 -18 -36], 'AbsTol', 1e-9);

            n = noise_(testCase, 6, 'HighPass', 100, 'Spectrum', "ltass");
            lv = @(fc) band_level_(n.Signal, testCase.Fs, fc);
            testCase.verifyEqual(lv(400) - lv(200), 0, 'AbsTol', 1.5);
            testCase.verifyEqual(lv(4000) - lv(1000), -18, 'AbsTol', 1.5);
            testCase.verifyEqual(lv(8000) - lv(1000), -27, 'AbsTol', 1.5);
            testCase.verifyFalse(n.has_default_spectrum());
            rec = n.generation_record();
            testCase.verifyEqual(rec.Noise.Spectrum, "ltass");
            testCase.verifyEqual(rec.Noise.Curve, "ltass");
            fprintf('NOISESPECTRUM ltass  %+.1f dB from 1 to 4 kHz (expected -18.0), %+.1f dB from 200 to 400 Hz (expected 0)\n', ...
                lv(4000) - lv(1000), lv(400) - lv(200));
        end

        function tableSpectrumFollowsItsPoints(testCase)
            tmp = testCase.applyFixture(matlab.unittest.fixtures.TemporaryFolderFixture);
            f  = [16000 200 1000 4000];             % given out of order
            dB = [-30 0 -10 -10];

            n = noise_(testCase, 8);
            n.RandomStream = RandStream('mt19937ar', 'Seed', 8);
            n.set_spectrum_table(f, dB);
            testCase.verifyEqual(n.Spectrum, "table");
            testCase.verifyEqual(n.SpectrumTable.Frequency, [200 1000 4000 16000]);
            testCase.verifyEqual(n.SpectrumTable.LevelDb, [0 -10 -10 -30]);

            % Straight lines in dB against log frequency, held at the ends.
            shape = shape_(0, 0, 0.004, 1);
            shape.Curve = "table";
            shape.Table = n.SpectrumTable;
            g = @(q) 20 * log10(abs(stimgen.Noise.spectral_gain(q, shape, [100 20000])));
            testCase.verifyEqual(g([100 200 1000 2000 4000 8000 16000 20000]), ...
                [0 0 -10 -10 -10 -20 -30 -30], 'AbsTol', 1e-9);

            lv = @(fc) band_level_(n.Signal, testCase.Fs, fc);
            testCase.verifyEqual(lv(2000) - lv(250), -10 + 10 * log2(250 / 200) / log2(5), 'AbsTol', 1.5);
            testCase.verifyEqual(lv(8000) - lv(2000), -10, 'AbsTol', 1.5);
            testCase.verifyEqual(sqrt(mean(n.Signal .^ 2)), 1, 'RelTol', 1e-9);

            % Recorded, saved and restored with the stimulus.
            rec = n.generation_record();
            testCase.verifyEqual(rec.Noise.Table.LevelDb, [0 -10 -10 -30]);
            back = stimgen.StimType.fromStruct(n.toStruct());
            testCase.verifyEqual(back.Spectrum, "table");
            testCase.verifyEqual(back.SpectrumTable, n.SpectrumTable);
            % It is one setting, not a variant axis of eight values.
            testCase.verifyEqual(n.get_variant_info().NumCombinations, 1);

            % From a file, with a header line.
            ffn = fullfile(tmp.Folder, 'spectrum.csv');
            fid = fopen(ffn, 'w');
            fprintf(fid, 'Hz,dB\n250,0\n1000,-6\n8000,-24\n');
            fclose(fid);
            m = noise_(testCase, 8, 'Duration', 0.2);
            m.load_spectrum_table(ffn);
            testCase.verifyEqual(m.Spectrum, "table");
            testCase.verifyEqual(m.SpectrumTable.Frequency, [250 1000 8000]);
            testCase.verifyEqual(m.SpectrumTable.LevelDb, [0 -6 -24]);

            % The panel offers the loader whatever Spectrum is. It used to
            % appear only once "table" was selected, and selecting "table"
            % with no table is rolled back, so it could never be reached.
            pm = m.get_prop_meta();
            testCase.verifyEqual(pm.LoadSpectrumTable.widget, 'button');
            testCase.verifyTrue(ismethod(m, pm.LoadSpectrumTable.callback));
            testCase.verifySubstring(pm.LoadSpectrumTable.text, '3 points');
            m.Spectrum = "pink";
            testCase.verifyTrue(isfield(m.get_prop_meta(), 'LoadSpectrumTable'));

            % Bad tables are refused; asking for a table that is not there
            % is an error, not white noise.
            testCase.verifyError(@() n.set_spectrum_table(1000, 0), 'stimgen:Noise:BadSpectrumTable');
            testCase.verifyError(@() n.set_spectrum_table([1000 1000], [0 -3]), ...
                'stimgen:Noise:BadSpectrumTable');
            testCase.verifyError(@() n.set_spectrum_table([0 1000], [0 -3]), ...
                'stimgen:Noise:BadSpectrumTable');
            e = stimgen.Noise('Fs', testCase.Fs, 'ApplyCalibration', false);
            e.hold_updates(true);
            e.Spectrum = "table";
            e.hold_updates(false);
            testCase.verifyError(@() e.update_signal(), 'stimgen:Noise:NoSpectrumTable');

            % Third-octave band levels to spectrum levels: a flat spectrum's
            % band levels rise 10*log10(2) dB per octave.
            sl = stimgen.Noise.band_to_spectrum_level([1000 2000 4000], [60 60 60] + [0 1 2] * 10 * log10(2));
            testCase.verifyEqual(diff(sl), [0 0], 'AbsTol', 1e-9);
            testCase.verifyEqual(sl(1), 60 - 10 * log10(1000 * (2 ^ (1/6) - 2 ^ (-1/6))), 'AbsTol', 1e-9);
        end

        function irnHasItsPitch(testCase)
            fs = testCase.Fs;
            d  = 0.004;                         % 192 samples: a 250 Hz pitch
            lag = round(d * fs);

            plain = noise_(testCase, 5);
            testCase.verifyLessThan(abs(acorr_(plain.Signal, lag)), 0.05);

            % n add-same iterations at gain 1 correlate n/(n+1) at the delay.
            for nIter = [1 4]
                r = noise_(testCase, 5, 'IRNIterations', nIter, 'IRNDelay', d, 'IRNGain', 1);
                testCase.verifyEqual(acorr_(r.Signal, lag), nIter / (nIter + 1), 'AbsTol', 0.05, ...
                    sprintf('%d iteration(s)', nIter));
                testCase.verifyNumElements(r.Signal, r.N);
                testCase.verifyEqual(sqrt(mean(r.Signal .^ 2)), 1, 'RelTol', 1e-9);
                testCase.verifyFalse(r.has_default_spectrum());
            end
            % A negative gain inverts the copy: anticorrelated at the delay.
            r = noise_(testCase, 5, 'IRNIterations', 1, 'IRNDelay', d, 'IRNGain', -1);
            testCase.verifyEqual(acorr_(r.Signal, lag), -0.5, 'AbsTol', 0.05);

            % A delay that is not a whole number of samples (4.01 ms is
            % 192.48) still peaks where it should.
            r = noise_(testCase, 5, 'IRNIterations', 4, 'IRNDelay', 0.00401, 'IRNGain', 1);
            testCase.verifyGreaterThan(acorr_(r.Signal, 192), 0.6);
            testCase.verifyGreaterThan(acorr_(r.Signal, 193), 0.6);

            % Zero gain or zero iterations is no network at all.
            r = noise_(testCase, 5, 'IRNIterations', 4, 'IRNGain', 0);
            testCase.verifyEqual(r.Signal, plain.Signal, 'AbsTol', 1e-12);
            testCase.verifyTrue(r.has_default_spectrum());

            % The start of the record has a full history: no fade-in.
            r = noise_(testCase, 5, 'IRNIterations', 8, 'IRNDelay', d, 'IRNGain', 1);
            head = sqrt(mean(r.Signal(1:4800) .^ 2));
            testCase.verifyEqual(head, 1, 'RelTol', 0.25);
        end

        function uniformShowsForAWideBand(testCase)
            wide = {'HighPass', 500, 'LowPass', 23000, 'Duration', 2};
            g = noise_(testCase, 9, wide{:});
            u = noise_(testCase, 9, wide{:}, 'Distribution', "uniform");
            kurt = @(y) mean(y .^ 4) / mean(y .^ 2) ^ 2;      % 3 Gaussian, 1.8 uniform
            testCase.verifyEqual(kurt(g.Signal), 3, 'AbsTol', 0.15);
            testCase.verifyLessThan(kurt(u.Signal), 2.5);
            testCase.verifyEqual(sqrt(mean(u.Signal .^ 2)), 1, 'RelTol', 1e-9);
            testCase.verifyFalse(u.has_default_spectrum());
            % Still white. (Fitted from 1 kHz: this band starts at 500 Hz, and
            % the default 400 Hz would reach into its stopband.)
            testCase.verifyEqual(psd_slope_(u.Signal, testCase.Fs, 1000), 0, 'AbsTol', 0.35);
        end

        function settingsAreVariantsRecordedAndSaved(testCase)
            n = noise_(testCase, 2, 'Duration', 0.2, 'Spectrum', "custom", ...
                'SpectralSlope', [-6 -3 0], 'IRNIterations', 2, 'IRNDelay', 0.005, 'IRNGain', 0.8);
            info = n.active_variant_values();
            testCase.verifyTrue(isfield(info, 'SpectralSlope'));

            rec = n.generation_record();
            testCase.verifyEqual(rec.Noise.Spectrum, "custom");
            testCase.verifyTrue(ismember(rec.Noise.SlopeDbPerOctave, [-6 -3 0]));
            testCase.verifyEqual(rec.Noise.Distribution, "gaussian");
            testCase.verifyEqual(rec.Noise.IRNIterations, 2);
            testCase.verifyEqual(rec.Noise.IRNDelay, 0.005);
            testCase.verifyEqual(rec.Noise.IRNGain, 0.8);
            testCase.verifyEqual(rec.Noise.HighPass, 200);
            pink = noise_(testCase, 2, 'Duration', 0.2, 'Spectrum', "pink");
            testCase.verifyEqual(pink.generation_record().Noise.SlopeDbPerOctave, ...
                -10 * log10(2), 'AbsTol', 1e-12);

            s = n.toStruct();
            back = stimgen.StimType.fromStruct(s);
            testCase.verifyEqual(back.Spectrum, "custom");
            testCase.verifyEqual(back.SpectralSlope, [-6 -3 0]);
            testCase.verifyEqual(back.IRNIterations, 2);
            testCase.verifyEqual(back.IRNDelay, 0.005);
            testCase.verifyEqual(back.IRNGain, 0.8);
            % A struct from before these settings existed loads as white.
            old = s;
            old.UserProperties = setdiff(string(old.UserProperties), ...
                stimgen.Noise.SpectrumProperties, 'stable');
            old = rmfield(old, cellstr(stimgen.Noise.SpectrumProperties));
            was = stimgen.StimType.fromStruct(old);
            testCase.verifyTrue(was.has_default_spectrum());

            % Bad values are refused where they are assigned.
            testCase.verifyError(@() noise_(testCase, 1, 'Spectrum', "green"), ?MException);
            testCase.verifyError(@() noise_(testCase, 1, 'IRNGain', 1.5), ?MException);
            testCase.verifyError(@() noise_(testCase, 1, 'IRNIterations', 1.5), ?MException);
            testCase.verifyError(@() noise_(testCase, 1, 'Distribution', "laplace"), ?MException);
        end

        function panelRowsFollowTheChoice(testCase)
            n = stimgen.Noise('Fs', testCase.Fs, 'ApplyCalibration', false);
            m = n.get_prop_meta();
            testCase.verifyTrue(all(isfield(m, {'Spectrum', 'Distribution', 'IRNIterations'})));
            testCase.verifyFalse(any(isfield(m, {'SpectralSlope', 'IRNDelay', 'IRNGain'})));
            testCase.verifyEqual(string(m.Spectrum.itemsData), ...
                ["white" "pink" "brown" "blue" "violet" "custom" "ltass" "table"]);
            % The loader is there before any table is: it is how one gets in.
            testCase.verifyTrue(isfield(m, 'LoadSpectrumTable'));
            testCase.verifySubstring(m.LoadSpectrumTable.text, '0 points');

            n.Spectrum = "custom";
            testCase.verifyTrue(isfield(n.get_prop_meta(), 'SpectralSlope'));
            n.IRNIterations = 4;
            m = n.get_prop_meta();
            testCase.verifyTrue(all(isfield(m, {'IRNDelay', 'IRNGain'})));
            % A time: seconds in the object, ms in the panel.
            testCase.verifyEqual(stimgen.StimType.display_scale(m, 'IRNDelay'), 1000);
            fn = fieldnames(m);
            for k = 1:numel(fn)
                testCase.verifyNotEmpty(m.(fn{k}).tooltip, fn{k});
            end
        end

        function modulatedNoiseInheritsIt(testCase)
            a = stimgen.AMnoise('Fs', testCase.Fs, 'Duration', 4, 'HighPass', 200, ...
                'LowPass', 16000, 'ApplyWindow', false, 'ApplyCalibration', false, ...
                'AMRate', 8, 'AMDepth', 0.5, 'Spectrum', "pink");
            a.update_signal();
            testCase.verifyEqual(psd_slope_(a.Signal, testCase.Fs), -10 * log10(2), 'AbsTol', 0.4);
            testCase.verifyEqual(a.generation_record().Noise.Spectrum, "pink");
            testCase.verifyTrue(ismember("Spectrum", a.UserProperties));
            back = stimgen.StimType.fromStruct(a.toStruct());
            testCase.verifyEqual(back.Spectrum, "pink");

            k = stimgen.AttackModNoise('Fs', testCase.Fs, 'ApplyCalibration', false, ...
                'IRNIterations', 2);
            k.update_signal();
            testCase.verifyTrue(ismember("IRNIterations", k.UserProperties));
            testCase.verifyNumElements(k.Signal, k.N);
        end

        function continuousNoiseIsColouredAcrossItsSeam(testCase)
            fs = testCase.Fs;
            c = stimgen.ContinuousNoise('Fs', fs, 'Duration', 1, 'HighPass', 200, ...
                'LowPass', 16000, 'ApplyCalibration', false, 'Spectrum', "pink");
            c.update_signal();
            % The loop's own bins carry the slope exactly.
            X = abs(fft(c.Signal));
            f = (0:numel(X) - 1) * fs / numel(X);
            in = f >= 400 & f <= 8000;
            p = polyfit(log2(f(in)), 20 * log10(X(in)), 1);
            testCase.verifyEqual(p(1), -10 * log10(2), 'AbsTol', 1e-6);
            testCase.verifyEqual(max(X(f < 199 | (f > 16001 & f < fs / 2))), 0, 'AbsTol', 1e-9);

            % IRN wraps around the block: the correlation at the delay is the
            % circular one, seam included.
            c = stimgen.ContinuousNoise('Fs', fs, 'Duration', 1, 'HighPass', 200, ...
                'LowPass', 16000, 'ApplyCalibration', false, ...
                'IRNIterations', 4, 'IRNDelay', 0.004, 'IRNGain', 1);
            c.update_signal();
            y = c.Signal;
            r = sum(y .* circshift(y, 192)) / sum(y .^ 2);
            testCase.verifyEqual(r, 0.8, 'AbsTol', 0.05);

            % Distribution is not offered: the spectrum is drawn, not samples.
            m = c.get_prop_meta();
            testCase.verifyFalse(isfield(m, 'Distribution'));
            testCase.verifyTrue(all(isfield(m, {'Spectrum', 'IRNIterations', 'IRNDelay'})));
            back = stimgen.StimType.fromStruct(c.toStruct());
            testCase.verifyEqual(back.IRNIterations, 4);
        end

        function calibratedNoiseKeepsItsColourAndLevel(testCase)
            % A flat table and no equalizer: the drive is the noise as drawn,
            % at the table's rms for the level asked.
            cal = flat_calibration_();
            n = noise_(testCase, 4, 'Spectrum', "brown", 'SoundLevel', 64);
            n.hold_updates(true);
            n.Calibration = cal;
            n.ApplyCalibration = true;
            n.RandomStream = RandStream('mt19937ar', 'Seed', 4);
            n.hold_updates(false);
            n.update_signal();
            want = 0.1 * 10 ^ ((64 - 70) / 20) * stimgen.calibration.Engine.LutRmsPerVolt;
            testCase.verifyEqual(sqrt(mean(n.Signal .^ 2)), want, 'RelTol', 1e-9);
            testCase.verifyEqual(psd_slope_(n.Signal, testCase.Fs), -20 * log10(2), 'AbsTol', 0.35);
        end

        function streamRefusesAnythingButWhiteGaussian(testCase)
            for args = {{'Spectrum', "pink"}, {'Spectrum', "ltass"}, {'Distribution', "uniform"}, ...
                        {'IRNIterations', 2}}
                % A calibrated noise, as a stream requires: what is left to
                % refuse is the kind of noise.
                n = noise_(testCase, 1, 'Duration', 0.1, args{1}{:});
                n.hold_updates(true);
                n.Calibration = flat_calibration_();
                n.ApplyCalibration = true;
                n.hold_updates(false);
                n.update_signal();
                % Opened as a stream is opened (limits supplied, no preflight):
                % the refusal is about the noise, not about a missing option.
                testCase.verifyError(@() n.open_block_generator( ...
                    'Limits', stimgen.stream.OutputLimits(10, 6), 'PreflightSeconds', 0, ...
                    'SpeedCheck', false), 'stimgen:stream:NotStreamable');
            end
            % The same noise left white and Gaussian opens.
            n = noise_(testCase, 1, 'Duration', 0.1);
            n.hold_updates(true);
            n.Calibration = flat_calibration_();
            n.ApplyCalibration = true;
            n.hold_updates(false);
            n.update_signal();
            gen = n.open_block_generator('Limits', stimgen.stream.OutputLimits(10, 6), ...
                'PreflightSeconds', 0, 'SpeedCheck', false);
            testCase.verifyClass(gen, 'stimgen.stream.NoiseGenerator');
        end
    end
end


% ====================================================================== %

function n = noise_(testCase, seed, varargin)
% A seeded, ungated, uncalibrated 200 Hz - 16 kHz noise, 4 s unless told
% otherwise, generated once.
n = stimgen.Noise('Fs', testCase.Fs, 'Duration', 4, 'HighPass', 200, 'LowPass', 16000, ...
    'ApplyWindow', false, 'ApplyCalibration', false);
n.hold_updates(true);
for k = 1:2:numel(varargin)
    n.(varargin{k}) = varargin{k + 1};
end
n.RandomStream = RandStream('mt19937ar', 'Seed', seed);
n.hold_updates(false);
n.update_signal();
end


function cal = flat_calibration_()
% A flat tone table (0.1 V gives 70 dB SPL at every frequency), no equalizer.
f = (50 * 2 .^ (0:0.25:8.5)).';
t = struct('frequency', f, 'measurement', ones(size(f)), ...
    'spl_db', 70 * ones(size(f)), 'voltage', 0.1 * ones(size(f)), 'normative_db', 70);
cal = stimgen.StimCalibration.loadobj(struct('version', 5, ...
    'CalibrationData', struct('tone', t, 'filter', [], 'filterGrpDelay', 0), ...
    'NormativeValue', 70, 'MicSensitivity', 0.05, 'ReferenceFrequency', 1000, ...
    'ExcitationVoltage', 1));
end


function s = shape_(slope, irnN, irnDelay, irnGain)
s = struct('Slope', slope, 'Curve', "none", ...
    'Table', struct('Frequency', zeros(1, 0), 'LevelDb', zeros(1, 0)), ...
    'Distribution', "gaussian", 'IRNIterations', irnN, ...
    'IRNDelay', irnDelay, 'IRNGain', irnGain);
end


function lvl = band_level_(x, fs, fc)
% Mean power spectral density, in dB, over the third-octave band at fc.
[p, f] = pwelch(x, hann(8192), 4096, 8192, fs);
in = f >= fc * 2 ^ (-1/6) & f < fc * 2 ^ (1/6);
lvl = 10 * log10(mean(p(in)));
end


function slope = psd_slope_(x, fs, fLow)
% Slope of the power spectral density in dB/octave, fitted between fLow
% (400 Hz unless given) and 8 kHz, on third-octave band levels so every
% octave weighs the same.
if nargin < 3
    fLow = 400;
end
[p, f] = pwelch(x, hann(8192), 4096, 8192, fs);
fc = fLow * 2 .^ (0:1/3:log2(8000 / fLow));
lvl = zeros(size(fc));
for k = 1:numel(fc)
    in = f >= fc(k) * 2 ^ (-1/6) & f < fc(k) * 2 ^ (1/6);
    lvl(k) = 10 * log10(mean(p(in)));
end
c = polyfit(log2(fc), lvl, 1);
slope = c(1);
end


function r = acorr_(x, lag)
% Normalized autocorrelation at one lag.
x = x(:);
r = sum(x(1:end - lag) .* x(1 + lag:end)) / sum(x .^ 2);
end
