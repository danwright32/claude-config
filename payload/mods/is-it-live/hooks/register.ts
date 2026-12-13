import type { EngineInterface, Register } from 'claude-code'
import { cutOwn, watchesOnly } from './mod-kit/hold.ts'
import { cutPasses } from './mod-kit/cutpass.ts'
import type { IsItLive, IsItLiveCard, IsItLiveOwed } from '../types/index.d.ts'
import { type Asked, pressedOf, unreadOf } from './announce.ts'
import { announcementAtCard, announcementHold, announcementList, announcementPressed, announcementUnread, announcementsAtStart, noteAnnouncement } from './announcing.ts'
import { type CardInput, MOD, buttonId, cardOf, cardText, draftKeyOf, draftLineOf, isOut, liveList, messageRow, pinnable, reasonToRefuse, stateOf, titleOf } from './card.ts'
import { draftHold, markLanded, noteCard, recordedThreads, registerDrafts, registerUnrelated, relateCard } from './drafts.ts'
import { type MergeCall, type Proof, TOOL, VIEW_FIELDS, WAIT_MS, isNotAPr, letGoOf, mergeCallOf, nudgeOf, owedFrom, proofOf, refusalOf } from './merges.ts'
import { askAnyAccount } from './mod-kit/ghaccounts.ts'
import { askPr, failureOf, type PrReaders } from './mod-kit/prmerged.ts'
import { errorText, missingOf, skewNews } from './mod-kit/skew.ts'
import { toolArgs } from './mod-kit/toolargs.ts'
import { type Landing, linksThread, threadKey } from './threads.ts'

// Is it live (claude-config#617). After a merge, and after checking the project's deploy, Claude
// calls this mod's card tool with what it found; the mod confirms the merge with GitHub itself (L161:
// a fact the system can read is checked, never taken from the model), keeps the card per repository
// so /live can list it in any later session, toasts it, and, once a card says live, pins a message
// for whoever asked in the band until Dan presses Mark sent (#1335), and tells the session to save
// that message as a Slack draft too, never a send (#2435, card.ts says how). Spec agreed with Dan
// 2026-10-03, looks settled 2026-10-04.
//
// The card's result row is mod-kit's boxed card ($.modkit.card, #663), the blocked card's shape:
// only mod-kit draws a result row (tools/check-mod-shared-parts.sh, L613). The same lines go to the
// model as the tool's text result, which is also what the row shows after a reload.

const KEEP = 50
const CARDS = 'cards:'

// GitHub's repository names are one name in any case (gh answers for danwright32/POSTROLL as for
// danwright32/PostRoll), so every key a repository is kept or asked under is folded to one case
// (#702, #704): a card Claude typed in lowercase, and wind down asking in GitHub's own spelling,
// meet on the same key.
const fold = (repo: string) => repo.toLowerCase()
const storeKey = (repo: string) => `${CARDS}${fold(repo)}`

// The verdicts other mods read (#687), in $.state: a state ref names its plugin, while $.store is
// "this plugin's own" with no plugin named, so which store a read made from scope-modes' hook
// reaches is not stated anywhere (and a test's mocked store cannot tell). A card made in another
// session is therefore no verdict here, and wind down asks for the card again rather than guess.
const verdictsRef = { plugin: 'is-it-live', key: 'verdicts' } as const
const verdictKey = (repo: string, pr: number) => `${fold(repo)}#${pr}`

const run = async ($: EngineInterface, argv: string[], cwd?: string) => {
  try {
    const r = await $.process.run(argv, { timeoutMs: 20_000, ...(cwd ? { cwd } : {}) })
    return r.exitCode === 0 ? { out: r.stdout } : { error: (r.stderr || r.stdout || `exit ${r.exitCode}`).trim() }
  } catch (err) {
    return { error: String((err as Error)?.message ?? err) }
  }
}

// The store keys a repository's cards are under: its folded key, and any key in another case an
// earlier build wrote (it kept the repo as Claude typed it), so none of those cards is lost.
const keysOf = async ($: EngineInterface, repo: string): Promise<string[]> =>
  (await $.store.keys()).filter(k => k.startsWith(CARDS) && fold(k.slice(CARDS.length)) === fold(repo))

// A repository's cards, the newest card for each PR, newest first.
const cardsOf = async ($: EngineInterface, repo: string): Promise<IsItLiveCard[]> => {
  const all: IsItLiveCard[] = []
  for (const k of await keysOf($, repo)) {
    const v = await $.store.get(k)
    if (Array.isArray(v)) all.push(...(v as IsItLiveCard[]))
  }
  const newest = new Map<number, IsItLiveCard>()
  for (const c of all) if (!newest.has(c.pr) || (newest.get(c.pr) as IsItLiveCard).at < c.at) newest.set(c.pr, c)
  return [...newest.values()].sort((a, b) => b.at - a.at)
}

// Kept under the folded key first, and only then are the keys in another case taken away (L5).
const saveCards = async ($: EngineInterface, repo: string, cards: IsItLiveCard[]) => {
  const key = storeKey(repo)
  await $.store.set(key, cards.slice(0, KEEP))
  for (const k of await keysOf($, repo)) if (k !== key) await $.store.delete(k)
}

// The card a band button names, in whichever repository it is kept: Copy and Mark sent are pressed
// in any session, so the session folder's own repository is no guide (#704). A button id is the
// repo and PR with every other character a hyphen, so an unsent message wins a collision.
const cardOfButton = async ($: EngineInterface, id: string): Promise<IsItLiveCard | undefined> => {
  const found: IsItLiveCard[] = []
  for (const k of await $.store.keys()) {
    if (!k.startsWith(CARDS)) continue
    const v = await $.store.get(k)
    if (!Array.isArray(v)) continue
    for (const c of v as IsItLiveCard[]) if (c.message && fold(buttonId(c.repo, c.pr)) === fold(id)) found.push(c)
  }
  return found.find(c => c.sentAt === undefined) ?? found[0]
}

