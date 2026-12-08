#!/usr/bin/env python3
"""Pick up the open pull requests a session left behind (claude-config#4691, building on #3614).

A pull request is looked after while the session that opened it is alive. One of Dan's open more
than 2 days has outlived that session, and nothing else looks at it. This is the one reader of
such pull requests: /next-issue lists them ahead of the ranked issues and settles each, and the
scheduled count (claude-sync old-prs) counts them in every repository on the Mac's project list.

NOTHING HERE CLOSES OR MERGES. A pull request is closed only on Dan's own pick in a picker that
names it, and merged only by the session that asked `check` first. This file reads and sorts.

WHOSE. A pull request is Dan's when its author is one of the accounts `gh auth status` names on
this Mac. `--author @me` names only the active one, and his pull requests are opened under more
than one, so authors are filtered here.

AGE. From each pull request's own createdAt against --now (the clock by default), so no test
depends on the calendar day. Older than 2 days means more than exactly 2 days.

BUCKETS. Each old pull request is sorted into one of three, by the first rule that holds:
  ask about closing  every issue it closes is closed, so Dan may want it closed unmerged. The
         issues are the ones GitHub links as closing, the ones its description names with a
         closing keyword (closes, fixes, resolves #n), and the number its branch starts with
         (fix/4691-words, 4691-words, sleep/4691; never the year of a date). Each number is
         confirmed an issue at the issues endpoint, because GitHub answers a pull request's number
         as readily as an issue's; one that is a pull request or nothing is left out. With one
         issue still open, or none named, the pull request is sorted by the rules below.
  ask    Dan signs off before it merges: it is a draft, its description says it waits on his sign
         off, an issue it names could not be read, it changes more files than GitHub lists, it
         changes a test (a changed test changes what passes), a changed path is a safety control
         (code under a hooks folder, an allowlist, exemption, gate, guard, scanner, permission,
         secret, policy or rules file, settings, CI workflows, CLAUDE.md or AGENTS.md), a changed
         line names a control word, a removed line drops a check or records one of Dan's
         decisions, or its changes could not be read.
  merge  none of those: it changes no safety control's decision.
Every rule leans toward ask, because merging a control change unseen costs more than one more
question to Dan. A project's notes (README, DESIGN, docs/) are read as notes.

THE KEPT LIST. Sorting reads each pull request's changes and issues, about a second and a half
each, so a repository's sorted list is kept in state/old-prs/lists/ and said again, with its age,
for 36 hours. The daily count writes it for every repository it counts; `list` writes it when it
has none that young. A kept row can be out of date, so nothing acts on one: `check` and `offer`
read the pull request from GitHub again first, and drop a row that no longer holds.

Usage:
  old-pull-requests.py list  [--fresh] [--now T] [--days 2] [--limit 200]
      In the repository it runs in, never another. One `OLD PR #<n> [<age>, <state>] <bucket>:
      <why> | <title>` row per old pull request, oldest first, then an `OLD PRS` line saying how
      old the reading is. Nothing when none is old. --fresh reads GitHub whatever is kept.
  old-pull-requests.py offer [--now T] [--days 2] [--limit 200]
      The one old pull request to put to Dan in this picker, as `ASK PR #<n> [<age>, <state>]
      <bucket>: <why> | <title>`, then `ASK MORE` saying how many others wait. It is the one
      offered longest ago, never offered first, so each comes round whatever he answers, and it is
      read from GitHub again before it is printed. Nothing when none waits on him.
  old-pull-requests.py check <n> [--own] [--now T] [--days 2]
      Exit 0, printing `MERGE #<n>`, only when <n> is open, Dan's, old and in the merge bucket.
      --own is for the session that opened <n>: it need not be old.
  old-pull-requests.py count --repo <owner/name>... [--now T] [--days 2] [--limit 200]
                             [--alert-out F] [--lists-out D]
      Per repository, `REPO<TAB><repo><TAB><old count><TAB><oldest age in days, or ->`, or
      `FAILED<TAB><repo><TAB><why>`. A repository the active account cannot read is read again
      with each of the Mac's other accounts' tokens, the active account never switched. With
      --alert-out, F is written with the alert (in the Slack alert standard) when any is old or
      any repository could not be read, and removed when there is nothing to look into. With
      --lists-out, each repository's old pull requests are sorted and its list kept in D.
  old-pull-requests.py mine --pr <owner/name>#<n>... [--deadline S]
      For the end of turn check (hooks/lib/session-open-prs.py), one line per pull request:
      `OPEN<TAB><pr><TAB><bucket><TAB><why><TAB><title>`, `SETTLED<TAB><pr><TAB><merged or closed>`,
      `FOREIGN<TAB><pr><TAB><author>` or `FAILED<TAB><pr><TAB><why>`. Age is not asked of these:
      the session that opened them is the one asking. After S seconds nothing more is asked of
      GitHub: the one being read is FAILED, and each not reached is `LATER<TAB><pr><TAB><why>`.
  OLD_PRS_GH names the gh to run, OLD_PRS_GH_TIMEOUT the seconds one call may take (60), and
  OLD_PRS_LISTS the folder the lists are kept in.

Exit 0 done, 2 GitHub could not be read or the arguments are wrong (said on stderr, and for list
with nothing on stdout), 3 a listing reached its --limit, 4 check refused the pull request.
"""
import json
import os
import re
import signal
import subprocess
import sys
import time
from datetime import datetime, timedelta, timezone

