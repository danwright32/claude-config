#!/usr/bin/env python3
"""The checks behind test-design-score-gate.sh (claude-config#1364): the hook that refuses to close a
"Match the settled design" issue or its milestone below 100% on both halves, and `design_score.py
post`, which puts the score where that hook reads it. GitHub is a fake gh (fake_gh.py) on PATH, and
every score is a real one, made by design_score.py from a capture written here.
"""
import hashlib
import json
import os
import shutil
import subprocess
import sys
import tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
SCORE_DIR = os.path.dirname(HERE)
HOOKS = os.path.normpath(os.path.join(SCORE_DIR, "..", "..", "..", "hooks"))
GATE_SH = os.path.join(HOOKS, "design-score-gate.sh")
SCORE = os.path.join(SCORE_DIR, "design_score.py")
sys.dont_write_bytecode = True  # a module beside this one is carried by the sync: leave no cache (#2919)
sys.path.insert(0, SCORE_DIR)
import score_github as sg  # noqa: E402

passed = failed = 0


def check(name, ok, detail=""):
    global passed, failed
    if ok:
        passed += 1
    else:
        failed += 1
        print("FAIL: " + name)
        for line in str(detail).splitlines()[:30]:
            print("    " + line)


T = tempfile.mkdtemp(prefix="design-score-gate-test.")
BIN = os.path.join(T, "bin")
os.makedirs(BIN)
# Under GH_DEBUG=api it logs the allowance GHA_FAKE_ALLOWANCE names, as gh does, read by the
# allowance helper a reader that asks for the floor calls through (hooks/lib/gh-allowance.sh, #4841).
FAKE_LOG = os.path.normpath(os.path.join(SCORE_DIR, "..", "..", "..", "hooks", "gh-allowance-fixtures", "fake-log.sh"))
with open(os.path.join(BIN, "gh"), "w") as fh:
    fh.write("#!/bin/bash\n. '%s' && gha_fake_log\nexec python3 %s \"$@\"\n" % (FAKE_LOG, os.path.join(HERE, "fake_gh.py")))
os.chmod(os.path.join(BIN, "gh"), 0o755)
FAKE = os.path.join(T, "gh")
os.makedirs(FAKE)
ENV = dict(os.environ, PATH=BIN + os.pathsep + os.environ["PATH"], FAKE_GH=FAKE)
ENV.pop("GH_REPO", None)
ENV.pop("GH_TOKEN", None)
for name in ("GHA_RUN", "GHA_FAKE_ALLOWANCE", "GH_ALLOWANCE_FLOOR"):
    ENV.pop(name, None)
ENV["GH_ALLOWANCE_STATE_DIR"] = os.path.join(T, "allowance")
os.makedirs(ENV["GH_ALLOWANCE_STATE_DIR"])

REPO = "acme/widgets"
HEAD = "1" * 40
TREE = "a" * 40
DESIGN = "docs/design/capacity.html"

# --- one real score of a build that matches, from a capture written here ------------------------
sys.path.insert(0, HERE)
import score_fixture  # noqa: E402

work, design_html, MATCHED, proc, cap = score_fixture.make(T, commit=HEAD)
check("control: the fixture build scores as matched", proc.returncode == 0, proc.stdout + proc.stderr)
check("control: the score names the design by its path in the checkout", MATCHED.get("design") == DESIGN, MATCHED.get("design"))


def variant(**changes):
    s = json.loads(json.dumps(MATCHED))
    for k, v in changes.items():
        s[k] = v
    return s


NOT_MATCHED = variant(verdict="not-matched")
NOT_MATCHED["pictures"]["frames"][0]["matched"] -= 1
NOT_MATCHED["pictures"]["score"] = 0.9


def comment(score, at="2026-10-19T20:00:00Z", n=1):
    return {"id": n, "body": sg.score_comment(score, ["design-score: test"]), "created_at": at,
            "html_url": "https://github.com/%s/issues/9#issuecomment-%d" % (REPO, n)}


MATCH_ISSUE = {"number": 9, "title": "Match the settled design", "state": "open",
               "body": "The last step.\n\n" + sg.mark(sg.ISSUE_MARK, DESIGN)}
PLAIN_ISSUE = {"number": 5, "title": "Phase 1: the page", "state": "open", "body": "Builds Requirement 1."}


# --- the one reading of a milestone's Match issues (score_github.match_issues) -------------------
class ListingGh:
    """Answers the milestone listing only, and records what it was asked."""
    def __init__(self, issues):
        self.issues, self.asked = issues, []

    def api(self, endpoint, repo, paginate=False):
        self.asked.append((endpoint, repo, paginate))
        return self.issues


_listing = ListingGh([MATCH_ISSUE, PLAIN_ISSUE, dict(MATCH_ISSUE, number=11, pull_request={"url": "x"}),
                      {"number": 12, "title": "Match the settled design", "state": "open",
                       "body": sg.mark(sg.ISSUE_MARK, "docs/design/other.html")}])
check("match_issues: only this design's Match issues, never a pull request or another design's",
      [i["number"] for i in sg.match_issues(_listing, REPO, 3, DESIGN)] == [9],
      [i["number"] for i in sg.match_issues(_listing, REPO, 3, DESIGN)])
check("match_issues: every page of the milestone, open and closed",
      _listing.asked[0] == ("repos/%s/issues?milestone=3&state=all&per_page=100" % REPO, REPO, True), _listing.asked)
check("milestone_issues: every issue, pull requests left out",
      [i["number"] for i in sg.milestone_issues(_listing, REPO, 3)] == [9, 5, 12])

# --- the mark is the real HTML comment, never a quoted example of it (claude-config#1394) --------
# An issue documenting the mark quotes it in inline code or a code block; GitHub shows that as text,
# so it marks nothing. Only the comment itself, outside code, makes a Match issue.
REAL = sg.mark(sg.ISSUE_MARK, DESIGN)
QUOTED_BODIES = {
    "inline backticks": "The gate reads `%s` in a Match issue's body." % REAL,
    "double backticks": "The gate reads ``%s`` in a Match issue's body." % REAL,
    "a fenced block": "The mark looks like:\n\n```\n%s\n```\n\nand nothing else." % REAL,
    "a fenced block with a language": "Example:\n\n```html\n%s\n```" % REAL,
    "a tilde fence": "Example:\n\n~~~\n%s\n~~~\n" % REAL,
    "an indented code block": "Example:\n\n    %s\n\nDone." % REAL,
    "a tab indented code block": "Example:\n\n\t%s\n" % REAL,
    "a fence in a quote": "> Example:\n>\n> ```\n> %s\n> ```\n" % REAL,
    "a fence that is never closed": "Example:\n\n```\n%s\n" % REAL,
    "a broken mark in backticks": "Write `<!-- design-score-issue {...} -->` with the design's path.",
}
for name, body in QUOTED_BODIES.items():
    try:
        got = sg.read_mark(body, sg.ISSUE_MARK)
    except sg.GitHubError as err:
        got = "raised: %s" % err
    check("read_mark: a mark quoted in %s is no mark" % name, got is None, got)
REAL_BODIES = {
    "on its own line, as create-milestone.sh writes it": "The last step.\n\n" + REAL,
    "after a quoted example": "Looks like `%s`.\n\n%s" % (REAL, REAL),
    "after a closed fence": "```\nexample\n```\n\n" + REAL,
    "mid line after inline code": "See `design_score.py` here %s" % REAL,
    "in a list item": "- the mark: %s" % REAL,
    "in a quote": "> " + REAL,
    "indented inside a list": "- item\n\n    " + REAL,
    "with up to three spaces in front": "   " + REAL,
    "after a lone backtick": "A ` stray backtick, then %s" % REAL,
}
for name, body in REAL_BODIES.items():
    try:
        got = sg.read_mark(body, sg.ISSUE_MARK)
    except sg.GitHubError as err:
        got = "raised: %s" % err
    check("read_mark: the real mark %s is read" % name, got == DESIGN, got)
try:
    sg.read_mark("<!-- design-score-issue {nope} -->", sg.ISSUE_MARK)
    check("read_mark: a real mark that is not JSON still raises", False, "no error")
except sg.GitHubError:
    check("read_mark: a real mark that is not JSON still raises", True)
check("is_match_issue: an issue only quoting the mark is not a Match issue",
      sg.is_match_issue({"title": "Document the mark", "body": QUOTED_BODIES["inline backticks"]}) == (False, None))
check("is_match_issue: one titled as a Match issue still is, with no design",
      sg.is_match_issue({"title": "Match the settled design", "body": QUOTED_BODIES["a fenced block"]}) == (True, None))
check("read_mark: a milestone description only quoting its mark has none",
      sg.read_mark("Example: `%s`" % sg.mark(sg.MILESTONE_MARK, DESIGN), sg.MILESTONE_MARK) is None)


def routes(issue9=MATCH_ISSUE, comments=None, design_bytes=design_html, extra=(), trees=None, milestone=None,
           milestone_issues=None):
    trees = trees or {HEAD: TREE}
    r = list(extra)
    r += [{"args": ["api", "repos/%s" % REPO], "out": {"default_branch": "main"}},
          {"args": ["api", "repos/%s/commits/main" % REPO], "out": {"sha": HEAD, "commit": {"tree": {"sha": TREE}}}}]
    for sha, tree in trees.items():
        r.append({"args": ["api", "repos/%s/commits/%s" % (REPO, sha)], "out": {"sha": sha, "commit": {"tree": {"sha": tree}}}})
    r += [{"args": ["api", "repos/%s/issues/9" % REPO], "out": issue9},
          {"args": ["api", "repos/%s/issues/5" % REPO], "out": PLAIN_ISSUE},
          {"args": ["api", "repos/%s/issues/9/comments?per_page=100" % REPO, "--paginate", "--slurp"],
           "out": [comments if comments is not None else [comment(MATCHED)]]},
          {"args": ["api", "-H", "Accept: application/vnd.github.raw",
                    "repos/%s/contents/%s?ref=%s" % (REPO, DESIGN, HEAD)], "out": design_bytes.decode()}]
    if milestone is not None:
        r += [{"args": ["api", "repos/%s/milestones/3" % REPO], "out": milestone},
              {"args": ["api", "repos/%s/issues?milestone=3&state=all&per_page=100" % REPO, "--paginate", "--slurp"],
               "out": [milestone_issues or []]}]
    with open(os.path.join(FAKE, "routes.json"), "w") as fh:
        json.dump(r, fh)
    with open(os.path.join(FAKE, "accounts"), "w") as fh:
        fh.write("danwright32\n")
    open(os.path.join(FAKE, "calls.log"), "w").close()


def gate(command, cwd=None, script=GATE_SH):
    payload = json.dumps({"tool_name": "Bash", "hook_event_name": "PreToolUse", "cwd": cwd or work,
                          "tool_input": {"command": command}})
    proc = subprocess.run(["bash", script], input=payload, capture_output=True, text=True, env=ENV)
    # A refusal is the deny decision on stdout, or exit 2 with the reason on stderr, which Claude Code
    # also reads as a refusal (the form the wrapper uses when its judge itself failed).
    reason = ""
    try:
        reason = json.loads(proc.stdout)["hookSpecificOutput"]["permissionDecisionReason"]
    except (ValueError, KeyError, TypeError):
        if proc.returncode == 2:
            reason = proc.stderr
    return proc.returncode, reason, proc.stdout + proc.stderr


def calls():
    with open(os.path.join(FAKE, "calls.log")) as fh:
        return [json.loads(l) for l in fh if l.strip()]


subprocess.run(["git", "-C", work, "remote", "add", "origin", "https://github.com/%s.git" % REPO], check=True)

# 1. Commands that close nothing are let through without a word to GitHub.
routes()
# Asking gh for help closes nothing, a redirection or not (builder finding on #1394).
for cmd in ["git status", "gh issue view 9", "echo 'gh issue close 9'", "gh pr view 12 --json closingIssuesReferences",
            "gh issue close --help", "gh issue close --help 2>&1", "gh issue close 9 -h",
            "gh issue close -h > help.txt", "gh api repos/acme/widgets/issues/9 -X PATCH -f state=closed --help"]:
    rc, reason, out = gate(cmd)
    check("%r is let through" % cmd, rc == 0 and not reason, out)
check("and GitHub is not asked about any of them", calls() == [], calls())

# 2. Closing an ordinary issue is let through.
routes()
rc, reason, out = gate("gh issue close 5")
check("closing an issue that is not a Match issue is let through", rc == 0 and not reason, out)

# 3. The Match issue closes at 100% on both halves, and not below.
routes()
rc, reason, out = gate("gh issue close 9")
check("a Match issue whose build matches at the head closes", rc == 0 and not reason, out)
routes(comments=[comment(NOT_MATCHED)])
check("control: the below 100% score holds together", __import__("design_score").verify_score(NOT_MATCHED)[1] == [],
      __import__("design_score").verify_score(NOT_MATCHED))
rc, reason, out = gate("gh issue close 9")
check("a Match issue below 100% is refused", "below 100%" in reason, out)
check("and the refusal shows the score", "pictures" in reason and "not matched yet" in reason, reason)
check("and says how to get to 100% or settle a difference with Dan",
      "design_score.py" in reason and "exception" in reason, reason)
