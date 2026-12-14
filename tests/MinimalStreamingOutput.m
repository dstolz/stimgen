classdef MinimalStreamingOutput < stimgen.stream.StreamingOutput
    % Not a test: the smallest possible stimgen.stream.StreamingOutput, a
    % subclass that implements only the abstract methods and nothing else,
    % so StreamingOutputTest can check the concrete defaults the base class
    % supplies (no capture, unknown full scale, empty mixer state).

    methods
        function info = open(~, ~)
            info = stimgen.stream.StreamingOutput.empty_info();
        end
        function close(~), end
        function arm(~), end
        function start(~), end
        function halt(~), end
        function n = write(~, y)
            n = numel(y);
        end
        function gate(~, ~, ~), end
        function confirmed = stop(~)
            confirmed = true;
        end
        function s = status(~)
            s = stimgen.stream.StreamingOutput.empty_status();
        end
        function heartbeat(~), end
    end
end
