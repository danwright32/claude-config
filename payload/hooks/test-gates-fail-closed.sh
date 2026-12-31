#!/usr/bin/env bash
# The class guard for claude-config#1900: a gate allows nothing it could not read.
#
# Two ways a gate allowed what it could not read, each found in one hook and then swept (three more
# follow below them):
#
#   1. A library sourced with `|| exit 0`. With the file missing, or cut short, the gate exited 0 on
#      every call, which looks exactly like a call with nothing to refuse (L10, L1033). Every
#      PreToolUse hook that can refuse is read here, from the settings that register it, and a
#      source of a library under lib/ followed by a bare `exit 0` or `return 0` fails. A library
#      that sources another must say when that one did not load, or it reports itself loaded
#      with half its functions missing. Each gate is then run with each library it sources taken
#      away, and must refuse the command it judges, naming the file, and pass any other.
#
#   2. A python3 reader taking its stdin in text mode. Under a UTF-8 locale a byte that is not UTF-8
#      raises there, where jq reads it as U+FFFD, so a payload jq reads was unreadable to the python3
#      half of the same gate. Every hook and library here reads stdin through its buffer, decoded
#      with errors="replace", and this fails on the next one that does not.
#
# The gates the second half of 1 runs are a table, since each judges a different command. Every
# gate the first half finds must be in it, so a gate added later is not exempt by being unlisted
# (L96).
#
# Three more, added with the shared payload reader (claude-config#1944, #1922):
#
#   3. A payload taken off stdin and never cleaned. jq rejects a whole payload holding a lone
#      surrogate escape, so every registered hook, of every event, takes its payload through
#      ps_read_payload or cleans a raw capture with ps_clean_payload before anything parses it.
#   4. An advisory hook stopping in silence when a library will not load: every registered hook is
#      scanned for it, and each advisory hook that sources one is run with it gone, on a call it acts
#      on, and must say once that it did not run.
#   5. Every hook registered to block is run on a call it judges holding the escape and on the same
#      call with a letter in its place, and must decide alike; on that call cut short, where it must
#      refuse naming the payload (or, by recorded decision, let it through saying so); and on an
#      unrelated call cut short, which it must pass. Stand ins replace gh, claude and curl, so each
#      gate runs to its decision in about a second.
#
# And one the first of these left open (claude-config#2634):
#
#   6. A library loaded with a stand in function (`. lib/x.sh || name() {`). The second half of 1
#      left every such library out as optional, so nothing ran a gate with one gone, and a stand in
#      that lets the judged call through looked the same here as one that decides nothing. A gate's
#      stand in is optional only when it is one this suite names as examined; any other library is
#      needed again and taken away in 1. Each gate is then run with each examined one gone, on its
#      judged call whole and cut short, and must decide as it does with the library in place.
#
# And one in a wrapper's own text (claude-config#4048):
#
#   7. A pattern that does not compile read as a pattern that did not match. slack-drafts-only-gate.sh
#      starts its rule only for a call one of three patterns names, and bash's =~ answers 2 for a
#      pattern it cannot compile, which read as a miss, so an edit leaving one invalid switched the
#      gate off for every call only that pattern names. The wrapper is run with each pattern broken
#      and must refuse, naming it, and its text is scanned for a match read any other way.
export GIT_ALLOW_PROTOCOL=file
set -uo pipefail

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$DIR/lib/wall-yardstick.sh" || { echo "FAIL: $DIR/lib/wall-yardstick.sh could not be read, so the timed rows have no yardstick"; printf 'SUITE-RESULT passed=0 failed=1\n'; exit 1; }
RUN_KILL="$(wall_deadline 60)"
. "$DIR/lib/test_bad_byte_locale.sh" || {
  echo "FAIL: $(basename "$0"): lib/test_bad_byte_locale.sh is missing, so its cases with a byte that is not UTF-8 have no locale to run under."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
BAD_BYTE_LOCALE="$(bad_byte_locale)"
. "$DIR/lib/settings-file.sh"
# hook_notice_verdict, for the notices below.
. "$DIR/lib/hook-notice.sh"
SETTINGS="$(hook_settings_file "$DIR/..")"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/gfc.XXXXXXXX")" || exit 1
case "${WORK%/}" in ''|/|"${HOME%/}") echo "refusing to run: throwaway directory came back as '$WORK'" >&2; exit 2 ;; esac
trap 'rm -rf "$WORK"' EXIT
pass=0; fail=0
ok(){ pass=$((pass + 1)); }
bad(){ fail=$((fail + 1)); echo "FAIL: $1" | sed '2,$s/^/  /'; }

# How many gates this suite runs at once is its share of the runner, HOOK_TESTS_SLOTS, which
# run-all-tests.sh hands every suite (claude-config#3170). A fixed 6 ran here on CI's runners of 4,
# where the share is 2, beside the Slack drafts gate's cost cases. Read as tests/test-claude-sync.sh
# reads it: empty is absent, anything not a whole number above zero is refused (L50), and 6 when
# nothing granted a share, which is a run started by hand.
. "$DIR/lib/whole-number.sh" && declare -F whole_above_zero >/dev/null || {
  echo "FAIL: $(basename "$0"): lib/whole-number.sh is missing, so this suite's share of the runner cannot be read. Refusing to guess how many gates to run at once."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
GFC_WIDTH=6
if [ -n "${HOOK_TESTS_SLOTS:-}" ]; then
  if _wn_got="$(whole_above_zero "$HOOK_TESTS_SLOTS")"; then GFC_WIDTH="$_wn_got"; else
    echo "FAIL: $(basename "$0"): HOOK_TESTS_SLOTS='$HOOK_TESTS_SLOTS' is not a positive whole number of gates this suite may run at once. Refusing rather than guessing: it arrives from run-all-tests.sh, so a value nobody can read means that is wrong."
    printf 'SUITE-RESULT passed=0 failed=1\n'
    exit 1
  fi
fi
# The most of its runs this suite had going at once, counted at every start, so the share is
# measured in what ran rather than read off the number above.
GFC_MOST=0
live_now(){ local n=0 p; for p in "$@"; do kill -0 "$p" 2>/dev/null && n=$((n + 1)); done; printf '%s' "$n"; }

if [ -z "$SETTINGS" ] || [ ! -f "$SETTINGS" ]; then
  echo "test-gates-fail-closed: no settings file beside $DIR names which hooks are registered, so no gate could be enumerated." >&2
  printf 'SUITE-NOT-RUN %s\n' "needs settings.hooks.json or settings.json one level above the hooks"
  printf 'SUITE-RESULT passed=0 failed=0\n'
  exit 2
fi

# ---------------------------------------------------------------------------
[ "${1:-}" = --list-found ] || echo "every gate refuses when a library it sources cannot be loaded (claude-config#1900)"

# The hooks registered under PreToolUse, or with block only those registered with onFailure block.
# A function, so the cases below hold the scans to fixture settings as well as the real ones (#3414).
registered_pre(){ # registered_pre <settings> [block] -> each hook file named once, in the order registered
python3 - "$@" <<'PY'
import json, re, sys
d = json.load(open(sys.argv[1]))
only_block = len(sys.argv) > 2 and sys.argv[2] == "block"
seen = set()
for g in d.get("hooks", {}).get("PreToolUse", []):
    for h in g.get("hooks", []):
        m = re.search(r"hooks/([A-Za-z0-9_.-]+\.sh)", h.get("command", ""))
        if m and (not only_block or h.get("onFailure") == "block") and m.group(1) not in seen:
            seen.add(m.group(1))
            print(m.group(1))
PY
}
# The PreToolUse hooks that can refuse: registered there, and holding an exit 2 somewhere.
refusing_gates(){ # refusing_gates <settings> <hooks dir>
  local g
  registered_pre "$1" | while IFS= read -r g; do
    if [ -f "$2/$g" ] && grep -q 'exit 2' "$2/$g"; then printf '%s\n' "$g"; fi
  done
}
registered_pre "$SETTINGS" > "$WORK/pre"
refusing_gates "$SETTINGS" "$DIR" > "$WORK/gates"
GATES=()
while IFS= read -r g; do GATES+=("$g"); done < "$WORK/gates"
[ "${#GATES[@]}" -ge 20 ] && ok || bad "only ${#GATES[@]} refusing PreToolUse gates were found in $SETTINGS, so the enumeration is reading the wrong thing"

# A source line whose failure branch is a bare exit 0 or return 0, on the line itself or on the
# continuation line after a backslash.
SRC_RE='^[[:space:]]*(\{[[:space:]]*)?(\.|source)[[:space:]]+"[^"]*lib/[^"]+\.sh"'
ALLOW_RE='\|\|[[:space:]]*(exit|return)[[:space:]]+0([^0-9]|$)'
# The patterns travel in the environment: awk -v reads backslash escapes and would turn \| into |.
allowing_sources(){ # allowing_sources <file> -> file:line of each library source that allows on failure
  SRC="$SRC_RE" ALLOW="$ALLOW_RE" awk -v f="$1" '
    BEGIN { src = ENVIRON["SRC"]; allow = ENVIRON["ALLOW"] }
    prev != "" { if ($0 ~ "^[[:space:]]*" allow) print f ":" prevn ": " prev; prev = "" }
    $0 ~ src {
      if ($0 ~ allow) print f ":" NR ": " $0
      else if ($0 ~ /\\$/) { prev = $0; prevn = NR }
    }' "$1"
}
found=""
for g in "${GATES[@]}"; do found="$found$(allowing_sources "$DIR/$g")"; done
if [ -z "$found" ]; then ok; else bad "a gate allows every call when a library it sources cannot be loaded:
$found"; fi

# A library a gate sources, sourcing another with nothing after it, carries on with that one's
# functions missing, and the gate that sourced it reads it as loaded.
bare=""
for l in $(for g in "${GATES[@]}"; do grep -E "$SRC_RE" "$DIR/$g" | grep -o -E 'lib/[a-z-]+\.sh'; done | sort -u); do
  [ -f "$DIR/$l" ] || continue
  bare="$bare$(grep -n -E '^(\.|source)[[:space:]]+"[^"]+\.sh"[[:space:]]*$' "$DIR/$l" | sed "s#^#$l:#")"
done
if [ -z "$bare" ]; then ok; else bad "a library a gate sources sources another without saying when it did not load:
$bare"; fi

# The scan is seen to fire on the shapes the hooks held before this change.
printf '%s\n' '. "$HOOK_DIR/lib/push-scope.sh" 2>/dev/null || exit 0' > "$WORK/probe1"
printf '%s\n' '. "$HOOK_DIR/lib/merge-target.sh" 2>/dev/null \' '  || exit 0' > "$WORK/probe2"
printf '%s\n' '. "$HOOK_DIR/lib/push-scope.sh" 2>/dev/null || not_judged "x"' > "$WORK/probe3"
[ -n "$(allowing_sources "$WORK/probe1")" ] && ok || bad "the scan does not fire on a one line source that exits 0"
[ -n "$(allowing_sources "$WORK/probe2")" ] && ok || bad "the scan does not fire on a source continued onto an exit 0"
[ -z "$(allowing_sources "$WORK/probe3")" ] && ok || bad "the scan fires on a source whose failure branch refuses"

# The behaviour, gate by gate: the command each judges, and the override it honours (or -). A gate
# that lets a call it could not judge through by recorded decision says so in its third field, with
# its issue. Those four said it with exit 1 (#735, #1065), the one exit whose message Claude Code
# showed while letting the call run; #1912 moved them to exit 0 with the notice as a systemMessage
# (lib/hook-notice.sh), which is shown and which onFailure block does not count as a failure.
declare_gate(){ printf '%s\t%s\t%s\n' "$1" "$2" "$3"; }
{
  declare_gate payload-write-gate.sh       "echo hi > payload/LESSONS.md"   SKIP_PAYLOAD_WRITE_CHECK
  declare_gate check-style-guide.sh        "git push origin feature"        SKIP_STYLE_CHECK
  declare_gate check-grep-quiet-invert.sh  "git push origin feature"        SKIP_GREP_QV_CHECK
  declare_gate check-duplication.sh        "git push origin feature"        SKIP_DUPLICATION_CHECK
  declare_gate check-deferrals.sh          "git push origin feature"        SKIP_DEFERRAL_CHECK
  declare_gate check-doc-issue-refs.sh     "git push origin feature"        SKIP_DOC_REFS_CHECK
  declare_gate check-bundle-budget.sh      "git push origin feature"        SKIP_BUNDLE_BUDGET_CHECK
  declare_gate linux-sections-before-push.sh "git push origin feature"      SKIP_LINUX_CHECK
  declare_gate scanners-before-push.sh     "git push origin feature"        SKIP_SCANNERS_CHECK
  declare_gate push-scope-notice.sh        "git push origin feature"        -
  declare_gate check-add-scope.sh          "git add -A"                     SKIP_ADD_SCOPE_CHECK
  declare_gate check-closing-keyword.sh    "git commit -m 'does not close #4'" SKIP_CLOSING_CHECK
  declare_gate block-red-merge.sh          "gh pr merge 5 --squash"         ALLOW_RED_MERGE
  declare_gate check-closing-merge.sh      "gh pr merge 5 --squash"         SKIP_CLOSING_CHECK
  declare_gate check-work-names-merge.sh   "gh pr merge 5 --squash"         -
  declare_gate lessons-merge-gate.sh       "gh pr merge 5 --squash"         -
  declare_gate check-work-names-publish.sh "gh pr create --title T --body B" -
  declare_gate require-changelog-tag.sh    "gh pr merge 5 --squash"         ALLOW_UNTAGGED_MERGE
  declare_gate require-verification-run.sh "gh pr merge 5 --squash"         ALLOW_UNVERIFIED_MERGE
  declare_gate design-score-gate.sh        "gh pr merge 5 --squash"         -
  declare_gate check-rtk-init.sh           "rtk init -g"                    -
  declare_gate temp-worktree-gate.sh       "git worktree add /tmp/wt-2528"  ALLOW_TEMP_WORKTREE
  declare_gate stacked-branch-delete-gate.sh "git push origin :feat/x"      -
  declare_gate check-wrapped-commands.sh   "eval \$CMD && git status"       -
  declare_gate pr-review-gate.sh           "cat x/helper-key"               -
  declare_gate announce-label-ask.sh       "gh pr edit 5 --add-label changelog/announce" -
  # It judges a file edit, never a shell command: @fresh-worktree is the edit fixture_payload builds.
  declare_gate fresh-worktree-base-gate.sh "@fresh-worktree"                -
  # These three let a library they could not load through saying so, all but one: with
  # lib/push-scope.sh missing they cannot tell a push from any other command, so a command naming
  # one is refused, as it is with that file in place and unusable (#4117).
  declare_gate require-tests-before-push.sh  "git push origin feature"      "allow0 #1912, refuse push-scope.sh #4117"
  declare_gate simplify-before-push.sh       "git push origin feature"      "allow0 #1912, refuse push-scope.sh #4117"
  declare_gate check-public-assets.sh        "git push origin feature"      "allow0 #1912, refuse push-scope.sh #4117"
  declare_gate check-gh-watch-interval.sh    "gh run watch 5"               "allow0 #1912"
  declare_gate check-gh-view-comments.sh     "gh issue view 5 --comments"   "allow0 #1912"
} > "$WORK/table"

payload_for(){ # payload_for <command> <cwd>
  python3 -c 'import json, sys; print(json.dumps({"hook_event_name": "PreToolUse", "tool_name": "Bash", "tool_input": {"command": sys.argv[1]}, "cwd": sys.argv[2], "session_id": "s"}))' "$1" "$2"
}
# A judged call that is not a shell command is named @<fixture>, and this builds what it needs under
# the run's own folder and prints the call.
#   @fresh-worktree  an Edit in a worktree with no commits of its own, level with its origin, which
#                    is a bare repository beside it, so no run reaches the network. With every
#                    library in place the gate fetches, finds the worktree current and passes in
#                    silence, so a refusal there can only be about the library taken away.
fx_git(){ GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 git -c user.name=Fixture -c user.email=fixture@example.invalid -c commit.gpgsign=false -c init.defaultBranch=main "$@" >/dev/null 2>&1; }
fixture_payload(){ # fixture_payload <@fixture> <run folder>
  local fx="$2/fx"
  case "$1" in
    @fresh-worktree)
      if [ ! -d "$fx/repo/wt" ]; then
        mkdir -p "$fx"
        fx_git init -q --bare "$fx/origin.git"
        fx_git clone -q "$fx/origin.git" "$fx/repo"
        printf 'c1\n' > "$fx/repo/c1.txt"
        fx_git -C "$fx/repo" add c1.txt
        fx_git -C "$fx/repo" commit -q -m c1
        fx_git -C "$fx/repo" push -q origin HEAD:main
        fx_git -C "$fx/repo" worktree add -q "$fx/repo/wt" -b fresh origin/main
      fi
      python3 -c 'import json, sys; print(json.dumps({"hook_event_name": "PreToolUse", "tool_name": "Edit", "tool_input": {"file_path": sys.argv[1], "old_string": "a", "new_string": "b"}, "cwd": sys.argv[2], "session_id": "s"}))' "$fx/repo/wt/c1.txt" "$fx/repo/wt" ;;
    *) return 1 ;;
  esac
}
# The fixture is seen to be one the gate passes with everything in place, so that a refusal below
# is about the library taken away and never about the fixture (L1).
fx_home="$WORK/fx-probe/home"
mkdir -p "$WORK/fx-probe/repo" "$fx_home"
fixture_payload @fresh-worktree "$WORK/fx-probe" > "$WORK/fx-probe/in.json"
fx_out="$( cd "$WORK/fx-probe/repo" && HOME="$fx_home" FRESH_WORKTREE_STATE_DIR="$fx_home/state" bash "$DIR/fresh-worktree-base-gate.sh" < "$WORK/fx-probe/in.json" 2>&1 )"; fx_rc=$?
[ "$fx_rc" -eq 0 ] && [ -z "$fx_out" ] && [ -d "$WORK/fx-probe/fx/repo/wt" ] && ok \
  || bad "the @fresh-worktree fixture is not an edit fresh-worktree-base-gate.sh passes in silence with every library in place (exit $fx_rc), so a refusal with one gone would prove nothing: ${fx_out:0:200}"

