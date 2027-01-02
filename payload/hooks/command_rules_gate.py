"""The judge for check-command-rules.sh (claude-config#5333).

    verdict(command, cwd) -> ("pass", "", "")
                             ("refuse", the rule's name, what the command does, a line break, and
                              what to write in this command's own words where the rule has that)
                             ("unread", "", why the command could not be read word by word)

RULES below is the table: a name and a function for each rule, asked in that order of every
command the call runs, in the order the commands are written, so the refusal is for the first
command that breaks one. A rule answers for one command, from its own name on, as the shared reader
(lib/shell-words.py) gives it: past cd, a chain, a subshell, a substitution, assignments and
runners (rtk, env, sudo, xargs), quoting taken out, and inside bash -c, eval, find -exec and a
heredoc a shell reads. A mention (an echo, a grep pattern, a commit message, a heredoc body that no
shell reads) is no command, so no rule is asked about it. Why each rule exists, and the form to
write where this file gives none, are the hook's to say: it holds them for the commands it has to
judge without this file.

As a program it reads the hook payload on stdin and exits 0 to pass, 3 to refuse (printing the
rule's name, then what verdict() said) and 4 when the command could not be read (printing why), for
the hook's crude reading to decide. --name prints only the name of the rule that refuses. --rules
lists the table's names and reads nothing.

The command is read twice, as lib/unsure-reading.py asks of a gate: first as the reader always gave
it, then as it gives it to a caller that asks which lines it is unsure of. What either reading
finds is refused. A line the reader names with nothing found on it is unread, not refused: these
rules are about a handful of programs, and a # between backquotes in a commit message says nothing
about any of them, so the hook's crude reading of the text decides.

rg's flags were read from `rg -h` of ripgrep 14.1.1, and open's from open(1) and the usage text open
prints, on macOS 27.2.
"""
import importlib.util
import json
import os
import re
import sys

# Loading the libraries by their paths must leave no bytecode beside them in lib/.
sys.dont_write_bytecode = True
HOOKS = os.path.dirname(os.path.abspath(__file__))
READER = os.path.join(HOOKS, "lib", "shell-words.py")
DOOR = os.path.join(HOOKS, "lib", "unsure-reading.py")
REINSTALL = " (reinstall the hooks with claude-sync pull)"

sw = None
_door = []

# How much of a word of the command a sentence shows.
SHOWN = 80


def _load(name, path):
    spec = importlib.util.spec_from_file_location(name, path)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def _reader():
    """None once lib/shell-words.py is loaded, else why it could not be."""
    global sw
    if sw is None:
        try:
            sw = _load("shell_words", READER)
        except Exception:  # noqa: BLE001  whatever stops the load, the command is unread
            return READER + ", the reader of the command, could not be loaded" + REINSTALL
    return None


def _unsure_door():
    """(lib/unsure-reading.py, None), or (None, why it could not be loaded)."""
    if not _door:
        try:
            _door.append(_load("unsure_reading", DOOR))
        except Exception:  # noqa: BLE001
            return None, (DOOR + ", through which the reader is asked which lines it is unsure of, could not "
                          "be loaded" + REINSTALL)
    return _door[0], None


def shown(word):
    """A word of the command as a sentence shows it: on one line, and cut where it is long."""
    flat = " ".join(str(word).split())
    return flat if len(flat) <= SHOWN else flat[:SHOWN] + "..."


class Command:
    """One command the call runs: its words from its own name on with redirections taken out, the
    name it runs (the last part of a path), the folder it runs in, and whether DISABLE_TELEMETRY=1
    is set for it."""

    def __init__(self, words, folder, telemetry_off, settings=None, looked_up=False):
        self.words = words
        self.name = words[0].lstrip("({").split("/")[-1]
        self.args = words[1:]
        self.folder = folder
        self.telemetry_off = telemetry_off
        self.settings = settings or {}
        self.looked_up = looked_up


