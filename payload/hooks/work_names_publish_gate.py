#!/usr/bin/env python3
"""Refuse public pull request and issue text that names a work organisation or repository.

claude-config#2105. On 2026-11-02 a pull request description in this public repository named a work
repository three times, copied from the issue it closed, and both were scrubbed by hand. The file
scan (lib/work-names.py, #1568) never sees a description, a title or a comment: they reach GitHub
from the command line without ever being a file. This gate judges them before the command runs.

WHAT IS JUDGED. Every gh pr create, pr edit, pr comment, pr review, issue create, issue edit and
issue comment, and every gh api write to a repository's issues, pulls or comments endpoints (the
same text reaching the same place by another route, L247). Also, since claude-config#2326 and #2398,
gh repo create (its own text, and the history --push sends), gh repo edit, gh repo sync, gh release
create and edit (title and notes), gh gist create --public (its files and description), and since
#2412 gh gist edit on a public gist and gh repo edit --visibility public. gh's
other names for these (gh pr new, gh issue new, gh release new and the rest) are read as the long
form by lib/shell-words.py. Only where the target is PUBLIC, or declares itself public (below): a
private repository that does not passes without the list ever being read, and so does a secret gist.
A public repository owned by a work owner passes too, a work repository naming its own work.

A REPOSITORY THAT DECLARES ITSELF PUBLIC IS JUDGED WHILE IT IS PRIVATE (claude-config#3582; Dan, by
picker on 2026-11-25). On 2026-11-24 this repository was private for some hours, everything posted
to it passed unread, and it turned public again with work names in two issues. So for a repository
GitHub says is not public, its .github/expected-visibility is read (declared): one that says public
is judged exactly as a public repository is, one that says private or internal, or has no such
file, passes as before. A checkout of the repository the text goes to is read on disk through
lib/expected-visibility.py, the reader the session start notice uses, so the two cannot read the
file differently; for any other repository (--repo, GH_REPO or a gh api path naming one the folder
is no checkout of) GitHub is asked for the copy on its default branch, never the folder's own file.
A declaration that is there and cannot be read or understood (an empty file, a word that is none of
the three, a folder at that path, GitHub failing to hand it over) is refused as cannot tell.

The text judged is the whole command (so a heredoc fed
body is read) and every body, notes or gist file it names that can be read. Since claude-config#2909,
for gh pr and issue commands, gh release and gh api writes (not gh repo or gist), two parts of the
command that are never posted are left out of that (posted_text): a plain cd, unless the command can
read the directory back, and the path after a gh pr or issue command's --body-file or -F, whose file
is judged by its text and refused when it cannot be read.

What the shell puts into that text is judged too (variables_posted): a variable by its value (#2961),
~+, ~- and a pwd substitution by the directory (#2981), and since #2997 every program a command
substitution runs, in the posted text, in an unquoted heredoc body, or in a sh -c, bash -c or eval
string there, by what it prints (prints): echo, printf, date, basename and dirname their own words,
cat the files it reads (cat_files), pwd and the git lookups of the checkout where they run (the
directory's path and its git checkout's directories, remotes and branch, place_text). Any other
program, whose output cannot be read before the command runs, is refused when the command runs from
a work checkout. A name counts as one of those programs only as the shell finds it (trusted_names):
the bare word, in a command that defines no function or alias of it and changes neither PATH, git's
environment nor anything else that decides which program it runs; ./git, a quoted cat or a git
function is another program. A git lookup or a cat is read before the command runs, so from a work
checkout it is refused as cannot be told when anything else the command runs could change what it
reads first (changes_before): a git checkout or remote set-url, gh pr checkout, a script, a file
written. Those two refusals apply only in a work checkout (Dan, 2026-11-15, #3016): one whose path
or git checkout names a work repository (work_checkout, the reading a lookup there is judged by).
From a directory known to name nothing they are not refused as unread (a program whose output cannot
be read is still judged by the folder names it can print, below); where the command cannot be placed,
or a cd or directory option in the substitution takes the program elsewhere, they stay refused.

Three more readings since claude-config#3020. From a directory known to name nothing, a program whose
output cannot be read is still judged by the folder names it can print (listed_names): the entries of
the directory it runs in and of each folder it is handed, and the names a glob in it matches, since
"$(ls ~/apps)" posted the name of every checkout there. A name of those programs that the shell
profile redefines, as a function or alias in a shell snapshot Claude Code sources before every
command (profile_redefines), is refused wherever the command runs, and so is every one of them when
a snapshot cannot be read. And an assignment of a token variable from `gh auth token` alone
(`GH_TOKEN=$(gh auth token -u <account>) gh ...`) sets the account the command runs as: it is left
out of what is judged as posted (token_spans), where before it was refused from a work checkout.

THE NAMES. Read live on every judged command and never written anywhere, so no file on disk lists
them: the work repository list (repos.json in the repo digest, the list lib/lesson-fanout.sh reads,
through each signed in account until one can read it), the owners and repositories in this Mac's dev
update registry (lib/dev-update-registry.js, a file each Mac keeps for itself), every project on the
work MacBook's project list in the global CLAUDE.md (claude-config#2184), and the two built in
organisation hashes of lib/work-names.py. A Mac's own projects.local.txt adds names only where it
says it is the work MacBook's, or says nothing of its Mac and is on the work MacBook, and never
the name of the repository the text is posted to
(claude-config#4852, see "WHOSE LIST THE LOCAL FILE IS" there). The match is that scanner's own rule (its Matcher): a
whole hyphenated run inside a token, in any letter case, and an organisation's login without its
hyphens written as a web or email domain (after an @, or before a dot and a top level domain; as a
bare word it is prose, #2184). Repository names are matched here although
#1568 left them out of the file scan on purpose; this departs from it for public text only (Dan,
2026-11-02, after a repository name leaked), and the file scan and the send scan are unchanged. The
list is read by work_repo_names in lib/work-names.py, the one reader the commit message checks
(work-names.py --work-repos, claude-config#2111) use as well.

CANNOT TELL IS REFUSED (L98, L345): the visibility unreadable under every account, the declaration
of a repository that is not public there but unreadable or stating none of the three (#3582), the list
unreadable, empty or of the wrong shape, the registry unreadable, the project list unreadable or
holding no work MacBook project, a body file the command writes from
something it does not show, a body file a gh api call names that cannot be read, a command that
cannot be read but names a judged gh command, a variable or directory whose value cannot be known,
a program a substitution runs whose output this check cannot read (run from a work checkout or from
where the command cannot be placed, #3016), one a cd or directory option in it takes elsewhere, one run where the command cannot be followed or git cannot read the checkout, a
cat there reading standard input, a redirection, a name the shell changes as it runs (an expansion,
a glob, a tilde) or a file that is missing, not a regular file or past CAT_LIMIT, and the time budget
spent. No registry at all is fine.

The refusal names the name it matched. It goes only to the session, which already holds the command
text the name is in; it is never written to a file or a log.

No override: the remedy is always open, rewrite the text.

WRITES INSIDE A SCRIPT (claude-config#2183). The command hook sees only the Bash command, so a gh
write a Python or shell script makes is invisible to it (on 2026-11-03 a scrub made 239 of them).
So the same rule also runs as the guard on gh: bin/gh, put first on a session's PATH by the
SessionStart hook gh-guard-path.sh, calls this module with --gh <real gh> -- <its arguments>. That
mode judges the real argument list, refuses with exit 1 and withholds the matched name (a script's
error output can land in a log), and otherwise execs the real gh with its exit code unchanged. A
body read from standard input is copied to a temporary file, judged there, and handed to the real
gh unchanged. Any exception refuses. Both modes take the guard off PATH at import, so the gh this
module runs for its own reads is the real one.

GH ALIASES (Dan, on #2183). A command whose first word is not one of gh's own commands is read as
an alias from gh alias list and judged as what it expands to, with gh's $N substitution and the
leftover arguments appended; a shell alias is judged as its shell text. The refusal says which alias
it went through. The guard refuses a possible alias whose list cannot be read (cannot tell); the
command hook passes it, as it did before, since the guard refuses it when it runs.

A SESSION WITHOUT THE GUARD. Every session running when this ships, and any session whose env file
does not put the guard first on PATH, keeps exactly the checks it had: refusing scripts there would
stop merge-when-ready.sh, so every merge on both Macs, until each session restarted. The command
hook tells it once (a stamp per session id under WN_SCRIPTS_NOTICE_DIR) that gh writes inside
scripts are not checked until a new session starts. Not covered at all: gh run by its absolute path,
a script that rewrites PATH, and curl or an API library.

PROGRAMS GH STARTS (claude-config#2207). The real gh is handed the guard first on PATH, so a gh that
a shell alias's command, a pager, an editor or git runs meets the guard again. What the guard cannot
stand in front of is refused (program_refusal): a gh extension, gh copilot, and an alias naming
another alias.

TEXT NOT ON THE COMMAND LINE (claude-config#2326), for a public repository: --editor is refused (gh
runs the editor with no terminal and posts what it wrote), and so is gh pr create --fill unless both
a title and a body are given. gh pr create with no --head is judged with what it may push: the
branch's name and the messages of the commits no remote holds. gh repo create --push is judged with
the whole history it sends, unless the new repository is private or internal. gh repo sync into a
public destination from a --source that is not public is refused, since those commits are not here
to read.

Seams (tests): WORK_NAMES_EXTRA_HASHES, WORK_NAMES_REGISTRY_READER and WORK_NAMES_PROJECT_LIST,
read by lib/work-names.py;
WN_PUBLISH_BUDGET_SECONDS, the whole run's time for GitHub (35, against a hook timeout of 45);
WN_SHELL_SNAPSHOTS, the folder of shell snapshots profile_redefines reads (snapshots_dir);
WN_SCRIPTS_NOTICE_DIR and WN_SESSION_ENV_DIR, read by check-work-names-publish.sh for the notice.
"""
import glob
import importlib.util
import json
import os
import re
import shlex
import sys
import tempfile

sys.dont_write_bytecode = True
_HERE = os.environ.get("GATE_DIR") or os.path.dirname(os.path.abspath(__file__))


_GUARD_DIR = os.path.realpath(os.path.join(_HERE, "bin"))


def _without_guard(path):
    """PATH without the guard on gh (bin/gh, claude-config#2183), so the gh this gate runs for its own
    reads is the real one: through the guard, every one of them would start this gate again."""
    return ":".join(d for d in (path or "").split(":") if d and os.path.realpath(d) != _GUARD_DIR)


def _with_guard_first(path):
    """PATH with the guard first, for the real gh the guard hands a command to (claude-config#2207).
    gh runs a shell alias's command, an extension, a pager, an editor and git with its own PATH
    (measured on gh 2.89.0), so a gh any of them runs meets the guard again, not the real gh."""
    return ":".join([_GUARD_DIR] + [d for d in _without_guard(path).split(":") if d])


_CALLER_PATH = os.environ.get("PATH")
os.environ["PATH"] = _without_guard(_CALLER_PATH)


def _load(name, path):
    spec = importlib.util.spec_from_file_location(name, path)
    if spec is None or spec.loader is None:
        raise ImportError("cannot load %s" % path)
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


scan = _load("gh_issue_scan", os.path.join(_HERE, "gh_issue_scan.py"))
field = _load("issue_field_gate", os.path.join(_HERE, "issue_field_gate.py"))
wn = _load("work_names", os.path.join(_HERE, "lib", "work-names.py"))
# The one reader of a repository's .github/expected-visibility, which the session start notice
# (repo-visibility-notice.sh) reads through as well (claude-config#3582).
ev = _load("expected_visibility", os.path.join(_HERE, "lib", "expected-visibility.py"))

KINDS = frozenset(scan.BODY_FILE_COMMANDS | {("pr", "review")})
API_ENDPOINT = re.compile(r"^/?repos/([^/\s]+)/([^/\s?#]+)/(?:issues|pulls|comments)(?:[/?#]|$)")
PLACEHOLDER = re.compile(r"^(?:\{owner\}|\{repo\}|:owner|:repo)$")
CRUDE_API = re.compile(r"\bgh\b[^\n]*\bapi\b[^\n]*repos/\S*/(?:issues|pulls|comments)")
BUDGET = float(os.environ.get("WN_PUBLISH_BUDGET_SECONDS") or 35)

HEAD = "WORK NAME IN PUBLIC TEXT"
REMEDY = ("Scrub it: rewrite the text without the work organisation or repository (say \"a work "
          "repository\"), then run the command again. Public pull requests, issues, comments, release "
          "notes, gists and repository descriptions never name work organisations or repositories "
          "(claude-config#2105, #2398).")


# gh, the budget, the accounts and the work repository list are read by lib/work-names.py, the one
# reader the commit message checks use too (claude-config#2111).
CannotTell = wn.CannotTell
GH = wn.GitHub(BUDGET)
_gh = GH.run
_tokens = GH.tokens


_VIS = {}


def visibility(slug, cwd, gh_repo):
    """-> (nameWithOwner, visibility) of the repository a command posts to, or raises CannotTell."""
    key = (slug, cwd if not slug else None, gh_repo)
    if key in _VIS:
        return _VIS[key]
    argv = ["gh", "repo", "view"] + ([slug] if slug else []) + ["--json", "nameWithOwner,visibility"]
    extra = {"GH_REPO": gh_repo} if gh_repo and not slug else None
    last = ""
    for tok in _tokens():
        ok, out, err = _gh(argv, cwd, tok, extra)
        if ok:
            try:
                got = json.loads(out)
                _VIS[key] = (str(got["nameWithOwner"]), str(got["visibility"]).upper())
                return _VIS[key]
            except (ValueError, KeyError, TypeError):
                last = "gh repo view answered with something that is not its JSON"
                continue
        last = err or last
    raise CannotTell("could not tell whether %s is public: no signed in account could read it (%s)"
                     % (slug or "this checkout's repository", last[:200]))


_NAMES = []


def _unsaid(_note):
    return None


def names():
    """-> (Matcher, work owners, odd names), read once per run, or raises CannotTell. A local
    project list that is not read as the work MacBook's (claude-config#4852) is written to stderr
    under the command hook, where check-work-names-publish.sh shows it only beside a judge that
    failed. The guard on gh does not write it: its error output is the calling script's, and a
    script that captures gh's error output together with its answer, to take a new issue's address
    from it, would be handed the sentence as part of that address. The message checks
    (work-names.py --work-repos) and check-project-list.sh are where a person reads it."""
    if not _NAMES:
        _NAMES.append(wn.work_repo_names(GH, say=_unsaid if _WITHHOLD else wn.on_stderr))
    return _NAMES[0]


def find(text, matcher, odd):
    """The first listed name the text holds, or None."""
    low = (text or "").lower()
    for token in wn.TOKEN.findall(low):
        hit = matcher.match(token)
        if hit:
            return hit[1]
    return wn.odd_hit(low, odd) or matcher.domain(low)


def _env_value(name, envs, place):
    for w in reversed(envs or []):
        if w.startswith(name + "="):
            return w.split("=", 1)[1]
    if place is not None:
        if place.vars.get(name):
            return place.vars[name]
        return (place.environ or {}).get(name) or None
    return os.environ.get(name) or None


def _work_owner(owner):
    matcher, owners, _odd = names()
    owner = (owner or "").lower()
    return bool(owner) and (owner in owners or wn.sha(owner) in matcher.hashes)


