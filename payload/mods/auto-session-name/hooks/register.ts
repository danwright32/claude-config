import type { EngineInterface, Register } from 'claude-code'
import { errorText } from './mod-kit/skew.ts'
import { watchesOnly } from './mod-kit/hold.ts'
import { liveRecord, type Live } from './mod-kit/liverecord.ts'
import { turnNow } from './mod-kit/turnnow.ts'
import type { AutoSessionNameRecord as Rec } from '../types/index.d.ts'
import { accountKey, automaticTitle, gapAfter, isDisconnectByHand, isInPlace, isLastTry, isSettled, labelAfter, labelText, lostSoon, mayTry, openedAfter, planFor, respaced, takesAnswer, titleOf, triesOf, type Seen, type Try } from './entry.ts'
import { callEnds, callRuns, callStarts, coverPrompt, COVERS_THE_PROMPT, findTab, isTyping, noteChange, noteDrawnSite, noteEdit, noteHint, noteSent, noteAgentTurn, noteSite, noteTurnStart, stopsCommand, stopsMessage, typeInTab, untilTyped, type Typed } from './midturn.ts'
import { CONNECTED, noteHeldBack } from './heldback.ts'
import { loads } from './known.ts'
import { cleanName, hasExchange, namePrompt, NO_DANS, renameOutcome, repoLabel, withDans, withRepo } from './name.ts'
import { isLeft } from './typing.ts'

const MOD = 'auto-session-name'
const WAIT_MS = 10 * 60_000
const isFromPhone = (origin: { kind: string } | undefined): boolean => origin?.kind === 'bridge'
const HAIKU_MS = 30_000
const CLAIM_MS = 3 * 60_000
const RENEW_MS = CLAIM_MS / 3
const WHO = 'Auto session name'
const LOOK_MS = 15_000
const SWITCH_MS = 45_000
const REMEMBERED_MAX = 2_000

const errText = (err: unknown) => errorText(err, MOD)

const turn = turnNow(MOD)
const turnRef = { plugin: 'auto-session-name', key: 'runningTurn' } as const
const turnStore = ($: EngineInterface) => ({
  get: async () => (await $.state.get(turnRef)).value,
  set: async (id: string | null) => void (await $.state.set(turnRef, id)),
  log: (line: string) => $.ui.log(line, { to: 'debug' }),
})

type Held = { rec: Rec | null; version: number; id: string; isFollowing: boolean }
const read = async ($: EngineInterface): Promise<Held> => {
  const [held, id] = await Promise.all([$.state.get({ plugin: 'auto-session-name', key: 'record' }), $.session.id()])
  const rec = held.value ?? null
  const isMine = rec?.sessionId === id
  return { rec: isMine ? rec : null, version: held.version, id, isFollowing: !isMine && rec?.isInteractive === true }
}

const update = async ($: EngineInterface, change: (cur: Rec | null) => Rec | undefined): Promise<Rec | null> => {
  for (let i = 0; i < 5; i++) {
    const { rec, version, id, isFollowing } = await read($)
    const cur: Rec | null = isFollowing ? { ...fresh(id, await $.clock.now(), true), outcome: 'left' } : rec
    const next = change(cur ? { ...cur } : null)
    if (next === undefined) return cur
    const r = await $.state.set({ plugin: 'auto-session-name', key: 'record' }, next, { ifVersion: version })
    if (r.isSet) return next
  }
  throw new Error('the record kept changing underneath five writes in a row')
}

const fresh = (sessionId: string, now: number, isInteractive: boolean | null, knownTitle = ''): Rec => ({
  sessionId,
  startedAt: now,
  isInteractive,
  outcome: 'waiting',
  failures: 0,
  isDue: false,
  knownTitle,
  isRenamedByHand: false,
  pendingTitle: null,
  madeName: null,
  claim: null,
  dans: { words: [], imageTurns: 0 },
})

type Remembered = { account?: string }
const KEPT = 'session:'
const debug = ($: EngineInterface, line: string) => $.ui.log(`${MOD}: ${line}`, { to: 'debug' })

const remembered = async ($: EngineInterface, id: string): Promise<Remembered> => {
  const held = await $.store.get(`${KEPT}${id}`)
  return typeof held === 'object' && held !== null ? (held as Remembered) : {}
}

const remember = async ($: EngineInterface, id: string, more: Remembered) => {
  try {
    const held = await remembered($, id)
    await $.store.set(`${KEPT}${id}`, { ...held, ...more })
    if (Object.keys(held).length > 0) return
    const kept = (await $.store.keys()).filter(k => k.startsWith(KEPT))
    for (const old of kept.slice(0, Math.max(0, kept.length - REMEMBERED_MAX))) await $.store.delete(old)
  } catch (err) {
    debug($, `could not remember this session's account (${errText(err)})`)
  }
}

const withoutReplaced = (cur: Rec, title: string) => (title && title === cur.replaces ? '' : title)

const fail = async ($: EngineInterface, why: string, mine: (cur: Rec | null) => boolean) => {
  let owned = false
  const rec = await update($, cur => {
    owned = mine(cur)
    if (!cur || !owned) return undefined
    const failures = cur.failures + 1
    return { ...cur, failures, claim: null, outcome: failures >= 2 ? 'gave-up' : 'waiting' }
  })
  if (!owned) return
  if (rec?.outcome === 'waiting') $.ui.log(`${WHO} couldn't name this session: ${why}. It will try once more when the session is next idle.`)
  else $.ui.log(`${WHO} couldn't name this session: ${why}. It won't try again, so /rename names it.`)
}

