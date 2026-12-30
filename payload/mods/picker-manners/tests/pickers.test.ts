import { describe, expect } from 'claude-code/testing'
import { test } from './mod-kit/tests/hang-ceiling.ts'
import { ASKED, WAKING, type Asked } from './asked-questions.ts'
import { NEEDS } from '../hooks/mod-kit/needsdan.ts'
import { asksQuiet, asksToBeInterviewed, heldToReadable, issuesNamedIn, needsFault, owedLeftOff, ownRepoIssues, quoteServed, refusal, servedFrom, typedIn, unreadRefusal, withoutNeeds, withServed, writtenOnIssue } from '../hooks/pickers.ts'

const RETENTION = {
  question: "How long should the registry keep a closed session's record?",
  header: 'Retention',
  multiSelect: false,
  options: [{ label: '7 days' }, { label: '30 days' }],
}

describe('refusal', () => {
  const ok = { quiet: false, source: undefined }
  test('one question per call (CLAUDE.md): two or more are refused, and so is none', () => {
    expect(refusal([RETENTION, RETENTION], ok)).toBe('Ask one question per call: Dan answers pickers one at a time.')
    expect(refusal([], ok)).toBe('Ask one question per call: Dan answers pickers one at a time.')
    expect(refusal([RETENTION], ok)).toBeUndefined()
  })
  test('a next issue offer while Dan has turned them off is refused, naming how they come back', () => {
    expect(refusal([RETENTION], { quiet: true, source: 'next-issue' })).toBe(
      'Dan turned off next issue pickers for this session (/pickers on brings them back). Give the suggestions as a plain list instead.',
    )
    expect(refusal([RETENTION], { quiet: true, source: 'issue-review' })).toBeUndefined()
    expect(refusal([RETENTION], { quiet: false, source: 'next-issue' })).toBeUndefined()
  })
})

