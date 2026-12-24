#!/bin/bash
# The scope-modes mod reads whether a `gh api` call is GraphQL in ONE place, graphqlCall in mod-kit's
# hooks/apimerge.ts, which the mod keeps a copy of at hooks/mod-kit/apimerge.ts (claude-config#4649),
# and this suite fails on the next copy written by hand.
#
# A call sent to /graphql, to the whole address, to either with a query string, or to a placeholder
# gh fills in reaches the same place as one sent to the bare word, and a judge that tests the
# address its own way reads only the spellings it thought of. The address word stands on one line,
# the one that declares GITHUB_GRAPHQL, and every judge asks graphqlCall.
#
# What is read: every line of the mod's hooks, its copies of mod-kit's files among them, comments
# taken out by tools/lib/ts_source.py as the other mod scans do, so a comment or a sentence naming
# GraphQL is no copy. A line is a copy when it holds the address word:
#   - as a text of its own in any quotes: the word, or a path ending in it, with or without a
#     slash, query mark or hash after;
#   - anchored in a pattern: ^graphql, graphql$, graphql\b;
#   - elsewhere in a pattern: right after an escaped slash, a |, a (?: or a closing bracket, or
#     starting a pattern written between slashes.
# The same word is the name apiMerges gives a merge sent by a GraphQL document, its `by`. That is no
# address, so two texts are taken out of a line before it is read, and whatever else the line holds
# is read as before: `.by === 'graphql'` and `.by !== 'graphql'`, where a judge asks how a merge was
# sent, in any file; and `by: 'graphql'`, where a merge is given that name, in the home file alone.
# A merge given the name in any other file is a judge reading a merge by hand, and is a copy.
# What it does not follow: a copy that takes the word from a constant of another name, builds it at
# run time, or writes it in a pattern some other way (first in a plain capture group, inside a
# character class, or handed to RegExp as text holding more than the word).
#
# Each spelling planted below is seen named by its file and line, and a mod whose home line is gone
# is counted as that, where the scan would otherwise guard nothing.
# Run at the opening check whenever a branch changes a file under payload/mods, which this suite
# reads whole without naming the file changed (lib/pr-opening-check.sh, claude-config#5482).
OPENING_CHECK_WHEN_CHANGED="payload/mods/"
set -u
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$DIR/.." && pwd)"
. "$ROOT/payload/hooks/lib/suite-deadline.sh" || {
  echo "FAIL: $(basename "$0"): lib/suite-deadline.sh is missing, so this suite cannot bound its own wall clock. Refusing to run unbounded."
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
}
suite_deadline_arm || exit $?
pass=0; fail=0
check(){   # $1 = name  $2 = "ok" or the evidence of failure
  if [ "$2" = ok ]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1: $2"; fi
}

if ! command -v python3 >/dev/null 2>&1; then
  echo "FAIL: python3 is not installed, so the mod's source could not be read"
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
fi
TS_SOURCE="$ROOT/tools/lib/ts_source.py"
MOD=scope-modes
HOME_FILE=hooks/mod-kit/apimerge.ts
HOME_LINE='const GITHUB_GRAPHQL = '
# How a merge was sent, asked of apiMerges' result and given in its file: the word is no address there.
BY_ASKED="\\.by [!=]== 'graphql'"
BY_GIVEN="(^|[^[:alnum:]_.])by: 'graphql'"
Q="['\"\`]"
LITERAL="${Q}([^'\"\` ]*/)?graphql[/?#]?${Q}"
ANCHORED='\^(\\?/)*\??graphql|graphql(\\?/)?\??\$|graphql\\b'
# In a pattern with no anchor beside it: after \/, |, (?: or ), or first between the slashes of a
# pattern, which opens after an operator, a bracket or a space and never after a quote or a letter.
IN_PATTERN='(\\/|\||\(\?:|\))graphql|(^|[=(,:!&|?{;[:space:]])/graphql'
COPY="$LITERAL|$ANCHORED|$IN_PATTERN"

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

