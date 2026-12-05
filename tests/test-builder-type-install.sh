#!/usr/bin/env bash
# The sync writes the builder agent type on each Mac and never carries it (claude-config#3389).
#
# Dan chose on 2026-11-25 ("3.35.1 Each Mac writes its own (Recommended)") that the builder agent
# type is written on each Mac from that Mac's own installed rules, at every apply and send, and is
# never published. The written file sits inside agents/, a tree the sync MIRRORS with --delete in
# both directions, so two things would undo it without an exclusion: a send would publish one Mac's
# copy (which holds whatever that Mac's rules import as a top line and every section the renderer's
# table does not name, so text only that Mac holds can be in it), and an apply
# would delete the copy from a Mac because the payload does not hold it. claude-sync's WRITTEN_HERE
# names the file, and the reader agent type (claude-config#4412) is written and kept out the same
# way beside it. This suite proves, on two fixture Macs and a fixture shared repository:
#   1. the list holds exactly those two paths;
#   2. the exclusion alone, with no renderer installed anywhere: a copy already written on each Mac
#      is never sent and never deleted, across two sends and two pulls (the second pull is the one
#      that exposes a protection derived from the payload), while an ordinary agent beside it does
#      travel, edit and deletion both;
#   3. a fresh Mac whose agents folder holds only the written type does not clear the shared agents
#      (the written file is not content a send would carry);
#   4. the write: with the renderer installed, a send and an apply each write the type from that
#      Mac's own rules, a run that changes nothing does not rewrite the file, and a render that
#      fails says so on stderr and in the sync log, fails nothing else and leaves the earlier copy
#      as it was;
#   5. status does not list the written file as an edit waiting to be sent, read from the line
#      status prints for a file that is waiting;
#   6. the file a render is written to is never inside the agents folder, seen from inside a stand
#      in renderer while it runs;
#   7. the same exclusion on two Macs whose agents folder is a symbolic link, which the sync mirrors
#      by a separate call.
# Every home, clone and repository here is a fixture under a temp folder. Nothing reads or writes
# the real home.
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$HERE/.." && pwd)"
SCRIPT="$ROOT/claude-sync"
. "$ROOT/payload/hooks/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

pass=0; fail=0
check(){   # $1 = name  $2.. = a command that succeeds when the check holds
  local name="$1"; shift
  if "$@"; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $name"; fi
}
has(){ [[ "$1" == *"$2"* ]]; }
lacks(){ [[ "$1" != *"$2"* ]]; }
absent(){ [ ! -e "$1" ]; }
in_repo(){ git -C "$BARE" cat-file -e "main:$1" 2>/dev/null; }
not_in_repo(){ ! in_repo "$1"; }
inode(){ ls -i "$1" 2>/dev/null | awk '{print $1}'; }
same_inode(){ [ -n "$2" ] && [ "$(inode "$1")" = "$2" ]; }
# What status prints for a difference in the agents tree: "agents: <rsync's change flags> <file>".
status_lists(){   # $1 = status output  $2 = a file name
  local line
  while IFS= read -r line; do
    case "$line" in "agents: "*[[:space:]]"$2") return 0 ;; esac
  done <<< "$1"
  return 1
}
status_omits(){ ! status_lists "$1" "$2"; }
log_lacks(){ ! grep -qF "$1" "$LOGB" 2>/dev/null; }

for tool in git rsync python3; do
  if ! command -v "$tool" >/dev/null 2>&1; then
    echo "FAIL: $tool is not on PATH, so this suite cannot run."
    printf 'SUITE-RESULT passed=0 failed=1\n'
    exit 1
  fi
done

_tmp="${TMPDIR:-/tmp}"
WORK="$(mktemp -d "${_tmp%/}/builder-type-install.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT

