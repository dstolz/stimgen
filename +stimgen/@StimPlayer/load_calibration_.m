function load_calibration_(obj, ffn)
% load_calibration_(obj) - Prompt for a calibration file and apply it.
% load_calibration_(obj, ffn) - Apply a calibration file by path.
% The calibration is applied to every item currently in the bank.

if nargin < 2 || isempty(ffn)
    [fn, pn] = uigetfile( ...
        {'*.esgc','EPsych Stim Calibration (*.esgc)'}, ...
        'Select Calibration File', obj.DataPath);
    if isequal(fn, 0), return; end
    ffn = fullfile(pn, fn);
elseif ~isfile(ffn)
    obj.forget_recent_calibration_(ffn);
    obj.set_status_("Calibration file not found: " + string(ffn), isError=true);
    return
end

ffn = char(ffn);
try
    [~, ~, ext] = fileparts(ffn);

    if strcmpi(ext, '.esgc')
        calObj = stimgen.StimCalibration();
        calObj.load_calibration(ffn);
    else
        % Not offered by the dialog: legacy .sgc is not a supported format.
        % A path handed in is still read, and said to be what it is.
        stimgen.util.vprintf(0, 1, ...
            ['StimPlayer: "%s" is not an .esgc file. Legacy calibration files are not ' ...
             'supported; it is being read as one, and may lack what the current ' ...
             'level scale needs. Recalibrate and save an .esgc.'], ffn);
        cal = load(ffn, '-mat');
        fields = fieldnames(cal);
        if isempty(fields)
            error('stimgen:StimPlayer:InvalidCalibrationFile', ...
                'The selected calibration file did not contain any variables.');
        end

        raw = cal.(fields{1});
        if isa(raw, 'stimgen.StimCalibration')
            calObj = raw;
        elseif isstruct(raw)
            calObj = stimgen.StimCalibration.loadobj(raw);
        else
            error('stimgen:StimPlayer:InvalidCalibrationFile', ...
                'The selected calibration file did not contain a usable calibration object.');
        end
    end

    % Assigning a calibration drops the waveform generated under the old
    % one (StimType.set.Calibration); regenerate each item here, against the
    % new one, so that Play, Capture, the plot and the exports use what the
    % label now says. Each item is regenerated on the combination it was
    % showing -- loading a calibration is not a step through the variants --
    % and one that cannot be generated (a click train against a calibration
    % with no click table) is reported by name rather than left looking
    % calibrated.
    failures = string.empty(0, 1);
    obj.set_computing_(true);
    computingCleanup = onCleanup(@() obj.set_computing_(false));
    for i = 1:numel(obj.StimPlayObjs)
        sp = obj.StimPlayObjs(i);
        for k = 1:numel(sp.StimObj)
            stimObj = sp.StimObj(k);
            stimObj.Calibration = calObj;
            try
                info = stimObj.get_variant_info();
                stimObj.set_variant_index(info.ActiveIndex);
            catch ME
                failures(end+1, 1) = string(sp.Name) + ": " + string(ME.message); %#ok<AGROW>
            end
        end
    end
    clear computingCleanup;
    if ~isempty(obj.StimPlayObjs)
        obj.mark_bank_dirty_;  % each item saves its calibration
    end
    obj.Calibration     = calObj;
    obj.CalibrationFile = string(ffn);
    obj.remember_recent_calibration_(ffn);
    obj.update_signal_plot;
    stimgen.util.vprintf(1, 'Calibration applied to %d bank items.', numel(obj.StimPlayObjs));
    statusText = "Calibration applied to " + string(numel(obj.StimPlayObjs)) + " bank item(s).";
    if obj.PlaybackOutput == "Speakers" && obj.has_hardware_route_
        statusText = statusText + " Set Output to Calibrated Hardware to preview at calibrated levels.";
    end
    obj.set_status_(statusText);
    if ~isempty(failures)
        for i = 1:numel(failures)
            stimgen.util.vprintf(0, 1, 'Calibration: %s', failures(i));
        end
        obj.show_gui_message_( ...
            "The calibration was applied, but these bank items cannot be generated with it:" ...
            + newline + newline + strjoin("  " + failures, newline), ...
            "Calibration", "error");
    end
catch ME
    obj.report_gui_error_(ME, "Calibration Error", ...
        "StimPlayer could not load or apply the selected calibration file.");
end
obj.update_calibration_status_;
end
