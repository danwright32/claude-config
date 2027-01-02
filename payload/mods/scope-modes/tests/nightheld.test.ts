import { describe, expect } from 'claude-code/testing'
import { test } from './mod-kit/tests/hang-ceiling.ts'
import { alreadyPut, ASLEEP_DELIVERY, bannedRows, deliveryOf, heldAsleep, heldAtWake, heldBecause, heldDatabaseOf, heldKind, heldUntilWake, isRefused, mustAskOf, onlyUntold } from '../hooks/nightheld.ts'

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
  test('only a mark that reads as could not tell is one of a change that may come off once it ran (#6133)', () => {
    expect(onlyUntold({ deletes: false, why: 'x.sql could not be read' })).toBe(true)
    expect(onlyUntold({ deletes: true, why: DROPS })).toBe(false)
    expect(onlyUntold(undefined)).toBe(false)
    for (const stored of [null, true, 'deletes', {}, { deletes: 'yes', why: 7 }, { deletes: false, why: '  ' }, { deletes: false }, { why: 'x.sql could not be read' }]) expect({ stored, untold: onlyUntold(stored) }).toEqual({ stored, untold: false })
    expect(onlyUntold(heldDatabaseOf('yes'))).toBe(false)
  })
})
