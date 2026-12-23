function text = localFormatPropertyValue_(value)
% localFormatPropertyValue_(value)
% Format a numeric value for a GUI text edit field.
if isscalar(value)
    % %.10g: %g keeps six significant digits, which showed 97656.25 Hz as
    % 97656.3 and wrote that back when the field was committed.
    text = num2str(double(value), '%.10g');
else
    text = mat2str(double(value));
end
end