DECLARATION_QUERY = ("query($owner:String!,$name:String!){repository(owner:$owner,name:$name){nameWithOwner "
                     "object(expression:\"HEAD:%s\"){__typename ... on Blob{text isBinary isTruncated}}}}"
                     % ev.PATH)
_DECLARED = {}
_AS_DECLARED = {}


FIX_THE_FILE = ("Put the file right (its first line that is not a comment must be public, private or "
                "internal), then run the command again")
READ_IT_AGAIN = "Run the command again once the file can be read"


def _undeclared(full, vis, why, then=READ_IT_AGAIN):
    """CannotTell for a repository whose declaration is there, or may be, and could not be read or
    understood. then: what changes that, by which of the two it was."""
    return CannotTell("could not tell whether %s, which is %s on GitHub today, says it is meant to be "
                      "public: %s. Text posted to a repository that declares itself public is judged even "
                      "while it is not public (claude-config#3582), so this is refused rather than passed "
                      "unjudged. %s" % (full, vis, why, then))


def _declared_on_github(full, vis):
    """What the default branch of full holds at .github/expected-visibility, asked of GitHub: one of
    ev.VALUES, or None when no such file is there. Raises CannotTell for anything else.

    One GraphQL read that names the repository back, through each signed in account in turn, so no
    file there is said only by an account that could see the repository: a plain 404 reads the same
    for a missing file as for a private repository the account cannot see. The shapes were measured
    on 2026-11-26: a Blob with its text, a Tree for a folder, null for no such path, and a null
    repository with an error for a repository that cannot be resolved."""
    owner, _sep, name = full.partition("/")
    words = ["gh", "api", "graphql", "-f", "query=" + DECLARATION_QUERY, "-f", "owner=" + owner,
             "-f", "name=" + name]
    last = ""
    for tok in _tokens():
        ok, out, err = _gh(words, None, tok, None)
        if not ok:
            last = err or last
            continue
        try:
            repo = json.loads(out)["data"]["repository"]
            named = str(repo["nameWithOwner"])
            found = repo["object"]
        except (ValueError, KeyError, TypeError):
            last = "gh api answered with something that is not the repository's JSON"
            continue
        if named.lower() != full.lower():
            last = "gh api answered about another repository"
            continue
        if found is None:
            return None
        if not isinstance(found, dict) or found.get("__typename") != "Blob":
            raise _undeclared(full, vis, "its %s on GitHub is there but is not a file" % ev.PATH, FIX_THE_FILE)
        if found.get("isBinary") or found.get("isTruncated") or not isinstance(found.get("text"), str):
            raise _undeclared(full, vis, "GitHub did not hand over the whole text of its %s" % ev.PATH,
                              FIX_THE_FILE)
        value = ev.parse(found["text"])
        if value is None:
            raise _undeclared(full, vis, ev.NOT_ONE_OF, FIX_THE_FILE)
        return value
    raise _undeclared(full, vis, "no signed in account could read its %s from GitHub (%s)"
                      % (ev.PATH, last[:200]))


def declared(full, vis, cwd):
    """What full, a repository that is not public today, says its visibility is meant to be
    (claude-config#3582): one of ev.VALUES, or None when it states nothing. Raises CannotTell when a
    declaration is there, or may be, and cannot be read or understood.

    The declaration read is the one of the repository the text goes to. When cwd is in a checkout
    whose origin is that repository, it is the checkout's own file, read as the session start notice
    reads it (lib/expected-visibility.py: the working tree's copy from the checkout's root, a
    worktree's own, else origin's default branch as last fetched), with no call. For any other
    repository (--repo or GH_REPO naming one this folder is no checkout of, a folder in no checkout,
    an origin this cannot read) the folder's file says nothing about it, so GitHub is asked for the
    copy on that repository's default branch."""
    co = ev.checkout(cwd or os.getcwd())
    # git not answering which checkout this is, or what its origin is, is never read as a folder that
    # is no checkout of the repository: that would ask GitHub in the place of a checkout whose own
    # file may say public where GitHub's copy does not (the lessons review of 3a7131c).
    if co is not None and (co.top is None or co.origin_state == ev.ORIGIN_SILENT):
        raise _undeclared(full, vis, "%s, so whether the command runs in a checkout of %s, whose own %s "
                          "would be the one to read, could not be told"
                          % (co.why if co.top is None else "git did not answer in time for the origin of "
                             "the checkout the command runs in to be read", full, ev.PATH))
    here = co is not None and co.slug is not None and co.slug.lower() == full.lower()
    key = (full.lower(), co.top if here else None)
    if key in _DECLARED:
        return _DECLARED[key]
    if not here:
        value = _declared_on_github(full, vis)
    elif co.state == ev.SILENT:
        raise _undeclared(full, vis, co.why)
    elif co.state in (ev.UNREADABLE, ev.UNKNOWN):
        # The guard withholds the path as it withholds the name: a script's error output can land in a
        # log, and a checkout's path can hold a name (claude-config#2909).
        where = "the checkout it ran in" if _WITHHOLD else "the checkout at %s" % co.top
        raise _undeclared(full, vis, "%s, in %s" % (co.why, where), FIX_THE_FILE)
    else:
        value = co.value
    _DECLARED[key] = value
    return value


def published(slug, cwd, gh_repo):
    """The repository's full name when text posted there is judged, else None: a public repository,
    or one that is not public today and declares itself public in its .github/expected-visibility
    (Dan, 2026-11-25, claude-config#3582), in both cases one no work owner owns. A repository that is
    not public and states nothing, or states private or internal, passes as before, without the list
    ever being read. Raises CannotTell as visibility and declared do."""
    full, vis = visibility(slug, cwd, gh_repo)
    if vis != "PUBLIC":
        if declared(full, vis, cwd) != "public":
            return None
        _AS_DECLARED[full] = vis
    if _work_owner(full.split("/", 1)[0]):
        return None
    return full


def standing(full):
    """How a refusal describes the repository published() named: public, or judged as public by its
    own declaration while it is not."""
    if full in _AS_DECLARED:
        return ("a repository that is %s on GitHub today and says in its %s that it is meant to be "
                "public, so text posted to it is judged as public text (claude-config#3582)"
                % (_AS_DECLARED[full], ev.PATH))
    return "a public repository"


def judge(what, slug, cwd, gh_repo, command, bodies, unseen=(), place=None):
    """None when it may post, else the reason. bodies: [(shown as, text, None when hidden, or a
    function returning the text, called only for a public repository)]. unseen: clauses saying what
    else the command posts that cannot be read (claude-config#2326), each refused for a public one."""
    full = published(slug, cwd, gh_repo)
    if full is None:
        return None
    return judge_public(what, "to %s, %s," % (full, standing(full)), command, bodies, unseen, place,
                        posted_to=full)


def judge_public(what, to, command, bodies, unseen=(), place=None, posted_to=None):
    """judge() once the text is known to be public: to says where it posts, "to o/x, a public
    repository," or "as a public gist," (claude-config#2398). posted_to: the repository it posts
    to, whose own name is not a work name for being on the work MacBook's project list
    (wn.posting_to, claude-config#4852)."""
    matcher, _owners, odd = names()
    if posted_to:
        matcher, odd = wn.posting_to(matcher, odd, posted_to)
    hit = find(command, matcher, odd)
    if hit:
        return "%s posts %s and its text names %s." % (what, to, _shown(hit))
    # Each variable the posted text expands, by its value where the command runs (#2961).
    unread = []
    for shown, value, why in variables_posted(command, place):
        if why:
            unread.append("with %s in its text, which %s, so whether its value names a work organisation "
                          "or repository cannot be told. Write the value out in the command." % (shown, why))
            continue
        hit = find(value, matcher, odd)
        if hit:
            return "%s posts %s and its text %s." % (what, to, _expanded(shown, hit))
    unseen = list(unseen) + unread
    for shown, text in bodies:
        if callable(text):
            text = text()
        if text is None:
            return ("%s posts %s from %s, which this command writes from something it does not show, so "
                    "whether it names a work organisation or repository cannot be told. Write the text "
                    "with a heredoc in the command, or to a file first." % (what, to, shown))
        hit = find(text, matcher, odd)
        if hit:
            return "%s posts %s and %s names %s." % (what, to, shown, _shown(hit))
    for clause in unseen:
        return "%s posts %s %s" % (what, to, clause)
    return None


# Text gh posts that is not on its command line (claude-config#2326), each form measured on gh 2.89.0
# in a throwaway repository against a local stand in for GitHub. With no terminal, gh issue comment
# --editor and gh pr comment --editor run the editor and post what it wrote (gh issue create and gh pr
# create refuse --editor there), and gh pr create aborts rather than push an unpushed branch, which it
# does push when it can ask where to.
EDITOR_FLAGS = ("--editor", "-e")
FILL_FLAGS = ("--fill", "-f", "--fill-first", "--fill-verbose")
TITLE_FLAGS = ("--title", "-t")
BODY_FLAGS = ("--body", "-b", "--body-file", "-F")
EDITED = ("with text an editor program wrote (--editor), which this check cannot read, so whether it "
          "names a work organisation or repository cannot be told. Write the text with --body or "
          "--body-file instead.")
FILLED = ("with a title or body gh fills from commit messages (--fill), which this check does not read, "
          "so whether it names a work organisation or repository cannot be told. Give --title and "
          "--body (or --body-file) instead; given both, gh uses them over --fill.")
# gh repo new is read as gh repo create by the reader (lib/shell-words.py gh_long_form, #2398).
REPO_CREATE = frozenset({("repo", "create")})
REPO_SYNC = ("repo", "sync")
# Public text posted outside pull requests and issues (claude-config#2398): release notes and titles,
# a public gist's files and description, and a public repository's description, homepage and topics.
RELEASE = frozenset({("release", "create"), ("release", "edit")})
GIST_CREATE = ("gist", "create")
GIST_EDIT = ("gist", "edit")
REPO_EDIT = ("repo", "edit")
NOTES_FILE_FLAGS = ("--notes-file", "-F")
BODY_FILE_FLAGS = ("--body-file", "-F")
GENERATED = ("with notes GitHub writes from the pull requests and commits it includes (--generate-notes), "
             "which this check cannot read, so whether they name a work organisation or repository cannot "
             "be told. Write the notes with --notes or --notes-file instead.")
FROM_TAG = ("with notes taken from the tag's annotation or its commit's message (--notes-from-tag), which "
            "this check does not read, so whether they name a work organisation or repository cannot be "
            "told. Write the notes with --notes or --notes-file instead.")
# gh reads the notes from standard input for `--notes-file -` (its help, gh 2.89.0); the guard reads
# those bytes when gh runs, but the command hook sees only the command (claude-config#2430).
NOTES_STDIN = ("with notes from standard input (--notes-file -) that the command does not show, which this "
               "check cannot read here, so whether they name a work organisation or repository cannot be "
               "told. Write the notes with a heredoc in the command, or name the file with --notes-file.")
NOTES_UNREAD = ("with notes from standard input (--notes-file -), and what it is fed could not be read from "
                "the command (%s), so whether they name a work organisation or repository cannot be told.")
# The same for a pull request's, issue's or comment's body from `--body-file -` (claude-config#2443).
BODY_STDIN = ("with a body from standard input (--body-file -) that the command does not show, which this "
              "check cannot read here, so whether it names a work organisation or repository cannot be "
              "told. Write the body with a heredoc in the command, or name the file with --body-file.")
BODY_UNREAD = ("with a body from standard input (--body-file -), and what it is fed could not be read from "
               "the command (%s), so whether it names a work organisation or repository cannot be told.")
# A file written by a stage that redirects standard input more than once holds whatever the shell fed
# it last, never reliably the text the command shows (claude-config#2469).
MIXED_INPUT = ("from %s, which this command writes from more than one redirection of standard input (a "
               "heredoc, <, <<<, <& or <>), and the shell feeds it only the last, so what the file holds "
               "cannot be told from the command. Write it from one heredoc instead.")
GIST_STDIN = ("from standard input (it names no file, or names -), which this check cannot read here, so "
              "whether it names a work organisation or repository cannot be told. Name the file instead.")
GIST_EDIT_STDIN = ("with a file's new text from standard input (-), which this check cannot read here, so "
                   "whether it names a work organisation or repository cannot be told. Name the file instead.")
# gh gist edit opens an editor on the gist's file unless it is given a file to take the new text from,
# or adds or removes a file (its help, gh 2.89.0); --desc alone is not counted as saying no editor
# runs, the reading that refuses more (claude-config#2412).
GIST_EDITOR = ("with text an editor program can write (it names no file to take the new text from), which "
               "this check cannot read, so whether it names a work organisation or repository cannot be "
               "told. Name the file holding the new text after the gist, or add it with --add.")
UNREAD_FILE = ("from %s, which could not be read (%s), so whether it names a work organisation or "
               "repository cannot be told.")
# gh gist create's flags that take a value, so the word after one is never a file.
GIST_VALUES = frozenset(("--desc", "-d", "--filename", "-f"))
# gh gist edit's flags that take a value, so the word after one is never the gist or a file.
GIST_EDIT_VALUES = frozenset(("--add", "-a", "--desc", "-d", "--filename", "-f", "--remove", "-r"))
# gh repo edit's flags that take a value, so the word after one is never the repository's name.
REPO_EDIT_VALUES = frozenset(("--description", "-d", "--homepage", "-h", "--add-topic", "--remove-topic",
                              "--default-branch", "--squash-merge-commit-message", "--visibility"))
# Every gh command this gate judges, as (sub, act).
JUDGED = KINDS | REPO_CREATE | {REPO_SYNC} | RELEASE | {GIST_CREATE, GIST_EDIT, REPO_EDIT}
# gh repo create's flags that take a value, so the word after one is never the repository's name.
REPO_CREATE_VALUES = frozenset(("--description", "-d", "--homepage", "-h", "--team", "-t", "--template",
                                "-p", "--gitignore", "-g", "--license", "-l", "--source", "-s",
                                "--remote", "-r"))
REPO_SYNC_VALUES = frozenset(("--branch", "-b", "--source", "-s"))


def _given(args, flags):
    """Whether any of flags is written in args, alone or as --flag=value. A value that looks like one
    of them counts as one, the reading that refuses more, never less."""
    return any(a in flags or (a.startswith("--") and a.split("=", 1)[0] in flags) for a in args)


def _positionals(args, valued):
    """The words no flag takes. A lone - is one of them, as gh reads it (standard input)."""
    out, skip = [], False
    for a in args:
        if skip:
            skip = False
        elif a.startswith("-") and a != "-":
            skip = a in valued
        else:
            out.append(a)
    return out


def _git(where, *args, reading="what would be pushed"):
    import subprocess
    try:
        return subprocess.run(["git", "-C", where or os.getcwd()] + list(args), capture_output=True,
                              text=True, errors="replace", timeout=20)
    except (OSError, subprocess.SubprocessError) as e:
        raise CannotTell("git could not be run to read %s (%s)" % (reading, type(e).__name__))


