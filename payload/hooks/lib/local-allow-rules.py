#!/usr/bin/env python3
"""local-allow-rules.py: judge, and on Dan's answer tidy, a project's local allow rules (claude-config#1582).

Answering a permission prompt with "Yes, don't ask again" saves that exact command as an allow rule
in the project's .claude/settings.local.json, which is out of git and read by nothing we own. They
pile up: on 2026-10-21 to 23 Slate, Bidspoke and PET each opened every session with Claude Code's
"allows any option at its *" warnings for one off grep, rg, ls and curl rules, and Bidspoke's rules
held a live Cloudflare and Supabase token in plain text. Dan chose "Sweep and report" on 2026-10-23:
flag, say once, and remove only what he picks.

  sweep   --file F --project P     run by local-allow-sweep.sh at session start, with the hook's
                                   input on stdin. Prints what to tell Dan and the picker to offer,
                                   or nothing. Never changes the file.
  remove  --project P --rules R    run on Dan's picker answer. R is "pos:fingerprint,..." exactly as
                                   the sweep printed it.

WHAT IS FLAGGED, per rule:
  holds a key or token   the one redactor, lib/review-redact.sed through ar_redact in
                         ai-review-common.sh, would change it. That is the detector the lessons review
                         already trusts with exactly this case (a Supabase key inside a curl rule,
                         Bidspoke 2026-09-24), so there is no second list of secret shapes (L370,
                         L655). claude-sync's scan_secrets is not used: it lives outside the payload,
                         so no installed hook can read it, and it has no rule for a bearer header.
  one off                a * inside a Bash command (anything but a trailing prefix wildcard), a path
                         into dist/ or a temp folder (/tmp and /var/tmp, with or without /private
                         before them, var/folders, TMPDIR, a scratchpad), or an
                         exact Bash rule with literal arguments (a quoted string, a path argument, a
                         number of three or more digits such as a process id, an env assignment, a
                         pipe or chain, or more than four words). A prefix rule (cmd:* or "cmd *") is
                         one off only when its prefix holds a quoted string. A repository's own
                         .claude/worktrees is not a temp folder (claude-config#4608): a script kept in
                         a worktree is used for as long as its branch lives. A worktree that itself
                         sits in a temp folder is still caught by that folder. The counts behind each
                         shape are in DESIGN.md.

WHAT IS PRINTED OF A RULE: its position, its kinds and its name, never its text. The name is its tool,
its program, and where the first path among its words starts, because a pick removes a rule and
its number and kinds alone do not say which rule that is (claude-config#4608). Nothing reaches the
name but one of Claude Code's own tool names, a program name or a path already on this machine.
The redactor has shapes for a token after a flag named for one and for a bare Cloudflare token
(claude-config#1585), but a key in a shape it lacks could sit where a path would, so what is shown
does not rest on the detector being complete (L27):
  a rule the redactor would change shows no path at all, wherever its key sits;
  a word holding = is never a path, and neither is a word with no slash;
  every part of a shown path exists on this machine: under / for a word starting with a slash,
    under the home folder for ~/, under the project for anything else. The first part that does
    not exist, and everything after it, is "...". A key is not the name of a folder that exists,
    and neither is the organization in an API path;
  a part that exists is still "[hidden]" when it is not made of plain characters (letters, digits
    and . _ + -, so never an @), is over 32 characters, or is opaque (it holds 16 hex digits in a
    row, or 20 letters and digits in a row with both in them), wherever it sits in the path: a
    cloud drive's folder is named for an account's address, and a cache folder for a hash. A word
    showing no real name is not a path;
  a path is shown to 64 characters, written from ~ under the home folder;
  the program is the first word that is not an assignment (NAME=value), by its last name, when
    that passes the tests of a path part (plain, 32 characters at most, not opaque) and is on this
    machine: a first word with a slash is a program only where that path exists, so the last part
    of a URL is never one, and a bare first word only where a folder on the PATH holds a file of
    that name, so a token run as a command is not shown. A shell builtin, an alias or a function
    is on no PATH folder, so its rule is named by the tool alone;
  the command's words are read as a shell reads them, quotes honored, split on a space, a tab
    and a new line only, and only as far as the program. No program is shown after a word holding
    a quote or an escape (a word inside a quoted value is not the program), after an assignment
    with nothing behind its =, after an assignment whose value holds $, a backtick, an opening
    bracket, or one of | & ; < > (a substitution or an array can run past the next space, so the
    word after it may still be inside the value, and a separator ends the command inside the
    word), when a quote before the program never closes, or for a first word starting with a
    dash. An opening brace with no $ before it ends at the space, so the word after it is named;
  the name before the bracket of a rule that is not a Bash rule is never shown as typed. One of
    Claude Code's own tools (CLAUDE_CODE_TOOLS below) shows as that tool, a name starting mcp__
    shows as "an MCP tool", and anything else shows as "rule". The name is the whole text before
    the bracket, or the whole rule where there is no bracket;
  the label and the name are handed to the redactor in the same run as the rules. A name it would
    change loses its path, and a label it would change loses its program.
Only a rule that can be in an offer is named, so a start with nothing to offer looks nothing up.
The lookups, of paths and of programs on the PATH, share one time limit (LOCAL_ALLOW_LOOKUP_SECONDS,
2 by default): a lookup still waiting when it passes is broken off by an alarm, nothing is looked
up after it, the rules are named by what was already known, and the offer says so. Past the limit
less is shown, never more.

ONLY A NEW SESSION OFFERS, AND ONLY A RULE AN EARLIER ONE SAW (claude-config#4608). Claude Code runs the
hook again at every resume, /clear and compaction, and names which in the hook input's "source". A
flagged rule not in the record at one of those was added after the session started, most often by the
"Yes, don't ask again" this session just answered, so it is not offered and not recorded. A new
session is not enough either: a rule another session saved a minute ago is older than the session
starting now. So a new session records each flagged rule it has not met as seen and offers none of
those, and a rule is offered only from the new session after the one that first saw it. An offer
leaves out the rules first seen at that start and says how many, and no option of it, grouped or not,
removes one of them. When the source cannot be read, or is one this check does not know, nothing is
offered or recorded. That is said only at such a start where a flagged rule is not in the record or
is seen and not yet offered, and at each one while that holds, because a source that is never
readable would otherwise switch the check off in silence. With every flagged rule already offered,
such a start says nothing.

THE RECORD, ~/.claude/state/local-allow-sweep/<key>, one per settings file. It holds a fingerprint (a
12 character sha256 prefix of the whole rule) to a line and never a rule's text: a bare one for a
rule already offered, "seen:" before one seen and not yet offered, and "unjudgeable:" before the key
of a file said to be unjudgeable. A record written before the seen lines existed holds bare
fingerprints only and reads as it always did. ~/.claude/state is not one of the folders claude-sync
carries, so the record stays on this Mac.
  ONCE PER SET. It speaks again only when a rule seen at an earlier start has not been offered, so a
    removal of some rules, or Dan keeping them, is not said again on every session.
  A RULE THAT IS GONE LEAVES IT. At a new session the fingerprint of a rule no longer flagged in the
    file is dropped, so the same rule saved again is new again. For that the record is opened when
    nothing is flagged too; a file never flagged has none, and none is written for it.
  A RECORD THAT CANNOT BE READ is no evidence that any rule was seen before, so nothing is offered,
    one line says so with the reason (there is none yet, it could not be opened, or it holds a line
    this check did not write), and a new record is written over it, so the next new session offers.
    The record was the only copy of which rules were already offered and kept, so that offer holds
    those too, once, and the one line says so.
    A record that cannot be written is said at every start, since the rules would otherwise be new
    for ever and never offered.

REMOVAL (L5, L9). In order, and each step refuses before the next: parse the file; find every picked
rule by its fingerprint at its position (a file changed since the sweep refuses, never guesses, L237);
copy the file to a backup OUTSIDE ~/.claude (the sync keeps out only names ending exactly in
.local.json, and its repository is public) and read the copy back; cut the picked strings out of the
raw text, so every byte outside the allow list is untouched; check the result parses to the same
document minus exactly those rules; write it to a temporary file beside the original and rename it
over, so a failed write leaves the original as it was.

Environment (seams for tests):
  LOCAL_ALLOW_STATE_DIR      where the records are kept (default ~/.claude/state/local-allow-sweep)
  LOCAL_ALLOW_BACKUP_DIR     where backups go (default ~/.claude-allow-rule-backups)
  LOCAL_ALLOW_REVIEW_COMMON  the ai-review-common.sh whose ar_redact is the detector
  LOCAL_ALLOW_LOOKUP_SECONDS how long the lookups of one sweep may take in all (default 2, which
                             also stands in for a value that is not a length of time)
"""

