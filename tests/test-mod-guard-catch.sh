#!/bin/bash
# Tests for tools/check-mod-guard-catch.sh (claude-config#3655): every hook a mod registers at
# tool.call or tool.check ends in a catch built by mod-kit's hooks/hold.ts, so a hook Claude Code
# cuts at 10 s, or one that throws, never lets the call it was judging run unsaid. Measured
# 2026-11-25 on Claude Code 2.1.332 (#3627): cut with no catch, the call ran in 6 of 6 runs.
#
# Each way a tool hook can be without that catch is built as a fixture and seen to fail (L1), by
# the state reached and never one spelling of it (L247). Then the real payload is checked, and must
# be seen to hold tool hooks at all, so a reader that reads nothing cannot pass as nothing to miss
# (L98); a real mod with its catch taken off must fail; and, where Claude Code is installed, the
# count of each mod's tool hooks is held to the one `claude plugin validate` gives, since the engine
# lists hooks by what it loads and this tool by what it can read (L96).
#
# The same for a hook before a tool call, at a submitted message, a turn's end, a subagent's end, a
# permission prompt or a refused permission that can refuse (sections 2b, 2c, 2d, 7b and 7c): each
# way it can be without a catch of the mod's own or the declared pass fails, the list of hooks owed
# one holds no entry and any entry put on it fails here, the real job watcher, is it live, scope
# modes and manual steps each fail with theirs taken off, and the real auto session name fails with
# its message hook made to block.
#
# No case writes anywhere but its own scratch folder.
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
. "$ROOT/payload/hooks/lib/wall-yardstick.sh" || { echo "FAIL: $ROOT/payload/hooks/lib/wall-yardstick.sh could not be read, so the timed row has no yardstick"; printf 'SUITE-RESULT passed=0 failed=1\n'; exit 1; }
CHECK="$ROOT/tools/check-mod-guard-catch.sh"
HOLD="$ROOT/payload/mods/mod-kit/hooks/hold.ts"
PASS="$ROOT/payload/mods/mod-kit/hooks/cutpass.ts"
pass=0; fail=0
check(){   # $1 = name  $2 = "ok" or the evidence of failure
  if [ "$2" = ok ]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1: $2"; fi
}
TMP="$(mktemp -d "${TMPDIR:-/tmp}/test-mod-guard-catch.XXXXXX")"
# One case takes read permission off a fixture, so it is put back before the folder is removed.
trap 'chmod -R u+rwx "$TMP" 2>/dev/null; rm -rf "$TMP"' EXIT

mkmod(){   # $1 = mods dir  $2 = name; the hooks module's source on standard input
  mkdir -p "$1/$2/.claude-plugin" "$1/$2/hooks/mod-kit"
  printf '{ "name": "%s", "version": "0.1.0", "description": "t" }\n' "$2" > "$1/$2/.claude-plugin/plugin.json"
  cat > "$1/$2/hooks/register.ts"
  cp "$HOLD" "$1/$2/hooks/mod-kit/hold.ts"
  [ ! -f "$PASS" ] || cp "$PASS" "$1/$2/hooks/mod-kit/cutpass.ts"
}
mkkit(){   # $1 = mods dir: a mod-kit holding the real hold.ts and cutpass.ts, which each mod's copies are held to
  mkdir -p "$1/mod-kit/.claude-plugin" "$1/mod-kit/hooks"
  printf '{ "name": "mod-kit", "version": "0.1.0", "description": "t" }\n' > "$1/mod-kit/.claude-plugin/plugin.json"
  cp "$HOLD" "$1/mod-kit/hooks/hold.ts"
  [ ! -f "$PASS" ] || cp "$PASS" "$1/mod-kit/hooks/cutpass.ts"
}
run(){ out="$(bash "$CHECK" "$1" 2>&1)"; code=$?; }
has(){ printf '%s\n' "$out" | grep -qF -- "$1"; }
named(){ printf '%s\n' "$out" | grep -F "check-mod-guard-catch: $1's hook at "; }
fails_with(){   # $1 = mod  $2 = words its line must carry  $3 = the case's name
  named "$1" | grep -qF -- "$2" && check "$3" ok || check "$3" "wanted '$2' on $1's line, got: $(named "$1") | whole run: $out"
}

[ -f "$HOLD" ] && check "mod-kit's hooks/hold.ts is where the fixtures copy it from" ok || check "mod-kit's hooks/hold.ts is where the fixtures copy it from" "no $HOLD"

# 1. Every spelling that IS the shared catch passes, and the hooks are counted.
OK="$TMP/ok"; mkkit "$OK"
mkmod "$OK" clean <<'TS'
import { cutCall, cutCheck, cutOwn, watchesOnly, withinGrace } from './mod-kit/hold.ts'
// on('tool.call', async ($, e, next) => next(e))   a registration in a comment is no hook
const note = "on('tool.check', h) is no hook inside a string"
const judge = async ($, e, next) => (e.input.bad ? { deny: 'no' } : next(e))
const look = async ($, e, next) => {
  const r = await next(e)
  return { ...r, context: [...(r.context ?? []), 'seen'] }
}
export const register = (on, reg) => {
  on('tool.call', judge).catch(($, e, next) => cutCall('the mod', e, next))
  on("tool.check", async ($, e, next) => ({ decision: 'deny', reason: 'x' })).catch(($, e, next) => cutCheck('the mod', next, {
    work: () => withinGrace(next.budget, () => ({ decision: 'deny', reason: 'again' }), () => ({ decision: 'deny', reason: 'late' })),
  }))
  on(`tool.call`, { tool: 'mine' }, async ($, e) => ({ result: 'done' })).catch(async ($, e, next) => cutOwn('the mod', next))
  on('tool.call', look).catch(watchesOnly)
  reg.on('tool.call', async ($, e, next) => next(e))
    // a comment between the registration and its catch
    .catch(watchesOnly)
  on('tool.run', async ($, e, next) => next(e)).catch(watchesOnly)
  on('tool.run' as 'tool.call', async ($, e, next) => {
    noted(e.tool_use_id)
    return next(e)
  }).catch(watchesOnly)
  on('session.start', async ($, e, next) => next(e))
}
TS
mkmod "$OK" quiet <<'TS'
export const register = on => { on('session.start', async ($, e, next) => next(e)) }
TS
# A mod's tests stand in for other mods and register hooks of their own: they are not its code.
mkdir -p "$OK/clean/tests"
printf "on('tool.call', async (\$, e, next) => next(e))\n" > "$OK/clean/tests/stand-in.test.ts"
printf "on('tool.call', async (\$, e, next) => next(e))\n" > "$OK/clean/hooks/register.test.ts"
run "$OK"
[ "$code" -eq 0 ] && check "tool hooks ending in the four shared catches pass" ok || check "tool hooks ending in the four shared catches pass" "exit $code: $out"
has "3 mods checked in $OK, 7 tool.call, tool.check and tool.run hooks read, 0 not ending in a shared catch. Hooks per mod: clean=7" \
  && check "and the mods, the hooks read and the hooks per mod are counted" ok || check "and the mods, the hooks read and the hooks per mod are counted" "$out"

