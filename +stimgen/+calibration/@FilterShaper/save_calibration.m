function ffn = save_calibration(obj, ffn)
% ffn = save_calibration(obj)
% ffn = save_calibration(obj, ffn)
% Save the engine's calibration, the fitted filter included, to a .esgc.
%
% Parameters:
%   ffn - file to write. Omitted, Engine.save asks.
%
% Returns:
%   ffn - the path written, or '' when the dialog was cancelled
arguments
    obj
    ffn (1,:) char = ''
end
ffn = obj.Engine.save(ffn);
if ~isempty(ffn)
    obj.set_status_(sprintf('Calibration saved to "%s".', ffn), false);
end
end