import hashlib
import json
import math
import os
import re
import shlex
import signal
import subprocess
import sys
import tempfile
import time
from json.decoder import scanstring

HERE = os.path.dirname(os.path.abspath(__file__))
ISSUE = "claude-config#1582"
SECRET = "holds a key or token"
WILD = "a * inside the command"
TEMP = "a path into dist or a temp folder"
LITERAL = "literal arguments"
FP_LEN = 12


def home():
    return os.path.expanduser("~")


def claude_home():
    return os.environ.get("CLAUDE_HOME") or os.path.join(home(), ".claude")


def fingerprint(rule):
    # A rule is a JSON string, so a lone \ud800 escape in the file is a lone surrogate here, and a
    # bare encode raised on it (claude-config#1944). surrogatepass hashes it, and gives every other
    # rule the fingerprint it always had.
    return hashlib.sha256(rule.encode("utf-8", "surrogatepass")).hexdigest()[:FP_LEN]


# ---- reading the file ------------------------------------------------------------------------

class Unjudgeable(Exception):
    """The file could not be read or is not the shape a settings file has. Its text is the reason."""


class DetectorBroken(Unjudgeable):
    """The redactor could not run: our install is broken, not Dan's file, so it is never recorded."""


def read_bytes(path):
    try:
        with open(path, "rb") as f:
            return f.read()
    except OSError as e:
        raise Unjudgeable("could not be read (%s)" % (e.strerror or e.__class__.__name__))


_WS = " \t\n\r"
_NUM = re.compile(r"-?(?:0|[1-9][0-9]*)(?:\.[0-9]+)?(?:[eE][+-]?[0-9]+)?")
_TARGET = ("permissions", "allow")


def _skip(s, i):
    while i < len(s) and s[i] in _WS:
        i += 1
    return i


def _value(s, i, path, out):
    """Parse one JSON value at s[i:]; return (value, end). Records where permissions.allow and each
    of its elements sit in the raw text, which json.loads cannot say."""
    i = _skip(s, i)
    c = s[i:i + 1]
    if c == "{":
        obj = {}
        i = _skip(s, i + 1)
        if s[i:i + 1] == "}":
            return obj, i + 1
        while True:
            i = _skip(s, i)
            if s[i:i + 1] != '"':
                raise ValueError("expected a key at character %d" % i)
            key, i = scanstring(s, i + 1)
            i = _skip(s, i)
            if s[i:i + 1] != ":":
                raise ValueError("expected ':' at character %d" % i)
            obj[key], i = _value(s, i + 1, path + (key,), out)
            i = _skip(s, i)
            if s[i:i + 1] == ",":
                i += 1
                continue
            if s[i:i + 1] == "}":
                return obj, i + 1
            raise ValueError("expected ',' or '}' at character %d" % i)
    if c == "[":
        start = i
        arr, elems = [], []
        i = _skip(s, i + 1)
        if s[i:i + 1] != "]":
            while True:
                i = _skip(s, i)
                es = i
                v, i = _value(s, i, path + (len(arr),), out)
                arr.append(v)
                elems.append((es, i))
                i = _skip(s, i)
                if s[i:i + 1] == ",":
                    i += 1
                    continue
                if s[i:i + 1] == "]":
                    break
                raise ValueError("expected ',' or ']' at character %d" % i)
        if path == _TARGET:
            out["array"] = (start, i + 1)
            out["elems"] = elems
        return arr, i + 1
    if c == '"':
        return scanstring(s, i + 1)
    for word, v in (("true", True), ("false", False), ("null", None)):
        if s.startswith(word, i):
            return v, i + len(word)
    m = _NUM.match(s, i)
    if m and m.group(0):
        t = m.group(0)
        return (float(t) if any(ch in t for ch in ".eE") else int(t)), m.end()
    raise ValueError("unexpected character at %d" % i)


