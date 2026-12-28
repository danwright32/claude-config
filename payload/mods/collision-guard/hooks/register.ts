import type { EngineInterface, Register } from 'claude-code'
import { errorCode, errorText } from './mod-kit/skew.ts'
import { cutCheck, watchesOnly } from './mod-kit/hold.ts'
import { askedTwice, secondAsk, type SecondAsk } from './mod-kit/reask.ts'
import { editedUnder, foldWrite, followedFolders, foundOnly, handedOnly, insideRoot, isScratch, judgedWrites, latestRequest, mayStillRun, othersEditing, othersInRepo, parseVerdict, quoteNames, wantedFiles, watchedGit, whereGit, type Rec, type ShellWrite, type Verdict } from './collide.ts'

// Collision guard (claude-config#605): two sessions in one checkout must not edit the same file or
// move the tree under each other. Who is open comes from the shared session registry; the verdict
// from Sonnet, which Dan chose over Haiku. Decisions settled with Dan on 2026-10-03 are on the
// issue: a Proceed is a toast, Worktree and Stop are the grey card, the other session hears by a
// message and a toast, and anything that cannot be judged or read is Stop.

const GUARD = 'Collision guard'
const MODEL = 'claude-sonnet-5-5'
const JUDGE_MS = 60_000
const WRITERS = new Set(['Edit', 'Write', 'MultiEdit', 'NotebookEdit'])
const SAFE = {
  Worktree: 'Move this work to its own worktree and redo it there.',
  Stop: 'Leave it to the other session, or ask Dan.',
} as const

const base = (p: string) => p.split('/').pop() ?? p
const relTo = (p: string, root: string | null) => (root && p.startsWith(root + '/') ? p.slice(root.length + 1) : p)

const run = async ($: EngineInterface, argv: string[]): Promise<string | undefined> => {
  try {
    const r = await $.process.run(argv, { timeoutMs: 10_000 })
    return r.exitCode === 0 ? r.stdout : undefined
  } catch {
    return undefined
  }
}

// What git answers one question about where a command acts (lessons review of #3398): its answer,
// undefined where git itself says there is nothing there, and a throw of Unanswered where nobody
// answered. git exits 128 for every one of these (measured, 2.51.1), so only its words tell them
// apart: no repository, no such folder and no working folder (a bare repository) are answers, and
// anything else (a timeout, a folder it may not enter, a repository it will not read) is a question
// still open, which `run` above reads as nothing there.
const NOTHING_THERE = /not a git repository|cannot change to .*No such file or directory|must be run in a work tree/
class Unanswered extends Error {}
const asked = async ($: EngineInterface, what: string, argv: string[]): Promise<string | undefined> => {
  let said: string
  try {
    const r = await $.process.run(argv, { timeoutMs: 10_000 })
    if (r.exitCode === 0) return r.stdout
    if (NOTHING_THERE.test(r.stderr)) return undefined
    const lines = r.stderr.split('\n').map(l => l.trim()).filter(Boolean)
    said = lines.find(l => l.startsWith('fatal:')) ?? lines[0] ?? `git exited ${r.exitCode} with no words`
  } catch (err) {
    said = errorText(err, 'collision-guard')
  }
  throw new Unanswered(`git did not say ${what}: ${said}`)
}

// #3673: Claude Code gives a call to another mod's noun 10 seconds (docs/mods-design.md, standing
// rule 4) and fails it in the words "<noun>: <mod> did not answer within 10000ms" when no answer
// came. In a month of the personal MacBook's session records (to 2026-11-26) that was all 12 calls
// this guard refused as not checked: 11 the session list, 1 mod-kit's git reader, each an ordinary
// call made while other agents kept the Mac busy, and each of the 11 sent again went through. So a
// read left unanswered is asked once more, and the call is judged on the second answer exactly as it
// would have been on the first. Only a read, which changes nothing however often it is asked, and
// only that failure: any other failure refuses the call at once as before, and a second silence
// refuses it saying the read was asked twice, so the two can be counted apart. The asking is
// mod-kit's one copy (hooks/mod-kit/reask.ts), which the design round guard asks through too.
// `call` is the one second ask of the call being judged (check makes it): a later read of that call
// left unanswered refuses at once, so a call's reads cannot each wait again.
const twice = <T>(call: SecondAsk, ask: () => Promise<T>): Promise<T> => askedTwice(ask, 'collision-guard', call)
// The session list, the one read every judgement here starts from, and whose call this is (#4383).
// The registry names the caller's session by `selfId` and refuses the list where it cannot (#4476).
// A session reloads each mod alone, so a registry loaded from before that can still answer with no
// id while this session's own record reads open: the value is checked here, never taken as given.
// Claude Code itself gives the id of the session a call belongs to, a subagent's call its parent's.
// So both are asked, and a record under either id (`mine`) is this session's own. Where neither
// answers, `unplaced` says why: no open record can then be told from this session's own, so none
// may be named as another session's, put to the judge or sent a message.
type Sessions = Awaited<ReturnType<EngineInterface['sessions']['list']>> & { mine: string[]; unplaced?: string }
const sessionsNow = async ($: EngineInterface, call: SecondAsk): Promise<Sessions> => {
  const list = await twice(call, () => $.sessions.list())
  const mine = typeof list.selfId === 'string' && list.selfId ? [list.selfId] : []
  let gave = 'Claude Code gave an empty session id'
  try {
    const id = await $.session.id()
    if (typeof id === 'string' && id && !mine.includes(id)) mine.push(id)
  } catch (err) {
    gave = `Claude Code gave no session id: ${errorText(err, 'collision-guard')}`
  }
  return mine.length ? { ...list, mine } : { ...list, mine, unplaced: `the session registry named no session as this one, and ${gave}` }
}

