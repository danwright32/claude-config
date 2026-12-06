#!/usr/bin/env bash
# Tests for rule-files-changed.sh, the notice that this session's rule files have
# changed underneath it (claude-config#84).
#
# The thing worth proving is not that it can speak, but that it can stay quiet:
# a check that fires on every prompt is indistinguishable from one that has
# noticed something, and it would be ignored within a day (L36). So every scenario
# here asserts both states, and the silent ones run in the same fixture as the
# loud ones rather than in a tree where nothing could have been detected (L159).
set -uo pipefail

# Its own wall clock, and whatever it starts stopped with it however it ends (claude-config#465).
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
HOOK="$DIR/rule-files-changed.sh"

pass=0
fail=0
check() { # check <description> <result>   ("ok" passes, anything else is the failure text)
  if [[ "$2" == "ok" ]]; then
    pass=$((pass + 1))
  else
    fail=$((fail + 1))
    echo "FAIL: $1 ($2)"
  fi
}

TMPROOT="$(mktemp -d)"
trap 'rm -rf "$TMPROOT"' EXIT

# The baselines go in this run's own directory. Left in the shared temp dir they
# outlive the run, and the NEXT run of this suite would inherit them: its "first
# prompt is silent" check would then be answered by a baseline recorded minutes
# ago by a different process, which is a test passing for a reason nobody chose.
# Caught by running the suite twice (L2).
export CLAUDE_RULES_STATE_DIR="$TMPROOT/state"

RULES="$TMPROOT/dot-claude"
mkdir -p "$RULES"
cat > "$RULES/CLAUDE.md" <<'MD'
@RTK.md
@LESSONS-INDEX.md

# global rules
MD
printf 'rtk one\n' > "$RULES/RTK.md"
printf 'index one\n' > "$RULES/LESSONS-INDEX.md"

prompt() { # prompt <session-id>  -> runs the hook as a UserPromptSubmit would
  python3 - "${1:-session-one}" <<'PY' | CLAUDE_RULES_DIR="$RULES" bash "$HOOK" 2>/dev/null
import json, sys
print(json.dumps({"session_id": sys.argv[1], "cwd": ".", "prompt": "carry on"}))
PY
}

# ---------------------------------------------------------------------------
# The first prompt of a session takes the baseline and says nothing. There is
# nothing to report yet, and a notice here would fire in every session ever.
# ---------------------------------------------------------------------------
out1="$(prompt session-one)"
[ -z "$out1" ] \
  && check "the first prompt of a session is silent" ok \
  || check "the first prompt of a session is silent" "said: $out1"

# ---------------------------------------------------------------------------
# A rule file edited underneath the session is named, and only that one.
# ---------------------------------------------------------------------------
printf 'index two, with a new lesson\n' > "$RULES/LESSONS-INDEX.md"
out2="$(prompt session-one)"
grep -q "LESSONS-INDEX.md" <<< "$out2" \
  && check "an edited rule file is reported" ok \
  || check "an edited rule file is reported" "said: $out2"
grep -q "RTK.md" <<< "$out2" \
  && check "a file that did not change is not named" "named RTK.md too: $out2" \
  || check "a file that did not change is not named" ok
grep -q "new session" <<< "$out2" \
  && check "the notice says what to do about it" ok \
  || check "the notice says what to do about it" "said: $out2"

# ---------------------------------------------------------------------------
# ...once. The same divergence must not be reported again on the next prompt,
# and with nothing further changing the hook must be silent, which is what shows
# it distinguishes the two states rather than always firing.
# ---------------------------------------------------------------------------
out3="$(prompt session-one)"
[ -z "$out3" ] \
  && check "the same change is not reported twice" ok \
  || check "the same change is not reported twice" "said again: $out3"

# ...and a SECOND change still speaks, so being quiet above is not the hook
# having switched itself off for the session.
printf 'rtk two\n' > "$RULES/RTK.md"
out4="$(prompt session-one)"
grep -q "RTK.md" <<< "$out4" \
  && check "a later change is reported in its turn" ok \
  || check "a later change is reported in its turn" "said: $out4"

# ---------------------------------------------------------------------------
# A newly IMPORTED file, and a file that goes away, are both changes. Skipping a
# missing one would make its disappearance read exactly like nothing happening.
# ---------------------------------------------------------------------------
printf 'extra one\n' > "$RULES/EXTRA.md"
printf '@EXTRA.md\n%s\n' "$(cat "$RULES/CLAUDE.md")" > "$RULES/CLAUDE.md.new"
mv "$RULES/CLAUDE.md.new" "$RULES/CLAUDE.md"
out5="$(prompt session-one)"
grep -q "EXTRA.md" <<< "$out5" \
  && grep -q "CLAUDE.md" <<< "$out5" \
  && check "a newly imported file is reported with the file that imported it" ok \
  || check "a newly imported file is reported with the file that imported it" "said: $out5"

rm -f "$RULES/EXTRA.md"
out6="$(prompt session-one)"
grep -q "EXTRA.md" <<< "$out6" \
  && check "a rule file that disappears is reported" ok \
  || check "a rule file that disappears is reported" "said: $out6"

