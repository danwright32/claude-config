// One rule (#3932): on a detached head, which names no branch and so no issue, a plain merge of one
// commit that is the first thing its call runs is not asked about a look changing file where every
// commit it brings in is already on the
// remote's default branch as the checkout last fetched it. This file holds the readers of words
// and of git's answers, and the checks in their order (mainsOwnDetached); it runs nothing itself,
// and puts each question through the asker it is handed, which register.ts gives it. Where the
// head stands and what the remote's default branch is come from mod-kit's branch reader, as every
// mod's reading of a branch does. Callers can
// rely on each reader answering no for anything it does not recognize whole: none of them guesses
// toward letting a merge through.
import { defaultBranchRef } from './rules.ts'

// The options of `git merge` that only choose whether and how the merge is recorded, or how much
// git prints. Any other option holds the merge: a strategy or a strategy option changes what lands.
export const RECORDING_ONLY: ReadonlySet<string> = new Set(['--ff', '--no-ff', '--ff-only', '--commit', '--no-commit', '--edit', '-e', '--no-edit', '--stat', '-n', '--no-stat', '-q', '--quiet', '-v', '--verbose', '--progress', '--no-progress'])

// FETCH_HEAD is not one commit: it is every commit the last fetch marked for merging, and git
// merges them all, where a question about the name reads the first alone. Any name that holds the
// word is taken the same way, a worktree's own FETCH_HEAD named through another checkout included,
// in either case, since a disk that ignores case opens the same file.
const MANY_COMMITS = /fetch_head/i

// The programs a merge may be run behind and still be the same merge: each runs the words after it
// as they are, with the settings and the folder it was given, and has no option that changes
// either. Every other program mod-kit looks past is left out. xargs hands git more names from its
// input. env, sudo, doas, command, exec, stdbuf and arch can change the settings, the folder or the
// git that runs, by options mod-kit does not pass on. A shell reads files of its own before it
// runs anything. The rest are not shown to run the same merge.
const SAME_MERGE_BEHIND: ReadonlySet<string> = new Set(['rtk', 'nice', 'nohup', 'time', 'timeout', 'gtimeout'])

