#!/usr/bin/env python3
"""design-score-gate.py: refuse to close a "Match the settled design" issue, or its milestone, while
the build does not match its settled design on both halves (claude-config#1364).

Dan, 2026-10-19: the milestone's last issue becomes "Match the settled design", and a hook refuses
to close it, or the milestone, below 100% on both halves. Every route a closing can take from here is
read, because a gate that knows one spelling is dodged by the next (L247, L450):

  gh issue close / delete / transfer <issue>        the issue, judged at the default branch's head
  gh api ... repos/O/R/issues/N  with state=closed  the same
  gh api ... repos/O/R/milestones/N  state=closed, or DELETE    the milestone, the same
  gh api graphql  with closeIssue                  refused: which issue it closes is not read here,
                                                   and `gh issue close` does the same thing readably
  gh pr merge (and merge-when-ready.sh, which asks this gate) of a pull request whose closing
                    keywords name a Match issue    judged at the pull request's head

A shell redirection (`2>&1`, `>out`, `< in`) is the shell's and never read as an issue or an
endpoint, and a command asking gh for its help (`--help`, `-h`) closes nothing and passes.

Two closes never pass through here: one on GitHub's website, and a closing keyword in a commit pushed
straight to the default branch. design-score-reopen.py finds those afterwards and reopens them, with
this file's Gate as its judge (claude-config#1386), so the two cannot disagree about what 100% means.

A Match issue is one carrying the mark create-milestone.sh writes in its body, the HTML comment
itself outside code (a mark quoted in backticks or a code block documents it and marks nothing,
claude-config#1394; score_github.read_mark is the one reader), or one titled "Match the settled
design" by hand. A milestone is a design milestone when its description carries the milestone mark
or it holds a Match issue.

CLOSED AS NOT PLANNED (Dan, 2026-10-20, claude-config#1405) OR AS A DUPLICATE (Dan, 2026-10-21,
claude-config#1424), the design was abandoned, and the close is let through below 100%:
`gh issue close --reason "not planned"`, `--reason duplicate`, `--duplicate-of <n>`, or a REST close
sending state_reason=not_planned or state_reason=duplicate (score_github.abandons, the one predicate).
Only a reason written apart from its flag excuses a close (`-f state_reason=not_planned`,
`-r duplicate`, or a long flag's own `--reason=duplicate`), and only when no other reading of the
command contradicts it: one written only against a short flag (`-fstate_reason=not_planned`,
`-r'not planned'`) or only in a dollar quote excuses nothing, and one written so that differs from
the reason written apart stops the excuse (claude-config#5319).
Any other reason, another case (gh takes `Duplicate` but closes as completed), two different
reasons, an empty --duplicate-of, or a reason that cannot be read (an --input file) is judged as the
completed close it may be; a GraphQL closeIssue is refused whatever its reason. A milestone has no
close reason: its design is abandoned when its Match issue is closed as not planned or as a
duplicate, which is then not judged, so the milestone closes.

THE SCORE is the newest score comment on the Match issue (`design_score.py post` writes them) whose
commit has the same tree as the commit being closed on: the default branch's head, or the pull
request's head. Newest is the one measured last, by the score's own "capturedAt", since two runs can
post out of order; the time posted breaks a tie, then the comment's id, and a score with no time
measured that can be read, or one more than CLOCK_ALLOWANCE after the comment's time posted (a
clock running ahead), is placed by the time it was posted and never carried. A squash merge of an up to date branch makes a new commit with the same tree, so a
score posted on the pull request still counts once it has merged. That score must hold together
(design_score.verify_score), read matched, be for the design the issue names, be drawn from a
checkout with nothing uncommitted, and carry the hash of the design file GitHub holds at that
commit, so a design edited after the score is not scored by the old one.

CARRIED (claude-config#4474). Bringing a branch up to date makes a new tree though nothing the design
is drawn from changed. So where no score was measured on that tree, the NEWEST score posted, and only
that one, is carried to it when it recorded the files its preview reads (the score's "reads", which
the capture makes on the commit it draws) and every one of them is the same file, byte for byte, in
the tree it was measured on and in the tree being closed on, as GitHub lists the two. A score with no
such list, a list that cannot be used, no readable time measured, a file that differs or is gone, or
a listing GitHub cut short carries nothing, and the close is refused as it was, saying which. An older score is never carried past a
newer one, whatever the newer one says, and the newest is not carried where another score was posted
after it, since the two clocks then disagree on which was measured last. The two commits are compared by content, never by descent: a
squash merge of the updated branch descends from neither, and it is what the issue is closed on. A
carried score is then held to everything a score measured there is, the design file's hash included,
and an allowed close says that the score was carried, and from which commit, in the hook's
additionalContext.

A CLOSE ALREADY MADE (claude-config#4474) is judged on the scores posted by the time it was made, and
on no other. design-score-reopen.py gives GitHub's time for the close, and every score comment
posted after that time is left out: one for later code, one measured on the very tree closed on,
whichever way it reads, and one that cannot be read. So a score posted since can neither undo a
close that was right when it was made nor save one that was not, and a refusal says how many were
left out and that closing the issue again reads them. A close judged as it is made, here, is given
no such time and reads every score.

Every reading that fails refuses, saying what could not be read: unmeasured is never 100%, and a
close that waits loses nothing (fail closed). A score naming a commit GitHub answers it does not hold
(404 or 422, the status gh reports) is a score for other code. Any other failed read of that commit,
a 502 or no answer at all, is GitHub unread like the rest, never that commit judged missing
(claude-config#4837). There is no override. A deliberate difference is
settled by a new design round, or by an exception Dan approves, recorded in the design file in his
words, which the score then skips.

Run by design-score-gate.sh with the hook payload on stdin, and with `--merge <pr> <repo> <dir>`
(each possibly empty) when lib/merge-target.sh found a merge in the command. Prints the deny decision,
or to allow, nothing, or what an allowed close on a carried score says. Exit 0 either way; anything else is the judge failing, which the wrapper refuses on.
"""
import hashlib
import importlib.util
import json
import os
import re
import subprocess
import io
import sys
from datetime import datetime, timedelta

