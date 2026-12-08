#!/usr/bin/env python3
"""Pick up the open pull requests a session left behind (claude-config#4691, building on #3614).

A pull request is looked after while the session that opened it is alive. One of Dan's open more
than 2 days has outlived that session, and nothing else looks at it. This is the one reader of
such pull requests: /next-issue lists them ahead of the ranked issues and settles each, and the
scheduled count (claude-sync old-prs) counts them in every repository on the Mac's project list.

WHOSE. A pull request is Dan's when its author is one of the accounts `gh auth status` names on
this Mac. `--author @me` names only the active one, and his pull requests are opened under more
than one, so authors are filtered here.

AGE. From each pull request's own createdAt against --now (the clock by default), so no test
depends on the calendar day. Older than 2 days means more than exactly 2 days.

BUCKETS. Each old pull request is sorted into one of three, by the first rule that holds:
  close  an issue it names (a closing keyword, the number its branch starts with, or "(#n)" in its
         title) is closed. Its comment names what replaced it: the pull request that merged for the
         issue, or how the issue was closed.
  ask    Dan signs off before it merges: it is a draft, its description says it waits on his sign
         off, an issue it names could not be read, it changes more files than GitHub lists, a
         changed path is a safety control (code under a hooks folder, an allowlist, exemption,
         gate, guard, scanner, permission, secret, policy or rules file, settings, CI workflows,
         CLAUDE.md or AGENTS.md), it deletes a test, a changed line names a control word, a removed
         line records one of Dan's decisions, or its changes could not be read.
  merge  none of those: it changes no safety control's decision.
Every rule leans toward ask, because merging a control change unseen costs more than one more
question to Dan. A test file is read as a test whatever words it uses, and a project's notes
(README, DESIGN, docs/) as notes.

Usage:
  old-pull-requests.py list  [--now T] [--days 2] [--limit 200]
      In the repository it runs in, never another. One `OLD PR #<n> [<age>, <state>] <bucket>:
      <why> | <title>` row per old pull request, oldest first, then an `OLD PRS` line. Nothing
      when none is old.
  old-pull-requests.py check <n> [--now T] [--days 2]
      Exit 0, printing `MERGE #<n>`, only when <n> is open, Dan's, old and in the merge bucket.
  old-pull-requests.py close <n> [--now T] [--days 2]
      Closes <n> only when it is open, Dan's, old and in the close bucket, with a comment naming
      what replaced it, once: a comment of this kind already there is not posted again. Reads the
      pull request back and prints `CLOSED #<n>` once GitHub says it is closed.
  old-pull-requests.py count --repo <owner/name>... [--now T] [--days 2] [--limit 200] [--alert-out F]
      Per repository, `REPO<TAB><repo><TAB><old count><TAB><oldest age in days, or ->`, or
      `FAILED<TAB><repo><TAB><why>`. A repository the active account cannot read is read again
      with each of the Mac's other accounts' tokens, the active account never switched. With
      --alert-out, F is written with the alert (in the Slack alert standard) when any is old or
      any repository could not be read, and removed when there is nothing to look into.
  old-pull-requests.py mine --pr <owner/name>#<n>...
      For the end of turn check (hooks/lib/session-open-prs.py): `OPEN`, `SETTLED` (merged or
      closed), `FOREIGN` (not Dan's) or `FAILED`, a tab, the pull request, a tab, and its title,
      state, author or why.
  OLD_PRS_GH names the gh to run and OLD_PRS_GH_TIMEOUT its timeout in seconds, for tests.

Exit 0 done, 2 GitHub could not be read or the arguments are wrong (said on stderr, and for list
with nothing on stdout), 3 a listing reached its --limit, 4 check or close refused the pull request.
"""
import json
import os
import re
import signal
import subprocess
import sys
from datetime import datetime, timedelta, timezone

DAYS = 2
DEFAULT_LIMIT = 200
LIST_FIELDS = ("number,title,url,createdAt,isDraft,mergeable,reviewDecision,statusCheckRollup,author,"
               "headRefName,body,files,changedFiles,closingIssuesReferences")
