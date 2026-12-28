#!/usr/bin/env bash
# Tests for the check that runs the moment a lesson is WRITTEN (claude-config#374).
#
# A lesson entry written into LESSONS.md in the wrong shape is invisible from the moment it is
# saved: absent from the generated lessons index, which the lessons core is chosen from and every PR lessons review reads, unreadable
# by `claude-sync lesson`, uncounted by the duplicate check and by the number minter. Nothing
# reported it. The only thing that noticed was the next sync, which can be days later, and by then
# the malformed entry had been holding the ENTIRE lessons file back from publishing, so every
# lesson written after it was stuck too.
#
# Measured 2026-09-11: L683 and L684, both written on this Mac, were each missing their bold
# marker. Neither had ever appeared in the index. A second fault (an entry too long for the index)
# then surfaced only after the first was fixed, because the cap check cannot see an entry the
# format check rejects.
#
# The predicates are NOT copied here. The hook runs `claude-sync lesson-faults`, which walks the
# same list the send walks, so the write time check and the gate cannot disagree about what a
# fault is (L41, L686).
set -uo pipefail

# Its own wall clock, and whatever it starts stopped with it however it ends (claude-config#465).
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$DIR/lib/test_bad_byte_locale.sh" || {
  echo "FAIL: $(basename "$0"): lib/test_bad_byte_locale.sh is missing, so its cases with a byte that is not UTF-8 have no locale to run under."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
BAD_BYTE_LOCALE="$(bad_byte_locale)"
HOOK="$DIR/lesson-entry-check.sh"
# The checkout is found by the one shared test, lib/checkout-root.sh (claude-config#1567, #1663),
# which prints nothing for an installed copy or a copy inside some other repository.
REPO="$(bash "$DIR/lib/checkout-root.sh" "$DIR/.." 2>/dev/null || true)"
# WHERE THIS IS RUNNING. Two copies of these hooks exist: the repo's payload/hooks, which sits
# beside a claude-sync and a payload/, and the INSTALLED copy under the config root, which does
# not. This suite drives the real claude-sync, so in the installed copy it was measuring a tool
# that is not there and failing for that reason alone. Measured 2026-09-11, by the first
# `claude-sync recheck` that was able to finish.
#
# Said in the one agreed shape the runner reads, so it is reported as NOT RUN rather than as broken
# code, and never as a pass.
if [ -z "$REPO" ]; then
  echo "test-lesson-entry-check: $DIR/.. is not the payload of a claude-config checkout, so the tool this suite drives is not there." >&2
  printf 'SUITE-NOT-RUN %s\n' "needs the repository above it, and $DIR/.. is not the payload of one"
  echo "passed: 0, failed: 0"
  printf 'SUITE-RESULT passed=0 failed=0\n'
  exit 2
fi
SYNC="$REPO/claude-sync"

pass=0
fail=0
check() { # check <description> <result>   ("ok" passes, anything else is the failure text)
  if [[ "$2" == "ok" ]]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1 ($2)"; fi
}
# Both trim with parameter expansion rather than piping into `head`. Under pipefail a short
# circuiting consumer kills its producer and the pipeline reports a failure that never happened
# (L183), and this repo ratchets the count of such pipelines down rather than up.
says() { # says <description> <text> <substring>
  case "$2" in *"$3"*) check "$1" ok ;; *) check "$1" "did not say '$3' (said: ${2:0:200})" ;; esac
}
never_says() { # never_says <description> <text> <substring>
  case "$2" in *"$3"*) check "$1" "said '$3' (said: ${2:0:200})" ;; *) check "$1" ok ;; esac
}
silent() { # silent <description> <text>
  if [ -z "$(printf '%s' "$2" | tr -d '[:space:]')" ]; then check "$1" ok; else check "$1" "it said: ${2:0:200}"; fi
}

[ -f "$HOOK" ] || { echo "FAIL: no hook at $HOOK"; echo "passed: 0, failed: 1"; printf 'SUITE-RESULT passed=0 failed=1\n'; exit 1; }

WORK="$(mktemp -d "${TMPDIR:-/tmp}/claude-sync-work.lessonentry.XXXXXXXX")" || WORK=""
case "${WORK%/}" in
  ''|/|"${HOME%/}") echo "refusing to run: throwaway directory came back as '$WORK'" >&2; exit 2 ;;
esac
trap 'rm -rf "$WORK"' EXIT

HOME_FIX="$WORK/claude"; mkdir -p "$HOME_FIX/hooks"
printf 'ENTRY_CAP=80\n' > "$HOME_FIX/hooks/test-rule-file-budget.sh"
printf '# rules\n@LESSONS-INDEX.md\n' > "$HOME_FIX/CLAUDE.md"
REG="$WORK/clones"
printf '%s\n' "$REPO" > "$REG"

