function messageText = format_gui_error_message_(obj, ME, fallbackText)
% format_gui_error_message_() - Convert common errors into user-facing guidance.
arguments
    obj (1,1) stimgen.StimPlayer
    ME (1,1) MException
    fallbackText (1,1) string
end

if isempty(obj)
    messageText = fallbackText + newline + newline + string(ME.message);
    return
end

messageText = fallbackText + newline + newline + string(ME.message);

switch string(ME.identifier)
    case "stimgen:util:noShapedFilter"
        messageText = "This stimulus is set to play through the shaped filter (Output Filter), but the loaded calibration has none." + newline + newline + ...
            "Fit one in the Filter Shaper (calibration window, Tools menu), save and reload the calibration, or set Output Filter back to Equalizer.";
    case "StimPlayer:InvalidISI"
        messageText = "Enter either one positive ISI value in milliseconds, such as 1000, or a two-value range such as [500 1500].";
    case "stimgen:StimPlayer:SampleRateNotSupported"
        messageText = string(ME.message) + newline + newline + ...
            "The sample rate is unchanged. A rate change moves the highest frequency that can be represented, so bring the parameters of those stimuli inside the new range first, then set the rate again.";
    case "StimPlayer:InvalidCalibrationFile"
        messageText = "The selected calibration file did not contain a usable calibration object.";
    case "stimgen:StimPlayer:NoHardwareHost"
        messageText = "StimPlayer has no hardware to play through, so only speaker preview is available. " + ...
            "Open StimPlayer from the host application (e.g. EPsych), or set CaptureAdapter " + ...
            "to a stimgen.calibration.HwAdapter, to play through calibrated hardware.";
    case "stimgen:StimPlayer:HardwareRateMismatch"
        messageText = string(ME.message) + newline + newline + ...
            "A waveform generated at one rate plays at the wrong frequencies and duration at another. " + ...
            "Set the bank Sample Rate to the hardware rate, then preview again.";
    case "stimgen:StimPlayer:PreviewVoltageOutOfRange"
        messageText = string(ME.message) + newline + newline + ...
            "Lower the stimulus Sound Level so the calibrated drive voltage fits the output range.";
    case "stimgen:StimPlayer:RunVoltageOutOfRange"
        messageText = string(ME.message) + newline + newline + ...
            "The session was stopped rather than play a clipped waveform and log it at the requested level. Lower that item's Sound Level (every combination of a level series has to fit), then Run again. The presentation log holds the trials made before this one.";
    case "stimgen:StimPlayer:RunSignalEmpty"
        messageText = string(ME.message) + newline + newline + ...
            "The session was stopped rather than trigger an empty buffer. Select the item: the status line says why it cannot be generated. Correct it, then Run again.";
    case "stimgen:StimPlayer:HardwareLost"
        messageText = string(ME.message) + newline + newline + ...
            "The session was stopped rather than continued without output. Check the hardware connection and the loaded protocol, then Run again. StimOrder, StimOrderTime, StimPolarity and StimVariant hold the presentations made before the loss.";
    case "stimgen:StimPlayer:HardwareWriteFailed"
        messageText = string(ME.message) + newline + newline + ...
            "The next stimulus could not be loaded into the hardware buffer, so the session was stopped rather than trigger a stale buffer. Check the hardware connection, then Run again.";
    case "stimgen:StimPlayer:PreviewDuringRun"
        messageText = "The hardware is presenting the bank right now. Stop the session, then preview through hardware.";
    case "stimgen:StimPlayer:CaptureDuringRun"
        messageText = "A session is holding the hardware (running or paused). Stop it, then capture.";
    case "stimgen:StimPlayer:NoCaptureHardware"
        messageText = "Capture needs hardware that can play and record at once, with a microphone on its input. " + ...
            "Set CaptureAdapter to a stimgen.calibration.HwAdapter -- for example " + ...
            "stimgen.calibration.WindowsSoundCardAdapter -- or a function returning one, " + ...
            "or open StimPlayer from a host application that supplies a calibration adapter.";
    case "stimgen:StimPlayer:BadCaptureAdapter"
        messageText = string(ME.message) + newline + newline + ...
            "CaptureAdapter has to be something capture can play and record through.";
    case "stimgen:StimPlayer:CaptureVoltageOutOfRange"
        messageText = string(ME.message) + newline + newline + ...
            "Lower the stimulus Sound Level so the calibrated drive voltage fits the output range.";
    case "stimgen:StimPlayer:EmptyCaptureSignal"
        messageText = string(ME.message) + newline + newline + ...
            "Check the stimulus parameters: nothing was generated to play.";
    case "stimgen:util:filterRateMismatch"
        messageText = string(ME.message) + newline + newline + ...
            "An equalization filter only corrects the frequencies it was designed for at the sample rate it was designed at. Redesign the filter for this rate in the calibration GUI (Design Filter, ""Design sample rate"" field) -- the measurement itself does not have to be repeated -- or set the sample rate back to the one the calibration was designed at.";
    case "stimgen:StimType:UnknownWindowFcn"
        messageText = string(ME.message) + newline + newline + ...
            "Window Shape names a MATLAB window function. Pick one of the listed shapes, or supply a function on the path that takes a length in samples and returns that many window values.";
    case {"stimgen:BackgroundFM:NeedsToneBackground", "stimgen:BackgroundModulation:PhaseNeedsTone"}
        messageText = string(ME.message) + newline + newline + ...
            "Frequency modulation acts on a steady tone. Set Background to Tone and give its frequency in Background Frequency.";
    case "stimgen:BackgroundModulation:NoBackground"
        messageText = string(ME.message) + newline + newline + ...
            "This stimulus is a change made to an ongoing background, so it needs one. To present a sound in quiet, use a stimulus type that is a sound of its own (Tone, Noise, AM Noise, FM Tone).";
    case {"stimgen:util:background_source:InvalidFrequency", "stimgen:util:background_source:LoopTooShort"}
        messageText = string(ME.message) + newline + newline + ...
            "Check the Background settings of this stimulus against the sample rate.";
    case "stimgen:StimType:NonVectorizableProperty"
        messageText = "This property must stay scalar in StimPlayer. Use a single value rather than a vector or expression that expands to multiple values.";
    case "stimgen:StimType:PairwiseLengthMismatch"
        messageText = [ ...
            "Variant lengths do not match the selected combination mode." + newline + ...
            "Use equal-length vectors for PairwiseStrict, or use scalar-or-max-length vectors for PairwiseScalarExpand." ...
        ];
    case "stimgen:StimType:MissingSelectorClass"
        messageText = "Variant Selection is set to CustomSelector, but no selector class was provided.";
    case "stimgen:StimType:SelectorClassNotFound"
        messageText = "StimPlayer could not find the requested variant selector class on the MATLAB path.";
    case "stimgen:StimType:SelectorClassType"
        messageText = "The selected variant selector must define both initialize() and selectNext() methods.";
    case "stimgen:StimType:InvalidSelectorIndex"
        messageText = "The custom selector returned an invalid variant index for the available combinations.";
    case "stimgen:StimType:InvalidCombinationMode"
        messageText = "The selected variant combination mode is not recognized.";
    case "stimgen:StimType:InvalidSelectionMode"
        messageText = "The selected variant selection mode is not recognized.";
    % The stimgen.TORC class and the stimgen.components.TORC patch node raise
    % the same conditions and warrant the same guidance.
    case {"stimgen:TORC:TemporalOrthogonality", "stimgen:components:TORC:TemporalOrthogonality"}
        messageText = "Two ripple components landed on the same modulation rate, which is what a TORC exists to avoid. Spread the rates apart, or lengthen Duration to make the rate grid finer.";
    case {"stimgen:TORC:RateBelowFundamental", "stimgen:components:TORC:RateBelowFundamental"}
        messageText = "Ripple rates cannot be slower than one cycle per ripple period. Raise the rate, lengthen Duration, or reduce Ripple Periods.";
    case {"stimgen:TORC:BandwidthExceedsNyquist", "stimgen:components:TORC:BandwidthExceedsNyquist"}
        messageText = "The highest carrier would exceed half the sample rate. Lower Low Frequency or Bandwidth, or raise Fs.";
    case {"stimgen:TORC:InvalidComponentList", "stimgen:TORC:EmptyComponentList", ...
          "stimgen:components:TORC:InvalidComponentList", "stimgen:components:TORC:EmptyComponentList"}
        messageText = "Enter the ripple components as a list of numbers, such as 4 8 12 16 or 4:4:24.";
    case {"stimgen:TORC:InvalidRate", "stimgen:components:TORC:InvalidRate"}
        messageText = "Component rates must all be positive. Set the direction of travel with the sign of the ripple density instead.";
    case {"stimgen:TORC:InvalidRateRange", "stimgen:components:TORC:InvalidRateRange"}
        messageText = "Highest Rate must be greater than or equal to Lowest Rate.";
    case "stimgen:StimPlayer:NoPresentationLog"
        messageText = "There is no presentation log to save yet. A log exists once a Run (or a dry run) has presented at least one stimulus, and is cleared when the next Run starts.";
    case "stimgen:StimPlayer:SessionRunning"
        messageText = "A session is running. Stop it before saving its presentation log.";
    case "stimgen:DMR:BandwidthExceedsNyquist"
        messageText = [ ...
            "The top carrier would reach half the sample rate." + newline + ...
            "Lower High Frequency, or raise Fs." + newline + newline + ...
            string(ME.message) ...
        ];
    case "stimgen:DMR:InvalidRange"
        messageText = [ ...
            "A dynamic ripple range is the wrong way round." + newline + ...
            "High Frequency must be above Low Frequency, and each Max must be at least its Min." + newline + newline + ...
            string(ME.message) ...
        ];
    case "stimgen:SoundFile:EmptyCatalog"
        messageText = "This sound file stimulus has no files yet. Use the Browse... button to add one or more sound files.";
    case {"stimgen:SoundFile:FileNotFound", "stimgen:SoundFile:FileNotReadable"}
        messageText = [ ...
            "A sound file referenced by this stimulus could not be read." + newline + ...
            "It may have been moved, renamed, or deleted. Re-add it with Browse..., or embed the files (embed) so the bank no longer depends on them." + newline + newline + ...
            string(ME.message) ...
        ];
    case "stimgen:SoundFile:IndexOutOfRange"
        messageText = "File Index refers to a file that is not in the catalog. Use the Use All Files button, or enter an index or range within the catalog size.";
    case "stimgen:SoundFile:InvalidChannel"
        messageText = [ ...
            "The requested channel does not exist in that sound file." + newline + ...
            "Use 0 to average all channels to mono, or a channel number within the file." + newline + newline + ...
            string(ME.message) ...
        ];
    case "stimgen:SoundFile:WindowTooLong"
        messageText = [ ...
            "The onset/offset window is longer than the selected sound file." + newline + ...
            "Reduce Window Duration, or clear Apply Window." + newline + newline + ...
            string(ME.message) ...
        ];
    case "stimgen:SoundFile:NoEqualizer"
        messageText = "Calibration Mode is set to Filtered, but the loaded calibration has no equalization filter. Design one in the calibration GUI, or set Calibration Mode to Direct.";
    case "stimgen:SoundFile:VoltageOutOfRange"
        messageText = [ ...
            "The requested Sound Level would clip the output." + newline + ...
            "Natural sounds have a high crest factor, so the peak exceeds 10 V well before the RMS level does. Lower Sound Level." + newline + newline + ...
            string(ME.message) ...
        ];
    case "stimgen:continuous:Stream:UnsupportedSampleRate"
        messageText = "The sound card cannot run at this stimulus Fs. Set Fs to a sound-card rate such as 44100, 48000, 88200 or 96000 Hz. The stimgen default of 97656.25 Hz is a TDT rate and will not open.";
    case "stimgen:continuous:Stream:NoCarrier"
        messageText = "The continuous stimulus has no waveform yet. Edit a parameter, or reselect it in the bank, to generate one.";
    case "stimgen:continuous:Stream:InvalidCarrier"
        messageText = "The generated waveform contained no finite samples, so it cannot be streamed. Check the stimulus parameters.";
    case "stimgen:continuous:Playable:BadEnvelopeSource"
        messageText = "The selected envelope source class could not be created. Choose a different stimulus type as the modulator.";
    case "stimgen:ContinuousNoise:EmptyBand"
        messageText = "The requested noise band is narrower than the loop's frequency resolution. Increase Loop Block (the loop length) or widen the band.";
    case "stimgen:ContinuousNoise:InvalidBand"
        messageText = "Low Pass Fc must be greater than High Pass Fc.";
    case "stimgen:Patch:CycleDetected"
        messageText = [ ...
            "That connection would create a feedback loop." + newline + ...
            "Each component renders its whole waveform at once, so a loop has no defined meaning. Remove one of the connections between those nodes." + newline + newline + ...
            string(ME.message) ...
        ];
    case "stimgen:Patch:NotModulatable"
        messageText = [ ...
            "That parameter cannot be driven by another component." + newline + ...
            "Only the parameters shown as input ports on the left edge of a node accept a connection." + newline + newline + ...
            string(ME.message) ...
        ];
    case {"stimgen:Patch:InvalidNodeLabel", "stimgen:Patch:DuplicateNodeLabel"}
        messageText = [ ...
            "That node name cannot be used." + newline + ...
            "Names become part of each parameter's name, so they must be unique and must start with a letter, containing only letters, digits and underscores." + newline + newline + ...
            string(ME.message) ...
        ];
    case "stimgen:Patch:UnknownNode"
        messageText = "That connection or output refers to a component that is no longer in the patch. Open Edit Graph... to reconnect it.";
    case "stimgen:Patch:NoOutputNode"
        messageText = "No component is selected as the output. Open Edit Graph... and drag a node's output port to the OUT terminal.";
    case "stimgen:Patch:BadNodeOutput"
        messageText = [ ...
            "A component produced an unusable waveform." + newline + ...
            "This usually means a modulated parameter reached zero or went negative -- check the Depth of the connections into that node." + newline + newline + ...
            string(ME.message) ...
        ];
    case "stimgen:Patch:NoEqualizer"
        messageText = "Calibration Mode is set to Filtered, but the loaded calibration has no equalization filter. Design one in the calibration GUI, or set Calibration Mode to Tone or None.";
    case "stimgen:components:NoiseSource:InvalidBand"
        messageText = "The noise passband is empty. Low Pass must be above High Pass and below half the sample rate.";
    case "stimgen:components:PulseTrain:WidthExceedsPeriod"
        messageText = "The pulse is longer than the gap between pulses. Shorten Width or lower Rate.";
    case "stimgen:components:PulseTrain:WidthTooShort"
        messageText = "The pulse is shorter than one sample at the current sample rate. Increase Width or raise Fs.";
    case "stimgen:components:Sweep:BadFreqRange"
        messageText = "Start Freq must be below Stop Freq.";
    otherwise
        rawMessage = string(ME.message);
        if contains(rawMessage, "Expression cannot be empty.")
            messageText = "Enter a numeric value or MATLAB expression, such as 4000 or 500*2.^(0:3).";
        elseif contains(rawMessage, "Assignments are not allowed in expressions.")
            messageText = "Use expressions only. Do not include assignments like Frequency = ....";
        elseif contains(rawMessage, "Only a single expression is allowed.")
            messageText = "Enter one expression only. Separate values with spaces or MATLAB vector syntax rather than semicolons.";
        elseif contains(rawMessage, "must evaluate to a numeric or logical value.")
            messageText = "That expression did not resolve to numeric values. Try a numeric vector such as [1000 2000 4000] or an expression like 500*2.^(0:3).";
        elseif contains(rawMessage, "must evaluate to finite numeric values.")
            messageText = "The expression must evaluate to finite numbers only. Remove NaN, Inf, or divisions by zero.";
        end
end
end
