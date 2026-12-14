function stamp_measurement_(obj)
% stamp_measurement_(obj)
% Record where a measurement just committed to CalibrationData came from: the
% adapter's sample rate and the stimgen version running. Called at the three
% commit sites (tones, clicks, swept sine), beside CalibrationTimestamp, and
% not from save(), so re-saving an old calibration does not relabel it.
obj.MeasurementSampleRate = obj.Fs;
obj.MeasuredWith = stimgen.util.version_info();
end
