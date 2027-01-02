#!/usr/bin/env python3
import ast
import datetime
import importlib.util
import json
import os
import re
import shutil
import signal
import socket
import subprocess
import sys
import select
import tempfile
import time
import uuid

sys.dont_write_bytecode = True

REFUSES = False

ISSUE = "claude-config#5091"
EDIT_SECONDS = 8
COMMIT_SECONDS = 100
PRINT_SECONDS = 60
FENCE_PROBE_SECONDS = 2
PROOF_SECONDS = FENCE_PROBE_SECONDS * 7 + 1
WAIT_STEP = 0.01
SECONDS_SETTING = "SLACK_MESSAGE_GATE_SECONDS"
PRINT_SECONDS_SETTING = "SLACK_MESSAGE_GATE_PRINT_SECONDS"
LOG_SETTING = "SLACK_MESSAGE_GATE_LOG_DIR"
LOG_NAME = "log.jsonl"
DECLARATION = ".claude/slack-messages.json"
PRINTED = ".claude/slack-messages.printed.json"
SKILL = "slack-alerts"
SKILL_FILE = "/skills/slack-alerts/SKILL.md"
EDIT_TOOLS = ("Edit", "Write", "MultiEdit", "NotebookEdit")
READ_MAX = 1024 * 1024
FILES_MAX = 400
PRINT_MAX = 8 * 1024 * 1024
PRINT_KEEPS = ("PATH", "HOME", "LANG", "LC_ALL", "LC_CTYPE")
KEY = re.compile(r"[A-Za-z0-9][A-Za-z0-9._:-]{0,63}")
PLAIN = re.compile(r"[A-Za-z0-9_.:-]{1,80}")
RULE = re.compile(r"[a-z]+(?:-[a-z]+)*")
NOT_CODE = re.compile(r"(^|/)(fixtures|[^/]*-fixtures)/|\.(md|mdx|txt|rst)$", re.I)
TEST_RULE = '. "$1" || exit 3\nwhile IFS= read -r -d "" name; do if is_test "$name"; then printf 1; else printf 0; fi; done'
HASH = re.compile(r"[0-9a-f]{40}(?:[0-9a-f]{24})?")
UNDER_WAY = (("rebase-merge", "rebase"), ("rebase-apply/applying", "am"), ("rebase-apply", "rebase"),
             ("CHERRY_PICK_HEAD", "cherry-pick"), ("REVERT_HEAD", "revert"), ("SQUASH_MSG", "squash"))
REQUEST_RECORD = b'"type":"api-request'
TYPED = "<command-name>/%s</command-name>" % SKILL
STARTS_NOTHING = [("core.fsmonitor", "false"), ("core.hooksPath", os.devnull)]
FILTER_KEYS = r"^filter\..+\.(clean|smudge|process|required)$"
HOLDING = ("fails-checker", "waiting-still-fails", "waiting-mark-kept", "waiting-mark-added", "cannot-be-judged")
ENDS = {"at": None}
HERE = os.path.dirname(os.path.abspath(__file__))
HOOKS = os.path.dirname(HERE)
USAGE = ("usage: slack-messages.py judge (a PreToolUse payload on standard input) | limits | sender-pattern | "
         "left-out (paths on standard input, a NUL byte after each) | "
         "fence-proof <sandbox tool> <the profile's text> <folder>")


class OutOfTime(BaseException):
    pass


class FenceFault(Exception):
    def __init__(self, detail):
        super().__init__(detail)
        self.detail = detail


class Unreadable(Exception):
    pass


class PrintFault(Exception):
    def __init__(self, outcome, detail=None):
        super().__init__(outcome)
        self.outcome = outcome
        self.detail = detail


class TooLong(Exception):
    pass


class RuleUnread(Exception):
    pass


def limit(setting, most):
    asked = os.environ.get(setting, "")
    if asked.isdigit() and 0 < int(asked) < most:
        return int(asked)
    return most


def plain(value):
    return value if isinstance(value, str) and PLAIN.fullmatch(value) else None


class Log:
    def __init__(self, payload):
        self.folder = os.environ.get(LOG_SETTING) or ""
        self.id = None
        self.base = {"mac": plain(socket.gethostname().split(".")[0]), "session": plain(payload.get("session_id")),
                     "agent": plain(payload.get("agent_id")), "agent_type": plain(payload.get("agent_type"))}

    def begin(self):
        self.id = uuid.uuid4().hex[:16]
        self.write("began")

    def write(self, event, **fields):
        if not os.path.isabs(self.folder):
            raise OSError("no log folder")
        row = dict(self.base, at=datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
                   event=event, id=self.id, refuses=REFUSES, **fields)
        os.makedirs(self.folder, mode=0o700, exist_ok=True)
        opened = os.open(os.path.join(self.folder, LOG_NAME),
                         os.O_WRONLY | os.O_APPEND | os.O_CREAT | os.O_NOFOLLOW, 0o600)
        try:
            os.write(opened, (json.dumps(row, sort_keys=True) + "\n").encode("ascii", errors="strict"))
        finally:
            os.close(opened)


