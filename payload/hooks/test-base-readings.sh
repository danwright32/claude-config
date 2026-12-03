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
# What a gate stopped for time says the person does next, which no other refusal says.
NOT_THE_PUSH="Nothing in the push needs to change for this"
SEND_AGAIN="Send the same push again once the Mac is less busy."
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

# A full name that no reference carries names nothing, whatever git answers it with. Asked about
# refs/remotes/origin/gone where nothing is named that, git answers with any reference whose own
# name ends in it: a branch, a tag, a reference under refs, or one under refs/remotes
# (sbf_full_named puts each on HEAD). So neither reading may take git's answer for the name.
names_nothing() {  # <work> <name> <row>
  if git -C "$1" rev-parse --verify --quiet "$2" >/dev/null 2>&1; then no "$3: git resolves [$2] to $(git -C "$1" rev-parse --symbolic-full-name "$2" 2>/dev/null)"; else ok; fi
}
EMPTY_TREE="$(git hash-object -t tree /dev/null)"
for kind in $SBF_FULL_NAMED; do
  # origin/HEAD points at a name nothing carries, and the remote's main is still there.
  W="$(sbf_held_repo "$T/named-lost-$kind" src/held.ts $'// a held line\n')"
  if sbf_default_lost "$W" gone && sbf_full_named "$W" "$kind" refs/remotes/origin/gone; then ok
  else no "full name, $kind, default lost: the fixture does not hold"; fi
  is "$(under "$W" full ps__default_ref)" refs/remotes/origin/main "full name, $kind, default lost: by full names the default branch is the remote's main, since nothing is named what origin/HEAD points at"
  got="$(under "$W" short ps__default_ref)"
  is "$(under "$W" short ps_ref_label "$got")" origin/gone "full name, $kind, default lost: by short names the default branch is still called origin/gone"
  names_nothing "$W" "$got" "full name, $kind, default lost: by short names the default branch names nothing, as origin/gone names nothing"
  if agree "$W"; then no "full name, $kind, default lost: the two readings are taken for one"; else ok; fi
done
for kind in $SBF_FULL_NAMED_LOCAL; do
  # No remote tracking reference at all, and the full name of the remote's main is asked about.
  W="$(sbf_held_repo "$T/named-none-$kind" src/held.ts $'// a held line\n')"
  if sbf_apply "$W" no-remote-names && sbf_full_named "$W" "$kind" refs/remotes/origin/main; then ok
  else no "full name, $kind, nothing of the remote: the fixture does not hold"; fi
  is "$(under "$W" full ps__default_ref)" "" "full name, $kind, nothing of the remote: by full names there is no default branch"
  is "$(under "$W" full ps_base_ref)" refs/heads/main "full name, $kind, nothing of the remote: the base is the local main"
  is "$(under "$W" full ps_merge_base refs/heads/main)" "$EMPTY_TREE" "full name, $kind, nothing of the remote: the push starts at the empty tree"
  # No local main or master either, and the full name of the local main is asked about.
  W="$(sbf_held_repo "$T/named-nobase-$kind" src/held.ts $'// a held line\n')"
  if sbf_apply "$W" no-base && sbf_full_named "$W" "$kind" refs/heads/main; then ok
  else no "full name, $kind, no base: the fixture does not hold"; fi
  is "$(under "$W" full ps_base_ref)" "" "full name, $kind, no base: by full names there is no base, since nothing is named refs/heads/main"
  is "$(under "$W" full ps_merge_base "")" "$EMPTY_TREE" "full name, $kind, no base: the push starts at the empty tree"
done
# The same asked of another remote's name, and of the upstream's own.
W="$(sbf_held_repo "$T/named-fork" src/held.ts $'// a held line\n')"
sbf__git "$W" symbolic-ref refs/remotes/origin/HEAD refs/remotes/fork/gone >/dev/null 2>&1
if sbf_full_named "$W" branch refs/remotes/fork/gone; then ok; else no "full name, another remote: the fixture does not hold"; fi
is "$(under "$W" full ps__default_ref)" refs/remotes/origin/main "full name, another remote: an origin/HEAD pointed at another remote's name nothing carries is passed over"
names_nothing "$W" "$(under "$W" short ps__default_ref)" "full name, another remote: by short names the default branch names nothing"
W="$(sbf_held_repo "$T/named-upstream" src/held.ts $'// a held line\n')"
sbf__git "$W" update-ref -d refs/remotes/origin/feat >/dev/null 2>&1
if sbf_full_named "$W" branch refs/remotes/origin/feat; then ok; else no "full name, the upstream: the fixture does not hold"; fi
is "$(under "$W" full ps_base_ref)" refs/remotes/origin/main "full name, the upstream: an upstream nothing carries is not the base, and the remote's main is"
names_nothing "$W" "$(under "$W" short ps_base_ref)" "full name, the upstream: by short names the base names nothing"
# A short name that does resolve is named as the reference that carries it, never as a spelling
# that only another reference's name ends in: the branch refs/tags/origin/main is no tag.
W="$(sbf_held_repo "$T/named-carried" src/held.ts $'// a held line\n')"
sbf__git "$W" update-ref refs/heads/refs/tags/origin/main refs/remotes/origin/main >/dev/null 2>&1
if [ "$(git -C "$W" rev-parse --verify --quiet refs/tags/origin/main 2>/dev/null)" = "$(git -C "$W" rev-parse --verify --quiet refs/remotes/origin/main 2>/dev/null)" ] \
   && ! git -C "$W" show-ref --verify --quiet refs/tags/origin/main 2>/dev/null; then ok
