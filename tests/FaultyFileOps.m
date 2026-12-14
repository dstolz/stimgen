classdef FaultyFileOps < handle
    % Injection point for stimgen.util.atomic_write (Batch.FileOps): writes
    % the temporary file as usual, then fails the replace, as a crash or a
    % locked target would. Set Fail = false to let writes through again.
    properties
        Fail (1,1) logical = true
        Attempts (1,1) double = 0
    end
    methods
        function s = ops(obj)
            s = struct('write', @(f, b) obj.write_(f, b), 'replace', @(a, b) obj.replace_(a, b));
        end
    end
    methods (Access = private)
        function write_(~, file, bytes)
            fid = fopen(file, 'w');
            fwrite(fid, bytes, 'uint8');
            fclose(fid);
        end
        function replace_(obj, src, dst)
            obj.Attempts = obj.Attempts + 1;
            if obj.Fail
                error('FaultyFileOps:injected', 'Injected failure before the replace.');
            end
            stimgen.util.atomic_move(src, dst, Overwrite=true);
        end
    end
end
