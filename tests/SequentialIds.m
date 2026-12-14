classdef SequentialIds < handle
    % Deterministic ID generator: 00000001-0000-4000-8000-000000000000, ...
    properties (Access = private)
        N (1,1) double = 0
    end
    methods
        function id = next(obj)
            obj.N = obj.N + 1;
            id = string(sprintf('%08x-0000-4000-8000-000000000000', obj.N));
        end
    end
end
