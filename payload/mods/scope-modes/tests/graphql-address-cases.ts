// The addresses a `gh api` call can be sent to that are, or may be, GitHub's GraphQL address, each
// as it is typed. Where gh 2.89.0 sends each spelling was measured for claude-config#4599, and
// this list follows that one's rows for a call with no --hostname, which the mod does not weigh,
// with the placeholders gh fills in from the checkout beside them.
//
// SURE is exactly GitHub's GraphQL address once gh has placed it: the call is GraphQL and nothing
// else. MAYBE is an address a server reading it loosely could take for that one, or one gh fills in
// from the checkout: a call sent there is read as GraphQL when it carries a document, and as the
// REST call it is spelled as too. NEVER is neither, whatever the call carries.

export const SURE_ADDRESSES: string[] = [
  'graphql',
  '/graphql',
  'https://api.github.com/graphql',
  'HTTPS://api.github.com/graphql',
  'https://API.GITHUB.COM/graphql',
  'graphql?x=1',
  '/graphql?x=1',
  'https://api.github.com/graphql?x=1',
  'graphql#f',
]

export const MAYBE_ADDRESSES: string[] = [
  'graphql/',
  '/graphql/',
  'https://api.github.com/graphql/',
  'GRAPHQL',
  '/GRAPHQL',
  'Graphql',
  'https://api.github.com/GRAPHQL',
  '//graphql',
  './graphql',
  'repos/../graphql',
  '%67raphql',
  '%252525252525252567raphql',
  'api/graphql',
  'http://api.github.com/graphql',
  'https://api.github.com:443/graphql',
  'https://github.com/graphql',
  'https://ghe.example.invalid/api/graphql',
  'graphql;x',
  '/graphql;x',
  'graphql,x',
  'graphql:x',
  'graphql!',
  'graphql-x',
  'graphql\\',
  'x\\..\\graphql',
  'https://api.github.com/graphql;x',
  'https://api.github.com/graphql\\',
  '{branch}',
  ':branch',
  '{repo}',
  '{owner}',
  ':repo',
  ':owner',
  'repos/{owner}/{repo}/branches/{branch}',
]

export const NEVER_ADDRESSES: string[] = [
  'user',
  'graphqlx',
  'xgraphql',
  'graphql/x',
  'repos/{owner}/{repo}',
  'repos/o/r/pulls/7',
  'repos/o/r/issues/7/comments',
  'repos/o/r/contents/graphqlx',
]

export const MERGE_DOCUMENT = 'mutation { mergePullRequest(input: {pullRequestId: "PR_kwDOA1"}) { clientMutationId } }'
export const READ_DOCUMENT = 'query { viewer { login } }'