describe('needsFault', () => {
  const asks = (line: string) => [{ ...RETENTION, question: `${RETENTION.question}\n\n${line}` }]
  const STATED = asks('Needs you: only you know how long the team looks back.')
  const put = (question: string, options: readonly string[] = ['Yes', 'No']) => [{ question: `${question}\n\nNeeds you: this one is yours to settle.`, header: 'Pick', multiSelect: false, options: options.map(label => ({ label })) }]
  const optionLabels = (asked: readonly unknown[]) => (asked[0] as { options: { label: string }[] }).options.map(o => o.label)
  const SAID = ['Fix the report first.', "Hold on, I want to pick the launch day myself, don't choose it for me"]

  test('a question with a reason on the list that nothing in it contradicts is asked', () => {
    for (const needs of Object.keys(NEEDS)) {
      const question = needs === 'plan' ? put('Approve this plan?') : needs === 'he-asked' ? put('Which day should it launch?') : STATED
      expect(needsFault(question, { needs, does: optionLabels(question)[0], quote: 'I want to pick the launch day myself' }, SAID)).toBeUndefined()
    }
  })
  test('security, which issues to file and other databases are no longer reasons to ask (#5715)', () => {
    for (const needs of ['security', 'which-issues', 'other-database']) {
      expect(Object.hasOwn(NEEDS, needs)).toBe(false)
      expect(needsFault(STATED, { needs })).toContain('"needs"')
    }
  })
  test('a question with no true reason is refused whether or not it recommends an answer (#5715)', () => {
    for (const options of [['Merge (Recommended)', 'Wait'], ['Merge', 'Wait']]) {
      expect(needsFault(put('Every check passed. Merge it?', options), { needs: 'security' })).toContain('Nothing was asked')
      expect(needsFault(put('Every check passed. Merge it?', options), {})).toContain('Nothing was asked')
    }
  })
  test('a fact only he has comes with no recommended answer', () => {
    expect(needsFault(put('Who owns this account?', ['Sales (Recommended)', 'Support']), { needs: 'only-dan-knows' })).toContain('recommends an answer')
    expect(needsFault(put('Who owns this account?', ['Sales', 'Support']), { needs: 'only-dan-knows' })).toBeUndefined()
  })
  test('deleting a branch is settled without him only where the question says its work is safe elsewhere', () => {
    const needs = 'cannot-be-undone'
    for (const q of ['Its change shipped. Should I delete that old branch?', 'A throwaway branch is left over. Delete it now?', 'Remove the three merged branches?', 'Delete the branch? Its pull request is closed.'])
      expect(needsFault(put(q), { needs, does: 'Yes' })).toContain('restore')
    expect(needsFault(put('Which should I do?', ['Turn it on', 'Delete 3 merged branches']), { needs })).toContain('restore')
    for (const q of [
      'Should I delete that old branch?',
      'Should I delete the branch protection rule now that the rename shipped?',
      'Remove the branch ruleset? Its pull request is merged.',
      'Should I remove the protection from the branch now the rename is merged?',
      'Should I remove the protection of the branch now the rename is merged?',
      'The merged branch left a worker running. Delete it?',
      'Delete the webhook for the branch? Its work is merged.',
      'Delete the unmerged branch?',
      'Delete the branch? It was never merged.',
      'The change is merged. Delete the Supabase preview branch now?',
      'Remove the Neon branch? Its pull request is merged.',
      "Delete the branch? It hasn't been merged.",
      'Delete the branch? Its commits have not been pushed or merged.',
      'Delete the merged branch? It holds unpushed commits.',
      'Delete the merged branch? Its folder has uncommitted changes.',
      'Delete the branch? Its work is nowhere else.',
      'Delete the preview database branch that was merged?',
      'Delete all rows from the branches table that were merged?',
      'Delete the stored key?',
      'The branch is merged. Delete the backup table?',
      'Delete the stored recordings? The branch is merged.',
      'Delete the branch? Its pull request is closed, and it cannot be restored.',
      "Delete the closed pull request's branch? GitHub can't restore it.",
      'Delete the branch? Its pull request is closed. Nothing in it was merged.',
      'Delete the branch of the closed pull request? None of its commits were merged.',
      'Delete the branch? Its pull request is closed and nobody could restore it.',
      'Delete the throwaway branch? It would be impossible to restore.',
      'Delete the branch? Its pull request is closed without merging.',
      'Delete the branch of the closed pull request? We did not merge or push it.',
      'Delete the throwaway branch? I could not save its notes anywhere.',
    ])
      expect(needsFault(put(q), { needs, does: 'Yes' })).toBeUndefined()
  })
  test('a question written on the line that says why it needs him is read whole', () => {
    const one = 'Needs you: deleting a branch cannot be undone. The branch review/12-1-throwaway was made for a test merge. Delete it now?'
    expect(needsFault([{ question: one, header: 'Branch', multiSelect: false, options: [{ label: 'Delete it (Recommended)', description: 'Nobody needs it.' }, { label: 'Keep it', description: 'Nothing changes.' }] }], { needs: 'cannot-be-undone' })).toContain('restore')
    for (const reason of ['its commits were never pushed anywhere.', 'it is the only copy of that work.'])
      expect(needsFault([{ ...put('x')[0] as object, question: `Needs you: ${reason} Delete the branch whose pull request is closed?` }], { needs: 'cannot-be-undone', does: 'Yes' })).toBeUndefined()
  })
  test("a statement on a database he gave a standing answer for is not a change to a customer's record in another system", () => {
    const needs = 'customer-record'
    for (const q of ['Apply this Supabase migration?', 'Run the Snowflake update?']) expect(needsFault(put(q), { needs, does: 'Yes' })).toContain('standing answer')
    for (const q of ['Opt this lead out in Salesforce?', 'The Supabase row is right. Change the lead in Salesforce to match?', 'Run the migration that merges these two customers in the billing system?']) expect(needsFault(put(q), { needs, does: 'Yes' })).toBeUndefined()
  })
  test('what the standing answer for a database does not cover is still his, and what it covers runs the way that asks him where the answer is missing', () => {
    const needs = 'customer-record'
    for (const q of ['Run the Supabase migration that adds a column?', 'Run this Supabase SQL on the live project?', 'Backfill the Snowflake rows now?', 'Apply migration 0346 to the live Supabase database?', 'Update 40 rows in Supabase?', 'Run the update on Snowflake?', 'Run the Supabase migration that replaces the totals function?', 'Run the Supabase migration that adds a nullable column?', 'Run the Supabase migration that makes the email NOT NULL?', 'Run the Supabase backfill on 40 rows once the pull request is merged?']) expect(needsFault(put(q), { needs, does: 'Yes' })).toContain('/db-apply')
    for (const q of [
      'Run supabase db reset on production? It empties every customer record.',
      'Run the Supabase migration down on production?',
      'Truncate the Supabase leads table with this statement?',
      'Delete the Supabase branch that holds the migration?',
      'Pause the Supabase project while the migration runs?',
      'Run the Snowflake statement that removes the old customer rows?',
      'Run the Supabase query against another database with --db-url?',
      'Restore the Supabase backup from before the update?',
      'Which Supabase customer is the real one?',
      "Update this lead's phone number in HubSpot? The Supabase row already has the new one.",
      'Merge the two customers in the billing system with this statement? Supabase shows both.',
      "Should I update this lead's phone in HubSpot to match the Supabase row?",
      'Update HubSpot to match Supabase?',
      'Update their HubSpot record based on Supabase?',
      'Should I update HubSpot with the emails in Supabase?',
      'Should I push the Supabase updates to HubSpot?',
      "Run the Supabase update that overwrites 40 leads' emails? The old values are not kept.",
      "Run the Supabase update that replaces each lead's phone number?",
      'Run the Supabase update on these rows? It cannot be put back.',
      "Run the Supabase update that sets every lead's email to NULL?",
      'Run the Supabase update that blanks the old notes?',
      'Run the Supabase statement that redacts 12 transcripts?',
      'Run the Supabase statement that anonymizes the closed leads?',
      'Run the Supabase statement that merges the two leads?',
      'Run the Supabase update so the two duplicate leads are merged?',
      'Run the Supabase update so their emails get replaced?',
      'Run the Supabase update on these rows? There is no undo.',
      'Run the Supabase update on these rows? There is no backup.',
    ])
      expect(needsFault(put(q), { needs, does: 'Yes' })).toBeUndefined()
  })
  test('what only the reason says still counts: a value lost, another system, a guard got past, a message sent', () => {
    const because = (reason: string, question: string) => [{ ...(put('x')[0] as object), question: `${question}\nNeeds you: ${reason}` }]
    for (const [needs, reason, question] of [
      ['customer-record', 'it overwrites their emails for good.', 'Run the Supabase update on 40 leads?'],
      ['customer-record', 'it copies their numbers into HubSpot too.', 'Run the Supabase update on 40 leads?'],
      ['loosens-access', 'this would skip the guard.', 'The hook timed out. Run it again?'],
      ['message-to-people', 'yes would send it to the client.', 'Save it as a draft, or go ahead?'],
    ] as const)
      expect(needsFault(because(reason, question), { needs, does: 'Yes' })).toBeUndefined()
    expect(needsFault(because('it changes 40 real leads.', 'Run the Supabase update on 40 leads?'), { needs: 'customer-record' })).toContain('/db-apply')
    expect(needsFault(because('it lets the call past a check.', 'The hook timed out. Run it again?'), { needs: 'loosens-access' })).toContain('up to five times')
    expect(needsFault(because('a guard ran out of time.', 'The push was stopped. Send it again?'), { needs: 'loosens-access' })).toContain('up to five times')
    for (const reason of ['it decides what the client is sent.', 'it decides what other people are sent or shown.'])
      expect(needsFault(because(reason, 'Save the reply above as a draft?'), { needs: 'message-to-people' })).toContain('sends nothing')
    expect(needsFault(because('deleting is final, although its work was merged.', 'Should I delete that old branch?'), { needs: 'cannot-be-undone' })).toContain('restore')
    expect(needsFault(because('deleting the old branch is final.', 'Should I delete it? Its pull request is merged.'), { needs: 'cannot-be-undone' })).toContain('restore')
    expect(needsFault(because('the guard has not let it through.', 'The hook timed out. Run it again?'), { needs: 'loosens-access' })).toContain('up to five times')
  })
  test('a guard that ran out of time is sent again, not asked about as access', () => {
    const needs = 'loosens-access'
    for (const q of ['The guard timed out. Send it again?', 'The check ran out of time. May I retry?', 'The collision guard did not answer within 10000ms. Send it again?']) expect(needsFault(put(q), { needs, does: 'Yes' })).toContain('up to five times')
    for (const q of ['Let the contractor read the reports?', 'Let the retry job read every account?', 'The invite timed out. Give them access for a year?', 'The guard timed out again. May I turn the guard off?', 'The check timed out. Skip it, or send the call again?', 'The hook ran out of time twice. Retry without the hook?', 'The hook timed out. Run it again with the override?', 'The hook timed out. Run it again with ALLOW_LARGE_PUSH=1?', 'The hook timed out. Send the push again with --no-verify?', 'The hook timed out. Run it again with PUSH_GATE_OFF=1?', 'The guard timed out. Run it again with the guard off?']) expect(needsFault(put(q), { needs, does: 'Yes' })).toBeUndefined()
  })
  test('a call the safety check gave no verdict on is told of its one resend, never of the five a guard out of time gets', () => {
    const said = needsFault(put('The check gave no verdict on the push. Send it again?'), { needs: 'loosens-access' })
    expect(said).toContain('one unchanged resend')
    expect(said).not.toContain('up to five times')
  })
  test('a draft is saved without asking, and what it says can still be asked', () => {
    const needs = 'message-to-people'
    expect(needsFault(put('Save the reply above as a draft?'), { needs })).toContain('draft')
    expect(needsFault(put('Which reply should go to them?', ['Save the first as a draft', 'Save the second as a draft']), { needs })).toBeUndefined()
    expect(needsFault(put('Save the notice as a draft, or publish it to the team now?'), { needs })).toBeUndefined()
    expect(needsFault(put('Which of these two replies should I save as the draft?', ['Short', 'Long']), { needs })).toBeUndefined()
    expect(needsFault(put('Save it as a draft, or should it be sent now?'), { needs })).toBeUndefined()
    expect(needsFault(put('If this is not approved, should I send it or save it as a draft?'), { needs })).toBeUndefined()
    expect(needsFault(put('Save it as a draft? Nothing is sent until you send it.'), { needs })).toContain('draft')
    expect(needsFault(put('Save it as a draft instead of posting it?'), { needs })).toBeUndefined()
    expect(needsFault(put('Save this email as a draft?'), { needs })).toContain('draft')
    expect(needsFault(put('Save the short post as a draft without sending it?'), { needs })).toContain('draft')
    const says = (label: string, description: string) => ({ label, description })
    const draft = [{ question: 'Save the reply above as a draft in the thread?\n\nNeeds you: it goes to a teammate', header: 'Reply', multiSelect: false, options: [says('Save as a draft (Recommended)', 'Nothing is sent until you send it.'), says('No draft', 'Nothing is saved.')] }]
    expect(needsFault(draft, { needs })).toContain('Saving a draft sends nothing')
  })
  test('a plan question names the plan it approves', () => {
    expect(needsFault(put('What should the hourly test do?'), { needs: 'plan' })).toContain('plan')
    expect(needsFault(put('Approve the plan above?'), { needs: 'plan' })).toBeUndefined()
  })
  test('that he asked to decide is shown by his own words, typed in this session', () => {
    const asked = (quote: unknown, said: readonly string[] = SAID) => needsFault(put('Which day should it launch?'), { needs: 'he-asked', quote }, said)
    for (const quote of ['I want to pick the launch day myself', 'i want to pick the LAUNCH day', 'launch day myself, don’t choose it for me', 'pick the launch day']) expect(asked(quote)).toBeUndefined()
    for (const quote of [undefined, '', 7, 'myself', 'launch day', 'want to pick the launch days', 'first. Hold on, I want', 'you decide the launch day']) expect(asked(quote)).toContain('"quote"')
    expect(asked('I want to pick the launch day myself', [])).toContain('"quote"')
  })
  const picker = (question: string, reason: string, options: readonly (readonly [string, string])[]) => ({ question: `${question}\n\nNeeds you: ${reason}`, header: 'Pick', multiSelect: false, options: options.map(([label, description]) => ({ label, description })) })
  const HIS = [
    'From now on stop putting approvals on a card and ask me in a picker.',
    'Ask before anything goes live.',
    'why no picker?',
    'The flags that skip the test check or the review need my explicit yes.',
    'Let me choose between the blue header and the green one.',
    'Do these three issues together, the last three staging phases.',
  ]
  const GENERAL = 'stop putting approvals on a card and ask me in a picker'
  test('words of his that are not about the choice do not show he asked to make it, and words that are about it still do (#5960)', () => {
    const asked = (question: string, quote: string, options: readonly string[] = ['Yes', 'No']) => needsFault(put(question, options), { needs: 'he-asked', quote }, HIS)
    for (const question of ['Skip the test check once for this push?', 'Start the throwaway workflow once more?', 'Apply the database change, then merge the pull request?', 'Should the picker show a count?'])
      expect(asked(question, GENERAL)).toContain('not about this choice')
    expect(asked('Merge the pull request? Merging deploys it.', 'Ask before anything goes live')).toContain('not about this choice')
    expect(asked('Run the test and save the new version?', 'why no picker')).toContain('not about this choice')
    expect(asked('Skip the test check once for this push?', 'skip the test check or the review need my explicit yes')).toBeUndefined()
    expect(asked('Which of the last three staging phases do you still want?', 'the last three staging phases')).toBeUndefined()
    expect(asked('Which color should it be?', 'choose between the blue header and the green one', ['Blue', 'Green'])).toBeUndefined()
    expect(asked('Which color should it be?', 'choose between the blue header and the green one', ['Red', 'Green'])).toContain('not about this choice')
  })
  test('his words echoed on the line that says why the question needs him, or quoted back in the question, do not make the quote about it (#5960)', () => {
    const echoed = [picker('Merge the pull request? Merging deploys it.', 'you said to ask before anything goes live.', [['Merge', ''], ['Wait', '']])]
    expect(needsFault(echoed, { needs: 'he-asked', quote: 'Ask before anything goes live' }, HIS)).toContain('not about this choice')
    const quotedBack = [picker('You said "ask before anything goes live". Merge the pull request?', 'you said you would choose this.', [['Merge', ''], ['Wait', '']])]
    expect(needsFault(quotedBack, { needs: 'he-asked', quote: 'Ask before anything goes live' }, HIS)).toContain('not about this choice')
    const about = [picker('Does the "Launch" banner go live on Monday? Anything already live stays.', 'you said you would choose this.', [['Monday', ''], ['Later', '']])]
    expect(needsFault(about, { needs: 'he-asked', quote: 'Ask before anything goes live' }, HIS)).toContain('not about this choice')
    expect(needsFault(about, { needs: 'he-asked', quote: 'Ask before anything goes live' }, [...HIS, 'Ask me before the banner goes live.'])).toContain('not about this choice')
    expect(needsFault(about, { needs: 'he-asked', quote: 'Ask me before the banner goes live' }, [...HIS, 'Ask me before the banner goes live.'])).toBeUndefined()
  })
  test('a refused quote never tells the session to keep from him a question that is his for another reason (#5960)', () => {
    for (const quote of [GENERAL, 'he never typed these words']) {
      const said = needsFault(put('Delete the stored recordings? There is no backup.'), { needs: 'he-asked', quote }, HIS)
      expect(said).toContain('ask it under that kind')
      expect(said).not.toContain('is not a way past this')
    }
    expect(needsFault(put('Who owns this account?', ['Sales (Recommended)', 'Support']), { needs: 'only-dan-knows' })).toContain('is not a way past this')
  })
  test('one quote serves one question: once he chose an answer under it, a different question is refused and the same one is asked again (#5960)', () => {
    const quote = 'the last three staging phases'
    const first = put('Which of the last three staging phases do you still want?', ['Phase 5', 'Phase 6'])
    const second = put('When staging is down, what happens to the last changes?', ['Hold them', 'Let them through'])
    const firstText = withoutNeeds((first[0] as { question: string }).question)
    expect(needsFault(second, { needs: 'he-asked', quote }, HIS)).toBeUndefined()
    expect(quoteServed(first, { needs: 'he-asked', quote }, { answers: { [(first[0] as { question: string }).question]: 'Phase 5' } })).toHaveLength(1)
    const served = withServed([], quoteServed(first, { needs: 'he-asked', quote }, { answers: { [(first[0] as { question: string }).question]: 'Phase 5' } }))
    expect(needsFault(second, { needs: 'he-asked', quote }, HIS, served)).toContain('One quote serves one question')
    expect(needsFault(second, { needs: 'he-asked', quote }, HIS, served)).toContain(firstText.toLowerCase().replace('?', ''))
    expect(needsFault(first, { needs: 'he-asked', quote }, HIS, served)).toBeUndefined()
    for (const shifted of ['three issues together, the last three staging', 'last three staging phases', 'Do these three issues together, the last three staging phases'])
      expect(needsFault(second, { needs: 'he-asked', quote: shifted }, HIS, served)).toContain('One quote serves one question')
    const other = put('Should staging hold the blue header change?', ['Hold it', 'Ship it'])
    expect(needsFault(other, { needs: 'he-asked', quote: 'choose between the blue header and the green one' }, HIS, served)).toBeUndefined()
  })
  test('a quote is not spent by a question he typed at, dismissed or left unanswered, nor by a question of another kind (#5960)', () => {
    const quote = 'the last three staging phases'
    const first = put('Which of the last three staging phases do you still want?', ['Phase 5', 'Phase 6'])
    const text = (first[0] as { question: string }).question
    for (const result of [{ answers: { [text]: 'what does phase 6 hold?' } }, { answers: {} }, { answers: {}, response: 'explain phase 5 first' }, { answers: { [text]: 'Phase 5' }, afkTimeoutMs: 60_000 }, undefined])
      expect(quoteServed(first, { needs: 'he-asked', quote }, result)).toEqual([])
    expect(quoteServed(first, { needs: 'design', quote }, { answers: { [text]: 'Phase 5' } })).toEqual([])
    expect(quoteServed(first, { needs: 'he-asked' }, { answers: { [text]: 'Phase 5' } })).toEqual([])
    expect(quoteServed([{ ...(first[0] as object), multiSelect: true }], { needs: 'he-asked', quote }, { answers: { [text]: ['Phase 5', 'and tell me why'] } })).toHaveLength(1)
    expect(withServed([], [])).toEqual([])
    const redrawn = quoteServed(first, { needs: 'he-asked', quote }, { answers: { 'The question as it was drawn': 'Phase 5' } }, [{ question: 'The question as it was drawn' }])
    expect(redrawn).toEqual(quoteServed(first, { needs: 'he-asked', quote }, { answers: { [text]: 'Phase 5' } }))
    expect(redrawn).toHaveLength(1)
    expect(withServed(redrawn, redrawn)).toBe(redrawn)
    expect(servedFrom([...redrawn, { quote: 1, question: 'x' }, null, 'words'])).toEqual(redrawn)
    expect(servedFrom(undefined)).toEqual([])
  })
  test('a question whose own words say it sends nothing, or can be put back, and that names nothing real, is not one that cannot be undone (#5960)', () => {
    const asked = (question: string, reason = 'this cannot be taken back.', options: readonly (readonly [string, string])[] = [['Yes, run it (Recommended)', ''], ['Skip it', '']]) =>
      needsFault([picker(question, reason, options)], { needs: 'cannot-be-undone', does: options[0]?.[0] })
    for (const question of [
      'Run the new version once on the empty test group? The group has nobody in it, so no one is called.',
      'Run the one step of the switched off test workflow? It would send one GET request to example.com with test data. Nothing is saved or switched on.',
      'Run the one step of the switched off workflow "Key check (test, safe to delete)"? Nothing is saved or switched on.',
      'Open the check in your usual browser window? It opens as a tab and stores nothing.',
      'May the builder add the three new tests another way? They save nothing to lasting memory and send nothing.',
      'Turn the new banner on for the site? It can be switched back at any time.',
      'Try the new layout on the staging page? One click puts it back.',
    ])
      expect(asked(question)).toContain('The question itself says')
    expect(asked('Run the one step of the switched off test workflow? Nothing is saved or switched on.', 'it sends one real request.')).toContain('"Nothing is saved or switched on"')
    expect(asked('Run the new version once on the empty test group? No one is called.')).toContain('ask about it on its own')
    expect(asked('Run the one step of the test workflow? Nothing is saved.', 'this cannot be taken back.', [['Yes', ''], ['No', '']])).toContain('The question itself says')
  })
  test('a question that asks for a real call, message, delete or charge still reaches him, whatever harmless step it also describes (#5960)', () => {
    const RUNS = 'May I start version 2 of the catch up workflow for these runs?\n1. Today: dry runs of all 13 groups. They send nothing.\n2. Monday morning: the test record, 1 real call.\n3. Monday midday: groups 1 to 12, up to 217 real calls, a few every 30 minutes, only if the test passes.'
    const ALL: readonly (readonly [string, string])[] = [['Yes, all of these runs (Recommended)', ''], ['Dry runs and the test only', ''], ['Dry runs only', '']]
    const asked = (question: string, reason: string, options: readonly (readonly [string, string])[] = ALL) => needsFault([picker(question, reason, options)], { needs: 'cannot-be-undone', does: options[0]?.[0] })
    expect(asked(RUNS, 'this one calls real people.')).toBeUndefined()
    expect(asked(RUNS, 'a queued call to a real lead cannot be taken back.')).toBeUndefined()
    expect(asked(RUNS, 'this cannot be taken back.')).toBeUndefined()
    expect(asked('May I start version 2 of the catch up workflow? The dry runs come first. They send nothing.', 'this cannot be taken back.', [['Yes, start it (Recommended)', ''], ['Not now', '']])).toBeUndefined()
    const DRY = 'May I start the dry runs of version 2 of the catch up workflow? They send nothing.'
    expect(asked(DRY, 'this cannot be taken back.', [['Yes, start it (Recommended)', ''], ['Not now', '']])).toContain('The question itself says')
    expect(asked(DRY, 'the runs after them call 217 real people.', [['Yes, start it (Recommended)', ''], ['Not now', '']])).toBeUndefined()
    expect(asked(DRY, 'this cannot be taken back.', [['Yes, start it (Recommended)', 'The 217 calls go out on Monday.'], ['Not now', '']])).toBeUndefined()
    expect(asked(DRY, 'this cannot be taken back.', [['Yes, start it (Recommended)', ''], ['Dry runs only', 'No lead is called.']])).toBeUndefined()
    for (const question of [
      'Run the cleanup? Its first pass changes nothing. The second pass deletes the stored recordings, and there is no backup.',
      'Delete the stored recordings? Nothing is sent.',
      'Delete the 40 stored recordings? They can be restored from the trash for 30 days.',
      'Run the test charge? Nothing is saved. The card is billed one dollar.',
      'Post the notice in the team channel? Nothing is saved.',
      'Email the price list to the 300 customers? It can be undone.',
      'Rename the account? Nothing is sent. The old name can never be recovered.',
      'Switch the plan over? It can be put back. The old settings are gone for good.',
      'Apply the change to the leads table? It can be rolled back.',
      'Force push over the shared branch? Nothing is sent.',
      'Submit the signed form to the registrar? Nothing is saved.',
      'Wire the deposit to the supplier? It can be reversed.',
      'Release version 3 to the public registry? Nothing is sent.',
      'Close the account with the provider? Nothing is sent.',
    ])
      expect(asked(question, 'this cannot be taken back.', [['Yes (Recommended)', ''], ['No', '']])).toBeUndefined()
  })
  test('where the harmless words are hedged, conditional, about the past or about one step of several, he is asked (#5960)', () => {
    const asked = (question: string) => needsFault([picker(question, 'this cannot be taken back.', [['Yes (Recommended)', ''], ['No', '']])], { needs: 'cannot-be-undone', does: 'Yes (Recommended)' })
    for (const question of [
      'Start the run? If the list is empty, nothing is sent.',
      'Start the run? Nothing is sent until you approve the second part.',
      'Start the run? It should send nothing.',
      'Start the run? In test mode it sends nothing.',
      'Start the run? The first part sends nothing.',
      'Start the run? Nothing is sent yet.',
      'Start the run? You said "let me pick the launch day", and nothing is sent before then.',
      'Start the run? The first try was refused, so nothing was posted.',
      'Start the run? Nothing here can be undone.',
      'Start the run? It cannot be undone.',
      'Start the run? It can be undone only by hand.',
      'Start the run? It can be undone unless the second part has begun.',
      'Start the run? Should it send nothing?',
      'Put it back?',
      'Start the run? It sends nothing. Then the second part goes out.',
      'Start the run?\n1. The first part sends nothing.\n2. The second part goes out.',
      'Start the run of the job "sends nothing"?',
    ])
      expect(asked(question)).toBeUndefined()
  })
  test('the harmless test starts he was asked about from December 27 to 29, reworded: each one as it was worded still names a post, a call or something that cannot be taken back, so it reaches him (#5960)', () => {
    const ask = (question: string, reason: string, options: readonly (readonly [string, string])[]) => needsFault([picker(question, reason, options)], { needs: 'cannot-be-undone', does: options[0]?.[0] })
    expect(
      ask('Run one real test with your yes, to prove the new feature works live? On the switched off workflow "Key check (test, safe to delete)", its step would send one GET request to example.com, with the test data. Nothing is saved or switched on.', 'it sends one real request', [
        ['Yes, run it (Recommended)', "For: proves a yes sends once and lands in the history, on a workflow nobody uses. Against: one harmless request to a public sample page can't be taken back."],
        ['Skip it', 'For: nothing is sent. Against: the first real use, on a workflow that matters, is also the first live proof.'],
      ]),
    ).toBeUndefined()
    expect(
      ask('Start your throwaway chat workflow once, for real, to finish the address check? The app sends one request to the address you saved, with no data in it, so your test workflow runs once and posts whatever you set it to post in its test channel. Then I search the logs for that minute.', 'the post cannot be unsent', [
        ['Start it once (Recommended)', 'Against: one test message appears in your test channel. This covers one start only.'],
        ['Not now', 'For: nothing is posted.'],
      ]),
    ).toBeUndefined()
    expect(
      ask('Can I test the new version for real and make it live? The test uses group 1, which has nobody waiting, and is marked as a dry run. It reads our own list once, then runs the 10 sending steps with nobody to send, so no one is called. The afternoon calls cannot start without it.', "these steps can queue real calls, which can't be taken back", [
        ['Yes, test it and make it live (Recommended)', 'All 11 steps are tested on the empty group. If they pass, the new version goes live.'],
        ["No, don't test it", 'Nothing goes live and no calls go out today.'],
      ]),
    ).toBeUndefined()
  })
  test('a branch the question says GitHub can bring back is settled by the branch rule, as before (#5960)', () => {
    const asked = needsFault([picker("Should I delete that old branch from GitHub? Its change already shipped in #12, and GitHub's Restore branch button brings it back.", "deleting another session's branch.", [['Delete it (Recommended)', ''], ['Keep it', '']])], { needs: 'cannot-be-undone', does: 'Delete it (Recommended)' })
    expect(asked).toContain('GitHub can restore a branch')
  })
  test('every question of a call is judged by its own words, and the refusal names the ones that failed (#5960)', () => {
    const his = picker('Delete the stored recordings? There is no backup.', 'the recordings cannot be put back.', [['Yes (Recommended)', ''], ['No', '']])
    const notHis = picker('Run the new version once on the empty test group? No one is called.', 'this cannot be taken back.', [['Yes (Recommended)', ''], ['No', '']])
    const meta = { needs: 'cannot-be-undone', does: 'Yes (Recommended)' }
    expect(needsFault([his, his], meta)).toBeUndefined()
    for (const [call, n] of [[[his, notHis], 2], [[notHis, his], 1]] as const) {
      const said = needsFault(call, meta) ?? ''
      expect(said).toContain('Of the 2 questions here, 1 is not to be asked as written, and the other one passed this check.')
      expect(said).toContain(`Question ${n} ("Run the new version once on the empty test group? No one...")`)
      expect(said).toContain('The question itself says "No one is called"')
      expect(said).not.toContain(`Question ${3 - n} (`)
    }
    const both = needsFault([notHis, RETENTION, his], meta) ?? ''
    expect(both).toContain('Of the 3 questions here, 2 are not to be asked as written, and the other one passed this check.')
    expect(both).toContain('Question 1 ("Run the new version')
    expect(both).toContain('Question 2 ("How long should the registry keep a closed session\'s record?"): this question does not say why it needs Dan')
    const none = needsFault([RETENTION, RETENTION], undefined) ?? ''
    expect(none).toContain('None of the 2 questions here is one to ask as written.')
    expect(none).toContain('Questions 1 ("How long should the registry keep a closed session\'s record?") and 2 ("How long should the registry keep a closed session\'s record?"): this question does not say why it needs Dan')
    expect(none.split('take the one you recommend').length).toBe(2)
  })
  test('in one call a quote serves the first question it is about, and the next one under it is the one named (#5960)', () => {
    const quote = 'the last three staging phases'
    const first = put('Which of the last three staging phases do you still want?', ['Phase 5', 'Phase 6'])[0]
    const second = put('When staging is down, what happens to the last changes?', ['Hold them', 'Let them through'])[0]
    const said = needsFault([first, second], { needs: 'he-asked', quote }, HIS) ?? ''
    expect(said).toContain('Question 2 ("When staging is down, what happens to the last changes?"): "he-asked" is not true of this question. One quote serves one question')
    expect(said).not.toContain('Question 1 (')
    expect(needsFault([first, first], { needs: 'he-asked', quote }, HIS)).toBeUndefined()
  })
  test('of the 81 questions asked in the day before #5715, those that needed him still reach him and the rest do not', () => {
    const total = ASKED.reduce((n, a) => n + (a.times ?? 1), 0)
    expect(total).toBe(81)
    const passes = (a: Asked) => needsFault(put(a.question, a.options), { needs: a.needs, does: a.options.find(o => o.includes('(Recommended)')) ?? a.options[0] }) === undefined
    expect(ASKED.filter(a => passes(a) !== a.reaches).map(a => a.question)).toEqual([])
    const reached = ASKED.filter(passes).reduce((n, a) => n + (a.times ?? 1), 0)
    expect(reached).toBe(30)
  })
  test('the kinds a session is shown say that the wording of a message code posts only to our own Slack is not one of them (#5957)', () => {
    for (const kind of ['design', 'message-to-people'] as const) expect(NEEDS[kind]).toContain('other than the wording of a message code posts only to our own Slack')
    expect(needsFault(put('Which day should it launch?'), {})).toContain('other than the wording of a message code posts only to our own Slack')
  })
  test('no guard refuses a question about the wording of a Slack message: the rule is for the session to keep, and a question that is his is never turned away (#5957)', () => {
    const asked = (question: string, reason: string, labels: readonly string[]) => [{ question: `${question}\n\nNeeds you: ${reason}`, header: 'Wording', multiSelect: false, options: labels.map(label => ({ label })) }]
    const plain = ['Approve all as drawn', 'Change some']
    for (const needs of ['design', 'message-to-people']) {
      expect(needsFault(asked('These post when the nightly import stops. Are all 4 right as drawn?', 'you settle the wording people read in Slack', plain), { needs })).toBeUndefined()
      expect(needsFault(asked('Is the wording of this Slack alert right?', 'Slack wording is yours to approve.', plain), { needs })).toBeUndefined()
    }
    expect(needsFault(asked('These post when the nightly import stops. Are all 4 right as drawn?', 'you settle the wording people read in Slack', plain), { source: 'design-rounds-slack' })).toBeUndefined()
  })
  const pick = (question: string, options: readonly (readonly [string, string])[]) => [{ question: `${question}\n\nNeeds you: this one is yours to settle.`, header: 'Pick', multiSelect: false, options: options.map(([label, description]) => ({ label, description })) }]
  test('none of the questions he was asked the morning of December 25 reaches him with no reason, or with the reason and the answer a session would give for it (#5715)', () => {
    expect(WAKING.length).toBe(10)
    for (const w of WAKING) {
      expect(needsFault(pick(w.question, w.options), undefined)).toContain('Nothing was asked')
    }
    expect(WAKING.filter(w => needsFault(pick(w.question, w.options), { needs: w.needs, does: w.does }) === undefined).map(w => w.question)).toEqual([])
  })
  test('a risky reason names the answer that does it, and is asked only where that answer is the one recommended', () => {
    const lead: [string, string][] = [['Use an invented record (Recommended)', 'Nobody sees a real one.'], ['Use the real record', 'The vendor sees it.']]
    for (const needs of ['cannot-be-undone', 'customer-record', 'loosens-access', 'spending']) {
      const asked = (does: unknown, options = lead) => needsFault(pick('Which record should the vendor get?', options), { needs, does })
      for (const does of [undefined, '', 7, 'Use another record']) expect(asked(does)).toContain('"does"')
      expect(asked('Use the real record')).toContain('does not do that')
      for (const does of ['Use an invented record (Recommended)', 'use an invented record']) expect(asked(does)).toBeUndefined()
      expect(asked('Use the real record', [['Use an invented record', 'Recommended. Nobody sees a real one.'], ['Use the real record', 'The vendor sees it.']])).toContain('does not do that')
      expect(asked('Use the real record', [['Use an invented record', ''], ['Use the real record', '']])).toBeUndefined()
    }
    for (const needs of ['message-to-people', 'design']) expect(needsFault(pick('Which record should the vendor get?', lead), { needs })).toBeUndefined()
  })
  test('a recommendation given in an answer\'s description or in the question is a recommendation', () => {
    const needs = 'only-dan-knows'
    expect(needsFault(pick('Who owns this account?', [['Sales', 'Recommended. They opened it.'], ['Support', '']]), { needs })).toContain('recommends an answer')
    expect(needsFault(pick('Who owns this account? I recommend Sales.', [['Sales', ''], ['Support', '']]), { needs })).toContain('recommends an answer')
    expect(needsFault(pick('Who owns this account? Nobody has recommended anyone.', [['Sales', ''], ['Support', '']]), { needs })).toBeUndefined()
  })
  test('a branch whose work is already elsewhere is not a deletion that cannot be put back, its working copy included', () => {
    const asked = (question: string) => needsFault(put(question), { needs: 'cannot-be-undone', does: 'Yes' })
    for (const q of ["Delete the review's working copy of #12 and its branch? Its last commit is already in #12.", 'Remove the worktree and its branch? No work is lost.']) expect(asked(q)).toContain('restore')
    for (const q of ["Delete the review's working copy of #12 and its branch?", 'Remove the worktree and its branch? Its last commit is already in #12, and it holds uncommitted changes.', 'Remove the worktree? Its last commit is already in #12.']) expect(asked(q)).toBeUndefined()
  })
  test('a change that leaves a check as strict as it was, and a command that only reads, let nobody in', () => {
    const asked = (question: string, does: readonly [string, string], other: readonly [string, string] = ['Leave it', '']) => needsFault(pick(question, [does, other]), { needs: 'loosens-access', does: does[0] })
    expect(asked('How should the safety test turn green?', ['Add the line to the saved copy', 'The check stays just as strict.'])).toContain('as strict')
    expect(asked('How should the safety test turn green?', ['Drop the test', 'Quick.'], ['Add the line', 'The check stays just as strict.'])).toBeUndefined()
    for (const words of ['The check is not as strict.', 'The check is almost as strict.', "The check isn't as strict.", 'The check stays as strict, and this one push skips it.']) expect(asked('Change the check?', ['Change it', words])).toBeUndefined()
    for (const q of ['A command that lists the buckets was refused. It only reads. Run it now?', 'Should I run the query again? It changes nothing.']) expect(asked(q, ['Run it', ''])).toContain('only reads')
    for (const q of ['Give the vendor a key? It only reads.', 'Let the vendor run this command? It only reads.', 'The command only reads. Run it without the guard?', 'Turn on the sharing command? It changes nothing in the records.', 'May the vendor run this query? It only reads.', 'Make the lead lookup public? It changes nothing.', 'Should I run the command that makes the listing public? It changes nothing in the records.']) expect(asked(q, ['Yes', ''])).toBeUndefined()
  })
  test('a question with no reason is refused, told to take its recommendation unless it is one of the listed kinds, and how to ask one that is', () => {
    const why = needsFault([RETENTION], undefined)
    expect(why).toContain('take the one you recommend')
    expect(why).toContain('"Decided for you"')
    expect(why).toContain('"Needs you: "')
    for (const needs of Object.keys(NEEDS)) expect(why).toContain(`"${needs}"`)
  })
  test('a reason of no known kind is refused, one named after a member every object has included', () => {
    for (const needs of ['because', '', 3, undefined, 'toString', 'constructor']) expect(needsFault(STATED, { needs })).toContain('"needs"')
  })
  test('a reason Dan would not read, or that says next to nothing, is refused', () => {
    expect(needsFault([RETENTION], { needs: 'only-dan-knows' })).toContain('"Needs you: "')
    for (const line of ['Needs you:', 'Needs you: yes', 'Needs you: yes. How long does the team look back?', 'Needs you: your call here', 'This needs you: only you know how long the team looks back.'])
      expect(needsFault(asks(line), { needs: 'only-dan-knows' })).toContain('"Needs you: "')
  })
  test('a question written wholly as its reason is refused, since nothing of it would be left to judge or to record', () => {
    for (const line of ['Needs you: this deletes stored rows, so drop the table for issue #12?', 'Needs you: this plan changes the live site, so approve the plan?'])
      expect(needsFault([{ ...RETENTION, question: line }], { needs: line.includes('plan') ? 'plan' : 'cannot-be-undone' })).toContain('put the question itself outside')
  })
  test("a picker a guard or a standing rule words is asked under that guard's or rule's own source", () => {
    for (const source of ['bigger-is-better:o1', 'bigger-is-better-owed:r1', 'design-round-guard:7', 'area-check:h1', 'durable-lesson', 'ask-before-saving:s1', 'lesson-merge', 'check-edit-merge', 'db-apply', 'next-issue', 'merge-quiz'])
      expect(needsFault([RETENTION], { source })).toBeUndefined()
  })
  test('a source of no guard or rule exempts nothing, one that only starts like one included', () => {
    for (const source of ['my-question', 'issue-review', 'session-reflection', 'next-issues', 'db-applying:1', 'next-issue:zzz', 'issue-review:x', 'area-check', 'bigger-is-better:']) expect(needsFault([RETENTION], { source })).toContain('Nothing was asked')
  })
  test('the reason is left out of what is written onto an issue', () => {
    expect(withoutNeeds(STATED[0]?.question ?? '')).toBe(RETENTION.question)
    expect(withoutNeeds(RETENTION.question)).toBe(RETENTION.question)
    expect(withoutNeeds('Needs you: this deletes a stored file. Keep the old flag for issue #12?')).toBe('Keep the old flag for issue #12?')
    expect(withoutNeeds('Needs you: this deletes the U.S. lead rows, e.g. the closed ones. Drop them?')).toBe('Drop them?')
    expect(withoutNeeds('Needs you: this deletes approx. 40 recordings for good. Drop them?')).toBe('Drop them?')
    expect(withoutNeeds('Needs you: it opens a customer system, e.g. Salesforce, to a contractor. Allow it?')).toBe('Allow it?')
    expect(withoutNeeds('It is off today.\nNeeds you: this deletes a stored file. Keep the old flag?')).toBe('It is off today.\nKeep the old flag?')
    expect(withoutNeeds('It is off today.\nNeeds you: this deletes a stored file. Choose which flag to keep.')).toBe('It is off today.\nChoose which flag to keep.')
    expect(withoutNeeds('Keep the old flag?\n\nNeeds you: this deletes a stored file. Nothing holds a copy.')).toBe('Keep the old flag?\n\nNothing holds a copy.')
  })
})

