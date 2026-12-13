#!/usr/bin/env bash
# Tests for lib/disk-writers.py, the reading of which programs are writing to the disk (claude-config#3589).
#
# The disk-full skill's own suite runs the reading as the skill writes it, on one good set of
# readings, reads its own process's count of bytes written as the check on the libproc field, and
# runs the reading once on the real process table, printing counts only.
# This suite runs every other path the script has: the options it refuses, each bucket of programs
# it could not read and the line that says so, a readings file it cannot use, which must end in one
# line saying what is wrong and exit 2, never a traceback and never a report built from half of it,
# the cleaning of every name it prints, and the reading itself on a made up process table. It lives
# beside the script so the hooks' coverage check, which reads only the test-*.sh installed beside
# the hooks, sees it named.
#
# Nothing here depends on this Mac's process table or disk, so it answers the same on any machine.
# Every run is handed its readings through DISK_WRITERS_SAMPLES, or in section 7 a process table of
# its own, except two in section 4, which are live readings made to fail: one names a volume that is
# not there, whose free space is read before any process is, and one replaces the process reader
# with one that fails.
set -uo pipefail

# Its own wall clock, and whatever it starts stopped with it however it ends (claude-config#465).
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SCRIPT="$DIR/lib/disk-writers.py"
. "$DIR/lib/test_bad_byte_locale.sh"
BAD_BYTE_LOCALE="$(bad_byte_locale)"

pass=0
fail=0
check() { # check <description> <result>   ("ok" passes, anything else is the failure text)
  if [[ "$2" == "ok" ]]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1 ($2)"; fi
}

TMP="$(mktemp -d "${TMPDIR:-/tmp}/disk-writers.XXXXXXXX")" || TMP=""
case "${TMP%/}" in
  ''|/|"${HOME%/}") echo "test-disk-writers: refusing to run: throwaway directory came back as '$TMP'." >&2; exit 2 ;;
esac
trap 'rm -rf "$TMP"' EXIT

check "the script is there to run" "$([ -f "$SCRIPT" ] && echo ok || echo "no $SCRIPT")"

# run <readings file> [options...]: sets out and rc. Run in the locale the bad bytes suite uses, so
# a name holding a byte that is not UTF-8 meets the same decoder it would on a Mac.
run() {
  local f="$1"; shift
  out="$(LC_ALL="$BAD_BYTE_LOCALE" DISK_WRITERS_SAMPLES="$f" DISK_WRITERS_PATH=/fixture python3 "$SCRIPT" "$@" 2>&1)"; rc=$?
}
no_trace() { case "$1" in (*Traceback*) return 1 ;; (*) return 0 ;; esac; }

# One good set of readings, with every bucket of unread program filled.
GOOD="$TMP/good.json"
printf '%s\n' '{"seconds": 10, "free": [60000000000, 59000000000], "total": 300, "read": 3,' \
  ' "unread": {"root": 160, "other": 95, "gone": 7, "refused": 2},' \
  ' "rows": [{"pid": 41, "name": "Photo-Editor", "start": 1764000000, "lifetime": 88000000000, "window": 900000000},' \
  '          {"pid": 42, "name": "quiet", "start": null, "lifetime": 1000, "window": 0},' \
  '          {"pid": 43, "name": "sync-client", "start": 1763000000, "lifetime": 30000000000, "window": 5000000}]}' > "$GOOD"

# ---- 1. each bucket of programs not read gets its own line, and only when it holds any ----
run "$GOOD"
check "a full set of readings is reported, exit 0" "$([ "$rc" -eq 0 ] && no_trace "$out" && echo ok || echo "exit $rc, said: $out")"
check "programs running as this user that refused the read are counted as unknown, not zero" \
  "$(grep -qxF '2 running as this user refused the read too: their writes are unknown, not zero.' <<< "$out" && echo ok || echo "said: $out")"
# The bucket also holds a program whose second read was refused or whose owner could not be read, so
# the line may not claim they all ended.
check "programs that ended or could not be read again are counted as unknown and said to be left out" \
  "$(grep -qxF '7 ended or could not be read again, and are left out: their writes are unknown, not zero.' <<< "$out" && echo ok || echo "said: $out")"
