classdef SimulatedOutput < stimgen.stream.StreamingOutput
    % stimgen.stream.SimulatedOutput
    %
    % A streaming output with no device behind it, implementing the whole
    % stimgen.stream.StreamingOutput contract: a ring, an output gate with a
    % real ramp shape, the underrun latch, the MaxSamples and heartbeat
    % watchdogs, and a played-sample count. It lives in the package so a
    % host's own tests can use it, and it plays no sound.
    %
    % Two clock modes
    %   Deterministic (default)  nothing is consumed until the test calls
    %                            advance(seconds) or advance_samples(n); no
    %                            real time is involved. Alternate the writer's
    %                            work with advance.
    %   Real time                'RealTime', true: while running, samples are
    %                            consumed as the injectable monotonic clock
    %                            advances, at every call into the output. The
    %                            clock is a function handle returning seconds
    %                            ('Clock', @() ...); the default is based on
    %                            tic/toc. advance still works and adds time.
    %
    % Construction (name-value)
    %   'RealTime'   logical, default false
    %   'Clock'      function handle returning monotonic seconds
    %   'PlayedCap'  most samples kept in Played (default 1e7)
    %   'FullScale'  value fullScale() reports (default NaN)
    %
    % Extra field in the open spec: GateShape, "cos2" (default, the stimgen
    % window shape) or "linear". A gate ramp of r seconds is round(r*Fs)
    % output samples. A closing ramp starts at the gain the gate has when it
    % is commanded (1 when open) and follows cos^2(pi/2 * k/R) for k = 0..R-1,
    % then the output is exactly 0. An opening ramp follows sin^2(pi/2 * k/R)
    % and is then exactly 1; a ramp of 0 opens instantly.
    %
    % What it does with time. Only while Running does anything pass. With the
    % gate closed nothing is consumed and nothing is delivered. With the gate
    % passing, each output sample takes one sample from the ring (multiplied
    % by the gate gain, appended to Played, counted in PlayedSamples); when the
    % ring is empty or the underrun latch is set the output is silence, which
    % is counted in UnderrunSamples and not in PlayedSamples. Heartbeat age
    % also counts Running time, in output samples.
    %
    % Fault injection (for tests)
    %   inject_disconnect       the device is gone: status reports
    %                           Connected = false, State "Faulted"; write, arm,
    %                           start, halt, gate and heartbeat throw
    %                           stimgen:stream:HardwareLost; stop() returns
    %                           false without throwing; nothing is consumed
    %   inject_reconnect        undoes it (State becomes "Closed"; open again)
    %   inject_stall(seconds)   the writer did not run for that long: output
    %                           time passes (as advance) with no write and no
    %                           heartbeat in it
    %   inject_underrun         latches the underrun now, as if the ring had
    %                           run dry
    %   drop_heartbeat(tf)      heartbeat() does nothing (default true)
    %
    % Played holds the samples delivered after the gate, in order, for tests
    % to compare with regenerated samples. It grows as needed up to
    % PlayedCap samples; PlayedCapReached is set when later samples were not
    % kept. It is cleared by open and survives arm and halt, like
    % PlayedSamples. Memory is otherwise bounded by RingLength.
    %
    % Example
    %   out = stimgen.stream.SimulatedOutput;
    %   out.open(struct('Fs', 48000, 'RingLength', 4800));
    %   out.arm; out.write(randn(2400,1)); out.start; out.gate(true, 0);
    %   out.advance(0.02);
    %   s = out.status;  y = out.Played;
    %
    % See also: stimgen.stream.StreamingOutput

    properties
        RealTime (1,1) logical = false      % consume by clock instead of advance
        Clock = []                          % function handle returning seconds
        PlayedCap (1,1) double {mustBePositive} = 1e7   % most samples kept in Played
    end

    properties (SetAccess = private)
        PlayedCapReached (1,1) logical = false   % Played stopped growing at the cap
        Fs (1,1) double = NaN                    % output rate set by open
        RingLength (1,1) double = 0              % ring size set by open
    end

    properties (Dependent)
        Played      % column vector of delivered samples (after the gate)
    end

    properties (Access = private)
        FullScale_ (1,1) double = NaN
        MaxSamples_ (1,1) double = Inf
        HeartbeatTimeout_ (1,1) double = Inf
        GateRamp_ (1,1) double = 0
        GateShape_ (1,1) string = "cos2"

        Ring_ (:,1) double = zeros(0,1)
        WriteIndex_ (1,1) double = 0
        PlayIndex_ (1,1) double = 0
        PlayedSamples_ (1,1) double = 0
        UnderrunSamples_ (1,1) double = 0
        Latched_ (1,1) logical = false
        Watchdog_ (1,1) string = "None"
        State_ (1,1) string = "Closed"
        Lost_ (1,1) logical = false             % injected disconnect
        DropHeartbeat_ (1,1) logical = false

        GateState_ (1,1) string = "Closed"
        RampPos_ (1,1) double = 0               % output samples into the ramp
        RampLen_ (1,1) double = 0
        RampStartGain_ (1,1) double = 0
        RampStartPlayed_ (1,1) double = NaN

        HbAge_ (1,1) double = 0                 % Running samples since the heartbeat
        ClockRef_ (1,1) double = 0
        Carry_ (1,1) double = 0                 % fractional sample carried in real time

        PlayedBuf_ (:,1) double = zeros(0,1)
        PlayedN_ (1,1) double = 0
    end

    % ------------------------------------------------------------------ %
    methods
        function obj = SimulatedOutput(varargin)
            % obj = SimulatedOutput(Name, Value, ...)  See the class help.
            p = inputParser;
            p.addParameter('RealTime',  false);
            p.addParameter('Clock',     []);
            p.addParameter('PlayedCap', 1e7);
            p.addParameter('FullScale', NaN);
            p.parse(varargin{:});
            obj.RealTime  = p.Results.RealTime;
            obj.PlayedCap = p.Results.PlayedCap;
            obj.FullScale_ = p.Results.FullScale;
            clk = p.Results.Clock;
            if isempty(clk)
                t0 = tic;
                clk = @() toc(t0);      % default: monotonic seconds since construction
            end
            obj.Clock = clk;
        end

        function set.Clock(obj, f)
            if ~isa(f, 'function_handle')
                error('stimgen:stream:BadArgument', 'Clock must be a function handle returning seconds.');
            end
            obj.Clock = f;
        end

        function y = get.Played(obj)
            y = obj.PlayedBuf_(1:obj.PlayedN_);
        end

        % -------------------------------------------------------------- %
        function info = open(obj, spec)
            % info = open(obj, spec)  See stimgen.stream.StreamingOutput.
            if obj.Lost_
                error('stimgen:stream:HardwareLost', 'The simulated device is disconnected.');
            end
            if ~isstruct(spec) || ~isscalar(spec)
                error('stimgen:stream:BadSpec', 'spec must be a scalar struct.');
            end
            fs = required_(spec, 'Fs');
            rl = required_(spec, 'RingLength');
            if ~(isscalar(fs) && isfinite(fs) && fs > 0) || ...
               ~(isscalar(rl) && isfinite(rl) && rl >= 1 && rl == round(rl))
                error('stimgen:stream:BadSpec', 'Fs must be positive and RingLength a positive integer.');
            end
            ms = optional_(spec, 'MaxSamples', Inf);
            hb = optional_(spec, 'HeartbeatTimeout', Inf);
            gr = optional_(spec, 'GateRamp', 0);
            if isempty(ms), ms = Inf; end
            if isempty(hb), hb = Inf; end
            if ~(isscalar(ms) && ms > 0) || ~(isscalar(hb) && hb > 0) || ...
               ~(isscalar(gr) && isfinite(gr) && gr >= 0)
                error('stimgen:stream:BadSpec', ...
                    'MaxSamples and HeartbeatTimeout must be positive (or Inf) and GateRamp non-negative.');
            end
            shape = string(optional_(spec, 'GateShape', "cos2"));
            if ~ismember(shape, ["cos2" "linear"])
                error('stimgen:stream:BadSpec', 'GateShape must be "cos2" or "linear".');
            end

            obj.Fs = fs;
            obj.RingLength = rl;
            obj.MaxSamples_ = ms;
            obj.HeartbeatTimeout_ = hb;
            obj.GateRamp_ = gr;
            obj.GateShape_ = shape;

            obj.Ring_ = zeros(rl, 1);
            obj.WriteIndex_ = 0;
            obj.PlayIndex_ = 0;
            obj.PlayedSamples_ = 0;
            obj.UnderrunSamples_ = 0;
            obj.Latched_ = false;
            obj.Watchdog_ = "None";
            obj.GateState_ = "Closed";
            obj.RampPos_ = 0;
            obj.RampLen_ = 0;
            obj.RampStartPlayed_ = NaN;
            obj.HbAge_ = 0;
            obj.Carry_ = 0;
            obj.PlayedBuf_ = zeros(0, 1);
            obj.PlayedN_ = 0;
            obj.PlayedCapReached = false;
            obj.DropHeartbeat_ = false;
            obj.State_ = "Open";

            info = stimgen.stream.StreamingOutput.empty_info();
            info.ContractVersion = stimgen.stream.StreamingOutput.ContractVersion;
            info.SessionToken = "";
            info.Backend = "SimulatedOutput";
            info.Fs = fs;
            info.RingLength = rl;
            info.MaxSamples = ms;
            info.HeartbeatTimeout = hb;
            info.GateRamp = gr;
        end

        function close(obj)
            % close(obj)  Close the gate, halt, release. Never throws.
            obj.GateState_ = "Closed";
            obj.RampPos_ = 0;
            obj.State_ = "Closed";
        end

        function arm(obj)
            % arm(obj)  Flush the ring, clear the latch, reset the indices.
            obj.require_live_();
            obj.sync_();
            obj.WriteIndex_ = 0;
            obj.PlayIndex_ = 0;
            obj.Ring_(:) = 0;
            obj.Latched_ = false;
            obj.Watchdog_ = "None";
            if obj.GateState_ == "Closing"      % nothing is left to ramp
                obj.GateState_ = "Closed";
                obj.RampPos_ = 0;
            end
            obj.State_ = "Armed";
        end

        function start(obj)
            % start(obj)  Begin consuming from PlayIndex; the gate stays as set.
            obj.require_live_();
            if obj.Watchdog_ ~= "None"
                error('stimgen:stream:WatchdogTripped', ...
                    'The %s watchdog stopped the output; arm before starting again.', obj.Watchdog_);
            end
            if obj.PlayedSamples_ >= obj.MaxSamples_
                % MaxSamples counts everything played since open.
                error('stimgen:stream:WatchdogTripped', ...
                    'MaxSamples is already reached; open the output again.');
            end
            if obj.State_ == "Running", return; end
            obj.State_ = "Running";
            obj.HbAge_ = 0;
            obj.Carry_ = 0;
            obj.ClockRef_ = obj.Clock();
        end

        function halt(obj)
            % halt(obj)  Gate closed first, then stop consuming; stays open.
            obj.require_live_();
            obj.sync_();
            obj.close_gate_now_();
            if obj.State_ == "Running"
                obj.State_ = "Open";
            end
        end

        function n = write(obj, y)
            % n = write(obj, y)  Append at WriteIndex; returns samples accepted.
            obj.require_live_();
            if ~isnumeric(y) && ~islogical(y)
                error('stimgen:stream:BadArgument', 'write needs a numeric vector.');
            end
            obj.sync_();
            y = double(y(:));
            room = obj.RingLength - (obj.WriteIndex_ - obj.PlayIndex_);
            n = max(0, min(numel(y), room));
            if n == 0, return; end
            slots = mod(obj.WriteIndex_ + (0:n-1)', obj.RingLength) + 1;
            obj.Ring_(slots) = y(1:n);
            obj.WriteIndex_ = obj.WriteIndex_ + n;
        end

        function gate(obj, open, rampSeconds)
            % gate(obj, open, rampSeconds)  See stimgen.stream.StreamingOutput.
            obj.require_live_();
            if nargin < 3 || isempty(rampSeconds)
                rampSeconds = obj.GateRamp_;
            end
            if ~(isscalar(rampSeconds) && isfinite(rampSeconds) && rampSeconds >= 0)
                error('stimgen:stream:BadArgument', 'rampSeconds must be a non-negative number.');
            end
            obj.sync_();
            r = round(rampSeconds * obj.Fs);
            if logical(open)
                if any(obj.GateState_ == ["Open" "Opening"]), return; end
                g0 = obj.current_gain_();
                obj.RampStartPlayed_ = obj.PlayedSamples_;
                if r == 0
                    obj.GateState_ = "Open";
                    obj.RampPos_ = 0;
                else
                    obj.begin_ramp_("Opening", r, g0);
                end
            else
                if obj.GateState_ == "Closed", return; end
                if obj.GateState_ == "Closing" && r > 0, return; end
                g0 = obj.current_gain_();
                obj.RampStartPlayed_ = obj.PlayedSamples_;
                if r == 0 || obj.State_ ~= "Running"
                    % No ramp asked for, or nothing is being output to ramp.
                    obj.GateState_ = "Closed";
                    obj.RampPos_ = 0;
                else
                    obj.begin_ramp_("Closing", r, g0);
                end
            end
        end

        function confirmed = stop(obj)
            % confirmed = stop(obj)  Emergency stop; never throws.
            confirmed = false;
            try
                if obj.Lost_
                    return          % the gate command cannot reach a lost device
                end
                obj.sync_();
                obj.close_gate_now_();
                if obj.State_ == "Running"
                    obj.State_ = "Open";
                end
                confirmed = obj.GateState_ == "Closed";
            catch
                confirmed = false;
            end
        end

        function s = status(obj)
            % s = status(obj)  One snapshot with every contract field.
            s = stimgen.stream.StreamingOutput.empty_status();
            if ~obj.Lost_
                obj.sync_();
            end
            s.Connected = ~obj.Lost_ && obj.State_ ~= "Closed";
            if obj.Lost_
                s.State = "Faulted";
            else
                s.State = obj.State_;
            end
            s.GateState = obj.GateState_;
            s.WriteIndex = obj.WriteIndex_;
            s.PlayIndex = obj.PlayIndex_;
            s.PlayedSamples = obj.PlayedSamples_;
            s.UnderrunSamples = obj.UnderrunSamples_;
            s.UnderrunLatched = obj.Latched_;
            s.Watchdog = obj.Watchdog_;
            s.CountSource = "hardware";
            s.CountUncertainty = 0;
            s.GateRampStartPlayed = obj.RampStartPlayed_;
            s.Clipped = 0;
            s.Mono = obj.Clock();
            s.Wall = posixtime(datetime('now', 'TimeZone', 'UTC'));
        end

        function heartbeat(obj)
            % heartbeat(obj)  Reset the heartbeat watchdog's age.
            obj.require_live_();
            obj.sync_();
            if ~obj.DropHeartbeat_
                obj.HbAge_ = 0;
            end
        end

        function v = fullScale(obj)
            % v = fullScale(obj)  The FullScale given at construction, or NaN.
            v = obj.FullScale_;
        end

        % -------------------------------------------------------------- %
        % Time control
        function advance(obj, seconds)
            % advance(obj, seconds)  Let that much output time pass.
            % Consumes round(seconds*Fs) samples while Running; does nothing
            % otherwise.
            if ~(isscalar(seconds) && isfinite(seconds) && seconds >= 0)
                error('stimgen:stream:BadArgument', 'seconds must be a non-negative number.');
            end
            obj.advance_samples(round(seconds * obj.Fs));
        end

        function advance_samples(obj, n)
            % advance_samples(obj, n)  Let n output samples pass.
            if ~(isscalar(n) && isfinite(n) && n >= 0 && n == round(n))
                error('stimgen:stream:BadArgument', 'n must be a non-negative integer.');
            end
            if obj.Lost_, return; end
            obj.sync_();
            obj.consume_(n);
        end

        % -------------------------------------------------------------- %
        % Fault injection
        function inject_disconnect(obj)
            % The device is gone; see the class help.
            obj.sync_();
            obj.Lost_ = true;
        end

        function inject_reconnect(obj)
            % The device is back; the output must be opened again.
            obj.Lost_ = false;
            obj.State_ = "Closed";
            obj.GateState_ = "Closed";
            obj.RampPos_ = 0;
        end

        function inject_stall(obj, seconds)
            % The writer did not run for that many seconds: output time
            % passes with no write and no heartbeat.
            obj.advance(seconds);
        end

        function inject_underrun(obj)
            % Latch the underrun now, as if the ring had run dry.
            obj.Latched_ = true;
        end

        function drop_heartbeat(obj, tf)
            % drop_heartbeat(obj, tf)  Make heartbeat() a no-op (default true).
            if nargin < 2, tf = true; end
            obj.DropHeartbeat_ = logical(tf);
        end
    end

    % ------------------------------------------------------------------ %
    methods (Access = private)
        function require_live_(obj)
            % The calls that reach the device fail when it is lost or closed.
            if obj.Lost_
                error('stimgen:stream:HardwareLost', 'The simulated device is disconnected.');
            end
            if obj.State_ == "Closed"
                error('stimgen:stream:NotOpen', 'The output is not open.');
            end
        end

        function sync_(obj)
            % Real-time mode: consume what the clock says has passed.
            if ~obj.RealTime || obj.State_ ~= "Running", return; end
            now_ = obj.Clock();
            obj.Carry_ = obj.Carry_ + max(0, now_ - obj.ClockRef_) * obj.Fs;
            obj.ClockRef_ = now_;
            n = floor(obj.Carry_);
            obj.Carry_ = obj.Carry_ - n;
            obj.consume_(n);
        end

        function g = current_gain_(obj)
            % The gate's gain right now.
            switch obj.GateState_
                case "Open",    g = 1;
                case "Closed",  g = 0;
                case "Opening"
                    g = obj.RampStartGain_ + (1 - obj.RampStartGain_) * obj.shape_(obj.RampPos_ / obj.RampLen_);
                otherwise       % Closing
                    g = obj.RampStartGain_ * (1 - obj.shape_(obj.RampPos_ / obj.RampLen_));
            end
        end

        function s = shape_(obj, x)
            % Rise from 0 to 1 over x in [0, 1].
            if obj.GateShape_ == "linear"
                s = x;
            else
                s = sin(pi/2 * x).^2;
            end
        end

        function begin_ramp_(obj, state, len, g0)
            obj.GateState_ = state;
            obj.RampLen_ = len;
            obj.RampPos_ = 0;
            obj.RampStartGain_ = g0;
        end

        function close_gate_now_(obj)
            % Close with no ramp.
            obj.GateState_ = "Closed";
            obj.RampPos_ = 0;
        end

        function consume_(obj, n)
            % Let n output samples pass. Works in pieces that end where
            % something changes: a ramp ends, a watchdog fires, the gate
            % state changes.
            fs = obj.Fs;
            hbN = Inf;
            if isfinite(obj.HeartbeatTimeout_)
                hbN = max(1, ceil(obj.HeartbeatTimeout_ * fs));
            end
            while n > 0 && obj.State_ == "Running"
                k = n;
                if isfinite(hbN)
                    k = min(k, max(1, hbN - obj.HbAge_));
                end
                passing = obj.GateState_ ~= "Closed";
                if passing && isfinite(obj.MaxSamples_)
                    k = min(k, max(1, obj.MaxSamples_ - obj.PlayedSamples_));
                end
                ramping = any(obj.GateState_ == ["Opening" "Closing"]);
                gains = 1;
                if ramping
                    k = min(k, obj.RampLen_ - obj.RampPos_);
                    x = (obj.RampPos_ + (0:k-1)') / obj.RampLen_;
                    if obj.GateState_ == "Opening"
                        gains = obj.RampStartGain_ + (1 - obj.RampStartGain_) * obj.shape_(x);
                    else
                        gains = obj.RampStartGain_ * (1 - obj.shape_(x));
                    end
                end
                n = n - k;
                obj.HbAge_ = obj.HbAge_ + k;
                if passing
                    obj.emit_(k, gains);
                end
                if ramping
                    obj.RampPos_ = obj.RampPos_ + k;
                    if obj.RampPos_ >= obj.RampLen_
                        if obj.GateState_ == "Opening"
                            obj.GateState_ = "Open";
                        else
                            obj.GateState_ = "Closed";
                        end
                        obj.RampPos_ = 0;
                    end
                end
                % Watchdogs: close the gate at once and halt. No ramp.
                if obj.PlayedSamples_ >= obj.MaxSamples_
                    obj.trip_("MaxSamples");
                elseif obj.HbAge_ >= hbN
                    obj.trip_("Heartbeat");
                end
            end
        end

        function emit_(obj, k, gains)
            % The output stage takes k samples through a passing gate.
            if obj.Latched_
                obj.UnderrunSamples_ = obj.UnderrunSamples_ + k;
                return
            end
            m = min(k, obj.WriteIndex_ - obj.PlayIndex_);
            if m > 0
                slots = mod(obj.PlayIndex_ + (0:m-1)', obj.RingLength) + 1;
                y = obj.Ring_(slots);
                if numel(gains) > 1
                    y = y .* gains(1:m);
                elseif gains ~= 1
                    y = y * gains;
                end
                obj.keep_played_(y);
                obj.PlayIndex_ = obj.PlayIndex_ + m;
                obj.PlayedSamples_ = obj.PlayedSamples_ + m;
            end
            if m < k
                % Ring ran dry: silence for the rest, latched until arm.
                obj.Latched_ = true;
                obj.UnderrunSamples_ = obj.UnderrunSamples_ + (k - m);
            end
        end

        function keep_played_(obj, y)
            % Append to Played, growing the buffer, up to PlayedCap.
            room = obj.PlayedCap - obj.PlayedN_;
            if numel(y) > room
                y = y(1:max(0, floor(room)));
                obj.PlayedCapReached = true;
            end
            n = numel(y);
            if n == 0, return; end
            need = obj.PlayedN_ + n;
            if need > numel(obj.PlayedBuf_)
                newLen = min(obj.PlayedCap, max(need, max(65536, 2 * numel(obj.PlayedBuf_))));
                obj.PlayedBuf_(newLen, 1) = 0;      % grows, zero filled
            end
            obj.PlayedBuf_(obj.PlayedN_ + 1:need) = y;
            obj.PlayedN_ = need;
        end

        function trip_(obj, reason)
            % A watchdog fired: gate closed, halted, reported.
            obj.close_gate_now_();
            obj.State_ = "Open";
            obj.Watchdog_ = reason;
        end
    end
end

% -------------------------------------------------------------------------- %
function v = required_(s, name)
% A field the spec must have.
if ~isfield(s, name)
    error('stimgen:stream:BadSpec', 'spec.%s is required.', name);
end
v = s.(name);
end

function v = optional_(s, name, default)
% A field the spec may have.
if isfield(s, name)
    v = s.(name);
else
    v = default;
end
end
