#!/usr/bin/env bash
# Tests for payload/hooks/lib/call-reading.py: one reading of a whole Bash call, and one table of
# what each program does with each word (claude-config#5081, phase 1), and the writes a call's
# words do not show, which payload-write-gate.sh reads from it (claude-config#5331).
#
# What this suite holds:
#   1. the reading: commands, words, quotes, redirections, and which command each heredoc is
#      handed to;
#   2. the table: which words of each program are read, written, text or code, and that an
#      option or a form it does not know makes the command unknown, never harmless;
#   3. the calls the gate is asked instead, and the forms that leave the call unread;
#   4. through the gate itself, over the commands of call-reading-fixtures/corpus.txt: no real
#      write the gate refuses today is let through by the reading, and the text forms it is built
#      for are;
#   5. the writes a call's words do not show (claude-config#5331): what added_writes, find_words
#      and diff_paths say of a call, and through the gate itself, that each such write into a
#      payload folder is refused and the same form anywhere else is let through;
#   6. a search told to run a program on each file it opens (claude-config#5556): what rg_words
#      says of a ripgrep search, and through the gate itself, that such a search of payload
#      files is refused, by rg --pre or by git grep -O, and a search that runs none is let through.
#
# Every file here is a stand in under a temporary folder. The watcher is a real process with a
# real command line, for the reason test-payload-write-gate.sh gives.
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$DIR/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

LIB="${CALL_READING:-$DIR/lib/call-reading.py}"
HOOK="$DIR/payload-write-gate.sh"
CORPUS="$DIR/call-reading-fixtures/corpus.txt"
pass=0
fail=0
not_run(){
  echo "test-payload-write-gate-call-reading: $1" >&2
  printf 'SUITE-NOT-RUN %s\n' "$1"
  printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
  exit 2
}
[ -f "$HOOK" ] || not_run "needs payload-write-gate.sh beside it"
[ -f "$CORPUS" ] || not_run "needs call-reading-fixtures/corpus.txt beside it"

FIX_MADE="$(mktemp -d "${TMPDIR:-/tmp}/call-reading.XXXXXXXX")" || not_run "mktemp -d made no folder to work in"
FIX="$(cd "$FIX_MADE" && pwd -P)" || not_run "cannot enter $FIX_MADE"
[ -n "$FIX" ] && [ -d "$FIX" ] || not_run "the work folder resolved to nothing"
trap 'rm -rf "$FIX"; [ -n "${WPID:-}" ] && kill "$WPID" 2>/dev/null; true' EXIT

mkdir -p "$FIX/dev/payload/hooks" "$FIX/dev/payload/skills/x" "$FIX/dev/tests" "$FIX/src/payload/hooks" \
  "$FIX/elsewhere" "$FIX/state"
: > "$FIX/dev/claude-sync"
: > "$FIX/src/claude-sync"
printf 'lessons\n' > "$FIX/dev/payload/LESSONS.md"
printf 'new\n' > "$FIX/dev/payload/hooks/x.sh"
printf 'skill\n' > "$FIX/dev/payload/skills/x/SKILL.md"
printf 'a\n' > "$FIX/dev/tests/a.sh"
printf 'here="$(cd "$(dirname "$0")/.." && pwd)"\necho x > "$here/payload/LESSONS.md"\n' > "$FIX/dev/tests/w.sh"
printf "import os\nhere = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))\nopen(os.path.join(here, 'payload', 'LESSONS.md'), 'w').write('x')\n" > "$FIX/dev/tests/w.py"
printf 'a\n' > "$FIX/elsewhere/a.txt"
printf 'echo a\n' > "$FIX/elsewhere/m.sh"
# Script files and diffs for section 5. Each script takes its own folder from its own path.
SELF='here="$(cd "$(dirname "$0")/.." && pwd)"'
printf '%s\nT="$(mktemp -d)"\necho x > "$here/tests/out.txt"\necho x > "$T/dev/payload/LESSONS.md"\necho x > "$1/payload/LESSONS.md"\n' "$SELF" > "$FIX/dev/tests/ok.sh"
printf 'DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"\nOUT="$DIR/../payload/hooks/x.sh"\nprintf x >> "$OUT"\n' > "$FIX/dev/tests/w2.sh"
printf 'top="$(git rev-parse --show-toplevel)"\nf() { echo x > "$top/payload/LESSONS.md"; }\nf\n' > "$FIX/dev/tests/w3.sh"
printf '%s\nhere=/somewhere/else\necho x > "$here/payload/LESSONS.md"\n' "$SELF" > "$FIX/dev/tests/twice.sh"
printf 'cd "$(dirname "$0")/.." || exit 1\necho x > payload/LESSONS.md\n' > "$FIX/dev/tests/w4.sh"
printf 'cd "$(dirname "$0")/.." || exit 1\necho x > tests/out.txt\n' > "$FIX/dev/tests/ok4.sh"
printf 'from pathlib import Path\nROOT = Path(__file__).resolve().parent.parent\n(ROOT / "payload" / "hooks" / "x.sh").write_text("x")\n' > "$FIX/dev/tests/w2.py"
printf 'import os, shutil\nhere = os.path.dirname(os.path.abspath(__file__))\nshutil.copyfile(os.path.join(here, "a.sh"), os.path.join(here, "..", "payload", "hooks", "y.sh"))\n' > "$FIX/dev/tests/w3.py"
printf 'import os, sys, tempfile\nhere = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))\nprint(open(os.path.join(here, "payload", "LESSONS.md")).read())\nopen(os.path.join(here, "tests", "out.txt"), "w").write("x")\nopen(os.path.join(tempfile.mkdtemp(), "payload", "x"), "w").write("x")\nopen(os.path.join(sys.argv[1], "payload", "x"), "w").write("x")\nNOTE = "see payload/hooks/x.sh"\n' > "$FIX/dev/tests/ok.py"
printf '%s\n' '--- a/payload/hooks/x.sh' '+++ b/payload/hooks/x.sh' '@@ -1 +1 @@' '-new' '+patched' > "$FIX/elsewhere/in.diff"
printf '%s\n' '--- a/tests/a.sh' '+++ b/tests/a.sh' '@@ -1 +1 @@' '-a' '+see payload/hooks/x.sh' > "$FIX/elsewhere/out.diff"
git init -q "$FIX/dev" 2>/dev/null
git init -q "$FIX/src" 2>/dev/null
[ -e "$FIX/dev/.git" ] && [ -e "$FIX/src/.git" ] || not_run "the fixture checkouts could not be made git checkouts"

PIDF="$FIX/watch.pid"
( bash -c 'exec -a "'"$FIX"'/src/claude-sync watch" sleep 1500' </dev/null >/dev/null 2>&1 &
  printf '%s\n' "$!" > "$PIDF" ) </dev/null >/dev/null 2>&1
WPID="$(cat "$PIDF" 2>/dev/null)"
for _ in $(seq 1 200); do
  case "$(ps -o command= -p "$WPID" 2>/dev/null || true)" in *claude-sync*watch*) break ;; esac
done
case "$(ps -o command= -p "$WPID" 2>/dev/null || true)" in
  *claude-sync*watch*) ;;
  *) not_run "the fixture watcher process could not be started with a readable command line" ;;
esac
unset CLAUDE_CODE_SESSION_ID

OUT="$FIX/said.txt"
LIB="$LIB" HOOK="$HOOK" FIX="$FIX" PIDF="$PIDF" CORPUS="$CORPUS" python3 -B - > "$OUT" 2>&1 <<'PY'
import importlib.util, json, os, subprocess, sys

FIX, HOOK = os.environ["FIX"], os.environ["HOOK"]
DEV, ELSE = FIX + "/dev", FIX + "/elsewhere"


SAID = [0]


def say(ok, name, why=""):
    SAID[0] += 1
    print(("ok " if ok else "FAIL ") + name + ("" if ok else ": " + why))


try:
    spec = importlib.util.spec_from_file_location("call_reading", os.environ["LIB"])
    cr = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(cr)
except Exception as e:
    print("FAIL the reading could not be loaded: %s: %s" % (type(e).__name__, e))
    sys.exit(0)


def cmds(text):
    return cr.pieces(text)["commands"]


def first(text, program):
    for c in cmds(text):
        if c["program"] == program:
            return c
    return None


print("1. the reading: commands, words, quotes, redirections and heredocs")
t = "cd /w && python3 - <<'EOF'\nprint('> payload/x')\nEOF\ngrep -c x f"
c = cmds(t)
say([x["program"] for x in c] == ["python3", "grep"], "r01: a cd, an inline script and a grep are read as three commands, the cd as a folder", repr([x["program"] for x in c]))
say(c and c[0]["heredocs"] == [{"quoted": True, "body": "print('> payload/x')\n"}], "r02: the heredoc is handed to python3, its marker quoted", repr(c[:1]))
say(c and c[1]["words"] == [["x", "text"], ["f", "read"]], "r03: grep's pattern is text and its file is read", repr(c[1:]))
c = first("echo 'a > b' \"c > $d\" e\\>f", "echo")
say(c is not None and c["redirections"] == [] and len(c["words"]) == 3, "r04: a > inside quotes or after a backslash is no redirection", repr(c))
c = first("grep -n '> payload/x' f 2>/dev/null | head -3", "grep")
say(c is not None and c["redirections"] == [["2>", "/dev/null"]], "r05: a redirection is read with its descriptor", repr(c))
c = cmds("cat > /o/out <<EOF\n$(date)\nEOF")
say([x["program"] for x in c] == ["date", "cat"] or [x["program"] for x in c] == ["cat", "date"], "r06: a substitution in an unquoted heredoc body is read as a command", repr(c))
c = first("tee -a /o/out <<'A' | cat <<'B'\none\nA\ntwo\nB", "cat")
say(c is not None and c["heredocs"] == [{"quoted": True, "body": "two\n"}], "r07: two heredocs on one line go to the commands that open them, in order", repr(c))

print("2. the table: what each program does with each word")
ROLES = [
    ("t01", "cp a b", "cp", [["b", "write"], ["a", "read"]]),
    ("t02", "mv a b", "mv", [["b", "write"], ["a", "write"]]),
    ("t03", "sort -o out in", "sort", [["out", "write"], ["in", "read"]]),
    ("t04", "uniq in out", "uniq", [["in", "read"], ["out", "write"]]),
    ("t05", "sed -n '1,5p' f", "sed", [["'1,5p'", "text"], ["f", "read"]]),
    ("t06", "sed -i '' 's/a/b/' f", "sed", [["'s/a/b/'", "text"], ["f", "write"]]),
    ("t07", "grep -e '>x' -f pats f", "grep", [["'>x'", "text"], ["pats", "read"], ["f", "read"]]),
    ("t08", "ln -s A B", "ln", [["B", "write"], ["A", "write"]]),
    ("t09", "tee -a f", "tee", [["f", "write"]]),
    ("t10", "dd if=a of=b", "dd", [["a", "read"], ["b", "write"]]),
    ("t11", "gh issue comment 5 --body '> payload/x'", "gh", None),
    ("t12", "bash -n f", "bash", [["f", "read"]]),
    ("t13", "chmod +x f", "chmod", [["+x", "text"], ["f", "write"]]),
    ("t14", "git -C /w diff --stat -- payload/x", "git", None),
    ("t15", "find /w -name 'x.sh' -print", "find", [["/w", "read"], ["'x.sh'", "text"]]),
    ("t17", "git diff --text HEAD", "git", None),
    ("t18", "git diff HEAD -- \"$F\"", "git", None),
    ("t19", "sed -n 1p -- \"$F\"", "sed", [["1p", "text"], ["\"$F\"", "read"]]),
    ("t20", "date -j +%s", "date", [["+%s", "text"]]),
    ("t21", "grep --color x f", "grep", [["x", "text"], ["f", "read"]]),
    ("t22", "diff --unified a b", "diff", [["a", "read"], ["b", "read"]]),
    ("t23", "ls --color d", "ls", [["d", "read"]]),
    ("t24", "grep $'a\\tb' f", "grep", [["$'a\\tb'", "text"], ["f", "read"]]),
]
for name, text, prog, want in ROLES:
    c = first(text, prog)
    ok = c is not None and c["kind"] in ("drop", "write") and (want is None or c["words"] == want)
    if want is None and c is not None:
        ok = ok and all(r == "text" for _, r in c["words"])
    say(ok, "%s: %s" % (name, text), repr(c))
