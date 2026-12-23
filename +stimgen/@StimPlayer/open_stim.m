function open_stim(obj, stimObj, options)
% open_stim(obj, stimObj)
% open_stim(obj, stimObj, Name=name)
% Add an existing StimType object to the StimPlayer bank and select it.
%
% The player runs one sample rate for the whole bank, so an object built at
% another rate is set to the player's (and regenerated) as it is opened, the
% same as an item added from the type list or loaded from a bank. Left at its
% own rate it would be written to the hardware buffer as it stood and played
% at the wrong pitch and duration. The change is logged.
%
% Parameters:
%   stimObj - stimgen.StimType object to append to the bank.
%   Name=   - Optional display name for the new bank item.

arguments
    obj (1,1) stimgen.StimPlayer
    stimObj (1,:) stimgen.StimType
    options.Name (1,1) string = ""
end

sp = stimgen.StimPlay(stimObj);
if options.Name == ""
    if numel(stimObj) == 1
        name = string(stimObj.DisplayName);
        if name == ""
            className = string(class(stimObj));
            parts = split(className, ".");
            name = parts(end);
        end
    else
        className = string(class(stimObj(1)));
        parts = split(className, ".");
        shortName = parts(end);
        name = sprintf('%s vector (%d)', shortName, numel(stimObj));
    end
else
    name = options.Name;
end
sp.Name = name;
sp.SelectionType = "Serial";

builtAt = unique(arrayfun(@(s) double(s.Fs), stimObj));
if any(builtAt ~= obj.Fs)
    % The assignment regenerates under a property listener, where a failure
    % is a warning with a stack dump; the panel's own regeneration (below,
    % through the selection) reports it readably instead.
    warnState   = warning('off', 'MATLAB:callback:PropertyEventError');
    warnCleanup = onCleanup(@() warning(warnState));
    sp.Fs = obj.Fs;
    clear warnCleanup
    stimgen.util.vprintf(0, 1, ...
        'StimPlayer: "%s" was built at %s Hz and has been set to the player''s %.10g Hz.', ...
        char(name), strjoin(compose('%.10g', builtAt), ', '), obj.Fs);
end

obj.StimPlayObjs(end + 1, 1) = sp;
obj.mark_bank_dirty_;
obj.refresh_listbox_();
obj.refresh_combo_controls_;

if isfield(obj.handles, 'BankList') && isvalid(obj.handles.BankList)
    obj.handles.BankList.Value = numel(obj.StimPlayObjs);
    obj.on_bank_selection_changed(obj.handles.BankList, []);
end

stimgen.util.vprintf(2, 'StimPlayer: opened existing stimulus "%s"', char(name));
end
