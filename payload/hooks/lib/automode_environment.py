#!/usr/bin/env python3
"""automode_environment.py: writes a Mac's repository lines in autoMode.environment from that Mac's
own project list and from GitHub, and answers check-trusted-paths.sh's questions about those lines
(claude-config#5337).

autoMode.environment in ~/.claude/settings.json is what the auto mode safety check is told about
this Mac. The sync does not carry it and the shared settings file is public, so each Mac keeps its
own, and no repository name is written in this file or its tests: every name comes from the Mac it
runs on.

    python3 automode_environment.py             read GitHub, print the diff, save nothing
    python3 automode_environment.py --yes ID    save exactly the list shown under ID
    python3 automode_environment.py --list      print the list it would write, as JSON
    python3 automode_environment.py --read      the daily read alone: keep what GitHub said

WHAT IT OWNS. "$defaults" (put first where the list lacks it), the lines labeled Repository
visibility, Default / protected branches, Source control and Trusted repos, and one line per
repository labeled "Trusted repo: <owner>/<name>". A line that is word for word a built in line
(`claude auto-mode defaults`) is dropped, since "$defaults" brings it. Every other line is kept
byte for byte.

WHAT IT READS.
  * The settings file: $CLAUDE_HOME/settings.json (AUTOMODE_ENV_SETTINGS, --settings).
  * This Mac's project list: projects.local.txt beside it (AUTOMODE_ENV_PROJECTS, --projects), read
    through lib/project-list.sh, the one reader of an entry's shape.
  * This Mac's own choices: automode-environment.local.json beside it (AUTOMODE_ENV_INPUTS,
    --inputs), a name the sync never carries. Every key is optional but the one a line needs:
        also_repositories    checkouts to give a line that are not on the project list
        leave_out            checkouts on the project list to give no line
        own_approval_bypass  "say" or "leave out": whether a line says that the account sessions
                             run as may merge a pull request without a ruleset's approval. Asked
                             for only where such a bypass exists, and never decided here. A bypass
                             that lets the account push to the branch is said whatever this is.
        account              the GitHub account this Mac's lines are written for. A read made as
                             another account is a read that could not be made.
        about, also          per checkout: the words before "Checkout", and a sentence after it
        lines                label -> a whole line this Mac words by hand, written as worded
        drop                 entries to remove, word for word
    A key it does not know is refused, so a misspelt choice is never read as no choice.
  * GitHub, through lib/gh_allowance.py: one GraphQL call for every ten repositories.

WHAT A LINE MAY CLAIM. A line says the account is held to a rule only where GitHub's answer shows
it. A list of who may bypass that GitHub did not give, and a team whose members it hides, are
written as not shown, and never as no bypass. A team it listed only some members of, and a role it
does not place the account against, name the account as one that may hold the bypass. A part of an
answer that says which rules exist and is missing (the rulesets, a ruleset's rules or the branches
it covers, a pattern that cannot be read) leaves the repository unread, and no line is built while
one is. A ruleset whose branch pattern has two readings that disagree is left off the line and
said to be one this command cannot place. Where GitHub shows the account is an admin of the
repository, the line says it can edit or delete what the repository itself sets, since a rule
nobody may bypass still holds only until an admin changes it; a ruleset set above the repository
is counted as its to change only where GitHub shows it administers the organization that set it.

WHAT A SAVE DOES. Only with --yes and the id printed under the diff, which is a hash of the list as
it is and the list shown, so a list that changed since it was shown is refused and shown again. It
keeps a copy of the settings file in the state folder and reads it back, replaces the bytes of the
one list in a new file beside the settings, and moves that over them only when the result parses
and equals the old settings in everything but that list. The newest five copies are kept.

THE STATE FOLDER is $CLAUDE_HOME/state/automode-environment (AUTOMODE_ENV_STATE_DIR, --state), on
this Mac only: reading.local.json (GitHub's answers at the last read that worked: one that
answered for at least one repository, as one account),
attempt.local.json (the last try and why it failed), asked-since (since when a read has been due
with none that worked: written when one falls due by project-list-nudge.sh, which starts the daily
read, or by a try that fails, and dropped by a read that works) and the copies.

Exit 0 shown, saved or nothing to change; 2 refused (a file that does not parse, a choice not
recorded, an id that is not the shown list's); 3 GitHub could not be read, so nothing was built.
"""

import json
import os
import re
import subprocess
import sys
import time

# Imported by a hook on every prompt, from a folder the sync mirrors.
sys.dont_write_bytecode = True

HERE = os.path.dirname(os.path.abspath(__file__))
NAME = "automode-environment"
DEFAULTS = "$defaults"
LISTS = ("environment", "allow", "soft_deny", "hard_deny")
REPO_LABEL = "Trusted repo: "
OWNED = ("Repository visibility", "Default / protected branches", "Source control", "Trusted repos")
LABEL = re.compile(r"\*\*([^*]+)\*\*")
ENTRY = re.compile(r"- `([^`]+)`:?\s*(.*)")
READ_DATE = re.compile(r"read from GitHub on \d{4}-\d{2}-\d{2}")
VISIBILITIES = ("public", "internal", "private")
INPUT_KEYS = {"also_repositories": list, "leave_out": list, "own_approval_bypass": str, "account": str,
              "about": dict, "also": dict, "lines": dict, "drop": list}
BYPASS_CHOICES = ("say", "leave out")
BATCH = 10
GH_SECONDS = 60
DAY = 86400
STALE_DAYS = 3
COPIES_KEPT = 5

ARCHIVED = "The repository is archived on GitHub, so it is read only and nothing can be pushed to it."
PUBLIC_CAUTION = ("This repository is public, so anything written to it is published: only its own work goes there, "
                  "and no work repository's name, path, code or commit id, and no business figure or customer data, "
                  "goes into its commits, issues or pull requests.")
TRUSTED_REPOS = ("**Trusted repos**: the local checkouts on the Trusted repo lines below, their git worktrees "
                 "(under each checkout's .claude/worktrees folder) and their origin remotes. Confidential material "
                 "is fine to commit to a private one unless its own line or that repository's own CLAUDE.md forbids "
                 "it, only a public one's own work goes to it, and secrets are never cleared into any of them by "
                 "visibility alone.")

OWN = ", the account sessions on this Mac run as"
# GitHub's roles on a repository, least first. A bypass given to one is read as held by it and by
# every role above it: where that is wrong, the line says the account may bypass when it may not.
ROLES = ("read", "triage", "write", "maintain", "admin")

_ACTOR = ("actor { __typename ... on Team { slug members(first: 5) { totalCount nodes { login } } }"
          " ... on User { login } ... on App { slug } }")
REPOSITORY = """%%s: repository(owner: %%s, name: %%s) {
  nameWithOwner visibility isArchived viewerPermission
  owner { __typename ... on Organization { viewerCanAdminister } }
  defaultBranchRef { name branchProtectionRule {
    requiresApprovingReviews requiredApprovingReviewCount requiresCodeOwnerReviews requiresStatusChecks
    requiredStatusCheckContexts allowsForcePushes allowsDeletions requiresLinearHistory isAdminEnforced
    bypassPullRequestAllowances(first: 10) { totalCount nodes { %(actor)s } }
    bypassForcePushAllowances(first: 10) { totalCount nodes { %(actor)s } } } }
  rulesets(first: 30, includeParents: true) { totalCount nodes { enforcement target source { __typename }
    conditions { refName { include exclude } }
    bypassActors(first: 10) { totalCount nodes { bypassMode organizationAdmin repositoryRoleName deployKey
      %(actor)s } }
    rules(first: 40) { totalCount nodes { type parameters { __typename
      ... on PullRequestParameters { requiredApprovingReviewCount requireCodeOwnerReview }
      ... on RequiredStatusChecksParameters { requiredStatusChecks { context } } } } } } } }""" % {"actor": _ACTOR}


class Refused(Exception):
    """Nothing may be built or saved, and the message says why."""


class Unread(Exception):
    """GitHub did not give an answer. Never a statement about any line."""


class NeedChoice(Exception):
    """A line needs own_approval_bypass and this Mac's file does not record it."""


# ---------------------------------------------------------------------------------------------
# Where things are, and the clock.

def claude_home():
    return os.environ.get("CLAUDE_HOME") or os.path.join(os.path.expanduser("~"), ".claude")


class Where:
    """The four places. `pointed` is for a caller judging a settings file that is not this Mac's own
    (TRUSTED_PATHS_SETTINGS_FILE): this Mac's project list, choices and state then say nothing about
    it, so each is read only where its own variable names it."""

    def __init__(self, settings=None, projects=None, inputs=None, state=None, pointed=False):
        home, env = claude_home(), os.environ.get

        def place(given, variable, default):
            return given or env(variable) or (None if pointed else os.path.join(home, *default))

        self.settings = settings or env("AUTOMODE_ENV_SETTINGS") or os.path.join(home, "settings.json")
        self.projects = place(projects, "AUTOMODE_ENV_PROJECTS", ("projects.local.txt",))
        self.inputs = place(inputs, "AUTOMODE_ENV_INPUTS", ("automode-environment.local.json",))
        self.state = place(state, "AUTOMODE_ENV_STATE_DIR", ("state", "automode-environment"))


