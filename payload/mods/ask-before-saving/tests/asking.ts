// A test of the question before a save, as it was asked about every place (claude-config#4336).
// That question is switched off for the memory folder, MEMORY.md, CLAUDE.md and AGENTS.md, and the
// code that asked it is left in place, so a test of that code is written with `asking` where another
// is written with `test`: it runs in a world whose environment asks the question everywhere, and so
// keeps that code held to what it did. A test written with `test` runs the mod as it ships.
//
// The mod's hooks run in a copy of its modules a test cannot reach, so the switch is one the world
// carries: a test file's world spreads `askEnv()` into the environment it stands in for.
import type { TestBody, TestOptions } from 'claude-code/testing'
import { ASK_EVERYWHERE } from '../hooks/rules.ts'
import { endHeld, test } from './mod-kit/tests/hang-ceiling.ts'

let everywhere = false

/** What a world adds to Claude Code's environment: the switch, only inside a test written with `asking`. */
export const askEnv = (): Record<string, string> => (everywhere ? { [ASK_EVERYWHERE]: '1' } : {})

/** A test body run in the asking world; exported so a test can hold its end to handing the switch back. */
export const asked = (body: TestBody): TestBody => async ($, on) => {
  everywhere = true
  try {
    return await body($, on)
  } finally {
    // What the test left waiting ends in the world it began in, then the switch goes back, even when
    // ending it throws: every later test written with `test` reads the switch.
    try {
      await endHeld()
    } finally {
      everywhere = false
    }
  }
}

export function asking(name: string, body: TestBody): void
export function asking(name: string, options: TestOptions, body: TestBody): void
export function asking(name: string, first: TestBody | TestOptions, body?: TestBody): void {
  if (typeof first === 'function') return test(name, asked(first))
  if (body === undefined) throw new Error(`test '${name}' was given options and no body`)
  return test(name, first, asked(body))
}