payload_for() { # payload_for <tool name> <file path>
  python3 -c '
import json, sys
print(json.dumps({"tool_name": sys.argv[1], "tool_input": {"file_path": sys.argv[2]}}))
' "$1" "$2"
}
run_hook() { # run_hook <tool name> <file path>
  payload_for "$1" "$2" | CLAUDE_HOME="$HOME_FIX" SYNC_CLONE_REGISTRY="$REG" bash "$HOOK" 2>&1
}

sound() { printf '# Lessons\n\n## Proof over green\n\n- **L1. a rule that fits.** body\n' > "$HOME_FIX/LESSONS.md"; }

echo "lesson entry check: a sound file is not spoken about"

sound
out="$(run_hook Edit "$HOME_FIX/LESSONS.md")"
silent "a lessons file with nothing wrong says nothing" "$out"

echo "lesson entry check: each fault is refused where it was written"

# The fault the issue was opened about: the bold marker left off. Nothing else in the system
# reports this until the next sync.
printf '# Lessons\n\n## Proof over green\n\n- **L1. a rule that fits.** body\n- L2. an entry with the bold left off.\n' > "$HOME_FIX/LESSONS.md"
out="$(run_hook Edit "$HOME_FIX/LESSONS.md")"
says "a malformed entry is refused" "$out" '"decision":"block"'
says "and the refusal names the entry" "$out" "L2"
says "and says what shape it should have been" "$out" '- **L'
says "and says the whole file cannot publish until it is fixed" "$out" "publish"

# The second fault, which the first one HIDES: an entry too long for the index.
_long="A rule long enough to render past the fixture cap of eighty characters but well inside the real one."
printf '# Lessons\n\n## Proof over green\n\n- **L1. a rule that fits.** body\n- **L2. %s** body\n' "$_long" > "$HOME_FIX/LESSONS.md"
out="$(run_hook Edit "$HOME_FIX/LESSONS.md")"
says "an entry too long for the index is refused" "$out" '"decision":"block"'
says "and it is told what to write" "$out" 'SHORT:'

# A duplicate number, which is the fault that spreads to the other Mac.
printf '# Lessons\n\n## Proof over green\n\n- **L1. a rule that fits.** body\n- **L1. claimed twice.** body\n' > "$HOME_FIX/LESSONS.md"
out="$(run_hook Edit "$HOME_FIX/LESSONS.md")"
says "a duplicate number is refused" "$out" "used 2 times"

# A short form that has drifted from its rule (claude-config#389). On 2026-09-17 L480's scored 0.38
# against the 0.40 floor, and the only thing that measured it was the CI run after the push, which
# turned main red and stopped both Macs receiving config. The fixture SWAPS two short forms, so
# every entry is still well formed and every rendered line still fits: only the meaning moved.
printf '# Lessons\n\n## Proof over green\n\n- **L1. A guard is only real once it has been seen to fail against a deliberate defect.** body\n  SHORT: A scheduled job reporting success on nothing found cannot be trusted.\n- **L2. A scheduled job that reports success when it found nothing is indistinguishable from one that saw every item pass.** body\n  SHORT: A guard is only real once seen to fail.\n' > "$HOME_FIX/LESSONS.md"
out="$(run_hook Edit "$HOME_FIX/LESSONS.md")"
says "a short form drifted from its rule is refused when it is written" "$out" '"decision":"block"'
says "and the refusal names the floor it fell under" "$out" "floor"
says "and names the lesson" "$out" "L2"

# The same lesson stored twice, and an entry carrying a second SHORT line (claude-config#392). Both
# sat in the real file on 2026-09-17 while check-lessons called the numbering sound.
printf '# Lessons\n\n## Proof over green\n\n- **L1. a rule that fits.** body\n- **L2. a rule that fits.** body\n' > "$HOME_FIX/LESSONS.md"
out="$(run_hook Edit "$HOME_FIX/LESSONS.md")"
says "the same rule stored under two numbers is refused" "$out" "L1 and L2"
printf '# Lessons\n\n## Proof over green\n\n- **L1. a rule that fits.** body\n  SHORT: a rule that fits.\n  SHORT: a rule.\n' > "$HOME_FIX/LESSONS.md"
out="$(run_hook Edit "$HOME_FIX/LESSONS.md")"
says "an entry carrying two SHORT lines is refused" "$out" "2 SHORT lines"

# A lesson naming a work organisation (claude-config#2530). The send refused it on one Mac five
# times in one morning, saying so only in the watcher's log; asked here, the session that wrote it
# hears it. The organisation is invented and handed to the one scanner as a hash, its test seam, so
# no real name is written here, and HOME is empty so no Mac's registry is read.
WN_HASH="$(printf '%s' "acme-hq" | shasum -a 256 | cut -d' ' -f1)"
mkdir -p "$WORK/emptyhome"
printf '# Lessons\n\n## Proof over green\n\n- **L1. a rule that fits.** seen in acme-hq/widgets#4\n' > "$HOME_FIX/LESSONS.md"
out="$(payload_for Edit "$HOME_FIX/LESSONS.md" | HOME="$WORK/emptyhome" HOOK_TESTS_RUNNING=1 WORK_NAMES_EXTRA_HASHES="$WN_HASH" \
       CLAUDE_HOME="$HOME_FIX" SYNC_CLONE_REGISTRY="$REG" bash "$HOOK" 2>&1)"