type Clash = {
  // What this session is about to do, as the judge and the message read it.
  action: string
  // How the card and the toasts name it: a file's name, or "this checkout".
  shortName: string
  // How the message to the other session names it; per session when each has its own files at
  // stake, as in a folder removal (#674).
  messageWhat: string | ((o: Rec) => string)
  // What it does, as the toast and the message say it: edit or remove a file (a removal says so,
  // Dan, 2026-10-04, #700), or run a checkout wide git command.
  doing: 'edit' | 'remove' | 'run'
  root: string | null
  others: Rec[]
}

const judge = async ($: EngineInterface, c: Clash): Promise<Verdict | undefined> => {
  const lines: string[] = []
  for (const o of c.others) {
    // Three different absences, said apart so the judge knows how much it is missing (L11).
    let request: string
    if (!o.transcriptPath) request = '(its transcript could not be found)'
    else {
      const tail = await run($, ['tail', '-c', '262144', o.transcriptPath])
      request = tail === undefined ? '(its transcript could not be read)' : (latestRequest(tail) ?? '(none in its transcript)')
    }
    lines.push(
      `Other session ${o.sessionId}, working in ${o.cwd}.`,
      `Its latest request: ${request}`,
      `Files it has edited, newest last: ${o.edits.slice(-20).join(', ') || '(none)'}`,
    )
  }
  const root = c.root
  const status = root ? await run($, ['git', '-C', root, 'status', '--short']) : undefined
  // The branch as mod-kit's one reader of where a checkout stands gives it (#980); a detached head, a
  // read that fails or a reader that throws are all (unknown) to the judge, which still judges.
  const where = root ? await $.modkit.branch({ path: root }).catch(() => null) : null
  const branch = where && !('unreadable' in where) ? where.branch : undefined
  const prompt = [
    'Two Claude Code sessions are working in the same git checkout. One is about to do something that may collide with the other.',
    `The action: ${c.action}`,
    ...lines,
    `The checkout: ${root ?? '(unknown)'}, on branch ${branch || '(unknown)'}, with changes:\n${status?.trim() || '(none, or could not be read)'}`,
    'Answer with JSON only: {"verdict": "Proceed" | "Worktree" | "Stop", "reason": "<one short sentence>"}.',
    'Proceed when the two cannot interfere. Worktree when the action is fine but must happen in its own worktree. Stop when it must not happen now.',
  ].join('\n')
  const stop = new AbortController()
  $.clock.after(JUDGE_MS, () => stop.abort())
  try {
    const r = await $.model.complete({ model: MODEL, prompt, maxTokens: 300 }, { signal: stop.signal })
    return r.isAnswered ? parseVerdict(r.text) : undefined
  } catch {
    return undefined
  }
}

const refuse = async ($: EngineInterface, toolUseId: string, reason: string, safeWay: string, note?: string) => {
  await $.modkit.blocked({ toolUseId, guard: GUARD, reason, safeWay, ...(note ? { note } : {}) })
  return { deny: `Blocked: ${reason} ${safeWay}${note ? ` ${note}` : ''}` }
}

// #4383: the refusal for a call the guard cannot place, said as the guard's own failure. `held` is
// what an open record has to do with the call, and names no session.
const unplacedRefusal = ($: EngineInterface, toolUseId: string, why: string, held: string, way = 'Try again, or ask Dan.') =>
  refuse($, toolUseId, `The collision guard could not tell which session this call belongs to (${why}). ${held}, and the guard cannot say whether that record is this session's own, so this was stopped.`, way)