def now():
    try:
        return int(os.environ["AUTOMODE_ENV_NOW"])
    except (KeyError, ValueError):
        return int(time.time())


def _eastern(t):
    import datetime
    try:
        import zoneinfo
        return datetime.datetime.fromtimestamp(t, zoneinfo.ZoneInfo("America/New_York")), " ET"
    except Exception:
        return datetime.datetime.fromtimestamp(t), ""


def day_of(t):
    return _eastern(t)[0].strftime("%Y-%m-%d")


def when(t):
    stamp, zone = _eastern(t)
    return "%s %d:%s%s" % (stamp.strftime("%Y-%m-%d"), (stamp.hour % 12) or 12, stamp.strftime("%M %p"), zone)


def command():
    home = os.path.expanduser("~")
    path = os.path.abspath(__file__)
    return "python3 " + ("~" + path[len(home):] if path.startswith(home + os.sep) else path)


def expand(path):
    path = path.strip()
    home = os.environ.get("HOME") or os.path.expanduser("~")
    if path == "~":
        path = home
    elif path.startswith("~/"):
        path = os.path.join(home, path[2:])
    return os.path.normpath(path)


# ---------------------------------------------------------------------------------------------
# This Mac's own files.

def read_inputs(path):
    """This Mac's choices. No file is no choice made, which is not the same as a file that cannot
    be read: that one is refused."""
    if not path or not os.path.exists(path):
        return {}
    try:
        with open(path, encoding="utf-8", errors="strict") as fh:
            data = json.load(fh)
    except (OSError, ValueError) as exc:
        raise Refused("%s could not be read as JSON (%s)" % (path, exc))
    if not isinstance(data, dict):
        raise Refused("%s does not hold a JSON object" % path)
    for key, value in data.items():
        if key not in INPUT_KEYS:
            raise Refused("%s holds a key this command does not know, %r. It knows: %s"
                          % (path, key, ", ".join(sorted(INPUT_KEYS))))
        if not isinstance(value, INPUT_KEYS[key]):
            raise Refused("%s: %s is not a %s" % (path, key, {list: "list", dict: "set of names and values", str: "text"}[INPUT_KEYS[key]]))
        items = value if isinstance(value, list) else list(value.values()) if isinstance(value, dict) else [value]
        if not all(isinstance(item, str) for item in items):
            raise Refused("%s: every value under %s must be text" % (path, key))
    choice = data.get("own_approval_bypass")
    if choice is not None and choice not in BYPASS_CHOICES:
        raise Refused('%s: own_approval_bypass is %r, and must be "say" or "leave out"' % (path, choice))
    for label, line in data.get("lines", {}).items():
        if label in OWNED or label.startswith(REPO_LABEL):
            raise Refused("%s: lines may not word %r, which is written from GitHub's answers" % (path, label))
        if label_of(line) != label:
            raise Refused("%s: the line under %r does not start with **%s**" % (path, label, label))
    return data


def project_entries(path):
    """[(path as written, the text after it)] for each entry of a project list."""
    try:
        with open(path, "rb") as fh:
            done = subprocess.run(["bash", "-c", '. "$1" && pl_entry_lines', "_", os.path.join(HERE, "project-list.sh")],
                                  stdin=fh, capture_output=True, timeout=20)
    except (OSError, subprocess.SubprocessError) as exc:
        raise Refused("%s could not be read (%s)" % (path, exc))
    if done.returncode != 0:
        raise Refused("%s could not be read (lib/project-list.sh exited %d)" % (path, done.returncode))
    out = []
    for line in done.stdout.decode("utf-8", "replace").splitlines():
        m = ENTRY.match(line)
        if m:
            out.append((m.group(1), m.group(2).strip()))
    return out


def first_sentence(text):
    m = re.search(r"[.!?](?=\s|$)", text)
    return text[: m.start()] if m else text


def sentence(text):
    text = text.strip()
    return text if not text or text[-1] in ".!?" else text + "."


def wanted(where, inputs):
    """The checkouts this Mac wants a line for, in order: its project list, less what its own file
    leaves out, then what that file adds."""
    left = {expand(p) for p in inputs.get("leave_out", [])}
    about = {expand(k): v for k, v in inputs.get("about", {}).items()}
    also = {expand(k): v for k, v in inputs.get("also", {}).items()}
    entries = project_entries(where.projects) if where.projects and os.path.isfile(where.projects) else []
    out, seen = [], set()
    for written, text in entries + [(p, "") for p in inputs.get("also_repositories", [])]:
        path = expand(written)
        if path in left or path in seen:
            continue
        seen.add(path)
        out.append({"path": path, "written": written, "about": about.get(path, first_sentence(text)),
                    "also": also.get(path, "")})
    return out


_slug_reader = None


def origin_slug(path):
    """(owner/name, "") for a checkout whose origin is on GitHub, else (None, why not)."""
    global _slug_reader
    if not os.path.isdir(path):
        return None, "the folder is not on this Mac"
    env = {k: v for k, v in os.environ.items() if k not in ("GIT_DIR", "GIT_WORK_TREE", "GIT_INDEX_FILE")}
    try:
        done = subprocess.run(["git", "-C", path, "remote", "get-url", "origin"], capture_output=True,
                              timeout=10, env=env)
    except (OSError, subprocess.SubprocessError):
        return None, "git did not answer for it"
    if done.returncode != 0:
        return None, "it is not a git checkout with an origin"
    if _slug_reader is None:
        import importlib.util
        spec = importlib.util.spec_from_file_location("expected_visibility", os.path.join(HERE, "expected-visibility.py"))
        _slug_reader = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(_slug_reader)
    slug = _slug_reader.slug_of(done.stdout.decode("utf-8", "replace").strip())
    return (slug, "") if slug else (None, "its origin is not a GitHub address")


# ---------------------------------------------------------------------------------------------
# GitHub.

def _gh(args):
    if HERE not in sys.path:
        sys.path.insert(0, HERE)
    import gh_allowance
    try:
        return gh_allowance.run(args, exe=os.environ.get("AUTOMODE_ENV_GH") or None,
                                stdin=subprocess.DEVNULL, timeout=GH_SECONDS)
    except gh_allowance.Stopped as exc:
        raise Unread("the GitHub allowance kept for merges was reached (%s)" % " ".join(str(exc.said).split()))
    except subprocess.TimeoutExpired:
        raise Unread("gh did not answer within %d seconds" % GH_SECONDS)
    except OSError as exc:
        raise Unread("gh could not be run (%s)" % exc)


def _graphql(query):
    """gh's answer to one GraphQL query."""
    return _gh(("api", "graphql", "-f", "query=" + query))


def read_github(slugs):
    """(the account gh runs as, {index: repository node}, {index: why it was not answered}).
    Raises Unread when a call gave no answer at all."""
    try:
        size = max(1, int(os.environ.get("AUTOMODE_ENV_BATCH") or BATCH))
    except ValueError:
        size = BATCH
    viewer, nodes, unread = None, {}, {}
    asks = list(enumerate(slugs))
    for start in range(0, len(asks), size):
        part = asks[start:start + size]
        fields = []
        for i, slug in part:
            owner, name = slug.split("/", 1)
            fields.append(REPOSITORY % ("r%d" % i, json.dumps(owner), json.dumps(name)))
        done = _graphql("query { viewer { login } %s }" % " ".join(fields))
        try:
            body = json.loads(done.stdout)
        except (TypeError, ValueError):
            body = None
        data = body.get("data") if isinstance(body, dict) else None
        if not isinstance(data, dict):
            said = (done.stderr or "").strip().splitlines()
            raise Unread("gh exited %d: %s" % (done.returncode, said[0] if said else "it printed no answer"))
        login = (data.get("viewer") or {}).get("login")
        if viewer and login and login != viewer:
            raise Unread("GitHub answered as two accounts in one read, %s and %s" % (viewer, login))
        viewer = login or viewer
        errors, anywhere = {}, None
        for error in body.get("errors") or []:
            said = str(error.get("message") or error.get("type") or "an error") if isinstance(error, dict) else str(error)
            path = error.get("path") if isinstance(error, dict) else None
            if isinstance(path, list) and path and isinstance(path[0], str):
                errors.setdefault(path[0], said)
            else:
                anywhere = anywhere or said
        for i, slug in part:
            alias = "r%d" % i
            # An answer GitHub attached an error to is not a whole answer, whatever it holds, and an
            # error it tied to no repository may be about any of them.
            if anywhere or alias in errors or not isinstance(data.get(alias), dict):
                unread[i] = errors.get(alias) or anywhere or "GitHub gave no answer for it"
            else:
                nodes[i] = data[alias]
    if not viewer:
        raise Unread("GitHub did not say which account gh runs as")
    return viewer, nodes, unread


def _whole(connection):
    """Whether GitHub gave a list with its count, which is the only shape that can say "none"."""
    return (isinstance(connection, dict) and isinstance(connection.get("totalCount"), int)
            and not isinstance(connection.get("totalCount"), bool) and isinstance(connection.get("nodes"), list))


def _nodes(connection, what):
    if not _whole(connection):
        raise Unread("GitHub did not show its %s" % what)
    if connection["totalCount"] > len(connection["nodes"]):
        raise Unread("it has more %s than one read returns" % what)
    return connection["nodes"]


