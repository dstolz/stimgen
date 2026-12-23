function w = check_compatibility(record, target, options)
% w = stimgen.calibration.check_compatibility(record, target, EquipmentSet=set, Kinds=...)
% What differs between the hardware a calibration was made with and the
% hardware a target describes. Warnings only: nothing is blocked, resampled
% or redesigned, and the function has no state and does no I/O.
%
% record - CalibrationRecord (or its toStruct form)
% target - struct from stimgen.calibration.TargetHardware
% EquipmentSet - the record's equipment-set struct (Batch.equipment_for);
%          required when the record says its equipment was recorded
% Kinds  - string list; default speaker, output-channel, amplifier-unit,
%          amplifier-gain, sample-rate, no-equipment-record, unrecorded-field.
%          "output-attenuation" is available but off by default.
%
% Returns an Nx1 struct array with fields kind, expected, actual, message,
% field (all strings); N = 0 when nothing differs. A no-equipment-record
% warning is emitted once and skips the field-level kinds except sample-rate.
% A compared field that is unknown on either side gives unrecorded-field
% instead of that field's kind. Amplifier gain is compared exactly (1e-6 dB);
% the sample rate by relative difference above 1e-6, as assert_filter_rate does.
arguments
    record
    target (1,1) struct
    options.EquipmentSet = []
    options.Kinds (1,:) string = ["speaker", "output-channel", "amplifier-unit", ...
        "amplifier-gain", "sample-rate", "no-equipment-record", "unrecorded-field"]
end
if isa(record, 'stimgen.calibration.CalibrationRecord')
    record = record.toStruct();
end
kinds = options.Kinds;
w = struct('kind', {}, 'expected', {}, 'actual', {}, 'message', {}, 'field', {});
w = w(:);
add = @(kind, exp, act, msg, field) deal_(kind, exp, act, msg, field);

recorded = isfield(record, 'equipmentRecorded') && ~isempty(record.equipmentRecorded) ...
    && logical(record.equipmentRecorded);
es = options.EquipmentSet;
if recorded && isempty(es)
    error('stimgen:calibration:check_compatibility:equipmentSetRequired', ...
        'The record says its equipment was recorded; pass EquipmentSet.');
end

if ~recorded
    if any(kinds == "no-equipment-record")
        w(end+1, 1) = add("no-equipment-record", "(equipment record)", "(none)", ...
            "This calibration has no equipment record (for example an imported .esgc); " ...
            + "its speaker, amplifier and channel cannot be compared.", "equipmentRecorded");
    end
else
    pb = es.playback;
    % speaker
    w = group_(w, kinds, "speaker", "playback.speaker", pb.speaker, target.Speaker, ...
        {'make', 'Make'; 'model', 'Model'; 'labId', 'LabId'}, @speaker_msg_);
    % output channel
    w = group_(w, kinds, "output-channel", "playback.dac", pb.dac, ...
        struct('Channel', target.OutputChannel), {'channel', 'Channel'}, @channel_msg_);
    % amplifier unit
    w = group_(w, kinds, "amplifier-unit", "playback.amplifier", pb.amplifier, target.Amplifier, ...
        {'make', 'Make'; 'model', 'Model'; 'serial', 'Serial'}, @amp_msg_);
    % amplifier gain
    if any(kinds == "amplifier-gain")
        e = num_(pb.amplifier, 'gainDb'); a = num_(target.Amplifier, 'GainDb');
        f = "playback.amplifier.gainDb";
        if isnan(e) || isnan(a)
            w = unrec_(w, kinds, f, e, a);
        elseif abs(e - a) > 1e-6
            w(end+1, 1) = add("amplifier-gain", num2str(e), num2str(a), ...
                sprintf('The amplifier gain was %g dB in the calibration; this exposure uses %g dB.', e, a), f);
        end
    end
end

% Sample rate applies with or without equipment.
if any(kinds == "sample-rate")
    [designRate, designed] = design_rate_(record);
    calRate = designRate;
    if ~designed, calRate = num_(record, 'sampleRateHz'); end
    devRate = num_(target, 'SampleRateHz');
    if isnan(calRate) || isnan(devRate)
        w = unrec_(w, kinds, "sampleRateHz", calRate, devRate);
    elseif abs(devRate - calRate) > 1e-6 * calRate
        factor = devRate / calRate;
        if designed
            msg = sprintf(['The equaliser in this calibration was designed for the ' ...
                'calibration''s sample rate, %s Hz; the device runs at %s Hz. The equaliser ' ...
                'is used as stored (not resampled or redesigned), so its frequency response ' ...
                'is shifted by the factor %s at the device rate, and the predicted level and ' ...
                'spectrum are not reliable.'], num_text_(calRate), num_text_(devRate), factor_text_(factor));
        else
            msg = sprintf(['This calibration was measured at %s Hz and the device runs at %s Hz. ' ...
                'Levels then rest on the tone table, which is tabulated in Hz, but how the ' ...
                'converter behaves at the device rate was not measured.'], ...
                num_text_(calRate), num_text_(devRate));
        end
        w(end+1, 1) = add("sample-rate", num_text_(calRate), num_text_(devRate), msg, "sampleRateHz");
    end
