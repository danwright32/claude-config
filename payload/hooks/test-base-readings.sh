#!/usr/bin/env bash
#
# test-base-readings.sh: the base of a push read two ways, and a push judged under each
# (lib/two-base-readings.sh ps_base_readings, claude-config#3906).
#
#   1. THE SCAN. Every hook that reads the base of a push says, once and at its top level, what it
#      does where the two readings differ, before it reads a base, with the time limit it gave
#      ps_both_readings. Which functions read a base is derived from the libraries.
#   2. Where the reading is switched: the files that ask ps_reading_short.
#   3. When the two readings agree, and when they do not.
#   4. Which reading a run is, and who it believes that from.
#   5. The two runs: both made, either refusing refuses, and a run that cannot be made or finished is
#      a refusal that says so from a gate, and one line with no refusal from a hook that only advises.
#   6. What a refusal says about how the readings differ, and which repair it names.
#   7. The commit message check, where the upstream is a local branch.
#   8. The questions a hook asks outside the two runs, which answer for both readings.
set -u
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# Its own wall clock, and whatever it starts stopped with it however it ends (claude-config#465).
. "$DIR/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?
LIB="$DIR/lib/push-scope.sh"
TWO="$DIR/lib/two-base-readings.sh"
pass=0; fail=0
ok() { pass=$((pass+1)); }
no() { fail=$((fail+1)); echo "FAIL: $1"; }
is() {  # <got> <want> <name>
  if [ "$1" = "$2" ]; then ok; else no "$3: got [$1], wanted [$2]"; fi
}
has() {  # <text> <part> <name>
  case "$1" in *"$2"*) ok ;; *) no "$3: [$2] is not in [${1:0:600}]" ;; esac
}
lacks() {  # <text> <part> <name>
  case "$1" in *"$2"*) no "$3: [$2] is in [${1:0:600}]" ;; *) ok ;; esac
}
T="$(mktemp -d "${TMPDIR:-/tmp}/base-readings.XXXXXX")" || exit 1
trap 'rm -rf "$T"' EXIT
# shellcheck source=lib/shadowed-base-fixture.sh
. "$DIR/lib/shadowed-base-fixture.sh"

# ---- 1. the scan ----
# Who reads a base is derived from the libraries, never listed by hand: a list is exactly as long
# as what its writer thought of. The two readings differ where a function asks ps_reading_short. A
# function that names one of those reaches a reading, and so does one that names it, and so on.
# The chain ends at a function that asks which reading the run is (it names PS__BASE_READING):
# that one answers by itself for a run that is neither reading, so a hook may call it with no
# second run. Those are printed apart, for the check below that each is known and has rows.
derive_readers() {  # <library file>...  ->  "readers a|b", "settled a b", and "stray <file>:<line>" for a line outside any function that names a reader
  awk '
    function words(s,   n, a, i, out) {
      n = split(s, a, /[^A-Za-z0-9_]+/); out = " "
      for (i = 1; i <= n; i++) if (a[i] != "") out = out a[i] " "
      return out
    }
    FNR == 1 { cur = "" }
    /^[[:space:]]*#/ { next }
    match($0, /^[A-Za-z_][A-Za-z0-9_]*\(\)[[:space:]]*\{/) {
      cur = $0; sub(/\(\).*$/, "", cur)
      rest = substr($0, RLENGTH + 1)
      # What follows the brace on its line is a comment, or the body of a one line function.
      if (rest ~ /^[[:space:]]*#/) rest = ""
      if (!(cur in body)) order[++nf] = cur
      body[cur] = body[cur] words(rest)
      if (rest ~ /\}[[:space:]]*$/) cur = ""
      next
    }
    cur != "" && /^\}/ { cur = ""; next }
    cur != "" { body[cur] = body[cur] words($0); next }
    { loose[++nl] = FILENAME ":" FNR; loosew[nl] = words($0) }
    END {
      for (i = 1; i <= nf; i++) if (index(body[order[i]], " PS__BASE_READING ")) settled[order[i]] = 1
      n = 0
      for (i = 1; i <= nf; i++) {
        f = order[i]
        if (!(f in settled) && index(body[f], " ps_reading_short ")) { reads[f] = 1; list[++n] = f }
      }
      for (k = 1; k <= n; k++) {
        m = " " list[k] " "
        for (i = 1; i <= nf; i++) {
          f = order[i]
          if (!(f in reads) && !(f in settled) && index(body[f], m)) { reads[f] = 1; list[++n] = f }
        }
      }
      printf "readers "
      for (k = 1; k <= n; k++) printf "%s%s", (k > 1 ? "|" : ""), list[k]
      printf "\nsettled"
      for (i = 1; i <= nf; i++) {
        f = order[i]
        if (!(f in settled)) continue
        hit = index(body[f], " ps_reading_short ")
        for (k = 1; k <= n && !hit; k++) hit = index(body[f], " " list[k] " ")
        if (hit) printf " %s", f
      }
      printf "\n"
      for (j = 1; j <= nl; j++) {
        for (k = 1; k <= n; k++) if (index(loosew[j], " " list[k] " ")) { print "stray " loose[j]; break }
      }
    }' "$@"
}
LIBS=()
for f in "$DIR"/lib/*.sh; do
  case "${f##*/}" in test-*|test_*) continue ;; esac
  LIBS+=("$f")
done
READERS=""; SETTLED=""; STRAY=""
while IFS= read -r line; do
  case "$line" in
    "readers "*) READERS="${line#readers }" ;;
    settled*) SETTLED="${line#settled}" ;;
    "stray "*) STRAY="$STRAY ${line#stray }" ;;
  esac
done <<DERIVED
$(derive_readers "${LIBS[@]}")
DERIVED
is "$STRAY" "" "no line of a library outside a function names a reader of a base, where the derivation would not see who runs it"
# The derivation is only a check while it finds the readers that were once listed here by hand.
for n in ps_base_ref ps_merge_base ps_pending_base ps_pushed_base ps_merged_apart ps__default_ref ps__base_merge_base pc_resolve wnm_push_messages sb_stacked_base; do
  case "|$READERS|" in *"|$n|"*) ok ;; *) no "the derivation does not find $n, which reads the base of a push" ;; esac
done
is "$SETTLED" " ps_on_default_branch ps__default_refs ps__readings_agree ps__readings_how ps_base_readings" \
  "the functions that answer for both readings in a run that is neither (a new one is a new place a hook may ask with no second run, and needs rows of its own)"
# The derivation itself, on a small library: a chain of readers, a function that settles the
# question, one that only calls it, and a line outside any function.
mkdir -p "$T/derive"
printf '%s\n' 'ps_reading_short() { [ "${PS__BASE_READING-}" = short ]; }' \
  'd_default() {' '  if ps_reading_short; then echo short; else echo full; fi' '}' \
  'd_reader() {   # PS__BASE_READING is named here in a comment alone' '  d_default' '}' \
  'd_far() { d_reader; }' \
  'd_both() {' '  if [ -z "${PS__BASE_READING-}" ]; then ( PS__BASE_READING=full; d_default ); ( PS__BASE_READING=short; d_default ); return; fi' '  d_default' '}' \
  'd_asks_both() { d_both; }' \
  'd_other() { echo nothing; }' > "$T/derive/lib.sh"
is "$(derive_readers "$T/derive/lib.sh" | tr '\n' ';')" "readers d_default|d_reader|d_far;settled d_both;" \
  "derivation: the readers are the chain up from ps_reading_short, and it ends at the function that asks which reading the run is"
printf '%s\n' 'd_far' >> "$T/derive/lib.sh"
has "$(derive_readers "$T/derive/lib.sh")" "stray $T/derive/lib.sh:15" "derivation: a reader named outside any function is said, with its line"

scan_hook() {  # <file>  ->  why it is wrong, or "reads" when it reads a base and is right, or nothing
  awk -v readers="ps_reading_short|$READERS" '
    /^[[:space:]]*#/ { next }
    /declare -F/ { next }
    /^ps_both_readings "\$payload" [0-9]+( after)?[[:space:]]*$/ { both = $3; both_after = ($4 == "after") }
    # The call may stand after variables set for it alone (NAME= ps_base_readings ...).
    { call = $0; sub(/^([A-Z_]+= )+/, "", call) }
    call ~ /^ps_base_readings "\$payload" [0-9]+( after| "\$top"| \. advice)?[[:space:]]*$/ { split(call, w, " "); calls++; at = NR; lim = w[3]; after = (w[4] == "after"); next }
    /ps_base_readings/ { stray = NR }
    $0 ~ ("(^|[^_[:alnum:]])(" readers ")([^_[:alnum:]]|$)") { if (!first) first = NR }
    END {
      if (!first) exit 0
      if (stray) { printf "line %d names ps_base_readings in a form that is not the one call at the top level", stray; exit 0 }
      if (calls == 0) { printf "it reads the base of a push at line %d and never calls ps_base_readings", first; exit 0 }
      if (calls > 1) { printf "it calls ps_base_readings %d times", calls; exit 0 }
      if (at > first) { printf "it reads the base of a push at line %d, before it calls ps_base_readings at line %d", first, at; exit 0 }
      if (lim != both) { printf "it gives ps_base_readings %s seconds and ps_both_readings %s", lim, both; exit 0 }
      if (after != both_after) { printf "it says after to one of ps_base_readings and ps_both_readings and not to the other"; exit 0 }
      printf "reads"
    }' "$1"
}
readers_found=0
for f in "$DIR"/*.sh; do
  case "${f##*/}" in test-*) continue ;; esac
  why="$(scan_hook "$f")"
  case "$why" in
    "") ;;
    reads) readers_found=$((readers_found+1)); ok ;;
    *) no "${f##*/}: $why" ;;
  esac
done
# The scan is only a check while it finds the gates it is for.
if [ "$readers_found" -ge 10 ]; then ok; else no "the scan found $readers_found hooks that read the base of a push, fewer than the 10 it must"; fi