DAYS = 2
DEFAULT_LIMIT = 200
KEEP_HOURS = 36
OFFER_READS = 3
LIST_FIELDS = ("number,title,url,createdAt,isDraft,mergeable,reviewDecision,statusCheckRollup,author,"
               "headRefName,body,files,changedFiles,closingIssuesReferences")
VIEW_FIELDS = LIST_FIELDS + ",state"
COUNT_FIELDS = "number,createdAt,author"
RED_CONCLUSIONS = {"FAILURE", "TIMED_OUT", "CANCELLED", "ACTION_REQUIRED", "STARTUP_FAILURE"}
RED_STATES = {"FAILURE", "ERROR"}
MERGE, ASK, CLOSING = "merge", "ask", "ask about closing"
REPO = re.compile(r"[\w.-]+/[\w.-]+")

# A path is a test, or a project's notes, by these; anything else is read as code or instructions.
TEST_PATH = re.compile(r"(^|/)(tests?|Tests|__tests__|spec|fixtures)/|(^|/)test[-_][^/]*$|[-_.](test|spec)\.[A-Za-z]+$|_test\.[A-Za-z]+$|Tests?\.swift$", re.I)
NOTES_PATH = re.compile(r"(^|/)(README|DESIGN|CHANGELOG|NOTES)[^/]*\.md$|(^|/)docs/", re.I)
# A changed path that is a safety control, said with what makes it one.
CONTROL_PATHS = [
    (re.compile(r"(^|/)(CLAUDE|AGENTS)\.md$"), "the rules every session follows"),
    (re.compile(r"(^|/)\.github/|(^|/)CODEOWNERS$"), "what CI and review require"),
    (re.compile(r"(^|/)settings[^/]*\.json$|\.entitlements$"), "a settings or permissions file"),
    (re.compile(r"(^|/)\.[A-Za-z-]*ignore$"), "a list other tools read as what to leave out"),
    (re.compile(r"allow-?list|deny-?list|exempt|gate|guard|scan|permission|secret|polic|auth|"
                r"securi|firewall|sandbox|approval|(^|/|[-_])rules?[-_./]|floor|\.sha256$", re.I),
     "a file whose name says it decides what is allowed"),
    (re.compile(r"(^|/)hooks/"), "code a hook runs, which can refuse, allow or hold"),
]
# Words on a changed line that mean the line may change what a control decides.
CONTROL_WORDS = re.compile(r"\b(allow\w*|deny|denied|refus\w*|exempt\w*|bypass\w*|skip\w*|permission\w*|"
                           r"block\w*|hold|held|gate\w*|guard\w*|override\w*|approv\w*|decision\w*|"
                           r"no-verify|SKIP_\w+)\b", re.I)
# Words on a removed line that mean the line was a check.
CHECK_WORDS = re.compile(r"\b(assert\w*|expect\w*|checks?|checked|checking|verif\w*|validat\w*|ensur\w*|"
                         r"raise[sd]?|throw\w*|exit [1-9]\d*)\b", re.I)
DECISION_LINE = re.compile(r"\(Dan,|his words|Dan decided|Dan's decision|Dan chose", re.I)
SIGN_OFF_BODY = re.compile(r"sign[ -]?off|signs off|revers(e|es|ed|ing|al)\b", re.I)
# The number a branch starts with, after any folder. A number a second number follows is a date.
ISSUE_IN_BRANCH = re.compile(r"(?:^|/)(\d+)(?=-[A-Za-z]|$)")
CLOSING_IN_BODY = re.compile(r"\b(?:close[sd]?|fix(?:e[sd])?|resolve[sd]?):?\s+#(\d+)", re.I)
PULL_URL = re.compile(r"github\.com/([\w.-]+/[\w.-]+)/pull/\d+")

# Set by `mine`: the moment after which nothing more is asked of GitHub, and the seconds it was given.
DEADLINE = None
ALLOWED = None


class Unread(Exception):
    """GitHub could not be read: the message says what and why."""