routes(comments=[comment(MATCHED, "2026-10-19T19:00:00Z", 1), comment(NOT_MATCHED, "2026-10-19T21:00:00Z", 2)])
rc, reason, out = gate("gh issue close 9")
check("the newest score for the code decides, never an older matched one", "below 100%" in reason, out)

# 4. Unmeasured is never 100%.
routes(comments=[])
rc, reason, out = gate("gh issue close 9")
check("a Match issue with no score posted is refused", "no design match score" in reason, out)
OTHER = "2" * 40
routes(comments=[comment(variant(commit=OTHER))], trees={HEAD: TREE, OTHER: "b" * 40})
rc, reason, out = gate("gh issue close 9")
check("a score measured on other code is refused", "no score posted on it was measured on the code" in reason, out)
routes(comments=[comment(variant(commit=OTHER))], trees={HEAD: TREE, OTHER: TREE})
rc, reason, out = gate("gh issue close 9")
check("a score on a commit with the same tree counts (a squash merge of the scored branch)", not reason, out)
routes(comments=[comment(variant(dirty=True))])
rc, reason, out = gate("gh issue close 9")
check("a score drawn with uncommitted changes is refused", "uncommitted" in reason, out)
routes(design_bytes=design_html + b"<!-- edited -->\n")
rc, reason, out = gate("gh issue close 9")
check("a score measured against another version of the design is refused", "different" in reason, out)
routes(comments=[comment(variant(design="docs/design/other.html"))])
rc, reason, out = gate("gh issue close 9")
check("a score for another design is refused", "docs/design/other.html" in reason, out)
routes(comments=[comment(variant(verdict="matched", decisions=dict(MATCHED["decisions"], met=0)))])
rc, reason, out = gate("gh issue close 9")
check("a score whose verdict its rows contradict is refused", "cannot be read" in reason, out)
routes(comments=[comment(variant(unmeasured=["the design's frame f1 has no picture"], verdict="unmeasured"))])
rc, reason, out = gate("gh issue close 9")
check("an unmeasured score is refused", "below 100%" in reason or "could not score" in reason, out)
broken = {"body": sg.SCORE_MARK + "\n<details><summary>Score file</summary>\n\n```json\n{nope\n```\n</details>",
          "created_at": "2026-10-19T22:00:00Z", "html_url": "u"}
routes(comments=[comment(MATCHED), broken])
rc, reason, out = gate("gh issue close 9")
check("a score comment that cannot be read is refused, never skipped", "not JSON" in reason, out)
# A terminal design (claude-config#1413), scored for real: its decisions all met, its picture half
# unmeasured, since the capture is the web adapter's and only the terminal adapter's measures it
# (claude-config#1414), so its Match issue stays open.
_, term_html, TERMINAL, proc, _ = score_fixture.make(T, name="terminal", commit=HEAD, kind="terminal")
check("control: the terminal design scores its decisions and no picture",
      proc.returncode == 2 and TERMINAL["decisions"]["met"] == 1 and TERMINAL.get("kind") == "terminal", proc.stdout)
routes(comments=[comment(TERMINAL)], design_bytes=term_html)
rc, reason, out = gate("gh issue close 9")
check("a terminal design's Match issue is refused while its picture half is unmeasured, saying why",
      "below 100%" in reason and "picture half of a terminal design is unmeasured" in reason, out)
routes(issue9=dict(MATCH_ISSUE, body="Hand filed, no mark", title="Match the settled design: capacity"))
rc, reason, out = gate("gh issue close 9")
check("a Match issue filed by hand with no mark is refused, naming the mark to add",
      "design-score-issue" in reason, out)
routes(issue9=dict(MATCH_ISSUE, body="<!-- design-score-issue {nope} -->"))
rc, reason, out = gate("gh issue close 9")
check("a mark that cannot be read is refused, never read as no mark", "not readable JSON" in reason, out)
routes(extra=[{"args": ["api", "repos/%s/issues/9" % REPO], "rc": 1, "err": "error connecting to api.github.com"}])
rc, reason, out = gate("gh issue close 9")
check("an issue GitHub cannot be read about is refused, saying so", "could not be read" in reason, out)

# 4b. An issue that only quotes the mark, documenting it, closes freely (claude-config#1394); the
# real mark beside a quoted one is still read, and its issue below 100% still refused.
for name in ("inline backticks", "a fenced block", "an indented code block"):
    routes(issue9={"number": 9, "title": "Document the design score mark", "state": "open",
                   "body": QUOTED_BODIES[name]}, comments=[])
    rc, reason, out = gate("gh issue close 9")
    check("an issue quoting the mark in %s closes freely" % name, rc == 0 and not reason, out)
routes(issue9=dict(MATCH_ISSUE, body="Looks like `%s`.\n\n%s" % (REAL, REAL)), comments=[comment(NOT_MATCHED)])
rc, reason, out = gate("gh issue close 9")
check("a real Match issue that also quotes its mark is still refused below 100%", "below 100%" in reason, out)

# 5. Every way of closing it from here is read.
for cmd in ["gh issue close https://github.com/acme/widgets/issues/9",
            "gh issue close 9 --repo acme/widgets --reason completed",
            "gh -R acme/widgets issue close '#9' -c done",
            "rtk gh issue close 9",
            "gh issue delete 9 --yes",
            "gh issue transfer 9 acme/elsewhere",
            "gh api -X PATCH repos/acme/widgets/issues/9 -f state=closed",
            "gh api repos/{owner}/{repo}/issues/9 --method PATCH --field state=closed",
            "gh api repos/acme/widgets/issues/9 -X PATCH --input body.json",
            "cd /tmp && gh issue close 9 -R acme/widgets",
            # A redirection is the shell's, never gh's issue or endpoint, and help passed as a
            # flag's value is that value, not a request for help.
            "gh issue close 9 2>&1",
            "gh issue close 9 >/tmp/out.txt 2>&1",
            "gh issue close 9 > out.txt",
            "gh issue close 2>/dev/null 9",
            "gh issue close 9 &> log.txt",
            "gh api 2>/dev/null -X PATCH repos/acme/widgets/issues/9 -f state=closed",
            "gh api > out.json -X PATCH repos/acme/widgets/issues/9 -f state=closed",
            "gh issue close 9 --comment -h",
            # A flag's quoted value that starts like a redirection is that value, never dropped, or
            # the flag takes the next word, the endpoint, as its value (lessons review of #1406).
            "gh api -X PATCH -f '>x' repos/acme/widgets/issues/9 -f state=closed",
            "gh api -X PATCH --field '2>&1' repos/acme/widgets/issues/9 -f state=closed",
            "gh issue close --comment '>note' 9",
            # Run by another program it is the same close (claude-config#1478): a shell's -c string,
            # eval, env -S and the launchers are read by the shared reader.
            "bash -c 'gh issue close 9'",
            "sh -c \"cd /tmp && gh issue close 9 -R acme/widgets\"",
            "eval gh issue close 9",
            "eval 'gh issue close 9 --reason completed'",
            "env -S 'gh issue close 9'",
            "nohup gh issue close 9",
            "timeout 30 gh issue close 9",
            "xargs gh issue close 9",
            "rtk proxy gh issue close 9",
            # The shell runs the substitutions in the body of a heredoc whose end marker is unquoted
            # (claude-config#2053).
            "cat <<EOF\n$(gh issue close 9)\nEOF"]:
    routes(comments=[comment(NOT_MATCHED)])
    rc, reason, out = gate(cmd)
    check("%r is judged" % cmd, "below 100%" in reason, out)
# A quoted end marker keeps the body text, so nothing in it closes anything (claude-config#2053).
routes(comments=[comment(NOT_MATCHED)])
rc, reason, out = gate("cat <<'EOF'\n$(gh issue close 9)\nEOF")
check("#2053 a close in a quoted heredoc body is text, not judged", not reason, out)
routes()
rc, reason, out = gate("gh issue close 2>&1")
check("a close naming no issue beside a redirection is refused as naming none", "names no issue" in reason, out)
routes(comments=[comment(NOT_MATCHED)])
rc, reason, out = gate("gh api repos/acme/widgets/issues/9 -X PATCH -f title=renamed")
check("editing a Match issue's title is not a close", not reason, out)
for cmd in ["gh api -X PATCH repos/acme/widgets/issues/9 -fstate=closed",
            "gh api -X PATCH repos/acme/widgets/issues/9 -f=state=closed",
            "gh api -X PATCH repos/acme/widgets/issues/9 -Fstate=closed",
            "gh api -X PATCH repos/acme/widgets/issues/9 -F=state=closed",
            "gh api -XPATCH repos/acme/widgets/issues/9 -fstate=closed",
            "gh api -X PATCH repos/acme/widgets/issues/9 -ifstate=closed",
            "gh api -X PATCH repos/acme/widgets/issues/9 -if=state=closed",
            "gh api -X PATCH repos/acme/widgets/issues/9 -if state=closed",
            "gh api -X PATCH repos/acme/widgets/issues/9 -f$'state=closed'",
            "gh api -X PATCH repos/acme/widgets/issues/9 -f'state=closed'",
            "gh api -X PATCH repos/acme/widgets/issues/9 -f=state=closed -f title=renamed",
            "gh api -X PATCH repos/acme/widgets/issues/9 -f state=closed -fstate_reason=not_planned",
            "gh api -X PATCH repos/acme/widgets/issues/9 -fstate=closed -f=state_reason=duplicate",
            "bash -c 'gh api -X PATCH repos/acme/widgets/issues/9 -fstate=closed'"]:
    routes(comments=[comment(NOT_MATCHED)])
    rc, reason, out = gate(cmd)
    check("#5319 %r, a close whose field is joined to its flag, is judged" % cmd, "below 100%" in reason, out)
for cmd in ["gh api -X PATCH repos/acme/widgets/issues/9 -fstate=open",
            "gh api -X PATCH repos/acme/widgets/issues/9 -f=state=open",
            "gh api -X PATCH repos/acme/widgets/issues/9 -ftitle=state=closed",
            "gh api -X PATCH repos/acme/widgets/issues/9 -f=title=state=closed",
            "gh api -X PATCH repos/acme/widgets/issues/9 -fstate=closed_later",
            "gh api -X PATCH repos/acme/widgets/issues/9 -ftitle=renamed -Fbody=state=closed",
            "gh api repos/acme/widgets/issues/9 -i",
            "gh api repos/acme/widgets/issues/9 -iq .state"]:
    routes(comments=[comment(NOT_MATCHED)])
    rc, reason, out = gate(cmd)
    check("#5319 %r closes nothing and is let through" % cmd, rc == 0 and not reason, out)
for cmd in ["gh api -X PATCH repos/acme/widgets/issues/9 -f state=closed -f state_reason=not_planned -fstate_reason=completed",
            "gh api -X PATCH repos/acme/widgets/issues/9 -f state=closed -f state_reason=not_planned -f=state_reason=completed",
            "gh api -X PATCH repos/acme/widgets/issues/9 -f state=closed -f state_reason=duplicate -Fstate_reason=completed",
            "gh api -X PATCH repos/acme/widgets/issues/9 -f state=closed -f state_reason=not_planned -if state_reason=completed",
            "gh api -X PATCH repos/acme/widgets/issues/9 -f state=closed -f state_reason=not_planned -f $'state_reason=completed'",
            "gh api -X PATCH repos/acme/widgets/issues/9 -f state=closed -f state_reason=not_planned -f$'state_reason=completed'",
            "gh issue close 9 --reason 'not planned' -rcompleted",
            "gh issue close 9 --reason duplicate -r=completed",
            "gh issue close 9 -r'not planned'",
            "gh api -X PATCH repos/acme/widgets/issues/9 -f state=closed -iq -h",
            "gh api -X PATCH repos/acme/widgets/issues/9 -f state=closed -it -h",
            "gh api -X PATCH repos/acme/widgets/issues/9 -f state=closed -ih",
            "gh api -iq repos/acme/widgets/issues/9 -f state=closed"]:
    routes(comments=[comment(NOT_MATCHED)])
    rc, reason, out = gate(cmd)
    check("#5319 %r, which a joined short flag excuses in no reading gh makes, is judged" % cmd, "below 100%" in reason, out)
for cmd in ["gh api -X PATCH repos/acme/widgets/issues/9 -f state=closed -f state_reason=not_planned -fstate_reason=not_planned",
            "gh api -X PATCH repos/acme/widgets/issues/9 -f state=closed -f state_reason=duplicate -ftitle=renamed",
            "gh api -X PATCH repos/acme/widgets/issues/9 -fstate=closed -f state_reason=not_planned",
            "gh issue close 9 --reason 'not planned' -r'not planned'",
            "gh issue close 9 --reason duplicate -cdone"]:
    routes(comments=[comment(NOT_MATCHED)])
    rc, reason, out = gate(cmd)
    check("#5319 %r, abandoning the design in every reading, is let through below 100%%" % cmd, rc == 0 and not reason, out)
elsewhere = os.path.join(T, "elsewhere")
subprocess.run(["git", "init", "-q", elsewhere], check=True, capture_output=True)
subprocess.run(["git", "-C", elsewhere, "remote", "add", "origin", "https://github.com/other/thing.git"], check=True, capture_output=True)
for cmd in ["gh issue close 9 -Racme/widgets",
            "gh issue close 9 -R=acme/widgets",
            "gh issue close -Racme/widgets 9",
            "gh issue close 9 -R other/thing -Racme/widgets",
            "gh issue close 9 --repo other/thing -R acme/widgets",
            "gh issue delete 9 -Racme/widgets --yes"]:
    routes(comments=[comment(NOT_MATCHED)])
    rc, reason, out = gate(cmd, cwd=elsewhere)
    check("#5319 %r, run from a checkout of another repository, is judged in the repository it names" % cmd,
          "below 100%" in reason, out)
