import { expect } from 'claude-code/testing'
import { test } from './mod-kit/tests/hang-ceiling.ts'
import { promptCut, stopCut } from '../hooks/register.ts'

// #3655: Claude Code skips a tool.call hook that throws, as it skips one cut at its 10 seconds, and
// with no catch the call then goes on with nothing of this mod's having judged it. Here
// mod-kit is not loaded, so its screen, which the hook asks before anything else, is not there
// and the hook throws before it answers.
// The registration's catch, built by mod-kit's hooks/hold.ts, answers in its place. What that catch
// answers case by case (a timeout, a failure, a call already passed on) is pinned in mod-kit's
// tests/hold.test.ts; a cut for time is measured live, since a test would wait ten real seconds.
const CASES: [string, Record<string, unknown>, string][] = [
  ['its own tool', { tool: 'mcp__job-watcher__keep_job', task_id: 'b1', name: 'dev server', reason: 'it serves the page under test' }, 'Blocked: the job watcher could not finish answering this call to its own tool (it failed), so the call was refused. What it had done by then stands, so check before sending the call again. If it keeps happening, tell Dan.'],
]

for (const [what, call, words] of CASES)
  test(`#3655: ${what} whose hook throws is refused in the mod's name, and nothing runs beneath`, async ($, on) => {
    const ran: string[] = []
    on('tool.call', async (_$, e) => (ran.push(String(e.tool)), { result: 'ran' }))
    const r = await $.tool.call({ ...call, tool_use_id: 't1' } as never)
    expect(r.deny).toBe(words)
    expect(ran).toEqual([])
  })

// #3655: a subagent's stop. The hook at a subagent's end is cut and skipped the same way, and with
// no catch the subagent then stopped with nothing having checked what it left running. Its catch
// refuses the stop once, and lets the agent's next stop go ahead, so a check that keeps failing
// never holds an agent for good.
// No test can make that hook fail before it answers: each of its engine calls is guarded, the
// engine hands it the stop as plain data, so a stop cannot carry a reading that throws, and a
// test's own `$` may not make the watcher's engine calls for it. So what its catch answers
// (stopCut) is asked here directly, over a store in memory that also answers the engine's reads and
// writes of the same fact: the stops the hook does judge go through the hook itself, at
// classic.SubagentStop, and both sides read one record of which agents were refused unchecked.
// That the catch is on the registration is tools/check-mod-guard-catch.sh's to hold, and a real
// cut is measured live.
type Stopped = { block?: string }
type Keyed = { plugin?: string; key?: string; value?: unknown; ifVersion?: number }
type Hooks = (event: string, hook: (_$: never, e: Keyed, next: (e: never) => Promise<unknown>) => unknown) => unknown
const ours = (e: Keyed, key: string) => e.plugin === 'job-watcher' && e.key === key
const stops = (register: unknown) => {
  const on = register as Hooks
  const kept = new Map<string, { value: unknown; version: number }>()
  const get = (key: string) => kept.get(key) ?? { value: undefined, version: 0 }
  const set = (key: string, value: unknown, ifVersion?: number) => {
    const now = get(key)
    if (ifVersion !== undefined && ifVersion !== now.version) return { isSet: false, version: now.version }
    kept.set(key, { value, version: now.version + 1 })
    return { isSet: true, version: now.version + 1 }
  }
  const w = {
    beneath: 0,
    starters: {} as Record<string, string>,
    unwritable: false,
    notices: () => ((get('notices').value ?? []) as { text: string }[]).map(n => n.text),
    // What stopCut asks of the engine, answered from the store above.
    $: {
      state: {
        get: async (at: Keyed) => get(String(at.key)),
        set: async (at: Keyed, value: unknown, o?: { ifVersion?: number }) => {
          if (w.unwritable && at.key === 'cutStops') throw new Error('state store unavailable')
          return set(String(at.key), value, o?.ifVersion)
        },
      },
      agent: { list: async () => [] },
      ui: { log: async () => undefined },
    },
  }
  on('classic.SubagentStop', () => {
    w.beneath += 1
    return {}
  })
  on('state.get', async (_$, e, next) => (ours(e, 'startedBy') ? { value: { value: w.starters, version: 1 } } : ours(e, 'cutStops') ? { value: get('cutStops') } : next(e as never)))
  on('state.set', async (_$, e, next) => (ours(e, 'cutStops') ? { value: set('cutStops', e.value, e.ifVersion) } : next(e as never)))
  return w
}
// A stop the hook had not answered when it failed: what the catch answers for it.
const failed = async (w: ReturnType<typeof stops>, agent: string, cut = 'throw') => ((await stopCut(w.$ as never, { agent_id: agent }, { kind: cut })) ?? {}) as Stopped
// A stop the hook judges.
const judged = async ($: unknown, agent: string, tasks: unknown[]) =>
  (await ($ as { classic: { SubagentStop: (e: never) => Promise<unknown> } }).classic.SubagentStop({ hook_event_name: 'SubagentStop', agent_id: agent, agent_type: 'general-purpose', stop_hook_active: false, background_tasks: tasks } as never)) as Stopped