end

if any(kinds == "output-attenuation") && isfield(record, 'engineSettings') ...
        && isstruct(record.engineSettings) && isfield(target, 'Dac')
    e = num_(record.engineSettings, 'dacAttenuationDb'); a = num_(target.Dac, 'AttenuationDb');
    f = "engineSettings.dacAttenuationDb";
    if isnan(e) || isnan(a)
        w = unrec_(w, kinds, f, e, a);
    elseif abs(e - a) > 1e-6
        w(end+1, 1) = add("output-attenuation", num2str(e), num2str(a), ...
            sprintf('The DAC attenuation was %g dB in the calibration; this exposure uses %g dB.', e, a), f);
    end
end
end


function s = deal_(kind, exp, act, msg, field)
s = struct('kind', string(kind), 'expected', string(exp), 'actual', string(act), ...
    'message', string(msg), 'field', string(field));
end

function w = group_(w, kinds, kind, path, calNode, tgtNode, map, msgFcn)
% Compare each (calibration field, target field) pair of one kind.
diffs = strings(0, 1); exps = diffs; acts = diffs;
for r = 1:size(map, 1)
    e = text_(get_(calNode, map{r, 1}));
    a = text_(get_(tgtNode, map{r, 2}));
    f = path + "." + string(map{r, 1});
    if e == "" || a == ""
        if any(kinds == "unrecorded-field")
            w(end+1, 1) = deal_("unrecorded-field", ternary_(e == "", "(not recorded)", e), ...
                ternary_(a == "", "(not recorded)", a), ...
                sprintf('%s is not recorded on %s, so it cannot be compared (calibration: %s; exposure: %s).', ...
                f, ternary_(e == "" && a == "", "either side", ternary_(e == "", "the calibration", "the exposure target")), ...
                ternary_(e == "", "(not recorded)", e), ternary_(a == "", "(not recorded)", a)), f); %#ok<AGROW>
        end
    elseif lower(strip(e)) ~= lower(strip(a))
        diffs(end+1, 1) = string(map{r, 1}); exps(end+1, 1) = e; acts(end+1, 1) = a; %#ok<AGROW>
    end
end
if ~isempty(diffs) && any(kinds == kind)
    w(end+1, 1) = deal_(kind, join(exps, ", "), join(acts, ", "), msgFcn(diffs, exps, acts), path);
end
end

function m = speaker_msg_(diffs, exps, acts)
m = sprintf('Calibration was made with speaker %s; this exposure uses speaker %s (differing: %s).', ...
    join(exps, " "), join(acts, " "), join(diffs, ", "));
end

function m = channel_msg_(~, exps, acts)
m = sprintf('Calibration was made on output channel %s; this exposure uses channel %s.', exps, acts);
end

function m = amp_msg_(diffs, exps, acts)
m = sprintf('Calibration was made with amplifier %s; this exposure uses amplifier %s (differing: %s).', ...
    join(exps, " "), join(acts, " "), join(diffs, ", "));
end

function w = unrec_(w, kinds, field, e, a)
if any(kinds == "unrecorded-field")
    w(end+1, 1) = deal_("unrecorded-field", nan_text_(e), nan_text_(a), ...
        sprintf('%s is not recorded on one side, so it cannot be compared.', field), field);
end
end

function t = nan_text_(x)
if isnan(x), t = "(not recorded)"; else, t = string(num2str(x)); end
end

function [r, designed] = design_rate_(record)
r = NaN; designed = false;
if isfield(record, 'content') && isstruct(record.content) && isfield(record.content, 'equalizer') ...
        && isstruct(record.content.equalizer) && isfield(record.content.equalizer, 'designed') ...
        && ~isempty(record.content.equalizer.designed) && record.content.equalizer.designed
    rate = get_(record.content.equalizer, 'sampleRateHz');
    if ~isempty(rate)
        r = double(rate); designed = true;
    end
end
end

function v = get_(s, f)
if isstruct(s) && isfield(s, f), v = s.(f); else, v = []; end
end

function t = text_(x)
if isempty(x) || (isstring(x) && ismissing(x)), t = ""; else, t = strip(string(x)); end
end

function v = num_(s, f)
% A recorded value as one number; NaN when it is absent or is not one. Text
% is read as the number it spells, never as character codes: double('5') is
% 53, and a manifest written before gains were checked may hold "5".
x = get_(s, f);
v = NaN;
if isempty(x)
    return
end
if ischar(x) || isstring(x)
    x = str2double(string(x));
end
if (isnumeric(x) || islogical(x)) && isscalar(x)
    v = double(x);
end
end

function t = num_text_(x)
t = sprintf('%.10g', x);
end

function t = factor_text_(x)
t = sprintf('%.4g', x);
if ~contains(t, '.') && ~contains(t, 'e'), t = [t '.0']; end
end

function v = ternary_(c, a, b)
if c, v = a; else, v = b; end
end
