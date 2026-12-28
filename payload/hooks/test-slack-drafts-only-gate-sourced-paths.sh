#!/usr/bin/env bash
# send-gate: scans hooks/lib/program-writes.py hooks/lib/written-paths.py
set -uo pipefail

. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$DIR/lib/slack-drafts-gate-harness.sh" || {
  echo "FAIL: $(basename "$0"): lib/slack-drafts-gate-harness.sh is missing, so there is no gate to run and no world to run it in. Refusing to run."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}

pass=0
fail=0
check() { if [[ "$2" == "ok" ]]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1 ($2)"; fi; }

payload() {
  python3 -c '
import json, sys
tool, inp, cwd = sys.argv[1], json.loads(sys.argv[2]), sys.argv[3]
print(json.dumps({"session_id": "f6017250-8f33-47ac-bbb2-b82a7c319d0d",
                  "transcript_path": "/tmp/transcript.jsonl", "cwd": cwd,
                  "permission_mode": "auto", "hook_event_name": "PreToolUse", "tool_name": tool,
                  "tool_input": inp, "tool_use_id": "toolu_01X4Qw7JnfYswF7UVX94Z4Sy"}))
' "$1" "$2" "${3:-$T}"
}
bash_input() { python3 -c 'import json, sys; print(json.dumps({"command": sys.argv[1], "description": "d"}))' "$1"; }

RC=0; OUT=""; ERR=""
run_raw() {
  local errf; errf="$(mktemp "${TMPDIR:-/tmp}/slack-gate-err.XXXXXXXX")"
  OUT="$(printf '%s' "$1" | bash "$HOOK" 2>"$errf")"; RC=$?
  ERR="$(cat "$errf")"; rm -f "$errf"
}
run_tool() { run_raw "$(payload "$1" "$2")"; }
run_bash() { run_raw "$(payload Bash "$(bash_input "$1")")"; }

refused() { if [ "$RC" -eq 2 ]; then check "$1" ok; else check "$1" "exit $RC, stdout: ${OUT:0:200}, stderr: ${ERR:0:300}"; fi; }
allowed() { if [ "$RC" -eq 0 ] && [ -z "$(printf '%s%s' "$OUT" "$ERR" | tr -d '[:space:]')" ]; then check "$1" ok
            else check "$1" "exit $RC, stdout: ${OUT:0:200}, stderr: ${ERR:0:300}"; fi; }
says() { case "$ERR" in *"$2"*) check "$1" ok ;; *) check "$1" "stderr did not say '$2': ${ERR:0:400}" ;; esac; }

echo "slack drafts only: a file sourced by a path built from variables, and a script run by its own path, are read (claude-config#2465)"

for tree in posts quiet; do
  printf '%s\n' '#!/bin/bash' 'ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"' '. "$ROOT/lib/x.sh"' > "$T/sv/$tree/run.sh"
  printf '%s\n' '#!/bin/bash' 'ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"' 'source "${ROOT}/lib/x.sh"' > "$T/sv/$tree/braces.sh"
done
for shape in run braces; do
  run_bash "bash $T/sv/posts/$shape.sh"
  refused "a script sourcing, through a variable path, a file that posts: $shape.sh"
  says "that refusal names the sourced file" "lib/x.sh"
  run_bash "bash $T/sv/quiet/$shape.sh"
  allowed "the same script sourcing a file that does not post: $shape.sh"
