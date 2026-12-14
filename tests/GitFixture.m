classdef GitFixture
    % Builds fake git layouts in a folder for stimgen.util.version_info:
    % no git process, just the files it reads.
    properties (Constant)
        H1 = "1111111111111111111111111111111111111111"
        H2 = "2222222222222222222222222222222222222222"
    end
    methods (Static)
        function write(file, text)
            d = fileparts(file);
            if ~isfolder(d), mkdir(d); end
            fid = fopen(file, 'w');
            fprintf(fid, '%s', text);
            fclose(fid);
        end
        function gitdir = makeGitDir(gitdir, head, loose, packed)
            % loose: struct array/cell of {ref, hash}; packed: cell of {ref, hash}
            GitFixture.write(fullfile(gitdir, 'HEAD'), head + newline);
            for k = 1:size(loose, 1)
                GitFixture.write(fullfile(gitdir, strrep(loose{k, 1}, '/', filesep)), loose{k, 2} + newline);
            end
            if ~isempty(packed)
                t = "# pack-refs with: peeled fully-peeled sorted " + newline;
                for k = 1:size(packed, 1)
                    t = t + packed{k, 2} + " " + packed{k, 1} + newline;
                end
                GitFixture.write(fullfile(gitdir, 'packed-refs'), t);
            end
        end
        function clone(root, head, loose, packed)
            GitFixture.makeGitDir(fullfile(root, '.git'), head, loose, packed);
        end
    end
end
