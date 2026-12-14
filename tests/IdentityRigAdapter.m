classdef IdentityRigAdapter < SimRigAdapter
    % The simulated rig with a device identity, so describe_device has
    % something to say (a SimRigAdapter alone gives only the base answer).
    methods
        function obj = IdentityRigAdapter(varargin)
            obj@SimRigAdapter(varargin{:});
        end
        function d = describe_device(obj)
            d = describe_device@stimgen.calibration.HwAdapter(obj);
            d.Device = "sim-device-0";
            d.InputChannel = 1;
        end
    end
end
