function text = encode(m)
% text = stimgen.calibration.manifest.encode(m)
% A manifest struct as JSON text: pretty-printed with two-space indent,
% UTF-8, LF line endings, a trailing newline.
%
% jsonencode is not used because its PrettyPrint option is newer than
% stimgen's R2021a floor, and because it cannot be made to write a
% one-element array as an array. The mapping here is fixed:
%
%   scalar struct          object, fields in struct order
%   struct array, cell     array (a cell is how a one-element array is kept)
%   char row, string       string; a missing string is null
%   [] (any empty numeric) null            ("unknown", never "")
%   NaN, Inf               null
%   numeric vector         array; scalar a number
%   logical                true / false
%   datetime               ISO 8601 UTC string; NaT null
%
% Anything else is an error (unsupportedType).
%
% Returns:
%   text - (1,1) string
out = emit_(m, 0);
text = out + newline;
end


function s = emit_(x, depth)
ind  = repmat(' ', 1, 2 * depth);
ind1 = repmat(' ', 1, 2 * (depth + 1));
if isstruct(x)
    if isscalar(x)
        names = fieldnames(x);
        if isempty(names)
            s = "{}";
            return
        end
        items = strings(numel(names), 1);
        for k = 1:numel(names)
            items(k) = string(ind1) + quote_(names{k}) + ": " + emit_(x.(names{k}), depth + 1);
        end
        s = "{" + newline + join(items, "," + newline) + newline + string(ind) + "}";
    else
        s = emit_array_(num2cell(x(:).'), depth);
    end
elseif iscell(x)
    s = emit_array_(x(:).', depth);
elseif ischar(x)
    s = quote_(x);
elseif isstring(x)
    if isscalar(x)
        if ismissing(x)
            s = "null";
        else
            s = quote_(x);
        end
    else
        s = emit_array_(num2cell(x(:).'), depth);
    end
elseif islogical(x)
    if isscalar(x)
        s = lower(string(x));
    elseif isempty(x)
        s = "null";
    else
        s = emit_array_(num2cell(x(:).'), depth);
    end
elseif isnumeric(x)
    if isempty(x)
        s = "null";
    elseif isscalar(x)
        s = number_(x);
    elseif isvector(x)
        s = emit_array_(num2cell(x(:).'), depth);
    else
        rows = cell(1, size(x, 1));
        for r = 1:size(x, 1)
            rows{r} = x(r, :);
        end
        s = emit_array_(rows, depth);
    end
elseif isdatetime(x) && isscalar(x)
    iso = stimgen.calibration.manifest.iso_time(x);
    if iso == ""
        s = "null";
    else
        s = quote_(iso);
    end
else
    error('stimgen:calibration:manifest:unsupportedType', ...
        'A value of class %s cannot be written to the manifest.', class(x));
end
end


function s = emit_array_(c, depth)
if isempty(c)
    s = "[]";
    return
end
% Short arrays of scalars stay on one line: [500, 40000].
allScalar = all(cellfun(@(e) (isnumeric(e) || islogical(e)) && isscalar(e), c));
if allScalar && numel(c) <= 8
    items = strings(1, numel(c));
    for k = 1:numel(c)
        items(k) = emit_(c{k}, depth + 1);
    end
    s = "[" + join(items, ", ") + "]";
    return
end
ind  = repmat(' ', 1, 2 * depth);
ind1 = repmat(' ', 1, 2 * (depth + 1));
items = strings(numel(c), 1);
for k = 1:numel(c)
    items(k) = string(ind1) + emit_(c{k}, depth + 1);
end
s = "[" + newline + join(items, "," + newline) + newline + string(ind) + "]";
end


function s = number_(x)
x = double(x);
if ~isfinite(x)
    s = "null";
elseif x == round(x) && abs(x) < 1e15
    s = string(sprintf('%d', x));
else
    t = sprintf('%.15g', x);
    if str2double(t) ~= x
        t = sprintf('%.17g', x);
    end
    s = string(t);
end
end


function s = quote_(x)
% A JSON string literal, escaping quote, backslash and control characters.
c = char(x);
c = strrep(c, '\', '\\');
c = strrep(c, '"', '\"');
c = strrep(c, newline, '\n');
c = strrep(c, char(13), '\r');
c = strrep(c, char(9), '\t');
c = strrep(c, char(8), '\b');
c = strrep(c, char(12), '\f');
ctl = find(c < 32);
for k = numel(ctl):-1:1
    c = [c(1:ctl(k)-1) sprintf('\\u%04x', double(c(ctl(k)))) c(ctl(k)+1:end)]; %#ok<AGROW>
end
s = string(['"' c '"']);
end