// Every account gh is logged in to on this Mac is Dan's (danwright32, and dwright-pennie, which owns
// repo-digest): an issue filed from any of them is his or Claude's (#704). Read through gh's own
// list with only the logins taken, so no token is ever read. When gh cannot list them, the active
// account alone counts, and the card says so.
type Accounts = { logins: string[]; note?: string } | { error: string }
const accountsOf = async ($: EngineInterface): Promise<Accounts> => {
  const all = await run($, ['gh', 'auth', 'status', '--hostname', 'github.com', '--json', 'hosts', '--jq', '.hosts["github.com"][].login'])
  const logins = (all.out ?? '').split('\n').map(s => s.trim()).filter(Boolean)
  if (all.error === undefined && logins.length) return { logins }
  const me = await run($, ['gh', 'api', 'user', '--jq', '.login'])
  const login = (me.out ?? '').trim()
  if (me.error !== undefined || !login) return { error: me.error ?? 'gh named no account' }
  return { logins: [login], note: `could not list every gh account on this Mac (${all.error ?? 'it listed none'}), so only the active one counted as Dan's` }
}

const pin = async ($: EngineInterface, c: IsItLiveCard): Promise<string | undefined> => {
  if (!pinnable(c) || !c.requester || !c.message) return undefined
  try {
    await $.modkit.bandRow(messageRow({ repo: c.repo, pr: c.pr, requester: c.requester, message: c.message }) as never)
    return undefined
  } catch (err) {
    return String((err as Error)?.message ?? err)
  }
}

// ---- #1244: the card after every merge (merges.ts says why) ----

// Per session, in $.state: a new session owes nothing for another's merges. A card is kept in the
// store, which every session shares, so a card another session made for the PR settles it too.
const owedRef = { plugin: 'is-it-live', key: 'owed' } as const
const interactiveRef = { plugin: 'is-it-live', key: 'interactive' } as const
const refusedRef = { plugin: 'is-it-live', key: 'refused' } as const
// An error as words, a member mod-kit's loaded copy lacks said as the one sentence naming the skew
// and its remedy (#1281, mod-kit's hooks/skew.ts, of which hooks/mod-kit/skew.ts is the copy).
const msg = (err: unknown) => errorText(err, MOD)

const owedOf = async ($: EngineInterface): Promise<IsItLiveOwed[]> => (await $.state.get(owedRef)).value ?? []

// How mod-kit's one check of whether a pull request merged (#1991) runs a command and reads a link
// here: as each account, by the repository where one was read, and saying a member mod-kit's loaded
// copy lacks as that.
const prReaders = ($: EngineInterface): PrReaders => ({
  run: async (argv, init) => {
    const r = await $.process.run(argv, { timeoutMs: 20_000, ...init })
    return { exitCode: r.exitCode, stdout: r.stdout, stderr: r.stderr }
  },
  linkRepo: async link => $.modkit.linkRepo({ link }),
  describe: msg,
})

// One read of GitHub as each account gh is logged in to (mod-kit's askAnyAccount, #2000), in `cwd`
// where given: a repository only another logged in account can see answers too, as the turn end's
// check asks (#1991). GitHub saying the number is no pull request is the repository's own answer, so
// no other account is asked after it. Why none answered is said as mod-kit's check says it.
type Read = { out: string } | { error: string; notAPr?: true }
const readGitHub = async ($: EngineInterface, args: string[], cwd?: string): Promise<Read> => {
  const { run: runIn } = prReaders($)
  try {
    const a = await askAnyAccount((argv, env) => runIn(argv, { ...(cwd ? { cwd } : {}), ...(env ? { env } : {}) }), args, r => !isNotAPr(r.stderr))
    if ('stdout' in a) return { out: a.stdout }
    return { error: failureOf(a.failures), ...(a.failures.some(f => isNotAPr(f.stderr)) ? { notAPr: true as const } : {}) }
  } catch (err) {
    return { error: msg(err) }
  }
}

// What GitHub says about the PR a merge named: by the repository the command names, else in the
// folder the command ran in (where its cd left it, #2000), since a merge naming no repository is the
// checkout's there. Never the exit code: `| tail` makes a failed merge exit 0, and `--delete-branch`
// in a worktree fails after merging (L161).
const ask = async ($: EngineInterface, m: { selector?: string; named?: string }, cwd: string, since: number): Promise<Proof> => {
  const r = await readGitHub($, ['pr', 'view', ...(m.selector !== undefined ? [m.selector] : []), ...(m.named ? ['--repo', m.named] : []), '--json', VIEW_FIELDS], m.named ? undefined : cwd)
  if ('error' in r) return r.notAPr ? { kind: 'not a pr' } : { kind: 'unproven', why: `GitHub could not be asked: ${r.error}` }
  return proofOf(r.out, since)
}

// The repository GitHub's own link for the PR names, read by mod-kit's one reader, as a card is kept.
const repoOfLink = async ($: EngineInterface, url: string, named: string | undefined): Promise<string | undefined> => {
  try {
    return (await $.modkit.linkRepo({ link: url })) ?? named
  } catch {
    return named
  }
}

// Each merge a Bash call made at once, read by mod-kit's command and gh readers: gh pr merge in any
// spelling mod-kit reads (behind rtk, sudo, an assignment), and the merge helper, found and read as
// the gh pr merge it runs by mod-kit alone (#1251).
// A mod-kit whose loaded copy lacks the merge helper's reader (#1281) leaves the gh merges read by
// the readers it has: whether a command ran the helper is the one thing not known, kept as `skew`.
// Each merge carries the folder its command runs in, read by mod-kit from the cd before it (#2000),
// null where that cannot be followed. A mod-kit loaded before it could say gives no folder: the
// session's then, unless the command changes folder anywhere, when it is not known.
const mergesIn = async ($: EngineInterface, command: string, cwd: string): Promise<{ calls: MergeCall[]; skew?: unknown }> => {
  const out: MergeCall[] = []
  let skew: unknown
  const cmds = await $.modkit.pipeline({ command, cwd, home: (await $.env.get('HOME')) ?? '' })
  const moves = cmds.some(c => /^(?:cd|pushd|popd)$/.test(c.words[0]?.split('/').pop() ?? ''))
  for (const c of cmds) {
    const folder = { folder: 'folder' in c ? (c.folder ?? null) : moves ? null : cwd }
    const direct = mergeCallOf(await $.modkit.gh({ words: c.words }))
    if (direct) {
      out.push({ ...direct, ...folder })
      continue
    }
    try {
      const viaHelper = mergeCallOf(await $.modkit.mergeHelper(c))
      if (viaHelper) out.push({ ...viaHelper, ...folder })
    } catch (err) {
      if (missingOf(err)?.kind !== 'member') throw err
      skew = err
    }
  }
  return { calls: out, ...(skew === undefined ? {} : { skew }) }
}