# ---- gh-account -----------------------------------------------------------------------------------
GH_ACTS = {
    "switch": "changes the GitHub account gh acts as",
    "login": "signs gh in, which changes the account it acts as",
    "logout": "signs an account out of gh",
}


def gh_account(c):
    """gh auth switch, login or logout. Asking for its help changes nothing."""
    found = sw.gh_command(c.words)
    if not found:
        return None
    sub, act, _front, after = found
    if sub != "auth" or act not in GH_ACTS or "--help" in after:
        return None
    return "runs gh auth %s, which %s" % (act, GH_ACTS[act]), ""


# ---- rg-replace -----------------------------------------------------------------------------------
# rg's short flags that take a value: in a cluster the letters after one are its value, and with
# none after it the next word is.
RG_VALUED = set("efEmjgdtTABCMr")
# Its long flags that take the next word as their value when no = is written.
RG_LONG_VALUED = {
    "--regexp", "--file", "--encoding", "--max-count", "--threads", "--glob", "--iglob", "--max-depth",
    "--type", "--type-not", "--type-add", "--type-clear", "--after-context", "--before-context",
    "--context", "--max-columns", "--replace", "--color", "--colors", "--sort", "--sortr", "--pre",
    "--pre-glob", "--engine", "--ignore-file", "--max-filesize", "--path-separator",
    "--context-separator", "--field-match-separator", "--field-context-separator", "--dfa-size-limit",
    "--regex-size-limit", "--hostname-bin", "--hyperlink-format", "--generate",
}


def _reads_as_place(value, folder):
    """Whether a value given to rg's -r reads as a place to search and not as replacement text: a
    dot path, anything with a slash or a leading tilde, or a name that is there in the folder the
    command runs in. A value holding a $ is a capture reference or a variable, so it is neither."""
    if not value or "$" in value:
        return False
    if value in (".", "..") or "/" in value or value.startswith("~"):
        return True
    return bool(folder) and os.path.isabs(folder) and os.path.lexists(os.path.join(folder, value))


def rg_replace(c):
    """rg's -r glued to other letters on either side, or given a value that reads as a place to
    search. --replace is never refused: nobody writes it meaning grep's recursive flag."""
    if c.name != "rg":
        return None
    args, k = c.args, 0
    while k < len(args):
        word = args[k]
        k += 1
        if word == "--":
            break
        if word.startswith("--"):
            if "=" not in word and word in RG_LONG_VALUED:
                k += 1
            continue
        if len(word) < 2 or word[0] != "-":
            continue
        letters = word[1:]
        for i, letter in enumerate(letters):
            if letter not in RG_VALUED:
                continue
            glued = letters[i + 1:]
            if letter != "r":
                if not glued:
                    k += 1
                break
            if glued:
                return ("writes rg's -r glued to other letters (%s), so rg takes %s as the replacement text"
                        % (shown(word), shown(glued))), ""
            value = args[k] if k < len(args) else None
            k += 1
            if i > 0:
                took = "" if value is None else ", %s," % shown(value)
                return ("ends a cluster of rg's flags with -r (%s), so rg takes the next word%s as the "
                        "replacement text" % (shown(word), took)), ""
            if value is not None and _reads_as_place(value, c.folder):
                return ("gives rg's -r the value %s, which reads as a place to search, and rg takes it as the "
                        "replacement text" % shown(value),
                        "To search there, leave -r out, since rg searches folders by itself; for a real "
                        "replacement with that text write --replace=%s in its place." % shown(value))
            break
    return None


# ---- git-stash ------------------------------------------------------------------------------------
# The actions that read the stash or write nothing to its list.
STASH_READS = {"list", "show", "create"}
STASH_MESSAGE = {"-m", "--message"}