done
run_bash "ROOT=$T/sv/posts; . \"\$ROOT/lib/x.sh\""
refused "a command sourcing, through a variable it set, a file that posts"
run_bash "ROOT=$T/sv/quiet; . \"\$ROOT/lib/x.sh\""
allowed "a command sourcing, through a variable it set, a file that does not post"
mkdir -p "$T/svhome"
cp "$T/sv/quiet/lib/x.sh" "$T/svhome/env.sh"
HOME="$T/svhome" run_bash ". \"\$HOME/env.sh\""
allowed "a command sourcing a file under HOME that does not post"
cp "$T/sv/posts/lib/x.sh" "$T/svhome/env.sh"
HOME="$T/svhome" run_bash ". \"\$HOME/env.sh\""
refused "a command sourcing a file under HOME that posts"
SV_ROOT='ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"'
for tree in posts quiet; do
  printf '%s\n' '#!/bin/bash' 'case "${BASH_SOURCE[0]}" in */*) DIR="${BASH_SOURCE[0]%/*}" ;; *) DIR=. ;; esac' \
    'DIR="$(cd "${DIR:-/}" && pwd)"' '. "$DIR/lib/x.sh"' > "$T/sv/$tree/hookdir.sh"
  printf '%s\n' '#!/bin/bash' 'D="${BASH_SOURCE[0]%/*}"; [ "$D" != "${BASH_SOURCE[0]}" ] || D=.' \
    'D="$(cd "$D" && pwd)"' '. "$D/lib/x.sh"' > "$T/sv/$tree/twice.sh"
  printf '%s\n' '#!/bin/bash' "$SV_ROOT" 'load() {' '  local a="" p="$ROOT/lib/x.sh"' \
    '  if [ -f "$p" ] && . "$p" 2>/dev/null; then echo ok; fi' '}' 'load' > "$T/sv/$tree/local.sh"
  printf '%s\n' '#!/bin/bash' "$SV_ROOT" 'SUB=""' 'go() {' '  . "$ROOT/${SUB:-lib}/x.sh"' '}' 'go' > "$T/sv/$tree/default.sh"
  printf '%s\n' '#!/bin/bash' 'D="${BASH_SOURCE[0]%/*}"; [ "$D" != "${BASH_SOURCE[0]}" ] || D=.' \
    'D="$(CDPATH= cd -P "${D:-/}" 2>/dev/null && pwd -P)" || { echo "no folder"; exit 2; }' '. "$D/lib/x.sh"' \
    > "$T/sv/$tree/realpath.sh"
  printf '%s\n' '#!/bin/bash' 'D="${BASH_SOURCE[0]%/*}"' 'D="$(cd "$D" >/dev/null 2>&1 && pwd)"' '. "$D/lib/x.sh"' \
    > "$T/sv/$tree/cdquiet.sh"
  printf '%s\n' '#!/bin/bash' 'case "${N_2538:-}" in x) N=1 ;; esac' "$SV_ROOT" 'mk() {' \
    "  { ( umask 077 && printf '%s' 1 > \"\$1\" ) && chmod 600 \"\$1\"; } 2>/dev/null || { return 1; }" \
    '  if ( true ); then :; fi' '}' '. "$ROOT/lib/x.sh"' > "$T/sv/$tree/groupsub.sh"
  printf '%s\n' '#!/bin/bash' 'case "${N_2538:-}" in x) N=1 ;; esac' "$SV_ROOT" \
    'ok(){ if [ "$1" = "$2" ]; then :; else echo no; fi }' '. "$ROOT/lib/x.sh"' > "$T/sv/$tree/fibrace.sh"
  printf '%s\n' '#!/bin/bash' 'case "${N_2538:-}" in x) N=1 ;; esac' "$SV_ROOT" 'nap(){ (' '  c=1' \
    '  printf "%s\n" "$1"' ') }' 'nap 1' '. "$ROOT/lib/x.sh"' > "$T/sv/$tree/funcsub.sh"
  printf '%s\n' '#!/bin/bash' "$SV_ROOT" 'LIB="$ROOT/lib/x.sh"' \
    "out=\"\$(env A=1 bash -c 'set -eu; . \"\$1\"; . \"\$2\"; echo ok' _ \"\$ROOT/lib/y.sh\" \"\$LIB\")\"" \
    "sh -c '. \"\$0\"' \"\$LIB\"" > "$T/sv/$tree/dashc.sh"
  printf '%s\n' 'Y=1' > "$T/sv/$tree/lib/y.sh"
done
for shape in hookdir twice local default realpath cdquiet groupsub fibrace funcsub dashc; do
  run_bash "bash $T/sv/posts/$shape.sh"
  refused "a script sourcing, through a path the resolver works out, a file that posts: $shape.sh"
  says "that refusal names the sourced file" "lib/x.sh"
  says "and it is the post it read, not a path it could not work out: $shape.sh" "REFUSED: this command posts to Slack"
  run_bash "bash $T/sv/quiet/$shape.sh"
  allowed "the same script sourcing a file that does not post: $shape.sh"