class Where:
    """Which repository a reading is of and whose token reads it: neither names the repository gh
    finds from the folder it runs in, read as the active account."""

    def __init__(self, repo=None, token=None):
        self.repo, self.token = repo, token

    def args(self):
        return ["--repo", self.repo] if self.repo else []

    def issue(self, n):
        return f"repos/{self.repo or '{owner}/{repo}'}/issues/{n}"


HERE = Where()


def say(code, message):
    print(message, file=sys.stderr)
    sys.exit(code)


def parse_time(text):
    if not isinstance(text, str):
        return None
    try:
        when = datetime.fromisoformat(text.replace("Z", "+00:00"))
    except ValueError:
        return None
    return when if when.tzinfo else None


def gh(args, where=HERE):
    """Runs gh and returns its stdout, or raises Unread naming why."""
    exe = os.environ.get("OLD_PRS_GH") or "gh"
    try:
        timeout = float(os.environ.get("OLD_PRS_GH_TIMEOUT") or 60)
    except ValueError:
        timeout = 60.0
    if DEADLINE is not None:
        left = DEADLINE - time.monotonic()
        if left <= 0:
            raise Unread(f"the {ALLOWED:g} seconds allowed for this reading ran out before GitHub was asked")
        timeout = min(timeout, left)
    env = dict(os.environ)
    if where.token:
        env["GH_TOKEN"] = where.token
    try:
        # Its own process group, so a timeout stops gh and anything it started.
        proc = subprocess.Popen([exe] + args, stdout=subprocess.PIPE, stderr=subprocess.PIPE,
                                start_new_session=True, env=env)
    except OSError as e:
        raise Unread(f"could not run gh ({e})")
    try:
        out, err = proc.communicate(timeout=timeout)
    except subprocess.TimeoutExpired:
        try:
            os.killpg(proc.pid, signal.SIGKILL)
        except OSError:
            proc.kill()
        proc.communicate()
        raise Unread(f"gh did not answer within {timeout:.3g} seconds")
    if proc.returncode != 0:
        said = err.decode("utf-8", errors="replace").strip().splitlines()
        raise Unread(f"gh exited {proc.returncode}: {said[0] if said else 'it printed nothing'}")
    return out.decode("utf-8", errors="replace")


def gh_json(args, what, where=HERE):
    text = gh(args, where)
    if not text.strip():
        raise Unread(f"gh answered {what} with nothing")
    try:
        return json.loads(text)
    except ValueError:
        raise Unread(f"gh answered {what} with something that is not JSON")


def accounts():
    data = gh_json(["auth", "status", "--json", "hosts"], "which accounts are signed in")
    hosts = data.get("hosts") if isinstance(data, dict) else None
    entries = hosts.get("github.com") if isinstance(hosts, dict) else None
    logins = [e.get("login") for e in entries or [] if isinstance(e, dict) and isinstance(e.get("login"), str)]
    if not logins:
        raise Unread("gh names no account signed in to github.com")
    return logins


def read_pr(r):
    """One pull request from gh, held to the fields read here."""
    if not isinstance(r, dict) or not isinstance(r.get("number"), int):
        raise Unread("gh's answer holds an entry with no pull request number")
    n = r["number"]
    created = parse_time(r.get("createdAt"))
    if created is None:
        raise Unread(f"pull request #{n} has no readable createdAt, so its age is unknown")
    author = r.get("author") if isinstance(r.get("author"), dict) else {}
    return dict(r, created=created, login=author.get("login") or "")


def plural(n, word):
    return f"{n} {word}" + ("" if n == 1 else "s")


def repositories(n):
    return f"{n} {'repository' if n == 1 else 'repositories'}"


# ---------- state words, as #3614 shows them ----------

def red(checks):
    for c in checks or []:
        if not isinstance(c, dict):
            continue
        if c.get("__typename") == "StatusContext":
            if str(c.get("state") or "").upper() in RED_STATES:
                return True
        elif str(c.get("status") or "").upper() == "COMPLETED" and str(c.get("conclusion") or "").upper() in RED_CONCLUSIONS:
            return True
    return False


def state_words(pr):
    says = []
    if pr.get("isDraft"):
        says.append("draft")
    if pr.get("mergeable") == "CONFLICTING":
        says.append("conflicting")
    elif pr.get("mergeable") == "UNKNOWN":
        says.append("not yet checked for conflicts")
    if red(pr.get("statusCheckRollup")):
        says.append("checks red")
    if pr.get("reviewDecision") == "CHANGES_REQUESTED":
        says.append("changes requested")
    if pr.get("reviewDecision") == "APPROVED":
        says.append("approved")
    return ", ".join(says) or "waiting"


# ---------- buckets ----------

