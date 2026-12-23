import type { ModKitGh } from '../.claude-plugin/types/mod-kit/index.d.ts'
import { apiMerges, graphqlCall, graphqlWords, operations } from './mod-kit/apimerge.ts'
import { hasFlag } from './nobuild.ts'

export type GhBan = { refuse: string } | { deletes: { branch: string; repo: string | null | undefined } } | undefined

const TAKES_AWAY = /delet|remov|paus|trash|archiv|destroy|purge/
const READS_FIRST = new Set(['get', 'list', 'search', 'read', 'fetch', 'find', 'lookup', 'query', 'view', 'describe'])
const CHANGES_FIRST = /^(?:create|update|set|rotate|reset|add|put|post|publish|attach|detach|regenerate|revoke|edit|save|delete|remove|upsert)$/
const SECRET_NAME = /secret|credential|password|api_?key|ssh_?key|access_?token|kubeconfig/
const SLACK_QUIET = /draft|canvas|^(?:create_list|update_list|add_list_record|update_list_record|get_file_upload_url)$/
const REACHES = /(?:^|_)(?:send|share|invite|notify|escalate|respond|reply|forward)(?:_|$)|^request_access$|^submit_feedback$/
const REACHES_WHEN_CHANGED = /status_(?:report|update)|team_member|subscriber|incident|campaign/

const toolParts = (tool: string): { server: string; words: string[] } => {
  const rest = tool.slice('mcp__'.length)
  const at = rest.lastIndexOf('__')
  const server = at < 0 ? '' : rest.slice(0, at).toLowerCase()
  const own = at < 0 ? rest : rest.slice(at + 2)
  const words = own.replace(/([a-z])([A-Z])/g, '$1 $2').toLowerCase().split(/[^a-z0-9]+/).filter(Boolean)
  return { server, words: words.length > 1 && server.includes(words[0] as string) ? words.slice(1) : words }
}