def pushed_text(where, history):
    """The text a push gh makes from where would publish: the names of the refs it pushes and the
    messages of the commits it sends. history False: the current branch and the commits no remote ref
    holds, what gh pr create pushes; True: every commit HEAD reaches, what gh repo create --push sends
    to a new repository, or every ref of a bare one, which it mirrors.

    "" when where is no git checkout or HEAD is on no branch, since gh pushes nothing from there.
    Raises CannotTell when git cannot list the commits."""
    r = _git(where, "rev-parse", "--is-bare-repository")
    if r.returncode != 0:
        return ""
    if r.stdout.strip() == "true":
        refs = _git(where, "for-each-ref", "--format=%(refname:short)")
        names_, revs = (refs.stdout if refs.returncode == 0 else None), ["--all"]
    else:
        b = _git(where, "symbolic-ref", "--quiet", "--short", "HEAD")
        if b.returncode != 0:
            return ""
        names_ = b.stdout
        if _git(where, "rev-parse", "--verify", "--quiet", "HEAD").returncode != 0:
            return "branch %s" % names_
        revs = ["HEAD"] if history else ["HEAD", "--not", "--remotes"]
    log = _git(where, "log", "--format=%B%x00", *revs)
    if names_ is None or log.returncode != 0:
        raise CannotTell("git could not list the commits a push from %s would send (%s)"
                         % (where, (log.stderr or "for-each-ref failed").strip()[:200]))
    return "branch %s\n%s" % (names_, log.stdout)


def judge_repo_create(what, args, where, command, place=None):
    """gh repo create's own text, its name, description and homepage, is public on the new repository
    (claude-config#2398), and --push sends the whole history to it (#2326). Judged unless the
    repository is made private or internal, or a work owner's. A variable in that text is judged by
    its value, and refused where its value cannot be read, as judge_public does (#2961)."""
    if _given(args, ("--private", "--internal")):
        return None
    name = (_positionals(args, REPO_CREATE_VALUES) or [""])[0]
    if "/" in name and _work_owner(name.split("/", 1)[0]):
        return None
    matcher, _owners, odd = names()
    shown = name or "a new repository"
    hit = find(command, matcher, odd)
    if hit:
        return "%s makes %s, a public repository, and its text names %s." % (what, shown, _shown(hit))
    for var, value, why in variables_posted(command, place):
        if why:
            return ("%s makes %s, a public repository, with %s in its text, which %s, so whether its value "
                    "names a work organisation or repository cannot be told. Write the value out in the "
                    "command." % (what, shown, var, why))
        hit = find(value, matcher, odd)
        if hit:
            return "%s makes %s, a public repository, and its text %s." % (what, shown, _expanded(var, hit))
    if not _given(args, ("--push",)):
        return None
    source = os.path.expanduser((scan.flag_values(args, "--source", "-s") or ["."])[-1])
    if not os.path.isabs(source):
        source = os.path.normpath(os.path.join(where or os.getcwd(), source))
    hit = find(pushed_text(source, True), matcher, odd)
    if hit:
        return ("%s --push publishes the history of %s to %s, a public repository, and its branch names "
                "or commit messages name %s." % (what, source, shown, _shown(hit)))
    return None


def judge_repo_sync(what, args, where):
    """gh repo sync with a destination copies the source's commits into it on GitHub (#2326). Their
    messages are not here to read, so a public destination takes them only from a public source, whose
    commits are public already. With no destination it updates this checkout and writes nothing to
    GitHub; with no source the source is the destination's parent, and GitHub keeps every fork of a
    private repository private, so a public destination's parent is public."""
    dest = _positionals(args, REPO_SYNC_VALUES)
    sources = scan.flag_values(args, "--source", "-s")
    if not dest or not sources:
        return None
    full = published(dest[0], where, None)
    if full is None:
        return None
    src, vis = visibility(sources[-1], where, None)
    if vis == "PUBLIC":
        return None
    return ("%s copies the commits of %s, which is not public, into %s, %s, and their "
            "messages cannot be read here, so whether they name a work organisation or repository cannot "
            "be told." % (what, src, full, standing(full)))


# The one letter flags that take a value, per command whose repository _repo_of reads, from each
# command's own help on gh 2.89.0 (FLAGS and INHERITED FLAGS), so a cluster such as `-dR o/x` is read
# as gh reads it, a letter at a time until one takes the rest (claude-config#2423).
SHORT_VALUES = {
    ("issue", "create"): frozenset("abFlmpTtR"),
    ("issue", "edit"): frozenset("bFmtR"),
    ("issue", "comment"): frozenset("bFR"),
    ("pr", "create"): frozenset("aBbFHlmprTtR"),
    ("pr", "edit"): frozenset("BbFmtR"),
    ("pr", "comment"): frozenset("bFR"),
    ("pr", "review"): frozenset("bFR"),
    ("release", "create"): frozenset("nFtR"),
    ("release", "edit"): frozenset("nFtR"),
}


def _repo_of(kind, args, envs, place):
    """(slugs, GH_REPO) a gh pr, issue or release command posts to: every repository its --repo (-R)
    names, written alone or inside clustered short flags (`-dR o/x`, claude-config#2423), the last
    first since gh takes the last, else GH_REPO. Every one is judged (judge_repos), so a word read as
    a repository that gh reads as something else can only refuse more. A command missing from
    SHORT_VALUES has every cluster holding R read as naming one, the reading that refuses more."""
    slugs = []
    for s in reversed(scan.flag_values(args, "--repo", "-R", clustered=True,
                                       takes_value=SHORT_VALUES.get(tuple(kind)))):
        if s not in slugs:
            slugs.append(s)
    return slugs, (None if slugs else _env_value("GH_REPO", envs, place))


def judge_repos(what, slugs, cwd, gh_repo, command, bodies, unseen=(), place=None):
    """judge() for each repository a command may post to (_repo_of): the first refusal, else None."""
    for slug in slugs or [None]:
        why = judge(what, slug, cwd, gh_repo, command, bodies, unseen, place)
        if why:
            return why
    return None


def _body_files(args, command, place, flags, clustered=False):
    """field.body_files, with one more state for this gate alone: "mixed" for a file the command
    writes from a stage that redirects standard input more than once (scan.mixed_input_writes,
    claude-config#2469), which the issue field gate reads as shown and this gate refuses. A write is
    matched to the file as body_files matches it: where both land, else by spelling."""
    out = field.body_files(args, command, place, flags, clustered=clustered)
    if not any(state in ("shown", "text") for _w, state, _d in out):
        return out
    try:
        mixed = scan.mixed_input_writes(command, place.start, place.environ)
    except scan.Unreadable as e:
        # evaluate stops at a command the scan cannot read, so this is not expected; if it happens the
        # file is refused as one whose writer could not be read, never judged from the command.
        raise CannotTell("what writes the file it posts from could not be read (%s)" % e)
    if not mixed:
        return out
    marked = []
    for word, state, detail in out:
        if state in ("shown", "text"):
            path = scan.resolve_path(word, place)[0]
            if any((lands == path if lands and path else field._same_path(target, word))
                   for target, lands in mixed):
                state, detail = "mixed", None
        marked.append((word, state, detail))
    return marked


def _file_bodies(args, command, place, flags, shown_as):
    """(bodies, unseen) for the files a command posts from, named by flags (field.body_files' rule):
    the text of one read from disk, None for one this command writes from something it does not show,
    and a clause for one written from more than one redirection of standard input (claude-config#2469).
    One whose text is in the command (written from text it shows, or standard input) is judged with
    the command; one missing or unreadable is refused here with a clause of its own (claude-config#2909),
    for a release's notes file as well as a body file. One named inside clustered short flags
    (`-dF body.md`) is read too (claude-config#2412)."""
    bodies, unseen = [], []
    for word, state, detail in _body_files(args, command, place, flags, clustered=True):
        # The guard withholds the path as it withholds the name: a script's error output can land in a
        # log, and the path can hold the name (a notes folder named after a work project, #2909).
        label = ("the file given to %s" % shown_as) if _WITHHOLD else "%s %s" % (shown_as, word)
        if state == "hidden":
            bodies.append((label, None))
        elif state == "text":
            bodies.append((label, detail))
        elif state == "mixed":
            unseen.append(MIXED_INPUT % label)
        elif state in ("missing", "unreadable"):
            # A file that cannot be read is refused here, in a message of its own, never passed as clean
            # (claude-config#2909): a gh pr or issue body file's path is no longer judged (posted_text),
            # so this is what stops one that is not there. A release notes file's path is still judged.
            unseen.append(UNREAD_FILE % (label, "it is missing or empty, or its path cannot be worked out"
                                         if _WITHHOLD else detail))
    return bodies, unseen


def judge_release(kind, what, args, envs, place, where, command, posted=None):
    """gh release create and edit post their title and notes on the release page (claude-config#2398):
    --notes on the command line, --notes-file read here, and the notes gh has GitHub generate or takes
    from the tag refused in a public repository, since this check cannot read them."""
    slugs, gh_repo = _repo_of(kind, args, envs, place)
    bodies, unseen = _file_bodies(args, command, place, NOTES_FILE_FLAGS, "--notes-file")
    unseen += ([GENERATED] if _given(args, ("--generate-notes",)) else []) + \
              ([FROM_TAG] if _given(args, ("--notes-from-tag",)) else [])
    if _reads_stdin(args, NOTES_FILE_FLAGS):
        more, unread = _stdin_bodies(kind, command, place, NOTES_FILE_FLAGS, NOTES_STDIN, NOTES_UNREAD)
        bodies += more
        unseen += unread
    return judge_repos(what, slugs, where, gh_repo, command if posted is None else posted, bodies, unseen, place)


def _reads_stdin(args, flags):
    """Whether a gh command takes the file flags name (long, short) from standard input: `--notes-file -`
    or `-F -` (which scan.flag_values passes over as a flag with no value), `--notes-file=-`, `-F-`, or
    a `-` after a clustered short flag (`-dF -`, `-dF-`)."""
    pairs = zip(args, args[1:])
    return any(a in flags and b == "-" for a, b in pairs) or \
        "-" in scan.flag_values(args, *flags, clustered=True)


def _stdin_bodies(kind, command, place, flags, stdin_clause, unread_clause):
    """(bodies, unseen) for the text gh reads from standard input for the file flag flags names:
    release notes (`--notes-file -`, claude-config#2430) and a pull request's, issue's or comment's
    body (`--body-file -`, claude-config#2443). Text the command shows is judged with the command and
    adds nothing; a file fed in with `<` is read as a named file is; anything else is stdin_clause, as
    is a command reading standard input that scan.stdin_feeds does not find (one a shell runs from a
    string). Every command of kind reading standard input counts, the reading that refuses more, and
    fewer found by stdin_feeds than scan_gh_in_context finds is refused, so one whose text is shown
    never stands in for one run from a string beside it (the lessons review of #2430). The guard on
    gh (gh_main) reads the bytes only for a lone `-`; it judges a command with no redirection, so the
    `--body-file=-` and `-F-` it did not read are refused here as hidden."""
    try:
        feeds = [f for f in scan.stdin_feeds(command, {kind}) if _reads_stdin(f[1], flags)]
        every = [f for f in scan.scan_gh_in_context(command, place.start, dict(place.environ or {}), {kind})
                 if _reads_stdin(f[1], flags)]
    except scan.Unreadable as e:
        return [], [unread_clause % e]
    if not feeds or len(feeds) < len(every):
        return [], [stdin_clause]
    bodies, unseen = [], []
    for _kind, _args, state, detail in feeds:
        if state == "hidden":
            unseen.append(stdin_clause)
        elif state == "file":
            shown_as = "the file %s fed to it on standard input" % detail
            for word, got, why in _body_files([flags[0], detail], command, place, flags):
                if got == "hidden":
                    bodies.append((shown_as, None))
                elif got == "text":
                    bodies.append((shown_as, why))
                elif got == "mixed":
                    unseen.append(MIXED_INPUT % shown_as)
                elif got in ("missing", "unreadable"):
                    unseen.append(UNREAD_FILE % (shown_as, why))
    return bodies, unseen


def _gist_public(args):
    """Whether gh gist create makes the gist public: --public or -p, alone or among other one letter
    flags (`-wp`). A value that reads as one counts as one, the reading that judges more, never less."""
    return _given(args, ("--public", "-p")) or any(
        a.startswith("-") and not a.startswith("--") and "p" in a[1:] for a in args)


def judge_gist(what, args, place, command):
    """gh gist create --public publishes its files and description to anyone (claude-config#2398). A
    secret gist is unlisted and judged as private. The files are read here; one this command writes
    from something it does not show, one that cannot be read (a pattern gh expands itself included),
    and standard input when no file is named are refused, since their text cannot be read."""
    if not _gist_public(args):
        return None
    files = _positionals(args, GIST_VALUES)
    # A `-` is standard input, which only the guard reads (it hands the gate a file holding those
    # bytes); here it cannot be read, alone or beside named files.
    unseen = [GIST_STDIN] if not files or "-" in args else []
    bodies, unread = _gist_files(files, command, place)
    return judge_public(what, "as a public gist,", command, bodies, unseen + unread, place)


def _gist_files(files, command, place):
    """(bodies, unseen) for the local files a gist command posts: the text of each read from disk, None
    for one this command writes from something it does not show, and for one that is not there or
    cannot be read a clause saying so (L11: the command never wrote it). Standard input (-) is the
    caller's to judge, and a file written from text the command shows is judged with the command."""
    named = []
    for f in files:
        named += ["--file", f]
    bodies, unseen = [], []
    for word, state, detail in _body_files(named, command, place, ("--file",)):
        if state == "text":
            bodies.append(("the file %s" % word, detail))
        elif state == "mixed":
            unseen.append(MIXED_INPUT % ("the file %s" % word))
        elif state == "hidden":
            bodies.append(("the file %s" % word, None))
        elif state in ("missing", "unreadable"):
            unseen.append(UNREAD_FILE % ("the file %s" % word, detail or "it is not a file"))
    return bodies, unseen


_GISTS = {}


def gist_public(gist):
    """Whether the gist (its id) is public, read from GitHub with each signed in account in turn, or
    raises CannotTell."""
    if gist in _GISTS:
        return _GISTS[gist]
    last = ""
    for tok in _tokens():
        ok, out, err = _gh(["gh", "api", "gists/%s" % gist], None, tok, None)
        if ok:
            try:
                got = json.loads(out)["public"]
            except (ValueError, KeyError, TypeError):
                last = "gh api answered with something that is not the gist's JSON"
                continue
            if isinstance(got, bool):
                _GISTS[gist] = got
                return got
            last = "gh api gave the gist's public field as %r" % (got,)
            continue
        last = err or last
    raise CannotTell("could not tell whether the gist %s is public: no signed in account could read it (%s)"
                     % (gist, last[:200]))


def judge_gist_edit(what, args, place, command):
    """gh gist edit posts a gist's new description, a file it adds and a file's new text, all public
    on a public gist (claude-config#2412); a secret gist is unlisted and judged as private, as gh gist
    create's is. The gist is the first word that is no flag's (an id or its address), the file to take
    the new text from the second. Text an editor writes and standard input are refused on a public
    gist, since this check cannot read them."""
    named = _positionals(args, GIST_EDIT_VALUES)
    if not named:
        raise CannotTell("it names no gist, so whether the gist it edits is public could not be told")
    gist = named[0].split("#", 1)[0].rstrip("/").split("/")[-1]
    if not gist_public(gist):
        return None
    adds = scan.flag_values(args, "--add", "-a", clustered=True)
    files = adds + named[1:2]
    unseen = [GIST_EDIT_STDIN] if "-" in files else []
    if not files and not scan.flag_values(args, "--remove", "-r", clustered=True):
        unseen.append(GIST_EDITOR)
    bodies, unread = _gist_files([f for f in files if f != "-"], command, place)
    return judge_public(what, "as a public gist,", command, bodies, unseen + unread, place)