sys.dont_write_bytecode = True
HOOKS = os.path.dirname(os.path.abspath(__file__))
SCORE_DIR = os.path.normpath(os.path.join(HOOKS, "..", "skills", "design-rounds", "score"))
sys.path.insert(0, SCORE_DIR)
import design_score  # noqa: E402
import score_github as sg  # noqa: E402


def _load_lib(name, filename):
    spec = importlib.util.spec_from_file_location(name, os.path.join(HOOKS, "lib", filename))
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


sw = _load_lib("shell_words", "shell-words.py")
repo_slug = _load_lib("repo_slug", "repo_slug.py")

ISSUE_URL = re.compile(r"^https?://github\.com/([^/\s]+/[^/\s]+)/issues/(\d+)")
ISSUE_EP = re.compile(r"^/?repos/([^/\s]+)/([^/\s]+)/issues/(\d+)/?$")
MILESTONE_EP = re.compile(r"^/?repos/([^/\s]+)/([^/\s]+)/milestones/(\d+)/?$")
SLUG = re.compile(r"^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$")
ISSUE_FLAGS_WITH_VALUE = {"-c", "--comment", "-r", "--reason", "-R", "--repo", "--duplicate-of"}
API_FLAGS_WITH_VALUE = {"-X", "--method", "-f", "--raw-field", "-F", "--field", "-H", "--header", "--input",
                        "-q", "--jq", "-t", "--template", "--hostname", "--cache", "-p", "--preview"}


class Refuse(Exception):
    pass


def remote_slug(directory):
    try:
        proc = subprocess.run(["git", "-C", directory, "config", "--get", "remote.origin.url"],
                              capture_output=True, text=True, timeout=10, errors="replace")
    except (OSError, subprocess.SubprocessError):
        return None
    url = proc.stdout.strip()
    m = re.search(r"github\.com[:/]([^/\s]+/[^/\s]+?)(?:\.git)?/?$", url)
    return m.group(1) if m else None


def _flag_value(words, names):
    for i, w in enumerate(words):
        for n in names:
            if w == n and i + 1 < len(words):
                return words[i + 1]
            if n.startswith("--") and w.startswith(n + "="):
                return w[len(n) + 1:]
    return None


def _flag_values(words, names, with_value):
    """Every value given to the flags `names`, in order, read past the other flags' values."""
    out, i = [], 0
    while i < len(words):
        w = words[i]
        if w == "--":
            break
        hit = False
        for n in names:
            if w == n and i + 1 < len(words):
                out.append(words[i + 1])
                hit = True
            elif n.startswith("--") and w.startswith(n + "="):
                out.append(w[len(n) + 1:])
        if hit:
            i += 2
        elif w.startswith("-") and len(w) > 1 and w in with_value and "=" not in w:
            i += 2
        else:
            i += 1
    return out


# gh's spelling of each close reason, as the REST API's state_reason, so a gh close is judged by the
# one predicate score_github.abandons. Exactly as gh spells them: gh takes `--reason Duplicate` in
# any case but then closes as completed, so another case, or a reason that cannot be read, maps to
# nothing and is judged as the completed close it may be. `--duplicate-of <n>` is a duplicate close.
GH_REASONS = {"completed": "completed", "not planned": "not_planned", "duplicate": "duplicate"}


