classdef ShapedFilterRig < SimRigAdapter
    % The simulated rig, counting what it is asked to play (not a test class).
    % ShapedFilterTest reads PlayCount and PeakPlayed to confirm a limit
    % refused a waveform before it reached the speaker; ClipAt makes the
    % returned recording saturate, for the clipping abort. TiltDbPerOctave
    % changes the rig's response after TiltAfterPlays acquisitions, so the
    % filter designed from the first measurement is wrong for the rig it is
    % then measured on -- which is what makes a fit need its feedback loop.
    properties
        PlayCount  (1,1) double = 0
        PeakPlayed (1,1) double = 0
        ClipAt     (1,1) double = Inf
        TiltDbPerOctave (1,1) double = 0
        TiltAfterPlays  (1,1) double = 1
    end

    methods
        function obj = ShapedFilterRig(varargin)
            obj@SimRigAdapter(varargin{:});
        end

        function response = play_and_record(obj, signal)
            obj.PlayCount  = obj.PlayCount + 1;
            obj.PeakPlayed = max(obj.PeakPlayed, max(abs(signal)));
            response = play_and_record@SimRigAdapter(obj, signal);
            if obj.TiltDbPerOctave ~= 0 && obj.PlayCount > obj.TiltAfterPlays
                % A zero-phase spectral tilt about 2 kHz on the recording.
                n  = numel(response);
                fs = obj.sample_rate();
                f  = (0:n-1) * fs / n;
                f  = max(min(f, fs - f), 20);
                g  = 10 .^ (obj.TiltDbPerOctave .* log2(f / 2000) / 20);
                response = real(ifft(fft(response) .* g));
            end
            if isfinite(obj.ClipAt)
                response = max(min(response, obj.ClipAt), -obj.ClipAt);
            end
        end
    end
end