def parse(raw):
    """-> (text, document, spans). spans has 'array' and 'elems' when permissions.allow is a list."""
    try:
        # Strict, and refused by name below (#1923): the settings file is rewritten from this text.
        text = raw.decode("utf-8", "strict")
    except UnicodeDecodeError:
        raise Unjudgeable("could not be read as JSON (it is not UTF-8 text)")
    try:
        doc = json.loads(text)
    except ValueError as e:
        raise Unjudgeable("could not be read as JSON (%s)" % e)
    spans = {}
    try:
        mine, end = _value(text, 0, (), spans)
        if _skip(text, end) != len(text):
            raise ValueError("text after the document")
    except (ValueError, IndexError) as e:
        raise Unjudgeable("could not be read as JSON here, though Python's reader took it (%s)" % e)
    if mine != doc:
        raise Unjudgeable("could not be read as JSON consistently (two readers disagree, likely a repeated key)")
    if not isinstance(doc, dict):
        raise Unjudgeable("is not a JSON object")
    perms = doc.get("permissions")
    if perms is None:
        return text, doc, {}
    if not isinstance(perms, dict):
        raise Unjudgeable("has a permissions value that is not an object")
    allow = perms.get("allow")
    if allow is None:
        return text, doc, {}
    if not isinstance(allow, list):
        raise Unjudgeable("has a permissions.allow that is not a list")
    if not all(isinstance(r, str) for r in allow):
        raise Unjudgeable("has a permissions.allow holding something other than text")
    return text, doc, spans


def allow_rules(doc):
    return list(((doc.get("permissions") or {}).get("allow")) or [])


# ---- judging a rule ------------------------------------------------------------------------------

_BASH = re.compile(r"^Bash\((.*)\)$", re.S)
# The names Claude Code gives its own tools: its tools reference, the tools its type definitions
# declare, and the names earlier versions used, which a rule saved then still holds. The one list a
# name before a bracket is shown from, so a name missing here reads "rule", which hides the tool
# and shows nothing typed.
CLAUDE_CODE_TOOLS = frozenset("""
Agent AppifactRepl Artifact ArtifactCheck ArtifactComments ArtifactData AskUserQuestion Bash
BashOutput ClaudeDesign CronCreate CronDelete CronList DesignSync Edit EndConversation
EnterPlanMode EnterWorktree ExitPlanMode ExitWorktree FetchInboxMessage GetTask Glob Grep
KillShell LS LSP ListAgents ListConnectors ListMcpResourcesTool ListPlugins ListSkills Monitor
MultiEdit NotebookEdit NotebookRead OfferChromeSetup Poll PowerShell Projects ProposeGoal
PublishPlugin PushNotification REPL Read ReadMcpResourceDirTool ReadMcpResourceTool
ReadNotifications RemoteTrigger ReportFindings ScheduleWakeup SearchMcpRegistry SearchPlugins
SearchSkills SendFeedback SendFile SendMessage SendUserFile SendUserMessage ShareOnboardingGuide
ShowOnboardingRolePicker Skill SlashCommand SubagentHandback SuggestConnectors
SuggestPluginInstall SuggestSkills Task TaskCreate TaskGet TaskList TaskOutput TaskStop
TaskUpdate TodoWrite ToolSearch WaitForMcpServers WebFetch WebSearch Workflow Write
memory_list memory_read memory_write propose_skills request_computer
""".split())
MCP_TOOL = "an MCP tool"
_TEMP = re.compile(
    r"(?<![A-Za-z0-9_.-])dist/"
    r"|(?<![A-Za-z0-9_.-])(?:/private)?(?:/var)?/tmp(?![A-Za-z0-9_.-])"
    r"|/var/folders/"
    r"|\$\{?TMPDIR"
    r"|/scratchpad(?![A-Za-z0-9_.-])"
)
_ANY_TOOL = re.compile(r"^[A-Za-z_][A-Za-z0-9_]*\((.*)\)$", re.S)
_PATH_NAME = re.compile(r"^[A-Za-z0-9._+-]{1,32}$")
_HEX_RUN = re.compile(r"[0-9A-Fa-f]{16,}")
_LONG_RUN = re.compile(r"[A-Za-z0-9]{20,}")
PATH_SHOWN = 64
HIDDEN = "[hidden]"
LOOKUP_SECONDS = 2.0
_CHAIN = re.compile(r"[|;<>`]|&&|\$\(")
_ASSIGNMENT = re.compile(r"^[A-Za-z_][A-Za-z0-9_]*=(.*)$", re.S)
# What a shell splits a command's words on. A carriage return is not one of them.
_WORD_BREAK = " \t\n"
_WORDS = re.compile("[^%s]+" % _WORD_BREAK)
# What makes an assignment's value more than one plain word to a shell. $( ), $[ ], ${ }, backticks
# and an array's brackets can run past the next space, and a separator ends the command inside the
# word, so the program is no longer the word after it. A brace with no $ before it is not here: a
# shell ends that word at the space and runs the word after it.
_NOT_ONE_WORD = re.compile(r"[$`(|&;<>]")
_NUMBER_ARG = re.compile(r"^[0-9]{3,}$")


def _prefix_part(cmd):
    """The command with a trailing prefix wildcard taken off, and whether there was one."""
    for tail in (":*", " *", "*"):
        if cmd.endswith(tail):
            return cmd[: -len(tail)], True
    return cmd, False


def opaque(name):
    """Whether a name reads as a key rather than as something somebody named: it holds 16 or more
    hex digits in a row, or 20 or more letters and digits in a row with both in them. Meant to hide
    too much: hiding a real folder's name costs a less exact line, and showing a key costs the key.
    An address needs no test here: @ is not one of the plain characters a shown name is made of."""
    if _HEX_RUN.search(name):
        return True
    return any(re.search(r"[0-9]", run) and re.search(r"[A-Za-z]", run) for run in _LONG_RUN.findall(name))


