function atomic_write(target, content, options)
% stimgen.util.atomic_write(target, content)
% stimgen.util.atomic_write(target, content, TempFolder=folder, Ops=ops)
% Replace a file with new content so that a reader (or a crash) sees either
% the old file or the new one in full.
%
% The content is written to a uniquely named temporary file, flushed to disk
% (java.io.FileOutputStream sync where the JVM is available), then moved over
% the target in one step (stimgen.util.atomic_move). If anything fails the
% temporary file is removed, the target is untouched, and the error is raised.
%
% Parameters:
%   target  - path of the file to create or replace
%   content - text (char/string, written as UTF-8) or uint8 bytes
% Name=Value:
%   TempFolder - folder for the temporary file; default the target's own.
%                Must be on the same volume as the target.
%   Ops        - injection point for tests: a struct with function handles
%                write(tempFile, bytes) and replace(tempFile, target) that
%                stand in for the two steps. Default [] uses the real ones.
arguments
    target (1,1) string
    content
    options.TempFolder (1,1) string = ""
    options.Ops = []
end

if isstring(content) || ischar(content)
    bytes = unicode2native(char(join(string(content), "")), 'UTF-8');
elseif isa(content, 'uint8')
    bytes = content(:).';
else
    error('stimgen:util:atomic_write:badContent', ...
        'Content must be text or uint8 bytes.');
end

targetFolder = string(fileparts(char(target)));
if options.TempFolder ~= ""
    tempFolder = options.TempFolder;
elseif targetFolder ~= ""
    tempFolder = targetFolder;
else
    tempFolder = string(pwd);
end
if ~isfolder(tempFolder)
    mkdir(tempFolder);
end
tempFile = fullfile(tempFolder, "." + stimgen.util.new_uuid() + ".tmp");

ops = options.Ops;
if isempty(ops)
    ops = struct('write', @write_bytes_, ...
                 'replace', @(src, dst) stimgen.util.atomic_move(src, dst, Overwrite=true));
end

try
    ops.write(char(tempFile), bytes);
    ops.replace(char(tempFile), char(target));
catch err
    if isfile(tempFile)
        delete(tempFile);
    end
    rethrow(err);
end
end

function write_bytes_(file, bytes)
% Write and flush to disk. Where Java is missing the flush is whatever fclose
% gives, which still leaves the old-or-new guarantee against a killed process.
try
    fos = java.io.FileOutputStream(file);
    cleaner = onCleanup(@() fos.close());
    fos.write(int8(typecast(uint8(bytes), 'int8')));
    fos.flush();
    fos.getFD().sync();
    clear cleaner
    return
catch javaErr
    % No JVM: plain MATLAB I/O below. A JVM that is there and failed to
    % write is a different matter, and is said.
    if usejava('jvm')
        stimgen.util.vprintf(0, 1, ...
            'atomic_write: the Java write of "%s" failed (%s); writing it with fwrite.', ...
            file, javaErr.message);
    end
end
fid = fopen(file, 'w');
if fid < 0
    error('stimgen:util:atomic_write:cannotOpen', 'Cannot open "%s" for writing.', file);
end
closer = onCleanup(@() fclose(fid));
% A short write (a full disk) must not be moved over the target as if it
% were the file.
written = fwrite(fid, bytes, 'uint8');
if written ~= numel(bytes)
    error('stimgen:util:atomic_write:shortWrite', ...
        'Only %d of %d bytes could be written to "%s".', written, numel(bytes), file);
end
end
