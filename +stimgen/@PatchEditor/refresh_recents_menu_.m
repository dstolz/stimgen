function refresh_recents_menu_(obj)
% refresh_recents_menu_(obj)
% Rebuild the Recents submenu from the list stimgen.util.recent_paths keeps:
% the patch files most recently saved or loaded, by any editor window. Called
% after every successful Save/Load, and once when the menu is first built.

if isempty(obj.fig) || ~isvalid(obj.fig) || ~isfield(obj.h, 'RecentsMenu')
    return
end

stimgen.util.recent_paths(obj.RecentGroup, obj.RecentList, "menu", ...
    obj.h.RecentsMenu, @(p) obj.load_patch_(p));
end
