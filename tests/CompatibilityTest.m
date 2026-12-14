classdef CompatibilityTest < matlab.unittest.TestCase
    % check_compatibility and TargetHardware (design note 6.1-6.3): each
    % mismatch gives its kind with expected and actual, a matching target
    % gives nothing, nothing ever throws or blocks, the sample-rate wording,
    % and Batch.select returning the warnings with the calibration.

    methods (TestClassSetup)
        function addPaths(testCase)
            CalibrationTestSupport.addPaths(testCase);
        end
    end

    methods (Test)
        function matchingTargetGivesNothing(testCase)
            [rec, es] = testCase.record_();
            w = stimgen.calibration.check_compatibility(rec, testCase.target_(), EquipmentSet=es);
            testCase.verifyEmpty(w);
            testCase.verifyEqual(sort(fieldnames(w)).', sort({'kind', 'expected', 'actual', 'message', 'field'}));
        end

        function speakerChannelAmplifierAndGain(testCase)
            [rec, es] = testCase.record_();
            t = testCase.target_();
            t.Speaker.LabId = "S-021";
            t.OutputChannel = "2";
            t.Amplifier.Serial = "AMP-9";
            t.Amplifier.GainDb = 6;
            w = stimgen.calibration.check_compatibility(rec, t, EquipmentSet=es);
            testCase.verifyEqual([w.kind].', ["speaker"; "output-channel"; "amplifier-unit"; "amplifier-gain"]);
            testCase.verifyEqual(w(1).expected, "S-017");
            testCase.verifyEqual(w(1).actual, "S-021");
            testCase.verifyTrue(contains(w(1).message, "S-017") && contains(w(1).message, "S-021"));
            testCase.verifyEqual(w(1).field, "playback.speaker");
            testCase.verifyEqual(w(2).expected, "1"); testCase.verifyEqual(w(2).actual, "2");
            testCase.verifyEqual(w(3).expected, "AMP-1"); testCase.verifyEqual(w(3).actual, "AMP-9");
            testCase.verifyEqual(w(4).expected, "0"); testCase.verifyEqual(w(4).actual, "6");
            % Case and spacing do not matter.
            t2 = testCase.target_();
            t2.Speaker.Make = " exampleaudio ";
            testCase.verifyEmpty(stimgen.calibration.check_compatibility(rec, t2, EquipmentSet=es));
        end

        function sampleRateWithEqualiserSaysWhatItMeans(testCase)
            [rec, es] = testCase.record_();
            rec.content.equalizer = struct('designed', true, 'sampleRateHz', 97656.25, 'frequencyRangeHz', [500 40000]);
            t = testCase.target_(); t.SampleRateHz = 195312.5;
            w = stimgen.calibration.check_compatibility(rec, t, EquipmentSet=es);
            testCase.verifyEqual(numel(w), 1);
            testCase.verifyEqual(w.kind, "sample-rate");
            testCase.verifyEqual(w.expected, "97656.25");
            testCase.verifyEqual(w.actual, "195312.5");
            testCase.verifySubstring(w.message, "designed for the calibration's sample rate, 97656.25 Hz");
            testCase.verifySubstring(w.message, "the device runs at 195312.5 Hz");
            testCase.verifySubstring(w.message, "not resampled or redesigned");
            testCase.verifySubstring(w.message, "shifted by the factor 2.0");
            testCase.verifySubstring(w.message, "not reliable");
        end

        function sampleRateWithoutEqualiser(testCase)
            [rec, es] = testCase.record_();
            t = testCase.target_(); t.SampleRateHz = 96000;
            w = stimgen.calibration.check_compatibility(rec, t, EquipmentSet=es);
            testCase.verifyEqual(w.kind, "sample-rate");
            testCase.verifySubstring(w.message, "measured at 48000 Hz");
            testCase.verifySubstring(w.message, "tone table");
            testCase.verifySubstring(w.message, "was not measured");
            % Within 1e-6 is the same rate.
            t.SampleRateHz = 48000 * (1 + 1e-8);
            testCase.verifyEmpty(stimgen.calibration.check_compatibility(rec, t, EquipmentSet=es));
        end

        function bareImportHasNoEquipmentToCompare(testCase)
            [rec, ~] = testCase.record_();
            rec.equipmentRecorded = false;
            rec.equipmentSetId = [];
            t = testCase.target_(); t.Speaker.LabId = "other"; t.SampleRateHz = 96000;
            w = stimgen.calibration.check_compatibility(rec, t);
            testCase.verifyEqual([w.kind].', ["no-equipment-record"; "sample-rate"]);
            testCase.verifyTrue(contains(w(1).message, "no equipment record"));
        end

        function unknownValuesAreUnrecordedNotMismatched(testCase)
            [rec, es] = testCase.record_();
            t = testCase.target_();
            t.Amplifier.Serial = "";
            t.Amplifier.GainDb = NaN;
            w = stimgen.calibration.check_compatibility(rec, t, EquipmentSet=es);
            testCase.verifyEqual([w.kind].', ["unrecorded-field"; "unrecorded-field"]);
            testCase.verifyEqual([w.field].', ["playback.amplifier.serial"; "playback.amplifier.gainDb"]);
            testCase.verifyEqual(w(1).actual, "(not recorded)");
            testCase.verifyEqual(w(1).expected, "AMP-1");
            % Without the kind in Kinds they are silent.
            w = stimgen.calibration.check_compatibility(rec, t, EquipmentSet=es, ...
                Kinds=["speaker", "sample-rate"]);
            testCase.verifyEmpty(w);
        end

        function outputAttenuationIsOffByDefault(testCase)
            [rec, es] = testCase.record_();
            t = testCase.target_(); t.Dac.AttenuationDb = 20;
            testCase.verifyEmpty(stimgen.calibration.check_compatibility(rec, t, EquipmentSet=es));
            w = stimgen.calibration.check_compatibility(rec, t, EquipmentSet=es, Kinds="output-attenuation");
            testCase.verifyEqual(w.kind, "output-attenuation");
        end

        function equipmentSetIsRequiredWhenRecorded(testCase)
            [rec, ~] = testCase.record_();
            testCase.verifyError(@() stimgen.calibration.check_compatibility(rec, testCase.target_()), ...
                'stimgen:calibration:check_compatibility:equipmentSetRequired');
        end

        function selectReturnsWarningsAndTheCalibration(testCase)
            b = CalibrationTestSupport.batch(testCase);
            loc = b.add_location("centre");
            rec = CalibrationTestSupport.verified(b, loc.LocationId);
            match = stimgen.calibration.TargetHardware( ...
                Speaker=struct('Make', "ExampleAudio", 'Model', "SP-30", 'LabId', "S-017"), ...
                OutputChannel="1", ...
                Amplifier=struct('Make', "ExampleAudio", 'Model', "AMP-4", 'Serial', "AMP-1", 'GainDb', 0), ...
                SampleRateHz=48000);
            sel = b.select(rec.CalibrationId, Target=match);
            testCase.verifyTrue(sel.CompatibilityChecked);
            testCase.verifyEmpty(sel.Warnings);
            testCase.verifyClass(sel.Calibration, 'stimgen.StimCalibration');
            wrong = match; wrong.SampleRateHz = 96000; wrong.Speaker.LabId = "S-099";
            sel = b.select(rec.CalibrationId, Target=wrong);
            testCase.verifyEqual([sel.Warnings.kind].', ["speaker"; "sample-rate"]);
            testCase.verifyClass(sel.Calibration, 'stimgen.StimCalibration');
        end

        function targetHardwareFillsUnknowns(testCase)
            t = stimgen.calibration.TargetHardware(SampleRateHz=48000);
            testCase.verifyEqual(t.Speaker.LabId, "");
            testCase.verifyTrue(isnan(t.Amplifier.GainDb));
            testCase.verifyEqual(t.OutputChannel, "");
            testCase.verifyTrue(isnan(stimgen.calibration.TargetHardware().SampleRateHz));
        end
    end

    methods (Access = private)
        function t = target_(~)
            t = stimgen.calibration.TargetHardware( ...
                Speaker=struct('Make', "ExampleAudio", 'Model', "SP-30", 'LabId', "S-017"), ...
                OutputChannel="1", ...
                Amplifier=struct('Make', "ExampleAudio", 'Model', "AMP-4", 'Serial', "AMP-1", 'GainDb', 0), ...
                SampleRateHz=48000);
        end

        function [rec, es] = record_(~)
            es = stimgen.calibration.manifest.equipment_normalize(CalibrationTestSupport.equipment());
            rec = struct('equipmentRecorded', true, 'sampleRateHz', 48000, ...
                'content', struct('equalizer', struct('designed', false, 'sampleRateHz', [], 'frequencyRangeHz', [])), ...
                'engineSettings', struct('dacAttenuationDb', 0));
        end
    end
end