def closing_numbers(pr):
    """The numbers the pull request says it closes: never one it only mentions, or its title's."""
    nums = [ref["number"] for ref in pr.get("closingIssuesReferences") or []
            if isinstance(ref, dict) and isinstance(ref.get("number"), int)]
    nums += [int(m.group(1)) for m in CLOSING_IN_BODY.finditer(pr.get("body") or "")]
    m = ISSUE_IN_BRANCH.search(pr.get("headRefName") or "")
    if m:
        nums.append(int(m.group(1)))
    return [n for i, n in enumerate(nums) if n != pr["number"] and n not in nums[:i]]


def read_issue(n, where):
    """The issue numbered n, or None when that number is a pull request or nothing. Read at the
    issues endpoint: `gh issue view` answers a pull request's number with the pull request, and only
    the endpoint's pull_request key tells the two apart."""
    try:
        got = gh_json(["api", where.issue(n)], f"issue #{n}", where)
    except Unread as e:
        if "(HTTP 404)" in str(e):
            return None
        raise
    if not isinstance(got, dict):
        raise Unread(f"gh answered issue #{n} with something that is not an issue")
    return None if "pull_request" in got else got


def how_closed(n, issue, pr, where):
    reason = str(issue.get("state_reason") or "").lower().replace("_", " ")
    if reason != "completed":
        return f"issue #{n} was closed as {reason}" if reason else f"issue #{n} was closed"
    linked = gh_json(["issue", "view", str(n)] + where.args() + ["--json", "closedByPullRequestsReferences"],
                     f"issue #{n}", where)
    for ref in (linked.get("closedByPullRequestsReferences") if isinstance(linked, dict) else None) or []:
        m = ref.get("number") if isinstance(ref, dict) else None
        if not isinstance(m, int) or m == pr["number"]:
            continue
        other = gh_json(["pr", "view", str(m)] + where.args() + ["--json", "number,state"], f"pull request #{m}", where)
        if isinstance(other, dict) and other.get("state") == "MERGED":
            # Unnumbered: a question that quotes this must name one pull request, the one asked about.
            return f"issue #{n} is closed and another pull request merged for it"
    return f"issue #{n} was closed as completed without this pull request"


def closed_issues(pr, where):
    """(how each was closed, None) when the pull request closes at least one issue and every issue
    it closes is closed; (None, why it is put to Dan) when one could not be read; else (None, None)."""
    said = []
    for n in closing_numbers(pr):
        try:
            issue = read_issue(n, where)
            if issue is None:
                continue
            if str(issue.get("state") or "").lower() != "closed":
                return None, None
            said.append(how_closed(n, issue, pr, where))
        except Unread as e:
            return None, f"issue #{n} could not be read ({e})"
    return ("; ".join(said), None) if said else (None, None)


def path_reason(path):
    if NOTES_PATH.search(path):
        return None
    if TEST_PATH.search(path):
        return f"it changes the test {path}, and a changed test changes what passes"
    for rx, what in CONTROL_PATHS:
        if rx.search(path):
            return f"it changes {path}, {what}"
    return None


def diff_reason(diff):
    """Why the diff is put to Dan, or None."""
    current = ""
    for line in diff.splitlines():
        if line.startswith("diff --git "):
            current = line.split(" b/", 1)[-1]
            why = path_reason(current)
            if why and TEST_PATH.search(current):
                return why
            continue
        if line.startswith(("+++", "---", "@@", "index ")) or not line.startswith(("+", "-")):
            continue
        body = line[1:]
        if line.startswith("-") and DECISION_LINE.search(body):
            return f"it removes a recorded decision from {current}"
        if NOTES_PATH.search(current):
            continue
        # isExempt and allow_list are read as the words they join.
        words = re.sub(r"([a-z])([A-Z])", r"\1 \2", body).replace("_", " ")
        m = CONTROL_WORDS.search(words)
        if m:
            return f"a changed line in {current} mentions {m.group(0).lower()}, so it may change what a control decides"
        m = CHECK_WORDS.search(words) if line.startswith("-") else None
        if m:
            return f"a removed line in {current} drops a check ({m.group(0).lower()})"
    return None


def bucket(pr, where=HERE):
    """(bucket, why, sure) for one pull request of Dan's. sure is False when it is put to Dan only
    because something about it could not be read, which a later reading may answer differently."""
    closed, unread = closed_issues(pr, where)
    if closed:
        return CLOSING, closed, True
    if pr.get("isDraft"):
        return ASK, "it is a draft", True
    if unread:
        return ASK, unread, False
    if SIGN_OFF_BODY.search(pr.get("body") or ""):
        return ASK, "its description says it waits on Dan's sign off", True
    files = [f.get("path") for f in pr.get("files") or [] if isinstance(f, dict) and isinstance(f.get("path"), str)]
    total = pr.get("changedFiles") if isinstance(pr.get("changedFiles"), int) else len(files)
    if total > len(files):
        return ASK, f"it changes {total} files and only {len(files)} could be read", True
    for p in files:
        why = path_reason(p)
        if why:
            return ASK, why, True
    try:
        diff = gh(["pr", "diff", str(pr["number"])] + where.args(), where)
    except Unread as e:
        return ASK, f"its changes could not be read ({e})", False
    why = diff_reason(diff)
    if why:
        return ASK, why, True
    return MERGE, "it changes no safety control", True