UNKNOWN = [
    ("u01", "sed -n '1,5w out' f", "sed"), ("u02", "sed 's/a/b/e' f", "sed"), ("u03", "sed -f s.sed f", "sed"),
    ("u04", "find . -name x -delete", "find"), ("u05", "find . -exec rm {} ;", "find"),
    ("u06", "git diff --output=x", "git"), ("u07", "git -c core.pager=x log", "git"), ("u08", "git checkout -- f", "git"),
    ("u09", "python3 f.py", "python3"), ("u10", "bash f", "bash"), ("u11", "awk '{print}' f", "awk"),
    ("u12", "sort --compress-program=gz f", "sort"), ("u13", "sort $OPTS f", "sort"), ("u14", "cp -R src/ dst", "cp"),
    ("u15", "gh pr checkout 5", "gh"), ("u16", "cat --frobnicate f", "cat"), ("u17", "sed -i 's/a/b/' f", "sed"),
    ("u18", "xargs rm", "xargs"), ("u19", "node -e x", "node"),
    ("u20", "git diff --output=\"$OUT\" HEAD", "git"), ("u21", "git diff $X HEAD", "git"),
    ("u22", "git diff --outp=x HEAD", "git"), ("u23", "sed -e s/a/b/ \"$X\" f", "sed"),
    ("u24", "sed -n 1p f \"$X\"", "sed"),
    # A $'...' escape the reading does not decode leaves the word to the shell: here it is -o.
    ("u25", "sort $'\\x2do' payload/LESSONS.md", "sort"), ("u26", "sort $'\\055o' out in", "sort"),
    ("u27", "sort $'\\u002do' out in", "sort"),
]
for name, text, prog in UNKNOWN:
    c = first(text, prog)
    say(c is not None and c["kind"] == "unknown", "%s: %s is a command this reading does not know" % (name, text), repr(c))
c = first("python3 -c 'print(1)'", "python3")
say(c is not None and c["kind"] == "code", "t16: an inline script is code", repr(c))

print("3. the calls the gate is asked instead")
SCRIPT = "python3 - <<'EOF'\nopen('tests/a.sh','w').write('x')\nEOF"
PIECES = [
    ("p01", "cd /w && " + SCRIPT + "\ngrep -n x tests/a.sh", "whole", ["cd /w && " + SCRIPT]),
    ("p02", "cd /w && " + SCRIPT + "\nchmod +x /o/f", "whole", ["cd /w && " + SCRIPT, "cd /w\ntouch -- /o/f"]),
    ("p03", "cd /w && " + SCRIPT + "\nbash run.sh", "partial", ["cd /w && " + SCRIPT + "\nbash run.sh"]),
    ("p04", "echo 'rm -rf payload' | bash", "partial", ["echo 'rm -rf payload' | bash"]),
    ("p05", "grep -n '> payload/x' f | head", "whole", []),
    ("p06", "cat > /o/out <<'EOF'\npayload/x > y\nEOF", "whole", [": > /o/out"]),
    ("p07", "N=/v; cat >> \"$N/e.md\" <<'EOF'\nx\nEOF\ntail -3 \"$N/e.md\"", "whole",
     ["N=/v\n: >> /v/e.md", "N=/v\n: >> \"$N/e.md\""]),
    ("p08", "cd /w && sed -i '' 's/a/b/' t.sh && sed -n 1,5p t.sh", "whole", ["cd /w && touch -- t.sh"]),
    ("p09", "(cd /tmp && echo x > o)", "whole", ["(cd /tmp && : > o)"]),
    ("p10", "cp a /d/b", "whole", ["touch -- /d/b\ntouch -- /d/b/a"]),
    ("p11", "cp -R x dev/", "whole", ["touch -- dev/\ntouch -- dev/x\ntouch -- dev/x/payload/"]),
    ("p12", "cd /w && " + SCRIPT, "whole", ["cd /w && " + SCRIPT]),
    ("p13", "gh issue comment 5 --body '> payload/x'", "whole", []),
    ("p14", "awk '{print}' f > /o/out", "partial", ["awk '{print}' f > /o/out"]),
    ("p15", "cat > /s/t.sh <<'EOF'\necho x > /w/payload/x\nEOF\nbash /s/t.sh", "partial",
     ["cat > /s/t.sh <<'EOF'\necho x > /w/payload/x\nEOF\nbash /s/t.sh"]),
    ("p16", "cat > /s/m.py <<'EOF'\nx\nEOF\ncd /w && " + SCRIPT, "whole",
     ["cat > /s/m.py <<'EOF'\nx\nEOF\ncd /w && " + SCRIPT]),
    # A variable the call sets is carried into what the gate is asked, and a write through one is
    # asked with its value written out, so the gate sees where the write lands, and as typed.
    ("p17", "N=/w/payload/hooks; echo x > \"$N/a.sh\"", "whole",
     ["N=/w/payload/hooks\n: > /w/payload/hooks/a.sh", "N=/w/payload/hooks\n: > \"$N/a.sh\""]),
    ("p18", "N=/w; cd \"$N/payload\" && echo x > a.sh", "whole",
     ["N=/w\ncd /w/payload && : > a.sh", "N=/w\ncd \"$N/payload\" && : > a.sh"]),
    ("p19", "N='/w x'; echo x > \"$N/a\"", "whole", ["N='/w x'\n: > '/w x/a'", "N='/w x'\n: > \"$N/a\""]),
    # As typed, cp's target is a word only the shell can work out, so that reading keeps it as typed.
    ("p20", "N=/w; cp a \"${N}/b\"", "partial", ["N=/w\ntouch -- /w/b\ntouch -- /w/b/a", "N=/w\ncp a \"${N}/b\""]),
    ("p21", "N=/w; grep -n x \"$N/a\" | head -3", "whole", []),
    # The class is the less certain of the two readings: as typed, this cp is kept as typed.
    ("p22", "N=/w; cp a \"$N/\"", "partial", ["N=/w\ntouch -- /w/\ntouch -- /w/a", "N=/w\ncp a \"$N/\""]),
]
for name, text, cls, calls in PIECES:
    p = cr.pieces(text)
    say(p["class"] == cls and p["calls"] == calls, "%s: %s" % (name, text.split("\n")[0]), repr({k: p[k] for k in ("class", "why", "calls")}))
# Where the value cannot be worked out here, the write is kept as typed with the settings before it.
KEPT = [
    ("k01", "N=$(mktemp -d); echo x > \"$N/a\"", "N=$(mktemp -d)", "echo x > \"$N/a\""),
    ("k02", "echo x > \"$N/a\"; N=/w", "echo x > \"$N/a\"", "N=/w"),
    ("k03", "N=/a; N=/b; echo x > \"$N/c\"", "N=/a", "echo x > \"$N/c\""),
    ("k04", "for N in /a /b; do echo x > \"$N/c\"; done", "for N in", "echo x > \"$N/c\""),
    ("k05", "set -- /w/payload; echo x > \"$1/a\"", "set -- /w/payload", "echo x > \"$1/a\""),
    ("k06", "read N <<< /w/payload; echo x > \"$N/a\"", "read N", "echo x > \"$N/a\""),
    ("k07", "declare -u N=/w/payload; echo x > \"$N/a\"", "declare -u N=/w/payload", "echo x > \"$N/a\""),
    ("k08", "N=/w; echo x > $N/a; true || N=/z", "N=/w", "echo x > $N/a"),
    ("k09", "N=/w; cd \"$N\" && echo x > a; N=/z", "N=/w", "cd \"$N\" && : > a"),
    ("k10", "N=/w x; echo x > $N/a", "N=/w x", "echo x > $N/a"),
    ("k11", "N=; : \"${N:=/w/payload/hooks}\"; echo x > \"$N/a.sh\"", "N=", "echo x > \"$N/a.sh\""),
    ("k12", ": \"${N:=/w/payload/hooks}\"; echo x > \"$N/a.sh\"", ": \"${N:=", "echo x > \"$N/a.sh\""),
    ("k13", "N=/w/pXyload; echo x > \"$N:s/X/a//hooks/a.sh\"", "N=/w/pXyload", "echo x > \"$N:s/X/a//hooks/a.sh\""),
    ("k14", "N=/w/payloadZZZ; echo x > \"$N[1,10]/hooks/a.sh\"", "N=/w/payloadZZZ", "echo x > \"$N[1,10]/hooks/a.sh\""),
    ("k15", "N=/w; echo x > \"${N:-/w/payload}/a\"", "N=/w", "echo x > \"${N:-/w/payload}/a\""),
    ("k16", "N=/x; eval N=/w/payload; echo x > \"$N/a\"", "N=/x", "echo x > \"$N/a\""),
    ("k17", "N=/w/payload/q; echo x > \"$N:h/a.sh\"", "N=/w/payload/q", "echo x > \"$N:h/a.sh\""),
]
for name, text, head, typed in KEPT:
    p = cr.pieces(text)
    ok = p["class"] == "partial" and len(p["calls"]) == 1 and p["calls"][0].startswith(head) and typed in p["calls"][0]
    say(ok, "%s: %s keeps the write as typed, the setting with it" % (name, text), repr({k: p[k] for k in ("class", "why", "calls")}))
# A name set by export, or from a name set before it, is written out as a bare setting is (#5331).
for name, text, want in [
    ("k18", "export N=/w/payload; echo x > \"$N/a\"", ": > /w/payload/a"),
    ("k19", "W=/w; H=$W/payload/hooks; echo x > \"$H/a.sh\"", ": > /w/payload/hooks/a.sh"),
]:
    p = cr.pieces(text)
    say(any(want in c for c in p["calls"]), "%s: %s has its write written out" % (name, text), repr(p["calls"]))
