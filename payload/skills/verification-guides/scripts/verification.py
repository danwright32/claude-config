#!/usr/bin/env python3
"""The one reader of every verification file (claude-config#1528), shared with the merge check (#1529).

A project opts in to verification guides with its own `.claude/verification/areas.json`; this
repository holds no list of projects. Everything that READS one of the formats below lives here,
once, so the skill that writes them and the merge check that judges them cannot drift apart (L370,
L655). The merge check calls this file's CLI, or imports it, and never re-parses a format itself.

Formats, each versioned in its own `schema` field. A consumer accepts any record whose schema is
the major version it knows and ignores keys it does not, so an additive change never breaks it
(L255); a breaking change takes a new major version, which is refused by name.

  verification-areas/1    .claude/verification/areas.json, written by CREATE (see SKILL.md)
  guide (no version)      .claude/verification/guides/<area>.md, one of two fixed templates: by hand
                          (guide-template.md) or model check (model-check-template.md, #3471)
  verification-run/1      one fenced ```verification-run block per area in a PR comment
  verification-receipt/1  <home>/kept/<id>/receipt.json, written only by run_session.py (and
                          drives.jsonl beside it, one line per drive call), where the app a run
                          serves can write nothing. <home>/receipts/<id>/ holds a copy of each for
                          a person to read; a copy that differs is refused, never read (#5370)
  verification-rendered/1 <home>/kept/<id>/rendered.jsonl, one line per record `record render`
                          wrote, so the merge check can refuse a record edited after render (#1572)
  verification-tally/1    <home>/merge-tally/<owner>/<name>.jsonl, the merge check's warn tally (#1529)
  verification-screenshots/1  the `## Screenshots` block of a PR body, read by screenshots.py beside
                          this file, which owns that one format (#2516); its `screens`, `seeds` and
                          `screenshots` keys in areas.json are validated here with the rest

The merge check (#1529) is merge_check.py beside this file: it judges a pull request through these
readers and parses no format itself.

CLI (every refusal prints `verification: <kind>: <message>` on stderr, one line per problem):

  verification.py areas validate <areas.json> [--root <repo>]
  verification.py bucket <areas.json> [<path> ...]          paths on stdin when none are given
  verification.py guide check <guide.md>                    a by hand or a model check guide (#3471)
  verification.py guide stale <areas.json> <area> [--repo <checkout>]
                                                            a model check guide's owned files changed
                                                            since its Last checked commit, committed
                                                            or not: exit 9
  verification.py done-when                                 PR body on stdin
  verification.py record parse [--sha <40 hex>]             a comment body on stdin
  verification.py record render --pr-body <file>            a draft on stdin (see SKILL.md)
  verification.py receipt show <receipt id>                 the run's own record, as its runner kept it
  verification.py tally due [--mark]                        repositories due the switch to block question
  verification.py nonce
  verification.py whoami <nonce>

Exit codes, one per class of cause:
  0 ok  2 usage  3 not found (areas-missing, record-none, receipt-missing, agent-not-found)
  4 malformed or refused  5 ambiguous or held (record-held)  6 record-other-sha  7 bucket-unowned or bucket-ambiguous
  8 the run itself failed (run_session.py)  9 guide-stale (a model check to run again)

Env: VERIFICATION_HOME (default ~/.claude-verification, outside ~/.claude on purpose: the sync
mirrors ~/.claude to a public repository, and receipts hold screenshots of private apps), and
VERIFICATION_TRANSCRIPTS (default ~/.claude/projects) for whoami.
"""

import calendar
import contextlib
import errno
import fcntl
import hashlib
import ipaddress
import json
import os
import re
import secrets
import socket
import subprocess
import sys
import time

sys.dont_write_bytecode = True  # a module beside this one is carried by the sync: leave no cache (#2919)
import pinned  # noqa: E402

if __name__ == "__main__":
    # Before anything else beside this file is imported: the run a command names runs it (pinned.py).
    pinned.hand_off(__file__, sys.argv[1:], (("receipt", "show"),), render=True)

AREAS_SCHEMA = "verification-areas/1"
RUN_SCHEMA = "verification-run/1"
RECEIPT_SCHEMA = "verification-receipt/1"
RENDERED_SCHEMA = "verification-rendered/1"
AREAS_PATH = ".claude/verification/areas.json"

GUIDE_SECTIONS = ("Roles", "Reach", "State setup", "Checks", "Known traps")
# A model check guide (claude-config#3471): rules about the order things happen in, checked
# against a model written from the code. A guide is one kind or the other by its sections, the way
# a screen is web or native by its keys, and never both.
MODEL_GUIDE_SECTIONS = ("Rules", "Not covered", "Model", "Last checked", "Checks", "Known traps")
BY_HAND_ONLY = tuple(s for s in GUIDE_SECTIONS if s not in MODEL_GUIDE_SECTIONS)
MODEL_ONLY = tuple(s for s in MODEL_GUIDE_SECTIONS if s not in GUIDE_SECTIONS)
CHECKS_MIN, CHECKS_MAX = 3, 6
NOTE_MAX = 300

AREA_NAME = re.compile(r"^[a-z0-9][a-z0-9-]{0,62}\Z")
SHA_RE = re.compile(r"^[0-9a-f]{40}\Z")
RECEIPT_ID_RE = pinned.RECEIPT_ID_RE
AGENT_ID_RE = re.compile(r"^[A-Za-z0-9_-]{2,64}\Z")
CHECK_ID_RE = re.compile(r"^C[1-9][0-9]?\Z")
DONE_ID_RE = re.compile(r"^D[1-9][0-9]?\Z")
SHOT_RE = re.compile(r"^[A-Za-z0-9][A-Za-z0-9._-]{0,120}\.(png|jpg|jpeg)\Z")
NONCE_RE = re.compile(r"^vg-[0-9a-f]{16}\Z")
# A native screen's test, as xcodebuild's -only-testing names one (Target, Target/Class, or
# Target/Suite/function() in Swift Testing) and swift test's --filter accepts: segments of
# identifier characters joined by single slashes, the last optionally ending in (). Nothing a
# shell would read as anything but text (claude-config#2696).
NATIVE_TEST_RE = re.compile(r"^[A-Za-z_][A-Za-z0-9_.]{0,99}(/[A-Za-z_][A-Za-z0-9_.]{0,99}){0,2}(\(\))?\Z")
LOCAL_URL = re.compile(r"^http://(127\.0\.0\.1|localhost|\[::1\])(:[0-9]{1,5})?(/.*)?\Z")

COMMANDS_REQUIRED = ("stop", "drive")
COMMANDS_OPTIONAL = ("stamp", "native_shot", "setup")
NATIVE_SHOT_ENV = "VERIFICATION_NATIVE_SHOT"
# What a run needs to serve the app (claude-config#2951). Required unless the project is all native
# (a native screen and no web one), which has nothing to serve and gives all three or none.
SERVE_COMMANDS = ("serve", "ready")
SERVE_SETTINGS = ("url",) + tuple("commands." + c for c in SERVE_COMMANDS)
TIMEOUT_DEFAULTS = {"ready_s": 300, "ready_interval_s": 2, "max_run_s": 3600, "stop_s": 60, "egress_s": 30,
                    "setup_s": 600}
# The hosts a served app may always reach: this machine. areas.json's egress.allow adds to them,
# and a run's egress verdict is clean only when nothing outside the combined list was reached.
# commands.setup, which runs to its end before serve starts, is judged against a list of its own:
# these and egress.setup_allow. Neither list ever adds to the other, so a host setup may reach (a
# package registry) is one the served app may not, unless egress.allow names it too.
EGRESS_LOCAL_HOSTS = ("127.0.0.1", "localhost", "::1")
EGRESS_HOST = re.compile(r"^(?=.{1,253}\Z)[A-Za-z0-9](?:[A-Za-z0-9-]{0,61}[A-Za-z0-9])?"
                         r"(?:\.[A-Za-z0-9](?:[A-Za-z0-9-]{0,61}[A-Za-z0-9])?)*\Z")
EGRESS_VERDICTS = ("clean", "not-clean", "unmeasured")
# The two ways a run's egress is judged, by the names a project gives one in areas.json's
# egress.method and a receipt's egress field gives the one it was written under. The method that
# measures reads what the run connected to and judges it against the lists above. The method that
# refuses has the sandbox refuse every connection off this machine and measures nothing, so a
# project that asks for it may list no host but this machine (claude-config#5393).
EGRESS_MEASURE, EGRESS_REFUSE = "measure", "refuse"
EGRESS_METHODS = (EGRESS_MEASURE, EGRESS_REFUSE)
MODES = ("warn", "block")
UNREACHED = "unreached"
RESULTS = ("pass", "fail", UNREACHED)
RESULTS_SAID = "pass, fail or unreached"
BLAMES = ("code", "guide")

EXIT_BY_KIND = {
    "usage": 2,
    "areas-missing": 3, "record-none": 3, "receipt-missing": 3, "agent-not-found": 3, "run-copy-missing": 3, "run-copy-not-used": 3,
    "commit-missing": 3, "base-fetch-failed": 3,
    "agent-ambiguous": 5, "run-busy": 5, "record-held": 5, "head-running": 5, "base-running": 5,
    "record-other-sha": 6, "runs-not-one-version": 6, "base-is-head": 6,
    "bucket-unowned": 7, "bucket-ambiguous": 7,
    # a model check guide whose area has changed since it was last checked, or never checked
    "guide-stale": 9,
    # run_session.py: the run itself failed
    "ready-timeout": 8, "serve-stopped": 8, "serve-survived": 8, "serve-unconfirmed": 8, "supervisor-failed": 8,
    "supervisor-unconfirmed": 8, "group-unconfirmed": 8,
    "supervisor-hung": 8, "drive-failed": 8, "disk-full": 8, "start-error": 8, "start-cleanup-failed": 8,
    "egress-unavailable": 8, "run-not-kept": 8, "worktree-left": 8, "stop-command-not-run": 8,
    "setup-failed": 8, "left-running": 8, "head-stop-unclean": 8, "base-stop-unclean": 8,
}


class VerificationError(Exception):
    """One or more problems, each a (kind, message) pair. `code` is the exit code of the first."""

    def __init__(self, problems):
        if isinstance(problems, tuple):
            problems = [problems]
        self.problems = list(problems)
        super().__init__("; ".join("%s: %s" % p for p in self.problems))

    @property
    def code(self):
        return EXIT_BY_KIND.get(self.problems[0][0], 4)


def fail(kind, message):
    raise VerificationError((kind, message))


def one_line(s):
    return isinstance(s, str) and s.strip() != "" and "\n" not in s and "\r" not in s


def first_line(s):
    """The first line of a tool's output that holds anything, stripped; "" when none does."""
    return next((l.strip() for l in (s or "").splitlines() if l.strip()), "")


QUOTED_VALUE_MOST = 256
QUOTED_LOG_MOST = 4096
QUOTED_HOW_MOST = 2 * QUOTED_VALUE_MOST


def app_json(text):
    try:
        return json.loads(text)
    except RecursionError:
        raise ValueError("it holds lists or objects nested deeper than can be read") from None


def read_capped(f, name, most, part=None):
    if part not in (None, "start", "end"):
        raise ValueError("%r is not a part of a file: read the start, the end, or all of it" % (part,))
    size = os.fstat(f.fileno()).st_size
    if part == "end":
        f.seek(max(0, size - most))
    if part:
        return f.read(most)
    if size <= most:
        data = f.read(most)
        size = max(size, len(data), os.fstat(f.fileno()).st_size)
        if size <= most:
            return data
    raise OSError(errno.EFBIG, "%s is %d bytes, more than the %d a file of its kind may be, so it was not read"
                  % (name, size, most), name)


def quoted(value, most=QUOTED_VALUE_MOST, end=False, written=False):
    if isinstance(value, str) and not written:
        text = value
    else:
        try:
            text = repr(value)
        except RecursionError:
            text = "(a %s nested too deep to write out)" % type(value).__name__
    kept, size = [], 0
    for c in reversed(text) if end else text:
        piece = (c if c in "\n\t" or c.isprintable()
                 else c.encode("unicode_escape", errors="backslashreplace").decode("ascii", errors="replace"))
        if size + len(piece) > most:
            break
        kept.append(piece)
        size += len(piece)
    left = len(text) - len(kept)
    shown = "".join(reversed(kept) if end else kept)
    if not left:
        return shown
    count = "%d character%s" % (left, "" if left == 1 else "s")
    return "(%s before this left out) %s" % (count, shown) if end else "%s (%s more left out)" % (shown, count)


def verification_home():
    return pinned.home()


def receipts_root(home=None):
    """The folder every run's receipt folder is made in."""
    return os.path.join(home or verification_home(), "receipts")


def receipt_dir(receipt_id, home=None):
    if not isinstance(receipt_id, str) or not RECEIPT_ID_RE.match(receipt_id):
        fail("receipt-bad-id", "%r is not a receipt id (shape 20261022T230000Z-0123456-a1b2c3)" % receipt_id)
    return os.path.join(receipts_root(home), receipt_id)


def machine_name():
    """This Mac's short host name, the same spelling the receipt and the merge check compare."""
    return socket.gethostname().split(".")[0]


def utc_now():
    return time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime())


# ---------------------------------------------------------------------------------------------
# areas.json


