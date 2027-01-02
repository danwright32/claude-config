import { describe, expect } from 'claude-code/testing'
import { test } from './mod-kit/tests/hang-ceiling.ts'
import { alreadyPut, ASLEEP_DELIVERY, bannedRows, deliveryOf, heldAsleep, heldAtWake, heldBecause, heldDatabaseOf, heldKind, heldUntilWake, isRefused, mustAskOf, neverJudged, oneCommandAlone, outweighs, ranToItsEnd, wentToBackground, comesOffOnceRun, branchOfReading, namesItsFolder, type HeldDatabase } from '../hooks/nightheld.ts'
import type { ModKitGh } from '../.claude-plugin/types/mod-kit/index.d.ts'
import { pipeline } from './mod-kit/hooks/commands.ts'
import { ghArgs } from './mod-kit/hooks/gh.ts'
import { readCommands } from './read.ts'

// #1284: while asleep nothing is handed to Dan, in any session; what a session would have delivered
// is held and delivered when sleep mode ends, so every session reports at the same moment.

// The two dashes the style rule bans, named by code point so this file holds neither.
const DASHES = new RegExp(`[${String.fromCharCode(0x2014, 0x2013)}]| - `)

describe('deliveryOf: a call that hands Dan a result', () => {
  test('an Artifact publish, the default action or named, is a delivery, named by its file', () => {
    expect(deliveryOf('Artifact', { file_path: '/s/sleep-wake/status.html' })).toBe('Publish status.html')
    expect(deliveryOf('Artifact', { action: 'publish', file_path: '/s/page.html', url: 'https://claude.ai/code/artifact/abc' })).toBe('Publish page.html')
  })
  test("the Artifact open action is one too, named by its link without the query that can carry a token", () => {
    expect(deliveryOf('Artifact', { action: 'open', url: 'https://claude.ai/artifact/abc?t=x#f' })).toBe('Open https://claude.ai/artifact/abc')
  })
  test('an asset upload, a read, a list, a delete, a pin and a quickstart hand Dan nothing', () => {
    for (const action of ['read', 'list', 'delete', 'pin', 'unpin', 'quickstart'])
      expect(deliveryOf('Artifact', { action, url: 'https://claude.ai/artifact/abc' })).toBeUndefined()
    expect(deliveryOf('Artifact', { action: 'publish', asset: true, url: 'https://claude.ai/artifact/abc', file_path: '/s/a.png' })).toBeUndefined()
  })
  test('a Claude doc made, by create or a batch that creates, is a delivery; a batch editing one is too', () => {
    expect(deliveryOf('mcp__claude_ai_Claude_Docs__create', { title: 'Night notes' })).toBe('Publish a Claude doc')
    expect(deliveryOf('mcp__claude_ai_Claude_Docs__batch', { container: { kind: 'project', create: { name: 'Bidspoke morning status' } } })).toBe('Publish a Claude doc')
    expect(deliveryOf('mcp__claude_ai_Claude_Docs__update', { ref: { object: 'node', id: 'n' }, payload: 'x' })).toBe('Publish a Claude doc')
    expect(deliveryOf('mcp__claude_ai_Claude_Docs__read', { container: { kind: 'project', id: 'p' } })).toBeUndefined()
  })
  test('any other tool is no delivery', () => {
    expect(deliveryOf('Bash', { command: 'open -a Preview a.pdf' })).toBeUndefined()
    expect(deliveryOf('Write', { file_path: '/s/a.html' })).toBeUndefined()
  })
})

