import { expect } from 'claude-code/testing'
import { test } from './mod-kit/tests/hang-ceiling.ts'
import { asksTheSame, askingFault, onlyAsks, type Judging } from '../hooks/asking.ts'
import type { StepsStep } from '../types/index.d.ts'

const HERE = 'paste it where you type your messages to me'
const RETRY: StepsStep = {
  title: 'Decide whether I may retry two saves that timed out (needed before about 4:00 PM ET)',
  location: 'This session, where you type your messages to me',
  clicks: ['Paste the line below to say yes, or type no', "Yes covers two things, both on this Mac: downloading the failed import's logs, and the harbor agent's edit of three files"],
  value: "Yes, retry the log download and the harbor agent's three file edit, up to five tries each",
}
const ASKING: StepsStep[] = [
  RETRY,
  {
    title: 'Say whether the two agents may resend calls the save guard timed out on',
    location: `This session: ${HERE}`,
    clicks: ['To say yes, paste the line below and press Return', 'To say no, type no and press Return: the check then stays undone'],
    value: 'Yes, both agents may resend a refused call, unchanged, up to five times each',
  },
  { title: 'Press Done to say YES: both agents may resend timed out calls', location: 'This card', clicks: ["To say no, don't press Done: type no where you type your messages to me"] },
  { title: 'Press Done to say YES: the harbor agent may try its save again', location: 'This card. To say no, type "no to step 2" where you type your messages to me', clicks: ['Read what it allows: one call was refused five times', 'Press Done for yes'] },
  { title: 'May I merge pull request 12?', location: HERE },
  { title: 'Should the agents go on with the import?', location: 'This session' },
  { title: 'Decide which of the two layouts to keep', location: HERE },
  { title: 'Tell me whether to delete the old harbor job', location: HERE },
  { title: 'Say yes to the retry', location: HERE, value: 'yes' },
  { title: 'Give me permission to restart the import', location: HERE },
  { title: 'Want me to turn the nightly copy off?', location: 'This chat' },
  { title: 'The harbor retries', location: HERE, clicks: ['Type yes to go ahead', 'Type no to leave them'] },
  { title: 'Decide whether I may merge the harbor fix', url: 'https://github.com/exampleco/ledger/pull/12', clicks: ['Open the pull request', 'Type yes or no here'] },
  { title: 'Choose between the two retention periods', location: HERE, clicks: ['Paste the line you want', 'Press Return'] },
]
const DOING: StepsStep[] = [
  { title: 'Tell me to apply the 4 database changes', location: HERE, clicks: ['Paste the message below', 'Press Return'], value: 'Yes, run supabase db push now to apply the four migrations (20300101000100 to 20300101000400) to the production ledger database' },
  { title: "Approve the key notice's database change and merge", location: HERE, clicks: ['Paste the message and press Return'], value: 'I approve applying migration 20300101000060_failing_since.sql to the production database with supabase db push, then merging the pull request, which deploys to production.' },
  { title: 'Approve the file retention check going live', location: HERE, clicks: ['Paste the approval and press Return'], value: 'I approve applying migration 20300101000800_file_retention.sql to the production database with supabase db push, once its tests and review pass.' },
  { title: 'Say yes to the database change', location: HERE, value: 'Yes, apply migration 20300101000800 to the production database' },
  { title: 'Allow the merge of pull request 12', location: 'this Claude Code session, the permission prompt for the merge command', clicks: ['Read the prompt', 'Choose to allow it'] },
  { title: 'Say yes to the merge', location: 'this Claude Code session, the permission prompt for the merge command' },
  { title: 'Approve pull request 12', url: 'https://github.com/exampleco/ledger/pull/12/files' },
  { title: 'Say whether pull request 12 can merge', location: 'the Claude session named (ledger) Milestone 7 close-out', clicks: ['Open that session', 'Answer its question about merging pull request 12'] },
  { title: 'Answer the dialog in the Harbor window', location: 'Terminal, the window named (ledger) Harbor review', clicks: ["Press the down arrow three times, to the line that starts Continue, and don't ask again", 'Press Return'] },
  { title: 'Pick a time to do the secrets runs with me', location: HERE, value: 'ready for the secrets runs' },
  { title: 'Say you are ready for the typing test', location: `${HERE}, in this window`, value: 'Ready for the typing test' },
  { title: "Tell me the teammate's name and your own number", location: HERE },
  { title: 'Tell me whether the test email arrived', location: HERE },
  { title: 'Tell me to carry on with milestone 7', location: HERE, value: 'carry on with milestone 7' },
  { title: 'Tell me it is saved', location: HERE, clicks: 'Type: saved' },
  { title: 'Send or delete the draft reply', url: 'https://example.slack.com/archives/C0000000000/p1' },
  { title: 'Allow sign in on the links', url: 'https://supabase.com/dashboard/project/x/auth', value: 'https://staging.example.com/**' },
  { title: 'Allow or run the bench push', location: HERE, clicks: ['If Claude Code asks whether to allow the blocked push, choose Allow', 'Otherwise paste the command below and press Return'], value: '! git push origin harbor/replay-bench' },
  { title: 'Decide whether the new icon looks right, then save it', location: 'This session, then the harbor app', clicks: ['Open the harbor app', 'Press Save, or tell me what is wrong'] },
  { title: 'Decide which plan to run', location: HERE, value: '/plan-council ledger import' },
  { title: 'Reconnect Slack in this session', location: 'This session, where you type your messages to me', value: '/mcp' },
  { title: 'Tell me whether the test email arrived', location: HERE, clicks: ['Type yes or no', 'To say no, type no and what you saw'] },
  { title: 'Can I have the number you call from?', location: HERE },
  { title: 'Did the test email arrive?', location: HERE, clicks: ['Type yes if it did', 'Type no if it did not'] },
  { title: 'Press Done to say yes, the test email arrived', location: 'This card. To say no, type no', clicks: ['Look at your inbox', 'Press Done for yes'] },
  { title: 'Pick which days you are away', location: HERE, clicks: ['Type them'] },
  { title: 'Decide whether I may merge the harbor fix', url: 'https://github.com/exampleco/ledger/pull/12', clicks: ['Open the pull request', 'Press Approve'] },
  { title: 'Turn on FileVault', location: 'System Settings, Privacy and Security' },
]