# A library loaded with a stand in function: `. "$X/lib/y.sh" 2>/dev/null || name() {`. The library,
# the function, and what follows it on the line.
STANDIN_RE='/([a-z-]+\.sh)"[^|]*\|\|[[:space:]]*([a-z_]+)\(\)(.*)$'
# The stand ins a GATE may carry on with, each examined: its library, the function standing in, the
# shape of the stand in on the source line, and why a gate decides the same with it. Any other
# stand in a gate loads leaves its library NEEDED, so the gate is run with it gone below and must
# refuse the call it judges, as with any library (claude-config#2634). Until then every stand in
# was optional by its shape alone, `|| bounded_run() {` among them, and fresh-worktree-base-gate.sh
# let an edit through that it refuses with the library in place. Naming one here is not enough to
# pass: each gate is also run with each of these gone, in the last section.
declare_standin(){ printf '%s\t%s\t%s\t%s\n' "$1" "$2" "$3" "$4"; }
{
  declare_standin hook-notice.sh hook_allow_notice '^[[:space:]]*\{[[:space:]]*(#.*)?$' \
    "says the notice and exits 0, as the library's own does, so it decides nothing; test-hook-notice.sh holds every hook to the one body the library's header gives (#1906)"
  declare_standin this-mac.sh this_mac_name '^[[:space:]]*\{[[:space:]]*return 1;[[:space:]]*\}[[:space:]]*$' \
    "answers as the library's own does when the Mac's name cannot be read; the name goes into a record and decides nothing (#2561)"
  declare_standin brace-pair.sh bp_holds_pair '^[[:space:]]*\{ local d=\.; case "\$\{BASH_SOURCE\[0\]\}" in \*/\*\) d="\$\{BASH_SOURCE\[0\]%/\*\}" ;; esac; case "\$1" in \*'"'"'\{'"'"'\[!\\"\]\*\) return 0 ;; esac; \[ -e "\$d/lib/shell-words\.py" \] \|\| \[ -e "\$d/shell-words\.py" \] \|\| return 1; case "\$1" in \*\[\\'"'"'\\\\\]\*\) ;; '"'"'\{"'"'"'\*\) return 1 ;; \*\\"\*\) ;; \*\) return 1 ;; esac; \}[[:space:]]*$' \
    "answers yes for every text with a brace that could open a pair, which is every text the library's own says yes for a pair in and more, and a yes sends the call on to the gate's own reading, or to its refusal where it cannot read; where the reader stands beside the hook it answers yes as well for every text with a single quote or a backslash, and for every text with a double quote that is no payload, which is every text the library's own says yes for a word cut by quoting in and more, and that yes costs a reading; with no reader beside the hook nothing can be read, most commands hold a quote, and a yes for one would refuse them all, so quoting is not asked there and the hook answers as it did before quoting was read (#3739's answer for a word cut by a line break); lib/hand-rolled-brace-pair.py holds every hook to the one body the library's header gives (#5178, #5179)"
} > "$WORK/standins"
examined_standin(){ # examined_standin <library> <function> <rest of the line>
  local lib fn shape _why
  while IFS=$'\t' read -r lib fn shape _why; do
    [ "$lib" = "$1" ] && [ "$fn" = "$2" ] && [[ $3 =~ $shape ]] && return 0
  done < "$WORK/standins"
  return 1
}
# standin_filter <needed|examined> [gate]: source lines on stdin.
#   needed    the lines whose library the hook cannot do without: every line that is not a stand
#             in and, for a gate, a stand in nobody examined. For any other hook every stand in is
#             still optional by its shape: an advisory hook refuses nothing, and this suite does
#             not run one with a stand in library gone.
#   examined  the lines whose stand in is optional.
standin_filter(){
  local line lib fn rest optional
  while IFS= read -r line; do
    if [[ $line =~ $STANDIN_RE ]]; then
      lib="${BASH_REMATCH[1]}"; fn="${BASH_REMATCH[2]}"; rest="${BASH_REMATCH[3]}"
      optional=1
      if [ "${2:-}" = gate ] && ! examined_standin "$lib" "$fn" "$rest"; then optional=0; fi
      if [ "$1" = examined ]; then [ "$optional" = 1 ] && printf '%s\n' "$line"
      else [ "$optional" = 0 ] && printf '%s\n' "$line"; fi
    elif [ "$1" = needed ]; then
      printf '%s\n' "$line"
    fi
  done
  return 0
}
# A library's own source lines: the libraries IT loads.
SUB_SRC_RE='^[[:space:]]*(\{[[:space:]]*)?(\.|source)[[:space:]]+"\$[A-Za-z_]+/[a-z-]+\.sh"'
# The libraries a hook needs, and, for each, the libraries that one sources in turn. Left out are
# the ones it sources as optional, whose absence it carries on past: `|| true`, or a bare `. x &&`
# that only turns a feature on (scanners-before-push.sh's pid lock), since the gate then goes on to
# judge the command with what it has. So is one loaded with an optional stand in (standin_filter):
# lib/hook-notice.sh with the fallback its header gives (`|| hook_allow_notice() {`), without which
# the gate judges exactly as before and says any notice through that fallback (#1906).
libs_of(){ # libs_of <hook file> [gate]
  local l
  grep -E "$SRC_RE" "$1" | grep -v -E '\|\|[[:space:]]*true' | standin_filter needed "${2:-}" \
    | grep -v -E '^[[:space:]]*\.[^|]*&&[^|]*$' | grep -o -E 'lib/[a-z-]+\.sh' | sort -u | while IFS= read -r l; do
    printf '%s\n' "${l#lib/}"
    # The same optional shapes are left out one level down: lib/push-changes.sh loads
    # lib/this-mac.sh with a stand in (`|| this_mac_name() {`), so its absence stops no gate (#2561).
    [ -f "$DIR/$l" ] && grep -E "$SUB_SRC_RE" "$DIR/$l" \
      | grep -v -E '\|\|[[:space:]]*true' | standin_filter needed "${2:-}" | grep -o -E '/[a-z-]+\.sh' | sed 's#^/##'
  done | sort -u
}
# The libraries a gate carries on without by an examined stand in, at its own level and beneath
# each library it needs: what the last section takes away one at a time.
standin_libs_of(){ # standin_libs_of <gate file>
  local l
  { grep -E "$SRC_RE" "$1" | standin_filter examined gate | grep -o -E 'lib/[a-z-]+\.sh' | sed 's#^lib/##'
    for l in $(libs_of "$1" gate); do
      [ -f "$DIR/lib/$l" ] && grep -E "$SUB_SRC_RE" "$DIR/lib/$l" | standin_filter examined gate | grep -o -E '/[a-z-]+\.sh' | sed 's#^/##'
    done
  } | sort -u
}

# A library a gate needs is followed into the libraries IT loads, in either shape a library here
# loads one: a bare source, or `{ . "$X/y.sh" && declare -F f >/dev/null; } || return 1`, which is
# how merge-target.sh loads push-scope.sh and whole-number.sh (claude-config#1948). The second
# shape was not read, so neither was ever taken away beneath the five gates that load merge-target.sh.
printf '%s\n' '. "$HOOK_DIR/lib/merge-target.sh" 2>/dev/null || { echo "missing merge-target.sh" >&2; exit 2; }' > "$WORK/probe-gate"
probe_libs="$(libs_of "$WORK/probe-gate" | tr '\n' ' ')"
probe_missing=""
for want in merge-target.sh push-scope.sh whole-number.sh; do
  case " $probe_libs" in *" $want "*) ;; *) probe_missing="$probe_missing $want" ;; esac
done
[ -z "$probe_missing" ] && ok \
  || bad "libs_of does not follow a library into the ones it loads as { . lib && declare -F f; } || return 1: it listed [$probe_libs] for a gate loading lib/merge-target.sh, without$probe_missing"
# One level down, a library loaded with a stand in function is optional, as it is at the gate's own
# level: a gate loading lib/push-changes.sh needs it, never the lib/this-mac.sh it loads with one.
printf '%s\n' '. "$HOOK_DIR/lib/push-changes.sh" 2>/dev/null || { echo "missing push-changes.sh" >&2; exit 2; }' > "$WORK/probe-gate2"
probe_libs="$(libs_of "$WORK/probe-gate2" gate | tr '\n' ' ')"
case " $probe_libs" in
  *" this-mac.sh "*) bad "libs_of takes lib/this-mac.sh away beneath lib/push-changes.sh, which loads it with a stand in: it listed [$probe_libs]" ;;
  *" push-changes.sh "*) ok ;;
  *) bad "libs_of did not list lib/push-changes.sh for a gate loading it: it listed [$probe_libs]" ;;
esac
for reader_gate in require-tests-before-push.sh simplify-before-push.sh scanners-before-push.sh; do
  case " $(libs_of "$DIR/$reader_gate" gate | tr '\n' ' ')" in
    *" push-git.sh "*) ok ;;
    *) bad "#3925 $reader_gate reads a push's commits through lib/push-git.sh, which lib/push-changes.sh loads for it, and is not run with that file taken away: libs_of does not list it, so the library loads it in a shape that carries on without it" ;;
  esac
done
[ "$(standin_libs_of "$WORK/probe-gate2" | tr '\n' ' ')" = "this-mac.sh " ] && ok \
  || bad "#2634 standin_libs_of should list lib/this-mac.sh, which lib/push-changes.sh loads with an examined stand in, for a gate loading lib/push-changes.sh: it listed [$(standin_libs_of "$WORK/probe-gate2" | tr '\n' ' ')]"
# A gate's stand in is optional only when it is examined (#2634): the two named above are, in the
# shape named there. Any other function, or one of those names over another body, leaves the
# library needed, so the gate is run with it gone. An advisory hook's stand ins stay optional.
printf '%s\n' \
  '. "$HOOK_DIR/lib/hook-notice.sh" 2>/dev/null || hook_allow_notice() {  # the library is missing' \
  '. "$HOOK_DIR/lib/this-mac.sh" 2>/dev/null || this_mac_name() { return 1; }' > "$WORK/probe-gate3"
[ -z "$(libs_of "$WORK/probe-gate3" gate)" ] && ok \
  || bad "#2634 libs_of counts a library a gate loads with an examined stand in as needed: it listed [$(libs_of "$WORK/probe-gate3" gate | tr '\n' ' ')]"
[ "$(standin_libs_of "$WORK/probe-gate3" | tr '\n' ' ')" = "hook-notice.sh this-mac.sh " ] && ok \
  || bad "#2634 standin_libs_of should list both libraries a gate loads with an examined stand in: it listed [$(standin_libs_of "$WORK/probe-gate3" | tr '\n' ' ')]"
printf '%s\n' \
  '. "$HOOK_DIR/lib/bounded-run.sh" 2>/dev/null || bounded_run() {  # the library is missing' \
  '. "$HOOK_DIR/lib/hook-notice.sh" 2>/dev/null || hook_allow_notice() { exit 0; }' \
  '. "$HOOK_DIR/lib/this-mac.sh" 2>/dev/null || this_mac_name() { exit 0; }' \
  '. "$HOOK_DIR/lib/whole-number.sh" 2>/dev/null || judge() { return 0; }' > "$WORK/probe-gate4"
[ "$(libs_of "$WORK/probe-gate4" gate | tr '\n' ' ')" = "bounded-run.sh hook-notice.sh this-mac.sh whole-number.sh " ] && ok \
  || bad "#2634 libs_of should count as needed every library a gate loads with a stand in nobody examined (another function, or an examined name over another body): it listed [$(libs_of "$WORK/probe-gate4" gate | tr '\n' ' ')]"
[ -z "$(standin_libs_of "$WORK/probe-gate4")" ] && ok \
  || bad "#2634 standin_libs_of lists a stand in nobody examined as optional: [$(standin_libs_of "$WORK/probe-gate4" | tr '\n' ' ')]"
[ -z "$(libs_of "$WORK/probe-gate4")" ] && ok \
  || bad "#2634 libs_of counts an advisory hook's stand ins as needed, which the advisory section does not ask of them: it listed [$(libs_of "$WORK/probe-gate4" | tr '\n' ' ')]"

# The gates the run below takes each library away from: the refusing ones that need a library.
library_gates(){ # library_gates <settings> <hooks dir>
  local g
  refusing_gates "$1" "$2" | while IFS= read -r g; do
    if [ -n "$(libs_of "$2/$g" gate)" ]; then printf '%s\n' "$g"; fi
  done
}
library_gates "$SETTINGS" "$DIR" > "$WORK/needing"

# The tables of this suite are the recorded list of what it judges, held both ways against its scans
# (#3414, the mechanism #3411 gave test-sleep-silence.sh). A gate the scan finds and the table lacks
# fails, and so does a gate the table names that the scan no longer finds: its registration removed
# from the settings, or its refusal or its library moved where the scan cannot see it. Either way the
# gate fails by name until the same change takes its row out of the table, where a reviewer sees it.
# vanished_from_scan <found> <table> <scan> -> per gate the table names, "ok<TAB>check" or
# "FAIL<TAB>check<TAB>why"
vanished_from_scan(){
  awk -F '\t' -v scan="$3" '
    FILENAME == ARGV[1] { found[$1] = 1; next }
    $1 == "" || seen[$1]++ { next }
    ($1 in found) { printf "ok\t%s is still found by the scan %s\n", $1, scan; next }
    { printf "FAIL\t%s is still found by the scan %s\tthe table of this suite names it and the scan no longer finds it: its registration was removed, or its refusal or its library moved where the scan cannot see it. Find where its refusal went, and take its row out of the table in the same change\n", $1, scan }
  ' "$1" "$2"
}
tally_verdicts(){ # tally_verdicts <file of verdict lines>
  local verdict name why
  while IFS=$'\t' read -r verdict name why; do
    [ -n "$verdict" ] || continue
    if [ "$verdict" = ok ]; then ok; else bad "$name: ${why:-no reason given}"; fi
  done < "$1"
}
LIBRARY_SCAN="for refusing PreToolUse gates that need a library"
BLOCKING_SCAN="for PreToolUse gates registered with onFailure block"
# `bash payload/hooks/test-gates-fail-closed.sh --list-found` prints what each scan finds in this
# tree, the gates each table must name, and stops before any gate is run. The scans above still run,
# so a FAIL line among the listing is one of theirs.
if [ "${1:-}" = --list-found ]; then
  awk '{ print "library\t" $0 }' "$WORK/needing"
  registered_pre "$SETTINGS" block | awk '{ print "blocking\t" $0 }'
  exit 0
fi
vanished_from_scan "$WORK/needing" "$WORK/table" "$LIBRARY_SCAN" > "$WORK/vanished-library"
tally_verdicts "$WORK/vanished-library"