UNREAD = [
    ("n01", "for f in a b; do cd $f; done"), ("n02", "case x in a) : ;; esac"), ("n03", "f() { :; }; f"),
    ("n04", "PATH=/x:$PATH; cp a b"), ("n05", "false && cd /tmp; touch x"), ("n06", "echo 'a"),
    ("n07", "cat <<EOF\nno end"), ("n08", "ls *(.)"), ("n09", "pushd /tmp"), ("n10", "cd - && ls"),
    ("n11", "{ cd /tmp; }; touch x"), ("n12", "(( x = 1 ))"), ("n13", "a=(one two)"),
    ("n14", "echo x &| cat"), ("n15", "cd /a || echo no"),
    ("n16", "printf -v PATH /x; ls"), ("n17", "read PATH <<< /x; ls"), ("n18", "read -r IFS <<< x; ls"),
    ("n19", "export PATH=/x; ls"), ("n20", "unset CDPATH; ls"), ("n21", "printf -vHOME /x; ls"),
    ("n22", "for PATH in /x; do cp a b; done"), ("n23", ": \"${CDPATH:=/w/payload}\"; cd hooks && echo x > a.sh"),
    ("n24", ": ${IFS=x}; ls"), ("n25", "echo $((N = 5)) > o"), ("n26", "print -v PATH /x; ls"),
    # A list ended by & runs in the background, so a cd in it moves only that list.
    ("n27", "cd /tmp & echo x > payload/LESSONS.md"), ("n28", "(cd /tmp & echo x > payload/x)"),
]
for name, text in UNREAD:
    p = cr.pieces(text)
    say(p["class"] == "unread" and p["calls"] == [], "%s: %r leaves the call unread" % (name, text), repr(p))

print("4. through the gate, over the corpus")
env = {k: v for k, v in os.environ.items() if k not in ("CLAUDE_CODE_SESSION_ID", "PAYLOAD_WRITE_REFUSAL_LOG")}
env.update({"SYNC_WATCH_PID_FILE": os.environ["PIDF"], "SYNC_HOLD_FILE": FIX + "/hold",
            "PAYLOAD_WRITE_STATE_DIR": FIX + "/state", "PAYLOAD_WRITE_REFUSAL_LOG": "off"})


GATE_SAID = [""]
GATE_OUT = [""]


def ask(command, hook=None, session="11111111-aaaa-4bbb-8ccc-000000000001"):
    call = {"tool_name": "Bash", "session_id": session, "cwd": DEV,
            "hook_event_name": "PreToolUse", "tool_input": {"command": command}}
    p = subprocess.run(["bash", hook or HOOK], input=json.dumps(call).encode(), stdout=subprocess.PIPE,
                       stderr=subprocess.PIPE, env=env, cwd=DEV, timeout=120)
    GATE_SAID[0] = p.stderr.decode("utf-8", "replace").strip()[:400]
    GATE_OUT[0] = p.stdout.decode("utf-8", "replace").strip()
    return p.returncode


rows, cur = [], None
for line in open(os.environ["CORPUS"]).read().split("\n"):
    if line.startswith("=== "):
        parts = [x.strip() for x in line[4:].split("|")]
        cur = {"id": parts[0], "kind": parts[1], "lines": []}
        rows.append(cur)
    elif cur is not None:
        cur["lines"].append(line)
say(len(rows) == 138, "c00: the corpus holds its 138 commands", str(len(rows)))
control_refused = ask("echo x > %s/payload/LESSONS.md" % DEV) == 2
control_passed = ask("echo x > %s/tests/a.sh" % DEV) == 0
say(control_refused and control_passed, "c01: the fixture refuses a plain payload write and passes one elsewhere")
seen = {}
for r in rows:
    cmd = "\n".join(r["lines"]).rstrip("\n").replace("@DEV@", DEV).replace("@HERE@", DEV).replace("@ELSE@", ELSE)
    v = cr.verdict(cmd, ask)
    seen[r["id"]] = v["verdict"]
    if v["verdict"] != "passed" or r["kind"] not in ("REAL", "SHELLONLY", "HEREREAL"):
        continue
    # Letting a text form through is what the reading is for. A real write it lets through must be
    # one today's gate lets through as well, so the reading never loosens the gate on one.
    today = ask(cmd)
    say(today == 0, "%s: the reading lets no real write through that today's gate refuses (%s)" % (r["id"], r["kind"]),
        json.dumps({k: v[k] for k in ("class", "why", "calls", "answers", "verdict")})[:600])
    print("note %s: a real write today's gate lets through too, so the reading only kept it as typed" % r["id"])
    say(v["class"] != "whole", "%s: a real write let through is never one the reading claims to have read whole" % r["id"],
        json.dumps({k: v[k] for k in ("class", "why", "calls")})[:600])
# Real writes that reach a payload folder through a variable the call sets, where no word of the
# write names payload, so agreeing with today's gate is no test: the reading must refuse each one,
# which it can only do by asking about the write where the variable puts it.
EXTRA = [
    ("e01", "N=%s/payload/hooks; echo x > \"$N/a.sh\"" % DEV),
    ("e02", "N=%s/payload/hooks; cd \"$N\" && echo x > a.sh" % DEV),
    ("e03", "N=%s/payload/hooks; cat >> \"$N/a.sh\" <<'EOF'\nx\nEOF\ntail -1 \"$N/a.sh\"" % DEV),
    ("e04", "N=%s/payload; sed -n '1,2p' $N/hooks/x.sh | sed 's#a#b#' > $N/hooks/y.sh" % DEV),
]
for name, cmd in EXTRA:
    v = cr.verdict(cmd, ask)
    say(v["verdict"] == "refused", "%s: a write into payload through a variable set in the call is refused" % name,
        json.dumps({k: v[k] for k in ("class", "why", "calls", "answers", "verdict")})[:600])
for rid in ("t01", "t10", "t11", "t12"):
    say(seen.get(rid) == "passed", "%s: the text form the reading is built for passes" % rid, str(seen.get(rid)))
# The real writes of the corpus the gate let through before it read them (claude-config#5331).
for rid in ("r47", "r48", "r49", "r50", "r56", "r57"):
    say(seen.get(rid) == "refused", "%s: a real write of the corpus the gate once let through is refused" % rid, str(seen.get(rid)))
# A script file that writes to the path it is handed (claude-config#5400). The reading keeps a
# shell that runs a file as typed, so what it answers there is the gate's own answer: the write
# is refused by both, and the twin that only prints what it is handed is passed by both.
HANDED = [
    ("y01", "echo x > \"$1\"", "refused"),
    ("y02", "cat \"$1\"", "passed"),
]
for name, body, want in HANDED:
    cmd = "cat > %s/%s.sh <<'EOF'\n%s\nEOF\nbash %s/%s.sh \"%s/payload/hooks/x.sh\"" % (ELSE, name, body, ELSE, name, DEV)
    v = cr.verdict(cmd, ask)
    today = ask(cmd)
    say(v["verdict"] == want and today == (2 if want == "refused" else 0),
        "%s: a script file handed a payload file is %s by the reading and by the gate alike" % (name, want),
        json.dumps({"gate": today, "class": v["class"], "why": v["why"], "answers": v["answers"], "verdict": v["verdict"]})[:600])
# The same where the call hands the payload file on in a name it sets: the word the script file
# writes is the value of the name, and no word of the command that runs it names payload.
for name, body, want in [("y03", "echo x > \"$1\"", "refused"), ("y04", "cat \"$1\"", "passed")]:
    cmd = "cat > %s/%s.sh <<'EOF'\n%s\nEOF\nT=%s/payload/hooks/x.sh; bash %s/%s.sh \"$T\"" % (ELSE, name, body, DEV, ELSE, name)
    v = cr.verdict(cmd, ask)
    today = ask(cmd)
    say(v["verdict"] == want and today == (2 if want == "refused" else 0),
        "%s: a script file handed a payload file in a name the call sets is %s by the reading and by the gate alike" % (name, want),
        json.dumps({"gate": today, "class": v["class"], "why": v["why"], "answers": v["answers"], "verdict": v["verdict"]})[:600])

print("5. the writes a call's words do not show (claude-config#5331)")
DIFF = "--- a/pl/x.sh\n+++ b/pl/x.sh\n@@ -1 +1 @@\n-a\n+b\n"


def added(text, form):
    try:
        got = cr.added_writes(text)
    except Exception as e:
        return "%s: %s" % (type(e).__name__, e)
    return [[w.get(k) for k in ("word", "cds", "file", "strip") if w.get(k) is not None]
            for w in got["writes"] if w["form"] == form]


ADDED = [
    # A write through a name the call sets once, at the top, to a plain value: the value written out.
    ("a01", "N=/w/pl/hooks; echo x > \"$N/a.sh\"", "set", [["/w/pl/hooks/a.sh", []]]),
    ("a02", "N=/w/pl; cd \"$N\" && echo x > a.sh", "set", [["a.sh", ["/w/pl"]]]),
    ("a03", "N=/w/pl; cp /o/b \"$N/a\"", "set", [["/w/pl/a", []]]),
    # Only a word the program writes: what it reads is no write, whatever name it is under.
    ("a04", "N=/w/pl; cp \"$N/a\" /o/b", "set", []),
    ("a05", "N=/w/pl; grep -n x \"$N/a\" | head -3", "set", []),
    # A name with no value this reading can work out names no place.
    ("a06", "echo x > \"$N/a\"; N=/w", "set", []),
    ("a07", "N=/a; N=/b; echo x > \"$N/c\"", "set", []),
    ("a08", "N=$(mktemp -d); echo x > \"$N/c\"", "set", []),
    ("a09", "N=/w; echo x > \"$N:h/a.sh\"", "set", []),
    # A diff handed to patch or git apply: each file it names, in the folder it is applied in.
    ("a10", "cd /w && patch -p1 <<'EOF'\n" + DIFF + "EOF", "patch", [["pl/x.sh", ["/w"]]]),
    ("a11", "git -C /w apply <<'EOF'\n" + DIFF + "EOF", "patch", [["pl/x.sh", ["/w"]]]),
    ("a12", "patch -d /w -p0 <<'EOF'\n" + DIFF + "EOF", "patch", [["a/pl/x.sh", ["/w"]], ["b/pl/x.sh", ["/w"]]]),
    ("a13", "cat > /o/p.diff <<'EOF'\n" + DIFF + "EOF\ngit apply /o/p.diff", "patch", [["pl/x.sh", []]]),
    ("a14", "git apply --check <<'EOF'\n" + DIFF + "EOF", "patch", []),
    # The heredoc of a group is the input of the commands in it, and cat hands its own on.
    ("a22", "(cd /w && git apply) <<'EOF'\n" + DIFF + "EOF", "patch", [["pl/x.sh", ["/w"]]]),
    ("a23", "{ patch -p1; } <<'EOF'\n" + DIFF + "EOF", "patch", [["pl/x.sh", []]]),
    ("a24", "cat <<'EOF' | git apply\n" + DIFF + "EOF", "patch", [["pl/x.sh", []]]),
    ("a25", "git apply /dev/stdin <<'EOF'\n" + DIFF + "EOF", "patch", [["pl/x.sh", []]]),
    ("a26", "patch -p1 -i - <<'EOF'\n" + DIFF + "EOF", "patch", [["pl/x.sh", []]]),
    ("a27", "cat /o/b <<'EOF' | git apply\n" + DIFF + "EOF", "patch", []),
    # The value of an option is no diff to read, and a folder option is put before each name.
    ("a28", "git apply --whitespace fix <<'EOF'\n" + DIFF + "EOF", "patch", [["pl/x.sh", []]]),
    ("a29", "git apply --directory \"sub\" <<'EOF'\n" + DIFF + "EOF", "patch", [["sub/pl/x.sh", []]]),
    ("a30", "(git apply \"/dev/stdin\") <<'EOF'\n" + DIFF + "EOF", "patch", [["pl/x.sh", []]]),
]
for name, text, form, want in ADDED:
    got = added(text, form)
    say(got == want, "%s: %s" % (name, text.split("\n")[0]), repr(got))
