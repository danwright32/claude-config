// What must also hold before a merge of the default branch, or a rebase onto it, is not asked about
// a look changing file (claude-config#3990).
//
// rules.ts `beyondDefault` takes a file as shipped where the commit being taken in holds it exactly
// as the newest commit it shares with the default branch does. A checkout's own records can make
// that reading wrong, or make the merge leave something else in the file, with the merge command
// itself an ordinary one:
//   - A graft (a line in the graft file, or a commit replaced by one with other parents) makes git
//     read a branch as an ancestor of the default branch that stored history does not join to it.
//     So the shared commit is asked for a second time reading only stored history, and the two
//     answers must be the same commit.
//   - git hands a file both sides changed to a merge program where the file's `merge` attribute,
//     or `merge.default` for a file with none, names one the settings hold (`merge.<name>.driver`),
//     and the file comes out as that program writes it. So a file a program is named for is asked
//     about, and so is every file where the command gives merge settings of its own or changes
//     which attributes git reads.
// Callers can rely on this: every question put to git changes nothing, none is put unless a file is
// about to go unasked, and a file is left unasked only where every answer was read and said so.
import { listed, settingShape, settingsGiven } from './rules.ts'

/**
 * git run so that it reads only stored history: no replaced commit (`--no-replace-objects`) and no
 * graft file, which only the variable turns off; the path it names can never be a file. Set with
 * `env`, so the rest of git's environment is the one every other question is asked in.
 */
export const STORED_GIT: readonly string[] = ['/usr/bin/env', 'GIT_GRAFT_FILE=/dev/null/none', 'git', '--no-replace-objects']

/** The question that lists every merge program a checkout's settings hold: it exits 1 saying nothing where they hold none. */
export const MERGE_PROGRAMS_ASK: readonly string[] = ['config', '-z', '--get-regexp', '^merge\\..*\\.driver$']

/**
 * The names of the merge programs in what that question prints, each setting's name on its own
 * line before its value and a null character after each. Undefined where any name is not a
 * `merge.<name>.driver`, so an answer the guard cannot read is never taken as naming none.
 */
export const mergeProgramNames = (stdout: string): ReadonlySet<string> | undefined => {
  const names = new Set<string>()
  for (const entry of stdout.split('\0')) {
    if (entry === '') continue
    const name = /^merge\.(.+)\.driver$/.exec(entry.split('\n')[0] as string)?.[1]
    if (name === undefined) return undefined
    names.add(name)
  }
  return names
}

/**
 * Each file's `merge` attribute in what `git check-attr -z merge` prints: the file, the
 * attribute's name and its value, a null character after each. Undefined where the answer is not
 * whole triples about that attribute.
 */
export const mergeAttrs = (stdout: string): ReadonlyMap<string, string> | undefined => {
  const parts = stdout.split('\0')
  if (parts.pop() !== '' || parts.length % 3 !== 0) return undefined
  const attrs = new Map<string, string>()
  for (let i = 0; i < parts.length; i += 3) {
    if (parts[i + 1] !== 'merge') return undefined
    attrs.set(parts[i] as string, parts[i + 2] as string)
  }
  return attrs
}

/**
 * The merge program git would run for a file, by name, or none. git looks a name up among the
 * programs the settings hold before its own ways of merging, so a program named like one of those
 * is run. The name is the attribute's value, or for a file with no attribute what `merge.default`
 * holds. git prints `unspecified` both for no attribute and for an attribute of that very word, so
 * both readings are tried; an attribute that is only set or unset prints as a word a program could
 * be named, and is read as that name. Each of those can only ask more.
 */
export const mergeProgramFor = (attr: string, byDefault: string | undefined, programs: ReadonlySet<string>): string | undefined =>
  (attr === 'unspecified' ? [byDefault, attr] : [attr]).find((name): name is string => name !== undefined && programs.has(name))

// The settings that change which attributes git reads for a file, by their names in small letters:
// an attributes file outside the checkout, the commit attributes are read from, and whether a
// name's capitals count when an attribute line is matched against it. The guard's own check-attr
// questions are put without the command's settings, so with one of these on the command git may
// read a merge attribute for a file that those questions do not.
const ATTRIBUTE_SETTINGS: ReadonlySet<string> = new Set(['core.attributesfile', 'attr.tree', 'core.ignorecase'])

/**
 * How a merge or rebase command itself may name a merge program the guard's own questions do not
 * see: a `-c` or `--config-env` setting that is `merge.default`, a `merge.<name>.driver`, one that
 * reads a settings file in, one that changes which attributes git reads for a file
 * (ATTRIBUTE_SETTINGS), or one whose name the guard cannot read; where git reads a file's
 * attributes from (`--attr-source`, GIT_ATTR_SOURCE, GIT_ATTR_NOSYSTEM); or the settings files
 * themselves (a GIT_CONFIG variable, HOME, XDG_CONFIG_HOME). Undefined where it gives none: any
 * other setting names no merge program. `lead` is how many of the command's words come before its
 * subcommand.
 */
export const givesMergeProgram = (words: readonly string[], lead: number, env: readonly string[]): string | undefined => {
  for (const { option, key } of settingsGiven(words, lead)) {
    if (key.includes('$') || key.includes('`')) return `gives git a setting of its own (${option}) whose name the guard could not read`
    const name = key.toLowerCase()
    if (name === 'merge.default' || settingShape(key) === 'merge.*.driver' || /^include(?:if)?\./.test(name) || ATTRIBUTE_SETTINGS.has(name)) return `gives git a setting of its own (${option} ${key})`
  }
  if (words.slice(1, lead).some(w => w === '--attr-source' || w.startsWith('--attr-source='))) return "tells git where to read a file's attributes from (--attr-source)"
  const variable = env.map(s => s.slice(0, Math.max(0, s.indexOf('=')))).find(n => n.startsWith('GIT_CONFIG') || n === 'GIT_ATTR_SOURCE' || n === 'GIT_ATTR_NOSYSTEM' || n === 'HOME' || n === 'XDG_CONFIG_HOME')
  return variable === undefined ? undefined : `runs with ${variable} set, which changes the settings or attributes git reads`
}

