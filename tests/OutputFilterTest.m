classdef OutputFilterTest < matlab.unittest.TestCase
    % stimgen.StimType.OutputFilter: a stimulus opting in to the shaped filter
    % (Engine.fit_shaped_filter) in place of the equalizer, through every
    % reader of the calibration's filter.
    %
    % The calibration is written by hand -- a flat tone table, a near-flat
    % "equalizer" and a 2-8 kHz band-pass as the shaped filter -- so what each
    % filter does to a stimulus is known without measuring anything.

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
        function viewSwapsOnlyTheFilter(testCase)
            cd = calibration_(true).CalibrationData;
            same = stimgen.util.output_filter_view(cd, "equalizer");
            testCase.verifyEqual(same.filter.Coefficients, cd.filter.Coefficients);
            testCase.verifyEqual(same.filterGrpDelay, cd.filterGrpDelay);

            v = stimgen.util.output_filter_view(cd, "shaped");
            testCase.verifyEqual(v.filter.Coefficients, cd.shapedFilter.filter.Coefficients);
            testCase.verifyEqual(v.filterGrpDelay, 64);
            testCase.verifyEqual(v.filterDesign.sampleRate, testCase.Fs);
            testCase.verifyEqual(v.filterSource, "shaped");
            % The tables the level comes from are untouched.
            testCase.verifyEqual(v.tone, cd.tone);
            stimgen.util.assert_filter_rate(v, testCase.Fs);
            testCase.verifyError(@() stimgen.util.assert_filter_rate(v, 44100), ...
                'stimgen:util:filterRateMismatch');

            none = calibration_(false).CalibrationData;
            testCase.verifyError(@() stimgen.util.output_filter_view(none, "shaped"), ...
                'stimgen:util:noShapedFilter');
            testCase.verifyError(@() stimgen.util.output_filter_view(cd, "notch"), ?MException);
        end

        function noisePlaysThroughTheChosenFilter(testCase)
            cal = calibration_(true);
            cd  = cal.CalibrationData;
            raw = noise_(testCase, [], "equalizer").Signal;
            eq  = noise_(testCase, cal, "equalizer");
            sh  = noise_(testCase, cal, "shaped");
            testCase.verifyEqual(eq.OutputFilter, "equalizer");   % the default path
            testCase.verifyEqual(sh.OutputFilter, "shaped");

            % One rule for both: filter, renormalize, scale to the table voltage.
            v = cal.compute_adjusted_voltage("filter", NaN, 70);
            k = stimgen.calibration.Engine.LutRmsPerVolt;
            want = @(Hd, gd) scaled_(stimgen.util.filter_aligned(Hd, raw, gd), v * k);
            testCase.verifyEqual(eq.Signal, want(cd.filter, cd.filterGrpDelay), 'RelTol', 1e-9);
            testCase.verifyEqual(sh.Signal, ...
                want(cd.shapedFilter.filter, cd.shapedFilter.grpDelay), 'RelTol', 1e-9);

            % SoundLevel is the level of the whole stimulus either way ...
            testCase.verifyEqual(rms(sh.Signal), rms(eq.Signal), 'RelTol', 1e-9);
            testCase.verifyEqual(rms(sh.Signal), v * k, 'RelTol', 1e-9);
            % ... and the spectrum is the chosen filter's.
            testCase.verifyLessThan(skirt_ratio_(sh.Signal, testCase.Fs), ...
                0.05 * skirt_ratio_(eq.Signal, testCase.Fs));

            testCase.verifyEqual(sh.generation_record().OutputFilter, "shaped");
            testCase.verifyEqual(eq.generation_record().OutputFilter, "equalizer");
        end

        function askingForAMissingShapedFilterIsAnError(testCase)
            cal = calibration_(false);
            n = stimgen.Noise('Fs', testCase.Fs, 'Duration', 0.1, 'ApplyCalibration', false);
            n.hold_updates(true);
            n.Calibration = cal;
            n.OutputFilter = "shaped";
            n.ApplyCalibration = true;
            n.hold_updates(false);
            testCase.verifyError(@() n.update_signal(), 'stimgen:util:noShapedFilter');
            % Nothing half-made is left to be played as though it were flat.
            testCase.verifyEmpty(n.Signal);
            n.hold_updates(true);
            n.OutputFilter = "equalizer";
            n.hold_updates(false);
            n.update_signal();
            testCase.verifyNotEmpty(n.Signal);

            % Only two values exist, and it is not a variant axis.
            testCase.verifyError(@() assign_(n, "flat"), ?MException);
            testCase.verifyError(@() assign_(n, ["equalizer" "shaped"]), ?MException);
            testCase.verifyEqual(n.OutputFilter, "equalizer");
        end

        function choiceSurvivesSerialization(testCase)
            cal = calibration_(true);
            n = noise_(testCase, cal, "shaped");
            s = n.toStruct();
            testCase.verifyEqual(string(s.OutputFilter), "shaped");
            back = stimgen.StimType.fromStruct(s, cal);
            testCase.verifyEqual(back.OutputFilter, "shaped");
            testCase.verifyLessThan(skirt_ratio_(back.Signal, testCase.Fs), 0.01);

            % A struct written before the property existed plays flat.
            old = stimgen.StimType.fromStruct(rmfield(s, 'OutputFilter'), cal);
            testCase.verifyEqual(old.OutputFilter, "equalizer");
            c = copy(n);
            testCase.verifyEqual(c.OutputFilter, "shaped");
        end

        function panelOffersItOnlyWhereItMatters(testCase)
            has = @(obj) isfield(obj.get_prop_meta(), 'OutputFilter');
            fs = testCase.Fs;
            testCase.verifyTrue(has(stimgen.Noise('Fs', fs, 'ApplyCalibration', false)));
            testCase.verifyTrue(has(stimgen.AMnoise('Fs', fs, 'ApplyCalibration', false)));
            testCase.verifyTrue(has(stimgen.ContinuousNoise('ApplyCalibration', false)));
            % No filter is applied to these, so there is nothing to choose.
            testCase.verifyFalse(has(stimgen.ClickTrain('Fs', fs, 'ApplyCalibration', false)));
            testCase.verifyFalse(has(stimgen.AM('Fs', fs, 'ApplyCalibration', false)));
            testCase.verifyFalse(has(stimgen.ContinuousTone('ApplyCalibration', false)));

            % A tone has none until it is embedded in a noise background.
            t = stimgen.Tone('Fs', fs, 'ApplyCalibration', false);
            testCase.verifyFalse(has(t));
            t.Background = "Noise";
            testCase.verifyTrue(has(t));
            t.Background = "Tone";
            testCase.verifyFalse(has(t));

            m = stimgen.Noise('Fs', fs, 'ApplyCalibration', false).get_prop_meta();
            testCase.verifyEqual(m.OutputFilter.widget, 'dropdown');
            testCase.verifyEqual(string(m.OutputFilter.itemsData), ["equalizer" "shaped"]);
            testCase.verifyEqual(string(m.OutputFilter.group), "Level");
            testCase.verifyNotEmpty(m.OutputFilter.tooltip);
        end

        function backgroundFollowsTheStimulus(testCase)
            cal = calibration_(true);
            t = stimgen.Tone('Fs', testCase.Fs, 'Duration', 0.05, 'Frequency', 4000, ...
                'ApplyCalibration', false);
            t.hold_updates(true);
            t.Calibration = cal;
            t.Background = "Noise";
            t.BackgroundLevel = 50;
            t.BackgroundHighPass = 300;
            t.BackgroundLowPass  = 16000;
            t.BackgroundLoopDuration = 1;
            t.ApplyCalibration = true;
            t.hold_updates(false);
            t.update_signal();
            toneBefore = t.Signal;

            flat = t.get_background();
            t.OutputFilter = "shaped";
            shaped = t.get_background();
            % A different background, and named as one: stimuli share a
            % background only when they made the same choice.
            testCase.verifyNotEqual(shaped.Key, flat.Key);
            testCase.verifyTrue(contains(shaped.Key, "shaped"));
            testCase.verifyFalse(contains(flat.Key, "shaped"));
            testCase.verifyEqual(shaped.Rms, flat.Rms, 'RelTol', 0.05);
            testCase.verifyLessThan(skirt_ratio_(shaped.Waveform, testCase.Fs), ...
                0.05 * skirt_ratio_(flat.Waveform, testCase.Fs));
            % The tone itself has no filter to choose and does not change.
            testCase.verifyEqual(t.Signal, toneBefore, 'AbsTol', 1e-12);

            t.Calibration = calibration_(false);
            testCase.verifyError(@() t.get_background(), 'stimgen:util:noShapedFilter');
        end

        function patchAndContinuousNoiseFollowIt(testCase)
            cal = calibration_(true);
            fs  = testCase.Fs;

            p = stimgen.Patch('Fs', fs, 'Duration', 0.2, 'ApplyCalibration', false);
            p.hold_updates(true);
            p.Calibration = cal;
            p.CalibrationMode = "Filtered";
            p.ApplyWindow = false;
            p.ApplyCalibration = true;
            p.hold_updates(false);
            p.update_signal();
            flat = p.Signal;
            p.hold_updates(true);
            p.OutputFilter = "shaped";
            p.hold_updates(false);
            p.update_signal();
            testCase.verifyNumElements(p.Signal, numel(flat));
            testCase.verifyTrue(all(isfinite(p.Signal)));
            p.Calibration = calibration_(false);
            testCase.verifyError(@() p.update_signal(), 'stimgen:util:noShapedFilter');

            c = stimgen.ContinuousNoise('Fs', fs, 'Duration', 1, 'HighPass', 300, ...
                'LowPass', 16000, 'ApplyCalibration', false);
            c.hold_updates(true);
            c.Calibration = cal;
            c.ApplyCalibration = true;
            c.hold_updates(false);
            c.update_signal();
            flatRatio = skirt_ratio_(c.Signal, fs);
            flatRms   = rms(c.Signal);
            c.hold_updates(true);
            c.OutputFilter = "shaped";
            c.hold_updates(false);
            c.update_signal();
            testCase.verifyLessThan(skirt_ratio_(c.Signal, fs), 0.05 * flatRatio);
            testCase.verifyEqual(rms(c.Signal), flatRms, 'RelTol', 1e-3);
        end

        function streamedNoiseFollowsIt(testCase)
            cal = calibration_(true);
            flat   = stream_(noise_(testCase, cal, "equalizer"));
            shaped = stream_(noise_(testCase, cal, "shaped"));
            testCase.verifyLessThan(skirt_ratio_(shaped, testCase.Fs), ...
                0.05 * skirt_ratio_(flat, testCase.Fs));
            testCase.verifyEqual(rms(shaped), rms(flat), 'RelTol', 0.1);
        end
    end
