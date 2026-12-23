classdef FMtone < stimgen.StimType
    %FMtone  Frequency-modulated tone stimulus.
    %   obj = stimgen.FMtone(Name,Value,...) creates an FM tone stimulus
    %   object, assigning any public property by name, e.g.
    %   stimgen.FMtone('Fs', 48000, 'Calibration', cal). Frequency
    %   modulation is defined by:
    %
    %     CarrierFrequency      - carrier frequency (Hz)
    %     ModulationFrequency   - modulation frequency (Hz)
    %     ModulationDepth       - peak deviation of instantaneous frequency (Hz)
    %     OnsetPhase            - initial phase of the carrier (degrees)
    %
    %   Base-class properties (SoundLevel, Duration, WindowDuration,
    %   ApplyCalibration, etc.) control level, timing, and windowing.

    properties (SetObservable,AbortSet)
        CarrierFrequency    (1,:) double {mustBePositive,mustBeFinite}    = 4000
        ModulationFrequency (1,:) double {mustBeNonnegative,mustBeFinite} = 10
        ModulationDepth     (1,:) double {mustBeNonnegative,mustBeFinite} = 1000
        OnsetPhase          (1,:) double                                    = 0 % degrees
    end
    

    properties (Constant)
        CalibrationType = "filter"
        Normalization   = "absmax"
    end

    methods
        function obj = FMtone(varargin)
            %FMtone  Construct an FM tone stimulus.

            % Defaults first, caller's pairs last, so a caller's value wins.
            obj@stimgen.StimType( ...
                'DisplayName', 'FM Tone', ...
                'UserProperties', ["SoundLevel","Duration","WindowDuration","ApplyWindow","CarrierFrequency","ModulationFrequency","ModulationDepth","OnsetPhase"], ...
                varargin{:});

        end

        function update_signal(obj)
            %UPDATE_SIGNAL  Regenerate the FM tone waveform.
            if ~obj.variantCycleActive_
                obj.call_update_signal_with_variant_cycle_();
                return
            end

            t  = obj.Time;  % row vector from base class
            fc = double(obj.selected_value("CarrierFrequency"));
            fm = double(obj.selected_value("ModulationFrequency"));
            fd = double(obj.selected_value("ModulationDepth"));
            % OnsetPhase is in degrees, as in Tone and AMnoise.
            onsetPhase = deg2rad(double(obj.selected_value("OnsetPhase")));

            % The instantaneous frequency swings to Fc + D; that peak has to
            % be representable, or the top of every cycle is its alias.
            if fm == 0
                obj.assert_below_nyquist_(fc, "Carrier Frequency");
            else
                obj.assert_below_nyquist_(fc + abs(fd), ...
                    "Carrier Frequency plus Modulation Depth");
            end

            if fm == 0 || fd == 0
                % Reduce to pure tone if no modulation
                phase = 2*pi*fc*t + onsetPhase;
            else
                % Instantaneous frequency: f(t) = Fc + D*sin(2*pi*Fm*t)
                % Phase is the integral of 2*pi*f(t) dt:
                %   phi(t) = 2*pi*Fc*t - (D/Fm)*cos(2*pi*Fm*t) + const
                % (the constant sets phi(0) = onsetPhase). D/Fm, not
                % 2*pi*D/Fm: d/dt[-(D/Fm)*cos(2*pi*Fm*t)] = 2*pi*D*sin(2*pi*Fm*t),
                % which already carries the 2*pi needed to match 2*pi*f(t).
                phase = 2*pi*fc*t - (fd/fm)*cos(2*pi*fm*t) + ...
                        (fd/fm) + onsetPhase;
            end

            x = sin(phase);

                        % Set raw signal; any further processing should be handled
            % consistently with how Tone is implemented.
            obj.Signal = x;

            
            obj.apply_normalization;
            
            obj.apply_calibration;
            
            obj.apply_gate;
        end

    end

    methods (Access = protected)
        function m = propMeta(obj)
            % propMeta() - Display metadata for FMtone GUI properties.
            m = struct();
            m.CarrierFrequency    = struct('label', 'Carrier Freq (Hz)', 'format', '%.1f Hz',  'limits', [1 80000], ...
                'tooltip', stimgen.util.tooltip(obj, 'CarrierFrequency'));
            m.ModulationFrequency = struct('label', 'FM Rate (Hz)',   'format', '%.2f Hz',  'limits', [0 40000], ...
                'tooltip', stimgen.util.tooltip(obj, 'ModulationFrequency'));
            m.ModulationDepth     = struct('label', 'FM Depth (Hz)',  'format', '%.1f Hz',  'limits', [0 20000], ...
                'tooltip', stimgen.util.tooltip(obj, 'ModulationDepth'));
            m.OnsetPhase          = struct('label', 'Onset Phase (deg)', 'format', '%.1f deg', ...
                'tooltip', stimgen.util.tooltip(obj, 'OnsetPhase'));
            m = stimgen.StimType.merge_prop_meta(m, propMeta@stimgen.StimType(obj));
        end
    end
end
