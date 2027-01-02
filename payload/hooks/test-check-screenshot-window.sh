#!/usr/bin/env bash
# Tests for check-screenshot-window.sh and its judge screenshot_window_gate.py (claude-config#2908): a
# Bash command that runs screencapture without naming one window by its id (-l) is refused before it
# runs, in every spelling that runs it, and one capturing a single window, or only mentioning the
# tool, is not.
#
# On 2026-11-13 a session checking one app's state ran a full screen `screencapture -x` while another
# app was in front, and that app's private content landed in the transcript.
#
# The hook never runs screencapture, and nothing here does either: each case hands the hook a
# PreToolUse payload and reads its exit code and what it said. No screenshot is ever taken.
set -uo pipefail

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
HOOK="$DIR/check-screenshot-window.sh"
WORKDIR="$(mktemp -d)"
trap 'rm -rf "$WORKDIR"' EXIT

pass=0; fail=0
ok(){ pass=$((pass + 1)); }
bad(){ fail=$((fail + 1)); echo "FAIL: $1"; }
check_eq(){ if [[ "$3" == "$2" ]]; then ok; else bad "$1 (expected '$2', got '$3')"; fi; }
check(){ if [[ "$3" == *"$2"* ]]; then ok; else bad "$1"; echo "  expected to contain: $2"; echo "  actual: ${3:0:1500}"; fi; }

command -v python3 >/dev/null 2>&1 || { echo "test-check-screenshot-window: python3 is not on PATH, so nothing was verified." >&2; exit 2; }

payload(){ # payload <command>
  python3 -c 'import json, sys; print(json.dumps({"tool_name": "Bash", "tool_input": {"command": sys.argv[1]}, "cwd": sys.argv[2]}))' "$1" "$WORKDIR"
}
judge(){ # judge <command> [hook]: sets out and rc
  out="$(payload "$1" | bash "${2:-$HOOK}" 2>&1)"; rc=$?
}
refused(){ # refused <name> <command>
  judge "$2"
  check_eq "#2908 refused: $1" "2" "$rc"
  check "#2908 and the refusal names the window form: $1" "screencapture -l <windowid>" "$out"
}
allowed(){ # allowed <name> <command>
  judge "$2"
  check_eq "#2908 allowed: $1" "0" "$rc"
  check_eq "#2908 and nothing is said: $1" "" "$out"
}

# 1. A capture of the whole screen is refused, in every spelling that runs screencapture.
refused "the bare form of the incident" "screencapture -x /tmp/shot.png"
refused "no options at all, only a file" "screencapture /tmp/shot.png"
refused "to the clipboard" "screencapture -c"
refused "one display" "screencapture -x -D 1 /tmp/shot.png"
refused "the main monitor" "screencapture -m /tmp/shot.png"
refused "by its full path" "/usr/sbin/screencapture -x /tmp/shot.png"
refused "in another case, which the file system still finds" "ScreenCapture -x /tmp/shot.png"
refused "after cd &&" "cd /tmp && screencapture -x shot.png"
refused "after a semicolon" "git status; screencapture -x /tmp/shot.png"
refused "after ||" "false || screencapture -x /tmp/shot.png"
# A pair of braces both shells expand makes the name in a command that holds it nowhere
# (claude-config#5178): they run the first of these as screencapture screencapture -x /tmp/shot.png.
refused "#5178 the name made by a pair of braces" "screen{capture,capture} -x /tmp/shot.png"
refused "#5178 control: the command that pair makes, typed plain" "screencapture screencapture -x /tmp/shot.png"
allowed "#5178 control: a pair that makes no capture" "ls src/{a,b}"
# The same calls where lib/brace-pair.sh is gone, and where it was cut short above its code and
# so defines nothing: the load line's stand in answers, and the gate decides as it does with the
# library. A copy that could not be made is removed, so its rows fail.
. "$DIR/lib/hooks-without.sh"
KEPT_HOOK="$HOOK"
for bp_how in gone cut; do
  hooks_without "$WORKDIR/bp-$bp_how" brace-pair.sh "$bp_how" || rm -rf "$WORKDIR/bp-$bp_how"
  HOOK="$WORKDIR/bp-$bp_how/check-screenshot-window.sh"
  refused "#5178 the name made by a pair of braces, with lib/brace-pair.sh $bp_how" "screen{capture,capture} -x /tmp/shot.png"
  allowed "#5178 control: a pair that makes no capture, with lib/brace-pair.sh $bp_how" "ls src/{a,b}"
