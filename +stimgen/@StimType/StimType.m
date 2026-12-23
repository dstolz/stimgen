classdef (Hidden) StimType < handle & matlab.mixin.Heterogeneous & matlab.mixin.Copyable & matlab.mixin.SetGet

    % obj = stimgen.StimType(Name,Value,...)
    % Abstract base class for stimulus generation objects.
    %
    % Package guide: documentation/stimgen_overview.md
    % Class guide: documentation/stimgen_StimType.md
    %
    % Subclasses implement update_signal() and define calibration and
    % normalization behavior. This base class provides shared properties for
    % level, duration, gating/windowing, sampling rate, plotting, and audio
    % playback.
    %
    % Properties (selected):
    %   SoundLevel, Duration, Fs, ApplyCalibration, ApplyWindow
    %
    % Methods:
    %   update_signal  - (Abstract) Update Signal based on current properties.
    %   plot, play     - Convenience visualization/playback helpers.

    properties
        Calibration     (1,1) stimgen.StimCalibration
        UserProperties  (1,:) string = string.empty
        DisplayName   (1,1) string = "undefined";
    end

    properties (SetObservable,AbortSet)
        SoundLevel     (1,:) double {mustBeFinite} = 60; % dB SPL if calibrated
        Duration       (1,:) double {mustBePositive,mustBeFinite} = 0.1;  % seconds

        WindowDuration (1,:) double {mustBeNonnegative,mustBeFinite} = 0.002; % seconds
        WindowFcn      (1,1) string = "cos2";

        ApplyCalibration (1,1) logical = true;
        ApplyWindow      (1,1) logical = true;

        % Which of the calibration's two FIRs a filter-calibrated stimulus
        % plays through: "equalizer" (Engine.design_filter, flat) or
        % "shaped" (Engine.fit_shaped_filter, a low-pass, high-pass or
        % band-pass response). The level rule is the same for both --
        % filter, renormalize, scale to the table voltage -- so SoundLevel
        % is the level of the whole stimulus either way. It also selects the
        % filter for this stimulus's noise Background. "shaped" with no
        % shaped filter in the calibration is an error at generation, never
        % a silent fall back. See stimgen.util.output_filter_view.
        OutputFilter (1,1) string {mustBeMember(OutputFilter, ["equalizer", "shaped"])} = "equalizer"

        Fs             (1,1) double {mustBePositive,mustBeFinite} = 97656.25; % Hz

        VariantSelectionMode (1,1) string {mustBeMember(VariantSelectionMode,["Serial","ShuffleUniform","ShuffleLeastUsed","CustomSelector"])} = "Serial"
        VariantCombinationMode (1,1) string {mustBeMember(VariantCombinationMode,["Cartesian","PairwiseStrict","PairwiseScalarExpand"])} = "Cartesian"
        VariantSelectorClass (1,1) string = ""
        VariantSelectorConfig (1,1) struct = struct()
        VariantReselectOnUpdate (1,1) logical = true

        % --- Ongoing background (documentation/stimgen_Background.md) ---
        % The sound this stimulus is EMBEDDED in by a presenter that plays
        % one continuously (a tone in noise, a gap in noise, FM of a steady
        % tone). Signal itself is unchanged by any of these: it stays the
        % stimulus alone. get_background / get_embedding / embedded_signal
        % are how a presenter, a preview or a test reads the rest.
        Background             (1,1) string {mustBeMember(Background,["None","Noise","Tone"])} = "None"
        BackgroundLevel        (1,:) double {mustBeFinite} = 50;              % dB SPL if calibrated
        BackgroundHighPass     (1,:) double {mustBePositive,mustBeFinite} = 500;   % Hz (Noise)
        BackgroundLowPass      (1,:) double {mustBePositive,mustBeFinite} = 20000; % Hz (Noise)
        BackgroundFrequency    (1,:) double {mustBePositive,mustBeFinite} = 1000;  % Hz (Tone)
        % Length of the loopable noise segment a presenter tiles, in seconds.
        BackgroundLoopDuration (1,1) double {mustBeGreaterThanOrEqual(BackgroundLoopDuration,1),mustBeLessThanOrEqual(BackgroundLoopDuration,60)} = 10;
        % Seed of that segment. Two stimuli with the same background
        % settings and seed share one waveform (see get_background's Key).
        BackgroundSeed         (1,1) double {mustBeNonnegative,mustBeInteger,mustBeFinite} = 1;
    end


    properties (SetAccess = protected, SetObservable)
        Signal       (1,:) = [];
    end

    properties (Dependent)
        N
        Time
        Window
        StrProps
    end


    properties (Hidden,Access = protected)
        temporarilyDisableSignalMods (1,1) logical = false;
        updatesHeld_ (1,1) logical = false;   % set by hold_updates: assignments do not regenerate
        % Suppresses only the time-domain filter branch of apply_calibration,
        % leaving the LUT level scaling intact. Set by subclasses that must
        % keep a waveform circularly continuous (see stimgen.ContinuousNoise,
        % which applies the calibration magnitude response spectrally instead).
        suppressCalFilter_ (1,1) logical = false;
        els
        GUIHandles
        calibrationWarningIssued (1,1) logical = false;
        plotLineHandle matlab.graphics.chart.primitive.Line = matlab.graphics.chart.primitive.Line.empty
        plotAxHandle   matlab.graphics.axis.Axes = matlab.graphics.axis.Axes.empty
        activePlayer_  % audioplayer currently running under play(), if any

        variantCombinationTable_ (1,:) struct = struct.empty(1,0)
        variantCombinationPropNames_ (1,:) string = string.empty(1,0)
        variantUseCount_ (1,:) double = zeros(1,0)
        variantCurrentIdx_ (1,1) double = 1
        variantActiveIdx_ (1,1) double = 1
        variantCycleActive_ (1,1) logical = false
        variantSignature_ (1,1) string = ""
        variantSelectorObj_
    end


    % Base-class properties every serialized stimulus carries, in the order
    % they are restored. toStruct writes them and fromStruct -- the one
    % restore path, behind load_bank and duplicate_stim too -- reads them.
    % ApplyCalibration is not listed: it is written with them but restored
    % last, after the calibration (see fromStruct).
    properties (Constant, Hidden)
        CoreProperties (1,:) string = ["Fs","ApplyWindow","SoundLevel","Duration", ...
            "WindowDuration","WindowFcn","OutputFilter", ...
            "VariantSelectionMode","VariantCombinationMode", ...
            "VariantSelectorClass","VariantSelectorConfig","VariantReselectOnUpdate"]

        % The background properties, appended to every instance's
        % UserProperties by the constructor (unless supports_background_
        % says no). UserProperties is the one list the variant system,
        % toStruct/fromStruct, the expression context and the parameter
        % summary all walk, so listing them there -- rather than keeping a
        % second list each of those would have to learn -- is what makes a
        % BackgroundLevel vector a variant axis and a saved bank carry its
        % background. A struct written before they existed names none of
        % them, and fromStruct then leaves the defaults: no background.
        BackgroundProperties (1,:) string = ["Background","BackgroundLevel", ...
            "BackgroundHighPass","BackgroundLowPass","BackgroundFrequency", ...
            "BackgroundLoopDuration","BackgroundSeed"]

        % The output range a waveform has to fit, in volts either side of
        % zero. apply_calibration (here, in SoundFile and in Patch) judges
        % the generated waveform's peak against it, and StimPlayer refuses
        % to load a hardware buffer, for a Run or a preview, that exceeds it.
        OutputRangeVolts (1,1) double = 10
    end

    properties (Abstract, Constant)
        CalibrationType (1,1) string % "noise","tone","click"
        Normalization   (1,1) string {mustBeMember(Normalization,["absmax","max","min","rms"])}
    end

    methods (Abstract)
        update_signal(obj); % implemented in subclasses
    end

    % --- Constructor and property accessors (inline) ---
    methods

        function obj = StimType(varargin)
            % obj = stimgen.StimType(Name, Value, ...)
            % Assign public properties by name, then attach listeners.
            %
            % set() comes from matlab.mixin.SetGet and validates both the
            % name and its access. The isfield() guard this replaces was
            % always false for an object, so every constructor argument was
            % silently discarded and every stimulus came out with defaults.
            %
            % Values are assigned before create_listeners, so construction
            % does not regenerate the signal once per argument. Subclasses
            % prepend their own defaults to varargin, which is what makes a
            % caller's value win over a subclass default.
            if mod(numel(varargin), 2) ~= 0
                error('stimgen:StimType:badConstructorArgs', ...
                    ['Constructor arguments must be Name,Value pairs, ' ...
                     'e.g. stimgen.Tone(''Fs'', 48000, ''Frequency'', 4000).']);
            end

            % Names are screened before set() runs: set() is called from
            % inside the class, so on its own it would happily write
            % protected state such as Signal. Matching is exact - set()
            % would otherwise accept abbreviated and miscased names.
            for i = 1:2:numel(varargin)
                name = varargin{i};
                if ~(ischar(name) && isrow(name)) && ~(isstring(name) && isscalar(name))
                    % No argument index here: subclasses prepend their own
                    % defaults, so the position would not be the caller's.
                    error('stimgen:StimType:badConstructorArgs', ...
                        ['Constructor arguments must be Name,Value pairs, ' ...
                         'but a %s was given where a property name was expected.'], ...
                        class(name));
                end
                p = findprop(obj, char(name));
                if isempty(p) || ~isequal(p.SetAccess, 'public')
                    error('stimgen:StimType:unknownProperty', ...
                        ['"%s" is not a settable property of %s. ' ...
                         'Property names are matched exactly.'], name, class(obj));
                end
            end

            if ~isempty(varargin)
                set(obj, varargin{:});
            end

            % After set(), so it lands behind whatever list the subclass
            % (or the caller) declared: fromStruct restores UserProperties
            % in order, and SoundFile depends on its own coming first.
            if obj.supports_background_()
                extra = stimgen.StimType.BackgroundProperties;
                obj.UserProperties = [obj.UserProperties, ...
                    extra(~ismember(extra, obj.UserProperties))];
            end

            obj.create_listeners;
        end

        function set.Calibration(obj, value)
            % A waveform is valid only for the calibration it was scaled
            % by, so assigning a calibration drops the one on hand. Nothing
            % is regenerated here: Calibration is deliberately not one of
            % the observable properties, because regenerating selects the
            % next variant, and a host assigns a calibration to a whole
            % bank at once. Every reader that regenerates when Signal is
            % empty (StimPlayer's Play, capture and plot, play, plot) then
            % does so against the new calibration. Without this the
            % waveform generated before the assignment -- uncalibrated, or
            % scaled by the previous calibration -- went on being played
            % and measured as if it were this one's.
            obj.Calibration = value;
            obj.Signal = [];
        end

        function s = get.StrProps(obj)
            pr = obj.UserProperties;
            s = string();
            for i = 1:length(pr)
                s = s+pr(i)+": "+string(obj.(pr(i))) + "; ";
            end
        end

        function t = get.Time(obj)
            % Sample times at exactly 1/Fs spacing, starting at 0. Duration
            % is read through active_duration_, which never advances the
            % variant selection (see that method).
            durationValue = obj.active_duration_();
            fsValue = double(obj.Fs);   % non-vectorizable: always scalar
            nSamples = max(1, round(fsValue * durationValue));
            t = (0:nSamples-1) ./ fsValue;
        end

        function n = get.N(obj)
            durationValue = obj.active_duration_();
            fsValue = double(obj.Fs);   % non-vectorizable: always scalar
            n = round(fsValue * durationValue);
        end

        function g = get.Window(obj)
            % Subclasses may express WindowDuration in other units, so the
            % gate length comes from effective_window_duration_ (seconds).
            windowDurationValue = double(obj.effective_window_duration_());
            fsValue = double(obj.get_selected_property_value_("Fs"));
            n = round(windowDurationValue .* fsValue);
            n = n + rem(n,2);

            windowFcnValue = string(obj.get_selected_property_value_("WindowFcn"));
            switch windowFcnValue
                case ""
                    g = ones(1,n);
                case "cos2"
                    g = hann(n);
                otherwise
                    % Any single-argument window function is accepted by
                    % name -- stimgen.StimType.window_options is what the
                    % GUI offers, not the limit of what WindowFcn holds.
                    % The name is only resolved here, when a gate is
                    % actually wanted, so a bank naming a window this
                    % machine does not have still loads and can be
                    % repointed rather than failing on assignment.
                    fcnName = char(windowFcnValue);
                    if isempty(which(fcnName))
                        error('stimgen:StimType:UnknownWindowFcn', ...
                            ['Window function "%s" was not found on the ' ...
                             'MATLAB path.'], fcnName);
                    end
                    try
                        g = feval(fcnName, n);
                    catch ME
                        error('stimgen:StimType:UnknownWindowFcn', ...
                            ['Window function "%s" failed to produce a ' ...
                             'window of %d samples: %s'], fcnName, n, ME.message);
                    end
                    if numel(g) ~= n
                        error('stimgen:StimType:UnknownWindowFcn', ...
                            ['Window function "%s" returned %d samples ' ...
                             'where %d were requested.'], fcnName, numel(g), n);
                    end
            end
            g = g(:)'; % conform to row vector
        end

    end % methods (constructor + property accessors)

    % --- Public external method declarations ---
    methods
        S = toStruct(obj)                                                         % Serialize to struct
        h = plot(obj, ax)                                                         % Plot Signal vs Time
        h = plot_spectrogram(obj, ax, nfft, overlap, window)                      % Plot power spectrogram
        play(obj)                                                                  % Audition current Signal
        stop_playback(obj)                                                         % Interrupt in-progress play()
        v = selected_value(obj, propName)                                         % Scalar value for a vectorized property
        value = evalPropertyExpression(obj, propName, expressionText)             % Evaluate a property expression
        info = get_variant_info(obj)                                              % Variant-combination state
        s = active_variant_values(obj)                                           % Active combination's values, without reselecting
        rec = generation_record(obj)                                              % What the waveform in Signal was generated from
        info = set_variant_index(obj, idx)                                        % Select variant by index
        info = step_variant(obj, step)                                            % Step variant index
        reset_variant_selection(obj)                                              % Forget selection history (cursor, counts, selector)
        text = current_parameter_summary(obj)                                     % Non-default parameter summary
        names = active_user_properties(obj)                                       % UserProperties less unused Background settings
        tf = alternates_polarity(obj)                                             % Presenter should invert every other presentation
        B = get_background(obj)                                                   % The ongoing background this stimulus is embedded in ([] = none)
        E = get_embedding(obj)                                                    % How a presenter embeds this stimulus: add / gain / phase
        [y, t] = embedded_signal(obj, pre, post)                                  % Reference render of one presentation in its background
        [y, t] = audition_signal(obj)                                             % What Play auditions: Signal, or Signal in its background
        h = create_gui(obj, src, event)                                           % Auto-build parameter GUI
        m = get_prop_meta(obj)                                                    % Public accessor for propMeta()
        set_gui_handles(obj, handleStruct)                                        % Register widgets built by a host GUI
        notify_gui_changed(obj, propName, value)                                  % Public entry point to the on_gui_changed hook
        refresh_gui_widget(obj, propName)                                         % Re-apply propMeta to a live widget and its label
        gen = open_block_generator(obj, varargin)                                 % Successive-block generator for streaming (default: NotStreamable)
    end % methods (public external)

    % --- Public but hidden: shared with the StimPlayer bank editor ---
    % StimPlayer builds its parameter panel from the same code as create_gui
    % but is not a StimType subclass, so these cannot be protected.
    methods (Hidden)
        [x, lbl] = build_prop_widget(obj, parent, propName, pm, labelFormat, actionFcn) % Label + widget for one propMeta entry
        was = hold_updates(obj, tf)                                               % Suspend/resume regeneration on property change
    end % methods (Hidden)

    % --- Protected external method declarations ---
    methods (Access = protected)
        apply_normalization(obj)                                                   % Normalize Signal
        apply_gate(obj)                                                            % Apply onset/offset window to Signal
        d = effective_window_duration_(obj)                                        % Gate length in seconds (subclass unit conversion seam)
        apply_calibration(obj)                                                     % Apply LUT or filter+gain calibration
        create_listeners(obj)                                                      % Attach PostSet listeners to observable properties
        onPropertyChanged(obj, src, event)                                         % Listener: recompute Signal and refresh plot
        refresh_plot_if_valid(obj)                                                 % Update live plot line if handle is valid
        update_handle_value(obj, src, event)                                       % Sync GUI widget to property value
        interpret_gui(obj, src, event)                                             % Parse and apply widget value-change
        call_update_signal_with_variant_cycle_(obj)                               % Wrap update_signal with one variant selection
        begin_variant_cycle_(obj)                                                  % Select and lock active variant index
        end_variant_cycle_(obj)                                                    % Release variant cycle lock
        value = get_selected_property_value_(obj, propName)                       % Scalar value using active variant
        refresh_variant_cache_if_needed_(obj)                                     % Rebuild combination table when signature changes
        [propNames, propValues] = get_variant_source_values_(obj)                 % Collect vectorized property values
        signature = build_variant_signature_(obj, propNames, propValues)          % Hash string for cache invalidation
        [comboTable, comboProps] = build_variant_combinations_(obj, propNames, propValues) % Build combination table
        idx = select_variant_index_(obj)                                          % Choose next variant index per selection mode
        selector = get_or_create_variant_selector_(obj)                           % Lazy-init custom selector object
        tf = is_non_vectorizable_property_(obj, propName)                         % True for Fs, ApplyCalibration, ApplyWindow
        info = apply_variant_index_and_update_(obj, idx)                          % Lock index, update signal, return info
        value = evaluate_property_expression_(obj, propName, expressionText)      % Evaluate guarded MATLAB expression
        context = build_expression_context_(obj, targetPropName)                  % Numeric property context for eval
        expressionText = rewrite_qualified_property_refs_(obj, expressionText)    % Replace Class.Prop refs with bare Prop
        tf = is_variant_policy_property_(obj, propName)                           % True for variant-policy property names
        d = active_duration_(obj)                                                  % Duration of the active combination, without reselecting
        value = active_value_(obj, propName)                                       % Any property of the active combination, without reselecting
        tf = uses_output_filter_(obj)                                              % True when OutputFilter changes what this stimulus plays
        tf = supports_background_(obj)                                             % False for a class that cannot be embedded (CapturedSignal)
        L = background_level_(obj)                                                 % Level of the background for the active combination
        tf = is_inactive_background_property_(obj, propName)                      % A Background* property the current Background does not use
        tf = is_inactive_property_(obj, propName)                                  % A user property the stimulus, as set now, does not use
        assert_below_nyquist_(obj, freqHz, what)                                   % Refuse a frequency at or above Fs/2
        spec = background_spec_(obj)                                               % The active combination's background, as plain values
        on_gui_changed(obj, propName, value)                                       % Hook: called after GUI widget change
        m = propMeta(obj)                                                          % Return GUI display metadata struct
    end % methods (protected external)

    % --- Static protected ---
    methods (Static, Access = protected)
        m = merge_prop_meta(a, b)                                                 % Append fields of b into a
    end % methods (Static, Access = protected)

    % --- Static, public but hidden: GUI helpers StimPlayer also calls ---
    methods (Static, Hidden)
        wt = resolve_widget_type(propName, pm, pl)                                % Infer widget type from metadata/property class
        text = localFormatPropertyValue_(value)                                   % Format numeric values for GUI edit fields
    end % methods (Static, Hidden)

    methods (Static)
        obj = fromStruct(S, calibration)                                           % Reconstruct StimType from serialized struct
        c = list                                                                    % Enumerate available stimgen stimulus classes
        s = display_scale(pm, propName)                                            % GUI display scale factor for a propMeta entry
        sections = group_prop_meta(meta)                                           % Bucket propMeta fields into ordered display groups
        opts = window_options                                                     % Catalog of gate shapes offered for WindowFcn
    end % methods (Static)

    methods (Static, Access = protected)
        text = format_summary_value_(value)                                       % Format values for compact parameter summary
    end % methods (Static, Access = protected)

end
