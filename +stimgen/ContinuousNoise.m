classdef ContinuousNoise < stimgen.Noise & stimgen.continuous.Playable

    % obj = stimgen.ContinuousNoise(Name,Value,...)
    % Continuously playing band-limited noise.
    %
    % Package guide: documentation/stimgen_overview.md
    % Class guide: documentation/stimgen_continuous.md
    %
    % Unlike stimgen.Noise, which produces a finite gated burst, this class
    % produces a seamlessly loopable block and owns its own playback: call
    % start() and the noise sounds until stop(). Duration is therefore the
    % LOOP-BLOCK length, not the stimulus length.
    %
    %   n = stimgen.ContinuousNoise;      % Fs defaults to 48000
    %   n.HighPass = 2000; n.LowPass = 8000;
    %   n.start; pause(5); n.stop
    %
    % The waveform is synthesized in the FREQUENCY domain rather than by the
    % randn + FIR path in stimgen.Noise. That matters: a time-domain FIR
    % has a startup transient and leaves the block edges mismatched, so the
    % loop would tick once per lap. An inverse FFT of a band-limited
    % random-phase spectrum is periodic by construction, so it does not.
    % The band edges are therefore exact to one bin, and the filter-design
    % properties inherited from stimgen.Noise (TransitionWidth,
    % StopbandAttenuation, FilterOrder) are not used: they are not in
    % UserProperties and not in the panel. Neither is the gate, for the
    % reason given in stimgen.ContinuousTone.
    %
    % Loop length sets the frequency resolution: bins are spaced Fs/N apart,
    % so a narrow band needs a longer Duration to contain any bins at all.
    %
    % The random phases come from stimgen.Noise's RandomStream when one is
    % set, so a caller that needs the same loop again can have it without
    % touching the global stream.
    %
    % See also stimgen.Noise, stimgen.ContinuousTone, stimgen.continuous.Stream

    methods

        function obj = ContinuousNoise(varargin)
            % Defaults first, caller's pairs last, so a caller's value wins.
            % Fs: sound cards do not run at the TDT default of 97656.25 Hz.
            obj = obj@stimgen.Noise( ...
                'DisplayName', 'Continuous Noise', ...
                'UserProperties', ["SoundLevel","Duration","HighPass","LowPass", ...
                                   "Spectrum","SpectralSlope","SpectrumTable","IRNIterations","IRNDelay","IRNGain", ...
                                   stimgen.continuous.Playable.ContinuousProperties], ...
                'ApplyWindow', false, ...
                'Fs', 48000, ...
                'Duration', 1, ...
                varargin{:});

            % The calibration equalization FIR is folded into the spectrum
            % in update_signal, as a magnitude response. apply_calibration
            % does the LUT level scaling but must not re-filter in the time
            % domain, which would reintroduce the very transient this class
            % avoids. Protected state, not something a caller sets.
            obj.suppressCalFilter_ = true;
        end

        % -----------------------------------------------------------------
        function update_signal(obj)
            if ~obj.variantCycleActive_
                obj.call_update_signal_with_variant_cycle_();
                return
            end

            fsValue  = double(obj.selected_value("Fs"));
            durValue = double(obj.selected_value("Duration"));
            highPass = double(obj.selected_value("HighPass"));
            lowPass  = double(obj.selected_value("LowPass"));

            if lowPass <= highPass
                error('stimgen:ContinuousNoise:InvalidBand', ...
                    'LowPass must be greater than HighPass.');
            end

            nBlock = max(2, round(fsValue * durValue));

            % Positive-frequency bins, excluding DC and Nyquist so the
            % 'symmetric' inverse transform stays exactly real.
            nHalf = floor((nBlock - 1) / 2);
            binHz = (1:nHalf) .* (fsValue / nBlock);
            keep  = binHz >= highPass & binHz <= min(lowPass, fsValue/2);

            if ~any(keep)
                error('stimgen:ContinuousNoise:EmptyBand', ...
                    ['No FFT bins fall between %.1f and %.1f Hz for a %.4f s block at %.1f Hz ' ...
                     '(bin spacing %.2f Hz). Increase Duration to narrow the bin spacing.'], ...
                    highPass, lowPass, durValue, fsValue, fsValue/nBlock);
            end

            % Raises when the equalizer was designed for another rate; drop
            % the waveform as well, for the reason given in
            % StimType.apply_calibration.
            try
                mag = keep .* obj.calibration_magnitude_(binHz, fsValue);
            catch ME
                obj.Signal = [];
                rethrow(ME);
            end

            if isempty(obj.RandomStream)
                phase = rand(1, nHalf);
            else
                phase = rand(obj.RandomStream, 1, nHalf);
            end

            % The colour and the IRN network, as stimgen.Noise defines them,
            % applied per bin. On the loop's own bins the network's delay is
            % circular, so the ripple runs across the seam like everything
            % else here. Distribution has no meaning for a spectrum drawn
            % with random phases and is not offered.
            shape = obj.spectral_shape_(true);
            gain  = stimgen.Noise.spectral_gain(binHz, shape, [highPass, min(lowPass, fsValue/2)]);

            X = zeros(1, nBlock);
            X(2:nHalf+1) = mag .* gain .* exp(1i .* 2 .* pi .* phase);
            obj.Signal = ifft(X, nBlock, 'symmetric');

            obj.apply_normalization;
            obj.apply_calibration;
            % No apply_gate: a gate inside a looping block would fire once
            % per lap. The stream fades instead, via RampDuration.

            obj.refresh_stream_();
        end

    end

    % =====================================================================
    methods (Access = protected)

        function mag = calibration_magnitude_(obj, binHz, fsValue)
            % mag = calibration_magnitude_(obj, binHz, fsValue)
            % Equalization gain per bin; ones when no equalizer applies.
            %
            % Shaping the spectrum directly is exactly a circular convolution
            % with the calibration filter, so unlike the time-domain filter in
            % stimgen.StimType/apply_calibration it preserves the loop seam.
            % Only the magnitude is used: the phase would just delay the block,
            % which is meaningless for a loop of random-phase noise, and
            % dropping it removes any group-delay compensation to get wrong.
            %
            % The taps mean what they were designed to mean only at their own
            % rate, so the same check the time-domain path makes is made here
            % (stimgen.util.assert_filter_rate), and it raises.
            mag = ones(1, numel(binHz));

            if ~obj.ApplyCalibration || obj.temporarilyDisableSignalMods
                return
            end
            C = obj.Calibration;
            if ~isa(C, 'stimgen.StimCalibration') || isempty(C.CalibrationData)
                return
            end
            % The equalizer, or the shaped filter when this stimulus chose
            % it; a shaped filter the calibration does not hold raises.
            calData = stimgen.util.output_filter_view(C.CalibrationData, obj.OutputFilter);
            if ~isfield(calData, 'filter') || isempty(calData.filter)
                return
            end

            stimgen.util.assert_filter_rate(calData, fsValue);

            Hd = calData.filter;
            try
                if isnumeric(Hd)
                    h = freqz(Hd, 1, binHz, fsValue);
                else
                    h = freqz(Hd, binHz, fsValue);
                end
                mag = reshape(abs(h), 1, []);
            catch ME
                stimgen.util.vprintf(1, 1, ...
                    'ContinuousNoise: calibration filter response failed, using flat spectrum.');
                stimgen.util.vprintf(2, 1, ME);
                mag = ones(1, numel(binHz));
            end
        end

        % -----------------------------------------------------------------
        function m = propMeta(obj)
            % propMeta() - Display metadata for ContinuousNoise GUI properties.
            base = propMeta@stimgen.Noise(obj);
            unused = {'TransitionWidth', 'StopbandAttenuation', 'FilterOrder', 'Distribution'};   % see the class help
            base = rmfield(base, unused(isfield(base, unused)));
            m = obj.continuous_prop_meta_(base);
        end

        % -----------------------------------------------------------------
        function tf = supports_background_(~)
            % This is itself the ongoing sound; it is not embedded in one.
            tf = false;
        end

        % -----------------------------------------------------------------
        function tf = uses_output_filter_(~)
            % The filter is folded in as a magnitude response here rather
            % than by the base class (suppressCalFilter_), but it is applied.
            tf = true;
        end

        % -----------------------------------------------------------------
        function cpObj = copyElement(obj)
            % copyElement() - Copies must not share the live audio device.
            cpObj = copyElement@stimgen.Noise(obj);
            cpObj.detach_stream_();
        end

    end

end
