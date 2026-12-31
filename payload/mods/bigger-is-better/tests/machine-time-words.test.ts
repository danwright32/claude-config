import { expect } from 'claude-code/testing'
import { test } from './mod-kit/tests/hang-ceiling.ts'
import * as standing from '../hooks/standing-answers.ts'

type Form = { one: readonly string[] } | { number: true } | { inOrder: readonly Form[] } | { either: readonly Form[] } | { repeat: Form; least: number; most: number }
type Shape = { form: Form; namesMachineWork: boolean }
type Forms = { starts: readonly Shape[]; qualifiers: readonly Shape[]; beside: readonly Form[]; duration: Form }

const forms = (): Forms => (standing as never as { MACHINE_TIME_FORMS: Forms }).MACHINE_TIME_FORMS
const words = (): readonly string[] => (standing as never as { MACHINE_TIME_WORDS: readonly string[] }).MACHINE_TIME_WORDS
const groups = (): readonly (readonly [string, readonly string[]])[] => (standing as never as { MACHINE_TIME_GROUPS?: readonly (readonly [string, readonly string[]])[] }).MACHINE_TIME_GROUPS ?? []

const reads = (cost: string) => standing.notMachineTime(cost).length === 0
const taken = (costs: readonly string[]) => costs.filter(reads)
const sentBack = (costs: readonly string[]) => costs.filter(cost => !reads(cost))

const times = (count: number, said: string[]): string[] => Array.from({ length: count }, () => said).flat()

const shortest = (form: Form): string[] => {
  if ('one' in form) return form.one.slice(0, 1)
  if ('number' in form) return ['3']
  if ('inOrder' in form) return form.inOrder.flatMap(shortest)
  if ('either' in form) return form.either.slice(0, 1).flatMap(shortest)
  return times(form.least, shortest(form.repeat))
}

const everyWordInTurn = (form: Form): string[][] => {
  if ('one' in form) return form.one.map(word => [word])
  if ('number' in form) return [['3'], ['1,800'], ['1.5']]
  if ('either' in form) return form.either.flatMap(everyWordInTurn)
  if ('inOrder' in form)
    return form.inOrder.flatMap((part, at) => everyWordInTurn(part).map(said => [...form.inOrder.slice(0, at).flatMap(shortest), ...said, ...form.inOrder.slice(at + 1).flatMap(shortest)]))
  return [...everyWordInTurn(form.repeat).map(said => [...said, ...times(Math.max(form.least - 1, 0), shortest(form.repeat))]), times(form.most, shortest(form.repeat))]
}

const said = (form: Form) => everyWordInTurn(form).map(each => each.join(' '))