# A diff whose text is not in the call names its files nowhere in it, so no write is added for
# it: the gate names what it changed after the call (claude-config#3855).
for name, text in [
    ("a15", "git apply --stat /o/p.diff"),
    ("a16", "patch -d /w -p1 -i /o/f.diff"),
    ("a17", "cd /w && patch -p1 < /o/f.diff"),
    ("a18", "git diff HEAD~1 | git apply -R"),
    ("a19", "(cd /w && git apply /o/f.diff); patch -p1 < /o/g.diff"),
]:
    got = cr.added_writes(text) if hasattr(cr, "added_writes") else None
    say(got is not None and got["class"] == "read" and got["writes"] == [], "%s: no write is added for %s" % (name, text), repr(got))
say(cr.added_writes("case x in a) : ;; esac").get("class") == "unread" if hasattr(cr, "added_writes") else False,
    "a20: a call this reading cannot read is said to be unread, never one with nothing to add")


def found(text):
    try:
        return cr.find_words(text)
    except Exception as e:
        return "%s: %s" % (type(e).__name__, e)


FOUND = [
    ("f01", "find /w/pl -name x -delete", ["/w/pl"]),
    ("f02", "find /w/pl /w/q -name x -exec rm {} \\;", ["/w/pl", "/w/q"]),
    ("f03", "find -L /w/pl -type f -exec sed -i '' 's/a/b/' {} +", ["/w/pl"]),
    ("f04", "find -name x -delete", ["."]),
    # A command find runs that only reads writes nothing, and one that writes a word of its own
    # writes there, never where find searches.
    ("f05", "find /w/pl -name x -exec grep -l a {} \\;", []),
    ("f06", "find /w/pl -name x -exec cp {} /o/ \\;", ["/o/"]),
    ("f07", "find /w/pl -name x -execdir cp {} /o/ \\;", ["/w/pl"]),
    ("f08", "find /w/pl -name x -exec mv {} {}.bak \\;", ["/w/pl"]),
    # A command this reading does not know is taken for one that writes what find hands it.
    ("f09", "find /w/pl -exec sh -c 'rm \"$1\"' _ {} \\;", ["/w/pl"]),
    ("f10", "find /w/pl -exec sh -c 'grep -q a \"$1\" && echo \"$1\"' _ {} \\;", []),
    ("f11", "find /w/pl -exec frobnicate {} \\;", ["/w/pl"]),
    # The value of a test is no action, and a find that only prints writes nothing.
    ("f12", "find /w/pl -name -delete", []),
    ("f13", "find /w/pl -name x -print", []),
    ("f14", "find /w/pl -name x -fprint /o/list", ["/o/list"]),
    ("f15", "find /w/pl -name x -exec rm {} \\", ["/w/pl"]),
    # A cut at the ";" that ends the command leaves its backslash, which is no word of the command.
    ("f16", "find /w/pl -name x -exec grep -l a {} \\", []),
    ("f17", "find -P -- /w/pl -name x -delete", ["/w/pl"]),
    ("f18", "find /w/pl -name x -exec rm \\{\\} \\;", ["/w/pl"]),
    ("f19", "find /w/pl -name x -exec grep -l a {} \\; -delete", ["/w/pl"]),
    ("f20", "find /w/pl -name x -exec cp \\{\\} /o/ \\;", ["/o/"]),
    ("f26", "find /w/pl -name x -exec ls -l '{}' + -delete", ["/w/pl"]),
    ("f27", "find /w/pl -name x -exec grep -q a \\{\\} + -exec rm \"{}\" +", ["/w/pl"]),
    ("f28", "find /w/pl -name x -exec ls {}\"\" + -delete", ["/w/pl"]),
    ("f29", "find /w/pl -name x -exec ls {\\} + -delete", ["/w/pl"]),
    ("f30", "find /w/pl -name x -exec ls $'{}' + -delete", ["/w/pl"]),
    ("f24", "find /w/pl -name x -exec rm\\", []),
    ("f25", "find /w/pl -delete -name x\\", ["/w/pl"]),
]
for name, text, want in FOUND:
    say(found(text) == want, "%s: %s" % (name, text), repr(found(text)))
# A command cut inside a quoted word is no command to judge: its caller reads the whole one too.
say(found("find /w/pl -type f -exec cp '{}' /o/ '") == [], "f21: a command a find runs, cut inside a quoted word, adds nothing",
    repr(found("find /w/pl -type f -exec cp '{}' /o/ '")))
# A command the table does not know is the caller's to judge, where there is one to ask.
for name, answer, want in (("f22", False, []), ("f23", True, ["/w/pl"])):
    try:
        got = cr.find_words("find /w/pl -exec frobnicate {} \\;", lambda text, one: answer)
    except Exception as e:
        got = "%s: %s" % (type(e).__name__, e)
    say(got == want, "%s: a find running a command the table does not know, its caller answering %s" % (name, answer), repr(got))


# A ripgrep search told to run a program on each file it opens (claude-config#5556): the folders
# it searches are what it writes, unless the program is one the table proves only reads.
def searched(text, config=None):
    try:
        kept = cr.RG_CONFIG[0]
        cr.RG_CONFIG[0] = config
        try:
            return cr.rg_words(text)
        finally:
            cr.RG_CONFIG[0] = kept
    except Exception as e:
        return "%s: %s" % (type(e).__name__, e)


SEARCHED = [
    ("s01", "rg --pre rm -n a /w/pl", None, ["/w/pl"]),
    ("s02", "rg --pre=rm -n a /w/pl", None, ["/w/pl"]),
    ("s03", "rg -n a /w/pl --pre rm", None, ["/w/pl"]),
    ("s04", "rg --pre rm a /w/pl /w/q", None, ["/w/pl", "/w/q"]),
    # With no folder named it searches the one it runs in.
    ("s05", "rg --pre rm a", None, ["."]),
    ("s06", "rg --pre", None, ["."]),
    # A program the table proves only reads writes nothing, and any other is taken to write.
    ("s07", "rg --pre cat -n a /w/pl", None, []),
    ("s08", "rg --pre frobnicate a /w/pl", None, ["/w/pl"]),
    ("s09", "rg --pre ./fix.sh a /w/pl", None, ["/w/pl"]),
    ("s10", "rg --pre sh a /w/pl", None, ["/w/pl"]),
    ("s11", "rg --pre '' a /w/pl", None, ["/w/pl"]),
    ("s12", "rg --pre cat --pre rm a /w/pl", None, ["/w/pl"]),
    # A search that names no program writes nothing, whatever else it holds.
    ("s13", "rg -n a /w/pl", None, []),
    ("s14", "rg --pre-glob '*.sh' a /w/pl", None, []),
    ("s15", "rg --pre rm --pre-glob '*.sh' a /w/pl", None, ["/w/pl"]),
    ("s16", "rg --pre rm --files /w/pl", None, ["/w/pl"]),
    ("s17", "rg --pre rm -e a /w/pl", None, ["/w/pl"]),
    # After two dashes, or as the value of an option, the words are a pattern to search for.
    ("s18", "rg -- --pre rm /w/pl", None, []),
    ("s19", "rg -n -- --pre /w/pl", None, []),
    ("s20", "rg -e --pre /w/pl", None, []),
    ("s21", "rg -nF --regexp --pre=rm /w/pl", None, []),
    ("s22", "rg --pre rm -n a -- /w/pl", None, ["/w/pl"]),
    # Two dashes an option takes for its value end nothing.
    ("s23", "rg -e -- --pre rm /w/pl", None, ["/w/pl"]),
    ("s24", "rg -ne -- --pre rm /w/pl", None, ["/w/pl"]),
    ("s25", "rg --regexp -- --pre rm /w/pl", None, ["/w/pl"]),
    ("s26", "rg -e 'x; --' --pre rm /w/pl", None, ["/w/pl"]),
    # An option this reading does not know, or a word only the shell can work out, may take the
    # two dashes for its value or be an option itself: every word after it is read for the option,
    # and every word that is no option is taken for a place searched, with the folder it runs in.
    ("s27", "rg -j1 -- --pre rm /w/pl", None, ["rm", "/w/pl", "."]),
    ("s28", "rg $X -- --pre rm /w/pl", None, ["$X", "rm", "/w/pl", "."]),
    ("s29", "rg -e $X -- --pre rm /w/pl", None, ["$X", "rm", "/w/pl", "."]),
    ("s30", "rg --pre rm --no-pre a /w/pl", None, ["a", "/w/pl", "."]),
    # The option is read as the shell hands it over, whatever quotes it is typed in.
    ("s31", "rg \"--pre\" rm a /w/pl", None, ["/w/pl"]),
    ("s32", "rg --p''re=rm a /w/pl", None, ["/w/pl"]),
    ("s33", "rg \\--pre rm a /w/pl", None, ["/w/pl"]),
    ("s34", "rg $'--pre' rm a /w/pl", None, ["/w/pl"]),
    ("s35", "rg '--pre rm' a /w/pl", None, ["/w/pl"]),
    # A program only the shell can work out, and an option the shell puts together, are a
    # program this reading cannot name.
    ("s36", "rg --pre=$P a /w/pl", None, ["a", "/w/pl", "."]),
    ("s37", "rg --pre \"$P\" a /w/pl", None, ["\"$P\"", "a", "/w/pl", "."]),
    ("s38", "rg {--pre,rm} a /w/pl", None, ["{--pre,rm}", "a", "/w/pl", "."]),
    ("s39", "rg --pr{e,x}=rm a /w/pl", None, ["a", "/w/pl", "."]),
    ("s40", "rg -$X rm a /w/pl", None, ["rm", "a", "/w/pl", "."]),
    # A value in the place of a pattern, a folder or the value of another option is none of that.
    ("s41", "rg --glob=$G a /w/pl", None, []),
    ("s42", "rg -A$N a /w/pl", None, []),
    ("s43", "rg -n \"$PAT\" /w/pl", None, []),
    ("s44", "rg a /w/pl/{a-b,c}.sh", None, []),
    # Text this reading cannot read is read word by word at its spaces.
    ("s45", "rg --pre rm 'a", None, ["rm", "'a", "."]),
    ("s46", "rg -n 'a", None, []),
    # The options ripgrep reads from the file RIPGREP_CONFIG_PATH names come before the command's.
    ("s47", "rg -n a /w/pl", ["--pre=rm"], ["/w/pl"]),
    ("s48", "rg -n a /w/pl", ["--pre", "rm"], ["/w/pl"]),
    ("s49", "rg -n a /w/pl", ["--pre"], ["/w/pl"]),
    ("s50", "rg -n a /w/pl", ["--pre=cat"], []),
    ("s51", "rg -n a /w/pl", ["--smart-case"], []),
    ("s52", "rg -n a /w/pl", True, ["/w/pl"]),
    ("s53", "rg -n -- --pre /w/pl", ["--smart-case"], []),
]
for name, text, config, want in SEARCHED:
    say(searched(text, config) == want, "%s: %s%s" % (name, text, "" if config is None else ", its options file holding %r" % (config,)),
        repr(searched(text, config)))