# scan <mods dir> <work dir>: prints one line per copy, as <file>:<line>:<text>, then a last line
# `home=<n>` counting the lines that declare the address. Exit 0 read, 2 the source could not be read.
scan(){
  local mods="$1" work="$2" hits
  mkdir -p "$work"
  python3 -I "$TS_SOURCE" strip-hooks "$mods" "$work" >"$work.log" 2>&1 || return 2
  [ -f "$work/$MOD/$HOME_FILE" ] || return 2
  # Each line found is read again with the two `by` texts taken out, as <file>:<line>:<text>. The
  # colon before the text stands where the line's start did, which IN_PATTERN reads the same way.
  hits="$(cd "$work/$MOD" && grep -rnEi --include='*.ts' --include='*.tsx' -- "$COPY" hooks 2>/dev/null \
    | sed -E -e "s/$BY_ASKED/.by/g" -e "\\|^$HOME_FILE:[0-9]+:| s/$BY_GIVEN/\\1by/g" \
    | grep -Ei -- "$COPY")"
  printf '%s\n' "$hits" | grep -vE "^$HOME_FILE:[0-9]+:$HOME_LINE" | grep -v '^$'
  printf 'home=%s\n' "$(printf '%s\n' "$hits" | grep -cE "^$HOME_FILE:[0-9]+:$HOME_LINE")"
  return 0
}

# ---- the real mod ------------------------------------------------------------------------------
out="$(scan "$ROOT/payload/mods" "$TMP/real")"; rc=$?
copies="$(printf '%s\n' "$out" | grep -v '^home=')"
if [ "$rc" -ne 0 ]; then
  check "the mod's hooks were read" "the reader exited $rc: $(cat "$TMP/real.log" 2>/dev/null)"
else
  [ -z "$copies" ] && check "no line of the mod's hooks tests an address against the word but graphqlCall's own" ok \
    || check "no line of the mod's hooks tests an address against the word but graphqlCall's own" "ask graphqlCall from $HOME_FILE instead, at: $copies"
  [ "$(printf '%s\n' "$out" | grep '^home=')" = "home=1" ] && check "the address word stands on one line, the one that declares GITHUB_GRAPHQL" ok \
    || check "the address word stands on one line, the one that declares GITHUB_GRAPHQL" "$(printf '%s\n' "$out" | grep '^home=') in $HOME_FILE, so this scan no longer knows the line it leaves alone"
  # Each judge asks the one reader: a reader no judge calls guards nothing.
  for f in hooks/nobuild.ts hooks/mergedeploy.ts hooks/nightbans.ts; do
    n="$(grep -cE '= graphqlCall\(' "$TMP/real/$MOD/$f" 2>/dev/null)"
    [ "${n:-0}" -ge 1 ] && check "$f asks graphqlCall" ok || check "$f asks graphqlCall" "it calls it ${n:-0} times"
  done
fi

# ---- seen to fail ------------------------------------------------------------------------------
# fixture <name> <planted line> [file]: the real mod's home file and one more hooks file holding the
# line, hooks/planted.ts unless another is named.
fixture(){
  local at="$TMP/$1/mods/$MOD" into="${3:-hooks/planted.ts}"
  mkdir -p "$at/$(dirname "$HOME_FILE")" "$at/$(dirname "$into")" "$at/.claude-plugin"
  cp "$ROOT/payload/mods/$MOD/.claude-plugin/plugin.json" "$at/.claude-plugin/plugin.json"
  cp "$ROOT/payload/mods/$MOD/$HOME_FILE" "$at/$HOME_FILE"
  printf '%s\n' 'export const judge = (endpoint: string, ep: string): boolean => {' "  $2" '  return false' '}' > "$at/$into"
}
n=0
while IFS= read -r planted; do
  [ -n "$planted" ] || continue
  n=$((n + 1))
  fixture "copy$n" "$planted"
  out="$(scan "$TMP/copy$n/mods" "$TMP/copy$n/work")"; rc=$?
  case "$rc:$out" in
    0:hooks/planted.ts:2:*home=1) check "a copy is named by its file and line: $planted" ok ;;
    *) check "a copy is named by its file and line: $planted" "exit=$rc out=$out" ;;
  esac
