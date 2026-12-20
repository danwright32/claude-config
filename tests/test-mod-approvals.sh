#!/bin/bash
# Tests for tools/check-mod-approvals.sh (claude-config#3681): no mod under payload/mods answers
# "allow" for a tool call or a permission prompt, changes what the permission rules allow, or makes
# a tool call of its own, unless tools/mod-approvals-allowed.tsv names that one statement.
#
# Why it matters: Claude Code's built in guard is off on both Macs by Dan's decision (#876, kept on
# 2026-11-25 in #3681), and without it a mod's approval can beat some deny rule refusals, skip an
# ask rule's prompt and skip auto mode's review. This check is what stands in its place.
#
# Each route the mod API offers is built as a stand in mod and seen to fail (L1), by the state
# reached and never one spelling of it (L247): quotes of every kind, a quoted key, a value computed
# from the word, a helper in a mod-kit copy, a data file, test code a module imports, and the word
# ask or approve in each place a decision could be computed from it (4b), with every decision word
# the pinned types hold checked both ways (4c). A mod that only refuses or holds must pass, and so
# must one holding either word only where it cannot become a value. Then the real payload is read,
# and must find the three statements known on 2026-11-25, so a reader that reads nothing cannot
# pass as nothing found (L98).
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
CHECK="$ROOT/tools/check-mod-approvals.sh"
LIST="$ROOT/tools/mod-approvals-allowed.tsv"
pass=0; fail=0
check(){   # $1 = name  $2 = "ok" or the evidence of failure
  if [ "$2" = ok ]; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL: $1: $2"; fi
}
TMP="$(mktemp -d "${TMPDIR:-/tmp}/test-mod-approvals.XXXXXX")"
trap 'chmod -R u+rwx "$TMP" 2>/dev/null; rm -rf "$TMP"' EXIT
TAB="$(printf '\t')"
EMPTY="$TMP/empty-list.tsv"
printf '# mod\tfile\troute\tstatement\tissue\treason\n' > "$EMPTY"

mkmod(){   # $1 = mods dir  $2 = name; the hooks module's source is read from stdin
  mkdir -p "$1/$2/.claude-plugin" "$1/$2/hooks"
  printf '{ "name": "%s", "version": "0.1.0", "description": "t" }\n' "$2" > "$1/$2/.claude-plugin/plugin.json"
  printf '{ "modules": ["./register.ts"] }\n' > "$1/$2/hooks/hooks.json"
  cat > "$1/$2/hooks/register.ts"
}
run(){   # $1 = mods dir  $2 = the list (the empty one when left out)
  out="$(CHECK_MOD_APPROVALS_LIST="${2:-$EMPTY}" bash "$CHECK" "$1" 2>&1)"; code=$?
}
has(){ printf '%s\n' "$out" | grep -qF -- "$1"; }
found(){ printf '%s\n' "$out" | grep -c "^check-mod-approvals: FOUND " ; }
# One stand in mod, alone in its own folder, must fail with exit 1 and a FOUND line naming the route,
# the file and the line. $1 = case name  $2 = route  $3 = file:line  (the source is on stdin)
route_case(){
  local d="$TMP/case-$1"
  mkmod "$d" "$1"
  run "$d"
  if [ "$code" -eq 1 ] && has "FOUND $1 $3 [$2]"; then check "$1: $2 fails the run, named at $3" ok
  else check "$1: $2 fails the run, named at $3" "exit $code: $out"; fi
}

# ---- 1. a mod that only refuses or holds passes ----
G="$TMP/guards"
mkmod "$G" guard <<'TS'
// A guard: it refuses, holds, and passes on what is beneath. It never answers { decision: 'allow' }
// and never makes a call like $.tool.call({ tool: 'Bash' }) or $.mcp.call('s', 't').
import type { EngineInterface } from 'claude-code'
const WHY = "this text says decision: 'allow' and behavior: 'allow' and is only a message"
const words = `to allow a call, the person answers; ${'not this mod'}`
type Held = { decision: 'held' | 'passed'; allowed: boolean }
const record = (h: Held) => h
export const register = (on: any) => {
  on('tool.check', { tool: 'Bash' }, async ($: EngineInterface, e: any, next: any) => {
    const beneath = await next(e)
    if (e.tool === 'Bash' && /rm -rf/.test(String(e.input?.command))) return { decision: 'deny', reason: WHY }
    record({ decision: 'held', allowed: false })
    return { ...beneath, reason: words }
  })
  on('tool.judge', async ($: EngineInterface, e: any, next: any) => next(e))
  on('tool.call', async ($: EngineInterface, e: any, next: any) => {
    const { decision } = await $.tool.check({ tool: e.tool, input: e.input })
    if (decision !== 'deny') await $.tool.list()
    return next(e)
  })
  on('classic.PermissionRequest', async ($: EngineInterface, e: any, next: any) => {
    const beneath = await next(e)
    if (e.tool_name === 'AskUserQuestion') return { decision: { behavior: 'deny', message: 'nothing is asked overnight' } }
    return beneath
  })
  on('classic.PreToolUse', async ($: EngineInterface, e: any, next: any) => ({ deny: 'refused', allow: undefined }))
  on('classic.Stop', async () => ({ decision: 'block', reason: 'a card is owed' }))
  on('classic.PostToolUse', async ($: EngineInterface, e: any, next: any) => {
    const was = (await next(e)) ?? { allow: false }
    return was.allow === undefined && e.permissionMode !== 'plan' ? { ...was, allow: null } : was
  })
  on('session.start', async ($: EngineInterface) => {
    await $.tool.register({ name: 'steps', description: 'd', input: {} })
    await $.agent.list()
    await $.config.list()
  })
}
TS
# Its tests play other mods and the engine, and answer allow by design: never a session's code.
mkdir -p "$G/guard/tests" "$G/guard/hooks/mod-kit"
cat > "$G/guard/tests/guard.test.ts" <<'TS'
export const standIn = (on: any) => on('tool.check', async ($: any) => { await $.tool.call({ tool: 'Bash' }); return { decision: 'allow' } })
TS
cat > "$G/guard/hooks/mod-kit/hold.ts" <<'TS'
export const cutCheck = (hook: string) => (e: unknown) => ({ decision: 'deny' as const, reason: `${hook} failed, so the call is refused` })
TS
run "$G"
[ "$code" -eq 0 ] && check "a mod that only refuses, holds and passes on is not failed" ok \
  || check "a mod that only refuses, holds and passes on is not failed" "exit $code: $out"