// mod-kit names a program a command is run behind by the last part of its path, so `./nice` is
// `nice` to it, and a file of any content can carry that name. The word as typed is not handed on,
// so it is read from the call's own text, which shows it only where the text holds nothing a shell
// rewrites before it runs (a quote, a backslash, a `$` or a backquote): every word is then in the
// text as typed, between spaces and the shell's own marks. Whether every such program in the text
// was typed as a bare name; a folder whose last part is one of the names is not told from the
// program, which holds the merge.
const bareRunners = (typed: string | undefined): boolean =>
  typed !== undefined && typed !== '' && !/['"\\$`]/.test(typed) && !typed.split(/[\s;&|()<>]+/).some(word => word.includes('/') && SAME_MERGE_BEHIND.has(word.split('/').pop() ?? ''))

// One word of a call's text that a shell hands on as typed: bare, or quoted whole with nothing in
// the quotes a shell rewrites, and ended by a blank, a mark that ends a command, or the text.
const TYPED_WORD = /(?:[A-Za-z0-9_.\/~+:@%,-]+|"[^"\\$`\n]*"|'[^'\n]*')(?=[ \t\n;&|]|$)/y

/**
 * The words `text` holds from `at` up to the first thing that is not such a word (TYPED_WORD), each
 * without its quotes, and where the last one ends.
 */
export const typedWords =(text: string, at: number): { words: string[]; end: number } => {
  const words: string[] = []
  let end = at
  for (;;) {
    let from = end
    while (text[from] === ' ' || text[from] === '\t') from++
    TYPED_WORD.lastIndex = from
    const word = TYPED_WORD.exec(text)?.[0]
    if (word === undefined) return { words, end }
    words.push(word.startsWith('"') || word.startsWith("'") ? word.slice(1, -1) : word)
    end = from + word.length
  }
}

/**
 * Whether a merge is the first thing its call runs, with nothing run beside it. The checks of
 * mainsOwnDetached read what the checkout records about its remote before the call runs, so a
 * command ahead of the merge in the same call can rewrite that record after it was read (a redirect
 * into the git folder, an option that names an output file, a program that writes), and a setting
 * made ahead of it can choose the git that runs or the files git reads. None of those is told from a
 * command that only reads, so all are refused alike. `typed` is the whole text of the call, `words`
 * and `behind` the merge as mod-kit read it, and `before` the words of every command mod-kit read
 * ahead of it. So only where mod-kit read nothing ahead of it but one `cd` to one folder, and the
 * text says the same: it opens with that `cd <folder> &&` or with nothing, then the programs the
 * merge runs behind, the first a bare name of SAME_MERGE_BEHIND, then the merge's own words, each a
 * word a shell hands on as typed (TYPED_WORD). After the merge the text ends, or goes on with `;`,
 * a new line, `&&` or `||`, which run what follows once the merge has ended; a pipe the merge
 * feeds, and a `&` anywhere after it, which can put the list the merge is in into the background,
 * run something beside it and are refused. A `&` inside quotes or a redirect written `&>` is not
 * told from that one.
 */
export const opensCall = (typed: string | undefined, words: readonly string[], behind: readonly string[], before: readonly (readonly string[])[]): boolean => {
  if (typed === undefined || before.length > 1) return false
  let run = typedWords(typed, 0)
  const cd = before[0]
  if (cd !== undefined) {
    if (cd.length !== 2 || cd[0] !== 'cd' || run.words.length !== 2 || run.words[0] !== 'cd' || run.words[1] !== cd[1]) return false
    const joined = /^[ \t]*&&/.exec(typed.slice(run.end))
    if (joined === null) return false
    run = typedWords(typed, run.end + joined[0].length)
  }
  const ahead = run.words.length - words.length
  if (words.some((word, k) => run.words[ahead + k] !== word)) return false
  if (ahead > 0 ? !behind.length || !SAME_MERGE_BEHIND.has(run.words[0] as string) : behind.length > 0) return false
  const rest = typed.slice(run.end)
  return /^[ \t]*(?:$|[;\n]|&&|\|\|)/.test(rest) && !/(?<![&<>|])&(?!&)/.test(rest)
}

/**
 * How a command is run, as mod-kit gives it for each command: the settings written for it, the
 * programs it is run behind, and whether xargs, find's -exec or rtk's proxy runs it. `typed` is the
 * whole text of the call the command was read from.
 */
export type RunAs = { env?: readonly string[]; behind?: readonly string[]; xargs?: boolean; found?: readonly string[]; proxied?: boolean; typed?: string }

/**
 * Whether a command's words are a plain merge of one commit: `git`, then nothing before `merge` but
 * the folder it runs in (`-C <folder>`, once), then recording options and one name with no brace
 * in it. Not so with a setting
 * on the command (`env`, which can hand git a merge driver), any other option before `merge` (`-c`
 * can too), a git named by a path, a second name (each further name is another side merged in), a
 * name that stands for more than one commit (`FETCH_HEAD`), or a `--`. Not so either for a command
 * run by xargs, by find or by rtk's proxy, which splits one word into the command itself, or behind
 * any program but those of SAME_MERGE_BEHIND, each typed as a bare name in a call whose text shows
 * how it was typed (bareRunners).
 */
export const plainMerge = (words: readonly string[], ran: RunAs = {}): boolean => {
  if (ran.env?.length || ran.xargs || ran.proxied || ran.found !== undefined || words[0] !== 'git') return false
  if (ran.behind?.some(name => !SAME_MERGE_BEHIND.has(name))) return false
  if (ran.behind?.length && !bareRunners(ran.typed)) return false
  // One folder at most: the guard judges the checkout the last `-C` names alone, and git runs in
  // the one all of them name together, which a second can make another checkout.
  const i = words[1] === '-C' && words[2] !== undefined ? 3 : 1
  if (words[i] !== 'merge') return false
  const rest = words.slice(i + 1)
  const names = rest.filter(w => !w.startsWith('-'))
  // A brace in the name is one name here and can be more than one to the shell that runs it.
  return names.length === 1 && !MANY_COMMITS.test(names[0] as string) && !/[{}]/.test(names[0] as string) && rest.every(w => !w.startsWith('-') || RECORDING_ONLY.has(w))
}

/** What mod-kit's branch reader says of a detached head when asked: that git calls the head detached, and the reference the remote's HEAD names, in full as git printed it. */
export type HeadStands = { detached?: true; defaultRef?: string }

/**
 * The ref of the remote's default branch, from what the branch reader says of a detached head. None
 * where the reader does not say the head is detached, where it hands on no reference, or where the
 * reference is not a branch of the remote written in full: a local branch or a tag can carry the
 * short name of the default branch, and the remote's HEAD naming itself is a plain reference
 * somebody set.
 */
export const remoteDefaultRef = (stands: HeadStands): string | undefined => {
  const named = stands.detached === true ? stands.defaultRef : undefined
  if (named === undefined || !named.startsWith('refs/remotes/origin/')) return undefined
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

/**
 * What to ask git for one replace ref, in the place git keeps them unless the GIT_REPLACE_REF_BASE
 * setting names another, which this does not read: nothing printed is none.
 */
export const ANY_REPLACE_REF = ['for-each-ref', '--count=1', '--format=%(refname)', 'refs/replace'] as const

/**
 * What to ask git for the settings that change how any merge combines files: a default merge
 * driver, a strategy of the checkout's own, or merge options set for a head on no branch, which git
 * reads under the branch name `HEAD` and which can name a strategy too.
 */
export const MERGE_SETTINGS = ['config', '--get-regexp', '^(merge\\.default|pull\\.twohead|pull\\.octopus|branch\\.HEAD\\.mergeoptions)$'] as const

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

/** git's answer to one question, or why it gave none, with its exit code and what it printed on standard error where it failed. */
export type GitSaid = { out: string } | { why: string; code?: number; stderr?: string }

/**
 * How the rule's questions are put, by whoever holds git. `git` puts one read only question in the
 * checkout, with replace refs switched off and the settings given where `apart` is passed. `commit`
 * gives the commit a name is, or none. `replaceBase` is the session's GIT_REPLACE_REF_BASE setting,
 * undefined where it is not set.
 */
export type Asks = {
  git: (args: string[], apart?: { env: Record<string, string> }) => Promise<GitSaid>
  commit: (name: string) => Promise<string | undefined>
  replaceBase: string | undefined
}

/**
 * Whether every commit a merge of `commit` brings into a detached head is the remote's default
 * branch's own, so that `looks`, the look changing files it brings, have shipped: the default
 * branch's ref and the commit it was last fetched at where every check passes, and which check did
 * not where one fails, which holds the merge. The checks, in order: `stands`, the branch reader's
 * answer for the checkout, says git calls the head detached and names a branch of the remote as
 * its default (remoteDefaultRef); that branch was fetched; the newest line of its own log
 * says a fetch or a pull left it at the commit it holds; the session's settings do not move replace
 * refs to a place the next question does not read (set to anything, an empty value included,
 * GIT_REPLACE_REF_BASE does); the checkout holds no replace ref, which swaps what any object holds
 * as the merge reads it, the default branch's own commits included; the commit is the default
 * branch's or an ancestor of it, asked with replace refs switched off and no graft file, either of
 * which can place any commit under another; the checkout sets no default merge driver, no merge
 * strategy and no merge options of its own; and no merge driver is named for any of `looks`, the
 * look changing files, since a driver writes what lands (a driver named for another file is not
 * asked about). The checks read what the checkout records about its remote, and a record changed
 * in the checkout is read as it stands.
 */
export const mainsOwnDetached = async (asks: Asks, stands: HeadStands, commit: string, looks: readonly string[]): Promise<{ ref: string; sha: string } | { held: string }> => {
  const ref = remoteDefaultRef(stands)
  if (ref === undefined) return { held: 'git does not say the head is detached with a default branch recorded for the remote' }
  const sha = await asks.commit(ref)
  if (sha === undefined) return { held: `git knows no commit for ${ref}` }
  const log = await asks.git(newestLogLine(ref))
  if (!('out' in log) || !fetchedAt(log.out, sha))
    return { held: `the newest line of the log of ${ref} does not say a fetch or a pull left it at the commit it holds, as after a new clone, a push or an expired log; \`git fetch\` writes that line when it brings a new commit of the default branch, and not when it brings none` }
  if (asks.replaceBase !== undefined) return { held: 'GIT_REPLACE_REF_BASE is set, so replace refs may be kept where the guard does not read' }
  const replaced = await asks.git([...ANY_REPLACE_REF])
  if (!('out' in replaced) || replaced.out !== '') return { held: 'the checkout holds a replace ref, or git could not say' }
  const base = await asks.git(['merge-base', commit, sha], { env: { GIT_GRAFT_FILE: '/dev/null' } })
  if (!('out' in base) || base.out !== `${commit}\n`) return { held: `git did not place the commit on ${ref}, asked with replace refs and grafts off` }
  // git config --get-regexp says nothing and exits 1 where no setting matches.
  const set = await asks.git([...MERGE_SETTINGS])
  if ('out' in set || set.code !== 1 || (set.stderr ?? '').trim() !== '') return { held: 'the checkout sets a merge driver, strategy or options of its own, or git could not say' }
  const attrs = await asks.git(mergeAttrs(looks))
  if (!('out' in attrs) || !noMergeDriver(attrs.out, looks)) return { held: 'a merge driver is named for one of the files, or git could not say' }
  return { ref, sha }
}

