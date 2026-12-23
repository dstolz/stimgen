function load_patch_(obj, ffn)
% load_patch_(obj)
% load_patch_(obj, ffn)
% Load a saved stimgen.Patch from a .spatch file and apply it to the patch
% being edited.
%
% The live obj.Patch handle is mutated in place rather than replaced by the
% loaded object: Patch.edit_graph (and any script driving the editor
% directly) opened this window on a handle it still holds, and only changes
% made in place are visible to it once the editor closes (see
% close_request_). Graph is assigned first so the dynamic parameter
% properties it creates exist before their values are copied over.
%
% Two things the file holds are NOT taken from it, because they describe
% where a patch is played rather than what it is:
%   - Fs. The patch being edited keeps its sample rate. It may be a bank
%     item, and the rate of a bank is the rate its hardware runs at; a file
%     saved at another rate used to move the item to that rate, where it
%     played at the wrong pitch and length with nothing to say so. A patch's
%     parameters are in Hz and seconds, so it is regenerated at the rate it
%     is edited at.
%   - Calibration, when the patch being edited already has one. A file saved
%     with no calibration used to strip the rig's from a bank item, which
%     then played uncalibrated under a calibrated label; one saved with
%     another rig's replaced it. The file's calibration is adopted only by a
%     patch that has none.

if nargin < 2 || isempty(ffn)
    [fn, pn] = uigetfile('*.spatch', 'Load Patch', obj.default_dir_());
    if isequal(fn, 0), return; end
    ffn = fullfile(pn, fn);
end
ffn = char(ffn);

try
    data = load(ffn, '-mat');
    if ~isfield(data, 'StimObj') || ~strcmp(char(data.StimObj.Class), 'stimgen.Patch')
        error('stimgen:PatchEditor:InvalidPatchFile', ...
            '"%s" does not contain a stimgen.Patch.', ffn);
    end

    loaded = stimgen.StimType.fromStruct(data.StimObj);

    p = obj.Patch;
    p.Graph      = loaded.Graph;
    p.OutputNode = loaded.OutputNode;

    kept = strings(1, 0);

    p.DisplayName = loaded.DisplayName;

    % Every base-class property a serialized stimulus carries, from the one
    % list toStruct and fromStruct share -- OutputFilter was missing from the
    % hand-written list this replaces -- except the sample rate.
    for name = stimgen.StimType.CoreProperties
        if name == "Fs", continue, end
        p.(char(name)) = loaded.(char(name));
    end
    if double(loaded.Fs) ~= double(p.Fs)
        kept(end+1) = sprintf('sample rate kept at %.10g Hz (file: %.10g Hz)', ...
            double(p.Fs), double(loaded.Fs));
    end

    if has_calibration_(p)
        if has_calibration_(loaded)
            kept(end+1) = "this patch's calibration kept (the file's was not loaded)";
        end
    else
        p.Calibration = loaded.Calibration;
    end
    p.ApplyCalibration = loaded.ApplyCalibration;

    for prop = loaded.UserProperties
        name = char(prop);
        if prop == "Graph" || prop == "OutputNode", continue, end
        if isprop(p, name) && isprop(loaded, name)
            p.(name) = loaded.(name);
        end
    end

    obj.CurrentFile = string(ffn);
    stimgen.util.recent_paths(obj.RecentGroup, obj.RecentList, "add", ffn);
    obj.refresh_recents_menu_();

    obj.selKind = ""; obj.selIdx = 0;
    stimgen.util.vprintf(1, 'PatchEditor: patch loaded from "%s"', ffn);
    statusText = "Loaded patch: " + string(ffn);
    if ~isempty(kept)
        statusText = statusText + "  (" + strjoin(kept, "; ") + ")";
        stimgen.util.vprintf(1, 'PatchEditor: %s', char(strjoin(kept, "; ")));
    end
    obj.set_status_(statusText, "info");
catch ME
    obj.set_status_(ME.message, "error");
end

obj.refresh_all_();
end


function tf = has_calibration_(p)
% True when the patch holds calibration data, by the test apply_calibration
% makes before it uses one.
C  = p.Calibration;
tf = isa(C, 'stimgen.StimCalibration') && ~isempty(C.CalibrationData);
end
