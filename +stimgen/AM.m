classdef AM < stimgen.StimType

    % obj = stimgen.AM(Name,Value,...)
    % Amplitude-modulation envelope, carrier-free.
    %
    % Class guide: documentation/stimgen_StimTypes.md
    %
    % Generates the sinusoidal AM envelope itself (no carrier), for use as a
    % standalone waveform (to check an envelope's shape) or as a live
    % modulator through stimgen.continuous.Playable's EnvelopeSourceClass.
    % It is stimgen.AMnoise with its noise carrier removed, and AMnoise
    % builds its modulator from the same function, stimgen.AM.envelope.

    properties (SetObservable,AbortSet)
        AMDepth (1,:) double {mustBeGreaterThanOrEqual(AMDepth,0),mustBeLessThanOrEqual(AMDepth,1)} = 1; % [0 1]
        AMRate  (1,:) double {mustBePositive,mustBeFinite} = 5; % Hz

        OnsetPhase (1,:) double = 180; % degrees
    end

    properties (Constant)
        CalibrationType = "filter";
        Normalization   = "rms";
    end

    methods

        function obj = AM(varargin)
            % Defaults first, caller's pairs last, so a caller's value wins.
            obj = obj@stimgen.StimType( ...
                'DisplayName', 'AM', ...
                'UserProperties', ["SoundLevel","Duration","WindowDuration","ApplyWindow","AMDepth","AMRate","OnsetPhase"], ...
                'Duration', 1, ...
                varargin{:});

            % No carrier means no spectral content to equalize; only the
            % scalar LUT level scaling (anchored at ReferenceFrequency,
            % since value resolves to NaN for "filter") applies.
            obj.suppressCalFilter_ = true;
        end


        function update_signal(obj)
            if ~obj.variantCycleActive_
                obj.call_update_signal_with_variant_cycle_();
                return
            end

            amDepth = double(obj.selected_value("AMDepth"));
            amRate = double(obj.selected_value("AMRate"));
            onsetPhase = double(obj.selected_value("OnsetPhase"));

            obj.Signal = stimgen.AM.envelope(obj.Time, amDepth, amRate, onsetPhase);

            obj.apply_normalization;

            obj.apply_calibration;

            obj.apply_gate;
        end
    end

    methods (Static)

        function am = envelope(t, amDepth, amRate, onsetPhaseDeg)
            % am = stimgen.AM.envelope(t, amDepth, amRate, onsetPhaseDeg)
            % Sinusoidal amplitude-modulation envelope.
            %
            %   am(t) = 1 - m + m * (1 + cos(2 pi fm t + phase)) / 2
            %
            % so it runs between 1 - m and 1. An onset phase of 180 degrees
            % starts it at the trough. No power compensation for depth: the
            % classes that use this normalize to rms afterwards, which
            % divides any scalar back out.
            %
            % Parameters:
            %   t             - time vector, seconds
            %   amDepth       - modulation depth m, 0 to 1
            %   amRate        - modulation rate fm, Hz
            %   onsetPhaseDeg - starting phase, degrees
            %
            % Returns:
            %   am - envelope, same size as t
            am = cos(2.*pi.*amRate.*t + deg2rad(onsetPhaseDeg));
            am = (am + 1)./2;
            am = am .* amDepth + 1 - amDepth;
        end

    end

    methods (Access = protected)
        function m = propMeta(obj)
            % propMeta() - Display metadata for AM GUI properties.
            m = struct();
            m.AMDepth    = struct('label', 'AM Depth (0-1)',        'format', '%.2f',     'limits', [0 1], ...
                'tooltip', stimgen.util.tooltip(obj, 'AMDepth'));
            m.AMRate     = struct('label', 'AM Rate (Hz)',          'format', '%.1f Hz',  'limits', [0.1 500], ...
                'tooltip', stimgen.util.tooltip(obj, 'AMRate'));
            m.OnsetPhase = struct('label', 'Onset Phase (deg)',     'format', '%.1f deg', ...
                'tooltip', stimgen.util.tooltip(obj, 'OnsetPhase'));
            m = stimgen.StimType.merge_prop_meta(m, propMeta@stimgen.StimType(obj));
        end
    end

end
