# shellcheck shell=bash

# fn_drive <code> <file> [args...]: what `bash -c '<code>' _ <file> [args...]` did for a function file
# this suite extracts from claude-sync at run time, with the code written into a driver in this suite's
# scratch and run as its own process, handed that file first and the rest after it. Sourcing a file
# made at run time names a path the Slack drafts gate cannot work out, and it refuses that
# (claude-config#2538). Never beside the file: it can be a library in the checkout's own payload,
# which the sync carries.
fn_drive(){
  local code="$1" drv rc
  shift
  drv="$(mktemp "$SUITE_SCRATCH_HOME/claude-sync-suite-work.XXXXXXXX")" || return 1
  printf '%s\n' "$code" > "$drv"
  bash "$drv" "$@"; rc=$?
  rm -f "$drv"
  return "$rc"
}

# The suite's own mtime reader. Deliberately NOT claude-sync's, though the two do the same thing:
# a test that measures with the code under test can only confirm that code agrees with itself, so
# a broken reader would move both sides of every comparison together and nothing would notice
# (L70). That the two agree is a separate and much weaker claim, and it is checked once, on its own.
_suite_mtime(){   # path -> unix timestamp, or nothing
  local m
  m="$(stat -c %Y "$1" 2>/dev/null || stat -f %m "$1" 2>/dev/null || true)"
  case "$m" in ''|*[!0-9]*) return 0 ;; esac
  printf '%s\n' "$m"
}

PASS=0; FAIL=0
ok()   { PASS=$((PASS+1)); echo "  ok: $1"; }
bad()  { FAIL=$((FAIL+1)); echo "FAIL: $1"; }

# This file's `check` EVALS its second argument. payload/hooks/test-run-all-tests.sh defines a
# `check` of its own that COMPARES its second argument against the literal string `ok`. Same name,
# opposite meaning, one repo, and a shared name is read as evidence of shared behaviour so the two
# are never compared (L263).
#
# Walked into on 2026-08-30: a case block written in the runner suite's convention was pasted here,
# so `check "..." "out=$st_empty"` handed a page of captured suite output to `eval`. It RAN,
# produced a confusing failure inside an unrelated helper, and killed the run with
# `line 1906: $1: unbound variable`, which names the `bad()` helper rather than anything to do with
# the mistake. The failure mode of the paste is arbitrary execution of captured output, not a wrong
# answer, which is why this refuses rather than merely reporting.
#
# Refused by SHAPE, at the moment the mistake is written, rather than by renaming 1,300 call sites:
# the other convention's second argument is either the bare word `ok` or a failure message, and a
# message is overwhelmingly `something=value` or prose. Neither is ever how an expression starts.
check(){
  if ! check_expr_shape "$2"; then
    bad "$1 ($CHECK_SHAPE_WHY)"
    return 0
  fi
  if eval "$2"; then ok "$1"; else bad "$1 (expr: $2)"; fi
}

# Is this second argument shaped like an EXPRESSION this file can eval, rather than like the other
# suite's result argument? Sets CHECK_SHAPE_WHY and returns 1 when it is not.
#
# A predicate rather than inline, so the probes below can watch it give BOTH answers without
# failing the suite to do it (L1, L151).
#
# Refusing a leading `word=` was the first rule here and it was WRONG: an environment prefix is
# exactly that shape, and this file writes `check "..." "CLAUDE_HOME=... bash ... pull"`
# constantly. It rejected seven legitimate checks on the first full run. A rule that describes the
# mistake must not also describe the commonest correct form (L104: a filter is tested against what
# it has to PRESERVE, not only against what it has to catch).
#
# What is left is unambiguous, and it is the dangerous half: `eval` on captured output is arbitrary
# execution rather than a wrong answer.
CHECK_SHAPE_WHY=""
check_expr_shape(){   # $1 = the expression
  CHECK_SHAPE_WHY=""
  case "$1" in
    ok)
      CHECK_SHAPE_WHY="this suite EVALS the second argument of each of its checks; 'ok' is test-run-all-tests.sh's convention. Write the expression itself, or use that suite's form there."
      return 1 ;;
  esac
  if ! bash -n -c "$1" 2>/dev/null; then
    CHECK_SHAPE_WHY="that is not a shell expression bash can parse, so it was NOT run. This suite EVALS the second argument of each of its checks; test-run-all-tests.sh's compares it against 'ok'. If you pasted a captured message here, write the expression instead."
    return 1
  fi
  return 0
}

