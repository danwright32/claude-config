#!/usr/bin/env bash
# The Python twin of lib/gh-allowance.sh starts the shell helper ONCE per Python process and sends
# every call to it (gh_allowance.py, lib/gh-allowance-serve.sh), since starting bash and reading the helper cost
# more than most of a call (claude-config#4977). This suite holds that for every Python file that
# calls GitHub through the twin, by driving each one's own gh path three times and counting the
# helper's starts with a bash on PATH that records each one; and it holds the served helper to what
# a command of its own gave: the same output, errors and exit, the caller's environment, folder and
# input, calls at once kept apart, a timeout ending the call's whole process group, and a helper
# that ends or stops answering failing loudly and at once, never a hang or a made up answer.
set -uo pipefail

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?
# Every wait on a condition gives up at the one ceiling only a hang reaches (lib/hang-wait.sh).
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/hang-wait.sh" || {
  echo "FAIL: $(basename "$0"): lib/hang-wait.sh is missing, so this suite's waits have no ceiling."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$DIR/lib/wall-yardstick.sh" || { echo "FAIL: $DIR/lib/wall-yardstick.sh could not be read, so the timed rows have no yardstick"; printf 'SUITE-RESULT passed=0 failed=1\n'; exit 1; }
. "$DIR/lib/checkout-of.sh" || { echo "FAIL: $DIR/lib/checkout-of.sh could not be read, so whether this is a checkout is not known"; printf 'SUITE-RESULT passed=0 failed=1\n'; exit 1; }
checkout_of "$DIR/.."
LIB="$DIR/lib/gh-allowance.sh"
WORKDIR="$(mktemp -d)"
trap 'rm -rf "$WORKDIR"' EXIT

pass=0; fail=0
ok(){ pass=$((pass + 1)); }
bad(){ fail=$((fail + 1)); echo "FAIL: $1"; }
check(){ if [[ "$3" == *"$2"* ]]; then ok; else bad "$1"; echo "  expected to contain: $2"; echo "  actual: ${3:0:2000}"; fi; }
check_eq(){ if [[ "$3" == "$2" ]]; then ok; else bad "$1 (expected '$2', got '${3:0:2000}')"; fi; }

for f in "$LIB" "$DIR/lib/gh_allowance.py"; do
  [ -f "$f" ] || { bad "#4977 $(basename "$f") exists"; printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"; exit 1; }
done

REAL_BASH="$(command -v bash)"
export REAL_BASH
mkdir -p "$WORKDIR/bin" "$WORKDIR/state" "$WORKDIR/checkpoints" "$WORKDIR/elsewhere"

# The bash every Python here starts: it records each start of the allowance helper, then is bash.
cat > "$WORKDIR/bin/bash" <<'SH'
#!/bin/sh
case "${1:-}" in */gh-allowance.sh|*/gh-allowance-serve.sh) printf '%s\n' "${1##*/} ${2:-}" >> "$HELPER_STARTS" ;; esac
exec "$REAL_BASH" "$@"
SH
chmod +x "$WORKDIR/bin/bash"

cat > "$WORKDIR/bin/gh" <<'GH'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$FAKE_LOG"
if [ "${GH_DEBUG:-}" = api ]; then
  printf '* Request at 2026-12-11\n< HTTP/2.0 200 OK\n< X-Ratelimit-Limit: 5000\n< X-Ratelimit-Remaining: 4000\n< X-Ratelimit-Reset: 1796938557\n< X-Ratelimit-Resource: core\n\n* Request took 1ms\n\n' >&2