def judge_repo_edit(what, args, envs, place, where, command):
    """gh repo edit sets a repository's description, homepage and topics, which are public on a public
    repository (claude-config#2398). Its repository is the one named, else this checkout's.

    --visibility public makes a repository public, publishing every file, commit and issue it holds,
    none of which this check can read, so it is refused for one not yet public that no work owner owns
    (claude-config#2412), which is where its text would be judged once public."""
    named = _positionals(args, REPO_EDIT_VALUES)
    slug = named[0] if named else None
    gh_repo = None if slug else _env_value("GH_REPO", envs, place)
    if "public" in [v.lower() for v in scan.flag_values(args, "--visibility")]:
        full, vis = visibility(slug, where, gh_repo)
        if vis != "PUBLIC" and not _work_owner(full.split("/", 1)[0]):
            return ("%s makes %s public, publishing every file, commit and issue it holds, which this check "
                    "cannot read, so whether any of it names a work organisation or repository cannot be "
                    "told. Check the repository first: `python3 %s %s --since <when it was last public, or "
                    "when it was made, as an ISO time with its zone>` reads what was posted to it since "
                    "then (issues, pull requests, comments, reviews, commit messages, releases and the "
                    "earlier revisions GitHub still holds, not its files) against this check's own lists, "
                    "and says what it could not reach (claude-config#3582). Then change its visibility "
                    "yourself." % (what, full, os.path.join(_HERE, "lib", "posted-text-scan.py"), full))
    return judge(what, slug, where, gh_repo, command, [], place=place)


# The command hook names the name it matched: only the session sees it, and the session already holds
# the text. The guard on gh (--gh) withholds it, since a script's error output can land in a log.
_WITHHOLD = []


def _shown(hit):
    return "a work organisation or repository" if _WITHHOLD else "`%s`" % hit


def _read(word, cwd, read_by="a gh api call sends"):
    path = os.path.expanduser(word)
    if not os.path.isabs(path):
        path = os.path.join(cwd or os.getcwd(), path)
    try:
        with open(path, encoding="utf-8", errors="replace") as f:
            return f.read()
    except OSError as e:
        raise CannotTell("%s, the file %s, cannot be read (%s)" % (word, read_by, e.strerror or e))


def api_writes(command, cwd):
    """Each gh api write to an issues, pulls or comments endpoint, as (slug or None, files it sends).

    The files are read by evaluate, inside the try that turns CannotTell into a reason, so a file
    that cannot be read refuses with that reason rather than crashing the gate."""
    out = []
    pipelines, _ = scan._stages(command)
    for stages in pipelines:
        if not isinstance(stages, list):
            continue
        for words, _redirects, _heredocs in stages:
            found = scan.gh_command(words)
            if not found or found[0] != "api":
                continue
            args = list(found[2]) + list(found[3])
            if not scan.api_writes(args):
                continue
            target = None
            for a in args:
                m = API_ENDPOINT.match(a) if not a.startswith("-") else None
                if m:
                    target = m
                    break
            if not target:
                continue
            o, r = target.group(1), target.group(2)
            slug = None if PLACEHOLDER.match(o) or PLACEHOLDER.match(r) else "%s/%s" % (o, r)
            files = [v.split("=@", 1)[1] for v in scan.flag_values(args, "--field", "-F") if "=@" in v]
            files += scan.flag_values(args, "--input")
            out.append((slug, [p for p in files if p != "-"], args))
    return out


def _api_places(command, cwd):
    """Each gh api command scan_gh_in_context reads, in order, as [words, Place, taken], so a write's
    variables are judged with what the command set before it and its cd. Empty when it cannot read."""
    try:
        return [[found, place, False] for _kind, found, _envs, place
                in scan.scan_gh_in_context(command, cwd, dict(os.environ), {("api", "")})]
    except scan.Unreadable:
        return []


def _api_place(args, places, cwd):
    """Where the next gh api write with these words runs: the first of places not yet taken with the same
    words, so two writes worded alike each get their own (the lessons review of ce9f5b1). A bare Place,
    which knows only the environment, when the two readers do not agree on the command: its variables
    are then refused as unset rather than judged from the wrong place."""
    for entry in places:
        if not entry[2] and entry[0] == args:
            entry[2] = True
            return entry[1]
    return scan.Place(cwd, dict(os.environ))


# gh's own top level commands, with the other names gh answers to for them, its help topics, its hidden
# credits command and the completion commands of the library it is built on (each read from gh 2.89.0:
# gh help, the ALIASES of each command's help, and `gh <word> --help`). gh never lets an alias or an
# extension shadow one, so only a first word outside this set can be an alias (claude-config#2183) or
# an extension (#2207). A word missing here is asked about as an alias and, when it is not one, refused
# as an extension, never passed unjudged.
# The other names (a11y, cs, ext and the rest) come from the reader's one list of them, GH_GROUP_ALIASES
# in lib/shell-words.py (claude-config#2398).
BUILTIN = frozenset("""accessibility actions agent-task alias api attestation auth browse cache codespace
completion config copilot credits environment exit-codes extension formatting gist gpg-key help issue
label licenses mintty org pr preview project reference release repo ruleset run search secret ssh-key
status variable version workflow __complete __completeNoDesc""".split()) | frozenset(scan.GH_GROUP_ALIASES)
# The command whose exec subcommand runs an extension by name, under each of its names.
EXTENSION = frozenset({"extension"} | {a for a, long in scan.GH_GROUP_ALIASES.items() if long == "extension"})
# What gh copilot takes without starting the Copilot CLI.
COPILOT_OWN = frozenset(("--help", "-h", "--remove"))
CANNOT_SEE = ("a program that can write to GitHub with no gh in between for the guard to stand in front "
              "of, so whether it names a work organisation or repository cannot be told")


def program_refusal(args, in_alias=False):
    """The reason, when gh given args (its own name left off, any alias already expanded) would start a
    program the guard cannot see into, else None (claude-config#2207). in_alias: args are an alias's
    expansion, so an alias they name is one inside an alias; otherwise an alias found here stands
    behind a flag, since expand_alias expands one written first (the lessons review of #2398).

    An extension (a word that is neither gh's own command nor an alias, or gh extension exec) and the
    Copilot CLI that gh copilot starts can each write to GitHub through the API with no gh the guard
    could judge, so both are refused. Any gh a program gh starts runs meets the guard again, since the
    real gh is handed the guard first on PATH, so those need nothing here.

    The command is read past the flags written in front of it, as gh reads it (gh_command, #2398):
    `gh -R o/x notely` runs the extension notely, and read from its first word it was a flag, passed."""
    found = scan.gh_command(["gh"] + list(args)) if args else None
    if not found or not found[0]:
        return None
    # A group's other name reads as the group (ext is extension); a word that is no name of gh's own
    # is read as written, since gh lets no alias or extension shadow one of its commands.
    word, act, front, after = found[0], found[1], list(found[2]), list(found[3])
    if word in EXTENSION:
        if act == "exec":
            return "gh %s exec runs a gh extension, %s." % (word, CANNOT_SEE)
        return None
    if word == "copilot":
        own = front + ([act] if act else []) + after
        if own and all(a in COPILOT_OWN for a in own):
            return None
        return "gh copilot starts the GitHub Copilot CLI, %s." % CANNOT_SEE
    if word in BUILTIN:
        return None
    if word in aliases():
        if not in_alias:
            flags = [w for w in front if w.startswith("-")]
            return ("gh %s is a gh alias written behind the %s %s, where this check does not expand it, "
                    "so what it runs cannot be told. Write the alias first, before any flag."
                    % (word, "flags" if len(flags) > 1 else "flag", " ".join(flags)))
        return ("gh %s is another gh alias, which gh does not expand inside an alias (measured on gh "
                "2.89.0), so what it runs cannot be told." % word)
    return ("gh %s is neither one of gh's own commands nor a gh alias, so it runs a gh extension, %s."
            % (word, CANNOT_SEE))
ALIAS_LINE = re.compile(r"^([^\s:]+): (.*)$")
_ALIASES = []


def _alias_value(raw):
    if raw.startswith("'") and raw.endswith("'") and len(raw) >= 2:
        return raw[1:-1].replace("''", "'")
    if raw.startswith('"') and raw.endswith('"') and len(raw) >= 2:
        return json.loads(raw)
    if raw[:1] in ("'", '"', "|", ">", "&", "*", "!", "[", "{"):
        raise ValueError("a value written in a form this reader does not read: %s" % raw[:40])
    return raw


def aliases():
    """-> {name: expansion}, from `gh alias list`, read once per run, or raises CannotTell.

    gh prints each alias as YAML: `name: value`, the value quoted when it must be, or a block
    (`|-`) on the indented lines after it. Anything else is not read as a guess."""
    if _ALIASES:
        return _ALIASES[0]
    ok, out, err = _gh(["gh", "alias", "list"], None, None, None)
    if not ok:
        raise CannotTell("the gh aliases could not be read (%s)" % (err or "gh alias list failed")[:200])
    got, lines, i = {}, out.splitlines(), 0
    try:
        while i < len(lines):
            line = lines[i]
            i += 1
            if not line.strip():
                continue
            m = ALIAS_LINE.match(line)
            if not m:
                raise ValueError("a line that is not an alias: %s" % line[:40])
            name, raw = m.group(1), m.group(2).strip()
            if raw in ("|", "|-"):
                block = []
                while i < len(lines) and (lines[i].startswith(" ") or not lines[i].strip()):
                    block.append(lines[i])
                    i += 1
                pad = min((len(b) - len(b.lstrip(" ")) for b in block if b.strip()), default=0)
                got[name] = "\n".join(b[pad:] for b in block).rstrip("\n") + ("\n" if raw == "|" else "")
            else:
                got[name] = _alias_value(raw)
    except ValueError as e:
        raise CannotTell("the gh aliases could not be read: %s" % e)
    _ALIASES.append(got)
    return got


def expand_alias(args):
    """-> (alias name, the gh command text it runs, gh's arguments it runs or None for a shell alias)
    when args (gh's arguments, the program's own name left off) run an alias, else None.

    gh's own expansion: $1, $2 ... take the arguments after the alias name, and the arguments no
    placeholder took go on the end. A shell alias (`!...`) is the shell command with the arguments
    after it, so their text is judged with it. Raises CannotTell when the first word could be an
    alias and the aliases cannot be read."""
    if not args or args[0].startswith("-") or args[0] in BUILTIN:
        return None
    table = aliases()
    if args[0] not in table:
        return None
    expansion, rest = table[args[0]], list(args[1:])
    if expansion.startswith("!"):
        return args[0], expansion[1:] + (" " + shlex.join(rest) if rest else ""), None
    extra = []
    for n, a in enumerate(rest, 1):
        if "$%d" % n in expansion:
            expansion = expansion.replace("$%d" % n, a)
        else:
            extra.append(a)
    try:
        words = shlex.split(expansion)
    except ValueError as e:
        raise CannotTell("the gh alias %s expands to text that cannot be read (%s)" % (args[0], e))
    return args[0], shlex.join(["gh"] + words + extra), words + extra


def alias_runs(command):
    """Each gh alias the command runs: [(alias name, the command it runs, with any assignments in
    front of it)]. Raises CannotTell as expand_alias does."""
    out = []
    pipelines, _ = scan._stages(command)
    for stages in pipelines:
        if not isinstance(stages, list):
            continue
        for words, _redirects, _heredocs in stages:
            if not scan.gh_command(words):
                continue
            # gh's own arguments are the shared reader's words for the command from the program's
            # name on (claude-config#1188), never a search of the words for the name: the words in
            # front of those are the assignments and runners it passed over.
            rest, _ = scan._sw.command_rest(scan._sw.rejoin(words))
            own = scan._sw.command_words(rest)
            front = [w for w in words[:len(words) - len(own)] if scan.ASSIGNMENT.match(w)]
            got = expand_alias(own[1:])
            if got:
                out.append((got[0], " ".join([shlex.quote(w) for w in front] + [got[1]])))
    return out


def _word_spans(text):
    """[(word, start, end)] for one simple command's text, quotes removed as the shell removes them, or
    None for anything past plain words: an operator or redirection, a substitution, a backquote, a
    comment, a quote left open. None is never an error, only "judge this command as written"."""
    out, i, n = [], 0, len(text)
    while i < n:
        if text[i] in " \t\n":
            i += 1
            continue
        if text[i] == "#":
            return None
        start, val = i, []
        while i < n and text[i] not in " \t\n":
            c = text[i]
            if c in ";&|<>()`":
                return None
            if c == "$" and text[i + 1:i + 2] == "(":
                return None
            if c == "'":
                j = text.find("'", i + 1)
                if j < 0:
                    return None
                val.append(text[i + 1:j])
                i = j + 1
            elif c == '"':
                i += 1
                while i < n and text[i] != '"':
                    if text[i] == "`" or (text[i] == "$" and text[i + 1:i + 2] == "("):
                        return None
                    if text[i] == "\\" and i + 1 < n and text[i + 1] in '"\\':
                        val.append(text[i + 1])
                        i += 2
                    else:
                        val.append(text[i])
                        i += 1
                if i >= n:
                    return None
                i += 1
            elif c == "\\":
                if i + 1 >= n or text[i + 1] == "\n":
                    return None
                val.append(text[i + 1])
                i += 2
            else:
                val.append(c)
                i += 1
        out.append(("".join(val), start, i))
    return out


# What in a command can read back the directory a cd entered: ANY expansion, never a list of the ones
# known to (three review rounds each found another: $OLDPWD, then $_ and ${DIRSTACK[0]}). So a $ of
# any kind (a variable, a substitution), a backquote, pwd and dirs, and the tilde forms the shell
# expands to the directory (~+ and ~-, and ~N for the directory stack).
READS_DIR = re.compile(r"\$|`|\bpwd\b|\bdirs\b|~[-+0-9]")


# A token for another account (claude-config#3020). `GH_TOKEN=$(gh auth token -u <account>) gh ...` is
# how the global rules say to run gh as another signed in account without switching the active one,
# and from a work checkout it was refused: the substitution was read as a program whose output is
# posted. An assignment of one of the variables gh reads a token from, whose whole value is one
# `gh auth token` with only its account and host options, sets the account the command runs as: gh
# prints a token there, which goes into the variable and nowhere else. So the assignment is left out
# of what is judged as posted, the account it names included (token_spans). The variable read back
# into posted text is still refused, as set from something only running the command can tell.
TOKEN_VARS = ("GH_TOKEN", "GITHUB_TOKEN", "GH_ENTERPRISE_TOKEN", "GITHUB_ENTERPRISE_TOKEN")
# The assignment by its shape alone: one $( ) holding plain words, with no quote, expansion, operator,
# path or substitution inside. Which command those words are is read by the shared reader
# (prints_token), never matched here (lib/word-position-scan.py).
TOKEN_SET = re.compile(r"(?<![^\s;&|(){}])(?:%s)=(\"?)(\$\(([A-Za-z0-9 \t._=-]*)\))\1(?![^\s;&|)])"
                       % "|".join(TOKEN_VARS))
TOKEN_VALUED = ("-u", "--user", "-h", "--hostname")
TOKEN_VALUE = r"[A-Za-z0-9][A-Za-z0-9._-]*"