mkdir -p "$T/scan"
TOP='payload="$(cat)"'
BOTH='ps_both_readings "$payload" 30'
printf '%s\n' "$TOP" "$BOTH" 'ps_base_readings "$payload" 30' 'base="$(ps_base_ref)"' > "$T/scan/right.sh"
printf '%s\n' "$TOP" "$BOTH" 'ps_base_readings "$payload" 30 "$top"' 'x="$(sb_stacked_base "$top")"' > "$T/scan/right-dir.sh"
printf '%s\n' "$TOP" 'ps_both_readings "$payload" 15 after' 'ps_base_readings "$payload" 15 after' 'mb="$(ps_pushed_base)"' > "$T/scan/right-after.sh"
printf '%s\n' "$TOP" "$BOTH" 'ps_base_readings "$payload" 30 . advice' 'base="$(ps_base_ref)"' > "$T/scan/right-advice.sh"
printf '%s\n' "$TOP" "$BOTH" 'echo nothing' > "$T/scan/no-reader.sh"
printf '%s\n' "$TOP" "$BOTH" 'base="$(ps_base_ref)"' > "$T/scan/missing.sh"
printf '%s\n' "$TOP" "$BOTH" 'base="$(ps_base_ref)"' 'ps_base_readings "$payload" 30' > "$T/scan/late.sh"
printf '%s\n' "$TOP" "$BOTH" 'ps_base_readings "$payload" 60' 'pc_resolve "$cmd"' > "$T/scan/other-limit.sh"
printf '%s\n' "$TOP" "$BOTH" 'ps_base_readings "$payload" 30 after' 'pc_resolve "$cmd"' > "$T/scan/after-on-a-gate.sh"
printf '%s\n' "$TOP" "$BOTH" 'if true; then' '  ps_base_readings "$payload" 30' 'fi' 'pc_resolve "$cmd"' > "$T/scan/nested.sh"
printf '%s\n' "$TOP" "$BOTH" '# ps_base_readings "$payload" 30' 'wnm_push_messages "$cmd"' > "$T/scan/commented.sh"
printf '%s\n' "$TOP" "$BOTH" 'ps_base_readings "$payload" 30' 'ps_base_readings "$payload" 30' 'pc_resolve "$cmd"' > "$T/scan/twice.sh"
printf '%s\n' "$TOP" "$BOTH" 'found="$(ps_push_to_held_branch "$cmd" "$dir")"' 'ps_on_default_branch "$top" && exit 0' 'def="$(ps_pending_merge_of_default "$cmd" "$dir")"' > "$T/scan/asks-both.sh"
printf '%s\n' "$TOP" "$BOTH" 'if ps_reading_short; then exit 0; fi' > "$T/scan/asks-which.sh"
printf '%s\n' "$TOP" "$BOTH" 'ps__on_default_branch "$top" && exit 0' > "$T/scan/one-reading.sh"
for n in right right-dir right-after right-advice; do is "$(scan_hook "$T/scan/$n.sh")" reads "scan: $n.sh is right"; done
is "$(scan_hook "$T/scan/no-reader.sh")" "" "scan: a hook that reads no base is passed over"
is "$(scan_hook "$T/scan/asks-both.sh")" "" "scan: a hook that asks only the questions that answer for both readings needs no second run"
for n in missing late other-limit after-on-a-gate nested commented twice asks-which one-reading; do
  case "$(scan_hook "$T/scan/$n.sh")" in ""|reads) no "scan: $n.sh is not flagged" ;; *) ok ;; esac
done

# ---- 2. where the reading is switched ----
asking=""
for f in "$DIR"/*.sh "$DIR"/lib/*.sh; do
  case "${f##*/}" in test-*) continue ;; esac
  text="$(grep -v '^[[:space:]]*#' "$f")"
  case "$text" in *ps_reading_short*) asking="$asking ${f#"$DIR"/}" ;; esac
done
is "$asking" " linux-sections-before-push.sh lib/push-changes.sh lib/push-scope.sh lib/work-names-messages.sh" \
  "the files that ask ps_reading_short (a new one is a new place the two readings differ, and needs rows of its own)"

# ---- 3. when the readings agree ----
agree() { ( cd "$1" && . "$LIB" && . "$TWO" && ps__readings_agree ); }
under() {  # <work> <reading> <function> [arg]
  ( cd "$1" && . "$LIB" && PS__BASE_READING="$2" && "$3" ${4:+"$4"} )
}
for shape in $SBF_SHAPES; do
  W="$(sbf_held_repo "$T/agree-$shape" src/held.ts $'// a held line\n')"
  if sbf_apply "$W" "$shape"; then ok; else no "agree, $shape: the fixture does not hold"; fi
  if agree "$W"; then got=agree; else got=differ; fi
  case "$shape" in
    control) is "$got" agree "an ordinary checkout has one reading" ;;
    upstream-branch|upstream-loose)
      # The short name of an upstream is the one git abbreviates it to. Where git gives a name the
      # local branch cannot answer for (remotes/origin/feat, as git 2.51 does under either
      # setting), both readings name the remote's branch and are one reading; where it gives the
      # name the local branch answers for, they differ.
      ab="$(git -C "$W" rev-parse --abbrev-ref --symbolic-full-name '@{u}' 2>/dev/null)"
      if [ "$(git -C "$W" rev-parse --verify --quiet "$ab" 2>/dev/null)" = "$(git -C "$W" rev-parse HEAD)" ]; then
        is "$got" differ "$shape: git abbreviates the upstream to $ab, which the local branch answers for, so the two readings differ"
      else
        is "$got" agree "$shape: git abbreviates the upstream to $ab, which only the remote's branch answers for, so there is one reading"
        is "$(under "$W" short ps_base_ref)" "$(git -C "$W" rev-parse --symbolic-full-name '@{u}')" "$shape: by short names the base is the upstream on the remote"
      fi ;;
    *) is "$got" differ "$shape: the two readings differ" ;;
  esac
done
# The same answers from both readings are not enough: a local upstream on HEAD, one commit past
# what the remote holds, starts both at that commit, and the scanners gate still reads it two ways.
W="$T/agree-local-upstream/work"
is "$(under "$W" full ps_merge_base "$(under "$W" full ps_base_ref)")" "$(under "$W" short ps_merge_base "$(under "$W" short ps_base_ref)")" \
  "local-upstream: both readings start at the same commit, so only the base not being on the remote tells them apart"

# What each reading names, in full, in a checkout where a local name is in the way.
W="$T/agree-default-branch/work"
is "$(under "$W" full ps__default_ref)" refs/remotes/origin/main "default-branch: by full names the default branch is the remote's"
is "$(under "$W" short ps__default_ref)" refs/heads/origin/main "default-branch: by short names it is the local branch git resolves the name to"
is "$(under "$W" short ps_ref_label refs/heads/origin/main)" origin/main "the label of a local branch is its short name"
W="$T/agree-default-tag/work"
is "$(under "$W" short ps__default_ref)" refs/tags/origin/main "default-tag: by short names it is the tag git resolves the name to"
is "$(under "$W" short ps_ref_label refs/tags/origin/main)" origin/main "the label of a tag is its short name"
W="$T/agree-no-base/work"
is "$(under "$W" short ps_merge_base "")" "$(git -C "$W" rev-parse HEAD~1)" "no-base: by short names the push starts at the commit before HEAD"
is "$(under "$W" full ps_merge_base "")" "$(git -C "$W" hash-object -t tree /dev/null)" "no-base: by full names it starts at the empty tree"

# ---- 4. which reading a run is ----
W="$T/agree-control/work"
# Four small scripts, written out so that every command this suite runs stands in a file: ask.sh
# says which reading its process is; tell.sh names its own process as the parent of a run by short
# names and starts the script it is handed; pass.sh starts ask.sh without loading the library;
# load.sh loads the library and then starts ask.sh.
printf '%s\n' '. "$BR_LIB"' 'if ps_reading_short; then echo short; else echo "not short"; fi' > "$T/ask.sh"
printf '%s\n' 'PS_BASE_READING="short:$$" bash "$1"' 'true' > "$T/tell.sh"
printf '%s\n' 'bash "$BR_T/ask.sh"' 'true' > "$T/pass.sh"
printf '%s\n' '. "$BR_LIB"' 'bash "$BR_T/ask.sh"' 'true' > "$T/load.sh"
asked() { ( cd "$W" && env BR_LIB="$LIB" BR_T="$T" "$@" ); }
is "$(asked bash "$T/ask.sh")" "not short" "with nothing said, a run is not the short reading"
is "$(asked PS_BASE_READING="short:1" bash "$T/ask.sh")" "not short" "a reading named by a process that is not the parent is not believed"
is "$(asked bash "$T/tell.sh" "$T/ask.sh")" "short" "a reading named by the parent is believed"
is "$(asked bash "$T/tell.sh" "$T/pass.sh")" "not short" "a process the run starts that does not load the library hands the reading no further"
is "$(asked bash "$T/tell.sh" "$T/load.sh")" "not short" "a process the short run starts is not told it is a reading, even when it loads the library"
# How long a run has is told beside which reading it is, and believed only with it: ask-seconds.sh
# says the number its process was told, and tell-seconds.sh starts it as tell.sh does, with a number.
printf '%s\n' '. "$BR_LIB"' '. "${BR_LIB%/*}/two-base-readings.sh"' 'ps_reading_seconds || echo nothing' > "$T/ask-seconds.sh"
printf '%s\n' 'PS_BASE_READING="full:$$" PS_BASE_SECONDS="$2" bash "$1"' 'true' > "$T/tell-seconds.sh"
is "$(asked bash "$T/tell-seconds.sh" "$T/ask-seconds.sh" 44 2>&1)" 44 "the seconds a run has are believed from the parent that names its reading"
is "$(asked bash "$T/tell-seconds.sh" "$T/ask-seconds.sh" 0 2>&1)" 0 "no seconds left is a number too, and is told"
is "$(asked bash "$T/tell-seconds.sh" "$T/ask-seconds.sh" soon 2>&1)" nothing "seconds that are not a whole number are no number"
is "$(asked bash "$T/tell-seconds.sh" "$T/ask-seconds.sh" "" 2>&1)" nothing "a reading told no number has none"
is "$(asked PS_BASE_READING="full:1" PS_BASE_SECONDS=44 bash "$T/ask-seconds.sh" 2>&1)" nothing "seconds named beside a reading that is not believed are not believed"
is "$(asked PS_BASE_SECONDS=44 bash "$T/ask-seconds.sh" 2>&1)" nothing "seconds named with no reading are not believed"