done
HOOK="$KEPT_HOOK"
refused "in a pipe" "screencapture -c | cat"
refused "in a subshell" "(cd /tmp && screencapture -x shot.png)"
refused "in a command substitution" 'echo "$(screencapture -x /tmp/shot.png)"'
refused "inside if" "if true; then screencapture -x /tmp/shot.png; fi"
refused "on the second line" "$(printf 'echo start\nscreencapture -x /tmp/shot.png')"
refused "in a substitution in an unquoted heredoc body" $'cat <<EOF\n$(screencapture -x /tmp/shot.png)\nEOF'
refused "behind env" "env screencapture -x /tmp/shot.png"
refused "behind env with a setting and the full path" "env A=1 /usr/sbin/screencapture -x /tmp/shot.png"
refused "behind an inline assignment" "A=1 screencapture -x /tmp/shot.png"
refused "#5132 behind a subscripted setting" "A[1]=x screencapture shot.png"
refused "#5132 behind a closing word zsh runs a command after" "if true; { true } screencapture shot.png"
refused "#5132 behind a subscripted setting, asked twice in one command" "A[1]=x screencapture shot.png; A[1]=x screencapture shot.png"
refused "#5132 control: behind a subscripted setting in a command longer than the gate keeps answers for" "A[1]=x screencapture shot.png $(printf 'x%.0s' $(seq 1 1100))"
allowed "#5132 control: one window behind a subscripted setting" "A[1]=x screencapture -l 4242 /tmp/shot.png"
allowed "#5132 control: one window behind a closing word" "if true; { true } screencapture -l 4242 /tmp/shot.png"
refused "behind command" "command screencapture -x /tmp/shot.png"
refused "behind exec" "exec screencapture -x /tmp/shot.png"
refused "behind sudo" "sudo screencapture -x /tmp/shot.png"
refused "behind nohup" "nohup screencapture -x /tmp/shot.png"
refused "behind timeout" "timeout 5 screencapture -x /tmp/shot.png"
refused "behind time" "time screencapture -x /tmp/shot.png"
refused "behind rtk proxy" "rtk proxy screencapture -x /tmp/shot.png"
refused "behind a redirection" "2>/dev/null screencapture -x /tmp/shot.png"
refused "quoted" "'screencapture' -x /tmp/shot.png"
refused "inside bash -c" "bash -c 'screencapture -x /tmp/shot.png'"
refused "inside zsh -c" 'zsh -c "screencapture -x /tmp/shot.png"'
refused "inside eval" "eval 'screencapture -x /tmp/shot.png'"
refused "behind xargs, which adds words nobody wrote" "echo /tmp/shot.png | xargs screencapture"
refused "behind xargs with only a quiet flag" "echo /tmp/shot.png | xargs screencapture -x"
printf '#!/bin/bash\nscreencapture -x /tmp/shot.png\n' > "$WORKDIR/shot.sh"
refused "in a script file run by bash" "bash $WORKDIR/shot.sh"
refused "in a script file run by its path" "$WORKDIR/shot.sh"
printf '#!/bin/bash\nscreencapture -l 123 /tmp/w.png\n' > "$WORKDIR/window.sh"
allowed "a script file capturing one window" "bash $WORKDIR/window.sh"
printf '#!/bin/bash\necho hi\n' > "$WORKDIR/plain.sh"
allowed "a script file capturing nothing" "bash $WORKDIR/plain.sh"
# A compiled program is no script file (claude-config#3299). Its bytes were read as commands, so one
# whose bytes spell a capture was refused for noise. It is judged as any program this guard does not
# know: by its name. The fixture is a Mach-O header and a line of text, written here. A path with no
# shell's name or script ending in it is written from the folder (./), which is what sends a call on
# to the judge (SCRIPT_RUN in the hook).
printf '\317\372\355\376\014\000\000\001\000\000\000\000\nscreencapture -x /tmp/shot.png\n' > "$WORKDIR/tool"
allowed "#3299 a compiled program run by its path, whose bytes spell a capture" "./tool --front-window notes.txt"
allowed "#3299 and one handed to bash, which refuses to run it" "bash $WORKDIR/tool"
# The other direction: nothing a shell does run as commands may pass for looking like a program.
refused "#3299 a capture typed beside a compiled program" "$WORKDIR/tool && screencapture -x /tmp/shot.png"
cp "$WORKDIR/tool" "$WORKDIR/screencapture"
refused "#3299 a compiled program named screencapture, judged by its name" "$WORKDIR/screencapture -x /tmp/shot.png"
refused "#3299 a compiled program's lines run by zsh, which runs them" "zsh $WORKDIR/tool"
refused "#3299 and sourced, which runs them too" "source $WORKDIR/tool"
printf '#!/bin/bash\nscreencapture -x /tmp/shot.png\n\000\000\n' > "$WORKDIR/nul-later.sh"
refused "#3299 a script with a NUL after its first line, which still runs, by its path" "$WORKDIR/nul-later.sh"
refused "#3299 and run by bash" "bash $WORKDIR/nul-later.sh"
printf 'screencapture -x /tmp/shot.png # caf\351\n' > "$WORKDIR/latin1.sh"
refused "#3299 a script with bytes that are not UTF-8, which still runs" "$WORKDIR/latin1.sh"
printf '\177ELF;screencapture -x /tmp/shot.png\n' > "$WORKDIR/magic-no-nul"
refused "#3299 a file with the magic number and no NUL, which a shell runs as commands" "./magic-no-nul"
printf '\177ELF;screencapture -x /tmp/shot.png;\000\n' > "$WORKDIR/magic-break-nul"
refused "#3299 and one whose NUL comes after a word has ended, which ksh runs" "./magic-break-nul"
# A quote never closed leaves only the crude cut at every separator, which still holds the capture.
refused "after a quote never closed, read by the crude cut" "echo don't; screencapture -x /tmp/shot.png"