fi
case "${2:-}" in
  echo/*) printf '{"args": "%s", "token": "%s", "pwd": "%s"}\n' "$*" "${GH_TOKEN:-}" "$(pwd -P)" ;;
  fail/*) printf 'part of an answer\n'; echo "gh: no such thing (HTTP 404)" >&2; exit 3 ;;
  hold/*) echo "$$" > "$HOLD_PID"; exec sleep 30 ;;
  latehold/*) sleep 1.5; echo "$$" > "$HOLD_PID"; exec sleep 30 ;;
  killgroup/*) kill -KILL 0 ;;
  stdin/*) printf 'in:'; cat ;;
  big/plain) cat "$BIG_OUT"; cat "$BIG_ERR.plain" >&2; exit 5 ;;
  big/*) cat "$BIG_OUT"; cat "$BIG_ERR" >&2; exit 5 ;;
  private/*) printf 'a private answer\n'; echo "$$" > "$HOLD_PID"; exec sleep 30 ;;
  detach/*)
    [ -z "${LEAVE_LATE:-}" ] || sleep "$LEAVE_LATE"
    python3 -B "$LEAVE_BEHIND" 2>/dev/null
    printf 'left one behind\n'
    [ "$2" != detach/hold ] || exec sleep 30 ;;
  *) echo '[]' ;;
esac
GH
chmod +x "$WORKDIR/bin/gh"

cat > "$WORKDIR/leave-behind.py" <<'PY'
import os, time
r, w = os.pipe()
if os.fork():
    os.read(r, 1)
    raise SystemExit
os.setsid()
with open(os.environ["LEFT_PID"] + ".new", "w") as fh:
    fh.write(str(os.getpid()))
os.rename(os.environ["LEFT_PID"] + ".new", os.environ["LEFT_PID"])
os.write(w, b"1")
end = time.monotonic() + 2 * float(os.environ["HANG_LIMIT"])
while time.monotonic() < end and os.path.exists(os.environ["LEFT_PID"]):
    time.sleep(0.05)
PY
export LEAVE_BEHIND="$WORKDIR/leave-behind.py" LEFT_PID="$WORKDIR/left.pid"
export BIG_OUT="$WORKDIR/big.out" BIG_ERR="$WORKDIR/big.err"
python3 -B - "$BIG_OUT" "$BIG_ERR" <<'PY'
import sys
for path, lines, words in ((sys.argv[1], 60000, b"caf\xc3\xa9 \xff\xfe\x80 not utf 8\r\n"),
                           (sys.argv[2], 6000, b"caf\xc3\xa9 \xff\xfe\x80 not utf 8\r\n"),
                           (sys.argv[2] + ".plain", 6000, b"words that are all ascii\n")):
    with open(path, "wb") as fh:
        for i in range(lines):
            fh.write(b"line %d " % i + words)
PY

export PATH="$WORKDIR/bin:$PATH"
mkdir -p "$WORKDIR/tmp"
export TMPDIR="$WORKDIR/tmp"
export HELPER_STARTS="$WORKDIR/starts" FAKE_LOG="$WORKDIR/log" HOLD_PID="$WORKDIR/hold.pid"
export GH_ALLOWANCE_STATE_DIR="$WORKDIR/state" GH_ALLOWANCE_CHECKPOINT_DIR="$WORKDIR/checkpoints"
export GH_ALLOWANCE_NOW=1796938000
unset GHA_RUN GHA_CHECKPOINT GH_ALLOWANCE_FLOOR GH_ALLOWANCE_WAIT GH_ALLOWANCE_RETRIES GH_ALLOWANCE_NOTICE_FD GH_ALLOWANCE_KILL_AT GHA_CKPT_OWNER GH_ALLOWANCE_HELPER_LIMIT GH_TOKEN 2>/dev/null || true
fresh(){ : > "$HELPER_STARTS"; : > "$FAKE_LOG"; rm -f "$HOLD_PID"; }
starts(){ awk 'END { print NR }' "$HELPER_STARTS"; }
asked(){ awk 'END { print NR }' "$FAKE_LOG"; }
# Read once the scenario's Python has exited, so a folder here outlived the process that made it.
# It is cleared after, so each scenario's check is about that scenario alone.
leftover(){
  local left
  left="$(ls -A "$TMPDIR")"
  check_eq "#5037 $1: no gh-allowance folder outlived the Python process that made it" "" "$left"
  [ -z "$left" ] || rm -rf "${TMPDIR:?}"/*
}

# The rm the helper's own cleanup runs (the one naming helper.log), on PATH for two scenarios only.
# HOLD_RM=gone holds it, when the Python process PY_PID has already exited, until the suite has read
# TMPDIR and released it; HOLD_RM=always holds it until released whatever. Held, the folder is
# still there when the suite reads TMPDIR unless Python waited for the cleanup or did it itself.
mkdir -p "$WORKDIR/holdbin"
export HANG_WAIT_LIB="$DIR/lib/hang-wait.sh"
printf '#!%s\n' "$REAL_BASH" > "$WORKDIR/holdbin/rm"
cat >> "$WORKDIR/holdbin/rm" <<'SH'
case " $* " in
  *"/helper.log "*)
    if [ "${HOLD_RM:-}" = always ] || { [ "${HOLD_RM:-}" = gone ] && ! kill -0 "${PY_PID:-}" 2>/dev/null; }; then
      echo "$$" > "$RM_HELD"
      # Released by the suite, or let go when the suite's folder is gone.
      . "$HANG_WAIT_LIB" && hang_wait '[ -e "$RM_RELEASE" ] || [ ! -d "${RM_RELEASE%/*}" ]' 0.05
    fi ;;
esac
exec /bin/rm "$@"
SH
chmod +x "$WORKDIR/holdbin/rm"
export RM_RELEASE="$WORKDIR/rm-released" RM_HELD="$WORKDIR/rm-held.pid"
# Lets a held rm go and waits for it to end, so none outlives its scenario or the suite.
release_rm(){
  local pid
  : > "$RM_RELEASE"
  pid="$(cat "$RM_HELD" 2>/dev/null)"
  [ -n "$pid" ] || return 0
  hang_wait '! kill -0 "$pid" 2>/dev/null' 0.05 || bad "#5037 a held rm ended once released (pid $pid)"
  rm -f "$RM_HELD"
}

# =================================================================================================
# 1. Each Python caller's own gh path, three calls in one process, starts the helper once.
# =================================================================================================
cat > "$WORKDIR/callers.py" <<'PY'
import importlib.util, os, subprocess, sys
sys.dont_write_bytecode = True
root, mode = sys.argv[1], sys.argv[2]


def load(rel, name):
    spec = importlib.util.spec_from_file_location(name, os.path.join(root, rel))
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


if mode == "control":
    # Two helpers started by hand, as the twin once did for every call: the count must say two.
    helper = os.path.join(root, "payload", "hooks", "lib", "gh-allowance.sh")
    for _ in range(2):
        subprocess.run(["bash", helper, "floor", "5000"], capture_output=True)
    print("control done")
elif mode == "automode_environment":
    m = load("payload/hooks/lib/automode_environment.py", "automode_environment")
    for _ in range(3):
        print(m._gh(["api", "repos/a/b"]).returncode)
elif mode == "match-open-issues":
    m = load("payload/hooks/lib/match-open-issues.py", "match_open_issues")
    for _ in range(3):
        print(m.gh_list(["gh", "issue", "list", "--json", "number"], os.getcwd(), 30)[1:])
elif mode == "posted-text-scan":
    m = load("payload/hooks/lib/posted-text-scan.py", "posted_text_scan")
    reader = m.Reader(100)
    for _ in range(3):
        print(reader.gh(["gh", "api", "repos/a/b/pulls"], "the pull requests").strip())
elif mode == "score_github":
    m = load("payload/skills/design-rounds/score/score_github.py", "score_github")
    hub = m.GitHub(floor=True)
    for _ in range(3):
        print(hub.api("repos/a/b/issues", "a/b"))
elif mode == "old-pull-requests":
    m = load("payload/skills/next-issue/old-pull-requests.py", "old_pull_requests")
    for _ in range(3):
        print(m.gh(["api", "repos/a/b/pulls"]).strip())
elif mode == "merge_check":
    m = load("payload/skills/verification-guides/scripts/merge_check.py", "merge_check")
    for _ in range(3):
        print(m._gh(["api", "repos/a/b/pulls"])[1].strip())
elif mode == "gate-cost-refit":
    m = load("tools/gate-cost-refit.py", "gate_cost_refit")
    run = m.allowance_gh()
    for _ in range(3):
        print(run(["api", "repos/a/b/actions/runs"]).returncode)
elif mode == "twin":
    sys.path.insert(0, os.path.join(root, "payload", "hooks", "lib"))
    import gh_allowance as g
    print(g.floor(5000), g.run(["api", "x"]).returncode, g.run(["api", "y"]).returncode, g.failed())
    print(g.checkpoint_open("one-helper", "k"), g.checkpoint_value("now", "7"), g.replays())
    g.checkpoint_close()
    print("twin done")
PY
if [ "$checkout_is" = found ]; then
ROOT="$checkout_said"
fresh
out="$(python3 -B "$WORKDIR/callers.py" "$ROOT" control 2>&1)"
check_eq "#4977 control: the recording bash counts two helpers started by hand as two" "control done|2" "$out|$(starts)"
leftover "control"

for caller in automode_environment match-open-issues posted-text-scan score_github old-pull-requests merge_check gate-cost-refit; do
  fresh
  out="$(python3 -B "$WORKDIR/callers.py" "$ROOT" "$caller" 2>&1)"; rc=$?
  check_eq "#4977 $caller: its gh path ran, asking GitHub three times" "0|3" "$rc|$(asked)"
  [ "$rc" = 0 ] || echo "  output: ${out:0:1500}"
  check_eq "#4977 $caller: ... and started the allowance helper once, never once a call" "1" "$(starts)"
  leftover "$caller"
done

fresh
out="$(python3 -B "$WORKDIR/callers.py" "$ROOT" twin 2>&1)"
check "#4977 the twin's floor, calls, failed and checkpoint all ran" "twin done" "$out"
check_eq "#4977 ... asking GitHub twice" "2" "$(asked)"
check_eq "#4977 ... through one helper" "1" "$(starts)"
leftover "twin"

# Every Python file that calls GitHub through the twin is driven above, so a new one cannot start
# a shell per call unseen.
# Only the folders the repository's code lives in, so the copies in worktrees beside them are never
# counted. Listing the whole tree would make this a whole tree scanner, run on every push.
pyfiles="$(cd "$ROOT" && grep -rlE 'gh_allowance\.run\(' --include='*.py' payload tools tests 2>/dev/null | sort -u)"
callers=""
while IFS= read -r f; do
  case "$f" in ''|*/gh_allowance.py) continue ;; esac
  callers="$callers$f "
