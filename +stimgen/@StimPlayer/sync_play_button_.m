function sync_play_button_(obj)
% sync_play_button_() - Caption the Play button for the selected bank item.
% Play toggles the stream of a continuous stimulus (see play_preview), so
% the button reads "Stop" while the selected item is one that is streaming,
% and "Play" otherwise. Called when a stream is toggled and whenever the
% selection changes, so the caption never describes an item that is no
% longer the selected one.
h = obj.handles;
if ~isfield(h, 'PlayBtn') || isempty(h.PlayBtn) || ~isvalid(h.PlayBtn)
    return
end
caption = 'Play';
sp = obj.selected_or_current_spobj_();
if ~isempty(sp) && stimgen.StimPlayer.is_continuous(sp.CurrentStimObj) ...
        && sp.CurrentStimObj.IsRunning
    caption = 'Stop';
end
h.PlayBtn.Text = caption;
end