else no "full name, a short name that resolves: the fixture does not hold"; fi
is "$(under "$W" short ps__default_ref)" refs/remotes/origin/main "full name, a short name that resolves: by short names the default branch is the reference that carries origin/main"
if agree "$W"; then ok; else no "full name, a short name that resolves: a checkout with one reading is given two"; fi

# ---- 4. which reading a run is ----
W="$T/agree-control/work"
# Small scripts, written out so that every command this suite runs stands in a file: ask.sh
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
payload="$(cat)"
cd "$BR_REPO" || exit 9
[ -z "${BR_BOTH-}" ] || PS_BASE_BOTH=1
# One run of this stand in may take 12 seconds and it is registered with 60 (numbers this suite
# sets, not measured), unless a row says other numbers. BR_NORUN is a hook that does not say how
# long one run may take.
[ -n "${BR_NORUN-}" ] || PS_BASE_RUN="${BR_RUN-12}"
# A hook that loaded lib/hook-notice.sh says a notice through it, and one that did not says it plain.
[ -z "${BR_NOTICE-}" ] || . "${BR_LIB%/*}/hook-notice.sh" || exit 9
# A stand in for when the hook started, as ps says it: one answer, then another, which is how the
# hook's id reads once it has passed to a later process.
[ -z "${BR_REBORN-}" ] || ps__born() { if [ -e "$BR_LOG.born" ]; then echo later; else : > "$BR_LOG.born"; echo first; fi; }
if [ -n "${BR_NODIR-}" ]; then ps_base_readings "$payload" "${BR_LIMIT-60}" ""
elif [ -n "${BR_FOURTH-}" ]; then ps_base_readings "$payload" "${BR_LIMIT-60}" . "$BR_FOURTH"
elif [ -n "${BR_ADVICE-}" ]; then ps_base_readings "$payload" "${BR_LIMIT-60}" . advice
else ps_base_readings "$payload" "${BR_LIMIT-60}" ${BR_AFTER:+after}; fi
mode="${PS__BASE_READING:-one}"
echo "ran $mode" >> "$BR_LOG"
[ -z "${BR_TOLD-}" ] || echo "$mode $(ps_reading_seconds || echo nothing)" >> "$BR_TOLD"
# A run that takes real time, for the rows that hold two slow runs both judged.
case " ${BR_NAP:-} " in *" $mode "*) sleep "${BR_NAPS:-2}" ;; esac
# A run that hangs in one child it waits for, which is how a gate waits for its judge. The child is
# the system's sleep, so the row that puts a stand in sleep on the PATH still hangs here.
case " ${BR_HANG:-} " in *" $mode "*) command -p sleep 300; echo "never stopped $mode" >> "$BR_LOG" ;; esac
# A run that hangs with processes of its own beneath it, each writing its id: one left in the
# background, and one it waits for that started another.
case " ${BR_BROOD:-} " in *" $mode "*)
  sleep 300 & echo $! >> "$BR_LOG.ids"
  bash -c 'echo $$ >> "$1"; sleep 300 & echo $! >> "$1"; wait' _ "$BR_LOG.ids"
  echo "never stopped $mode" >> "$BR_LOG" ;;
esac
# A run that ignores the first signal of its stop and waits for a file nothing writes, so only
# the stop's second signal ends it. The wait gives up at the ceiling only a hang reaches.
case " ${BR_DEAF:-} " in *" $mode "*)
  trap '' TERM
  . "${BR_LIB%/*}/hang-wait.sh" || exit 9
  hang_wait '[ -e "$BR_LOG.release" ]'
  echo "never stopped $mode" >> "$BR_LOG" ;;