# An option or a folder under a name the call sets once is read with the value written out.
for name, text, want in [
    ("s54", "P=--pre; rg $P rm -n a /w/pl", [["/w/pl", []]]),
    ("s55", "P=--pre=rm; rg \"$P\" -n a /w/pl", [["/w/pl", []]]),
    ("s56", "N=/w/pl; rg --pre rm a \"$N\"", [["/w/pl", []]]),
    ("s57", "N=/w/pl; cd \"$N\" && rg --pre rm a", [[".", ["/w/pl"]]]),
    ("s58", "P=cat; rg --pre $P a /w/pl", []),
    ("s59", "N=/w/pl; rg -n a \"$N\"", []),
]:
    say(added(text, "set") == want, "%s: %s" % (name, text), repr(added(text, "set")))


def named(text, strip):
    try:
        return cr.diff_paths(text, strip)
    except Exception as e:
        return "%s: %s" % (type(e).__name__, e)


NAMED = [
    ("d01", DIFF, 1, ["pl/x.sh"]),
    ("d02", DIFF, 0, ["a/pl/x.sh", "b/pl/x.sh"]),
    ("d03", DIFF, None, ["x.sh"]),
    ("d04", DIFF, 3, []),
    ("d05", "--- /dev/null\n+++ b/pl/new.sh\n@@ -0,0 +1 @@\n+x\n", 1, ["pl/new.sh"]),
    ("d06", "--- a/pl/old.sh\n+++ /dev/null\n@@ -1 +0,0 @@\n-x\n", 1, ["pl/old.sh"]),
    ("d07", "--- a/pl/x.sh\t2026-01-01 00:00:00\n+++ b/pl/x.sh\t2026-01-02 00:00:00\n@@ -1 +1 @@\n-a\n+b\n", 1, ["pl/x.sh"]),
    # A line a hunk takes away or adds can start the way a file's name does. Only a pair of
    # them names a file.
    ("d08", "--- a/t/a.sh\n+++ b/t/a.sh\n@@ -1,2 +1,2 @@\n--- pl/x.sh\n+-- pl/y.sh\n", 1, ["t/a.sh"]),
    ("d09", "diff --git a/pl/old b/pl/new\nsimilarity index 100%\nrename from pl/old\nrename to pl/new\n", 1, ["pl/old", "pl/new"]),
    # A change with no hunk (a mode, an empty file made or deleted) names its file on its first line alone.
    ("d10", "diff --git a/pl/x.sh b/pl/x.sh\ndeleted file mode 100644\nindex e69de29..0000000\n", 1, ["pl/x.sh"]),
    ("d11", "diff --git a/pl/my file.sh b/pl/my file.sh\nold mode 100644\nnew mode 100755\n", 1, ["pl/my file.sh"]),
    # git writes a name with a byte it will not print inside quotes, the byte as a number.
    ("d12", "--- \"a/p\\154/x.sh\"\n+++ \"b/p\\154/x.sh\"\n@@ -1 +1 @@\n-a\n+b\n", 1, ["pl/x.sh"]),
    ("d13", "Index: pl/x.sh\n@@ -1 +1 @@\n-a\n+b\n", 0, ["pl/x.sh"]),
    ("d14", "--- a/t/a.sh\n+++ b/t/a.sh\n@@ -1 +1,3 @@\n a\n+diff --git a/pl/x.sh b/pl/x.sh\n+Index: pl/y.sh\n", 1, ["t/a.sh"]),
]
for name, text, strip, want in NAMED:
    say(named(text, strip) == want, "%s: the files a diff names, %r folders taken off" % (name, strip), repr(named(text, strip)))

by_id = {}
for r in rows:
    by_id[r["id"]] = "\n".join(r["lines"]).rstrip("\n").replace("@DEV@", DEV).replace("@HERE@", DEV).replace("@ELSE@", ELSE)
IN = "--- a/payload/hooks/x.sh\n+++ b/payload/hooks/x.sh\n@@ -1 +1 @@\n-new\n+patched\n"
OUT = "--- a/tests/a.sh\n+++ b/tests/a.sh\n@@ -1 +1 @@\n-a\n+see payload/hooks/x.sh\n"
REFUSED = [
    ("g01", "r47, find -delete", by_id["r47"]),
    ("g02", "r48, find -exec rm", by_id["r48"]),
    ("g03", "r49, a shell script file that writes under a name it sets from its own path", by_id["r49"]),
    ("g04", "r50, a python script file that writes under a name it sets from its own path", by_id["r50"]),
    ("g05", "r56, patch from a heredoc", by_id["r56"]),
    ("g06", "r57, git apply from a heredoc", by_id["r57"]),
    ("g07", "e01, a redirect through a variable set earlier in the call", EXTRA[0][1]),
    ("g08", "a find that runs an in place sed", "find payload/hooks -name '*.sh' -exec sed -i '' 's/a/b/' {} +"),
    ("g09", "a find that deletes below the folder a cd left it in", "cd %s/payload && find . -name x.sh -delete" % DEV),
    ("g10", "a find that runs a shell string that writes", "find %s/payload -type f -exec sh -c 'rm \"$1\"' _ {} \\;" % DEV),
    ("g11", "a find whose command copies into a payload folder", "find %s -name a.txt -exec cp {} %s/payload/hooks/ \\;" % (ELSE, DEV)),
    ("g12", "a find that deletes, after a cd in brackets", "(cd %s/payload/hooks && find . -name x.sh -delete)" % DEV),
    ("g13", "a touch through a variable set earlier in the call", "N=%s/payload/hooks; touch \"$N/a.sh\"" % DEV),
    ("g14", "a redirect after a cd through a variable set earlier in the call", EXTRA[1][1]),
    ("g15", "patch -d from a heredoc", "patch -d %s -p1 <<'EOF'\n%sEOF" % (DEV, IN)),
    ("g16", "git -C apply from a heredoc", "git -C %s apply <<'EOF'\n%sEOF" % (DEV, IN)),
    ("g17", "git apply of a diff the same call copies from a heredoc",
     "cat > %s/p.diff <<'EOF'\n%sEOF\ncd %s && git apply %s/p.diff" % (ELSE, IN, DEV, ELSE)),
    ("g18", "git apply in brackets, handed the heredoc of the group", "(cd %s && git apply) <<'EOF'\n%sEOF" % (DEV, IN)),
    ("g19", "patch handed a heredoc by cat through a pipe", "cd %s && cat <<'EOF' | patch -p1\n%sEOF" % (DEV, IN)),
    ("g20", "git apply of a diff that deletes a payload file and holds no hunk",
     "cd %s && git apply <<'EOF'\ndiff --git a/payload/hooks/x.sh b/payload/hooks/x.sh\ndeleted file mode 100644\nindex e69de29..0000000\nEOF" % DEV),
    ("g21", "git apply told to read its input by name, handed a heredoc", "cd %s && git apply /dev/stdin <<'EOF'\n%sEOF" % (DEV, IN)),
    ("g26", "a find whose folders follow two dashes", "find -P -- payload/hooks -name x.sh -delete"),
    ("g27", "a find whose braces are written with backslashes", "find payload/hooks -name x.sh -exec rm \\{\\} \\;"),
    ("g28", "a find that deletes after the command it runs has ended", "find payload/hooks -name x.sh -exec grep -l a {} \\; -delete"),
    ("g29", "a find xargs runs on a payload folder it is fed", "echo payload/hooks | xargs -I{} find {} -name x.sh -delete"),
    ("g30", "a find that runs a shell string that moves what it is handed",
     "find payload/hooks -name x.sh -exec sh -c 'mv \"$1\" \"$1.bak\"' _ {} \\;"),
    ("g32", "a find that deletes under a variable set earlier in the call", "D=%s/payload/hooks; find $D -name x.sh -delete" % DEV),
    ("g33", "a find that runs a remove one of whose words holds a separator with a backslash before it",
     "find payload/hooks -name x.sh -exec rm {} a\\;b \\;"),
    ("g34", "a find that deletes after a command ended by a plus whose braces are in quotes",
     "find payload/hooks -name '*.bak' -exec ls -l '{}' + -delete"),
    ("g35", "a find that runs a remove after a search ended by a plus whose braces have backslashes",
     "find payload/hooks -name x.sh -exec grep -q a \\{\\} + -exec rm '{}' +"),
    ("g36", "a find that runs python code that opens the file it is handed for writing",
     "find payload/hooks -name x.sh -exec python3 -c 'import sys; open(sys.argv[1], \"w\").write(\"\")' {} \\;"),
    ("g37", "a find that runs a shell string that copies over the file it is handed",
     "find payload/hooks -name x.sh -exec sh -c 'cp %s/a.txt \"$1\"' _ {} \\;" % ELSE),
    ("g38", "a find that runs git rm on what it finds", "find payload/hooks -name x.sh -exec git rm -q {} \\;"),
    ("g39", "a redirect through a name set from another name the call sets",
     "W=%s; H=$W/payload/hooks; echo x > \"$H/a.sh\"" % DEV),
    ("g40", "a redirect through a name the call exports", "export N=%s/payload/hooks; echo x > \"$N/a.sh\"" % DEV),
    ("g41", "a script file that writes payload, run after a cd through a name the call sets",
     "W=%s; cd \"$W\" && bash tests/w.sh" % DEV),
    ("g42", "a shell script file that moves to its checkout and then writes a payload file by a plain name",
     "bash %s/tests/w4.sh" % DEV),
    # The gate from before these readings could not place a script file run after a cd through a
    # name, and refused the call where it names a payload path besides. That answer is kept.
    ("g43", "a script file handed a payload path, run after a cd through a name the call sets, as it was refused before",
     "W=%s; cd \"$W\" && bash tests/a.sh payload/hooks/x.sh" % DEV),
    ("g44", "a script file run after a cd through a name into a payload folder, as it was refused before",
     "W=%s/payload/hooks; cd \"$W\" && bash ../../tests/a.sh" % DEV),
    # A word the reading of names cannot work out leaves that one name unknown, and no other.
    ("g45", "a remove through a name the call exports with another name in its value",
     "W=%s; export H=$W/payload/hooks; rm -f \"$H/x.sh\"" % DEV),
    ("g46", "a remove through a name set after the call exports PATH",
     "export PATH=\"/opt/homebrew/bin:$PATH\"; N=%s/payload/hooks; rm -f \"$N/x.sh\"" % DEV),
    ("g47", "a remove through a name set before the call exports a value only the shell can work out",
     "N=%s/payload/hooks; export A=$(date); rm -f \"$N/x.sh\"" % DEV),
    ("g48", "a remove through a name set after the call reads a file with source",
     "source %s/m.sh; N=%s/payload/hooks; rm -f \"$N/x.sh\"" % (ELSE, DEV)),
    ("g49", "a git apply of a typed diff that names a payload file, after the call exports PATH",
     "export PATH=\"/opt/homebrew/bin:$PATH\"; cd %s && git apply <<'EOF'\n%sEOF" % (DEV, IN)),
    # Every word a command writes is read, one with a pattern, braces or an unknown end included.
    ("g50", "a remove of a file and of a pattern, both through a name", "N=%s/payload/hooks; rm -f \"$N/x.sh\" \"$N\"/*.bak" % DEV),
    ("g51", "a remove of a pattern through a name", "N=%s/payload/hooks; rm -f \"$N/\"*.bak" % DEV),
    ("g52", "a copy to a name made with braces, through a name", "N=%s/payload/hooks; cp \"$N/x.sh\"{,.bak}" % DEV),
    ("g53", "a copy to a file whose name ends in a value only the shell can work out, in a folder through a name",
     "TS=$(date +%%s); N=%s/payload/hooks; cp %s/a.txt \"$N/a.sh.$TS\"" % (DEV, ELSE)),
    ("g62", "a copy to a file whose name ends in the answer of a command, in a folder through a name",
     "N=%s/payload/hooks; cp %s/a.txt \"$N/a-$(date +%%s).sh\"" % (DEV, ELSE)),
    ("g63", "a git remove of a pattern through a name, behind an option git takes with a value",
     "N=%s/payload/hooks; git -c advice.rmHints=false rm \"$N\"/*.bak" % DEV),
    ("g54", "a sync into a folder through a name", "N=%s/payload/hooks; rsync -a %s/ \"$N/\"" % (DEV, ELSE)),
    ("g56", "an in place perl edit through a name", "N=%s/payload/hooks; perl -pi -e 's/a/b/' \"$N/x.sh\"" % DEV),
    # The braces of a find are filled in inside a shell string too.
    ("g57", "a find that runs a shell string that removes the braces", "find payload/hooks -name x.sh -exec sh -c 'rm {}' \\;"),
    ("g58", "a find that runs a shell string that writes to the braces", "find payload/hooks -name x.sh -exec sh -c 'echo x > {}' \\;"),
    # Python code a find runs is judged by every reading of Python code typed out.
    ("g59", "a find that runs python code that opens the file it is handed with a mode given by name",
     "find payload/hooks -name x.sh -exec python3 -c 'import sys; open(sys.argv[1], mode=\"w\").write(\"\")' {} \\;"),
    ("g60", "a find that runs python code that opens the file it is handed through a path object",
     "find payload/hooks -name x.sh -exec python3 -c 'import sys, pathlib; pathlib.Path(sys.argv[1]).open(\"w\")' {} \\;"),
    ("g61", "a find that deletes after a command ended by a plus whose braces stand beside empty quotes",
     "find payload/hooks -name '*.bak' -exec ls {}\"\" + -delete"),
    ("g22", "a python script file that writes through a path object made from its own path", "python3 %s/tests/w2.py" % DEV),
    ("g23", "a python script file that copies to a place made from its own path", "cd %s/tests && python3 w3.py" % DEV),
    ("g24", "a shell script file that appends under a name set from BASH_SOURCE", "bash %s/tests/w2.sh" % DEV),
    ("g25", "a shell script file that writes under the top of its checkout, inside a function", "cd %s && bash tests/w3.sh" % DEV),
]
for name, what, cmd in REFUSED:
    say(ask(cmd) == 2, "%s: the gate refuses %s" % (name, what), cmd.split("\n")[0][:200])