let toldBackground = false
const inBackground = ($: EngineInterface, work: () => Promise<unknown>) =>
  work().catch(err => {
    if (toldBackground) return
    toldBackground = true
    $.ui.log(`${WHO} couldn't name this session: ${errText(err)}. It will try again when the session is next idle.`)
  })

const haikuWhy = (r: { reason?: string; status?: number }) => {
  if (r.reason === 'aborted') return `Haiku did not answer within ${HAIKU_MS / 1000} seconds`
  if (r.reason === 'empty-reply') return "Haiku's reply was empty"
  if (r.reason === 'api-error') return `Haiku returned an error${r.status ? ` (${r.status})` : ''}`
  return `Haiku did not answer (${r.reason ?? 'no reason given'})`
}

let attempts = 0

const turnState = async ($: EngineInterface): Promise<'running' | 'over' | 'unread'> => {
  try {
    return (await turn.running(turnStore($))) === null ? 'over' : 'running'
  } catch (err) {
    debug($, `could not read whether a turn is running (${errText(err)}), so this waits as if one were`)
    return 'unread'
  }
}

const runningTurn = async ($: EngineInterface): Promise<string | null> => {
  try {
    return await turn.running(turnStore($))
  } catch {
    return 'unread'
  }
}
const noteHold = ($: EngineInterface, why: string): void => void noteHeldBack($, why, () => runningTurn($))

const attempt = async ($: EngineInterface): Promise<void> => {
  await noteNameNow($)
  const now = await $.clock.now()
  const id = `${now}.${++attempts}.${Math.random().toString(36).slice(2, 8)}`
  const mine = (cur: Rec | null) => cur?.claim?.id === id
  const claimed = await update($, cur => {
    if (!cur || cur.isInteractive !== true || cur.outcome !== 'waiting') return undefined
    if (!cur.isDue && now - cur.startedAt < WAIT_MS) return undefined
    if (cur.claim && now - cur.claim.at < CLAIM_MS) return undefined
    if (cur.isRenamedByHand || cur.knownTitle) return { ...cur, isDue: true, outcome: 'left', claim: null }
    return { ...cur, isDue: true, claim: { id, at: now } }
  })
  if (!claimed || claimed.outcome !== 'waiting' || !mine(claimed)) return
  const release = () => update($, cur => (cur && mine(cur) ? { ...cur, claim: null } : undefined))

  let name = claimed.madeName ?? ''
  if (!name) {
    let messages
    try {
      messages = await $.session.messages()
    } catch (err) {
      return fail($, `the conversation could not be read (${errText(err)})`, mine)
    }
    const dans = claimed.dans ?? NO_DANS
    if (!hasExchange(messages, dans)) {
      await release()
      return
    }

    let reply: string
    try {
      const r = await $.model.complete({ model: 'haiku', prompt: namePrompt(messages, dans), maxTokens: 60, effort: 'low', timeoutMs: HAIKU_MS })
      if (!r.isAnswered) return fail($, haikuWhy(r as { reason?: string; status?: number }), mine)
      reply = r.text
    } catch (err) {
      return fail($, `the call to Haiku was refused (${errText(err)})`, mine)
    }
    const cleaned = cleanName(reply)
    if ('refused' in cleaned) return fail($, cleaned.refused === 'empty' ? "Haiku's reply was empty" : "Haiku's reply was too long to be a name", mine)
    name = cleaned.name
  }

  const made = name
  await noteNameNow($)
  const still = await update($, cur => {
    if (!cur || !mine(cur)) return undefined
    if (cur.isRenamedByHand || cur.knownTitle) return { ...cur, outcome: 'left', claim: null }
    return cur.madeName === made ? undefined : { ...cur, madeName: made }
  })
  if (!still || still.outcome !== 'waiting' || !mine(still)) return

  let unread = ''
  let label: string | null = null
  if (!claimed.isVerbatim) {
    try {
      const repo = await $.session.repo()
      label = repo ? repoLabel((await $.modkit.repo({ root: repo.root, remote: repo.remote })).name) : null
    } catch (err) {
      unread = errText(err)
    }
    name = withRepo(label, name)
  }

  const armed = await update($, cur => (cur && mine(cur) && cur.outcome === 'waiting' && cur.pendingTitle !== name ? { ...cur, pendingTitle: name } : undefined))
  if (!armed || armed.outcome !== 'waiting' || !mine(armed)) return

  if ((await turnState($)) !== 'over') {
    await release()
    $.ui.log(`${MOD}: a turn is running, so the name waits for the next message or the turn's end`, { to: 'debug' })
    return
  }

  const renew = $.clock.every(RENEW_MS, () => {
    void $.clock
      .now()
      .then(at => update($, cur => (cur && mine(cur) ? { ...cur, claim: { id, at } } : undefined)))
      .catch(err => $.ui.log(`${MOD}: could not keep the naming claim fresh (${errText(err)})`, { to: 'debug' }))
  })
  let outcome: 'set' | 'refused' | 'unknown'
  let detail = ''
  try {
    const res = await $.command.run({ command: 'rename', args: name })
    outcome = renameOutcome(res.text)
    detail = res.text ?? '(no text)'
  } catch (err) {
    outcome = 'refused'
    detail = errText(err)
  } finally {
    renew.cancel()
  }
  if (unread) $.ui.log(`${WHO} named this session without its repository in front: the repository could not be read (${unread}).`)
  await update($, cur =>
    cur && mine(cur) ? { ...cur, outcome: 'named', claim: null, pendingTitle: outcome === 'set' ? null : name, replaces: outcome === 'set' ? null : cur.replaces, knownTitle: outcome === 'set' ? name : cur.knownTitle } : undefined,
  )
  $.ui.log(`${MOD}: /rename answered ${outcome} (${detail}); ${outcome === 'set' ? 'named' : 'will set sessionTitle on the next message'}`, { to: 'debug' })
}