esac
# A run that waits for every child it has, having started none of its own.
case " ${BR_WAITS:-} " in *" $mode "*) wait ;; esac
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
run_hook "$LOCAL" BR_NORUN=1
is "$RC $LOG" "2 " "a hook that does not say how long one of its two runs may take judges nothing, and refuses"
has "$ERR" "did not say how long one of its two runs may take" "and says that is what is missing"
# How long one run may take, and whether both readings are wanted, are the hook's to say after it
# loads the library, which takes both names out of the environment it was started with: a value
# carried in from outside is not the hook's.
run_hook "$LOCAL" BR_NORUN=1 PS_BASE_RUN=12
is "$RC $LOG" "2 " "seconds for one run that the environment carried in are not the hook saying them, and it refuses"
has "$ERR" "did not say how long one of its two runs may take" "and says that is what is missing, as with no such value"
run_hook "$LOCAL" BR_REFUSE=short PS_BASE_BOTH=1
is "$RC $LOG" "2 ran short," "a gate that did not ask for both readings is not made to run both by the environment it was started with"
run_hook "$LOCAL" BR_RUN=2 BR_SLOW=short
is "$RC" 2 "a reading that does not finish in the time one run may take is a refusal"
has "$ERR" "was stopped, so it was not judged" "and the refusal says it was stopped"
lacks "$LOG" "never stopped" "and the run was ended by the stop, not by itself"
run_hook "$LOCAL" BR_RUN=2 BR_SLOW=full
is "$RC" 2 "the second reading not finishing is a refusal too"
has "$ERR" "was stopped, so it was not judged" "and the refusal says it was stopped"
lacks "$LOG" "never stopped" "and that run was ended by the stop too"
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
run_hook "$LOCAL" BR_BOTH=1 BR_RUN=2 BR_REFUSE=short BR_SLOW=full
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
run_hook "$LOCAL" BR_KEEP="$K/late" BR_RUN=2 BR_SLOW=short
is "$RC" 2 "a reading stopped at the time one run may take refuses"
is "$(kept late)" "" "and nothing is kept of a push that no reading answered for"
run_hook "$LOCAL" BR_KEEP="$K/nowhere/deep/file"
is "$LOG" "ran short,not kept short,count not kept short,ran full,not kept full,count not kept full," "a record with nowhere to be written fails in the run that keeps it, so the gate can say so"

# ---- 5d. each run is told how long it has ----
# The seconds one run of the hook may take, which is where its stop is set, counted from the
# run's own start. It is the same number for both runs and for any limit, since neither run is
# given what the other left.
told() { awk -v m="$1" '$1 == m { print $2 }' "$T/told" 2>/dev/null; }
whole() { case "$1" in ''|*[!0-9]*) printf '%s' -1 ;; *) printf '%s' "$1" ;; esac; }
rm -f "$T/told"; run_hook "$CONTROL" BR_TOLD="$T/told"
is "$(told one)" nothing "a run that is not a reading is told no number of seconds"
back="$(whole "$( . "$LIB"; printf '%s' "$PS__READING_RESERVE" )")"
room="$(whole "$( . "$LIB"; . "${LIB%/*}/two-base-readings.sh"; printf '%s' "$PS__TWO_RUNS_ROOM" )")"
rm -f "$T/told"; run_hook "$LOCAL" BR_LIMIT=1000 BR_RUN=120 BR_TOLD="$T/told"
is "$(told short)" 120 "of a limit of 1000 seconds the run by short names is told the 120 one run may take, not what is left of the limit"
is "$(told full)" 120 "and the run by full names is told the same 120, whatever the run by short names took"
# The hook's own clock is the shell's count of seconds, and moves with it: set to 500, it reads
# 500 or a little more, with nothing waited for.
tc="$(whole "$( . "$LIB"; SECONDS=500; ps__elapsed )")"
if [ "$tc" -ge 500 ] && [ "$tc" -le 800 ]; then ok; else no "the seconds a hook has spent are read from the shell's own clock: with it set to 500, got [$tc]"; fi

