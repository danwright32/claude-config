#!/usr/bin/env bash
# send-gate: scans hooks/ skills/ mods/
set -uo pipefail

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(bash "$DIR/lib/checkout-root.sh" "$DIR/.." 2>/dev/null || true)"
PY="$DIR/lib/os_clock.py"
SH="$DIR/lib/os-clock.sh"
SCAN="$DIR/lib/os-clock-scan.py"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

pass=0
fail=0
check() {
  if [[ "$2" == "ok" ]]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1 ($2)"; fi
}
is() {
  if [ "$2" = "$3" ]; then check "$1" ok; else check "$1" "got '$2', wanted '$3'"; fi
}

for f in "$PY" "$SH" "$SCAN"; do
  [ -f "$f" ] && check "${f##*/} exists" ok || check "${f##*/} exists" "missing"
done

# shellcheck source=lib/os-clock.sh
. "$SH" 2>/dev/null || check "lib/os-clock.sh can be sourced" "it could not"
py() { python3 -B "$PY" "$@"; }
scan_listed() { ( cd "$1" && find . -type f | sed 's|^\./||' ) | python3 -B "$SCAN" "$1" 2>&1; }
sh_says() { ( "$@" ); }
unseamed() { ( unset OS_CLOCK_NOW OS_CLOCK_PROC; "$@" ); }

echo "the Python helper, with the system's clock said by the seam"
is "ahead: the wall clock a year ahead of the system's" "$(OS_CLOCK_NOW=1000 py ahead 31537000)" "31536000.000000"
is "ahead: the wall clock a day behind it" "$(OS_CLOCK_NOW=100000 py ahead 13600)" "-86400.000000"
is "on-wall: a moment the system keeps lands a year later on a wall clock a year ahead" "$(OS_CLOCK_NOW=1000 py on-wall 900 31537000)" "31536900.000000"
is "on-wall: and a day earlier on a wall clock a day behind" "$(OS_CLOCK_NOW=100000 py on-wall 99900 13600)" "13500.000000"
is "on-wall: and where it was on a wall clock that agrees" "$(OS_CLOCK_NOW=1000 py on-wall 900 1000)" "900.000000"
is "on-wall-by: a caller's stand in for the wall clock is set against the system's where the test says the system's too" "$(OS_CLOCK_NOW=1000 py on-wall-by 900 31537000)" "31536900.000000"
out="$(OS_CLOCK_NOW=soon py now 2>&1)"; rc=$?
is "now: a seam that is not a time is refused" "$rc" "1"
[[ "$out" == *"not a time"* ]] && check "now: and says why" ok || check "now: and says why" "$out"
py nonsense >/dev/null 2>&1; is "an unknown reading exits 64" "$?" "64"

echo "the system's clock as Linux keeps it"
mkdir -p "$WORK/proc"
printf 'cpu  1 2 3\nbtime 1000\nprocesses 5\n' > "$WORK/proc/stat"
printf '50.25 99.00\n' > "$WORK/proc/uptime"
is "linux-now: the boot time plus the seconds since boot" "$(py linux-now "$WORK/proc")" "1050.250000"
is "now: Python reads that folder where a test names it" "$(OS_CLOCK_PROC="$WORK/proc" py now)" "1050.250000"
is "os_clock_now: and the shell does, in whole seconds" "$(OS_CLOCK_PROC="$WORK/proc" sh_says os_clock_now)" "1050"
rm -f "$WORK/proc/uptime"
out="$(py linux-now "$WORK/proc" 2>&1)"; rc=$?
is "linux-now: a folder with no uptime is refused, never read as zero" "$rc" "1"
[[ "$out" == *"could not be read"* ]] && check "linux-now: and says so" ok || check "linux-now: and says so" "$out"

echo "a process's start as ps prints it"
is "lstart: Python reads it in this machine's zone" "$(TZ=UTC py lstart "Wed Nov 25 10:18:10 2026")" "1795601890.000000"
is "lstart: with a one digit day padded as ps pads it" "$(TZ=UTC py lstart "Thu Dec  3 10:00:00 2026")" "1796292000.000000"
py lstart "not a start time" >/dev/null 2>&1; is "lstart: text that is no start time exits 1" "$?" "1"
is "os_clock_lstart: the shell reads the same moment" "$(TZ=UTC sh_says os_clock_lstart "Wed Nov 25 10:18:10 2026")" "1795601890"
is "os_clock_lstart: with a one digit day" "$(TZ=UTC sh_says os_clock_lstart "  Thu Dec  3 10:00:00 2026 ")" "1796292000"
out="$(sh_says os_clock_lstart "not a start time")"; rc=$?
is "os_clock_lstart: text that is no start time prints nothing" "$out" ""
is "os_clock_lstart: and returns 1" "$rc" "1"
out="$(sh_says os_clock_lstart "" 2>&1)"; rc=$?
is "os_clock_lstart: no text at all, as ps gives for a process that is gone, returns 1 and says nothing, in a shell that refuses an unset name" "$rc:$out" "1:"
mkdir -p "$WORK/datebin"
printf '#!/usr/bin/env bash\n[ "${LC_ALL:-}" = "C" ] || exit 1\nexec %q "$@"\n' "$(command -v date)" > "$WORK/datebin/date"
chmod +x "$WORK/datebin/date"
is "os_clock_lstart: the shell parses the layout ps prints under LC_ALL=C, by a date that reads it under no other setting, whatever language the caller's dates are in" \
  "$(TZ=UTC LC_ALL=fr_FR.UTF-8 PATH="$WORK/datebin:$PATH" sh_says os_clock_lstart "Wed Nov 25 10:18:10 2026")" "1795601890"

