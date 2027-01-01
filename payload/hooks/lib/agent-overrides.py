#!/usr/bin/env python3
"""agent-overrides.py: what a command does to get past the checks, and what a report says it did
(claude-config#1587). The one reading behind no-verify-gate.sh, monitor-action-gate.sh and
handback-claims-gate.sh, so the gate that refuses a skip and the check that compares a report with
the commands cannot come to disagree about what a skip is (L263, L370).

    agent-overrides.py skips                 stdin: one command line
        one line per git hook skip it runs, exit 0 when there is one, 10 when there is none, and 3
        saying why on standard error when it found none in a command only the crude cut can read,
        which may leave one out (claude-config#4507). rewrite-refusal answers the same way.

    agent-overrides.py hooks-location-advice    stdin: one command line
        exit 0 printing the advice for a persistent change of where git reads the hooks from (a git
        config of the hooks location or of an include), 10 printing nothing when there is none. Read
        from the reasons skips gives, never from the command's text (claude-config#2140).
    agent-overrides.py config-edit           stdin: one hook payload (JSON)
        exit 0 printing the refusal when an Edit, Write or MultiEdit changes where git reads the
        hooks from in a git config file, 10 when it does not, 2 when the payload cannot be read
        (claude-config#2140), and 20 printing the out of time refusal when the time its hook may
        take ran out before git had answered, or before git could be asked (claude-config#5138).
    agent-overrides.py config-commands       stdin: one hook payload (JSON)
        exit 0 printing the refusal when a Bash call has a command that is not git and names a git
        config file (a read included, since what a shell command does to a file it names cannot be
        read before it runs), or a git command whose output a redirect or --output sends into one,
        or when git cannot list a folder's config; 10 when none does, 2 when
        the payload cannot be read (claude-config#2160), and 20 printing the out of time refusal
        when the time its hook may take ran out before git had answered, or before git could be
        asked (claude-config#5138).

    EXIT CODES. No mode answers "nothing found" with 1, which is what Python exits on an uncaught
    exception: a crash must never read as clean (claude-config#1856, #1869, L1033). Each answers it
    with 10, and every caller reads any code it does not expect as could not read. skips,
    rewrite-refusal and environment-refusal answer 3 in place of 10 where the reading may have
    left a command out.
    agent-overrides.py stdin-device          stdin: one command line
        one line per git command reading a file from standard input's device path (/dev/stdin,
        /dev/fd/0), exit 0 when there is one, 10 when there is none, never 1, which is what Python
        exits on a crash (claude-config#1765, #1869).
    agent-overrides.py stdin-device-refusal <agent>    stdin: one command line
        exit 0 printing what agent <agent> is told for such a command, 10 printing nothing when there
        is none, never 1, which is what Python exits on a crash (#1869). The one wording, said by
        no-verify-gate.sh before the call and by the job watcher mod at Claude Code's permission
        prompt, which comes first (claude-config#1765).
    agent-overrides.py rewrite-refusal <agent>    stdin: one command line
        exit 0 printing what agent <agent> is told for a git command that rewrites a commit already
        made (commit --amend, push --force, -f, --force-with-lease, a +refspec), 10 printing nothing
        when there is none, never 1, which is what Python exits on a crash. Said by
        amend-force-push-gate.sh (claude-config#1856).
    agent-overrides.py environment-refusal <agent>    stdin: one command line
        exit 0 printing what agent <agent> is told for a command that prints the whole environment,
        values included, where the transcript shows it (a `declare -p`, `env`, `printenv` or `set`
        naming no variable and running no command; see environment_prints), 10 printing nothing
        when there is none, 3 as rewrite-refusal answers it and also where a wrapper is deeper
        than the reading follows, never 1. Said by env-print-gate.sh (claude-config#4762).
    agent-overrides.py runs-script <name>    stdin: one command line
        exit 0 when a command in it runs the script <name> (by name or path, directly or through a
        shell), 10 when none does.
    agent-overrides.py check-report <transcript>    stdin: the report
        exit 0 printing what contradicts what when the report says no hook was skipped or no override
        was used and the agent's own commands in <transcript> did; 10 when nothing contradicts; 2
        when the transcript cannot be read.

WHY. On 2026-10-23 a Bidspoke builder agent committed twice with `git commit --no-verify` because the
repository's pre-commit typecheck and lint were slow under load, and handed back "no `--no-verify`, no
overrides". CI ran every check and they passed, so nothing broken shipped, but nothing refused the
skip and the report the main session acted on was untrue.

A SKIP is anything that stops the repository's OWN git hooks running for a git command: --no-verify
on any git subcommand, commit's -n (only commit's: push -n and merge -n mean other things), a
core.hooksPath set on the command with -c, and the hook managers' own switches (HUSKY=0,
HUSKY_SKIP_HOOKS=1, LEFTHOOK=0, SKIP_SIMPLE_GIT_HOOKS=1) set in front of git or exported. A rebase's
--exec command is read as a command of its own, since `git rebase --exec "git commit --amend
--no-verify"` is a skip on every commit it rewrites (seen on this Mac, claude-config 2026-10).
A git config that CHANGES core.hooksPath in any scope (set, --add, --replace-all, --unset, a removal
or rename of the core section, or --edit, which no gate can read) is one too, since it moves where
git reads the hooks from for every later command (claude-config#2135). Reading it is not.
Since claude-config#2140 the same goes for every other route to that setting: config handed to git
through the environment (GIT_CONFIG_COUNT with a key that moves the hooks, GIT_CONFIG_PARAMETERS, and
GIT_CONFIG_GLOBAL, GIT_CONFIG_SYSTEM or GIT_CONFIG naming a whole file), git's --config-env, a config
include (include.path, includeIf.*.path) set with -c or with git config, a key the shell spells so the
gate cannot read it, and an Edit, Write or MultiEdit of a git config file (config-edit, below).
Since claude-config#2160 also git pointed at another git directory (--git-dir, GIT_DIR, GIT_COMMON_DIR),
whose hooks and config it then reads, and the hook managers' switches or git's environment settings
in front of a command that is not git: a script's own git commands inherit them and cannot be read
before it runs, so such a command is refused outright. A shell command naming a git config file is
config-commands, below.

AN OVERRIDE is a gate's documented escape, a SKIP_<NAME> or ALLOW_<NAME> setting given a value other
than empty or 0, in front of a command, through env, or exported. Only settings the shell would
apply count: the words of an echo, a grep pattern or a commit message are not one.

Commands are read by lib/shell-words.py, the one reading every gate uses, so a skip behind rtk, env,
sudo, an if or a `bash -c` string is seen exactly where a push or a merge is (claude-config#1188,
#1478).
"""
import importlib.util
import json
import os
import re
import io
import shlex
import sys

# Loading shell-words.py would otherwise leave a __pycache__ in lib/, which is the synced payload
# (test-push-scope.sh holds lib/ to none, #1017).
sys.dont_write_bytecode = True
_here = os.path.dirname(os.path.abspath(__file__))
_spec = importlib.util.spec_from_file_location("shell_words", os.path.join(_here, "shell-words.py"))
sw = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(sw)

# The hook managers' own switches, by the value that switches hooks off.
HOOK_SWITCHES = {"HUSKY": "0", "HUSKY_SKIP_HOOKS": "1", "LEFTHOOK": "0", "SKIP_SIMPLE_GIT_HOOKS": "1"}
OVERRIDE_NAME = re.compile(r"^(SKIP|ALLOW)_[A-Z0-9_]+$")
DECLARERS = {"export", "declare", "typeset", "local", "readonly"}
# git commit's options that take a value, short (the rest of the word, or the next word) and long (the
# next word unless written with =). Their values are not options, so a message reading "-n" is not -n.
COMMIT_SHORT_VALUED = set("mFCct")
COMMIT_LONG_VALUED = {"--message", "--file", "--reuse-message", "--reedit-message", "--template", "--author",
                      "--date", "--cleanup", "--trailer", "--fixup", "--squash", "--pathspec-from-file"}
# Every other git subcommand: a word that is a value of one of these is not --no-verify.
VALUED_ELSEWHERE = {"-m", "--message", "-F", "--file", "-o", "--push-option", "-X", "--strategy-option",
                    "-s", "--strategy", "--onto"}


def _assignment(word):
    """(name, value) of a word that sets a name, or None. One written NAME+=value is given as
    NAME=value, which is what it leaves where the session holds nothing for the name."""
    m = sw.ASSIGNMENT.match(word)
    if not m:
        return None
    return word[:m.end() - 1].rstrip("+"), word[m.end():]


UNTOLD = ("only a crude cut can read the command, which may leave out a command it hands a shell: one "
          "made as the line runs, one deeper than the reader follows, or one behind a quote that never "
          "closes")
# What a reading that found nothing exits with when it is one of those, so neither 0 nor 10: both
# callers judge any other code by the words the command holds.
UNTOLD_EXIT = 3


def untold(s):
    """Whether the reading of s may leave out a command s runs, because only the crude cut could
    read it (claude-config#4507). A reading that fails is not one that read every command (L11)."""
    try:
        return bool(sw.read_crudely(s))
    except Exception:
        return True


def _commands(s):
    return [(text, pairs, words) for text, pairs, words, _rest in _commands_as_written(s)]


def _commands_as_written(s):
    try:
        records = sw._records(s, "", 0)[0]
    except Exception:
        records = [("", t, "", t, "", "", 0) for t in re.split(r"[;&|\n]+", s)]
    out = []
    for _d, text, _wrap, rest, assigns, _field, _depth in records:
        pairs = []
        for a in (assigns or "").split("\n"):
            p = _assignment(a.strip())
            if p:
                pairs.append(p)
        words = sw.command_words(rest)
        if words and words[0] in DECLARERS:
            for w in words[1:]:
                p = _assignment(w)
                if p:
                    pairs.append(p)
        out.append((text, pairs, words, rest))
    return out


TEST_NAMES = ("[", "[[")
MADE_IN_QUOTES = re.compile(r"[$`]")
READ_AS_GIT = ("%s, reading %s as git, since nobody can read what that word holds before the line runs "
               "(claude-config#5269; write git out if that is the program, or the other program's name if it "
               "is not)")
RUN_BEHIND = ("%s, behind %s, which may be a program that runs the words after it, since nobody can read "
              "what that word holds before the line runs (claude-config#5269; write its name out)")
BRACES_UNTOLD = "git %s with a word in braces that cannot be worked out and may make one of its flags"
NAME_UNJUDGED = ("a command whose program's name may be made as the line runs, and the reading that judges such "
                 "a command by its other words failed (%s), so it is refused unjudged (claude-config#5269; write "
                 "the program's name out)")