def plain_name(name):
    """Whether a name may be shown as it is written: plain characters, 32 at most, and not opaque.
    The one test for a part of a path and a program."""
    return bool(_PATH_NAME.match(name)) and not opaque(name)


class _TooSlow(Exception):
    """Raised by the alarm inside a lookup that is still waiting when the time limit passes."""


class Lookups:
    """Whether a path exists on this machine, asked once per path and only inside a time limit, so a
    disk that does not answer cannot hold the session start. Past the limit every path not already
    known reads as not there, which shows less, never more. Used as a context manager, which is what
    starts the clock; a limit of zero or less looks nothing up at all."""

    def __init__(self, seconds):
        self.known, self.seconds, self.gave_up = {}, seconds, seconds <= 0
        self._asking, self._before = False, None
        # Only an entry that is a full path: an empty one stands for whichever folder the hook runs
        # in, and a file there says nothing about a program.
        self.path_folders = [d for d in os.environ.get("PATH", "").split(os.pathsep) if d.startswith(os.sep)]

    def _late(self, signum, frame):
        self.gave_up = True
        # Raised only while a lookup is waiting: that is the one place a raise is caught, and the
        # raise is what breaks the wait off.
        if self._asking:
            raise _TooSlow()

    def __enter__(self):
        if not self.gave_up:
            self._before = signal.signal(signal.SIGALRM, self._late)
            try:
                signal.setitimer(signal.ITIMER_REAL, self.seconds)
            except (ValueError, OverflowError, OSError):
                # Longer than the timer takes, so the default stands in for it.
                self.seconds = LOOKUP_SECONDS
                signal.setitimer(signal.ITIMER_REAL, self.seconds)
        return self

    def __exit__(self, *exc):
        if self._before is not None:
            signal.setitimer(signal.ITIMER_REAL, 0)
            signal.signal(signal.SIGALRM, self._before)
            self._before = None
        return False

    def __call__(self, path):
        if path in self.known:
            return self.known[path]
        if self.gave_up:
            return False
        try:
            self._asking = True
            try:
                hit = os.path.lexists(path)
            finally:
                self._asking = False
        except _TooSlow:
            return False
        except (OSError, ValueError):
            hit = False
        self.known[path] = hit
        return hit

    def on_path(self, word):
        """Whether a folder on the PATH holds a file of this name."""
        return any(self(os.path.join(folder, word)) for folder in self.path_folders)


def lookup_seconds():
    """The limit the environment gives, or the default where it gives none or one that is not a
    length of time (not a number, nan, an infinity)."""
    try:
        seconds = float(os.environ["LOCAL_ALLOW_LOOKUP_SECONDS"])
    except (KeyError, ValueError):
        return LOOKUP_SECONDS
    return seconds if math.isfinite(seconds) else LOOKUP_SECONDS


def _where(word, project):
    """-> (how the word's path is written up to its first name, the folder that name is looked up
    in, its names)."""
    if word.startswith("~/"):
        lead, base, rest = "~/", home(), word[2:]
    elif word.startswith("/"):
        rest = word.lstrip("/")
        lead, base = word[: len(word) - len(rest)], os.sep
    else:
        lead, base, rest = "", project, word
    return lead, base, [n for n in rest.split("/") if n]


def _program(cmd, project, look):
    """The program a command runs, as it may be shown, or None: the first word that is not an env
    assignment, by its last name, when that is a plain name on this machine. A first word with a
    slash names a program only where that path exists, so the last part of a URL is never shown as
    one. A bare first word names one only where a folder on the PATH holds a file of that name, so a
    token run as a command is not shown, and neither is a shell builtin, an alias or a function.

    The words are read as a shell reads them, quotes honored, and no program is shown where that
    reading is not sure: a word inside a quoted value is not the program, and neither is one inside
    a substitution or an array."""
    lex = shlex.shlex(cmd, posix=True)
    lex.whitespace_split, lex.commenters, lex.whitespace = True, "", _WORD_BREAK
    as_written = _WORDS.findall(cmd)
    try:
        for k, word in enumerate(lex):
            # A word the shell reads differently from how it is written holds a quote or an escape.
            # It is not shown as the program, and neither is anything after it.
            if k >= len(as_written) or word != as_written[k]:
                return None
            m = _ASSIGNMENT.match(word)
            if m:
                # With nothing behind the =, the next word may be the value somebody meant, and
                # after a value that is not one plain word, the next word may still be inside it,
                # or be an argument of a program named inside it.
                if not m.group(1) or _NOT_ONE_WORD.search(m.group(1)):
                    return None
                continue
            base = word.rsplit("/", 1)[-1]
            if base.startswith("-") or not base.strip(".") or not plain_name(base):
                return None
            if "/" in word:
                _, folder, names = _where(word, project)
                return base if look(os.path.join(folder, *names)) else None
            return base if look.on_path(base) else None
    except ValueError:
        # A quote that never closes before the program is reached.
        return None
    return None


def bare_label(rule):
    """What names a rule when nothing of it may be shown."""
    return "Bash" if _BASH.match(rule) else "rule"


def tool_label(rule):
    """What stands for the tool of a rule: the name before its bracket when that is one of Claude
    Code's own tools, and otherwise words of this check's, so nothing typed there is shown."""
    name = rule.split("(", 1)[0]
    if name in CLAUDE_CODE_TOOLS:
        return name
    return MCP_TOOL if name.startswith("mcp__") else "rule"


def label(rule, project, look):
    """The tool and the command's program: never anything from its arguments."""
    m = _BASH.match(rule)
    if m:
        word = _program(_prefix_part(m.group(1))[0], project, look)
        return "Bash %s" % word if word else "Bash"
    return tool_label(rule)