# ---------------------------------------------------------------- 1. the two entries
WRITTEN_HERE=()
eval "$(grep -E '^WRITTEN_HERE=\(' "$SCRIPT")"
check "the script's WRITTEN_HERE could be read" [ "${#WRITTEN_HERE[@]}" -gt 0 ]
check "it holds exactly two paths (${WRITTEN_HERE[*]:-none})" [ "${#WRITTEN_HERE[@]}" -eq 2 ]
check "and they are agents/builder.md and agents/reader.md" [ "${WRITTEN_HERE[*]:-}" = "agents/builder.md agents/reader.md" ]
check "no rendered copy is tracked in this repository, or waiting untracked to be" [ -z "$(git -C "$ROOT" ls-files --cached --others --exclude-standard -- payload/agents/builder.md payload/agents/reader.md)" ]
check "nor sitting in this checkout's payload" absent "$ROOT/payload/agents/builder.md"
check "nor a reader copy" absent "$ROOT/payload/agents/reader.md"

# ---------------------------------------------------------------- the fixture
BARE="$WORK/shared.git"; git init -q --bare -b main "$BARE"
RA="$WORK/cloneA"; RB="$WORK/cloneB"
git clone -q "$BARE" "$RA" 2>/dev/null; git clone -q "$BARE" "$RB" 2>/dev/null
CA="$WORK/macA/.claude"; CB="$WORK/macB/.claude"
mkdir -p "$CA/agents" "$CB/agents" "$WORK/sync-home-A" "$WORK/sync-home-B" "$WORK/sync-home-C"
printf '{"hooks":{}}\n' > "$CA/settings.json"; printf '{"hooks":{}}\n' > "$CB/settings.json"
rules(){   # $1 = a home  $2 = a sentence only this copy of the rules holds
  cat > "$1/CLAUDE.md" <<RULES
# Fixture rules

## Code Standards

- Use 2 space indentation where no config exists.
- $2
RULES
}
rules "$CA" "Fixture rule as first written."
rules "$CB" "Fixture rule as first written."
printf -- '---\nname: fixture-agent\ndescription: an ordinary agent the sync carries\n---\nfirst\n' > "$CA/agents/fixture-agent.md"
printf 'the type as Mac A wrote it\n' > "$CA/agents/builder.md"
printf 'the type as Mac B wrote it\n' > "$CB/agents/builder.md"
cp "$CA/agents/builder.md" "$WORK/a-before"; cp "$CB/agents/builder.md" "$WORK/b-before"
printf 'the reader as Mac A wrote it\n' > "$CA/agents/reader.md"
printf 'the reader as Mac B wrote it\n' > "$CB/agents/reader.md"
cp "$CA/agents/reader.md" "$WORK/a-reader-before"; cp "$CB/agents/reader.md" "$WORK/b-reader-before"
SENV=(SYNC_NO_NOTIFY=1 SYNC_NO_HOOK_TESTS=1 SYNC_NO_SEND_TESTS=1 SYNC_CLAUDE_BIN="$WORK/no-claude")
syncA(){ env "${SENV[@]}" HOME="$WORK/sync-home-A" CLAUDE_HOME="$CA" SYNC_REPO="$RA" SYNC_HOSTNAME=fixtureMacA bash "$SCRIPT" "$@" 2>&1; }
# Mac B keeps a sync log, in a file of this fixture's own: a fixture home writes none unless one is named.
LOGB="$WORK/sync-log-B.txt"
syncB(){ env "${SENV[@]}" HOME="$WORK/sync-home-B" CLAUDE_HOME="$CB" SYNC_REPO="$RB" SYNC_HOSTNAME=fixtureMacB SYNC_LOG_FILE="$LOGB" bash "$SCRIPT" "$@" 2>&1; }