done <<'PLANTED'
if (endpoint === 'graphql') {
if (endpoint === 'graphql') return true
if (ep === 'graphql') {
if (ep == "graphql") return true
if (endpoint !== `graphql`) return true
if (['graphql', '/graphql'].includes(endpoint)) return true
if (endpoint.endsWith('/graphql')) return true
if (endpoint.startsWith('https://api.github.com/graphql?')) return true
if (/^\/?graphql$/.test(ep)) return true
if (/(?:^|\/)graphql\b/.test(ep)) return true
if (/(?:^|\/)graphql(?:\/|$)/.test(ep)) return true
if (/graphql/i.test(ep)) return true
if (/\/graphql(?:[?#]|$)/.test(endpoint)) return true
if (/^(?:user|graphql)/.test(ep)) return true
if (/(?:graphql|user)\/x/.test(ep)) return true
if (m.by === 'graphql' && endpoint === 'graphql') return true
out.push({ by: 'graphql', address: 'sure', isRead: true })
PLANTED
[ "$n" -eq 17 ] && check "every planted copy was tried" ok || check "every planted copy was tried" "$n of 17"

# A copy is named wherever in the mod's hooks it stands: beside the mod's copies of mod-kit's files,
# and in the home file itself on any line but the one that declares the address.
fixture kit "if (endpoint === 'graphql') return true" hooks/mod-kit/planted.ts
out="$(scan "$TMP/kit/mods" "$TMP/kit/work")"; rc=$?
case "$rc:$out" in
  0:hooks/mod-kit/planted.ts:2:*home=1) check "a copy beside the mod's copies of mod-kit's files is named" ok ;;
  *) check "a copy beside the mod's copies of mod-kit's files is named" "exit=$rc out=$out" ;;
esac
fixture inhome "if (ep === 'user') return true"
printf '%s\n' "export const second = (endpoint: string): boolean => endpoint === 'graphql'" >> "$TMP/inhome/mods/$MOD/$HOME_FILE"
out="$(scan "$TMP/inhome/mods" "$TMP/inhome/work")"; rc=$?
case "$rc:$out" in
  0:$HOME_FILE:*"endpoint === 'graphql'"*home=1) check "a second line of the home file that holds the word is a copy" ok ;;
  *) check "a second line of the home file that holds the word is a copy" "exit=$rc out=$out" ;;
esac

# What is no copy: a comment, a sentence that names GraphQL, a name holding the word, a judge asking
# how a merge was sent.
n=0
while IFS= read -r planted; do
  [ -n "$planted" ] || continue
  n=$((n + 1))
  fixture "plain$n" "$planted"
  out="$(scan "$TMP/plain$n/mods" "$TMP/plain$n/work")"; rc=$?
  [ "$rc:$out" = "0:home=1" ] && check "no copy: $planted" ok || check "no copy: $planted" "exit=$rc out=$out"
done <<'PLAIN'
// the bare word 'graphql' is one spelling of the address
if (ep === 'user') return true
const refusal = 'call the GitHub API with a GraphQL document that could not be read'
const graphqlRefusal = (query: string) => query === ''
if (endpoint.startsWith('query=@q.graphql')) return true
const said = graphqlWords(graphql, endpoint)
if (graphql !== 'sure' || graphqlCall(api) || !graphql) return true
if (/(?:^|\/)(?:issues|milestones|labels)(?:\/|$|\?)/.test(endpoint)) return true
for (const m of merges) if (m.by === 'graphql') out.push(m)
if (m.by !== 'graphql') return true
PLAIN
[ "$n" -eq 10 ] && check "every plain line was tried" ok || check "every plain line was tried" "$n of 10"

# A mod whose home line is gone: the scan says so, never that there is no copy.
fixture nohome "if (ep === 'user') return true"
sed 's/^const GITHUB_GRAPHQL = /const ADDRESS = /' "$ROOT/payload/mods/$MOD/$HOME_FILE" > "$TMP/nohome/mods/$MOD/$HOME_FILE"
out="$(scan "$TMP/nohome/mods" "$TMP/nohome/work")"; rc=$?
case "$rc:$out" in
  0:$HOME_FILE:*home=0) check "a home line under another name is a copy, and the home is counted gone" ok ;;
  *) check "a home line under another name is a copy, and the home is counted gone" "exit=$rc out=$out" ;;
esac
# A mods folder with no such mod is not read, and says so by its exit.
mkdir -p "$TMP/empty/mods"
scan "$TMP/empty/mods" "$TMP/empty/work" >/dev/null; rc=$?
[ "$rc" -eq 2 ] && check "a mods folder without the mod is not read as clean" ok || check "a mods folder without the mod is not read as clean" "exit=$rc"

printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