# ---- 5. the two runs ----
cat > "$T/hook.sh" <<'HOOK'
#!/usr/bin/env bash
. "$BR_LIB"
. "${BR_LIB%/*}/two-base-readings.sh"
# A row about the time limit sets the clock: the seconds spent are what the row says they are,
# however long the machine took to start this hook, so what is left is the same on every run.
# BR_ELAPSED is a number that stands still. BR_CLOCK is a file holding the number, which a run
# named in BR_TAKES moves on in place of taking that long.
if [ -n "${BR_CLOCK-}" ]; then ps__elapsed() { cat "$BR_CLOCK"; }
elif [ -n "${BR_ELAPSED-}" ]; then ps__elapsed() { printf '%s' "$BR_ELAPSED"; }; fi
payload="$(cat)"
cd "$BR_REPO" || exit 9
[ -z "${BR_BOTH-}" ] || PS_BASE_BOTH=1
[ -z "${BR_RUN-}" ] || PS_BASE_RUN="$BR_RUN"
# A hook that loaded lib/hook-notice.sh says a notice through it, and one that did not says it plain.
[ -z "${BR_NOTICE-}" ] || . "${BR_LIB%/*}/hook-notice.sh" || exit 9
if [ -n "${BR_NODIR-}" ]; then ps_base_readings "$payload" "${BR_LIMIT-30}" ""
elif [ -n "${BR_ADVICE-}" ]; then ps_base_readings "$payload" "${BR_LIMIT-30}" . advice
else ps_base_readings "$payload" "${BR_LIMIT-30}" ${BR_AFTER:+after}; fi
mode="${PS__BASE_READING:-one}"
echo "ran $mode" >> "$BR_LOG"
[ -z "${BR_TOLD-}" ] || echo "$mode $(ps_reading_seconds || echo nothing)" >> "$BR_TOLD"
# A run that takes time moves the set clock on in place of taking that time, so no row waits for
# the real one.
case " ${BR_TAKES:-} " in *" $mode "*) echo "${BR_TOOK:-40}" > "$BR_CLOCK" ;; esac
if [ -n "${BR_KEEP-}" ]; then
  echo "kept $mode" | ps_keep append "$BR_KEEP" || echo "not kept $mode" >> "$BR_LOG"
  echo "count $mode" | ps_keep replace "$BR_KEEP.count" || echo "count not kept $mode" >> "$BR_LOG"
fi
case " ${BR_REFUSE:-} " in *" $mode "*) echo "refused under $mode" >&2; exit 2 ;; esac
case " ${BR_ERROR:-} " in *" $mode "*) echo "errored under $mode" >&2; exit 1 ;; esac
case " ${BR_DENY:-} " in *" $mode "*) echo '{"hookSpecificOutput": {"hookEventName": "PreToolUse", "permissionDecision": "deny", "permissionDecisionReason": "denied under '"$mode"'"}}'; exit 0 ;; esac
case " ${BR_ASK:-} " in *" $mode "*) echo '{"hookSpecificOutput": {"hookEventName": "PreToolUse", "permissionDecision": "ask", "permissionDecisionReason": "asked under '"$mode"'"}}'; exit 0 ;; esac
case " ${BR_BLOCK:-} " in *" $mode "*) echo '{"decision": "block", "reason": "blocked under '"$mode"'"}'; exit 0 ;; esac
# A slow run waits for a file nothing writes, so only the stop under test ends it, however loaded
# the machine is. The wait gives up at the ceiling only a hang reaches (lib/hang-wait.sh), far past
# any stop, so that a stop that never comes fails the row instead of hanging the suite.
case " ${BR_SLOW:-} " in *" $mode "*)
  . "${BR_LIB%/*}/hang-wait.sh" || exit 9
  hang_wait '[ -e "$BR_LOG.release" ]'
  echo "never stopped $mode" >> "$BR_LOG" ;;
esac
case " ${BR_NOTE:-} " in *" $mode "*) echo "noticed under $mode" >&2 ;; esac
case " ${BR_QUIET:-} " in *" $mode "*) exit 0 ;; esac
echo "out $mode"
exit 0
HOOK
run_hook() {  # <work> [VAR=value ...]  ->  RC, OUT, ERR, LOG
  local w="$1"; shift
  rm -f "$T/log"
  OUT="$(env BR_LIB="$LIB" BR_REPO="$w" BR_LOG="$T/log" "$@" bash "$T/hook.sh" <<< '{"tool_input":{"command":"git push"}}' 2> "$T/err")"; RC=$?
  ERR="$(cat "$T/err")"
  LOG=""
  if [ -f "$T/log" ]; then LOG="$(tr '\n' ',' < "$T/log")"; fi
}
CONTROL="$T/agree-control/work"
LOCAL="$T/agree-local-upstream/work"
run_hook "$CONTROL"
is "$RC $LOG $OUT" "0 ran one, out one" "an ordinary checkout is judged once, in the hook's own process"
run_hook "$LOCAL"
is "$RC $LOG $OUT" "0 ran short,ran full, out full" "where the readings differ the hook runs once under each, and both allowing allows"
is "$ERR" "" "both allowing says nothing more"
# A notice the short reading gave while allowing (a gate saying it could not judge) is what was
# said before, and is passed on even when the full reading allowed with nothing to say.
run_hook "$LOCAL" BR_NOTE=short
is "$RC $OUT" "0 out full" "a notice from the short reading does not change the answer"
has "$ERR" "noticed under short" "and the notice is passed on"
has "$ERR" "what stands above is from the reading by short names" "with a line under it saying which reading's words they are"
has "$ERR" "The reading by full names allowed the push as well" "and that the other reading allowed the push too"
run_hook "$LOCAL" BR_NOTE="short full"
has "$ERR" "noticed under short" "where each reading gave a notice of its own, the short reading's is passed on"
has "$ERR" "noticed under full" "and so is the full reading's"
run_hook "$LOCAL" BR_QUIET=full
is "$RC $OUT" "0 out short" "what the short reading printed is the answer where the full reading printed nothing"
run_hook "$LOCAL" BR_REFUSE=short
is "$RC $LOG" "2 ran short," "the short reading refusing refuses, and the other is not run"
has "$ERR" "refused under short" "the refusal is the run's own"
has "$ERR" "This refusal is from the reading by short names" "the refusal says the short reading made it"
run_hook "$LOCAL" BR_REFUSE=full
is "$RC $LOG" "2 ran short,ran full," "the full reading refusing refuses"
has "$ERR" "refused under full" "the refusal is the run's own"
has "$ERR" "This refusal is from the reading by full names" "the refusal says the full reading made it"
run_hook "$LOCAL" BR_REFUSE="short full"
is "$RC" 2 "both refusing refuses"
# An exit that is neither 0 nor 2 is an error Claude Code lets the command past, so it refuses
# nothing and must not stand in for the reading that was not run.
run_hook "$LOCAL" BR_ERROR=short BR_REFUSE=full
is "$RC $LOG" "2 ran short,ran full," "the short reading ending on an error still leaves the full reading to refuse"
has "$ERR" "refused under full" "and the refusal is the full run's own"
has "$ERR" "the reading by short names ended on an error (exit 1) and refused nothing" "and the note says what the short reading did"
lacks "$ERR" "allowed the push" "and does not say the short reading allowed the push"
run_hook "$LOCAL" BR_ERROR=short
is "$RC $LOG" "1 ran short,ran full," "the short reading's error is the answer when the full reading refuses nothing"
has "$ERR" "errored under short" "and what that run said is passed on"
run_hook "$LOCAL" BR_ERROR=full
is "$RC $LOG" "1 ran short,ran full," "the full reading's error is the answer when the short reading allowed"
# A refusal can also be an answer on standard output from a run that exits 0.
run_hook "$LOCAL" BR_DENY=short
is "$RC $LOG" "0 ran short,ran full," "a short reading that denies on standard output is run to its end, and so is the full one"
has "$OUT" "denied under short" "and its denial is the answer"
run_hook "$LOCAL" BR_DENY=full
is "$RC $LOG" "0 ran short,ran full," "a full reading that denies on standard output ends with exit 0"
has "$OUT" "denied under full" "and its denial is the answer"
lacks "$OUT" "out short" "and the short run's allowing output is not printed beside it"
run_hook "$LOCAL" BR_ERROR=short BR_DENY=full
has "$OUT" "denied under full" "the full reading's denial stands over the short reading's error"
is "$RC" 0 "and the exit is the one Claude Code reads a denial from"
run_hook "$LOCAL" BR_LIMIT=abc
is "$RC $LOG" "2 " "a hook that does not say how long it may take judges nothing, and refuses"
has "$ERR" "BLOCKED" "and says so"
run_hook "$LOCAL" BR_LIMIT=6 BR_ELAPSED=1 BR_SLOW=short
is "$RC" 2 "a reading that does not finish in the time it has is a refusal"
has "$ERR" "was stopped, so it was not judged" "and the refusal says it was stopped"
lacks "$LOG" "never stopped" "and the run was ended by the stop, not by itself"
run_hook "$LOCAL" BR_LIMIT=8 BR_ELAPSED=1 BR_SLOW=full
is "$RC" 2 "the second reading not finishing is a refusal too"
has "$ERR" "was stopped, so it was not judged" "and the refusal says it was stopped"
lacks "$LOG" "never stopped" "and that run was ended by the stop too"
# With the clock set past what a run needs, the run is never started, and the refusal says that.
run_hook "$LOCAL" BR_LIMIT=6 BR_ELAPSED=5
is "$RC $LOG" "2 " "a hook with too little of its limit left starts neither reading, and refuses"
has "$ERR" "By the time the reading by short names could start, 5 of the 6 seconds this gate has were spent" "and the refusal says how much of the limit was spent"
run_hook "$LOCAL" BR_AFTER=1
is "$RC $LOG $OUT" "0 ran one, out one" "a hook that runs after the command is judged once"
# A gate that hands over the repository's directory and has none hands over nothing: the checkout
# the hook stands in is not the push's, and is not read in its place.
run_hook "$LOCAL" BR_NODIR=1
is "$RC $LOG $OUT" "0 ran one, out one" "a hook that found no repository and says so is judged once, wherever it stands"
run_hook "$T" BR_REFUSE=one
is "$RC $LOG" "2 ran one," "outside a repository there is no base to read two ways, and the hook goes on by itself"
# A denial on standard output is a refusal, and an error exit of the other reading, which Claude
# Code lets past, must not stand over it.
run_hook "$LOCAL" BR_DENY=short BR_ERROR=full
is "$RC $LOG" "0 ran short,ran full," "a short reading's denial stands over the full reading's error"
has "$OUT" "denied under short" "and the denial is what is printed"
run_hook "$LOCAL" BR_DENY="short full"
has "$OUT" "denied under full" "where both deny, the denial printed is the full reading's"
lacks "$OUT" "denied under short" "and the short reading's is not printed beside it"
# An ask and a block stop the command from running unasked, as a denial does, so neither is lost
# to an allowing answer the other reading printed.
run_hook "$LOCAL" BR_ASK=short
is "$RC $LOG" "0 ran short,ran full," "a short reading that asks on standard output is run to its end, and so is the full one"
has "$OUT" "asked under short" "and its ask is the answer"
lacks "$OUT" "out full" "and the full run's allowing output is not printed in its place"
run_hook "$LOCAL" BR_ASK=full
has "$OUT" "asked under full" "a full reading's ask is the answer"
lacks "$OUT" "out short" "and the short run's allowing output is not printed beside it"
run_hook "$LOCAL" BR_BLOCK=short
has "$OUT" "blocked under short" "a short reading's block is the answer"
lacks "$OUT" "out full" "and the full run's allowing output is not printed in its place"
run_hook "$LOCAL" BR_BLOCK=full
has "$OUT" "blocked under full" "a full reading's block is the answer"
lacks "$OUT" "out short" "and the short run's allowing output is not printed beside it"
aloud() { if ( . "$LIB" && . "$TWO" && ps__refused_aloud "$1" ); then printf refusal; else printf 'no refusal'; fi; }
for said in '"permissionDecision": "deny"' '"permissionDecision":"deny"' '"permissionDecision": "ask"' '"permissionDecision":"ask"' '"decision": "block"' '"decision":"block"'; do
  is "$(aloud "{$said}")" refusal "an answer on standard output holding $said is a refusal"
