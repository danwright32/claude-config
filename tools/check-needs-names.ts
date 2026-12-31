import { readFileSync } from 'node:fs'
import { NEEDS, needsRead } from '../payload/mods/mod-kit/hooks/needsdan.ts'

const TITLE = '- **Ask Dan only what needs him**'
const NAMED = /(?:^|[:,])\s+(?:and\s+)?([^:,()]+?) \(`([a-z-]+)`/g
const USAGE = 'usage: node tools/check-needs-names.ts <rules file>\nexit 0: the rules and the guard list the same names; 1: they differ; 2: the file could not be read'

const file = process.argv[2]
if (file === undefined || process.argv.length !== 3) {
  console.error(USAGE)
  process.exit(2)
}

let text = ''
try {
  text = readFileSync(file, 'utf8')
} catch (err) {
  console.error(`check-needs-names: ${file} could not be read (${err instanceof Error ? err.message : String(err)}), so nothing was compared.`)
  process.exit(2)
}

const rule = text.split('\n').find(line => line.startsWith(TITLE))
if (rule === undefined) {
  console.error(`check-needs-names: ${file} has no rule that starts "${TITLE}", so there are no names to compare with the guard's.`)
  process.exit(1)
}

const listed = [...rule.matchAll(NAMED)].map(found => ({ words: String(found[1]).trim(), name: String(found[2]) }))
const names = listed.map(one => one.name)
const kinds = Object.keys(NEEDS)
const faults = [
  ...(listed.length === 0 ? [`the rule lists no name in the form: words (\`name\`)`] : []),
  ...kinds.filter(kind => !names.includes(kind)).map(kind => `the guard takes "${kind}" and the rule does not list it`),
  ...names.filter(name => !kinds.includes(name)).map(name => `the rule lists "${name}" and the guard does not take it`),
  ...names.filter((name, at) => names.indexOf(name) !== at).map(name => `the rule lists "${name}" twice`),
  ...listed.flatMap(({ words, name }) => {
    const read = needsRead(words)
    return !kinds.includes(name) || read.kind === name ? [] : [`the rule's words "${words}" stand beside "${name}", and the guard reads them as ${read.kind === undefined ? 'no kind' : `"${read.kind}"`}`]
  }),
]

if (faults.length > 0) {
  for (const fault of faults) console.error(`check-needs-names: ${fault}.`)
  console.error(`check-needs-names: the names in ${file} and in payload/mods/mod-kit/hooks/needsdan.ts differ. Change both in the same commit, the words beside a name in READ_AS included.`)
  process.exit(1)
}
console.log(`check-needs-names: ${names.length} names, the same in the rule and in the guard, each read from the rule's own words.`)