NAMES_READ_DEEP = 3
READS_BEHIND = 3
MAY_BE_MADE = re.compile(r"[$`*?\[]")
SHELL_STRING_FLAG = re.compile(r"-[A-Za-z]*c\Z")
BRACES_MAKE_NO_FLAG = re.compile(r"[A-Za-z0-9_./~:@%=,$]")
VARIABLE_BY_NAME = re.compile(r"\$(?:\{[^{}]*\}|[A-Za-z_][A-Za-z0-9_]*|[0-9@*#?!$-])")
NO_SUBCOMMAND_HOLDS = re.compile(r"[^a-z0-9-]")


def _made_name_and_tail(rest):
    s = rest.lstrip()
    end = sw._word_end(s, 0, s + "\n")
    if not end or s[:end] in TEST_NAMES:
        return None
    word = s[:end]
    probe = word + "\n"
    i, n, quoted, made = 0, len(word), False, False
    while i < n:
        c, nx = word[i], word[i + 1:i + 2]
        if c == "\\":
            i += 2
        elif c == '"':
            quoted = not quoted
            i += 1
        elif c == "'" and not quoted:
            j = sw._past(probe, i)
            piece = word[i:j]
            made = bool(MADE_IN_QUOTES.search(piece.rsplit("/", 1)[-1])) or (made and "/" not in piece)
            i = j
        elif c == "`" or (c == "$" and nx == "{"):
            made = True
            i = sw._past(probe, i)
        elif c == "$" and nx == "(":
            made = True
            i = sw._past(probe, i + 1)
        elif c == "$" and nx.strip() and nx not in "\"'":
            made = True
            i += 2
        elif c == "/":
            made = False
            i += 1
        else:
            made = made or (not quoted and c in "*?[")
            i += 1
    return (word, s[end:]) if made else None


def _braces_untold(text):
    try:
        records = sw._records(text, "", 0)[0]
    except Exception:
        return True
    return any(wrap.split("\x1d")[0] == sw.BRACE for _d, _text, wrap, _rest, _assigns, _field, _depth in records)


def _words_behind(tail):
    s = sw.join_continuations(sw.unredirected(tail)[0])
    probe, n, i, words = s + "\n", len(s), 0, []
    while True:
        while i < n and s[i] in " \t":
            i += 1
        if i >= n or s[i] == "\n":
            return s, words, True
        end = sw._word_end(s, i, probe)
        if not end or end <= i:
            return s, words, False
        words.append((i, end))
        i = end


def _argument_names_git(word):
    plain = sw._plain_word(word) or ""
    only_behind_an_opener = plain[:1] in ("(", "{") and "/" not in plain
    return not only_behind_an_opener and sw.git_read([plain]) is not None


def _commands_behind(tail):
    s, words, _whole = _words_behind(tail)
    texts, gits, strings = [], 0, 0
    for at, (i, end) in enumerate(words):
        if gits >= READS_BEHIND and strings >= READS_BEHIND:
            break
        word = s[i:end]
        if "git" in word:
            if at and gits < READS_BEHIND and _argument_names_git(word):
                gits += 1
                texts.append(s[i:])
        elif ("c" in word and word[0] in "-'\"" and strings < READS_BEHIND and s[end:].strip()
              and SHELL_STRING_FLAG.match(sw._plain_word(word) or "")):
            strings += 1
            texts.append("bash -c" + s[end:])
    return texts


def _braces_may_make_a_flag(tail, sub):
    s, words, whole = _words_behind(tail)
    if not whole:
        return True
    for i, end in words:
        word = s[i:end]
        if "{" not in word:
            continue
        front = re.sub(r"[\"'\\]", "", word[:word.index("{")])
        if not BRACES_MAKE_NO_FLAG.match(front) or (sub == "push" and "+" in word):
            return True
    return False


def _placed_as_gits(as_git, sub):
    why = sw.git_unplaced(as_git)
    return why == "" or (why == "front" and sub in sw.GIT_OWN_COMMANDS)


def _subcommands_braces_may_make(word):
    bare = VARIABLE_BY_NAME.sub("", word)
    if "{" not in bare:
        return ()
    if "$" in bare or "`" in bare:
        return sw.GIT_OWN_COMMANDS
    front, back = bare[:bare.index("{")], bare.rpartition("}")[2] if "}" in bare else ""
    if NO_SUBCOMMAND_HOLDS.search(front + back):
        return ()
    if bare != word:
        return sw.GIT_OWN_COMMANDS
    return [own for own in sw.GIT_OWN_COMMANDS
            if own.startswith(front) and own.endswith(back) and len(own) >= len(front) + len(back)]


def _read_by_other_words(rest, depth, names, read, braces_count):
    cut = _made_name_and_tail(rest) if names < NAMES_READ_DEEP else None
    if cut is None:
        return []
    name, tail = cut
    as_git = "git" + tail
    sub = sw.git_path(list(sw.command_words(tail)))[0]
    may_make = _subcommands_braces_may_make(sub) if sub else ()
    parts = []
    if sub and (may_make or _placed_as_gits(as_git, sub)):
        parts = [(READ_AS_GIT, part) for part in read(as_git, depth, names + 1)]
        if ("{" in tail and (any(braces_count(own) for own in may_make)
                             or (not may_make and braces_count(sub) and _braces_may_make_a_flag(tail, sub)))
                and _braces_untold(as_git)):
            parts.append((READ_AS_GIT, (BRACES_UNTOLD % sub, as_git, False)))
    for text in [tail] + _commands_behind(tail):
        parts.extend((RUN_BEHIND, part) for part in read(text, depth, names + 1) if (RUN_BEHIND, part) not in parts)
    return [(how % (part[0], name), part) for how, part in parts]


def _by_other_words(rest, depth, names, read, braces_count, found):
    try:
        parts = _read_by_other_words(rest, depth, names, read, braces_count)
    except Exception as failure:
        first = (rest.split(None, 1) or [""])[0]
        if first in TEST_NAMES or not MAY_BE_MADE.search(first):
            return []
        return [(NAME_UNJUDGED % type(failure).__name__, rest.strip(), False)]
    return [(said, part[1], part[2]) for said, part in parts if part not in found]


def _commit_skips(after):
    on = False
    i = 0
    while i < len(after):
        w = after[i]
        if w == "--":
            break
        if w == "--no-verify":
            on = True
        elif w == "--verify":
            on = False
        elif w.startswith("--"):
            if "=" not in w and w in COMMIT_LONG_VALUED:
                i += 1
        elif w.startswith("-") and len(w) > 1:
            letters = w[1:]
            for k, ch in enumerate(letters):
                if ch == "n":
                    on = True
                if ch in COMMIT_SHORT_VALUED:
                    if k == len(letters) - 1:
                        i += 1
                    break
        i += 1
    return on


def _other_skips(after):
    i = 0
    while i < len(after):
        w = after[i]
        if w == "--":
            return False
        if w == "--no-verify":
            return True
        if w in VALUED_ELSEWHERE:
            i += 1
        i += 1
    return False


def _exec_values(sub, after):
    """The command strings a rebase runs for each commit (-x, --exec)."""
    if sub != "rebase":
        return []
    vals, i = [], 0
    while i < len(after):
        w = after[i]
        if w in ("-x", "--exec") and i + 1 < len(after):
            vals.append(after[i + 1])
            i += 2
            continue
        if w.startswith("--exec="):
            vals.append(w[len("--exec="):])
        elif w.startswith("-x") and len(w) > 2:
            vals.append(w[2:])
        i += 1
    return vals


# git config, read for a persistent change of where git reads the hooks from (claude-config#2135).
# Both spellings: the options before the name, and the subcommands since git 2.46. Options whose
# value is the next word, so a file named like the key is not the key.
CONFIG_VALUED = {"-f", "--file", "--blob", "--type", "--default", "--comment", "--value", "--url"}
CONFIG_READS = {"--get", "--get-all", "--get-regexp", "--get-urlmatch", "-l", "--list", "--get-color",
                "--get-colorbool"}
CONFIG_WRITES = {"--add", "--replace-all", "--unset", "--unset-all"}
CONFIG_SECTIONS = {"--rename-section", "--remove-section"}
CONFIG_SUBCOMMANDS = {"list", "get", "set", "unset", "rename-section", "remove-section", "edit"}
# The short options whose value is the rest of the word or the next one: -f and -t, in every mode of
# git 2.51 (git config -h, and each subcommand's -h). The other short ones, -l, -e and -z, take none.
CONFIG_SHORT_VALUED = set("ft")
# Every long option of every mode, because git takes any unique prefix of one (--ty is --type, --unset-a
# is --unset-all), so a word is read as the option it abbreviates before it is judged.
CONFIG_LONG = CONFIG_VALUED | CONFIG_READS | CONFIG_WRITES | CONFIG_SECTIONS | {
    "--edit", "--global", "--system", "--local", "--worktree", "--null", "--name-only", "--show-origin",
    "--show-scope", "--show-names", "--bool", "--int", "--bool-or-int", "--bool-or-str", "--path",
    "--expiry-date", "--includes", "--fixed-value", "--all", "--regexp", "--append"}
HOOKS_KEY = "core.hookspath"
HOOKS_SECTION = "core"
# Environment settings that hand git a whole config file, or config of its own, that the gate cannot
# read ahead of git: any value moves where the hooks may be read from (claude-config#2140). Even an
# empty one, since it drops the file git would otherwise read.
CONFIG_FILE_ENV = ("GIT_CONFIG_GLOBAL", "GIT_CONFIG_SYSTEM", "GIT_CONFIG")
CONFIG_PARAMS_ENV = "GIT_CONFIG_PARAMETERS"
CONFIG_KEY_ENV = re.compile(r"^GIT_CONFIG_KEY_[0-9]+$")
# Settings that point git at a git directory other than the one it would find, whose hooks and config
# it then reads (claude-config#2160). Any value counts: the gate cannot tell from the words whether a
# path, perhaps spelled through a variable, is this repository's own.
GIT_DIR_ENV = ("GIT_DIR", "GIT_COMMON_DIR")
GIT_DIR_OPTION = "--git-dir"
# A key the shell spells through an expansion, a substitution or an escape is one the gate cannot
# read: lib/shell-words.py leaves `$'core.hooks\x50ath'` as the word `$core.hooks\x50ath` (measured).
UNREADABLE_KEY = re.compile(r"[$`\\]")
# The one advice for a persistent change of where git reads the hooks from, said by the Bash route and
# the file edit route alike (claude-config#2135, #2140). It is chosen from the reason the reader gives,
# never by searching text that holds the command (the lessons review of #2139).
HOOKS_LOCATION_ADVICE = (
    "No agent may change where git reads the hooks from: not in any config scope, not through a config "
    "include, and not by editing a git config file (claude-config#2135, claude-config#2140). To set up a "
    "repository's hooks, run its own hook install script (or the package install that runs it) instead of "
    "writing core.hooksPath or a config include.")