const VOCABULARY = {
  'before an amount': ['about', 'roughly', 'around', 'up to', 'at most', 'at least', 'well under', 'just under', 'under', 'over', 'less than', 'nearly', 'only', 'usually'],
  'a count in words': ['a', 'an', 'one', 'two', 'three', 'four', 'five', 'six', 'seven', 'eight', 'nine', 'ten', 'twelve', 'a few', 'a couple of', 'half a', 'half an', 'a second', 'a third', 'few', 'several', 'some'],
  'between two numbers': ['to', 'or'],
  'more of it': ['more', 'extra', 'additional', 'another'],
  'a unit of time': ['ms', 'millisecond', 'milliseconds', 'sec', 'secs', 'second', 'seconds', 'min', 'mins', 'minute', 'minutes', 'hr', 'hrs', 'hour', 'hours', 's', 'h'],
  'after a time': ['or two', 'more', 'extra', 'longer', 'added'],
  'when the work runs': ['nightly', 'daily', 'hourly', 'weekly', 'scheduled'],
  'what the work does': ['read only', 'lint', 'type', 'unit', 'browser', 'build', 'deploy', 'push', 'merge', 'database', 'ci', 'load'],
  'the size of the work': ['short', 'small', 'quick', 'whole', 'full', 'single'],
  'machine work': ['test file', 'test files', 'test case', 'test cases', 'test', 'tests', 'suite', 'suites', 'run', 'runs', 'check', 'checks', 'gate', 'gates', 'build', 'builds', 'ci', 'job', 'jobs', 'cron', 'crons', 'hook', 'hooks', 'scan', 'scans', 'sweep', 'sweeps', 'readings', 'reads', 'query', 'queries'],
  'work a person does too': ['reading', 'read'],
  'whose time it is': ['check', 'ci', 'test', 'build', 'push', 'machine', 'processor', 'cpu', 'run', 'suite', 'job', 'browser', 'database', 'hook', 'time'],
  'an event of a machine': ['tool call', 'tool calls', 'hand back', 'hand backs', 'session start', 'session starts', 'push', 'pushes', 'commit', 'commits'],
  'an occasion a person may be at': ['pull request', 'pull requests', 'pr', 'prs', 'deploy', 'deploys', 'merge', 'merges', 'prompt', 'prompts', 'offer', 'offers', 'session', 'sessions', 'turn', 'turns'],
  'a period': ['day', 'night', 'hour', 'minute', 'week', 'weekday', 'morning', 'evening', 'month', 'release'],
  'how often and where': ['of', 'a little', 'some', 'slightly', 'somewhat', 'longer', 'slower', 'the', 'that', 'this', 'takes', 'per', 'each', 'every', 'on', 'for', 'in', 'at', 'added to', 'a', 'an', 'session start', 'public', 'repo', 'repository', 'seconds', 'minutes', 'hours', 'time', 'when', 'it runs', 'runs', 'is run', 'is rebuilt', 'existing', 'same', 'to', 'inside', 'within', 'during', 'mac', 'that takes', 'together', 'in all'],
  'until it is switched': ['until', 'while', 'it', 'this', 'that', 'is', 'stays', 'switched', 'on', 'off', 'live', 'enabled'],
  'past a size': ['over', 'under', 'above', 'kb', 'mb', 'gb', 'lines', 'files', 'bytes'],
  'no charge': ['at', 'no', 'new', 'extra', 'added', 'more', 'cost', 'costs', 'charge', 'charges', 'bill', 'bills', 'money', 'fee', 'fees', 'spending', 'paid service', 'by use', 'free of charge', 'none', 'nothing', 'is', 'billed'],
  'a plan already paid for': ['on', 'within', 'inside', 'under', 'the', 'a', 'an', 'our', 'this', 'that', 'same', 'existing', 'current', 'plan', 'which', 'we', 'it', 'they', 'these', 'those', 'checks', 'sessions', 'runs', 'jobs', 'tests', 'readings', 'reviews', 'suites', 'work', 'is', 'are', 'already', 'paid for', 'pay for', 'pays for', 'use', 'uses', 'used', 'in use'],
  'how it was found': ['estimated', 'measured'],
} as const

const singly = (group: readonly string[]) => group.flatMap(word => word.split(' '))

test('#6071: the words a cost of machine time may hold are this list and no other', () => {
  expect(groups().map(([says, phrases]) => [says, [...phrases]])).toEqual(Object.entries(VOCABULARY).map(([says, phrases]) => [says, [...phrases]]))
  expect([...words()]).toEqual([...new Set(Object.values(VOCABULARY).flatMap(singly))].sort())
  expect(words().length).toBeLessThan(260)
})

test('#6071: every word of the vocabulary is read in every place a start of a part puts it', () => {
  const { starts } = forms()
  expect(starts.length).toBeGreaterThan(5)
  for (const { form, namesMachineWork } of starts) {
    const all = said(form)
    expect(all.length).toBeGreaterThan(0)
    expect(sentBack(namesMachineWork ? all : all.map(each => `${each} per run`))).toEqual([])
    if (!namesMachineWork) expect(taken(all)).toEqual([])
  }
})

