function assert_below_nyquist_(obj, freqHz, what)
% assert_below_nyquist_(obj, freqHz, what)
% Refuse a frequency the sample rate cannot represent.
%
% A sinusoid at or above Fs/2 is not that sinusoid once sampled: the samples
% are those of its alias, so a 30 kHz tone at 48 kHz was an 18 kHz tone that
% the panel, the presentation log and the calibration lookup all called
% 30 kHz. Noise, TORC and DMR have always raised in the same case; the
% classes that synthesize from a frequency call this from update_signal.
%
% Signal is emptied before the error, for the reason apply_calibration's
% rate check does it: under a property listener the error becomes a
% warning, and the waveform left behind must not be one that plays.
%
% Parameters:
%   freqHz - frequency or frequencies the waveform has to contain (Hz)
%   what   - what that frequency is, for the message ("Frequency")
fs  = double(obj.Fs);
bad = freqHz(:) >= fs / 2;
if ~any(bad)
    return
end
f = freqHz(find(bad, 1));
obj.Signal = [];
error('stimgen:StimType:FrequencyAboveNyquist', ...
    ['%s (%.10g Hz) is at or above half the sample rate (%.10g Hz at Fs = %.10g Hz) ' ...
     'and cannot be generated: the samples would be those of its alias at %.10g Hz. ' ...
     'Lower it, or raise Fs.'], ...
    char(what), f, fs / 2, fs, abs(f - fs * round(f / fs)));
end