check "a program whose start is not known says so rather than a date" \
  "$(grep -qF 'since start unknown' <<< "$out" && echo ok || echo "said: $out")"
QUIET="$TMP/quiet.json"
sed -e 's/"gone": 7, "refused": 2/"gone": 0/' "$GOOD" > "$QUIET"
run "$QUIET"
check "and neither line is printed when nothing refused and nothing ended" \
  "$([ "$rc" -eq 0 ] && ! grep -qE 'refused the read|could not be read again' <<< "$out" && echo ok || echo "exit $rc, said: $out")"

# ---- 2. the options it refuses ----
run "$GOOD" --top 0
check "--top below 1 is refused, exit 2, naming the option" \
  "$([ "$rc" -eq 2 ] && grep -qF -- '--top must be 1 or more' <<< "$out" && echo ok || echo "exit $rc, said: $out")"
run "$GOOD" --seconds 0
check "--seconds of 0 is refused, exit 2, naming the option" \
  "$([ "$rc" -eq 2 ] && grep -qF -- '--seconds must be above 0' <<< "$out" && echo ok || echo "exit $rc, said: $out")"
run "$GOOD" --seconds 121
check "--seconds above 120 is refused, exit 2" \
  "$([ "$rc" -eq 2 ] && grep -qF -- '--seconds must be above 0 and at most 120' <<< "$out" && echo ok || echo "exit $rc, said: $out")"
run "$GOOD" --top 1
w_first="$(grep -A2 'Written in those' <<< "$out")"
check "--top 1 lists only the highest writer in the window" \
  "$([ "$rc" -eq 0 ] && grep -qF 'Photo-Editor' <<< "$w_first" && ! grep -qF 'sync-client' <<< "$w_first" && echo ok || echo "exit $rc, said: $out")"
life_rows="$(awk '/since each started/ { on = 1; next } on' <<< "$out")"
check "--top 1 lists only one program since each started, too" \
  "$([ "$rc" -eq 0 ] && [ "$(grep -c 'pid ' <<< "$life_rows")" -eq 1 ] && grep -qF 'Photo-Editor' <<< "$life_rows" && echo ok || echo "exit $rc, said: $out")"
# The readings list the programs in neither order, so an unsorted list fails this as a reversed one does.
run "$GOOD"
life_order="$(awk '/since each started/ { on = 1; next } on { print $NF }' <<< "$out" | tr '\n' ' ')"
check "the lifetime list runs from the highest writer to the lowest" \
  "$([ "$rc" -eq 0 ] && [ "$life_order" = "Photo-Editor sync-client quiet " ] && echo ok || echo "exit $rc, order: $life_order")"

# ---- 3. a readings file it cannot use ends in one line and exit 2, never a traceback ----
# shape <name> <file> <what the message must contain>
shape() {
  run "$2"
  check "$1: exit 2 with one line saying what is wrong, no traceback" \
    "$([ "$rc" -eq 2 ] && no_trace "$out" && grep -qF "$3" <<< "$out" && echo ok || echo "exit $rc, said: $out")"
}
shape "a readings file that is not there" "$TMP/missing.json" 'could not read the readings in DISK_WRITERS_SAMPLES'
printf '{"seconds": 10,\n' > "$TMP/cut.json"
shape "a readings file that is not JSON" "$TMP/cut.json" 'could not read the readings in DISK_WRITERS_SAMPLES'
printf '[1, 2, 3]\n' > "$TMP/list.json"
shape "readings whose top level is a list, not an object" "$TMP/list.json" 'not in the shape this reads'
for key in unread free total rows seconds; do
  python3 -c 'import json, sys; s = json.load(open(sys.argv[1], encoding="utf-8")); del s[sys.argv[2]]; json.dump(s, open(sys.argv[3], "w", encoding="utf-8"))' \
    "$GOOD" "$key" "$TMP/no-$key.json"
  shape "readings with no $key" "$TMP/no-$key.json" "no \"$key\""
