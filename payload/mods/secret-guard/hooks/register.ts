import type { EngineInterface, Register } from 'claude-code'
import type { SecretGuard } from '../types/index.d.ts'
import {
  blockedCommand,
  commandRefusal,
  findKnownSecret,
  isEnvFile,
  refusalShownOnScreen,
  SAFE_WAY,
  scrub,
  secretsFromEnvList,
  secretsFromEnvText,
  textsRun,
  type Values,
  valuesSetBy,
} from './secrets.ts'
import { cutCall, neverThrows } from './mod-kit/hold.ts'

// Secret echo guard (claude-config#607). The known values are held in this module's memory only,
// never in $.store or on disk: a copy kept to protect a secret would be one more place to leak it.
// A reload starts the module over and session.start fires again, which reloads them.
let known: string[] = []
// #1703: the .env files written this session, by path, never their values, in $.state, which the
// engine holds for the session across a hot reload. A reload loads the environment, the gh token and
// the .env files at the top of the project again, but a secret Claude wrote into a .env file
// anywhere else (a monorepo's apps/web/.env) was held only in the module, so after a reload it went
// out unrefused. Each start reads these files again too. Added by version, so two writes at once
// both land; a path that cannot be kept is said, as a source that cannot be read is.
const writtenRef = { plugin: 'secret-guard', key: 'written' } as const
const keepWritten = async ($: EngineInterface, path: string) => {
  try {
    for (let i = 0; i < 5; i++) {
      const held = await $.state.get(writtenRef)
      const all = held.value ?? []
      if (all.includes(path)) return
      if ((await $.state.set(writtenRef, [...all, path], { ifVersion: held.version })).isSet) return
    }
    throw new Error('the list kept changing underneath five writes in a row')
  } catch (err) {
    $.ui.log(`Secret guard couldn't keep ${path} for a reload of the mod (${err instanceof Error ? err.message : String(err)}), so after one the secrets written there are guarded by their shape only.`)
  }
}

const WRITERS = new Set(['Write', 'Edit', 'MultiEdit', 'NotebookEdit'])

// The text a writer tool is about to put into its file, whichever tool it is.
const newTextOf = (input: Record<string, unknown>): string => {
  if (Array.isArray(input.edits)) return (input.edits as { new_string?: unknown }[]).map(x => String(x.new_string ?? '')).join('\n')
  return String(input.content ?? input.new_string ?? input.new_source ?? '')
}

const strings = (v: unknown, out: string[] = []): string[] => {
  if (typeof v === 'string') out.push(v)
  else if (Array.isArray(v)) for (const x of v) strings(x, out)
  else if (v && typeof v === 'object') for (const x of Object.values(v)) strings(x, out)
  return out
}

const run = async ($: EngineInterface, argv: string[], cwd?: string): Promise<string | undefined> => {
  try {
    const r = await $.process.run(argv, { cwd, timeoutMs: 10_000 })
    return r.exitCode === 0 ? r.stdout : undefined
  } catch {
    return undefined
  }
}

// Every source the spec names. A source that cannot be read is said so by name rather than read
// as holding no secrets (L215): the guard still runs on the shapes and on what it did read.
const loadSecrets = async ($: EngineInterface, cwd: string): Promise<string[]> => {
  const found: string[] = []
  const missing: string[] = []

  const env = await run($, ['env'])
  if (env === undefined) missing.push('the environment')
  else found.push(...secretsFromEnvList(env))

  const gh = await run($, ['gh', 'auth', 'token'])
  if (gh !== undefined && gh.trim()) found.push(gh.trim())
  else missing.push('the gh token')

  const root = (await run($, ['git', 'rev-parse', '--show-toplevel'], cwd))?.trim()
  for (const dir of [...new Set([cwd, root].filter((d): d is string => !!d))]) {
    let entries: { name: string; kind: string }[] = []
    try {
      entries = await $.fs.list(dir)
    } catch {
      missing.push(`the folder ${dir}`)
      continue
    }
    for (const ent of entries) {
      if (ent.kind !== 'file' || !isEnvFile(ent.name)) continue
      try {
        found.push(...secretsFromEnvText(await $.fs.read(`${dir}/${ent.name}`)))
      } catch {
        missing.push(`${dir}/${ent.name}`)
      }
    }
  }
  // The .env files written earlier this session (#1703), read again after a reload.
  let written: string[] = []
  try {
    written = (await $.state.get(writtenRef)).value ?? []
  } catch {
    missing.push('the .env files written this session')
  }
  for (const path of written) {
    try {
      found.push(...secretsFromEnvText(await $.fs.read(path)))
    } catch {
      // A file removed since holds nothing left to guard; any other failure is named.
      if (await $.fs.exists(path).catch(() => true)) missing.push(path)
    }
  }
  // One dim line per source it could not read, once per session (docs/mods-design.md).
  for (const m of missing) $.ui.log(`Secret guard couldn't read ${m}, so it's guarded by its shape only.`)
  return [...new Set(found)]
}