# 2. A window id that is not really there.
refused "-l with no id" "screencapture -l"
refused "-l last in a cluster with no id after it" "screencapture -xl"
refused "-l after the file, which screencapture reads as a file name" "screencapture /tmp/shot.png -l 123"
refused "-l after --, a file name" "screencapture -x -- -l 123"

# 3. Region, interactive, video and settings flags are refused even beside -l (the choice recorded in
# the hook's header): each captures more than the one window, or waits for a click from a person who
# may not be there, or both.
refused "a rectangle" "screencapture -R 0,0,400,300 /tmp/shot.png"
refused "a rectangle beside -l" "screencapture -l 123 -R 0,0,400,300 /tmp/shot.png"
refused "interactive" "screencapture -i /tmp/shot.png"
refused "interactive beside -l" "screencapture -l 123 -i /tmp/shot.png"
refused "interactive window selection" "screencapture -iw /tmp/shot.png"
refused "window selection only" "screencapture -w /tmp/shot.png"
refused "start in window selection" "screencapture -W /tmp/shot.png"
refused "mouse selection only" "screencapture -s /tmp/shot.png"
refused "an interactive style" "screencapture -J window /tmp/shot.png"
refused "the interactive toolbar" "screencapture -U /tmp/shot.png"
refused "the screenshot UI after" "screencapture -l 123 -u /tmp/shot.png"
refused "the screen instead of the window" "screencapture -l 123 -S /tmp/shot.png"
refused "a video of the screen" "screencapture -v /tmp/rec.mov"
refused "a timed video beside -l" "screencapture -l 123 -V 5 /tmp/rec.mov"
refused "the default settings, which ignore the file" "screencapture -l 123 -p"
refused "a display beside -l" "screencapture -l 123 -D 2 /tmp/shot.png"