// Checked, judged and acted on. undefined means go ahead.
const decide = async ($: EngineInterface, toolUseId: string, list: Sessions, c: Clash) => {
  // Reached only where an open record holds the file or sits in the checkout, so an unplaced call
  // with nobody to collide with is never stopped here.
  if (list.unplaced !== undefined)
    return unplacedRefusal($, toolUseId, list.unplaced, c.doing === 'run' ? "An open session's record is in this checkout" : `An open session's record holds ${c.shortName}`)
  const v = await judge($, c)
  if (!v) return refuse($, toolUseId, "Couldn't check with the other session's work, so this was stopped.", 'Try again, or ask Dan.')
  if (v.verdict === 'Proceed') {
    await $.ui.toast(`Checked with the other session: safe to ${c.doing} ${c.shortName}.`)
    return undefined
  }
  const outcome = v.verdict === 'Worktree' ? 'it was moved to its own worktree to redo its change there' : 'it was stopped'
  const message = (o: Rec) => {
    const what = typeof c.messageWhat === 'string' ? c.messageWhat : c.messageWhat(o)
    return c.doing === 'run'
      ? `Another session wanted to run ${what} in this checkout while you are working in it, so ${outcome}. Nothing here was touched.`
      : `Another session wanted to ${c.doing} ${what} while you are working on it, so ${outcome}. Nothing here was touched.`
  }
  // The block stands whether or not the other session hears of it; one that cannot is said so.
  // mod-kit tries a refused send once more (its hooks/send.ts), so a refusal here is the second.
  const unheard: string[] = []
  for (const o of c.others) {
    const sent = await $.session.send({ to: { sessionId: o.sessionId }, text: message(o) })
    if (!sent.isDelivered) unheard.push(sent.reason)
  }
  const note = !unheard.length
    ? undefined
    : c.others.length === 1
      ? `The other session could not be told: ${unheard[0]}.`
      : `${unheard.length} of the other sessions could not be told: ${unheard.join('; ')}.`
  const reason = c.doing === 'run' ? `Another session is working in this checkout. ${v.reason}` : `Another session is working on ${c.shortName}. ${v.reason}`
  return refuse($, toolUseId, reason, SAFE[v.verdict], note)
}

// What mod-kit's one write reader (#712) gives for a Bash call, asked once per call: the files its
// words name, and the commands whose effect cannot be read (#3021).
type Reading = Awaited<ReturnType<EngineInterface['modkit']['writes']>>
const readWrites = async ($: EngineInterface, command: string, call: SecondAsk): Promise<Reading> => {
  const cwd = await $.session.cwd()
  const home = (await $.env.get('HOME').catch(() => undefined)) ?? ''
  return twice(call, () => $.modkit.writes({ command, cwd, home }))
}

// How a toast and a message name a command: its words, cut where they run long.
const NAMED_TO = 80
const named = (words: readonly string[]): string => {
  const text = words.join(' ')
  return text.length > NAMED_TO ? `${text.slice(0, NAMED_TO - 3)}...` : text
}

// The files a Bash call writes, as far as its words name them, as mod-kit's write reader gives
// them and judged as collide.ts's judgedWrites says. A cp or mv onto one existing folder lands
// inside it; a path the disk cannot answer for is taken as the file itself, the reading that still
// judges a clash on that name.
const writtenFiles = async ($: EngineInterface, read: Reading): Promise<ShellWrite[]> => {
  const out: ShellWrite[] = []
  for (const w of judgedWrites(read)) {
    let isDir = false
    if (w.sources) isDir = (await $.fs.stat(w.path).catch(() => undefined))?.kind === 'dir'
    const { sources, ...write } = w
    const found: ShellWrite[] = isDir && sources ? sources.map(s => ({ path: `${w.path}/${base(s)}` })) : [write]
    // The folder copied into is also removed later in the command (cp a x; rm -r x): the files
    // landing inside it do not stand for that removal, so it is kept too (#700).
    if (isDir && sources && write.removes) found.push(write)
    // A file named twice is kept once, keeping a removal's flags whichever came first, as
    // judgedWrites does (lessons review of #691).
    for (const f of found) {
      const had = out.find(o => o.path === f.path)
      if (!had) out.push(f)
      else foldWrite(had, f)
    }
  }
  return out
}

