#!/usr/bin/env bash
# Tests for payload/hooks/lib/call-reading.py: one reading of a whole Bash call, and one table of
# what each program does with each word (claude-config#5081, phase 1). No live hook reads it yet.
#
# What this suite holds:
#   1. the reading: commands, words, quotes, redirections, and which command each heredoc is
#      handed to;
#   2. the table: which words of each program are read, written, text or code, and that an
#      option or a form it does not know makes the command unknown, never harmless;
#   3. the calls the gate is asked instead, and the forms that leave the call unread;
#   4. through the gate itself, over the 138 commands of call-reading-fixtures/corpus.txt: no real
#      write the gate refuses today is let through by the reading, and the text forms it is built
#      for are.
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
    ("k07", "export N=/w/payload; echo x > \"$N/a\"", "export N=/w/payload", "echo x > \"$N/a\""),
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


def ask(command):
    call = {"tool_name": "Bash", "session_id": "11111111-aaaa-4bbb-8ccc-000000000001", "cwd": DEV,
            "hook_event_name": "PreToolUse", "tool_input": {"command": command}}
    p = subprocess.run(["bash", HOOK], input=json.dumps(call).encode(), stdout=subprocess.PIPE,
                       stderr=subprocess.PIPE, env=env, cwd=DEV, timeout=120)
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
FIXED_CHECKS=135
[ "$RAN" = "$((pass + fail))" ] || { fail=$((fail + 1)); echo "FAIL the checks did not all report (said ${RAN:-nothing})"; }
[ "$PYRC" -eq 0 ] || { fail=$((fail + 1)); echo "FAIL the checks ended with exit $PYRC"; }
[ "$pass" -gt 0 ] && [ "${RAN:-0}" -ge "$FIXED_CHECKS" ] || { fail=$((fail + 1)); echo "FAIL only ${RAN:-0} checks ran, fewer than the $FIXED_CHECKS every run makes"; }
echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