done
is "$(aloud '{"hookSpecificOutput": {"permissionDecision": "allow"}}')" "no refusal" "an answer that allows is not a refusal"
is "$(aloud '')" "no refusal" "no answer at all is not a refusal"

# ---- 5b. a gate whose report and record are of both readings ----
# Such a gate says so (both), and a refusal by short names then does not end the judging.
run_hook "$LOCAL" BR_BOTH=1 BR_REFUSE=short
is "$RC $LOG" "2 ran short,ran full," "both: the short reading refusing refuses, and the full reading is still run"
has "$ERR" "refused under short" "both: the refusal is the short run's own"
has "$ERR" "This refusal is from the reading by short names" "both: the note says the short reading made it"
has "$ERR" "the reading by full names allowed the push" "both: and says what the full reading answered"
lacks "$ERR" "was not run" "both: and does not say the full reading was not run"
run_hook "$LOCAL" BR_BOTH=1 BR_REFUSE="short full"
is "$RC $LOG" "2 ran short,ran full," "both: where each refuses, each was run"
has "$ERR" "refused under full" "both: the refusal reported is the full run's own"
lacks "$ERR" "refused under short" "both: one reading's words are reported, never the two mixed"
has "$ERR" "This refusal is from the reading by full names" "both: the note names the reading whose words are above it"
has "$ERR" "the reading by short names refused it too" "both: and says the short reading refused as well"
run_hook "$LOCAL" BR_BOTH=1 BR_REFUSE=short BR_ERROR=full
is "$RC" 2 "both: a short refusal stands over the full reading's error"
has "$ERR" "refused under short" "both: and the refusal is the short run's own"
has "$ERR" "the reading by full names ended on an error (exit 1) and refused nothing" "both: and the note says what the full reading did"
run_hook "$LOCAL" BR_BOTH=1 BR_LIMIT=8 BR_ELAPSED=1 BR_REFUSE=short BR_SLOW=full
is "$RC" 2 "both: a short refusal stands where the full reading did not finish"
has "$ERR" "refused under short" "both: and the refusal is the short run's own"
has "$ERR" "the reading by full names did not finish" "both: and the note says the full reading did not finish"
lacks "$ERR" "allowed the push" "both: and does not say the full reading allowed the push"
run_hook "$LOCAL" BR_REFUSE=short
has "$ERR" "the reading by full names was not run" "a gate that did not ask for both: the note says the full reading was not run"

# ---- 5c. what a gate keeps of a push is kept once ----
# The stub keeps a line (append) and a count (replace) on every run, before it answers.
K="$T/keep"; mkdir -p "$K"
kept() { if [ -f "$K/$1" ]; then tr '\n' ',' < "$K/$1"; fi; }
run_hook "$CONTROL" BR_KEEP="$K/one"
is "$(kept one) $(kept one.count)" "kept one, count one," "one run keeps what it writes, there and then"
run_hook "$LOCAL" BR_KEEP="$K/two"
is "$LOG" "ran short,ran full," "two runs, each keeping a line and a count"
is "$(kept two) $(kept two.count)" "kept full, count full," "two runs that both allow keep one line and one count, the full reading's"
run_hook "$LOCAL" BR_KEEP="$K/two"
is "$(kept two)" "kept full,kept full," "a second push adds one line more, not two"
run_hook "$LOCAL" BR_KEEP="$K/short" BR_REFUSE=short
is "$(kept short) $(kept short.count)" "kept short, count short," "a short refusal that ends the judging keeps the short reading's"
run_hook "$LOCAL" BR_KEEP="$K/full" BR_REFUSE=full
is "$(kept full)" "kept full," "a full refusal keeps the full reading's alone"
run_hook "$LOCAL" BR_KEEP="$K/both" BR_BOTH=1 BR_REFUSE="short full"
is "$(kept both)" "kept full," "both, each refusing: what is kept is of the reading that is reported"
run_hook "$LOCAL" BR_KEEP="$K/bothshort" BR_BOTH=1 BR_REFUSE=short
is "$(kept bothshort)" "kept short," "both, the short reading alone refusing: what is kept is the short reading's"
run_hook "$LOCAL" BR_KEEP="$K/quiet" BR_QUIET=full
is "$RC $OUT" "0 out short" "where the short reading's output is the answer"
is "$(kept quiet)" "kept short," "what is kept is the short reading's too"
run_hook "$LOCAL" BR_KEEP="$K/late" BR_LIMIT=6 BR_ELAPSED=1 BR_SLOW=short
is "$RC" 2 "a reading stopped at the time limit refuses"
is "$(kept late)" "" "and nothing is kept of a push that no reading answered for"
run_hook "$LOCAL" BR_KEEP="$K/nowhere/deep/file"
is "$LOG" "ran short,not kept short,count not kept short,ran full,not kept full,count not kept full," "a record with nowhere to be written fails in the run that keeps it, so the gate can say so"

# ---- 5d. each run is told how long it has ----
# What is left of the limit when the run starts, which is where its stop is set, so a gate with a
# wait of its own can size that wait instead of being stopped in it.
told() { awk -v m="$1" '$1 == m { print $2 }' "$T/told" 2>/dev/null; }
whole() { case "$1" in ''|*[!0-9]*) printf '%s' -1 ;; *) printf '%s' "$1" ;; esac; }
rm -f "$T/told"; run_hook "$CONTROL" BR_TOLD="$T/told"
is "$(told one)" nothing "a run that is not a reading is told no number of seconds"
# With the clock set, the numbers are exact: each run is told the limit less what is spent when it
# starts and what the library keeps back. What the run by short names takes is the number the
# stand in writes to the clock, which is set, not measured.
back="$(whole "$( . "$LIB"; printf '%s' "$PS__READING_RESERVE" )")"
rm -f "$T/told"; echo 0 > "$T/clock"; run_hook "$LOCAL" BR_LIMIT=1000 BR_TOLD="$T/told" BR_CLOCK="$T/clock" BR_TAKES=short
is "$(told short)" "$(( 1000 - back ))" "of a limit of 1000 seconds with none spent, the run by short names is told all but what is kept back"
is "$(told full)" "$(( 1000 - 40 - back ))" "the run by full names is told what the run by short names left, the 40 seconds it took fewer"
# With the hook's own clock, the limit is far past anything the two runs take, so the bounds hold
# however slowly a run starts.
rm -f "$T/told"; run_hook "$LOCAL" BR_LIMIT=1000 BR_TOLD="$T/told"
ts="$(whole "$(told short)")"; tf="$(whole "$(told full)")"
if [ "$ts" -ge 600 ] && [ "$ts" -le 997 ]; then ok; else no "of a limit of 1000 seconds the run by short names is told what is left when it starts: got [$(told short)]"; fi
if [ "$tf" -ge 600 ] && [ "$tf" -le "$ts" ]; then ok; else no "the run by full names is told what the run by short names left, no more than its [$(told short)]: got [$(told full)]"; fi
# The hook's own clock is the shell's count of seconds, and moves with it: set to 500, it reads
# 500 or a little more, with nothing waited for.
tc="$(whole "$( . "$LIB"; SECONDS=500; ps__elapsed )")"
if [ "$tc" -ge 500 ] && [ "$tc" -le 800 ]; then ok; else no "the seconds a hook has spent are read from the shell's own clock: with it set to 500, got [$tc]"; fi