done
for tree in posts quiet; do
  printf '%s\n' '#!/bin/bash' "$SV_ROOT" 'P="$ROOT/lib/x.sh"' '[ -f "$P" ] || P="$ROOT/none/x.sh"' \
    'if [ -f "$P" ]; then' '  . "$P"' 'fi' > "$T/sv/$tree/filekept.sh"
  printf '%s\n' '#!/bin/bash' "$SV_ROOT" 'P="$ROOT/none/x.sh"' '[ -f "$P" ] || P="$ROOT/lib/x.sh"' \
    '[ -e "$P" ] && . "$P"' > "$T/sv/$tree/filefallback.sh"
  printf '%s\n' '#!/bin/bash' "$SV_ROOT" 'P="$ROOT/lib"' '[ -d "$P" ] || P="$ROOT/none"' '. "$P/x.sh"' \
    > "$T/sv/$tree/dirkept.sh"
  printf '%s\n' '#!/bin/bash' "$SV_ROOT" 'P="$ROOT/none/x.sh"' 'test ! -f "$P" && P="$ROOT/lib/x.sh"' '. "$P"' \
    > "$T/sv/$tree/filenegated.sh"
  printf '%s\n' '#!/bin/bash' "$SV_ROOT" 'go() { . "$ROOT/lib/x.sh"; }' \
    'other() { local s="${A_2538:-$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)}"; echo "$s"; }' 'go' \
    > "$T/sv/$tree/nestdefault.sh"
  printf '%s\n' '#!/bin/bash' "$SV_ROOT" 'go() { . "$ROOT/lib/x.sh"; }' \
    'other() {' '  if [ -f /none ] && IFS=: read -r a b < /none \' '     && [ "$a" = 1 ]; then echo "$b"; fi' '}' 'go' \
    > "$T/sv/$tree/readcont.sh"
  printf '%s\n' '#!/bin/bash' "$SV_ROOT" \
    'if (d="$(cd /tmp && pwd -P)"; while [ "$d" != / ]; do d="$(dirname "$d")"; done; [ -n "$d" ]); then' '  :' 'fi' \
    '. "$ROOT/lib/x.sh"' 'ROOT=/elsewhere' > "$T/sv/$tree/ifsubst.sh"
  printf '%s\n' '#!/bin/bash' "$SV_ROOT" 'nap(){ (' '  c=1' '  case "$c" in x|*[!0-9]*) echo no ;; esac' \
    '  printf "%s\n" "$c"' ') }' 'nap' '. "$ROOT/lib/x.sh"' 'ROOT=/elsewhere' > "$T/sv/$tree/funcsubcase.sh"
  printf '%s\n' '#!/bin/bash' "$SV_ROOT" 'go() { . "$ROOT/lib/x.sh"; }' \
    "mk() { local top='ROOT=/elsewhere'; printf '%s\\n' 'ROOT=\"\$(pwd)\"' 'read ROOT' >/dev/null; }" 'mk' 'go' \
    > "$T/sv/$tree/quotedset.sh"
  printf '%s\n' '#!/bin/bash' "$SV_ROOT" 'go() { . "$ROOT/lib/x.sh"; }' \
    "waits() { . \"$DIR/lib/hang-wait.sh\"; hang_wait '[ -d \"\$ROOT\" ]'; }" 'go' > "$T/sv/$tree/hwunfollowed.sh"
done
for shape in filekept filefallback dirkept filenegated nestdefault readcont ifsubst funcsubcase quotedset hwunfollowed; do
  run_bash "bash $T/sv/posts/$shape.sh"
  refused "#2538 a script sourcing, through a path the resolver works out, a file that posts: $shape.sh"
  says "#2538 and it is the post it read, not a path it could not work out: $shape.sh" "REFUSED: this command posts to Slack"
  run_bash "bash $T/sv/quiet/$shape.sh"
  allowed "#2538 the same script sourcing a file that does not post: $shape.sh"
