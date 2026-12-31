#!/usr/bin/env python3
"""Build and publish the team's copy of the bigger-is-better skill.

Dan's skill, payload/skills/bigger-is-better/SKILL.md, marks the parts it shares with the team
between `<!-- shared:begin -->` and `<!-- shared:end -->` lines; everything else in it runs his
guard and stays his. The team's copy is the skill's frontmatter, then those parts in order, with
each `<!-- shared:insert NAME -->` line replaced by tools/shared-skill/bigger-is-better/NAME, the
text only the team's copy carries. That copy is published as the bigger-is-better plugin of the
shared plugin repository, a private repository of the team's plugins. This repository is public,
so the shared one is named only in <state>/target, a one line owner/name file kept on the Mac that
publishes and never carried by the sync.

  build    write the copy to --out/SKILL.md and print "<version><TAB><sha256 of the text>"
  publish  build it, and push it when it differs from what is published; claude-sync runs this
           after every receive on the sync clone

What callers can rely on:
  * The copy is refused, and nothing is written, when it names a tool or step of the guard, an
    issue number or one of the personal projects tools/shared-skill/personal-projects.txt lists, or
    mentions Dan (or says he, him or his) anywhere but the quote paragraph under its title. On the
    personal MacBook it is also refused while that Mac's own projects.local.txt holds a project the
    committed list lacks, or is missing, so a new project cannot slip past the check.
  * The version is 1.N.0, N being how many commits on main's first parent line touched the inputs
    (the skill, the team only text and this script). Two Macs at one main compute one version for
    one text. publish refuses to run when this file differs from main's copy, since then the text
    would no longer follow from main alone, and it never pushes over a newer version, nor a
    different text under the version already published.
  * Nothing is pushed unless `claude plugin validate` passes on the marketplace and on the plugin.
  * A publish leaves a record, <state>/status, of "key<TAB>value" lines that
    payload/hooks/shared-skill-behind-notice.sh reads at session start: outcome (ok, skipped,
    failed), reason, the target, the inputs and their blob ids on main, and when it last ran.
    It writes none when the inputs and the target are unchanged since an ok or skipped record
    (nothing to do), or when it is refused under a test suite run. One publish runs at a time per
    state folder: a second waits for <state>/publish.lock, up to SHARED_SKILL_LOCK_SECONDS (900),
    and past that records failed, "another publish held the lock for N seconds".
  * With no <state>/target, publish records a skip and asks GitHub nothing. A Mac whose GitHub
    account cannot push to, or cannot see, the repository the file names also records a skip.
  * publish prints one line when it published, failed or newly skipped, and nothing otherwise.
    It exits 1 when it failed or could not write its record, 0 when it published, had nothing to
    do or skipped, and 2 when it refuses the real shared repository under a test suite run.

Environment (each for tests, or a Mac that keeps its tools elsewhere):
  SHARED_SKILL_REMOTE  a repository to push to in place of the one <state>/target names
  SHARED_SKILL_SLUG    with SHARED_SKILL_REMOTE, the owner/name asked of GitHub; empty asks nothing
  SHARED_SKILL_REMOTE_BASE  what the target's owner/name is appended to, with ".git", to make the
                       remote (default https://github.com/)
                       Under a test suite run, publish refuses (exit 2) unless SHARED_SKILL_REMOTE
                       or SHARED_SKILL_REMOTE_BASE is set, so a suite never reaches GitHub.
  SHARED_SKILL_CLONE   this Mac's working copy of the shared repository (default <state>/shared-repo)
  SHARED_SKILL_GH      the gh command; SHARED_SKILL_CLAUDE the claude command
  SHARED_SKILL_NOW     the time, as epoch seconds
  SHARED_SKILL_LOCK_SECONDS  how long a run waits for another to finish (default 900)
  SHARED_SKILL_LOCK_WAITING  a file written just before a run starts waiting for the lock
"""
import argparse
import fcntl
import hashlib
import json
import os
import re
import shutil
import signal
import socket
import subprocess
import sys
import time
from pathlib import Path