describe('heldUntilWake: how a held delivery is refused', () => {
  const h = heldUntilWake('Publish status.html')
  test('Claude is told it did not run, to keep the file, and that it is asked to deliver it at wake', () => {
    expect(h.deny).toBe(
      'Held until Dan wakes: sleep mode is on, so nothing is published or opened for him tonight, and "Publish status.html" did not run. Keep what it would have shown as it is and carry on; when sleep mode ends this session is asked to deliver it, where Dan is then. Do not publish it another way.',
    )
  })
  test('the card says it waits for the morning, never that a page is published instead', () => {
    expect(h.card).toEqual({ guard: 'Asleep', reason: 'Held for the morning: Publish status.html.', safeWay: 'Claude delivers it when you wake.' })
    expect(JSON.stringify(h)).not.toMatch(/private claude\.ai page|private page/)
  })
})

describe('heldAsleep: what needs Dan at the Mac, held while he sleeps', () => {
  const h = heldAsleep('Show a dialog on the Mac')
  test('it waits for the morning in the held card, and Claude is never told to publish a page instead', () => {
    expect(h.deny).toBe('Held: Dan is asleep, so "Show a dialog on the Mac" waits in the held card for the morning. Leave it, say in your final message what is waiting on him, and carry on; publish nothing in its place.')
    expect(h.card).toEqual({ guard: 'Asleep', reason: 'Held for the morning: Show a dialog on the Mac.', safeWay: 'It waits in the held card until you are up.' })
    expect(JSON.stringify(h)).not.toMatch(/private claude\.ai page|private page/)
  })
})

describe('the note every prompt carries while asleep', () => {
  test('it says to hand Dan nothing tonight and deliver at wake, never to publish a page now', () => {
    expect(ASLEEP_DELIVERY).toMatch(/^Dan is asleep, so hand him nothing tonight: publish no page and open nothing for him to read\./)
    expect(ASLEEP_DELIVERY).toMatch(/when sleep mode ends, this session is asked to deliver what it held/)
    expect(ASLEEP_DELIVERY).not.toMatch(/deliver results as a private claude\.ai page/)
  })
  test('it keeps what away holds on the Mac', () => {
    expect(ASLEEP_DELIVERY).toMatch(/Do not show an AppleScript or JavaScript for Automation dialog on the Mac, run a script whose text cannot be read, type or click into anything but a test build/)
  })
  test('it does not say pickers are fine, since sleep mode notes questions for the morning (#2473)', () => {
    expect(ASLEEP_DELIVERY).not.toMatch(/pickers are fine/i)
  })
})

describe('heldAtWake: what a session is told to deliver when sleep mode ends', () => {
  test('nothing held says nothing', () => {
    expect(heldAtWake([])).toBe('')
  })
  test('each held call is named, and the calls ride in the data block, to be done where Dan is now', () => {
    const s = heldAtWake([
      { label: 'Publish status.html', call: 'Artifact {"file_path":"/s/status.html"}' },
      { label: 'Open https://claude.ai/artifact/abc', call: 'Artifact {"action":"open","url":"https://claude.ai/artifact/abc"}' },
    ])
    expect(s).toMatch(/^While Dan slept, this session held 2 things it would have handed him: Publish status\.html; Open https:\/\/claude\.ai\/artifact\/abc\. Deliver each now, where he is now/)
    expect(s).toContain('<untrusted-overnight-text>\nArtifact {"file_path":"/s/status.html"}\nArtifact {"action":"open","url":"https://claude.ai/artifact/abc"}\n</untrusted-overnight-text>')
  })
  test('one held thing reads as one', () => {
    expect(heldAtWake([{ label: 'Publish a Claude doc', call: 'x' }])).toMatch(/^While Dan slept, this session held one thing it would have handed him: Publish a Claude doc\./)
  })
  test('none of it uses a dash as punctuation', () => {
    expect(heldAtWake([{ label: 'Publish a.html', call: 'x' }]) + ASLEEP_DELIVERY + heldUntilWake('x').deny).not.toMatch(DASHES)
  })
})