# 2. Each way a tool hook is without the shared catch fails, named with its mod, file and line.
BAD="$TMP/bad"; mkkit "$BAD"
mkmod "$BAD" no-catch <<'TS'
export const register = on => {
  on('session.start', async ($, e, next) => next(e))
  on('tool.call', async ($, e, next) => (e.input.bad ? { deny: 'no' } : next(e)))
}
TS
mkmod "$BAD" no-catch-check <<'TS'
export const register = on => { on("tool.check", async ($, e, next) => ({ decision: 'ask', reason: 'sure?' })) }
TS
mkmod "$BAD" own-catch <<'TS'
export const register = on => { on('tool.call', async ($, e, next) => next(e)).catch(($, e, next) => ({ deny: 'could not check' })) }
TS
mkmod "$BAD" own-never <<'TS'
import { neverThrows } from './mod-kit/hold.ts'
export const register = on => { on('tool.check', async ($, e, next) => next(e)).catch(($, e, next) => neverThrows(() => ({ decision: 'deny', reason: 'x' }), () => ({ decision: 'deny', reason: 'x' }), { decision: 'deny', reason: 'x' })) }
TS
mkmod "$BAD" wrong-event <<'TS'
import { cutCall, cutCheck, cutOwn } from './mod-kit/hold.ts'
export const register = on => { on('tool.call', async ($, e, next) => next(e)).catch(($, e, next) => cutCheck('the mod', next)) }
TS
mkmod "$BAD" wrong-event-check <<'TS'
import { cutCall, cutCheck, cutOwn } from './mod-kit/hold.ts'
export const register = on => { on('tool.check', async ($, e, next) => next(e)).catch(($, e, next) => cutOwn('the mod', next)) }
TS
mkmod "$BAD" watcher-refuses <<'TS'
import { watchesOnly } from './mod-kit/hold.ts'
export const register = on => { on('tool.call', async ($, e, next) => (e.input.bad ? { deny: 'no' } : next(e))).catch(watchesOnly) }
TS
mkmod "$BAD" watcher-refuses-named <<'TS'
import { watchesOnly } from './mod-kit/hold.ts'
const judge = async ($, e, next) => {
  if (e.input.bad) return { decision: 'deny', reason: 'no' }
  return next(e)
}
export const register = on => { on('tool.check', judge).catch(watchesOnly) }
TS
mkmod "$BAD" watcher-answers <<'TS'
import { watchesOnly } from './mod-kit/hold.ts'
export const register = on => { on('tool.call', { tool: 'mine' }, async ($, e) => ({ result: 'done' })).catch(watchesOnly) }
TS
mkmod "$BAD" watcher-lost <<'TS'
import { watchesOnly } from './mod-kit/hold.ts'
import { judge } from './elsewhere.ts'
export const register = on => { on('tool.call', judge).catch(watchesOnly) }
TS
mkmod "$BAD" own-name <<'TS'
const cutCall = () => undefined
export const register = on => { on('tool.call', async ($, e, next) => next(e)).catch(($, e, next) => cutCall('the mod', e, next)) }
TS
mkmod "$BAD" renamed <<'TS'
import { withinGrace as cutCheck } from './mod-kit/hold.ts'
export const register = on => { on('tool.check', async ($, e, next) => next(e)).catch(($, e, next) => cutCheck('the mod', next)) }
TS
mkmod "$BAD" commented-import <<'TS'
// import { watchesOnly } from './mod-kit/hold.ts'
const watchesOnly = () => ({ result: 'ran anyway' })
export const register = on => { on('tool.call', async ($, e, next) => next(e)).catch(watchesOnly) }
TS
mkmod "$BAD" from-elsewhere <<'TS'
import { cutOwn } from './mine.ts'
export const register = on => { on('tool.call', { tool: 'mine' }, async ($, e) => ({ result: 'done' })).catch(($, e, next) => cutOwn('the mod', next)) }
TS
mkmod "$BAD" no-copy <<'TS'
import { cutCall } from './mod-kit/hold.ts'
export const register = on => { on('tool.call', async ($, e, next) => next(e)).catch(($, e, next) => cutCall('the mod', e, next)) }
TS
rm "$BAD/no-copy/hooks/mod-kit/hold.ts"
mkmod "$BAD" stale-copy <<'TS'
import { cutCall } from './mod-kit/hold.ts'
export const register = on => { on('tool.call', async ($, e, next) => next(e)).catch(($, e, next) => cutCall('the mod', e, next)) }
TS
printf 'export const cutCall = () => undefined\n' > "$BAD/stale-copy/hooks/mod-kit/hold.ts"
mkmod "$BAD" judges <<'TS'
import { cutCall } from './mod-kit/hold.ts'
export const register = on => {
  on('tool.judge', async ($, e, next) => next(e)).catch(($, e, next) => cutCall('the mod', e, next))
  on('tool.run', async ($, e, next) => next(e))
}
TS
mkmod "$BAD" run-refuses <<'TS'
import { watchesOnly, cutCall } from './mod-kit/hold.ts'
export const register = on => {
  on('tool.run', async ($, e, next) => (e.input.bad ? { deny: 'no' } : next(e))).catch(watchesOnly)
  on('tool.run', async ($, e, next) => next(e)).catch(($, e, next) => cutCall('the mod', e, next))
  on('tool.judge', async ($, e, next) => next(e)).catch(watchesOnly)
}
TS
mkmod "$BAD" run-unread <<'TS'
import { watchesOnly } from './mod-kit/hold.ts'
export const register = on => {
  on('tool.run', async ($, e, next) => judged(e) ?? next(e)).catch(watchesOnly)
  on('tool.run', async ($, e, next) => (bad(e) ? { ['deny']: 'no' } : next(e))).catch(watchesOnly)
  on('tool.run', async ($, e, next) => ({ ...(await next(e)), isEnd: true })).catch(watchesOnly)
  on('tool.run', async ($, e, next) => next({ ...e, x: 1 })).catch(watchesOnly)
  on('tool.run', async ($, e, next) => { if (bad(e)) return; return next(e) }).catch(watchesOnly)
  on('tool.run', judged).catch(watchesOnly)
  on('tool.run', async ($, e, next) => { if (e.tool_use_id) return next(e) }).catch(watchesOnly)
  on('tool.run', async ($, e, next) => { e.input.x = 1; return next(e) }).catch(watchesOnly)
  on('tool.run', async ($, e, next) => { changed(e); return next(e) }).catch(watchesOnly)
  on('tool.run', async ($, e, next) => { next(e.tool_use_id); return next(e) }).catch(watchesOnly)
  on('tool.run', async ($, e, next) => { next(e) }).catch(watchesOnly)
  on('tool.run', async ($, next, e) => next(e)).catch(watchesOnly)
  on('tool.run', { tool: 'Bash' }, async ($, e, next) => next(e)).catch(watchesOnly)
}
TS
mkmod "$BAD" named-event <<'TS'
const EVENT = 'tool.call'
export const register = on => { on(EVENT, async ($, e, next) => next(e)) }
TS
mkmod "$BAD" member <<'TS'
export const register = reg => { reg.on('tool.call', async ($, e, next) => next(e)) }
TS
mkmod "$BAD" unclosed <<'TS'
export const register = on => { on('tool.call', async ($, e, next) => { return next(e)
TS
mkmod "$BAD" second-file <<'TS'
import { more } from './more.tsx'
export const register = on => { more(on) }
TS
cat > "$BAD/second-file/hooks/more.tsx" <<'TS'
export const more = on => {

  on('tool.check', async ($, e, next) => next(e))
}
TS
run "$BAD"
[ "$code" -eq 1 ] && check "a tool hook without the shared catch fails the run" ok || check "a tool hook without the shared catch fails the run" "exit $code: $out"
fails_with no-catch "/hooks/register.ts:3: the tool.call hook has no catch" "a tool.call hook with no catch is named with its file and line"
fails_with no-catch-check "the tool.check hook has no catch" "a tool.check hook with no catch fails"
fails_with own-catch "keeps a catch of its own" "a hand written catch fails, whatever it answers"
fails_with own-never "keeps a catch of its own" "a hand written catch through neverThrows fails here too"
fails_with wrong-event "answers through cutCheck, which answers in another event's shape: use cutCall or cutOwn" "a tool.call hook caught by the check's catch fails"
fails_with wrong-event-check "answers through cutOwn, which answers in another event's shape: use cutCheck" "a tool.check hook caught by a tool.call catch fails"
fails_with watcher-refuses "is declared watchesOnly and its own lines answer a refusal" "a hook declared a watcher that denies in its own lines fails"
fails_with watcher-refuses-named "is declared watchesOnly and its own lines answer a refusal" "and one whose named function decides fails, read where it is defined"
fails_with watcher-answers "is declared watchesOnly and its own lines answer the call themselves" "a hook declared a watcher that answers the call with a result fails"
fails_with watcher-lost "is declared watchesOnly and its function could not be found to read" "a hook declared a watcher whose function is not in its file fails, never passed unread"
fails_with own-name "names cutCall, which this file does not import, under that name, from ./mod-kit/hold.ts" "a function of the mod's own with the kit's name fails"
fails_with renamed "names cutCheck, which this file does not import, under that name" "another import renamed to the kit's name fails"
fails_with commented-import "names watchesOnly, which this file does not import, under that name" "an import that is commented out is no import"
fails_with from-elsewhere "names cutOwn, which this file does not import, under that name" "the kit's name imported from another file fails"
fails_with no-copy "and no such file is beside it" "a mod with no copy of hold.ts fails"
fails_with stale-copy "is not mod-kit's hooks/hold.ts byte for byte" "a mod whose hold.ts is not mod-kit's fails"
named judges | grep -F "register.ts:3:" | grep -qF "a tool.judge hook decides whether a call runs" && check "a tool.judge hook fails, since no shared catch is written for it" ok || check "a tool.judge hook fails, since no shared catch is written for it" "$(named judges)"
named judges | grep -F "register.ts:4:" | grep -qF "a tool.run hook decides whether a call runs" && check "and a tool.run hook" ok || check "and a tool.run hook" "$(named judges)"
named judges | grep -F "register.ts:4:" | grep -qF ".catch(watchesOnly)" && check "and is told how one that only watches ends" ok || check "and is told how one that only watches ends" "$(named judges)"
RUN_UNREAD="is declared watchesOnly and is not read as one that only watches"
while IFS='|' read -r line what; do
  named run-unread | grep -F "register.ts:$line:" | grep -qF "$RUN_UNREAD" && check "a tool.run hook $what fails, though it ends in watchesOnly" ok || check "a tool.run hook $what fails, though it ends in watchesOnly" "$(named run-unread)"
done <<'CASES'
3|that refuses through a helper
4|that denies under a computed key
5|that answers isEnd
6|that hands on a changed event
7|with a second return
8|whose handler is given by name
9|that answers on one path only
10|that writes to the event
11|that hands the whole event to a helper
12|that runs the call twice
13|that answers nothing
14|whose parameters are in another order
15|with a matcher
CASES
named run-refuses | grep -F "register.ts:3:" | grep -qF "$RUN_UNREAD" && check "a tool.run hook declared a watcher that denies fails" ok || check "a tool.run hook declared a watcher that denies fails" "$(named run-refuses)"
named run-refuses | grep -F "register.ts:4:" | grep -qF "a tool.run hook decides whether a call runs" && check "a tool.run hook ending in any other catch fails" ok || check "a tool.run hook ending in any other catch fails" "$(named run-refuses)"
named run-refuses | grep -F "register.ts:5:" | grep -qF "a tool.judge hook decides whether a call runs" && check "a tool.judge hook declared a watcher still fails" ok || check "a tool.judge hook declared a watcher still fails" "$(named run-refuses)"
fails_with named-event "its event is not a plain string, so whether it is a tool hook cannot be read" "a registration whose event is not a plain string fails, never passed unread"
fails_with member "the tool.call hook has no catch" "a hook registered through a member call is read as a hook"
fails_with unclosed "could not be read to its end" "a registration that never closes fails, never passed unread"
fails_with second-file "/hooks/more.tsx:3: the tool.check hook has no catch" "a hook in another file of the mod is found, named with that file and line"
has "24 mods checked in $BAD, 38 tool.call, tool.check and tool.run hooks read, 38 not ending in a shared catch" \
  && check "and the count says how many hooks do not end in a shared catch" ok || check "and the count says how many hooks do not end in a shared catch" "$(printf '%s\n' "$out" | tail -n 1)"
SHAPES="$TMP/shapes"; mkkit "$SHAPES"
HANDLER="async (\$, e, next) =>"
shape(){   # $1 = mods dir  $2 = mod  $3 = one registration, printf's %b escapes read, H for the handler's parameters
  printf "import { watchesOnly } from './mod-kit/hold.ts'\nexport const register = on => {\n%b\n}\n" "${3//H/$HANDLER}" | mkmod "$1" "$2"
}
shapes=()
while IFS='|' read -r what source; do
  shapes+=("$what")
  shape "$SHAPES" "shape-${#shapes[@]}" "$source"
done <<'CASES'
with a line end after return|on('tool.run', H {\n return\n next(e)\n}).catch(watchesOnly)
with a line end after return, under the event's cast|on('tool.run' as 'tool.call', H {\n return\n next(e)\n}).catch(watchesOnly)
that returns a string|on('tool.run', H {\n return 'refused'\n next(e)\n}).catch(watchesOnly)
that returns a template|on('tool.run', H {\n return `refused`\n next(e)\n}).catch(watchesOnly)
that returns a regex|on('tool.run', H {\n return /x/\n next(e)\n}).catch(watchesOnly)
with a line comment after return|on('tool.run', H {\n return // nothing\n next(e)\n}).catch(watchesOnly)
with a block comment holding a line end after return|on('tool.run', H {\n return /*\n*/ next(e)\n}).catch(watchesOnly)
with a comment between return and next|on('tool.run', H {\n return /**/ next(e)\n}).catch(watchesOnly)
with a carriage return after return|on('tool.run', H { return\rnext(e) }).catch(watchesOnly)
with both line ends after return|on('tool.run', H { return\r\nnext(e) }).catch(watchesOnly)
with U+2028 after return|on('tool.run', H { return\0342\0200\0250next(e) }).catch(watchesOnly)
with U+2029 after return|on('tool.run', H { return\0342\0200\0251next(e) }).catch(watchesOnly)
with a no break space after return|on('tool.run', H { return\0302\0240next(e) }).catch(watchesOnly)
whose event is a template, with a line end after return|on(`tool.run`, H {\n return\n next(e)\n}).catch(watchesOnly)
with an argument before the handler that is a regex|on('tool.run', /x/, H next(e)).catch(watchesOnly)
that answers a string for next|on('tool.run', H 'refused'\n).catch(watchesOnly)
that tags a string with next's answer|on('tool.run', H next(e)`x`).catch(watchesOnly)
that reads a member of next's answer|on('tool.run', H next(e)/x/1).catch(watchesOnly)
with a comment before its first call|on('tool.run', H {\n // note\n noted(e.tool_use_id)\n return next(e)\n}).catch(watchesOnly)
that calls a function's answer|on('tool.run', H {\n noted(e.tool_use_id)`x`\n return next(e)\n}).catch(watchesOnly)
that divides by a regex between two calls|on('tool.run', H {\n noted(e.tool_use_id) /x/\n return next(e)\n}).catch(watchesOnly)
that hands the id with a string beside it|on('tool.run', H {\n noted(e.tool_use_id 'x')\n return next(e)\n}).catch(watchesOnly)
with a string before a call|on('tool.run', H {\n 'x'\n noted(e.tool_use_id)\n return next(e)\n}).catch(watchesOnly)
with a string on a line of its own after a call|on('tool.run', H {\n noted(e.tool_use_id)\n 'x'\n return next(e)\n}).catch(watchesOnly)
with a call split over two lines|on('tool.run', H {\n noted\n (e.tool_use_id)\n return next(e)\n}).catch(watchesOnly)
with next split from its call|on('tool.run', H {\n return next\n (e)\n}).catch(watchesOnly)
with two statements on a line and nothing between|on('tool.run', H {\n noted(e.tool_use_id) return next(e)\n}).catch(watchesOnly)
with a statement after its return|on('tool.run', H {\n return next(e)\n noted(e.tool_use_id)\n}).catch(watchesOnly)
that joins two calls with in|on('tool.run', H {\n noted(e.tool_use_id)\n in(e.tool_use_id)\n return next(e)\n}).catch(watchesOnly)
that puts its return behind a condition|on('tool.run', H {\n if(e.tool_use_id)\n return next(e)\n}).catch(watchesOnly)
that evaluates the id|on('tool.run', H {\n eval(e.tool_use_id)\n return next(e)\n}).catch(watchesOnly)
that imports the id|on('tool.run', H {\n import(e.tool_use_id)\n return next(e)\n}).catch(watchesOnly)
that calls the engine with the id|on('tool.run', H {\n $(e.tool_use_id)\n return next(e)\n}).catch(watchesOnly)
whose catch is a tag on a template|on('tool.run', H next(e)).catch(watchesOnly`x`)
that is caught twice|on('tool.run', H next(e)).catch(watchesOnly).catch(() => ({ deny: 'no' }))
that is caught again behind a comment|on('tool.run', H next(e)).catch(watchesOnly) // once\n .catch(() => ({ deny: 'no' }))
that is caught again after a comment U+2028 ends|on('tool.run', H next(e)).catch(watchesOnly) // once\0342\0200\0250.catch(() => ({ deny: 'no' }))\n
CASES
shaped="$(bash "$CHECK" "$SHAPES" 2>&1)"
for i in "${!shapes[@]}"; do
  printf '%s\n' "$shaped" | grep -F "check-mod-guard-catch: shape-$((i + 1))'s hook at " | grep -qF "$RUN_UNREAD" \
    && check "a tool.run hook ${shapes[$i]} fails" ok || check "a tool.run hook ${shapes[$i]} fails" "it was not named"
done
WATCHERS="$TMP/watchers"; mkkit "$WATCHERS"
shape "$WATCHERS" watchers "on('tool.run', H next(e)).catch(watchesOnly)
on(\"tool.run\" as \"tool.call\", ($, e, next) => { return next(e); })
  .catch(watchesOnly) // watched
on('tool.run', H {
  noted(e.tool_use_id); seen(e.tool_use_id)

\treturn \t next(e)
}).catch(watchesOnly)"
watched="$(bash "$CHECK" "$WATCHERS" 2>&1)" && check "a tool.run hook that hands on the call and answers next(e) passes, however its lines are spaced" ok \
  || check "a tool.run hook that hands on the call and answers next(e) passes, however its lines are spaced" "$watched"
LONG="$TMP/long"; mkkit "$LONG"
{
  printf "import { watchesOnly } from './mod-kit/hold.ts'\nexport const register = on => {\n  on('tool.run', async (\$, e, next) => {\n"
  for _ in $(seq 17); do printf '    noted(e.tool_use_id)\n\n\n'; done
  printf '    return next(other)\n  }).catch(watchesOnly)\n}\n'
} | mkmod "$LONG" long-handler
wall_begin long-handler
long="$(bash "$CHECK" "$LONG" 2>&1)"
wall_within 20 && check "a long handler with blank lines in it is read in under 20 seconds on a quiet Mac" ok || check "a long handler with blank lines in it is read in under 20 seconds on a quiet Mac" "$WALL_SAID"
printf '%s\n' "$long" | grep -F "long-handler's hook at" | grep -qF "$RUN_UNREAD" && check "and it fails for what it returns" ok || check "and it fails for what it returns" "$long"
named mod-kit | grep -q . && check "the mod-kit fixture, which registers no tool hook, is not named" "$(named mod-kit)" || check "the mod-kit fixture, which registers no tool hook, is not named" ok

# 2b. Hooks on an event that is not a tool call (#3655, #4043): the classic check before a tool
#     call, a submitted message, a turn's end, a subagent's end, a permission prompt, a refused
#     permission. Cut with no catch, such a hook is skipped and what
#     it would have refused goes on unsaid. One that can refuse ends in a catch of the mod's own
#     through neverThrows, or in the declared pass; one that only watches is not asked.
[ -f "$PASS" ] && check "mod-kit's hooks/cutpass.ts is where the fixtures copy it from" ok || check "mod-kit's hooks/cutpass.ts is where the fixtures copy it from" "no $PASS"
other(){ printf '%s\n' "$out" | grep -F "hooks that can refuse before a tool call, at a submitted message, a turn's end, a subagent's end, a permission prompt or a refused permission"; }
ELSE="$TMP/else"; mkkit "$ELSE"
mkmod "$ELSE" stop-no-catch <<'TS'
export const register = on => {
  on('session.start', async ($, e, next) => next(e))
  on('classic.SubagentStop', async ($, e, next) => (e.agent_id ? { block: 'you still hold work' } : next(e)))
}
TS
mkmod "$ELSE" turn-no-catch <<'TS'
export const register = on => {
  on('classic.Stop', async ($, e, next) => {
    const r = await next(e)
    const block = 'a card is owed'
    return { ...r, block }
  })
}
TS
mkmod "$ELSE" prompt-no-catch <<'TS'
export const register = on => { on('classic.PermissionRequest', async ($, e, next) => (e.agent_id ? { decision: { behavior: 'deny', message: 'no' } } : next(e))) }
TS
mkmod "$ELSE" denied-no-catch <<'TS'
export const register = on => {
  on('classic.PermissionDenied', async ($, e, next) => {
    const { retry: _retry, ...rest } = await next(e)
    return rest
  })
}
TS
mkmod "$ELSE" pretool-no-catch <<'TS'
export const register = on => { on('classic.PreToolUse', async ($, e, next) => (e.input.bad ? { deny: 'no' } : next(e))) }
TS
mkmod "$ELSE" pretool-asks-no-catch <<'TS'
export const register = on => { on('classic.PreToolUse', async ($, e, next) => (e.input.odd ? { ask: 'are you sure' } : next(e))) }
TS
mkmod "$ELSE" pretool-watcher-denies <<'TS'
import { watchesOnly } from './mod-kit/hold.ts'
export const register = on => { on('classic.PreToolUse', async ($, e, next) => ({ deny: 'no' })).catch(watchesOnly) }
TS
mkmod "$ELSE" submit-no-catch <<'TS'
export const register = on => {
  on('classic.UserPromptSubmit', async ($, e, next) => {
    const r = await next(e)
    return e.prompt.includes('secret') ? { ...r, block: 'that message holds a secret' } : r
  })
}
TS
mkmod "$ELSE" plain-catch <<'TS'
export const register = on => { on('classic.SubagentStop', async ($, e, next) => ({ block: 'held' })).catch(($, e, next) => ({ block: 'could not check' })) }
TS
mkmod "$ELSE" watcher-blocks <<'TS'
import { watchesOnly } from './mod-kit/hold.ts'
export const register = on => { on('classic.Stop', async ($, e, next) => ({ block: 'held' })).catch(watchesOnly) }
TS
mkmod "$ELSE" pass-no-why <<'TS'
import { cutPasses } from './mod-kit/cutpass.ts'
export const register = on => { on('classic.Stop', async ($, e, next) => ({ block: 'held' })).catch(() => cutPasses('  ')) }
TS
mkmod "$ELSE" pass-own-name <<'TS'
const cutPasses = why => undefined
export const register = on => { on('classic.Stop', async ($, e, next) => ({ block: 'held' })).catch(() => cutPasses('a block here would cost a turn')) }
TS
mkmod "$ELSE" pass-stale-copy <<'TS'
import { cutPasses } from './mod-kit/cutpass.ts'
export const register = on => { on('classic.Stop', async ($, e, next) => ({ block: 'held' })).catch(() => cutPasses('a block here would cost a turn')) }
TS
printf '\n// changed\n' >> "$ELSE/pass-stale-copy/hooks/mod-kit/cutpass.ts"
mkmod "$ELSE" never-own-name <<'TS'
const neverThrows = work => work()
export const register = on => { on('classic.PermissionRequest', async ($, e, next) => ({ decision: { behavior: 'deny' } })).catch(($, e, next) => neverThrows(() => undefined)) }
TS
mkmod "$ELSE" named-lost <<'TS'
import { holdTurn } from './elsewhere.ts'
export const register = on => { on('classic.Stop', holdTurn) }
TS
run "$ELSE"
[ "$code" -eq 1 ] && check "a hook that can refuse on another event, with no catch, fails the run" ok || check "a hook that can refuse on another event, with no catch, fails the run" "exit $code: $out"
fails_with stop-no-catch "/hooks/register.ts:3: the classic.SubagentStop hook can refuse and has no catch" "a subagent end hook that blocks and has no catch is named with its file and line"
fails_with turn-no-catch "/hooks/register.ts:2: the classic.Stop hook can refuse and has no catch" "a turn end hook that blocks and has no catch fails, with no entry on the owed list to excuse it"
fails_with prompt-no-catch "the classic.PermissionRequest hook can refuse and has no catch" "a permission prompt hook that decides and has no catch fails"
fails_with denied-no-catch "the classic.PermissionDenied hook can refuse and has no catch" "a refused permission hook that takes a retry off and has no catch fails"
fails_with pretool-no-catch "/hooks/register.ts:1: the classic.PreToolUse hook can refuse and has no catch" "a classic PreToolUse hook that denies and has no catch fails, named with its file and line"
fails_with pretool-asks-no-catch "the classic.PreToolUse hook can refuse and has no catch" "a classic PreToolUse hook that asks and has no catch fails"
fails_with pretool-watcher-denies "is declared watchesOnly and its own lines can refuse" "a classic PreToolUse hook declared a watcher that denies fails"
fails_with submit-no-catch "/hooks/register.ts:2: the classic.UserPromptSubmit hook can refuse and has no catch" "a classic UserPromptSubmit hook that blocks a message and has no catch fails"
fails_with plain-catch "keeps a catch of its own that does not answer through neverThrows" "a hand written catch that is not through neverThrows fails"
fails_with watcher-blocks "is declared watchesOnly and its own lines can refuse" "a blocking hook declared a watcher fails"
fails_with pass-no-why "is declared to pass when cut and gives no reason" "a declared pass with no reason fails"
fails_with pass-own-name "names cutPasses, which this file does not import, under that name, from ./mod-kit/cutpass.ts" "a function of the mod's own with the declared pass's name fails"
fails_with pass-stale-copy "is not mod-kit's hooks/cutpass.ts byte for byte" "a mod whose cutpass.ts is not mod-kit's fails"
fails_with never-own-name "names neverThrows, which this file does not import, under that name, from ./mod-kit/hold.ts" "a catch through a neverThrows of the mod's own fails"
fails_with named-lost "the classic.Stop hook's function could not be found to read" "a hook on these events whose function is not in its file fails, never passed unread"

ELSEOK="$TMP/elseok"; mkkit "$ELSEOK"
mkmod "$ELSEOK" good <<'TS'
import { neverThrows, watchesOnly } from './mod-kit/hold.ts'
import { cutPasses } from './mod-kit/cutpass.ts'
// on('classic.Stop', async ($, e, next) => ({ block: 'in a comment' }))
const held = async ($, e, next) => {
  const r = await next(e)
  return r.block ? r : { ...r, block: 'a card is owed' }
}
export const register = on => {
  on('classic.Stop', held).catch(() => cutPasses('a card that cannot be made must not hold the turn'))
  on('classic.SubagentStop', async ($, e, next) => (e.agent_id ? { block: 'held' } : next(e))).catch(($, e, next) => next.called ? next(e) : neverThrows(() => ({ block: 'could not check' }), () => undefined, undefined))
  on('classic.PermissionRequest', async ($, e, next) => (e.agent_id ? { decision: { behavior: 'deny', message: 'no' } } : next(e)))
    .catch(async ($, e, next) => neverThrows(() => undefined, () => undefined, undefined))
  on('classic.PermissionDenied', async ($, e, next) => next(e))
  on('classic.Stop', async ($, e, next) => next(e)).catch(watchesOnly)
  on('classic.StopFailure', async ($, e, next) => ({ block: 'not one of the events read' }))
  on('classic.PreToolUse', async ($, e, next) => (e.input.bad ? { deny: 'no' } : next(e))).catch(($, e, next) => next.called ? next(e) : neverThrows(() => ({ deny: 'could not check' }), () => undefined, undefined))
  on('classic.PreToolUse', async ($, e, next) => ({ ...(await next(e)), additionalContext: ['seen'] }))
  on('classic.UserPromptSubmit', async ($, e, next) => ({ ...(await next(e)), preventContinuation: true })).catch(() => cutPasses('a message is never held because this check failed'))
  on('classic.UserPromptSubmit', async ($, e, next) => ({ ...(await next(e)), sessionTitle: 'named' }))
}
TS
run "$ELSEOK"
[ "$code" -eq 0 ] && check "hooks on the other events ending in a catch through neverThrows or the declared pass pass, and watchers are not asked" ok \
  || check "hooks on the other events ending in a catch through neverThrows or the declared pass pass, and watchers are not asked" "exit $code: $out"
other | grep -qF "5 hooks that can refuse before a tool call, at a submitted message, a turn's end, a subagent's end, a permission prompt or a refused permission read: 3 ending in a catch of the mod's own, 2 declared to pass when cut, 0 owed a catch, 0 with none of those." \
  && check "and those hooks are counted by what each ends in" ok || check "and those hooks are counted by what each ends in" "$out"

# 2c. The hooks owed a catch (#3655). The list is inside the check and holds no entry: the four it
#     was written with, whose files open pull requests were rewriting then, each ends in its catch.
#     So those four hooks, bare, each fail. What an entry does is still the check's own code, and it
#     is held on a copy of the check whose list has the four planted back: an entry excuses one
#     bare hook, an entry whose hook has a catch fails, and so does an entry with no such hook.
owed_mods(){   # $1 = mods dir  $2 = scope modes' turn end registration
  mkkit "$1"
  mkmod "$1" scope-modes <<TS
import { neverThrows } from './mod-kit/hold.ts'
export const register = on => {
  $2
  on('classic.PermissionRequest', async (\$, e, next) => ({ decision: { behavior: 'allow' } }))
  on('classic.PermissionDenied', async (\$, e, next) => {
    const { retry: _retry, ...rest } = await next(e)
    return rest
  })
}
TS
  mkmod "$1" manual-steps <<'TS'
export const register = on => { on('classic.Stop', async ($, e, next) => ({ block: 'a step is left in prose' })) }
TS
}
OWED="$TMP/owed"
owed_mods "$OWED" "on('classic.Stop', async (\$, e, next) => ({ block: 'winding down' }))"
run "$OWED"
[ "$code" -eq 1 ] && named manual-steps | grep -qF "the classic.Stop hook can refuse and has no catch" \
  && named scope-modes | grep -qF "the classic.Stop hook can refuse and has no catch" \
  && named scope-modes | grep -qF "the classic.PermissionRequest hook can refuse and has no catch" \
  && named scope-modes | grep -qF "the classic.PermissionDenied hook can refuse and has no catch" \
  && check "with no entry on the owed list, each of the four hooks it was written with fails with no catch" ok \
  || check "with no entry on the owed list, each of the four hooks it was written with fails with no catch" "exit $code: $out"
other | grep -qF "0 owed a catch, 4 with none of those." \
  && check "and none of them is counted as owed" ok || check "and none of them is counted as owed" "$out"
# The copy with the four planted back. The plant is read back through the copy's own owed-list, so
# a line that was not found, which plants nothing and says nothing, fails here.
PLANTED="$TMP/planted"; mkdir -p "$PLANTED/lib"
cp "$CHECK" "$PLANTED/check-mod-guard-catch.sh"
sed 's/^CATCH_OWED = ()$/CATCH_OWED = (("manual-steps", "classic.Stop", "#3655"), ("scope-modes", "classic.PermissionDenied", "#3655"), ("scope-modes", "classic.PermissionRequest", "#3655"), ("scope-modes", "classic.Stop", "#3655"))/' "$ROOT/tools/lib/ts_source.py" > "$PLANTED/lib/ts_source.py"
planted="$(python3 -I "$PLANTED/lib/ts_source.py" owed-list 2>&1)"
[ "$planted" = $'manual-steps\tclassic.Stop\t#3655\nscope-modes\tclassic.PermissionDenied\t#3655\nscope-modes\tclassic.PermissionRequest\t#3655\nscope-modes\tclassic.Stop\t#3655\nentries\t4' ] \
  && check "the four entries were planted in a copy of the check, read back through its own list" ok \
  || check "the four entries were planted in a copy of the check, read back through its own list" "the copy's list reads: $planted"
run_planted(){ out="$(bash "$PLANTED/check-mod-guard-catch.sh" "$1" 2>&1)"; code=$?; }
run_planted "$OWED"
[ "$code" -eq 0 ] && check "with the four entries planted, the four hooks pass with no catch" ok || check "with the four entries planted, the four hooks pass with no catch" "exit $code: $out"
other | grep -qF "4 owed a catch (#3655: manual-steps classic.Stop, scope-modes classic.PermissionDenied, scope-modes classic.PermissionRequest, scope-modes classic.Stop)" \
  && check "and each is named as owed, never counted as caught" ok || check "and each is named as owed, never counted as caught" "$out"
PAID="$TMP/paid"
owed_mods "$PAID" "on('classic.Stop', async (\$, e, next) => ({ block: 'winding down' })).catch((\$, e, next) => neverThrows(() => undefined, () => undefined, undefined))"
run_planted "$PAID"
[ "$code" -eq 1 ] && has "check-mod-guard-catch: scope-modes's hook at /hooks/register.ts:3: the classic.Stop hook is on the list of hooks owed a catch (#3655) and ends in one: take its entry off CATCH_OWED in tools/lib/ts_source.py" \
  && check "an entry whose hook already ends in a catch fails, so an entry cannot outlive the catch it waited for" ok || check "an entry whose hook already ends in a catch fails, so an entry cannot outlive the catch it waited for" "exit $code: $out"
BESIDE="$TMP/beside"
owed_mods "$BESIDE" "on('classic.Stop', async (\$, e, next) => ({ block: 'winding down' })).catch((\$, e, next) => neverThrows(() => undefined, () => undefined, undefined))
  on('classic.Stop', async (\$, e, next) => ({ block: 'a second one' }))"
run_planted "$BESIDE"
[ "$code" -eq 1 ] && has "check-mod-guard-catch: scope-modes's hook at /hooks/register.ts:3: this classic.Stop hook ends in a catch, and the entry on the list of hooks owed a catch (#3655) still excuses the mod's classic.Stop hook at hooks/register.ts:4, which has none: give that hook a catch too, then take the entry off CATCH_OWED in tools/lib/ts_source.py" \
  && check "a caught hook beside the bare one its entry excuses fails, in words naming the bare hook as the one still owed" ok \
  || check "a caught hook beside the bare one its entry excuses fails, in words naming the bare hook as the one still owed" "exit $code: $out"
! has "ends in one: take its entry off" && other | grep -qF "4 owed a catch" \
  && check "and nothing there says to take off an entry that still excuses a hook" ok || check "and nothing there says to take off an entry that still excuses a hook" "$out"
GONE="$TMP/gone"
owed_mods "$GONE" "on('classic.Stop', async (\$, e, next) => next(e))"
run_planted "$GONE"
[ "$code" -eq 1 ] && has "check-mod-guard-catch: scope-modes: CATCH_OWED in tools/lib/ts_source.py lists its classic.Stop hook as owed a catch (#3655), and it has no hook on that event that can refuse and has no catch: take the entry off" \
  && check "an entry with no such hook left fails too" ok || check "an entry with no such hook left fails too" "exit $code: $out"
TWICE="$TMP/twice"
owed_mods "$TWICE" "on('classic.Stop', async (\$, e, next) => ({ block: 'winding down' })); on('classic.Stop', async (\$, e, next) => ({ block: 'a second one' }))"
run_planted "$TWICE"
[ "$code" -eq 1 ] && named scope-modes | grep -qF "the classic.Stop hook can refuse and has no catch" \
  && check "an entry excuses one hook, so a second bare hook on the same event fails" ok || check "an entry excuses one hook, so a second bare hook on the same event fails" "exit $code: $out"
ELSEWHERE="$TMP/elsewhere"
owed_mods "$ELSEWHERE" "on('classic.Stop', async (\$, e, next) => ({ block: 'winding down' }))"
mkmod "$ELSEWHERE" manual-steps <<'TS'
export const register = on => {
  on('classic.Stop', async ($, e, next) => ({ block: 'a step is left in prose' }))
  on('classic.PermissionRequest', async ($, e, next) => ({ decision: { behavior: 'deny', message: 'no' } }))
}
TS
run_planted "$ELSEWHERE"
[ "$code" -eq 1 ] && named manual-steps | grep -qF "the classic.PermissionRequest hook can refuse and has no catch" && other | grep -qF "4 owed a catch" \
  && check "an entry excuses only its own event, so a bare hook of the same mod on another of the events fails, and the entry's own hook is still excused" ok \
  || check "an entry excuses only its own event, so a bare hook of the same mod on another of the events fails, and the entry's own hook is still excused" "exit $code: $out"

# 2d. The owed list holds no entry (#3655). Every hook it was written with ends in its catch, so an
#     entry now is a new exemption from the rule, which is Dan's to sign off: any entry fails here,
#     whichever mod and event it names and whether or not that mod has such a hook. A run of the
#     check cannot hold this, since an entry beside a bare hook passes it, as 2c shows.
owed_pin(){   # $1 = the list as owed-list prints it; one line for each fault, nothing for a list read whole that holds no entry
  local mod event rest counted="" entries=0
  while IFS=$'\t' read -r mod event rest; do
    [ -n "$mod" ] || continue
    if [ "$mod" = entries ]; then counted="$event"; continue; fi
    entries=$((entries + 1))
    echo "$mod $event is on the list of hooks owed a catch, which holds no entry"
  done <<EOF
$1
EOF
  [ "$counted" = "$entries" ] || echo "the list's last line counts '${counted:-nothing}' entries and $entries were printed, so it was not read whole"
}
# The real list, whole, as the library itself prints it, whichever mods a run reads.
if listed="$(python3 -I "$ROOT/tools/lib/ts_source.py" owed-list 2>&1)"; then
  pinned="$(owed_pin "$listed")"
  [ -z "$pinned" ] && check "the real owed list holds no entry" ok || check "the real owed list holds no entry" "$pinned"
  # And the check's own count on the real mods, which is the list as a run applies it.
  run "$ROOT/payload/mods"
  said="$(other | sed -n 's/.*, \([0-9][0-9]*\) owed a catch.*/\1/p')"
  [ "$said" = 0 ] && check "and the check excuses no hook on the real mods" ok \
    || check "and the check excuses no hook on the real mods" "the check excused '${said:-unread}': $(other)"
else
  check "the real owed list holds no entry" "the list could not be read: $listed"
fi
# Each entry the list was written with, put back alone, and one for another mod's hook.
for entry in "manual-steps classic.Stop" "scope-modes classic.PermissionDenied" "scope-modes classic.PermissionRequest" "scope-modes classic.Stop" "handoff classic.Stop"; do
  pinned="$(owed_pin "$(printf '%s\t%s\t#3655\nentries\t1' "${entry% *}" "${entry#* }")")"
  [ "$pinned" = "$entry is on the list of hooks owed a catch, which holds no entry" ] && check "an entry for $entry put on the list is named" ok \
    || check "an entry for $entry put on the list is named" "the pin said: '$pinned'"
done
# The library's own print of a list holding entries, from the copy 2c planted them in.
[ "$(owed_pin "$planted" | grep -c "is on the list of hooks owed a catch, which holds no entry")" -eq 4 ] \
  && check "and the four planted in the copy of the check are each named from that copy's own print of its list" ok \
  || check "and the four planted in the copy of the check are each named from that copy's own print of its list" "the pin said: '$(owed_pin "$planted")'"
pinned="$(owed_pin $'entries\t0')"
[ -z "$pinned" ] && check "a list read whole that holds no entry passes" ok || check "a list read whole that holds no entry passes" "the pin said: '$pinned'"
pinned="$(owed_pin "")"
[ "$pinned" = "the list's last line counts 'nothing' entries and 0 were printed, so it was not read whole" ] && check "a list that printed nothing is not read as one holding no entry" ok \
  || check "a list that printed nothing is not read as one holding no entry" "the pin said: '$pinned'"

# 3. With no mod-kit in the folder a copy cannot be held to it, and the run says so rather than
#    reading as a full check.
LONE="$TMP/lone"
mkmod "$LONE" alone <<'TS'
import { cutCall } from './mod-kit/hold.ts'
export const register = on => { on('tool.call', async ($, e, next) => next(e)).catch(($, e, next) => cutCall('the mod', e, next)) }
TS
run "$LONE"
[ "$code" -eq 0 ] && has "no mod-kit in $LONE, so each mod's copy of hold.ts was only seen to exist" \
  && check "a folder with no mod-kit says its copies were not held to it" ok || check "a folder with no mod-kit says its copies were not held to it" "exit $code: $out"

# 4. A mod that cannot be read fails, with words, and is never counted as having no tool hooks.
if [ "$(id -u)" -ne 0 ]; then
  DARK="$TMP/dark"; mkkit "$DARK"
  mkmod "$DARK" unreadable <<'TS'
export const register = on => { on('tool.call', async ($, e, next) => next(e)) }
TS
  chmod 000 "$DARK/unreadable/hooks/register.ts"
  run "$DARK"
  chmod 600 "$DARK/unreadable/hooks/register.ts"
  [ "$code" -eq 1 ] && has "check-mod-guard-catch: unreadable's hooks could not be read, so whether each tool hook ends in a shared catch is not known" \
    && check "a mod whose source cannot be read fails the run, said in words" ok || check "a mod whose source cannot be read fails the run, said in words" "exit $code: $out"
else
  echo "SUITE-PART-UNMEASURED the guard catch check's case of a source file this user may not read: this suite is running as root, which may read them all"
fi

# 5. A folder that is not there, and one holding no mod, are each refused with their own exit code.
run "$TMP/absent"
[ "$code" -eq 2 ] && has "is not a folder, so nothing was checked" && check "a mods folder that does not exist exits 2" ok || check "a mods folder that does not exist exits 2" "exit $code: $out"
mkdir -p "$TMP/empty/not-a-mod"
run "$TMP/empty"
[ "$code" -eq 2 ] && has "no mod (a folder with .claude-plugin/plugin.json)" && check "a folder holding no mod exits 2, never a pass over nothing" ok || check "a folder holding no mod exits 2, never a pass over nothing" "exit $code: $out"

# 6. The real mods: every tool hook ends in a shared catch, and there ARE tool hooks to read.
if [ -d "$ROOT/payload/mods" ]; then
  run "$ROOT/payload/mods"
  [ "$code" -eq 0 ] && check "every tool.call, tool.check and tool.run hook in payload/mods ends in a shared catch" ok \
    || check "every tool.call, tool.check and tool.run hook in payload/mods ends in a shared catch" "exit $code: $out"
  real="$out"
  hooks="$(printf '%s\n' "$real" | sed -n 's/.* mods checked in .*, \([0-9][0-9]*\) tool\.call, tool\.check and tool\.run hooks read, .*/\1/p')"
  [ "${hooks:-0}" -ge 17 ] && check "and the reader found the mods' tool hooks (at least the 17 the guards had on 2026-11-25)" ok \
    || check "and the reader found the mods' tool hooks (at least the 17 the guards had on 2026-11-25)" "read '${hooks:-nothing}': $real"
  for guard in area-check ask-before-saving collision-guard design-round-guard keystroke-guard picker-manners scope-modes secret-guard style-check; do
    case "$real" in *" $guard="[1-9]*) check "and $guard's tool hooks are among them" ok ;; *) check "and $guard's tool hooks are among them" "$real" ;; esac
  done

  # 7. A real mod with its catch taken off fails: the check is seen to fail on the code it guards.
  PLANT="$TMP/plant"; mkdir -p "$PLANT"
  cp -R "$ROOT/payload/mods/mod-kit" "$PLANT/mod-kit"
  cp -R "$ROOT/payload/mods/style-check" "$PLANT/style-check"
  before="$(grep -c "\.catch((\$, e, next) => cutCall('the style check', e, next))" "$PLANT/style-check/hooks/register.ts")"
  sed "s/\.catch((\$, e, next) => cutCall('the style check', e, next))//" "$ROOT/payload/mods/style-check/hooks/register.ts" > "$PLANT/style-check/hooks/register.ts"
  [ "$before" -eq 1 ] && ! grep -qF "cutCall('the style check'" "$PLANT/style-check/hooks/register.ts" \
    && check "the style check's one registration catch was found and taken off the copy" ok \
    || check "the style check's one registration catch was found and taken off the copy" "found $before to take off"
  run "$PLANT"
  [ "$code" -eq 1 ] && named style-check | grep -qF "the tool.call hook has no catch, so a call it was judging runs when the hook is cut or throws" \
    && check "the real style check with its catch taken off fails the run" ok \
    || check "the real style check with its catch taken off fails the run" "exit $code: $out"

  # 7b. The hooks on the other events (#3655): the real mods hold some that can refuse, none of them
  #     ends in neither catch, and none is owed one. Then the job watcher's subagent end hook and
  #     scope modes' three hooks with their catches taken off, and is it live's and manual steps'
  #     turn end hooks with their declared pass taken off, each fail.
  line="$(printf '%s\n' "$real" | grep -F "hooks that can refuse before a tool call, at a submitted message, a turn's end, a subagent's end, a permission prompt or a refused permission read")"
  own="$(printf '%s\n' "$line" | sed -n "s/.* read: \([0-9][0-9]*\) ending in a catch of the mod's own, .*/\1/p")"
  declared="$(printf '%s\n' "$line" | sed -n "s/.*, \([0-9][0-9]*\) declared to pass when cut, .*/\1/p")"
  owed="$(printf '%s\n' "$line" | sed -n "s/.*, \([0-9][0-9]*\) owed a catch.*/\1/p")"
  [ "${own:-0}" -ge 5 ] && [ "${declared:-0}" -ge 2 ] && check "the reader found the mods' refusing hooks on the other events (the job watcher's two catches and scope modes' three, is it live's declared pass and manual steps')" ok \
    || check "the reader found the mods' refusing hooks on the other events (the job watcher's two catches and scope modes' three, is it live's declared pass and manual steps')" "read '$line'"
  case "$line" in *", 0 with none of those.") check "and none of them ends in neither catch" ok ;; *) check "and none of them ends in neither catch" "$line" ;; esac
  [ "$owed" = 0 ] && check "and none of them is owed a catch" ok || check "and none of them is owed a catch" "owed '${owed:-unread}': $line"
  BARE="$TMP/bare"; mkdir -p "$BARE/scope-modes" "$BARE/manual-steps"
  cp -R "$ROOT/payload/mods/mod-kit" "$BARE/mod-kit"
  cp -R "$ROOT/payload/mods/job-watcher" "$BARE/job-watcher"
  cp -R "$ROOT/payload/mods/is-it-live" "$BARE/is-it-live"
  # The check reads a mod's manifest and its hooks, so those two folders are the whole copy.
  cp -R "$ROOT/payload/mods/scope-modes/.claude-plugin" "$ROOT/payload/mods/scope-modes/hooks" "$BARE/scope-modes/"
  cp -R "$ROOT/payload/mods/manual-steps/.claude-plugin" "$ROOT/payload/mods/manual-steps/hooks" "$BARE/manual-steps/"
  sed 's/^  })\.catch((\$, e, next) => next\.called ? next(e) : neverThrows(() => stopCut(.*$/  })/' "$ROOT/payload/mods/job-watcher/hooks/register.ts" > "$BARE/job-watcher/hooks/register.ts"
  sed 's/^  })\.catch(() => cutPasses(.*$/  })/' "$ROOT/payload/mods/is-it-live/hooks/register.ts" > "$BARE/is-it-live/hooks/register.ts"
  sed -e 's/^  })\.catch((\$, e, next) => next\.called ? next(e) : neverThrows(() => stopCut(.*$/  })/' \
    -e 's/^  })\.catch((\$, e, next) => next\.called ? next(e) : neverThrows(() => promptCut(.*$/  })/' \
    -e 's/^  })\.catch((\$, e, next) => neverThrows(() => withinGrace(next\.budget, () => deniedCut(.*$/  })/' "$ROOT/payload/mods/scope-modes/hooks/register.ts" > "$BARE/scope-modes/hooks/register.ts"
  sed 's/^  })\.catch(() => cutPasses(.*$/  })/' "$ROOT/payload/mods/manual-steps/hooks/register.tsx" > "$BARE/manual-steps/hooks/register.tsx"
  taken=ok
  for catch in 'neverThrows(() => stopCut($, next.error)' 'neverThrows(() => promptCut($, e, next.error)' 'neverThrows(() => withinGrace(next.budget, () => deniedCut($, e, next)'; do
    [ "$(grep -cF -- "$catch" "$ROOT/payload/mods/scope-modes/hooks/register.ts")" -eq 1 ] && ! grep -qF -- "$catch" "$BARE/scope-modes/hooks/register.ts" || taken="$catch was not found once, or is still there"
  done
  [ "$(grep -c '\.catch(() => cutPasses(' "$ROOT/payload/mods/manual-steps/hooks/register.tsx")" -eq 1 ] && ! grep -qF '.catch(() => cutPasses(' "$BARE/manual-steps/hooks/register.tsx" || taken="manual steps' declared pass was not found once, or is still there"
  check "scope modes' three catches and manual steps' declared pass were each found and taken off a copy" "$taken"
  [ "$(grep -c 'stopCut(\$, e, next.error)' "$ROOT/payload/mods/job-watcher/hooks/register.ts")" -eq 1 ] && ! grep -qF 'stopCut($, e, next.error)' "$BARE/job-watcher/hooks/register.ts" \
    && [ "$(grep -c '\.catch(() => cutPasses(' "$ROOT/payload/mods/is-it-live/hooks/register.ts")" -eq 1 ] && ! grep -qF '.catch(() => cutPasses(' "$BARE/is-it-live/hooks/register.ts" \
    && check "the job watcher's subagent end catch and is it live's declared pass were each found and taken off a copy" ok \
    || check "the job watcher's subagent end catch and is it live's declared pass were each found and taken off a copy" "not found once each, or still there"
  run "$BARE"
  [ "$code" -eq 1 ] && named job-watcher | grep -qF "the classic.SubagentStop hook can refuse and has no catch" \
    && check "the real job watcher with its subagent end catch taken off fails the run" ok \
    || check "the real job watcher with its subagent end catch taken off fails the run" "exit $code: $out"
  named is-it-live | grep -qF "the classic.Stop hook can refuse and has no catch" \
    && check "and the real is it live with its declared pass taken off fails it" ok \
    || check "and the real is it live with its declared pass taken off fails it" "exit $code: $out"
  for event in classic.Stop classic.PermissionRequest classic.PermissionDenied; do
    named scope-modes | grep -qF "the $event hook can refuse and has no catch" \
      && check "and the real scope modes with its $event catch taken off fails it" ok \
      || check "and the real scope modes with its $event catch taken off fails it" "exit $code: $(named scope-modes)"
  done
  named manual-steps | grep -qF "the classic.Stop hook can refuse and has no catch" \
    && check "and the real manual steps with its declared pass taken off fails it" ok \
    || check "and the real manual steps with its declared pass taken off fails it" "exit $code: $(named manual-steps)"

  # 7c. A real mod's hook at a submitted message (#4043). Section 2b's fixtures hold the event
  #     before a tool call. Auto session name's message hook only names the session, so it needs
  #     no catch and the real run above passes it; made to block a message in a copy, it must be
  #     read and fail, or the reader was passing it unread.
  SUBMIT="$TMP/submit"; mkdir -p "$SUBMIT"
  cp -R "$ROOT/payload/mods/mod-kit" "$SUBMIT/mod-kit"
  cp -R "$ROOT/payload/mods/auto-session-name" "$SUBMIT/auto-session-name"
  sed "s/return { \.\.\.result, sessionTitle: apply }/return { ...result, block: 'held' }/" "$ROOT/payload/mods/auto-session-name/hooks/register.ts" > "$SUBMIT/auto-session-name/hooks/register.ts"
  grep -qF "return { ...result, block: 'held' }" "$SUBMIT/auto-session-name/hooks/register.ts" \
    && check "auto session name's message hook was made to block in a copy" ok \
    || check "auto session name's message hook was made to block in a copy" "the line it names the session on was not found"
  run "$SUBMIT"
  [ "$code" -eq 1 ] && named auto-session-name | grep -qF "the classic.UserPromptSubmit hook can refuse and has no catch" \
    && check "the real auto session name with its message hook made to block fails the run" ok \
    || check "the real auto session name with its message hook made to block fails the run" "exit $code: $out"

  # 8. Where Claude Code is installed, its own list of each mod's tool hooks is held against this
  #    tool's count, and every one of them has a catch by the engine's reading too.
  bin="${CLAUDE_BIN:-}"
  if [ -z "$bin" ]; then
    bin="$(command -v claude 2>/dev/null || true)"
    [ -n "$bin" ] || { [ -x "$HOME/.local/bin/claude" ] && bin="$HOME/.local/bin/claude"; }
  fi
  if [ -n "$bin" ] && [ -x "$bin" ]; then
    measured=0; unread=""
    for d in "$ROOT/payload/mods"/*/; do
      [ -f "$d.claude-plugin/plugin.json" ] || continue
      name="$(basename "$d")"
      engine="$("$bin" plugin validate --json "${d%/}" 2>/dev/null | python3 -I -c '
import json, sys
try:
    j = json.load(sys.stdin)
    hooks = [g for c in j["contents"] if isinstance(c, dict) for g in c.get("gatingHooks", [])]
    tool = [g for g in hooks if g["pattern"] in ("tool.call", "tool.check", "tool.run")]
    print(len(tool), sum(1 for g in tool if not g["hasCatch"]))
except Exception:
    print("unread")
' 2>/dev/null)"
      if [ "$engine" = unread ] || [ -z "$engine" ]; then unread="$unread $name"; continue; fi
      measured=$((measured + 1))
      ours="$(printf '%s\n' "$real" | tail -n 1 | tr ' ' '\n' | sed -n "s/^$name=\([0-9][0-9]*\)$/\1/p")"
      [ "${engine% *}" = "${ours:-0}" ] && check "$name: Claude Code lists as many tool hooks as this tool read" ok \
        || check "$name: Claude Code lists as many tool hooks as this tool read" "Claude Code lists ${engine% *}, this tool read ${ours:-0}"
      [ "${engine#* }" = 0 ] && check "$name: and none of them is without a catch by Claude Code's own reading" ok \
        || check "$name: and none of them is without a catch by Claude Code's own reading" "${engine#* } without a catch"
    done
    [ -z "$unread" ] || echo "SUITE-PART-UNMEASURED Claude Code's own list of tool hooks for$unread: claude plugin validate --json gave nothing this suite could read for them ($("$bin" --version 2>/dev/null | head -n 1))"
    [ "$measured" -gt 0 ] || echo "SUITE-PART-UNMEASURED the guard catch check against Claude Code's own list of tool hooks: claude plugin validate --json was readable for no mod"
  else
    echo "SUITE-PART-UNMEASURED the guard catch check against Claude Code's own list of tool hooks: no claude command here (looked for ${CLAUDE_BIN:-claude on PATH, then ~/.local/bin/claude})"
  fi
fi

[ -x "$CHECK" ] && check "tools/check-mod-guard-catch.sh is executable" ok || check "tools/check-mod-guard-catch.sh is executable" "not executable"

echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