# ---- 5e. a gate whose time limit holds two full runs ----
# Such a gate says how long one run may take (PS_BASE_RUN). The run by short names is then stopped
# while that much is still left, so the run by full names always starts with a full run's time.
# The run by full names is stopped at a full run's time too, where that is less than all that is
# left, so one that hangs is refused in the gate's own words while part of the limit is still to
# come. A row whose answer turns on the seconds spent sets the clock, except the rows on the
# suites' own setting further down, which read the hook's clock and hold a bound in place of a
# number. A row that waits for a stop waits the few seconds the row sets, never a measured time.
rm -f "$T/told"; echo 0 > "$T/clock"; run_hook "$LOCAL" BR_LIMIT=250 BR_RUN=120 BR_TOLD="$T/told" BR_CLOCK="$T/clock" BR_TAKES=short BR_TOOK=118
is "$RC $LOG" "0 ran short,ran full," "a run by short names that took 118 of the 120 seconds one run may take leaves the run by full names to be made, and both allowing allows"
is "$(told short)" "$(( 250 - back - 120 - back ))" "of 250 seconds for two runs of 120, the run by short names is told what is left less what is kept for the other"
is "$(told full)" "$(( 250 - back - 120 - back ))" "and the run by full names is told as much as the run by short names was, which is more than the 120 a run may take, and not the few seconds more that are left"
# What a run is told is where its stop is set (5d), so the number is when a run that hangs is
# refused. After a run by short names that took 85 seconds (set by the row, not measured), all
# that is left would end with the limit, and a full run's time ends well before it.
rm -f "$T/told"; echo 0 > "$T/clock"; run_hook "$LOCAL" BR_LIMIT=250 BR_RUN=120 BR_TOLD="$T/told" BR_CLOCK="$T/clock" BR_TAKES=short BR_TOOK=85
is "$(told full)" "$(( 250 - back - 120 - back ))" "after a run by short names that took 85 seconds, the run by full names is stopped at a full run's time, not at the 162 seconds left"
rm -f "$T/told"; echo 9 > "$T/clock"; run_hook "$LOCAL" BR_LIMIT=250 BR_RUN=120 BR_TOLD="$T/told" BR_CLOCK="$T/clock" BR_TAKES=short BR_TOOK=94
is "$(told short)" "$(( 250 - 9 - back - 120 - back ))" "a gate that took 9 seconds to start has that much less for its run by short names"
is "$(told full)" "$(( 120 + back ))" "and its run by full names still has what was kept for it, a full run's time and what is kept back, which is more than the run by short names had"
# Every gate that keeps time for two, found by the line that says so, with the two numbers read
# from its own file: started 9 seconds late and after a run by short names that took 85, a run by
# full names that hangs has a full run's time and is stopped with what is kept back and 20
# seconds more of the limit still to come (each number set by the row, not measured).
gate_run() { sed -n 's/^PS_BASE_RUN=\([0-9][0-9]*\)$/\1/p' "$1"; }
gate_handed() { sed -n 's/^\([A-Z_]*= \)*ps_base_readings "\$payload" \([0-9][0-9]*\).*$/\2/p' "$1"; }
two_run_gates="$(grep -l '^PS_BASE_RUN=[0-9][0-9]*$' "$DIR"/*.sh 2>/dev/null)"
if [ -n "$two_run_gates" ]; then ok; else no "no gate in $DIR says how long one of its two runs may take (PS_BASE_RUN), so no gate's stop was checked"; fi
while IFS= read -r g; do
  [ -n "$g" ] || continue
  grun="$(gate_run "$g")"; glimit="$(gate_handed "$g")"
  case "$grun:$glimit" in
    *[!0-9:]*|:*|*:) no "${g##*/}: its two numbers could not be read: one run [$grun], handed over [$glimit]"; continue ;;
  esac
  rm -f "$T/told"; echo 9 > "$T/clock"; run_hook "$LOCAL" BR_LIMIT="$glimit" BR_RUN="$grun" BR_TOLD="$T/told" BR_CLOCK="$T/clock" BR_TAKES=short BR_TOOK=94
  tf="$(whole "$(told full)")"
  if [ "$tf" -ge "$grun" ]; then ok; else no "${g##*/}: its run by full names has a full run's time, the $grun seconds one run may take: it was told [$(told full)]"; fi
  if [ "$tf" -ge 1 ] && [ $(( 94 + tf + back + 20 )) -le "$glimit" ]; then ok; else no "${g##*/}: 94 seconds into its $glimit, a run by full names that hangs is stopped with what is kept back and 20 seconds more still to come: it was told [$(told full)], which ends $(( 94 + tf + back )) seconds in"; fi
done <<< "$two_run_gates"
echo 0 > "$T/clock"; run_hook "$LOCAL" BR_LIMIT=9 BR_RUN=1 BR_CLOCK="$T/clock" BR_TAKES=short BR_TOOK=1 BR_SLOW=full
is "$RC $LOG" "2 ran short,ran full," "a run by full names that hangs with more left than a full run's time is stopped at a full run's time, and the push refused"
has "$ERR" "The reading by full names was not judged: it did not finish in the 4 seconds it had and was stopped. The 9 seconds this gate has hold two full runs of 1 each, so send the same push again when the Mac is less busy." "and the refusal says the seconds it had, which are not the 5 that were left, and what the gate has for both"
lacks "$ERR" "seconds left and was stopped" "and does not call the seconds it had the seconds left"
echo 0 > "$T/clock"; run_hook "$LOCAL" BR_BOTH=1 BR_LIMIT=9 BR_RUN=1 BR_CLOCK="$T/clock" BR_TAKES=short BR_TOOK=1 BR_REFUSE=short BR_SLOW=full
is "$RC" 2 "both: a short refusal stands where the run by full names of such a gate was stopped at a full run's time"
has "$ERR" "the reading by full names did not finish in the 4 seconds it had and was stopped, so it was not judged." "both: and the note says the seconds it had, not the seconds left"
run_hook "$LOCAL" BR_LIMIT=14 BR_RUN=4 BR_ELAPSED=1 BR_SLOW=short
is "$RC $LOG" "2 ran short," "a run by short names still going at its share of the limit is stopped there, and the push refused"
has "$ERR" "The reading by short names was not judged: it did not finish in the 3 seconds it had and was stopped." "and the refusal says which reading was not judged, and the seconds it had"
has "$ERR" "The 14 seconds this gate has hold two full runs of 4 each, so send the same push again when the Mac is less busy." "and that two full runs fit in the limit, which is why sending it again can help"
echo 0 > "$T/clock"; run_hook "$LOCAL" BR_LIMIT=14 BR_RUN=4 BR_CLOCK="$T/clock" BR_TAKES=short BR_TOOK=8 BR_SLOW=full
is "$RC $LOG" "2 ran short,ran full," "a run by full names that does not finish in what is left is stopped, and the push refused"
has "$ERR" "The reading by full names was not judged: it did not finish in the 3 seconds left and was stopped, so the two runs did not fit in the 14 seconds this gate has for both." "and the refusal says which reading was not judged and that the two runs did not fit"
lacks "$ERR" "so it was not judged. Send the same push again" "and not in the words of a gate whose runs share a limit that holds one"
echo 0 > "$T/clock"; run_hook "$LOCAL" BR_LIMIT=14 BR_RUN=4 BR_CLOCK="$T/clock" BR_TAKES=short BR_TOOK=12
is "$RC $LOG" "2 ran short," "with the limit spent by the run by short names, the run by full names is not started, and the push refused"
has "$ERR" "The reading by full names was not judged: by the time it could start, 12 of the 14 seconds this gate has for both runs were spent, so the two runs did not fit." "and the refusal says which reading was not judged and how much was spent"
run_hook "$LOCAL" BR_LIMIT=14 BR_RUN=4 BR_ELAPSED=9
is "$RC $LOG" "2 " "with too little left for two runs at the start, neither is started, and the push refused"
has "$ERR" "Neither reading was judged: by the time the first could start, 9 of the 14 seconds this gate has for both runs were spent" "and the refusal says neither was judged"
run_hook "$LOCAL" BR_LIMIT=13 BR_RUN=4
is "$RC $LOG" "2 " "a gate whose limit cannot hold two of the runs it says it keeps time for refuses, and starts neither"
has "$ERR" "This gate says one run may take 4 seconds and has 13 for two" "and the refusal says the two numbers, as a fault in the gate"
run_hook "$LOCAL" BR_LIMIT=250 BR_RUN=two
is "$RC $LOG" "2 " "a gate that names no number of seconds for one run refuses, and starts neither"
# A suite that drives a real gate cannot set that gate's clock from inside it, so the library takes
# the seconds the run by short names took from the suite, under the hooks' test marker alone.
# The suite says 150: with that many counted, less is left than the full run's time the run by
# full names is otherwise told, so the number it is told shows whether they were counted.
rm -f "$T/told"; run_hook "$LOCAL" BR_LIMIT=250 BR_RUN=120 BR_TOLD="$T/told" HOOK_TESTS_RUNNING=1 PS_BASE_FIRST_TOOK=150
tf="$(whole "$(told full)")"
if [ "$tf" -ge 28 ] && [ "$tf" -le "$(( 250 - 150 - back ))" ]; then ok; else no "under the test marker, the seconds a suite says the run by short names took are counted: of 250 with 150 taken, the run by full names was told [$(told full)]"; fi
rm -f "$T/told"; run_hook "$LOCAL" BR_LIMIT=250 BR_RUN=120 BR_TOLD="$T/told" HOOK_TESTS_RUNNING= PS_BASE_FIRST_TOOK=150
tf="$(whole "$(told full)")"
if [ "$tf" -gt "$(( 250 - 150 - back ))" ]; then ok; else no "without the test marker the same setting moves no clock: the run by full names was told [$(told full)]"; fi