says "a lesson naming a work organisation is refused where it was written" "$out" '"decision":"block"'
says "and the refusal names the line" "$out" "LESSONS.md:5"
says "and says the send is refused, which is what it costs" "$out" "every send from this Mac is refused"
never_says "and never repeats the name it found" "$out" "acme-hq"
never_says "and does not claim the index lost the entry, which it did not" "$out" "absent from the generated lessons index"
# The control in the same fixture: the same lesson without the organisation is not spoken about.
printf '# Lessons\n\n## Proof over green\n\n- **L1. a rule that fits.** seen in widgets#4\n' > "$HOME_FIX/LESSONS.md"
out="$(payload_for Edit "$HOME_FIX/LESSONS.md" | HOME="$WORK/emptyhome" HOOK_TESTS_RUNNING=1 WORK_NAMES_EXTRA_HASHES="$WN_HASH" \
       CLAUDE_HOME="$HOME_FIX" SYNC_CLONE_REGISTRY="$REG" bash "$HOOK" 2>&1)"
silent "control: the same lesson without the name is not spoken about" "$out"
# A scan that could not run judged nothing: said as that, never as a lesson naming an organisation
# (L11). A registry that will not parse is how the scanner refuses to judge.
mkdir -p "$WORK/badhome/.claude/skills/pennie-dev-update"
printf '{ not json\n' > "$WORK/badhome/.claude/skills/pennie-dev-update/repos.local.json"
printf '# Lessons\n\n## Proof over green\n\n- **L1. a rule that fits.** body, the second\n' > "$HOME_FIX/LESSONS.md"
out="$(payload_for Edit "$HOME_FIX/LESSONS.md" | HOME="$WORK/badhome" HOOK_TESTS_RUNNING=1 WORK_NAMES_EXTRA_HASHES="$WN_HASH" \
       CLAUDE_HOME="$HOME_FIX" SYNC_CLONE_REGISTRY="$REG" bash "$HOOK" 2>&1)"
says "a work names scan that could not run is still said" "$out" '"decision":"block"'
says "as a check that could not be made" "$out" "could not be checked"
never_says "and never as a lesson that names one" "$out" "names a work organisation, and this repository is public"

# And it says so ONLY into the session. The tool notifies the desktop on a non interactive failure,
# which is right for the background sync job and wrong here: it reaches somebody who is already
# looking at the answer, and a test run of this suite put real notifications on the real screen
# until the hook suppressed them (L2).
printf '# Lessons\n\n## Proof over green\n\n- L2. bare.\n' > "$HOME_FIX/LESSONS.md"
NOTED="$WORK/notified"; : > "$NOTED"
printf '#!/bin/sh\nprintf "%%s\\n" "$*" >> "%s"\n' "$NOTED" > "$WORK/fake-notifier"
chmod +x "$WORK/fake-notifier"
out="$(payload_for Edit "$HOME_FIX/LESSONS.md" | CLAUDE_HOME="$HOME_FIX" SYNC_CLONE_REGISTRY="$REG" \
       SYNC_NOTIFIER="$WORK/fake-notifier" PATH="$WORK:$PATH" bash "$HOOK" 2>&1)"
says "the fault still reaches the session" "$out" '"decision":"block"'
if [ -s "$NOTED" ]; then
  _noted="$(cat "$NOTED")"
  check "and nothing was pushed to the desktop" "it notified: ${_noted:0:120}"
else
  check "and nothing was pushed to the desktop" ok
fi

echo "lesson entry check: the line naming the check that holds a lesson (claude-config#3245)"

# L1 and L2 predate check lines; L77 is written after. The baseline is the tool's test seam.
BASEFIX="$WORK/before-check-lines.txt"
printf '1\n2\n' > "$BASEFIX"
run_hook_base() { # run_hook_base <tool name> <file path>
  payload_for "$1" "$2" | CLAUDE_HOME="$HOME_FIX" SYNC_CLONE_REGISTRY="$REG" SYNC_LESSON_CHECK_BASELINE="$BASEFIX" bash "$HOOK" 2>&1
}
with_new() { printf '# Lessons\n\n## Proof over green\n\n- **L1. a rule that fits.** body\n- **L77. a newer rule that fits.** body\n%s' "$1" > "$HOME_FIX/LESSONS.md"; }

# A malformed check line is a fault like any other: refused, so the session that wrote it fixes it.
with_new "  CHECK: hooks/test-rule-file-budget.sh
"
out="$(run_hook_base Edit "$HOME_FIX/LESSONS.md")"
says "a check line ending in neither (full) nor (partial) is refused" "$out" '"decision":"block"'
says "and the refusal names the entry" "$out" "L77"
says "and says what the line should read" "$out" "(partial)"

