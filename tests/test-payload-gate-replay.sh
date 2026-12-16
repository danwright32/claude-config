#!/usr/bin/env bash
# Tests for tools/payload-gate-replay.sh (claude-config#5148): a replay of recorded refusals of the
# payload write gate through two versions of it, with planted controls.
#
# What this suite holds:
#   1. one gate against itself answers every row the same, and says so with exit 0;
#   2. a version that answers one row differently is named, row by row, with exit 1;
#   3. a replay that measured nothing says so with exit 3: a control answered other than planted,
#      a watcher that died, records it cannot read, a results file of another replay;
#   4. a record's script copy is put back where the gate reads it, and a record that kept no
#      command is listed and never counted as answered;
#   5. both kinds of records are read, and a git ref is run as it was at that commit;
#   6. a run stopped partway goes on from its results file.
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
. "$ROOT/payload/hooks/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

TOOL="$ROOT/tools/payload-gate-replay.sh"
HOOKS="$ROOT/payload/hooks"
pass=0
fail=0
check() { if [[ "$2" == "ok" ]]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1 ($2)"; fi; }
not_run(){
  echo "test-payload-gate-replay: $1" >&2
  printf 'SUITE-NOT-RUN %s\n' "$1"
  printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
  exit 2
}
[ -f "$HOOKS/payload-write-gate.sh" ] || not_run "needs payload/hooks/payload-write-gate.sh"

T_MADE="$(mktemp -d "${TMPDIR:-/tmp}/payload-gate-replay.XXXXXXXX")" || not_run "mktemp -d made no folder to work in"
T="$(cd "$T_MADE" && pwd -P)" || not_run "cannot enter $T_MADE"
[ -n "$T" ] && [ -d "$T" ] || not_run "the work folder resolved to nothing"
trap 'rm -rf "$T"' EXIT

RC=0; OUT=""
replay(){ # replay <args...>: OUT is everything said, RC the exit code
  OUT="$(bash "$TOOL" --work "$T/work" "$@" 2>&1)"; RC=$?
}
exits(){ [ "$RC" -eq "$2" ] && check "$1" ok || check "$1" "exit $RC, not $2: ${OUT:0:300}"; }
says(){ case "$OUT" in *"$2"*) check "$1" ok ;; *) check "$1" "did not say '$2': ${OUT:0:300}" ;; esac; }
row_is(){ # row_is <name> <results file> <row> <old rc> <new rc> <verdict>
  local got; got="$(awk -F'\t' -v r="$3" '$1 == r { print $2 " " $3 " " $4 }' "$2")"
  [ "$got" = "$4 $5 $6" ] && check "$1" ok || check "$1" "row $3 was '$got', not '$4 $5 $6'"
}

# A log as the gate writes it: three records, one of them with a script copy.
mkdir -p "$T/log/files"
REC_CWD="/replay-recorded/checkout"
printf 'ln -s ../tests/a.sh payload/hooks/z.sh\n' > "$T/mk2.sh"
BLOB="$(git hash-object "$T/mk2.sh")"
cp "$T/mk2.sh" "$T/log/files/$BLOB"
python3 - "$T/log/refusals.jsonl" "$REC_CWD" "$BLOB" <<'PY'
import json, sys
out, cwd, blob = sys.argv[1:4]
base = {"v": 1, "at": "2026-12-16T19:00:00Z", "tool": "Bash", "cwd": cwd, "reading": "lines", "redacted": 0,
        "withheld": "", "files": []}
rows = [
    dict(base, input={"command": "echo x > @DEV@/payload/LESSONS.md"}),
    dict(base, input={"command": "cat @DEV@/payload/LESSONS.md # DIFFER-ME"}),
    dict(base, input={"command": "cd @DEV@ && bash tests/mk2.sh"},
         files=[{"path": cwd + "/tests/mk2.sh", "blob": blob, "kept": True, "why": "", "redacted": 0}]),
    dict(base, input=None, withheld="the command is longer than 64 KB, and a record keeps none cut short"),
]
with open(out, "w") as f:
    for r in rows:
        f.write(json.dumps(r) + "\n")
PY

echo "1. one gate against itself"
replay --old "$HOOKS" --new "$HOOKS" --log "$T/log" --results "$T/same.tsv"
exits "s01: every verdict the same is exit 0" 0
says "s01: and it says so" "same 3, differ 0"
says "s02: the controls were answered as planted" "8 controls answered as planted"
row_is "s03: the redirect is refused by both" "$T/same.tsv" refusals-0000 2 2 same
row_is "s04: the read is let through by both" "$T/same.tsv" refusals-0001 0 0 same
row_is "s05: the script copy is put back, so its link is read and refused" "$T/same.tsv" refusals-0002 2 2 same
row_is "s06: a record that kept no command is listed, never answered" "$T/same.tsv" refusals-0003 - - unreplayable
ls "$T/work" 2>/dev/null | grep -q '^fix\.' \
  && check "s07: the fixture is taken away at the end" "$(ls "$T/work")" || check "s07: the fixture is taken away at the end" ok

echo "2. a version that answers differently"
mkdir -p "$T/differ"
cat > "$T/differ/payload-write-gate.sh" <<EOF
#!/usr/bin/env bash
payload="\$(cat)"
case "\$payload" in *DIFFER-ME*) echo "claude-sync: REFUSED planted difference" >&2; exit 2 ;; esac
printf '%s' "\$payload" | bash "$HOOKS/payload-write-gate.sh"
EOF
replay --old "$HOOKS" --new "$T/differ" --log "$T/log" --results "$T/differ.tsv"
exits "d01: a verdict that differs is exit 1" 1
says "d02: the row is named with both answers" "DIFFERS refusals-0001: old 0, new 2"
row_is "d03: and its line says so" "$T/differ.tsv" refusals-0001 0 2 DIFFERS
row_is "d04: the rows it answers alike stay the same" "$T/differ.tsv" refusals-0000 2 2 same