test('a step that only asks Dan for a yes or a decision is told from one he does (#6161)', async () => {
  for (const step of ASKING) expect([step.title, onlyAsks(step)]).toEqual([step.title, true])
  for (const step of DOING) expect([step.title, onlyAsks(step)]).toEqual([step.title, false])
})

const judging = (over: Partial<Judging> = {}): Judging => ({ heard: { said: [], pasted: [] }, served: [], toolSaid: [], ...over })
const MERGE: StepsStep = { title: 'May I merge the harbor import now?', location: HERE }
const faultOf = (step: StepsStep, given: object = {}, over: Partial<Judging> = {}) => askingFault([step], [given], judging(over))

test('a step that only asks is refused with no reason, and the refusal says what to do in its place (#6161)', async () => {
  const fault = faultOf(RETRY) ?? ''
  expect(fault).toMatch(/^Nothing was pinned: step 1 \("Decide whether I may retry two saves/)
  for (const part of ['only asks Dan', 'do what you recommend', '"Decided for you"', 'how to reverse it', 'AskUserQuestion', 'is not a way past this', '"only-dan-knows"', '"tool-asked"']) expect(fault).toContain(part)
  for (const step of DOING) expect([step.title, faultOf(step)]).toEqual([step.title, undefined])
  expect(faultOf({ ...RETRY, finished: 'already' })).toBeUndefined()
})

test('a reason counts only where the picker would take it, and a false one is named (#6161)', async () => {
  expect(faultOf(MERGE, { needs: 'design' })).toBeUndefined()
  expect(faultOf(MERGE, { needs: 'designs' })).toBeUndefined()
  expect(faultOf(MERGE, { needs: 'the password made in step 1' })).toContain('does not say why it needs him')
  expect(faultOf(MERGE, { needs: 'approval' })).toContain('could mean "plan"')
  expect(faultOf(MERGE, { needs: 'he-asked' })).toContain('"he-asked" is not true of this step')
  const asked = { needs: 'he-asked', quote: 'ask me before the harbor import is merged' }
  expect(faultOf(MERGE, asked)).toContain('"he-asked" is not true of this step')
  expect(faultOf(MERGE, asked, { heard: { said: ['Please ask me before the harbor import is merged.'], pasted: [] } })).toBeUndefined()
  expect(faultOf(RETRY, { needs: 'only-dan-knows' })).toContain('It recommends an answer')
  expect(faultOf({ title: 'Decide which city the harbor office opens in', location: HERE }, { needs: 'only-dan-knows' })).toBeUndefined()
  expect(faultOf({ ...RETRY, title: 'Say whether the agents may resend calls the save guard timed out on' }, { needs: 'loosens-access' })).toContain('Send the same call up to five times')
})

test('the words of a tool that needs his own yes let the step through, and serve one step (#6161)', async () => {
  const kept = "the harbor import merge is held a person has to say yes first before the harbor import merge goes ahead"
  const given = { needs: 'tool-asked', quote: 'a person has to say yes first' }
  expect(faultOf(MERGE, given)).toContain('"tool-asked" is not true of this step')
  expect(faultOf(MERGE, given, { toolSaid: [kept] })).toContain('fewer than 4 words')
  const step: StepsStep = { title: 'May I merge the harbor import that is held, before it goes ahead?', location: HERE }
  expect(faultOf(step, given, { toolSaid: [`ledger ${kept}`] })).toBeUndefined()
  const twice = askingFault([step, { ...step, title: `${step.title} Again?` }], [given, given], judging({ toolSaid: [kept] })) ?? ''
  expect(twice).toContain('step 2')
  expect(twice).not.toContain('step 1 ("May I')
})

test('of several steps, each that only asks is named with its own fault, and the rest are said to be fine (#6161)', async () => {
  const fault = askingFault([DOING[0] as StepsStep, RETRY, MERGE], [{}, {}, { needs: 'he-asked' }], judging()) ?? ''
  expect(fault).toContain('step 2 ("Decide whether')
  expect(fault).toContain('step 3 ("May I merge')
  expect(fault).not.toContain('step 1 (')
  expect(fault).toContain('pin the other step without them')
})

const RETRY_ASKED = "May I send the failed import's log download and the harbor agent's three file edit again unchanged, with up to five tries each?"
test('the same question as a step and as a question row is told from another one in like words (#6161)', async () => {
  expect(asksTheSame(RETRY, RETRY_ASKED)).toBe(true)
  expect(asksTheSame({ title: 'Decide whether I may merge the pull request now', location: HERE }, 'Should I merge the pull request now?')).toBe(true)
  for (const [step, question] of [
    ['Decide whether I may merge the pull request for the nightly copy retry before the release', 'Should the pull request for the nightly copy retry be split before the release?'],
    ['Decide whether I may merge pull request 12', 'Should I merge pull request 13?'],
    ['Decide whether I may merge pull request 12 for the nightly copy retry', 'Should I merge pull request 13 for the nightly copy retry?'],
    ['Decide whether I may delete the branch after the pull request is merged', 'Should I merge the pull request?'],
    ['Decide whether I may merge the Harbor import', 'Should I merge the Quarry import?'],
  ] as const)
    expect([question, asksTheSame({ title: step, location: HERE }, question)]).toEqual([question, false])
  expect(asksTheSame({ title: 'Delete the harbor branch', location: 'Terminal' }, 'Should I delete the harbor branch?')).toBe(false)
  expect(asksTheSame({ title: 'Tell me to apply the 4 database changes', location: HERE, value: 'Yes, apply them to the ledger database' }, 'Should I apply the 4 database changes?')).toBe(true)
  expect(asksTheSame({ ...RETRY, finished: 'per-you' }, RETRY_ASKED)).toBe(false)
})

const LEADS: readonly (readonly [string, 'do' | 'doing' | 'done'])[] = [
  ['Decide whether I may', 'do'],
  ['Choose whether we should', 'do'],
  ['Tell me if I can', 'do'],
  ['Say whether the agents may', 'do'],
  ['Confirm if both agents may', 'do'],
  ['Answer whether I should', 'do'],
  ['Let me know whether I could', 'do'],
  ['May I', 'do'],
  ['Should we', 'do'],
  ['Shall I', 'do'],
  ['Can I', 'do'],
  ['Could the harbor agent', 'do'],
  ['Want me to', 'do'],
  ['Do you want me to', 'do'],
  ['Would you like me to', 'do'],
  ['Is it OK to', 'do'],
  ['Is it okay for me to', 'do'],
  ['Okay for me to', 'do'],
  ['OK if I', 'do'],
  ['Are you happy with me', 'doing'],
  ['Fine to', 'do'],
  ['All right for me to', 'do'],
  ['Press Done to say yes: I may', 'do'],
  ['Press Done for yes, the agents may', 'do'],
  ['Give me permission to', 'do'],
  ['Give me the go ahead to', 'do'],
  ['Give me your approval for', 'doing'],
  ['Decide whether to', 'do'],
  ['Decide if to', 'do'],
  ['Choose how to', 'do'],
  ['Pick what to', 'do'],
  ['Pick whether to', 'do'],
  ['Say whether to', 'do'],
  ['Tell me if to', 'do'],
  ['Let me know whether to', 'do'],
  ['Say yes to', 'doing'],
  ['Say yes that I may', 'do'],
]
const WAYS = { merge: { do: 'merge', doing: 'merging', done: 'merged' }, revert: { do: 'revert', doing: 'reverting', done: 'reverted' } } as const
const FIX = 'the harbor nightly copy fix before Friday?'
const said = ([lead, form]: readonly [string, 'do' | 'doing' | 'done'], act: 'merge' | 'revert') => `${lead} ${WAYS[act][form]} ${FIX}`

test('whatever words lead into it, a step and a question about one act are the same, and about another act are not (#6161)', async () => {
  const wrong: string[] = []
  for (const lead of LEADS) {
    const step: StepsStep = { title: said(lead, 'merge'), location: HERE }
    if (!onlyAsks(step)) wrong.push(`not read as asking: ${step.title}`)
    for (const other of [lead, LEADS[7]!, LEADS[15]!, LEADS[26]!, LEADS[35]!]) {
      if (!asksTheSame(step, said(other, 'merge'))) wrong.push(`not the same: ${step.title} / ${said(other, 'merge')}`)
      if (asksTheSame(step, said(other, 'revert'))) wrong.push(`the same: ${step.title} / ${said(other, 'revert')}`)
    }
  }
  expect(wrong).toEqual([])
})

test('where the act cannot be read the two are kept apart, unless they ask it in the same words (#6161)', async () => {
  const at = (title: string): StepsStep => ({ title, location: HERE })
  for (const [step, question] of [
    ['Pick which harbor nightly copy fix to merge before Friday', 'Pick which harbor nightly copy fix to revert before Friday'],
    ['Say whether the harbor nightly copy fix should be merged before Friday', 'Say whether the harbor nightly copy fix should be reverted before Friday'],
    ['Choose between merging the harbor nightly copy fix on Friday and waiting', 'Choose between reverting the harbor nightly copy fix on Friday and waiting'],
    ['Give me your OK for the harbor nightly copy fix merge before Friday', 'Give me your OK for the harbor nightly copy fix revert before Friday'],
    ['Give me your OK for harbor nightly copy fix merge before Friday', 'Give me your OK for harbor nightly copy fix revert before Friday'],
    ['Give me your OK for harbor nightly copy fix split before Friday', 'Give me your OK for harbor nightly copy fix rewrite before Friday'],
    ['Is it OK to go ahead with the harbor nightly copy fix merge before Friday?', 'Is it OK to go ahead with the harbor nightly copy fix revert before Friday?'],
    ['Should I start the merge of the harbor nightly copy fix before Friday?', 'Should I start the revert of the harbor nightly copy fix before Friday?'],
    ['Decide whether I may merge the harbor nightly copy fix before Friday', 'Ready to revert the harbor nightly copy fix before Friday?'],
    ['Approve the merge of the harbor nightly copy fix before Friday', 'Approve the revert of the harbor nightly copy fix before Friday'],
  ] as const) {
    expect([question, asksTheSame(at(step), question)]).toEqual([question, false])
    expect([step, asksTheSame(at(step), `${step}?`)]).toEqual([step, true])
  }
  expect(asksTheSame(at('Say whether the harbor nightly copy fix should be merged before Friday'), 'Should I merge the harbor nightly copy fix before Friday?')).toBe(true)
  expect(asksTheSame(at('Should I run the harbor nightly export before Friday?'), 'Is it OK to run the harbor nightly export before Friday?')).toBe(true)
})

test('a verb that ends in ly is the act, and an adverb is not (#6161)', async () => {
  const at = (title: string): StepsStep => ({ title, location: HERE })
  const LY = ['apply', 'reply to', 'supply', 'comply with', 'rely on', 'multiply']
  for (const one of LY)
    for (const other of LY) expect([one, other, asksTheSame(at(`Decide whether I may ${one} the 4 harbor database changes`), `Should I ${other} the 4 harbor database changes?`)]).toEqual([one, other, one === other])
  expect(asksTheSame(at('Tell me to apply the 4 database changes to the harbor ledger'), 'Should I now apply the 4 harbor ledger database changes?')).toBe(true)
  expect(asksTheSame(at('Decide whether I may quickly merge the harbor nightly copy fix'), 'Should I merge the harbor nightly copy fix?')).toBe(true)
  expect(asksTheSame(at('Decide whether I may sternly split the harbor nightly copy fix'), 'Should I sternly rewrite the harbor nightly copy fix?')).toBe(false)
})

test('a question that asks for more than the step, or for its opposite, is kept apart (#6161)', async () => {
  for (const [step, question] of [
    ['Decide whether I may turn on the harbor nightly export', 'Should I turn off the harbor nightly export?'],
    ['Decide whether I may turn off the harbor nightly export', 'Should I turn on the harbor nightly export?'],
    ['Decide whether I may merge the harbor nightly copy fix after the release', 'Should I merge the harbor nightly copy fix before the release?'],
    ['Decide whether I may merge the harbor nightly copy fix with a backup', 'Should I merge the harbor nightly copy fix without a backup?'],
    ['May I merge pull request 12?', 'Should I merge pull requests 12 and 13?'],
    ['May I merge pull request 12 for the harbor nightly copy?', 'Should I merge pull requests 12 and 13 for the harbor nightly copy?'],
    ['Decide whether I may merge the harbor nightly copy fix for the registry before Friday', 'Should I merge the harbor nightly copy fix for the registry before Friday and delete it?'],
    ['Decide whether I may delete the harbor branch', 'Should I delete the harbor branch and the quarry table?'],
  ] as const)
    expect([question, asksTheSame({ title: step, location: HERE }, question)]).toEqual([question, false])
})

test('a step that asks is still read as asking however its words or its place are dressed (#6161)', async () => {
  for (const step of [
    { title: 'May I merge the harbor fix, then delete its branch?', location: HERE },
    { title: 'The harbor fix is ready. May I merge it?', location: HERE },
    { title: 'Harbor fix: OK to merge it now?', location: HERE },
    { title: ' "May  I\u00a0merge the harbor fix?"', location: HERE },
    { title: 'May I merge the harbor fix?', location: 'Here' },
    { title: 'May I merge the harbor fix?', location: 'Claude Code' },
    { title: 'May I merge the harbor fix?', location: 'This session, in a new message' },
    { title: 'May I merge the harbor fix?', location: 'This session, then press Return' },
    { title: 'May I merge the harbor fix?', location: HERE, value: '/yes' },
    { title: 'May I merge the harbor fix?', location: HERE, value: '! ok' },
  ] as StepsStep[])
    expect([step.title, step.location, step.value, onlyAsks(step)]).toEqual([step.title, step.location, step.value, true])
  for (const step of [
    { title: 'Decide whether I may merge the harbor fix, then press Approve', location: HERE },
    { title: 'May I merge the harbor fix?', location: 'Claude Code, a new session in the harbor folder' },
    { title: 'May I reload the mods?', location: HERE, value: '/reload-plugins' },
    { title: 'May I send the harbor file?', location: HERE, value: '! yesterday.sh' },
  ] as StepsStep[])
    expect([step.title, step.location, step.value, onlyAsks(step)]).toEqual([step.title, step.location, step.value, false])
})
