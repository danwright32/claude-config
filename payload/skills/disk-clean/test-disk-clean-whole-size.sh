#!/usr/bin/env bash
# Tests for the whole size each Claude kind reports (the module's size call) and for scan.sh --sizes,
# which runs those calls for the low free space warning's measure of Claude's share (#3235).
#
# A kind's scan lists what it would remove, which is a small part of what it covers: on the personal
# MacBook on 2026-12-05 the transcripts kind listed nothing while ~/.claude/projects held 14.5 GB, and
# the claude-temp kind listed 2.8 MB of a 3.8 GB folder, most of it under s/<hash>/scratchpad. So each
# Claude kind answers a second call, size, for everything it covers, and the rows here hold each kind
# to its whole territory, and the kinds to one another, so nothing is counted twice.
#
# Every module runs ONLY through the disk-clean harness's dc_run (hooks/lib/disk-clean-harness.sh):
# HOME is a throwaway directory and du is a stub that answers 12 KiB for each path it is given, so a
# total is 12 times the paths a kind sized, and which paths those were is read from du's calls.
set -uo pipefail

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/../../hooks/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): hooks/lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SCAN="$DIR/scan.sh"
CATS="$DIR/categories"

pass=0
fail=0
check() { if [[ "$2" == "ok" ]]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1 ($2)"; fi; }
finish() {
  echo ""
  echo "passed: $pass, failed: $fail"
  echo "SUITE-RESULT passed=$pass failed=$fail"
  [ "$fail" -eq 0 ]
  exit $?
}
eq() { [ "$1" = "$2" ] && echo ok || echo "expected '$2', got '$1'"; }
has() { grep -qF -- "$2" <<< "$1" && echo ok || echo "'$2' not in: $1"; }
hasnt() { grep -qF -- "$2" <<< "$1" && echo "'$2' should not be in: $1" || echo ok; }

. "$DIR/../../hooks/lib/disk-clean-harness.sh" || { check "the harness is there to source" "could not source it"; finish; }
dc_setup || { check "the harness sets up" "dc_setup failed"; finish; }

H="$DC_HOME"
S=$'\037'
UID_N="$(id -u)"
CT="$DC_TMPDIR/claude-$UID_N"

default_stubs() {
  dc_stub du 'for a in "$@"; do case "$a" in -*) ;; *) printf "12\t%s\n" "$a" ;; esac; done'
  dc_stub lsof 'exit 1'
  dc_stub ps 'echo "/usr/bin/login"'
  dc_stub pgrep 'exit 1'
  dc_stub docker 'exit 1'
  dc_stub git
  dc_stub gh
  dc_stub derived-data-sweep 'exit 0'
}
fresh() {
  chmod -R u+rwx "$H" 2>/dev/null
  rm -rf "$H" "$DC_TMPDIR"
  mkdir -p "$H" "$DC_TMPDIR"
  : > "$DC_CALLS"
  : > "$DC_ROOT/refused.log"
  default_stubs
}
# The size line of <kind>, as KiB, state and what it covers separated by \037, or its status line.
size_of() { SIZED="$(dc_run bash "$CATS/$1.sh" size 2>&1)"; SRC=$?; }
kib() { awk -F "$S" '$1 == "size" { print $2 }' <<< "$SIZED"; }
state() { awk -F "$S" '$1 == "size" { print $3 } $1 == "status" { print $2 }' <<< "$SIZED"; }
du_paths() { dc_calls du | tr ' ' '\n' | grep -v '^du$' | grep -v '^-' ; }

# ================================================================================================
# Which kinds are Claude's: the ones whose header says so, and exactly the ones answering size
# ================================================================================================
fresh
marked="$(grep -lx '# claude-share: counted' "$CATS"/*.sh | sed 's|.*/||; s|\.sh$||' | sort | tr '\n' ' ')"
check "the Claude kinds carry the claude-share marker" \
  "$(eq "$marked" "claude-records claude-temp claude-user-temp claude-versions forgotten-worktrees transcript-extras transcripts worktrees ")"
answering=""
for f in "$CATS"/*.sh; do
  c="${f##*/}"; c="${c%.sh}"
  out="$(dc_run bash "$f" size 2>/dev/null)"
  case "$out" in "size$S"*|"status$S"*) answering="$answering$c " ;; esac