# ---------------------------------------------------------------------------
# Two sessions open at once each get their own baseline. A shared one would make
# the second session's first prompt report everything the first session saw.
# ---------------------------------------------------------------------------
out7="$(prompt session-two)"
[ -z "$out7" ] \
  && check "another session starts with its own baseline" ok \
  || check "another session starts with its own baseline" "said: $out7"
printf 'index three\n' > "$RULES/LESSONS-INDEX.md"
out8="$(prompt session-two)"
grep -q "LESSONS-INDEX.md" <<< "$out8" \
  && check "and is told about a change after its own start" ok \
  || check "and is told about a change after its own start" "said: $out8"

# ---------------------------------------------------------------------------
# A payload with nothing to identify the session cannot tell a first prompt from
# a later one, so it reports no change to the session and tells the person why,
# rather than inventing an answer in either direction. Told as a systemMessage
# (claude-config#1906): it used to be stderr, which Claude Code discards on exit 0.
# ---------------------------------------------------------------------------
noid_out="$(printf '{"cwd":"."}' | CLAUDE_RULES_DIR="$RULES" bash "$HOOK" 2>/dev/null)"
noid_err="$(printf '{"cwd":"."}' | CLAUDE_RULES_DIR="$RULES" bash "$HOOK" 2>&1 >/dev/null)"
. "$(dirname "$HOOK")/lib/hook-notice.sh"
noid_why="$(hook_notice_verdict "$noid_out" 'neither a session id nor a transcript path')"
case "$noid_out" in *hookSpecificOutput*|*"rules changed"*) noid_why="it handed the session something: $noid_out" ;; esac
[ -z "$noid_why" ] \
  && check "an unidentifiable session gets no notice of changed rules, and the person is told why" ok \
  || check "an unidentifiable session gets no notice of changed rules, and the person is told why" "$noid_why"
grep -q "neither a session id nor a transcript path" <<< "$noid_err" \
  && check "and it says why, rather than passing as a clean check" ok \
  || check "and it says why, rather than passing as a clean check" "stderr: $noid_err"

# ---------------------------------------------------------------------------
# A config directory that is not there at all is not this hook's problem to
# report, but it must not crash the prompt either.
# ---------------------------------------------------------------------------
gone_out="$(printf '{"session_id":"s","cwd":"."}' | CLAUDE_RULES_DIR="$TMPROOT/not-here" bash "$HOOK" 2>/dev/null)"
gone_code=$?
[ "$gone_code" -eq 0 ] && [ -z "$gone_out" ] \
  && check "a missing config directory exits cleanly and quietly" ok \
  || check "a missing config directory exits cleanly and quietly" "exit=$gone_code out=$gone_out"

# ---------------------------------------------------------------------------
# MODS (claude-config#1535). A session names its mods once, at its start, from
# CLAUDE_CODE_PLUGIN_DIRS, so a mod that arrives on disk later is not loaded in
# it until a new session. What this part reports is the set of mods: one added or
# removed. A CHANGED mod is reported only when a pull replaced it (#2514, below):
# an edit made by hand is nobody's record, and whoever made it knows.
# ---------------------------------------------------------------------------
MODHOME="$TMPROOT/mods-home"
mkdir -p "$MODHOME"
printf '# global rules\n' > "$MODHOME/CLAUDE.md"
mkmod() { # mkmod <name>: a mod folder as the sync names it, a manifest under .claude-plugin
  mkdir -p "$MODHOME/mods/$1/.claude-plugin" "$MODHOME/mods/$1/hooks"
  printf '{ "name": "%s" }\n' "$1" > "$MODHOME/mods/$1/.claude-plugin/plugin.json"
  printf 'export const register = () => {}\n' > "$MODHOME/mods/$1/hooks/register.ts"
}
mkmod alpha-mod
modprompt() { # modprompt <session-id>
  python3 - "$1" <<'PY' | CLAUDE_RULES_DIR="$MODHOME" bash "$HOOK" 2>/dev/null
import json, sys
print(json.dumps({"session_id": sys.argv[1], "cwd": ".", "prompt": "carry on"}))
PY
}

m1="$(modprompt mod-session)"
[ -z "$m1" ] \
  && check "#1535 the first prompt of a session with mods is silent" ok \
  || check "#1535 the first prompt of a session with mods is silent" "said: $m1"

# An edit by hand to a mod this session already loaded, with no pull: nothing
# records it, so this hook stays quiet (the #2514 checks below hold the pull case).
printf 'export const register = () => { return 2 }\n' > "$MODHOME/mods/alpha-mod/hooks/register.ts"
m2="$(modprompt mod-session)"
[ -z "$m2" ] \
  && check "#1535 an edit by hand to a mod the session loaded, with no pull, is not reported" ok \
  || check "#1535 an edit by hand to a mod the session loaded, with no pull, is not reported" "said: $m2"

# A mod that arrives after the session started is not loaded in it.
mkmod beta-mod
m3="$(modprompt mod-session)"
grep -q "beta-mod" <<< "$m3" \
  && check "#1535 a mod added after the session started is named" ok \
  || check "#1535 a mod added after the session started is named" "said: $m3"