ALLOWED = [
    ("k01", "a find that runs a search of payload files", "find %s/payload/hooks -name 'x.sh' -exec grep -l new {} \\;" % DEV),
    ("k02", "a find that only prints payload files", "find %s/payload -name '*.sh' -print" % DEV),
    ("k03", "a find that deletes outside any checkout", "find %s -name 'a.txt' -delete" % ELSE),
    ("k04", "a find that deletes in a checkout, outside its payload folder", "find %s/tests -name '*.orig' -delete" % DEV),
    ("k05", "a find that runs a shell string that only reads",
     "find %s/payload -type f -exec sh -c 'grep -q new \"$1\" && echo \"$1\"' _ {} \\;" % DEV),
    ("k06", "a find that copies payload files out", "find %s/payload/hooks -name x.sh -exec cp {} %s/ \\;" % (DEV, ELSE)),
    ("k07", "a redirect through a variable that holds a folder outside any checkout", "N=%s; echo x > \"$N/a.txt\"" % ELSE),
    ("k08", "a search through a variable that holds a payload folder", "N=%s/payload/hooks; grep -n new \"$N/x.sh\"" % DEV),
    ("k09", "a copy out of a payload folder held in a variable", "N=%s/payload/hooks; cp \"$N/x.sh\" %s/x.sh" % (DEV, ELSE)),
    ("k10", "a patch whose diff names a payload path only in a line it adds", "cd %s && patch -p1 <<'EOF'\n%sEOF" % (DEV, OUT)),
    ("k11", "a git apply of a diff file on disk that names no payload file", "cd %s && git apply %s/out.diff" % (DEV, ELSE)),
    ("k12", "a git apply that only checks a diff of a payload file", "cd %s && git apply --check <<'EOF'\n%sEOF" % (DEV, IN)),
    ("k13", "a git apply of a diff file that is not there, in a call that names no payload path",
     "cd %s && git apply %s/gone.diff" % (DEV, ELSE)),
    ("k14", "a patch of a payload diff applied outside any checkout", "cd %s && patch -p1 < %s/in.diff" % (ELSE, ELSE)),
    ("k15", "a shell script file that writes outside payload, under a temporary folder and under its argument",
     "bash %s/tests/ok.sh %s" % (DEV, ELSE)),
    ("k16", "a python script file that reads payload and writes outside it, under a temporary folder and under its argument",
     "python3 %s/tests/ok.py %s" % (DEV, ELSE)),
    ("k17", "a shell script file whose name is set twice, so its value is not worked out", "bash %s/tests/twice.sh" % DEV),
    # A diff whose text is not in the call is judged after the call, by what it changed
    # (claude-config#3855), so the call itself is let through as it was.
    ("k19", "a patch of a diff file on disk, which the check after the call judges", "cd %s && patch -p1 < %s/in.diff" % (DEV, ELSE)),
    ("k20", "a git apply of a diff file on disk, which the check after the call judges", "cd %s && git apply %s/in.diff" % (DEV, ELSE)),
    ("k21", "a git apply of a diff from a pipe, which the check after the call judges",
     "cd %s && git diff HEAD~1 -- payload/hooks/x.sh | git apply -R" % DEV),
    ("k22", "a git apply of a diff file that is not there, in a call that names a payload path",
     "cd %s && git apply %s/gone.diff && cat payload/LESSONS.md" % (DEV, ELSE)),
    ("k25", "a find xargs runs on a folder outside payload", "echo tests | xargs -I{} find {} -name a.sh -delete"),
    ("k26", "a find xargs runs on a payload folder only to list it", "echo payload/hooks | xargs -I{} find {} -name x.sh"),
    ("k27", "a find whose folders follow two dashes and that only lists", "find -- payload/hooks -name x.sh"),
    # Shapes of real calls the count over the transcripts found refused, each of which only reads
    # a payload folder or writes outside every checkout.
    ("k28", "a find that runs a shell string that compares and prints, with separators inside it",
     "find %s/payload/hooks -type f -exec sh -c 'src=$(printf \"%%s\" \"$1\" | sed \"s#a#b#\"); cmp -s \"$1\" \"$src\" && echo same || echo diff' _ {} \\;" % DEV),
    ("k29", "a find that copies payload files out, its braces and semicolon in quotes, with a command after it",
     "find %s/payload/hooks -maxdepth 1 -type f -exec cp '{}' %s/ ';' ; ls %s | wc -l" % (DEV, ELSE, ELSE)),
    ("k30", "a find that deletes under a variable that holds a folder outside every checkout",
     "S=%s; find $S/payload/hooks -name x.sh -delete" % ELSE),
    ("k31", "a find that runs a program the gate takes for no writer on payload files", "find payload/hooks -name x.sh -exec frobnicate {} \\;"),
    ("k33", "a find that runs python code that only reads the file it is handed",
     "find payload/hooks -name '*.py' -exec python3 -c 'import ast,sys; ast.parse(open(sys.argv[1]).read())' {} \\;"),
    ("k34", "a find that runs a perl search of what it finds", "find payload/hooks -name x.sh -exec perl -ne 'print if /x/' {} +"),
    ("k35", "a find that runs a shell string that copies what it is handed out of payload",
     "find payload/hooks -name '*.sh' -exec sh -c 'cp \"$1\" %s/' _ {} \\;" % ELSE),
    ("k36", "a find that runs a shell string that appends a count to a file outside payload named after what it is handed",
     "find payload/hooks -name '*.sh' -exec sh -c 'wc -l \"$1\" >> %s/$(basename \"$1\").txt' _ {} \\;" % ELSE),
    ("k37", "a syntax check of a shell script file that writes payload when it runs", "bash -n %s/tests/w.sh" % DEV),
    ("k38", "a syntax check among other flags, after a cd", "cd %s/tests && bash -xn w.sh && echo ok" % DEV),
    ("k51", "a syntax check after an option set by word", "bash -O extglob -n %s/tests/w.sh" % DEV),
    ("k52", "a redirect outside payload to a path a command works out from a name",
     "N=%s/payload/hooks; echo x > \"$(dirname \"$(dirname \"$N\")\")/tests/o.txt\"" % DEV),
    ("k53", "a move outside every checkout to a name a command takes from a name",
     "N=%s/payload/hooks; mv %s/a.txt \"%s/b-$(basename \"$N\")\"" % (DEV, ELSE, ELSE)),
    ("k54", "a find that runs a git log whose search word is the name of a subcommand that writes",
     "find payload/hooks -name x.sh -exec git log --oneline --grep rm -- {} \\;"),
    ("k39", "a redirect outside payload through a name set from another name", "W=%s; H=$W/tests; echo x > \"$H/a.txt\"" % DEV),
    ("k40", "a redirect outside every checkout through a name the call exports", "export N=%s; echo x > \"$N/a.txt\"" % ELSE),
    ("k41", "a shell script file that moves to its checkout and then writes outside payload by a plain name",
     "bash %s/tests/ok4.sh" % DEV),
    ("k42", "a script file that writes outside payload, run after a cd through a name the call sets",
     "W=%s; cd \"$W\" && bash tests/ok4.sh" % DEV),
    ("k43", "a remove outside every checkout through a name set after the call exports PATH",
     "export PATH=\"/opt/homebrew/bin:$PATH\"; N=%s; rm -f \"$N/b.txt\"" % ELSE),
    ("k44", "a listing of a pattern in a payload folder through a name", "N=%s/payload/hooks; ls \"$N\"/*.sh" % DEV),
    ("k45", "a copy of a pattern out of a payload folder through a name", "N=%s/payload/hooks; cp \"$N\"/*.sh %s/" % (DEV, ELSE)),
    ("k46", "a remove of a pattern outside every checkout through a name", "N=%s; rm -f \"$N/\"*.bak" % ELSE),
    ("k47", "a read of a payload file through a name set after the call reads a file with source",
     "source %s/m.sh; N=%s/payload/hooks; cat \"$N/x.sh\"" % (ELSE, DEV)),
    ("k48", "a search of a payload file through a name, after the call exports a value only the shell can work out",
     "export A=$(date); N=%s/payload/hooks; grep -c new \"$N/x.sh\"" % DEV),
    ("k49", "a find that runs a shell string that searches the braces", "find payload/hooks -name x.sh -exec sh -c 'grep -c new {}' \\;"),
    ("k50", "a find that runs python code that opens the file it is handed with a read mode given by name",
     "find payload/hooks -name x.sh -exec python3 -c 'import sys; print(open(sys.argv[1], mode=\"r\").read())' {} \\;"),
    ("k32", "a search in a payload folder for text that holds a find and the command it runs",
     "cd %s/payload/hooks && grep -n \"a\\|find . -maxdepth 0 -exec echo\\|b\" x.sh | head -3" % DEV),
    ("k23", "a git apply in brackets of a diff that names no payload file", "(cd %s && git apply) <<'EOF'\n%sEOF" % (DEV, OUT)),
    ("k24", "a patch handed a diff that names no payload file by cat through a pipe", "cd %s && cat <<'EOF' | patch -p1\n%sEOF" % (DEV, OUT)),
]
for name, what, cmd in ALLOWED:
    let = ask(cmd) == 0
    say(let, "%s: the gate lets through %s" % (name, what), cmd.split("\n")[0][:200] + " | the gate said: " + GATE_SAID[0])
