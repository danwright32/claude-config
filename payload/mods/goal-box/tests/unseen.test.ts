import { expect } from 'claude-code/testing'
import { test } from './mod-kit/tests/hang-ceiling.ts'
import { notCountedSays, repoNotFound, unaskedSays, unseenByAll } from '../hooks/box.ts'

const NOT_FOUND = { exitCode: 1, stdout: '', stderr: "GraphQL: Could not resolve to a Repository with the name 'other/x'. (repository)" }
const NO_NETWORK = { exitCode: 1, stdout: '', stderr: 'error connecting to api.github.com' }
const NO_PULL_REQUEST = { exitCode: 1, stdout: '', stderr: 'GraphQL: Could not resolve to a PullRequest with the number of 5. (repository.pullRequest)' }

test("GitHub's answer that a repository cannot be found is told from every other failure (#5882)", async () => {
  expect(repoNotFound(NOT_FOUND)).toBe(true)
  expect(repoNotFound(NO_NETWORK)).toBe(false)
  expect(repoNotFound(NO_PULL_REQUEST)).toBe(false)
  expect(repoNotFound({ stderr: '' })).toBe(false)
})

const ALL_ASKED = { list: 'read' as const, named: ['dan-personal', 'dan-work'], asked: ['dan-personal', 'dan-work'], tokenUnread: [], tokenEmpty: [] }

test('a repository is unseen only when every account gh lists was asked and each answer said it cannot be found (#5882)', async () => {
  expect(unseenByAll({ failures: [NOT_FOUND, NOT_FOUND, NOT_FOUND], accounts: ALL_ASKED })).toBe(true)
  expect(unseenByAll({ failures: [NOT_FOUND, NOT_FOUND, NO_NETWORK], accounts: ALL_ASKED })).toBe(false)
  expect(unseenByAll({ failures: [NO_NETWORK, NOT_FOUND, NOT_FOUND], accounts: ALL_ASKED })).toBe(false)
  expect(unseenByAll({ failures: [NO_NETWORK] })).toBe(false)
})

test('no account asked at all is never every account saying the repository cannot be found (#5882)', async () => {
  expect(unseenByAll({ failures: [], accounts: ALL_ASKED })).toBe(false)
  expect(unseenByAll({ failures: [] })).toBe(false)
})

test('an account that could not be asked, a list that could not be read and a list naming no account each keep the repository counted (#5882)', async () => {
  expect(unseenByAll({ failures: [NOT_FOUND, NOT_FOUND], accounts: { ...ALL_ASKED, asked: ['dan-personal'], tokenUnread: ['dan-work'] } })).toBe(false)
  expect(unseenByAll({ failures: [NOT_FOUND, NOT_FOUND], accounts: { ...ALL_ASKED, asked: ['dan-personal'], tokenEmpty: ['dan-work'] } })).toBe(false)
  expect(unseenByAll({ failures: [NOT_FOUND, NOT_FOUND], accounts: { ...ALL_ASKED, asked: ['dan-personal'] } })).toBe(false)
  expect(unseenByAll({ failures: [NOT_FOUND], accounts: { list: 'unread', named: [], asked: [], tokenUnread: [], tokenEmpty: [] } })).toBe(false)
  expect(unseenByAll({ failures: [NOT_FOUND], accounts: { list: 'read', named: [], asked: [], tokenUnread: [], tokenEmpty: [] } })).toBe(false)
  expect(unseenByAll({ failures: [NOT_FOUND] })).toBe(false)
})

test('the hold names each account that could not be asked and why, or that the list of accounts was not read or was empty (#5882)', async () => {
  expect(unaskedSays({ ...ALL_ASKED, asked: [], tokenUnread: ['dan-personal'], tokenEmpty: ['dan-work'] })).toBe(
    'GitHub cannot find the repository as the accounts it was asked as, but not every account could be asked: dan-personal (gh could not read its token), dan-work (gh gave no token for it)',
  )
  expect(unaskedSays({ ...ALL_ASKED, asked: ['dan-personal'] })).toBe('GitHub cannot find the repository as the accounts it was asked as, but not every account could be asked: dan-work (it was not reached)')
  expect(unaskedSays({ list: 'unread', named: [], asked: [], tokenUnread: [], tokenEmpty: [] })).toBe(
    'GitHub cannot find the repository as the active account, and gh could not list the accounts it is logged in to, so no other account was asked',
  )
  expect(unaskedSays({ list: 'read', named: [], asked: [], tokenUnread: [], tokenEmpty: [] })).toBe(
    'GitHub cannot find the repository as the active account, and gh listed no account it is logged in to, so no other account was asked',
  )
  expect(unaskedSays(undefined)).toBe('GitHub cannot find the repository as the active account, and the accounts gh is logged in to were not listed, so no other account was asked')
})

test('the line names each pull request not counted and claims neither that the repository is gone nor that it is private (#5882)', async () => {
  expect(notCountedSays('other/x', [5])).toBe(
    'other/x#5 is not counted as still open: GitHub cannot find the repository other/x as any account it was asked as, so either it does not exist or no signed in account can see it.',
  )
  expect(notCountedSays('acme/widget', [7, 9])).toBe(
    'acme/widget#7 and acme/widget#9 are not counted as still open: GitHub cannot find the repository acme/widget as any account it was asked as, so either it does not exist or no signed in account can see it.',
  )
})
