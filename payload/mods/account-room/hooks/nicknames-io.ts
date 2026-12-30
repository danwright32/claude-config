import type { Run } from './readings-io.ts'
import { mergeNicknames, nicknameRefusal, nicknamesPath, parseNicknames, serializeNicknames, withName } from './store.ts'
import type { Nicknames } from './store.ts'

export type NicknamesIo = {
  run: (argv: readonly string[]) => Promise<Run>
  sleep: (ms: number) => Promise<void>
  now: () => number | Promise<number>
  read: (path: string) => Promise<string | undefined>
  write: (path: string, text: string) => Promise<void>
  names: (dir: string) => Promise<string[]>
  modifiedAt: (path: string) => Promise<number | undefined>
  note: (key: string, text: string, debug?: boolean) => void
}

const LOCK_STALE_MS = 30_000
const LOCK_TRIES = 50
const LOCK_PAUSE_MS = 100
const COPY_PREFIX = 'account-room-nicknames.json.conflict-'

const message = (err: unknown) => String((err as Error)?.message ?? err)
export const stateDir = (home: string) => `${home}/.claude/state/account-room`

export const writeWhole = async (io: Pick<NicknamesIo, 'run' | 'write'>, home: string, path: string, text: string) => {
  await io.run(['mkdir', '-p', stateDir(home)])
  const mk = await io.run(['mkdir', '-p', path.slice(0, path.lastIndexOf('/'))])
  if (mk.exitCode !== 0) throw new Error(mk.stderr.trim() || `mkdir exited ${mk.exitCode}`)
  const tmp = `${stateDir(home)}/${crypto.randomUUID()}.tmp`
  await io.write(tmp, text)
  const mv = await io.run(['mv', '-f', tmp, path])
  if (mv.exitCode !== 0) {
    await io.run(['rm', '-f', tmp]).catch(() => undefined)
    throw new Error(mv.stderr.trim() || `mv exited ${mv.exitCode}`)
  }
}

const locked = async <T>(io: NicknamesIo, home: string, work: () => Promise<T>): Promise<T> => {
  await io.run(['mkdir', '-p', stateDir(home)])
  const lock = `${stateDir(home)}/write.lock`
  for (let i = 0; i < LOCK_TRIES; i++) {
    const r = await io.run(['mkdir', lock])
    if (r.exitCode === 0) {
      const token = `${lock}/${crypto.randomUUID()}`
      try {
        await io.write(token, '')
      } catch (err) {
        await io.run(['rmdir', lock]).catch(() => undefined)
        throw err
      }
      try {
        return await work()
      } finally {
        const mine = await io.run(['rm', token]).catch(() => undefined)
        if (mine?.exitCode === 0) await io.run(['rmdir', lock]).catch(() => undefined)
      }
    }
    const modifiedAt = await io.modifiedAt(lock)
    if (modifiedAt !== undefined && (await io.now()) - modifiedAt > LOCK_STALE_MS) {
      const aside = `${lock}.stale.${crypto.randomUUID()}`
      const mv = await io.run(['mv', lock, aside]).catch(() => undefined)
      if (mv?.exitCode === 0) {
        const rm = await io.run(['rm', '-rf', aside]).catch(() => undefined)
        if (rm?.exitCode !== 0) io.note('stale-lock', `account-room: a stale lock was moved aside but could not be removed: ${aside}`, true)
      }
      continue
    }
    await io.sleep(LOCK_PAUSE_MS)
  }
  throw new Error(`another session has held ${lock} for over ${(LOCK_TRIES * LOCK_PAUSE_MS) / 1000} seconds`)
}

const loadNicknameFile = async (io: NicknamesIo, home: string): Promise<Nicknames | string> => {
  try {
    const text = await io.read(nicknamesPath(home))
    return text === undefined ? { names: {} } : parseNicknames(text)
  } catch (err) {
    return message(err)
  }
}

const conflictCopies = async (io: NicknamesIo, home: string): Promise<{ name: string; file: Nicknames | string }[]> => {
  const dir = `${home}/.claude/mods`
  let names: string[]
  try {
    names = (await io.names(dir)).filter(n => n.startsWith(COPY_PREFIX))
  } catch (err) {
    io.note('copies-unlisted', `Account room: ${dir} could not be listed, so a nickname conflict copy in it is not merged: ${message(err)}`)
    return []
  }
  const out: { name: string; file: Nicknames | string }[] = []
  for (const name of names) {
    const file = await io.read(`${dir}/${name}`).then(t => (t === undefined ? 'gone from the folder' : parseNicknames(t)), err => message(err))
    if (typeof file === 'string') io.note(`copy-unreadable:${name}`, `Account room: the nickname conflict copy ${name} could not be read: ${file}. It is left where it is.`)
    out.push({ name, file })
  }
  return out
}

export const loadNicknames = async (io: NicknamesIo, home: string): Promise<Nicknames | string> => {
  const main = await loadNicknameFile(io, home)
  if (typeof main === 'string') return main
  const copies = (await conflictCopies(io, home)).flatMap(c => (typeof c.file === 'string' ? [] : [c.file]))
  return copies.length ? mergeNicknames([main, ...copies]) : main
}

const updateNicknames = async (io: NicknamesIo, home: string, answer?: { id: string; name: string | null }) =>
  locked(io, home, async () => {
    const main = await loadNicknameFile(io, home)
    if (typeof main === 'string') throw new Error(`the nicknames file could not be read: ${main}`)
    const copies = (await conflictCopies(io, home)).filter((c): c is { name: string; file: Nicknames } => typeof c.file !== 'string')
    let next = mergeNicknames([main, ...copies.map(c => c.file)])
    if (answer) next = withName(next, answer.id, answer.name, await io.now())
    const text = serializeNicknames(next)
    if (text !== serializeNicknames(main)) await writeWhole(io, home, nicknamesPath(home), text)
    if (!copies.length) return
    const back = await loadNicknameFile(io, home)
    if (typeof back === 'string' || serializeNicknames(back) !== text) throw new Error('the nicknames file did not read back as written, so the conflict copies were left where they are')
    await io.run(['mkdir', '-p', stateDir(home)])
    const at = await io.now()
    for (const c of copies) {
      const to = `${stateDir(home)}/${c.name}.merged-${at}`
      const mv = await io.run(['mv', '-n', `${home}/.claude/mods/${c.name}`, to])
      if (mv.exitCode !== 0) {
        io.note(`copy-unmoved:${c.name}`, `Account room: ${c.name} is merged into the nicknames, but could not be moved out of the mods folder: ${mv.stderr.trim() || `mv exited ${mv.exitCode}`}`)
        continue
      }
      io.note(`copy-merged:${c.name}`, `Account room: merged the nicknames claude-sync set aside as ${c.name} back into the shared file (a name beats a skip; the later of two names wins). The copy is kept as ${to}.`)
    }
  })

export const writeNickname = async (io: NicknamesIo, home: string, id: string, name: string | null) => {
  const refused = name === null ? undefined : nicknameRefusal(name)
  if (refused) throw new Error(refused.why)
  return updateNicknames(io, home, { id, name })
}

export const settleNicknames = async (io: NicknamesIo, home: string) => {
  if (!(await conflictCopies(io, home)).some(c => typeof c.file !== 'string')) return
  await updateNicknames(io, home).catch(err => io.note('nicknames-settle', `Account room: the nickname conflict copies could not be merged back: ${message(err)}`))
}