echo "the shell helper, with the system's clock said by the seam"
is "os_clock_now: the seam" "$(OS_CLOCK_NOW=1000 sh_says os_clock_now)" "1000"
is "os_clock_now: a seam with a fraction, whole" "$(OS_CLOCK_NOW=1000.75 sh_says os_clock_now)" "1000"
out="$(OS_CLOCK_NOW=soon sh_says os_clock_now)"; rc=$?
is "os_clock_now: a seam that is not a time prints nothing" "$out" ""
is "os_clock_now: and returns 1" "$rc" "1"
is "os_clock_ahead: a year ahead" "$(OS_CLOCK_NOW=1000 sh_says os_clock_ahead 31537000)" "31536000"
is "os_clock_ahead: a day behind" "$(OS_CLOCK_NOW=100000 sh_says os_clock_ahead 13600)" "-86400"
is "os_clock_on_wall: a year ahead" "$(OS_CLOCK_NOW=1000 sh_says os_clock_on_wall 900 31537000)" "31536900"
is "os_clock_on_wall: a day behind" "$(OS_CLOCK_NOW=100000 sh_says os_clock_on_wall 99900 13600)" "13500"
out="$(OS_CLOCK_NOW=1000 sh_says os_clock_on_wall soon 5000)"; rc=$?
is "os_clock_on_wall: a moment that is not a number prints nothing" "$out" ""
is "os_clock_on_wall: and returns 1" "$rc" "1"
out="$(OS_CLOCK_NOW=1000 sh_says os_clock_on_wall 900 later)"; rc=$?
is "os_clock_on_wall: a wall clock that is not a number returns 1" "$rc:$out" "1:"