const readLive = ($: EngineInterface): Promise<Live | null> =>
  liveRecord({ home: () => $.env.get('HOME'), id: () => $.session.id(), list: dir => $.fs.list(dir), read: path => $.fs.read(path) })

const knownOf = (rec: Rec) => rec.knownTitle || rec.pendingTitle || rec.replaces || ''
const plainName = (rec: Rec, live: Live | null) => labelText(titleOf(live, knownOf(rec)) || automaticTitle(live))

const take = async ($: EngineInterface, rec: Rec & { seen: Seen }, live: Live | null, now: Seen, isForMessage = false): Promise<boolean> => {
  const known = knownOf(rec)
  const shown = titleOf(live, known) || automaticTitle(live)
  const isNameOnItsWay = rec.outcome === 'waiting' && !!rec.pendingTitle
  const isConnectedByName = rec.byName?.account === now.account && rec.byName.outcome !== 'failed'
  let plan = isNameOnItsWay || isConnectedByName
    ? 'none'
    : planFor({ live, seen: rec.seen, account: now.account, known, isLabeled: isInPlace(rec.label, now.entry), isWaiting: rec.outcome === 'waiting', isByHand: rec.isRenamedByHand })
  const at = await $.clock.now()
  if (plan === 'fresh') {
    const messages = await $.session.messages().catch(err => {
      debug($, `the conversation could not be read (${errText(err)}), and there is no current name to set again`)
      return []
    })
    if (!hasExchange(messages, rec.dans ?? NO_DANS)) plan = 'none'
  }
  const isLost = live?.source === 'derived' && now.account === rec.seen.account
  const again = plan === 'again' ? (isLost ? shown : respaced(shown)) : null
  let isTaken = false
  await update($, cur => {
    isTaken = false
    if (!cur?.seen || cur.seen.entry !== rec.seen.entry || cur.seen.account !== rec.seen.account) return undefined
    if (cur.claim && at - cur.claim.at < CLAIM_MS) return undefined
    if (cur.outcome !== rec.outcome || cur.pendingTitle !== rec.pendingTitle || cur.knownTitle !== rec.knownTitle || cur.isRenamedByHand !== rec.isRenamedByHand) return undefined
    isTaken = true
    const opened = cur.byName?.account === now.account ? openedAfter(cur.byName, at) : cur.opened
    if (plan === 'none') return { ...cur, seen: now, byName: null, gap: null, opened }
    return {
      ...cur,
      seen: now,
      byName: null,
      gap: null,
      opened,
      outcome: 'waiting',
      failures: 1,
      isDue: true,
      claim: null,
      pendingTitle: again,
      knownTitle: '',
      isRenamedByHand: false,
      madeName: again,
      isVerbatim: again !== null,
      replaces: shown || null,
    }
  })
  if (!isTaken) return false
  await remember($, rec.sessionId, { account: now.account })
  if (plan !== 'none' && !isForMessage) await inBackground($, () => attempt($))
  return true
}

const hasSeen = (rec: Rec | null): rec is Rec & { seen: Seen } => rec?.isInteractive === true && !!rec.seen

const noteName = async ($: EngineInterface, rec: Rec, live: Live | null): Promise<Rec | null> => {
  const name = titleOf(live, '')
  const isNews = (r: Rec) => !!name && name !== r.knownTitle && name !== r.pendingTitle && name !== r.replaces
  if (!isNews(rec)) return rec
  return update($, cur =>
    cur && isNews(cur) ? { ...cur, knownTitle: name, pendingTitle: null, replaces: null, madeName: null, claim: null, outcome: cur.outcome === 'waiting' ? 'left' : cur.outcome } : undefined,
  )
}

const noteNameNow = async ($: EngineInterface) => {
  const { rec } = await read($)
  if (rec?.isInteractive === true && rec.outcome === 'waiting') await noteName($, rec, await readLive($))
}

const noteAccount = async ($: EngineInterface, rec: Rec) => {
  const account = accountKey(await $.modkit.account())
  if (!account) return
  const held = await remembered($, rec.sessionId)
  if (!held.account) await remember($, rec.sessionId, { account })
  await update($, cur => (cur && !cur.seen ? { ...cur, seen: { entry: null, account: held.account ?? account } } : undefined))
}

const confirm = async ($: EngineInterface, rec: Rec, live: Live | null): Promise<boolean> => {
  const name = rec.pendingTitle
  if (!name || name === rec.replaces || rec.outcome !== 'named' || !live || titleOf(live, '') !== name) return false
  await update($, cur => (cur?.pendingTitle === name && cur.outcome === 'named' ? { ...cur, pendingTitle: null, replaces: null, knownTitle: name } : undefined))
  return true
}