test('#6071: every word of the vocabulary is read in every place a qualifier puts it, and a time names machine work only through one that does', () => {
  const { qualifiers } = forms()
  expect(qualifiers.length).toBeGreaterThan(10)
  for (const { form, namesMachineWork } of qualifiers) {
    const all = said(form)
    expect(sentBack(all.map(each => `One more check ${each}`))).toEqual([])
    expect(taken(all.map(each => `About 3 s ${each}`))).toEqual(namesMachineWork ? all.map(each => `About 3 s ${each}`) : [])
  }
})

test('#6071: a no charge, a plan already paid for and how the cost was found are read as a whole part beside machine work, and never with a word after them', () => {
  const beside = forms().beside.flatMap(said)
  expect(beside.length).toBeGreaterThan(40)
  expect(sentBack(beside.map(each => `One more check per push, ${each}`))).toEqual([])
  expect(taken(beside)).toEqual([])
  for (const after of ['until it is on', 'while it stays off', 'until it is live', 'until it is enabled', 'each', 'per run', 'a day', 'over 500 lines', 'together', 'every 5 minutes'])
    expect(taken(beside.filter(each => !each.includes('plan')).map(each => `One more check per push, ${each} ${after}`))).toEqual([])
})

test('#6071: a bare time, with nothing after it but each, together or in all, is read as how long the machine work beside it takes', () => {
  const durations = said(forms().duration)
  expect(sentBack(durations.map(each => `One more check per push, ${each}`))).toEqual([])
  expect(taken(durations)).toEqual([])
})

const OUTSIDE = [
  'paid-tier',
  'pay-per-use',
  'premium',
  'hosted',
  'manual',
  'qa',
  'qa-led',
  'overage',
  'subscription',
  'invoiced',
  'budgeted',
  'surcharged',
  'metered',
  'dollar',
  'runner',
  'cluster',
  'server',
  'xlarge',
  'replica',
  'farm',
  'approval',
  'sign-off',
  'legal',
  'usability',
  'exploratory',
  'tester',
  'babysat',
  'stakeholder',
  'nurse',
  'eyeballed',
  'supervised',
  'planning',
  'training',
  'onboarding',
  'coaching',
  'sales',
  'standup',
  'handover',
  'captain',
  'claude',
  'salesforce',
  'billing',
  'pricing',
  'seat',
  'team',
  'someone',
  'review',
  'money-gate',
  '$5',
  'p\u0430id',
  'paid\u200b',
]

const IN_ONE_PLACE_ONLY = ['paid', 'billed', 'money', 'cost', 'costs', 'charge', 'charges', 'bill', 'bills', 'fee', 'fees', 'spending', 'service', 'free', 'plan', 'our', 'work', 'public', 'repo', 'repository', 'mac', 'none', 'nothing', 'no', 'hand', 'back']

const sentences = (): string[] => {
  const { starts, qualifiers, beside, duration } = forms()
  return [
    ...starts.map(({ form, namesMachineWork }) => `${shortest(form).join(' ')}${namesMachineWork ? '' : ' per run'}`),
    ...qualifiers.map(({ form }) => `One more check ${shortest(form).join(' ')}`),
    ...[...beside, duration].map(form => `One more check per push, ${shortest(form).join(' ')}`),
    'About 3 min of check time per gate run until it is on',
    'A few more readings on each pull request over 150 KB, on the plan these checks already use',
    'One more nightly browser test suite run a night on the public repository, about 2 minutes each, no paid service',
  ]
}

const withWordAt = (sentence: string, word: string, replacing: boolean): string[] => {
  const all = sentence.split(' ')
  return Array.from({ length: all.length + (replacing ? 0 : 1) }, (_, at) => [...all.slice(0, at), word, ...all.slice(at + (replacing ? 1 : 0))].join(' '))
}

test('#6071: every sentence the vocabulary builds is read, and a word from outside it, put in or put in place of a word anywhere in one, is never read', () => {
  const all = sentences()
  expect(all.length).toBeGreaterThan(30)
  expect(sentBack(all)).toEqual([])
  for (const word of OUTSIDE) {
    expect(words()).not.toContain(word)
    expect(taken(all.flatMap(sentence => withWordAt(sentence, word, false)))).toEqual([])
  }
  for (const word of OUTSIDE.slice(0, 6)) expect(taken(all.flatMap(sentence => withWordAt(sentence, word, true)))).toEqual([])
})

