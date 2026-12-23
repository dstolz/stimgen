classdef NoiseGenerator < stimgen.stream.BlockGenerator
    % gen = noise.open_block_generator(Limits = limits, ...)
    %
    % Block generation of a stimgen.Noise as one continuing process (design
    % note 2.6, 3 and 4): one white Gaussian input, one FIR (the band filter
    % convolved with the calibration's equalizer, designed once at open),
    % overlap-save in the frequency domain with the last L-1 white samples as
    % the state, and one gain for the whole stream. There is no per-block
    % normalization, so the stream is stationary Gaussian noise and a block's
    % level is a property of the process, not of the draw.
    %
    % RANDOM NUMBERS. RandStream('Threefry4x64_20', Seed = seed, NormalTransform
    % = 'Inversion'); the white block j of segment s is the first BlockLength
    % values of Substream = s*2^28 + j + 1, so any block is a pure function of
    % (seed, s, j, BlockLength) and can be made again without running the
    % stream up to it. Segment 0 is a scratch segment (the preflight) that is
    % never delivered. The seed is drawn at open from a private shuffled
    % stream unless given; the global stream is neither read nor changed.
    %
    % START-UP. Every segment begins with P = ceil((L-1)/BlockLength) pre-roll
    % white blocks whose output is discarded, so the first delivered sample
    % has the full filter history and a resume needs no fade-in of its own.
    %
    % LEVEL. Two gains are computed (note 3.2) and LevelModel picks one:
    %   anchored    g_a = V0*LutRmsPerVolt/sigma_y, what a one-shot Noise does:
    %               level anchored to the tone LUT at ReferenceFrequency
    %   integrated  g_i = 1/sqrt(integral (4/Fs)|H(f)|^2/V_t(f)^2 df): the
    %               overall rms dB SPL across the passband, predicted from the
    %               calibration at every frequency
    % where sigma_y = norm(h) is the rms of the cascade's output for unit
    % white input and V_t(f) the tone LUT voltage for SoundLevel at f. Plan
    % records both predicted levels and LevelModelDifferenceDb =
    % 20*log10(g_i/g_a); the level is predicted from the calibration, never
    % measured.
    %
    % Created by StimType.open_block_generator; see stimgen.stream.BlockGenerator
    % for the interface and the options.

    properties (SetAccess = private)
        Seed        (1,1) uint32     % the stream's seed (given or drawn)
        Gain        (1,1) double     % g of the chosen LevelModel
        Cascade     (:,1) double     % the taps h: band filter convolved with the equalizer
        PreRollBlocks (1,1) double   % P
        Nfft        (1,1) double
    end

    properties (Access = private)
        stream_                     % RandStream; Substream is set before every draw
        H_          (:,1) double = zeros(0, 1)   % fft(h, nfft)
        hist_       (:,1) double = zeros(0, 1)   % last L-1 white samples of the open segment
        bandHash_   (1,1) string = ""
        eqHash_     (1,1) string = ""
    end

    methods
        function obj = NoiseGenerator(stim, varargin)
            obj = obj@stimgen.stream.BlockGenerator(stim, varargin{:});
            if ~strcmp(class(stim), 'stimgen.Noise')
                % AMnoise and AttackModNoise derive from Noise; streaming their
                % unmodulated parent would be the wrong stimulus.
                error('stimgen:stream:NotStreamable', ...
                    'NoiseGenerator streams a stimgen.Noise, not a %s.', class(stim));
            end
            if ~stim.has_default_spectrum()
                % The stream's cascade is the band filter and the equalizer.
                % A coloured, uniform or rippled noise streamed through it
                % would come out white and Gaussian, which is not what was
                % asked for.
                error('stimgen:stream:NotStreamable', ...
                    ['NoiseGenerator streams white Gaussian noise only. This noise has ' ...
                     'Spectrum = "%s", Distribution = "%s" and %d IRN iteration(s); set ' ...
                     'them back to white, gaussian and 0 to stream it.'], ...
                    stim.Spectrum, stim.Distribution, max(stim.IRNIterations));
            end
            o   = obj.opts_;
            fs  = obj.Fs;
            B   = obj.BlockLength;
            cal = stim.Calibration;
            % The stimulus's own choice of output filter: the equalizer, or
            % the shaped filter (stimgen.util.output_filter_view).
            C   = stimgen.util.output_filter_view(cal.CalibrationData, stim.OutputFilter);
            warnings = strings(1, 0);

            % --- the cascade: band taps, then the equalizer, once ------------
            b = double(stim.band_filter_taps());
            b = b(:);
            beq = 1;
            hasEq = isfield(C, 'filter') && ~isempty(C.filter);
            filterRate = struct('DesignRate', NaN, 'RunRate', fs, 'Ratio', NaN, 'Mismatch', false);
            if hasEq
                Hd = C.filter;
                if ~isfir(Hd)
                    error('stimgen:stream:EqualizerNotFir', ...
                        'The calibration''s equalization filter is not FIR, so it cannot join the cascade.');
                end
                beq = double(tf(Hd));          % copied: a later change to the calibration cannot reach the stream
                beq = beq(:);
                filterRate.DesignRate = stimgen.stream.NoiseGenerator.design_rate(C);
                filterRate.Ratio = fs / filterRate.DesignRate;
                try
                    stimgen.util.assert_filter_rate(C, fs);
                catch ME
                    if ~strcmp(ME.identifier, 'stimgen:util:filterRateMismatch')
                        rethrow(ME);
                    end
                    filterRate.Mismatch = true;
                    if ~o.AllowFilterRateMismatch
                        error('stimgen:stream:FilterRateMismatch', '%s', ME.message);
                    end
                    warnings(end + 1) = "Equalizer used as stored at a rate it was not designed for " + ...
                        sprintf('(designed at %.4f Hz, running at %.4f Hz): ', filterRate.DesignRate, fs) + ...
                        "the predicted level and spectrum are unreliable.";
                end
            end
            h = conv(b, beq);
            L = numel(h);
            if L > o.MaxCascadeLength
                error('stimgen:stream:GeneratorTooSlow', ...
                    'The filter cascade has %d taps; the limit is %d (MaxCascadeLength).', ...
                    L, o.MaxCascadeLength);
            end
            sigmaY = norm(h);
            obj.Cascade       = h;
            obj.PreRollBlocks = ceil((L - 1) / B);
            obj.Nfft          = 2 ^ nextpow2(B + L - 1);
            obj.H_            = fft(h, obj.Nfft);
            obj.bandHash_     = sha256_hex_(b);
            if hasEq, obj.eqHash_ = sha256_hex_(beq); end

            % --- validation 1 and 2: sigma_y against Parseval, band power ----
            Nf = 2 ^ nextpow2(max(8 * L, 2 ^ 15));
            nb = Nf / 2 + 1;
            f  = (0:Nf / 2).' * (fs / Nf);
            w  = ones(nb, 1) * (fs / Nf);        % trapezoid weights times df
            w([1 end]) = w([1 end]) / 2;
            P2 = abs(fft(h, Nf)); P2 = P2(1:nb) .^ 2;
            sigmaParseval = sqrt((2 / fs) * sum(w .* P2));
            relDiff = abs(sigmaParseval - sigmaY) / sigmaY;
            if relDiff > 1e-6
                error('stimgen:stream:GainValidationFailed', ...
                    ['sigma_y from the taps (%.9g) and from the Parseval integral (%.9g) differ ' ...
                     'by %.2g: the cascade design or its indexing is wrong.'], ...
                    sigmaY, sigmaParseval, relDiff);
            end
            hp = double(stimgen.stream.BlockGenerator.active_value(stim, 'HighPass'));
            lp = double(stimgen.stream.BlockGenerator.active_value(stim, 'LowPass'));
            bandRatio = NaN;
            inBand = f >= hp & f <= lp;
            eqMag = abs(fft(beq, Nf)); eqMag = eqMag(1:nb);
            if ~hasEq || (max(eqMag(inBand)) / min(eqMag(inBand)) < 10 ^ (0.5 / 20))
                gainEq = mean(eqMag(inBand));
                bandRatio = sigmaY ^ 2 / (gainEq ^ 2 * (lp - hp) / (fs / 2));
            end
            beff = (sum(P2) ^ 2 / sum(P2 .^ 2)) * (fs / 2) / nb;    % noise-equivalent bandwidth, Hz

            % --- the LUT span ------------------------------------------------
            span = lut_span_(cal);
            refF = cal.ReferenceFrequency;
            inSpan = f >= span(1) & f <= span(2);
            fracOut = sum(w .* P2 .* ~inSpan) / sum(w .* P2);
            if ~o.AllowLutExtrapolation
                if refF < span(1) || refF > span(2)
                    error('stimgen:stream:LutExtrapolation', ...
                        ['ReferenceFrequency %g Hz lies outside the calibration''s measured %g-%g Hz, ' ...
                         'so the anchored level is extrapolated. Open with AllowLutExtrapolation = true to accept it.'], ...
                        refF, span(1), span(2));
                end
                if fracOut > 1e-3
                    error('stimgen:stream:LutExtrapolation', ...
                        ['%.2g of the noise power lies outside the calibration''s measured %g-%g Hz, ' ...
                         'so the integrated level is extrapolated. Narrow the band, calibrate wider, or ' ...
                         'open with AllowLutExtrapolation = true.'], fracOut, span(1), span(2));
                end
            end
            if fracOut > 1e-3 || refF < span(1) || refF > span(2)
                warnings(end + 1) = sprintf(['Calibration extrapolated: %.2g of the noise power (and/or the ' ...
                    'reference frequency) lies outside the measured %g-%g Hz.'], fracOut, span(1), span(2));
            end

            % --- the two gains ------------------------------------------------
            % The integral covers the measured span (everything above DC when
            % extrapolation was accepted); outside it V_t is not known.
            use = inSpan;
            if o.AllowLutExtrapolation, use = f > 0; end
            Vt = cal.compute_adjusted_voltage("tone", f(use), obj.level_);
            if ~all(Vt > 0)
                error('stimgen:stream:LutExtrapolation', ...
                    'The extrapolated calibration voltage is not positive over the band.');
            end
            Vt = Vt(:);
            integral = (4 / fs) * sum(w(use) .* P2(use) ./ Vt .^ 2);
            gInt = 1 / sqrt(integral);
            V0   = cal.compute_adjusted_voltage("filter", NaN, obj.level_);
            gAnc = V0 * stimgen.calibration.Engine.LutRmsPerVolt / sigmaY;
            if o.LevelModel == "anchored", g = gAnc; else, g = gInt; end
            obj.Gain = g;

            vrms  = g * sigmaY;
            vpeak = obj.Limits.CrestMargin * vrms;
            obj.check_headroom_(vrms, vpeak);

            % --- random stream ------------------------------------------------
            if isempty(o.Seed), obj.Seed = private_seed_(); else, obj.Seed = o.Seed; end
            obj.stream_ = RandStream('Threefry4x64_20', 'Seed', double(obj.Seed), ...
                'NormalTransform', 'Inversion');

            % --- generator speed (note 2.6 step 3) ---------------------------
            if o.SpeedCheck
                nBench = 20;
                hist = obj.roll_(0, 0);
                t0 = tic;
                for k = 0:nBench - 1
                    [~, hist] = obj.advance_(0, obj.PreRollBlocks + k, hist);
                end
                perBlock = toc(t0) / nBench;
                if perBlock > 0.25 * B / fs
                    error('stimgen:stream:GeneratorTooSlow', ...
                        ['A block takes %.1f ms to generate against a duration of %.1f ms ' ...
                         '(limit 25 %%): the cascade of %d taps is too long to stream in MATLAB.'], ...
                        1e3 * perBlock, 1e3 * B / fs, L);
                end
            end

            % --- validation 3 and 4: preflight on the scratch segment --------
            preflight = [];
            if o.PreflightSeconds > 0
                preflight = obj.run_preflight_(o.PreflightSeconds, g, sigmaY, beff);
                if preflight.PeakOverRms > obj.Limits.CrestMargin
                    warnings(end + 1) = sprintf(['The %g s preflight peaked at %.2f times its rms, ' ...
                        'above the crest margin %g: expect clipped samples.'], ...
                        preflight.Seconds, preflight.PeakOverRms, obj.Limits.CrestMargin);
                end
            end

            obj.Plan = obj.make_plan_(struct( ...
                'LevelModel', o.LevelModel, ...
                'LevelBasis', "predicted:" + o.LevelModel, ...
                'Gain', g, ...
                'SigmaY', sigmaY, ...
                'VrmsOut', vrms, ...
                'VpeakRequired', vpeak, ...
                'PredictedSplAnchored', obj.level_ + 20 * log10(g / gAnc), ...
                'PredictedSplIntegrated', obj.level_ + 20 * log10(g / gInt), ...
                'LevelModelDifferenceDb', 20 * log10(gInt / gAnc), ...
                'ExpectedClippedPerHour', fs * 3600 * erfc(obj.VoltageLimit / vrms / sqrt(2)), ...
                'FilterRate', filterRate, ...
                'LutSpan', span, ...
                'LutExtrapolatedFraction', fracOut, ...
                'Validation', struct('SigmaYTaps', sigmaY, 'SigmaYParseval', sigmaParseval, ...
                    'ParsevalRelDiff', relDiff, 'BandPowerRatio', bandRatio, ...
                    'NoiseBandwidthHz', beff, 'GainAnchored', gAnc, 'GainIntegrated', gInt, ...
                    'Preflight', preflight), ...
                'Warnings', warnings, ...
                'CascadeLength', L, ...
                'CascadeHash', sha256_hex_(h), ...
                'Nfft', obj.Nfft));
        end
    end

    methods (Access = protected)
        function seg = prepare_segment_(obj, seg, ~)
            % Pre-roll: the white blocks before the first delivered one fill
            % the history, so sample 0 of the segment has a full filter.
            obj.hist_ = obj.roll_(seg.Index, 0);
        end

        function y = stream_block_(obj, seg, m, n)
            [y, obj.hist_] = obj.advance_(seg.Index, obj.PreRollBlocks + m, obj.hist_);
            y = obj.Gain * y(1:n);
        end

        function y = random_block_(obj, seg, m, n)
            hist = obj.roll_(seg.Index, m);
            y = obj.advance_(seg.Index, obj.PreRollBlocks + m, hist);
            y = obj.Gain * y(1:n);
        end

        function [genRec, rngRec] = record_parts_(obj)
            % From the plan once the generator is closed: release_ empties
            % Cascade, and the record then said the filter had 0 taps.
            L = numel(obj.Cascade);
            try
                if L == 0 && obj.Plan.CascadeLength > 0
                    L = obj.Plan.CascadeLength;
                end
            catch
            end
            genRec = struct('Nfft', obj.Nfft, 'CascadeLength', L, ...
                'CascadeHash', obj.Plan.CascadeHash, 'BandTapsHash', obj.bandHash_, ...
                'EqTapsHash', obj.eqHash_, 'Gain', obj.Gain, 'Amplitude', []);
            rngRec = struct('Algorithm', "Threefry4x64_20", 'Seed', obj.Seed, ...
                'NormalTransform', "Inversion", 'SubstreamRule', "s*2^28+j+1", ...
                'PreRollBlocks', obj.PreRollBlocks);
        end

        function release_(obj)
            obj.hist_   = zeros(0, 1);
            obj.H_      = zeros(0, 1);
            obj.Cascade = zeros(0, 1);
            obj.stream_ = [];
        end

        function n = state_bytes_(obj)
            n = 8 * numel(obj.hist_) + 16 * numel(obj.H_) + 8 * numel(obj.Cascade);
        end

        function x = white_(obj, s, j)
            % White block j of segment s: unit-variance Gaussian, BlockLength
            % samples, a function of (seed, s, j) alone.
            if j > obj.MaxBlocksPerSegment
                error('stimgen:stream:SegmentTooLong', ...
                    'A segment has room for %d blocks.', obj.MaxBlocksPerSegment);
            end
            obj.stream_.Substream = s * 2 ^ 28 + j + 1;
            x = randn(obj.stream_, obj.BlockLength, 1);
        end

        function hist = roll_(obj, s, j0)
            % The history before white block j0 + P: the last L-1 samples of
            % blocks j0 .. j0+P-1 (P*BlockLength >= L-1, so all are real).
            keep = numel(obj.Cascade) - 1;
            hist = zeros(keep, 1);
            for j = j0:j0 + obj.PreRollBlocks - 1
                hist = [hist; obj.white_(s, j)]; %#ok<AGROW>
                hist = hist(end - keep + 1:end);
            end
        end

        function [y, hist] = advance_(obj, s, j, hist)
            % Overlap-save of white block j of segment s: y is the
            % BlockLength valid output samples (row), hist the next history.
            L = numel(obj.Cascade);
            X = [hist; obj.white_(s, j)];
            Y = ifft(fft(X, obj.Nfft) .* obj.H_, 'symmetric');
            y = Y(L:L + obj.BlockLength - 1).';
            hist = X(end - L + 2:end);
        end

        function pf = run_preflight_(obj, seconds, g, sigmaY, beff)
            % Generate `seconds` of the process on scratch segment 0, apply g,
            % and compare the measured rms with g*sigma_y to four standard
            % deviations of the estimate (note 3.4 step 3).
            B = obj.BlockLength;
            nBlocks = ceil(seconds * obj.Fs / B);
            hist = obj.roll_(0, 0);
            s = zeros(1, 4); peak = 0;
            for m = 0:nBlocks - 1
                [y, hist] = obj.advance_(0, obj.PreRollBlocks + m, hist);
                y = g * y;
                s = s + [sum(y), sum(y .^ 2), sum(y .^ 3), sum(y .^ 4)];
                peak = max(peak, max(abs(y)));
            end
            N = nBlocks * B;
            T = N / obj.Fs;
            mu = s(1) / N;
            m2 = s(2) / N - mu ^ 2;
            m3 = s(3) / N - 3 * mu * s(2) / N + 2 * mu ^ 3;
            m4 = s(4) / N - 4 * mu * s(3) / N + 6 * mu ^ 2 * s(2) / N - 3 * mu ^ 4;
            measured = sqrt(s(2) / N);
            expected = g * sigmaY;
            tol = 4 / (2 * sqrt(beff * T));
            relErr = measured / expected - 1;
            pf = struct('Seconds', T, 'MeasuredRms', measured, 'ExpectedRms', expected, ...
                'RelativeError', relErr, 'ErrorDb', 20 * log10(measured / expected), ...
                'ToleranceRel', tol, 'Skewness', m3 / m2 ^ 1.5, 'Kurtosis', m4 / m2 ^ 2, ...
                'PeakOverRms', peak / measured, 'Peak', peak);
            if abs(relErr) > tol
                error('stimgen:stream:GainValidationFailed', ...
                    ['The %.3g s preflight measured rms %.6g V against g*sigma_y = %.6g V ' ...
                     '(%+.3f dB, tolerance %.3f dB): the gain does not deliver what the plan says.'], ...
                    T, measured, expected, pf.ErrorDb, 20 * log10(1 + tol));
            end
        end
    end

    methods (Static, Access = private)
        function fs = design_rate(C)
            % The rate the equalizer was designed for, as assert_filter_rate
            % reads it; NaN when the calibration records none.
            fs = NaN;
            if isfield(C, 'filterDesign') && isfield(C.filterDesign, 'sampleRate')
                v = double(C.filterDesign.sampleRate);
                if isscalar(v) && isfinite(v) && v > 0, fs = v; return; end
            end
            if ~C.filter.NormalizedFrequency && isfinite(C.filter.SampleRate) && C.filter.SampleRate > 0
                fs = double(C.filter.SampleRate);
            end
        end
    end
end