const toldNoLabel = new Set<'set' | 'drop'>()
const setLabel = async ($: EngineInterface, name: string): Promise<boolean> => {
  const wanted = name || undefined
  let why: string | undefined
  try {
    if (((await $.env.get('CLAUDE_REMOTE_CONTROL_SESSION_NAME_PREFIX')) || undefined) === wanted) return true
    why = (await $.env.set('CLAUDE_REMOTE_CONTROL_SESSION_NAME_PREFIX', wanted)).deny
  } catch (err) {
    why = errText(err)
  }
  if (why === undefined) return true
  const step = name ? 'set' : 'drop'
  if (!toldNoLabel.has(step)) {
    toldNoLabel.add(step)
    $.ui.log(
      name
        ? `${WHO} could not give Claude Code this session's name for its next Remote Control entry (${why}), so after an account switch the app may show "Chat on" and the computer's name.`
        : `${WHO} could not drop the name of the session this one was started from, or its own earlier one (${why}), so the app may show that name for this session until it has its own.`,
    )
  }
  return false
}

const noteLabel = async ($: EngineInterface, rec: Rec, live: Live | null): Promise<Rec | null> => {
  const name = plainName(rec, live)
  const isSet = await setLabel($, name)
  return update($, cur => {
    if (!cur) return undefined
    const next = labelAfter(cur.label, isSet ? name : '', live?.entry ?? null)
    return cur.label?.name === next.name && cur.label.during === next.during ? undefined : { ...cur, label: next }
  })
}

const notConnected = ($: EngineInterface, why: string) =>
  $.ui.log(`${WHO} could not connect this session to the Claude app under its exact name (${why}), so the app may show "Chat on" and the name.`)

const noteResult = async ($: EngineInterface, tried: Try, outcome: 'connected' | 'failed', why: string) => {
  const at = await $.clock.now()
  let isNews = false
  await update($, cur => {
    isNews = false
    const held = cur?.byName
    if (!cur || !takesAnswer(held, tried, outcome)) return undefined
    isNews = outcome === 'failed' && !held.isSaid
    return { ...cur, byName: { ...held, outcome, at, ...(outcome === 'failed' ? { askedAt: held.askedAt ?? held.at } : {}), isSaid: held.isSaid || (isNews && why !== '' && isLastTry(tried)) } }
  })
  if (!isNews) return
  debug($, `try ${triesOf(tried)} to connect by name failed (${why || 'canceled'})`)
  if (why && isLastTry(tried)) notConnected($, why)
}
const noteOpened = async ($: EngineInterface) => {
  const account = accountKey(await $.modkit.account())
  const now = await $.clock.now()
  const noted = await update($, cur =>
    cur?.seen && cur.byName?.account === account
      ? { ...cur, seen: { ...cur.seen, account }, gap: null, opened: openedAfter(cur.byName, now), byName: { ...cur.byName, outcome: cur.byName.outcome === 'failed' ? 'failed' : 'opened' } }
      : undefined,
  )
  if (noted?.seen?.account === account) await remember($, noted.sessionId, { account })
}
const ANSWER_MS = 13_000
const waitFor = { asked: CLAIM_MS, connected: LOOK_MS, opened: Infinity, failed: Infinity }

let turnSeenAt: number | null = null
const isOverdue = async ($: EngineInterface, tried: Try, now: number): Promise<boolean> => {
  if (tried.outcome !== 'asked') return now - tried.at >= waitFor[tried.outcome]
  if (turnSeenAt === null || (await turnState($)) !== 'over') turnSeenAt = now
  return now - Math.max(tried.at, turnSeenAt) >= waitFor.asked
}

const sayTypedFailed = ($: EngineInterface, tried: Try, why: string) => {
  const next = isLastTry(tried) ? 'Nothing more is typed, and the session connects once no turn is running' : 'It is tried again'
  debug($, `could not connect to the Claude app by typing (try ${triesOf(tried)}: ${why}). ${next}`)
}

const lastTypedAt = (typed: Rec['typed']): number | null => (!typed ? null : typed.typedAt === undefined ? typed.at : typed.typedAt)

const noteTyped = async ($: EngineInterface, tried: Try, typed: Typed, earlier: Rec['typed'] = null) => {
  const at = await $.clock.now()
  const why = typed.outcome === 'connected' ? undefined : typed.why
  await update($, cur => {
    if (cur?.typed?.account !== tried.account || cur.typed.at !== tried.at || cur.typed.outcome === 'opened') return undefined
    if (typed.outcome !== 'not typed') return { ...cur, typed: { ...cur.typed, outcome: typed.outcome, at, why, typedAt: lastTypedAt(typed.outcome === 'failed' && typed.isUntyped ? earlier : cur.typed) } }
    return { ...cur, typed: earlier }
  })
  if (typed.outcome === 'failed') sayTypedFailed($, tried, typed.why)
}

const nextTry = (tried: Try) => (isLastTry(tried) ? 'it was the last' : 'it waits to try again')
const byNameWhy = (tried: Try) =>
  tried.outcome === 'failed' ? `try ${triesOf(tried)} by name failed, and ${nextTry(tried)}` : `asked by name (try ${triesOf(tried)})`
const typedWhy = (tried: Try & { why?: string }) =>
  tried.outcome === 'failed' ? `try ${triesOf(tried)} by typing failed (${tried.why ?? 'the connection was lost soon after it opened'}), and ${nextTry(tried)}` : `typed /remote-control (try ${triesOf(tried)})`