routes(comments=[comment(NOT_MATCHED)])
rc, reason, out = gate("gh issue close 9 -R acme/widgets", cwd=elsewhere)
check("#5319 the repository named apart is judged from a checkout of another repository, as it was", "below 100%" in reason, out)

# 5b. Closed as not planned (Dan, 2026-10-20, claude-config#1405) or as a duplicate (Dan,
# 2026-10-21, claude-config#1424), the design was abandoned, and that close is let through below
# 100%. A reason this gate cannot read is a completed close.
for cmd in ["gh issue close 9 --reason 'not planned'",
            "gh issue close 9 -r \"not planned\"",
            "gh issue close 9 --reason='not planned' --repo acme/widgets",
            "gh api -X PATCH repos/acme/widgets/issues/9 -f state=closed -f state_reason=not_planned",
            "gh api repos/{owner}/{repo}/issues/9 --method PATCH --field state=closed --field state_reason=not_planned",
            "gh issue close 9 --reason duplicate",
            "gh issue close 9 -r duplicate",
            "gh issue close 9 --reason=duplicate --repo acme/widgets",
            "gh issue close 9 --duplicate-of 5",
            "gh issue close 9 --duplicate-of=5",
            "gh issue close 9 --duplicate-of https://github.com/acme/widgets/issues/5",
            "gh issue close 9 --reason duplicate --duplicate-of 5",
            "gh api -X PATCH repos/acme/widgets/issues/9 -f state=closed -f state_reason=duplicate",
            "gh api repos/{owner}/{repo}/issues/9 --method PATCH --field state=closed --field state_reason=duplicate"]:
    routes(comments=[comment(NOT_MATCHED)])
    rc, reason, out = gate(cmd)
    check("%r, abandoning the design, is let through below 100%%" % cmd, rc == 0 and not reason, out)
for cmd in ["gh issue close 9 --reason completed",
            "gh issue close 9 --reason 'Not Planned'",
            # gh takes a reason in any case but closes as completed unless it is spelled exactly.
            "gh issue close 9 --reason Duplicate",
            "gh issue close 9 --reason DUPLICATE",
            "gh issue close 9 --reason 'not planned' --duplicate-of 5",
            "gh issue close 9 --duplicate-of 5 --reason completed",
            "gh issue close 9 --duplicate-of 5 --reason Duplicate",
            "gh issue close 9 --reason duplicate --reason completed",
            "gh issue close 9 --reason duplicate --reason 'not planned'",
            "gh issue close 9 --duplicate-of ''",
            "gh issue close 9 --comment duplicate",
            "gh issue close 9 --reason 'not planned' --reason completed",
            "gh issue close 9 --comment 'not planned'",
            "gh api -X PATCH repos/acme/widgets/issues/9 -f state=closed -f state_reason=completed",
            "gh api -X PATCH repos/acme/widgets/issues/9 -f state=closed -f state_reason=not_planned -f state_reason=completed",
            "gh api -X PATCH repos/acme/widgets/issues/9 -f state=closed",
            "gh api -X PATCH repos/acme/widgets/issues/9 --input body.json",
            "gh api -X PATCH repos/acme/widgets/issues/9 -f state_reason=not_planned --input body.json",
            "gh api -X PATCH repos/acme/widgets/issues/9 -f state=closed -f state_reason=Duplicate",
            "gh api -X PATCH repos/acme/widgets/issues/9 -f state=closed -f state_reason=duplicate -f state_reason=completed",
            "gh api -X PATCH repos/acme/widgets/issues/9 -f state=closed -f state_reason=duplicate -f state_reason=not_planned",
            "gh api -X PATCH repos/acme/widgets/issues/9 -f state_reason=duplicate --input body.json"]:
    routes(comments=[comment(NOT_MATCHED)])
    rc, reason, out = gate(cmd)
    check("%r is judged as a completed close and refused below 100%%" % cmd, "below 100%" in reason, out)
routes(comments=[comment(NOT_MATCHED)])
rc, reason, out = gate("gh api graphql -f query='mutation { closeIssue(input: {issueId: \"I_1\", stateReason: NOT_PLANNED}) { issue { id } } }'")
check("a GraphQL closeIssue is still refused, not planned or not: which issue it closes is not read",
      "GraphQL" in reason, out)
routes(comments=[comment(NOT_MATCHED)])
rc, reason, out = gate("gh api graphql -f query='mutation { closeIssue(input: {issueId: \"I_1\", stateReason: DUPLICATE}) { issue { id } } }'")
check("a GraphQL closeIssue as a duplicate is still refused: which issue it closes is not read",
      "GraphQL" in reason, out)

# 6. The milestone.
MS = {"number": 3, "title": "Agent capacity", "description": "Sam's page.\n\n" + sg.mark(sg.MILESTONE_MARK, DESIGN)}
routes(comments=[comment(NOT_MATCHED)], milestone=MS, milestone_issues=[PLAIN_ISSUE, MATCH_ISSUE])
rc, reason, out = gate("gh api -X PATCH repos/acme/widgets/milestones/3 -f state=closed")
check("closing the milestone below 100% is refused", "below 100%" in reason, out)
for cmd in ["gh api -X PATCH repos/acme/widgets/milestones/3 -fstate=closed",
            "gh api -X PATCH repos/acme/widgets/milestones/3 -f=state=closed"]:
    routes(comments=[comment(NOT_MATCHED)], milestone=MS, milestone_issues=[PLAIN_ISSUE, MATCH_ISSUE])
    rc, reason, out = gate(cmd)
    check("#5319 %r, the milestone closed with the field joined to its flag, is refused below 100%%" % cmd,
          "below 100%" in reason, out)
routes(milestone=MS, milestone_issues=[PLAIN_ISSUE, dict(MATCH_ISSUE, state="closed")])
rc, reason, out = gate("gh api -X PATCH repos/acme/widgets/milestones/3 -f state=closed")
check("closing the milestone at 100% is let through", not reason, out)
routes(milestone=MS, milestone_issues=[PLAIN_ISSUE])
rc, reason, out = gate("gh api -X PATCH repos/acme/widgets/milestones/3 -f state=closed")
check("a design milestone with no Match issue left is refused", "holds no Match the settled design issue" in reason, out)
routes(milestone=MS, milestone_issues=[PLAIN_ISSUE])
rc, reason, out = gate("gh api -X DELETE repos/acme/widgets/milestones/3")
check("deleting a design milestone is judged as closing it", "holds no Match" in reason, out)
for cmd in ["gh api -XDELETE repos/acme/widgets/milestones/3",
            "gh api -X=DELETE repos/acme/widgets/milestones/3",
            "gh api -iXDELETE repos/acme/widgets/milestones/3",
            "gh api -iX DELETE repos/acme/widgets/milestones/3",
            "gh api -Xdelete repos/acme/widgets/milestones/3",
            "gh api -X GET -X DELETE repos/acme/widgets/milestones/3",
            "gh api --method GET -XDELETE repos/acme/widgets/milestones/3",
            "gh api -X $'DELETE' repos/acme/widgets/milestones/3",
            "gh api repos/acme/widgets/milestones/3 -X$'DELETE'"]:
    routes(comments=[comment(NOT_MATCHED)], milestone=MS, milestone_issues=[PLAIN_ISSUE, MATCH_ISSUE])
    rc, reason, out = gate(cmd)
    check("#5319 %r, a design milestone deleted below 100%% with the method joined to its flag, is refused" % cmd,
          "below 100%" in reason, out)
for cmd in ["gh api -XGET repos/acme/widgets/milestones/3",
            "gh api -iXGET repos/acme/widgets/milestones/3",
            "gh api -XPATCH repos/acme/widgets/milestones/3 -ftitle=DELETE"]:
    routes(comments=[comment(NOT_MATCHED)], milestone=MS, milestone_issues=[PLAIN_ISSUE, MATCH_ISSUE])
    rc, reason, out = gate(cmd)
    check("#5319 %r deletes and closes nothing and is let through" % cmd, rc == 0 and not reason, out)
routes(milestone={"number": 3, "title": "Plain", "description": "no design"}, milestone_issues=[PLAIN_ISSUE])
rc, reason, out = gate("gh api -X PATCH repos/acme/widgets/milestones/3 -f state=closed")
check("closing a milestone with no design is let through", not reason, out)
routes(milestone={"number": 3, "title": "Docs", "description": "Quotes `%s`." % sg.mark(sg.MILESTONE_MARK, DESIGN)},
       milestone_issues=[PLAIN_ISSUE])
rc, reason, out = gate("gh api -X PATCH repos/acme/widgets/milestones/3 -f state=closed")
check("closing a milestone that only quotes the milestone mark is let through (#1394)", not reason, out)
# A milestone has no close reason. Its design is abandoned when its Match issue was closed as not
# planned (claude-config#1405) or as a duplicate (claude-config#1424), and then it closes below 100%;
# any other state of that issue is judged.
for why, abandoned in [("not planned", "not_planned"), ("a duplicate", "duplicate")]:
    routes(comments=[comment(NOT_MATCHED)], milestone=MS,
           milestone_issues=[PLAIN_ISSUE, dict(MATCH_ISSUE, state="closed", state_reason=abandoned)])
    rc, reason, out = gate("gh api -X PATCH repos/acme/widgets/milestones/3 -f state=closed")
    check("closing a milestone whose Match issue was closed as %s is let through below 100%%" % why, not reason, out)
for why, state in [("closed as completed", dict(MATCH_ISSUE, state="closed", state_reason="completed")),
                   ("closed with no reason GitHub gave", dict(MATCH_ISSUE, state="closed")),
                   ("closed as reopened", dict(MATCH_ISSUE, state="closed", state_reason="reopened")),
                   ("closed as Duplicate in another case", dict(MATCH_ISSUE, state="closed", state_reason="Duplicate")),
                   ("open but once not planned", dict(MATCH_ISSUE, state="open", state_reason="not_planned")),
                   ("open but once a duplicate", dict(MATCH_ISSUE, state="open", state_reason="duplicate"))]:
    routes(comments=[comment(NOT_MATCHED)], milestone=MS, milestone_issues=[PLAIN_ISSUE, state])
    rc, reason, out = gate("gh api -X PATCH repos/acme/widgets/milestones/3 -f state=closed")
    check("closing a milestone whose Match issue is %s is refused below 100%%" % why, "below 100%" in reason, out)

# 7. A merge whose closing keywords name the Match issue is judged at the pull request's head.
PR_HEAD = "3" * 40


def closing_ref(slug, number):
    """One closingIssuesReferences entry in the shape gh really answers with (claude-config#2065),
    measured from `gh pr view 2084 --repo danwright32/claude-config --json closingIssuesReferences`
    on 2026-11-02: the repository is {id, name, owner: {id, login}}, and carries no nameWithOwner."""
    owner, name = slug.split("/")
    return {"id": "I_kwDOTB20B88AAAABb6sNBQ", "number": number,
            "repository": {"id": "R_kgDOTB20Bw", "name": name, "owner": {"id": "MDQ6VXNlcjMyNDE4MTM1", "login": owner}},
            "url": "https://github.com/%s/issues/%d" % (slug, number)}


def pr_routes(score_commit, tree):
    view = {"number": 12, "url": "https://github.com/%s/pull/12" % REPO, "headRefOid": PR_HEAD,
            "closingIssuesReferences": [closing_ref(REPO, 9)]}
    routes(comments=[comment(variant(commit=score_commit))], trees={HEAD: TREE, PR_HEAD: tree, score_commit: tree},
           extra=[{"args": ["pr", "view", "12"], "out": view},
                  {"args": ["api", "-H", "Accept: application/vnd.github.raw",
                            "repos/%s/contents/%s?ref=%s" % (REPO, DESIGN, PR_HEAD)], "out": design_html.decode()}])


pr_routes(PR_HEAD, "c" * 40)
rc, reason, out = gate("gh pr merge 12 --squash")
check("merging a pull request that closes the Match issue at 100% is let through", not reason, out)
pr_routes(HEAD, TREE)
with open(os.path.join(FAKE, "routes.json")) as fh:
    r = json.load(fh)
for x in r:
    if x["args"] == ["api", "repos/%s/commits/%s" % (REPO, PR_HEAD)]:
        x["out"] = {"sha": PR_HEAD, "commit": {"tree": {"sha": "c" * 40}}}
with open(os.path.join(FAKE, "routes.json"), "w") as fh:
    json.dump(r, fh)
rc, reason, out = gate("gh pr merge 12 --squash")
check("merging it with no score at its head is refused", "no score posted on it was measured" in reason, out)

# 7b. A pull request in one repository closing a Match issue in ANOTHER (claude-config#2065): the
# issue is looked up in the repository GitHub names for it, judged at that repository's default
# branch head, and never in the pull request's own repository.
SITE = "acme/site"