test('#6071: a word about money, a plan or a place that the vocabulary holds for one phrase is not read anywhere else', () => {
  const all = sentences()
  for (const word of IN_ONE_PLACE_ONLY) {
    expect(words()).toContain(word)
    expect(taken(all.flatMap(sentence => withWordAt(sentence, word, false)))).toEqual([])
  }
})

test('#6071: no name is read before machine work, an occasion or machine time, whatever its spelling', () => {
  expect(
    taken([
      'A few more pay-per-use reads a day',
      'One more paid-tier run a night',
      'About 3 min of billed-by-the-minute CI per push',
      'About 40 over-allowance builds a week',
      'One more nightly/metered job',
      'A few more pro-plan runs a day',
      'One more bigger-runner build per push',
      'One more hand-checked run a day',
      'One more QA-led check per release',
      'One more paid-only check per release',
      'One more manual-only check per release',
      'A five dollar job a month',
      'Three more overage runs a month',
      'One more subscription job a month',
      'About 20 more invoiced runs a day',
      'About 4 min of large runner CI per push',
      'A second runner job per push',
      'Two hours of cluster machine time a night',
      'About an hour of device farm test time per release',
      'One more xlarge build a day',
      'One more approval gate per release',
      'One more sign-off gate per release',
      'One more legal check per release',
      'Two more usability tests a month',
      'About 5 minutes of nurse check time a day',
      'About 30 minutes of hand test time a week',
      'One more supervised run a night',
      'About 20 minutes per planning session',
      'About 15 minutes per sales offer',
      'Two minutes a day per standup turn',
      'About 15 minutes each time the handover checklist is run',
      'About 5 minutes each time the release captain runs',
      'A few more maps API reads a day',
      'One more Salesforce query per check',
      'About 3 min of check time per money gate run until it is on',
      'About 2 s more per billing page test',
      'One more lessons index build per merge',
      'About 1 minute more per DB replay run',
      'A few more Claude readings on each pull request over 150 KB, on the plan these checks already use',
    ]),
  ).toEqual([])
  expect(
    sentBack([
      'About 3 min of check time per gate run until it is on',
      'About 2 s more test time per browser test',
      'One more build per merge',
      'About 1 minute more of run time per database run',
      'A few more readings on each pull request over 150 KB, on the plan these checks already use',
      'One more nightly browser test run',
      'About 1,800 small database reads a day',
      'Two reads an hour',
      'One more read only query per check',
      'A few minutes of build machine time per merge',
    ]),
  ).toEqual([])
})

test('#6071: a no charge with a condition after it is not read, in a part of its own or after machine work', () => {
  expect(
    taken([
      'One more hourly check, no charge until it is live',
      'A few more runs a day, no cost while it stays off',
      'One more nightly job, none until it is enabled',
      'One more check per push, at no cost until it is on',
      'One more check per push, free of charge while it is on',
      'One more check per push, no paid service until it is off',
      'One more check per push no cost',
      'One more check per push, no cost each',
      'no cost per run',
    ]),
  ).toEqual([])
  expect(sentBack(['One more check per push, at no cost', 'One hourly check, no paid service', 'A few more short runs each morning, no new bill', 'One more check per push until it is on, no charge'])).toEqual([])
})