# ---- 5e. a gate whose time limit holds two full runs ----
# Every hook that can run twice says how long one run may take (PS_BASE_RUN), and is registered
# with a limit that holds two of those and the room the library asks for beside them. Each of the
# two runs is a full run: it is stopped at that time counted from its own start, never at what the
# other left. A row that waits for a stop waits the few seconds the row sets, never a measured time.
#
# Two slow runs, each taking most of what one run may take, are both judged, and the push is
# answered by what they said. The seconds are real and small: 3 of the 5 one run may take, twice.
run_hook "$LOCAL" BR_LIMIT=40 BR_RUN=5 BR_NAP="short full" BR_NAPS=3
is "$RC $LOG $OUT" "0 ran short,ran full, out full" "a run by short names that took most of one run's time and a run by full names that took as long are both judged, and both allowing allows"
is "$ERR" "" "and nothing is said about time"
run_hook "$LOCAL" BR_LIMIT=40 BR_RUN=5 BR_NAP="short full" BR_NAPS=3 BR_REFUSE=full
is "$RC $LOG" "2 ran short,ran full," "and where the second of two slow runs refuses, the push is refused by what it said"
has "$ERR" "refused under full" "in the run's own words"
lacks "$ERR" "less busy" "and nothing asks for the push again when the Mac is less busy"
# The stop of each run is one run's time, and no part of the limit.
rm -f "$T/told"; run_hook "$LOCAL" BR_LIMIT=$(( 240 + room )) BR_RUN=120 BR_TOLD="$T/told"
is "$(told short) $(told full)" "120 120" "of a limit that holds two runs of 120, each run is told 120"
# Every hook that says how long one run may take, found by the line that says so, with the two
# numbers read from its own file: each of its two runs is told one run's time.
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
  rm -f "$T/told"; run_hook "$LOCAL" BR_LIMIT="$glimit" BR_RUN="$grun" BR_TOLD="$T/told"
  is "$RC $(told short) $(told full)" "0 $grun $grun" "${g##*/}: each of its two runs is told the $grun seconds one run of it may take, and both are judged"
  # With one reading, a run that never ends is stopped at the second one run may take, not at the
  # registered limit. The suite says all but 2 of those seconds are spent, so the row waits 2.
  t0=$SECONDS; run_hook "$CONTROL" BR_LIMIT="$glimit" BR_RUN="$grun" BR_HANG=one HOOK_TESTS_RUNNING=1 PS_BASE_SPENT=$(( grun - 2 ))
  is "$RC" 2 "${g##*/}: with one reading, a run that never ends is stopped at the $grun seconds one run may take, and the push refused"
  has "$ERR" "did not finish in the $grun seconds one run of it may take" "${g##*/}: and the refusal says that number"
  if [ $(( SECONDS - t0 )) -lt 60 ]; then ok; else no "${g##*/}: the stop came $(( SECONDS - t0 )) seconds after 2 seconds were left, so it was not the stop at one run's time"; fi
done <<< "$two_run_gates"
run_hook "$LOCAL" BR_RUN=2 BR_SLOW=full
is "$RC $LOG" "2 ran short,ran full," "a run by full names that hangs is stopped at the time one run may take, and the push refused"
has "$ERR" "The reading by full names did not finish in the 2 seconds one run of this gate may take and was stopped, so it was not judged. A single run of this gate is stopped at the same second." "and the refusal says which reading was not judged and the seconds one run may take"
# A gate stopped for time says what the person does next: the push is not at fault, and the same
# push is sent again. A push refused for what it holds is never told that.
has "$ERR" "$NOT_THE_PUSH" "and says nothing in the push needs to change"
has "$ERR" "$SEND_AGAIN" "and says what to do next: send the same push again"
lacks "$ERR" "seconds left" "nor speak of seconds left"
run_hook "$LOCAL" BR_BOTH=1 BR_RUN=2 BR_REFUSE=short BR_SLOW=full
is "$RC" 2 "both: a short refusal stands where the run by full names was stopped at the time one run may take"
has "$ERR" "the reading by full names did not finish in the 2 seconds one run may take and was stopped, so it was not judged." "both: and the note says the seconds one run may take"
lacks "$ERR" "$SEND_AGAIN" "both: a push the run by short names refused for what it holds is not asked for again as it is"
run_hook "$LOCAL" BR_RUN=2 BR_SLOW=short
is "$RC $LOG" "2 ran short," "a run by short names still going at the time one run may take is stopped there, and the push refused"
has "$ERR" "The reading by short names did not finish in the 2 seconds one run of this gate may take and was stopped, so it was not judged." "and the refusal says which reading was not judged"
has "$ERR" "$NOT_THE_PUSH" "and says nothing in the push needs to change"
has "$ERR" "$SEND_AGAIN" "and says what to do next: send the same push again"
run_hook "$LOCAL" BR_LIMIT=$(( 8 + room - 1 )) BR_RUN=4
is "$RC $LOG" "2 " "a hook whose limit cannot hold two of its runs and the room beside them refuses, and starts neither"
has "$ERR" "This gate says one run may take 4 seconds and has $(( 8 + room - 1 )) for two" "and the refusal says the two numbers, as a fault in the gate"
run_hook "$LOCAL" BR_LIMIT=$(( 8 + room )) BR_RUN=4
is "$RC $LOG" "0 ran short,ran full," "and a limit that holds exactly two runs and the room is enough"
run_hook "$LOCAL" BR_LIMIT=250 BR_RUN=two
is "$RC $LOG" "2 " "a gate that names no number of seconds for one run refuses, and starts neither"

