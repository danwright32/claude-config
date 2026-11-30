// The parts of one rule that read words and git's answers, and ask nothing themselves (#3932): on a
// detached head, which names no branch and so no issue, a plain merge of one commit is not asked
// about a look changing file where every commit it brings in is already on the remote's default
// branch as the checkout last fetched it. register.ts puts the questions to git and holds the merge
// as before wherever one of these readers says no. Callers can rely on each reader answering no
// for anything it does not recognize whole: none of them guesses toward letting a merge through.
import { defaultBranchRef } from './rules.ts'

// The options of `git merge` that only choose whether and how the merge is recorded, or how much
// git prints. Any other option holds the merge: a strategy or a strategy option changes what lands.
const RECORDING_ONLY: ReadonlySet<string> = new Set(['--ff', '--no-ff', '--ff-only', '--commit', '--no-commit', '--edit', '-e', '--no-edit', '--stat', '-n', '--no-stat', '-q', '--quiet', '-v', '--verbose', '--progress', '--no-progress'])

// FETCH_HEAD is not one commit: it is every commit the last fetch marked for merging, and git
// merges them all, where a question about the name reads the first alone. Any spelling that starts
// with it is taken the same way, in either case, since a disk that ignores case opens the same file.
const MANY_COMMITS = /^fetch_head/i

/**
 * Whether a command's words are a plain merge of one commit: `git`, then nothing before `merge` but
 * the folder it runs in (`-C <folder>`), then recording options and one name. Not so with a setting
 * on the command (`env`, which can hand git a merge driver), any other option before `merge` (`-c`
 * can too), a git named by a path, a second name (each further name is another side merged in), a
 * name that stands for more than one commit (`FETCH_HEAD`), or a `--`.
 */
export const plainMerge = (words: readonly string[], env: readonly string[] = []): boolean => {
  if (env.length || words[0] !== 'git') return false
  let i = 1
  while (words[i] === '-C' && words[i + 1] !== undefined) i += 2
  if (words[i] !== 'merge') return false
  const rest = words.slice(i + 1)
  const names = rest.filter(w => !w.startsWith('-'))
  return names.length === 1 && !MANY_COMMITS.test(names[0] as string) && rest.every(w => !w.startsWith('-') || RECORDING_ONLY.has(w))
}

/** What to ask git to learn where the head stands and which branch is the remote's default, in one question. */
export const HEAD_AND_DEFAULT = ['rev-parse', '--symbolic-full-name', 'HEAD', 'refs/remotes/origin/HEAD'] as const

/**
 * The ref of the remote's default branch, from git's answer to HEAD_AND_DEFAULT, where that answer
 * says the head is detached: `HEAD` for a head on no branch, then the branch the remote's own HEAD
 * names in full. None where the head is on a branch, where the checkout records no default branch
 * (git fails, or names the remote's HEAD itself, a plain reference somebody set), or where the
 * answer is anything else.
 */
export const detachedDefaultRef = (out: string): string | undefined => {
  const lines = out.split('\n')
  const named = lines[1] ?? ''
  if (lines.length !== 3 || lines[0] !== 'HEAD' || lines[2] !== '' || !named.startsWith('refs/remotes/origin/')) return undefined
  const branch = named.slice('refs/remotes/origin/'.length)
  return branch !== 'HEAD' && defaultBranchRef(branch) === named ? named : undefined
}

/** What to ask git for the newest line of a reference's own log: the commit it left the reference at, and what wrote it. */
export const newestLogLine = (ref: string): string[] => ['log', '-g', '-n', '1', '--format=%H%x00%gs', ref, '--']

/**
 * Whether the newest line of a remote tracking reference's own log says a fetch or a pull left it
 * at `sha`, the commit it holds now. Not so for a reference with no log, one set by hand (git logs
 * `update-ref` with no such words), one a push moved, or one whose file was written without its
 * log, which then stops at another commit.
 */
export const fetchedAt = (out: string, sha: string): boolean => {
  const line = /^([0-9a-f]{40,64})\0(?:fetch|pull)[ :][^\n]*\n$/.exec(out)
  return line !== null && line[1] === sha
}

/** What to ask git for the settings that change how any merge combines files: a default merge driver, or a strategy of the checkout's own. */
export const MERGE_SETTINGS = ['config', '--get-regexp', '^(merge\\.default|pull\\.twohead|pull\\.octopus)$'] as const

/** What to ask git for the merge driver each file is given. */
export const mergeAttrs = (files: readonly string[]): string[] => ['check-attr', '-z', 'merge', '--', ...files]

/**
 * Whether git's answer to mergeAttrs names no merge driver for any of `files`: each file once, in
 * the order asked, with the attribute unspecified, which leaves it to git's own three way merge.
 */
export const noMergeDriver = (out: string, files: readonly string[]): boolean => {
  const parts = out.split('\0')
  if (!files.length || parts.pop() !== '' || parts.length !== files.length * 3) return false
  return files.every((f, i) => parts[i * 3] === f && parts[i * 3 + 1] === 'merge' && parts[i * 3 + 2] === 'unspecified')
}

/** What the guard's log says of look changing files a merge into a detached head was not asked about: the files, the command, and the commit of the default branch it was read against. */
export const mainsOwnSaid = (said: string, files: readonly string[], ref: string, sha: string): string =>
  `design-round-guard: not asked about ${files.join(', ')}, which \`${said}\` brings into a detached head from commits already on the default branch (${ref} at ${sha.slice(0, 12)}, as last fetched): a look change already on the default branch has shipped (#3279, #3932).`
