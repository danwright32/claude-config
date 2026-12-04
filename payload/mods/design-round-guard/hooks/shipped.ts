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
//   - Those answers are read before the command line runs, so a line that writes a file git reads
//     its settings or attributes from is judged by answers the write makes stale. So every file is
//     asked about where a command anywhere on the line may write such a file.
// Callers can rely on this: every question put to git changes nothing, none is put unless a file is
// about to go unasked, and a file is left unasked only where every answer was read and said so.
import { TRY_FIRST, listed, resolvePath, settingShape, settingsGiven } from './rules.ts'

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

/**
 * One file a command on the line writes, through a redirect or by the words of a command that
 * otherwise only reads (`own`, rules.ts readerWrites): with the file's whole path where its name
 * can be placed on disk (rules.ts namesOneFile) and none where it cannot. `said` is the command,
 * as a refusal quotes it.
 */
export type LineWrite = { said: string; path?: string; own?: true }

/** The question for the two folders a checkout keeps its own files in: its own, and the one it shares with the checkouts beside it. */
export const GIT_FOLDERS_ASK: readonly string[] = ['rev-parse', '--path-format=absolute', '--git-dir', '--git-common-dir']

/**
 * The question that lists every setting that reads another file in, a settings file or the
 * attributes file, each with the file that holds the setting. It exits 1 saying nothing where no
 * such setting is set.
 */
export const READ_IN_ASK: readonly string[] = ['config', '-z', '--get-regexp', '--show-origin', '^(include\\.path|includeif\\..*\\.path|core\\.attributesfile)$']

/**
 * Whether a file is one git reads its settings or attributes from by its name alone, whatever the
 * checkout: anything under a folder named `.git`, an attributes file in a working folder, the
 * person's settings file, the settings and attributes files under a settings folder (`git/config`,
 * `git/attributes`), and the ones git was installed with (`gitconfig`, `gitattributes`). Capitals
 * are not told apart, as a disk may not tell them apart, and a path into a file's other fork is
 * taken for the file.
 */
export const namedAsGits = (path: string): boolean => {
  const parts = path.toLowerCase().split('/')
  const name = parts[parts.length - 1] as string
  return /(^|\/)\.git(\/|$)/.test(path.toLowerCase()) || parts.includes('..namedfork') || ['.gitattributes', 'gitattributes', '.gitconfig', 'gitconfig'].includes(name) || (parts[parts.length - 2] === 'git' && (name === 'config' || name === 'attributes'))
}

/** The two folders in what GIT_FOLDERS_ASK prints, one whole path a line. Undefined where the answer is anything else. */
export const gitFolders = (stdout: string): readonly string[] | undefined => {
  const lines = stdout.split('\n')
  return lines.pop() === '' && lines.length === 2 && lines.every(l => l.startsWith('/')) ? lines : undefined
}

/**
 * The files in what READ_IN_ASK prints, each by its whole path: the file that holds the setting
 * (`file:` and its path, from the top of the checkout where it is not whole), a null character,
 * the setting's name on its own line before its value, and a null character. A settings file
 * named by a path that is not whole is read in from beside the file that names it. Undefined
 * where the answer is not that, or names a file the guard cannot place: one named from a place
 * that is no file, the attributes file by a path that is not whole (git reads that from the
 * folder it runs in), another person's home folder, or a path git fills in.
 */
export const readInFiles = (stdout: string, tree: string, home: string): readonly string[] | undefined => {
  const parts = stdout.split('\0')
  if (parts.pop() !== '' || parts.length % 2 !== 0) return undefined
  const files: string[] = []
  for (let i = 0; i < parts.length; i += 2) {
    const origin = parts[i] as string
    const [key, ...rest] = (parts[i + 1] as string).split('\n')
    const value = rest.join('\n')
    if (!rest.length || !/^(?:include\.path|includeif\..*\.path|core\.attributesfile)$/.test(key as string)) return undefined
    if (value === '' || value.includes('\n') || value.startsWith('%(') || (value.startsWith('~') && value !== '~' && !value.startsWith('~/'))) return undefined
    if (value.startsWith('/') || value.startsWith('~')) files.push(resolvePath(value, '/', home))
    else if (key === 'core.attributesfile' || !origin.startsWith('file:') || origin === 'file:') return undefined
    else files.push(resolvePath(`${resolvePath(origin.slice('file:'.length), tree, home)}/../${value}`, '/', home))
  }
  return files
}

// What a refusal says such a write may be, after the words that say how it is written.
const MAY_BE_GITS = 'a file git reads its settings or attributes from'

/**
 * Why a merge's files are all asked about for what the line writes: a write names a file the
 * guard cannot place, a file is one of git's by its name (namedAsGits), or git says so: the file
 * is inside a folder the checkout keeps its own files in, or a setting reads it in. Undefined
 * where no write is any of those, which is every write to a log or a note. git is asked only
 * where a write is left to ask about, and where it cannot answer, or answers in a form the guard
 * cannot read, the write may be such a file.
 */