// #2578: the text of a merged PR and of the issues it closes, each as gh gives it, and (#2849) when
// GitHub says the PR opened, ms since the epoch, absent where it gave no readable time. A read
// GitHub refuses throws gh's own words.
const textsOf = async ($: EngineInterface, repo: string, pr: number): Promise<{ texts: string[]; opened?: number }> => {
  type Text = { title?: string; body?: string; comments?: { body?: string }[] }
  const read = async (args: string[]) => {
    const r = await readGitHub($, args)
    if ('error' in r) throw new Error(r.error)
    return JSON.parse(r.out) as Text & { createdAt?: unknown; closingIssuesReferences?: { number: number; repository?: { name?: string; owner?: { login?: string } } }[] }
  }
  const all = (t: Text) => [t.title ?? '', t.body ?? '', ...(t.comments ?? []).map(c => c.body ?? '')]
  const p = await read(['pr', 'view', String(pr), '--repo', repo, '--json', 'title,body,comments,closingIssuesReferences,createdAt'])
  const texts = all(p)
  for (const i of p.closingIssuesReferences ?? []) {
    const at = i.repository?.owner?.login && i.repository.name ? `${i.repository.owner.login}/${i.repository.name}` : repo
    texts.push(...all(await read(['issue', 'view', String(i.number), '--repo', at, '--json', 'title,body,comments'])))
  }
  const opened = typeof p.createdAt === 'string' ? Date.parse(p.createdAt) : NaN
  return Number.isNaN(opened) ? { texts } : { texts, opened }
}

// #3667: what a merged pull request owes agents, kept in the store under a key of its own
// (announce.ts says why). GitHub is asked for its labels and description as each account, and only
// while nothing that reads is kept for it; announcing.ts runs the merge gate's reader on the answer.
// Asked when the merge lands and again when its card is made, so a merge this session did not see
// land (another session's, or one made before this mod knew of announcements) is still kept.
const announcementOf = async ($: EngineInterface, repo: string, pr: number): Promise<Asked | undefined> => {
  try {
    if (!(await announcementUnread($, repo, pr))) return undefined
    return await noteAnnouncement($, repo, pr, await readGitHub($, ['pr', 'view', String(pr), '--repo', repo, '--json', 'labels,body']))
  } catch (err) {
    const why = `what is kept for it could not be read or written: ${msg(err)}`
    $.ui.toast(unreadOf({ repo, pr }, why))
    return { kind: 'unread', why }
  }
}

// #2436: a merge landed. Said to Dan when it cannot be kept, since the draft reply it owes would
// otherwise never be asked for. #2578: it is for a thread pasted mid session only when its PR, or an
// issue it closes, links that thread. #2849: in a session started from a thread, one linking no
// thread owes the thread pasted most recently before its PR opened (threads.ts). GitHub is asked only
// while a thread pasted mid session is recorded, the only time there is more than one link to choose
// between; a read it refuses is said once the landing is kept, and links no thread, so the merge owes
// the latest thread recorded by the time it landed.
const landed = async ($: EngineInterface, merged: { repo?: string; pr: number }[]) => {
  // #3667: first, what each owes agents is kept, whatever becomes of the thread's reply below.
  for (const m of merged) if (m.repo) await announcementOf($, m.repo, m.pr)
  try {
    const threads = await recordedThreads($)
    const ask = threads.some(t => t.mid)
    const landings: Landing[] = []
    const refused: { pr: string; err: unknown }[] = []
    for (const m of merged) {
      const pr = m.repo ? `${m.repo}#${m.pr}` : `#${m.pr}`
      if (!ask || !m.repo) {
        landings.push({ pr })
        continue
      }
      try {
        const read = await textsOf($, m.repo, m.pr)
        const links = threads.filter(t => linksThread(read.texts, t)).map(threadKey)
        landings.push({ pr, links, ...(read.opened === undefined ? {} : { opened: read.opened }) })
      } catch (err) {
        refused.push({ pr, err })
        landings.push({ pr })
      }
    }
    await markLanded($, landings)
    // #2596: a refused read is said in words of its own, naming the pull request, since the landing
    // is kept and only the question of which thread it is for went unanswered.
    for (const r of refused) {
      $.ui.toast(`Is it live could not tell whether ${r.pr} is for a Slack thread pasted in this session, so no reply there is asked for it: ${msg(r.err)}`)
    }
  } catch (err) {
    $.ui.toast(`Is it live could not note a merge for the Slack thread's draft reply: ${msg(err)}`)
  }
}

// What each merge in a finished Bash call owes, kept, and the line its result carries.
const afterMerges = async ($: EngineInterface, calls: MergeCall[], at: number, how: { failed: boolean; background: boolean; agent: boolean; task?: string }, session: string): Promise<string[]> => {
  const lines: string[] = []
  const added: IsItLiveOwed[] = []
  for (const m of calls) {
    const named = m.named ?? undefined
    // Asked by the repository the command names, else in the folder it ran in (#2000), never in the
    // session's folder when either cannot be read (L237): that folder's checkout may hold another
    // repository's pull request of the same number.
    const cwd = m.folder ?? session
    const unread = m.named === null ? 'the repository it names could not be read' : !named && m.folder === null ? 'the folder it ran in could not be read from the command' : undefined
    const p: Proof = unread ? { kind: 'unproven', why: unread } : await ask($, { ...(m.selector !== undefined ? { selector: m.selector } : {}), ...(named ? { named } : {}) }, cwd, at)
    let o: IsItLiveOwed | undefined
    if (p.kind === 'merged') {
      const repo = await repoOfLink($, p.url, named)
      o = { key: repo ? `${fold(repo)}#${p.pr}` : `#${p.pr}@${at}`, how: 'merged', pr: p.pr, at: owedFrom(at, p), cwd, ...(repo ? { repo } : {}) }
    } else if (m.pr === undefined || p.kind === 'closed' || p.kind === 'not a pr' || (p.kind === 'open' && !how.background)) {
      // Merged nothing (refused, still open, closed, or the number is an issue's, #1943), or names
      // no number to hold it by.
      o = undefined
    } else if (how.background && !unread) {
      // Held by the repository it names, else the one GitHub's link for it names now (#1991), so
      // every later turn end asks GitHub by it, never in this folder, which may be gone by then.
      // One whose repository or folder could not be read is owed as unconfirmed below, since a wait
      // could only ask in the session's folder (#2000).
      const seen = !named && 'url' in p && p.url ? await repoOfLink($, p.url, undefined) : undefined
      const repo = named ?? seen
      o = { key: `wait:${named ?? cwd}#${m.pr}@${at}`, how: 'waiting', pr: m.pr, at, cwd, ...(m.selector !== undefined ? { selector: m.selector } : {}), ...(named ? { named } : {}), ...(repo ? { repo } : {}), ...(how.task ? { task: how.task } : {}) }
    } else if (p.kind === 'unproven' && !how.failed) {
      o = { key: named ? `${named}#${m.pr}` : `#${m.pr}@${at}`, how: 'unproven', pr: m.pr, at, cwd, why: p.why, ...(named ? { repo: named } : {}) }
    }
    if (!o) continue
    added.push(o)
    lines.push(nudgeOf(o, how.agent))
  }
  if (added.length) {
    const keys = new Set(added.map(o => o.key))
    await $.state.set(owedRef, [...(await owedOf($)).filter(o => !keys.has(o.key)), ...added])
  }
  // #2436: a merge GitHub confirmed owes the session's Slack thread its draft reply from here.
  const done = added.filter(o => o.how === 'merged')
  if (done.length) await landed($, done)
  return lines
}