# 4. One window by its id passes, in every spelling, and so does every mention.
allowed "one window by its id" "screencapture -l 12345 /tmp/w.png"
allowed "the id glued to -l" "screencapture -x -l12345 /tmp/w.png"
allowed "-l last in a cluster, its id the next word" "screencapture -xl 12345 /tmp/w.png"
allowed "-l inside a cluster with its id glued" "screencapture -xol12345 /tmp/w.png"
allowed "the id from a variable, by the full path" '/usr/sbin/screencapture -o -x -l "$WID" /tmp/w.png'
allowed "the id from a substitution" 'screencapture -l "$(cat /tmp/wid)" /tmp/w.png'
allowed "after cd, with a format and a delay" "cd /tmp && screencapture -l 5 -t jpg -T 1 w.jpg"
allowed "one window to the clipboard" "screencapture -c -l 5"
allowed "behind env" "env screencapture -l 5 /tmp/w.png"
allowed "inside bash -c" "bash -c 'screencapture -l 5 /tmp/w.png'"
allowed "behind xargs with the id written" "echo /tmp/w.png | xargs screencapture -l 5"
allowed "with a redirection between the options" "screencapture -x 2>/dev/null -l 5 /tmp/w.png"
allowed "with no arguments, which only prints its usage" "screencapture"
allowed "its help" "screencapture -h"
allowed "command -v finds it and runs nothing" "command -v screencapture"
allowed "a mention in echo" 'echo "screencapture -x /tmp/shot.png"'
allowed "a grep for it" "grep -n screencapture /tmp/notes.txt"
allowed "its manual" "man screencapture"
allowed "which" "which screencapture"
allowed "a commit message" "git commit -m 'refuse a bare screencapture -x'"
allowed "a quoted heredoc body, which is text" $'cat <<\'EOF\'\nscreencapture -x /tmp/shot.png\nEOF'
allowed "a command naming nothing of it" "ls -la"
allowed "a longer name" "screencapture-helper -x /tmp/shot.png"

# 5. Built is not wired (L3): registered to see every Bash call before it runs, blocking on failure.
. "$DIR/lib/settings-file.sh"
SETTINGS="$(hook_settings_file "$DIR/..")"
wired="$(python3 -c '
import json, sys
d = json.load(open(sys.argv[1]))
print(sum(1 for m in d["hooks"].get("PreToolUse", []) if m.get("matcher") == "Bash"
          for h in m["hooks"] if h.get("command", "").endswith("/hooks/check-screenshot-window.sh")
          and h.get("onFailure") == "block"))' "${SETTINGS:-/dev/null}")"
check_eq "#2908 registered once as a PreToolUse hook on Bash, blocking on failure" "1" "$wired"

# 6. With the reader missing the command cannot be read word by word, so a command putting
# screencapture at the start of a command is refused as not judged, naming what is missing.
LONE="$WORKDIR/lone"; mkdir -p "$LONE"
cp "$HOOK" "$DIR/screenshot_window_gate.py" "$LONE/"
judge "screencapture -x /tmp/shot.png" "$LONE/check-screenshot-window.sh"
check_eq "#2908 with lib/shell-words.py missing, a capture is refused" "2" "$rc"
check "#2908 and says it could not be read" "could not be read" "$out"
check "#2908 and names the missing file" "shell-words.py" "$out"
check "#2908 and still names the window form" "screencapture -l <windowid>" "$out"
judge "cd /tmp && /usr/sbin/screencapture -c" "$LONE/check-screenshot-window.sh"
check_eq "#2908 with the reader missing, a capture after cd by its path is refused" "2" "$rc"
judge "grep -n screencapture /tmp/notes.txt" "$LONE/check-screenshot-window.sh"
check_eq "#2908 control: with the reader missing, a grep for it passes in silence" "0|" "$rc|$out"
judge "ls -la" "$LONE/check-screenshot-window.sh"
check_eq "#2908 control: with the reader missing, a command naming nothing of it passes" "0|" "$rc|$out"