def prints_token(inner):
    """Whether the words of a substitution are gh printing the token of an account: its auth token
    action as the shared reader finds it (tool_read in lib/shell-words.py), with nothing written in
    front of the action, and after it only an account or a host (-u, --user, -h, --hostname, each
    with a plain value) and --secure-storage."""
    found = scan._sw.tool_read(scan._sw.command_words(inner))
    # Only gh has an action, so auth then token is gh's (git's action is always empty).
    if not found or (found[1], found[2]) != ("auth", "token") or found[3]:
        return False
    after, k = list(found[4]), 0
    while k < len(after):
        w = after[k]
        if w in TOKEN_VALUED and k + 1 < len(after) and re.fullmatch(TOKEN_VALUE, after[k + 1]):
            k += 2
        elif w == "--secure-storage" or re.fullmatch(r"(?:%s)=%s" % ("|".join(TOKEN_VALUED), TOKEN_VALUE), w):
            k += 1
        else:
            return False
    return True


def token_spans(command, parts):
    """[(start, end)] in command for each assignment that only sets the account gh runs as (the
    comment above), given the parts lib/shell-words.py cut command into. It counts only where it is
    an assignment as the shell reads one: among the assignments in front of a command's name or
    standing alone, or an operand of export and the like given nothing but assignments and names; with
    the substitution written directly in it, in double quotes exactly when the value opens with one;
    and only while gh still runs gh (trusted_names, and no shell snapshot redefining it). Anything
    else is left in, and judged as before."""
    if not any(v + "=" in command for v in TOKEN_VARS) or "auth" not in command:
        return []
    if "gh" not in trusted_names(command, among={"gh"}) or "gh" in profile_redefines()[0]:
        return []
    spans = []
    for part in parts:
        start = part["start"]
        text = command[start:part["end"]]
        rest, _assigns = scan._sw.command_rest(text)
        if not text.endswith(rest):
            continue
        head = len(text) - len(rest)  # where the command's own name starts, past its assignments
        sets = False
        if rest.strip():
            words = scan._sw.command_words(
                TOKEN_SET.sub(lambda m: " " if prints_token(m.group(3)) else m.group(0), rest))
            sets = bool(words) and words[0] in SETS_VARS and _sets_vars(words)
        inner = {(s - start, e - start): q for s, e, q in part.get("inner") or ()}
        for m in TOKEN_SET.finditer(text):
            if inner.get((m.start(2), m.end(2))) is not bool(m.group(1)) or not prints_token(m.group(3)):
                continue
            if m.end() <= head or (sets and m.start() >= head):
                spans.append((start + m.start(), start + m.end()))
    return spans


def posted_text(command, keep_cds=None):
    """command as it is judged for what it posts (claude-config#2909): the text of every plain cd, and
    the path after each --body-file or -F of a gh pr or issue command, blanked out. Neither is posted:
    a cd's directory is where the command runs, and a body file is judged by what it holds, read by
    _file_bodies, which refuses one it cannot read. On 2026-11-13 a report filed from a work project
    was refused for the project's name in its notes folder path and in a cd into its checkout, while
    its title and its file named nothing. An assignment that only sets the account gh runs as is
    blanked too, whatever else its command holds (token_spans, claude-config#3020).

    Only a simple command made of plain words is touched, and only when those words are exactly the
    ones the shared reader (lib/shell-words.py) cuts from it, so a reading the two disagree on leaves
    the command judged as written. A cd or gh with a substitution, a redirection, a heredoc or a
    variable assignment in front is judged whole, as before; so is a body file named inside clustered
    short flags (`-dF path`) or as `-Fpath`. Anything that goes wrong here returns command unchanged:
    blanking less can only refuse more.

    A cd is left in whenever anything in the command could read back the directory it entered and
    post it (READS_DIR): any $ expansion, a backquote, pwd, dirs, ~+ or ~-, as in
    `cd <checkout> && gh issue create --title "$(basename $PWD)"` (the lessons review of #2909).
    keep_cds False blanks every plain cd whatever else the command holds, for variables_posted, which
    judges $PWD by the directory the cd entered rather than by the cd's own words (#2961)."""
    try:
        parts = []
        found = scan._sw.commands(command, parts=parts)
        blank = token_spans(command, parts)
        keep_cd = bool(READS_DIR.search(command)) if keep_cds is None else keep_cds
        for _entry, part in zip(found, parts):
            if part.get("inner") or part.get("openers"):
                continue
            start, end = part["start"], part["end"]
            text = command[start:end]
            spans = _word_spans(text)
            if not spans or [w for w, _s, _e in spans] != scan._sw.shell_tokens(text):
                continue
            words = [w for w, _s, _e in spans]
            if words[0] == "cd" and not keep_cd and scan._sw.cd_target(text) is not None:
                blank.append((start + spans[0][1], start + spans[-1][2]))
                continue
            got = scan.gh_command(words)  # None for anything but gh, read the one shared way
            if not got or got[0] not in ("pr", "issue") or tuple(got[:2]) not in KINDS:
                continue
            files = set(scan.flag_values(words[1:], *BODY_FILE_FLAGS))
            for k, (w, s, e) in enumerate(spans):
                if w in BODY_FILE_FLAGS and k + 1 < len(spans) and spans[k + 1][0] in files \
                        and spans[k + 1][0] != "-":
                    blank.append((start + spans[k + 1][1], start + spans[k + 1][2]))
                elif w.startswith("--body-file=") and w[len("--body-file="):] in files and w != "--body-file=-":
                    blank.append((start + s, start + e))
        out = list(command)
        for s, e in blank:
            out[s:e] = [" "] * (e - s)
        return "".join(out)
    except Exception:  # noqa: BLE001  the reader failing leaves the whole command judged, never less
        return command


# A variable in posted text (claude-config#2961). Its spelling names nothing, so `--title "$X"` passed
# while the shell posted X's value, a work checkout's path for $CLAUDE_PROJECT_DIR on the work MacBook.
# Each expansion the shell makes is judged by its value: from an assignment earlier in the command or
# the environment every Bash call starts from (gh_issue_scan.UNSET says why that is the one), and
# refused where neither holds it. What the shell leaves as text is not an expansion: single quotes, an
# escaped $, a quoted heredoc's body, a comment.
PARAM_NAME = re.compile(r"[A-Za-z_][A-Za-z0-9_]*")
# One character parameters whose value is a number, a flag set, or the command's own words (the
# arguments of a function or script), which the name check already reads as written. Not $_, the
# last word of the command before, which can be a body file's path or a cd's directory, words this
# check does not judge as posted (the lessons review of 6bb51da).
SHOWN_PARAMS = frozenset("0123456789@*#?-$!")


def _param_at(text, i):
    """The parameter expansion a $ at text[i] starts, as (name, shown, end): name "" for one whose value
    is shown or a number (SHOWN_PARAMS, a length), None for a form this check does not work out (an
    operator, an index, indirection). None when it starts none: $( and $(( are read on as text."""
    nxt = text[i + 1:i + 2]
    if nxt == "{":
        k = text.find("}", i + 2)
        if k < 0:
            return None, text[i:], len(text)
        inner, shown = text[i + 2:k], text[i:k + 1]
        if inner in SHOWN_PARAMS or inner.isdigit() or (inner[:1] == "#" and (
                PARAM_NAME.fullmatch(inner[1:]) or inner[1:] in ("@", "*"))):
            return "", shown, k + 1
        if PARAM_NAME.fullmatch(inner):
            return inner, shown, k + 1
        return None, shown, k + 1
    m = PARAM_NAME.match(text, i + 1)
    if m:
        return m.group(0), text[i:m.end()], m.end()
    if nxt and nxt in SHOWN_PARAMS:
        return "", text[i:i + 2], i + 2
    return None


# The directory read back with no cd before it (claude-config#2981). ~+, ~- and a pwd substitution
# were judged by their spelling, so a title of ~+ or "$(pwd)" run from a work checkout posted its path.
# Each is an expansion of the directory, named as variables_posted judges it: PWD where the command
# runs, OLDPWD the one before, PHYSICAL the first with its symbolic links resolved (pwd -P).
PHYSICAL = "PWD -P"
# A substitution that is pwd alone, the directory it prints known: $(pwd), `pwd`, with -L or -P.
PWD_SUBST = re.compile(r"\$\(\s*pwd(?:\s+-([LP]))?\s*\)|`\s*pwd(?:\s+-([LP]))?\s*`")
# pwd or dirs as a word anywhere else in a substitution, whose output this check cannot work out:
# $(pwd | tr a-z A-Z), $(cd .. && pwd), and pwd run by another word, $(command pwd), $(env pwd),
# $(builtin pwd) (the lessons review of 913e483). Any such word, not one starting a command, since
# what runs it cannot be listed; $(echo pwd) is refused with them. Each word is read with its quoting
# removed, so \pwd, 'pwd' and p\wd, which the shell runs as pwd, are seen too (the lessons review of
# 5d2a327).
DIR_WORDS = frozenset({"pwd", "dirs"})
WORD_BEFORE = " \t\n;&|(`{"
WORD_END = " \t\n;&|()<>`"
# The same in an unquoted heredoc body, read a line at a time from the substitution's opening, so
# quotes there are text: a pwd or dirs word, or a directory tilde prefix, on the rest of that line.
DIR_IN_SUBST = re.compile(r"(?:\$\(|`)[^\n]*?(?<=[\s;&|(`{=])(?:['\"\\]?(?:pwd|dirs)(?![\w.-])"
                          r"|~(?:[+-][0-9]*|[0-9]+)(?=$|[\s/;&|()<>`]))")
# A tilde prefix the shell expands to a directory, measured in bash 3.2 and zsh 5.9 (2026-11-14): at
# the start of a word, unquoted, and ended by the word's end or a slash. ~+ and ~- are the directory
# and the one before; with a number they are directory stack entries, which this check does not follow.
TILDE_DIR = re.compile(r"~([+-]?)([0-9]*)(?=$|[\s/;&|()<>`])")
TILDE_BEFORE = " \t\n;&|()<>`="


def _plain_word(text, i):
    """The word starting at text[i] with its quotes and backslashes removed, or None when it holds an
    expansion (a $), whose value is judged on its own."""
    out, n = [], len(text)
    while i < n and text[i] not in WORD_END:
        c = text[i]
        if c == "$":
            return None
        if c == "\\":
            out.append(text[i + 1:i + 2])
            i += 2
            continue
        if c not in "'\"":
            out.append(c)
        i += 1
    return "".join(out)


def _dir_subst_at(text, i):
    """A pwd substitution starting at text[i] (a $ or a backquote), as (name, shown, end), else None."""
    m = PWD_SUBST.match(text, i)
    if not m:
        return None
    return (PHYSICAL if "P" in (m.group(1), m.group(2)) else "PWD"), m.group(0), m.end()


def _tilde_at(text, i):
    """The directory tilde prefix at text[i], unquoted, as (name, shown, end), else None: name None for
    a directory stack entry. A ~ alone (the home directory) or ~user is no directory this reads."""
    if i and text[i - 1] not in TILDE_BEFORE:
        return None
    m = TILDE_DIR.match(text, i)
    if not m or not (m.group(1) or m.group(2)):
        return None
    if m.group(2):
        return None, m.group(0), m.end()
    return ("PWD" if m.group(1) == "+" else "OLDPWD"), m.group(0), m.end()


def _heredoc_bodies(text, i, pending, out):
    """Read the bodies of the heredocs a line opened, starting at text[i], adding the expansions of each
    unquoted one to out. Returns where the text goes on."""
    n = len(text)
    for marker, strip, quoted in pending:
        while i < n:
            j = text.find("\n", i)
            end = n if j < 0 else j
            line = text[i:end]
            i = n if j < 0 else j + 1
            if (line.lstrip("\t") if strip else line) == marker:
                break
            k = 0
            while not quoted and k < len(line):
                if line[k] == "\\":
                    k += 2
                    continue
                got = _dir_subst_at(line, k) if line[k] in "$`" else None
                if got:
                    out.append(got[:2])
                    k = got[2]
                    continue
                if (line.startswith("$(", k) or line[k] == "`") and DIR_IN_SUBST.match(line, k):
                    out.append((None, "a substitution reading the directory"))
                got = _param_at(line, k) if line[k] == "$" else None
                if got:
                    out.append(got[:2])
                    k = got[2]
                else:
                    k += 1
    return i


def expansions(text):
    """Every parameter expansion the shell makes in text, in order, as (name, shown) (_param_at), and
    every read of the directory: ~+ and ~- (_tilde_at), a pwd substitution (_dir_subst_at), and as
    (None, shown) pwd or dirs run any other way inside a substitution (claude-config#2981).

    Quotes are followed as the shell follows them, a $( or backquote opening a context of its own, so
    the body of `--body "$(cat <<'EOF' ... EOF)"` is read as the quoted heredoc it is."""
    out, i, n = [], 0, len(text)
    frames = [[False, 0, None]]   # [inside double quotes, open parentheses, what closes the frame]
    pending = []
    while i < n:
        frame = frames[-1]
        c = text[i]
        if len(frames) > 1 and not frame[0] and text[i - 1] in WORD_BEFORE and c not in WORD_BEFORE:
            word = _plain_word(text, i)
            if word in DIR_WORDS:
                out.append((None, "a substitution running %s" % word))
        if c == "\\":
            i += 2
            continue
        got = _dir_subst_at(text, i) if c == "$" or (c == "`" and frame[2] != "`") else None
        if got:
            out.append(got[:2])
            i = got[2]
            continue
        if c == "$" and text.startswith("$(", i):
            frames.append([False, 0, ")"])
            i += 2
            continue
        if c == "~" and not frame[0]:
            got = _tilde_at(text, i)
            if got:
                out.append(got[:2])
                i = got[2]
                continue
        if c == "`":
            if frame[2] == "`":
                frames.pop()
            else:
                frames.append([False, 0, "`"])
            i += 1
            continue
        if c == "$":
            got = _param_at(text, i)
            if got:
                out.append(got[:2])
                i = got[2]
                continue
            if not frame[0] and text.startswith("$'", i):
                k = i + 2
                while k < n and text[k] != "'":
                    k += 2 if text[k] == "\\" else 1
                i = k + 1
                continue
            i += 1
            continue
        if frame[0]:
            if c == '"':
                frame[0] = False
            i += 1
            continue
        if c == '"':
            frame[0] = True
        elif c == "'":
            k = text.find("'", i + 1)
            i = n if k < 0 else k
        elif c == "(":
            frame[1] += 1
        elif c == ")":
            if frame[1]:
                frame[1] -= 1
            elif frame[2] == ")":
                frames.pop()
        elif c == "#" and (i == 0 or text[i - 1] in " \t\n;&|()"):
            k = text.find("\n", i)
            i = n if k < 0 else k
            continue
        elif c == "<" and text.startswith("<<", i) and not text.startswith("<<<", i):
            op = scan._sw.heredoc_opener(text, i)
            if op:
                pending.append(op[:3])
                i = op[3]
                continue
        elif c == "\n" and pending:
            i = _heredoc_bodies(text, i + 1, pending, out)
            pending = []
            continue
        i += 1
    return out


# What, besides a plain variable this check judges by its value ($PWD and $OLDPWD by the directory),
# can read back the directory a cd entered: $_ (the cd's own argument), a substitution or backquote
# (pwd, basename ., anything run there), pwd, dirs and the tilde forms. READS_DIR, less the plain $.
READS_BACK = re.compile(r"\$_\b|\$\{_\}|\$\(|`|\bpwd\b|\bdirs\b|~[-+0-9]")