grep -q "alpha-mod" <<< "$m3" \
  && check "#1535 and a mod that was there all along is not" "named alpha-mod too: $m3" \
  || check "#1535 and a mod that was there all along is not" ok
grep -q "not loaded" <<< "$m3" && grep -q "new session" <<< "$m3" \
  && check "#1535 the notice says this session has not loaded it and a new session does" ok \
  || check "#1535 the notice says this session has not loaded it and a new session does" "said: $m3"
grep -q "rule files" <<< "$m3" \
  && check "#1535 and it is not worded as a rule file change" "said: $m3" \
  || check "#1535 and it is not worded as a rule file change" ok

m4="$(modprompt mod-session)"
[ -z "$m4" ] \
  && check "#1535 the same added mod is not reported twice" ok \
  || check "#1535 the same added mod is not reported twice" "said again: $m4"

# A folder with no manifest is not a mod: the sync does not name it in
# CLAUDE_CODE_PLUGIN_DIRS either, so no session would load it.
mkdir -p "$MODHOME/mods/half-made/hooks"
printf 'x\n' > "$MODHOME/mods/half-made/hooks/register.ts"
m5="$(modprompt mod-session)"
[ -z "$m5" ] \
  && check "#1535 a folder with no manifest is not reported as a mod" ok \
  || check "#1535 a folder with no manifest is not reported as a mod" "said: $m5"

# A mod removed from disk is named too, in words of its own.
rm -rf "$MODHOME/mods/alpha-mod"
m6="$(modprompt mod-session)"
grep -q "alpha-mod" <<< "$m6" && grep -q "removed" <<< "$m6" \
  && check "#1535 a mod removed from disk is named as removed" ok \
  || check "#1535 a mod removed from disk is named as removed" "said: $m6"

# A rule file and a mod changing before one prompt are both said, each in its own words.
mkmod gamma-mod
printf '# global rules, edited\n' > "$MODHOME/CLAUDE.md"
m7="$(modprompt mod-session)"
grep -q "gamma-mod" <<< "$m7" && grep -q "CLAUDE.md" <<< "$m7" \
  && check "#1535 a rule file and a mod changing together are both reported" ok \
  || check "#1535 a rule file and a mod changing together are both reported" "said: $m7"

# ---------------------------------------------------------------------------
# A MOD CLAUDE-SYNC REPLACED UNDER A SESSION THAT LOADED IT (claude-config#2514). A headless session
# reloads no mod by default (measured on 2.1.322), and the binary shows an interactive one holding,
# pausing or refusing a reload (read, not measured; README "Mods"), so a session can go on running
# the code it started with and nothing says so. A pull records each mod it replaced (lib/mods-replaced.sh), and
# the session is told, once per replacement, to run /reload-plugins. An edit made by hand, with no
# pull, is still left alone (the #1535 check above): nothing records it, and whoever made it knows.
# ---------------------------------------------------------------------------
. "$DIR/lib/mods-replaced.sh"
pull_replaced() { # pull_replaced <stamp> <mod>...: what a pull's mirror records for these mods
  local stamp="$1" m; shift
  : > "$TMPROOT/applied.list"
  for m in "$@"; do printf 'updated\tmods/%s/hooks/register.ts\n' "$m" >> "$TMPROOT/applied.list"; done
  mods_replaced_note "$MODHOME" "$TMPROOT/applied.list" "$stamp"
}
modstart() { # modstart <session-id>: the SessionStart call, where the baseline is taken
  python3 - "$1" <<'PY' | CLAUDE_RULES_DIR="$MODHOME" bash "$HOOK" >/dev/null 2>&1
import json, sys
print(json.dumps({"session_id": sys.argv[1], "cwd": ".", "hook_event_name": "SessionStart", "source": "startup"}))
PY
}
modstart rs-session
r0="$(modprompt rs-session)"
[ -z "$r0" ] \
  && check "#2514 the first prompt, with nothing replaced, is silent" ok \
  || check "#2514 the first prompt, with nothing replaced, is silent" "said: $r0"

pull_replaced s1 gamma-mod
r1="$(modprompt rs-session)"
grep -q "gamma-mod" <<< "$r1" && grep -q "/reload-plugins" <<< "$r1" \
  && check "#2514 a mod a pull replaced under the session is named, with /reload-plugins" ok \
  || check "#2514 a mod a pull replaced under the session is named, with /reload-plugins" "said: $r1"
grep -q "beta-mod" <<< "$r1" \
  && check "#2514 and a loaded mod the pull did not touch is not" "named beta-mod too: $r1" \
  || check "#2514 and a loaded mod the pull did not touch is not" ok
grep -q "arrived" <<< "$r1" \
  && check "#2514 and it is not worded as a mod arriving" "said: $r1" \
  || check "#2514 and it is not worded as a mod arriving" ok

r2="$(modprompt rs-session)"
[ -z "$r2" ] \
  && check "#2514 the same replacement is said once, not on every prompt" ok \
  || check "#2514 the same replacement is said once, not on every prompt" "said again: $r2"

