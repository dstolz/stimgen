function set_status_(obj, messageText, isError)
% set_status_(obj, messageText, isError)
% Update the status line, when there is one.
h = obj.handles;
if ~isfield(h, 'StatusLabel') || isempty(h.StatusLabel) || ~isvalid(h.StatusLabel)
    return
end
h.StatusLabel.Text    = char(messageText);
h.StatusLabel.Tooltip = char(messageText);
if isError
    h.StatusLabel.FontColor = [0.75 0.15 0.15];
else
    h.StatusLabel.FontColor = [0.35 0.35 0.35];
end
drawnow limitrate
end