def _glob_problem(glob):
    if not isinstance(glob, str) or glob.strip() == "":
        return "an empty pattern"
    if glob.startswith("/") or "\\" in glob:
        return "%r is not a repository relative POSIX path" % glob
    parts = glob.split("/")
    if any(p in ("", ".", "..") for p in parts):
        return "%r has an empty, . or .. segment" % glob
    if re.search(r"[\[\]{}]", glob):
        return "%r uses brackets or braces, which are not supported: list each pattern" % glob
    for p in parts:
        if "**" in p and p != "**":
            return "%r puts ** inside a segment; ** must be a whole segment" % glob
    return None


def glob_to_regex(glob):
    parts = glob.split("/")
    out = []
    for i, part in enumerate(parts):
        last = i == len(parts) - 1
        if part == "**":
            out.append(".*" if last else "(?:[^/]+/)*")
            continue
        seg = ""
        for ch in part:
            seg += "[^/]*" if ch == "*" else "[^/]" if ch == "?" else re.escape(ch)
        out.append(seg if last else seg + "/")
    return re.compile("^" + "".join(out) + r"\Z")


def glob_matches(glob, path):
    return bool(glob_to_regex(glob).match(path))


def _int_field(problems, where, value, minimum):
    if isinstance(value, bool) or not isinstance(value, (int, float)) or value < minimum:
        problems.append(("areas-bad-timeout", "%s must be a number of seconds of at least %s, not %r"
                         % (where, minimum, value)))
        return False
    return True


def parse_areas(text, root=None):
    """Validate areas.json text. Every problem is reported at once, each with its own kind (L11).

    `root` is the checkout the file belongs to; when given, each area's guide must exist there.
    Returns the document with `timeouts` filled from the defaults.
    """
    try:
        doc = app_json(text)
    except ValueError as e:
        fail("areas-not-json", "areas.json is not JSON: %s" % e)
    if not isinstance(doc, dict):
        fail("areas-not-object", "areas.json must be a JSON object, not %s" % type(doc).__name__)
    p = []
    schema = doc.get("schema")
    if schema is None:
        p.append(("areas-missing-key", "missing key: schema (want %r)" % AREAS_SCHEMA))
    elif schema != AREAS_SCHEMA:
        fail("areas-schema-unsupported", "schema %r is not %r, the version this reader knows"
             % (schema, AREAS_SCHEMA))

    for key, kind in (("mode", str), ("url", str), ("commands", dict), ("areas", list)):
        if key not in doc:
            if key != "url":  # settled with serve and ready, once the areas say whether anything is web
                p.append(("areas-missing-key", "missing key: %s" % key))
        elif not isinstance(doc[key], kind):
            p.append(("areas-wrong-type", "%s must be a %s" % (key, "list" if kind is list else
                                                               "object" if kind is dict else "string")))
    if isinstance(doc.get("mode"), str) and doc["mode"] not in MODES:
        p.append(("areas-bad-mode", "mode %r is not one of %s" % (doc["mode"], ", ".join(MODES))))
    if isinstance(doc.get("url"), str) and not LOCAL_URL.match(doc["url"]):
        p.append(("areas-url-not-local", "url %r is not http on this machine (127.0.0.1, localhost or [::1]):"
                  " a verification run never drives a deployment" % doc["url"]))

    cmds = doc.get("commands")
    if isinstance(cmds, dict):
        for name in COMMANDS_REQUIRED + SERVE_COMMANDS + COMMANDS_OPTIONAL:
            if name not in cmds:
                if name in COMMANDS_REQUIRED:
                    p.append(("areas-missing-key", "missing key: commands.%s" % name))
                continue
            if not isinstance(cmds[name], str):
                p.append(("areas-wrong-type", "commands.%s must be a string" % name))
            elif cmds[name].strip() == "":
                p.append(("areas-empty-command", "commands.%s is empty" % name))

    timeouts = dict(TIMEOUT_DEFAULTS)
    raw_t = doc.get("timeouts", {})
    if not isinstance(raw_t, dict):
        p.append(("areas-wrong-type", "timeouts must be an object"))
        raw_t = {}
    t_ok = True
    for key, value in raw_t.items():
        if key in TIMEOUT_DEFAULTS:
            minimum = 0.1 if key == "ready_interval_s" else 1
            t_ok = _int_field(p, "timeouts." + key, value, minimum) and t_ok
            timeouts[key] = value
    if t_ok and timeouts["max_run_s"] <= timeouts["ready_s"]:
        p.append(("areas-bad-timeout", "timeouts.max_run_s (%s) must be longer than timeouts.ready_s (%s)"
                  % (timeouts["max_run_s"], timeouts["ready_s"])))

    seeds = _parse_seeds(p, doc.get("seeds", {}))
    shots = doc.get("screenshots", {})
    if not isinstance(shots, dict):
        p.append(("areas-wrong-type", "screenshots must be an object"))
        shots = {}
    if shots.get("mode", "warn") not in MODES:
        p.append(("areas-bad-screenshots-mode", "screenshots.mode %r is not one of %s" % (shots.get("mode"), ", ".join(MODES))))

    names = set()
    native, web_areas = False, []
    for i, area in enumerate(doc.get("areas") if isinstance(doc.get("areas"), list) else []):
        where = "areas[%d]" % i
        if not isinstance(area, dict):
            p.append(("areas-wrong-type", "%s must be an object" % where))
            continue
        name = area.get("name")
        if not isinstance(name, str) or not AREA_NAME.match(name):
            p.append(("areas-bad-area-name", "%s name %r must be lower case letters, digits and hyphens" % (where, name)))
        elif name in names:
            p.append(("areas-duplicate-area", "area %r is defined twice" % name))
        else:
            names.add(name)
        guide = area.get("guide")
        if not isinstance(guide, str) or guide.startswith("/") or ".." in guide.split("/") or not guide.endswith(".md"):
            p.append(("areas-bad-guide-path", "%s guide %r must be a repository relative .md path" % (where, guide)))
        elif root is not None and not os.path.isfile(os.path.join(root, guide)):
            p.append(("areas-guide-missing", "%s guide %s does not exist in %s" % (where, guide, root)))
        owns = area.get("owns")
        if not isinstance(owns, list) or not owns:
            p.append(("areas-no-owns", "%s owns no files: give it at least one pattern" % where))
        else:
            for g in owns:
                why = _glob_problem(g)
                if why:
                    p.append(("areas-bad-glob", "%s owns %s" % (where, why)))
        kinds = _check_screens(p, where, area.get("screens", []), seeds)
        native |= "native" in kinds
        if "web" in kinds:
            web_areas.append(name if isinstance(name, str) else where)

    if native and isinstance(cmds, dict) and "native_shot" not in cmds:
        p.append(("areas-native-no-shot-command", "a screen is a native one (a test and a frame), and"
                  " commands.native_shot, the command that runs the offscreen test photographing it, is missing"))

    _check_serve_settings(p, doc, cmds, native, web_areas)

    exempt = doc.get("exempt", [])
    if not isinstance(exempt, list):
        p.append(("areas-wrong-type", "exempt must be a list"))
        exempt = []
    for i, ex in enumerate(exempt):
        where = "exempt[%d]" % i
        if not isinstance(ex, dict):
            p.append(("areas-wrong-type", "%s must be an object" % where))
            continue
        why = _glob_problem(ex.get("glob"))
        if why:
            p.append(("areas-bad-glob", "%s %s" % (where, why)))
        if not one_line(ex.get("why")):
            p.append(("areas-exempt-no-why", "%s needs a one line why: an exemption with no reason has no reviewer" % where))

    allow = list(EGRESS_LOCAL_HOSTS)
    egress = doc.get("egress", {})
    if not isinstance(egress, dict):
        p.append(("areas-wrong-type", "egress must be an object"))
        egress = {}
    _egress_hosts(p, egress, "allow", allow)
    setup_allow = list(EGRESS_LOCAL_HOSTS)
    _egress_hosts(p, egress, "setup_allow", setup_allow)
    sets_up = isinstance(cmds, dict) and "setup" in cmds
    if "setup_allow" in egress and not sets_up:
        p.append(("areas-setup-allow-no-setup", "egress.setup_allow lists the hosts commands.setup may reach, and"
                  " there is no commands.setup: nothing would ever be judged against it. Give the setup command, or"
                  " take the list out"))
    if sets_up and "serve" not in cmds:
        p.append(("areas-setup-no-serve", "commands.setup runs before commands.serve, and this project gives no"
                  " commands.serve, so setup would never be run"))
    method = egress_method(egress)
    if method is None:
        p.append(("areas-bad-egress-method", "egress.method %s is not a method: give %s, or leave it out for %s"
                  % (json.dumps(egress["method"]), " or ".join(json.dumps(m) for m in EGRESS_METHODS),
                     json.dumps(EGRESS_MEASURE))))
    elif method == EGRESS_REFUSE:
        for key, hosts in (("allow", allow), ("setup_allow", setup_allow)):
            outside = [host for host in hosts if not names_this_machine(host)]
            if outside:
                p.append(("areas-refuse-outside-host", "egress.method is %s, which refuses every connection off this"
                          " machine and can let no single host through (a sandbox profile can name this machine or"
                          " every host, and no one host), and egress.%s lists %s. Take %s off the list, or leave"
                          " egress.method out: the method that measures judges what was reached against the list"
                          % (json.dumps(EGRESS_REFUSE), key, ", ".join(outside),
                             "it" if len(outside) == 1 else "them")))

    if p:
        raise VerificationError(p)
    doc["timeouts"] = timeouts
    doc.setdefault("exempt", [])
    # setup_allow is there only for a project that sets up: one list for the app, one for setup.
    doc["egress"] = dict({k: val for k, val in egress.items() if k != "setup_allow"}, allow=allow, method=method,
                         **({"setup_allow": setup_allow} if sets_up else {}))
    doc["seeds"] = seeds
    # The screenshots block switch (claude-config#2516): present, and warn until it has been seen
    # working on real pull requests for a week.
    doc["screenshots"] = dict(shots, mode=shots.get("mode", "warn"))
    for area in doc["areas"]:
        area.setdefault("screens", [])
    return doc


def egress_method(field):
    """The method an egress field names, in areas.json or in a receipt: one of EGRESS_METHODS, or
    None when what it names is no method. A field that names none is of the method that measures:
    a project that never chose, and a receipt from before a run recorded its method."""
    if not isinstance(field, dict) or "method" not in field:
        return EGRESS_MEASURE
    method = field["method"]
    return method if isinstance(method, str) and method in EGRESS_METHODS else None


def names_this_machine(host):
    """Whether a listed host is this machine, by its name or as a loopback address. No lookup is made."""
    if host in EGRESS_LOCAL_HOSTS:
        return True
    try:
        return ipaddress.ip_address(host).is_loopback
    except ValueError:
        return False


def _egress_hosts(p, egress, key, hosts):
    """Add the hosts egress.<key> lists to `hosts`, in order and once each, with a problem for the
    key when it is no list and for each entry that is no bare host."""
    extra = egress.get(key, [])
    if not isinstance(extra, list):
        p.append(("areas-wrong-type", "egress.%s must be a list" % key))
        return
    for i, host in enumerate(extra):
        if not egress_host_ok(host):
            p.append(("areas-bad-egress-host", "egress.%s[%d] %r is not a host name or an IP address: give"
                      " the bare host, with no scheme, port, path or wildcard" % (key, i, host)))
        elif host not in hosts:
            hosts.append(host)


def sets_up(doc):
    """Whether a run of this parsed areas.json runs a setup command before serve (claude-config#5343)."""
    return "setup" in doc["commands"]


def serves(doc):
    """Whether a run of this parsed areas.json serves the app: false only for a project whose areas
    are all native and which gives no serve command (claude-config#2951)."""
    return "serve" in doc["commands"]


def _check_serve_settings(p, doc, cmds, native, web_areas):
    """url, commands.serve and commands.ready: what a run needs to serve the app (claude-config#2951).

    A project is all native when at least one of its screens is native and none is web; an area
    with no screens is neither. Such a project has nothing to serve, so the three are optional, but
    a run cannot serve without all three, so it gives all of them or none. Any other project needs
    all three: one with no native screen (web screens only, or none) is told key by key, as it
    always was, and one with a native screen is told which area made serving necessary.
    """
    # Given means the key is there: a null is the wrong type, already said, not also missing. With no
    # commands object, that is already said too, and only url is judged here.
    judged = SERVE_SETTINGS if isinstance(cmds, dict) else ("url",)
    present = [k for k in judged if k.split(".")[-1] in (doc if k == "url" else cmds)]
    missing = [k for k in judged if k not in present]
    if not missing:
        return
    if native and not web_areas:
        if present:
            p.append(("areas-serve-incomplete", "every area is native, so url, commands.serve and commands.ready"
                      " may all be left out, but a run cannot serve with only %s; missing: %s"
                      % (", ".join(present), ", ".join(missing))))
        return
    if not native:
        for k in missing:
            p.append(("areas-missing-key", "missing key: %s" % k))
        return
    p.append(("areas-web-needs-serve", "area %s has a web screen, a route on the served app, so the run must"
              " serve it; missing: %s" % (", ".join(repr(a) for a in web_areas), ", ".join(missing))))


