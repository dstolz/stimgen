classdef CalibrationTestSupport
    % Shared helpers for the calibration batch tests (not a test class):
    % deterministic IDs and clock, a small arena, a full equipment record and
    % a fast measurement on the simulated rig.
    methods (Static)
        function addPaths(testCase)
            root = fileparts(fileparts(mfilename('fullpath')));
            testCase.applyFixture(matlab.unittest.fixtures.PathFixture(root));
            testCase.applyFixture(matlab.unittest.fixtures.PathFixture( ...
                fullfile(root, 'documentation', 'tools')));
        end

        function a = arena()
            a = stimgen.calibration.Arena(ArenaId="arena-0001-aaaa", Name="Arena A", ...
                OriginCorner="corner by the door", XAxisAlong="the door wall", ...
                YAxisAlong="the adjoining wall", Units="cm", Dimensions=[80 80 70]);
        end

        function [b, folder] = batch(testCase, varargin)
            tmp = testCase.applyFixture(matlab.unittest.fixtures.TemporaryFolderFixture);
            folder = fullfile(tmp.Folder, 'batch');
            ids = SequentialIds();
            clk = FakeClock();
            b = stimgen.calibration.Batch.create(folder, "Name", "Test batch", "Operator", "jdoe", ...
                "Arena", CalibrationTestSupport.arena(), "IdGenerator", @() ids.next(), ...
                "Clock", @() clk.now(), varargin{:});
        end

        function e = equipment()
            e = struct( ...
                'measurement', struct( ...
                    'microphone', struct('make', 'ExampleAcoustics', 'model', 'EM-14', ...
                        'serial', 'MIC-1', 'capsuleDiameter', struct('value', 6.35, 'unit', 'mm'), ...
                        'sensitivity', struct('value', 12.5, 'unit', 'mV/Pa', 'source', 'manufacturer')), ...
                    'preamplifier', struct('make', 'ExampleAcoustics', 'model', 'PA-2', ...
                        'serial', 'PRE-1', 'gainDb', 20)), ...
                'playback', struct( ...
                    'speaker', struct('make', 'ExampleAudio', 'model', 'SP-30', 'labId', 'S-017'), ...
                    'amplifier', struct('make', 'ExampleAudio', 'model', 'AMP-4', ...
                        'serial', 'AMP-1', 'gainDb', 0), ...
                    'dac', struct('channel', '1')), ...
                'referenceCalibrator', struct('make', 'ExampleAcoustics', 'model', 'CAL-94', ...
                    'serial', 'CAL-1'));
        end

        function measure(sess)
            % Reference step then a three-point tone table: seconds, not minutes.
            rig = sess.Engine.Adapter;
            rig.CalibratorOn = true;
            sess.Engine.calibrate_reference();
            rig.CalibratorOn = false;
            sess.Engine.calibrate_tones([1000 2000 4000], 1);
        end

        function f = esgc_file(testCase)
            % One small calibration saved as a loose .esgc (measured once).
            tmp = testCase.applyFixture(matlab.unittest.fixtures.TemporaryFolderFixture);
            rig = IdentityRigAdapter('CalibratorOn', true);
            eng = stimgen.calibration.Engine(rig);
            eng.calibrate_reference();
            rig.CalibratorOn = false;
            eng.calibrate_tones([1000 2000 4000], 1);
            f = eng.save(fullfile(tmp.Folder, 'loose.esgc'));
        end

        function [sess, rec] = measured(b, locId, varargin)
            % A completed measurement at a location.
            sess = b.start_calibration(locId, "Adapter", IdentityRigAdapter(), ...
                "Equipment", CalibrationTestSupport.equipment(), varargin{:});
            CalibrationTestSupport.measure(sess);
            rec = sess.complete();
        end

        function rec = verified(b, locId)
            [~, rec] = CalibrationTestSupport.measured(b, locId);
            b.begin_verification(rec.CalibrationId);
            rec = b.verify(rec.CalibrationId, Outcome="passed", Method="operator-attestation");
        end
    end
end