# The judge missing is the same.
NOJUDGE="$WORKDIR/nojudge"; mkdir -p "$NOJUDGE"
cp "$HOOK" "$NOJUDGE/"
cp -RL "$DIR/lib" "$NOJUDGE/lib"
judge "screencapture -x /tmp/shot.png" "$NOJUDGE/check-screenshot-window.sh"
check_eq "#2908 with the judge missing, a capture is refused" "2" "$rc"
check "#2908 and names the judge" "screenshot_window_gate.py" "$out"

# With no python3 at all the wrapper reads the text the same crude way.
NOPY="$WORKDIR/nopy"; mkdir -p "$NOPY"
p="$(command -v bash)" && ln -sf "$p" "$NOPY/bash"
nopy(){ out="$(payload "$1" | PATH="$NOPY" "$NOPY/bash" "$HOOK" 2>&1)"; rc=$?; }
nopy "screencapture -x /tmp/shot.png"
check_eq "#2908 with no python3, a capture is refused" "2" "$rc"
check "#2908 and says why it could not be read" "python3" "$out"
nopy "ls -la"
check_eq "#2908 control: with no python3, a command naming nothing of it passes in silence" "0|" "$rc|$out"

# A payload nothing can parse, naming screencapture at the start of the command, is refused.
out="$(printf '{"tool_name": "Bash", "tool_input": {"command": "screencapture -x /tmp/shot.png"' | bash "$HOOK" 2>&1)"; rc=$?
check_eq "#2908 a payload nothing can read, running screencapture, is refused" "2" "$rc"
check "#2908 and says it could not be read" "could not be read" "$out"

REPEATS="$WORKDIR/repeats.sh"
{
  printf '#!/bin/bash\nset -u\n'
  for n in 1 2 3 4 5 6 7 8 9 10 11 12; do
    cat <<'BLOCK'
if [ -n "${A:-}" ]; then
  A=1 env -u B git -C "$here" status 2>/dev/null | grep -c . || true
  ( cd /tmp && ls -la > "$out" 2>&1 )
  echo f.png | xargs screencapture -l 5
fi
say() { printf '%s\n' "$*" >&2; }
BLOCK
    printf 'say "step %s" && screencapture -l %s /tmp/w%s.png\n' "$n" "$n" "$n"
  done
} > "$REPEATS"
allowed "#5658 a script that repeats itself, capturing one window at a time" "bash $REPEATS"
{ cat "$REPEATS"; echo 'screencapture -x /tmp/shot.png'; } > "$WORKDIR/repeats-shot.sh"
refused "#5658 a full screen capture on the last line of a script that repeats itself" "bash $WORKDIR/repeats-shot.sh"
{ cat "$REPEATS"; echo 'echo f.png | xargs screencapture'; } > "$WORKDIR/repeats-xargs.sh"
refused "#5658 a capture handed to xargs on the last line of a script that repeats itself" "bash $WORKDIR/repeats-xargs.sh"
check "#5658 and it is still refused for the words xargs adds" "with words xargs adds that nobody wrote" "$out"
{ cat "$REPEATS"; echo 'bash '"$WORKDIR"'/shot.sh'; } > "$WORKDIR/repeats-inner.sh"
refused "#5658 a capture in a script that a script that repeats itself runs" "bash $WORKDIR/repeats-inner.sh"
{ cat "$REPEATS"; printf 'foo \\# screencapture -x /tmp/shot.png\n'; } > "$WORKDIR/repeats-hash.sh"
printf 'foo \\# screencapture -x /tmp/shot.png\n' > "$WORKDIR/hash.sh"
judge "bash $WORKDIR/hash.sh"; alone_rc="$rc"; alone_out="$out"
judge "bash $WORKDIR/repeats-hash.sh"
check_eq "#5658 a line the reader is unsure of is answered alike alone and after a script's repeats" "$alone_rc|$alone_out" "$rc|$out"

cat > "$WORKDIR/kept-answers.py" <<'PY'
import ast, collections, importlib.util, os, sys

sys.dont_write_bytecode = True
hooks, repeats = sys.argv[1:]
reader_file = os.path.join(hooks, "lib", "shell-words.py")


def load(name, path):
    spec = importlib.util.spec_from_file_location(name, path)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def row(name, wanted, got):
    print("ROW\t%s\t%s\t%s" % (name, wanted, got))


