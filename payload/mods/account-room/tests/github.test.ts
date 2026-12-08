import { expect } from 'claude-code/testing'
import { test } from './mod-kit/tests/hang-ceiling.ts'
import { answerOf, contentsPath, entriesOf, fileOf, fromBase64, headedOf, isRepoName, putBody, shaAfterPut, toBase64, unseenWhy } from '../hooks/github.ts'

// The readings repository's answers as gh gives them (#750). Each stderr below is copied from a run
// against the real repository on 2026-10-05, so the reader is held to what GitHub says, not to what
// a fake was written to say (L52).

const run = (exitCode: number, stderr: string, stdout = '') => ({ exitCode, stdout, stderr })

test("gh's refusals are read as GitHub said them, with the HTTP status for the ones a write acts on", () => {
  expect(answerOf(run(1, 'gh: Not Found (HTTP 404)\n'))).toEqual({ ok: false, kind: 'not-found', status: 404, why: 'gh api failed: Not Found (HTTP 404)' })
  expect(answerOf(run(1, 'gh: This repository is empty. (HTTP 404)\n'))).toEqual({ ok: false, kind: 'not-found', status: 404, why: 'gh api failed: This repository is empty. (HTTP 404)' })
  // A write with no sha over a file that exists: gh's message runs over three lines.
  expect(answerOf(run(1, 'gh: Invalid request.\n\n"sha" wasn\'t supplied. (HTTP 422)\n'))).toEqual({ ok: false, kind: 'refused', status: 422, why: 'gh api failed: Invalid request. "sha" wasn\'t supplied. (HTTP 422)' })
  expect(answerOf(run(1, 'gh: probe/p.json does not match 0000000000000000000000000000000000000000 (HTTP 409)\n'))).toMatchObject({ ok: false, kind: 'refused', status: 409 })
})

test('no login, no network and no gh are each their own answer, never a refusal of the file', () => {
  expect(answerOf(run(4, 'To get started with GitHub CLI, please run:  gh auth login\nAlternatively, populate the GH_TOKEN environment variable with a GitHub API authentication token.\n'))).toEqual({ ok: false, kind: 'not-logged-in', why: 'gh is not logged in to GitHub (gh auth login)' })
  const offline = answerOf(run(1, 'error connecting to api.github.com\ncheck your internet connection or https://githubstatus.com\n'))
  expect(offline).toEqual({ ok: false, kind: 'unreachable', why: 'gh api failed: error connecting to api.github.com check your internet connection or https://githubstatus.com' })
  expect(answerOf({ thrown: 'spawn gh ENOENT' })).toEqual({ ok: false, kind: 'not-run', why: 'gh could not be run: spawn gh ENOENT' })
  expect(answerOf(run(0, '', 'not json'))).toEqual({ ok: false, kind: 'not-json', why: 'GitHub answered with something that is not JSON' })
})

test('a repository GitHub will not show names the account gh used, the thing to fix', () => {
  expect(unseenWhy('danwright32/account-room-readings', { ok: true, value: { login: 'dwright-pennie' } })).toBe("danwright32/account-room-readings was not found, or gh's account dwright-pennie cannot see it")
  expect(unseenWhy('o/r', { ok: false, kind: 'gh-failed', why: 'x' })).toBe('o/r was not found, or the account gh is logged in to cannot see it')
})

test("a file's text survives the trip through base64 both ways, wrapped as GitHub wraps it", () => {
  const text = '{"org":"Café 家","email":"a@example.com"}\n'
  const wrapped = toBase64(text).replace(/.{60}/g, '$&\n')
  expect(fromBase64(`${wrapped}\n`)).toBe(text)
  // The listing and a file as the contents API answered them on 2026-10-05.
  expect(fileOf({ type: 'file', encoding: 'base64', content: 'eyJwcm9iZSI6MX0K\n', sha: 'bd0cc4fe696e020d7191ef0e308ae66788c994bf' }, 'probe/p.json')).toEqual({ ok: true, value: { text: '{"probe":1}\n', sha: 'bd0cc4fe696e020d7191ef0e308ae66788c994bf' } })
  expect(fileOf([], 'readings')).toMatchObject({ ok: false, kind: 'not-a-file' })
  expect(entriesOf([{ name: 'p.json', sha: 'bd0c', size: 12, type: 'file' }])).toEqual({ ok: true, value: [{ name: 'p.json', type: 'file', sha: 'bd0c' }] })
  expect(entriesOf({ message: 'x' })).toMatchObject({ ok: false, kind: 'not-a-folder' })
})

test('a write carries the sha it was read at, none for a new file, and the repository is only ever owner/name', () => {
  expect(JSON.parse(putBody('x', 'abc', 'Readings from m'))).toEqual({ message: 'Readings from m', content: 'eA==', sha: 'abc' })
  expect(JSON.parse(putBody('x', undefined, 'Readings from m'))).toEqual({ message: 'Readings from m', content: 'eA==' })
  expect(shaAfterPut({ content: { sha: 'def' } })).toBe('def')
  expect(contentsPath('o/r', 'readings/Dans MacBook.json')).toBe('repos/o/r/contents/readings/Dans%20MacBook.json')
  expect(isRepoName('danwright32/account-room-readings')).toBe(true)
  expect(isRepoName('../user')).toBe(false)
  expect(isRepoName('o/..')).toBe(false)
  expect(isRepoName('o/r/../../user')).toBe(false)
  expect(isRepoName('')).toBe(false)
})

// `gh api --include` framing as measured on 2026-11-30: the status line ends in a bare newline,
// each header in CRLF, and a blank CRLF line comes before the body. A 304 has no body and exits 1.
const HEAD_200 = 'HTTP/2.0 200 OK\nAccess-Control-Allow-Origin: *\r\nEtag: "993a62a5"\r\nX-Ratelimit-Used: 601\r\n\r\n[{"name":"a.json","type":"file","sha":"s1"}]'
const HEAD_304 = 'HTTP/2.0 304 Not Modified\nEtag: "993a62a5"\r\nX-Ratelimit-Used: 603\r\n\r\n'

test("an included answer's status, ETag and body are read apart, and output with no status line is not taken as one", () => {
  expect(headedOf(HEAD_200)).toEqual({ status: 200, etag: '"993a62a5"', body: '[{"name":"a.json","type":"file","sha":"s1"}]' })
  expect(headedOf(HEAD_304)).toEqual({ status: 304, etag: '"993a62a5"', body: '' })
  expect(headedOf('[{"name":"a.json"}]')).toBeUndefined()
  expect(headedOf('')).toBeUndefined()
})