echo "3. a replay that measured nothing"
mkdir -p "$T/open"
printf '#!/usr/bin/env bash\ncat >/dev/null\nexit 0\n' > "$T/open/payload-write-gate.sh"
replay --old "$HOOKS" --new "$T/open" --log "$T/log" --results "$T/open.tsv"
exits "m01: a gate that lets everything through fails a control, exit 3" 3
says "m01: naming the control" "c01-redirect-into-payload"
grep -q 'refusals-0000' "$T/open.tsv" 2>/dev/null && check "m02: and no row is answered after it" "a row was" || check "m02: and no row is answered after it" ok

mkdir -p "$T/killer"
cat > "$T/killer/payload-write-gate.sh" <<EOF
#!/usr/bin/env bash
payload="\$(cat)"
case "\$payload" in *DIFFER-ME*) kill "\$(cat "\$SYNC_WATCH_PID_FILE")" ;; esac
printf '%s' "\$payload" | bash "$HOOKS/payload-write-gate.sh"
EOF
replay --old "$HOOKS" --new "$T/killer" --log "$T/log" --results "$T/killer.tsv"
exits "m03: a watcher that died is exit 3" 3
says "m03: naming the row it died at" "died at refusals-0001"

replay --old "$HOOKS" --new "$T/differ" --log "$T/log" --results "$T/same.tsv"
exits "m04: a results file made with other versions is not added to" 3
says "m04: and it says why" "other versions or records"

replay --old "$HOOKS" --new "$HOOKS" --log "$T/nolog" --results "$T/none.tsv"
exits "m05: a log folder with no records is exit 3" 3

printf 'not a record\n' > "$T/bad.jsonl"
replay --old "$HOOKS" --new "$HOOKS" --records "$T/bad.jsonl" --results "$T/bad.tsv"
exits "m06: a line that is no record is listed, not taken for a call" 0
row_is "m06: as unreplayable" "$T/bad.tsv" bad-0000 - - unreplayable

replay --old "$HOOKS" --new "$HOOKS"
exits "m07: a usage mistake is exit 2" 2

rm -f "$T/log/files/$BLOB"
replay --old "$HOOKS" --new "$HOOKS" --log "$T/log" --results "$T/gone.tsv"
exits "m08: with the script copy gone the replay still runs" 0
awk -F'\t' '$1 == "refusals-0002" { print $5 }' "$T/gone.tsv" | grep -q 'copy gone' \
  && check "m08: and the row says its copy is gone" ok || check "m08: and the row says its copy is gone" "$(grep refusals-0002 "$T/gone.tsv")"
cp "$T/mk2.sh" "$T/log/files/$BLOB"

echo "4. both kinds of records, and a git ref"
python3 - "$T/study.json" <<'PY'
import json, sys
json.dump([{"id": "b", "ts": "2026-12-01T10:00:01Z", "tool": "Bash", "kind": "unplaced", "cwd": "/gone",
            "input": {"command": 'echo x > "$RA/payload/x"'}},
           {"id": "a", "ts": "2026-12-01T10:00:00Z", "tool": "Edit", "kind": "edit", "cwd": "/gone",
            "input": {"file_path": "@DEV@/payload/LESSONS.md", "old_string": "a", "new_string": "b"}}],
          open(sys.argv[1], "w"))
PY
replay --old "$HOOKS" --new "$HOOKS" --records "$T/study.json" --results "$T/study.tsv"
exits "k01: a list counted from transcripts is read" 0
row_is "k02: in time order, named by place and kind" "$T/study.tsv" 000-edit 2 2 same
row_is "k03: the second" "$T/study.tsv" 001-unplaced 2 2 same

mkdir -p "$T/repo/payload/hooks/lib"
cp "$HOOKS/payload-write-gate.sh" "$T/repo/payload/hooks/"
cp -R "$HOOKS/lib/." "$T/repo/payload/hooks/lib/"
git init -q "$T/repo" && git -C "$T/repo" add -A && git -C "$T/repo" -c user.name=replay -c user.email=replay@example.invalid commit -q -m gate
SHA="$(git -C "$T/repo" rev-parse HEAD 2>/dev/null)"
if [ -n "$SHA" ]; then
  replay --old "$SHA" --new "$HOOKS" --repo "$T/repo" --log "$T/log" --results "$T/ref.tsv"
  exits "k04: a git ref is exported and run against a folder" 0
  says "k04: and named by its commit" "old: commit $SHA"
  replay --old no-such-ref --new "$HOOKS" --repo "$T/repo" --log "$T/log" --results "$T/noref.tsv"
  exits "k05: a ref that names nothing is exit 3" 3
else
  check "k04: a git ref is exported and run against a folder" "the throwaway repository could not be made"
fi

echo "5. a run stopped partway"
replay --old "$HOOKS" --new "$HOOKS" --log "$T/log" --results "$T/part.tsv" --max 1
exits "p01: one row this time" 0
says "p01: with the rest left" "1 rows run this time, 1 in $T/part.tsv, 3 left"
replay --old "$HOOKS" --new "$HOOKS" --log "$T/log" --results "$T/part.tsv"
says "p02: the next run does the rest" "3 rows run this time, 4 in $T/part.tsv, 0 left"
[ "$(grep -c -v '^#' "$T/part.tsv")" = 4 ] && check "p03: each row once" ok || check "p03: each row once" "$(grep -c -v '^#' "$T/part.tsv") lines"

echo
echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
