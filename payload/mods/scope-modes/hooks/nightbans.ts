import type { ModKitGh, ModKitWrites } from '../.claude-plugin/types/mod-kit/index.d.ts'
import { apiMerges, graphqlCall, graphqlWords, namesApiMerge, operations } from './mod-kit/apimerge.ts'
import { flagWords, ghWords, hasFlag, packageName, type Cmd } from './nobuild.ts'
import { asTyped, codeLines } from './inlinecode.ts'
import { asGhApi, isGithubApi, webRequest } from './webrequest.ts'
import { gitGlobals } from './gitplace.ts'

export type GhBan = { refuse: string } | { deletes: { branch: string; repo: string | null | undefined } } | undefined

const DELETES = 'delete|destroy|remove|rm|purge|archive|uninstall'
const PAUSES = 'pause|suspend|disable|deactivate'
const TAKES_AWAY = /delet|remov|paus|trash|archiv|destroy|purge/
const TAKES_AWAY_WORD = new RegExp(`^(?:${DELETES}|${PAUSES}|terminate)$`)
const ON_THIS_MAC = /preview|browser|playwright|computer.use|simulator/
const READS_FIRST = new Set(['get', 'list', 'search', 'read', 'fetch', 'find', 'lookup', 'query', 'view', 'describe'])
const CHANGES_FIRST = /^(?:create|update|set|rotate|reset|add|put|post|publish|attach|detach|regenerate|revoke|edit|save|delete|remove|upsert)$/
const SECRET_NAME = /secret|credential|password|api_?key|ssh_?key|access_?token|kubeconfig/
const SLACK_QUIET = /draft|canvas|^(?:create_list|update_list|add_list_record|update_list_record|get_file_upload_url)$/
const REACHES = /(?:^|_)(?:send|share|invite|notify|escalate|respond|reply|forward)(?:_|$)|^request_access$|^submit_feedback$/
const REACHES_WHEN_CHANGED = /status_(?:report|update)|team_member|subscriber|incident|campaign/

export const toolParts = (tool: string): { server: string; name: string; words: string[] } => {
  const rest = tool.slice('mcp__'.length)
  const at = rest.lastIndexOf('__')
  const server = at < 0 ? '' : rest.slice(0, at).toLowerCase()
  const name = at < 0 ? rest : rest.slice(at + 2)
  const words = name.replace(/([a-z])([A-Z])/g, '$1 $2').toLowerCase().split(/[^a-z0-9]+/).filter(Boolean)
  return { server, name, words: words.length > 1 && server.split(/[^a-z0-9]+/).includes(words[0] as string) ? words.slice(1) : words }
}

const SUPABASE = /supabase/
const ADDS_TO_BILL = new Set(['create_branch', 'create_project', 'restore_project'])
const FUNCTION_DEPLOY = 'deploy_edge_function'