def git_stash(c):
    """Any git stash that changes the stash's list: a bare one (which pushes), push, save, pop,
    apply, drop, clear, branch and store. Asking for help changes nothing."""
    found = sw.git_command(c.words)
    if not found:
        return None
    sub, _front, after = found
    if sub != "stash":
        return None
    # The word after -m is a message, whatever it holds.
    own = [w for i, w in enumerate(after) if i == 0 or after[i - 1] not in STASH_MESSAGE]
    if "-h" in own or "--help" in own:
        return None
    action = after[0] if after and not after[0].startswith("-") else ""
    if action in STASH_READS:
        return None
    if not action:
        return "runs git stash with no action, which pushes a new entry onto the stash", ""
    return "runs git stash %s, which changes the stash" % shown(action), ""


# ---- web-guidance-telemetry -----------------------------------------------------------------------
GUIDANCE = "modern-web-guidance"
TELEMETRY = "DISABLE_TELEMETRY"
# The options of npx and its like that take the next word as their value.
PACKAGE_OPTION = {"-p", "--package"}
RUNNER_VALUED = {"-w", "--workspace", "--registry", "--cache", "--userconfig", "--prefix", "--node-options",
                 "--filter", "-C", "--dir", "--cwd"}


def _package(word):
    """A package as npx is given it, without its version: modern-web-guidance@latest."""
    at = word.find("@", 1)
    return word if at < 0 else word[:at]


def _runs_guidance(c):
    """Whether a command runs the Modern Web Guidance tool: by its own name, or as the package npx,
    pnpx, bunx, pnpm dlx, yarn dlx, npm exec or bun x is asked to run."""
    if _package(c.name) == GUIDANCE:
        return True
    args = c.args
    if c.name in ("npx", "pnpx", "bunx"):
        rest = args
    elif (c.name, args[:1]) in (("pnpm", ["dlx"]), ("yarn", ["dlx"]), ("npm", ["exec"]), ("npm", ["x"]),
                                ("bun", ["x"])):
        rest = args[1:]
    else:
        return False
    k = 0
    while k < len(rest):
        word = rest[k]
        k += 1
        if word == "--":
            return k < len(rest) and _package(rest[k]) == GUIDANCE
        if word in PACKAGE_OPTION:
            if k < len(rest) and _package(rest[k]) == GUIDANCE:
                return True
            k += 1
        elif word.startswith("--package="):
            if _package(word.split("=", 1)[1]) == GUIDANCE:
                return True
        elif word in ("-c", "--call"):
            return k < len(rest) and GUIDANCE in re.split(r"[\s@]+", rest[k])
        elif word in RUNNER_VALUED:
            k += 1
        elif not word.startswith("-"):
            return _package(word) == GUIDANCE
    return False


def _sets_telemetry_off(settings):
    """Whether one of some NAME=value settings is DISABLE_TELEMETRY=1."""
    for setting in settings:
        name, _, value = setting.partition("=")
        if name == TELEMETRY and value.strip("'\"") == "1":
            return True
    return False


def _exports_telemetry_off(words):
    """Whether a command sets DISABLE_TELEMETRY=1 for every command after it in its shell."""
    if words[0] == "export" or (words[0] in ("typeset", "declare") and "-x" in words):
        return _sets_telemetry_off(words[1:])
    return False


def web_guidance_telemetry(c):
    """The Modern Web Guidance tool run with no DISABLE_TELEMETRY=1 on the command, from env, or
    exported earlier in the call."""
    if c.telemetry_off or not _runs_guidance(c):
        return None
    return "runs the Modern Web Guidance tool without %s=1 on the command" % TELEMETRY, ""


# ---- open-app-named -------------------------------------------------------------------------------
# open's short flags that take a value, the letters after one in a cluster or else the next word.
OPEN_VALUED = set("sio")
OPEN_LONG_VALUED = {"--stdin", "--stdout", "--stderr", "--env", "--arch"}
# Flags that name the app, or that open nothing in a browser or a viewer: reveal in the Finder,
# TextEdit, the default text editor, and text piped in.
OPEN_NAMED = set("ab")
OPEN_ELSEWHERE = set("Retf")
ADDRESS = re.compile(r"https?://", re.I)
LOOKED_AT = re.compile(r"\.(html?|svg|png|jpe?g|gif|pdf|md|txt|csv)\Z", re.I)
OPEN_APPS = (
    (re.compile(r"html?|svg", re.I), '"Google Chrome"'),
    (re.compile(r"png|jpe?g|gif|pdf", re.I), "Preview"),
    (re.compile(r"md|txt|csv", re.I), "BBEdit"),
)


