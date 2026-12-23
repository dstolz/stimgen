classdef AttackModNoise < stimgen.Noise

    % obj = stimgen.AttackModNoise(Name,Value,...)
    % Attack-modulated band-limited noise stimulus.
    %
    % Generates a noise carrier (via stimgen.Noise) and applies a ramped/
    % damped modulation envelope controlled by Z and AMRate.
    
    properties (SetObservable,AbortSet)
        AMRate  (1,:) double {mustBePositive,mustBeFinite} = 5; % Hz
        
        Z     (1,:) double {mustBeGreaterThanOrEqual(Z,-1),mustBeLessThanOrEqual(Z,1)} = .4; % note that this gets converted to ramped/damped z = [1 2]
        
        EnvelopeOnly (1,1) logical = false;
    end
    
    
    properties (Constant)
        %CalibrationType = "noise"; % defined in stimgen.Noise superclass
        %Normalization = "rms"; % defined in stimgen.Noise superclass
    end
    
    methods
                
        function obj = AttackModNoise(varargin)
            % Defaults first, caller's pairs last, so a caller's value wins.
            obj = obj@stimgen.Noise( ...
                'DisplayName', 'Attack Modulated Noise', ...
                'UserProperties', ["SoundLevel","Duration","WindowDuration","ApplyWindow","HighPass","LowPass","TransitionWidth","StopbandAttenuation","FilterOrder",stimgen.Noise.SpectrumProperties,"AMRate","Z","EnvelopeOnly"], ...
                'Duration', 1, ...   % override a default StimType value
                varargin{:});
        end
        
        
        function update_signal(obj)
            if ~obj.variantCycleActive_
                obj.call_update_signal_with_variant_cycle_();
                return
            end

            if ~obj.EnvelopeOnly
                
                % Restore the flag on error too: left set, every later
                % waveform would skip normalization, calibration and gating.
                obj.temporarilyDisableSignalMods = true;
                try
                    update_signal@stimgen.Noise(obj);
                catch ME
                    obj.temporarilyDisableSignalMods = false;
                    rethrow(ME)
                end
                noise = obj.Signal;
                obj.temporarilyDisableSignalMods = false;
                
            end

            amRate = double(obj.selected_value("AMRate"));
            z = double(obj.selected_value("Z"));

            % The envelope is evaluated at each sample's own phase in the
            % modulation cycle, so the rate played is AMRate. One period used
            % to be built on round(Fs/AMRate) samples and tiled: 500 Hz
            % played as 500.8 Hz at the default rate, and the tiles could
            % fall short of the end, leaving a silent tail.
            t = mod((0:obj.N - 1) ./ double(obj.Fs) .* amRate, 1);
            if z < 0 % Ramped: the damped shape, reversed in time
                t = 1 - t;
            end
            am = t.^(1-abs(z)).*(1-t);

            % Normalized by the shape's analytic maximum, at
            % t = (1-|z|)/(2-|z|), rather than by the largest sample.
            a = 1 - abs(z);
            tPeak = a / (1 + a);
            peak = tPeak^a * (1 - tPeak);
            if peak > 0
                am = am ./ peak;
            end
            
            if obj.EnvelopeOnly
                obj.Signal = am;
            else
                obj.Signal = noise .* am;
            end
            
            obj.apply_normalization;
            
            obj.apply_calibration;
            
            obj.apply_gate;
        end
    end

    methods (Access = protected)
        function m = propMeta(obj)
            % propMeta() - Display metadata for AttackModNoise GUI properties.
            m = struct();
            m.Z          = struct('label', 'Z (Ramp/Damp)',         'format', '%.3f',    'limits', [-1 1], ...
                'tooltip', stimgen.util.tooltip(obj, 'Z'));
            m.AMRate     = struct('label', 'AM Rate (Hz)',          'format', '%.1f Hz', 'limits', [0.1 500], ...
                'tooltip', stimgen.util.tooltip(obj, 'AMRate'));
            m.EnvelopeOnly              = struct('label', 'Envelope Only', ...
                'tooltip', stimgen.util.tooltip(obj, 'EnvelopeOnly'));
            m = stimgen.StimType.merge_prop_meta(m, propMeta@stimgen.Noise(obj));
        end
    end

end
