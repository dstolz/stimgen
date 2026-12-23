classdef IdentityRigAdapter < SimRigAdapter
    % The simulated rig with a device identity, so describe_device has
    % something to say (a SimRigAdapter alone gives only the base answer).
    % Device and InputChannel are properties so that a test can attach the
    % same rig "through another input": IdentityRigAdapter('InputChannel', 2).
    properties
        Device       (1,1) string = "sim-device-0"
        InputChannel (1,1) double = 1
    end
    methods
        function obj = IdentityRigAdapter(varargin)
            obj@SimRigAdapter(varargin{:});
        end
        function d = describe_device(obj)
            d = describe_device@stimgen.calibration.HwAdapter(obj);
            d.Device = obj.Device;
            d.InputChannel = obj.InputChannel;
        end
    end
end