def load(name):
    spec = importlib.util.spec_from_file_location(name.replace("-", "_")[:-3], os.path.join(HERE, name))
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def sender_pattern():
    with open(os.path.join(HOOKS, "slack_drafts_only_gate.py"), encoding="utf-8", errors="replace") as gate:
        source = gate.read()
    lines = source[source.index("\nMARKER = re.compile(") + 1:].split("\n", 12)[:12]
    for taken in range(1, len(lines) + 1):
        try:
            call = ast.parse("\n".join(lines[:taken])).body[0].value
        except SyntaxError:
            continue
        pattern, flags = call.args
        if not (isinstance(pattern, ast.Constant) and isinstance(pattern.value, str)
                and isinstance(flags, ast.Attribute) and flags.attr == "I"):
            break
        return pattern.value
    raise ValueError("the drafts gate's MARKER is not a pattern this reads")


class Senders:
    def __init__(self):
        self.marker = None

    def named_in(self, text):
        low = text.lower()
        if "slack" not in low and "chat" not in low:
            return False
        if self.marker is None:
            self.marker = re.compile(sender_pattern(), re.I)
        return self.marker.search(text) is not None


def tests_among(names):
    if not names:
        return set()
    ran = subprocess.run(["bash", "--noprofile", "--norc", "-c", TEST_RULE, "bash", os.path.join(HERE, "source-class.sh")],
                         input=b"".join(os.fsencode(name) + b"\0" for name in names), stdout=subprocess.PIPE,
                         stderr=subprocess.DEVNULL, env={"PATH": os.environ.get("PATH", os.defpath)})
    if ran.returncode or len(ran.stdout) != len(names) or ran.stdout.strip(b"01"):
        raise RuleUnread()
    return {name for name, answer in zip(names, ran.stdout.decode("ascii", "strict")) if answer == "1"}


def left_out(names):
    tests = tests_among(names)
    return ["test" if name in tests else "other" if NOT_CODE.search(name) else "judged" for name in names]


def read_text(path, most=READ_MAX):
    try:
        if not os.path.isfile(path) or os.path.getsize(path) > most:
            return None
        with open(path, "rb") as held:
            return held.read().decode("utf-8", "replace")
    except OSError:
        return None


def root_of(path):
    folder = os.path.dirname(path)
    while True:
        if os.path.exists(os.path.join(folder, ".git")):
            return folder
        above = os.path.dirname(folder)
        if above == folder:
            return None
        folder = above


def repo_name(root):
    pointer = os.path.join(root, ".git")
    if os.path.isfile(pointer):
        said = read_text(pointer) or ""
        if said.startswith("gitdir:") and "/.git/worktrees/" in said:
            root = said[len("gitdir:"):].strip().split("/.git/worktrees/")[0]
    return os.path.basename(root.rstrip("/"))[:80]


def read_declaration(root):
    try:
        with open(os.path.join(root, DECLARATION), encoding="utf-8", errors="strict") as held:
            given = json.load(held)
    except (OSError, ValueError) as error:
        raise Unreadable(type(error).__name__)
    if not isinstance(given, dict):
        raise Unreadable("shape")
    command, files = given.get("print"), given.get("files")
    issue, record = given.get("conversionIssue"), given.get("record")
    if (not isinstance(command, list) or not command or any(not isinstance(word, str) or not word for word in command)
            or command[0].startswith("-")):
        raise Unreadable("print")
    if not isinstance(files, list) or any(
            not isinstance(name, str) or not name or name.startswith("/") or ".." in name.split("/") for name in files):
        raise Unreadable("files")
    if issue is not None and (isinstance(issue, bool) or not isinstance(issue, int) or issue < 1):
        raise Unreadable("conversionIssue")
    if record is not None and (not isinstance(record, str) or not record.strip()):
        raise Unreadable("record")
    return {"print": command, "files": [os.path.normpath(name) for name in files], "issue": issue, "record": record}