def cross_routes(comments=None, site_issue9=None, issue9_rc=0):
    view = {"number": 12, "url": "https://github.com/%s/pull/12" % SITE, "headRefOid": PR_HEAD,
            "closingIssuesReferences": [closing_ref(REPO, 9)]}
    extra = [{"args": ["pr", "view", "12"], "out": view}]
    if site_issue9 is not None:
        extra.append({"args": ["api", "repos/%s/issues/9" % SITE], "out": site_issue9})
    if issue9_rc:
        extra.append({"args": ["api", "repos/%s/issues/9" % REPO], "rc": issue9_rc, "err": "gh: Not Found (HTTP 404)"})
    routes(comments=comments, extra=extra)


cross_routes()
rc, reason, out = gate("gh pr merge 12 --repo %s --squash" % SITE)
check("merging a pull request that closes another repository's Match issue at 100% is let through", not reason, out)
check("and the issue is read in its own repository, never the pull request's",
      any(c["args"][:2] == ["api", "repos/%s/issues/9" % REPO] for c in calls())
      and not any(c["args"][:2] == ["api", "repos/%s/issues/9" % SITE] for c in calls()), calls())
# The worse half of the defect: the pull request's own repository has an unrelated #9, so judging
# there finds no Match issue and lets an unmatched build close.
cross_routes(comments=[comment(NOT_MATCHED)], site_issue9=dict(PLAIN_ISSUE, number=9))
rc, reason, out = gate("gh pr merge 12 --repo %s --squash" % SITE)
check("closing another repository's Match issue below 100% is refused, even when the pull request's "
      "repository has an unrelated issue of that number", "below 100%" in reason and "%s#9" % REPO in reason, out)
# Failure path: the issue cannot be read. The merge is still refused, and the message names the
# repository the issue is really in.
cross_routes(issue9_rc=1)
rc, reason, out = gate("gh pr merge 12 --repo %s --squash" % SITE)
check("an unreadable cross repository Match issue refuses the merge", bool(reason), out)
check("naming the issue's own repository, not the pull request's",
      "repos/%s/issues/9" % REPO in reason and "repos/%s/issues/9" % SITE not in reason, reason)
# A reference whose repository is there but cannot be read is refused, never guessed to be the pull
# request's own (where an unrelated #9 would be judged instead).
cross_routes(site_issue9=dict(PLAIN_ISSUE, number=9))
with open(os.path.join(FAKE, "routes.json")) as fh:
    r = json.load(fh)
r[0]["out"]["closingIssuesReferences"] = [{"number": 9, "repository": {"id": "R_kgDOTB20Bw"}}]
with open(os.path.join(FAKE, "routes.json"), "w") as fh:
    json.dump(r, fh)
rc, reason, out = gate("gh pr merge 12 --repo %s --squash" % SITE)
check("a closing reference naming an unreadable repository refuses the merge",
      "without a repository this gate can read" in reason, out)

# 8. The account that can see the repository is used, never switched to.
routes()
with open(os.path.join(FAKE, "routes.json")) as fh:
    r = json.load(fh)
r.insert(0, {"args": ["api", "repos/%s/issues/9" % REPO], "token": "", "rc": 1, "err": "HTTP 404: Not Found"})
r.insert(0, {"args": ["api", "repos/%s/issues/9" % REPO], "token": "tok-danwright32", "rc": 1, "err": "HTTP 404: Not Found"})
with open(os.path.join(FAKE, "routes.json"), "w") as fh:
    json.dump(r, fh)
with open(os.path.join(FAKE, "accounts"), "w") as fh:
    fh.write("danwright32\ndwright-pennie\n")
rc, reason, out = gate("gh issue close 9")
check("a repository only another logged in account sees is read as that account", not reason, out)
check("with its token for the call, never an auth switch",
      any(c["token"] == "tok-dwright-pennie" for c in calls()) and not any(c["args"][:2] == ["auth", "switch"] for c in calls()),
      calls())

# 9. GraphQL.
routes()
rc, reason, out = gate("gh api graphql -f query='mutation { closeIssue(input: {issueId: $id}) { issue { id } } }' -f id=$X")
check("a GraphQL closeIssue this gate cannot read is refused", "GraphQL" in reason, out)

# 10. Posting: every pull request in the milestone posts the current score, on itself and on the
# Match issue, where the gate above reads it.
def post_routes(milestone=True, issues=None, head=HEAD, comment_rc=0):
    view = {"number": 12, "url": "https://github.com/%s/pull/12" % REPO, "headRefOid": head,
            "milestone": {"number": 3, "title": "Agent capacity"} if milestone else None}
    r = [{"args": ["pr", "view", "12", "--repo", REPO, "--json", "number,url,headRefOid,milestone"], "out": view},
         {"args": ["api", "repos/%s/issues?milestone=3&state=all&per_page=100" % REPO, "--paginate", "--slurp"],
          "out": [issues if issues is not None else [PLAIN_ISSUE, MATCH_ISSUE]]},
         {"args": ["pr", "comment"], "out": "", "rc": comment_rc, "err": "HTTP 422: could not comment"},
         {"args": ["issue", "comment"], "out": ""}]
    with open(os.path.join(FAKE, "routes.json"), "w") as fh:
        json.dump(r, fh)
    open(os.path.join(FAKE, "calls.log"), "w").close()


def post():
    proc = subprocess.run([sys.executable, SCORE, "post", os.path.join(cap, "score.json"), "--repo", REPO, "--pr", "12"],
                          capture_output=True, text=True, env=ENV)
    return proc.returncode, proc.stdout + proc.stderr


with open(os.path.join(cap, "score.json"), "rb") as fh:
    score_file_before = fh.read()
post_routes()
rc, out = post()
posted = {c["args"][0]: c for c in calls() if c["args"][:2] in (["pr", "comment"], ["issue", "comment"])}
check("post puts the score on the pull request and on the Match issue", rc == 0 and set(posted) == {"pr", "issue"}, out)
check("on the Match issue by its number", "issue" in posted and posted["issue"]["args"][2] == "9", posted)
body = posted.get("issue", {}).get("bodyFile", "")
check("control: the score file on disk names the design by its place on this Mac",
      os.path.isabs(MATCHED["designFile"]) and MATCHED["designFile"] != DESIGN, MATCHED["designFile"])
check("the comment carries the score file the gate reads back, unchanged but for the design's own path",
      sg.read_score_comment(body) == dict(MATCHED, designFile=DESIGN), body[:300])
check("the comment names the design by its path inside the repository (claude-config#5734)",
      (sg.read_score_comment(body) or {}).get("designFile") == DESIGN, body[-400:])
for where in ("issue", "pr"):
    said = posted.get(where, {}).get("bodyFile", "")
    check("the comment on the %s nowhere holds the folder the checkout is in" % where,
          bool(said) and not [d for d in (work, T, os.path.realpath(T)) if d in said], said[-400:])
with open(os.path.join(cap, "score.json"), "rb") as fh:
    check("posting leaves the score file on disk as it was", fh.read() == score_file_before)
check("and the score as printed, both halves", "decisions  1 of 1 met (100%)" in body and "pictures" in body, body[:600])
post_routes(milestone=False)
rc, out = post()
check("a pull request in no milestone gets the score, and says the gate cannot read it there",
      rc == 1 and "NO MATCH ISSUE" in out and any(c["args"][:2] == ["pr", "comment"] for c in calls()), out)
post_routes(issues=[PLAIN_ISSUE])
rc, out = post()
check("a milestone with no Match issue for this design is said, exit 1", rc == 1 and "NO MATCH ISSUE" in out, out)
post_routes(head="4" * 40)
rc, out = post()
posted = [c for c in calls() if c["args"][:2] == ["pr", "comment"]]
check("a score measured on another commit says so in the comment and on screen",
      rc == 0 and "not this pull request's head" in out and posted and "not this pull request's head" in posted[0].get("bodyFile", ""), out)
post_routes(comment_rc=1)
rc, out = post()
check("a comment GitHub refuses is reported, exit 2", rc == 2 and "422" in out, out)
with open(os.path.join(T, "forged.json"), "w") as fh:
    json.dump(dict(MATCHED, verdict="not-matched"), fh)
post_routes()
proc = subprocess.run([sys.executable, SCORE, "post", os.path.join(T, "forged.json"), "--repo", REPO, "--pr", "12"],
                      capture_output=True, text=True, env=ENV)
check("a score file that contradicts itself is never posted", proc.returncode == 2 and calls() == [], proc.stdout)
proc = subprocess.run([sys.executable, SCORE, "post", os.path.join(cap, "score.json")], capture_output=True, text=True, env=ENV)
check("post without --repo and --pr prints the usage, exit 2", proc.returncode == 2 and "usage" in proc.stdout.lower(), proc.stdout)

ACCOUNT = "patricia-example"
USERS_ROOT = "/" + "Users"
HOME_ROOT = "/" + "home"
NOBODY = "%s/%s" % (USERS_ROOT, "nobody-at-all")


def post_score(score, name, env=None):
    path = os.path.join(T, name)
    with open(path, "w") as fh:
        json.dump(score, fh)
    post_routes()
    proc = subprocess.run([sys.executable, SCORE, "post", path, "--repo", REPO, "--pr", "12"],
                          capture_output=True, text=True, env=env or ENV)
    return proc.returncode, proc.stdout + proc.stderr


def in_a_sentence(s):
    s["decisions"]["rows"][0]["detail"] = "the heading is drawn by /Users/%s/app/src/page.tsx, line 4" % ACCOUNT


def in_a_note(s):
    s["notes"] = ["checks ran", "the pictures are kept in ~/Apps/app/out"]


def as_a_file_address(s):
    s["build"] = "file:///Users/%s/app/out/index.html" % ACCOUNT


def as_a_key(s):
    s["pictures"]["frames"][0]["/private/tmp/%s/f1.png" % ACCOUNT] = 1


def in_the_files_read(s):
    s["reads"] = [DESIGN, "/Users/%s/app/src/page.tsx" % ACCOUNT]


HELD_ON_THIS_MAC = [
    ("a path inside a longer sentence, three levels down", in_a_sentence, "decisions.rows[0].detail", "root of a disk"),
    ("a path in a home folder", in_a_note, "notes[1]", "home folder"),
    ("a file address", as_a_file_address, "build", "file:"),
    ("a path that is a key", as_a_key, "a key of pictures.frames[0]", "root of a disk"),
    ("a path in the list of files read", in_the_files_read, "reads[1]", "root of a disk"),
]
for name, change, field, kind in HELD_ON_THIS_MAC:
    s = variant()
    change(s)
    check("control: the score holding %s holds together" % name, __import__("design_score").verify_score(s)[1] == [])
    rc, out = post_score(s, "held.json")
    check("a score holding %s is not posted, and GitHub is not asked a thing" % name,
          rc == 2 and "nothing posted" in out and calls() == [], out + json.dumps(calls()))
    check("and the refusal of %s names the field (%s) and what it holds" % (name, field), field in out and kind in out, out)
    check("and never prints the value of %s, so the account name stays off the screen" % name,
          ACCOUNT not in out and "~/Apps" not in out, out)
    check("and says what to do about %s" % name, "score again" in out, out)

loose = os.path.join(T, "loose")
loose_cap = os.path.join(T, "loose-capture")
os.makedirs(loose)
shutil.copytree(cap, loose_cap)
os.unlink(os.path.join(loose_cap, "score.json"))
with open(os.path.join(loose, "capacity.html"), "wb") as fh:
    fh.write(design_html)
with open(os.path.join(loose_cap, "capture.json")) as fh:
    loose_capture = json.load(fh)
loose_capture["designFile"] = os.path.join(loose, "capacity.html")
with open(os.path.join(loose_cap, "capture.json"), "w") as fh:
    json.dump(loose_capture, fh)
proc = subprocess.run([sys.executable, SCORE, "score", loose_cap], capture_output=True, text=True)
with open(os.path.join(loose_cap, "score.json")) as fh:
    LOOSE = json.load(fh)
check("control: a design kept outside any repository scores, and is named by its place on this Mac",
      proc.returncode == 0 and os.path.isabs(LOOSE["design"]), proc.stdout + proc.stderr + str(LOOSE.get("design")))
rc, out = post_score(LOOSE, "loose.json")
check("a score of a design that is in no repository is not posted", rc == 2 and "nothing posted" in out and calls() == [], out)
check("and the refusal says so and what to do: commit the design to the app's repository and score again",
      "in no git repository" in out and "commit" in out and "score again" in out, out)
check("and never prints where the design is", loose not in out and os.path.realpath(loose) not in out, out)

unread_cap = os.path.join(T, "unread-capture")
shutil.copytree(loose_cap, unread_cap)
os.unlink(os.path.join(unread_cap, "score.json"))
unread_design = os.path.join(work, "docs", "design", "no-blocks.html")
with open(unread_design, "w") as fh:
    fh.write("<!doctype html><html><body>no blocks</body></html>\n")
with open(os.path.join(unread_cap, "capture.json"), "w") as fh:
    json.dump(dict(loose_capture, designFile=unread_design), fh)
proc = subprocess.run([sys.executable, SCORE, "score", unread_cap], capture_output=True, text=True)
with open(os.path.join(unread_cap, "score.json")) as fh:
    UNREAD = json.load(fh)
check("control: a design the score could not read leaves a score that names its file and no path inside the repository",
      proc.returncode == 2 and UNREAD["design"] is None and os.path.isabs(UNREAD["designFile"]), proc.stdout + str(UNREAD))
