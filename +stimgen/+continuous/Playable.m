classdef Playable < handle

    % stimgen.continuous.Playable
    % Mixin adding continuous (gapless, self-driven) playback to a StimType.
    %
    % Package guide: documentation/stimgen_overview.md
    % Class guide: documentation/stimgen_continuous.md
    %
    % Mix into a concrete stimulus class alongside its carrier superclass:
    %
    %   classdef ContinuousTone < stimgen.Tone & stimgen.continuous.Playable
    %
    % The difference between a continuous and a discrete stimulus is
    % lifecycle, not synthesis -- the waveform math is unchanged. What this
    % mixin adds is: ownership of a stimgen.continuous.Stream, start/stop,
    % and optional modulation by the envelope of another StimType object.
    %
    % Contract for the host class:
    %   * Signal must be a SEAMLESSLY LOOPABLE block. Duration is
    %     reinterpreted as the loop-block length.
    %   * Do NOT call apply_gate. A ramp inside a looping block would be
    %     audible once per lap. The constructor sets ApplyWindow = false and
    %     propMeta drops the window properties; use RampDuration instead,
    %     which fades the stream itself on start and stop.
    %   * update_signal must end with obj.refresh_stream_(), which pushes the
    %     new block to a running stream via a click-free crossfade.
    %   * The constructor lists ContinuousProperties in UserProperties, so
    %     the settings below survive toStruct/fromStruct, and propMeta goes
    %     through continuous_prop_meta_.
    %   * supports_background_ returns false: a stimulus that is itself the
    %     ongoing sound is not embedded in another one.
    %
    % This is the sound-card path, driven by the stimulus object. The
    % hardware path to continuous sound is separate and does not use this
    % class: stimgen.stream (StreamEngine and its block generators) for an
    % output that is fed ahead of time, and the Background* properties of
    % every StimType for a sound a presenter plays under its stimuli.
    %
    % This class deliberately holds the engine by composition rather than
    % implementing streaming itself, so the engine stays testable standalone
    % and this mixin remains thin glue.
    %
    % See also stimgen.continuous.Stream, stimgen.ContinuousTone, stimgen.ContinuousNoise

    properties (SetObservable, AbortSet)
        % Stream fade applied on start() and stop(), seconds (shown in ms).
        RampDuration (1,1) double {mustBeNonnegative,mustBeFinite} = 0.020;

        % Class name of the StimType whose envelope modulates the carrier,
        % or "None". Setting this builds a fresh instance of that class.
        EnvelopeSourceClass (1,1) string = "None";

        % "Off"     - carrier only
        % "Loop"    - envelope wraps continuously on its own read pointer
        % "OneShot" - carrier unmodulated until trigger_envelope() fires
        EnvelopeMode (1,1) string {mustBeMember(EnvelopeMode,["Off","Loop","OneShot"])} = "Off";

        % How the envelope is recovered from the source object's Signal.
        EnvelopeMethod (1,1) string {mustBeMember(EnvelopeMethod,["Direct","Hilbert","RectifyLowpass"])} = "Direct";

        % Cutoff for the RectifyLowpass method only, Hz.
        EnvelopeLowpass (1,1) double {mustBePositive,mustBeFinite} = 50;

        % Modulation depth, matching the stimgen.AMnoise convention:
        % applied gain is 1 - depth + depth*envelope.
        EnvelopeDepth (1,1) double {mustBeGreaterThanOrEqual(EnvelopeDepth,0),mustBeLessThanOrEqual(EnvelopeDepth,1)} = 1;
    end

    properties (SetAccess = protected)
        % Live StimType instance supplying the envelope, or empty.
        EnvelopeSource = [];
    end

    properties (Constant)
        % The mixin's serialized settings. A host class appends these to the
        % UserProperties it passes to its superclass constructor; a Constant
        % because that list is built before the object exists.
        ContinuousProperties = ["RampDuration", "EnvelopeSourceClass", "EnvelopeMode", ...
                                "EnvelopeMethod", "EnvelopeLowpass", "EnvelopeDepth"];
    end

    properties (Dependent)
        IsRunning % true while the stream is feeding the sound card
    end

    properties (Access = protected)
        stream_ = [];
        envelopeListener_ = [];
        envelopeWarned_ (1,1) string = "";   % last loop-envelope warning given, so it is said once
    end

    % =====================================================================
    methods

        function tf = get.IsRunning(obj)
            tf = ~isempty(obj.stream_) && isvalid(obj.stream_) && obj.stream_.IsRunning;
        end

        % -----------------------------------------------------------------
        function delete(obj)
            % Destructor: never leave the sound card open or a timer orphaned.
            if ~isempty(obj.stream_) && isvalid(obj.stream_)
                delete(obj.stream_);
            end
            if ~isempty(obj.envelopeListener_) && isvalid(obj.envelopeListener_)
                delete(obj.envelopeListener_);
            end
        end

        % -----------------------------------------------------------------
        function start(obj)
            % start() - Begin continuous playback, fading in over RampDuration.
            % Playback continues until stop() is called.
            if isempty(obj.Signal)
                obj.update_signal;
            end

            s = obj.stream();
            s.RampDuration = obj.RampDuration;
            obj.push_carrier_(s);
            obj.push_envelope_(s);
            s.start();

            obj.refresh_gui_widget('StreamControl');   % Start -> Stop
        end

        % -----------------------------------------------------------------
        function stop(obj)
            % stop() - Fade out over RampDuration and release the device.
            if ~isempty(obj.stream_) && isvalid(obj.stream_)
                obj.stream_.stop();
            end
            obj.refresh_gui_widget('StreamControl');   % Stop -> Start
        end

        % -----------------------------------------------------------------
        function toggle(obj)
            % toggle() - Start if stopped, stop if running.
            % The Start/Stop button of the generated parameter panel calls
            % this (propMeta 'button', callback 'toggle').
            if obj.IsRunning
                obj.stop();
            else
                obj.start();
            end
        end

        % -----------------------------------------------------------------
        function trigger_envelope(obj)
            % trigger_envelope() - Play the envelope once over a running carrier.
            % Only meaningful when EnvelopeMode is "OneShot".
            if ~isempty(obj.stream_) && isvalid(obj.stream_)
                obj.stream_.trigger_envelope();
            end
        end

        % -----------------------------------------------------------------
        function s = stream(obj)
            % stream() - The stimgen.continuous.Stream engine, created on demand.
            % Exposed so callers can reach SamplesPerFrame, Device, Underruns.
            if isempty(obj.stream_) || ~isvalid(obj.stream_)
                obj.stream_ = stimgen.continuous.Stream( ...
                    'RampDuration', obj.RampDuration);
            end
            s = obj.stream_;
        end

        % -----------------------------------------------------------------
        function set.EnvelopeSourceClass(obj, value)
            previous = obj.EnvelopeSourceClass;
            obj.EnvelopeSourceClass = value;
            try
                obj.rebuild_envelope_source_();
            catch ME
                % A name that cannot be built is not kept: the property
                % would otherwise name a modulator that does not exist.
                obj.EnvelopeSourceClass = previous;
                rethrow(ME)
            end
        end

        % -----------------------------------------------------------------
        function edit_envelope_source(obj)
            % edit_envelope_source() - Open the modulator's own parameter GUI.
            % create_gui already takes a parent container, so the nested
            % object gets a full editor with no changes to the flat GUI
            % builder. The Edit Source... button of the generated panel calls
            % this (propMeta 'button', callback 'edit_envelope_source').
            if isempty(obj.EnvelopeSource) || ~isvalid(obj.EnvelopeSource)
                return
            end
            f = uifigure('Name', "Envelope Source: " + obj.EnvelopeSourceClass, ...
                'Position', [100 100 380 520]);
            obj.EnvelopeSource.create_gui(f);
        end

    end % methods (public)

    % =====================================================================
    methods (Access = protected)

        function refresh_stream_(obj)
            % refresh_stream_() - Push the current Signal to a running stream.
            % Called at the end of the host class's update_signal. A no-op
            % when not running, so property edits stay cheap while stopped.
            if ~obj.IsRunning
                return
            end
            obj.stream_.RampDuration = obj.RampDuration;
            obj.push_carrier_(obj.stream_);
            obj.push_envelope_(obj.stream_);
            % A change of sample rate restarts the stream, and it stays
            % stopped if the device will not open at the new rate
            % (Stream.set_carrier). The panel's button must then say so.
            if ~obj.IsRunning
                obj.refresh_gui_widget('StreamControl');   % Stop -> Start
            end
        end

        % -----------------------------------------------------------------
        function m = continuous_prop_meta_(obj, base)
            % continuous_prop_meta_(base) - Strip window metadata and add the
            % continuous properties. Host classes call this instead of
            % merging the inherited propMeta directly.
            %
            % ApplyWindow/WindowDuration are removed rather than hidden: a
            % gate inside a looping block is always wrong, and leaving the
            % widgets visible would invite it.
            base = rmfield_if_present_(base, ...
                {'WindowDuration', 'WindowFcn', 'ApplyWindow', 'WindowMethod'});

            % Duration is the loop-block length here. The tooltip follows
            % from the catalog (the Playable section overrides StimType's);
            % the label is retitled to match.
            if isfield(base, 'Duration')
                base.Duration.label = 'Loop Block (ms)';
            end

            % The widget explicitly, for the same reason as the dropdowns:
            % these properties are declared on the mixin, and the widget is
            % not something to leave to inference across two hierarchies.
            m = struct();
            m.RampDuration = struct('label', 'Ramp In/Out (ms)', 'widget', 'numeric', ...
                'format', '%.1f ms', 'limits', [0 5000], 'scale', 1000, ...
                'group', 'Timing', 'order', 20, ...
                'tooltip', stimgen.util.tooltip(obj, 'RampDuration'));

            m.EnvelopeSourceClass = struct('label', 'Envelope Source', 'widget', 'dropdown', ...
                'items', ["None", string(stimgen.StimType.list())], 'group', 'Level', 'order', 30, ...
                'tooltip', stimgen.util.tooltip(obj, 'EnvelopeSourceClass'));
            m.EnvelopeMode = struct('label', 'Envelope Mode', 'widget', 'dropdown', ...
                'items', ["Off" "Loop" "OneShot"], 'group', 'Level', 'order', 31, ...
                'tooltip', stimgen.util.tooltip(obj, 'EnvelopeMode'));
            m.EnvelopeMethod = struct('label', 'Envelope Method', 'widget', 'dropdown', ...
                'items', ["Direct" "Hilbert" "RectifyLowpass"], 'group', 'Level', 'order', 32, ...
                'tooltip', stimgen.util.tooltip(obj, 'EnvelopeMethod'));
            m.EnvelopeLowpass = struct('label', 'Envelope LPF (Hz)', 'widget', 'numeric', ...
                'format', '%.1f Hz', 'limits', [0.1 20000], 'group', 'Level', 'order', 33, ...
                'tooltip', stimgen.util.tooltip(obj, 'EnvelopeLowpass'));
            m.EnvelopeDepth = struct('label', 'Envelope Depth (0-1)', 'widget', 'numeric', ...
                'format', '%.2f', 'limits', [0 1], 'group', 'Level', 'order', 34, ...
                'tooltip', stimgen.util.tooltip(obj, 'EnvelopeDepth'));

            % Actions, not properties: the field name is only a widget Tag
            % and 'callback' names a public no-argument method. Both GUI
            % generators rebuild their panel after an action, which is what
            % turns Start into Stop; refresh_gui_widget does it for a
            % start() or stop() made from code.
            m.EditEnvelopeSource = struct('label', 'Envelope Params', 'widget', 'button', ...
                'text', 'Edit Source...', 'callback', 'edit_envelope_source', ...
                'group', 'Level', 'order', 35, ...
                'tooltip', stimgen.util.tooltip(obj, 'EditEnvelopeSource'));
            if obj.IsRunning
                caption = 'Stop';
            else
                caption = 'Start';
            end
            m.StreamControl = struct('label', 'Playback', 'widget', 'button', ...
                'text', caption, 'callback', 'toggle', ...
                'group', 'Timing', 'order', 90, ...
                'tooltip', stimgen.util.tooltip(obj, 'StreamControl'));

            % Merged inline rather than through
            % stimgen.StimType.merge_prop_meta, which is protected to a
            % hierarchy this mixin is not part of. Same semantics: base wins
            % on a name collision.
            m = merge_(m, base);
        end

        % -----------------------------------------------------------------
        function detach_stream_(obj)
            % detach_stream_() - Drop all live playback state without touching
            % the original's device or timer. Host classes call this from
            % copyElement, since copy() would otherwise hand two objects the
            % same audioDeviceWriter and the same timer, and deleting either
            % would silence both.
            obj.stream_           = [];
            obj.envelopeListener_ = [];
            if ~isempty(obj.EnvelopeSource) && isvalid(obj.EnvelopeSource)
                obj.EnvelopeSource = copy(obj.EnvelopeSource);
            end
        end


    end % methods (protected)

    % =====================================================================
    methods (Access = private)

        function push_carrier_(obj, s)
            % Fs directly: it is never a variant axis, and selected_value
            % called outside a variant cycle would advance the selection.
            s.set_carrier(double(obj.Signal), double(obj.Fs));
        end

        % -----------------------------------------------------------------
        function push_envelope_(obj, s)
            s.set_envelope(obj.build_envelope_(), obj.EnvelopeMode, obj.EnvelopeDepth);
        end

        % -----------------------------------------------------------------
        function e = build_envelope_(obj)
            % build_envelope_() - Extract a [0 1] envelope from the source object.
            e = [];
            if obj.EnvelopeMode == "Off" || isempty(obj.EnvelopeSource) ...
                    || ~isvalid(obj.EnvelopeSource)
                return
            end

            src = obj.EnvelopeSource;
            if double(src.Fs) ~= double(obj.Fs)
                % The carrier's rate changed since the modulator was built
                % (StimPlayer sets Fs on a whole bank). The two buffers are
                % read sample for sample, so the modulator follows.
                src.Fs = obj.Fs;
            end
            if isempty(src.Signal)
                src.update_signal;
            end
            x = double(src.Signal);
            if isempty(x)
                return
            end

            obj.check_loop_envelope_(src, x);

            switch obj.EnvelopeMethod
                case "Direct"
                    % The objects worth using as modulators (AM, AttackModNoise
                    % with EnvelopeOnly, ClickTrain) already ARE envelopes, so
                    % take the waveform as-is. Negative excursions are clamped
                    % rather than rectified, which would double the rate of
                    % anything oscillating about zero.
                    e = max(x, 0);
                case "Hilbert"
                    e = abs(hilbert(x));
                case "RectifyLowpass"
                    e = obj.lowpass_envelope_(abs(x), double(src.Fs));
            end

            % Clamp before normalizing: filtfilt ringing in the
            % RectifyLowpass path can dip slightly below zero, which would
            % invert the carrier rather than silence it.
            e = max(e, 0);

            peak = max(e);
            if peak > 0
                e = e ./ peak;
            else
                e = [];
            end
        end

        % -----------------------------------------------------------------
        function e = lowpass_envelope_(obj, x, fs)
            % lowpass_envelope_(x, fs) - Zero-phase low-pass of a rectified signal.
            fc = min(obj.EnvelopeLowpass, 0.45 * fs);
            d = designfilt('lowpassiir', 'FilterOrder', 4, ...
                'HalfPowerFrequency', fc, 'SampleRate', fs);
            e = filtfilt(d, x); % zero phase: keeps the envelope time-aligned
        end

        % -----------------------------------------------------------------
        function check_loop_envelope_(obj, src, x)
            % check_loop_envelope_(src, x) - Say when a looping envelope
            % will not loop cleanly. Two things make the gain jump or dip
            % once per lap, and neither is visible from the carrier's panel:
            % the modulator's own gate, and a modulator whose block does not
            % hold a whole number of its periods, so the end does not meet
            % the beginning. Said once per condition, not on every refresh.
            if obj.EnvelopeMode ~= "Loop" || numel(x) < 16
                obj.envelopeWarned_ = "";
                return
            end
            said = "";
            if isprop(src, 'ApplyWindow') && src.ApplyWindow
                said = "gate";
                msg  = ['Continuous: the envelope source has Apply Window on, so its onset ' ...
                        'and offset ramps are in the looping envelope and the gain dips ' ...
                        'once per lap. Turn Apply Window off in Edit Source.'];
            else
                step = max(abs(diff(x)));
                seam = abs(x(1) - x(end));
                if seam > 4 * step && seam > 0.02 * max(abs(x))
                    said = sprintf('seam %.3g', seam / max(abs(x)));
                    msg  = sprintf(['Continuous: the looping envelope does not join itself: it ' ...
                        'jumps by %.0f%% of its range at the loop point, once per lap. Give ' ...
                        'the envelope source a Duration that holds a whole number of its ' ...
                        'periods.'], 100 * seam / max(abs(x)));
                end
            end
            if strlength(said) > 0 && said ~= obj.envelopeWarned_
                stimgen.util.vprintf(0, 1, msg);
            end
            obj.envelopeWarned_ = said;
        end

        % -----------------------------------------------------------------
        function rebuild_envelope_source_(obj)
            % rebuild_envelope_source_() - Instantiate the selected modulator class
            % and listen to its Signal so live edits reach a running stream.
            %
            % The new modulator is built BEFORE the old one is let go, so a
            % name that cannot be built leaves the old one, and its listener,
            % exactly as they were (set.EnvelopeSourceClass then restores the
            % name to match).
            name = obj.EnvelopeSourceClass;
            src  = [];
            if name ~= "None" && strlength(name) > 0
                % Only what StimType.list offers: the name is otherwise an
                % arbitrary class to construct (stimgen.StimPlayer is one).
                if ~any(string(stimgen.StimType.list()) == name)
                    error('stimgen:continuous:Playable:BadEnvelopeSource', ...
                        '"%s" is not a stimulus class (see stimgen.StimType.list).', name);
                end
                try
                    src = feval("stimgen." + name);
                    % Match the carrier's sample rate, or the two buffers would drift.
                    src.Fs = obj.Fs;
                    src.ApplyCalibration = false; % envelope is a gain, not a level
                    % No gate on a modulator. Its onset and offset ramps are
                    % part of its waveform, and so of the envelope taken from
                    % it: looped, the gain dipped to zero once per lap. (The
                    % same rule the host classes keep for the carrier.) It
                    % can be turned back on in Edit Source.
                    src.ApplyWindow = false;
                    src.update_signal;
                catch ME
                    error('stimgen:continuous:Playable:BadEnvelopeSource', ...
                        'Could not create envelope source "%s": %s', name, ME.message);
                end
            end

            if ~isempty(obj.envelopeListener_) && isvalid(obj.envelopeListener_)
                delete(obj.envelopeListener_);
            end
            obj.envelopeListener_ = [];
            obj.EnvelopeSource    = src;
            if ~isempty(src)
                obj.envelopeListener_ = addlistener(src, 'Signal', 'PostSet', ...
                    @(~,~) obj.refresh_stream_());
            end

            obj.refresh_stream_();
        end

    end % methods (private)

end

% =========================================================================
function a = merge_(a, b)
% Append all fields of b into a, b winning on collision. Mirrors
% stimgen.StimType.merge_prop_meta, which is not reachable from here.
bf = fieldnames(b);
for i = 1:numel(bf)
    a.(bf{i}) = b.(bf{i});
end
end

% =========================================================================
function s = rmfield_if_present_(s, names)
for i = 1:numel(names)
    if isfield(s, names{i})
        s = rmfield(s, names{i});
    end
end
end