SKILL = "payload/skills/bigger-is-better/SKILL.md"
PARTS = "tools/shared-skill/bigger-is-better"
SELF = "tools/shared-skill/publish.py"
INPUTS = [SKILL, PARTS, SELF]
PROJECT_LIST = "tools/shared-skill/personal-projects.txt"
PERSONAL_MAC = "Daniels-MacBook-Pro-2"
LOCAL_LIST = "projects.local.txt"
PLUGIN = "bigger-is-better"
PLUGIN_SKILL = f"plugins/{PLUGIN}/skills/{PLUGIN}/SKILL.md"
PLUGIN_JSON = f"plugins/{PLUGIN}/.claude-plugin/plugin.json"
MARKETPLACE_JSON = ".claude-plugin/marketplace.json"
GITHUB = "https://github.com/"
TARGET = "target"
SLUG_SHAPE = re.compile(r"[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+")
DEFAULT_REF = "origin/main"
NETWORK_SECONDS = 120
# How long a second run waits for the lock: well past one whole publish, whose network steps are
# each capped at NETWORK_SECONDS.
LOCK_SECONDS = 900

BEGIN = "<!-- shared:begin -->"
END = "<!-- shared:end -->"
INSERT = re.compile(r"^<!-- shared:insert ([A-Za-z0-9][A-Za-z0-9._-]*) -->$")

# Each is checked on every line of the copy. The guard's words name its tools, its steps and the
# offer's fields; the setup's words name parts of Dan's own config a teammate does not have.
EVERYWHERE = [
    (re.compile(r"mcp__\S*"), "names a tool of the guard"),
    (re.compile(r"(?i)\bguards?\b"), "speaks of the guard"),
    (re.compile(r"(?i)\boffer tool\b|\bToolSearch\b|\bpairings?\b|\b(?:away|asleep) mode\b|\bscope modes?\b"),
     "names a step of the guard"),
    (re.compile(r"\b(?:removesPaths|kindOfWork|whatItIsFor|ceilingBasis|ceilingLabel|noticedBy|recurringCost|recurringCostKind|safetyControls)\b"),
     "names a field of the guard's offer"),
    (re.compile(r"(?i)feature-discovery|/plan-lite|/plan-council|/milestone|\bmilestones?\b"),
     "names a part of Dan's own setup"),
    (re.compile(r"#\d+"), "names an issue number"),
]
OUTSIDE_QUOTE = [
    (re.compile(r"\bDan\b"), "mentions Dan outside his quote"),
    (re.compile(r"\b(?:[Hh]e|[Hh]im|[Hh]is)\b"), "says he, him or his outside the quote, so a sentence still speaks of Dan"),
]


class Refused(Exception):
    pass


def git(repo, *args, timeout=60, check=True):
    env = dict(os.environ, GIT_TERMINAL_PROMPT="0")
    try:
        r = subprocess.run(["git", "-C", str(repo), *args], capture_output=True, text=True, timeout=timeout, env=env)
    except subprocess.TimeoutExpired:
        raise Refused(f"git {args[0]} did not finish within {timeout} seconds")
    if check and r.returncode != 0:
        said = (r.stderr or r.stdout).strip().splitlines()
        raise Refused(f"git {args[0]} failed: {said[-1] if said else 'no output'}")
    return r


class Source:
    """The claude-config files the copy is built from: main's (a ref) or this checkout's (the tree)."""

    def __init__(self, repo, ref):
        self.repo, self.ref = Path(repo), ref

    def read(self, path):
        if self.ref is None:
            p = self.repo / path
            if not p.is_file():
                raise Refused(f"{path} is missing")
            return p.read_text(encoding="utf-8")
        r = git(self.repo, "show", f"{self.ref}:{path}", check=False)
        if r.returncode != 0:
            raise Refused(f"{path} is missing from {self.ref}")
        return r.stdout


def this_mac():
    # The same name hooks/lib/this-mac.sh gives: PROJECT_LIST_HOST, else the hostname to its first dot.
    return (os.environ.get("PROJECT_LIST_HOST") or socket.gethostname()).split(".", 1)[0]


