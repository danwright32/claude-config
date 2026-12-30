import { expect } from 'claude-code/testing'
import { test } from './mod-kit/tests/hang-ceiling.ts'
import { COMMAND_TOOLS, commandOf, runsCommand } from '../hooks/commandtools.ts'

test('the command of a call is read from every tool that runs one, and from no other (#5481)', () => {
  expect(Object.keys(COMMAND_TOOLS).sort()).toEqual(['Bash', 'Monitor'])
  expect(commandOf('Bash', { command: 'ls' })).toBe('ls')
  expect(commandOf('Monitor', { command: 'tail -f x', description: 'd', timeout_ms: 1 })).toBe('tail -f x')
  expect(commandOf('Monitor', { ws: { url: 'wss://x' } })).toBe('')
  expect(commandOf('Bash', {})).toBe('')
  expect(commandOf('Bash', { command: 7 })).toBe('7')
  expect(commandOf('Read', { command: 'ls' })).toBe('')
  expect(commandOf('Agent', { prompt: 'git push --force' })).toBe('')
  expect(commandOf('toString', { command: 'ls' })).toBe('')
  expect([runsCommand('Bash', {}), runsCommand('Monitor', { command: 'x' }), runsCommand('Monitor', {}), runsCommand('Monitor', { command: '' }), runsCommand('Edit', { command: 'x' })]).toEqual([true, true, false, false, false])
})