def _actor(node):
    """One actor that may bypass. "unseen" is an actor GitHub counted and would not describe."""
    if not isinstance(node, dict):
        return {"kind": "unseen"}
    mode = str(node.get("bypassMode") or "").lower()
    actor = node.get("actor") or {}
    kind = actor.get("__typename")
    if kind == "Team":
        members = actor.get("members")
        if not _whole(members):
            # No count is a team whose members GitHub did not show, never a team of nobody.
            return {"kind": "team", "name": actor.get("slug"), "mode": mode, "member_count": None, "members": []}
        return {"kind": "team", "name": actor.get("slug"), "mode": mode, "member_count": members["totalCount"],
                "members": sorted(m["login"] for m in members["nodes"] if isinstance(m, dict) and m.get("login"))}
    if kind == "User":
        return {"kind": "user", "name": actor.get("login"), "mode": mode}
    if kind == "App":
        return {"kind": "app", "name": actor.get("slug"), "mode": mode}
    if node.get("organizationAdmin"):
        return {"kind": "org_admin", "mode": mode}
    if node.get("repositoryRoleName"):
        return {"kind": "role", "name": str(node["repositoryRoleName"]), "mode": mode}
    if node.get("deployKey"):
        return {"kind": "deploy_key", "mode": mode}
    return {"kind": "unseen", "mode": mode}


def _bypass(connection, what, mode=None):
    """The actors that may bypass, sorted. A list GitHub did not give whole is one "hidden" actor:
    who may bypass is then not known, which is never the same as nobody."""
    if not _whole(connection):
        return [{"kind": "hidden"}]
    actors = []
    for node in _nodes(connection, what):
        actor = _actor(node)
        if mode:
            actor["mode"] = mode
        actors.append(actor)
    return sorted(actors, key=_key)


def _key(value):
    return json.dumps(value, sort_keys=True)


def _classic(rule):
    """A branch protection rule as the parts of it that share who may bypass them: its pull request
    requirement, its block on force pushes, and the rest, joined where the same actors may bypass
    them. The rest is kept even when empty, so a rule that sets nothing this command reads is still
    counted."""
    admins = [] if rule.get("isAdminEnforced") else [{"kind": "role", "name": "admin", "mode": "always"}]
    pull, force, rest = [], [], []
    if rule.get("requiresApprovingReviews"):
        pull.append({"type": "PULL_REQUEST", "approvals": int(rule.get("requiredApprovingReviewCount") or 0),
                     "code_owner": bool(rule.get("requiresCodeOwnerReviews"))})
    if not rule.get("allowsForcePushes"):
        force.append({"type": "NON_FAST_FORWARD"})
    if rule.get("requiresStatusChecks"):
        rest.append({"type": "REQUIRED_STATUS_CHECKS", "checks": sorted(rule.get("requiredStatusCheckContexts") or [])})
    if rule.get("requiresLinearHistory"):
        rest.append({"type": "REQUIRED_LINEAR_HISTORY"})
    if not rule.get("allowsDeletions"):
        rest.append({"type": "DELETION"})
    parts = [{"rules": rest, "bypass": list(admins)}]
    for rules, allowed in ((pull, "bypassPullRequestAllowances"), (force, "bypassForcePushAllowances")):
        if rules:
            bypass = sorted(admins + _bypass(rule.get(allowed), "actors allowed past its branch protection rule", mode="always"), key=_key)
            same = next((part for part in parts if part["bypass"] == bypass), None)
            if same:
                same["rules"] = same["rules"] + rules
            else:
                parts.append({"rules": rules, "bypass": bypass})
    return [{"target": "branch", "classic": True, "whole": len(parts) == 1, "rules": sorted(part["rules"], key=_key),
             "bypass": part["bypass"]} for part in parts]


def facts_of(node):
    """What a repository line is written from, in a form that is kept and compared. Raises Unread
    for an answer that is not whole."""
    visibility = str(node.get("visibility") or "").lower()
    if visibility not in VISIBILITIES or not node.get("nameWithOwner"):
        raise Unread("GitHub did not say its name or its visibility")
    ref = node.get("defaultBranchRef") or {}
    permission = str(node.get("viewerPermission") or "").lower()
    owner = node.get("owner") or {}
    facts = {"slug": node["nameWithOwner"], "visibility": visibility, "archived": bool(node.get("isArchived")),
             "branch": ref.get("name"), "rulesets": [], "classic": None,
             # What the account that read it holds there; None where GitHub did not say.
             "viewer_role": permission if permission in ROLES else None,
             "viewer_org_admin": owner.get("viewerCanAdminister") if isinstance(owner.get("viewerCanAdminister"), bool) else None}
    if ref.get("branchProtectionRule"):
        facts["classic"] = _classic(ref["branchProtectionRule"])
    for ruleset in _nodes(node.get("rulesets"), "rulesets"):
        if ruleset is None:
            raise Unread("GitHub did not show one of its rulesets")
        if ruleset.get("enforcement") != "ACTIVE":
            continue
        target = str(ruleset.get("target") or "").lower()
        names = (ruleset.get("conditions") or {}).get("refName")
        if target not in ("branch", "tag"):
            names = names or {}
        elif not isinstance(names, dict) or not isinstance(names.get("include"), list) or not isinstance(names.get("exclude"), list):
            raise Unread("GitHub did not show which %s one of its rulesets covers" % ("branches" if target == "branch" else "tags"))
        for pattern in names.get("include", []) + names.get("exclude", []) if target == "branch" else []:
            try:
                _ref_readings(pattern)
            except ValueError:
                raise Unread("one of its rulesets names branches with a pattern this command cannot read, %s" % pattern)
        rules = []
        for rule in _nodes(ruleset.get("rules"), "rules in a ruleset"):
            if rule is None:
                raise Unread("GitHub did not show one of its rules")
            params = rule.get("parameters") or {}
            kept = {"type": str(rule.get("type"))}
            if kept["type"] == "PULL_REQUEST":
                kept["approvals"] = int(params.get("requiredApprovingReviewCount") or 0)
                kept["code_owner"] = bool(params.get("requireCodeOwnerReview"))
            elif kept["type"] == "REQUIRED_STATUS_CHECKS":
                kept["checks"] = sorted(str(c.get("context")) for c in params.get("requiredStatusChecks") or [] if c)
            rules.append(kept)
        source = str((ruleset.get("source") or {}).get("__typename") or "").lower()
        facts["rulesets"].append({
            "target": target,
            # Who set it: the repository itself, or something above it. None where GitHub did not say.
            "source": source if source in ("repository", "organization", "enterprise") else None,
            "include": sorted(names.get("include") or []), "exclude": sorted(names.get("exclude") or []),
            "rules": sorted(rules, key=_key),
            "bypass": _bypass(ruleset.get("bypassActors"), "bypass actors")})
    # GitHub promises no order, and the words of a line must not move when only the order does.
    facts["rulesets"].sort(key=_key)
    return facts


# ---------------------------------------------------------------------------------------------
# The words of a line.

COUNT = ("no", "one", "two", "three", "four", "five", "six", "seven", "eight", "nine")
SAID = {"REQUIRED_SIGNATURES": "commits must be signed", "MERGE_QUEUE": "merges go through a merge queue",
        "LOCK_BRANCH": "the branch is locked", "UPDATE": "only those who may bypass can push to it",
        "CREATION": "only those who may bypass can create it"}
WORDED = {"PULL_REQUEST", "REQUIRED_STATUS_CHECKS", "REQUIRED_LINEAR_HISTORY", "NON_FAST_FORWARD", "DELETION"}


def _and(parts):
    parts = list(parts)
    return " and ".join(parts) if len(parts) <= 2 else ", ".join(parts[:-1]) + ", and " + parts[-1]


def _or(parts):
    parts = list(parts)
    return " or ".join(parts) if len(parts) <= 2 else ", ".join(parts[:-1]) + " or " + parts[-1]


def _glob(pattern, braces, deep):
    """One reading of a ref pattern as a regular expression, in the fnmatch syntax GitHub documents:
    * and ? stop at a slash, **/ spans folders, [..] is a set, a backslash takes the next character
    as itself. Raises ValueError for a set that is never closed."""
    out, i, n = [], 0, len(pattern)
    while i < n:
        c = pattern[i]
        if c == "\\" and i + 1 < n:
            out.append(re.escape(pattern[i + 1]))
            i += 2
        elif pattern.startswith("**/", i):
            out.append("(?:[^/]+/)*")
            i += 3
        elif pattern.startswith("**", i):
            out.append(".*" if deep else "[^/]*")
            i += 2
        elif c == "*":
            out.append("[^/]*")
            i += 1
        elif c == "?":
            out.append("[^/]")
            i += 1
        elif c == "[":
            j = i + 1
            if pattern[j:j + 1] in ("!", "^"):
                j += 1
            if pattern[j:j + 1] == "]":
                j += 1
            end = pattern.find("]", j)
            if end < 0:
                raise ValueError("a set that is not closed")
            body = pattern[i + 1:end]
            negated = body[:1] in ("!", "^")
            body = (body[1:] if negated else body).replace("\\", "\\\\").replace("[", "\\[").replace("]", "\\]").replace("^", "\\^")
            out.append("(?!/)[%s%s]" % ("^" if negated else "", body))
            i = end + 1
        elif c == "{" and braces and "}" in pattern[i:]:
            depth, j, choices, start = 0, i, [], i + 1
            while j < n:
                if pattern[j] == "\\":
                    j += 1
                elif pattern[j] == "{":
                    depth += 1
                elif pattern[j] == "}":
                    depth -= 1
                    if depth == 0:
                        break
                elif pattern[j] == "," and depth == 1:
                    choices.append(pattern[start:j])
                    start = j + 1
                j += 1
            if j >= n:
                out.append(re.escape(c))
                i += 1
                continue
            choices.append(pattern[start:j])
            out.append("(?:%s)" % "|".join(_glob(choice, braces, deep) for choice in choices))
            i = j + 1
        else:
            out.append(re.escape(c))
            i += 1
    return "".join(out)