VIEW_FIELDS = LIST_FIELDS + ",state,comments"
COUNT_FIELDS = "number,createdAt,author"
RED_CONCLUSIONS = {"FAILURE", "TIMED_OUT", "CANCELLED", "ACTION_REQUIRED", "STARTUP_FAILURE"}
RED_STATES = {"FAILURE", "ERROR"}
CLOSE_MARK = "Closing: issue #"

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
DECISION_LINE = re.compile(r"\(Dan,|his words|Dan decided|Dan's decision|Dan chose", re.I)
SIGN_OFF_BODY = re.compile(r"sign[ -]?off|signs off|revers(e|es|ed|ing|al)\b", re.I)
ISSUE_IN_BRANCH = re.compile(r"(?:^|/)(\d{2,})(?:-|$)")
ISSUE_IN_TITLE = re.compile(r"\(#(\d+)\)")
CLOSING_IN_BODY = re.compile(r"\b(?:close[sd]?|fix(?:e[sd])?|resolve[sd]?)\s+#(\d+)", re.I)
NO_SUCH_ISSUE = re.compile(r"Could not resolve to an issue|is a pull request|not found", re.I)


class Unread(Exception):
    """GitHub could not be read: the message says what and why."""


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


def gh(args, token=None):
    """Runs gh and returns its stdout, or raises Unread naming why."""
    exe = os.environ.get("OLD_PRS_GH") or "gh"
    try:
        timeout = float(os.environ.get("OLD_PRS_GH_TIMEOUT") or 60)
    except ValueError:
        timeout = 60.0
    env = dict(os.environ)
    if token:
        env["GH_TOKEN"] = token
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
        raise Unread(f"gh did not answer within {timeout:g} seconds")
    if proc.returncode != 0:
        said = err.decode("utf-8", errors="replace").strip().splitlines()
        raise Unread(f"gh exited {proc.returncode}: {said[0] if said else 'it printed nothing'}")
    return out.decode("utf-8", errors="replace")


def gh_json(args, what, token=None):
    text = gh(args, token)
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


def age_days(pr, now):
    return (now - pr["created"]).days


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

def issue_numbers(pr):
    nums = []
    for ref in pr.get("closingIssuesReferences") or []:
        if isinstance(ref, dict) and isinstance(ref.get("number"), int):
            nums.append(ref["number"])
    for rx, text in ((ISSUE_IN_BRANCH, pr.get("headRefName")), (ISSUE_IN_TITLE, pr.get("title")),
                     (CLOSING_IN_BODY, pr.get("body"))):
        for m in rx.finditer(text or ""):
            nums.append(int(m.group(1)))
    return [n for i, n in enumerate(nums) if n != pr["number"] and n not in nums[:i]]


def closing_sentence(pr):
    """Why the pull request is closed, when an issue it names is closed: (sentence, None), or
    (None, why it is put to Dan instead), or (None, None) when every issue it names is open."""
    for n in issue_numbers(pr):
        try:
            issue = gh_json(["issue", "view", str(n), "--json", "number,state,stateReason,closedByPullRequestsReferences"],
                            f"issue #{n}")
        except Unread as e:
            if NO_SUCH_ISSUE.search(str(e)):
                continue
            return None, f"issue #{n} could not be read ({e})"
        if not isinstance(issue, dict) or issue.get("state") != "CLOSED":
            continue
        if str(issue.get("stateReason") or "").upper() != "COMPLETED":
            how = str(issue.get("stateReason") or "closed").lower().replace("_", " ")
            return f"issue #{n} was closed as {how}", None
        for ref in issue.get("closedByPullRequestsReferences") or []:
            m = ref.get("number") if isinstance(ref, dict) else None
            if not isinstance(m, int) or m == pr["number"]:
                continue
            try:
                other = gh_json(["pr", "view", str(m), "--json", "number,state,mergedAt"], f"pull request #{m}")
            except Unread as e:
                return None, f"pull request #{m}, which names issue #{n}, could not be read ({e})"
            if isinstance(other, dict) and other.get("state") == "MERGED":
                return f"issue #{n} is closed and pull request #{m} merged for it", None
        return f"issue #{n} was closed as completed without this pull request", None
    return None, None


def path_reason(path):
    if TEST_PATH.search(path) or NOTES_PATH.search(path):
        return None
    for rx, what in CONTROL_PATHS:
        if rx.search(path):
            return f"it changes {path}, {what}"
    return None


def diff_reason(diff):
    """Why the diff is put to Dan, or None."""
    current = ""
    deleting = False
    for line in diff.splitlines():
        if line.startswith("diff --git "):
            current = line.split(" b/", 1)[-1]
            deleting = False
            continue
        if line.startswith("deleted file mode"):
            deleting = True
            if TEST_PATH.search(current):
                return f"it deletes the test {current}"
            continue
        if line.startswith(("+++", "---", "@@", "index ")):
            continue
        if not line.startswith(("+", "-")):
            continue
        body = line[1:]
        if line.startswith("-") and DECISION_LINE.search(body):
            return f"it removes a recorded decision from {current}"
        if TEST_PATH.search(current) or NOTES_PATH.search(current) or deleting and not body.strip():
            continue
        # isExempt and allow_list are read as the words they join.
        m = CONTROL_WORDS.search(re.sub(r"([a-z])([A-Z])", r"\1 \2", body).replace("_", " "))
        if m:
            return f"a changed line in {current} mentions {m.group(0).lower()}, so it may change what a control decides"
    return None