// #3321: the one rule of which pickers this mod writes onto an issue, read by the count of past
// pickers (tools/picker-check-count.ts), so the number is the code's own (L107). The hook refuses
// by heldToReadable, which adds an owed question that names an issue.
describe('writtenOnIssue', () => {
  test('a question naming an issue is written onto it, by either spelling', () => {
    expect(writtenOnIssue('Keep the old flag for issue #12?', undefined)).toBe(true)
    expect(writtenOnIssue('o/r#7: Keep the old flag?', 'issue-review')).toBe(true)
    expect(issuesNamedIn('o/r#7 and issue #12')).toEqual(['o/r#7', 'issue #12'])
  })
  test('one naming no issue, or none at all, is not', () => {
    expect(writtenOnIssue('Keep the old flag?', undefined)).toBe(false)
    expect(writtenOnIssue('', undefined)).toBe(false)
  })
  test("the design round guard's own picker is the guard's to record, never written here", () => {
    expect(writtenOnIssue('Settled for issue #12?', 'design-round-guard:abc')).toBe(false)
    expect(writtenOnIssue('Settled for issue #12?', 'design-settled')).toBe(false)
  })
  test("a question in the guard's words asked without its source is written nowhere (#2253)", () => {
    expect(writtenOnIssue('Skip design rounds for issue #12?', undefined)).toBe(false)
    expect(writtenOnIssue('Skip design rounds for issue #12?', 'issue-review')).toBe(false)
  })
})