done
printf '%s\n' '#!/bin/bash' "$SV_ROOT" 'P="$ROOT/lib/x.sh"' '[ -f "$P.none" ] || P="$ROOT/none/x.sh"' '. "$P"' \
  > "$T/sv/posts/filenot.sh"
run_bash "bash $T/sv/posts/filenot.sh"
allowed "#2538 a path replaced where its file test fails is read as the replacement, which is not there to post"
printf '%s\n' '#!/bin/bash' 'cd "$1"' 'P=lib/x.sh' '[ -f "$P" ] || P=none/x.sh' '. "./$P"' > "$T/sv/posts/filerel.sh"
printf '%s\n' '#!/bin/bash' "$SV_ROOT" 'P="$ROOT/lib/x.sh"' '[ -e /dev/null ] || P="$ROOT/none/x.sh"' '. "$P"' \
  > "$T/sv/posts/edev.sh"
run_bash "bash $T/sv/posts/edev.sh"
says "#2538 -e on a device is true, so the file kept, which posts, is read and refused" "REFUSED: this command posts to Slack"
for form in 'read -r "P" < /dev/null' 'printf -v "P" %s "$1"'; do
  printf '%s\n' '#!/bin/bash' "$SV_ROOT" 'P="$ROOT/none/x.sh"' "$form" '. "$P"' > "$T/sv/posts/qbind.sh"
  run_bash "bash $T/sv/posts/qbind.sh"
  says "#2538 a quoted name handed to a builtin still binds it, so the path is not certain: $form" \
    "a path the gate cannot work out"
done
run_bash "cd $T/sv/posts && bash filerel.sh /nonexistent-2538"
refused "#2538 the sources refusal is on: a relative file test where the folder is not certain is not answered"
says "#2538 and it is refused unread: a relative file test where the folder is not certain is not answered" "a path the gate cannot work out"
for form in "export 'ROOT=/elsewhere'" "local x 'ROOT=/elsewhere'" "trap 'ROOT=/elsewhere' RETURN" \
            ". \"$DIR/lib/hang-wait.sh\"; hang_wait \"\$c\""; do
  printf '%s\n' '#!/bin/bash' "$SV_ROOT" 'go() { . "$ROOT/lib/x.sh"; }' "mk() { $form; }" 'mk' 'go' \
    > "$T/sv/posts/stillbinds.sh"
  run_bash "bash $T/sv/posts/stillbinds.sh"
  refused "#2538 the sources refusal is on: a name a quoted word or a wait can still bind is not worked out after it: $form"
  says "#2538 and it is refused unread: a name a quoted word or a wait can still bind is not worked out after it: $form" "a path the gate cannot work out"
done
for tree in posts quiet; do
  printf '%s\n' '#!/bin/bash' 'load() {' '  . "$HOOK_DIR/lib/x.sh"' '}' 'outer() { load; }' \
    'case "${BASH_SOURCE[0]}" in */*) HOOK_DIR="${BASH_SOURCE[0]%/*}" ;; *) HOOK_DIR=. ;; esac' \
    'HOOK_DIR="$(cd "${HOOK_DIR:-/}" && pwd)"' 'outer' > "$T/sv/$tree/bodyabove.sh"
  printf '%s\n' '#!/bin/bash' 'load() {' '  local here="."' \
    '  case "${BASH_SOURCE[0]}" in */*) here="${BASH_SOURCE[0]%/*}" ;; esac' \
    '  . "$here/lib/x.sh" 2>/dev/null || none() { :; }' '}' 'load' > "$T/sv/$tree/localcase.sh"
  printf '%s\n' '#!/bin/bash' 'if [ -n "${BASH_VERSION:-}" ]; then' \
    '  d="${BASH_SOURCE[0]%/*}"; [ "$d" != "${BASH_SOURCE[0]}" ] || d=.' '  . "$d/lib/x.sh"' 'fi' \
    > "$T/sv/$tree/ifchained.sh"