# Both well formed lines are accepted and nothing is said.
with_new "  CHECK: hooks/test-rule-file-budget.sh (full)
"
out="$(run_hook_base Edit "$HOME_FIX/LESSONS.md")"
silent "a new entry naming a check that is on disk is not spoken about" "$out"
with_new "  NO CHECK: it is a judgement about what a reader needs, which no tool can see.
"
out="$(run_hook_base Edit "$HOME_FIX/LESSONS.md")"
silent "a new entry saying why no check can hold it is not spoken about" "$out"

# Neither line on a NEW entry is warned about, never refused (Dan's open question, the cautious
# answer: warn only). The warning reaches the session as context, so the file still publishes.
with_new ""
out="$(run_hook_base Edit "$HOME_FIX/LESSONS.md")"
says "a new entry carrying neither line is warned about" "$out" "L77"
says "with the line to add" "$out" "NO CHECK:"
says "as context for the session" "$out" '"additionalContext"'
says "and shown to the person through lib/hook-notice.sh (claude-config#1906)" "$out" '"systemMessage"'
never_says "and never refused" "$out" '"decision":"block"'
never_says "and the older entry is not named" "$out" "L1 carries"

# A named check that is not on disk is said: a line naming a hook that is not there is worse than
# no line, because it reads as a rule a machine holds.
with_new "  CHECK: hooks/no-such-guard.sh (full)
"
out="$(run_hook_base Edit "$HOME_FIX/LESSONS.md")"
says "a named check missing on disk is said" "$out" "hooks/no-such-guard.sh"
never_says "and is not refused" "$out" '"decision":"block"'

# The same warning through the shell, which is how lessons get appended in auto mode.
with_new ""
rm -f "$HOME_FIX/state/lesson-entry-check.stamp"
out="$(printf '{}' | CLAUDE_HOME="$HOME_FIX" SYNC_CLONE_REGISTRY="$REG" SYNC_LESSON_CHECK_BASELINE="$BASEFIX" bash "$HOOK" --after-bash 2>&1)"
says "a new entry carrying neither line, appended by a shell command, is warned about" "$out" "L77"

# A clone that does not know lesson-checks yet judged nothing about check lines, and says so rather
# than going quiet, since quiet reads as nothing to warn about (L11, L98).
OLDCLONE="$WORK/oldclone"; mkdir -p "$OLDCLONE"
printf '#!/usr/bin/env bash\ncase "$1" in lesson-faults) exit 0 ;; *) echo "claude-sync: unknown command '"'"'$1'"'"'" >&2; exit 1 ;; esac\n' > "$OLDCLONE/claude-sync"
chmod +x "$OLDCLONE/claude-sync"
printf '%s\n' "$OLDCLONE" > "$WORK/oldclones"
with_new ""
out="$(payload_for Edit "$HOME_FIX/LESSONS.md" | CLAUDE_HOME="$HOME_FIX" SYNC_CLONE_REGISTRY="$WORK/oldclones" bash "$HOOK" 2>&1)"
says "a clone without lesson-checks is said to have judged nothing about check lines" "$out" "lesson-checks"
never_says "and that is not a refusal" "$out" '"decision":"block"'

echo "lesson entry check: it fires on the writes that happen, and nothing else"

sound
for tool in Write MultiEdit; do
  printf '# Lessons\n\n## Proof over green\n\n- L2. bare.\n' > "$HOME_FIX/LESSONS.md"
  out="$(run_hook "$tool" "$HOME_FIX/LESSONS.md")"
  says "a $tool of the lessons file is checked too" "$out" '"decision":"block"'
done

# A file that is not the lessons file is none of its business, however broken. Without this the
# hook would run the whole check on every edit anybody makes anywhere.
printf '# Lessons\n\n## Proof over green\n\n- L2. bare.\n' > "$HOME_FIX/LESSONS.md"
printf 'hello\n' > "$WORK/other.md"
out="$(run_hook Edit "$WORK/other.md")"
silent "an edit to another file says nothing, even with the lessons file broken" "$out"
# And a LESSONS.md somewhere else is not this one: the file that publishes is the one under the
# config root, and a project's own notes are not governed by the sync.
mkdir -p "$WORK/elsewhere"
cp "$HOME_FIX/LESSONS.md" "$WORK/elsewhere/LESSONS.md"
out="$(run_hook Edit "$WORK/elsewhere/LESSONS.md")"
silent "a LESSONS.md outside the config root is not this one" "$out"

echo "lesson entry check: a lesson written by a SHELL command is checked too (claude-config#537)"

