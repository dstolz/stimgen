function set_show_voltage_(obj, tf)
% Right-hand drive-voltage axis on the transfer panel.
obj.Monitor.ShowVoltage = tf;
obj.sync_display_controls_();
% Not during a run: this redraw puts the committed tables on the panels,
% over the sweep being drawn. The setting is kept and the run's own redraw
% picks it up.
if obj.Busy_
    return
end
obj.redraw_transfer_panels_();
end