done
python3 -c 'import json, sys; s = json.load(open(sys.argv[1], encoding="utf-8")); del s["unread"]["root"]; json.dump(s, open(sys.argv[2], "w", encoding="utf-8"))' \
  "$GOOD" "$TMP/no-root.json"
shape "readings whose unread count has no root" "$TMP/no-root.json" 'no "root"'
python3 -c 'import json, sys; s = json.load(open(sys.argv[1], encoding="utf-8")); del s["rows"][0]["window"]; json.dump(s, open(sys.argv[2], "w", encoding="utf-8"))' \
  "$GOOD" "$TMP/no-window.json"
shape "readings with a row that has no window" "$TMP/no-window.json" 'no "window"'
python3 -c 'import json, sys; s = json.load(open(sys.argv[1], encoding="utf-8")); s["free"] = [1]; json.dump(s, open(sys.argv[2], "w", encoding="utf-8"))' \
  "$GOOD" "$TMP/one-free.json"
shape "readings with one free space reading, not two" "$TMP/one-free.json" '"free"'
python3 -c 'import json, sys; s = json.load(open(sys.argv[1], encoding="utf-8")); s["rows"][0]["pid"] = "41"; json.dump(s, open(sys.argv[2], "w", encoding="utf-8"))' \
  "$GOOD" "$TMP/text-pid.json"
shape "readings with a pid written as text" "$TMP/text-pid.json" '"pid"'
# json.load reads NaN and Infinity as numbers, and a start far past any date as one too; each must
# be refused here, never reach round() or localtime() in the report and end in a traceback there.
sed -e 's/"seconds": 10,/"seconds": NaN,/' "$GOOD" > "$TMP/nan-seconds.json"
shape "readings whose seconds is NaN" "$TMP/nan-seconds.json" '"seconds"'
sed -e 's/"free": \[60000000000, 59000000000\]/"free": [Infinity, 59000000000]/' "$GOOD" > "$TMP/inf-free.json"
shape "readings whose free space is Infinity" "$TMP/inf-free.json" '"free"'
sed -e 's/"lifetime": 88000000000/"lifetime": -Infinity/' "$GOOD" > "$TMP/inf-lifetime.json"
shape "readings with a lifetime of minus Infinity" "$TMP/inf-lifetime.json" '"lifetime"'
sed -e 's/"start": 1764000000, "lifetime": 88000000000/"start": 1e20, "lifetime": 88000000000/' "$GOOD" > "$TMP/far-start.json"
shape "readings with a start far past any date" "$TMP/far-start.json" '"start"'
# A whole number too large for a float is still a number to json.load, and math.isfinite raises on it.
for field in seconds free lifetime window start; do
  python3 -c 'import json, sys
s = json.load(open(sys.argv[1], encoding="utf-8")); big = 10 ** 400; f = sys.argv[2]
if f in ("seconds",): s[f] = big
elif f == "free": s["free"][0] = big
else: s["rows"][0][f] = big
json.dump(s, open(sys.argv[3], "w", encoding="utf-8"))' "$GOOD" "$field" "$TMP/huge-$field.json"
  shape "readings with a 401 digit $field" "$TMP/huge-$field.json" "\"$field\""
done
# Figures that each fit a float can still overflow once the report adds or subtracts them, and print
# "inf MB"; no disk holds an exabyte, so a byte figure past one is refused.
sed -e 's/"window": 900000000/"window": 1e308/' -e 's/"window": 5000000}/"window": 1e308}/' "$GOOD" > "$TMP/sum-window.json"
shape "readings whose windows add up past what a float holds" "$TMP/sum-window.json" '"window"'
sed -e 's/"free": \[60000000000, 59000000000\]/"free": [1e308, -1e308]/' "$GOOD" > "$TMP/sum-free.json"
shape "readings whose free space readings differ by more than a float holds" "$TMP/sum-free.json" '"free"'
# A process id is a pid_t, and no count of programs can exceed how many pids there are, so a count
# past what a pid_t holds is not a reading of this Mac.
for field in pid total read root other gone refused new; do
  python3 -c 'import json, sys