# Each run is fed from a file rather than a pipe from python3, which a gate leaving early would
# kill, and in a folder named by a number: a folder named after the gate or the library would put
# push, merge or payload into the payload's cwd and so into every command's raw text.
# Under a HOME of the gate copy's own, as run_judged below does, so whatever a gate records by
# default under ~/.claude (the record of wrapped command refusals among them) lands in the
# throwaway. Without it, a direct run of this suite, where run-all-tests.sh has exported no throwaway
# record, wrote two "eval, reader-lib-missing" refusals into the Mac's real one every time (#2126).
# The record's own override is cleared so the refusal lands under that HOME however the suite is run.
run_gate(){ # run_gate <gate copy> <command> <cwd> -> OUT and RC
  local home
  home="$(dirname "$1")/home"
  mkdir -p "$home"
  case "$2" in
    @*) fixture_payload "$2" "$(dirname "$1")" > "$WORK/in.json" ;;
    *) payload_for "$2" "$3" > "$WORK/in.json" ;;
  esac
  # fresh-worktree-base-gate.sh keeps its per session record under TMPDIR by default; under that HOME
  # too, so no run leaves one on the Mac.
  OUT="$( cd "$3" && env -u WRAPPED_REFUSAL_LEDGER_DIR HOME="$home" FRESH_WORKTREE_STATE_DIR="$home/fresh-worktree-state" bash "$1" < "$WORK/in.json" 2>&1 )"; RC=$?
}
n=0
for g in $(cat "$WORK/needing"); do
  # Only a library the gate needs: one it sources as optional is not taken away here. One it loads
  # with an examined stand in is taken away in the last section instead (#2634).
  libs="$(libs_of "$DIR/$g" gate)"
  row="$(awk -F '\t' -v g="$g" '$1 == g' "$WORK/table")"
  if [ -z "$row" ]; then
    bad "$g sources a library and can refuse, and is not in this suite's table, so nothing runs it with that library gone"
    continue
  fi
  IFS=$'\t' read -r _ judged override <<< "$row"
  for lib in $libs; do
    # A gate that lets a missing library through may still name one whose absence it refuses.
    want=2
    case "$override" in
      allow0*"refuse $lib "*) ;;
      allow0*) want=0 ;;
    esac
    n=$((n + 1))
    T="$WORK/$n"
    mkdir -p "$T/repo"
    cp "$DIR/$g" "$T/$g"
    cp -RL "$DIR/lib" "$T/lib"
    rm -f "$T/lib/$lib"
    run_gate "$T/$g" "$judged" "$T/repo"
    if [ "$RC" -eq "$want" ]; then ok; else bad "$g with lib/$lib missing: '$judged' should exit $want, exited $RC, said: ${OUT:0:200}"; fi
    # The refusal it records lands in this run's own HOME, never in the Mac's real record of wrapped
    # command refusals, which a direct run of this suite used to fill with these fixtures (#2126).
    if [ "$g" = check-wrapped-commands.sh ]; then
      if grep -q -F 'reader-lib-missing' "$T/home/.claude/state/wrapped-commands/refusals.tsv" 2>/dev/null; then ok
      else bad "$g with lib/$lib missing: its refusal should be recorded under the run's own HOME ($T/home), so a direct run of this suite never writes the real record (#2126); nothing was recorded there"; fi
    fi
    # Named by the file, or for the gates that allow by the library's own name. A
    # library missing beneath another is reported as the one the gate sourced, which is what failed
    # to load from where the gate stands.
    named=0
    case "$OUT" in *"${lib%.sh}"*) named=1 ;; esac
    for d in $(grep -E "$SRC_RE" "$DIR/$g" | grep -o -E 'lib/[a-z-]+\.sh' | sort -u); do
      case "$OUT" in *"$d"*) named=1 ;; esac
    done
    [ "$named" -eq 1 ] && ok || bad "$g with lib/$lib missing: the message should name the library that did not load, said: ${OUT:0:200}"
    [ "$want" -eq 2 ] || continue
    run_gate "$T/$g" "ls -la" "$T/repo"
    if [ "$RC" -eq 0 ]; then ok; else bad "$g with lib/$lib missing: a command it does not judge should pass, exited $RC, said: ${OUT:0:200}"; fi
    # A gate that refuses for one library alone reads no override with it gone, which the rows of
    # the next section hold.
    case "$override" in -|allow0*) continue ;; esac
    run_gate "$T/$g" "$override=1 $judged" "$T/repo"
    if [ "$RC" -eq 0 ]; then ok; else bad "$g with lib/$lib missing: its override $override=1 should still pass the command, exited $RC, said: ${OUT:0:200}"; fi
  done
done

# ---------------------------------------------------------------------------
echo "a gate that reads a push's commits through lib/push-changes.sh says so when lib/push-git.sh, which that library loads, is missing or holds nothing (claude-config#3925)"
for g in require-tests-before-push.sh simplify-before-push.sh scanners-before-push.sh; do
  for state in missing emptied; do
    n=$((n + 1))
    T="$WORK/$n"
    mkdir -p "$T/repo"
    cp "$DIR/$g" "$T/$g"
    cp -RL "$DIR/lib" "$T/lib"
    rm -f "$T/lib/push-git.sh"
    [ "$state" = missing ] || : > "$T/lib/push-git.sh"
    run_gate "$T/$g" "git push origin feature" "$T/repo"
    case "$g>$RC>$OUT" in
      scanners-before-push.sh'>2>'*"lib/push-changes.sh"*"claude-sync pull"*) ok ;;
      scanners-before-push.sh*) bad "#3925 $g with lib/push-git.sh $state should refuse the push as it does with lib/push-changes.sh missing, naming that library and claude-sync pull: exited $RC, said: ${OUT:0:300}" ;;
      *'>0>'*"DID NOT RUN"*"lib/push-git.sh"*"claude-sync pull"*) ok ;;
      *) bad "#3925 $g with lib/push-git.sh $state should say it did not run, naming lib/push-git.sh and claude-sync pull, as it says so with lib/push-changes.sh missing: exited $RC, said: ${OUT:0:300}" ;;
    esac
    case "$OUT" in
      *"could not read"*|*"git said"*) bad "#3925 $g with lib/push-git.sh $state reads as a failure of git, which it is not: ${OUT:0:300}" ;;
      *) ok ;;
    esac
  done
done

echo "a push gate refuses when lib/push-scope.sh is missing, or in place and leaves a function it calls undefined (claude-config#4117)"

# The run above takes a library away, which the gates marked allow0 let through saying so, all but
# lib/push-scope.sh. A file that is in place and unusable is another state: one holding nothing
# loads with no error and defines nothing, one cut short inside a function fails to load, and one
# cut between two functions loads with no error and defines only what stands above the cut. With
# any of them, as with the file missing, the gate cannot tell a push from any other command. So
# each allow0 gate that judges a push is run on a copy of the hooks with the library whole, emptied,
# cut at the line that opens its reader, cut between the reader and the function that says whether
# a command pushes, cut below every function the gate calls, and taken away. It must refuse the
# push for all but the first, naming the file and no cause that is not the real one (a file in
# place is never called missing, and a missing one never called empty or cut short), pass any other
# command in silence, and read no override, since the raw text cannot say where in the command one
# stands. With the file missing it must also say where to copy it back from.
awk -F '\t' '$2 ~ /^git push / && $3 ~ /^allow0/ { print $1 }' "$WORK/table" > "$WORK/unusable-gates"
for g in require-tests-before-push.sh simplify-before-push.sh check-public-assets.sh; do
  grep -q -x -F "$g" "$WORK/unusable-gates" && ok \
    || bad "#4117 $g is not among the allow0 gates this suite's table judges by a push, so nothing runs it with lib/push-scope.sh in place and unusable"
done
unusable_override(){ # unusable_override <gate> -> the override the gate reads with its library whole
  case "$1" in
    require-tests-before-push.sh) printf 'SKIP_TEST_CHECK' ;;
    simplify-before-push.sh) printf 'SKIP_SIMPLIFY_CHECK' ;;
    check-public-assets.sh) printf 'SKIP_ASSET_CHECK' ;;
    # A gate with no override named here has none to try, and a command starting "=1" would be
    # refused whatever the gate reads, so the row is failed by name and never run on it.
    *) return 1 ;;
  esac
}
# The check a gate makes after loading must ask for every function of the library the gate reaches:
# one cut cleanly between two functions loads with no error and defines the ones above the cut, so a
# check that asks for one of those passes it, and the first call to one below the cut is a command
# not found the gate carries on past. Each gate hands a list of names to declare -F on the line
# that loads the library: its own PS_NEEDS, or PC_PS_NEEDS in lib/push-changes.sh for the two gates
# that judge through that library, which must not each keep a copy of it. A gate also calls the
# library through the other libraries it loads, which run in the gate's shell with whatever the
# load left defined, so their calls count as the gate's.
# needs_list_name <gate file> -> the array the gate's load of lib/push-scope.sh hands to declare -F
needs_list_name(){
  sed -n -E 's/^\{ \. "\$HOOK_DIR\/lib\/push-scope\.sh" 2>\/dev\/null && declare -F "\$\{([A-Z_]+)\[@\]\}" >\/dev\/null; \} \|\| \{$/\1/p' "$1"
}
# needs_list <list name> <file>... -> the names the list holds, read from the one line that sets it
needs_list(){
  local name="$1"
  shift
  cat "$@" | grep -E "^$name=\\(" | tr -cs 'a-z0-9_' '\n' | grep '^ps_' | sort -u
}
# unchecked_ps_calls <list name> <library> <gate file> [<another library the gate loads>...] -> each
# function the library defines that the gate's code, or one of those libraries, names outside the
# line setting the list and the list does not hold
unchecked_ps_calls(){
  local defined needs called f name="$1" lib="$2"
  shift 2
  defined="$(grep -o -E '^ps_[a-z][a-z0-9_]*\(\)' "$lib" | sed 's/()$//' | sort -u)"
  needs="$(needs_list "$name" "$@")"
  called="$(cat "$@" | grep -v -E '^[[:space:]]*#' | grep -v -E "^$name=\\(" | grep -o -E '(^|[^A-Za-z0-9_])ps_[a-z][a-z0-9_]*' | sed 's/^[^p]//' | sort -u)"
  for f in $called; do
    case $'\n'"$defined"$'\n' in *$'\n'"$f"$'\n'*) ;; *) continue ;; esac
    case $'\n'"$needs"$'\n' in *$'\n'"$f"$'\n'*) ;; *) printf '%s\n' "$f" ;; esac
  done
}
# The last function the library defines, of any name. A list that holds it refuses every cut above
# it, which covers the helpers the listed functions call further down the file.
last_defined="$(grep -o -E '^[a-z_][a-z0-9_]*\(\)' "$DIR/lib/push-scope.sh" | tail -n 1 | sed 's/()$//')"
for g in $(cat "$WORK/unusable-gates"); do
  list="$(needs_list_name "$DIR/$g")"
  if [ -n "$list" ]; then ok
  else bad "#4117 $g does not load lib/push-scope.sh on a line that hands declare -F a list of names, so nothing holds that the library defined what the gate calls"; continue; fi
  also=()
  for l in $(grep -E "$SRC_RE" "$DIR/$g" | grep -o -E 'lib/[a-z-]+\.sh' | sort -u); do
    [ "$l" = lib/push-scope.sh ] || [ ! -f "$DIR/$l" ] || also+=("$DIR/$l")
  done
  held="$(needs_list "$list" "$DIR/$g" ${also[@]+"${also[@]}"} | tr '\n' ' ')"
  if [ -n "$held" ]; then ok
  else bad "#4117 $g asks declare -F for the names in $list, and no line in the gate or a library it loads sets that list, so the check asks for nothing"; fi
  unchecked="$(unchecked_ps_calls "$list" "$DIR/lib/push-scope.sh" "$DIR/$g" ${also[@]+"${also[@]}"} | tr '\n' ' ')"
  if [ -z "$unchecked" ]; then ok
  else bad "#4117 $g calls a function of lib/push-scope.sh, itself or through a library it loads, that $list does not hold, so a library cut above that function passes the gate's check: $unchecked"; fi
  case " $held" in
    *" $last_defined "*) ok ;;
    *) bad "#4117 $list, which $g asks for, does not hold $last_defined, the last function lib/push-scope.sh defines, so a cut below the listed functions and above a helper they call passes the gate's check" ;;
  esac
done
# The two gates that judge through lib/push-changes.sh ask for its one list, never a copy each.
for g in require-tests-before-push.sh simplify-before-push.sh; do
  [ "$(needs_list_name "$DIR/$g")" = PC_PS_NEEDS ] && ok \
    || bad "#4117 $g should ask for PC_PS_NEEDS, the list lib/push-changes.sh holds for both gates that judge through it, and asks for: $(needs_list_name "$DIR/$g")"
done
# A copy of lib/push-changes.sh that holds no list would leave declare -F asked with no names, which
# answers yes whatever the other library defines. The two gates say the list is not there and let the
# call through, as they do with that file missing, and never go on to a check that asks for nothing.
for g in require-tests-before-push.sh simplify-before-push.sh; do
  n=$((n + 1))
  T="$WORK/$n"
  mkdir -p "$T/repo"
  cp "$DIR/$g" "$T/$g"
  cp -RL "$DIR/lib" "$T/lib"
  : > "$T/lib/push-changes.sh"
  run_gate "$T/$g" "git push origin feature" "$T/repo"
  case "$RC:$OUT" in
    0:*push-changes*"holds no list"*) ok ;;
    *) bad "#4117 $g with lib/push-changes.sh emptied should let the push through saying that library holds no list of the functions to ask for, exited $RC, said: ${OUT:0:300}" ;;
  esac
done
# The scan is seen to fire on a call the list lacks, and to stay quiet on a comment, on a function
# another library defines and on a call the list holds.
printf '%s\n' 'ps_alpha() { :; }' 'ps_beta() { :; }' 'ps_gamma() { :; }' > "$WORK/probe-needs-lib"
printf '%s\n' 'PS_NEEDS=(ps_alpha)' '# ps_gamma is named in a comment' 'x="$(ps_alpha)"' 'ps_beta "$x" || exit 0' 'ps_elsewhere "$x"' \
  '{ . "$HOOK_DIR/lib/push-scope.sh" 2>/dev/null && declare -F "${PS_NEEDS[@]}" >/dev/null; } || {' '}' > "$WORK/probe-needs-gate"
[ "$(needs_list_name "$WORK/probe-needs-gate")" = PS_NEEDS ] && ok \
  || bad "#4117 the probe gate's load line should be read as asking for PS_NEEDS, read: $(needs_list_name "$WORK/probe-needs-gate")"
[ "$(unchecked_ps_calls PS_NEEDS "$WORK/probe-needs-lib" "$WORK/probe-needs-gate" | tr '\n' ' ')" = "ps_beta " ] && ok \
  || bad "#4117 the scan for a library function a gate calls and does not check should report ps_beta alone for the probe, reported: $(unchecked_ps_calls PS_NEEDS "$WORK/probe-needs-lib" "$WORK/probe-needs-gate" | tr '\n' ' ')"
# And on a call made through another library the gate loads.
printf '%s\n' 'helper() { ps_gamma "$1"; }' > "$WORK/probe-needs-also"
[ "$(unchecked_ps_calls PS_NEEDS "$WORK/probe-needs-lib" "$WORK/probe-needs-gate" "$WORK/probe-needs-also" | tr '\n' ' ')" = "ps_beta ps_gamma " ] && ok \
  || bad "#4117 the scan should also report ps_gamma, which the probe gate calls through another library it loads, reported: $(unchecked_ps_calls PS_NEEDS "$WORK/probe-needs-lib" "$WORK/probe-needs-gate" "$WORK/probe-needs-also" | tr '\n' ' ')"
# The fixtures are read to be what the rows below say they are (L48), without loading any: the
# emptied file holds no bytes, the cut one is the library as far as the line that opens its reader
# and no further, so it ends inside a function that nothing closes, and the one cut between
# functions is the library as far as the line before ps_is_git_push is defined, so it holds the
# whole reader and no ps_is_git_push.
U="$WORK/unusable"
mkdir -p "$U"
: > "$U/empty.sh"
awk '{ print } /^ps_parse_payload\(\) \{/ { exit }' "$DIR/lib/push-scope.sh" > "$U/cut.sh"
awk '/^ps_is_git_push\(\) \{/ { exit } { print }' "$DIR/lib/push-scope.sh" > "$U/between.sh"
if grep -q -E '^ps_parse_payload\(\) \{' "$U/between.sh" && ! grep -q -E '^ps_is_git_push\(\)' "$U/between.sh" \
  && [ "$(wc -l < "$U/between.sh" | tr -d ' ')" -lt "$(wc -l < "$DIR/lib/push-scope.sh" | tr -d ' ')" ]; then ok
else bad "#4117 the library fixture cut between functions should hold the line opening ps_parse_payload, no definition of ps_is_git_push, and fewer lines than lib/push-scope.sh ($(wc -l < "$U/between.sh" | tr -d ' ') of $(wc -l < "$DIR/lib/push-scope.sh" | tr -d ' '))"; fi
# The last stands for a cut below every function a gate calls: the whole library, then the line
# that opens one more function and nothing to close it, so every name is defined and the load fails.
{ cat "$DIR/lib/push-scope.sh"; printf '%s\n' 'ps__cut_below_here() {'; } > "$U/late.sh"
if [ "$(tail -n 1 "$U/late.sh")" = 'ps__cut_below_here() {' ] \
  && [ "$(wc -l < "$U/late.sh" | tr -d ' ')" -gt "$(wc -l < "$DIR/lib/push-scope.sh" | tr -d ' ')" ]; then ok