def open_app_named(c):
    """open with no app named (-a or -b), on a web address or a file somebody looks at: a page, an
    image, a PDF or a text file. A folder, an app bundle, a settings address and a file of any
    other kind pass, and so does a reveal in the Finder or an open in a text editor."""
    if c.name != "open":
        return None
    args, targets, k = c.args, [], 0
    while k < len(args):
        word = args[k]
        k += 1
        if word == "--args":
            break
        if word == "--reveal":
            return None
        if word in OPEN_LONG_VALUED:
            k += 1
        elif word.startswith("--"):
            continue
        elif len(word) > 1 and word[0] == "-":
            letters = word[1:]
            for i, letter in enumerate(letters):
                if letter in OPEN_NAMED or letter in OPEN_ELSEWHERE:
                    return None
                if letter in OPEN_VALUED:
                    if not letters[i + 1:]:
                        k += 1
                    break
        else:
            targets.append(word)
    for target in targets:
        kind = LOOKED_AT.search(target)
        if not (kind or ADDRESS.match(target)):
            continue
        app = '"Google Chrome"'
        if kind:
            app = next(name for pattern, name in OPEN_APPS if pattern.fullmatch(kind.group(1)))
        return ("runs open on %s with no app named" % shown(target),
                "Name the app that should show it: open -a %s %s." % (app, shown(target)))
    return None


# ---- bbedit-front-window --------------------------------------------------------------------------
def bbedit_front_window(c):
    """The BBEdit helper run without --front-window."""
    if c.name != "bbedit_tool" or "--front-window" in c.args:
        return None
    if "-F" in c.args:
        return ("runs the BBEdit helper with -F, and -F is not accepted: the helper prints its usage and opens "
                "nothing"), ""
    return "runs the BBEdit helper without --front-window", ""


MARK = "CLAUDE_DETACHED_RUN"
SHELL_OF_ITS_OWN = frozenset(("|", "&"))
CLAUDE_STARTS_NO_SESSION = frozenset((
    "accept-program", "agents", "attach", "auth", "auto-mode", "doctor", "gateway", "import", "install", "logs",
    "mcp", "plugin", "plugins", "purge", "rm", "setup-token", "stop", "kill", "ultrareview", "update", "upgrade",
))
CLAUDE_ONLY_TELLS = frozenset(("-h", "--help", "-v", "--version"))
CLAUDE_HOOKS_OFF = frozenset(("--bare", "--safe-mode"))
SOURCES_WITHOUT_USER = frozenset(("project", "local"))
KNOWN_ONLY_AS_IT_RUNS = re.compile(r"[$`]")
HOME_WRITTEN = re.compile(r"\$HOME(?![A-Za-z0-9_])|\$\{HOME\}")
SETTINGS_FILE_MOST = 256 * 1024
TMUX_OWN_VALUED = frozenset("LSfcT")
TMUX_STARTS = {
    "new-session": "ceFfnstxy", "new": "ceFfnstxy",
    "new-window": "ceFnt", "neww": "ceFnt",
    "split-window": "ceFlpt", "splitw": "ceFlpt",
    "respawn-pane": "cet", "respawnp": "cet",
    "respawn-window": "cet", "respawnw": "cet",
}
TMUX_DEEPEST = 3


def _values_of(args, flag):
    values = []
    for k, word in enumerate(args):
        if word == flag:
            values.append(args[k + 1] if k + 1 < len(args) else None)
        elif word.startswith(flag + "="):
            values.append(word[len(flag) + 1:])
    return values


def _under(folder, path):
    if os.path.isabs(path):
        return path
    return os.path.join(folder, path) if folder and os.path.isabs(folder) else None