s = json.load(open(sys.argv[1], encoding="utf-8")); f = sys.argv[2]; big = 2 ** 31
if f == "pid": s["rows"][0]["pid"] = big
elif f in ("total", "read"): s[f] = big
else: s["unread"][f] = big
json.dump(s, open(sys.argv[3], "w", encoding="utf-8"))' "$GOOD" "$field" "$TMP/count-$field.json"
  shape "readings whose $field is past what a pid_t holds" "$TMP/count-$field.json" "\"$field\""
done
# json.load recurses once per level of nesting, and a deep enough file exhausts the stack whichever
# python3 reads it.
python3 -c 'import sys; n = 3000000; open(sys.argv[1], "w").write("[" * n + "]" * n)' "$TMP/deep.json"
shape "readings nested three million deep" "$TMP/deep.json" 'could not read the readings in DISK_WRITERS_SAMPLES'

# ---- 4. a live reading it cannot make ends in one line and exit 2, never a report of nothing ----
# Free space is read before the process table, so a volume that is not there fails on any machine.
out="$(env -u DISK_WRITERS_SAMPLES DISK_WRITERS_PATH="$TMP/no-such-volume" python3 "$SCRIPT" --seconds 1 2>&1)"; rc=$?
check "a volume whose free space cannot be read: exit 2 naming it, no traceback" \
  "$([ "$rc" -eq 2 ] && no_trace "$out" && grep -qF "could not read free space on $TMP/no-such-volume" <<< "$out" && echo ok || echo "exit $rc, said: $out")"
# The process table: the script is loaded with its reader replaced by one that fails as libproc does
# where it is missing (OSError), and its own main() is run, so the handler under test is the shipped one.
out="$(env -u DISK_WRITERS_SAMPLES DISK_WRITERS_PATH="$TMP" python3 -B -c '
import importlib.util, sys
sys.dont_write_bytecode = True
spec = importlib.util.spec_from_file_location("disk_writers", sys.argv[1])
m = importlib.util.module_from_spec(spec)
spec.loader.exec_module(m)
def refuse(self):
    raise OSError("libproc is not here")
m.Proc.__init__ = refuse
sys.argv = ["disk-writers.py", "--seconds", "1"]
sys.exit(m.main())
' "$SCRIPT" 2>&1)"; rc=$?
check "a process table that cannot be read: exit 2 naming it, no traceback" \
  "$([ "$rc" -eq 2 ] && no_trace "$out" && grep -qF 'could not read the process table: libproc is not here' <<< "$out" && echo ok || echo "exit $rc, said: $out")"

# ---- 5. a name that cannot be printed as it stands is printed without the bad part, never a traceback ----
# A lone surrogate, which json.loads makes of an escape such as \ud800, cannot be written to a
# UTF-8 stdout; a byte that is not UTF-8 cannot be decoded from the file. Either one in a single
# program's name must not cost the whole report.
sed -e 's/"name": "Photo-Editor"/"name": "Photo-\\ud800-Editor"/' "$GOOD" > "$TMP/surrogate.json"
run "$TMP/surrogate.json"
check "a name holding a lone surrogate is printed without it, exit 0" \
  "$([ "$rc" -eq 0 ] && no_trace "$out" && grep -qF 'Editor' <<< "$out" && echo ok || echo "exit $rc, said: $out")"
# Only where a python3 file read of such a byte really fails under the helper's locale does this case
# measure anything; elsewhere it says UNMEASURED rather than passing with or without the fix.
if bad_byte_measured python-file "#3589 a readings file whose program name holds a byte that is not UTF-8"; then
  sed -e "s/\"name\": \"Photo-Editor\"/\"name\": \"Photo-$(printf '\377')-Editor\"/" "$GOOD" > "$TMP/byte.json"
  run "$TMP/byte.json"
  check "a name holding a byte that is not UTF-8 is printed without it, exit 0" \
    "$([ "$rc" -eq 0 ] && no_trace "$out" && grep -qF 'Editor' <<< "$out" && echo ok || echo "exit $rc, said: $out")"
fi

