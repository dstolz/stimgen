classdef (Abstract) StreamingOutput < handle
    % stimgen.stream.StreamingOutput
    %
    % Abstract contract for a hardware output that is fed a long signal in
    % blocks while it plays: a ring of samples the output stage consumes at
    % its own sample rate, an output gate with its own ramp, and watchdogs
    % that silence the output if the writer stops.
    %
    % It is the streaming counterpart of stimgen.calibration.HwAdapter
    % (blocking whole-buffer play and record) and, like it, names no host
    % application and no particular device. Concrete backends: the simulated
    % output stimgen.stream.SimulatedOutput; a sound-card backend and a TDT
    % backend are written against this contract.
    %
    % Methods (abstract):
    %   info = open(obj, spec)     - claim the device and configure it
    %   close(obj)                 - release it
    %   arm(obj)                   - flush the ring, clear the underrun latch,
    %                                reset the indices; no output
    %   start(obj)                 - begin consuming the ring from PlayIndex
    %   halt(obj)                  - stop consuming, gate closed first;
    %                                the output stays open
    %   n = write(obj, y)          - append y at WriteIndex; returns the
    %                                number of samples accepted
    %   gate(obj, open, ramp)      - open or close the output gate, with a ramp
    %   confirmed = stop(obj)      - emergency stop; never throws
    %   s = status(obj)            - one snapshot of the device
    %   heartbeat(obj)             - keep-alive for the heartbeat watchdog
    %
    % Methods (concrete defaults, override when the backend can):
    %   supportsCapture            - false
    %   startCapture, readCapture  - error stimgen:stream:CaptureNotSupported
    %   fullScale                  - NaN (same meaning as HwAdapter.full_scale)
    %   mixerState                 - struct(), a backend record for the log
    %
    % Static helpers (use them, so a backend cannot drift from the contract):
    %   stimgen.stream.StreamingOutput.empty_status()  - status with every field
    %   stimgen.stream.StreamingOutput.empty_info()    - open's info with every field
    %
    % SPEC passed to open (a struct)
    %   Fs               output sample rate in Hz (required)
    %   RingLength       ring size in samples (required)
    %   MaxSamples       backstop: played samples after which the output
    %                    stops itself; Inf = none (default Inf)
    %   HeartbeatTimeout seconds without a heartbeat after which the output
    %                    stops itself; Inf = none (default Inf)
    %   GateRamp         default gate ramp in seconds (default 0)
    %
    % INFO returned by open (a struct)
    %   ContractVersion  integer, the version of this contract the backend
    %                    implements (stimgen.stream.StreamingOutput.ContractVersion)
    %   SessionToken     identifies this open on the device so a later
    %                    session can tell it from a stale one; empty ("") for
    %                    a backend that has none (the simulator)
    %   Backend, Fs, RingLength, MaxSamples, HeartbeatTimeout, GateRamp
    %                    what the device actually accepted, which may differ
    %                    from the request (Fs especially)
    %
    % INDEX SEMANTICS
    % WriteIndex and PlayIndex are absolute sample numbers within one arm
    % epoch. WriteIndex is the next sample to be written; PlayIndex is the
    % next sample the output stage will take from the ring. Both are 0 after
    % arm. The ring holds RingLength samples, sample number k living in slot
    % mod(k, RingLength). Lead = WriteIndex - PlayIndex is what is queued.
    % write is an offset write at mod(WriteIndex, RingLength) and never
    % overwrites unplayed data: it accepts fewer samples than offered when
    % WriteIndex + n - PlayIndex would exceed RingLength, and returns the
    % count it accepted (the caller offers the rest again later).
    %
    % STATUS FIELDS (one struct, one device round trip)
    %   Connected           true only if the device link was confirmed in
    %                       this call; never a cached value
    %   State               "Closed" | "Open" | "Armed" | "Running" | "Faulted"
    %   GateState           "Closed" | "Opening" | "Open" | "Closing"
    %   WriteIndex          as above
    %   PlayIndex           as above
    %   PlayedSamples       cumulative since open: samples taken from the ring
    %                       while the gate passed them, ramps included; not
    %                       silence, not gate-closed time; survives arm and halt
    %   UnderrunSamples     cumulative silence samples emitted because the
    %                       ring was empty while running with the gate passing
    %   UnderrunLatched     sticky until arm; the output is silence while
    %                       latched and old data is never replayed
    %   Watchdog            "None" | "MaxSamples" | "Heartbeat"
    %   CountSource         "hardware" or "estimated"
    %   CountUncertainty    samples; 0 for a hardware counter
    %   GateRampStartPlayed PlayedSamples when the last gate command began,
    %                       or NaN if none yet
    %   Clipped             samples the backend itself clamped (0 if it does not)
    %   Mono                monotonic seconds at the end of the call
    %   Wall                wall clock as posixtime at the end of the call
    %
    % THE SIX BACKEND RULES
    %   1. write is bounded in time and never blocks waiting for the device;
    %      a backend that must block pumps from status/heartbeat instead.
    %   2. gate(false, r) takes effect without the caller's help after it
    %      returns: the output is silent after r seconds and PlayedSamples
    %      stops advancing at that point. The gate opens instantly when the
    %      ramp is 0; the writer owns onset ramps, the gate owns closing ramps.
    %   3. stop() calls nothing that can block on I/O other than the gate
    %      command, catches every error, returns whether closure was
    %      confirmed, and is safe at any time and when called twice.
    %   4. When MaxSamples is reached, or HeartbeatTimeout passes with no
    %      heartbeat, the backend closes the gate and halts and reports it in
    %      Watchdog. MaxSamples is a backstop with no ramp of its own; the
    %      caller ends an exposure by its own count.
    %   5. PlayIndex and PlayedSamples in one status come from the same
    %      instant.
    %   6. After the last written sample is consumed the output is silence and
    %      the underrun latch is set; a caller that knows where its data ends
    %      treats PlayIndex >= data end as the normal end, not a gap.
    %
    % Also: arm discards the ring but PlayedSamples survives it; a pause is
    % gate closed, halt, arm, then a new segment is written.
    %
    % See also: stimgen.stream.SimulatedOutput, stimgen.calibration.HwAdapter

    properties (Constant)
        ContractVersion = 1     % version of this contract
    end

    methods (Abstract)
        % info = open(obj, spec)
        % Claim the device and configure it from the SPEC struct (see the
        % class help). Returns the INFO struct. Leaves the state "Open",
        % gate closed, indices 0, PlayedSamples 0.
        info = open(obj, spec)

        % close(obj)
        % Close the gate, halt, and release the device. State "Closed".
        close(obj)

        % arm(obj)
        % Flush the ring, clear the underrun latch and any watchdog report,
        % reset WriteIndex and PlayIndex to 0. Produces no output.
        % PlayedSamples and UnderrunSamples are kept.
        arm(obj)

        % start(obj)
        % Begin consuming the ring from PlayIndex. The gate stays as set.
        start(obj)

        % halt(obj)
        % Stop consuming. The gate is closed first. The output stays open.
        halt(obj)

        % n = write(obj, y)
        % Append the samples y (volts) at WriteIndex. Returns the number
        % accepted, which is less than numel(y) when the ring is too full.
        n = write(obj, y)

        % gate(obj, open, rampSeconds)
        % Open or close the output gate; the ramp is performed by the
        % output itself. rampSeconds defaults to the GateRamp of open.
        gate(obj, open, rampSeconds)

        % confirmed = stop(obj)
        % Emergency stop: close the gate with the shortest ramp the backend
        % supports, halt. Never throws. Returns true if closure was confirmed.
        confirmed = stop(obj)

        % s = status(obj)
        % One snapshot, one device round trip, with every field listed in
        % the class help. Doubles as the connection test.
        s = status(obj)

        % heartbeat(obj)
        % Keep-alive for the heartbeat watchdog. May be a no-op.
        heartbeat(obj)
    end

    methods
        function tf = supportsCapture(~)
            % tf = supportsCapture(obj)
            % True if the output can record a finite stretch of input.
            tf = false;
        end

        function startCapture(~, ~, ~)
            % startCapture(obj, nSamples, channel)
            % Begin recording nSamples from the given input channel.
            error('stimgen:stream:CaptureNotSupported', ...
                'This streaming output cannot capture.');
        end

        function [x, done] = readCapture(~) %#ok<STOUT>
            % [x, done] = readCapture(obj)
            % Return what has been captured so far and whether it is complete.
            error('stimgen:stream:CaptureNotSupported', ...
                'This streaming output cannot capture.');
        end

        function v = fullScale(~)
            % v = fullScale(obj)
            % Largest output voltage the converter can produce; NaN when
            % unknown (same meaning as HwAdapter.full_scale).
            v = NaN;
        end

        function m = mixerState(~)
            % m = mixerState(obj)
            % Backend-specific record of the device's mixer or routing
            % state, for the session log. struct() when there is none.
            m = struct();
        end
    end

    methods (Static)
        function s = empty_status()
            % s = StreamingOutput.empty_status()
            % A status struct with every field of the contract, set to the
            % values of a closed output. Backends start from this and fill in.
            s = struct( ...
                'Connected',           false, ...
                'State',               "Closed", ...
                'GateState',           "Closed", ...
                'WriteIndex',          0, ...
                'PlayIndex',           0, ...
                'PlayedSamples',       0, ...
                'UnderrunSamples',     0, ...
                'UnderrunLatched',     false, ...
                'Watchdog',            "None", ...
                'CountSource',         "hardware", ...
                'CountUncertainty',    0, ...
                'GateRampStartPlayed', NaN, ...
                'Clipped',             0, ...
                'Mono',                NaN, ...
                'Wall',                NaN);
        end

        function info = empty_info()
            % info = StreamingOutput.empty_info()
            % The struct open returns, with every field of the contract.
            info = struct( ...
                'ContractVersion', stimgen.stream.StreamingOutput.ContractVersion, ...
                'SessionToken',    "", ...
                'Backend',         "", ...
                'Fs',              NaN, ...
                'RingLength',      NaN, ...
                'MaxSamples',      Inf, ...
                'HeartbeatTimeout', Inf, ...
                'GateRamp',        0);
        end
    end
end