pull_replaced s2 gamma-mod
r3="$(modprompt rs-session)"
grep -q "gamma-mod" <<< "$r3" && grep -q "/reload-plugins" <<< "$r3" \
  && check "#2514 a second pull replacing it again is said again" ok \
  || check "#2514 a second pull replacing it again is said again" "said: $r3"

# A mod that arrived in the same pull was never loaded here: it is named as arrived, and the
# session is not sent to /reload-plugins, which would load nothing for it. The notice names the
# command only to rule it out (the #4517 cases below hold that half).
mkmod delta-mod
pull_replaced s3 delta-mod
r4="$(modprompt rs-session)"
grep -q "delta-mod" <<< "$r4" && grep -q "arrived" <<< "$r4" \
  && check "#2514 a mod arriving in a pull is named as arrived" ok \
  || check "#2514 a mod arriving in a pull is named as arrived" "said: $r4"
grep -q "Run /reload-plugins" <<< "$r4" \
  && check "#2514 and is not told to reload, since this session never loaded it" "said: $r4" \
  || check "#2514 and is not told to reload, since this session never loaded it" ok

# A session that started after the pull loaded the new code: the record it started with is its
# baseline, so it is told nothing.
modstart rs-later
r5="$(modprompt rs-later)"
[ -z "$r5" ] \
  && check "#2514 a session started after the pull is not told about it" ok \
  || check "#2514 a session started after the pull is not told about it" "said: $r5"

# A replaced mod that is then removed is said as removed, never as one to reload.
pull_replaced s4 beta-mod
rm -rf "$MODHOME/mods/beta-mod"
r6="$(modprompt rs-later)"
grep -q "beta-mod" <<< "$r6" && grep -q "removed" <<< "$r6" \
  && check "#2514 a replaced mod since removed is named as removed" ok \
  || check "#2514 a replaced mod since removed is named as removed" "said: $r6"
grep -q "/reload-plugins" <<< "$r6" \
  && check "#2514 and not as one to reload" "said: $r6" \
  || check "#2514 and not as one to reload" ok

# A config directory with no mods folder at all has nothing to report and must not crash.
nomods="$(printf '{"session_id":"no-mods","cwd":"."}' | CLAUDE_RULES_DIR="$RULES" bash "$HOOK" 2>&1)"
nomods_code=$?
[ "$nomods_code" -eq 0 ] && [ -z "$nomods" ] \
  && check "#1535 a config directory with no mods folder is quiet" ok \
  || check "#1535 a config directory with no mods folder is quiet" "exit=$nomods_code out=$nomods"

# ---------------------------------------------------------------------------
# THE BASELINE IS TAKEN AT SESSION START (claude-config#1544). A session loads its
# rule files and names its mods when it starts, not at its first prompt, so a rule
# file changed or a mod added in between was loaded in its EARLIER state and must be
# reported. The first prompt stays the fallback for a session with no start record.
# ---------------------------------------------------------------------------
START="$TMPROOT/start-home"
mkdir -p "$START"
cat > "$START/CLAUDE.md" <<'MD'
@RTK.md

# global rules
MD
printf 'rtk one\n' > "$START/RTK.md"
smod() { # smod <name>: a mod folder under the start fixture
  mkdir -p "$START/mods/$1/.claude-plugin"
  printf '{ "name": "%s" }\n' "$1" > "$START/mods/$1/.claude-plugin/plugin.json"
}
smod first-mod
# The Claude Code process a run belongs to is SET here, through the hook's seam, rather than read
# from this suite's own process tree: one process unless a case names another (claude-config#1684).
# The session's folder is this run's own, outside any checkout: a start also asks whether the project
# checkout there is behind origin on its rule files (claude-config#1939), and "." would put that
# question to whatever repository this suite was run from, so the quiet starts below would pass or
# fail on the state of a real checkout (L2). test-project-rules-behind.sh drives that half.
event() { # event <session-id> <hook_event_name> [source] -> stdout of one run. EVHOME names another fixture.
  python3 - "$1" "$2" "${3:-}" "$TMPROOT" <<'PY' | CLAUDE_RULES_PROCESS="${PROC:-4242}" CLAUDE_RULES_DIR="${EVHOME:-$START}" bash "$HOOK" 2>/dev/null
import json, sys
d = {"session_id": sys.argv[1], "cwd": sys.argv[4], "hook_event_name": sys.argv[2]}
if sys.argv[2] == "SessionStart":
    d["source"] = sys.argv[3]
else:
    d["prompt"] = "carry on"
print(json.dumps(d))
PY
}

s1="$(event start-session SessionStart startup)"
[ -z "$s1" ] \
  && check "#1544 session start says nothing, it only records" ok \
  || check "#1544 session start says nothing, it only records" "said: $s1"

printf 'rtk changed before the first prompt\n' > "$START/RTK.md"
smod late-mod
s2="$(event start-session UserPromptSubmit)"
grep -q "RTK.md" <<< "$s2" \
  && check "#1544 a rule file changed between start and the first prompt is reported" ok \
  || check "#1544 a rule file changed between start and the first prompt is reported" "said: $s2"
