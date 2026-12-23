classdef StreamEngine < handle
    % eng = stimgen.stream.StreamEngine(stim, output, Name = Value, ...)
    %
    % The streaming engine (design note docs/design/stimgen_streaming.md,
    % section 7): it keeps a stimgen.stream.StreamingOutput fed from a
    % stimgen.stream.BlockGenerator, counts what the output actually played,
    % and ends a fixed-duration exposure on that count. No GUI, no drawnow, no
    % pause, no uiwait: every service pass is tick(), which a timer (see
    % start_timer) or a test calls.
    %
    %   plan = eng.open()      design, gain, headroom, preflight, output.open, arm
    %   eng.start()            first segment, write the lead, start, open the gate
    %   eng.tick()             one service pass (one status() call)
    %   eng.pause()            gate closed with RampOff; the tick that sees it
    %                          closed halts, discards the ring and ends the segment
    %   eng.resume()           a new segment, onset ramp, lead, start, gate open
    %   eng.stop()             like pause, then the exposure is over
    %   eng.emergency_stop()   output.stop() first, nothing before it; never throws
    %   p   = eng.progress()   what the last tick saw (no device call)
    %   rec = eng.record()     the generator's record plus segments' played
    %                          counts, gaps, events and the gate that closed
    %   eng.close()
    %
    % pause and stop are asynchronous: they command the gate and return, and
    % the engine goes to Pausing or Stopping until a tick (or the call itself,
    % when the gate closes at once) sees the gate closed. Nothing waits.
    %
    % States: Idle, Open, Running, Pausing, Paused, Stopping, Completed,
    % Stopped, Faulted. Events (payload EngineEventData, evt.Data):
    % StateChanged, Gap, Clipping, LowLead, HardwareLost, Completed.
    %
    % Active duration is the output's played-sample count since start divided by
    % Fs: ramps count, silence from an underrun does not, gate-closed time does
    % not, so a pause needs no bookkeeping here. A planned exposure completes
    % when the data has all been played and the count reached PlannedSamples
    % (never by a timer or the wall clock); the planned-end ramp is in the data.
    % The output's MaxSamples watchdog is set to PlannedSamples plus
    % WatchdogMargin and only backs this count up.
    %
    % Name = Value
    %   PlannedDuration, PlannedSamples   at most one; none = runs until stopped
    %   Limits            stimgen.stream.OutputLimits (required by open)
    %   BlockLength       samples, 4096
    %   TargetLead        seconds of write-ahead the loop keeps, 1.0
    %   MinLead           seconds; below it LowLead is raised and the tick
    %                     writes without the MaxBlocksPerTick bound, 0.25
    %   TickPeriod        seconds, the timer period only, 0.02
    %   MaxBlocksPerTick  new blocks one tick may generate, 4
    %   Seed              uint32; drawn privately when empty (always recorded)
    %   LevelModel        "integrated" | "anchored", "integrated"
    %   RampOn, RampOff   seconds; the stimulus's own gate when empty. RampOff is
    %                     also the length of the hardware gate's closing ramp
    %   ResumePhase       "continue" | "restart"  (tone phase across a pause)
    %   OnUnderrun        "recover" | "stop"
    %   MaxUnderruns      underruns that are recovered; one more faults, Inf
    %   AllowFilterRateMismatch, AllowLutExtrapolation   as for the generator
    %   WatchdogMargin    seconds added to the planned total for MaxSamples,
    %                     TargetLead when empty
    %   Clock             function handle, monotonic seconds (default tic/toc)
    %   RingLength        samples; TargetLead + two blocks rounded up to whole
    %                     blocks when empty
    %   HeartbeatTimeout  seconds for the output's heartbeat watchdog, 5
    %   StallTicks        ticks with the gate open, data queued and no played
    %                     sample before the engine calls the output lost, 50
    %   CloseTimeout      seconds beyond RampOff the gate may take to close, 1
    %   AutoTimer         start_timer on start, stop it in every end state, false
    %   GateShape         ramp shape named in the output's open spec and the
    %                     record, "cos2"
    %   PreflightSeconds, SpeedCheck   generator open checks (10, true)
    %   GeneratorOptions  extra generator Name = Value pairs as a cell, such as
    %                     {'StimgenCommit', "abc", 'CalibrationIdentity', id}
    %   MaxRecordRows     rows kept in the record's Gaps and in its Events,
    %                     each, 10000; further rows are counted, not kept
    %
    % The record's Gate field says what the hardware gate did at the end of a
    % pause or stop: Segments.GateRampStartPlayed is the output's played count
    % where the closing ramp began, Gate.RampOff its length in samples and
    % Gate.Shape its shape. The samples a segment delivered are the regenerated
    % samples times that ramp from that position on.
    %
    % See also: stimgen.stream.BlockGenerator, stimgen.stream.StreamingOutput,
    %           stimgen.stream.SimulatedOutput, stimgen.stream.EngineEventData

    events
        StateChanged
        Gap
        Clipping
        LowLead
        HardwareLost
        Completed
    end

    properties (SetAccess = private)
        State       (1,1) string = "Idle"
        Plan                                    % the generator's StreamPlan, set by open
        FaultReason (1,1) string = ""           % why the engine is Faulted (or emergency stopped)
        TimerTag    (1,1) string = ""           % tag of the engine's timer
        PlannedSamples = []                     % total samples of a planned exposure
        MaxSamples  (1,1) double = Inf          % the output's backstop count
        RingLength  (1,1) double = NaN
        Seed        = []                        % the stream's seed
    end

    properties (Dependent)
        TimerActive     % a timer of this engine exists and is running
    end

    properties (Access = private)
        stim_
        output_
        gen_
        opts_       (1,1) struct
        clock_
        Fs_         (1,1) double = NaN
        countSource_ (1,1) string = "hardware"   % what the output last said its sample counts are
        outInfo_    (1,1) struct = struct()
        rampOffSamples_ (1,1) double = 0
        rampOffSeconds_ (1,1) double = 0
        droppedFraction_ (1,1) double = 0

        % loop state
        pending_        (:,1) double = zeros(0, 1)   % generated, not yet accepted by write
        pendingLast_    (1,1) logical = false
        generationDone_ (1,1) logical = false
        dataEnd_        (1,1) double = Inf           % WriteIndex when the last sample was written
        segOpen_        (1,1) logical = false
        segStartPlayed_ (1,1) double = 0
        baseline_       (1,1) double = 0
        lastPlayed_     (1,1) double = 0             % last confirmed PlayedSamples
        lastLeadSamples_ (1,1) double = 0
        lastUnderrun_   (1,1) double = 0
        prevPlayedTick_ (1,1) double = NaN
        noProgress_     (1,1) double = 0
        lowLeadActive_  (1,1) logical = false
        clipSeen_       (1,1) double = 0
        inTick_         (1,1) logical = false
        closing_        (1,1) string = ""            % "pause" | "stop" while the gate closes
        closeDeadline_  (1,1) double = Inf
        outputOpened_   (1,1) logical = false

        % bookkeeping
        nGaps_          (1,1) double = 0
        gaps_           (1,:) struct = struct('AtPlayedSamples', {}, 'SilenceSamples', {}, 'DetectedMono', {})
        events_         (1,:) struct = struct('Event', {}, 'Detail', {}, 'Mono', {}, 'Wall', {}, 'PlayedSamples', {})
        dropped_        (1,1) struct = struct('Gaps', 0, 'Events', 0)
        lastTick_       (1,1) double = 0
        worstTick_      (1,1) double = 0
        timer_ = []
    end

    properties (Constant, Hidden)
        Terminal = ["Completed", "Stopped", "Faulted"]
    end

    % ------------------------------------------------------------------ %
    methods
        function obj = StreamEngine(stim, output, options)
            arguments
                stim (1,1) stimgen.StimType
                output (1,1) stimgen.stream.StreamingOutput
                options.PlannedDuration = []
                options.PlannedSamples = []
                options.Limits = []
                options.BlockLength (1,1) double {mustBeInteger, mustBePositive} = 4096
                options.TargetLead (1,1) double {mustBePositive, mustBeFinite} = 1.0
                options.MinLead (1,1) double {mustBeNonnegative, mustBeFinite} = 0.25
                options.TickPeriod (1,1) double {mustBePositive, mustBeFinite} = 0.02
                options.MaxBlocksPerTick (1,1) double {mustBeInteger, mustBePositive} = 4
                options.Seed = []
                options.LevelModel (1,1) string {mustBeMember(options.LevelModel, ["integrated", "anchored"])} = "integrated"
                options.RampOn = []
                options.RampOff = []
                options.ResumePhase (1,1) string {mustBeMember(options.ResumePhase, ["continue", "restart"])} = "continue"
                options.OnUnderrun (1,1) string {mustBeMember(options.OnUnderrun, ["recover", "stop"])} = "recover"
                options.MaxUnderruns (1,1) double {mustBeNonnegative} = Inf
                options.AllowFilterRateMismatch (1,1) logical = false
                options.AllowLutExtrapolation (1,1) logical = false
                options.WatchdogMargin = []
                options.Clock = []
                options.RingLength = []
                options.HeartbeatTimeout (1,1) double {mustBePositive} = 5
                options.StallTicks (1,1) double {mustBeInteger, mustBePositive} = 50
                options.CloseTimeout (1,1) double {mustBeNonnegative, mustBeFinite} = 1
                options.AutoTimer (1,1) logical = false
                options.GateShape (1,1) string = "cos2"
                options.PreflightSeconds (1,1) double {mustBeNonnegative, mustBeFinite} = 10
                options.SpeedCheck (1,1) logical = true
                options.GeneratorOptions (1,:) cell = {}
                options.MaxRecordRows (1,1) double {mustBeInteger, mustBePositive} = 10000
            end
            o = options;
            Fs = double(stim.Fs);

            % Planned total.
            if ~isempty(o.PlannedDuration) && ~isempty(o.PlannedSamples)
                error('stimgen:stream:BadOption', 'Give PlannedDuration or PlannedSamples, not both.');
            end
            planned = [];
            if ~isempty(o.PlannedDuration)
                d = o.PlannedDuration;
                if ~(isnumeric(d) && isscalar(d) && isfinite(d) && d > 0)
                    error('stimgen:stream:BadOption', 'PlannedDuration must be a positive number of seconds.');
                end
                planned = round(d * Fs);
                obj.droppedFraction_ = d * Fs - planned;
                if planned < 1
                    error('stimgen:stream:BadOption', 'PlannedDuration is shorter than one sample.');
                end
            elseif ~isempty(o.PlannedSamples)
                v = o.PlannedSamples;
                if ~(isnumeric(v) && isscalar(v) && isfinite(v) && v >= 1 && v == fix(v))
                    error('stimgen:stream:BadOption', 'PlannedSamples must be a positive integer.');
                end
                planned = double(v);
            end
            obj.PlannedSamples = planned;

            % Lead parameters must leave room for a block.
            B = o.BlockLength;
            if o.TargetLead * Fs < 2 * B
                error('stimgen:stream:BadOption', ...
                    'TargetLead (%g s = %d samples) must be at least two blocks (%d samples).', ...
                    o.TargetLead, round(o.TargetLead * Fs), 2 * B);
            end
            if o.MinLead >= o.TargetLead
                error('stimgen:stream:BadOption', 'MinLead must be below TargetLead.');
            end
            if isempty(o.WatchdogMargin)
                o.WatchdogMargin = o.TargetLead;
            elseif ~(isnumeric(o.WatchdogMargin) && isscalar(o.WatchdogMargin) && o.WatchdogMargin > 0)
                error('stimgen:stream:BadOption', ...
                    'WatchdogMargin must be positive: MaxSamples has to lie above the planned total.');
            end
            if ~isempty(o.RingLength)
                r = o.RingLength;
                if ~(isnumeric(r) && isscalar(r) && r == fix(r) && r >= o.TargetLead * Fs + B)
                    error('stimgen:stream:BadOption', ...
                        'RingLength must be an integer of at least TargetLead plus one block.');
                end
            end
            if isempty(o.Clock)
                t0 = tic;
                o.Clock = @() toc(t0);
            elseif ~isa(o.Clock, 'function_handle')
                error('stimgen:stream:BadOption', 'Clock must be a function handle returning seconds.');
            end

            obj.stim_   = stim;
            obj.output_ = output;
            obj.opts_   = o;
            obj.clock_  = o.Clock;
            obj.Fs_     = Fs;
        end

        function tf = get.TimerActive(obj)
            t = obj.timer_;
            tf = ~isempty(t) && isvalid(t) && strcmp(t.Running, 'on');
        end

        function delete(obj)
            % The destructor only takes the timer down; it never touches the output.
            obj.stop_timer_();
        end

        % -------------------------------------------------------------- %
        function plan = open(obj)
            % plan = open(eng)
            % Open the generator (design, gain, headroom, preflight), then the
            % output, then arm it. Nothing is played.
            obj.require_state_("Idle", "open");
            o = obj.opts_;
            Fs = obj.Fs_;
            % The rate was read when the engine was constructed; the
            % generator reads the stimulus's again now. If it has changed
            % since, the output would be opened at one and fed at the other.
            if abs(double(obj.stim_.Fs) - Fs) > 1e-9 * Fs
                error('stimgen:stream:RateMismatch', ...
                    ['The stimulus is now at %g Hz but this engine was made for it at %g Hz. ' ...
                     'Make a new StreamEngine.'], double(obj.stim_.Fs), Fs);
            end
            seed = o.Seed;
            if isempty(seed), seed = private_seed_(); else, seed = uint32(seed); end
            args = {'Limits', o.Limits, 'BlockLength', o.BlockLength, ...
                'LevelModel', o.LevelModel, 'Seed', seed, ...
                'AllowFilterRateMismatch', o.AllowFilterRateMismatch, ...
                'AllowLutExtrapolation', o.AllowLutExtrapolation, ...
                'OutputFullScale', double(obj.output_.fullScale()), ...
                'PreflightSeconds', o.PreflightSeconds, 'SpeedCheck', o.SpeedCheck};
            if ~isempty(o.RampOn),  args = [args, {'RampOn', o.RampOn}]; end
            if ~isempty(o.RampOff), args = [args, {'RampOff', o.RampOff}]; end
            if ~isempty(obj.PlannedSamples)
                args = [args, {'PlannedSamples', obj.PlannedSamples}];
            end
            args = [args, o.GeneratorOptions];
            gen = obj.stim_.open_block_generator(args{:});      % errors leave the output untouched

            try
                rec = gen.record();
                obj.rampOffSamples_ = rec.Ramps.RampOff;
                obj.rampOffSeconds_ = obj.rampOffSamples_ / Fs;

                B = o.BlockLength;
                ring = o.RingLength;
                if isempty(ring)
                    ring = ceil((o.TargetLead * Fs + 2 * B) / B) * B;
                end
                maxSamples = Inf;
                if ~isempty(obj.PlannedSamples)
                    maxSamples = obj.PlannedSamples + round(o.WatchdogMargin * Fs);
                end
                spec = struct('Fs', Fs, 'RingLength', ring, 'MaxSamples', maxSamples, ...
                    'HeartbeatTimeout', o.HeartbeatTimeout, 'GateRamp', obj.rampOffSeconds_, ...
                    'GateShape', char(o.GateShape));
                info = obj.output_.open(spec);
                obj.outputOpened_ = true;
                if abs(info.Fs - Fs) > 1e-9 * Fs
                    error('stimgen:stream:RateMismatch', ...
                        'The output runs at %g Hz but the stimulus at %g Hz.', info.Fs, Fs);
                end
                if info.RingLength < o.TargetLead * Fs + B
                    error('stimgen:stream:RingTooSmall', ...
                        'The output gave a ring of %d samples, too small for TargetLead plus a block.', ...
                        info.RingLength);
                end
                obj.output_.arm();
            catch ME
                gen.close();
                if obj.outputOpened_
                    try, obj.output_.close(); catch, end
                    obj.outputOpened_ = false;
                end
                rethrow(ME);
            end

            obj.gen_ = gen;
            obj.outInfo_ = info;
            obj.RingLength = info.RingLength;
            obj.MaxSamples = info.MaxSamples;
            obj.Seed = seed;
            obj.Plan = gen.Plan;
            obj.set_state_("Open", "");
            plan = obj.Plan;
        end

        function start(obj)
            % start(eng)  First segment, write the lead, start, open the gate.
            obj.require_state_("Open", "start");
            try
                s = obj.read_status_();
                obj.baseline_ = s.PlayedSamples;
                obj.lastPlayed_ = s.PlayedSamples;
                obj.lastUnderrun_ = s.UnderrunSamples;
                obj.prevPlayedTick_ = s.PlayedSamples;
                if ~obj.begin_new_segment_("start", s.PlayedSamples)
                    return      % a Clipping listener stopped the engine
                end
                obj.set_state_("Running", "");
                if obj.opts_.AutoTimer, obj.start_timer(); end
            catch ME
                obj.fail_(ME);
            end
        end

        function pause(obj)
            % pause(eng)  Close the gate with RampOff; the tick that sees it closed finishes the pause.
            if obj.State == "Pausing", return; end
            obj.require_state_("Running", "pause");
            obj.begin_closing_("pause");
        end

        function resume(obj)
            % resume(eng)  A new segment with an onset ramp, the lead, start, gate open without a ramp.
            obj.require_state_("Paused", "resume");
            try
                s = obj.read_status_();
                obj.lastPlayed_ = s.PlayedSamples;
                obj.lastUnderrun_ = s.UnderrunSamples;
                obj.prevPlayedTick_ = s.PlayedSamples;
                if ~obj.begin_new_segment_("resume", s.PlayedSamples)
                    return      % a Clipping listener stopped the engine
                end
                obj.set_state_("Running", "");
            catch ME
                obj.fail_(ME);
            end
        end

        function stop(obj)
            % stop(eng)  Close the gate with RampOff, halt, finish the record. Never an error to repeat.
            switch obj.State
                case {"Stopped", "Completed", "Faulted", "Stopping"}
                    return
                case "Running"
                    obj.begin_closing_("stop");
                case "Pausing"
                    obj.closing_ = "stop";
                    obj.set_state_("Stopping", "");
                    try
                        obj.closing_step_(obj.read_status_());
                    catch ME
                        obj.fail_(ME);
                    end
                case "Paused"
                    obj.set_state_("Stopped", "stop while paused");
                otherwise        % Idle, Open: nothing is playing
                    obj.set_state_("Stopped", "stop before start");
            end
        end

        function emergency_stop(obj)
            % emergency_stop(eng)
            % The first statement is output.stop(): nothing runs before it, no
            % lock, no file, no listener. Then the timer is stopped, the
            % segment closed and listeners told. Never throws.
            confirmed = false;
            try, confirmed = obj.output_.stop(); catch, end        % FIRST
            try
                obj.emergency_rest_(confirmed);
            catch ME
                stimgen.util.vprintf(0, true, ME);
            end
        end

        function tick(obj)
            % tick(eng)  One service pass: one status(), one heartbeat, write-ahead, completion.
            if obj.inTick_, return; end
            if ~any(obj.State == ["Running", "Pausing", "Stopping", "Paused"]), return; end
            obj.inTick_ = true;
            guard = onCleanup(@() obj.leave_tick_()); %#ok<NASGU>
            t0 = obj.clock_();

            try
                s = obj.output_.status();
            catch ME
                obj.fault_("HardwareLost: status failed: " + string(ME.message), true);
                return
            end
            obj.note_count_source_(s);
            if ~s.Connected || s.State == "Faulted"
                obj.fault_("HardwareLost: the output reports it is not connected", true);
                return
            end
            try
                obj.output_.heartbeat();
            catch ME
                obj.fault_("HardwareLost: heartbeat failed: " + string(ME.message), true);
                return
            end
            obj.lastPlayed_ = s.PlayedSamples;
            obj.lastLeadSamples_ = s.WriteIndex - s.PlayIndex;
            if s.Watchdog ~= "None"
                obj.fault_("Watchdog:" + s.Watchdog, false);
                return
            end

            try
                switch obj.State
                    case "Running"
                        obj.service_running_(s);
                    case {"Pausing", "Stopping"}
                        obj.closing_step_(s);
                end
            catch ME
                isLoss = strcmp(ME.identifier, 'stimgen:stream:HardwareLost');
                obj.fault_("Error: " + string(ME.message), isLoss);
                if ~isLoss, rethrow(ME); end
            end

            obj.lastTick_ = obj.clock_() - t0;
            obj.worstTick_ = max(obj.worstTick_, obj.lastTick_);
        end

        function p = progress(obj)
            % p = progress(eng)  What the last tick saw; no device call.
            active = obj.active_samples_();
            planned = obj.PlannedSamples;
            if isempty(planned)
                plannedN = NaN;  remaining = NaN;
            else
                plannedN = planned;  remaining = max(0, planned - active) / obj.Fs_;
            end
            clipped = 0;  peak = 0;  segIdx = 0;
            if ~isempty(obj.gen_)
                clipped = obj.gen_.ClippedSamples;
                peak = obj.gen_.PeakSeen;
                segIdx = obj.gen_.SegmentIndex;
            end
            p = struct('State', obj.State, 'ActiveSamples', active, ...
                'ActiveSeconds', active / obj.Fs_, 'PlannedSamples', plannedN, ...
                'RemainingSeconds', remaining, ...
                'Lead', obj.lastLeadSamples_ / obj.Fs_, 'LeadSamples', obj.lastLeadSamples_, ...
                'Underruns', obj.nGaps_, 'UnderrunSamples', obj.lastUnderrun_, ...
                'ClippedSamples', clipped, 'PeakSeen', peak, 'Segment', segIdx, ...
                'LastTickSeconds', obj.lastTick_, 'WorstTickSeconds', obj.worstTick_, ...
                'FaultReason', obj.FaultReason);
        end

        function rec = record(obj)
            % rec = record(eng)
            % The generator's StreamRecord with Gaps, Events, Gate and Engine
            % filled in by the engine. Callable at any time after open.
            if isempty(obj.gen_)
                error('stimgen:stream:BadState', 'The engine has no record before open.');
            end
            o = obj.opts_;
            rec = obj.gen_.record();
            rec.Gaps = obj.gaps_;
            rec.Events = obj.events_;
            rec.Gate = struct('RampOff', obj.rampOffSamples_, 'RampOffSeconds', obj.rampOffSeconds_, ...
                'Shape', o.GateShape);
            options = struct('TargetLead', o.TargetLead, 'MinLead', o.MinLead, ...
                'TickPeriod', o.TickPeriod, 'MaxBlocksPerTick', o.MaxBlocksPerTick, ...
                'ResumePhase', o.ResumePhase, 'OnUnderrun', o.OnUnderrun, ...
                'MaxUnderruns', o.MaxUnderruns, 'WatchdogMargin', o.WatchdogMargin, ...
                'HeartbeatTimeout', o.HeartbeatTimeout, 'StallTicks', o.StallTicks, ...
                'CloseTimeout', o.CloseTimeout);
            rec.Engine = struct('State', obj.State, 'FaultReason', obj.FaultReason, ...
                'PlannedSamples', obj.PlannedSamples, 'PlannedDroppedFraction', obj.droppedFraction_, ...
                'MaxSamples', obj.MaxSamples, 'RingLength', obj.RingLength, ...
                'ActiveSamples', obj.active_samples_(), 'Underruns', obj.nGaps_, ...
                'CountSource', obj.countSource_, 'Options', options, ...
                'OutputInfo', obj.outInfo_, 'DroppedRows', obj.dropped_);
        end

        function close(obj)
            % close(eng)  Timer first, then the output and the generator. Never throws.
            obj.stop_timer_();
            if any(obj.State == ["Running", "Pausing", "Stopping"])
                obj.emergency_stop();
            elseif any(obj.State == ["Open", "Paused"])
                obj.set_state_("Stopped", "closed");
            end
            if obj.outputOpened_
                try, obj.output_.close(); catch, end
                obj.outputOpened_ = false;
            end
            if ~isempty(obj.gen_)
                try, obj.gen_.close(); catch, end
            end
        end

        % -------------------------------------------------------------- %
        function start_timer(obj)
            % start_timer(eng)
            % Call tick every TickPeriod: fixedSpacing so a stall does not
            % queue late ticks, BusyMode drop, a tag unique to this engine, and
            % an ErrorFcn that calls emergency_stop.
            if obj.TimerActive, return; end
            obj.stop_timer_();
            persistent n
            if isempty(n), n = 0; end
            n = n + 1;
            obj.TimerTag = sprintf('stimgen.stream.StreamEngine.%.0f.%d', ...
                posixtime(datetime('now', 'TimeZone', 'UTC')) * 1000, n);
            t = timer('ExecutionMode', 'fixedSpacing', 'BusyMode', 'drop', ...
                'Period', obj.opts_.TickPeriod, 'Tag', char(obj.TimerTag), ...
                'TimerFcn', @(~, ~) obj.tick(), ...
                'ErrorFcn', @(~, ~) obj.emergency_stop());
            obj.timer_ = t;
            start(t);
        end

        function stop_timer(obj)
            % stop_timer(eng)  Stop and delete the engine's timer (and any stale one with its tag).
            obj.stop_timer_();
        end
    end

    % ------------------------------------------------------------------ %
    methods (Access = private)
        function require_state_(obj, wanted, what)
            if ~any(obj.State == wanted)
                error('stimgen:stream:BadState', '%s needs the engine in state %s, not %s.', ...
                    what, strjoin(wanted, '/'), obj.State);
            end
        end

        function leave_tick_(obj)
            obj.inTick_ = false;
        end

        function a = active_samples_(obj)
            a = max(0, obj.lastPlayed_ - obj.baseline_);
        end

        function s = read_status_(obj)
            % A status that must show a live link.
            s = obj.output_.status();
            obj.note_count_source_(s);
            if ~s.Connected || s.State == "Faulted"
                error('stimgen:stream:HardwareLost', 'The output reports it is not connected.');
            end
        end

        function note_count_source_(obj, s)
            % An output may report that its counts are "estimated" rather
            % than read from the hardware; the record says which, instead of
            % always saying "hardware". "estimated" once is "estimated".
            if isstruct(s) && isfield(s, 'CountSource') && string(s.CountSource) == "estimated"
                obj.countSource_ = "estimated";
            end
        end

        function fail_(obj, ME)
            % An error outside tick: the engine faults, and the error goes on.
            isLoss = strcmp(ME.identifier, 'stimgen:stream:HardwareLost');
            obj.fault_("Error: " + string(ME.message), isLoss);
            rethrow(ME);
        end

        % ---- segments and the write-ahead ---- %
        function started = begin_new_segment_(obj, reason, playedNow)
            % A new generator segment, its lead written, the output started
            % and its gate opened without a ramp (the generator owns the onset).
            %
            % started is false when the output was NOT started: writing the
            % lead can report clipping, a Clipping listener may answer that
            % with emergency_stop() (or stop()), and the engine is then in
            % a terminal state with its output halted. Starting the output
            % and opening the gate regardless -- what this did -- overrode
            % the stop, and start()/resume() then set the state back to
            % Running over it.
            started = false;
            args = {};
            if ~isempty(obj.PlannedSamples)
                args = {'Remaining', obj.PlannedSamples - (playedNow - obj.baseline_)};
            end
            if reason == "resume" && obj.opts_.ResumePhase == "restart" ...
                    && isa(obj.gen_, 'stimgen.stream.ToneGenerator')
                args = [args, {'ToneStart', 0}];
            end
            args = [args, {'StartPlayedSamples', playedNow}];
            obj.gen_.begin_segment(reason, args{:});
            obj.segOpen_ = true;
            obj.segStartPlayed_ = playedNow;
            obj.pending_ = zeros(0, 1);
            obj.pendingLast_ = false;
            obj.generationDone_ = false;
            obj.dataEnd_ = Inf;
            obj.noProgress_ = 0;
            obj.lowLeadActive_ = false;
            obj.lastLeadSamples_ = obj.write_ahead_(0, 0, Inf);
            obj.report_clipping_();
            if any(obj.State == obj.Terminal)
                return      % a listener stopped the engine: leave it stopped
            end
            obj.output_.start();
            obj.output_.gate(true, 0);
            started = true;
        end

        function wi = write_ahead_(obj, wi, pi, maxBlocks)
            % Generate and write until the lead reaches TargetLead less one
            % block, at most maxBlocks new blocks. What the ring does not
            % accept stays in pending_ and goes first next time.
            B = obj.opts_.BlockLength;
            target = obj.opts_.TargetLead * obj.Fs_;
            blocks = 0;
            while true
                if ~isempty(obj.pending_)
                    k = obj.output_.write(obj.pending_);
                    wi = wi + k;
                    if k < numel(obj.pending_)
                        obj.pending_ = obj.pending_(k + 1:end);
                        return
                    end
                    obj.pending_ = zeros(0, 1);
                    if obj.pendingLast_
                        obj.generationDone_ = true;
                        obj.dataEnd_ = wi;
                        return
                    end
                end
                if obj.generationDone_ || (wi - pi) >= target - B || blocks >= maxBlocks
                    return
                end
                [y, info] = obj.gen_.next_block();
                blocks = blocks + 1;
                obj.pending_ = y(:);
                obj.pendingLast_ = info.Last;
            end
        end

        function report_clipping_(obj)
            c = obj.gen_.ClippedSamples;
            d = c - obj.clipSeen_;
            if d > 0
                obj.clipSeen_ = c;
                obj.add_event_("Clipping", sprintf('%d samples', d));
                obj.notify_("Clipping", struct('NewClipped', d, 'TotalClipped', c));
            end
        end

        % ---- the running tick ---- %
        function service_running_(obj, s)
            o = obj.opts_;
            Fs = obj.Fs_;
            active = s.PlayedSamples - obj.baseline_;

            % Underrun: new silence while data was still to come.
            du = s.UnderrunSamples - obj.lastUnderrun_;
            if du > 0
                obj.lastUnderrun_ = s.UnderrunSamples;
                if s.PlayIndex < obj.dataEnd_
                    obj.handle_gap_(s, du);
                    return
                end
            end

            % No progress: gate open, data queued, played count not moving.
            if s.GateState == "Open" && s.State == "Running" && s.WriteIndex > s.PlayIndex ...
                    && s.PlayedSamples == obj.prevPlayedTick_
                obj.noProgress_ = obj.noProgress_ + 1;
                if obj.noProgress_ >= o.StallTicks
                    obj.fault_(sprintf('HardwareLost: NoProgress, the played count did not move for %d ticks', ...
                        obj.noProgress_), true);
                    return
                end
            else
                obj.noProgress_ = 0;
            end
            obj.prevPlayedTick_ = s.PlayedSamples;

            % Lead.
            lead = s.WriteIndex - s.PlayIndex;
            low = ~obj.generationDone_ && lead < o.MinLead * Fs;
            if low && ~obj.lowLeadActive_
                obj.lowLeadActive_ = true;
                obj.add_event_("LowLead", sprintf('%d samples', lead));
                obj.notify_("LowLead", struct('LeadSamples', lead, 'MinLeadSamples', o.MinLead * Fs));
            elseif ~low
                obj.lowLeadActive_ = false;
            end
            maxBlocks = o.MaxBlocksPerTick;
            if low, maxBlocks = Inf; end
            wi = obj.write_ahead_(s.WriteIndex, s.PlayIndex, maxBlocks);
            obj.lastLeadSamples_ = wi - s.PlayIndex;
            obj.report_clipping_();
            if obj.State ~= "Running", return; end      % a listener stopped the engine

            % Completion: all data played and the planned count reached.
            if ~isempty(obj.PlannedSamples) && obj.generationDone_ ...
                    && s.PlayIndex >= obj.dataEnd_ && active >= obj.PlannedSamples
                obj.finish_completed_(s, NaN);
            end
        end

        function handle_gap_(obj, s, du)
            % The output ran dry: silence went out and the latch is set.
            o = obj.opts_;
            active = s.PlayedSamples - obj.baseline_;
            obj.nGaps_ = obj.nGaps_ + 1;
            nRows = numel(obj.gaps_);
            obj.append_row_("gaps_", "Gaps", struct('AtPlayedSamples', active, ...
                'SilenceSamples', du, 'DetectedMono', obj.clock_()));
            rowKept = numel(obj.gaps_) > nRows;      % not dropped by MaxRecordRows
            obj.add_event_("Gap", sprintf('%d silent samples at %d', du, active));
            obj.notify_("Gap", struct('AtPlayedSamples', active, 'SilenceSamples', du, 'Count', obj.nGaps_));
            if obj.State ~= "Running", return; end
            if o.OnUnderrun == "stop"
                obj.fault_("Underrun", false);
                return
            end
            if obj.nGaps_ > o.MaxUnderruns
                obj.fault_(sprintf('MaxUnderruns: %d underruns', obj.nGaps_), false);
                return
            end
            % Recover: the output is already silent. Close the gate, discard
            % the ring (arm clears the latch), start a segment with an onset ramp.
            obj.output_.gate(false, 0);
            obj.output_.halt();
            % The counts as they stand now that the output has stopped, not as
            % they stood in the snapshot this tick began with. The output went
            % on emitting, and counting, silence between that snapshot and the
            % gate closing just above; left at the snapshot, the next tick
            % would read those samples as a NEW underrun and cut the segment
            % started below -- a false gap in the record, an unramped gate on
            % sound that was playing normally, and MaxUnderruns used up twice
            % as fast. That silence belongs to this gap, so its row gets it.
            played = s.PlayedSamples;
            try
                sNow = obj.output_.status();
            catch
                sNow = [];
            end
            if ~isempty(sNow) && sNow.Connected
                extra = sNow.UnderrunSamples - s.UnderrunSamples;
                if extra > 0
                    obj.lastUnderrun_ = sNow.UnderrunSamples;
                    if rowKept
                        obj.gaps_(end).SilenceSamples = obj.gaps_(end).SilenceSamples + extra;
                    end
                end
                played = max(played, sNow.PlayedSamples);
            end
            obj.output_.arm();
            delivered = min(played - obj.segStartPlayed_, obj.gen_.Generated);
            obj.gen_.end_segment(delivered, "underrun", NaN);
            obj.segOpen_ = false;
            obj.pending_ = zeros(0, 1);
            obj.begin_new_segment_("underrun", played);
            obj.prevPlayedTick_ = played;
        end

        function finish_completed_(obj, s, gateRampStart)
            % The planned count is played: gate closed (no ramp, the data had it), halt.
            obj.output_.gate(false, 0);
            obj.output_.halt();
            delivered = min(s.PlayedSamples - obj.segStartPlayed_, obj.gen_.Generated);
            obj.gen_.end_segment(delivered, "complete", gateRampStart);
            obj.segOpen_ = false;
            obj.pending_ = zeros(0, 1);
            obj.set_state_("Completed", "");
            obj.notify_("Completed", struct('ActiveSamples', s.PlayedSamples - obj.baseline_));
        end

        % ---- pause and stop ---- %
        function begin_closing_(obj, kind)
            try
                obj.output_.gate(false, obj.rampOffSeconds_);
                obj.closing_ = kind;
                obj.closeDeadline_ = obj.clock_() + obj.rampOffSeconds_ + obj.opts_.CloseTimeout;
                if kind == "pause", obj.set_state_("Pausing", ""); else, obj.set_state_("Stopping", ""); end
                s = obj.read_status_();
                obj.lastPlayed_ = s.PlayedSamples;
                obj.closing_step_(s);
            catch ME
                obj.fail_(ME);
            end
        end

        function closing_step_(obj, s)
            % The gate is closing: when it has closed, the count is final.
            if s.GateState ~= "Closed"
                if obj.clock_() > obj.closeDeadline_
                    obj.fault_("GateCloseTimeout", false);
                end
                return
            end
            delivered = min(s.PlayedSamples - obj.segStartPlayed_, obj.gen_.Generated);
            rampStart = s.GateRampStartPlayed;
            active = s.PlayedSamples - obj.baseline_;
            obj.output_.halt();
            obj.pending_ = zeros(0, 1);
            if obj.closing_ == "pause"
                if ~isempty(obj.PlannedSamples) && active >= obj.PlannedSamples
                    % The exposure ended while the gate was closing.
                    obj.gen_.end_segment(delivered, "complete", rampStart);
                    obj.segOpen_ = false;
                    obj.set_state_("Completed", "");
                    obj.notify_("Completed", struct('ActiveSamples', active));
                else
                    obj.output_.arm();                  % the ring is discarded
                    obj.gen_.end_segment(delivered, "pause", rampStart);
                    obj.segOpen_ = false;
                    obj.set_state_("Paused", "");
                end
            else
                obj.gen_.end_segment(delivered, "stop", rampStart);
                obj.segOpen_ = false;
                obj.set_state_("Stopped", "");
            end
        end

        % ---- faults and emergency stop ---- %
        function fault_(obj, reason, isLoss)
            % Best-effort output.stop(), the segment closed with the last
            % confirmed count (never extrapolated), state Faulted.
            if any(obj.State == obj.Terminal), return; end
            reason = string(reason);
            try, obj.output_.stop(); catch, end
            if obj.segOpen_ && ~isempty(obj.gen_)
                delivered = min(max(obj.lastPlayed_ - obj.segStartPlayed_, 0), obj.gen_.Generated);
                try, obj.gen_.end_segment(delivered, "fault", NaN); catch, end
                obj.segOpen_ = false;
            end
            obj.pending_ = zeros(0, 1);
            obj.FaultReason = reason;
            stimgen.util.vprintf(0, true, "StreamEngine fault: " + reason);
            obj.set_state_("Faulted", reason);
            if isLoss
                obj.add_event_("HardwareLost", reason);
                obj.notify_("HardwareLost", struct('Reason', reason, ...
                    'LastConfirmedPlayed', obj.active_samples_(), 'Confirmed', false));
            end
        end

        function emergency_rest_(obj, confirmed)
            % Everything after output.stop() in emergency_stop.
            if any(obj.State == obj.Terminal), return; end
            obj.stop_timer_();
            try
                s = obj.output_.status();
                if s.Connected, obj.lastPlayed_ = s.PlayedSamples; end
            catch
            end
            if obj.segOpen_ && ~isempty(obj.gen_)
                delivered = min(max(obj.lastPlayed_ - obj.segStartPlayed_, 0), obj.gen_.Generated);
                try, obj.gen_.end_segment(delivered, "stop", NaN); catch, end
                obj.segOpen_ = false;
            end
            obj.pending_ = zeros(0, 1);
            obj.FaultReason = "EmergencyStop";
            obj.add_event_("EmergencyStop", sprintf('confirmed = %d', confirmed));
            obj.set_state_("Stopped", "emergency stop");
            if ~confirmed
                obj.add_event_("HardwareLost", "emergency stop not confirmed");
                obj.notify_("HardwareLost", struct('Reason', "emergency stop not confirmed", ...
                    'LastConfirmedPlayed', obj.active_samples_(), 'Confirmed', false));
            end
        end

        % ---- state, events, record rows ---- %
        function set_state_(obj, new, detail)
            old = obj.State;
            obj.State = new;
            obj.add_event_("StateChanged", new);
            if any(new == obj.Terminal)
                obj.stop_timer_();
            end
            stimgen.util.vprintf(2, "StreamEngine: %s -> %s", char(old), char(new));
            obj.notify_("StateChanged", struct('From', old, 'To', new, 'Detail', string(detail)));
        end

        function notify_(obj, name, data)
            data.State = obj.State;
            data.Mono = obj.clock_();
            try
                notify(obj, char(name), stimgen.stream.EngineEventData(data));
            catch ME
                stimgen.util.vprintf(0, true, ME);      % a listener's error is not the engine's
            end
        end

        function add_event_(obj, name, detail)
            row = struct('Event', string(name), 'Detail', string(detail), ...
                'Mono', obj.clock_(), 'Wall', posixtime(datetime('now', 'TimeZone', 'UTC')), ...
                'PlayedSamples', obj.active_samples_());
            obj.append_row_("events_", "Events", row);
        end

        function append_row_(obj, prop, key, row)
            % Rows are kept up to MaxRecordRows each; the rest are counted.
            if numel(obj.(prop)) >= obj.opts_.MaxRecordRows
                obj.dropped_.(key) = obj.dropped_.(key) + 1;
            else
                obj.(prop)(end + 1) = row;
            end
        end

        % ---- timer ---- %
        function stop_timer_(obj)
            t = obj.timer_;
            obj.timer_ = [];
            try
                if ~isempty(t) && isvalid(t)
                    stop(t);
                    delete(t);
                end
            catch
            end
            try
                if strlength(obj.TimerTag) > 0
                    stale = timerfindall('Tag', char(obj.TimerTag));
                    if ~isempty(stale)
                        stop(stale);
                        delete(stale);
                    end
                end
            catch
            end
        end
    end
end