let lastNotTyped = ''
const connectMidTurn = async ($: EngineInterface, rec: Rec & { seen: Seen }, account: string) => {
  const now = await $.clock.now()
  const { rec: cur } = await read($)
  const tried = cur?.typed
  if (!mayTry(tried, now)) return tried ? noteHold($, typedWhy(tried)) : undefined
  const mine: Try = { account, outcome: 'asked', at: now, count: triesOf(tried) + 1 }
  const isSame = (r: Rec | null) => r?.seen?.entry === rec.seen.entry && !r.offByHandAt
  let isMine = false
  await update($, r => {
    isMine = isSame(r) && r?.typed?.at === cur?.typed?.at && r?.typed?.outcome === cur?.typed?.outcome
    return r && isMine ? { ...r, typed: { ...mine, typedAt: lastTypedAt(tried) } } : undefined
  })
  if (!isMine) return
  const startsTyping = async (): Promise<boolean> => {
    const at = await $.clock.now()
    let isStillMine = false
    await update($, r => {
      isStillMine = isSame(r) && r?.typed?.at === mine.at && r.typed.outcome === 'asked'
      return r?.typed && isStillMine ? { ...r, typed: { ...r.typed, typedAt: at } } : undefined
    })
    return isStillMine
  }
  let typed: Typed
  let isTabFound = false
  try {
    const tab = await findTab($)
    isTabFound = true
    const running = await turn.running(turnStore($)).catch(() => '')
    typed = isLeft(tab)
      ? { outcome: 'failed', why: tab.left, isUntyped: true }
      : !running
      ? { outcome: 'not typed', why: running === null ? 'the turn has ended' : 'whether the turn still runs could not be read' }
      : await typeInTab($, tab, running, async () => {
          const live = await readLive($)
          if (!isSame((await read($)).rec) || !live || live.entry) return 'this session no longer needs it'
          if (live.isWaiting) return 'a dialog is open'
          const now = await turnState($)
          if (now === 'unread') return 'whether the turn still runs could not be read'
          if (now !== 'running') return 'the turn has ended'
          return (await startsTyping()) ? '' : 'this session no longer needs it'
        })
  } catch (err) {
    typed = { outcome: 'failed', why: errText(err), ...(isTabFound ? {} : { isUntyped: true as const }) }
  }
  if (typed.outcome === 'not typed' && typed.why !== lastNotTyped) debug($, `did not type /remote-control: ${typed.why}. The next look tries again`)
  lastNotTyped = typed.outcome === 'not typed' ? typed.why : ''
  await noteTyped($, mine, typed, tried)
  noteHold($, typed.outcome === 'not typed' ? typed.why : typedWhy({ ...mine, ...typed }))
}

const typedNow = (typed: Try | null | undefined, account: string, now: number): Try | null => {
  if (typed?.outcome === 'opened') return lostSoon({ ...typed, count: triesOf(typed) }, account, now)
  return typed?.account === account ? typed : null
}

const connectByName = async ($: EngineInterface, rec: Rec & { seen: Seen }, live: Live) => {
  let current: Awaited<ReturnType<typeof $.modkit.account>>
  try {
    current = await $.modkit.account()
  } catch (err) {
    noteHold($, 'the account signed in could not be read')
    throw err
  }
  const account = accountKey(current)
  if (!account) return noteHold($, 'no signed in account was found')
  const now = await $.clock.now()
  const before = { account: rec.seen.account, since: now, ...rec.gap }
  const gap = gapAfter(before, account, now)
  let isGivenUp = false
  let lostTyped: Try | null = null
  const noted = await update($, cur => {
    isGivenUp = false
    lostTyped = null
    if (cur?.seen?.entry !== rec.seen.entry) return undefined
    const typed = typedNow(cur.typed, account, now)
    if (cur.typed?.outcome === 'opened') lostTyped = typed
    if (account !== before.account) return { ...cur, gap, byName: null, opened: null, typed }
    if (cur.byName && cur.byName.outcome !== 'opened') return { ...cur, gap, typed }
    const lost = lostSoon(cur.opened, account, now)
    isGivenUp = !!lost && isLastTry(lost)
    return { ...cur, gap, typed, opened: null, byName: lost && { ...lost, isSaid: isGivenUp } }
  })
  if (lostTyped) sayTypedFailed($, lostTyped, 'the connection was lost soon after it opened')
  const tried = noted?.byName
  if (tried && isGivenUp) notConnected($, `the connection was lost soon after the last of ${triesOf(tried)} tries`)
  if (tried && (await isOverdue($, tried, now))) return noteResult($, tried, 'failed', 'no connection opened')
  const name = plainName(rec, live)
  const typed = noted?.typed
  const isTypedOnItsWay = typed?.outcome === 'asked' || typed?.outcome === 'connected'
  if (typed && isTypedOnItsWay && now - typed.at >= waitFor[typed.outcome]) return noteTyped($, typed, { outcome: 'failed', why: 'no connection opened' })
  if (!name) return noteHold($, 'it has no name to connect under yet')
  if (!isSettled(gap, now)) return noteHold($, 'the connection was lost a moment ago')
  if (typed?.outcome === 'asked') return
  if (typed && isTypedOnItsWay) return noteHold($, typedWhy(typed))
  if (live.isWaiting) return noteHold($, 'a dialog is open')
  const isWaitingBehindATurn = tried?.outcome === 'asked' && now - tried.at >= ANSWER_MS
  if (tried && !mayTry(tried, now) && !isWaitingBehindATurn) return noteHold($, byNameWhy(tried))
  if ((await turnState($)) !== 'over') return connectMidTurn($, rec, account)
  if (tried && isWaitingBehindATurn) return noteHold($, byNameWhy(tried))
  const mine: Try = { account, outcome: 'asked', at: now, count: triesOf(tried) + 1 }
  let isMine = false
  await update($, cur => {
    isMine = cur?.seen?.entry === rec.seen.entry && mayTry(cur?.byName, now) && triesOf(cur?.byName) === triesOf(tried)
    return cur && isMine ? { ...cur, byName: mine } : undefined
  })
  if (!isMine) return
  noteHold($, byNameWhy(mine))
  let why: string | undefined
  try {
    why = (await $.command.run({ command: 'remote-control', args: name })).text
  } catch (err) {
    why = errText(err)
  }
  await noteResult($, mine, why === undefined ? 'connected' : 'failed', why ?? '')
}

