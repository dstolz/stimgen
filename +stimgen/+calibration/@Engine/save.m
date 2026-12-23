function ffn = save(obj, ffn)
% obj.save()
% ffn = obj.save()
% obj.save(ffn)
% Save calibration to a .esgc file.
%
% Parameters:
%   ffn - full file path (char, optional); prompts if omitted
%
% Returns:
%   ffn - resolved file path; empty if the save dialog was cancelled
arguments
    obj
    ffn (1,:) char = ''
end
if ~obj.IsCalibrated
    error('stimgen:calibration:Engine:notCalibrated', ...
        'Nothing to save - calibration has not been run.');
end
if isempty(ffn)
    pn = getpref('StimCalibration', 'path', pwd);
    [fn, pn] = uiputfile( ...
        {'*.esgc','EPsych Stim Calibration (*.esgc)'}, ...
        'Save Calibration', pn);
    if isequal(fn, 0), return; end
    ffn = fullfile(pn, fn);
    setpref('StimCalibration', 'path', pn);
end
[~, ~, ext] = fileparts(ffn);
if ~strcmpi(ext, '.esgc')
    ffn = [ffn '.esgc'];
end

s = obj.to_struct();

% Written beside the target and moved over it, so the target is at every
% instant the old file or the complete new one. Saved straight over it, an
% interrupted write left neither.
[saveDir, saveName] = fileparts(ffn);
if isempty(saveDir), saveDir = pwd; end
partial = fullfile(saveDir, ['.' saveName '.partial.mat']);
try
    save(partial, '-struct', 's');
    stimgen.util.atomic_move(partial, ffn, Overwrite=true);
catch ME
    if isfile(partial)
        try, delete(partial); catch, end
    end
    rethrow(ME);
end
stimgen.util.vprintf(0, 'Saved calibration: "%s"', ffn);
end