# The gates with a long wait of their own keep time for both runs. For each, read from the
# gate and from its registration, never written here twice: the registered limit is the number the
# gate hands over, it holds two runs and what the library keeps back for each, and one run is the
# gate's own budget for a single judgement and the seconds it keeps past that to say what it found.
two_run_fault() {  # <gate file> <sed program printing its own budget> <seconds kept past it>  ->  why, or nothing
  local name="${1##*/}" run inner handed declared
  run="$(gate_run "$1")"
  inner="$(sed -n "$2" "$1")"
  handed="$(gate_handed "$1")"
  declared="$(jq -r --arg n "/$name" '[.hooks[][].hooks[]? | select((.command // "") | endswith($n)) | (.timeout // "none") | tostring] | unique | join(" ")' "$REG" 2>/dev/null)"
  case "$run:$inner:$handed:$declared" in
    *[!0-9:]*|:*|*::*|*:) printf 'its numbers could not all be read: one run [%s], its own budget [%s], handed over [%s], registered [%s]' "$run" "$inner" "$handed" "$declared"; return 0 ;;
  esac
  [ "$handed" -eq "$declared" ] || { printf 'it is registered with %s seconds and hands over %s' "$declared" "$handed"; return 0; }
  [ "$declared" -ge $(( 2 * run + 2 * back )) ] || { printf 'its registered %s seconds do not hold two runs of %s and the %s kept back for each' "$declared" "$run" "$back"; return 0; }
  [ $(( run - inner )) -ge "$3" ] || { printf 'one run of %s seconds does not hold its own budget of %s and the %s it keeps to say what it found' "$run" "$inner" "$3"; return 0; }
  return 0
}
REG=""
# shellcheck source=/dev/null
. "$DIR/lib/settings-file.sh" 2>/dev/null && REG="$(hook_settings_file "$DIR/..")"
if ! command -v jq >/dev/null 2>&1; then
  echo "SUITE-PART-UNMEASURED the gates' limits against their registration: jq is not on PATH to read the registration with"
elif [ -z "$REG" ]; then
  echo "SUITE-PART-UNMEASURED the gates' limits against their registration: no settings.hooks.json or settings.json in $DIR/.. to read"
else
  is "$(two_run_fault "$DIR/require-tests-before-push.sh" 's/^TESTS_DEADLINE=\([0-9][0-9]*\)$/\1/p' 10)" "" "the tests gate is registered with time for two full runs"
  is "$(two_run_fault "$DIR/simplify-before-push.sh" 's/^JUDGE_TIMEOUT=\([0-9][0-9]*\)[[:space:]].*$/\1/p' 30)" "" "the simplify gate is registered with time for two full runs"
  is "$(two_run_fault "$DIR/scanners-before-push.sh" 's/^_sc_stop_cap=\([0-9][0-9]*\)$/\1/p' 20)" "" "the scanners gate is registered with time for two full runs"
  is "$(two_run_fault "$DIR/pr-review-push-gate.sh" 's/^WAIT="\${PR_REVIEW_PUSH_WAIT_SECONDS:-\([0-9][0-9]*\)}"$/\1/p' 50)" "" "the lessons review gate is registered with time for two full runs"
  # The check itself, on a gate that gets each part wrong.
  mkdir -p "$T/two/hooks"
  printf '%s\n' '{"hooks": {"PreToolUse": [{"matcher": "Bash", "hooks": [{"type": "command", "command": "__CLAUDE_HOME__/hooks/gate.sh", "timeout": 250}]}]}}' > "$T/two/settings.json"
  two_gate() { printf '%s\n' "OWN=$1" "PS_BASE_RUN=$2" "ps_base_readings \"\$payload\" $3" > "$T/two/hooks/gate.sh"; REG="$T/two/settings.json" two_run_fault "$T/two/hooks/gate.sh" 's/^OWN=\([0-9][0-9]*\)$/\1/p' 10; }
  is "$(two_gate 110 120 250)" "" "the check passes a gate whose registered limit holds two runs, each its own budget and what it keeps past it"
  has "$(two_gate 110 120 120)" "is registered with 250 seconds and hands over 120" "the check fails a gate that hands over another number than its registration"
  has "$(two_gate 110 123 250)" "do not hold two runs of 123" "the check fails a gate whose registered limit does not hold two of its runs"
  has "$(two_gate 115 120 250)" "does not hold its own budget of 115 and the 10" "the check fails a gate whose run does not hold its own budget and what it keeps past it"
  printf '%s\n' 'OWN=110' 'ps_base_readings "$payload" 250' > "$T/two/hooks/gate.sh"
  has "$(REG="$T/two/settings.json" two_run_fault "$T/two/hooks/gate.sh" 's/^OWN=\([0-9][0-9]*\)$/\1/p' 10)" "could not all be read" "the check fails a gate that does not say how long one run may take"
fi

# ---- 5f. a hook that only advises ----
# A hook says in the call itself that it only advises: the word advice after the directory. Where
# a reading cannot be made it then refuses nothing. It ends with exit 0 and one line saying what it
# could not read and that the push is not held by it. A hook that does not say so is a gate, and
# refuses as before.
run_hook "$LOCAL" BR_ADVICE=1
is "$RC $LOG $OUT" "0 ran short,ran full, out full" "a hook that only advises is run under each reading like any other"
is "$ERR" "" "and says nothing more where both runs were made"
advice_end() {  # <the state, as a name>, judging RC, OUT and ERR of a run in which a reading could not be made
  is "$RC" 0 "$1: a hook that only advises does not refuse the push"
  has "$ERR" "gives no advice on this push" "$1: it says its advice was not given"
  has "$ERR" "the push is not held by it" "$1: and that the push is not held by it"
  lacks "$ERR" "BLOCKED" "$1: in no word of a refusal"
  lacks "$ERR" "again when the Mac is less busy" "$1: and it does not ask for the push again"
  lacks "$ERR" " gate" "$1: nor call itself a gate"
  is "$OUT" "$ERR" "$1: the line is on standard output too, where Claude Code hears a hook that exits 0"
}
run_hook "$LOCAL" BR_ADVICE=1 BR_LIMIT=6 BR_ELAPSED=5
advice_end "the limit spent before a reading could start"
is "$LOG" "" "the limit spent before a reading could start: neither reading is started"
has "$ERR" "By the time the reading by short names could start, 5 of the 6 seconds this hook has were spent" "the limit spent before a reading could start: the line says how much of the limit was spent"
run_hook "$LOCAL" BR_ADVICE=1 BR_LIMIT=6 BR_ELAPSED=1 BR_SLOW=short
advice_end "the run by short names stopped"
has "$ERR" "was stopped, so it was not judged" "the run by short names stopped: the line says it was stopped"
lacks "$LOG" "never stopped" "the run by short names stopped: the run was ended by the stop, not by itself"
run_hook "$LOCAL" BR_ADVICE=1 BR_LIMIT=8 BR_ELAPSED=1 BR_SLOW=full
advice_end "the run by full names stopped"
has "$ERR" "was stopped, so it was not judged" "the run by full names stopped: the line says it was stopped"
run_hook "$LOCAL" BR_ADVICE=1 TMPDIR="$T/no-such-folder"
advice_end "no working folder"
has "$ERR" "No working folder could be made under $T/no-such-folder" "no working folder: the line says where none could be made"
run_hook "$LOCAL" BR_ADVICE=1 BR_LIMIT=abc
advice_end "no time limit said"
has "$ERR" "This hook did not say how long it may take" "no time limit said: the line says that is what is missing"
echo 0 > "$T/clock"; run_hook "$LOCAL" BR_ADVICE=1 BR_LIMIT=250 BR_RUN=120 BR_CLOCK="$T/clock" BR_TAKES=short BR_TOOK=248
advice_end "a limit for two full runs spent by the first"
has "$ERR" "The 250 seconds this hook has hold two full runs of 120 each. " "a limit for two full runs spent by the first: the line says what the limit holds, and stops there"
run_hook "$LOCAL" BR_ADVICE=1 BR_NOTICE=1 TMPDIR="$T/no-such-folder"
is "$RC" 0 "a hook that loaded lib/hook-notice.sh and only advises does not refuse either"
has "$OUT" '"systemMessage"' "and its line is the notice Claude Code shows"
has "$OUT" "gives no advice on this push" "holding the same words"
lacks "$OUT" "permissionDecision" "and no decision about the push"
# A gate is whoever does not say advice in the call. The same states refuse (section 5), and so
# does this one. The word is believed from the call alone, never from the environment.
run_hook "$LOCAL" TMPDIR="$T/no-such-folder"
is "$RC $LOG" "2 " "a hook that does not say it only advises is a gate: with nowhere to make its working folder it refuses"
has "$ERR" "BLOCKED" "and says so as a refusal"
has "$ERR" "No working folder could be made under $T/no-such-folder" "naming where none could be made"
run_hook "$LOCAL" PS__BASE_ADVICE=1 TMPDIR="$T/no-such-folder"
is "$RC" 2 "advice named in the environment and not in the call is not believed: the gate refuses"
run_hook "$LOCAL" PS__BASE_ADVICE=1 BR_LIMIT=6 BR_ELAPSED=5
is "$RC" 2 "nor is it believed where the limit was spent before a reading could start"
# A hook that runs after the command reads once, so it reaches none of these ends.
run_hook "$LOCAL" BR_AFTER=1 TMPDIR="$T/no-such-folder"
is "$RC $LOG $OUT" "0 ran one, out one" "a hook that runs after the command needs no working folder, and goes on by itself without one"
run_hook "$LOCAL" BR_AFTER=1 BR_LIMIT=abc
is "$RC $LOG $OUT" "0 ran one, out one" "nor does it share out a time limit"

