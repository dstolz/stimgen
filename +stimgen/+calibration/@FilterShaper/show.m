function show(obj)
% show(obj)
% Raise the window, building it first if this object was created headless.
if isempty(obj.Figure) || ~isvalid(obj.Figure)
    obj.build_ui_();
    obj.refresh_ui_();
    obj.redraw_();
end
figure(obj.Figure);
end