def path_start(word, project, look):
    """Where the path this word names starts, as far as it may be shown, or None when the word is not
    shown as a path (the header says why each condition is there)."""
    if "/" not in word:
        return None
    lead, at, names = _where(word, project)
    # Written from ~ so the 64 characters reach the project's name rather than stopping in the
    # home folder's.
    under_home = home().strip("/").split("/")
    if at == os.sep and under_home != [""] and names[: len(under_home)] == under_home and len(names) > len(under_home):
        lead, at, names = "~/", home(), names[len(under_home):]
    shown, parts, real, more = lead, 0, 0, False
    for n in names:
        at = os.path.join(at, n)
        if not look(at):
            more = True
            break
        part = n if plain_name(n) else HIDDEN
        if len(shown) + len(part) + (1 if parts else 0) > PATH_SHOWN:
            more = True
            break
        shown += ("/" if parts else "") + part
        parts += 1
        real += part is n and n not in (".", "..")
    if not real:
        return None
    return shown + "/..." if more else shown


def rule_name(rule, lab, project, look):
    """The label, and where the first path among the command's words starts when there is one."""
    m = _BASH.match(rule)
    if m:
        body = _prefix_part(m.group(1))[0]
    else:
        m = _ANY_TOOL.match(rule)
        if not m:
            return lab
        body = m.group(1)
    for word in body.split():
        if "=" in word:
            continue
        start = path_start(word, project, look)
        if start:
            return "%s %s" % (lab, start)
    return lab


def one_off_reasons(rule):
    reasons = []
    m = _BASH.match(rule)
    if m:
        body, prefixed = _prefix_part(m.group(1))
        if "*" in body:
            reasons.append(WILD)
    if _TEMP.search(rule):
        reasons.append(TEMP)
    if m and WILD not in reasons:
        body, prefixed = _prefix_part(m.group(1))
        words = body.split()
        literal = False
        if prefixed:
            literal = '"' in body or "'" in body
        else:
            args = words[1:]
            first_real = next((k for k, w in enumerate(words) if "=" not in w), None)
            literal = (
                '"' in body or "'" in body or "\n" in body
                or bool(_CHAIN.search(body))
                or (first_real is not None and first_real > 0)  # an env assignment before it
                or any(("/" in a or a.startswith("~")) for a in args)
                or any(_NUMBER_ARG.match(a) for a in args)  # a process id: kill 48213
                or len(words) > 4
            )
        if literal:
            reasons.append(LITERAL)
    return reasons


def secret_flags(rules, common):
    """-> list of bools, one per rule: would the one redactor change it. Raises Unjudgeable when the
    redactor cannot run, which is never the same answer as finding nothing."""
    if not rules:
        return []
    # The redactor is handed each rule's own bytes and its answer is compared as bytes. A rule is a
    # JSON string, so a lone \ud800 escape in the file is a lone surrogate here. Encoded with replace
    # it reached the redactor as ?, came back differing from the rule, and the rule was said to hold a
    # key or token when it held neither (claude-config#1952). surrogatepass keeps it as three bytes,
    # which the redactor's sed, run under LC_ALL=C, reads and writes back as bytes like any others;
    # nothing is decoded on the way back, so no byte of its answer can be lost or invented either.
    lines = [r.replace("\r", " ").replace("\n", " ").encode("utf-8", "surrogatepass") for r in rules]
    if not os.path.isfile(common):
        raise DetectorBroken("could not check its rules for keys or tokens: %s is missing" % common)
    try:
        p = subprocess.run(
            ["bash", "-c", '. "$1" && ar_redact', "_", common],
            # Five seconds, inside the hook's own ten, so a hung redactor is reported here rather
            # than the whole hook being killed with nothing said.
            input=b"\n".join(lines) + b"\n", capture_output=True, timeout=5
        )
    except (OSError, subprocess.SubprocessError) as e:
        raise DetectorBroken("could not check its rules for keys or tokens: the redactor did not run (%s)" % e.__class__.__name__)
    out = p.stdout.split(b"\n")
    if p.returncode != 0 or len(out) < len(lines):
        raise DetectorBroken("could not check its rules for keys or tokens: the redactor (lib/review-redact.sed through ar_redact) did not run (exit %d)" % p.returncode)
    return [out[k] != lines[k] for k in range(len(lines))]


def judge(rules, common, project, to_name, look):
    """-> list of (position, rule, name, kinds) for every flagged rule, position counted from 1.
    Only the rules at the indexes in to_name are named; every other name is the bare label."""
    reasons = [one_off_reasons(rule) for rule in rules]
    labels, full = {}, {}
    with look:
        for k in sorted(to_name):
            labels[k] = label(rules[k], project, look)
            # A rule flagged only for a key shows no path, so only a one off rule is given one.
            if reasons[k]:
                full[k] = rule_name(rules[k], labels[k], project, look)
    # One run of the redactor over the rules, then the labels, then the names, so naming adds no
    # process.
    order = sorted(labels)
    with_path = sorted(full)
    changed = secret_flags(rules + [labels[k] for k in order] + [full[k] for k in with_path], common)
    secrets = changed[: len(rules)]
    label_hit = dict(zip(order, changed[len(rules):]))
    full_hit = dict(zip(with_path, changed[len(rules) + len(order):]))
    flagged = []
    for k, rule in enumerate(rules):
        kinds = []
        if secrets[k]:
            kinds.append(SECRET)
        if reasons[k]:
            kinds.append("one off: " + ", ".join(reasons[k]))
        if not kinds:
            continue
        name = bare_label(rule)
        if k in labels and not label_hit[k]:
            name = labels[k]
            if k in full and not secrets[k] and not full_hit[k]:
                name = full[k]
        flagged.append((k + 1, rule, name, kinds))
    return flagged


# ---- which session start this is -------------------------------------------------------------

LATER_STARTS = ("resume", "clear", "compact")


def _read_source():
    try:
        if sys.stdin is None or sys.stdin.isatty():
            return None
        d = json.loads(sys.stdin.buffer.read().decode("utf-8", "replace"))
    except (OSError, ValueError, AttributeError):
        return None
    source = d.get("source") if isinstance(d, dict) else None
    return source if isinstance(source, str) and source else None


class Source:
    """How Claude Code says this session start began, from the hook's input on stdin; None when
    that cannot be read. Read at the first ask and only then, so a start with nothing to offer or
    record never reads the input, and kept, since the input can be read once."""

    def __init__(self):
        self._read, self._value = False, None

    def get(self):
        if not self._read:
            self._read, self._value = True, _read_source()
        return self._value


