import type { EngineInterface, PromptFilled } from 'claude-code'
import { catchUp, dropLostCalls, hear, hearWhileDrawing, knownNow, mayStillAsk, thisCopy } from './known.ts'
import { liveOf } from './mod-kit/liverecord.ts'
import { errorText } from './mod-kit/skew.ts'
import { asideAfter, FIND_SCRIPT, holdsCommand, isDamaged, isLeft, losesImage, NOTHING_ASIDE, processOf, tabOf, TYPE_SCRIPT, withoutCommand, wordsAround, type Aside, type Box, type BoxChange, type Edit, type Left, type Tab } from './typing.ts'

const MOD = 'auto-session-name'
const WHO = 'Auto session name'
const FIND_MS = 5_000
const DRAIN_MS = 2_500
const APART_MS = 250
const TYPE_MS = 3_000
const SEEN_MS = 2_000
const HOLD_MS = 8_000
const START_BY_MS = HOLD_MS - TYPE_MS - SEEN_MS
const WATCH_MS = 10_000
const BACK_MS = 2_000
const STEP_MS = 100
const OSASCRIPT = '/usr/bin/osascript'
const EVENT_TIMED_OUT = '(-1712)'
const OWN_PROCESS = ['/bin/sh', '-c', '/bin/ps -o pid=,tty=,stat= -p $PPID']
const DIALOG_IN_THE_CALL = /^(AskUserQuestion|EnterPlanMode|ExitPlanMode|SetGoal|mcp__.*)$/

const errText = (err: unknown) => errorText(err, MOD)
function debug($: EngineInterface, line: string): void {
  $.ui.log(`${MOD}: ${line}`, { to: 'debug' })
}

type Hold = { wait: Promise<void>; open: () => void; isOpen: boolean }
let hold: Hold | null = null

function startHold($: EngineInterface): Hold {
  let done = () => {}
  const wait = new Promise<void>(resolve => (done = resolve))
  const held: Hold = {
    wait,
    isOpen: false,
    open: () => {
      held.isOpen = true
      if (hold === held) hold = null
      done()
    },
  }
  $.clock.after(HOLD_MS, held.open)
  hold = held
  return held
}

export async function untilTyped(): Promise<void> {
  while (hold) await hold.wait
}

let unnamed = 0

export const callStarts = async (id: string | undefined, tool: string, agent?: { id: string; at: number }): Promise<string> => {
  await untilTyped()
  const key = id || `unnamed ${thisCopy()} ${++unnamed}`
  await hear({ kind: 'asks', id: key, call: { isDialog: DIALOG_IN_THE_CALL.test(tool), isRunning: false, agentId: agent?.id ?? null, at: agent?.at ?? 0, heardBy: thisCopy() } })
  return key
}
export const callRuns = (id: string | undefined): void => {
  if (id) void hear({ kind: 'runs', id })
}
export const callEnds = (key: string): Promise<void> => hear({ kind: 'ends', id: key })

export const noteTurnStart = (id: string): Promise<void> => hear({ kind: 'turn', id, copy: thisCopy() })
export const noteAgentTurn = (id: string): Promise<void> => hear({ kind: 'agent', id, copy: thisCopy() })

export const COVERS_THE_PROMPT = ['history:search', 'app:toggleTranscript', 'chat:externalEditor']
export const coverPrompt = (): void => void hear({ kind: 'covered' })
export const noteSite = (site: string, hasKeys: boolean): void => void hear({ kind: 'keys', site, hasKeys })
export const noteDrawnSite = (site: string, hasKeys: boolean): void => hearWhileDrawing({ kind: 'keys', site, hasKeys })
export const keysGoElsewhere = (): string => {
  if (knownNow().isPromptCovered) return 'the history search, the transcript view or the external editor may be open'
  return knownNow().keyHolders.length ? 'a pane or the band above the prompt has the keyboard' : ''
}

const asideRef = { plugin: 'auto-session-name', key: 'aside' } as const
let noting: Promise<void> = Promise.resolve()

async function readAside($: EngineInterface): Promise<Aside> {
  await noting
  return (await $.state.get(asideRef)).value ?? NOTHING_ASIDE
}

async function writeAside($: EngineInterface, e: BoxChange): Promise<void> {
  try {
    const at = await $.clock.now()
    const was = (await $.state.get(asideRef)).value ?? NOTHING_ASIDE
    const after = asideAfter(was, { ...e, at })
    if (after !== was) await $.state.set(asideRef, after)
  } catch (err) {
    debug($, `could not note that a message was set aside or came back (${errText(err)})`)
  }
}

export function noteBox($: EngineInterface, e: BoxChange): Promise<void> {
  noting = noting.then(() => writeAside($, e))
  return noting
}

