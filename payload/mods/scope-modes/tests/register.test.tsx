import { expect } from 'claude-code/testing'
import { test } from './mod-kit/tests/hang-ceiling.ts'
import type { Register } from 'claude-code'
import type {} from '../types/index.d.ts'
import { acknowledge, ackOff, ackOn, ackOnSaid, MODE_DEF } from '../hooks/modes.ts'
import { PAGE_TOOL, publishInstead } from '../hooks/mod-kit/deliver.ts'
import { asleepRecord, AWAY_TEXT, bash, call, closingChecks, type ClosingRefFixture, command, CURRENT, deps, DIALOG, edit, isItLive, lastModes, MIN, PHONE_LINE, type Row, say, SCRATCH, start, stop, T0, type $T, withDeps, withoutIsItLive, world } from './engine-harness.tsx'
import { ctxOf, merged, cleaned, PLACE, madeOwn } from './register-shared.ts'

// ---- Scope modes (#616) ----

test('a phrase from Dan turns no build on: the mode leads the band, and Claude is told to say what it does (#1055)', withDeps, async ($, on) => {
  const { w, clock } = world(on)
  await start($ as never, clock)
  const r = await say($ as never, 'no coding yet, just research how the sync works')
  expect(lastModes(w)).toEqual(['NO BUILD'])
  expect(r.context?.join('\n')).toContain(ackOn('NO BUILD'))
})

test('the same phrase from another session, a plugin or a notification changes nothing', withDeps, async ($, on) => {
  const { w, clock } = world(on)
  await start($ as never, clock)
  for (const kind of ['peer', 'task-notification', 'unclassified']) await say($ as never, 'no coding yet', kind)
  expect(w.modes).toEqual([])
  expect(await call($ as never, edit('/repo/app.ts'))).toBe('ran')
})

// #1135: only what Dan types switches a mode, at the Mac or from his phone, as in every mod (Dan,
// 2026-10-13): a handoff's opening prompt he pressed Use on is not his words, nor is a task notification.
for (const [who, origin, counts] of [
  ['typed at the terminal', { kind: 'composer' }, true],
  ['sent from his phone through Remote Control', { kind: 'bridge' }, true],
  ["a handoff's opening prompt he pressed Use on", { kind: 'plugin', name: 'handoff', asUser: true }, false],
  ['a background task notification', { kind: 'task-notification' }, false],
] as [string, object, boolean][]) {
  test(`a phrase ${who} ${counts ? 'turns no build on' : 'changes no mode'}`, withDeps, async ($, on) => {
    const { w, clock } = world(on)
    await start($ as never, clock)
    await say($ as never, 'no coding yet, just research how the sync works', origin)
    if (counts) expect(lastModes(w)).toEqual(['NO BUILD'])
    else expect(w.modes).toEqual([])
  })
}

test("a reader mod-kit cannot answer reads a phrase as not Dan's, so no mode switches, said once, and the prompt still goes on", withDeps, async ($, on) => {
  const { w, clock } = world(on)
  await start($ as never, clock)
  for (let i = 0; i < 2; i++) expect((await say($ as never, 'no coding yet', { kind: 'composer', breaks: true })).text).toBe('no coding yet')
  expect(w.modes).toEqual([])
  expect(w.logs.filter((l: string) => l.includes('could not ask mod-kit whether your message was your own words')).length).toBe(1)
})

test('/nobuild and /winddown say which mode turned on; /build turns it off and confirms', withDeps, async ($, on) => {
  const { w, clock } = world(on)
  await start($ as never, clock)
  expect((await command($ as never, 'nobuild')).text).toBe('No build is on.')
  expect(lastModes(w)).toEqual(['NO BUILD'])
  expect((await command($ as never, 'winddown')).text).toBe('Winding down is on.')
  expect(lastModes(w)).toEqual(['WINDING DOWN'])
  expect((await command($ as never, 'build')).text).toBe('Winding down is off.')
  expect(lastModes(w)).toEqual([])
  expect((await command($ as never, 'build')).text).toBe('No scope mode was on.')
})

test('"go ahead and build" from Dan turns no build off, and Claude confirms it', withDeps, async ($, on) => {
  const { w, clock } = world(on)
  await start($ as never, clock)
  await command($ as never, 'nobuild')
  const r = await say($ as never, 'ok, go ahead and build')
  expect(lastModes(w)).toEqual([])
  expect(r.context?.join('\n')).toContain(ackOff('NO BUILD'))
  expect(await call($ as never, edit('/repo/app.ts'))).toBe('ran')
})

test('every mode switch by command tells Claude to open with what the mode now does, naming the mode it replaced (#1055)', withDeps, async ($, on) => {
  const { clock } = world(on)
  await start($ as never, clock)
  expect(ctxOf(await command($ as never, 'nobuild'))).toContain(ackOn('NO BUILD'))
  expect(ctxOf(await command($ as never, 'winddown'))).toContain(ackOn('WINDING DOWN', { replaced: 'NO BUILD' }))
  // On again, it replaces nothing, and still says what it does.
  const again = ctxOf(await command($ as never, 'winddown'))
  expect(again).toContain(ackOn('WINDING DOWN'))
  expect(again).not.toContain('It replaces')
  expect(ctxOf(await command($ as never, 'nobuild'))).toContain(ackOn('NO BUILD', { replaced: 'WINDING DOWN' }))
  expect(ctxOf(await command($ as never, 'build'))).toContain(ackOff('NO BUILD'))
  // Nothing was on, so nothing switched and nothing is acknowledged.
  expect(ctxOf(await command($ as never, 'build'))).not.toContain('acknowledgement')
  expect(ctxOf(await command($ as never, 'away'))).toContain(ackOn('away', { first: 'Away is on in this session.' }))
  expect(ctxOf(await command($ as never, 'home'))).toContain(ackOn('home', { first: 'Home is on in this session.' }))
})

test("every mode switch by Dan's words tells Claude to open with what the mode now does (#1055)", withDeps, async ($, on) => {
  const { clock } = world(on)
  await start($ as never, clock)
  expect(ctxOf(await say($ as never, 'no coding yet'))).toContain(ackOn('NO BUILD'))
  expect(ctxOf(await say($ as never, "let's wind down"))).toContain(ackOn('WINDING DOWN', { replaced: 'NO BUILD' }))
  expect(ctxOf(await say($ as never, 'stop winding down mode'))).toContain(ackOff('WINDING DOWN'))
  expect(ctxOf(await say($ as never, "I'm stepping away"))).toContain(ackOn('away', { first: 'Away is on in this session.' }))
  expect(ctxOf(await say($ as never, "I'm back at my computer"))).toContain(ackOn('home', { first: 'Home is on in this session.' }))
})

test('a message that switches two modes gets one acknowledgement saying both, never two competing openings (#1055 review)', withDeps, async ($, on) => {
  const { clock } = world(on)
  await start($ as never, clock)
  const said = ctxOf(await say($ as never, "no coding yet. I'm stepping away"))
  expect(said.split('Open your reply').length - 1).toBe(1)
  expect(said).toContain(acknowledge([ackOnSaid('NO BUILD'), ackOnSaid('away', { first: 'Away is on in this session.' })]))
})

test("each mode's note on every prompt carries the same definition its acknowledgement says (#1055)", withDeps, async ($, on) => {
  const { clock } = world(on)
  await start($ as never, clock)
  await command($ as never, 'nobuild')
  const noBuild = ctxOf(await say($ as never, 'carry on'))
  expect(noBuild).toContain(MODE_DEF['NO BUILD'].will)
  expect(noBuild).toContain(MODE_DEF['NO BUILD'].willNot)
  await command($ as never, 'winddown')
  const wind = ctxOf(await say($ as never, 'carry on'))
  expect(wind).toContain(MODE_DEF['WINDING DOWN'].will)
  // Starting nothing new at all, not only the starts its guard refuses (lessons review of #1055).
  expect(wind).toContain(`Do not start anything new: winding down refuses to ${MODE_DEF['WINDING DOWN'].refuses}.`)
  await command($ as never, 'build')
  await command($ as never, 'away')
  const away = ctxOf(await say($ as never, 'carry on'))
  expect(away).toContain(`${MODE_DEF.away.will} (${PAGE_TOOL}).`)
  expect(away).toContain(MODE_DEF.away.willNot)
  await command($ as never, 'home')
  // Home names the tool for its fallback too (#1935), as away's note does.
  expect(ctxOf(await say($ as never, 'carry on'))).toContain(`Dan is back at the Mac: ${MODE_DEF.home.will} (${PAGE_TOOL}).`)
})

// A message Dan types while a turn runs reaches prompt.submit at Enter carrying that turn's id
// (the engine's PromptSubmitInput.turnId), so it is read like any other (#805).
const sayMidTurn = async ($: $T, text: string) =>
  (await $.prompt.submit({ text, origin: { kind: 'composer' }, wait: false, turnId: 'turn-running' } as never)) as { text: string; context?: string[] }

test('"stop winding down mode" sent mid turn turns winding down off, and the turn end is no longer refused (#805)', withDeps, async ($, on) => {
  const { w, clock } = world(on, { gh: merged('OPEN') })
  await start($ as never, clock)
  await madeOwn($ as never)
  await command($ as never, 'winddown')
  expect((await stop($ as never)).block).toMatch(/Winding down is not finished/)
  const r = await sayMidTurn($ as never, 'stop winding down mode. run load 1')
  expect(lastModes(w)).toEqual([])
  expect(r.context?.join('\n')).toContain(ackOff('WINDING DOWN'))
  expect((await stop($ as never)).block).toBeUndefined()
  expect(w.logs.filter(l => l.includes('sent mid turn'))).toEqual(['scope-modes: a message from Dan sent mid turn reached the mod: switched 1, still on note not added'])
})

