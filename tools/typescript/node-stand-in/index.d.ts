interface ImportMeta {
  url: string
}

declare namespace NodeJS {
  interface ProcessEnv {
    [name: string]: string | undefined
  }
  interface ErrnoException extends Error {
    errno?: number
    code?: string
    path?: string
    syscall?: string
  }
}

declare var process: {
  argv: string[]
  env: NodeJS.ProcessEnv
  pid: number
  exitCode: number | string | null | undefined
  exit(code?: number | string | null): never
  stdout: { write(text: string | Uint8Array): boolean }
  stderr: { write(text: string | Uint8Array): boolean }
}

declare var console: {
  log(...data: unknown[]): void
  error(...data: unknown[]): void
}

declare class URL {
  constructor(url: string | URL, base?: string | URL)
  href: string
  pathname: string
}

type BufferEncoding = 'utf8' | 'utf-8' | 'ascii' | 'base64' | 'base64url' | 'hex' | 'latin1' | 'binary' | 'ucs2' | 'ucs-2' | 'utf16le' | 'utf-16le'

interface Buffer extends Uint8Array {
  toString(encoding?: BufferEncoding, start?: number, end?: number): string
  subarray(start?: number, end?: number): Buffer
}

declare var Buffer: {
  alloc(size: number): Buffer
  from(text: string, encoding?: BufferEncoding): Buffer
  from(bytes: Uint8Array | readonly number[]): Buffer
  byteLength(text: string | Uint8Array, encoding?: BufferEncoding): number
}

declare module 'node:fs' {
  type PathLike = string | URL | Uint8Array
  type Flag = string | number
  interface Stats {
    size: number
    mtimeMs: number
    mtime: Date
    isDirectory(): boolean
    isFile(): boolean
    isSymbolicLink(): boolean
  }
  export function existsSync(path: PathLike): boolean
  export function readFileSync(path: PathLike | number, options?: { encoding?: null; flag?: string } | null): Buffer
  export function readFileSync(path: PathLike | number, options: BufferEncoding | { encoding: BufferEncoding; flag?: string }): string
  export function writeFileSync(path: PathLike | number, data: string | Uint8Array, options?: BufferEncoding | { encoding?: BufferEncoding; mode?: Flag; flag?: string }): void
  export function mkdirSync(path: PathLike, options: { recursive: true; mode?: Flag }): string | undefined
  export function mkdirSync(path: PathLike, options?: { recursive?: false; mode?: Flag }): void
  export function readdirSync(path: PathLike, options?: { encoding?: BufferEncoding | null; recursive?: boolean; withFileTypes?: false }): string[]
  export function lstatSync(path: PathLike, options?: { throwIfNoEntry?: true }): Stats
  export function realpathSync(path: PathLike): string
  export function statSync(path: PathLike, options?: { throwIfNoEntry?: true }): Stats
  export function statSync(path: PathLike, options: { throwIfNoEntry: false }): Stats | undefined
  export function renameSync(from: PathLike, to: PathLike): void
  export function rmSync(path: PathLike, options?: { recursive?: boolean; force?: boolean }): void
  export function openSync(path: PathLike, flags: Flag, mode?: Flag): number
  export function readSync(fd: number, buffer: Uint8Array, offset: number, length: number, position: number | null): number
  export function closeSync(fd: number): void
}

declare module 'node:path' {
  export function basename(path: string, suffix?: string): string
  export function dirname(path: string): string
  export function join(...parts: string[]): string
  export function normalize(path: string): string
  export function relative(from: string, to: string): string
  export function resolve(...parts: string[]): string
}

declare module 'node:os' {
  export function homedir(): string
  export function tmpdir(): string
}

declare module 'node:url' {
  export function fileURLToPath(url: string | URL): string
  export function pathToFileURL(path: string): URL
}

declare module 'node:string_decoder' {
  export class StringDecoder {
    constructor(encoding?: BufferEncoding)
    write(bytes: Uint8Array): string
    end(bytes?: Uint8Array): string
  }
}

declare module 'node:child_process' {
  interface RunOptions {
    cwd?: string
    env?: NodeJS.ProcessEnv
    input?: string | Uint8Array
    maxBuffer?: number
    stdio?: 'pipe' | 'ignore' | 'inherit' | readonly ('pipe' | 'ignore' | 'inherit' | number | null)[]
    timeout?: number
  }
  interface Ran<Text> {
    pid: number
    stdout: Text
    stderr: Text
    status: number | null
    signal: string | null
    error?: Error
  }
  export function execFileSync(file: string, args: readonly string[], options: RunOptions & { encoding: BufferEncoding }): string
  export function execFileSync(file: string, args?: readonly string[], options?: RunOptions): Buffer
  export function spawnSync(command: string, args: readonly string[], options: RunOptions & { encoding: BufferEncoding }): Ran<string>
  export function spawnSync(command: string, args?: readonly string[], options?: RunOptions): Ran<Buffer>
}
