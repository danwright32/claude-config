import { expect } from 'claude-code/testing'
import { test } from './mod-kit/tests/hang-ceiling.ts'
import { LEAVE_TOOL, leftAsIsOf, openPrSays, openPrsOf } from '../hooks/box.ts'

// The rule for an open pull request and Dan's choice to leave it open (#4197), apart from the
// session: how the record is read, and what the box says of each open pull request by mod-kit's one
// rule for it. register.test.ts drives the same through the mod, and
// tests/test-goal-box-left-open-record.sh holds the reading to scope modes' own record.

const HEAD = 'a1b2c3d4e5f60718293a4b5c6d7e8f9012345678'
const PUSHED = 'ffeeddccbbaa99887766554433221100ffeeddcc'
const REPO = 'danwright32/overture'
const PLAIN = `${REPO}#4694 is still open: merge it, close it if it is not part of this work, or, if it has to stay open after this session, call ${LEAVE_TOOL} so Dan can choose to leave it open, then call this again`
const LEFT = { left: `${REPO}#4694 is still open: Dan chose to leave it open at a1b2c3d` }

test('the tool the refusal names is scope modes\' own, as a session calls it (#4197)', async () => {
  expect(LEAVE_TOOL).toBe('mcp__scope-modes__leave_pr_open')
})

const CASES: [string, { head?: string }, unknown, { hold: string } | { left: string }][] = [
  ['no choice of his on record holds the box, naming the way through', { head: HEAD }, [], { hold: PLAIN }],
  ['no record at all (scope modes not loaded) holds the box the same way', { head: HEAD }, undefined, { hold: PLAIN }],
  ['his choice at the commit it is on now settles it', { head: HEAD }, [{ repo: REPO, number: 4694, head: HEAD, why: 'w' }], LEFT],
  ["his choice recorded with the repository's real capitals settles it: GitHub's names are one name in any case", { head: HEAD }, [{ repo: 'DanWright32/Overture', number: 4694, head: HEAD, why: 'w' }], LEFT],
  [
    'a commit pushed after he chose holds the box again, saying both commits',
    { head: PUSHED },
    [{ repo: 'DanWright32/Overture', number: 4694, head: HEAD, why: 'w' }],
    { hold: `${REPO}#4694 is still open, and was pushed to after Dan chose to leave it open at a1b2c3d (it is now at ffeeddc): merge it, or call ${LEAVE_TOOL} again so he can choose at the new commit, then call this again` },
  ],
  [
    'a recorded commit that is only the start of the one it is on now is another commit',
    { head: HEAD },
    [{ repo: REPO, number: 4694, head: HEAD.slice(0, 7), why: 'w' }],
    { hold: `${REPO}#4694 is still open, and was pushed to after Dan chose to leave it open at a1b2c3d (it is now at a1b2c3d): merge it, or call ${LEAVE_TOOL} again so he can choose at the new commit, then call this again` },
  ],
  ['his choice about another pull request of the repository settles nothing here', { head: HEAD }, [{ repo: REPO, number: 4695, head: HEAD, why: 'w' }], { hold: PLAIN }],
  ['his choice about the same number in another repository settles nothing here', { head: HEAD }, [{ repo: 'danwright32/overture-docs', number: 4694, head: HEAD, why: 'w' }], { hold: PLAIN }],
  ['a repository whose name only starts the same is another repository', { head: HEAD }, [{ repo: 'danwright32/overtur', number: 4694, head: HEAD, why: 'w' }], { hold: PLAIN }],
  ['his choice to leave it closed is no choice about it once it is open again', { head: HEAD }, [{ repo: REPO, number: 4694, closed: true, why: 'w' }], { hold: PLAIN }],
  ['a record marked closed that also carries a commit is still a choice to leave it closed', { head: HEAD }, [{ repo: REPO, number: 4694, closed: true, head: HEAD, why: 'w' }], { hold: PLAIN }],
  [
    'with no commit from GitHub, whether it was pushed to since is not known, and it holds the box',
    {},
    [{ repo: REPO, number: 4694, head: HEAD, why: 'w' }],
    { hold: `${REPO}#4694 is still open, and GitHub gave no commit for it, so whether it was pushed to after Dan chose to leave it open at a1b2c3d is not known` },
  ],
  ['a record that is not a list settles nothing', { head: HEAD }, { repo: REPO, number: 4694, head: HEAD }, { hold: PLAIN }],
  ['a record whose number is text settles nothing', { head: HEAD }, [{ repo: REPO, number: '4694', head: HEAD, why: 'w' }], { hold: PLAIN }],
  ['a record with no commit settles nothing', { head: HEAD }, [{ repo: REPO, number: 4694, head: '', why: 'w' }], { hold: PLAIN }],
  ['a record with no repository settles nothing', { head: HEAD }, [{ number: 4694, head: HEAD, why: 'w' }, null, 'x'], { hold: PLAIN }],
]
for (const [what, pr, record, says] of CASES)
  test(`an open pull request: ${what} (#4197)`, async () => {
    expect(openPrSays(REPO, { number: 4694, ...pr }, leftAsIsOf(record))).toEqual(says)
  })

test("GitHub's list of open pull requests is read to each one's number and commit, and anything else is refused (#4197)", async () => {
  expect(openPrsOf([{ number: 4694, headRefOid: HEAD }, { number: 4700 }, { number: 4701, headRefOid: '' }, { headRefOid: HEAD }, null])).toEqual([{ number: 4694, head: HEAD }, { number: 4700 }, { number: 4701 }])
  expect(() => openPrsOf({ number: 4694 })).toThrow('gh answered something that is not a list')
})
