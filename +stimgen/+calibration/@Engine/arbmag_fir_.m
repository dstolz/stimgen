function [filt, gd, nPoints] = arbmag_fir_(obj, freqHz, amplitude, order, fs, method) %#ok<INUSL>
% [filt, gd, nPoints] = arbmag_fir_(obj, freqHz, amplitude, order, fs, method)
% Fit a linear-phase FIR to a magnitude specified on a frequency grid.
%
% The one arbitrary-magnitude design in this class: design_filter builds its
% equalizer through it and fit_shaped_filter its target-shape filter, so the
% two cannot come to differ in how a specification becomes taps.
%
% The grid is extended to DC and to Nyquist, holding the end value, wherever
% the caller's does not already reach them. Frequencies stay in Hz because
% SampleRate is supplied; normalizing them is what made designfilt reject the
% vector.
%
% Frequencies must be strictly increasing for both methods: designfilt
% rejects the duplicated band edges a direct firls call would accept, and
% builds the piecewise-linear target from consecutive points itself. Its "ls"
% solve is rank deficient by one for every Type I arbmagfir - on a four-point
% specification as readily as on a thousand-point one - and designfilt keeps
% that warning to itself, leaving the minimum-norm result this design wants.
%
% Parameters:
%   freqHz    - (N,1) strictly increasing frequencies in Hz, within [0, fs/2]
%   amplitude - (N,1) linear magnitude at each
%   order     - even filter order (taps - 1)
%   fs        - sample rate in Hz the taps will run at
%   method    - "freqsamp" | "ls"
%
% Returns:
%   filt    - digitalFilter
%   gd      - group delay in samples, rounded
%   nPoints - points in the specification after the DC/Nyquist extension
nyq  = fs / 2;
fAll = freqHz(:);
aAll = amplitude(:);
if fAll(1) > 0
    fAll = [0; fAll];
    aAll = [aAll(1); aAll];
end
if fAll(end) < nyq
    fAll = [fAll; nyq];
    aAll = [aAll; aAll(end)];
end

filt = designfilt('arbmagfir', ...
    'FilterOrder',  order, ...
    'Frequencies',  fAll, ...
    'Amplitudes',   aAll, ...
    'SampleRate',   fs, ...
    'DesignMethod', char(method));

gd = round(mean(grpdelay(filt)));
nPoints = numel(fAll);
end