test('#6071: a time said per session, offer, pull request, deploy, merge, prompt or turn, where a person may be, is machine time only where the part says whose time it is', () => {
  expect(
    taken([
      'About 20 minutes per session',
      'Half an hour per pull request',
      'Half an hour per PR',
      'About 15 minutes per offer',
      'Two minutes a day per turn',
      'About 5 minutes per deploy',
      'About 10 minutes per merge',
      'About 25 s more per merge',
      'A minute a prompt',
      'About 2 minutes on each prompt',
      'About 1.5 s added to every prompt',
      'One more check per release, half an hour a week',
      'One more nightly job, 20 minutes per session',
      'One more nightly job, an hour a week on the nightly job',
      'About 5 minutes each time it runs',
      'About an hour a week in the test suite',
    ]),
  ).toEqual([])
  expect(
    sentBack([
      'About 2 s of hook time per session',
      'About 25 s more check time per merge',
      'About 20 s of CI per pull request',
      'One more check per offer',
      'About 1.5 s of hook time added to every prompt',
      'One more nightly job, about 2 minutes',
      'Two more hooks per tool call, about 30 ms together',
      'One more nightly job of under 2 s a day',
      'About 5 minutes each time the nightly suite runs',
      'A few seconds added to each CI run',
    ]),
  ).toEqual([])
})

test('#6071: a time said per tool call, session start, hand back, push or commit, which are events of a machine, is machine time', () => {
  expect(
    sentBack([
      'About 25 s more per push',
      'About 0.5 s more per tool call',
      'About 8 s more per session start',
      'A few seconds more per hand back',
      'About 2 s more on every commit',
      'About 30 ms a tool call',
      'About 1.5 s added to every tool call',
      'About 2 s more at session start',
    ]),
  ).toEqual([])
  expect(taken(['About 25 s more per planning push', 'About 2 s more at session', 'About 2 s more at the start', 'About 20 minutes at session start for Dan'])).toEqual([])
})

test('#6071: a time is read with the work it is of, when it runs and how long it takes, in the plain orders a session writes them', () => {
  expect(
    sentBack([
      'About 5 min more when the whole suite runs',
      'About 5 min more every time the whole suite runs',
      'One more daily job that takes about a minute',
      'Around 10 s of extra CI on the public repository per pull request',
      'About 2 minutes of more check time per merge',
    ]),
  ).toEqual([])
  expect(taken(['About 5 min more when it runs', 'About 5 min more when Dan runs the suite', 'One more daily job that takes someone a minute', 'Around 10 s of extra per pull request'])).toEqual([])
})

test('#6071: the words of a cost that are not read are quoted with the word the reading stops at', () => {
  expect(standing.notMachineTime('A few more Claude readings on each pull request over 150 KB, on the plan these checks already use')).toEqual([
    '"A few more Claude readings on each pull request over 150 KB" (it stops at "Claude")',
  ])
  expect(standing.notMachineTime('About 3 min of check time per money gate run until it is on')).toEqual(['"per money gate run until it is on" (it stops at "money")'])
  expect(standing.notMachineTime('About 4 min of CI per push on the 8 core runner')).toEqual(['"on the 8 core runner" (it stops at "8")'])
  expect(standing.notMachineTime('One more nightly job on the plan')).toEqual(['"on the plan" (it wants more words after these)'])
  expect(standing.notMachineTime('One more check per release, half an hour a week')).toEqual(['"half an hour a week" (it names no machine work: say whose time it is, as in "3 s of check time")'])
  expect(standing.notMachineTime('About 25 s more per merge')).toEqual(['"About 25 s more per merge" (it names no machine work: say whose time it is, as in "3 s of check time")'])
  expect(standing.notMachineTime('About 30s of check time per 2 runs')).toEqual(['"per 2 runs" (it stops at "2")'])
})