# ---- 5e2. one reading: the run is stopped at one run's time, not at the registered limit ----
# The registered limit holds two runs, so with one reading Claude Code would let a run that hangs
# go on for both. The library stops it where a limit sized for one run would have: at the seconds
# one run may take, counted from the hook's start.
t0=$SECONDS; run_hook "$CONTROL" BR_LIMIT=600 BR_RUN=2 BR_SLOW=one
is "$RC $LOG" "2 ran one," "with one reading, a run still going at the time one run may take is stopped, and the push refused"
has "$ERR" "BLOCKED: hook.sh: this gate did not finish in the 2 seconds one run of it may take" "and the refusal is the gate's, naming the seconds"
has "$ERR" "so the push was not judged" "and says the push was not judged"
has "$ERR" "$NOT_THE_PUSH" "and says nothing in the push needs to change"
has "$ERR" "$SEND_AGAIN" "and says what to do next: send the same push again"
if [ $(( SECONDS - t0 )) -lt 60 ]; then ok; else no "a run registered with 600 seconds and stopped at 2 took $(( SECONDS - t0 )) seconds to be refused"; fi
run_hook "$CONTROL" BR_LIMIT=600 BR_RUN=2 BR_HANG=one
is "$RC $LOG" "2 ran one," "a run that hangs in one child it waits for is stopped at the same second, and the push refused"
has "$ERR" "did not finish in the 2 seconds one run of it may take" "in the same words"
run_hook "$CONTROL" BR_ADVICE=1 BR_LIMIT=600 BR_RUN=2 BR_HANG=one
is "$RC" 0 "a hook that only advises and hangs with one reading is stopped too, and does not refuse the push"
has "$OUT" "gives no advice on this push" "and says its advice was not given, on standard output, where Claude Code hears a hook that exits 0"
has "$ERR" "$OUT" "and on standard error too"
lacks "$OUT" "$SEND_AGAIN" "and asks for no push to be sent again, since it held none"
# The stop leaves nothing of the run behind: what the run started, and what that started, are
# ended with it. Each wrote its id, and none of those ids is a process a moment after the stop.
alive() { local p n=0; for p in $(cat "$1" 2>/dev/null); do if kill -0 "$p" 2>/dev/null; then n=$((n + 1)); fi; done; printf '%s' "$n"; }
# shellcheck source=lib/hang-wait.sh
. "$DIR/lib/hang-wait.sh"
rm -f "$T/log.ids"; run_hook "$CONTROL" BR_LIMIT=600 BR_RUN=2 BR_BROOD=one
is "$RC $LOG" "2 ran one," "a run that hangs with processes of its own beneath it is stopped at the time one run may take"
is "$(wc -l < "$T/log.ids" 2>/dev/null | tr -d ' ')" 3 "and it had started three processes, each of which wrote its id"
hang_wait '[ "$(alive "$T/log.ids")" = 0 ]'
is "$(alive "$T/log.ids")" 0 "none of which is still there after the stop"
# The stop of one of the two runs leaves nothing of that run behind either: a gate waits for its
# judge in a child, and a run ended alone left that child running after the push was refused.
for r in short full; do
  rm -f "$T/log.ids"; run_hook "$LOCAL" BR_RUN=2 BR_BROOD="$r"
  is "$RC" 2 "a run by $r names that hangs with processes of its own beneath it is stopped at the time one run may take, and the push refused"
  has "$ERR" "The reading by $r names did not finish in the 2 seconds one run of this gate may take and was stopped" "and the refusal says the run by $r names was stopped"
  is "$(wc -l < "$T/log.ids" 2>/dev/null | tr -d ' ')" 3 "and the run by $r names had started three processes, each of which wrote its id"
  hang_wait '[ "$(alive "$T/log.ids")" = 0 ]'
  is "$(alive "$T/log.ids")" 0 "none of which is still there after the run by $r names was stopped"
done
# The stop outlives its own first signal. That signal goes to the run and to what is beneath the
# run, never to the stop itself, so a run that ignores it is ended by the second, a second later,
# and writes nothing more.
for r in short full; do
  ran="ran short,"; [ "$r" = short ] || ran="ran short,ran full,"
  run_hook "$LOCAL" BR_RUN=2 BR_DEAF="$r"
  is "$RC $LOG" "2 $ran" "a run by $r names that ignores the first signal of its stop is ended by the second, and the push refused"