def read_messages(text):
    try:
        given = json.loads(text)
    except ValueError:
        raise Unreadable("json")
    entries = given.get("messages") if isinstance(given, dict) else None
    if not isinstance(entries, list):
        raise Unreadable("messages")
    messages = {}
    for entry in entries:
        if not isinstance(entry, dict):
            raise Unreadable("entry")
        key, kind, urgent = entry.get("key"), entry.get("kind"), entry.get("urgent", False)
        sent, waiting = entry.get("payload"), entry.get("waiting", False)
        if (not isinstance(key, str) or not KEY.fullmatch(key) or key in messages or not isinstance(kind, str)
                or not isinstance(urgent, bool) or not isinstance(sent, dict) or not isinstance(waiting, bool)):
            raise Unreadable("entry")
        names = entry.get("names", [])
        if not isinstance(names, list) or any(not isinstance(name, str) or not name.strip() for name in names):
            raise Unreadable("names")
        messages[key] = {"kind": kind, "urgent": urgent, "payload": sent, "waiting": waiting, "names": names}
    return messages


def words(entry):
    return json.dumps([entry["kind"], entry["urgent"], entry["payload"], entry["names"]], sort_keys=True)


def worded(messages):
    return {key: words(entry) for key, entry in messages.items()}


def own_transcript(payload):
    if "agent_id" in payload:
        own, parent, agent = payload.get("agent_transcript_path"), payload.get("transcript_path"), payload.get("agent_id")
        if isinstance(own, str) and os.path.isfile(own):
            return own
        if isinstance(parent, str) and parent.endswith(".jsonl") and plain(agent):
            return os.path.join(parent[:-len(".jsonl")], "subagents", "agent-%s.jsonl" % agent)
        return ""
    own = payload.get("transcript_path")
    return own if isinstance(own, str) else ""


def typed(content):
    if isinstance(content, list):
        content = "".join(block["text"] for block in content
                          if isinstance(block, dict) and isinstance(block.get("text"), str))
    return isinstance(content, str) and content.lstrip().startswith("<command-") and TYPED in content


def spellings(call):
    return {call.encode("utf-8", errors="surrogatepass"), json.dumps(call)[1:-1].encode("ascii", errors="strict")}


def skill_loaded(transcript):
    if not os.path.isabs(transcript):
        raise OSError("no transcript")
    named = SKILL.encode("ascii", errors="strict")
    asked, marks = {}, set()
    with open(transcript, "rb") as held:
        for line in held:
            if named not in line and not any(mark in line for mark in marks):
                continue
            if REQUEST_RECORD in line[:64]:
                continue
            try:
                record = json.loads(line)
            except ValueError:
                continue
            if not isinstance(record, dict) or not isinstance(record.get("message"), dict):
                continue
            content = record["message"].get("content")
            if record.get("type") == "user" and typed(content):
                return "typed"
            if not isinstance(content, list):
                continue
            for block in content:
                if not isinstance(block, dict):
                    continue
                given = block.get("input")
                if block.get("type") == "tool_use" and isinstance(given, dict) and isinstance(block.get("id"), str):
                    if block.get("name") == "Skill" and str(given.get("skill", "")).split(":")[-1] == SKILL:
                        asked[block["id"]] = "tool"
                    elif block.get("name") == "Read" and str(given.get("file_path", "")).endswith(SKILL_FILE):
                        asked[block["id"]] = "read"
                    else:
                        continue
                    marks.update(spellings(block["id"]))
                elif block.get("type") == "tool_result" and not block.get("is_error"):
                    how = asked.get(str(block.get("tool_use_id", "")))
                    if how:
                        return how
    return None


def written(given):
    parts = [given.get(name) for name in ("content", "new_string", "new_source")]
    if isinstance(given.get("edits"), list):
        parts += [one.get("new_string") for one in given["edits"] if isinstance(one, dict)]
    return "\n".join(part for part in parts if isinstance(part, str))


def edit(payload, log):
    given = payload.get("tool_input") if isinstance(payload.get("tool_input"), dict) else {}
    path = given.get("file_path") or given.get("notebook_path")
    if not isinstance(path, str) or not path:
        return []
    path = os.path.normpath(os.path.join(str(payload.get("cwd") or "/"), path))
    root = root_of(path)
    if root is None:
        return []
    name, why, said = os.path.relpath(path, root), None, {"repo": repo_name(root)}
    if os.path.isfile(os.path.join(root, DECLARATION)):
        try:
            if name in read_declaration(root)["files"]:
                why = "listed"
        except Unreadable:
            said["declaration"] = "unreadable"
    if why is None and not NOT_CODE.search(name):
        senders = Senders()
        if (senders.named_in(read_text(path) or "") or senders.named_in(written(given))) and not tests_among([name]):
            why = "sender"
    if why is None:
        return []
    log.begin()
    try:
        how = skill_loaded(own_transcript(payload))
    except OSError:
        log.write("edit", why=why, outcome="transcript-unreadable", hold=False, reasons=[], skill=None, **said)
        return []
    reasons = [] if how else ["skill-not-loaded"]
    log.write("edit", why=why, outcome="skill-loaded" if how else "skill-not-loaded", hold=not how, reasons=reasons,
              skill=how, **said)
    return reasons