# ---------- the kept list ----------

def lists_dir():
    home = os.environ.get("CLAUDE_HOME") or os.path.expanduser("~/.claude")
    return os.environ.get("OLD_PRS_LISTS") or os.path.join(home, "state", "old-prs", "lists")


def list_path(repo, folder=None):
    return os.path.join(folder or lists_dir(), repo.lower().replace("/", "__") + ".json")


def stamp(when):
    return when.astimezone(timezone.utc).isoformat()


def row_of(pr, b, why):
    return {"number": pr["number"], "created": stamp(pr["created"]), "state": state_words(pr), "bucket": b,
            "why": why, "title": str(pr.get("title") or "")}


def sound_row(r):
    return (isinstance(r, dict) and isinstance(r.get("number"), int) and parse_time(r.get("created")) is not None
            and r.get("bucket") in (MERGE, ASK, CLOSING)
            and all(isinstance(r.get(k), str) for k in ("state", "why", "title")))


def kept(repo, folder=None):
    """The list kept for a repository, or None when there is none that can be read whole."""
    try:
        with open(list_path(repo, folder)) as f:
            d = json.load(f)
    except (OSError, ValueError):
        return None
    if not isinstance(d, dict) or d.get("repo") != repo.lower() or parse_time(d.get("read")) is None:
        return None
    if not isinstance(d.get("rows"), list) or not all(sound_row(r) for r in d["rows"]):
        return None
    if not isinstance(d.get("days"), int) or not isinstance(d.get("open"), int):
        return None
    offered = d.get("offered") if isinstance(d.get("offered"), dict) else {}
    d["offered"] = {k: v for k, v in offered.items() if isinstance(v, str) and parse_time(v) is not None}
    return d


def write_kept(data, folder=None):
    """Writes a kept list whole. One that cannot be written is said, and the next run reads GitHub."""
    path = list_path(data["repo"], folder)
    try:
        os.makedirs(os.path.dirname(path), exist_ok=True)
        tmp = f"{path}.{os.getpid()}"
        with open(tmp, "w") as f:
            json.dump(data, f)
        os.replace(tmp, path)
    except OSError as e:
        print(f"old-pull-requests.py: the list for {data['repo']} could not be kept at {path} ({e}), "
              "so the next run reads GitHub for it again", file=sys.stderr)


def keep(repo, old, total, o, where, folder=None):
    """Sorts a repository's old pull requests and keeps the list, with when each row still on it
    was last offered to Dan."""
    rows = []
    for r in sorted(old, key=lambda r: (r["created"], r["number"])):
        b, why, _ = bucket(r, where)
        rows.append(row_of(r, b, why))
    before = kept(repo, folder) or {}
    still = {str(r["number"]) for r in rows}
    data = {"repo": repo.lower(), "read": stamp(o["now"]), "days": o["days"], "open": total, "rows": rows,
            "offered": {k: v for k, v in (before.get("offered") or {}).items() if k in still}}
    write_kept(data, folder)
    return data


def forget(pr):
    """Takes a pull request that no longer waits off its repository's kept list."""
    m = PULL_URL.search(str(pr.get("url") or ""))
    data = kept(m.group(1)) if m else None
    if data and any(r["number"] == pr["number"] for r in data["rows"]):
        data["rows"] = [r for r in data["rows"] if r["number"] != pr["number"]]
        write_kept(data)


# ---------- the subcommands ----------

def parse(argv, takes_number=False):
    opts = {"now": None, "days": DAYS, "limit": DEFAULT_LIMIT, "repos": [], "alert": None, "lists": None,
            "number": None, "own": False, "fresh": False}
    i = 0
    while i < len(argv):
        a = argv[i]
        if a in ("--own", "--fresh"):
            opts[a[2:]] = True
            i += 1
            continue
        if a in ("--now", "--days", "--limit", "--repo", "--alert-out", "--lists-out") and i + 1 < len(argv):
            v = argv[i + 1]
            if a == "--now":
                opts["now"] = parse_time(v)
                if opts["now"] is None:
                    say(2, f"--now takes a time with its zone, such as 2026-12-08T12:00:00Z, got {v!r}")
            elif a in ("--days", "--limit"):
                try:
                    opts[a[2:]] = int(v)
                except ValueError:
                    say(2, f"{a} takes a number, got {v!r}")
                if opts[a[2:]] < 1:
                    say(2, f"{a} must be at least 1")
            elif a == "--repo":
                if not REPO.fullmatch(v):
                    say(2, f"--repo takes owner/name, got {v!r}")
                opts["repos"].append(v)
            elif a == "--lists-out":
                opts["lists"] = v
            else:
                opts["alert"] = v
            i += 2
            continue
        if takes_number and opts["number"] is None and re.fullmatch(r"\d+", a):
            opts["number"] = int(a)
            i += 1
            continue
        say(2, f"unknown argument {a!r}")
    if takes_number and opts["number"] is None:
        say(2, "name the pull request by its number")
    opts["now"] = opts["now"] or datetime.now(timezone.utc)
    return opts


