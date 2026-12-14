function digest = file_checksum(file)
% digest = stimgen.util.file_checksum(file)
% SHA-256 of a file's bytes, as 64 lowercase hex digits.
%
% java.security.MessageDigest where the JVM is available, otherwise
% System.Security.Cryptography.SHA256 through MATLAB's .NET interface
% (Windows). The file is read in 1 MiB blocks so a large .esgc is never held
% whole. If neither is available the function errors (noHashProvider) rather
% than inventing a weaker checksum.
%
% Parameters:
%   file - path of an existing file
%
% Returns:
%   digest - (1,1) string
arguments
    file (1,1) string
end
if ~isfile(file)
    error('stimgen:util:file_checksum:fileMissing', 'File "%s" does not exist.', file);
end

fid = fopen(file, 'r');
if fid < 0
    error('stimgen:util:file_checksum:cannotOpen', 'Cannot open "%s" for reading.', file);
end
closer = onCleanup(@() fclose(fid));
blockSize = 2^20;

try
    md = java.security.MessageDigest.getInstance('SHA-256');
    while true
        block = fread(fid, blockSize, '*uint8');
        if isempty(block), break; end
        md.update(block);
    end
    raw = typecast(md.digest(), 'uint8');
catch javaFailure
    % The block loop may have consumed part of the file before Java failed
    % (or Java was never there); start again from the top for .NET.
    frewind(fid);
    try
        sha = System.Security.Cryptography.SHA256.Create();
        while true
            block = fread(fid, blockSize, '*uint8');
            if isempty(block), break; end
            sha.TransformBlock(block, 0, numel(block), [], 0);
        end
        sha.TransformFinalBlock(uint8([]), 0, 0);
        raw = uint8(sha.Hash);
    catch
        error('stimgen:util:file_checksum:noHashProvider', ...
            'No SHA-256 provider is available (Java: %s).', javaFailure.message);
    end
end
digest = string(lower(reshape(dec2hex(raw(:), 2).', 1, [])));
end