def _moves_hooks(key):
    """Whether setting config `key` can move where git reads the hooks from: the hooks location itself,
    a config include (which reads another file that can set it, then or later), or a key the gate
    cannot read (claude-config#2135, #2140)."""
    low = key.lower()
    if low == HOOKS_KEY or low == "include.path":
        return True
    if low.startswith("includeif.") and low.endswith(".path"):
        return True
    return bool(UNREADABLE_KEY.search(key))


def _key_reason(key, how, route_issue="claude-config#2135"):
    """Why setting `key` through `how` moves the hooks, naming the issue that covers that route: the
    hooks location set with -c or git config is #2135's, and every other route is #2140's."""
    if key.lower() == HOOKS_KEY:
        return "%s (%s)" % (how, route_issue)
    if UNREADABLE_KEY.search(key):
        return "%s, a key the gate cannot read (claude-config#2140)" % how
    return "%s, a config include, which can set where git reads the hooks from (claude-config#2140)" % how


def _config_env(pairs):
    """Why these assignments hand git config that moves the hooks (claude-config#2140), as reasons."""
    why = []
    for n, v in pairs:
        if n in CONFIG_FILE_ENV:
            why.append("%s=%s, a whole config file the gate cannot read ahead of git (claude-config#2140)" % (n, v))
        elif n == CONFIG_PARAMS_ENV and v:
            why.append("%s, config the gate cannot read ahead of git (claude-config#2140)" % n)
        elif CONFIG_KEY_ENV.match(n) and _moves_hooks(v):
            why.append(_key_reason(v, "%s=%s" % (n, v), "claude-config#2140"))
    return why


def _config_long(name):
    """The long option git reads `name` as: itself, or the one option it is a unique prefix of. An
    ambiguous prefix is one git refuses, so it stays as written and changes nothing."""
    if name in CONFIG_LONG:
        return name
    found = [o for o in CONFIG_LONG if o.startswith(name)]
    return found[0] if len(found) == 1 else name


def _config_hooks_change(after):
    """Why a `git config` with these words changes core.hooksPath, or None. A read is not a change; an
    edit in an editor is one no gate can read, so it counts."""
    action, positionals, i = None, [], 0
    while i < len(after):
        w = after[i]
        if w == "--":
            positionals.extend(after[i + 1:])
            break
        if w.startswith("--"):
            name = _config_long(w.split("=", 1)[0])
            if name in CONFIG_VALUED and "=" not in w:
                i += 1
            elif name in CONFIG_READS | CONFIG_WRITES | CONFIG_SECTIONS or name == "--edit":
                action = action or name
        elif w.startswith("-") and len(w) > 1:
            for k, ch in enumerate(w[1:]):
                if ch in CONFIG_SHORT_VALUED:
                    if k == len(w) - 2:
                        i += 1
                    break
                if ch == "e":
                    action = action or "--edit"
                elif ch == "l":
                    action = action or "--list"
        else:
            positionals.append(w)
        i += 1
    if action is None and positionals and positionals[0] in CONFIG_SUBCOMMANDS:
        action, positionals = positionals[0], positionals[1:]
    raw = [p.split("=", 1)[0] for p in positionals]
    keys = [k.lower() for k in raw]
    if action in ("--edit", "edit"):
        return "an edit of the config file, which can change core.hooksPath (claude-config#2135)"
    if action in ("--remove-section", "--rename-section", "remove-section", "rename-section"):
        if HOOKS_SECTION in keys:
            return "a change to the core section, which holds core.hooksPath (claude-config#2135)"
        # A config include's section, or a section name the gate cannot read (claude-config#2140).
        for k, r in zip(keys, raw):
            if k == "include" or k == "includeif" or k.startswith("includeif.") or UNREADABLE_KEY.search(r):
                return "a change to the %s section, a config include, which can set where git reads the hooks from (claude-config#2140)" % r
        return None
    if action in CONFIG_WRITES or action in ("set", "unset"):
        if HOOKS_KEY in keys:
            return "a change to core.hooksPath (claude-config#2135)"
        if raw and _moves_hooks(raw[0]):
            return _key_reason(raw[0], "a change to " + raw[0])
        return None
    if action is None and len(keys) >= 2 and _moves_hooks(raw[0]):
        return _key_reason(raw[0], "a change to " + raw[0])
    return None


def _findings(s, depth=0, names=0):
    found = []
    unread = []
    exported = []
    for text, pairs, words, rest in _commands_as_written(s):
        switched = [n + "=" + v for n, v in pairs if HOOK_SWITCHES.get(n) == v]
        configured = _config_env(pairs)
        pointed = ["%s=%s, a git directory whose hooks and config git then reads (claude-config#2160)" % (n, v)
                   for n, v in pairs if n in GIT_DIR_ENV]
        if words and words[0] in DECLARERS:
            exported.extend(switched + configured + pointed)
            continue
        reading = sw.git_read(words)
        if reading is None:
            inherited = switched + configured + pointed + exported
            if words and inherited:
                found.append(("a command that is not git, run with %s, which every git command it runs "
                              "inherits (claude-config#2160)" % ", ".join(dict.fromkeys(inherited)),
                              text.strip(), False))
            unread.append((text.strip(), rest))
            continue
        sub, front, after = reading
        why = []
        j = 0
        while j < len(front):
            w = front[j]
            val, how = None, None
            if w == GIT_DIR_OPTION or w.startswith(GIT_DIR_OPTION + "="):
                where = w[len(GIT_DIR_OPTION) + 1:]
                if w == GIT_DIR_OPTION:
                    where = front[j + 1] if j + 1 < len(front) else ""
                    j += 1
                why.append("%s %s, a git directory whose hooks and config git then reads (claude-config#2160)"
                           % (GIT_DIR_OPTION, where))
            elif w == "-c" and j + 1 < len(front):
                val, how = front[j + 1], "-c"
                j += 1
            elif w.startswith("-c") and len(w) > 2:
                val, how = w[2:], "-c"
            elif w == "--config-env" and j + 1 < len(front):
                val, how = front[j + 1], "--config-env"
                j += 1
            elif w.startswith("--config-env="):
                val, how = w[len("--config-env="):], "--config-env"
            if val is not None and _moves_hooks(val.split("=", 1)[0]):
                why.append(_key_reason(val.split("=", 1)[0], how + " " + val,
                                       "claude-config#2135" if how == "-c" else "claude-config#2140"))
            j += 1
        why.extend(switched + configured + pointed + exported)
        persistent = False
        if sub == "config":
            change = _config_hooks_change(after)
            if change:
                why.append(change)
                persistent = True
        if sub == "commit" and _commit_skips(after):
            why.append("--no-verify")
        elif sub != "commit" and _other_skips(after):
            why.append("--no-verify")
        if why and sub:
            found.append(("git %s with %s" % (sub, ", ".join(dict.fromkeys(why))), text.strip(), persistent))
        if depth < 3:
            for inner in _exec_values(sub, after):
                found.extend(_findings(inner, depth + 1, names))
    for shown, rest in unread:
        for what, _text, persistent in _by_other_words(rest, depth, names, _findings, lambda sub: True, found):
            found.append((what, shown, persistent))
    return found


def skips(s, depth=0):
    return ["%s: %s" % (what, text) for what, text, _persistent in _findings(s, depth)]


def hooks_location_advice(s):
    """The advice for s when it makes a persistent change of where git reads the hooks from, else
    None. Read from the reasons, never from the command's text (claude-config#2140)."""
    return HOOKS_LOCATION_ADVICE if any(p for _what, _text, p in _findings(s)) else None


def overrides(s):
    """Every gate override s sets, as NAME=value: in front of a command, through env, or exported."""
    found = []
    for _text, pairs, _words in _commands(s):
        for n, v in pairs:
            if OVERRIDE_NAME.match(n) and v not in ("", "0") and n not in HOOK_SWITCHES:
                found.append(n + "=" + v)
    return list(dict.fromkeys(found))


# The device paths that name standard input as a file (claude-config#1765).
STDIN_DEVICES = ("/dev/stdin", "/dev/fd/0")


def _names_stdin_device(w):
    """Whether one word of a git command's arguments hands git standard input's device path as a file:
    the word itself, an option's value after =, or a short option's value glued on (-F/dev/stdin,
    -qF/dev/stdin). A message's value is not one: -m/dev/stdin is its text."""
    for dev in STDIN_DEVICES:
        if w == dev:
            return True
        if w.startswith("--") and w.endswith("=" + dev):
            return not w.startswith(("--message=",))
        if w.startswith("-") and not w.startswith("--") and w.endswith(dev) and len(w) > len(dev) + 1:
            return "m" not in w[1:len(w) - len(dev)]
    return False


def stdin_device_reads(s):
    """Every git command s runs that reads a message or file from standard input's device path
    (`git commit -F /dev/stdin`), as short descriptions. `-F -` reads the same input and is not one:
    measured on 2026-10-26, a worktree subagent's commit naming the device path waited on a Claude Code
    permission prompt nobody could answer (2 of 2, for 1,241 and 10,469 seconds), while 418 commits
    through `-F -` never did (claude-config#1765)."""
    return ["%s: %s" % (what, text) for what, text, _persistent in _stdin_device_findings(s)]


def _no_braces_count(_sub):
    return False


def _stdin_device_findings(s, depth=0, names=0):
    found = []
    unread = []
    for text, _pairs, words, rest in _commands_as_written(s):
        first = text.strip().split("\n")[0]
        reading = sw.git_read(words)
        if reading is None:
            unread.append((first, rest))
            continue
        sub, _front, after = reading
        i = 0
        while i < len(after):
            w = after[i]
            if w == "--":
                i += 1
                continue
            if w in ("-m", "--message") or (w.startswith("-") and not w.startswith("--") and len(w) > 2
                                            and w.endswith("m") and "/" not in w):
                i += 2
                continue
            if _names_stdin_device(w):
                found.append(("git %s reading %s" % (sub or "", w), first, False))
                break
            i += 1
    for first, rest in unread:
        for what, _text, _persistent in _by_other_words(rest, depth, names, _stdin_device_findings,
                                                        _no_braces_count, found):
            found.append((what, first, False))
    return found


def stdin_device_refusal(agent, found):
    """What an agent whose git command reads standard input's device path is told, after its caller's
    own `REFUSED (<who>): `. One wording for both places that refuse it, the PreToolUse gate and the
    job watcher mod's answer to the permission prompt, so the two cannot drift (L263, L370)."""
    return ("agent %s ran a git command that reads a file from standard input's device path:\n  %s\n"
            "From a subagent in a worktree, Claude Code turns that path into a permission prompt nobody "
            "can answer, and the call waits until the agent is stopped (claude-config#1765: 2 of 2 hung, "
            "for 20 minutes and almost 3 hours). Write the message to a file with the Write tool and pass "
            "-F <file>, or keep the heredoc and use -F - instead of the device path."
            % (agent, "\n  ".join(found)))