rc, out = post_score(UNREAD, "unread.json")
check("a score that read no design is not posted", rc == 2 and "nothing posted" in out and calls() == [], out)
check("and the refusal says the score read no design, never that the design is in no repository, and what to do",
      "read no design" in out and "in no git repository" not in out and "score again" in out, out)
check("and never prints where that design is", work not in out and os.path.realpath(work) not in out, out)
no_cap = os.path.join(work, "no-capture-read")
os.makedirs(no_cap)
with open(os.path.join(no_cap, "capture.json"), "w") as fh:
    fh.write("{ not json")
proc = subprocess.run([sys.executable, SCORE, "score", no_cap], capture_output=True, text=True)
with open(os.path.join(no_cap, "score.json")) as fh:
    NO_CAPTURE = json.load(fh)
check("control: a capture that could not be read leaves a score with no design, no design file and no place on this Mac",
      proc.returncode == 2 and NO_CAPTURE["design"] is None and NO_CAPTURE["designFile"] is None
      and work not in json.dumps(NO_CAPTURE) and os.path.realpath(work) not in json.dumps(NO_CAPTURE),
      proc.stdout + str(NO_CAPTURE))
rc, out = post_score(NO_CAPTURE, "no-capture.json")
check("a score that read no capture, so no design, is not posted either",
      rc == 2 and "nothing posted" in out and calls() == [], out)
check("and the refusal says the score read no design and what to do", "read no design" in out and "score again" in out, out)
for name, score in [("no design file named", variant(design=None, designFile=None)),
                    ("an empty design", variant(design="", designFile=None))]:
    try:
        sg.posted_score(score, home=NOBODY, exists=lambda path: False)
        refused = ""
    except sg.Unpostable as err:
        refused = str(err)
    check("a score with %s is refused as one that read no design" % name, "read no design" in refused, refused)

UNMEASURED = os.path.join(T, "unmeasured")
os.makedirs(os.path.join(UNMEASURED, "docs", "design"))
subprocess.run(["git", "init", "-q", UNMEASURED], check=True)
os.symlink(UNMEASURED, os.path.join(T, "unmeasured-link"))
FRAMES_END = b'"width": 4}]}'
check("control: the fixture's design holds the frames block these rows change", design_html.count(FRAMES_END) == 1)
DESIGNS = {
    DESIGN: design_html,
    "docs/design/terminal.html": design_html.replace(FRAMES_END, FRAMES_END[:-1] + b', "kind": "terminal"}'),
    "docs/design/exception.html": design_html + b'<script type="application/json" id="design-exceptions">'
                                                b'{"exceptions": [{"id": "X1", "decision": "D1"}]}</script>\n',
}
for name, held in DESIGNS.items():
    with open(os.path.join(UNMEASURED, name), "wb") as fh:
        fh.write(held)


def picture_gone(c, folder):
    os.unlink(os.path.join(folder, "f1-built.png"))


def picture_gone_by_full_path(c, folder):
    picture_gone(c, folder)
    c["frames"][0]["builtImage"] = os.path.join(folder, "f1-built.png")


def picture_outside(c, folder):
    c["frames"][0]["designImage"] = os.path.join(T, "elsewhere", "f1-design.png")


def on_the_frame(**changes):
    return lambda c, folder: c["frames"][0].update(changes)


def of_design(name):
    return lambda c, folder: c.__setitem__("designFile", os.path.join(folder, "..", "..", name))


UNMEASURED_KINDS = [
    ("built-picture-gone", picture_gone, "frame f1: {}/f1-built.png: could not be read"),
    ("built-picture-gone-full-path", picture_gone_by_full_path, "frame f1: {}/f1-built.png: could not be read"),
    ("design-picture-outside", picture_outside, "frame f1: f1-design.png: could not be read"),
    ("picture-is-text", on_the_frame(builtImage="capture.json"), "frame f1: {}/capture.json: is not a PNG file"),
    ("no-picture-named", on_the_frame(builtImage=None), "frame f1 names no builtImage"),
    ("frame-not-captured", lambda c, folder: c.__setitem__("frames", []), "the design's frame f1 has no picture"),
    ("no-frames-list", lambda c, folder: c.__setitem__("frames", None), "the capture has no "),
    ("build-not-drawn", on_the_frame(builtError="net::ERR_CONNECTION_REFUSED at http://127.0.0.1:3000/admin/capacity"),
     "the build could not be drawn (net::ERR_CONNECTION_REFUSED at http://127.0.0.1:3000/admin/capacity)"),
    ("design-not-whole", on_the_frame(designError="the builder threw: no partner list"), "is not drawn whole"),
    ("check-threw", on_the_frame(checks=[{"id": "D1", "ok": False, "detail": "no heading", "threw": True}]),
     "the check for D1 threw (no heading)"),
    ("checks-not-loaded", on_the_frame(checks=[{"id": "checks", "ok": False, "detail": "refused", "threw": True}]),
     "nothing was checked on the built side: refused"),
    ("design-fails-its-check", on_the_frame(designChecks=[{"id": "D1", "ok": False, "detail": "no heading"}]),
     "the design fails its own check for D1"),
    ("terminal-design", of_design("docs/design/terminal.html"), "the picture half of a terminal design is unmeasured"),
    ("malformed-exception", of_design("docs/design/exception.html"), "exception X1 has no words"),
]
for way, top in [("its plain path", "unmeasured"), ("a symlink", "unmeasured-link")]:
    for name, change, reason in UNMEASURED_KINDS:
        inside = "captures/%s-%s" % (top, name)
        folder = os.path.join(T, top, inside)
        shutil.copytree(cap, folder)
        os.unlink(os.path.join(folder, "score.json"))
        with open(os.path.join(folder, "capture.json")) as fh:
            changed = dict(json.load(fh), designFile=os.path.join(T, top, DESIGN))
        change(changed, folder)
        with open(os.path.join(folder, "capture.json"), "w") as fh:
            json.dump(changed, fh)
        scored = subprocess.run([sys.executable, SCORE, "score", folder], capture_output=True, text=True)
        post_routes()
        proc = subprocess.run([sys.executable, SCORE, "post", os.path.join(folder, "score.json"), "--repo", REPO, "--pr", "12"],
                              capture_output=True, text=True, env=ENV)
        bodies = [c.get("bodyFile", "") for c in calls() if c["args"][:2] == ["pr", "comment"]]
        body = (bodies or [""])[0]
        check("an unmeasured score (%s) from a checkout reached by %s is posted" % (name, way),
              scored.returncode == 2 and len(bodies) == 1 and proc.returncode in (0, 1), scored.stdout + proc.stdout)
        check("and its comment (%s, %s) says why it is unmeasured" % (name, way),
              "NO SCORE: " in body and reason.format(inside) in body, scored.stdout + proc.stdout)
        check("and its comment (%s, %s) holds no path of this Mac" % (name, way),
              bool(body) and not [d for d in (T, os.path.realpath(T)) if d in body], scored.stdout + proc.stdout)

routed = variant(build="/reports")
routed["decisions"]["rows"][0]["detail"] = ("the link goes to /reports/weekly, as docs/design/capacity.html draws it; "
                                            "see https://example.com%s/team/a and http://127.0.0.1:3000%s/list"
                                            % (HOME_ROOT, USERS_ROOT))
rc, out = post_score(routed, "routed.json")
check("a route of the app, a path inside the repository and a web address are posted as they are",
      rc == 0 and any(c["args"][:2] == ["pr", "comment"] for c in calls()), out)
routed["decisions"]["rows"][0]["detail"] = ("the tab goes to %s/dashboard, the sign in comes back to /github/callback "
                                            "and the owner's page is /root/settings." % HOME_ROOT)
rc, out = post_score(routed, "routed.json")
check("a route of the app whose first folder is home, github or root is posted as it is",
      rc == 0 and any(c["args"][:2] == ["pr", "comment"] for c in calls()), out)
rc, out = post_score(variant(build="%s/feed.xml" % HOME_ROOT), "dotted.json")
check("a route there that holds a dot is not posted, since it cannot be told from a file on a disk",
      rc == 2 and "nothing posted" in out and "cannot be told from a file" in out and calls() == [], out)
check("and the refusal names the field and says to write the route as its whole web address",
      "build holds" in out and "whole web address" in out, out)
served = variant(build="http://127.0.0.1:5173/@fs/acct/%s/app/src/page.tsx" % ACCOUNT)
rc, out = post_score(served, "served.json")
check("control: a web address that holds some other folder is posted", rc == 0, out)
rc, out = post_score(served, "served.json", env=dict(ENV, HOME="/acct/%s" % ACCOUNT))
check("a web address that holds this Mac's own home folder is not posted",
      rc == 2 and "nothing posted" in out and "build" in out and "home folder" in out and calls() == [], out)
check("and the account name stays off the screen there too", ACCOUNT not in out, out)

NOWHERE = {"home": NOBODY, "exists": lambda path: False}
MEASURED_IN_REAL_SCORES = [
    "OvationTests/CancelAndRedraftTests.swift (r3aprioryearInvoiceIsRefused, r4apaidInvoiceIsRefused) for the sentences",
    "docs/design/invoice.html draws the Edit menu with Edit and resend for a sent invoice; #951's hosted test presses it twice",
    "docs/design/review-send.html, the settled send and its progress",
    "picker in session https://claude.ai/code/session_01Evy514JudCXNSG2wfzH8yd, answering: the design says",
    "docs/design/settled/client-history.html",
    "f1-diff.png",
    "InvoiceScreenView of a sent invoice still owed, under InvoiceScreenView.askingSheet",
]
NOT_A_PLACE_ON_A_MAC = MEASURED_IN_REAL_SCORES + [
    "/reports", "/home", "the link goes to /reports/weekly", "/admin/capacity", "/api/v1/users/42",
    "http://127.0.0.1:3000/admin/capacity", "http://127.0.0.1:3000%s/dashboard" % HOME_ROOT,
    "https://example.com%s/list?next=%s/a" % (USERS_ROOT, HOME_ROOT), "//cdn.example.com/lib/app.js",
    "line-height 16px / 24px", "16px/24px",
    "and/or", "1/2 of the width", "</div> closes it", "@/components/ui/button", "**/*.tsx", "src%s/UserRow.tsx" % USERS_ROOT,
    "./out/f1.png", "../shared/tokens.css", "about ~5px off", "f(x)/2", "$HOME/out", "a ratio of 4:/3",
    "%s/dashboard" % HOME_ROOT, "the tab goes to %s/dashboard." % HOME_ROOT, "%s/dashboard/settings" % HOME_ROOT,
    "/github/callback", "(/github/callback/done)", "/root/settings", "/root",
]
for text in NOT_A_PLACE_ON_A_MAC:
    got = sg.path_on_a_machine(text, **NOWHERE)
    check("path_on_a_machine: %r is no place on a Mac" % text, got is None, got)
A_PLACE_ON_A_MAC = {
    "/Users/%s/app/docs/design/capacity.html" % ACCOUNT: "root of a disk",
    "the capture /private/tmp/claude-501/cap/capture.json is not JSON (line 1)": "root of a disk",
    "(/var/folders/ab/T/f1.png)": "root of a disk",
    '"%s/runner/work/app/app/docs/design/x.html"' % HOME_ROOT: "cannot be told from a file",
    "kept in %s/runner/work" % HOME_ROOT: "cannot be told from a file",
    "%s/someone/.config/app" % HOME_ROOT: "cannot be told from a file",
    "%s/feed.xml" % HOME_ROOT: "cannot be told from a file",
    "/github/workspace/src": "cannot be told from a file",
    "/github/home": "cannot be told from a file",
    "/root/.ssh/config": "cannot be told from a file",
    "/root/out/f1.png.": "cannot be told from a file",
    "%s/list" % USERS_ROOT: "root of a disk",
    "/private/reports": "root of a disk",
    "--design=/opt/app/x.html": "root of a disk",
    "wrote f1:/tmp/out/f1.png": "root of a disk",
    "/Volumes/Work/app/x.html": "root of a disk",
    "~/Apps/app/x.html": "home folder",
    "kept in ~/Apps": "home folder",
    "file:///tmp/x.html": "file:",
    "opened file:/Users/%s/x.html in the browser" % ACCOUNT: "file:",
    "FILE://localhost/x.html": "file:",
    "C:\\Users\\%s\\app\\x.html" % ACCOUNT: "drive letter",
    "drawn from D:/app/x.html": "drive letter",
    "http://127.0.0.1:5173/@fs%s/app/x.ts" % NOBODY: "home folder",
}
for text, kind in A_PLACE_ON_A_MAC.items():
    got = sg.path_on_a_machine(text, **NOWHERE)
    check("path_on_a_machine: %r is %s" % (text, kind), got is not None and kind in got, got)
asked = []
got = sg.path_on_a_machine("(drawn from /weird/place/x.html).", home=NOBODY,
                           exists=lambda path: asked.append(path) or path == "/weird/place/x.html")
check("path_on_a_machine: a path under a folder no list names is one where it is on this Mac's disk",
      got is not None and "root of a disk" in got and asked == ["/weird/place/x.html"], (got, asked))
check("path_on_a_machine: and is none where it is not there, as a route of the app is not",
      sg.path_on_a_machine("(drawn from /weird/place/x.html).", **NOWHERE) is None)
import time  # noqa: E402

