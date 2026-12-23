function on_load_(obj)
% Busy first: the load would be refused anyway, and asking whether to
% discard the calibration before saying so is asking for nothing.
if obj.Busy_
    obj.set_status_(['Another operation is still running. Wait for it ' ...
        'to finish, or press Stop.'], true);
    return
end
if ~obj.confirm_discard_('loading another calibration')
    obj.set_status_('Load cancelled.', false);
    return
end
obj.with_busy_state_(@() obj.run_load_(''), 'Loading calibration file...');
end