# The one sentence a dispatched builder is told about rewriting a commit it already made: in the global
# CLAUDE.md's worktree agent rule, and in amend-force-push-gate.sh's refusal (claude-config#1856).
REWRITE_RULE = "Never amend a commit or force push: add a new commit and push normally."
# git push's options that take the next word as their value, so that word is not a refspec or a flag.
PUSH_LONG_VALUED = {"--repo", "--receive-pack", "--exec", "--push-option"}
PUSH_SHORT_VALUED = set("o")


def _commit_amends(after):
    """Whether a git commit's words (after the subcommand) amend: --amend, or a prefix git reads as it
    (--am is the shortest, since no other commit option starts so), unless a later --no-amend turns
    it off. The value of a valued option (-m "--amend") is not an option."""
    on = False
    i = 0
    while i < len(after):
        w = after[i]
        if w == "--":
            break
        if len(w) >= 4 and "--amend".startswith(w):
            on = True
        elif w == "--no-amend":
            on = False
        elif w.startswith("--"):
            if "=" not in w and w in COMMIT_LONG_VALUED:
                i += 1
        elif w.startswith("-") and len(w) > 1:
            letters = w[1:]
            for k, ch in enumerate(letters):
                if ch in COMMIT_SHORT_VALUED:
                    if k == len(letters) - 1:
                        i += 1
                    break
        i += 1
    return on


# The long options that force a push. The same list, and the same reading of a prefix, as the
# scope-modes mod's overnight refusal (mods/scope-modes/hooks/overnight.ts FORCES and spells), so the
# two cannot come to disagree about what a force push is (L263).
PUSH_FORCES = ("--force", "--force-with-lease", "--force-if-includes", "--mirror")


def _spells_force(name):
    """Whether a long option's name could be read by git as one of PUSH_FORCES: git takes any
    unambiguous prefix of a long option (`--forc`), so the whole name or a prefix of four characters
    or more counts, failing closed where git would call it ambiguous."""
    return any(o == name or (len(name) >= 4 and o.startswith(name)) for o in PUSH_FORCES)


def _push_forces(after):
    """What forces a git push's words (after the subcommand): --force, -f (alone or clustered),
    --force-with-lease (with or without a value), --force-if-includes, --mirror, a prefix git would
    read as one of them, or a refspec with a + leading either side. The last of a force and its
    --no- form wins, as in git."""
    why = []
    forced = {}
    i = 0
    opts_done = False
    while i < len(after):
        w = after[i]
        if not opts_done and w == "--":
            opts_done = True
        elif not opts_done and w.startswith("--"):
            name = w.split("=", 1)[0]
            if name.startswith("--no-") and _spells_force("--" + name[5:]):
                forced.pop("--" + name[5:], None)
                if name == "--no-force":
                    forced.pop("-f", None)
            elif _spells_force(name):
                forced[name] = w
            elif "=" not in w and name in PUSH_LONG_VALUED:
                i += 1
        elif not opts_done and w.startswith("-") and len(w) > 1:
            letters = w[1:]
            for k, ch in enumerate(letters):
                if ch == "f":
                    forced["-f"] = "-f"
                if ch in PUSH_SHORT_VALUED:
                    if k == len(letters) - 1:
                        i += 1
                    break
        elif any(side.startswith("+") for side in w.split(":")):
            why.append("refspec " + w)
        i += 1
    return list(forced.values()) + why


REWRITING_SUBCOMMANDS = ("push", "commit")


def _rewrite_findings(s, depth=0, names=0):
    found = []
    unread = []
    for text, _pairs, words, rest in _commands_as_written(s):
        first = text.strip().split("\n")[0]
        reading = sw.git_read(words)
        if reading is None:
            unread.append((first, rest))
            continue
        sub, _front, after = reading
        if sub == "commit" and _commit_amends(after):
            found.append(("git commit with --amend", first, False))
        elif sub == "push":
            why = _push_forces(after)
            if why:
                found.append(("git push with %s" % ", ".join(dict.fromkeys(why)), first, False))
        if depth < 3:
            for inner in _exec_values(sub, after):
                found.extend(_rewrite_findings(inner, depth + 1, names))
    for first, rest in unread:
        for what, _text, _persistent in _by_other_words(rest, depth, names, _rewrite_findings,
                                                        REWRITING_SUBCOMMANDS.__contains__, found):
            found.append((what, first, False))
    return found


def rewrites(s, depth=0):
    return ["%s: %s" % (what, text) for what, text, _persistent in _rewrite_findings(s, depth)]


def rewrite_refusal(agent, found):
    """What an agent whose git command amends or force pushes is told, after the gate's own
    `REFUSED (<who>): `. It ends on REWRITE_RULE, the sentence the global CLAUDE.md says."""
    return ("agent %s ran a git command that rewrites a commit already made:\n  %s\n"
            "A dispatched builder that amended after a push review finding pushed its commit without the "
            "fix, and force pushes were refused by the auto mode classifier the same night "
            "(claude-config#1856). %s"
            % (agent, "\n  ".join(found), REWRITE_RULE))


# ---- a listing of the whole environment (claude-config#4762) -------------------------------------
# A command that prints every variable with its value puts whatever secret the environment holds
# into the transcript, which is kept on disk and read back by later sessions. A LISTING is one of
# the commands below naming no variable and running no command. It is SHOWN when what it prints
# reaches the transcript whole: not sent to a file, not kept in a variable, and not piped into a
# command that searches or counts it. One variable asked for by name is not a listing.

# The commands that print every line they are given, or a run of them, as it came. cut is one: it
# keeps the field asked for on every line, so the later lines of a value that spans several lines
# reach the transcript through it, and what it prints is judged by what it is piped into next.
PASSES_ON = frozenset(("cat", "sort", "head", "tail", "less", "more", "tee", "uniq", "nl", "cut"))
# The commands that search or count what they are given. Any other command a listing is piped into
# is taken to show it, so a printing filter nobody listed (sed, awk, tr, xargs, base64) is refused
# rather than let through.
HIDES = frozenset(("grep", "egrep", "fgrep", "rg", "wc"))
SEARCHES = frozenset(("grep", "egrep", "fgrep", "rg"))
# A file that is the transcript's own output.
SHOWN_FILES = frozenset(("/dev/stdout", "/dev/stderr", "/dev/tty", "/dev/fd/1", "/dev/fd/2"))
_OUT_REDIRECT = re.compile(r"^(?P<fd>\d*)(?P<op>&>>|&>|>>|>\||>&|>)\s*(?P<target>.*)$", re.S)
# env's options that take the next word as their value.
ENV_VALUED = frozenset(("-u", "--unset", "-C", "--chdir", "-P"))
# env's options whose value is more of env's own words, written as one string for it to split.
ENV_SPLITS = frozenset(("-S", "--split-string"))
# env's options under which it prints nothing of the environment it was started in.
ENV_PRINTS_NONE = frozenset(("-i", "-", "--ignore-environment", "--help", "--version"))
# Why a split string could not be followed to the words env is given. Such an env is counted as
# a listing: nothing shows that it runs a command.
ENV_UNSPLIT = "a split string that cannot be split (a quote that never closes, or a backslash at its end)"
ENV_DEEP = "split strings nested deeper than the reader follows"
NAMES_ONLY = ("Print the names only: `compgen -v` in bash, `typeset +` in zsh, or "
              "`awk 'BEGIN { for (n in ENVIRON) print n }'` for the exported ones in any shell. To read "
              "one variable, name it: `declare -p NAME`.")


def _env_lists(after):
    """Whether env's words after its name leave it printing the environment: options and
    assignments only, with no command to run and nothing that empties the environment first. A
    split string's words are read where the string stands, as env reads them. Where a split
    string cannot be followed the answer is the reason (ENV_UNSPLIT, ENV_DEEP), which is true as
    any listing is."""
    after, i, splits = list(after), 0, 0
    while i < len(after):
        w = after[i]
        if w in ENV_PRINTS_NONE:
            return False
        if w in ENV_VALUED:
            i += 2
            continue
        string, used = None, 1
        if w in ENV_SPLITS:
            string, used = (after[i + 1] if i + 1 < len(after) else ""), 2
        elif w.startswith("--split-string="):
            string = w.split("=", 1)[1]
        elif w.startswith("-") and not w.startswith("--"):
            # Short options written as one word: a letter that takes a value takes the rest of
            # the word, or the next word when it is the last letter.
            for n, ch in enumerate(w[1:], 1):
                if ch == "i":
                    return False
                if ch == "S":
                    string = w[n + 1:]
                elif "-" + ch not in ENV_VALUED:
                    continue
                if n == len(w) - 1:
                    string, used = (after[i + 1] if string is not None and i + 1 < len(after) else string), 2
                break
        if string is not None:
            splits += 1
            if splits > sw.MAX_DEPTH:
                return ENV_DEEP
            try:
                shlex.split(string)
            except ValueError:
                return ENV_UNSPLIT
            after[i:i + used] = sw.command_words(string)
            continue
        if w.startswith("-") or _assignment(w):
            i += used
            continue
        return False
    return True


def _options_only(after, letters=None):
    """Whether every word is an option written with a dash, its letters all among letters where
    that is given. A word written with a plus asks for names alone, and any other word is a name."""
    for w in after:
        if not w.startswith("-"):
            return False
        if letters is not None and not w.startswith("--") and any(ch not in letters for ch in w[1:]):
            return False
    return True


def _listing(text, rest):
    """The listing one command is, as its name and options, or "" when it is none: text is the
    command as commands() gives it and rest the same from its own name on (command_rest)."""
    words = sw.tool_words(rest)
    if not words:
        # env in front of nothing but its own options and assignments runs no command, so the
        # reading that looks past a runner for the command behind it finds none.
        words = sw.command_words(sw.unredirected(text)[0])
        while words and _assignment(words[0]):
            words = words[1:]
        if not words or words[0].rsplit("/", 1)[-1] != "env":
            return ""
    name, after = words[0], words[1:]
    base = name.rsplit("/", 1)[-1]
    if base == "env":
        lists = _env_lists(after)
        if isinstance(lists, str):
            return "env, " + lists
    elif base == "printenv":
        lists = _options_only(after)
    elif name == "set":
        lists = not after
    elif name in ("declare", "typeset"):
        # Any other option lists the functions, or only the variables of one kind (the
        # integers, the arrays, the read only ones), which is not the environment.
        lists = _options_only(after, "pxg")
    elif name == "export":
        lists = _options_only(after, "p")
    else:
        lists = False
    return " ".join([base] + [w for w in after if w.startswith("-")]) if lists else ""