# ---------------------------------------------------------------- 2. the exclusion alone
# No renderer is installed on either Mac here, so nothing below is the write step putting a file
# back: what stays is what the mirror left alone.
out="$(syncA send)"
said_early="$out"
check "(control) an ordinary agent beside it reached the shared repository: $out" in_repo payload/agents/fixture-agent.md
check "a send does not publish the written type" not_in_repo payload/agents/builder.md
check "nor leave it in the sending clone's payload" absent "$RA/payload/agents/builder.md"
check "and the sending Mac keeps its own copy" cmp -s "$CA/agents/builder.md" "$WORK/a-before"
check "a send does not publish the written reader type" not_in_repo payload/agents/reader.md
check "and the sending Mac keeps its own reader copy" cmp -s "$CA/agents/reader.md" "$WORK/a-reader-before"
out="$(syncB pull)"
said_early="$said_early$out"
check "an apply leaves an already written reader type in place, byte for byte" cmp -s "$CB/agents/reader.md" "$WORK/b-reader-before"
check "(control) the pull brought the ordinary agent to Mac B: $out" [ -f "$CB/agents/fixture-agent.md" ]
check "an apply leaves an already written type in place, byte for byte" cmp -s "$CB/agents/builder.md" "$WORK/b-before"
# The second round: the payload has now been applied here once without the file, which is the run
# where a protection derived from what the payload holds would be gone.
printf -- '---\nname: fixture-agent\ndescription: an ordinary agent the sync carries\n---\nsecond\n' > "$CA/agents/fixture-agent.md"
out="$(syncA send)"
out="$(syncB pull)"
check "(control) the second pull brought the agent's edit to Mac B: $out" grep -q '^second$' "$CB/agents/fixture-agent.md"
check "the second apply leaves the written type in place too" cmp -s "$CB/agents/builder.md" "$WORK/b-before"
check "and the written reader type too" cmp -s "$CB/agents/reader.md" "$WORK/b-reader-before"
out="$(syncB send)"
check "a send from the receiving Mac does not publish its copy either: $out" not_in_repo payload/agents/builder.md
check "nor its reader copy" not_in_repo payload/agents/reader.md
# The mirror still deletes what it should: the ordinary agent, deleted on A, goes from B.
rm -f "$CA/agents/fixture-agent.md"
printf -- '---\nname: other-agent\ndescription: a second ordinary agent\n---\nbody\n' > "$CA/agents/other-agent.md"
out="$(syncA send)"
out="$(syncB pull)"
check "(control) a deleted ordinary agent is still deleted on the receiving Mac: $out" absent "$CB/agents/fixture-agent.md"
check "while the written type stays" cmp -s "$CB/agents/builder.md" "$WORK/b-before"
# Status prints a difference in a tree as "<tree>: <what rsync says changed> <file>", so that is the
# line looked for, beside an agent that IS waiting to be sent and must be listed that way.
printf -- '---\nname: unsent-agent\ndescription: an agent not sent yet\n---\nbody\n' > "$CA/agents/unsent-agent.md"
out="$(syncA status)"
check "(control) status lists an agent waiting to be sent, as agents: <change> <file>: $out" status_lists "$out" unsent-agent.md
check "status on the sending Mac does not list the written type as an edit to send" status_omits "$out" builder.md
check "nor name it by its path anywhere in what it says" lacks "$out" "agents/builder.md"
check "nor list the written reader type" status_omits "$out" reader.md
rm -f "$CA/agents/unsent-agent.md"
# A Mac with no renderer installed is left alone, without a word: there is nothing to write from.
check "with no renderer installed, the send and the pull said nothing about writing the type" lacks "$said_early" "agents/builder.md"
check "nor about writing the reader type" lacks "$said_early" "agents/reader.md"

# ---------------------------------------------------------------- 3. a fresh Mac holding only the type
RC="$WORK/cloneC"; git clone -q "$BARE" "$RC" 2>/dev/null
CC="$WORK/macC/.claude"; mkdir -p "$CC/agents"
printf '{"hooks":{}}\n' > "$CC/settings.json"; rules "$CC" "Fixture rule as first written."
printf 'the type as a fresh Mac wrote it\n' > "$CC/agents/builder.md"
out="$(env "${SENV[@]}" HOME="$WORK/sync-home-C" CLAUDE_HOME="$CC" SYNC_REPO="$RC" SYNC_HOSTNAME=fixtureMacC bash "$SCRIPT" send 2>&1 || true)"
check "a fresh Mac whose agents folder holds only the written type does not clear the shared agents: $out" in_repo payload/agents/other-agent.md
check "nor publish its copy" not_in_repo payload/agents/builder.md