describe('unreadRefusal', () => {
  test('it leads with what is at fault, names the issue, and says what to change', () => {
    const said = unreadRefusal({ what: 'The question', fault: 'it holds a link' }, 'Keep the flag for issue #12 and o/r#7?')
    expect(said.startsWith('The question would not reach Dan as written: it holds a link.')).toBe(true)
    expect(said).toContain("o/r#7's, issue #12's Open questions")
    expect(said).toContain('Ask it again in plain words without what is at fault.')
  })
  test('one too long or too tall is told to be asked shorter, never to drop what is at fault', () => {
    for (const fault of ['it is 1800 UTF-16 code units, and the dialog shows text whole only up to 1500', 'it takes 30 rows in a window 76 columns wide, and text is asked only up to 20 rows']) {
      const said = unreadRefusal({ what: 'The question', fault }, 'Keep the flag for issue #12?')
      expect(said).toContain('Ask it again shorter')
      expect(said).not.toContain('without what is at fault')
    }
  })
})

// #4375: a question the bigger is better guard owes Dan is recorded by the guard alone, so it is
// written onto no issue, and is still held to words he could read whole where it names one.
describe('a question the bigger is better guard owes', () => {
  const OWED = 'bigger-is-better-owed:q1'
  test('is written onto no issue, whatever it names', () => {
    expect(writtenOnIssue('Switch it back for issue #12?', OWED)).toBe(false)
    expect(writtenOnIssue('Switch it back for o/r#7?', OWED)).toBe(false)
    // The same words under a source that only looks like it are any other picker.
    expect(writtenOnIssue('Switch it back for issue #12?', 'bigger-is-better-owed')).toBe(true)
    expect(writtenOnIssue('Switch it back for issue #12?', 'xbigger-is-better-owed:q1')).toBe(true)
  })
  test('is held to words Dan could read whole where it names an issue, as every picker written onto one is', () => {
    expect(heldToReadable('Switch it back for issue #12?', OWED)).toBe(true)
    expect(heldToReadable('Switch it back?', OWED)).toBe(false)
    expect(heldToReadable('', OWED)).toBe(false)
    expect(heldToReadable('Keep the old flag for issue #12?', undefined)).toBe(true)
    expect(heldToReadable('Keep the old flag?', undefined)).toBe(false)
    expect(heldToReadable('Settled for issue #12?', 'design-round-guard:abc')).toBe(false)
    expect(heldToReadable('Skip design rounds for issue #12?', undefined)).toBe(false)
  })
  test('is said to be left off each issue it names, in one line for Dan and the session', () => {
    expect(owedLeftOff(['o/r#7', 'issue #12'])).toBe(
      "Picker manners did not add this question to o/r#7's, issue #12's Open questions: a question the bigger is better guard asks is recorded by the guard alone, and nothing of it is written onto an issue.",
    )
  })
  test('is refused, where he could not read it whole, in words that claim no write onto an issue', () => {
    const tall = 'it takes 30 rows in a window 76 columns wide, and text is asked only up to 20 rows'
    const said = unreadRefusal({ what: 'The question', fault: tall }, 'Switch it back for issue #12?', OWED)
    expect(said.startsWith(`The question would not reach Dan as written: ${tall}.`)).toBe(true)
    expect(said).not.toContain('is written onto')
    expect(said).toContain('so nothing was asked and nothing is recorded')
    expect(said).toContain("only the guard's own wording is asked")
    // Any other picker is told what was told before.
    expect(unreadRefusal({ what: 'The question', fault: tall }, 'Keep the flag for issue #12?', 'next-issue')).toBe(unreadRefusal({ what: 'The question', fault: tall }, 'Keep the flag for issue #12?'))
    expect(unreadRefusal({ what: 'The question', fault: tall }, 'Keep the flag for issue #12?')).toContain("is written onto issue #12's Open questions as settled by him")
  })
})