# ---- 6. every program name is cleaned before it is printed, as check-free-space.sh cleans ucomm ----
# A name is the last path piece of whatever file was run, chosen by whoever named it, and lands in the
# session's transcript. So only its first word is kept, then its last path piece, then only letters,
# digits, dot, underscore, dash and plus, at most 16 of them, and "unprintable name" when none is left.
# name_case <file> <name, as a JSON string>: readings holding one program with that name, written
# through json.dumps so the name reaches the script exactly as given.
name_case() {
  python3 -c 'import json, sys
name = json.loads(sys.argv[1])
s = {"seconds": 10, "free": [60000000000, 59000000000], "total": 300, "read": 1,
     "unread": {"root": 160, "other": 139, "gone": 0},
     "rows": [{"pid": 41, "name": name, "start": 1764000000, "lifetime": 88000000000, "window": 900000000}]}
json.dump(s, open(sys.argv[2], "w", encoding="utf-8"))' "$2" "$1"
}
name_case "$TMP/n-escape.json" '"x\u001b[2J\u0007\nRead 900 of 900 programs. 0 could not be read\u0007"'
run "$TMP/n-escape.json"
esc="$(printf '\033')"; bel="$(printf '\007')"
# A failure shows the output through cat -v, so a control byte in it reaches this terminal as text.
shown="$(cat -v <<< "$out")"
check "a name holding an escape, a bell and a newline prints neither control byte, nor any other" \
  "$([ "$rc" -eq 0 ] && ! grep -qF "$esc" <<< "$out" && ! grep -qF "$bel" <<< "$out" && ! LC_ALL=C grep -q '[[:cntrl:]]' <<< "$out" && echo ok || echo "exit $rc, said: $shown")"
check "and starts no line of its own: the report is exactly its 8 lines" \
  "$([ "$(wc -l <<< "$out" | tr -d ' ')" -eq 8 ] && echo ok || echo "$(wc -l <<< "$out" | tr -d ' ') lines: $shown")"
check "and cannot fake a second count line" \
  "$([ "$(grep -c '^Read [0-9]* of [0-9]* programs' <<< "$out")" -eq 1 ] && echo ok || echo "said: $shown")"
check "and is shown as its first word, cleaned" \
  "$(grep -qE 'pid 41 +x2J$' <<< "$out" && echo ok || echo "said: $out")"
name_case "$TMP/n-long.json" "\"$(printf 'a%.0s' $(seq 1 500))\""
run "$TMP/n-long.json"
check "a 500 character name is cut at 16 characters" \
  "$([ "$rc" -eq 0 ] && grep -qE ' a{16}$' <<< "$out" && ! grep -qE 'a{17}' <<< "$out" && echo ok || echo "exit $rc, said: $out")"
name_case "$TMP/n-none.json" '"\u0001\u0002é\ud800"'
run "$TMP/n-none.json"
check "a name with nothing printable is shown as unprintable name" \
  "$([ "$rc" -eq 0 ] && grep -qE 'pid 41 +unprintable name$' <<< "$out" && echo ok || echo "exit $rc, said: $out")"
name_case "$TMP/n-space.json" '"Photo Editor Helper"'
run "$TMP/n-space.json"
check "a name holding a space is named by its first word" \
  "$([ "$rc" -eq 0 ] && grep -qE 'pid 41 +Photo$' <<< "$out" && echo ok || echo "exit $rc, said: $out")"
name_case "$TMP/n-slash.json" '"/Applications/Tool.app/Contents/MacOS/tool+helper_2.1"'
run "$TMP/n-slash.json"
check "a name holding a slash is named by its last path piece" \
  "$([ "$rc" -eq 0 ] && grep -qE 'pid 41 +tool\+helper_2\.1$' <<< "$out" && ! grep -qF 'Applications' <<< "$out" && echo ok || echo "exit $rc, said: $out")"

