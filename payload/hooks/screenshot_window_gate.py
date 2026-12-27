"""The judge for check-screenshot-window.sh (claude-config#2908): does a Bash command run screencapture
on anything wider than one window named by its id?

Reads the hook payload on stdin. Exits 0 to pass, 3 to refuse (printing what the capture would take),
6 to refuse a command holding a line the shared reader cannot vouch for (printing which line, why,
and how to write it), and 4 when the command could not be read word by word (printing why), for the
wrapper's crude reading to decide.

The command is read twice (claude-config#3472). First as it always was, and what that reading finds
is refused in the words it always was. Then as the reader gives it to a caller that asks which
lines it is unsure of (lib/unsure-reading.py): a # every shell reads inside a word no longer hides
the rest of its line, and a line the reader names (a # it cannot tell from a comment, a heredoc it
cannot find the end of, an operator a backslash and a line break split) is one this judge could
not check, so the command is refused saying so. Refusing by either reading means asking never
refuses less than not asking did. When the second reading cannot be made at all (the door or the
library behind it missing, a reader that cannot be asked), that is exit 4.

Reading a script asks the reader the same questions of the same text many times over: which word
comes first, where a cd goes, what stands behind a command's settings and runners (KEPT). This
process works each answer out once for each text and gives it again from memory, over both
readings (claude-config#5658). Each answer depends on the text alone, never on a file or on which
reading is being made, and nothing is kept once this process ends.

Every command the line runs is read by lib/shell-words.py, the reading every gate shares: after a cd,
in a chain, a pipe, a subshell or a substitution, behind assignments, redirections and the runners it
passes over (env, sudo, command, exec, nohup, timeout, time, rtk proxy, xargs), inside bash -c, zsh
-c and eval, and in a script file the command runs. The name is compared without its folder and in
any case, since the Mac's file system finds /usr/sbin/screencapture as ScreenCapture too.

The options are read as screencapture's getopt reads them (its manual page, macOS 26): letters may be
clustered, a letter taking a value takes the rest of its word or the next word, and reading stops at
-- or at the first word that is not an option, so a -l after the file name is a file name.
"""
import functools
import importlib.util
import json
import os
import sys

# Loading lib/shell-words.py must leave no bytecode beside it in lib/ (claude-config#2080).
sys.dont_write_bytecode = True
HOOKS = os.path.dirname(os.path.abspath(__file__))

NAME = "screencapture"
# The letters that take a value (screencapture's manual page).
VALUED = set("BDGJRTVlt")
# The letters that capture more than the one window -l names, or wait for a person's click, or both,
# so they are refused even beside -l. What each does, in the words of the refusal.
WIDER = {
    "R": "a rectangle of the screen (-R), which holds whatever is on screen there",
    "S": "the screen instead of the window (-S)",
    "D": "a whole display (-D)",
    "p": "whatever the screenshot settings say (-p), which ignores the file and the window",
    "v": "a video of the screen (-v)",
    "V": "a video of the screen (-V)",
    "i": "an interactive selection (-i), which waits for a click from a person who may not be there and can take any part of the screen",
    "s": "an interactive selection (-s), which waits for a click from a person who may not be there and can take any part of the screen",
    "w": "an interactive window selection (-w), which waits for a click from a person who may not be there and takes whichever window is clicked",
    "W": "an interactive selection (-W), which waits for a click from a person who may not be there and can take any part of the screen",
    "J": "an interactive selection (-J), which waits for a click from a person who may not be there and can take any part of the screen",
    "U": "an interactive selection (-U), which waits for a click from a person who may not be there and can take any part of the screen",
    "u": "the screenshot window (-u), which ignores the file and waits for a person",
}


def say(text, code):
    sys.stdout.buffer.write(text.encode("utf-8", "replace"))
    sys.exit(code)


def raise_level():
    """Run this process above the level every suite and session runs at (lib/gate-qos.py), so a busy Mac
    answers it first. Whatever stops that, the command is judged all the same, at the level it has."""
    try:
        spec = importlib.util.spec_from_file_location("gate_qos", os.path.join(HOOKS, "lib", "gate-qos.py"))
        gate_qos = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(gate_qos)
        gate_qos.raise_qos()
    except Exception:
        pass


if __name__ == "__main__":
    raise_level()

try:
    _spec = importlib.util.spec_from_file_location("shell_words", os.path.join(HOOKS, "lib", "shell-words.py"))
    sw = importlib.util.module_from_spec(_spec)
    _spec.loader.exec_module(sw)
except Exception:
    say(os.path.join(HOOKS, "lib", "shell-words.py") + ", the reader of the command, could not be loaded"
        " (reinstall the hooks with claude-sync pull)", 4)


KEPT = ("first_word", "cd_target", "_command_rest")
KEPT_AT_MOST = 8192
KEPT_TEXT_AT_MOST = 1024


