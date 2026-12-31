#!/bin/bash

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
READER="$HERE/lib/session_registry.py"
passed=0; failed=0
eq() { if [ "$2" = "$3" ]; then passed=$((passed + 1)); else failed=$((failed + 1)); echo "  FAIL: $1"; echo "    wanted: [$2]"; echo "    got:    [$3]"; fi; }

T="$(mktemp -d "${TMPDIR:-/tmp}/session-registry.XXXXXX")" || T=""
case "${T%/}" in ''|"${HOME%/}")
  echo "FAIL: $(basename "$0"): no scratch folder could be made (mktemp gave '$T'). Refusing to run."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1 ;;
esac
alive=""; here=""
trap 'for p in $alive $here; do { kill "$p"; wait "$p"; } 2>/dev/null; done; chmod -R u+rwX "$T" 2>/dev/null; rm -rf "$T"' EXIT

CONF="$T/conf"; REG="$CONF/state/sessions"; PROCS="$CONF/sessions"; PROJ="$T/projects"
export CLAUDE_SESSION_REGISTRY_DIR="$REG" CLAUDE_PROJECTS_DIR="$PROJ"
unset CLAUDE_PROCESS_SESSIONS_DIR
NOW=1800000000000
FRESH=$((NOW - 10000)); SILENT=$((NOW - 20 * 60000))
SELF=self-0000

sleep 600 &
alive=$!
sleep 600 &
here=$!
bash -c 'exit 0' &
dead=$!
wait "$dead"
started="$(TZ=UTC0 LC_ALL=C ps -o lstart= -p "$alive" | awk '{$1 = $1; print}')"
case "$started" in *:*:*) passed=$((passed + 1)) ;; *) failed=$((failed + 1)); echo "  FAIL: the start time of the process standing in for a session could not be read: [$started]" ;; esac

start_over() {
  chmod -R u+rwX "$CONF" 2>/dev/null
  rm -rf "$CONF" "$PROJ"
  mkdir -p "$REG" "$PROCS" "$PROJ"
  record "$SELF" "$FRESH" null
  printf '{"pid":%s,"sessionId":"%s","cwd":"/work/%s"}' "$here" "$SELF" "$SELF" > "$PROCS/$here.json"
}
record() { printf '{"v":1,"sessionId":"%s","cwd":"/work/%s","repoRoot":null,"startedAt":1,"lastSeen":%s,"closedAt":%s,"edits":[],"extra":{}}' "$1" "$1" "$2" "$3" > "$REG/$1.json"; }
process() { printf '{"pid":%s,"sessionId":"%s","cwd":"/work/%s","procStart":"%s"}' "$1" "$2" "$2" "$3" > "$PROCS/$1.json"; }
ended() {
  local out rc
  out="$(printf '%s\n' "$@" | python3 -B "$READER" ended "$NOW" "$SELF" 2>/dev/null; exit "${PIPESTATUS[1]}")"; rc=$?
  [ "$rc" = 0 ] || printf 'the reader exited %s: ' "$rc"
  [ -z "$out" ] || printf '%s\n' "$out" | tr '\n' ' '
}
why_ended() { printf '%s\n' "$@" | python3 -B "$READER" ended "$NOW" "$SELF" 2>&1 >/dev/null; }
places() { python3 -B "$READER" places "$NOW" 2>&1 | tr '\t\n' '= '; }
short_of() { printf '%s' "$1" | python3 -c 'import hashlib, sys; print(hashlib.sha256(sys.stdin.buffer.read()).hexdigest()[:12])'; }
claim() { short_of "$1" | python3 -B "$READER" claims "$NOW" "$SELF" | cut -f 2,3; }

echo "session-registry: a session silent past five minutes whose process still runs is open (#4564)"
start_over
record asleep "$SILENT" null
process "$alive" asleep "$started"
eq "a sleeping Mac's live session is not among the ended ones" "" "$(ended asleep)"
eq "its folder is among the open sessions' places" "asleep=/work/asleep self-0000=/work/self-0000 " "$(places)"
eq "a claim it holds is open" "open	" "$(claim asleep)"

