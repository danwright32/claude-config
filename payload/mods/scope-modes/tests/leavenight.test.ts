import { describe, expect } from 'claude-code/testing'
import { test } from './mod-kit/tests/hang-ceiling.ts'
import { endSaid, type SessionReading, type SleepRecord } from '../hooks/sleep.ts'
import { giveBack, leaveNight, notPutHere, placeMark, type HereIo, type QueueLeft } from '../hooks/wakehere.ts'

// The steps of /wake-here that the engine tests (wakehere.test.tsx) cannot make fail one at a time:
// each is handed in, so here each fails alone.
const T0 = Date.UTC(1970, 0, 1, 0, 11)
const UNTIL = Date.UTC(1970, 0, 1, 17, 0)
const RECORD = { v: 1, generation: 'g0', since: T0, until: UNTIL, workers: ['s1'] } as unknown as SleepRecord
const ASLEEP: SessionReading = { state: 'asleep', record: RECORD }
const OUT = `This session is out of sleep mode: it asks and delivers again. Every other session sleeps on, and sleep mode still ends at ${endSaid(UNTIL, T0)}, or sooner with /wake.`

const io = (over: Partial<HereIo> = {}) => {
  const did: string[] = []
  const all: HereIo = {
    reading: ASLEEP,
    now: T0,
    mark: async night => {
      did.push(`mark ${night}`)
      return null
    },
    queue: async (_record, fresh) => {
      did.push(`queue ${fresh ? 'fresh' : 'again'}`)
      return undefined
    },
    shown: async () => {
      did.push('shown')
    },
    held: async night => {
      did.push(`held ${night}`)
      return 0
    },
    ...over,
  }
  return { all, did }
}
const boom = async (): Promise<never> => {
  throw new Error('boom')
}

describe('leaveNight: one session out of the night, a step at a time (#4437)', () => {
  test('the mark comes first, then the queue, the band and what it held', async () => {
    const { all, did } = io()
    expect(await leaveNight(all)).toEqual({ said: OUT, left: true, out: RECORD, held: 0 })
    expect(did).toEqual(['mark g0', 'queue fresh', 'shown', 'held g0'])
  })

  test('a mark that is not placed stops there: nothing is given back, drawn or put to Dan', async () => {
    const { all, did } = io({ mark: async () => 'disk full' })
    expect(await leaveNight(all)).toEqual({ said: 'This session could not be taken out of sleep mode: its mark could not be written (disk full). It is still asleep.', left: false, held: 0 })
    expect(did).toEqual([])
  })

  test('a mark step that throws is a mark not placed, never a session half out', async () => {
    const { all, did } = io({ mark: boom })
    expect(await leaveNight(all)).toEqual({ said: 'This session could not be taken out of sleep mode: its mark could not be written (boom). It is still asleep.', left: false, held: 0 })
    expect(did).toEqual([])
  })

  test('a session already out writes no second mark, and only tries again what was left undone', async () => {
    const { all, did } = io({ reading: { state: 'awake-here', record: RECORD } })
    const r = await leaveNight(all)
    expect(r.left).toBe(false)
    expect(r.out).toBe(RECORD)
    expect(did).toEqual(['queue again', 'shown', 'held g0'])
  })

  test('a queue that cannot be settled is said, and the session is still out, drawn and handed what it held', async () => {
    const { all, did } = io({ queue: boom, held: async () => 2 })
    const r = await leaveNight(all)
    expect(r.said).toBe(`${OUT} Whether it was working the night's queue could not be settled (boom); type /wake-here again to try once more. What it held overnight (2 things) is taken up now, and you are asked only what needs you.`)
    expect(r.left).toBe(true)
    expect(r.held).toBe(2)
    expect(did).toEqual(['mark g0', 'shown'])
  })

  test('a band that cannot be drawn again is said, and what it held is still put to Dan', async () => {
    const { all } = io({ shown: boom, held: async () => 1 })
    const r = await leaveNight(all)
    expect(r.said).toBe(`${OUT} The band and the held card could not be drawn again (boom). What it held overnight (one thing) is taken up now, and you are asked only what needs you.`)
    expect(r.left).toBe(true)
  })

  test('what it held that cannot be put to Dan is said, with how he gets it', async () => {
    const { all } = io({ held: boom })
    const r = await leaveNight(all)
    expect(r.said).toBe(`${OUT} What it held overnight could not be put to you (boom); type /wake-here again to have it put to you, or it comes with this session's morning when sleep mode ends.`)
    expect(r).toMatchObject({ left: true, held: 0 })
  })
})