# A program a substitution runs (claude-config#2997). Its spelling names nothing, so a title of
# "$(git rev-parse --show-toplevel)" or "$(git remote get-url origin)", run from a work checkout,
# posted the checkout's path or repository and passed. Each program is judged by what it can print
# (prints): echo, printf, date, basename and dirname print their own words, judged as written with
# their expansions judged on their own, and cat reading only a heredoc prints its body, read as text
# itself; cat of files prints the files, read and judged (cat_files); pwd and the git lookups of the
# checkout (PLACE_GIT) print where they run, judged by place_text. Any other program prints what this
# check cannot read before the command runs, so it is refused from a work checkout (the lessons
# review of e4c7d07: head, sed, git log and the like print file text or commit messages; narrowed to
# work checkouts by Dan on 2026-11-15, #3016, in variables_posted). A word the
# shell fills with file names (an unquoted glob) makes a program's output unreadable too.
PRINTS_OWN_WORDS = frozenset({"echo", "printf", "date", "basename", "dirname"})
QUOTED = re.compile(r"'[^']*'|\"(?:[^\"\\]|\\.)*\"")
GLOB = re.compile(r"[*?\[]")
# git lookups whose output is the checkout's place, as (subcommand, the arguments it may take): its
# directories, its remotes, its branch. An argument outside these makes it a program like any other.
REMOTE_NAME = re.compile(r"[A-Za-z0-9_.-]+\Z")
PLACE_GIT = {
    "rev-parse": frozenset({"--show-toplevel", "--show-prefix", "--show-cdup", "--git-dir",
                            "--absolute-git-dir", "--git-common-dir", "--show-superproject-working-tree",
                            "--is-inside-work-tree", "--is-inside-git-dir", "--is-bare-repository",
                            "--path-format=absolute", "--path-format=relative", "--abbrev-ref",
                            "--symbolic-full-name", "--verify", "--quiet", "-q", "HEAD"}),
    "symbolic-ref": frozenset({"--short", "--quiet", "-q", "HEAD"}),
    "branch": frozenset({"--show-current"}),
}
# git's own options in front of a lookup's subcommand, as the shared reader (lib/shell-words.py
# git_read) separates them (#3007): the ones that leave what it prints alone, and the ones that move
# it (-C, --git-dir, --work-tree), which MOVES then refuses as moved. Any other, -c above all, which
# can rewrite a remote's URL as printed, makes it a program like any other.
PLACE_GIT_FRONT = frozenset({"--no-pager", "-P", "--no-optional-locks", "-C", "--git-dir", "--work-tree"})
# What takes a program somewhere this check cannot follow: a cd, pushd or popd in its substitution,
# git's -C, --git-dir or --work-tree, env's -C or --chdir, and git's directory set in the environment.
CHANGES_DIR = frozenset({"cd", "pushd", "popd"})
MOVES = re.compile(r"(?:^|\s)(?:-C|--chdir|--git-dir|--work-tree)(?=[\s=]|$)"
                   r"|\bGIT_(?:DIR|WORK_TREE|COMMON_DIR)=")
# What a program prints, as prints() names it.
OWN, FILES, PLACE, UNREAD = "own words", "files", "place", "unread"
# Which program a name runs (the lessons review of a45f8c1, the four rounds taken together). Every
# round found a spelling where the program and the name the check trusted came apart: a content
# reader under another name, cat behind command or a path, and a path ending in git, which the shared
# reader rightly reads as git for the gates that must see a push and which here let any script pass.
# So one rule for every name trusted above: it counts only as the shell will find it, written as the
# bare word (no path, no quote or backslash), in a command that leaves alone whatever decides which
# program the word runs (trusted_names). Anything else prints what this check cannot read.
TRUSTED = PRINTS_OWN_WORDS | frozenset({"pwd", "cat", "git"})
# What makes a name run something else: a function of it (`name () {`, zsh's `a b () {`, and the
# function keyword, which RESERVED does not pass over), an alias, a table zsh keeps of them, a change
# to where names are looked up or to what the shell or git reads as it starts, a builtin that edits
# the lookup, and a file sourced, which can do any of these.
DEFINES = re.compile(r"[\s({!]*((?:[^\s()<>;&|$`'\"=\\]+[ \t]+)*[^\s()<>;&|$`'\"=\\]+)[ \t]*\([ \t]*\)")
REBINDS = frozenset({"alias", "function", "hash", "enable", "disable", "autoload", "source", ".",
                     "unhash", "zmodload"})
LOOKUP_VARS = frozenset({"PATH", "path", "BASH_ENV", "ENV", "HOME", "XDG_CONFIG_HOME", "functions",
                         "aliases", "galiases", "commands", "builtins"})
ASSIGNED = re.compile(r"([A-Za-z_][A-Za-z0-9_]*)(?:\[[^\]]*\])?\+?=")


def trusted_names(command, depth=0, among=TRUSTED):
    """The names of among (TRUSTED unless given) that still run the program they name anywhere in
    command: all of them, less each one a function or alias in it defines, and none once it changes
    how names are found or how the shell or git starts (LOOKUP_VARS, any GIT_ variable, REBINDS). A
    string an eval, sh -c or env -S there runs is read the same way, and one that cannot be read
    leaves none. What the shell profile defines is not read here (profile_redefines). Raises
    scan._sw.Unreadable."""
    out = set(among)
    for _d, text in scan._sw.commands(command):
        words = scan._sw.command_words(text)
        fn = DEFINES.match(text)
        if fn:
            out -= set(fn.group(1).split())
        if not words:
            continue
        if words[0] in REBINDS:
            if words[0] not in ("alias", "function"):
                return set()
            out -= {w.split("=", 1)[0] for w in words[1:]} | {w.rstrip("(){") for w in words[1:]}
        for w in words:
            m = ASSIGNED.match(w)
            if m and (m.group(1) in LOOKUP_VARS or m.group(1).startswith("GIT_")):
                return set()
        wrap = scan._sw.wrapped_words(words)
        if wrap:
            if wrap[1] is None or depth >= scan._sw.MAX_DEPTH:
                return set()
            out &= trusted_names(wrap[1], depth + 1, among)
    return out


# The shell profile (claude-config#3020). Claude Code runs every Bash command as
# `zsh -c 'source <a shell snapshot> && eval <the command>'`: the snapshot holds the functions and
# aliases of the shell profile as they were when the session started, so a `git () { ... }` or an
# `alias cat=...` there makes the bare name run something else in every command, with nothing in the
# command to show it. Measured on 2026-11-15 (Claude Code on macOS, zsh): a PreToolUse hook is not
# told which snapshot is its session's. Its payload and its environment name none, and the path
# appears only in the zsh -c line the Bash tool starts after the hook has answered. What the hook can
# read is the folder every session's snapshot is written to (shell-snapshots in the Claude Code
# configuration folder, files named snapshot-<shell>-<milliseconds>-<random>.sh). So every snapshot
# there is read, and a name any of them redefines is taken as redefined: a snapshot left by another
# session, or an old one, can only refuse more. A folder that is not there holds no snapshot, and
# then nothing is sourced; one that is there and cannot be read leaves no name trusted.
# A snapshot is zsh's own printing of the profile (`name () {`, `function name {`,
# `alias -- name=value`, one to a line), read a line at a time, in a function's body too: the
# definition forms trusted_names reads in a command (DEFINES, alias, function), and every NAME= on an
# alias line, since a line may define several.
PROFILE_NAMES = TRUSTED | frozenset({"gh"})
SNAPSHOT_FILE = re.compile(r"snapshot-.*\.sh\Z")
PROFILE_ALIAS = re.compile(r"\s*alias\s+(.*)")
PROFILE_ALIAS_NAME = re.compile(r"(?:^|[\s'\"])([^\s='\"]+)=")
PROFILE_FUNCTION = re.compile(r"\s*function\s+([^{(;]+)")
_PROFILE = []


def snapshots_dir():
    """The folder Claude Code writes its shell snapshots to (WN_SHELL_SNAPSHOTS is the tests' seam)."""
    given = os.environ.get("WN_SHELL_SNAPSHOTS")
    if given:
        return given
    home = os.environ.get("CLAUDE_CONFIG_DIR") or os.path.join(os.path.expanduser("~"), ".claude")
    return os.path.join(home, "shell-snapshots")


def profile_defines(text):
    """The names one shell snapshot's text defines as a function or an alias."""
    names = set()
    for line in text.splitlines():
        fn = DEFINES.match(line)
        if fn:
            names |= set(fn.group(1).split())
        fn = PROFILE_FUNCTION.match(line)
        if fn:
            names |= {w.rstrip("(){") for w in fn.group(1).split()}
        alias = PROFILE_ALIAS.match(line)
        if alias:
            names |= set(PROFILE_ALIAS_NAME.findall(alias.group(1)))
    return names


def profile_redefines():
    """(the names of PROFILE_NAMES a shell snapshot redefines, why none can be trusted or None), read
    once per run. Every name when the folder or a snapshot in it cannot be read."""
    if not _PROFILE:
        where, names, why = snapshots_dir(), set(), None
        try:
            files = sorted(f for f in os.listdir(where) if SNAPSHOT_FILE.match(f))
        except FileNotFoundError:
            files = []
        except OSError as e:
            files, why = [], "the folder of shell snapshots could not be read (%s)" % type(e).__name__
        for f in files:
            try:
                with open(os.path.join(where, f), encoding="utf-8", errors="replace") as fh:
                    names |= profile_defines(fh.read())
            except FileNotFoundError:
                continue  # gone since the folder was listed (its session ended): it redefines nothing
            except OSError as e:
                why = "the shell snapshot %s could not be read (%s)" % (f, type(e).__name__)
                break
        _PROFILE.append((set(PROFILE_NAMES) if why else names & PROFILE_NAMES, why))
    return _PROFILE[0]


# What runs beside a posting and changes nothing a git lookup or a cat reads (the lessons review of
# 02a97db): the gh commands that only post, gh api, and a few shell words that do nothing. A git
# lookup and a cat are read before the command runs, so anything else in it may change what they
# read first: a git checkout, switch, remote set-url or config, gh pr checkout or repo sync, a script,
# a build, a file written. That is refused as cannot be told (changes_before), from a work checkout
# only (#3016).
POSTS_ONLY = (JUDGED - REPO_CREATE - {REPO_SYNC}) | {("auth", "token"), ("auth", "status")}
NO_EFFECT = frozenset({"true", "false", ":", "fi", "done", "esac"})
# Setting shell variables changes no file and no checkout (the ones that change which program a name
# runs are trusted_names' to refuse): a command of assignments alone, or export and the like given
# assignments and names.
SETS_VARS = frozenset({"export", "local", "declare", "typeset", "readonly"})
VAR_NAME = re.compile(r"[A-Za-z_][A-Za-z0-9_]*\Z")


def _sets_vars(words):
    """Whether one command's words only set shell variables."""
    if words[0] in SETS_VARS:
        return all(ASSIGNED.match(w) or VAR_NAME.match(w) for w in words[1:])
    return all(ASSIGNED.match(w) for w in words)


def changes_before(command, trusted, depth=0):
    """The first command in command, as written, that can change what a git lookup or a cat reads
    before they run, or None when every one is shown to change nothing: a program prints() trusts
    (trusted, from trusted_names), a cd, pushd or popd (followed as where the command runs), a gh
    command in POSTS_ONLY or gh api, or one of NO_EFFECT; none of them writing a file. A string an
    eval, sh -c or env -S runs is read the same way. Raises scan._sw.Unreadable."""
    for _d, text in scan._sw.commands(command):
        fn = DEFINES.match(text)
        if fn:  # a definition runs nothing; the body's first command, cut with it, is judged as run
            text = text[fn.end():].lstrip(" \t\n{(")
        words = scan._sw.command_words(text)
        if not words or text.strip() in ("}", ")"):
            continue
        writes = [p for p, _a, _s in scan.file_writes(text) if not p.startswith("/dev/")]
        wrap = scan._sw.wrapped_words(words)
        if wrap and not writes:
            if wrap[1] is None or depth >= scan._sw.MAX_DEPTH:
                return text.strip()
            inner = changes_before(wrap[1], trusted, depth + 1)
            if inner:
                return inner
            continue
        gh = scan._sw.gh_command(words)
        inert = (words[0] in CHANGES_DIR or words[0] in NO_EFFECT or _sets_vars(words)
                 or (gh is not None and (gh[0] == "api" or gh[:2] in POSTS_ONLY))
                 or prints(text, trusted) != UNREAD)
        if writes or not inert:
            return text.strip()
    return None


class Ran(str):
    """How a program a substitution runs is shown in a refusal; judged by what it prints, not a value.
    printed is what prints() said it prints."""
    printed = PLACE


def _git_place(read):
    """Whether a git command, as the shared reader gives it ((sub, front, after) from git_read), is a
    lookup of the checkout's place (PLACE_GIT) behind only the options PLACE_GIT_FRONT allows."""
    if read is None:
        return False
    sub, front, args = read
    j = 0
    while j < len(front):
        name = front[j].split("=", 1)[0]
        if name not in PLACE_GIT_FRONT:
            return False
        j += 2 if front[j] in scan._sw.GIT_VALUED else 1
    if sub in PLACE_GIT:
        return all(a in PLACE_GIT[sub] for a in args)
    if sub == "remote":
        if args[:1] == ["get-url"]:
            names = [a for a in args[1:] if a not in ("--push", "--all")]
            return len(names) == 1 and bool(REMOTE_NAME.match(names[0]))
        return all(a in ("-v", "--verbose") for a in args)
    if sub == "config":
        keys = [a for a in args if a not in ("--get", "--get-all", "--local")]
        return len(keys) == 1 and keys[0].lower().startswith("remote.") and "=" not in keys[0]
    return False


def _program(text, trusted):
    """The name the one command text runs, where it is one of trusted written as the shell finds it
    (the bare word, no path, quote or backslash), else None."""
    words = scan._sw.command_words(text)
    rest = text.lstrip()
    name = words[0] if words else ""
    if name not in trusted or not rest.startswith(name) or rest[len(name):len(name) + 1].strip():
        return None
    return name


def prints(text, trusted):
    """What the one command text prints (OWN, FILES, PLACE or UNREAD), as the comment above says.
    trusted: the names that still run what they name in the whole command (trusted_names)."""
    words = scan._sw.command_words(text)
    if not words:
        return OWN
    if GLOB.search(QUOTED.sub("", text)):
        return UNREAD
    name = _program(text, trusted)
    if name is None:
        return UNREAD
    if name in PRINTS_OWN_WORDS:
        return OWN
    if name == "pwd" or _git_place(scan._sw.git_read(words)):
        return PLACE
    if name != "cat":
        return UNREAD
    rest = text.lstrip()
    i, n = 3, len(rest)
    while i < n:
        if rest[i] in " \t\n":
            i += 1
            continue
        op = scan._sw.heredoc_opener(rest, i) if rest.startswith("<<", i) else None
        if not op:
            return FILES
        i = op[3]
    return OWN


