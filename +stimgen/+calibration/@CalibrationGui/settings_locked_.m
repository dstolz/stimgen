function tf = settings_locked_(obj)
% tf = settings_locked_(obj)
% True, with the reason on the status line, while a measurement is running.
%
% The settings windows stay open and the Options menu stays live during a
% run, and the engine pumps the event queue between measurements, so their
% callbacks can arrive mid-sweep. Each writes the engine at once. A sweep
% that began with one excitation voltage, output ceiling, spectral window or
% AC coupling and finished with another is not one measurement, and nothing
% in the table it commits would say so. Every setting callback asks here
% first and, when refused, puts its controls back to what the engine holds.
tf = obj.Busy_;
if tf
    obj.set_status_(['Settings cannot be changed while a measurement is ' ...
        'running. Wait for it to finish, or press Stop.'], true);
end
end