def _ref_readings(pattern):
    """Every way GitHub may read a ref pattern. GitHub's pages do not say whether {a,b} is a choice
    or whether ** without a slash spans folders, so each is read both ways."""
    if pattern in ("~ALL", "~DEFAULT_BRANCH"):
        return [".*"]
    readings = {_glob(pattern, braces, deep)
                for braces in ((True, False) if "{" in pattern else (False,))
                for deep in ((True, False) if "**" in pattern else (False,))}
    try:
        for reading in readings:
            re.compile(reading)
    except re.error as exc:
        raise ValueError(str(exc))
    return sorted(readings)


def _ref_matches(pattern, ref, every):
    """Whether the pattern covers the ref under every reading of it, or under any."""
    try:
        hits = [re.fullmatch(reading, ref, re.DOTALL) is not None for reading in _ref_readings(pattern)]
    except ValueError:
        return not every
    return all(hits) if every else any(hits)


def applies(ruleset, branch):
    """Whether a ruleset's rules are claimed for the branch. A pattern with two readings counts for
    the ruleset only when both include the branch, and against it when either excludes the branch:
    a rule left off a line is not a rule the line wrongly promises."""
    ref = "refs/heads/%s" % branch
    return (any(_ref_matches(p, ref, True) for p in ruleset["include"])
            and not any(_ref_matches(p, ref, False) for p in ruleset["exclude"]))


def may_apply(ruleset, branch):
    """Whether some reading of a ruleset's patterns puts it on the branch. One that may apply and
    is not claimed is a ruleset the line cannot place, which is not the same as none."""
    ref = "refs/heads/%s" % branch
    return (any(_ref_matches(p, ref, False) for p in ruleset["include"])
            and not any(_ref_matches(p, ref, True) for p in ruleset["exclude"]))


def _merged(sets):
    types, approvals, code_owner, checks = set(), 0, False, set()
    for one in sets:
        for rule in one["rules"]:
            types.add(rule["type"])
            if rule["type"] == "PULL_REQUEST":
                approvals = max(approvals, rule.get("approvals") or 0)
                code_owner = code_owner or bool(rule.get("code_owner"))
            checks.update(rule.get("checks") or [])
    return {"types": types, "approvals": approvals, "code_owner": code_owner, "checks": len(checks),
            "asks": bool(approvals or code_owner)}


def _approvals(merged):
    n = merged["approvals"]
    if not n:
        # GitHub asks a code owner only about files that have one.
        return "a code owner's approval on files that have an owner"
    return "%d %sapproval%s" % (n, "code owner " if merged["code_owner"] else "", "" if n == 1 else "s")


def _rules(merged, branch, say_zero):
    types, out = merged["types"], []
    if "PULL_REQUEST" in types:
        words = "changes land only through a pull request"
        if merged["asks"]:
            words += " with %s" % _approvals(merged)
        elif say_zero:
            words += " (0 approvals required)"
        out.append(words)
    if "REQUIRED_STATUS_CHECKS" in types:
        out.append("%d required status check%s must pass" % (merged["checks"], "" if merged["checks"] == 1 else "s"))
    if "REQUIRED_LINEAR_HISTORY" in types:
        out.append("history stays linear")
    for name in sorted(types - WORDED):
        out.append(SAID.get(name) or "the rule GitHub calls %s applies" % name)
    force, deletion = "NON_FAST_FORWARD" in types, "DELETION" in types
    if force and deletion:
        out.append("force pushes and deletion of %s are blocked" % branch)
    elif force:
        out.append("force pushes to %s are blocked" % branch)
    elif deletion:
        out.append("deletion of %s is blocked" % branch)
    return out


def _own(actor, viewer, facts):
    """Whether the account that read GitHub holds this bypass: True, False, or None where the read
    cannot tell. None is never treated as False: an actor that may be the account stays on the line."""
    kind = actor["kind"]
    if kind == "user":
        return actor.get("name") == viewer
    if kind == "team":
        members, count = actor.get("members") or [], actor.get("member_count")
        if viewer in members:
            return True
        return None if count is None or count > len(members) else False
    if kind == "role":
        role, mine = str(actor.get("name") or "").lower(), facts.get("viewer_role")
        if role not in ROLES or mine not in ROLES:
            return None
        return ROLES.index(mine) >= ROLES.index(role)
    if kind == "org_admin":
        return facts.get("viewer_org_admin")
    if kind in ("app", "deploy_key"):
        return False
    return None


def _actor_words(actor, viewer, own, short=False):
    """An actor as a line names it. `own` is _own's answer; `short` leaves out what it says of the account."""
    kind, me = actor["kind"], "%s%s" % (viewer, OWN)
    if kind == "team":
        base = "the %s team" % actor.get("name")
        members, count = actor.get("members") or [], actor.get("member_count")
        if short:
            return base
        if count is None:
            return "%s (GitHub does not show this account its members)" % base
        if count == 0:
            return base
        if count == 1 and len(members) == 1:
            return "%s, whose only member is %s%s" % (base, members[0], OWN if members[0] == viewer else "")
        if own is None:
            return "%s (%d members, not all of them read, so %s, may be one)" % (base, count, me)
        return "%s (%d members%s)" % (base, count, ", among them %s" % me if own else "")
    if kind == "user":
        return "%s%s" % (actor.get("name"), OWN if own and not short else "")
    if kind == "app":
        return "the %s app" % actor.get("name")
    if kind == "org_admin":
        base = "an organization admin"
        return base if short or own is False else "%s (which %s, %s)" % (base, me, "is" if own else "may be")
    if kind == "role":
        base = "anyone with the %s role" % actor.get("name")
        return base if short or own is False else "%s (which %s, %s)" % (base, me, "holds" if own else "may hold")
    if kind == "deploy_key":
        return "a deploy key"
    if kind == "hidden":
        return "bypass actors GitHub does not show this account"
    return "an actor GitHub does not show this account"


def _bypassable(one, firm, every, branch, viewer, own_bypass, facts):
    """The sentence for one ruleset, or one part of a branch protection rule, that somebody may bypass."""
    merged = _merged([one])
    approval = merged["types"] == {"PULL_REQUEST"} and merged["asks"]
    held = "PULL_REQUEST" in firm["types"]

    def through(actor):
        # Whether this actor's bypass still leaves it a pull request to go through: it bypasses
        # only when merging one, or a rule nobody may bypass asks for one as well.
        return approval and (held or actor.get("mode") == "pull_request")

    actors = [(a, _own(a, viewer, facts)) for a in one["bypass"]]
    # own_approval_bypass is about the approval and nothing wider, so a bypass that lets the account
    # push to the branch is said whatever that choice is.
    if any(own is True and through(a) for a, own in actors):
        if own_bypass is None:
            raise NeedChoice()
        if own_bypass == "leave out":
            actors = [(a, own) for a, own in actors if not (own is True and through(a))]

    def named(group, then=False):
        # `then` is for a name with more of the sentence after it, which closes the aside about the account.
        who = _or(_actor_words(a, viewer, own) for a, own in group)
        return who + "," if then and who.endswith(OWN) else who

    if approval:
        words = "A pull request %sneeds %s" % ("also " if held else "", _approvals(merged))
        if not actors:
            return words + "."
        merging = [(a, own) for a, own in actors if a.get("mode") == "pull_request"]
        direct = [(a, own) for a, own in actors if not through(a)]
        only = "covers the approval only"
        if firm["checks"]:
            only += ", never the check%s" % ("" if firm["checks"] == 1 else "s")
        if not direct:
            words += (" unless it is merged by %s." % named(actors) if len(merging) == len(actors)
                      else ", which %s may bypass." % named(actors, then=True))
            return "%s That bypass %s." % (words, only)
        if not merging:
            return ("%s, which %s may bypass. That bypass covers the pull request itself, so whoever holds it can push straight to %s."
                    % (words, named(direct, then=True), branch))
        return ("%s unless it is merged by %s, a bypass that %s. The pull request itself may be bypassed by %s: "
                "whoever holds that bypass can push straight to %s." % (words, named(merging), only, named(direct), branch))
    rules = _and(_rules(merged, branch, not every["asks"])) or "none this command reads"
    classic = one.get("classic")
    if not actors:
        return "%s sets these rules: %s." % ("The branch protection rule also" if classic else "Another ruleset", rules)
    merging = " when merging a pull request" if all(a.get("mode") == "pull_request" for a, _ in actors) else ""
    if classic:
        return "%s, which %s may bypass, sets these rules: %s." % (
            "The branch protection rule" if one.get("whole") else "Part of the branch protection rule", named(actors, then=True), rules)
    return "A ruleset that %s may bypass%s sets these rules: %s." % (named(actors, then=True), merging, rules)


