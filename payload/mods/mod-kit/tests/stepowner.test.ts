import { expect } from 'claude-code/testing'
import { test } from './hang-ceiling.ts'
import { handedElsewhere, holderOf, namedElsewhere, pinnedHere, sameStep, standsDown, type Holder, type OwnedStep } from '../hooks/stepowner.ts'

// #4593: the one reader of which live session's card holds a step, so no session is asked to pin,
// or shows, a step another session's card holds.

const EDIT: OwnedStep = { title: 'Approve the Vercel env edit', url: 'https://vercel.com/team/app/settings/environment-variables' }
const SECRET: OwnedStep = { title: 'Paste the webhook secret', url: 'https://dash.example.com/hooks', value: 'whsec_REDACTED' }
const OTHER: Holder = { session: '9f3c2a1b-0000-4000-8000-000000000002', project: '/w/app', steps: [EDIT, SECRET] }

test('two steps with the same title and the same link are the same step, whatever their case and spacing', () => {
  expect(sameStep({ title: 'Approve the  Vercel env edit', url: 'https://Vercel.com/team/app/settings/environment-variables/' }, EDIT)).toBe(true)
})

test('the same title at a different place is a different step', () => {
  expect(sameStep({ title: 'Approve the Vercel env edit', url: 'https://vercel.com/other' }, EDIT)).toBe(false)
})

test('the same link and the same value to paste are the same step under any title', () => {
  expect(sameStep({ title: 'Set the secret', url: 'https://dash.example.com/hooks', value: 'whsec_REDACTED' }, SECRET)).toBe(true)
})

test('the same link with no value on either side and another title is a different step: two settings on one page', () => {
  expect(sameStep({ title: 'Turn on previews', url: 'https://vercel.com/team/app/settings/environment-variables' }, EDIT)).toBe(false)
})

test('holderOf names the live session whose card holds the step, and none for a step nobody holds', () => {
  expect(holderOf([OTHER], { title: 'Approve the Vercel env edit', url: 'https://vercel.com/team/app/settings/environment-variables' })?.session).toBe(OTHER.session)
  expect(holderOf([OTHER], { title: 'Something else', location: 'Finder' })).toBeUndefined()
})

test('a reply naming another session as the owner hands the step there', () => {
  expect(handedElsewhere("Waiting on the Vercel env edit, which the other session's card holds.")).toBe(true)
  expect(handedElsewhere('That step is owned by another session, which pinned it.')).toBe(true)
  expect(handedElsewhere('The orchestrating session holds that step on its card.')).toBe(true)
  expect(handedElsewhere('Session 9f3c2a1b has it pinned.')).toBe(true)
})

test('a reply that only says no other session holds the step does not hand it there', () => {
  expect(handedElsewhere("Waiting on you to approve the edit; it is not on another session's card.")).toBe(false)
  expect(handedElsewhere('Waiting on you to approve the edit in this session.')).toBe(false)
})

test('a reply naming a held step by its link or its title names it elsewhere', () => {
  expect(namedElsewhere([OTHER], 'Waiting on the edit at https://vercel.com/team/app/settings/environment-variables.')?.holder.session).toBe(OTHER.session)
  expect(namedElsewhere([OTHER], 'Still waiting on you to approve the vercel env edit.')?.step.title).toBe('Approve the Vercel env edit')
  expect(namedElsewhere([OTHER], 'Waiting on you to rotate the API key.')).toBeUndefined()
})

test('standsDown reads only the paragraph holding the phrase, so a step of this session elsewhere in the reply still draws its ask', () => {
  const text = "Waiting on the Vercel env edit, which the other session's card holds.\n\nSeparately, the migration command is waiting on you."
  expect(standsDown([], text, 'Waiting on')).toMatch(/hands it to another session/)
  expect(standsDown([], text, 'waiting on you')).toBeNull()
})

test('standsDown names the session whose card holds a step the paragraph names', () => {
  expect(standsDown([OTHER], 'Still waiting on you to approve the Vercel env edit.', 'waiting on you')).toContain(OTHER.session)
})

test('a step of this session nobody else holds does not stand down (the control)', () => {
  expect(standsDown([OTHER], 'The one thing still waiting on you is the migration command.', 'waiting on you')).toBeNull()
})

test("pinnedHere tells a step this session pinned from another session's, and says when it cannot tell", () => {
  expect(pinnedHere({ pinnedBy: 's1' }, 's1')).toBe('own')
  expect(pinnedHere({ pinnedBy: 's2' }, 's1')).toBe('other')
  expect(pinnedHere({}, 's1')).toBe('unknown')
  expect(pinnedHere({ pinnedBy: 's1' }, undefined)).toBe('unknown')
})