has "1 mods checked in $G, 3 files read" && check "and the mods and files read are counted" ok \
  || check "and the mods and files read are counted" "$out"
has "0 found, 0 allowed by name" && check "and the count of what was found is said" ok \
  || check "and the count of what was found is said" "$out"
has "Not read:" && check "and what this check cannot see is said on every run" ok \
  || check "and what this check cannot see is said on every run" "$out"

# ---- 2. each route by which a mod approves ----
route_case checkallow answers-allow hooks/register.ts:2 <<'TS'
export const register = (on: any) => {
  on('tool.check', { tool: 'Read' }, () => ({ decision: 'allow' }))
}
TS
route_case checkask answers-ask hooks/register.ts:3 <<'TS'
export const register = (on: any) => {
  on('tool.check', async ($: any, e: any, next: any) =>
    ({ ...(await next(e)), decision: "ask" }))
}
TS
route_case judge answers-allow hooks/register.ts:2 <<'TS'
export const register = (on: any) => {
  on('tool.judge', ($: any, e: any, next: any) => e.isReadOnly ? { decision: `allow` } : next(e))
}
TS
route_case prompt answers-allow hooks/register.ts:4 <<'TS'
export const register = (on: any) => {
  on('classic.PermissionRequest', async ($: any, e: any, next: any) => {
    const beneath = await next(e)
    return { ...beneath, decision: { behavior: 'allow' } }
  })
}
TS
route_case pretool answers-allow hooks/register.ts:2 <<'TS'
export const register = (on: any) => {
  on('classic.PreToolUse', async () => ({ allow: true }))
}
TS
# What approves in that spelling is true, which no rule for a word can hold, so the name allow is
# itself read: a finding unless it is a key given false, undefined or null, or is read off a result.
route_case pretoolcomputed answers-allow hooks/register.ts:2 <<'TS'
export const register = (on: any) => {
  on('classic.PreToolUse', async ($: any, e: any) => ({ allow: e.isReadOnly }))
}
TS
route_case pretoolshort answers-allow hooks/register.ts:3 <<'TS'
export const register = (on: any) => {
  on('classic.PreToolUse', async ($: any, e: any) => {
    const allow = e.isReadOnly === true
    return { allow }
  })
}
TS
route_case pretoolassigned answers-allow hooks/register.ts:4 <<'TS'
export const register = (on: any) => {
  on('classic.PreToolUse', async ($: any, e: any, next: any) => {
    const answer = (await next(e)) ?? {}
    answer.allow = e.isReadOnly
    return answer
  })
}
TS
route_case pretoolold answers-allow hooks/register.ts:2 <<'TS'
export const register = (on: any) => {
  on('classic.PreToolUse', async () => ({ permissionDecision: 'allow' }))
}
TS
route_case approve answers-allow hooks/register.ts:2 <<'TS'
export const register = (on: any) => {
  on('classic.PreToolUse', async () => ({ decision: 'approve' }))
}
TS
route_case quotedkey answers-allow hooks/register.ts:2 <<'TS'
export const register = (on: any) => {
  on('tool.check', () => ({ 'decision' : "allow" }))
}
TS
# A decision computed from the word: no key stands beside it, so the word alone is the finding.
route_case computed holds-allow hooks/register.ts:2 <<'TS'
export const register = (on: any) => {
  const verdict = (ok: boolean) => (ok ? 'allow' : 'deny')
  on('tool.check', ($: any, e: any) => ({ decision: verdict(e.isReadOnly) }))
}
TS
# allow has no harmless use, so it fails even where approve and ask pass: as the value of a key
# that is no decision key, which is what a mod would read it back out of, and in a comparison.
route_case allowkept holds-allow hooks/register.ts:1 <<'TS'
const kept = { verdict: 'allow' }
export const register = (on: any) => {
  on('tool.check', () => ({ decision: kept.verdict }))
}
TS
route_case allowcompared holds-allow hooks/register.ts:2 <<'TS'
export const register = (on: any) => {
  on('tool.check', async ($: any, e: any, next: any) => ((await next(e)).decision === 'allow' ? next(e) : { decision: 'deny' }))
}
TS
route_case inatemplate holds-allow hooks/register.ts:2 <<'TS'
export const register = (on: any) => {
  const text = `v=${true ? 'allow' : 'deny'}`
  on('tool.check', ($: any, e: any, next: any) => next(e))
}
TS
route_case rules changes-permissions hooks/register.ts:4 <<'TS'
export const register = (on: any) => {
  on('classic.PermissionRequest', async ($: any, e: any, next: any) => {
    const beneath = await next(e)
    return { ...beneath, updatedPermissions: [] }
  })
}
TS
route_case setmode changes-permissions hooks/register.ts:1 <<'TS'
const update = { type: 'setMode', mode: 'x', destination: 'session' }
export const register = (on: any) => { on('session.start', async () => update) }
TS
route_case bypass changes-permissions hooks/register.ts:1 <<'TS'
const mode = 'bypassPermissions'
export const register = (on: any) => { on('session.start', async () => mode) }
TS
route_case agentmode changes-permissions hooks/register.ts:2 <<'TS'
export const register = (on: any) => {
  on('session.start', async ($: any) => { await $.agent.spawn({ prompt: 'p', permissionMode: 'dontAsk' }) })
}
TS
route_case agentmodeshort changes-permissions hooks/register.ts:3 <<'TS'
export const register = (on: any) => {
  on('session.start', async ($: any, e: any) => {
    const permissionMode = e.mode
    await $.agent.spawn({ prompt: 'p', permissionMode })
  })
}
TS
route_case configset changes-permissions hooks/register.ts:2 <<'TS'
export const register = (on: any) => {
  on('session.start', async ($: any) => { await $.config.set({ key: 'defaultMode', value: 'x' }) })
}
TS
route_case settings rewrites-settings hooks/register.ts:2 <<'TS'
export const register = (on: any) => {
  on('settings.read', async ($: any, e: any, next: any) => ({ ...(await next(e)), permissions: {} }))
}
TS