# ---- the record of rules seen and said -------------------------------------------------------

MISSING = "there is none yet, as at the first start to flag a rule in this file"
_RECORD_LINE = re.compile(r"^(seen:|unjudgeable:)?[0-9a-f]{%d}$" % FP_LEN)


class Record:
    """What the record of one settings file holds: the fingerprints of the flagged rules already
    offered (said), of those seen at a new session and not yet offered (seen), and what was said
    about the file being unjudgeable. fault is why it could not be read, or None when it was read;
    a record with a fault reads as empty."""

    def __init__(self, fault=None):
        self.said, self.seen, self.unjudgeable, self.fault = set(), set(), set(), fault


def state_path(settings_file):
    d = os.environ.get("LOCAL_ALLOW_STATE_DIR") or os.path.join(claude_home(), "state", "local-allow-sweep")
    key = hashlib.sha256(os.path.realpath(settings_file).encode("utf-8", "surrogateescape")).hexdigest()[:16]
    return d, os.path.join(d, key)


def read_record(settings_file):
    _, p = state_path(settings_file)
    try:
        with open(p, encoding="utf-8", errors="replace") as f:
            lines = [line.strip() for line in f]
    except FileNotFoundError:
        return Record(MISSING)
    except OSError as e:
        return Record("it could not be opened: %s" % (e.strerror or e.__class__.__name__))
    rec = Record()
    for line in lines:
        if not line:
            continue
        # Read strictly: a line in any other shape means the file is not this check's record, and
        # reading the rest of it as one would call rules seen that never were.
        if not _RECORD_LINE.match(line):
            return Record("it holds a line this check did not write")
        if line.startswith("seen:"):
            rec.seen.add(line[len("seen:"):])
        elif line.startswith("unjudgeable:"):
            rec.unjudgeable.add(line)
        else:
            rec.said.add(line)
    return rec


def write_record(settings_file, said, seen, unjudgeable):
    """-> None, or why it could not be written. Written before anything is said, so a failed write is
    said rather than repeated silently. Renamed over the old record, which replaces one that could
    not be read."""
    d, p = state_path(settings_file)
    tmp = None
    try:
        os.makedirs(d, exist_ok=True)
        fd, tmp = tempfile.mkstemp(dir=d, prefix=".record.")
        with os.fdopen(fd, "w", encoding="utf-8") as f:
            f.write("".join(k + "\n" for k in sorted(said))
                    + "".join("seen:" + k + "\n" for k in sorted(seen - said))
                    + "".join(k + "\n" for k in sorted(unjudgeable)))
        os.replace(tmp, p)
        tmp = None
        return None
    except OSError as e:
        return e.strerror or e.__class__.__name__
    finally:
        if tmp:
            try:
                os.unlink(tmp)
            except OSError:
                pass


# ---- sweep ---------------------------------------------------------------------------------------

def lib_command(project, rules_arg):
    return "python3 %s remove --project %s --rules %s" % (
        shlex.quote(os.path.join(HERE, "local-allow-rules.py")), shlex.quote(project), rules_arg)


