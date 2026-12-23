function commit_notes_(obj)
% Push the notes text onto the engine, where save() will find it.
% Called on every edit and again before a save, because a click
% straight from the text area to a toolbar button need not have
% fired the edit callback first, and the note would then be left
% out of the file it was written for.
if isempty(obj.NotesArea) || ~isvalid(obj.NotesArea)
    return
end
v = obj.NotesArea.Value;
if isempty(v)
    txt = "";
else
    txt = join(string(v(:)), newline);
end
% A note that changed is an unsaved change. It was pushed to the engine and
% Dirty_ left alone, so notes typed after a save were dropped on close
% without the offer to save that every other change gets.
changed = ~isequal(string(obj.Engine.Notes), string(txt));
obj.Engine.set_configuration(Notes=txt);
if changed
    obj.Dirty_ = true;
end
end