done <<PYFILES
$pyfiles
PYFILES
check_eq "#4977 every Python caller of gh_allowance.run is driven by this suite" \
  "payload/hooks/lib/automode_environment.py payload/hooks/lib/match-open-issues.py payload/hooks/lib/posted-text-scan.py payload/skills/design-rounds/score/score_github.py payload/skills/next-issue/old-pull-requests.py payload/skills/verification-guides/scripts/merge_check.py tools/gate-cost-refit.py " \
  "$callers"
elif [ "$checkout_is" = elsewhere ]; then
  checkout_unmeasured "each Python caller's own gh path"
else
  bad "#5299 each Python caller's own gh path is driven: $(checkout_unread)"
fi

# =================================================================================================
# 2. The served helper gives what a command of its own gave, and fails loudly.
# =================================================================================================
cat > "$WORKDIR/served.py" <<'PY'
import os, select, signal, stat, subprocess, sys, threading, time
sys.dont_write_bytecode = True
lib, mode = sys.argv[1], sys.argv[2]
sys.path.insert(0, lib)
if os.environ.get("NO_KQUEUE") and hasattr(select, "kqueue"):
    del select.kqueue
import gh_allowance as g
import wall_yardstick as wy
HELPER = os.path.join(lib, "gh-allowance.sh")


def judged(verdict):
    print("judged:", verdict[1])
    return verdict[0]


def alive(pid):
    try:
        os.kill(pid, 0)
    except OSError:
        return False
    return True


def wait_for(path, bound=20):
    end = time.monotonic() + bound
    while not os.path.exists(path) and time.monotonic() < end:
        time.sleep(0.02)
    with open(path) as fh:
        return int(fh.read().strip())


def short_limit():
    """From here on, the helper limit SHORT_HELPER_LIMIT names, when it names one. A scenario that
    tests a short limit calls this after the call that starts the helper, which is then bounded by
    the usual limit: a short one there judges how fast a loaded machine starts bash and the helper,
    not the code (claude-config#5043)."""
    if os.environ.get("SHORT_HELPER_LIMIT"):
        os.environ["GH_ALLOWANCE_HELPER_LIMIT"] = os.environ["SHORT_HELPER_LIMIT"]


def hold_after_go(h, until):
    real_wait = h._wait

    def wait(key, words, by):
        got = real_wait(key, words, by)
        if "go" in words:
            until.wait(float(os.environ["HANG_LIMIT"]))
        return got
    h._wait = wait


if mode == "parity":
    # Each call as a command of its own, then through the served twin: the same three things.
    for words in (["api", "x"], ["api", "fail/x"], ["api", "echo/x"]):
        own = subprocess.run(["bash", HELPER, "call"] + words, capture_output=True, start_new_session=True)
        served = g.run(words, text=False)
        same = (own.returncode, own.stdout, own.stderr) == (served.returncode, served.stdout, served.stderr)
        print(" ".join(words), "same" if same else "DIFFERENT %r %r" % ((own.returncode, own.stdout, own.stderr),
                                                                      (served.returncode, served.stdout, served.stderr)))
    t = g.run(["api", "fail/x"], errors="replace")
    print("text", t.returncode, repr(t.stdout), repr(t.stderr.strip()))
elif mode == "big":
    printed, erred, plain = [open(p, "rb").read() for p in (os.environ["BIG_OUT"], os.environ["BIG_ERR"],
                                                            os.environ["BIG_ERR"] + ".plain")]
    for words, errors in ((["api", "big/plain"], plain), (["api", "big/plain", "-X", "POST"], plain),
                          (["config", "big/x"], erred)):
        own = subprocess.run(["bash", HELPER, "call"] + words, capture_output=True, start_new_session=True)
        served = g.run(words, text=False)
        print(" ".join(words), "exit", served.returncode, "output whole:", served.stdout == printed,
              "errors whole:", served.stderr == errors and len(errors) > 131072, "same as its own command:",
              (own.returncode, own.stdout, own.stderr) == (served.returncode, served.stdout, served.stderr))
    asks = printed[:1500000]
    print("input whole:", g.run(["api", "stdin/x", "-X", "POST"], input=asks, text=False).stdout == b"in:" + asks)