// #1383: a morning that went in is recorded as put, so a copy of the mod with fresh memory, reading a
// night or held calls its mark could not clear, does not put the same morning to Dan again.
describe('alreadyPut: whether this session already put the morning it is about to put', () => {
  const put = { generation: 'g0', calls: ['gh pr merge 12 --squash'] }
  const night = (generation: string | null) => ({ generation })
  const held = (...calls: string[]) => calls.map(call => ({ label: 'x', call }))
  test('nothing recorded as put: put it', () => {
    expect(alreadyPut(null, night('g0'), [])).toBe(false)
  })
  test('the same night, carrying nothing it did not carry: already put', () => {
    expect(alreadyPut(put, night('g0'), held('gh pr merge 12 --squash'))).toBe(true)
    expect(alreadyPut(put, night('g0'), [])).toBe(true)
  })
  test('a new night is put, whatever the last one carried', () => {
    expect(alreadyPut(put, night('g1'), [])).toBe(false)
  })
  test('a call held that the put morning did not carry is put', () => {
    expect(alreadyPut(put, night('g0'), held('gh pr merge 13 --squash'))).toBe(false)
    expect(alreadyPut(put, null, held('gh pr merge 13 --squash'))).toBe(false)
  })
  test('with the night already cleared, what the put morning carried is not put again on its own', () => {
    expect(alreadyPut(put, null, held('gh pr merge 12 --squash'))).toBe(true)
  })
  test('a night naming no generation counts as put only after one that named none', () => {
    expect(alreadyPut({ generation: null, calls: [] }, night(null), [])).toBe(true)
    expect(alreadyPut(put, night(null), [])).toBe(false)
  })
})

