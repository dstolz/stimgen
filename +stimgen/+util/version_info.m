function v = version_info(options)
% v = stimgen.util.version_info()
% v = stimgen.util.version_info(Root=folder, CheckDirty=false)
% Which stimgen is running: the git commit it was checked out at, read from
% the repository's own files, with no git process needed for the commit.
%
% Returns a struct with fields
%   source   "git" | "stamp" | "unknown"
%   commit   40 (or 64) hex digits, or [] when unknown
%   describe first 7 hex digits of the commit, or []
%   dirty    true/false from `git status --porcelain`, or [] when git is not
%            on the path or the working tree cannot be asked
%   branch   branch name, or [] for a detached HEAD or a non-git source
% and, only when git metadata and a stamp file both exist and name different
% commits, stampMismatch = true (git wins).
%
% Where the commit is looked for, in order (Root is the folder that contains
% +stimgen):
%   1. <Root>/.git as a directory (a clone), or as a file holding
%      "gitdir: <path>" (a submodule gitlink, or a linked worktree). HEAD is
%      read from that git directory: either a hash (detached) or "ref: <ref>",
%      resolved from the loose ref file and then packed-refs. A linked
%      worktree's gitdir has a "commondir" file naming the directory that
%      holds the shared refs and packed-refs; both are consulted.
%   2. <Root>/stimgen_version.json, {commit, describe, stampedAt}, written by
%      a maintainer script before the folder was copied out of git.
%   3. Otherwise source "unknown".
%
% With no arguments the stimgen root is found from this file's own location
% and the answer is cached for the MATLAB session (including the dirty flag,
% which costs one git call). A given Root is read afresh and the dirty check
% is skipped unless CheckDirty=true.
%
% Name=Value:
%   Root       - folder containing +stimgen; default this installation
%   CheckDirty - run git status (logical); default true for the installation,
%                false for an explicit Root
%   Refresh    - discard the cached installation answer
arguments
    options.Root (1,1) string = ""
    options.CheckDirty = []
    options.Refresh (1,1) logical = false
end

persistent cached
if options.Refresh
    cached = [];
end
useCache = options.Root == "";
if useCache && ~isempty(cached)
    v = cached;
    return
end

if useCache
    root = fileparts(fileparts(fileparts(mfilename('fullpath'))));   % .../+stimgen/+util/x.m -> root
else
    root = char(options.Root);
end
% The dirty flag costs a git call: on by default for the installation (cached
% once), off for an explicit Root unless asked for.
if isempty(options.CheckDirty)
    checkDirty = useCache;
else
    checkDirty = logical(options.CheckDirty);
end

v = read_git_(root);
stamp = read_stamp_(root);
if isempty(v)
    if isempty(stamp)
        v = unknown_();
    else
        v = stamp;
    end
else
    if ~isempty(stamp) && ~strcmpi(stamp.commit, v.commit)
        v.stampMismatch = true;
    end
    if checkDirty
        v.dirty = git_dirty_(root);
    end
end

if useCache
    cached = v;
end
end


% ------------------------------------------------------------------------ %
function v = unknown_()
v = struct('source', "unknown", 'commit', [], 'describe', [], 'dirty', [], 'branch', []);
end


% ------------------------------------------------------------------------ %
function v = read_git_(root)
% Struct for a git checkout at root, or [] when root has no usable metadata.
v = [];
dotgit = fullfile(root, '.git');
if isfolder(dotgit)
    gitdir = dotgit;
elseif isfile(dotgit)
    line = first_line_(dotgit);
    tok = regexp(line, '^gitdir:\s*(.+?)\s*$', 'tokens', 'once');
    if isempty(tok), return; end
    gitdir = resolve_path_(root, tok{1});
else
    return
end
if ~isfolder(gitdir), return; end

% A linked worktree keeps shared refs in the common directory.
commondir = gitdir;
cfile = fullfile(gitdir, 'commondir');
if isfile(cfile)
    commondir = resolve_path_(gitdir, first_line_(cfile));
