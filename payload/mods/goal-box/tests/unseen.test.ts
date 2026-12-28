import { expect } from 'claude-code/testing'
import { test } from './mod-kit/tests/hang-ceiling.ts'
import { notCountedSays, repoNotFound, unseenByAll } from '../hooks/box.ts'

const NOT_FOUND = { exitCode: 1, stdout: '', stderr: "GraphQL: Could not resolve to a Repository with the name 'other/x'. (repository)" }
const NO_NETWORK = { exitCode: 1, stdout: '', stderr: 'error connecting to api.github.com' }
const NO_PULL_REQUEST = { exitCode: 1, stdout: '', stderr: 'GraphQL: Could not resolve to a PullRequest with the number of 5. (repository.pullRequest)' }

test("GitHub's answer that a repository cannot be found is told from every other failure (#5882)", async () => {
  expect(repoNotFound(NOT_FOUND)).toBe(true)
  expect(repoNotFound(NO_NETWORK)).toBe(false)
  expect(repoNotFound(NO_PULL_REQUEST)).toBe(false)
  expect(repoNotFound({ stderr: '' })).toBe(false)
})

test('a repository is unseen only when every account asked said it cannot be found (#5882)', async () => {
  expect(unseenByAll([NOT_FOUND])).toBe(true)
  expect(unseenByAll([NOT_FOUND, NOT_FOUND, NOT_FOUND])).toBe(true)
  expect(unseenByAll([NOT_FOUND, NO_NETWORK])).toBe(false)
  expect(unseenByAll([NO_NETWORK, NOT_FOUND])).toBe(false)
  expect(unseenByAll([NO_NETWORK])).toBe(false)
})

test('no account asked at all is never every account saying the repository cannot be found (#5882)', async () => {
  expect(unseenByAll([])).toBe(false)
})

test('the line names each pull request not counted and claims neither that the repository is gone nor that it is private (#5882)', async () => {
  expect(notCountedSays('other/x', [5])).toBe(
    'other/x#5 is not counted as still open: GitHub cannot find the repository other/x as any account it was asked as, so either it does not exist or no signed in account can see it.',
  )
  expect(notCountedSays('acme/widget', [7, 9])).toBe(
    'acme/widget#7 and acme/widget#9 are not counted as still open: GitHub cannot find the repository acme/widget as any account it was asked as, so either it does not exist or no signed in account can see it.',
  )
})