def _parse_seeds(p, seeds):
    """The seeds screens are shot with, {name: {synthetic, why}} (claude-config#2516).

    `synthetic` true declares the seed made up, which is the only case a public repository may hold
    its pictures. The why is required either way, so a declaration always carries its reason (L540).
    """
    if not isinstance(seeds, dict):
        p.append(("areas-wrong-type", "seeds must be an object"))
        return {}
    for name, seed in seeds.items():
        if not AREA_NAME.match(name) or not isinstance(seed, dict) or not isinstance(seed.get("synthetic"), bool):
            p.append(("areas-bad-seed", "seeds.%s must be {\"synthetic\": true or false, \"why\": <one line>}, with a"
                      " lower case hyphenated name" % name))
        elif not one_line(seed.get("why")):
            p.append(("areas-seed-no-why", "seeds.%s needs a one line why: what the seed holds and where it comes from" % name))
    return seeds


def _check_screens(p, where, screens, seeds):
    """An area's screens: what its pull requests are pictured at (claude-config#2516, #2696).

    A web screen is a route on the served app, `path`, with an optional CSS selector `rows` and its
    `min_rows`. A native screen is an offscreen test, `test`, and the `frame` it draws, with an
    optional `min_rows` the test reports it drew. Returns the set of kinds its screens are, "web"
    and "native" (claude-config#2951).
    """
    kinds = set()
    if not isinstance(screens, list):
        p.append(("areas-wrong-type", "%s screens must be a list" % where))
        return kinds
    seen = set()
    for j, sc in enumerate(screens):
        at = "%s screens[%d]" % (where, j)
        if not isinstance(sc, dict):
            p.append(("areas-wrong-type", "%s must be an object" % at))
            continue
        name = sc.get("name")
        if not isinstance(name, str) or not AREA_NAME.match(name) or "__" in name:
            p.append(("areas-bad-screen", "%s name %r must be lower case letters, digits and single hyphens" % (at, name)))
        elif name in seen:
            p.append(("areas-bad-screen", "%s name %r is used twice in this area" % (at, name)))
        else:
            seen.add(name)
        seed = sc.get("seed")
        if not isinstance(seed, str) or seed not in seeds:
            p.append(("areas-unknown-seed", "%s seed %r is not declared in seeds" % (at, seed)))
        if "path" in sc and "test" in sc:
            p.append(("areas-bad-screen", "%s gives a path and a test: a screen is a route or a test, not both" % at))
        elif "test" in sc:
            kinds.add("native")
            _check_native_screen(p, at, sc)
        else:
            kinds.add("web")
            _check_web_screen(p, at, sc)
    return kinds


def _check_web_screen(p, at, sc):
    path = sc.get("path")
    if not isinstance(path, str) or not path.startswith("/") or not one_line(path) or " " in path:
        p.append(("areas-bad-screen", "%s path %r must be a route on the served app, starting with /" % (at, path)))
    rows, minimum = sc.get("rows"), sc.get("min_rows")
    if (rows is None) != (minimum is None):
        p.append(("areas-bad-screen", "%s gives rows and min_rows together or neither" % at))
    elif rows is not None and (not one_line(rows) or not _whole_at_least_one(minimum)):
        p.append(("areas-bad-screen", "%s rows must be a CSS selector and min_rows a whole number of at least 1" % at))


def _check_native_screen(p, at, sc):
    """A native screen (claude-config#2696): the offscreen test that photographs it, and its frame."""
    test = sc.get("test")
    if not isinstance(test, str) or not NATIVE_TEST_RE.fullmatch(test):
        p.append(("areas-bad-screen", "%s test %r must name the offscreen test that photographs it, as"
                  " Target, Target/Suite or Target/Suite/function()" % (at, test)))
    frame = sc.get("frame")
    if not isinstance(frame, str) or not AREA_NAME.fullmatch(frame) or "__" in frame:
        p.append(("areas-bad-screen", "%s frame %r must be the name the test draws it by, in lower case"
                  " letters, digits and single hyphens" % (at, frame)))
    if "rows" in sc:
        p.append(("areas-bad-screen", "%s is a native screen, which has no CSS selector: give min_rows alone,"
                  " and the test reports how many rows it drew" % at))
    elif "min_rows" in sc and not _whole_at_least_one(sc["min_rows"]):
        p.append(("areas-bad-screen", "%s min_rows %r must be a whole number of at least 1" % (at, sc["min_rows"])))


def _whole_at_least_one(n):
    return isinstance(n, int) and not isinstance(n, bool) and n >= 1


def egress_host_ok(host):
    """A bare host name or IP address, the only shape egress.allow accepts."""
    if not isinstance(host, str):
        return False
    try:
        ipaddress.ip_address(host)
        return True
    except ValueError:
        return bool(EGRESS_HOST.match(host))


def load_areas(path, root=None):
    try:
        with open(path, errors="strict") as f:
            text = f.read()
    except FileNotFoundError:
        fail("areas-missing", "%s does not exist: this project has not opted in to verification guides" % path)
    except OSError as e:
        fail("areas-unreadable", "%s could not be read: %s" % (path, e))
    return parse_areas(text, root=root)


def area_names(areas):
    return [a["name"] for a in areas["areas"]]


def bucket(areas, paths):
    """Put each path in exactly one bucket: `area:<name>` or `exempt`. Zero or two is named."""
    files, unowned, ambiguous, touched = [], [], [], []
    rules = [("area:" + a["name"], g) for a in areas["areas"] for g in a["owns"]]
    rules += [("exempt", ex["glob"]) for ex in areas.get("exempt", [])]
    compiled = [(b, glob_to_regex(g)) for b, g in rules]
    for path in paths:
        hits = []
        for b, rx in compiled:
            if rx.match(path) and b not in hits:
                hits.append(b)
        if len(hits) == 1:
            files.append({"path": path, "bucket": hits[0]})
            name = hits[0][len("area:"):] if hits[0].startswith("area:") else None
            if name and name not in touched:
                touched.append(name)
        else:
            files.append({"path": path, "bucket": None, "matches": hits})
            if hits:
                ambiguous.append({"path": path, "buckets": hits})
            else:
                unowned.append(path)
    return {"files": files, "unowned": unowned, "ambiguous": ambiguous, "touched_areas": touched}


# ---------------------------------------------------------------------------------------------
# guides


CHECK_LINE = re.compile(r"^\s*[-*]\s+\[(C[0-9]+)\]\s+(\S.*?)\s*\Z")


def _sections(text):
    out, current = {}, None
    for line in text.splitlines():
        m = re.match(r"^##\s+(.+?)\s*$", line)
        if m:
            current = m.group(1)
            out.setdefault(current, [])
        elif current is not None:
            out[current].append(line)
    return out


RULE_LINE = re.compile(r"^[-*]\s+\[(R[0-9]+)\]\s+(\S.*?)\s*\Z")
RULE_ID_RE = re.compile(r"^R[1-9][0-9]?\Z")
RULE_FIELD = re.compile(r"^\s+[-*]\s+(Good outcome|Approved by Dan):\s*(.*?)\s*\Z")
DATE_RE = re.compile(r"^\d{4}-\d{2}-\d{2}\Z")
LAST_FIELD = re.compile(r"^\s*[-*]\s+(Commit|Result):\s*(.*?)\s*\Z")


def _and(names, wrap="%s"):
    names = [wrap % n for n in names]
    return names[0] if len(names) == 1 else "%s and %s" % (", ".join(names[:-1]), names[-1])


def guide_kind(secs):
    """'model-check' when the guide has a section only that kind has, else 'by-hand'. A guide holding
    sections of both kinds is refused, so neither reading is a guess. The refusal says which
    headings are which kind's and what to do to each, since it can land on a by hand guide whose
    writer never meant a model check."""
    by_hand = [s for s in BY_HAND_ONLY if s in secs]
    model = [s for s in MODEL_ONLY if s in secs]
    if by_hand and model:
        fail("guide-mixed-kinds", "the guide has sections of a by hand guide (%s) and of a model check guide (%s): a"
             " guide is one kind. Only a model check guide has %s, and only a by hand guide has %s. To keep this a by"
             " hand guide, rename or remove %s. To keep it a model check guide (model-check-template.md), rename or"
             " remove %s"
             % (", ".join(by_hand), ", ".join(model), _and(MODEL_ONLY), _and(BY_HAND_ONLY),
                _and(model, "'## %s'"), _and(by_hand, "'## %s'")))
    return "model-check" if model else "by-hand"


def _parse_rules(p, lines):
    rules, seen, current = [], set(), None
    for line in lines:
        if not line.strip():
            continue
        m = RULE_LINE.match(line)
        if m and RULE_ID_RE.match(m.group(1)):
            current = None
            if m.group(1) in seen:
                p.append(("guide-duplicate-rule", "rule %s appears twice" % m.group(1)))
                continue
            seen.add(m.group(1))
            current = {"id": m.group(1), "text": m.group(2), "good_outcome": None, "approved": None}
            rules.append(current)
            continue
        f = RULE_FIELD.match(line)
        if f and current is not None:
            key = "good_outcome" if f.group(1) == "Good outcome" else "approved"
            current[key] = f.group(2) or None
            continue
        p.append(("guide-bad-rule-line", "a line under Rules is not '- [R<n>] <one sentence>' or one of its"
                  " indented 'Good outcome:' and 'Approved by Dan:' lines: %r" % line.strip()))
    if not rules and not any(k == "guide-bad-rule-line" for k, _ in p):
        p.append(("guide-no-rules", "the guide has no rule under Rules: a model check holds at least one"))
    for r in rules:
        if not r["good_outcome"]:
            p.append(("guide-rule-no-good-outcome", "%s has no 'Good outcome:' line, so a model where nothing"
                      " happens would pass it" % r["id"]))
        if not (r["approved"] and DATE_RE.match(r["approved"])):
            p.append(("guide-rule-not-approved", "%s has no 'Approved by Dan: <YYYY-MM-DD>' line: a rule is"
                      " modeled only once Dan has approved its sentence" % r["id"]))
    return rules


def _parse_last_checked(p, lines):
    got = {}
    for line in lines:
        m = LAST_FIELD.match(line)
        if m:
            got[m.group(1)] = m.group(2)
    commit, result = got.get("Commit", ""), got.get("Result", "")
    if not (commit == "never" or SHA_RE.match(commit)):
        p.append(("guide-bad-last-checked", "Last checked needs '- Commit: <40 hex>' or '- Commit: never', not %r" % commit))
    if not result:
        p.append(("guide-bad-last-checked", "Last checked needs '- Result: <one line>'"))
    return {"commit": None if commit == "never" else commit, "result": result}


def parse_guide(text):
    """A by hand guide's title, kind and checks, and a refusal for a guide of any other kind.

    This is the name a caller written before model check guides existed asks by, and such a caller
    judges whatever it is handed as a by hand guide. The sync can hold one file of the skill back,
    so that caller can sit beside this file: it must get a refusal for a model check guide, as it
    always did, never a guide to pass on a run record. A caller that knows both kinds asks
    parse_guide_of_either_kind."""
    guide = _parse_guide(text)
    if guide["kind"] != "by-hand":
        fail("guide-kind-not-asked-for", "the guide is a model check guide, and what read it takes by hand guides only."
             " When that is the merge check, the verification-guides skill's files on this Mac are not all one"
             " version: run the config sync and try again")
    return guide


def parse_guide_of_either_kind(text):
    """A guide's kind and checks, in order, for a caller that reads `kind` before it judges. A by
    hand guide has the template's five sections; a model check guide (claude-config#3471) has
    model-check-template.md's six, with its rules, each approved by Dan, and the commit it was last
    checked against."""
    return _parse_guide(text)


def _parse_guide(text):
    p = []
    secs = _sections(text)
    kind = guide_kind(secs)
    for s in (MODEL_GUIDE_SECTIONS if kind == "model-check" else GUIDE_SECTIONS):
        if s not in secs:
            p.append(("guide-missing-section", "the guide has no '## %s' section" % s))
    extra = {}
    if kind == "model-check":
        extra["rules"] = _parse_rules(p, secs.get("Rules", []))
        for s in ("Not covered", "Model"):
            if s in secs and not any(l.strip() for l in secs[s]):
                p.append(("guide-empty-section", "the guide's '## %s' section is empty" % s))
        if "Last checked" in secs:
            extra["last_checked"] = _parse_last_checked(p, secs["Last checked"])
    checks, seen = [], set()
    for line in secs.get("Checks", []):
        if not line.strip():
            continue
        m = CHECK_LINE.match(line)
        if not m or not CHECK_ID_RE.match(m.group(1)):
            p.append(("guide-bad-check-line", "a line under Checks is not '- [C<n>] <one sentence>': %r" % line.strip()))
            continue
        cid = m.group(1)
        if cid in seen:
            p.append(("guide-duplicate-check", "check %s appears twice" % cid))
            continue
        seen.add(cid)
        checks.append({"id": cid, "text": m.group(2)})
    if "Checks" in secs and not (CHECKS_MIN <= len(checks) <= CHECKS_MAX):
        p.append(("guide-check-count", "the guide has %d checks; a guide holds %d to %d"
                  % (len(checks), CHECKS_MIN, CHECKS_MAX)))
    if p:
        raise VerificationError(p)
    title = next((l[2:].strip() for l in text.splitlines() if l.startswith("# ")), "")
    return dict({"title": title, "kind": kind, "checks": checks}, **extra)