end

head = first_line_(fullfile(gitdir, 'HEAD'));
branch = [];
if ~isempty(regexp(head, '^[0-9a-fA-F]{40}([0-9a-fA-F]{24})?$', 'once'))
    commit = lower(head);
else
    tok = regexp(head, '^ref:\s*(\S+)', 'tokens', 'once');
    if isempty(tok), return; end
    ref = tok{1};
    commit = resolve_ref_(ref, {gitdir, commondir});
    if isempty(commit), return; end
    if startsWith(ref, 'refs/heads/')
        branch = string(ref(numel('refs/heads/') + 1:end));
    end
end
v = struct('source', "git", 'commit', string(commit), ...
           'describe', string(commit(1:7)), 'dirty', [], 'branch', branch);
end


% ------------------------------------------------------------------------ %
function commit = resolve_ref_(ref, dirs)
% Hash a ref names: its loose file in any of dirs, then packed-refs.
commit = [];
dirs = unique(dirs, 'stable');
for k = 1:numel(dirs)
    f = fullfile(dirs{k}, strrep(ref, '/', filesep));
    if isfile(f)
        h = first_line_(f);
        if ~isempty(regexp(h, '^[0-9a-fA-F]{40}([0-9a-fA-F]{24})?$', 'once'))
            commit = lower(h);
            return
        end
    end
end
for k = 1:numel(dirs)
    f = fullfile(dirs{k}, 'packed-refs');
    if ~isfile(f), continue; end
    lines = splitlines(string(fileread(f)));
    for j = 1:numel(lines)
        tok = regexp(char(lines(j)), '^([0-9a-fA-F]{40}(?:[0-9a-fA-F]{24})?)\s+(\S+)\s*$', 'tokens', 'once');
        if ~isempty(tok) && strcmp(tok{2}, ref)
            commit = lower(tok{1});
            return
        end
    end
end
end


% ------------------------------------------------------------------------ %
function v = read_stamp_(root)
% Struct from stimgen_version.json, or [] when absent or unreadable.
v = [];
f = fullfile(root, 'stimgen_version.json');
if ~isfile(f), return; end
try
    s = jsondecode(fileread(f));
    commit = string(s.commit);
    if ~isscalar(commit) || isempty(regexp(char(commit), '^[0-9a-fA-F]{7,64}$', 'once'))
        return
    end
    commit = lower(commit);
    v = struct('source', "stamp", 'commit', commit, ...
               'describe', extractBefore(commit + "       ", 8), 'dirty', [], 'branch', []);
catch
    v = [];
end
end


% ------------------------------------------------------------------------ %
function dirty = git_dirty_(root)
% true/false from git status, [] when git is missing or the call fails.
dirty = [];
try
    [status, out] = system(sprintf('git -C "%s" status --porcelain', root));
    if status == 0
        dirty = ~isempty(strtrim(out));
    end
catch
    dirty = [];
end
end


% ------------------------------------------------------------------------ %
function p = resolve_path_(base, p)
% A path from a git file: absolute as is, otherwise relative to base.
p = strtrim(p);
if isempty(regexp(p, '^([A-Za-z]:|[\\/])', 'once'))
    p = fullfile(base, p);
end
p = char(java_canonical_(p));
end

function p = java_canonical_(p)
% Collapse "..\" segments where the JVM can; otherwise leave the path alone,
% which the file system resolves anyway.
try
    p = string(char(java.io.File(p).getCanonicalPath()));
catch
    p = string(p);
end
end


% ------------------------------------------------------------------------ %
function line = first_line_(file)
% First line of a text file, trimmed; '' when it cannot be read.
line = '';
fid = fopen(file, 'r');
if fid < 0, return; end
closer = onCleanup(@() fclose(fid));
t = fgetl(fid);
if ischar(t)
    line = strtrim(t);
end
end
