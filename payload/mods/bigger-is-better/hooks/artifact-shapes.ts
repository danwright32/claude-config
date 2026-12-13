// The Artifact shape log: what a call of a publishing tool looks like to this mod's hooks, recorded
// as shapes and never as values, so the offer page (#4195) rests on what was seen rather than
// guessed. The tools are those of publishing.ts, the one list the page check reads too: the
// Artifact tool, and the claude-artifacts tools a session has in its place.
//
// At each event it hooks on such a call (the permission check, the call as it arrives, and the
// result the call came back with) it writes one `artifact-shape` line to the events file through
// records.ts. A line holds the event, the tool, the action when it is one of the Artifact tool's
// own words, and each key of the input or result with the type of its value; a result line adds whether a
// claude.ai artifact link and a version id are present, and under which keys. No value is ever
// written: no path, link, title, description, file, prompt or text, nor any part of one.
//
// It refuses nothing, changes no call and draws nothing. Every line is written off the call's
// path, by the clock, so the call never waits on it. Where Claude Code cuts one of its hooks, the
// catch answers nothing, so the call goes on as if the hook were absent, and the cut is said and
// kept as the mod's own failure.

import type { EngineInterface, On } from 'claude-code'
import { GUARD, type OffersTool } from './feature.ts'
import { cutCall, cutCheck, cutWhy, type Cut } from './mod-kit/hold.ts'
import { toolArgs } from './mod-kit/toolargs.ts'
import { ARTIFACT, ARTIFACT_ACTIONS, PUBLISHING_TOOLS, type Hooked } from './publishing.ts'
import { EVENTS, event } from './records.ts'
import { fault } from './step.ts'

export const SHAPE_KIND = 'artifact-shape'

/** The Artifact tool's own words for `action`. Any other value is recorded as `other`, and none as null. */
export const ACTIONS = ARTIFACT_ACTIONS
/** A key's name is kept to this many characters. */
export const KEY_CHARS = 40
/** Keys past this many, in sorted order, are counted in `cut` and never named. */
export const MAX_KEYS = 48
// How far into a result the walk for a link and a version id goes, how much of it it visits, and
// how many places it names for each.
const MAX_DEPTH = 4
const MAX_NODES = 2000
const MAX_PLACES = 8

export type Shape = 'string' | 'number' | 'boolean' | 'list' | 'object' | 'null' | 'other'
export type Keys = { keys: { key: string; type: Shape }[]; cut: number }

export const typeOf = (v: unknown): Shape =>
  v === null ? 'null' : Array.isArray(v) ? 'list' : typeof v === 'string' || typeof v === 'number' || typeof v === 'boolean' || typeof v === 'object' ? (typeof v as Shape) : 'other'

const isObject = (v: unknown): v is Record<string, unknown> => typeof v === 'object' && v !== null && !Array.isArray(v)

/** The action word of a call: one of ACTIONS, `other` for any other value, null where there is none or the tool is not Artifact, whose words these are. */
export const actionOf = (tool: string, input: Record<string, unknown>): string | null => {
  if (tool !== ARTIFACT || !('action' in input) || input.action === undefined) return null
  const a = input.action
  return typeof a === 'string' && (ACTIONS as readonly string[]).includes(a) ? a : 'other'
}

/** Each key of an object, sorted, cut at KEY_CHARS, with the type of its value; anything that is no object has none. */
export const keysOf = (v: unknown): Keys => {
  if (!isObject(v)) return { keys: [], cut: 0 }
  const names = Object.keys(v).sort()
  return { keys: names.slice(0, MAX_KEYS).map(k => ({ key: k.slice(0, KEY_CHARS), type: typeOf(v[k]) })), cut: Math.max(0, names.length - MAX_KEYS) }
}

const LINK = /https:\/\/claude\.ai\/(?:code\/)?artifact\/[A-Za-z0-9_-]/
const VERSION_IN_TEXT = /\bversion[ _-]?id\b[\s:=]*[A-Za-z0-9]/i
const VERSION_KEY = /^version(?:[_-]?id)?$/i
// A key named where it was found only when it reads as a name, since a key can be a file's path.
const NAMED = /^[A-Za-z_][A-Za-z0-9_]{0,39}$/
const placeOf = (key: string) => (NAMED.test(key) ? key : '?')

export type Found = { link: boolean; linkAt: string[]; version: boolean; versionAt: string[] }

/**
 * Whether a result carries a claude.ai artifact link and a version id, and the keys each was found
 * under (`result.url`, `text`, `[]` for an item of a list, `?` for a key that does not read as a
 * name). A version id is a key named for it holding a value, or text that names one.
 */
