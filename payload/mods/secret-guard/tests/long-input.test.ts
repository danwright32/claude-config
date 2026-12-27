import { describe, expect } from 'claude-code/testing'
import { test } from './mod-kit/tests/hang-ceiling.ts'
import { type Read, blockedCommand } from '../hooks/secrets.ts'

const python = (text: string): Read => ({ words: ['python3', '-c', text], language: 'python', program: { text } })
const jq = (filter: string, file: string): Read => ({ words: ['jq', filter, file], literal: [false, true, false] })

describe('a long command is read once, so this file ends (lessons review, L1047)', () => {
  test('python code of unclosed calls, each holding the environment', () => {
    const code = 'import os\n' + 'print(os.environ.get("HOME"), '.repeat(60_000)
    expect(blockedCommand([python(code)], '')).toBeUndefined()
    expect(blockedCommand([python(code + 'os.environ')], '')).toBe('every environment variable')
  })
  test('python code of a text that never closes', () => {
    expect(blockedCommand([python('print("' + '\\"'.repeat(300_000))], '')).toBeUndefined()
    expect(blockedCommand([python('print("' + '\\"'.repeat(300_000) + '\\')], '')).toBeUndefined()
  })
  test('a file word of open braces', () => {
    expect(blockedCommand([['cat', '{'.repeat(1_000_000)]], '')).toBeUndefined()
  })
  test('a jq filter of many objects that read the field env', () => {
    expect(blockedCommand([jq('{name, env} | '.repeat(100_000) + '.', 'pods.json')], '')).toBeUndefined()
  })
})
