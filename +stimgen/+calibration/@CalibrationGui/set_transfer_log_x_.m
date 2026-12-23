function set_transfer_log_x_(obj, tf)
% Log or linear frequency on every frequency panel.
obj.Monitor.LogX = tf;
obj.sync_display_controls_();
% Not during a run: this redraw puts the committed tables on the panels,
% over the sweep being drawn. The setting is kept and the run's own redraw
% picks it up.
if obj.Busy_
    return
end
obj.redraw_transfer_panels_();
end