def personal_projects(source):
    text = source.read(PROJECT_LIST)
    names = sorted({line.strip() for line in text.splitlines() if line.strip() and not line.lstrip().startswith("#")})
    if not names:
        raise Refused(f"no personal project names could be read from {PROJECT_LIST}, so the copy cannot be checked for them")
    if this_mac() == PERSONAL_MAC:
        # Only this Mac's own list is read, and only here: the work MacBook's names work projects,
        # which must never reach this public repository or a refusal printed from it.
        local = Path(os.environ.get("CLAUDE_HOME") or Path.home() / ".claude") / LOCAL_LIST
        try:
            local_text = local.read_text(encoding="utf-8")
        except OSError:
            raise Refused(f"{local} is not on this Mac, so a project added here since {PROJECT_LIST} was written cannot be ruled out")
        local_names = {p.rstrip("/").rsplit("/", 1)[-1] for p in re.findall(r"^- `(~/[^`]+)`", local_text, re.M)}
        missing = sorted(local_names - set(names))
        if missing:
            raise Refused(f"{local} lists {', '.join(missing)}, which {PROJECT_LIST} does not, so the copy would not be checked for "
                          f"{'it' if len(missing) == 1 else 'them'}. Add each to {PROJECT_LIST} on main")
    return names


def assemble(skill, read_part):
    lines = skill.split("\n")
    if not lines or lines[0] != "---" or "---" not in lines[1:]:
        raise Refused(f"{SKILL} does not start with its frontmatter")
    close = lines.index("---", 1)
    chunks, current, opened = [], None, None
    for number, line in enumerate(lines[close + 1:], start=close + 2):
        mark = line.strip()
        if mark == BEGIN:
            if current is not None:
                raise Refused(f"{SKILL} line {number}: a shared block opens inside the one opened on line {opened}")
            current, opened = [], number
        elif mark == END:
            if current is None:
                raise Refused(f"{SKILL} line {number}: a shared block closes that never opened")
            chunks.append("\n".join(current).strip("\n"))
            current = None
        elif INSERT.match(mark):
            if current is not None:
                raise Refused(f"{SKILL} line {number}: an insert stands inside a shared block")
            chunks.append(read_part(INSERT.match(mark).group(1)).strip("\n"))
        elif mark.startswith("<!-- shared:"):
            raise Refused(f"{SKILL} line {number}: a build mark this tool does not know: {mark}")
        elif current is not None:
            current.append(line)
    if current is not None:
        raise Refused(f"{SKILL}: the shared block opened on line {opened} is never closed")
    chunks = [c for c in chunks if c]
    if not chunks:
        raise Refused(f"{SKILL} marks no shared block")
    return "\n".join(lines[:close + 1]) + "\n\n" + "\n\n".join(chunks) + "\n"


def quote_lines(lines):
    """Line numbers (0 based) of the first paragraph under the title: the quote, where Dan may be named."""
    title = next((i for i, l in enumerate(lines) if l.startswith("# ")), None)
    if title is None:
        return set()
    start = title + 1
    while start < len(lines) and not lines[start].strip():
        start += 1
    end = start
    while end < len(lines) and lines[end].strip():
        end += 1
    return set(range(start, end))


def problems(text, projects):
    lines = text.split("\n")
    quote = quote_lines(lines)
    if not any('"' in lines[i] for i in quote):
        return ["the paragraph under the title is not a quote, so nothing may name Dan"] + problems_in(lines, projects, set())
    return problems_in(lines, projects, quote)


def problems_in(lines, projects, quote):
    rules = list(EVERYWHERE) + [
        (re.compile(r"(?i)(?<![\w-])" + re.escape(name) + r"(?![\w-])"), "names a personal project") for name in projects
    ]
    found = []
    for i, line in enumerate(lines):
        for pattern, what in rules + ([] if i in quote else OUTSIDE_QUOTE):
            for m in pattern.finditer(line):
                found.append(f"line {i + 1} {what} ({m.group(0)}): {line.strip()[:120]}")
    return found