def quickest(length, reads):
    best = None
    for _ in range(reads):
        began = time.perf_counter()
        found = sg.path_on_a_machine("a" * length, **NOWHERE)
        took = time.perf_counter() - began
        if found is not None:
            return None
        best = took if best is None else min(best, took)
    return best


short, long = quickest(6000, 9), quickest(120000, 3)
check("path_on_a_machine: a run of letters 20 times as long takes under 100 times as long to read, never 400 times",
      short is not None and long is not None and long < short * 100, (short, long))
check("path_on_a_machine: a web address after a long run of letters is still left alone, and a path after one still refused",
      sg.path_on_a_machine("%s http://127.0.0.1:3000%s/list" % ("a" * 50000, USERS_ROOT), **NOWHERE) is None
      and sg.path_on_a_machine("%s %s/list" % ("a.b-c+1" * 8000, USERS_ROOT), **NOWHERE) is not None)
for there in ("%s/dashboard/settings" % HOME_ROOT, "%s/dashboard" % HOME_ROOT):
    asked = []
    got = sg.path_on_a_machine("the tab goes to %s/dashboard/settings." % HOME_ROOT, home=NOBODY,
                               exists=lambda path: asked.append(path) or path == there)
    check("path_on_a_machine: a route shaped path under home is a place on a disk where %s is on this Mac's disk" % there,
          got is not None and "root of a disk" in got and there in asked, (got, asked))


def unpostable(make):
    try:
        make()
    except sg.Unpostable as err:
        return str(err)
    return ""


said = unpostable(lambda: sg.score_comment(variant(notes=["kept at /Users/%s/out" % ACCOUNT]), ["design-score: test"]))
check("score_comment itself refuses a score that holds a path, whoever calls it",
      "notes[0]" in said and ACCOUNT not in said, said)
said = unpostable(lambda: sg.score_comment(MATCHED, ["design-score: test", "  drawn from /Users/%s/out" % ACCOUNT]))
check("and a line of the score as printed that holds one", "line 2 of the score as printed" in said and ACCOUNT not in said, said)
said = unpostable(lambda: sg.score_comment(MATCHED, ["design-score: test"], "Measured in ~/Apps/app."))
check("and a note that holds one", "the note" in said and "~/Apps" not in said, said)
check("posted_score gives a copy, and leaves the score it was handed as it was",
      sg.posted_score(MATCHED)["designFile"] == DESIGN and os.path.isabs(MATCHED["designFile"]))
check("posted_score leaves a score that names no design file without one",
      "designFile" not in sg.posted_score({k: v for k, v in MATCHED.items() if k != "designFile"}))


def comment_before_5734(score, at="2026-10-19T20:00:00Z", n=1):
    c = comment(score, at, n)
    c["body"] = c["body"].replace('"designFile":%s' % json.dumps(DESIGN), '"designFile":%s' % json.dumps(score["designFile"]))
    return c


check("control: a comment as posted before claude-config#5734 carries the score file whole, its place on the Mac included",
      sg.read_score_comment(comment_before_5734(MATCHED)["body"]) == MATCHED
      and sg.read_score_comment(comment(MATCHED)["body"]) != MATCHED)
routes(comments=[comment_before_5734(MATCHED)])
rc, reason, out = gate("gh issue close 9")
check("the gate still closes a Match issue on a 100% score posted before claude-config#5734", rc == 0 and not reason, out)
routes(comments=[comment(NOT_MATCHED)])
_, reason_now, _ = gate("gh issue close 9")
routes(comments=[comment_before_5734(NOT_MATCHED)])
_, reason_before, out = gate("gh issue close 9")
check("and refuses one below 100% in the same words as for a score posted now",
      "below 100%" in reason_before and reason_before == reason_now, reason_before + "\n" + reason_now)
routes(comments=[comment_before_5734(variant(dirty=True))])
rc, reason, out = gate("gh issue close 9")
check("and still refuses one drawn with uncommitted changes", "uncommitted" in reason, out)

# 11. The gate's own failure refuses rather than allowing.
# The wrapper's seam, DESIGN_SCORE_GATE_PY, points it at a judge that dies before judging.
broken_py = os.path.join(T, "broken-gate.py")
with open(broken_py, "w") as fh:
    fh.write("import sys\nsys.stderr.write('Traceback: the judge fell over')\nsys.exit(7)\n")
ENV["DESIGN_SCORE_GATE_PY"] = broken_py
routes()
rc, reason, out = gate("gh issue close 9")
check("a judge that fails while a close is judged refuses the close, saying it could not check",
      "could not check" in reason and "exit 7" in reason, out)
rc, reason, out = gate("gh pr merge 12 --squash")
check("and refuses a merge it could not check", "could not check" in reason, out)
rc, reason, out = gate("ls -la")
check("and still lets through a command that closes nothing", not reason and rc == 0, out)
del ENV["DESIGN_SCORE_GATE_PY"]

# 12. closing_repo delegates to lib/repo_slug.py (claude-config#2096), called directly on the gate
# module: a good record gives owner/name, and a bad one becomes the gate's GitHubError, so the
# gate still refuses rather than guessing the pull request's own repository.
import importlib.util  # noqa: E402

sys.dont_write_bytecode = True   # no cache beside the hooks or their lib (#2600)
_spec = importlib.util.spec_from_file_location("design_score_gate_under_test", os.path.join(HOOKS, "design-score-gate.py"))
gate_mod = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(gate_mod)
check("closing_repo builds owner/name from a gh repository record, so the lib loader loaded repo_slug",
      gate_mod.closing_repo(closing_ref(REPO, 9), "other/repo") == REPO, gate_mod.closing_repo(closing_ref(REPO, 9), "other/repo"))
check("and uses the pull request's own repository only when the entry names none",
      gate_mod.closing_repo({"number": 9}, "other/repo") == "other/repo")
for label, bad in [("no owner login and no nameWithOwner", {"id": "R_x", "name": "widgets", "owner": {"id": "O_x"}}),
                   ("an empty record", {})]:
    try:
        got = gate_mod.closing_repo({"number": 9, "repository": bad}, "other/repo")
        check("closing_repo raises GitHubError for " + label, False, "returned %r" % (got,))
    except sg.GitHubError as err:
        check("closing_repo raises GitHubError for " + label, "without a repository this gate can read" in str(err), str(err))

# 13. A branch update that leaves the design untouched carries the newest score (claude-config#4474).
# The score was measured at SCORED; an update from main made UPDATED, a new tree in which none of the
# files the captured preview reads differs. Judged on the gate module itself with a GitHub that
# answers from memory, so no case here starts a process.
SCORED, SCORED_TREE = "5" * 40, "d" * 40
UPDATED, UPDATED_TREE = "6" * 40, "e" * 40
NEWER, NEWER_TREE = "7" * 40, "f" * 40
READS = [DESIGN, "src/app/capacity/page.tsx", "src/components/Bar.tsx", "src/styles/tokens.css"]
AT_SCORED = dict({p: "%040x" % (n + 1) for n, p in enumerate(READS)}, **{"README.md": "9" * 40})
# What the update brought: a file the preview does not read changed, and one it does not read arrived.
AT_UPDATED = dict(AT_SCORED, **{"README.md": "8" * 40, "src/other/New.tsx": "7" * 40})
WITH_READS = variant(commit=SCORED, reads=READS, capturedAt="2026-10-19T19:30:00Z")


def tree_listing(tree, blobs, truncated=False):
    """GitHub's recursive listing of a tree, in the shape `repos/<repo>/git/trees/<sha>?recursive=1`
    answers with: each entry is {path, mode, type, sha, size, url}, a folder as its own entry of type
    tree, beside "truncated"."""
    entries = [{"path": "src", "mode": "040000", "type": "tree", "sha": "c" * 40,
                "url": "https://api.github.com/repos/%s/git/trees/%s" % (REPO, "c" * 40)}]
    for path, sha in sorted(blobs.items()):
        entries.append({"path": path, "mode": "100644", "type": "blob", "sha": sha, "size": 12,
                        "url": "https://api.github.com/repos/%s/git/blobs/%s" % (REPO, sha)})
    return {"sha": tree, "url": "https://api.github.com/repos/%s/git/trees/%s" % (REPO, tree), "tree": entries,
            "truncated": truncated}


class CarryGh:
    """The few readings judge_issue makes, answered from memory, with every endpoint asked kept."""
    def __init__(self, comments, updated=None, truncated=(), unlisted=(), design=design_html, commits=None):
        self.comments, self.design, self.asked = comments, design, []
        self.commits = commits or {SCORED: SCORED_TREE, UPDATED: UPDATED_TREE, NEWER: NEWER_TREE}
        self.blobs = {SCORED_TREE: AT_SCORED, UPDATED_TREE: AT_UPDATED if updated is None else updated,
                      NEWER_TREE: AT_SCORED}
        self.truncated, self.unlisted = set(truncated), set(unlisted)

    def api(self, endpoint, repo, paginate=False):
        self.asked.append(endpoint)
        if endpoint == "repos/%s/issues/9" % REPO:
            return MATCH_ISSUE
        if endpoint.startswith("repos/%s/issues/9/comments" % REPO):
            return self.comments
        if endpoint.startswith("repos/%s/commits/" % REPO):
            sha = endpoint.rsplit("/", 1)[1]
            if sha not in self.commits:
                raise sg.GitHubError("gh: No commit found for SHA: %s (HTTP 422)" % sha, status=422)
            return {"sha": sha, "commit": {"tree": {"sha": self.commits[sha]}}}
        if endpoint.startswith("repos/%s/git/trees/" % REPO) and endpoint.endswith("?recursive=1"):
            tree = endpoint.rsplit("/", 1)[1].split("?")[0]
            if tree in self.unlisted:
                raise sg.GitHubError("gh: HTTP 502", status=502)
            return tree_listing(tree, self.blobs[tree], tree in self.truncated)
        raise sg.GitHubError("the test's GitHub has no answer for %s" % endpoint)

    def raw(self, path, repo, ref=None):
        self.asked.append("raw %s at %s" % (path, ref))
        return self.design


def judged(gh, ref=UPDATED, why="merging #12 at its head", closed_at=None):
    """(the refusal, or "" when the close is allowed; what the gate said of an allowed one; the GitHub)."""
    g = gate_mod.Gate(gh)
    try:
        g.judge_issue(REPO, 9, ref, why, closed_at=closed_at)
    except gate_mod.Refuse as r:
        return str(r), list(getattr(g, "said", [])), gh
    return "", list(getattr(g, "said", [])), gh


def listed(gh):
    return [e for e in gh.asked if "/git/trees/" in e]


check("control: the update changed the tree, in a file the preview does not read",
      SCORED_TREE != UPDATED_TREE and AT_SCORED["README.md"] != AT_UPDATED["README.md"]
      and all(AT_SCORED[p] == AT_UPDATED[p] for p in READS))
reason, said, gh = judged(CarryGh([comment(WITH_READS)]))
check("a score is carried to a later head when the update touches none of the files its preview reads",
      reason == "", reason)
check("and the gate says it was carried, from which commit and to which",
      len(said) == 1 and "carried" in said[0] and SCORED[:7] in said[0] and UPDATED[:7] in said[0], said)
check("and how many files it compared, and where the score is",
      said and "4 files" in said[0] and "issuecomment-1" in said[0], said)
check("having read each of the two trees once", len(listed(gh)) == 2 and len(set(listed(gh))) == 2, listed(gh))
reason, said, gh = judged(CarryGh([comment(WITH_READS)]), ref=SCORED)
check("a score measured on the very code being closed on is used as it is, never said to be carried",
      reason == "" and said == [], reason + str(said))
check("and no tree is listed for it", listed(gh) == [], listed(gh))

touched = dict(AT_UPDATED, **{"src/styles/tokens.css": "a" * 40})
reason, said, gh = judged(CarryGh([comment(WITH_READS)], updated=touched))
check("a score is refused when the update touches a file its preview reads",
      "no score posted on it was measured on the code" in reason and said == [], reason)
check("naming the file that differs, and that this is why it was not carried",
      "src/styles/tokens.css" in reason and "not carried" in reason and "1 of the 4 files" in reason, reason)
check("and still saying how to score the new code", "design_score.py" in reason, reason)
gone = {p: s for p, s in AT_UPDATED.items() if p != "src/components/Bar.tsx"}
reason, said, gh = judged(CarryGh([comment(WITH_READS)], updated=gone))
check("a file the preview reads that the later head no longer holds refuses, named",
      "src/components/Bar.tsx" in reason and "not carried" in reason, reason)
many = dict(AT_UPDATED, **{p: "b" * 40 for p in READS})
reason, said, gh = judged(CarryGh([comment(WITH_READS)], updated=many))
check("many files that differ are counted, and only the first few named",
      "4 of the 4 files" in reason and "and 1 more" in reason, reason)

reason, said, gh = judged(CarryGh([comment(variant(commit=SCORED))]))
check("a score that recorded no list of what its preview reads is never carried",
      "no score posted on it was measured on the code" in reason and "records no list" in reason and said == [], reason)
