import { describe, expect } from 'claude-code/testing'
import { test } from './mod-kit/tests/hang-ceiling.ts'
import { type Read, blockedCommand } from '../hooks/secrets.ts'

const python = (text: string): Read => ({ words: ['python3', '-c', text], language: 'python', program: { text } })
const node = (text: string): Read => ({ words: ['node', '-e', text], language: 'node', program: { text } })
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
  test('node code of slashes that open no regular expression', () => {
    const code = 'const n = 1 ' + '/ [a '.repeat(60_000)
    expect(blockedCommand([node(code)], '')).toBeUndefined()
    expect(blockedCommand([node(code + '\nconsole.log(process.env)')], '')).toBe('every environment variable')
  })
  test('node code of comments that never close', () => {
    expect(blockedCommand([node('/* '.repeat(300_000))], '')).toBeUndefined()
    expect(blockedCommand([node('// don\'t '.repeat(300_000) + '\nconsole.log(process.env)')], '')).toBe('every environment variable')
  })
  test('python code that prints a count inside many brackets', () => {
    const code = 's = open(".env").read()\nprint(' + '('.repeat(100_000) + 'len(s)' + ')'.repeat(100_000) + ')'
    expect(blockedCommand([python(code)], '')).toBe('the secrets in .env')
  })
  test('a jq filter of many comments and pipes', () => {
    expect(blockedCommand([jq('# say "hi\n'.repeat(100_000) + '.name | '.repeat(100_000) + '.', 'pods.json')], '')).toBeUndefined()
    expect(blockedCommand([jq('# say "hi\n'.repeat(100_000) + '.name | '.repeat(100_000) + 'env | keys, .', 'pods.json')], '')).toBe('every environment variable')
  })
  test('a jq filter of many objects that read the field env', () => {
    expect(blockedCommand([jq('{name, env} | '.repeat(100_000) + '.', 'pods.json')], '')).toBeUndefined()
  })
  test('many readers typed before a block fed the file', () => {
    const before: string[][] = Array.from({ length: 100_000 }, () => ['tr', 'a', 'b'])
    const typed = 'tr a b; '.repeat(100_000)
    expect(blockedCommand([...before, ['echo', 'hi'], ['}', '<', '.env']], `${typed}{ echo hi; } < .env`)).toBeUndefined()
    expect(blockedCommand([...before, ['tr', 'a', 'b'], ['}', '<', '.env']], `${typed}{ tr a b; } < .env`)).toBe('the secrets in .env')
  })
  test('many env commands asked for their version', () => {
    const asked: Read[] = Array.from({ length: 100_000 }, () => ({ words: ['2>&1'], behind: ['env'] }))
    const typed = 'env --version 2>&1; '.repeat(100_000)
    expect(blockedCommand(asked, typed)).toBeUndefined()
    expect(blockedCommand([...asked, { words: ['2>&1'], behind: ['env'] }], `${typed}env 2>&1`)).toBe('every environment variable')
  })
  test('a node text of placeholders inside placeholders', () => {
    const deep = '`' + '${'.repeat(100_000) + 'process.env' + '}'.repeat(100_000) + '`'
    expect(blockedCommand([node(`console.log(${deep})`)], '')).toBe('every environment variable')
    expect(blockedCommand([node('console.log(`' + '${'.repeat(200_000) + '`)')], '')).toBeUndefined()
  })
  test('a grep handed many patterns inside a block fed the file', () => {
    const patterns = Array.from({ length: 100_000 }, () => ['-e', 'KEY']).flat()
    expect(blockedCommand([['grep', ...patterns], ['}', '<', '.env']], '')).toBe('the secrets in .env')
    expect(blockedCommand([['grep', ...patterns, 'notes.txt'], ['}', '<', '.env']], '')).toBeUndefined()
  })
  test('python code of many copies of the environment, none walked', () => {
    const code = 'import os\n' + 'e = dict(os.environ, A="1"\n'.repeat(60_000) + 'print("done")'
    expect(blockedCommand([python(code)], '')).toBeUndefined()
    expect(blockedCommand([python(code + '\nfor k, v in dict(os.environ).items(): print(k, v)')], '')).toBe('every environment variable')
  })
})