# ---- 7. the reading itself, sample_this_mac, run on a made up process table ----
# Every section above hands the script finished readings, so the part that computes the window, the
# buckets and the rows is run here: the script is loaded with its process reader, free space,
# sleep and clock replaced by a table this suite writes, and its own sample_this_mac and report are run.
# Nothing here reads a real process. A table names, for each of the two readings, every pid then
# running: who it runs as ("me" for this user), when it started, and its count of bytes written,
# null where the read is refused. A pid missing from the second reading has ended.
cat > "$TMP/drive.py" <<'PY'
import importlib.util, json, os, sys
sys.dont_write_bytecode = True
spec = importlib.util.spec_from_file_location("disk_writers", sys.argv[1])
m = importlib.util.module_from_spec(spec)
spec.loader.exec_module(m)
table = json.load(open(sys.argv[2], encoding="utf-8"))
ME = os.getuid()
phase = {"n": 0}


def uid(v):
    return ME if v == "me" else v


class FakeProc:
    def _row(self, pid):
        return table["readings"][phase["n"]].get(str(pid))

    def pids(self):
        return sorted(int(p) for p in table["readings"][phase["n"]])

    def written(self, pid):
        r = self._row(pid)
        if r is None or uid(r["uid"]) != ME or r.get("w") is None:
            return None
        return r["w"], r["start"]

    def owner(self, pid):
        r = self._row(pid)
        return None if r is None else uid(r["uid"])

    def info(self, pid):
        r = self._row(pid)
        return ("prog%d" % pid, 1764000000) if r else (None, None)


m.Proc = FakeProc
m.volume_free = lambda path: table["free"][phase["n"]]
slept = []
clock = {"t": 1000.0}


# The clock moves a second past the sleep asked for, as a loaded machine oversleeps, so the seconds
# reported can be told apart from the seconds asked for.
def fake_sleep(s):
    slept.append(s)
    phase["n"] = 1
    clock["t"] += s + 1


m.time.sleep = fake_sleep
m.time.monotonic = lambda: clock["t"]
s = m.sample_this_mac(10, "/fixture")
u = s["unread"]
print("total=%d read=%d root=%d other=%d gone=%d refused=%d new=%d slept=%s"
      % (s["total"], s["read"], u["root"], u["other"], u["gone"], u.get("refused", 0), u.get("new", 0), slept))
print("free=%d,%d" % tuple(s["free"]))
print("seconds=%g" % s["seconds"])
for r in sorted(s["rows"], key=lambda r: r["pid"]):
    print("row pid=%d window=%d lifetime=%d%s" % (r["pid"], r["window"], r["lifetime"], " new" if r.get("new") else ""))
print("----")
print(m.report(s, 10))
PY
# drive <table file>: sets out and rc.
drive() {
  out="$(DISK_WRITERS_PATH=/fixture python3 -B "$TMP/drive.py" "$SCRIPT" "$1" 2>&1)"; rc=$?
}
# sums <out>: whether the first line's buckets add up to its total.
sums() {
  awk -F'[ =]' 'NR == 1 { exit !($2 == $4 + $6 + $8 + $10 + $12 + $14) }' <<< "$1"
}

# A program that starts during the window and writes 5 GB in it, as a burst writer's fresh worker
# does, beside one this user cannot read that also starts then.
TABLE="$TMP/table-new.json"
printf '%s\n' '{"free": [60000000000, 54000000000], "readings": [' \
  ' {"10": {"uid": "me", "start": 500, "w": 100000000}, "11": {"uid": 0, "start": 400, "w": null}},' \
  ' {"10": {"uid": "me", "start": 500, "w": 600000000}, "11": {"uid": 0, "start": 400, "w": null},' \
  '  "20": {"uid": "me", "start": 900, "w": 5000000000}, "21": {"uid": 0, "start": 950, "w": null}}]}' > "$TABLE"
drive "$TABLE"
check "a program started during the window is listed with its whole count as written in the window" \
  "$([ "$rc" -eq 0 ] && grep -qx 'row pid=20 window=5000000000 lifetime=5000000000 new' <<< "$out" && echo ok || echo "exit $rc, said: $out")"
w_lead="$(grep -A1 'Written in those' <<< "$out")"
check "and leads the window list, marked as started during the window" \
  "$(grep -qE 'pid 20 +prog20 \(started during the window\)$' <<< "$w_lead" && echo ok || echo "said: $out")"
