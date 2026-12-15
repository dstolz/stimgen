classdef ShapedFilterRig < SimRigAdapter
    % The simulated rig, counting what it is asked to play (not a test class).
    % ShapedFilterTest reads PlayCount and PeakPlayed to confirm a limit
    % refused a waveform before it reached the speaker; ClipAt makes the
    % returned recording saturate, for the clipping abort.
    properties
        PlayCount  (1,1) double = 0
        PeakPlayed (1,1) double = 0
        ClipAt     (1,1) double = Inf
    end

    methods
        function obj = ShapedFilterRig(varargin)
            obj@SimRigAdapter(varargin{:});
        end

        function response = play_and_record(obj, signal)
            obj.PlayCount  = obj.PlayCount + 1;
            obj.PeakPlayed = max(obj.PeakPlayed, max(abs(signal)));
            response = play_and_record@SimRigAdapter(obj, signal);
            if isfinite(obj.ClipAt)
                response = max(min(response, obj.ClipAt), -obj.ClipAt);
            end
        end
    end
end