# ---- assert that ONE line carries several facts (#74) ----
# The correct form for an assertion over a command's whole output, made the SHORT form. Every
# family the #55 scan bans is a way of asking for several facts and accepting them from different
# places: two greps over one blob answered by two unrelated lines, a filename found in a change
# report that lists filenames anyway, a common word found in routine chatter. Narrowing line by
# line makes all three unwritable here.
#
# Two patterns MINIMUM. One pattern is the weak form itself, and letting it through a helper would
# hide it from the scan (which reads printf-and-grep segments), so the ceilings at zero would go on
# reading as clean while the shape came back through the front door. Patterns are ERE.
line_has(){   # $1 = captured output   $2.. = patterns that must ALL appear on ONE line
  local _lh_out="$1"; shift
  if [ "$#" -lt 2 ]; then
    echo "line_has: needs at least two patterns; one pattern is the weak form this exists to replace, use grep for that" >&2
    return 2
  fi
  # Empty output must REFUSE rather than pass by matching nothing (L98).
  [ -n "$_lh_out" ] || return 1
  local _lh_cur="$_lh_out" _lh_p
  for _lh_p in "$@"; do
    _lh_cur="$(printf '%s\n' "$_lh_cur" | grep -E -- "$_lh_p")" || return 1
    [ -n "$_lh_cur" ] || return 1
  done
  [ -n "$_lh_cur" ]
}

# out_lacks <captured output> <ERE> [i] : true when the output does NOT match.
#
# Two hazards in one helper, because the four call sites below had both.
#
# First, `printf %s "$out" | grep -q PATTERN` under `set -o pipefail` can report a
# failure that never happened: grep -q leaves on its first match, printf is killed by
# SIGPIPE, and the pipeline takes its status. Measured on this hardware by
# test-pipefail-shortcircuit.sh: exit 141 over a 3.7MB producer while a direct read of
# the same content found the match, clean at 64KB and firing at 256KB. A herestring
# has no producer process to kill, so there is nothing for SIGPIPE to reach.
#
# Second, and worse for a NEGATED check, empty output makes the match fail and the
# negation therefore succeed, so the assertion passes while proving nothing about a
# message that was never produced (L98). Empty output refuses here instead, and says
# so, because a vacuous pass on "no line claims X" is indistinguishable from the line
# genuinely being absent.
out_lacks(){   # $1 = captured output   $2 = ERE   $3 = "i" for case-insensitive
  local _ol_out="$1" _ol_pat="$2" _ol_ci="${3:-}"
  if [ -z "$_ol_out" ]; then
    echo "out_lacks: refusing to judge an empty capture against '$_ol_pat': nothing was produced, so 'it does not say this' is not a finding" >&2
    return 2
  fi
  if [ "$_ol_ci" = "i" ]; then
    grep -qiE -- "$_ol_pat" <<<"$_ol_out" && return 1
  else
    grep -qE -- "$_ol_pat" <<<"$_ol_out" && return 1
  fi
  return 0
}

# A skill the way a real one is shaped: a directory holding a SKILL.md whose frontmatter carries a
# name and a description. Fixtures used to write a single bare line, which is a shape that cannot
# occur in the real config and which the sync now declines to carry, so a test built on one would
# be asserting about an entry nothing can load (L48, #50). The body line is still whatever the
# caller passes, because several checks grep for it.
mkskill(){   # $1 = path to a SKILL.md  $2 = body line
  local dir; dir="$(dirname "$1")"
  mkdir -p "$dir"
  printf -- '---\nname: %s\ndescription: a fixture skill for the suite\n---\n%s\n' "$(basename "$dir")" "$2" > "$1"
}

# SUITE_DEBUG=1 prints tool output a scenario would otherwise throw away. It exists because a
# failure that only happens on a machine you cannot run has to be MEASURED there, and a check
# reports which assertion failed while saying nothing about what the tool actually did. Two wrong
# causes were shipped for the CI failures before anything printed the facts (L171, #52).
dbg(){ [ -n "${SUITE_DEBUG:-}" ] && printf '  [debug] %s\n' "$1"; return 0; }

# A `touch -t` stamp for N days ago, portable across the BSD and GNU date this repo runs on
# (L38). Used to AGE a fixture rather than waiting for one, so a test about an expiry is instant
# and pins both ends of the comparison instead of betting on the clock (L130, L290).
date_minus_days_stamp(){   # $1 = days
  date -v-"${1}"d '+%Y%m%d%H%M' 2>/dev/null || date -d "${1} days ago" '+%Y%m%d%H%M' 2>/dev/null
}