const GUARD = 'Secret guard'
const OUTBOUND = 'Refer to it by its name, not its value.'
// The refusal when the check itself failed, with why when the engine says (#1298).
const cannotCheck = (why?: string): string =>
  `Blocked: the secret guard could not check this for secrets${why ? ` (${why})` : ''}, so it did not run. Try it again; if it fails the same way, tell Dan.`
const SCREEN_FAILED = cannotCheck()
const WITHHELD = '[Output withheld: the secret guard could not check it for secrets.]'

// A row the scrub could not read, with every text it carries replaced, so a scrub that fails keeps
// nothing it could not check (#1298, L42). Each tool result keeps its id, so the call it answers
// still has its answer; a block of another kind (an image) is kept, as the scrub keeps it.
const withheld = (content: unknown): unknown[] => {
  if (!Array.isArray(content)) return [{ type: 'text', text: WITHHELD }]
  return content.map(b => {
    if (!b || typeof b !== 'object') return { type: 'text', text: WITHHELD }
    const block = b as Record<string, unknown>
    if (block.type === 'tool_result') return { type: 'tool_result', tool_use_id: block.tool_use_id, content: WITHHELD, ...(block.is_error === true ? { is_error: true } : {}) }
    if (block.type === 'text' || typeof block.text === 'string') return { type: 'text', text: WITHHELD }
    return block
  })
}

const TEXT_RUN_AS_A_COMMAND_DEPTH = 4
const printedBy = async ($: EngineInterface, command: string, depth = 0, setOutside?: Values): Promise<string | undefined> => {
  const read = await $.modkit.pipeline({ command, assignments: true })
  const what = blockedCommand(read, command, setOutside)
  if (what || depth >= TEXT_RUN_AS_A_COMMAND_DEPTH) return what
  const texts = textsRun(read)
  const set = texts.length ? valuesSetBy(read, setOutside) : undefined
  for (const text of texts) {
    const inside = await printedBy($, text, depth + 1, set)
    if (inside) return inside
  }
  return undefined
}

// The one check of a tool call, made for every call reaching this mod's tool.call hook and for one
// another mod answers itself, through the screen below: the refusal, card and toast included, or
// undefined when the call carries no secret.
const refusalFor = async ($: EngineInterface, input: Record<string, unknown>): Promise<{ deny: string } | undefined> => {
  const toolUseId = String(input.tool_use_id ?? '')
  if (input.tool === 'Bash') {
    const what = await printedBy($, String(input.command ?? ''))
    if (what) {
      await $.modkit.blocked({ toolUseId, guard: GUARD, reason: `This would print ${what}.`, safeWay: SAFE_WAY })
      await $.ui.toast('Blocked a command that would print a secret.')
      return { deny: toolUseId ? commandRefusal(what) : refusalShownOnScreen(what) }
    }
  }
  const path = String(input.file_path ?? input.notebook_path ?? '')
  const intoEnvFile = WRITERS.has(String(input.tool)) && isEnvFile(path)
  if (!intoEnvFile && strings(input).some(s => findKnownSecret(s, known))) {
    await $.modkit.blocked({ toolUseId, guard: GUARD, reason: 'This message contains a secret.', safeWay: OUTBOUND })
    await $.ui.toast('Blocked a message containing a secret.')
    return { deny: `Blocked: this message contains a secret. ${OUTBOUND}` }
  }
  return undefined
}

