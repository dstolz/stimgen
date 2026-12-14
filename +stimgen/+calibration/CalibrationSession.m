classdef CalibrationSession < handle
    % stimgen.calibration.CalibrationSession
    % One live measurement for one calibration record of a Batch. It owns an
    % Engine (reachable as Engine, for scripted measurement) and ends exactly
    % once: complete saves the .esgc, records it and moves the record to
    % MeasurementComplete; abandon marks it Failed. Either fires Finished.
    %
    % Created by Batch.start_calibration / repeat_calibration, never directly.
    % This version is headless; there is no window (open_gui raises
    % stimgen:calibration:CalibrationSession:guiNotAvailable).
    %
    %   sess = batch.start_calibration(locId, Adapter=adapter, Equipment=eq);
    %   lis  = addlistener(sess, 'Finished', @(~, e) disp(e.Outcome));
    %   sess.Engine.calibrate_reference();
    %   sess.Engine.calibrate_tones([1000 2000], 1);
    %   rec = sess.complete();
    %
    % See also: stimgen.calibration.Batch

    properties (SetAccess = private)
        Batch            % the stimgen.calibration.Batch (handle)
        CalibrationId (1,1) string
        LocationId    (1,1) string
        Engine                      % stimgen.calibration.Engine
        Operator      (1,1) string
        Status        (1,1) string = "active"   % "active" | "completed" | "abandoned"
        Result                      % the final CalibrationRecord once finished, else []
        % Microphone sensitivity carried over from an earlier record, V/Pa
        % (NaN when none was).
        CarriedMicSensitivity (1,1) double = NaN
    end

    properties
        % Draft equipment description (manifest field names; see
        % Batch.start_calibration). Edit freely until complete.
        Equipment
    end

    events
        Finished   % stimgen.calibration.FinishedEventData
    end

    methods (Access = {?stimgen.calibration.Batch})
        function obj = CalibrationSession(batch, calId, locId, engine, equipment, operator, carried)
            obj.Batch = batch;
            obj.CalibrationId = calId;
            obj.LocationId = locId;
            obj.Engine = engine;
            obj.Equipment = equipment;
            obj.Operator = operator;
            obj.CarriedMicSensitivity = carried;
            obj.Result = [];
        end
    end

    methods
        function rec = complete(obj, options)
            % rec = sess.complete(RequireEquipment=true)
            % Save the engine as the record's .esgc (through Engine.save, into
            % _partial, then moved), hash it, record it and move the record to
            % MeasurementComplete. With RequireEquipment (default) missing
            % required equipment fields are refused unless marked not
            % available. A failed attempt leaves the session active.
            arguments
                obj
                options.RequireEquipment (1,1) logical = true
            end
            obj.require_active_();
            rec = obj.Batch.complete_session_(obj, options.RequireEquipment);
            obj.finish_(rec, "completed", "completed");
        end

        function rec = abandon(obj, reason)
            % rec = sess.abandon(reason)
            % Give up: the record becomes Failed with the reason (required).
            arguments
                obj
                reason (1,1) string
            end
            obj.require_active_();
            rec = obj.Batch.abandon_session_(obj, reason);
            obj.finish_(rec, "abandoned", "abandoned");
        end

        function tf = wait(obj, timeoutSeconds)
            % tf = sess.wait(timeoutSeconds)
            % Block until the session has finished or the timeout passes;
            % true if it finished. Events are serviced while waiting.
            arguments
                obj
                timeoutSeconds (1,1) double = Inf
            end
            t0 = tic;
            while obj.Status == "active" && toc(t0) < timeoutSeconds
                drawnow;
                pause(0.02);
            end
            tf = obj.Status ~= "active";
        end

        function open_gui(~)
            % Not available in this version.
            error('stimgen:calibration:CalibrationSession:guiNotAvailable', ...
                ['The calibration window is not available for sessions in this version. ' ...
                 'Measure through sess.Engine and finish with sess.complete().']);
        end
    end

    methods (Access = private)
        function require_active_(obj)
            if obj.Status ~= "active"
                error('stimgen:calibration:Batch:badTransition', ...
                    'This session has already finished (%s).', obj.Status);
            end
        end

        function finish_(obj, rec, status, outcome)
            obj.Status = status;
            obj.Result = rec;
            notify(obj, 'Finished', stimgen.calibration.FinishedEventData(rec, outcome));
        end
    end
end
