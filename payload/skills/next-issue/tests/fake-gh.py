#!/usr/bin/env python3
"""A stand in for gh, for test-old-pull-requests.sh. It never reaches GitHub.

It answers from files in $FAKE_GH_DIR and logs every call, with the GH_TOKEN it ran under, to
$FAKE_GH_DIR/calls. The files it reads, all optional:
  accounts.json           the logins `gh auth status --json hosts` names; accounts.fail makes it fail
  prs.json                `gh pr list` with no --repo, and `gh pr view <n>` picks its row
  prs-<owner>_<name>.json the same for --repo <owner>/<name>
  <list name>.fail        that listing fails; <list name>.token holds the only GH_TOKEN it answers
  others.json             {"<n>": {...}} rows for `gh pr view <n>` of a pull request not in prs.json
  issue-<n>.json          `gh issue view <n>`; issue-<n>.fail fails it, and a number with no file
                          answers as GitHub does for a number that is no issue
  diff-<n>.patch          `gh pr diff <n>`; diff-<n>.fail fails it
  comments-<n>.json       the comments `gh pr view <n>` gives; `gh pr close --comment` adds to it
  closed-<n>              written by `gh pr close <n>`, after which the pull request reads CLOSED
  close-<n>.fail          `gh pr close <n>` fails
"""
import json
import os
import sys

D = os.environ["FAKE_GH_DIR"]
args = sys.argv[1:]
with open(os.path.join(D, "calls"), "a") as f:
    f.write(" ".join(args) + (" TOKEN=" + os.environ["GH_TOKEN"] if os.environ.get("GH_TOKEN") else "") + "\n")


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
    if os.path.exists(path(f"closed-{n}")):
        row["state"] = "CLOSED"
    row["comments"] = load(f"comments-{n}.json") if os.path.exists(path(f"comments-{n}.json")) else []
    return row


if args[:2] == ["auth", "status"]:
    if os.path.exists(path("accounts.fail")):
        die("error connecting to api.github.com")
    hosts = [{"login": l, "state": "success", "host": "github.com"} for l in load("accounts.json")]
    print(json.dumps({"hosts": {"github.com": hosts}}))
elif args[:2] == ["auth", "token"]:
    print("tok-" + opt("-u"))
elif args[:2] == ["pr", "list"]:
    rows = load(listing(opt("--repo")))
    print(json.dumps([pick(r, opt("--json")) for r in rows]))
elif args[:2] == ["pr", "view"]:
    print(json.dumps(pick(pr_row(int(args[2])), opt("--json"))))
elif args[:2] == ["pr", "diff"]:
    n = args[2]
    if os.path.exists(path(f"diff-{n}.fail")):
        die("HTTP 502: Bad Gateway")
    with open(path(f"diff-{n}.patch")) as f:
        sys.stdout.write(f.read())
elif args[:2] == ["issue", "view"]:
    n = args[2]
    if os.path.exists(path(f"issue-{n}.fail")):
        die("HTTP 502: Bad Gateway")
    if not os.path.exists(path(f"issue-{n}.json")):
        die(f"GraphQL: Could not resolve to an issue or pull request with the number of {n}. (repository.issue)")
    print(json.dumps(pick(load(f"issue-{n}.json"), opt("--json"))))
elif args[:2] == ["pr", "close"]:
    n = args[2]
    if os.path.exists(path(f"close-{n}.fail")):
        die("HTTP 502: Bad Gateway")
    text = opt("--comment")
    if text is not None:
        comments = load(f"comments-{n}.json") if os.path.exists(path(f"comments-{n}.json")) else []
        comments.append({"body": text, "author": {"login": "dan-a"}})
        with open(path(f"comments-{n}.json"), "w") as f:
            json.dump(comments, f)
    open(path(f"closed-{n}"), "w").close()
    print(f"Closed pull request #{n}")
else:
    die("fake gh: no answer for: " + " ".join(args), 9)