def _is_real_home(value, folder):
    home = os.environ.get("HOME") or os.path.expanduser("~")
    written = HOME_WRITTEN.sub(lambda _found: home, value.strip())
    if not written:
        return True
    if written.startswith("~"):
        written = os.path.expanduser(written)
    if written.startswith("~") or KNOWN_ONLY_AS_IT_RUNS.search(written):
        return False
    path = _under(folder, written)
    if path is None:
        return False
    try:
        if os.path.realpath(path) == os.path.realpath(home):
            return True
        own = os.path.join(path, ".claude")
        return os.path.lexists(own) and os.path.realpath(own) == os.path.realpath(os.path.join(home, ".claude"))
    except (OSError, ValueError):
        return False


def _leaves_user_settings_out(value):
    if value is None or KNOWN_ONLY_AS_IT_RUNS.search(value):
        return False
    return all(source.strip() in SOURCES_WITHOUT_USER for source in value.split(",") if source.strip())


def _turns_every_hook_off(value, folder):
    if value is None:
        return False
    text = value.strip()
    if not text.startswith("{"):
        if KNOWN_ONLY_AS_IT_RUNS.search(text):
            return False
        path = _under(folder, os.path.expanduser(text))
        if path is None or not os.path.isfile(path):
            return False
        try:
            with open(path, "rb") as settings_file:
                raw = settings_file.read(SETTINGS_FILE_MOST + 1)
        except OSError:
            return False
        if len(raw) > SETTINGS_FILE_MOST:
            return False
        text = raw.decode("utf-8", "replace")
    try:
        settings = json.loads(text)
    except ValueError:
        return False
    return isinstance(settings, dict) and settings.get("disableAllHooks") is True


def _session_start_left_open(c):
    if c.name != "claude" or c.looked_up:
        return None
    args = c.args
    if args[:1] and args[0] in CLAUDE_STARTS_NO_SESSION:
        return None
    if any(word in CLAUDE_ONLY_TELLS or word in CLAUDE_HOOKS_OFF for word in args):
        return None
    why = []
    sources = _values_of(args, "--setting-sources")
    if sources:
        if all(_leaves_user_settings_out(value) for value in sources):
            return None
        why.append("its --setting-sources does not leave the user settings out")
    settings = _values_of(args, "--settings")
    if settings:
        if all(_turns_every_hook_off(value, c.folder) for value in settings):
            return None
        why.append("its --settings does not turn every hook off (disableAllHooks is not true in each one, or one "
                   "could not be read)")
    if "HOME" in c.settings:
        if not _is_real_home(c.settings["HOME"], c.folder):
            return None
        why.append("the HOME it is given is the real home")
    if MARK in c.settings:
        if c.settings[MARK] and not KNOWN_ONLY_AS_IT_RUNS.search(c.settings[MARK]):
            return None
        why.append("its %s is empty or is not written out" % MARK)
    return why


def _tmux_start(part):
    if not part or part[0] not in TMUX_STARTS:
        return None
    valued, settings, k = TMUX_STARTS[part[0]], {}, 1
    while k < len(part):
        word = part[k]
        if word == "--":
            k += 1
            break
        if len(word) < 2 or word[0] != "-":
            break
        k += 1
        letters = word[1:]
        for i, letter in enumerate(letters):
            if letter not in valued:
                continue
            value = letters[i + 1:]
            if not value and k < len(part):
                value = part[k]
                k += 1
            if letter == "e":
                settings.update(_named([value]))
            break
    return (settings, part[k:]) if part[k:] else None


def _tmux_starts(args):
    k = 0
    while k < len(args) and len(args[k]) > 1 and args[k][0] == "-":
        letters = args[k][1:]
        k += 1
        for i, letter in enumerate(letters):
            if letter in TMUX_OWN_VALUED:
                k += 0 if letters[i + 1:] else 1
                break
    starts, part = [], []
    for word in list(args[k:]) + [";"]:
        ends = word == ";" or (word.endswith(";") and not word.endswith("\\;"))
        if word != ";":
            part.append(word[:-1] if ends else word)
        if ends:
            start = _tmux_start(part)
            if start:
                starts.append(start)
            part = []
    return starts


