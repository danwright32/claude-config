// The one reading of what a `gh api` call sends that a guard judges as a merge: a GraphQL document's
// operations, whether the address a call is sent to is GitHub's GraphQL address, and the merges a
// call sends by either route. It reads the `api` part mod-kit's gh reader gives for a call
// ($.modkit.gh), and asks nothing of the engine, so a mod keeps a byte for byte copy of this file
// at hooks/mod-kit/apimerge.ts and reads with that copy.

/** The part of a `gh api` call this reads, as mod-kit's gh reader gives it. */
export type ApiCall = { method: string; endpoint: string | undefined; fields: readonly string[]; input: boolean; query: string | null }

// Every operation and fragment a GraphQL document defines, each with its top level fields (in a
// mutation, the changes it makes) and whether it spreads a fragment there, whose fields this guard
// cannot see. Every one is judged, never only the first (lessons review of #714): a query first
// and a mutation after it is run by naming the mutation in operationName. Strings and comments are
// skipped, so a brace inside an argument's text is not read as structure.
export type Operation = { kind: string; fields: string[]; spreads: boolean }
export const operations = (doc: string): Operation[] => {
  const out: Operation[] = []
  let depth = 0
  let parens = 0
  let pending: string | undefined
  let op: Operation | undefined
  const ident = (i: number) => (/^[A-Za-z_][A-Za-z0-9_]*/.exec(doc.slice(i)) as RegExpExecArray)[0]
  for (let i = 0; i < doc.length; i++) {
    const c = doc[i] as string
    if (c === '"') {
      for (i++; i < doc.length && doc[i] !== '"'; i++) if (doc[i] === '\\') i++
    } else if (c === '#') {
      while (i < doc.length && doc[i] !== '\n') i++
    } else if (c === '{') {
      // A document's shorthand `{ ... }` is a query.
      if (depth === 0) out.push((op = { kind: pending ?? 'query', fields: [], spreads: false }))
      pending = undefined
      depth++
    } else if (c === '}') depth--
    else if (c === '(') parens++
    else if (c === ')') parens--
    else if (c === '.' && doc.startsWith('...', i)) {
      if (depth === 1 && op) op.spreads = true
      i += 2
      // The fragment's name, or `on Type`, belongs to the spread, never a field.
      const after = /^\s*(?:on\s+)?[A-Za-z_][A-Za-z0-9_]*/.exec(doc.slice(i + 1))
      if (after) i += after[0].length
    } else if (c === '@' && /[A-Za-z_]/.test(doc[i + 1] ?? '')) {
      i += ident(i + 1).length
    } else if (/[A-Za-z_]/.test(c)) {
      const word = ident(i)
      i += word.length - 1
      if (depth === 0 && parens === 0 && ['query', 'mutation', 'subscription', 'fragment'].includes(word)) pending = word
      // An alias (`a: createIssue`) names the field after it.
      else if (depth === 1 && parens === 0 && op && !/^\s*:/.test(doc.slice(i + 1))) op.fields.push(word)
    }
  }
  return out
}

// ---- where gh sends a gh api call --------------------------------------------------------------
// gh sends a call wherever its address leads, so whether a call is GraphQL is read from the address
// gh requests, never from one spelling of it (#4649). gh puts an address with no :// after
// https://api.github.com/, less one leading slash, requests one holding :// as written with its
// scheme in lower case, sends a backslash as its escape, and fills {owner}, {repo}, {branch} and
// their :name forms in from the checkout first. The spellings this reading is held to are listed
// in scope-modes' tests/graphql-address-cases.ts.
const GITHUB_GRAPHQL = { scheme: 'https', authority: 'api.github.com', word: 'graphql' }
const FILLED = /:(?:owner|repo|branch)\b|\{(?:owner|repo|branch)\}/g
// Stand ins for a placeholder in a path: the branch's, which may hold slashes, and a name's.
const BRANCH_MARK = '\u0000'
const NAME_MARK = '\u0001'
const filled = (seg: string): boolean => seg.includes(BRANCH_MARK) || seg.includes(NAME_MARK)
// Percent escapes undone as the bytes of UTF-8 they spell; one that spells no byte stays as written.
const unescaped = (text: string): string =>
  text.replace(/(?:%[0-9A-Fa-f]{2})+/g, run => new TextDecoder().decode(Uint8Array.from(run.slice(1).split('%'), hex => parseInt(hex, 16))))