done
for shape in bodyabove localcase ifchained; do
  run_bash "bash $T/sv/posts/$shape.sh"
  refused "#2538 a script sourcing, through a path the resolver works out, a file that posts: $shape.sh"
  says "#2538 and it is the post it read, not a path it could not work out: $shape.sh" "REFUSED: this command posts to Slack"
  run_bash "bash $T/sv/quiet/$shape.sh"
  allowed "#2538 the same script sourcing a file that does not post: $shape.sh"
done
for form in 'load' 'x="$(load)"' 'trap load EXIT' '( load )' 'echo "load runs"' 'early() { load; }; early'; do
  printf '%s\n' '#!/bin/bash' 'load() {' '  . "$HOOK_DIR/lib/x.sh"' '}' "$form" \
    'case "${BASH_SOURCE[0]}" in */*) HOOK_DIR="${BASH_SOURCE[0]%/*}" ;; *) HOOK_DIR=. ;; esac' \
    'HOOK_DIR="$(cd "${HOOK_DIR:-/}" && pwd)"' 'load' > "$T/sv/posts/calledabove.sh"
  run_bash "bash $T/sv/posts/calledabove.sh"
  refused "#2538 the sources refusal is on: a function mentioned before its folder is set is not read with that folder: $form"
  says "#2538 and it is refused unread: a function mentioned before its folder is set is not read with that folder: $form" "a path the gate cannot work out"
done
for form in '[ -n "$UNSET_2538" ] || d=/elsewhere' 'case "$UNSET_2538" in x) d=/elsewhere ;; esac'; do
  printf '%s\n' '#!/bin/bash' 'load() {' '  local d="${BASH_SOURCE[0]%/*}"' "  $form" '  . "$d/lib/x.sh"' '}' 'load' \
    > "$T/sv/posts/localnot.sh"
  run_bash "bash $T/sv/posts/localnot.sh"
  refused "#2538 the sources refusal is on: a local chosen by what the walk cannot answer is not worked out: $form"
  says "#2538 and it is refused unread: a local chosen by what the walk cannot answer is not worked out: $form" "a path the gate cannot work out"
done
P="$T/sv/posts/lib/x.sh" Q="$T/sv/quiet/lib/x.sh"
printf '%s\n' '# sets its caller'"'"'s positionals' "set -e -- $Q" > "$T/sv/quiet/lib/resets.sh"
for form in "bash -c 'shift; . \"\$1\"' _ $P $Q" "bash -c 'set -- $Q; . \"\$1\"' _ $P" \
            "bash -c \". \\\"\$1\\\"\" _ $P" "bash -c '. \"\$1\"; . \"\$2\"' _ $T/sv/quiet/lib/resets.sh $P"; do
  run_bash "$form"
  refused "the sources refusal is on: a bash -c string whose \$1 has changed is not read as the argument: $form"
  says "and it is refused unread: a bash -c string whose \$1 has changed is not read as the argument: $form" "a path the gate cannot work out"
done
run_bash "bash -c '. \"\$1\"' _ $P"
refused "a bash -c string sourcing its argument, which posts, as a command typed"
says "that refusal is the post it read" "REFUSED: this command posts to Slack"
run_bash "env -u NOT_SET_2538 A=1 bash -c 'set -e; . \"\$1\"' _ $P"
refused "the same behind env -u and an assignment, after set -e"
run_bash "bash -c '. \"\$1\"' _ $Q"
allowed "a bash -c string sourcing its argument, which does not post, as a command typed"
run_bash "bash -c '. \"\$1\" || exit 9; for v in A B; do printf \"%s\" \"\$v\"; done' _ $P"
refused "a bash -c string sourcing its argument, which posts, with a loop after it"
says "that refusal is the post it read, past the loop" "REFUSED: this command posts to Slack"
run_bash "r=\"\$(env -u X bash -c \\
  '. \"\$1\"; printf \"%s|%s\" \"\$?\" x' _ $P 2>&1)\""
