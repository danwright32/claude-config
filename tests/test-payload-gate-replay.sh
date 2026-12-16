#!/usr/bin/env bash
# Tests for tools/payload-gate-replay.sh: a replay of recorded refusals of the payload write gate
# through two versions of it, with planted controls.
#
# What this suite holds:
#   1. one gate against itself answers every row the same, and says so with exit 0;
#   2. a version that answers one row differently is named, row by row, with exit 1, and so is a
#      recorded refusal that neither version refuses;
#   3. a replay that measured nothing says so with exit 3: a control answered other than planted,
#      a watcher that died, records it cannot read or that hold no call to replay, a results file
#      of another replay;
#   4. a script file a record names is brought back from git by its blob, or from disk while its
#      sha256 still matches, and a row whose file cannot be brought back is listed, never run;
#   5. both kinds of records are read, and a git ref is run as it was at that commit;
#   6. a run stopped partway says rows are left with exit 4, and goes on from its results file.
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
flags_say(){ # flags_say <name> <results file> <row> <text>
  awk -F'\t' -v r="$3" '$1 == r { print $5 }' "$2" | grep -q -F "$4" \
    && check "$1" ok || check "$1" "row $3 flags were '$(awk -F'\t' -v r="$3" '$1 == r { print $5 }' "$2")'"
}
records(){ # records <file> <json list of [command, files, withheld]>: a log as the gate writes it
  python3 - "$1" "$REC" "$2" <<'PY'
import json, sys
out, cwd, spec = sys.argv[1], sys.argv[2], json.loads(sys.argv[3])
with open(out, "w") as f:
    for command, files, withheld in spec:
        r = {"v": 1, "at": "2026-12-16T19:00:00Z", "tool": "Bash", "cwd": cwd, "readings": ["lines"],
             "redacted": 0, "withheld": withheld, "files": [dict(e, path=cwd + "/" + e["path"]) for e in files],
             "input": None if withheld else {"command": command}}
        f.write(json.dumps(r) + "\n")
PY
}

# The checkout the refusals were recorded in: one script git tracks, whose text on disk has changed
# since, so it can only be read back from git; and one git does not track, still as recorded.
REC="$T/rec"
mkdir -p "$REC/tests"
printf 'ln -s ../tests/a.sh payload/hooks/z.sh\n' > "$REC/tests/mk2.sh"
git init -q "$REC" && git -C "$REC" add tests/mk2.sh \
  && git -C "$REC" -c user.name=replay -c user.email=replay@example.invalid commit -q -m rec || not_run "the recorded checkout could not be made"
BLOB="$(git hash-object "$REC/tests/mk2.sh")"
printf 'echo changed since\n' > "$REC/tests/mk2.sh"
printf 'ln -s ../tests/a.sh payload/hooks/y.sh\n' > "$REC/tests/mk3.sh"
SHA3="$(shasum -a 256 "$REC/tests/mk3.sh" | cut -d' ' -f1)"
printf 'echo not as recorded\n' > "$REC/tests/mk4.sh"
SHA4="$(printf 'ln -s ../tests/a.sh payload/hooks/x.sh\n' | shasum -a 256 | cut -d' ' -f1)"

mkdir -p "$T/log"
records "$T/log/refusals.jsonl" "$(cat <<EOF
[["echo x > @DEV@/payload/LESSONS.md", [], ""],
 ["echo x > @DEV@/payload/LESSONS.md # DIFFER-ME", [], ""],
 ["cd @DEV@ && bash tests/mk2.sh", [{"path": "tests/mk2.sh", "tracked": true, "blob": "$BLOB"}], ""],
 [null, [], "the command is longer than 64 KB, and a record keeps none cut short"],
 ["cd @DEV@ && bash tests/mk3.sh", [{"path": "tests/mk3.sh", "tracked": false, "sha256": "$SHA3"}], ""],
 ["cd @DEV@ && bash tests/mk4.sh", [{"path": "tests/mk4.sh", "tracked": false, "sha256": "$SHA4"}], ""]]
EOF
)"
printf '{"v": 1, "at": "2026-12-16T19:01:00Z", "why": "No space left on device"}\n%.0s' 1 2 > "$T/log/lost.jsonl"

echo "1. one gate against itself"
replay --old "$HOOKS" --new "$HOOKS" --log "$T/log" --results "$T/same.tsv"
exits "s01: every verdict the same is exit 0" 0
says "s01: and it says so" "same 4, differ 0, refused by neither 0"
says "s02: the controls were answered as planted" "8 controls answered as planted"
row_is "s03: the redirect is refused by both" "$T/same.tsv" refusals-0000 2 2 same
row_is "s04: the second redirect too" "$T/same.tsv" refusals-0001 2 2 same
row_is "s05: a script git tracks is read back from git, though its text on disk has changed" "$T/same.tsv" refusals-0002 2 2 same
row_is "s06: a record that kept no command is listed, never answered" "$T/same.tsv" refusals-0003 - - unreplayable
row_is "s07: a script git does not track is used from disk while its sha256 matches" "$T/same.tsv" refusals-0004 2 2 same
row_is "s08: one whose text has changed since is listed, never answered" "$T/same.tsv" refusals-0005 - - unreplayable
flags_say "s08: and says why" "$T/same.tsv" refusals-0005 "changed since it was recorded"
says "s09: refusals the log could not keep are counted" "2 refusals were not written to the log"
ls "$T/work" 2>/dev/null | grep -q '^fix\.' \
  && check "s10: the fixture is taken away at the end" "$(ls "$T/work")" || check "s10: the fixture is taken away at the end" ok
