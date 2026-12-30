import { RULE_VERSION, barFor, type FileGrowth, type KeptReading, type Ranked } from './rules.ts'

export type GrowthReading = KeptReading & { sha: string; ranked: Ranked; tracked: string[] }

export const KEPT_FORMAT = 1
export const KEPT_FOLDER = 'growth'
export const KEPT_LOOK_MS = 2_000
export const KEPT_SWEEP_MINUTES = 48 * 60
export const KEPT_NONE = 3
export const KEPT_READ_BYTES = 4_194_304

export const keptName = (repo: string): string => `${encodeURIComponent(repo)}.json`

const barText = (repo: string): string => JSON.stringify(barFor(repo))

export const keptText = ({ key, repo, rev, rule, at, sha, ranked, tracked }: GrowthReading): string =>
  JSON.stringify({ format: KEPT_FORMAT, bar: barText(repo), key, repo, rev, rule, at, sha, ranked, tracked })

const isRecord = (v: unknown): v is Record<string, unknown> => typeof v === 'object' && v !== null && !Array.isArray(v)
const isNumber = (v: unknown): v is number => typeof v === 'number' && Number.isFinite(v)
const isNames = (v: unknown): v is string[] => Array.isArray(v) && v.every(x => typeof x === 'string')
const isGrowth = (v: unknown): v is FileGrowth =>
  isRecord(v) && isNumber(v.net) && isNumber(v.fixes) && (v.size === null || isNumber(v.size)) && (v.rank === null || isNumber(v.rank))
const isRanked = (v: unknown): v is Ranked => {
  if (!isRecord(v) || !isNames(v.top) || !isRecord(v.facts)) return false
  const facts = v.facts
  return Object.values(facts).every(isGrowth) && v.top.every(p => Object.hasOwn(facts, p))
}

const NOT_A_READING = { why: 'it is not a growth reading' }

export const readKept = (text: string, repo: string): { reading: GrowthReading } | { why: string } => {
  let v: unknown
  try {
    v = JSON.parse(text)
  } catch {
    return { why: 'it is not a whole growth reading' }
  }
  if (!isRecord(v)) return NOT_A_READING
  if (v.format !== KEPT_FORMAT || v.rule !== RULE_VERSION || v.bar !== barText(repo)) return { why: 'it was not kept by this version of the area check' }
  const { key, rev, at, sha, ranked, tracked } = v
  if (typeof key !== 'string' || typeof rev !== 'string' || typeof sha !== 'string' || !isNumber(at) || !isRanked(ranked) || !isNames(tracked)) return NOT_A_READING
  if (v.repo !== repo || !key.startsWith(`${repo} ${sha} `)) return { why: 'it is of another repository or commit than it says' }
  return { reading: { key, repo, rev, rule: RULE_VERSION, at, sha, ranked, tracked } }
}

export const LOOK_SCRIPT = [
  `[ -e "$1" ] || exit ${KEPT_NONE}`,
  '[ -f "$1" ] || { echo "it is not a file" >&2; exit 1; }',
  'cat "$1"',
].join('\n')

export const KEEP_SCRIPT = [
  'd=$1; f=$d/$2; want=$3; mins=$4; tmp=$f.$$.tmp',
  'mkdir -p "$d" || exit 1',
  `trap 'rm -f "$tmp"' EXIT`,
  'cat > "$tmp" || exit 1',
  'got=$(($(wc -c < "$tmp")))',
  'if [ "$got" -ne "$want" ]; then echo "only $got of its $want bytes arrived" >&2; exit 1; fi',
  'if [ -d "$f" ]; then echo "$f is a folder" >&2; exit 1; fi',
  'mv -f "$tmp" "$f" || exit 1',
  'find "$d" -type f \\( -name "*.json" -o -name "*.tmp" \\) -mmin "+$mins" -exec rm -f {} + 2>/dev/null',
  'exit 0',
].join('\n')