grep -q "late-mod" <<< "$s2" \
  && check "#1544 a mod added between start and the first prompt is reported" ok \
  || check "#1544 a mod added between start and the first prompt is reported" "said: $s2"
grep -q "first-mod" <<< "$s2" \
  && check "#1544 and a mod there at start is not" "named first-mod too: $s2" \
  || check "#1544 and a mod there at start is not" ok

# A resumed or compacted session is the SAME session: Claude Code runs SessionStart
# again with source resume or compact. Neither speaks there: the next prompt is
# where any notice is said.
#
# The two baselines part company there (claude-config#1580). Claude Code RE-READS the
# rule files at a compaction and at a resume (measured on the real engine by
# tests/test-rule-files-reload.sh: after either, the model is sent the copy on disk
# then, and after a resume a note that it replaces the earlier copy), so the rule file
# baseline moves to what is on disk then, and a change made before it is not reported:
# saying "the older copy is in this session's context" would by then be false (L11).
# Mods are NOT renamed at a compaction (a process names them once), so the mods
# baseline is kept, and a mod that arrived before it is still reported.
for src in resume compact; do
  sid="kept-$src"
  event "$sid" SessionStart startup >/dev/null
  printf 'rtk before %s\n' "$src" > "$START/RTK.md"
  smod "mod-before-$src"
  r1="$(event "$sid" SessionStart "$src")"
  [ -z "$r1" ] \
    && check "#1544 a $src start is silent" ok \
    || check "#1544 a $src start is silent" "said: $r1"
  r2="$(event "$sid" UserPromptSubmit)"
  grep -q "RTK.md" <<< "$r2" \
    && check "#1580 a $src re-reads the rule files, so a rule file changed before it is not reported" "said: $r2" \
    || check "#1580 a $src re-reads the rule files, so a rule file changed before it is not reported" ok
  grep -q "mod-before-$src" <<< "$r2" \
    && check "#1580 a $src keeps the mods baseline, so a mod added before it is still reported" ok \
    || check "#1580 a $src keeps the mods baseline, so a mod added before it is still reported" "said: $r2"
  r3="$(event "$sid" UserPromptSubmit)"
  [ -z "$r3" ] \
    && check "#1544 and reported once, after a $src as before it" ok \
    || check "#1544 and reported once, after a $src as before it" "said again: $r3"
  # And a rule file changed AFTER the reload is reported as before: the re-seed moves
  # the baseline, it does not stop the comparison.
  printf 'rtk after %s\n' "$src" > "$START/RTK.md"
  r4="$(event "$sid" UserPromptSubmit)"
  grep -q "RTK.md" <<< "$r4" \
    && check "#1580 a rule file changed after a $src is still reported" ok \
    || check "#1580 a rule file changed after a $src is still reported" "said: $r4"
done

# A start from scratch that finds a record (a reused session id) keeps it, as #1544 made
# it: only a compaction and a resume are measured to re-read the files.
event kept-startup SessionStart startup >/dev/null
printf 'rtk before a second startup\n' > "$START/RTK.md"
event kept-startup SessionStart startup >/dev/null
ks="$(event kept-startup UserPromptSubmit)"
grep -q "RTK.md" <<< "$ks" \
  && check "#1580 a startup that finds a record keeps the rule file baseline" ok \
  || check "#1580 a startup that finds a record keeps the rule file baseline" "said: $ks"

# A resume in a NEW PROCESS names its mods afresh (claude-config#1684, measured on the real engine
# by tests/test-rule-files-reload.sh: `claude --resume` in a new process loaded a mod that arrived
# after the session started, and listed it in its own init line). So there the mods baseline moves
# to what is on disk, and a mod that arrived before it is not reported; one arriving after it still
# is. The process is the hook's parent, which the same measurement showed is Claude Code itself:
# the same at a session's start, its compaction and its /clear, another at a resume by a new process.
event new-proc SessionStart startup >/dev/null
smod mod-before-new-process
np1="$(PROC=5151 event new-proc SessionStart resume)"
[ -z "$np1" ] \
  && check "#1684 a resume in a new process is silent at its start" ok \
  || check "#1684 a resume in a new process is silent at its start" "said: $np1"
np2="$(PROC=5151 event new-proc UserPromptSubmit)"
grep -q "mod-before-new-process" <<< "$np2" \
  && check "#1684 a resume in a new process loads a mod that arrived before it, so it is not reported" "said: $np2" \
  || check "#1684 a resume in a new process loads a mod that arrived before it, so it is not reported" ok
smod mod-after-new-process
np3="$(PROC=5151 event new-proc UserPromptSubmit)"
grep -q "mod-after-new-process" <<< "$np3" \
  && check "#1684 and a mod arriving after that resume is still reported" ok \
  || check "#1684 and a mod arriving after that resume is still reported" "said: $np3"