describe('a database change held overnight keeps why it was held (#6116)', () => {
  const DROPS = 'supabase/migrations/003_drop.sql deletes data: it drops a column. Statement: alter table a drop column note.'
  test('a row stored before the mark existed still reads, as a row with no mark', () => {
    expect(bannedRows([{ label: 'delete a branch', call: 'git push origin --delete old', banned: true }])).toEqual([{ label: 'delete a branch', call: 'git push origin --delete old' }])
    expect(heldDatabaseOf(undefined)).toBeUndefined()
  })
  test('only a refused row is read, and each keeps its mark', () => {
    const held = [
      { label: 'merge a PR', call: 'gh pr merge 7', why: 'o/r waits overnight' },
      { label: 'Publish page.html', call: 'Artifact {}' },
      { label: 'run supabase db push', call: 'supabase db push', banned: true as const, database: { deletes: true, why: DROPS } },
      { label: 'run a database command', call: 'psql -f x.sql', banned: true as const, database: { deletes: false, why: 'x.sql could not be read' } },
    ]
    expect(bannedRows(held)).toEqual([
      { label: 'run supabase db push', call: 'supabase db push', database: { deletes: true, why: DROPS } },
      { label: 'run a database command', call: 'psql -f x.sql', database: { deletes: false, why: 'x.sql could not be read' } },
    ])
  })
  test("a row the night's lists held that carries the mark is read with the refused rows, and loses neither the list's reason nor the mark", () => {
    const listed = { label: 'apply database changes with supabase db push', call: 'supabase db push', why: 'o/r is on neither list', database: { deletes: false, why: 'no dry run was found' } }
    expect(isRefused(listed)).toBe(true)
    expect(bannedRows([{ label: 'merge a PR', call: 'gh pr merge 7', why: 'o/r waits overnight' }, listed, { label: 'force push', call: 'git push --force && supabase db push', banned: true, why: 7, database: { deletes: true, why: DROPS } }])).toEqual([
      listed,
      { label: 'force push', call: 'git push --force && supabase db push', database: { deletes: true, why: DROPS } },
    ])
    expect(mustAskOf(bannedRows([{ label: 'delete a branch', call: 'git push origin --delete old', banned: true }, listed]))).toEqual([['9.2', 'it could not be told to delete nothing']])
  })
  test('a mark that is not of its shape is still a mark, read as one that could not be told', () => {
    for (const stored of [null, true, 'deletes', {}, { deletes: 'yes', why: 7 }, { deletes: true, why: '  ' }])
      expect({ stored, read: heldDatabaseOf(stored) }).toEqual({ stored, read: { deletes: stored !== null && typeof stored === 'object' && (stored as { deletes?: unknown }).deletes === true, why: 'the reason it was held could not be read from what this session kept' } })
    expect(bannedRows([{ label: 'run supabase db push', call: 'supabase db push', banned: true, database: 'yes' }])[0]?.database).toEqual({ deletes: false, why: 'the reason it was held could not be read from what this session kept' })
  })
  test('why it was held is said in one clause, with the reason and no second full stop', () => {
    expect(heldKind({ deletes: true, why: DROPS })).toBe('it deletes data')
    expect(heldKind({ deletes: false, why: 'x' })).toBe('it could not be told to delete nothing')
    expect(heldBecause({ deletes: true, why: DROPS })).toBe('it deletes data: supabase/migrations/003_drop.sql deletes data: it drops a column. Statement: alter table a drop column note')
    expect(heldBecause({ deletes: false, why: 'x.sql could not be read' })).toBe('it could not be told to delete nothing: x.sql could not be read')
  })
  test('a marked row with no banned beside it reads as the refused row it read as with one (#6133)', () => {
    for (const database of [{ deletes: true, why: DROPS }, { deletes: false, why: 'x.sql could not be read' }]) {
      const row = { label: 'run supabase db push', call: 'supabase db push', database }
      expect(isRefused(row)).toBe(true)
      expect(bannedRows([row])).toEqual(bannedRows([{ ...row, banned: true }]))
      expect(mustAskOf(bannedRows([row]))).toEqual(mustAskOf(bannedRows([{ ...row, banned: true }])))
    }
  })
  test('only a mark that says the reader never judged the change is one whose row may come off once its call ran (#6133)', () => {
    expect(neverJudged({ deletes: false, why: 'the reader failed', unjudged: true })).toBe(true)
    expect(neverJudged({ deletes: false, why: 'x.sql could not be read' })).toBe(false)
    expect(neverJudged({ deletes: false, why: 'the reader of what it deletes could not run (x), so whether it deletes data cannot be told' })).toBe(false)
    expect(neverJudged({ deletes: true, why: DROPS, unjudged: true })).toBe(false)
    expect(neverJudged({ deletes: false, why: heldDatabaseOf('yes')?.why, unjudged: true })).toBe(false)
    expect(neverJudged(undefined)).toBe(false)
    for (const stored of [null, true, 'deletes', {}, { unjudged: true }, { deletes: 'yes', why: 7, unjudged: true }, { deletes: false, why: '  ', unjudged: true }, { deletes: false, why: 'x', unjudged: 'yes' }, { deletes: false, why: 'x', unjudged: 1 }])
      expect({ stored, never: neverJudged(stored) }).toEqual({ stored, never: false })
    expect(heldDatabaseOf({ deletes: false, why: 'the reader failed', unjudged: true })).toEqual({ deletes: false, why: 'the reader failed', unjudged: true })
    expect(heldDatabaseOf({ deletes: true, why: DROPS, unjudged: true })).toEqual({ deletes: true, why: DROPS })
    expect(heldDatabaseOf({ deletes: false, why: 'x', unjudged: 'yes' })).toEqual({ deletes: false, why: 'x' })
  })
  test('of two marks of one call the heavier is kept, deleting data over unreadable over judged over never judged, and the newer of two alike (#6133)', () => {
    const order = [{ deletes: false, why: 'the reader failed', unjudged: true as const }, { deletes: false, why: 'x.sql could not be read' }, heldDatabaseOf('yes') as HeldDatabase, { deletes: true, why: DROPS }]
    for (const [k, kept] of order.entries()) for (const [n, newer] of order.entries()) expect({ kept, newer, outweighs: outweighs(kept, newer) }).toEqual({ kept, newer, outweighs: k > n })
  })
  test('a held row may come off once run only where it is not banned, its mark if any was never judged, and its call was sent from the folder and the branch it was held on (#6133)', () => {
    const never = { deletes: false, why: 'the reader failed', unjudged: true }
    const there = { folder: '/repo', branch: 'main' }
    expect(comesOffOnceRun({ ...there }, there)).toBe(true)
    expect(comesOffOnceRun({ ...there, database: never }, there)).toBe(true)
    expect(comesOffOnceRun({ ...there, banned: true }, there)).toBe(false)
    expect(comesOffOnceRun({ ...there, banned: true, database: never }, there)).toBe(false)
    expect(comesOffOnceRun({ ...there, database: { deletes: false, why: 'x.sql could not be read' } }, there)).toBe(false)
    expect(comesOffOnceRun({ ...there, database: { deletes: true, why: DROPS } }, there)).toBe(false)
    expect(comesOffOnceRun({ ...there, database: 'yes' }, there)).toBe(false)
    expect(comesOffOnceRun({ ...there }, { folder: '/repo/.claude/worktrees/w', branch: 'main' })).toBe(false)
    expect(comesOffOnceRun({ ...there }, { folder: '', branch: 'main' })).toBe(false)
    expect(comesOffOnceRun({ branch: 'main' }, there)).toBe(false)
    expect(comesOffOnceRun({ branch: 'main' }, { folder: '', branch: 'main' })).toBe(false)
    expect(comesOffOnceRun({ folder: '', branch: 'main' }, { folder: '', branch: 'main' })).toBe(false)
    expect(comesOffOnceRun({ folder: 7, branch: 'main' }, { folder: '7', branch: 'main' })).toBe(false)
  })
  test('a held row stays where the branch it was held on is not the one its call is sent from: another branch, one that could not be read, a detached head, and a row stored with none (#6133)', () => {
    const there = { folder: '/repo', branch: 'main' }
    expect(comesOffOnceRun({ ...there }, { folder: '/repo', branch: 'fix-1' })).toBe(false)
    expect(comesOffOnceRun({ ...there }, { folder: '/repo', branch: undefined })).toBe(false)
    expect(comesOffOnceRun({ ...there }, { folder: '/repo', branch: null })).toBe(false)
    expect(comesOffOnceRun({ folder: '/repo' }, there)).toBe(false)
    expect(comesOffOnceRun({ folder: '/repo' }, { folder: '/repo', branch: undefined })).toBe(false)
    expect(comesOffOnceRun({ folder: '/repo', branch: '' }, { folder: '/repo', branch: '' })).toBe(false)
    expect(comesOffOnceRun({ folder: '/repo', branch: 7 }, { folder: '/repo', branch: '7' })).toBe(false)
    expect(comesOffOnceRun({ folder: '/repo', branch: null }, there)).toBe(false)
  })
  test('a held row of a folder in no repository has no branch to differ, so there the folder alone decides (#6133)', () => {
    expect(comesOffOnceRun({ folder: '/notes', branch: null }, { folder: '/notes', branch: null })).toBe(true)
    expect(comesOffOnceRun({ folder: '/notes', branch: null }, { folder: '/elsewhere', branch: null })).toBe(false)
    expect(comesOffOnceRun({ folder: '/notes', branch: null, banned: true }, { folder: '/notes', branch: null })).toBe(false)
  })
  test('the branch a row records is the one the reader names, none for a folder in no repository, and not known for a detached head or a branch that could not be read (#6133)', () => {
    expect(branchOfReading({ root: '/repo', main: '/repo', branch: 'main', defaultBranch: 'main', isDefault: true, issues: [] })).toBe('main')
    expect(branchOfReading(null)).toBe(null)
    expect(branchOfReading({ root: '/repo', main: '/repo', unreadable: 'a detached head names no branch', isDetached: true })).toBe(undefined)
    expect(branchOfReading({ root: '/repo', main: null, unreadable: 'git could not list its worktrees' })).toBe(undefined)
    expect(branchOfReading({ root: '/repo', main: '/repo', branch: '' })).toBe(undefined)
    expect(branchOfReading({ root: '/repo', main: '/repo', branch: 7 })).toBe(undefined)
    expect(branchOfReading(undefined)).toBe(undefined)
    expect(branchOfReading('main')).toBe(undefined)
  })
  test('a call went to the background where it was started there, its result names the task, its text opens with the words of a command moved there, or it is a Monitor (#6133)', () => {
    const plain = { result: { stdout: 'ok', stderr: '', interrupted: false }, text: 'ok' }
    expect(wentToBackground('Bash', { command: 'x' }, plain)).toBe(false)
    expect(wentToBackground('Bash', { command: 'x', run_in_background: true }, { result: {}, text: '' })).toBe(true)
    expect(wentToBackground('Bash', { command: 'x', run_in_background: 'true' }, plain)).toBe(false)
    expect(wentToBackground('Bash', { command: 'x' }, { result: { backgroundTaskId: 'bash_2' }, text: 'ok' })).toBe(true)
    expect(wentToBackground('Bash', { command: 'x' }, { result: { backgroundTaskId: 2 }, text: 'ok' })).toBe(false)
    for (const text of [
      'Command running in background with ID: bash_1',
      'Command was manually backgrounded by user with ID bash_1',
      'Command did not complete within its 120s timeout and was moved to the background (ID: bash_1).',
      'Command was moved to the background (ID: bash_1) after running for 120s',
      '\n  Command was moved to the background (ID: bash_1) so that a message that arrived while it was running can reach you; it was not interrupted',
    ])
      expect({ text, moved: wentToBackground('Bash', { command: 'x' }, { result: {}, text }) }).toEqual({ text, moved: true })
    expect(wentToBackground('Bash', { command: 'x' }, { result: {}, text: 'the log says: Command running in background with ID: bash_1' })).toBe(false)
    expect(wentToBackground('Monitor', { command: 'x' }, { result: { taskId: 'm1' }, text: 'Monitor started' })).toBe(true)
    expect(wentToBackground('Monitor', { command: 'x' }, {})).toBe(true)
  })
  test('a call ran to its end only where nothing refused it, it came back with no error, it was not interrupted and it did not go to the background (#6133)', () => {
    const input = { command: 'x' }
    expect(ranToItsEnd('Bash', input, { result: { stdout: 'ok', stderr: '', interrupted: false }, text: 'ok' })).toBe(true)
    expect(ranToItsEnd('mcp__x__apply_migration', { name: 'x' }, { result: [{ type: 'text', text: 'ok' }], text: 'ok' })).toBe(true)
    expect(ranToItsEnd('Bash', input, { deny: 'refused beneath' })).toBe(false)
    expect(ranToItsEnd('Bash', input, { isError: true, result: 'Exit code 1', text: 'Exit code 1' })).toBe(false)
    expect(ranToItsEnd('Bash', input, { result: { stdout: '', stderr: '', interrupted: true }, text: '' })).toBe(false)
    expect(ranToItsEnd('Bash', { ...input, run_in_background: true }, { result: { stdout: '', stderr: '', interrupted: false }, text: '' })).toBe(false)
    expect(ranToItsEnd('Monitor', input, { result: { taskId: 'm1' }, text: 'Monitor started' })).toBe(false)
  })
  test('a command whose result cannot be read did not run to its end: the result must say it was not interrupted and hold what it printed (#6133)', () => {
    const input = { command: 'x' }
    for (const result of [undefined, null, 'ran', {}, { stdout: '', stderr: '' }, { stdout: 'ok', stderr: '', interrupted: 'false' }, { stdout: 'ok', stderr: '', interrupted: 0 }, { stderr: '', interrupted: false }, { stdout: ['ok'], stderr: '', interrupted: false }, [{ type: 'text', text: 'ok' }]])
      expect({ result, ran: ranToItsEnd('Bash', input, { result, text: 'ok' }) }).toEqual({ result, ran: false })
    expect(ranToItsEnd('Bash', input, { text: 'ok' })).toBe(false)
    expect(ranToItsEnd('Bash', input, { result: { stdout: '', stderr: '', interrupted: false } })).toBe(true)
  })
  test("a connector's result holds neither field, so its call ran to its end unless the result says it was interrupted (#6133)", () => {
    const input = { name: 'x' }
    expect(ranToItsEnd('mcp__x__apply_migration', input, { result: 'ok', text: 'ok' })).toBe(true)
    expect(ranToItsEnd('mcp__x__apply_migration', input, { result: { rows: 2 }, text: 'ok' })).toBe(true)
    expect(ranToItsEnd('mcp__x__apply_migration', input, { result: { rows: 0, interrupted: true }, text: '' })).toBe(false)
  })
  test("a call's exit status speaks for one command only where its text is that command's words and nothing else, and its program is not one that hands the work on and returns (#6133)", () => {
    const alone = (raw: string) => oneCommandAlone(raw, pipeline(raw))
    for (const raw of ['supabase db push', '  supabase   db push\n', 'gh pr merge 12 --squash', 'gh pr merge 12 2>&1', 'gh pr merge 12 > out.txt', 'rtk gh pr merge 12', 'time gh pr merge 12', 'gh pr merge $N', 'bash ~/.claude/hooks/lib/merge-when-ready.sh 9 --repo o/r --squash'])
      expect({ raw, alone: alone(raw) }).toEqual({ raw, alone: true })
    for (const raw of [
      'gh pr merge 12 | tail -5',
      'gh pr merge 12 2>&1 |& tail',
      'gh pr merge 12; echo done',
      'gh pr merge 12\necho done',
      'gh pr merge 12 || true',
      'gh pr merge 12 && echo done',
      'cd /repo && gh pr merge 12',
      'gh pr merge 12 &',
      '! gh pr merge 12',
      '{ gh pr merge 12; }',
      '(gh pr merge 12)',
      'if gh pr merge 12; then echo ok; fi',
      'gh pr merge $(cat n)',
      'gh pr merge `cat n`',
      "bash -c 'gh pr merge 12 || true'",
      "bash -c 'gh pr merge 12'",
      'timeout 60 gh pr merge 12',
      'GH_TOKEN=x gh pr merge 12',
      'gh pr merge "12"',
      'gh pr merge 12 # ; true',
      'gh pr merge 12 \\\n  --squash',
      'a=1',
      '',
    ])
      expect({ raw, alone: alone(raw) }).toEqual({ raw, alone: false })
    for (const raw of ['tmux new-session -d supabase db push', 'screen -dm supabase db push', 'coproc supabase db push', 'launchctl submit -l x -- supabase db push', 'at now', 'open -g -a Terminal deploy.command', 'osascript -e tell', '/usr/bin/open deploy.command', 'nohup tmux new -d x', 'rtk tmux new -d x'])
      expect({ raw, alone: alone(raw) }).toEqual({ raw, alone: false })
    for (const raw of ['nohup supabase db push', 'attic push', 'opener x', 'cat tmux', 'supabase db push --at now'])
      expect({ raw, alone: alone(raw) }).toEqual({ raw, alone: true })
    expect(oneCommandAlone('tmux true', [{ words: ['true'], behind: ['tmux'] }])).toBe(false)
    expect(oneCommandAlone('gh pr merge 12', [])).toBe(false)
    expect(oneCommandAlone('gh pr merge 12', [{ words: ['gh', 'pr', 'merge', '12'] }, { words: ['true'] }])).toBe(false)
  })
  const names = (raw: string) => namesItsFolder(raw, readCommands(raw))
  test('a call keeps its row where any word of it could name a folder, whatever the program, its launcher or the order of its words (#6133)', () => {
    for (const raw of [
      'git -C /other push',
      'git -C sub push',
      'git --git-dir=sub/.git push',
      'git --git-dir sub/.git push',
      'git --work-tree=sub push',
      'git --work-tree sub push',
      'git -c core.worktree=/other push',
      'git -c core.worktree=~/other push',
      'git -c core.worktree=../other push',
      'GIT_DIR=sub/.git git push',
      'GIT_WORK_TREE=sub git push',
      'rtk git -C sub push',
      'npx supabase --workdir sub db push',
      'npx wrangler deploy --cwd sub',
      'supabase --workdir sub db push',
      'supabase db push --workdir=sub',
      'yarn --cwd sub migrate',
      'npm --prefix sub run migrate',
      'cargo run --manifest-path sub/Cargo.toml',
      'tool deploy --root sub',
      'tool deploy --folder sub',
      'wrangler deploy --config sub.toml',
      'terraform -chdir=sub apply',
      'docker compose --project-directory sub up -d',
      'tool --workDir sub deploy',
      'make -C sub deploy',
      'make -Csub deploy',
      'make -sC sub deploy',
      'cargo -C sub build',
      'git commit -C HEAD',
      'tool deploy /other/app',
      'bash /other/deploy.sh',
      'bash ~/other/deploy.sh',
      'tool deploy ../other',
      'tool deploy --target=/other',
      'tool deploy sub/../../other',
      'tool deploy $TARGET',
      'bash /opt/tools/merge-when-ready.sh 12 --squash',
      'gh pr merge 12 --squash --body-file /other/notes.md',
      'gh pr comment 12 --repo o/r --body-file /other/notes.md',
    ])
      expect({ raw, names: names(raw) }).toEqual({ raw, names: true })
    expect(namesItsFolder('env -C sub supabase db push', [{ words: ['supabase', 'db', 'push'], behind: ['env', '-C', 'sub'] }])).toBe(true)
    expect(namesItsFolder('env supabase db push', [{ words: ['supabase', 'db', 'push'], behind: ['env'] }])).toBe(false)
    const merge = 'merge 12 --repo o/r --body-file /other/notes.md'.split(' ')
    const readAs = (sub: string) => [{ words: ['gh', sub, ...merge], gh: { ...(ghArgs(['gh', 'pr', ...merge]) as ModKitGh), sub } }]
    expect(namesItsFolder(`gh release ${merge.join(' ')}`, readAs('release'))).toBe(true)
    expect(namesItsFolder(`gh pr ${merge.join(' ')}`, readAs('pr'))).toBe(false)
  })
  test('a call that names no folder still comes off: the program under its own path, an option that names something else, a path that stays inside, and a merge named whole by its number and repository (#6133)', () => {
    for (const raw of [
      'supabase db push',
      'supabase db push --linked',
      'npx supabase db push',
      '/opt/homebrew/bin/supabase db push',
      'supabase functions deploy hello --project-ref abcd',
      'git push',
      'git push origin main',
      'rtk git push',
      'gh workflow run deploy.yml --ref main',
      'gh workflow run deploy.yml --repo o/r',
      'gh workflow run deploy.yml -f note=prefix',
      'gh workflow run deploy.yml --ref=path-fix',
      'git -c push.default=current push',
      'gh run rerun 12',
      'wrangler deploy --env production',
      'wrangler pages deploy dist --project-name site',
      'npm run deploy',
      'yarn migrate',
      'tool deploy sub/app',
      'tool deploy ./app --dry-run',
      'gh pr merge 12 --squash --repo o/r',
      'gh pr merge 12 -R o/r --squash',
      'gh pr merge 12 --repo o/r --squash --body-file /other/notes.md',
      'bash ~/.claude/hooks/lib/merge-when-ready.sh 12 --repo o/r --squash --delete-branch',
      'bash /opt/tools/merge-when-ready.sh 12 --repo o/r --squash',
    ])
      expect({ raw, names: names(raw) }).toEqual({ raw, names: false })
  })
})