const shell = (id: string, command: string) => ({ id, type: 'shell', status: 'running', description: command, command })
const stopCutWords = (why: string) =>
  `Blocked: the job watcher could not check what background work you still hold (${why}), so this stop was refused, once. This is not a finding that you hold any. Look for yourself: wait in the foreground for any background command, Monitor or agent you started that is still running, or stop it with TaskStop, then hand back your report. Your next stop goes ahead whether or not the watcher can check it.`
const STOP_CUT = stopCutWords('it failed')
const HELD = 'You still hold background work you started: mon1 (gh run watch 99).'

test("#3655: a subagent's stop the hook could not answer is refused once, in words saying the watcher could not check, and its next one goes ahead, said to this conversation", async ($, on) => {
  const w = stops(on)
  expect((await failed(w,'a1')).block).toBe(STOP_CUT)
  expect(w.notices()).toEqual([])
  expect((await failed(w,'a1')).block).toBeUndefined()
  expect(w.notices()).toEqual([
    'The background job watcher could not check what agent "a background agent" (a1) left running when it stopped (it failed), at two stops running, so the second went ahead unchecked. If it may have left background work running, ask it, or stop the work with TaskStop.',
  ])
  // Once is once a run of failed stops, not once a session: the stop that went ahead ended the run.
  expect((await failed(w,'a1')).block).toBe(STOP_CUT)
})

test('#3655: a stop cut for time says it ran out of time, and one with no agent named is never refused', async ($, on) => {
  const w = stops(on)
  expect((await failed(w,'a1', 'timeout')).block).toBe(stopCutWords('it ran out of time'))
  expect((await failed(w,'')).block).toBeUndefined()
  expect((await failed(w,'')).block).toBeUndefined()
})

test('#3655: once is kept for each agent, so two subagents whose stops fail at the same time are each refused once', async ($, on) => {
  const w = stops(on)
  const [one, two] = await Promise.all([failed(w,'a1'), failed(w,'a2')])
  expect(one.block).toBe(STOP_CUT)
  expect(two.block).toBe(STOP_CUT)
  // The first agent's next stop going ahead takes nothing from the second's.
  expect((await failed(w,'a1')).block).toBeUndefined()
  expect((await failed(w,'a2')).block).toBeUndefined()
})

test('#3655: a subagent refused once for a failed check, that works on and stops holding real work, is refused for the work, never waved through as its second stop', async ($, on) => {
  const w = stops(on)
  w.starters = { mon1: 'a1' }
  expect((await failed(w,'a1')).block).toBe(STOP_CUT)
  expect((await judged($, 'a1', [shell('mon1', 'gh run watch 99')])).block).toContain(HELD)
  expect(w.beneath).toBe(0)
  // That stop was checked, so the run of failed stops ended there: the next failed one is refused.
  expect((await failed(w,'a1')).block).toBe(STOP_CUT)
})

test('#3655: a stop the hook can judge is judged as before: held for work the agent started, let go with none, and never refused for a failed check', async ($, on) => {
  const w = stops(on)
  w.starters = { mon1: 'a1' }
  expect((await judged($, 'a1', [shell('mon1', 'gh run watch 99')])).block).toContain(HELD)
  expect((await judged($, 'a1', [])).block).toBeUndefined()
  expect((await judged($, 'a2', [shell('mon1', 'gh run watch 99')])).block).toBeUndefined()
  expect(w.beneath).toBe(2)
  expect(w.notices()).toEqual([])
})

test('#3655: a failed stop that cannot be recorded goes ahead and is said, since a refusal that cannot be counted could hold the agent for good', async ($, on) => {
  const w = stops(on)
  w.unwritable = true
  expect((await failed(w,'a1')).block).toBeUndefined()
  expect(w.notices()).toEqual([
    'The background job watcher could not check what agent "a background agent" (a1) left running when it stopped (it failed), and could not record that (state store unavailable), so the stop went ahead unchecked. If it may have left background work running, ask it, or stop the work with TaskStop.',
  ])
})