refused "a bash -c string continued onto the next line, in a substitution, sourcing its argument, which posts"
says "that refusal is the post it read, past the backslash newline" "REFUSED: this command posts to Slack"
for form in "bash -c 'for f in \"\$@\"; do . \"\$1\"; shift; done' _ $Q $P" \
            "bash -c 'f() { . \"\$1\"; }; f $Q' _ $P"; do
  run_bash "$form"
  refused "the sources refusal is on: a positional used inside or after a loop or function is not worked out: $form"
  says "and it is refused unread: a positional used inside or after a loop or function is not worked out: $form" "a path the gate cannot work out"
done
run_bash "cd $T/sv/posts && bash hookdir.sh"
refused "the HOOK_DIR idiom run from the script's own folder, sourcing a file that posts"
run_bash "cd $T/sv/quiet && bash hookdir.sh"
allowed "the HOOK_DIR idiom run from the script's own folder, sourcing a file that does not post"
run_bash "cd $T/sv/quiet && bash twice.sh"
allowed "the set twice idiom run from the script's own folder, sourcing a file that does not post"
printf '%s\n' '#!/bin/bash' '. "$NOT_SET_2465/lib/x.sh"' > "$T/sv/quiet/unknown.sh"
printf '%s\n' '#!/bin/bash' 'source "$(some_tool --where)/x.sh"' > "$T/sv/quiet/subst.sh"
printf '%s\n' '#!/bin/bash' "$SV_ROOT" '. "${LIB_2465:-$ROOT/lib}/x.sh"' > "$T/sv/quiet/envdefault.sh"
printf '%s\n' '#!/bin/bash' "if [ -d /tmp ]; then $SV_ROOT; fi" '. "$ROOT/lib/x.sh"' > "$T/sv/quiet/onlyif.sh"
printf '%s\n' '#!/bin/bash' "setup() { $SV_ROOT; }" '. "$ROOT/lib/x.sh"' > "$T/sv/quiet/nevercalled.sh"
printf '%s\n' '#!/bin/bash' 'cd /nonexistent-2465' 'ROOT="$(pwd)"' '. "$ROOT/lib/x.sh"' > "$T/sv/quiet/cdfails.sh"
printf '%s\n' '#!/bin/bash' 'ROOT="$(cd /nonexistent-2465 && pwd)"' '. "$ROOT/lib/x.sh"' > "$T/sv/quiet/cdsubst.sh"
printf '%s\n' '#!/bin/bash' "$SV_ROOT" 'load() {' '  local p="$ROOT/lib/x.sh"' '  helper' '  . "$p"' '}' > "$T/sv/quiet/aftercall.sh"
printf '%s\n' '#!/bin/bash' "$SV_ROOT" 'load() {' '  if [ -d /tmp ]; then local p="$ROOT/lib/x.sh"; fi' '  . "$p"' '}' \
  > "$T/sv/quiet/localif.sh"
printf '%s\n' '#!/bin/bash' "$SV_ROOT" 'moved() { ROOT=/elsewhere; }' 'go() {' '  . "$ROOT/lib/x.sh"' '}' 'moved' 'go' \
  > "$T/sv/quiet/rebound.sh"
printf '%s\n' '#!/bin/bash' 'go() { local p="lib/x.sh"; . "$p"; }' 'go' > "$T/sv/quiet/relative.sh"
for shape in unknown subst envdefault onlyif nevercalled cdfails cdsubst aftercall localif rebound relative; do
  cp "$T/sv/quiet/$shape.sh" "$T/sv/posts/$shape.sh"
  run_bash "cd $T/sv/posts && bash $T/sv/posts/$shape.sh"
  refused "the sources refusal is on: a script sourcing a file whose path the gate cannot work out is not read: $shape.sh"
  says "and it is refused unread: a script sourcing a file whose path the gate cannot work out is not read: $shape.sh" "a path the gate cannot work out"