describe('typedIn', () => {
  const LABELS = ['7 days', '30 days', 'Keep it, for now']
  test('an answer made of offered answers alone holds nothing he typed, joined or as a list', () => {
    for (const given of ['7 days', '7 days, 30 days', 'Keep it, for now, 7 days', ['7 days', 'Keep it, for now'], '', [], undefined, 7]) expect(typedIn(given, LABELS)).toEqual([])
  })
  test('what he typed is kept without the offered answers beside it', () => {
    expect(typedIn('ask me again before launch', LABELS)).toEqual(['ask me again before launch'])
    expect(typedIn('7 days, but ask me again before launch', LABELS)).toEqual(['but ask me again before launch'])
    expect(typedIn(['30 days', 'ask me again before launch'], LABELS)).toEqual(['ask me again before launch'])
    expect(typedIn('7 days is too short', LABELS)).toEqual(['7 days is too short'])
  })
})

describe('asksToBeInterviewed', () => {
  test('an interview is his where he asked for it in his last few messages', () => {
    for (const [skill, words] of [['grilling', 'grill me on this plan'], ['userSettings:grill-me', '/grill-me'], ['feature-discovery', 'Run feature discovery on this'], ['writing-prds', 'write a PRD with me'], ['grilling', 'interview me about it first']] as const)
      expect(asksToBeInterviewed(skill, ['fix the header', words])).toBe(true)
  })
  test('one the session starts, one he asked for long before, and a skill that interviews nobody are not', () => {
    expect(asksToBeInterviewed('feature-discovery', ['add a filter to the report'])).toBe(false)
    expect(asksToBeInterviewed('feature-discovery', [])).toBe(false)
    expect(asksToBeInterviewed('grilling', ['grill me on this', 'ok', 'next', 'fix the header'])).toBe(false)
    expect(asksToBeInterviewed('no-ai-tells', ['interview me'])).toBe(false)
  })
})