def build(source, with_version=True):
    def read_part(name):
        return source.read(f"{PARTS}/{name}")

    text = assemble(source.read(SKILL), read_part)
    found = problems(text, personal_projects(source))
    if found:
        raise Refused("the built copy is refused: " + "; ".join(found))
    digest = hashlib.sha256(text.encode("utf-8")).hexdigest()
    version = "tree"
    if with_version:
        count = git(source.repo, "rev-list", "--count", "--first-parent", source.ref, "--", *INPUTS).stdout.strip()
        version = f"1.{int(count)}.0"
    return text, version, digest


def version_key(v):
    m = re.fullmatch(r"(\d+)\.(\d+)\.(\d+)", v or "")
    return tuple(int(x) for x in m.groups()) if m else None


# ---------- the record ----------

def read_status(state):
    out = {}
    try:
        for line in (state / "status").read_text(encoding="utf-8").splitlines():
            key, _, value = line.partition("\t")
            out[key] = value
    except OSError:
        pass
    return out


def write_status(state, fields):
    state.mkdir(parents=True, exist_ok=True)
    # Its own name per process: a run whose wait for the lock ran out writes while the holder may.
    tmp = state / f"status.tmp.{os.getpid()}"
    tmp.write_text("".join(f"{k}\t{' '.join(str(v).split())}\n" for k, v in fields.items()), encoding="utf-8")
    tmp.replace(state / "status")


# ---------- publishing ----------

def tool(env_name, name):
    found = os.environ.get(env_name) or shutil.which(name)
    if not found and name == "claude" and os.access(Path.home() / ".local/bin/claude", os.X_OK):
        found = str(Path.home() / ".local/bin/claude")
    return found


def run_tool(cmd, seconds, what):
    try:
        return subprocess.run(cmd, capture_output=True, text=True, timeout=seconds)
    except subprocess.TimeoutExpired:
        raise Refused(f"{what} did not answer within {seconds} seconds")
    except OSError as e:
        raise Refused(f"{what} could not be run: {e}")


def last_words(r):
    said = [l.strip() for l in (r.stdout + "\n" + r.stderr).splitlines() if l.strip()]
    return " / ".join(said[-3:]) if said else "no output"


class Skip(Exception):
    pass


def can_push(slug):
    gh = tool("SHARED_SKILL_GH", "gh")
    if not gh:
        raise Refused(f"gh was not found, so whether this Mac can push to {slug} could not be asked")
    r = run_tool([gh, "api", f"repos/{slug}", "-q", ".permissions.push"], 60, "GitHub")
    answer = r.stdout.strip()
    # GitHub answers 404, never "false", for a private repository the account is not a collaborator on.
    if r.returncode != 0 and "(HTTP 404)" in r.stderr:
        raise Skip(f"this Mac's GitHub account {gh_login(gh)} cannot see {slug}, so the Mac whose account can publishes it")
    if r.returncode != 0 or answer not in ("true", "false"):
        raise Refused(f"GitHub did not say whether this Mac can push to {slug}: {last_words(r)}")
    if answer == "false":
        raise Skip(f"this Mac's GitHub account {gh_login(gh)} cannot push to {slug}, so the Mac whose account can publishes it")


def gh_login(gh):
    return run_tool([gh, "api", "user", "-q", ".login"], 60, "GitHub").stdout.strip() or "in use"


def fresh_clone(clone, remote):
    if (clone / ".git").exists():
        git(clone, "remote", "set-url", "origin", remote)
        git(clone, "fetch", "-q", "origin", timeout=NETWORK_SECONDS)
    else:
        clone.parent.mkdir(parents=True, exist_ok=True)
        if clone.exists():
            shutil.rmtree(clone)
        git(clone.parent, "clone", "-q", remote, str(clone), timeout=NETWORK_SECONDS)
    git(clone, "checkout", "-q", "-B", "main", "origin/main")
    git(clone, "reset", "-q", "--hard", "origin/main")
    git(clone, "clean", "-qfdx")