const askedSinceTyping = ({ byName, typed }: Rec): Rec['byName'] => {
  const typedAt = lastTypedAt(typed)
  if (!byName || typedAt === null) return byName
  const since = byName.outcome === 'failed' ? (byName.askedAt ?? byName.at) : byName.at
  return since >= typedAt ? byName : null
}

const noteConnected = async ($: EngineInterface, entry: string) => {
  const now = await $.clock.now()
  await update($, was => {
    const isNewlyOpen = !!was?.typed && (was.typed.outcome !== 'opened' || was.typed.entry !== entry)
    const byName = was && askedSinceTyping(was)
    const typedAt = lastTypedAt(was?.typed) === null ? null : now
    const isByName = byName?.outcome === 'connected' || (byName?.outcome === 'asked' && typedAt === null)
    const cur: Rec | null =
      was?.typed && isNewlyOpen ? { ...was, byName, typed: isByName ? null : { ...was.typed, outcome: 'opened', at: now, entry, why: undefined, typedAt } } : was
    if (cur?.byName && cur.seen?.entry === entry) return { ...cur, gap: null, byName: null, opened: openedAfter(cur.byName, now) }
    if (cur?.gap) return { ...cur, gap: null }
    return cur && isNewlyOpen ? cur : undefined
  })
}

const forgetByHand = async ($: EngineInterface, olderThanMs: number) => {
  const now = await $.clock.now()
  await update($, cur => (cur?.offByHandAt && now - cur.offByHandAt >= olderThanMs ? { ...cur, offByHandAt: null } : undefined))
}

const nameToConnect = async ($: EngineInterface): Promise<string> => {
  try {
    const [{ rec }, live] = await Promise.all([read($), readLive($)])
    return rec && live && !live.entry ? plainName(rec, live) : ''
  } catch (err) {
    debug($, `could not read this session's name for /remote-control, so it runs as typed (${errText(err)})`)
    return ''
  }
}

let opening: string | null = null
const look = async ($: EngineInterface) => {
  const here = (await read($)).rec ?? (await update($, cur => cur ?? undefined))
  if (here?.isInteractive !== true) return
  const live = await readLive($)
  if (!hasSeen(here)) {
    await noteLabel($, here, live)
    return noteAccount($, here)
  }
  if (live?.entry && here.offByHandAt) await forgetByHand($, LOOK_MS)
  if (await confirm($, here, live)) return
  const noted = await noteName($, here, live)
  const rec = noted && (await noteLabel($, noted, live))
  if (!hasSeen(rec)) return
  if (live?.entry) await noteConnected($, live.entry)
  if (live?.entry) noteHold($, CONNECTED)
  if (!live?.entry || live.entry === rec.seen.entry) {
    opening = null
    if (live?.entry || !rec.seen.entry) return
    if (!live) return noteHold($, 'its session record could not be read')
    if (rec.offByHandAt) return noteHold($, 'it was disconnected by hand')
    return connectByName($, rec, live)
  }
  if (opening !== live.entry) {
    opening = live.entry
    if (rec.byName) await noteOpened($)
    return
  }
  const account = accountKey(await $.modkit.account())
  if (account) await take($, rec, live, { entry: live.entry, account })
}

const takeForMessage = async ($: EngineInterface) => {
  try {
    const { rec } = await read($)
    if (!hasSeen(rec)) return
    const live = await readLive($)
    if (!live?.entry || live.entry === rec.seen.entry) return
    await noteConnected($, live.entry)
    const { rec: noted } = await read($)
    const account = accountKey(await $.modkit.account())
    if (account && hasSeen(noted)) await take($, noted, live, { entry: live.entry, account }, true)
  } catch (err) {
    debug($, `could not check for a new Remote Control entry before this message (${errText(err)})`)
  }
}

let toldNoEntry = false
const nameAtSwitch = async ($: EngineInterface): Promise<boolean> => {
  const [{ rec }, current] = await Promise.all([read($), $.modkit.account()])
  const account = accountKey(current)
  if (!account) return false
  if (!hasSeen(rec) || rec.seen.account === account) return true
  const live = await readLive($)
  if (live && (live.entry || rec.seen.entry)) return true
  if (!toldNoEntry) {
    toldNoEntry = true
    $.ui.log(`${WHO} could not see this session's Remote Control entry, so it cannot check the name there. If the new account's list shows "Chat on" and the computer's name, that is the title Claude Code gives a session from another account, and /rename does not change it there.`)
  }
  return take($, rec, live, { entry: rec.seen.entry, account })
}