def answered_once(ask):
    """ask(), its answer for each text up to KEPT_TEXT_AT_MOST characters worked out once."""
    kept = functools.lru_cache(maxsize=KEPT_AT_MOST)(ask)

    def answer(text, *more):
        return kept(text, *more) if len(text) <= KEPT_TEXT_AT_MOST else ask(text, *more)

    return answer


def command_rest_answered_once(command_rest):
    """command_rest(text, passed, ...), which also adds each runner it passes over to the list passed."""
    def with_runners(text, *more):
        runners = []
        return command_rest(text, runners, *more), tuple(runners)

    answer = answered_once(with_runners)

    def asked(text, passed, *more):
        got, runners = answer(text, *more)
        if passed is not None:
            passed.extend(runners)
        return got

    return asked


def keep_answers(reader):
    for name in KEPT:
        ask = getattr(reader, name, None)
        if ask is not None:
            setattr(reader, name, (command_rest_answered_once if name == "_command_rest" else answered_once)(ask))


keep_answers(sw)


def options(args):
    """The (letter, value) pairs screencapture reads from its arguments, value None when a letter that
    takes one has none. A redirection is the shell's and is passed over with its target."""
    out, k = [], 0
    while k < len(args):
        w = args[k]
        m = sw.REDIRECT_WORD.match(w)
        if m:
            k += 1 if m.group(1) else 2
            continue
        if w == "--" or not w.startswith("-") or w == "-":
            break
        if w.startswith("--"):
            # No long options exist; read as no evidence of a window, and stop.
            break
        letters = w[1:]
        for j, ch in enumerate(letters):
            if ch in VALUED:
                value = letters[j + 1:]
                if not value:
                    k += 1
                    value = args[k] if k < len(args) else None
                out.append((ch, value))
                break
            out.append((ch, ""))
        k += 1
    return out


def verdict(args, through_xargs):
    """What a screencapture with these written arguments would take beyond one window, else None."""
    if not args:
        if through_xargs:
            return "with words xargs adds that nobody wrote, so what it captures cannot be told"
        return None  # with no arguments it prints its usage and captures nothing
    if args in (["-h"], ["--help"]):
        return None
    flags = options(args)
    for ch, _ in flags:
        if ch in WIDER:
            return "and would capture " + WIDER[ch]
    windows = [v for ch, v in flags if ch == "l"]
    if not windows:
        return "with no -l naming one window, so it captures the whole screen"
    if any(not v for v in windows):
        return "with -l but no window id after it"
    return None


def refusal(records):
    """What the first screencapture of a reading would take beyond one window, else None."""
    for _, text, _, _, _ in records:
        passed = []
        rest, _ = sw.command_rest(text, passed)
        words = sw.command_words(rest)
        if not words or words[0].split("/")[-1].lower() != NAME:
            continue
        why = verdict(words[1:], any(name == "xargs" for name, _ in passed))
        if why:
            return why
    return None


def unsure_door():
    """(lib/unsure-reading.py, None), or (None, why it could not be loaded)."""
    path = os.path.join(HOOKS, "lib", "unsure-reading.py")
    try:
        spec = importlib.util.spec_from_file_location("unsure_reading", path)
        door = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(door)
        return door, None
    except Exception:
        return None, (path + ", through which the reader is asked which lines it is unsure of, could not be "
                      "loaded (reinstall the hooks with claude-sync pull)")


def main():
    raw = sys.stdin.buffer.read().decode("utf-8", "surrogateescape")
    try:
        data = json.loads(raw)
    except ValueError:
        say("it could not read the hook payload (it is not JSON)", 4)
    unread = "it could not read the hook payload as a call (JSON without the command as text where it belongs)"
    if not isinstance(data, dict):
        say(unread, 4)
    if data.get("tool_name") != "Bash":
        sys.exit(0)
    ti = data.get("tool_input")
    if ti is not None and not isinstance(ti, dict):
        say(unread, 4)
    command = (ti or {}).get("command")
    if command is not None and not isinstance(command, str):
        say(unread, 4)
    if not command:
        sys.exit(0)
    cwd = data.get("cwd") if isinstance(data.get("cwd"), str) else ""

    def read():
        return refusal(sw.every_command(command, cwd, []))

    # The reading this judge always made, refused in the words it always was.
    failed = False
    try:
        why = read()
    except Exception:
        why, failed = None, True
    if why:
        say(why, 3)
    # The reading the reader gives a caller that asks which lines it is unsure of (#3472).
    door, missing = unsure_door()
    got, fault = door.second(sw, read) if door else (None, missing)
    if fault is not None and door and door.named(fault):
        say(door.told(fault), 6)
    if got:
        say(got, 3)
    if failed:
        say(os.path.join(HOOKS, "lib", "shell-words.py") + " could not read the command", 4)
    if fault is not None:
        say(str(fault), 4)
    sys.exit(0)


if __name__ == "__main__":
    main()