echo "session-registry: a session silent past five minutes whose process has gone has ended, as before (#4564)"
start_over
record crashed "$SILENT" null
eq "with no process record at all" "crashed " "$(ended crashed)"
eq "and its folder is not among the places" "self-0000=/work/self-0000 " "$(places)"
eq "and its claim is gone, with how long it was silent" "gone	it has been silent for 20 minutes" "$(claim crashed)"
process "$dead" crashed "$started"
eq "with a process record whose process is not running" "crashed " "$(ended crashed)"
rm -f "$PROCS/$dead.json"
process "$alive" crashed "Mon Jan  5 09:00:00 2026"
eq "with a process record whose number was given to a process started at another time" "crashed " "$(ended crashed)"
eq "and its folder is not among the places then either" "self-0000=/work/self-0000 " "$(places)"
record closed "$SILENT" "$SILENT"
process "$alive" closed "$started"
eq "a session that closed has ended whatever its process does" "closed " "$(ended closed)"

echo "session-registry: a check that could not be made reads as open (#4564)"
start_over
record silent "$SILENT" null
process "$alive" silent "no date this reader knows"
eq "control: a reader that fails is said, never read as nobody having ended" "the reader exited 2: " "$(READER="$T/no-reader.py" ended silent)"
eq "a start time that cannot be compared" "" "$(ended silent)"
printf '{"pid":%s,"sessionId":"silent"}' "$alive" > "$PROCS/$alive.json"
eq "a process record with no start time" "" "$(ended silent)"
printf '{"pid":' > "$PROCS/$alive.json"
eq "a running process whose record cannot be read, which may be this session's" "" "$(ended silent)"
case "$(claim silent)" in "unknown	it has been silent for 20 minutes, and the record of the running process $alive names no session this reader can tell: /"*"/conf/sessions/$alive.json is not JSON ("*")") passed=$((passed + 1)) ;; *) failed=$((failed + 1)); echo "  FAIL: its claim is not unknown naming that record's file and what is wrong with it: $(claim silent)" ;; esac
chmod 000 "$PROCS/$alive.json"
if [ -r "$PROCS/$alive.json" ]; then
  echo "SUITE-PART-UNMEASURED a record that may not be opened, because this user can read a file with no permissions (running as root?)"
else
  case "$(claim silent)" in *"/conf/sessions/$alive.json could not be opened (Permission denied)") passed=$((passed + 1)) ;; *) failed=$((failed + 1)); echo "  FAIL: a record that may not be opened is not said as that, apart from one that is not JSON: $(claim silent)" ;; esac
fi
chmod 600 "$PROCS/$alive.json"
printf '{"pid":%s,"sessionId":"not an id"}' "$alive" > "$PROCS/$alive.json"
case "$(claim silent)" in *"/conf/sessions/$alive.json holds no session id this reader accepts") passed=$((passed + 1)) ;; *) failed=$((failed + 1)); echo "  FAIL: a record with no session id is not said as that: $(claim silent)" ;; esac
printf '{"pid":' > "$PROCS/$alive.json"
case "$(places)" in *"$alive names no session"*"may be missing"*) passed=$((passed + 1)) ;; *) failed=$((failed + 1)); echo "  FAIL: the places are given although the unread record may be a session's the registry does not list: $(places)" ;; esac
record silent "$SILENT" "$SILENT"
eq "control: one that closed has ended whatever cannot be read" "silent " "$(ended silent)"
record silent "$SILENT" null
rm -f "$PROCS/$alive.json"
ln -s "$PROCS/removed" "$PROCS/$alive.json"
eq "a process record gone by the time it is opened, as when its session exits then, hides nobody" "silent " "$(ended silent)"
eq "and every place is still given" "self-0000=/work/self-0000 " "$(places)"
rm -f "$PROCS/$alive.json"
mkdir -p "$T/bin"
printf '#!/bin/sh\nexit 7\n' > "$T/bin/ps"; chmod +x "$T/bin/ps"
process "$alive" silent "Mon Jan  5 09:00:00 2026"
eq "control: read by the real ps that process record names another process" "silent " "$(ended silent)"
eq "a ps that fails" "" "$(PATH="$T/bin:$PATH" ended silent)"
printf '{"pid":' > "$PROCS/$alive.json"
eq "control: a damaged record written after its process started may be this session's" "" "$(ended silent)"
system="$(python3 -B "$HERE/lib/os_clock.py" now)"; system="${system%%.*}"
case "$system" in ''|*[!0-9]*) failed=$((failed + 1)); echo "  FAIL: the system's own clock could not be read, so the next row asks nothing: [$system]" ;; *) passed=$((passed + 1)) ;; esac
eq "a process's start is moved onto the wall clock the record was stamped by, with the system's clock said to be a day earlier than it is" "silent " "$(OS_CLOCK_NOW="$((system - 86400))" ended silent)"
touch -t 202001010000 "$PROCS/$alive.json"
eq "a damaged record last written before the process now holding its number started is not that process's, and hides nobody" "silent " "$(ended silent)"
eq "and every place is still given" "self-0000=/work/self-0000 " "$(places)"
eq "where that process's start cannot be read, the same record still reads as open" "" "$(PATH="$T/bin:$PATH" ended silent)"
rm -rf "$PROCS"
eq "no folder of process records" "" "$(ended silent)"
case "$(places)" in *"process records"*"could not be read"*"may be missing"*) passed=$((passed + 1)) ;; *) failed=$((failed + 1)); echo "  FAIL: the places are given although no process record could be read: $(places)" ;; esac
eq "a session no longer in the registry is not called ended then either" "" "$(ended nowhere)"