elif mode in ("close-held", "left-behind", "left-behind-timed-out"):
    g.run(["api", "x"])
    said, held, real_close = [], [], os.close
    word, kw = {"close-held": ("echo/x", {}), "left-behind": ("detach/x", {}),
                "left-behind-timed-out": ("detach/hold", {"timeout": 1})}[mode]

    def close(fd):
        if stat.S_ISFIFO(os.fstat(fd).st_mode):
            held.append(fd)
            threading.Event().wait()
        real_close(fd)

    def calling():
        try:
            r = g.run(["api", word, "-X", "POST"], **kw)
            said.append("answered %d %s" % (r.returncode, r.stdout.strip()[:60]))
        except subprocess.TimeoutExpired:
            said.append("TimeoutExpired")
    if mode == "close-held":
        os.close = close
    if mode == "left-behind-timed-out":
        short_limit()
    limit, spent, base = float(os.environ["HANG_LIMIT"]), 0, os.environ["LEFT_PID"]
    while True:
        os.environ["LEFT_PID"] = "%s.%d" % (base, spent)
        t = threading.Thread(target=calling, daemon=True)
        t.start()
        t.join(limit)
        spent += kw.get("timeout", 0)
        if (mode != "left-behind-timed-out" or t.is_alive() or os.path.exists(os.environ["LEFT_PID"])
                or spent + kw["timeout"] * 2 > limit):
            break
        kw["timeout"] *= 2
        said.clear()
    os.close = real_close
    print("call ended:", not t.is_alive(), said, "closes held:", len(held))
    if mode != "close-held":
        left = wait_for(os.environ["LEFT_PID"])
        print("what it left behind still going:", alive(left))
        os.remove(os.environ["LEFT_PID"])
elif mode == "on-disk":
    g.run(["api", "x"])
    h = g._state["helper"]
    real_send = h._send

    def named():
        got = []
        for name in sorted(os.listdir(h.dir)):
            if name[0].isdigit():
                m = os.stat(os.path.join(h.dir, name)).st_mode
                got.append("%s %s %o" % (name.split(".")[1], "file" if stat.S_ISREG(m) else "other", stat.S_IMODE(m)))
        return got

    def send(fields):
        if fields[0] == b"call":
            print("named as the call is asked:", named())
        real_send(fields)
    h._send = send
    print("folder %o" % stat.S_IMODE(os.stat(h.dir).st_mode))
    looked = threading.Event()
    hold_after_go(h, looked)
    t = threading.Thread(target=lambda: g.run(["api", "private/x", "-X", "POST"], input="q"), daemon=True)
    t.start()
    pid = wait_for(os.environ["HOLD_PID"])
    print("named once it has printed:", named())
    looked.set()
    os.kill(pid, signal.SIGKILL)
    t.join(float(os.environ["HANG_LIMIT"]))
    print("named once it has ended:", named())
elif mode in ("script-killed", "script-and-helper-killed"):
    g.run(["api", "x"])
    pids = [os.getpid()]
    hold_after_go(g._state["helper"], threading.Event())
    if mode == "script-and-helper-killed":
        pids.append(g._state["helper"].proc.pid)
    threading.Thread(target=lambda: g.run(["api", "private/x", "-X", "POST"]), daemon=True).start()
    wait_for(os.environ["HOLD_PID"])
    if mode == "script-and-helper-killed":
        os.kill(pids[1], signal.SIGSTOP)
    print("held, then killed", flush=True)
    subprocess.Popen(["/bin/kill", "-KILL"] + [str(p) for p in pids])
    time.sleep(float(os.environ["HANG_LIMIT"]))
    print("never killed")
elif mode == "env":
    a = g.run(["api", "echo/a"], env=dict(os.environ, GH_TOKEN="t1"), cwd=sys.argv[3])
    b = g.run(["api", "echo/b"])
    print(a.stdout.strip())
    print(b.stdout.strip())
    os.chdir(sys.argv[3])
    print(g.run(["api", "echo/c"]).stdout.strip())
    try:
        g.run(["api", "x"], cwd=os.path.join(sys.argv[3], "not-there"))
    except FileNotFoundError:
        print("missing folder: FileNotFoundError")
elif mode == "universal":
    # Text unless every one of text, universal_newlines, encoding and errors says otherwise, as
    # subprocess reads them, with text on unless the caller turns it off.
    for kw in ({"universal_newlines": True}, {"universal_newlines": False},
               {"text": False, "universal_newlines": True}, {"text": False, "universal_newlines": False}):
        try:
            r = g.run(["api", "x"], **kw)
            print(sorted(kw.items()), type(r.stdout).__name__, type(r.stderr).__name__)
        except Exception as e:
            print(sorted(kw.items()), "raised", type(e).__name__, e)
elif mode in ("helper-ends-whole", "helper-refuses"):
    g.run(["api", "x"])
    h = g._state["helper"]
    if mode == "helper-ends-whole":
        # Its requests end, so it stops as it would when this process exits, and removes its folder.
        h.proc.stdin.close()
    else:
        h._send([b"nonsense"])
    end = time.monotonic() + 10
    while h.dead is None and time.monotonic() < end:
        time.sleep(0.02)
    print("helper ended:", h.dead is not None)
    start = wy.begin("helper-ended-call")
    try:
        g.run(["api", "x"])
        print("answered")
    except g.HelperFailed as e:
        print("HelperFailed within bound:", judged(wy.within(start, 5, 30, "a call after the helper ended whole")), str(e)[:400])
elif mode == "folder-gone":
    # What a call starting while the helper ends whole meets: its folder already removed.
    import shutil
    g.run(["api", "x"])
    shutil.rmtree(g._state["helper"].dir)
    start = wy.begin("folder-gone-call")
    try:
        g.run(["api", "x"])
        print("answered")
    except g.HelperFailed as e:
        print("HelperFailed within bound:", judged(wy.within(start, 5, 30, "a call after the helper's folder was removed")), str(e)[:400])
    except OSError as e:
        print("raised", type(e).__name__, e)
elif mode == "stdin":
    print(g.run(["api", "stdin/x"], input="hello").stdout)
    print(g.run(["api", "stdin/x"], stdin=subprocess.DEVNULL).stdout)
elif mode == "stdin-inherit":
    print(g.run(["api", "stdin/x"]).stdout)
elif mode == "threads":
    got = {}

    def one(i):
        got[i] = g.run(["api", "echo/%d" % i]).stdout
    ts = [threading.Thread(target=one, args=(i,)) for i in range(6)]
    for t in ts:
        t.start()
    for t in ts:
        t.join(60)
    print("kept apart" if all('"args": "api echo/%d"' % i in got.get(i, "") for i in range(6)) else "MIXED %r" % got)