/** What a refusal says of files asked about because the checkout's history is not stored history; `why` where git could not answer the second question. */
export const graftedSaid = (said: string, why?: string): string =>
  why === undefined
    ? `The guard asked git twice for the newest commit \`${said}\` shares with the default branch, as this checkout reads its history and again reading only stored history, and the two answers differ: a graft or a replaced commit in this checkout joins commits that stored history does not. So nothing it brings in was taken as already on the default branch, and each file is asked about.`
    : `The guard asked git for the newest commit \`${said}\` shares with the default branch as this checkout reads its history, and git could not answer the same question reading only stored history, with no graft or replaced commit (${why}). So nothing it brings in was taken as already on the default branch, and each file is asked about.`

/** What a refusal says of a file asked about because a merge program is named for it. */
export const mergeProgramSaid = (file: string, program: string): string =>
  `git would hand ${file} to a merge program this checkout's settings name (merge.${program}.driver), so what the merge leaves in it may not be what the default branch holds, and it is asked about like any other look change.`

/** What a refusal says of files asked about because the command's own settings may name a merge program. */
export const mergeSettingsSaid = (said: string, given: string): string =>
  `The command ${given}, so the guard could not tell which merge program git would run for the files \`${said}\` brings in, and each one is asked about.`

/** What a refusal says of files asked about because git could not say which merge program it would run. */
export const mergeProgramUnread = (said: string, why: string): string =>
  `The guard could not read which merge program git would run for the files \`${said}\` brings in (${why}), so each one is asked about.`

/** What the guard's log says of look changing files that stayed asked about though the merged commit holds them as the default branch does, and why. */
export const stillAskedSaid = (files: readonly string[], why: string): string => `design-round-guard: still asked about ${listed(files)}: ${why}`

/** git's answer to one question: what it printed, or why there is none, with its exit code and message where it ran and failed. */
export type GitAnswer = { out: string } | { why: string; code?: number; stderr?: string }
/** One question put to git in the checkout; `stored` puts it reading only stored history (STORED_GIT). */
export type AskGit = (args: readonly string[], stored?: boolean) => Promise<GitAnswer>

// git config's own way of saying a setting is not there: exit 1 and no message.
const notSet = (r: GitAnswer): boolean => 'why' in r && r.code === 1 && (r.stderr ?? '').trim() === ''

/**
 * Of the look changing files a merge of `commit` is about to go unasked about (`files`, each held
 * by `commit` exactly as `shared`, the newest commit it shares with the default branch's `tip`),
 * the ones still to ask about, each with what a refusal says of it. Empty where stored history
 * shares the same commit, the command gives no merge settings of its own (`given`, from
 * givesMergeProgram) and no merge program is named for any of them. The attributes are read both
 * as the checkout holds them and as `commit` does: a merge reads the checkout's, and a rebase
 * reads them from the commit it moves onto (measured with git 2.51.1).
 */
export const stillAsked = async (ask: AskGit, q: { commit: string; tip: string; shared: string; files: readonly string[]; said: string; given: string | undefined }): Promise<ReadonlyMap<string, string>> => {
  const every = (why: string): ReadonlyMap<string, string> => new Map(q.files.map(f => [f, why]))
  const stored = await ask(['merge-base', q.commit, q.tip], true)
  if ('why' in stored) return every(graftedSaid(q.said, stored.why))
  if (stored.out.trim() !== q.shared) return every(graftedSaid(q.said))
  if (q.given !== undefined) return every(mergeSettingsSaid(q.said, q.given))
  const unread = (why: string) => every(mergeProgramUnread(q.said, why))
  const set = await ask(MERGE_PROGRAMS_ASK)
  if (notSet(set)) return new Map()
  if ('why' in set) return unread(set.why)
  const programs = mergeProgramNames(set.out)
  if (programs === undefined) return unread("git listed the merge programs in its settings in a form the guard could not read")
  if (!programs.size) return new Map()
  const readings: ReadonlyMap<string, string>[] = []
  for (const source of [[], [`--source=${q.commit}`]]) {
    const r = await ask(['check-attr', '-z', ...source, 'merge', '--', ...q.files])
    if ('why' in r) return unread(r.why)
    const attrs = mergeAttrs(r.out)
    if (attrs === undefined || q.files.some(f => !attrs.has(f))) return unread('git check-attr did not answer for each file in a form the guard could read')
    readings.push(attrs)
  }
  let byDefault: string | undefined
  if (readings.some(attrs => q.files.some(f => attrs.get(f) === 'unspecified'))) {
    const r = await ask(['config', '--get', 'merge.default'])
    if ('out' in r) byDefault = r.out.replace(/\n$/, '')
    else if (!notSet(r)) return unread(r.why)
  }
  const asked = new Map<string, string>()
  for (const f of q.files) {
    const program = readings.map(attrs => mergeProgramFor(attrs.get(f) as string, byDefault, programs)).find(name => name !== undefined)
    if (program !== undefined) asked.set(f, mergeProgramSaid(f, program))
  }
  return asked
}