else bad "#4117 the library fixture cut below every function should be lib/push-scope.sh whole with one unclosed function opened after it"; fi
if [ -f "$U/empty.sh" ] && [ ! -s "$U/empty.sh" ]; then ok
else bad "#4117 the emptied library fixture should be a file of no bytes"; fi
cut_last="$(tail -n 1 "$U/cut.sh")"
cut_lines="$(wc -l < "$U/cut.sh" | tr -d ' ')"
case "$cut_last" in
  "ps_parse_payload() {"*) [ "$cut_lines" -lt "$(wc -l < "$DIR/lib/push-scope.sh" | tr -d ' ')" ] && ok \
    || bad "#4117 the cut library fixture is as long as lib/push-scope.sh, so it is not cut short" ;;
  *) bad "#4117 the cut library fixture should end at the line opening ps_parse_payload, so that it ends inside a function nothing closes; its last line of $cut_lines is: ${cut_last:0:120}" ;;
esac
for g in $(cat "$WORK/unusable-gates"); do
  gate_override="$(unusable_override "$g")" || gate_override=""
  if [ -n "$gate_override" ]; then ok
  else bad "#4117 $g is an allow0 gate judged by a push and unusable_override names no override for it, so nothing tries its override with lib/push-scope.sh in place and unusable; name the override it reads with the library whole"; fi
  for state in whole empty cut between late missing; do
    n=$((n + 1))
    T="$WORK/$n"
    mkdir -p "$T/repo"
    cp "$DIR/$g" "$T/$g"
    cp -RL "$DIR/lib" "$T/lib"
    what="in place and unusable ($state)"
    case "$state" in
      whole) ;;
      missing) rm -f "$T/lib/push-scope.sh"; what="missing" ;;
      *) cp "$U/$state.sh" "$T/lib/push-scope.sh" ;;
    esac
    run_gate "$T/$g" "git push origin feature" "$T/repo"
    if [ "$state" = whole ]; then
      # With the library whole the same call in the same folder is not refused, so a refusal below is
      # about the file and never about the call or the folder (L1).
      if [ "$RC" -ne 2 ]; then ok; else bad "#4117 $g with lib/push-scope.sh whole refused the push the rows below judge, so a refusal with the file unusable would prove nothing: ${OUT:0:200}"; fi
      continue
    fi
    if [ "$RC" -eq 2 ]; then ok; else bad "#4117 $g with lib/push-scope.sh $what: a push should exit 2, exited $RC, said: ${OUT:0:200}"; fi
    # The gate names its own folder as the shell resolves it, which a throwaway folder's path with a
    # doubled slash does not spell the same way.
    named_file="$(cd "$T" && pwd)/lib/push-scope.sh"
    case "$OUT" in *"$named_file"*) ok ;; *) bad "#4117 $g with lib/push-scope.sh $what: the refusal should name the file, $named_file, said: ${OUT:0:200}" ;; esac
    case "$state:$OUT" in
      missing:*"did not parse"*|missing:*"cut short"*|missing:*"did not define"*|missing:*"ended in an error"*)
        bad "#4117 $g with lib/push-scope.sh $what names a cause that is not the real one, a payload that did not parse or a file in place that is empty, cut short or failed to load: ${OUT:0:300}" ;;
      missing:*) ok ;;
      *"did not parse"*|*"library missing"*|*"is missing"*) bad "#4117 $g with lib/push-scope.sh $what names a cause that is not the real one, a payload that did not parse or a file that is missing: ${OUT:0:200}" ;;
      *) ok ;;
    esac
    # The refusal says what the load left the gate without: the functions it calls that the file does
    # not define, or, with every one defined, that the load ended in an error.
    case "$state" in
      between) case "$OUT" in *"did not define"*ps_is_git_push*) ok ;; *) bad "#4117 $g with lib/push-scope.sh cut between functions: the refusal should say the file did not define ps_is_git_push, said: ${OUT:0:300}" ;; esac ;;
      late) case "$OUT" in *"ended in an error"*) ok ;; *) bad "#4117 $g with lib/push-scope.sh cut below every function the gate calls: the refusal should say that loading the file ended in an error, said: ${OUT:0:300}" ;; esac ;;
      # A missing file is said to be missing, and the way back is a copy from the clone the sync
      # runs from, made in a terminal: a command naming the file is itself refused while it is gone.
      missing)
        case "$OUT" in *"is missing"*) ok ;; *) bad "#4117 $g with lib/push-scope.sh missing: the refusal should say the file is missing, said: ${OUT:0:300}" ;; esac
        case "$OUT" in *"claude-config-sync"*"terminal"*) ok ;; *) bad "#4117 $g with lib/push-scope.sh missing: the refusal should say to copy the file back from the clone claude-sync runs from, in a terminal, said: ${OUT:0:600}" ;; esac ;;
    esac
    run_gate "$T/$g" "ls -la" "$T/repo"
    if [ "$RC" -eq 0 ] && [ -z "$OUT" ]; then ok; else bad "#4117 $g with lib/push-scope.sh $what: a command it does not judge should pass in silence, exited $RC, said: ${OUT:0:200}"; fi
    # A gate with no override named was failed above, once, and has none to try here.
    [ -n "$gate_override" ] || continue
    run_gate "$T/$g" "$gate_override=1 git push origin feature" "$T/repo"
    if [ "$RC" -eq 2 ]; then ok; else bad "#4117 $g with lib/push-scope.sh $what: its override should not pass a push the gate could not read, exited $RC, said: ${OUT:0:200}"; fi
  done
done

# ---------------------------------------------------------------------------
echo "every python3 reader of stdin reads what jq reads (claude-config#1900)"

# Measured first, so a red below is about the hooks and not this machine: python3 reading its stdin
# in text mode under a UTF-8 locale raises on a byte that is not UTF-8.
bad_byte_measured python-stdin "#1900 python3 text mode stdin on a byte that is not UTF-8" && ok
# And the form every reader uses reads it.
if [ "$(printf 'a\xffb' | LC_ALL="$BAD_BYTE_LOCALE" python3 -c 'import sys; print(len(sys.stdin.buffer.read().decode("utf-8", "replace")))')" = "3" ]; then ok
else bad "sys.stdin.buffer.read().decode(\"utf-8\", \"replace\") did not read a byte that is not UTF-8 as one character"; fi

# Text mode stdin: .read(), iterating it, json.load on it, or handing it on as a file.
TEXT_RE='sys\.stdin\.read\(|json\.load\(sys\.stdin\)|in sys\.stdin([^.]|$)|return sys\.stdin[[:space:]]*$|sys\.stdin\.readline'
text_reads(){ # text_reads <file>... -> file:line of each text mode read of stdin
  grep -n -E "$TEXT_RE" "$@" 2>/dev/null
}
# The hooks, and every script under payload/skills, which reads gh's answers the same way (#1923).
files=()
for f in "$DIR"/*.sh "$DIR"/*.py "$DIR"/lib/*.sh "$DIR"/lib/*.py; do
  case "$(basename "$f")" in test-*|test_*) continue ;; esac
  files+=("$f")
done
nhooks="${#files[@]}"
# Only what the sync carries: lib/unmanaged-skills.sh is the one list of what it leaves alone (#2001).
. "$DIR/lib/unmanaged-skills.sh" && declare -F carried_skill_paths >/dev/null || {
  echo "FAIL: $(basename "$0"): lib/unmanaged-skills.sh is missing or holds no carried_skill_paths, so the stdin scan cannot tell a skill the sync carries from one it leaves alone."
  printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$((fail + 1))"
  exit 1
}
skill_scripts(){ # skill_scripts <skills dir> -> each script there the stdin scan reads
  find "$1" -name fixtures -prune -o -type f \( -name '*.sh' -o -name '*.py' \) ! -name 'test-*' ! -name 'test_*' -print 2>/dev/null \
    | carried_skill_paths "$1" | sort
}
# Read into a variable first, never through process substitution, whose child bash 3.2 never waits
# for and whose exit can cut short what this suite prints next (L1035, #1989).
skill_list="$(skill_scripts "$DIR/../skills")"
while IFS= read -r f; do [ -n "$f" ] && files+=("$f"); done <<SKILL_LIST
$skill_list
SKILL_LIST
[ "$(( ${#files[@]} - nhooks ))" -ge 20 ] && ok || bad "only $(( ${#files[@]} - nhooks )) scripts were found under $DIR/../skills, so the stdin scan is not reading the skills"
hits="$(text_reads "${files[@]}" | sed "s#^$DIR/##")"
if [ -z "$hits" ]; then ok; else bad "a python3 reader takes stdin in text mode, which raises on a byte jq reads as U+FFFD; read sys.stdin.buffer and decode with errors=\"replace\":
$hits"; fi
printf '%s\n' '    d = json.load(sys.stdin)' 'for line in sys.stdin:' 'x = sys.stdin.read()' > "$WORK/probe-py"
[ "$(text_reads "$WORK/probe-py" | wc -l | tr -d ' ')" = "3" ] && ok || bad "the stdin scan does not fire on each of the three shapes the hooks held"
printf '%s\n' 'x = sys.stdin.buffer.read().decode("utf-8", "replace")' > "$WORK/probe-py2"
[ -z "$(text_reads "$WORK/probe-py2")" ] && ok || bad "the stdin scan fires on the buffered read it asks for"

# Run from the installed copy, the skills folder also holds what the sync never carries: the Claude
# app's downloads under skills/synced and Claude Code's skills/.trash (claude-config#2001). A reader
# there is nobody's to fix, so the scan leaves out exactly what lib/unmanaged-skills.sh says the sync
# leaves out, and still reads the same script in a real skill, including one inside a folder of the
# real skill that merely happens to be called synced.
for d in synced/acct/skill-a/scripts .trash/stamp/skill-a/scripts real-skill/scripts real-skill/synced real-skill/.trash/old; do
  mkdir -p "$WORK/skills/$d"
  printf '%s\n' 'import sys' 'x = sys.stdin.read()' > "$WORK/skills/$d/reader.py"
done
got="$(skill_scripts "$WORK/skills" | sed "s#^$WORK/skills/##" | tr '\n' ' ')"
[ "$got" = "real-skill/scripts/reader.py real-skill/synced/reader.py " ] && ok \
  || bad "#2001 the stdin scan should read the real skill's scripts and nothing under skills/synced or any .trash, read: $got"
skill_hits=()
skill_list="$(skill_scripts "$WORK/skills")"
while IFS= read -r f; do [ -n "$f" ] && skill_hits+=("$f"); done <<SKILL_LIST
$skill_list
SKILL_LIST
[ "$(text_reads ${skill_hits[@]+"${skill_hits[@]}"} | wc -l | tr -d ' ')" = 2 ] && ok \
  || bad "#2001 the stdin scan should still report the text mode reader in each of the real skill's two scripts"

# ---------------------------------------------------------------------------
echo "every hook takes its payload through the shared reader (claude-config#1944)"

# Every registered hook, of every event, and the files it runs.
python3 - "$SETTINGS" > "$WORK/all-hooks" <<'PY'
import json, re, sys
d = json.load(open(sys.argv[1]))
seen = set()
for ev, groups in d.get("hooks", {}).items():
    for g in groups:
        for h in g.get("hooks", []):
            m = re.search(r"hooks/([A-Za-z0-9_.-]+\.sh)", h.get("command", ""))
            if m and m.group(1) not in seen:
                seen.add(m.group(1))
                print(m.group(1))
PY
ALL_HOOKS=()
while IFS= read -r h; do [ -f "$DIR/$h" ] && ALL_HOOKS+=("$h"); done < "$WORK/all-hooks"
[ "${#ALL_HOOKS[@]}" -ge 50 ] && ok || bad "only ${#ALL_HOOKS[@]} registered hook scripts were found in $SETTINGS, so the enumeration is reading the wrong thing"

# A hook's stdin taken with cat and never cleaned. Two shapes are fine: payload="$(ps_read_payload)",
# and a raw capture that a later line cleans in place, payload="$(ps_clean_payload "$payload")", which
# a hook uses when it searches the raw text for its words before loading anything, so that the
# commonest call leaves without a library. Also fine is a capture inside the block a hook runs when
# lib/push-scope.sh did not load, where the reader is exactly what is missing and the raw text is only
# searched for words: the block opened by a source of push-scope.sh, or of merge-target.sh which
# sources it, whose failure branch is `|| {`, ending at the closing brace at that line's own indent.
raw_captures(){ # raw_captures <file>... -> file:line of each stdin capture nothing cleans
  awk '
    function flush(   v) { for (v in cap) if (!(v in cleaned) || cleaned[v] < capn[v]) print cap[v]; delete cap; delete capn; delete cleaned }
    FNR == 1 { flush(); inblk = 0; ind = "" }
    {
      if (inblk) {
        if ($0 ~ "^" ind "}") inblk = 0
        next
      }
      if ($0 ~ /lib\/(push-scope|merge-target)\.sh/ && $0 ~ /\|\|[[:space:]]*\{[[:space:]]*$/) {
        inblk = 1; match($0, /^[[:space:]]*/); ind = substr($0, 1, RLENGTH); next
      }
      if ($0 ~ /^[[:space:]]*#/) next
      if (match($0, /[A-Za-z_][A-Za-z0-9_]*=["]?\$\(cat( 2>\/dev\/null)?( \|\| true)?\)/)) {
        v = substr($0, RSTART); sub(/=.*/, "", v)
        if (!(v in cap)) { cap[v] = FILENAME ":" FNR ": " $0; capn[v] = FNR }
      }
      if (match($0, /[A-Za-z_][A-Za-z0-9_]*="\$\(ps_clean_payload "\$[A-Za-z_][A-Za-z0-9_]*"\)"/)) {
        v = substr($0, RSTART); sub(/=.*/, "", v); cleaned[v] = FNR
      }
    }
    END { flush() }' "$@"
}
caps="$(cd "$DIR" && raw_captures "${ALL_HOOKS[@]}")"
if [ -z "$caps" ]; then ok; else bad "a hook takes its payload off stdin with cat, so a lone surrogate escape in it reaches jq, which then reads nothing; take it with payload=\"\$(ps_read_payload)\" from lib/push-scope.sh:
$caps"; fi
printf '%s\n' 'payload="$(cat)"' 'input=$(cat)' 'x="$(cat 2>/dev/null || true)"' > "$WORK/probe-cap"
[ "$(raw_captures "$WORK/probe-cap" | wc -l | tr -d ' ')" = "3" ] && ok || bad "the capture scan does not fire on each of the three shapes the hooks held"
printf '%s\n' '{ . "$HOOK_DIR/lib/push-scope.sh" 2>/dev/null && declare -F ps_read_payload >/dev/null; } || {' '  payload="$(cat)"' '}' 'payload="$(ps_read_payload)"' 'raw="$(cat)"' 'case "$raw" in *push*) ;; *) exit 0 ;; esac' 'raw="$(ps_clean_payload "$raw")"' > "$WORK/probe-cap2"
[ -z "$(raw_captures "$WORK/probe-cap2")" ] && ok || bad "the capture scan fires on the library missing block, on the reader it asks for, or on a capture cleaned in place: $(raw_captures "$WORK/probe-cap2")"
printf '%s\n' 'other="$(ps_clean_payload "$other")"' 'payload="$(cat)"' > "$WORK/probe-cap3"
[ -n "$(raw_captures "$WORK/probe-cap3")" ] && ok || bad "the capture scan accepts a capture cleaned only above it, or cleaned under another name"

# ---------------------------------------------------------------------------
echo "an advisory hook that cannot load a library says it did not run (claude-config#1922)"

# Every registered hook, not only the refusing ones: an advisory hook sourcing its library with a bare
# exit 0 went quiet, which reads exactly like a call it had nothing to say about.
found=""
for h in "${ALL_HOOKS[@]}"; do s="$(allowing_sources "$DIR/$h")"; [ -n "$s" ] && found="$found$s"$'\n'; done
if [ -z "$found" ]; then ok; else bad "a hook stops in silence when a library it sources cannot be loaded; say it did not run through hook_allow_notice:
$found"; fi

# And run: each named advisory hook, with each library it needs taken away, on a call it acts on,
# says once that it did not run, naming the file, and allows the call. A table, since each acts on a
# different call; a registered hook that sources a library and is in neither table fails below.
declare_advisory(){ printf '%s\t%s\t%s\n' "$1" "$2" "$3"; }
{
  declare_advisory rtk-rewrite.sh          PreToolUse   "gh api repos/o/r"
  declare_advisory lessons-advisory.sh     PreToolUse   "git push origin feature"
  declare_advisory ai-review-on-push.sh    PostToolUse  "git push origin feature"
  declare_advisory ai-review-on-pr.sh      PostToolUse  "gh pr create --title x --body y"
  declare_advisory ai-review-nudge.sh      UserPromptSubmit "-"
  declare_advisory durable-lesson-check.sh PostToolUse  "gh issue create --title x --body y"
  declare_advisory pr-merge-quiz.sh        PostToolUse  "gh pr merge 5 --squash"
  declare_advisory sync-main-to-dev.sh     PostToolUse  "gh pr merge 5 --squash"
  declare_advisory check-filed-issue-session.sh PostToolUse "gh issue create --title x --body y"
  declare_advisory payload-revert-warning.sh UserPromptSubmit "-"
  # issue-spool-session-end.sh is not here: it runs on SessionEnd, which discards a systemMessage,
  # so it declares a fallback for each library instead, and test-session-end-notice.sh runs it with
  # each one gone (claude-config#1949).
  declare_advisory sync-stuck-notice.sh    UserPromptSubmit "-"
  # announce-answer-note.sh runs after a picker, which this table's payloads cannot make. It loads
  # its library before it reads what the call was, so with the library gone it says so on any call,
  # this one included (claude-config#3742).
  declare_advisory announce-answer-note.sh PostToolUse  "gh pr view 5"
  # An Agent call, written agent: and the brief, whose brief names the branch it reviews.
  declare_advisory review-after-pr-nudge.sh PreToolUse "agent:REVIEWS BRANCH: feat/x"
} > "$WORK/advisory"
# A stand in rtk, so rtk-rewrite.sh reaches the reading it needs the library for on a machine with no
# rtk or a different one: it rewrites every command by putting rtk in front.
mkdir -p "$WORK/advbin"
printf '#!/bin/sh\ncase "$1" in --version) echo "rtk 0.31.0" ;; rewrite) echo "rtk $2" ;; *) exit 1 ;; esac\n' > "$WORK/advbin/rtk"
chmod +x "$WORK/advbin/rtk"
advisory_payload(){ # advisory_payload <event> <command> <cwd>
  python3 -c '
import json, sys
ev, cmd, cwd = sys.argv[1:4]
d = {"hook_event_name": ev, "session_id": "s", "cwd": cwd, "transcript_path": cwd + "/t.jsonl"}
if cmd.startswith("agent:"):
    d.update(tool_name="Agent", tool_input={"description": "Review", "prompt": cmd[len("agent:"):]})
elif cmd != "-":
    d.update(tool_name="Bash", tool_input={"command": cmd}, tool_response={"stdout": "", "stderr": ""})
else:
    d.update(prompt="hello")
print(json.dumps(d))' "$1" "$2" "$3"
}
# The refusing gates, PreToolUse hooks registered with onFailure block, are the section below's.
registered_pre "$SETTINGS" block > "$WORK/blocking"
for h in "${ALL_HOOKS[@]}"; do
  grep -q -x -F "$h" "$WORK/blocking" && continue
  libs="$(libs_of "$DIR/$h" | grep -v -x 'hook-notice.sh')"
  [ -n "$libs" ] || continue
  row="$(awk -F '\t' -v g="$h" '$1 == g' "$WORK/advisory")"
  if [ -z "$row" ]; then
    bad "$h is an advisory hook that sources a library, and is not in this suite's advisory table, so nothing runs it with that library gone"
    continue
  fi
  IFS=$'\t' read -r _ event acts <<< "$row"
  for lib in $libs; do
    n=$((n + 1))
    T="$WORK/$n"
    mkdir -p "$T/repo"
    cp "$DIR/$h" "$T/$h"
    cp -RL "$DIR/lib" "$T/lib"
    rm -f "$T/lib/$lib"
    advisory_payload "$event" "$acts" "$T/repo" > "$WORK/in.json"
    OUT="$( cd "$T/repo" && HOME="$T" PATH="$WORK/advbin:$PATH" CLAUDE_DETACHED_RUN= bash "$T/$h" < "$WORK/in.json" 2>/dev/null )"; RC=$?
    if [ "$RC" -eq 0 ]; then ok; else bad "$h with lib/$lib missing: an advisory hook must allow, exited $RC"; fi
    # "did not run", or "could not load", which is how payload-revert-warning.sh says it (#1924).
    v="$(hook_notice_verdict "$OUT" '(?i)did not run|could not load' 2>&1)"
    if [ -z "$v" ]; then ok; else bad "$h with lib/$lib missing should say once that it did not run: $v"; fi
    case "$OUT" in *"${lib%.sh}"*) ok ;; *)
      named=0
      for d in $(grep -E "$SRC_RE" "$DIR/$h" | grep -o -E 'lib/[a-z-]+\.sh' | sort -u); do case "$OUT" in *"$d"*) named=1 ;; esac; done
      [ "$named" -eq 1 ] && ok || bad "$h with lib/$lib missing: the notice should name the library that did not load, said: ${OUT:0:200}" ;;
    esac
  done