// A path's segments as a server reading it loosely might take them: escapes undone, capitals
// lowered, a backslash taken as a slash, spaces at an edge dropped, and empty and dot segments
// resolved. A placeholder gh fills in is a mark, but for {owner} and {repo} standing whole where
// repos/{owner}/{repo} has them, which name a repository and nothing else. Undefined for a path
// whose escapes are nested deeper than this undoes.
const looseSegments = (path: string): string[] | undefined => {
  let text = path.replace(FILLED, m => (m.includes('branch') ? BRANCH_MARK : NAME_MARK))
  for (let i = 0; i < 8; i++) text = unescaped(text)
  if (unescaped(text) !== text) return undefined
  const segs: string[] = []
  for (const raw of text.toLowerCase().replace(/\\/g, '/').split('/')) {
    const seg = raw.trim()
    if (seg === '..') segs.pop()
    else if (seg !== '' && seg !== '.') segs.push(seg)
  }
  return segs.map((seg, i) => (seg === NAME_MARK && segs.slice(Math.max(i - 2, 0), i).includes('repos') ? '{}' : seg))
}
// Whether a `gh api` call is GraphQL. 'sure': gh requests exactly GitHub's GraphQL address, or the
// address is the bare word, which gh sends as GraphQL to whichever host it is aimed at; the call is
// GraphQL and nothing else. 'maybe': a server reading the path loosely could take its last segment
// for the word (capitals, an escape, a dot segment, a second slash, punctuation after it, another
// host or port), or a placeholder ends it, and the call carries a document. What GitHub makes of
// those is not measured, so a caller reads the document AND still judges the call as the REST call
// it is spelled as. --hostname is not weighed: an address with no :// is read as GitHub's, which
// reads more calls as GraphQL, never fewer.
export type GraphqlCall = 'sure' | 'maybe'
export const graphqlCall = (api: Pick<ApiCall, 'endpoint' | 'fields' | 'input'>): GraphqlCall | undefined => {
  const endpoint = api.endpoint ?? ''
  if (endpoint === GITHUB_GRAPHQL.word) return 'sure'
  const typed = endpoint.replace(/\\/g, '%5C')
  const whole = typed.indexOf('://')
  const scheme = whole === -1 ? GITHUB_GRAPHQL.scheme : typed.slice(0, whole).toLowerCase()
  const after = whole === -1 ? `${GITHUB_GRAPHQL.authority}/${typed.replace(/^\//, '')}` : typed.slice(whole + 3)
  const cut = after.search(/[/?#]/)
  const authority = cut === -1 ? after : after.slice(0, cut)
  const path = cut === -1 ? '' : (after.slice(cut).split(/[?#]/)[0] as string)
  if (scheme === GITHUB_GRAPHQL.scheme && authority.toLowerCase() === GITHUB_GRAPHQL.authority && path === `/${GITHUB_GRAPHQL.word}`) return 'sure'
  const segs = looseSegments(path)
  const last = segs?.[segs.length - 1]
  // A path not read to its end may be the address; one read to its end may be when its last
  // segment is the word with anything but a letter or a digit after it, or holds a placeholder.
  const may = segs === undefined || (last !== undefined && (filled(last) || (last.startsWith(GITHUB_GRAPHQL.word) && !/^[\p{L}\p{N}]/u.test(last.slice(GITHUB_GRAPHQL.word.length)))))
  return may && (api.input || api.fields.some(f => f.startsWith('query='))) ? 'maybe' : undefined
}
// A refusal read from a call's document, in the words for that call: one that only may be GraphQL
// names its address, since what the document would run depends on where that address leads.
export const graphqlWords = (call: GraphqlCall, endpoint: string | undefined) => (what: string): string =>
  call === 'maybe' ? `${what}, sent to ${endpoint}, which may be GitHub's GraphQL address` : what

// ---- a merge sent through the API --------------------------------------------------------------

/** The top level fields of every mutation a document defines, with `...` for one that spreads a fragment, whose fields cannot be seen. */
export const mutationFields = (doc: string): string[] =>
  operations(doc)
    .filter(o => o.kind === 'mutation')
    .flatMap(o => (o.spreads ? ['...'] : o.fields))

const MERGE_MUTATION = /^(?:mergePullRequest|enablePullRequestAutoMerge|enqueuePullRequest|mergeBranch)$/
// A query string or a fragment after the address is no part of where the call is sent.
const PULL_MERGE = /\/pulls\/([^/?#]+)\/merge\/?(?:[?#].*)?$/
const BRANCH_MERGE = /\/merges\/?(?:[?#].*)?$/
// A document that opens with a variable or a substitution is the shell's to fill in whole. One
// that only holds a $ may be naming a GraphQL variable, so it is read as written.
const SHELL_FILLED = /^[\s'"]*(?:\$|`)/

/**
 * How a caller wants a document the shell fills in whole read. Read only queries are sent that
 * way, so without `filledMayMerge` such a document is read as written, where it defines no
 * mutation. With it, the document is one that cannot be read, which may merge: for a caller that
 * would sooner hold a call it cannot read than pass a merge.
 */
export type MergeReading = { filledMayMerge?: boolean }

/**
 * One merge a `gh api` call sends. By GraphQL: `address` is whether the call is GraphQL for sure or
 * only may be, and `isRead` is false for a document that cannot be read, which may merge. A
 * document names a pull request by an id, so no number and no repository is read from one. By
 * REST: `pull` is the pull request the address names, as it spells it (a number, or a word the
 * shell fills in), and is absent for a merge of one branch into another, which has no pull request.
 */
export type ApiMerge = { by: 'graphql'; address: GraphqlCall; isRead: boolean } | { by: 'rest'; pull?: string }

/**
 * The merges a `gh api` call sends, none for a call that merges nothing. A call whose address only
 * may be GraphQL's is read both as the document it carries and as the REST call it is spelled as.
 */
export const apiMerges = (api: ApiCall, by: MergeReading = {}): ApiMerge[] => {
  const out: ApiMerge[] = []
  const graphql = graphqlCall(api)
  if (graphql) {
    const fields = api.query === null || (by.filledMayMerge === true && SHELL_FILLED.test(api.query)) ? null : mutationFields(api.query)
    if (fields === null) out.push({ by: 'graphql', address: graphql, isRead: false })
    else if (fields.some(f => f === '...' || MERGE_MUTATION.test(f))) out.push({ by: 'graphql', address: graphql, isRead: true })
  }
  if (graphql !== 'sure' && api.method !== 'GET' && api.endpoint) {
    const pull = PULL_MERGE.exec(api.endpoint)?.[1]
    if (pull !== undefined) out.push({ by: 'rest', pull })
    else if (BRANCH_MERGE.test(api.endpoint)) out.push({ by: 'rest' })
  }
  return out
}

// A repository's merge address, whole, and a merging mutation's name as a word of its own.
const NAMED_ADDRESS = /(?:^|\/)repos\/([^/]+)\/([^/]+)\/(?:pulls\/[^/?#]+\/merge|merges)\/?(?:[?#].*)?$/
const NAMED_MUTATION = /(?<![A-Za-z0-9_])(?:mergePullRequest|enablePullRequestAutoMerge|enqueuePullRequest|mergeBranch)(?![A-Za-z0-9_])/
// Where a word of a line's text ends: at a space or a quote, at a ; as well, or at any mark the
// shell ends a word or a command with. An address is looked for among the words of each reading,
// never of the finest alone: a mark straight after an address is no part of it, while an address
// the shell fills a part of in (pulls/$(n)/merge) holds such marks.
const AT_SPACE = /[\s'"]+/
const AT_SEMICOLON = /[\s'";]+/
const AT_MARK = /[\s'";&|()<>`]+/
const addressesIn = (text: string, ends: readonly RegExp[]): RegExpExecArray[] =>
  ends
    .flatMap(end => text.split(end))
    .flatMap(word => {
      const address = NAMED_ADDRESS.exec(word)
      return address === null ? [] : [address]
    })

/**
 * Whether text names a merge through the API: a word of it is a repository's merge address, or it
 * holds the name of a mutation that merges. For a caller that cannot read the call the words are
 * in (its program is filled in by the shell), so it cannot ask apiMerges: this says only that the
 * words could send a merge, never that they do. It is true of every text apiMergeRepos reads a
 * repository from.
 */
export const namesApiMerge = (text: string): boolean => NAMED_MUTATION.test(text) || addressesIn(text, [AT_SPACE, AT_SEMICOLON, AT_MARK]).length > 0

/**
 * The repositories the merge addresses among text's words name, each once, as owner/name in lower
 * case. An address whose owner or name is a placeholder gh fills in from the checkout, or a word
 * the shell fills in, names none here: the checkout or the shell decides it. For the same caller
 * as namesApiMerge, to say where the merge its words could send would land.
 */
export const apiMergeRepos = (text: string): string[] => [
  ...new Set(
    addressesIn(text, [AT_SEMICOLON, AT_MARK]).flatMap(([, owner, name]) =>
      owner === undefined || name === undefined || /[$`{}:?#]/.test(owner + name) ? [] : [`${owner}/${name}`.toLowerCase()],
    ),
  ),
]
