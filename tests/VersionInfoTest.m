classdef VersionInfoTest < matlab.unittest.TestCase
    % stimgen.util.version_info over fake .git layouts built by GitFixture:
    % a clone (loose and packed refs, detached HEAD), a submodule gitlink, a
    % linked worktree (gitdir with a commondir), a stamp file, and nothing.
    % Also new_uuid, file_checksum and atomic_write, which have no test of
    % their own.

    methods (TestClassSetup)
        function addPaths(testCase)
            CalibrationTestSupport.addPaths(testCase);
        end
    end

    methods (Test)
        function cloneWithLooseRef(testCase)
            d = testCase.folder_();
            GitFixture.clone(d, "ref: refs/heads/main", {'refs/heads/main', GitFixture.H1}, {});
            v = stimgen.util.version_info(Root=d);
            testCase.verifyEqual(v.source, "git");
            testCase.verifyEqual(v.commit, GitFixture.H1);
            testCase.verifyEqual(v.describe, "1111111");
            testCase.verifyEqual(v.branch, "main");
            testCase.verifyEmpty(v.dirty);
        end

        function packedRef(testCase)
            d = testCase.folder_();
            GitFixture.clone(d, "ref: refs/heads/dev", cell(0, 2), {'refs/heads/dev', GitFixture.H2});
            v = stimgen.util.version_info(Root=d);
            testCase.verifyEqual(v.commit, GitFixture.H2);
            testCase.verifyEqual(v.branch, "dev");
        end

        function detachedHead(testCase)
            d = testCase.folder_();
            GitFixture.clone(d, GitFixture.H2, cell(0, 2), {});
            v = stimgen.util.version_info(Root=d);
            testCase.verifyEqual(v.commit, GitFixture.H2);
            testCase.verifyEmpty(v.branch);
        end

        function submoduleGitlink(testCase)
            d = testCase.folder_();
            mods = fullfile(d, 'super', '.git', 'modules', 'ext');
            GitFixture.makeGitDir(mods, GitFixture.H1, cell(0, 2), {});
            sub = fullfile(d, 'super', 'external', 'stimgen');
            GitFixture.write(fullfile(sub, '.git'), "gitdir: ../../.git/modules/ext" + newline);
            v = stimgen.util.version_info(Root=sub);
            testCase.verifyEqual(v.source, "git");
            testCase.verifyEqual(v.commit, GitFixture.H1);
        end

        function linkedWorktreeUsesCommondir(testCase)
            d = testCase.folder_();
            common = fullfile(d, 'main', '.git');
            GitFixture.makeGitDir(common, "ref: refs/heads/main", {'refs/heads/feature', GitFixture.H2}, {});
            wtGit = fullfile(common, 'worktrees', 'wt');
            GitFixture.makeGitDir(wtGit, "ref: refs/heads/feature", cell(0, 2), {});
            GitFixture.write(fullfile(wtGit, 'commondir'), "../.." + newline);
            wt = fullfile(d, 'wt');
            GitFixture.write(fullfile(wt, '.git'), "gitdir: " + strrep(wtGit, '\', '/') + newline);
            v = stimgen.util.version_info(Root=wt);
            testCase.verifyEqual(v.commit, GitFixture.H2);
            testCase.verifyEqual(v.branch, "feature");
        end

        function stampFileWhenNoGit(testCase)
            d = testCase.folder_();
            GitFixture.write(fullfile(d, 'stimgen_version.json'), ...
                '{"commit":"abcdef0123456789abcdef0123456789abcdef01","describe":"abcdef0"}');
            v = stimgen.util.version_info(Root=d);
            testCase.verifyEqual(v.source, "stamp");
            testCase.verifyEqual(v.describe, "abcdef0");
        end

        function gitWinsOverDisagreeingStamp(testCase)
            d = testCase.folder_();
            GitFixture.clone(d, GitFixture.H1, cell(0, 2), {});
            GitFixture.write(fullfile(d, 'stimgen_version.json'), ...
                '{"commit":"abcdef0123456789abcdef0123456789abcdef01"}');
            v = stimgen.util.version_info(Root=d);
            testCase.verifyEqual(v.source, "git");
            testCase.verifyTrue(v.stampMismatch);
        end

        function unknownWhenNothing(testCase)
            v = stimgen.util.version_info(Root=testCase.folder_());
            testCase.verifyEqual(v.source, "unknown");
            testCase.verifyEmpty(v.commit);
        end

        function installationAnswerIsCachedAndShaped(testCase)
            v = stimgen.util.version_info();
            testCase.verifyTrue(ismember(v.source, ["git", "stamp", "unknown"]));
            testCase.verifyEqual(stimgen.util.version_info(), v);
        end

        function uuidFormatAndUniqueness(testCase)
            a = stimgen.util.new_uuid(); b = stimgen.util.new_uuid();
            testCase.verifyMatches(char(a), '^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$');
            testCase.verifyNotEqual(a, b);
        end

        function checksumOfKnownBytes(testCase)
            d = testCase.folder_();
            f = fullfile(d, 'abc.txt');
            GitFixture.write(f, 'abc');
            testCase.verifyEqual(stimgen.util.file_checksum(f), ...
                "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad");
        end

        function atomicWriteReplacesAndLeavesNoTemp(testCase)
            d = testCase.folder_();
            f = fullfile(d, 'x.json');
            stimgen.util.atomic_write(f, "one");
            stimgen.util.atomic_write(f, "two ü");
            testCase.verifyEqual(string(native2unicode(fileread_bytes_(f), 'UTF-8')), "two ü");
            testCase.verifyEqual(numel(dir(fullfile(d, '*.tmp'))), 0);
        end

        function atomicWriteFailureKeepsOldFile(testCase)
            d = testCase.folder_();
            f = fullfile(d, 'x.json');
            stimgen.util.atomic_write(f, "old");
            faulty = FaultyFileOps();
            testCase.verifyError(@() stimgen.util.atomic_write(f, "new", Ops=faulty.ops()), ...
                'FaultyFileOps:injected');
            testCase.verifyEqual(string(fileread(f)), "old");
        end
    end

    methods (Access = private)
        function d = folder_(testCase)
            t = testCase.applyFixture(matlab.unittest.fixtures.TemporaryFolderFixture);
            d = t.Folder;
        end
    end
end

function b = fileread_bytes_(f)
fid = fopen(f); b = fread(fid, Inf, '*uint8').'; fclose(fid);
end
