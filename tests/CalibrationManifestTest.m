classdef CalibrationManifestTest < matlab.unittest.TestCase
    % The manifest: encode/decode, load equals what was written, equipment
    % round trip, no subject or animal anywhere, atomic writes under an
    % injected failure, and the integrity table of design note 4.4.

    methods (TestClassSetup)
        function addPaths(testCase)
            CalibrationTestSupport.addPaths(testCase);
        end
    end

    methods (Test)
        function loadEqualsWhatWasWritten(testCase)
            [b, folder] = testCase.populated_();
            [c, report] = stimgen.calibration.Batch.load(folder);
            testCase.verifyEqual(c.Revision, b.Revision);
            testCase.verifyEqual(c.BatchId, b.BatchId);
            testCase.verifyEqual(c.Name, b.Name);
            testCase.verifyEqual(enc_(c.Arena.toStruct()), enc_(b.Arena.toStruct()));
            testCase.verifyEqual(enc_(arrayfun(@(x) x.toStruct(), c.Locations, 'UniformOutput', false)), ...
                enc_(arrayfun(@(x) x.toStruct(), b.Locations, 'UniformOutput', false)));
            testCase.verifyEqual(enc_(arrayfun(@(x) x.toStruct(), c.Records, 'UniformOutput', false)), ...
                enc_(arrayfun(@(x) x.toStruct(), b.Records, 'UniformOutput', false)));
            testCase.verifyEqual(enc_(c.EquipmentSets), enc_(b.EquipmentSets));
            testCase.verifyEqual(string({report.Files.FileStatus}), "ok");
            testCase.verifyEqual(report.Orphans, strings(0, 1));
            % Checksums re-verify.
            r = c.Records(1);
            testCase.verifyEqual(stimgen.util.file_checksum(fullfile(folder, r.EsgcPath)), r.Checksum);
        end

        function textKeepsArraysAndNulls(testCase)
            [b, folder] = testCase.populated_();
            text = string(fileread(b.ManifestFile));
            testCase.verifyTrue(contains(text, '"formatVersion": "1.0"'));
            testCase.verifyTrue(contains(text, '"verifications": []'));
            testCase.verifyTrue(contains(text, '"measuredAt": null') || contains(text, '"supersededBy": null'));
            testCase.verifyTrue(~isempty(regexp(char(text), '"locations": \[\s*\{', 'once')));
            m = stimgen.calibration.manifest.decode(text);
            testCase.verifyEqual(stimgen.calibration.manifest.encode(m), text);
            testCase.verifyEmpty(stimgen.calibration.manifest.validate(m));
            testCase.verifyTrue(isfolder(fullfile(folder, 'calibrations')));
            % One-element arrays stay arrays.
            testCase.verifyClass(m.calibrations, 'cell');
            testCase.verifyClass(m.calibrations{1}.stateHistory, 'cell');
        end

        function equipmentRoundTripAndDeduplication(testCase)
            b = CalibrationTestSupport.batch(testCase);
            e = CalibrationTestSupport.equipment();
            id1 = b.add_equipment_set(e);
            id2 = b.add_equipment_set(e);
            testCase.verifyEqual(id1, id2);
            e.playback.amplifier.gainDb = 6;
            id3 = b.add_equipment_set(e);
            testCase.verifyNotEqual(id1, id3);
            testCase.verifyNumElements(b.EquipmentSets, 2);
            c = stimgen.calibration.Batch.load(b.Folder);
            testCase.verifyEqual(enc_(c.EquipmentSets), enc_(b.EquipmentSets));
            es = c.EquipmentSets{2};
            testCase.verifyEqual(es.playback.amplifier.gainDb, 6);
            testCase.verifyEqual(es.measurement.microphone.capsuleDiameter.unit, 'mm');
            bad = struct('playback', struct('speeker', struct()));
            testCase.verifyError(@() b.add_equipment_set(bad), 'stimgen:calibration:manifest:unknownEquipmentField');
        end

        function aGainIsANumber(testCase)
            % A gain typed as text was kept as text and later compared as
            % its character codes: '5' as 53 dB, and '20' as two numbers.
            norm = @stimgen.calibration.manifest.equipment_normalize;
            e = struct('playback', struct('amplifier', struct('gainDb', '20')));
            es = norm(e);
            testCase.verifyEqual(es.playback.amplifier.gainDb, 20);
            e.playback.amplifier.gainDb = "-6.5";
            es = norm(e);
            testCase.verifyEqual(es.playback.amplifier.gainDb, -6.5);
            for bad = {'20 dB', [10 20], 'high'}
                e.playback.amplifier.gainDb = bad{1};
                testCase.verifyError(@() norm(e), ...
                    'stimgen:calibration:manifest:badEquipmentValue');
            end
            p = struct('measurement', struct('preamplifier', struct('gainDb', 'x')));
            testCase.verifyError(@() norm(p), 'stimgen:calibration:manifest:badEquipmentValue');
        end

        function noSubjectOrAnimalAnywhere(testCase)
            [b, ~] = testCase.populated_();
            m = jsondecode(fileread(b.ManifestFile));
            keys = collect_keys_(m);
            testCase.verifyNotEmpty(keys);
            testCase.verifyFalse(any(contains(lower(keys), ["subject", "animal"])));
            for cls = ["stimgen.calibration.Batch", "stimgen.calibration.CalibrationRecord", ...
                       "stimgen.calibration.Location", "stimgen.calibration.Arena"]
                names = string({meta.class.fromName(cls).PropertyList.Name});
                testCase.verifyFalse(any(contains(lower(names), ["subject", "animal"])), cls);
            end
        end

        function failedWriteLeavesManifestAndStateUnchanged(testCase)
            [b, ~] = testCase.populated_();
            before = fileread_bytes_(b.ManifestFile);
            nLoc = numel(b.Locations); rev = b.Revision;
            faulty = FaultyFileOps();
            b.FileOps = faulty.ops();
            testCase.verifyError(@() b.add_location("never"), 'FaultyFileOps:injected');
            testCase.verifyEqual(fileread_bytes_(b.ManifestFile), before);
            testCase.verifyEqual(numel(b.Locations), nLoc);
            testCase.verifyEqual(b.Revision, rev);
            testCase.verifyEqual(numel(dir(fullfile(b.Folder, '_partial', '*.tmp'))), 0);
            % The same object then works.
            faulty.Fail = false;
            b.add_location("now");
            testCase.verifyEqual(numel(b.Locations), nLoc + 1);
            testCase.verifyEqual(b.Revision, rev + 1);
        end

        function staleTempIgnoredAndOrphanListed(testCase)
            [b, folder] = testCase.populated_();
            fid = fopen(fullfile(folder, '_partial', '.stale.tmp'), 'w'); fprintf(fid, 'junk'); fclose(fid);
            fid = fopen(fullfile(folder, '_partial', 'calibration_batch.x.json'), 'w'); fprintf(fid, '{'); fclose(fid);
            copyfile(fullfile(folder, b.Records(1).EsgcPath), fullfile(folder, 'calibrations', 'lost.esgc'));
            c = stimgen.calibration.Batch.load(folder);
            testCase.verifyEqual(c.Orphans, "calibrations/lost.esgc");
            testCase.verifyEqual(numel(c.Records), numel(b.Records));
            testCase.verifyTrue(isfile(fullfile(folder, 'calibrations', 'lost.esgc')));
            % An orphan can be adopted with import_esgc.
            rec = c.import_esgc(fullfile(folder, 'calibrations', 'lost.esgc'));
            testCase.verifyEqual(rec.Origin, "imported");
        end

        function missingFile(testCase)
            [b, folder] = testCase.populated_();
            r = b.Records(1);
            delete(fullfile(folder, r.EsgcPath));
            [c, report] = stimgen.calibration.Batch.load(folder);
            testCase.verifyEqual(report.Files(1).FileStatus, "missing");
            testCase.verifyEqual(c.Records(1).State, r.State);
            testCase.verifyError(@() c.load_calibration(r.CalibrationId), 'stimgen:calibration:Batch:fileMissing');
            % A calibration whose file is gone cannot be passed: a pass would
            % supersede the location's earlier Verified record and leave it
            % with nothing to play from. It can still be failed.
            c.begin_verification(r.CalibrationId);
            testCase.verifyError(@() c.verify(r.CalibrationId, Outcome="passed", ...
                Method="operator-attestation"), 'stimgen:calibration:Batch:fileMissing');
            testCase.verifyEqual(c.record(r.CalibrationId).State, "VerificationPending");
            rec = c.verify(r.CalibrationId, Outcome="failed", Method="operator-attestation");
            testCase.verifyEqual(rec.State, "Failed");
        end

        function changedFileFlaggedAndRefusedByDefault(testCase)
            [b, folder] = testCase.populated_();
            r = b.Records(1);
            % Make the record's checksum disagree with the (intact) file.
            text = fileread(b.ManifestFile);
            text = strrep(text, char(r.Checksum), repmat('0', 1, 64));
            fid = fopen(b.ManifestFile, 'w'); fwrite(fid, text); fclose(fid);
            [~, report] = stimgen.calibration.Batch.load(folder);
            testCase.verifyEqual(report.Files(1).FileStatus, "checksum-mismatch");
            [~, quick] = stimgen.calibration.Batch.load(folder, Verify="manifest");
            testCase.verifyEqual(quick.Files(1).FileStatus, "not-checked");
            c = stimgen.calibration.Batch.load(folder);
            [~, info] = c.load_calibration(r.CalibrationId);
            testCase.verifyFalse(info.ChecksumVerified);
            % Passing it needs the same explicit override select does.
            c.begin_verification(r.CalibrationId);
            testCase.verifyError(@() c.verify(r.CalibrationId, Outcome="passed", ...
                Method="operator-attestation"), 'stimgen:calibration:Batch:checksumMismatch');
            testCase.verifyEqual(c.record(r.CalibrationId).State, "VerificationPending");
            c.verify(r.CalibrationId, Outcome="passed", Method="operator-attestation", ...
                AllowChecksumMismatch=true);
            testCase.verifyError(@() c.select(r.CalibrationId), 'stimgen:calibration:Batch:checksumMismatch');
            sel = c.select(r.CalibrationId, AllowChecksumMismatch=true);
            testCase.verifyFalse(sel.ChecksumVerified);
            testCase.verifyEqual(sel.Warnings(1).kind, "checksum-mismatch");
        end

        function truncatedManifestAndRecovery(testCase)
            [b, folder] = testCase.populated_();
            good = fileread(b.ManifestFile);
            fid = fopen(b.ManifestFile, 'w'); fwrite(fid, good(1:floor(end/2))); fclose(fid);
            testCase.verifyError(@() stimgen.calibration.Batch.load(folder), 'stimgen:calibration:Batch:badManifest');
            [c, report] = stimgen.calibration.Batch.load(folder, Recover=true);
            testCase.verifyTrue(report.Recovered);
            testCase.verifyEqual(report.LostRevision, b.Revision);
            testCase.verifyLessThan(c.Revision - 0, b.Revision + 1);
            % The recovered batch can be written again, keeping the lost file.
            c.add_location("after recovery");
            testCase.verifyNotEmpty(dir(fullfile(folder, 'manifest_history', '*unreadable*')));
            d = stimgen.calibration.Batch.load(folder);
            testCase.verifyTrue(any([d.Locations.Label] == "after recovery"));
        end

        function unknownMajorVersion(testCase)
            [b, folder] = testCase.populated_();
            text = strrep(fileread(b.ManifestFile), '"formatVersion": "1.0"', '"formatVersion": "2.0"');
            fid = fopen(b.ManifestFile, 'w'); fwrite(fid, text); fclose(fid);
            testCase.verifyError(@() stimgen.calibration.Batch.load(folder, Recover=true), ...
                'stimgen:calibration:Batch:unsupportedFormat');
            m = stimgen.calibration.manifest.decode(string(text));
            testCase.verifyError(@() stimgen.calibration.manifest.migrate(m), ...
                'stimgen:calibration:manifest:unsupportedFormat');
            m.formatVersion = '1.7';      % a higher minor is fine
            testCase.verifyEqual(stimgen.calibration.manifest.migrate(m).formatVersion, '1.7');
        end

        function staleRevisionConflict(testCase)
            [~, folder] = testCase.populated_();
            b1 = stimgen.calibration.Batch.load(folder);
            b2 = stimgen.calibration.Batch.load(folder);
            b1.add_location("one");
            testCase.verifyError(@() b2.add_location("two"), 'stimgen:calibration:Batch:conflict');
            testCase.verifyFalse(any([b2.Locations.Label] == "two"));
        end

        function validationCatchesBrokenManifests(testCase)
            [b, ~] = testCase.populated_();
            m = stimgen.calibration.manifest.decode(string(fileread(b.ManifestFile)));
            bad = m; bad.calibrations{1}.state = 'Verified';
            testCase.verifyNotEmpty(stimgen.calibration.manifest.validate(bad));
            bad = m; bad.calibrations{1}.locationId = '00000000-dead-beef';
            testCase.verifyNotEmpty(stimgen.calibration.manifest.validate(bad));
            bad = m; bad.arena.units = 'furlong';
            testCase.verifyNotEmpty(stimgen.calibration.manifest.validate(bad));
            bad = rmfield(m, 'revision');
            testCase.verifyNotEmpty(stimgen.calibration.manifest.validate(bad));
        end
    end

    methods (Access = private)
        function [b, folder] = populated_(testCase)
            [b, folder] = CalibrationTestSupport.batch(testCase);
            la = b.add_location("A", Position=[10 10 12]);
            b.add_location("B");
            CalibrationTestSupport.measured(b, la.LocationId);
        end
    end
end

function t = enc_(x)
t = stimgen.calibration.manifest.encode(x);
end

function keys = collect_keys_(x)
keys = strings(0, 1);
if isstruct(x)
    for e = 1:numel(x)
        f = fieldnames(x);
        for k = 1:numel(f)
            keys(end+1, 1) = string(f{k}); %#ok<AGROW>
            keys = [keys; collect_keys_(x(e).(f{k}))]; %#ok<AGROW>
        end
    end
elseif iscell(x)
    for k = 1:numel(x), keys = [keys; collect_keys_(x{k})]; end %#ok<AGROW>
end
end

function b = fileread_bytes_(f)
fid = fopen(f); b = fread(fid, Inf, '*uint8').'; fclose(fid);
end