def bucket(pr):
    """(bucket, why) for one old pull request of Dan's."""
    sentence, unread = closing_sentence(pr)
    if sentence:
        return "close", sentence
    if pr.get("isDraft"):
        return "ask", "it is a draft"
    if unread:
        return "ask", unread
    if SIGN_OFF_BODY.search(pr.get("body") or ""):
        return "ask", "its description says it waits on Dan's sign off"
    files = [f.get("path") for f in pr.get("files") or [] if isinstance(f, dict) and isinstance(f.get("path"), str)]
    total = pr.get("changedFiles") if isinstance(pr.get("changedFiles"), int) else len(files)
    if total > len(files):
        return "ask", f"it changes {total} files and only {len(files)} could be read"
    for p in files:
        why = path_reason(p)
        if why:
            return "ask", why
    try:
        diff = gh(["pr", "diff", str(pr["number"])])
    except Unread as e:
        return "ask", f"its changes could not be read ({e})"
    why = diff_reason(diff)
    if why:
        return "ask", why
    return "merge", "it changes no safety control"


# ---------- the subcommands ----------

def parse(argv, takes_number=False):
    opts = {"now": None, "days": DAYS, "limit": DEFAULT_LIMIT, "repos": [], "alert": None, "number": None}
    i = 0
    while i < len(argv):
        a = argv[i]
        if a in ("--now", "--days", "--limit", "--repo", "--alert-out") and i + 1 < len(argv):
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
                if not re.fullmatch(r"[\w.-]+/[\w.-]+", v):
                    say(2, f"--repo takes owner/name, got {v!r}")
                opts["repos"].append(v)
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


def listed(args, fields, limit, token=None):
    rows = gh_json(["pr", "list"] + args + ["--state", "open", "--limit", str(limit), "--json", fields],
                   "the list of open pull requests", token)
    if not isinstance(rows, list):
        raise Unread("gh's answer is not a list of pull requests")
    if len(rows) >= limit:
        raise OverflowError(f"gh returned {len(rows)} open pull requests, its whole --limit, and it lists newest "
                            "first, so the oldest may be cut off; run again with a higher --limit")
    return [read_pr(r) for r in rows]


def cmd_list(argv):
    o = parse(argv)
    try:
        mine = set(accounts())
    except Unread as e:
        say(2, f"UNLISTED could not tell which accounts are Dan's, so whose pull requests are his is unknown: {e}. "
               "Say so; this is not the same as having none.")
    try:
        rows = listed([], LIST_FIELDS, o["limit"])
    except Unread as e:
        say(2, f"UNLISTED could not list this repository's open pull requests: {e}. Say so; this is not the same as having none.")
    except OverflowError as e:
        say(3, f"TRUNCATED {e}")
    cutoff = o["now"] - timedelta(days=o["days"])
    old = sorted((r for r in rows if r["login"] in mine and r["created"] < cutoff), key=lambda r: (r["created"], r["number"]))
    if not old:
        return 0
    lines, tally = [], {"merge": 0, "ask": 0, "close": 0}
    for r in old:
        b, why = bucket(r)
        tally[b] += 1
        lines.append(f"OLD PR #{r['number']} [{plural(age_days(r, o['now']), 'day')}, {state_words(r)}] {b}: {why} | {r.get('title') or ''}")
    sys.stdout.reconfigure(errors="replace")
    print("\n".join(lines))
    print(f"OLD PRS {len(old)} of {len(rows)} open pull requests here are Dan's and older than {o['days']} days: "
          f"{tally['merge']} to merge, {tally['ask']} to ask Dan about, {tally['close']} to close")
    return 0


def one(o):
    """The named pull request, read fresh, with whether it is open, Dan's and old: (pr, refusal)."""
    n = o["number"]
    try:
        mine = set(accounts())
        pr = read_pr(gh_json(["pr", "view", str(n), "--json", VIEW_FIELDS], f"pull request #{n}"))
    except Unread as e:
        say(2, f"UNREAD pull request #{n} could not be read: {e}")
    if pr.get("state") != "OPEN":
        return pr, f"#{n} is {str(pr.get('state') or 'not open').lower()}, not open"
    if pr["login"] not in mine:
        return pr, f"#{n} was opened by {pr['login'] or 'nobody this Mac knows'}, not by one of Dan's accounts"
    if pr["created"] >= o["now"] - timedelta(days=o["days"]):
        return pr, f"#{n} is not older than {o['days']} days, so the session that opened it may still be working on it"
    return pr, None


