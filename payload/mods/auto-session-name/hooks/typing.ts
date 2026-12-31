export const COMMAND = '/remote-control'
const SET_ASIDE = 19
const BACKSPACE = 127
const SENDING_MS = 2_000

export type Tab = { tty: string; window: string; index: string }
export type Left = { left: string }
export const isLeft = <T extends object>(r: T | Left): r is Left => 'left' in r

export const FIND_SCRIPT = `on run argv
  if application "Terminal" is not running then return "closed"
  set out to ""
  with timeout of 4 seconds
    tell application "Terminal"
      set ids to id of every window
      repeat with k in ids
        try
          set n to k as integer
          set names to tty of every tab of window id n
          repeat with i from 1 to count of names
            if item i of names is (item 1 of argv) then set out to out & "tab " & n & " " & i & linefeed
          end repeat
        on error
          set out to out & "unread" & linefeed
        end try
      end repeat
    end tell
  end timeout
  return out
end run`

export const TYPE_SCRIPT = `on run argv
  if application "Terminal" is not running then return "closed"
  with timeout of 2 seconds
    tell application "Terminal"
      set t to tab ((item 3 of argv) as integer) of window id ((item 2 of argv) as integer)
      if tty of t is not (item 1 of argv) then return "moved"
      if (item 4 of argv) is "draft" then
        do script (character id ${SET_ASIDE}) & "${COMMAND}" in t
      else if (item 4 of argv) is "backspace" then
        do script (character id ${BACKSPACE}) & "${COMMAND}" in t
      else
        do script "${COMMAND}" in t
      end if
    end tell
  end timeout
  return "typed"
end run`

export type Process = { pid: string; tty: string; isInFront: boolean }

export const processOf = (ps: string): Process | null => {
  const m = /^\s*(\d+)\s+(\S+)\s+(\S+)\s*$/.exec(ps)
  if (!m) return null
  const [, pid, tty, stat] = m as unknown as [string, string, string, string]
  return { pid, tty: /^ttys\d+$/.test(tty) ? `/dev/${tty}` : '', isInFront: stat.includes('+') }
}

export const tabOf = (found: string, tty: string): Tab | Left => {
  const lines = found.split('\n').map(l => l.trim())
  if (lines[0] === 'closed') return { left: 'Terminal is not open' }
  const tabs = lines.flatMap(l => {
    const m = /^tab (\d+) (\d+)$/.exec(l)
    return m ? [{ tty, window: m[1] as string, index: m[2] as string }] : []
  })
  if (tabs.length > 1) return { left: `${tabs.length} Terminal tabs show this session's screen` }
  const unread = lines.filter(l => l === 'unread').length
  return tabs[0] ?? { left: `no Terminal tab shows this session${unread ? ` (${unread} windows could not be read)` : ''}` }
}

export type Edit = { text: string; cursor: number; start: number; end: number; inputText: string }
export type Box = { text: string; cursor: number }

export const holdsCommand = (text: string): boolean => text.includes(COMMAND)

const imagesIn = (text: string): string[] => text.match(/\[Image #\d+\]/g) ?? []

export const losesImage = (words: string, held: string): boolean => imagesIn(words).some(image => !held.includes(image))

export const isDamaged = (text: string): boolean => holdsCommand(text) && text.trim() !== COMMAND

const strayOf = (edit: Edit): string => {
  const stray = edit.inputText.replace(COMMAND, '')
  return edit.text && !stray.trim() ? '' : stray
}

export const wordsAround = (edit: Edit): Box => {
  const stray = strayOf(edit)
  return { text: edit.text.slice(0, edit.cursor) + stray + edit.text.slice(edit.cursor), cursor: edit.cursor + stray.length }
}

export const withoutCommand = (text: string, edit: Edit | null): Box => {
  if (edit) {
    const words = wordsAround(edit)
    const damaged = edit.text.slice(0, edit.start) + edit.inputText + edit.text.slice(edit.end)
    if (text.startsWith(damaged)) return { text: words.text + text.slice(damaged.length), cursor: words.cursor }
  }
  const at = text.indexOf(COMMAND)
  return at < 0 ? { text, cursor: text.length } : { text: text.slice(0, at) + text.slice(at + COMMAND.length), cursor: at }
}

type Held = { isHeld: boolean; text: string | null }
export type Aside = Held & { clearedAt: number; before: Held }
const NOTHING_HELD: Held = { isHeld: false, text: null }
export const NOTHING_ASIDE: Aside = { ...NOTHING_HELD, clearedAt: 0, before: NOTHING_HELD }

export type BoxChange = { kind: 'cleared'; text: string | null } | { kind: 'restored'; text: string } | { kind: 'sent' }

export const asideAfter = (was: Aside, e: BoxChange & { at: number }): Aside => {
  if (e.kind === 'cleared') return { isHeld: true, text: e.text || null, clearedAt: e.at, before: { isHeld: was.isHeld, text: was.text } }
  if (e.kind === 'sent') return e.at - was.clearedAt < SENDING_MS ? { ...was, ...was.before } : was
  return was.isHeld && was.text === e.text ? { ...was, ...NOTHING_HELD } : was
}