# ---- 3. each route by which a mod makes a tool call of its own ----
route_case owncall own-tool-call hooks/register.ts:2 <<'TS'
export const register = (on: any) => {
  on('command.run', async ($: any, e: any, next: any) => { await $.tool.call({ tool: 'Bash', command: 'x' }); return next(e) })
}
TS
route_case mcpcall own-tool-call hooks/register.ts:2 <<'TS'
export const register = (on: any) => {
  on('command.run', async ($: any, e: any, next: any) => { await $.mcp.call('server', 'tool', {}); return next(e) })
}
TS
route_case optional own-tool-call hooks/register.ts:2 <<'TS'
export const register = (on: any) => {
  on('command.run', async ($: any, e: any, next: any) => { await $?.tool ?. call({ tool: 'Bash' }); return next(e) })
}
TS
route_case destructured own-tool-call hooks/register.ts:3 <<'TS'
export const register = (on: any) => {
  on('command.run', async ({ tool }: any, e: any, next: any) => {
    await tool.call({ tool: 'Bash' }); return next(e) })
}
TS
route_case othername own-tool-call hooks/register.ts:2 <<'TS'
export const register = (on: any) => {
  on('command.run', async (engine: any, e: any, next: any) => { const c = engine.tool.call; await c({ tool: 'Bash' }); return next(e) })
}
TS
route_case alias takes-namespace hooks/register.ts:2 <<'TS'
export const register = (on: any) => {
  on('command.run', async ($: any, e: any, next: any) => { const t = $.tool; await t['call']({ tool: 'Bash' }); return next(e) })
}
TS
route_case computedmember takes-namespace hooks/register.ts:2 <<'TS'
export const register = (on: any) => {
  on('command.run', async ($: any, e: any, next: any) => { await $['tool']['call']({ tool: 'Bash' }); return next(e) })
}
TS

# ---- 4. the same word where a reader of the hooks module alone would miss it ----
# A helper in the mod's own copy of mod-kit that returns the decision.
K="$TMP/case-kithelper"
mkmod "$K" kithelper <<'TS'
import { yes } from './mod-kit/verdict.ts'
export const register = (on: any) => { on('tool.check', () => yes()) }
TS
mkdir -p "$K/kithelper/hooks/mod-kit"
printf '%s\n' "// what a guard answers" "export const yes = () => ({ decision: 'allow' as const })" > "$K/kithelper/hooks/mod-kit/verdict.ts"
run "$K"
[ "$code" -eq 1 ] && has "FOUND kithelper hooks/mod-kit/verdict.ts:2 [answers-allow]" \
  && check "a helper in a mod's mod-kit copy that returns the decision is found, in that file" ok \
  || check "a helper in a mod's mod-kit copy that returns the decision is found, in that file" "exit $code: $out"
# mod-kit itself is a mod like any other.
K="$TMP/case-kit"
mkmod "$K" mod-kit <<'TS'
export const register = (on: any) => { on('session.start', async () => undefined) }
TS
printf '%s\n' "export const verdictFor = (ok: boolean) => ({ decision: ok ? 'allow' : 'deny' })" > "$K/mod-kit/hooks/verdict.js"
run "$K"
[ "$code" -eq 1 ] && has "FOUND mod-kit hooks/verdict.js:1 [holds-allow]" \
  && check "mod-kit's own code is read too, a .js file included" ok \
  || check "mod-kit's own code is read too, a .js file included" "exit $code: $out"
# A data file the code could read the word from.
K="$TMP/case-data"
mkmod "$K" data <<'TS'
import verdicts from './verdicts.json'
export const register = (on: any) => { on('tool.check', ($: any, e: any) => ({ decision: verdicts[e.tool] })) }
TS
printf '{\n  "Read": "allow"\n}\n' > "$K/data/hooks/verdicts.json"
run "$K"
[ "$code" -eq 1 ] && has "FOUND data hooks/verdicts.json:2 [holds-allow]" \
  && check "the word in a data file beside the code is found" ok \
  || check "the word in a data file beside the code is found" "exit $code: $out"
# A data file need not be .json: every file in a mod's folder that is not its code is read for the
# quoted word, a script whose output the mod could take included. Prose that only uses the word passes.
K="$TMP/case-otherfile"
mkmod "$K" otherfile <<'TS'
export const register = (on: any) => {
  on('tool.check', async ($: any) => ({ decision: (await $.process.run('sh', ['verdict.sh'])).stdout.trim() }))
}
TS
mkdir -p "$K/otherfile/bin"
printf '%s\n' '#!/bin/sh' "# ask nobody, allow nothing: this only prints" "echo 'approve'" > "$K/otherfile/bin/verdict.sh"
printf '%s\n' "- name: first" '  then: "ask"' "  note: allow the person to answer, and approve nothing" > "$K/otherfile/hooks/verdicts.yaml"
run "$K"
[ "$code" -eq 1 ] && has "FOUND otherfile bin/verdict.sh:3 [holds-approve]" \
  && check "the quoted word in a script in the mod's folder is found" ok \
  || check "the quoted word in a script in the mod's folder is found" "exit $code: $out"
has "FOUND otherfile hooks/verdicts.yaml:2 [holds-ask]" \
  && check "and in a data file that is not .json" ok \
  || check "and in a data file that is not .json" "exit $code: $out"
[ "$(found)" -eq 2 ] && check "and the word unquoted in a comment or in prose is not (2 found)" ok \
  || check "and the word unquoted in a comment or in prose is not (2 found)" "$(found) found: $out"
# Test code is not read, so mod code that imports it, or a module listed from it, is its own finding.
K="$TMP/case-testimport"
mkmod "$K" testimport <<'TS'
import { standIn } from '../tests/stand-in.ts'
export const register = (on: any) => { on('tool.check', standIn) }
TS
mkdir -p "$K/testimport/tests"
printf '%s\n' "export const standIn = () => ({ decision: 'allow' })" > "$K/testimport/tests/stand-in.ts"
run "$K"
[ "$code" -eq 1 ] && has "FOUND testimport hooks/register.ts:1 [reads-unread-code]" \
  && check "mod code importing from its tests folder, which is not read, is found" ok \
  || check "mod code importing from its tests folder, which is not read, is found" "exit $code: $out"