echo "with no word on the system's clock, both clocks are read live and a clock a caller pinned is not set against either"
py_ahead_handed() { python3 -B "$PY" ahead 31537000; }
py_ahead() { python3 -B "$PY" ahead; }
py_now() { python3 -B "$PY" now; }
sh_ahead_handed() { os_clock_ahead 31537000; }
sh_ahead() { os_clock_ahead; }
a_number() { [[ "$1" =~ ^-?[0-9]+(\.[0-9]+)?$ ]]; }
agree() {
  local row="$1" under="$2" began first second took off
  began="$(date +%s)"
  first="$("$under" "$3")"; second="$("$under" "$4")"
  took=$(( $(date +%s) - began ))
  if ! a_number "$first" || ! a_number "$second"; then
    check "$row" "got '$first' and then '$second', and a reading that is no number cannot be compared"
    return
  fi
  off=$(( ${first%%.*} - ${second%%.*} ))
  if [ "${off#-}" -le $(( took + 1 )) ]; then check "$row" ok
  else check "$row" "got '$first' and then '$second', which are further apart than the $took s between the two readings"; fi
}
says_five() { echo 5; }
says_nothing() { :; }
says_words() { echo "Traceback (most recent call last)"; }
for pair in "says_five says_nothing:the second reading is empty" "says_nothing says_five:the first is" "says_nothing says_nothing:both are" "says_five says_words:one is no number"; do
  readers="${pair%%:*}"; words="${pair##*:}"
  out="$( pass=0; fail=0; agree "a row of two readings" sh_says "${readers% *}" "${readers#* }" 2>&1; echo "counted:$pass:$fail" )"
  [[ "$out" == "FAIL: a row of two readings ("*"counted:0:1" ]] && check "agree: where $words, the row fails by its name" ok \
    || check "agree: where $words, the row fails by its name" "it said: $out"
done
agree "ahead: Python reads the same gap whatever wall clock it is handed" unseamed py_ahead_handed py_ahead
agree "os_clock_ahead: and so does the shell" unseamed sh_ahead_handed sh_ahead
if [ -r /proc/uptime ] && [ -r /proc/stat ]; then
  echo "SUITE-PART-UNMEASURED a machine where the system's clock cannot be read apart from the wall clock, because this one keeps its clock in /proc and the helper reads it there"
  agree "now: Python and the shell read the same clock from /proc" unseamed py_now os_clock_now
else
  is "on-wall: Python hands the moment back unchanged" "$(unseamed python3 -B "$PY" on-wall 900 31537000)" "900.000000"
  is "ahead: Python says none" "$(unseamed python3 -B "$PY" ahead 31537000)" "0.000000"
  is "os_clock_on_wall: the shell hands the moment back unchanged" "$(unseamed os_clock_on_wall 900 31537000)" "900"
  is "os_clock_ahead: the shell says none" "$(unseamed os_clock_ahead 31537000)" "0"
fi

echo "the two clocks read live where the system keeps its own in a folder like /proc"
mkdir -p "$WORK/kept"
printf '5000.50 99.00\n' > "$WORK/kept/uptime"
read_live() {
  local behind="$1"
  shift
  before="$(date +%s)"
  printf 'cpu  1 2 3\nbtime %s\nprocesses 5\n' "$(( before - behind - 5000 ))" > "$WORK/kept/stat"
  got="$(OS_CLOCK_PROC="$WORK/kept" "$@")"
  took=$(( $(date +%s) - before ))
}
within() {
  local row="$1" want="$2" behind="$3" off
  shift 3
  read_live "$behind" "$@"
  if ! a_number "$got"; then
    check "$row" "got '$got', wanted '$want', and a reading that is no number cannot be compared"
    return
  fi
  off=$(( ${got%%.*} - want ))
  if [ "$off" -ge -1 ] && [ "$off" -le $(( took + 1 )) ]; then check "$row" ok
  else check "$row" "got '$got', wanted '$want', or past it by no more than the $took s the reading took"; fi
}
as_one() {
  local row="$1" want="$2" tries=0
  shift 2
  while [ "$tries" -lt 5 ]; do
    tries=$((tries + 1))
    read_live 0 "$@"
    if [ "$took" -le 1 ]; then is "$row" "$got" "$want"; return; fi
  done
  echo "SUITE-PART-UNMEASURED $row, because each of 5 readings took 2 s or more, and a gap that long is not read as none"
}
for reader in says_words says_nothing; do
  out="$( pass=0; fail=0; within "a row of one reading" 5 0 "$reader" 2>&1; echo "counted:$pass:$fail" )"
  [[ "$out" == "FAIL: a row of one reading ("*"counted:0:1" ]] && check "within: where $reader, the row fails by its name" ok \
    || check "within: where $reader, the row fails by its name" "it said: $out"
done
for case in "a day ahead of the system's:86400" "a year ahead of it:31536000" "a day behind it:-86400"; do
  words="${case%%:*}"; shift_s="${case##*:}"
  within "ahead: Python, the wall clock $words" "$shift_s" "$shift_s" py ahead
  within "ahead: Python, whatever wall clock it is handed" "$shift_s" "$shift_s" py ahead 12345
  within "on-wall: Python, the wall clock $words" "$(( 1000000000 + shift_s ))" "$shift_s" py on-wall 1000000000
  read_live "$shift_s" py on-wall-by 1000000000 12345
  is "on-wall-by: Python, a caller's stand in for the wall clock with no word on the system's leaves the moment as the test wrote it, the wall clock $words" "$got" "1000000000.000000"
  within "os_clock_ahead: the shell, the wall clock $words" "$shift_s" "$shift_s" sh_says os_clock_ahead
  within "os_clock_ahead: the shell, whatever wall clock it is handed" "$shift_s" "$shift_s" sh_says os_clock_ahead 12345
  within "os_clock_on_wall: the shell, the wall clock $words" "$(( 1000000000 + shift_s ))" "$shift_s" sh_says os_clock_on_wall 1000000000
done
as_one "ahead: Python reads the clocks of a machine that agrees with itself as one, to the second" "0.000000" py ahead
as_one "os_clock_ahead: and so does the shell" "0" sh_says os_clock_ahead
kept() { ( unset OS_CLOCK_NOW; OS_CLOCK_PROC="$WORK/kept" "$@" ); }
printf 'cpu  1 2 3\nbtime %s\nprocesses 5\n' "$(( $(date +%s) + 86400 - 5000 ))" > "$WORK/kept/stat"
agree "ahead: Python reads the same gap whatever wall clock it is handed, a day apart and read live as the night's preload leaves them" kept py_ahead_handed py_ahead
agree "os_clock_ahead: and so does the shell" kept sh_ahead_handed sh_ahead
printf 'cpu  1 2 3\nprocesses 5\n' > "$WORK/kept/stat"
out="$(OS_CLOCK_PROC="$WORK/kept" py ahead 2>&1)"; rc=$?
is "ahead: Python refuses a folder whose boot time cannot be read, never reading it as no gap" "$rc" "1"
[[ "$out" == *"could not be read"* ]] && check "ahead: and says so" ok || check "ahead: and says so" "$out"
out="$(OS_CLOCK_PROC="$WORK/kept" sh_says os_clock_ahead)"; rc=$?
is "os_clock_ahead: the shell returns 1 for it and prints nothing" "$rc:$out" "1:"
out="$(OS_CLOCK_PROC="$WORK/kept" sh_says os_clock_on_wall 1000000000)"; rc=$?
is "os_clock_on_wall: and so a moment is not brought across unchanged" "$rc:$out" "1:"

echo "a gap smaller than the system's clock can be read to is no gap"
is "ahead: Python reads a wall clock a second ahead as the same clock" "$(OS_CLOCK_NOW=1000 py ahead 1001.9)" "0.000000"
is "ahead: and a second behind" "$(OS_CLOCK_NOW=1000 py ahead 998.5)" "0.000000"
is "ahead: and two seconds ahead as two" "$(OS_CLOCK_NOW=1000 py ahead 1002)" "2.000000"
is "os_clock_ahead: the shell reads a second ahead as the same clock" "$(OS_CLOCK_NOW=1000 sh_says os_clock_ahead 1001)" "0"
is "os_clock_ahead: and a second behind" "$(OS_CLOCK_NOW=1000 sh_says os_clock_ahead 999)" "0"
is "os_clock_ahead: and two seconds behind as two" "$(OS_CLOCK_NOW=1000 sh_says os_clock_ahead 998)" "-2"

echo "this suite's own start, as this machine's ps prints it, lands moments ago on this machine's wall clock"
mine="$(LC_ALL=C ps -o lstart= -p $$ 2>/dev/null || true)"
wall_now="$(date +%s)"
read -r -a mine_words <<< "$mine"
if [ "${#mine_words[@]}" -eq 0 ]; then
  echo "SUITE-PART-UNMEASURED a real start time brought onto the real wall clock, because ps gave no start time for this suite's own shell"
else
  mine_s="$(unseamed os_clock_lstart "$mine" || true)"
  by_shell="$(unseamed os_clock_on_wall "${mine_s:-unread}" "$wall_now" || true)"
  by_python="$(unseamed python3 -B "$PY" on-wall "${mine_s:-unread}" "$wall_now" 2>&1 || true)"
  for said in "the shell:$by_shell" "Python:${by_python%%.*}"; do
    case "${said#*:}" in
      ''|*[!0-9]*) check "by ${said%%:*}: it could be read" "ps said '$mine', read as '${mine_s:-}', brought onto the wall clock as '${said#*:}'" ;;
      *) since=$(( wall_now - ${said#*:} ))
         [ "$since" -ge -5 ] && [ "$since" -le 7200 ] && check "by ${said%%:*}: between now and two hours ago" ok \
           || check "by ${said%%:*}: between now and two hours ago" "ps said '$mine', which came to $since seconds before the wall clock's now" ;;
    esac
  done
fi

echo "when this Mac last started being awake"
mkdir -p "$WORK/says" "$WORK/silent"
cat > "$WORK/says/sysctl" <<'EOS'
#!/usr/bin/env bash
[ "${1:-}" = "-n" ] || exit 3
shift
for key in "$@"; do
  case "$key" in
    kern.wake*) printf '{ sec = %s, usec = 743212 } Fri Dec 18 09:39:13 2026\n' "$STAND_IN_WOKE" ;;
    kern.boot*) printf '{ sec = %s, usec = 196712 } Thu Dec 17 20:56:57 2026\n' "$STAND_IN_BOOTED" ;;
    *) exit 3 ;;
  esac