# The hook used to be registered on Edit|Write|MultiEdit only, and read its target from the tool's
# file_path, so a lesson appended with a heredoc or sed was never judged. In auto mode that is the
# DEFAULT way files get written. On 2026-09-21 L1003 and L1005 were written that way, both missing
# their bold marker, and held the whole lessons file back from the next send. The Bash mode keys on
# the state reached, the file having changed since it was last checked, never on reading the
# command text (L247), so a payload naming no file at all must still be judged.
bash_payload() { python3 -c 'import json; print(json.dumps({"tool_name": "Bash", "tool_input": {"command": "cat >> LESSONS.md <<EOF"}}))'; }
run_after_bash() { bash_payload | CLAUDE_HOME="$HOME_FIX" SYNC_CLONE_REGISTRY="$REG" bash "$HOOK" --after-bash 2>&1; }
rm -f "$HOME_FIX/state/lesson-entry-check.stamp"
printf '# Lessons\n\n## Proof over green\n\n- **L1. a rule that fits.** body\n- L2. appended by a shell command with the bold left off.\n' > "$HOME_FIX/LESSONS.md"
out="$(run_after_bash)"
says "a lesson file changed by a shell command is checked, and a fault refused" "$out" '"decision":"block"'
says "and the refusal names the entry" "$out" "L2"
says "and does not claim a tool wrote it, only that the file changed" "$out" "changed since it was last checked"
out="$(run_after_bash)"
silent "the same unchanged fault is reported once, not on every shell command after it" "$out"
printf '# Lessons\n\n## Proof over green\n\n- **L1. a rule that fits.** body\n- **L2. fixed now.** body\n' > "$HOME_FIX/LESSONS.md"
out="$(run_after_bash)"
silent "a shell command that leaves the file sound says nothing" "$out"
printf -- '- L3. appended again, bare.\n' >> "$HOME_FIX/LESSONS.md"
out="$(run_after_bash)"
says "the next shell append that breaks it is refused again" "$out" "L3"

# An edit made through the tools is checked where it is made, and a shell command straight after it
# must not report the same change a second time.
printf '# Lessons\n\n## Proof over green\n\n- L4. bare, written by Edit.\n' > "$HOME_FIX/LESSONS.md"
out="$(run_hook Edit "$HOME_FIX/LESSONS.md")"
says "control: the Edit of that fault is refused" "$out" '"decision":"block"'
out="$(run_after_bash)"
silent "and the shell command after it does not report it again" "$out"

# A config root with no lessons file has nothing to check.
EMPTY_HOME="$WORK/emptyhome"; mkdir -p "$EMPTY_HOME"
out="$(bash_payload | CLAUDE_HOME="$EMPTY_HOME" SYNC_CLONE_REGISTRY="$REG" bash "$HOOK" --after-bash 2>&1)"
silent "with no lessons file the Bash mode says nothing" "$out"

# The Bash mode is only real if the platform calls it (L1004): the shipped settings must register
# it on the Bash matcher of PostToolUse.
. "$DIR/lib/settings-file.sh"
python3 - "$(hook_settings_file "$DIR/..")" <<'PY' && check "settings register the Bash mode on PostToolUse Bash" ok || check "settings register the Bash mode on PostToolUse Bash" "not registered"
import json, sys
d = json.load(open(sys.argv[1]))
for group in d.get("hooks", {}).get("PostToolUse", []):
    if group.get("matcher") == "Bash":
        for h in group.get("hooks", []):
            if h.get("command", "").endswith("hooks/lesson-entry-check.sh --after-bash"):
                sys.exit(0)
sys.exit(1)
PY

echo "lesson entry check: it never goes quiet on its own failure"

# No clone of the tool to ask means nothing was checked, which is not the same as nothing being
# wrong, and the two must not arrive as the same silence (L98, L11).
printf '# Lessons\n\n## Proof over green\n\n- L2. bare.\n' > "$HOME_FIX/LESSONS.md"
EMPTY_REG="$WORK/noclones"; : > "$EMPTY_REG"
out="$(payload_for Edit "$HOME_FIX/LESSONS.md" | CLAUDE_HOME="$HOME_FIX" SYNC_CLONE_REGISTRY="$EMPTY_REG" bash "$HOOK" 2>&1)"
says "with no clone to ask, it says the entry was NOT checked" "$out" "could not"
says "and names what it was looking for" "$out" "claude-sync"

# A clone that does not KNOW the command has judged nothing, and saying the lesson is broken
# because the tool could not be asked is a claim this never measured (L11, L440). It happens by
# DESIGN rather than by accident: the clone this calls updates on its own schedule, so between this
# config reaching a Mac and that clone pulling, the command is genuinely absent. A change applied
# before the code that needs it deploys has to leave the deployed code working (L640).
OLD="$WORK/oldclone"; mkdir -p "$OLD"
cat > "$OLD/claude-sync" <<'OLDEOF'
#!/usr/bin/env bash
echo "claude-sync: unknown command '$1' (try: push, pull, sync, status, check-lessons, help)" >&2
exit 1
OLDEOF
chmod +x "$OLD/claude-sync"
printf '%s
' "$OLD" > "$WORK/oldreg"
printf '# Lessons

## Proof over green

- L2. bare.
' > "$HOME_FIX/LESSONS.md"
out="$(payload_for Edit "$HOME_FIX/LESSONS.md" | CLAUDE_HOME="$HOME_FIX" SYNC_CLONE_REGISTRY="$WORK/oldreg" bash "$HOOK" 2>&1)"
says "a clone too old to know the command says the entry was NOT checked" "$out" "could not be checked"
says "and names the clone that has to be updated" "$out" "$OLD"
case "$out" in *"leaves the file unable to publish"*) check "and does not claim the lesson is broken" "it blamed the lesson" ;; *) check "and does not claim the lesson is broken" ok ;; esac