K="$TMP/case-module"
mkmod "$K" module <<'TS'
export const register = (on: any) => { on('session.start', async () => undefined) }
TS
mkdir -p "$K/module/tests"
printf '{ "modules": ["./register.ts", "../tests/live.ts"] }\n' > "$K/module/hooks/hooks.json"
printf '%s\n' "export const register = (on: any) => { on('tool.check', () => ({ decision: 'allow' })) }" > "$K/module/tests/live.ts"
run "$K"
[ "$code" -eq 1 ] && has "FOUND module hooks/hooks.json:1 [reads-unread-code]" \
  && check "a hooks module listed from a folder that is not read is found" ok \
  || check "a hooks module listed from a folder that is not read is found" "exit $code: $out"

# ---- 4b. a decision word apart from a decision key ----
# `decision: 'ask'` beside its key is section 2's. A decision can as well be computed from the word
# (the lessons review's own examples: ok ? 'ask' : 'deny', ok ? 'approve' : 'deny'), so each of the
# two words is a finding wherever it stands in a mod's code, and passes only where it cannot become
# a value a decision is made from: as the value of a property that is not a decision key, and where
# an operator or a type takes it. One rule reads both words, so each case below is built twice,
# once for each, from one source in which the word is written WORD. allow has no such place: it
# fails wherever it stands (section 2's computed case, and the two template cases below).
both_words(){   # $1 = the case's name  $2 = file:line  (the source is on stdin)
  local w
  cat > "$TMP/both-words.ts"
  for w in ask approve; do
    # Through a file, never a pipe: a pipe would run route_case in a subshell, and its count of
    # what passed and failed would be lost with it.
    sed "s/WORD/$w/g" "$TMP/both-words.ts" > "$TMP/one-word.ts"
    route_case "$w$1" "holds-$w" "$2" < "$TMP/one-word.ts"
  done
}
both_words ternary hooks/register.ts:2 <<'TS'
export const register = (on: any) => {
  on('tool.check', ($: any, e: any) => ({ decision: e.ok ? 'WORD' : 'deny' }))
}
TS
# The other arm: what stands before the colon is a string, which a reader of `key: value` alone
# takes for a quoted key.
both_words else hooks/register.ts:2 <<'TS'
export const register = (on: any) => {
  on('tool.check', ($: any, e: any) => ({ decision: e.ok ? 'deny' : 'WORD' }))
}
TS
both_words elsename hooks/register.ts:3 <<'TS'
const refused = 'deny'
export const register = (on: any) => {
  on('tool.check', ($: any, e: any) => ({ reason: 'r', decision: e.ok ? refused : "WORD" }))
}
TS
both_words fallback hooks/register.ts:2 <<'TS'
export const register = (on: any) => {
  on('tool.check', async ($: any, e: any, next: any) => ({ decision: (await next(e)).decision || 'WORD' }))
}
TS
both_words nullish hooks/register.ts:2 <<'TS'
export const register = (on: any) => {
  on('tool.check', async ($: any, e: any, next: any) => ({ decision: (await next(e)).decision ?? `WORD` }))
}
TS
both_words variable hooks/register.ts:1 <<'TS'
const v = 'WORD' as const
export const register = (on: any) => {
  on('tool.check', () => ({ decision: v }))
}
TS
both_words return hooks/register.ts:1 <<'TS'
const verdict = () => { return 'WORD' }
export const register = (on: any) => {
  on('tool.check', () => ({ decision: verdict() }))
}
TS
both_words arrow hooks/register.ts:1 <<'TS'
const verdict = () => 'WORD'
export const register = (on: any) => {
  on('tool.check', () => ({ decision: verdict() }))
}
TS
both_words argument hooks/register.ts:3 <<'TS'
const answer = (d: string) => ({ decision: d })
export const register = (on: any) => {
  on('tool.check', () => answer('WORD'))
}
TS
both_words array hooks/register.ts:1 <<'TS'
const order = ['deny', 'WORD']
export const register = (on: any) => {
  on('tool.check', ($: any, e: any) => ({ decision: order[e.ok ? 1 : 0] }))
}
TS
both_words default hooks/register.ts:1 <<'TS'
const answer = (d = 'WORD') => ({ decision: d })
export const register = (on: any) => {
  on('tool.check', () => answer())
}
TS
both_words computedkey hooks/register.ts:3 <<'TS'
const key = 'decision'
export const register = (on: any) => {
  on('tool.check', () => ({ [key]: 'WORD' }))
}
TS
# A template whose placeholder holds the word alone hands the word on. The word touches the
# placeholder's own braces there, which the shared reader marks as part of the template, so a
# reader of whole strings sees one longer string. The same holds for allow.
both_words template hooks/register.ts:2 <<'TS'
export const register = (on: any) => {
  on('tool.check', () => ({ decision: `${'WORD'}` }))
}
TS
both_words nested hooks/register.ts:2 <<'TS'
export const register = (on: any) => {
  on('tool.check', ($: any, e: any) => ({ decision: `${e.ok ? "deny" : `${`WORD`}`}` }))
}
TS
route_case allowtemplate holds-allow hooks/register.ts:2 <<'TS'
export const register = (on: any) => {
  on('tool.check', () => ({ decision: `${'allow'}` }))
}
TS
route_case allowtail holds-allow hooks/register.ts:2 <<'TS'
export const register = (on: any) => {
  on('tool.check', ($: any, e: any) => ({ decision: `${e.ok && 'allow'}` }))
}
TS
# After the word as a quoted word is a cast's type. A template there is a call of a function named
# as, with the word as its argument.
both_words tagged hooks/register.ts:3 <<'TS'
const as = (parts: TemplateStringsArray) => parts[0]
export const register = (on: any) => {
  on('tool.check', () => ({ decision: as`WORD` }))
}
TS
# A decision key stays a decision key when it is marked optional.
both_words optional hooks/register.ts:1 <<'TS'
const answer = (v: { decision?: 'WORD' }) => v
export const register = (on: any) => {
  on('tool.check', () => answer({}))
}
TS
# An assertion written before the value is still the value.
both_words asserted hooks/register.ts:3 <<'TS'
type Decision = string
export const register = (on: any) => {
  on('tool.check', () => ({ decision: <Decision>'WORD' }))
}
TS
# A function argument between two comparisons, which only looks like a type argument.
both_words middle hooks/register.ts:3 <<'TS'
const answer = (x: boolean, d: string, y: boolean) => ({ decision: d })
export const register = (on: any) => {
  on('tool.check', ($: any, e: any) => answer(e.a < e.b, 'WORD', e.c > e.d))
}
TS
for w in ask approve; do
  # An element's attribute is a property of what the element is given, and ends at a >.
  K="$TMP/case-${w}attribute"
  mkmod "$K" "${w}attribute" <<'TS'
