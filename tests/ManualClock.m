classdef ManualClock < handle
    % A monotonic clock a test moves by hand: clk = ManualClock; f = @() clk.now_();
    % then clk.advance(seconds). Used to inject time into StreamEngine and
    % SimulatedOutput without any real time passing.

    properties
        Time (1,1) double = 0
    end

    methods
        function t = now_(obj)
            t = obj.Time;
        end

        function advance(obj, seconds)
            obj.Time = obj.Time + seconds;
        end

        function f = handle_(obj)
            % f = handle_(obj)  A function handle returning the time.
            f = @() obj.Time;
        end
    end
end