elif mode == "timeout":
    # The timeout counts from the request, so on a loaded machine it can end the call before gh has
    # written its pid, and then there is no gh to have killed (claude-config#5043). The call has
    # been reaped by the time TimeoutExpired is raised, so a pid file absent then is never written:
    # that try is made again with twice the timeout, while the tries' timeouts together stay within
    # the hang ceiling, and the try judged is the first whose gh was running when its call timed out.
    hold, limit, t, spent, pid = os.environ["HOLD_PID"], float(os.environ["HANG_LIMIT"]), 1, 0, None
    while pid is None:
        if os.path.exists(hold):
            os.remove(hold)
        try:
            g.run(["api", os.environ.get("HOLD_WORD", "hold") + "/x"], timeout=t)
            print("no timeout")
            break
        except subprocess.TimeoutExpired as e:
            named = e.timeout
            kill_from = wy.begin("gh-killed-after-timeout")
        spent += t
        try:
            with open(hold) as fh:
                pid = int(fh.read().strip())
        except (OSError, ValueError):
            if spent + t * 2 > limit:
                print("gh had not started when any call timed out, the last after %g seconds" % t)
                break
            t *= 2
    if pid is not None:
        print("TimeoutExpired after the timeout given" if named == t
              else "TimeoutExpired naming %r, not the timeout given, %r" % (named, t))
        end = time.monotonic() + 10
        while alive(pid) and time.monotonic() < end:
            time.sleep(0.02)
        print("gh killed:", not alive(pid), "within bound:", judged(wy.within(kill_from, 15, None, "gh killed after its call timed out")))
        print("next call", g.run(["api", "x"]).returncode)
elif mode == "killgroup":
    own = subprocess.run(["bash", HELPER, "call", "api", "killgroup/x"], capture_output=True, start_new_session=True)
    print("own", own.returncode, "served", g.run(["api", "killgroup/x"]).returncode, "next", g.run(["api", "x"]).returncode)
elif mode == "helper-killed":
    g.run(["api", "x"])
    short_limit()
    h = g._state["helper"]
    os.kill(h.proc.pid, signal.SIGKILL)
    h.proc.wait()
    for n in (1, 2):
        start = wy.begin("dead-helper-call-%d" % n)
        try:
            r = g.run(["api", "x"])
            print("call", n, "answered", r.returncode)
        except g.HelperFailed as e:
            print("call", n, "HelperFailed", isinstance(e, OSError), judged(wy.within(start, 10)), str(e)[:120])
    print("asked", sum(1 for _ in open(os.environ["FAKE_LOG"])))
elif mode == "helper-killed-mid-call":
    said = []

    def holding():
        try:
            said.append("answered %s" % g.run(["api", "hold/x"]).returncode)
        except g.HelperFailed as e:
            said.append("HelperFailed: " + str(e)[:80])
    t = threading.Thread(target=holding)
    t.start()
    pid = wait_for(os.environ["HOLD_PID"])
    os.kill(g._state["helper"].proc.pid, signal.SIGKILL)
    t.join(20)
    print("call ended:", not t.is_alive(), said)
    end = time.monotonic() + 10
    while alive(pid) and time.monotonic() < end:
        time.sleep(0.02)
    print("gh killed:", not alive(pid))
elif mode == "helper-stuck":
    g.run(["api", "x"])
    short_limit()
    h = g._state["helper"]
    os.kill(h.proc.pid, signal.SIGSTOP)
    start = wy.begin("asked-helper-call")
    try:
        g.run(["api", "x"])
        print("answered")
    except g.HelperFailed as e:
        print("HelperFailed within bound:", judged(wy.within(start, 10)), str(e)[:400])
    h.proc.wait(10)
    print("helper ended:", h.proc.poll() is not None)
elif mode == "hung-helper-gone":
    planted, asked = sys.argv[3] == "kill-does-nothing", []
    g.run(["api", "x"])
    short_limit()
    h = g._state["helper"]
    real_kill = g._kill

    def recorded(pid):
        asked.append(pid)
        if not planted:
            real_kill(pid)
    g._kill = recorded
    os.kill(h.proc.pid, signal.SIGSTOP)
    try:
        g.run(["api", "x"])
        print("answered")
    except g.HelperFailed:
        print("HelperFailed, kill asked for the helper:", h.proc.pid in asked, end=", ")
    try:
        h.proc.wait(0 if planted else float(os.environ["HANG_LIMIT"]))
        print("hung helper gone: True", end=", ")
    except subprocess.TimeoutExpired:
        print("hung helper gone: False", end=", ")
    finally:
        g._kill = real_kill
        if h.proc.poll() is None:
            os.killpg(h.proc.pid, signal.SIGKILL)
        h.proc.wait()
    print("left running:", alive(h.proc.pid))
elif mode == "end-between-check-and-files":
    g.run(["api", "x"])
    h = g._state["helper"]
    caller = threading.current_thread()
    listed, made, killed = threading.Event(), threading.Event(), []
    real_listdir, real_open = os.listdir, os.open

    def listdir_stand_in(path):
        names = real_listdir(path)
        if path == h.dir and threading.current_thread() is not caller:
            listed.set()
            made.wait(10)
        return names

    def open_stand_in(path, flags, *a, **kw):
        making = bool(flags & os.O_CREAT) and os.path.dirname(os.fsdecode(path)) == h.dir
        if making and not killed:
            killed.append(True)
            os.kill(h.proc.pid, signal.SIGKILL)
            if not h.cond._is_owned():
                listed.wait(10)
        fd = real_open(path, flags, *a, **kw)
        if making:
            made.set()
        return fd
    os.listdir, os.open = listdir_stand_in, open_stand_in
    try:
        g.run(["api", "x"])
        print("answered")
    except g.HelperFailed as e:
        print("call HelperFailed:", str(e)[:80])
    except OSError as e:
        print("call raised", type(e).__name__, e)
    finally:
        os.listdir, os.open = real_listdir, real_open
    print("killed as its files were made:", bool(killed))
    print("ending done:", h.ended.wait(10))
    print("folder left:", os.path.isdir(h.dir), sorted(os.listdir(h.dir)) if os.path.isdir(h.dir) else [])
elif mode == "no-signal-after-reaped":
    # The helper ends whole, as it does at every exit, and the thread reading it reaps it before
    # ending it: its process group id is free for reuse from then, so nothing may be sent to it.
    g.run(["api", "x"])
    h = g._state["helper"]
    sent, real_killpg = [], os.killpg

    def killpg(pgid, sig):
        if pgid == h.proc.pid:
            sent.append("after reaped" if h.proc.returncode is not None else "while alive")
        return real_killpg(pgid, sig)
    os.killpg = killpg
    try:
        h.proc.stdin.close()
        print("ending done:", h.ended.wait(10))
    finally:
        os.killpg = real_killpg
    print("signals to the helper's group:", sent)