done
run_bash ". \"\$NOT_SET_2465/lib/x.sh\""
refused "the sources refusal is on: a command sourcing through a variable it did not set is not read"
says "and it is refused unread: a command sourcing through a variable it did not set is not read" "a path the gate cannot work out"
mkdir -p "$T/sv/posts/help" "$T/sv/quiet/help"
for tree in posts quiet; do
  printf '%s\n' 'num() { case "${1-}" in ""|*[!0-9]*) return 1 ;; esac; printf "%s" "$1"; }' \
    'arr() { local -a q=("" "@x"); local pr=( -name .none ); printf "%s" "${#q[@]}${pr[0]}"; }' \
    'home() { local h; h="$(eval "printf %s ~root")"; printf "%s" "$h"; }' > "$T/sv/$tree/help/prints.sh"
  printf '%s\n' 'num() { printf -v "$2" "%s" "$1"; }' > "$T/sv/$tree/help/outparam.sh"
  printf '%s\n' 'grab() { eval "$1=1"; }' > "$T/sv/$tree/help/evals.sh"
  for kind in prints outparam evals; do
    printf '%s\n' '#!/bin/bash' "$SV_ROOT" ". \"\$ROOT/help/$kind.sh\"" 'n="$(num 007)" || n=5' '. "$ROOT/lib/x.sh"' \
      > "$T/sv/$tree/past-$kind.sh"
  done
done
run_bash "bash $T/sv/quiet/past-prints.sh"
allowed "a script's variables are followed past a sourced helper that prints its result, arrays and a \$(eval) in it"
run_bash "bash $T/sv/posts/past-prints.sh"
refused "and the file sourced after it is read: one that posts is refused"
says "that refusal names the file sourced after the helper" "lib/x.sh"
for kind in outparam evals; do
  run_bash "bash $T/sv/posts/past-$kind.sh"
  refused "a script sourcing a helper that binds a name through a variable ($kind) loses its variables after it"
  says "so the file sourced next is refused unread ($kind)" "a path the gate cannot work out"
done
for tree in posts quiet; do
  printf '%s\n' '#!/bin/bash' "$SV_ROOT" ". \"$DIR/lib/hang-wait.sh\"" 'f="$1"' \
    "hang_wait '[ -s \"\$f\" ]' 0.01 || exit 1" "window_wait 1 \"[ -d /tmp ]\"; W=\$?" '. "$ROOT/lib/x.sh"' \
    > "$T/sv/$tree/hw-literal.sh"
done
run_bash "bash $T/sv/quiet/hw-literal.sh"
allowed "a script's variables are followed past lib/hang-wait.sh and its waits on written out conditions"
run_bash "bash $T/sv/posts/hw-literal.sh"
refused "and the file sourced after them is read: one that posts is refused"
says "that refusal is the post it read" "REFUSED: this command posts to Slack"
printf '%s\n' '#!/bin/bash' "$SV_ROOT" ". \"$DIR/lib/hang-wait.sh\"" \
  'wait_on() { hang_wait "[ -s x ]"; }' 'wait_on' '. "$ROOT/lib/x.sh"' > "$T/sv/posts/hw-infunc.sh"
run_bash "bash $T/sv/posts/hw-infunc.sh"
refused "a function of the script waiting on a written out condition is followed too"
printf '%s\n' '#!/bin/bash' "$SV_ROOT" ". \"$DIR/lib/hang-wait.sh\"" \
  "printf '. %q\\n hang_wait %q\\n' \"\$ROOT/x\" \"\$c\" > \"\$ROOT/env\"" '. "$ROOT/lib/x.sh"' > "$T/sv/posts/hw-printed.sh"
run_bash "bash $T/sv/posts/hw-printed.sh"
refused "a wait's name printed into a file runs nothing, so the walk goes on past it"
printf '%s\n' '#!/bin/bash' "$SV_ROOT" ". \"$DIR/lib/hang-wait.sh\"" 'check() { :; }' \
  'check "#1 window_wait ended ${w:-early}" "$r"' '. "$ROOT/lib/x.sh"' > "$T/sv/posts/hw-message.sh"