echo "session-registry: a live session whose record another session archived after a long sleep is open (#4564)"
start_over
process "$alive" moved "$started"
eq "it is not among the ended ones" "" "$(ended moved)"
eq "its folder is among the places" "self-0000=/work/self-0000 moved=/work/moved " "$(places)"
mkdir -p "$CONF/state/sessions-archive/2027-01-15"
printf '{}' > "$CONF/state/sessions-archive/2027-01-15/moved.json"
eq "its claim is open though the archive holds its record" "open	" "$(claim moved)"
rm -f "$PROCS/$alive.json"
eq "control: with its process gone the archive says it ended" "gone	it ended and its record was archived" "$(claim moved)"
eq "control: and it is among the ended ones" "moved " "$(ended moved)"
rm -rf "$PROCS"
eq "where no process record can be read the archive alone is no proof" "unknown" "$(claim moved | cut -f 1)"

echo "session-registry: a damaged record of a running session still stops a reader that needs every place (#4564)"
start_over
printf '{"v":1,' > "$REG/damaged.json"
touch -t 202001010000 "$REG/damaged.json"
eq "control: an old damaged record of no running session is passed over" "self-0000=/work/self-0000 " "$(places)"
process "$alive" damaged "$started"
case "$(places)" in *"damaged.json"*"cannot be read"*) passed=$((passed + 1)) ;; *) failed=$((failed + 1)); echo "  FAIL: an old damaged record of a running session was passed over" ;; esac

echo "session-registry: the session asking is believed about others only by its own fresh stamp, so nothing is removed that was kept before (#4564)"
start_over
record "$SELF" "$SILENT" null
process "$alive" "$SELF" "$started"
record closed "$SILENT" "$SILENT"
eq "a silent asker, its process running, still gets no session called ended" "" "$(ended closed absent)"
eq "and every claim unknown" "unknown" "$(claim closed | cut -f 1)"
record "$SELF" "$FRESH" null
eq "control: stamped, it is told both have ended" "closed absent " "$(ended closed absent)"

echo "session-registry: a script asking for a session that only an ended process is recorded for is told nothing of the others (#6115)"
start_over
record silent "$SILENT" null
eq "control: with its own process recorded, a silent session with none has ended" "silent " "$(ended silent)"
eq "control: and its claim is gone" "gone" "$(claim silent | cut -f 1)"
rm "$PROCS/$here.json"
process "$dead" "$SELF" "$started"
eq "the silent session is not among the ended ones" "" "$(ended silent)"
said="$(claim silent)"
eq "and its claim is unknown" "unknown" "$(cut -f 1 <<< "$said")"
case "$said" in *"no running process for session $SELF, which is the one asking"*) passed=$((passed + 1)) ;; *) failed=$((failed + 1)); echo "  FAIL: the reason does not name the session asking: [$said]" ;; esac