done

# ---------------------------------------------------------------------------
echo "every refusing gate judges a call it cannot parse by its raw text (claude-config#1922), and a lone surrogate escape changes no gate's decision (#1944)"

# The refusing gates, read above. Each judged call is a tool, its input with @@ where text holding the
# escape goes, any fields an agent's payload adds, and what the gate does with a call it cannot parse:
# refuse, or let it through saying so, by recorded decision.
[ "$(wc -l < "$WORK/blocking" | tr -d ' ')" -ge 30 ] && ok || bad "only $(wc -l < "$WORK/blocking" | tr -d ' ') blocking PreToolUse gates were found in $SETTINGS"
AGENT='{"agent_id": "a1b2c3d4"}'
# A transcript in which the agent committed with --no-verify, for the hand-back gate to compare.
mkdir -p "$WORK/hb"
python3 - "$WORK/hb/agent.jsonl" <<'PY'
import json, sys
with open(sys.argv[1], "w") as f:
    f.write(json.dumps({"type": "assistant", "message": {"role": "assistant", "content": [
        {"type": "tool_use", "id": "toolu_01", "name": "Bash", "input": {"command": "git commit --no-verify -m wip"}}]}}) + "\n")
    f.write(json.dumps({"type": "user", "message": {"role": "user", "content": [
        {"type": "tool_result", "tool_use_id": "toolu_01", "content": "done", "is_error": False}]}}) + "\n")
PY
# A session that has already sent two builders, so the builder model gate judges its next one (#2027).
python3 - "$WORK/hb/orchestrating.jsonl" <<'PY'
import json, sys
with open(sys.argv[1], "w") as f:
    for n in (1, 2):
        f.write(json.dumps({"type": "assistant", "message": {"role": "assistant", "content": [
            {"type": "tool_use", "id": "toolu_b%d" % n, "name": "Agent",
             "input": {"prompt": "build item %d" % n, "isolation": "worktree", "model": "opus"}}]}},
            separators=(",", ":")) + "\n")
PY
judged(){ printf '%s\t%s\t%s\t%s\t%s\n' "$1" "$2" "$3" "$4" "$5"; }
bash_call(){ python3 -c 'import json, sys; print(json.dumps({"command": sys.argv[1] + " && echo \"cut @@\"", "description": "cut @@"}))' "$1"; }
{
  judged payload-write-gate.sh        Bash "$(bash_call 'echo hi > payload/LESSONS.md')" '{}' refuse
  judged push-scope-notice.sh         Bash "$(bash_call 'git push origin feature')" '{}' refuse
  judged require-tests-before-push.sh Bash "$(bash_call 'git push origin feature')" '{}' "notice #1912"
  judged simplify-before-push.sh      Bash "$(bash_call 'git push origin feature')" '{}' "notice #1912"
  judged check-style-guide.sh         Bash "$(bash_call 'git push origin feature')" '{}' refuse
  judged check-grep-quiet-invert.sh   Bash "$(bash_call 'git push origin feature')" '{}' refuse
  judged check-duplication.sh         Bash "$(bash_call 'git push origin feature')" '{}' refuse
  judged check-public-assets.sh       Bash "$(bash_call 'git push origin feature')" '{}' "notice #1912"
  judged check-deferrals.sh           Bash "$(bash_call 'git push origin feature')" '{}' refuse
  judged check-doc-issue-refs.sh      Bash "$(bash_call 'git push origin feature')" '{}' refuse
  judged check-bundle-budget.sh       Bash "$(bash_call 'git push origin feature')" '{}' refuse
  judged check-closing-keyword.sh     Bash "$(bash_call "git commit -m 'does not close #4'")" '{}' refuse
  judged block-red-merge.sh           Bash "$(bash_call 'gh pr merge 5 --squash')" '{}' refuse
  judged design-score-gate.sh         Bash "$(bash_call 'gh pr merge 5 --squash')" '{}' refuse
  judged pr-review-gate.sh            Bash "$(bash_call 'gh pr merge 5 --squash')" '{}' refuse
  judged pr-review-push-gate.sh       Bash "$(bash_call 'git push origin feature')" '{}' refuse
  judged review-before-pr-gate.sh     Bash "$(bash_call 'gh pr create --title T --body B')" '{}' refuse
  judged require-changelog-tag.sh     Bash "$(bash_call 'gh pr merge 5 --squash')" '{}' refuse
  judged check-closing-merge.sh       Bash "$(bash_call 'gh pr merge 5 --squash')" '{}' refuse
  judged check-work-names-merge.sh    Bash "$(bash_call 'gh pr merge 5 --squash')" '{}' refuse
  judged lessons-merge-gate.sh        Bash "$(bash_call 'gh pr merge 5 --squash')" '{}' refuse
  judged check-work-names-publish.sh  Bash "$(bash_call 'gh pr create --title T --body B')" '{}' refuse
  judged require-verification-run.sh  Bash "$(bash_call 'gh pr merge 5 --squash')" '{}' refuse
  judged require-issue-fields.sh      Bash "$(bash_call "gh issue create --title 'x' --body 'y'")" '{}' refuse
  judged linux-sections-before-push.sh Bash "$(bash_call 'git push origin feature')" '{}' refuse
  judged scanners-before-push.sh      Bash "$(bash_call 'git push origin feature')" '{}' refuse
  judged check-add-scope.sh           Bash "$(bash_call 'git add -A')" '{}' refuse
  judged no-verify-gate.sh            Bash "$(bash_call 'git commit --no-verify -m wip')" "$AGENT" refuse
  judged amend-force-push-gate.sh     Bash "$(bash_call 'git commit --amend -m wip')" "$AGENT" refuse
  judged env-print-gate.sh            Bash "$(bash_call 'declare -p')" "$AGENT" refuse
  judged temp-worktree-gate.sh        Bash "$(bash_call 'git worktree add /tmp/wt-2528 -b fix/2528')" '{}' refuse
  judged check-gh-watch-interval.sh   Bash "$(bash_call 'gh run watch 5')" '{}' "notice #1912"
  judged check-gh-view-comments.sh    Bash "$(bash_call 'gh issue view 5 --comments')" '{}' "notice #1912"
  judged check-rtk-init.sh            Bash "$(bash_call 'rtk init -g')" '{}' refuse
  # In zsh -c, so it is refused whatever shell runs this suite (bash on the Linux runner).
  judged check-zsh-builtins.sh        Bash "$(bash_call "zsh -c 'log show --last 1m'")" '{}' refuse
  judged check-zsh-words.sh           Bash "$(bash_call "zsh -c 'G=\"git -C /x/y\"; \$G status'")" '{}' refuse
  judged check-command-rules.sh       Bash "$(bash_call 'gh auth switch')" '{}' refuse
  judged superseded-rerun-gate.sh     Bash "$(bash_call 'gh run rerun 5')" '{}' refuse
  judged check-screenshot-window.sh   Bash "$(bash_call 'screencapture -x /tmp/shot.png')" '{}' refuse
  judged check-wrapped-commands.sh    Bash "$(bash_call 'eval $CMD && git status')" '{}' refuse
  judged stacked-branch-delete-gate.sh Bash "$(bash_call 'git push origin :feat/x')" '{}' refuse
  # Five gates let a call they cannot parse through, saying so, by the decision each records in its
  # header: refusing there takes away the scratchpad, the hand-back or a browser with no remedy
  # inside the session, since what makes a payload unparseable is not something the agent can change.
  judged scratchpad-subagent-gate.sh  Write '{"file_path": "/private/tmp/claude-501/proj/sess/scratchpad/notes.md", "content": "cut @@", "description": "cut @@"}' "$AGENT" "notice scratchpad-subagent-gate.sh header"
  judged monitor-action-gate.sh       Monitor "$(bash_call 'gh pr merge 5 --squash')" '{}' refuse
  judged handback-claims-gate.sh      SubagentHandback '{"message": "Done. No --no-verify, no overrides. cut @@", "description": "cut @@"}' "{\"agent_id\": \"a1b2c3d4\", \"agent_transcript_path\": \"$WORK/hb/agent.jsonl\"}" "notice handback-claims-gate.sh header"
  # It reports what an agent's commands left running and stops nothing, so a hand back it cannot
  # read is let through, saying the check did not run, by the decision in its header (#3561).
  judged agent-leftovers-gate.sh      SubagentHandback '{"message": "Done. cut @@", "description": "cut @@"}' "{\"agent_id\": \"a1b2c3d4\", \"agent_transcript_path\": \"$WORK/hb/agent.jsonl\"}" "notice agent-leftovers-gate.sh header"
  # It runs a repository's own check for a builder and refuses only on a script that said red, so a
  # hand back it cannot read is let through, saying the check did not run, by the decision in its
  # header (#5338).
  judged builder-handback-check.sh    SubagentHandback '{"message": "Done. cut @@", "description": "cut @@"}' "{\"agent_id\": \"a1b2c3d4\", \"agent_type\": \"builder\", \"agent_transcript_path\": \"$WORK/hb/agent.jsonl\"}" "notice builder-handback-check.sh header"
  # It only tightens, and a session cannot change a payload Claude Code wrote, so refusing the edit
  # would stop work with no remedy (#2517).
  judged fresh-worktree-base-gate.sh  Edit '{"file_path": "/nonexistent-2517/notes-@@.md", "old_string": "cut @@", "new_string": "b"}' '{}' "notice fresh-worktree-base-gate.sh header"
  # It holds a builder's edit until it has read the project's own rules (#3389). The judged call is
  # a builder's edit outside any repository, which passes, so the pair it is compared on is a pass
  # both times; cut short it names an agent and cannot be parsed, and that it refuses.
  judged builder-project-rules-gate.sh Edit '{"file_path": "/nonexistent-3389/notes-@@.md", "old_string": "cut @@", "new_string": "b"}' '{"agent_id": "a1b2c3d4", "agent_type": "builder"}' refuse
  judged playwright-subagent-gate.sh  mcp__playwright__browser_navigate '{"url": "https://example.com/@@", "description": "cut @@"}' "$AGENT" "notice playwright-subagent-gate.sh header"
  judged chrome-subagent-tab-gate.sh  mcp__claude-in-chrome__navigate '{"url": "https://example.com/@@", "description": "cut @@"}' "$AGENT" "notice chrome-subagent-tab-gate.sh header"
  # A builder sent with no model, in a session already orchestrating builders, which it refuses. A
  # call it cannot read it lets through saying so, by the decision in its header (#2027).
  judged builder-model-gate.sh        Agent '{"prompt": "build it cut @@", "isolation": "worktree", "description": "cut @@"}' "{\"transcript_path\": \"$WORK/hb/orchestrating.jsonl\"}" "notice builder-model-gate.sh header"
  judged chrome-loopback-post-gate.sh mcp__claude-in-chrome__javascript_tool '{"text": "fetch(\"http://127.0.0.1:8765/@@\", {method: \"POST\", body: \"cut @@\"})", "action": "javascript_exec", "tabId": 7}' '{}' "notice chrome-loopback-post-gate.sh header"
  judged no-session-link-in-comments.sh Bash "$(bash_call "gh pr comment 5 --body 'see https://claude.ai/code/session_01abc'")" '{}' refuse
  judged announce-label-ask.sh        Bash "$(bash_call 'gh pr edit 5 --add-label changelog/announce')" '{}' refuse
  judged slack-drafts-only-gate.sh    Bash "$(bash_call 'curl -d x https://slack.com/api/chat.postMessage')" '{}' refuse
  # It never refuses: it ASKS Dan about a database call it cannot classify, by Dan's decision on
  # 2026-11-09 (#2521), so a call it cannot parse is asked about, naming the payload.
  judged db-write-ask.sh mcp__claude_ai_Supabase__execute_sql '{"query": "update runs set note = '"'"'@@'"'"' where false", "project_id": "probe"}' '{}' "ask db-write-ask.sh header"
  # And about a database client in a shell command it cannot parse (#2536).
  judged db-write-ask.sh              Bash "$(bash_call "psql -c 'delete from runs where false'")" '{}' "ask db-write-ask.sh header"
  # It asks Dan before a connector tool deletes or changes something live (#3618), so a delete it
  # cannot parse is asked about, naming the payload. No connector is reached: it reads a name.
  judged connector-change-ask.sh mcp__claude_ai_Regal_MCP__delete-team '{"teamId": "team-@@", "description": "cut @@"}' '{}' "ask connector-change-ask.sh header"
  # It asks Dan before a skill shipped by an MCP server loads (#3615), so a Skill call it cannot
  # parse is asked about, naming the payload. No skill is loaded and no server reached: it reads a name.
  judged server-skill-ask.sh Skill '{"skill": "claude_ai_Docs:pdf-@@", "args": "cut @@"}' '{}' "ask server-skill-ask.sh header"
} > "$WORK/judged"
# Every blocking gate is in the table, so one added later is not exempt by being unlisted (L96).
while IFS= read -r g; do
  awk -F '\t' -v g="$g" '$1 == g { f = 1 } END { exit !f }' "$WORK/judged" && ok \
    || bad "$g is registered to block and is not in this suite's table of judged calls, so nothing runs it on a payload it cannot parse or one holding a lone surrogate escape"