def set_version(path, version):
    data = json.loads(path.read_text(encoding="utf-8"))
    if "plugins" in data:
        entries = [p for p in data["plugins"] if p.get("name") == PLUGIN]
        if len(entries) != 1:
            raise Refused(f"{MARKETPLACE_JSON} lists {len(entries)} entries named {PLUGIN}, and one is expected")
        entries[0]["version"] = version
    else:
        data["version"] = version
    path.write_text(json.dumps(data, indent=2, ensure_ascii=False) + "\n", encoding="utf-8")


def commit_identity(repo):
    """The user's own git identity as the config repository resolves it. Git would otherwise invent
    one from the account and host name, or refuse, depending on the Mac."""
    found = {key: git(repo, "config", key, check=False).stdout.strip() for key in ("user.name", "user.email")}
    missing = [key for key, value in found.items() if not value]
    if missing:
        how = " and ".join(f"git config --global {key} <{'your name' if key == 'user.name' else 'your email address'}>"
                           for key in missing)
        raise Refused(f"git has no {' and '.join(missing)} set for {repo}, so the shared repository's commit "
                      f"would carry no one's name; set it with {how}")
    return found["user.name"], found["user.email"]


def push_once(clone, remote, slug, text, version, digest, source_commit, identity):
    """One attempt: returns "published", "current" or raises. Raises Skip for a newer published copy."""
    fresh_clone(clone, remote)
    skill_path = clone / PLUGIN_SKILL
    published_text = skill_path.read_text(encoding="utf-8") if skill_path.is_file() else None
    try:
        published = json.loads((clone / PLUGIN_JSON).read_text(encoding="utf-8")).get("version", "")
    except (OSError, ValueError) as e:
        raise Refused(f"{PLUGIN_JSON} in the shared repository could not be read: {e}")
    if published_text == text:
        return "current", published
    ours, theirs = version_key(version), version_key(published)
    if theirs is None:
        raise Refused(f"the published version {published!r} is not a version this tool can compare")
    if theirs == ours:
        raise Refused(f"version {version} is already published with a different text, so this text cannot take that number; "
                      "the copies of main on the two Macs disagree")
    if theirs > ours:
        raise Skip(f"this Mac's copy of main is older than what is published ({published} is published, main here gives {version}), "
                   "so it publishes nothing until it has the newer main")
    skill_path.parent.mkdir(parents=True, exist_ok=True)
    skill_path.write_text(text, encoding="utf-8")
    set_version(clone / PLUGIN_JSON, version)
    set_version(clone / MARKETPLACE_JSON, version)
    claude = tool("SHARED_SKILL_CLAUDE", "claude")
    if not claude:
        raise Refused("the claude command was not found, so the copy could not be validated, and nothing unvalidated is pushed")
    for target in (clone, clone / "plugins" / PLUGIN):
        r = run_tool([claude, "plugin", "validate", str(target)], NETWORK_SECONDS, "claude plugin validate")
        if r.returncode != 0:
            raise Refused(f"claude plugin validate refused {target.name}: {last_words(r)}")
    git(clone, "add", "-A")
    git(clone, "-c", f"user.name={identity[0]}", "-c", f"user.email={identity[1]}", "commit", "-q", "-m",
        f"Update {PLUGIN} to {version}\n\nBuilt from claude-config {source_commit[:12]}, text sha256 {digest[:16]}.")
    r = git(clone, "push", "-q", "origin", "HEAD:refs/heads/main", timeout=NETWORK_SECONDS, check=False)
    if r.returncode != 0:
        raced = re.search(r"fetch first|non-fast-forward", r.stderr)
        raise Raced(last_words(r)) if raced else Refused(f"the push to {slug or remote} was refused: {last_words(r)}")
    return "published", version


class Raced(Exception):
    pass


def read_target(state):
    """The shared repository's owner/name from <state>/target, or "" when the file is absent."""
    path = state / TARGET
    try:
        lines = [l.strip() for l in path.read_text(encoding="utf-8").splitlines() if l.strip()]
    except FileNotFoundError:
        return ""
    except OSError as e:
        raise Refused(f"{path} could not be read: {e}")
    if len(lines) != 1 or not SLUG_SHAPE.fullmatch(lines[0]):
        raise Refused(f"{path} must hold one line, the shared repository's owner/name, and it does not")
    return lines[0]