REDIRECT = re.compile(r"^(\d*|&)(>>?|<<?<?|>&|<&|>\|)(.*)$")


def _drop_redirects(words, with_value):
    """The words with every shell redirection taken out: `2>&1`, `>out`, `&> log`, `< in`. The
    shell reads them, never gh, so none is an issue or an endpoint. An operator standing alone takes
    the next word, its target, with it. A flag's value is kept whatever it starts with: the quotes
    are gone by now, so `-f '>x'` reads like a redirection, and dropping it would hand the flag the
    next word, the endpoint, as its value (lessons review of #1406)."""
    out, i = [], 0
    while i < len(words):
        if words[i] in with_value and "=" not in words[i] and i + 1 < len(words):
            out += words[i:i + 2]
            i += 2
            continue
        m = REDIRECT.match(words[i])
        if m:
            i += 1 if m.group(3) else 2
            continue
        out.append(words[i])
        i += 1
    return out


def _asks_help(words, with_value):
    """True when gh is asked for its help (--help or -h as a flag, never as another flag's value),
    which prints the usage and closes nothing."""
    i = 0
    while i < len(words):
        w = words[i]
        if w == "--":
            return False
        if w in ("--help", "-h"):
            return True
        i += 2 if (w in with_value and "=" not in w) else 1
    return False


def _positionals(words, with_value):
    out, i = [], 0
    while i < len(words):
        w = words[i]
        if w == "--":
            out += words[i + 1:]
            break
        if w.startswith("-") and len(w) > 1:
            i += 2 if (w in with_value and "=" not in w) else 1
            continue
        out.append(w)
        i += 1
    return out


def _fields(words):
    """The fields a gh api call's words send, each as written behind -f, -F, --field or --raw-field."""
    fields = []
    for i, w in enumerate(words):
        if w in ("-f", "-F", "--field", "--raw-field") and i + 1 < len(words):
            fields.append(words[i + 1])
        elif w.startswith(("--field=", "--raw-field=")):
            fields.append(w.split("=", 1)[1])
    return fields


def _spread(words, with_value, value_shorts, alone_shorts):
    out, i = [], 0
    while i < len(words):
        w = words[i]
        if w == "--":
            out += words[i:]
            break
        if w in with_value and i + 1 < len(words):
            out += words[i:i + 2]
            i += 2
            continue
        if len(w) > 2 and w[0] == "-" and w[1] != "-":
            letters, k = w[1:], 0
            while k < len(letters) and letters[k] in alone_shorts:
                k += 1
            parts = ["-" + c for c in letters[:k]]
            if k < len(letters) and letters[k] in value_shorts:
                parts.append("-" + letters[k])
                value = letters[k + 1:]
                if value.startswith("="):
                    parts.append(value[1:])
                elif value:
                    parts.append(value)
                elif i + 1 < len(words):
                    parts.append(words[i + 1])
                    i += 1
                out += parts
                i += 1
                continue
            if k == len(letters):
                out += parts
                i += 1
                continue
        out.append(w)
        i += 1
    return out


def _reasons(fields):
    return [f.split("=", 1)[1] for f in fields if f.startswith("state_reason=")]


def _close_reasons(words):
    reasons = [GH_REASONS.get(r) for r in _flag_values(words, ["-r", "--reason"], ISSUE_FLAGS_WITH_VALUE)]
    # gh closes as a duplicate when --duplicate-of names an issue; an empty one names
    # none, and gh then closes as completed, so it is read as no reason it knows.
    return reasons + ["duplicate" if d else None
                      for d in _flag_values(words, ["--duplicate-of"], ISSUE_FLAGS_WITH_VALUE)]


