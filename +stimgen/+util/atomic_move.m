function atomic_move(source, target, options)
% stimgen.util.atomic_move(source, target)
% stimgen.util.atomic_move(source, target, Overwrite=false)
% Move a file so that the target is, at every instant, either absent (or the
% old file) or complete -- never half written.
%
% java.nio.file.Files.move with ATOMIC_MOVE where the JVM is present (and
% REPLACE_EXISTING when Overwrite is true); otherwise movefile, for which
% MATLAB documents no atomicity, so the fallback is weaker. Source and target
% should be on one volume: a move across volumes is a copy and a delete,
% atomic nowhere. Put temporary files beside their target (or in a folder of
% the same volume).
%
% With Overwrite=false an existing target is an error (targetExists), whichever
% mechanism is used; the check-then-move race is not closed in the fallback.
arguments
    source (1,1) string
    target (1,1) string
    options.Overwrite (1,1) logical = true
end
if ~isfile(source)
    error('stimgen:util:atomic_move:sourceMissing', 'File "%s" does not exist.', source);
end
if ~options.Overwrite && isfile(target)
    error('stimgen:util:atomic_move:targetExists', 'File "%s" already exists.', target);
end

moved = false;
try
    if options.Overwrite
        opts = javaArray('java.nio.file.CopyOption', 2);
        opts(2) = java.nio.file.StandardCopyOption.REPLACE_EXISTING;
    else
        opts = javaArray('java.nio.file.CopyOption', 1);
    end
    opts(1) = java.nio.file.StandardCopyOption.ATOMIC_MOVE;
    java.nio.file.Files.move( ...
        java.io.File(char(absolute_(source))).toPath(), ...
        java.io.File(char(absolute_(target))).toPath(), opts);
    moved = true;
catch
    % No JVM, or the volume refused an atomic move: use movefile below.
end
if ~moved
    [ok, msg] = movefile(char(source), char(target), 'f');
    if ~ok
        error('stimgen:util:atomic_move:moveFailed', ...
            'Could not move "%s" to "%s": %s', source, target, msg);
    end
end
end

function p = absolute_(p)
% Files.move wants a full path; MATLAB's cwd is not the JVM's.
if ~(startsWith(p, filesep) || (strlength(p) > 1 && extractBetween(p, 2, 2) == ":"))
    p = string(fullfile(pwd, p));
end
end