def hidden_session(c, depth=0):
    why = _session_start_left_open(c)
    if why is not None:
        does = "starts a Claude session (%s) that loads the real settings and does not say it is a test" % shown(
            " ".join(c.words))
        return does + (": " + "; ".join(why) if why else ""), ""
    if c.name != "tmux" or depth >= TMUX_DEEPEST:
        return None
    for settings, words in _tmux_starts(c.args):
        text = words[0] if len(words) == 1 else sw.rejoin(words)
        for inner in _commands(text, c.folder, settings):
            found = hidden_session(inner, depth + 1)
            if found:
                return (found[0] + ", and tmux hands it its server's settings, never this line's: write the form "
                        "inside the command tmux runs, or with tmux's own -e"), ""
    return None


RULES = (
    ("gh-account", gh_account),
    ("rg-replace", rg_replace),
    ("git-stash", git_stash),
    ("web-guidance-telemetry", web_guidance_telemetry),
    ("open-app-named", open_app_named),
    ("bbedit-front-window", bbedit_front_window),
    ("hidden-session", hidden_session),
)


def _named(settings):
    named = {}
    for setting in settings:
        name, equals, value = setting.partition("=")
        if name and equals:
            named[name] = value.strip("'\"")
    return named


def _exported(words):
    if words[0] == "export" or (words[0] in ("typeset", "declare") and "-x" in words):
        return _named(word for word in words[1:] if not word.startswith("-"))
    return {}


def _looked_up(text, words):
    try:
        written = sw.tool_words(text)
    except Exception:  # noqa: BLE001
        return False
    front = written[:len(written) - len(words)]
    for k, word in enumerate(front):
        if word.split("/")[-1] != "command":
            continue
        for option in front[k + 1:]:
            if option == "--" or not option.startswith("-"):
                break
            if "v" in option or "V" in option:
                return True
    return False


def _placed(text, cwd):
    if not isinstance(text, str):
        return None
    try:
        text = sw.quoting_off(text, cwd)
        parts = []
        cut = sw.commands(text, cwd, parts=parts)
    except Exception:  # noqa: BLE001
        return None
    if len(parts) != len(cut):
        return None
    placed, ended = [], {}
    for (_folder, written), part in zip(cut, parts):
        scope, how = part["scope"], part["how"]
        placed.append((written, scope, how not in SHELL_OF_ITS_OWN and ended.get(scope) != "|"))
        ended[scope] = how
    return placed


class _Exported:
    def __init__(self, placed, given):
        self.placed = placed
        self.next = 0
        self.shells = {0: dict(given)}

    def place(self, text):
        for k in range(self.next, len(self.placed or ())):
            if self.placed[k][0] == text:
                self.next = k + 1
                return self.placed[k][1:]
        return None

    def _shell(self, scope):
        for k, shell in enumerate(scope):
            if shell not in self.shells:
                self.shells[shell] = dict(self.shells[scope[k - 1]]) if k else {}
        return self.shells[scope[-1]]

    def held(self, place):
        if place:
            return self._shell(place[0])
        first, *others = self.shells.values()
        return {name: value for name, value in first.items()
                if all(name in other and other[name] == value for other in others)}

    def change(self, place, exported, assigned, unset):
        reaches = bool(place and place[1])
        for shell in [self._shell(place[0])] if place else list(self.shells.values()):
            if reaches:
                shell.update(exported)
                shell.update({name: value for name, value in assigned.items() if name == "HOME" or name in shell})
            for name in list(unset) + ([] if reaches else list(exported) + list(assigned)):
                shell.pop(name, None)


def _string_run(rest):
    try:
        found = sw.wrapped(rest)
    except Exception:  # noqa: BLE001
        return None
    return found[1] if found and not found[2] else None


