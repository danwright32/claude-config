#!/usr/bin/env bash
# Tests for lib/keep_rules.py, the two keep rules Dan set on 2026-11-18 for what Claude Code leaves
# on disk (claude-config#3235): an ended session's bulky leftovers go and its written notes stay,
# and agent and test run transcripts are kept 14 days (7 until Dan's decision of 2026-11-21 on
# claude-config#3413, "Keep 14 days").
#
# Every case runs against a planted home in a throwaway folder, with the time handed in through
# --now and every age set with os.utime, so nothing here waits and nothing reaches the real
# ~/.claude. A folder OUTSIDE the planted home stands in for anything a link could lead to.
set -uo pipefail

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
JOB="$DIR/lib/keep_rules.py"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/keep-rules.XXXXXX")" || { echo "FAIL: could not make a scratch folder"; printf 'SUITE-RESULT passed=0 failed=1\n'; exit 1; }
trap 'rm -rf "$WORK"' EXIT
WORK="$(cd "$WORK" && pwd -P)"
pass=0; fail=0
ok(){ if eval "$2"; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1"; fi; }
has(){ [[ "$2" == *"$1"* ]]; }

# The real time, handed in, so a folder whose own time a removal moves reads as written to just now,
# as it would on a real run; every age below is set relative to it.
NOW="$(date +%s)"
DAY=86400
H="$WORK/home"; OUTSIDE="$WORK/outside"
NOTES="$H/state/session-notes"; PROJ="$H/projects"; REG="$H/state/sessions"
LIVE="11111111-1111-4111-8111-111111111111"
ENDED="22222222-2222-4222-8222-222222222222"
RECENT="33333333-3333-4333-8333-333333333333"
SUB="44444444-4444-4444-8444-444444444444"
RUN="55555555-5555-4555-8555-555555555555"

# Sets the modification time of a path, and of everything under it, to N days before NOW, never
# following a link.
age(){ python3 -c 'import os,sys
t=float(sys.argv[2])
for r,ds,fs in os.walk(sys.argv[1]):
  for n in ds+fs: os.utime(os.path.join(r,n),(t,t),follow_symlinks=False)
os.utime(sys.argv[1],(t,t),follow_symlinks=False)' "$1" "$(( NOW - $2 * DAY ))"; }
big(){ mkdir -p "$(dirname "$1")"; head -c 1200000 /dev/urandom > "$1"; }
note(){ mkdir -p "$(dirname "$1")"; printf 'written by hand\n' > "$1"; }
record(){   # $1 = session id  $2 = closedAt (ms, or null)  $3 = lastSeen (ms)
  mkdir -p "$REG"
  printf '{"v":1,"sessionId":"%s","lastSeen":%s,"closedAt":%s}\n' "$1" "$3" "$2" > "$REG/$1.json"
}

plant(){
  rm -rf "$H" "$OUTSIDE"
  mkdir -p "$OUTSIDE" "$H/sessions"; big "$OUTSIDE/precious.bin"; note "$OUTSIDE/precious.md"
  # A live session: open in the registry, every file old, a bulky folder in it.
  note "$NOTES/-p/$LIVE/handoff.md"; big "$NOTES/-p/$LIVE/t1/fixtures/a.bin"
  record "$LIVE" null "$(( NOW * 1000 ))"
  printf '{"pid":%s,"sessionId":"%s"}\n' "$$" "$LIVE" > "$H/sessions/$$.json"
  # An ended session: closed in the registry and quiet for four days.
  E="$NOTES/-p/$ENDED"
  note "$E/handoff.md"
  note "$E/t1/evidence.md"; note "$E/t1/tests.txt"; note "$E/t1/pr-body.md"; note "$E/t1/run.log"
  big "$E/t1/base.tar"
  big "$E/t1/fixtures/deep/a.sh"; note "$E/t1/fixtures/README.md"; note "$E/t1/fixtures/repo1/.git/HEAD"
  note "$E/t2/.git/HEAD"; big "$E/t2/src/big.sh"
  ln -s "$OUTSIDE" "$E/t1/fixtures/escape"
  note "$E/t1/small/notes.md"
  big "$E/t1/wt/payload.bin"; printf 'gitdir: /elsewhere\n' > "$E/t1/wt/.git"
  big "$E/t1/photos/a.jpg"
  big "$E/t1/sources/paper.pdf"; note "$E/t1/sources/notes.sh"
  ln -s "$OUTSIDE" "$E/t1/escape-task"
  ln -s "$OUTSIDE" "$E/escape-session"
  note "$E/t1/.keep-rules-removing.half/left.txt"
  record "$ENDED" "$(( (NOW - 5 * DAY) * 1000 ))" "$(( (NOW - 5 * DAY) * 1000 ))"
  # Absent from the registry, but written to a day ago.
  note "$NOTES/-p/$RECENT/handoff.md"; big "$NOTES/-p/$RECENT/t1/fixtures/a.bin"
  # Not a session folder at all.
  big "$NOTES/claude-config/2465/fixtures/a.bin"
  age "$NOTES" 4; age "$NOTES/-p/$RECENT" 1
  # Transcripts.
  note "$PROJ/-Users-x-proj/$SUB.jsonl"
  note "$PROJ/-Users-x-proj/$SUB/subagents/agent-old.jsonl"; note "$PROJ/-Users-x-proj/$SUB/subagents/agent-old.meta.json"
  note "$PROJ/-Users-x-proj/$SUB/subagents/workflows/r1/agent-wf.jsonl"
  note "$PROJ/-Users-x-proj/$SUB/tool-results/r.txt"
  note "$PROJ/-Users-x-proj/memory/MEMORY.md"
  note "$PROJ/-Users-x-proj--claude-worktrees-w1/$RUN.jsonl"; note "$PROJ/-Users-x-proj--claude-worktrees-w1/$RUN/tool-results/r.txt"
  note "$PROJ/-Users-x-proj--claude-worktrees-w1/memory/MEMORY.md"
  note "$PROJ/-private-tmp-abc/$RUN.jsonl"
  note "$PROJ/-private-tmp-new/$RUN.jsonl"
  # A headless run started in the user temp folder ($TMPDIR, /private/var/folders/<a>/<b>/T), where
  # the test suites start most of theirs (#3235: 4,827 such project folders on the personal MacBook on
  # 2026-11-26, 1,048 MB); and Dan's own project whose name holds the same words partway along.
  note "$PROJ/-private-var-folders-kd-98c3x-T-tmp-abc/$RUN.jsonl"; note "$PROJ/-private-var-folders-kd-98c3x-T-tmp-abc/$RUN/tool-results/r.txt"
  note "$PROJ/-private-var-folders-kd-98c3x-T-tmp-new/$RUN.jsonl"
  note "$PROJ/-Users-x-private-var-folders-notes/$RUN.jsonl"
  age "$PROJ" 15
  # Ten days old: past the 7 days kept until #3413, inside the 14 kept since.
  note "$PROJ/-Users-x-proj/$SUB/subagents/agent-new.jsonl"; age "$PROJ/-Users-x-proj/$SUB/subagents/agent-new.jsonl" 10
  note "$PROJ/-Users-x-proj--claude-worktrees-w2/$RUN.jsonl"; age "$PROJ/-Users-x-proj--claude-worktrees-w2" 10
  age "$PROJ/-private-tmp-new" 2
  age "$PROJ/-private-var-folders-kd-98c3x-T-tmp-new" 2
  age "$OUTSIDE" 30
}
# Every path under a folder with its time and size, read the same way on macOS and Linux.
tree(){ python3 -c 'import os,sys
for r,ds,fs in sorted(os.walk(sys.argv[1])):
  for n in sorted(ds+fs):
    p=os.path.join(r,n); s=os.lstat(p); print(p,s.st_mtime,s.st_size)' "$1"; }

# ---- would-remove lists, and writes nothing but its report ----
plant
before="$(tree "$WORK")"
out="$(CLAUDE_HOME="$H" python3 -B "$JOB" would-remove --now "$NOW" 2>&1)"; rc=$?
ok "would-remove: exits 0" "[ $rc -eq 0 ]"
ok "would-remove: changes nothing on disk" '[ "$before" = "$(tree "$WORK")" ]'
ok "would-remove: makes no state folder" "[ ! -e '$H/state/keep-rules' ]"
ok "would-remove: lists the bulky folder with its size" 'has "notes: folder in a task folder	" "$out" && has "$E/t1/fixtures" "$out"'
ok "would-remove: lists the tar file" 'has "$E/t1/base.tar" "$out"'
ok "would-remove: says why the live session is kept" 'has "live session: open by the session registry or by its running process" "$out"'
ok "would-remove: names the largest ten" 'has "THE LARGEST TEN" "$out"'
ok "would-remove: says agent and test run transcripts are kept 14 days" 'has "written within the last 14 days: " "$out"'
CLAUDE_HOME="$H" python3 -B "$JOB" would-remove --now "$NOW" --report "$WORK/report.txt" >/dev/null 2>&1
ok "would-remove --report: writes the report there" 'has "WOULD REMOVE:" "$(cat "$WORK/report.txt")"'
rm -f "$WORK/report.txt"

# ---- readable-folders: what /disk-clean shows, the folders kept as mostly images or documents ----
# Dan, 2026-11-18: "2.4 Keep, and show in disk cleanup". Only ended sessions; nothing is written.
big "$NOTES/-p/$LIVE/t1/shots/a.png"; big "$NOTES/-p/$RECENT/t1/shots/a.png"
age "$NOTES/-p/$LIVE" 4; age "$NOTES/-p/$RECENT" 1
before="$(tree "$WORK")"
out="$(CLAUDE_HOME="$H" python3 -B "$JOB" readable-folders --now "$NOW" 2>&1)"; rc=$?
ok "readable-folders: exits 0" "[ $rc -eq 0 ]"
ok "readable-folders: changes nothing on disk" '[ "$before" = "$(tree "$WORK")" ]'
ok "readable-folders: lists an ended session's folder of images, with its size" 'printf "%s\n" "$out" | grep -qE "^folder	[1-9][0-9]*	$E/t1/photos\$"'
ok "readable-folders: and its folder mostly of documents" 'printf "%s\n" "$out" | grep -qE "^folder	[1-9][0-9]*	$E/t1/sources\$"'
ok "readable-folders: not a live session's folder of images" '! has "$NOTES/-p/$LIVE/" "$out"'
ok "readable-folders: not one written within 3 days" '! has "$NOTES/-p/$RECENT/" "$out"'
ok "readable-folders: not a bulky folder the rule removes" '! has "$E/t1/fixtures" "$out"'
ok "readable-folders: not a folder under 1 MB" '! has "$E/t1/small" "$out"'
ok "readable-folders: every line is a folder line" '[ -z "$(printf "%s\n" "$out" | grep -v "^folder	")" ]'
mv "$REG" "$WORK/reg-aside"
out="$(CLAUDE_HOME="$H" python3 -B "$JOB" readable-folders --now "$NOW" 2>&1)"; rc=$?
mv "$WORK/reg-aside" "$REG"
ok "readable-folders, no registry: exits 3, so a reader cannot take it for no folders" "[ $rc -eq 3 ]"
ok "readable-folders, no registry: says why in an unmeasured line" 'has "unmeasured	" "$out" && has "session registry" "$out"'
ok "readable-folders, no registry: lists no folder as ended" '! has "folder	" "$out"'

# ---- remove: the first run ----
out="$(CLAUDE_HOME="$H" python3 -B "$JOB" remove --now "$NOW" 2>&1)"; rc=$?
ok "remove: exits 0 when nothing failed" "[ $rc -eq 0 ]"
ok "remove: prints an ok summary" 'has "KEEP-RULES-SUMMARY	ok	" "$out"'
ok "live session: its bulky folder is untouched" "[ -f '$NOTES/-p/$LIVE/t1/fixtures/a.bin' ]"
ok "recent session: kept while written within 3 days" "[ -f '$NOTES/-p/$RECENT/t1/fixtures/a.bin' ]"
ok "not a session folder: untouched" "[ -f '$NOTES/claude-config/2465/fixtures/a.bin' ]"
ok "ended: the bulky folder is gone" "[ ! -e '$E/t1/fixtures' ]"
ok "ended: the tar file is gone" "[ ! -e '$E/t1/base.tar' ]"
ok "ended: the half removed folder is finished" "[ ! -e '$E/t1/.keep-rules-removing.half' ]"
for f in handoff.md t1/evidence.md t1/tests.txt t1/pr-body.md t1/run.log t1/small/notes.md; do
  ok "ended: written note $f stays" "[ -f '$E/$f' ]"
done
ok "ended: a git checkout stays" "[ -f '$E/t1/wt/payload.bin' ]"
ok "ended: a task folder that is a checkout stays whole" "[ -f '$E/t2/src/big.sh' ]"
ok "ended: a folder of images stays" "[ -f '$E/t1/photos/a.jpg' ]"
ok "ended: a folder mostly of documents stays" "[ -f '$E/t1/sources/paper.pdf' ] && [ -f '$E/t1/sources/notes.sh' ]"
ok "ended: links stay, unfollowed" "[ -L '$E/t1/escape-task' ] && [ -L '$E/escape-session' ]"
ok "links: nothing outside was touched" "[ -f '$OUTSIDE/precious.bin' ] && [ -f '$OUTSIDE/precious.md' ]"
ok "transcripts: an old subagent transcript is gone" "[ ! -e '$PROJ/-Users-x-proj/$SUB/subagents/agent-old.jsonl' ] && [ ! -e '$PROJ/-Users-x-proj/$SUB/subagents/agent-old.meta.json' ]"
ok "transcripts: a workflow's old subagent transcript is gone" "[ ! -e '$PROJ/-Users-x-proj/$SUB/subagents/workflows/r1/agent-wf.jsonl' ]"
ok "transcripts: a subagent transcript 10 days old stays, since they are kept 14 days" "[ -f '$PROJ/-Users-x-proj/$SUB/subagents/agent-new.jsonl' ]"
ok "transcripts: Dan's own old session stays" "[ -f '$PROJ/-Users-x-proj/$SUB.jsonl' ] && [ -f '$PROJ/-Users-x-proj/$SUB/tool-results/r.txt' ]"
ok "transcripts: memory stays everywhere" "[ -f '$PROJ/-Users-x-proj/memory/MEMORY.md' ] && [ -f '$PROJ/-Users-x-proj--claude-worktrees-w1/memory/MEMORY.md' ]"
ok "transcripts: an old worktree run is gone, folder and all" "[ ! -e '$PROJ/-Users-x-proj--claude-worktrees-w1/$RUN.jsonl' ] && [ ! -e '$PROJ/-Users-x-proj--claude-worktrees-w1/$RUN' ]"
ok "transcripts: an old /private/tmp run is gone, and its emptied folder" "[ ! -e '$PROJ/-private-tmp-abc' ]"
ok "transcripts: a worktree run 10 days old stays, since they are kept 14 days" "[ -f '$PROJ/-Users-x-proj--claude-worktrees-w2/$RUN.jsonl' ]"
ok "transcripts: a recent /private/tmp run stays" "[ -f '$PROJ/-private-tmp-new/$RUN.jsonl' ]"
ok "transcripts: an old run started in the user temp folder is gone, and its emptied folder" "[ ! -e '$PROJ/-private-var-folders-kd-98c3x-T-tmp-abc' ]"
ok "transcripts: a recent run started in the user temp folder stays" "[ -f '$PROJ/-private-var-folders-kd-98c3x-T-tmp-new/$RUN.jsonl' ]"
ok "transcripts: Dan's own old session stays though its project name holds the same words" "[ -f '$PROJ/-Users-x-private-var-folders-notes/$RUN.jsonl' ]"
LOG="$H/state/keep-rules/removed.log"
ok "log: one line per removed item, with its size" "grep -q '	removed	notes: tar file	[0-9][0-9]*	$E/t1/base.tar\$' '$LOG'"
ok "log: the folder line carries its size" "grep -q '	removed	notes: folder in a task folder	[1-9][0-9]*	$E/t1/fixtures\$' '$LOG'"
ok "log: a run line closes the run" "grep -q '	run	ok	' '$LOG'"
# The list /disk-clean reads, written by the same run from the same plan (Dan, 2026-11-19, recorded
# on #3235: "Daily file, no list change").
LIST="$H/state/keep-rules/readable-folders.tsv"
extras(){ ls -A "$H/state/keep-rules" | grep -v -x -e .lock -e removed.log -e removed.log.1 -e readable-folders.tsv -e open-leftovers.tsv -e kept-checkouts.tsv; }
ok "list: the remove run wrote it" "[ -f '$LIST' ]"
ok "list: it starts with its header" '[ "$(head -1 "$LIST")" = "readable-folders	1" ]'
ok "list: names the ended session's folder of images, with its size" "grep -qE '^folder	[1-9][0-9]*	$E/t1/photos\$' '$LIST'"
ok "list: and its folder mostly of documents" "grep -qE '^folder	[1-9][0-9]*	$E/t1/sources\$' '$LIST'"
ok "list: ends with the count of its folders" '[ "$(tail -1 "$LIST")" = "end	2" ]'
ok "list: holds nothing but its header, those two and its end" '[ "$(wc -l < "$LIST" | tr -d " ")" = 4 ]'
ok "list: its folder lines are the readable-folders mode's own, line for line" '[ "$(CLAUDE_HOME="$H" python3 -B "$JOB" readable-folders --now "$NOW")" = "$(grep "^folder	" "$LIST")" ]'
ok "list: nothing else is left beside it" '[ -z "$(extras)" ]'

# ---- a second run finds nothing ----
printf 'left by an older run\n' > "$LIST"
out="$(CLAUDE_HOME="$H" python3 -B "$JOB" remove --now "$NOW" 2>&1)"; rc=$?
ok "second run: exits 0" "[ $rc -eq 0 ]"
ok "second run: removes nothing" 'has "KEEP-RULES-SUMMARY	ok	0	0	-" "$out"'
ok "second run: the list is written again whole, never added to" '[ "$(head -1 "$LIST")" = "readable-folders	1" ] && [ "$(tail -1 "$LIST")" = "end	2" ] && [ "$(wc -l < "$LIST" | tr -d " ")" = 4 ]'

# ---- the two lists of what this job never removes and /disk-clean may offer (Dan, 2026-11-19, #3235) ----
# open-leftovers.tsv ("Offer after 7 idle days"): in a session the registry shows open, the folders
# the notes rule would remove had it ended, by the rule's own definition of bulky. kept-checkouts.tsv
# ("Offer when git says safe"): what an ENDED session keeps because it is a git checkout.
plant
L="$NOTES/-p/$LIVE"
big "$L/t1/repo/a.bin"; note "$L/t1/repo/.git/HEAD"
note "$L/t1/small/n.md"
big "$L/t1/photos/a.jpg"
big "$L/t2/.git/objects/x"; big "$L/t2/build/a.bin"
big "$L/t3/fixtures/a.bin"
big "$L/t4/out/a.bin"; big "$L/t4/b.tar"
age "$L" 40
printf '{"v":1,"sessionId":"%s","lastSeen":%s,"closedAt":null,"cwd":"%s"}\n' "$LIVE" "$(( NOW * 1000 ))" "$L/t3/fixtures/work" > "$REG/$LIVE.json"
out="$(CLAUDE_HOME="$H" python3 -B "$JOB" remove --now "$NOW" 2>&1)"; rc=$?
OPENL="$H/state/keep-rules/open-leftovers.tsv"; CKL="$H/state/keep-rules/kept-checkouts.tsv"
ok "open list: the run is clean" "[ $rc -eq 0 ]"
ok "open list: nothing in the open session was removed, bulky or not" "[ -f '$L/t1/fixtures/a.bin' ] && [ -f '$L/t4/out/a.bin' ] && [ -f '$L/t4/b.tar' ] && [ -f '$L/t3/fixtures/a.bin' ]"
ok "open list: it starts with its header" '[ "$(head -1 "$OPENL")" = "open-leftovers	1" ]'
ok "open list: names the open session's bulky folders, with their sizes, and nothing else" '[ "$(grep "^folder" "$OPENL" | cut -f3 | tr "\n" ";")" = "$L/t1/fixtures;$L/t4/out;" ] && grep -qE "^folder	[1-9][0-9]*	" "$OPENL"'
ok "open list: ends with the count of its folders" '[ "$(tail -1 "$OPENL")" = "end	2" ] && [ "$(wc -l < "$OPENL" | tr -d " ")" = 4 ]'
ok "open list: a git checkout in a task folder is not bulky" "! grep -q '$L/t1/repo' '$OPENL'"
ok "open list: nor a folder under 1 MB, nor one of mostly images" "! grep -q -e '$L/t1/small' -e '$L/t1/photos' '$OPENL'"
ok "open list: a task folder that is itself a checkout is left out whole" "! grep -q '$L/t2' '$OPENL'"
ok "open list: a task folder an open session's record names as where it works is left out whole" "! grep -q '$L/t3' '$OPENL'"
ok "open list: a tar file is not a folder, so it is no line" "! grep -q 'b.tar' '$OPENL'"
ok "open list: an ended session's folders are never in it" "! grep -q '$ENDED' '$OPENL'"
ok "checkout list: it starts with its header" '[ "$(head -1 "$CKL")" = "kept-checkouts	1" ]'
ok "checkout list: names the ended session's checkout in a task folder and its task folder that is one" '[ "$(grep "^folder" "$CKL" | cut -f3 | tr "\n" ";")" = "$E/t1/wt;$E/t2;" ]'
ok "checkout list: ends with the count of its folders" '[ "$(tail -1 "$CKL")" = "end	2" ]'
ok "checkout list: an open session's checkouts are never in it" "! grep -q '$LIVE' '$CKL'"
ok "checkout list: the checkouts it names are still on disk" "[ -f '$E/t1/wt/payload.bin' ] && [ -f '$E/t2/src/big.sh' ]"
ok "the lists: nothing else is left beside them" '[ -z "$(extras)" ]'
# A record that may be an open session's and cannot be read could name any folder as its place of work.
plant
printf 'not json\n' > "$REG/66666666-6666-4666-8666-666666666666.json"
out="$(CLAUDE_HOME="$H" python3 -B "$JOB" remove --now "$NOW" 2>&1)"; rc=$?
ok "open list, a fresh record that cannot be read: it says unmeasured and why, and names no folder" "grep -q '^unmeasured	.*cannot be read' '$OPENL' && ! grep -q '^folder	' '$OPENL' && [ \"\$(tail -1 '$OPENL')\" = 'end	0' ]"
ok "open list, a fresh record that cannot be read: the checkout list is still written whole" '[ "$(tail -1 "$CKL")" = "end	2" ]'
plant
big "$L/t3/fixtures/a.bin"; age "$L" 40
sleep 600 >/dev/null 2>&1 &
other_pid=$!
printf '{"pid":%s,"sessionId":"77777777-7777-4777-8777-777777777777","cwd":"%s"}\n' "$other_pid" "$L/t3/fixtures/work" > "$H/sessions/$other_pid.json"
out="$(CLAUDE_HOME="$H" python3 -B "$JOB" remove --now "$NOW" 2>&1)"; rc=$?
{ kill "$other_pid"; wait "$other_pid"; } 2>/dev/null
ok "#4564 open list: a folder a running session with no registry record works in is left out" "! grep -q '$L/t3' '$OPENL'"
ok "#4564 control: the open session's other bulky folder is still named" "grep -q '$L/t1/fixtures' '$OPENL'"
plant
printf '{"pid":' > "$H/sessions/$$.json"
out="$(CLAUDE_HOME="$H" python3 -B "$JOB" remove --now "$NOW" 2>&1)"; rc=$?
ok "#4564 a process record that cannot be read: exits 1" "[ $rc -eq 1 ]"
ok "#4564 a process record that cannot be read: the summary says failed and names the process" 'has "KEEP-RULES-SUMMARY	failed	" "$out" && has "running process $$ names no session" "$out"'
ok "#4564 a process record that cannot be read: the three lists say unmeasured and why" "grep -q '^unmeasured	.*running process $$' '$OPENL' && grep -q '^unmeasured	.*running process $$' '$CKL' && grep -q '^unmeasured	.*running process $$' '$LIST'"
ok "#4564 a process record that cannot be read: the open list names no folder" "! grep -q '^folder	' '$OPENL'"
ok "#4564 a process record that cannot be read: what a closed session leaves is still removed, as before" "[ ! -e '$E/t1/fixtures' ]"
plant; rm -f "$REG/$ENDED.json"
out="$(CLAUDE_HOME="$H" python3 -B "$JOB" remove --now "$NOW" 2>&1)"; rc=$?
ok "#4564 control: with every process record read, a session with no registry record has ended" "[ $rc -eq 0 ] && [ ! -e '$E/t1/fixtures' ]"
plant; rm -f "$REG/$ENDED.json"
printf '{"pid":' > "$H/sessions/$$.json"
out="$(CLAUDE_HOME="$H" python3 -B "$JOB" remove --now "$NOW" 2>&1)"; rc=$?
ok "#4564 a process record that cannot be read: a session with no registry record keeps its folders" "[ -e '$E/t1/fixtures' ]"
plant; rm -f "$REG/$ENDED.json" "$H/sessions/$$.json"
out="$(CLAUDE_HOME="$H" python3 -B "$JOB" remove --now "$NOW" 2>&1)"; rc=$?
ok "#6115 no process record of a session known to run: a session with no registry record keeps its folders" "[ -e '$E/t1/fixtures' ]"
ok "#6115 no process record of a session known to run: exits 1, and the summary says failed and why" '[ $rc -eq 1 ] && has "KEEP-RULES-SUMMARY	failed	" "$out" && has "name no running process for session $LIVE, which the session registry saw within the last 5 minutes" "$out"'
ok "#6115 no process record of a session known to run: the open list says unmeasured and names no folder" "grep -q '^unmeasured	.*name no running process' '$OPENL' && ! grep -q '^folder	' '$OPENL'"
plant
rm -rf "$REG"
out="$(CLAUDE_HOME="$H" python3 -B "$JOB" remove --now "$NOW" 2>&1)"; rc=$?
ok "no registry: both new lists say unmeasured and why" "grep -q '^unmeasured	.*session registry' '$OPENL' && grep -q '^unmeasured	.*session registry' '$CKL'"

# ---- a run already in progress: the second waits for nobody and removes nothing ----
plant
mkdir -p "$H/state/keep-rules"
out="$(CLAUDE_HOME="$H" python3 -B -c 'import fcntl,os,subprocess,sys
fh=open(os.path.join(sys.argv[1],"state/keep-rules/.lock"),"w"); fcntl.flock(fh,fcntl.LOCK_EX)
print(subprocess.run([sys.executable,"-B",sys.argv[2],"remove","--now",sys.argv[3]],capture_output=True,text=True).stdout)' "$H" "$JOB" "$NOW" 2>&1)"
ok "lock held: says another run is removing" 'has "KEEP-RULES-SUMMARY	busy	0	0	-" "$out"'
ok "lock held: removed nothing" "[ -e '$E/t1/fixtures' ]"
ok "lock held: wrote no list, which is the other run's to write" "[ ! -e '$LIST' ]"

# ---- the registry cannot be read: fail, loudly, and remove no notes ----
plant
rm -rf "$REG"
out="$(CLAUDE_HOME="$H" python3 -B "$JOB" remove --now "$NOW" 2>&1)"; rc=$?
ok "no registry: exits 1" "[ $rc -eq 1 ]"
ok "no registry: the summary says failed and why" 'has "KEEP-RULES-SUMMARY	failed	" "$out" && has "session registry" "$out"'
ok "no registry: no notes were removed" "[ -e '$E/t1/fixtures' ] && [ -e '$E/t1/base.tar' ]"
ok "no registry: the transcripts rule still ran" "[ ! -e '$PROJ/-private-tmp-abc' ]"
ok "no registry: the log says it failed" "grep -q '	run	failed	' '$H/state/keep-rules/removed.log'"
ok "no registry: the list says unmeasured and why, so a reader cannot take it for no folders" "grep -q '^unmeasured	.*session registry' '$LIST'"
ok "no registry: the list names no folder as ended" "! grep -q '^folder	' '$LIST' && [ \"\$(tail -1 '$LIST')\" = 'end	0' ]"

# ---- the list cannot be written: the run fails and says so, and the removals still happen ----
plant
mkdir -p "$LIST/in-the-way"
out="$(CLAUDE_HOME="$H" python3 -B "$JOB" remove --now "$NOW" 2>&1)"; rc=$?
ok "list cannot be written: exits 1" "[ $rc -eq 1 ]"
ok "list cannot be written: the summary says failed and names the list" 'has "KEEP-RULES-SUMMARY	failed	" "$out" && has "readable-folders.tsv could not be written" "$out"'
ok "list cannot be written: the log says so" "grep -q '	failed	.*readable-folders.tsv could not be written' '$H/state/keep-rules/removed.log'"
ok "list cannot be written: the removals still ran" "[ ! -e '$E/t1/fixtures' ] && [ ! -e '$E/t1/base.tar' ]"
ok "list cannot be written: no half written file is left beside it" '[ -z "$(extras)" ]'

# ---- a folder whose name a line cannot carry is left out of the list, whose count is of the folders it holds ----
plant
big "$E/t1/$(printf 'tab\there')/a.jpg"; age "$E" 4
out="$(CLAUDE_HOME="$H" python3 -B "$JOB" remove --now "$NOW" 2>&1)"; rc=$?
ok "tab in a name: the run is clean" "[ $rc -eq 0 ]"
ok "tab in a name: the folder is kept on disk" "[ -f '$E/t1/$(printf 'tab\there')/a.jpg' ]"
ok "tab in a name: the list leaves it out, and its count is of the two folders it holds" '[ "$(grep -c "^folder	" "$LIST")" = 2 ] && [ "$(tail -1 "$LIST")" = "end	2" ] && [ "$(wc -l < "$LIST" | tr -d " ")" = 4 ]'

# ---- no notes folder at all: the list is written, and says there are none ----
plant
rm -rf "$NOTES"
out="$(CLAUDE_HOME="$H" python3 -B "$JOB" remove --now "$NOW" 2>&1)"; rc=$?
ok "no notes folder: the run is clean" "[ $rc -eq 0 ]"
ok "no notes folder: the list is its header and an end of none" '[ "$(cat "$LIST")" = "readable-folders	1
end	0" ]'

# ---- an item that cannot be removed fails the run ----
plant
chmod a-w "$E/t1"
out="$(CLAUDE_HOME="$H" python3 -B "$JOB" remove --now "$NOW" 2>&1)"; rc=$?
chmod u+w "$E/t1"
ok "unremovable: exits 1" "[ $rc -eq 1 ]"
ok "unremovable: names the item" 'has "could not be removed" "$out"'
out="$(CLAUDE_HOME="$H" python3 -B "$JOB" remove --now "$NOW" 2>&1)"; rc=$?
ok "after a failed run: its own removals do not make the session look written to, so the next run finishes" "[ $rc -eq 0 ] && [ ! -e '$E/t1/fixtures' ]"

# ---- a folder that cannot be read: its session cannot be judged quiet, so it is kept ----
plant
mkdir -p "$E/t3/locked"; note "$E/t3/locked/new.md"; chmod 000 "$E/t3/locked"
out="$(CLAUDE_HOME="$H" python3 -B "$JOB" remove --now "$NOW" 2>&1)"
chmod 755 "$E/t3/locked"
ok "unreadable folder: the session's bulky folder is kept" "[ -e '$E/t1/fixtures' ]"

# ---- an empty folder the run did not empty is left alone ----
plant
mkdir -p "$PROJ/-Users-x-proj/$SUB/tool-results/empty-now"
CLAUDE_HOME="$H" python3 -B "$JOB" remove --now "$NOW" >/dev/null 2>&1
ok "prune: an empty folder in Dan's own session that this run did not empty stays" "[ -d '$PROJ/-Users-x-proj/$SUB/tool-results/empty-now' ]"
ok "prune: the subagents folder this run emptied of old transcripts keeps the newer one" "[ -f '$PROJ/-Users-x-proj/$SUB/subagents/agent-new.jsonl' ]"
ok "prune: the workflow folder it emptied is gone" "[ ! -e '$PROJ/-Users-x-proj/$SUB/subagents/workflows' ]"

# ---- a log that cannot be written: nothing is removed without its line ----
plant
mkdir -p "$H/state/keep-rules/removed.log"
out="$(CLAUDE_HOME="$H" python3 -B "$JOB" remove --now "$NOW" 2>&1)"; rc=$?
ok "no log: exits 1" "[ $rc -eq 1 ]"
ok "no log: says the log could not be opened" 'has "could not be opened" "$out"'
ok "no log: removed nothing" "[ -e '$E/t1/fixtures' ] && [ -e '$PROJ/-private-tmp-abc' ]"

# ---- a mode that is not one does nothing ----
plant
before="$(tree "$WORK")"
CLAUDE_HOME="$H" python3 -B "$JOB" >/dev/null 2>&1; rc=$?
ok "no mode: exits 2 and changes nothing" '[ $rc -eq 2 ] && [ "$before" = "$(tree "$WORK")" ]'

printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
