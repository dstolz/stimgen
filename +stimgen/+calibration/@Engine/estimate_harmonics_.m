function [thdDb, h2Db, h3Db] = estimate_harmonics_(obj, y, fs, fundamentalFreq)
thdDb = nan;
h2Db = nan;
h3Db = nan;
if isempty(y) || fs <= 0 || ~isfinite(fundamentalFreq) || fundamentalFreq <= 0 || fundamentalFreq >= fs/2
    return
end

n = numel(y);
spec = obj.spectral_options();
[pxx, f] = periodogram(y, spec.taper(n, "flattop"), ...
    spec.transform_length(2^nextpow2(n)), fs, 'power');
pxx = max(pxx, eps);

% Every line is summed over the same width in Hz: a sixteenth of an octave of
% the fundamental, and never less than the window's main lobe (five cells of
% fs/n covers a flat top's). The band used to be a sixteenth of an octave of
% EACH line, which at 100-200 Hz was narrower than the fundamental's main
% lobe and wider for its harmonics, so H2 and H3 read up to 6 dB high.
halfHz = max(fundamentalFreq * (2^(1/16) - 1), 5 * fs / n);

p1 = local_band_power_(pxx, f, fundamentalFreq);
p2 = local_band_power_(pxx, f, 2 * fundamentalFreq);
p3 = local_band_power_(pxx, f, 3 * fundamentalFreq);

% A harmonic at or above Nyquist is not in the record. It is NaN, not a
% near-zero power that reads as a measured -150 dB; THD is over the harmonics
% that are there, and NaN when neither is.
if p1 > 0
    h2Db = 10 * log10(p2 / p1);
    h3Db = 10 * log10(p3 / p1);
    present = [p2 p3];
    present = present(isfinite(present));
    if ~isempty(present)
        thdDb = 10 * log10(sum(present) / p1);
    end
end

function p = local_band_power_(pxxIn, fIn, fc)
    if fc <= 0 || fc >= fs/2
        p = NaN;
        return
    end
    band = fIn >= fc - halfHz & fIn <= fc + halfHz;
    if ~any(band)
        [~, idx] = min((fIn - fc).^2);
        p = pxxIn(idx);
    else
        p = sum(pxxIn(band));
    end
end
end