elif mode == "kill-while-reaping":
    # The helper is killed while the thread reading it is about to reap it: the kill lets the
    # reap in between its look at the helper and its signal wherever the code allows it.
    g.run(["api", "x"])
    h = g._state["helper"]
    lock = getattr(h, "reap_lock", None)
    entered, sent, real_killpg = threading.Event(), [], os.killpg

    def killpg(pgid, sig):
        if pgid == h.proc.pid and threading.current_thread().name == "ender":
            entered.set()
            # While the killer holds what the reap waits on, no reap can come, and waiting would
            # only wait out the bound.
            if lock is None or not lock._is_owned():
                end = time.monotonic() + 10
                while h.proc.returncode is None and time.monotonic() < end:
                    time.sleep(0.01)
            sent.append("after reaped" if h.proc.returncode is not None else "while alive")
        return real_killpg(pgid, sig)
    os.killpg = killpg
    ender = threading.Thread(target=h._end, args=("ended by the test",), name="ender")
    ender.start()
    print("kill started:", entered.wait(10))
    try:
        h.proc.stdin.close()
    except OSError:
        pass
    ender.join(20)
    os.killpg = real_killpg
    print("signals to the helper's group:", sent)
elif mode == "settle-past-limit":
    # Exit's wait for the cleanup runs out (the suite holds it): the helper is ended all the
    # same, and its ending marked done, so nothing waiting on it waits on.
    os.environ["PY_PID"] = str(os.getpid())
    g.run(["api", "x"])
    short_limit()
    h = g._state["helper"]
    g._settle()
    print("ending marked done:", h.ended.is_set(), "folder left:", os.path.isdir(h.dir))
