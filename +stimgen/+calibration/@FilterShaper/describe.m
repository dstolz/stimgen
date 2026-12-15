function s = describe(obj)
% s = describe(obj)
% describe(obj)
% The target, the settings and the last result in words. Prints to the
% command window when nothing takes the output.
%
% Returns:
%   s - (N,1) string
row = @(name, value) string(sprintf('%-20s %s', name, string(value)));

s = "Filter Shaper";
s(end+1,1) = row("  Target", obj.Target.describe());
if isempty(obj.Engine.Adapter)
    s(end+1,1) = row("  Hardware", "offline -- no adapter attached");
else
    s(end+1,1) = row("  Hardware", sprintf('%s at %.10g Hz', ...
        class(obj.Engine.Adapter), obj.Engine.Fs));
end

o = obj.FitOptions;
keys = fieldnames(o);
for k = 1:numel(keys)
    v = o.(keys{k});
    if isnumeric(v) || islogical(v)
        s(end+1,1) = row("  " + keys{k}, mat2str(double(v), 10)); %#ok<AGROW>
    end
end

s(end+1,1) = "";
if isempty(obj.Results)
    s(end+1,1) = "No measurement yet.";
else
    s = [s; stimgen.calibration.Engine.shaped_filter_report(obj.Results)];
end

if nargout == 0
    fprintf('%s\n', s);
    clear s
end
end