# A settings.json registering the given commands, for the sections about hook registrations (#300,
# #359, #360). Here rather than in the first of them, because a sharded run puts the later two in
# shards that never run #300, and there each call said `command not found` and its case never ran
# while the suite stayed green (claude-config#1044).
sh_settings(){ # sh_settings <home> <command...>   -> a settings.json registering those commands
  local home="$1"; shift
  python3 - "$home/settings.json" "$@" <<'PY_SET'
import json, sys
out, cmds = sys.argv[1], sys.argv[2:]
json.dump({"hooks": {"PreToolUse": [{"matcher": "Bash",
          "hooks": [{"type": "command", "command": c} for c in cmds]}]}},
          open(out, "w"), indent=2)
PY_SET
}

# Lands a change to one or more files on a fixture's shared branch with plain git, in one commit, the
# way the other Mac's send would have left it, for a section whose subject is the RECEIVING Mac
# (claude-config#2460). Those sections used to make the other Mac publish with a whole claude-sync
# run of its own, about a second each, whose output nothing read, and enough of them took this suite
# past its section time budget on CI's slower runners. The commit is built on the shared branch as
# it stands, so it lands on top of whatever the other Macs pushed. claude-sync reads no commit's
# author or message, only its id and time, so the sync's own identity is not reproduced. The branch
# is the clone's own, never a name: a bare repo made without -b is on whatever git defaults to.
#
# The clone records nothing as applied. So a clone that runs claude-sync again afterwards must have
# its home already holding every byte the commit landed (copy from the home, as the callers do) and
# nothing another Mac pushed since: that is the state a hand commit leaves, which the tool reads as
# applied by comparing bytes (unapplied_remote_changes). Anything else is a state no real Mac is in.
#
# Each source is copied with its mode, since a hook's executable bit travels too. An empty source
# removes the file. Says FAIL when the shared branch does not end up holding the change, because
# every refusal a receiving Mac is then asked about passes just as well on a commit that never
# landed.
fixture_land(){   # fixture_land <clone> <path under payload/> <source file, or empty to remove> [<path> <source>]...
  local c="$1" b base head p src what=""
  shift
  b="$(git -C "$c" symbolic-ref --short HEAD 2>/dev/null)"
  git -C "$c" fetch -q origin 2>/dev/null
  git -C "$c" reset -q --hard "origin/$b" 2>/dev/null
  base="$(git -C "$c" rev-parse HEAD 2>/dev/null)"
  while [ "$#" -ge 2 ]; do
    p="payload/$1"; src="$2"; what="$what $1"; shift 2
    if [ -n "$src" ]; then
      mkdir -p "$(dirname "$c/$p")"
      cp -p "$src" "$c/$p"
      git -C "$c" add -- "$p"
    else
      git -C "$c" rm -q -- "$p" 2>/dev/null
    fi
  done
  # A sync applies before it sends, and the apply makes every hook script and every skill script in
  # the home executable (claude-sync's do_apply_only), so a sync publishes them with that mode, the
  # files it was not sent to change included. Without this the receiving Mac's own apply makes them
  # executable, reads the difference as a local edit, and tries to send it back.
  chmod +x "$c"/payload/hooks/*.sh "$c"/payload/hooks/*.py 2>/dev/null
  find "$c/payload/skills" -name '*.sh' -exec chmod +x {} \; 2>/dev/null
  git -C "$c" add -u -- payload 2>/dev/null
  git -C "$c" -c user.name=fixture -c user.email=fixture@example.invalid commit -q -m "fixture:$what" >/dev/null 2>&1
  head="$(git -C "$c" rev-parse HEAD 2>/dev/null)"
  if [ -z "$b" ] || [ -z "$head" ] || [ "$head" = "$base" ]; then
    bad "fixture_land:$what was already that way on the shared branch of $c, so nothing landed"
    return 1
  fi
  git -C "$c" push -q origin "HEAD:$b" 2>/dev/null
  if [ "$(git -C "$c" ls-remote origin "refs/heads/$b" 2>/dev/null | cut -f1)" != "$head" ]; then
    bad "fixture_land: the change to$what did not reach the shared branch of $c"
    return 1
  fi
  return 0
}

suite_guard_seams(){
  # The register of clones on this Mac (claude-config#189) is $HOME based by default, and every
  # mutating run in this file would otherwise append its throwaway repo to the REAL one. Pointed
  # somewhere unusable once, here, rather than at each of the hundreds of call sites, so no scenario
  # can reach the live file by forgetting (L2).
  #
  # A path inside a directory that does not exist, not a real file: a register SHARED by every
  # scenario in this file would hand each of them the others' fixture clones, and those hold records,
  # so an unrelated section asserting that status says nothing would be answered by somebody else's
  # failure. This way a run can neither read it nor write it, which is also the state a Mac is in
  # before any clone has registered. The two sections that assert about clone discovery point it at a
  # real file of their own.
  export SYNC_CLONE_REGISTRY="$WORK/no-such-directory/clone-registry"
  # The account limits app status reads, and the Application Support folder holding its install record
  # (claude-config#3981), for the whole suite. Paths that do not exist, so status reads no app here,
  # which is what a Mac with none installed says: nothing. tests/test-status-account-limits-app.sh is
  # the suite about that check.
  export SYNC_ACCOUNT_LIMITS_APP="$WORK/no-such-directory/AccountLimits.app"
  export SYNC_APP_SUPPORT="$WORK/no-such-directory/Application Support"
  # The user scope MCP servers status reads for plugins this Mac defers (claude-config#4410). A path
  # that does not exist, so no run reads the operator's own ~/.claude.json;
  # tests/test-status-deferred-plugin-servers.sh is the suite about that check.
  export SYNC_CLAUDE_JSON="$WORK/no-such-directory/claude.json"
  # No trap here any more. It used to remove WORK and would now REPLACE suite_cleanup, silently
  # leaving the deadline watchdog running after every run, which is the precise defect #21 shipped
  # once already. suite_cleanup removes WORK as well, so this is one handler doing all of it.

  # Redirect the shell rc for the WHOLE suite, not just the alias tests. install-autosync
  # installs the claudesync alias, and the older autosync tests below call it without
  # setting this, so a default of ~/.zshrc means the suite edits the real shell config of
  # whoever runs it. It did exactly that, appending aliases pointing at temp dirs. A test
  # must be structurally unable to touch live config, so the safe value is the default
  # here and individual tests override it only to point at another throwaway file.
  export SYNC_ZSHRC="$WORK/zshrc-guard"
  # The tool's scratch root, for the WHOLE suite, and for the same reason as the two seams around it
  # (claude-config#314). It defaults to the shared temp directory, which belongs to the machine, and
  # the automatic sweep REMOVES what it finds there: every mutating run this suite makes would
  # reclaim the operator's own abandoned scratch, from a test, which is the one thing a test must be
  # structurally unable to do (L2). status's reading of that directory was the same fault one degree
  # milder. Sections that are ABOUT the scratch mechanism override it with a throwaway of their own,
  # and the two that run with TMPDIR unset unset this as well, or the fallback they exist to exercise
  # would never be reached (L322).
  export SYNC_SCRATCH_ROOT="$WORK/scratch-root"
  mkdir -p "$SYNC_SCRATCH_ROOT"
  # The send-side hook suite gate is ON in production and OFF for this suite, except in the
  # sections that test it, which set this to 0 and back to 1 afterwards (claude-config#244, #220).
  # Without it every git-backed section that happens to touch a hook would start launching real test
  # suites inside this one, which is minutes of work proving nothing about the section it is in.
  export SYNC_NO_SEND_TESTS=1
  # The hook suite a pull runs is OFF here too, which is how claude-sync's send gate starts every
  # suite it picks, this one included (claude-config#3217). Set here rather than left to the caller,
  # so a section that drives the pull's hook suite or the send gate and forgets to turn it back on
  # fails on every run: 126 checks in 17 sections did on 2026-11-18, and only inside the gate,
  # because a hand run never carried it. Such a section sets it to 0 at its head and to 1 at its end. Never `unset`
  # either switch in a section: that drops the export, and the 1 assigned afterwards is then a shell
  # variable no claude-sync started later in the shard can see (a section may not export, #341).
  export SYNC_NO_HOOK_TESTS=1
  # A clone under a disposable directory is not registered or reported on (claude-config#295), and
  # EVERY fixture clone in this file lives under the real temp directory, so with the rule in force
  # the sections about clone discovery would have nothing to discover and would pass by finding
  # nothing (L98). Pointed at somewhere no path can sit under, once, here.
  #
  # The one section that is ABOUT the rule unsets this and puts its fixture under the real temp
  # directory, so the shipped list is exercised rather than described (L322).
  export SYNC_TEMP_ROOTS="/no-such-temp-root-exists-here"
  # ---- every file seam the tool honours, pointed inside WORK, once (claude-config#220) ----
  # A test that seams SOME of a script's collaborators runs the rest for real, and the real ones are
  # the slow and the dangerous ones (L52, L196). These two are new and they are FILES the tool writes
  # outside every clone, so a section that forgets one does not fail: it quietly takes the machine's
  # real marker, and the watcher guard would then refuse the live daemon, or the live daemon would
  # refuse the test.
  #
  # The safe value is the DEFAULT here, and a section that needs its own points it at another
  # throwaway file, exactly as SYNC_ZSHRC and the clone registry above already do.
  #
  # The watcher marker is keyed per SHARD as well. Shards are re-executions of this same run and
  # share WORK, so a single path would have two of them refusing each other as duplicate watchers,
  # which is the guard working correctly against a fixture that lied about being one machine.
  export SYNC_WATCH_PID_FILE="$WORK/watch-pid-guard.${SUITE_SHARD:-0}"
  export SYNC_HOLD_FILE="$WORK/hold-guard"
  # The retired record (claude-config#2545): present, every locked command here would refuse.
  export SYNC_RETIRED_FILE="$WORK/retired-guard"
  # The sync log a held back hooks block is appended to (claude-config#592), whose default is the
  # log the scheduled and watch jobs write to in the home folder.
  export SYNC_LOG_FILE="$WORK/sync-log-guard"
  # The GitHub CLI. Its default is whatever `gh` the operator has, authenticated as them, and the
  # #221 section exports a repo slug for the whole run, so from that point on ANY fixture that asks
  # for a CI verdict reaches real GitHub about a repository that is not this one. It was reached the
  # moment a verdict lookup landed on the path every mutating run takes (claude-config#340): measured
  # 2026-09-07 it took this suite from 190 to 235 seconds and failed twenty nine timing sensitive
  # checks that had nothing to do with CI, none of them naming the cause. Pointed at nothing, once,
  # here, exactly as the notifier and the launch agents are; the five sections that are ABOUT the
  # gate set their own stub (L2, and the same rule as claude-config#301).
  export SYNC_GH="$WORK/no-such-gh-here"
  # The claude binary, which the mods load check asks (claude-config#606). Pointed at nothing for the
  # whole suite, as gh is: the one section ABOUT the check sets its own stub, and nothing else may
  # start a real Claude Code (L2, L291).
  export SYNC_CLAUDE_BIN="$WORK/no-such-claude-here"
  # The launch agents, which is where other_sync_clones finds sibling clones (claude-config#301).
  # Left at its default this suite read the operator's REAL agents, found the real scheduled clone,
  # and read that clone's real .hook-tests and its real position against the remote. On 2026-09-03
  # one stale failure record there turned a green tree into four failures describing a machine nobody
  # had touched, and deleting a file OUTSIDE the repository is what made them pass. It is a READ
  # rather than a write, and the effect is the same: a verdict decided by what happens to be on the
  # machine (L2). The two sections that are ABOUT clone discovery override it with their own.
  export SYNC_LAUNCHAGENTS="$WORK/launchagents-guard"
  # The managed settings file status reads (#876) lives outside ~/.claude, so left at its default every
  # status call here would report on the operator's machine instead of its fixture (L2). A good one,
  # once, here; the section ABOUT the check points it at its own.
  export SYNC_MANAGED_SETTINGS="$WORK/managed-settings-guard.json"
  printf '{"prependPlugins": []}\n' > "$SYNC_MANAGED_SETTINGS"
  # The process table status reads (claude-config#832). Its default is `ps -eo` of the whole machine,
  # which every other session and every parallel suite writes into, so left unset every status call
  # here reported on whatever else happened to be running: under the runner's parallel load each one
  # carried a "test suites left running" report a solo run never has. An EMPTY table, the quiet
  # machine, once, here; the sections ABOUT the process reports name their own.
  export SYNC_PS_FIXTURE="$WORK/ps-guard"
  : > "$SYNC_PS_FIXTURE"
  # The desktop notifier, for the whole suite rather than at 379 of 397 call sites. terminal-notifier
  # is installed on this Mac, so any failure-path call among the 65 that carried no seam would post a
  # real notification on whoever's machine runs this. Measured 2026-08-29 those particular sections
  # fired none, which is a sample that came back clean rather than a proof, and the next
  # failure-flavoured section written without the seam changes the answer. The section that tests
  # notifications sets it back and points SYNC_NOTIFIER at a stub of its own.
  export SYNC_NO_NOTIFY=1
}