def targets(command, cwd):
    """What the command would close: [(kind, repo, number, how)], kind issue, milestone or graphql."""
    # Every command it runs, a shell's -c string, eval's words and env -S's string read as commands of
    # their own after their wrapper (claude-config#1478), with the crude cut where the reading cannot
    # be trusted. A wrapper whose string cannot be read is check-wrapped-commands.sh's to refuse.
    try:
        records = [(d, text) for d, text, _, _, _ in sw.every_command(command)]
    except Exception:  # noqa: BLE001  the crude reading still finds the commands
        records = sw.crude_commands(command)
    found = []
    for d, text in records:
        # Which gh subcommand it runs is the shared reader's answer (shell-words.py gh_command), past
        # assignments, rtk, env and gh's own flags in front, never a word read by its position.
        found_gh = sw.gh_command(sw.command_words(text))
        if found_gh is None:
            continue
        sub, act, front, after = found_gh
        with_value = ISSUE_FLAGS_WITH_VALUE if sub == "issue" else API_FLAGS_WITH_VALUE
        value_shorts, alone_shorts = ("crR", "h") if sub == "issue" else ("XfFHqtpR", "ih")
        cut_after = _drop_redirects(list(after), with_value)
        cut_words = _drop_redirects(list(front), with_value | {"-R", "--repo"}) + cut_after
        after = _spread(cut_after, with_value, value_shorts, alone_shorts)
        words = _spread(cut_words, with_value | {"-R", "--repo"}, value_shorts, alone_shorts)
        if sub in ("issue", "api") and _asks_help(cut_words, with_value) and _asks_help(words, with_value):
            continue          # gh prints its usage and closes nothing
        here = os.path.join(cwd, d) if d and not os.path.isabs(d) else (d or cwd)
        named = _flag_values(words, ["-R", "--repo"], with_value | {"-R", "--repo"})
        cut_repo = _flag_value(cut_words, ["-R", "--repo"]) or os.environ.get("GH_REPO") or remote_slug(here)
        repos = list(dict.fromkeys(named[::-1] + [cut_repo]))
        if sub == "issue" and act in ("close", "delete", "transfer"):
            pos = _positionals(words, ISSUE_FLAGS_WITH_VALUE)
            if not pos:
                raise Refuse("`gh issue %s` names no issue, so which issue it %s cannot be told" % (act, act))
            spec = pos[0]
            if act == "close" and sg.abandons(_close_reasons(cut_words)) and sg.abandons(_close_reasons(words)):
                continue      # closed as not planned or duplicate: the design abandoned, never judged
            m = ISSUE_URL.match(spec)
            if m:
                found.append(("issue", m.group(1), int(m.group(2)), "gh issue %s" % act))
            elif re.match(r"^#?\d+$", spec):
                found += [("issue", repo, int(spec.lstrip("#")), "gh issue %s" % act) for repo in repos]
            else:
                raise Refuse("`gh issue %s %s` names an issue this gate cannot read" % (act, spec))
        elif sub == "api":
            endpoints = list(dict.fromkeys((_positionals(ws, API_FLAGS_WITH_VALUE) or [""])[0] for ws in (after, cut_after)))
            methods = [m.upper() for m in _flag_values(after, ["-X", "--method"], API_FLAGS_WITH_VALUE)
                       + _flag_values(cut_after, ["-X", "--method"], API_FLAGS_WITH_VALUE)]
            cut_fields, fields = _fields(cut_after), _fields(after)
            typed = getattr(sw, "dollar_words", None)
            typed = typed(text) if callable(typed) else None
            typed_words = _spread(typed[1], API_FLAGS_WITH_VALUE, value_shorts, alone_shorts) if typed else []
            typed_fields = _fields(typed_words)
            closes = any(re.match(r"^state=closed$", f) for f in cut_fields + fields + typed_fields)
            methods += [m.upper() for m in _flag_values(typed_words, ["-X", "--method"], API_FLAGS_WITH_VALUE)]
            unread_input = any(_flag_value(ws, ["--input"]) is not None for ws in (after, cut_after))
            abandoned = (sg.abandons(_reasons(cut_fields)) and sg.abandons(_reasons(fields))
                         and (not typed or sg.abandons(_reasons(typed_fields))) and not unread_input)
            mine = []
            for endpoint in endpoints:
                if endpoint == "graphql":
                    if "closeIssue" in " ".join(after):
                        mine.append(("graphql", cut_repo, None, "gh api graphql closeIssue"))
                    continue
                for repo in repos:
                    ep = endpoint.replace("{owner}/{repo}", repo or "{owner}/{repo}").replace(":owner/:repo", repo or ":owner/:repo")
                    mi = ISSUE_EP.match(ep)
                    mm = MILESTONE_EP.match(ep)
                    if mi and abandoned:
                        continue      # closed as not planned or duplicate: the design abandoned, never judged
                    if mi and (closes or unread_input):
                        mine.append(("issue", "%s/%s" % (mi.group(1), mi.group(2)), int(mi.group(3)), "gh api %s" % endpoint))
                    elif mm and (closes or unread_input or "DELETE" in methods):
                        mine.append(("milestone", "%s/%s" % (mm.group(1), mm.group(2)), int(mm.group(3)), "gh api %s" % endpoint))
            found += dict.fromkeys(mine)
    return found


MEASURED = re.compile(r"\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}Z\Z")
# How far a score's time measured may fall after GitHub's time for the comment posting it. A score
# is always measured before it is posted, so this absorbs only the two clocks disagreeing, which a
# Mac keeping network time holds to well under a second. Past it the Mac's clock was wrong. It bounds
# a time measured to no later than its own time posted plus two minutes, and nothing more: a score
# posted well after it was measured, from a clock running ahead, can still be stamped later than a
# score measured after it. judge_issue refuses to carry where the times posted say otherwise.
CLOCK_ALLOWANCE = timedelta(minutes=2)
# GitHub's answers that it holds nothing at the address asked for. 422 is the one it gives for a
# commit it has none for, by id or by name. Any other failure is not an answer about the commit.
COMMIT_NOT_HELD = (404, 422)