done
# The stop signals nothing once the process with the hook's id is not the one that started when
# the hook did, since the id of a hook that has ended can belong to another process by then. A
# run that takes 5 seconds with its stop due at 2 (numbers this row sets, not measured) is
# stopped; where the start time reads otherwise by the time the stop is due, it is left to end by
# itself.
rm -f "$T/log.born"; run_hook "$CONTROL" BR_LIMIT=600 BR_RUN=2 BR_NAP=one BR_NAPS=5
is "$RC $LOG" "2 ran one," "control: a run that outlasts the time one run may take is stopped there"
rm -f "$T/log.born"; run_hook "$CONTROL" BR_LIMIT=600 BR_RUN=2 BR_NAP=one BR_NAPS=5 BR_REBORN=1
is "$RC $OUT" "0 out one" "a stop that finds another start time under the hook's id signals nothing, and the run ends by itself"
if [ -e "$T/log.born" ]; then ok; else no "the stop never asked when the hook started, so the row above did not reach the question it holds"; fi
# The stop's own wait is not whichever sleep is first on the PATH. A suite puts a stand in there
# that writes down each call and returns at once, to count a gate's waits without waiting: the stop
# must add no call to that count, and must not spin on a sleep that does not wait.
mkdir -p "$T/napbin"
printf '#!/usr/bin/env bash\nprintf "%%s\\n" "$1" >> "%s"\n' "$T/naps" > "$T/napbin/sleep"
chmod +x "$T/napbin/sleep"
rm -f "$T/naps"; run_hook "$CONTROL" BR_LIMIT=600 BR_RUN=2 BR_HANG=one PATH="$T/napbin:$PATH"
is "$RC $LOG" "2 ran one," "with a stand in sleep first on the PATH, a run that hangs is stopped at the time one run may take all the same"
is "$(cat "$T/naps" 2>/dev/null)" "" "and the stop never ran the sleep on the PATH"
# The stop is no child of the hook. A hook that waits for all its children, or whose wait for one
# child is held by any other still running, would otherwise wait out the whole of one run's time
# and be refused at the end of it.
run_hook "$CONTROL" BR_LIMIT=600 BR_RUN=20 BR_WAITS=one
is "$RC $LOG $OUT" "0 ran one, out one" "a run that waits for every child it has is not held by the stop, and is answered as before"
# A run that ends in time ends as it did: the stop it leaves behind holds nothing of the hook's
# open, so nothing that reads the hook waits for it.
t0=$SECONDS; run_hook "$CONTROL" BR_LIMIT=660 BR_RUN=300
is "$RC $LOG $OUT" "0 ran one, out one" "a run that ends in time is answered as before"
if [ $(( SECONDS - t0 )) -lt 60 ]; then ok; else no "a run that ended at once was read for $(( SECONDS - t0 )) seconds: the stop it left behind held its output open"; fi
# A hook that runs after the command, and a run that is one of two, set no such stop of their own.
run_hook "$CONTROL" BR_AFTER=1 BR_RUN=1 BR_NAP=one BR_NAPS=3
is "$RC $LOG $OUT" "0 ran one, out one" "a hook that runs after the command is not stopped at one run's time"
# A suite that drives a real gate cannot wait out that gate's seconds, so the library takes the
# seconds a single run has spent from the suite, under the hooks' test marker alone. That only
# moves the clock on, which can refuse a push and never let one through.
t0=$SECONDS; run_hook "$CONTROL" BR_LIMIT=660 BR_RUN=300 BR_HANG=one HOOK_TESTS_RUNNING=1 PS_BASE_SPENT=299
is "$RC" 2 "under the test marker, the seconds a suite says a single run has spent are counted"
if [ $(( SECONDS - t0 )) -lt 60 ]; then ok; else no "with 299 of 300 seconds said to be spent, the stop took $(( SECONDS - t0 )) seconds"; fi
t0=$SECONDS; run_hook "$CONTROL" BR_LIMIT=600 BR_RUN=4 BR_HANG=one HOOK_TESTS_RUNNING= PS_BASE_SPENT=4
is "$RC" 2 "without the test marker the run is stopped all the same"
if [ $(( SECONDS - t0 )) -ge 3 ]; then ok; else no "without the test marker the same setting moved the clock: a run of 4 seconds was stopped after $(( SECONDS - t0 ))"; fi