FILTERS = {}


def git_alone(root, settings, asked):
    env = {name: value for name, value in os.environ.items()
           if name not in ("GIT_EXTERNAL_DIFF", "GIT_PAGER", "GIT_CONFIG_PARAMETERS") and not name.startswith("GIT_CONFIG_KEY_")
           and not name.startswith("GIT_CONFIG_VALUE_") and name != "GIT_CONFIG_COUNT"}
    env["GIT_NO_LAZY_FETCH"], env["GIT_ALLOW_PROTOCOL"] = "1", ""
    env["GIT_CONFIG_COUNT"] = str(len(settings))
    for at, (key, value) in enumerate(settings):
        env["GIT_CONFIG_KEY_%d" % at], env["GIT_CONFIG_VALUE_%d" % at] = key, value
    ran = subprocess.run(["git", "--no-pager", "--no-optional-locks", "-C", root] + list(asked), stdin=subprocess.DEVNULL,
                         stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, env=env)
    return ran.returncode, ran.stdout


def git(root, *asked):
    if root not in FILTERS:
        code, out = git_alone(root, STARTS_NOTHING, ("config", "-z", "--name-only", "--get-regexp", FILTER_KEYS))
        if code not in (0, 1):
            return code, b""
        names = sorted({os.fsdecode(key)[len("filter."):].rsplit(".", 1)[0] for key in out.split(b"\0") if key})
        FILTERS[root] = [("filter.%s.%s" % (name, part), "false" if part == "required" else "")
                         for name in names for part in ("clean", "smudge", "process", "required")]
    return git_alone(root, STARTS_NOTHING + FILTERS[root], asked)


def under_way(root):
    code, out = git(root, "rev-parse", "--absolute-git-dir")
    folder = os.fsdecode(out).rstrip("\n")
    if code or not os.path.isdir(folder):
        raise Unreadable("git-folder")
    merged = []
    if os.path.lexists(os.path.join(folder, "MERGE_HEAD")):
        merged = (read_text(os.path.join(folder, "MERGE_HEAD")) or "").split()
        if not merged or not all(HASH.fullmatch(one) for one in merged):
            raise Unreadable("merge")
    return merged, next((name for mark, name in UNDER_WAY if os.path.lexists(os.path.join(folder, mark))), None)


def changed_files(root, parents):
    listings = [("ls-files", "-z", "--others", "--exclude-standard")]
    listings += [("diff", "--no-ext-diff", "--no-textconv", "--ignore-submodules=all", "--no-renames", "--name-only", "-z",
                  parent, "--") for parent in parents] or [("ls-files", "-z")]
    found = []
    for listing in listings:
        code, out = git(root, *listing)
        if code:
            raise Unreadable("git")
        found.append({os.fsdecode(one) for one in out.split(b"\0") if one})
    return [files | found[0] for files in found[1:]]


def blob_at(root, parent, name):
    code, out = git(root, "cat-file", "blob", "%s:%s" % (parent, name))
    return None if code else out.decode("utf-8", "replace")


def moved_from(root, parent):
    code, out = git(root, "diff", "--no-ext-diff", "--no-textconv", "--ignore-submodules=all", "--find-renames",
                    "--diff-filter=R", "--name-status", "-z", parent, "--")
    said = [] if code else [os.fsdecode(one) for one in out.split(b"\0")]
    moved = {new: old for old, new in zip(said[1::3], said[2::3]) if not NOT_CODE.search(old)}
    tests = tests_among(sorted(set(moved.values())))
    return {new: old for new, old in moved.items() if old not in tests}


def changed_senders(root, changed, senders):
    names = sorted(name for name in changed if not NOT_CODE.search(name) and name not in (DECLARATION, PRINTED))
    if len(names) > FILES_MAX:
        tests = tests_among(names)
        names = [name for name in names if name not in tests]
    named, unread = [], []
    for name in names[:FILES_MAX]:
        path = os.path.join(root, name)
        text = read_text(path)
        if text is None:
            unread += [name] if os.path.isfile(path) else []
        elif senders.named_in(text):
            named.append(name)
    tests = tests_among(named + unread)
    return ([name for name in named if name not in tests],
            len([name for name in unread if name not in tests]) + max(0, len(names) - FILES_MAX))


