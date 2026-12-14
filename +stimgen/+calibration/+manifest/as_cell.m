function c = as_cell(x)
% c = stimgen.calibration.manifest.as_cell(x)
% An array-valued manifest field as a cell array, whatever jsondecode made of
% it: [] (an empty or null array) gives {}, a struct array one cell per
% element, a lone struct (a one-element array of objects) {x}, a cell stays,
% a string array one cell per string, a char row {x}.
if iscell(x)
    c = x(:).';
elseif isempty(x)
    c = {};
elseif isstruct(x)
    c = num2cell(x(:).');
elseif isstring(x)
    c = cellstr(x(:).');
elseif ischar(x)
    c = {x};
else
    c = num2cell(x(:).');
end
end