// The session's own root (#674): its repository, or its own folder when it works outside one. This
// session's record says, the one under the registry's id for it before one under Claude Code's
// (sessionsNow orders `mine` so); before the registry has written one, git is asked, then the folder.
const recordRoot = async ($: EngineInterface, list: { open: Rec[]; mine: readonly string[] }): Promise<string> => {
  for (const id of list.mine) {
    const me = list.open.find(r => r.sessionId === id)
    if (me) return me.repoRoot ?? me.cwd
  }
  const cwd = await $.session.cwd()
  return (await run($, ['git', '-C', cwd, 'rev-parse', '--show-toplevel']))?.trim() || cwd
}

// Which paths this session wrote are recorded as its edits. Anything inside its own root, and
// anything inside another git working tree (Dan, 2026-10-04, #700), so a session working in that
// checkout is judged against it. Scratch outside its root is never recorded (#674): it would push
// real edits out of the twenty the judge reads and raise checks between sessions sharing scratch.
// Nor is a path in no checkout at all. The working tree is found on the disk by its .git entry,
// never by running git per path, through mod-kit's one walk for it ($.modkit.workingTree, #712);
// nothing is kept between calls, so a checkout cloned during the session counts at once. A path
// whose checkout the disk cannot say (a folder it cannot read, or one deeper than the walk goes) is
// recorded: noting it costs at most a judgment that comes back Proceed, where leaving it out would
// hide a real clash from the other session (mod-kit refuses rather than guessing, lessons review of
// #731; this guard had taken a failed look for no checkout).
const recorder = async ($: EngineInterface, list: { open: Rec[]; mine: readonly string[] }) => {
  const root = await recordRoot($, list)
  const tmpdir = await $.env.get('TMPDIR').catch(() => undefined)
  const inCheckout = (path: string): Promise<boolean> =>
    $.modkit.workingTree({ path }).then(
      tree => tree !== null,
      () => true,
    )
  return async (path: string): Promise<boolean> => insideRoot(path, root) || (!isScratch(path, tmpdir) && (await inCheckout(path)))
}

const isRecordFile = (name: string) => name.endsWith('.json')
const unreadableRefusal = ($: EngineInterface, toolUseId: string, names: string[]) =>
  names.every(isRecordFile)
    ? refuse($, toolUseId, `Couldn't read another session's record (${names.join(', ')}), so this was stopped.`, 'Delete the damaged file in ~/.claude/state/sessions, or ask Dan.')
    : refuse($, toolUseId, `Couldn't tell which other sessions are open, because the session registry could not read ${names.join(', ')}, so this was stopped.`, 'Try again, or ask Dan.')

// What a call the guard let through notes as this session's edits once it has run: the registry as
// it was judged against, and the paths. `strict` notes them only when the call ran without error
// (an Edit that failed wrote nothing); a shell command that failed may have written first. `absent`
// are the paths among them that are only a word a run was handed and were not on the disk when the
// call was judged (#3606): each is noted only if it is there once the call has run. `found` are the
// paths among them that are only a folder a find starts from, standing for what its -exec handed a
// run (#4014, collide.ts foundOnly): each is noted only if the disk does not say it is a folder.
type ToNote = { list: { open: Rec[]; mine: readonly string[] }; paths: string[]; strict: boolean; absent: string[]; found: string[] }

// #3606: whether nothing stands at the path, which only one answer of the disk says: Claude Code's
// stat rejecting with ENOENT. A link that leads nowhere is answered as a link, and a path in a
// folder Claude Code may not look into rejects with another code, where its exists says "not
// there" for both. Any other answer, a failure of any other kind, and a disk that does not answer
// are not gone: the word is left to be noted, the side that hides no real edit from another
// session.
const gone = async ($: EngineInterface, path: string): Promise<boolean> => {
  try {
    await $.fs.stat(path)
    return false
  } catch (err) {
    return errorCode(err) === 'ENOENT'
  }
}

// #3606: which of the words a run was only handed (collide.ts handedOnly) are not on the disk now,
// before the call runs. None where the call leaves its command running, which may write one after
// the guard has looked: a call asked to run in the background, or a command a lone & ends, as
// mod-kit's pipeline reader marks it. Nothing here is part of judging the call, so a disk or a
// reader that does not answer refuses nothing: the word is left to be noted.
const absentNow = async ($: EngineInterface, input: Record<string, unknown>, command: string, handed: string[]): Promise<string[]> => {
  if (!handed.length || input.run_in_background === true) return []
  const absent: string[] = []
  for (const path of handed) if (await gone($, path)) absent.push(path)
  if (!absent.length) return []
  try {
    const cwd = await $.session.cwd()
    const home = (await $.env.get('HOME').catch(() => undefined)) ?? ''
    const cmds = await $.modkit.pipeline({ command, cwd, home })
    return cmds.some(c => c.background) ? [] : absent
  } catch {
    return []
  }
}

