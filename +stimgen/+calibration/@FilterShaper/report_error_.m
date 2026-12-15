function report_error_(obj, ME)
% report_error_(obj, ME)
% Show an error from a button press: a cancelled run as a plain status line,
% anything else in red with a dialog. Headless, it goes to the log.
if isequal(ME.identifier, 'stimgen:calibration:Engine:cancelled')
    obj.set_status_("Stopped. Nothing from the stopped run was stored.", false);
    return
end
stimgen.util.vprintf(0, 1, ME);
if isempty(obj.Figure) || ~isvalid(obj.Figure)
    return
end
obj.set_status_(string(ME.message), true);
% A host that ran the measurement (RunGuard) has already raised its own
% dialog for an engine error; one is enough.
fromHost = ~isempty(obj.RunGuard) && ...
    ~startsWith(string(ME.identifier), "stimgen:calibration:FilterShaper");
if ~fromHost
    uialert(obj.Figure, ME.message, 'Filter Shaper', 'Icon', 'error');
end
end