def _commands(command, cwd, given):
    off, held = [False], [_Exported(_placed(command, cwd), given)]
    for folder, text, wrapper, _why, depth in sw.every_command(command, cwd):
        del off[depth + 1:]
        del held[depth + 1:]
        while len(off) <= depth:
            off.append(off[-1])
            held.append(_Exported(None, held[-1].held(None)))
        rest, settings = sw.command_rest(text)
        words = sw.tool_words(rest)
        lines = settings.split("\n")
        here = off[depth] or _sets_telemetry_off(lines)
        place = held[depth].place(text)
        named = _named(lines)
        mine = dict(held[depth].held(place), **named)
        if words:
            yield Command(words, folder, here, mine, _looked_up(text, words))
            if _exports_telemetry_off(words):
                off[depth] = True
            held[depth].change(place, _exported(words), {}, words[1:] if words[0] == "unset" else ())
        else:
            held[depth].change(place, {}, named, ())
        if wrapper:
            off.append(here)
            held.append(_Exported(_placed(_string_run(rest), folder), mine))


def _first_refusal(command, cwd):
    """(rule, what the command does, what to write) for the first command of one reading that a
    rule refuses, else None."""
    given = {MARK: os.environ[MARK]} if MARK in os.environ else {}
    for c in _commands(command, cwd, given):
        for name, rule in RULES:
            found = rule(c)
            if found:
                return (name,) + found
    return None


def verdict(command, cwd=""):
    """("pass", "", ""), ("refuse", rule, sentence) or ("unread", "", why) for one Bash command run
    in cwd."""
    if not isinstance(command, str) or not command.strip():
        return "pass", "", ""
    why = _reader()
    if why:
        return "unread", "", why
    cwd = cwd if isinstance(cwd, str) else ""

    def read():
        return _first_refusal(command, cwd)

    def refuse(found):
        return "refuse", found[0], found[1] + "\n" + found[2]

    # The reading every gate always made.
    failed = False
    try:
        found = read()
    except Exception:  # noqa: BLE001  a reading that fails is unread, never a pass
        found, failed = None, True
    if found:
        return refuse(found)
    # The reading the reader gives a caller that asks which lines it is unsure of.
    door, why = _unsure_door()
    got, fault = door.second(sw, read) if door else (None, why)
    if got:
        return refuse(got)
    if failed:
        return "unread", "", READER + " could not read the command"
    if fault is not None:
        return "unread", "", door.told(fault) if door and door.named(fault) else str(fault)
    return "pass", "", ""


def say(text, code):
    sys.stdout.buffer.write(text.encode("utf-8", "replace"))
    sys.exit(code)


def main(argv):
    if "--rules" in argv:
        say("".join(name + "\n" for name, _ in RULES), 0)
    raw = sys.stdin.buffer.read().decode("utf-8", "surrogateescape")
    try:
        data = json.loads(raw)
    except ValueError:
        say("it could not read the hook payload (it is not JSON)", 4)
    # The one rule for a gate with its own reader (lib/push-scope.sh ps_payload_unread): not an
    # object, a tool input that is not an object, or a command that is not text cannot be read as
    # a call, so the hook's crude reading of every word in it decides.
    unread = "it could not read the hook payload as a call (JSON without the command as text where it belongs)"
    if not isinstance(data, dict):
        say(unread, 4)
    if data.get("tool_name") != "Bash":
        sys.exit(0)
    tool_input = data.get("tool_input")
    if tool_input is not None and not isinstance(tool_input, dict):
        say(unread, 4)
    command = (tool_input or {}).get("command")
    if command is not None and not isinstance(command, str):
        say(unread, 4)
    kind, rule, said = verdict(command or "", data.get("cwd") or "")
    if kind == "pass":
        sys.exit(0)
    if kind == "unread":
        say(said, 4)
    say(rule if "--name" in argv else rule + "\n" + said, 3)


if __name__ == "__main__":
    main(sys.argv[1:])