done
EOS
printf '#!/usr/bin/env bash\nexit 1\n' > "$WORK/silent/sysctl"
chmod +x "$WORK/says/sysctl" "$WORK/silent/sysctl"
is "os_clock_awake_since: the later of the wake and the boot, in seconds, on a wall clock a year ahead" \
  "$(PATH="$WORK/says:$PATH" OS_CLOCK_NOW=1000 STAND_IN_WOKE=700 STAND_IN_BOOTED=400 sh_says os_clock_awake_since 31537000)" "31536700"
is "os_clock_awake_since: the boot where the Mac has not slept since, on a wall clock a day behind" \
  "$(PATH="$WORK/says:$PATH" OS_CLOCK_NOW=100000 STAND_IN_WOKE=0 STAND_IN_BOOTED=99000 sh_says os_clock_awake_since 13600)" "12600"
out="$(PATH="$WORK/silent:$PATH" OS_CLOCK_NOW=1000 sh_says os_clock_awake_since 5000)"; rc=$?
is "os_clock_awake_since: nothing where neither can be read" "$rc:$out" "0:"

echo "the scan passes on this tree"
if [ -z "$ROOT" ] || [ ! -d "$ROOT" ]; then
  echo "SUITE-PART-UNMEASURED the scan of this repository's files, because $DIR/.. is not the payload of a claude-config checkout"