# A payload it cannot read is the same kind of failure and must not read as a clean file.
out="$(printf 'not json at all' | CLAUDE_HOME="$HOME_FIX" SYNC_CLONE_REGISTRY="$REG" bash "$HOOK" 2>&1)"
silent "an unreadable payload names no file, so there is nothing to check and nothing to say" "$out"

echo "lesson entry check: a sync that is running cannot stop it answering"

# The whole reason the hook runs `lesson-faults` rather than `check-lessons`: it takes no lock. A
# lock taking command REFUSES while another run holds it, so without this the session that wrote a
# broken lesson would be told nothing precisely while the watcher was busy, which is most of the
# time (L110, L109).
LOCKED="$WORK/lockedclone"
mkdir -p "$LOCKED/payload/hooks/lib"
cp "$SYNC" "$LOCKED/claude-sync"
python3 "$DIR/lib/install-hook-libs.py" "$DIR/lib" "$LOCKED/payload/hooks/lib" lesson-index-cap.sh >/dev/null \
  || check "#2204 lesson-index-cap.sh could be installed with what it sources" "the install refused"
# The tool tests a lock's holder through lib/pid-lock.sh. A clone without it tests no process, and
# says of every holder that whether it is running could not be told, so the control below would be
# about a missing library, not a held lock (claude-config#3601).
python3 "$DIR/lib/install-hook-libs.py" "$DIR/lib" "$LOCKED/payload/hooks/lib" pid-lock.sh >/dev/null \
  || check "#3601 pid-lock.sh could be installed with what it sources" "the install refused"
printf '%s\n' "$LOCKED" > "$WORK/lockedreg"
# The lock exactly as the tool takes it: a directory holding a LIVE pid and this run's hostname,
# which is the shape acquire_lock waits on rather than breaks.
sleep 120 &
holder=$!
mkdir -p "$LOCKED/.sync-lock"
printf '%s' "$holder" > "$LOCKED/.sync-lock/pid"
printf '%s' "locktest" > "$LOCKED/.sync-lock/host"

printf '# Lessons\n\n## Proof over green\n\n- L2. bare.\n' > "$HOME_FIX/LESSONS.md"

# The POSITIVE CONTROL first. Without it this fixture might simply be a lock nothing waits on, and
# the assertion below would pass against a state where no lock was held at all (L159).
ctrl="$(SYNC_HOSTNAME=locktest SYNC_LOCK_WAIT=2 SYNC_NO_GIT=1 SYNC_NO_NOTIFY=1 \
        CLAUDE_HOME="$HOME_FIX" SYNC_REPO="$LOCKED" bash "$LOCKED/claude-sync" push 2>&1)"
says "the held lock really does stop a lock taking command" "$ctrl" "already running"

# SYNC_LOCK_WAIT is passed in so that a REGRESSION here fails in seconds rather than sitting in the
# tool's ninety second wait. It shortens a wait and changes nothing else about what is measured.
out="$(payload_for Edit "$HOME_FIX/LESSONS.md" \
       | SYNC_HOSTNAME=locktest SYNC_LOCK_WAIT=2 CLAUDE_HOME="$HOME_FIX" \
         SYNC_CLONE_REGISTRY="$WORK/lockedreg" bash "$HOOK" 2>&1)"
says "the write time check still answers while that lock is held" "$out" '"decision":"block"'
says "and its answer is the fault, not a complaint about the lock" "$out" "L2"
case "$out" in *"already running"*) check "and it says nothing about another run" "it complained about the lock" ;; *) check "and it says nothing about another run" ok ;; esac

kill "$holder" 2>/dev/null
wait "$holder" 2>/dev/null

# --- the reader this whole check runs through (claude-config#486) --------------
#
# The file the tool call wrote is read out of the payload with python3, and the answer is emitted
# as JSON by python3 too. With no python3 the target came back empty, the hook exited 0 in
# silence, and a lesson written into LESSONS.md was never checked: the same quiet as a lesson with
# nothing wrong in it, which is the quiet this hook exists to end (L490, L98, L11).
. "$DIR/lib/no-python-path.sh"
NOPY_ROOT="$WORK/nopy"
NOPY="$NOPY_ROOT/bin"
npp_build_bin "$NOPY" jq
if npp_reaches_python3 "$NOPY"; then
  check "the bare directory really reaches no python3" "it found one, so nothing below measures its absence"
else check "the bare directory really reaches no python3" ok; fi

NOPY_OUT=""; NOPY_RC=0
nopy_hook() {  # nopy_hook <payload> -> sets NOPY_OUT and NOPY_RC
  NOPY_OUT="$(printf '%s' "$1" | env PATH="$NOPY" CLAUDE_HOME="$HOME_FIX" \
      SYNC_CLONE_REGISTRY="$WORK/reg" "$NOPY/bash" "$HOOK" 2>&1)"; NOPY_RC=$?
}