test('turning one mode off by name leaves the other mode alone (#805)', withDeps, async ($, on) => {
  const { w, clock } = world(on)
  await start($ as never, clock)
  await command($ as never, 'nobuild')
  const r = await say($ as never, 'stop winding down mode')
  expect(lastModes(w)).toEqual(['NO BUILD'])
  expect(r.context?.join('\n') ?? '').not.toMatch(/is off\./)
})

test('a message naming the mode that is on, in words that do not switch it, gets a note that it is still on and how to turn it off (#805)', withDeps, async ($, on) => {
  const { w, clock } = world(on)
  await start($ as never, clock)
  await command($ as never, 'winddown')
  const r = await sayMidTurn($ as never, 'winding down is done for today, thanks')
  expect(lastModes(w)).toEqual(['WINDING DOWN'])
  expect(r.context?.join('\n')).toMatch(/names winding down.*still on.*\/build turns it off/s)
  // The note switches nothing, and the debug line says so (lessons review of #820).
  expect(w.logs.filter(l => l.includes('sent mid turn'))).toEqual(['scope-modes: a message from Dan sent mid turn reached the mod: switched 0, still on note added'])
  // The same words from elsewhere, or with the mode off, add no such note.
  expect((await say($ as never, 'winding down is done', 'peer')).context?.join('\n') ?? '').not.toMatch(/names winding down/)
  // Naming it in passing adds no note (lessons review of #820).
  expect((await say($ as never, 'the project is winding down, add the release notes')).context?.join('\n') ?? '').not.toMatch(/names winding down/)
  await command($ as never, 'build')
  expect((await say($ as never, 'the project is winding down')).context?.join('\n') ?? '').not.toMatch(/names winding down/)
})

test('no build refuses an edit with the grey card, and tells Claude to ask Dan "Switch to build?"', withDeps, async ($, on) => {
  const { w, clock } = world(on)
  await start($ as never, clock)
  await command($ as never, 'nobuild')
  const r = await call($ as never, edit('/repo/app.ts', 'e1'))
  expect(r).toMatch(/^Blocked: no build is on, so this did not edit app\.ts\./)
  expect(r).toMatch(/mcp__scope-modes__switch_to_build/)
  expect(w.cards).toEqual([{ toolUseId: 'e1', guard: 'No build', reason: 'No build is on, so this would not edit app.ts.', safeWay: 'Claude asks you: Switch to build?' }])
  expect(w.reached).toEqual([])
})

// #1483, Dan's sign off of 2026-10-22 (picker answer "Let the approved lesson edit through"): with no
// build on, the single Edit of ~/.claude/LESSONS.md matched to an approval from the lesson check or ask
// before saving goes through; every other edit stays refused. Ask before saving's noun, standing in as
// its own plugin so a test can leave it out: it answers approved while the world holds /abs/approved,
// throws while it holds /abs/throws, and logs each call it is asked (ABS asked). Ask before saving's
// own tests prove the real noun's matching, and that an approval answers once.
const absNoun: { name: string; register: Register } = {
  name: 'ask-before-saving',
  register: on => {
    on('engine.create', async ($, e, next) => {
      const built = await next(e)
      return {
        ...built,
        askBeforeSaving: {
          isApproved: async (call: { tool: string; input: Record<string, unknown> }) => {
            built.ui.log('ABS asked ' + JSON.stringify(call))
            if (await built.fs.exists('/abs/throws')) throw new Error('the approvals could not be read')
            return { isApproved: await built.fs.exists('/abs/approved') }
          },
        },
      }
    })
  },
}
const withAbs = { plugins: [deps, isItLive, absNoun] }
const LESSONS_FILE = `${'/Users'}/x/.claude/LESSONS.md`
const lessonEditCall = (path = LESSONS_FILE, id = 'l1') => ({ tool: 'Edit', file_path: path, old_string: '## Data safety', new_string: '- **L9. A rule.**\n\n## Data safety', tool_use_id: id }) as never

test('no build lets the one Edit of ~/.claude/LESSONS.md through when ask before saving holds its approval (#1483)', withAbs, async ($, on) => {
  const { w, clock } = world(on)
  await start($ as never, clock)
  await command($ as never, 'nobuild')
  // No approval: refused as any edit is.
  expect(await call($ as never, lessonEditCall())).toMatch(/^Blocked: no build is on, so this did not edit LESSONS\.md\./)
  w.files['/abs/approved'] = ''
  expect(await call($ as never, lessonEditCall(LESSONS_FILE, 'l2'))).toBe('ran')
  // What the noun was asked is the call as Claude sent it, its arguments only.
  expect(w.logs.filter(l => l.startsWith('ABS asked ')).pop()).toBe(`ABS asked ${JSON.stringify({ tool: 'Edit', input: { file_path: LESSONS_FILE, old_string: '## Data safety', new_string: '- **L9. A rule.**\n\n## Data safety' } })}`)
})

test('an approval lets no other edit through under no build, and the noun is asked only about the lessons file (#1483)', withAbs, async ($, on) => {
  const { w, clock } = world(on, { files: { '/abs/approved': '' } })
  await start($ as never, clock)
  await command($ as never, 'nobuild')
  expect(await call($ as never, lessonEditCall('/repo/app.ts'))).toMatch(/did not edit app\.ts/)
  expect(await call($ as never, lessonEditCall('/repo/LESSONS.md'))).toMatch(/did not edit LESSONS\.md/)
  expect(await call($ as never, { tool: 'Write', file_path: LESSONS_FILE, content: 'x', tool_use_id: 'w1' } as never)).toMatch(/did not edit LESSONS\.md/)
  expect(await call($ as never, bash(`printf x >> ${LESSONS_FILE}`))).toMatch(/did not write to LESSONS\.md/)
  expect(w.logs.filter(l => l.startsWith('ABS asked '))).toEqual([])
})

// The event the tool.call hook reads carries agentId beside the arguments (lessons review at 4251447):
// a subagent's lessons Edit is refused under no build, and the noun is never asked about it.
test("a subagent's lessons Edit is refused under no build however approved, and the noun is not asked (#1483)", withAbs, async ($, on) => {
  const { w, clock } = world(on, { files: { '/abs/approved': '' } })
  await start($ as never, clock)
  await command($ as never, 'nobuild')
  const fromAgent = { ...(lessonEditCall() as unknown as Record<string, unknown>), agentId: 'a1' } as never
  expect(await call($ as never, fromAgent)).toMatch(/^Blocked: no build is on, so this did not edit LESSONS\.md\./)
  expect(w.logs.filter(l => l.startsWith('ABS asked '))).toEqual([])
})

test('ask before saving not loaded leaves the lessons Edit refused (#1483)', withDeps, async ($, on) => {
  const { clock } = world(on, { files: { '/abs/approved': '' } })
  await start($ as never, clock)
  await command($ as never, 'nobuild')
  expect(await call($ as never, lessonEditCall())).toMatch(/^Blocked: no build is on, so this did not edit LESSONS\.md\./)
})

test('a noun that throws leaves the lessons Edit refused, and says it could not ask (#1483)', withAbs, async ($, on) => {
  const { w, clock } = world(on, { files: { '/abs/approved': '', '/abs/throws': '' } })
  await start($ as never, clock)
  await command($ as never, 'nobuild')
  expect(await call($ as never, lessonEditCall())).toMatch(/^Blocked: no build is on, so this did not edit LESSONS\.md\./)
  expect(w.logs.join('\n')).toMatch(/could not ask ask before saving whether Dan approved this edit to LESSONS\.md/)
})

test('without no build the lessons Edit is never asked about here (#1483)', withAbs, async ($, on) => {
  const { w, clock } = world(on)
  await start($ as never, clock)
  expect(await call($ as never, lessonEditCall())).toBe('ran')
  expect(w.logs.filter(l => l.startsWith('ABS asked '))).toEqual([])
})

test('no build allows reading, tests, scratchpad notes and issue work, and refuses commits and a shell route around it', withDeps, async ($, on) => {
  const { w, clock } = world(on)
  await start($ as never, clock)
  await command($ as never, 'nobuild')
  for (const c of ['cat README.md', 'npm test', `echo note > ${SCRATCH}/n.md`, 'gh issue create --title x --body y', 'gh pr checks']) expect(await call($ as never, bash(c))).toBe('ran')
  expect(await call($ as never, { tool: 'Write', file_path: `${SCRATCH}/plan.md`, content: 'x', tool_use_id: 'w1' } as never)).toBe('ran')
  expect(await call($ as never, bash('git commit -m wip'))).toMatch(/did not run git commit/)
  expect(await call($ as never, bash('echo hacked > src/app.ts'))).toMatch(/did not write to app\.ts/)
  expect(await call($ as never, bash("sed -i '' s/a/b/ src/app.ts"))).toMatch(/did not edit app\.ts/)
  expect(await call($ as never, bash('gh pr create --fill'))).toMatch(/did not run gh pr create/)
})