def _tags(ruleset, viewer):
    names = _and("every tag" if p == "~ALL" else "tags named %s" % p[len("refs/tags/"):] if p.startswith("refs/tags/")
                 else "tags matching %s" % p for p in ruleset["include"]) or "tags"
    types = {rule["type"] for rule in ruleset["rules"]}
    verbs = [verb for verb, kinds in (("create", {"CREATION"}), ("move", {"UPDATE", "NON_FAST_FORWARD"}), ("delete", {"DELETION"}))
             if types & kinds]
    if not verbs:
        return "Another ruleset sets rules for %s." % names
    who = _or(_actor_words(a, viewer, None, short=True) for a in ruleset["bypass"])
    return "Another ruleset lets %s %s %s." % ("only %s" % who if who else "nobody", _or(verbs), names)


def _number(n):
    return COUNT[n] if n < len(COUNT) else str(n)


def _counted(n, noun):
    return "%s %s%s" % (_number(n), noun, "" if n == 1 else "s")


def _admin(facts, viewer):
    """The sentence saying the account can change what protects the repository, or nothing.

    Said only where GitHub shows the account holds the admin role there: a rule nobody may bypass
    holds only until an admin edits it. A ruleset set above the repository is the account's to
    change only where GitHub shows it administers the organization that set it."""
    if facts.get("viewer_role") != "admin":
        return ""
    own = [r for r in facts["rulesets"] if r.get("source") == "repository"]
    above = [r for r in facts["rulesets"] if r.get("source") != "repository"]
    both = bool(above) and facts.get("viewer_org_admin") is True and all(r.get("source") == "organization" for r in above)
    who = "%s%s, is an admin of this repository%s" % (viewer, OWN, " and of its organization" if both else "")
    if not facts["rulesets"] and not facts.get("classic"):
        return " %s, so it can edit or delete any ruleset added to it." % who
    held = [] if both else above
    what = []
    if facts["rulesets"] and not held:
        what.append("its rulesets")
    elif own:
        what.append("the %s this repository sets itself" % _counted(len(own), "ruleset"))
    if facts.get("classic"):
        what.append("its branch protection rule")
    if not what:
        return ""
    words = " %s, so it can edit or delete %s." % (who, " and ".join(what))
    if held:
        words += " GitHub does not show that it can change the %s set above the repository." % _number(len(held))
    return words


def protection(facts, viewer, own_bypass):
    """What follows "Default branch <name>" on a repository's line: how GitHub protects it."""
    branch = facts["branch"]
    if facts["archived"]:
        return ". " + ARCHIVED
    rulesets = [r for r in facts["rulesets"] if r["target"] == "branch" and applies(r, branch)]
    unplaced = [r for r in facts["rulesets"] if r["target"] == "branch" and not applies(r, branch) and may_apply(r, branch)]
    sets = list(facts.get("classic") or []) + rulesets
    if not sets and unplaced:
        n = len(unplaced)
        words = (". GitHub has %s whose branch pattern%s may or may not cover %s, so %s rules are not claimed here, and no other "
                 "ruleset or branch protection is on %s." % (_counted(n, "ruleset"), "" if n == 1 else "s", branch,
                                                              "its" if n == 1 else "their", branch))
    elif not sets:
        words = ". GitHub has no ruleset or branch protection on it, so nothing on the server stops a direct push or a force push to %s." % branch
    else:
        counted = []
        if facts.get("classic"):
            counted.append("a branch protection rule")
        if rulesets:
            n = len(rulesets)
            counted.append("%s active ruleset%s" % (COUNT[n] if n < len(COUNT) else n, "" if n == 1 else "s"))
        counted = " and ".join(counted)
        loose = [s for s in sets if s["bypass"]]
        firm, every = _merged([s for s in sets if not s["bypass"]]), _merged(sets)
        rules = _and(_rules(firm, branch, not every["asks"]))
        if not loose:
            words = ", protected by %s with no bypass: %s." % (counted, rules or "it sets no rule this command reads")
        elif rules:
            words = ", protected by %s: %s, with no bypass." % (counted, rules)
        else:
            words = ", protected by %s." % counted
        for one in loose:
            if one["rules"] or not one.get("classic"):
                words += " " + _bypassable(one, firm, every, branch, viewer, own_bypass, facts)
        force, deletion = "NON_FAST_FORWARD" in every["types"], "DELETION" in every["types"]
        if not force and not deletion:
            words += " That protection does not block force pushes or deletion of %s." % branch
        elif not force:
            words += " That protection does not block force pushes to %s." % branch
        elif not deletion:
            words += " That protection does not block deletion of %s." % branch
        if unplaced:
            n = len(unplaced)
            words += (" %s more ruleset%s that may or may not cover %s, so %s rules are not claimed here."
                      % (_number(n).capitalize(), " has a branch pattern" if n == 1 else "s have branch patterns",
                         branch, "its" if n == 1 else "their"))
    for ruleset in facts["rulesets"]:
        if ruleset["target"] == "tag":
            words += " " + _tags(ruleset, viewer)
    return words + _admin(facts, viewer)


def visibility_word(visibility):
    return "PUBLIC" if visibility == "public" else visibility


def branch_and_protection(facts, viewer, own_bypass):
    if not facts["branch"]:
        return "It has no branch on GitHub yet."
    return "Default branch %s%s" % (facts["branch"], protection(facts, viewer, own_bypass))


def repository_line(repo, viewer, own_bypass):
    facts = repo["facts"]
    parts = ["**%s%s** (%s):" % (REPO_LABEL, facts["slug"], visibility_word(facts["visibility"]))]
    if repo.get("about"):
        parts.append(sentence(repo["about"]))
    parts.append("Checkout %s." % repo["path"])
    if repo.get("also"):
        parts.append(sentence(repo["also"]))
    if facts["visibility"] == "public":
        parts.append(PUBLIC_CAUTION)
    parts.append(branch_and_protection(facts, viewer, own_bypass))
    return " ".join(parts)


def summary_lines(repos, day):
    """The three lines written from every repository's facts together, by label."""
    read = "read from GitHub on %s" % day
    listed = []
    for word in VISIBILITIES:
        names = [r["facts"]["slug"] + (" (archived, read only)" if r["facts"]["archived"] else "")
                 for r in repos if r["facts"]["visibility"] == word]
        if names or word != "internal":
            listed.append("%s: %s." % (word.upper(), ", ".join(names) if names else "none"))
    branches = {r["facts"]["branch"] for r in repos}
    if len(branches) == 1 and None not in branches:
        branch = next(iter(branches))
        default = ("**Default / protected branches**: %s is the default branch of every repository on the Source control line (%s). "
                   "How %s is protected differs by repository and is stated on that repository's own Trusted repo line below. "
                   "Where a line says GitHub has no protection on %s, nothing on the server stops a direct push there."
                   % (branch, read, branch, branch))
    else:
        default = ("**Default / protected branches**: the default branch of each repository on the Source control line is named "
                   "on that repository's own Trusted repo line below (%s), with how it is protected. "
                   "Where a line says GitHub has no protection on it, nothing on the server stops a direct push there." % read)
    owners = []
    for r in repos:
        owner = r["facts"]["slug"].split("/", 1)[0]
        if owner not in owners:
            owners.append(owner)
    return {
        "Repository visibility": "**Repository visibility**: %s. %s For any repository not named here the built in "
                                 "Repository visibility entry above applies unchanged." % (read, " ".join(listed)),
        "Default / protected branches": default,
        "Source control": "**Source control**: beside the repository a session started in (the built in Trusted repo entry above), "
                          "these GitHub repositories and their origin remotes only: %s. No whole organization is trusted: another "
                          "repository under %s is inside the boundary only when a session started in it."
                          % (", ".join(r["facts"]["slug"] for r in repos), _or(owners)),
    }


def label_of(line):
    m = LABEL.match(line) if isinstance(line, str) else None
    return m.group(1) if m else None


def _undated(line):
    return READ_DATE.sub("read from GitHub", line)


def build(current, repos, viewer, inputs, builtin, day):
    """(the list to write, what was dropped and why). Lines this command does not own keep their
    place and their words; a line that would change only in the day GitHub was read is left alone,
    so a second run on a later day has nothing to change."""
    own_bypass = inputs.get("own_approval_bypass")
    owned = summary_lines(repos, day)
    owned["Trusted repos"] = TRUSTED_REPOS
    repo_lines = [repository_line(r, viewer, own_bypass) for r in repos]
    worded = inputs.get("lines", {})
    drop = set(inputs.get("drop", []))
    out, dropped, placed = [], [], set()
    for line in current:
        if not isinstance(line, str):
            out.append(line)
            continue
        label = label_of(line)
        if line in drop:
            dropped.append((line, "this Mac's own file says to drop it"))
        elif line != DEFAULTS and builtin and line in builtin:
            dropped.append((line, 'word for word a built in line, which "$defaults" brings'))
        elif label and label.startswith(REPO_LABEL):
            pass
        elif label in worded or label in owned:
            if label in placed:
                dropped.append((line, "a second line under a label that is written once"))
                continue
            placed.add(label)
            out.append(worded[label] if label in worded else line if _undated(line) == _undated(owned[label]) else owned[label])
            if label == "Trusted repos":
                out.extend(repo_lines)
        else:
            out.append(line)
    if DEFAULTS not in out:
        out.insert(0, DEFAULTS)
    for label in OWNED:
        if label not in placed:
            out.append(owned[label])
            if label == "Trusted repos":
                out.extend(repo_lines)
    for label, line in worded.items():
        if label not in placed:
            out.append(line)
    return out, dropped


