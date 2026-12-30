import type { EngineInterface } from 'claude-code'
import { liveOf } from './mod-kit/liverecord.ts'
import { errorText } from './mod-kit/skew.ts'
import { asideAfter, FIND_SCRIPT, holdsCommand, isDamaged, isLeft, NOTHING_ASIDE, processOf, tabOf, TYPE_SCRIPT, withoutCommand, wordsAround, type Aside, type Box, type Edit, type Left, type Tab } from './typing.ts'

const MOD = 'auto-session-name'
const WHO = 'Auto session name'
const FIND_MS = 5_000
const DRAIN_MS = 2_500
const APART_MS = 250
const TYPE_MS = 3_000
const SEEN_MS = 2_000
const HOLD_MS = 8_000
const ASK_MS = 2_000
const WATCH_MS = 10_000
const BACK_MS = 2_000
const STEP_MS = 100
const OSASCRIPT = '/usr/bin/osascript'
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
  hold = held
  $.clock.after(HOLD_MS, held.open)
  return held
}

type Call = { isDialog: boolean; checkedAt: number | null }
const calls = new Map<string, Call>()
let unnamed = 0

export const callStarts = async (id: string | undefined, tool: string): Promise<string> => {
  await hold?.wait
  const key = id || `unnamed ${++unnamed}`
  calls.set(key, { isDialog: DIALOG_IN_THE_CALL.test(tool), checkedAt: null })
  return key
}
export const callChecked = (id: string | undefined, now: number): void => {
  const call = id && calls.get(id)
  if (call) call.checkedAt = now
}
export const callEnds = (key: string): void => void calls.delete(key)
const mayStillAsk = (now: number): boolean => [...calls.values()].some(c => c.isDialog || c.checkedAt === null || now - c.checkedAt < ASK_MS)

const asideRef = { plugin: 'auto-session-name', key: 'aside' } as const
let noting: Promise<void> = Promise.resolve()

async function readAside($: EngineInterface): Promise<Aside> {
  await noting
  return (await $.state.get(asideRef)).value ?? NOTHING_ASIDE
}

async function writeAside($: EngineInterface, change: (before: Aside) => Aside): Promise<void> {
  try {
    const before = (await $.state.get(asideRef)).value ?? NOTHING_ASIDE
    const after = change(before)
    if (after !== before) await $.state.set(asideRef, after)
  } catch (err) {
    debug($, `could not note that a message was set aside or came back (${errText(err)})`)
  }
}

export async function noteBox($: EngineInterface, e: { kind: 'cleared' | 'restored' | 'sent'; text?: string }): Promise<void> {
  const at = await $.clock.now()
  noting = noting.then(() => writeAside($, before => asideAfter(before, { ...e, at })))
  await noting
}

type Watch = { edit: Edit | null; isSeen: boolean; isDamaged: boolean; wake: () => void }
let watch: Watch | null = null
const isOver = (w: Watch) => w.isSeen || w.isDamaged

export const isTyping = (): boolean => !!watch && !isOver(watch)

export const noteEdit = (edit: Edit): void => {
  if (watch && holdsCommand(edit.inputText)) watch.edit = edit
}

let isShellMode = false
export const noteShellMode = (isShell: boolean): void => void (isShellMode = isShell)

async function sleepUntil($: EngineInterface, ms: number, isDone: () => boolean | Promise<boolean>): Promise<boolean> {
  for (let waited = 0; waited < ms; waited += STEP_MS) {
    if (await isDone()) return true
    await $.clock.sleep(STEP_MS)
  }
  return isDone()
}

async function fill($: EngineInterface, box: Box): Promise<void> {
  const r = await $.prompt.fill({ text: box.text, cursor: box.cursor })
  if (!r.isFilled) throw new Error(`the prompt box was not free: ${r.refusal}`)
}

async function putWordsBack($: EngineInterface, was: Watch, text: string): Promise<void> {
  try {
    await $.clock.sleep(STEP_MS)
    const isBack = await sleepUntil($, BACK_MS, async () => holdsCommand((await $.prompt.read()).text))
    const box = await $.prompt.read()
    if (isBack) return await fill($, withoutCommand(box.text, was.edit))
    const words = withoutCommand(text, was.edit)
    await fill($, { text: words.text + box.text, cursor: words.cursor })
  } catch (err) {
    $.ui.log(`${WHO} kept your words from being sent with /remote-control in them, but could not put them back in the prompt box (${errText(err)}). They were: ${withoutCommand(text, was.edit).text}`)
  } finally {
    if (watch === was) watch = null
  }
}

