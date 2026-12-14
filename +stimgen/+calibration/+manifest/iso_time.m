function s = iso_time(t)
% s = stimgen.calibration.manifest.iso_time(t)
% A datetime as the manifest writes times: ISO 8601 UTC with milliseconds and
% a trailing Z ("2026-12-14T14:31:12.000Z"). A datetime with no time zone is
% taken to be UTC already (the batch clock is UTC); NaT gives "".
%
% Returns:
%   s - (1,1) string
arguments
    t (1,1) datetime
end
if isnat(t)
    s = "";
    return
end
if ~isempty(t.TimeZone)
    t.TimeZone = 'UTC';
end
t.Format = "yyyy-MM-dd'T'HH:mm:ss.SSS'Z'";
s = string(t);
end
