#!/usr/bin/env python3
"""A stand in for gh, for test-old-pull-requests.sh. It never reaches GitHub.

It answers from files in $FAKE_GH_DIR and logs every call, with the GH_TOKEN it ran under, to
$FAKE_GH_DIR/calls. The files it reads, all optional:
  accounts.json           the logins `gh auth status --json hosts` names; accounts.fail makes it fail
  repo.txt                the repository `gh repo view` names, o/r without it; repo.fail fails it
  default.txt             the default branch `gh repo view` names, main without it; default.fail
                          fails a `gh repo view` that asks for it
  prs.json                `gh pr list` with no --repo, and `gh pr view <n>` picks its row; with
                          --head, only the rows whose headRefName it names, and heads.fail fails it
  prs-<owner>_<name>.json the same for --repo <owner>/<name>
  <list name>.fail        that listing fails; <list name>.token holds the only GH_TOKEN it answers
  others.json             {"<n>": {...}} rows for `gh pr view <n>` of a pull request not in prs.json
  issue-<n>.json          `gh issue view <n>` and `gh api repos/<owner>/<name>/issues/<n>`;
                          issue-<n>.fail fails both. A number with no file that is a pull request
                          in a listing or others.json answers as GitHub does for one: `issue view`
                          with the pull request itself, and the issues endpoint with a
                          pull_request key. Any other number is not found
  closed-<n>              a pull request that reads CLOSED whatever its listing says
  seen-<n>.json           fields `gh pr view <n>` answers in place of the listing's, as GitHub does
                          for mergeable once a listing has asked it
  replies-<n>.json        a list of such fields, one taken by each `gh pr view <n>` in turn and the
                          last kept once the list runs out, as GitHub answers while it works out
                          mergeable; a reply {"__fail": "<text>"} makes that view fail with the text
  areas-<owner>_<name>    present when that repository holds .claude/verification/areas.json, for
                          `gh api repos/<owner>/<name>/contents/.claude/verification/areas.json`;
                          without it the file is not found, and areas-<owner>_<name>.fail fails it
  drafts-<owner>_<name>   the file .claude/drafts-until-turn.json of that repository, for
                          `gh api repos/<owner>/<name>/contents/.claude/drafts-until-turn.json`
                          ({owner}/{repo} is the repository repo.txt names); without it the file is
                          not found, and drafts-<owner>_<name>.fail fails it
  slow                    seconds every call but `gh auth` waits before it answers
"""
import json
import os
import re
import subprocess
import sys
import time

# When run-all-tests.sh records the gh calls a suite makes, this records its own, as a bash
# stand-in does (payload/hooks/lib/gh-call-record.sh), before it answers anything. A recording
# that fails stops the fake, so no call goes unrecorded quietly.
_recorder = os.environ.get("BASH_ENV", "")
if os.environ.get("GH_CALL_RECORD") and not os.environ.get("GH_CALL_RECORD_SEEN") and _recorder.endswith("/gh-call-record.sh"):
    subprocess.run(["bash", _recorder, "--record-for", os.path.abspath(__file__), str(os.getppid()), "--"] + sys.argv[1:],
                   stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, check=True)

D = os.environ["FAKE_GH_DIR"]
args = sys.argv[1:]
with open(os.path.join(D, "calls"), "a") as f:
    f.write(" ".join(args) + (" TOKEN=" + os.environ["GH_TOKEN"] if os.environ.get("GH_TOKEN") else "") + "\n")

ISSUE_ENDPOINT = re.compile(r"repos/(?:[\w.-]+/[\w.-]+|\{owner\}/\{repo\})/issues/(\d+)$")
AREAS_ENDPOINT = re.compile(r"repos/([\w.-]+)/([\w.-]+)/contents/\.claude/verification/areas\.json\?ref=")
DRAFTS_ENDPOINT = re.compile(r"repos/(?:([\w.-]+)/([\w.-]+)|\{owner\}/\{repo\})/contents/\.claude/drafts-until-turn\.json$")


def path(name):
    return os.path.join(D, name)


def load(name):
    with open(path(name)) as f:
        return json.load(f)


def opt(name):
    return args[args.index(name) + 1] if name in args else None


def die(msg, code=1):
    print(msg, file=sys.stderr)
    sys.exit(code)


def pick(row, fields):
    return {k: row[k] for k in fields.split(",") if k in row}


def listing(repo):
    """The listing file for a repository, after its failure and token rules."""
    name = "prs.json" if repo is None else "prs-" + repo.replace("/", "_") + ".json"
    if os.path.exists(path(name + ".fail")):
        die("HTTP 502: Bad Gateway")
    if os.path.exists(path(name + ".token")):
        with open(path(name + ".token")) as f:
            if os.environ.get("GH_TOKEN") != f.read().strip():
                die(f"GraphQL: Could not resolve to a Repository with the name '{repo}'.")
    return name


def as_pr(n):
    """The pull request numbered n, from any listing here or others.json, or None."""
    for name in sorted(os.listdir(D)):
        if name.startswith("prs") and name.endswith(".json"):
            for r in load(name):
                if r["number"] == n:
                    return r
    if os.path.exists(path("others.json")):
        return load("others.json").get(str(n))
    return None