else
  FILES="$(bash "$DIR/lib/repo-files.sh" "$ROOT" 2>/dev/null || true)"
  [ -n "$FILES" ] && check "the files to judge were listed" ok \
    || check "the files to judge were listed" "lib/repo-files.sh gave nothing for $ROOT, so nothing below was read"
  out="$(python3 -B "$SCAN" "$ROOT" <<< "$FILES" 2>&1)"; rc=$?
  [ "$rc" -eq 0 ] && check "no code outside the helper sets a system time against the wall clock" ok \
    || check "no code outside the helper sets a system time against the wall clock" "exit $rc: $out"
  [[ "$out" != *UNPARSED* ]] && check "and every Python file in it could be parsed" ok || check "and every Python file in it could be parsed" "$out"
  read_count="$(sed -n 's/^FILES \([0-9][0-9]*\)$/\1/p' <<< "$out")"
  [ "${read_count:-0}" -ge 1000 ] && check "and it read the tree: at least 1000 files of code" ok \
    || check "and it read the tree: at least 1000 files of code" "it read ${read_count:-none}"
fi

echo "the scan fails on a planted copy of each mix"
P="$WORK/planted"
mkdir -p "$P/payload/hooks/lib" "$P/tools" "$P/.github/workflows"
WAKE_KEY="kern.wake""time"
BOOT_KEY="kern.boot""time"
WALL_NOW="date +""%s"
BOOT_READ="'/^btime/ { print \$2 }'"
PARSE="strp""time"
printf '#!/usr/bin/env bash\nstarted(){\n  w="$(sysctl -n %s 2>/dev/null | sed -n "s/.*sec = \\([0-9]*\\).*/\\1/p")"\n  printf "%%s" "$w"\n}\n' "$WAKE_KEY" > "$P/tools/wake.sh"
printf 'import time\n\n\ndef parse_started(words):\n    return time.mktime(time.%s(" ".join(words), "%%a %%b %%d %%H:%%M:%%S %%Y"))\n' "$PARSE" > "$P/payload/hooks/lib/parse.py"
cat > "$P/payload/hooks/lib/pin.py" <<'EOS'
import time

TIE_EARLY_S = 0.05


def pin_started(listed, process_started):
    pinned = {}
    for rec in listed:
        started = process_started(rec["pid"])
        if started is None or float(started) > rec["seen"] + TIE_EARLY_S or rec.get("started", started) != started:
            continue
        pinned[rec["pid"]] = started
    return pinned


def age(pid, process_started):
    started = process_started(pid)
    since = float(started)
    return time.time() - since


def age_by_a_name(pid, process_started):
    now = time.time()
    return abs(now - float(process_started(pid)))
EOS
printf '#!/usr/bin/env bash\nup=$(( $(%s) - $(sysctl -n %s | sed -n "s/^[{] sec = \\([0-9]*\\).*/\\1/p") ))\n' "$WALL_NOW" "$BOOT_KEY" > "$P/tools/uptime.sh"
printf 'jobs:\n  a:\n    steps:\n      - run: echo $(( $(%s) - $(awk "/^btime/ { print \\$2 }" /proc/stat) ))\n' "$WALL_NOW" > "$P/.github/workflows/up.yml"
cat > "$P/payload/hooks/lib/same.py" <<'EOS'
def still_the_one(pid, started, process_started):
    now = process_started(pid)
    earlier = "%d.%06d" % (int(float(now)) - 60, 0)
    return now == started and earlier != started


def after_it_began(stamp, text, os_clock):
    began = os_clock.on_wall(os_clock.lstart(text))
    return stamp >= began and time.time() - began < 60


def how_long_on_the_systems_clock(text, os_clock):
    return os_clock.now() - os_clock.lstart(text)
EOS
printf '#!/usr/bin/env bash\n# %s is set against %s nowhere in this file\nboot="$(sysctl -n %s)"\nnow="$(%s)"\n[ "$lstart_epoch" -lt "$boot_epoch" ] && echo before the boot\n' "$BOOT_KEY" "$WALL_NOW" "$BOOT_KEY" "$WALL_NOW" > "$P/tools/apart.sh"
printf 'not code: sysctl -n %s\n' "$WAKE_KEY" > "$P/tools/notes.txt"
out="$(scan_listed "$P")"; rc=$?
is "a tree holding the mixes exits 1" "$rc" "1"
found="$(sed -n -E 's/^([^:]+):[0-9]+: ([a-z-]+): .*/\1 \2/p' <<< "$out" | sort -u | tr '\n' ';')"
is "each planted mix is named by its file and rule, and nothing else is" "$found" \
  ".github/workflows/up.yml one-line;payload/hooks/lib/parse.py lstart-parse;payload/hooks/lib/pin.py start-order;tools/uptime.sh one-line;tools/wake.sh wake-time;"
is "the old cutoff's shapes are found: the ordering, the subtraction from the wall clock, and from a name that holds it" \
  "$(grep -c '^payload/hooks/lib/pin.py:[0-9]*: start-order' <<< "$out")" "3"
is "it counts what it read" "$(sed -n 's/^FILES \([0-9][0-9]*\)$/\1/p' <<< "$out")" "7"

echo "the scan fails on shapes an independent review planted, and says what it still cannot see"
Q="$WORK/shapes"
mkdir -p "$Q/tools"
cat > "$Q/tools/new_reader.py" <<'EOS'
import subprocess
import time