// #4014: whether a folder stands at the path, which only the disk's own answer says. A file there
// is the one thing a find starting from it hands on, so it is noted; so is a path the disk cannot
// answer for, and one that is gone, whose own name is then what changed.
const isFolder = async ($: EngineInterface, path: string): Promise<boolean> => (await $.fs.stat(path).catch(() => undefined))?.kind === 'dir'

const watches = (tool: string) => WRITERS.has(tool) || tool === 'Bash'

// Judges one call against the other sessions: the refusal, what to note once it runs, or undefined
// when it writes nothing worth noting.
const check = async ($: EngineInterface, input: Record<string, unknown>): Promise<{ deny: string } | ToNote | undefined> => {
  const toolUseId = String(input.tool_use_id ?? '')
  // This call's one second ask (#3673), handed to every read below.
  const asks = secondAsk()
  if (WRITERS.has(String(input.tool))) {
    const path = String(input.file_path ?? input.notebook_path ?? '')
    if (!path) return undefined
    const list = await sessionsNow($, asks)
    if (list.unreadable.length) return unreadableRefusal($, toolUseId, list.unreadable)
    const others = othersEditing(list.open, list.mine, path)
    if (others.length) {
      const root = others[0]?.repoRoot ?? null
      const blocked = await decide($, toolUseId, list, { action: `edit ${path}`, shortName: base(path), messageWhat: quoteNames([relTo(path, root)]), doing: 'edit', root, others })
      if (blocked) return blocked
    }
    return { list, paths: [path], strict: true, absent: [], found: [] }
  }

  const command = String(input.command ?? '')
  const cmds = await twice(asks, () => $.modkit.commands({ command }))
  // Each command with the settings written in front of it, the folder a cd before it leaves the
  // shell in and what a variable the call itself sets holds (#3398), asked of mod-kit once and only
  // for a call holding a watched git command.
  let placed: { words: string[]; env?: string[]; followed?: (string | null)[]; folder: string | null }[] | undefined
  for (const [i, words] of cmds.entries()) {
    const g = await twice(asks, () => $.modkit.git({ words }))
    const action = g ? watchedGit(g) : undefined
    if (!g || !action) continue
    const cwd = await $.session.cwd()
    // The folder the guard always asked about: the last -C read from the session's folder, else
    // that folder. It is still asked first, so every command judged before #3398 is judged as it was.
    const root = (await run($, ['git', '-C', g.dir ?? cwd, 'rev-parse', '--show-toplevel']))?.trim() || null
    const list = await sessionsNow($, asks)
    if (list.unreadable.length) return unreadableRefusal($, toolUseId, list.unreadable)
    const roots: string[] = root ? [root] : []
    let untold: { why: string; way: string } | undefined
    // #3398: and the checkouts the command really acts on, since git acts on the repository a
    // command names: where a cd before it and every -C lead, and the repository and working folder
    // it names apart, by its options or by GIT_DIR and GIT_WORK_TREE in front of it (collide.ts
    // whereGit). git itself is asked for each, with the command's own naming. Nobody else open,
    // nothing more is asked: there is no one for the command to collide with.
    if (list.open.some(r => !list.mine.includes(r.sessionId))) {
      const home = (await $.env.get('HOME').catch(() => undefined)) ?? ''
      placed ??= (await twice(asks, () => $.modkit.pipeline({ command, cwd, home, follow: true }))) as NonNullable<typeof placed>
      // The same command by its place in the line, or none: its folder is then one that cannot be followed.
      const at = placed[i]
      const c = at && at.words.length === words.length && at.words.every((w, k) => w === words[k]) ? at : undefined
      // Its words with the folder a -C names by a variable the call itself sets written out (Dan,
      // 2026-11-22: "Follow the variable first"), or none where mod-kit's reader followed nothing:
      // the command is then read as typed, and a folder the shell fills in is one the guard cannot tell.
      const read = c ? followedFolders(words, c.followed, g) : undefined
      const named = read || c?.env?.length ? ((await twice(asks, () => $.modkit.git({ words: read ?? words, ...(c?.env?.length ? { env: [...c.env] } : {}) }))) ?? g) : g
      const where = whereGit(named, c ? c.folder : null, cwd, home, command)
      const add = (found: string | undefined) => {
        const top = found?.trim()
        if (top && !roots.includes(top)) roots.push(top)
      }
      if ('unknown' in where) untold = { why: where.unknown, way: 'Run it with every folder it names written out in full (git -C /path/to/checkout ...), or ask Dan.' }
      else {
        // Each question is put through `asked`: nothing there is an answer, and a question nobody
        // answered (git failing in any other words, a timeout, mod-kit's walk refusing) stops the
        // command below. It was read as no checkout there, so the command ran with nothing asked
        // (lessons review of #3398).
        try {
          // A followed folder is always asked about: the question above was put with the variable as typed.
          if (!where.asToday || read) add(await asked($, 'which checkout it runs in', ['git', ...where.at, 'rev-parse', '--show-toplevel']))
          if (where.apart.length) {
            // Where the files land, which only git can say (a repository may keep its own working
            // folder in its settings), and the checkout that folder is in, or the folder itself
            // where git says it is in none.
            const tree = (await asked($, 'where its files land', ['git', ...where.at, ...where.apart, 'rev-parse', '--show-toplevel']))?.trim()
            if (tree) add((await asked($, `which checkout ${tree} is in`, ['git', '-C', tree, 'rev-parse', '--show-toplevel'])) ?? tree)
            // The repository whose branch, index and stash the command moves: the checkout around
            // it, by mod-kit's one walk for a checkout (a session whose own repository could not be
            // read is matched by its folder there), and every other session's checkout that git
            // says is that same repository. The walk answers null for no checkout and throws where
            // it could not look.
            const repository = (await asked($, 'which repository it names', ['git', ...where.at, ...where.apart, 'rev-parse', '--absolute-git-dir']))?.trim()
            if (repository) {
              const around = await twice(asks, () => $.modkit.workingTree({ path: repository })).catch(err => {
                throw new Unanswered(`the checkout around ${repository} could not be looked for: ${errorText(err, 'collision-guard')}`)
              })
              add(around ?? undefined)
              for (const r of new Set(list.open.flatMap(o => (!list.mine.includes(o.sessionId) && o.repoRoot && !roots.includes(o.repoRoot) ? [o.repoRoot] : []))))
                if ((await asked($, `whether ${r} is a checkout of the repository it names`, ['git', '-C', r, 'rev-parse', '--absolute-git-dir']))?.trim() === repository) add(r)
            }
          }
        } catch (err) {
          if (!(err instanceof Unanswered)) throw err
          untold = { why: err.message, way: 'Try again, or ask Dan.' }
        }
      }
    }
    // A repository the guard cannot tell may be any open session's, and there is no checkout to
    // name to the judge or to a session, so the command is stopped, before anything is put to the
    // judge (Dan, 2026-10-03: anything that cannot be judged or read is Stop): with how to write it
    // where its words cannot be followed, and to try again where a lookup did not answer.
    // #4383: from a call the guard cannot place, the open record may be this session's own, so the
    // refusal says that and never that another session is open.
    if (untold !== undefined)
      return list.unplaced !== undefined
        ? unplacedRefusal($, toolUseId, list.unplaced, `An open session's record may be in the checkout ${action} acts on, which could not be told either (${untold.why})`, untold.way)
        : refuse($, toolUseId, `Couldn't tell which checkout ${action} acts on (${untold.why}), and another session is open, so this was stopped.`, untold.way)
    for (const r of roots) {
      const others = othersInRepo(list.open, list.mine, r)
      if (!others.length) continue
      const blocked = await decide($, toolUseId, list, { action, shortName: action, messageWhat: action, doing: 'run', root: r, others })
      if (blocked) return blocked
    }
  }

  // The files the command writes (#654), judged against the other sessions' edits the same way an
  // Edit is, and noted as this session's own once it has run. An rm is judged the same way (#674),
  // and an rm -r or mv of a folder once, on every file another session edited inside it: one
  // judgment, one card or toast, and one message to each session naming its own files.
  const read = await readWrites($, command, asks)
  // #3021: a command mod-kit marks `unread` (eval, a command a value names, an alias, ssh, a trap
  // whose text the shell expands, a word rtk's proxy splits) may switch the branch or write any
  // file, and its words say neither: it was read as doing nothing, and ran unjudged beside another
  // session. It is put to the judge as a checkout wide git command is, once per checkout, against
  // the checkout of the folder mod-kit says it runs in, or the session's own where a cd before it
  // cannot be followed. A folder git names no checkout for has nobody in it to ask, as there. What
  // it writes is not known, so nothing is noted as this session's edit.
  const unread = read.unread ?? []
  if (unread.length) {
    const list = await sessionsNow($, asks)
    if (list.unreadable.length) return unreadableRefusal($, toolUseId, list.unreadable)
    const cwd = await $.session.cwd()
    const byRoot = new Map<string, typeof unread>()
    for (const u of unread) {
      const root = (await run($, ['git', '-C', u.folder ?? cwd, 'rev-parse', '--show-toplevel']))?.trim()
      if (root) byRoot.set(root, [...(byRoot.get(root) ?? []), u])
    }
    for (const [root, cmds] of byRoot) {
      const others = othersInRepo(list.open, list.mine, root)
      if (!others.length) continue
      const one = cmds.length === 1 ? cmds[0] : undefined
      const said = one ? named(one.words) : `${cmds.length} commands that cannot be read`
      const blocked = await decide($, toolUseId, list, {
        action: `run ${one ? 'a command' : `${cmds.length} commands`} whose effect cannot be read (${cmds.map(u => `${u.words.join(' ')}: ${u.why}`).join('; ')}) with the shell command: ${command}`,
        shortName: said,
        messageWhat: said,
        doing: 'run',
        root,
        others,
      })
      if (blocked) return blocked
    }
  }
  const written = await writtenFiles($, read)
  if (!written.length) return undefined
  const list = await sessionsNow($, asks)
  if (list.unreadable.length) return unreadableRefusal($, toolUseId, list.unreadable)
  for (const w of written) {
    const files = w.tree ? editedUnder(list.open, list.mine, w.path) : [w.path]
    const others = [...new Set(files.flatMap(p => othersEditing(list.open, list.mine, p)))]
    if (!others.length) continue
    const root = others[0]?.repoRoot ?? null
    const one = files.length === 1 ? (files[0] as string) : undefined
    // A file handed to a program the write reader does not know (#3323) is said as that, naming
    // the program: the judge is told what was measured, never that the command writes it (L11).
    const what = w.unknown
      ? `hand ${w.path} to ${w.unknown.program} (${w.unknown.what}), which may write it,`
      : !w.removes
      ? `write ${w.path}`
      : one === w.path
      ? `remove ${w.path}`
      : `remove ${w.path} and everything in it, including ${files.join(', ')},`
    const blocked = await decide($, toolUseId, list, {
      action: `${what} with the shell command: ${command}`,
      shortName: one ? base(one) : `${files.length} files in ${base(w.path)}`,
      messageWhat: one ? quoteNames([relTo(one, root)]) : o => quoteNames(files.filter(p => o.edits.includes(p)).map(p => relTo(p, root))),
      doing: w.removes ? 'remove' : 'edit',
      root,
      others,
    })
    if (blocked) return blocked
  }
  // What a program the reader does not know was handed is judged above and never noted as this
  // session's edit (#3323, collide.ts ShellWrite says why).
  const paths = written.filter(w => !w.unknown).map(w => w.path)
  const handed = handedOnly(read)
  const found = foundOnly(read)
  return { list, paths, strict: false, absent: await absentNow($, input, command, paths.filter(p => handed.includes(p))), found: paths.filter(p => found.includes(p)) }
}

