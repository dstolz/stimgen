classdef CalibrationSessionTest < matlab.unittest.TestCase
    % Headless CalibrationSession on the simulated rig: complete, abandon,
    % the Finished event, wait, the refusal of incomplete equipment, carrying
    % the microphone sensitivity, and the missing window.

    methods (TestClassSetup)
        function addPaths(testCase)
            CalibrationTestSupport.addPaths(testCase);
        end
    end

    methods (Test)
        function completeSavesFileAndFiresFinished(testCase)
            b = CalibrationTestSupport.batch(testCase);
            loc = b.add_location("centre", Position=[40 40 12]);
            sess = b.start_calibration(loc.LocationId, Adapter=IdentityRigAdapter(), ...
                Equipment=CalibrationTestSupport.equipment());
            testCase.verifyEqual(sess.Status, "active");
            testCase.verifyEqual(b.record(sess.CalibrationId).State, "InProgress");
            box = containers.Map();
            lis = addlistener(sess, 'Finished', @(~, e) store_(box, e)); %#ok<NASGU>
            CalibrationTestSupport.measure(sess);
            rec = sess.complete();
            testCase.verifyEqual(rec.State, "MeasurementComplete");
            testCase.verifyEqual(sess.Status, "completed");
            got = box('event');
            testCase.verifyEqual(got.Outcome, "completed");
            testCase.verifyEqual(got.Record.CalibrationId, rec.CalibrationId);
            testCase.verifyTrue(sess.wait(0.1));
            f = fullfile(b.Folder, rec.EsgcPath);
            testCase.verifyTrue(isfile(f));
            testCase.verifyEqual(stimgen.util.file_checksum(f), rec.Checksum);
            testCase.verifyEqual(rec.SampleRateHz, 48000);
            testCase.verifyTrue(rec.EquipmentRecorded);
            testCase.verifyEqual(rec.EngineSettings.micSensitivitySource, 'calibrator');
            testCase.verifyEqual(rec.Esgc.schemaVersion, stimgen.calibration.Engine.SchemaVersion);
            testCase.verifyNotEmpty(rec.Content.tables);
            testCase.verifyEmpty(b.Orphans);
            % The device identity was prefilled from the adapter.
            es = b.equipment_for(rec);
            testCase.verifyEqual(es.measurement.acquisition.id, 'sim-device-0');
            % A second complete is refused.
            testCase.verifyError(@() sess.complete(), 'stimgen:calibration:Batch:badTransition');
        end

        function abandonMarksFailedAndFires(testCase)
            b = CalibrationTestSupport.batch(testCase);
            loc = b.add_location("centre");
            sess = b.start_calibration(loc.LocationId, Adapter=IdentityRigAdapter());
            box = containers.Map();
            lis = addlistener(sess, 'Finished', @(~, e) store_(box, e)); %#ok<NASGU>
            testCase.verifyError(@() sess.abandon(""), 'stimgen:calibration:Batch:reasonRequired');
            rec = sess.abandon("window closed");
            testCase.verifyEqual(rec.State, "Failed");
            testCase.verifyEqual(rec.StateHistory(end).reason, "window closed");
            testCase.verifyEqual(box('event').Outcome, "abandoned");
            testCase.verifyEqual(sess.Status, "abandoned");
            testCase.verifyEqual(b.location_status(loc.LocationId).State, "Failed");
        end

        function incompleteEquipmentIsRefusedUnlessMarkedNotAvailable(testCase)
            b = CalibrationTestSupport.batch(testCase);
            loc = b.add_location("centre");
            eq = CalibrationTestSupport.equipment();
            eq.playback.amplifier = rmfield(eq.playback.amplifier, 'serial');
            sess = b.start_calibration(loc.LocationId, Adapter=IdentityRigAdapter(), Equipment=eq);
            CalibrationTestSupport.measure(sess);
            testCase.verifyError(@() sess.complete(), 'stimgen:calibration:Batch:equipmentIncomplete');
            testCase.verifyEqual(sess.Status, "active");
            testCase.verifyEqual(b.record(sess.CalibrationId).State, "InProgress");
            draft = sess.Equipment;       % keeps what the adapter prefilled
            draft.notAvailable = {'playback.amplifier.serial'};
            sess.Equipment = draft;
            rec = sess.complete();
            testCase.verifyTrue(rec.EquipmentRecorded);
            testCase.verifyEqual(b.equipment_for(rec).notAvailable, {'playback.amplifier.serial'});
        end

        function carryMicSensitivityWhenEquipmentUnchanged(testCase)
            b = CalibrationTestSupport.batch(testCase);
            loc = b.add_location("centre");
            [~, first] = CalibrationTestSupport.measured(b, loc.LocationId);
            sess = b.repeat_calibration(loc.LocationId, Adapter=IdentityRigAdapter(), ...
                CarryMicSensitivity=true);
            e = sess.Engine;
            testCase.verifyTrue(e.MicSensitivityKnown);
            testCase.verifyEqual(e.MicSensitivitySource, "calibrator");
            testCase.verifyEqual(e.MicSensitivity, first.EngineSettings.micSensitivityVPerPa);
            testCase.verifyEqual(sess.CarriedMicSensitivity, e.MicSensitivity);
            rec0 = b.record(sess.CalibrationId);
            testCase.verifyEqual(rec0.RepeatOf, first.CalibrationId);
            testCase.verifyTrue(contains(rec0.Notes, "carried over"));
            % No reference step now: tones only. The calibrator need not be
            % recorded since it was not used in this session.
            sess.Engine.calibrate_tones([1000 2000], 1);
            sess.Equipment.referenceCalibrator = [];
            rec = sess.complete();
            testCase.verifyTrue(rec.EquipmentRecorded);
        end

        function completeNeedsATableOnAMeasuredSensitivity(testCase)
            % Calibration data alone used to complete a record: tables swept
            % on the 1 V/Pa placeholder, or a reference measured after them.
            b = CalibrationTestSupport.batch(testCase);
            loc = b.add_location("centre");
            sess = b.start_calibration(loc.LocationId, Adapter=IdentityRigAdapter(), ...
                Equipment=CalibrationTestSupport.equipment());
            eng = sess.Engine;
            rig = eng.Adapter;

            eng.calibrate_tones([1000 2000 4000], 1);     % no reference yet
            testCase.verifyError(@() sess.complete(), ...
                'stimgen:calibration:Batch:noMicSensitivity');
            testCase.verifyEqual(b.record(sess.CalibrationId).State, "InProgress");

            % The reference, measured now, leaves that table on the old scale.
            rig.CalibratorOn = true;
            eng.calibrate_reference();
            rig.CalibratorOn = false;
            testCase.verifyError(@() sess.complete(), ...
                'stimgen:calibration:Batch:staleTables');
            testCase.verifyEqual(sess.Status, "active");

            eng.calibrate_tones([1000 2000 4000], 1);
            t = eng.CalibrationData.tone;
            rec = sess.complete();
            testCase.verifyEqual(rec.State, "MeasurementComplete");
            testCase.verifyEqual(t.mic_sensitivity, rec.EngineSettings.micSensitivityVPerPa);
        end

        function carryRefusedWhenMeasurementEquipmentChanged(testCase)
            b = CalibrationTestSupport.batch(testCase);
            loc = b.add_location("centre");
            CalibrationTestSupport.measured(b, loc.LocationId);
            eq = CalibrationTestSupport.equipment();
            eq.measurement.preamplifier.gainDb = 40;
            sess = b.repeat_calibration(loc.LocationId, Adapter=IdentityRigAdapter(), ...
                Equipment=eq, CarryMicSensitivity=true);
            testCase.verifyFalse(sess.Engine.MicSensitivityKnown);
            testCase.verifyTrue(isnan(sess.CarriedMicSensitivity));
        end

        function carryRefusedWhenTheAdapterIsAnotherInput(testCase)
            % A repeat with no Equipment argument starts from the earlier
            % record's equipment set. What the adapter attached now says
            % about its own device replaces that set's acquisition identity,
            % so a repeat through another input is recorded as that input --
            % and the microphone sensitivity, measured on the first, is not
            % carried across to it. (The draft used to keep the earlier
            % identity, which made the carry check compare the earlier set
            % with a copy of itself.)
            b = CalibrationTestSupport.batch(testCase);
            loc = b.add_location("centre");
            CalibrationTestSupport.measured(b, loc.LocationId);
            sess = b.repeat_calibration(loc.LocationId, ...
                Adapter=IdentityRigAdapter('InputChannel', 2), CarryMicSensitivity=true);
            testCase.verifyFalse(sess.Engine.MicSensitivityKnown);
            testCase.verifyTrue(isnan(sess.CarriedMicSensitivity));
            testCase.verifyEqual(string(sess.Equipment.measurement.acquisition.channel), "2");
        end

        function repeatKeepsEarlierFileAndSettings(testCase)
            b = CalibrationTestSupport.batch(testCase);
            loc = b.add_location("centre");
            [~, first] = CalibrationTestSupport.measured(b, loc.LocationId);
            before = stimgen.util.file_checksum(fullfile(b.Folder, first.EsgcPath));
            sess = b.repeat_calibration(loc.LocationId, Adapter=IdentityRigAdapter());
            testCase.verifyEqual(sess.Engine.NormativeValue, 80);
            testCase.verifyFalse(sess.Engine.MicSensitivityKnown);
            sess.abandon("not needed");
            testCase.verifyEqual(stimgen.util.file_checksum(fullfile(b.Folder, first.EsgcPath)), before);
            testCase.verifyNumElements(b.records_at(loc.LocationId), 2);
        end

        function waitTimesOutWhileActive(testCase)
            b = CalibrationTestSupport.batch(testCase);
            loc = b.add_location("centre");
            sess = b.start_calibration(loc.LocationId, Adapter=IdentityRigAdapter());
            testCase.verifyFalse(sess.wait(0.05));
        end

        function guiIsNotAvailable(testCase)
            b = CalibrationTestSupport.batch(testCase);
            loc = b.add_location("centre");
            sess = b.start_calibration(loc.LocationId, Adapter=IdentityRigAdapter());
            testCase.verifyError(@() sess.open_gui(), ...
                'stimgen:calibration:CalibrationSession:guiNotAvailable');
        end
    end
end

function store_(box, e)
box('event') = struct('Record', e.Record, 'Outcome', e.Outcome);
end