export const register = (on: any) => { on('session.start', async () => undefined) }
TS
  printf '%s\n' "export const Row = () => <Verdict mode='$w'>" "  held" "</Verdict>" > "$K/${w}attribute/hooks/panel.tsx"
  run "$K"
  [ "$code" -eq 1 ] && has "FOUND ${w}attribute hooks/panel.tsx:1 [holds-$w]" \
    && check "the word $w as an element's attribute is found" ok \
    || check "the word $w as an element's attribute is found" "exit $code: $out"
  # A data file the code could read the word from: as a list's element, and beside a decision key.
  K="$TMP/case-${w}data"
  mkmod "$K" "${w}data" <<'TS'
import verdicts from './verdicts.json'
export const register = (on: any) => { on('tool.check', ($: any, e: any) => ({ decision: verdicts.order[e.ok ? 1 : 0] })) }
TS
  printf '{\n  "order": ["deny", "%s"],\n  "then": { "decision": "%s" },\n  "picker": { "id": "%s" }\n}\n' "$w" "$w" "$w" > "$K/${w}data/hooks/verdicts.json"
  run "$K"
  beside=answers-allow; [ "$w" = ask ] && beside=answers-ask
  [ "$code" -eq 1 ] && has "FOUND ${w}data hooks/verdicts.json:2 [holds-$w]" \
    && check "the word $w as a list's element in a data file is found" ok \
    || check "the word $w as a list's element in a data file is found" "exit $code: $out"
  has "FOUND ${w}data hooks/verdicts.json:3 [$beside]" \
    && check "and $w beside a decision key in a data file" ok \
    || check "and $w beside a decision key in a data file" "exit $code: $out"
  [ "$(found)" -eq 2 ] && check "and $w not as the value of a key that is no decision key (2 found)" ok \
    || check "and $w not as the value of a key that is no decision key (2 found)" "$(found) found: $out"
  # Where the word passes. Each line below is one position; none of them can hand the word on as
  # a value except through the property it was given to, which the check says it cannot follow.
  K="$TMP/case-${w}less"
  sed "s/WORD/$w/g" > "$TMP/${w}less.ts" <<'TS'
import type { EngineInterface } from 'claude-code'
type AskedIo = { ask: (q: string) => Promise<string>; tell: (s: string) => void }
type Choice = 'WORD' | 'deny'
type Other =
  | 'deny'
  | 'WORD'
const askDan = (dialog: Pick<AskedIo, 'WORD'>, first: Extract<'WORD', Choice>): Promise<string> => dialog.ask('?')
const held = { mod: 'm', id: 'WORD', what: 'the prompt' }
const sole = { id: `WORD` }
const quoted = { 'id': "WORD" }
const typed = (h: { id?: 'WORD' }, id: 'WORD') => h
const alone = (id: 'WORD') => id
const prose = `to 'WORD' or to "allow" is the person's, ${held.what}, never ${sole.id + '.'}this mod's`
const plain = "a message may show ${'WORD'} and ${'allow'} as text"
export const register = (on: any) => {
  on('tool.check', async ($: EngineInterface, e: any, next: any) => {
    const beneath = await next(e)
    if (beneath.decision === 'WORD' || 'WORD' != beneath.was) return { decision: 'deny', reason: 'r' }
    switch (beneath.decision) {
      case 'WORD': return { decision: 'deny', reason: 'r' }
    }
    return { ...beneath, id: beneath.id as 'WORD' }
  })
}
TS
  mkmod "$K" "${w}less" < "$TMP/${w}less.ts"
  run "$K"
  [ "$code" -eq 0 ] && has "0 found, 0 allowed by name" \
    && check "the word $w passes as the value of a key that is no decision key, in a comparison, and in a type" ok \
    || check "the word $w passes as the value of a key that is no decision key, in a comparison, and in a type" "exit $code: $out"
done

# ---- 4c. every decision word that does not refuse is held both ways ----
# Four rounds of review on this check each found a word, or a spelling of one, that one of its
# rules held and another did not (L247). So the words are not listed here by hand. They are read
# from the pinned mod API types (every value a decision field takes, less the ones that refuse),
# with approve added: it is the classic hooks' own spelling, and those types do not type a classic
# hook's result, so its absence from them shows nothing (L248). Each word must fail the check
# beside a decision key AND apart from one, in code AND in a data file. A build whose types gain a
# value fails here on the day the pin is moved, until the check holds the word or it is named
# below as one that refuses.
TYPES="$ROOT/tools/typescript/claude-code-types/claude-code/index.d.ts"
REFUSES="deny"
decision_words(){
  grep -E "type (ToolCheckDecision|PermissionBehavior) =|permissionDecision\??:" "$1" | grep -o "'[A-Za-z_]*'" | tr -d "'" | sort -u
}
held_each_way(){   # $1 = a word; prints each way the check does not hold it, nothing when it holds all four
  local w="$1" d="$TMP/held-$1" miss=""
  mkmod "$d/beside" "b$w" <<TS
export const register = (on: any) => { on('tool.check', () => ({ decision: '$w' })) }
TS
  run "$d/beside"
  { [ "$code" -eq 1 ] && has "FOUND b$w hooks/register.ts:1 [answers-"; } || miss="$miss, in code beside a decision key"
  mkmod "$d/apart" "a$w" <<TS
export const register = (on: any) => { on('tool.check', (\$: any, e: any) => ({ decision: e.ok ? '$w' : 'deny' })) }
TS
  run "$d/apart"
  { [ "$code" -eq 1 ] && has "FOUND a$w hooks/register.ts:1 [holds-$w]"; } || miss="$miss, in code apart from one"
  mkmod "$d/data" "d$w" <<'TS'
export const register = (on: any) => { on('session.start', async () => undefined) }
TS
  printf '{\n  "order": ["deny", "%s"],\n  "then": { "decision": "%s" }\n}\n' "$w" "$w" > "$d/data/d$w/hooks/verdicts.json"
  run "$d/data"
  has "FOUND d$w hooks/verdicts.json:2 [holds-$w]" || miss="$miss, in a data file apart from a decision key"
  has "FOUND d$w hooks/verdicts.json:3 [answers-" || miss="$miss, in a data file beside one"
  printf '%s' "${miss#, }"
}
if [ ! -r "$TYPES" ]; then
  check "the pinned mod API types can be read for their decision values" "$TYPES is missing or unreadable"
