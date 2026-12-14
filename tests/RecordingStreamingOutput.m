classdef RecordingStreamingOutput < stimgen.stream.SimulatedOutput
    % A stimgen.stream.SimulatedOutput that writes down the order of the
    % calls made on it, for tests of the engine.
    %
    %   Calls        string row, one entry per call (the method name), in order
    %   GateCalls    struct array (Open, Ramp) of every gate() call
    %   ThrowOn      string row of method names that throw
    %                stimgen:stream:HardwareLost when called (stop included,
    %                although a real backend's stop never throws)
    %   AcceptLimit  most samples one write() accepts (default Inf): makes the
    %                ring look full so the writer's pending remainder is tested
    %   note(text)   puts text into Calls (a listener uses it to show where
    %                it ran relative to the calls)

    properties
        Calls (1,:) string = strings(1, 0)
        GateCalls (1,:) struct = struct('Open', {}, 'Ramp', {})
        ThrowOn (1,:) string = strings(1, 0)
        AcceptLimit (1,1) double = Inf
    end

    methods
        function obj = RecordingStreamingOutput(varargin)
            obj = obj@stimgen.stream.SimulatedOutput(varargin{:});
        end

        function note(obj, text)
            obj.Calls(end + 1) = string(text);
        end

        function info = open(obj, spec)
            obj.log_("open");
            info = open@stimgen.stream.SimulatedOutput(obj, spec);
        end

        function close(obj)
            obj.log_("close");
            close@stimgen.stream.SimulatedOutput(obj);
        end

        function arm(obj)
            obj.log_("arm");
            arm@stimgen.stream.SimulatedOutput(obj);
        end

        function start(obj)
            obj.log_("start");
            start@stimgen.stream.SimulatedOutput(obj);
        end

        function halt(obj)
            obj.log_("halt");
            halt@stimgen.stream.SimulatedOutput(obj);
        end

        function n = write(obj, y)
            obj.log_("write");
            if isfinite(obj.AcceptLimit)
                y = y(1:min(numel(y), obj.AcceptLimit));
            end
            n = write@stimgen.stream.SimulatedOutput(obj, y);
        end

        function gate(obj, open, rampSeconds)
            obj.log_("gate");
            if nargin < 3, rampSeconds = []; end
            obj.GateCalls(end + 1) = struct('Open', logical(open), 'Ramp', rampSeconds);
            gate@stimgen.stream.SimulatedOutput(obj, open, rampSeconds);
        end

        function confirmed = stop(obj)
            obj.log_("stop");
            confirmed = stop@stimgen.stream.SimulatedOutput(obj);
        end

        function s = status(obj)
            obj.log_("status");
            s = status@stimgen.stream.SimulatedOutput(obj);
        end

        function heartbeat(obj)
            obj.log_("heartbeat");
            heartbeat@stimgen.stream.SimulatedOutput(obj);
        end
    end

    methods (Access = private)
        function log_(obj, name)
            obj.Calls(end + 1) = name;
            if any(obj.ThrowOn == name)
                error('stimgen:stream:HardwareLost', 'Injected failure in %s.', name);
            end
        end
    end
end
