// The bigger is better guard: the list of its features, and the one session start hook the engine
// takes from a mod. A feature is one module beside this file (feature.ts says what one is), so a
// new one adds its import and its line in the list here. One with work of its own at a session
// start adds one more line, where the start says; nothing else in this file changes.

import type { Register } from 'claude-code'
import { again } from './again.ts'
import { agents, sweptDispatches } from './agents.ts'
import { design } from './design.ts'
import { UP_FRONT, type Tool } from './feature.ts'
import { firstChange, offSaid } from './first-change.ts'
import { artifactShapes } from './artifact-shapes.ts'
import { seeded } from './baseline.ts'
import { offer } from './offer.ts'
import { listed, owed } from './owed.ts'
import { pairings } from './pairings.ts'
import { passes, swept } from './passes.ts'
import { published } from './published.ts'
import { keepHeadless, opened } from './records.ts'
import { results, resultsWaiting, typedShown } from './results.ts'
import { step } from './step.ts'
import { unguardedSaid } from './unguarded.ts'
import { watcher } from './watcher.ts'

export const register: Register = on => {
  const tools: Tool[] = []
  const tool = (offered: Tool) => {
    tools.push(offered)
  }

  // The list: one line a feature. Each registers its own hooks on `on`, and hands `tool` every
  // tool it offers.
  offer(on, tool)
  again(on, tool)
  // Ahead of passes: of two hooks on one tool the engine asks the one registered first, and this
  // feature's hook on the claim tool answers a dispatched agent's claim and hands on every other.
  agents(on, tool)
  passes(on, tool)
  watcher(on, tool)
  firstChange(on, tool)
  artifactShapes(on, tool)
  // After the shape log: of two hooks on one tool the engine asks the one registered first, so a
  // publish this check refuses is still logged as it arrived.
  published(on, tool)
  design(on, tool)
  // Ahead of owed: of two hooks on one tool the engine asks the one registered first, and the
  // results hook on a question for Dan words it before the owed hook reads it and carries on from
  // his answer once that hook has recorded it. The pairings hook on such a question words one
  // about a pairing before the owed hook reads it, so it stands ahead of owed too.
  results(on, tool)
  pairings(on, tool)
  owed(on, tool)

  on('session.start', async ($, e, next) => {
    const r = await next(e)
    // At every start, a headless one included. Whether a tool is shown up front is decided here,
    // from UP_FRONT, so a feature cannot set it apart from that list.
    for (const offered of tools) {
      await step($, `register its ${offered.name} tool`, `this session has no ${offered.name} tool`, () => $.tool.register({ ...offered, isDeferred: !UP_FRONT.has(offered.name) }))
    }
    await step($, 'keep whether anybody is at the prompt', 'its lines for this session say that is not known', () => keepHeadless($, e.isInteractive))
    // Off the start's own path, one call after another, so their lines are written in order. A
    // feature with work of its own at a start adds its call under the record files', as a function
    // that never throws: the engine follows `$` only into a function named where it is called, so
    // these cannot come from the list.
    $.clock.after(0, () => {
      void (async () => {
        await opened($, e.cwd)
        await offSaid($)
        // Ahead of everything slower, so a change made right after the first start on a Mac finds
        // the pass of a job already under way.
        await seeded($, e.cwd)
        await swept($)
        await sweptDispatches($)
        await listed($, e.cwd, await resultsWaiting($, e.cwd))
        await unguardedSaid($, e.isInteractive)
        // Last: it asks nothing of Dan, so what waits on him is said first.
        await typedShown($)
      })()
    })
    return r
  })
}