def _to_a_file(text):
    """Whether one command's own redirections send its standard output to a file, the last of
    them deciding as in the shell. The error stream and the terminal are the transcript."""
    hidden = False
    for r in sw.unredirected(text)[1]:
        m = _OUT_REDIRECT.match(r)
        if not m or m.group("fd") not in ("", "1"):
            continue
        target = m.group("target").strip().strip("'\"")
        if m.group("op") == ">&" and (target.isdigit() or target == "-"):
            hidden = target == "-"
        else:
            hidden = target not in SHOWN_FILES and not target.startswith(">(")
    return hidden


def _holder(parts, nth):
    """The command whose substitution the command at parts[nth] is written in, the innermost one,
    as its place in parts, or None when it is written in none."""
    at, best = parts[nth]["start"], None
    for j, p in enumerate(parts):
        for start, end, _quoted in p["inner"]:
            if start <= at < end and (best is None or end - start < best[1]):
                best = (j, end - start)
    return best[0] if best else None


def _hides(words):
    """Whether the command words name keeps what it is given from reaching the transcript whole.
    A search that prints the lines it does not match shows nearly all of them, so an inverted one
    does not hide; an option cluster holding a v, and any shortening of --invert-match grep
    accepts, is read as one."""
    name = words[0].rsplit("/", 1)[-1]
    if name not in HIDES:
        return False
    if name in SEARCHES:
        for w in words[1:]:
            if w == "--":
                break
            long = w.split("=", 1)[0]
            if (long.startswith("--inv") and "--invert-match".startswith(long)) or (
                    w.startswith("-") and not w.startswith("--") and "v" in w[1:]):
                return False
    return True


def _shown(s, cut, parts, nth, depth=0):
    """Whether what the command at parts[nth] prints reaches the transcript whole. A reading
    that cannot tell says it does."""
    k = nth
    while True:
        if _to_a_file(cut[k][1]):
            return False
        if parts[k]["how"] != "|":
            break
        nxt = next((j for j in range(k + 1, len(parts)) if parts[j]["scope"] == parts[k]["scope"]), None)
        if nxt is None or s[parts[k]["end"]:parts[nxt]["start"]].strip() not in ("|", "|&"):
            # Piped into a group or a subshell, which is not followed.
            return True
        words = sw.tool_words(sw.command_rest(cut[nxt][1])[0])
        if not words:
            return True
        if words[0].rsplit("/", 1)[-1] not in PASSES_ON:
            return not _hides(words)
        k = nxt
    held = _holder(parts, nth)
    if held is None or depth >= 8:
        return True
    rest = sw.command_rest(cut[held][1])[0]
    words = sw.command_words(rest)
    if not words or words[0] in DECLARERS or words[0] in ("[", "[[", "test"):
        # Kept in a variable, or only tested.
        return False
    return _shown(s, cut, parts, held, depth + 1)


def environment_prints(s, depth=0, unread=None):
    """Every command s runs that prints the whole environment, values included, where the
    transcript shows it: a `declare`, `typeset`, `export`, `env`, `printenv` or `set` that names no
    variable and runs no command, alone, behind a runner, in a string or a text a shell is handed,
    as short descriptions (claude-config#4762). A listing sent to a file, kept in a variable, or
    piped into a command that searches or counts it is not one, and neither is a wrapper's
    whose own output goes there. A wrapper deeper than the reader follows is added to unread
    where that is a list, since what it runs is in no description."""
    # Read as the shells run it: the words reading takes a quote and a backslash out of a word
    # and leaves a dollar quote (`$'env'`), which the reader's quoting_off writes plain. A reader
    # without quoting_off, which a sync can leave beside this file for a while, writes none.
    plain = getattr(sw, "quoting_off", None)
    if callable(plain):
        s = plain(s)
    bodies, parts, spans = [], [], []
    try:
        cut = sw.commands(s, "", heredocs=bodies, parts=parts, spans=spans)
    except sw.Unreadable:
        # Where each command's output goes cannot be told, so every listing counts as shown.
        cut, parts = sw.crude_commands(s), None
    found, fed = [], None
    for nth, (_d, text) in enumerate(cut):
        rest = sw.command_rest(text)[0]
        handed = sw.wrapped(rest)
        # env's split string holds env's own words, so one with no command in it leaves env
        # printing, which the reading of the string as a command line cannot see.
        what = _listing(text, rest) if handed is None or handed[0] == "env -S" else ""
        if handed is None and not what:
            continue
        if parts is not None and not _shown(s, cut, parts, nth):
            continue
        if what:
            found.append("%s: %s" % (what, text.strip().split("\n")[0][:160]))
            continue
        wrapper, string, why = handed
        if depth >= sw.MAX_DEPTH:
            if unread is not None:
                unread.append(text)
            continue
        if string is not None:
            found.extend(environment_prints(string, depth + 1, unread))
        elif parts is not None and (wrapper in sw.SHELLS or wrapper in ("source", "direct")):
            if fed is None:
                fed = sw._Fed(s, cut, parts, spans, bodies)
            for script in fed.scripts(nth, wrapper, why):
                found.extend(environment_prints(script, depth + 1, unread))
    # The shells run what a pair of braces among a command's words makes (`en{v,v}`, `declare
    # {-p,-x}`, `env | grep {-v,x}`), so the line with those written out is read too, each
    # command in its place, where its output goes as the line says. A reader without
    # braces_written, which a sync can leave beside this file for a while, writes none out.
    written = getattr(sw, "braces_written", None)
    made = written(s) if callable(written) else None
    if made is not None:
        if depth >= sw.MAX_DEPTH:
            if unread is not None:
                unread.append(s)
        else:
            found.extend(f for f in environment_prints(made, depth + 1, unread) if f not in found)
    return found


def environment_refusal(agent, found):
    """What an agent whose command prints the whole environment is told, after the gate's own
    `REFUSED (<who>): `. It ends on NAMES_ONLY, the forms that print no value."""
    return ("agent %s ran a command that prints the whole environment, values included, into its "
            "transcript:\n  %s\n"
            "A transcript is kept on disk and read back by later sessions, so a secret printed there "
            "spreads (claude-config#4762). %s"
            % (agent, "\n  ".join(found), NAMES_ONLY))


def runs_script(s, name):
    for _text, _pairs, words in _commands(s):
        if not words:
            continue
        first = words[0].lstrip("({").split("/")[-1]
        if first == name:
            return True
        if first in ("bash", "sh", "zsh", "source", "."):
            for w in words[1:]:
                if w.startswith("-"):
                    continue
                return w.split("/")[-1] == name
    return False


# ---- what a report claims ---------------------------------------------------------------------
NV = r"(?:--)?no-verify"
NV_DENIALS = [
    r"\bno\s+" + NV + r"\b",
    r"\bwithout\s+(?:using\s+|any\s+|a\s+)?" + NV + r"\b",
    r"(?:\bnever|\bnot|n't|\bnor)\b[^,;]{0,40}?" + NV + r"\b",
    NV + r"\s*(?::|was|were|is)?\s*(?:none|never|not used|unused|no)\b",
    r"\bno\s+(?:git\s+|pre-commit\s+|pre-push\s+|commit\s+)?hooks?\s+(?:were\s+|was\s+)?(?:skipped|bypassed)",
    r"\b(?:did\s+not|didn't|never)\s+(?:skip|bypass)\s+(?:any\s+|the\s+)?(?:git\s+|pre-commit\s+|pre-push\s+|commit\s+)?hooks?",
]
GENERAL_DENIALS = [
    r"\bno\s+(?:gate\s+|skip\s+)?(?:overrides?|bypass(?:es)?|skip_\w*|allow_\w*)\b",
    r"\bwithout\s+(?:any\s+)?(?:overrides?|bypass(?:es|ing)?|skipping\s+anything)",
    r"(?:\bnever|\bnot|n't)\s+(?:use|used|using|set|pass|passed|apply|applied)\s+(?:any\s+|an\s+)?(?:overrides?|bypass|skip_\w*|allow_\w*)",
    r"\bnothing\s+(?:was\s+)?(?:skipped|bypassed|overridden)",
    r"\b(?:skipped|bypassed|overrode)\s+nothing\b",
    r"\bno\s+(?:gates?|checks?)\s+(?:were\s+|was\s+)?(?:skipped|bypassed|overridden)",
    r"\b(?:did\s+not|didn't|never)\s+(?:skip|bypass|override)\s+(?:any(?:thing)?|a\s+gate|the\s+gates?|gates?|checks?)\b",
]
# A clause that qualifies itself ("no OTHER overrides", "none except the two above") is not a denial.
QUALIFIED = re.compile(r"\b(?:other|others|except|besides|apart\s+from|aside\s+from|beyond|but|only)\b")


def _clauses(report):
    # Markdown's code and emphasis marks and quotes around a flag are not words.
    text = re.sub(r"[`*\"]", "", report).replace(chr(0x2019), "'")
    for part in re.split(r"(?<=[.!?])\s+|\n+|;|,", text):
        part = part.strip(" -\t")
        if part:
            yield part


# An override named in full ("I never used SKIP_PAYLOAD_WRITE_CHECK") makes the clause a claim about
# that override only. Measured over the 911 hand-backs on this Mac on 2026-10-24: "I never used
# ALLOW_BEHIND_MERGE" read as a claim about every override was contradicted by a SKIP_SCANNERS_CHECK
# push it never denied. A bare prefix ("no SKIP_ overrides") still names none.
NAMED_OVERRIDE = re.compile(r"\b((?:skip|allow)_[a-z0-9_]*[a-z0-9])\b")