# A baseline with no process recorded beside it (taken before this hook recorded one) cannot say
# whether a resume is a new process, so it is kept, as before.
event no-proc SessionStart startup >/dev/null
rm -f "$CLAUDE_RULES_STATE_DIR/claude-mods-$(printf %s no-proc | shasum | cut -c1-12).process"
smod mod-before-unknown-process
nu="$(PROC=6161 event no-proc SessionStart resume; PROC=6161 event no-proc UserPromptSubmit)"
grep -q "mod-before-unknown-process" <<< "$nu" \
  && check "#1684 a resume whose first process was not recorded keeps the mods baseline" ok \
  || check "#1684 a resume whose first process was not recorded keeps the mods baseline" "said: $nu"

# A resume with no record at all (a session from before this hook, or a temp
# directory cleared since) takes its baseline there, so its first prompt is quiet.
event never-recorded SessionStart resume >/dev/null
nr="$(event never-recorded UserPromptSubmit)"
[ -z "$nr" ] \
  && check "#1544 a resume with no record takes its baseline then" ok \
  || check "#1544 a resume with no record takes its baseline then" "said: $nr"

# ---------------------------------------------------------------------------
# EVERY STATE THE MODS NOTICE REPORTS NAMES A STEP THAT WORKS IN IT (claude-config#4517).
# /reload-plugins reloads a mod this session's process loaded when it started. It loads nothing
# for a mod that arrived afterwards, which only a new process (a new session, or a resume in one)
# loads. So the hook keeps what the process loaded in a record of its own, taken at a start and
# never moved by a notice, and each state below is driven from one session and held to its remedy.
# The fixture is this section's own, so the cases above cannot move its records.
# ---------------------------------------------------------------------------
TRUTH="$TMPROOT/truth-home"
mkdir -p "$TRUTH"
printf '# global rules\n' > "$TRUTH/CLAUDE.md"
tmod() { # tmod <name>: a mod folder under this section's fixture
  mkdir -p "$TRUTH/mods/$1/.claude-plugin"
  printf '{ "name": "%s" }\n' "$1" > "$TRUTH/mods/$1/.claude-plugin/plugin.json"
}
tev() { EVHOME="$TRUTH" event "$@"; } # tev <session-id> <hook_event_name> [source], PROC as event reads it
tpull() { # tpull <stamp> <mod>...: what a pull's mirror records for these mods
  local stamp="$1" m; shift
  : > "$TMPROOT/truth-applied.list"
  for m in "$@"; do printf 'updated\tmods/%s/hooks/register.ts\n' "$m" >> "$TMPROOT/truth-applied.list"; done
  mods_replaced_note "$TRUTH" "$TMPROOT/truth-applied.list" "$stamp"
}
says() { # says <description> <text> <words>...: every one is in the text
  local d="$1" t="$2" p; shift 2
  for p in "$@"; do grep -q -F -e "$p" <<< "$t" || { check "$d" "lacks \"$p\", said: $t"; return; }; done
  check "$d" ok
}
never() { # never <description> <text> <words>...: none of them is in the text
  local d="$1" t="$2" p; shift 2
  for p in "$@"; do grep -q -F -e "$p" <<< "$t" && { check "$d" "holds \"$p\", said: $t"; return; }; done
  check "$d" ok
}
loaded_record() { printf '%s/claude-mods-%s.loaded' "$CLAUDE_RULES_STATE_DIR" "$(printf %s "$1" | shasum | cut -c1-12)"; }
# The two ways a notice can name the command: sending the session to it, and ruling it out.
RUN_RELOAD="Run /reload-plugins"
NO_RELOAD="/reload-plugins will not load"

tmod kept-mod
tmod steady-mod
PROC=7001 tev truth SessionStart startup >/dev/null
TRUTH_LOADED="$(loaded_record truth)"
grep -q -x "kept-mod" "$TRUTH_LOADED" 2>/dev/null && grep -q -x "steady-mod" "$TRUTH_LOADED" 2>/dev/null \
  && check "#4517 a session start records the mods its process loaded, in a file of its own" ok \
  || check "#4517 a session start records the mods its process loaded, in a file of its own" "read: $(cat "$TRUTH_LOADED" 2>&1)"
cp "$TRUTH_LOADED" "$TMPROOT/truth-loaded.at-start" 2>/dev/null

# REPLACED: a mod the process loaded, replaced by a pull. A reload loads the new version.
tpull t1 kept-mod
t1="$(PROC=7001 tev truth UserPromptSubmit)"
says "#4517 replaced: a loaded mod a pull replaced is sent to /reload-plugins" "$t1" "kept-mod" "$RUN_RELOAD"
never "#4517 replaced: and the command is not ruled out for it" "$t1" "$NO_RELOAD" "steady-mod"

# ARRIVED: a mod that came after the process started. Only a new process loads it.
tmod late-mod
t2="$(PROC=7001 tev truth UserPromptSubmit)"
says "#4517 arrived: a mod that arrived after the start is named with a new session or a resume, and /reload-plugins is ruled out" "$t2" "late-mod" "arrived" "not loaded" "new session" "resume" "$NO_RELOAD"
never "#4517 arrived: and the session is not sent to /reload-plugins" "$t2" "$RUN_RELOAD" "kept-mod"

