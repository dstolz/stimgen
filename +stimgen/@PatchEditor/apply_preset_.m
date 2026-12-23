function apply_preset_(obj, name)
% apply_preset_(obj, name)
% Replace the current graph with a named preset.
%
% The graph is taken from the preset, and with it the three settings a preset
% needs to be the stimulus it is named for: LevelReference, ApplyWindow and
% WindowFcn. Without them a noise preset stayed peak-normalized ("absmax") and
% played low by its crest factor, and the ClickTrain preset kept the patch's
% onset gate, which multiplies a click at t = 0 by zero. Duration, Sound
% Level, the window length and the calibration settings belong to the
% stimulus the user is editing and are left alone. What changed is said in
% the status line, and Revert puts it back.

obj.h.PresetDD.Value = 'Preset...';   % the dropdown is an action, not a state

if strcmp(name, 'Preset...')
    return
end

try
    src = stimgen.Patch.preset(name);

    obj.Patch.Graph      = src.Graph;
    obj.Patch.OutputNode = src.OutputNode;

    for prop = src.UserProperties
        p = char(prop);
        if prop == "Graph" || prop == "OutputNode", continue, end
        if isprop(src, p) && isprop(obj.Patch, p) && startsWith(prop, src.node_labels() + "_")
            obj.Patch.(p) = src.(p);
        end
    end

    changed = string.empty(1, 0);
    for prop = ["LevelReference", "ApplyWindow", "WindowFcn"]
        p = char(prop);
        if ~isequal(obj.Patch.(p), src.(p))
            obj.Patch.(p) = src.(p);
            changed(end+1) = sprintf('%s = %s', p, string(src.(p))); %#ok<AGROW>
        end
    end

    obj.selKind = ""; obj.selIdx = 0;
    msg = "Loaded preset """ + string(name) + """.";
    if ~isempty(changed)
        msg = msg + " The preset also set " + strjoin(changed, ", ") + ".";
    end
    obj.set_status_(msg, "info");
catch ME
    obj.set_status_(ME.message, "error");
end

obj.refresh_all_();
end
