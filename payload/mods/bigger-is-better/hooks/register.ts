import type { Register } from 'claude-code'
import { again } from './again.ts'
import { agents } from './agents.ts'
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
import { lookedAtStart } from './settled.ts'
import { step } from './step.ts'
import { unguardedSaid } from './unguarded.ts'
import { watcher } from './watcher.ts'

export const register: Register = on => {
  const tools: Tool[] = []
  const tool = (offered: Tool) => {
    tools.push(offered)
  }

  offer(on, tool)
  again(on, tool)
  agents(on, tool)
  passes(on, tool)
  watcher(on, tool)
  firstChange(on, tool)
  artifactShapes(on, tool)
  published(on, tool)
  design(on, tool)
  results(on, tool)
  pairings(on, tool)
  owed(on, tool)

  on('session.start', async ($, e, next) => {
    const r = await next(e)
    for (const offered of tools) {
      await step($, `register its ${offered.name} tool`, `this session has no ${offered.name} tool`, () => $.tool.register({ ...offered, isDeferred: !UP_FRONT.has(offered.name) }))
    }
    await step($, 'keep whether anybody is at the prompt', 'its lines for this session say that is not known', () => keepHeadless($, e.isInteractive))
    $.clock.after(0, () => {
      void (async () => {
        await lookedAtStart($)
        await opened($, e.cwd)
        await offSaid($)
        await seeded($, e.cwd)
        await listed($, e.cwd, await resultsWaiting($, e.cwd))
        await unguardedSaid($, e.isInteractive)
        await typedShown($)
        await swept($)
      })()
    })
    return r
  })
}