const CODE_DELETES = /method\s*:\s*['"`]DELETE['"`]/i
const CODE_WRITES_SECRET = /secrets?\b[\s\S]*method\s*:\s*['"`](?:PUT|POST|PATCH)|method\s*:\s*['"`](?:PUT|POST|PATCH)[\s\S]*\/secrets?\b/i

export const connectorBan = (tool: string, input: Record<string, unknown>): string | undefined => {
  if (!tool.startsWith('mcp__') || tool.startsWith('mcp__claude-in-chrome__')) return undefined
  const { server, words } = toolParts(tool)
  const own = words.join('_')
  const first = words[0] ?? ''
  const people = `use ${tool}, which reaches people`
  const secret = `use ${tool}, which changes a password or a key`
  const gone = `use ${tool}, which deletes or pauses something in an outside service`
  if (READS_FIRST.has(first)) return undefined
  if (typeof input.code === 'string') {
    if (CODE_WRITES_SECRET.test(input.code)) return secret
    if (CODE_DELETES.test(input.code)) return gone
  }
  if (server.includes('slack')) return SLACK_QUIET.test(own) ? undefined : people
  if (first === 'rotate' || (CHANGES_FIRST.test(first) && SECRET_NAME.test(own))) return secret
  if (TAKES_AWAY.test(own) || own === 'reset_branch' || own === 'stop_server') return gone
  if (server.includes('calendar') && !own.startsWith('suggest')) return people
  if (REACHES.test(own) || (CHANGES_FIRST.test(first) && REACHES_WHEN_CHANGED.test(own))) return people
  return undefined
}

const GH_CREDENTIALS = new Set(['secret', 'ssh-key', 'gpg-key'])
const GH_AUTH_CHANGES = new Set(['login', 'logout', 'switch', 'refresh', 'setup-git'])
const GH_TAKES_AWAY = /(?:^|-)(?:delete|archive|disable)(?:-|$)/
const HOLDS_GREEN_CHECKS = /\/(?:rulesets|statuses|check-runs|check-suites)(?:\/|$)|\/branches\/[^/]+\/protection/
const HOLDS_GREEN_CHECKS_MUTATION = /BranchProtection|RepositoryRuleset|CheckRun|CheckSuite/
const ISSUE_PART = /\/issues\/\d+\/(?:labels|assignees|sub_issue|dependencies)(?:\/|$)/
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
  if (HOLDS_GREEN_CHECKS.test(path)) return { refuse: `call the GitHub API to ${method} ${path}, which green checks rest on` }
  const head = HEADS.exec(path)
  if (head && method === 'DELETE') return { deletes: { branch: head[2] as string, repo: a.api.repo } }
  if (/\/git\/refs(?:\/|$)/.test(path) && fields.some(f => /^force=(?:true|1)$/i.test(f))) return { refuse: 'force push' }
  if ((method === 'DELETE' && !ISSUE_PART.test(path)) || /\/disable\/?$/.test(path) || fields.some(f => /^archived=(?:true|1)$/i.test(f)))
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
  if (act === 'comment' && hasFlag(a, '--delete-last')) return { refuse: 'delete a comment' }
  if (sub === 'pr' && act === 'close' && hasFlag(a, '-d', '--delete-branch')) return { refuse: 'delete the branch of a pull request closed without merging' }
  return undefined
}

const SERVICE_CLIS = new Set([
  'wrangler', 'cf', 'supabase', 'vercel', 'netlify', 'fly', 'flyctl', 'heroku', 'firebase', 'railway', 'neonctl', 'terraform', 'pulumi',
  'kubectl', 'helm', 'cdk', 'serverless', 'sls', 'aws', 'gcloud', 'az', 'doctl', 'sf', 'sfdx', 'stripe', 'eas',
])
const NOUN_SECRET = /^(?:secrets?|env|envs|config|tokens?|keys?|ssh-keys?)$/
const VERB_CHANGES = /^(?:put|set|unset|add|update|edit|bulk|import|rotate|create|delete|rm|remove|revoke)$/
const JOINED_SECRET = /^(?:secrets?|env|config|tokens?|keys?):(?:set|unset|import|add|remove|create|rotate)$|^(?:put|create|update|delete|rotate|reset)-.*(?:secret|password|access-key|login-profile)/
const VERB_TAKES_AWAY = /^(?:delete|destroy|remove|rm|pause|purge|archive|uninstall)(?:[-:].+)?$|:(?:delete|destroy|remove|rm)$/
const DEPTH = 5

export const serviceBan = (words: readonly string[]): string | undefined => {
  const cmd = (words[0] ?? '').split('/').pop() ?? ''
  if (!SERVICE_CLIS.has(cmd)) return undefined
  const args = words.slice(1)
  if (args.some(w => w === '--help' || w === '-h' || w === '--local' || w === '--dry-run')) return undefined
  const plain = args.filter(w => !w.startsWith('-')).slice(0, DEPTH)
  const upTo = (i: number) => [cmd, ...plain.slice(0, i + 1)].join(' ')
  const joined = plain.findIndex(w => JOINED_SECRET.test(w))
  if (joined >= 0) return `change a secret with ${upTo(joined)}`
  const noun = plain.findIndex(w => NOUN_SECRET.test(w))
  const change = noun < 0 ? -1 : plain.findIndex((w, i) => i > noun && VERB_CHANGES.test(w))
  if (change >= 0 && cmd !== 'terraform' && cmd !== 'kubectl') return `change a secret with ${upTo(change)}`
  const gone = plain.findIndex(w => VERB_TAKES_AWAY.test(w))
  if (gone >= 0) return `delete with ${upTo(gone)}`
  if (cmd === 'supabase' && plain[0] === 'db' && plain[1] === 'reset' && args.some(w => w === '--linked' || w.startsWith('--db-url'))) return 'delete with supabase db reset, which empties the live database'
  return undefined
}

const MAILERS = new Set(['mail', 'mailx', 'sendmail', 'msmtp', 'mutt'])
const MESSAGE_HOST = /hooks\.slack\.com|slack\.com\/api\/(?:chat|files|conversations)|api\.(?:sendgrid|twilio|postmarkapp|resend|mailgun|telegram)\.|discord(?:app)?\.com\/api\/webhooks/i
const LOCAL_HOSTS = new Set(['localhost', '127.0.0.1', '[::1]'])
const isLocalAddress = (word: string): boolean => {
  try {
    const { hostname } = new URL(word.includes('://') ? word : `http://${word}`)
    return LOCAL_HOSTS.has(hostname) || hostname.endsWith('.localhost') || hostname.endsWith('.test')
  } catch {
    return false
  }
}

const staysHere = (words: readonly string[]): boolean => {
  const full = words.filter(w => w.includes('://'))
  return full.length ? full.every(isLocalAddress) : words.some(isLocalAddress)
}

export const sendBan = (words: readonly string[]): string | undefined => {
  const cmd = (words[0] ?? '').split('/').pop() ?? ''
  if (MAILERS.has(cmd)) return `send a message with ${cmd}`
  if (cmd !== 'curl' && cmd !== 'wget') return undefined
  if (words.some(w => MESSAGE_HOST.test(w))) return `send a message with ${cmd}`
  const deletes = words.some((w, i) => /^(?:-X|--request=|--method=)DELETE$/i.test(w) || (/^(?:-X|--request|--method)$/.test(w) && /^DELETE$/i.test(words[i + 1] ?? '')))
  return deletes && !staysHere(words.slice(1)) ? `delete with ${cmd}` : undefined
}

const RUNS = new RegExp(`^(?:\\S*/)?(?:git|gh|curl|wget|cd|env|sudo|bash|sh|zsh|npx|bunx|${[...SERVICE_CLIS, ...MAILERS].join('|')})\\s`)

export const codeLines = (code: string): string[] =>
  code
    .split(/[\n;()]+/)
    .map(piece => piece.replace(/["'`]\s*,\s*["'`]/g, ' ').replace(/^[\s["'`f]+|[\s\]"'`,]+$/g, '').trim())
    .filter(piece => RUNS.test(piece))