export const register: Register = on => {
  // A mod that answers a tool call itself never calls next, so this mod's tool.call hook never sees
  // the call when that mod loads above it (#707). Such a mod asks here first, through mod-kit's
  // screen. The answer is this mod's own hook on the noun's event below, which has the whole $
  // (mod-kit's card among it); the method here answers only when that hook failed, and refuses (L42).
  on('engine.create', async ($, e, next) => {
    const built = await next(e)
    const secretGuard: SecretGuard = { screen: async () => ({ deny: SCREEN_FAILED }) }
    return { ...built, secretGuard }
  })
  on('secretGuard.screen', async ($, e) => ({ value: (await refusalFor($, e as unknown as Record<string, unknown>)) ?? null }))

  on('session.start', async ($, e, next) => {
    known = await loadSecrets($, e.cwd)
    return next(e)
  })

  on('tool.call', async ($, e, next) => {
    const input = e as unknown as Record<string, unknown>
    const refused = await refusalFor($, input)
    if (refused) return refused
    // A secret written into a .env file is one to guard from now on.
    const path = String(input.file_path ?? input.notebook_path ?? '')
    if (WRITERS.has(String(e.tool)) && isEnvFile(path)) {
      known = [...new Set([...known, ...secretsFromEnvText(newTextOf(input))])]
      await keepWritten($, path)
    }
    return next(e)
  }).catch(($, e, next) => cutCall('the secret guard', e, next, {
    // A hook that fails is skipped and the call runs unscreened, so a check that throws (an older
    // mod-kit with no commands reader, #1281) refuses (#1298, L42). Once next was called the call
    // was judged and passed on, and what it settled to stands, replayed OUTSIDE neverThrows: the
    // call has already run beneath, so a refusal saying it did not run would be untrue and could
    // make Claude run it twice, and the tool's own failure reaches Claude instead (#2039).
    // Said by the failure's kind only, never the error's own words, which can quote the very input
    // the check could not read, secret and all (lessons review of #1298). Should even reading the
    // kind fail, the refusal without a reason holds the call, so a catch before next never throws.
    work: () => ({ deny: cannotCheck(next.error?.kind === 'timeout' ? 'it ran out of time' : 'it failed') }),
    held: () => ({ deny: SCREEN_FAILED }),
    last: { deny: SCREEN_FAILED },
  }))

  on('session.append', async ($, e, next) => {
    if (e.door !== 'tool-result' && e.door !== 'tool-message') return next(e)
    let count = 0
    const clean = (t: string): string => {
      const r = scrub(t, known)
      count += r.count
      return r.text
    }
    const content = e.message.content.map(b => {
      const block = b as unknown as Record<string, unknown>
      if (block.type === 'text' && typeof block.text === 'string') return { ...block, text: clean(block.text) }
      if (block.type === 'tool_result') {
        const c = block.content
        if (typeof c === 'string') return { ...block, content: clean(c) }
        if (Array.isArray(c)) {
          return {
            ...block,
            content: c.map(x => {
              const inner = x as Record<string, unknown>
              return inner.type === 'text' && typeof inner.text === 'string' ? { ...inner, text: clean(inner.text) } : inner
            }),
          }
        }
      }
      return block
    }) as typeof e.message.content
    if (count === 0) return next(e)
    // The scrubbed row is passed on before the toast, so a toast that fails cannot keep it back.
    const kept = await next({ ...e, message: { ...e.message, content } })
    await $.ui.toast(`Hid ${count} secret${count === 1 ? '' : 's'} from a command's output.`)
    return kept
  }).catch(($, e, next) => next.called ? next(e) : neverThrows(
    // A hook that fails is skipped and the row is kept as it came, secrets and all, so a scrub that
    // throws withholds the row's text instead (#1298, L42). Once next was called the scrubbed row
    // was kept, and that stands, replayed outside neverThrows (#2039). Before next, the row goes on
    // withheld block by block, each tool result keeping its id. That reads only plain data (the
    // engine refuses any other row before a hook sees it), so it can fail only in next, and a
    // second next is answered with that first outcome: the one withheld text below, which has no
    // ids, never reaches the transcript. It and the refusal are there so the catch never throws.
    () => (e.door !== 'tool-result' && e.door !== 'tool-message') ? next(e) : next({ ...e, message: { ...e.message, content: withheld(e.message?.content) as typeof e.message.content } }),
    () => next({ ...e, message: { ...e.message, content: [{ type: 'text', text: WITHHELD }] as typeof e.message.content } }),
    { deny: WITHHELD },
  ))
}