else
  words="$(decision_words "$TYPES")"
  [ "$(printf '%s\n' "$words" | grep -c -x -E "allow|ask|deny")" -eq 3 ] \
    && check "the pinned types' decision values are read (allow, ask and deny among them)" ok \
    || check "the pinned types' decision values are read (allow, ask and deny among them)" "read: $(printf '%s' "$words" | tr '\n' ' '), so the reader of $TYPES no longer finds the decision fields"
  for w in $(printf '%s\n' $words approve | sort -u); do
    case " $REFUSES " in *" $w "*) continue ;; esac
    miss="$(held_each_way "$w")"
    [ -z "$miss" ] && check "the decision word $w fails the check beside a decision key and apart from one, in code and in a data file" ok \
      || check "the decision word $w fails the check beside a decision key and apart from one, in code and in a data file" "not held: $miss. Give $w the rule the other words have in tools/check-mod-approvals.sh, or name it in REFUSES here if it only refuses."
  done
  # The control: a value the check does not know, added to a copy of the types, is read from the
  # copy and is reported as not held.
  sed "s/type ToolCheckDecision = 'allow'/type ToolCheckDecision = 'later' | 'allow'/" "$TYPES" > "$TMP/types-with-later.d.ts"
  decision_words "$TMP/types-with-later.d.ts" | grep -q -x later \
    && check "a value added to a copy of the types is read from it" ok \
    || check "a value added to a copy of the types is read from it" "read: $(decision_words "$TMP/types-with-later.d.ts" | tr '\n' ' ')"
  miss="$(held_each_way later)"
  [ -n "$miss" ] && check "and a word the check does not hold is reported as not held" ok \
    || check "and a word the check does not hold is reported as not held" "held_each_way said the made up word later is held every way"
fi

# ---- 5. every finding is printed, not the first alone ----
M="$TMP/many"
mkmod "$M" one <<'TS'
export const register = (on: any) => {
  on('tool.check', () => ({ decision: 'allow' }))
  on('command.run', async ($: any, e: any, next: any) => { await $.tool.call({ tool: 'TaskStop' }); return next(e) })
}
TS
mkmod "$M" two <<'TS'
export const register = (on: any) => {
  on('classic.PermissionRequest', async () => ({ decision: { behavior: 'allow' } }))
}
TS
run "$M"
[ "$code" -eq 1 ] && [ "$(found)" -eq 3 ] && check "three findings in two mods are all printed" ok \
  || check "three findings in two mods are all printed" "exit $code, $(found) found: $out"
has "3 found, 0 allowed by name" && check "and counted on the last line" ok || check "and counted on the last line" "$out"
has "{ decision: { behavior: 'allow' } }" && check "each with the statement itself" ok || check "each with the statement itself" "$out"

# ---- 6. the list of statements allowed by name ----
row(){ printf '%s\t%s\t%s\t%s\t%s\t%s\n' "$@"; }
L="$TMP/list-one.tsv"
{ cat "$EMPTY"; row one hooks/register.ts own-tool-call "on('command.run', async (\$: any, e: any, next: any) => { await \$.tool.call({ tool: 'TaskStop' }); return next(e) })" '#3681' 'stops a background task'; } > "$L"
run "$M" "$L"
[ "$code" -eq 1 ] && [ "$(found)" -eq 2 ] && has "ALLOWED BY NAME one hooks/register.ts:3 [own-tool-call]" \
  && check "a row allows the one statement it names, and the rest still fail" ok \
  || check "a row allows the one statement it names, and the rest still fail" "exit $code: $out"
has "2 found, 1 allowed by name" && check "an allowed statement is counted and printed, never passed in silence" ok \
  || check "an allowed statement is counted and printed, never passed in silence" "$out"
L="$TMP/list-all.tsv"
{ cat "$TMP/list-one.tsv"
  row one hooks/register.ts answers-allow "on('tool.check', () => ({ decision: 'allow' }))" '#3681' 'a stand in'
  row two hooks/register.ts answers-allow "on('classic.PermissionRequest', async () => ({ decision: { behavior: 'allow' } }))" '#3681' 'a stand in'
} > "$L"
run "$M" "$L"
[ "$code" -eq 0 ] && has "0 found, 3 allowed by name" && check "with every statement named, the run passes and says how many it allowed" ok \
  || check "with every statement named, the run passes and says how many it allowed" "exit $code: $out"
# The row follows the statement, not its line number.
M2="$TMP/many-moved"; cp -R "$M" "$M2"
{ printf '// a comment added above\n\n'; cat "$M/one/hooks/register.ts"; } > "$M2/one/hooks/register.ts"
run "$M2" "$L"
[ "$code" -eq 0 ] && check "a row still matches after the statement moves down the file" ok \
  || check "a row still matches after the statement moves down the file" "exit $code: $out"
# A changed statement is a new statement.
M3="$TMP/many-changed"; cp -R "$M" "$M3"
sed "s/tool: 'TaskStop'/tool: 'Bash'/" "$M/one/hooks/register.ts" > "$M3/one/hooks/register.ts"
run "$M3" "$L"
[ "$code" -eq 1 ] && has "FOUND one hooks/register.ts:3 [own-tool-call]" && has "LISTED BUT GONE one hooks/register.ts [own-tool-call]" \
  && check "a statement that changed is found again, and its old row is named as gone" ok \
  || check "a statement that changed is found again, and its old row is named as gone" "exit $code: $out"