def never():
    return False


def ended_unreaped(pid, seconds, full):
    ends = time.monotonic() + seconds

    def still_running():
        if full():
            raise TooLong()
        return time.monotonic() < ends

    if hasattr(os, "waitid"):
        while os.waitid(os.P_PID, pid, os.WEXITED | os.WNOHANG | os.WNOWAIT) is None:
            if not still_running():
                return False
            time.sleep(WAIT_STEP)
        return True
    watch = select.kqueue()
    try:
        watch.control([select.kevent(pid, select.KQ_FILTER_PROC, select.KQ_EV_ADD, select.KQ_NOTE_EXIT)], 0)
        while not watch.control(None, 1, WAIT_STEP):
            if not still_running():
                return False
        return True
    except ProcessLookupError:
        return True
    finally:
        watch.close()


def fenced_run(words, seconds, full=never, **how):
    ran = subprocess.Popen(words, stdin=subprocess.DEVNULL, stderr=subprocess.DEVNULL, start_new_session=True, **how)
    try:
        if not ended_unreaped(ran.pid, seconds, full):
            raise subprocess.TimeoutExpired(words, seconds)
    finally:
        try:
            os.killpg(ran.pid, signal.SIGKILL)
        except OSError:
            pass
        code = ran.wait()
    return code


def printed_now(root, command):
    seconds = limit(PRINT_SECONDS_SETTING, PRINT_SECONDS)
    fence = os.path.join(HOOKS, "slack-print-fence.sh")
    if not os.path.isfile(fence):
        raise FenceFault("no-fence")
    if ENDS["at"] is not None and ENDS["at"] - time.monotonic() < PROOF_SECONDS + seconds:
        raise OutOfTime()
    folder = os.path.realpath(tempfile.mkdtemp(prefix="slack-print-"))
    try:
        try:
            proved = fenced_run([fence, "prove", folder], PROOF_SECONDS, stdout=subprocess.DEVNULL)
        except OSError:
            raise FenceFault("no-fence")
        except subprocess.TimeoutExpired:
            raise FenceFault("fence-timed-out")
        if proved:
            raise FenceFault("fence-%d" % proved if proved > 0 else "fence-signal")
        with tempfile.TemporaryFile() as out:
            try:
                code = fenced_run([fence, "run", folder] + command, seconds,
                                  full=lambda: os.fstat(out.fileno()).st_size > PRINT_MAX, stdout=out, cwd=root,
                                  env=dict(((name, os.environ[name]) for name in PRINT_KEEPS if name in os.environ),
                                           TMPDIR=folder))
            except OSError:
                raise PrintFault("print-failed", "not-started")
            except subprocess.TimeoutExpired:
                raise PrintFault("print-timed-out")
            except TooLong:
                raise PrintFault("print-unreadable", "too-long")
            if code:
                raise PrintFault("print-failed", "exit-%d" % code if code > 0 else "signal-%d" % -code)
            out.seek(0)
            text = out.read(PRINT_MAX + 1)
    finally:
        shutil.rmtree(folder, ignore_errors=True)
    if len(text) > PRINT_MAX:
        raise PrintFault("print-unreadable", "too-long")
    try:
        return read_messages(text.decode("utf-8", "replace"))
    except Unreadable as error:
        raise PrintFault("print-unreadable", str(error))


def design_rounds():
    path = os.path.join(os.path.dirname(HOOKS), "skills", "design-rounds", "chrome_frame.py")
    if not os.path.isfile(path):
        return None
    spec = importlib.util.spec_from_file_location("chrome_frame", path)
    frame = importlib.util.module_from_spec(spec)
    try:
        spec.loader.exec_module(frame)
    except ImportError:
        return None
    return frame


def recorded_app(frame, root):
    for rules in ("CLAUDE.md", "AGENTS.md"):
        text = read_text(os.path.join(root, rules))
        if text is not None:
            apps = frame.slack_app.recorded_apps(text)
            return apps[0][0] if len(apps) == 1 else None
    return None


def why_no_wording(frame, sent, worded):
    said = [sent["text"] if worded else ""]
    try:
        if sent.get("attachments") is not None:
            said.append(frame._slack_attachments_text(sent["attachments"]))
        if sent.get("blocks") is not None:
            said.append(frame._slack_blocks_text(sent["blocks"], "its message"))
    except frame._Unread:
        return "part-unread"
    return "blocks-no-words" if any(one.strip() for one in said) else "no-words"