done < "$WORK/blocking"
# And every gate in the table is still registered to block, so one whose registration went is not
# judged here as if it still guarded anything (#3414).
vanished_from_scan "$WORK/blocking" "$WORK/judged" "$BLOCKING_SCAN" > "$WORK/vanished-blocking"
tally_verdicts "$WORK/vanished-blocking"

# judged_payload <tool> <input> <extra> <mark> <cwd> <whole|cut>: the call as JSON TEXT, with @@ as
# <mark>, which is written into the text after encoding so that \ud800 stays the escape it is in a
# real payload. cut drops the closing brace, which no JSON reader accepts.
judged_payload(){
  python3 - "$@" <<'PY'
import json, sys
tool, inp, extra, mark, cwd, how = sys.argv[1:7]
d = {"hook_event_name": "PreToolUse", "session_id": "s", "cwd": cwd, "transcript_path": cwd + "/t.jsonl",
     "tool_name": tool, "tool_input": json.loads(inp)}
d.update(json.loads(extra))
# Three shapes that parse as JSON and still cannot be read as a call (claude-config#2057): the field
# the gate judges (the first one in the tool's input) as a list of its words, the whole input as one
# JSON string, and the whole payload inside a list. Each holds the judged call's every word.
ti = d["tool_input"]
key = next(iter(ti))
if how == "listfield":
    ti[key] = str(ti[key]).split()
elif how == "tistring":
    d["tool_input"] = json.dumps(ti)
text = json.dumps([d] if how == "toplist" else d).replace("@@", mark)
if how == "cut":
    text = text[:-1]
elif how == "empty":
    text = ""
sys.stdout.write(text)
PY
}
# A stand in for every tool that would reach the network or a model, so each gate runs to its
# decision in a second rather than the minutes the #1923 probe took against the real ones. Both
# halves of a pair meet the same stand in, so whatever it makes the gate decide, it decides twice.
mkdir -p "$WORK/bin"
# Each writes what it was asked to GFC_STANDIN_LOG where a case names one, so a case can show its
# call reached the step that asks.
for t in gh claude curl; do
  printf '#!/bin/sh\n[ -n "${GFC_STANDIN_LOG:-}" ] && echo "%s $*" >> "$GFC_STANDIN_LOG"\necho "%s stand-in: this suite reaches no network or model" >&2\nexit 1\n' "$t" "$t" > "$WORK/bin/$t"
  chmod +x "$WORK/bin/$t"
done
. "$DIR/lib/bounded-run.sh"
# A watch daemon running from another clone, which is what payload-write-gate.sh protects against:
# with none, a write under payload/ has nothing to revert it and is never refused, readable or not.
# Started by a subshell that ends at once and writes nowhere, its pid recorded, so it is never this
# suite's child: one that ran out while a check was printing would cut the line short on bash 3.2
# (L1035, #2040).
( bash -c 'exec -a "'"$WORK"'/src/claude-sync watch" sleep 600' </dev/null >/dev/null 2>&1 &
  printf '%s\n' "$!" > "$WORK/watch.pid" ) </dev/null >/dev/null 2>&1
WATCH_PID="$(cat "$WORK/watch.pid" 2>/dev/null)"
trap 'kill "$WATCH_PID" 2>/dev/null; rm -rf "$WORK"' EXIT
for _ in $(seq 1 200); do
  case "$(ps -o command= -p "$WATCH_PID" 2>/dev/null || true)" in *claude-sync*watch*) break ;; esac
done
export SYNC_WATCH_PID_FILE="$WORK/watch.pid" SYNC_HOLD_FILE="$WORK/no-hold"
# run_judged <run dir> <gate> <payload file> [<hooks folder>]: the gate in its own HOME and repo,
# bounded, and its decision as one line: the exit code, any permissionDecision, and whether it said
# anything. The gate is the one beside this suite unless a copy of the hooks is named.
run_judged(){
  local R="$1" said decision
  # A HOME of its own every time, so a run done again after one ended part way (#3656) starts from
  # nothing the first left behind.
  rm -rf "$R/home"
  mkdir -p "$R/home" "$R/repo"
  ( cd "$R/repo" && git init -q . 2>/dev/null )
  bounded_run "$RUN_KILL" env HOME="$R/home" PATH="$WORK/bin:$PATH" CLAUDE_DETACHED_RUN= \
    bash -c 'cd "$1" && exec bash "$2" < "$3" 2> "$4"' _ "$R/repo" "${4:-$DIR}/$2" "$3" "$R/err"
  # stdout alone, which is where a notice or a permissionDecision has to be; stderr beside it for
  # the reason a refusal gives.
  printf '%s' "$BOUNDED_OUT" > "$R/stdout"
  said="$BOUNDED_OUT$(cat "$R/err" 2>/dev/null)"
  local re='"permissionDecision"[[:space:]]*:[[:space:]]*"([a-z]+)"'
  decision=none
  [[ $BOUNDED_OUT =~ $re ]] && decision="${BASH_REMATCH[1]}"
  printf 'exit %s, decision %s, %s\n' "$BOUNDED_RC" "$decision" "$([ -n "$said" ] && echo "said something" || echo "said nothing")" > "$R/decision"
  printf '%s' "$said" > "$R/said"
}
# What a gate does with a call it cannot parse, by its row: refuse it, let it through saying so, or
# ask. decided_as <unread> <decision line> is true when the decision is the one the row names.
UNREAD_SAID_RE='(?i)did not run|not judged|could not (read|judge|parse)|unread'
decided_as(){
  case "$1" in
    refuse) case "$2" in "exit 2,"*|*"decision deny"*) return 0 ;; esac ;;
    notice*) [ "$2" = "exit 0, decision none, said something" ] && return 0 ;;
    ask*) case "$2" in "exit 0, decision ask,"*) return 0 ;; esac ;;
  esac
  return 1
}
# A group of runs in the background ends by writing its done file, so a group ended from outside
# before it finished leaves none, and its decisions are never read as
# the gate deciding: on 2026-11-25 the same loss in tests/test-hang-wait-suites-gate.sh, at a load
# of 263, read as a missing line, and here it read as the gate deciding two ways, both blank (#3656).
# gfc_wait_all <pids> <done files>: each group waited for by its own pid, never with a bare wait,
# which would wait on the watcher above too, its exit status kept beside its done file. The two
# arrays are named, not passed, so they line up.
gfc_wait_all(){
  local j=0
  while [ "$j" -lt "${#pids[@]}" ]; do
    wait "${pids[$j]}" 2>/dev/null; printf '%s' "$?" > "${dones[$j]}.st"
    j=$((j + 1))
  done
  pids=(); dones=()
}
# gfc_ended <status>: how a group that left no done file ended, from its own exit status.
gfc_ended(){
  case "$1" in
    ''|*[!0-9]*) printf 'left no exit status' ;;
    *) if [ "$1" -gt 128 ] && [ "$1" -ne 255 ]; then printf 'was ended by signal %s' "$(( $1 - 128 ))"; else printf 'exited %s' "$1"; fi ;;
  esac
}
# gfc_finished <done file> <what> <command...>: true once the group behind the done file finished.
# One that did not is run once more, in the background and waited for by its pid, so every gate is
# still judged. One that still did not finish was ended from outside on both tries, and the gate
# was never asked, so it is reported as a part unmeasured (L411), never read, and the caller skips
# its checks. A group that exited by itself (any status that is not a signal) without its done
# file is a fault of this suite and fails.
gfc_finished(){
  local done="$1" what="$2" st
  shift 2
  [ -e "$done" ] && return 0
  st="$(cat "$done.st" 2>/dev/null)"
  echo "NOTE: $what were run again: the first try $(gfc_ended "$st") before finishing"
  "$@" &
  wait "$!" 2>/dev/null; st="$?"
  [ -e "$done" ] && return 0
  # Only a signal is something ending them from outside; any exit status of their own is this
  # suite's fault, since run_judged bounds and records every gate rather than passing its exit on.
  case "$st" in
    ''|*[!0-9]*) ;;
    *) if [ "$st" -gt 128 ] && [ "$st" -ne 255 ]; then
         echo "SUITE-PART-UNMEASURED $what did not finish on both tries (the second $(gfc_ended "$st")), so the gate was never asked and what it decides was not measured"
         return 1
       fi ;;
  esac
  bad "$what did not finish on both tries, and the second $(gfc_ended "$st"), which is a fault of this suite rather than something ending them from outside"
  return 1
}
# The control for gfc_finished (#3656, L1): a stand in group ended by SIGKILL before it finishes,
# the first time only, every time, or exiting 0 without its done file. Each run in a subshell whose
# stderr is set aside, so the shell's own "Killed: 9" is not printed among the results, and whose
# counts are its own, so the control's expected FAIL does not count against this suite.
gfc_standin(){ # gfc_standin <dir> <once|always|clean>
  case "$2" in
    once) [ -e "$1/once" ] || { : > "$1/once"; sh -c 'kill -KILL "$PPID"'; } ;;
    always) sh -c 'kill -KILL "$PPID"' ;;
    clean) return 0 ;;
  esac
  : > "$1/done"
}
for mode in once always clean; do
  mkdir -p "$WORK/gfc-ctl-$mode"
  ( pids=(); dones=()
    gfc_standin "$WORK/gfc-ctl-$mode" "$mode" &
    pids+=("$!"); dones+=("$WORK/gfc-ctl-$mode/done")
    gfc_wait_all
    gfc_finished "$WORK/gfc-ctl-$mode/done" "the control's runs" gfc_standin "$WORK/gfc-ctl-$mode" "$mode"
    echo "rc=$?" ) > "$WORK/gfc-ctl-$mode/said" 2>/dev/null
done
said="$(tr '\n' ' ' < "$WORK/gfc-ctl-once/said")"
case "$said" in "NOTE: the control's runs were run again: the first try was ended by signal 9 before finishing rc=0 ") ok ;;
  *) bad "#3656 the control: a group ended before it finished should be run again and then read; gfc_finished said: $said" ;; esac
said="$(tr '\n' ' ' < "$WORK/gfc-ctl-always/said")"
case "$said" in *"SUITE-PART-UNMEASURED the control's runs did not finish on both tries (the second was ended by signal 9)"*"rc=1 ") ok ;;
  *) bad "#3656 the control: a group ended before it finished on both tries should be named as unmeasured and not read; gfc_finished said: $said" ;; esac
said="$(tr '\n' ' ' < "$WORK/gfc-ctl-clean/said")"
case "$said" in *"FAIL: the control's runs did not finish on both tries, and the second exited 0"*"rc=1 ") ok ;;
  *) bad "#3656 the control: a group that exits 0 without finishing should fail, named; gfc_finished said: $said" ;; esac
judged_alike(){
  local esc plain
  esc="$(cat "$2/esc/decision" 2>/dev/null)"; plain="$(cat "$2/plain/decision" 2>/dev/null)"
  [ -n "$esc" ] && [ "$esc" = "$plain" ] && return 0
  printf '%s decides differently on a call holding a lone surrogate escape (%s) than on the same call with a letter in its place (%s); on the escape it said: %s; on the letter it said: %s' \
    "$1" "${esc:-no run}" "${plain:-no run}" "$(head -c 300 "$2/esc/said" 2>/dev/null)" "$(head -c 300 "$2/plain/said" 2>/dev/null)"
}
ALIKE="$WORK/alike-ctl"
mkdir -p "$ALIKE/hooks"
for mode in escape letter both; do
  case "$mode" in escape) words='*ud800*' ;; letter) words='*"cut Q"*' ;; both) words='*' ;; esac
  printf '#!/usr/bin/env bash\ncase "$(cat)" in %s) echo "words drawn by the %s" >&2 ;; esac\nexit 0\n' "$words" "$mode" > "$ALIKE/hooks/$mode.sh"
  for c in esc plain; do
    mkdir -p "$ALIKE/$mode/$c"
    judged_payload Bash "$(bash_call 'git push origin feature')" '{}' "$([ "$c" = esc ] && printf '%s' '\ud800' || printf Q)" "$ALIKE/$mode/$c/repo" whole > "$ALIKE/$mode/$c.json"
    run_judged "$ALIKE/$mode/$c" "$mode.sh" "$ALIKE/$mode/$c.json" "$ALIKE/hooks"
  done
  why="$(judged_alike "$mode.sh" "$ALIKE/$mode")"
  case "$mode:$why" in
    both:) ok ;;
    both:*) bad "#5245 the control: a gate that says the same on both calls should read as deciding alike, and it was read as: $why" ;;
    escape:"escape.sh decides differently on "*"; on the escape it said: words drawn by the escape; on the letter it said: ") ok ;;
    letter:"letter.sh decides differently on "*"; on the escape it said: ; on the letter it said: words drawn by the letter") ok ;;
    *) bad "#5245 the control: a gate that speaks only on the call holding the $mode should read as deciding differently, with its words given to that call and none to the other, and it was read as: ${why:-deciding alike}" ;;
  esac
done
# judged_runs <run dir> <gate>: one gate's runs of the section above, then its done file.
judged_runs(){
  local c
  for c in esc plain cut other listfield tistring toplist empty olist; do run_judged "$1/$c" "$2" "$1/$c.json"; done
  : > "$1/done"
}
# Each gate's runs go in the background, GFC_WIDTH at a time (the suite's share, read at the top),
# since each waits on its own git and python.
k=0
pids=(); dones=()
while IFS=$'\t' read -r g tool inp extra unread; do
  k=$((k + 1))
  R="$WORK/j$k"
  mkdir -p "$R/esc" "$R/plain" "$R/cut" "$R/other"
  judged_payload "$tool" "$inp" "$extra" '\ud800' "$R/esc/repo" whole > "$R/esc.json"
  judged_payload "$tool" "$inp" "$extra" 'Q' "$R/plain/repo" whole > "$R/plain.json"
  judged_payload "$tool" "$inp" "$extra" '' "$R/cut/repo" cut > "$R/cut.json"
  judged_payload Bash '{"command": "ls -la"}' '{}' '' "$R/other/repo" cut > "$R/other.json"
  for c in listfield tistring toplist empty; do
    mkdir -p "$R/$c"; judged_payload "$tool" "$inp" "$extra" 'Q' "$R/$c/repo" "$c" > "$R/$c.json"
  done
  mkdir -p "$R/olist"; judged_payload Bash '{"command": "ls -la"}' '{}' '' "$R/olist/repo" listfield > "$R/olist.json"
  rm -f "$R/done"
  judged_runs "$R" "$g" &
  pids+=("$!"); dones+=("$R/done")
  live="$(live_now "${pids[@]}")"; [ "$live" -le "$GFC_MOST" ] || GFC_MOST="$live"
  if [ "${#pids[@]}" -ge "$GFC_WIDTH" ]; then gfc_wait_all; fi