def pr_row(n):
    name = listing(opt("--repo"))
    rows = [r for r in load(name) if r["number"] == n] if os.path.exists(path(name)) else []
    if rows:
        row = dict(rows[0])
    elif os.path.exists(path("others.json")) and str(n) in load("others.json"):
        row = dict(load("others.json")[str(n)])
    else:
        die(f"GraphQL: Could not resolve to a PullRequest with the number of {n}.")
    row.setdefault("state", "OPEN")
    if os.path.exists(path(f"seen-{n}.json")):
        row.update(load(f"seen-{n}.json"))
    if os.path.exists(path(f"replies-{n}.json")):
        replies, taken = load(f"replies-{n}.json"), 0
        if os.path.exists(path(f"replies-{n}.taken")):
            with open(path(f"replies-{n}.taken")) as f:
                taken = int(f.read().strip() or 0)
        with open(path(f"replies-{n}.taken"), "w") as f:
            f.write(str(taken + 1))
        reply = replies[min(taken, len(replies) - 1)]
        if "__fail" in reply:
            die(reply["__fail"])
        row.update(reply)
    if os.path.exists(path(f"closed-{n}")):
        row["state"] = "CLOSED"
    return row


if args[:1] != ["auth"] and os.path.exists(path("slow")):
    with open(path("slow")) as f:
        time.sleep(float(f.read().strip()))

if args[:2] == ["auth", "status"]:
    if os.path.exists(path("accounts.fail")):
        die("error connecting to api.github.com")
    hosts = [{"login": l, "state": "success", "host": "github.com"} for l in load("accounts.json")]
    print(json.dumps({"hosts": {"github.com": hosts}}))
elif args[:2] == ["auth", "token"]:
    print("tok-" + opt("-u"))
elif args[:2] == ["repo", "view"]:
    if os.path.exists(path("repo.fail")):
        die("HTTP 502: Bad Gateway")
    name = "o/r"
    if os.path.exists(path("repo.txt")):
        with open(path("repo.txt")) as f:
            name = f.read().strip()
    if "defaultBranchRef" in (opt("--json") or "") and os.path.exists(path("default.fail")):
        die("HTTP 502: Bad Gateway")
    default = "main"
    if os.path.exists(path("default.txt")):
        with open(path("default.txt")) as f:
            default = f.read().strip()
    print(json.dumps(pick({"nameWithOwner": name, "defaultBranchRef": {"name": default}}, opt("--json"))))
elif args[:2] == ["pr", "list"]:
    rows = load(listing(opt("--repo")))
    if opt("--head") is not None:
        if os.path.exists(path("heads.fail")):
            die("HTTP 502: Bad Gateway")
        rows = [r for r in rows if r.get("headRefName") == opt("--head")]
    print(json.dumps([pick(r, opt("--json")) for r in rows]))
elif args[:2] == ["pr", "view"]:
    print(json.dumps(pick(pr_row(int(args[2])), opt("--json"))))
elif args[:2] == ["issue", "view"]:
    n = args[2]
    if os.path.exists(path(f"issue-{n}.fail")):
        die("HTTP 502: Bad Gateway")
    if os.path.exists(path(f"issue-{n}.json")):
        print(json.dumps(pick(load(f"issue-{n}.json"), opt("--json"))))
    elif as_pr(int(n)) is not None:
        print(json.dumps(pick({"number": int(n), "state": as_pr(int(n)).get("state", "OPEN"), "stateReason": "",
                               "closedByPullRequestsReferences": []}, opt("--json"))))
    else:
        die(f"GraphQL: Could not resolve to an issue or pull request with the number of {n}. (repository.issue)")
elif args[:1] == ["api"] and len(args) > 1 and ISSUE_ENDPOINT.match(args[1]):
    n = ISSUE_ENDPOINT.match(args[1]).group(1)
    if os.path.exists(path(f"issue-{n}.fail")):
        die("gh: Bad Gateway (HTTP 502)")
    if os.path.exists(path(f"issue-{n}.json")):
        issue = load(f"issue-{n}.json")
        print(json.dumps({"number": int(n), "state": issue["state"].lower(),
                          "state_reason": issue.get("stateReason", "").lower() or None}))
    elif as_pr(int(n)) is not None:
        state = "open" if as_pr(int(n)).get("state", "OPEN") == "OPEN" else "closed"
        print(json.dumps({"number": int(n), "state": state, "state_reason": None,
                          "pull_request": {"url": f"https://api.github.com/repos/o/r/pulls/{n}"}}))
    else:
        print(json.dumps({"message": "Not Found", "status": "404"}))
        die("gh: Not Found (HTTP 404)")
elif args[:1] == ["api"] and len(args) > 1 and AREAS_ENDPOINT.match(args[1]):
    name = "areas-%s_%s" % AREAS_ENDPOINT.match(args[1]).groups()
    if os.path.exists(path(name + ".fail")):
        die("gh: Bad Gateway (HTTP 502)")
    if not os.path.exists(path(name)):
        print(json.dumps({"message": "Not Found", "status": "404"}))
        die("gh: Not Found (HTTP 404)")
    print("0" * 40)
elif args[:1] == ["api"] and len(args) > 1 and DRAFTS_ENDPOINT.match(args[1]):
    owner, name = DRAFTS_ENDPOINT.match(args[1]).groups()
    if owner is None:
        owner, name = (open(path("repo.txt")).read().strip() if os.path.exists(path("repo.txt")) else "o/r").split("/")
    switch = "drafts-%s_%s" % (owner, name)
    if os.path.exists(path(switch + ".fail")):
        die("gh: Bad Gateway (HTTP 502)")
    if not os.path.exists(path(switch)):
        print(json.dumps({"message": "Not Found", "status": "404"}))
        die("gh: Not Found (HTTP 404)")
    print(open(path(switch)).read())
else:
    die("fake gh: no answer for: " + " ".join(args), 9)