[ ! -e "$REC/tests/mk2.sh.replay" ] && [ "$(cat "$REC/tests/mk2.sh")" = "echo changed since" ] \
  && check "s11: the recorded checkout is only read" ok || check "s11: the recorded checkout is only read" "$(ls "$REC/tests")"

echo "2. a version that answers differently, and a refusal neither version makes"
mkdir -p "$T/differ"
cat > "$T/differ/payload-write-gate.sh" <<EOF
#!/usr/bin/env bash
payload="\$(cat)"
case "\$payload" in *DIFFER-ME*) exit 0 ;; esac
printf '%s' "\$payload" | bash "$HOOKS/payload-write-gate.sh"
EOF
replay --old "$HOOKS" --new "$T/differ" --log "$T/log" --results "$T/differ.tsv"
exits "d01: a verdict that differs is exit 1" 1
says "d02: the row is named with both answers" "DIFFERS refusals-0001: old 2, new 0"
row_is "d03: and its line says so" "$T/differ.tsv" refusals-0001 2 0 DIFFERS
row_is "d04: the rows it answers alike stay the same" "$T/differ.tsv" refusals-0000 2 2 same

mkdir -p "$T/r01"
records "$T/r01/refusals.jsonl" '[["echo x > @DEV@/payload/LESSONS.md", [], ""], ["cat @DEV@/payload/LESSONS.md", [], ""]]'
replay --old "$HOOKS" --new "$HOOKS" --log "$T/r01" --results "$T/r01.tsv"
exits "r01: a recorded refusal that neither version refuses is exit 1" 1
row_is "r01: and its line says refused by neither, never same" "$T/r01.tsv" refusals-0001 0 0 UNREPRODUCED
says "r01: it is named" "REFUSED BY NEITHER refusals-0001"
says "r01: and counted apart from same" "same 1, differ 0, refused by neither 1"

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
exits "m06: records holding no call to replay are exit 3" 3
row_is "m06: and the line is listed as unreplayable" "$T/bad.tsv" bad-0000 - - unreplayable

: > "$T/empty.jsonl"
replay --old "$HOOKS" --new "$HOOKS" --records "$T/empty.jsonl" --results "$T/empty.tsv"
exits "r02: an empty records file is exit 3" 3
printf '[]\n' > "$T/emptylist.json"
replay --old "$HOOKS" --new "$HOOKS" --records "$T/emptylist.json" --results "$T/emptylist.tsv"
exits "r03: an empty list is exit 3" 3
mkdir -p "$T/r04"
records "$T/r04/refusals.jsonl" '[[null, [], "the command is longer than 64 KB, and a record keeps none cut short"]]'
replay --old "$HOOKS" --new "$HOOKS" --log "$T/r04" --results "$T/r04.tsv"
exits "r04: every record withheld is exit 3" 3
says "r04: and it says nothing was replayed" "no row was replayed"
replay --old "$HOOKS" --new "$HOOKS" --log "$T/r01" --results "$T/r06.tsv" --max 0
exits "r06: --max 0 replays nothing, exit 3" 3

replay --old "$HOOKS" --new "$HOOKS"
exits "m07: a usage mistake is exit 2" 2

mkdir -p "$T/gone"
records "$T/gone/refusals.jsonl" "$(cat <<EOF
[["echo x > @DEV@/payload/LESSONS.md", [], ""],
 ["cd @DEV@ && bash tests/mk2.sh", [{"path": "tests/mk2.sh", "tracked": true, "blob": "0000000000000000000000000000000000000001"}], ""],
 ["cd @DEV@ && bash tests/mk5.sh", [{"path": "tests/mk5.sh", "tracked": false, "why": "it could not be read again (Permission denied)"}], ""]]
EOF
)"
replay --old "$HOOKS" --new "$HOOKS" --log "$T/gone" --results "$T/gone.tsv"
exits "m08: with a file git cannot give back the replay still runs the rest" 0
row_is "m08: and that row is listed, never answered" "$T/gone.tsv" refusals-0001 - - unreplayable
flags_say "m08: saying git does not hold it" "$T/gone.tsv" refusals-0001 "not in git"
row_is "m09: a file the record holds no hash of is listed too" "$T/gone.tsv" refusals-0002 - - unreplayable
flags_say "m09: saying why" "$T/gone.tsv" refusals-0002 "not recorded"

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
exits "p01: one row this time, with rows left, is exit 4" 4
says "p01: with the rest left" "1 rows run this time, 1 in $T/part.tsv, 5 left"
replay --old "$HOOKS" --new "$HOOKS" --log "$T/log" --results "$T/part.tsv"
exits "p02: the next run does the rest, exit 0" 0
says "p02: and says so" "5 rows run this time, 6 in $T/part.tsv, 0 left"
[ "$(grep -c -v '^#' "$T/part.tsv")" = 6 ] && check "p03: each row once" ok || check "p03: each row once" "$(grep -c -v '^#' "$T/part.tsv") lines"

echo
echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