def listed(where, fields, limit):
    rows = gh_json(["pr", "list"] + where.args() + ["--state", "open", "--limit", str(limit), "--json", fields],
                   "the list of open pull requests", where)
    if not isinstance(rows, list):
        raise Unread("gh's answer is not a list of pull requests")
    if len(rows) >= limit:
        raise OverflowError(f"gh returned {len(rows)} open pull requests, its whole --limit, and it lists newest "
                            "first, so the oldest may be cut off; run again with a higher --limit")
    return [read_pr(r) for r in rows]


def the_list(o, fresh):
    """(the list of this repository's old pull requests, whether it is the kept one). The kept one
    is said while it is younger than KEEP_HOURS; otherwise GitHub is read and the list kept."""
    try:
        got = gh_json(["repo", "view", "--json", "nameWithOwner"], "which repository this is")
    except Unread as e:
        raise Unread(f"could not tell which repository this is: {e}")
    repo = got.get("nameWithOwner") if isinstance(got, dict) else None
    if not isinstance(repo, str) or not REPO.fullmatch(repo):
        raise Unread("could not tell which repository this is: gh named none")
    data = None if fresh else kept(repo)
    if data and data["days"] == o["days"]:
        age = o["now"] - parse_time(data["read"])
        if timedelta(0) <= age < timedelta(hours=KEEP_HOURS):
            return data, True
    try:
        mine = set(accounts())
    except Unread as e:
        raise Unread(f"could not tell which accounts are Dan's, so whose pull requests are his is unknown: {e}")
    try:
        rows = listed(HERE, LIST_FIELDS, o["limit"])
    except Unread as e:
        raise Unread(f"could not list this repository's open pull requests: {e}")
    cutoff = o["now"] - timedelta(days=o["days"])
    old = [r for r in rows if r["login"] in mine and r["created"] < cutoff]
    return keep(repo, old, len(rows), o, HERE), False


def read_list(o, fresh=False):
    try:
        return the_list(o, fresh)
    except Unread as e:
        say(2, f"UNLISTED {e}. Say so; this is not the same as having none.")
    except OverflowError as e:
        say(3, f"TRUNCATED {e}")


def row_words(r, now):
    days = (now - parse_time(r["created"])).days
    return f"#{r['number']} [{plural(days, 'day')}, {r['state']}] {r['bucket']}: {r['why']} | {r['title']}"