# ARRIVED THEN REPLACED: the notice about its arrival must not have counted it as loaded.
tpull t2 late-mod
t3="$(PROC=7001 tev truth UserPromptSubmit)"
says "#4517 arrived then replaced: a mod that arrived after the start and is then replaced is still reported as not loaded, with a new session or a resume" "$t3" "late-mod" "not loaded" "new session" "resume" "$NO_RELOAD"
never "#4517 arrived then replaced: and the session is not sent to /reload-plugins, nor told it loaded the mod" "$t3" "$RUN_RELOAD" "after this session loaded them"
t3q="$(PROC=7001 tev truth UserPromptSubmit)"
[ -z "$t3q" ] \
  && check "#4517 arrived then replaced: said once, not on every prompt" ok \
  || check "#4517 arrived then replaced: said once, not on every prompt" "said again: $t3q"

# ... AND REPLACED AGAIN: a notice never stops reporting a mod the session has not loaded.
tpull t3 late-mod
t4="$(PROC=7001 tev truth UserPromptSubmit)"
says "#4517 arrived then replaced twice: each later pull reports it as not loaded again" "$t4" "late-mod" "not loaded" "$NO_RELOAD"
never "#4517 arrived then replaced twice: and never as one to reload" "$t4" "$RUN_RELOAD"

# One pull replacing a loaded mod and one that arrived later: each on a line with its own remedy.
tpull t4 kept-mod late-mod
t5="$(PROC=7001 tev truth UserPromptSubmit)"
says "#4517 one pull, both kinds: the loaded mod's line sends the session to /reload-plugins" "$(grep -F -e "kept-mod" <<< "$t5")" "$RUN_RELOAD"
never "#4517 one pull, both kinds: and that line does not name the mod that arrived later" "$(grep -F -e "kept-mod" <<< "$t5")" "late-mod"
says "#4517 one pull, both kinds: the later mod's line rules /reload-plugins out" "$(grep -F -e "late-mod" <<< "$t5")" "$NO_RELOAD" "resume"
never "#4517 one pull, both kinds: and does not send the session to it" "$(grep -F -e "late-mod" <<< "$t5")" "$RUN_RELOAD"

# REMOVED: a loaded mod taken off disk. No command reloads what is gone.
rm -rf "$TRUTH/mods/kept-mod"
t6="$(PROC=7001 tev truth UserPromptSubmit)"
says "#4517 removed: a loaded mod removed from disk is named as removed, with a new session" "$t6" "kept-mod" "removed" "new session"
never "#4517 removed: and no reload is named for it" "$t6" "/reload-plugins"

# REMOVED THEN BACK: the process named this mod at its start, so a reload loads the copy on disk.
tmod kept-mod
t7="$(PROC=7001 tev truth UserPromptSubmit)"
says "#4517 removed then back: a loaded mod that is on disk again is sent to /reload-plugins" "$t7" "kept-mod" "on disk again" "$RUN_RELOAD"
never "#4517 removed then back: and is not said to have arrived after the start" "$t7" "arrived" "$NO_RELOAD"

# ARRIVED THEN REMOVED: nothing of it ever ran here, so there is nothing to do and nothing to reload.
rm -rf "$TRUTH/mods/late-mod"
t8="$(PROC=7001 tev truth UserPromptSubmit)"
says "#4517 arrived then removed: a mod never loaded here that is removed again is said as never loaded" "$t8" "late-mod" "removed" "never loaded"
never "#4517 arrived then removed: and no reload is named, nor anything said to be still running" "$t8" "/reload-plugins" "may still be running"

# ... AND BACK: it was never loaded, so it has arrived again, and a reload still loads nothing.
tmod late-mod
t9="$(PROC=7001 tev truth UserPromptSubmit)"
says "#4517 arrived, removed, back: a mod never loaded here that returns is named as arrived, with /reload-plugins ruled out" "$t9" "late-mod" "arrived" "not loaded" "$NO_RELOAD"
never "#4517 arrived, removed, back: and the session is not sent to /reload-plugins" "$t9" "$RUN_RELOAD"

# The record of what the process loaded was moved by none of those notices.
cmp -s "$TRUTH_LOADED" "$TMPROOT/truth-loaded.at-start" \
  && check "#4517 no notice rewrites the record of what the process loaded" ok \
  || check "#4517 no notice rewrites the record of what the process loaded" "now: $(tr '\n' ' ' < "$TRUTH_LOADED" 2>&1), at the start: $(tr '\n' ' ' < "$TMPROOT/truth-loaded.at-start" 2>&1)"

# A COMPACTION cuts the earlier notice out of the session's context while the mod is still not
# loaded, so the first prompt after one says it again, once. A compaction with every mod loaded
# says nothing.
PROC=7001 tev truth SessionStart compact >/dev/null
t10="$(PROC=7001 tev truth UserPromptSubmit)"
says "#4517 after a compaction: a mod still not loaded is said again, with /reload-plugins ruled out" "$t10" "late-mod" "not loaded" "$NO_RELOAD" "resume"
never "#4517 after a compaction: and no loaded mod is named, nor any reload asked for" "$t10" "kept-mod" "steady-mod" "$RUN_RELOAD"
t10q="$(PROC=7001 tev truth UserPromptSubmit)"
[ -z "$t10q" ] \
  && check "#4517 after a compaction: said once, not on every prompt" ok \
  || check "#4517 after a compaction: said once, not on every prompt" "said again: $t10q"

