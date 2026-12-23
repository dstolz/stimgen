classdef DriftingStreamingOutput < RecordingStreamingOutput
    % A RecordingStreamingOutput whose time moves on by DriftSamples after
    % every status read.
    %
    % The simulated output stands still between calls, so an engine tested on
    % it reads its counts and acts on them at one instant. A converter does
    % not wait: samples go out between the engine reading a status and, say,
    % closing the gate because of what it read. Setting DriftSamples puts
    % that interval back, so what the engine does with counts that have moved
    % on since it read them can be tested.

    properties
        DriftSamples (1,1) double {mustBeNonnegative, mustBeInteger} = 0
    end

    methods
        function obj = DriftingStreamingOutput(varargin)
            obj = obj@RecordingStreamingOutput(varargin{:});
        end

        function s = status(obj)
            s = status@RecordingStreamingOutput(obj);
            if obj.DriftSamples > 0
                obj.advance_samples(obj.DriftSamples);
            end
        end
    end
end