# The hooks themselves, each handed a push from the checkout whose upstream is a local branch.
real_hook() {  # <hook file name> <work> [VAR=value ...]  ->  RC, OUT, ERR
  local h="$1" w="$2"; shift 2
  mkdir -p "$T/real-tmp" "$T/real-home"
  OUT="$(printf '{"hook_event_name":"PreToolUse","tool_name":"Bash","cwd":"%s","tool_input":{"command":"git push"}}' "$w" \
    | env -u CLAUDE_DETACHED_RUN HOME="$T/real-home" LESSONS_FILE="$DIR/../LESSONS.md" TMPDIR="$T/real-tmp" "$@" bash "$DIR/$h" 2> "$T/err")"; RC=$?
  ERR="$(cat "$T/err")"
}
real_advice_end() {  # <the state, as a name>, judging RC, OUT and ERR of the lessons advisory
  is "$RC" 0 "the lessons advisory, $1: the push is not refused"
  has "$OUT" '"systemMessage"' "the lessons advisory, $1: it ends on a notice"
  has "$OUT" "gives no advice on this push" "the lessons advisory, $1: the notice says its advice was not given"
  has "$OUT" "the push is not held by it" "the lessons advisory, $1: and that the push is not held by it"
  lacks "$OUT$ERR" "BLOCKED" "the lessons advisory, $1: in no word of a refusal"
  lacks "$OUT" "permissionDecision" "the lessons advisory, $1: and with no decision about the push"
}
real_hook lessons-advisory.sh "$LOCAL"
is "$RC" 0 "the lessons advisory, both readings made: it ends as it does on any push"
lacks "$OUT$ERR" "gives no advice" "the lessons advisory, both readings made: and does not say its advice was not given"
real_hook lessons-advisory.sh "$LOCAL" TMPDIR="$T/no-such-folder"
real_advice_end "with nowhere to make its working folder"
has "$OUT" "No working folder could be made" "the lessons advisory, with nowhere to make its working folder: the notice says so"
# The suites' own setting moves the clock on after the run by short names, past the hook's limit.
real_hook lessons-advisory.sh "$LOCAL" HOOK_TESTS_RUNNING=1 PS_BASE_FIRST_TOOK=40
real_advice_end "with its limit spent before the run by full names"
has "$OUT" "By the time the reading by full names could start" "the lessons advisory, with its limit spent before the run by full names: the notice says so"
# A git that stands still while the run by full names is being made, so that run never ends by
# itself. With 22 of the hook's seconds said to be spent, its stop is a few seconds off. On a
# machine slow enough to spend those first, the run is never started, which ends the same way.
mkdir -p "$T/shim"
printf '%s\n' '#!/bin/bash' 'n=0' \
  "while compgen -G '$T/real-tmp/ps-base-readings.*/out.full' >/dev/null && [ \"\$n\" -lt 600 ]; do sleep 0.1; n=\$((n + 1)); done" \
  '[ "$n" -eq 0 ] || exit 1' "exec '$(command -v git)' \"\$@\"" > "$T/shim/git"
chmod +x "$T/shim/git"
real_hook lessons-advisory.sh "$LOCAL" HOOK_TESTS_RUNNING=1 PS_BASE_FIRST_TOOK=22 PATH="$T/shim:$PATH"
real_advice_end "with a run by full names that does not end"
case "$OUT" in
  *"was stopped, so it was not judged"*|*"By the time the reading by full names could start"*) ok ;;
  *) no "the lessons advisory, with a run by full names that does not end: the notice says neither that the run was stopped nor that it could not start: [${OUT:0:600}]" ;;
esac

# Every other hook that reads the base of a push before the command is a gate, found by its call and
# never listed here. Each still refuses where the two readings have nowhere to be made.
gates_found=0
for f in "$DIR"/*.sh; do
  case "${f##*/}" in test-*) continue ;; esac
  [ "$(scan_hook "$f")" = reads ] || continue
  said="$(grep -E '^([A-Z_]+= )*ps_base_readings "\$payload" [0-9]+( after| \. advice)[[:space:]]*$' "$f")"
  [ -z "$said" ] || continue
  gates_found=$((gates_found+1))
  real_hook "${f##*/}" "$LOCAL" TMPDIR="$T/no-such-folder"
  is "$RC" 2 "${f##*/}, which does not say it only advises, refuses a push whose two readings have nowhere to be made"
  has "$ERR" "BLOCKED: ${f##*/}: this checkout gives the base of this push two readings" "${f##*/}: and the refusal is the one for two readings that could not be made"
  has "$ERR" "No working folder could be made" "${f##*/}: naming what could not be made"
done
if [ "$gates_found" -ge 8 ]; then ok; else no "only $gates_found gates were found to hand a push with nowhere to make a working folder, fewer than the 8 there must be"; fi

# Which hook only advises is said twice, and the two must agree: by the hook, in its call, and by
# its registration, where a hook that never refuses carries no onFailure block (Claude Code would
# turn its slow or failed run into a refused call). A gate that said advice would let a push
# through unjudged, and a hook registered as never refusing that did not would refuse over advice.
registered_as() {  # <hook file name>  ->  block | open | mixed | none, over its registrations before a command
  jq -r --arg n "/$1" '[.hooks.PreToolUse[]?.hooks[]? | select(((.command // "") | split(" ")[0]) | endswith($n)) | (.onFailure // "-")]
    | if length == 0 then "none" elif all(. == "block") then "block" elif all(. != "block") then "open" else "mixed" end' "$REG" 2>/dev/null
}
advice_fault() {  # <hook file>  ->  why its call and its registration disagree, or nothing
  local name="${1##*/}" reg said
  grep -E '^([A-Z_]+= )*ps_base_readings "\$payload" [0-9]+' "$1" > "$T/call" || return 0
  said="$(grep -E ' after[[:space:]]*$' "$T/call")"
  [ -z "$said" ] || return 0
  said="$(grep -E ' \. advice[[:space:]]*$' "$T/call")"
  reg="$(registered_as "$name")"
  if [ -n "$said" ] && [ "$reg" != open ]; then printf 'it says it only advises, and its registration before a command reads %s where a hook that never refuses carries no onFailure block' "${reg:-nothing}"
  elif [ -z "$said" ] && [ "$reg" = open ]; then printf 'it is registered with no onFailure block, as a hook that never refuses, and does not say advice to ps_base_readings, so a reading that cannot be made refuses the push'
  fi
}
if ! command -v jq >/dev/null 2>&1; then
  echo "SUITE-PART-UNMEASURED which hooks only advise against their registration: jq is not on PATH to read the registration with"
elif [ -z "$REG" ]; then
  echo "SUITE-PART-UNMEASURED which hooks only advise against their registration: no settings.hooks.json or settings.json in $DIR/.. to read"
else
  for f in "$DIR"/*.sh; do
    case "${f##*/}" in test-*) continue ;; esac
    [ "$(scan_hook "$f")" = reads ] || continue
    is "$(advice_fault "$f")" "" "${f##*/}: what its call says of advice agrees with its registration"
  done
  mkdir -p "$T/adv/hooks"
  printf '%s\n' '{"hooks": {"PreToolUse": [{"matcher": "Bash", "hooks": [{"type": "command", "command": "__CLAUDE_HOME__/hooks/gate.sh", "onFailure": "block"}, {"type": "command", "command": "__CLAUDE_HOME__/hooks/tip.sh"}]}]}}' > "$T/adv/settings.json"
  adv_case() { printf '%s\n' "$2" > "$T/adv/hooks/$1"; REG="$T/adv/settings.json" advice_fault "$T/adv/hooks/$1"; }
  is "$(adv_case gate.sh 'ps_base_readings "$payload" 30')" "" "the check passes a gate that does not say advice"
  is "$(adv_case tip.sh 'ps_base_readings "$payload" 30 . advice')" "" "the check passes a hook registered as never refusing that says advice"
  has "$(adv_case gate.sh 'ps_base_readings "$payload" 30 . advice')" "its registration before a command reads block" "the check fails a gate that says advice"
  has "$(adv_case tip.sh 'ps_base_readings "$payload" 30')" "does not say advice" "the check fails a hook registered as never refusing that does not say advice"
  has "$(adv_case other.sh 'ps_base_readings "$payload" 30 . advice')" "its registration before a command reads none" "the check fails a hook that says advice and is not registered before a command"
  is "$(adv_case other.sh 'ps_base_readings "$payload" 15 after')" "" "the check passes over a hook that runs after the command"
fi

# ---- 6. what a refusal says ----
run_hook "$LOCAL" BR_REFUSE=short
has "$ERR" "the local branch sbf-local" "local-upstream: the refusal names the local branch the upstream is"
lacks "$ERR" "set-head" "local-upstream: it names no repair for origin/HEAD, which is not what differs"
run_hook "$T/agree-default-tag/work" BR_REFUSE=short
has "$ERR" "git tag -d origin/main" "default-tag: the refusal names the tag and how to take it out of the way"
lacks "$ERR" "set-head" "default-tag: it does not name git remote set-head, which changes nothing there"
lacks "$ERR" "git branch -m" "default-tag: it names no local branch, since none is in the way"
run_hook "$T/agree-default-branch/work" BR_REFUSE=short
has "$ERR" "git branch -m origin/main" "default-branch: the refusal names the local branch and how to rename it"
lacks "$ERR" "git tag -d" "default-branch: it names no tag, since none is in the way"
for state in $SBF_DEFAULT_LOST; do
  W="$(sbf_held_repo "$T/lost-$state" src/held.ts $'// a held line\n')"
  if sbf_default_lost "$W" "$state"; then ok; else no "default lost, $state: the fixture does not hold"; fi
  run_hook "$W" BR_REFUSE=short
  is "$RC" 2 "default lost, $state: the two readings differ and the refusal stands"
  has "$ERR" "git remote set-head origin --auto" "default lost, $state: the refusal names the command that gives origin/HEAD back"
  lacks "$ERR" "git tag -d" "default lost, $state: it names no tag, since none is in the way"
  lacks "$ERR" "git branch -m" "default lost, $state: it names no local branch, since none is in the way"
done
run_hook "$T/agree-no-base/work" BR_REFUSE=full
has "$ERR" "holds nothing of the remote" "no-base: the refusal says there is nothing of the remote to compare against"
# The upstream was deleted on the remote and pruned here. git then hands back the question it was
# asked in place of the upstream's short name, which is no name to show a person.
W="$(sbf_held_repo "$T/upstream-gone" src/held.ts $'// a held line\n')"
sbf__git "$W" update-ref -d refs/remotes/origin/feat >/dev/null 2>&1
if [ "$(git -C "$W" config --get branch.feat.merge)" = refs/heads/feat ] && ! git -C "$W" rev-parse --verify --quiet refs/remotes/origin/feat >/dev/null 2>&1; then ok
else no "upstream gone: the fixture does not hold"; fi
run_hook "$W" BR_REFUSE=short
is "$RC" 2 "upstream gone: the two readings differ and the refusal stands"
has "$ERR" "This branch's upstream, feat on origin, names no commit in this checkout" "upstream gone: the refusal names the branch that is gone"
lacks "$ERR" "@{u}" "upstream gone: it does not show the question git was asked as if it were a name"

