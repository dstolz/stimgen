function tf = is_continuous(stimObj)
% tf = stimgen.StimPlayer.is_continuous(stimObj)
% True for a stimulus that owns its own gapless playback stream (see
% stimgen.continuous.Playable) rather than being triggered one shot at a
% time by the trial timer. A Run skips such bank items (select_next_idx,
% total_count_, update_buffer) and Play toggles their stream (play_preview).
tf = ~isempty(stimObj) && isa(stimObj, 'stimgen.continuous.Playable');
end