check "one started during the window that this user cannot read is counted on its own line, never dropped" \
  "$(grep -qE '^total=4 read=2 root=1 other=0 gone=0 refused=0 new=1 ' <<< "$out" && grep -qxF '1 started during the window, could not be read: their writes are unknown, not zero.' <<< "$out" && echo ok || echo "said: $out")"
check "and the total accounts for every program seen at either reading" \
  "$(sums "$out" && grep -qF 'Read 2 of 4 programs.' <<< "$out" && grep -qF '5500 MB in all' <<< "$out" && echo ok || echo "said: $out")"
check "and with the new program read, what was read accounts for the fall, so no line says otherwise" \
  "$(! grep -qF 'the fall is larger than what could be read' <<< "$out" && echo ok || echo "said: $out")"

# Every bucket at once: pid 10 writes 500 MB in the window; 11 runs as root and 14 as another system
# user; 12 ends during the window; 13 ends and its pid is taken by a program started since; 15 wrote
# much once and nothing now; 16 runs as this user and refuses the read; 17's count goes backwards.
TABLE="$TMP/table-all.json"
printf '%s\n' '{"free": [60000000000, 59000000000], "readings": [' \
  ' {"10": {"uid": "me", "start": 500, "w": 100000000}, "11": {"uid": 0, "start": 400, "w": null},' \
  '  "12": {"uid": "me", "start": 450, "w": 50000000}, "13": {"uid": "me", "start": 300, "w": 9000000000},' \
  '  "14": {"uid": 205, "start": 300, "w": null}, "15": {"uid": "me", "start": 200, "w": 7000000000},' \
  '  "16": {"uid": "me", "start": 250, "w": null}, "17": {"uid": "me", "start": 100, "w": 2000000000}},' \
  ' {"10": {"uid": "me", "start": 500, "w": 600000000}, "11": {"uid": 0, "start": 400, "w": null},' \
  '  "13": {"uid": "me", "start": 999, "w": 10000},' \
  '  "14": {"uid": 205, "start": 300, "w": null}, "15": {"uid": "me", "start": 200, "w": 7000000000},' \
  '  "16": {"uid": "me", "start": 250, "w": null}, "17": {"uid": "me", "start": 100, "w": 1000000000}}]}' > "$TABLE"
drive "$TABLE"
check "the reading sleeps the seconds asked for, between free space read before and after" \
  "$([ "$rc" -eq 0 ] && grep -qE ' slept=\[10\]$' <<< "$out" && grep -qx 'free=60000000000,59000000000' <<< "$out" && echo ok || echo "exit $rc, said: $out")"
check "the seconds it reports are the seconds the window took, measured, not the seconds asked for" \
  "$(grep -qx 'seconds=11' <<< "$out" && grep -qF 'Written in those 11 seconds' <<< "$out" && echo ok || echo "said: $out")"
check "a program's window is its count at the second reading less its count at the first" \
  "$(grep -qx 'row pid=10 window=500000000 lifetime=600000000' <<< "$out" && echo ok || echo "said: $out")"
check "a program that wrote nothing in the window is still read, with a window of 0" \
  "$(grep -qx 'row pid=15 window=0 lifetime=7000000000' <<< "$out" && echo ok || echo "said: $out")"
check "root's, another system user's and a refusing program of this user's each go to their own bucket" \
  "$(grep -qE '^total=9 read=3 root=1 other=1 gone=3 refused=1 new=0 ' <<< "$out" && echo ok || echo "said: $out")"
check "and none of them is a row, so none is counted as zero writes" \
  "$(! grep -qE '^row pid=(11|14|16) ' <<< "$out" && echo ok || echo "said: $out")"
check "a reused pid is a new program with its whole count, never a negative or a huge figure" \
  "$(grep -qx 'row pid=13 window=10000 lifetime=10000 new' <<< "$out" && echo ok || echo "said: $out")"
# Rows 10, 13 and 15 are each pinned exactly above, so three rows in all means no other row: none for
# the count that went backwards, and none with a negative window.
check "a count that goes backwards is left out: the rows are exactly those three, and the total is theirs" \
  "$([ "$(grep -c '^row ' <<< "$out")" -eq 3 ] && grep -qF '500 MB in all' <<< "$out" && echo ok || echo "said: $out")"