describe('placeMark: the mark whole or not at all', () => {
  const disk = (over: { readAs?: string; writeThrows?: boolean; mv?: { exitCode: number; stderr: string } } = {}) => {
    const files: Record<string, string> = {}
    const ran: string[][] = []
    return {
      files,
      ran,
      io: {
        run: async (argv: string[]) => {
          ran.push(argv)
          if (argv[0] === 'mv') {
            if (over.mv) return over.mv
            files[argv[2] as string] = files[argv[1] as string] as string
            delete files[argv[1] as string]
          }
          if (argv[0] === 'rm') delete files[argv[2] as string]
          return { exitCode: 0, stderr: '' }
        },
        write: async (path: string, text: string) => {
          if (over.writeThrows) throw new Error('EROFS')
          files[path] = text
        },
        read: async (path: string) => over.readAs ?? (files[path] as string),
      },
    }
  }
  const MARK = '/h/.claude/state/sleep/awake/g0/s1.json'

  test('written beside its name, then renamed onto it, leaving nothing else', async () => {
    const d = disk()
    expect(await placeMark(d.io, MARK, '{"v":1}')).toBeNull()
    expect(d.files).toEqual({ [MARK]: '{"v":1}' })
    expect(d.ran[0]).toEqual(['mkdir', '-p', '/h/.claude/state/sleep/awake/g0'])
  })

  test('one that does not read back as written is not put in place, and its draft is removed', async () => {
    const d = disk({ readAs: '{"v":' })
    expect(await placeMark(d.io, MARK, '{"v":1}')).toBe('it did not read back as written')
    expect(d.files).toEqual({})
  })

  test('a write that throws, or a rename that fails, says why and leaves no mark', async () => {
    const w = disk({ writeThrows: true })
    expect(await placeMark(w.io, MARK, '{"v":1}')).toBe('EROFS')
    expect(w.files).toEqual({})
    const m = disk({ mv: { exitCode: 1, stderr: 'mv: Operation not permitted\n' } })
    expect(await placeMark(m.io, MARK, '{"v":1}')).toBe('mv: Operation not permitted')
    expect(m.files).toEqual({})
  })
})

describe('giveBack: a night worker leaving the queue', () => {
  const queue = (claims: Parameters<typeof giveBack>[0]['claims'], refuse: Record<number, string> = {}) => {
    const noted: Record<string, unknown>[] = []
    const freed: number[] = []
    return {
      noted,
      freed,
      io: {
        claims,
        free: async (issue: number) => {
          if (refuse[issue] !== undefined) return refuse[issue] as string
          freed.push(issue)
          return null
        },
        note: async (notes: Record<string, unknown>[]) => {
          noted.push(...notes)
        },
        repo: 'o/r',
      } as Parameters<typeof giveBack>[0],
    }
  }
  const claim = (issue: number) => ({ issue }) as never

  test('every claim it holds is given back, the one in hand and the older ones', async () => {
    const q = queue(async () => ({ state: 'held', claim: claim(7), all: [claim(7), claim(9)] }))
    expect(await giveBack(q.io, true)).toEqual({ freed: [7, 9], unfreed: [] } satisfies QueueLeft)
    expect(q.noted).toEqual([{ kind: 'stopped', repo: 'o/r', text: 'Dan took this session out of sleep mode with /wake-here, so it stopped working the queue and gave back #7 and #9' }])
  })

  test('claims that cannot be read give nothing back, and the night report says so', async () => {
    const q = queue(async () => ({ state: 'unknown', why: 'refused\t-\tthe queue is locked' }))
    expect(await giveBack(q.io, true)).toEqual({ freed: [], unfreed: [], unread: 'refused\t-\tthe queue is locked' })
    expect(q.freed).toEqual([])
    expect(q.noted.map(n => n.kind)).toEqual(['stopped', 'finding'])
    expect(q.noted[1]?.text).toBe('which issue this session held could not be read when Dan took it out of sleep mode (the queue is locked), so none was given back')
  })

  test('typed again, it writes no second stopped note, only what is still not given back', async () => {
    const q = queue(async () => ({ state: 'held', claim: claim(7) }), { 7: 'not-released\t7\tanother session wrote to this claim first' })
    expect(await giveBack(q.io, false)).toEqual({ freed: [], unfreed: [{ issue: 7, why: 'not-released\t7\tanother session wrote to this claim first' }] })
    expect(q.noted.map(n => n.kind)).toEqual(['finding'])
  })
})

describe('notPutHere: what /wake-here put to Dan is left out of that night only', () => {
  const held = [{ call: 'a' }, { call: 'b' }]
  test('the same night leaves out what was put; another night, or no record, leaves out nothing', () => {
    expect(notPutHere({ generation: 'g0', calls: ['a'] }, 'g0', held)).toEqual([{ call: 'b' }])
    expect(notPutHere({ generation: 'g0', calls: ['a'] }, 'g1', held)).toEqual(held)
    expect(notPutHere({ generation: 'g0', calls: ['a'] }, null, held)).toEqual(held)
    expect(notPutHere(null, 'g0', held)).toEqual(held)
  })
})
