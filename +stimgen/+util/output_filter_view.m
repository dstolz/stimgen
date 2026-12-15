function calData = output_filter_view(calData, which)
% calData = output_filter_view(calData, which)
% A calibration's data as seen by a stimulus that chose its output filter.
%
% A calibration can hold two FIRs for a filter-calibrated stimulus to play
% through: the equalizer Engine.design_filter makes (calData.filter), which
% flattens the response, and the shaped filter Engine.fit_shaped_filter fits
% (calData.shapedFilter), which makes the response follow a low-pass,
% high-pass or band-pass target. stimgen.StimType.OutputFilter says which.
%
% Every reader of the equalizer -- StimType.apply_calibration, SoundFile,
% Patch, ContinuousNoise, stimgen.util.background_source and
% stimgen.stream.NoiseGenerator -- passes the calibration data through here
% first and then reads filter, filterGrpDelay and filterDesign.sampleRate
% exactly as it always did. For "equalizer" the struct comes back untouched;
% for "shaped" those three are replaced by the shaped filter's, and
% filterSource says "shaped". Nothing else in the struct changes, so level
% lookups read the same tables either way: a stimulus is filtered,
% renormalized and scaled to the table voltage by one rule whichever filter
% it plays through, and SoundLevel is the level of the whole stimulus.
%
% Asking for a shaped filter the calibration does not hold is an error, not
% a fall back to the equalizer: a stimulus that silently played flat when it
% was asked to play shaped would be the wrong stimulus.
%
% Parameters:
%   calData - CalibrationData struct (Engine/StimCalibration)
%   which   - "equalizer" | "shaped"
%
% Returns:
%   calData - the struct to read filter, filterGrpDelay and filterDesign from
%
% See also: stimgen.calibration.Engine/fit_shaped_filter,
%           stimgen.util.assert_filter_rate, stimgen.util.filter_aligned
arguments
    calData (1,1) struct
    which   (1,1) string {mustBeMember(which, ["equalizer", "shaped"])} = "equalizer"
end
if which == "equalizer"
    return
end

if ~isfield(calData, 'shapedFilter') || isempty(calData.shapedFilter) ...
        || ~isstruct(calData.shapedFilter) || isempty(calData.shapedFilter.filter)
    error('stimgen:util:noShapedFilter', ...
        ['The stimulus is set to play through the shaped filter (OutputFilter = ' ...
         '"shaped"), but the calibration holds none. Fit one with the Filter ' ...
         'Shaper (Engine.fit_shaped_filter) and reload the calibration, or set ' ...
         'OutputFilter back to "equalizer".']);
end

sf = calData.shapedFilter;
calData.filter         = sf.filter;
calData.filterGrpDelay = round(double(sf.grpDelay));
calData.filterSource   = "shaped";
calData.filterDesign   = struct( ...
    'source',          "shaped", ...
    'numCoefficients', sf.design.numCoefficients, ...
    'frequencyRange',  sf.design.frequencyRange, ...
    'sampleRate',      sf.design.sampleRate, ...
    'target',          string(sf.targetText));
% A verification of the equalizer says nothing about this filter.
if isfield(calData, 'filterTest')
    calData = rmfield(calData, 'filterTest');
end
end
