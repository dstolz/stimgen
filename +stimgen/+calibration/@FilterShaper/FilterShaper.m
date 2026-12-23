classdef FilterShaper < handle

    % obj = stimgen.calibration.FilterShaper
    % obj = stimgen.calibration.FilterShaper(engine)
    % obj = stimgen.calibration.FilterShaper(adapter)
    % obj = stimgen.calibration.FilterShaper(host)
    % obj = stimgen.calibration.FilterShaper(..., Name, Value, ...)
    % Fit the output filter until the rig's measured response follows a
    % low-pass, high-pass or band-pass shape: an optional, iterative,
    % automatic equalizer with a target other than flat.
    %
    % Developer guide: documentation/stimgen_FilterShaper.md
    %
    % The window states the target (corner frequencies, slope), the fit
    % (filter length, band, tolerance, iterations) and the limits that
    % protect the speaker (probe and drive voltage, boost, cut, level), runs
    % stimgen.calibration.Engine.fit_shaped_filter, and draws each iteration
    % as it is measured: the target with its tolerance, the speaker alone,
    % the speaker through the filter, and the filter's own gain.
    %
    % Nothing about the fit is implemented here. The measurement, the limits
    % and the stored record are the engine's; this class is its front end,
    % and runs headless (Show=false) as a thin wrapper for scripts.
    %
    % ANY HARDWARE. The engine reaches the rig only through
    % stimgen.calibration.HwAdapter, so the tool works on whatever adapter
    % the rig has. Give it an Engine, an HwAdapter to build one around, or a
    % stimgen.HardwareHost to take the adapter from.
    %
    % OFFLINE. With no adapter the window still opens: a target can be set up
    % and a fit stored in a loaded calibration inspected. Only Measure and
    % Fit are unavailable.
    %
    % The fitted filter is stored in the engine's CalibrationData.shapedFilter
    % (saved in the .esgc), beside the equalizer design_filter makes, which
    % is left alone. Engine.apply_shaped_filter runs a waveform through it.
    %
    % Properties (read-only):
    %   Engine    - stimgen.calibration.Engine doing the measurement
    %   Target    - stimgen.calibration.TargetShape to fit (set_target)
    %   Results   - struct from the last measure/fit, or the fit the engine
    %               already held ([] when there is none)
    %   IsRunning - true while a measurement is in progress
    %
    % Properties (settable):
    %   FitOptions - struct of Name=Value options for
    %                Engine.fit_shaped_filter. The window's fields edit it;
    %                a name the window has no field for (StepFraction,
    %                Duration, ...) is passed through untouched.
    %   RunGuard   - optional function handle f(fcn, message) that runs fcn
    %                on behalf of a host window, so the host's own busy state
    %                and Stop button cover the fit.
    %                stimgen.calibration.CalibrationGui sets it.
    %
    % Usage:
    %   a  = stimgen.calibration.WindowsSoundCardAdapter(SampleRate=48000);
    %   fs = stimgen.calibration.FilterShaper(a);       % interactive
    %
    %   % Headless:
    %   fs = stimgen.calibration.FilterShaper(eng, Show=false, ...
    %       Target=stimgen.calibration.TargetShape.bandpass([2000 16000], 24));
    %   fs.FitOptions.ToleranceDb = 1.5;
    %   r  = fs.fit();
    %   fs.export_filter('bandpass_fir.mat');
    %
    % See also: stimgen.calibration.Engine/fit_shaped_filter,
    %           stimgen.calibration.TargetShape,
    %           stimgen.calibration.CalibrationGui

    % --- External method declarations ---
    % Trailing-underscore methods are helpers, public only so GUI callbacks
    % can reach them (the convention stimgen.SpotCheck already uses).
    methods
        set_target(obj, target)
        results = measure(obj)
        results = fit(obj)
        stop(obj)
        abort(obj)
        ffn = export_filter(obj, ffn)
        ffn = save_calibration(obj, ffn)
        s = describe(obj)
        show(obj)
        build_ui_(obj)
        refresh_ui_(obj)
        redraw_(obj, view)
        read_controls_(obj, strict)
        results = run_(obj, measureOnly)
        on_iteration_(obj, run)
        set_status_(obj, messageText, isError)
        report_error_(obj, ME)
    end

    properties (SetAccess = private)
        Engine stimgen.calibration.Engine
        Target (1,1) stimgen.calibration.TargetShape = stimgen.calibration.TargetShape.lowpass(8000, 24)
        Results = []
        IsRunning (1,1) logical = false
    end

    properties
        % Name=Value options handed to Engine.fit_shaped_filter. The values
        % here are the ones the window shows; an option left out takes the
        % engine's own default.
        FitOptions (1,1) struct = struct( ...
            'NumCoefficients', 513, ...
            'ToleranceDb',     2, ...
            'MaxIterations',   6, ...
            'RepeatCount',     2, ...
            'MaxBoostDb',      12, ...
            'MaxCutDb',        60, ...
            'MaxStepDb',       6, ...
            'AbortOnClipping', true)

        RunGuard = []
    end

    properties (Constant)
        % Help opens this page.
        GuideURL = 'https://github.com/dstolz/stimgen/wiki/Calibrating-Your-Rig'
    end

    properties (Access = private)
        Figure
        handles struct = struct()
        BandDraft_ (1,2) double = [NaN NaN]   % a fit band with one end typed so far (read_controls_)
    end

    % =====================================================================
    methods

        function obj = FilterShaper(varargin)
            % obj = stimgen.calibration.FilterShaper(...)
            % Positional arguments are identified by type, so an Engine, an
            % HwAdapter and a HardwareHost may be given in any order or by
            % name -- the convention stimgen.SpotCheck and
            % stimgen.calibration.CalibrationGui use.
            %
            % Parameters (positional, any order, all optional):
            %   stimgen.calibration.Engine      - engine to measure through
            %   stimgen.calibration.HwAdapter   - adapter to build one around
            %   stimgen.HardwareHost            - host to take an adapter from
            %   stimgen.calibration.TargetShape - target to start with
            %
            % Parameters (Name=Value):
            %   Engine, Adapter, Host, Target - as above, named
            %   RunGuard - see the class help
            %   Show     - (1,1) logical, false to run headless (default true)
            a = parse_args_(varargin);

            eng = a.Engine;
            if isempty(eng)
                eng = stimgen.calibration.Engine();
            end
            obj.Engine = eng;

            adapter = a.Adapter;
            if isempty(adapter) && ~isempty(a.Host)
                try
                    adapter = a.Host.calibrationAdapter();
                catch ME
                    stimgen.util.vprintf(0, 1, ...
                        'FilterShaper: the host could not supply a calibration adapter.');
                    stimgen.util.vprintf(0, 1, ME);
                end
            end
            if ~isempty(adapter)
                obj.Engine.set_adapter(adapter);
            end
            obj.RunGuard = a.RunGuard;

            % A fit the engine already holds is what the window opens on.
            cal = obj.Engine.CalibrationData;
            if isstruct(cal) && isfield(cal, 'shapedFilter') && ~isempty(cal.shapedFilter)
                obj.Results = cal.shapedFilter;
                try
                    obj.Target = stimgen.calibration.TargetShape.from_struct(cal.shapedFilter.target);
                catch ME
                    stimgen.util.vprintf(0, 1, ME);
                end
            end
            if ~isempty(a.Target)
                obj.Target = a.Target;
            end

            if a.Show
                obj.build_ui_();
                obj.refresh_ui_();
                obj.redraw_();
            end

            if nargout == 0 && a.Show, clear obj; end
        end

        function delete(obj)
            % Destructor: stop a run in progress and close the window.
            if obj.IsRunning && ~isempty(obj.Engine) && isvalid(obj.Engine)
                obj.Engine.cancel();
            end
            if ~isempty(obj.Figure) && isvalid(obj.Figure)
                obj.Figure.DeleteFcn = '';
                delete(obj.Figure);
            end
        end

        function set.FitOptions(obj, s)
            obj.FitOptions = s;
            obj.refresh_ui_();
        end
    end
end