export const foundIn = (r: unknown): Found => {
  const linkAt = new Set<string>()
  const versionAt = new Set<string>()
  let visited = 0
  const walk = (v: unknown, at: string[], depth: number) => {
    if (visited++ >= MAX_NODES || depth > MAX_DEPTH) return
    const place = at.join('.')
    if (typeof v === 'string') {
      if (LINK.test(v) && linkAt.size < MAX_PLACES) linkAt.add(place)
      if (VERSION_IN_TEXT.test(v) && versionAt.size < MAX_PLACES) versionAt.add(place)
      return
    }
    if (Array.isArray(v)) {
      for (const item of v) walk(item, [...at, '[]'], depth + 1)
      return
    }
    if (!isObject(v)) return
    for (const k of Object.keys(v).sort()) {
      const inner = v[k]
      const here = [...at, placeOf(k)]
      if (VERSION_KEY.test(k) && ((typeof inner === 'string' && inner.trim() !== '') || (typeof inner === 'number' && Number.isFinite(inner))) && versionAt.size < MAX_PLACES) versionAt.add(here.join('.'))
      walk(inner, here, depth + 1)
    }
  }
  walk(r, [], 0)
  return { link: linkAt.size > 0, linkAt: [...linkAt], version: versionAt.size > 0, versionAt: [...versionAt] }
}

/** A result line's shape: its keys with their types, and what foundIn finds in it. */
export const resultOf = (r: unknown): { result: Keys['keys']; resultCut: number } & Found => {
  const { keys, cut } = keysOf(r)
  return { result: keys, resultCut: cut, ...foundIn(r) }
}

/** An input line's shape: the action word and the input's keys with their types. */
const inputOf = (tool: string, input: Record<string, unknown>) => {
  const { keys, cut } = keysOf(input)
  return { action: actionOf(tool, input), input: keys, inputCut: cut }
}

// Written by the clock, off the call's path: the call never waits on a write of the events file.
function later($: EngineInterface, line: Record<string, unknown>): void {
  $.clock.after(0, () => {
    void event($, SHAPE_KIND, line)
  })
}

/**
 * A cut hook's catch saying so: the mod's own failure, kept and said, started and never waited on.
 * Never throws, and answers false, so the catch that asks it answers nothing for the call.
 *
 * The page check (published.ts) is a hook on the same call and is cut with this one, and this catch
 * is the one asked for every such call, so its line says what the cut means for the page check too:
 * at the call, before it ran, that the check did not finish and the call went on unless the page
 * check's own catch refused it; after it ran (`ran`), that a page it published may not be on
 * record. The permission check comes ahead of the page check, so nothing is said of it there.
 */
function cutSaid($: EngineInterface, tool: string, at: 'tool.check' | 'tool.call', cut: Cut, ran = false): false {
  const lines = `that call's shape lines may be missing from ${EVENTS}`
  const so =
    at === 'tool.check'
      ? `${lines}, and the call went on unchanged`
      : ran
        ? `${lines}, and a page of the guard's it published may not be recorded`
        : `${lines} and the page check did not finish on it: unless it carried a page of the guard's, it went on unchecked`
  try {
    void fault($, `finish its hooks on ${tool === ARTIFACT ? 'an Artifact' : `a ${tool}`} call at ${at}`, so, cutWhy(cut)).catch(() => undefined)
  } catch {
    // The call goes on all the same.
  }
  return false
}

/** The Artifact shape log feature: a hook at the permission check and one at the call, on each publishing tool. */
export const artifactShapes = (on: On, _tool: OffersTool) => {
  for (const tool of PUBLISHING_TOOLS) {
    // Every hook of this mod that matches a cut call has its catch asked, so these catches say a
    // cut in words that do not claim which hook it was.
    on('tool.check', { tool: tool as Hooked }, async ($, e, next) => {
      const x = e as unknown as { input?: unknown }
      const input = isObject(x.input) ? x.input : {}
      later($, { event: 'tool.check', tool, ...inputOf(tool, input) })
      return next(e)
    }).catch(($, e, next) => cutCheck(GUARD, next, { mine: () => cutSaid($, tool, 'tool.check', next.error) }))

    // Cut before the call ran, the catch answers nothing and the call goes on; cut after, it
    // answers what the call settled to.
    on('tool.call', { tool: tool as Hooked }, async ($, e, next) => {
      const input = toolArgs(e as unknown as Record<string, unknown>)
      const action = actionOf(tool, input)
      later($, { event: 'tool.call', tool, ...inputOf(tool, input) })
      const r = await next(e)
      later($, { event: 'result', tool, action, ...resultOf(r) })
      return r
    }).catch(($, e, next) => cutCall(GUARD, e, next, { mine: () => next.called || cutSaid($, tool, 'tool.call', next.error), after: () => (cutSaid($, tool, 'tool.call', next.error, true), next(e)) }))
  }
}