run_bash "bash $T/sv/posts/hw-message.sh"
refused "nor does its name inside a message handed to a function"
for form in 'hang_wait "$cond"' "hang_wait 'ROOT=/elsewhere'" "window_wait 1 'cd /'" "hang_wait '. ./y.sh'" \
            "hang_wait 'eval \"\$c\"'" 'trap "hang_wait x" EXIT' 'w() { hang_wait "$@"; }; w x' 'declare -F hang_wait'; do
  printf '%s\n' '#!/bin/bash' "$SV_ROOT" ". \"$DIR/lib/hang-wait.sh\"" "$form" '. "$ROOT/lib/x.sh"' \
    > "$T/sv/posts/hw-unknown.sh"
  run_bash "bash $T/sv/posts/hw-unknown.sh"
  refused "the sources refusal is on: past a wait whose condition is not certain, the path is not worked out: $form"
  says "and it is refused unread: past a wait whose condition is not certain, the path is not worked out: $form" "a path the gate cannot work out"
done
for helper in whole-number.sh disk-clean-units.sh suite-isolation.sh push-scope.sh full-run-slot.sh \
              disk-clean-predicates.sh mods-replaced.sh hang-wait.sh; do
  for tree in posts quiet; do
    printf '%s\n' '#!/bin/bash' "$SV_ROOT" ". \"$DIR/lib/$helper\"" '. "$ROOT/lib/x.sh"' > "$T/sv/$tree/real-$helper"
  done
  run_bash "bash $T/sv/quiet/real-$helper"
  allowed "a script's variables are followed past the real lib/$helper"
  run_bash "bash $T/sv/posts/real-$helper"
  refused "and the file sourced after lib/$helper is read: one that posts is refused"
done
printf '%s\n' 'import runpy, sys' 'runpy.run_path(sys.argv[1])' > "$T/ds/runner.py"
printf '%s\n' 'import urllib.request' 'urllib.request.urlopen("https://slack.com/api/chat.postMessage")' > "$T/ds/job.txt"
run_bash "python3 $T/ds/runner.py $T/ds/job.txt"
refused "a Python script that runs the file it is handed, which posts"
run_bash "python3 $T/ds/count.py $T/alert.py"
allowed "a script file handed to a script that only reads it is its argument, not code it runs"
run_bash "python3 $T/ds/runner.py $T/alert.py"
refused "a script file handed to a script that runs what it is handed is still read"
says "that refusal names the runner and the file it is handed" "the script $T/ds/runner.py"
{ printf '%s\n' '#!/usr/bin/env node'; cat "$T/ds/post.mjs"; } > "$T/ds/post-direct.mjs"
{ printf '%s\n' '#!/usr/bin/env node'; cat "$T/ds/post.mjs"; } > "$T/ds/post-node"
{ printf '%s\n' '#!/usr/bin/env python3'; cat "$T/ds/post.py"; } > "$T/ds/post-python"
{ printf '%s\n' '#!/usr/bin/env node'; cat "$T/ds/titles.js"; } > "$T/ds/titles-direct"
{ printf '%s\n' '#!/usr/bin/env python3'; cat "$T/ds/count.py"; } > "$T/ds/count-direct"
chmod +x "$T/ds/post-direct.mjs" "$T/ds/post-node" "$T/ds/post-python" "$T/ds/titles-direct" "$T/ds/count-direct"
for runs in "$T/ds/post-direct.mjs $T/ds/msg.json" "cd $T/ds && ./post-direct.mjs msg.json" \
  "$T/ds/post-node $T/ds/msg.json" "cd $T/ds && ./post-python msg.json"; do
  run_bash "$runs"
  refused "a sending script run by its own path, handed a data file naming the endpoint: $runs"
  says "that refusal names the data file, run as: $runs" "msg.json"
done
run_bash "node $T/ds/post-node $T/ds/msg.json"
refused "the extensionless node script through node, handed a data file naming the endpoint"
for reads in "$T/ds/titles-direct $T/ds/issues.json" "cd $T/ds && ./count-direct session.jsonl"; do
  run_bash "$reads"
  allowed "a script run by its own path reading a data file that names an endpoint: $reads"
done
cp /bin/cat "$T/ds/cat-bin"
run_bash "cd $T/ds && ./cat-bin session.jsonl"
allowed "a compiled program run by its own path over a data file that names an endpoint"

echo
sdg_harness_result
