function s = capture_(obj)
% s = capture_(obj)
% Snapshot the graph and every parameter value, for Revert.
%
% Edits apply to the patch immediately -- the preview would be useless
% otherwise -- so the undo story is a single restore point taken when the
% window opens.
%
% The base-class properties are part of it (StimType.CoreProperties, with
% ApplyCalibration, DisplayName and the calibration itself): Load replaces
% most of them, and a Revert that put back the graph and the node parameters
% but left the loaded file's gate, output filter or calibration in place
% would not be the patch the window opened on.

s = struct();
s.Graph      = obj.Patch.Graph;
s.OutputNode = obj.Patch.OutputNode;
s.Names      = string.empty(1,0);
s.Values     = {};

for name = obj.Patch.UserProperties
    if name == "Graph" || name == "OutputNode" || ~isprop(obj.Patch, char(name))
        continue
    end
    s.Names(end+1)  = name; %#ok<AGROW>
    s.Values{end+1} = obj.Patch.(char(name)); %#ok<AGROW>
end

% ApplyCalibration last, as fromStruct restores it: the calibration it
% switches on is in place by then.
s.CoreNames  = unique(["DisplayName", stimgen.StimType.CoreProperties, ...
    "ApplyCalibration"], 'stable');
s.CoreValues = cell(1, numel(s.CoreNames));
for k = 1:numel(s.CoreNames)
    s.CoreValues{k} = obj.Patch.(char(s.CoreNames(k)));
end
s.Calibration = obj.Patch.Calibration;   % the handle, not a copy
end
