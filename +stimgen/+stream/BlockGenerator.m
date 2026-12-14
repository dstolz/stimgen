classdef (Abstract) BlockGenerator < handle
    % gen = stim.open_block_generator(Name = Value, ...)
    %
    % Successive-block generation of one stimulus (design note
    % docs/design/stimgen_streaming.md, section 2): the generator holds the
    % state a continuing waveform needs (random numbers, filter history,
    % sample index), hands out the next block of volts on request, and keeps
    % the record from which any block can be made again.
    %
    % A stream is a series of SEGMENTS. A segment starts at the beginning, at
    % a resume and after an underrun; it owns a range of random substreams, a
    % filter primed with full history, and an onset ramp. The generator owns
    % the onset, resume and planned-end ramps (note 5); the hardware gate owns
    % pause and stop.
    %
    %   gen.begin_segment("start")              % must come first
    %   [y, info] = gen.next_block();           % y: 1 x n volts
    %   gen.end_segment(delivered, "pause")     % how much the output took
    %   gen.begin_segment("resume", Remaining = r)
    %   ...
    %   rec = gen.record();                     % StreamRecord (note 4.4)
    %   y = stimgen.stream.regenerate(rec, Segment = k, Samples = [i0 i1]);
    %
    % Nothing here touches an audio device, a timer or the global random
    % stream. The generator is the one place a sample is limited: every block
    % is counted against, then clamped to, the effective voltage limit.
    %
    % Subclasses (ToneGenerator, NoiseGenerator) supply the signal and the
    % level; this class supplies the segments, the ramps, the limit and the
    % record. Create one through StimType.open_block_generator, never
    % directly.
    %
    % Block index and segment sample positions are 0-based inside the
    % generator (they are the RNG and tone-phase indices); sample ranges
    % passed to regenerate are 1-based, as in MATLAB.
    %
    % See also: stimgen.stream.ToneGenerator, stimgen.stream.NoiseGenerator,
    %           stimgen.stream.regenerate, stimgen.stream.OutputLimits

    properties (SetAccess = protected)
        Fs             (1,1) double              % Hz, from the stimulus
        BlockLength    (1,1) double              % samples, fixed for the stream
        Plan           (1,1) struct              % StreamPlan: gain, predicted levels, headroom, warnings
        SegmentIndex   (1,1) double = 0          % 0 before the first begin_segment
        Generated      (1,1) double = 0          % samples emitted in the current segment
        ClippedSamples (1,1) double = 0          % cumulative, |y| >= limit before clamping
        PeakSeen       (1,1) double = 0          % cumulative max |y| after clamping, volts
        Limits                                   % stimgen.stream.OutputLimits it was opened with
        VoltageLimit   (1,1) double = NaN        % effective limit: no sample reaches it
    end

    properties (Access = protected)
        opts_                  % parsed open options
        stimStruct_            % stim.toStruct() at open: the record's Stimulus
        level_      (1,1) double   % requested SoundLevel, dB SPL
        calInfo_    (1,1) struct = struct()   % calibration facts at open
        rampFcn_    (1,1) string = ""
        defaultRampOn_  (1,1) double = 0       % samples
        defaultRampOff_ (1,1) double = 0       % samples
        segs_       (1,:) struct = struct.empty(1, 0)   % one element per segment
        segOpen_    (1,1) logical = false
        segDone_    (1,1) logical = false       % the segment reached its planned end
        closed_     (1,1) logical = false
        blockInSeg_ (1,1) double = 0            % next output block within the segment
        rise_       (1,:) double = zeros(1, 0)  % current segment's onset ramp
        fall_       (1,:) double = zeros(1, 0)  % current segment's planned-end ramp
    end

    properties (Constant, Hidden)
        % Segment index s must keep s*2^28 + j + 1 under the 2^52 substreams
        % MATLAB accepts (note 4.2).
        MaxSegments = 2^23 - 1
        % Blocks per segment the substream rule leaves room for.
        MaxBlocksPerSegment = 2^28 - 1
        EndReasons = ["pause", "stop", "underrun", "complete", "fault"]
    end

    methods (Abstract, Access = protected)
        % seg = prepare_segment_(obj, seg, opt)
        % Start-of-segment work of the subclass (noise: prime the filter
        % history from the pre-roll blocks; tone: fix the start index). May
        % set fields of seg; opt is the options begin_segment was given.
        seg = prepare_segment_(obj, seg, opt)

        % y = stream_block_(obj, seg, m, n)
        % Output block m (0-based) of the current segment, n samples, volts,
        % before ramps and limiting. Advances the generator's state: called
        % once per m, in order.
        y = stream_block_(obj, seg, m, n)

        % y = random_block_(obj, seg, m, n)
        % The same block made from the record alone: no state used, none
        % changed. Must equal stream_block_ for the same segment and m.
        y = random_block_(obj, seg, m, n)

        % [genRec, rngRec] = record_parts_(obj)
        % The class-specific Generator and RNG fields of the record.
        [genRec, rngRec] = record_parts_(obj)

        % Release what a closed generator no longer needs.
        release_(obj)

        % Bytes of state that persist from block to block.
        n = state_bytes_(obj)
    end

    methods
        function obj = BlockGenerator(stim, varargin)
            % Validation every generator shares; the subclass does the rest.
            if ~isa(stim, 'stimgen.StimType')
                error('stimgen:stream:NotStreamable', ...
                    'A block generator is opened from a stimulus, not a %s.', class(stim));
            end
            o = parse_options_(varargin{:});

            if isempty(o.Limits)
                error('stimgen:stream:LimitsNotSupplied', ...
                    ['Opening a stream needs Limits = stimgen.stream.OutputLimits(...) with the ' ...
                     'output voltage limit and the crest margin of the hardware profile. ' ...
                     'stimgen supplies no default for either.']);
            end
            if ~isa(o.Limits, 'stimgen.stream.OutputLimits')
                error('stimgen:stream:BadOption', ...
                    'Limits must be a stimgen.stream.OutputLimits, not a %s.', class(o.Limits));
            end

            info = stim.get_variant_info();
            if info.NumCombinations > 1
                error('stimgen:stream:VariantsNotSupported', ...
                    ['A stream is one fixed stimulus, but %s has %d variant combinations ' ...
                     '(vectorized: %s). Give every property a single value.'], ...
                    class(stim), info.NumCombinations, strjoin(info.PropertyNames, ', '));
            end

            cal = stim.Calibration;
            if ~stim.ApplyCalibration || ~isa(cal, 'stimgen.StimCalibration') ...
                    || isempty(cal.CalibrationData) || ~cal.Engine.IsCalibrated
                error('stimgen:stream:CalibrationRequired', ...
                    ['A stream promises a level, and that needs a calibrated stimulus ' ...
                     '(ApplyCalibration = true and calibration data loaded).']);
            end

            obj.opts_        = o;
            obj.segs_        = repmat(obj.blank_segment_(), 1, 0);
            obj.Fs           = double(stim.Fs);
            obj.BlockLength  = o.BlockLength;
            obj.Limits       = o.Limits;
            obj.VoltageLimit = o.Limits.effective_voltage(o.OutputFullScale);
            obj.stimStruct_  = stim.toStruct();
            obj.level_       = double(stimgen.stream.BlockGenerator.active_value(stim, 'SoundLevel'));

            % Ramps: the stimulus's own gate unless told otherwise.
            if isempty(o.RampFcn)
                obj.rampFcn_ = string(stim.WindowFcn);
            else
                obj.rampFcn_ = o.RampFcn;
            end
            if stim.ApplyWindow
                gate = numel(stim.Window) / 2;     % samples per ramp, as apply_gate splits it
            else
                gate = 0;
            end
            obj.defaultRampOn_  = gate;
            obj.defaultRampOff_ = gate;
            if ~isempty(o.RampOn),  obj.defaultRampOn_  = round(o.RampOn  * obj.Fs); end
            if ~isempty(o.RampOff), obj.defaultRampOff_ = round(o.RampOff * obj.Fs); end
            % Fail now, not at the first segment, on a window function that
            % does not exist.
            ramp_halves_(obj.rampFcn_, max(1, obj.defaultRampOn_));

            obj.calInfo_ = struct( ...
                'Identity',           o.CalibrationIdentity, ...
                'NormativeValue',     cal.NormativeValue, ...
                'ReferenceFrequency', cal.ReferenceFrequency, ...
                'LutRmsPerVolt',      stimgen.calibration.Engine.LutRmsPerVolt, ...
                'FilterDesign',       []);
            C = cal.CalibrationData;
            if isfield(C, 'filterDesign') && ~isempty(C.filterDesign)
                obj.calInfo_.FilterDesign = C.filterDesign;
            end
        end

        function begin_segment(obj, reason, varargin)
            % begin_segment(gen, reason, Name = Value, ...)
            % begin_segment(gen, reason, options)
            % Start generating: the only way to. It reseeds nothing; it
            % selects the next substream namespace, primes the filter, arms
            % the onset ramp and (a planned stream) fixes where the planned-end
            % ramp falls.
            %
            % reason   "start" | "resume" | "underrun"
            % options (name-value or one struct):
            %   Remaining          samples the exposure still has to deliver. The
            %                      segment ends, ramped, after that many. Default
            %                      for "start": PlannedSamples, or no planned end;
            %                      required for the others when PlannedSamples is
            %                      set.
            %   ToneStart          index to continue a tone from (tone only).
            %                      Default 0 for "start"; otherwise the index after
            %                      the previous segment's last delivered sample.
            %   RampOn             onset ramp in seconds, overriding the open option
            %   StartPlayedSamples hardware played count at the first sample, if the
            %                      backend reports one; recorded as given
            if obj.closed_
                error('stimgen:stream:Closed', 'The generator is closed.');
            end
            if obj.segOpen_
                error('stimgen:stream:SegmentOpen', ...
                    'Segment %d is still open; end_segment it first.', obj.SegmentIndex);
            end
            reason = string(reason);
            if ~isscalar(reason) || ~any(reason == ["start", "resume", "underrun"])
                error('stimgen:stream:BadOption', ...
                    'Segment reason must be "start", "resume" or "underrun".');
            end
            opt = stimgen.stream.BlockGenerator.segment_options(varargin);
            if obj.SegmentIndex + 1 > obj.MaxSegments
                error('stimgen:stream:TooManySegments', ...
                    'A stream has room for %d segments.', obj.MaxSegments);
            end

            % Where the segment ends.
            planned = obj.opts_.PlannedSamples;
            if isfield(opt, 'Remaining')
                remaining = opt.Remaining;
            elseif ~isempty(planned) && reason == "start"
                remaining = planned;
            elseif ~isempty(planned)
                error('stimgen:stream:RemainingRequired', ...
                    ['The stream has PlannedSamples, so a "%s" segment needs Remaining: the ' ...
                     'generator cannot know how much of the exposure was delivered.'], reason);
            else
                remaining = Inf;
            end

            rampOn = obj.defaultRampOn_;
            if isfield(opt, 'RampOn')
                rampOn = round(opt.RampOn * obj.Fs);
            end

            seg = obj.blank_segment_();
            seg.Index            = obj.SegmentIndex + 1;
            seg.Reason           = reason;
            seg.RemainingAtStart = remaining;
            seg.RampOnSamples    = rampOn;
            seg.RampOffSamples   = obj.defaultRampOff_;
            if isfield(opt, 'StartPlayedSamples')
                seg.StartPlayedSamples = opt.StartPlayedSamples;
            end

            seg = obj.prepare_segment_(seg, opt);

            obj.segs_(end + 1) = seg;
            [obj.rise_, ~] = ramp_halves_(obj.rampFcn_, seg.RampOnSamples);
            [~, obj.fall_] = ramp_halves_(obj.rampFcn_, seg.RampOffSamples);
            obj.SegmentIndex = seg.Index;
            obj.Generated    = 0;
            obj.blockInSeg_  = 0;
            obj.segOpen_     = true;
            obj.segDone_     = false;
        end

        function [y, info] = next_block(obj)
            % [y, info] = next_block(gen)
            % The next block of the open segment: y is 1 x n volts, n =
            % BlockLength except for the last block of a planned segment,
            % which ends exactly at the segment's planned sample count.
            %
            % info: Index (0-based block within the segment), First and Last
            % (logical), StartSample (0-based position in the segment of y(1)),
            % Samples, Clipped and Peak (this block, after clamping).
            if ~obj.segOpen_
                error('stimgen:stream:NoSegment', 'No segment is open; begin_segment first.');
            end
            if obj.segDone_
                error('stimgen:stream:SegmentComplete', ...
                    'Segment %d reached its planned end.', obj.SegmentIndex);
            end
            B   = obj.BlockLength;
            m   = obj.blockInSeg_;
            if m > obj.MaxBlocksPerSegment
                error('stimgen:stream:SegmentTooLong', ...
                    'A segment has room for %d blocks.', obj.MaxBlocksPerSegment);
            end
            seg = obj.segs_(end);
            i0  = obj.Generated;
            n   = min(B, seg.RemainingAtStart - i0);

            raw = obj.stream_block_(seg, m, n);
            y = apply_ramps_(raw, i0, seg.RemainingAtStart, obj.rise_, obj.fall_);
            [y, nClip] = obj.limit_(y);

            info = struct('Index', m, 'First', m == 0, ...
                'Last', (i0 + n) >= seg.RemainingAtStart, ...
                'StartSample', i0, 'Samples', n, ...
                'Clipped', nClip, 'Peak', max(abs(y)));

            obj.blockInSeg_ = m + 1;
            obj.Generated   = i0 + n;
            obj.segDone_    = info.Last;
            obj.segs_(end).GeneratedSamples = obj.Generated;
            obj.segs_(end).ClippedSamples   = obj.segs_(end).ClippedSamples + nClip;
            obj.ClippedSamples = obj.ClippedSamples + nClip;
            obj.PeakSeen       = max(obj.PeakSeen, info.Peak);
        end

        function end_segment(obj, delivered, endReason, gateRampStart)
            % end_segment(gen, delivered, endReason, gateRampStart)
            % Close the open segment. The engine says how many of its samples
            % the hardware actually delivered, so the record states both how
            % much was generated and how much was played.
            %
            % delivered       samples delivered (NaN = not known)
            % endReason       "pause" | "stop" | "underrun" | "complete" | "fault"
            % gateRampStart   hardware played count when a gate ramp began (NaN)
            if ~obj.segOpen_
                error('stimgen:stream:NoSegment', 'No segment is open.');
            end
            if nargin < 2 || isempty(delivered), delivered = NaN; end
            if nargin < 3 || isempty(endReason), endReason = "stop"; end
            if nargin < 4 || isempty(gateRampStart), gateRampStart = NaN; end
            endReason = string(endReason);
            if ~isscalar(endReason) || ~any(endReason == obj.EndReasons)
                error('stimgen:stream:BadOption', 'endReason must be one of: %s.', ...
                    strjoin(obj.EndReasons, ', '));
            end
            if ~(isnumeric(delivered) && isscalar(delivered) && (isnan(delivered) || ...
                    (delivered >= 0 && delivered == fix(delivered))))
                error('stimgen:stream:BadOption', ...
                    'delivered must be a non-negative integer sample count or NaN.');
            end
            if delivered > obj.Generated
                error('stimgen:stream:DeliveredExceedsGenerated', ...
                    'The output cannot have delivered %d samples of the %d generated.', ...
                    delivered, obj.Generated);
            end
            obj.segs_(end).DeliveredSamples   = double(delivered);
            obj.segs_(end).EndReason          = endReason;
            obj.segs_(end).GateRampStartPlayed = double(gateRampStart);
            obj.segOpen_ = false;
        end

        function rec = record(obj)
            % rec = record(gen)
            % The StreamRecord (note 4.4, RecordVersion 1): everything needed
            % to make any generated sample again, with fields the engine fills
            % in (Gaps, Events, host-supplied identities) present and empty.
            % Callable at any time, also after close.
            [genRec, rngRec] = obj.record_parts_();
            genRec.BlockLength = obj.BlockLength;
            genRec.LevelModel  = obj.Plan.LevelModel;

            if isempty(obj.segs_)
                segTable = struct2table(repmat(obj.blank_segment_(), 0, 1));
            else
                segTable = struct2table(obj.segs_(:));
            end

            o = obj.opts_;
            rec = struct( ...
                'RecordVersion', 1, ...
                'Stimulus',      obj.stimStruct_, ...
                'Class',         string(obj.stimStruct_.Class), ...
                'Fs',            obj.Fs, ...
                'Generator',     genRec, ...
                'RNG',           rngRec, ...
                'Software',      struct('Matlab', string(version), ...
                                        'Release', string(version('-release')), ...
                                        'StimgenCommit', o.StimgenCommit, ...
                                        'Platform', string(computer)), ...
                'Calibration',   obj.calInfo_, ...
                'Limits',        struct('OutputVoltage', obj.Limits.OutputVoltage, ...
                                        'CrestMargin', obj.Limits.CrestMargin, ...
                                        'EffectiveLimit', obj.VoltageLimit), ...
                'Ramps',         struct('RampOn', obj.defaultRampOn_, ...
                                        'RampOff', obj.defaultRampOff_, ...
                                        'Shape', obj.rampFcn_), ...
                'Segments',      segTable, ...
                'Gaps',          struct('AtPlayedSamples', {}, 'SilenceSamples', {}, 'DetectedMono', {}), ...
                'Events',        struct('Event', {}, 'Mono', {}, 'Wall', {}, 'PlayedSamples', {}), ...
                'Options',       obj.options_for_record_(), ...
                'Plan',          obj.Plan, ...
                'ClippedSamples', obj.ClippedSamples, ...
                'PeakSeen',      obj.PeakSeen);
        end

        function close(obj)
            % close(gen)
            % Release the filter state and random stream. The record stays
            % available. An open segment is left as it was (no EndReason).
            if obj.closed_, return; end
            obj.closed_  = true;
            obj.segOpen_ = false;
            obj.release_();
        end

        function s = state_size(obj)
            % s = state_size(gen)
            % The state that persists from block to block, in bytes: one
            % block, the filter history and the spectrum, independent of how
            % long the stream has run.
            s = struct('Bytes', obj.state_bytes_());
        end

    end

    methods (Hidden)
        function y = render_range_(obj, seg, i0, i1)
            % y = render_range_(gen, seg, i0, i1)   (used by regenerate)
            % Samples i0..i1 (1-based, inclusive) of the segment described by
            % the segment struct seg, exactly as next_block delivered them,
            % made by random access: no stream state is read or changed.
            B = obj.BlockLength;
            rem = seg.RemainingAtStart;
            [rise, ~] = ramp_halves_(obj.rampFcn_, seg.RampOnSamples);
            [~, fall] = ramp_halves_(obj.rampFcn_, seg.RampOffSamples);
            y = zeros(1, i1 - i0 + 1);
            for m = floor((i0 - 1) / B) : floor((i1 - 1) / B)
                p0 = m * B;
                n  = min(B, rem - p0);
                raw = obj.random_block_(seg, m, n);
                blk = apply_ramps_(raw, p0, rem, rise, fall);
                blk = max(min(blk, obj.VoltageLimit), -obj.VoltageLimit);
                a = max(i0, p0 + 1);
                b = min(i1, p0 + n);
                y(a - i0 + 1 : b - i0 + 1) = blk(a - p0 : b - p0);
            end
        end
    end

    methods (Access = protected)
        function [y, nClip] = limit_(obj, y)
            % Count the samples at or beyond the limit, then clamp: no sample
            % beyond it is ever handed on (note 3.4).
            V = obj.VoltageLimit;
            nClip = nnz(abs(y) >= V);
            if nClip > 0
                y = max(min(y, V), -V);
            end
        end

        function check_headroom_(obj, vrms, vpeak)
            % Refuse a stream whose required peak does not fit the limit.
            V = obj.VoltageLimit;
            if vpeak > V
                error('stimgen:stream:HeadroomExceeded', ...
                    ['The stream needs %.4g V peak (%.4g V rms, crest margin %.4g) at %.4g dB SPL, ' ...
                     'but the voltage limit is %.4g V. This configuration would pass at up to ' ...
                     '%.2f dB SPL; nothing caps the level except these two limits.'], ...
                    vpeak, vrms, obj.Limits.CrestMargin, obj.level_, V, ...
                    obj.level_ + 20 * log10(V / vpeak));
            end
        end

        function plan = make_plan_(obj, values)
            % The StreamPlan (note 3.5) with every field present, class-specific
            % values filled in from the struct `values`.
            plan = struct( ...
                'PlanVersion', 1, ...
                'Class', string(obj.stimStruct_.Class), ...
                'Fs', obj.Fs, ...
                'Level', obj.level_, ...
                'LevelModel', "", ...
                'LevelBasis', "", ...
                'Gain', NaN, ...
                'SigmaY', NaN, ...
                'VrmsOut', NaN, ...
                'VpeakRequired', NaN, ...
                'VoltageLimit', obj.VoltageLimit, ...
                'CrestMargin', obj.Limits.CrestMargin, ...
                'PredictedSplAnchored', NaN, ...
                'PredictedSplIntegrated', NaN, ...
                'LevelModelDifferenceDb', NaN, ...
                'ExpectedClippedPerHour', NaN, ...
                'FilterRate', struct('DesignRate', NaN, 'RunRate', obj.Fs, 'Ratio', NaN, 'Mismatch', false), ...
                'LutSpan', [NaN NaN], ...
                'LutExtrapolatedFraction', 0, ...
                'Validation', struct(), ...
                'Warnings', strings(1, 0), ...
                'Notes', strings(1, 0), ...
                'CascadeLength', 0, ...
                'CascadeHash', "", ...
                'BlockLength', obj.BlockLength, ...
                'Nfft', 0, ...
                'PlannedSamples', obj.opts_.PlannedSamples);
            f = fieldnames(values);
            for k = 1:numel(f)
                if ~isfield(plan, f{k})
                    error('stimgen:stream:Internal', 'Unknown plan field %s.', f{k});
                end
                plan.(f{k}) = values.(f{k});
            end
        end

        function s = blank_segment_(~)
            s = struct('Index', 0, 'Reason', "", 'StartPlayedSamples', NaN, ...
                'GeneratedSamples', 0, 'DeliveredSamples', NaN, 'EndReason', "", ...
                'GateRampStartPlayed', NaN, 'ToneStartIndex', NaN, ...
                'RemainingAtStart', Inf, 'ClippedSamples', 0, ...
                'RampOnSamples', 0, 'RampOffSamples', 0);
        end

        function o = options_for_record_(obj)
            % The open options as regenerate needs them to open the same
            % generator again (ramps in seconds, preflight and speed check off).
            o = struct( ...
                'BlockLength', obj.BlockLength, ...
                'Seed', obj.opts_.Seed, ...
                'LevelModel', obj.opts_.LevelModel, ...
                'RampOn', obj.defaultRampOn_ / obj.Fs, ...
                'RampOff', obj.defaultRampOff_ / obj.Fs, ...
                'RampFcn', obj.rampFcn_, ...
                'AllowFilterRateMismatch', obj.opts_.AllowFilterRateMismatch, ...
                'AllowLutExtrapolation', obj.opts_.AllowLutExtrapolation, ...
                'PlannedSamples', obj.opts_.PlannedSamples, ...
                'OutputFullScale', obj.opts_.OutputFullScale, ...
                'PreflightSeconds', obj.opts_.PreflightSeconds);
        end
    end

    methods (Static, Access = protected)
        function v = active_value(stim, name)
            % A property of the active (only) combination, read without
            % advancing any variant selection.
            s = stim.active_variant_values();
            if isfield(s, name)
                v = s.(name);
            else
                v = stim.(name);
            end
            v = v(1);
        end

        function opt = segment_options(args)
            % begin_segment's options, from a struct or name-value pairs.
            if isscalar(args) && isstruct(args{1})
                opt = args{1};
            elseif isempty(args)
                opt = struct();
            elseif mod(numel(args), 2) == 0
                opt = struct();
                for k = 1:2:numel(args)
                    opt.(char(string(args{k}))) = args{k + 1};
                end
            else
                error('stimgen:stream:BadOption', 'Segment options are Name = Value pairs or a struct.');
            end
            known = ["Remaining", "ToneStart", "RampOn", "StartPlayedSamples"];
            for name = string(fieldnames(opt)).'
                if ~any(name == known)
                    error('stimgen:stream:BadOption', ...
                        'Unknown segment option "%s" (known: %s).', name, strjoin(known, ', '));
                end
                v = opt.(name);
                if isempty(v), opt = rmfield(opt, name); continue; end
                ok = isnumeric(v) && isscalar(v) && isfinite(v) && v >= 0;
                if any(name == ["Remaining", "ToneStart"]), ok = ok && v == fix(v); end
                if name == "Remaining", ok = ok && v >= 1; end
                if ~ok
                    error('stimgen:stream:BadOption', ...
                        'Segment option %s must be a non-negative number%s.', name, ...
                        stimgen.stream.BlockGenerator.integer_note(name));
                end
                opt.(name) = double(v);
            end
        end

        function t = integer_note(name)
            if any(name == ["Remaining", "ToneStart"]), t = ' (an integer sample count)'; else, t = ''; end
        end
    end
end