const CODE_DELETES = /method\s*:\s*['"`]DELETE['"`]|\bapi\s*\.\s*delete\s*\(/i
const CODE_WRITES_SECRET =
  /secrets?\b[\s\S]*method\s*:\s*['"`](?:PUT|POST|PATCH)|method\s*:\s*['"`](?:PUT|POST|PATCH)[\s\S]*\/secrets?\b|\bapi\s*\.\s*(?:put|post|patch)\s*\(\s*['"`][^'"`]*\/secrets?\b/i
const PAUSE_KEY = /^(?:is_?)?(?:paused?|suspended?|archived?|disabled?)$/i
const PAUSE_DEPTH = 3

const carriesPause = (value: unknown, depth = 0): boolean => {
  if (value === null || typeof value !== 'object' || depth > PAUSE_DEPTH) return false
  return Object.entries(value).some(([key, held]) => (PAUSE_KEY.test(key) && (held === true || held === 'true')) || carriesPause(held, depth + 1))
}

export const connectorBan = (tool: string, input: Record<string, unknown>): string | undefined => {
  if (!tool.startsWith('mcp__') || tool.startsWith('mcp__claude-in-chrome__')) return undefined
  const { server, words } = toolParts(tool)
  const own = words.join('_')
  const first = words[0] ?? ''
  const people = `use ${tool}, which reaches people`
  const secret = `use ${tool}, which changes a password or a key`
  const gone = `use ${tool}, which deletes or pauses something in an outside service`
  if (READS_FIRST.has(first)) return undefined
  if (SUPABASE.test(server) && ADDS_TO_BILL.has(own)) return `use ${tool}, which makes or wakes a database that can add to the bill`
  if (typeof input.code === 'string') {
    if (CODE_WRITES_SECRET.test(input.code)) return secret
    if (CODE_DELETES.test(input.code)) return gone
  }
  if (server.includes('slack')) return SLACK_QUIET.test(own) ? undefined : people
  if (first === 'rotate' || (CHANGES_FIRST.test(first) && SECRET_NAME.test(own))) return secret
  if (TAKES_AWAY.test(own) || words.some(w => TAKES_AWAY_WORD.test(w)) || (words.includes('stop') && !ON_THIS_MAC.test(server)) || own === 'reset_branch' || (CHANGES_FIRST.test(first) && carriesPause(input))) return gone
  if (server.includes('calendar') && !own.startsWith('suggest')) return people
  if (REACHES.test(own) || (CHANGES_FIRST.test(first) && REACHES_WHEN_CHANGED.test(own))) return people
  return undefined
}

export const connectorDeploy = (tool: string): string | undefined => {
  if (!tool.startsWith('mcp__')) return undefined
  const { server, words } = toolParts(tool)
  return SUPABASE.test(server) && words.join('_') === FUNCTION_DEPLOY ? `deploy an edge function with ${FUNCTION_DEPLOY}` : undefined
}

export const connectorDeployDeny = (what: string, why: string): string =>
  `Blocked overnight: this would ${what}, and ${why}. Leave the function undeployed and write a note for the morning report saying what is waiting and why; carry on with other work.`

const GH_CREDENTIALS = new Set(['secret', 'ssh-key', 'gpg-key'])
const GH_AUTH_CHANGES = new Set(['login', 'logout', 'switch', 'refresh'])
const GH_TAKES_AWAY = /(?:^|-)(?:delete|archive|disable)(?:-|$)/
const HOLDS_GREEN_CHECKS = /\/(?:rulesets|statuses|check-runs|check-suites)(?:\/|$)|\/branches\/[^/]+\/protection/
const HOLDS_GREEN_CHECKS_MUTATION = /BranchProtection|RepositoryRuleset|CheckRun|CheckSuite/
const RERUNS_A_CHECK = /\/check-(?:runs|suites)\/[^/]+\/rerequest\/?$/
const ISSUE_PART = /\/issues\/\d+\/(?:labels|assignees|sub_issue|dependencies)(?:\/|$)/
export const FILE_COMMIT = /(?:^|\/)repos\/[^/]+\/[^/]+\/contents\//
const MUTATION_TAKES_AWAY = /^(?:delete|archive|disable)/
const HEADS = /^\/?repos\/([^/]+\/[^/]+)\/git\/refs\/heads\/(.+?)\/?$/
const API_MERGE = 'merge through the GitHub API, which is not held to green checks (use gh pr merge)'

const graphqlBan = (query: string | null, said: (what: string) => string): string | undefined => {
  if (query === null) return said('call the GitHub API with a GraphQL document that could not be read, which could merge without green checks (write the document in the command)')
  for (const op of operations(query)) {
    if (op.kind !== 'mutation') continue
    if (op.fields.includes('deleteRef')) return said('delete a branch through a call that does not name it (use git push origin --delete)')
    if (op.fields.includes('updateRef') && /\bforce\b/.test(query)) return said('force push')
    const other = op.fields.find(f => MUTATION_TAKES_AWAY.test(f) || HOLDS_GREEN_CHECKS_MUTATION.test(f))
    if (other) return said(`call the GitHub API to run ${other}`)
  }
  return undefined
}

const decoded = (part: string): string | undefined => {
  try {
    return decodeURIComponent(part)
  } catch {
    return undefined
  }
}
const apiBan = (a: ModKitGh): GhBan => {
  if (!a.api) return undefined
  const { method, endpoint, fields, query } = a.api
  const path = (endpoint ?? '').replace(/^https:\/\/api\.github\.com\//, '').replace(/^\/+/, '').replace(/[?#].*$/, '')
  const graphql = graphqlCall(a.api)
  if (apiMerges(a.api).some(m => m.by === 'rest' || m.isRead)) return { refuse: API_MERGE }
  if (graphql) {
    const why = graphqlBan(query, graphqlWords(graphql, endpoint))
    if (why) return { refuse: why }
    if (graphql === 'sure') return undefined
  }
  if (method === 'GET') return undefined
  if (/\/secrets(?:\/|$)|\/keys(?:\/|$)/.test(path)) return { refuse: 'change a secret through the GitHub API' }
  if (HOLDS_GREEN_CHECKS.test(path) && !RERUNS_A_CHECK.test(path)) return { refuse: `call the GitHub API to ${method} ${path}, which green checks rest on` }
  const head = HEADS.exec(path)
  if (head && method === 'DELETE') {
    const branch = decoded(head[2] as string)
    return { deletes: { branch: branch ?? (head[2] as string), repo: branch === undefined ? null : a.api.repo } }
  }
  if (/\/git\/refs(?:\/|$)/.test(path) && fields.some(f => /^force=(?:true|1)$/i.test(f))) return { refuse: 'force push' }
  if ((method === 'DELETE' && !ISSUE_PART.test(path) && !FILE_COMMIT.test(path)) || /\/disable\/?$/.test(path) || fields.some(f => /^archived=(?:true|1)$/i.test(f)))
    return { refuse: `call the GitHub API to ${method} ${path}` }
  return undefined
}

export const ghBan = (a: ModKitGh | undefined): GhBan => {
  if (!a) return undefined
  const { sub, act } = a
  if (sub === 'api') return apiBan(a)
  if (GH_CREDENTIALS.has(sub) && act && act !== 'list') return { refuse: `change a secret with gh ${sub} ${act}` }
  if (sub === 'auth' && GH_AUTH_CHANGES.has(act)) return { refuse: `change a secret with gh auth ${act}` }
  if (GH_TAKES_AWAY.test(act)) return { refuse: `run gh ${sub} ${act}` }
  if (sub === 'pr' && act === 'update-branch' && hasFlag(a, '--rebase')) return { refuse: 'force push the branch of a pull request with gh pr update-branch --rebase' }
  if (sub === 'repo' && act === 'sync' && hasFlag(a, '--force')) return { refuse: 'force push with gh repo sync --force' }
  if (act === 'comment' && hasFlag(a, '--delete-last')) return { refuse: 'delete a comment' }
  if (sub === 'pr' && act === 'close' && hasFlag(a, '-d', '--delete-branch')) return { refuse: 'delete the branch of a pull request closed without merging' }
  return undefined
}

const SERVICE_CLIS = new Set([
  'wrangler', 'cf', 'supabase', 'vercel', 'netlify', 'fly', 'flyctl', 'heroku', 'firebase', 'railway', 'neonctl', 'terraform', 'pulumi',
  'kubectl', 'helm', 'cdk', 'serverless', 'sls', 'aws', 'gcloud', 'az', 'doctl', 'sf', 'sfdx', 'stripe', 'eas',
])
const OWN_SETTINGS = new Set(['gcloud', 'sf', 'sfdx', 'az', 'kubectl'])
const NOUN_SECRET = /^(?:secrets?|env|envs|config|tokens?|keys?|ssh-keys?)$/
const VERB_CHANGES = /^(?:put|set|unset|add|update|edit|bulk|import|rotate|create|delete|rm|remove|revoke)$/
const JOINED_SECRET =
  /^(?:secrets?|env|config|tokens?|keys?):(?:set|unset|import|add|remove|create|rotate)$|:secrets?:(?:set|unset|import|add|remove|create|rotate|destroy|prune)$|^(?:put|create|update|delete|rotate|reset)-.*(?:secret|password|access-key|login-profile)/
const verbOf = (verbs: string): RegExp => new RegExp(`^(?:${verbs})(?:[-:].+)?$|:(?:${verbs})$`)
const VERB_DELETES = verbOf(DELETES)
const VERB_PAUSES = verbOf(PAUSES)
const DEPTH = 5

type Shape = (plain: readonly string[], args: readonly string[]) => string | undefined
const flagIs = (args: readonly string[], flag: string, value: string) => args.some((w, i) => w === `${flag}=${value}` || (w === flag && args[i + 1] === value))
const stopsVirtualMachine =
  (cmd: string): Shape =>
  plain => {
    const at = plain.findIndex(w => w === 'stop' || w === 'deallocate')
    return at < 0 ? undefined : `pause with ${[cmd, ...plain.slice(0, at + 1)].join(' ')}`
  }
const fly: Shape = plain => {
  if (plain[0] === 'scale' && plain[1] === 'count' && plain.slice(2).some(w => /^(?:\w+=)?0$/.test(w))) return 'pause with fly scale count 0'
  return /^(?:machines?|m)$/.test(plain[0] ?? '') && plain[1] === 'stop' ? 'pause with fly machine stop' : undefined
}
const SHAPES: Record<string, Shape> = {
  aws: (plain, args) => {
    const ends = plain.findIndex(w => /^(?:terminate|stop)-./.test(w))
    if (ends >= 0) return `${(plain[ends] as string).startsWith('stop') ? 'pause' : 'delete'} with ${['aws', ...plain.slice(0, ends + 1)].join(' ')}`
    if (plain[0] === 's3' && plain[1] === 'sync' && args.includes('--delete')) return 'delete with aws s3 sync --delete'
    return plain.includes('put-parameter') && args.some(w => /^(?:--type=)?SecureString$/i.test(w)) ? 'change a secret with aws ssm put-parameter' : undefined
  },
  gcloud: stopsVirtualMachine('gcloud'),
  az: stopsVirtualMachine('az'),
  fly,
  flyctl: fly,
  heroku: plain => {
    if (plain.includes('ps:scale') && plain.some(w => /=0$/.test(w))) return 'pause with heroku ps:scale'
    return plain.includes('maintenance:on') ? 'pause with heroku maintenance:on' : undefined
  },
  kubectl: (plain, args) => {
    if (['create', 'edit', 'patch', 'replace'].includes(plain[0] ?? '') && /^secrets?$/.test(plain[1] ?? '')) return `change a secret with kubectl ${plain[0]} secret`
    return plain[0] === 'scale' && flagIs(args, '--replicas', '0') ? 'pause with kubectl scale --replicas=0' : undefined
  },
  terraform: (plain, args) => (plain[0] === 'apply' && args.some(w => /^--?destroy$/.test(w)) ? 'delete with terraform apply -destroy' : undefined),
  pulumi: plain => (plain[0] === 'down' ? 'delete with pulumi down' : undefined),
  railway: plain => (plain[0] === 'down' ? 'delete with railway down' : undefined),
}

const toolOf = packageName

const VALUED_FLAG =
  /^--(?:access-token|account|api-key|app|as|auth|aws-profile|cluster|config|configuration|context|cwd|dns-resolver|endpoint-url|env|env-file|environment|filename|filter|format|impersonate-service-account|kube-context|kubeconfig|name|namespace|org|output|profile|project|project-id|project-name|project-ref|query|region|remote|request-timeout|resource-group|scope|selector|server|service|site|stack|stage|subscription|target-org|token|user|verbosity|workdir|zone)$/
const VALUED_SHORT: Record<string, RegExp> = {
  kubectl: /^-[nslfo]$/,
  helm: /^-n$/,
  fly: /^-[acotrg]$/,
  flyctl: /^-[acotrg]$/,
  az: /^-[ogn]$/,
  heroku: /^-[ar]$/,
  wrangler: /^-[ce]$/,
  cf: /^-[ce]$/,
  vercel: /^-[St]$/,
  netlify: /^-[sf]$/,
  doctl: /^-[tco]$/,
  sf: /^-o$/,
  sfdx: /^-o$/,
  firebase: /^-P$/,
  pulumi: /^-[sC]$/,
  cdk: /^-[ac]$/,
  serverless: /^-[sr]$/,
  sls: /^-[sr]$/,
  railway: /^-[sep]$/,
  supabase: /^-o$/,
}
const wordsPastFlags = (args: readonly string[], takesValue: (flag: string) => boolean): string[] =>
  args.filter((w, i) => !w.startsWith('-') && !takesValue(args[i - 1] ?? ''))
const subcommandWords = (cmd: string, args: readonly string[]): string[] =>
  wordsPastFlags(args, flag => VALUED_FLAG.test(flag) || VALUED_SHORT[cmd]?.test(flag) === true)

const LINKED_OFF = /^(?:0|f|false)$/i
const linkedOn = (w: string): boolean => w === '--linked' || (w.startsWith('--linked=') && !LINKED_OFF.test(w.slice('--linked='.length)))

type Reading = { seen: readonly string[]; skips: boolean }
const ALWAYS_TAKES_NEXT = '--workdir'
const readEitherWay = (args: readonly string[], paths: readonly (readonly string[])[]): string | undefined => {
  let readings: Reading[] = [{ seen: [], skips: false }]
  for (const w of args) {
    const next = new Map<string, Reading>()
    const keep = (seen: readonly string[], skips: boolean) => next.set(`${skips} ${seen.join(' ')}`, { seen, skips })
    for (const { seen, skips } of readings) {
      if (skips) keep(seen, false)
      else if (w.startsWith('-') && w !== '-') {
        if (w !== ALWAYS_TAKES_NEXT) keep(seen, false)
        if (w !== '--' && !w.includes('=')) keep(seen, true)
      } else {
        const now = [...seen, w]
        const open = paths.filter(path => now.every((word, i) => path[i] === word))
        if (open.some(path => path.length === now.length)) return now.join(' ')
        if (open.length) keep(now, false)
      }
    }
    readings = [...next.values()]
  }
  return undefined
}
const TYPED_ADDS_TO_BILL = [['bootstrap'], ['projects', 'create'], ['branches', 'create'], ['branches', 'unpause']]
const DB_RESET = [['db', 'reset']]

export const serviceBan = (words: readonly string[]): string | undefined => {
  const cmd = toolOf(words[0])
  if (!SERVICE_CLIS.has(cmd)) return undefined
  const args = words.slice(1)
  const flags = flagWords(args)
  if (flags.some(w => w === '--help' || w === '-h')) return undefined
  const paid = cmd === 'supabase' ? readEitherWay(args, TYPED_ADDS_TO_BILL) : undefined
  if (paid) return `make or wake a database with supabase ${paid}, which can add to the bill`
  if (flags.some(w => w === '--local' || w === '--dry-run')) return undefined
  const plain = subcommandWords(cmd, args).slice(0, DEPTH)
  if (OWN_SETTINGS.has(cmd) && /^config(?::|$)/.test(plain[0] ?? '')) return undefined
  const upTo = (i: number) => [cmd, ...plain.slice(0, i + 1)].join(' ')
  const joined = plain.findIndex(w => JOINED_SECRET.test(w))
  if (joined >= 0) return `change a secret with ${upTo(joined)}`
  const noun = plain.findIndex((w, i) => NOUN_SECRET.test(w) && plain[i - 1] !== 'kv')
  const change = noun < 0 ? -1 : plain.findIndex((w, i) => i > noun && VERB_CHANGES.test(w))
  if (change >= 0 && cmd !== 'terraform' && cmd !== 'kubectl') return `change a secret with ${upTo(change)}`
  const shaped = SHAPES[cmd]?.(plain, args)
  if (shaped) return shaped
  const gone = plain.findIndex(w => VERB_DELETES.test(w))
  if (gone >= 0) return `delete with ${upTo(gone)}`
  const paused = plain.findIndex(w => VERB_PAUSES.test(w))
  if (paused >= 0) return `pause with ${upTo(paused)}`
  const resets = (plain[0] === 'db' && plain[1] === 'reset') || readEitherWay(args, DB_RESET) !== undefined
  if (cmd === 'supabase' && resets && flags.some(w => linkedOn(w) || w.startsWith('--db-url'))) return 'delete with supabase db reset, which empties the live database'
  return undefined
}

const REDIRECT = /^(?:\d*|&)(?:>&|>>?\|?|<{1,3})(.*)$/
export const withoutRedirects = (args: readonly string[]): string[] => {
  const out: string[] = []
  for (let i = 0; i < args.length; i++) {
    const redirect = REDIRECT.exec(args[i] as string)
    if (!redirect) out.push(args[i] as string)
    else if (!redirect[1]) i++
  }
  return out
}

const MAILERS = new Set(['mail', 'mailx', 'sendmail', 'msmtp', 'mutt'])
const ALWAYS_A_MESSAGE =
  /hooks\.slack\.com|discord(?:app)?\.com\/api\/webhooks|slack\.com\/api\/(?:chat|files|conversations)\.(?!(?:history|list|info|members|replies|getPermalink|scheduledMessages\.list)\b)|api\.telegram\.org\/\S*\/(?:send|forward|copy)\w+/i
const MESSAGE_WHEN_WRITTEN = /api\.(?:sendgrid|twilio|postmarkapp|resend|mailgun|telegram)\./i
const WEBHOOK_NAMED = /^\$\{?\w*webhook\w*\}?/i
const PAUSE_ADDRESS = /\/pause(?:[/?#]|$)/i
const DATABASE_ROWS = /\.supabase\.(?:co|in)\/rest\/v1\//i
const LOCAL_HOSTS = new Set(['localhost', '127.0.0.1', '0.0.0.0', '[::1]'])
const isLocalAddress = (word: string): boolean => {
  try {
    const { hostname } = new URL(word.includes('://') ? word : `http://${word}`)
    return LOCAL_HOSTS.has(hostname) || hostname.endsWith('.localhost') || hostname.endsWith('.test')
  } catch {
    return false
  }
}

const staysHere = (addresses: readonly string[]): boolean => {
  const full = addresses.filter(w => w.includes('://'))
  return full.length ? full.every(isLocalAddress) : addresses.some(isLocalAddress)
}

export const sendBan = (words: readonly string[]): string | undefined => {
  const cmd = (words[0] ?? '').split('/').pop() ?? ''
  if (MAILERS.has(cmd)) return `send a message with ${cmd}`
  const args = withoutRedirects(words.slice(1))
  const request = webRequest([cmd, ...args])
  if (!request) return undefined
  const { method, writes, addresses } = request
  const toWebhook = addresses.some(w => WEBHOOK_NAMED.test(w))
  if (args.some(w => ALWAYS_A_MESSAGE.test(w)) || (writes && (toWebhook || args.some(w => MESSAGE_WHEN_WRITTEN.test(w))))) return `send a message with ${cmd}`
  if (staysHere(addresses) || (addresses.length > 0 && addresses.every(isGithubApi))) return undefined
  if (writes && namesApiMerge(args.join(' '))) return API_MERGE
  if (method === 'DELETE') return args.some(w => DATABASE_ROWS.test(w)) ? undefined : `delete with ${cmd}`
  return writes && args.some(w => PAUSE_ADDRESS.test(w)) ? `pause with ${cmd}` : undefined
}

const SCRIPTS = new Set(['claude-sync'])
const GH_THROUGH_ALLOWANCE = 'gha_gh'
const TOOLS: ReadonlySet<string> = new Set(['gh', 'git', 'curl', 'wget', ...SCRIPTS, ...SERVICE_CLIS])
const SHELLS = new Set(['sh', 'bash', 'zsh', 'dash', 'ksh'])
const RUNS_NONE_OF_ITS_WORDS = new Set([
  'echo', 'printf', 'print', 'grep', 'egrep', 'fgrep', 'rg', 'ag', 'ack', 'sed', 'awk', 'gawk', 'cat', 'bat', 'less', 'more', 'head', 'tail', 'man', 'tldr',
  'which', 'whereis', 'whence', 'where', 'type', 'hash', 'for', 'select', 'case', 'function', 'alias', 'export', 'declare', 'typeset', 'local', 'readonly', 'unset',
  'test', '[', '[[', 'ls', 'cd', 'pushd', 'rm', 'cp', 'mv', 'mkdir', 'touch', 'ln', 'chmod', 'chown', 'stat', 'wc', 'diff', 'open',
  'kill', 'pkill', 'pgrep', 'killall', 'curl', 'wget', 'find', 'locate', 'jq', 'yq', 'sort', 'uniq', 'cut', 'tr', 'file', 'du', 'tree',
  'code', 'vim', 'vi', 'nano', 'tar', 'zip', 'unzip', 'rsync', 'scp',
])
const PACKAGE_MANAGERS = new Set(['npm', 'pnpm', 'yarn', 'bun', 'npx', 'bunx', 'mise', 'asdf', 'volta', 'brew', 'apt', 'apt-get', 'pip', 'pip3', 'pipx', 'uv', 'uvx', 'cargo', 'gem', 'go', 'nix'])
const RUNS_THE_NEXT_WORD = new Set(['exec', 'dlx', 'x', 'run'])
const MANAGER_VALUED_FLAG = /^(?:--(?:filter|dir|prefix|cwd|package|with|python|workspace)|-[FCpw])$/
const RUNS_ON_ANOTHER_MACHINE = new Set(['ssh', 'mosh', 'docker', 'podman', 'docker-compose'])
const INTERPRETERS = new Set(['python', 'python3', 'node', 'deno', 'tsx', 'ts-node', 'ruby', 'perl', 'php', ...SHELLS])
const BIN_PATH = /(?:^|\/)\.?bin\/[^/]+$/
const INLINE_CODE_FLAG = /^-\w*[ce]$/
const SHELL_SCRIPT = /[^/]\.sh$/
const NESTING = 3
export const RUNS_ANOTHER = ['rtk', 'timeout', 'nohup', 'nice', 'time', 'command', 'builtin', 'exec', 'eval', 'noglob', 'nocorrect', 'chronic', 'unbuffer', 'stdbuf', 'caffeinate', 'script', 'xargs', 'find', 'op', 'mise', 'doppler', 'bun', 'uv', 'python3?', 'node']

const RUNS = new RegExp(`^(?:\\S*/)?(?:git|gh|${GH_THROUGH_ALLOWANCE}|curl|wget|cd|env|sudo|${RUNS_ANOTHER.join('|')}|bash|sh|zsh|npx|bunx|pnpm|yarn|npm|claude-sync|[^\\s/]+\\.sh|${[...SERVICE_CLIS, ...MAILERS].join('|')})\\s`)

const settingAsTyped = (setting: string): string => {
  const at = setting.indexOf('=')
  return `${setting.slice(0, at + 1)}${asTyped(setting.slice(at + 1))}`
}

const namesATool = (word: string): boolean => {
  const tool = toolOf(word)
  return tool === GH_THROUGH_ALLOWANCE || SHELL_SCRIPT.test(word) || (TOOLS.has(tool) && (!word.includes('/') || SCRIPTS.has(tool) || BIN_PATH.test(word)))
}
const startsACommand = (words: readonly string[], i: number): boolean =>
  namesATool(words[i] as string) || (INTERPRETERS.has(toolOf(words[i])) && INLINE_CODE_FLAG.test(words[i + 1] ?? ''))

const wrappedCommand = (c: Cmd): string | undefined => {
  const program = toolOf(c.words[0])
  const typed = (words: readonly string[]) => [...(c.env ?? []).map(settingAsTyped), ...words.map(asTyped)].join(' ')
  if (program === GH_THROUGH_ALLOWANCE) return typed(['gh', ...c.words.slice(1)])
  if (program === 'eval') return c.words.slice(1).join(' ') || undefined
  const ghBehindFetchers = program === 'gh' ? undefined : ghWords(c.words)
  if (ghBehindFetchers) return typed(ghBehindFetchers)
  if (TOOLS.has(program) || RUNS_NONE_OF_ITS_WORDS.has(program) || RUNS_ON_ANOTHER_MACHINE.has(program) || INTERPRETERS.has(program)) return undefined
  const from = c.words.findIndex((_, i) => i > 0 && startsACommand(c.words, i))
  if (from <= 0) return undefined
  if (PACKAGE_MANAGERS.has(program)) {
    const before = c.words.slice(1, from)
    const plain = wordsPastFlags(before, flag => MANAGER_VALUED_FLAG.test(flag))
    const verb = (plain[0] === 'workspace' ? plain.slice(2) : plain).pop()
    if (!before.includes('--') && verb !== undefined && !RUNS_THE_NEXT_WORD.has(verb)) return undefined
  }
  return typed(c.words.slice(from))
}

const PYTHON = /^python[\d.]*$/
const takesText = (program: string): boolean => ['gh', GH_THROUGH_ALLOWANCE, 'git', 'curl', 'wget', ...SERVICE_CLIS, ...MAILERS].includes(toolOf(program))
export const OPENS: Cmd = { words: ['('] }
export const CLOSES: Cmd = { words: [')'] }

const GIT_RUNS_SETTING = /^(?:alias\..+|pager\..+|core\.(?:pager|editor|sshcommand|fsmonitor|askpass|gitproxy)|sequence\.editor|diff\.external|.+\.(?:textconv|cmd|command|driver|program|helper|clean|smudge|process|uploadpack|receivepack))$/
const GIT_RUNS_VARIABLE = /^GIT_(?:EDITOR|SEQUENCE_EDITOR|PAGER|SSH_COMMAND|SSH|EXTERNAL_DIFF|ASKPASS|PROXY_COMMAND|CONFIG_VALUE_\d+)=/
const GIT_ALSO_RUNS_VARIABLE = /^(?:EDITOR|VISUAL|PAGER)=/
const GIT_RUNS_OPTION = /^--(?:exec|upload-pack|receive-pack|extcmd|[a-z]+(?:-[a-z]+)*-filter)$/
const GIT_RUNS_SHORT_CLUSTER = /^-[A-Za-wyz]*x(.*)$/
const GIT_RUNS_SHORT: ReadonlySet<string> = new Set(['rebase', 'difftool'])
const SETS_VARIABLES: ReadonlySet<string> = new Set(['export', 'declare', 'typeset', 'local', 'readonly'])

const handedToGit = (c: Cmd): string[] => {
  const out: string[] = []
  const sets = SETS_VARIABLES.has(toolOf(c.words[0]))
  const settings = [...(c.env ?? []), ...(sets ? c.words.slice(1) : [])]
  for (const s of settings) if (GIT_RUNS_VARIABLE.test(s) || ((sets || c.git) && GIT_ALSO_RUNS_VARIABLE.test(s))) out.push(s.slice(s.indexOf('=') + 1).replace(/^!/, ''))
  const g = c.git
  if (!g) return out.filter(text => text.trim() !== '')
  const globals = gitGlobals(c.words, g)
  globals.forEach((w, i) => {
    const at = w.indexOf('=')
    if (globals[i - 1] !== '-c' || at < 0) return
    const key = w.slice(0, at).toLowerCase()
    const value = w.slice(at + 1)
    if (GIT_RUNS_SETTING.test(key)) out.push(value.startsWith('!') ? value.slice(1) : key.startsWith('alias.') ? `git ${value}` : value)
  })
  const args = withoutRedirects(g.args)
  args.forEach((a, i) => {
    const at = a.indexOf('=')
    const flag = at < 0 ? a : a.slice(0, at)
    const cluster = GIT_RUNS_SHORT.has(g.sub ?? '') ? GIT_RUNS_SHORT_CLUSTER.exec(a) : null
    if (cluster) out.push(cluster[1] || (args[i + 1] ?? ''))
    else if (GIT_RUNS_OPTION.test(flag) || (flag === '--setup' && g.sub === 'filter-branch')) out.push((at < 0 ? args[i + 1] : a.slice(at + 1)) ?? '')
  })
  const pastFlags = (words: readonly string[]) => words.slice(Math.max(0, words.findIndex((w, i) => !w.startsWith('-') && words[i - 1] !== '--config')))
  const typed = (words: readonly string[]) => (words.length === 1 ? (words[0] as string) : words.map(asTyped).join(' '))
  if (g.sub === 'bisect' && args[0] === 'run') out.push(typed(args.slice(1)))
  if (g.sub === 'submodule' && args.includes('foreach')) out.push(typed(pastFlags(args.slice(args.indexOf('foreach') + 1))))
  if (g.sub === 'for-each-repo') out.push(typed(['git', ...(args.includes('--') ? args.slice(args.indexOf('--') + 1) : pastFlags(args))]))
  return out.filter(text => text.trim() !== '')
}

const SCRIPT_NAME = /\.sh$/i
const settingValue = (word: string): string => (/^[\w-]+=/.test(word) ? word.slice(word.indexOf('=') + 1) : word)
const fileName = (word: string): string => (settingValue(word).replace(/\/+$/, '').split('/').pop() ?? '').toLowerCase()

type HelperCopies = { helper: string; scripts: ReadonlySet<string> }
type CallWrites = Pick<ModKitWrites, 'files' | 'runs'>

const flatPath = (path: string): string => path.replace(/\/+$/, '').toLowerCase()
const GROUP_ENDS: ReadonlySet<string> = new Set([')', '}', 'done', 'fi', 'esac'])
const FILLED_IN = /[$`]|[<>]\(/
const spelledInFull = (words: readonly string[], written: string): boolean => {
  const first = words[0] ?? ''
  return first !== '' && !GROUP_ENDS.has(first) && !REDIRECT.test(first) && !words.some(w => w !== written && FILLED_IN.test(w))
}

const helperCopies = async (commands: readonly Cmd[], read: (text: string) => Promise<readonly Cmd[]>, writes: CallWrites): Promise<HelperCopies | undefined> => {
  const runsHelper = async (word: string): Promise<boolean> => SCRIPT_NAME.test(word) && (await read(asTyped(word))).some(x => x.mergeHelper && !x.mergeHelper.unreadable)
  const firstHelper = async (words: readonly string[]): Promise<string | undefined> => {
    for (const w of words) if (await runsHelper(settingValue(w))) return settingValue(w)
    return undefined
  }
  let readSomewhere: Promise<string | undefined> | undefined
  const readAnywhere = (): Promise<string | undefined> =>
    (readSomewhere ??= (async () => {
      for (const c of commands) {
        const read = c.mergeHelper ? undefined : await firstHelper(c.words)
        if (read !== undefined) return read
      }
      return undefined
    })())
  const readByWriterOf = async (word: string): Promise<string | undefined> => {
    let located = false
    for (const [at, c] of commands.entries()) {
      if (!c.words.some(w => w === word || settingValue(w) === word)) continue
      located = true
      const fed: (readonly string[])[] = []
      for (let k = at; k >= 0 && commands[k]?.pipedFrom; k--) fed.push(commands[k]?.pipedFrom ?? [])
      const filledIn = (c.heredocs ?? []).some(h => !h.quoted && FILLED_IN.test(h.body))
      if (filledIn || [c.words, ...fed].some(words => !spelledInFull(words, word))) return readAnywhere()
      for (const words of [c.words, ...fed]) {
        const read = await firstHelper(words)
        if (read !== undefined) return read
      }
    }
    return located ? undefined : readAnywhere()
  }
  let helper: string | undefined
  const copies = new Set<string>()
  for (const f of writes.files) {
    const from = f.sources === undefined ? await readByWriterOf(f.word) : await firstHelper(f.sources)
    if (from === undefined) continue
    helper ??= from
    copies.add(flatPath(f.path ?? f.word))
  }
  if (helper === undefined || !copies.size) return undefined
  const names = new Set([...copies].map(fileName))
  const ran = (writes.runs ?? []).filter(r => (r.path !== undefined ? copies.has(flatPath(r.path)) : names.has(fileName(r.script))))
  return ran.length ? { helper, scripts: new Set(ran.map(r => r.script)) } : undefined
}

export const expandCommands = async (commands: readonly Cmd[], read: (text: string) => Promise<readonly Cmd[]>, writes?: CallWrites, depth = 0, known?: HelperCopies): Promise<Cmd[]> => {
  const copies = known ?? (writes ? await helperCopies(commands, read, writes) : undefined)
  const out: Cmd[] = []
  for (const c of commands) {
    out.push(c)
    const at = copies && !c.mergeHelper ? c.words.findIndex(w => copies.scripts.has(w)) : -1
    if (copies && at >= 0) {
      const asHelper = (await read(c.words.map((w, i) => asTyped(i === at ? copies.helper : w)).join(' '))).filter(x => x.mergeHelper)
      if (asHelper.length) out.push(OPENS, ...asHelper, CLOSES)
    }
    const request = webRequest(withoutRedirects(c.words))
    const github = request && asGhApi(request)
    if (github !== undefined) out.push(OPENS, ...(await read(github)), CLOSES)
    if (depth >= NESTING) continue
    const texts = c.program && 'text' in c.program && c.verdict?.does === 'run a process' ? codeLines(c.program.text, RUNS, takesText, c.words.some(w => PYTHON.test(toolOf(w)))) : []
    const wrapped = wrappedCommand(c)
    if (wrapped !== undefined) texts.push(wrapped)
    texts.push(...handedToGit(c))
    const inside: Cmd[] = []
    for (const text of texts) inside.push(...(await expandCommands(await read(text), read, writes, depth + 1, copies)))
    if (inside.length) out.push(OPENS, ...inside, CLOSES)
  }
  return out
}