done
check "and exactly those answer the size call, so a kind cannot be counted without saying so" "$(eq "$answering" "$marked")"

# ================================================================================================
# claude-temp: the whole temp folder, scratchpads under s/<hash> included, not only session folders
# ================================================================================================
fresh
mkdir -p "$CT/-Users-x-proj/0f6a3dea-c760-4b1e-9a1e-0123456789ab" "$CT/s/046192936075/scratchpad/job"
printf 'x\n' > "$CT/s/046192936075/scratchpad/job/big.tar"
size_of claude-temp
check "claude temp size: answers a size line" "$(eq "$(state)" measured)"
check "claude temp size: du sizes the whole temp folder in one path" "$(eq "$(du_paths)" "$CT")"
check "claude temp size: so the scratchpads under s/<hash> are inside the figure" "$(eq "$(kib)" 12)"
fresh
size_of claude-temp
check "claude temp size: no temp folder at all is measured as nothing, never unmeasured" "$(eq "$(kib):$(state)" "0:measured")"

# ================================================================================================
# transcripts and transcript-extras: ~/.claude/projects split between them, every file in one
# ================================================================================================
fresh
P="$H/.claude/projects/-Users-x-proj"
SID=0f6a3dea-c760-4b1e-9a1e-0123456789ab
mkdir -p "$P/$SID/subagents" "$P/$SID/tool-results" "$P/memory"
printf '{}\n' > "$P/$SID.jsonl"                         # a session transcript, written today
printf '{}\n' > "$P/$SID/subagents/agent-a1b2.jsonl"    # a subagent transcript
printf '{}\n' > "$P/$SID/subagents/agent-a1b2.meta.json"
printf 'x\n' > "$P/$SID/tool-results/out-1.txt"
printf 'x\n' > "$P/memory/MEMORY.md"
mkdir -p "$P/vercel-plugin"; printf '{}\n' > "$P/vercel-plugin/skill-injections.jsonl"   # a .jsonl that is no transcript
size_of transcripts
check "transcripts size: every transcript, new ones included, not only those past 90 days" "$(eq "$(kib)" 24)"
check "transcripts size: the session and the subagent transcript are what du sized" \
  "$(eq "$(du_paths | sort | tr '\n' ' ')" "$P/$SID.jsonl $P/$SID/subagents/agent-a1b2.jsonl ")"
: > "$DC_CALLS"
size_of transcript-extras
check "transcript extras size: everything else under projects, a plugin's .jsonl included" "$(eq "$(kib)" 48)"
check "transcript extras size: and no transcript, so nothing is counted twice" "$(hasnt "$(du_paths)" "$P/$SID.jsonl")"
check "transcript extras size: tool output is in it" "$(has "$(du_paths)" "$P/$SID/tool-results/out-1.txt")"

# A path du cannot read leaves a lower bound, never a smaller figure read as whole.
fresh
mkdir -p "$P"; printf '{}\n' > "$P/$SID.jsonl"; printf '{}\n' > "$P/0f6a3dea-c760-4b1e-9a1e-0123456789ac.jsonl"
dc_stub du 'for a in "$@"; do case "$a" in -*) ;; *ac.jsonl) echo "du: $a: Permission denied" >&2 ;; *) printf "12\t%s\n" "$a" ;; esac; done; exit 1'
size_of transcripts
check "transcripts size: one transcript du could not read makes the figure partial" "$(has "$(state)" "partial: 1 of 2 path(s) could not be read in full")"
check "transcripts size: and the figure is what was read" "$(eq "$(kib)" 12)"
dc_stub du 'for a in "$@"; do case "$a" in -*) ;; *) echo "du: $a: Permission denied" >&2 ;; esac; done; exit 1'
size_of transcripts
check "transcripts size: none read at all is unmeasured, never 0" "$(has "$(state)" "unmeasured: ")"
check "transcripts size: and carries no figure" "$(eq "$(kib)" "")"

# ================================================================================================
# claude-records: ~/.claude besides projects, and every home entry named for Claude
# ================================================================================================
fresh
mkdir -p "$H/.claude/state/session-notes" "$H/.claude/file-history" "$H/.claude/projects/p" "$H/.claude/hooks" \
  "$H/.claude-issue-spool" "$H/.cache/claude-suite-times"