# ---------------------------------------------------------------------------------------------
# The state folder.

def _write(path, data):
    os.makedirs(os.path.dirname(path), 0o700, exist_ok=True)
    tmp = "%s.%d.tmp" % (path, os.getpid())
    fd = os.open(tmp, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
    with os.fdopen(fd, "w", encoding="utf-8", errors="strict") as fh:
        json.dump(data, fh, indent=1)
        fh.write("\n")
    os.replace(tmp, path)


def _load(path):
    try:
        with open(path, encoding="utf-8", errors="replace") as fh:
            data = json.load(fh)
    except (OSError, ValueError):
        return None
    return data if isinstance(data, dict) else None


def load_reading(state):
    data = _load(os.path.join(state, "reading.local.json")) if state else None
    if not data or not isinstance(data.get("read_at"), int) or not isinstance(data.get("repositories"), list):
        return None
    return data


def record_attempt(state, ok, why=""):
    if not state:
        return
    _write(os.path.join(state, "attempt.local.json"), {"at": now(), "ok": bool(ok), "why": why})
    due = os.path.join(state, "asked-since")
    if not ok and not os.path.exists(due):
        with open(due, "w", encoding="utf-8", errors="strict") as fh:
            fh.write("%d\n" % now())


def take_reading(where, inputs):
    """Asks GitHub about every checkout this Mac wants a line for and keeps the answers. Returns the
    reading; raises Unread, having recorded the try and kept the last reading as it was, when
    GitHub gave no answer, answered as the wrong account, or answered for no repository."""
    wants = wanted(where, inputs)
    earlier = {r.get("path"): r for r in (load_reading(where.state) or {}).get("repositories", [])}
    rows, asks = [], []
    for want in wants:
        slug, why = origin_slug(want["path"])
        row = {"path": want["path"], "written": want["written"]}
        if slug:
            row["slug"] = slug
            asks.append(row)
        else:
            row["unlinked"] = why
        rows.append(row)
    viewer = None
    if asks:
        try:
            viewer, nodes, unread = read_github([row["slug"] for row in asks])
            # Every sentence about what the account may bypass is about the account that read. One
            # read as another account would be kept as this Mac's, and its lines judged against it.
            if inputs.get("account") and viewer != inputs["account"]:
                raise Unread("gh is signed in as %s, and %s says this Mac's lines are written for %s"
                             % (viewer, where.inputs, inputs["account"]))
        except Unread as exc:
            record_attempt(where.state, False, str(exc))
            raise
        for i, row in enumerate(asks):
            why = unread.get(i)
            if why is None:
                try:
                    row["facts"] = facts_of(nodes[i])
                except Unread as exc:
                    why = str(exc)
            if why is not None:
                before = earlier.get(row["path"]) or {}
                row["unread"] = why
                row["unread_since"] = before.get("unread_since") if "unread" in before else now()
        if not any("facts" in row for row in asks):
            # Kept, it would replace the last good reading with one that holds no answer, and the
            # check would have nothing to compare a line with while the try reads as one that worked.
            why = "GitHub answered for none of the %d repositor%s asked about (%s: %s)" % (
                len(asks), "y" if len(asks) == 1 else "ies", asks[0]["slug"], asks[0]["unread"])
            record_attempt(where.state, False, why)
            raise Unread(why)
    reading = {"read_at": now(), "viewer": viewer, "repositories": rows}
    keep_reading(where.state, reading)
    return reading


def keep_reading(state, reading):
    """Keeps a reading that worked. Since when a first read was due is dropped with it, so a state
    folder emptied later starts that count again instead of finding an old one."""
    if not state:
        return
    _write(os.path.join(state, "reading.local.json"), reading)
    record_attempt(state, True)
    try:
        os.unlink(os.path.join(state, "asked-since"))
    except FileNotFoundError:
        pass


def repos_of(reading, wants):
    """The repositories of a reading that have facts, each with this Mac's words for it."""
    words = {w["path"]: w for w in wants}
    return [dict(row, about=words[row["path"]]["about"], also=words[row["path"]]["also"])
            for row in reading["repositories"] if "facts" in row and row["path"] in words]


# ---------------------------------------------------------------------------------------------
# The settings file.

def read_settings(path):
    """(the bytes, the text, the parsed settings). Raises Refused for a file that cannot be used."""
    try:
        with open(path, "rb") as fh:
            raw = fh.read()
        text = raw.decode("utf-8", "strict")
        data = json.loads(text)
    except OSError as exc:
        raise Refused("%s could not be read (%s)" % (path, exc.strerror))
    except ValueError as exc:
        raise Refused("%s is not valid JSON (%s), so nothing was built from it" % (path, exc))
    if not isinstance(data, dict):
        raise Refused("%s does not hold a JSON object" % path)
    return raw, text, data


def environment_of(data):
    auto = data.get("autoMode")
    entries = auto.get("environment") if isinstance(auto, dict) else None
    return entries if isinstance(entries, list) else None


_SPACE = re.compile(r"[ \t\r\n]*")


def _value_span(text, keys):
    """(start, end) of the value under keys, taking the first member of each name."""
    decoder = json.JSONDecoder()
    try:
        i = _SPACE.match(text, 0).end()
        for key in keys:
            if text[i:i + 1] != "{":
                raise ValueError("no object")
            i = _SPACE.match(text, i + 1).end()
            while True:
                if text[i:i + 1] == "}":
                    raise ValueError("no such key")
                name, i = decoder.raw_decode(text, i)
                i = _SPACE.match(text, i).end()
                if text[i:i + 1] != ":":
                    raise ValueError("no colon")
                i = _SPACE.match(text, i + 1).end()
                if name == key:
                    break
                _, i = decoder.raw_decode(text, i)
                i = _SPACE.match(text, i).end()
                if text[i:i + 1] == ",":
                    i = _SPACE.match(text, i + 1).end()
        _, end = decoder.raw_decode(text, i)
    except (ValueError, AttributeError):
        raise Refused("the autoMode.environment list could not be found in the settings file's own text")
    return i, end


def spliced(text, data, proposed):
    """The settings text with the one list replaced and every other byte as it was. Raises Refused
    unless the result parses and equals the old settings in everything but that list."""
    import copy
    start, end = _value_span(text, ("autoMode", "environment"))
    decoder, written, i = json.JSONDecoder(), {}, _SPACE.match(text, start + 1).end()
    item_indent = None
    while text[i:i + 1] not in ("]", ""):
        value, stop = decoder.raw_decode(text, i)
        if item_indent is None and "\n" in text[start:i]:
            item_indent = text[text.rfind("\n", 0, i) + 1:i]
        if isinstance(value, str):
            # A line that is kept is written with the bytes it had, escapes and all.
            written.setdefault(value, text[i:stop])
        i = _SPACE.match(text, stop).end()
        if text[i:i + 1] == ",":
            i = _SPACE.match(text, i + 1).end()
    line_start = text.rfind("\n", 0, start) + 1
    indent = re.match(r"[ \t]*", text[line_start:]).group()
    if item_indent is None or item_indent.strip():
        item_indent = indent + "  "
    items = [item_indent + (written.get(e) if isinstance(e, str) and e in written else json.dumps(e, ensure_ascii=False))
             for e in proposed]
    new = text[:start] + ("[\n" + ",\n".join(items) + "\n" + indent + "]" if items else "[]") + text[end:]
    try:
        parsed = json.loads(new)
    except ValueError as exc:
        raise Refused("the settings file would not parse with the new list in it (%s), so nothing was saved" % exc)
    expected = copy.deepcopy(data)
    expected["autoMode"]["environment"] = list(proposed)
    if parsed != expected:
        raise Refused("with the new list in it the settings file would not read as the old settings with only that "
                      "list changed (the file may name autoMode twice), so nothing was saved")
    return new


def save(where, raw, new_text):
    """Keeps a copy, then moves the new settings into place. Returns the copy's path."""
    try:
        new = new_text.encode("utf-8", "strict")
    except UnicodeEncodeError as exc:
        raise Refused("the new list holds a character that cannot be written as UTF-8 (%s), so nothing was saved" % exc)
    real = os.path.realpath(where.settings)
    os.makedirs(where.state, 0o700, exist_ok=True)
    stamp = time.strftime("%Y%m%d-%H%M%S", time.localtime(now()))
    n = 0
    while True:
        kept = os.path.join(where.state, "settings-before-%s%s.local.json" % (stamp, "-%d" % n if n else ""))
        try:
            fd = os.open(kept, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600)
            break
        except FileExistsError:
            n += 1
    with os.fdopen(fd, "wb") as fh:
        fh.write(raw)
        fh.flush()
        os.fsync(fh.fileno())
    with open(kept, "rb") as fh:
        if fh.read() != raw:
            raise Refused("the copy at %s did not read back as the settings file, so nothing was saved" % kept)
    with open(real, "rb") as fh:
        if fh.read() != raw:
            os.unlink(kept)
            raise Refused("%s was changed by something else while this ran, so nothing was saved. Run it again." % where.settings)
    # A name the sync's own file patterns keep on this Mac, should a crash leave it behind.
    tmp = "%s.new-%d.local.json~" % (real, os.getpid())
    fd = os.open(tmp, os.O_WRONLY | os.O_CREAT | os.O_EXCL, os.stat(real).st_mode & 0o777)
    try:
        with os.fdopen(fd, "wb") as fh:
            fh.write(new)
            fh.flush()
            os.fsync(fh.fileno())
        os.replace(tmp, real)
    except BaseException:
        if os.path.exists(tmp):
            os.unlink(tmp)
        raise
    with open(real, "rb") as fh:
        if fh.read() != new:
            raise Refused("%s did not read back as what was written. The file as it was is at %s" % (where.settings, kept))
    copies = sorted(name for name in os.listdir(where.state) if name.startswith("settings-before-") and name.endswith(".local.json"))
    for name in copies[:-COPIES_KEPT]:
        os.unlink(os.path.join(where.state, name))
    return kept


def builtin_lines():
    """(the built in environment lines, "") or (None, why they could not be read)."""
    import shutil
    exe = os.environ.get("AUTOMODE_ENV_CLAUDE") or shutil.which("claude") or os.path.join(os.path.expanduser("~"), ".local", "bin", "claude")
    try:
        done = subprocess.run([exe, "auto-mode", "defaults"], capture_output=True, stdin=subprocess.DEVNULL, timeout=60)
        lines = json.loads(done.stdout.decode("utf-8", "replace")).get("environment")
    except (OSError, subprocess.SubprocessError, ValueError, AttributeError) as exc:
        return None, "%s" % exc
    if done.returncode != 0 or not isinstance(lines, list):
        return None, "`claude auto-mode defaults` exited %d" % done.returncode
    return [line for line in lines if isinstance(line, str)], ""


# ---------------------------------------------------------------------------------------------
# check-trusted-paths.sh's three questions.

def _own_line(lines, path):
    needle = "Checkout %s." % path
    return next((line for line in lines if line.startswith("**" + REPO_LABEL) and needle in line), None)


def _against_github(line, facts, viewer, own_bypass):
    """How one repository's line differs from GitHub's last answers, fact by fact."""
    m = re.match(r"\*\*%s([^*]+)\*\* \(([^)]*)\)" % re.escape(REPO_LABEL), line)
    said_name, said_visibility = (m.group(1), m.group(2)) if m else ("nothing", "nothing")
    differs = []
    if said_name != facts["slug"]:
        differs.append("name: the line says %s, GitHub said %s" % (said_name, facts["slug"]))
    if said_visibility != visibility_word(facts["visibility"]):
        differs.append("visibility: the line says %s, GitHub said %s" % (said_visibility, visibility_word(facts["visibility"])))
    b = re.search(r"Default branch (\S+?)[.,](?= |$)", line)
    said_branch = b.group(1) if b else None
    if said_branch != facts["branch"]:
        differs.append("default branch: the line says %s, GitHub said %s" % (said_branch or "none", facts["branch"] or "none"))
    elif (ARCHIVED in line) != facts["archived"]:
        differs.append("archive state: GitHub said it is %sarchived" % ("" if facts["archived"] else "not "))
    # What the branch requires ends the line, so a sentence left on it after GitHub stopped saying
    # it (the account no longer an admin there) is a difference too.
    elif not line.endswith(" " + branch_and_protection(facts, viewer, own_bypass)):
        differs.append("what %s requires" % facts["branch"])
    if facts["visibility"] == "public" and PUBLIC_CAUTION not in line:
        differs.append("the sentence saying it is public, and what may be written there, is gone or changed")
    return differs


def questions(data, where):
    """(findings, what could not be checked) about a parsed settings file: are the built in lines
    kept, does every project on this Mac's list have a line, and does each line match what GitHub
    said at the last read. Reads only; a failed read is never a finding about a line."""
    findings, unchecked = [], []
    auto = data.get("autoMode") if isinstance(data, dict) else None
    if not isinstance(auto, dict):
        return findings, unchecked
    for key in LISTS:
        if isinstance(auto.get(key), list) and DEFAULTS not in auto[key]:
            fix = ("`%s` shows the corrected list and saves nothing without a yes." % command() if key == "environment"
                   else "Put it back as an entry of that list by hand on this Mac, since the sync does not carry it.")
            findings.append('autoMode.%s in %s does not hold "$defaults", so auto mode\'s built in %s lines are dropped on this Mac. %s'
                            % (key, where.settings, key.replace("_", " "), fix))
    entries = auto.get("environment")
    if not isinstance(entries, list):
        return findings, unchecked
    lines = [e for e in entries if isinstance(e, str)]
    try:
        inputs = read_inputs(where.inputs)
        wants = wanted(where, inputs) if where.projects and os.path.isfile(where.projects) else None
    except Refused as exc:
        unchecked.append("this Mac's repository lines could not be checked: %s." % exc)
        return findings, unchecked
    reading = load_reading(where.state)
    rows = reading["repositories"] if reading else []
    if wants is not None:
        unlinked = {row.get("path") for row in rows if "unlinked" in row}
        missing = [w["written"] for w in wants if w["path"] not in unlinked and not _own_line(lines, w["path"])]
        if missing:
            findings.append("%d of the %d checkouts this Mac keeps auto mode lines for (its project list, and what its own file adds) "
                            "%s no Trusted repo line of %s own in autoMode.environment (%s), so the auto mode check is not told what "
                            "GitHub says of %s. `%s` shows the lines it would write and saves nothing without a yes."
                            % (len(missing), len(wants), "has" if len(missing) == 1 else "have", "its" if len(missing) == 1 else "their",
                               ", ".join("`%s`" % p for p in missing), "it" if len(missing) == 1 else "them", command()))
        strays = [line for line in lines if line.startswith("**" + REPO_LABEL) and not any(_own_line([line], w["path"]) for w in wants)]
        if strays:
            one = len(strays) == 1
            findings.append("%d Trusted repo line%s in autoMode.environment (%s) %s for no checkout this Mac keeps auto mode lines for, "
                            "so nothing checks %s against GitHub. `%s` shows the list without %s and saves nothing without a yes."
                            % (len(strays), "" if one else "s", ", ".join((label_of(s) or REPO_LABEL)[len(REPO_LABEL):] or "unnamed" for s in strays),
                               "is" if one else "are", "it" if one else "them", command(), "it" if one else "them"))
    if not where.state:
        return findings, unchecked
    t = now()
    overdue = _overdue(where.state, t)
    if overdue:
        days, cause = overdue
        if reading is None:
            unchecked.append("GitHub has never been read for this Mac's auto mode lines, though a read has been due for %d days (%s), "
                             "so those lines have not been checked against it. `%s --read` tries now and says why."
                             % (days, cause, command()))
        else:
            unchecked.append("could not read GitHub for %d days (last read %s; %s), so auto mode's repository lines on this Mac "
                             "have not been checked against it since. `%s --read` tries now and says why."
                             % (days, when(reading["read_at"]), cause, command()))
    if reading is None:
        return findings, unchecked
    in_scope = None if wants is None else {w["path"] for w in wants}
    viewer, own_bypass = reading.get("viewer"), inputs.get("own_approval_bypass")
    if inputs.get("account") and viewer != inputs["account"]:
        # A reading kept before the account was recorded: what it says the account may bypass is
        # about another account, so no line is judged by it.
        unchecked.append("GitHub was read as %s at the last read (%s), and %s says this Mac's lines are written for %s, so no line "
                         "was checked against that reading. `%s --read` reads again, as the account gh is signed in as."
                         % (viewer or "an account it did not name", when(reading["read_at"]), where.inputs, inputs["account"], command()))
        return findings, unchecked
    differing, undecided, compared = [], False, []
    for row in rows:
        if in_scope is not None and row.get("path") not in in_scope:
            continue
        if "unread" in row and isinstance(row.get("unread_since"), int) and t - row["unread_since"] >= STALE_DAYS * DAY:
            unchecked.append("could not read %s from GitHub for %d days (%s), so its line has not been checked."
                             % (row.get("slug"), (t - row["unread_since"]) // DAY, row["unread"]))
        if "facts" not in row:
            continue
        compared.append(row)
        line = _own_line(lines, row["path"])
        if line is None:
            continue
        try:
            differs = _against_github(line, row["facts"], viewer, own_bypass)
        except NeedChoice:
            undecided = True
            continue
        if differs:
            differing.append("%s (%s)" % (row["facts"]["slug"], "; ".join(differs)))
    # The three lines written from every repository together can be built again only when the
    # reading holds every repository this Mac wants a line for.
    whole = wants is None or all(any(r.get("path") == w["path"] and ("facts" in r or "unlinked" in r) for r in rows) for w in wants)
    if compared and whole and all(_own_line(lines, r["path"]) for r in compared):
        for label, line in summary_lines(compared, day_of(reading["read_at"])).items():
            have = next((l for l in lines if label_of(l) == label), None)
            if have is None or _undated(have) != _undated(line):
                differing.append("the %s line" % label)
    if differing:
        findings.append("auto mode's lines on this Mac no longer match what GitHub said at the last read (%s): %s. "
                        "`%s` shows the corrected lines and saves nothing without a yes."
                        % (when(reading["read_at"]), "; ".join(differing), command()))
    if undecided:
        unchecked.append('what each default branch requires could not be checked: %s does not record own_approval_bypass ("say" or "leave out").'
                         % where.inputs)
    return findings, unchecked


def _overdue(state, t):
    """(whole days, why) once a read has been due for STALE_DAYS with none that worked, else None.

    Counted from asked-since, which is written when a read falls due or fails and dropped by a read
    that works, never from the age of the last reading: a Mac nobody used for a week had no read to
    fail, and its first prompt back starts one. A try that failed counts only once it was made
    after the days ran out, for the same reason."""
    try:
        with open(os.path.join(state, "asked-since"), encoding="utf-8", errors="replace") as fh:
            since = int(fh.read().strip())
    except (OSError, ValueError):
        return None
    if t - since < STALE_DAYS * DAY:
        return None
    attempt = _load(os.path.join(state, "attempt.local.json")) or {}
    last = attempt.get("at") if isinstance(attempt.get("at"), int) else None
    if last is None or last < since:
        return (t - since) // DAY, ("a read fell due on %s and none has been tried since, so the daily read is not starting; "
                                    "what it last printed is in %s" % (when(since), os.path.join(state, "read.log")))
    if attempt.get("ok") or last - since < STALE_DAYS * DAY:
        return None
    # Without the time of the try: the caller says a notice once per distinct wording, and a try
    # is made every hour.
    return (t - since) // DAY, "the last try said: %s" % (attempt.get("why") or "no reason recorded")


# ---------------------------------------------------------------------------------------------
# The command.

def _say(text=""):
    sys.stdout.write(text + "\n")


def _note(text):
    sys.stderr.write("%s: %s\n" % (NAME, text))


def _identity(current, proposed):
    import hashlib
    return hashlib.sha256(json.dumps([current, proposed], ensure_ascii=False).encode("utf-8", "surrogatepass")).hexdigest()[:12]


def _read_only(where):
    """The daily read: keeps what GitHub said, or records why it could not be read."""
    try:
        _, _, data = read_settings(where.settings) if os.path.exists(where.settings) else (None, None, {})
        if environment_of(data) is None:
            keep_reading(where.state, {"read_at": now(), "viewer": None, "repositories": []})
            _say("%s holds no autoMode.environment list, so there is nothing to read GitHub for." % where.settings)
            return 0
        inputs = read_inputs(where.inputs)
    except Refused as exc:
        record_attempt(where.state, False, str(exc))
        _note(str(exc))
        return 2
    try:
        reading = take_reading(where, inputs)
    except Refused as exc:
        record_attempt(where.state, False, str(exc))
        _note(str(exc))
        return 2
    except Unread as exc:
        _note("could not read GitHub: %s. The last answers it gave are kept." % exc)
        return 3
    rows = reading["repositories"]
    _say("Read GitHub at %s: %d of %d repositories answered." % (when(reading["read_at"]), sum("facts" in r for r in rows),
                                                              sum("slug" in r for r in rows)))
    for row in rows:
        if "unread" in row:
            _say("could not read %s: %s" % (row["slug"], row["unread"]))
    return 0


def main(argv=None):
    import argparse
    parser = argparse.ArgumentParser(prog=NAME, description="Writes this Mac's repository lines in autoMode.environment "
                                     "from its own project list and GitHub. Shows the diff; saves only with --yes ID.")
    parser.add_argument("--yes", nargs="?", const="", metavar="ID", help="save exactly the list shown under ID")
    parser.add_argument("--list", action="store_true", help="print the list it would write, as JSON, and save nothing")
    parser.add_argument("--read", action="store_true", help="the daily read alone: keep what GitHub said")
    parser.add_argument("--mark", metavar="FILE", help="with --read: a file to remove once the read has ended")
    for name in ("settings", "projects", "inputs", "state"):
        parser.add_argument("--" + name, metavar="FILE" if name != "state" else "FOLDER")
    args = parser.parse_args(argv)
    # A settings file can spell a lone surrogate, which no encoder writes; replaced, the line is
    # still printed rather than lost to a traceback.
    sys.stdout.reconfigure(errors="replace")
    sys.stderr.reconfigure(errors="replace")
    where = Where(args.settings, args.projects, args.inputs, args.state)
    if args.read:
        try:
            return _read_only(where)
        finally:
            if args.mark and os.path.exists(args.mark):
                os.unlink(args.mark)
    try:
        raw, text, data = read_settings(where.settings)
        current = environment_of(data)
        if current is None:
            _say("%s holds no autoMode.environment list, so there is nothing here to correct, and this command does not make one."
                 % where.settings)
            return 0
        inputs = read_inputs(where.inputs)
        wants = wanted(where, inputs)
        try:
            reading = take_reading(where, inputs)
        except Unread as exc:
            _note("could not read GitHub: %s. No line was built and nothing was changed." % exc)
            return 3
        notes = ["No line for `%s`: %s." % (row["written"], row["unlinked"]) for row in reading["repositories"] if "unlinked" in row]
        unread = ["%s (%s)" % (row["slug"], row["unread"]) for row in reading["repositories"] if "unread" in row]
        if unread:
            _note("could not read %d of %d repositories from GitHub: %s. No line was built and nothing was changed."
                  % (len(unread), sum("slug" in r for r in reading["repositories"]), "; ".join(unread)))
            return 3
        repos = repos_of(reading, wants)
        if not repos:
            for note in notes:
                _say(note)
            _say("This Mac's project list names no checkout with a GitHub origin, so there is no line to write.")
            return 0
        builtin, why = builtin_lines()
        if builtin is None:
            notes.append("The built in lines could not be read (%s), so a word for word copy of one, if the list holds any, is left in" % why)
        try:
            proposed, dropped = build(current, repos, reading["viewer"], inputs, builtin, day_of(reading["read_at"]))
        except NeedChoice:
            raise Refused('a ruleset here lets %s, the account sessions on this Mac run as, merge without its approval, and %s does '
                          'not record whether a line may say so. Add "own_approval_bypass": "say" or "own_approval_bypass": "leave out" '
                          'to that file, which is Dan\'s choice, and run this again' % (reading["viewer"], where.inputs))
        if args.list:
            _say(json.dumps(proposed, indent=2, ensure_ascii=False))
            return 0
        identity = _identity(current, proposed)
        _say("autoMode.environment in %s, against GitHub as read at %s (%d repositories)."
             % (where.settings, when(reading["read_at"]), len(repos)))
        _say("GitHub was read as %s, the account gh is signed in as on this Mac now. Every line below that says what "
             '"the account sessions on this Mac run as" may bypass or can change is about that account.%s'
             % (reading["viewer"], "" if inputs.get("account") else
                ' To hold every later read to it, record "account": "%s" in %s.' % (reading["viewer"], where.inputs)))
        for note in notes:
            _say(note)
        if proposed == current:
            _say("Nothing to change: every line this command owns is already what this Mac's project list and GitHub give.")
            return 0
        import difflib
        _say()
        for line in difflib.unified_diff([str(e) for e in current], [str(e) for e in proposed],
                                         "autoMode.environment now (%d lines)" % len(current),
                                         "autoMode.environment proposed (%d lines)" % len(proposed), n=0, lineterm=""):
            _say(line)
        _say()
        for line, reason in dropped:
            _say("Dropped: %s (%s)." % (label_of(line) or line, reason))
        kept = sum(1 for e in proposed if e in current)
        _say("%d lines kept word for word, %d written or changed, %d taken out." % (kept, len(proposed) - kept,
                                                                               sum(1 for e in current if e not in proposed)))
        if args.yes is None:
            import shlex
            # The same places again: an id is of the list these files gave, and of no other.
            places = "".join(" --%s %s" % (name, shlex.quote(getattr(args, name)))
                             for name in ("settings", "projects", "inputs", "state") if getattr(args, name))
            _say("Nothing was saved. To save exactly this list: %s%s --yes %s" % (command(), places, identity))
            return 0
        if args.yes != identity:
            raise Refused("--yes %s is not the id of the list shown above, which is %s, so nothing was saved. "
                          "The list or GitHub's answers changed since it was shown; read the diff above and save it by its own id"
                          % (args.yes or "(no id)", identity))
        kept_at = save(where, raw, spliced(text, data, proposed))
        _say("Saved. The file as it was is kept at %s" % kept_at)
        _say("To put it back: cp '%s' '%s'" % (kept_at, where.settings))
        _say("Then check what auto mode reads with `claude auto-mode config` and `claude auto-mode critique`.")
        return 0
    except Refused as exc:
        _note("%s." % str(exc).rstrip("."))
        return 2


if __name__ == "__main__":
    sys.exit(main())
