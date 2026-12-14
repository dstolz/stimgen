classdef OutputLimits
    % limits = stimgen.stream.OutputLimits(OutputVoltage = v, CrestMargin = c)
    % limits = stimgen.stream.OutputLimits(v, c)
    %
    % The two limits a stream is held to (design note 3.4): the largest
    % output voltage and the crest margin. Both are supplied per hardware
    % profile and neither has a default: stimgen holds no opinion about what
    % is safe for an animal or a speaker, so a limits object cannot be made
    % without saying both.
    %
    %   OutputVoltage  volts, or digital full scale for a sound card (> 0).
    %                  No sample leaves the generator beyond +-OutputVoltage.
    %   CrestMargin    peak over rms, a ratio (>= 1). A noise stream is
    %                  refused unless CrestMargin times its rms output fits
    %                  inside OutputVoltage.
    %
    % Immutable: a stream holds the limits it was opened with.

    properties (SetAccess = immutable)
        OutputVoltage   % (1,1) double > 0, validated by the constructor (no implicit default)
        CrestMargin     % (1,1) double >= 1, validated by the constructor
    end

    methods
        function obj = OutputLimits(varargin)
            if nargin == 2 && isnumeric(varargin{1}) && isnumeric(varargin{2})
                v = varargin{1};
                c = varargin{2};
            else
                if nargin ~= 4 || mod(nargin, 2) ~= 0 || ...
                        ~all(arrayfun(@(k) (ischar(varargin{k}) || isstring(varargin{k})), 1:2:nargin))
                    error('stimgen:stream:LimitsNotSupplied', ...
                        ['OutputLimits needs both OutputVoltage and CrestMargin; ' ...
                         'neither has a default.']);
                end
                names = string(varargin(1:2:end));
                if ~isequal(sort(names), ["CrestMargin", "OutputVoltage"])
                    error('stimgen:stream:LimitsNotSupplied', ...
                        ['OutputLimits needs both OutputVoltage and CrestMargin; ' ...
                         'neither has a default.']);
                end
                v = varargin{2 * find(names == "OutputVoltage")};
                c = varargin{2 * find(names == "CrestMargin")};
            end
            mustBeNumeric(v); mustBeNumeric(c);
            mustBeScalarOrEmpty(v); mustBeScalarOrEmpty(c);
            if isempty(v) || isempty(c)
                error('stimgen:stream:LimitsNotSupplied', ...
                    'OutputLimits needs both OutputVoltage and CrestMargin; neither has a default.');
            end
            mustBePositive(v); mustBeFinite(v);
            mustBeGreaterThanOrEqual(c, 1); mustBeFinite(c);
            obj.OutputVoltage = double(v);
            obj.CrestMargin   = double(c);
        end

        function v = effective_voltage(obj, fullScale)
            % v = effective_voltage(obj, fullScale)
            % The voltage no sample may reach: OutputVoltage, lowered to the
            % output's own full scale when it reports one (NaN = none), the
            % rule Engine.output_ceiling_ applies to calibration.
            if nargin < 2 || isnan(fullScale)
                v = obj.OutputVoltage;
            else
                v = min(obj.OutputVoltage, fullScale);
            end
        end
    end
end