// Whether a card made at or after the merge is kept for it: under its repository, by this session
// or any other. A merge whose repository was not read is settled only by a card this session made
// for its number, the card Claude makes when told about it; a card another session kept for some
// other repository's PR of that number is no card for it (lessons review of #1244).
const carded = async ($: EngineInterface, o: IsItLiveOwed): Promise<boolean> => {
  if (o.repo) return (await cardsOf($, o.repo)).some(c => c.pr === o.pr && c.at >= o.at)
  const verdicts = (await $.state.get(verdictsRef)).value ?? {}
  return Object.entries(verdicts).some(([k, v]) => k.endsWith(`#${o.pr}`) && v.at >= o.at)
}

// #2403: since #2351 a helper behind a long line that keeps moving has no fixed longest, so one can
// still be running past WAIT_MS. Past it, whether the helper still holds a place in its repository's
// line is asked of lib/merge-in-line.sh, which reads the line's tickets by the line's own rule of a
// live run. Only "gone" lets the merge go. "running" keeps it waiting, and so, since #2466, does
// anything that is no answer (an error, nothing, or some other text): not knowing whether the helper
// is still in line is never taken for its having finished, which would also let the goal box show the
// work as done while the merge may yet land. That case is said once on screen, with why.
type Line = { kind: 'running' } | { kind: 'gone' } | { kind: 'unread'; why: string }
const inLine = async ($: EngineInterface, o: IsItLiveOwed): Promise<Line> => {
  if (!o.repo) return { kind: 'unread', why: 'its repository was not read, so its line could not be asked' }
  const r = await run($, ['bash', `${(await $.env.get('HOME')) ?? ''}/.claude/hooks/lib/merge-in-line.sh`, o.repo, String(o.pr)])
  if ('error' in r) return { kind: 'unread', why: r.error ?? 'it failed without saying why' }
  const said = (r.out ?? '').trim()
  return said === 'running' || said === 'gone' ? { kind: said } : { kind: 'unread', why: `it gave no answer ('${said}')` }
}

/** What is said, once, when whether a merge's helper is still in line could not be read (#2466). */
const unreadLineOf = (o: IsItLiveOwed, why: string): string =>
  `Is it live: whether the merge helper for ${o.repo ? `${o.repo}#${o.pr}` : `#${o.pr}`} is still in line could not be read (${why}), so its merge is still waited on.`

// The merges still owed a card at a turn end: a background merge GitHub now says merged becomes
// owed, one closed, naming no pull request, or past its wait with its helper gone from the line is
// let go (one past its wait whose line cannot be read is not, #2466), and a merge with a card is
// settled. A background merge is asked through mod-kit's one check (#1991), shared with the goal box:
// as each account, by its repository (in the folder only where none was read), and a merge GitHub
// confirms counts whatever its time, since the helper may have been run again after it merged; the
// answer's number and link make it this pull request, not the time. Kept once per key (#1943): the helper run twice in the background for one PR, or once
// there and once in the foreground, leaves a wait for each run, and every one of them becomes the
// same merge once GitHub says it merged, which the refusal then named once per run. The first kept
// is the earliest, so any card made since the PR merged settles it.
const owedNow = async ($: EngineInterface): Promise<IsItLiveOwed[]> => {
  const now = await $.clock.now()
  const kept: IsItLiveOwed[] = []
  for (const o of await owedOf($)) {
    let x: IsItLiveOwed | undefined = o
    if (o.how === 'waiting') {
      if (now - o.at > WAIT_MS) {
        const line = await inLine($, o)
        if (line.kind === 'gone') {
          $.ui.log(`is-it-live: stopped asking GitHub about #${o.pr}, merged in the background, after ${WAIT_MS / 3_600_000} hours: its merge helper no longer holds a place in line`, { to: 'debug' })
          continue
        }
        // Said once while it stays unread, kept on the wait so the next turn end knows it was said.
        const { unread: _said, ...rest } = o
        if (line.kind === 'unread') {
          if (o.unread === undefined) $.ui.toast(unreadLineOf(o, line.why))
          x = { ...rest, unread: line.why }
        } else x = rest
      }
      const a = await askPr(prReaders($), { pr: o.pr, ...(o.repo ? { repo: o.repo } : {}), cwd: o.cwd })
      if (a.kind === 'closed' || a.kind === 'not a pr') continue
      if (a.kind === 'merged') {
        x = { key: `${fold(a.repo)}#${o.pr}`, how: 'merged', pr: o.pr, at: owedFrom(o.at, a), cwd: o.cwd, repo: a.repo }
        await landed($, [x])
      }
    }
    if (kept.some(k => k.key === (x as IsItLiveOwed).key)) continue
    if (x.how !== 'waiting' && (await carded($, x))) continue
    kept.push(x)
  }
  await $.state.set(owedRef, kept)
  return kept.filter(o => o.how !== 'waiting')
}