printf '{}\n' > "$H/.claude/settings.json"; printf '{}\n' > "$H/.claude.json"
size_of claude-records
check "records size: answers a size line" "$(eq "$(state)" measured)"
recs="$(du_paths | sort | tr '\n' ' ')"
check "records size: ~/.claude's entries besides projects, the spool, ~/.claude.json and ~/.cache/claude*" \
  "$(eq "$recs" "$H/.cache/claude-suite-times $H/.claude-issue-spool $H/.claude.json $H/.claude/file-history $H/.claude/hooks $H/.claude/settings.json $H/.claude/state ")"
check "records size: so projects is left to the transcript kinds" "$(hasnt "$recs" "$H/.claude/projects")"

# ================================================================================================
# claude-versions and claude-user-temp
# ================================================================================================
fresh
mkdir -p "$H/.local/share/claude/versions"; printf 'x\n' > "$H/.local/share/claude/versions/2.1.0"
size_of claude-versions
check "versions size: the whole of ~/.local/share/claude" "$(eq "$(du_paths):$(kib)" "$H/.local/share/claude:12")"
fresh
mkdir -p "$CT"; printf 'x\n' > "$DC_TMPDIR/claude-add-scope-0f6a3deac760.state"; printf 'x\n' > "$DC_TMPDIR/.claude-lessons-advisory.1"
size_of claude-user-temp
check "user temp size: the Claude named entries in the user temp folder" "$(eq "$(kib)" 24)"
check "user temp size: and never Claude Code's own temp folder, which claude-temp counts" "$(hasnt "$(du_paths)" "$CT")"

# ================================================================================================
# worktrees and forgotten-worktrees: from the walk, each worktree in one kind, none under ~/.claude
# ================================================================================================
fresh
R="$H/Apps/repo"
mkdir -p "$R/.git/worktrees/a" "$R/.claude/worktrees/a"
printf 'gitdir: %s\n' "$R/.git/worktrees/a" > "$R/.claude/worktrees/a/.git"
mkdir -p "$H/Apps/gone-wt"; printf 'gitdir: %s\n' "$H/Apps/gonerepo/.git/worktrees/g" > "$H/Apps/gone-wt/.git"
N="$H/.claude/state/session-notes/p/s/task/wt"; mkdir -p "$N" "$R/.git/worktrees/n"
printf 'gitdir: %s\n' "$R/.git/worktrees/n" > "$N/.git"
size_of worktrees
check "worktrees size: a worktree whose repository lists it, and none under ~/.claude, which records counts" \
  "$(eq "$(du_paths):$(kib)" "$R/.claude/worktrees/a:12")"
check "worktrees size: measured when the walk was complete" "$(eq "$(state)" measured)"
: > "$DC_CALLS"
size_of forgotten-worktrees
check "forgotten worktrees size: a worktree whose repository is gone" "$(eq "$(du_paths):$(kib)" "$H/Apps/gone-wt:12")"

# ================================================================================================
# scan.sh --sizes: one line per Claude kind, and no scan record written
# ================================================================================================
fresh
mkdir -p "$CT/s/1/scratchpad" "$H/.claude/state"
SIZES="$(dc_run bash "$SCAN" --sizes 2>/dev/null)"; SRC=$?
check "--sizes exits 0" "$(eq "$SRC" 0)"
check "--sizes prints one line for each Claude kind" "$(eq "$(awk -F "$S" '{ print $1 }' <<< "$SIZES" | sort | tr '\n' ' ')" "$marked")"
check "--sizes gives claude-temp its figure and state" "$(has "$SIZES" "claude-temp${S}12${S}measured${S}")"
check "--sizes writes no scan record, so the review page's plan is never replaced" \
  "$([ ! -e "$H/.claude/state/disk-clean/last-scan.json" ] && echo ok || echo "a record was written")"
dc_stub du 'exit 3'
SIZES="$(dc_run bash "$SCAN" --sizes 2>/dev/null)"
check "--sizes: a kind du gave nothing for is unmeasured, with no figure" "$(has "$SIZES" "claude-temp${S}${S}unmeasured: ")"

finish