test('#6071: each example the skill and the README give of a cost of machine time reads the way they say it does', () => {
  expect(
    sentBack([
      'About 3 min of check time per gate run',
      'ABOUT 3 MIN OF CHECK TIME PER GATE RUN',
      'One more nightly job',
      'Two more hooks per tool call',
      'A few seconds added to each CI run',
      'About 5 min more each time the whole suite runs',
      'About 3 s each time the nightly suite runs',
      'About 25 s more per push',
      'About 20 s more check time per merge',
      'One more nightly job, about 2 minutes',
      'One more check, no paid service',
      'One more check, at no cost',
      'A few more readings, on the plan these checks already use',
      'One more check, estimated',
      'One more check, measured',
      'One more build per merge',
      'About 3 s of check time',
      'About 3 s more CI',
      'About 3 s per run',
      'About 3 s added to the nightly job',
      'About 3 s added to a run',
      'About 3 s of a run',
      'One more check in a run',
      'One more check on this Mac',
      'One more check on the public repository',
      'One more check until it is on',
      'One more check while it is off',
      'One more check until it is live',
      'One more check until it is enabled',
      'One more reading over 150 KB',
      'One more check per release',
      'About 30 minutes of test time a week',
      'About 3 min of checks per push',
      'A few more database reads a day',
    ]),
  ).toEqual([])
  expect(
    taken([
      'About 3 min of check time per money gate run',
      'About 20 s more per merge',
      'About 20 minutes per session',
      'One more check per release, half an hour a week',
      'Two hours a week on the nightly job',
      'About 2 s more for the nightly job',
      'About 2 s more in the nightly job',
      'One more check, no charge until it is live',
      'One more scheduled job to monitor',
      'About 4 min of CI per push on the 8 core runner',
      'About 20 more runs a day against the budget',
      'One more nightly job, extra RAM',
      'One more approval gate per release',
      'One more paid-tier run a night',
      'About 20 minutes per planning session',
      'About 40 more builds a week on the plan above ours',
      'One more paid-only check per release',
      'One more nightly/metered job',
      'A daily launchd job',
      'About 6 s more each time the style check runs',
      'Five more seconds per deploy',
      'One more paid check',
      'About 3 s of money',
      'One more plan',
    ]),
  ).toEqual([])
})

test('#6071: the words about a plan already paid for end their part, so no condition, size or period may follow them', () => {
  expect(
    taken([
      'One more hourly check on the plan we already pay for until it is live',
      'One more hourly check on the plan we already use while it is off',
      'One more hourly check on a plan already paid for until this is switched on',
      'About 3 min of check time per push on the plan these checks already use until it is live',
      'One more nightly job on the plan we already use above 100 gb',
      'One more nightly scan on the plan that is already in use over 500 gb',
      'One more check on the plan we already pay for every month',
      'One more hourly check, on the plan we already pay for until it is live',
    ]),
  ).toEqual([])
  const plans = forms().beside.flatMap(said).filter(each => each.includes('plan'))
  expect(plans.length).toBeGreaterThan(30)
  for (const after of ['until it is on', 'while it stays off', 'until it is live', 'above 100 gb', 'over 500 lines', 'every month', 'a day', 'per run', 'each', 'together', 'every 5 minutes', 'on this mac'])
    expect(taken(plans.flatMap(each => [`One more check ${each} ${after}`, `One more check per push, ${each} ${after}`]))).toEqual([])
  expect(sentBack(plans.flatMap(each => [`One more check ${each}`, `One more check per push until it is on ${each}`, `One more check per push, ${each}`]))).toEqual([])
  expect(
    sentBack([
      'A few more readings on each pull request over 150 KB, on the plan these checks already use',
      'A few more readings on each pull request over 150 KB on the plan these checks already use',
      'One more hourly check on the plan we already pay for',
      'About 3 min of check time per push on the plan these checks already use',
    ]),
  ).toEqual([])
  expect(standing.notMachineTime('One more hourly check on the plan we already pay for until it is live')).toEqual(['"on the plan we already pay for until it is live" (it stops at "until")'])
})

test('#6071: the vocabulary holds the name of no service, so a check, a job or CI said with one goes back', () => {
  for (const name of ['github', 'gitlab', 'salesforce', 'claude', 'slack', 'datadog', 'vercel', 'cloudflare', 'supabase', 'playwright', 'launchd']) expect(words()).not.toContain(name)
  expect(taken(['About 150 minutes of GitHub CI a month', 'One more GitHub check per push', 'Two more GitHub jobs per pull request', 'Two GitHub reads an hour', 'Up to 4 more GitHub reads a day'])).toEqual([])
  expect(sentBack(['About 150 minutes of CI a month', 'One more check per push', 'Two more jobs per pull request', 'Two reads an hour', 'Up to 4 more reads a day'])).toEqual([])
  expect(standing.notMachineTime('About 150 minutes of GitHub CI a month')).toEqual(['"of GitHub CI a month" (it stops at "GitHub")'])
})