// #3655: a permission prompt. The hook there denies a subagent's git command that reads standard
// input's device path, since nobody can answer the prompt it raises (#1765). Cut or thrown with no
// catch it was skipped, and that prompt was left waiting. Its catch denies a subagent's prompt for
// a command naming that path, which is the only kind the hook judges, and leaves every other
// prompt as it was: this conversation's is Dan's to answer, and nothing is ever allowed here.
// This hook fails in the engine only on the path that judges, where `fails` names the engine call
// refused beneath it. On the path that passes a prompt on, its one engine call is a line to the
// debug log, and the engine drops a log line that fails rather than throwing it into the hook. So
// what the catch answers for a prompt the hook passes on (promptCut) is asked directly, as stopCut
// is, and that the catch is on the registration is tools/check-mod-guard-catch.sh's to hold.
type Asked = { decision?: { behavior: string; message?: string } }
const HUNG_COMMIT = "git -C /private/tmp/wt commit -q -F /dev/stdin <<'EOF'\nHold the guard\nEOF"
const PROMPT_CUT =
  "REFUSED (job-watcher, at the permission prompt): the job watcher could not check agent a1's command (it failed). It names standard input's device path, and a subagent's git command that reads that path is left waiting on a prompt nobody can answer, so this prompt was denied unjudged rather than left waiting. Write the message to a file and pass -F <file>, or use -F - (claude-config#1765)."
const prompts = (register: unknown, fails: 'env.get' | 'ui.log') => {
  const on = register as Hooks
  const w = { beneath: 0 }
  on('classic.PermissionRequest', () => {
    w.beneath += 1
    return {}
  })
  on(fails, () => ({ deny: 'the engine call failed' }))
  return w
}
const asks = async ($: unknown, tool_name: string, tool_input: Record<string, unknown>, agent?: string) =>
  (await ($ as { classic: { PermissionRequest: (e: never) => Promise<unknown> } }).classic.PermissionRequest({ hook_event_name: 'PermissionRequest', session_id: 's1', transcript_path: '/tmp/s1.jsonl', cwd: '/repo', tool_name, tool_input, ...(agent ? { agent_id: agent } : {}) } as never)) as Asked

test("#3655: a subagent's prompt for a command naming standard input's device path, whose hook throws, is denied in words saying why, and nothing beneath is asked", async ($, on) => {
  const w = prompts(on, 'env.get')
  expect((await asks($, 'Bash', { command: HUNG_COMMIT }, 'a1')).decision).toEqual({ behavior: 'deny', message: PROMPT_CUT })
  expect(w.beneath).toBe(0)
})

test('#3655: a line to the debug log that fails does not make the hook throw, so a prompt it passes on is still passed on by the hook itself', async ($, on) => {
  const w = prompts(on, 'ui.log')
  expect((await asks($, 'Bash', { command: HUNG_COMMIT })).decision).toBeUndefined()
  expect((await asks($, 'Bash', { command: 'npm test' }, 'a1')).decision).toBeUndefined()
  expect(w.beneath).toBe(2)
})

// A prompt the hook had not answered when it failed: what the catch answers for it.
const quietLog = async () => undefined
const cutPrompt = async (tool_name: string, tool_input: Record<string, unknown>, agent?: string, log: () => Promise<undefined> = quietLog) =>
  ((await promptCut({ ui: { log } } as never, { tool_name, tool_input, ...(agent ? { agent_id: agent } : {}) }, { kind: 'throw' })) ?? {}) as Asked

test("#3655: this conversation's prompt the hook could not answer gets no answer from the catch, so it is left as it was, for Dan to answer", async () => {
  expect((await cutPrompt('Bash', { command: HUNG_COMMIT })).decision).toBeUndefined()
  expect((await cutPrompt('Write', { file_path: '/dev/stdin', content: 'x' })).decision).toBeUndefined()
})

test("#3655: a subagent's prompt the hook never judges (another tool, a command not naming the path) gets no answer from the catch, as the hook passes it on", async () => {
  expect((await cutPrompt('Write', { file_path: '/dev/stdin', content: 'x' }, 'a1')).decision).toBeUndefined()
  expect((await cutPrompt('Bash', { command: 'npm test' }, 'a1')).decision).toBeUndefined()
  // Asked the same way, the one kind the hook judges is denied, so the catch asked here is the one that answers.
  expect((await cutPrompt('Bash', { command: HUNG_COMMIT }, 'a1')).decision).toEqual({ behavior: 'deny', message: PROMPT_CUT })
})

test("#3655: the denial stands when the catch's own line to the debug log throws", async () => {
  const brokenLog = async () => {
    throw new Error('the debug log is unavailable')
  }
  expect((await cutPrompt('Bash', { command: HUNG_COMMIT }, 'a1', brokenLog)).decision).toEqual({ behavior: 'deny', message: PROMPT_CUT })
})