def publish(args):
    """One publish at a time per state folder: two receives can start this at once, and they would
    share one working copy and one record. A run that finds the lock held waits its turn, then reads
    main and the record afresh, so it publishes a newer main the holder never saw, or finds nothing
    to do. Past LOCK_SECONDS it records a failed run instead. flock is released when the process
    ends, so a crashed holder leaves no stale lock."""
    remote = os.environ.get("SHARED_SKILL_REMOTE", "")
    base = os.environ.get("SHARED_SKILL_REMOTE_BASE", "")
    # Refused before the lock, so a suite run writes nothing into a state folder it may not own.
    if not remote and not base and os.environ.get("CLAUDE_SUITE_RUN_ID"):
        print(f"Refusing to publish: this is a test suite run (CLAUDE_SUITE_RUN_ID={os.environ['CLAUDE_SUITE_RUN_ID']}) "
              "and neither SHARED_SKILL_REMOTE nor SHARED_SKILL_REMOTE_BASE is set, so GitHub would be used.")
        return 2
    state = Path(args.state)
    try:
        state.mkdir(parents=True, exist_ok=True)
        lock = open(state / "publish.lock", "a")
    except OSError as e:
        print(f"The {PLUGIN} plugin was not published: its lock and record in {state} could not be written: "
              f"{type(e).__name__}: {e}.")
        return 1
    with lock:
        try:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            if not wait_for_lock(lock):
                seconds = lock_seconds()
                now = int(os.environ.get("SHARED_SKILL_NOW") or time.time())
                old = read_status(state)
                reason = f"another publish held the lock for {seconds} seconds"
                return record_run(state, old, dict(old, attempted_at=now), now, "failed", reason,
                                  f"The {PLUGIN} plugin was not published: {reason}.")
        return publish_locked(args)


class LockWaitOver(Exception):
    pass


def lock_seconds():
    raw = os.environ.get("SHARED_SKILL_LOCK_SECONDS", "")
    return int(raw) if raw.isdigit() and int(raw) > 0 else LOCK_SECONDS


def wait_for_lock(lock):
    """Blocks until the lock is ours, or LOCK_SECONDS pass. Returns whether it is ours.
    SHARED_SKILL_LOCK_WAITING names a file written just before blocking, so a test can tell a run
    that is waiting from one that has not reached the lock."""
    marker = os.environ.get("SHARED_SKILL_LOCK_WAITING")
    if marker:
        Path(marker).write_text("", encoding="utf-8")

    def over(signum, frame):
        raise LockWaitOver()

    previous = signal.signal(signal.SIGALRM, over)
    signal.alarm(lock_seconds())
    try:
        fcntl.flock(lock, fcntl.LOCK_EX)
        return True
    except LockWaitOver:
        return False
    finally:
        signal.alarm(0)
        signal.signal(signal.SIGALRM, previous)


def record_run(state, old, record, now, outcome, reason="", line=None):
    """Writes the record of this run and prints its line. Returns the exit code."""
    record["outcome"], record["reason"] = outcome, reason
    if outcome == "failed":
        record["behind_since"] = old.get("behind_since") if old.get("outcome") == "failed" and old.get("behind_since") else now
    try:
        write_status(state, record)
    except Exception as e:
        # Without a record the session start notice would go on reading the last run's.
        print(f"The {PLUGIN} plugin's record could not be written to {state / 'status'}: {type(e).__name__}: {e}.")
        if line:
            print(line)
        return 1
    if line:
        print(line)
    return 1 if outcome == "failed" else 0


