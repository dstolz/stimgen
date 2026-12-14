function n = total_count_(obj)
% n = total_count_() - Presentations a full run makes, summed over the bank.
% A continuous bank item (stimgen.StimPlayer.is_continuous) is not a trial
% and is never presented by a run, so its repetitions are not counted:
% counting them would leave every run reported as incomplete.
n = 0;
if ~isempty(obj.StimPlayObjs)
    isTrial = arrayfun(@(sp) ~stimgen.StimPlayer.is_continuous(sp.CurrentStimObj), ...
        obj.StimPlayObjs);
    n = sum(arrayfun(@(sp) sp.StimTotal, obj.StimPlayObjs(isTrial)));
end
end