# ---- 7. the commit message check, where the upstream is a local branch ----
# The fixture's branch has one commit origin/feat holds and one nothing on the remote holds. With a
# scanner that finds a work name in whatever it is handed, the count of judged commits the remote
# already holds is what the refusal's "has been pushed" sentence is written from.
printf '%s\n' 'import sys' 'print("a work name in a commit message")' 'sys.exit(1)' > "$T/hits.py"
wnm() {  # <work> <reading>  ->  "<status> <WNM_HELD>|<WNM_JUDGED>"
  ( cd "$1" && . "$LIB" && . "$DIR/lib/work-names-messages.sh" && PS__BASE_READING="$2" && WNM_SCANNER="$T/hits.py" \
    && { wnm_push_messages "git push"; printf '%s %s|%s' "$?" "$WNM_HELD" "$WNM_JUDGED"; } )
}
got="$(wnm "$LOCAL" full)"
is "${got%%|*}" "1 1" "local-upstream, by full names: both commits are judged, and the one origin/feat holds is counted as held"
has "$got" "the branch's upstream is the local branch sbf-local" "local-upstream, by full names: the phrase says the upstream is a local branch"
lacks "$got" "has no upstream yet" "local-upstream, by full names: it does not say the branch has no upstream"
got="$(wnm "$LOCAL" short)"
is "${got%%|*}" "0 " "local-upstream, by short names: nothing is judged, as before, which is why the full reading is run too"
got="$(wnm "$CONTROL" full)"
is "${got%%|*}" "1 0" "control: the one commit judged has been pushed nowhere"
is "$(wnm "$CONTROL" short)" "$got" "control: both readings judge the same commits and say the same"
# An upstream that is a local branch level with the remote's own: the local branch holds exactly
# what the remote has, so the phrase may say only that it tells nothing of the remote.
W="$(sbf_held_repo "$T/level" src/held.ts $'// a held line\n')"
{
  sbf__git "$W" checkout -q -b tracked --track main
  printf 'Tracked notes.\n' > "$W/tracked.txt"
  sbf__git "$W" add tracked.txt
  sbf__git "$W" commit -qm tracked
} >/dev/null 2>&1
is "$(git -C "$W" rev-parse --symbolic-full-name '@{u}' 2>/dev/null) $(git -C "$W" rev-parse refs/heads/main)" "refs/heads/main $(git -C "$W" rev-parse refs/remotes/origin/main)" \
  "level upstream: the fixture holds, the upstream is the local main and it is level with the remote's"
got="$(wnm "$W" full)"
has "$got" "(the branch's upstream is the local branch main, which says nothing of what the remote holds)" "level upstream: the phrase says the local upstream tells nothing of the remote"
lacks "$got" "holds nothing the remote has" "level upstream: it does not say the local branch holds nothing the remote has, which is false there"

# ---- 8. questions answered outside the two runs ----
# A hook that makes no second run of itself, and a gate before it makes them, still ask where the
# remote's default branch is. Such a run is neither reading, and the library asks both for it: a yes
# that means less is reviewed needs both readings to say yes, and a yes that refuses needs one.
on_default() {  # <work> [reading]  ->  yes | no
  if ( . "$LIB" && PS__BASE_READING="${2-}" && ps_on_default_branch "$1" ); then printf yes; else printf no; fi
}
W="$(sbf_held_repo "$T/q-one" src/held.ts $'// a held line\n')"
is "$(on_default "$W")" no "a checkout with one reading, on a branch that is not the default: no"
sbf__git "$W" checkout -q main >/dev/null 2>&1
is "$(on_default "$W")" yes "the same checkout on the remote's default branch: yes"
# origin/HEAD names a branch that is gone: by full names the default branch is main, and by short
# names it is the one origin/HEAD still names.
W="$T/lost-gone/work"
sbf__git "$W" checkout -q main >/dev/null 2>&1
is "$(on_default "$W" full) $(on_default "$W" short)" "yes no" "default lost, on main: the fixture holds, yes by full names and no by short names"
is "$(on_default "$W")" no "on the default branch by full names alone is not on it"
sbf__git "$W" checkout -q -b gone >/dev/null 2>&1
is "$(on_default "$W" full) $(on_default "$W" short)" "no yes" "default lost, on the branch origin/HEAD names: the fixture holds, no by full names and yes by short names"
is "$(on_default "$W")" no "on the default branch by short names alone is not on it either"

# The push notice hook makes no second run, and refuses a command that concludes a merge of the
# default branch and pushes. Here the branch being merged is the default branch by short names
# alone, through a tag of that name.
notice() {  # <command> <directory>  ->  NRC, NERR
  NERR="$(printf '{"tool_name":"Bash","hook_event_name":"PreToolUse","tool_input":{"command":"%s"},"cwd":"%s"}' "$1" "$2" | bash "$DIR/push-scope-notice.sh" 2>&1 >/dev/null)"; NRC=$?
}
for way in tag none; do
  W="$(sbf_held_repo "$T/pend-$way" src/held.ts $'// a held line\n')"
  {
    sbf__git "$W" checkout -q -b side refs/remotes/origin/main
    printf 'side\n' > "$W/side.txt"
    sbf__git "$W" add side.txt
    sbf__git "$W" commit -qm side
    sbf__git "$W" checkout -q feat
    sbf__git "$W" merge -q --no-commit --no-ff side
    [ "$way" = none ] || sbf__git "$W" tag origin/main side
  } >/dev/null 2>&1
  if [ -f "$W/.git/MERGE_HEAD" ]; then ok; else no "pending merge, $way: the fixture holds no merge in progress"; fi
  notice "git commit --no-edit && git push" "$W"
  if [ "$way" = tag ]; then
    is "$NRC" 2 "a merge in progress of what only the short name calls the default branch, concluded and pushed in one command, is refused"
    has "$NERR" "merge of origin/main" "and the refusal names the default branch the merge brings in"
  else
    is "$NRC" 0 "the same merge with no name in the way is a merge of another branch, and is let through"
  fi
done
# The other way about: the merge brings in the remote's default branch as it now stands, and a tag
# or a local branch of its name sits on the first commit, so by short names the default branch is
# already in HEAD and only the reading by full names calls this a merge of it.
for way in tag branch; do
  W="$(sbf_held_repo "$T/pend-full-$way" src/held.ts $'// a held line\n')"
  {
    sbf__git "$W" checkout -q -b ahead refs/remotes/origin/main
    printf 'ahead\n' > "$W/ahead.txt"
    sbf__git "$W" add ahead.txt
    sbf__git "$W" commit -qm ahead
    sbf__git "$W" push -q origin ahead:main
    sbf__git "$W" checkout -q feat
    sbf__git "$W" merge -q --no-commit --no-ff refs/remotes/origin/main
    sbf__git "$W" "$way" origin/main "$(git -C "$W" rev-list --max-parents=0 HEAD)"
  } >/dev/null 2>&1
  if [ -f "$W/.git/MERGE_HEAD" ]; then ok; else no "pending merge by full names, $way: the fixture holds no merge in progress"; fi
  ns=tags; [ "$way" = branch ] && ns=heads
  is "$(under "$W" short ps__default_ref) $(git -C "$W" rev-parse --verify --quiet refs/remotes/origin/main 2>/dev/null)" \
    "refs/$ns/origin/main $(cat "$W/.git/MERGE_HEAD" 2>/dev/null)" \
    "pending merge by full names, $way: the fixture holds, the short name is the $way and the merge brings in the remote's default branch"
  notice "git commit --no-edit && git push" "$W"
  is "$NRC" 2 "a merge in progress of the remote's default branch, with a $way of its name on the first commit, concluded and pushed in one command, is refused where only the reading by full names calls it a merge of the default branch"
  has "$NERR" "merge of origin/main" "pending merge by full names, $way: the refusal names the default branch the merge brings in"
done

# The same hook refuses a push of this worktree's commits onto a branch another worktree holds,
# unless that branch has work of its own, which is asked of the default branch. The other branch
# stands one commit past the remote's default branch, and a name in the way sits past it again.
for way in default-tag default-branch control; do
  W="$(sbf_held_repo "$T/held-$way" src/held.ts $'// a held line\n')"
  if sbf_apply "$W" "$way"; then ok; else no "held, $way: the fixture does not hold"; fi
  sbf__git "$W" worktree add -q "$T/held-$way/wt" -b other HEAD~1 >/dev/null 2>&1
  is "$(git -C "$T/held-$way/wt" symbolic-ref --quiet --short HEAD 2>/dev/null)" other "held, $way: another worktree has the branch other checked out"
  notice "git push origin HEAD:other" "$W"
  if [ "$way" = control ]; then
    is "$NRC" 0 "held, control: the other branch has a commit of its own under the one reading there is, and the push that builds on it is let through"
  else
    is "$NRC" 2 "held, $way: by short names the other branch has no commit of its own, so the push onto it is refused though by full names it has one"
    has "$NERR" "checked out in another worktree" "held, $way: and the refusal says another worktree holds the branch"
  fi
done
# The other way about: the other branch stands on the remote's default branch, with nothing of its
# own, and by short names the default branch is a commit that shares no history with it.
W="$(sbf_held_repo "$T/held-full" src/held.ts $'// a held line\n')"
sbf__git "$W" worktree add -q "$T/held-full/wt" -b other refs/remotes/origin/main >/dev/null 2>&1
notice "git push origin HEAD:other" "$W"
is "$NRC" 2 "held, nothing of its own: with one reading the push onto the other branch is refused"
apart="$(sbf__git "$W" commit-tree -m apart "$(git -C "$W" hash-object -t tree /dev/null)" 2>/dev/null)"
sbf__git "$W" tag origin/main "$apart" >/dev/null 2>&1
is "$(under "$W" short ps__default_ref)" refs/tags/origin/main "held, nothing of its own: by short names the default branch is now the tag"
notice "git push origin HEAD:other" "$W"
is "$NRC" 2 "held, nothing of its own: it is still refused where only the reading by full names says so"

echo "SUITE-RESULT passed=$pass failed=$fail"
[ "$fail" -eq 0 ]