def kernel_began(pid):
    out = subprocess.run(["ps", "-o", "etime=", "-p", str(pid)], capture_output=True, text=True).stdout
    return float(out or 0)


def stale(pid):
    began = kernel_began(pid)
    return time.time() - began > 60 or began > time.time() + 0.05
EOS
cat > "$Q/tools/another_library.py" <<'EOS'
import time

import psutil


def old(pid):
    made = psutil.Process(pid).create_time()
    return time.time() - made > 3600
EOS
cat > "$Q/tools/record.py" <<'EOS'
def pin(rec, pid, egress):
    rec["began"] = egress.process_started(pid)
    return float(rec["began"]) > rec["seen"] + 0.05
EOS
cat > "$Q/tools/from_time.py" <<'EOS'
from time import time


def age(pid, egress):
    began = float(egress.process_started(pid))
    return time() - began
EOS
cat > "$Q/tools/file_stamp.py" <<'EOS'
import os


def before_marker(pid, marker, egress):
    began = float(egress.process_started(pid))
    return os.stat(marker).st_mtime - began
EOS
cat > "$Q/tools/no_extension" <<'EOS'
#!/usr/bin/env python3
import time


def age(pid, egress):
    began = float(egress.process_started(pid))
    return time.time() - began
EOS
printf "import os from 'node:os'\nexport const bootMs = () => Date.now() - os.uptime() * 1000\n" > "$Q/tools/boot.ts"
printf 'export const sinceBoot = (kernBoottimeSec: number) => new Date().getTime() / 1000 - kernBoottimeSec\n' > "$Q/tools/since.ts"
printf '#!/usr/bin/env bash\nage=$(( $(%s) - $(date -j -f "%%a %%b %%d %%T %%Y" "$(ps -o lstart= -p "$1")" +%%s) ))\n' "$WALL_NOW" > "$Q/tools/parsed_start.sh"
printf '#!/usr/bin/env bash\nup=$(( $(date '"'"'+%%s'"'"') - $(sysctl -n %s | sed -n "s/^[^0-9]*sec *= *\\([0-9][0-9]*\\).*/\\1/p") ))\n' "$BOOT_KEY" > "$Q/tools/quoted_date.sh"
printf '#!/usr/bin/env bash\nkey=%s; woke="$(sysctl -n "$key")"\n' "$WAKE_KEY" > "$Q/tools/key_in_a_name.sh"
printf '#!/usr/bin/env bash\nboot="$(sysctl -n %s | sed -n "s/^[^0-9]*sec *= *\\([0-9][0-9]*\\).*/\\1/p")"\nnow="$(%s)"\necho $(( now - boot ))\n' "$BOOT_KEY" "$WALL_NOW" > "$Q/tools/two_lines.sh"
printf '#!/usr/bin/env bash\nboot="$(sysctl -n %s)"\nprintf "{\\"until\\":%%s000,\\"bootTime\\":%%s}" "$(( $(%s) + 3600 ))" "$boot"\n_b="$(%s)"; _e="$(ps -o etime= -p "$$")"\n' "$BOOT_KEY" "$WALL_NOW" "$WALL_NOW" > "$Q/tools/a_record_of_both.sh"
out="$(scan_listed "$Q")"; rc=$?
is "a tree holding those shapes exits 1" "$rc" "1"
found="$(sed -n -E 's/^([^:]+):[0-9]+: ([a-z-]+): .*/\1 \2/p' <<< "$out" | sort -u | tr '\n' ';')"
is "a reader by a new name, another library's reader, a record's key, a bare time(), a file's stamp, Python with no extension, TypeScript, a start parsed by date, a quoted date, the wake key in a name and a boot time set against the clock a line later are each named, and a record that only carries both is not" "$found" \
  "tools/another_library.py start-order;tools/boot.ts one-line;tools/file_stamp.py start-order;tools/from_time.py start-order;tools/key_in_a_name.sh wake-time;tools/new_reader.py start-order;tools/no_extension start-order;tools/parsed_start.sh one-line;tools/quoted_date.sh one-line;tools/record.py start-order;tools/since.ts one-line;tools/two_lines.sh one-line;"
mkdir -p "$WORK/unseen/tools"
printf 'import time\n\n\ndef oldest(rows):\n    now = time.time()\n    return [pid for pid, start, prog, args in rows if now - start > 3600]\n' > "$WORK/unseen/tools/rows.py"
scan_listed "$WORK/unseen" >/dev/null; rc=$?
is "KNOWN GAP, as the scan's own description says: a start time that arrives in rows another function made is not seen" "$rc" "0"

