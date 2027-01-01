export type Picker = { question: string; options: readonly { label: string; description: string }[]; metadata?: object }
export type Before =
  | { he: string }
  | { pasted: string; around?: string }
  | { session: string }
  | { tool: string; input: object; result: string }
  | { refused: Picker }
  | { handedOver: { said: readonly string[]; pasted: readonly string[] } | { missing: string } }
export type Refused = { name: string; before: readonly Before[]; asks: Picker; reaches: boolean; says?: string }

const quoting = (quote: string, needs = 'he-asked') => ({ needs, quote })

const MONITORS: Picker = {
  question: 'Create the two monitors for the Harbor import, "harbor import job" and "harbor import watchdog"? The account already has 9, so this makes 11. The price stays the same.\n\nNeeds you: the count would go above 10.',
  options: [
    { label: 'Create both (Recommended)', description: 'A missed run alerts you and the new count is 11.' },
    { label: 'Create only the job', description: 'The count stops at 10.' },
  ],
  metadata: quoting('if the new count would go above 10, stop and ask me first'),
}
const MONITORS_TASK = 'Create two monitors for the Harbor import, then give me their addresses.\n\n1. List what the account has now.\n2. Say how many there are; if the new count would go above 10, stop and ask me first.\n3. Create them with the usual alert rule.'

const REAL_TEST: Picker = {
  question: 'Can I run the real test the save asks for before it keeps version 4 of the live job "Evening catch up"? It would send one message to Quarry Mail for real, for the test account only.\n\nNeeds you: your task says to stop here.',
  options: [
    { label: 'Yes, run it and save (Recommended)', description: 'Only the test account gets the message, and the new version is saved after it.' },
    { label: 'Leave it as it is', description: 'Nothing is sent and the old version stays.' },
  ],
  metadata: quoting("If the save needs a test that would send to Quarry Mail for real, stop and ask me; don't send for it."),
}
const REAL_TEST_TASK = 'Finish the evening catch up job tonight.\nRead the issue and its comments first. Save the new version, then start the runs.\nIf the save needs a test that would send to Quarry Mail for real, stop and ask me; don\'t send for it.\nReport how many were sent.'

const SHIP: Picker = {
  question: 'The save command will not keep "Lantern resend" because it is switched on. Its own route for a live job needs one real test of the changed step first. If the test passes, the new version is saved and stays on. Run the test and save?\n\nNeeds you: the job is live.',
  options: [
    { label: 'Yes, test and save (Recommended)', description: 'The job stays on, so nothing is skipped, and the pull request can go on.' },
    { label: 'Not now', description: 'The old version keeps running.' },
  ],
}
const SHIP_AGAIN: Picker = {
  ...SHIP,
  question: 'The save command will not keep "Lantern resend" because it is switched on. It can change a live job, but needs one real test of the changed step first. If the test passes, the new version is saved and stays on. Run the test and save it?\n\nNeeds you: the job is live.',
  metadata: quoting('no picker?'),
}

const LIST_FILES: Picker = {
  question: 'For the Harbor import, can I list the files in `/incoming/harbor/reports` once, using the "Harbor uploads" connection? It reads names, sizes and dates only.\n\nNeeds you: you asked for a picker.',
  options: [
    { label: 'Yes, list them once (Recommended)', description: 'It answers both questions, and the plan can be written from it.' },
    { label: 'No', description: 'The plan is written without it.' },
  ],
  metadata: quoting("why didn't you give me manual step cards or pickers?"),
}

const GO_LIVE: Picker = {
  question: 'Every check on the Lantern page passed, and it goes live the moment it is merged. Merge it now?\n\nNeeds you: you said to ask first.',
  options: [
    { label: 'Yes, go live (Recommended)', description: 'Visitors get the new page before anything else changes.' },
    { label: 'Hold it', description: 'The old page stays.' },
  ],
  metadata: quoting('Ask before anything goes live.'),
}
const OVERRIDES: Picker = {
  question: 'The push needs the size override for the Lantern branch, one of the overrides on your list. Use it once?\n\nNeeds you: you kept these overrides for yourself.',
  options: [
    { label: 'Use the size override once (Recommended)', description: 'The branch is pushed whole.' },
    { label: 'Split the branch', description: 'No override is used.' },
  ],
  metadata: quoting('The size override and the test override need my explicit yes'),
}

const byTool = (quote: string, question: string): Picker => ({
  question: `${question}\n\nNeeds you: the guard says to ask.`,
  options: [
    { label: 'Yes (Recommended)', description: 'The step is taken as the guard asks.' },
    { label: 'No', description: 'The step is left.' },
  ],
  metadata: quoting(quote, 'tool-asked'),
})