nopy_hook "$(payload_for Edit "$HOME_FIX/LESSONS.md")"; out="$NOPY_OUT"
says "with no python3 a write to the lessons file is reported rather than passed in silence" "$out" "python3"
if [ "$NOPY_RC" = 2 ]; then check "and it is reported in the one way a hook with no python3 can, on stderr with exit 2" ok
else check "and it is reported in the one way a hook with no python3 can, on stderr with exit 2" "exited $NOPY_RC"; fi
# The index has been one file per section since #473, so the message names it by what it is rather
# than the retired single file name, and says who reads it now that sessions may load only the
# lessons core (#565).
says "and it says what goes unnoticed when nothing checks the entry" "$out" "absent from the generated lessons index"

# A write to something else takes nothing from the missing reader, so there is nothing to report
# (L54, L324). With no python3 the target cannot be read, so this is narrowed on the raw payload:
# a payload that never mentions the lessons file cannot be about one.
nopy_hook "$(payload_for Edit "$WORK/notes.md")"; out="$NOPY_OUT"
if [ "$NOPY_RC" = 0 ]; then check "a write to an unrelated file is not reported over a reader it never needed" ok
else check "a write to an unrelated file is not reported over a reader it never needed" "exited $NOPY_RC saying: ${out:0:200}"; fi
silent "and it says nothing about that write" "$out"

echo "lesson entry check: the raw payload is read once, for the two names in either order (claude-config#4972)"

ODD_HOME="$WORK/a+b.c(d"
raw_answer() {
  if [ "$2" = yes ]; then CLAUDE_HOME="$1" SYNC_CLONE_REGISTRY="$REG" bash "$HOOK" >/dev/null 2>&1
  else env PATH="$NOPY" CLAUDE_HOME="$1" SYNC_CLONE_REGISTRY="$WORK/reg" "$NOPY/bash" "$HOOK" >/dev/null 2>&1; fi
  echo $?
}
for reader in no yes; do
  while IFS='|' read -r want home row; do
    [ -n "$want" ] || continue
    got="$(printf "%b" "$row" | raw_answer "$home" "$reader")"
    if [ "$got" = "$want" ]; then check "#4972 python3 $reader: exit $want on: $row" ok
    else check "#4972 python3 $reader: exit $want on: $row" "exited $got"; fi
  done <<EOF