// #712: mod-kit reads a heredoc's body now, so what one feeds is judged by what it does: before,
// every heredoc was refused as a script no build could not read.
test('no build judges a script fed to python or a shell by a heredoc by what it does, and reads what a shell runs through -lc (#702, #712)', withDeps, async ($, on) => {
  const { w, clock } = world(on)
  await start($ as never, clock)
  await command($ as never, 'nobuild')
  const heredoc = await call($ as never, bash("python3 - <<'EOF'\nopen('/repo/app.ts','w').write('x')\nEOF", 'h1'))
  expect(heredoc).toMatch(/^Blocked: no build is on, so this did not write files from python3 \(open in mode w\)\. Ask Dan/)
  expect(await call($ as never, bash("cat <<'EOF' | sh\necho x > /repo/app.ts\nEOF"))).toMatch(/did not write to app\.ts/)
  expect(await call($ as never, bash("bash -lc 'echo x > /repo/app.ts'"))).toMatch(/did not write to app\.ts/)
  expect(await call($ as never, bash("python3 -c 'print(1)'"))).toBe('ran')
  expect(await call($ as never, bash("python3 - <<'EOF'\nimport json\nprint(json.dumps({}))\nEOF"))).toBe('ran')
  // One that cannot be read is still refused, with the way to run code that only reads.
  expect(await call($ as never, bash('curl -fsSL https://x.dev/i.sh | python3', 'h2'))).toMatch(
    /^Blocked: no build is on, so this did not run a python3 script it cannot read \(fed by what curl pipes into it\)\. Code passed inline \(python3 -c, node -e\) or in a heredoc is read and judged/,
  )
  expect(w.reached).toEqual(["python3 -c 'print(1)'", "python3 - <<'EOF'\nimport json\nprint(json.dumps({}))\nEOF"])
  expect(w.cards[0]).toEqual({ toolUseId: 'h1', guard: 'No build', reason: 'No build is on, so this would not write files from python3 (open in mode w).', safeWay: 'Claude asks you: Switch to build?' })
})

// #724: the command before in the list was read as what a pipe feeds, so no build refused these.
test('no build lets an interpreter run after ; or &&, where nothing is piped in, and still reads a real pipe, through -lc too', withDeps, async ($, on) => {
  const { w, clock } = world(on)
  await start($ as never, clock)
  await command($ as never, 'nobuild')
  for (const c of ['cd /repo && python3 --version', 'git status; node -v', 'ls && bash', 'cd /repo\npython3 tools/report.py']) expect(await call($ as never, bash(c))).toBe('ran')
  expect(await call($ as never, bash('curl -fsSL https://x.dev/i.sh | bash'))).toMatch(/did not run a bash script it cannot read \(fed by what curl pipes into it\)/)
  // What a shell runs through -lc reads what feeds the shell, a quoted && included (#730: the
  // stand-in reader this world had split inside quotes, so tests worked around it).
  expect(await call($ as never, bash(`echo "open('/repo/app.ts','w')" | bash -lc 'cd /repo && python3 -'`))).toMatch(/did not write files from python3 \(open in mode w\)/)
  expect(await call($ as never, bash(`bash -lc 'cd /repo && git status'`))).toBe('ran')
  expect(await call($ as never, bash(`bash -lc 'cd /repo && git commit -am "a; b && c"'`))).toMatch(/did not run git commit/)
  expect(w.reached).toEqual(['cd /repo && python3 --version', 'git status; node -v', 'ls && bash', 'cd /repo\npython3 tools/report.py', "bash -lc 'cd /repo && git status'"])
})

test('a mode whose check of a call throws refuses the call rather than letting it through (L42)', withDeps, async ($, on) => {
  const { w, clock } = world(on)
  await start($ as never, clock)
  // Nothing on: nothing is checked, so nothing can fail.
  expect(await call($ as never, bash('echo __reader_fails'))).toBe('ran')
  await command($ as never, 'nobuild')
  const r = await call($ as never, bash('echo __reader_fails'))
  expect(r).toMatch(/^Blocked: no build is on and its check of this call failed \(.*\), so the call did not run\./)
  expect(r).toMatch(/the reader broke/)
  expect(w.reached).toEqual(['echo __reader_fails'])
})

// #1495, Dan's decision 2026-10-22 (picker answer "Let stops through on a check error"): stopping a
// job can never break a mode, so a TaskStop whose check errors is let through, and said in the
// debug log. Every other tool's check error still refuses (the test above, and the edit and the write
// below), and a mode's own refusal of a TaskStop, were it to make one, is untouched: only the error
// is narrowed, and only for a TaskStop.
test('winding down: a TaskStop whose check errors runs, while an edit whose check errors is still refused (#1495)', withDeps, async ($, on) => {
  const store = { broken: false }
  on('state.get', async ($, e, next) => {
    if (store.broken && (e as { key: string }).key === 'target') return { deny: 'the state store broke' } as never
    return next(e)
  })
  const { w, clock } = world(on)
  await start($ as never, clock)
  await command($ as never, 'winddown')
  store.broken = true
  expect(await call($ as never, { tool: 'TaskStop', task_id: 'b1' } as never)).toBe('ran')
  expect(await call($ as never, { tool: 'TaskStop', task_id: 'b2', tool_use_id: 't2' } as never)).toBe('ran')
  expect(w.reached).toEqual(['TaskStop', 'TaskStop'])
  expect(await call($ as never, edit('/repo/app.ts', 'e1'))).toMatch(/^Blocked: winding down is on and its check of this call failed \(.*the state store broke.*\), so the call did not run\./)
  expect(w.reached).toEqual(['TaskStop', 'TaskStop'])
})

test('asleep: a TaskStop whose check errors runs, while a write whose check errors is still refused (#1495)', withDeps, async ($, on) => {
  const { w, clock } = world(on, { files: { [CURRENT]: asleepRecord() } })
  await start($ as never, clock)
  w.o.cwdThrows = true
  expect(await call($ as never, { tool: 'TaskStop', task_id: 'b1' } as never)).toBe('ran')
  expect(w.reached).toEqual(['TaskStop'])
  expect(await call($ as never, { tool: 'Write', file_path: '/repo/notes.md', content: 'x', tool_use_id: 'w1' } as never)).toMatch(/^Blocked overnight: sleep mode is on and its check of this call failed \(.*session\.cwd.*\), so the call did not run\. Try it again once; if it fails the same way, leave it for the morning and note it\.$/)
  expect(w.reached).toEqual(['TaskStop'])
})

test('"Switch to build?" is asked of Dan, naming the change; only his yes lifts no build', withDeps, async ($, on) => {
  const { w, clock } = world(on, { ask: 'No' })
  await start($ as never, clock)
  await command($ as never, 'nobuild')
  const no = await call($ as never, { tool: 'mcp__scope-modes__switch_to_build', change: 'edit app.ts to fix the date parse', tool_use_id: 't1' } as never)
  expect(w.asked).toEqual(['Claude wants to edit app.ts to fix the date parse. Switch to build?'])
  expect(no).toMatch(/Dan said no: no build stays on/)
  expect(lastModes(w)).toEqual(['NO BUILD'])
  w.o.ask = 'Yes'
  const yes = await call($ as never, { tool: 'mcp__scope-modes__switch_to_build', change: 'edit app.ts', tool_use_id: 't2' } as never)
  expect(yes).toMatch(/Dan said yes: no build is off/)
  // His yes is a switch like any other, so Claude says what no build no longer stops (#1055).
  expect(yes).toContain(ackOff('NO BUILD'))
  expect(no).not.toContain('acknowledgement')
  expect(lastModes(w)).toEqual([])
})

// #3321 (Dan, 2026-11-21: "Record, then decide"): a question this mod asks Dan itself reaches the
// same dialog a session's picker does, and no session record holds it, so its size is recorded as
// it is asked, through mod-kit's one recorder (hooks/mod-kit/asked.ts): which question, how long,
// how many answers, and whether the shared check would refuse it. Never a word of it. Recording
// only: the question is asked whatever the record says.
test('a question scope modes asks itself is recorded by its size as it is asked, never a word of it (#3321)', withDeps, async ($, on) => {
  const { w, clock } = world(on, { ask: 'No' })
  await start($ as never, clock)
  await command($ as never, 'nobuild')
  const no = await call($ as never, { tool: 'mcp__scope-modes__switch_to_build', change: 'edit app.ts to fix the date parse', tool_use_id: 't1' } as never)
  const question = 'Claude wants to edit app.ts to fix the date parse. Switch to build?'
  expect(w.asked).toEqual([question])
  expect(no).toMatch(/Dan said no: no build stays on/)
  const kept = Object.entries(w.files).filter(([p]) => p.includes('/.claude/state/asked-questions/'))
  expect(kept.map(([p]) => /^\/Users\/x\/\.claude\/state\/asked-questions\/\d{13}-[a-z0-9]+\.json$/.test(p))).toEqual([true])
  const text = kept[0]?.[1] ?? ''
  expect(JSON.parse(text)).toMatchObject({ mod: 'scope-modes', which: 'no build', units: question.length, rows: 1, options: 2, longest: 3, header: 0, refused: false })
  for (const word of ['app.ts', 'date parse', 'Switch']) expect(text).not.toContain(word)
})

// #707: this mod answers switch_to_build itself, so the secret guard beneath it never sees the call;
// it asks mod-kit's screen first. A change carrying a token is refused before Dan is asked about it.
test('a switch to build a guard refuses is refused before Dan is asked (#707)', withDeps, async ($, on) => {
  const { w, clock } = world(on, { ask: 'Yes' })
  await start($ as never, clock)
  await command($ as never, 'nobuild')
  const r = await call($ as never, { tool: 'mcp__scope-modes__switch_to_build', change: 'paste the key SCREEN-REFUSES into .env', tool_use_id: 't3' } as never)
  expect(r).toBe('Blocked: this message contains a secret. Refer to it by its name, not its value.')
  expect(w.asked).toEqual([])
  expect(lastModes(w)).toEqual(['NO BUILD'])
})