elif mode == "send-after-close":
    # A call still going when exit closes the helper's requests sends after the close, once the
    # system has handed the closed descriptor's number to another file.
    g.run(["api", "x"])
    h = g._state["helper"]
    paused, go, said, real_b = threading.Event(), threading.Event(), [], g._b

    def b(s):
        if threading.current_thread().name == "late call" and not paused.is_set():
            paused.set()
            go.wait(20)
        return real_b(s)

    def late():
        try:
            said.append("answered %s" % g.run(["api", "x"]).returncode)
        except g.HelperFailed:
            said.append("HelperFailed")
        except OSError as e:
            said.append("raised %s" % type(e).__name__)
    g._b = b
    t = threading.Thread(target=late, name="late call", daemon=True)
    t.start()
    print("call paused before sending:", paused.wait(20))
    number = h.w
    g._settle()
    fd = os.open(sys.argv[3], os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
    if fd != number:
        os.dup2(fd, number)
        os.close(fd)
    go.set()
    t.join(20)
    g._b = real_b
    print("late call:", said)
    print("bytes sent to the file now holding that number:", os.path.getsize(sys.argv[3]))
elif mode == "exit-held":
    # The helper's cleanup is held by the suite's rm; this process only makes a call and exits.
    os.environ["PY_PID"] = str(os.getpid())
    print("call", g.run(["api", "x"]).returncode, "exit-held done")
    if os.environ.get("SHORT_HELPER_LIMIT"):
        short_limit()
PY
served(){
  local said rc
  said="$(python3 -B "$WORKDIR/served.py" "$DIR/lib" "$@" 2>&1)"; rc=$?
  printf '%s\n' "$said" | grep '^SUITE-PART-UNMEASURED' >&2
  printf '%s\n' "$said"
  return "$rc"
}

fresh
out="$(served parity)"
check "#4977 a read over the floor: the same output, errors and exit as a command of its own" "api x same" "$out"
check "#4977 a call gh fails: the same partial output, gh's own error and its exit" "api fail/x same" "$out"
check "#4977 an answer naming the call's arguments: the same" "api echo/x same" "$out"
check "#4977 text mode decodes as subprocess does" "text 3 'part of an answer\n' 'gh: no such thing (HTTP 404)'" "$out"
leftover "parity"

fresh
out="$(served env "$WORKDIR/elsewhere")"
here="$(cd "$WORKDIR/elsewhere" && pwd -P)"
check "#4977 a call takes the caller's environment and folder" "\"args\": \"api echo/a\", \"token\": \"t1\", \"pwd\": \"$here\"" "$out"
check "#4977 ... and the next call has neither" "\"args\": \"api echo/b\", \"token\": \"\", \"pwd\": \"$(pwd -P)\"" "$out"
check "#4977 a call runs in the folder the process is in now, not the one it started the helper in" "\"args\": \"api echo/c\", \"token\": \"\", \"pwd\": \"$here\"" "$out"
check "#4977 a folder that is not there raises as subprocess does" "missing folder: FileNotFoundError" "$out"
leftover "env"

fresh
out="$(served universal)"
check "#4977 universal_newlines=True gives text, as subprocess does" "[('universal_newlines', True)] str str" "$out"
check "#4977 universal_newlines=False leaves text on, as text defaults to on" "[('universal_newlines', False)] str str" "$out"
check "#4977 text off with universal_newlines on gives text" "[('text', False), ('universal_newlines', True)] str str" "$out"
check "#4977 text and universal_newlines both off give bytes" "[('text', False), ('universal_newlines', False)] bytes bytes" "$out"
leftover "universal"

fresh
wall_begin helper-ends-whole
out="$(served helper-ends-whole)"
wall_within 20 30; ends_whole_rc=$?
check "#4977 a helper that ends whole, folder and all, is seen to end" "helper ended: True" "$out"
check "#4977 ... and the next call fails loudly at once rather than waiting out the limit" "HelperFailed within bound: True the GitHub allowance helper" "$out"
check_eq "#4977 ... and the process exits without waiting out the limit ($WALL_SAID)" "yes" "$([ "$ends_whole_rc" = 0 ] && echo yes)"
leftover "helper-ends-whole"

fresh
out="$(served helper-refuses)"
check "#4977 a helper that refuses a request ends, and the next call fails loudly at once" "HelperFailed within bound: True the GitHub allowance helper" "$out"
check "#4977 ... with what the helper said about it" "It said: gh-allowance: serve was sent 'nonsense', which is not a request, so it stops." "$out"
leftover "helper-refuses"

fresh
out="$(served folder-gone)"
check "#4977 a call that finds the helper's folder gone fails with HelperFailed, not a missing file" "HelperFailed within bound: True the GitHub allowance helper" "$out"
check "#4977 ... saying so" "removed the folder its calls use" "$out"
leftover "folder-gone"

fresh
out="$(served stdin)"
check_eq "#4977 input reaches gh, and DEVNULL gives it none" $'in:hello\nin:' "$out"
leftover "stdin"

fresh
out="$(printf 'from the caller' | served stdin-inherit)"
check_eq "#4977 with no stdin named, gh reads the Python process's own, as before" "in:from the caller" "$out"
leftover "stdin-inherit"

fresh
out="$(served threads)"
check_eq "#4977 six calls at once each get their own answer" "kept apart" "$out"
check_eq "#4977 ... through one helper" "1" "$(starts)"
leftover "threads"

fresh
out="$(HANG_LIMIT="$HANG_S" served timeout)"
check "#4977 a call past its timeout raises TimeoutExpired" "TimeoutExpired after the timeout given" "$out"
check "#4977 ... with gh, in the call's process group, killed" "gh killed: True within bound: True" "$out"
check "#4977 ... and the helper answers the next call" "next call 0" "$out"
leftover "timeout"
# A gh that has not started when its call times out, as on a loaded machine, is not judged killed
# or alive: the scenario waits for a try whose gh was running.
fresh
out="$(HOLD_WORD=latehold HANG_LIMIT="$HANG_S" served timeout)"
check "#5043 a call whose gh starts after its first timeout is tried again until gh is running, then judged" "TimeoutExpired after the timeout given" "$out"
check "#5043 ... and that gh is killed in the call's process group" "gh killed: True within bound: True" "$out"
check "#5043 ... and the helper answers the next call" "next call 0" "$out"
leftover "timeout, gh late"

fresh
out="$(served killgroup)"
check_eq "#4977 a call killed by a signal gives the same negative exit as a command of its own, and the helper goes on" "own -9 served -9 next 0" "$out"
leftover "killgroup"

fresh
out="$(SHORT_HELPER_LIMIT=2 served helper-killed)"
check "#4977 the helper ended: the next call raises HelperFailed, an OSError, at once" "call 1 HelperFailed True True the GitHub allowance helper" "$out"
check "#4977 ... and so does every later call: it is not started again" "call 2 HelperFailed True True" "$out"
check "#4977 ... and neither asked GitHub" "asked 1" "$out"
check_eq "#4977 ... one helper was started in all" "1" "$(starts)"
leftover "helper-killed"

fresh
out="$(served helper-killed-mid-call)"
check "#4977 the helper ended during a call: the call ends with HelperFailed, not when gh would have" "call ended: True ['HelperFailed: the GitHub allowance helper" "$out"
check "#4977 ... and the call's gh is killed" "gh killed: True" "$out"
leftover "helper-killed-mid-call"

fresh
out="$(SHORT_HELPER_LIMIT=1 served helper-stuck)"
check "#4977 a helper that stops answering fails the call within GH_ALLOWANCE_HELPER_LIMIT" "HelperFailed within bound: True" "$out"
check "#4977 ... naming the limit" "did not start a call within 1 seconds" "$out"
check "#4977 ... and is ended" "helper ended: True" "$out"
leftover "helper-stuck"

fresh
out="$(SHORT_HELPER_LIMIT=1 HANG_LIMIT="$HANG_S" served hung-helper-gone kill-as-shipped)"
check "#5299 a helper that hangs is killed by its process group once a call gives up on it, and is gone" "HelperFailed, kill asked for the helper: True, hung helper gone: True, left running: False" "$out"
leftover "hung-helper-gone"

fresh
out="$(SHORT_HELPER_LIMIT=1 served hung-helper-gone kill-does-nothing)"
check "#5299 ... and with a kill that does nothing the same reading finds the hung helper still there" "HelperFailed, kill asked for the helper: True, hung helper gone: False, left running: False" "$out"
leftover "hung-helper-gone, with a kill that does nothing"

fresh
out="$(served end-between-check-and-files)"
check "#5037 the helper is ended as a call makes its files" "killed as its files were made: True" "$out"
check "#5037 the helper ending as a call starts: the call fails with HelperFailed" "call HelperFailed: the GitHub allowance helper" "$out"
check "#5037 ... and its ending removes the folder, the call's files made in it or not" "folder left: False []" "$out"
leftover "end-between-check-and-files"

fresh
out="$(HANG_LIMIT="$HANG_S" served close-held)"
check "#5933 a close of a named pipe that never returns cannot hold a finished call" "call ended: True ['answered 0 {\"args\": \"api echo/x -X POST" "$out"
check "#5933 ... since a call closes none" "closes held: 0" "$out"
leftover "close-held"

no_kqueue="exit seen by looking"
for exit_seen in "exit seen by the system" "$no_kqueue"; do
  looking=""
  [ "$exit_seen" != "$no_kqueue" ] || looking=1

  fresh; rm -f "$LEFT_PID"
  out="$(NO_KQUEUE="$looking" HANG_LIMIT="$HANG_S" served left-behind)"
  check "#5933 $exit_seen: a call ends with its own command, not with a process it left holding its output" "call ended: True ['answered 0 left one behind']" "$out"
  check "#5933 $exit_seen: ... which was still going" "what it left behind still going: True" "$out"
  leftover "left-behind, $exit_seen"

  fresh; rm -f "$LEFT_PID"
  out="$(NO_KQUEUE="$looking" SHORT_HELPER_LIMIT=20 HANG_LIMIT="$HANG_S" served left-behind-timed-out)"
  check "#5933 $exit_seen: a call past its timeout ends, whatever it left holding its output" "call ended: True ['TimeoutExpired']" "$out"
  check "#5933 $exit_seen: ... which was still going" "what it left behind still going: True" "$out"
  leftover "left-behind-timed-out, $exit_seen"

  fresh
  out="$(NO_KQUEUE="$looking" served big)"
  check "#5933 $exit_seen: a read past a pipe's buffer, not all UTF-8, arrives whole and apart, with its exit" "api big/plain exit 5 output whole: True errors whole: True same as its own command: True" "$out"
  check "#5933 $exit_seen: ... and so does a write's answer" "api big/plain -X POST exit 5 output whole: True errors whole: True same as its own command: True" "$out"
  check "#5933 $exit_seen: ... and errors that are not all UTF-8" "config big/x exit 5 output whole: True errors whole: True same as its own command: True" "$out"
  check "#5933 $exit_seen: ... and input past a pipe's buffer reaches gh whole" "input whole: True" "$out"
  leftover "big, $exit_seen"

  fresh
  out="$(NO_KQUEUE="$looking" served killgroup)"
  check_eq "#5933 $exit_seen: a killed call gives its negative exit, and the helper goes on" "own -9 served -9 next 0" "$out"
  leftover "killgroup, $exit_seen"
done

fresh; rm -f "$LEFT_PID"
out="$(LEAVE_LATE=1.5 SHORT_HELPER_LIMIT=20 HANG_LIMIT="$HANG_S" served left-behind-timed-out)"
check "#5933 a call timed out before it left anything behind is tried again until it has" "what it left behind still going: True" "$out"
check "#5933 ... and that try is the one judged" "call ended: True ['TimeoutExpired']" "$out"
leftover "left-behind-timed-out, late"

fresh
out="$(HANG_LIMIT="$HANG_S" served on-disk)"
check "#5933 a call's folder is this user's alone" "folder 700" "$out"
check "#5933 ... and so is each file made in it" "named as the call is asked: ['err file 600', 'in file 600', 'out file 600']" "$out"
check "#5933 no file has a name by the time the call prints" "named once it has printed: []" "$out"
check "#5933 ... or once it has ended" "named once it has ended: []" "$out"
leftover "on-disk"

fresh
out="$(HANG_LIMIT="$HANG_S" served script-killed)"
check "#5933 a script killed while its call held an answer" "held, then killed" "$out"
check_eq "#5933 ... was killed" "" "$(printf '%s\n' "$out" | grep 'never killed')"
hang_wait '[ -z "$(ls -A "$TMPDIR")" ]' 0.05
leftover "script-killed"

fresh
out="$(HANG_LIMIT="$HANG_S" served script-and-helper-killed)"
check "#5933 a script killed together with its helper while its call held an answer" "held, then killed" "$out"
check_eq "#5933 ... was killed" "" "$(printf '%s\n' "$out" | grep 'never killed')"
check_eq "#5933 ... leaves the folder, which its helper alone would have removed" "1" "$(ls -A "$TMPDIR" | awk 'END { print NR }')"
check_eq "#5933 ... and nothing the call printed in any file there" "" "$(find "$TMPDIR" -type f -exec grep -l 'a private answer' {} +)"
held_group="$(ps -o pgid= -p "$(cat "$HOLD_PID")" | tr -d ' ')"
[ -z "$held_group" ] || kill -KILL -- "-$held_group" 2>/dev/null
hang_wait '! kill -0 -- "-$held_group" 2>/dev/null' 0.05
rm -rf "${TMPDIR:?}"/*

( . "$LIB"; gha_gh api x ) >&- 2>/dev/null; unprinted=$?
check_eq "#5933 a read whose answer could not be printed never ends as a success" "74" "$unprinted"

fresh
kept_said="$(
  . "$DIR/lib/gh-allowance-checkpoint.sh"
  gha_checkpoint_open unprintable k 2>/dev/null
  gha_gh api x >/dev/null 2>&1; first=$?
  gha_checkpoint_release
  gha_checkpoint_open unprintable k 2>/dev/null
  ( gha_gh api x ) >&- 2>/dev/null; unprinted=$?
  again="$(gha_gh api x 2>/dev/null)"
  printf 'first %s, unprinted %s, read back %s %s' "$first" "$unprinted" "$?" "$again"
  gha_checkpoint_close >/dev/null 2>&1
)"
check_eq "#5933 a kept answer that could not be printed never ends as a success, and is still there to read back" "first 0, unprinted 74, read back 0 []" "$kept_said"
check_eq "#5933 ... and GitHub is not asked again for it" "1" "$(asked)"

fresh
out="$(served no-signal-after-reaped)"
check "#5037 a helper that ended whole is seen to end" "ending done: True" "$out"
check "#5037 ... and no signal goes to its process group once it is reaped, whose id is free for reuse" "signals to the helper's group: []" "$out"
leftover "no-signal-after-reaped"

fresh
out="$(served kill-while-reaping)"
check "#5037 a kill racing the reap of the helper started" "kill started: True" "$out"
check "#5037 ... and reached the helper before it was reaped, never its freed group id" "signals to the helper's group: ['while alive']" "$out"
leftover "kill-while-reaping"

fresh
out="$(served send-after-close "$WORKDIR/stray")"
check "#5037 a call still going at exit reached its send after exit closed the helper's requests" "call paused before sending: True" "$out"
check "#5037 ... and fails with HelperFailed" "late call: ['HelperFailed']" "$out"
check "#5037 ... sending nothing to whatever file now holds the closed descriptor's number" "bytes sent to the file now holding that number: 0" "$out"
leftover "send-after-close"
rm -f "$WORKDIR/stray"

fresh
rm -f "$RM_RELEASE"
out="$(PATH="$WORKDIR/holdbin:$PATH" HOLD_RM=always SHORT_HELPER_LIMIT=1 served settle-past-limit)"
check "#5037 exit's wait past the limit ends the helper and marks its ending done, folder removed" "ending marked done: True folder left: False" "$out"
leftover "settle-past-limit"
release_rm

# A helper still going when Python exits: Python waits for its cleanup, so the folder is gone by the
# time the process is. The cleanup's rm here is held only once Python has gone.
fresh
rm -f "$RM_RELEASE"
out="$(PATH="$WORKDIR/holdbin:$PATH" HOLD_RM=gone served exit-held)"
check "#5037 a helper still going at exit answered its call" "call 0 exit-held done" "$out"
leftover "exit-held: Python waits at exit for the helper's cleanup"
release_rm

# A helper whose cleanup does not finish: Python waits no longer than the helper's own limit, then
# ends it and removes the folder itself.
fresh
rm -f "$RM_RELEASE"
wall_begin exit-held-past-limit
out="$(PATH="$WORKDIR/holdbin:$PATH" HOLD_RM=always SHORT_HELPER_LIMIT=1 served exit-held)"
wall_within 10 30; exit_held_rc=$?
check "#5037 a helper whose cleanup is held answered its call" "call 0 exit-held done" "$out"
leftover "exit-held past the limit: Python removes the folder itself"
check_eq "#5037 ... and the whole run, its exit included, ends within 10 s of a quiet Mac's work, never waiting out the helper's 30 s limit ($WALL_SAID)" "yes" "$([ "$exit_held_rc" = 0 ] && echo yes)"
release_rm


echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[[ "$fail" -eq 0 ]]