export function noteSent($: EngineInterface, command = ''): Promise<void> {
  if (watch && !watch.edit && !watch.more && command !== 'remote-control') watch.draft = ''
  return noteBox($, { kind: 'sent' })
}

let boxText: string | null = null
export async function noteChange($: EngineInterface, e: { text: string; origin: { kind: string } }): Promise<void> {
  const text = boxText
  boxText = e.text
  if (watch && e.origin.kind === 'history') watch.recalled = e.text
  if (watch) seeDraft(watch, e.text)
  if (watch && e.origin.kind === 'engine') seeReturned(watch, e.text)
  if (e.origin.kind === 'clear') await noteBox($, { kind: 'cleared', text })
  if (e.origin.kind === 'engine') await noteBox($, { kind: 'restored', text: e.text })
}

type Watch = { edit: Edit | null; isSeen: boolean; isDamaged: boolean; draft: string; isAside: boolean; more: string; isBack: boolean; recalled: string | null; putBack: Promise<string>; wake: () => void }
let watch: Watch | null = null
const isOver = (w: Watch) => w.isSeen || w.isDamaged
const isRecalled = (w: Watch) => w.recalled !== null && !w.edit
const seeDraft = (w: Watch, text: string): void => {
  if (w.edit && !w.isDamaged && text.includes(w.draft)) w.isBack = true
}
const seeReturned = (w: Watch, text: string): void => {
  if (!w.isAside || text !== w.draft) return
  w.isAside = false
  w.more = ''
}

export const isTyping = (): boolean => !!watch && !isOver(watch)

export const noteEdit = (edit: Edit): void => {
  boxText = edit.text.slice(0, edit.start) + edit.inputText + edit.text.slice(edit.end)
  void hear({ kind: 'edited' })
  if (!watch) return
  if (!edit.text && !watch.edit) watch.isAside = true
  if (holdsCommand(edit.inputText)) watch.edit = edit
  else if (watch.edit) seeDraft(watch, edit.text)
  else if (watch.isAside) watch.more = boxText
  else watch.draft = boxText
}

export const noteHint = (isShell: boolean): void => hearWhileDrawing({ kind: 'hint', isShell })

async function sleepUntil($: EngineInterface, ms: number, isDone: () => boolean | Promise<boolean>): Promise<boolean> {
  const until = (await $.clock.now()) + ms
  while (!(await isDone())) {
    if ((await $.clock.now()) >= until) return false
    await $.clock.sleep(STEP_MS)
  }
  return true
}

async function fill($: EngineInterface, box: Box): Promise<void> {
  const r = await $.prompt.fill({ text: box.text, cursor: box.cursor })
  if (!r.isFilled) throw new Error(`the prompt box was not free: ${r.refusal}`)
}

async function putBefore($: EngineInterface, words: Box, box: Box, cursor: number): Promise<void> {
  await fill($, { text: words.text + box.text, cursor })
  if (losesImage(words.text, box.text)) $.ui.log(`${WHO} put your words back in the prompt box, but the image that was with them is gone. Add it again before you send them.`)
}

async function putWordsBack($: EngineInterface, was: Watch, text: string): Promise<string> {
  try {
    await $.clock.sleep(STEP_MS)
    const isBack = await sleepUntil($, BACK_MS, async () => holdsCommand((await $.prompt.read()).text))
    const box = await $.prompt.read()
    const words = withoutCommand(isBack ? box.text : text, was.edit)
    await (isBack ? fill($, words) : putBefore($, words, box, words.cursor))
    return words.text
  } catch (err) {
    $.ui.log(`${WHO} kept your words from being sent with /remote-control in them, but could not put them back in the prompt box (${errText(err)}). They were: ${withoutCommand(text, was.edit).text}`)
    return ''
  } finally {
    if (watch === was) watch = null
  }
}

function stop($: EngineInterface, was: Watch, text: string): void {
  was.isDamaged = true
  was.wake()
  was.putBack = putWordsBack($, was, text)
}

const STOPPED = `${WHO} was reconnecting this session as you typed`

export function stopsMessage($: EngineInterface, text: string): string | null {
  const was = watch
  if (!was || isOver(was) || !isDamaged(text)) return null
  stop($, was, text)
  return `${STOPPED}, so this message was not sent. Your words go back in the prompt box.`
}

export function stopsCommand($: EngineInterface, command: string, args: string): string | null {
  const was = watch
  if (!was || isOver(was)) return null
  const isOurs = command === 'remote-control'
  if (isOurs && !args.trim()) {
    was.isSeen = true
    was.wake()
    return null
  }
  const text = `/${command} ${args}`.trim()
  if (!isOurs && !holdsCommand(text)) return null
  stop($, was, text)
  return `${STOPPED}, so /${command} did not run. Your words go back in the prompt box.`
}

