import { describe, expect } from 'claude-code/testing'
import { test } from './hang-ceiling.ts'
import { apiMergeRepos, apiMerges, graphqlCall, mutationFields, namesApiMerge, operations } from '../hooks/apimerge.ts'
import { ghArgs } from '../hooks/gh.ts'
import { API_MERGE_FIXTURES } from './api-merge-fixtures.ts'

// Scope modes' overnight judge and the bigger is better guard both read a merge sent through
// GitHub's API through this one reading, so a call one reads as a merge the other does too.
describe('a merge a gh api call sends', () => {
  test('the table every mod stands in with is what ghArgs reads of each call', () => {
    expect(API_MERGE_FIXTURES.length).toBeGreaterThan(10)
    for (const f of API_MERGE_FIXTURES) expect([f.why, ghArgs(f.words)]).toEqual([f.why, f.gh])
  })
  test('each call of the table is read as the merges it sends, and as none where it sends none', () => {
    expect(API_MERGE_FIXTURES.filter(f => f.merges.length > 0).length).toBeGreaterThan(5)
    expect(API_MERGE_FIXTURES.filter(f => f.merges.length === 0).length).toBeGreaterThan(3)
    for (const f of API_MERGE_FIXTURES) expect([f.why, apiMerges(f.gh.api)]).toEqual([f.why, f.merges])
  })
  test('a pull request merge names its pull request as the address spells it, a number or a word the shell fills in', () => {
    const put = (endpoint: string) => apiMerges({ method: 'PUT', endpoint, fields: [], input: false, query: null })
    expect(put('repos/o/r/pulls/7/merge')).toEqual([{ by: 'rest', pull: '7' }])
    expect(put('repos/o/r/pulls/7/merge/')).toEqual([{ by: 'rest', pull: '7' }])
    expect(put('https://api.github.com/repos/o/r/pulls/${N}/merge')).toEqual([{ by: 'rest', pull: '${N}' }])
    expect(put('repos/o/r/pulls/7')).toEqual([])
    expect(put('repos/o/r/pulls/7/merge/extra')).toEqual([])
    expect(put('repos/o/r/merges')).toEqual([{ by: 'rest' }])
    expect(apiMerges({ method: 'GET', endpoint: 'repos/o/r/pulls/7/merge', fields: [], input: false, query: null })).toEqual([])
    expect(apiMerges({ method: 'PUT', endpoint: undefined, fields: [], input: false, query: null })).toEqual([])
  })
  test('a GraphQL document merges where a mutation of it does, by any of the four, under an alias, or through a fragment it spreads', () => {
    const sent = (query: string | null, endpoint = 'graphql') => apiMerges({ method: 'POST', endpoint, fields: query === null ? [] : [`query=${query}`], input: query === null, query })
    const read = [{ by: 'graphql', address: 'sure', isRead: true }]
    for (const name of ['mergePullRequest', 'enablePullRequestAutoMerge', 'enqueuePullRequest', 'mergeBranch']) expect([name, sent(`mutation { ${name}(input: {}) { clientMutationId } }`)]).toEqual([name, read])
    expect(sent('mutation { m: mergePullRequest(input: {}) { clientMutationId } }')).toEqual(read)
    expect(sent('mutation { ...Parts }')).toEqual(read)
    expect(sent('query { viewer { login } } mutation Later { mergePullRequest(input: {}) { clientMutationId } }')).toEqual(read)
    expect(sent('mutation { addComment(input: {body: "mergePullRequest"}) { clientMutationId } }')).toEqual([])
    expect(sent('query { mergePullRequest }')).toEqual([])
    // One that cannot be read may merge.
    expect(sent(null)).toEqual([{ by: 'graphql', address: 'sure', isRead: false }])
    // An address that only may be GraphQL's is read as the document it carries and as the REST call it is spelled as.
    expect(apiMerges({ method: 'PUT', endpoint: 'GRAPHQL', fields: ['query=mutation { mergePullRequest(input: {}) { clientMutationId } }'], input: false, query: 'mutation { mergePullRequest(input: {}) { clientMutationId } }' })).toEqual([
      { by: 'graphql', address: 'maybe', isRead: true },
    ])
  })
  test("a mutation's changes are read with a spread standing for fields nobody can see", () => {
    expect(mutationFields('mutation { a: createRef(input: {}) { clientMutationId } updateRef(input: {}) { clientMutationId } }')).toEqual(['createRef', 'updateRef'])
    expect(mutationFields('mutation { ...Parts }')).toEqual(['...'])
    expect(mutationFields('query { viewer { login } }')).toEqual([])
    expect(operations('{ viewer { login } }').map(o => o.kind)).toEqual(['query'])
    expect(graphqlCall({ endpoint: 'graphql', fields: [], input: false })).toBe('sure')
  })
  test('words that could be the address or the document of a merge name one, for a caller that cannot read the call they are in', () => {
    const naming = [
      '$G api -X PUT repos/o/r/pulls/34/merge',
      '$G api -X PUT /repos/o/r/pulls/$N/merge -f merge_method=squash',
      "$G api -X PUT 'https://api.github.com/repos/{owner}/{repo}/pulls/34/merge'",
      '$G api -X PUT repos/o/r/merges -f base=main -f head=fix',
      "$G api graphql -f query='mutation { mergePullRequest(input: {pullRequestId: \"PR_1\"}) { clientMutationId } }'",
      '$G api graphql -f query="mutation { enqueuePullRequest(input: {}) { clientMutationId } }"',
      // An address with one of the shell's marks straight after it, or straight before.
      '$G api -X PUT repos/o/r/pulls/34/merge;',
      '$G api -X PUT repos/o/r/pulls/34/merge;echo done',
      '$G api -X PUT repos/o/r/pulls/34/merge&& echo done',
      '$G api -X PUT repos/o/r/pulls/34/merge|jq .merged',
      '$G api -X PUT repos/o/r/pulls/34/merge>out.json',
      'out=$($G api -X PUT repos/o/r/pulls/34/merge)',
      'out=`$G api -X POST repos/o/r/merges`',
      '$G api -X PUT repos/o/r/pulls/34/merge?merge_method=squash;',
      // An address that holds such a mark is still one: the shell fills a part of it in.
      '$G api -X PUT repos/o/r/pulls/$(n)/merge',
      '$G api -X PUT repos/o/r/pulls/`n`/merge',
    ]
    expect(naming.filter(t => !namesApiMerge(t))).toEqual([])
    const not = [
      '$G api repos/o/r/pulls/34',
      '$G api repos/o/r/pulls/34; ls docs/merges',
      '$G api repos/o/r/pulls;ls 34/merge',
      'bash "$S" docs/merges;',
      'bash "$S" docs/merges',
      'cat tests/merge/cases.txt | xargs $TOOL',
      '$TOOL repos/o/r/pulls/34/merge-notes.md',
      'bash "$S" docs/pulls/34/merge',
      '$G api graphql -f query="query { viewer { login } }"',
      'git merge-base main HEAD; bash "$S"',
    ]
    expect(not.filter(namesApiMerge)).toEqual([])
  })
  test('a query string or a fragment after a merge address does not end the reading (#4788)', () => {
    const put = (endpoint: string) => apiMerges({ method: 'PUT', endpoint, fields: [], input: false, query: null })
    expect(put('repos/o/r/pulls/7/merge?merge_method=squash')).toEqual([{ by: 'rest', pull: '7' }])
    expect(put('repos/o/r/pulls/7/merge/?merge_method=squash')).toEqual([{ by: 'rest', pull: '7' }])
    expect(put('repos/o/r/pulls/7/merge#now')).toEqual([{ by: 'rest', pull: '7' }])
    expect(put('repos/o/r/merges?x=1')).toEqual([{ by: 'rest' }])
    expect(put('repos/o/r/pulls/7/merged?x=1')).toEqual([])
    expect(put('repos/o/r/pulls/7?next=/merge')).toEqual([])
    // A mark earlier in the address leaves it a merge whose repository cannot be told, as before.
    expect(put('repos/o?x/r/pulls/7/merge')).toEqual([{ by: 'rest', pull: '7' }])
    expect(namesApiMerge('$G api -X PUT repos/o?x/r/pulls/7/merge')).toBe(true)
    expect(apiMergeRepos('$G api -X PUT repos/o?x/r/pulls/7/merge')).toEqual([])
    expect(namesApiMerge("$G api -X PUT 'repos/o/r/pulls/34/merge?merge_method=squash'")).toBe(true)
    expect(namesApiMerge('$G api -X POST repos/o/r/merges?x=1')).toBe(true)
    expect(namesApiMerge('$G api repos/o/r/pulls/34?next=/merge')).toBe(false)
  })
  test('a GraphQL document the shell fills in whole is read as written, which merges nothing, and is one that cannot be read, which may merge, only for a caller that asks (#4788)', () => {
    const call = (query: string) => ({ method: 'POST', endpoint: 'graphql', fields: [`query=${query}`], input: false, query })
    const filled = ['$Q', '${Q}', ' "$Q"', '$(cat merge.graphql)', '`cat merge.graphql`', "$(cat <<'EOF'\n)"]
    // Read only queries are sent this way, so a caller that asks nothing reads none as a merge.
    for (const query of filled) expect([query, apiMerges(call(query))]).toEqual([query, []])
    for (const query of filled) expect([query, apiMerges(call(query), { filledMayMerge: true })]).toEqual([query, [{ by: 'graphql', address: 'sure', isRead: false }]])
    // A document that only names a GraphQL variable is read as written by both.
    for (const by of [undefined, { filledMayMerge: true }]) {
      expect(apiMerges(call('mutation($id: ID!) { addComment(input: {subjectId: $id, body: "hi"}) { clientMutationId } }'), by)).toEqual([])
      expect(apiMerges(call('mutation($id: ID!) { mergePullRequest(input: {pullRequestId: $id}) { clientMutationId } }'), by)).toEqual([{ by: 'graphql', address: 'sure', isRead: true }])
      expect(apiMerges(call('query($n: Int!) { viewer { login } }'), by)).toEqual([])
    }
  })
  test('the repositories the merge addresses among words name are read, each once, and none from a placeholder or a word the shell fills in (#4788)', () => {
    expect(apiMergeRepos('$G api -X PUT repos/Sam/Billing/pulls/34/merge')).toEqual(['sam/billing'])
    expect(apiMergeRepos("$G api -X PUT '/repos/sam/billing/pulls/$N/merge?merge_method=squash'; $G api -X POST https://api.github.com/repos/sam/tools/merges -f head=fix; $G api -X PUT repos/sam/billing/pulls/35/merge")).toEqual(['sam/billing', 'sam/tools'])
    expect(apiMergeRepos('$G api -X PUT repos/{owner}/{repo}/pulls/34/merge')).toEqual([])
    expect(apiMergeRepos('$G api -X PUT repos/:owner/:repo/pulls/34/merge')).toEqual([])
    expect(apiMergeRepos('$G api -X PUT repos/$OWNER/billing/pulls/34/merge')).toEqual([])
    expect(apiMergeRepos('$G api repos/sam/billing/pulls/34')).toEqual([])
    // One of the shell's marks straight after an address ends it, and one inside it leaves it an address.
    for (const text of ['out=$($G api -X PUT repos/sam/billing/pulls/34/merge)', '$G api -X PUT repos/sam/billing/pulls/34/merge|jq .merged', '$G api -X PUT repos/sam/billing/pulls/34/merge&& true', '$G api -X PUT repos/sam/billing/pulls/34/merge>out.json', '$G api -X PUT repos/sam/billing/pulls/$(n)/merge;'])
      expect([text, apiMergeRepos(text)]).toEqual([text, ['sam/billing']])
  })
  test('every text that names a repository a merge address would land in names a merge, so no caller is told where a merge would land of words it was told name none', () => {
    for (const text of ['$G api -X PUT repos/sam/billing/pulls/34/merge;', 'out=$($G api -X PUT repos/sam/billing/pulls/34/merge)', 'x;repos/sam/billing/pulls/$(n)/merge', "$G api -X PUT '/repos/sam/billing/pulls/$N/merge?merge_method=squash'; true"])
      expect([text, apiMergeRepos(text).length > 0, namesApiMerge(text)]).toEqual([text, true, true])
  })
})