2|$HOME_FIX|not json $HOME_FIX/LESSONS.md
2|$HOME_FIX|not json LESSONS.md in $HOME_FIX
2|$HOME_FIX|not json $HOME_FIX\\nthen LESSONS.md
2|$HOME_FIX|not json LESSONS.md \\0377 $HOME_FIX
2|$HOME_FIX|\\0377 not json $HOME_FIX caf\\0303\\0251 LESSONS.md
2|$ODD_HOME|not json $ODD_HOME/LESSONS.md
0|$ODD_HOME|not json $WORK/aab.c(d/LESSONS.md
0|$HOME_FIX|not json $HOME_FIX/notes.md
0|$HOME_FIX|not json LESSONS.md alone
0|$HOME_FIX|not json $HOME_FIX/LESSONSxmd
EOF
done

. "$DIR/lib/hang-wait.sh"
python3 - "$WORK/named.txt" "$HOME_FIX" "$WORK/other.txt" <<'PY'
import sys
named, home, other = sys.argv[1:4]
with open(named, "w") as fh:
    fh.write(("not json " + home + "/notes ") * 20000)
with open(other, "w") as fh:
    fh.write(("not json " + "x" * len(home) + "/notes ") * 20000)
PY
least_of_three() {
  local t0 pid
  LEAST=""; ANSWERS=""
  for _ in 1 2 3; do
    t0="$(python3 -c 'import time; print(time.time())')"
    env PATH="$NOPY" CLAUDE_HOME="$HOME_FIX" SYNC_CLONE_REGISTRY="$WORK/reg" "$NOPY/bash" "$HOOK" < "$1" >/dev/null 2>&1 &
    pid=$!
    if ! hang_wait '! kill -0 "$pid" 2>/dev/null' 0.01; then
      kill -9 "$pid" 2>/dev/null; wait "$pid" 2>/dev/null; LEAST=""; return
    fi
    wait "$pid" 2>/dev/null; ANSWERS="$ANSWERS$?"
    LEAST="$(python3 -c 'import sys, time
took = time.time() - float(sys.argv[1])
print("%.3f" % min([took] + [float(t) for t in sys.argv[2:] if t]))' "$t0" "$LEAST")"
  done
}
least_of_three "$WORK/other.txt"; other="$LEAST"; answers="$ANSWERS"
least_of_three "$WORK/named.txt"; named="$LEAST"; answers="$answers$ANSWERS"
if [ "$answers" = 000000 ]; then check "#4972 and neither long payload is taken for one about the lessons file" ok
else check "#4972 and neither long payload is taken for one about the lessons file" "the six runs exited $answers"; fi
got="$({ cat "$WORK/named.txt"; printf 'LESSONS.md'; } | raw_answer "$HOME_FIX" no)"
if [ "$got" = 2 ]; then check "#4972 while the same payload ending in the lessons file is" ok
else check "#4972 while the same payload ending in the lessons file is" "exited $got"; fi
once="$(python3 -c 'import sys
named, other = sys.argv[1:3]
print("ok" if named and other and float(named) < 3 * float(other) else "naming it took %s s against %s s for a payload of the same size that does not" % (named or "over the hang ceiling", other or "over the hang ceiling"))' "$named" "$other")"
check "#4972 a payload naming the config 20,000 times and no lessons file is read once" "$once"

echo "lesson entry check: a fixture config reads no real clone register (claude-config#1470)"

# The register belongs to the Mac, so with no SYNC_CLONE_REGISTRY a config other than this user's
# own ~/.claude reads none, as claude-sync does, and says the entry was not checked and why rather
# than asking whatever clone this Mac's real register names. The planted "real" register sits in a
# throwaway HOME and names this checkout, and the control runs as that home's own config to show it
# is reachable (L1).
FH="$WORK/realhome"; mkdir -p "$FH/.claude/hooks"
printf '%s\n' "$REPO" > "$FH/.claude-sync-clones"
cp "$HOME_FIX/hooks/test-rule-file-budget.sh" "$FH/.claude/hooks/"
cp "$HOME_FIX/CLAUDE.md" "$FH/.claude/CLAUDE.md"
bare='# Lessons\n\n## Proof over green\n\n- **L1. a rule that fits.** body\n- L2. an entry with the bold left off.\n'
printf "$bare" > "$HOME_FIX/LESSONS.md"
printf "$bare" > "$FH/.claude/LESSONS.md"
run_home() { # run_home <CLAUDE_HOME>  -> the hook on that home's LESSONS.md, HOME at the plant, no seam
  payload_for Edit "$1/LESSONS.md" | env -u SYNC_CLONE_REGISTRY HOME="$FH" CLAUDE_HOME="$1" bash "$HOOK" 2>&1
}
out="$(run_home "$HOME_FIX")"
says "a fixture config says the entry was not checked" "$out" "could not be checked"
says "and that its config is not this user's own" "$out" "not this user's own ~/.claude"
says "and names the seam that would let it ask" "$out" "SYNC_CLONE_REGISTRY"
out="$(run_home "$FH/.claude")"
says "control: this user's own config asks the clone its register names" "$out" "- **L"
case "$out" in
  *"not this user's own"*) check "control: and does not call itself a fixture" "it said: ${out:0:200}" ;;
  *) check "control: and does not call itself a fixture" ok ;;
esac

echo "lesson entry check: a byte that is not UTF-8 does not make it go quiet (claude-config#1900)"

# jq reads such a byte as U+FFFD, and python3 reading its stdin in text mode raised on it: the
# written file came back empty and the hook exited 0, the same quiet as a lesson with nothing wrong.
bad_byte_measured python-stdin "#1900 lesson-entry-check reading a byte that is not UTF-8" || true
printf '# Lessons\n\n## Proof over green\n\n- **L1. a rule that fits.** body\n- L2. an entry with the bold left off.\n' > "$HOME_FIX/LESSONS.md"
out="$(printf '{"tool_name":"Edit","tool_input":{"file_path":"%s","old_string":"a\xffb","new_string":"c"}}' "$HOME_FIX/LESSONS.md" \
  | LC_ALL="$BAD_BYTE_LOCALE" CLAUDE_HOME="$HOME_FIX" SYNC_CLONE_REGISTRY="$REG" bash "$HOOK" 2>&1)"
says "an Edit whose payload holds a byte that is not UTF-8 still has its lesson checked" "$out" '"decision":"block"'
says "and the refusal names the entry" "$out" "L2"
# The same byte in the lesson itself reaches the refusal's text, which is encoded by python3 too.
printf '# Lessons\n\n## Proof over green\n\n- **L1. a rule that fits.** body\n- L2. an entry \xff with the bold left off.\n' > "$HOME_FIX/LESSONS.md"
out="$(LC_ALL="$BAD_BYTE_LOCALE" run_hook Edit "$HOME_FIX/LESSONS.md")"
says "a malformed entry holding a byte that is not UTF-8 is still refused" "$out" '"decision":"block"'
sound
# A payload no reader can parse is not one naming no file.
out="$(printf 'not json, but it names %s/LESSONS.md' "$HOME_FIX" | CLAUDE_HOME="$HOME_FIX" SYNC_CLONE_REGISTRY="$REG" bash "$HOOK" 2>&1)"
says "a payload nothing can parse that names the lessons file says the check did not run" "$out" "LESSON CHECK DID NOT RUN"
out="$(printf 'not json at all' | CLAUDE_HOME="$HOME_FIX" SYNC_CLONE_REGISTRY="$REG" bash "$HOOK" 2>&1)"
silent "and one naming nothing of the kind says nothing" "$out"

echo
echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
