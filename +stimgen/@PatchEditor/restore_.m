function restore_(obj, s)
% restore_(obj, s)
% Apply a snapshot taken by capture_.
%
% Graph goes first, for the same reason it is first in UserProperties: it
% recreates the nodes, and therefore the dynamic properties, that the values
% are about to be written to.

obj.Patch.Graph      = s.Graph;
obj.Patch.OutputNode = s.OutputNode;

% The calibration before the properties that are generated against it.
% Reassigned only when it is a different object: assigning one drops the
% waveform (StimType.set.Calibration).
if isfield(s, 'Calibration') && ~(obj.Patch.Calibration == s.Calibration)
    obj.Patch.Calibration = s.Calibration;
end

if isfield(s, 'CoreNames')
    for k = 1:numel(s.CoreNames)
        name = char(s.CoreNames(k));
        if ~isequal(obj.Patch.(name), s.CoreValues{k})
            obj.Patch.(name) = s.CoreValues{k};
        end
    end
end

for k = 1:numel(s.Names)
    name = char(s.Names(k));
    if isprop(obj.Patch, name)
        obj.Patch.(name) = s.Values{k};
    end
end
end