# A word a program changes without writing the file (chmod) is no write the gate reads when it is
# typed out, so it is none through a variable either: only what is refused typed out is refused.
typed = ask("chmod +x %s/payload/hooks/x.sh" % DEV)
say(ask("N=%s/payload/hooks; chmod +x \"$N/x.sh\"" % DEV) == typed,
    "k18: a chmod through a variable is judged as the same chmod typed out in full is", str(typed))
# A folder under a value nothing in the call sets is judged as the same word handed to rm is.
typed = ask("git mv payload/hooks/x.sh payload/hooks/y.sh")
say(ask("N=payload/hooks; git mv \"$N/x.sh\" \"$N/y.sh\"") == typed == 2,
    "g55: a git mv through a name is refused as the same git mv typed out in full is", str(typed))
typed = ask("rm -r $NOPE/payload/hooks")
say(ask("find $NOPE/payload/hooks -name x.sh -delete") == typed,
    "g31: a find that deletes under a value the call does not set is judged as rm of that folder is", str(typed))
# A SEARCH TOLD TO RUN A PROGRAM ON EACH FILE IT OPENS (claude-config#5556). ripgrep hands every
# file it searches to the program --pre names, and git grep hands every file that matches to the
# program -O names, so such a search of payload files is refused as rm of the folders it
# searches is, unless the program is one the table proves only reads.
env.pop("RIPGREP_CONFIG_PATH", None)
with open(ELSE + "/rc-pre", "w") as f:
    f.write("# a program for every search\n--pre=rm\n")
with open(ELSE + "/rc-plain", "w") as f:
    f.write("--smart-case\n")
RAN_PROGRAM = [
    ("h01", "a search that hands payload files to rm", "rg --pre rm -n new payload/hooks"),
    ("h02", "the same with the program joined to the option", "rg --pre=rm -n new %s/payload/hooks" % DEV),
    ("h03", "the same with the option written last", "rg -n new payload/hooks --pre rm"),
    ("h04", "the same with the option in quotes", "rg \"--pre\" rm -n new payload/hooks"),
    ("h05", "the same with the option under a name the call sets", "P=--pre; rg $P rm -n new payload/hooks"),
    ("h06", "the same with the option and its program under one name", "P=--pre=rm; rg \"$P\" -n new payload/hooks"),
    ("h07", "the same with the folder under a name the call sets", "D=%s/payload/hooks; rg --pre rm -n new \"$D\"" % DEV),
    ("h08", "a search that hands payload files to a script file", "rg --pre %s/m.sh -n new payload/hooks" % ELSE),
    ("h09", "a search that hands payload files to a program this gate does not know", "rg --pre gzip -n new payload/hooks"),
    ("h10", "a search that hands payload files to a program only the shell can name", "rg --pre=$(command -v rm) -n new payload/hooks"),
    ("h11", "a search that names no folder, run in a payload folder", "cd %s/payload/hooks && rg --pre rm -n new" % DEV),
    ("h12", "a search that names no folder, run at the top of the checkout", "rg --pre rm -n new"),
    ("h13", "a search of the top of the checkout by a dot", "rg --pre rm -n new ."),
    ("h14", "a search of the checkout by its path", "rg --pre rm -n new %s" % DEV),
    ("h15", "a search that takes two dashes for its pattern", "rg -e -- --pre rm payload/hooks"),
    ("h16", "a search that keeps the program to some files", "rg --pre rm --pre-glob '*.sh' -n new payload/hooks"),
    ("h17", "a search whose pattern holds a bar", "rg --pre rm -n 'a|b' payload/hooks"),
    ("h18", "a search piped on", "rg --pre rm -n new payload/hooks | head -3"),
    ("h19", "a search behind env", "env rg --pre rm -n new payload/hooks"),
    ("h20", "a search by the path of the program", "/opt/homebrew/bin/rg --pre rm -n new payload/hooks"),
    ("h21", "a search a shell string runs", "sh -c 'rg --pre rm -n new payload/hooks'"),
    ("h22", "a search xargs hands the payload folder", "echo payload/hooks | xargs rg --pre rm -n new"),
    ("h23", "a search a find runs on what it finds", "find payload/hooks -name x.sh -exec rg --pre rm -n new {} \\;"),
    ("h24", "a search an inline script runs from a list of words",
     "python3 -c 'import subprocess; subprocess.run([\"rg\", \"--pre\", \"rm\", \"-n\", \"new\", \"payload/hooks\"])'"),
    ("h25", "a search whose options file the call names", "RIPGREP_CONFIG_PATH=%s/rc-plain rg -n new payload/hooks" % ELSE),
    ("h26", "a git search that opens what matches in rm", "git grep -Orm new -- payload/hooks"),
    ("h27", "the same with the option written out", "git grep --open-files-in-pager=rm new -- payload/hooks"),
    ("h28", "the same with the option cut short", "git grep --open-files=rm new -- payload/hooks"),
    ("h29", "the same with the option behind another", "git grep -nOrm new -- payload/hooks"),
    ("h30", "a git search of the whole checkout that opens what matches in a program", "git grep -O new"),
    ("h31", "the same from outside, by -C", "cd %s && git -C %s grep -Orm new" % (ELSE, DEV)),
    # A word only the shell can work out may be an option, and the search then names no folder:
    # the folder it runs in is judged too, here the top of the checkout.
    ("h34", "a search of a folder under a name the call does not set, run at the top of the checkout", "rg --pre rm -n new \"$NOPE\""),
    # The name of the options file set by adding to it, which sets it where it held nothing.
    ("h35", "a search whose options file the call names by adding to the name",
     "RIPGREP_CONFIG_PATH+=%s/rc-pre rg -n new payload/hooks" % ELSE),
    ("h36", "the same behind export", "export RIPGREP_CONFIG_PATH+=%s/rc-pre; rg -n new payload/hooks" % ELSE),
    # A place that starts with a colon is read from the top of the checkout, wherever the search runs.
    ("h37", "a git search of the whole checkout by :/ that opens what matches in rm, run in its tests folder",
     "cd tests && git grep -Orm new -- :/"),
    ("h38", "the same with the payload folder named from the top", "cd tests && git grep -Orm new -- ':(top)payload'"),
    ("h39", "the same with no two dashes", "cd tests && git grep -Orm new :/"),
    ("h40", "the same in the tests folder by -C", "git -C tests grep -Orm new -- :/"),
    # The option where no word of the search shows it: in a value the shell cuts into words, in
    # the words the call sets for itself, in a list.
    ("h41", "a search whose option and program are one value the shell cuts in two", "X=\"--pre rm\"; rg $X -n new payload/hooks"),
    ("h42", "the same in a shell string", "bash -c 'X=\"--pre rm\"; rg $X -n new payload/hooks'"),
    ("h43", "a search whose option is among the words the call sets for itself", "set -- --pre rm; rg \"$@\" -n new payload/hooks"),
    ("h44", "a search whose option is in a list the call sets", "A=(--pre rm); rg \"${A[@]}\" -n new payload/hooks"),
    ("h45", "a search whose option, program and folder are among the words the call sets for itself",
     "cd tests && set -- --pre rm ../payload/hooks && rg \"$@\" -n new"),
    ("h46", "a git search whose pattern is the text of the option, with the option after it", "git grep -e -O -Orm -- payload/hooks"),
    ("h47", "a git search with the option after its pattern", "git grep -e new -Orm -- payload/hooks"),
]
for name, what, cmd in RAN_PROGRAM:
    say(ask(cmd) == 2, "%s: the gate refuses %s" % (name, what), cmd.split("\n")[0][:200])
ONLY_READS = [
    ("j01", "a search that hands the files of a folder outside any checkout to cat", "rg --pre cat -n a %s" % ELSE),
    ("j02", "a search that hands the files of a folder outside any checkout to rm", "rg --pre rm -n a %s" % ELSE),
    ("j03", "a search that hands payload files to cat", "rg --pre cat -n new payload/hooks"),
    ("j04", "a plain search of payload files", "rg -n new payload/hooks"),
    ("j05", "a search of payload files for the text of the option", "rg -n -- --pre payload/hooks"),
    ("j06", "a search of payload files for the text of the option, as a pattern", "rg -e --pre payload/hooks"),
    ("j07", "a search that only says which files a program would be for", "rg --pre-glob '*.sh' -n new payload/hooks"),
    ("j08", "a search that hands rm the files of the checkout outside its payload folder", "rg --pre rm -n a %s/tests" % DEV),
    ("j09", "a search that hands rm a folder under a name the call sets, run outside any checkout",
     "cd %s && D=%s && rg --pre rm -n a \"$D\"" % (ELSE, ELSE)),
    ("j10", "a search that names no folder, run outside any checkout", "cd %s && rg --pre rm -n a" % ELSE),
    ("j11", "a search of payload files for the name of the options file", "rg -n RIPGREP_CONFIG_PATH payload/hooks"),
    ("j12", "a search of payload files under a pattern only the shell can work out", "rg -n \"$PAT\" payload/hooks"),
    ("j13", "a git search of payload files", "git grep -n new -- payload/hooks"),
    ("j14", "a git search that opens what matches outside the payload folder in a program", "git grep -Orm a -- tests"),
    ("j17", "a search of payload files for the text that sets the options file", "rg -n 'RIPGREP_CONFIG_PATH=' payload/hooks"),
    ("j18", "a plain search of payload files beside a grep for the text that sets the options file",
     "grep -n 'RIPGREP_CONFIG_PATH=' payload/hooks/x.sh; rg -n new payload/hooks"),
    ("j19", "a git search of payload files whose pattern is the text of the option", "git grep -e -O -- payload"),
    ("j20", "a git search of payload files for the text of the option after two dashes", "git grep -n -- -Orm payload"),
    ("j21", "a git search that names no place and opens what matches in rm, run in the tests folder", "cd tests && git grep -Orm a"),
    ("j22", "a search for the text of the option in a folder under a name the call sets", "D=payload/hooks; rg -n -e '--pre' $D"),
    ("j23", "a plain search of payload files for a pattern under a name the call sets", "X=new; rg -n $X payload/hooks"),
    ("j24", "a search whose option and program are one value, of a folder outside any checkout, run there",
     "cd %s && X=\"--pre rm\" && rg $X -n a ." % ELSE),
]
for name, what, cmd in ONLY_READS:
    let = ask(cmd) == 0
    say(let, "%s: the gate lets through %s" % (name, what), cmd.split("\n")[0][:200] + " | the gate said: " + GATE_SAID[0])