// The turn end's refusal for merges still owed a card, or undefined: refused once per merge in a
// chain of turn ends (the classic.Stop hook below says why).
const cardHold = async ($: EngineInterface, e: { stop_hook_active?: boolean }): Promise<string | undefined> => {
  let owed: IsItLiveOwed[]
  try {
    owed = await owedNow($)
  } catch (err) {
    $.ui.toast(`Is it live could not check this turn's merges for a card: ${msg(err)}`)
    return undefined
  }
  if (!owed.length) return undefined
  const held = (await $.state.get(refusedRef)).value
  const before = e.stop_hook_active && held ? held : { keys: [], told: [] }
  const fresh = owed.filter(o => !before.keys.includes(o.key))
  if (!fresh.length) {
    const untold = owed.filter(o => !before.told.includes(o.key))
    if (untold.length) {
      $.ui.toast(letGoOf(untold))
      await $.state.set(refusedRef, { keys: before.keys, told: [...before.told, ...untold.map(o => o.key)] })
    }
    return undefined
  }
  await $.state.set(refusedRef, { keys: [...before.keys, ...fresh.map(o => o.key)], told: before.told })
  return refusalOf(owed)
}

// #771: the card's facts showed up to four times after a merge, the last being Claude's own reply
// restating it. Said in the tool's description and again in every answer.
const SEEN = 'Dan has already seen this card in the chat, drawn in full: do not restate any of it in your reply, and add no sentence that repeats it.'

const DESCRIPTION = [
  'Shows Dan the card for a merged pull request, once you have checked whether it is live.',
  'Call it after every merge: first while the deploy runs (deploy "deploying"), and again once you have checked it.',
  'deploy is "live" only when you confirmed the change itself is live (say how in checked); "failed" or "unreachable" when you could not confirm it (say why in checked); "none" when the project has no recorded deploy step.',
  'changed: what changed, in 2 to 3 plain sentences. see: the direct link and the exact clicks to see it.',
  'requester and message ONLY when someone other than Dan asked: an issue another person reported (via "issue" with its number), a pasted Slack thread ("slack"), or a person Dan named ("named"). The message is in Dan\'s voice, with no dashes.',
  'The message tells them the change is live, so Dan is shown it only once a card for that PR says "live", or "none" (with no deploy step, merging is going live): it is required on those calls, and one passed on an earlier call ("deploying", "failed", "unreachable") is held until then.',
  'Once a card says "live" or "none", the message is also saved as a Slack draft for Dan to send himself, never sent: a draft reply in the thread for via "slack" (pass slack.channel_id and slack.thread_ts from the thread link), else a draft DM to the person (pass slack.user_id when you know it). Run /no-ai-tells on the message before passing it, since the draft is the card\'s text word for word; the card\'s answer says exactly which slack_send_message_draft call to make, which you make in that same step, without asking Dan first.',
  SEEN,
].join(' ')

const SCHEMA = {
  type: 'object',
  properties: {
    repo: { type: 'string', description: 'owner/name' },
    pr: { type: 'integer' },
    deploy: { type: 'string', enum: ['live', 'deploying', 'failed', 'unreachable', 'none'] },
    checked: { type: 'string' },
    changed: { type: 'string' },
    see: { type: 'object', properties: { link: { type: 'string' }, clicks: { type: 'array', items: { type: 'string' } } }, required: ['link', 'clicks'] },
    requester: { type: 'object', properties: { name: { type: 'string' }, via: { type: 'string', enum: ['issue', 'slack', 'named'] }, issue: { type: 'integer' } }, required: ['name', 'via'] },
    message: { type: 'string' },
    slack: {
      type: 'object',
      description: "Where the message's Slack draft goes: channel_id and thread_ts of the thread a Slack requester asked in, or user_id for a DM to anyone else.",
      properties: { channel_id: { type: 'string' }, thread_ts: { type: 'string' }, user_id: { type: 'string' } },
    },
  },
  required: ['repo', 'pr', 'deploy', 'changed', 'see'],
}