# A RESUME IN A NEW PROCESS loads it, so the record moves there, and a later pull is a reload's job.
PROC=7002 tev truth SessionStart resume >/dev/null
grep -q -x "late-mod" "$TRUTH_LOADED" 2>/dev/null \
  && check "#4517 a resume in a new process records the mods that process loaded" ok \
  || check "#4517 a resume in a new process records the mods that process loaded" "read: $(tr '\n' ' ' < "$TRUTH_LOADED" 2>&1)"
tpull t5 late-mod
t11="$(PROC=7002 tev truth UserPromptSubmit)"
says "#4517 after a resume in a new process: the mod it loaded there, replaced by a pull, is sent to /reload-plugins" "$t11" "late-mod" "$RUN_RELOAD"
never "#4517 after a resume in a new process: and the command is no longer ruled out for it" "$t11" "$NO_RELOAD"
PROC=7002 tev truth SessionStart compact >/dev/null
t12="$(PROC=7002 tev truth UserPromptSubmit)"
[ -z "$t12" ] \
  && check "#4517 a compaction with every mod loaded says nothing" ok \
  || check "#4517 a compaction with every mod loaded says nothing" "said: $t12"

# NO RECORD: a session with no start record (started before the record was kept, or whose temp
# folder was cleared) cannot be told which case it is in. It is not guessed: the notice says so,
# gives the session the way to tell, and names the step that works either way.
tu0="$(PROC=7003 tev truth-unrecorded UserPromptSubmit)"
[ -z "$tu0" ] && [ ! -e "$(loaded_record truth-unrecorded)" ] \
  && check "#4517 no record: a first prompt takes the baseline and writes no record of what was loaded" ok \
  || check "#4517 no record: a first prompt takes the baseline and writes no record of what was loaded" "said: $tu0, record: $(cat "$(loaded_record truth-unrecorded)" 2>&1)"
tpull t6 steady-mod
tu1="$(PROC=7003 tev truth-unrecorded UserPromptSubmit)"
says "#4517 no record: a replaced mod is named with what is not known and the step that works either way" "$tu1" "steady-mod" "no record" "new session" "resume" "either way"
never "#4517 no record: and the session is not sent to /reload-plugins as if it had loaded the mod" "$tu1" "$RUN_RELOAD" "after this session loaded them"
[ ! -e "$(loaded_record truth-unrecorded)" ] \
  && check "#4517 no record: and that notice writes none" ok \
  || check "#4517 no record: and that notice writes none" "record: $(cat "$(loaded_record truth-unrecorded)" 2>&1)"
# A mod that appears with no record is one that arrived late or one the process loaded that was
# removed and put back, and nothing says which. So it is not said to have arrived, and
# /reload-plugins is ruled out only for the case where its tools are not in the session.
rm -rf "$TRUTH/mods/steady-mod"
PROC=7003 tev truth-unrecorded UserPromptSubmit >/dev/null
tmod steady-mod
tu2="$(PROC=7003 tev truth-unrecorded UserPromptSubmit)"
says "#4517 no record: a mod removed and put back is named with what is not known, how to tell and the step that works either way" "$tu2" "steady-mod" "no record" "If their tools are in this session" "new session" "resume" "either way"
never "#4517 no record: and it is not said as fact to have arrived after the start, nor is the session sent to /reload-plugins" "$tu2" "arrived on disk after this session started" "and this session has not loaded them" "$RUN_RELOAD"
tmod fresh-mod
tu3="$(PROC=7003 tev truth-unrecorded UserPromptSubmit)"
says "#4517 no record: a mod that appears for the first time is named the same way" "$tu3" "fresh-mod" "no record" "not loaded" "new session" "resume" "either way"
never "#4517 no record: and neither case is stated as the fact" "$tu3" "arrived on disk after this session started" "$RUN_RELOAD"

# Wired: the hook is in BOTH events of the hooks block that ships, or the start
# record above is never written on a real Mac and only the fallback runs (L3).
. "$DIR/lib/settings-file.sh"
SETTINGS="$(hook_settings_file "$DIR/..")"
wired="$(python3 - "$SETTINGS" <<'PY' 2>&1
import json, sys
d = json.load(open(sys.argv[1]))["hooks"]
for ev in ("SessionStart", "UserPromptSubmit"):
    hit = any("/hooks/rule-files-changed.sh" in h.get("command", "")
              for m in d.get(ev, []) for h in m.get("hooks", []))
    print("%s=%s" % (ev, "yes" if hit else "no"))
PY
)"
grep -q "SessionStart=yes" <<< "$wired" && grep -q "UserPromptSubmit=yes" <<< "$wired" \
  && check "#1544 the hook is wired to SessionStart and UserPromptSubmit" ok \
  || check "#1544 the hook is wired to SessionStart and UserPromptSubmit" "read: $wired"

echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