end


% ====================================================================== %

function cal = calibration_(withShaped)
% A flat tone table (0.1 V gives 70 dB SPL at every frequency), a near-flat
% equalizer and, when asked for, a 2-8 kHz band-pass stored the way
% Engine.fit_shaped_filter stores a fit.
fs = 48000;
f = (50 * 2 .^ (0:0.25:8.5)).';
t = struct('frequency', f, ...
           'measurement', 0.05 * 20e-6 * 10^(70/20) * ones(size(f)), ...
           'spl_db', 70 * ones(size(f)), ...
           'voltage', 0.1 * ones(size(f)), ...
           'normative_db', 70);
eq = designfilt('lowpassfir', 'FilterOrder', 64, 'CutoffFrequency', 20000, 'SampleRate', fs);
calData = struct('tone', t, 'filter', eq, 'filterGrpDelay', 32, 'filterSource', "tone");
calData.filterDesign = struct('sampleRate', fs);
if withShaped
    bp = designfilt('bandpassfir', 'FilterOrder', 128, 'CutoffFrequency1', 2000, ...
        'CutoffFrequency2', 8000, 'SampleRate', fs);
    calData.shapedFilter = struct('filter', bp, 'grpDelay', 64, ...
        'targetText', "bandpass 2000 to 8000 Hz, 24 dB/octave", ...
        'design', struct('numCoefficients', 129, 'frequencyRange', [500 16000], 'sampleRate', fs));