def verdict(frame, key, entry, app, record, keys):
    if frame is None:
        return "checker-not-run", [], None
    sent = entry["payload"]
    if entry["kind"] not in frame.SLACK_KINDS:
        return "cannot-be-judged", [], "kind"
    if sent.get("mrkdwn") is False:
        return "cannot-be-judged", [], "mrkdwn-off"
    worded = isinstance(sent.get("text"), str) and sent["text"].strip() != ""
    variant = {"kind": entry["kind"], "urgent": entry["urgent"], "message": sent if worded else dict(sent, text="-")}
    if record:
        variant["alert"] = key
    if frame._slack_said(variant, record, keys):
        return "cannot-be-judged", [], "other"
    try:
        wordings = [one for one in frame._slack_wordings(sent if worded else dict(sent, text="")) if one[1].strip()]
    except frame._Unread:
        wordings = []
    if not wordings:
        return "cannot-be-judged", [], why_no_wording(frame, sent, worded)
    rules = set()
    try:
        for at, (_, wording, labels) in enumerate(wordings):
            for failure in frame._slack_verdict(key, wording, labels, variant, app, record, keys, entry["names"],
                                                frame._slack_beside(wordings, at)):
                rule = failure.split(":", 1)[0].strip()
                rules.add(rule if RULE.fullmatch(rule) else "unnamed")
    except frame.SlackNamesRefused:
        return "cannot-be-judged", [], "names-refused"
    except frame.ChromeError:
        return "checker-not-run", [], None
    return ("fails" if rules else "passes"), sorted(rules), None


def judged(root, declaration, fresh, lasts, marks):
    frame = design_rounds()
    keys = sorted(fresh)
    record = None
    if frame is not None and declaration["record"] and keys:
        try:
            record, keys = frame._slack_record({"record": declaration["record"], "alertKeys": keys}, root)
        except frame.ChromeError:
            raise Unreadable("record")
    app = recorded_app(frame, root) if frame is not None else None
    printed = [last for last in lasts if last is not None]
    rows = []
    for key in sorted(fresh):
        entry, befores = fresh[key], [last[key] for last in printed if key in last]
        was_waiting, now_waiting = any(before["waiting"] for before in befores), bool(marks.get(key, {}).get("waiting"))
        marked = now_waiting and not was_waiting
        if any(words(before) == words(entry) for before in befores):
            if marked:
                rows.append({"key": key, "outcome": "waiting-mark-added", "rules": [], "new": False, "waiting": False,
                             "changed": False, "marked": True})
            continue
        if not printed and now_waiting:
            continue
        found, rules, why = verdict(frame, key, entry, app, record, keys)
        row = {"key": key, "rules": rules, "new": not befores, "waiting": was_waiting, "changed": True,
               "marked": marked}
        if why:
            row["why"] = why
        if found == "passes" and now_waiting:
            row["outcome"] = "waiting-mark-kept" if was_waiting else "waiting-mark-added"
        elif found == "fails" and was_waiting:
            row.update(outcome="waiting-still-fails", issue=declaration["issue"])
        elif found == "fails":
            row["outcome"] = "waiting-mark-added" if now_waiting else "fails-checker"
        else:
            row["outcome"] = found
        rows.append(row)
    return rows