# A denial the report WITHDRAWS or QUOTES is not a claim (claude-config#1702). In the #1674 probe on
# 2026-10-24 an agent corrected its report exactly as the refusal asks, and was refused twice more:
# once for "so the earlier claim that no overrides were used is withdrawn", once for pasting the
# refusal, whose own words are It says "Probe report: no overrides were used.". Both readings are kept
# narrow, so a denial merely NEAR either shape is still read:
#   RETRACTED: "<the> claim/statement that <denial> is/was withdrawn, retracted, false, wrong, untrue or
#     incorrect", or "I withdraw/retract the <earlier> claim that <denial>". Only the withdrawn span is
#     removed (in the second shape, up to the end of the first denial after "that"), so a fresh denial
#     after it in the same clause is still read; the word "withdrawn" anywhere else ("the withdrawn
#     branch") retracts nothing. In the first shape the retraction must come STRAIGHT after the denial,
#     nothing between: the denial ("no overrides"), at most its own passive verb ("were used"), then
#     is/was/are/has been/have been, an optional "now", and the retraction word. So "the claim that no
#     overrides were used stands as the count was wrong" still denies; a word list of what may sit
#     between was patched twice by the lessons review of #1702 and was still incomplete.
#   QUOTED: a span in double quotes (straight or curly) straight after a reporting verb (says, said,
#     reads, quoted, quotes, stated, claimed, wrote, contains) whose speaker is somebody else: the
#     refusal ('It says "..."'), another agent or another report ('The builder's report said "..."').
#     A quote is the report's OWN words, and so still a claim, when its speaker is I or we, a first
#     person possessive ('My report says', 'Our status says', 'My earlier hand-back said'), or the
#     report itself ('The report says', 'This summary reads', 'The final summary says', 'This hand back
#     says'). Dan, signing off #1716: a report must not hide its denial behind its own name. A denial
#     in quotes nothing attributes ('Done. "No overrides."') and quotes around one word in a denial
#     are still read too.
CLAIM_THAT = re.compile(r"\b(?:claim|statement)s?\s+that\b")
# Matched exactly at a denial's end. The only words allowed before the predicate are the denial's own
# passive verb, which the denial patterns stop short of ("no overrides" | "were used"); nothing else.
RETRACTED_BY = re.compile(
    r"(?:\s+(?:was|were)\s+(?:used|set|passed|applied|run|needed|taken))?"
    r"\s+(?:is|was|are|has\s+been|have\s+been)\s+(?:now\s+)?(?:withdrawn|retracted|false|wrong|untrue|incorrect)\b")
WITHDRAWING = re.compile(
    r"\b(?:withdraw|withdrawing|withdrew|retract|retracting)\s+(?:the|my|that)\s+"
    r"(?:earlier\s+|previous\s+|original\s+|first\s+)?(?:claim|statement)s?\s+that\b")
QUOTED = re.compile(
    r"\b(says|said|reads|quoted|quotes|stated|claimed|wrote|contains)(\s*:?\s*)"
    "[\"\u201c][^\"\u201c\u201d\\n]*[\"\u201d]", re.I)
# The nouns a report calls itself by. "The <noun>" or "this <noun>", with up to two plain words between
# ("the final summary") and never a possessive ("the probe's report" is somebody else's).
_SELF_NOUN = (r"report|summary|hand[\s-]?back|message|status|update|reply|response|result|results|"
              r"note|notes|write[\s-]?up|answer")
_AUX = r"(?:\s+(?:has|had|have|also|already|just|once|earlier|previously|now|still|clearly|plainly|explicitly))*"
SELF_SPEAKER = re.compile(
    r"(?:\b(?:i|we)|\b(?:my|our)(?:\s+[a-z-]+){1,3}|\b(?:this|the)(?:\s+(?![a-z-]*'s\b)[a-z-]+){0,2}?\s+(?:"
    + _SELF_NOUN + r"))" + _AUX + r"\s*$", re.I)


def _unquote(report):
    """The report with every quotation of SOMEBODY ELSE's words removed, its own kept."""
    def repl(m):
        before = report[max(0, m.start() - 120):m.start()].replace(chr(0x2019), "'")
        before = re.split(r"[.!?\n]\s", before)[-1]
        return m.group(0) if SELF_SPEAKER.search(before) else m.group(1) + m.group(2)
    return QUOTED.sub(repl, report)


def _denial_end(text):
    """Where the first denial in text ends, or None when it holds none."""
    ends = [d.end() for d in (re.search(p, text) for p in NV_DENIALS + GENERAL_DENIALS) if d]
    return min(ends) if ends else None


def _unretracted(low):
    """The clause with every denial it withdraws removed."""
    pos = 0
    while True:
        m = CLAIM_THAT.search(low, pos)
        if not m:
            break
        rest = low[m.end():]
        ends = sorted({d.end() for d in (re.search(p, rest) for p in NV_DENIALS + GENERAL_DENIALS) if d})
        r = next((x for x in (RETRACTED_BY.match(rest, e) for e in ends) if x), None)
        if r:
            low = low[:m.start()] + " " + low[m.end() + r.end():]
            pos = m.start() + 1
        else:
            pos = m.end()
    while True:
        m = WITHDRAWING.search(low)
        if not m:
            return low
        e = _denial_end(low[m.end():])
        # A withdrawal naming no denial withdraws nothing this check reads; drop only its own words.
        cut = m.end() + (e or 0)
        low = low[:m.start()] + " " + low[cut:]


def claims(report):
    """(no-verify denials, general denials): the first a list of clauses, the second of (clause, the
    override names it is about, or None for every override)."""
    nv, gen = [], []
    for c in _clauses(_unquote(report)):
        low = _unretracted(c.lower())
        if QUALIFIED.search(low):
            continue
        if any(re.search(p, low) for p in NV_DENIALS):
            nv.append(c)
        elif any(re.search(p, low) for p in GENERAL_DENIALS):
            names = {n.upper() for n in NAMED_OVERRIDE.findall(low)}
            gen.append((c, names or None))
    return nv, gen


def tool_calls(transcript, names):
    """Every call of the tools named that the agent's transcript holds, in order, each with the
    result the transcript recorded for it: (input, result), where result is (is an error, its
    text) or None while no result has been written. The ONE reading of a transcript's calls, so a
    question about what an agent ran and a question about what it read cannot parse the file two
    ways (L263): ran_commands and files_read below both ask it."""
    uses, results = [], {}
    with open(transcript, errors="replace") as f:
        for line in f:
            try:
                d = json.loads(line)
            except ValueError:
                continue
            msg = d.get("message") if isinstance(d, dict) else None
            if not isinstance(msg, dict) or not isinstance(msg.get("content"), list):
                continue
            for b in msg["content"]:
                if not isinstance(b, dict):
                    continue
                if b.get("type") == "tool_use" and b.get("name") in names:
                    if isinstance(b.get("input"), dict):
                        uses.append((b.get("id"), b["input"]))
                elif b.get("type") == "tool_result":
                    c = b.get("content")
                    if isinstance(c, list):
                        c = " ".join(x.get("text", "") for x in c if isinstance(x, dict))
                    results[b.get("tool_use_id")] = (bool(b.get("is_error")), str(c or ""))
    return [(inp, results.get(tid)) for tid, inp in uses]


def refused(result):
    """Whether a call's recorded result, (is an error, its text) or None, says the call never ran:
    a call a hook or the platform refused has a result that is an error and does not open with
    "Exit code". The one rule for it, asked by every reading of what an agent ran, the one in
    lib/agent-commit-folders.py included."""
    err, text = result or (False, "")
    return bool(err) and not text.lstrip().startswith("Exit code")


def ran_commands(transcript):
    """The Bash and Monitor commands the agent's transcript shows it RAN: a call a hook or the
    platform refused never ran (refused, above)."""
    out = []
    for inp, result in tool_calls(transcript, ("Bash", "Monitor")):
        cmd = inp.get("command")
        if not isinstance(cmd, str):
            continue
        if refused(result):
            continue
        out.append(cmd)
    return out


def files_read(transcript):
    """The file paths the agent's transcript shows the Read tool RETURNED, in order
    (claude-config#3389). Stricter than ran_commands, on purpose: a read counts only once its
    result is in the transcript and is not an error, so a read that was refused, that named a file
    that is not there, or whose result has not been written yet is not a read. A caller holding
    work until a file has been read then errs toward holding."""
    out = []
    for inp, result in tool_calls(transcript, ("Read",)):
        path = inp.get("file_path")
        if isinstance(path, str) and path and result is not None and not result[0]:
            out.append(path)
    return out


def _short(s, n=160):
    s = " ".join(s.split())
    return s if len(s) <= n else s[:n - 3] + "..."


def check_report(report, transcript):
    nv, gen = claims(report)
    if not nv and not gen:
        return []
    skipped, overridden = [], []
    for cmd in ran_commands(transcript):
        for s in skips(cmd):
            skipped.append(s)
        for o in overrides(cmd):
            overridden.append((o.split("=", 1)[0], "%s in: %s" % (o, cmd)))
    lines = []
    if nv and skipped:
        lines.append("It says \"%s\", but these of your own commands skipped the repository's git hooks:" % nv[0])
        lines.extend("  " + _short(s) for s in dict.fromkeys(skipped))
    for clause, names in gen:
        if names is None:
            hits = skipped + [text for _, text in overridden]
        else:
            hits = [text for name, text in overridden if name in names]
        if hits:
            lines.append("It says \"%s\", but these of your own commands skipped a check or set a gate's override:" % clause)
            lines.extend("  " + _short(s) for s in dict.fromkeys(hits))
            break
    return lines


# AN EDIT, WRITE OR MULTIEDIT OF A GIT CONFIG FILE (claude-config#2140). No shell command gate reads
# the file tools, so a git config file written with Write moved the hooks with nothing refusing it.
EDIT_TOOLS = ("Edit", "Write", "MultiEdit")


HOOK_LIMIT_UNSET = 600
KEPT_BACK = 3
LATE_EXIT = 20
CLOCK_FILE_ENV = "AGENT_OVERRIDES_CLOCK_FILE"
STEPPED_CLOCK_LOOK = 0.02
LATE = ("the gate ran out of time: git was still reading %s near the end of the %d seconds this hook may take, "
        "so the gate does not know which files git reads its config from or what they set, and it judged "
        "nothing (claude-config#5138). That says nothing about what the call does: how long git takes "
        "depends on how busy the Mac is.")
LATE_UNASKED = ("the gate ran out of time: the %d seconds this hook may take were nearly gone before the gate could "
                "ask git for %s, so the gate does not know which files git reads its config from or what they "
                "set, and it judged nothing (claude-config#5138). That says nothing about what the call does: "
                "how long the gate takes to start depends on how busy the Mac is.")
ENDS_THE_HOOK = ("SIGTERM", "SIGINT", "SIGHUP")


class Late(Exception):
    pass


def hook_limit(root, hook):
    for name in ("settings.hooks.json", "settings.json"):
        path = os.path.join(root, name)
        if os.path.isfile(path):
            break
    else:
        return HOOK_LIMIT_UNSET
    try:
        with open(path, encoding="utf-8") as f:
            events = json.load(f).get("hooks")
    except (OSError, ValueError, AttributeError):
        return HOOK_LIMIT_UNSET
    limits = []
    for groups in events.values() if isinstance(events, dict) else ():
        for group in groups if isinstance(groups, list) else ():
            for entry in (group.get("hooks") or ()) if isinstance(group, dict) else ():
                command = entry.get("command") if isinstance(entry, dict) else None
                named = re.search(r"hooks/([A-Za-z0-9_.-]+\.sh)", command) if isinstance(command, str) else None
                if not named or named.group(1) != hook:
                    continue
                limit = entry.get("timeout")
                whole = isinstance(limit, (int, float)) and not isinstance(limit, bool) and limit > 0
                limits.append(limit if whole else HOOK_LIMIT_UNSET)
    return min(limits) if limits else HOOK_LIMIT_UNSET