# ---------------------------------------------------------------- 4. the write
# The renderer arrives the way it does on a real Mac: installed in one home and carried by the sync.
mkdir -p "$CA/skills/orchestrate"
cp "$ROOT/payload/skills/orchestrate/render-builder-type.py" "$ROOT/payload/skills/orchestrate/builder-type-head.md" \
   "$ROOT/payload/skills/orchestrate/builder-type-rules.tsv" "$ROOT/payload/skills/orchestrate/agent-rules.md" \
   "$ROOT/payload/skills/orchestrate/reader-type-head.md" "$ROOT/payload/skills/orchestrate/reader-type-rules.tsv" "$CA/skills/orchestrate/"
printf -- '---\nname: orchestrate\ndescription: a fixture copy holding the renderer\n---\nbody\n' > "$CA/skills/orchestrate/SKILL.md"
out="$(syncA pull)"
out="$(syncA send)"
check "(setup) the renderer reached the shared repository: $out" in_repo payload/skills/orchestrate/render-builder-type.py
check "a send writes the type on the sending Mac" grep -q '^name: builder$' "$CA/agents/builder.md"
check "from that Mac's own installed rules" grep -q 'Fixture rule as first written\.' "$CA/agents/builder.md"
check "carrying the section of the installed agent rules the type takes (claude-config#4036)" grep -qx '## Git settings that name a program' "$CA/agents/builder.md"
check "replacing the copy that was there" lacks "$(cat "$CA/agents/builder.md")" "the type as Mac A wrote it"
check "and the send that wrote it did not publish it" not_in_repo payload/agents/builder.md
check "nor leave it in the sending clone's payload" absent "$RA/payload/agents/builder.md"
check "the same send writes the reader type on the sending Mac (claude-config#4412)" grep -q '^name: reader$' "$CA/agents/reader.md"
check "from that Mac's own installed rules too" grep -q 'Fixture rule as first written\.' "$CA/agents/reader.md"
check "replacing the reader copy that was there" lacks "$(cat "$CA/agents/reader.md")" "the reader as Mac A wrote it"
check "and the send did not publish the reader type" not_in_repo payload/agents/reader.md
check "nor leave a temporary file in the agents folder" [ "$(ls -A "$CA/agents" | sort | tr '\n' ' ')" = "builder.md other-agent.md reader.md " ]
out="$(syncB pull)"
check "(setup) the pull installed the renderer on Mac B: $out" [ -f "$CB/skills/orchestrate/render-builder-type.py" ]
check "an apply writes the type on the receiving Mac" grep -q '^name: builder$' "$CB/agents/builder.md"
check "and the pull says it wrote it" has "$out" "agents/builder.md"
check "and the sync log records the write, naming the file" grep -qF "wrote the builder agent type at $CB/agents/builder.md" "$LOGB"
check "an apply writes the reader type on the receiving Mac" grep -q '^name: reader$' "$CB/agents/reader.md"
check "and the pull says it wrote the reader type" has "$out" "agents/reader.md"
check "and the sync log records the reader write, naming the file" grep -qF "wrote the reader agent type at $CB/agents/reader.md" "$LOGB"
# Each Mac's copy is a function of ITS rules: B changes a rule and has not sent it yet when it
# writes, so its type holds the new sentence while A's still holds the old one.
rules "$CB" "Fixture rule as Mac B changed it."
ino_a="$(inode "$CA/agents/builder.md")"
out="$(syncB send)"
check "after Mac B changes a rule, its send writes its type with the changed rule: $out" grep -q 'Fixture rule as Mac B changed it\.' "$CB/agents/builder.md"
check "while Mac A's type still holds the rule Mac A has installed" grep -q 'Fixture rule as first written\.' "$CA/agents/builder.md"
check "and Mac B's reader type holds the changed rule too" grep -q 'Fixture rule as Mac B changed it\.' "$CB/agents/reader.md"
check "and nothing published either copy" not_in_repo payload/agents/builder.md
# A run that changes nothing does not rewrite the file: the watcher sends on every change under
# agents/, so a rewrite on every send would never settle.
ino_b="$(inode "$CB/agents/builder.md")"
ino_br="$(inode "$CB/agents/reader.md")"
out="$(syncB send)"
check "a send that changes nothing leaves the written file untouched, same inode" same_inode "$CB/agents/builder.md" "$ino_b"
check "and the written reader file too" same_inode "$CB/agents/reader.md" "$ino_br"
check "and Mac A's file was not rewritten by Mac B's sends" same_inode "$CA/agents/builder.md" "$ino_a"
out="$(syncA pull)"
check "once Mac A pulls the changed rule, its type holds it: $out" grep -q 'Fixture rule as Mac B changed it\.' "$CA/agents/builder.md"
printf -- '---\nname: unsent-agent\ndescription: an agent not sent yet\n---\nbody\n' > "$CA/agents/unsent-agent.md"
out="$(syncA status)"
check "(control) status lists an agent waiting to be sent: $out" status_lists "$out" unsent-agent.md
check "status does not list the type the write step wrote as an edit to send" status_omits "$out" builder.md
check "nor name it by its path anywhere in what it says" lacks "$out" "agents/builder.md"
rm -f "$CA/agents/unsent-agent.md"
# A render that fails: said, nothing else fails, and the earlier copy stays whole.
cp "$CB/agents/builder.md" "$WORK/b-whole"
cp "$CB/agents/reader.md" "$WORK/b-reader-whole"
check "(control) the sync log holds no failed render before one happens" log_lacks "was NOT written"
# The head is this Mac's own unsent deletion, which a pull holds back rather than restoring, so
# the renderer runs with a source missing.
mv "$CB/skills/orchestrate/builder-type-head.md" "$WORK/b-head-aside"
out="$(syncB pull; printf 'exit=%s\n' "$?")"
check "(setup) the head is still missing when the write runs" absent "$CB/skills/orchestrate/builder-type-head.md"
check "a render that fails is said, naming the file not written: $out" has "$out" "agents/builder.md was NOT written"
check "and the pull itself still succeeds" has "$out" "exit=0"
check "and the earlier copy is left exactly as it was" cmp -s "$CB/agents/builder.md" "$WORK/b-whole"
# Each type renders from its own head, so the builder's missing head stops only the builder.
check "a failed builder render does not stop the reader type, which is left whole" cmp -s "$CB/agents/reader.md" "$WORK/b-reader-whole"
check "and nothing says the reader type was not written" lacks "$out" "agents/reader.md was NOT written"
# The watcher keeps a send's stderr to itself, so the sync log is where a failed render is found
# afterwards: the line names the file and gives the reason.
check "the sync log records the failed render, naming the file and the reason: $(cat "$LOGB" 2>/dev/null)" \
  grep -qF "the builder agent type at $CB/agents/builder.md was NOT written, because the renderer exited" "$LOGB"