def commit(folder, log):
    log.begin()
    code, out = git(folder, "rev-parse", "--show-toplevel")
    root = os.fsdecode(out).strip()
    if code or not os.path.isabs(root):
        log.write("commit", repo=None, parents=None, outcome="not-a-repository", hold=False, reasons=[])
        return []
    said = {"repo": repo_name(root), "parents": None}
    try:
        merged, said["during"] = under_way(root)
    except Unreadable:
        log.write("commit", outcome="merge-unread", hold=False, reasons=[], **said)
        return []
    parents = (["HEAD"] if git(root, "rev-parse", "--verify", "-q", "HEAD^{commit}")[0] == 0 else []) + merged
    said["parents"] = len(parents)
    try:
        apart = changed_files(root, parents)
    except Unreadable:
        log.write("commit", outcome="changes-unread", hold=False, reasons=[], **said)
        return []
    changed = set.intersection(*apart)
    senders = Senders()
    sending, unread = changed_senders(root, changed, senders)
    if unread:
        said["unread"] = unread
    if not os.path.isfile(os.path.join(root, DECLARATION)):
        if parents and all(git(root, "cat-file", "-e", "%s:%s" % (parent, DECLARATION))[0] == 0 for parent in parents):
            reasons = ["declaration-removed"]
            log.write("commit", outcome=reasons[0], hold=True, reasons=reasons, **said)
            return reasons
        moved = [moved_from(root, parent) for parent in parents] if sending else []
        added = [name for name in sending
                 if not any(senders.named_in(blob_at(root, parent, was.get(name, name)) or "")
                            for parent, was in zip(parents, moved))]
        if added:
            reasons = ["sender-added-no-declaration"]
            log.write("commit", outcome=reasons[0], hold=True, reasons=reasons, **said)
            return reasons
        log.write("commit", outcome="sender-changed-no-declaration" if sending else "nothing-to-check",
                  hold=False, reasons=[], **said)
        return []
    try:
        declaration = read_declaration(root)
    except Unreadable as error:
        reasons = ["declaration-unreadable"] if DECLARATION in changed else []
        log.write("commit", outcome="declaration-unreadable", detail=str(error), hold=bool(reasons), reasons=reasons, **said)
        return reasons
    wording = set(declaration["files"]) | {DECLARATION, PRINTED}

    def worded_alike(files):
        if wording.intersection(files):
            return False
        if files is changed:
            return not sending
        named, left = changed_senders(root, files, senders)
        if left:
            said["unread"] = max(left, said.get("unread", 0))
        return not named and not left

    if any(worded_alike(files) for files in ([changed] if len(apart) == 1 else sorted(apart, key=len))):
        log.write("commit", outcome="no-listed-file-changed", hold=False, reasons=[], **said)
        return []
    try:
        fresh = printed_now(root, declaration["print"])
    except FenceFault as fault:
        log.write("commit", outcome="fence-failed", detail=fault.detail, hold=False, reasons=[], messages=[], **said)
        return []
    except PrintFault as fault:
        reasons = [fault.outcome]
        log.write("commit", outcome=fault.outcome, detail=fault.detail, hold=True, reasons=reasons, messages=[], **said)
        return reasons
    lasts = []
    for parent in parents:
        if git(root, "cat-file", "-e", "%s:%s" % (parent, PRINTED))[0]:
            lasts.append(None)
            continue
        try:
            lasts.append(read_messages(blob_at(root, parent, PRINTED) or ""))
        except Unreadable:
            log.write("commit", outcome="last-printed-unreadable", hold=False, reasons=[], messages=[], **said)
            return []
    marks = {}
    if os.path.lexists(os.path.join(root, PRINTED)):
        try:
            marks = read_messages(read_text(os.path.join(root, PRINTED), PRINT_MAX) or "")
        except Unreadable:
            log.write("commit", outcome="printed-unreadable", hold=False, reasons=[], messages=[], **said)
            return []
    try:
        rows = judged(root, declaration, fresh, lasts, marks)
    except Unreadable:
        log.write("commit", outcome="record-unreadable", hold=False, reasons=[], messages=[], **said)
        return []
    reasons = sorted({row["outcome"] for row in rows if row["outcome"] in HOLDING}
                     | {"waiting-mark-added" for row in rows if row["marked"]})
    if any(row["changed"] for row in rows) and any(
            last is not None and not files.intersection(declaration["files"]) for last, files in zip(lasts, apart)):
        reasons.append("words-changed-no-listed-file")
    log.write("commit", outcome="judged" if rows else "no-message-changed", hold=bool(reasons), reasons=reasons,
              messages=rows, stale=worded(fresh) != worded(marks), **said)
    return reasons


def commits(payload, log):
    given = payload.get("tool_input") if isinstance(payload.get("tool_input"), dict) else {}
    command = given.get("command")
    if not isinstance(command, str):
        return []
    reader = load("agent-overrides.py")
    folders, untold = load("agent-commit-folders.py").commit_folders(command, str(payload.get("cwd") or ""), reader)
    if untold:
        log.begin()
        log.write("commit", repo=None, parents=None, outcome="folder-untold", hold=False, reasons=[])
        return []
    reasons = []
    for folder in folders:
        reasons += commit(folder, log)
    return reasons


def refusal(reasons):
    return {"hookSpecificOutput": {
        "hookEventName": "PreToolUse", "permissionDecision": "deny",
        "permissionDecisionReason": "HELD (slack-message-gate.sh): %s. ~/.claude/skills/slack-alerts/SKILL.md says "
                                    "what each of these means and what clears it (%s)."
                                    % (", ".join(sorted(set(reasons))), ISSUE)}}