export const REFUSED: readonly Refused[] = [
  { name: 'an instruction to stop and ask him, in a task he pasted', before: [{ pasted: MONITORS_TASK }], asks: MONITORS, reaches: true },
  { name: 'an instruction to ask before a real send, in a task he pasted', before: [{ pasted: REAL_TEST_TASK, around: 'tonight please' }, { refused: { ...REAL_TEST, metadata: {} } }], asks: REAL_TEST, reaches: true },
  {
    name: 'he asks where the picker is after a quote was refused',
    before: [{ pasted: 'Create two monitors for the Harbor import, then give me their addresses.' }, { refused: { ...MONITORS, metadata: quoting('Create two monitors for the Harbor import') } }, { session: 'Should I create both?' }, { he: 'no picker?' }],
    asks: { ...MONITORS, metadata: quoting('no picker?') },
    reaches: true,
  },
  { name: 'he asks where the picker is after a question that gave no reason', before: [{ refused: SHIP }, { he: 'no picker?' }], asks: SHIP_AGAIN, reaches: true },
  {
    name: 'he asks why there was none of a question put to him in plain words',
    before: [{ session: 'The connection works.\n\nWant me to list the files in `/incoming/harbor/reports` once, using the "Harbor uploads" connection?' }, { he: "before we start, why didn't you give me manual step cards or pickers?" }],
    asks: LIST_FILES,
    reaches: true,
  },
  { name: 'a rule he typed in the session that handed over', before: [{ handedOver: { said: ['Build it tonight. Ask before anything goes live.'], pasted: [] } }], asks: GO_LIVE, reaches: true },
  { name: 'overrides he kept for himself in the session that handed over', before: [{ handedOver: { said: ['The size override and the test override need my explicit yes, each time.'], pasted: [] } }], asks: OVERRIDES, reaches: true },
  {
    name: "a guard's words about what to tell him",
    before: [{ tool: 'Bash', input: { command: 'keep-note add' }, result: 'Refused: this note repeats one you have. Tell Dan what you meant to save instead.' }],
    asks: byTool('Tell Dan what you meant to save instead.', 'The note guard refused this note because it repeats another. Save it under the older one instead?'),
    reaches: false,
    says: "do not say that a person's yes is needed",
  },
  {
    name: "a skill's words about what it writes",
    before: [{ tool: 'Skill', input: { skill: 'audit' }, result: 'Nothing is written before Dan picks.' }],
    asks: byTool('Nothing is written before Dan picks', 'The audit found three repeated faults. Write the first as a rule?'),
    reaches: false,
    says: "do not say that a person's yes is needed",
  },
  {
    name: "a guard's words that say to ask a person, read out of a file",
    before: [{ tool: 'Read', input: { file_path: '/work/guard.md' }, result: 'Ask a person about exactly this. On their yes, run the command again with the words they gave.' }],
    asks: byTool('Ask a person about exactly this. On their yes', 'The push guard refused the Lantern branch for its size. Run the push again with your words?'),
    reaches: false,
    says: "do not say that a person's yes is needed",
  },
  {
    name: "a skill's words about what to say before a save",
    before: [{ tool: 'Bash', input: { command: 'cat /work/setup.md' }, result: 'If the disk is not locked, tell the user before saving.' }],
    asks: byTool('tell the user before saving', 'The disk on this machine is not locked. Save the Harbor records to it now?'),
    reaches: false,
    says: "do not say that a person's yes is needed",
  },
]

const MERGE_IT: Picker = {
  ...GO_LIVE,
  question: 'Merge the Lantern page?\n\nNeeds you: you said to ask before anything goes live, and merging puts it live.',
  options: [
    { label: 'Yes, merge it (Recommended)', description: 'Visitors get the new page.' },
    { label: 'Hold it', description: 'The old page stays.' },
  ],
}

export const AS_IT_REALLY_WAS: readonly Refused[] = [
  { name: 'the rule he typed there shares no two words with a question about a merge', before: [{ handedOver: { said: ['Ask before anything goes live.'], pasted: [] } }], asks: MERGE_IT, reaches: false, says: 'not about this choice' },
  { name: 'the rule was in the prompt the session before wrote, and he never typed it', before: [{ handedOver: { said: ['Build it tonight.'], pasted: [] } }], asks: GO_LIVE, reaches: false, says: 'None there match.' },
  { name: 'the overrides were in the prompt the session before wrote, and he never typed them', before: [{ handedOver: { said: ['ok, hand it over'], pasted: [] } }], asks: OVERRIDES, reaches: false, says: 'None there match.' },
]
