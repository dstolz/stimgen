classdef CalibrationBatchTest < matlab.unittest.TestCase
    % stimgen.calibration.Batch: several locations in one batch, stable
    % identities, independent files, recalibration without overwrite, import
    % of a bare .esgc, and the rule that equipment records change no number.

    methods (TestClassSetup)
        function addPaths(testCase)
            CalibrationTestSupport.addPaths(testCase);
        end
    end

    methods (Test)
        function threeLocationsHaveIndependentStates(testCase)
            b = CalibrationTestSupport.batch(testCase);
            la = b.add_location("A", Position=[10 10 12]);
            lb = b.add_location("B");
            lc = b.add_location("C");
            [~, ra] = CalibrationTestSupport.measured(b, la.LocationId);
            sb = b.start_calibration(lb.LocationId, Adapter=IdentityRigAdapter());
            testCase.verifyEqual(b.location_status(la.LocationId).State, "MeasurementComplete");
            testCase.verifyEqual(b.location_status(lb.LocationId).State, "InProgress");
            testCase.verifyEqual(b.location_status(lc.LocationId).State, "NotStarted");
            testCase.verifyEqual(b.location_status(lc.LocationId).Count, 0);
            ids = [b.Records.CalibrationId];
            testCase.verifyEqual(numel(unique(ids)), numel(ids));
            testCase.verifyNotEqual(ra.CalibrationId, sb.CalibrationId);
            testCase.verifyEqual([b.Records.Sequence], [1 2]);
        end

        function locationIdentityAndGeometryRules(testCase)
            b = CalibrationTestSupport.batch(testCase);
            loc = b.add_location("centre", Position=[40 40 12]);
            id = loc.LocationId;

            % Descriptive edits keep the ID and are logged.
            e = b.edit_location(id, Label="middle", Notes="n");
            testCase.verifyEqual(e.LocationId, id);
            testCase.verifyEqual(e.Label, "middle");
            testCase.verifyEqual(numel(e.Edits), 2);
            testCase.verifyError(@() b.edit_location(id, Colour="red"), 'stimgen:calibration:Batch:badOption');
            % Geometry is editable only while nothing refers to the location.
            b.edit_location(id, Position=[41 40 12]);
            [~, rec] = CalibrationTestSupport.measured(b, id);
            testCase.verifyError(@() b.edit_location(id, Position=[1 1 1]), ...
                'stimgen:calibration:Batch:geometryCommitted');
            testCase.verifyError(@() b.remove_location(id), 'stimgen:calibration:Batch:locationInUse');

            % A changed place is a new location.
            r = b.revise_location(id, Position=[50 50 12]);
            testCase.verifyNotEqual(r.LocationId, id);
            testCase.verifyEqual(r.ReplacesLocationId, id);
            testCase.verifyEqual(r.Revision, 2);
            testCase.verifyEqual(b.record(rec.CalibrationId).LocationId, id);

            % A revision cannot blank the label. One that did was written
            % (a "" label is not isempty in memory) and then made the
            % manifest unreadable, since it reads back from JSON as '';
            % the batch must still commit and load after the refusal.
            testCase.verifyError(@() b.revise_location(id, Label=""), ...
                'stimgen:calibration:Location:missingLabel');
            testCase.verifyError(@() b.revise_location(id, Label="   "), ...
                'stimgen:calibration:Location:missingLabel');
            b.edit_location(r.LocationId, Notes="still writable");

            % Reload keeps IDs; adopting keeps the ID in another batch.
            c = stimgen.calibration.Batch.load(b.Folder);
            testCase.verifyEqual([c.Locations.LocationId], [b.Locations.LocationId]);
            b2 = CalibrationTestSupport.batch(testCase);
            adopted = b2.adopt_location(r);
            testCase.verifyEqual(adopted.LocationId, r.LocationId);
            testCase.verifyError(@() b2.adopt_location(r), 'stimgen:calibration:Batch:locationExists');
            other = r; other.ArenaId = "someone-else";
            testCase.verifyError(@() b2.adopt_location(other), 'stimgen:calibration:Batch:arenaMismatch');
            b3 = CalibrationTestSupport.batch(testCase);
            blank = r; blank.Label = "";
            testCase.verifyError(@() b3.adopt_location(blank), ...
                'stimgen:calibration:Location:missingLabel');

            % An unused location can be removed.
            u = b.add_location("spare");
            b.remove_location(u.LocationId);
            testCase.verifyFalse(any([b.Locations.LocationId] == u.LocationId));
        end

        function eachFileLoadsAndLocationsDiffer(testCase)
            b = CalibrationTestSupport.batch(testCase);
            la = b.add_location("A");
            lb = b.add_location("B");
            recs = {};
            for pair = {{la, 0.63}, {lb, 0.20}}
                loc = pair{1}{1};
                sess = b.start_calibration(loc.LocationId, ...
                    Adapter=IdentityRigAdapter(MidbandPaPerV=pair{1}{2}), ...
                    Equipment=CalibrationTestSupport.equipment());
                CalibrationTestSupport.measure(sess);
                recs{end+1} = sess.complete(); %#ok<AGROW>
            end
            volts = zeros(1, 2);
            for k = 1:2
                f = fullfile(b.Folder, recs{k}.EsgcPath);
                eng = stimgen.calibration.Engine.load(f);
                cal = stimgen.StimCalibration();
                cal.load_calibration(f);
                volts(k) = cal.compute_adjusted_voltage("tone", 4000, 70);
                testCase.verifyEqual(volts(k), eng.compute_adjusted_voltage("tone", 4000, 70));
                % The same through a stimulus, with no averaging or interpolation across locations.
                [lc, info] = b.load_calibration(recs{k}.CalibrationId);
                testCase.verifyTrue(info.ChecksumVerified);
                t = stimgen.Tone();
                t.Frequency = 4000; t.SoundLevel = 70; t.Calibration = lc;
                t.update_signal();
                testCase.verifyEqual(max(abs(t.Signal)), volts(k), 'RelTol', 1e-3);
            end
            testCase.verifyGreaterThan(abs(volts(1) - volts(2)) / volts(1), 0.1);
        end

        function recalibrationNeverOverwrites(testCase)
            b = CalibrationTestSupport.batch(testCase);
            loc = b.add_location("centre");
            [~, first] = CalibrationTestSupport.measured(b, loc.LocationId);
            f1 = fullfile(b.Folder, first.EsgcPath);
            bytes1 = fileread_bytes_(f1);
            [~, second] = CalibrationTestSupport.measured(b, loc.LocationId);
            testCase.verifyNotEqual(second.EsgcPath, first.EsgcPath);
            testCase.verifyEqual(fileread_bytes_(f1), bytes1);
            testCase.verifyEqual(stimgen.util.file_checksum(f1), first.Checksum);
            h = dir(fullfile(b.Folder, 'manifest_history', '*.json'));
            testCase.verifyEqual(numel(h), b.Revision - 1);
            testCase.verifyTrue(startsWith(second.EsgcPath, "calibrations/0002_centre_"));

            % The target name is refused if it somehow exists.
            sess = b.start_calibration(loc.LocationId, Adapter=IdentityRigAdapter(), ...
                Equipment=CalibrationTestSupport.equipment());
            CalibrationTestSupport.measure(sess);
            r = b.record(sess.CalibrationId);
            clash = fullfile(b.Folder, 'calibrations', ...
                sprintf('%04d_centre_*_%s.esgc', r.Sequence, extractBefore(r.CalibrationId, 9)));
            % Create every name the clock could give: the next ten seconds.
            t0 = b.Clock();
            for s = 0:20
                stamp = char(string(t0 + seconds(s), "yyyyMMdd'T'HHmmss'Z'"));
                fid = fopen(strrep(clash, '*', stamp), 'w'); fclose(fid);
            end
            testCase.verifyError(@() sess.complete(), 'stimgen:calibration:Batch:fileExists');
            testCase.verifyEqual(b.record(sess.CalibrationId).State, "InProgress");
        end

        function importBareFile(testCase)
            b = CalibrationTestSupport.batch(testCase);
            src = CalibrationTestSupport.esgc_file(testCase);
            before = stimgen.util.file_checksum(src);
            rec = b.import_esgc(src, Notes="old rig");
            testCase.verifyEqual(rec.Origin, "imported");
            testCase.verifyEqual(rec.State, "MeasurementComplete");
            testCase.verifyFalse(rec.EquipmentRecorded);
            testCase.verifyEqual(rec.LocationId, "");
            testCase.verifyEqual(rec.StateHistory(1).reason, "imported");
            testCase.verifyEqual(rec.ImportedFrom.checksum.value, char(before));
            testCase.verifyEqual(rec.Checksum, before);
            testCase.verifyEqual(rec.SampleRateHz, 48000);
            testCase.verifyEqual(stimgen.util.file_checksum(src), before);
            testCase.verifyEqual(b.find_by_checksum(upper(before)).CalibrationId, rec.CalibrationId);
            testCase.verifyEmpty(b.find_by_checksum(string(repmat('0', 1, 64))));

            % Not selectable until verified; verifiable like any record.
            testCase.verifyError(@() b.select(rec.CalibrationId), 'stimgen:calibration:Batch:notVerified');
            b.begin_verification(rec.CalibrationId);
            b.verify(rec.CalibrationId, Outcome="passed", Method="operator-attestation", ...
                Evidence=struct('Kind', "embedded-esgc", 'Field', "CalibrationData.toneTest"));
            sel = b.select(rec.CalibrationId);
            testCase.verifyClass(sel.Calibration, 'stimgen.StimCalibration');
            testCase.verifyFalse(sel.CompatibilityChecked);
            testCase.verifyError(@() b.import_esgc(fullfile(b.Folder, 'calibration_batch.json')), ...
                'stimgen:calibration:Batch:notEsgc');

            % Located import.
            loc = b.add_location("centre");
            rec2 = b.import_esgc(src, Location=loc.LocationId);
            testCase.verifyEqual(rec2.LocationId, loc.LocationId);
            testCase.verifyEqual(b.location_status(loc.LocationId).State, "MeasurementComplete");
        end

        function equipmentRecordsChangeNoNumber(testCase)
            b = CalibrationTestSupport.batch(testCase);
            la = b.add_location("A"); lb = b.add_location("B");
            eqA = CalibrationTestSupport.equipment();
            eqB = eqA;
            eqB.measurement.preamplifier.gainDb = 46;
            eqB.playback.amplifier.gainDb = -12;
            eqB.measurement.microphone.sensitivity.value = 99;
            eqB.measurement.microphone.capsuleDiameter.value = 12.7;
            recs = cell(1, 2);
            locs = {la, lb};
            eqs = {eqA, eqB};
            for k = 1:2
                sess = b.start_calibration(locs{k}.LocationId, Adapter=IdentityRigAdapter(), ...
                    Equipment=eqs{k});
                CalibrationTestSupport.measure(sess);
                recs{k} = sess.complete();
            end
            testCase.verifyNotEqual(recs{1}.EquipmentSetId, recs{2}.EquipmentSetId);
            engs = cellfun(@(r) stimgen.calibration.Engine.load(char(fullfile(b.Folder, r.EsgcPath))), ...
                recs, 'UniformOutput', false);
            testCase.verifyEqual(engs{1}.compute_adjusted_voltage("tone", 2500, 60), ...
                engs{2}.compute_adjusted_voltage("tone", 2500, 60));
            % engineSettings mirrors the file.
            for k = 1:2
                e = engs{k}; m = recs{k}.EngineSettings;
                testCase.verifyEqual(m.micSensitivityVPerPa, e.MicSensitivity);
                testCase.verifyEqual(m.referenceLevelDb, e.ReferenceLevel);
                testCase.verifyEqual(m.normativeDb, e.NormativeValue);
                testCase.verifyEqual(m.adcGainDb, e.AdcGain);
                testCase.verifyEqual(m.dacAttenuationDb, e.DacAttenuation);
                testCase.verifyEqual(m.toneLutSource, char(e.ToneLutSource));
                testCase.verifyEqual(m.micSensitivitySource, char(e.MicSensitivitySource));
            end
        end
    end
end

function b = fileread_bytes_(f)
fid = fopen(f); b = fread(fid, Inf, '*uint8').'; fclose(fid);
end