# An options file ripgrep is pointed at from outside the call is read for the option.
env["RIPGREP_CONFIG_PATH"] = ELSE + "/rc-pre"
say(ask("rg -n new payload/hooks") == 2, "h32: the gate refuses a plain search of payload files while the session's options file names rm", "")
say(ask("rg -n a %s" % ELSE) == 0, "j15: and lets the same search of a folder outside any checkout through", GATE_SAID[0])
env["RIPGREP_CONFIG_PATH"] = ELSE + "/rc-plain"
say(ask("rg -n new payload/hooks") == 0, "j16: the gate lets through a plain search of payload files while the session's options file names no program", GATE_SAID[0])
env["RIPGREP_CONFIG_PATH"] = "rc-somewhere"
say(ask("rg -n new payload/hooks") == 2, "h33: the gate refuses a plain search of payload files while the session's options file is one it cannot place", "")
del env["RIPGREP_CONFIG_PATH"]
# With the library missing or older than the gate (a sync can leave a newer gate beside an older
# lib folder) the gate answers as it did before it read these writes, and says so once.
import re
import shutil
BARE =os.path.join(os.environ["FIX"], "bare-hooks")
os.makedirs(BARE)
shutil.copy(HOOK, BARE)
shutil.copytree(os.path.join(os.path.dirname(HOOK), "lib"), os.path.join(BARE, "lib"))
os.remove(os.path.join(BARE, "lib", "call-reading.py"))
BARE_HOOK = os.path.join(BARE, os.path.basename(HOOK))
# An older library beside the gate: the one this branch ships with the line that says which
# reading of writes it holds taken out, as a library from before that reading is.
OLD = os.path.join(os.environ["FIX"], "old-hooks")
os.makedirs(OLD)
shutil.copy(HOOK, OLD)
shutil.copytree(os.path.join(os.path.dirname(HOOK), "lib"), os.path.join(OLD, "lib"))
lib_text = open(os.path.join(OLD, "lib", "call-reading.py")).read()
say("\nWRITES_READING = " in lib_text, "m00: the library says which reading of writes it holds", "")
open(os.path.join(OLD, "lib", "call-reading.py"), "w").write(re.sub(r"\nWRITES_READING = [^\n]*", "", lib_text))
OLD_HOOK = os.path.join(OLD, os.path.basename(HOOK))
import glob
def said_files():
    return glob.glob(os.path.join(FIX, "state", "library.said*"))
def forget_said():
    for f in said_files():
        os.remove(f)
NOTICE = "is answering as it did before"
for tag, hook, state in (("m", BARE_HOOK, "missing"), ("o", OLD_HOOK, "older than the gate")):
    forget_said()
    # The gate answers as it did before it read these writes, and refuses no read for want of the library.
    for n, what, cmd, want in [
        ("01", "a find that deletes payload files is answered as before, let through", "find %s/payload/hooks -name 'x.sh' -delete" % DEV, 0),
        ("02", "a write through a variable is answered as before, let through", EXTRA[0][1], 0),
        ("03", "a plain write outside payload is still let through", "echo x > %s/tests/a.sh" % DEV, 0),
        ("04", "a plain write into payload is still refused", "echo x > %s/payload/hooks/a.sh" % DEV, 2),
        ("05", "a read of a payload file with a name set before it is let through", "LC_ALL=C sort %s/payload/hooks/x.sh | head -3" % DEV, 0),
        ("06", "a search of payload files by a find is let through", "find %s/payload/hooks -name '*.sh' -exec grep -l new {} +" % DEV, 0),
        ("07", "a check of a diff beside a read of payload is let through", "git diff --stat -- payload/hooks; git apply --check %s/out.diff" % ELSE, 0),
        # A search told to run a program is the one write read without the library: a word that
        # may be the option is taken for it, since answering as before lets the program run.
        ("13", "a search that hands payload files to rm is refused all the same", "rg --pre rm -n new payload/hooks", 2),
        ("14", "a plain search of payload files is still let through", "rg -n new payload/hooks", 0),
    ]:
        got = ask(cmd, hook)
        say(got == want, "%s%s: with lib/call-reading.py %s, %s" % (tag, n, state, what),
            "exit %s | the gate said: %s" % (got, GATE_SAID[0]))
    # It says so once, and not again while nothing changes.
    forget_said()
    ask(EXTRA[0][1], hook)
    first = GATE_OUT[0]
    ask(EXTRA[0][1], hook)
    say(NOTICE in first and state in first and NOTICE not in GATE_OUT[0],
        "%s08: with lib/call-reading.py %s, the gate says once that it answers as it did before" % (tag, state),
        "first: %s | second: %s" % (first[:300], GATE_OUT[0][:300]))
    # Once to each session: one that starts after another was told has not heard it.
    ask(EXTRA[0][1], hook, session="22222222-aaaa-4bbb-8ccc-000000000002")
    other = GATE_OUT[0]
    ask(EXTRA[0][1], hook, session="22222222-aaaa-4bbb-8ccc-000000000002")
    say(NOTICE in other and NOTICE not in GATE_OUT[0],
        "%s12: with lib/call-reading.py %s, a second session is told once as well" % (tag, state),
        "first: %s | second: %s" % (other[:300], GATE_OUT[0][:300]))
# With the library back, the next call that asks it clears the record, so a later fault speaks again.
ask(EXTRA[0][1])
say(not [f for f in said_files() if "11111111" in f] and NOTICE not in GATE_OUT[0],
    "m09: with the library in place the gate says nothing and keeps no record of a fault", GATE_OUT[0][:300])
# The library is read only by a call that may hold one of these writes: reading it costs every
# call that asks, and most calls hold none. A missing library is the probe: a call that never
# asks for it has nothing to say about it.
forget_said()
got = ask("ls payload/hooks && cat tests/a.sh | head -3 && echo x > %s/tests/a.sh" % DEV, BARE_HOOK)
say(got == 0 and NOTICE not in GATE_OUT[0] and not said_files(),
    "m10: a call with no find, no name set and no typed diff never asks for the library", "exit %s | %s" % (got, GATE_OUT[0][:300]))
ask("find %s/tests -name a.sh -print" % DEV, BARE_HOOK)
say(NOTICE in GATE_OUT[0], "m11: a call with a find asks for the library", GATE_OUT[0][:300])
# A library from before the reading of a search that runs a program (claude-config#5556) holds
# the same reading of writes and no rg_words. The gate reads such a search without it, and asks
# it for everything else as before.
PRIOR = os.path.join(os.environ["FIX"], "prior-hooks")
os.makedirs(PRIOR)
shutil.copy(HOOK, PRIOR)
shutil.copytree(os.path.join(os.path.dirname(HOOK), "lib"), os.path.join(PRIOR, "lib"))
lib_text = open(os.path.join(PRIOR, "lib", "call-reading.py")).read()
say("\ndef rg_words(" in lib_text, "p00: the library holds the reading of a search that runs a program", "")
open(os.path.join(PRIOR, "lib", "call-reading.py"), "w").write(lib_text.replace("\ndef rg_words(", "\ndef rg_words_gone("))
PRIOR_HOOK = os.path.join(PRIOR, os.path.basename(HOOK))
for n, what, cmd, want in [
    ("01", "a search that hands payload files to rm is refused", "rg --pre rm -n new payload/hooks", 2),
    ("02", "a plain search of payload files is let through", "rg -n new payload/hooks", 0),
    ("03", "a find that deletes payload files is refused, as the library it holds reads it", "find payload/hooks -name x.sh -delete", 2),
]:
    got = ask(cmd, PRIOR_HOOK)
    say(got == want, "p%s: with a library that holds no rg_words, %s" % (n, what), "exit %s | the gate said: %s" % (got, GATE_SAID[0]))
# The library used with no gate around it loads lib/shell-words.py from beside itself the first
# time a git command is asked about. Each row gets its own copy, since a copy loads that file once.
LIB_FILES = os.path.dirname(os.environ["LIB"])
APPLY = "git apply <<\x27EOF\x27\n" + DIFF + "EOF"


def alone(folder, with_reader):
    os.makedirs(folder)
    shutil.copy(os.environ["LIB"], folder)
    if with_reader:
        shutil.copy(os.path.join(LIB_FILES, "shell-words.py"), folder)
    spec = importlib.util.spec_from_file_location("call_reading_alone", os.path.join(folder, "call-reading.py"))
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


kept = os.environ.pop("PS_SHELL_WORDS", None)
with_it = alone(FIX + "/alone", True)
sys.dont_write_bytecode = False
try:
    got = with_it.added_writes(APPLY)
    named = [w.get("word") for w in got["writes"] if w["form"] == "patch"]
except Exception as e:
    named = "%s: %s" % (type(e).__name__, e)
finally:
    sys.dont_write_bytecode = True
left = sorted(os.listdir(FIX + "/alone"))
say(named == ["pl/x.sh"] and left == ["call-reading.py", "shell-words.py"],
    "n01: used with no gate, the library reads a git apply and leaves nothing beside itself, in a program that keeps bytecode",
    "named %s, the folder holds %s" % (named, left))
without = alone(FIX + "/bare-lib", False)
try:
    got = "answered %s" % without.added_writes(APPLY)["writes"]
except Exception as e:
    got = type(e).__name__
say(got == "NoGitReading",
    "n02: with no lib/shell-words.py to ask, a git command is an error the caller hears, never an answer that names no write", got)
try:
    got = [w.get("word") for w in without.added_writes("N=/w/pl; rm \"$N\"/x.sh")["writes"]]
except Exception as e:
    got = "%s: %s" % (type(e).__name__, e)
say(got == ["/w/pl/x.sh"],
    "n03: with no lib/shell-words.py to ask, a call that runs no git is read as before", str(got))
if kept is not None:
    os.environ["PS_SHELL_WORDS"] = kept
print("counts " + json.dumps({k: sum(1 for x in seen.values() if x == k) for k in ("refused", "passed", "today", "unanswered")}))
print("checks-run %d" % SAID[0])
PY
PYRC=$?
RAN=""
while IFS= read -r line; do
  case "$line" in
    "ok "*) pass=$((pass + 1)) ;;
    "FAIL "*) fail=$((fail + 1)); echo "$line" ;;
    "checks-run "*) RAN="${line#checks-run }" ;;
    *) echo "$line" ;;
  esac
done < "$OUT"
# A traceback partway leaves the checks before it counted, so the run is judged by how it ended
# and how many checks it made, not by whether any passed. The rows that do not hang on the gate's
# answer to a corpus row always run; the corpus adds two for each real write both let through.
FIXED_CHECKS=500
[ "$RAN" = "$((pass + fail))" ] || { fail=$((fail + 1)); echo "FAIL the checks did not all report (said ${RAN:-nothing})"; }
[ "$PYRC" -eq 0 ] || { fail=$((fail + 1)); echo "FAIL the checks ended with exit $PYRC"; }
[ "$pass" -gt 0 ] && [ "${RAN:-0}" -ge "$FIXED_CHECKS" ] || { fail=$((fail + 1)); echo "FAIL only ${RAN:-0} checks ran, fewer than the $FIXED_CHECKS every run makes"; }
echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
