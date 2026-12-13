// The command line entry of mod-kit's reading of text laid out for a fixed width font
// (claude-config#4512): laidOut and NARROW_RULE in a mods folder's mod-kit/hooks/shown.ts, for
// tools/lib/question_layout.py, which is Python and so cannot call them. The scan of a mod's
// source and the check of a picker when it is asked read a text through the same function, so
// what counts as a column or a rule is written once, in mod-kit's file, and nowhere here.
//
//   node --experimental-strip-types --no-warnings question-text.mjs <shown.ts> < {"texts": [...], "units": [...]}
//
// Prints one JSON object: "limit", the most characters a rule may hold (NARROW_RULE); "texts", one
// entry per text in the order sent, null where nothing in it is laid out for a fixed width font,
// else what laidOut answered ({"what": "columns", "line"} or {"what": "rule", "line", "length"});
// and "units", the same for each unit repeated one time more than the limit, which is how a text
// repeated a number of times nobody can read is judged.
//
// Exit codes, each distinct (L11): 0 judged, 2 the input or mod-kit's file could not be read, or
// the file does not export the two (said on stderr, and nothing is printed, so a caller never
// takes an unreadable run for a pass).
import { readFileSync } from 'node:fs'
import { pathToFileURL } from 'node:url'

const refuse = why => {
  process.stderr.write(`question-text: ${why}\n`)
  process.exit(2)
}

const file = process.argv[2]
if (process.argv.length !== 3 || !file) refuse('usage: question-text.mjs <path to mod-kit/hooks/shown.ts>, with {"texts": [...], "units": [...]} on standard input')

let kit
try {
  kit = await import(pathToFileURL(file).href)
} catch (err) {
  refuse(`${file} could not be loaded (${err instanceof Error ? err.message : String(err)})`)
}
if (typeof kit.laidOut !== 'function') refuse(`${file} exports no laidOut, the reading of text laid out for a fixed width font`)
if (!Number.isInteger(kit.NARROW_RULE) || kit.NARROW_RULE < 1) refuse(`${file} exports no NARROW_RULE that is a whole number above zero`)

let input
try {
  input = JSON.parse(readFileSync(0, 'utf8'))
} catch (err) {
  refuse(`its input is not JSON (${err instanceof Error ? err.message : String(err)})`)
}
const listOf = name => {
  const list = typeof input === 'object' && input !== null && !Array.isArray(input) ? input[name] : undefined
  if (!Array.isArray(list) || list.some(text => typeof text !== 'string')) refuse(`its input holds no list of texts named ${name}`)
  return list
}
const texts = listOf('texts')
const units = listOf('units')
const out = {
  limit: kit.NARROW_RULE,
  texts: texts.map(text => kit.laidOut(text) ?? null),
  units: units.map(unit => (unit === '' ? null : (kit.laidOut(unit.repeat(kit.NARROW_RULE + 1)) ?? null))),
}
process.stdout.write(`${JSON.stringify(out)}\n`)
