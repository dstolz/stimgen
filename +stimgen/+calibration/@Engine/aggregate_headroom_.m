function out = aggregate_headroom_(~, metricsArray)
% out = aggregate_headroom_(obj, metricsArray)
% Summarize estimate_headroom_ results over repeats and points: the WORST
% case of each -- largest peak, smallest margin, largest flat-top fraction --
% any() of the clipping flags, and the ceilings they were judged against.
%
% Worst case because that is the question headroom answers. These used to be
% means, and a sweep with one clipped point among fifty comfortable ones
% reported "CLIPPING LIKELY" beside a mean headroom of 14 dB.
out = stimgen.calibration.Engine.empty_headroom_();
if isempty(metricsArray)
    return
end

out.assumedFullScaleV = metricsArray(1).assumedFullScaleV;
out.assumedInputFullScaleV = metricsArray(1).assumedInputFullScaleV;
out.excitationPeakV = max([metricsArray.excitationPeakV], [], 'omitnan');
out.excitationHeadroomDb = min([metricsArray.excitationHeadroomDb], [], 'omitnan');
out.excitationClippingLikely = any([metricsArray.excitationClippingLikely]);
out.responsePeakV = max([metricsArray.responsePeakV], [], 'omitnan');
out.responseHeadroomDb = min([metricsArray.responseHeadroomDb], [], 'omitnan');
out.responseFlatTopFraction = max([metricsArray.responseFlatTopFraction], [], 'omitnan');
out.responseClippingLikely = any([metricsArray.responseClippingLikely]);
end