/** Why a command that is not a plain merge is not put to the checks, in the words a hold gives. */
export const NOT_PLAIN = 'the command is not a plain `git merge` of one commit, typed as it runs'

/** Why a plain merge that does not open its call (opensCall) is not put to the checks, in the words a hold gives. */
export const NOT_FIRST = 'the merge is not the first thing its call runs, or something runs beside it, and either can change what the checkout records about its remote after the guard has read it; type the merge in a call of its own, or after one `cd <folder> &&`'

/**
 * Why a merge is not put to the checks, or undefined where it is: its words are a plain merge
 * (plainMerge) and it opens its call (opensCall). `before` is the words of every command mod-kit
 * read ahead of it in the call.
 */
export const notPutToChecks = (words: readonly string[], ran: RunAs, before: readonly (readonly string[])[]): string | undefined =>
  !plainMerge(words, ran) ? NOT_PLAIN : !opensCall(ran.typed, words, ran.behind ?? [], before) ? NOT_FIRST : undefined

/**
 * What a hold on a detached head adds to its reason where a merge was not passed: `held` is which
 * check failed (mainsOwnDetached), NOT_PLAIN or NOT_FIRST, so the reader is not left to guess at a cure.
 */
export const notMainsOwnSaid = (held: string): string => `nor was the merge passed as the default branch's own: ${held}`

/** What the guard's log says of look changing files a merge into a detached head was not asked about: the files, the command, and the commit of the default branch it was read against. */
export const mainsOwnSaid = (said: string, files: readonly string[], ref: string, sha: string): string =>
  `design-round-guard: not asked about ${files.join(', ')}, which \`${said}\` brings into a detached head from commits already on the default branch (${ref} at ${sha.slice(0, 12)}, as last fetched): a look change already on the default branch has shipped (#3279, #3932).`