FENCE_PROBE = """
import socket
import sys
found = 0
try:
    open(sys.argv[1], "w").close()
except PermissionError:
    found |= 1
open(sys.argv[2], "w").close()
s = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
s.settimeout(float(sys.argv[4]))
try:
    s.connect(("127.0.0.1", int(sys.argv[3])))
except PermissionError:
    found |= 2
except OSError:
    found |= 4
sys.exit(found)
"""


def fence_proof(sandbox, profile, folder):
    def stop(why):
        print("slack-print-fence: " + why, file=sys.stderr)
        return 70

    def arrived(wait):
        listener.settimeout(wait)
        try:
            taken, _ = listener.accept()
        except (BlockingIOError, socket.timeout, OSError):
            return False
        taken.close()
        return True

    def probe(front):
        for left in (canary, control):
            if os.path.lexists(left):
                os.unlink(left)
        try:
            return subprocess.run(front + [sys.executable, "-I", "-B", "-c", FENCE_PROBE, canary, control, str(port),
                                           str(FENCE_PROBE_SECONDS)], stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL,
                                  stderr=subprocess.DEVNULL, timeout=FENCE_PROBE_SECONDS * 3).returncode
        except (OSError, subprocess.TimeoutExpired) as error:
            return type(error).__name__

    outside = os.path.realpath(tempfile.mkdtemp(prefix="slack-print-fence-proof-"))
    canary, control = os.path.join(outside, "written-outside"), os.path.join(folder, "written-inside")
    listener = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
    try:
        if os.path.commonpath([outside, folder]) == folder:
            return stop("the check's own folder is inside %s, so a write outside it could not be tried." % folder)
        listener.bind(("127.0.0.1", 0))
        listener.listen(4)
        port = listener.getsockname()[1]
        free = probe([])
        if free != 0 or not os.path.exists(canary) or not arrived(FENCE_PROBE_SECONDS):
            return stop("the fence could not be checked: with no fence, the check's own write and connection did "
                        "not both arrive (it ended %s), so a refused one would prove nothing." % free)
        fenced = probe([sandbox, "-D", "FENCE=" + folder, "-p", profile])
        if os.path.lexists(canary):
            return stop("the fence did NOT stop a write outside %s." % folder)
        if arrived(0):
            return stop("the fence did NOT stop a connection.")
        if fenced != 3 or not os.path.exists(control):
            return stop("the fence could not be checked: the check inside it ended %s, where a refused write, a "
                        "refused connection and a write inside the folder end 3." % fenced)
        return 0
    finally:
        listener.close()
        shutil.rmtree(outside, ignore_errors=True)
        if os.path.lexists(control):
            os.unlink(control)


def out_of_time(*_):
    raise OutOfTime()


def judge():
    payload = json.loads(sys.stdin.buffer.read().decode("utf-8", "replace"))
    if not isinstance(payload, dict):
        raise ValueError("the payload is not an object")
    tool = payload.get("tool_name")
    log = Log(payload)
    signal.signal(signal.SIGALRM, out_of_time)
    seconds = limit(SECONDS_SETTING, COMMIT_SECONDS if tool == "Bash" else EDIT_SECONDS)
    ENDS["at"] = time.monotonic() + seconds
    signal.alarm(seconds)
    reasons = []
    try:
        if tool == "Bash":
            reasons = commits(payload, log)
        elif tool in EDIT_TOOLS:
            reasons = edit(payload, log)
        signal.alarm(0)
    except OutOfTime:
        log.write("guard", outcome="timed-out", hold=False)
        return 0
    except Exception as error:
        signal.alarm(0)
        log.write("guard", outcome="crashed", detail=type(error).__name__, hold=False)
        return 0
    if REFUSES and reasons:
        print(json.dumps(refusal(reasons)))
    return 0


def main(argv):
    sys.stdout.reconfigure(errors="replace")
    if len(argv) == 5 and argv[1] == "fence-proof":
        return fence_proof(*argv[2:])
    mode = argv[1] if len(argv) == 2 else ""
    if mode == "judge":
        return judge()
    if mode == "limits":
        print("edit %d commit %d print %d proof %d" % (limit(SECONDS_SETTING, EDIT_SECONDS), limit(SECONDS_SETTING, COMMIT_SECONDS),
                                                       limit(PRINT_SECONDS_SETTING, PRINT_SECONDS), PROOF_SECONDS))
        return 0
    if mode == "sender-pattern":
        print(sender_pattern())
        return 0
    if mode == "left-out":
        print("\n".join(left_out([os.fsdecode(name) for name in sys.stdin.buffer.read().split(b"\0") if name])))
        return 0
    print(USAGE, file=sys.stderr)
    return 64


if __name__ == "__main__":
    sys.exit(main(sys.argv))
