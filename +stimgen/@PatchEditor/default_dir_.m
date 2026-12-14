function d = default_dir_(obj)
% d = default_dir_(obj)
% Starting folder for the Save/Load file dialogs: this editor's current
% file, else the folder of the most recent patch on record that still
% exists, else a per-user fallback matching StimPlayer's DataPath default.

if strlength(obj.CurrentFile) > 0
    d = fileparts(char(obj.CurrentFile));
    return
end

recent = stimgen.util.recent_paths(obj.RecentGroup, obj.RecentList);
for k = 1:numel(recent)
    d = fileparts(recent{k});
    if isfolder(d)
        return
    end
end

d = fullfile('C:\Users', getenv('USERNAME'));
end