async function run($: EngineInterface, argv: string[], timeoutMs: number): Promise<{ said: string } | (Left & { hasNotRun: boolean })> {
  try {
    const r = await $.process.run(argv, { timeoutMs })
    if (r.exitCode === 0) return { said: r.stdout }
    return { left: `${argv[0]} failed: ${r.stderr.trim() || `exit ${r.exitCode}`}`, hasNotRun: r.exitCode > 0 && !r.stderr.includes(EVENT_TIMED_OUT) }
  } catch (err) {
    const why = errText(err)
    return { left: `${argv[0]} could not run: ${why}`, hasNotRun: /no such file/i.test(why) }
  }
}

export async function findTab($: EngineInterface): Promise<Tab | Left> {
  if ((await $.env.get('TERM_PROGRAM')) !== 'Apple_Terminal') return { left: 'it is not in a Terminal window' }
  const editor = (await $.config.list()).find(row => row.key === 'editor')?.value
  if (editor === 'vim') return { left: 'its prompt box takes vim keys' }
  const own = await run($, OWN_PROCESS, FIND_MS)
  if (isLeft(own)) return own
  const process = processOf(own.said)
  if (!process?.tty) return { left: 'its process has no Terminal screen' }
  if (!process.isInFront) return { left: 'its process is not in front on its screen' }
  const [home, id] = await Promise.all([$.env.get('HOME'), $.session.id()])
  const record = await $.fs.read(`${home}/.claude/sessions/${process.pid}.json`).catch((err: unknown) => ({ left: `its session record could not be read (${errText(err)})` }))
  if (typeof record !== 'string') return record
  if (!liveOf(record, id)) return { left: 'the process on that screen is not this session' }
  const found = await run($, [OSASCRIPT, '-e', FIND_SCRIPT, process.tty], FIND_MS)
  return isLeft(found) ? found : tabOf(found.said, process.tty)
}

export type Typed = { outcome: 'connected' } | { outcome: 'failed'; why: string; isUntyped?: true } | { outcome: 'not typed'; why: string }
const notTyped = (why: string): Typed => ({ outcome: 'not typed', why })
const DIALOG = 'a dialog is open'
const STILL_ASKS = 'a call may still ask a question'

function readBox($: EngineInterface): Promise<PromptFilled> {
  return $.prompt.fill({ text: '', mode: 'insert' })
}

async function draftToType($: EngineInterface): Promise<Box | Left> {
  if (!(await readBox($)).isFilled) return { left: DIALOG }
  await $.clock.sleep(APART_MS)
  const box = await readBox($)
  if (!box.isFilled) return { left: DIALOG }
  if (box.text && knownNow().isShellMode) return { left: 'a ! command is half typed, which would not come back by itself' }
  if (box.text && (await readAside($)).isHeld) return { left: 'one message may be set aside already and another is half typed' }
  return { text: box.text, cursor: box.cursor }
}

async function whyUnknown($: EngineInterface, running: string): Promise<string> {
  if (!(await catchUp($))) return 'what is running could not be read'
  if (knownNow().turn !== running) return 'this turn was already running when this mod loaded, so its calls are not known'
  return knownNow().copy === thisCopy() ? '' : 'a newer copy of this mod has taken over'
}

export async function typeInTab($: EngineInterface, tab: Tab, running: string, whyNot: () => Promise<string>): Promise<Typed> {
  let held: Hold | null = null
  let isTyped = false
  try {
    const unknown = await whyUnknown($, running)
    if (unknown) return notTyped(unknown)
    await dropLostCalls($)
    const isDrained = await sleepUntil($, DRAIN_MS, async () => (await catchUp($)) && !mayStillAsk(knownNow()))
    if (!isDrained) return notTyped((await whyUnknown($, running)) || STILL_ASKS)
    if (hold || watch) return notTyped('it is already typing')
    const since = await $.clock.now()
    held = startHold($)
    const draft = await draftToType($)
    if (isLeft(draft)) return notTyped(draft.left)
    const why = (await whyUnknown($, running)) || (await whyNot())
    if (why) return notTyped(why)
    const isLate = (await $.clock.now()) - since > START_BY_MS
    if (isLate || held.isOpen) return notTyped('the checks took too long')
    if (mayStillAsk(knownNow())) return notTyped(STILL_ASKS)
    if (keysGoElsewhere()) return notTyped(keysGoElsewhere())
    isTyped = true
    return await press($, tab, draft, held.open)
  } catch (err) {
    if (isTyped) throw err
    return notTyped(errText(err))
  } finally {
    if (!isTyped) held?.open()
  }
}

