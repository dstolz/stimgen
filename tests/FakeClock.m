classdef FakeClock < handle
    % Deterministic UTC clock: each call is one second after the last.
    properties (Access = private)
        T = datetime(2026, 12, 14, 10, 0, 0, 'TimeZone', 'UTC')
    end
    methods
        function t = now(obj)
            obj.T = obj.T + seconds(1);
            t = obj.T;
        end
    end
end
