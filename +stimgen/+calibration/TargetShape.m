classdef TargetShape
    % stimgen.calibration.TargetShape
    % A target magnitude response, in dB against frequency in Hz.
    %
    % What stimgen.calibration.Engine.fit_shaped_filter is asked to make the
    % rig's acoustic output look like: a low-pass, high-pass or band-pass
    % shape stated by its corner frequencies and slope.
    %
    % A shape is RELATIVE. Only its form is fitted; the level a stimulus plays
    % at stays the business of the lookup tables. gain_db therefore reports
    % the shape referenced to 0 dB in its passband.
    %
    % The shapes use the Butterworth magnitude,
    %
    %   -10*log10(1 + (f/fc)^(2N)),   N = SlopeDbPerOctave / (20*log10(2))
    %
    % so a corner frequency is the -3 dB point and the skirt settles to the
    % stated slope. N need not be an integer: this is a magnitude to fit, not
    % a filter to realize. Every shape is bounded below by FloorDb, because a
    % target that falls without limit asks the fit for attenuation no
    % measurement can confirm.
    %
    % This is a value class with no hardware and no drawing in it.
    %
    % Usage:
    %   t = stimgen.calibration.TargetShape.lowpass(8000, 24);
    %   t = stimgen.calibration.TargetShape.highpass(500, 12);
    %   t = stimgen.calibration.TargetShape.bandpass([2000 16000], 48, FloorDb=-50);
    %   g = t.gain_db(logspace(2, 4.3, 200));
    %
    % See also: stimgen.calibration.Engine/fit_shaped_filter,
    %           stimgen.calibration.FilterShaper

    properties (Constant)
        % The shape names from_struct and the constructors accept.
        Types = ["lowpass", "highpass", "bandpass"]
    end

    properties (SetAccess = private)
        Type             (1,1) string = "lowpass"
        % Corner (-3 dB) frequencies in Hz: one for lowpass/highpass,
        % [lo hi] for bandpass.
        Corner           (1,:) double = 8000
        % Slope of each skirt, in dB per octave (positive).
        SlopeDbPerOctave (1,1) double = 24
        % Lowest value of the shape, in dB re its passband (negative).
        FloorDb          (1,1) double = -60
    end

    methods
        function g = gain_db(obj, f)
            % g = gain_db(obj, f)
            % The shape at frequencies f, in dB re its passband.
            %
            % The one evaluator: the fit, the plot and the stored record all
            % read the target through here.
            %
            % Parameters:
            %   f - double array of frequencies in Hz
            %
            % Returns:
            %   g - double array, same size as f, within [FloorDb, 0]
            arguments
                obj (1,1) stimgen.calibration.TargetShape
                f double
            end
            fp = max(double(f), realmin);
            N  = obj.SlopeDbPerOctave / (20 * log10(2));

            switch obj.Type
                case "lowpass"
                    g = lp_(fp, obj.Corner(1), N);
                case "highpass"
                    g = hp_(fp, obj.Corner(1), N);
                otherwise   % bandpass
                    g = hp_(fp, obj.Corner(1), N) + lp_(fp, obj.Corner(2), N);
            end
            g = max(g, obj.FloorDb);
        end

        function s = to_struct(obj)
            % s = to_struct(obj)
            % The shape as a plain struct, for storing beside a fit.
            s = struct( ...
                'Type',             obj.Type, ...
                'Corner',           obj.Corner, ...
                'SlopeDbPerOctave', obj.SlopeDbPerOctave, ...
                'FloorDb',          obj.FloorDb);
        end

        function txt = describe(obj)
            % txt = describe(obj)
            % The shape in one line of text.
            if obj.Type == "bandpass"
                txt = sprintf('bandpass %.10g to %.10g Hz, %.3g dB/octave', ...
                    obj.Corner(1), obj.Corner(2), obj.SlopeDbPerOctave);
            else
                txt = sprintf('%s at %.10g Hz, %.3g dB/octave', ...
                    obj.Type, obj.Corner(1), obj.SlopeDbPerOctave);
            end
            txt = string(txt);
        end
    end

    methods (Static)
        function obj = lowpass(corner, slopeDbPerOctave, options)
            % obj = stimgen.calibration.TargetShape.lowpass(corner)
            % obj = stimgen.calibration.TargetShape.lowpass(corner, slopeDbPerOctave, FloorDb=-60)
            arguments
                corner (1,1) double {mustBePositive, mustBeFinite}
                slopeDbPerOctave (1,1) double {mustBePositive, mustBeFinite} = 24
                options.FloorDb (1,1) double {mustBeNegative, mustBeFinite} = -60
            end
            obj = stimgen.calibration.TargetShape();
            obj.Type = "lowpass";
            obj.Corner = corner;
            obj.SlopeDbPerOctave = slopeDbPerOctave;
            obj.FloorDb = options.FloorDb;
        end

        function obj = highpass(corner, slopeDbPerOctave, options)
            % obj = stimgen.calibration.TargetShape.highpass(corner)
            % obj = stimgen.calibration.TargetShape.highpass(corner, slopeDbPerOctave, FloorDb=-60)
            arguments
                corner (1,1) double {mustBePositive, mustBeFinite}
                slopeDbPerOctave (1,1) double {mustBePositive, mustBeFinite} = 24
                options.FloorDb (1,1) double {mustBeNegative, mustBeFinite} = -60
            end
            obj = stimgen.calibration.TargetShape();
            obj.Type = "highpass";
            obj.Corner = corner;
            obj.SlopeDbPerOctave = slopeDbPerOctave;
            obj.FloorDb = options.FloorDb;
        end

        function obj = bandpass(corners, slopeDbPerOctave, options)
            % obj = stimgen.calibration.TargetShape.bandpass([lo hi])
            % obj = stimgen.calibration.TargetShape.bandpass([lo hi], slopeDbPerOctave, FloorDb=-60)
            arguments
                corners (1,2) double {mustBePositive, mustBeFinite}
                slopeDbPerOctave (1,1) double {mustBePositive, mustBeFinite} = 24
                options.FloorDb (1,1) double {mustBeNegative, mustBeFinite} = -60
            end
            corners = sort(double(corners));
            if corners(2) <= corners(1)
                error('stimgen:calibration:TargetShape:badCorners', ...
                    'The two corner frequencies of a bandpass must differ.');
            end
            obj = stimgen.calibration.TargetShape();
            obj.Type = "bandpass";
            obj.Corner = corners;
            obj.SlopeDbPerOctave = slopeDbPerOctave;
            obj.FloorDb = options.FloorDb;
        end

        function obj = from_struct(s)
            % obj = stimgen.calibration.TargetShape.from_struct(s)
            % Rebuild a shape from to_struct's output, through the same
            % constructors, so a stored shape is validated like a new one.
            arguments
                s (1,1) struct
            end
            type = string(s.Type);
            floorDb = -60;
            if isfield(s, 'FloorDb') && isscalar(s.FloorDb) && isfinite(s.FloorDb) && s.FloorDb < 0
                floorDb = double(s.FloorDb);
            end
            switch type
                case "lowpass"
                    obj = stimgen.calibration.TargetShape.lowpass( ...
                        s.Corner(1), s.SlopeDbPerOctave, FloorDb=floorDb);
                case "highpass"
                    obj = stimgen.calibration.TargetShape.highpass( ...
                        s.Corner(1), s.SlopeDbPerOctave, FloorDb=floorDb);
                case "bandpass"
                    obj = stimgen.calibration.TargetShape.bandpass( ...
                        s.Corner, s.SlopeDbPerOctave, FloorDb=floorDb);
                otherwise
                    error('stimgen:calibration:TargetShape:badType', ...
                        '"%s" is not a target shape type. Expected one of: %s.', ...
                        type, strjoin(stimgen.calibration.TargetShape.Types, ', '));
            end
        end
    end
end


% ------------------------------------------------------------------------ %
function g = lp_(f, fc, N)
% Butterworth low-pass magnitude in dB.
g = -10 * log10(1 + (f ./ fc) .^ (2 * N));
end

function g = hp_(f, fc, N)
% Butterworth high-pass magnitude in dB.
g = -10 * log10(1 + (fc ./ f) .^ (2 * N));
end