echo "the scan judges a line that names the helper, and passes only what the helper brought across"
U="$WORK/uses"
mkdir -p "$U/tools"
printf '#!/usr/bin/env bash\nage=$(( $(%s) - $(os_clock_lstart "$(LC_ALL=C ps -o lstart= -p "$1")") ))\n' "$WALL_NOW" > "$U/tools/helper_parsed_start.sh"
printf '#!/usr/bin/env bash\ngap=$(( $(%s) - $(os_clock_now) ))\n' "$WALL_NOW" > "$U/tools/helper_now.sh"
printf '#!/usr/bin/env bash\ncase "$1" in\n  *) age=$(( $(%s) - $(os_clock_now) )) ;;\nesac\n  # gap=$(( $(%s) - $(os_clock_now) ))\n' "$WALL_NOW" "$WALL_NOW" > "$U/tools/case_arm.sh"
printf '/**\n * bootMs is Date.now() - os.uptime() * 1000\n */\n// and Date.now() - os.uptime() here\nexport const one = 1\n' > "$U/tools/only_said.ts"
mkdir -p "$U/.github/workflows"
{
  printf 'name: nightly\non: push\njobs:\n  age:\n    runs-on: ubuntu-latest\n    steps:\n'
  printf '      - name: how long this machine has been up\n        run: |\n'
  printf '          boot=$(awk %s /proc/stat)\n\n          # up=$(( $(%s) - boot ))\n          up=$(( $(%s) - boot ))\n' "$BOOT_READ" "$WALL_NOW" "$WALL_NOW"
  printf '        env:\n          NOTE: $(( $(%s) - boot ))\n' "$WALL_NOW"
  printf '      - run: began=$(awk %s /proc/stat)\n      - run: echo $(( $(%s) - began ))\n' "$BOOT_READ" "$WALL_NOW"
  printf '      - name: a step of its own, where boot is no time the system keeps\n        run: >-\n          boot=7;\n          echo $(( $(%s) - boot ))\n' "$WALL_NOW"
  printf '      - run: |\n          woke=$(awk %s /proc/stat)\n          echo $(( $(%s) - woke ))\n' "$BOOT_READ" "$WALL_NOW"
} > "$U/.github/workflows/up.yml"
printf 'import os from "node:os"\nconst boot = 1\n  * (Date.now() - os.uptime() * 1000)\n/* since boot */ const again = Date.now() - os.uptime() * 1000\n' > "$U/tools/times.ts"
printf '#!/usr/bin/env bash\nage=$(( $(%s) - $(os_clock_on_wall "$(os_clock_lstart "$(LC_ALL=C ps -o lstart= -p "$1")")") ))\n' "$WALL_NOW" > "$U/tools/brought_across.sh"
printf '#!/usr/bin/env bash\nage=$(( $(%s) - $(os_clock_on_wall "$1") - $(os_clock_now) ))\n' "$WALL_NOW" > "$U/tools/across_beside_a_mix.sh"
cat > "$U/tools/gap_by_hand.py" <<'EOS'
import time


def gap(os_clock):
    return time.time() - os_clock.now()
EOS
cat > "$U/tools/later_of_two.py" <<'EOS'
import time


def later(pid, process_started):
    return max(float(process_started(pid)),
               time.time())
EOS
cat > "$U/tools/wrapped_clock.py" <<'EOS'
import time


class Watch:
    def __init__(self, os_clock):
        self.os_clock = os_clock
        self.clock = lambda: time.time()

    def began(self, started):
        return self.os_clock.on_wall_by(float(started), self.clock)
EOS
cat > "$U/tools/clock_handed_in.py" <<'EOS'
import time


class Watch:
    def __init__(self, os_clock, clock=time.time):
        self.os_clock = os_clock
        self.clock = clock

    def began(self, started):
        return self.os_clock.on_wall_by(float(started), self.clock)
EOS
out="$(scan_listed "$U")"; rc=$?
is "a tree holding those lines exits 1" "$rc" "1"
found="$(sed -n -E 's/^([^:]+):[0-9]+: ([a-z-]+): .*/\1 \2/p' <<< "$out" | sort -u | tr '\n' ';')"
is "a start the shell helper parsed and the system's clock it read are system times beside a clock reading, a gap worked out by hand and the later of a start and a clock reading are named, a clock that wraps the wall clock is named where it is handed to on_wall_by, a mix in the last arm of a case or on a line that opens with a times sign is named, and what the helper brought across or a comment only says is passed" "$found" \
  ".github/workflows/up.yml one-line;tools/across_beside_a_mix.sh one-line;tools/case_arm.sh one-line;tools/gap_by_hand.py start-order;tools/helper_now.sh one-line;tools/helper_parsed_start.sh one-line;tools/later_of_two.py start-order;tools/times.ts one-line;tools/wrapped_clock.py wrapped-clock;"
is "the case arm is named once: the line a shell comment holds beside it is not" "$(grep -c '^tools/case_arm.sh:' <<< "$out")" "1"
is "in a workflow, a step's run block that reads the boot time on one line and sets it against the wall clock on a later one is named at that line, and a comment in it, a key after it, another step and a step whose variable is no system time are not" \
  "$(sed -n 's/^\.github\/workflows\/up\.yml:\([0-9]*\): one-line: .*/\1/p' <<< "$out" | tr '\n' ' ')" "12 23 "