def load_guide(path):
    try:
        with open(path, errors="strict") as f:
            return parse_guide_of_either_kind(f.read())
    except FileNotFoundError:
        fail("guide-missing", "%s does not exist" % path)


def _git_paths(repo, what, args):
    """The NUL separated paths one git command prints, as bytes; git-failed, naming the command,
    when it exits anything but 0, so a compare that did not run is never read as no change."""
    r = subprocess.run(["git", "-C", repo] + args, capture_output=True, timeout=120)
    if r.returncode != 0:
        fail("git-failed", "%s failed in %s: %s" % (what, repo, first_line(r.stderr.decode("utf-8", "replace"))))
    return r.stdout


def guide_stale(areas_path, area_name, repo):
    """Whether a model check guide must be checked again (claude-config#3471): the files its area
    owns that differ from the commit the guide was last checked against in the working tree of
    `repo`, in its HEAD or in its index, and the new ones git does not track yet. Stale is the
    stricter answer, so one difference in any of them is enough.
    Returns {"area", "last_checked", "changed"}; raises guide-stale when anything changed or the
    guide was never checked, so a caller cannot read a stale guide as a current one."""
    doc = load_areas(areas_path)
    area = next((a for a in doc["areas"] if a["name"] == area_name), None)
    if area is None:
        fail("usage", "areas.json has no area named %s (it has %s)" % (area_name, ", ".join(area_names(doc))))
    guide = load_guide(os.path.join(repo, area["guide"]))
    if guide["kind"] != "model-check":
        fail("guide-not-model-check", "%s is a %s guide; only a model check guide records the commit it was"
             " last checked against" % (area["guide"], guide["kind"]))
    commit = guide["last_checked"]["commit"]
    if commit is None:
        fail("guide-stale", "%s has never been checked (Last checked says never): run its model check" % area["guide"])
    try:
        # Asked first, so a folder git cannot read is not reported as a commit to fetch.
        inside = subprocess.run(["git", "-C", repo, "rev-parse", "--git-dir"], capture_output=True, timeout=60)
        if inside.returncode != 0:
            fail("repo-not-git", "git does not read %s as a checkout (%s), so nothing there can be compared against %s:"
                 " pass the project's checkout as --repo"
                 % (repo, first_line(inside.stderr.decode("utf-8", "replace")) or "git rev-parse said nothing", commit[:7]))
        known = subprocess.run(["git", "-C", repo, "cat-file", "-e", commit + "^{commit}"],
                               capture_output=True, timeout=60)
        if known.returncode != 0:
            fail("commit-missing", "%s was last checked against %s, which this checkout does not hold: fetch it,"
                 " or run the model check again" % (area["guide"], commit))
        # --no-renames: a file moved out of the area is listed by its old path, which the area owns.
        diff = ["diff", "--no-renames", "--name-only", "-z"]
        # The working tree: code on disk that differs from the checked commit is unchecked whether
        # or not it is committed.
        on_disk = _git_paths(repo, "git diff %s" % commit[:7], diff + [commit, "--"])
        # HEAD is what gets pushed and merged, and the index is what the next commit holds. Either
        # can differ from the checked commit while the copy on disk was set back to it.
        committed = _git_paths(repo, "git diff %s HEAD" % commit[:7], diff + [commit, "HEAD", "--"])
        staged = _git_paths(repo, "git diff --cached %s" % commit[:7], diff + ["--cached", commit, "--"])
        # A file git does not track yet is in no diff. One git ignores is in no commit either, so no
        # model was written from it, and it is left out.
        new = _git_paths(repo, "git ls-files --others", ["ls-files", "--others", "--exclude-standard", "--full-name", "-z"])
    except (OSError, subprocess.TimeoutExpired) as e:
        fail("git-failed", "git could not be run in %s to compare against %s: %s" % (repo, commit[:7], e))
    paths = []
    for raw in (on_disk + committed + staged + new).split(b"\0"):
        try:
            paths.append(raw.decode("utf-8", "strict"))
        except UnicodeDecodeError:
            # Refused under its own name: the byte is in a path git printed, not in a file read here.
            fail("path-not-utf8", "git lists a changed path whose name is not UTF-8, %r, so whether %s owns it cannot be"
                 " told and the guide is not read as current: rename that path" % (raw, area_name))
    changed = sorted({x for x in paths if x and any(glob_matches(g, x) for g in area["owns"])})
    out = {"area": area_name, "last_checked": commit, "changed": changed}
    if changed:
        print(json.dumps(out, indent=2))
        fail("guide-stale", "%s owns files changed since %s, its last check: %s"
             % (area_name, commit[:7], ", ".join(changed)))
    return out


# ---------------------------------------------------------------------------------------------
# a PR body's ## Done when


def done_when_items(body):
    """The `## Done when` list of a PR body, numbered D1.. in order. No section is no items."""
    items, inside = [], False
    for line in (body or "").replace("\r\n", "\n").splitlines():
        if re.match(r"^#{1,6}\s", line):
            inside = bool(re.match(r"^##\s+Done when\s*$", line, re.I))
            continue
        if not inside:
            continue
        m = re.match(r"^\s*[-*]\s+(?:\[[ xX]\]\s+)?(\S.*?)\s*$", line)
        if m:
            items.append({"id": "D%d" % (len(items) + 1), "text": m.group(1)})
    return items


# ---------------------------------------------------------------------------------------------
# run records


FENCE_OPEN = "```verification-run"
FENCE_CLOSE = "```"


def _check_items(p, rec, key, id_re, need_blame):
    items = rec.get(key)
    if not isinstance(items, list):
        p.append(("record-bad-field", "%s must be a list" % key))
        return []
    if key == "checks" and not items:
        p.append(("record-no-checks", "a record with no checks verifies nothing"))
    ids = set()
    for i, it in enumerate(items):
        where = "%s[%d]" % (key, i)
        if not isinstance(it, dict):
            p.append(("record-bad-field", "%s must be an object" % where))
            continue
        cid = it.get("id")
        if not isinstance(cid, str) or not id_re.match(cid):
            p.append(("record-bad-field", "%s id %r is malformed" % (where, cid)))
        elif cid in ids:
            p.append(("record-duplicate-id", "%s %s appears twice" % (key, cid)))
        else:
            ids.add(cid)
        if not one_line(it.get("text")):
            p.append(("record-bad-field", "%s text must be one non empty line" % where))
        result = it.get("result")
        if result not in RESULTS:
            p.append(("record-bad-result", "%s result %r is not %s" % (where, result, RESULTS_SAID)))
        note = it.get("note")
        if not one_line(note) or len(note) > NOTE_MAX:
            p.append(("record-bad-note", "%s note must be one non empty line of at most %d characters" % (where, NOTE_MAX)))
        blame = it.get("blame")
        if need_blame:
            if result == "fail" and blame not in BLAMES:
                p.append(("record-missing-blame", "%s failed, so it must say whether the code or the guide is wrong"
                          " (blame: code or guide), not %r" % (where, blame)))
            if result == "pass" and blame is not None:
                p.append(("record-blame-on-pass", "%s passed, so it carries no blame" % where))
            if result == UNREACHED and blame is not None:
                p.append(("record-blame-on-unreached", "%s was not reached, so nothing was learned of the code or the"
                          " guide and it carries no blame" % where))
    return [it for it in items if isinstance(it, dict)]


def proposed_checks(judged, own, forked):
    was, now, then = ({c["id"]: c["text"] for c in checks} for checks in (judged, own, forked))
    return [{"id": cid, "old": was.get(cid), "new": now.get(cid)}
            for cid in sorted(set(was) | set(now), key=lambda c: int(c[1:]))
            if now.get(cid) not in (was.get(cid), then.get(cid))]


def _proposed_problems(items):
    if not isinstance(items, list):
        return [("record-bad-field", "proposed must be a list")]
    p, ids = [], set()
    for i, it in enumerate(items):
        where = "proposed[%d]" % i
        cid = it.get("id") if isinstance(it, dict) else None
        if not isinstance(cid, str) or not CHECK_ID_RE.match(cid) or cid in ids:
            p.append(("record-bad-proposed", "%s must name one check, once" % where))
            continue
        ids.add(cid)
        old, new = it.get("old"), it.get("new")
        if not {"old", "new", "result", "note"} <= set(it) or old == new or not all(t is None or one_line(t) for t in (old, new)):
            p.append(("record-bad-proposed", "%s needs old, new, result and note, with one line old and new that differ,"
                      " or null for the side that has no such check" % where))
        said = (it.get("result"), it.get("note"))
        if said != (None, None) if new is None else (
                said[0] not in RESULTS or not one_line(said[1]) or len(said[1]) > NOTE_MAX):
            p.append(("record-bad-proposed", "%s needs a result of %s and a note of one line of at most %d"
                      " characters, and neither for a check the branch takes out" % (where, RESULTS_SAID, NOTE_MAX)))
    return p


def _picture_names(names):
    return (isinstance(names, list) and all(isinstance(n, str) and SHOT_RE.match(n) for n in names)
            and len(set(names)) == len(names))


def _pictures_problem(said):
    if not isinstance(said, dict) or type(said.get("due")) is not int or said["due"] < 0 or "owed" not in said:
        return "pictures must be an object with due, a whole number of 0 or more, and owed"
    owed = said["owed"]
    if owed is None:
        return None
    if not isinstance(owed, dict):
        return "pictures.owed must be null or an object with why, not_listed and published"
    if not _picture_names(owed.get("not_listed")) or len(owed["not_listed"]) > said["due"]:
        return "pictures.owed.not_listed must name, once each, no more plain picture files than pictures.due"
    if not isinstance(owed.get("published"), bool):
        return "pictures.owed.published must be true or false"
    if not one_line(owed.get("why")) or len(owed["why"]) > NOTE_MAX:
        return "pictures.owed.why must be one line of at most %d characters" % NOTE_MAX
    if owed["published"] and not owed["not_listed"]:
        return "pictures.owed names no picture left out of the record and says they are published, so none is owed"
    return None


def validate_record(rec):
    """Raise VerificationError naming every problem with one record; return it with `passed` added."""
    if not isinstance(rec, dict):
        fail("record-bad-field", "a record must be a JSON object")
    schema = rec.get("schema")
    if schema != RUN_SCHEMA:
        if isinstance(schema, str) and schema.startswith("verification-run/"):
            fail("record-schema-unsupported", "schema %r is not %r, the version this reader knows" % (schema, RUN_SCHEMA))
        fail("record-missing-key" if schema is None else "record-bad-field", "schema must be %r" % RUN_SCHEMA)
    p = []
    for key in ("area", "head_sha", "receipt_id", "machine", "runner_agent_id", "checks", "done_when",
                "screenshots", "guide_edits"):
        if key not in rec:
            p.append(("record-missing-key", "missing key: %s" % key))
    shapes = (("area", AREA_NAME), ("head_sha", SHA_RE), ("receipt_id", RECEIPT_ID_RE),
              ("runner_agent_id", AGENT_ID_RE))
    for key, rx in shapes:
        if key in rec and not (isinstance(rec[key], str) and rx.match(rec[key])):
            p.append(("record-bad-field", "%s %r is malformed" % (key, rec[key])))
    if "machine" in rec and not one_line(rec["machine"]):
        p.append(("record-bad-field", "machine must be one non empty line"))
    checks = _check_items(p, rec, "checks", CHECK_ID_RE, True) if "checks" in rec else []
    if "done_when" in rec:
        _check_items(p, rec, "done_when", DONE_ID_RE, False)
    shots = rec.get("screenshots", [])
    if not isinstance(shots, list):
        p.append(("record-bad-field", "screenshots must be a list"))
        shots = []
    for s in shots:
        if not isinstance(s, str) or not SHOT_RE.match(s):
            p.append(("record-bad-screenshot", "screenshot %r must be a plain .png or .jpg file name beside the receipt" % (s,)))
    if len(set(x for x in shots if isinstance(x, str))) != len(shots):
        p.append(("record-bad-screenshot", "a screenshot is named twice"))
    if "pictures" in rec and _pictures_problem(rec["pictures"]):
        p.append(("record-bad-pictures", _pictures_problem(rec["pictures"])))
    edits = rec.get("guide_edits", [])
    if not isinstance(edits, list):
        p.append(("record-bad-field", "guide_edits must be a list"))
        edits = []
    # Only string ids go in the set: a list or object as an id is already named as record-bad-field,
    # and must not crash the membership tests below.
    check_ids = {c.get("id") for c in checks if isinstance(c.get("id"), str)}
    edited = set()
    for i, e in enumerate(edits):
        where = "guide_edits[%d]" % i
        if not isinstance(e, dict) or not isinstance(e.get("check_id"), str) or e["check_id"] not in check_ids:
            p.append(("record-bad-guide-edit", "%s must name a check in this record" % where))
            continue
        if not all(one_line(e.get(k)) for k in ("old", "new", "why")) or e["old"] == e["new"]:
            p.append(("record-bad-guide-edit", "%s needs one line old, new and why, and new must differ from old" % where))
            continue
        edited.add(e["check_id"])
    for c in checks:
        if c.get("blame") == "guide" and c.get("result") != UNREACHED and isinstance(c.get("id"), str) and c["id"] not in edited:
            p.append(("record-guide-blame-without-edit", "check %s is blamed on the guide, so the record must carry"
                      " the guide edit (old check, new check, why)" % c.get("id")))
    if rec.get("guide_from") is not None and not (isinstance(rec["guide_from"], str) and SHA_RE.match(rec["guide_from"])):
        p.append(("record-bad-field", "guide_from %r is malformed" % (rec["guide_from"],)))
    p.extend(_proposed_problems(rec.get("proposed", [])))
    if p:
        raise VerificationError(p)
    out = dict(rec)
    out["passed"] = all(c["result"] == "pass" for c in rec["checks"]) and \
        all(d["result"] == "pass" for d in rec["done_when"])
    return out


