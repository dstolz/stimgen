classdef StreamEngineTest < matlab.unittest.TestCase
    % stimgen.stream.StreamEngine on stimgen.stream.SimulatedOutput (design
    % note docs/design/stimgen_streaming.md, sections 7 and 10): completion on
    % the played count, pause and resume at awkward offsets, the stop paths,
    % underruns, hardware loss, watchdogs, the record and regeneration.
    %
    % Nothing here depends on real time. The output is deterministic (it
    % consumes samples only when the test calls advance_samples) and the
    % engine is driven by calling tick(); an injected ManualClock stands in
    % for the monotonic clock where a test needs one. One small test builds the
    % engine's timer and checks its wiring, never its timing. No audio device,
    % no window.
    %
    % The limits (10 V, crest margin 6) are TEST VALUES, as in
    % StreamGeneratorTest; stimgen has no default for either.
    %
    % Common setup: Fs 48000, blocks of 1024 samples, a 0.2 s lead, 5 ms
    % ramps (240 samples) on the generator and on the gate, fixed seeds.
    %
    % Run from the repository root:
    %   addpath(pwd); results = runtests('tests');
    % See tests/README.md.

    properties (Constant)
        Fs = 48000
        Ramp = 240          % samples of a 5 ms ramp at Fs
    end

    properties
        Log (1,:) string = strings(1, 0)     % names of the events a listener saw
        Payloads (1,:) cell = {}             % their evt.Data structs
    end

    properties (TestParameter)
        kind = {"tone", "noise"}
        scenario = {"midBlock", "blockEdge", "ringWrap", "ringEdge", "inOnsetRamp", ...
                    "immediatelyAfterResume", "inRampAfterResume"}
    end

    methods (TestClassSetup)
        function addPaths(testCase)
            root = fileparts(fileparts(mfilename('fullpath')));
            testCase.applyFixture(matlab.unittest.fixtures.PathFixture(root));
        end
    end

    methods (TestMethodSetup)
        function resetLog(testCase)
            testCase.Log = strings(1, 0);
            testCase.Payloads = {};
        end
    end

    methods
        function logEvent_(testCase, name, evt)
            % Listener body: remember which event fired and its payload.
            testCase.Log(end + 1) = string(name);
            testCase.Payloads{end + 1} = evt.Data;
        end

        function listen_(testCase, eng, names)
            for n = string(names)
                addlistener(eng, char(n), @(~, e) testCase.logEvent_(n, e));
            end
        end
    end

    % ------------------------------------------------------------------ %
    methods (Test)

        function completesOnThePlayedCount(testCase, kind)
            % A fixed exposure ends on the count of delivered samples, not on a
            % clock: the injected clock never moves here. The planned-end ramp
            % is in the data, so the last sample is zero; the output played
            % exactly the planned samples, and regenerate from the record
            % alone reproduces them.
            clk = ManualClock;
            [eng, out] = make_engine_(kind, PlannedDuration = 0.5, Clock = clk.handle_());
            testCase.listen_(eng, ["StateChanged", "Completed"]);
            eng.start();
            drive_to_end_(eng, out);
            N = 24000;

            testCase.verifyEqual(eng.State, "Completed");
            played = out.Played;
            testCase.verifyEqual(numel(played), N);
            p = eng.progress();
            testCase.verifyEqual(p.ActiveSamples, N);
            testCase.verifyEqual(p.RemainingSeconds, 0);
            testCase.verifyEqual(p.Underruns, 0);
            testCase.verifyLessThan(abs(played(1)), 1e-12);          % onset ramp starts at zero
            testCase.verifyLessThan(abs(played(end)), 1e-12);        % planned-end ramp ends at zero
            st = out.status();
            testCase.verifyEqual(st.GateState, "Closed");
            testCase.verifyEqual(st.Watchdog, "None");
            testCase.verifyEqual(st.PlayedSamples, N);

            rec = eng.record();
            testCase.verifyEqual(height(rec.Segments), 1);
            testCase.verifyEqual(rec.Segments.EndReason, "complete");
            testCase.verifyEqual(rec.Segments.DeliveredSamples, N);
            testCase.verifyEqual(rec.Segments.GeneratedSamples, N);
            testCase.verifyEqual(rec.Engine.PlannedSamples, N);
            testCase.verifyEqual(testCase.Log, ["StateChanged", "StateChanged", "Completed"]);  % Running, Completed
            testCase.verifyEqual(testCase.Payloads{3}.ActiveSamples, N);
            testCase.verifyEqual(testCase.Payloads{2}.To, "Completed");

            testCase.verifyEqual(delivered_(rec, testCase), played.', 'AbsTol', 1e-12);
            eng.close();
        end

        function completesWithPauses(testCase, kind)
            % Two pauses; the count freezes while paused, the exposure still ends
            % on exactly the planned samples, and the delivered waveform is
            % what the record regenerates (closing gate ramps included).
            [eng, out] = make_engine_(kind, PlannedDuration = 0.6);
            eng.start();
            play_to_(eng, out, 3000);
            pause_(testCase, eng, out);
            testCase.verifyEqual(eng.State, "Paused");
            frozen_(testCase, eng, out);

            eng.resume();
            play_to_(eng, out, 5000);
            pause_(testCase, eng, out);
            frozen_(testCase, eng, out);
            eng.resume();
            drive_to_end_(eng, out);

            N = 28800;
            testCase.verifyEqual(eng.State, "Completed");
            testCase.verifyEqual(numel(out.Played), N);
            testCase.verifyEqual(eng.progress().ActiveSamples, N);
            rec = eng.record();
            testCase.verifyEqual(rec.Segments.Reason, ["start"; "resume"; "resume"]);
            testCase.verifyEqual(rec.Segments.EndReason, ["pause"; "pause"; "complete"]);
            testCase.verifyEqual(sum(rec.Segments.DeliveredSamples), N);
            testCase.verifyEqual(delivered_(rec, testCase), out.Played.', 'AbsTol', 1e-12);
            eng.close();
        end

        function pauseAtOffsets(testCase, kind, scenario)
            % Pause at awkward positions: inside a block, on a block edge,
            % where the ring wraps, inside the onset ramp, right after a resume.
            % The count freezes, the segment table says what each segment
            % delivered and where the gate's closing ramp began, and the
            % waveform equals the regenerated one.
            [eng, out] = make_engine_(kind, PlannedDuration = 0.6);
            eng.start();
            R = testCase.Ramp;
            switch scenario
                case "midBlock",    P = 3500;
                case "blockEdge",   P = 3072;
                case "ringWrap",    P = 12300;       % ring is 12288 samples
                case "ringEdge",    P = 12288;
                case "inOnsetRamp", P = 100;         % onset ramp is 240 samples
                otherwise,          P = 2000;
            end
            play_to_(eng, out, P);
            pause_(testCase, eng, out);
            frozen_(testCase, eng, out);
            firstDelivered = P + R;
            if any(scenario == ["immediatelyAfterResume", "inRampAfterResume"])
                eng.resume();
                if scenario == "inRampAfterResume"
                    play_to_(eng, out, firstDelivered + 50);
                end
                pause_(testCase, eng, out);
                frozen_(testCase, eng, out);
            end
            eng.resume();
            drive_to_end_(eng, out);

            N = 28800;
            testCase.verifyEqual(eng.State, "Completed");
            rec = eng.record();
            seg = rec.Segments;
            testCase.verifyEqual(seg.DeliveredSamples(1), firstDelivered);
            testCase.verifyEqual(seg.GateRampStartPlayed(1), P);
            testCase.verifyEqual(seg.StartPlayedSamples(2), firstDelivered);
            testCase.verifyEqual(sum(seg.DeliveredSamples), N);
            testCase.verifyEqual(numel(out.Played), N);
            testCase.verifyEqual(seg.RemainingAtStart(2), N - firstDelivered);
            if scenario == "immediatelyAfterResume"
                testCase.verifyEqual(seg.DeliveredSamples(2), R);    % only the closing ramp played
                testCase.verifyEqual(seg.GateRampStartPlayed(2), seg.StartPlayedSamples(2));
            elseif scenario == "inRampAfterResume"
                testCase.verifyEqual(seg.GateRampStartPlayed(2), seg.StartPlayedSamples(2) + 50);
            end
            if kind == "tone"      % the phase continues across the pause
                testCase.verifyEqual(seg.ToneStartIndex(2), seg.ToneStartIndex(1) + seg.DeliveredSamples(1));
            end
            testCase.verifyEqual(delivered_(rec, testCase), out.Played.', 'AbsTol', 1e-12);
            eng.close();
        end

        function resumeRestartsTonePhaseWhenAsked(testCase)
            [eng, out] = make_engine_("tone", PlannedDuration = 0.3, ResumePhase = "restart");
            eng.start();
            play_to_(eng, out, 2500);
            pause_(testCase, eng, out);
            eng.resume();
            drive_to_end_(eng, out);
            rec = eng.record();
            testCase.verifyEqual(rec.Segments.ToneStartIndex, [0; 0]);
            testCase.verifyEqual(delivered_(rec, testCase), out.Played.', 'AbsTol', 1e-12);
            eng.close();
        end

        function levelAndSpectrumAreTheSameAfterResume(testCase, kind)
            % The stream after a resume has the level and the spectrum it had
            % before the pause. Noise: rms within 5 % (the estimates of two 0.8
            % s windows of a 7 kHz band differ by about 1 % at one sigma) and
            % each third of the band within 15 % in power (about 2 % at one
            % sigma); the out-of-band power stays 40 dB down. Tone: rms to 0.5 %.
            [eng, out] = make_engine_(kind, PlannedDuration = 2.0);
            eng.start();
            play_to_(eng, out, 40000);
            pause_(testCase, eng, out);
            eng.resume();
            drive_to_end_(eng, out);
            y = out.Played.';
            testCase.assertEqual(eng.State, "Completed");
            pre  = y(1000:39000);
            post = y(40240 + 1000 : end - 1000);
            testCase.verifyEqual(rms(post) / rms(pre), 1, 'AbsTol', ternary_(kind == "noise", 0.05, 0.005));
            if kind == "noise"
                [pa, f] = pwelch(pre,  hann(1024), 512, 1024, testCase.Fs);
                pb      = pwelch(post, hann(1024), 512, 1024, testCase.Fs);
                edges = [1000 3000 5000 8000];
                for k = 1:3
                    sel = f >= edges(k) & f < edges(k + 1);
                    testCase.verifyEqual(sum(pb(sel)) / sum(pa(sel)), 1, 'AbsTol', 0.15, ...
                        sprintf('band %d-%d Hz', edges(k), edges(k + 1)));
                end
                inBand = f >= 1000 & f <= 8000;
                far = f < 500 | f > 10000;
                testCase.verifyLessThan(sum(pa(far)) / sum(pa(inBand)), 1e-4);
                testCase.verifyLessThan(sum(pb(far)) / sum(pb(inBand)), 1e-4);
            end
            eng.close();
        end

        function stopClosesTheGateWithRampOff(testCase)
            % stop(): gate(false, RampOff) is the command; the ramp plays out;
            % the tick that sees the gate closed halts and ends the exposure.
            [eng, out] = make_engine_("noise", PlannedDuration = 1.0);
            eng.start();
            play_to_(eng, out, 3000);
            n0 = numel(out.Calls);
            eng.stop();
            testCase.verifyEqual(eng.State, "Stopping");
            g = out.GateCalls(end);
            testCase.verifyFalse(g.Open);
            testCase.verifyEqual(g.Ramp, testCase.Ramp / testCase.Fs, 'AbsTol', 1e-15);
            out.advance_samples(testCase.Ramp);
            eng.tick();
            testCase.verifyEqual(eng.State, "Stopped");
            testCase.verifyTrue(any(out.Calls(n0 + 1:end) == "halt"));
            rec = eng.record();
            testCase.verifyEqual(rec.Segments.EndReason, "stop");
            testCase.verifyEqual(rec.Segments.DeliveredSamples, 3000 + testCase.Ramp);
            testCase.verifyEqual(rec.Segments.GateRampStartPlayed, 3000);
            testCase.verifyEqual(rec.Gate.RampOff, testCase.Ramp);
            y = out.Played;
            testCase.verifyEqual(numel(y), 3000 + testCase.Ramp);
            testCase.verifyEqual(delivered_(rec, testCase), y.', 'AbsTol', 1e-12);
            % The closing ramp is real: the tail goes to zero (cos^2 from 1).
            testCase.verifyLessThan(abs(y(end)), 0.05 * max(abs(y)));
            % Repeating stop() changes nothing and never throws.
            eng.stop();
            testCase.verifyEqual(eng.State, "Stopped");
            eng.close();
        end

        function stopWhilePausingAndWhilePaused(testCase)
            [eng, out] = make_engine_("tone", PlannedDuration = 1.0);
            eng.start();
            play_to_(eng, out, 2000);
            eng.pause();
            testCase.verifyEqual(eng.State, "Pausing");
            eng.stop();
            testCase.verifyEqual(eng.State, "Stopping");
            out.advance_samples(testCase.Ramp);
            eng.tick();
            testCase.verifyEqual(eng.State, "Stopped");
            testCase.verifyEqual(eng.record().Segments.EndReason, "stop");
            eng.close();

            [eng, out] = make_engine_("tone", PlannedDuration = 1.0);
            eng.start();
            play_to_(eng, out, 2000);
            pause_(testCase, eng, out);
            eng.stop();
            testCase.verifyEqual(eng.State, "Stopped");
            testCase.verifyEqual(eng.record().Segments.EndReason, "pause");   % already ended by the pause
            eng.close();
        end

        function emergencyStopCallsOutputStopFirst(testCase)
            [eng, out] = make_engine_("tone", PlannedDuration = 1.0);
            addlistener(eng, 'StateChanged', @(~, ~) out.note("listener"));
            eng.start();
            play_to_(eng, out, 2000);
            n0 = numel(out.Calls);
            eng.emergency_stop();
            calls = out.Calls(n0 + 1:end);
            testCase.verifyEqual(calls(1), "stop");                 % nothing before it
            testCase.verifyLessThan(find(calls == "stop", 1), find(calls == "listener", 1));
            testCase.verifyEqual(eng.State, "Stopped");
            testCase.verifyEqual(out.status().GateState, "Closed");
            rec = eng.record();
            testCase.verifyEqual(rec.Segments.EndReason, "stop");
            testCase.verifyEqual(rec.Segments.DeliveredSamples, 2000);
            testCase.verifyTrue(any([rec.Events.Event] == "EmergencyStop"));
            eng.close();
        end

        function emergencyStopNeverThrows(testCase)
            % When the output throws from stop() and from status(), and when
            % called twice, and before the engine was ever opened.
            [eng, out] = make_engine_("tone", PlannedDuration = 1.0);
            testCase.listen_(eng, "HardwareLost");
            eng.start();
            play_to_(eng, out, 1000);
            out.ThrowOn = ["stop", "status"];
            testCase.verifyWarningFree(@() eng.emergency_stop());
            testCase.verifyEqual(eng.State, "Stopped");
            testCase.verifyEqual(testCase.Log, "HardwareLost");     % stop was not confirmed
            testCase.verifyFalse(testCase.Payloads{1}.Confirmed);
            nStop = nnz(out.Calls == "stop");
            eng.emergency_stop();                                    % twice
            testCase.verifyEqual(nnz(out.Calls == "stop"), nStop + 1);
            testCase.verifyEqual(eng.State, "Stopped");
            eng.close();

            out2 = RecordingStreamingOutput();
            eng2 = stimgen.stream.StreamEngine(make_stim_("tone"), out2);
            eng2.emergency_stop();                                   % never opened
            testCase.verifyEqual(eng2.State, "Stopped");
            eng2.emergency_stop();

            % With a healthy output called twice: stop() ran both times.
            [eng3, out3] = make_engine_("noise", PlannedDuration = 1.0);
            eng3.start();
            eng3.emergency_stop();
            eng3.emergency_stop();
            testCase.verifyEqual(nnz(out3.Calls == "stop"), 2);
            eng3.close();
        end

        function stallShorterThanTheLeadCausesNoUnderrun(testCase)
            [eng, out] = make_engine_("tone", PlannedDuration = 0.5);
            testCase.listen_(eng, "Gap");
            eng.start();
            play_to_(eng, out, 5000);
            out.inject_stall(0.1);                  % 4800 samples, under the 0.2 s lead
            eng.tick();
            testCase.verifyEqual(eng.progress().Underruns, 0);
            drive_to_end_(eng, out);
            testCase.verifyEqual(eng.State, "Completed");
            testCase.verifyEmpty(testCase.Log);
            testCase.verifyEqual(height(eng.record().Segments), 1);
            eng.close();
        end

        function longerStallGivesOneGapAndANewSegment(testCase, kind)
            % A stall longer than the lead: silence, one Gap, the silence not in
            % the active count, a new segment with an onset ramp, and the
            % exposure still completes on the count.
            [eng, out] = make_engine_(kind, PlannedDuration = 0.5);
            testCase.listen_(eng, "Gap");
            eng.start();
            play_to_(eng, out, 5000);
            s0 = out.status();
            lead = s0.WriteIndex - s0.PlayIndex;
            stall = 24000;                          % 0.5 s
            out.inject_stall(stall / testCase.Fs);
            eng.tick();

            testCase.verifyEqual(testCase.Log, "Gap");
            rec = eng.record();
            testCase.verifyEqual(numel(rec.Gaps), 1);
            testCase.verifyEqual(rec.Gaps(1).SilenceSamples, stall - lead);
            testCase.verifyEqual(rec.Gaps(1).AtPlayedSamples, s0.PlayedSamples + lead);
            testCase.verifyEqual(eng.progress().ActiveSamples, s0.PlayedSamples + lead);   % silence not counted
            testCase.verifyEqual(eng.progress().Underruns, 1);
            testCase.verifyEqual(rec.Segments.Reason, ["start"; "underrun"]);
            testCase.verifyEqual(rec.Segments.EndReason(1), "underrun");
            testCase.verifyEqual(rec.Segments.DeliveredSamples(1), s0.PlayedSamples + lead);
            testCase.verifyEqual(eng.State, "Running");

            drive_to_end_(eng, out);
            N = 24000;
            testCase.verifyEqual(eng.State, "Completed");
            y = out.Played;
            testCase.verifyEqual(numel(y), N);       % the silence never reached Played
            d1 = s0.PlayedSamples + lead;
            testCase.verifyLessThan(abs(y(d1 + 1)), 1e-12);       % the new segment starts at zero, ramped
            rec = eng.record();
            testCase.verifyEqual(rec.Segments.RemainingAtStart(2), N - d1);
            testCase.verifyEqual(rec.Segments.EndReason, ["underrun"; "complete"]);
            testCase.verifyEqual(delivered_(rec, testCase), y.', 'AbsTol', 1e-12);
            eng.close();
        end

        function silenceBeforeTheGateClosesIsNotASecondGap(testCase)
            % A converter goes on running between the engine reading its
            % counts and closing its gate. The silence it emits in that
            % interval belongs to the gap being handled: counted as part of
            % it, and not seen by the next tick as an underrun of its own,
            % which would cut the segment just started -- one stall logged as
            % two gaps, and MaxUnderruns used up twice as fast.
            out = DriftingStreamingOutput();
            eng = make_engine_("tone", PlannedDuration = 1.0, Output = out);
            testCase.listen_(eng, "Gap");
            eng.start();
            play_to_(eng, out, 5000);
            s0 = out.status();
            lead = s0.WriteIndex - s0.PlayIndex;
            stall = 24000;                          % 0.5 s
            drift = 48;                             % 1 ms
            out.inject_stall(stall / testCase.Fs);
            out.DriftSamples = drift;               % passes after the tick's status read
            eng.tick();
            out.DriftSamples = 0;
            step_(eng, out, 480);
            step_(eng, out, 480);

            testCase.verifyEqual(testCase.Log, "Gap");
            rec = eng.record();
            testCase.verifyEqual(numel(rec.Gaps), 1);
            testCase.verifyEqual(rec.Gaps(1).SilenceSamples, stall - lead + drift);
            testCase.verifyEqual(eng.progress().Underruns, 1);
            testCase.verifyEqual(rec.Segments.Reason, ["start"; "underrun"]);
            testCase.verifyEqual(eng.State, "Running");
            eng.close();
        end

        function tooManyUnderrunsFault(testCase)
            [eng, out] = make_engine_("tone", PlannedDuration = 1.0, MaxUnderruns = 1);
            eng.start();
            play_to_(eng, out, 3000);
            out.inject_stall(0.5);
            eng.tick();
            testCase.verifyEqual(eng.State, "Running");      % one is recovered
            play_to_(eng, out, 3000);
            out.inject_stall(0.5);
            eng.tick();                                      % the second is one too many
            testCase.verifyEqual(eng.State, "Faulted");
            testCase.verifyTrue(startsWith(eng.FaultReason, "MaxUnderruns"));
            testCase.verifyEqual(numel(eng.record().Gaps), 2);
            testCase.verifyEqual(eng.record().Segments.EndReason(end), "fault");
            eng.close();

            [eng, out] = make_engine_("tone", PlannedDuration = 1.0, OnUnderrun = "stop");
            eng.start();
            play_to_(eng, out, 3000);
            out.inject_stall(0.5);
            eng.tick();
            testCase.verifyEqual(eng.State, "Faulted");
            testCase.verifyEqual(eng.FaultReason, "Underrun");
            eng.close();
        end

        function disconnectFaultsWithTheLastConfirmedCount(testCase)
            [eng, out] = make_engine_("tone", PlannedDuration = 1.0);
            testCase.listen_(eng, "HardwareLost");
            eng.start();
            play_to_(eng, out, 4000);                % the tick after this advance confirms 4000
            out.advance_samples(1500);               % played, but no tick has seen it
            out.inject_disconnect();
            eng.tick();
            testCase.verifyEqual(eng.State, "Faulted");
            testCase.verifyTrue(startsWith(eng.FaultReason, "HardwareLost"));
            testCase.verifyEqual(eng.progress().ActiveSamples, 4000);     % not extrapolated, not the 5500
            testCase.verifyEqual(testCase.Log, "HardwareLost");
            testCase.verifyEqual(testCase.Payloads{1}.LastConfirmedPlayed, 4000);
            rec = eng.record();
            testCase.verifyEqual(rec.Segments.EndReason, "fault");
            testCase.verifyEqual(rec.Segments.DeliveredSamples, 4000);
            eng.close();
        end

        function statusThatThrowsFaults(testCase)
            [eng, out] = make_engine_("tone", PlannedDuration = 1.0);
            eng.start();
            play_to_(eng, out, 2000);
            out.ThrowOn = "status";
            eng.tick();
            testCase.verifyEqual(eng.State, "Faulted");
            testCase.verifyEqual(eng.progress().ActiveSamples, 2000);
            eng.close();
        end

        function noProgressFaultsAfterStallTicks(testCase)
            [eng, out] = make_engine_("tone", PlannedDuration = 1.0, StallTicks = 3);
            testCase.listen_(eng, "HardwareLost");
            eng.start();
            for k = 1:2
                eng.tick();                          % the output is not consuming
                testCase.verifyEqual(eng.State, "Running");
            end
            eng.tick();
            testCase.verifyEqual(eng.State, "Faulted");
            testCase.verifyTrue(contains(eng.FaultReason, "NoProgress"));
            testCase.verifyEqual(testCase.Log, "HardwareLost");
            eng.close();
        end

        function heartbeatWatchdogTripFaults(testCase)
            [eng, out] = make_engine_("tone", PlannedDuration = 1.0, HeartbeatTimeout = 0.1);
            eng.start();
            out.drop_heartbeat();
            for k = 1:3, step_(eng, out, 960); end       % 0.06 s, within the timeout
            testCase.verifyEqual(eng.State, "Running");
            step_(eng, out, 9600);                        % the output times out on its own
            testCase.verifyEqual(eng.State, "Faulted");
            testCase.verifyEqual(eng.FaultReason, "Watchdog:Heartbeat");
            testCase.verifyEqual(out.status().GateState, "Closed");
            eng.close();

            % Heartbeats every tick keep the same timeout from tripping.
            [eng, out] = make_engine_("tone", PlannedDuration = 0.5, HeartbeatTimeout = 0.1);
            eng.start();
            drive_to_end_(eng, out);
            testCase.verifyEqual(eng.State, "Completed");
            eng.close();
        end

        function eachTickSendsOneStatusAndOneHeartbeat(testCase)
            [eng, out] = make_engine_("noise", PlannedDuration = 1.0);
            eng.start();
            s0 = nnz(out.Calls == "status");
            h0 = nnz(out.Calls == "heartbeat");
            for k = 1:5, step_(eng, out, 960); end
            testCase.verifyEqual(nnz(out.Calls == "status") - s0, 5);
            testCase.verifyEqual(nnz(out.Calls == "heartbeat") - h0, 5);
            eng.close();
        end

        function maxSamplesBackstopSitsAboveThePlan(testCase)
            [eng, out] = make_engine_("tone", PlannedDuration = 0.5);
            testCase.verifyEqual(eng.MaxSamples, 24000 + round(0.2 * testCase.Fs));
            testCase.verifyEqual(eng.record().Engine.OutputInfo.MaxSamples, eng.MaxSamples);
            eng.start();
            drive_to_end_(eng, out);
            testCase.verifyEqual(eng.State, "Completed");       % the backstop did not fire
            testCase.verifyEqual(out.status().Watchdog, "None");
            eng.close();
        end

        function writeAheadIsBoundedPerTickUnlessLeadIsLow(testCase)
            [eng, out] = make_engine_("tone", PlannedDuration = 2.0, MaxBlocksPerTick = 2);
            eng.start();
            out.advance_samples(5000);
            w0 = nnz(out.Calls == "write");
            eng.tick();
            testCase.verifyEqual(nnz(out.Calls == "write") - w0, 2);     % bounded
            testCase.verifyEqual(eng.progress().Underruns, 0);
            % A lead under MinLead lifts the bound and raises LowLead.
            testCase.listen_(eng, "LowLead");
            out.advance_samples(4500);                                   % lead now below 0.05 s
            w0 = nnz(out.Calls == "write");
            eng.tick();
            testCase.verifyEqual(testCase.Log, "LowLead");
            testCase.verifyGreaterThan(nnz(out.Calls == "write") - w0, 2);
            testCase.verifyGreaterThanOrEqual(eng.progress().LeadSamples, 0.2 * testCase.Fs - 1024);
            eng.close();
        end

        function aWriteThatAcceptsLessKeepsItsRemainder(testCase)
            % The ring accepts at most 700 samples per write; what it does not
            % take is offered again first, so nothing is lost or repeated.
            [eng, out] = make_engine_("tone", PlannedDuration = 0.3);
            out.AcceptLimit = 700;
            eng.start();
            for k = 1:400
                if any(eng.State == ["Completed", "Faulted"]), break; end
                step_(eng, out, 500);
            end
            testCase.verifyEqual(eng.State, "Completed");
            testCase.verifyEqual(eng.progress().Underruns, 0);
            testCase.verifyEqual(numel(out.Played), 14400);
            testCase.verifyEqual(delivered_(eng.record(), testCase), out.Played.', 'AbsTol', 1e-12);
            eng.close();
        end

        function regenerationMatchesTheOutputAcrossPausesAndGaps(testCase)
            % The whole life of one noise stream: a pause, a stall, a pause
            % again, the end. regenerate(record, ...) reproduces what the
            % output delivered sample for sample, 1e-12, once the gate's closing
            % ramp (from the record) is applied.
            [eng, out] = make_engine_("noise", PlannedDuration = 1.0);
            eng.start();
            play_to_(eng, out, 4100);
            pause_(testCase, eng, out);
            eng.resume();
            play_to_(eng, out, 4100 + 240 + 6000);
            out.inject_stall(0.4);
            eng.tick();
            play_to_(eng, out, 22000);
            pause_(testCase, eng, out);
            eng.resume();
            drive_to_end_(eng, out);
            testCase.verifyEqual(eng.State, "Completed");
            rec = eng.record();
            testCase.verifyEqual(rec.Segments.Reason, ["start"; "resume"; "underrun"; "resume"]);
            testCase.verifyEqual(numel(out.Played), 48000);
            testCase.verifyEqual(delivered_(rec, testCase), out.Played.', 'AbsTol', 1e-12);
            % The record keeps what a hardware gate did, which MATLAB cannot regenerate.
            testCase.verifyEqual(rec.Gate.RampOff, testCase.Ramp);
            testCase.verifyEqual(rec.Gate.Shape, "cos2");
            testCase.verifyTrue(all(isfinite(rec.Segments.GateRampStartPlayed([1 3]))));
            testCase.verifyEqual(numel(rec.Events) > 5, true);
            testCase.verifyTrue(all(isfinite([rec.Events.Mono])) && all(isfinite([rec.Events.Wall])));
            testCase.verifyEqual(rec.Engine.Underruns, 1);
            testCase.verifyEqual(rec.RNG.Seed, eng.Seed);
            eng.close();
        end

        function engineStateStaysBounded(testCase)
            % An unplanned stream runs 20 s: the record, the events and the
            % pending remainder do not grow, and the output's ring is fixed.
            out = RecordingStreamingOutput(PlayedCap = 1e5);
            eng = make_engine_("tone", Output = out);
            eng.start();
            play_to_(eng, out, 2 * testCase.Fs);
            r1 = eng.record();  b1 = whos('r1');
            play_to_(eng, out, 20 * testCase.Fs);
            r2 = eng.record();  b2 = whos('r2');
            testCase.verifyEqual(b2.bytes, b1.bytes);
            testCase.verifyEqual(numel(r2.Events), numel(r1.Events));
            testCase.verifyEqual(eng.progress().ActiveSamples, 20 * testCase.Fs);
            testCase.verifyEqual(eng.progress().Underruns, 0);
            testCase.verifyLessThanOrEqual(eng.progress().LeadSamples, eng.RingLength);
            testCase.verifyEqual(eng.progress().RemainingSeconds, NaN);
            eng.stop();
            eng.close();
        end

        function recordRowsAreCapped(testCase)
            % Gaps are kept up to MaxRecordRows; the rest are counted.
            [eng, out] = make_engine_("tone", MaxRecordRows = 3);
            eng.start();
            for k = 1:6
                play_to_(eng, out, 2000);
                out.inject_stall(0.5);
                eng.tick();
            end
            rec = eng.record();
            testCase.verifyEqual(eng.progress().Underruns, 6);
            testCase.verifyEqual(numel(rec.Gaps), 3);
            testCase.verifyEqual(rec.Engine.DroppedRows.Gaps, 3);
            testCase.verifyLessThanOrEqual(numel(rec.Events), 3);
            eng.close();
        end

        function eventsFire(testCase)
            % StateChanged through a pause and a stop, Clipping on a noise
            % pushed against a low limit, HardwareLost on a disconnect.
            [eng, out] = make_engine_("tone", PlannedDuration = 1.0);
            testCase.listen_(eng, ["StateChanged", "Gap"]);
            eng.start();
            play_to_(eng, out, 2000);
            pause_(testCase, eng, out);
            eng.resume();
            eng.pause();
            out.advance_samples(testCase.Ramp);
            eng.tick();
            eng.stop();
            testCase.verifyEqual(eng.State, "Stopped");
            to = arrayfun(@(p) string(p.To), [testCase.Payloads{testCase.Log == "StateChanged"}]);
            testCase.verifyEqual(to, ["Running", "Pausing", "Paused", "Running", "Pausing", "Paused", "Stopped"]);
            eng.close();

            % Clipping: a 0.3 V limit against noise of about 0.22 V rms.
            testCase.Log = strings(1, 0);  testCase.Payloads = {};
            [eng, out] = make_engine_("noise", PlannedDuration = 0.3, ...
                Limits = stimgen.stream.OutputLimits(0.3, 1));
            testCase.listen_(eng, "Clipping");
            eng.start();
            drive_to_end_(eng, out);
            testCase.verifyTrue(any(testCase.Log == "Clipping"));
            testCase.verifyGreaterThan(testCase.Payloads{1}.NewClipped, 0);
            testCase.verifyEqual(eng.progress().ClippedSamples, ...
                testCase.Payloads{end}.TotalClipped);
            testCase.verifyLessThanOrEqual(max(abs(out.Played)), 0.3);
            eng.close();
        end

        function gateThatNeverClosesFaultsOnTheDeadline(testCase)
            clk = ManualClock;
            [eng, out] = make_engine_("tone", PlannedDuration = 1.0, Clock = clk.handle_());
            eng.start();
            play_to_(eng, out, 2000);
            eng.pause();
            testCase.verifyEqual(eng.State, "Pausing");
            clk.advance(5);                          % far beyond RampOff + CloseTimeout
            eng.tick();
            testCase.verifyEqual(eng.State, "Faulted");
            testCase.verifyEqual(eng.FaultReason, "GateCloseTimeout");
            eng.close();
        end

        function openAndStateErrors(testCase)
            out = RecordingStreamingOutput();
            eng = stimgen.stream.StreamEngine(make_stim_("tone"), out, PlannedDuration = 0.1);
            testCase.verifyError(@() eng.open(), 'stimgen:stream:LimitsNotSupplied');
            testCase.verifyEmpty(out.Calls);                  % the output was never touched
            testCase.verifyEqual(eng.State, "Idle");
            testCase.verifyError(@() eng.start(), 'stimgen:stream:BadState');
            testCase.verifyError(@() eng.record(), 'stimgen:stream:BadState');
            testCase.verifyError(@() stimgen.stream.StreamEngine(make_stim_("tone"), out, ...
                PlannedDuration = 1, PlannedSamples = 100), 'stimgen:stream:BadOption');
            testCase.verifyError(@() stimgen.stream.StreamEngine(make_stim_("tone"), out, ...
                TargetLead = 0.01), 'stimgen:stream:BadOption');

            [eng, ~] = make_engine_("tone", PlannedDuration = 0.1);
            testCase.verifyError(@() eng.pause(), 'stimgen:stream:BadState');
            testCase.verifyError(@() eng.resume(), 'stimgen:stream:BadState');
            eng.start();
            testCase.verifyError(@() eng.resume(), 'stimgen:stream:BadState');
            testCase.verifyError(@() eng.start(), 'stimgen:stream:BadState');
            eng.close();
        end

        function timerIsWiredAndTornDownTimerFirst(testCase)
            % Only the wiring: no assertion about when the timer fires. The
            % engine is Open, where a tick does nothing.
            [eng, ~] = make_engine_("tone", PlannedDuration = 0.1, TickPeriod = 1);
            testCase.verifyFalse(eng.TimerActive);
            eng.start_timer();
            testCase.verifyTrue(eng.TimerActive);
            t = timerfindall('Tag', char(eng.TimerTag));
            testCase.verifyEqual(numel(t), 1);
            testCase.verifyEqual(string(t.ExecutionMode), "fixedSpacing");
            testCase.verifyEqual(string(t.BusyMode), "drop");
            testCase.verifyEqual(t.Period, 1);
            testCase.verifyTrue(isa(t.ErrorFcn, 'function_handle'));
            tag = char(eng.TimerTag);
            eng.stop_timer();
            testCase.verifyFalse(eng.TimerActive);
            testCase.verifyEmpty(timerfindall('Tag', tag));

            % AutoTimer: started by start(), gone after an emergency stop and
            % after close().
            [eng, ~] = make_engine_("tone", PlannedDuration = 0.1, TickPeriod = 1, AutoTimer = true);
            eng.start();
            testCase.verifyTrue(eng.TimerActive);
            tag = char(eng.TimerTag);
            eng.emergency_stop();
            testCase.verifyFalse(eng.TimerActive);
            testCase.verifyEmpty(timerfindall('Tag', tag));
            eng.close();

            [eng, ~] = make_engine_("tone", PlannedDuration = 0.1, TickPeriod = 1, AutoTimer = true);
            eng.start();
            tag = char(eng.TimerTag);
            eng.close();
            testCase.verifyEmpty(timerfindall('Tag', tag));
        end
    end
end


% ---------------------------------------------------------------------- %
%  Helpers
% ---------------------------------------------------------------------- %

function v = ternary_(c, a, b)
if c, v = a; else, v = b; end
end


function cal = flat_calibration_()
% Offline calibration whose tone table is 1 V for 70 dB at every frequency
% (the LUT voltage is a sine's peak), on a 50 mV/Pa microphone.
f = (50 * 2 .^ (0:0.25:8.5)).';
t = struct('frequency', f, ...
           'measurement', 0.05 * 20e-6 * 10^(70/20) * ones(size(f)), ...
           'spl_db', 70 * ones(size(f)), ...
           'voltage', ones(size(f)), ...
           'normative_db', 70);
calData = struct('tone', t, 'swept_sine', t, 'filter', [], 'filterGrpDelay', 0);
s = struct('version', 3, 'CalibrationData', calData, 'NormativeValue', 70, ...
           'MicSensitivity', 0.05, 'ReferenceFrequency', 1000, ...
           'ExcitationVoltage', 1);
cal = stimgen.StimCalibration.loadobj(s);
end


function s = make_stim_(kind)
% A calibrated 1 kHz tone or a 1-8 kHz noise at 60 dB, 48 kHz.
cal = flat_calibration_();
if kind == "tone"
    s = stimgen.Tone('Fs', 48000, 'Duration', 0.1, 'SoundLevel', 60, 'Frequency', 1000);
else
    s = stimgen.Noise('Fs', 48000, 'Duration', 0.1, 'SoundLevel', 60, ...
        'HighPass', 1000, 'LowPass', 8000);
end
s.Calibration = cal;
s.ApplyCalibration = true;
end


function [eng, out] = make_engine_(kind, varargin)
% An opened engine on a recording simulated output. Name = Value pairs
% override the test defaults; Output = out supplies the output.
o = struct('Limits', stimgen.stream.OutputLimits(10, 6), 'BlockLength', 1024, ...
    'TargetLead', 0.2, 'MinLead', 0.05, 'RampOn', 0.005, 'RampOff', 0.005, ...
    'PreflightSeconds', 0, 'SpeedCheck', false, 'Seed', 5);
out = [];
for k = 1:2:numel(varargin)
    if varargin{k} == "Output"
        out = varargin{k + 1};
    else
        o.(varargin{k}) = varargin{k + 1};
    end
end
if isempty(out), out = RecordingStreamingOutput(); end
args = namedargs2cell(o);
eng = stimgen.stream.StreamEngine(make_stim_(kind), out, args{:});
eng.open();
if nargout < 2
    clear out
end
end


function step_(eng, out, n)
% Let n output samples pass, then one tick.
out.advance_samples(n);
eng.tick();
end


function play_to_(eng, out, target)
% Advance the output until it has played `target` samples in all (counted
% from the output's own count), ticking after every step of at most 960.
played = out.status().PlayedSamples;
while played < target
    n = min(960, target - played);
    step_(eng, out, n);
    played = played + n;
end
end


function drive_to_end_(eng, out)
% Tick until the exposure ends (completed or faulted); bounded.
for k = 1:5000
    if any(eng.State == ["Completed", "Stopped", "Faulted"]), return; end
    step_(eng, out, 960);
end
end


function pause_(testCase, eng, out)
% Pause and let the closing ramp play out; the tick then finishes the pause.
eng.pause();
testCase.verifyEqual(eng.State, "Pausing");
out.advance_samples(testCase.Ramp);
eng.tick();
testCase.verifyEqual(eng.State, "Paused");
end


function frozen_(testCase, eng, out)
% While paused the played count (the active count) does not move.
n0 = numel(out.Played);
a0 = eng.progress().ActiveSamples;
for k = 1:5
    step_(eng, out, 960);
end
testCase.verifyEqual(numel(out.Played), n0);
testCase.verifyEqual(eng.progress().ActiveSamples, a0);
testCase.verifyEqual(eng.State, "Paused");
end


function y = delivered_(rec, testCase)
% The waveform the output delivered, rebuilt from the record alone: each
% segment's first DeliveredSamples regenerated, the hardware gate's closing
% ramp (cos^2 from the played count in GateRampStartPlayed, RampOff samples,
% as the simulated output does it) applied to the segments a pause or a stop
% ended, and the segments joined.
y = zeros(1, 0);
R = rec.Gate.RampOff;
gains = cos(pi / 2 * (0:R - 1) / R) .^ 2;
for k = 1:height(rec.Segments)
    row = rec.Segments(k, :);
    d = stimgen.stream.regenerate(rec, Segment = row.Index, Delivered = true);
    if any(row.EndReason == ["pause", "stop"]) && isfinite(row.GateRampStartPlayed)
        rel = row.GateRampStartPlayed - row.StartPlayedSamples;
        idx = rel + (1:R);
        testCase.assertLessThanOrEqual(idx(end), numel(d));
        d(idx) = d(idx) .* gains;
    end
    y = [y, d]; %#ok<AGROW>
end
end