def _group_runs(texts, depth, trusted):
    """([(command, what it prints)] for the commands among texts that print more than their own words,
    whether one of them can be taken elsewhere) for the commands of one substitution. A string a
    shell, eval or env -S runs is read as commands of the same substitution; one that cannot be read
    is a program whose output cannot be read, and is taken as moving."""
    runs, moved = [], False
    for text in texts:
        words = scan._sw.command_words(text)
        if (words and words[0] in CHANGES_DIR) or MOVES.search(text):
            moved = True
        wrap = scan._sw.wrapped_words(words) if words else None
        if wrap and wrap[1] is not None:
            try:
                if depth >= scan._sw.MAX_DEPTH:
                    raise scan._sw.Unreadable("wrapped too deep")
                inner = [t for _d, t in scan._sw.commands(wrap[1])]
            except scan._sw.Unreadable:
                runs.append((text, UNREAD))
                moved = True
                continue
            more, went = _group_runs(inner, depth + 1, trusted)
            runs += more
            moved = moved or went
            continue
        printed = prints(text, trusted)
        if printed != OWN:
            runs.append((text, printed))
    return runs, moved


def substitution_runs(text, trusted):
    """[(command, what it prints, moved)] for each command a substitution in text runs that prints
    more than its own words (prints), moved when something in its substitution can take it elsewhere
    (CHANGES_DIR, MOVES). The commands of an unquoted heredoc body's substitutions count
    (claude-config#2053), and so do those of a string a sh -c, bash -c or eval there runs. A
    substitution that is a cd's directory is left out: its output is where the command runs, which
    is judged as that, not posted. A program is taken for what its name says only when its name is
    in trusted, the names the whole command leaves running what they name (trusted_names). Raises
    scan._sw.Unreadable."""
    parts, heredocs, spans = [], [], []
    scan._sw.commands(text, heredocs=heredocs, parts=parts, spans=spans)
    regions = []
    for part in parts:
        if scan._sw.command_words(text[part["start"]:part["end"]])[:1] == ["cd"]:
            continue
        regions += [(s, e) for s, e, _q in part.get("inner") or ()]
    regions += [(s, e) for (quoted, _b, _body), (_o, s, e) in zip(heredocs, spans) if not quoted]
    out = []
    for lo, hi in sorted(set(regions)):
        if any((a, b) != (lo, hi) and a <= lo and hi <= b for a, b in regions):
            continue
        group = [text[p["start"]:p["end"]] for p in parts if lo <= p["start"] and p["end"] <= hi]
        runs, moved = _group_runs(group, 0, trusted)
        # The program a cd takes elsewhere is named before the cd that takes it.
        runs.sort(key=lambda run: scan._sw.command_words(run[0])[:1] in (["cd"], ["pushd"], ["popd"]))
        out += [(run, printed, moved) for run, printed in runs]
    return out


_PLACES = {}


def place_text(where):
    """What a program run in where can print of it, for the name check: the directory's path, as
    given and with its links resolved, and in a git checkout its top level, git directories, the
    superproject's top level, every remote's URL as configured and as git remote -v gives it with
    rewrites applied, and the branch HEAD is on.
    Raises CannotTell when git cannot read the checkout."""
    if where not in _PLACES:
        reading = "the checkout a substitution runs in"
        found = [where, os.path.realpath(where)]
        dirs = _git(where, "rev-parse", "--path-format=absolute", "--git-common-dir", "--absolute-git-dir",
                    reading=reading)
        if dirs.returncode != 0:
            if "not a git repository" not in dirs.stderr:
                raise CannotTell("git could not read the checkout a substitution runs in (%s)"
                                 % (dirs.stderr or "").strip()[:200])
        else:
            remotes = _git(where, "remote", "-v", reading=reading)
            if remotes.returncode != 0:
                raise CannotTell("git could not list the remotes of the checkout a substitution runs in "
                                 "(%s)" % (remotes.stderr or "").strip()[:200])
            found += [dirs.stdout, remotes.stdout]
            # The remotes as configured, before a rewrite, and the branch HEAD is on; each may be absent.
            for args in (("rev-parse", "--show-toplevel"), ("rev-parse", "--show-superproject-working-tree"),
                         ("config", "--get-regexp", r"^remote\."), ("symbolic-ref", "--quiet", "HEAD")):
                got = _git(where, *args, reading=reading)
                found.append(got.stdout if got.returncode == 0 else "")
        _PLACES[where] = "\n".join(found)
    return _PLACES[where]


def work_checkout(place):
    """Whether the command runs from a work checkout (#3016): True when the directory's path or its git
    checkout, as place_text reads them, names a work organisation or repository (find), the reading a
    pwd or a git lookup run there is judged by (#2981, #2997); False when the directory is known and
    names none; None when where the command runs cannot be told (a cd this check cannot follow, or a
    checkout git cannot read), which is never read as a personal checkout. Raises CannotTell when
    the names cannot be read."""
    if not place.cwd:
        return None
    try:
        text = place_text(place.cwd)
    except CannotTell:
        return None
    matcher, _owners, odd = names()
    return find(text, matcher, odd) is not None


# The most of a file cat_files reads: a device or pipe can be read for ever (the lessons review of
# 17059ea), and no posted body comes near this. A file past it is refused, never read in part.
CAT_LIMIT = 1 << 20


def cat_files(command, where):
    """The text of the files a cat in a substitution prints, judged as well as where it runs (the
    lessons review of 028d7e6), or "" for any other program. Raises CannotTell for a file it cannot
    read, standard input, a redirection, or a name the shell changes as it runs (an expansion, a glob,
    a tilde), which this check cannot find."""
    words = scan._sw.command_words(command)
    if words[:1] != ["cat"]:
        return ""
    texts = []
    for word in words[1:]:
        if word.startswith("-") and word != "-":
            continue
        if word == "-" or re.search(r"[$`*?\[~<>]", word):
            raise CannotTell("cat reads %s, which this check cannot find before the command runs" % word)
        path = word if os.path.isabs(word) else os.path.join(where, word)
        if not os.path.isfile(path):
            raise CannotTell("cat reads %s, which is not a regular file this check can read" % word)
        if os.path.getsize(path) > CAT_LIMIT:
            raise CannotTell("cat reads %s, which is larger than the %d bytes this check reads" % (word, CAT_LIMIT))
        texts.append(_read(word, where, "a substitution prints"))
    if not texts:
        raise CannotTell("cat names no file, so it reads standard input, which this check cannot see")
    return "\n".join(texts)


# A folder listing (claude-config#3020). From a directory known to name nothing, a program whose
# output cannot be read posts as it did before #2997 (#3016), and "$(ls ~/apps)" run from a personal
# checkout then posted the name of every checkout beside it, work ones included. So such a program is
# still judged by the folder names it can print (listed_names): the entries of the directory it runs
# in, the entries of each folder one of its words names, and each name an unquoted glob in one
# matches. One level only: what a program finds deeper (ls -R, find with no depth) is not read.
LISTS = "listing"
# The most names read for one program; past it the listing is refused, never read in part.
LIST_LIMIT = 20000
WORD_VAR = re.compile(r"\$(?:\{([A-Za-z_][A-Za-z0-9_]*)\}|([A-Za-z_][A-Za-z0-9_]*))")


def _folder_path(word, place, pattern=False):
    """The path one word of a program names where it runs, or None for a word that names none this
    check can list (an option, a word holding a variable whose value is not known here, which is
    refused on its own as an expansion). A leading ~ is the home directory, ~+ and ~- the directory
    and the one before it, and each $NAME is its value. Raises CannotTell for a word a substitution
    builds or another user's home, which this check cannot work out.

    With pattern, the same path as a glob pattern, or None where the word holds no *, ? or [ of its
    own. The directory the command runs in and the home a tilde stands for are escaped in it: the
    shell matches neither as a pattern, and a [ in one, read as one, matched nothing, so the folder
    the word names was never listed (lessons review at d95ea72)."""
    esc = glob.escape if pattern else (lambda s: s)
    if "$(" in word or "`" in word:
        raise CannotTell("is handed %s, a word built by another substitution, so the folder it may list "
                         "cannot be worked out" % word[:80])
    known = dict(place.environ or {})
    known.update({k: v for k, v in place.vars.items() if isinstance(v, str) and v != scan.RUNTIME})
    missing = [m.group(1) or m.group(2) for m in WORD_VAR.finditer(word)
               if (m.group(1) or m.group(2)) not in known]
    if missing or "$" in WORD_VAR.sub("", word):
        return None
    word = WORD_VAR.sub(lambda m: known[m.group(1) or m.group(2)], word)
    if word.startswith("-") or not word or (pattern and not GLOB.search(word)):
        return None
    head, sep, tail = word.partition("/")
    if head.startswith("~"):
        base = {"~": known.get("HOME"), "~+": place.cwd, "~-": place.previous}.get(head)
        if not base:
            raise CannotTell("is handed %s, a home or directory this check cannot work out" % word[:80])
        word = esc(base) + sep + tail
    return os.path.normpath(os.path.join(esc(place.cwd), word))


def listed_names(command, place, trusted):
    """The folder names a program run where the command does can print, one to a line (the comment
    above). A program that prints only its own words (PRINTS_OWN_WORDS, by a name in trusted) is here
    for a glob in them, and prints the names it matches and no folder's entries: `echo ../*` names the
    folders beside the checkout, never what they hold. Raises CannotTell for a folder it cannot read
    or one holding more than LIST_LIMIT names."""
    own_words = _program(command, trusted) in PRINTS_OWN_WORDS
    folders, names = ([] if own_words else [place.cwd]), []
    for word in scan._sw.command_words(command)[1:]:
        path = _folder_path(word, place)
        if path is None:
            continue
        globbed = _folder_path(word, place, pattern=True)
        found = glob.glob(globbed) if globbed else [path]
        if globbed:
            names += found
        if not own_words:
            folders += [p for p in found if os.path.isdir(p)]
        if len(names) > LIST_LIMIT:
            raise CannotTell("names more than %d files with a glob, which this check does not read" % LIST_LIMIT)
    for folder in dict.fromkeys(folders):
        try:
            names += os.listdir(folder)
        except OSError as e:
            raise CannotTell("can list the folder %s, which this check could not read (%s)"
                             % (folder, type(e).__name__))
        if len(names) > LIST_LIMIT:
            raise CannotTell("can list more than %d names in the folders it is handed, which this check "
                             "does not read" % LIST_LIMIT)
    return "\n".join(names)


def _expanded(shown, hit):
    """How the text a name was found in reached the posted text, for a refusal."""
    if isinstance(shown, Ran) and shown.printed == LISTS:
        return ("has %s, which this check cannot read the output of, and a folder it can list names %s"
                % (shown, _shown(hit)))
    if isinstance(shown, Ran) and shown.printed == FILES:
        return "has %s, and the file it prints names %s" % (shown, _shown(hit))
    if isinstance(shown, Ran):
        return ("has %s, which runs where the command does, and the path or git checkout there names %s"
                % (shown, _shown(hit)))
    return "expands %s, whose value names %s" % (shown, _shown(hit))


def _unworked(text):
    """The expansions in text this check does not work out (expansions' entries with no name)."""
    return [shown for name, shown in expansions(text) if name is None]


def variables_posted(text, place):
    """The variables text expands, judged where the command runs: [(shown, value, None)] for a value
    this check can read, [(shown, None, why not)] for one it cannot. A body file's path is not posted
    (posted_text), so its variables are left out. Neither is a cd's directory, unless something in
    the rest of the command can read it back (READS_BACK), when the cd's own variables are judged too:
    `cd "$X" && gh issue create --title "$(pwd)"` posts X's value (the lessons review of 1029c9f).
    ~+, ~- and a pwd substitution are judged as $PWD and $OLDPWD are, by the directory (#2981).

    Each program a substitution runs that prints more than its own words comes after them, shown as
    a Ran (#2997): (shown, what it prints, None), the files a cat reads (cat_files) or the directory's
    path and git checkout (place_text), or (shown, None, why not) where that cannot be told: a program
    whose output cannot be read, and one a cd or directory option takes elsewhere, among them. From a
    directory known to name nothing (work_checkout False, #3016) a program whose output cannot be read
    and is not taken elsewhere is judged only by the folder names it can print (listed_names, #3020),
    and a lookup or cat is judged as it reads now. A name the shell profile redefines
    (profile_redefines, #3020) is a program whose output cannot be read, refused wherever it runs."""
    place = place if place is not None else scan.Place(None, dict(os.environ))
    out, seen = [], set()
    judged = posted_text(text, keep_cds=False)
    if READS_BACK.search(judged):
        judged = posted_text(text, keep_cds=True)
    for name, shown in expansions(judged):
        if shown in seen or name == "":
            continue
        seen.add(shown)
        if name is None:
            out.append((shown, None, "is a form of expansion this check does not work out"))
        elif name == "_":
            out.append((shown, None, "is the last word of the command before it, which this check does not follow"))
        elif name in ("PWD", "OLDPWD", PHYSICAL):
            where = place.previous if name == "OLDPWD" else place.cwd
            where = os.path.realpath(where) if where and name == PHYSICAL else where
            out.append((shown, where, None) if where else
                       (shown, None, "is a directory this check cannot follow the command to"))
        elif name in place.vars:
            value = place.vars[name]
            if value is None or value == scan.RUNTIME:
                out.append((shown, None, "is set in this command from something only running it can tell"))
            else:
                out.append((shown, value, None))
        elif name in (place.environ or {}):
            out.append((shown, place.environ[name], None))
        else:
            out.append((shown, None, "is not set in this command, nor in the environment every Bash call "
                                     "starts from"))
    if "$(" not in judged and "`" not in judged:
        return out
    # Each program a substitution runs, by where it runs (#2997). A name the shell profile redefines
    # (a function or alias in a shell snapshot, profile_redefines) is not the program it names (#3020).
    try:
        shadowed, profile_unread = profile_redefines()
        trusted = trusted_names(text) - shadowed
        runs = substitution_runs(judged, trusted)
        changer = changes_before(text, trusted) if any(p in (FILES, PLACE) for _c, p, _m in runs) else None
    except Exception as e:  # noqa: BLE001  a reading that fails refuses: what it missed cannot be told
        return out + [(Ran("its command substitutions"), None, "could not be read (%s: %s)"
                       % (type(e).__name__, e))]
    # A program whose output cannot be read, and a lookup or cat beside something that can change what
    # it reads, are refused only where the command may run from a work checkout (Dan, 2026-11-15,
    # #3016). From a directory known to name nothing (work_checkout False) they are no longer refused
    # as unread, but a program whose output cannot be read is still judged by the folder names it can
    # print (listed_names, #3020), and refused for a name among them; where the command cannot be
    # placed, and for a program a cd or directory option in its substitution takes elsewhere, they
    # stay refused. Raises CannotTell, refused by the caller, when the names cannot be read.
    personal = False
    if changer or any(p == UNREAD and not m for _c, p, m in runs):
        personal = work_checkout(place) is False
    for command, printed, moved in runs:
        key = (" ".join(command.split()), printed)
        if key in seen:
            continue
        seen.add(key)
        shown = Ran("a substitution running %s" % key[0][:120])
        shown.printed = printed
        name = (scan._sw.command_words(command) or [""])[0]
        if printed == UNREAD and name in shadowed:
            # Refused wherever the command runs (#3020): the profile decides what the name prints.
            out.append((shown, None, "runs %s, and %s, so what it prints cannot be read before the command "
                                     "runs" % (name, ("whether the shell profile redefines that name cannot be "
                                                      "told: " + profile_unread) if profile_unread else
                                               "the shell profile redefines that name (a function or alias in a "
                                               "shell snapshot Claude Code sources before every command)")))
            continue
        if printed == UNREAD and personal and not moved:
            # Posted as before #2997 (#3016), but still judged by the folder names it can print (#3020).
            try:
                shown.printed = LISTS
                out.append((shown, listed_names(command, place, trusted), None))
            except CannotTell as e:
                out.append((shown, None, "%s" % e))
            continue
        if printed == UNREAD:
            out.append((shown, None, "prints what this check cannot read before the command runs"))
        elif moved:
            out.append((shown, None, "runs it where a cd or a directory option in that substitution "
                                     "takes it, which this check does not follow"))
        elif not place.cwd:
            out.append((shown, None, "runs it in a directory this check cannot follow the command to"))
        elif changer and not personal and scan._sw.command_words(command)[:1] != ["pwd"]:
            out.append((shown, None, "reads what another program this command runs can change before it "
                                     "does, while this check reads it only as it is now"))
        else:
            try:
                value = cat_files(command, place.cwd) if printed == FILES else place_text(place.cwd)
                out.append((shown, value, None))
            except CannotTell as e:
                out.append((shown, None, "runs where the command does, and %s" % e))
    return out