end
s = struct('version', 5, 'CalibrationData', calData, 'NormativeValue', 70, ...
           'MicSensitivity', 0.05, 'ReferenceFrequency', 1000, 'ExcitationVoltage', 1);
cal = stimgen.StimCalibration.loadobj(s);
end


function n = noise_(testCase, cal, outputFilter)
% The same seeded 300 Hz - 16 kHz noise each time, ungated, generated once.
% An empty cal leaves it uncalibrated: the waveform the filter is applied to.
n = stimgen.Noise('Fs', testCase.Fs, 'Duration', 0.5, 'HighPass', 300, 'LowPass', 16000, ...
    'SoundLevel', 70, 'ApplyWindow', false, 'ApplyCalibration', false);
n.hold_updates(true);
if ~isempty(cal)
    n.Calibration = cal;
    n.ApplyCalibration = true;
end
n.OutputFilter = outputFilter;
n.RandomStream = RandStream('mt19937ar', 'Seed', 7);
n.hold_updates(false);
n.update_signal();
end


function y = scaled_(y, targetRms)
y = y ./ sqrt(mean(y .^ 2)) .* targetRms;
end


function r = skirt_ratio_(x, fs)
% Power at 500-1000 Hz over power at 3-5 kHz: near 1 through the equalizer,
% far below it through the 2-8 kHz band-pass.
r = bandpower(x, fs, [500 1000]) / bandpower(x, fs, [3000 5000]);
end


function y = stream_(stim)
% Sixteen blocks of the streaming noise generator, with test limits and
% neither preflight nor speed check (as tests/StreamNoiseTest.m opens it).
gen = stim.open_block_generator('Limits', stimgen.stream.OutputLimits(10, 6), ...
    'PreflightSeconds', 0, 'SpeedCheck', false, 'BlockLength', 2048, 'Seed', 12);
gen.begin_segment("start");
B = gen.BlockLength;
y = zeros(1, 16 * B);
for k = 1:16
    y((k - 1) * B + (1:B)) = gen.next_block();
end
end


function assign_(obj, value)
obj.OutputFilter = value;
end
