import { describe, expect } from 'claude-code/testing'
import { test } from './mod-kit/tests/hang-ceiling.ts'
import { COMMAND_TOOLS, commandField, isCommandTool } from '../hooks/commandtools.ts'
import { noBuildRefusal } from '../hooks/nobuild.ts'
import { branchesPushedInto, branchesTouched, filesWritten, newWork } from '../hooks/winddown.ts'
import { callKey, readsOnly } from '../hooks/refusals.ts'
import { mayBeOwnWork } from '../hooks/ownwork.ts'
import { commandWrites } from './mod-kit/hooks/writes.ts'
import { readCommands } from './read.ts'

const HOME = `${'/Users'}/x`
const CWD = `${HOME}/repo`
const OTHER_TOOLS = Object.keys(COMMAND_TOOLS).filter(t => t !== 'Bash')
const call = (tool: string, command: string) => ({ tool, input: { command, description: 'd', timeout_ms: 1000 }, commands: readCommands(command), writes: commandWrites(command, CWD, HOME) })

describe('every mode reads a command from every tool that runs one, as it reads it from Bash (#5881)', () => {
  test('there is a tool besides Bash to judge, and each names its command field', () => {
    expect(OTHER_TOOLS).toEqual(['Monitor'])
    expect([isCommandTool('Bash'), isCommandTool('Monitor'), isCommandTool('Edit'), isCommandTool('toString')]).toEqual([true, true, false, false])
    expect([commandField('Bash'), commandField('Monitor'), commandField('Edit')]).toEqual(['command', 'command', undefined])
  })
  for (const tool of OTHER_TOOLS) {
    test(`No build refuses through ${tool} what it refuses through Bash, and lets the same reads go`, () => {
      for (const command of ['git commit -m x', 'echo x > app.ts', 'git push origin feature', 'rm app.ts']) expect({ command, what: noBuildRefusal(call(tool, command))?.what }).toEqual({ command, what: noBuildRefusal(call('Bash', command))?.what })
      expect(noBuildRefusal(call(tool, 'git commit -m x'))?.what).toBe('run git commit')
      for (const command of ['git status', 'tail -f /tmp/log', 'gh pr checks 5 --watch']) expect({ command, r: noBuildRefusal(call(tool, command)) }).toEqual({ command, r: undefined })
      expect(noBuildRefusal({ tool, input: { ws: { url: 'wss://example.com' } }, commands: [], writes: { files: [], changes: [], unnamed: [] } })).toBeUndefined()
    })
    test(`winding down sees a new branch started through ${tool}, and the files it wrote`, () => {
      const started = (name: string) => newWork({ ...call(name, 'git checkout -b feat/new'), issues: [616] })
      expect(started('Bash')).toBeDefined()
      expect(started(tool)).toEqual(started('Bash'))
      expect(newWork({ ...call(tool, 'git status'), issues: [616] })).toBeUndefined()
      const wrote = (name: string) => filesWritten(call(name, 'echo x > app.ts'))
      expect(wrote('Bash')).toEqual([`${CWD}/app.ts`])
      expect(wrote(tool)).toEqual(wrote('Bash'))
      expect(filesWritten({ tool, input: {}, writes: commandWrites('echo x > app.ts', CWD, HOME) })).toEqual([])
    })
    test(`a ${tool} call that only reads is a read, and one sent again is the same call with rtk left off`, () => {
      const reads = (name: string, command: string) => readsOnly(name, readCommands(command), commandWrites(command, CWD, HOME))
      expect([reads('Bash', 'git status'), reads(tool, 'git status'), reads(tool, 'git commit -m x'), readsOnly(tool, [], { files: [], changes: [], unnamed: [] })]).toEqual([true, true, false, false])
      expect(callKey(tool, { command: 'rtk git status', description: 'd' })).toBe(callKey(tool, { command: 'git status', description: 'd' }))
      expect(callKey(tool, { command: 'git status' })).not.toBe(callKey('Bash', { command: 'git status' }))
      expect(callKey('Edit', { command: 'rtk git status' })).not.toBe(callKey('Edit', { command: 'git status' }))
    })
  }
  test('No build counts every kind of push as a write, send-pack and http-push included', () => {
    for (const command of ['git push origin feature', 'git send-pack origin feature', 'git http-push https://example.com/r.git feature'])
      expect({ command, what: noBuildRefusal(call('Bash', command))?.what }).toEqual({ command, what: `run git ${command.split(' ')[1]}` })
  })
  test('winding down counts a branch pushed by send-pack as the session own, as one pushed by push', () => {
    expect(branchesTouched(readCommands('git push origin feat/other'))).toEqual({ named: ['feat/other'], current: false })
    expect(branchesTouched(readCommands('git send-pack origin feat/other'))).toEqual({ named: ['feat/other'], current: false })
    expect(branchesPushedInto(readCommands('git send-pack origin HEAD:fix-pr'))).toEqual(branchesPushedInto(readCommands('git push origin HEAD:fix-pr')))
    expect(branchesPushedInto(readCommands('git push origin HEAD:fix-pr'))).toEqual([{ from: null, to: 'fix-pr' }])
  })
  test('a merge through the helper under another letter case may be this session own work', () => {
    expect([mayBeOwnWork('bash ~/.claude/hooks/lib/merge-when-ready.sh 12'), mayBeOwnWork('bash ~/.claude/hooks/lib/Merge-When-Ready.sh 12'), mayBeOwnWork('ls')]).toEqual([true, true, false])
  })
})