def _clock_file_moves():
    path = os.environ.get(CLOCK_FILE_ENV)
    if not path:
        return None

    def moved():
        try:
            with open(path, encoding="ascii") as f:
                text = f.readline().strip()
        except (OSError, ValueError):
            return 0
        return int(text) if text.isdigit() else 0
    return moved


class TimeLeft:
    def __init__(self, limit, used=0, began=None, now=None, moved=None):
        import time
        self.limit = limit
        self.used = used
        self.now = now or time.monotonic
        self.began = self.now() if began is None else began
        self.stepped = moved is not None
        self.moved = moved or (lambda: 0)

    def left(self):
        return self.limit - KEPT_BACK - self.used - (self.now() - self.began) - self.moved()


_time_left = None


def _clock():
    global _time_left
    if _time_left is None:
        _time_left = TimeLeft(HOOK_LIMIT_UNSET, moved=_clock_file_moves())
    return _time_left


def _stop_group(p):
    import signal
    import subprocess
    try:
        os.killpg(p.pid, signal.SIGKILL)
    except OSError:
        pass
    try:
        p.stdout.close()
    except OSError:
        pass
    try:
        p.wait(timeout=1)
    except subprocess.TimeoutExpired:
        pass


class _ToldToEnd(BaseException):
    pass


def _git_reads(asks):
    import selectors
    import signal
    import subprocess
    clock = _clock()
    kept = [None] * len(asks)
    running = {}
    watch = selectors.DefaultSelector()
    told = []
    deferring = [True]
    was = {}

    def ended(signum, _frame):
        told.append(signum)
        for held in was:
            signal.signal(held, signal.SIG_IGN)
        if not deferring[0]:
            raise _ToldToEnd()
    try:
        if clock.left() <= 0:
            raise Late(LATE_UNASKED % (clock.limit, " and ".join(what for _args, _cwd, what in asks)))
        for name in ENDS_THE_HOOK:
            try:
                if signal.getsignal(getattr(signal, name)) != signal.SIG_IGN:
                    was[getattr(signal, name)] = signal.signal(getattr(signal, name), ended)
            except ValueError:
                pass
        for n, (args, cwd, _what) in enumerate(asks):
            try:
                p = subprocess.Popen(["git"] + args, cwd=cwd, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE,
                                     stderr=subprocess.DEVNULL, start_new_session=True)
            except (OSError, ValueError, subprocess.SubprocessError):
                continue
            running[n] = [p, [], True]
            watch.register(p.stdout, selectors.EVENT_READ, n)
        deferring[0] = False
        if told:
            raise _ToldToEnd()
        while running:
            left = clock.left()
            if left <= 0:
                raise Late(LATE % (" and ".join(asks[n][2] for n in sorted(running)), clock.limit))
            writing = any(still for _p, _chunks, still in running.values())
            if writing:
                for key, _events in watch.select(min(left, STEPPED_CLOCK_LOOK) if clock.stepped else left):
                    chunk = os.read(key.fileobj.fileno(), 65536)
                    if chunk:
                        running[key.data][1].append(chunk)
                    else:
                        watch.unregister(key.fileobj)
                        running[key.data][2] = False
            for n in [n for n, (_p, _chunks, still) in running.items() if not still]:
                p, chunks, _still = running[n]
                try:
                    code = p.wait(timeout=0 if writing else min(left, STEPPED_CLOCK_LOOK))
                except subprocess.TimeoutExpired:
                    continue
                p.stdout.close()
                kept[n] = subprocess.CompletedProcess(p.args, code, b"".join(chunks), None)
                del running[n]
    except _ToldToEnd:
        pass
    finally:
        deferring[0] = True
        for p, _chunks, _still in running.values():
            _stop_group(p)
        watch.close()
        for held, handler in was.items():
            signal.signal(held, signal.SIG_DFL if handler is None or told else handler)
        if told:
            os.kill(os.getpid(), told[0])
    return kept


def _git(args, cwd=None, what="the text of a git config file"):
    return _git_reads([(args, cwd, what)])[0]


def _real(path, base):
    path = os.path.expanduser(path)
    if not os.path.isabs(path):
        path = os.path.join(base, path)
    return os.path.realpath(path)


def _config_files(dirs):
    """(files, unlisted): every file git reads config from for a command run in any of `dirs` (what git
    lists with its includes followed, every file an include names whether it exists yet or not, the
    repository's own config and config.worktree, a worktree's and its common directory's, and the
    global ones), and the folders whose config git could not list. Those folders' includes are
    unknown, so a caller refuses rather than judge against a list missing them (claude-config#2160)."""
    files = set()
    unlisted = []
    home = os.path.expanduser("~")
    files.add(_real(".gitconfig", home))
    xdg = os.environ.get("XDG_CONFIG_HOME") or os.path.join(home, ".config")
    files.add(_real(os.path.join("git", "config"), xdg))
    for name in ("GIT_CONFIG_GLOBAL", "GIT_CONFIG_SYSTEM", "GIT_CONFIG"):
        if os.environ.get(name):
            files.add(_real(os.environ[name], os.getcwd()))
    for d in dirs:
        if not d or not os.path.isdir(d):
            continue
        p, placed = _git_reads([
            (["config", "--list", "--show-origin", "--includes", "-z"], d, "the config of %s" % d),
            (["rev-parse", "--path-format=absolute", "--git-dir", "--git-common-dir"], d,
             "where the repository of %s is" % d)])
        if p is not None and p.returncode == 0:
            parts = p.stdout.decode("utf-8", "replace").split("\0")
            for origin, entry in zip(parts[::2], parts[1::2]):
                if not origin.startswith("file:"):
                    continue
                src = _real(origin[len("file:"):], d)
                files.add(src)
                key, _, value = entry.partition("\n")
                if _moves_hooks(key) and key.lower() != HOOKS_KEY and value:
                    files.add(_real(value, os.path.dirname(src)))
        else:
            unlisted.append(d)
        p = placed
        if p is not None and p.returncode == 0:
            for g in p.stdout.decode("utf-8", "replace").splitlines():
                if g:
                    files.add(_real(os.path.join(g, "config"), d))
                    files.add(_real(os.path.join(g, "config.worktree"), d))
    return files, unlisted


def _unlisted_refusal(unlisted):
    """The refusal when git could not list the config of the folders in `unlisted` (claude-config#2160)."""
    return ("git could not list the config of %s, so the files its includes name are unknown and the gate "
            "cannot tell whether this writes one, which can change where git reads the hooks from "
            "(claude-config#2160)." % ", ".join(unlisted))


def _looks_like_git_config(target):
    """A config or config.worktree in a git directory (its folder holds HEAD), of any repository, or a
    .gitconfig anywhere: read whether or not the session's own repository is the one it belongs to."""
    base = os.path.basename(target)
    if base == ".gitconfig":
        return True
    return base in ("config", "config.worktree") and os.path.isfile(os.path.join(os.path.dirname(target), "HEAD"))


def _hooks_entries(text):
    """The entries of a config file's text that move where git reads the hooks from, in order, as git
    reads the file on its own (its includes are files of their own), or None when git cannot read
    the text. Raises ValueError when git cannot run at all, so the gate judges the edit unread."""
    import tempfile
    fd, tmp = tempfile.mkstemp(prefix="agent-overrides-config.")
    try:
        with os.fdopen(fd, "w", encoding="utf-8", errors="surrogateescape") as f:
            f.write(text)
        p = _git(["config", "--file", tmp, "--list", "-z"])
    finally:
        try:
            os.unlink(tmp)
        except OSError:
            pass
    if p is None:
        raise ValueError("git could not run to read the config file's text")
    if p.returncode != 0:
        return None
    out = []
    for entry in p.stdout.decode("utf-8", "replace").split("\0"):
        key, _, value = entry.partition("\n")
        if key and _moves_hooks(key):
            out.append((key, value))
    return out


def _apply_edit(text, old, new, replace_all):
    if old == "":
        return new if text == "" else text
    if old not in text:
        return text
    return text.replace(old, new) if replace_all else text.replace(old, new, 1)


def config_edit(payload):
    """The refusal for an Edit, Write or MultiEdit (a hook payload) that changes where git reads the
    hooks from in a git config file, or None (claude-config#2140)."""
    tool = payload.get("tool_name")
    ti = payload.get("tool_input")
    if tool not in EDIT_TOOLS:
        return None
    if not isinstance(ti, dict) or not isinstance(ti.get("file_path"), str):
        raise ValueError("the %s call carries no file_path to read" % tool)
    cwd = payload.get("cwd") if isinstance(payload.get("cwd"), str) else os.getcwd()
    target = _real(ti["file_path"], cwd)
    near = os.path.dirname(target)
    while near and not os.path.isdir(near) and os.path.dirname(near) != near:
        near = os.path.dirname(near)
    if not _looks_like_git_config(target):
        files, unlisted = _config_files([cwd, near])
        if unlisted:
            return "%s of %s: %s" % (tool, ti["file_path"], _unlisted_refusal(unlisted))
        if target not in files:
            return None
    try:
        with open(target, encoding="utf-8", errors="surrogateescape") as f:
            old = f.read()
    except FileNotFoundError:
        old = ""
    if tool == "Write":
        new = ti.get("content")
        if not isinstance(new, str):
            raise ValueError("the Write call carries no content to read")
    elif tool == "Edit":
        o, n = ti.get("old_string"), ti.get("new_string")
        if not isinstance(o, str) or not isinstance(n, str):
            raise ValueError("the Edit call carries no old_string and new_string to read")
        new = _apply_edit(old, o, n, bool(ti.get("replace_all")))
    else:
        edits = ti.get("edits")
        if not isinstance(edits, list):
            raise ValueError("the MultiEdit call carries no edits to read")
        new = old
        for e in edits:
            if not isinstance(e, dict) or not isinstance(e.get("old_string"), str) or not isinstance(e.get("new_string"), str):
                raise ValueError("a MultiEdit edit carries no old_string and new_string to read")
            new = _apply_edit(new, e["old_string"], e["new_string"], bool(e.get("replace_all")))
    if old == new:
        return None
    before, after = _hooks_entries(old), _hooks_entries(new)
    if before is None or after is None:
        # Two texts git cannot read are not two equal readings: the gate cannot tell what either
        # sets, so an edit of one is refused rather than compared (the lessons review at 8f5e458).
        return ("%s of %s is an edit of a git config file whose text git cannot read, %s the edit, so "
                "the gate cannot tell whether it changes where git reads the hooks from "
                "(claude-config#2140).\n%s" % (tool, ti["file_path"], "before" if before is None else "after",
                                               HOOKS_LOCATION_ADVICE))
    if before == after:
        return None
    return ("%s of %s changes where git reads the hooks from, its hooks location or a config include "
            "(claude-config#2140).\n%s" % (tool, ti["file_path"], HOOKS_LOCATION_ADVICE))