test('winding down refuses the turn end until merged, live and cleaned, then ends itself with a safe to close toast (injected clock)', withDeps, async ($, on) => {
  const { w, clock } = world(on, { gh: merged('OPEN') })
  await start($ as never, clock)
  await madeOwn($ as never)
  await command($ as never, 'winddown')
  const first = await stop($ as never)
  expect(first.block).toMatch(/^Winding down is not finished: PR #12 is not merged yet\./)
  expect(first.block).toMatch(/Keep watching CI and the deploy/)

  w.o.gh = merged()
  const second = await stop($ as never)
  expect(second.block).toMatch(
    /PR #12 has no is it live card yet: check the deploy and make the card \(mcp__is-it-live__card\); the branch scope-modes-616 still exists here; the branch scope-modes-616 still exists on GitHub/,
  )

  // The card says Live: is it live's verdict, never Claude's word, is what counts (#687).
  w.o.verdict = { state: 'live', at: T0 }
  w.o.branchHere = false
  w.o.branchOnGitHub = false
  // Nothing finishes it between checks but the clock: the next minute's check does.
  expect(w.toasts).toEqual([])
  await clock.advance(MIN)
  expect(w.toasts).toEqual(['Wind down finished: safe to close this session.'])
  expect(lastModes(w)).toEqual([])
  expect((await stop($ as never)).block).toBeUndefined()
  // The verdict asked for is this PR's, in the repository GitHub's own link for it names.
  expect(w.runs.filter(r => r[0] === '__verdict')[0]).toEqual(['__verdict', 'o/r', '12'])
})

// #1812: on 2026-10-27 winding down held for #1765, whose fix had merged with its live check still
// owed, and Claude offered Dan two ways out: turn winding down off, or close the issue unfinished.
// Dan: "you should finish and merge all work you started ... Just don't start any new work".
const refsPr = (body: string) => ({ number: 12, state: 'MERGED', url: 'https://github.com/o/r/pull/12', closingIssuesReferences: [], body })
const refsWorld = (body: string, state = 'OPEN') => ({ gh: { pr: refsPr(body), issues: { 1765: state } }, branchHere: false, branchOnGitHub: false, verdict: { state: 'live', at: T0 } })

test('an open issue its merged PR refers to holds winding down, and the refusal says to finish it, naming what is left and offering no way out (#1812)', withDeps, async ($, on) => {
  const { w, clock } = world(on, refsWorld('Fixes the hang in the commit gate.\n\nRefs #1765: the live check in a fresh headless session is still owed after merge.'))
  await start($ as never, clock)
  await madeOwn($ as never)
  await command($ as never, 'winddown')
  const block = (await stop($ as never)).block ?? ''
  expect(block).toMatch(
    /^Winding down is not finished: issue #1765 is still open: finish what is left on it now, which PR #12 names as its next step \("Refs #1765: the live check in a fresh headless session is still owed after merge\."\)\./,
  )
  expect(block).toMatch(/Every issue this session worked is finished, the verification its fix still owes included/)
  expect(block).toMatch(/Never ask Dan whether to turn winding down off or to close an issue unfinished/)
  // No way out is offered: neither the command that turns it off nor closing the issue.
  expect(block).not.toMatch(/\/build|gh issue close|ends it sooner/)
  await clock.advance(MIN)
  expect(w.toasts).toEqual([])
  expect(lastModes(w)).toEqual(['WINDING DOWN'])

  // Once what was left is done and the issue closed, winding down ends by itself.
  w.o.gh = { pr: refsPr('Refs #1765'), issues: { 1765: 'CLOSED' } }
  expect((await stop($ as never)).block).toBeUndefined()
  expect(w.toasts).toEqual(['Wind down finished: safe to close this session.'])
})

test("with no next step in the PR, the issue's last comment says what is left; a PR a Refs line names is never read as an issue (#1812)", withDeps, async ($, on) => {
  const { w, clock } = world(on, { ...refsWorld('Refs #1765 and #1813'), pullNumbers: [1813], issueComments: { 1765: ['An early note.', 'Fix merged in PR #12. Still owed: a live check from a fresh session.'] } })
  await start($ as never, clock)
  await madeOwn($ as never)
  await command($ as never, 'winddown')
  const block = (await stop($ as never)).block ?? ''
  expect(block).toMatch(
    /^Winding down is not finished: issue #1765 is still open: finish what is left on it now, as its last comment says \("Fix merged in PR #12\. Still owed: a live check from a fresh session\."\)\./,
  )
  expect(block).not.toMatch(/#1813/)
})

// claude-config#2065: gh answers each closingIssuesReferences entry's repository as {id, name, owner:
// {id, login}} (measured 2026-11-02 from `gh pr view 2084 --repo danwright32/claude-config --json
// closingIssuesReferences`). Reading only the number took an issue another repository's PR closes for
// the same number here, and held winding down on an unrelated open issue.
const closingRef = (slug: string, number: number) => {
  const [login, name] = slug.split('/')
  return {
    id: 'I_kwDOTB20B88AAAABb6sNBQ',
    number,
    repository: { id: 'R_kgDOTB20Bw', name, owner: { id: 'MDQ6VXNlcjMyNDE4MTM1', login } },
    url: `https://github.com/${slug}/issues/${number}`,
  }
}
const crossPr = (refs: ClosingRefFixture[]) => ({ number: 12, state: 'MERGED', url: 'https://github.com/o/r/pull/12', closingIssuesReferences: refs, body: '' })
const crossWorld = (refs: ClosingRefFixture[], issues: Record<number, string>) => ({ gh: { pr: crossPr(refs), issues }, branchHere: false, branchOnGitHub: false, verdict: { state: 'live', at: T0 } })

test("an issue a merged PR closes in another repository is never read as this repository's issue of that number (#2065)", withDeps, async ($, on) => {
  const { w, clock } = world(on, crossWorld([closingRef('o/r', 616), closingRef('acme/site', 1765)], { 616: 'CLOSED', 1765: 'OPEN' }))
  await start($ as never, clock)
  await madeOwn($ as never)
  await command($ as never, 'winddown')
  expect((await stop($ as never)).block).toBeUndefined()
  expect(w.runs.some(r => r[0] === 'gh' && r[1] === 'issue' && r[3] === '1765')).toBe(false)
  expect(w.runs.some(r => r[0] === 'gh' && r[1] === 'issue' && r[3] === '616')).toBe(true)
})

test("an issue a merged PR closes in its own repository, in gh's real shape, still holds winding down until closed (#2065)", withDeps, async ($, on) => {
  const { clock } = world(on, crossWorld([closingRef('O/R', 616)], { 616: 'OPEN' }))
  await start($ as never, clock)
  await madeOwn($ as never)
  await command($ as never, 'winddown')
  expect((await stop($ as never)).block).toMatch(/^Winding down is not finished: issue #616 is still open/)
})

test('a closing reference whose repository cannot be read is kept as the PR\'s own, so it holds rather than being dropped (#2065)', withDeps, async ($, on) => {
  const { clock } = world(on, crossWorld([{ number: 616, repository: { id: 'R_kgDOTB20Bw' } }], { 616: 'OPEN' }))
  await start($ as never, clock)
  await madeOwn($ as never)
  await command($ as never, 'winddown')
  expect((await stop($ as never)).block).toMatch(/^Winding down is not finished: issue #616 is still open/)
})

test('an issue a merged PR refers to that cannot be read is said, never read as closed (#1812)', withDeps, async ($, on) => {
  const { clock } = world(on, { ...refsWorld('Refs #1765'), issueViewFails: 'HTTP 502' })
  await start($ as never, clock)
  await madeOwn($ as never)
  await command($ as never, 'winddown')
  expect((await stop($ as never)).block).toMatch(/^Winding down is not finished: the PR could not be read \(issue #1765: HTTP 502\)/)
})

test("deploying, or could not confirm live, keeps the turn end refused with that reason; no deploy step recorded finishes it", withDeps, async ($, on) => {
  const { w, clock } = world(on, { ...cleaned, verdict: { state: 'deploying', at: T0 } })
  await start($ as never, clock)
  await madeOwn($ as never)
  await command($ as never, 'winddown')
  expect((await stop($ as never)).block).toMatch(/^Winding down is not finished: the deploy is still running \(is it live says Merged, deploying\)\./)
  w.o.verdict = { state: 'unconfirmed', at: T0 }
  expect((await stop($ as never)).block).toMatch(/^Winding down is not finished: is it live could not confirm the deploy live: find out why, and make the card again once it is\./)
  await clock.advance(5 * MIN)
  expect(w.toasts).toEqual([])
  w.o.verdict = { state: 'no-deploy', at: T0 }
  expect((await stop($ as never)).block).toBeUndefined()
  expect(w.toasts).toEqual(['Wind down finished: safe to close this session.'])
})

test('without the is it live mod the deploy is unmeasured, never live: the turn end stays refused', withoutIsItLive, async ($, on) => {
  const { w, clock } = world(on, cleaned)
  await start($ as never, clock)
  await madeOwn($ as never)
  await command($ as never, 'winddown')
  expect((await stop($ as never)).block).toMatch(/^Winding down is not finished: the deploy is unmeasured: the is it live mod is not loaded\./)
  await clock.advance(5 * MIN)
  expect(w.toasts).toEqual([])
  expect(lastModes(w)).toEqual(['WINDING DOWN'])
})

test('a verdict that cannot be read, or a PR GitHub gave no link for, is said and never counts as live', withDeps, async ($, on) => {
  const { w, clock } = world(on, { ...cleaned, verdict: { throws: 'the session state could not be read' } })
  await start($ as never, clock)
  await madeOwn($ as never)
  await command($ as never, 'winddown')
  expect((await stop($ as never)).block).toMatch(/the deploy verdict could not be read \(the session state could not be read\)/)
  w.o.verdict = { state: 'live', at: T0 }
  w.o.gh = { ...merged(), pr: { number: 12, state: 'MERGED', closingIssuesReferences: [{ number: 616 }] } }
  expect((await stop($ as never)).block).toMatch(/the deploy verdict could not be read \(GitHub gave no link for PR #12\)/)
  expect(w.toasts).toEqual([])
})

test("Claude's own report is retired: no winddown_live tool, and calling it records nothing", withDeps, async ($, on) => {
  const { w, clock } = world(on, cleaned)
  await start($ as never, clock)
  await madeOwn($ as never)
  expect(w.tools).toContain('switch_to_build')
  expect(w.tools).not.toContain('winddown_live')
  await command($ as never, 'winddown')
  await call($ as never, { tool: 'mcp__scope-modes__winddown_live', how: 'I checked, trust me', tool_use_id: 'l1' } as never)
  expect((await stop($ as never)).block).toMatch(/PR #12 has no is it live card yet/)
  expect(w.toasts).toEqual([])
})

test('a finish check that cannot read GitHub never counts as finished', withDeps, async ($, on) => {
  const { w, clock } = world(on, { gh: { pr: null, issues: {}, fails: 'HTTP 502' } })
  await start($ as never, clock)
  await madeOwn($ as never)
  await command($ as never, 'winddown')
  expect((await stop($ as never)).block).toMatch(/the PR could not be read \(HTTP 502\)/)
  await clock.advance(5 * MIN)
  expect(w.toasts).toEqual([])
  expect(lastModes(w)).toEqual(['WINDING DOWN'])
})

test('a branch that cannot be read when winding down turns on is said, never read as nothing to finish (L11)', withDeps, async ($, on) => {
  const { w, clock } = world(on, { branch: '__fails' })
  await start($ as never, clock)
  await madeOwn($ as never)
  await command($ as never, 'winddown')
  // In mod-kit's words since #980, which say which read failed.
  expect((await stop($ as never)).block).toMatch(/what this session is working on could not be read \(git could not read the branch: fatal: not a git repository\)/)
  await clock.advance(MIN)
  expect(w.toasts).toEqual([])
  // Once it can be read, the check goes on from there.
  w.o.branch = 'scope-modes-616'
  w.o.gh = merged('OPEN')
  expect((await stop($ as never)).block).toMatch(/PR #12 is not merged yet/)
})

// What winding down finishes, pinned before it moved onto mod-kit's branch reader (#980): each
// answer here is the one the mod gave reading git itself.
test('winding down from a detached head has no branch to finish, and is not refused for it (#980)', withDeps, async ($, on) => {
  const { w, clock } = world(on, { branch: '' })
  await start($ as never, clock)
  await command($ as never, 'winddown')
  expect((await stop($ as never)).block).toBeUndefined()
  expect(w.toasts).toEqual(['Wind down finished: safe to close this session.'])
})

test('winding down on the branch origin/HEAD names has nothing to finish (#980)', withDeps, async ($, on) => {
  const { clock } = world(on, { branch: 'develop', defaultBranch: 'develop' })
  await start($ as never, clock)
  await command($ as never, 'winddown')
  expect((await stop($ as never)).block).toBeUndefined()
})

test('winding down on main where origin/HEAD names develop finishes main as a branch of its own (#980)', withDeps, async ($, on) => {
  const { clock } = world(on, { branch: 'main', defaultBranch: 'develop' })
  await start($ as never, clock)
  await madeOwn($ as never, 'main')
  await command($ as never, 'winddown')
  expect((await stop($ as never)).block).toMatch(/^Winding down is not finished: there is no PR for main yet\./)
})

test("winding down whose branch mod-kit's reader cannot give says so, never reads it as nothing to finish (#980)", withDeps, async ($, on) => {
  const { w, clock } = world(on, { branchReaderFails: 'mod-kit is not loaded' })
  await start($ as never, clock)
  await command($ as never, 'winddown')
  expect((await stop($ as never)).block).toMatch(/what this session is working on could not be read \(.*mod-kit is not loaded.*\)/)
  expect(w.toasts).toEqual([])
})

// Winding down finishes this session's own work, so its checkout is the session's own (mod-kit's
// `root`), a linked worktree's folder included (#996). Until #996 it was the project's main working
// tree, as $.session.repo().root names it even from a worktree (measured on Claude Code 2.1.295),
// so a worktree session was held by changes left in the main checkout, which are another
// session's, and let through with its own changes uncommitted.
test("winding down from a linked worktree reads that worktree's uncommitted work, never the main checkout's (#996)", withDeps, async ($, on) => {
  const own = '/repo/.claude/worktrees/wt'
  const { w, clock } = world(on, { cwd: own, branch: 'main', dirty: [own] })
  await start($ as never, clock)
  // Its own work, which this session wrote (#1108).
  await call($ as never, edit(`${own}/app.ts`, 'w1'))
  await command($ as never, 'winddown')
  expect((await stop($ as never)).block).toMatch(/there are uncommitted changes/)
  const statuses = w.runs.filter(r => r.includes('status') && r.includes('--porcelain'))
  expect(statuses.length).toBeGreaterThan(0)
  expect(statuses.every(r => r[2] === own)).toBe(true)
})

test("winding down from a linked worktree is not held by changes in the main checkout, which are another session's (#996)", withDeps, async ($, on) => {
  const { clock } = world(on, { cwd: '/repo/.claude/worktrees/wt', branch: 'main', dirty: ['/repo'] })
  await start($ as never, clock)
  await command($ as never, 'winddown')
  expect((await stop($ as never)).block).toBeUndefined()
})

test('winding down in the main checkout still reads its uncommitted work there (#996)', withDeps, async ($, on) => {
  const { clock } = world(on, { branch: 'main', dirty: ['/repo'] })
  await start($ as never, clock)
  await call($ as never, edit('/repo/app.ts', 'w1'))
  await command($ as never, 'winddown')
  expect((await stop($ as never)).block).toMatch(/there are uncommitted changes/)
})

test('winding down from a detached head in a linked worktree reads that worktree (#996)', withDeps, async ($, on) => {
  const own = '/repo/.claude/worktrees/wt'
  const { clock } = world(on, { cwd: own, branch: '', dirty: [own] })
  await start($ as never, clock)
  await call($ as never, edit(`${own}/app.ts`, 'w1'))
  await command($ as never, 'winddown')
  expect((await stop($ as never)).block).toMatch(/there are uncommitted changes/)
})

// Winding down's own cleanup removes the session's worktree (#1059). The finish check ran gh with
// that folder as its working directory, and a process started in a folder that is not there fails
// naming the command (posix_spawn 'gh'), so a finished session was refused the turn end for ever,
// told gh could not start. A removed folder is wind down's own end state: GitHub is read by the
// repository's name from a folder that is there, and the branch and worktree lists from the main
// checkout.
const WT = '/repo/.claude/worktrees/wt'

test("a merged, live PR whose worktree wind down removed lets the turn end, read by the repository's name (#1059)", withDeps, async ($, on) => {
  const { w, clock } = world(on, { cwd: WT, gh: merged('OPEN') })
  await start($ as never, clock)
  await madeOwn($ as never)
  await command($ as never, 'winddown')
  w.o.gh = merged()
  w.o.verdict = { state: 'live', at: T0 }
  w.o.branchHere = false
  w.o.branchOnGitHub = false
  w.o.gone = [WT]
  const before = w.runs.length
  const r = await stop($ as never)
  expect(r.block).toBeUndefined()
  expect(w.toasts).toEqual(['Wind down finished: safe to close this session.'])
  // Every GitHub read after the folder went names the repository, since no folder names it now.
  const gh = w.runs.slice(before).filter(x => x[0] === 'gh')
  expect(gh.length).toBeGreaterThan(0)
  for (const x of gh) expect(x.slice(x.indexOf('--repo'), x.indexOf('--repo') + 2)).toEqual(['--repo', 'o/r'])
})

test('a removed worktree whose branch is still in the main checkout is read there and said, never as an unreadable PR (#1059)', withDeps, async ($, on) => {
  const { w, clock } = world(on, { cwd: WT, gh: merged('OPEN') })
  await start($ as never, clock)
  await madeOwn($ as never)
  await command($ as never, 'winddown')
  w.o.gh = merged()
  w.o.verdict = { state: 'live', at: T0 }
  w.o.branchOnGitHub = false
  w.o.gone = [WT]
  const before = w.runs.length
  const block = (await stop($ as never)).block ?? ''
  expect(block).toMatch(/^Winding down is not finished: the branch scope-modes-616 still exists here\./)
  expect(block).not.toMatch(/could not be read|posix_spawn/)
  const lists = w.runs.slice(before).filter(x => x[0] === 'git' && (x.includes('--list') || x.includes('worktree')))
  expect(lists.length).toBe(2)
  for (const x of lists) expect(x.slice(0, 3)).toEqual(['git', '-C', '/repo'])
})

test("a removed worktree whose repository nothing names is said as the missing folder, never as gh failing to start (#1059)", withDeps, async ($, on) => {
  const { w, clock } = world(on, { cwd: WT, gh: merged('OPEN'), remote: null })
  await start($ as never, clock)
  await madeOwn($ as never)
  await command($ as never, 'winddown')
  w.o.gh = merged()
  w.o.gone = [WT]
  const block = (await stop($ as never)).block ?? ''
  expect(block).toMatch(`the session's directory ${WT} no longer exists`)
  expect(block).not.toMatch(/posix_spawn|failed to start/)
})

test("a worktree removed between looking for it and starting gh in it is said as the missing folder, and the next check reads past it (#1059)", withDeps, async ($, on) => {
  const { w, clock } = world(on, { cwd: WT, gh: merged('OPEN') })
  await start($ as never, clock)
  await madeOwn($ as never)
  await command($ as never, 'winddown')
  w.o.gh = merged()
  w.o.verdict = { state: 'live', at: T0 }
  w.o.branchHere = false
  w.o.branchOnGitHub = false
  w.o.vanishOnSpawn = WT
  const block = (await stop($ as never)).block ?? ''
  expect(block).toMatch(`the PR could not be read (the session's directory ${WT} no longer exists)`)
  expect(block).not.toMatch(/posix_spawn/)
  expect((await stop($ as never)).block).toBeUndefined()
})

test('winding down in no repository has nothing to finish (#980)', withDeps, async ($, on) => {
  const { clock } = world(on, { noRepo: true })
  await start($ as never, clock)
  await command($ as never, 'winddown')
  expect((await stop($ as never)).block).toBeUndefined()
})

test('an answer from GitHub that is not what was asked for refuses the turn end rather than letting it through', withDeps, async ($, on) => {
  const { w, clock } = world(on, { gh: { ...merged(), issues: {}, garbled: true } as never })
  await start($ as never, clock)
  await madeOwn($ as never)
  await command($ as never, 'winddown')
  expect((await stop($ as never)).block).toMatch(/^Winding down is not finished: the finish check failed/)
  expect(w.toasts).toEqual([])
})

test("winding down allows the fix that blocks this issue's merge, and denies new work", withDeps, async ($, on) => {
  const { w, clock } = world(on, { gh: merged('OPEN') })
  await start($ as never, clock)
  await command($ as never, 'winddown')
  for (const c of ['git commit -m "fix the failing check"', 'git push', 'gh pr merge 12 --squash']) expect(await call($ as never, bash(c))).toBe('ran')
  expect(await call($ as never, edit('/repo/app.ts'))).toBe('ran')
  expect(await call($ as never, { tool: 'Skill', skill: 'next-issue', tool_use_id: 'k1' } as never)).toMatch(/^Blocked: winding down, so this did not start the next issue\./)
  expect(await call($ as never, bash('git checkout -b issue-700'))).toMatch(/did not start a new branch/)
  expect(await call($ as never, { tool: 'Agent', prompt: 'Build #700', description: 'x', tool_use_id: 'a1' } as never)).toMatch(/did not dispatch an agent for issue #700/)
  expect(w.cards.map(c => c.guard)).toEqual(['Winding down', 'Winding down', 'Winding down'])
})

// ---- Away and home (#621) ----

test('a new session starts at home: no mode, nothing added to the prompt, opening goes ahead', withDeps, async ($, on) => {
  const { w, clock } = world(on)
  await start($ as never, clock)
  expect((await say($ as never, 'show me the report')).context).toBeUndefined()
  expect(await call($ as never, bash('open -a "Google Chrome" /tmp/report.html'))).toBe('ran')
  expect(w.modes).toEqual([])
})

test('away: Claude is told to publish pages for the phone; what needs Dan at the Mac is held, not run', withDeps, async ($, on) => {
  const { w, clock } = world(on)
  await start($ as never, clock)
  expect((await command($ as never, 'away')).text).toBe('Away is on in this session.')
  expect(lastModes(w)).toEqual(['AWAY'])
  const note = (await say($ as never, 'show me the report')).context?.join('\n') ?? ''
  expect(note).toMatch(/Dan is away from the Mac.*private claude\.ai page/s)
  // What Claude is told matches what is held (#1269), so it neither avoids testing nor expects a
  // dialog to be answered.
  expect(note).toMatch(/Do not show an AppleScript or JavaScript for Automation dialog on the Mac, run a script whose text cannot be read, type or click into anything but a test build/)
  expect(note).toMatch(/bringing apps forward, opening files and test automation run/)
  // The dialog it holds is the Mac's, never a picker (#2473, Dan 2026-11-08 ET: "You can absolutely
  // show dialogues while I'm away. Pickers are fine."), so a session does not hold its questions.
  expect(note).toMatch(/AskUserQuestion pickers are fine while away: Dan answers them from his phone\./)
  expect(note).not.toMatch(/Do not show a dialog,/)
  const r = await call($ as never, bash(DIALOG, 'o1'))
  expect(r).toMatch(/^Held: Dan is away from the Mac, so "Show a dialog on the Mac" waits for him to come back\./)
  expect(w.reached).toEqual([])
  expect(w.cards).toEqual([{ toolUseId: 'o1', guard: 'Away', reason: 'Held for when you are back: Show a dialog on the Mac.', safeWay: 'Claude publishes a private page for your phone instead.' }])
  // No card while away: Dan is not at the Mac to press it.
  expect(w.bands).toEqual([])
})

// #1269, Dan (2026-10-16 ET): "I don't care if you bring apps to the front or do automations for
// testing". What only moves focus runs while away; what waits for him, or exists to show him
// something, is still held.
test('away runs an app brought forward, a file opened, BBEdit and browser automation, and still holds a dialog, an unreadable script and the Artifact open action (#1269)', withDeps, async ($, on) => {
  const { w, clock } = world(on)
  await start($ as never, clock)
  await command($ as never, 'away')
  expect(await call($ as never, bash('open -a "Google Chrome" /tmp/report.html', 'r1'))).toBe('ran')
  expect(await call($ as never, bash(`osascript -e 'tell application "Simulator" to activate'`, 'r2'))).toBe('ran')
  expect(await call($ as never, bash('/Applications/BBEdit.app/Contents/Helpers/bbedit_tool --front-window /tmp/d.md', 'r3'))).toBe('ran')
  expect(await call($ as never, { tool: 'mcp__playwright__browser_navigate', url: 'https://x.dev/a', tool_use_id: 'r4' } as never)).toBe('ran')
  expect(await call($ as never, { tool: 'mcp__claude-in-chrome__tabs_create_mcp', tool_use_id: 'r5' } as never)).toBe('ran')
  expect(w.cards).toEqual([])
  expect(await call($ as never, { tool: 'Artifact', action: 'open', url: 'https://claude.ai/artifact/abc', tool_use_id: 'p2' } as never)).toMatch(/"Open https:\/\/claude\.ai\/artifact\/abc" waits/)
  expect(await call($ as never, bash(DIALOG, 'p3'))).toMatch(/"Show a dialog on the Mac" waits/)
  expect(await call($ as never, bash('osascript ~/bin/front.applescript', 'p4'))).toMatch(/"Run an AppleScript on the Mac" waits/)
  expect(w.cards.map(c => c.reason)).toEqual([
    'Held for when you are back: Open https://claude.ai/artifact/abc.',
    'Held for when you are back: Show a dialog on the Mac.',
    'Held for when you are back: Run an AppleScript on the Mac.',
  ])
})

// Typing and clicking run only into a test build (Dan, 2026-10-16 ET): an executable under Xcode's
// DerivedData or a project checkout, plus Simulator. Anything else waits, since a keystroke into
// Mail or Messages could send what nobody reviewed. The keystroke guard still proves the target is
// in front before any keystroke (its own tests).
const TYPE = (target: string) => `TARGET_APP=${target} osascript -e 'tell application "System Events" to keystroke "n"'`
const DERIVED = `${'/Users'}/x/Library/Developer/Xcode/DerivedData/Overture-abc/Build/Products/Debug/Overture.app/Contents/MacOS/Overture`
const CHECKOUT_BUILD = `${'/Users'}/x/Apps/Ovation/build/Debug/Ovation.app/Contents/MacOS/Ovation`
test('away types into a test build, from DerivedData or a checkout, and holds typing into any other app (#1269)', withDeps, async ($, on) => {
  const { w, clock } = world(on, { trees: { [`${'/Users'}/x/Apps/Ovation/`]: `${'/Users'}/x/Apps/Ovation` } })
  await start($ as never, clock)
  await command($ as never, 'away')
  expect(await call($ as never, bash(TYPE(DERIVED), 't1'))).toBe('ran')
  expect(await call($ as never, bash(TYPE(CHECKOUT_BUILD), 't2'))).toBe('ran')
  expect(await call($ as never, bash(`TARGET_APP=${DERIVED} cliclick c:10,10`, 't3'))).toBe('ran')
  expect(await call($ as never, bash(TYPE('/Applications/Mail.app/Contents/MacOS/Mail'), 't4'))).toMatch(/^Held: Dan is away from the Mac, so "Type into Mail" waits/)
  expect(await call($ as never, bash('TARGET_APP=/Applications/Mail.app/Contents/MacOS/Mail cliclick c:10,10', 't5'))).toMatch(/"Click in Mail" waits/)
  // A call naming a test build anywhere and another app elsewhere (an echo, a second command) is
  // held: every TARGET_APP it carries must be a test build (lessons review of #1269).
  expect(await call($ as never, bash(`echo TARGET_APP=${DERIVED} && TARGET_APP=/Applications/Mail.app/Contents/MacOS/Mail osascript -e 'tell application "System Events" to keystroke "n"'`, 't6'))).toMatch(/"Type into .*" waits/)
  // A test build named only in an echo does not stand for the typing command after it.
  expect(await call($ as never, bash(`echo TARGET_APP=${DERIVED} && osascript -e 'tell application "System Events" to keystroke "n"'`, 't7'))).toMatch(/waits/)
  // Nor does a test build named on a command that does not type stand for one that does.
  expect(await call($ as never, bash(`TARGET_APP=${DERIVED} osascript -e 'display notification "x"'; osascript -e 'tell application "System Events" to keystroke "n"'`, 't8'))).toMatch(/waits/)
  expect(w.cards.map(c => c.toolUseId)).toEqual(['t4', 't5', 't6', 't7', 't8'])
})

// The keystroke guard (#707) asks this noun, naming its action, and is answered by the same rules.
const guardStandIn: { name: string; register: Register } = {
  name: 'keystroke-guard',
  register: on => {
    on('tool.call', async ($, e, next) => {
      if (String(e.tool) !== 'GuardHold') return next(e)
      const action = (e as unknown as { action: { kind: 'input' | 'focus'; target?: string } }).action
      const r = await $.scopeModes.hold({ label: 'x', prompt: 'y', action })
      return { result: r, text: JSON.stringify({ isHeld: r.isHeld, isAway: 'isAway' in r ? r.isAway : undefined }) } as never
    })
  },
}
test("the keystroke guard's actions through the noun: away, focus and a test build are not held and say Dan is away; other typing is held; at home nothing is (#1269)", { plugins: [deps, isItLive, guardStandIn] }, async ($, on) => {
  const { clock } = world(on)
  await start($ as never, clock)
  const ask = async (action: object, id: string) => JSON.parse(await call($ as never, { tool: 'GuardHold', action, tool_use_id: id } as never))
  expect(await ask({ kind: 'focus' }, 'g1')).toEqual({ isHeld: false })
  await command($ as never, 'away')
  expect(await ask({ kind: 'focus' }, 'g2')).toEqual({ isHeld: false, isAway: true })
  expect(await ask({ kind: 'input', target: DERIVED }, 'g3')).toEqual({ isHeld: false, isAway: true })
  expect(await ask({ kind: 'input', target: '/Applications/Mail.app/Contents/MacOS/Mail' }, 'g4')).toEqual({ isHeld: true })
  expect(await ask({ kind: 'input' }, 'g5')).toEqual({ isHeld: true })
})

// Sleep mode holds what away holds on the Mac (Dan, 2026-10-16 ET), and every result until wake
// besides, where away delivers a page at once (#1284).
test('asleep, the same: focus, files, browser automation and a test build run; a dialog and other typing are held, and the Artifact open action is held until wake (#1269, #1284)',withDeps, async ($, on) => {
  const { w, clock } = world(on, { files: { [CURRENT]: asleepRecord() } })
  await start($ as never, clock)
  expect(await call($ as never, bash('open -a Preview a.pdf', 's1'))).toBe('ran')
  expect(await call($ as never, { tool: 'mcp__playwright__browser_navigate', url: 'https://x.dev/a', tool_use_id: 's2' } as never)).toBe('ran')
  expect(await call($ as never, bash(TYPE(DERIVED), 's3'))).toBe('ran')
  expect(await call($ as never, bash(DIALOG, 's4'))).toMatch(/^Held: /)
  expect(await call($ as never, bash(TYPE('/Applications/Mail.app/Contents/MacOS/Mail'), 's5'))).toMatch(/"Type into Mail" waits/)
  // Asleep, the open action is held until wake and delivered then, as a publish is (#1284).
  expect(await call($ as never, { tool: 'Artifact', action: 'open', url: 'https://claude.ai/artifact/abc', tool_use_id: 's6' } as never)).toMatch(/^Held until Dan wakes: /)
  expect(w.cards.map(c => c.toolUseId)).toEqual(['s4', 's5', 's6'])
})
test("asleep, the keystroke guard's test build is not held through the noun either, though place is home (#1269)", { plugins: [deps, isItLive, guardStandIn] }, async ($, on) => {
  const { w, clock } = world(on)
  await start($ as never, clock)
  w.files[CURRENT] = asleepRecord()
  const ask = async (action: object, id: string) => JSON.parse(await call($ as never, { tool: 'GuardHold', action, tool_use_id: id } as never))
  expect(await ask({ kind: 'input', target: DERIVED }, 'z1')).toEqual({ isHeld: false, isAway: true })
  expect(await ask({ kind: 'input', target: '/Applications/Mail.app/Contents/MacOS/Mail' }, 'z2')).toEqual({ isHeld: true })
})

test('a held call is replayed by its press when Dan is back (#702)', withDeps, async ($, on) => {
  const { w, clock } = world(on)
  await start($ as never, clock)
  await command($ as never, 'away')
  await call($ as never, { tool: 'Artifact', action: 'open', url: 'https://claude.ai/artifact/abc', tool_use_id: 'p1' } as never)
  await command($ as never, 'home')
  const ui = await ($ as never as { ui: { mount: (m: object) => Promise<{ press: (t: object) => Promise<unknown>; unmount: () => Promise<void> }> } }).ui.mount({ plugin: 'mod-kit', surface: 'terminal', component: 'AbovePrompt', props: { hasSurvey: false } })
  await ui.press({ key: 'scope-modes:held-1' })
  // The press is taken at once and its work done just after, outside a noun's 10 s (#939).
  await clock.settle()
  await ui.unmount()
  expect(w.prompts).toEqual([
    'Dan is back and picked this from what was held while he was away: Open https://claude.ai/artifact/abc. Do it now. What was held: Artifact {"action":"open","url":"https://claude.ai/artifact/abc"}',
  ])
})

test('no build and away together both show, scope first', withDeps, async ($, on) => {
  const { w, clock } = world(on)
  await start($ as never, clock)
  await command($ as never, 'away')
  await command($ as never, 'nobuild')
  expect(lastModes(w)).toEqual(['NO BUILD', 'AWAY'])
})
const placeRecord = (place: 'away' | 'home', at: number, by = 's2') => `${JSON.stringify({ v: 1, place, at, by, cwd: '/other', how: `/${place}` })}\n`
test('/away records the switch for every session on this Mac, with who, when and from where, and sends no message', withDeps, async ($, on) => {
  const { w, clock } = world(on, { open: [{ sessionId: 's2' }, { sessionId: 's3' }] })
  await start($ as never, clock)
  const r = await command($ as never, 'away')
  expect(JSON.parse(w.files[PLACE] as string)).toEqual({ v: 1, place: 'away', at: expect.any(Number), by: 's1', cwd: '/repo', how: '/away' })
  // Written whole beside its place and moved over it, so a reader never sees half of it.
  expect(w.fileOps.some(op => op[0] === 'mv' && op[op.length - 1] === PLACE)).toBe(true)
  expect(w.sent).toEqual([])
  expect(r.text).toBe('Away is on in this session; the 2 other open sessions switch to away within a minute.')
  // Claude's acknowledgement opens with the same sentence.
  expect(JSON.stringify(r)).toContain('the 2 other open sessions switch to away within a minute')
  await command($ as never, 'home')
  expect(JSON.parse(w.files[PLACE] as string)).toMatchObject({ place: 'home', how: '/home' })
})

test('a switch typed in another session reaches this one at its next prompt, and home after it', withDeps, async ($, on) => {
  const { w, clock } = world(on)
  await start($ as never, clock)
  w.files[PLACE] = placeRecord('away', T0 + 5)
  const note = (await say($ as never, 'how is it going')).context?.join('\n') ?? ''
  expect(lastModes(w)).toEqual(['AWAY'])
  expect(note).toMatch(/Dan is away from the Mac/)
  w.files[PLACE] = placeRecord('home', T0 + 6)
  const back = (await say($ as never, 'and now')).context?.join('\n') ?? ''
  expect(lastModes(w)).toEqual([])
  expect(back).toMatch(/Dan is back at the Mac/)
  // Read, never written back: this session did not switch anything itself.
  expect(w.fsWrites.filter(p => p.includes('/state/scope-modes/'))).toEqual([])
})

test('the minute takes a switch too, so the band follows without a prompt', withDeps, async ($, on) => {
  const { w, clock } = world(on)
  await start($ as never, clock)
  w.files[PLACE] = placeRecord('away', T0 + 5)
  await clock.advance(MIN)
  expect(lastModes(w)).toEqual(['AWAY'])
})

test('a switch made before this session started, or one it already took, is not taken again', withDeps, async ($, on) => {
  const { w, clock } = world(on, { files: { [PLACE]: placeRecord('away', T0 - 1) } })
  await start($ as never, clock)
  await say($ as never, 'how is it going')
  expect(w.modes).toEqual([])
  // Its own /home after another session's /away: the newer one, its own, holds.
  w.files[PLACE] = placeRecord('away', T0 + 5)
  await say($ as never, 'one')
  await clock.advance(10)
  await command($ as never, 'home')
  await say($ as never, 'two')
  expect(lastModes(w)).toEqual([])
})

test('a switch that cannot be recorded says why, and how to switch the other sessions by hand', withDeps, async ($, on) => {
  const { w, clock } = world(on, { open: [{ sessionId: 's2' }], mvFails: 'Read-only file system' })
  await start($ as never, clock)
  const r = await command($ as never, 'away')
  expect(lastModes(w)).toEqual(['AWAY'])
  expect(r.text).toMatch(
    /^Away is on in this session only: the other sessions stay where they are, because the switch could not be recorded for them \(mv: rename .+: Read-only file system\)\. To switch one, type \/away in it: any session whose band does not show AWAY\.$/,
  )
})

test('a switch that could not be recorded still holds here over an older one from another session (lessons review)', withDeps, async ($, on) => {
  const { w, clock } = world(on, { mvFails: 'Read-only file system' })
  await start($ as never, clock)
  // Another session's /home, recorded before Dan's /away here, which could not be recorded.
  w.files[PLACE] = placeRecord('home', T0 + 5)
  await clock.advance(10)
  await command($ as never, 'away')
  await say($ as never, 'one')
  await clock.advance(MIN)
  expect(lastModes(w)).toEqual(['AWAY'])
})

// #2154: a switch was marked seen before it was applied, so one whose apply threw was never taken.
test('a switch from another session that cannot be applied is logged, and taken once it can be (#2154)', withDeps, async ($, on) => {
  const { w, clock } = world(on)
  const refusing = { on: false }
  on('state.set', async ($, e, next) => (refusing.on && (e as { key?: string }).key === 'place' ? ({ deny: 'state store unavailable' } as never) : next(e)))
  await start($ as never, clock)
  w.files[PLACE] = placeRecord('away', T0 + 5)
  refusing.on = true
  await say($ as never, 'one')
  expect(w.modes.some(m => m.includes('AWAY'))).toBe(false)
  // Through the failure reporting the check already has, never silently.
  expect(w.logs.filter(l => l.startsWith('scope-modes: the away or home switch check failed: '))).toEqual([
    'scope-modes: the away or home switch check failed: state store unavailable',
  ])
  refusing.on = false
  await clock.advance(MIN)
  expect(lastModes(w)).toEqual(['AWAY'])
})

test('a switch home that fails partway is applied whole when taken again, so Claude still hears Dan is back (#2154 lessons review)', withDeps, async ($, on) => {
  const { w, clock } = world(on)
  const refusing = { on: false }
  on('state.set', async ($, e, next) => (refusing.on && (e as { key?: string }).key === 'justHome' ? ({ deny: 'state store unavailable' } as never) : next(e)))
  await start($ as never, clock)
  w.files[PLACE] = placeRecord('away', T0 + 5)
  await say($ as never, 'one')
  expect(lastModes(w)).toEqual(['AWAY'])
  w.files[PLACE] = placeRecord('home', T0 + 6)
  refusing.on = true
  await clock.advance(MIN)
  refusing.on = false
  const back = (await say($ as never, 'two')).context?.join('\n') ?? ''
  expect(lastModes(w)).toEqual([])
  expect(back).toMatch(/Dan is back at the Mac/)
})

test('a record that cannot be read is said once, never read as a switch (L215)', withDeps, async ($, on) => {
  const { w, clock } = world(on, { files: { [PLACE]: placeRecord('away', T0 + 5) }, unreadableFiles: [PLACE] })
  await start($ as never, clock)
  await say($ as never, 'one')
  await say($ as never, 'two')
  expect(w.modes).toEqual([])
  // The engine names the call it denied ahead of the reason, as it does for every denied read.
  expect(w.toasts.filter(t => t.includes('away or home'))).toEqual([
    `Scope modes could not read the away or home switch typed in another session (the file could not be read: permission denied (${PLACE})), so a switch typed there may not reach this one. Later failures go to the debug log.`,
  ])
})

test('a registry that cannot be read is never read as no other session (L215)', withDeps, async ($, on) => {
  const { clock } = world(on, { unreadable: ['*'] })
  await start($ as never, clock)
  expect((await command($ as never, 'away')).text).toBe('Away is on in this session; every other open session on this Mac switches to away within a minute.')
})

// Who can switch a session stays Dan alone (2026-11-03): nothing another session, a plugin or Claude
// sends writes the record, so none of them can switch a session.
test('nothing another session or Claude sends writes the record or switches this session', withDeps, async ($, on) => {
  const { w, clock } = world(on)
  await start($ as never, clock)
  // The old message, from another session's scope modes or from Claude, is not a switch.
  await $.session.receive({ origin: { kind: 'peer', plugin: 'scope-modes' }, text: AWAY_TEXT } as never)
  await $.session.receive({ origin: { kind: 'peer' }, text: AWAY_TEXT } as never)
  // Words that would switch, from anywhere but Dan's own typing.
  for (const kind of ['peer', 'task-notification', 'unclassified']) await say($ as never, "I'm stepping away", kind)
  await say($ as never, "I'm stepping away", { kind: 'plugin', name: 'handoff', asUser: true })
  expect(PLACE in w.files).toBe(false)
  expect(w.modes).toEqual([])
  // A /away a plugin runs switches only the session it runs in.
  const r = await command($ as never, 'away', 'plugin')
  expect(r.text).toBe('Away is on in this session only: Dan did not type this switch, so it reaches no other session.')
  expect(PLACE in w.files).toBe(false)
})

test('a switch Dan types in words is recorded for every session as /away is', withDeps, async ($, on) => {
  const { w, clock } = world(on)
  await start($ as never, clock)
  await say($ as never, "I'm stepping away")
  expect(JSON.parse(w.files[PLACE] as string)).toMatchObject({ place: 'away', by: 's1', how: 'typed' })
})

test('a message from the phone while home gets the one line at the end of the reply; not while away, not from the Mac', withDeps, async ($, on) => {
  const { clock } = world(on)
  await start($ as never, clock)
  const complete = async () => ((await $.turn.complete({ answer: 'Done.', durationMs: 1, isAborted: false, turnId: 't', reason: 'answer' } as never)) as { text: string }).text
  await say($ as never, 'how is it going', 'bridge')
  expect(await complete()).toBe(PHONE_LINE)
  await say($ as never, 'and now', 'composer')
  expect(await complete()).toBe('Done.')
  await say($ as never, 'away', 'bridge')
  expect(await complete()).toBe('Done.')
})

test('coming home: one boxed card of what was held, nothing opens until a button is pressed, which asks Claude to do that one', withDeps, async ($, on) => {
  const { w, clock } = world(on)
  await start($ as never, clock)
  await command($ as never, 'away')
  await call($ as never, { tool: 'Artifact', action: 'open', url: 'https://claude.ai/artifact/abc', tool_use_id: 'o1' } as never)
  await call($ as never, { tool: 'Artifact', action: 'open', url: 'https://claude.ai/artifact/abc', tool_use_id: 'o2' } as never)
  await call($ as never, bash('TARGET_APP=/Applications/Overture.app/Contents/MacOS/Overture osascript -e \'tell application "System Events" to keystroke "n"\'', 'o3'))
  const runsBefore = w.runs.length
  expect((await command($ as never, 'home')).text).toBe('Home is on in this session.')
  const card = w.bands[w.bands.length - 1] as Row
  expect(card).toMatchObject({ mod: 'scope-modes', id: 'held', slot: 'held', frame: { kind: 'box' } })
  // The same open held twice is one row.
  expect(card.lines).toEqual([
    [{ text: 'Held while you were away', color: 'warning' }],
    [{ text: 'Open https://claude.ai/artifact/abc ' }, { button: 'held-1', label: 'Open' }],
    { divider: true },
    [{ text: 'Type into Overture ' }, { button: 'held-2', label: 'Do it' }],
  ])
  // Coming home opened nothing and asked Claude for nothing.
  expect(w.prompts).toEqual([])
  expect(w.runs.slice(runsBefore).filter(r => r[0] === 'open' || r[0] === 'osascript')).toEqual([])
  expect((await say($ as never, 'hi')).context?.join('\n')).toMatch(/Dan is back at the Mac/)

  const ui = await ($ as never as { ui: { mount: (m: object) => Promise<{ press: (t: object) => Promise<unknown>; unmount: () => Promise<void> }> } }).ui.mount({ plugin: 'mod-kit', surface: 'terminal', component: 'AbovePrompt', props: { hasSurvey: false } })
  await ui.press({ key: 'scope-modes:held-1' })
  await clock.settle()
  expect(w.prompts.filter(p => p.startsWith('Dan is back'))).toEqual([
    'Dan is back and picked this from what was held while he was away: Open https://claude.ai/artifact/abc. Do it now. What was held: Artifact {"action":"open","url":"https://claude.ai/artifact/abc"}',
  ])
  const after = w.bands[w.bands.length - 1] as Row
  expect(after.lines).toEqual([[{ text: 'Held while you were away', color: 'warning' }], [{ text: 'Type into Overture ' }, { button: 'held-2', label: 'Do it' }]])
  await ui.press({ key: 'scope-modes:held-2' })
  await clock.settle()
  expect(w.cleared).toContain('held')
  await ui.unmount()
})

// The manual steps mod (#614), standing in: a call to HoldIt holds a step through the noun.
const holder: { name: string; register: Register } = {
  name: 'manual-steps',
  register: on => {
    // Its tool is matched in the hook, since a stand-in's tool is in no list of tools Claude Code's types name.
    on('tool.call', async ($, e, next) => {
      if (String(e.tool) !== 'HoldIt') return next(e)
      const r = await $.scopeModes.hold({ label: 'Paste the key into Stripe', prompt: 'Walk Dan through the Stripe key step.' })
      return { result: r, text: JSON.stringify(r) } as never
    })
  },
}

test('another mod holds its own item while away, and is told nothing was held at home', { plugins: [deps, isItLive, holder] }, async ($, on) => {
  const { w, clock } = world(on)
  await start($ as never, clock)
  const holdIt = () => call($ as never, { tool: 'HoldIt', tool_use_id: 'h' } as never)
  expect(await holdIt()).toBe('{"isHeld":false}')
  await command($ as never, 'away')
  // Held, with the refusal worded as this mod's own held actions are, for a guard that holds a call
  // (the keystroke guard, #707) to answer it with and draw the same card.
  expect(JSON.parse(await holdIt())).toEqual({
    isHeld: true,
    card: { guard: 'Away', reason: 'Held for when you are back: Paste the key into Stripe.', safeWay: 'Claude publishes a private page for your phone instead.' },
    deny: `Held: Dan is away from the Mac, so "Paste the key into Stripe" waits for him to come back. ${publishInstead('what he needs to see')}`,
  })
  await command($ as never, 'home')
  expect((w.bands[w.bands.length - 1] as Row).lines[1]).toEqual([{ text: 'Paste the key into Stripe ' }, { button: 'held-1', label: 'Do it' }])
})

// The manual steps mod pins nothing on the Mac while it is asleep and so sends no notification for it
// (#1245): what keeps it quiet is this noun holding the card, so that is held here, against the real
// sleep record, not against a stand in.
test('while the Mac is asleep another mod\'s item is held, even at home, and an ended sleep holds nothing (#1245, #841)', { plugins: [deps, isItLive, holder] }, async ($, on) => {
  const { w, clock } = world(on)
  await start($ as never, clock)
  const holdIt = () => call($ as never, { tool: 'HoldIt', tool_use_id: 'h' } as never)
  expect(await holdIt()).toBe('{"isHeld":false}')
  w.files[CURRENT] = asleepRecord()
  expect(JSON.parse(await holdIt())).toMatchObject({ isHeld: true })
  w.files[CURRENT] = asleepRecord({ until: T0 })
  expect(await holdIt()).toBe('{"isHeld":false}')
})

closingChecks({ holds: ['held pick', 'no build'], ownAsksOver: 2 })
