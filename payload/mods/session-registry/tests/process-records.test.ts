import { expect } from 'claude-code/testing'
import { test } from './mod-kit/tests/hang-ceiling.ts'
import { answeredFor, processesIn, whyUnrecorded } from '../hooks/processes.ts'
import { PROCESS_RECORD_CASES } from './process-records.ts'

const FOLDER = '/x/sessions'
const PIDS: Record<string, string> = { 'RUNNING-1': '41', 'RUNNING-2': '42', ENDED: '43' }
const STARTS: Record<string, string> = { 1: 'Wed Dec 31 00:00:00 1969', 41: 'Thu Jan  1 00:10:00 1970', 42: 'Thu Jan  1 00:11:00 1970' }
const OWN: Record<string, string> = { 'RUNNING-1': 'Thu Jan 1 00:10:00 1970', 'RUNNING-2': 'Thu Jan 1 00:11:00 1970', ENDED: 'Thu Jan 1 00:12:00 1970' }
const slotOf = (name: string) => Object.keys(PIDS).find(slot => name.includes(slot))

for (const c of PROCESS_RECORD_CASES) {
  test(`the mod reads the process records as the shell's reader does: ${c.what} (#6115)`, async () => {
    const files: Record<string, string> = {}
    for (const [name, held] of Object.entries(c.folder ?? {})) {
      const slot = slotOf(name)
      const procStart = typeof held === 'string' || held.procStart === undefined ? undefined : held.procStart === 'ANOTHER' ? 'Thu Jan 1 00:59:00 1970' : slot === undefined ? OWN['RUNNING-1'] : OWN[slot]
      files[`${FOLDER}/${slot === undefined ? name : name.replace(slot, PIDS[slot] as string)}`] = typeof held === 'string' ? held : JSON.stringify({ ...held, procStart })
    }
    const processes = await processesIn(
      {
        list: async () => {
          if (c.folder === null) throw new Error('ENOENT')
          return Object.keys(files).map(p => ({ name: p.slice(FOLDER.length + 1) }))
        },
        read: async p => files[p] ?? Promise.reject(new Error(`no file ${p}`)),
        exists: async p => p in files,
        run: async argv => ({
          exitCode: 0,
          stdout: (argv[argv.length - 1] as string).split(',').filter(pid => pid in STARTS).map(pid => `${pid} ${STARTS[pid]}\n`).join(''),
          isStdoutTruncated: false,
        }),
        clock: { after: () => ({ cancel: () => undefined }) },
      },
      FOLDER,
    )
    const judged = answeredFor(processes, FOLDER, { asker: c.asker, stamped: c.stamped })
    expect(judged.running.has('quiet') ? 'open' : judged.unread === null ? 'gone' : 'unknown').toBe(c.quiet)
    expect(judged.unread ?? '').toContain(c.why)
  })
}

for (const [message, isGone] of [
  [`session-registry: $.fs.list(${FOLDER}) failed: ENOENT`, true],
  [`session-registry: $.fs.list: ENOENT: no such file or directory, scandir '${FOLDER}'`, true],
  [`session-registry: $.fs.list(${FOLDER}) failed: EACCES`, false],
  [`session-registry: $.fs.list(${FOLDER}) failed: ENOTDIR`, false],
  [`session-registry: $.fs.list(${FOLDER}) failed: EIO`, false],
  ['session-registry: $.fs.list(/x/ENOENT/sessions) failed: EACCES', false],
  [`session-registry: $.fs.list(${FOLDER}) aborted`, false],
] as const) {
  test(`a listing that fails as "${message}" ${isGone ? 'says the folder is gone' : 'does not say the folder is gone'} (#6157)`, async () => {
    const processes = await processesIn(
      {
        list: async () => Promise.reject(new Error(message)),
        read: async p => Promise.reject(new Error(`no file ${p}`)),
        exists: async () => false,
        run: async () => Promise.reject(new Error('no ps is asked for')),
        clock: { after: () => ({ cancel: () => undefined }) },
      },
      FOLDER,
    )
    expect(processes.unread).toContain(message)
    expect(whyUnrecorded(processes, FOLDER)?.found ?? null).toBe(isGone ? 'folder gone' : null)
  })
}