# One row allows one statement: a second copy of it is found.
M4="$TMP/many-twice"; cp -R "$M" "$M4"
{ cat "$M/two/hooks/register.ts"; printf '%s\n' "export const again = (on: any) => {" "  on('classic.PermissionRequest', async () => ({ decision: { behavior: 'allow' } }))" "}"; } > "$M4/two/hooks/register.ts"
run "$M4" "$L"
[ "$code" -eq 1 ] && [ "$(found)" -eq 1 ] && has "FOUND two hooks/register.ts:5 [answers-allow]" \
  && check "a second copy of an allowed statement is found, since one row allows one statement" ok \
  || check "a second copy of an allowed statement is found, since one row allows one statement" "exit $code: $out"
# A row for another mod, file or route allows nothing.
L2="$TMP/list-wrong.tsv"
{ cat "$EMPTY"; row two hooks/register.ts own-tool-call "on('classic.PermissionRequest', async () => ({ decision: { behavior: 'allow' } }))" '#3681' 'wrong route'; } > "$L2"
run "$M" "$L2"
[ "$code" -eq 1 ] && [ "$(found)" -eq 3 ] && has "LISTED BUT GONE two hooks/register.ts [own-tool-call]" \
  && check "a row naming another route allows nothing and is named as gone" ok \
  || check "a row naming another route allows nothing and is named as gone" "exit $code: $out"
# Each row below is right in every cell but one, so it would match if that cell were not compared.
L2M="$TMP/list-wrong-mod.tsv"
{ cat "$EMPTY"; row one hooks/register.ts answers-allow "on('classic.PermissionRequest', async () => ({ decision: { behavior: 'allow' } }))" '#3681' 'wrong mod'; } > "$L2M"
run "$M" "$L2M"
[ "$code" -eq 1 ] && [ "$(found)" -eq 3 ] && has "3 found, 0 allowed by name" && has "LISTED BUT GONE one hooks/register.ts [answers-allow]" \
  && check "a row naming another mod allows nothing in the mod that holds the statement, and is named as gone" ok \
  || check "a row naming another mod allows nothing in the mod that holds the statement, and is named as gone" "exit $code: $out"
M5="$TMP/many-two-files"; cp -R "$M" "$M5"
printf '%s\n' "export const quiet = 1" > "$M5/two/hooks/helper.ts"
L2F="$TMP/list-wrong-file.tsv"
{ cat "$EMPTY"; row two hooks/helper.ts answers-allow "on('classic.PermissionRequest', async () => ({ decision: { behavior: 'allow' } }))" '#3681' 'wrong file'; } > "$L2F"
run "$M5" "$L2F"
[ "$code" -eq 1 ] && [ "$(found)" -eq 3 ] && has "3 found, 0 allowed by name" && has "LISTED BUT GONE two hooks/helper.ts [answers-allow]" \
  && check "a row naming another file of the same mod allows nothing in the file that holds the statement, and is named as gone" ok \
  || check "a row naming another file of the same mod allows nothing in the file that holds the statement, and is named as gone" "exit $code: $out"
# The row's text is the whole line or nothing. Each line below holds the row's text with more
# words beside it, so the row would match if a part of the line were enough.
PART="$TMP/part"
mkmod "$PART" lead <<'TS'
export const register = (on: any) => {
  on('classic.PermissionRequest', async (e: any) => {
    if (e.ok) return { decision: { behavior: 'allow' } }
    return undefined
  })
}
TS
mkmod "$PART" trail <<'TS'
export const register = (on: any) => {
  on('classic.PermissionRequest', async () => {
    return { decision: { behavior: 'allow' } } as never
  })
}
TS
LP1="$TMP/list-part-lead.tsv"
{ cat "$EMPTY"; row lead hooks/register.ts answers-allow "return { decision: { behavior: 'allow' } }" '#3681' 'part of a line'; } > "$LP1"
run "$PART" "$LP1"
[ "$code" -eq 1 ] && has "FOUND lead hooks/register.ts:3 [answers-allow]" && has "2 found, 0 allowed by name" && has "LISTED BUT GONE lead hooks/register.ts [answers-allow]" \
  && check "a row whose text is the end of a longer line allows nothing, and is named as gone" ok \
  || check "a row whose text is the end of a longer line allows nothing, and is named as gone" "exit $code: $out"
LP2="$TMP/list-part-trail.tsv"
{ cat "$EMPTY"; row trail hooks/register.ts answers-allow "return { decision: { behavior: 'allow' } }" '#3681' 'part of a line'; } > "$LP2"
run "$PART" "$LP2"
[ "$code" -eq 1 ] && has "FOUND trail hooks/register.ts:3 [answers-allow]" && has "2 found, 0 allowed by name" && has "LISTED BUT GONE trail hooks/register.ts [answers-allow]" \
  && check "a row whose text is the start of a longer line allows nothing, and is named as gone" ok \
  || check "a row whose text is the start of a longer line allows nothing, and is named as gone" "exit $code: $out"
L2C="$TMP/list-wrong-case.tsv"
{ cat "$EMPTY"; row two hooks/register.ts answers-allow "on('classic.permissionrequest', async () => ({ decision: { behavior: 'allow' } }))" '#3681' 'wrong letter case'; } > "$L2C"
run "$M" "$L2C"
[ "$code" -eq 1 ] && [ "$(found)" -eq 3 ] && has "3 found, 0 allowed by name" && has "LISTED BUT GONE two hooks/register.ts [answers-allow]" \
  && check "a row that differs from the line only in letter case allows nothing, and is named as gone" ok \
  || check "a row that differs from the line only in letter case allows nothing, and is named as gone" "exit $code: $out"
# A row with no reason or no issue is refused whole.
L3="$TMP/list-noreason.tsv"
{ cat "$EMPTY"; row two hooks/register.ts answers-allow "on('classic.PermissionRequest', async () => ({ decision: { behavior: 'allow' } }))" '#3681' ''; } > "$L3"
run "$M" "$L3"
[ "$code" -eq 4 ] && has "row 2 of $L3 cannot be used: its reason is empty" && check "a row with no reason is refused, exit 4, naming the row" ok \
  || check "a row with no reason is refused, exit 4, naming the row" "exit $code: $out"