QUESTIONS = ("first_word", "cd_target", "_command_rest")
judge = load("judge", os.path.join(hooks, "screenshot_window_gate.py"))
command = "bash " + repeats


def worked_out(run):
    asked = collections.Counter()

    def watch(frame, event, _):
        code = frame.f_code
        if event == "call" and code.co_name in QUESTIONS and code.co_filename == reader_file:
            told = tuple(repr(frame.f_locals[v]) for v in code.co_varnames[:code.co_argcount] if v != "passed")
            asked[(code.co_name,) + told] += 1

    sys.setprofile(watch)
    try:
        run()
    finally:
        sys.setprofile(None)
    return asked


def both_readings():
    def read():
        return judge.refusal(judge.sw.every_command(command, "/tmp", []))

    read()
    judge.unsure_door()[0].second(judge.sw, read)


asked = worked_out(both_readings)
for name in QUESTIONS:
    texts = [n for key, n in asked.items() if key[0] == name]
    row("#5658 control: the script asks %s of some text" % name, "True", bool(texts))
    row("#5658 over both readings %s is worked out once for each text" % name, len(texts), sum(texts))

plain = load("plain", reader_file)
scripts = [repeats] + [os.path.join(hooks, "lib", name) for name in ("brace-pair.sh", "run-with-limit.sh", "pid-lock.sh")]
for script in scripts:
    line = "cd /tmp && bash %s one two" % script
    for turn in ("first", "second"):
        got = judge.sw.every_command(line, "/tmp", [])
        row("#5658 every command of %s is found, %s asking" % (os.path.basename(script), turn), "True",
            len(got) > 20 and got == plain.every_command(line, "/tmp", []))

for name in ("first_word", "cd_target", "command_rest"):
    for text in ("cd /tmp", "A=1 env -u B git push", "echo f | cat", "then sudo xargs -n 1 screencapture", "'open", ""):
        answers = {repr(getattr(judge.sw, name)(text)) for _ in range(3)}
        row("#5658 %s answers %r as the reader does" % (name, text), {repr(getattr(plain, name)(text))}, answers)
for turn in ("first", "second"):
    passed, told = [], []
    judge.sw.command_rest("sudo xargs -n 1 screencapture", passed)
    plain.command_rest("sudo xargs -n 1 screencapture", told)
    row("#5658 the runners passed over are named, %s asking" % turn, told, passed)

long_text = "echo " + "word " * 4000
again = worked_out(lambda: [judge.sw.first_word(long_text) for _ in range(2)])
row("#5658 a very long text is never kept, so it is worked out each time it is asked", 2, sum(again.values()))

tree = ast.parse(open(reader_file, encoding="utf-8").read())
made = {node.name: node for node in tree.body if isinstance(node, (ast.FunctionDef, ast.ClassDef))}
rebound = {name for node in ast.walk(tree) if isinstance(node, ast.Global) for name in node.names}
OUTSIDE = rebound | {"open", "os", "commands", "_commands_read", "_records", "script_text", "_READING_AGAIN"}


def reached(name):
    seen, waiting = set(), [name]
    while waiting:
        at = waiting.pop()
        if at in seen:
            continue
        seen.add(at)
        waiting.extend(n.id for n in ast.walk(made[at]) if isinstance(n, ast.Name) and n.id in made)
    return {n.id for at in seen for n in ast.walk(made[at]) if isinstance(n, ast.Name)}


kept = getattr(judge, "KEPT", ())
row("#5658 the questions whose answers are kept", sorted(QUESTIONS), sorted(kept))
row("#5658 control: a question that reads files or cuts commands is told apart", "True",
    bool(reached("script_text") & OUTSIDE) and bool(reached("quoting_off") & OUTSIDE))
for name in kept:
    row("#5658 %s is answered from its text alone, by no file and no reading in force" % name, [],
        sorted(reached(name) & OUTSIDE))
print("ROWS-DONE")
PY
kept_rows="$(python3 "$WORKDIR/kept-answers.py" "$DIR" "$REPEATS" 2>&1)"
check "#5658 the rows on kept answers ran to their end" "ROWS-DONE" "$kept_rows"
while IFS=$'\t' read -r mark name wanted got; do
  [[ "$mark" == ROW ]] && check_eq "$name" "$wanted" "$got"
