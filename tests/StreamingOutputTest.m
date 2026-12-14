classdef StreamingOutputTest < matlab.unittest.TestCase
    % stimgen.stream.StreamingOutput and stimgen.stream.SimulatedOutput:
    % what the contract promises and the simulator keeps. Everything runs in
    % deterministic mode (the test calls advance) except the real-time test,
    % which injects a fake clock, so nothing sleeps and nothing is random.
    % The sample rate is 1000 Hz so a ramp of 0.01 s is 10 samples.
    %
    % Run from the repository root:
    %   addpath(pwd); results = runtests('tests/StreamingOutputTest.m');
    % See tests/README.md.

    properties (Constant)
        Fs = 1000
        Ring = 100
    end

    methods (TestClassSetup)
        function addPackageRoot(testCase)
            root = fileparts(fileparts(mfilename('fullpath')));
            testCase.applyFixture(matlab.unittest.fixtures.PathFixture(root));
        end
    end

    % ------------------------------------------------------------------ %
    methods (Test)

        % ---- ring ----------------------------------------------------- %
        function writeConsumeRoundTrip(testCase)
            out = testCase.make_();
            y = (1:50)' / 7;
            testCase.verifyEqual(out.write(y), 50);
            out.start; out.gate(true, 0);
            out.advance_samples(50);
            testCase.verifyEqual(out.Played, y);
            s = out.status;
            testCase.verifyEqual([s.WriteIndex s.PlayIndex s.PlayedSamples], [50 50 50]);
        end

        function nothingConsumedWithoutAdvance(testCase)
            out = testCase.make_();
            out.write((1:20)'); out.start; out.gate(true, 0);
            testCase.verifyEmpty(out.Played);
            testCase.verifyEqual(out.status.PlayIndex, 0);
        end

        function ringWraps(testCase)
            out = testCase.make_();
            data = (1:150)';
            out.start; out.gate(true, 0);
            testCase.verifyEqual(out.write(data(1:80)), 80);
            out.advance_samples(60);
            % WriteIndex 80 -> 150 crosses slot 100: a wrapping write.
            testCase.verifyEqual(out.write(data(81:150)), 70);
            out.advance_samples(90);
            testCase.verifyEqual(out.Played, data);
            s = out.status;
            testCase.verifyEqual([s.WriteIndex s.PlayIndex], [150 150]);
        end

        function writeNeverOverwritesUnplayedData(testCase)
            out = testCase.make_();
            data = (1:300)';
            testCase.verifyEqual(out.write(data(1:100)), 100);      % ring full
            testCase.verifyEqual(out.write(data(101:110)), 0);
            out.start; out.gate(true, 0);
            out.advance_samples(30);
            n = out.write(data(101:200));                           % only 30 fit
            testCase.verifyEqual(n, 30);
            out.advance_samples(100);
            testCase.verifyEqual(out.Played, data(1:130));
        end

        % ---- played count ---------------------------------------------- %
        function playedExcludesSilenceAndGateClosedTime(testCase)
            out = testCase.make_();
            out.write(ones(10, 1)); out.start;
            out.advance_samples(20);                    % gate closed
            s = out.status;
            testCase.verifyEqual([s.PlayedSamples s.PlayIndex s.UnderrunSamples], [0 0 0]);
            testCase.verifyFalse(s.UnderrunLatched);
            out.gate(true, 0);
            out.advance_samples(25);                    % 10 data, 15 silence
            s = out.status;
            testCase.verifyEqual(s.PlayedSamples, 10);
            testCase.verifyEqual(s.UnderrunSamples, 15);
            testCase.verifyTrue(s.UnderrunLatched);
            testCase.verifyEqual(numel(out.Played), 10);
        end

        function closingRampShapeAndLength(testCase)
            out = testCase.make_();
            out.write(ones(100, 1)); out.start; out.gate(true, 0);
            out.advance_samples(10);
            out.gate(false, 0.02);                      % 20 samples
            testCase.verifyEqual(out.status.GateState, "Closing");
            out.advance_samples(19);
            testCase.verifyEqual(out.status.GateState, "Closing");
            out.advance_samples(1);
            s = out.status;
            testCase.verifyEqual(s.GateState, "Closed");
            % The ramp samples count as played; GateRampStartPlayed marks the start.
            testCase.verifyEqual(s.PlayedSamples, 30);
            testCase.verifyEqual(s.GateRampStartPlayed, 10);
            y = out.Played;
            testCase.verifyEqual(y(1:10), ones(10, 1));
            expected = cos(pi/2 * (0:19)' / 20).^2;
            testCase.verifyEqual(y(11:30), expected, 'AbsTol', 1e-15);
            testCase.verifyEqual(y(11), 1);
            testCase.verifyTrue(all(diff(y(11:30)) < 0));
            % Exactly nothing after the ramp: no sample is taken or delivered.
            out.advance_samples(200);
            s = out.status;
            testCase.verifyEqual([s.PlayedSamples s.PlayIndex s.UnderrunSamples], [30 30 0]);
            testCase.verifyEqual(numel(out.Played), 30);
        end

        function linearShapeIsAvailable(testCase)
            out = stimgen.stream.SimulatedOutput;
            out.open(struct('Fs', testCase.Fs, 'RingLength', testCase.Ring, 'GateShape', "linear"));
            out.arm; out.write(ones(40, 1)); out.start; out.gate(true, 0);
            out.gate(false, 0.01);
            out.advance_samples(10);
            testCase.verifyEqual(out.Played, 1 - (0:9)'/10, 'AbsTol', 1e-15);
        end

        function openingIsInstantWithZeroRamp(testCase)
            out = testCase.make_();
            y = (1:20)' + 0.5;
            out.write(y); out.start;
            out.gate(true, 0);
            testCase.verifyEqual(out.status.GateState, "Open");
            out.advance_samples(1);
            testCase.verifyEqual(out.Played, y(1));    % first sample unscaled
        end

        function openingRampWorks(testCase)
            out = testCase.make_();
            out.write(ones(40, 1)); out.start;
            out.gate(true, 0.01);
            testCase.verifyEqual(out.status.GateState, "Opening");
            out.advance_samples(20);
            testCase.verifyEqual(out.status.GateState, "Open");
            y = out.Played;
            testCase.verifyEqual(y(1:10), sin(pi/2 * (0:9)'/10).^2, 'AbsTol', 1e-15);
            testCase.verifyEqual(y(11:20), ones(10, 1));
        end

        function gateStaysAsSetAfterArmAndHalt(testCase)
            out = testCase.make_();
            out.write(ones(10, 1)); out.start; out.gate(true, 0);
            out.halt;
            testCase.verifyEqual(out.status.GateState, "Closed");   % closed first
            testCase.verifyEqual(out.status.State, "Open");
            out.advance_samples(50);
            testCase.verifyEqual(out.status.PlayedSamples, 0);      % halted: nothing taken
        end

        % ---- underrun -------------------------------------------------- %
        function underrunLatchesSilencesAndNeverReplays(testCase)
            out = testCase.make_();
            first = (1:10)';
            out.write(first); out.start; out.gate(true, 0);
            out.advance_samples(15);
            s = out.status;
            testCase.verifyTrue(s.UnderrunLatched);
            testCase.verifyEqual(s.UnderrunSamples, 5);
            % Data written after the latch is not played: silence until arm.
            out.write((11:20)');
            out.advance_samples(10);
            s = out.status;
            testCase.verifyEqual(s.UnderrunSamples, 15);
            testCase.verifyEqual(s.PlayedSamples, 10);
            testCase.verifyEqual(s.PlayIndex, 10);
            testCase.verifyEqual(out.Played, first);               % no stale replay
        end

        function armClearsUnderrunAndFlushes(testCase)
            out = testCase.make_();
            out.write((1:10)'); out.start; out.gate(true, 0);
            out.advance_samples(15);
            testCase.verifyTrue(out.status.UnderrunLatched);
            out.arm;
            s = out.status;
            testCase.verifyFalse(s.UnderrunLatched);
            testCase.verifyEqual([s.WriteIndex s.PlayIndex], [0 0]);
            testCase.verifyEqual(s.State, "Armed");
            testCase.verifyEqual(s.UnderrunSamples, 5);            % cumulative
            fresh = (101:105)';
            out.write(fresh); out.start;
            out.advance_samples(5);
            testCase.verifyEqual(out.Played(end-4:end), fresh);
            testCase.verifyEqual(out.status.PlayedSamples, 15);
        end

        function injectUnderrunLatches(testCase)
            out = testCase.make_();
            out.write(ones(30, 1)); out.start; out.gate(true, 0);
            out.advance_samples(5);
            out.inject_underrun;
            out.advance_samples(10);
            s = out.status;
            testCase.verifyTrue(s.UnderrunLatched);
            testCase.verifyEqual([s.PlayedSamples s.UnderrunSamples], [5 10]);
        end

        function stallLongerThanTheLeadUnderruns(testCase)
            out = testCase.make_();
            out.write(ones(20, 1)); out.start; out.gate(true, 0);
            out.inject_stall(0.05);                     % 50 samples with no writer
            s = out.status;
            testCase.verifyEqual([s.PlayedSamples s.UnderrunSamples], [20 30]);
            testCase.verifyTrue(s.UnderrunLatched);
        end

        function stallShorterThanTheLeadDoesNot(testCase)
            out = testCase.make_();
            out.write(ones(60, 1)); out.start; out.gate(true, 0);
            out.inject_stall(0.05);
            s = out.status;
            testCase.verifyFalse(s.UnderrunLatched);
            testCase.verifyEqual(s.UnderrunSamples, 0);
        end

        function playedCountSurvivesPauseSequence(testCase)
            % The pause the engine performs: gate closed with a ramp, halt,
            % arm (discards the ring), then a new segment.
            out = testCase.make_();
            out.write(ones(60, 1)); out.start; out.gate(true, 0);
            out.advance_samples(20);
            out.gate(false, 0.01);
            out.advance_samples(10);
            testCase.verifyEqual(out.status.GateState, "Closed");
            n1 = out.status.PlayedSamples;
            testCase.verifyEqual(n1, 30);
            out.halt; out.arm;
            s = out.status;
            testCase.verifyEqual(s.PlayedSamples, n1);              % survives arm
            testCase.verifyEqual([s.WriteIndex s.PlayIndex], [0 0]);
            out.write(2 * ones(10, 1)); out.start; out.gate(true, 0);
            out.advance_samples(10);
            testCase.verifyEqual(out.status.PlayedSamples, n1 + 10);
            testCase.verifyEqual(out.Played(end-9:end), 2 * ones(10, 1));
        end

        % ---- watchdogs ------------------------------------------------- %
        function maxSamplesStopsTheOutputWithoutARamp(testCase)
            out = testCase.make_(struct('MaxSamples', 25));
            out.write((1:100)'); out.start; out.gate(true, 0);
            out.advance_samples(100);
            s = out.status;
            testCase.verifyEqual(s.Watchdog, "MaxSamples");
            testCase.verifyEqual(s.GateState, "Closed");
            testCase.verifyEqual(s.State, "Open");                  % halted
            testCase.verifyEqual(s.PlayedSamples, 25);
            testCase.verifyEqual(out.Played, (1:25)');              % unramped
            testCase.verifyError(@() out.start, 'stimgen:stream:WatchdogTripped');
            out.arm;
            testCase.verifyEqual(out.status.Watchdog, "None");
            testCase.verifyError(@() out.start, 'stimgen:stream:WatchdogTripped');
        end

        function heartbeatKeepsTheOutputGoing(testCase)
            out = testCase.make_(struct('HeartbeatTimeout', 0.05));
            out.write(ones(100, 1)); out.start; out.gate(true, 0);
            out.advance_samples(40);
            out.heartbeat;
            out.advance_samples(40);
            testCase.verifyEqual(out.status.Watchdog, "None");
            out.advance_samples(30);                    % 50 samples without one
            s = out.status;
            testCase.verifyEqual(s.Watchdog, "Heartbeat");
            testCase.verifyEqual(s.GateState, "Closed");
            testCase.verifyEqual(s.State, "Open");
            testCase.verifyEqual(s.PlayedSamples, 90);
        end

        function droppedHeartbeatTripsTheWatchdog(testCase)
            out = testCase.make_(struct('HeartbeatTimeout', 0.05));
            out.write(ones(100, 1)); out.start; out.gate(true, 0);
            out.drop_heartbeat;
            for k = 1:6
                out.advance_samples(10);
                out.heartbeat;                          % ignored
            end
            testCase.verifyEqual(out.status.Watchdog, "Heartbeat");
            testCase.verifyEqual(out.status.PlayedSamples, 50);
        end

        % ---- stop ------------------------------------------------------ %
        function stopNeverThrowsAndConfirms(testCase)
            out = stimgen.stream.SimulatedOutput;
            testCase.verifyTrue(out.stop());                        % not even open
            out.open(struct('Fs', testCase.Fs, 'RingLength', testCase.Ring));
            out.arm; out.write(ones(50, 1)); out.start; out.gate(true, 0);
            out.advance_samples(10);
            testCase.verifyTrue(out.stop());
            testCase.verifyTrue(out.stop());                        % twice
            s = out.status;
            testCase.verifyEqual(s.GateState, "Closed");
            testCase.verifyEqual(s.PlayedSamples, 10);
            out.advance_samples(10);
            testCase.verifyEqual(out.status.PlayedSamples, 10);
        end

        function stopAfterDisconnectReturnsFalse(testCase)
            out = testCase.make_();
            out.write(ones(50, 1)); out.start; out.gate(true, 0);
            out.advance_samples(10);
            out.inject_disconnect;
            testCase.verifyFalse(out.stop());
            s = out.status;
            testCase.verifyFalse(s.Connected);
            testCase.verifyEqual(s.State, "Faulted");
            testCase.verifyEqual(s.PlayedSamples, 10);
            testCase.verifyError(@() out.write(1), 'stimgen:stream:HardwareLost');
            testCase.verifyError(@() out.gate(true, 0), 'stimgen:stream:HardwareLost');
            testCase.verifyError(@() out.heartbeat, 'stimgen:stream:HardwareLost');
            out.advance_samples(10);                                % nothing consumed
            testCase.verifyEqual(out.status.PlayedSamples, 10);
            testCase.verifyFalse(out.stop());
            testCase.verifyFalse(out.stop());
            out.close;                                              % still never throws
            out.inject_reconnect;
            info = out.open(struct('Fs', testCase.Fs, 'RingLength', testCase.Ring));
            testCase.verifyEqual(info.Fs, testCase.Fs);
            testCase.verifyTrue(out.status.Connected);
        end

        % ---- status ---------------------------------------------------- %
        function statusSnapshotIsConsistent(testCase)
            out = testCase.make_();
            names = fieldnames(stimgen.stream.StreamingOutput.empty_status());
            out.write(ones(70, 1)); out.start; out.gate(true, 0);
            for k = 1:6
                out.advance_samples(13);
                out.write(ones(11, 1));
                s = out.status;
                testCase.verifyEqual(fieldnames(s), names);
                testCase.verifyEqual(s.WriteIndex - s.PlayIndex, 70 + 11*k - 13*k);
                testCase.verifyEqual(s.PlayedSamples, s.PlayIndex);  % gate open all along
                testCase.verifyTrue(s.Connected);
                testCase.verifyEqual(s.CountSource, "hardware");
                testCase.verifyEqual(s.CountUncertainty, 0);
                testCase.verifyTrue(isfinite(s.Mono) && isfinite(s.Wall));
            end
            testCase.verifyTrue(isnan(testCase.make_().status.GateRampStartPlayed));
        end

        function playedCapIsEnforcedAndFlagged(testCase)
            out = testCase.make_();
            out.PlayedCap = 20;
            y = (1:50)';
            out.write(y); out.start; out.gate(true, 0);
            testCase.verifyFalse(out.PlayedCapReached);
            out.advance_samples(50);
            testCase.verifyTrue(out.PlayedCapReached);
            testCase.verifyEqual(out.Played, y(1:20));
            testCase.verifyEqual(out.status.PlayedSamples, 50);     % the count is not capped
        end

        function playedGrowsBeyondTheInitialBuffer(testCase)
            out = stimgen.stream.SimulatedOutput;
            out.open(struct('Fs', 48000, 'RingLength', 10000));
            out.arm; out.start; out.gate(true, 0);
            data = (1:150000)';
            done = 0;
            while done < numel(data)
                done = done + out.write(data(done+1:min(done+10000, end)));
                out.advance_samples(10000);
            end
            testCase.verifyEqual(out.Played, data);
            testCase.verifyFalse(out.PlayedCapReached);
        end

        % ---- real time ------------------------------------------------- %
        function realTimeFollowsTheInjectedClock(testCase)
            % Times are whole multiples of 1/1024 s, exact in binary, so the
            % sample counts below are not at the mercy of rounding.
            fs = 1024; base = 128;
            t = containers.Map({'now'}, {base});
            at = @(samples) base + samples / fs;
            out = stimgen.stream.SimulatedOutput('RealTime', true, 'Clock', @() t('now'));
            out.open(struct('Fs', fs, 'RingLength', testCase.Ring, 'HeartbeatTimeout', 200 / fs));
            out.arm; out.write((1:60)'); out.gate(true, 0);
            t('now') = at(512);
            testCase.verifyEqual(out.status.PlayedSamples, 0);      % not started
            out.start;
            t('now') = at(512 + 10);
            testCase.verifyEqual(out.status.PlayedSamples, 10);
            t('now') = at(512 + 12.5);                              % 12.5 samples in
            testCase.verifyEqual(out.status.PlayedSamples, 12);
            t('now') = at(512 + 13.5);                              % the half sample is carried
            testCase.verifyEqual(out.status.PlayedSamples, 13);
            testCase.verifyEqual(out.Played, (1:13)');
            % A write sees the time that passed (40 samples gone: 80 free).
            t('now') = at(512 + 40);
            testCase.verifyEqual(out.write((61:100)'), 40);
            testCase.verifyEqual(out.status.PlayedSamples, 40);
            % The heartbeat watchdog follows the same clock.
            t('now') = at(512 + 100); out.heartbeat;
            t('now') = at(512 + 100 + 190);
            testCase.verifyEqual(out.status.Watchdog, "None");
            t('now') = at(512 + 100 + 210);                         % 210 > 200 since it
            s = out.status;
            testCase.verifyEqual(s.Watchdog, "Heartbeat");
            testCase.verifyEqual(s.GateState, "Closed");
            % Halted: time passing consumes nothing.
            n = s.PlayedSamples;
            t('now') = at(5000);
            testCase.verifyEqual(out.status.PlayedSamples, n);
        end

        function realTimeGateClosesOnTheClock(testCase)
            fs = 1024;
            t = containers.Map({'now'}, {0});
            out = stimgen.stream.SimulatedOutput('RealTime', true, 'Clock', @() t('now'));
            out.open(struct('Fs', fs, 'RingLength', testCase.Ring));
            out.arm; out.write(ones(100, 1)); out.start; out.gate(true, 0);
            t('now') = 20 / fs;
            out.gate(false, 10 / fs);
            t('now') = 25 / fs;
            testCase.verifyEqual(out.status.GateState, "Closing");
            t('now') = 60 / fs;
            s = out.status;
            testCase.verifyEqual(s.GateState, "Closed");
            testCase.verifyEqual(s.PlayedSamples, 30);
        end

        % ---- open / defaults ------------------------------------------- %
        function openReturnsTheInfoStruct(testCase)
            out = stimgen.stream.SimulatedOutput;
            info = out.open(struct('Fs', 2000, 'RingLength', 64, 'MaxSamples', 1e6, ...
                'HeartbeatTimeout', 2, 'GateRamp', 0.005));
            testCase.verifyEqual(fieldnames(info), ...
                fieldnames(stimgen.stream.StreamingOutput.empty_info()));
            testCase.verifyEqual(info.ContractVersion, 1);
            testCase.verifyEmpty(char(info.SessionToken));
            testCase.verifyEqual([info.Fs info.RingLength info.MaxSamples info.HeartbeatTimeout info.GateRamp], ...
                [2000 64 1e6 2 0.005]);
            % The spec's GateRamp is the default when gate gets no ramp.
            out.arm; out.write(ones(30, 1)); out.start;
            out.gate(true);
            testCase.verifyEqual(out.status.GateState, "Opening");
            testCase.verifyEqual(out.status.State, "Running");
        end

        function badSpecsAreRefused(testCase)
            out = stimgen.stream.SimulatedOutput;
            testCase.verifyError(@() out.open(struct('RingLength', 10)), 'stimgen:stream:BadSpec');
            testCase.verifyError(@() out.open(struct('Fs', 1000)), 'stimgen:stream:BadSpec');
            testCase.verifyError(@() out.open(struct('Fs', 1000, 'RingLength', 2.5)), 'stimgen:stream:BadSpec');
            testCase.verifyError(@() out.open(struct('Fs', 1000, 'RingLength', 10, 'MaxSamples', -1)), 'stimgen:stream:BadSpec');
            testCase.verifyError(@() out.write(1), 'stimgen:stream:NotOpen');
        end

        function abstractClassDefaults(testCase)
            m = MinimalStreamingOutput;
            testCase.verifyFalse(m.supportsCapture());
            testCase.verifyError(@() m.startCapture(10, 1), 'stimgen:stream:CaptureNotSupported');
            testCase.verifyError(@() m.readCapture(), 'stimgen:stream:CaptureNotSupported');
            testCase.verifyTrue(isnan(m.fullScale()));
            testCase.verifyEqual(m.mixerState(), struct());
            testCase.verifyTrue(isa(m, 'handle'));
        end

        function simulatedOutputKeepsTheDefaultsItShouldNot(testCase)
            out = stimgen.stream.SimulatedOutput('FullScale', 10);
            testCase.verifyEqual(out.fullScale(), 10);
            testCase.verifyFalse(out.supportsCapture());
            testCase.verifyTrue(isnan(stimgen.stream.SimulatedOutput().fullScale()));
        end

        function emptyStatusHasEveryContractField(testCase)
            s = stimgen.stream.StreamingOutput.empty_status();
            expected = {'Connected','State','GateState','WriteIndex','PlayIndex', ...
                'PlayedSamples','UnderrunSamples','UnderrunLatched','Watchdog', ...
                'CountSource','CountUncertainty','GateRampStartPlayed','Clipped','Mono','Wall'};
            testCase.verifyEqual(sort(fieldnames(s)), sort(expected(:)));
            testCase.verifyFalse(s.Connected);
        end
    end

    % ------------------------------------------------------------------ %
    methods (Access = private)
        function out = make_(~, extra)
            % An opened, armed output at 1000 Hz with a 100-sample ring.
            spec = struct('Fs', StreamingOutputTest.Fs, 'RingLength', StreamingOutputTest.Ring);
            if nargin > 1
                f = fieldnames(extra);
                for k = 1:numel(f), spec.(f{k}) = extra.(f{k}); end
            end
            out = stimgen.stream.SimulatedOutput;
            out.open(spec);
            out.arm;
        end
    end
end
