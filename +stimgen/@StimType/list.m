function c = list
% c = stimgen.StimType.list
% Enumerate available concrete stimgen stimulus class names.
%
% Candidates are the loose .m files in +stimgen/ and its @Class folders; a
% candidate is offered only if it is a concrete subclass of StimType that is
% not declared Hidden. Filtering on the class rather than on a list of names is
% what keeps the package's other classes (StimPlay, HardwareHost, LogSink,
% @StimPlayer, @StimInspector, ...) out of the stimulus dropdowns without
% anyone having to remember to add them to an exclusion list.
%
% A StimType subclass that must NOT be offered as a stimulus says so itself,
% with classdef (Hidden) -- see stimgen.CapturedSignal, a recording wearing the
% StimType interface. The attribute is not inherited, so StimType being Hidden
% hides none of its subclasses.
r = which('stimgen.StimType');
pth = fileparts(fileparts(r)); % up from @StimType to +stimgen

d = dir(fullfile(pth,'*.m'));
c = cellfun(@(a) a(1:end-2), {d.name}, 'uni', 0);

dd = dir(fullfile(pth,'@*'));
dd = dd([dd.isdir]);
c  = [c, cellfun(@(a) a(2:end), {dd.name}, 'uni', 0)];

base = ?stimgen.StimType;
keep = false(size(c));
for k = 1:numel(c)
    try
        mc = meta.class.fromName(['stimgen.' c{k}]);
        keep(k) = ~isempty(mc) && ~mc.Abstract && ~mc.Hidden && mc < base;
    catch
        keep(k) = false;    % not a class (a script or function): not a stimulus
    end
end
c = c(keep);
[~, order] = sort(lower(c));   % as a directory listing orders them, folders mixed in
c = c(order);
end