def sweep(settings_file, project, common):
    shown = settings_file
    raw = b""
    source = Source()
    look = Lookups(lookup_seconds())
    record = read_record(settings_file)
    earlier = record.said | record.seen
    try:
        raw = read_bytes(settings_file)
        _, doc, _ = parse(raw)
        rules = allow_rules(doc)
        # A name is printed only in an offer, and an offer needs a new session and a rule waiting
        # from an earlier one, so at every other start no rule is named and no path is looked up.
        # The rules an offer can hold are the ones already in the record.
        to_name = set()
        if record.seen and source.get() == "startup":
            to_name = set(k for k, rule in enumerate(rules) if fingerprint(rule) in earlier)
        flagged = judge(rules, common, project, to_name, look)
    except Unjudgeable as e:
        reason = str(e)
        if isinstance(e, DetectorBroken):
            # Our own tooling is broken: said every session until it is fixed, never recorded.
            print("Local allow rules (%s): %s %s, so they were not checked. Nothing was changed. Tell Dan." % (ISSUE, shown, reason))
            return 0
        # Keyed on the reason and the bytes, so the same broken file is said once, and an edit to it
        # (which may break it differently) is said again. Added to what was said, never replacing
        # it, so a file broken for a moment and mended does not make its flagged rules new again.
        raw_key = "unjudgeable:" + hashlib.sha256((reason + "\0").encode("utf-8", "surrogatepass") + raw).hexdigest()[:FP_LEN]
        if raw_key in record.unjudgeable:
            return 0
        failed = write_record(settings_file, record.said, record.seen, record.unjudgeable | {raw_key})
        print("Local allow rules (%s): %s %s, so its allow rules were not checked, and nothing was changed. "
              "Claude Code may be ignoring that file too. Tell Dan once, in plain words.%s"
              % (ISSUE, shown, reason,
                 " (This could not be recorded as said, %s, so it may be said again next session.)" % failed if failed else ""))
        return 0
    keys = set(fingerprint(r) for _, r, _, _ in flagged)
    if record.fault and not keys:
        return 0
    new = keys - earlier          # flagged, and in the record of no earlier start
    waiting = keys & record.seen   # seen at an earlier new session, not yet offered
    gone = earlier - keys          # recorded, and no longer a flagged rule of this file
    if not record.fault and not (new or waiting or gone):
        return 0
    # Only a new session offers, and only a new session records a rule as seen: at any later start a
    # rule not in the record was added after the session began, and a compaction that recorded it
    # would let the next new session offer a rule minutes old.
    source = source.get()
    if source in LATER_STARTS:
        return 0
    # Counted in entries of the file, as an offer counts, so a rule saved more than once is the same
    # number in every line.
    def entries(fps):
        return sum(1 for f in flagged if fingerprint(f[1]) in fps)

    if source != "startup":
        if new or waiting:
            print("Local allow rules (%s): %s holds flagged allow rules not said before (%d), but this session start "
                  "did not say how it began (the hook's input named %s, and this check knows startup, resume, clear "
                  "and compact), so a rule added after the session started could not be told from an older one and "
                  "none was offered. Nothing was changed. Tell Dan."
                  % (ISSUE, shown, entries(new | waiting), "no source" if source is None else "a source it does not know"))
        return 0
    # A rule is offered only from the start after the one that first saw it, so nothing is offered
    # while no rule is waiting, and an offer leaves out the rules first seen now. The rules said
    # become exactly those offered now, and a rule no longer in the file leaves the record, so the
    # same rule added again is new again; what was said about the file being unjudgeable is kept.
    offered = [f for f in flagged if fingerprint(f[1]) in earlier] if waiting else []
    said = (keys & earlier) if offered else (record.said & keys)
    failed = None
    if record.fault or (said, new) != (record.said, record.seen):
        failed = write_record(settings_file, said, new, record.unjudgeable)
    if record.fault:
        print("Local allow rules (%s): the record of the rules seen at an earlier session start could not be read "
              "for %s (%s), so its flagged allow rules (%d) are not offered at this start. %s Nothing was changed. "
              "Tell Dan in one line; nothing is needed from him unless this is said again."
              % (ISSUE, shown, record.fault, len(flagged),
                 "They could not be recorded as seen either (%s), so they are not offered until they can be."
                 % failed if failed else
                 "They are recorded as seen now, and a later new session offers them, including any Dan was "
                 "already offered and kept."))
        return 0
    if not offered:
        if failed and new:
            print("Local allow rules (%s): %s holds flagged allow rules first seen at this session start (%d), and that "
                  "could not be recorded (%s), so they are not offered until it can be. Nothing was changed. Tell Dan."
                  % (ISSUE, shown, entries(new), failed))
        elif failed:
            print("Local allow rules (%s): the record for %s could not be updated (%s), so it still holds rules that "
                  "are no longer in the file, and one of them saved again would not be offered. Nothing was changed. "
                  "Tell Dan." % (ISSUE, shown, failed))
        return 0

    n_secret = sum(1 for f in offered if SECRET in f[3])
    lines = [
        "Local allow rules to tidy (%s). Tell Dan once, in plain words, what is below, naming each rule as it is "
        "named below (its tool, its program and where its first path starts), then ask him with ONE "
        "AskUserQuestion picker using exactly these options. Remove nothing he does not pick; run the command "
        "for his answer and tell him what it printed. Never open the file to print or read out a rule's text." % ISSUE,
        "",
    ]
    if any(HIDDEN in f[2] for f in offered):
        lines[0] += (" In a name, %s stands for a folder whose name is not shown because it reads as an address "
                     "or a key, and ... for the rest of a path." % HIDDEN)
    if look.gave_up:
        lines[0] += (" Some names were not looked up within %g seconds, so some rules are named by their tool "
                     "alone, or without their path." % look.seconds)
    # Counted in entries of the file, as the flagged and the offered are, so the three add up when
    # one rule is saved more than once.
    newer = len(flagged) - len(offered)
    if newer:
        lines.append("%s has %d allow rules; %d are flagged, and the %d seen at an earlier session start are offered:"
                     % (shown, len(rules), len(flagged), len(offered)))
    else:
        lines.append("%s has %d allow rules; %d are flagged:" % (shown, len(rules), len(flagged)))
    for pos, rule, lab, kinds in offered:
        lines.append("  rule %d (%s): %s" % (pos, lab, "; ".join(kinds)))
    if newer:
        one = newer == 1
        lines.append("%d newer flagged rule%s first seen at this session start. %s not offered and in no option below; "
                     "a later new session offers %s."
                     % (newer," was" if one else "s were", "It is" if one else "They are", "it" if one else "them"))
    lines.append("")
    arg = lambda group: ",".join("%d:%s" % (p, fingerprint(r)) for p, r, _, _ in group)
    if len(offered) <= 3:
        lines.append("Picker, multiSelect, one option per rule plus a keep option. For the rules he picks, run one "
                     "command with all their --rules values joined by commas:")
        for pos, rule, lab, kinds in offered:
            lines.append('  "Remove rule %d (%s)" (%s): --rules %s' % (pos, lab, kinds[0], arg([(pos, rule, lab, kinds)])))
        lines.append('  "Keep them all": run nothing.')
        lines.append("  Command: %s" % lib_command(project, "<the picked values>"))
    else:
        secret_group = [f for f in offered if SECRET in f[3]]
        other_group = [f for f in offered if SECRET not in f[3]]
        lines.append("Picker, single select:")
        every = ("Remove all %d seen at an earlier start (%d newer left out)" % (len(offered), newer) if newer
                 else "Remove all %d flagged" % len(offered))
        lines.append('  "%s": %s' % (every, lib_command(project, arg(offered))))
        if secret_group and other_group:
            lines.append('  "Remove the %d holding a key or token": %s' % (len(secret_group), lib_command(project, arg(secret_group))))
            lines.append('  "Remove the %d one off ones": %s' % (len(other_group), lib_command(project, arg(other_group))))
        lines.append('  "Keep them all": run nothing.')
    lines.append("")
    lines.append("A removal first takes a backup outside ~/.claude and says where it is.")
    if n_secret:
        lines.append("A key or token has been sitting in plain text in that file; taking the rule out does not revoke it.")
    if failed:
        lines.append("(This could not be recorded as said, %s, so it may be said again next session.)" % failed)
    print("\n".join(lines))
    return 0


# ---- remove --------------------------------------------------------------------------------------

def _inside(path, folder):
    path, folder = os.path.realpath(path), os.path.realpath(folder)
    return path == folder or path.startswith(folder.rstrip(os.sep) + os.sep)


def _cut(text, spans, k):
    """The text with element k of the allow list cut out, with the comma and spacing that went with it."""
    a_start, a_end = spans["array"]
    elems = spans["elems"]
    if len(elems) == 1:
        return text[: a_start + 1] + text[a_end - 1:]
    if k < len(elems) - 1:
        return text[: elems[k][0]] + text[elems[k + 1][0]:]
    return text[: elems[k - 1][1]] + text[elems[k][1]:]