const switched = async ($: EngineInterface): Promise<void> => {
  let isDone = false
  try {
    isDone = await nameAtSwitch($)
  } finally {
    if (!isDone) $.clock.after(LOOK_MS, () => quietly($, 'switch', () => switched($)))
  }
}

let looking: { cancel: () => void } | undefined
const failedInARow = { look: 0, switch: 0 }
let toldNoLook = false
const quietly = ($: EngineInterface, check: keyof typeof failedInARow, work: () => Promise<unknown>) =>
  void work().then(
    () => {
      failedInARow[check] = 0
    },
    err => {
      failedInARow[check] += 1
      if (failedInARow[check] < 2 || toldNoLook) return
      toldNoLook = true
      $.ui.log(`${WHO} could not check whether this session needs its name set again (${errText(err)}). It keeps checking. /rename sets the name on this Mac, and in the list of the account this session belongs to.`)
    },
  )

let toldNoReader = false
const dansWords = async ($: EngineInterface, origin: { readonly kind?: string } | undefined): Promise<boolean> => {
  try {
    return await $.modkit.isDans({ origin })
  } catch (err) {
    if (!toldNoReader) {
      toldNoReader = true
      $.ui.log(`Auto session name could not ask mod-kit whether your message was your own words (${errText(err)}), so it read it as not yours. A new session loads mod-kit again.`)
    }
    return false
  }
}