test('#6071: a time said on, for or in the job, a job or this job names no machine work, and said on each or for every job it reads as per job does', () => {
  expect(
    taken([
      'Two hours a week on the nightly job',
      'Two hours a week for a nightly job',
      'Two hours a week in this nightly job',
      'Half an hour a day for the build',
      'About 20 minutes on that check',
    ]),
  ).toEqual([])
  expect(
    sentBack([
      'Roughly 2 more minutes on each full suite run',
      'Two hours a week on each nightly job',
      'Two hours a week for every nightly job',
      'Two hours a week per nightly job',
      'About 3 s more each nightly job',
      'About 3 s added to the nightly job',
      'One more check on the nightly job',
      'About 3 s on each tool call',
    ]),
  ).toEqual([])
  expect(standing.notMachineTime('Two hours a week on the nightly job')).toEqual(['"Two hours a week on the nightly job" (it names no machine work: say whose time it is, as in "3 s of check time")'])
})

test('#6071: after a time, reading and read name no machine work, since a person reads too; a count of them still does, and so does a time said each time the reading runs', () => {
  expect(
    taken([
      'About 20 minutes of reading a week',
      'About 10 minutes of reading test runs per week',
      'Two hours of reading a week',
      'About 20 minutes of read a week',
      'About 10 minutes of test reading per week',
      'About 20 minutes of the reading a week',
      'About 20 minutes of this nightly read a week',
      'About 20 minutes per reading',
      'About 20 minutes on each reading',
      'Half an hour a reading',
      'An hour a read',
      'About 20 minutes added to each reading',
      'The reading takes about 20 minutes a week',
      'Slightly longer reading each morning',
    ]),
  ).toEqual([])
  expect(
    sentBack([
      'One more reading per push',
      'A few more readings on each pull request over 150 KB, on the plan these checks already use',
      'One more read per pull request, about 10 minutes',
      'A nightly read of about 2 minutes',
      'One more check per reading',
      'One more job a reading',
      'One more check added to each reading',
      'About 3 s of check time per reading',
      'About 20 minutes of reads a week',
      'About 20 minutes of readings a week',
      'About 3 s more each time the reading runs',
    ]),
  ).toEqual([])
  expect(standing.notMachineTime('About 20 minutes of reading a week')).toEqual(['"of reading a week" (it stops at "reading")'])
  expect(standing.notMachineTime('About 20 minutes per reading')).toEqual(['"About 20 minutes per reading" (it names no machine work: say whose time it is, as in "3 s of check time")'])
})

test('#6071: after a word that counts without a number, reading and read name no machine work, and readings and reads still do', () => {
  expect(
    taken([
      'About 20 minutes, some extra reading a week',
      'Some reading a week',
      'Some extra read a week',
      'Some nightly reading',
      'A few more reading a week',
      'A couple of extra read a week',
      'Several reading a week',
      'Few reading a week',
      'About a few more reading a week',
      'One more check, some reading a week',
      'More reading a week',
      'Extra reading each week',
      'About 20 minutes more reading a week',
    ]),
  ).toEqual([])
  expect(
    sentBack([
      'About 20 minutes, some extra readings a week',
      'Some extra reads a week',
      'A few more readings a week',
      'A couple of reads a day',
      'Several more reads per push',
      'Some extra checks a week',
      'A few more nightly jobs',
      'One more reading per push',
      'Two extra reads a week',
      'An extra read a week',
      'A few seconds of check time per push',
      'Some more check time per push',
    ]),
  ).toEqual([])
  expect(standing.notMachineTime('About 20 minutes, some extra reading a week')).toEqual(['"some extra reading a week" (it stops at "reading")'])
})