def remove(project, rules_arg):
    settings_file = os.path.join(project, ".claude", "settings.local.json")
    shown = settings_file

    def refuse(msg):
        print("Nothing was removed: %s" % msg)
        return 1

    picks = []
    for part in (rules_arg or "").split(","):
        m = re.match(r"^\s*([0-9]+):([0-9a-f]{%d})\s*$" % FP_LEN, part)
        if not m:
            return refuse("'%s' is not a rule as the sweep names them (position:fingerprint)." % part.strip())
        picks.append((int(m.group(1)), m.group(2)))

    try:
        raw = read_bytes(settings_file)
        text, doc, spans = parse(raw)
    except Unjudgeable as e:
        return refuse("%s %s, and the file was not changed." % (shown, e))
    rules = allow_rules(doc)
    for pos, fp in picks:
        if not (1 <= pos <= len(rules)) or fingerprint(rules[pos - 1]) != fp:
            return refuse("rule %d in %s is not the rule the sweep named, so the file has changed since it was "
                          "swept. Start a new session to sweep it again; the file was not changed." % (pos, shown))
    remove_idx = sorted(set(pos - 1 for pos, _ in picks))

    # The backup, outside ~/.claude and outside the project, read back before anything changes.
    bdir_root = os.environ.get("LOCAL_ALLOW_BACKUP_DIR") or os.path.join(home(), ".claude-allow-rule-backups")
    for forbidden, what in ((claude_home(), "~/.claude"), (project, "the project")):
        if _inside(bdir_root, forbidden):
            return refuse("the backup folder %s is inside %s, where a copy of this file must never go (the "
                          "sync and git keep out only the exact name), so no backup was taken and the file was "
                          "not changed." % (bdir_root, what))
    key = hashlib.sha256(os.path.realpath(settings_file).encode("utf-8", "surrogateescape")).hexdigest()[:8]
    bdir = os.path.join(bdir_root, "%s-%s" % (re.sub(r"[^A-Za-z0-9._-]", "_", os.path.basename(os.path.realpath(project))) or "project", key))
    backup = os.path.join(bdir, "settings.local.json.%s.%d" % (time.strftime("%Y%m%dT%H%M%S"), os.getpid()))
    try:
        os.makedirs(bdir_root, mode=0o700, exist_ok=True)
        os.makedirs(bdir, mode=0o700, exist_ok=True)
        fd = os.open(backup, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600)
        with os.fdopen(fd, "wb") as f:
            f.write(raw)
            f.flush()
            os.fsync(f.fileno())
        with open(backup, "rb") as f:
            if f.read() != raw:
                raise OSError(0, "the copy read back differs from the original")
    except OSError as e:
        return refuse("no backup could be written to %s (%s), so the file was not changed." % (bdir, e.strerror or e))

    # Cut the picked strings out of the raw text, last first, re-reading the spans after each cut.
    # The text was decoded strictly, so it holds no lone surrogate (an escape stays six characters of
    # text), and encoding it back strictly is the round trip this rewrite depends on (#1944).
    new = text
    for k in sorted(remove_idx, reverse=True):
        _, _, sp = parse(new.encode("utf-8", "strict"))
        new = _cut(new, sp, k)
    expect = json.loads(text)
    expect["permissions"]["allow"] = [r for k, r in enumerate(rules) if k not in set(remove_idx)]
    try:
        _, got, got_spans = parse(new.encode("utf-8", "strict"))
    except Unjudgeable as e:
        return refuse("the edited text did not parse (%s), so the file was not changed. Backup: %s" % (e, backup))
    if got != expect or new[: spans["array"][0]] != text[: spans["array"][0]] \
            or new[got_spans["array"][1]:] != text[spans["array"][1]:]:
        return refuse("the edit would have changed more than the picked rules, so the file was not changed. Backup: %s" % backup)

    # Write beside the original and rename over it, so a write that fails leaves it untouched. A
    # settings file that is a symlink is written where it points, so the link stays a link and the
    # file it shares gets the removal.
    if raw != read_bytes(settings_file):
        return refuse("%s changed while this ran, so it was not changed. Backup of what was read: %s" % (shown, backup))
    target = os.path.realpath(settings_file)
    tmp = None
    try:
        mode = os.stat(target).st_mode & 0o7777
        fd, tmp = tempfile.mkstemp(dir=os.path.dirname(target), prefix=".settings.local.json.")
        with os.fdopen(fd, "wb") as f:
            f.write(new.encode("utf-8", "strict"))
            f.flush()
            os.fsync(f.fileno())
        os.chmod(tmp, mode)
        os.replace(tmp, target)
        tmp = None
    except OSError as e:
        return refuse("%s could not be written (%s), so it was not changed. Backup: %s" % (shown, e.strerror or e, backup))
    finally:
        if tmp:
            try:
                os.unlink(tmp)
            except OSError:
                pass
    if read_bytes(settings_file) != new.encode("utf-8", "strict"):
        print("The rules were written but the file does not read back as written. Put it back with: cp %s %s"
              % (shlex.quote(backup), shlex.quote(settings_file)))
        return 1
    removed = ", ".join(str(k + 1) for k in remove_idx)
    print("Removed rules %s from %s; %d allow rules remain and every other setting is unchanged. "
          "The backup, which still holds the removed rules, is %s. To put it back: cp %s %s"
          % (removed, shown, len(rules) - len(remove_idx), backup, shlex.quote(backup), shlex.quote(settings_file)))
    return 0


def main(argv):
    import argparse
    ap = argparse.ArgumentParser(prog="local-allow-rules.py")
    sub = ap.add_subparsers(dest="cmd")
    s = sub.add_parser("sweep")
    s.add_argument("--file", required=True)
    s.add_argument("--project", required=True)
    r = sub.add_parser("remove")
    r.add_argument("--project", required=True)
    r.add_argument("--rules", required=True)
    a = ap.parse_args(argv)
    common = os.environ.get("LOCAL_ALLOW_REVIEW_COMMON") or os.path.join(HERE, "ai-review-common.sh")
    if a.cmd == "sweep":
        return sweep(a.file, a.project, common)
    if a.cmd == "remove":
        return remove(a.project, a.rules)
    ap.print_help()
    return 2


if __name__ == "__main__":
    sys.stdout.reconfigure(errors="replace")
    sys.exit(main(sys.argv[1:]))