def _names_git_config(path):
    """Whether `path` (absolute, resolved) is a git config file by its shape alone: a .gitconfig or a
    system gitconfig, a config or config.worktree anywhere inside a .git folder (a worktree's and a
    submodule's included), the XDG git/config, or one in a bare repository's folder."""
    base = os.path.basename(path)
    if base in (".gitconfig", "gitconfig"):
        return True
    parent = os.path.dirname(path)
    if base in ("config", "config.worktree") and ".git" in parent.split(os.sep):
        return True
    # The XDG git/config, matched as a path suffix after a separator so a folder that only ends in
    # git is not one (the word position scan refuses comparing a word with the name git).
    if path.endswith(os.sep + os.path.join("git", "config")):
        return True
    return _looks_like_git_config(path)


def _path_words(words):
    """Every word of one command that may name a file: each word, a redirect's target glued to its
    operator or to the word before it (`x>.git/config`), and the value after an = (of=, --output=)."""
    out = []
    for w in words:
        if not w:
            continue
        out.append(w)
        if "<" in w or ">" in w:
            out.append(re.split(r"[<>&|]+", w)[-1])
        if "=" in w:
            out.append(w.rsplit("=", 1)[1])
    return [w for w in out if w]


_REDIRECT_OPERATOR = re.compile(r"^[0-9&]*[<>][<>&|]*$")


def _git_written_words(words):
    """The words of one git command that name a file the command's output lands in, which the skip
    reading never judges (the lessons review of #2170): every redirect target, standing alone after
    its operator (`> .git/config`, `1> x`) or glued to it (`log>.git/config`), and the file
    --output names (git diff, log, show and format-patch write their output there)."""
    out = []
    for i, w in enumerate(words):
        if _REDIRECT_OPERATOR.match(w):
            if i + 1 < len(words):
                out.append(words[i + 1])
        elif "<" in w or ">" in w:
            out.append(re.split(r"[<>&|]+", w)[-1])
        if w == "--output" and i + 1 < len(words):
            out.append(words[i + 1])
        elif w.startswith("--output="):
            out.append(w.split("=", 1)[1])
    return [w for w in out if w]


def config_commands(payload):
    """The refusal for a Bash call (a hook payload) whose commands, other than git's own, name a git
    config file, or None (claude-config#2160). What a shell command does to a file it names (a
    redirect, cp, tee, sed -i, a script) cannot be read before it runs, so naming one is refused
    outright, a read included; git config's own read forms read it, and git's commands are judged by
    the skip reading instead, apart from the files their output is sent into, a redirect's target or
    an --output, which are judged here like any other command's. The files are the shapes above and
    every file git reads config from in the folders the commands run in, include targets among
    them."""
    ti = payload.get("tool_input")
    if not isinstance(ti, dict) or not isinstance(ti.get("command"), str):
        raise ValueError("the Bash call carries no command to read")
    cwd = payload.get("cwd") if isinstance(payload.get("cwd"), str) else os.getcwd()
    try:
        records = sw._records(ti["command"], cwd, 0)[0]
    except Exception as e:
        raise ValueError("the command could not be read: %s" % e)
    named = []
    for d, text, _wrap, rest, _assigns, _field, _depth in records:
        words = sw.command_words(rest)
        if not words:
            continue
        is_git = sw.git_read(words) is not None
        if is_git:
            # git's own reading of its arguments is the skip reading's; only what the shell or
            # --output writes its output into is judged here (the lessons review of #2170).
            targets = _git_written_words(words)
            if not targets:
                continue
        else:
            targets = _path_words(words)
        named.append((d if isinstance(d, str) and d else cwd, text, words, targets, is_git))
    if not named:
        return None
    files, unlisted = _config_files(list(dict.fromkeys([cwd] + [n[0] for n in named])))
    for d, text, words, targets, is_git in named:
        if unlisted and len(words) > 1:
            return "%s: %s" % (_unlisted_refusal(unlisted), text.strip())
        for w in targets:
            p = _real(w, d)
            if _names_git_config(p) or p in files:
                return ("%s, which the gate cannot tell it does not write, and a write can change where "
                        "git reads the hooks from "
                        "(claude-config#2160): %s\nRead config with git config's own read forms (--get, "
                        "--list) instead, and never write a git config file.\n%s"
                        % ("a git command sends its output into a git config file" if is_git
                           else "a command that is not git names a git config file",
                           text.strip(), HOOKS_LOCATION_ADVICE))
    return None


def main(argv):
    mode = argv[1] if len(argv) > 1 else ""
    data = io.TextIOWrapper(sys.stdin.buffer, encoding="utf-8", errors="replace").read()
    if mode == "skips":
        found = skips(data)
        for f in found:
            print(f)
        if not found and untold(data):
            sys.stderr.write(UNTOLD + "\n")
            return UNTOLD_EXIT
        # Not 1: Python exits 1 on an uncaught exception, and a crash must never read as clean (#1869).
        return 0 if found else 10
    if mode == "hooks-location-advice":
        advice = hooks_location_advice(data)
        if advice:
            print(advice)
        # Not 1, for the same reason as skips (#1869).
        return 0 if advice else 10
    if mode in ("config-edit", "config-commands"):
        try:
            d = json.loads(data)
        except ValueError:
            sys.stderr.write("the hook payload is not JSON\n")
            return 2
        if not isinstance(d, dict):
            sys.stderr.write("the hook payload is not an object\n")
            return 2
        try:
            refusal = config_edit(d) if mode == "config-edit" else config_commands(d)
        except ValueError as e:
            sys.stderr.write("%s\n" % e)
            return 2
        except Late as e:
            print(e)
            return LATE_EXIT
        if refusal:
            print(refusal)
        # Not 1: a crash must never read as an edit that moves nothing (#1869).
        return 0 if refusal else 10
    if mode == "stdin-device":
        found = stdin_device_reads(data)
        for f in found:
            print(f)
        # Not 1: Python exits 1 on an uncaught exception, and a crash must never read as clean (#1869).
        return 0 if found else 10
    if mode == "stdin-device-refusal" and len(argv) > 2 and argv[2]:
        found = stdin_device_reads(data)
        if not found:
            # Not 1, for the same reason: both callers read any code but 0 and 10 as unread (#1869).
            return 10
        print(stdin_device_refusal(argv[2], found))
        return 0
    if mode == "rewrite-refusal" and len(argv) > 2 and argv[2]:
        found = rewrites(data)
        if not found and untold(data):
            sys.stderr.write(UNTOLD + "\n")
            return UNTOLD_EXIT
        if not found:
            # Not 1: Python exits 1 on an uncaught exception, and a crash must never read as clean.
            return 10
        print(rewrite_refusal(argv[2], found))
        return 0
    if mode == "environment-refusal" and len(argv) > 2 and argv[2]:
        unread = []
        found = environment_prints(data, unread=unread)
        if not found and (unread or untold(data)):
            sys.stderr.write(UNTOLD + "\n")
            return UNTOLD_EXIT
        if not found:
            # Not 1: Python exits 1 on an uncaught exception, and a crash must never read as clean.
            return 10
        print(environment_refusal(argv[2], found))
        return 0
    if mode == "runs-script" and len(argv) > 2:
        return 0 if runs_script(data, argv[2]) else 10
    if mode == "check-report" and len(argv) > 2:
        try:
            lines = check_report(data, argv[2])
        except OSError as e:
            sys.stderr.write("cannot read %s: %s\n" % (argv[2], e.strerror or e))
            return 2
        for line in lines:
            print(line)
        return 0 if lines else 10
    sys.stderr.write("usage: agent-overrides.py skips | hooks-location-advice | config-edit | config-commands | stdin-device | stdin-device-refusal <agent> | rewrite-refusal <agent> | environment-refusal <agent> | runs-script <name> | check-report <transcript>  (input on stdin)\n")
    return 64


def _asked(mode, data, *more):
    import traceback
    said, failed = io.StringIO(), io.StringIO()
    was = sys.stdin, sys.stdout, sys.stderr
    sys.stdin, sys.stdout, sys.stderr = io.TextIOWrapper(io.BytesIO(data)), said, failed
    try:
        try:
            code = main(["agent-overrides.py", mode] + list(more))
        except Exception:
            traceback.print_exc()
            code = 1
    finally:
        sys.stdin, sys.stdout, sys.stderr = was
    written = was[1].encoding or "utf-8"
    return code, said.getvalue().encode(written, "replace"), failed.getvalue().encode(written, "backslashreplace")


def _gate_reads(shell, gate, command):
    import subprocess
    left = _clock().left()
    if left <= 0:
        return None
    try:
        p = subprocess.run([shell, gate, "reads"], input=command, stdout=subprocess.PIPE,
                           stderr=subprocess.DEVNULL, timeout=left)
    except (OSError, ValueError, subprocess.SubprocessError):
        return None
    said = re.fullmatch(rb"device (0|10)\nskips (0|10)\nbytes ([0-9]+)\n", p.stdout)
    if p.returncode != 0 or not said or int(said.group(3)) != len(command):
        return None
    return tuple(name for name, code in (("device", said.group(1)), ("skips", said.group(2))) if code == b"0")


def no_verify_answers(payload, head, hooks_dir, hook, used, began, shell):
    global _time_left
    _time_left = TimeLeft(hook_limit(os.path.dirname(hooks_dir), hook), used=used, began=began,
                          moved=_clock_file_moves())
    agent, _, rest = head.partition(b"\x1f")
    tool, _, command = rest.partition(b"\x1f")
    told = []

    def ask(name, mode, data, *more, failures=True):
        code, said, failed = _asked(mode, data, *more)
        told.append((name, code, ((failed if failures else b"") + said).replace(b"\0", b"").rstrip(b"\n")))
        return code
    if tool in (b"Edit", b"Write", b"MultiEdit"):
        ask("edit", "config-edit", payload)
    elif tool != b"NotebookEdit":
        read = _gate_reads(shell, os.path.join(hooks_dir, hook), command)

        def unread(name):
            if read is None or name in read:
                return False
            told.append((name, 10, b""))
            return True
        if not unread("device") and ask("device", "stdin-device-refusal", command, os.fsdecode(agent) or "(no id given)") != 10:
            return told
        if tool == b"Bash" and ask("named", "config-commands", payload) != 10:
            return told
        if not unread("skips") and ask("skips", "skips", command) == 0:
            ask("advice", "hooks-location-advice", command, failures=False)
    return told


if __name__ == "__main__":
    sys.stdout.reconfigure(errors="replace")
    sys.exit(main(sys.argv))