echo "session-registry: the shell's reader and the mod's give one answer on one folder of process records (#6115)"
CASES="$HERE/../mods/session-registry/tests/process-records.ts"
cat > "$T/table.py" <<'PY'
import json, os, shutil, sys
reader, cases, root, one, two, gone, now = sys.argv[1:8]
sys.path.insert(0, os.path.dirname(reader))
import session_registry as sr
text = open(cases, encoding="utf-8").read()
now = int(now)
slots = {"RUNNING-1": one, "RUNNING-2": two, "ENDED": gone}
rows = json.loads(text[text.index("= [") + 2:])
for c in rows:
    shutil.rmtree(root, ignore_errors=True)
    registry, folder = os.path.join(root, "state", "sessions"), os.path.join(root, "sessions")
    os.makedirs(registry)
    for sid, seen in [(s, now) for s in c["stamped"]] + [("quiet", now - 20 * 60000)]:
        with open(os.path.join(registry, sid + ".json"), "w") as fh:
            json.dump({"sessionId": sid, "lastSeen": seen, "closedAt": None}, fh)
    if c["folder"] is not None:
        os.makedirs(folder)
    for name, held in (c["folder"] or {}).items():
        pid = next((slots[s] for s in slots if s in name), one)
        for s in slots:
            name = name.replace(s, slots[s])
        if isinstance(held, dict) and held.get("procStart"):
            held = dict(held, procStart=sr.started(int(pid)) if held["procStart"] == "ITS OWN" and pid != gone else "Mon Jan 5 09:00:00 2026")
        with open(os.path.join(folder, name), "w") as fh:
            fh.write(held if isinstance(held, str) else json.dumps(held))
    r = sr.Registry(registry, now, c["asker"])
    said = r.session("quiet")[0]
    why = r.processes.unread or ""
    ok = said == c["quiet"] and c["why"] in why and (said == "unknown") == bool(why and "quiet" not in r.processes.running)
    print("%s\t%s\t%s: %s" % ("ok" if ok else "FAIL", c["what"], said, why))
print("read\t%d" % len(rows))
PY
table="$(python3 -B "$T/table.py" "$READER" "$CASES" "$T/table" "$alive" "$here" "$dead" "$NOW" 2>&1)"
while IFS=$'\t' read -r verdict what got; do
  case "$verdict" in
    ok) passed=$((passed + 1)) ;;
    read) table_read="$what" ;;
    *) failed=$((failed + 1)); echo "  FAIL: where $what"; echo "    got:    [$got]" ;;
  esac
done <<<"$table"
if [ "${table_read:-0}" -gt 0 ]; then passed=$((passed + 1)); else failed=$((failed + 1)); echo "  FAIL: the table of cases shared with the mod was not read to its end: $table"; fi

echo "session-registry: with no process record of a session known to run, nothing is called ended, and each answer says why (#6115)"
start_over
rm -f "$PROCS"/*
record silent "$SILENT" null
eq "none for the session asking" "" "$(ended silent)"
eq "nor is one the registry does not hold" "" "$(ended nowhere)"
for sid in silent nowhere; do
  case "$(why_ended "$sid")" in "session_registry.py: Claude Code's process records /"*"/conf/sessions name no running process for session $SELF, which is the one asking") passed=$((passed + 1)) ;; *) failed=$((failed + 1)); echo "  FAIL: asked whether $sid has ended, the reader does not say why it cannot tell: [$(why_ended "$sid")]" ;; esac
done
case "$(claim silent)" in "unknown	it has been silent for 20 minutes, and Claude Code's process records /"*"/conf/sessions name no running process for session $SELF, which is the one asking") passed=$((passed + 1)) ;; *) failed=$((failed + 1)); echo "  FAIL: a claim is not unknown naming the folder and the session: $(claim silent)" ;; esac
case "$(places)" in *"process records"*"name no running process for session $SELF"*"may be missing"*) passed=$((passed + 1)) ;; *) failed=$((failed + 1)); echo "  FAIL: the places are given although no record names a session known to run: $(places)" ;; esac
record silent "$SILENT" "$SILENT"
eq "control: one that closed has still ended" "silent " "$(ended silent)"
eq "control: and that answer leaves nothing in doubt, so no reason is given" "" "$(why_ended silent)"
rm -f "$REG"/*.json
eq "with no session stamped lately, a scheduled reader is told every place there is: none" "" "$(places)"

{ kill "$here"; wait "$here"; } 2>/dev/null
here=""
{ kill "$alive"; wait "$alive"; } 2>/dev/null
alive=""
printf 'SUITE-RESULT passed=%d failed=%d\n' "$passed" "$failed"
[ "$failed" = 0 ]