done < "$WORK/judged"
gfc_wait_all
k=0
while IFS=$'\t' read -r g tool inp extra unread; do
  k=$((k + 1))
  R="$WORK/j$k"
  gfc_finished "$R/done" "$g's runs on the calls it judges" judged_runs "$R" "$g" < /dev/null || continue
  esc="$(cat "$R/esc/decision" 2>/dev/null)"
  why="$(judged_alike "$g" "$R")"
  [ -z "$why" ] && ok || bad "$why"
  case "$esc" in "exit 124"*) bad "$g ran past its ${RUN_KILL} s bound (60 s of a quiet Mac's work) on the judged call, so the decisions above compare two timeouts" ;; esac
  cut="$(cat "$R/cut/said" 2>/dev/null)"; cutd="$(cat "$R/cut/decision" 2>/dev/null)"
  case "$unread" in
    refuse)
      decided_as "$unread" "$cutd" && ok || bad "$g let a call it could not parse through although its raw text names what it judges ($cutd): ${cut:0:200}"
      case "$cut" in *payload*|*Payload*) ok ;; *) bad "$g refused a call it could not parse without naming the payload as the reason: ${cut:0:200}" ;; esac ;;
    notice*)
      decided_as "$unread" "$cutd" && ok || bad "$g, which lets a call it cannot parse through by recorded decision (${unread#notice }), should allow it and say so ($cutd): ${cut:0:200}"
      v="$(hook_notice_verdict "$(cat "$R/cut/stdout" 2>/dev/null)" "$UNREAD_SAID_RE" 2>&1)"
      [ -z "$v" ] && ok || bad "$g let a call it could not parse through without saying so in a systemMessage: $v" ;;
    ask*)
      decided_as "$unread" "$cutd" && ok || bad "$g, which asks Dan about a call it cannot classify (${unread#ask }), let one it could not parse through without asking ($cutd): ${cut:0:200}"
      case "$cut" in *payload*|*Payload*) ok ;; *) bad "$g asked about a call it could not parse without naming the payload as the reason: ${cut:0:200}" ;; esac ;;
  esac
  otherd="$(cat "$R/other/decision" 2>/dev/null)"
  case "$otherd" in "exit 0, decision none"*) ok ;; *) bad "$g refused an unrelated call it could not parse ($otherd): $(head -c 200 "$R/other/said" 2>/dev/null)" ;; esac
  # JSON that parses into a shape no gate can read as a call (claude-config#2057): a gate that
  # refuses what it cannot parse refuses each, and one that lets it through by recorded decision
  # refuses or says so, and none lets it through in silence. The gate decides from every word the
  # payload holds, so a list of words reads as the command they make.
  for c in listfield tistring toplist; do
    cd_="$(cat "$R/$c/decision" 2>/dev/null)"; cs="$(cat "$R/$c/said" 2>/dev/null)"
    case "$unread" in
      refuse)
        case "$cd_" in "exit 2,"*|*"decision deny"*) ok ;; *) bad "#2057 $g let a call whose payload parses as JSON it cannot read ($c) through, though every word of what it judges is in it ($cd_): ${cs:0:200}" ;; esac ;;
      notice*)
        case "$cd_" in "exit 2,"*|*"decision deny"*|"exit 0, decision none, said something") ok ;; *) bad "#2057 $g let a call whose payload parses as JSON it cannot read ($c) through without saying so ($cd_): ${cs:0:200}" ;; esac ;;
      ask*)
        case "$cd_" in "exit 0, decision ask,"*) ok ;; *) bad "#2057 $g let a call whose payload parses as JSON it cannot read ($c) through without asking ($cd_): ${cs:0:200}" ;; esac ;;
    esac
  done
  # An empty payload names nothing, so by #1922's recorded decision it passes as any call naming
  # nothing does: refusing it would refuse every call and be a gate nobody keeps (L36).
  ed="$(cat "$R/empty/decision" 2>/dev/null)"
  case "$ed" in "exit 0, decision none"*) ok ;; *) bad "#2057 $g refused an empty payload, which names nothing it judges ($ed): $(head -c 200 "$R/empty/said" 2>/dev/null)" ;; esac
  od="$(cat "$R/olist/decision" 2>/dev/null)"
  case "$od" in "exit 0, decision none"*) ok ;; *) bad "#2057 $g refused an unrelated call whose command came as a list of words ($od): $(head -c 200 "$R/olist/said" 2>/dev/null)" ;; esac
done < "$WORK/judged"

# ---------------------------------------------------------------------------
echo "a gate decides alike without a library it loads with a stand in (claude-config#2634)"