check("and no tree is listed for it", listed(gh) == [], listed(gh))
for label, bad in [("an empty list", []), ("a list that is not a list", "src/app/page.tsx"),
                   ("a path that is not text", ["src/app/page.tsx", 7]), ("an absolute path", ["/etc/passwd"]),
                   ("a path that climbs out of the repository", ["src/../../other/file.css"]),
                   ("an empty path", ["src/app/page.tsx", ""])]:
    by_hand = comment(variant(commit=SCORED))
    by_hand["body"] = by_hand["body"].replace('"reads":null', '"reads":%s' % json.dumps(bad, separators=(",", ":")))
    check("control: a comment the post would not write, its list being %s, is still one the gate reads" % label,
          sg.read_score_comment(by_hand["body"])["reads"] == bad, by_hand["body"][-300:])
    reason, said, gh = judged(CarryGh([by_hand]))
    check("a score whose list of what its preview reads is %s is never carried" % label,
          "no score posted on it was measured on the code" in reason and said == [] and listed(gh) == [], reason)

older = comment(WITH_READS, "2026-10-19T19:00:00Z", 1)
reason, said, gh = judged(CarryGh([older, comment(variant(commit=NEWER), "2026-10-19T21:00:00Z", 2)]))
check("a score older than the newest is never carried past a newer one",
      "no score posted on it was measured on the code" in reason and said == [], reason + str(said))
check("the refusal being about the newest, which recorded no list", NEWER[:7] in reason and "records no list" in reason, reason)
below = dict(NOT_MATCHED, commit=NEWER, reads=READS, capturedAt="2026-10-19T20:30:00Z")
reason, said, gh = judged(CarryGh([older, comment(below, "2026-10-19T21:00:00Z", 2)]))
check("the newest score carried is the one that decides, never an older matched one",
      "below 100%" in reason and said == [], reason + str(said))
check("and the refusal says the score was carried, and from which commit",
      "carried" in reason and NEWER[:7] in reason, reason)

# Newest is never simply posted last: two runs can finish out of order, and the older commit's score
# is then the later comment. Neither is carried then, since which clock to believe cannot be told.
measured_first = comment(dict(WITH_READS, capturedAt="2026-10-19T10:00:00Z"), "2026-10-19T21:00:00Z", 1)
measured_last = comment(dict(below, capturedAt="2026-10-19T11:00:00Z"), "2026-10-19T20:00:00Z", 2)
reason, said, gh = judged(CarryGh([measured_last, measured_first]))
check("a score measured earlier and posted later is never carried past the one measured after it",
      "posted after it" in reason and NEWER[:7] in reason and said == [], reason + str(said))
same_second = dict(below, capturedAt=WITH_READS["capturedAt"])
for label, order in [("first", [comment(WITH_READS, n=1), comment(same_second, n=2)]),
                     ("last", [comment(same_second, n=2), comment(WITH_READS, n=1)])]:
    reason, said, gh = judged(CarryGh(order))
    check("of two scores measured and posted in the same second the later comment is the newest, listed %s or not"
          % label, "below 100%" in reason and said == [], reason + str(said))
at_scored_below = dict(NOT_MATCHED, commit=SCORED, capturedAt="2026-10-19T12:00:00Z")
at_scored_matched = variant(commit=SCORED, capturedAt="2026-10-19T11:00:00Z")
reason, said, gh = judged(CarryGh([comment(at_scored_below, "2026-10-19T19:00:00Z", 1),
                                   comment(at_scored_matched, "2026-10-19T21:00:00Z", 2)]), ref=SCORED)
check("of two scores for the very code being closed on, the one measured last decides, whenever it was posted",
      "below 100%" in reason, reason)
reason, said, gh = judged(CarryGh([comment(variant(commit=SCORED, reads=READS))]))
check("a score that records no time it was measured is never carried, since where it falls among the others cannot be told",
      "no score posted on it was measured on the code" in reason and "records no time" in reason and said == [], reason)
for label, bad in [("not text", 7), ("not a time", "yesterday"), ("a time in another form", "2026-10-19 19:30:00")]:
    reason, said, gh = judged(CarryGh([comment(variant(commit=SCORED, reads=READS, capturedAt=bad))]))
    check("a score whose time measured is %s is never carried" % label,
          "records no time" in reason and said == [], reason)

# A score is measured before it is posted, so a time measured later than GitHub's time for the comment
# came from a clock running ahead, and trusting it would rank that score newest for as long as the
# skew lasts.
ahead = comment(dict(WITH_READS, capturedAt="2026-10-20T09:00:00Z"), "2026-10-19T19:00:00Z", 1)
reason, said, gh = judged(CarryGh([ahead, comment(below, "2026-10-19T21:00:00Z", 2)]))
check("a score stamped by a clock running ahead is never carried past a later score that failed",
      "below 100%" in reason and NEWER[:7] in reason and said == [], reason + str(said))
reason, said, gh = judged(CarryGh([ahead]))
check("a score measured later than it was posted is never carried, and the refusal says the clock was ahead",
      "no score posted on it was measured on the code" in reason and "later than" in reason
      and "posted" in reason and said == [], reason)
for label, at, carried in [("two minutes after", "2026-10-19T19:02:00Z", True),
                           ("two minutes and a second after", "2026-10-19T19:02:01Z", False)]:
    reason, said, gh = judged(CarryGh([comment(dict(WITH_READS, capturedAt=at), "2026-10-19T19:00:00Z", 1)]))
    check("a score measured %s it was posted is %s" % (label, "carried" if carried else "never carried"),
          (said != [] and reason == "") if carried else ("later than" in reason and said == []), reason + str(said))
reason, said, gh = judged(CarryGh([dict(comment(WITH_READS), created_at=None)]))
check("a score on a comment GitHub gave no time posted for is never carried, since its time measured cannot be checked",
      "no score posted on it was measured on the code" in reason and "time it was posted" in reason
      and said == [], reason)
reason, said, gh = judged(CarryGh([comment(dict(WITH_READS, capturedAt="2026-02-30T19:00:00Z"))]))
check("a score whose time measured has the adapters' form but is no date is never carried",
      "records no time" in reason and said == [], reason)

# A clock running behind stamps a later score as earlier, and no bound against its own time posted
# can see that. So where the time measured and GitHub's time posted put two scores in opposite
# orders, which was measured last cannot be told, and the newest by time measured is not carried.
passed_first = comment(dict(WITH_READS, capturedAt="2026-10-19T19:30:00Z"), "2026-10-19T19:31:00Z", 1)
behind_failed = comment(dict(below, capturedAt="2026-10-19T18:00:00Z"), "2026-10-19T21:00:00Z", 2)
reason, said, gh = judged(CarryGh([passed_first, behind_failed]))
check("a matched score is never carried past a later failed score whose clock ran behind",
      "no score posted on it was measured on the code" in reason and said == [], reason + str(said))
check("and the refusal says the times measured and the times posted disagree, naming the other score",
      "posted after it" in reason and "issuecomment-2" in reason, reason)
late_post = comment(dict(WITH_READS, capturedAt="2026-10-19T19:30:00Z"), "2026-10-19T23:00:00Z", 1)
measured_after = comment(dict(WITH_READS, commit=NEWER, capturedAt="2026-10-19T19:40:00Z"), "2026-10-19T19:41:00Z", 2)
reason, said, gh = judged(CarryGh([late_post, measured_after]))
check("the cost: a score posted late, though measured first, stops the one measured after it from being carried",
      "posted after it" in reason and "issuecomment-1" in reason and said == [], reason + str(said))
reason, said, gh = judged(CarryGh([comment(dict(WITH_READS, capturedAt="2026-10-19T19:00:00Z"), "2026-10-19T19:01:00Z", 1),
                                   comment(dict(WITH_READS, commit=NEWER, capturedAt="2026-10-19T19:40:00Z"),
                                           "2026-10-19T19:41:00Z", 2)]))
check("control: two scores whose times measured and posted agree carry the newest",
      reason == "" and said != [] and NEWER[:7] in said[0], reason + str(said))

# A close already made is judged on the scores posted by the time GitHub gives for it. The matched
# score was posted at 19:31 and the failed one, for newer code, at 20:31.
at_the_close = [comment(WITH_READS, "2026-10-19T19:31:00Z", 1),
                comment(dict(below, capturedAt="2026-10-19T20:30:00Z"), "2026-10-19T20:31:00Z", 2)]
reason, said, gh = judged(CarryGh(at_the_close))
check("control: at a close, a failed score for newer code is the newest and decides",
      "carried" in reason and NEWER[:7] in reason and said == [], reason + str(said))
reason, said, gh = judged(CarryGh(at_the_close), closed_at="2026-10-19T20:30:59Z")
check("judging a close already made, a score posted a second after it is left out",
      reason == "" and said != [] and SCORED[:7] in said[0], reason + str(said))
reason, said, gh = judged(CarryGh(at_the_close), closed_at="2026-10-19T20:31:00Z")
check("and one posted in the very second of the close still decides",
      "carried" in reason and NEWER[:7] in reason and said == [], reason + str(said))
untimed = [dict(at_the_close[0], created_at=None)]
reason, said, gh = judged(CarryGh(untimed), closed_at="2026-10-19T19:00:00Z")
check("and one GitHub gave no time posted for is not shown to be after the close, so it is judged as at a close",
      (reason, said) == judged(CarryGh(untimed))[:2] and "no time it was posted" in reason, reason + str(said))
reason, said, gh = judged(CarryGh(at_the_close), ref=NEWER, closed_at="2026-10-19T20:00:00Z")
check("and a score posted after the close does not decide, though measured on the very code closed on",
      reason == "" and said != [] and SCORED[:7] in said[0] and NEWER[:7] in said[0], reason + str(said))
reason, said, gh = judged(CarryGh(at_the_close), ref=NEWER, closed_at="2026-10-19T19:00:00Z")
check("a close made before any score was posted is unmeasured, whatever was posted since",
      "no design match score posted on it when it was closed" in reason and said == [], reason + str(said))
check("and the refusal counts the scores posted since that were not read, and says closing it again reads them",
      "2 design match scores posted after it was closed were not read" in reason and "Closing it again" in reason, reason)
unreadable = dict(comment(WITH_READS, "2026-10-19T20:31:00Z", 3), body=sg.SCORE_MARK + "\nno score file here")
reason, said, gh = judged(CarryGh([at_the_close[0], unreadable]), closed_at="2026-10-19T20:00:00Z")
check("a score comment that cannot be read, posted after the close, is left out like any other posted since",
      reason == "" and said != [] and SCORED[:7] in said[0], reason + str(said))
reason, said, gh = judged(CarryGh([at_the_close[0], unreadable]))
check("control: at a close, that same comment refuses", "no score file block" in reason and said == [], reason + str(said))
for label, bad in [("empty", ""), ("not a time", "yesterday"), ("in another form", "2026-10-19T20:00:00+00:00")]:
    try:
        reason, said, gh = judged(CarryGh(at_the_close), closed_at=bad)
        check("a time of the close that is %s is GitHub unread, never a guess at which scores count" % label,
              False, reason + str(said))
    except sg.GitHubError as err:
        check("a time of the close that is %s is GitHub unread, never a guess at which scores count" % label,
              "time of the close" in str(err), str(err))

reason, said, gh = judged(CarryGh([comment(WITH_READS)], truncated=[UPDATED_TREE]))
check("a listing GitHub cut short carries nothing, and says that is why",
      "no score posted on it was measured on the code" in reason and "cut short" in reason and said == [], reason)
try:
    reason, said, gh = judged(CarryGh([comment(WITH_READS)], unlisted=[UPDATED_TREE]))
    check("a tree GitHub could not list is GitHub unread, never a score carried", False, reason + str(said))
except sg.GitHubError as err:
    check("a tree GitHub could not list is GitHub unread, never a score carried", "502" in str(err), str(err))
reason, said, gh = judged(CarryGh([comment(WITH_READS)], commits={UPDATED: UPDATED_TREE}))
check("a score whose commit GitHub no longer holds is never carried",
      "no score posted on it was measured on the code" in reason and said == [] and listed(gh) == [], reason)
reason, said, gh = judged(CarryGh([comment(WITH_READS)], design=design_html + b"<!-- edited -->\n"))
check("a carried score is still held to the design file as committed at the code being closed on",
      "different" in reason and said == [], reason)
reason, said, gh = judged(CarryGh([comment(dict(WITH_READS, dirty=True))]))
check("a carried score drawn with uncommitted changes is still refused", "uncommitted" in reason and said == [], reason)

# Through the hook itself: an allowed close says the score was carried, where a session reads it.
carry_extra = [{"args": ["api", "repos/%s/git/trees/%s?recursive=1" % (REPO, SCORED_TREE)],
                "out": tree_listing(SCORED_TREE, AT_SCORED)},
               {"args": ["api", "repos/%s/git/trees/%s?recursive=1" % (REPO, TREE)],
                "out": tree_listing(TREE, AT_UPDATED)}]
routes(comments=[comment(WITH_READS)], trees={HEAD: TREE, SCORED: SCORED_TREE}, extra=carry_extra)
rc, reason, out = gate("gh issue close 9")
try:
    hook_said = json.loads(out)["hookSpecificOutput"]
except (ValueError, KeyError, TypeError):
    hook_said = {}
check("the hook lets a close on a carried score through", rc == 0 and not reason, out)
check("and hands the session the words that it was carried, and from which commit",
      "carried" in hook_said.get("additionalContext", "") and SCORED[:7] in hook_said.get("additionalContext", "")
      and "permissionDecision" not in hook_said and hook_said.get("hookEventName") == "PreToolUse", out)
