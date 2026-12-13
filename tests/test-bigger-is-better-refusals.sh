#!/bin/bash
# The bigger is better guard words a failure of its own in one place (claude-config#4345, R29).
# A tool's refusal after a step failed is the line the step said, then what to do about it, and
# step.ts's `unkept` (handed on by passes.ts) is the one place that joins the two: on a Claude
# Code too old it leaves the advice off, since sending the call again fails the same way (R28).
# The helpers that word a refusal (`clip`, `bare`, `refusal`, `strangers` and the rest) are
# exported once and imported.
#   - The wording scan: no file under the mod's hooks/ builds a `deny` text from a step's failure
#     line (`${x.said}`) with other words beside it, outside `unkept` itself. A refusal that is the
#     line alone passes.
#   - The copy scan: no file under the mod's hooks/ declares, at its top level, a name that
#     passes.ts, watcher.ts or kept-values.ts exports, nor a one line helper whose body is one of
#     theirs under another name. A file one of those three imports, directly or through others,
#     cannot import it back without a cycle, so it is not held to that file's exports; the import
#     graph is read from disk in each run, never listed. The frozen offer and pairing format
#     modules (*-format-<n>.ts) import nothing by design and are held by
#     tests/test-bigger-is-better-format-frozen.sh instead.
#   - Each kind of fault is planted in a copy of the hooks folder and seen to fail the same scan in
#     this same run, and a refusal that is the failure line alone is seen not to, so a scan that
#     matched nothing cannot pass for one that found nothing (L1, L100).
#   - What the scans cannot see: a failure line put into a variable before it reaches a refusal,
#     a line handed to the session as context after a dialog rather than as a refusal, the merge
#     hold's lines in results.ts, and a copy of a helper written over more than one line under a
#     name of its own.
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

if ! command -v node >/dev/null 2>&1; then
  echo "FAIL: node is not installed, so the mod's hooks could not be scanned"
  printf 'SUITE-RESULT passed=0 failed=1\n'
  exit 1
fi

HOOKS="$ROOT/payload/mods/bigger-is-better/hooks"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/test-bigger-is-better-refusals.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT

cat >"$TMP/scan.mjs" <<'JS'
// Prints one line per fault, as file:line and what it is, for the hooks folder given.
import { readdirSync, readFileSync } from 'node:fs'
const dir = process.argv[2]
const SHARED = ['passes.ts', 'watcher.ts', 'kept-values.ts']
const files = readdirSync(dir).filter(f => f.endsWith('.ts')).sort()
const text = Object.fromEntries(files.map(f => [f, readFileSync(`${dir}/${f}`, 'utf8')]))
const lineAt = (s, i) => s.slice(0, i).split('\n').length

