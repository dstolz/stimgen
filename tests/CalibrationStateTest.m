classdef CalibrationStateTest < matlab.unittest.TestCase
    % The state machine of design note 2.5: every method from every state,
    % table-driven against Batch.allowed_transitions; only Verified records
    % are selectable; verification evidence and supersession.

    properties (Constant)
        States = ["InProgress", "MeasurementComplete", "VerificationPending", ...
                  "Verified", "Failed", "Superseded"]
    end
    properties
        EsgcFile
    end

    methods (TestClassSetup)
        function addPaths(testCase)
            CalibrationTestSupport.addPaths(testCase);
        end
        function measureOnce(testCase)
            testCase.EsgcFile = CalibrationTestSupport.esgc_file(testCase);
        end
    end

    methods (Test)
        function everyMethodFromEveryState(testCase)
            methods = { ...
                "begin_verification", "VerificationPending", @(b, id) b.begin_verification(id); ...
                "cancel_verification", "MeasurementComplete", @(b, id) b.cancel_verification(id); ...
                "verify passed", "Verified", @(b, id) b.verify(id, Outcome="passed", Method="operator-attestation"); ...
                "verify failed", "Failed", @(b, id) b.verify(id, Outcome="failed", Method="operator-attestation"); ...
                "mark_failed", "Failed", @(b, id) b.mark_failed(id, "because"); ...
                "supersede", "Superseded", @(b, id) b.supersede(id, Reason="because")};
            t = stimgen.calibration.Batch.allowed_transitions();
            testCase.verifyEqual(numel(t), 9);
            for s = testCase.States
                for m = 1:size(methods, 1)
                    b = CalibrationTestSupport.batch(testCase);
                    id = testCase.recordIn_(b, s);
                    allowed = any([t.From] == s & [t.To] == methods{m, 2});
                    % InProgress -> MeasurementComplete belongs to the session, not to cancel_verification.
                    if methods{m, 1} == "cancel_verification"
                        allowed = (s == "VerificationPending");
                    end
                    label = s + " via " + methods{m, 1};
                    if allowed
                        rec = methods{m, 3}(b, id);
                        testCase.verifyEqual(rec.State, methods{m, 2}, label);
                        testCase.verifyEqual(rec.StateHistory(end).to, methods{m, 2}, label);
                        testCase.verifyEqual(rec.StateHistory(end).from, s, label);
                        testCase.verifyEqual(rec.StateHistory(end).by, "jdoe", label);
                    else
                        testCase.verifyError(@() methods{m, 3}(b, id), ...
                            'stimgen:calibration:Batch:badTransition', label);
                        testCase.verifyEqual(b.record(id).State, s, label);
                    end
                end
            end
        end

        function onlyVerifiedIsSelectable(testCase)
            for s = testCase.States
                b = CalibrationTestSupport.batch(testCase);
                id = testCase.recordIn_(b, s);
                if s == "Verified"
                    sel = b.select(id);
                    testCase.verifyClass(sel.Calibration, 'stimgen.StimCalibration');
                    testCase.verifyTrue(sel.ChecksumVerified);
                    testCase.verifyEmpty(sel.Warnings);
                    testCase.verifyFalse(sel.CompatibilityChecked);
                    testCase.verifyEqual(sel.Record.State, "Verified");
                else
                    testCase.verifyError(@() b.select(id), 'stimgen:calibration:Batch:notVerified', char(s));
                end
            end
        end

        function verifiedSelectableWhileAnotherLocationIsInProgress(testCase)
            b = CalibrationTestSupport.batch(testCase);
            id = testCase.recordIn_(b, "Verified");
            testCase.recordIn_(b, "InProgress");
            before = b.Revision;
            sel = b.select(id);
            testCase.verifyEqual(sel.Record.CalibrationId, id);
            testCase.verifyEqual(b.Revision, before);       % selection is a use, not a state
        end

        function reasonsAreRequired(testCase)
            b = CalibrationTestSupport.batch(testCase);
            id = testCase.recordIn_(b, "MeasurementComplete");
            testCase.verifyError(@() b.mark_failed(id, ""), 'stimgen:calibration:Batch:reasonRequired');
            testCase.verifyError(@() b.supersede(id), 'stimgen:calibration:Batch:reasonRequired');
            testCase.verifyEqual(b.record(id).State, "MeasurementComplete");
        end

        function verifyingANewerRecordSupersedesTheOlder(testCase)
            b = CalibrationTestSupport.batch(testCase);
            loc = b.add_location("centre");
            first = testCase.verifiedAt_(b, loc.LocationId);
            second = testCase.verifiedAt_(b, loc.LocationId);
            testCase.verifyEqual(b.record(first).State, "Superseded");
            testCase.verifyEqual(b.record(first).SupersededBy, second);
            testCase.verifyEqual(b.record(second).State, "Verified");
            testCase.verifyEqual(b.location_status(loc.LocationId).CalibrationId, second);
            testCase.verifyTrue(b.location_status(loc.LocationId).HasVerified);
            % Invalidating without a successor.
            r = b.supersede(second, Reason="mic dropped");
            testCase.verifyEqual(r.SupersededBy, "");
            testCase.verifyEqual(b.location_status(loc.LocationId).HasVerified, false);
            recs = b.records_at(loc.LocationId);
            testCase.verifyEqual(recs(1).CalibrationId, first);
        end

        function supersedeNamesItsSuccessor(testCase)
            b = CalibrationTestSupport.batch(testCase);
            a = testCase.recordIn_(b, "MeasurementComplete");
            c = testCase.recordIn_(b, "MeasurementComplete");
            r = b.supersede(a, Reason="replaced", By=c);
            testCase.verifyEqual(r.SupersededBy, c);
            testCase.verifyError(@() b.supersede(c, Reason="x", By="nope"), 'stimgen:calibration:Batch:unknownCalibration');
        end

        function verificationEvidence(testCase)
            b = CalibrationTestSupport.batch(testCase);
            id = testCase.recordIn_(b, "VerificationPending");
            data = struct('max_abs_error_db', 0.8, 'passed', true);
            rec = b.verify(id, Outcome="passed", Method="Engine.test_tones", ...
                Result=struct('maxAbsErrorDb', 0.8, 'when', datetime(2026, 1, 2)), ...
                Criteria=struct('toleranceDb', 3), ...
                Evidence=struct('Kind', "sidecar-mat", 'Data', data), Operator="other");
            v = rec.Verifications(1);
            testCase.verifyEqual(string(v.outcome), "passed");
            testCase.verifyEqual(string(v.operator), "other");
            testCase.verifyEqual(string(v.evidence.kind), "sidecar-mat");
            f = fullfile(b.Folder, v.evidence.path);
            testCase.verifyTrue(isfile(f));
            testCase.verifyEqual(string(v.evidence.checksum.value), stimgen.util.file_checksum(f));
            testCase.verifyEqual(load(f).max_abs_error_db, 0.8);
            % The .esgc itself was not touched.
            testCase.verifyEqual(stimgen.util.file_checksum(fullfile(b.Folder, rec.EsgcPath)), rec.Checksum);
            % The evidence survives a reload.
            c = stimgen.calibration.Batch.load(b.Folder);
            testCase.verifyEqual(string(c.record(id).Verifications(1).evidence.path), string(v.evidence.path));
            testCase.verifyError(@() b.verify(id, Outcome="passed", Method="x"), 'stimgen:calibration:Batch:badTransition');
        end

        function failedVerificationFailsTheRecord(testCase)
            b = CalibrationTestSupport.batch(testCase);
            id = testCase.recordIn_(b, "VerificationPending");
            rec = b.verify(id, Outcome="failed", Method="Engine.test_tones", Note="3 dB exceeded");
            testCase.verifyEqual(rec.State, "Failed");
            testCase.verifyEqual(rec.StateHistory(end).reason, "3 dB exceeded");
        end
    end

    methods (Access = private)
        function id = recordIn_(testCase, b, state)
            loc = b.add_location("loc" + (numel(b.Locations) + 1));
            if state == "InProgress"
                sess = b.start_calibration(loc.LocationId, Adapter=IdentityRigAdapter());
                id = sess.CalibrationId;
                return
            end
            id = b.import_esgc(testCase.EsgcFile, Location=loc.LocationId).CalibrationId;
            switch state
                case "VerificationPending", b.begin_verification(id);
                case "Verified", b.begin_verification(id);
                    b.verify(id, Outcome="passed", Method="operator-attestation");
                case "Failed", b.mark_failed(id, "bad");
                case "Superseded", b.supersede(id, Reason="old");
            end
        end

        function id = verifiedAt_(testCase, b, locId)
            id = b.import_esgc(testCase.EsgcFile, Location=locId).CalibrationId;
            b.begin_verification(id);
            b.verify(id, Outcome="passed", Method="operator-attestation");
        end
    end
end