def cmd_check(argv):
    o = parse(argv, takes_number=True)
    pr, refusal = one(o)
    if refusal:
        print(f"NOT MERGED {refusal}")
        return 4
    b, why = bucket(pr)
    if b != "merge":
        print(f"NOT MERGED #{o['number']} is in the {b} bucket: {why}")
        return 4
    print(f"MERGE #{o['number']} {why}")
    return 0


def cmd_close(argv):
    o = parse(argv, takes_number=True)
    n = o["number"]
    pr, refusal = one(o)
    if refusal and pr.get("state") in ("CLOSED", "MERGED"):
        print(f"ALREADY #{n} is {pr['state'].lower()}; nothing to do")
        return 0
    if refusal:
        print(f"NOT CLOSED {refusal}")
        return 4
    b, why = bucket(pr)
    if b != "close":
        print(f"NOT CLOSED #{n} is in the {b} bucket: {why}")
        return 4
    text = (f"Closing: {why}. This pull request was left open after the session that opened it ended, "
            "and its work is no longer needed. Reopen it if it still is.")
    said = any(isinstance(c, dict) and str(c.get("body") or "").startswith(CLOSE_MARK) for c in pr.get("comments") or [])
    try:
        gh(["pr", "close", str(n)] + ([] if said else ["--comment", text]))
        after = gh_json(["pr", "view", str(n), "--json", "number,state"], f"pull request #{n}")
    except Unread as e:
        say(2, f"UNCLOSED #{n} could not be closed or read back: {e}")
    if not isinstance(after, dict) or after.get("state") != "CLOSED":
        say(2, f"UNCLOSED #{n} reads {after.get('state') if isinstance(after, dict) else 'nothing'} after the close, not CLOSED")
    print(f"CLOSED #{n}: {why}")
    return 0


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
        rows, why = None, None
        for token in [None] + mine:
            try:
                tok = None if token is None else gh(["auth", "token", "-u", token]).strip()
                rows = listed(["--repo", repo], COUNT_FIELDS, o["limit"], tok)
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
        oldest = max((age_days(r, o["now"]) for r in old), default=None)
        found.append((repo, len(old), oldest))
        print(f"REPO\t{repo}\t{len(old)}\t{'-' if oldest is None else oldest}")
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
    """For the end of turn check: which of the named pull requests are still open and Dan's."""
    prs, i = [], 0
    while i < len(argv):
        if argv[i] == "--pr" and i + 1 < len(argv) and re.fullmatch(r"[\w.-]+/[\w.-]+#\d+", argv[i + 1]):
            prs.append(argv[i + 1])
            i += 2
            continue
        say(2, f"mine takes --pr <owner/name>#<number>, got {argv[i]!r}")
    if not prs:
        say(2, "mine needs at least one --pr")
    try:
        mine = accounts()
    except Unread as e:
        say(2, f"UNREAD could not tell which accounts are Dan's: {e}")
    failed = False
    for key in dict.fromkeys(prs):
        repo, _, n = key.partition("#")
        got, why = None, None
        for token in [None] + mine:
            try:
                tok = None if token is None else gh(["auth", "token", "-u", token]).strip()
                got = gh_json(["pr", "view", n, "--repo", repo, "--json", "number,state,author,title"], f"pull request {key}", tok)
                break
            except Unread as e:
                why = why or str(e)
        if not isinstance(got, dict):
            failed = True
            print(f"FAILED\t{key}\t{why or 'it could not be read'}")
            continue
        login = got.get("author", {}).get("login") if isinstance(got.get("author"), dict) else None
        title = str(got.get("title") or "").replace("\t", " ")
        if got.get("state") != "OPEN":
            print(f"SETTLED\t{key}\t{str(got.get('state') or 'unknown').lower()}")
        elif login not in mine:
            print(f"FOREIGN\t{key}\t{login or 'unknown'}")
        else:
            print(f"OPEN\t{key}\t{title}")
    return 2 if failed else 0


def main(argv):
    cmds = {"list": cmd_list, "check": cmd_check, "close": cmd_close, "count": cmd_count, "mine": cmd_mine}
    if argv and argv[0] in cmds:
        return cmds[argv[0]](argv[1:])
    return cmd_list(argv)


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