function stop($: EngineInterface, was: Watch, text: string): void {
  was.isDamaged = true
  was.wake()
  void putWordsBack($, was, text)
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
  if (!isOurs && !holdsCommand(args)) return null
  stop($, was, `/${command} ${args}`)
  return `${STOPPED}, so /${command} did not run. Your words go back in the prompt box.`
}

async function run($: EngineInterface, argv: string[], timeoutMs: number): Promise<{ said: string } | Left> {
  try {
    const r = await $.process.run(argv, { timeoutMs })
    return r.exitCode === 0 ? { said: r.stdout } : { left: `${argv[0]} failed: ${r.stderr.trim() || `exit ${r.exitCode}`}` }
  } catch (err) {
    return { left: `${argv[0]} could not run: ${errText(err)}` }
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
  const record = await $.fs.read(`${home}/.claude/sessions/${process.pid}.json`).catch(() => '')
  if (!liveOf(record, id)) return { left: 'the process on that screen is not this session' }
  const found = await run($, [OSASCRIPT, '-e', FIND_SCRIPT, process.tty], FIND_MS)
  return isLeft(found) ? found : tabOf(found.said, process.tty)
}

export type Typed = { outcome: 'connected' } | { outcome: 'failed' | 'not typed'; why: string }
const notTyped = (why: string): Typed => ({ outcome: 'not typed', why })
const DIALOG = 'a dialog is open'

export async function typeInTab($: EngineInterface, tab: Tab, whyNot: () => Promise<string>): Promise<Typed> {
  if (hold || watch) return notTyped('it is already typing')
  const held = startHold($)
  try {
    const isQuiet = await sleepUntil($, DRAIN_MS, async () => !mayStillAsk(await $.clock.now()))
    if (!isQuiet) return notTyped('a call may still ask a question')
    const why = await whyNot()
    if (why) return notTyped(why)
    const aside = await readAside($)
    if (!(await $.prompt.fill({ text: '', mode: 'append' })).isFilled) return notTyped(DIALOG)
    await $.clock.sleep(APART_MS)
    const box = await $.prompt.fill({ text: '', mode: 'append' })
    if (!box.isFilled) return notTyped(DIALOG)
    if (box.text && isShellMode) return notTyped('a ! command is half typed, which would not come back by itself')
    if (box.text && aside.isHeld) return notTyped('one message is set aside already and another is half typed')
    if (held.isOpen) return notTyped('the checks took too long')
    return await press($, tab, { text: box.text, cursor: box.cursor })
  } finally {
    held.open()
  }
}

async function press($: EngineInterface, tab: Tab, draft: Box): Promise<Typed> {
  let wake = () => {}
  const woken = new Promise<void>(resolve => (wake = resolve))
  const mine: Watch = { edit: null, isSeen: false, isDamaged: false, wake }
  watch = mine
  const said = await run($, [OSASCRIPT, '-e', TYPE_SCRIPT, tab.tty, tab.window, tab.index, draft.text ? 'draft' : 'empty'], TYPE_MS)
  const answer = isLeft(said) ? said.left : said.said.trim()
  if (answer === 'moved' || answer === 'closed') {
    watch = null
    return { outcome: 'failed', why: answer === 'moved' ? 'another tab took its place' : 'Terminal was closed' }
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

async function checkDraft($: EngineInterface, draft: Box): Promise<void> {
  if (await sleepUntil($, BACK_MS, async () => (await $.prompt.read()).text.includes(draft.text))) return
  noting = noting.then(() => writeAside($, before => ({ ...before, isHeld: true })))
  $.ui.log(`${WHO} set your half typed message aside to reconnect this session, and it has not come back by itself. Press Ctrl+S in the empty prompt box to bring it back.`)
}

async function returnStrayWords($: EngineInterface, was: Watch): Promise<void> {
  await $.clock.sleep(STEP_MS)
  const words = was.edit && wordsAround(was.edit)
  if (!words?.text) return
  const box = await $.prompt.read()
  await fill($, { text: words.text + box.text, cursor: words.text.length + box.cursor })
}

async function afterwards($: EngineInterface, was: Watch, draft: Box): Promise<void> {
  try {
    if (!isOver(was)) {
      await clearCommand($, was)
      await sleepUntil($, WATCH_MS, () => isOver(was))
      if (!isOver(was)) await clearCommand($, was)
    }
    if (was.isDamaged) return
    if (draft.text) await checkDraft($, draft)
    else if (was.isSeen) await returnStrayWords($, was)
  } catch (err) {
    debug($, `could not check the prompt box after typing (${errText(err)})`)
  } finally {
    if (watch === was && !was.isDamaged) watch = null
  }
}
