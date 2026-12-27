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
than one, so authors are filtered here. An account not signed in here can be his on the other Mac
or somebody else's, so an old pull request opened by one is never listed, offered or passed by
`check`; `list` says how many were left out and by which account (#5811), and the kept list
holds that count. A list kept before it did still serves `offer`, which says none of them, and
is read from GitHub again by `list`, never taken for none left out.

CHECKS. A check is one workflow's job of one name, or one commit status, and it is judged by its
newest run, as the merge gates judge it (mt_check_verdicts in hooks/lib/merge-read.sh, #5656):
GitHub lists every run of a check on the head, so a failure a later run passed would otherwise
hold the pull request for good. Newest is by start time. A check with a run not finished has
not finished, whatever its other runs say; runs that cannot be put in order (one has no start
time, two share the newest) all count; and a skipped run never answers for one that ran. Checks
of one name whose details links lead to different sites, and checks with no name, are never read
as one check, which the gates' reader does not tell apart. test-old-pull-requests-runs.sh holds
this reading against the gates' own over generated check lists.

AGE. From each pull request's own createdAt against --now (the clock by default), so no test
depends on the calendar day. Older than 2 days means more than exactly 2 days.

BUCKETS. Each old pull request is sorted into one of three, by the first rule that holds:
  ask about closing  every issue it closes is closed, so Dan may want it closed unmerged. The
         issues are the ones GitHub links as closing, the ones its description names with a
         closing keyword (closes, fixes, resolves #n), and the ones its branch names, as mod-kit's
         one reader of a branch reads them (hooks/lib/branch-issues.mjs, run under node; never the
         year of a date, a version or an agent's random id). Each number is
         confirmed an issue at the issues endpoint, because GitHub answers a pull request's number
         as readily as an issue's; one that is a pull request or nothing is left out. With one
         issue still open, or none named, the pull request is sorted by the rules below.
  ask    it is not ready to merge: it is a draft, its description mentions Dan's sign off on
         any line but one recording it as given ("Dan's sign off: given on 2026-12-09"), an
         issue it names could not be read, a reviewer asked for changes or a required review is
         missing, it conflicts with its base or GitHub has not said whether it does, a check did
         not pass or has not finished, no check has reported on it, or its base is not the
         default branch and is the branch of an open pull request that another account opened
         or that would not be in the merge bucket itself, or of no open pull request (the
         watcher stops on both), or its base could not be read.
  merge  none of those: it has no conflict and every check on it is green.
A draft is a question only where a draft means held. In a repository whose drafts wait for their
merge turn (.claude/drafts-until-turn.json, read by hooks/lib/drafts_until_turn.py as the merge
helper and the opening step read it, #5018), every pull request opens as a draft and the helper
marks it ready at its turn, so there being a draft holds nothing: the rules above decide it, and
so do HOLD_WORDS, a draft whose title or description holds it ("Do not merge", "Held for Dan",
"Draft until ...", WIP) being a question.
A section of its description saying why it is held (Held as a draft, Before merging) is quoted in
the question and moves no pull request out of merge (Dan, 2026-12-15).
What a pull request changes is not judged here. Dan's rule: "if it's ready to merge and all checks
are green, it can merge". The merge itself is merge-when-ready.sh's, whose gates judge it again.
A reading that is not plainly ready leans toward ask: no check reported is not every check green.

ITS OWN SESSION (--own, and `mine`). The session that opened a pull request hands it to the
watcher, which waits for its checks. So for that session checks still running, none reported yet
and a conflict GitHub has not worked out are no refusal: only a draft, a conflict, a check that
did not pass, a review that is asked for or missing, and a description that waits on Dan are.
Its words still say when GitHub has not said whether it conflicts, never that it has no conflict.

WHETHER IT CONFLICTS. GitHub works this out only after it is asked, and answers UNKNOWN until
then. settle() is the one reader of it here: check and offer ask GitHub again, at most
SETTLE_READS more times inside SETTLE_SECONDS of waiting, each wait timed by the shared polling
policy (hooks/lib/gh-poll.sh, through gh_poll.py). The asking also ends early when the policy
cannot be read, a wait cannot be made, or the policy holds the next look past the wait. What an
answer still not given then does depends on the path:
  check and offer   the pull request is a question for Dan, never a merge.
  check --own, mine the pull request stays in the merge bucket and is handed to the session's
                    watcher, which waits on it, and its words say GitHub has not said, never that
                    it has no conflict.
A listing and `mine` read an unsaid one once more at once, with no wait, since nothing merges from
a row and the end of turn check waits for nothing.

THE KEPT LIST. Sorting reads each pull request's issues from GitHub, so a repository's sorted
list is kept in state/old-prs/lists/ and said again, with its age,
for 36 hours. The daily count writes it for every repository it counts; `list` writes it when it
has none that young. A kept row can be out of date, so nothing acts on one: `check` and `offer`
read the pull request from GitHub again first, and drop a row that no longer holds.

Usage:
  old-pull-requests.py list  [--fresh] [--now T] [--days 2] [--limit 200]
      In the repository it runs in, never another. One `OLD PR #<n> [<age>, <state>] <bucket>:
      <why> | <title>` row per old pull request, oldest first, then an `OLD PRS` line saying how
      old the reading is. Then, when any open pull request older than that was opened by an
      account not signed in to gh on this Mac, one `LEFT OUT` line with how many and by which
      account. Nothing when none is old. --fresh reads GitHub whatever is kept.
  old-pull-requests.py offer [--now T] [--days 2] [--limit 200]
      The one old pull request to put to Dan in this picker, as `ASK PR #<n> [<age>, <state>]
      <bucket>: <why> | <title>`, then `ASK STACKED <sentence>` saying what it is stacked on (a
      pull request by number and title, a branch no open pull request merges, or that this could
      not be read) when its why does not already say so, `ASK HELD <sentence>` quoting the first
      sentence of a section of its description saying why it is held, when it has one, `ASK
      WAITING <sentence>` naming how many and which old pull requests are stacked on it and wait
      on this answer, when any are, `ASK CLOSE Close pull request <n> unmerged`, the close
      answer's words, always, then `ASK MORE` saying how many others wait, when any do. A stack is
      one question, about its bottom (#5256): a row whose bottom the walk down its stack finds
      (another row waiting on Dan) is not offered itself but waits under that bottom's question;
      one in a stack that loops back, or more than STACK_DEPTH steps above its bottom, is asked
      about as itself. It is the one
      offered longest ago, never offered first, so each comes round whatever he answers, and it is
      read from GitHub again before it is printed. Nothing when none waits on him.
  old-pull-requests.py check <n> [--own] [--repo <owner/name>] [--now T] [--days 2]
      Exit 0, printing `MERGE #<n>`, only when <n> is open, Dan's, old and in the merge bucket.
      --own is for the session that opened <n>: it need not be old, and its checks need not have
      finished. With --repo it is that repository's <n>, whatever folder the command runs in,
      read with whichever of the Mac's accounts can read it; without, the folder's repository's.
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
      `OPEN<TAB><pr><TAB><bucket><TAB><why><TAB><title><TAB><runs, no-runs or unread>` (whether its
      base branch holds .claude/verification/areas.json, so a merge is held for a verification
      run), `SETTLED<TAB><pr><TAB><merged or closed>`,
      `FOREIGN<TAB><pr><TAB><author>` or `FAILED<TAB><pr><TAB><why>`. Age is not asked of these:
      the session that opened them is the one asking. After S seconds nothing more is asked of
      GitHub: the one being read is FAILED, and each not reached is `LATER<TAB><pr><TAB><why>`.
  OLD_PRS_NODE names the node that runs the reader of a branch. OLD_PRS_SLEEP names a command run
  with the seconds in place of each wait settle() sleeps, and OLD_PRS_POLL_LIB the polling policy's
  library in place of hooks/lib/gh-poll.sh (both for tests).
  OLD_PRS_GH names the gh to run, OLD_PRS_GH_TIMEOUT the seconds one call may take (60), and
  OLD_PRS_LISTS the folder the lists are kept in.

Exit 0 done, 2 GitHub could not be read or the arguments are wrong (said on stderr, and for list
with nothing on stdout), 3 a listing reached its --limit, 4 check refused the pull request, 75 a call
was held by the GitHub allowance floor kept for merges (hooks/lib/gh-allowance.sh): what it printed
is partial, each read it did not make saying so.
"""
import json
import os
import re
import signal
import subprocess
import sys
import time
import urllib.parse
from datetime import datetime, timedelta, timezone

DAYS = 2
DEFAULT_LIMIT = 200
KEEP_HOURS = 36
OFFER_READS = 3
LIST_FIELDS = ("number,title,url,createdAt,isDraft,mergeable,reviewDecision,statusCheckRollup,author,"
               "headRefName,baseRefName,isCrossRepository,body,closingIssuesReferences")
VIEW_FIELDS = LIST_FIELDS + ",state"
COUNT_FIELDS = "number,createdAt,author"
AREAS_FILE = ".claude/verification/areas.json"
GREEN_CONCLUSIONS = {"SUCCESS", "NEUTRAL", "SKIPPED"}
MERGE, ASK, CLOSING = "merge", "ask", "ask about closing"
NO_ANSWER = "GitHub has not said whether it conflicts with its base"
REPO = re.compile(r"[\w.-]+/[\w.-]+")
# Whether a description holds the pull request for Dan's sign off. A miss merges it, and no reading
# of prose tells a sign off given from one still to come every time, so every mention of a sign off
# (sign off, sign-off, signoff, signs off, signed off, signing off, broken across a line or not)
# holds it. The one exception is a record line: a line that is exactly the record, "Dan's sign off:
# given on 2026-12-09", where only a list marker, bold around the label, a missing "on" and a final
# period may differ, and the date must be a real one. A record line clears its own mention, never
# another.
SIGN_OFF_MENTION = re.compile(r"\bsign(?:s|ed|ing)?(?:[ \t]*\r?\n[ \t]*|[ -])?offs?\b", re.I)
_RECORD_LABEL = r"Dan[\u2019']s sign[ -]?off"
SIGN_OFF_RECORD = re.compile(
    r"(?:[-*] )?(?:\*\*" + _RECORD_LABEL + r"(?::\*\*|\*\*:)|" + _RECORD_LABEL + r":)"
    r" given (?:on )?(\d{4}-\d{2}-\d{2})\.?[ \t]*\r?", re.I)


def is_sign_off_record(line):
    """Whether line is a record line whose date is a real date."""
    m = SIGN_OFF_RECORD.fullmatch(line)
    if not m:
        return False
    try:
        datetime.strptime(m.group(1), "%Y-%m-%d")
    except ValueError:
        return False
    return True


def waits_on_sign_off(body):
    for m in SIGN_OFF_MENTION.finditer(body):
        start = body.rfind("\n", 0, m.start()) + 1
        end = body.find("\n", m.end())
        line = body[start:] if end < 0 else body[start:end]
        if "\n" in m.group(0) or not is_sign_off_record(line):
            return True
    return False


# The door to mod-kit's issuesOfBranch, the one reader of the issues a branch names, which sits in
# the hooks folder beside the skills folder both in the checkout and once installed.
HEAD_READER = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", "hooks", "lib", "branch-issues.mjs")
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


# No bytecode cache beside the helper: hooks/lib is carried by the sync (#2919).
sys.dont_write_bytecode = True
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", "hooks", "lib"))
import gh_allowance  # noqa: E402
import gh_poll  # noqa: E402
import drafts_until_turn  # noqa: E402

# The helper's sentence once a call is held by the allowance floor, so the run ends with its exit.
HELD = None
# The modes that read one pull request, a call or two before a merge Dan was offered, which the floor
# keeps room for: they read without it (Dan, 2026-12-10, #4841). The listing modes stay held.
UNHELD_MODES = ("check", "close")
MODE = "list"


def _plain(exe, args, env, timeout):
    """gh run as itself, in its own process group so a timeout stops it and anything it started."""
    proc = subprocess.Popen([exe] + args, stdout=subprocess.PIPE, stderr=subprocess.PIPE,
                            stdin=subprocess.DEVNULL, start_new_session=True, env=env)
    try:
        out, err = proc.communicate(timeout=timeout)
    except subprocess.TimeoutExpired:
        try:
            os.killpg(proc.pid, signal.SIGKILL)
        except OSError:
            proc.kill()
        proc.communicate()
        raise
    return subprocess.CompletedProcess(proc.args, proc.returncode, out, err)


def gh(args, where=HERE):
    """Runs gh through the allowance helper and returns its stdout, or raises Unread naming why."""
    global HELD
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
        if MODE in UNHELD_MODES:
            proc = _plain(exe, args, env, timeout)
        else:
            # The helper runs it in its own process group, so a timeout stops gh and anything it started.
            proc = gh_allowance.run(args, exe=exe, env=env, text=False, stdin=subprocess.DEVNULL, timeout=timeout)
    except gh_allowance.Stopped as e:
        HELD = e.said
        raise Unread(f"{gh_allowance.MARK} {e.said}")
    except OSError as e:
        raise Unread(f"could not run gh ({e})")
    except subprocess.TimeoutExpired:
        raise Unread(f"gh did not answer within {timeout:.3g} seconds")
    out, err = proc.stdout, proc.stderr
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

RUN_STARTED = re.compile(r"[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z")


def first_given(*values):
    return next((v for v in values if v is not None and v is not False), None)


def site_of(link):
    if not isinstance(link, str):
        return ""
    try:
        return urllib.parse.urlsplit(link).netloc.lower()
    except ValueError:
        return link


def run_of(entry, position):
    if not isinstance(entry, dict):
        return {"check": ("unreadable", position), "apart": None, "name": "one that could not be read",
                "done": True, "settled": True, "passed": False, "skipped": False, "started": None}
    kind = first_given(entry.get("__typename"), "")
    workflow = first_given(entry.get("workflowName"), "")
    name = first_given(entry.get("name"), entry.get("context"))
    if kind == "StatusContext":
        result = str(entry.get("state") or "").upper()
        done, passed = result not in ("PENDING", "EXPECTED", ""), result == "SUCCESS"
        settled = done
    else:
        result = str(entry.get("conclusion") or "").upper()
        done = str(entry.get("status") or "").upper() == "COMPLETED"
        passed = result in GREEN_CONCLUSIONS
        settled = done and result != ""
    started = first_given(entry.get("startedAt"), entry.get("createdAt"))
    dated = isinstance(started, str) and RUN_STARTED.fullmatch(started) and not started.startswith("0001-")
    named = isinstance(name, str) and name != ""
    return {"check": (str(kind), str(workflow), str(first_given(name, "check"))),
            "apart": (site_of(first_given(entry.get("detailsUrl"), entry.get("targetUrl"))), None if named else position),
            "name": str(entry.get("name") or entry.get("context") or "unnamed"),
            "done": done, "settled": settled, "passed": passed,
            "skipped": kind != "StatusContext" and done and result == "SKIPPED",
            "started": started if dated else None}


def runs_that_count(runs):
    if len(runs) == 1:
        return runs
    unsettled = [r for r in runs if not r["settled"]]
    if unsettled:
        return unsettled[:1]
    if any(r["started"] is None for r in runs):
        return runs
    counted = []
    for apart in dict.fromkeys(r["apart"] for r in runs):
        part = [r for r in runs if r["apart"] == apart]
        ran = [r for r in part if not r["skipped"]] or part
        newest = max(r["started"] for r in ran)
        counted += [r for r in ran if r["started"] == newest]
    return counted


def checks(pr):
    failed, pending, green = [], [], 0
    rollup = pr.get("statusCheckRollup")
    by_check = {}
    for position, entry in enumerate(rollup if isinstance(rollup, list) else []):
        run = run_of(entry, position)
        by_check.setdefault(run["check"], []).append(run)
    for runs in by_check.values():
        counted = runs_that_count(runs)
        for apart in dict.fromkeys(r["apart"] for r in counted):
            part = [r for r in counted if r["apart"] == apart]
            if not all(r["done"] for r in part):
                pending.append(next(r["name"] for r in part if not r["done"]))
            elif not all(r["passed"] for r in part):
                failed.append(next(r["name"] for r in part if not r["passed"]))
            else:
                green += 1
    return failed, pending, green


def state_words(pr):
    says = []
    if pr.get("isDraft"):
        says.append("draft")
    if pr.get("conflict") == "conflicts":
        says.append("conflicting")
    elif pr.get("conflict") == "unsaid":
        says.append("not yet checked for conflicts")
    failed, pending, _ = checks(pr)
    if failed:
        says.append("checks red")
    elif pending:
        says.append("checks running")
    if pr.get("reviewDecision") == "CHANGES_REQUESTED":
        says.append("changes requested")
    if pr.get("reviewDecision") == "APPROVED":
        says.append("approved")
    return ", ".join(says) or "waiting"


# ---------- whether it conflicts: settle(), the one reader of mergeable ----------

# GitHub works out whether a pull request conflicts with its base only after it is asked, and
# answers UNKNOWN until then. check and offer ask again over a bounded wait before an unsaid answer
# makes a pull request a question for Dan (#5098): at most SETTLE_READS more reads inside
# SETTLE_SECONDS of waiting, each wait the shared polling policy's next one between SETTLE_BASE and
# SETTLE_CEILING. Settings, not measurements, sized to outlast GitHub's usual working out while
# keeping a merge's start inside half a minute.
SETTLE_READS = 4
SETTLE_SECONDS = 25
SETTLE_BASE, SETTLE_CEILING = 2, 8
# How hard settle() asks: NOW reads only what it was handed, ONCE reads an unsaid one once more at
# once (a listing, and the end of turn check, which waits for nothing), WAIT asks over the wait.
NOW, ONCE, WAIT = "now", "once", "wait"


class Unsettled(Exception):
    """A pull request reached the sorter without settle() having read whether it conflicts."""


class Unwaited(Exception):
    """A wait between reads could not be made, so GitHub is not asked again."""


class Clock:
    """The time settle() waits by and the sleep it waits through. OLD_PRS_SLEEP names a command run
    with the seconds in place of sleeping, and the clock then moves on by what it stood in for, so
    no test waits on a real clock."""

    def __init__(self):
        self.stand_in = os.environ.get("OLD_PRS_SLEEP") or None
        self.ahead = 0

    def now(self):
        return time.time() + self.ahead

    def sleep(self, seconds):
        if self.stand_in is None:
            time.sleep(seconds)
            return
        try:
            subprocess.run([self.stand_in, str(seconds)], stdin=subprocess.DEVNULL, check=True)
        except (OSError, subprocess.CalledProcessError) as e:
            raise Unwaited(f"the wait of {seconds} seconds could not be made ({e})")
        self.ahead += seconds


def view(n, where, name=None):
    """One pull request as gh answers it, with the fields sorted here and its state."""
    return gh_json(["pr", "view", str(n)] + where.args() + ["--json", VIEW_FIELDS],
                   f"pull request {name or '#' + str(n)}", where)


def settle(pr, where, patience):
    """pr with conflict set to none, conflicts or unsaid, and unsaid saying, when GitHub has not
    said, how hard it was asked. The only reader of mergeable here, so nothing reads UNKNOWN as an
    answer. A reading asked again that is no longer open is handed back as read, for the caller."""
    clock = Clock() if patience == WAIT else None
    lib = os.environ.get("OLD_PRS_POLL_LIB") or gh_poll.LIB
    asked, wait, slept, stop = 0, SETTLE_BASE, 0, None
    while True:
        pr["conflict"] = {"MERGEABLE": "none", "CONFLICTING": "conflicts"}.get(pr.get("mergeable"), "unsaid")
        pr["unsaid"] = NO_ANSWER if pr["conflict"] == "unsaid" else ""
        if pr["conflict"] != "unsaid" or pr.get("state", "OPEN") != "OPEN":
            return pr
        if stop or patience == NOW or (patience == ONCE and asked) or asked >= SETTLE_READS:
            break
        try:
            if patience == WAIT:
                if slept + wait > SETTLE_SECONDS:
                    break
                clock.sleep(wait)
                slept += wait
                told = gh_poll.take(clock.now(), lib=lib)
                while told is not None:
                    if slept + told.seconds > SETTLE_SECONDS:
                        why = told.said or ("the session's looks a minute are spent" if told.why == "cap"
                                            else "a rate limit pause")
                        stop = (f"the shared polling policy held the next look for {told.seconds} seconds ({why}), "
                                f"longer than the {SETTLE_SECONDS} seconds this waits")
                        break
                    clock.sleep(told.seconds)
                    slept += told.seconds
                    told = gh_poll.take(clock.now(), lib=lib)
                if stop:
                    break
            try:
                again = read_pr(view(pr["number"], where))
            except Unread as e:
                if patience == WAIT:
                    paused = gh_poll.failed(clock.now(), str(e), lib=lib)
                    stop = (f"GitHub's rate limit paused the session's looks for {paused.seconds} seconds ({paused.said})"
                            if paused else f"reading it again failed ({e})")
                break
            asked += 1
            pr = again
            if patience == WAIT:
                gh_poll.answered(lib=lib)
                wait = gh_poll.next_wait(wait, False, SETTLE_BASE, SETTLE_CEILING, lib=lib)
        except gh_poll.PollError as e:
            stop = f"the shared polling policy could not be read ({e}), so it was not asked again"
        except Unwaited as e:
            stop = f"{e}, so it was not asked again"
    if patience == WAIT:
        tried = f"though it was asked again {'once' if asked == 1 else f'{asked} times'} over {slept} seconds"
        if asked and stop:
            pr["unsaid"] = f"{NO_ANSWER}, {tried}, and then {stop}"
        elif asked or stop:
            pr["unsaid"] = f"{NO_ANSWER}, {tried if asked else 'and ' + stop}"
    return pr


# ---------- buckets ----------

HEADS = {}


def head_issues(names):
    """Reads the issues each of these branch names names, for those not read yet, in one run of
    the shared reader. Raises Unread when it cannot run: a branch is never read as naming none."""
    new = sorted({n for n in names if n and "\n" not in n and n not in HEADS})
    if not new:
        return
    timeout = 30.0
    if DEADLINE is not None:
        timeout = min(timeout, DEADLINE - time.monotonic())
        if timeout <= 0:
            raise Unread(f"the {ALLOWED:g} seconds allowed for this reading ran out before its branch was read")
    try:
        p = subprocess.run([os.environ.get("OLD_PRS_NODE") or "node", "--experimental-strip-types", "--no-warnings",
                            HEAD_READER], input="\n".join(new) + "\n", capture_output=True, text=True,
                           timeout=timeout, errors="replace")
    except (OSError, subprocess.TimeoutExpired) as e:
        raise Unread(f"the reader of a branch's issues could not run ({e})")
    if p.returncode != 0:
        said = p.stderr.strip().splitlines()
        raise Unread(f"the reader of a branch's issues exited {p.returncode}: {said[-1] if said else 'it printed nothing'}")
    try:
        read = json.loads(p.stdout)
    except ValueError:
        read = None
    if not isinstance(read, dict) or not all(isinstance(read.get(n), list) for n in new):
        raise Unread("the reader of a branch's issues did not answer for every branch")
    for n in new:
        HEADS[n] = [i for i in read[n] if isinstance(i, int)]


def head_of(pr):
    return str(pr.get("headRefName") or "").strip()


def closing_numbers(pr):
    """The numbers the pull request says it closes: never one it only mentions, or its title's."""
    nums = [ref["number"] for ref in pr.get("closingIssuesReferences") or []
            if isinstance(ref, dict) and isinstance(ref.get("number"), int)]
    nums += [int(m.group(1)) for m in CLOSING_IN_BODY.finditer(pr.get("body") or "")]
    head_issues([head_of(pr)])
    nums += HEADS.get(head_of(pr), [])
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
    try:
        numbers = closing_numbers(pr)
    except Unread as e:
        return None, f"which issues its branch names could not be read ({e})"
    for n in numbers:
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


# ---------- stacked on another pull request's branch (#5106), and held by its description (#5207) ----------

# The open pull requests here by their branch, as (repository, branch), and the repositories whose
# whole open listing filled it, so a branch missing from one is known to have no open pull request.
OPEN_HEADS = {}
LISTED = set()


def know_open(rows, where):
    """Takes a repository's whole open listing as the answer to which pull request each branch is.
    A fork's branch is left out: its name can be the base branch's (a fork's main) by chance."""
    LISTED.add(where.repo)
    for r in rows:
        if not r.get("isCrossRepository"):
            OPEN_HEADS.setdefault((where.repo, head_of(r)), []).append(r)


DEFAULTS = {}


def default_branch(where):
    """The repository's default branch, as GitHub names it, read once a run: a reading that failed
    is kept as its Unread, so every row after it says the same without asking GitHub again."""
    if where.repo not in DEFAULTS:
        try:
            got = gh_json(["repo", "view"] + ([where.repo] if where.repo else []) + ["--json", "defaultBranchRef"],
                          "which branch is this repository's default", where)
            ref = got.get("defaultBranchRef") if isinstance(got, dict) else None
            name = str(ref.get("name") or "").strip() if isinstance(ref, dict) else ""
            DEFAULTS[where.repo] = name or Unread("GitHub did not name this repository's default branch")
        except Unread as e:
            DEFAULTS[where.repo] = e
    if isinstance(DEFAULTS[where.repo], Unread):
        raise DEFAULTS[where.repo]
    return DEFAULTS[where.repo]


def stacked_on(pr, where):
    """(None, None) when pr is based on the default branch, (the open pull request whose branch it is
    based on, None), or (None, (its base branch, the default branch)) when no open pull request has
    that branch: merge-when-ready.sh waits only on a base that is not the default branch, and stops
    on one nothing open merges. Raises Unread when any of it could not be read: never guessed."""
    base = pr.get("baseRefName")
    if not isinstance(base, str) or not base.strip():
        raise Unread("GitHub did not name its base branch")
    base = base.strip()
    default = default_branch(where)
    if base == default:
        return None, None
    key = (where.repo, base)
    if key not in OPEN_HEADS and where.repo not in LISTED:
        got = gh_json(["pr", "list"] + where.args() + ["--head", base, "--state", "open", "--limit", "20",
                                                       "--json", LIST_FIELDS],
                      f"the open pull requests whose branch is {base}", where)
        if not isinstance(got, list):
            raise Unread(f"gh's answer for the open pull requests whose branch is {base} is not a list")
        OPEN_HEADS[key] = [read_pr(r) for r in got if isinstance(r, dict) and not r.get("isCrossRepository")
                           and str(r.get("headRefName") or "").strip() == base]
    found = sorted((r for r in OPEN_HEADS.get(key, []) if r["number"] != pr.get("number")), key=lambda r: r["number"])
    return (found[0], None) if found else (None, (base, default))


def pr_named(pr):
    # By number with no hash: a picker naming a second pull request must name the one to close in
    # its close answer, and a bare #N is read as maybe a pull request (scope modes' closedecision.ts).
    return f'pull request {pr["number"]}, "{str(pr.get("title") or "").strip()}"'


# A heading of a description that says why the pull request is held: matched from the heading's
# start, so "What stays held" (a guard's behavior) is no held section.
HELD_TOPIC = re.compile(r"(?:held|on hold)\b|why (?:this|it) is (?:held|(?:still )?a draft)|"
                        r"(?:what to know )?before (?:merging|this merges|it merges)|do not merge|"
                        r"not (?:yet )?ready to merge|draft until", re.I)
HELD_CHARS = 200


def heading_text(line):
    s = line.strip()
    m = re.fullmatch(r"#{1,6}\s+(.*?)[\s#]*", s)
    if m:
        return m.group(1)
    m = re.fullmatch(r"(\*\*|__)(.+?)\1:?", s)
    return m.group(2) if m else None


def held_sentence(body):
    """The first sentence of the description's held section, as written, wrapped lines joined and
    cut to HELD_CHARS; empty when it has none, or nothing under its heading."""
    lines = str(body or "").splitlines()
    for i, line in enumerate(lines):
        topic = heading_text(line)
        if topic is None or not HELD_TOPIC.match(topic.strip()):
            continue
        words = []
        for nxt in lines[i + 1:]:
            if heading_text(nxt) is not None:
                break
            item = re.match(r"^\s*(?:>\s*)*(?:[-*+]|\d+[.)])\s+(?:\[[ xX]\]\s+)?", nxt)
            text = (nxt[item.end():] if item else re.sub(r"^\s*(?:>\s*)*", "", nxt)).strip()
            if not text:
                if words:
                    break
                continue
            if item and words and not re.search(r"[.!?:]$", words[-1]):
                # A list item is a sentence of its own, so the one before it ends there.
                words[-1] += "."
            words.append(text)
        para = " ".join(" ".join(words).split())
        if not para:
            return ""
        m = re.match(r"(.+?[.!?])(?=\s|$)", para)
        sentence = m.group(1) if m else para
        if len(sentence) > HELD_CHARS:
            sentence = sentence[:HELD_CHARS].rsplit(" ", 1)[0].rstrip(" ,;:") + "..."
        return sentence
    return ""


def stack_why(pr, base, lone_why, base_unread, where, own, under, patience):
    """(ask, why, sure) when what pr is stacked on keeps it from merging, else None."""
    if base_unread:
        return ASK, base_unread, False
    if lone_why:
        return ASK, lone_why, True
    if base is None:
        return None
    if base["number"] in under or base["number"] == pr.get("number"):
        return ASK, f"its stack of pull requests comes back round to {pr_named(base)}", True
    if base.get("login") != pr.get("login"):
        # Nothing here merges another account's pull request, so the watcher would wait on it for
        # hours (Dan, 2026-12-15).
        return (ASK, f"it is stacked on {pr_named(base)}, which {base.get('login') or 'an account GitHub did not name'} "
                     f"opened, not {pr.get('login') or 'the account that opened this one'}, so it merges only when they merge it", True)
    if base.get("conflict") != "none":
        base = settle(base, where, patience)
    if base.get("state", "OPEN") != "OPEN":
        return ASK, f"it is stacked on {pr_named(base)}, which is now {str(base.get('state')).lower()}", False
    below, why, sure = bucket(base, where, own, under + (pr.get("number"),), patience)
    if below == MERGE:
        return None
    # The base's why speaks of it as "this pull request", which here is the one above it.
    why = why.replace("this pull request", f"pull request {base['number']}")
    return ASK, f"it is stacked on {pr_named(base)}, which is not ready to merge: {why}", sure


def named(names, verb_one, verb_many):
    return f"{plural(len(names), 'check')} {verb_one if len(names) == 1 else verb_many} ({', '.join(names[:5])})"


# Whether each repository's drafts wait for their merge turn (#5018, phase 3), read once a run.
DRAFTS = {}

# The words that hold a draft where being a draft holds nothing (#5018, phase 3): each a name and the
# pattern for it, read in the title and the description. "held" and "hold" count only said of the
# pull request, never bare: bare, they are in 57 of the last 100 merged descriptions here, about
# locks, clocks and rules, which would make every draft a question.
HOLD_WORDS = (
    ("do not merge", r"\bdo not merge\b"),
    ("don't merge", r"\bdon[\u2019']?t merge\b"),
    ("not ready to merge", r"\bnot (?:yet )?ready to merge\b"),
    ("draft until", r"\bdraft until\b"),
    ("work in progress", r"\bwork in progress\b"),
    ("WIP", r"(?-i:\bWIP\b)"),
    ("on hold", r"(?-i:\b[Oo]n hold\b)"),
    ("held", r"\b(?:this|the) (?:pull request|PR|draft|change|branch|merge) (?:is|stays) held\b|"
             r"\bheld (?:as a draft|for (?:Dan|review|(?:a |his )?sign[ -]?off))\b|\bheld back from merging\b"),
    ("hold", r"\bhold (?:this|it) (?:as a draft|back|until|for)\b|\bhold off (?:on )?merging\b"),
)
HOLD_PATTERNS = tuple((name, re.compile(p, re.I)) for name, p in HOLD_WORDS)


def draft_held_by(pr):
    """(where, word) for the first hold word in the pull request's title, then its description, or
    a heading of its description that says it is held (HELD_TOPIC); None when nothing holds it."""
    for place, text in (("title", pr.get("title")), ("description", pr.get("body"))):
        text = str(text or "")
        for name, pattern in HOLD_PATTERNS:
            if pattern.search(text):
                return place, name
    for line in str(pr.get("body") or "").splitlines():
        topic = heading_text(line)
        if topic is not None and HELD_TOPIC.match(topic.strip()):
            return "description", "held"
    return None


def draft_turn(where):
    """For a draft: (the words a merge bucket adds, why it is asked about, sure as bucket() means
    it). Where the repository's switch is on (hooks/lib/drafts_until_turn.py, the reading the merge
    helper and the opening step share), the merge helper marks the draft ready at its turn, so being
    a draft holds nothing and the first is set; anywhere else it is a question, and so is a switch
    that says neither on nor off, or could not be read, which a later reading may answer."""
    key = where.repo or ""
    if key not in DRAFTS:
        try:
            verdict, why = drafts_until_turn.judge(0, gh(drafts_until_turn.api_args(where.repo or "{owner}/{repo}"), where))
        except Unread as e:
            verdict, why = drafts_until_turn.judge(1, str(e))
            why = str(e) if verdict == "unread" else why
        DRAFTS[key] = (verdict, why)
    verdict, why = DRAFTS[key]
    if verdict == "on":
        return "; it is a draft, which the merge helper marks ready at its turn, starting the run that tests it", "", True
    if verdict == "broken":
        return "", f"it is a draft, and this repository's drafts switch ({drafts_until_turn.SWITCH}) says neither on nor off: {why}", True
    if verdict == "unread":
        return "", f"it is a draft, and whether this repository's drafts wait for their merge turn could not be read ({why})", False
    return "", "it is a draft", True


def bucket(pr, where=HERE, own=False, under=(), patience=NOW):
    """(bucket, why, sure) for one pull request of Dan's, which settle() has read. What it changes
    is not read. sure is False when it is put to Dan only for something a later reading may answer
    differently. own is for the session that opened it, whose watcher waits for what has not
    finished. One based on another open pull request's branch merges only when that one would,
    judged by these same rules, and only when the same account opened it; under holds the pull
    requests stacked above it, and patience is how hard a base GitHub has not said conflicts or not
    is asked again, as settle() takes it. Sets pr["stack"], the sentence saying what it is stacked
    on for the question, empty when it is not stacked or when the why already says so, and pr["on"],
    the number of the open pull request it is stacked on, None when there is none or it is unread."""
    conflict = pr.get("conflict")
    if conflict not in ("none", "conflicts", "unsaid"):
        raise Unsettled(f"pull request #{pr.get('number')} reached the sorter before settle() read whether it conflicts")
    base, lone, base_unread = None, None, None
    try:
        base, lone = stacked_on(pr, where)
    except Unread as e:
        base_unread = f"whether it is stacked on another pull request could not be read ({e})"
    lone_why = (f"it is based on the branch {lone[0]}, not on {lone[1]}, and no open pull request merges that branch"
                if lone else "")
    pr["stack"] = (f"{base_unread[0].upper()}{base_unread[1:]}." if base_unread else
                   f"It is stacked on {pr_named(base)}, which has to merge first." if base else
                   f"{lone_why[0].upper()}{lone_why[1:]}." if lone else "")
    pr["on"] = base["number"] if base else None
    closed, unread = closed_issues(pr, where)
    if closed:
        return CLOSING, closed, True
    turn, held = "", None
    if pr.get("isDraft"):
        turn, why, sure = draft_turn(where)
        if not turn:
            return ASK, why, sure
        held = draft_held_by(pr)
    if unread:
        return ASK, unread, False
    if waits_on_sign_off(pr.get("body") or ""):
        return ASK, "its description mentions Dan's sign off and has no line recording it as given", True
    if held:
        return ASK, f'it is a draft whose {held[0]} holds it ("{held[1]}")', True
    if pr.get("reviewDecision") == "CHANGES_REQUESTED":
        return ASK, "a reviewer asked for changes", True
    if pr.get("reviewDecision") == "REVIEW_REQUIRED":
        return ASK, "it waits on a required review", True
    if conflict == "conflicts":
        return ASK, "it conflicts with its base", True
    failed, pending, green = checks(pr)
    if failed:
        return ASK, named(failed, "did not pass", "did not pass"), True
    stacked = stack_why(pr, base, lone_why, base_unread, where, own, under, patience)
    if stacked:
        pr["stack"] = ""
        return stacked
    ready = conflict == "none" and green and not pending
    if own and not ready:
        # The watcher waits on what has not finished, but the words claim nothing GitHub has not said.
        if conflict == "unsaid":
            return MERGE, f"{pr['unsaid']}, and none of its checks has failed{turn}", True
        return MERGE, f"it has no conflict and none of its checks has failed{turn}", True
    if conflict != "none":
        return ASK, pr["unsaid"], False
    if pending:
        return ASK, named(pending, "has not finished", "have not finished"), True
    if not green:
        # Nothing to judge is not a pass: a repository whose checks stopped reads the same.
        return ASK, "no check has reported on it, so none is known to be green", True
    return MERGE, f"it has no conflict and every check on it is green{turn}", True


# ---------- the kept list ----------

def lists_dir():
    home = os.environ.get("CLAUDE_HOME") or os.path.expanduser("~/.claude")
    return os.environ.get("OLD_PRS_LISTS") or os.path.join(home, "state", "old-prs", "lists")


def list_path(repo, folder=None):
    return os.path.join(folder or lists_dir(), repo.lower().replace("/", "__") + ".json")


def stamp(when):
    return when.astimezone(timezone.utc).isoformat()


def row_of(pr, b, why):
    """A row of the list, from a pull request bucket() has sorted, which set its stack."""
    return {"number": pr["number"], "created": stamp(pr["created"]), "state": state_words(pr), "bucket": b,
            "why": why, "title": str(pr.get("title") or ""), "stack": str(pr.get("stack") or ""),
            "held": held_sentence(pr.get("body")), "on": pr.get("on")}


def sound_row(r):
    # stack and held are absent from a list kept before they were (#5106, #5207), and on from one
    # kept before it was (#5256): such a row is asked about as itself.
    return (isinstance(r, dict) and isinstance(r.get("number"), int) and parse_time(r.get("created")) is not None
            and r.get("bucket") in (MERGE, ASK, CLOSING)
            and all(isinstance(r.get(k), str) for k in ("state", "why", "title"))
            and all(isinstance(r.get(k, ""), str) for k in ("stack", "held"))
            and (r.get("on") is None or (isinstance(r.get("on"), int) and not isinstance(r.get("on"), bool))))


def kept(repo, folder=None):
    """The list kept for a repository, or None when there is none that can be read whole."""
    try:
        with open(list_path(repo, folder), encoding="utf-8", errors="replace") as f:
            d = json.load(f)
    except (OSError, ValueError):
        return None
    if not isinstance(d, dict) or d.get("repo") != repo.lower() or parse_time(d.get("read")) is None:
        return None
    if not isinstance(d.get("rows"), list) or not all(sound_row(r) for r in d["rows"]):
        return None
    if not isinstance(d.get("days"), int) or not isinstance(d.get("open"), int):
        return None
    left = d.get("left_out")
    if left is not None and not (isinstance(left, dict) and all(
            isinstance(n, int) and not isinstance(n, bool) and n > 0 for n in left.values())):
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
        with open(tmp, "w", encoding="utf-8", errors="replace") as f:
            json.dump(data, f)
        os.replace(tmp, path)
    except OSError as e:
        print(f"old-pull-requests.py: the list for {data['repo']} could not be kept at {path} ({e}), "
              "so the next run reads GitHub for it again", file=sys.stderr)


def left_out(rows, mine, cutoff):
    by_account = {}
    for r in rows:
        if r["login"] not in mine and r["created"] < cutoff:
            by_account[r["login"]] = by_account.get(r["login"], 0) + 1
    return by_account


def keep(repo, old, left, total, o, where, folder=None):
    """Sorts a repository's old pull requests and keeps the list, with when each row still on it
    was last offered to Dan."""
    try:
        # One run of the reader for every branch here; one it could not read is said row by row.
        head_issues([head_of(r) for r in old])
    except Unread:
        pass
    sorted_ = [(r,) + bucket(settle(r, where, NOW), where)[:2]
               for r in sorted(old, key=lambda r: (r["created"], r["number"]))]
    rows = []
    for r, b, why in sorted_:
        if NO_ANSWER in why:
            # The listing has just asked GitHub, so one only GitHub's answer holds back, about it or
            # the pull request it is stacked on, is read once more now that the others have been
            # sorted, with no wait: nothing merges from a row.
            if r["conflict"] == "unsaid":
                r = settle(r, where, ONCE)
                if r.get("state", "OPEN") != "OPEN":
                    continue
            b, why = bucket(r, where, patience=ONCE)[:2]
        rows.append(row_of(r, b, why))
    before = kept(repo, folder) or {}
    still = {str(r["number"]) for r in rows}
    data = {"repo": repo.lower(), "read": stamp(o["now"]), "days": o["days"], "open": total, "rows": rows,
            "left_out": left,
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

def read_as(repo, mine, read):
    """(what read(where) returned, where, None), read as the active account and then with each of
    Dan's other accounts' tokens, the active account never switched; (None, None, why) when none
    of them could."""
    why = None
    for token in [None] + list(mine):
        try:
            where = Where(repo, None if token is None else gh(["auth", "token", "-u", token]).strip())
            return read(where), where, None
        except Unread as e:
            why = why or str(e)
    return None, None, why or "it could not be read"


def parse(argv, takes_number=False, repos=0):
    """repos is how many --repo the command takes, None for any: one it would not read is refused, since a
    command that ignored one would answer for the folder's repository under the other's name."""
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
    if repos is not None and len(opts["repos"]) > repos:
        say(2, "--repo is not taken here: this reads the repository of the folder it runs in" if repos == 0
            else f"one --repo at most, got {len(opts['repos'])}")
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


def the_list(o, fresh, says_left_out):
    """(the list of this repository's old pull requests, whether it is the kept one). The kept one
    is said while it is younger than KEEP_HOURS; otherwise GitHub is read and the list kept. A
    kept one with no count of the pull requests left out serves only a caller that says none."""
    try:
        got = gh_json(["repo", "view", "--json", "nameWithOwner"], "which repository this is")
    except Unread as e:
        raise Unread(f"could not tell which repository this is: {e}")
    repo = got.get("nameWithOwner") if isinstance(got, dict) else None
    if not isinstance(repo, str) or not REPO.fullmatch(repo):
        raise Unread("could not tell which repository this is: gh named none")
    data = None if fresh else kept(repo)
    if data and data["days"] == o["days"] and not (says_left_out and data.get("left_out") is None):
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
    know_open(rows, HERE)
    return keep(repo, old, left_out(rows, mine, cutoff), len(rows), o, HERE), False


def read_list(o, fresh=False, says_left_out=False):
    try:
        return the_list(o, fresh, says_left_out)
    except Unread as e:
        say(2, f"UNLISTED {e}. Say so; this is not the same as having none.")
    except OverflowError as e:
        say(3, f"TRUNCATED {e}")


def row_words(r, now):
    days = (now - parse_time(r["created"])).days
    return f"#{r['number']} [{plural(days, 'day')}, {r['state']}] {r['bucket']}: {r['why']} | {r['title']}"


LEFT_OUT_NAMED = 5


def left_out_words(left, total, days, age):
    n = sum(left.values())
    most_first = sorted(left.items(), key=lambda account: (-account[1], account[0]))
    names = [f"{login or 'an account GitHub does not name'} ({k})" for login, k in most_first[:LEFT_OUT_NAMED]]
    rest = most_first[LEFT_OUT_NAMED:]
    if rest:
        names.append(f"and {plural(len(rest), 'more account')} ({sum(k for _, k in rest)})")
    return (f"LEFT OUT {n} of {total} open pull requests here {'is' if n == 1 else 'are'} older than {days} days and "
            "opened by an account not signed in to gh on this Mac, so not counted as Dan's and not listed, merged or "
            f"offered: {', '.join(names)}. An account not signed in here can be Dan's on another Mac or somebody "
            f"else's; {age}")


def cmd_list(argv):
    o = parse(argv)
    data, from_kept = read_list(o, o["fresh"], says_left_out=True)
    rows, left = data["rows"], data["left_out"]
    if not rows and not left:
        return 0
    tally = {b: sum(1 for r in rows if r["bucket"] == b) for b in (MERGE, ASK, CLOSING)}
    if from_kept:
        hours = int((o["now"] - parse_time(data["read"])).total_seconds() // 3600)
        age = (f"as read {plural(hours, 'hour') if hours else 'less than an hour'} ago "
               "(old-pull-requests.py list --fresh reads GitHub now)")
    else:
        age = "read from GitHub just now"
    sys.stdout.reconfigure(errors="replace")
    if rows:
        print("\n".join("OLD PR " + row_words(r, o["now"]) for r in rows))
        print(f"OLD PRS {len(rows)} of {data['open']} open pull requests here are Dan's and older than {o['days']} days: "
              f"{tally[MERGE]} to merge, {tally[ASK]} to ask Dan about, {tally[CLOSING]} to ask him about closing, {age}")
    if left:
        print(left_out_words(left, data["open"], o["days"], age))
    return 0


def one(n, o, own=False, repo=None):
    """The named pull request, read from GitHub now, and why it is refused when it is not open,
    Dan's and old: (pr, refusal, where it was read). Age is not asked of a pull request the asking
    session opened. With repo it is that repository's, never the folder's. One that is not refused
    is settled first, so a merge or a question for Dan never rests on GitHub not having said."""
    mine = accounts()
    name = f"{repo or ''}#{n}"
    if repo:
        got, where, why = read_as(repo, mine, lambda w: view(n, w, name))
        if where is None:
            raise Unread(why)
    else:
        got, where = view(n, HERE, name), HERE
    pr = read_pr(got)
    old = pr["created"] < o["now"] - timedelta(days=o["days"])
    if pr.get("state") == "OPEN" and pr["login"] in mine and (own or old):
        pr = settle(pr, where, WAIT)
    if pr.get("state") != "OPEN":
        return pr, f"{name} is {str(pr.get('state') or 'not open').lower()}, not open", where
    if pr["login"] not in mine:
        return pr, f"{name} was opened by {pr['login'] or 'nobody this Mac knows'}, not by one of Dan's accounts", where
    if not own and not old:
        return pr, (f"{name} is not older than {o['days']} days, so the session that opened it may still be "
                    "working on it"), where
    return pr, None, where


STACK_DEPTH = 50
WAITING_NAMED = 5


def bottom_of(row, waiting):
    """The row at the bottom of row's stack, among waiting (the rows that wait on Dan, by number):
    followed down through the row each is stacked on while that one waits too, at most STACK_DEPTH
    steps. When row is in a stack that comes back round, or is more than STACK_DEPTH steps above
    the bottom, no bottom is found here, so row is its own and is asked about as itself: no row is
    passed over for one never asked about. Rows within reach of the bottom still find it."""
    at, seen = row, {row["number"]}
    for _ in range(STACK_DEPTH):
        below = waiting.get(at.get("on"))
        if below is None:
            return at
        if below["number"] in seen:
            return row
        seen.add(below["number"])
        at = below
    # The last step can land on the bottom itself.
    return at if waiting.get(at.get("on")) is None else row


def cmd_offer(argv):
    o = parse(argv)
    data, from_kept = read_list(o)
    reads, read_now = 0, set()
    while True:
        waiting = {r["number"]: r for r in data["rows"] if r["bucket"] != MERGE}
        if not waiting:
            return 0
        # One question a stack (#5256): a pull request stacked on one that waits on Dan cannot merge
        # before it, so a row whose bottom the walk finds waits under that bottom's question, which
        # says what waits on its answer; a row in a loop or past the bound is offered as itself.
        bottoms = {n: bottom_of(r, waiting)["number"] for n, r in waiting.items()}
        asked = [r for n, r in waiting.items() if bottoms[n] == n]
        # Never offered sorts first, then the one offered longest ago, so no answer holds the slot.
        asked.sort(key=lambda r: (data["offered"].get(str(r["number"]), ""), r["created"], r["number"]))
        pick = asked[0]
        if pick["number"] not in read_now:
            if from_kept and reads == OFFER_READS:
                # That many rows in a row no longer held, so the kept list is not worth reading on.
                data, from_kept = read_list(o, True)
                continue
            # A kept row can be out of date, and one GitHub had not said of is asked again over the
            # wait before Dan is asked about it, however fresh. The row read now can be stacked on
            # another that waits, so the stacks are worked out again before anything is offered.
            if from_kept or (reads < OFFER_READS and NO_ANSWER in pick["why"]):
                reads += 1
                read_now.add(pick["number"])
                try:
                    pr, refusal, _ = one(pick["number"], o)
                    now_row = None if refusal else row_of(pr, *bucket(pr, patience=WAIT)[:2])
                except Unread as e:
                    say(2, f"UNREAD pull request #{pick['number']} could not be read again before Dan is asked about it: {e}")
                data["rows"] = [now_row if r is pick else r for r in data["rows"] if now_row or r is not pick]
                if now_row is None or now_row["bucket"] == MERGE:
                    write_kept(data)
                continue
        above = sorted((r for n, r in waiting.items() if n != pick["number"] and bottoms[n] == pick["number"]),
                       key=lambda r: r["number"])
        data["offered"][str(pick["number"])] = stamp(o["now"])
        write_kept(data)
        more = len(waiting) - 1 - len(above)
        sys.stdout.reconfigure(errors="replace")
        print("ASK PR " + row_words(pick, o["now"]))
        if pick.get("stack"):
            print("ASK STACKED " + pick["stack"])
        if pick.get("held"):
            print(f'ASK HELD Its description says why it is held: "{pick["held"]}"')
        if above:
            names = "; ".join(pr_named(r) for r in above[:WAITING_NAMED])
            if len(above) > WAITING_NAMED:
                names += f"; and {len(above) - WAITING_NAMED} more"
            one_ = len(above) == 1
            print(f"ASK WAITING {len(above)} of Dan's old pull requests here {'is' if one_ else 'are'} stacked on "
                  f"this one and {'waits' if one_ else 'wait'} on this answer: {names}.")
        # The close answer names the one asked about, so the scope modes mod records it as Dan's
        # whatever other pull request the question names (closedecision.ts reads the answer first).
        print(f"ASK CLOSE Close pull request {pick['number']} unmerged")
        if more:
            print(f"ASK MORE {more} more of Dan's old pull requests here {'waits' if more == 1 else 'wait'} on his answer")
        return 0


def cmd_check(argv):
    o = parse(argv, takes_number=True, repos=1)
    n, repo = o["number"], (o["repos"] or [None])[0]
    name = f"{repo or ''}#{n}"
    try:
        pr, refusal, where = one(n, o, o["own"], repo)
    except Unread as e:
        say(2, f"UNREAD pull request {name} could not be read: {e}")
    if refusal:
        if pr.get("state") != "OPEN":
            forget(pr)
        print(f"NOT MERGED {refusal}")
        return 4
    b, why, _ = bucket(pr, where, o["own"], patience=WAIT)
    if b != MERGE:
        print(f"NOT MERGED {name} is in the {b} bucket: {why}")
        return 4
    print(f"MERGE {name} {why}")
    return 0


def cmd_close(argv):
    print("NOT CLOSED nothing here closes a pull request. One is closed only on Dan's own pick in a picker that "
          "names it, which /next-issue asks him (its SKILL.md, section 5).")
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
    o = parse(argv, repos=None)
    if not o["repos"]:
        say(2, "count needs at least one --repo; no repository named is never a count of none")
    cutoff = o["now"] - timedelta(days=o["days"])
    try:
        mine = accounts()
    except Unread as e:
        say(2, f"UNCOUNTED could not tell which accounts are Dan's: {e}")
    found, failed = [], []
    for repo in dict.fromkeys(o["repos"]):
        try:
            rows, where, why = read_as(repo, mine, lambda w: listed(w, LIST_FIELDS if o["lists"] else COUNT_FIELDS, o["limit"]))
        except OverflowError as e:
            rows, where, why = None, None, str(e)
        if rows is None:
            failed.append((repo, why))
            print(f"FAILED\t{repo}\t{why}")
            continue
        old = [r for r in rows if r["login"] in mine and r["created"] < cutoff]
        oldest = max(((o["now"] - r["created"]).days for r in old), default=None)
        found.append((repo, len(old), oldest))
        print(f"REPO\t{repo}\t{len(old)}\t{'-' if oldest is None else oldest}")
        if o["lists"]:
            know_open(rows, where)
            keep(repo, old, left_out(rows, mine, cutoff), len(rows), o, where, o["lists"])
    if o["alert"]:
        text = alert_text(found, failed, o["days"], cutoff)
        if text is None:
            try:
                os.remove(o["alert"])
            except FileNotFoundError:
                pass
        else:
            tmp = f"{o['alert']}.{os.getpid()}"
            with open(tmp, "w", encoding="utf-8", errors="replace") as f:
                f.write(text)
            os.replace(tmp, o["alert"])
    return 2 if failed else 0


def asks_for_runs(pr, repo, where):
    """Whether the pull request's base branch holds the verification-guides areas file, which is how a
    repository asks for a verification run before a merge: `runs`, `no-runs`, or `unread` when
    GitHub did not say, which is never read as none."""
    base = pr.get("baseRefName")
    if not isinstance(base, str) or not base.strip():
        return "unread"
    try:
        gh(["api", f"repos/{repo}/contents/{AREAS_FILE}?ref={urllib.parse.quote(base.strip(), safe='')}", "--jq", ".sha"], where)
    except Unread as e:
        return "no-runs" if "HTTP 404" in str(e) else "unread"
    return "runs"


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
        got, where, why = read_as(repo, mine, lambda w: view(n, w, key))
        line = None
        author = got.get("author") if isinstance(got, dict) and isinstance(got.get("author"), dict) else {}
        if isinstance(got, dict) and got.get("state") == "OPEN" and author.get("login") in mine:
            # Read once more at once when GitHub has not said whether it conflicts: the end of turn
            # check waits for nothing, and the watcher waits on the rest.
            try:
                got = settle(read_pr(got), where, ONCE)
            except Unread:
                pass
        if not isinstance(got, dict):
            why = why or "it could not be read"
        elif got.get("state") != "OPEN":
            line = f"SETTLED\t{key}\t{str(got.get('state') or 'unknown').lower()}"
        elif author.get("login") not in mine:
            line = f"FOREIGN\t{key}\t{author.get('login') or 'unknown'}"
        else:
            try:
                b, said, sure = bucket(read_pr(got), where, own=True, patience=ONCE)
            except Unread as e:
                b, said, sure = ASK, str(e), False
            if sure:
                title = str(got.get("title") or "").replace("\t", " ")
                line = f"OPEN\t{key}\t{b}\t{said.replace(chr(9), ' ')}\t{title}\t{asks_for_runs(got, repo, where)}"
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
    global MODE
    MODE = argv[0] if argv and argv[0] in cmds else "list"
    code = cmds[MODE](argv[1:]) if argv and argv[0] in cmds else cmd_list(argv)
    if HELD is not None:
        gh_allowance.stop_exit("old-pull-requests")
    return code


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