// Handed from the tool.check hook that let a call through to the tool.call hook around it,
// by the call's id, so only a call this guard judged and let through is noted.
const toNote = new Map<string, ToNote>()
// Whether Claude was told a note could not be written, since the last one that landed (#751).
let toldUnnoted = false
// The one spelling of that key, for the side that stores a plan and the side that reads it back
// (#732): two spellings would part on a call with no id and the edit would never be noted.
const planKey = (e: unknown) => String((e as { tool_use_id?: unknown }).tool_use_id ?? '')

// The refusal the catch gives when this guard itself failed, naming why; HELD is the same refusal
// built once here, for when even naming the failure throws (#2039).
const cannotCheck = (why: string) => ({
  decision: 'deny' as const,
  reason: `Blocked: the collision guard could not check this call against the other sessions (${why}), so it did not run. Try it again; if it fails the same way, tell Dan.`,
})
const HELD = cannotCheck('unknown failure')

export const register: Register = on => {
  // Judged at tool.check (#875), which the engine raises inside tool.call once every mod's tool.call
  // hook and the settings PreToolUse hooks have passed the call on (#707): a call no build, winding
  // down, the secret guard, the style check or a settings hook refuses is refused before Sonnet is
  // asked, another session is told or a toast says safe, whichever order the mods load in, and
  // next(e) here runs only the verdict beneath, never the tool. It was classic.PreToolUse, which
  // never ran: Claude Code's built-in security default sends every classic event past the user tier
  // this mod loads in, for a Team or Enterprise organization (a headless debug run, 2026-10-06).
  on('tool.check', async ($, e, next) => {
    const decided = await next(e)
    if (decided.decision === 'deny' || !watches(e.tool)) return decided
    // A query ($.tool.check) carries no call id and runs nothing: no session is asked or told about
    // an edit that is only being looked at, and the real call is judged when it is made.
    if (e.tool_use_id === undefined) return decided
    const input: Record<string, unknown> = { ...((e.input ?? {}) as Record<string, unknown>), tool: e.tool, tool_use_id: e.tool_use_id }
    const c = await check($, input)
    if (c && 'deny' in c) return { decision: 'deny', reason: c.deny }
    // Keyed by the call's id, which the engine gives every call, one raised without any included,
    // and which no mod above can strip (measured 2026-10-04, and tested), so two calls never share
    // a plan.
    if (c) toNote.set(planKey(e), c)
    return decided
  }).catch(($, e, next) => cutCheck('the collision guard', next, {
    // A hook that fails is skipped and the verdict beneath stands, which would let the edit through
    // unjudged, so a failure here refuses (L42, lessons review of #878). Nothing has run yet. Should
    // naming the failure fail too, the refusal says unknown failure, so the catch never throws (#2039).
    work: () => cannotCheck(next.error ? errorText(next.error, 'collision-guard') : 'unknown failure'),
    held: () => HELD,
    last: HELD,
  }))

  on('tool.call', async ($, e, next) => {
    if (!watches(String(e.tool))) return next(e)
    const id = planKey(e)
    let result: Awaited<ReturnType<typeof next>>
    let plan: ToNote | undefined
    try {
      result = await next(e)
    } finally {
      plan = toNote.get(id)
      toNote.delete(id)
    }
    // A refusal leaves the record alone, whoever made it. A shell command that failed may still
    // have written before it failed (printf >> f; false), so only an Edit's failure does too.
    if (!plan || result.deny !== undefined || (plan.strict && result.isError)) return result
    // The tool has already run, so a note that cannot be written never fails the call (#751): Claude
    // is told once, until a note lands, as the job watcher's publishSafely does.
    let unnoted: string | undefined
    try {
      const recorded = await recorder($, plan.list)
      // #3606: a word a run was handed that was not on the disk before the call and is not there
      // now was written by nothing, so it is no edit. One whose command may still be running is
      // noted, and so is one the disk cannot answer for.
      const settled = plan.absent.length > 0 && !mayStillRun(result)
      for (const path of plan.paths) {
        if (settled && plan.absent.includes(path) && (await gone($, path))) continue
        // #4014: a folder a find starts from is no file the run was handed, so it is no edit,
        // whether or not the command has finished.
        if (plan.found.includes(path) && (await isFolder($, path))) continue
        if (!(await recorded(path))) continue
        try {
          await $.sessions.noteEdit({ path })
        } catch (err) {
          unnoted ??= `The collision guard could not record that this session edited ${path}: ${errorText(err, 'collision-guard')}. Other sessions will not be warned before they change it.`
        }
      }
    } catch (err) {
      unnoted ??= `The collision guard could not record this session's edits: ${errorText(err, 'collision-guard')}. Other sessions will not be warned before they change them.`
    }
    // Rearmed only by a call whose every note landed: one that lands beside one that fails is the
    // same trouble, and said once (lessons review of PR 794).
    if (unnoted === undefined) {
      toldUnnoted = false
      return result
    }
    if (toldUnnoted || result.isError) return result
    toldUnnoted = true
    return { ...result, context: [...(result.context ?? []), unnoted] }
  }).catch(watchesOnly)

  // The session that was working first: the message reached its conversation (the standard incoming
  // message, collision round 1), and Dan gets a toast.
  on('session.receive', async ($, e, next) => {
    // Settled by the live check of #639 (2026-10-04): a delivered message carries the sending plugin
    // as `plugin`, while `name` is the sending session's own name, which any session can be given.
    const origin = e.origin as { kind?: string; plugin?: string }
    if (origin.plugin === 'collision-guard' && e.text.startsWith('Another session wanted')) {
      const outcome = /moved to its own worktree/.test(e.text) ? 'it was moved to a worktree' : 'it was stopped'
      // The message is plain text, the only thing a send carries, so the files are read back out of
      // it as the sender quoted them (collide.ts, wantedFiles), each name whole (#700). A folder
      // removal names several (#674), and a removal says so (#700). In the toast a name holding a
      // comma is quoted, so the list still reads as the files it is.
      const wanted = wantedFiles(e.text)
      const action = /wanted to run (.+?) in this checkout/.exec(e.text)?.[1]
      const names = wanted?.names.map(base).map(n => (n.includes(',') ? `"${n}"` : n)).join(', ')
      const what = wanted ? `${wanted.verb === 'remove' ? 'to remove ' : ''}${names}` : (action ?? 'your files')
      await $.ui.toast(`Another session wanted ${what}; ${outcome}.`)
    }
    return next(e)
  })
}
