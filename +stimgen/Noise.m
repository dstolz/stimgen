classdef Noise < stimgen.StimType

    % obj = stimgen.Noise(Name,Value,...)
    % Band-limited noise stimulus generator.
    %
    % Generates Gaussian noise filtered between HighPass and LowPass.
    % The waveform is optionally windowed/gated and calibrated.
    %
    % The band-pass is a linear-phase FIR designed from what the band edges
    % have to achieve rather than from a fixed length: each cutoff sits in the
    % middle of a transition band TransitionWidth wide, with at least
    % StopbandAttenuation dB of rejection outside it (Kaiser window, order
    % from kaiserord). HighPass and LowPass are therefore the -6 dB points,
    % and everything more than TransitionWidth/2 outside the band is down by
    % StopbandAttenuation. A fixed 40-tap filter, which this replaced, has a
    % transition several kHz wide at 97.7 kHz, so its band edges were
    % nominal: a 500 Hz high-pass left most of the energy below 500 Hz in
    % place.
    %
    % Edges that sharp need long filters (thousands of taps at a 500 Hz
    % edge), so the filter runs through fftfilt, and enough extra noise is
    % generated to discard the filter's start-up: every sample kept has a
    % full filter history, so the record does not fade in.
    %
    % WHAT KIND OF NOISE. By default the noise is white and Gaussian inside
    % its band, exactly as it always was. Three independent settings change
    % that, all applied to the noise before the band-pass:
    %
    %   Spectrum      "white" (flat), "pink" (-3 dB/octave), "brown"
    %                 (-6 dB/octave), "blue" (+3), "violet" (+6), or
    %                 "custom", which uses SpectralSlope in dB/octave. The
    %                 slope is of the power spectral density and holds
    %                 between HighPass and LowPass.
    %                 "ltass" is speech-shaped noise by the common
    %                 SIMPLIFIED long-term average speech spectrum: flat up
    %                 to 500 Hz and falling 9 dB/octave above it
    %                 (LtassCornerHz, LtassSlopeDbPerOctave). It is an
    %                 approximation, not a published third-octave table.
    %                 "table" follows SpectrumTable, frequency/level points
    %                 you supply (set_spectrum_table, load_spectrum_table):
    %                 the way to use a published LTASS or any other
    %                 measured spectrum exactly.
    %   Distribution  "gaussian" or "uniform": the amplitude distribution of
    %                 the samples drawn. Filtering pulls any distribution
    %                 back toward Gaussian, so this shows only for a wide
    %                 band and a white spectrum.
    %   IRN           iterated rippled noise, when IRNIterations > 0: the
    %                 noise is delayed by IRNDelay, scaled by IRNGain and
    %                 added back to itself, IRNIterations times (the
    %                 "add-same" network, transfer function
    %                 (1 + g*z^-d)^n). It has a pitch at 1/IRNDelay for a
    %                 positive gain and 1/(2*IRNDelay) for a negative one,
    %                 stronger with more iterations. The delay need not be a
    %                 whole number of samples.
    %
    % These shape the noise BEFORE calibration. With an equalizer (or shaped
    % filter) in the calibration, the spectrum stated here is therefore the
    % spectrum at the microphone; without one it is the drive spectrum, and
    % the speaker's own response is added to it. SoundLevel is the level of
    % the whole stimulus, as for every noise.

    properties (SetObservable,AbortSet)
        HighPass  (1,:) double {mustBeNonnegative,mustBeFinite} = 500; % Hz
        LowPass   (1,:) double {mustBeNonnegative,mustBeFinite} = 20000; % Hz

        % Full width (Hz) of the transition band centred on each cutoff.
        % 0 = automatic: a tenth of the narrowest of HighPass, the bandwidth
        % LowPass - HighPass, and the room above LowPass (Fs/2 - LowPass).
        TransitionWidth (1,1) double {mustBeNonnegative,mustBeFinite} = 0;

        % Minimum rejection (dB) outside the transition bands.
        StopbandAttenuation (1,1) double {mustBePositive,mustBeFinite} = 60;

        % 0 = design from TransitionWidth and StopbandAttenuation (default).
        % A positive order is used as given with a Hamming window at the two
        % cutoffs -- the design earlier versions used, at 40 -- so a saved
        % stimulus that names an order regenerates the filter it was made
        % with. Order + 1 taps either way.
        FilterOrder (1,1) double {mustBeNonnegative,mustBeInteger,mustBeFinite} = 0;

        % Spectral colour inside the band; see the class help.
        Spectrum (1,1) string {mustBeMember(Spectrum, ...
            ["white","pink","brown","blue","violet","custom","ltass","table"])} = "white"

        % The points Spectrum = "table" follows: Frequency (Hz, increasing)
        % and LevelDb (dB, relative; the spectrum level, i.e. the power
        % spectral density), joined by straight lines in dB against log
        % frequency and held at the end values beyond them. A scalar struct
        % rather than a matrix, because a numeric property with more than
        % one element is a variant axis. Set it with set_spectrum_table.
        SpectrumTable (1,1) struct = struct('Frequency', zeros(1, 0), 'LevelDb', zeros(1, 0))

        % Slope of the power spectral density in dB/octave, used when
        % Spectrum is "custom" (negative falls with frequency).
        SpectralSlope (1,:) double {mustBeFinite} = 0

        % Amplitude distribution of the samples drawn, before any filtering.
        Distribution (1,1) string {mustBeMember(Distribution, ["gaussian","uniform"])} = "gaussian"

        % Iterated rippled noise: 0 iterations is off.
        IRNIterations (1,:) double {mustBeNonnegative,mustBeInteger,mustBeFinite} = 0
        IRNDelay      (1,:) double {mustBePositive,mustBeFinite} = 0.004   % seconds
        IRNGain       (1,:) double {mustBeInRange(IRNGain, -1, 1)} = 1
    end

    % The filter the last waveform was made with. Written by update_signal;
    % not observable, so writing it cannot re-enter update_signal.
    properties (SetAccess = protected)
        FilterCoefficients (1,:) double = []  % FIR taps
        DesignedOrder      (1,1) double = NaN % numel(FilterCoefficients) - 1
        DesignedTransition (1,1) double = NaN % Hz; NaN for an explicit FilterOrder
    end

    properties (Access = private)
        filterKey_ (1,:) double = []   % [hp lp fs tw att order] the taps were designed for
    end

    % A RandStream to draw the noise from, or [] (default) for the global
    % stream. It exists so a caller that needs the SAME noise again -- the
    % seeded background loop, stimgen.util.background_source -- can have it
    % without reseeding or disturbing the global stream. Not observable
    % (assigning it must not regenerate), and NonCopyable: a copy() sharing
    % its source's stream would draw the next numbers, not the same ones.
    properties (Hidden, NonCopyable)
        RandomStream = []
    end

    properties (Constant)
        CalibrationType = "filter";
        Normalization   = "rms";
    end

    properties (Constant, Hidden)
        MaxFilterOrder = 2^20   % refuse a design that would not fit a sane FFT

        % The settings that say what kind of noise this is. One list, so the
        % classes built on Noise serialize and vary the same ones.
        SpectrumProperties = ["Spectrum","SpectralSlope","SpectrumTable","Distribution", ...
                              "IRNIterations","IRNDelay","IRNGain"]

        % The simplified long-term average speech spectrum "ltass" draws:
        % flat to the corner, then this slope. An approximation in common
        % use for speech-shaped noise, not a published table.
        LtassCornerHz = 500
        LtassSlopeDbPerOctave = -9

        % Slope in dB/octave of each named colour's power spectral density.
        ColourNames  = ["white","pink","brown","blue","violet"]
        ColourSlopes = [0, -1, -2, 1, 2] * 10 * log10(2)
    end

    methods

        function obj = Noise(varargin)
            % Defaults first, caller's pairs last, so a caller's value wins.
            obj = obj@stimgen.StimType( ...
                'DisplayName', 'Noise', ...
                'UserProperties', ["SoundLevel","Duration","WindowDuration","ApplyWindow", ...
                                   "HighPass","LowPass","TransitionWidth","StopbandAttenuation","FilterOrder", ...
                                   stimgen.Noise.SpectrumProperties], ...
                varargin{:});
        end

        function update_signal(obj)
            if ~obj.variantCycleActive_
                obj.call_update_signal_with_variant_cycle_();
                return
            end

            n = numel(obj.Time);
            highPass = double(obj.selected_value("HighPass"));
            lowPass  = double(obj.selected_value("LowPass"));

            b  = obj.design_band_filter_(highPass, lowPass, double(obj.selected_value("Fs")));
            nb = numel(b);

            % nb - 1 extra samples are the filter's start-up; dropping them
            % leaves n samples that all saw a full filter history. An IRN
            % network has a start-up of its own -- its longest path,
            % iterations x delay -- which is generated and dropped the same
            % way. With the default white Gaussian noise nothing below
            % differs from what this class always did, draw for draw.
            fs    = double(obj.selected_value("Fs"));
            shape = obj.spectral_shape_(true);
            pad   = ceil(shape.IRNIterations * shape.IRNDelay * fs);
            x = obj.draw_(n + nb - 1 + pad, shape.Distribution);
            if shape.Slope ~= 0 || shape.IRNIterations > 0 || shape.Curve ~= "none"
                x = stimgen.Noise.shape_noise(x, fs, shape, [highPass lowPass]);
            end
            y = fftfilt(b, x);
            obj.Signal = y(nb + pad:end).';

            obj.apply_normalization;

            obj.apply_calibration;

            obj.apply_gate;
        end

        function b = band_filter_taps(obj)
            % b = band_filter_taps(obj)
            % The band-pass taps update_signal would use for the active
            % HighPass, LowPass and Fs, through the same design and the same
            % cache (design_band_filter_), so a stream and a one-shot record
            % share one filter. Reads the active combination without
            % advancing the variant selection.
            b = obj.design_band_filter_(double(obj.active_value_("HighPass")), ...
                double(obj.active_value_("LowPass")), double(obj.Fs));
        end

        function tf = has_default_spectrum(obj)
            % tf = has_default_spectrum(obj)
            % True when the active combination is the white Gaussian noise
            % this class made before it had a Spectrum, a Distribution or
            % IRN: the only kind stimgen.stream.NoiseGenerator streams.
            s  = obj.spectral_shape_(false);
            tf = s.Slope == 0 && s.Curve == "none" && s.IRNIterations == 0 ...
                && s.Distribution == "gaussian";
        end

        function set_spectrum_table(obj, frequency, levelDb)
            % set_spectrum_table(obj, frequency, levelDb)
            % Give the points Spectrum = "table" follows, and select it.
            %
            % Parameters:
            %   frequency - Hz, at least two distinct positive values
            %   levelDb   - spectrum level (power spectral density) at each,
            %               in dB. Only differences matter: SoundLevel sets
            %               the level of the whole stimulus.
            %
            % A published table in third-octave BAND levels is not a spectrum
            % level: band levels of a flat spectrum rise 3 dB/octave, because
            % the bands widen. Subtract 10*log10(bandwidth) first --
            % stimgen.Noise.band_to_spectrum_level does it for third-octave
            % bands.
            frequency = double(frequency(:)).';
            levelDb   = double(levelDb(:)).';
            if numel(frequency) < 2 || numel(frequency) ~= numel(levelDb) ...
                    || ~all(isfinite(frequency)) || ~all(isfinite(levelDb)) || any(frequency <= 0)
                error('stimgen:Noise:BadSpectrumTable', ...
                    ['A spectrum table needs at least two points: positive, finite ' ...
                     'frequencies in Hz and one finite level in dB for each.']);
            end
            [frequency, order] = sort(frequency);
            if any(diff(frequency) <= 0)
                error('stimgen:Noise:BadSpectrumTable', ...
                    'The frequencies of a spectrum table must be distinct.');
            end
            % Held while both change, so the waveform is regenerated once.
            was = obj.hold_updates(true);
            obj.SpectrumTable = struct('Frequency', frequency, 'LevelDb', levelDb(order));
            obj.Spectrum = "table";
            obj.hold_updates(was);
            if ~was
                obj.update_signal();
            end
        end

        function load_spectrum_table(obj, ffn)
            % load_spectrum_table(obj)
            % load_spectrum_table(obj, ffn)
            % Read a spectrum table from a text file of two columns --
            % frequency in Hz, spectrum level in dB -- with or without a
            % header line, and select it (set_spectrum_table). With no file
            % named, a dialog asks. The panel's "Load Spectrum Table..."
            % button calls this.
            if nargin < 2 || isempty(ffn)
                [fn, pn] = uigetfile({'*.csv;*.txt', 'Two-column text (*.csv, *.txt)'}, ...
                    'Load Spectrum Table (Hz, dB)');
                if isequal(fn, 0)
                    return
                end
                ffn = fullfile(pn, fn);
            end
            data = readmatrix(ffn);
            data = data(all(isfinite(data(:, 1:min(2, end))), 2), :);
            if size(data, 2) < 2
                error('stimgen:Noise:BadSpectrumTable', ...
                    '"%s" does not hold two numeric columns (Hz, dB).', ffn);
            end
            obj.set_spectrum_table(data(:, 1), data(:, 2));
        end

        function rec = generation_record(obj)
            % rec = generation_record(obj)
            % The base record plus rec.Noise: the band and the kind of noise
            % the waveform in Signal was drawn as (the active combination's,
            % read without advancing the variant selection). Spectrum and
            % Distribution are not variant axes, so the base record alone
            % would not say whether a segment was white or pink.
            rec = generation_record@stimgen.StimType(obj);
            s = obj.spectral_shape_(false);
            rec.Noise = struct( ...
                'HighPass',         double(obj.active_value_("HighPass")), ...
                'LowPass',          double(obj.active_value_("LowPass")), ...
                'Spectrum',         string(obj.Spectrum), ...
                'SlopeDbPerOctave', s.Slope, ...
                'Curve',            s.Curve, ...
                'Table',            s.Table, ...
                'Distribution',     s.Distribution, ...
                'IRNIterations',    s.IRNIterations, ...
                'IRNDelay',         s.IRNDelay, ...
                'IRNGain',          s.IRNGain);
        end

        function gen = open_block_generator(obj, varargin)
            % gen = open_block_generator(obj, Name = Value, ...)
            % A stimgen.stream.NoiseGenerator: this noise as one continuing
            % process, block by block (see that class for the options).
            % AMnoise and AttackModNoise inherit this method but are
            % modulated, so only a plain Noise is streamable.
            if ~strcmp(class(obj), 'stimgen.Noise')
                gen = open_block_generator@stimgen.StimType(obj);
                return
            end
            gen = stimgen.stream.NoiseGenerator(obj, varargin{:});
        end

    end

    methods (Static, Hidden)

        function G = spectral_gain(f, shape, band)
            % G = stimgen.Noise.spectral_gain(f, shape, band)
            % Complex gain of the noise's colour and IRN network at
            % frequencies f (Hz). The one definition of both, read by Noise
            % (on an FFT grid) and ContinuousNoise (on its loop's bins).
            %
            % The colour is a power-law slope of shape.Slope dB/octave,
            % referenced to the band's geometric centre and held at its edge
            % values outside band = [lo hi]: outside the band there is only
            % stopband, and a slope continued down to the first FFT bin
            % would put tens of dB there for the band-pass to fight.
            %
            % The IRN network is (1 + g*exp(-j*2*pi*f*d))^n, the add-same
            % delay-and-add repeated n times. As a phase ramp the delay is
            % exact for any d, not only whole samples.
            %
            % "ltass" and "table" are curves rather than one slope
            % (shape.Curve), evaluated the same way: inside the band, and
            % held at the edge values outside it.
            fc = min(max(double(f), band(1)), band(2));
            G  = (fc ./ sqrt(band(1) * band(2))) .^ (shape.Slope / (20 * log10(2)));
            switch shape.Curve
                case "ltass"
                    dB = stimgen.Noise.LtassSlopeDbPerOctave .* ...
                        max(log2(fc ./ stimgen.Noise.LtassCornerHz), 0);
                    G = G .* 10 .^ (dB / 20);
                case "table"
                    t  = shape.Table;
                    x  = log2(t.Frequency);
                    dB = interp1(x, t.LevelDb, min(max(log2(fc), x(1)), x(end)), 'linear');
                    G = G .* 10 .^ ((dB - max(t.LevelDb)) / 20);
            end
            if shape.IRNIterations > 0
                G = G .* (1 + shape.IRNGain .* exp(-1i * 2 * pi * double(f) * shape.IRNDelay)) ...
                    .^ shape.IRNIterations;
            end
        end

        function y = shape_noise(x, fs, shape, band)
            % y = stimgen.Noise.shape_noise(x, fs, shape, band)
            % Apply spectral_gain to a record through its FFT.
            %
            % The transform makes the filtering circular. For the IRN
            % network, which is causal and iterations x delay long, only
            % that many samples at the start hear the end of the record;
            % update_signal generates that many extra and drops them. The
            % colour is a zero-phase gain, so it only redistributes noise
            % that was already stationary.
            x = double(x(:));
            N = numel(x);
            k = floor(N / 2);
            X = fft(x);
            f = (0:k).' * (fs / N);
            X(1:k + 1) = X(1:k + 1) .* stimgen.Noise.spectral_gain(f, shape, band);
            y = ifft(X, 'symmetric');
        end

        function levelDb = band_to_spectrum_level(centerHz, bandLevelDb)
            % levelDb = stimgen.Noise.band_to_spectrum_level(centerHz, bandLevelDb)
            % Third-octave band levels as spectrum levels, for a table that
            % is published in bands: each band level less 10*log10 of its
            % bandwidth, centre x (2^(1/6) - 2^(-1/6)).
            bw = double(centerHz) .* (2 ^ (1/6) - 2 ^ (-1/6));
            levelDb = double(bandLevelDb) - 10 * log10(bw);
        end
    end

    methods (Access = protected)

        function tf = is_inactive_property_(obj, propName)
            % tf = is_inactive_property_(obj, propName)
            % The rows propMeta hides are not variant axes either: a
            % SpectralSlope vector left under any Spectrum but "custom", or
            % an IRN delay or gain vector with no iteration, changes nothing
            % in the waveform and used to multiply the combinations.
            tf = is_inactive_property_@stimgen.StimType(obj, propName);
            if tf
                return
            end
            switch string(propName)
                case "SpectralSlope"
                    tf = ~any(string(obj.Spectrum) == "custom");
                case {"IRNDelay", "IRNGain"}
                    tf = ~any(obj.IRNIterations > 0);
            end
        end

        function s = spectral_shape_(obj, selecting)
            % s = spectral_shape_(obj, selecting)
            % The kind of noise as numbers: Slope (dB/octave), Distribution,
            % IRNIterations, IRNDelay (s), IRNGain. selecting = true reads
            % the combination being generated (inside update_signal);
            % false reads the active one without advancing the selection.
            if selecting
                val = @(name) double(obj.selected_value(name));
            else
                val = @(name) double(obj.active_value_(name));
            end
            curve = "none";
            table = struct('Frequency', zeros(1, 0), 'LevelDb', zeros(1, 0));
            switch obj.Spectrum
                case "custom"
                    slope = val("SpectralSlope");
                case "ltass"
                    slope = 0;
                    curve = "ltass";
                case "table"
                    slope = 0;
                    curve = "table";
                    table = obj.SpectrumTable;
                    if ~isfield(table, 'Frequency') || numel(table.Frequency) < 2
                        error('stimgen:Noise:NoSpectrumTable', ...
                            ['Spectrum is "table" but no table has been given. Use ' ...
                             'set_spectrum_table or load_spectrum_table (the panel''s Load ' ...
                             'Spectrum Table button), or choose another Spectrum.']);
                    end
                otherwise
                    slope = stimgen.Noise.ColourSlopes(stimgen.Noise.ColourNames == obj.Spectrum);
            end
            s = struct('Slope', slope, 'Curve', curve, 'Table', table, ...
                'Distribution', string(obj.Distribution), ...
                'IRNIterations', val("IRNIterations"), 'IRNDelay', val("IRNDelay"), ...
                'IRNGain', val("IRNGain"));
            if s.IRNIterations == 0 || s.IRNGain == 0
                s.IRNIterations = 0;     % no network: the delay and gain are moot
            end
        end

        function x = draw_(obj, n, distribution)
            % x = draw_(obj, n, distribution)
            % n unit-variance samples from RandomStream, or the global
            % stream when there is none.
            if distribution == "uniform"
                if isempty(obj.RandomStream)
                    u = rand(n, 1);
                else
                    u = rand(obj.RandomStream, n, 1);
                end
                x = (u - 0.5) .* sqrt(12);
            elseif isempty(obj.RandomStream)
                x = randn(n, 1);
            else
                x = randn(obj.RandomStream, n, 1);
            end
        end

        function b = design_band_filter_(obj, highPass, lowPass, fs)
            % b = design_band_filter_(obj, highPass, lowPass, fs)
            % FIR taps for the band, reused while nothing that shapes them
            % changes (a variant step on another axis regenerates the noise,
            % not the filter).
            nyq = fs / 2;
            if ~(highPass > 0)
                error('stimgen:Noise:InvalidBand', ...
                    'HighPass must be above 0 Hz (it is %g Hz).', highPass);
            end
            if lowPass <= highPass
                error('stimgen:Noise:InvalidBand', 'LowPass must be greater than HighPass.');
            end
            if lowPass >= nyq
                error('stimgen:Noise:InvalidBand', ...
                    'LowPass (%g Hz) must be below Fs/2 (%g Hz).', lowPass, nyq);
            end

            key = [highPass lowPass fs obj.TransitionWidth obj.StopbandAttenuation obj.FilterOrder];
            if isequal(key, obj.filterKey_) && ~isempty(obj.FilterCoefficients)
                b = obj.FilterCoefficients;
                return
            end

            if obj.FilterOrder > 0
                b  = fir1(obj.FilterOrder, [highPass lowPass] / nyq, 'bandpass');
                tw = NaN;
            else
                tw = obj.TransitionWidth;
                if tw == 0
                    tw = 0.1 * min([highPass, lowPass - highPass, nyq - lowPass]);
                end
                edges = [highPass - tw/2, highPass + tw/2, lowPass - tw/2, lowPass + tw/2];
                if edges(1) <= 0 || edges(4) >= nyq || edges(2) >= edges(3)
                    error('stimgen:Noise:InvalidTransition', ...
                        ['A %g Hz transition does not fit the %g-%g Hz band at Fs = %g Hz: ' ...
                         'it must be narrower than HighPass, the bandwidth and the room ' ...
                         'above LowPass (each times two at the edges). Use 0 for automatic.'], ...
                        tw, highPass, lowPass, fs);
                end
                % One dB of margin: kaiserord's order estimate can land a
                % fraction of a dB short of the attenuation it was asked for.
                dev = 10 ^ (-(obj.StopbandAttenuation + 1) / 20);
                [order, wn, beta, ftype] = kaiserord(edges, [0 1 0], [dev dev dev], fs);
                if order > obj.MaxFilterOrder
                    error('stimgen:Noise:FilterTooLong', ...
                        ['Band edges this sharp need a %d-tap filter. Widen ' ...
                         'TransitionWidth or lower StopbandAttenuation.'], order + 1);
                end
                b = fir1(order, wn, ftype, kaiser(order + 1, beta));
            end

            obj.FilterCoefficients = b;
            obj.DesignedOrder      = numel(b) - 1;
            obj.DesignedTransition = tw;
            obj.filterKey_         = key;
        end

        function m = propMeta(obj)
            % propMeta() - Display metadata for Noise GUI properties.
            m = struct();
            m.HighPass = struct('label', 'High Pass Fc (Hz)', 'format', '%.1f Hz', 'limits', [100 40000], ...
                'tooltip', stimgen.util.tooltip(obj, 'HighPass'));
            m.LowPass  = struct('label', 'Low Pass Fc (Hz)',  'format', '%.1f Hz', 'limits', [100 40000], ...
                'tooltip', stimgen.util.tooltip(obj, 'LowPass'));
            m.TransitionWidth = struct('label', 'Transition Width (Hz, 0 = auto)', ...
                'format', '%g', 'limits', [0 20000], ...
                'tooltip', stimgen.util.tooltip(obj, 'TransitionWidth'));
            m.StopbandAttenuation = struct('label', 'Stopband Attenuation (dB)', ...
                'format', '%g', 'limits', [10 150], ...
                'tooltip', stimgen.util.tooltip(obj, 'StopbandAttenuation'));
            m.FilterOrder = struct('label', 'Filter Order (0 = auto)', 'format', '%d', ...
                'limits', [0 2^20], ...
                'tooltip', stimgen.util.tooltip(obj, 'FilterOrder'));

            % The kind of noise. Rows that only apply to one choice appear
            % with it: the slope with "custom", the IRN delay and gain once
            % there is an iteration.
            m.Spectrum = struct('label', 'Spectrum', 'widget', 'dropdown', ...
                'items', {{'White (flat)', 'Pink (-3 dB/oct)', 'Brown (-6 dB/oct)', ...
                           'Blue (+3 dB/oct)', 'Violet (+6 dB/oct)', 'Custom slope', ...
                           'Speech-shaped (LTASS, simplified)', 'From table'}}, ...
                'itemsData', {{'white', 'pink', 'brown', 'blue', 'violet', 'custom', ...
                               'ltass', 'table'}}, ...
                'tooltip', stimgen.util.tooltip(obj, 'Spectrum'));
            % An action, not a property: the table is a struct, which no
            % widget edits. Always a row, whatever Spectrum is: choosing
            % "From table" with no table cannot be generated and is rolled
            % back, so a button that appeared only once "table" was selected
            % could never be reached. Loading a table selects "table" itself
            % (set_spectrum_table).
            m.LoadSpectrumTable = struct('widget', 'button', 'label', 'Spectrum Table', ...
                'text', sprintf('Load Spectrum Table... (%d points)', ...
                    numel(obj.SpectrumTable.Frequency)), ...
                'callback', 'load_spectrum_table', ...
                'tooltip', stimgen.util.tooltip(obj, 'LoadSpectrumTable'));
            if obj.Spectrum == "custom"
                m.SpectralSlope = struct('label', 'Spectral Slope (dB/octave)', 'format', '%g', ...
                    'limits', [-24 24], ...
                    'tooltip', stimgen.util.tooltip(obj, 'SpectralSlope'));
            end
            m.Distribution = struct('label', 'Amplitude Distribution', 'widget', 'dropdown', ...
                'items', {{'Gaussian', 'Uniform'}}, 'itemsData', {{'gaussian', 'uniform'}}, ...
                'tooltip', stimgen.util.tooltip(obj, 'Distribution'));
            m.IRNIterations = struct('label', 'IRN Iterations (0 = off)', 'format', '%d', ...
                'limits', [0 64], ...
                'tooltip', stimgen.util.tooltip(obj, 'IRNIterations'));
            if any(obj.IRNIterations > 0)
                m.IRNDelay = struct('label', 'IRN Delay (ms)', 'format', '%.3f ms', ...
                    'limits', [0.01 1000], 'scale', 1000, ...
                    'tooltip', stimgen.util.tooltip(obj, 'IRNDelay'));
                m.IRNGain = struct('label', 'IRN Gain (-1 to 1)', 'format', '%g', ...
                    'limits', [-1 1], ...
                    'tooltip', stimgen.util.tooltip(obj, 'IRNGain'));
            end
            m = stimgen.StimType.merge_prop_meta(m, propMeta@stimgen.StimType(obj));
        end
    end

end