def evaluate(command, cwd, depth=0):
    """-> [reasons]. Raises nothing: what cannot be told is a reason.

    A gh alias the command runs is judged as the command it expands to (claude-config#2183). One
    whose expansion cannot be read is the guard's to refuse (bin/gh, which judges every gh a running
    command makes); here it passes as it did before, so a session without the guard in front is told
    once that such writes are not checked, and is never refused more than before."""
    reasons = []
    if depth < 2 and re.search(r"\bgh\b", command or ""):
        try:
            runs = alias_runs(command)
        except (CannotTell, scan.Unreadable):
            runs = []
        for name, text in runs:
            for why in evaluate(text, cwd, depth + 1):
                why = "through the gh alias %s, %s" % (name, why)
                if why not in reasons:
                    reasons.append(why)
    try:
        found = scan.scan_gh_in_context(command, cwd, dict(os.environ), JUDGED)
        apis = api_writes(command, cwd) if re.search(r"\bapi\b", command) else []
    except scan.Unreadable as e:
        named = scan.gated_in_text(command, JUDGED) or CRUDE_API.search(command or "")
        if named:
            return reasons + ["this command could not be read (%s), and it names a gh command that posts "
                              "text, so whether that text names a work organisation or repository cannot "
                              "be told." % e]
        return reasons
    # What is posted, for the name check: the command less its cds and body file paths (#2909).
    posted = posted_text(command)
    for kind, args, envs, place in found:
        what = "gh %s %s" % kind
        where = place.cwd or place.start or cwd
        try:
            if kind in REPO_CREATE:
                why = judge_repo_create(what, args, where, command, place)
            elif kind == REPO_SYNC:
                why = judge_repo_sync(what, args, where)
            elif kind in RELEASE:
                why = judge_release(kind, what, args, envs, place, where, command, posted)
            elif kind == GIST_CREATE:
                why = judge_gist(what, args, place, command)
            elif kind == GIST_EDIT:
                why = judge_gist_edit(what, args, place, command)
            elif kind == REPO_EDIT:
                why = judge_repo_edit(what, args, envs, place, where, command)
            else:
                why = _judge_text(kind, what, args, envs, place, where, command, posted)
        except CannotTell as e:
            why = "%s: %s." % (what, e)
        if why and why not in reasons:
            reasons.append(why)
    places = _api_places(command, cwd) if apis else []
    for slug, files, args in apis:
        try:
            bodies = [("the file %s" % p, _read(p, cwd)) for p in files]
            why = judge("gh api", slug, cwd, None, posted, bodies, place=_api_place(args, places, cwd))
        except CannotTell as e:
            why = "gh api: %s." % e
        if why and why not in reasons:
            reasons.append(why)
    return reasons


def _judge_text(kind, what, args, envs, place, where, command, posted=None):
    """judge() for one gh pr or issue command: its body files, and what it posts that is not on its
    command line (claude-config#2326). Raises CannotTell."""
    slugs, gh_repo = _repo_of(kind, args, envs, place)
    bodies, unseen = _file_bodies(args, command, place, BODY_FILE_FLAGS, "--body-file")
    unseen += [EDITED] if _given(args, EDITOR_FLAGS) else []
    if _reads_stdin(args, BODY_FILE_FLAGS):
        more, unread = _stdin_bodies(kind, command, place, BODY_FILE_FLAGS, BODY_STDIN, BODY_UNREAD)
        bodies += more
        unseen += unread
    if kind == ("pr", "create"):
        if _given(args, FILL_FLAGS) and not (_given(args, TITLE_FLAGS) and _given(args, BODY_FLAGS)):
            unseen.append(FILLED)
        if not _given(args, ("--head", "-H")):
            # With no --head, gh pushes the branch when it is not fully pushed and it can ask where.
            bodies.append(("what it may push (the branch's name and the commits no remote holds)",
                           lambda: pushed_text(where, False)))
    return judge_repos(what, slugs, where, gh_repo, command if posted is None else posted, bodies, unseen, place)


# The guard's refusal starts as gh's own errors do, with the program's name. Written as a format so
# the word position scan (claude-config#1188) does not read the literal as a comparison with it.
GUARD_HEAD = "%s: %s" % ("gh", HEAD)


def _refuse(why):
    sys.stderr.write("%s: this gh write was refused before it ran, and nothing was sent.\n  - %s\n%s\n"
                     % (GUARD_HEAD, why, REMEDY))
    return 1


def gh_main(real, args):
    """The guard on gh (bin/gh, claude-config#2183): judge the gh command a running script makes with
    the same rule the command hook applies, then run the real gh with the same arguments, standard
    input and exit code, or refuse it with exit 1 and nothing sent.

    Text a command sends on standard input (a word stdin_words_among reads as telling gh to read it)
    is read here, judged from a file holding exactly those bytes, and handed to the real gh on its
    standard input. The name matched is withheld from the refusal, since a script's error output can
    land in a log."""
    _WITHHOLD.append(True)
    judged = list(args)
    feed = seen = None
    try:
        reads = stdin_words_among(judged)
    except CannotTell as e:
        return _refuse("%s, so whether this call sends gh text on standard input cannot be told. Reinstall "
                       "the hooks with claude-sync pull." % e)
    try:
        if reads:
            feed = tempfile.TemporaryFile()
            feed.write(sys.stdin.buffer.read())
            feed.flush()
            feed.seek(0)
            seen = tempfile.NamedTemporaryFile(prefix="gh-guard.", delete=False)
            seen.write(feed.read())
            seen.close()
            feed.seek(0)
            judged = [a[:-1] + seen.name if a in reads else a for a in judged]
        try:
            got = expand_alias(judged)
            starts = program_refusal(judged if got is None else (got[2] or []), in_alias=got is not None)
        except CannotTell as e:
            return _refuse("gh %s could be a gh alias, and %s, so what it runs cannot be told."
                           % (judged[0], e))
        reasons = ([starts] if starts else []) + evaluate(got[1] if got else shlex.join(["gh"] + judged),
                                                          os.getcwd())
    finally:
        if seen is not None:
            os.unlink(seen.name)
    if reasons:
        return _refuse("\n  - ".join(("through the gh alias %s, %s" % (got[0], r)) if got else r
                                     for r in reasons))
    if feed is not None:
        os.dup2(feed.fileno(), 0)
    sys.stdout.flush()
    sys.stderr.flush()
    # The guard goes back first on PATH for the real gh, so a gh that anything gh starts runs (a shell
    # alias's command, a pager, an editor, git and its hooks) is judged too (claude-config#2207).
    env = dict(os.environ, PATH=_with_guard_first(_CALLER_PATH))
    os.execve(real, [real] + list(args), env)


STDIN_WORDS_FILE = os.path.join(_HERE, "lib", "gh-stdin-words.txt")


def stdin_words_among(words):
    """The words among these that tell gh to read standard input, by the one list of the spellings
    (lib/gh-stdin-words.txt), which the guard on gh reads for the merge gates too (mg__stdin_word in
    lib/merge-gates.sh). A spelling starting with * is any word ending in the rest of it, and any
    other is that word alone. Each ends in the dash that stands for standard input, so the list is
    read only when a word here ends in one.

    Raises CannotTell when the list cannot be read, holds no spelling, or holds one that does not
    end in a dash: the guard writes a file's name where the dash stood, and has no place for it in
    such a spelling."""
    if not any(w.endswith("-") for w in words):
        return frozenset()
    try:
        # No newline is translated, so a line is read as the shell reader reads it.
        with open(STDIN_WORDS_FILE, encoding="utf-8", errors="strict", newline="") as f:
            forms = [line for line in f.read().split("\n") if line and not line.startswith("#")]
    except (OSError, ValueError) as e:
        raise CannotTell("the list of the ways a gh call is told to read standard input (%s) could not be "
                         "read (%s)" % (STDIN_WORDS_FILE, getattr(e, "strerror", None) or type(e).__name__))
    if not forms or not all(f.endswith("-") for f in forms):
        raise CannotTell("the list of the ways a gh call is told to read standard input (%s) holds no "
                         "spelling, or one that does not end in a dash" % STDIN_WORDS_FILE)
    return frozenset(w for w in words
                     if any(w.endswith(f[1:]) if f.startswith("*") else w == f for f in forms))


def alias_main(args):
    """What gh's arguments run when their first word is a gh alias, for the merge question the guard
    on gh asks before this judge (lib/merge-gates.sh, claude-config#4360), read by expand_alias so
    that aliases have one reader. Prints three lines and then the command, which runs to the end:

      plain, shell, none (the first word is no alias) or cannot (it may be one, and the aliases
        could not be read)
      the alias's name, or for cannot why the aliases could not be read
      stdin when a plain alias's own words read standard input (stdin_words_among), else -
      the command the alias runs, as a shell would be typed it: gh and the expansion's words for a
        plain alias, and for a shell alias sh -c with the alias's text and then the arguments,
        which is how gh starts one, so they are the text's $1, $2 and never more words of it.

    It always exits 0: the first line is the answer, and no output at all is a reader that did not
    run."""
    try:
        got = expand_alias(list(args))
        if got is None:
            out = ["none", "", "-", ""]
        elif got[2] is None:
            body = expand_alias(list(args[:1]))[1]
            rest = list(args[1:])
            out = ["shell", got[0], "-", shlex.join(["sh", "-c", body] + (["--"] + rest if rest else []))]
        else:
            out = ["plain", got[0], "stdin" if stdin_words_among(got[2]) else "-", got[1]]
    except CannotTell as e:
        out = ["cannot", " ".join(str(e).split()), "-", ""]
    except Exception as e:  # noqa: BLE001  a reader that broke could not tell: it is not one that found no alias
        out = ["cannot", "the reader of gh aliases failed (%s)" % type(e).__name__, "-", ""]
    sys.stdout.write("\n".join(out))
    return 0


PLAN_TEXT_NOT_JUDGED = "PLAN-TEXT-NOT-JUDGED"
PLAN_TEXT_CLEAN = "PLAN-TEXT-CLEAN"
PLAN_TEXT_NAMED_EXIT = 1
PLAN_TEXT_UNCHECKED_EXIT = 2
OWNER_AND_NAME = re.compile(r"[^/\s]+/[^/\s]+\Z")


def plan_text_main(repo):
    _WITHHOLD.append(True)
    try:
        if not OWNER_AND_NAME.match(repo):
            raise CannotTell("%r is not a repository written as owner/name" % repo)
        texts = wn.read_texts(sys.stdin.buffer.read())
        if isinstance(texts, str):
            raise CannotTell("the text handed over could not be read: %s" % texts)
        full = published(repo, None, None)
        if full is None:
            print(PLAN_TEXT_NOT_JUDGED)
            return 0
        matcher, _owners, odd = names()
        matcher, odd = wn.posting_to(matcher, odd, full)
        hits = []
        for label, text in texts:
            wn.scan_text(text, label, matcher, hits, odd)
    except CannotTell as e:
        sys.stderr.write("%s\n" % " ".join(str(e).split()))
        return PLAN_TEXT_UNCHECKED_EXIT
    except Exception as e:  # noqa: BLE001
        sys.stderr.write("the work names check failed (%s)\n" % type(e).__name__)
        return PLAN_TEXT_UNCHECKED_EXIT
    if hits:
        print("\n".join(hits))
        return PLAN_TEXT_NAMED_EXIT
    print("%s %d" % (PLAN_TEXT_CLEAN, len(texts)))
    return 0


def main():
    if len(sys.argv) >= 3 and sys.argv[1] == "--alias" and sys.argv[2] == "--":
        return alias_main(sys.argv[3:])
    if len(sys.argv) == 3 and sys.argv[1] == "--plan-text":
        return plan_text_main(sys.argv[2])
    if len(sys.argv) >= 4 and sys.argv[1] == "--gh" and sys.argv[3] == "--":
        try:
            return gh_main(sys.argv[2], sys.argv[4:])
        except Exception as e:  # noqa: BLE001  a guard that broke refuses: it is not one that found nothing
            return _refuse("the guard on gh failed (%s), so this write was not checked." % type(e).__name__)
    raw = sys.stdin.buffer.read().decode("utf-8", "replace")
    try:
        data = json.loads(raw)
    except ValueError:
        # A payload nothing can parse: refused when its text plainly runs a judged command.
        if scan.gated_in_text(raw, JUDGED) or CRUDE_API.search(raw):
            json.dump(scan.deny_payload("%s: this hook's payload could not be read, and it names a gh "
                                        "command that posts text, so it was not checked." % HEAD), sys.stdout)
        return 0
    if data.get("tool_name") != "Bash":
        return 0
    command = (data.get("tool_input") or {}).get("command") or ""
    cwd = data.get("cwd") if isinstance(data.get("cwd"), str) else None
    as_typed = None
    if isinstance(command, str):
        # Judged as the shells run it: a pair of braces they expand makes the word gh in a
        # command that holds it nowhere (`env -u {X,g}h issue comment 5`).
        as_typed = scan.written_out(command, quoting=False)
        command = scan.written_out(command)
        if as_typed == command:
            as_typed = None
    # Asked of what a quoted string holds too: the gh a shell is handed stands inside one.
    named = scan.names_gh(command)
    if not named and (as_typed is None or not scan.names_gh(as_typed)):
        return 0
    reasons = evaluate(command, cwd) if named else []
    if as_typed is not None:
        # A word's quoting is itself judged in two places, so a command whose reading wrote a
        # word plain is judged as typed too, and what either reading refuses is refused
        # (claude-config#5179). Inside a substitution `$(\pwd)` is refused as output this check
        # does not work out, where `$(pwd)` is judged by the directory. And a line that cannot
        # be read is refused for the posting command its text names, which `create"x"` names
        # as typed and createx, the word written plain, does not. The reader leaves each word
        # as typed inside its as_typed; one that has none reads the first kind only.
        mode = getattr(getattr(scan, "_sw", None), "as_typed", None)
        more = []
        if callable(mode):
            with mode():
                more = evaluate(as_typed, cwd)
        elif _unworked(as_typed) != _unworked(command):
            more = evaluate(as_typed, cwd)
        reasons += [r for r in more if r not in reasons]
    if reasons:
        body = "\n".join("  - " + r for r in reasons)
        json.dump(scan.deny_payload("%s:\n%s\n%s" % (HEAD, body, REMEDY)), sys.stdout)
    return 0


if __name__ == "__main__":
    sys.stdout.reconfigure(errors="replace")
    sys.exit(main())