done <<< "$kept_rows"

copy_of_the_guard() {
  mkdir -p "$1" && cp "$KEPT_HOOK" "$DIR/screenshot_window_gate.py" "$1/" && cp -RL "$DIR/lib" "$1/lib"
}
LEVEL="$WORKDIR/level"
copy_of_the_guard "$LEVEL"
cat >> "$LEVEL/lib/shell-words.py" <<'PY'


def _level_told(read):
    def every_command(*asked, **named):
        import ctypes
        c = ctypes.CDLL("/usr/lib/libSystem.B.dylib")
        c.pthread_threadid_np.argtypes = [ctypes.c_void_p, ctypes.POINTER(ctypes.c_uint64)]
        c.proc_pidinfo.argtypes = [ctypes.c_int, ctypes.c_int, ctypes.c_uint64, ctypes.c_void_p, ctypes.c_int]
        thread, info = ctypes.c_uint64(), (ctypes.c_int32 * 40)()
        c.pthread_threadid_np(None, ctypes.byref(thread))
        got = c.proc_pidinfo(os.getpid(), 15, thread.value, info, ctypes.sizeof(info))
        with open(os.environ["LEVEL_TOLD"], "a") as told:
            told.write("%d %d\n" % (info[10], info[11]) if got > 0 else "unread unread\n")
        return read(*asked, **named)
    return every_command


if sys.platform == "darwin":
    every_command = _level_told(every_command)
PY
if [ "$(uname -s)" = Darwin ]; then
  export LEVEL_TOLD="$WORKDIR/level-told"
  : > "$LEVEL_TOLD"
  judge "bash $WORKDIR/window.sh" "$LEVEL/check-screenshot-window.sh"
  check_eq "#5658 control: the copy that tells its level answers as the guard does" "0|" "$rc|$out"
  check_eq "#5658 control: both readings told the level they ran at" "2" "$(grep -c . "$LEVEL_TOLD")"
  unraised=0; clamped=0
  while read -r base ceiling; do
    case "$ceiling" in ''|*[!0-9]*) unraised=$((unraised + 1)); continue ;; esac
    [ "$ceiling" -le 31 ] && clamped=$((clamped + 1))
    [ "$base" -gt 31 ] || unraised=$((unraised + 1))
  done < "$LEVEL_TOLD"
  if [ "$clamped" -gt 0 ]; then
    echo "SUITE-PART-UNMEASURED whether the guard raises its level: this suite was started under a ceiling of 31 or below, which nothing inside a process can lift."
  else
    check_eq "#5658 the guard reads at a level above the one every other program runs at" "0" "$unraised"
  fi
else
  echo "SUITE-PART-UNMEASURED whether the guard raises its level: that is done on macOS alone, and this is $(uname -s)."
fi
for how in gone broken failing; do
  copy_of_the_guard "$WORKDIR/qos-$how"
  case "$how" in
    gone) rm "$WORKDIR/qos-$how/lib/gate-qos.py" ;;
    broken) printf 'def raise_qos(:\n' > "$WORKDIR/qos-$how/lib/gate-qos.py" ;;
    failing) printf 'def raise_qos():\n    raise OSError("no")\n' > "$WORKDIR/qos-$how/lib/gate-qos.py" ;;
  esac
  judge "bash $WORKDIR/shot.sh" "$WORKDIR/qos-$how/check-screenshot-window.sh"
  check_eq "#5658 with lib/gate-qos.py $how, a capture in a script is still refused" "2" "$rc"
  check "#5658 with lib/gate-qos.py $how, the refusal still says what the capture takes" "with no -l naming one window" "$out"
  judge "bash $WORKDIR/window.sh" "$WORKDIR/qos-$how/check-screenshot-window.sh"
  check_eq "#5658 with lib/gate-qos.py $how, a script capturing one window still passes in silence" "0|" "$rc|$out"
done

echo
echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[[ "$fail" -eq 0 ]]