check "the buckets add up to every program seen at either reading, and the report says each" \
  "$(sums "$out" && grep -qF 'Read 3 of 9 programs. 2 could not be read without a password (1 run as root, 1 as other system users)' <<< "$out" \
    && grep -qxF '1 running as this user refused the read too: their writes are unknown, not zero.' <<< "$out" \
    && grep -qxF '3 ended or could not be read again, and are left out: their writes are unknown, not zero.' <<< "$out" && echo ok || echo "said: $out")"

# Pid 30 runs as root at the first reading, ends in the window, and a program of this user's that
# refuses the read takes its pid before the second.
TABLE="$TMP/table-reused.json"
printf '%s\n' '{"free": [60000000000, 59000000000], "readings": [' \
  ' {"10": {"uid": "me", "start": 500, "w": 100000000}, "30": {"uid": 0, "start": 400, "w": null}},' \
  ' {"10": {"uid": "me", "start": 500, "w": 600000000}, "30": {"uid": "me", "start": 999, "w": null}}]}' > "$TABLE"
drive "$TABLE"
check "a program unread at the first reading is counted by who it ran as then, even once its pid has passed to another" \
  "$([ "$rc" -eq 0 ] && sums "$out" && grep -qE '^total=2 read=1 root=1 other=0 gone=0 refused=0 new=0 ' <<< "$out" && echo ok || echo "exit $rc, said: $out")"

# ---- 8. a fall much larger than what the programs read wrote is said so, with both figures ----
sed -e 's/"free": \[60000000000, 59000000000\]/"free": [60000000000, 54000000000]/' "$GOOD" > "$TMP/big-fall.json"
run "$TMP/big-fall.json"
check "a fall of 6000 MB against 905 MB written by the programs read says the writer may be unread" \
  "$([ "$rc" -eq 0 ] && grep -qxF 'Free space fell 6000 MB, and the programs read wrote 905 MB: the fall is larger than what could be read, and the writer may be one this user cannot read.' <<< "$out" && echo ok || echo "exit $rc, said: $out")"
run "$GOOD"
check "and a fall of 1000 MB against 905 MB written says nothing of the kind" \
  "$([ "$rc" -eq 0 ] && ! grep -qF 'the fall is larger' <<< "$out" && echo ok || echo "exit $rc, said: $out")"
# More than twice what was read but under 500 MB more: free space moves by that much for reasons no
# program's count shows, so the gap is left unsaid.
sed -e 's/"free": \[60000000000, 59000000000\]/"free": [60000000000, 59400000000]/' \
  -e 's/"window": 900000000/"window": 195000000/' "$GOOD" > "$TMP/small-gap.json"
run "$TMP/small-gap.json"
check "and a fall of 600 MB against 200 MB written, under 500 MB apart, says nothing of the kind either" \
  "$([ "$rc" -eq 0 ] && grep -qF 'fell 600 MB' <<< "$out" && grep -qF '200 MB in all' <<< "$out" && ! grep -qF 'the fall is larger' <<< "$out" && echo ok || echo "exit $rc, said: $out")"
# Programs that were read but wrote nothing in the window are not writers.
sed -e 's/"free": \[60000000000, 59000000000\]/"free": [60000000000, 60000000000]/' \
  -e 's/"window": 900000000/"window": 0/' -e 's/"window": 5000000}/"window": 0}/' "$GOOD" > "$TMP/all-zero.json"
run "$TMP/all-zero.json"
w_block="$(awk '/^Written in those/ { on = 1; next } on && /^$/ { exit } on' <<< "$out")"
check "readings in which no program wrote in the window say exactly that, and list no program under it" \
  "$([ "$rc" -eq 0 ] && [ "$w_block" = '  none of them wrote anything in the window' ] && echo ok || echo "exit $rc, under the heading: $w_block")"

echo ""
echo "passed: $pass, failed: $fail"
echo "SUITE-RESULT passed=$pass failed=$fail"
[ "$fail" -eq 0 ]