check "and no temporary file of the failed render is left in the agents folder or beside it" \
  [ -z "$(ls -A "$CB/agents" "$CB" | grep -e '\.claude-sync-[a-z]*-type\.')" ]

# ---------------------------------------------------------------- 6. where the temporary file is during a render
# The watcher sends on any change under agents/, and a send stages whatever is there, so the file a
# render is written to must never be inside that folder, even while the renderer runs. One sync at
# a time cannot see that from outside, so a stand in renderer looks from inside: it lists the config
# folder and the agents folder while it runs, then prints a prompt.
SEEN="$WORK/macA/seen-during-render.txt"
cat > "$CA/skills/orchestrate/render-builder-type.py" <<'PY'
import os, sys
home = sys.argv[sys.argv.index("--rules") + 1]
with open(os.path.join(os.path.dirname(home), "seen-during-render.txt"), "w") as seen:
    for folder in ("", "agents"):
        for name in sorted(os.listdir(os.path.join(home, folder))):
            seen.write(os.path.join(folder, name) + "\n")
print("---\nname: builder\n---\na stand in prompt")
PY
out="$(syncA send)"
check "(control) the send wrote the type from the stand in renderer: $out" grep -q '^a stand in prompt$' "$CA/agents/builder.md"
check "(control) while it ran, the render's temporary file was at the top of the config folder: $(cat "$SEEN" 2>/dev/null | tr '\n' ' ')" \
  grep -q '^\.claude-sync-[a-z]*-type\.' "$SEEN"