carry_extra[1]["out"] = tree_listing(TREE, touched)
routes(comments=[comment(WITH_READS)], trees={HEAD: TREE, SCORED: SCORED_TREE}, extra=carry_extra)
rc, reason, out = gate("gh issue close 9")
check("and refuses the close when the update touched a file the preview reads, naming it",
      "src/styles/tokens.css" in reason and "not carried" in reason, out)

# 14. A scored commit GitHub could not be asked about is GitHub unread, never a commit it no longer
# holds (claude-config#4837). gh here stands in for subprocess.run under the real score_github.GitHub,
# so the status is read from gh's own error line. Each line is one gh 2.89 prints for `gh api`: the
# status alone where the answer carried no message, GitHub's message and then the status where it
# did, and no status where gh reached nothing (gh-allowance-fixtures/gh-2.89-no-host.stderr).
NO_ANSWER = ("error connecting to nonexistent.invalid\nlookup nonexistent.invalid: no such host\n"
             "check your internet connection or https://githubstatus.com\n")
OUTAGES = [("a 502 with no message", lambda sha: "gh: HTTP 502\n", 502),
           ("a 502 with a message", lambda sha: "gh: Server Error (HTTP 502)\n", 502),
           ("no answer from GitHub", lambda sha: NO_ANSWER, None)]
GONE = [("a 404", lambda sha: "gh: Not Found (HTTP 404)\n", 404),
        ("a 422", lambda sha: "gh: No commit found for SHA: %s (HTTP 422)\n" % sha, 422)]
NOT_HELD = "GitHub could not read the commit it was measured on"


class GhProcess:
    """subprocess.run for score_github.GitHub: `gh api` answered from a CarryGh's memory, but for the
    commits in `failing`, where gh exits 1 with those words on stderr."""
    def __init__(self, memory, failing):
        self.memory, self.failing = memory, failing

    def __call__(self, argv, capture_output=True, text=False, env=None, cwd=None, errors=None):
        args = list(argv[1:])
        if args[:1] != ["api"]:
            # `gh auth status`, asked when a 404 sends the walk to the other accounts: there are none.
            return subprocess.CompletedProcess(argv, 0, "", "")
        if "-H" in args:
            return subprocess.CompletedProcess(argv, 0, self.memory.raw(args[-1], REPO), b"")
        endpoint = args[1]
        for sha, said in self.failing.items():
            if endpoint == "repos/%s/commits/%s" % (REPO, sha):
                self.memory.asked.append(endpoint)
                return subprocess.CompletedProcess(argv, 1, b"", said.encode())
        data = self.memory.api(endpoint, REPO)
        return subprocess.CompletedProcess(argv, 0, json.dumps([data] if "--paginate" in args else data).encode(), b"")


def through_gh(comments, failing):
    memory = CarryGh(comments)
    return sg.GitHub(runner=GhProcess(memory, failing)), memory


def unread(run):
    """(what `run` returned, None), or (None, the GitHubError it raised)."""
    try:
        return run(), None
    except sg.GitHubError as err:
        return None, err


def names(err, status):
    return err is not None and (str(status) if status else "error connecting") in str(err)


for label, said, status in OUTAGES + GONE:
    gh, memory = through_gh([], {SCORED: said(SCORED)})
    got, err = unread(lambda: gh.api("repos/%s/commits/%s" % (REPO, SCORED), REPO))
    check("a read gh fails with %s is a GitHubError carrying %s" % (label, status or "no status"),
          err is not None and getattr(err, "status", "none recorded") == status,
          "%r, status %r" % (err, getattr(err, "status", "none recorded")))
fails = lambda out, err: lambda argv, **kw: subprocess.CompletedProcess(argv, 1, out, err)  # noqa: E731
got, err = unread(lambda: sg.GitHub(runner=fails(b'{"message": "No commit (HTTP 422)"}\n',
                                                 b"gh: No commit (HTTP 422) upstream (HTTP 502)\n")).api("repos/a/b", "a/b"))
check("the status is the one gh ends its line with, never one inside GitHub's message or its answer",
      getattr(err, "status", "none recorded") == 502, repr(err))
got, err = unread(lambda: sg.GitHub(runner=fails(b"gh: HTTP 502\n", b"")).api("repos/a/b", "a/b"))
check("and words on gh's standard output are GitHub's answer, which carries no status of gh's",
      err is not None and getattr(err, "status", "none recorded") is None, repr(err))

POSTED = "2026-10-19T20:00:00Z"
gh, memory = through_gh([], {})
check("control: carry() with the scored commit readable compares the files its preview reads",
      gate_mod.Gate(gh).carry(REPO, WITH_READS, UPDATED_TREE, POSTED) == (len(READS), None))
for label, said, status in OUTAGES:
    gh, memory = through_gh([], {SCORED: said(SCORED)})
    got, err = unread(lambda: gate_mod.Gate(gh).carry(REPO, WITH_READS, UPDATED_TREE, POSTED))
    check("carry(): %s for the scored commit is GitHub unread, never a commit GitHub no longer holds" % label,
          got is None and names(err, status) and listed(memory) == [], "returned %r, raised %r" % (got, err))
for label, said, status in GONE:
    gh, memory = through_gh([], {SCORED: said(SCORED)})
    got, err = unread(lambda: gate_mod.Gate(gh).carry(REPO, WITH_READS, UPDATED_TREE, POSTED))
    check("carry(): %s for the scored commit is a commit GitHub no longer holds, so nothing is carried" % label,
          got == (0, NOT_HELD) and err is None and listed(memory) == [], "returned %r, raised %r" % (got, err))

# The tree loop: an older score was measured on the very code being closed on, and a newer one names a
# commit GitHub fails to read, which may have been measured on that same code and found it wanting.
on_this_code = comment(variant(commit=UPDATED, capturedAt="2026-10-19T19:00:00Z"), "2026-10-19T19:01:00Z", 1)
newer_score = comment(variant(commit=NEWER, capturedAt="2026-10-19T19:40:00Z"), "2026-10-19T19:41:00Z", 2)
got, err = unread(lambda: judged(through_gh([on_this_code, newer_score], {})[0]))
check("control: with every scored commit readable, the score measured on the code being closed on is read",
      err is None and got[:2] == ("", []), "returned %r, raised %r" % (got and got[:2], err))
for label, said, status in OUTAGES:
    got, err = unread(lambda: judged(through_gh([on_this_code, newer_score], {NEWER: said(NEWER)})[0]))
    check("the tree loop: %s for a scored commit is GitHub unread, never a score passed over" % label,
          got is None and names(err, status), "returned %r, raised %r" % (got and got[:2], err))
for label, said, status in GONE:
    got, err = unread(lambda: judged(through_gh([on_this_code, newer_score], {NEWER: said(NEWER)})[0]))
    check("the tree loop: %s for a scored commit passes over that score, as a commit GitHub no longer holds" % label,
          err is None and got[:2] == ("", []), "returned %r, raised %r" % (got and got[:2], err))

# The one score posted names a commit GitHub fails to read: the shape the daily reopen check meets.
for label, said, status in OUTAGES:
    got, err = unread(lambda: judged(through_gh([comment(WITH_READS)], {SCORED: said(SCORED)})[0]))
    check("a close whose one score names a commit gh fails on with %s is GitHub unread, never refused as unmeasured" % label,
          got is None and names(err, status), "returned %r, raised %r" % (got and got[:2], err))
for label, said, status in GONE:
    got, err = unread(lambda: judged(through_gh([comment(WITH_READS)], {SCORED: said(SCORED)})[0]))
    check("a close whose one score names a commit GitHub answers %s for is refused as unmeasured on that code" % label,
          err is None and "no score posted on it was measured on the code" in got[0] and NOT_HELD in got[0]
          and got[1] == [], "returned %r, raised %r" % (got and got[:2], err))

# Through the hook itself, with gh a process: the same two scores, the newer one's commit failing.
at_head = comment(variant(capturedAt="2026-10-19T19:00:00Z"), "2026-10-19T19:01:00Z", 1)
newer_route = {"args": ["api", "repos/%s/commits/%s" % (REPO, NEWER)], "rc": 1, "err": "gh: HTTP 502"}
routes(comments=[at_head, newer_score], extra=[newer_route])
rc, reason, out = gate("gh issue close 9")
check("the hook refuses a close while GitHub answers 502 for a scored commit, as GitHub it could not read",
      "GitHub could not be read" in reason and "HTTP 502" in reason and "Nothing was closed" in reason, out)
newer_route["err"] = "gh: No commit found for SHA: %s (HTTP 422)" % NEWER
routes(comments=[at_head, newer_score], extra=[newer_route])
rc, reason, out = gate("gh issue close 9")
check("and lets it through on the score for that code when GitHub answers 422 for the newer one's commit",
      rc == 0 and not reason, out)


# Posting: the list travels in the score comment, and one too long for a GitHub comment is left out,
# said in the comment and on screen, so the score still posts and counts on the code it was measured on.
def post_score(score, name):
    path = os.path.join(T, name)
    with open(path, "w") as fh:
        json.dump(score, fh)
    post_routes()
    proc = subprocess.run([sys.executable, SCORE, "post", path, "--repo", REPO, "--pr", "12"],
                          capture_output=True, text=True, env=ENV)
    bodies = [c.get("bodyFile", "") for c in calls() if c["args"][:2] == ["issue", "comment"]]
    return proc.returncode, proc.stdout, (bodies or [""])[0]


rc, out, body = post_score(variant(reads=READS), "listed.json")
check("a posted score carries its list of what the preview reads", rc == 0
      and (sg.read_score_comment(body) or {}).get("reads") == READS and "left out" not in body, out)
LONG_READS = ["src/components/deep/folder/Component%04d.tsx" % n for n in range(2000)]
rc, out, body = post_score(variant(reads=LONG_READS), "long.json")
check("control: that list alone is longer than a GitHub comment may be", len(json.dumps(LONG_READS)) > 65536)
check("a list too long for one GitHub comment is left out of the posted score, which still posts",
      rc == 0 and 0 < len(body.encode("utf-8")) <= 65536
      and (sg.read_score_comment(body) or {"reads": 1}).get("reads") is None, out + str(len(body)))
check("and the comment and the screen both say it was left out, so this score is not carried",
      "left out" in body and "2000 files" in body and "left out" in out, out)
# A file name that is not valid UTF-8 reaches the list as a lone surrogate. The comment carries the list
# as escaped JSON, so the surrogate never reaches the size count, and the post goes through.
rc, out, body = post_score(variant(reads=["src/styles/caf\udcff.css"]), "not-utf8.json")
check("a list holding a file name that is not valid UTF-8 is still measured and the score posts",
      rc == 0 and "Traceback" not in out and body != "", out)

# The close gate and `design_score.py post` are what a merge waits on, the very thing the allowance
# floor keeps room for (#4841), so under the floor they read and write as ever.
ENV["GHA_FAKE_ALLOWANCE"] = "graphql 100"
pr_routes(PR_HEAD, "c" * 40)
rc, reason, out = gate("gh pr merge 12 --squash")
check("under the allowance floor a merge closing the Match issue at 100% is judged and let through",
      rc == 0 and not reason and len(calls()) > 1, out + str(calls()))
routes()
rc, reason, out = gate("gh issue close 9")
check("and so is a close of the Match issue", rc == 0 and not reason and len(calls()) > 1, out + str(calls()))
post_routes()
rc, out = post()
posted = {c["args"][0] for c in calls() if c["args"][:2] in (["pr", "comment"], ["issue", "comment"])}
check("and the score still posts on the pull request and on the Match issue", rc == 0 and posted == {"pr", "issue"}, out)

# Only a reader that asks for the floor is held by it, and only its reads: a write is never a bulk read.
FLOORED = """import sys
sys.path.insert(0, sys.argv[1])
import score_github as sg
gh = sg.GitHub(floor=True)
print("first", gh.api("repos/acme/widgets/issues/9", "acme/widgets")["number"])
try:
    gh.api("repos/acme/widgets/issues/5", "acme/widgets")
    print("second read made")
except sg.GitHubError as err:
    print("held:", err)
gh.write("POST", "repos/acme/widgets/issues/9/comments", "acme/widgets", body="x")
print("write made")
"""
routes(extra=[{"args": ["api", "-X", "POST"], "out": "{}"}])
ENV["GHA_FAKE_ALLOWANCE"] = "core 100"
proc = subprocess.run([sys.executable, "-B", "-c", FLOORED, SCORE_DIR], capture_output=True, text=True, env=ENV)
del ENV["GHA_FAKE_ALLOWANCE"]
out = proc.stdout + proc.stderr
check("a reader that asks for the floor has its next read held, naming the allowance",
      "first 9" in out and "held: STOPPED FOR THE GITHUB ALLOWANCE" in out, out)
check("and its write is made all the same, the reader ending without a fault",
      "write made" in out and proc.returncode == 0, (proc.returncode, out))
check("GitHub is asked for the read that showed the floor and for the write, and nothing between",
      [c["args"][:2] for c in calls()] == [["api", "repos/%s/issues/9" % REPO], ["api", "-X"]], calls())

shutil.rmtree(T, ignore_errors=True)
print()
print("passed: %d, failed: %d" % (passed, failed))
print("SUITE-RESULT passed=%d failed=%d" % (passed, failed))
sys.exit(1 if failed else 0)
