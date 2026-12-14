classdef EngineEventData < event.EventData
    % stimgen.stream.EngineEventData
    %
    % The payload of every event of stimgen.stream.StreamEngine. A listener
    % reads evt.Data, a struct whose fields depend on the event:
    %
    %   StateChanged   From, To, Detail
    %   Gap            AtPlayedSamples, SilenceSamples, Count
    %   Clipping       NewClipped, TotalClipped
    %   LowLead        LeadSamples, MinLeadSamples
    %   HardwareLost   Reason, LastConfirmedPlayed, Confirmed
    %   Completed      ActiveSamples
    %
    % Every payload also carries State (the engine's state when the event
    % was raised) and Mono (the engine clock, seconds).
    %
    % See also: stimgen.stream.StreamEngine

    properties (SetAccess = immutable)
        Data (1,1) struct = struct()
    end

    methods
        function obj = EngineEventData(data)
            if nargin > 0
                obj.Data = data;
            end
        end
    end
end