export const register: Register = on => {
  on('session.start', async ($, e, next) => {
    toldBackground = false
    turn.forget()
    turnSeenAt = null
    await loads($)
    const result = await next(e)
    const [id, now] = await Promise.all([$.session.id(), $.clock.now()])
    const rec = await update($, cur => (cur ? { ...cur, isInteractive: e.isInteractive } : fresh(id, now, e.isInteractive)))
    if (rec?.isInteractive === true && rec.outcome === 'waiting') {
      const left = Math.max(0, rec.startedAt + WAIT_MS - now)
      $.clock.after(left, () => {
        void inBackground($, () => update($, cur => (cur && !cur.isDue ? { ...cur, isDue: true } : undefined)).then(() => attempt($)))
      })
    }
    looking?.cancel()
    looking = undefined
    if (rec?.isInteractive === true) {
      quietly($, 'look', () => look($))
      looking = $.clock.every(LOOK_MS, () => quietly($, 'look', () => look($)))
    }
    return result
  })

  on('session.end', async ($, e, next) => {
    if (e.reason !== 'clear' && e.reason !== 'resume') {
      looking?.cancel()
      looking = undefined
    }
    return next(e)
  })

  on('modkit.login', async ($, e, next) => {
    if (accountKey(e.account)) $.clock.after(SWITCH_MS, () => quietly($, 'switch', () => switched($)))
    return next(e)
  })

  on('classic.SessionStart', async ($, e, next) => {
    const result = await next(e)
    const title = (e.session_title ?? '').trim()
    if (title) {
      const [id, now] = await Promise.all([$.session.id(), $.clock.now()])
      await update($, cur => (cur ? { ...cur, knownTitle: withoutReplaced(cur, title) } : fresh(id, now, null, title)))
    }
    return result
  })

  on('classic.UserPromptSubmit', async ($, e, next) => {
    const result = await next(e)
    if (e.source === 'sdk') return result
    const shown = (e.session_title ?? '').trim()
    await takeForMessage($)
    let apply: string | null = null
    await update($, cur => {
      apply = null
      if (!cur) return undefined
      const title = withoutReplaced(cur, shown)
      const n: Rec = { ...cur, knownTitle: title || (cur.outcome === 'waiting' ? '' : cur.knownTitle) }
      if (cur.pendingTitle) {
        n.pendingTitle = null
        n.replaces = null
        if (!title) apply = cur.pendingTitle
        if (apply) n.knownTitle = apply
        if (cur.outcome === 'waiting') n.outcome = !title || title === cur.pendingTitle ? 'named' : 'left'
      } else if (title && cur.outcome === 'waiting' && cur.claim === null) {
        n.outcome = 'left'
      }
      return n
    })
    if (apply) {
      $.ui.log(`${MOD}: named by sessionTitle on this message`, { to: 'debug' })
      return { ...result, sessionTitle: apply }
    }
    return result
  })

  on('prompt.submit', async ($, e, next) => {
    const isDans = await dansWords($, e.origin)
    if (isDans && !isFromPhone(e.origin)) await noteSent($)
    const stopped = isDans && isTyping() ? stopsMessage($, e.text) : null
    if (stopped) return { drop: stopped }
    const result = await next(e)
    if (result.drop !== undefined || !isDans) return result
    const hasImages = (e.attachments ?? []).some(a => a.type === 'image')
    try {
      await update($, cur => {
        if (!cur) return undefined
        const before = cur.dans ?? NO_DANS
        const after = withDans(before, result.text, hasImages)
        return after === before ? undefined : { ...cur, dans: { words: [...after.words], imageTurns: after.imageTurns } }
      })
    } catch (err) {
      $.ui.log(`${WHO} couldn't note your message for naming this session: ${errText(err)}. It names the session from a later message of yours.`)
    }
    return result
  })

  on('command.run', async ($, e, next) => {
    const isDans = await dansWords($, e.origin)
    if (isDans && !isFromPhone(e.origin)) await noteSent($, e.command)
    const stopped = isDans && isTyping() ? stopsCommand($, e.command, e.args) : null
    if (stopped) return { text: stopped }
    if (e.command !== 'remote-control') await untilTyped()
    const result = await next(e)
    const args = e.args.trim()
    if (!args || e.command === 'rename' || !isDans) return result
    try {
      await update($, cur => {
        if (!cur) return undefined
        const before = cur.dans ?? NO_DANS
        const after = withDans(before, `/${e.command} ${args}`, false)
        return after === before ? undefined : { ...cur, dans: { words: [...after.words], imageTurns: after.imageTurns } }
      })
    } catch (err) {
      $.ui.log(`${WHO} couldn't note your /${e.command} for naming this session: ${errText(err)}. It names the session from a later message of yours.`)
    }
    return result
  })

  on('command.run', { command: 'rename' }, async ($, e, next) => {
    let took = false
    try {
      const result = await next(e)
      took = renameOutcome((result as { text?: string }).text) !== 'refused'
      return result
    } finally {
      const origin = e.origin as { kind: string; name?: string } | undefined
      if (took && !(origin?.kind === 'plugin' && origin.name === MOD)) {
        try {
          const typed = (e.args ?? '').trim()
          await update($, cur => (cur ? { ...cur, isRenamedByHand: true, knownTitle: typed, pendingTitle: null, replaces: null, outcome: cur.outcome === 'waiting' ? 'left' : cur.outcome } : undefined))
        } catch (err) {
          $.ui.log(`${MOD}: could not record Dan's /rename (${errText(err)})`, { to: 'debug' })
        }
      }
    }
  })

  on('command.run', { command: 'remote-control' }, async ($, e, next) => {
    try {
      await forgetByHand($, 0)
    } catch (err) {
      $.ui.log(`${WHO} couldn't note that you turned Remote Control back on (${errText(err)}), so it may not connect this session again if that connection is lost.`)
    }
    const name = e.args.trim() ? '' : await nameToConnect($)
    return next(name ? { ...e, args: name } : e)
  })

  on('session.append', { door: 'command' }, async ($, e, next) => {
    const result = await next(e)
    if (!isDisconnectByHand(e)) return result
    try {
      const now = await $.clock.now()
      await update($, cur => (cur ? { ...cur, offByHandAt: now, gap: null, byName: null, opened: null, typed: null } : undefined))
    } catch (err) {
      $.ui.log(`${WHO} couldn't note that you disconnected this session from the Claude app (${errText(err)}), so it may connect it again.`)
    }
    return result
  })

  on('prompt.edit', async ($, e, next) => {
    noteEdit(e)
    return next(e)
  })

  on('prompt.change', async ($, e, next) => {
    await noteChange($, e)
    return next(e)
  })

  on('ui.render', { component: 'PromptHint' }, async ($, e, next) => {
    if (e.surface === 'terminal') noteHint('isShellMode' in e.props && e.props.isShellMode === true)
    return next(e)
  })

  on('ui.key' as 'ui.focus', { component: 'Prompt', action: COVERS_THE_PROMPT } as never, async ($, e, next) => {
    coverPrompt()
    return next(e)
  })

  on('ui.focus', { plugin: '*' }, async ($, e, next) => {
    noteSite(e.requestId, true)
    return next(e)
  })

  on('ui.render', { component: 'Pane', plugin: '*' } as { component: 'Pane' }, async ($, e, next) => {
    if (e.surface === 'terminal') noteDrawnSite(e.requestId, e.props.isFocused)
    return next(e)
  })

  on('ui.open', async ($, e, next) => {
    if (!e.focus) return next(e)
    await untilTyped()
    noteSite(e.id, true)
    let isPlaced = false
    try {
      const result = await next(e)
      isPlaced = 'value' in result && result.value?.isPlaced === true
      return result
    } finally {
      if (!isPlaced) noteSite(e.id, false)
    }
  })

  on('ui.close', async ($, e, next) => {
    const result = await next(e)
    noteSite(e.id, false)
    return result
  })

  on('tool.call', async ($, e, next) => {
    const agentId = 'agentId' in e && typeof e.agentId === 'string' ? e.agentId : ''
    const key = await callStarts(e.tool_use_id, e.tool, agentId ? { id: agentId, at: await $.clock.now() } : undefined)
    try {
      return await next(e)
    } finally {
      await callEnds(key)
    }
  }).catch(watchesOnly)

  on('tool.run' as 'tool.call', async ($, e, next) => {
    callRuns(e.tool_use_id)
    return next(e)
  }).catch(watchesOnly)

  on('turn.complete', async ($, e, next) => {
    if (e.agentId) {
      await noteAgentTurn(e.agentId)
      return next(e)
    }
    await turn.ended(turnStore($))
    try {
      return await next(e)
    } finally {
      $.clock.after(0, () => void inBackground($, () => attempt($)))
    }
  })

  on('turn.start', async ($, e, next) => {
    if (e.agentId) await noteAgentTurn(e.agentId)
    else {
      await noteTurnStart(e.turnId)
      await turn.started(turnStore($), e.turnId)
    }
    return next(e)
  })
}