def record_blocks(body):
    """The text of every ```verification-run block in a comment body, in order."""
    blocks, cur = [], None
    for line in (body or "").replace("\r\n", "\n").split("\n"):
        if cur is None:
            if line.strip() == FENCE_OPEN:
                cur = []
        elif line.strip() == FENCE_CLOSE:
            blocks.append("\n".join(cur))
            cur = None
        else:
            cur.append(line)
    if cur is not None:
        blocks.append("\n".join(cur))
    return blocks


def read_block(text, index=0):
    """One ```verification-run block's text, read: (record or None, problems, area or None).

    The area of a block that fails validation is kept when it can be read, so a reader choosing the
    newest record for an area can tell that its newest block is broken rather than absent (L10).
    """
    try:
        obj = json.loads(text)
    except ValueError as e:
        return None, [("record-not-json", "block %d is not JSON: %s" % (index, e))], None
    area = obj.get("area") if isinstance(obj, dict) and isinstance(obj.get("area"), str) else None
    try:
        return validate_record(obj), [], area
    except VerificationError as e:
        return None, e.problems, area


def comment_records(bodies):
    """Every block across a pull request's comments, oldest first, valid or not (claude-config#1529).

    Each entry is {comment, block, record, errors, area}: `record` is the validated record (with
    `passed`) or None, `errors` its problems, `area` the area it names when that can be read.
    """
    out = []
    for ci, body in enumerate(bodies):
        for bi, text in enumerate(record_blocks(body)):
            rec, errors, area = read_block(text, bi)
            out.append({"comment": ci, "block": bi, "record": rec, "errors": errors,
                        "area": rec["area"] if rec else area})
    return out


def parse_comment(body, sha=None):
    """Every record in one comment: the valid ones, and each invalid block with its problems.

    A malformed block is reported, never skipped, so a broken newest record reads as broken and not
    as absent (L10). With `sha`, `matching` holds the valid records made at that head.
    """
    blocks = record_blocks(body)
    if not blocks:
        fail("record-none", "the comment holds no ```verification-run block")
    records, invalid = [], []
    for i, text in enumerate(blocks):
        rec, errors, _area = read_block(text, i)
        if rec is None:
            invalid.append({"index": i, "errors": errors})
            continue
        if sha is not None:
            rec["sha_matches"] = rec["head_sha"] == sha
        records.append(rec)
    out = {"records": records, "invalid": invalid}
    if sha is not None:
        out["matching"] = [r for r in records if r["sha_matches"]]
    return out


def _json_for_fence(obj):
    # A backtick inside a string could close the fence early, so each one is written as JSON's own
    # unicode escape for it (backslash, u, 0060), which any JSON reader decodes to the same string.
    return json.dumps(obj, indent=2, ensure_ascii=False).replace("`", "\\u0060")


def _cell(s):
    return s.replace("|", "\\|")


def _said(result):
    return "not reached" if result == UNREACHED else result or ""


def _pictures_owed_said(pictures):
    owed = pictures["owed"]
    said = ["Pictures owed: %s." % owed["why"].strip().rstrip(".")]
    if owed["not_listed"]:
        said.append("%d of the %d head pictures this area owes are not among this record's screenshots: %s."
                    % (len(owed["not_listed"]), pictures["due"], ", ".join(owed["not_listed"])))
    if not owed["published"]:
        said.append("No `## Screenshots` section was written from this run, so the pull request's description is"
                    " not known to show them.")
    return " ".join(said)


def _render_area(rec):
    n_pass = sum(1 for c in rec["checks"] if c["result"] == "pass")
    owed = (rec.get("pictures") or {}).get("owed")
    lines = ["### %s: %d of %d checks pass%s" % (rec["area"], n_pass, len(rec["checks"]),
                                                 ", pictures owed" if owed else ""), ""]
    if owed:
        lines += [_pictures_owed_said(rec["pictures"]), ""]
    lines += ["| Check | Result | Note |", "|---|---|---|"]
    for c in rec["checks"]:
        res = _said(c["result"]) + (" (%s is wrong)" % c["blame"] if c.get("blame") else "")
        lines.append("| %s %s | %s | %s |" % (c["id"], _cell(c["text"]), res, _cell(c["note"])))
    if rec.get("proposed"):
        lines += ["", "This pull request edits these checks. The results above are by the base branch's wording. The"
                  " edited wording was tried too: it passes nothing by itself, and its result decides whether Dan can be"
                  " asked to approve the edit.", "",
                  "| Check | Base branch | This pull request | Result by the new wording | Note |", "|---|---|---|---|---|"]
        for c in rec["proposed"]:
            lines.append("| %s | %s | %s | %s | %s |" % (
                c["id"], _cell(c["old"] or "(not there)"), _cell(c["new"] or "(taken out)"), _said(c["result"]),
                _cell(c["note"] or "")))
    if rec["done_when"]:
        lines += ["", "| Done when | Result | Note |", "|---|---|---|"]
        for d in rec["done_when"]:
            lines.append("| %s %s | %s | %s |" % (d["id"], _cell(d["text"]), _said(d["result"]), _cell(d["note"])))
    if rec["guide_edits"]:
        lines += ["", "Guide edits:", "",
                  "| Check | Old check | New check | Why |", "|---|---|---|---|"]
        for e in rec["guide_edits"]:
            lines.append("| %s | %s | %s | %s |" % (e["check_id"], _cell(e["old"]), _cell(e["new"]), _cell(e["why"])))
    if rec["screenshots"]:
        lines += ["", "Screenshots beside the receipt: " + ", ".join(rec["screenshots"])]
    lines += ["", FENCE_OPEN, _json_for_fence(rec), FENCE_CLOSE, ""]
    return lines


# What a finished run is read from (claude-config#5370). The app a run serves can write in the run's
# receipt folder, so nothing there says what the run found: its verdict, its commit, its drive
# calls, the checks of its guides and the fingerprints of what was rendered from it are all read
# from the folder the runner keeps for the run, which no profile lets that app open
# (egress.kept_folder). egress.py imports this file, so each reader takes it where it is used.

RENDERED = "rendered.jsonl"


def _kept_text(receipt_id, name, home=None, errors="strict"):
    """All of one file a run keeps for itself, opened as a file alone: never through a symlink and
    never waited on (egress.in_kept). Raises FileNotFoundError when the run keeps no folder or no
    such file, and OSError for anything else under the name."""
    import egress
    with os.fdopen(egress.in_kept(receipt_dir(receipt_id, home), name, os.O_RDONLY), errors=errors) as f:
        return f.read()


def _kept_path(receipt_id, name, home=None):
    """Where a file a run keeps for itself is, for a message."""
    import egress
    return os.path.join(egress.kept_folder(receipt_dir(receipt_id, home)), name)


def _kept_read(receipt_id, name, home=None):
    """_kept_text for a reader that refuses by name: a file that is there and cannot be read as one
    is refused under its own path. FileNotFoundError is left to the caller, which knows what a
    missing one means."""
    try:
        return _kept_text(receipt_id, name, home, "replace")
    except FileNotFoundError:
        raise
    except OSError as e:
        fail("receipt-unreadable", "%s could not be read as a file: %s"
             % (_kept_path(receipt_id, name, home), e.strerror or type(e).__name__))


# A runner holds its record's lock for one write. A reader that finds it held longer than this
# refuses by name: whatever asked would otherwise end at its own time limit, with no reason given.
RECORD_HELD_WAIT_S = 10.0
RECORD_HELD_POLL_S = 0.05
_held_sleep, _held_clock = time.sleep, time.monotonic


@contextlib.contextmanager
def _record_held(receipt_id, home=None):
    """Hold, shared, the lock a runner writes its run's record under. The runner writes the record
    and then the copy beside the run under that lock, so a run still live, read between the two,
    would be taken for one whose receipt was rewritten. A record with no lock has no runner writing
    it. Refused by name: a lock that cannot be opened as a file (receipt-unreadable), and one still
    held after RECORD_HELD_WAIT_S (record-held)."""
    import egress
    path = _kept_path(receipt_id, egress.RECEIPT_LOCK, home)
    try:
        lock = egress.in_kept(receipt_dir(receipt_id, home), egress.RECEIPT_LOCK, os.O_RDONLY)
    except FileNotFoundError:
        yield
        return
    except OSError as e:
        fail("receipt-unreadable", "the lock run %s's record is written under, %s, could not be opened as a file: %s"
             % (receipt_id, path, e.strerror or type(e).__name__))
    try:
        until = _held_clock() + RECORD_HELD_WAIT_S
        while True:
            try:
                fcntl.flock(lock, fcntl.LOCK_SH | fcntl.LOCK_NB)
                break
            except BlockingIOError:
                if _held_clock() >= until:
                    fail("record-held", "the record of run %s was still held to be written after %g seconds (its"
                         " lock is %s), and a runner holds it only for the length of one write. Nothing of the run"
                         " was read. Run this again; the lock is let go when the process holding it ends, and"
                         " lsof %s names that process" % (receipt_id, RECORD_HELD_WAIT_S, path, path))
                _held_sleep(RECORD_HELD_POLL_S)
        yield
    finally:
        os.close(lock)


def _noted_refusals(rec):
    """What a record's runner noted of a receipt it found rewritten while the run was live, each in
    words. The runner writes null at start and then a list of {"at", "how"}, and goes by any value
    that is not empty (run_session.refused), so any such value is a refusal here too, in whatever
    form it is in."""
    noted = rec.get("receipt_refused")
    if not noted:
        return []
    if not isinstance(noted, list):
        return ["the record notes a refusal in a form its runner never writes (%.80r)" % (noted,)]
    return ["%s (found at %s)" % (quoted(r["how"], QUOTED_HOW_MOST), r["at"])
            if isinstance(r, dict) and isinstance(r.get("how"), str) and isinstance(r.get("at"), str)
            else "the record notes a refusal in a form its runner never writes (%.80r)" % (r,) for r in noted]


def load_record(receipt_id, home=None):
    """A run's own record, as its runner kept it. Refused by name: a run that keeps none
    (run-not-kept: it has no folder of its own, as a runner from before that folder leaves, or the
    folder holds no record), a run whose receipt beside it is not this record, now or when its
    runner looked (receipt-disagrees), and a record still held to be written (record-held). The
    receipt beside the run is only ever compared: nothing it says is returned."""
    import egress
    rdir = receipt_dir(receipt_id, home)
    path = _kept_path(receipt_id, egress.RECEIPT, home)
    how = None
    with _record_held(receipt_id, home):
        try:
            own = _kept_read(receipt_id, egress.RECEIPT, home)
        except FileNotFoundError:
            own = None
        if own is not None:
            try:
                was = _kept_read(receipt_id, egress.RECEIPT_WAS, home)
            except FileNotFoundError:
                was = own
            how = egress.differs(rdir, (own, was))
    if own is None:
        try:
            left = egress.beside(rdir) is not None
        except ValueError:
            left = True
        folder = egress.kept_folder(rdir)
        if not left and not os.path.isdir(folder):
            fail("receipt-missing", "no receipt %s at %s" % (receipt_id, egress.shown(rdir, egress.RECEIPT)))
        why = ("its folder, %s, holds no %s, which is what a start that ended before its first write leaves"
               % (folder, egress.RECEIPT) if os.path.isdir(folder) else
               "it has no folder at %s, which is what a runner from before a run kept one leaves" % folder)
        fail("run-not-kept", "run %s keeps no record of its own: %s. %s. Start a new run with run_session.py start"
             % (receipt_id, why, "The receipt beside it, %s, can be rewritten by the app it served, so nothing it"
                " says is gone by" % egress.shown(rdir, egress.RECEIPT) if left else "No receipt is beside it either"))
    try:
        rec = json.loads(own)
    except ValueError as e:
        fail("receipt-not-json", "%s is not JSON: %s" % (path, e))
    if not isinstance(rec, dict) or rec.get("schema") != RECEIPT_SCHEMA:
        fail("receipt-schema-unsupported", "%s is not a %s receipt" % (path, RECEIPT_SCHEMA))
    found = _noted_refusals(rec)
    if how:
        found.append("%s (found at %s)" % (how, utc_now()))
    if found:
        fail("receipt-disagrees", "the receipt beside run %s is not the run's own record: %s. The app the run served"
             " can write that receipt, so nothing it says is gone by, and a run whose receipt was rewritten is"
             " refused. Start a new run with run_session.py start" % (receipt_id, "; ".join(found)))
    return rec