describe('asksQuiet', () => {
  test('"no next issue" and "just give me the list" turn next issue pickers off', () => {
    expect(asksQuiet('No next issue please')).toBe(true)
    expect(asksQuiet('just give me the list')).toBe(true)
    expect(asksQuiet('Just give me the list.')).toBe(true)
  })
  test('ordinary messages do not', () => {
    expect(asksQuiet('give me the next issue')).toBe(false)
    expect(asksQuiet('list the files')).toBe(false)
  })
})

// #4178: the bigger is better guard's picker goes onto an issue only in the session's own repository.
describe('ownRepoIssues', () => {
  test("an issue named in the session's own repository is written, by owner/name#N in any case and by issue #N", () => {
    expect(ownRepoIssues('For o/r#7 and issue #8, which version?', 'o/r')).toEqual({ write: [{ repo: 'o/r', issue: 7 }, { repo: 'o/r', issue: 8 }], left: [] })
    expect(ownRepoIssues('For O/R#7, which version?', 'o/r')).toEqual({ write: [{ repo: 'O/R', issue: 7 }], left: [] })
  })
  test('an issue named in any other repository is left, and said as it was written', () => {
    expect(ownRepoIssues('For x/y#9 and o/r#7, which version?', 'o/r')).toEqual({ write: [{ repo: 'o/r', issue: 7 }], left: ['x/y#9'] })
    expect(ownRepoIssues('For o/rr#7 and oo/r#7, which version?', 'o/r')).toEqual({ write: [], left: ['o/rr#7', 'oo/r#7'] })
  })
  test("with the session's repository not known every issue named is left, the session's own way of naming one included", () => {
    expect(ownRepoIssues('For o/r#7 and issue #8, which version?', null)).toEqual({ write: [], left: ['o/r#7', 'issue #8'] })
  })
  test('a question naming no issue writes and leaves nothing', () => {
    expect(ownRepoIssues('Which version of this job?', 'o/r')).toEqual({ write: [], left: [] })
    expect(ownRepoIssues('Merge PR #31?', null)).toEqual({ write: [], left: [] })
  })
})