export const register: Register = on => {
  // Wind down (scope-modes, #687) finishes only on what the card says, never on Claude's report.
  on('engine.create', async ($, e, next) => {
    const built = await next(e)
    const isItLive: IsItLive = {
      verdict: async ({ repo, pr }) => {
        if (typeof repo !== 'string' || !/^[\w.-]+\/[\w.-]+$/.test(repo)) throw new Error(`is-it-live: repo must be owner/name, not ${JSON.stringify(repo)}`)
        if (!Number.isInteger(pr) || pr <= 0) throw new Error(`is-it-live: pr must be the pull request number, not ${JSON.stringify(pr)}`)
        const all = (await built.state.get(verdictsRef)).value ?? {}
        const key = verdictKey(repo, pr)
        if (Object.prototype.hasOwnProperty.call(all, key)) return all[key] ?? null
        // A verdict an earlier build kept under the repo as Claude typed it, kept over a hot reload.
        const other = Object.keys(all).find(k => fold(k) === key)
        return other === undefined ? null : (all[other] ?? null)
      },
    }
    return { ...built, isItLive }
  })

  on('session.start', async ($, e, next) => {
    // A turn end is refused for a missing card only where somebody is at the prompt to see it (#1244).
    await $.state.set(interactiveRef, e.isInteractive === true)
    await $.tool.register({ name: 'card', description: DESCRIPTION, inputSchema: SCHEMA })
    await registerUnrelated($)
    await $.command.register({ name: 'live', description: "This project's recent change cards, and the messages not yet sent." })
    const started = await next(e)
    // #3667: a session started in a project that still owes an announcement for agents says so.
    await announcementsAtStart($)
    return started
  })

  // Answered here and never passed down, so the guards beneath (the secret guard) are asked through
  // mod-kit's screen before the card or its message is kept, toasted or pinned with Copy (#707).
  on('tool.call', { tool: TOOL }, async ($, e) => {
    const refused = await $.modkit.screen(e)
    if (refused) return refused
    const x = e as unknown as Record<string, unknown>
    const toolUseId = x.tool_use_id
    const input = toolArgs(x) as unknown as CardInput
    const why = reasonToRefuse(input)
    if (why) return { deny: `No card: ${why}` }

    // The merge, from GitHub: a card for an unmerged change would be the false "done" it exists to stop.
    // Asked as each account (#2000), so a repository only another logged in account can see has its card.
    const pr = await readGitHub($, ['pr', 'view', String(input.pr), '--repo', input.repo, '--json', 'state,title,url'])
    if ('error' in pr && pr.notAPr) {
      // GitHub says the number is no pull request there (an issue, #1943), so no card can ever be
      // made for it: a merge this session could not confirm under it, in that repository or in one
      // never read, is let go, as is one waiting in the background on that repository, or the turn
      // end would ask for it again at every stop. A merge GitHub confirmed is a pull request, and a
      // background merge whose repository was not read is the checkout's in the folder its command
      // ran in (where a cd before it left the shell, #2000), which each turn end asks GitHub about
      // itself, so for either the answer is about another repository's number.
      const settled = (o: IsItLiveOwed) =>
        o.pr === input.pr && (o.how === 'unproven' ? !o.repo || fold(o.repo) === fold(input.repo) : o.how === 'waiting' && o.repo !== undefined && fold(o.repo) === fold(input.repo))
      await $.state.set(owedRef, (await owedOf($)).filter(o => !settled(o)))
      return { deny: `No card: #${input.pr} in ${input.repo} is not a pull request, so no card is owed for it.` }
    }
    if ('error' in pr) return { deny: `No card: could not confirm #${input.pr} is merged (${pr.error}).` }
    let facts: { state?: string; title?: string; url?: string }
    try {
      facts = JSON.parse(pr.out)
    } catch {
      return { deny: `No card: GitHub's answer about #${input.pr} could not be read.` }
    }
    if (facts.state !== 'MERGED') {
      // GitHub says it never merged, so a merge this session could not confirm for it is settled
      // (#1244): one whose repository was not read, or was read as this one.
      if (facts.state === 'OPEN' || facts.state === 'CLOSED') {
        const left = (await owedOf($)).filter(o => !(o.pr === input.pr && o.how === 'unproven' && (!o.repo || fold(o.repo) === fold(input.repo))))
        await $.state.set(owedRef, left)
      }
      return { deny: `No card: #${input.pr} is ${String(facts.state ?? 'unknown').toLowerCase()}, not merged.` }
    }

    // An issue Dan or Claude filed is filed from Dan's own account, and gets no message (the spec).
    const notes: string[] = []
    let requester = input.requester
    let message = input.message
    let slack = input.slack
    if (requester?.via === 'issue') {
      // Asked as each account (#2000), as the pull request is.
      const issue = await readGitHub($, ['issue', 'view', String(requester.issue), '--repo', input.repo, '--json', 'author'])
      let author: string | undefined
      try {
        author = 'out' in issue ? (JSON.parse(issue.out) as { author?: { login?: string } }).author?.login : undefined
      } catch {
        author = undefined
      }
      const mine = author ? await accountsOf($) : undefined
      if (!author || !mine || 'error' in mine) return { deny: `No card: could not read who filed issue #${requester.issue} (${('error' in issue ? issue.error : undefined) ?? (mine && 'error' in mine ? mine.error : undefined) ?? 'no author in the answer'}).` }
      if (mine.note) notes.push(`Who filed issue #${requester.issue}: is it live ${mine.note}.`)
      // GitHub logins are one name in any case.
      if (mine.logins.some(l => fold(l) === fold(author as string))) {
        notes.push(`The message for ${requester.name} was dropped: issue #${requester.issue} was filed from your own account, so Dan or you asked for it.`)
        requester = undefined
        message = undefined
        slack = undefined
      }
    }

    const state = stateOf(input.deploy)
    const title = facts.title ?? `#${input.pr}`
    const now = await $.clock.now()
    // Kept under the repository as GitHub's own link names it, so a card Claude typed in another
    // case or under an old name is found by /live, by Copy and Mark sent, and by wind down (#702).
    // The link is read by mod-kit's one reader of a github.com link (#961); one it cannot read keeps
    // the card under the repository Claude gave, and says so.
    let linked: string | null = null
    try {
      linked = facts.url ? await $.modkit.linkRepo({ link: facts.url }) : null
    } catch (err) {
      notes.push(`GitHub's link for #${input.pr} could not be read (${String((err as Error)?.message ?? err)}), so the card is kept under ${input.repo} as given.`)
    }
    const repo = linked ?? input.repo
    const had = await cardsOf($, repo)
    const before = had.find(c => c.pr === input.pr)
    const kept: IsItLiveCard = { repo, pr: input.pr, title, url: facts.url ?? '', state, at: now }
    if (requester && message) {
      kept.requester = requester
      kept.message = message
      // Where its draft goes: this call's, else what an earlier card for the PR gave for the same
      // requester, so a live call need not repeat the thread a deploying call named (#2435). An
      // earlier card for someone else keeps its target: Kris's DM is never where Ana's draft goes.
      const same = before?.requester?.name === requester.name && before?.requester?.via === requester.via
      const to = slack ?? (same ? before?.slack : undefined)
      if (to) kept.slack = to
      // A message already marked sent stays sent only while it is the same message.
      if (before?.sentAt !== undefined && before.message === message) kept.sentAt = before.sentAt
    } else if (before?.requester && before.message) {
      // A card naming nobody leaves the message an earlier card owed as it was, sent or not: it
      // waits until Dan presses Mark sent (#704), never until the next card. That holds too when
      // this card's requester was dropped as Dan's own, since the earlier one asked for something
      // else; Claude is told it still waits, beside the note that this card's was dropped.
      kept.requester = before.requester
      kept.message = before.message
      if (before.slack) kept.slack = before.slack
      if (before.sentAt !== undefined) kept.sentAt = before.sentAt
      else if (input.requester) notes.push(`The earlier message for ${before.requester.name} still waits until Dan marks it sent.`)
    }
    // #2435: a message the change is out for is also saved as a Slack draft, which the session does
    // (the mod never calls Slack). Asked again on each such card, saying when an earlier card asked
    // for one to the same place: this card with this message, or another, whose draft this replaces.
    // #2630: saved in the step the card shows it, with no question (card.ts says how).
    let noted: { pr: string; name: string; message: string } | undefined
    if (pinnable(kept) && kept.requester && kept.message) {
      const key = draftKeyOf(kept.requester, kept.slack)
      const prior = key === undefined ? undefined : had.find(c => c.draftAsked === key)
      const same = prior !== undefined && prior.pr === input.pr && prior.message === kept.message
      const earlier = prior ? { earlier: { pr: prior.pr, same } } : {}
      notes.push(draftLineOf({ requester: kept.requester, message: kept.message, ...(kept.slack ? { slack: kept.slack } : {}), ...earlier }))
      if (key !== undefined) kept.draftAsked = key
      // A thread the session recorded is then owed this message, not a reply of its own; asked again
      // for the same message, it is owed it only if the first ask is still unsaved, which it keeps.
      if (key?.startsWith('thread:') && !same) noted = { pr: `${repo}#${input.pr}`, name: kept.requester.name, message: kept.message }
    }
    // A card asking for no draft (deploying, failed, sent) still replaces the PR's earlier card, so
    // it keeps the record that a draft was asked for there: it is still in Slack (#2515).
    if (kept.draftAsked === undefined && before?.draftAsked !== undefined) kept.draftAsked = before.draftAsked
    await saveCards($, repo, [kept, ...had.filter(c => c.pr !== input.pr)])
    // #2578: a card whose draft goes to a thread pasted mid session records its PR as one for it.
    if (kept.slack?.channel_id && kept.slack.thread_ts) {
      const t = { channel: kept.slack.channel_id, ts: kept.slack.thread_ts }
      await relateCard($, t, `${repo}#${input.pr}`)
      if (noted) await noteCard($, t, noted)
    }
    const verdicts = (await $.state.get(verdictsRef)).value ?? {}
    await $.state.set(verdictsRef, { ...verdicts, [verdictKey(repo, input.pr)]: { state, at: now } })
    // Taken out of the band when the card carries no message for it, or holds it until live (#1335).
    if (!kept.message || !pinnable(kept)) await $.modkit.clearBandRow({ mod: MOD, id: buttonId(repo, input.pr) }).catch(() => undefined)
    const unpinned = await pin($, kept)
    if (unpinned) notes.push(`The message for ${kept.requester?.name} could not be pinned in the band (${unpinned}); /live lists it.`)
    // Who a held message is for: the one this card keeps, or the requester this call named before
    // writing it, whose message the live call owes. A message Dan marked sent waits for nothing.
    const waiting = isOut(state) || kept.sentAt !== undefined ? undefined : (kept.requester ?? requester)
    if (waiting)
      notes.push(`The message for ${waiting.name} is held, not shown to Dan, until a card for #${input.pr} says live: once you confirm it is live, call this again with deploy "live"${kept.message ? '' : ' and the message'}.`)

    // #3667: the announcement for agents this pull request owes. GitHub is asked here too, so a
    // merge this session never saw land is kept; only a card saying the change is out asks for its
    // draft, and a deploying card settles nothing (announcing.ts).
    notes.push(...(await announcementAtCard($, repo, input.pr, state, await announcementOf($, repo, input.pr))))

    const { requester: _r, message: _m, slack: _s, ...rest } = input
    const shown ={ ...rest, ...(waiting ? { requester: waiting } : {}), state, title, url: kept.url }
    try {
      await $.modkit.card({ toolUseId: String(toolUseId ?? ''), ...cardOf(shown) })
    } catch (err) {
      notes.push(`The card could not be drawn boxed (${String((err as Error)?.message ?? err)}), so it shows as text.`)
    }
    $.ui.toast(titleOf(state, title))
    return {
      result: cardText(shown),
      context: [...notes, SEEN],
    }
  }).catch(($, e, next) => cutOwn('the is it live mod', next))

  // #1244: a Bash call that merges carries a line saying to show the card, once GitHub says what
  // the merge did. Passed down first and changed only by that line, so every guard beneath still
  // judges the call; a call refused before it ran merged nothing.
  on('tool.call', { tool: 'Bash' }, async ($, e, next) => {
    const input = e as unknown as Record<string, unknown>
    const command = String(input.command ?? '')
    // No merge spelling mod-kit reads lacks the word, so most calls are passed without reading.
    if (!/merge/i.test(command)) return next(e)
    const at = await $.clock.now()
    const done = await next(e)
    if (done.deny !== undefined) return done
    try {
      const session = await $.session.cwd()
      const { calls, skew } = await mergesIn($, command, session)
      // Said where Claude reads it on each such call, since a merge this missed would go unseen; Dan
      // is told once (#1281).
      const unread: string[] = []
      if (skew !== undefined) {
        const news = skewNews(skew, MOD)
        if (news) $.ui.toast(news)
        unread.push(`is it live could not tell whether this command also ran the merge helper (${msg(skew)}). If it merged a pull request, show Dan its is it live card: load the card tool with ToolSearch with the query "select:${TOOL}".`)
      }
      if (!calls.length) return unread.length ? { ...done, context: [...(done.context ?? []), ...unread] } : done
      const background = input.run_in_background === true || typeof (done.result as { backgroundTaskId?: unknown } | undefined)?.backgroundTaskId === 'string'
      const task = (done.result as { backgroundTaskId?: unknown } | undefined)?.backgroundTaskId
      const lines = [...(await afterMerges($, calls, at, { failed: done.isError === true, background, agent: e.agentId !== undefined, ...(typeof task === 'string' ? { task } : {}) }, session)), ...unread]
      return lines.length ? { ...done, context: [...(done.context ?? []), ...lines] } : done
    } catch (err) {
      // Said where Claude reads it: a merge this missed would otherwise go unseen (fail loud).
      $.ui.log(`is-it-live: could not read whether a Bash call merged a PR: ${msg(err)}`, { to: 'debug' })
      return { ...done, context: [...(done.context ?? []), `is it live could not tell whether this command merged a pull request (${msg(err)}). If it did, show Dan its is it live card: load the card tool with ToolSearch with the query "select:${TOOL}".`] }
    }
  }).catch(watchesOnly)

  // #1244: the turn does not end while a PR merged in this session has no card. Asked after the
  // hooks beneath (wind down, the overnight driver), whose block is kept beside this one. Refused
  // once per merge in a chain of turn ends, so a card that cannot be made (GitHub not answering)
  // never traps the turn, a sleeping worker's included: the next end in the chain goes ahead, said.
  // #2436: the draft reply a Slack thread the session started from is owed is held here too, after
  // the card's check has asked GitHub about the background merges, so a merge that landed since the
  // last turn end counts and one still in flight does not (drafts.ts).
  // #3655: cut for time or thrown, this hook holds nothing and the turn ends as the hooks beneath
  // decide. That pass is declared in its catch, where the guard catch check reads it.
  on('classic.Stop', async ($, e, next) => {
    const r = await next(e)
    if ((await $.state.get(interactiveRef)).value !== true) return r
    const ours = [await cardHold($, e)]
    try {
      ours.push(await draftHold($, e, await owedOf($)))
    } catch (err) {
      $.ui.toast(`Is it live could not check whether a Slack thread is owed a draft reply: ${msg(err)}`)
    }
    // #3667: and the announcement for agents this session's own card found live and asked a draft of.
    try {
      ours.push(await announcementHold($, e))
    } catch (err) {
      $.ui.toast(`Is it live could not check whether an announcement for agents is still owed its draft: ${msg(err)}`)
    }
    const block = [r.block, ...ours].filter((s): s is string => typeof s === 'string' && s !== '').join('\n\n')
    return block ? { ...r, block } : r
  }).catch(() => cutPasses('a turn end is held only for a card or a draft this hook read as owed, and a hold it could not read would cost a turn on a guess'))

  registerDrafts(on)

  // #771: the call's own row is Claude Code's echo of the tool's input, which carried every fact the
  // card under it shows (the changed text, checked, see, the message). Drawn naming the change
  // alone, so the card is the one place they are read. A call missing either field keeps its whole
  // row, so the refusal under it reads against what was sent (and the engine is never handed a
  // field left undefined, which it cannot draw).
  on('ui.render', { component: 'ToolUse', props: { tool: TOOL } }, ($, e, next) => {
    const input = e.props.input as { repo?: unknown; pr?: unknown } | null | undefined
    if (typeof input?.repo !== 'string' || typeof input?.pr !== 'number') return next(e)
    return next({ ...e, props: { ...e.props, input: { repo: input.repo, pr: input.pr } } })
  })

  // Copy and Mark sent, on any message this mod pinned, pressed by a click or by /press (#939):
  // mod-kit raises both as modkit.press. One hook for all of them: the buttons are named after their
  // card, so they cannot be listed when the module loads. #3667: the buttons of an announcement's
  // row (named announce-, which the message row's never are) are answered here too, since the
  // engine takes one hook on this event from a mod.
  on('modkit.press', async ($, e, next) => {
    const announced = pressedOf(MOD, String(e.element ?? ''))
    if (announced) {
      await announcementPressed($, announced, e.surface)
      return { value: { isAnswered: true } }
    }
    const m = new RegExp(`^${MOD}:(copy|sent)-(.+)$`).exec(String(e.element ?? ''))
    if (!m) return next(e)
    // A copy, or a card saved and its row cleared: well inside a noun's 10 s (#744), so the press is
    // answered once its work is done.
    const answered = { value: { isAnswered: true } }
    const [, verb, id] = m
    const c = await cardOfButton($, String(id))
    if (!c || !c.message) {
      $.ui.toast('That message is no longer kept.')
      return answered
    }
    if (verb === 'copy') {
      const r = await $.ui.copy({ text: c.message, surface: e.surface as never })
      if (!r.isCopied) $.ui.toast(`Not copied: ${r.reason}`)
    } else {
      const at = await $.clock.now()
      const cards = await cardsOf($, c.repo)
      await saveCards($, c.repo, cards.map(x => (x.pr === c.pr ? { ...x, sentAt: at } : x)))
      // The row is cleared under the id it was pinned with, which an earlier build may have spelled
      // in another case.
      await $.modkit.clearBandRow({ mod: MOD, id: String(id) })
      if (id !== buttonId(c.repo, c.pr)) await $.modkit.clearBandRow({ mod: MOD, id: buttonId(c.repo, c.pr) })
    }
    return answered
  })

  on('command.run', { command: 'live' }, async $ => {
    // owner/name from the session's origin, read by mod-kit's one reader (#951).
    // A reading that fails is said as that, never as a folder with no GitHub repository (#979 review).
    let repo: string | null
    try {
      const here = await $.session.repo()
      repo = here ? (await $.modkit.repo({ root: here.root, remote: here.remote })).github : null
    } catch (err) {
      return { text: `This session's repository could not be read (${String((err as Error)?.message ?? err)}), so its cards cannot be listed.` }
    }
    if (!repo) return { text: 'This folder has no GitHub repository, so it has no cards.' }
    // Cards are kept under the name GitHub's own link gives the repository, which after a rename is
    // not the name a checkout's origin may still carry, so GitHub is asked for its name now (it
    // follows renames). When it cannot be asked, the remote's name alone is read, and /live says so.
    const now = await run($, ['gh', 'repo', 'view', repo, '--json', 'nameWithOwner', '--jq', '.nameWithOwner'])
    const current = (now.out ?? '').trim()
    const names = [repo, ...(current && fold(current) !== fold(repo) ? [current] : [])]
    const all: IsItLiveCard[] = []
    for (const name of names) all.push(...(await cardsOf($, name)))
    // Both names are one repository, so a PR is one card: the newest, whichever name it is under.
    const byPr = new Map<number, IsItLiveCard>()
    for (const c of all) {
      const seen = byPr.get(c.pr)
      if (!seen || c.at > seen.at) byPr.set(c.pr, c)
    }
    // A message waits until Dan presses Mark sent (#704), so one an older card under the other name
    // still owes is not dropped with that card: it is listed with the newest, and pinned from the
    // card that holds it, which is the one Mark sent then finds.
    const owes = (c: IsItLiveCard) => Boolean(c.requester && c.message && c.sentAt === undefined)
    const shown = [...byPr.values()]
      .map(c => ({ c, owing: owes(c) ? c : all.filter(o => o.pr === c.pr && owes(o)).sort((a, b) => b.at - a.at)[0] }))
      .sort((a, b) => b.c.at - a.c.at)
    // Newest first across both names, as cardsOf gives one name's: the band pins in this order.
    // Every message not yet sent whose change is out is pinned again, so Copy and Mark sent are at
    // hand in any session; one whose change is not is held (#1335). Whether it is out is the newest
    // card's state for the PR, as the list below says, wherever the message is kept.
    for (const { c, owing } of shown) if (owing) await pin($, { ...owing, state: c.state })
    const cards = shown.map(({ c, owing }) => (owing && owing !== c ? { ...c, requester: owing.requester, message: owing.message, sentAt: undefined } : c))
    const unasked = now.error !== undefined ? `\n\nGitHub could not be asked for the name this repository has now (${now.error}), so any cards kept under another name for it may be missing.` : ''
    // #3667: then the announcements for agents the project still owes, which outlive their cards.
    return { text: liveList(cards) + (await announcementList($, names)) + unasked }
  })
}