def runs_at(head_sha, home=None):
    """Every run on this machine whose id names this commit, as (records, refused). `records` is
    the record of each that reads and was started at the commit, as its runner kept it
    (load_record). `refused` is (receipt id, kind, message) for each that load_record refuses: no
    record to go by, and never dropped unsaid, so whoever asks can say a run was there and why it
    does not count. A run is looked for under both roots, so one that keeps nothing is found too;
    only the names of the folders are read from the root of the receipt folders."""
    import egress
    ids = set()
    for root in (egress.kept_root(home), receipts_root(home)):
        try:
            ids.update(os.listdir(root))
        except OSError:
            pass
    records, refused = [], []
    for rid in sorted(ids):
        # A receipt's id carries the first seven characters of its commit, so only those are opened.
        if not RECEIPT_ID_RE.match(rid) or rid.split("-")[1] != head_sha[:7]:
            continue
        try:
            r = load_record(rid, home)
        except VerificationError as e:
            refused.append((rid,) + tuple(e.problems[0]))
            continue
        if r.get("head_sha") == head_sha:
            records.append(r)
    return records, refused


# Keys a reader adds to a record it parsed, never part of what record render wrote.
_READER_KEYS = ("passed", "sha_matches")


def record_digest(rec):
    """The fingerprint of one record as record render wrote it (claude-config#1572).

    Taken over every key the record carries, results, notes and text included, so a comment edited
    after render (a failing check changed to pass, a note rewritten) no longer matches. JSON with
    sorted keys, so the same record parsed back from a comment gives the same fingerprint.
    """
    body = {k: val for k, val in rec.items() if k not in _READER_KEYS}
    text = json.dumps(body, sort_keys=True, ensure_ascii=False, separators=(",", ":"))
    return "sha256:" + hashlib.sha256(text.encode("utf-8", "replace")).hexdigest()  # as render writes it (#1944)


def remember_rendered(receipt_id, records, home=None):
    """Append each rendered record's fingerprint to rendered.jsonl in the run's own folder, where
    the app the run served can write nothing: the merge check passes a record by them.

    Append only: an area rendered twice (a second run of record render) keeps both, and the merge
    check passes a record matching either, since both were written by render. A write that fails
    is a refusal (render-not-remembered), never a silent skip, or the record would be refused later
    with nobody told why (L10). So is a run that keeps no folder of its own (run-not-kept).
    """
    import egress
    path = _kept_path(receipt_id, RENDERED, home)
    lines = "".join(json.dumps({"schema": RENDERED_SCHEMA, "area": r["area"], "digest": record_digest(r),
                                "at": utc_now()}) + "\n" for r in records)
    try:
        fd = egress.in_kept(receipt_dir(receipt_id, home), RENDERED, os.O_WRONLY | os.O_CREAT | os.O_APPEND)
        with os.fdopen(fd, "a", errors="replace") as f:
            f.write(lines)
    except FileNotFoundError:
        fail("run-not-kept", "receipt %s is of no run that keeps a folder of its own on this machine (%s is not"
             " there), so the fingerprint of what was rendered has nowhere to be kept and the merge check would"
             " refuse the record. Start a new run with run_session.py start" % (receipt_id, os.path.dirname(path)))
    except OSError as e:
        fail("render-not-remembered", "the fingerprint of what was rendered could not be written to %s (%s),"
             " so the merge check would refuse the record: render it again once that is fixed"
             % (path, e.strerror or type(e).__name__))


def load_rendered(receipt_id, home=None):
    """Every fingerprint record render kept for this receipt's run, by area: {area: set of digests}.

    A run with no rendered.jsonl of its own had nothing rendered from it, which is an answer ({}),
    not a fault. A line that is not that shape is named, never skipped (L10). Nothing under that
    name beside the receipt is opened.
    """
    path = _kept_path(receipt_id, RENDERED, home)
    try:
        lines = _kept_text(receipt_id, RENDERED, home).splitlines()
    except FileNotFoundError:
        return {}
    except OSError as e:
        fail("rendered-unreadable", "%s could not be read as a file: %s" % (path, e.strerror or type(e).__name__))
    out = {}
    for n, line in enumerate(lines, 1):
        if not line.strip():
            continue
        try:
            obj = json.loads(line)
        except ValueError as e:
            fail("rendered-not-json", "%s line %d is not JSON: %s" % (path, n, e))
        ok = isinstance(obj, dict) and obj.get("schema") == RENDERED_SCHEMA and \
            isinstance(obj.get("area"), str) and isinstance(obj.get("digest"), str)
        if not ok:
            fail("rendered-bad-line", "%s line %d is not a %s line: %r" % (path, n, RENDERED_SCHEMA, line[:200]))
        out.setdefault(obj["area"], set()).add(obj["digest"])
    return out


def load_drives(receipt_id, home=None):
    """Every drive call a run logged, from the run's own drives.jsonl (claude-config#1529), never
    from the copy beside its receipt.

    run_session.py appends one line per call: {at, area, args, exit}. A run with no log made no
    call, which is an answer (no calls), not a fault. A line that is not that shape is named.
    """
    import egress
    path = _kept_path(receipt_id, egress.DRIVES, home)
    try:
        lines = _kept_text(receipt_id, egress.DRIVES, home).splitlines()
    except FileNotFoundError:
        return []
    except OSError as e:
        fail("drives-unreadable", "%s could not be read as a file: %s" % (path, e.strerror or type(e).__name__))
    calls = []
    for n, line in enumerate(lines, 1):
        if not line.strip():
            continue
        try:
            obj = json.loads(line)
        except ValueError as e:
            fail("drives-not-json", "%s line %d is not JSON: %s" % (path, n, e))
        ok = isinstance(obj, dict) and isinstance(obj.get("area"), str) and \
            isinstance(obj.get("exit"), int) and not isinstance(obj.get("exit"), bool)
        if not ok:
            fail("drives-bad-line", "%s line %d is not {area, exit}: %r" % (path, n, line[:200]))
        calls.append(obj)
    return calls


# ---------------------------------------------------------------------------------------------
# the warn tally (claude-config#1529)

TALLY_SCHEMA = "verification-tally/1"
TALLY_ASKED_SCHEMA = "verification-tally-asked/1"
TALLY_UNSEEN = "unseen-merge"
TALLY_UNSEEN_SCHEMA = "verification-tally-unseen/1"
# Chosen, not measured: how often a repository's merged pull requests are read, how soon after a
# read that failed, how old a whole count may be before the rate is said to leave merges out, and
# how long a count that has started is waited on: the question is held that long for it, and the
# hook tries to start one again after it. Whether a second count may run beside it is decided by
# tally_unseen_lock, never by that time.
TALLY_UNSEEN_EVERY_S = 6 * 3600
TALLY_UNSEEN_RETRY_S = 3600
TALLY_UNSEEN_FRESH_S = 2 * TALLY_UNSEEN_EVERY_S
TALLY_UNSEEN_RUN_S = 600
# Chosen, not measured. Fewer than TALLY_WINDOW pull requests judged gives no rate at all, so a new
# repository is not asked on a handful of merges (L716).
TALLY_WINDOW = 50
TALLY_MOVE_POINTS = 10
TALLY_HOLD_POINTS = 90
TALLY_HOLD_DAYS = 7
SLUG_RE = re.compile(r"^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+\Z")


def tally_dir(home=None):
    return os.path.join(home or verification_home(), "merge-tally")


def tally_file(slug, home=None):
    if not isinstance(slug, str) or not SLUG_RE.match(slug) or ".." in slug.split("/"):
        fail("tally-bad-repo", "%r is not an owner/name repository" % (slug,))
    owner, name = slug.split("/")
    return os.path.join(tally_dir(home), owner, name + ".jsonl")


def tally_append(slug, pr, head_sha, passed, kinds, home=None, merged_at=None, need=None, rejudges=False):
    """One judgment. `merged_at` is GitHub's time of the merge, given for a merge no hook saw: `at`
    stays the time the line was written, so the lines are in the order every reader walks them."""
    path = tally_file(slug, home)
    entry = {"schema": TALLY_SCHEMA, "repo": slug, "pr": int(pr), "head_sha": head_sha,
             "at": utc_now(), "passed": bool(passed), "kinds": sorted(set(kinds))}
    if merged_at is not None:
        entry["merged_at"] = merged_at
    if need is not None:
        entry["need"] = need
    if rejudges:
        entry["rejudges"] = True
    line = json.dumps(entry) + "\n"
    os.makedirs(os.path.dirname(path), exist_ok=True)
    # One write to a file opened for append, so two merges judged at once never interleave a line.
    fd = os.open(path, os.O_WRONLY | os.O_CREAT | os.O_APPEND, 0o600)
    try:
        os.write(fd, line.encode("ascii", "strict"))
    finally:
        os.close(fd)


def _utc_seconds(text):
    """Seconds since the epoch for a time utc_now wrote, or None for anything else."""
    try:
        return calendar.timegm(time.strptime(text, "%Y-%m-%dT%H:%M:%SZ"))
    except (TypeError, ValueError):
        return None


def tally_summary(slug, home=None):
    """{prs: {pr: latest entry}, events: [(seconds, entry)] in the order judged, unreadable_lines: n}."""
    path = tally_file(slug, home)
    prs, events, bad = {}, [], 0
    try:
        # Replaced (#1923): the tally only decides when to ask, and a line a stand in breaks is
        # counted below as unreadable, so one damaged tally does not stop every other repository's.
        with open(path, errors="replace") as f:
            lines = f.read().splitlines()
    except FileNotFoundError:
        lines = []
    for line in lines:
        if not line.strip():
            continue
        try:
            obj = json.loads(line)
            pr = int(obj["pr"])
        except (ValueError, KeyError, TypeError):
            bad += 1
            continue
        at = _utc_seconds(obj.get("at"))
        if obj.get("schema") != TALLY_SCHEMA or at is None:
            bad += 1
            continue
        prs[pr] = obj
        events.append((at, obj))
    return {"prs": prs, "events": events, "unreadable_lines": bad}


def tally_read(slug, home=None):
    return tally_summary(slug, home)["prs"]


def _take(latest, e):
    pr = int(e["pr"])
    if e.get("rejudges") is not True:
        latest.pop(pr, None)
    latest[pr] = e


def _window(events, at=None):
    latest = {}
    for t, e in events:
        if at is not None and t > at:
            continue
        _take(latest, e)
    if len(latest) < TALLY_WINDOW:
        return None
    return list(latest.values())[-TALLY_WINDOW:]


def _rate(window):
    return None if window is None else sum(1 for e in window if e.get("passed") is True) / len(window)


def tally_rate(slug, home=None, at=None):
    return _rate(_window(tally_summary(slug, home)["events"], at))


def _asked_path(slug, home=None):
    return tally_file(slug, home)[:-len(".jsonl")] + ".asked"


def _last_ask(slug, events, home=None):
    """{rate, at} that Dan was last asked at, or, when he never was, the rate when the window first
    filled with `at` None. {rate: None} while it has not filled yet.

    Read in both formats: since claude-config#5226 a JSON object holding the rate and time; before
    it, only the count of pull requests asked at, whose time is the file's own and whose rate is read
    back from the tally's lines up to that time. A mark that cannot be read counts as never asked,
    which costs at most one question.
    """
    path = _asked_path(slug, home)
    try:
        with open(path, errors="replace") as f:
            text = f.read().strip()
        mtime = os.path.getmtime(path)
    except OSError:
        text, mtime = None, None
    if text:
        try:
            mark = json.loads(text)
        except ValueError:
            mark = None
        if isinstance(mark, dict) and mark.get("schema") == TALLY_ASKED_SCHEMA \
                and isinstance(mark.get("rate"), (int, float)) and not isinstance(mark.get("rate"), bool) \
                and _utc_seconds(mark.get("at")) is not None:
            return {"rate": float(mark["rate"]), "at": _utc_seconds(mark["at"])}
        if isinstance(mark, int) and not isinstance(mark, bool):
            rate = _rate(_window(events, mtime))
            if rate is not None:
                return {"rate": rate, "at": mtime}
    seen = set()
    for t, e in events:
        seen.add(int(e["pr"]))
        if len(seen) == TALLY_WINDOW:
            return {"rate": _rate(_window(events, t)), "at": None}
    return {"rate": None, "at": None}


def _held_since(events, since):
    """Whether the rate stood at TALLY_HOLD_POINTS or more from `since` to now, at every judgment.

    The notice reads it after every Bash call in the main session, so the tally is walked once and
    the window is rebuilt only for the judgments inside the week.
    """
    latest, checked = {}, False
    for t, e in events:
        if t > since and not checked:
            if len(latest) < TALLY_WINDOW or _points(_rate(list(latest.values())[-TALLY_WINDOW:])) < TALLY_HOLD_POINTS:
                return False
            checked = True
        _take(latest, e)
        if checked and _points(_rate(list(latest.values())[-TALLY_WINDOW:])) < TALLY_HOLD_POINTS:
            return False
    # Nothing judged after `since` leaves the rate then as the rate now.
    return checked or (len(latest) >= TALLY_WINDOW
                       and _points(_rate(list(latest.values())[-TALLY_WINDOW:])) >= TALLY_HOLD_POINTS)


def _points(rate):
    return int(round(rate * 100))