def _utc(text):
    if not isinstance(text, str) or not MEASURED.match(text):
        return None
    try:
        return datetime.strptime(text, "%Y-%m-%dT%H:%M:%SZ")
    except ValueError:
        return None


def measured_at(score, posted):
    """(the time `score` says it was measured, None) where that can be trusted, else (None, why not).
    Only the one form the capture adapters write is read, whole seconds in UTC, which sorts as text,
    and only when it is no later than `posted`, GitHub's time for the comment, plus CLOCK_ALLOWANCE."""
    at = score.get("capturedAt")
    when = _utc(at)
    if when is None:
        return None, ("it records no time it was measured that can be read, so whether it is the last one "
                      "measured cannot be told")
    was_posted = _utc(posted)
    if was_posted is None:
        return None, ("GitHub gave no time it was posted that can be read, so the time it records it was "
                      "measured cannot be checked, and whether it is the last one measured cannot be told")
    if when > was_posted + CLOCK_ALLOWANCE:
        return None, ("the time it records it was measured, %s, is later than GitHub's time for posting it, %s, "
                      "by more than the %d minutes two clocks can disagree, so the clock that stamped it was "
                      "wrong and whether it is the last one measured cannot be told"
                      % (at, posted, CLOCK_ALLOWANCE.seconds // 60))
    return at, None


def posted_since(posted, closed_at):
    """True where GitHub's time for a comment, `posted`, is after its time for the close, `closed_at`.
    Both are GitHub's clock. A comment with no time posted that can be read is not shown to be after
    the close, so it stays among those the close is judged on, as it would be at a close."""
    closed = _utc(closed_at)
    if closed is None:
        raise sg.GitHubError("GitHub gave no time of the close that can be read (%r), so which scores were "
                             "posted by then cannot be told" % (closed_at,))
    was_posted = _utc(posted)
    return was_posted is not None and was_posted > closed


class Gate:
    def __init__(self, github):
        self.gh = github
        self.trees = {}
        self.listings = {}
        # What each allowed close on a carried score says, for whoever runs the judge to pass on.
        self.said = []
        # Each carry allowed, with the two commits and the list it stood on, for a check that must
        # not ask the question carry() asks (design-score-reopen.py).
        self.carries = []

    def _repo(self, repo, how):
        if not repo or not SLUG.match(repo):
            raise Refuse("which repository `%s` acts on could not be told (no --repo, and no GitHub remote "
                         "here), so whether it closes a Match the settled design issue cannot be checked" % how)
        return repo

    def tree(self, repo, ref):
        key = (repo, ref)
        if key not in self.trees:
            data = self.gh.api("repos/%s/commits/%s" % (repo, ref), repo)
            try:
                self.trees[key] = (data["sha"], data["commit"]["tree"]["sha"])
            except (KeyError, TypeError):
                raise sg.GitHubError("repos/%s/commits/%s answered with no commit tree" % (repo, ref))
        return self.trees[key]

    def listing(self, repo, tree):
        """Every entry GitHub lists under `tree`, as {path: (mode, type, sha)}, or None when it cut
        the listing short: a file missing from a listing that is not whole is not a file that is gone."""
        key = (repo, tree)
        if key not in self.listings:
            data = self.gh.api("repos/%s/git/trees/%s?recursive=1" % (repo, tree), repo)
            if not isinstance(data, dict) or not isinstance(data.get("tree"), list):
                raise sg.GitHubError("repos/%s/git/trees/%s answered with no listing of its files" % (repo, tree))
            whole = data.get("truncated") is False
            self.listings[key] = {e.get("path"): (e.get("mode"), e.get("type"), e.get("sha"))
                                  for e in data["tree"] if isinstance(e, dict)} if whole else None
        return self.listings[key]

    def scored_tree(self, repo, commit):
        """The tree of `commit`, which a score names as the one it was measured on, or None where
        GitHub answers that it holds no such commit. Every other failed read is raised as GitHub
        unread: an outage says nothing about the commit, and read as a missing one it would pass
        over a score, or have the daily check reopen an issue closed at 100% (claude-config#4837)."""
        try:
            return self.tree(repo, commit)[1]
        except sg.GitHubError as err:
            if err.status in COMMIT_NOT_HELD:
                return None
            raise

    def carry(self, repo, score, tree, posted):
        """(how many files were compared, None) when `score`, posted at `posted`, may be carried to
        `tree`, else (0, why it may not). Carried only where its time measured can be trusted and
        every file its preview reads is the same entry in the tree it was measured on and in `tree`."""
        commit = score.get("commit")
        if not isinstance(commit, str) or not commit:
            return 0, "it names no commit"
        scored = self.scored_tree(repo, commit)
        if scored is None:
            return 0, "GitHub could not read the commit it was measured on"
        reads = score.get("reads")
        if reads is None:
            return 0, ("it records no list of the files its preview reads (a capture makes one from the command "
                       "it is given with --reads-from)")
        problem = design_score.reads_problem(reads)
        if problem:
            return 0, "its list of the files its preview reads cannot be used (%s)" % problem
        at, untrusted = measured_at(score, posted)
        if at is None:
            return 0, untrusted
        was, now = self.listing(repo, scored), self.listing(repo, tree)
        if was is None or now is None:
            return 0, ("GitHub's listing of the files in %s was cut short, so whether the files its preview reads "
                       "differ there could not be told"
                       % ("the commit it was measured on" if was is None else "the code being closed on"))
        paths = sorted(set(reads))
        differ = [p for p in paths if was.get(p) is None or was.get(p) != now.get(p)]
        if differ:
            named = ", ".join(differ[:3]) + (" and %d more" % (len(differ) - 3) if len(differ) > 3 else "")
            return 0, "%d of the %d files its preview reads differ%s there (%s)" % (
                len(differ), len(paths), "s" if len(differ) == 1 else "", named)
        return len(paths), None

    def default_head(self, repo):
        data = self.gh.api("repos/%s" % repo, repo)
        branch = data.get("default_branch") if isinstance(data, dict) else None
        if not branch:
            raise sg.GitHubError("repos/%s answered with no default branch" % repo)
        return branch

    def judge_issue(self, repo, number, ref, why, closed_at=None):
        """Refuses when issue `number` is a Match issue whose build does not match at `ref`. With
        `closed_at`, GitHub's time for a close already made (design-score-reopen.py gives it), the
        close is judged on the scores posted by then: every score comment posted after that time is
        left out, whatever code it was measured on, and a refusal says how many were."""
        since = []
        try:
            self._judge(repo, number, ref, why, closed_at, since)
        except Refuse as r:
            if not since:
                raise
            one = len(since) == 1
            raise Refuse("%s %d design match score%s posted after it was closed %s not read: a close already made "
                         "is judged on the scores posted by then. Closing it again reads %s."
                         % (r, len(since), "" if one else "s", "was" if one else "were", "it" if one else "them"))

    def _judge(self, repo, number, ref, why, closed_at, since):
        """judge_issue's judging. Each score comment left out as posted after `closed_at` is added
        to `since`, by its address."""
        issue = self.gh.api("repos/%s/issues/%d" % (repo, number), repo)
        if issue.get("pull_request"):
            return
        is_match, design = sg.is_match_issue(issue)
        if not is_match:
            return
        label = "%s#%d (%s)" % (repo, number, issue.get("title", ""))
        if design is None:
            raise Refuse("%s is a Match the settled design issue with no design mark in its body, so its score "
                         "cannot be found. Add this line to its body, with the settled design's path in the "
                         "repository: %s" % (label, sg.mark(sg.ISSUE_MARK, "docs/design/<name>.html")))
        sha, tree = self.tree(repo, ref)
        comments = self.gh.api("repos/%s/issues/%d/comments?per_page=100" % (repo, number), repo, paginate=True)
        scores = []
        for c in comments:
            posted = c.get("created_at") if isinstance(c.get("created_at"), str) else ""
            # A comment on a closed issue brings it back to the daily check, so a score posted since
            # would be read as if the close had stood on it. One that cannot be read is left out
            # with the rest: it is no more a part of that close than one that can.
            left_out = closed_at is not None and posted_since(posted, closed_at)
            try:
                s = sg.read_score_comment(c.get("body") or "")
            except sg.GitHubError as err:
                if left_out:
                    since.append(c.get("html_url", ""))
                    continue
                raise Refuse("%s: %s (%s)" % (label, err, c.get("html_url", "")))
            if s is not None and left_out:
                since.append(c.get("html_url", ""))
            elif s is not None:
                serial = c.get("id") if type(c.get("id")) is int else 0
                # Newest is measured last. Two runs can post out of order, so the time posted only
                # breaks a tie, and the comment's id, which GitHub counts upward, breaks the next. A
                # score with no time measured that can be trusted is placed by the time posted.
                scores.append(((measured_at(s, posted)[0] or posted, posted, serial), c.get("html_url", ""), s))
        scores.sort(key=lambda x: x[0], reverse=True)
        if not scores and since:
            raise Refuse("%s had no design match score posted on it when it was closed, so the build was "
                         "unmeasured then, and unmeasured is never 100%%. %s" % (label, HOW))
        if not scores:
            raise Refuse("%s has no design match score posted on it, so the build is unmeasured, and "
                         "unmeasured is never 100%%. %s" % (label, HOW))
        chosen = None
        for _, url, s in scores:
            commit = s.get("commit")
            if not isinstance(commit, str) or not commit:
                continue
            # None, for a commit GitHub no longer holds, is never the tree being closed on.
            if self.scored_tree(repo, commit) == tree:
                chosen = (url, s)
                break
        carried = ""
        if chosen is None:
            # Only the newest: an older score carried past it would let a build its newer score
            # found wanting close on the older one.
            (_, newest_posted, _), newest_url, newest = scores[0]
            # A clock running behind stamps a later score as earlier. Where GitHub's time posted puts
            # another score after the newest by time measured, the two clocks disagree on which was
            # measured last, and carrying either could pass over a later failure.
            posted_after = [u for (k, u, _) in scores[1:] if k[1] > newest_posted]
            if posted_after:
                compared, why_not = 0, (
                    "another score, %s, was posted after it though it records an earlier time measured, so the "
                    "times measured and the times GitHub gives for posting disagree on which was measured last"
                    % posted_after[0])
            else:
                compared, why_not = self.carry(repo, newest, tree, newest_posted)
            if why_not:
                raise Refuse("%s: no score posted on it was measured on the code being closed on (%s %s); the newest "
                             "is for %s, and it was not carried to this code: %s. Score that code and post it. %s"
                             % (label, why, sha[:7], (newest.get("commit") or "no commit")[:7], why_not, HOW))
            chosen = (newest_url, newest)
            carried = ("measured at %s and carried to %s (%s), where none of the %d file%s its preview reads differs"
                       % (newest["commit"][:7], sha[:7], why, compared, "" if compared == 1 else "s"))
        try:
            self.hold(repo, label, design, chosen, sha, why)
        except Refuse as r:
            # A refusal of a carried score says so, since the commit it names is not the one scored.
            raise Refuse("%s The score read was %s." % (r, carried)) if carried else r
        if carried:
            self.said.append("%s: its design match score was %s. The score: %s" % (label, carried, chosen[0]))
            self.carries.append({"repo": repo, "issue": number, "label": label, "scored": newest["commit"],
                                 "scoredTree": self.tree(repo, newest["commit"])[1], "closed": sha,
                                 "closedTree": tree, "reads": sorted(set(newest["reads"])), "score": chosen[0]})

    def hold(self, repo, label, design, chosen, sha, why):
        """Refuses unless the chosen score holds together, is for `design`, was drawn clean, reads
        matched, and was measured against the design file as GitHub holds it at `sha`."""
        url, s = chosen
        verdict, problems = design_score.verify_score(s)
        if problems:
            raise Refuse("%s: the score at %s cannot be read: %s" % (label, url, "; ".join(problems)))
        lines = "\n".join(design_score.render(s))
        if s.get("design") != design:
            raise Refuse("%s names the design %s, and the score at %s is for %s" % (label, design, url, s.get("design")))
        if s.get("dirty") is not False:
            raise Refuse("%s: the score at %s was drawn from a checkout with uncommitted changes, so it belongs to "
                         "no commit. %s" % (label, url, HOW))
        if verdict != "matched":
            raise Refuse("%s is below 100%% on the code being closed on (%s %s):\n%s\n%s" % (
                label, why, sha[:7], lines, HOW))
        held = self.gh.raw(design, repo, sha)
        if hashlib.sha256(held).hexdigest() != s.get("designSha256"):
            raise Refuse("%s: the score at %s was measured against a different %s than the one at %s, so it does "
                         "not score this design. Score again. %s" % (label, url, design, sha[:7], HOW))

    def judge_milestone(self, repo, number, why, ref=None, closed_at=None):
        """Refuses when milestone `number` is a design milestone whose Match issues do not match at
        `ref`: the head of the default branch unless a commit is named (design-score-reopen.py names
        the one the milestone was closed on, and with `closed_at` when that was, as judge_issue
        reads it)."""
        ms = self.gh.api("repos/%s/milestones/%d" % (repo, number), repo)
        ms_design = sg.read_mark(ms.get("description") or "", sg.MILESTONE_MARK)
        matches = [i for i in sg.milestone_issues(self.gh, repo, number) if sg.is_match_issue(i)[0]]
        if ms_design is not None and not matches:
            raise Refuse("milestone %s (%s) is built from the settled design %s but holds no Match the settled "
                         "design issue, so whether it matches cannot be checked" % (number, ms.get("title"), ms_design))
        if ref is None:
            ref = self.default_head(repo)
            why = "%s, the head of %s" % (why, ref)
        for i in matches:
            # A milestone has no close reason of its own. Its design is abandoned when its Match
            # issue was closed as not planned (#1405) or as a duplicate (#1424), and that issue is
            # then not held to 100%.
            if sg.closed_as_abandoned(i):
                continue
            self.judge_issue(repo, i["number"], ref, why, closed_at=closed_at)

    def judge_merge(self, pr, repo, directory):
        # A command this gate WRITES, not one it reads, spelled so the word position scan does not
        # take it for a reading of gh (lib/word-position-scan.py).
        args = "pr view".split() + ([pr] if pr else []) + (["--repo", repo] if repo else []) + [
            "--json", "number,url,headRefOid,closingIssuesReferences"]
        slug = repo or remote_slug(directory) or ""
        out = self.gh.call(args, slug, cwd=directory or None)
        try:
            view = json.loads(out)
        except ValueError:
            raise sg.GitHubError("gh pr view answered with something that is not JSON")
        m = re.match(r"https://github\.com/([^/]+/[^/]+)/pull/", view.get("url", ""))
        prepo = m.group(1) if m else slug
        for ref in view.get("closingIssuesReferences") or []:
            irepo = closing_repo(ref, prepo)
            if irepo.lower() == prepo.lower():
                self.judge_issue(prepo, int(ref["number"]), view["headRefOid"],
                                 "merging #%s at its head" % view.get("number"))
            else:
                branch = self.default_head(irepo)
                self.judge_issue(irepo, int(ref["number"]), branch, "the head of %s in %s" % (branch, irepo))


def closing_repo(ref, prepo):
    """The owner/name of the repository a closingIssuesReferences entry's issue is in.

    The slug comes from lib/repo_slug.py, the one place it is built (claude-config#2065, #2096). An
    entry naming no repository at all is the pull request's own. One whose repository is present but
    unreadable is refused rather than guessed at: guessing the pull request's repository judges
    whatever issue has that number there, which is how an unmatched build closed before."""
    rp = ref.get("repository")
    if rp is None:
        return prepo
    try:
        return repo_slug.slug(rp)
    except repo_slug.RepoSlugError as err:
        raise sg.GitHubError("gh pr view named a closing issue (#%s) without a repository this gate can read (%s)"
                             % (ref.get("number"), err))


HOW = ("Bring it to 100%: run the platform adapter, then `python3 ~/.claude/skills/design-rounds/score/design_score.py "
       "score <capture folder>`, and post it with `design_score.py post`. A difference Dan means to keep is "
       "settled by a new design round, or by an exception he approves, recorded in the design file in his words.")


def deny(reason):
    said = "Refusing to close. " + reason
    print(json.dumps({"hookSpecificOutput": {"hookEventName": "PreToolUse", "permissionDecision": "deny",
                                             "permissionDecisionReason": said}}))


def main(argv, stdin_text, github=None):
    try:
        payload = json.loads(stdin_text or "{}")
    except ValueError:
        return 0
    command = ((payload.get("tool_input") or {}).get("command")) or ""
    cwd = payload.get("cwd") or os.getcwd()
    merge = None
    if "--merge" in argv:
        i = argv.index("--merge")
        merge = (argv[i + 1], argv[i + 2], argv[i + 3])
    gate = Gate(github or sg.GitHub())
    try:
        for kind, repo, number, how in targets(command, cwd):
            if kind == "issue":
                repo = gate._repo(repo, how)
                gate.judge_issue(repo, number, gate.default_head(repo), "the head of the default branch")
            elif kind == "milestone":
                gate.judge_milestone(gate._repo(repo, how), number, "closing the milestone")
            else:
                raise Refuse("a GraphQL closeIssue cannot be checked against the design match score; close the "
                             "issue with `gh issue close`, which this gate can read")
        if merge is not None:
            gate.judge_merge(merge[0], merge[1], merge[2] or cwd)
    except Refuse as r:
        deny(str(r))
    except sg.GitHubError as err:
        deny("GitHub could not be read to check the design match score (%s), and an unread score is never "
             "100%%. Nothing was closed; try again." % err)
    else:
        if gate.said:
            print(json.dumps({"hookSpecificOutput": {"hookEventName": "PreToolUse",
                                                     "additionalContext": "Design score gate, allowing this. "
                                                                          + " ".join(gate.said)}}))
    return 0


if __name__ == "__main__":
    sys.stdout.reconfigure(errors="replace")
    sys.exit(main(sys.argv, io.TextIOWrapper(sys.stdin.buffer, encoding="utf-8", errors="replace").read()))