export const writesGitsFile = async (ask: AskGit, writes: readonly LineWrite[], tree: string, home: string): Promise<string | undefined> => {
  const unplaced = writes.find(w => w.path === undefined)
  if (unplaced !== undefined) return `writes a file ${unplaced.own ? 'by its own words' : 'through a redirect'} whose name the guard could not read (\`${unplaced.said}\`), which may be ${MAY_BE_GITS}`
  const placed = writes as readonly (LineWrite & { path: string })[]
  const wrote = (w: LineWrite & { path: string }): string => `writes ${w.path} (\`${w.said}\`), a file git may read its settings or attributes from`
  const named = placed.find(w => namedAsGits(w.path))
  if (named !== undefined) return wrote(named)
  const first = placed[0]
  if (first === undefined) return undefined
  const unsaid = (what: string, why: string): string => `writes ${first.path} (\`${first.said}\`), and git could not say ${what} (${why}), so that may be ${MAY_BE_GITS}`
  const same = (a: string, b: string): boolean => a.toLowerCase() === b.toLowerCase()
  const folders = await ask(GIT_FOLDERS_ASK)
  const kept = 'out' in folders ? gitFolders(folders.out) : undefined
  if (kept === undefined) return unsaid('where this checkout keeps its own files', 'why' in folders ? folders.why : 'git rev-parse named no two folders')
  const inside = placed.find(w => kept.some(folder => same(w.path, folder) || same(w.path.slice(0, folder.length + 1), `${folder}/`)))
  if (inside !== undefined) return wrote(inside)
  const read = await ask(READ_IN_ASK)
  if (notSet(read)) return undefined
  if ('why' in read) return unsaid('which files its settings read in', read.why)
  const files = readInFiles(read.out, tree, home)
  if (files === undefined) return unsaid('which files its settings read in', 'git listed them in a form the guard could not read, or named one it could not place')
  const readIn = placed.find(w => files.some(f => same(w.path, f)))
  return readIn === undefined ? undefined : wrote(readIn)
}

/** What a refusal says of files asked about because the checkout's history is not stored history; `why` where git could not answer the second question. */
export const graftedSaid = (said: string, why?: string): string =>
  why === undefined
    ? `The guard asked git twice for the newest commit \`${said}\` shares with the default branch, as this checkout reads its history and again reading only stored history, and the two answers differ: a graft or a replaced commit in this checkout joins commits that stored history does not. So nothing it brings in was taken as already on the default branch, and each file is asked about.`
    : `The guard asked git for the newest commit \`${said}\` shares with the default branch as this checkout reads its history, and git could not answer the same question reading only stored history, with no graft or replaced commit (${why}). So nothing it brings in was taken as already on the default branch, and each file is asked about.`

/** What a refusal says of a file asked about because a merge program is named for it. */
export const mergeProgramSaid = (file: string, program: string): string =>
  `git would hand ${file} to a merge program this checkout's settings name (merge.${program}.driver), so what the merge leaves in it may not be what the default branch holds, and it is asked about like any other look change.`

/** What a refusal says of files asked about because the command's own settings may name a merge program, or its line may write a file git reads one from (`given` says which). */
export const mergeSettingsSaid = (said: string, given: string): string =>
  `The command ${given}, so the guard could not tell which merge program git would run for the files \`${said}\` brings in, and each one is asked about.`

/**
 * The way on a refusal gives where the files are asked about for what the line writes
 * (writesGitsFile): the move as its own command has no such write to judge, so it is to be tried
 * before anything is asked of Dan. It opens with the words a refusal finds it by (rules.ts
 * TRY_FIRST), which says it before the ways that ask him.
 */
export const lineWriteWay = (said: string): string => `${TRY_FIRST}run \`${said}\` as its own command, with no other command on its line: the guard then judges it without the write this line makes.`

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
 * givesMergeProgram), nothing on its line may write a file git reads its settings or attributes
 * from (`writes`, judged by writesGitsFile in the checkout at `tree`, with the home folder
 * `home`) and no merge program is named for any of them. The attributes are read both
 * as the checkout holds them and as `commit` does: a merge reads the checkout's, and a rebase
 * reads them from the commit it moves onto (measured with git 2.51.1).
 */
export const stillAsked = async (ask: AskGit, q: { commit: string; tip: string; shared: string; files: readonly string[]; said: string; given: string | undefined; writes: readonly LineWrite[]; tree: string; home: string }): Promise<ReadonlyMap<string, string>> => {
  const every = (why: string): ReadonlyMap<string, string> => new Map(q.files.map(f => [f, why]))
  const stored = await ask(['merge-base', q.commit, q.tip], true)
  if ('why' in stored) return every(graftedSaid(q.said, stored.why))
  if (stored.out.trim() !== q.shared) return every(graftedSaid(q.said))
  if (q.given !== undefined) return every(mergeSettingsSaid(q.said, q.given))
  const written = await writesGitsFile(ask, q.writes, q.tree, q.home)
  if (written !== undefined) return every(`${mergeSettingsSaid(q.said, written)} ${lineWriteWay(q.said)}`)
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
