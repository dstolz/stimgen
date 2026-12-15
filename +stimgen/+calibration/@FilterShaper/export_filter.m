function ffn = export_filter(obj, ffn)
% ffn = export_filter(obj)
% ffn = export_filter(obj, ffn)
% Save the fitted filter to a .mat for loading into hardware or a script.
%
% The file holds:
%   coefficients - (1,N) double FIR taps
%   sampleRate   - rate in Hz the taps were fitted at, and must be run at
%   grpDelay     - group delay in samples
%   shapedFilter - the full fit record (target, limits, measured match)
%
% Parameters:
%   ffn - file to write. Omitted, a save dialog asks.
%
% Returns:
%   ffn - the path written, or '' when the dialog was cancelled
arguments
    obj
    ffn (1,:) char = ''
end
r = obj.Results;
if isempty(r) || isempty(r.filter)
    error('stimgen:calibration:FilterShaper:noFilter', ...
        'There is no fitted filter to export. Run fit first.');
end
if isempty(ffn)
    [fn, pn] = uiputfile({'*.mat', 'MATLAB data (*.mat)'}, 'Export Shaped Filter', ...
        'shaped_filter.mat');
    if isequal(fn, 0)
        ffn = '';
        return
    end
    ffn = fullfile(pn, fn);
end

s = struct( ...
    'coefficients', double(r.filter.Coefficients(:)).', ...
    'sampleRate',   r.design.sampleRate, ...
    'grpDelay',     r.grpDelay, ...
    'shapedFilter', r);
save(ffn, '-struct', 's');
obj.set_status_(sprintf('Filter exported: %d taps at %.10g Hz to "%s".', ...
    numel(s.coefficients), s.sampleRate, ffn), false);
end
