classdef ToneGenerator < stimgen.stream.BlockGenerator
    % gen = tone.open_block_generator(Limits = limits, ...)
    %
    % Block generation of a stimgen.Tone (design note 2.7). Sample n of the
    % stream is
    %
    %   A * polarity * sin(2*pi*mod(n*f/Fs + OnsetPhase/360, 1))
    %
    % computed from the integer sample index n, not from a running phase
    % accumulator, so the block length does not matter and blocks join
    % exactly: any set of blocks concatenates to the same samples as one long
    % block. A is the peak the calibration gives a one-shot Tone at this
    % level, compute_adjusted_voltage("tone", f, SoundLevel).
    %
    % Polarity 0 (alternate) is generated as +1: the alternation is across
    % presentations and has no meaning in one continuous stream (Plan.Notes).
    %
    % A segment continues the tone's phase by default (ToneStart = the index
    % after the previous segment's last delivered sample) or restarts it
    % (begin_segment ... ToneStart = 0); the index each segment started from is
    % in the record.
    %
    % Created by StimType.open_block_generator; see stimgen.stream.BlockGenerator
    % for the interface and the options.

    properties (SetAccess = private)
        Frequency  (1,1) double   % Hz
        OnsetPhase (1,1) double   % degrees
        Polarity   (1,1) double   % +1 or -1 as generated
        Amplitude  (1,1) double   % peak volts
    end

    methods
        function obj = ToneGenerator(stim, varargin)
            obj = obj@stimgen.stream.BlockGenerator(stim, varargin{:});
            if ~isa(stim, 'stimgen.Tone')
                error('stimgen:stream:NotStreamable', ...
                    'ToneGenerator streams a stimgen.Tone, not a %s.', class(stim));
            end
            gen = @(name) double(stimgen.stream.BlockGenerator.active_value(stim, name));
            f = gen("Frequency");
            if ~(f > 0 && f < obj.Fs / 2)
                error('stimgen:stream:FrequencyAboveNyquist', ...
                    'A %g Hz tone cannot be generated at Fs = %g Hz.', f, obj.Fs);
            end
            pol = gen("Polarity");
            obj.Frequency  = f;
            obj.OnsetPhase = gen("OnsetPhase");
            obj.Polarity   = 1 - 2 * (pol == -1);

            cal  = stim.Calibration;
            span = lut_span_(cal);
            outside = f < span(1) || f > span(2);
            warnings = strings(1, 0);
            if outside
                msg = sprintf(['The tone frequency %g Hz lies outside the calibration''s measured ' ...
                    '%g-%g Hz, so its voltage is extrapolated.'], f, span(1), span(2));
                if ~obj.opts_.AllowLutExtrapolation
                    error('stimgen:stream:LutExtrapolation', ...
                        '%s Calibrate over the range you play, or open with AllowLutExtrapolation = true.', msg);
                end
                warnings(end + 1) = string(msg);
            end

            A = cal.compute_adjusted_voltage("tone", f, obj.level_);
            obj.Amplitude = A;
            vrms  = A / sqrt(2);
            vpeak = max(A, obj.Limits.CrestMargin * vrms);
            obj.check_headroom_(vrms, vpeak);

            notes = strings(1, 0);
            if pol == 0
                notes(end + 1) = ["Polarity 0 (alternating) is generated positive; the alternation " + ...
                    "is across presentations and has no meaning in one continuous stream."];
            end
            obj.Plan = obj.make_plan_(struct( ...
                'LevelModel', obj.opts_.LevelModel, ...
                'LevelBasis', "predicted:" + obj.opts_.LevelModel, ...
                'Gain', A, ...                       % for a tone the gain is the peak amplitude
                'SigmaY', 1 / sqrt(2), ...           % rms of a unit sine
                'VrmsOut', vrms, ...
                'VpeakRequired', vpeak, ...
                'PredictedSplAnchored', obj.level_, ...
                'PredictedSplIntegrated', obj.level_, ...
                'LevelModelDifferenceDb', 0, ...     % the two models coincide for a tone
                'ExpectedClippedPerHour', 0, ...
                'LutSpan', span, ...
                'LutExtrapolatedFraction', double(outside), ...
                'Validation', struct('Preflight', []), ...
                'Warnings', warnings, ...
                'Notes', notes));
        end
    end

    methods (Access = protected)
        function seg = prepare_segment_(obj, seg, opt)
            if isfield(opt, 'ToneStart')
                start = opt.ToneStart;
            elseif seg.Reason == "start" || isempty(obj.segs_)
                start = 0;
            else
                % Continue: the index after the last sample the output took.
                prev = obj.segs_(end);
                taken = prev.DeliveredSamples;
                if isnan(taken), taken = prev.GeneratedSamples; end
                start = prev.ToneStartIndex + taken;
            end
            seg.ToneStartIndex = start;
        end

        function y = stream_block_(obj, seg, m, n)
            y = obj.random_block_(seg, m, n);     % no state: a tone is a function of the index
        end

        function y = random_block_(obj, seg, m, n)
            idx = seg.ToneStartIndex + m * obj.BlockLength + (0:n - 1);
            cycles = mod(idx * obj.Frequency / obj.Fs + obj.OnsetPhase / 360, 1);
            y = obj.Polarity * obj.Amplitude * sin(2 * pi * cycles);
        end

        function [genRec, rngRec] = record_parts_(obj)
            genRec = struct('Nfft', 0, 'CascadeLength', 0, 'CascadeHash', "", ...
                'BandTapsHash', "", 'EqTapsHash', "", 'Gain', obj.Amplitude, ...
                'Amplitude', obj.Amplitude, 'Frequency', obj.Frequency, ...
                'OnsetPhase', obj.OnsetPhase, 'Polarity', obj.Polarity);
            rngRec = struct('Algorithm', "none", 'Seed', [], 'NormalTransform', "", ...
                'SubstreamRule', "", 'PreRollBlocks', 0);
        end

        function release_(~)
        end

        function n = state_bytes_(~)
            n = 0;      % a tone carries no state from block to block
        end
    end
end