def _judge(slug, home, now):
    s = tally_summary(slug, home)
    events = s["events"]
    window = _window(events, now)
    rate = _rate(window)
    last = _last_ask(slug, events, home)
    why = None
    if rate is not None and last["rate"] is not None:
        if abs(_points(rate) - _points(last["rate"])) >= TALLY_MOVE_POINTS:
            why = "moved"
        # A held rate asks again only once something has been judged since the last ask: a
        # repository switched to block adds nothing to its warn tally, and nor does a quiet one.
        elif (last["at"] is None or (last["at"] <= now - TALLY_HOLD_DAYS * 86400
                                     and any(t > last["at"] for t, _e in events))) \
                and _held_since(events, now - TALLY_HOLD_DAYS * 86400):
            why = "held"
    return s, window, rate, last, why


def _iso(seconds):
    return None if seconds is None else time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime(seconds))


def _unseen_path(slug, home=None):
    return tally_file(slug, home)[:-len(".jsonl")] + ".unseen"


def tally_unseen_read(slug, home=None):
    """{started, through, failed (seconds, or None), error}: when the count of merges no hook saw
    last started, the start of the last one that finished whole, and when one last failed and why.
    A record that does not read is one never written, which costs one count."""
    out = {"started": None, "through": None, "failed": None, "error": None}
    try:
        with open(_unseen_path(slug, home), errors="replace") as f:
            mark = json.loads(f.read())
    except (OSError, ValueError):
        return out
    if isinstance(mark, dict) and mark.get("schema") == TALLY_UNSEEN_SCHEMA:
        for key in ("started", "through", "failed"):
            out[key] = _utc_seconds(mark.get(key))
        if isinstance(mark.get("error"), str):
            out["error"] = mark["error"]
    return out


def tally_unseen_write(slug, home=None, **times):
    """Record a count's start, whole finish or failure (`started`, `through` or `failed`, in
    seconds, and `error` with a failure), keeping what the record already held of the others."""
    mark = tally_unseen_read(slug, home)
    mark.update(times)
    path = _unseen_path(slug, home)
    os.makedirs(os.path.dirname(path), exist_ok=True)
    tmp = "%s.tmp.%d" % (path, os.getpid())
    with open(tmp, "w", errors="replace") as f:
        f.write(json.dumps({"schema": TALLY_UNSEEN_SCHEMA, "started": _iso(mark["started"]),
                            "through": _iso(mark["through"]), "failed": _iso(mark["failed"]),
                            "error": mark["error"]}) + "\n")
    os.replace(tmp, path)


def tally_unseen_lock(slug, home=None):
    """The hold on a repository's count of unseen merges, one at a time: an open file to close when
    the count ends, or None while another process counts. It is the system's own lock on
    <name>.unseen.lock, which goes with its holder however that ends, so a count that died holds
    nothing and no age has to be guessed for it. The file itself stays."""
    path = _unseen_path(slug, home) + ".lock"
    os.makedirs(os.path.dirname(path), exist_ok=True)
    held = open(path, "ab")  # held only for its lock, never read or written
    try:
        fcntl.flock(held, fcntl.LOCK_EX | fcntl.LOCK_NB)
    except BlockingIOError:
        held.close()
        return None
    except OSError:
        held.close()
        raise
    return held


def _unseen_running(mark, now):
    """Whether a count that started has had neither its result nor its time yet."""
    started = mark["started"]
    return (started is not None and now - started <= TALLY_UNSEEN_RUN_S
            and all(mark[k] is None or mark[k] < started for k in ("through", "failed")))


def tally_unseen_state(slug, home=None, now=None):
    """Whether the pass rate holds the merges no hook saw: {state, through, error}. `counted` while
    a whole count is at most TALLY_UNSEEN_FRESH_S old, `counting` while one that started may still
    finish, and otherwise `uncounted`, with the last whole count's time and, where the newest thing
    known is a failure, why it failed."""
    now = time.time() if now is None else now
    mark = tally_unseen_read(slug, home)
    through, failed = mark["through"], mark["failed"]
    if through is not None and now - through <= TALLY_UNSEEN_FRESH_S:
        state = "counted"
    elif _unseen_running(mark, now):
        state = "counting"
    else:
        state = "uncounted"
    error = mark["error"] if failed is not None and (through is None or failed >= through) else None
    return {"state": state, "through": _iso(through), "error": error if state == "uncounted" else None}


def tally_unseen_next(slug, home=None, now=None):
    """The time, in seconds, the next count of this repository's unseen merges is due: now or
    earlier when it is due already."""
    now = time.time() if now is None else now
    mark = tally_unseen_read(slug, home)
    if _unseen_running(mark, now):
        return mark["started"] + TALLY_UNSEEN_RUN_S
    through, failed = mark["through"], mark["failed"]
    if failed is not None and (through is None or failed >= through):
        return failed + TALLY_UNSEEN_RETRY_S
    if through is not None:
        return through + TALLY_UNSEEN_EVERY_S
    return now


def tally_repos(home=None):
    """Every repository that has a warn tally, as owner/name."""
    root = tally_dir(home)
    out = []
    for owner in sorted(os.listdir(root)) if os.path.isdir(root) else []:
        odir = os.path.join(root, owner)
        for name in sorted(os.listdir(odir)) if os.path.isdir(odir) else []:
            if name.endswith(".jsonl"):
                out.append("%s/%s" % (owner, name[:-len(".jsonl")]))
    return out


def tally_progress(slug, home=None, now=None):
    """{judged, rate, last_rate, unseen}: how many pull requests have been judged, the pass rate over
    the last TALLY_WINDOW of them (None while fewer), the rate it is compared with, and whether the
    merges no hook saw are counted in it (tally_unseen_state)."""
    now = time.time() if now is None else now
    s, _window_, rate, last, _why = _judge(slug, home, now)
    return {"judged": len(s["prs"]), "rate": rate, "last_rate": last["rate"],
            "unseen": tally_unseen_state(slug, home, now)}


def tally_due(home=None, mark=False, now=None):
    """Every repository whose pass rate has moved, or held high, since Dan was last asked.

    With `mark`, records each one as asked at its current rate and time, so the next question waits
    for the rate to move again (or a whole week held after it) rather than repeating on every tool
    call.

    Each carries `unseen` (tally_unseen_state). A repository whose count of the merges no hook saw
    is running is left out until it ends, at most TALLY_UNSEEN_RUN_S later, so the question is put
    on a rate that holds them; one whose merges are uncounted is asked about with that said.
    """
    now = time.time() if now is None else now
    due = []
    for slug in tally_repos(home):
        try:
            s, window, rate, last, why = _judge(slug, home, now)
        except VerificationError:
            continue
        if why is None:
            continue
        unseen = tally_unseen_state(slug, home, now)
        if unseen["state"] == "counting":
            continue
        counts = {}
        for e in window:
            for k in (e.get("kinds") or []) if e.get("passed") is not True else []:
                counts[k] = counts.get(k, 0) + 1
        passed = sum(1 for e in window if e.get("passed") is True)
        due.append({"repo": slug, "why": why, "rate": rate, "last_rate": last["rate"], "last_at": _iso(last["at"]),
                    "prs": len(window), "judged": len(s["prs"]), "passed": passed, "refused": len(window) - passed,
                    "kinds": counts, "unreadable_lines": s["unreadable_lines"], "unseen": unseen})
        if mark:
            tmp = _asked_path(slug, home) + ".tmp"
            with open(tmp, "w", errors="replace") as f:
                f.write(json.dumps({"schema": TALLY_ASKED_SCHEMA, "rate": rate, "why": why, "at": _iso(now),
                                    "prs": len(s["prs"])}) + "\n")
            os.replace(tmp, _asked_path(slug, home))
    return due


def _kept_guide(receipt_id, area, home=None):
    import egress
    name = egress.kept_guide(area + ".md")
    path = _kept_path(receipt_id, name, home)
    try:
        return parse_guide_of_either_kind(_kept_text(receipt_id, name, home))
    except FileNotFoundError:
        fail("run-not-kept", "run %s keeps no copy of the guide of %s (%s is not there): it was started by a runner"
             " from before a run kept one, and the copy beside its receipt can be rewritten by the app it served,"
             " so no check is read from it. Start a new run with run_session.py start" % (receipt_id, area, path))
    except OSError as e:
        fail("guide-unreadable", "%s could not be read as a file: %s" % (path, e.strerror or type(e).__name__))


def _shot_is_left(receipt_id, name, home=None):
    """Whether a picture of that name is beside the receipt, where a drive call leaves one. Asked so
    a draft naming a picture nobody took is refused: nothing is opened, and no result rests on it."""
    return os.path.isfile(os.path.join(receipt_dir(receipt_id, home), name))


PICTURES_NAMED = 8


def _pictures_named(names):
    more = len(names) - PICTURES_NAMED
    return ", ".join(names[:PICTURES_NAMED]) + (" and %d more" % more if more > 0 else "")


def _pictures(receipt, rid, name, area):
    why, section = area.get("pictures_owed"), receipt.get("screenshots_section")
    if "pictures_due" not in receipt:
        return None, [] if why is None else [(
            "render-pictures-not-owed", "area %s: the draft says its pictures are owed (`pictures_owed`), and the"
            " record of run %s names no pictures its areas owe, since a harness from before they were counted"
            " started it, so that cannot be checked. Take `pictures_owed` out of the draft" % (name, rid))]
    due = receipt["pictures_due"].get(name) if isinstance(receipt["pictures_due"], dict) else None
    if not _picture_names(due):
        return None, [("render-pictures-unknown", "area %s: what the record of run %s says of the pictures its areas"
                       " owe does not read (%s), so a record of it cannot say whether any is owed. Start a new run"
                       % (name, rid, quoted(receipt["pictures_due"], written=True)))]
    section = section if isinstance(section, dict) else {}
    published = section.get("written") is True
    not_listed = [n for n in due if n not in area.get("screenshots", [])]
    if not due or (published and not not_listed):
        none_owed = ("the base's areas.json gives it no screens, so it owes none" if not due else
                     "every one of its %d head pictures is in the draft's `screenshots` and the record of run %s shows"
                     " the `## Screenshots` section written" % (len(due), rid))
        return {"due": len(due), "owed": None}, [] if why is None else [(
            "render-pictures-not-owed", "area %s: the draft says its pictures are owed (`pictures_owed`), and %s."
            " Take `pictures_owed` out of the draft" % (name, none_owed))]
    if why is not None:
        if not one_line(why) or len(why) > NOTE_MAX:
            return None, [("render-bad-draft", "area %s: pictures_owed must be one line of at most %d characters"
                           " saying why the area's pictures are owed" % (name, NOTE_MAX))]
        return {"due": len(due), "owed": {"why": why, "not_listed": not_listed, "published": published}}, []
    problems = []
    or_owed = ("Where that cannot be done, say why in the area's `pictures_owed`, one line: the record then says its"
               " pictures are owed, and the merge check reports it")
    if not_listed:
        problems.append(("render-pictures-left-out", "area %s: this run owes %d head pictures for it, the ones"
                         " screenshots.py shots lists, and the draft's `screenshots` leaves out %d: %s. List in"
                         " `screenshots` each one that was shot. %s"
                         % (name, len(due), len(not_listed), _pictures_named(not_listed), or_owed)))
    if not published:
        shows = ("the write of its `## Screenshots` section refused (%s: %s)"
                 % (quoted(section["kind"], 80), quoted(section.get("detail"))) if isinstance(section.get("kind"), str)
                 else "no `## Screenshots` section written from it: run_session.py compare was not run for it, or"
                      " never reached the write")
        problems.append(("render-pictures-unpublished", "area %s: this run owes %d head pictures for it, and the"
                         " record of run %s shows %s, so the pull request's description is not known to show them."
                         " Write the section with run_session.py compare, then render again. %s"
                         % (name, len(due), rid, shows, or_owed)))
    return None, problems