def cmd_list(argv):
    o = parse(argv)
    data, from_kept = read_list(o, o["fresh"])
    rows = data["rows"]
    if not rows:
        return 0
    tally = {b: sum(1 for r in rows if r["bucket"] == b) for b in (MERGE, ASK, CLOSING)}
    if from_kept:
        hours = int((o["now"] - parse_time(data["read"])).total_seconds() // 3600)
        age = (f"as read {plural(hours, 'hour') if hours else 'less than an hour'} ago "
               "(old-pull-requests.py list --fresh reads GitHub now)")
    else:
        age = "read from GitHub just now"
    sys.stdout.reconfigure(errors="replace")
    print("\n".join("OLD PR " + row_words(r, o["now"]) for r in rows))
    print(f"OLD PRS {len(rows)} of {data['open']} open pull requests here are Dan's and older than {o['days']} days: "
          f"{tally[MERGE]} to merge, {tally[ASK]} to ask Dan about, {tally[CLOSING]} to ask him about closing, {age}")
    return 0


def one(n, o, own=False):
    """The named pull request, read from GitHub now, and why it is refused when it is not open,
    Dan's and old: (pr, refusal). Age is not asked of a pull request the asking session opened."""
    mine = set(accounts())
    pr = read_pr(gh_json(["pr", "view", str(n), "--json", VIEW_FIELDS], f"pull request #{n}"))
    if pr.get("state") != "OPEN":
        return pr, f"#{n} is {str(pr.get('state') or 'not open').lower()}, not open"
    if pr["login"] not in mine:
        return pr, f"#{n} was opened by {pr['login'] or 'nobody this Mac knows'}, not by one of Dan's accounts"
    if not own and pr["created"] >= o["now"] - timedelta(days=o["days"]):
        return pr, f"#{n} is not older than {o['days']} days, so the session that opened it may still be working on it"
    return pr, None


def cmd_offer(argv):
    o = parse(argv)
    data, from_kept = read_list(o)
    reads = 0
    while True:
        waiting = [r for r in data["rows"] if r["bucket"] != MERGE]
        if not waiting:
            return 0
        # Never offered sorts first, then the one offered longest ago, so no answer holds the slot.
        waiting.sort(key=lambda r: (data["offered"].get(str(r["number"]), ""), r["created"], r["number"]))
        pick = waiting[0]
        if from_kept and reads == OFFER_READS:
            # That many rows in a row no longer held, so the kept list is not worth reading on.
            data, from_kept = read_list(o, True)
            continue
        if from_kept:
            reads += 1
            try:
                pr, refusal = one(pick["number"], o)
                now_row = None if refusal else row_of(pr, *bucket(pr)[:2])
            except Unread as e:
                say(2, f"UNREAD pull request #{pick['number']} could not be read again before Dan is asked about it: {e}")
            data["rows"] = [now_row if r is pick else r for r in data["rows"] if now_row or r is not pick]
            if now_row is None or now_row["bucket"] == MERGE:
                write_kept(data)
                continue
            pick = now_row
        data["offered"][str(pick["number"])] = stamp(o["now"])
        write_kept(data)
        more = len(waiting) - 1
        sys.stdout.reconfigure(errors="replace")
        print("ASK PR " + row_words(pick, o["now"]))
        if more:
            print(f"ASK MORE {more} more of Dan's old pull requests here {'waits' if more == 1 else 'wait'} on his answer")
        return 0


def cmd_check(argv):
    o = parse(argv, takes_number=True)
    n = o["number"]
    try:
        pr, refusal = one(n, o, o["own"])
    except Unread as e:
        say(2, f"UNREAD pull request #{n} could not be read: {e}")
    if refusal:
        if pr.get("state") != "OPEN":
            forget(pr)
        print(f"NOT MERGED {refusal}")
        return 4
    b, why, _ = bucket(pr)
    if b != MERGE:
        print(f"NOT MERGED #{n} is in the {b} bucket: {why}")
        return 4
    print(f"MERGE #{n} {why}")
    return 0


def cmd_close(argv):
    print("NOT CLOSED nothing here closes a pull request. One is closed only on Dan's own pick in a picker that "
          "names it, which /next-issue asks him (its SKILL.md, section 3).")
    return 4


def search_link(repo, cutoff):
    return f"https://github.com/{repo}/pulls?q=is%3Apr+is%3Aopen+created%3A%3C{cutoff:%Y-%m-%d}"


def alert_text(found, failed, days, cutoff):
    """The alert, or None when there is nothing to look into. Failures come first: a count that
    could not read a repository is not a count of it."""
    # The standard takes one link as a closing line of its own, and several as one per listed thing.
    if failed:
        lines = [f"*The count of old pull requests could not read {repositories(len(failed))}*"]
        one = len(failed) == 1
        lines += [f"• {repo}" if one else f"• <https://github.com/{repo}/pulls|{repo}>" for repo, _ in failed[:5]]
        if len(failed) > 5:
            lines.append(f"and {len(failed) - 5} more")
        said = failed[0][1].replace("`", "'")
        cut = said if len(said) <= 480 else said[:480].rsplit(" ", 1)[0]
        lines.append(f"```{cut}```")
        if one:
            lines.append(f"<https://github.com/{failed[0][0]}/pulls|Open pull requests>")
        return "\n".join(lines) + "\n"
    rows = [(repo, n, oldest) for repo, n, oldest in found if n > 0]
    if not rows:
        return None
    total = sum(n for _, n, _ in rows)
    head = (f"*{plural(total, 'pull request')} {'is' if total == 1 else 'are'} older than {days} days in "
            f"{repositories(len(rows))}*")
    rows.sort(key=lambda r: (-r[1], r[0]))
    one = len(rows) == 1
    lines = [head] + [f"• {repo if one else f'<{search_link(repo, cutoff)}|{repo}>'}: {n}, the oldest {plural(oldest, 'day')}"
                      for repo, n, oldest in rows[:5]]
    if len(rows) > 5:
        lines.append(f"and {len(rows) - 5} more")
    if one:
        lines.append(f"<{search_link(rows[0][0], cutoff)}|View old pull requests>")
    return "\n".join(lines) + "\n"


def cmd_count(argv):
    o = parse(argv)
    if not o["repos"]:
        say(2, "count needs at least one --repo; no repository named is never a count of none")
    cutoff = o["now"] - timedelta(days=o["days"])
    try:
        mine = accounts()
    except Unread as e:
        say(2, f"UNCOUNTED could not tell which accounts are Dan's: {e}")
    found, failed = [], []
    for repo in dict.fromkeys(o["repos"]):
        rows, why, where = None, None, None
        for token in [None] + mine:
            try:
                where = Where(repo, None if token is None else gh(["auth", "token", "-u", token]).strip())
                rows = listed(where, LIST_FIELDS if o["lists"] else COUNT_FIELDS, o["limit"])
                break
            except Unread as e:
                why = why or str(e)
            except OverflowError as e:
                why = str(e)
                break
        if rows is None:
            failed.append((repo, why or "it could not be read"))
            print(f"FAILED\t{repo}\t{why}")
            continue
        old = [r for r in rows if r["login"] in mine and r["created"] < cutoff]
        oldest = max(((o["now"] - r["created"]).days for r in old), default=None)
        found.append((repo, len(old), oldest))
        print(f"REPO\t{repo}\t{len(old)}\t{'-' if oldest is None else oldest}")
        if o["lists"]:
            keep(repo, old, len(rows), o, where, o["lists"])
    if o["alert"]:
        text = alert_text(found, failed, o["days"], cutoff)
        if text is None:
            try:
                os.remove(o["alert"])
            except FileNotFoundError:
                pass
        else:
            tmp = f"{o['alert']}.{os.getpid()}"
            with open(tmp, "w") as f:
                f.write(text)
            os.replace(tmp, o["alert"])
    return 2 if failed else 0


def cmd_mine(argv):
    """For the end of turn check: which of the named pull requests are still open and Dan's, and
    whether each may merge or waits on him."""
    global DEADLINE, ALLOWED
    prs, i = [], 0
    while i < len(argv):
        if argv[i] == "--pr" and i + 1 < len(argv) and re.fullmatch(r"[\w.-]+/[\w.-]+#\d+", argv[i + 1]):
            prs.append(argv[i + 1])
        elif argv[i] == "--deadline" and i + 1 < len(argv) and re.fullmatch(r"\d+(\.\d+)?", argv[i + 1]):
            ALLOWED = float(argv[i + 1])
            DEADLINE = time.monotonic() + ALLOWED
        else:
            say(2, f"mine takes --pr <owner/name>#<number> and --deadline <seconds>, got {argv[i]!r}")
        i += 2
    if not prs:
        say(2, "mine needs at least one --pr")
    try:
        mine = accounts()
    except Unread as e:
        say(2, f"UNREAD could not tell which accounts are Dan's: {e}")
    failed = False
    for key in dict.fromkeys(prs):
        repo, _, n = key.partition("#")
        if DEADLINE is not None and time.monotonic() >= DEADLINE:
            # Not a failed reading: nothing was asked about this one, and the next run asks.
            print(f"LATER\t{key}\tthe {ALLOWED:g} seconds allowed ran out before it was read")
            continue
        got, why, where = None, None, None
        for token in [None] + mine:
            try:
                where = Where(repo, None if token is None else gh(["auth", "token", "-u", token]).strip())
                got = gh_json(["pr", "view", n] + where.args() + ["--json", VIEW_FIELDS], f"pull request {key}", where)
                break
            except Unread as e:
                why = why or str(e)
        line = None
        author = got.get("author") if isinstance(got, dict) and isinstance(got.get("author"), dict) else {}
        if not isinstance(got, dict):
            why = why or "it could not be read"
        elif got.get("state") != "OPEN":
            line = f"SETTLED\t{key}\t{str(got.get('state') or 'unknown').lower()}"
        elif author.get("login") not in mine:
            line = f"FOREIGN\t{key}\t{author.get('login') or 'unknown'}"
        else:
            try:
                b, said, sure = bucket(read_pr(got), where)
            except Unread as e:
                b, said, sure = ASK, str(e), False
            if sure:
                title = str(got.get("title") or "").replace("\t", " ")
                line = f"OPEN\t{key}\t{b}\t{said.replace(chr(9), ' ')}\t{title}"
            else:
                # Not told as waiting on Dan: a later turn's reading may find it merges.
                why = f"it is open, but whether it may merge could not be read: {said}"
        if line is None:
            failed = True
            line = f"FAILED\t{key}\t{why}"
        print(line.replace("\n", " "))
    return 2 if failed else 0


def main(argv):
    cmds = {"list": cmd_list, "offer": cmd_offer, "check": cmd_check, "close": cmd_close, "count": cmd_count,
            "mine": cmd_mine}
    if argv and argv[0] in cmds:
        return cmds[argv[0]](argv[1:])
    return cmd_list(argv)


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