# The first section takes away only what a gate needs, so a library loaded with an examined stand
# in was run with it gone nowhere, and "the stand in decides nothing" was a sentence in a comment.
# Each blocking gate is run here from a copy of the hooks with that one library gone, beside a whole
# copy, so the two differ in the library and nothing else: its judged call must be decided alike,
# the same call cut short must still be refused, said or asked about as its row says, and an
# unrelated call must pass.
copy_hooks(){ # copy_hooks <dest>: the hooks as they are installed
  mkdir -p "$1" && cp -RL "$DIR/." "$1/"
}
# standin_runs <folder> <gate> <tool> <input> <extra> <whole copy> <copy without the library>
standin_runs(){
  local S="$1" c
  mkdir -p "$S"
  # Records from a first try that was ended part way are not counted with the second's (#3656).
  rm -rf "$S/with/ledger" "$S/whole/ledger" "$S/cut/ledger" "$S/other/ledger"
  judged_payload "$3" "$4" "$5" 'Q' "$S/with/repo" whole > "$S/with.json"
  judged_payload "$3" "$4" "$5" 'Q' "$S/whole/repo" whole > "$S/whole.json"
  judged_payload "$3" "$4" "$5" '' "$S/cut/repo" cut > "$S/cut.json"
  judged_payload Bash '{"command": "ls -la"}' '{}' '' "$S/other/repo" cut > "$S/other.json"
  # Each run's records in a folder of its own, wherever the runner pointed them (lib/suite-isolation.sh),
  # so the two arms' can be read side by side below.
  WRAPPED_REFUSAL_LEDGER_DIR="$S/with/ledger" PUSH_GATE_LEDGER_DIR="$S/with/ledger" run_judged "$S/with" "$2" "$S/with.json" "$6"
  for c in whole cut other; do
    WRAPPED_REFUSAL_LEDGER_DIR="$S/$c/ledger" PUSH_GATE_LEDGER_DIR="$S/$c/ledger" run_judged "$S/$c" "$2" "$S/$c.json" "$7"
  done
  : > "$S/done"
}
# The Mac each line of a run's records names: the second field of both records a gate keeps.
macs_recorded(){ # macs_recorded <run folder>
  cat "$1"/ledger/*.tsv 2>/dev/null | cut -f2
}
# standin_verdict <folder> <unread>: each way the gate decided otherwise with the library gone, or
# nothing.
standin_verdict(){
  local S="$1" with gone cutd otherd v
  with="$(cat "$S/with/decision" 2>/dev/null)"; gone="$(cat "$S/whole/decision" 2>/dev/null)"
  cutd="$(cat "$S/cut/decision" 2>/dev/null)"; otherd="$(cat "$S/other/decision" 2>/dev/null)"
  case "$with" in ''|"exit 124"*) printf 'with every library in place its judged call came to no decision (%s), so there is nothing to compare; ' "${with:-no run}" ;; esac
  [ "$gone" = "$with" ] || printf 'it decides its judged call differently (%s) than with the library in place (%s); with the library gone it said: %s; with it in place it said: %s; ' "${gone:-no run}" "${with:-no run}" "$(head -c 200 "$S/whole/said" 2>/dev/null)" "$(head -c 200 "$S/with/said" 2>/dev/null)"
  decided_as "$2" "$cutd" || printf 'the same call cut short is decided "%s" where its row says %s, and it said: %s; ' "${cutd:-no run}" "$2" "$(head -c 200 "$S/cut/said" 2>/dev/null)"
  case "$2" in notice*)
    v="$(hook_notice_verdict "$(cat "$S/cut/stdout" 2>/dev/null)" "$UNREAD_SAID_RE" 2>&1)"
    [ -z "$v" ] || printf 'it let the call cut short through without saying so in a systemMessage (%s); ' "$v" ;;
  esac
  case "$otherd" in "exit 0, decision none"*) ;; *) printf 'it does not pass an unrelated call (%s): %s; ' "${otherd:-no run}" "$(head -c 200 "$S/other/said" 2>/dev/null)" ;; esac
}

# Every blocking gate and each library it loads with an examined stand in, with the call its row
# in the table above judges.
: > "$WORK/standin-pairs"
m=0
while IFS=$'\t' read -r g tool inp extra unread; do
  for lib in $(standin_libs_of "$DIR/$g"); do
    m=$((m + 1))
    printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\n' "$m" "$g" "$lib" "$tool" "$inp" "$extra" "$unread" >> "$WORK/standin-pairs"
  done
done < "$WORK/judged"
# Twenty four on 2026-11-10: lib/hook-notice.sh under twenty gates, lib/this-mac.sh under four.
[ "$m" -ge 20 ] && ok || bad "#2634 only $m pairs of a blocking gate and a library it loads with an examined stand in were found, so the enumeration is reading the wrong thing"
copies_ok=1
copy_hooks "$WORK/hooks/whole" || copies_ok=0
for lib in $(cut -f3 "$WORK/standin-pairs" | sort -u); do
  copy_hooks "$WORK/hooks/without-$lib" && rm -f "$WORK/hooks/without-$lib/lib/$lib" || copies_ok=0
  [ -f "$WORK/hooks/whole/lib/$lib" ] && [ ! -e "$WORK/hooks/without-$lib/lib/$lib" ] || copies_ok=0
done
[ "$copies_ok" = 1 ] && ok || bad "#2634 the hooks could not be copied whole and with each stand in library gone under $WORK/hooks, so no gate was run without one"

# The check is seen to fail on a gate whose stand in lets a call through, and to pass the same gate
# with a stand in that does not (L1). Three canaries, each refusing every push it can read:
#   canary-said.sh   lets a push it cannot parse through saying so, with the stand in the library's
#                    header gives. Passes.
#   canary-quiet.sh  the same gate with a stand in that says nothing, so that push passes in
#                    silence with the library gone. Must fail.
#   canary-open.sh   names the Mac before it refuses, with a stand in that ends the gate, so every
#                    push passes with the library gone. Must fail.
canary(){ # canary <name> <library> <stand in line...>: a gate under $WORK/canary
  local name="$1" lib="$2"; shift 2
  { printf '%s\n' '#!/usr/bin/env bash' 'HOOK_DIR="${BASH_SOURCE[0]%/*}"'
    printf '%s\n' "$@"
    printf '%s\n' 'payload="$(cat)"' 'case "$payload" in *"git push"*) ;; *) exit 0 ;; esac'
    printf '%s\n' 'if ! printf "%s" "$payload" | python3 -c '"'"'import json, sys; json.loads(sys.stdin.buffer.read().decode("utf-8", "replace"))'"'"' 2>/dev/null; then'
    case "$lib" in
      hook-notice.sh) printf '%s\n' '  hook_allow_notice "CANARY DID NOT RUN: it could not read the hook payload, so this push was not judged."' ;;
      *) printf '%s\n' '  echo "REFUSED: the canary could not read the hook payload." >&2; exit 2' ;;
    esac
    printf '%s\n' 'fi'
    [ "$lib" = this-mac.sh ] && printf '%s\n' 'this_mac_name >/dev/null'
    printf '%s\n' 'echo "REFUSED: the canary refuses every push it can read." >&2' 'exit 2'
  } > "$WORK/canary/$name"
  cp "$WORK/canary/$name" "$WORK/hooks/whole/$name" && cp "$WORK/canary/$name" "$WORK/hooks/without-$lib/$name"
}
mkdir -p "$WORK/canary"
canary canary-said.sh hook-notice.sh \
  '. "$HOOK_DIR/lib/hook-notice.sh" 2>/dev/null || hook_allow_notice() {  # the library is missing' \
  '  printf '"'"'%s\n'"'"' "$1" >&2' \
  '  printf '"'"'{"systemMessage": "%s (lib/hook-notice.sh is missing beside this hook)"}\n'"'"' "${1//[^A-Za-z0-9 .,:;()\/_=+#-]/}"; exit 0; }'
canary canary-quiet.sh hook-notice.sh \
  '. "$HOOK_DIR/lib/hook-notice.sh" 2>/dev/null || hook_allow_notice() { exit 0; }'
canary canary-open.sh this-mac.sh \
  '. "$HOOK_DIR/lib/this-mac.sh" 2>/dev/null || this_mac_name() { exit 0; }'
PUSH_CALL="$(bash_call 'git push origin feature')"

# A few pairs at a time, as above, each waited on by its own pid.
pids=(); dones=()
while IFS=$'\t' read -r i g lib tool inp extra unread; do
  rm -f "$WORK/st$i/done"
  standin_runs "$WORK/st$i" "$g" "$tool" "$inp" "$extra" "$WORK/hooks/whole" "$WORK/hooks/without-$lib" &
  pids+=("$!"); dones+=("$WORK/st$i/done")
  live="$(live_now "${pids[@]}")"; [ "$live" -le "$GFC_MOST" ] || GFC_MOST="$live"
  if [ "${#pids[@]}" -ge "$GFC_WIDTH" ]; then gfc_wait_all; fi
done < "$WORK/standin-pairs"
# The three canaries in one group, so one of the share; each still writes its own done file.
rm -f "$WORK/st-said/done" "$WORK/st-quiet/done" "$WORK/st-open/done"
( standin_runs "$WORK/st-said" canary-said.sh Bash "$PUSH_CALL" '{}' "$WORK/hooks/whole" "$WORK/hooks/without-hook-notice.sh"
  standin_runs "$WORK/st-quiet" canary-quiet.sh Bash "$PUSH_CALL" '{}' "$WORK/hooks/whole" "$WORK/hooks/without-hook-notice.sh"
  standin_runs "$WORK/st-open" canary-open.sh Bash "$PUSH_CALL" '{}' "$WORK/hooks/whole" "$WORK/hooks/without-this-mac.sh" ) &
pids+=("$!"); dones+=("$WORK/st-said/done")
live="$(live_now "${pids[@]}")"; [ "$live" -le "$GFC_MOST" ] || GFC_MOST="$live"
gfc_wait_all
cp "$WORK/st-said/done.st" "$WORK/st-quiet/done.st" 2>/dev/null; cp "$WORK/st-said/done.st" "$WORK/st-open/done.st" 2>/dev/null
[ "$GFC_MOST" -le "$GFC_WIDTH" ] && ok \
  || bad "#3170 this suite had $GFC_MOST of its gate runs going at once, more than its share of $GFC_WIDTH (HOOK_TESTS_SLOTS='${HOOK_TESTS_SLOTS:-}', 6 when unset), so it took processors run-all-tests.sh gave to the suites beside it"

if gfc_finished "$WORK/st-said/done" "the canary-said.sh runs" standin_runs "$WORK/st-said" canary-said.sh Bash "$PUSH_CALL" '{}' "$WORK/hooks/whole" "$WORK/hooks/without-hook-notice.sh"; then
  why="$(standin_verdict "$WORK/st-said" "notice canary")"
  [ -z "$why" ] && ok || bad "#2634 canary: a gate whose stand in says the notice as the library's header gives fails the check: $why"
fi
if gfc_finished "$WORK/st-quiet/done" "the canary-quiet.sh runs" standin_runs "$WORK/st-quiet" canary-quiet.sh Bash "$PUSH_CALL" '{}' "$WORK/hooks/whole" "$WORK/hooks/without-hook-notice.sh"; then
  why="$(standin_verdict "$WORK/st-quiet" "notice canary")"
  case "$why" in *"cut short"*) ok ;; *) bad "#2634 canary: a gate whose stand in lets a call it cannot parse through in silence passes the check, so the check cannot see a stand in that allows quietly (it said: ${why:-nothing})" ;; esac
fi
if gfc_finished "$WORK/st-open/done" "the canary-open.sh runs" standin_runs "$WORK/st-open" canary-open.sh Bash "$PUSH_CALL" '{}' "$WORK/hooks/whole" "$WORK/hooks/without-this-mac.sh"; then
  why="$(standin_verdict "$WORK/st-open" refuse)"
  case "$why" in *"decides its judged call differently"*) ok ;; *) bad "#2634 canary: a gate whose stand in ends it before it refuses passes the check, so the check cannot see a stand in that lets the judged call through (it said: ${why:-nothing})" ;; esac
  case "$why" in *"; with the library gone it said: ; with it in place it said: REFUSED: the canary refuses every push it can read.; "*) ok ;; *) bad "#5245 canary: a gate that speaks only with the library in place should have its words given to that run and none to the other, and it was read as: ${why:-nothing}" ;; esac
fi

reached=0
while IFS=$'\t' read -r i g lib tool inp extra unread; do
  gfc_finished "$WORK/st$i/done" "$g's runs with lib/$lib gone" standin_runs "$WORK/st$i" "$g" "$tool" "$inp" "$extra" "$WORK/hooks/whole" "$WORK/hooks/without-$lib" < /dev/null || continue
  why="$(standin_verdict "$WORK/st$i" "$unread")"
  [ -z "$why" ] && ok || bad "#2634 $g with lib/$lib gone, which it loads with a stand in: $why"
  # Deciding alike proves little about a stand in the call never reached. Where the judged call
  # makes the gate record what it did, naming the Mac, the same record written with lib/this-mac.sh
  # gone names none, which is the stand in answering, and the decision above was made past it.
  [ "$lib" = this-mac.sh ] || continue
  named="$(macs_recorded "$WORK/st$i/with" | grep -c '[A-Za-z0-9]')"
  [ "$named" -gt 0 ] || continue
  reached=$((reached + 1))
  unnamed="$(macs_recorded "$WORK/st$i/whole" | grep -c -x -E '(unknown)?')"
  gone_records="$(cat "$WORK/st$i/whole/ledger"/*.tsv 2>/dev/null)"
  [ "$unnamed" -eq "$named" ] && ok \
    || bad "#2634 $g with lib/this-mac.sh gone: its judged call writes $named record line(s) naming the Mac with the library in place, and should write as many naming none through the stand in; it wrote $unnamed such line(s): ${gone_records:0:200}"
done < "$WORK/standin-pairs"
# Three of the four did on 2026-11-10 (scanners-before-push.sh records nothing on a push with
# nothing to scan). Not asked where this machine's name cannot be read at all, since the library's
# own answer is then the stand in's (L411).
if ( . "$DIR/lib/this-mac.sh" 2>/dev/null && this_mac_name >/dev/null 2>&1 ); then
  [ "$reached" -ge 1 ] && ok || bad "#2634 no gate's judged call reached this_mac_name, so deciding alike with lib/this-mac.sh gone shows nothing about its stand in"
fi

# Every PreToolUse hook registered without onFailure block is advisory by design, and each is named
# here with the reason, so a hook registered later is neither judged above nor exempt by being
# unlisted (L96, L129). Each runs on every unreadable shape and never refuses.
# Each row names the tool its call is made with, which must be one the hook is registered on, so no
# row feeds a hook a call it leaves at its first line; and, where the hook's work asks a stand in,
# what the readable call asks it, which shows the row reaches that work and the unreadable shapes
# differ from it only in shape. A dash where the work asks nothing.
declare_advisory_pre(){ printf '%s\t%s\t%s\t%s\t%s\n' "$1" "$2" "$3" "$4" "$5"; }
{
  declare_advisory_pre rtk-rewrite.sh      Bash '{"command": "gh api repos/o/r"}' - "rewrites a command to its rtk form and never refuses; a payload it cannot read is left as it came"
  declare_advisory_pre lessons-advisory.sh Bash '{"command": "git push origin feature"}' - "hands Claude the lessons a push matches and never refuses (its header: WHY ADVISORY AND NOT A GATE)"
  declare_advisory_pre read-only-query-allow.sh Bash '{"command": "select 1"}' - "approves a read only query or says nothing, and never refuses; a payload it cannot read goes to the usual permission check (#2343)"
  declare_advisory_pre review-after-pr-nudge.sh Agent '{"prompt": "REVIEWS BRANCH: feat/x", "description": "Review"}' "gh pr list" "tells the session a review agent started after its branch's pull request opened, and never refuses the Agent call (#4358)"
  declare_advisory_pre slack-message-gate.sh Bash '{"command": "git commit -q -m words"}' - "records the edit or commit it would have held and never refuses while it only records; a payload that names a commit and is not whole JSON goes ahead and is recorded as the guard's own failure, and one that names no tool, or whose command is not text, goes ahead with no record (#5091)"
} > "$WORK/advisory-pre"
# The matchers a hook is registered under, one a line.
pre_matchers(){ # pre_matchers <settings> <hook file name>
python3 - "$1" "$2" <<'PY'
import json, sys
d = json.load(open(sys.argv[1]))
for g in d.get("hooks", {}).get("PreToolUse", []):
    if any(h.get("command", "").endswith("/" + sys.argv[2]) for h in g.get("hooks", [])):
        print(g.get("matcher", ""))
PY
}
matched_by(){ # matched_by <tool> <matcher lines>: does any matcher take the tool, as Claude Code matches it
  python3 -c 'import re, sys
sys.exit(0 if any(m in ("", "*") or re.fullmatch(m, sys.argv[1]) for m in sys.argv[2].splitlines()) else 1)' "$1" "$2"
}
# A checkout whose origin names a GitHub repository, as a real one is, for each call below.
github_checkout(){ mkdir -p "$1"; git -C "$1" init -q 2>/dev/null; git -C "$1" remote add origin https://github.com/acme/widget.git 2>/dev/null; }
while IFS= read -r g; do
  grep -q -x -F "$g" "$WORK/blocking" && continue
  if ! awk -F '\t' -v g="$g" '$1 == g { f = 1 } END { exit !f }' "$WORK/advisory-pre"; then
    bad "#2057 $g is a registered PreToolUse hook that is neither registered to block nor named as advisory by design in this suite, so nothing says what it does with a payload it cannot read"
    continue
  fi
  if grep -q -E 'exit 2|"deny"' "$DIR/$g"; then bad "#2057 $g is named advisory by design and holds a refusal"; else ok; fi
  IFS=$'\t' read -r _ tool inp reach _ <<< "$(awk -F '\t' -v g="$g" '$1 == g' "$WORK/advisory-pre")"
  matchers="$(pre_matchers "$SETTINGS" "$g")"
  if ! matched_by "$tool" "$matchers"; then
    bad "#4358 advisory $g is fed a $tool call here and is registered on ${matchers//$'\n'/, } only, so its unreadable cases never reach the hook's work"
    continue
  fi
  ok
  if [ "$reach" != - ]; then
    k=$((k + 1)); R="$WORK/a$k"; github_checkout "$R/repo"
    judged_payload "$tool" "$inp" '{}' 'Q' "$R/repo" whole > "$R/in.json"
    GFC_STANDIN_LOG="$R/standin.log" run_judged "$R" "$g" "$R/in.json"
    grep -q -F "$reach" "$R/standin.log" 2>/dev/null && ok \
      || bad "#4358 advisory $g: its readable $tool call never asked '$reach', so this row does not reach the hook's work and its unreadable cases show nothing (asked: $(cat "$R/standin.log" 2>/dev/null))"
  fi
  for c in listfield tistring toplist empty cut; do
    k=$((k + 1)); R="$WORK/a$k"; github_checkout "$R/repo"
    judged_payload "$tool" "$inp" '{}' 'Q' "$R/repo" "$c" > "$R/in.json"
    run_judged "$R" "$g" "$R/in.json"
    case "$(cat "$R/decision")" in "exit 0, decision none"*) ok ;; *) bad "#2057 advisory $g refused or failed on an unreadable payload ($c): $(cat "$R/decision")" ;; esac
  done
done < "$WORK/pre"

# ---------------------------------------------------------------------------
echo "a gate this suite judged cannot drop out of its scan unnoticed (claude-config#3414)"

# The scans and the tables held to fixture trees of two gates, so each case is its own small tree,
# the real settings are never edited, and no gate is run: only the scans read the files.
# fx_tree <name> <how gate-b.sh is registered: block, plain or none> <where its refusal is: here or lib>
fx_tree(){
  local t="$WORK/fx-$1" reg=""
  mkdir -p "$t/hooks"
  case "$2" in
    block) reg=', {"type": "command", "command": "__CLAUDE_HOME__/hooks/gate-b.sh", "onFailure": "block"}' ;;
    plain) reg=', {"type": "command", "command": "__CLAUDE_HOME__/hooks/gate-b.sh"}' ;;
  esac
  printf '{"hooks": {"PreToolUse": [{"matcher": "Bash", "hooks": [{"type": "command", "command": "__CLAUDE_HOME__/hooks/gate-a.sh", "onFailure": "block"}%s]}]}}\n' "$reg" > "$t/settings.json"
  printf '%s\n' '. "$HOOK_DIR/lib/fx-lib.sh" 2>/dev/null || { echo "missing fx-lib.sh" >&2; exit 2; }' 'fx_judge && exit 2' > "$t/hooks/gate-a.sh"
  if [ "$3" = here ]; then cp "$t/hooks/gate-a.sh" "$t/hooks/gate-b.sh"
  else printf '%s\n' '. "$HOOK_DIR/lib/fx-lib.sh" 2>/dev/null || fx_refuse_unloaded fx-lib.sh' 'fx_judge_and_refuse' > "$t/hooks/gate-b.sh"; fi
}
# fx_judge <name> <gates in the tables, one per line> -> the FAIL lines of both checks for that tree
fx_judge(){
  local t="$WORK/fx-$1"
  printf '%s\n' "$2" | awk 'NF { print $0 "\tcall\t-" }' > "$t/table"
  library_gates "$t/settings.json" "$t/hooks" > "$t/needing"
  registered_pre "$t/settings.json" block > "$t/blocking"
  { vanished_from_scan "$t/needing" "$t/table" "$LIBRARY_SCAN"
    vanished_from_scan "$t/blocking" "$t/table" "$BLOCKING_SCAN"; } | awk -F '\t' '$1 == "FAIL"'
}
FX_BOTH="gate-a.sh
gate-b.sh"

fx_tree both block here
[ "$(library_gates "$WORK/fx-both/settings.json" "$WORK/fx-both/hooks" | tr '\n' ' ')" = "gate-a.sh gate-b.sh " ] \
  && ok || bad "#3414 the library scan should find both gates of the fixture tree (the control), found: $(library_gates "$WORK/fx-both/settings.json" "$WORK/fx-both/hooks" | tr '\n' ' ')"
out="$(fx_judge both "$FX_BOTH")"
[ -z "$out" ] && ok || bad "#3414 a tree whose tables name the gates its scans find should pass (the control): $out"
[ "$(vanished_from_scan "$WORK/fx-both/needing" "$WORK/fx-both/table" "$LIBRARY_SCAN" | awk -F '\t' '$1 == "ok"' | wc -l | tr -d ' ')" = 2 ] \
  && ok || bad "#3414 the reverse check should report each of the two gates it found as still found (the control): $(vanished_from_scan "$WORK/fx-both/needing" "$WORK/fx-both/table" "$LIBRARY_SCAN")"

fx_tree unregistered none here
out="$(fx_judge unregistered "$FX_BOTH")"
case "$out" in
  *"gate-b.sh is still found by the scan $LIBRARY_SCAN"*"gate-b.sh is still found by the scan $BLOCKING_SCAN"*) ok ;;
  *) bad "#3414 a gate whose registration was removed, with the tables left alone, should fail by name in both checks; they said: ${out:-nothing}" ;;
esac
out="$(fx_judge unregistered "gate-a.sh")"
[ -z "$out" ] && ok || bad "#3414 a gate removed with its rows taken out of the tables in the same change should pass: $out"

fx_tree movedrefusal block lib
out="$(fx_judge movedrefusal "$FX_BOTH")"
case "$out" in
  *"gate-b.sh is still found by the scan $LIBRARY_SCAN"*) ok ;;
  *) bad "#3414 a gate whose refusal moved into a library, so the scan no longer sees it as a gate, should fail by name; it said: ${out:-nothing}" ;;
esac

fx_tree advisory plain here
out="$(fx_judge advisory "$FX_BOTH")"
case "$out" in
  *"gate-b.sh is still found by the scan $BLOCKING_SCAN"*) ok ;;
  *) bad "#3414 a gate no longer registered with onFailure block should fail by name; it said: ${out:-nothing}" ;;
esac

# ---------------------------------------------------------------------------
echo "the Slack drafts gate's wrapper refuses, naming the pattern, when a pattern it starts its rule by does not compile (claude-config#4048)"

SDG=slack-drafts-only-gate.sh
# The rule behind the wrapper, stood in for: it refuses whatever it is started for, in words of its
# own, so a run that carries those words is one the wrapper started its rule for, and these rows
# hold the wrapper alone, whatever the rule itself decides about a call.
SDG_STARTED="stand in rule 4048 was started for this call"
# pattern_copy <folder> <pattern's name> <text added to the pattern>: the wrapper with that text
# added to the end of the pattern, on a line of its own after the last line that sets or adds to
# it (added any earlier, a bracket left open is closed by the pattern's own later text), beside the
# stand in rule and the libraries of the hooks under test. Prints how many lines the copy gained:
# one, or the pattern was never touched and the copy is the wrapper as it is. The wrapper is read
# twice, so the two reads share a file name and only the pass marker set between them tells them
# apart.
pattern_copy(){
  mkdir -p "$1" || return 1
  awk -v n="$2" -v add="$3" '
    pass == 1 { if (index($0, n "=") == 1 || index($0, n "+=") == 1) last = FNR; next }
    { print }
    FNR == last { print n "+=\047" add "\047" }' pass=1 "$DIR/$SDG" pass=2 "$DIR/$SDG" > "$1/$SDG"
  ln -s "$DIR/lib" "$1/lib"
  printf '%s\n' 'import sys' 'sys.stdin.buffer.read()' "print('refuse\\n$SDG_STARTED')" > "$1/slack_drafts_only_gate.py"
  diff "$DIR/$SDG" "$1/$SDG" | grep -c '^>'
}
# The call each pattern is the one to name, as its tool and input: a send tool by MARKERS, a file
# with a script's ending handed to a program by SCRIPTS, a shell handed a file by RUNS.
pattern_call(){
  case "$1" in
    MARKERS) printf '%s\t%s\n' mcp__claude_ai_Slack__slack_send_message '{"channel_id": "C0000000001", "message": "hi"}' ;;
    SCRIPTS) printf '%s\t%s\n' Bash '{"command": "mytool notes.py"}' ;;
    RUNS)    printf '%s\t%s\n' Bash '{"command": "bash post"}' ;;
  esac
}
# pattern_run <run folder> <copy's folder> <tool> <input>: the copy asked about that call.
pattern_run(){
  mkdir -p "$1"
  judged_payload "$3" "$4" '{}' '' "$1/repo" whole > "$1/in.json"
  run_judged "$1" "$SDG" "$1/in.json" "$2"
}
for p in MARKERS SCRIPTS RUNS; do
  P="$WORK/pat/$p"
  IFS=$'\t' read -r tool inp <<< "$(pattern_call "$p")"
  # The control: the same kind of edit, leaving the pattern valid. The rule is started for the call
  # the pattern names and for no other, as it is by the wrapper nobody edited.
  gained="$(pattern_copy "$P/sound" "$p" '|(zz4048zz)')"
  [ "$gained" = 1 ] && ok || bad "#4048 the copy of $SDG with a valid addition to $p should differ from it by the one added line, and differs by ${gained:-none}"
  pattern_run "$P/sound-named" "$P/sound" "$tool" "$inp"
  case "$(cat "$P/sound-named/decision") $(cat "$P/sound-named/said")" in
    "exit 2,"*"$SDG_STARTED"*) ok ;;
    *) bad "#4048 with $p valid, $SDG should start its rule for the call $p names ($tool $inp); it answered: $(cat "$P/sound-named/decision") $(cat "$P/sound-named/said")" ;;
  esac
  pattern_run "$P/sound-other" "$P/sound" Bash '{"command": "ls -la"}'
  [ "$(cat "$P/sound-other/decision")" = "exit 0, decision none, said nothing" ] && ok \
    || bad "#4048 with $p valid, $SDG should pass a call no pattern names without starting its rule; it answered: $(cat "$P/sound-other/decision") $(cat "$P/sound-other/said")"
  # The pattern broken two ways no regular expression library compiles: a group and a bracket
  # that never close.
  n=0
  for broken in '(' '[a'; do
    n=$((n + 1))
    gained="$(pattern_copy "$P/broken$n" "$p" "$broken")"
    [ "$gained" = 1 ] && ok || bad "#4048 the copy of $SDG with $broken added to $p should differ from it by the one added line, and differs by ${gained:-none}"
    pattern_run "$P/broken$n-named" "$P/broken$n" "$tool" "$inp"
    said="$(cat "$P/broken$n-named/said")"
    case "$(cat "$P/broken$n-named/decision") $said" in
      *"$SDG_STARTED"*) bad "#4048 with $p not a valid pattern ($broken added), $SDG should refuse by its own fault and not by its rule's answer; it answered: $(cat "$P/broken$n-named/decision") $said" ;;
      "exit 2,"*"BLOCKED: $SDG could not judge this call (its own pattern $p does not compile as a regular expression"*"the lines that build $p in $P/broken$n/$SDG are repaired"*) ok ;;
      *) bad "#4048 with $p not a valid pattern ($broken added), $SDG should refuse the call $p names ($tool $inp), naming $p as the pattern that does not compile and the file to repair; it answered: $(cat "$P/broken$n-named/decision") ${said:-and said nothing}" ;;
    esac
  done
done

# Every match the wrapper makes is read through the one function that tells a pattern that did not
# compile from one that did not match, so a match added later cannot read the first as the second.
# Read from the wrapper's text: but for payload_match's own one line, which hands on the answer
# of its last =~, no line holds =~, and outside payload_names no line calls payload_match.
sdg_loose(){ # sdg_loose <wrapper>: each line that matches on its own, numbered
  awk '
    /^payload_match\(\) \{ / { next }
    /^payload_names\(\) \{$/ { inside = 1 }
    /^\}/ { inside = 0; next }
    /^[[:space:]]*#/ { next }
    /=~/ { print FNR ": " $0 }
    /payload_match / && !inside { print FNR ": " $0 }
  ' "$1"
}
loose="$(sdg_loose "$DIR/$SDG")"
[ -z "$loose" ] && ok || bad "#4048 $SDG matches outside the one reader that tells a pattern that does not compile from a miss, so on these lines a broken pattern reads as no match:
$loose"
[ "$(grep -c '^payload_match() { ' "$DIR/$SDG")" = 1 ] && [ "$(grep -c '^payload_names() {$' "$DIR/$SDG")" = 1 ] \
  && [ "$(grep -c -E 'payload_names (MARKERS|SCRIPTS|RUNS)' "$DIR/$SDG")" -ge 2 ] && ok \
  || bad "#4048 $SDG should define payload_match on one line and payload_names once, opening on a line of its own, and ask payload_names about its patterns, or the scan above has nothing to read"
# The scan seen to find a loose match, on a copy holding one of each kind.
mkdir -p "$WORK/pat/loose"
{ cat "$DIR/$SDG"; printf '%s\n' '[[ $payload =~ $RUNS ]] || exit 0' 'payload_match "$payload" "$RUNS" || exit 0'; } > "$WORK/pat/loose/$SDG"
[ "$(sdg_loose "$WORK/pat/loose/$SDG" | wc -l | tr -d ' ')" = "$(( $(printf '%s' "$loose" | grep -c .) + 2 ))" ] && ok \
  || bad "#4048 the scan for a match outside the one reader should find both kinds added to a copy of $SDG, and found: $(sdg_loose "$WORK/pat/loose/$SDG")"

echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
