function interpret_gui(obj, src, event)
% interpret_gui(obj, src, event)
% Parse and apply a widget value-change event to the corresponding property.
% Numeric expression fields are evaluated via evaluate_property_expression_.
% Widget values are in display units (e.g. milliseconds for time properties)
% and are divided by the propMeta display scale before assignment.
% Invalid values are rejected and the widget is reverted to the prior value.
%
% An edit that changes WHICH rows propMeta returns (Background: None ->
% Noise brings four more) rebuilds the panel into its container, the same
% rebuild a 'button' action gets in create_gui. on_gui_changed can only
% retitle a widget that already exists; it cannot add or remove one.

%
% One edit is one generation. The assignment is made with regeneration held
% (hold_updates) and the waveform is then generated once, here. Assigned live,
% the property listener generated it and this method generated it again --
% two selections of the next variant per edit, the second outside the try,
% and the plot left showing the first. A value the stimulus cannot be
% generated from is rolled back, as StimPlayer's panel does: that failure
% only shows while generating, after the assignment has been committed.

metaBefore = fieldnames(obj.propMeta());
isNumExpr = isstruct(src.UserData) && isfield(src.UserData, 'isNumericExpression') && src.UserData.isNumericExpression;
scaleValue = stimgen.StimType.display_scale(obj.propMeta(), src.Tag);
hadOldValue = isprop(obj, src.Tag);
if hadOldValue
    oldValue = obj.(src.Tag);
end
wasHeld = obj.hold_updates(true);
try
    if isNumExpr
        % The expression context is also in display units, so the result
        % needs only a single conversion back to property units.
        value = obj.evaluate_property_expression_(src.Tag, char(string(event.Value))) / scaleValue;
    elseif isnumeric(event.Value)
        value = event.Value / scaleValue;
    elseif islogical(event.Value)
        value = event.Value;
    else
        % A dropdown/text widget's Value is always char, even when the
        % property it backs is a string scalar (e.g. Oscillator.Shape).
        % Assigning char directly would flip numel() from 1 to the string's
        % length, which get_selected_property_value_ would then
        % misinterpret as a vectorized/variant property.
        value = string(event.Value);
    end
    obj.(src.Tag) = value;
    obj.hold_updates(wasHeld);
    obj.on_gui_changed(src.Tag, event.Value);
    obj.call_update_signal_with_variant_cycle_();
catch ME
    % Back to the value that worked, still held so the restore does not
    % generate on its own, then one generation from it.
    obj.hold_updates(true);
    if hadOldValue
        try %#ok<TRYNC>
            obj.(src.Tag) = oldValue;
        end
    end
    obj.hold_updates(wasHeld);
    try %#ok<TRYNC>
        obj.on_gui_changed(src.Tag, obj.(src.Tag));
    end
    try %#ok<TRYNC>
        obj.call_update_signal_with_variant_cycle_();
    end
    revert_widget_(obj, src, event, scaleValue, isNumExpr);
    fig = ancestor(src, 'matlab.ui.Figure');
    if ~isempty(fig) && isvalid(fig)
        uialert(fig, ME.message, sprintf('Invalid value for %s', src.Tag));
    end
    return
end
if isNumExpr
    src.Value = stimgen.StimType.localFormatPropertyValue_(obj.(src.Tag) * scaleValue);
end
obj.refresh_plot_if_valid;

% Last, because it deletes src along with the rest of the grid.
if ~isequal(metaBefore, fieldnames(obj.propMeta()))
    g = src.Parent;
    if ~isempty(g) && isvalid(g)
        container = g.Parent;
        delete(g);
        if ~isempty(container) && isvalid(container)
            obj.create_gui(container);
        end
    end
end
end


function revert_widget_(obj, src, event, scaleValue, isNumExpr)
% revert_widget_(obj, src, event, scaleValue, isNumExpr)
% Restore a widget to the property's current value (in display units) after
% a rejected edit. The property itself is left untouched: the failed
% assignment never took effect.
currentValue = obj.(src.Tag);
if isNumExpr
    src.Value = stimgen.StimType.localFormatPropertyValue_(currentValue * scaleValue);
elseif isnumeric(currentValue) && isnumeric(event.Value)
    src.Value = currentValue * scaleValue;
elseif islogical(currentValue)
    src.Value = logical(currentValue);
elseif isstring(currentValue) || ischar(currentValue)
    src.Value = char(currentValue);
else
    src.Value = event.PreviousValue;
end
end
