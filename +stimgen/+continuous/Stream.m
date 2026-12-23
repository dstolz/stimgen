classdef Stream < handle

    % obj = stimgen.continuous.Stream(Name,Value,...)
    % Gapless sound-card streaming engine for continuous stimuli.
    %
    % Package guide: documentation/stimgen_overview.md
    % Class guide: documentation/stimgen_continuous.md
    %
    % Feeds an audioDeviceWriter from a MATLAB timer, reading a looping
    % carrier buffer through a wrapping pointer so output never stops or
    % seams. An optional envelope buffer wraps on its OWN pointer, so the
    % envelope period need not divide the carrier block length.
    %
    % The engine deliberately knows nothing about stimuli. It is driven
    % entirely through set_carrier/set_envelope and is usable standalone:
    %
    %   s = stimgen.continuous.Stream;
    %   s.set_carrier(sin(2*pi*1000*(0:47999)/48000), 48000);
    %   s.start; pause(3); s.stop
    %
    % Click-free behavior comes from two mechanisms:
    %   * start/stop apply a cosine-squared ramp of RampDuration.
    %   * set_carrier while running never mutates the live buffer; it
    %     equal-power crossfades to the new one over CrossfadeDuration.
    %
    % See also stimgen.continuous.Playable, stimgen.ContinuousTone

    properties (SetObservable, AbortSet)
        RampDuration      (1,1) double {mustBeNonnegative,mustBeFinite} = 0.020; % s, start/stop fade
        CrossfadeDuration (1,1) double {mustBeNonnegative,mustBeFinite} = 0.020; % s, parameter-change fade
        SamplesPerFrame   (1,1) double {mustBePositive,mustBeInteger}   = 2048;
        Device            (1,1) string = ""; % "" = system default output device
    end

    properties (Constant)
        % Rates a sound card is likely to run natively. Anything else still
        % opens, but goes through the OS resampler (see open_device_).
        NATIVE_RATES = [44100 48000 88200 96000 176400 192000];
    end

    properties (SetAccess = protected)
        SampleRate (1,1) double = 48000;
        IsRunning  (1,1) logical = false;
        Underruns  (1,1) double = 0; % cumulative samples dropped since start
    end

    properties (Access = private)
        device_
        timer_

        carrier_    (1,:) double = [];
        carrierPtr_ (1,1) double = 1;

        % Crossfade state: the previous carrier keeps playing under the new
        % one until xfadeRemain_ reaches zero.
        xfadePrev_    (1,:) double = [];
        xfadePrevPtr_ (1,1) double = 1;
        xfadeLen_     (1,1) double = 0;
        xfadeDone_    (1,1) double = 0;
        xfadeRemain_  (1,1) double = 0;

        env_      (1,:) double = [];
        envPtr_   (1,1) double = 1;
        envMode_  (1,1) string = "Off";
        envDepth_ (1,1) double = 1;
        envArmed_ (1,1) logical = false; % a OneShot pass is in progress

        % Envelope crossfade: the envelope as it was before set_envelope
        % goes on being read under the new one until envXfadeRemain_
        % reaches zero, and the two GAINS are blended.
        envPrev_        = [];    % struct: env, ptr, mode, depth, armed
        envXfadeLen_    (1,1) double = 0;
        envXfadeDone_   (1,1) double = 0;
        envXfadeRemain_ (1,1) double = 0;

        % Master fade. rampPos_ walks between 0 and rampLen_ at rampDir_.
        rampPos_ (1,1) double = 0;
        rampLen_ (1,1) double = 1;
        rampDir_ (1,1) double = 0;

        stopping_ (1,1) logical = false;

        % Re-entrancy guard. audioDeviceWriter blocks while the device queue
        % is full, and blocking lets MATLAB's event queue run -- which can
        % fire the timer callback on top of a frame write that is already in
        % progress, corrupting the read pointers or, worse, releasing the
        % device from underneath an active step().
        inFrame_ (1,1) logical = false;
    end

    methods

        function obj = Stream(varargin)
            for i = 1:2:numel(varargin)
                if isprop(obj, varargin{i})
                    obj.(varargin{i}) = varargin{i+1};
                end
            end
        end

        % -----------------------------------------------------------------
        function delete(obj)
            % Destructor: silence the device and drop the timer.
            obj.halt_();
        end

        % -----------------------------------------------------------------
        function set_carrier(obj, y, fs)
            % set_carrier(y, fs) - Install the looping carrier buffer.
            % When called while running, crossfades from the current buffer
            % rather than swapping it, so a live parameter edit does not click.
            arguments
                obj (1,1) stimgen.continuous.Stream
                y   (1,:) double
                fs  (1,1) double {mustBePositive,mustBeFinite}
            end

            if isempty(y) || ~all(isfinite(y))
                error('stimgen:continuous:Stream:InvalidCarrier', ...
                    'Carrier must be a non-empty vector of finite values.');
            end

            % Peak-normalize: apply_calibration scales to a hardware voltage
            % that routinely exceeds the sound card's +/-1 full scale.
            peak = max(abs(y));
            if peak > 0
                y = y ./ peak;
            end

            rateChanged = fs ~= obj.SampleRate;

            % An open device keeps the rate it was opened at. A carrier
            % generated at another rate and fed to it plays at the wrong
            % pitch and length (1 kHz as 500 Hz, from 48 to 96 kHz) while
            % every property still reports what was asked for. So a rate
            % change on a running stream is a stop and a start: fade out at
            % the rate the device is open at, install the carrier, open at
            % the new rate and fade in.
            restart = rateChanged && obj.IsRunning;
            if restart
                obj.stop();
            end
            obj.SampleRate = fs;

            if ~obj.IsRunning || isempty(obj.carrier_) || rateChanged
                obj.carrier_    = y;
                obj.carrierPtr_ = 1;
                obj.xfadeRemain_ = 0;
                obj.xfadePrev_   = [];
                if restart
                    % A rate the device will not open leaves the stream
                    % stopped, with the reason logged: silence, where there
                    % was about to be the wrong sound. Not rethrown -- the
                    % carrier itself is installed and valid, and this is
                    % reached from the end of a stimulus's update_signal,
                    % whose generation did not fail.
                    try
                        obj.start();
                    catch ME
                        obj.halt_();
                        stimgen.util.vprintf(0, 1, ...
                            ['continuous.Stream: stopped. The carrier is now at %.10g Hz and ' ...
                             'the audio device did not open at that rate: %s'], fs, ME.message);
                    end
                end
                return
            end

            obj.xfadePrev_    = obj.carrier_;
            obj.xfadePrevPtr_ = obj.carrierPtr_;
            obj.xfadeLen_     = max(1, round(obj.CrossfadeDuration * fs));
            obj.xfadeDone_    = 0;
            obj.xfadeRemain_  = obj.xfadeLen_;

            obj.carrier_    = y;
            obj.carrierPtr_ = 1;
        end

        % -----------------------------------------------------------------
        function set_envelope(obj, y, mode, depth)
            % set_envelope(y, mode, depth) - Install the modulating envelope.
            % mode is "Off", "Loop" or "OneShot"; depth is in [0 1].
            %
            % On a running stream the change is crossfaded over
            % CrossfadeDuration, as a carrier change is: the gain the old
            % envelope would have applied and the gain the new one applies
            % are blended. Swapped at once -- a new buffer, mode or depth
            % from one sample to the next -- the gain stepped, which is a
            % click on whatever the carrier is.
            arguments
                obj   (1,1) stimgen.continuous.Stream
                y     (1,:) double
                mode  (1,1) string {mustBeMember(mode,["Off","Loop","OneShot"])} = "Loop"
                depth (1,1) double {mustBeGreaterThanOrEqual(depth,0),mustBeLessThanOrEqual(depth,1)} = 1
            end

            if obj.IsRunning
                obj.envPrev_ = struct('env', obj.env_, 'ptr', obj.envPtr_, ...
                    'mode', obj.envMode_, 'depth', obj.envDepth_, 'armed', obj.envArmed_);
                obj.envXfadeLen_    = max(1, round(obj.CrossfadeDuration * obj.SampleRate));
                obj.envXfadeDone_   = 0;
                obj.envXfadeRemain_ = obj.envXfadeLen_;
            else
                obj.envPrev_        = [];
                obj.envXfadeRemain_ = 0;
            end

            obj.envMode_  = mode;
            obj.envDepth_ = depth;

            if isempty(y) || mode == "Off"
                obj.env_      = [];
                obj.envArmed_ = false;
                return
            end

            obj.env_ = y;
            % Keep a looping envelope phase-continuous across an edit rather
            % than snapping it back to the start.
            obj.envPtr_ = min(obj.envPtr_, numel(y));
            if mode == "OneShot"
                obj.envArmed_ = false;
            end
        end

        % -----------------------------------------------------------------
        function trigger_envelope(obj)
            % trigger_envelope() - Play the envelope once over the carrier.
            % Only meaningful in "OneShot" mode; ignored otherwise.
            if obj.envMode_ ~= "OneShot" || isempty(obj.env_)
                return
            end
            obj.envPtr_   = 1;
            obj.envArmed_ = true;
        end

        % -----------------------------------------------------------------
        function start(obj)
            % start() - Open the device and begin streaming, fading in.
            if obj.IsRunning
                return
            end
            if isempty(obj.carrier_)
                error('stimgen:continuous:Stream:NoCarrier', ...
                    'No carrier signal has been set. Call set_carrier before start.');
            end

            obj.open_device_();

            % From here the stream claims to be running, so anything that
            % fails before the timer exists -- a device error in the priming
            % writes, the timer itself -- has to take that claim back.
            % Without this it stayed IsRunning with no timer: silent, with a
            % panel that said Stop, and a start() that returned at once.
            try
                obj.start_running_();
            catch ME
                obj.halt_();
                rethrow(ME)
            end
        end

        % -----------------------------------------------------------------
        function stop(obj)
            % stop() - Fade out and release the device.
            % Returns once the fade has been written, so the caller does not
            % have to wait on the timer.
            if ~obj.IsRunning
                obj.halt_();
                return
            end

            % Retire the timer BEFORE writing the fade. The writes below
            % block, and a blocked write lets the event queue dispatch the
            % tick callback on top of us.
            obj.kill_timer_();

            obj.stopping_ = true;
            obj.rampDir_  = -1;

            % Write the fade-out synchronously: relying on the timer would
            % race with a caller that deletes the object immediately after.
            % A device error during the fade must still end in halt_(): the
            % timer is already gone, so nothing else would ever clear
            % IsRunning or release the device.
            try
                nFrames = ceil(obj.rampPos_ / obj.SamplesPerFrame) + 1;
                for k = 1:nFrames
                    if ~obj.IsRunning
                        break
                    end
                    obj.write_frame_();
                    if obj.rampPos_ <= 0
                        break
                    end
                end
            catch ME
                stimgen.util.vprintf(0, 1, ...
                    'continuous.Stream: the fade-out could not be written (%s); stopped without it.', ...
                    ME.message);
            end

            obj.halt_();
            stimgen.util.vprintf(1, 'continuous.Stream: stopped (%d underrun samples).', obj.Underruns);
        end

    end % methods (public)

    % =====================================================================
    methods (Access = private)

        function start_running_(obj)
            % start_running_() - The part of start() after the device is open.
            obj.Underruns = 0;
            obj.rampLen_  = max(1, round(obj.RampDuration * obj.SampleRate));
            obj.rampPos_  = 0;
            obj.rampDir_  = 1;
            obj.stopping_ = false;
            obj.IsRunning = true;

            % A period shorter than one frame keeps the device queue fed;
            % audioDeviceWriter blocks on the small surplus, which is what
            % actually paces the loop. BusyMode 'drop' absorbs timer jitter.
            period = max(0.001, round(0.85 * obj.SamplesPerFrame / obj.SampleRate, 3));

            % Prime the queue before the timer takes over. Without this the
            % first tick arrives against an empty device buffer and drops a
            % frame, which is audible as a tick at onset.
            for k = 1:2
                obj.write_frame_();
            end
            obj.Underruns = 0;

            obj.clear_stale_timers_();
            obj.timer_ = timer( ...
                'Tag',           'stimgenContinuousStream', ...
                'UserData',      obj, ...   % the owner; see clear_stale_timers_
                'Period',        period, ...
                'ExecutionMode', 'fixedRate', ...
                'BusyMode',      'drop', ...
                'TimerFcn',      @(~,~) obj.on_tick_(), ...
                'ErrorFcn',      @(~,~) obj.halt_());
            start(obj.timer_);

            stimgen.util.vprintf(1, 'continuous.Stream: started at %.1f Hz (frame %d, period %.3f s).', ...
                obj.SampleRate, obj.SamplesPerFrame, period);
        end

        % -----------------------------------------------------------------
        function open_device_(obj)
            % open_device_() - Create and validate the audioDeviceWriter.
            % Probes with a silent frame so an unsupported sample rate fails
            % here with a clear message rather than mid-stream.
            obj.release_device_();

            args = {'SampleRate', obj.SampleRate, ...
                    'BufferSize', obj.SamplesPerFrame, ...
                    'SupportVariableSizeInput', false};
            if strlength(obj.Device) > 0
                args = [args, {'Device', char(obj.Device)}];
            end

            try
                obj.device_ = audioDeviceWriter(args{:});
                obj.device_(zeros(obj.SamplesPerFrame, 1)); % probe
            catch ME
                obj.release_device_();
                error('stimgen:continuous:Stream:UnsupportedSampleRate', ...
                    ['Could not open the audio device at %.4f Hz.\n' ...
                     'Sound cards typically support 44100, 48000, 88200 or 96000 Hz. ' ...
                     'Set Fs to one of those on the stimulus object (the stimgen default ' ...
                     '97656.25 Hz is a TDT rate and is not a sound-card rate).\n\n' ...
                     'Device reported: %s'], obj.SampleRate, ME.message);
            end

            % Windows shared-mode audio accepts almost any rate and silently
            % resamples to the device's native one. That is not an error, but
            % it does destroy the sample-exact loop seam the continuous
            % stimulus classes work to produce, so say so out loud.
            if ~any(abs(obj.SampleRate - stimgen.continuous.Stream.NATIVE_RATES) < 1e-6)
                stimgen.util.vprintf(0, 1, ...
                    ['continuous.Stream: %.4f Hz is not a native sound-card rate, so the OS ' ...
                     'will resample and the loop seam will not be sample-exact. ' ...
                     'Set Fs to one of %s Hz for a truly gapless loop.'], ...
                    obj.SampleRate, strjoin(string(stimgen.continuous.Stream.NATIVE_RATES), ', '));
            end
        end

        % -----------------------------------------------------------------
        function on_tick_(obj)
            % on_tick_() - Timer callback: keep the device queue fed.
            if ~obj.IsRunning
                return
            end
            try
                obj.write_frame_();
                if obj.stopping_ && obj.rampPos_ <= 0
                    obj.halt_();
                end
            catch ME
                stimgen.util.vprintf(0, 1, 'continuous.Stream: streaming failed, halting.');
                stimgen.util.vprintf(0, 1, ME);
                obj.halt_();
            end
        end

        % -----------------------------------------------------------------
        function write_frame_(obj)
            % write_frame_() - Assemble and push one frame to the device.
            % Non-reentrant: see inFrame_.
            if obj.inFrame_ || isempty(obj.device_)
                return
            end
            obj.inFrame_ = true;
            try
                n = obj.SamplesPerFrame;
                y = obj.next_frame_(n);
                nU = obj.device_(y(:));
                if nU > 0
                    obj.Underruns = obj.Underruns + nU;
                    % Behind the device: push a second frame to catch up.
                    y2 = obj.next_frame_(n);
                    obj.device_(y2(:));
                end
            catch ME
                obj.inFrame_ = false;
                rethrow(ME)
            end
            obj.inFrame_ = false;
        end

        % -----------------------------------------------------------------
        function y = next_frame_(obj, n)
            % next_frame_(n) - Carrier (x crossfade) x envelope x master fade.
            y = obj.read_loop_(obj.carrier_, obj.carrierPtr_, n);
            obj.carrierPtr_ = obj.wrap_(obj.carrierPtr_, n, numel(obj.carrier_));

            if obj.xfadeRemain_ > 0
                prev = obj.read_loop_(obj.xfadePrev_, obj.xfadePrevPtr_, n);
                obj.xfadePrevPtr_ = obj.wrap_(obj.xfadePrevPtr_, n, numel(obj.xfadePrev_));

                u = min(1, (obj.xfadeDone_ + (0:n-1)) ./ obj.xfadeLen_);
                y = y .* sin(pi/2 .* u) + prev .* cos(pi/2 .* u); % equal power

                obj.xfadeDone_   = obj.xfadeDone_ + n;
                obj.xfadeRemain_ = max(0, obj.xfadeRemain_ - n);
                if obj.xfadeRemain_ == 0
                    obj.xfadePrev_ = [];
                end
            end

            e = obj.next_envelope_(n);
            if ~isempty(e)
                y = y .* e;
            end

            y = y .* obj.next_gain_(n);
        end

        % -----------------------------------------------------------------
        function e = next_envelope_(obj, n)
            % next_envelope_(n) - Envelope gain for this frame, or [] if unused.
            % While a set_envelope crossfade is in progress the gain is the
            % old envelope's blended into the new one's, sample by sample.
            fading = obj.envXfadeRemain_ > 0 && ~isempty(obj.envPrev_);
            unused = obj.envMode_ == "Off" || isempty(obj.env_);
            if unused && ~fading
                e = [];
                return
            end

            [e, obj.envPtr_, obj.envArmed_] = stimgen.continuous.Stream.envelope_gain_( ...
                obj.env_, obj.envPtr_, obj.envMode_, obj.envDepth_, obj.envArmed_, n);

            if fading
                p = obj.envPrev_;
                [ep, p.ptr, p.armed] = stimgen.continuous.Stream.envelope_gain_( ...
                    p.env, p.ptr, p.mode, p.depth, p.armed, n);
                obj.envPrev_ = p;

                u = min(1, (obj.envXfadeDone_ + (1:n)) ./ obj.envXfadeLen_);
                e = ep + (e - ep) .* u;      % linear: these are gains, not signals

                obj.envXfadeDone_   = obj.envXfadeDone_ + n;
                obj.envXfadeRemain_ = max(0, obj.envXfadeRemain_ - n);
                if obj.envXfadeRemain_ == 0
                    obj.envPrev_ = [];
                end
            end
        end

        % -----------------------------------------------------------------
        function g = next_gain_(obj, n)
            % next_gain_(n) - Sample-accurate cosine-squared master fade.
            p = min(max(obj.rampPos_ + obj.rampDir_ .* (1:n), 0), obj.rampLen_);
            g = 0.5 - 0.5 .* cos(pi .* p ./ obj.rampLen_);
            obj.rampPos_ = p(end);
            if obj.rampDir_ > 0 && obj.rampPos_ >= obj.rampLen_
                obj.rampDir_ = 0;
            end
        end

        % -----------------------------------------------------------------
        function halt_(obj)
            % halt_() - Unconditionally tear down timer and device.
            % Timer first, always: the device must never be released while a
            % tick could still be dispatched into a frame write.
            obj.kill_timer_();

            obj.IsRunning = false;
            obj.stopping_ = false;
            obj.rampDir_  = 0;
            obj.rampPos_  = 0;
            obj.inFrame_  = false;
            obj.envXfadeRemain_ = 0;     % a crossfade does not outlive the stream
            obj.envPrev_        = [];

            obj.release_device_();
        end

        % -----------------------------------------------------------------
        function kill_timer_(obj)
            if ~isempty(obj.timer_) && isvalid(obj.timer_)
                stop(obj.timer_);
                delete(obj.timer_);
            end
            obj.timer_ = [];
        end

        % -----------------------------------------------------------------
        function release_device_(obj)
            % release() alone leaves the underlying portaudio stream
            % registered, which faults during MATLAB's process-exit teardown.
            % delete() as well.
            if ~isempty(obj.device_)
                try
                    release(obj.device_);
                catch
                    % Device may already be gone; nothing useful to do.
                end
                try
                    delete(obj.device_);
                catch
                end
            end
            obj.device_ = [];
        end

        % -----------------------------------------------------------------
        function clear_stale_timers_(~)
            % Mirror stimgen.StimPlayer.playback_control: a stale timer from a
            % crashed session would otherwise keep firing into a dead object.
            % Stale means its owning Stream (kept in UserData) is gone. A
            % timer whose owner is alive belongs to another stream that is
            % playing, and deleting it would starve that stream's device
            % while it still reported IsRunning.
            t = timerfindall('Tag', 'stimgenContinuousStream');
            for k = 1:numel(t)
                if ~isvalid(t(k))
                    continue
                end
                owner = t(k).UserData;
                if isa(owner, 'stimgen.continuous.Stream') && isscalar(owner) && isvalid(owner)
                    continue
                end
                stop(t(k));
                delete(t(k));
            end
        end

    end % methods (private)

    % =====================================================================
    methods (Static, Access = private)

        function y = read_loop_(buf, ptr, n)
            % read_loop_(buf, ptr, n) - n samples from buf starting at ptr, wrapping.
            y = buf(mod(ptr - 1 + (0:n-1), numel(buf)) + 1);
        end

        function [g, ptr, armed] = envelope_gain_(env, ptr, mode, depth, armed, n)
            % [g, ptr, armed] = envelope_gain_(env, ptr, mode, depth, armed, n)
            % The gain one envelope state applies over the next n samples,
            % and the state after them. Unity for "Off" or an empty buffer.
            % One definition, read for the current envelope and, during a
            % crossfade, for the one being left.
            g = ones(1, n);
            if mode == "Off" || isempty(env)
                return
            end
            if mode == "Loop"
                ptr = min(max(ptr, 1), numel(env));
                g   = env(mod(ptr - 1 + (0:n-1), numel(env)) + 1);
                ptr = mod(ptr - 1 + n, numel(env)) + 1;
            elseif armed    % OneShot: unity until triggered, then a single pass
                k = min(n, numel(env) - ptr + 1);
                if k > 0
                    g(1:k) = env(ptr:ptr + k - 1);
                end
                ptr = ptr + k;
                if ptr > numel(env)
                    armed = false;
                end
            end
            g = 1 - depth + depth .* g;
        end

        function ptr = wrap_(ptr, n, len)
            ptr = mod(ptr - 1 + n, len) + 1;
        end

    end % methods (Static, Access = private)

end
