classdef FinishedEventData < event.EventData
    % Payload of CalibrationSession's Finished event.
    properties (SetAccess = immutable)
        Record   % stimgen.calibration.CalibrationRecord as it stands after the session
        Outcome  % "completed" | "abandoned"
    end
    methods
        function obj = FinishedEventData(record, outcome)
            obj.Record = record;
            obj.Outcome = string(outcome);
        end
    end
end