def render_comment(draft, home=None, transcripts=None, pr_body=""):
    if not isinstance(draft, dict) or not isinstance(draft.get("areas"), list) or not draft["areas"]:
        fail("render-bad-draft", "the draft must be an object with receipt_id, nonce and a non empty areas list")
    rid = draft.get("receipt_id")
    receipt = load_record(rid, home)
    if not receipt.get("stopped_at"):
        fail("render-receipt-not-stopped", "receipt %s shows serve still running: run run_session.py stop first" % rid)
    if receipt.get("machine") != machine_name():
        fail("render-other-machine", "receipt %s was made on %s, not this machine (%s)"
             % (rid, receipt.get("machine"), machine_name()))
    agent = find_agent_id(draft.get("nonce"), transcripts)
    done = done_when_items(pr_body)
    done_text = {d["id"]: d["text"] for d in done}
    p, records, seen = [], [], set()
    for a in draft["areas"]:
        name = a.get("area") if isinstance(a, dict) else None
        if name not in receipt.get("areas", []):
            p.append(("render-area-not-in-run", "area %r was not served by run %s (it served %s)"
                      % (name, rid, ", ".join(receipt.get("areas", [])))))
            continue
        if name in seen:
            p.append(("render-duplicate-area", "area %s appears twice in the draft" % name))
            continue
        seen.add(name)
        guide = _kept_guide(rid, name, home)
        if guide["kind"] == "model-check":
            # A served run drove no model checker, so a record here would read as a checked model
            # and could satisfy the merge check (#3471). Its result lives in the guide's Last checked.
            p.append(("render-model-check", "area %s has a model check guide, which a served run does not check:"
                      " leave it out of the run and follow SKILL.md's Model check guides steps" % name))
            continue
        gtext = {c["id"]: c["text"] for c in guide["checks"]}
        edited = (receipt.get("guides_proposed") or {}).get(name, [])
        not_lists = [k for k in ("checks", "done_when", "screenshots", "guide_edits", "proposed")
                     if not isinstance(a.get(k, []), list)]
        if not_lists:
            p.append(("render-bad-draft", "area %s: %s must be a list" % (name, " and ".join(not_lists))))
            continue
        checks = [c for c in a.get("checks", []) if isinstance(c, dict)]
        # Every id as a string, so an entry with no id is a mismatch, never a crash in sorted().
        got = [str(c.get("id")) for c in checks]
        if sorted(got) != sorted(gtext) or len(got) != len(set(got)):
            p.append(("render-checks-mismatch", "area %s: the guide's checks are %s, the draft has %s"
                      % (name, ", ".join(gtext), ", ".join(map(str, got)) or "none")))
            continue
        tried = [c for c in a.get("proposed", []) if isinstance(c, dict)]
        to_try = [c["id"] for c in edited if c["new"] is not None]
        if sorted(str(c.get("id")) for c in tried) != sorted(to_try):
            p.append(("render-proposed-mismatch", "area %s: this pull request's guide proposes %s, and the draft's"
                      " `proposed` judges %s. Judge the app by each proposed check's own wording too"
                      % (name, ", ".join(to_try) or "no check", ", ".join(str(c.get("id")) for c in tried) or "none")))
            continue
        by_id = {c["id"]: c for c in tried}
        dw = [d for d in a.get("done_when", []) if isinstance(d, dict)]
        if sorted(str(d.get("id")) for d in dw) != sorted(done_text):
            p.append(("render-done-when-mismatch", "area %s: the PR's done when items are %s, the draft has %s"
                      % (name, ", ".join(done_text) or "none", ", ".join(str(d.get("id")) for d in dw) or "none")))
            continue
        shots = a.get("screenshots", [])
        for s in shots if isinstance(shots, list) else []:
            if isinstance(s, str) and SHOT_RE.match(s) and not _shot_is_left(rid, s, home):
                p.append(("render-screenshot-missing", "screenshot %s is not beside receipt %s" % (s, rid)))
        pictures, wrong = _pictures(receipt, rid, name, a)
        p.extend(wrong)
        edits = []
        for e in a.get("guide_edits", []):
            e = dict(e) if isinstance(e, dict) else {}
            # A check_id that is not a string (a list, a number) names no check: validate_record
            # below refuses it as record-bad-guide-edit rather than this lookup crashing.
            cid = e.get("check_id") if isinstance(e.get("check_id"), str) else None
            edits.append({"check_id": cid, "old": gtext.get(cid, ""), "new": e.get("new"), "why": e.get("why")})
        own = {c["id"]: c["new"] for c in edited
               if c["old"] and c["new"] and by_id.get(c["id"], {}).get("result") == "pass"}
        for c in checks:
            if c.get("blame") == "guide" and c["id"] in own and c["id"] not in [e["check_id"] for e in edits]:
                edits.append({"check_id": c["id"], "old": gtext[c["id"]], "new": own[c["id"]],
                              "why": "this pull request's own edit of the check"})
        rec = {
            "schema": RUN_SCHEMA,
            "area": name,
            "head_sha": receipt.get("head_sha"),
            "receipt_id": rid,
            "machine": receipt.get("machine"),
            "runner_agent_id": agent,
            "checks": [dict({k: c.get(k) for k in ("id", "result", "note")}, text=gtext[c["id"]],
                            **({"blame": c["blame"]} if c.get("blame") is not None else {}))
                       for c in sorted(checks, key=lambda c: int(c["id"][1:]))],
            "done_when": [{"id": d["id"], "text": done_text[d["id"]], "result": d.get("result"), "note": d.get("note")}
                          for d in sorted(dw, key=lambda d: int(d["id"][1:]))],
            "screenshots": shots,
            **({} if pictures is None else {"pictures": pictures}),
            "guide_edits": edits,
            "guide_from": (receipt.get("guides_from") or {}).get(name),
            "proposed": [dict(c, **{k: by_id.get(c["id"], {}).get(k) for k in ("result", "note")}) for c in edited],
        }
        try:
            validate_record(rec)
        except VerificationError as e:
            p.extend(e.problems)
            continue
        records.append(rec)
    missing = [x for x in receipt.get("areas", []) if x not in seen]
    if missing and not p:
        p.append(("render-area-missing", "the run served %s but the draft has no record for it" % ", ".join(missing)))
    if p:
        raise VerificationError(p)
    remember_rendered(rid, records, home)
    head = ["## Verification run at %s" % receipt["head_sha"][:7], "",
            "Receipt `%s` on %s, runner agent `%s`. Serve stopped at %s (%s)."
            % (rid, receipt["machine"], agent, receipt["stopped_at"], receipt.get("stopped_by")), ""]
    for rec in records:
        head += _render_area(rec)
    return "\n".join(head)


# ---------------------------------------------------------------------------------------------
# who is the runner


def new_nonce():
    return "vg-" + secrets.token_hex(8)


def _read_brief(f):
    """The brief line of an agent transcript, as a dict; None when the transcript opens with none.

    The brief is the first line, or the first line after a run of queued command attachments: the
    messages the dispatching session had queued, which Claude Code copies in ahead of the brief.
    The first line has no parent and each line after it is parented to the line before, so a
    message from later in the conversation is never read as the brief. Any other leading line
    refuses (#5291).
    """
    parent = None
    while True:
        try:
            obj = json.loads(f.readline(4 * 1024 * 1024))
        except ValueError:
            return None  # the end of the file, a line that is not JSON, or one cut at the cap
        if not isinstance(obj, dict) or obj.get("parentUuid") != parent:
            return None
        if obj.get("type") == "user":
            return obj
        attachment = obj.get("attachment")
        if (obj.get("type") != "attachment" or not isinstance(attachment, dict)
                or attachment.get("type") != "queued_command"):
            return None
        parent = obj.get("uuid")
        if not isinstance(parent, str) or not parent:
            return None


def _prompt_text(obj):
    content = (obj.get("message") or {}).get("content")
    if isinstance(content, str):
        return content
    if isinstance(content, list):
        return "\n".join(b.get("text", "") for b in content if isinstance(b, dict))
    return ""


def find_agent_id(nonce, transcripts=None, max_age_s=3 * 86400):
    """The id of the one subagent whose BRIEF (its first message) carries the nonce.

    The brief is the only place the nonce is put, so this is measured rather than claimed: an agent
    that merely mentions it later, like the session that dispatched it, is not matched. Where the
    brief sits in a transcript is `_read_brief`'s to say.
    """
    if not isinstance(nonce, str) or not NONCE_RE.match(nonce):
        fail("agent-bad-nonce", "%r is not a nonce from `verification.py nonce`" % (nonce,))
    root = transcripts or os.environ.get("VERIFICATION_TRANSCRIPTS") or os.path.expanduser("~/.claude/projects")
    found, cutoff = [], time.time() - max_age_s
    for proj in sorted(os.listdir(root)) if os.path.isdir(root) else []:
        pdir = os.path.join(root, proj)
        for sess in sorted(os.listdir(pdir)) if os.path.isdir(pdir) else []:
            sdir = os.path.join(pdir, sess, "subagents")
            if not os.path.isdir(sdir):
                continue
            for name in sorted(os.listdir(sdir)):
                if not (name.startswith("agent-") and name.endswith(".jsonl")):
                    continue
                path = os.path.join(sdir, name)
                try:
                    if os.path.getmtime(path) < cutoff:
                        continue
                    # Replaced, not refused (#1923): every agent's transcript is read here, and one
                    # holding a byte that is not UTF-8 is not a reason to stop looking for this one.
                    with open(path, errors="replace") as f:
                        brief = _read_brief(f)
                except OSError:
                    continue  # a transcript removed between listing and reading cannot be this agent's
                if brief is not None and nonce in _prompt_text(brief):
                    aid = brief.get("agentId")
                    found.append(aid if isinstance(aid, str) and aid else name[len("agent-"):-len(".jsonl")])
    if not found:
        fail("agent-not-found", "no subagent transcript under %s has %s in its brief: the runner must be"
             " dispatched by the main session with the nonce in its prompt" % (root, nonce))
    if len(set(found)) > 1:
        fail("agent-ambiguous", "%d subagents have %s in their brief (%s): use a fresh nonce per run"
             % (len(found), nonce, ", ".join(found)))
    return found[0]


# ---------------------------------------------------------------------------------------------
# CLI


def _print_problems(err):
    for kind, msg in err.problems:
        print("verification: %s: %s" % (kind, msg), file=sys.stderr)


def _read_stdin():
    # Refused by name rather than replaced (claude-config#1923): what arrives here is a PR body, a
    # comment or a draft that a merge is judged on, so a byte that is not UTF-8 means the text is not
    # what GitHub holds, and judging a stand in for it would decide the merge on text nobody wrote.
    raw = pinned.stdin_bytes()
    try:
        return raw.decode("utf-8", "strict")
    except UnicodeDecodeError as e:
        fail("stdin-not-utf8", "standard input holds a byte that is not UTF-8 (0x%02x at offset %d), so it is not the text it should be"
             % (raw[e.start], e.start))


def _cmd(argv):
    if argv[:2] == ["areas", "validate"] and len(argv) in (3, 5):
        root = argv[4] if len(argv) == 5 and argv[3] == "--root" else None
        if len(argv) == 5 and root is None:
            return None
        if root is None:
            root = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(argv[2]))))
        doc = load_areas(argv[2], root=root)
        print(json.dumps({"ok": True, "areas": area_names(doc), "mode": doc["mode"]}))
        return 0
    if argv[:1] == ["bucket"] and len(argv) >= 2:
        doc = load_areas(argv[1])
        paths = argv[2:] or [l.strip() for l in _read_stdin().splitlines() if l.strip()]
        out = bucket(doc, paths)
        print(json.dumps(out, indent=2))
        p = [("bucket-unowned", "%s is owned by no area and no exemption" % u) for u in out["unowned"]]
        p += [("bucket-ambiguous", "%s is claimed by %s" % (a["path"], " and ".join(a["buckets"])))
              for a in out["ambiguous"]]
        if p:
            raise VerificationError(p)
        return 0
    if argv[:2] == ["guide", "check"] and len(argv) == 3:
        g = load_guide(argv[2])
        print(json.dumps(g, indent=2))
        return 0
    if argv[:2] == ["guide", "stale"] and len(argv) in (4, 6):
        if len(argv) == 6 and argv[4] != "--repo":
            return None
        repo = argv[5] if len(argv) == 6 else os.getcwd()
        print(json.dumps(guide_stale(argv[2], argv[3], repo), indent=2))
        return 0
    if argv == ["done-when"]:
        print(json.dumps(done_when_items(_read_stdin()), indent=2))
        return 0
    if argv[:2] == ["record", "parse"] and len(argv) in (2, 4):
        sha = None
        if len(argv) == 4:
            if argv[2] != "--sha" or not SHA_RE.match(argv[3]):
                return None
            sha = argv[3]
        out = parse_comment(_read_stdin(), sha=sha)
        print(json.dumps(out, indent=2))
        if out["invalid"]:
            raise VerificationError([pr for inv in out["invalid"] for pr in inv["errors"]])
        if sha is not None and not out["matching"]:
            fail("record-other-sha", "no valid record here was made at %s (records are at %s)"
                 % (sha, ", ".join(sorted({r["head_sha"][:7] for r in out["records"]}))))
        return 0
    if argv[:2] == ["record", "render"] and len(argv) == 4 and argv[2] == "--pr-body":
        try:
            with open(argv[3], errors="strict") as f:
                body = f.read()
        except OSError as e:
            fail("render-bad-draft", "the PR body file %s could not be read: %s" % (argv[3], e))
        try:
            draft = json.loads(_read_stdin())
        except ValueError as e:
            fail("render-bad-draft", "the draft on stdin is not JSON: %s" % e)
        sys.stdout.write(render_comment(draft, pr_body=body))
        return 0
    if argv[:2] == ["receipt", "show"] and len(argv) == 3:
        print(json.dumps(load_record(argv[2]), indent=2))
        return 0
    if argv[:2] == ["tally", "due"] and argv[2:] in ([], ["--mark"]):
        print(json.dumps(tally_due(mark=argv[2:] == ["--mark"]), indent=2))
        return 0
    if argv == ["nonce"]:
        print(new_nonce())
        return 0
    if argv[:1] == ["whoami"] and len(argv) == 2:
        print(find_agent_id(argv[1]))
        return 0
    return None


def main(argv):
    try:
        rc = _cmd(argv)
    except VerificationError as e:
        _print_problems(e)
        return e.code
    except UnicodeDecodeError as e:
        # Its files are read strictly and refused here by name (claude-config#1923): an areas file,
        # guide or receipt decides a merge, so it is not judged on a stand in for a byte it holds.
        print("verification: file-not-utf8: a file this reads holds a byte that is not UTF-8 (0x%02x at offset %d)"
              % (e.object[e.start], e.start), file=sys.stderr)
        return 4
    if rc is None:
        print("verification: usage: see the docstring at the top of %s" % os.path.abspath(__file__), file=sys.stderr)
        return 2
    return rc


if __name__ == "__main__":
    sys.stdout.reconfigure(errors="replace")
    sys.exit(main(sys.argv[1:]))