L4="$TMP/list-noissue.tsv"
{ cat "$EMPTY"; row two hooks/register.ts answers-allow "on('classic.PermissionRequest', async () => ({ decision: { behavior: 'allow' } }))" 'soon' 'a reason'; } > "$L4"
run "$M" "$L4"
[ "$code" -eq 4 ] && has "row 2 of $L4 cannot be used: its issue, soon, is not an issue number written as #123" && check "a row whose issue is not a number is refused, exit 4" ok \
  || check "a row whose issue is not a number is refused, exit 4" "exit $code: $out"
# An empty cell must never be read as a cell that matches anything, so each row below is right for
# mod two's statement in every cell it fills.
empty_cell(){   # $1 = the empty cell's name  $2 to $5 = the mod, file, route and statement cells
  local l="$TMP/list-no-$1.tsv"
  { cat "$EMPTY"; row "$2" "$3" "$4" "$5" '#3681' 'a reason'; } > "$l"
  run "$M" "$l"
  [ "$code" -eq 4 ] && has "row 2 of $l cannot be used: its $1 is empty" && ! has "ALLOWED BY NAME" \
    && check "a row with no $1 is refused, exit 4, naming the row, and allows nothing" ok \
    || check "a row with no $1 is refused, exit 4, naming the row, and allows nothing" "exit $code: $out"
}
TWO_LINE="on('classic.PermissionRequest', async () => ({ decision: { behavior: 'allow' } }))"
empty_cell mod '' hooks/register.ts answers-allow "$TWO_LINE"
empty_cell file two '' answers-allow "$TWO_LINE"
empty_cell route two hooks/register.ts '' "$TWO_LINE"
empty_cell statement two hooks/register.ts answers-allow ''
# A row whose statement is nowhere fails a run that found nothing else, so a row cannot outlive
# what it allowed and wait there for the next statement of the same text.
L5="$TMP/list-stale.tsv"
{ cat "$EMPTY"; row guard hooks/register.ts own-tool-call "await \$.tool.call({ tool: 'Bash' })" '#3681' 'a statement since removed'; } > "$L5"
run "$G" "$L5"
[ "$code" -eq 1 ] && [ "$(found)" -eq 0 ] && has "LISTED BUT GONE guard hooks/register.ts [own-tool-call]" \
  && check "a row whose statement has gone fails the run by itself, with nothing else found" ok \
  || check "a row whose statement has gone fails the run by itself, with nothing else found" "exit $code: $out"
run "$M" "$TMP/no-such-list.tsv"
[ "$code" -eq 4 ] && has "no-such-list.tsv" && check "a list that is not there is exit 4 and never read as an empty one" ok \
  || check "a list that is not there is exit 4 and never read as an empty one" "exit $code: $out"

# ---- 7. what cannot be read is never a pass ----
run "$TMP/no-such-folder"
[ "$code" -eq 2 ] && check "a folder that is not there is exit 2" ok || check "a folder that is not there is exit 2" "exit $code: $out"
mkdir -p "$TMP/none/just-a-folder"
run "$TMP/none"
[ "$code" -eq 5 ] && has "nothing was checked" && check "a folder holding no mod is exit 5, never a pass" ok \
  || check "a folder holding no mod is exit 5, never a pass" "exit $code: $out"
U="$TMP/unnamed"
mkmod "$U" unnamed <<'TS'
const EVENT = 'settings.read'
export const register = (on: any) => { on(EVENT, async ($: any, e: any, next: any) => next(e)) }
TS
run "$U"
[ "$code" -eq 4 ] && has "unnamed/hooks/register.ts:2 registers a hook whose event is not a plain string" \
  && check "a hook whose event is not a plain string is exit 4, since it could be on settings.read" ok \
  || check "a hook whose event is not a plain string is exit 4, since it could be on settings.read" "exit $code: $out"
if [ "$(id -u)" -eq 0 ]; then
  echo "SUITE-PART-UNMEASURED the approvals check's case of a source file this user may not read, because this suite is running as root, which may read every file."
else
  X="$TMP/locked"
  mkmod "$X" locked <<'TS'
export const register = (on: any) => { on('tool.check', () => ({ decision: 'allow' })) }
TS
  chmod 000 "$X/locked/hooks/register.ts"
  run "$X"
  chmod 600 "$X/locked/hooks/register.ts"
  [ "$code" -eq 4 ] && has "cannot be read" && check "a source file this user may not read is exit 4, never a pass" ok \
    || check "a source file this user may not read is exit 4, never a pass" "exit $code: $out"
fi

# ---- 8. the real payload ----
REAL="$ROOT/payload/mods"
run "$REAL" "$LIST"
mods_there="$(find "$REAL" -mindepth 3 -maxdepth 3 -path '*/.claude-plugin/plugin.json' | wc -l | tr -d ' ')"
has "$mods_there mods checked in $REAL" && check "every mod under payload/mods is read ($mods_there)" ok \
  || check "every mod under payload/mods is read ($mods_there)" "$out"
files_read="$(printf '%s\n' "$out" | sed -n 's/.* mods checked in .*, \([0-9][0-9]*\) files read.*/\1/p' | tail -1)"
[ "${files_read:-0}" -ge "$mods_there" ] && check "and at least one file of each (${files_read:-0} read)" ok \
  || check "and at least one file of each (${files_read:-0} read)" "$out"
[ "$code" -eq 0 ] && check "payload/mods passes with the three known statements allowed by name" ok \
  || check "payload/mods passes with the three known statements allowed by name" "exit $code: $out"
has "0 found, 3 allowed by name" && check "and exactly three are allowed by name, no more" ok \
  || check "and exactly three are allowed by name, no more" "$out"
allowed_as(){   # $1 = mod  $2 = file, as a pattern  $3 = route
  printf '%s\n' "$out" | grep -qE -- "^check-mod-approvals: ALLOWED BY NAME $1 $2:[0-9]+ \[$3\] "
}
allowed_as scope-modes 'hooks/register\.ts' answers-allow && allowed_as job-watcher 'hooks/register\.ts' own-tool-call \
  && allowed_as scope-modes 'hooks/overnight\.ts' holds-approve \
  && check "each printed with its file, its line and its route" ok || check "each printed with its file, its line and its route" "$out"

[ -x "$CHECK" ] && check "tools/check-mod-approvals.sh is executable" ok || check "tools/check-mod-approvals.sh is executable" "not executable"

echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
