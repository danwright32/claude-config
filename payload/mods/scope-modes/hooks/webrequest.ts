import { asTyped } from './inlinecode.ts'

export type WebRequest = { cmd: string; method: string; writes: boolean; addresses: string[]; body: string | undefined; unreadBody: boolean }

const VALUED_LONG: ReadonlySet<string> = new Set([
  '--data', '--data-ascii', '--data-binary', '--data-raw', '--data-urlencode', '--json', '--form', '--form-string', '--upload-file',
  '--post-data', '--post-file', '--body-data', '--body-file', '--request', '--method', '--url', '--header', '--user', '--output',
  '--output-document', '--user-agent', '--referer', '--cookie', '--cookie-jar', '--write-out', '--max-time', '--connect-timeout',
  '--timeout', '--tries', '--retry', '--retry-delay', '--retry-max-time', '--proxy', '--cacert', '--capath', '--cert', '--key', '--config',
  '--resolve', '--connect-to', '--interface', '--range', '--limit-rate', '--oauth2-bearer', '--aws-sigv4', '--unix-socket', '--password',
  '--input-file', '--directory-prefix',
])
const VALUED_SHORT: Record<string, string> = { curl: 'dHuoFAebcwXTmKxCDEtrYyzQPU', wget: 'oaeBtOTwQPUDARIXil' }
const BODY_TEXT: Record<string, RegExp> = { curl: /^(?:-d|--data(?:-\w+)?|--json)$/, wget: /^--(?:post-data|body-data)$/ }
const BODY_UNREAD: Record<string, RegExp> = { curl: /^(?:-[FT]|--form(?:-string)?|--upload-file)$/, wget: /^--(?:post-file|body-file)$/ }

type Flag = { name: string; value?: string }
const readArgs = (cmd: string, args: readonly string[]): { flags: Flag[]; addresses: string[] } => {
  const flags: Flag[] = []
  const addresses: string[] = []
  for (let i = 0; i < args.length; i++) {
    const word = args[i] as string
    if (word.startsWith('--')) {
      const at = word.indexOf('=')
      const name = at < 0 ? word : word.slice(0, at)
      if (VALUED_LONG.has(name)) flags.push({ name, value: at < 0 ? (args[++i] ?? '') : word.slice(at + 1) })
      else flags.push({ name })
    } else if (word.startsWith('-')) {
      for (let j = 1; j < word.length; j++) {
        const letter = word[j] as string
        if (!VALUED_SHORT[cmd]?.includes(letter)) {
          flags.push({ name: `-${letter}` })
          continue
        }
        const rest = word.slice(j + 1)
        flags.push({ name: `-${letter}`, value: rest ? rest.replace(/^=/, '') : (args[++i] ?? '') })
        break
      }
    } else addresses.push(word)
  }
  addresses.push(...flags.flatMap(f => (f.name === '--url' && f.value ? [f.value] : [])))
  return { flags, addresses }
}

export const webRequest = (words: readonly string[]): WebRequest | undefined => {
  const cmd = (words[0] ?? '').split('/').pop() ?? ''
  if (cmd !== 'curl' && cmd !== 'wget') return undefined
  const { flags, addresses } = readArgs(cmd, words.slice(1))
  const has = (...names: string[]) => flags.some(f => names.includes(f.name))
  const texts = flags.filter(f => BODY_TEXT[cmd]?.test(f.name)).map(f => f.value ?? '')
  const uploads = cmd === 'curl' && has('-T', '--upload-file')
  const sendsFile = flags.some(f => BODY_UNREAD[cmd]?.test(f.name)) || texts.some(t => t.startsWith('@'))
  const named = flags.filter(f => f.name === '--request' || f.name === '--method' || (cmd === 'curl' && f.name === '-X')).pop()?.value
  const inferred = cmd === 'curl' && has('-I', '--head') ? 'HEAD' : has('--get') || (cmd === 'curl' && has('-G')) ? 'GET' : uploads ? 'PUT' : sendsFile || texts.length ? 'POST' : 'GET'
  const method = (named || inferred).toUpperCase()
  return { cmd, method, writes: method !== 'GET' && method !== 'HEAD', addresses, body: sendsFile || !texts.length ? undefined : texts.join('&'), unreadBody: sendsFile }
}

const GITHUB_API = /^(?:https?:\/\/)?(?:[^@/\s]*@)?api\.github\.com(?::\d+)?\/+(?=[^/])/i
export const isGithubApi = (address: string): boolean => GITHUB_API.test(address)

const fieldsOf = (r: WebRequest): string[] => {
  if (r.unreadBody) return ['--input', '-']
  if (r.body === undefined) return []
  let sent: unknown
  try {
    sent = JSON.parse(r.body)
  } catch {
    return ['--input', '-']
  }
  if (sent === null || typeof sent !== 'object' || Array.isArray(sent)) return ['--input', '-']
  return Object.entries(sent).flatMap(([key, value]) => ['-f', `${key}=${typeof value === 'string' ? value : JSON.stringify(value)}`])
}

const ghApiText = (r: WebRequest, address: string): string =>
  ['gh', 'api', '-X', r.method, address.replace(GITHUB_API, ''), ...fieldsOf(r)].map(asTyped).join(' ')

export const asGhApi = (r: WebRequest): string | undefined => {
  if (!r.writes) return undefined
  const calls = r.addresses.filter(isGithubApi).map(address => ghApiText(r, address))
  return calls.length ? calls.join('\n') : undefined
}