// Comments blanked to spaces, so an index still names its line.
const uncommented = s => s.replace(/\/\*[\s\S]*?\*\//g, m => m.replace(/[^\n]/g, ' ')).replace(/^[ \t]*\/\/.*$/gm, m => ' '.repeat(m.length))

// Runtime imports between the hook files: a line that imports only types is erased.
const imports = f => {
  const out = new Set()
  // No quote before the path, so a match stops at its own import's path and never runs into the next import.
  for (const m of text[f].matchAll(/^import (?!type )[^']*?from '\.\/([a-z0-9-]+\.ts)'/gms)) if (text[m[1]]) out.add(m[1])
  return out
}
const graph = Object.fromEntries(files.map(f => [f, imports(f)]))
const reaches = (from, to) => {
  const seen = new Set()
  const todo = [...graph[from]]
  while (todo.length) {
    const f = todo.pop()
    if (f === to) return true
    if (seen.has(f)) continue
    seen.add(f)
    todo.push(...graph[f])
  }
  return false
}

const bodyOf = line => line.replace(/^(?:export )?const [A-Za-z0-9_$]+\s*=\s*/, '').replace(/\s+/g, '')
// A helper whose whole body is on its declaring line: an arrow, with every bracket it opens closed there.
const count = (s, c) => s.split(c).length - 1
const whole = line => line.includes('=>') && !/(=>|[{([,])\s*$/.test(line) && count(line, '(') === count(line, ')') && count(line, '{') === count(line, '}') && count(line, '[') === count(line, ']')
const exported = {}
for (const s of SHARED) {
  if (!text[s]) continue
  const names = new Map()
  for (const m of uncommented(text[s]).matchAll(/^export (?:async )?(?:function\*? |const |let |class )([A-Za-z0-9_$]+)(.*)$/gm)) names.set(m[1], whole(m[0]) ? bodyOf(m[0]) : null)
  for (const m of uncommented(text[s]).matchAll(/^export \{([^}]*)\}/gm)) for (const part of m[1].split(',')) { const name = part.trim().split(/\s+as\s+/).pop(); if (name) names.set(name, null) }
  exported[s] = names
}

const found = []
for (const f of files) {
  const src = uncommented(text[f])
  // Copies of a shared export, in a file that can import it.
  if (!SHARED.includes(f) && !/-format-\d+\.ts$/.test(f)) {
    for (const s of SHARED) {
      if (!exported[s] || reaches(s, f)) continue
      for (const m of src.matchAll(/^(?:export )?(?:async )?(?:function\*? |const |let |class )([A-Za-z0-9_$]+)(.*)$/gm)) {
        const line = lineAt(src, m.index)
        if (exported[s].has(m[1])) { found.push(`${f}:${line} keeps its own ${m[1]}, which ${s} exports`); continue }
        if (!whole(m[0])) continue
        const body = bodyOf(m[0])
        for (const [name, b] of exported[s]) if (b !== null && b === body) found.push(`${f}:${line} keeps ${m[1]}, a copy of ${s}'s ${name}`)
      }
    }
  }
  // A refusal built from a step's failure line with words beside it, outside `unkept`.
  let scanned = src
  if (f === 'step.ts') {
    const at = scanned.search(/^export function unkept\(/m)
    if (at >= 0) {
      // The body opens with the brace that ends the declaring line, after any return type.
      const open = at + scanned.slice(at).search(/\{[ \t]*\n/)
      let depth = 0, end = open
      for (; end < scanned.length; end++) { if (scanned[end] === '{') depth++; else if (scanned[end] === '}' && --depth === 0) break }
      scanned = scanned.slice(0, at) + scanned.slice(at, end + 1).replace(/[^\n]/g, ' ') + scanned.slice(end + 1)
    }
  }
  for (const m of scanned.matchAll(/\bdeny:\s*`/g)) {
    const start = m.index + m[0].length
    const body = template(scanned, start)
    if (/\$\{\s*[A-Za-z_$][A-Za-z0-9_$]*\.said\s*\}/.test(body) && !/^\$\{\s*[A-Za-z_$][A-Za-z0-9_$]*\.said\s*\}$/.test(body)) found.push(`${f}:${lineAt(scanned, m.index)} words a failure line with its own advice: \`${body.slice(0, 70)}\``)
  }
}
for (const l of found) console.log(l)
console.log(`SCANNED\t${files.length}\t${Object.keys(exported).length}`)

// The text of a template literal whose first character is at `i`, up to its closing backtick, with
// quotes and nested templates inside each `${...}` followed.
function template(s, i) {
  const from = i
  while (i < s.length) {
    const c = s[i]
    if (c === '\\') { i += 2; continue }
    if (c === '`') return s.slice(from, i)
    if (c === '$' && s[i + 1] === '{') { i = expression(s, i + 2); continue }
    i++
  }
  return s.slice(from)
}
function expression(s, i) {
  let depth = 1
  while (i < s.length && depth > 0) {
    const c = s[i]
    if (c === "'" || c === '"') { i++; while (i < s.length && s[i] !== c) i += s[i] === '\\' ? 2 : 1; i++; continue }
    if (c === '`') { const inner = template(s, i + 1); i += inner.length + 2; continue }
    if (c === '{') depth++
    else if (c === '}') depth--
    i++
  }
  return i
}
JS

scan(){ node "$TMP/scan.mjs" "$1"; }

out="$(scan "$HOOKS" 2>&1)"; rc=$?
found="$(printf '%s\n' "$out" | grep -v '^SCANNED	')"
scanned="$(printf '%s\n' "$out" | grep '^SCANNED	' | cut -f2)"
shared="$(printf '%s\n' "$out" | grep '^SCANNED	' | cut -f3)"
[ "$rc" -eq 0 ] && [ "${scanned:-0}" -gt 0 ] && [ "${shared:-0}" -eq 3 ] && check "the scan read the hook files and the three shared modules" ok || check "the scan read the hook files and the three shared modules" "exit=$rc out=$out"
[ -z "$found" ] && check "no hook file words a failure line outside unkept or keeps its own copy of a shared helper" ok || check "no hook file words a failure line outside unkept or keeps its own copy of a shared helper" "$(printf '%s' "$found" | tr '\n' '|')"

# The positive controls, in a copy of the hooks: a helper copied under its own name and under
# another, a refusal that adds advice to a failure line, and one that is the line alone.
mkdir -p "$TMP/hooks"
cp "$HOOKS"/*.ts "$TMP/hooks/"
printf '%s\n' "const clip = (text: string, max = 120) => (text.length > max ? \`\${text.slice(0, max - 3)}...\` : text)" >>"$TMP/hooks/design.ts"
named_at="$(wc -l <"$TMP/hooks/design.ts" | tr -d ' ')"
printf '%s\n' "const unpunctuated = (text: string) => text.replace(/[.\\s]+\$/, '')" >>"$TMP/hooks/design.ts"
renamed_at="$(wc -l <"$TMP/hooks/design.ts" | tr -d ' ')"
printf '%s\n' "async function planted(\$: EngineInterface) {" "  const read = await step(\$, 'read a planted thing', 'nothing', () => Promise.resolve(1))" "  if ('said' in read) return { deny: \`\${read.said} Send it again, and if it fails again tell Dan.\` }" "  if ('said' in read) return { deny: \`\${read.said}\` }" "}" >>"$TMP/hooks/pairings.ts"
worded_at="$(( $(wc -l <"$TMP/hooks/pairings.ts" | tr -d ' ') - 2 ))"
planted="$(comm -13 <(printf '%s\n' "$found" | sort) <(scan "$TMP/hooks" | grep -v '^SCANNED	' | sort) | cut -d' ' -f1 | sort | tr '\n' ' ')"
want="$(printf '%s\n' "design.ts:$named_at" "design.ts:$renamed_at" "pairings.ts:$worded_at" | sort | tr '\n' ' ')"
[ "$planted" = "$want" ] && check "a helper copied under its own name and under another, and a refusal adding advice to a failure line, each planted in a copy of the hooks, are found by the same scan, and a refusal that is the line alone is not" ok || check "a helper copied under its own name and under another, and a refusal adding advice to a failure line, each planted in a copy of the hooks, are found by the same scan, and a refusal that is the line alone is not" "found beyond the real tree's: [$planted], wanted [$want]"

echo "passed: $pass, failed: $fail"
printf 'SUITE-RESULT passed=%s failed=%s\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