def publish_locked(args):
    now = int(os.environ.get("SHARED_SKILL_NOW") or time.time())
    repo, state = Path(args.repo).resolve(), Path(args.state)
    remote = os.environ.get("SHARED_SKILL_REMOTE", "")
    base = os.environ.get("SHARED_SKILL_REMOTE_BASE", "")
    slug = os.environ.get("SHARED_SKILL_SLUG", "") if remote else None
    clone = Path(os.environ.get("SHARED_SKILL_CLONE") or state / "shared-repo")
    old = read_status(state)
    record = {"outcome": "", "reason": "", "ref": args.ref, "inputs": " ".join(INPUTS), "source_commit": "",
              "source_blobs": "", "built_hash": "", "version": "", "attempted_at": now,
              "behind_since": "", "target": "", "published_version": old.get("published_version", ""),
              "published_hash": old.get("published_hash", "")}

    def finish(outcome, reason="", line=None):
        return record_run(state, old, record, now, outcome, reason, line)

    try:
        if slug is None:
            slug = read_target(state)
            if slug:
                remote = (base or GITHUB) + slug + ".git"
        record["target"] = slug or remote
        record["source_commit"] = git(repo, "rev-parse", "--verify", f"{args.ref}^{{commit}}").stdout.strip()
        record["source_blobs"] = " ".join(
            f"{p}={git(repo, 'rev-parse', '--verify', '-q', f'{args.ref}:{p}', check=False).stdout.strip()}" for p in INPUTS)
        if (old.get("outcome") in ("ok", "skipped") and old.get("source_blobs") == record["source_blobs"]
                and old.get("target", "") == record["target"]):
            return 0
        mine = Path(__file__).resolve().read_bytes()
        theirs = git(repo, "show", f"{args.ref}:{SELF}", check=False)
        if theirs.returncode != 0 or theirs.stdout.encode("utf-8") != mine:
            raise Refused(f"this Mac's {SELF} differs from main's copy, so what it builds would no longer follow from main's text; "
                          "it publishes once the two match")
        text, version, digest = build(Source(repo, args.ref))
        record.update(built_hash=digest, version=version)
        if not remote:
            raise Skip("no shared repository is set on this Mac")
        if slug:
            can_push(slug)
        identity = commit_identity(repo)
        for attempt in (1, 2):
            try:
                result, published = push_once(clone, remote, slug, text, version, digest, record["source_commit"], identity)
                break
            except Raced as e:
                if attempt == 2:
                    raise Refused(f"the push to {slug or remote} was refused twice because the shared repository moved: {e}")
        record.update(published_version=published, published_hash=digest)
        if result == "current":
            return finish("ok")
        return finish("ok", line=f"Published the {PLUGIN} plugin {version} to {slug or remote}.")
    except Skip as e:
        said = old.get("outcome") == "skipped" and old.get("built_hash") == record["built_hash"] and old.get("reason") == str(e)
        return finish("skipped", str(e), None if said else f"Did not publish the {PLUGIN} plugin: {e}.")
    except Refused as e:
        return finish("failed", str(e), f"The {PLUGIN} plugin was not published: {e}.")
    except Exception as e:
        reason = f"an unexpected {type(e).__name__}: {e}"
        return finish("failed", reason, f"The {PLUGIN} plugin was not published: {reason}.")


def main():
    here = Path(__file__).resolve().parents[2]
    home = Path(os.environ.get("CLAUDE_HOME") or Path.home() / ".claude")
    p = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    sub = p.add_subparsers(dest="command", required=True)
    b = sub.add_parser("build", help="write the team's copy and print its version and hash")
    b.add_argument("--repo", default=str(here))
    b.add_argument("--ref", default=DEFAULT_REF)
    b.add_argument("--from-tree", action="store_true", help="read this checkout's files instead of the ref, with no version")
    b.add_argument("--out", required=True)
    u = sub.add_parser("publish", help="build, and push when it differs from what is published")
    u.add_argument("--repo", default=str(here))
    u.add_argument("--ref", default=DEFAULT_REF)
    u.add_argument("--state", default=str(home / "state" / "shared-skill"))
    args = p.parse_args()
    if args.command == "publish":
        return publish(args)
    try:
        text, version, digest = build(Source(args.repo, None if args.from_tree else args.ref), not args.from_tree)
    except Refused as e:
        print(f"refused: {e}", file=sys.stderr)
        return 1
    out = Path(args.out)
    out.mkdir(parents=True, exist_ok=True)
    (out / "SKILL.md").write_text(text, encoding="utf-8")
    print(f"{version}\t{digest}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
