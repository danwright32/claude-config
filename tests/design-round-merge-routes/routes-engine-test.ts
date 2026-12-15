// The engine half of tests/test-design-round-merge-routes.sh (claude-config#3990). The suite copies
// this file into a throwaway copy of the design round guard as a test file and runs it with
// `claude plugin test`. Each scenario is one git command run in a real throwaway repository's
// checkout, standing where the guard's tests keep /w/slate, with git answered as real git answered
// there (world.ts `ctl.real`). It asserts nothing: it prints, for each scenario, whether the guard
// let the command run, what it said, and every question it put that had no recorded answer, and the
// suite judges those lines.
import { test } from './mod-kit/tests/hang-ceiling.ts'
import { call, refusalOf, withKit, world } from './world.ts'
import { SCENARIOS } from './zz-merge-routes-said.ts'

for (const s of SCENARIOS)
  test(`#3990 merge route: ${s.name}`, withKit, async ($, on) => {
    const w = world($, on, { files: s.files })
    const unanswered: string[] = []
    w.ctl.real = { says: s.says, unanswered }
    const why = refusalOf(await call($, { tool: 'Bash', command: s.command }))
    const skipped = w.logged.filter(l => l.text.includes('not asked about')).map(l => l.text)
    console.log(`ROUTE-RESULT ${JSON.stringify({ name: s.name, ran: w.ran.length, why, unanswered, skipped, asked: w.gitRuns })}`)
  })