# The gates with a long wait of their own. For each, read from the gate and from its registration,
# never written here twice: the registered limit is the number the gate hands over, it is two runs
# and the room the library asks for beside them, and one run holds the gate's own budget for a
# single judgement and the seconds it keeps past that to say what it found.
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
  [ "$declared" -eq $(( 2 * run + room )) ] || { printf 'its registered %s seconds are not two runs of %s and the %s seconds of room beside them' "$declared" "$run" "$room"; return 0; }
  [ $(( run - inner )) -ge "$3" ] || { printf 'one run of %s seconds does not hold its own budget of %s and the %s it keeps to say what it found' "$run" "$inner" "$3"; return 0; }
  return 0
}
# What one run of each hook may take: the limit it was registered with while it ran once, which is
# the second a single run of it is still stopped at. Written here once, so that a hook cannot move
# its own number and its registration together and pass. A hook this does not name fails below.
one_run_of() {
  case "$1" in
    require-tests-before-push.sh|simplify-before-push.sh) echo 120 ;;
    pr-review-push-gate.sh) echo 150 ;;
    scanners-before-push.sh) echo 180 ;;
    linux-sections-before-push.sh) echo 300 ;;
    check-duplication.sh|check-doc-issue-refs.sh) echo 60 ;;
    check-style-guide.sh|check-grep-quiet-invert.sh|check-public-assets.sh|check-deferrals.sh|lessons-advisory.sh) echo 30 ;;
  esac
}
# Every hook that hands ps_base_readings a limit and can run twice (one that runs after the command
# reads once), found from the tree: it says how long one run may take, that is the number above,
# and it is registered with, and hands over, two of those and the room.
caller_fault() {  # <hook file>  ->  why, or nothing
  local name="${1##*/}" run handed declared want
  run="$(gate_run "$1")"; handed="$(gate_handed "$1")"; want="$(one_run_of "$name")"
  declared="$(jq -r --arg n "/$name" '[.hooks[][].hooks[]? | select((.command // "") | endswith($n)) | (.timeout // "none") | tostring] | unique | join(" ")' "$REG" 2>/dev/null)"
  [ -n "$want" ] || { printf 'the suite does not know what one run of it may take: name it in one_run_of'; return 0; }
  case "$run:$handed:$declared" in
    *[!0-9:]*|:*|*::*|*:) printf 'its numbers could not all be read: one run [%s], handed over [%s], registered [%s]' "$run" "$handed" "$declared"; return 0 ;;
  esac
  [ "$run" -eq "$want" ] || { printf 'one run of it may take %s seconds, where a single run was stopped at %s' "$run" "$want"; return 0; }
  [ "$handed" -eq "$declared" ] || { printf 'it is registered with %s seconds and hands over %s' "$declared" "$handed"; return 0; }
  [ "$declared" -eq $(( 2 * run + room )) ] || { printf 'its registered %s seconds are not two runs of %s and the %s seconds of room beside them' "$declared" "$run" "$room"; return 0; }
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
  is "$(two_run_fault "$DIR/linux-sections-before-push.sh" 's/^_ls_budget_default=\([0-9][0-9]*\)$/\1/p' 60)" "" "the Linux sections gate is registered with time for two full runs"
  callers="$(grep -l '^\([A-Z_]*= \)*ps_base_readings "\$payload" [0-9][0-9]*' "$DIR"/*.sh 2>/dev/null | while IFS= read -r c; do grep -q '^\([A-Z_]*= \)*ps_base_readings "\$payload" [0-9][0-9]* after$' "$c" || printf '%s\n' "$c"; done)"
  if [ "$(printf '%s\n' "$callers" | grep -c .)" -ge 12 ]; then ok; else no "fewer than the 12 hooks known to run twice were found calling ps_base_readings in $DIR: [$(printf '%s' "$callers" | tr '\n' ' ')]"; fi
  while IFS= read -r c; do
    [ -n "$c" ] || continue
    is "$(caller_fault "$c")" "" "${c##*/} says what one run of it may take, the limit a single run of it had, and is registered with two of those and the room"
  done <<< "$callers"
  # The check itself, on a gate that gets each part wrong.
  mkdir -p "$T/two/hooks"
  printf '%s\n' '{"hooks": {"PreToolUse": [{"matcher": "Bash", "hooks": [{"type": "command", "command": "__CLAUDE_HOME__/hooks/gate.sh", "timeout": '"$(( 240 + room ))"'}]}]}}' > "$T/two/settings.json"
  two_gate() { printf '%s\n' "OWN=$1" "PS_BASE_RUN=$2" "ps_base_readings \"\$payload\" $3" > "$T/two/hooks/gate.sh"; REG="$T/two/settings.json" two_run_fault "$T/two/hooks/gate.sh" 's/^OWN=\([0-9][0-9]*\)$/\1/p' 10; }
  is "$(two_gate 110 120 $(( 240 + room )))" "" "the check passes a gate whose registered limit is two runs and the room, each run its own budget and what it keeps past it"
  has "$(two_gate 110 120 120)" "is registered with $(( 240 + room )) seconds and hands over 120" "the check fails a gate that hands over another number than its registration"
  has "$(two_gate 110 123 $(( 240 + room )))" "are not two runs of 123" "the check fails a gate whose registered limit is not two of its runs and the room"
  has "$(two_gate 110 100 $(( 240 + room )))" "are not two runs of 100" "the check fails a gate whose registered limit holds more than two of its runs and the room, as well as less"
  has "$(two_gate 115 120 $(( 240 + room )))" "does not hold its own budget of 115 and the 10" "the check fails a gate whose run does not hold its own budget and what it keeps past it"
  printf '%s\n' 'PS_BASE_RUN=100' "ps_base_readings \"\$payload\" $(( 200 + room ))" > "$T/two/hooks/require-tests-before-push.sh"
  printf '%s\n' '{"hooks": {"PreToolUse": [{"matcher": "Bash", "hooks": [{"type": "command", "command": "__CLAUDE_HOME__/hooks/require-tests-before-push.sh", "timeout": '"$(( 200 + room ))"'}]}]}}' > "$T/two/moved.json"
  has "$(REG="$T/two/moved.json" caller_fault "$T/two/hooks/require-tests-before-push.sh")" "one run of it may take 100 seconds, where a single run was stopped at 120" "the check fails a hook that moved its one run's time and its registration together"
  has "$(REG="$T/two/settings.json" caller_fault "$T/two/hooks/gate.sh")" "name it in one_run_of" "and a hook the suite has no number for"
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
run_hook "$LOCAL" BR_ADVICE=1 BR_NORUN=1
advice_end "no time for one run said"
is "$LOG" "" "no time for one run said: neither reading is started"
has "$ERR" "This hook did not say how long one of its two runs may take" "no time for one run said: the line says that is what is missing"
# Only the word advice after the directory makes a hook one that only advises. A hook that says
# any other word there is a gate, and in the same state it refuses the push. BR_FOURTH hands the
# stand in's call its fourth word, and the second pair shows the setting reaches the call.
run_hook "$LOCAL" BR_FOURTH=advise BR_NORUN=1
is "$RC $LOG" "2 " "a fourth word that is not advice leaves the hook a gate, which refuses where a reading cannot be made"
has "$ERR" "BLOCKED" "and it refuses in a gate's words"
has "$ERR" "This gate did not say how long one of its two runs may take" "and calls itself a gate"
run_hook "$LOCAL" BR_FOURTH=advice BR_NORUN=1
advice_end "the word advice handed in as the fourth word"
run_hook "$LOCAL" BR_ADVICE=1 BR_RUN=2 BR_SLOW=short
advice_end "the run by short names stopped"
has "$ERR" "was stopped, so it was not judged" "the run by short names stopped: the line says it was stopped"
lacks "$ERR" "$SEND_AGAIN" "the run by short names stopped: a hook that only advises asks for no push to be sent again"
lacks "$LOG" "never stopped" "the run by short names stopped: the run was ended by the stop, not by itself"
run_hook "$LOCAL" BR_ADVICE=1 BR_RUN=2 BR_SLOW=full
advice_end "the run by full names stopped"
has "$ERR" "was stopped, so it was not judged" "the run by full names stopped: the line says it was stopped"
run_hook "$LOCAL" BR_ADVICE=1 TMPDIR="$T/no-such-folder"
advice_end "no working folder"
has "$ERR" "No working folder could be made under $T/no-such-folder" "no working folder: the line says where none could be made"
run_hook "$LOCAL" BR_ADVICE=1 BR_LIMIT=abc
advice_end "no time limit said"
has "$ERR" "This hook did not say how long it may take" "no time limit said: the line says that is what is missing"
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
run_hook "$LOCAL" PS__BASE_ADVICE=1 BR_RUN=2 BR_SLOW=short
is "$RC" 2 "nor is it believed where a reading was stopped"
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
# A git that stands still while the run by full names is being made, so that run never ends by
# itself. With 22 of the seconds one run may take said to be spent, each run's stop is a few
# seconds off. On a machine slow enough for the run by short names to pass that, it is the run
# that is stopped, which ends the same way.
mkdir -p "$T/shim"
printf '%s\n' '#!/bin/bash' 'n=0' \
  "while compgen -G '$T/real-tmp/ps-base-readings.*/out.full' >/dev/null && [ \"\$n\" -lt 600 ]; do sleep 0.1; n=\$((n + 1)); done" \
  '[ "$n" -eq 0 ] || exit 1' "exec '$(command -v git)' \"\$@\"" > "$T/shim/git"
chmod +x "$T/shim/git"
real_hook lessons-advisory.sh "$LOCAL" HOOK_TESTS_RUNNING=1 PS_BASE_SPENT=22 PATH="$T/shim:$PATH"
real_advice_end "with a run by full names that does not end"
has "$OUT" "was stopped, so it was not judged" "the lessons advisory, with a run by full names that does not end: the notice says the run was stopped"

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