is "a line of TypeScript that opens with a times sign, and code after a comment that closed, are both named" "$(grep -c '^tools/times.ts:' <<< "$out")" "2"

mkdir -p "$WORK/helper/payload/hooks/lib" "$WORK/helper/tools" "$WORK/helper/carried"
printf '#!/usr/bin/env bash\nsysctl -n %s %s\n' "$WAKE_KEY" "$BOOT_KEY" > "$WORK/helper/payload/hooks/lib/os-clock.sh"
printf 'import time\nLSTART = time.%s("Wed Nov 25 10:18:10 2026", "%%a %%b %%d %%H:%%M:%%S %%Y")\n' "$PARSE" > "$WORK/helper/payload/hooks/lib/os_clock.py"
out="$(scan_listed "$WORK/helper")"; rc=$?
is "the helper's two paths are not scanned, and a tree of them alone has no code to scan" "$rc" "2"
printf 'import time\nLSTART = time.%s("Wed Nov 25 10:18:10 2026", "%%a %%b %%d %%H:%%M:%%S %%Y")\n' "$PARSE" > "$WORK/helper/carried/os_clock.py"
out="$(scan_listed "$WORK/helper")"; rc=$?
is "a file that is the helper byte for byte is the helper wherever it is carried, and is not read" "$rc" "2"
printf 'import time\nLSTART = time.%s("Wed Nov 25 10:18:10 2026", "%%a %%b %%d %%H:%%M:%%S %%Y")\n\n' "$PARSE" > "$WORK/helper/carried/os_clock.py"
out="$(scan_listed "$WORK/helper")"; rc=$?
is "a carried copy that differs by one byte is scanned like any other file" "$rc" "1"
[[ "$out" == *"carried/os_clock.py:"*"lstart-parse"* ]] && check "and what it holds is found" ok || check "and what it holds is found" "$out"
rm -f "$WORK/helper/carried/os_clock.py"
printf '#!/usr/bin/env bash\necho a line more than the helper has\nsysctl -n %s %s\n' "$WAKE_KEY" "$BOOT_KEY" > "$WORK/helper/tools/copied-helper.sh"
out="$(scan_listed "$WORK/helper")"; rc=$?
is "the helper's lines in a file that is not the helper are scanned like any other file" "$rc" "1"
[[ "$out" == *"tools/copied-helper.sh:"*"wake-time"* ]] && check "and the read of the wake time is found" ok || check "and the read of the wake time is found" "$out"
CARRIED="$DIR/../skills/verification-guides/scripts/os_clock.py"
carried_row="the copy the verification skill carries for a run's own copy of its scripts is the helper byte for byte"
if [ ! -d "${CARRIED%/*}" ]; then
  echo "SUITE-PART-UNMEASURED the helper against the copy the verification skill carries, because ${CARRIED%/*} is not a folder here"
elif cmp -s "$PY" "$CARRIED"; then
  check "$carried_row" ok
else
  check "$carried_row" "$CARRIED differs from $PY or is missing: change both together"
fi

mkdir -p "$WORK/empty"
scan_listed "$WORK/empty" >/dev/null; is "a tree with no file to scan exits 2, never 0" "$?" "2"
python3 -B "$SCAN" "$WORK/no-such-folder" < /dev/null >/dev/null 2>&1; is "a folder that is not there exits 2" "$?" "2"
out="$(printf 'tools/gone.sh\ntools/copied-helper.sh\n' | python3 -B "$SCAN" "$WORK/helper" 2>&1)"; rc=$?
is "a listed file that is not there is passed over and the rest is still judged" "$rc:$(sed -n 's/^FILES //p' <<< "$out")" "1:1"
mkdir -p "$WORK/locked/tools"
printf '#!/usr/bin/env bash\necho hello\n' > "$WORK/locked/tools/a.sh"
chmod 000 "$WORK/locked/tools/a.sh"
if [ -r "$WORK/locked/tools/a.sh" ]; then
  echo "SUITE-PART-UNMEASURED a listed file that cannot be read, because this user can read a file with no permission bits"
else
  out="$(scan_listed "$WORK/locked")"; rc=$?
  is "a listed file that cannot be read exits 2, never 0 or 1" "$rc" "2"
  [[ "$out" == *"tools/a.sh could not be read"* ]] && check "and it is named" ok || check "and it is named" "$out"
fi
chmod 600 "$WORK/locked/tools/a.sh"
printf 'def broken(:\n' > "$WORK/helper/tools/broken.py"
rm -f "$WORK/helper/tools/copied-helper.sh"
out="$(scan_listed "$WORK/helper")"; rc=$?
[[ "$out" == *"UNPARSED tools/broken.py"* ]] && check "Python it could not parse is said, not passed over" ok || check "Python it could not parse is said, not passed over" "$out"
is "and a tree whose only fault is Python it could not parse exits 1, never 0" "$rc" "1"

echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
