classdef EsgcSchemaTest < matlab.unittest.TestCase
    % .esgc schema 4: literal version 1, 2 and 3 structs still load as they
    % did (the schema 4 fields at their defaults), a version 4 file round
    % trips, a newer version loads with a warning, a bad version is refused,
    % and the StimCalibration proxies, reset_calibration and describe_device
    % behave.

    properties
        Log
    end

    methods (TestClassSetup)
        function addPaths(testCase)
            CalibrationTestSupport.addPaths(testCase);
        end
    end

    methods (TestMethodSetup)
        function captureLog(testCase)
            previous = stimgen.util.logSink();
            testCase.addTeardown(@() stimgen.util.logSink(previous));
            testCase.Log = containers.Map('KeyType', 'double', 'ValueType', 'any');
            records = testCase.Log;
            stimgen.util.logSink(stimgen.FcnLogSink( ...
                @(level, red, msg, args) record_(records, level, red, msg, args), @(level) true));
        end
    end

    methods (Test)
        function schemaConstantIsFive(testCase)
            testCase.verifyEqual(stimgen.calibration.Engine.SchemaVersion, 5);
            testCase.verifyEqual(stimgen.calibration.Engine().to_struct().version, 5);
        end

        function version3LoadsWithDefaults(testCase)
            eng = testCase.loadLiteral_(3, 94);
            testCase.verifyEqual(eng.MicSensitivity, 0.05);
            testCase.verifyTrue(eng.MicSensitivityKnown);
            testCase.verifyTrue(isnan(eng.MeasurementSampleRate));
            testCase.verifyEmpty(eng.MeasuredWith);
            testCase.verifyEqual(eng.MicSensitivitySource, "unknown");
            testCase.verifyEqual(eng.LoadedSchemaVersion, 3);
            testCase.verifyEqual(eng.CalibrationData.tone.normative_db, 80);
        end

        function version2StampsNormativeAndDefaults(testCase)
            eng = testCase.loadLiteral_(2, 94);
            testCase.verifyEqual(eng.CalibrationData.tone.normative_db, 80);
            testCase.verifyEqual(eng.MicSensitivitySource, "unknown");
            testCase.verifyEqual(eng.LoadedSchemaVersion, 2);
        end

        function version1StaleScaleStillWarns(testCase)
            testCase.loadLiteral_(1, 114);
            testCase.verifyTrue(testCase.logged_('old level scale'));
        end

        function currentVersionRoundTrip(testCase)
            tmp = testCase.applyFixture(matlab.unittest.fixtures.TemporaryFolderFixture);
            rig = SimRigAdapter('CalibratorOn', true);
            eng = stimgen.calibration.Engine(rig);
            eng.calibrate_reference();
            testCase.verifyEqual(eng.MicSensitivitySource, "calibrator");
            rig.CalibratorOn = false;
            eng.calibrate_tones([1000 2000], 1);
            testCase.verifyEqual(eng.MeasurementSampleRate, rig.sample_rate());
            testCase.verifyTrue(ismember(eng.MeasuredWith.source, ["git", "stamp", "unknown"]));
            ffn = eng.save(fullfile(tmp.Folder, 'a.esgc'));
            s = load(ffn, '-mat');
            testCase.verifyEqual(s.version, 5);
            loaded = stimgen.calibration.Engine.load(ffn);
            testCase.verifyEqual(loaded.MeasurementSampleRate, rig.sample_rate());
            testCase.verifyEqual(loaded.MicSensitivitySource, "calibrator");
            testCase.verifyEqual(loaded.MeasuredWith, eng.MeasuredWith);
            testCase.verifyEqual(loaded.LoadedSchemaVersion, 5);
            testCase.verifyFalse(testCase.logged_('newer stimgen'));

            % StimCalibration proxies, read-only.
            cal = stimgen.StimCalibration();
            cal.load_calibration(ffn);
            testCase.verifyEqual(cal.MeasurementSampleRate, rig.sample_rate());
            testCase.verifyEqual(cal.MicSensitivitySource, "calibrator");
            testCase.verifyEqual(cal.MeasuredWith, eng.MeasuredWith);
            testCase.verifyError(@() setprop_(cal), ?MException);

            % Manual sensitivity is labelled so; reset keeps source, clears the rest.
            eng.set_configuration(MicSensitivity=0.123);
            testCase.verifyEqual(eng.MicSensitivitySource, "manual");
            eng.reset_calibration();
            testCase.verifyTrue(isnan(eng.MeasurementSampleRate));
            testCase.verifyEmpty(eng.MeasuredWith);
            testCase.verifyEqual(eng.MicSensitivitySource, "manual");
        end

        function newerVersionLoadsWithWarning(testCase)
            eng = testCase.loadLiteral_(6, 94, struct('SomethingNew', 1));
            testCase.verifyTrue(testCase.logged_('newer stimgen'));
            testCase.verifyEqual(eng.LoadedSchemaVersion, 6);
            testCase.verifyEqual(eng.MicSensitivity, 0.05);
        end

        function badVersionIsRefused(testCase)
            tmp = testCase.applyFixture(matlab.unittest.fixtures.TemporaryFolderFixture);
            s = struct('version', 'three'); %#ok<NASGU>
            f = fullfile(tmp.Folder, 'bad.esgc');
            save(f, '-struct', 's');
            testCase.verifyError(@() stimgen.calibration.Engine.load(f), ...
                'stimgen:calibration:Engine:badVersion');
            s = struct('other', 1); %#ok<NASGU>
            g = fullfile(tmp.Folder, 'none.esgc');
            save(g, '-struct', 's');
            testCase.verifyError(@() stimgen.calibration.Engine.load(g), ...
                'stimgen:calibration:Engine:missingVersion');
        end

        function describeDeviceDefaultAndOverride(testCase)
            d = SimRigAdapter().describe_device();
            testCase.verifyEqual(d.Class, "SimRigAdapter");
            testCase.verifyEqual(d.SampleRateHz, 48000);
            e = IdentityRigAdapter().describe_device();
            testCase.verifyEqual(e.Device, "sim-device-0");
            testCase.verifyEqual(e.InputChannel, 1);
        end
    end

    methods (Access = private)
        function eng = loadLiteral_(testCase, version, refLevel, extra)
            tmp = testCase.applyFixture(matlab.unittest.fixtures.TemporaryFolderFixture);
            tone = struct('frequency', [500; 1000; 2000], 'measurement', [0.03; 0.03; 0.03], ...
                'spl_db', [64; 64; 64], 'voltage', [1; 1; 1]);
            if version >= 3, tone.normative_db = 80; end
            s = struct('version', version, 'CalibrationData', struct('tone', tone), ...
                'MicSensitivity', 0.05, 'NormativeValue', 80, 'ReferenceLevel', refLevel, ...
                'ReferenceFrequency', 1000, 'ExcitationVoltage', 1, 'MaxOutputVoltage', 10);
            if version >= 2
                s.MicSensitivityKnown = true;
            end
            if nargin > 3
                f = fieldnames(extra);
                for k = 1:numel(f), s.(f{k}) = extra.(f{k}); end
            end
            ffn = fullfile(tmp.Folder, sprintf('v%d.esgc', version));
            save(ffn, '-struct', 's');
            eng = stimgen.calibration.Engine.load(ffn);
        end

        function tf = logged_(testCase, fragment)
            tf = false;
            for k = 1:double(testCase.Log.Count)
                tf = tf || contains(string(testCase.Log(k).msg), fragment);
            end
        end
    end
end

function record_(map, level, red, msg, args)
map(map.Count + 1) = struct('level', level, 'red', red, 'msg', {msg}, 'args', {args}); %#ok<NASGU>
end

function setprop_(cal)
cal.MeasurementSampleRate = 1;
end
