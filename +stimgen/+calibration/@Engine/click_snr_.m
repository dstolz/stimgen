function snrDb = click_snr_(~, excitation, response)
% snrDb = click_snr_(obj, excitation, response)
% How far a click's response stands above the noise of its own record, in dB.
%
% A click's level is read at its PEAK (measure_ "peak"), so what tells a
% measured click from a record of noise is the peak against the peak noise
% alone would have reached. That is what this returns:
%
%   20*log10( response peak / expected noise peak )
%
% The noise is read from the samples recorded before the click was played.
% Nothing of the response can be in them, whatever the rig's latency, and the
% sweep and the test both lead the click with silence (OnsetDelay) for the
% purpose. Its spread is the robust estimate click_latency_ uses, 1.4826 times
% the median absolute deviation, which a few samples of pre-ringing from a
% zero-phase AC-coupling filter do not move. Gaussian noise of that spread
% peaks, over a record of n samples, near spread*sqrt(2*ln(n)); the response
% peak is taken over the same n samples.
%
% So a record holding only noise scores about 0 dB, and MinSnrDb = 10 asks
% for a click whose peak is three times what the noise would have produced.
%
% This replaces estimate_noise_snr_ for clicks. With no tone frequency that
% function returns the 95th percentile of the record's spectrum minus its
% median, which is a measure of how peaked the SPECTRUM is: a clean broadband
% click scored a few dB, below the default floor, while its speaker's
% resonances could push it either way. Clean short clicks were dropped from
% the test_clicks verdict and never corrected by refine_clicks.
%
% Parameters:
%   excitation - (1,:) the waveform that was played; its first non-zero
%                sample marks the end of the silence the noise is read from
%   response   - (1,:) the recorded response (obj.ResponseSignal)
%
% Returns:
%   snrDb - scalar dB. NaN when there is no pre-click silence to read the
%           noise from, so the point is treated as unreliable rather than
%           given a figure nothing supports.

% Fewer pre-click samples than this is not an estimate of anything.
MIN_NOISE_SAMPLES = 16;

snrDb = nan;
if isempty(response) || isempty(excitation)
    return
end
excitation = excitation(:).';
response   = response(:).';

onset = find(excitation ~= 0, 1, 'first');
if isempty(onset)
    return
end
nPre = min(onset - 1, numel(response));
if nPre < MIN_NOISE_SAMPLES
    return
end

pre    = response(1:nPre);
base   = median(pre);
noiseV = 1.4826 * median(abs(pre - base));
peakV  = max(abs(response - base));

% eps keeps a noiseless (simulated, or sub-LSB) record finite: the callers
% test isfinite(snr), and an infinite SNR would read as an unreliable point.
noisePeakV = max(noiseV, eps) * sqrt(2 * log(numel(response)));
snrDb = 20 * log10(max(peakV, eps) / noisePeakV);
end