async function press($: EngineInterface, tab: Tab, draft: Box, openHold: () => void): Promise<Typed> {
  let wake = () => {}
  const woken = new Promise<void>(resolve => (wake = resolve)).then(openHold)
  const mine: Watch = { edit: null, isSeen: false, isDamaged: false, draft: draft.text, isAside: false, more: '', isBack: false, recalled: null, putBack: Promise.resolve(''), wake }
  watch = mine
  const said = await run($, [OSASCRIPT, '-e', TYPE_SCRIPT, tab.tty, tab.window, tab.index, draft.text ? 'draft' : knownNow().isShellMode ? 'backspace' : 'empty'], TYPE_MS)
  const answer = isLeft(said) ? said.left : said.said.trim()
  if (answer === 'moved' || answer === 'closed') {
    watch = null
    openHold()
    return { outcome: 'failed', why: answer === 'moved' ? 'another tab took its place' : 'Terminal was closed', isUntyped: true }
  }
  if (isLeft(said) && said.hasNotRun && !isOver(mine)) {
    watch = null
    openHold()
    return { outcome: 'failed', why: answer, isUntyped: true }
  }
  if (!isOver(mine)) await Promise.race([woken, $.clock.sleep(SEEN_MS)])
  void afterwards($, mine, draft)
  if (mine.isSeen) return { outcome: 'connected' }
  if (mine.isDamaged) return { outcome: 'failed', why: 'words were typed in the same instant' }
  return { outcome: 'failed', why: answer === 'typed' ? 'the typed command did not run' : answer }
}

async function clearCommand($: EngineInterface, was: Watch): Promise<void> {
  const box = await $.prompt.read()
  if (was.edit && holdsCommand(box.text)) await fill($, withoutCommand(box.text, was.edit))
}

async function returnCursor($: EngineInterface, draft: Box): Promise<void> {
  const box = await $.prompt.read()
  const isUntouched = box.text === draft.text && box.cursor === box.text.length
  if (isUntouched && box.cursor !== draft.cursor) await $.prompt.fill({ text: '', mode: 'insert', cursor: draft.cursor })
}

async function checkDraft($: EngineInterface, was: Watch, draft: Box): Promise<void> {
  const words = await was.putBack
  const holds = (text: string) => (was.isAside ? text.replace(words, () => '') : text).includes(was.draft)
  const isThere = async () => !was.draft || was.isBack || holds((await $.prompt.read()).text)
  if (await sleepUntil($, BACK_MS, isThere)) return await returnCursor($, draft)
  await noteBox($, { kind: 'cleared', text: was.draft })
  $.ui.log(`${WHO} set your half typed message aside to reconnect this session, and it has not come back by itself. Press Ctrl+S in the empty prompt box to bring it back.`)
}

async function returnStrayWords($: EngineInterface, was: Watch): Promise<void> {
  await $.clock.sleep(STEP_MS)
  const words = was.edit && wordsAround(was.edit)
  if (!words?.text) return
  const box = await $.prompt.read()
  await putBefore($, words, box, words.text.length + box.cursor)
}

async function takeOutRecalled($: EngineInterface, was: Watch, draft: Box): Promise<void> {
  const now = was.more || was.draft
  const words = now === draft.text ? draft : { text: now, cursor: now.length }
  const box = await $.prompt.read()
  const isOut = box.text === was.recalled && (await $.prompt.fill({ text: words.text, cursor: words.cursor })).isFilled
  const again = losesImage(words.text, was.recalled ?? '') ? ', but the image that was with your words is gone: add it again before you send them' : ''
  const replaced = words.text ? ` It took the place of these words of yours: ${words.text}` : ''
  $.ui.log(`${WHO} typed into your history search while reconnecting this session, which brought up an old message. Nothing was sent.${isOut ? ` The prompt box is back as it was${again}.` : replaced}`)
}

async function afterwards($: EngineInterface, was: Watch, draft: Box): Promise<void> {
  try {
    if (!isOver(was)) {
      await clearCommand($, was)
      await sleepUntil($, WATCH_MS, () => isOver(was) || isRecalled(was))
      if (isRecalled(was)) {
        await takeOutRecalled($, was, draft)
        return was.more ? await checkDraft($, was, draft) : undefined
      }
      if (!isOver(was)) await clearCommand($, was)
    }
    if (draft.text) await checkDraft($, was, draft)
    else if (was.isSeen) await returnStrayWords($, was)
  } catch (err) {
    debug($, `could not check the prompt box after typing (${errText(err)})`)
  } finally {
    if (watch === was && !was.isDamaged) watch = null
  }
}