check "and the agents folder held no temporary file while the renderer ran" \
  [ "$(grep '^agents/' "$SEEN" 2>/dev/null | tr '\n' ' ')" = "agents/builder.md agents/other-agent.md agents/reader.md " ]

# ---------------------------------------------------------------- 7. an agents folder that is a symbolic link
# A tree whose folder on the Mac is a symbolic link is mirrored on its own, by a second rsync call
# that builds its own exclusions (mirror_rsync_go), on a send and on an apply. No Mac above takes
# that branch, so here are two that do, with a shared repository of their own: the written type is
# still never sent and never deleted.
L="$WORK/linked"; LBARE="$L/shared.git"; mkdir -p "$L"; git init -q --bare -b main "$LBARE"
git clone -q "$LBARE" "$L/cloneA" 2>/dev/null; git clone -q "$LBARE" "$L/cloneB" 2>/dev/null
LA="$L/macA/.claude"; LB="$L/macB/.claude"
mkdir -p "$LA" "$LB" "$L/agents-A" "$L/agents-B" "$L/sync-home-A" "$L/sync-home-B"
ln -s "$L/agents-A" "$LA/agents"; ln -s "$L/agents-B" "$LB/agents"
printf '{"hooks":{}}\n' > "$LA/settings.json"; printf '{"hooks":{}}\n' > "$LB/settings.json"
rules "$LA" "Fixture rule as first written."; rules "$LB" "Fixture rule as first written."
printf -- '---\nname: fixture-agent\ndescription: an ordinary agent the sync carries\n---\nfirst\n' > "$LA/agents/fixture-agent.md"
cp "$WORK/a-before" "$LA/agents/builder.md"; cp "$WORK/b-before" "$LB/agents/builder.md"
cp "$WORK/a-reader-before" "$LA/agents/reader.md"; cp "$WORK/b-reader-before" "$LB/agents/reader.md"
syncLA(){ env "${SENV[@]}" HOME="$L/sync-home-A" CLAUDE_HOME="$LA" SYNC_REPO="$L/cloneA" SYNC_HOSTNAME=fixtureLinkedA bash "$SCRIPT" "$@" 2>&1; }
syncLB(){ env "${SENV[@]}" HOME="$L/sync-home-B" CLAUDE_HOME="$LB" SYNC_REPO="$L/cloneB" SYNC_HOSTNAME=fixtureLinkedB bash "$SCRIPT" "$@" 2>&1; }
in_linked_repo(){ git -C "$LBARE" cat-file -e "main:$1" 2>/dev/null; }
not_in_linked_repo(){ ! in_linked_repo "$1"; }
out="$(syncLA send)"
check "(control) an ordinary agent in a linked agents folder reached the shared repository: $out" in_linked_repo payload/agents/fixture-agent.md
check "a send from a linked agents folder does not publish the written type" not_in_linked_repo payload/agents/builder.md
check "and the sending Mac keeps its own copy" cmp -s "$L/agents-A/builder.md" "$WORK/a-before"
out="$(syncLB pull)"
check "(control) the pull brought the ordinary agent into the linked agents folder: $out" [ -f "$L/agents-B/fixture-agent.md" ]
check "an apply into a linked agents folder leaves the written type in place, byte for byte" cmp -s "$L/agents-B/builder.md" "$WORK/b-before"
check "a send from a linked agents folder does not publish the reader type" not_in_linked_repo payload/agents/reader.md
check "and an apply into one leaves the reader type in place" cmp -s "$L/agents-B/reader.md" "$WORK/b-reader-before"
check "(control) and the folder is still the link it was" [ -L "$LB/agents" ]

printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
