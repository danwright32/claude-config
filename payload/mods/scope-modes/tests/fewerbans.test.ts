import { describe, expect } from 'claude-code/testing'
import { test } from './mod-kit/tests/hang-ceiling.ts'
import { overnightDeny, overnightRefusal, type BranchPlace, type Look } from '../hooks/overnight.ts'
import { dirsOf, judgeNight, nightRepos, readRepoLists, type Place } from '../hooks/mergedeploy.ts'
import { connectorBan, connectorDeploy, expandCommands } from '../hooks/nightbans.ts'
import { commandWrites } from './mod-kit/hooks/writes.ts'
import { readCommands } from './read.ts'
import { MAYBE_ADDRESSES, NEVER_ADDRESSES, READ_DOCUMENT, SURE_ADDRESSES } from './graphql-address-cases.ts'

const HOME = `${'/Users'}/x`
const REPO = `${HOME}/repo`
const WORKTREE = `${HOME}/wt`
const OTHER = `${HOME}/theirs`

const MERGED = new Set(['shipped', 'also-shipped', 'review/12-throwaway', 'review/14-throwaway', 'review/15-throwaway'])
const UNKNOWN = new Set(['unreadable', 'review/11-throwaway'])
const NO_SUCH_BRANCH = new Set(['fresh', 'new-name'])
const HELD_BY: Record<string, readonly string[] | 'checked out' | null> = {
  'review/7-a-throwaway': ['review/7-b-throwaway'],
  'review/7-b-throwaway': ['review/7-a-throwaway'],
  'review/8-throwaway': ['shipped'],
  'review/9-throwaway': 'checked out',
  'review/10-throwaway': [],
  'review/11-throwaway': null,
  'review/12-throwaway': null,
  'review/13-throwaway': null,
  'review/14-throwaway': 'checked out',
  'review/15-throwaway': [],
}

const places: BranchPlace[] = []
const spared: { dir: string; branch: string; gone: string[] }[] = []
const look: Look = {
  repoOf: async dir => (dir === OTHER ? 'other/x' : dir === REPO || dir === WORKTREE ? 'o/r' : null),
  isPrimary: async dir => (dir === WORKTREE ? false : dir === REPO || dir === OTHER ? true : null),
  branchMerged: async (at, branch) => {
    places.push(at)
    if (at.replaces && NO_SUCH_BRANCH.has(branch)) return true
    return at.repo === null || UNKNOWN.has(branch) ? null : MERGED.has(branch)
  },
  spareBranch: async (dir, branch, gone) => {
    spared.push({ dir, branch, gone: [...gone] })
    const held = HELD_BY[branch]
    if (held === null || held === 'checked out') return held
    return (held ?? ['main']).some(b => !gone.includes(b)) ? 'spare' : 'only copy'
  },
}

const read = async (text: string) => readCommands(text)
const bash = (command: string, cwd = WORKTREE, set: { ghRepo?: string | null; ghHost?: string } = {}) =>
  overnightRefusal({ tool: 'Bash', input: { command }, raw: command, commands: readCommands(command), writes: commandWrites(command, cwd, HOME), cwd, home: HOME, read, ...set }, look)
const tool = (name: string, input: Record<string, unknown> = {}) =>
  overnightRefusal({ tool: name, input, raw: '', commands: [], writes: { files: [], changes: [], unnamed: [] }, cwd: WORKTREE, home: HOME, read }, look)

const passes = async (commands: string[], cwd?: string) => {
  for (const c of commands) expect({ c, r: await bash(c, cwd) }).toEqual({ c, r: undefined })
}
const refused = async (cases: [string, string | RegExp][]) => {
  for (const [c, why] of cases) {
    const r = await bash(c)
    expect({ c, refused: r !== undefined }).toEqual({ c, refused: true })
    expect(r).toMatch(why)
  }
}

describe('what sleep mode used to refuse and now lets through (#4583)', () => {
  test('labels, milestones, assignees and every edit of an issue or a pull request', () =>
    passes([
      'gh pr create --title x --body-file /tmp/b.md --label changelog/technical --milestone "Live call cover"',
      'gh pr edit 5 --add-label bug --remove-label wip --milestone Next',
      'gh issue edit 5 --add-label priority-p1',
      'gh issue close 5 --comment done',
      'gh issue reopen 5',
      'gh issue create --title x --body y --assignee someone',
      'gh label create sleep',
      'gh pr close 5',
      'gh pr review 5 --approve',
    ]))
  test('reruns, run downloads, workflow runs and variables', () =>
    passes(['gh run rerun 12 --failed', 'gh run download 12', 'gh workflow run ci.yml', 'gh variable get NAME', 'gh variable set NAME --body x']))
  test('the same work through the GitHub API', () =>
    passes([
      'gh api -X PATCH repos/o/r/issues/5 -f state=closed',
      'gh api -X POST repos/o/r/issues/5/labels -f "labels[]=bug"',
      `gh api graphql -f query='mutation { addLabelsToLabelable(input: {labelableId: "x", labelIds: ["y"]}) { clientMutationId } }'`,
    ]))
  test('a write to any repository, from any folder', async () => {
    await passes(['gh issue comment 5 -R other/x --body hi', 'gh pr merge 5 -R other/x --squash', 'gh issue edit 5 -R other/x --add-label bug'])
    await passes(['gh pr create -R o/r --title x --body y', 'gh issue comment 5 -R o/r --body hi'], HOME)
  })
  test('deleting a branch whose work is merged, by every spelling', () =>
    passes(['git branch -D shipped', 'git branch -d shipped also-shipped', 'git push origin --delete shipped', 'git push origin :shipped', 'git update-ref -d refs/heads/shipped', 'gh api -X DELETE repos/o/r/git/refs/heads/shipped']))
  test('live database changes', async () => {
    await passes(['supabase db push', 'supabase migration up', `psql "$URL" -c 'update t set a = 1'`])
    expect(await tool('mcp__claude_ai_Supabase__apply_migration', { name: 'x', query: 'create table t (id int)' })).toBeUndefined()
    expect(await tool('mcp__claude_ai_Supabase__execute_sql', { query: 'update t set a = 1' })).toBeUndefined()
  })
  test('code this reader cannot read, and a gh it cannot follow', () =>
    passes([`python3 -c 'exec(open("a.py").read())'`, 'chronic gh pr view 5', 'eval "$CMD"', `python3 -c 'import subprocess; subprocess.run(["gh", "run", "rerun", "5"])'`]))
  test('Slack drafts, documents and any other connector write that reaches nobody', async () => {
    for (const t of ['mcp__claude_ai_Slack__slack_send_message_draft', 'mcp__claude_ai_Claude_Docs__guide', 'mcp__claude_ai_Claude_Docs__update', 'mcp__claude_ai_SFDC_USE__updateSobjectRecord', 'mcp__posthog__insight-create'])
      expect({ t, r: await tool(t) }).toEqual({ t, r: undefined })
  })
  test('the browser, on any page', async () => {
    expect(await tool('mcp__claude-in-chrome__navigate', { tabId: 3, url: 'https://example.com' })).toBeUndefined()
    expect(await tool('mcp__claude-in-chrome__read_page', { tabId: 3 })).toBeUndefined()
  })
})

describe('the four things still refused overnight (#4583)', () => {
  test('1. a message to a person', async () => {
    for (const t of [
      'mcp__claude_ai_Slack__slack_send_message',
      'mcp__claude_ai_Slack__slack_schedule_message',
      'mcp__claude_ai_Slack__slack_add_reaction',
      'mcp__plugin_slack_slack__slack_send_message',
      'mcp__claude_ai_Google_Calendar__create_event',
      'mcp__claude_ai_Google_Calendar__respond_to_event',
      'mcp__claude_ai_Google_Drive__share_file',
      'mcp__claude_ai_Gmail__send_message',
      'mcp__betterstack__create_status_report',
      'mcp__betterstack__escalate_incident',
    ])
      expect({ t, r: await tool(t) }).toEqual({ t, r: `use ${t}, which reaches people` })
  })
  test('2. a force push, by every spelling', () =>
    refused([
      ['git push --force origin x', /^force push$/],
      ['git push -f', /^force push$/],
      ['git push --force-with-lease origin x', /^force push$/],
      ['git push origin +x', /^force push$/],
      ['git push --mirror', /^force push$/],
      ['gh api -X PATCH repos/o/r/git/refs/heads/x -F force=true', /^force push$/],
    ]))
  test('2. a branch whose work is not merged, or where that cannot be told, each in its own words', () =>
    refused([
      ['git branch -D wip', 'delete the branch wip, whose work is not merged'],
      ['git branch -D shipped wip', 'delete the branch wip, whose work is not merged'],
      ['git push origin --delete wip', 'delete the branch wip, whose work is not merged'],
      ['git push origin :wip', 'delete the branch wip, whose work is not merged'],
      ['git update-ref -d refs/heads/wip', 'delete the branch wip, whose work is not merged'],
      ['gh api -X DELETE repos/o/r/git/refs/heads/wip', 'delete the branch wip, whose work is not merged'],
      ['git branch -D unreadable', 'delete the branch unreadable, and whether its work is merged could not be told'],
      ['git branch -D "$B"', /could not be told/],
      ['gh pr close 5 --delete-branch', /delete the branch/],
    ]))
  test('3. a password or a key', async () => {
    await refused([
      ['gh secret set NAME --body x', 'change a secret with gh secret set'],
      ['gh secret delete NAME', 'change a secret with gh secret delete'],
      ['wrangler secret put NAME', 'change a secret with wrangler secret put'],
      ['npx wrangler secret bulk f.json', 'change a secret with wrangler secret bulk'],
      ['supabase secrets set A=b', 'change a secret with supabase secrets set'],
      ['vercel env add NAME', 'change a secret with vercel env add'],
      ['gh ssh-key add k.pub', 'change a secret with gh ssh-key add'],
      ['gh api -X PUT repos/o/r/actions/secrets/NAME -f encrypted_value=x', /^change a secret through the GitHub API$/],
    ])
    for (const t of ['mcp__claude_ai_Supabase__create_edge_function_secret', 'mcp__betterstack__rotate_postgres_credentials', 'mcp__betterstack__reset_postgres_user_password'])
      expect({ t, r: await tool(t) }).toEqual({ t, r: `use ${t}, which changes a password or a key` })
    await passes(['gh secret list', 'wrangler secret list', 'supabase secrets list', 'vercel env ls'])
  })
  test('4. deleting or pausing something in an outside service', async () => {
    await refused([
      ['gh repo delete o/r --yes', 'run gh repo delete'],
      ['gh issue delete 5 --yes', 'run gh issue delete'],
      ['gh release delete v1', 'run gh release delete'],
      ['gh workflow disable ci.yml', 'run gh workflow disable'],
      ['gh repo archive o/r', 'run gh repo archive'],
      ['gh api -X DELETE repos/o/r', /^call the GitHub API to DELETE repos\/o\/r$/],
      [`gh api graphql -f query='mutation { deleteIssue(input: {issueId: "x"}) { clientMutationId } }'`, 'call the GitHub API to run deleteIssue'],
      ['wrangler delete', 'delete with wrangler delete'],
      ['supabase projects delete abc', 'delete with supabase projects delete'],
      ['terraform destroy', 'delete with terraform destroy'],
      ['kubectl delete pod x', 'delete with kubectl delete'],
    ])
    for (const t of ['mcp__claude_ai_Supabase__pause_project', 'mcp__claude_ai_Supabase__delete_branch', 'mcp__betterstack__remove_monitor', 'mcp__claude_ai_Google_Drive__trash_file'])
      expect({ t, r: await tool(t) }).toEqual({ t, r: `use ${t}, which deletes or pauses something in an outside service` })
  })
  test('4. emptying a live database with supabase db reset, however --linked is written and whatever follows a bare -- (#5964)', async () => {
    const empties = 'delete with supabase db reset, which empties the live database'
    await refused([
      ['supabase db reset --linked', empties],
      ['supabase db reset --linked=true', empties],
      ['supabase db reset --linked=1', empties],
      ['supabase db reset --linked=TRUE --yes', empties],
      ['supabase db reset --linked -- --local', empties],
      ['supabase db reset --linked -- --dry-run', empties],
      ['supabase db reset --linked=true -- --help', empties],
      ['supabase db reset --db-url postgresql://u:p@db.example.com:5432/app -- -h', empties],
      ['supabase db reset --linked=maybe', empties],
      ['supabase --output-format json db reset --linked', empties],
      ['supabase --network-id n db reset --linked', empties],
      ['supabase --dns-resolver https db reset --linked', empties],
      ['supabase db --schema public reset --linked', empties],
      ['supabase -p db reset --linked', empties],
      ['supabase --workdir app db reset --linked', empties],
    ])
    await passes(['supabase db reset', 'supabase db reset --local', 'supabase db reset --linked=false', 'supabase db reset --linked --help', 'supabase db reset -- --linked'])
  })
  test('4. a word after a bare -- lifts no other ban either (#5964)', async () => {
    await refused([
      ['supabase projects delete abc -- --local', 'delete with supabase projects delete'],
      ['supabase secrets set A=b -- --dry-run', 'change a secret with supabase secrets set'],
      ['wrangler delete -- --help', 'delete with wrangler delete'],
    ])
    await passes(['supabase projects delete abc --help', 'wrangler delete --dry-run'])
  })
  test('4. a delete sent by curl, except to this Mac itself', async () => {
    await refused([
      ['curl -X DELETE https://api.example.com/v1/things/5', 'delete with curl'],
      ['curl --request=DELETE https://api.example.com/v1/things/5 -o out.test', 'delete with curl'],
      ['curl -X DELETE https://localhost.example.com/things/5', 'delete with curl'],
    ])
    await passes(['curl -X DELETE http://localhost:3000/api/things/5', 'curl -X DELETE localhost:3000/api/things/5', 'curl -X DELETE http://[::1]:8787/x', 'curl -X DELETE https://app.test/x', 'curl https://api.example.com/v1/things'])
  })
  test('a banned command find runs on what it finds is still found, and a search that names a tool runs nothing', async () => {
    await refused([
      ['find . -name x -exec git push --force origin x \\;', /^force push$/],
      ['find . -type d -execdir git push -f \\;', /^force push$/],
      ['find . -exec echo {} \\; -exec gh secret delete NAME \\;', 'change a secret with gh secret delete'],
      [`find . -exec bash -c 'gh issue delete 5 --yes' \\;`, 'run gh issue delete'],
      ['find . -name x -ok gh repo delete o/r --yes \\;', 'run gh repo delete'],
      ['find . -exec wrangler delete {} +', 'delete with wrangler delete'],
    ])
    await passes(['find . -name git -print', 'find . -name wrangler -delete', 'find . -exec grep -l force {} +', 'find . -exec git status \\;'])
  })
  test('a banned command inside a loop, a shell string or readable code is still found', () =>
    refused([
      [`for sh in /bin/bash /bin/zsh; do $sh -c 'git push --force origin x'; done`, /^force push$/],
      [`bash -c 'gh secret set A --body b'`, /secret/],
      [`python3 -c 'import subprocess; subprocess.run(["git", "push", "--force"])'`, /force push/],
    ]))
})

describe('a command is read past its flags, redirects and encodings (review of #4583)', () => {
  test('a curl method written in a cluster of short flags', async () => {
    await refused([
      ['curl -sX DELETE https://api.example.com/things/5', 'delete with curl'],
      ['curl -sXDELETE https://api.example.com/things/5', 'delete with curl'],
      ['curl -sX PUT https://api.github.com/repos/o/r/pulls/5/merge', /GitHub API/],
    ])
    await passes(['curl -sX GET https://api.example.com/things/5', 'curl -sXPOST https://api.example.com/things'])
  })
  test('a service command whose global flag takes a value', async () => {
    await refused([
      ['kubectl -n prod create secret generic x', 'change a secret with kubectl create secret'],
      ['kubectl -n prod scale deploy x --replicas=0', 'pause with kubectl scale --replicas=0'],
      ['aws --profile p s3 sync . s3://b --delete', 'delete with aws s3 sync --delete'],
      ['fly -a app scale count 0', 'pause with fly scale count 0'],
      ['wrangler --env production secret put NAME', 'change a secret with wrangler secret put'],
    ])
    await passes(['gcloud --project p config set compute/zone z', 'kubectl -n delete get pods', 'wrangler --env production deploy'])
  })
  test('the text eval runs is read as the command it is', async () => {
    await refused([[`eval "git push --force"`, /^force push$/], ['eval wrangler delete', 'delete with wrangler delete']])
    await passes(['eval "$CMD"', 'eval "$(ssh-agent -s)"', 'eval'])
  })
  test('a redirect is no branch', async () => {
    await passes(['git branch -D shipped 2>&1', 'git branch -D shipped > /tmp/out', 'git push origin --delete shipped 2>&1', 'git push origin --delete shipped &> /tmp/out'])
    await refused([['git branch -D wip 2>&1', 'delete the branch wip, whose work is not merged']])
  })
  test('a branch named in an API path is read as GitHub reads it', async () => {
    places.length = 0
    expect(await bash('gh api -X DELETE repos/o/r/git/refs/heads/feature%2Fx')).toBe('delete the branch feature/x, whose work is not merged')
    expect(await bash('gh api -X DELETE repos/o/r/git/refs/heads/a%zz')).toMatch(/could not be told/)
  })
  test('a merge whose words do not show where gh goes', () =>
    refused([
      ['echo 5 | xargs gh pr merge', /xargs feeds gh its words/],
      [`env -S 'gh pr merge 5'`, /env splits a string into a command/],
      [`eval "gh pr merge 5"`, /eval runs text naming gh/],
      ['gh pr merge 5 -R "$REPO"', /could not be read from the command/],
    ]))
  test('a banned mutation at every address that is or may be GraphQL, and a read at none', async () => {
    const send = (a: string, document: string) => bash(`gh api '${a}' -f query='${document}'`)
    const GONE = 'mutation { deleteIssue(input: {issueId: "x"}) { clientMutationId } }'
    const got = async (list: string[], document: string) => Promise.all(list.map(async a => ({ a, r: await send(a, document) })))
    expect((await got(SURE_ADDRESSES, GONE)).filter(x => x.r !== 'call the GitHub API to run deleteIssue')).toEqual([])
    expect((await got(MAYBE_ADDRESSES, GONE)).filter(x => !/deleteIssue/.test(x.r ?? ''))).toEqual([])
    expect((await got(NEVER_ADDRESSES, GONE)).filter(x => /deleteIssue/.test(x.r ?? ''))).toEqual([])
    expect((await got([...SURE_ADDRESSES, ...MAYBE_ADDRESSES], READ_DOCUMENT)).filter(x => x.r !== undefined)).toEqual([])
  })
})

describe('kept beside the four, because each protects something else', () => {
  test('LESSONS.md and another session\'s checkout', async () => {
    expect(await bash('echo x >> payload/LESSONS.md')).toBe('write to LESSONS.md')
    expect(await tool('Edit', { file_path: `${REPO}/payload/LESSONS.md` })).toBe('write to LESSONS.md')
    expect(await bash('git checkout main', REPO)).toBe('run git checkout in a primary checkout')
    expect(await bash('git checkout main', WORKTREE)).toBeUndefined()
  })
})

describe('a merge stays held to what the night allows (#4583)', () => {
  const judged: string[] = []
  const merge = (command: string, o: { cwd?: string; ghRepo?: string | null; ghHost?: string; says?: string } = {}) =>
    overnightRefusal(
      {
        tool: 'Bash', input: { command }, raw: command, commands: readCommands(command), writes: commandWrites(command, o.cwd ?? WORKTREE, HOME), cwd: o.cwd ?? WORKTREE, home: HOME, read,
        ...(o.ghRepo !== undefined ? { ghRepo: o.ghRepo } : {}),
        ...(o.ghHost ? { ghHost: o.ghHost } : {}),
        adminMerge: async (_gh, repo) => {
          judged.push(repo)
          return o.says
        },
      },
      look,
    )
  test('an admin merge is put to its judge, with the repository it reaches, and its answer stands', async () => {
    judged.length = 0
    expect(await merge('gh pr merge 5 --admin --squash')).toBeUndefined()
    expect(await merge('gh pr merge 5 -R other/x --admin --squash', { cwd: HOME })).toBeUndefined()
    expect(judged).toEqual(['o/r', 'other/x'])
    expect(await merge('gh pr merge 5 --admin --squash', { says: 'admin merge it red' })).toBe('admin merge it red')
    expect(await bash('gh pr merge 5 --admin --squash')).toMatch(/could hold to green checks/)
  })
  test('a merge whose repository cannot be told is refused, each cause in its own words', async () => {
    expect(await merge('gh pr merge 5 --squash', { cwd: HOME })).toMatch(/names no one GitHub repository/)
    expect(await merge('GH_REPO=x/y gh pr merge 5 --squash')).toMatch(/GH_REPO is set in the line/)
    expect(await merge('gh pr merge 5 --squash', { ghHost: 'git.example.com' })).toMatch(/GH_HOST set to git\.example\.com/)
    expect(await merge('gh pr merge 5 --squash', { ghRepo: 'x/y' })).toMatch(/GH_REPO names another repository/)
  })
  test('a branch named as a redirect sign never hides the --admin after it (#5567)', async () => {
    for (const c of ['gh pr merge ">" --admin --squash', "gh pr merge '2>' --admin --squash", 'gh pr merge "<" --admin --squash']) {
      expect({ c, r: await bash(c) }).toEqual({ c, r: UNHELD })
      expect({ c, r: await merge(c, { says: 'admin merge it red' }) }).toEqual({ c, r: 'admin merge it red' })
    }
  })
  test('a merge with GH_REPO, GH_HOST or a token written in front of gh, by = or +=, is one whose repository cannot be told (#4873)', async () => {
    const hides = (name: string) => `merge a pull request in a line where gh may go somewhere its words do not show (${name} is set in the line)`
    for (const [c, name] of [
      ['GH_REPO=x/y gh pr merge 5 --squash', 'GH_REPO'],
      ['GH_HOST=git.example.com gh pr merge 5 --squash', 'GH_HOST'],
      ['GH_HOST+=x gh pr merge 5 --admin --squash', 'GH_HOST'],
      ['GH_TOKEN+=abc gh pr merge 5 --squash', 'GH_TOKEN'],
      ['GITHUB_TOKEN+=abc rtk gh pr merge 5 --squash', 'GITHUB_TOKEN'],
      ['GH_CONFIG_DIR=/tmp/other gh pr merge 5 --squash', 'GH_CONFIG_DIR'],
      ['GH_REPO=x/y noglob gh pr merge 5 --admin --squash', 'GH_REPO'],
    ] as [string, string][])
      expect({ c, r: await merge(c) }).toEqual({ c, r: hides(name) })
    expect(await merge('NOTE+=x gh pr merge 5 --squash')).toBeUndefined()
  })
  test('a merge run by a wrapper the reader does not know is the merge it runs, by any path to gh (#834)', async () => {
    judged.length = 0
    for (const c of [
      'chronic /opt/homebrew/bin/gh pr merge 5 --admin --squash',
      'frobwrap --quiet gh pr merge 5 --admin --squash',
      'frobwrap 5 gh pr merge 5 --admin --squash',
      'chronic gh --repo o/r pr merge 5 --admin --squash',
      'frobwrap gh -R other/x pr merge 5 --admin --squash',
    ])
      expect({ c, r: await merge(c, { says: 'admin merge it red' }) }).toEqual({ c, r: 'admin merge it red' })
    expect(judged).toEqual(['o/r', 'o/r', 'o/r', 'o/r', 'other/x'])
    expect(await merge('frobwrap gh pr merge 5 --squash', { cwd: HOME })).toMatch(/names no one GitHub repository/)
    expect(await merge('frobwrap gh pr view 5')).toBeUndefined()
  })
  test('a merge through the API, or a document that could hold one, is refused; so is loosening the checks a merge waits on', async () => {
    expect(await merge('gh api -X PUT repos/o/r/pulls/5/merge')).toMatch(/not held to green checks/)
    expect(await merge(`gh api graphql -f query='mutation { mergePullRequest(input: {pullRequestId: "x"}) { clientMutationId } }'`)).toBeDefined()
    expect(await merge('gh api graphql --input q.json')).toMatch(/could merge without green checks|not held to green checks/)
    expect(await merge('gh api -X POST repos/o/r/statuses/abc -f state=success')).toMatch(/which green checks rest on/)
    expect(await merge('gh api -X PUT repos/o/r/branches/main/protection')).toMatch(/which green checks rest on/)
  })
})

const SYNC = `${HOME}/claude-config-sync`
const night = (lists: object, closed: { repo: string; why: string }[] = []) => nightRepos(readRepoLists(JSON.stringify({ v: 1, mergeOnly: [], mayDeploy: [], ...lists })), closed)
const CLOSED = night({}, [{ repo: 'o/r', why: 'o/r is closed tonight' }])
const OPEN = night({ mayDeploy: ['o/r', 'o/config'] })
const held = async (command: string, tonight: unknown = CLOSED, cwd = WORKTREE) => {
  const commands = await expandCommands(readCommands(command), read, commandWrites(command, cwd, HOME))
  const at = dirsOf(commands, cwd, HOME, command).map((d): Place | null => (d === null ? null : { defaultBranch: 'main', currentBranch: 'feat', scripts: null, own: d === SYNC ? 'o/config' : d === OTHER ? 'other/x' : 'o/r' }))
  return judgeNight(tonight, commands, at, HOME, command)?.what
}
const judged: string[] = []
const admin = (command: string, cwd = WORKTREE) =>
  overnightRefusal(
    {
      tool: 'Bash', input: { command }, raw: command, commands: readCommands(command), writes: commandWrites(command, cwd, HOME), cwd, home: HOME, read,
      adminMerge: async (_gh, repo) => {
        judged.push(repo)
        return undefined
      },
    },
    look,
  )
const UNHELD = 'run gh pr merge with --admin, which nothing here could hold to green checks'
const WRAPPERS = ['noglob', 'chronic', 'unbuffer', 'script -q /dev/null', 'op run --', 'mise exec --', 'doppler run --', 'builtin command']

describe('a merge, a deploy or a push to the default branch is judged wherever it is written (review of #4583)', () => {
  test('written in inline code, it is held to the repository lists', async () => {
    const mergesOrDeploys = [
      `python3 -c 'import subprocess; subprocess.run(["gh", "pr", "merge", "5", "--squash"])'`,
      `node -e 'require("child_process").execSync("gh pr merge 5 --squash")'`,
      `python3 -c 'import subprocess; subprocess.run(["gh", "workflow", "run", "deploy.yml"])'`,
    ]
    for (const c of mergesOrDeploys) {
      expect({ c, held: (await held(c)) !== undefined }).toEqual({ c, held: true })
      expect({ c, open: await held(c, OPEN) }).toEqual({ c, open: undefined })
      expect({ c, r: await bash(c) }).toEqual({ c, r: undefined })
    }
    expect(await held(`python3 -c 'import os; os.system("git push origin main")'`, OPEN)).toBe('push main straight to GitHub')
    expect(await held(`python3 -c 'import os; os.system("${SYNC}/claude-sync pull")'`)).toMatch(/claude-sync pull/)
  })
  test('an admin merge written in inline code reaches the admin judge, and a cd in the code moves nothing after it', async () => {
    judged.length = 0
    expect(await admin(`python3 -c 'import subprocess; subprocess.run(["gh", "pr", "merge", "5", "--admin", "--squash"])'`)).toBeUndefined()
    expect(await admin(`python3 -c 'import os; os.system("cd ${OTHER} && git status")'; gh pr merge 5 --admin --squash`)).toBeUndefined()
    expect(judged).toEqual(['o/r', 'o/r'])
    expect(await held(`python3 -c 'import os; os.system("cd ${OTHER} && git status")'; gh pr merge 5 --squash`, night({ mayDeploy: ['other/x'] }, [{ repo: 'o/r', why: 'o/r is closed tonight' }]))).toBe('merge a PR')
  })
  test('behind a wrapper the reader does not look past, the bans, the admin judge and the lists all still see it', async () => {
    for (const w of WRAPPERS) {
      judged.length = 0
      expect({ w, r: await admin(`${w} gh pr merge 5 --admin --squash`) }).toEqual({ w, r: undefined })
      expect({ w, judged: [...judged] }).toEqual({ w, judged: ['o/r'] })
      expect({ w, r: await bash(`${w} gh pr merge 5 --admin --squash`) }).toEqual({ w, r: UNHELD })
      expect({ w, held: await held(`${w} gh pr merge 5 --squash`) }).toEqual({ w, held: 'merge a PR' })
      expect({ w, open: await held(`${w} gh pr merge 5 --squash`, OPEN) }).toEqual({ w, open: undefined })
      expect({ w, held: await held(`${w} gh workflow run deploy.yml`) }).toEqual({ w, held: 'run a workflow (gh workflow run)' })
      expect({ w, held: await held(`${w} git push origin main`, OPEN) }).toEqual({ w, held: 'push main straight to GitHub' })
      expect({ w, r: await bash(`${w} git push --force origin x`) }).toEqual({ w, r: 'force push' })
      expect({ w, r: await bash(`${w} wrangler delete`) }).toEqual({ w, r: 'delete with wrangler delete' })
      expect({ w, r: await bash(`${w} wrangler secret put NAME`) }).toEqual({ w, r: 'change a secret with wrangler secret put' })
    }
    expect(await held('noglob bash ~/.claude/hooks/lib/merge-when-ready.sh 5 --squash')).toMatch(/merge-when-ready\.sh/)
    expect(await held(`noglob python3 -c 'import subprocess; subprocess.run(["gh", "pr", "merge", "5", "--squash"])'`)).toBe('merge a PR')
    expect(await bash(`python3 -c 'import os; os.system("pnpm exec wrangler delete")'`)).toBe('delete with wrangler delete')
    expect(await bash(`chronic node -e 'require("child_process").execSync("npx wrangler@4 secret put NAME")'`)).toBe('change a secret with wrangler secret put')
    expect(await held('GH_REPO=o/r noglob gh pr merge 5 --squash', CLOSED, HOME)).toBe('merge a PR')
  })
  test('behind npx or bunx, written once or more than once, a gh command is judged as the gh command it is (#4925)', async () => {
    for (const w of ['npx', 'bunx', 'npx -y', 'npx npx', 'bunx bunx', 'npx bunx npx', 'bunx --bun npx -y']) {
      expect({ w, held: await held(`${w} gh pr merge 5 --squash`) }).toEqual({ w, held: 'merge a PR' })
      expect({ w, open: await held(`${w} gh pr merge 5 --squash`, OPEN) }).toEqual({ w, open: undefined })
      expect({ w, held: await held(`${w} gh workflow run deploy.yml`) }).toEqual({ w, held: 'run a workflow (gh workflow run)' })
      expect({ w, held: await held(`${w} gh run rerun 5`) }).toEqual({ w, held: 'rerun a workflow run (gh run rerun)' })
      expect({ w, r: await bash(`${w} gh pr merge 5 --admin --squash`) }).toEqual({ w, r: UNHELD })
    }
    for (const c of ['npx cowsay gh pr merge 5 --squash', 'npx npx cowsay gh workflow run deploy.yml', 'npm install gh', 'pnpm add -D gh']) expect({ c, held: await held(c) }).toEqual({ c, held: undefined })
  })
  test('a program fed by a quoted heredoc is not refused for a quote in its own text (#5195)', async () => {
    const c = `python3 - <<'PY'\ns = "it's here"\nopen('a.sh', 'w').write(s.replace("don't", ''))\nPY\ngrep -n here a.sh`
    expect(await bash(c)).toBeUndefined()
    expect(await held(c)).toBeUndefined()
    expect(await bash(`${c}\ngit push --force origin x`)).toBe('force push')
  })
  test('a command whose name starts with f is still found in inline code, a Python f string included', async () => {
    const code = (text: string) => `python3 -c 'import os; os.system(${text})'`
    expect(await bash(code('"fly scale count 0"'))).toBe('pause with fly scale count 0')
    expect(await bash(code('"flyctl apps destroy x"'))).toBe('delete with flyctl apps destroy')
    expect(await bash(code('"firebase hosting:disable"'))).toBe('pause with firebase hosting:disable')
    expect(await bash(code('f"wrangler delete {name}"'))).toBe('delete with wrangler delete')
    expect(await bash(code('"gha_gh issue delete 5 --yes"'))).toBe('run gh issue delete')
  })
  test('a branch deleted through the API is judged in the repository gh will reach, or refused when that cannot be told', async () => {
    const remove = 'gh api -X DELETE repos/{owner}/{repo}/git/refs/heads/shipped'
    const untold = 'delete the branch shipped, and whether its work is merged could not be told'
    expect(await bash(remove)).toBeUndefined()
    expect(await bash(`GH_REPO=x/y ${remove}`)).toBe(untold)
    expect(await bash(remove, WORKTREE, { ghHost: 'git.example.com' })).toBe(untold)
    expect(await bash(`${remove} --hostname git.example.com`)).toBe(untold)
    expect(await bash(remove, WORKTREE, { ghRepo: null })).toBe(untold)
    places.length = 0
    expect(await bash(remove, WORKTREE, { ghRepo: 'x/y' })).toBeUndefined()
    expect(places.map(at => at.repo)).toEqual(['x/y'])
  })
  test('inline code is read string by string, whatever follows the command, as one string or as a list', async () => {
    const py = (code: string) => `python3 -c '${code}'`
    const js = (code: string) => `node -e '${code}'`
    for (const c of [
      py('import subprocess; subprocess.run(["git", "push", "--force"], check=True)'),
      py('import subprocess; subprocess.run(["git", "push", "origin", branch, "--force"], cwd="x")'),
      py('import subprocess; subprocess.run("git push --force", shell=True)'),
      py('import subprocess; subprocess.run("git push --force origin x".split(), check=True)'),
      py('import os; os.system("make && git push -f")'),
      py('import os; os.system("rtk git push -f")'),
      py('import os; os.system("""\ncd x\ngit push -f\n""")'),
      js('require("child_process").execSync("git push --force", {stdio: "inherit"})'),
      js('require("child_process").spawnSync("git", ["push", "--force"], {stdio: "inherit"})'),
      js('require("child_process").execFileSync("git", ["push", "--force"])'),
      js('require("child_process").execSync(`git push --force`, {stdio: "inherit"})'),
    ])
      expect({ c, r: await bash(c) }).toEqual({ c, r: 'force push' })
    expect(await bash(py('import subprocess; subprocess.run("wrangler delete", shell=True)'))).toBe('delete with wrangler delete')
    expect(await bash(py('import os; os.system("FOO=1 wrangler delete")'))).toBe('delete with wrangler delete')
    expect(await held(py('import os; os.system("timeout 60 gh pr merge 5")'))).toBe('merge a PR')
    expect(await held(js('require("child_process").execFileSync("gh", ["pr", "merge", "5"])'))).toBe('merge a PR')
    expect(await bash(py('import subprocess; subprocess.run(["gh", "pr", "merge", "5", "--squash", "--admin"], check=True)'))).toBe(UNHELD)
    await passes([
      py('import subprocess; print("never git push --force here"); subprocess.run(["git", "status"], check=True)'),
      py('import subprocess; subprocess.run(["echo", "git", "push", "--force"])'),
      js('require("child_process").execFileSync("git", ["push", "-u", "origin", "feat"], {stdio: "inherit"})'),
    ])
  })
  test('a program run by a package manager is read, past the value of a flag', async () => {
    await refused([
      ['bun run wrangler delete', 'delete with wrangler delete'],
      ['uv run gh repo delete o/r --yes', 'run gh repo delete'],
      ['pnpm --filter web wrangler secret put X', 'change a secret with wrangler secret put'],
      ['yarn workspace web wrangler delete', 'delete with wrangler delete'],
    ])
    await passes(['npm run build', 'pnpm --filter web add wrangler', 'npm install wrangler'])
  })
  test('a gh call sent through the shared allowance helper is judged as that gh call', async () => {
    const through = (rest: string) => `bash -c 'source ~/.claude/hooks/lib/gh-allowance.sh && gha_gh ${rest}'`
    expect(await held(through('pr merge 5 --squash'))).toBe('merge a PR')
    expect(await held(through('pr merge 5 --squash'), OPEN)).toBeUndefined()
    expect(await bash(through('pr merge 5 --admin --squash'))).toMatch(/the line sources a file/)
    expect(await bash(through('issue delete 5 --yes'))).toBe('run gh issue delete')
    expect(await bash('. ~/.claude/hooks/lib/gh-allowance.sh; gha_gh secret set NAME --body x')).toBe('change a secret with gh secret set')
    expect(await bash('noglob gha_gh repo delete o/r --yes')).toBe('run gh repo delete')
    expect(await bash(through('issue list --repo o/r --state open --limit 1000 --json number,body > out.json'))).toBeUndefined()
    expect(await held(through('issue list --repo o/r'))).toBeUndefined()
  })
  test('nothing is refused merely for being wrapped, and a word that only names a tool runs nothing', async () => {
    const harmless = [
      'chronic gh pr view 5',
      'noglob git status',
      'op run -- wrangler whoami',
      'mise exec -- gh run rerun 5',
      'doppler run -- supabase status',
      'unbuffer git push -u origin feat',
      'script -q /dev/null gh pr create --title x --body y',
      'echo gh pr merge 5 --admin --squash',
      'printf "%s\\n" git push --force',
      'grep -rn gh pr merge src',
      'man git push',
      'which gh git wrangler',
      'command -v gh',
      'for t in gh git wrangler; do which $t; done',
      'brew install gh git',
      'npm install -g wrangler',
      'pnpm remove wrangler',
      'pnpm add -D wrangler vercel',
      'npm ls wrangler',
      'yarn add supabase',
      'mise use -g gh',
      'find . -name wrangler -exec rm {} +',
      'unbuffer tail -n 5 node_modules/wrangler/package.json',
      'chronic du -sh node_modules/vercel',
      'curl -sL -o /tmp/x.tgz https://example.com/vercel/vercel',
      'python3 tool.py vercel',
      'noglob python3 -c "print(1)"',
      'cat ./gh && ls bin/gh && chmod +x scripts/gh',
      'ls supabase functions',
    ]
    await passes(harmless)
    const WRAPPED_RERUN = 'mise exec -- gh run rerun 5'
    for (const c of harmless.filter(c => c !== WRAPPED_RERUN)) expect({ c, held: await held(c) }).toEqual({ c, held: undefined })
    expect(await held(WRAPPED_RERUN, OPEN)).toBeUndefined()
  })
  test('a wrapped rerun and a wrapped start of a listed workflow are the wrapped commands refused where the repository may not deploy, since each goes through there only as one plain command (#4919, #4925)', async () => {
    expect(await held('mise exec -- gh run rerun 5')).toBe('rerun a workflow run (gh run rerun)')
    expect(await held('gh run rerun 5')).toBeUndefined()
    const LISTED = night({ mergeOnly: [{ repo: 'o/r', mergeDeploys: false, nightWorkflows: ['visual.yml'] }] })
    expect(await held('mise exec -- gh workflow run visual.yml --ref fix-1', LISTED)).toBe('run a workflow (gh workflow run)')
    expect(await held('gh workflow run visual.yml --ref fix-1', LISTED)).toBeUndefined()
    expect(await held('mise exec -- gh run view 5', LISTED)).toBeUndefined()
  })
  test('a write to the default branch through the contents API is a push to it', async () => {
    const file = 'gh api -X PUT repos/o/r/contents/README.md -f message=x -f content=eA=='
    for (const c of [`${file} -f branch=main`, file, 'gh api -X DELETE repos/o/r/contents/README.md -f message=x -f sha=abc', 'gh api -X PUT repos/o/r/contents/README.md --input body.json', `${file} -f branch="$B"`]) {
      expect({ c, held: (await held(c)) !== undefined }).toEqual({ c, held: true })
      expect({ c, open: (await held(c, OPEN)) !== undefined }).toEqual({ c, open: true })
    }
    const elsewhere = [`${file} -f branch=feat`, 'gh api -X DELETE repos/o/r/contents/README.md -f message=x -f sha=abc -f branch=feat', 'gh api repos/o/r/contents/README.md']
    for (const c of elsewhere) expect({ c, held: await held(c) }).toEqual({ c, held: undefined })
    await passes(elsewhere)
  })
  test("claude-sync's installing and sending subcommands are deploys by the lists, as pull is, by any path to it", async () => {
    for (const sub of ['sync', 'apply-only', 'install-autosync', 'install-schedule', 'send', 'push'])
      for (const c of [
        `~/claude-config-sync/claude-sync ${sub}`,
        `bash ~/claude-config-sync/claude-sync ${sub}`,
        `cd ~/claude-config-sync && ./claude-sync ${sub}`,
        `claude-sync ${sub}`,
        `noglob ~/claude-config-sync/claude-sync ${sub}`,
        `bash -x ~/claude-config-sync/claude-sync ${sub}`,
        `zsh -e -o pipefail ~/claude-config-sync/claude-sync ${sub}`,
        `bash --norc -- ~/claude-config-sync/claude-sync ${sub}`,
      ])
        expect({ c, held: await held(c) }).toEqual({ c, held: `run claude-sync ${sub}, which installs or sends the config` })
    expect(await held('~/claude-config-sync/claude-sync sync', OPEN)).toBeUndefined()
    expect(await held('claude-sync sync', OPEN)).toBe('run claude-sync sync, which installs or sends the config')
    for (const c of ['~/claude-config-sync/claude-sync status', '~/claude-config-sync/claude-sync lesson L174', '~/claude-config-sync/claude-sync verify']) expect({ c, held: await held(c) }).toEqual({ c, held: undefined })
    await passes(['~/claude-config-sync/claude-sync sync', '~/claude-config-sync/claude-sync send'])
  })
})

describe('gaps in the four bans an independent review found (#4583)', () => {
  const gone = (t: string) => `use ${t}, which deletes or pauses something in an outside service`
  const secret = (t: string) => `use ${t}, which changes a password or a key`
  const CLOUDFLARE = 'mcp__plugin_cloudflare_cloudflare-api__execute'
  test('1. a post to a webhook kept in a variable, and a patch sent by mail', async () => {
    await refused([
      [`curl -X POST -H 'Content-type: application/json' --data '{"text":"hi"}' "$SLACK_WEBHOOK_URL"`, 'send a message with curl'],
      ['curl -d @body.json "${DISCORD_WEBHOOK}"', 'send a message with curl'],
      ['git send-email --to a@example.com 0001.patch', 'send a message with git send-email'],
    ])
    await passes(['curl -s -H "X-Hook: $WEBHOOK_SECRET" http://localhost:8787/hook -d @body.json', 'curl -s "$WEBHOOK_URL/health"', 'git send-email --dry-run --to a@example.com 0001.patch', 'git format-patch -1'])
  })
  test('2. a force push made by gh', async () => {
    await refused([
      ['gh pr update-branch 5 --rebase', /^force push/],
      ['gh repo sync o/fork --force', /^force push/],
    ])
    await passes(['gh pr update-branch 5', 'gh repo sync o/fork'])
  })
  test('2. a branch delete names the remote it is pushed to, and a tag is no branch', async () => {
    places.length = 0
    await bash('git push https://github.com/o/other.git --delete wip')
    await bash('git push upstream :wip')
    expect(places.map(p => p.to)).toEqual(['https://github.com/o/other.git', 'upstream'])
    await passes(['git push origin :refs/tags/v1', 'git push origin --delete refs/tags/v1'])
    await refused([['git push origin :refs/tags/v1 :wip', 'delete the branch wip, whose work is not merged']])
  })
  test('3. a secret written through a package runner, kubectl, a parameter store or code', async () => {
    await refused([
      ['npx wrangler@4 secret put NAME', 'change a secret with wrangler secret put'],
      ['pnpm exec wrangler secret put NAME', 'change a secret with wrangler secret put'],
      ['yarn wrangler secret bulk f.json', 'change a secret with wrangler secret bulk'],
      ['kubectl create secret generic x --from-literal=a=b', 'change a secret with kubectl create secret'],
      ['aws ssm put-parameter --name x --value y --type SecureString', 'change a secret with aws ssm put-parameter'],
      ['firebase functions:secrets:set X', 'change a secret with firebase functions:secrets:set'],
    ])
    expect(await tool(CLOUDFLARE, { code: 'await api.put("/accounts/a/workers/scripts/s/secrets", body)' })).toBe(secret(CLOUDFLARE))
    expect(await tool(CLOUDFLARE, { code: 'await api.put("/accounts/a/workers/scripts/s/settings", body)' })).toBeUndefined()
    await passes(['aws ssm put-parameter --name x --value y --type String', 'kubectl get secret x', 'kubectl create configmap x --from-literal=a=b', 'firebase functions:secrets:access X'])
  })
  test('4. a merge sent to the GitHub API by curl or wget', async () => {
    await refused([
      ['curl -X PUT -H "Authorization: Bearer $GH_BEARER" https://api.github.com/repos/o/r/pulls/5/merge', /not held to green checks/],
      [`curl -X POST https://api.github.com/repos/o/r/merges -d '{"base":"main","head":"feat"}'`, /not held to green checks/],
      ['wget --method=PUT https://api.github.com/repos/o/r/pulls/5/merge', /not held to green checks/],
    ])
    await passes(['curl -s https://api.github.com/repos/o/r/pulls/5/merge', 'curl -s https://api.github.com/repos/o/r/pulls/5'])
  })
  test("4. a pause carried in a connector tool's input, and a delete written as a call in code", async () => {
    for (const [t, input] of [
      ['mcp__betterstack__update_monitor', { id: '1', paused: true }],
      ['mcp__betterstack__update_heartbeat', { id: '1', paused: 'true' }],
      ['mcp__monitors__update_check', { id: '1', check: { is_paused: true } }],
      ['mcp__claude_ai_Supabase__update_project', { id: 'p', archived: true }],
      [CLOUDFLARE, { code: 'await api.delete("/zones/z/dns_records/r")' }],
    ] as [string, Record<string, unknown>][])
      expect({ t, r: await tool(t, input) }).toEqual({ t, r: gone(t) })
    for (const [t, input] of [
      ['mcp__betterstack__update_monitor', { id: '1', paused: false }],
      ['mcp__betterstack__update_monitor', { id: '1', name: 'paused' }],
      [CLOUDFLARE, { code: 'const seen = new Map(); seen.delete("a"); return await api.get("/zones")' }],
    ] as [string, Record<string, unknown>][])
      expect({ t, r: await tool(t, input) }).toEqual({ t, r: undefined })
    expect(connectorBan('mcp__betterstack__monitors', { paused: true })).toBeUndefined()
  })
  test('4. a service tool run by a package runner, and the verbs that stop or empty a service', async () => {
    await refused([
      ['npx wrangler@latest delete', 'delete with wrangler delete'],
      ['pnpm wrangler delete', 'delete with wrangler delete'],
      ['pnpm dlx wrangler delete', 'delete with wrangler delete'],
      ['pnpm exec wrangler delete', 'delete with wrangler delete'],
      ['yarn wrangler delete', 'delete with wrangler delete'],
      ['npm exec -- wrangler delete', 'delete with wrangler delete'],
      ['pnpm --filter web exec wrangler delete', 'delete with wrangler delete'],
      ['aws ec2 terminate-instances --instance-ids i-1', 'delete with aws ec2 terminate-instances'],
      ['aws rds stop-db-instance --db-instance-identifier x', 'pause with aws rds stop-db-instance'],
      ['aws s3 sync . s3://b --delete', 'delete with aws s3 sync --delete'],
      ['gcloud compute instances stop x', 'pause with gcloud compute instances stop'],
      ['az vm deallocate -n x', 'pause with az vm deallocate'],
      ['fly scale count 0', 'pause with fly scale count 0'],
      ['fly machine stop abc', 'pause with fly machine stop'],
      ['heroku ps:scale web=0', 'pause with heroku ps:scale'],
      ['heroku maintenance:on', 'pause with heroku maintenance:on'],
      ['kubectl scale deploy x --replicas=0', 'pause with kubectl scale --replicas=0'],
      ['terraform apply -destroy -auto-approve', 'delete with terraform apply -destroy'],
      ['pulumi down --yes', 'delete with pulumi down'],
      ['firebase hosting:disable', 'pause with firebase hosting:disable'],
      ['railway down', 'delete with railway down'],
      ['curl -X POST https://api.vercel.com/v1/projects/x/pause', 'pause with curl'],
    ])
    await passes([
      'npx wrangler@latest deploy --dry-run',
      'aws ec2 describe-instances',
      'aws s3 sync . s3://b',
      'gcloud compute instances list',
      'fly scale count 2',
      'fly machine list',
      'heroku ps:scale web=2',
      'heroku maintenance:off',
      'kubectl scale deploy x --replicas=3',
      'terraform apply -auto-approve',
      'terraform plan -destroy',
      'pulumi up --yes',
      'railway up',
      'curl https://api.vercel.com/v1/projects/x/pause',
    ])
  })
})

describe('one rule for an act, whichever route sends it (review of #4583)', () => {
  const API = 'https://api.github.com'
  const both = async (method: string, path: string, body: Record<string, unknown> | undefined) => {
    const fields = Object.entries(body ?? {}).map(([k, v]) => `-f '${k}=${typeof v === 'string' ? v : JSON.stringify(v)}'`).join(' ')
    const json = body === undefined ? '' : ` -d '${JSON.stringify(body)}'`
    const asGh = await bash(`gh api -X ${method} ${path} ${fields}`)
    for (const c of [`curl -s -X ${method} -H "Authorization: Bearer $T" ${API}/${path}${json}`, `curl -sX${method}${json} --url ${API}/${path}`, `wget --method=${method} ${API}/${path}${json.replace(' -d ', ' --body-data=')}`, `noglob curl -X ${method} ${API}/${path}${json}`])
      expect({ c, r: await bash(c) }).toEqual({ c, r: asGh })
    return asGh
  }
  test('a write to the GitHub API by curl or wget gets the answer gh api gets', async () => {
    expect(await both('PATCH', 'repos/o/r/git/refs/heads/x', { sha: 'a', force: true })).toBe('force push')
    expect(await both('PUT', 'repos/o/r/actions/secrets/X', { encrypted_value: 'x' })).toBe('change a secret through the GitHub API')
    expect(await both('POST', 'repos/o/r/statuses/abc', { state: 'success' })).toMatch(/which green checks rest on/)
    expect(await both('PUT', 'repos/o/r/branches/main/protection', { enforce_admins: false })).toMatch(/which green checks rest on/)
    expect(await both('PATCH', 'repos/o/r', { archived: true })).toMatch(/^call the GitHub API to PATCH/)
    expect(await both('DELETE', 'repos/o/r/git/refs/heads/wip', undefined)).toBe('delete the branch wip, whose work is not merged')
    expect(await both('POST', 'graphql', { query: 'mutation { deleteIssue(input: {issueId: "x"}) { clientMutationId } }' })).toBe('call the GitHub API to run deleteIssue')
    expect(await both('DELETE', 'repos/o/r/git/refs/heads/shipped', undefined)).toBeUndefined()
    expect(await both('DELETE', 'repos/o/r/issues/5/labels/bug', undefined)).toBeUndefined()
    expect(await both('POST', 'repos/o/r/issues/5/labels', { labels: ['bug'] })).toBeUndefined()
    expect(await both('POST', 'graphql', { query: 'query { viewer { login } }' })).toBeUndefined()
    await refused([[`curl -d @query.json ${API}/graphql`, /could not be read/], [`curl -X DELETE ${API}/repos/o/r/git/refs/heads/shipped https://api.example.com/things/5`, 'delete with curl']])
    await passes([`curl -s ${API}/graphql`, `curl -s ${API}/repos/o/r > /tmp/r.json`, 'curl -X DELETE http://localhost:3000/x > /dev/null 2>&1'])
  })
  test('a commit to the default branch, and a merge, sent by curl are held to the lists as gh api is', async () => {
    const body = `-d '{"message":"m","content":"eA=="}'`
    expect(await held(`curl -X PUT ${API}/repos/o/r/contents/a.txt ${body}`)).toBe('commit a file to the default branch through the GitHub API')
    expect(await held(`curl -X PATCH ${API}/repos/o/r/git/refs/heads/main -d '{"sha":"a"}'`)).toBe('move main through the GitHub API')
    expect(await held(`curl -X POST ${API}/repos/o/r/actions/workflows/x.yml/dispatches -d '{"ref":"main"}'`)).toMatch(/start a workflow/)
    expect(await held(`curl -X PUT ${API}/repos/o/r/contents/a.txt -d '{"message":"m","content":"eA==","branch":"topic"}'`)).toBeUndefined()
  })
  test('text sent literally is never run again as a command when it is read a second time', async () => {
    const said = 'use `git push --force` or $(gh secret set X)'
    await passes([
      `curl -X POST ${API}/repos/o/r/issues/5/comments -d '${JSON.stringify({ body: said })}'`,
      `noglob gh issue comment 5 --body '${said}'`,
      `python3 -c 'import subprocess; subprocess.run(["gh", "issue", "comment", "5", "--body", "${said}"])'`,
    ])
    await refused([
      [`noglob bash -c '$(git push --force)'`, /^force push$/],
      ['noglob gh issue comment 5 --body "$(gh secret set X)"', /^change a secret/],
    ])
  })
  test('a list of separate commands in code is read one by one, whatever the first one is', () =>
    refused([
      [`python3 -c 'import os\nfor c in ["./build.sh", "wrangler delete"]: os.system(c)'`, /^delete with wrangler delete/],
      [`python3 -c 'import os\nfor c in ["bash", "git push --force"]: os.system(c)'`, /^force push$/],
    ]))
  test("wget's own short flags are not curl's", () =>
    passes(['wget -d https://api.mailgun.net/v3/x/events', `wget -d ${API}/graphql`, 'wget -F https://api.resend.com/emails/abc', 'wget -X /private https://api.example.com/things']))
  test('stopping something on this Mac is not pausing an outside service', async () => {
    for (const t of ['mcp__Claude_Preview__preview_stop', 'mcp__Claude_Browser__stop_recording', 'mcp__computer-use__stop_recording', 'mcp__plugin_playwright_playwright__browser_stop']) expect({ t, r: await tool(t) }).toEqual({ t, r: undefined })
  })
  test('the verbs that delete or pause are the same for a connector and a command line tool', async () => {
    const gone = (t: string) => `use ${t}, which deletes or pauses something in an outside service`
    for (const verb of ['disable', 'deactivate', 'suspend', 'pause', 'delete', 'remove', 'archive', 'purge', 'uninstall']) {
      const t = `mcp__monitors__${verb}_check`
      expect({ t, r: await tool(t, { id: '1' }) }).toEqual({ t, r: gone(t) })
      expect(await bash(`gcloud checks ${verb} x`)).toMatch(/^(?:delete|pause) with gcloud checks/)
    }
    for (const t of ['mcp__cloud__stop_instance', 'mcp__cloud__terminate_instance', 'mcp__betterstack__stop_server']) expect({ t, r: await tool(t, { id: '1' }) }).toEqual({ t, r: gone(t) })
    for (const t of ['mcp__monitors__list_disabled', 'mcp__monitors__enable_check', 'mcp__stopwatch__create_timer']) expect({ t, r: await tool(t) }).toEqual({ t, r: undefined })
    await refused([['gcloud services disable x.googleapis.com', 'pause with gcloud services disable'], ['aws events disable-rule --name x', 'pause with aws events disable-rule'], ['fly machine suspend abc', 'pause with fly machine suspend']])
    await passes(['gcloud services enable x.googleapis.com', 'aws events enable-rule --name x', 'supabase stop'])
  })
  test("a tool's verb is never taken for its server's name", async () => {
    for (const t of ['mcp__claude_ai_Resend__send_email', 'mcp__sendgrid__send_mail', 'mcp__inviter__invite_user']) expect({ t, r: await tool(t) }).toEqual({ t, r: `use ${t}, which reaches people` })
    expect(await tool('mcp__claude_ai_Slack__slack_send_message_draft')).toBeUndefined()
    expect(await tool('mcp__claude_ai_Slack__slack_send_message')).toMatch(/which reaches people$/)
  })
  test('every claude-sync subcommand that installs or sends is held to the live sync clone, as pull is', async () => {
    for (const sub of ['pull', 'sync', 'apply-only', 'install-autosync', 'install-schedule', 'send', 'push']) {
      expect(await bash(`~/claude-config-sync/claude-sync ${sub}`)).toBeUndefined()
      expect(await bash(`./claude-sync ${sub}`)).toBe(`run claude-sync ${sub} from a copy other than the live sync clone, ~/claude-config-sync`)
      expect(await bash(`SYNC_REPO=/x ~/claude-config-sync/claude-sync ${sub}`)).toBe(`run claude-sync ${sub} with its environment changed, so what it installs or sends cannot be told`)
      expect(await bash(`bash ./other.sh ~/claude-config-sync/claude-sync ${sub}`)).toBe(`run claude-sync ${sub} through a shell whose options or script could not be read`)
    }
    await passes(['./claude-sync status', 'claude-sync lesson L174'])
    await passes(['~/claude-config-sync/claude-sync pull > /tmp/pull.txt 2>&1; echo exit=$?', '~/claude-config-sync/claude-sync pull; rc=$?; echo "rc=$rc"'])
    for (const c of ['path=(/x $path); ~/claude-config-sync/claude-sync pull', 'PATH=/x:$PATH ~/claude-config-sync/claude-sync pull']) expect(await bash(c)).toMatch(/with its environment changed/)
  })
})

describe('false refusals the review found, now let through (#4583)', () => {
  test('settings kept on this Mac, a rerun, a tag, reads of a message service, this Mac itself and a database row', () =>
    passes([
      'wrangler kv key put K v --binding B',
      'gcloud config set project p',
      'sf config set target-org x',
      'sfdx config:set defaultusername=x',
      'kubectl config delete-context x',
      'gh api -X POST repos/o/r/check-suites/5/rerequest',
      'gh api -X POST repos/o/r/check-runs/5/rerequest',
      'curl -s "https://slack.com/api/conversations.history?channel=C" -H "Authorization: Bearer $T"',
      'curl -s https://slack.com/api/conversations.list -H "Authorization: Bearer $T"',
      'curl -s https://api.resend.com/emails/abc -H "Authorization: Bearer $K"',
      'wget -T 10 -q -O - https://api.resend.com/emails/abc',
      'curl -s -G -d limit=5 https://api.mailgun.net/v3/example.com/events',
      'curl -X DELETE http://0.0.0.0:8787/x',
      'gh auth setup-git',
      'curl -X DELETE "https://abc.supabase.co/rest/v1/t?id=eq.1" -H "apikey: $KEY"',
    ]))
  test('what stands beside each of them is still refused', () =>
    refused([
      ['wrangler kv key delete K --binding B', 'delete with wrangler kv key delete'],
      ['gcloud secrets create x --data-file=-', 'change a secret with gcloud secrets create'],
      ['kubectl delete pod x', 'delete with kubectl delete'],
      ['gh api -X PATCH repos/o/r/check-runs/5 -f conclusion=success', /which green checks rest on/],
      ['curl -X POST https://slack.com/api/chat.postMessage -d text=hi', 'send a message with curl'],
      ['curl -X POST https://api.resend.com/emails -d @mail.json', 'send a message with curl'],
      ['curl -X DELETE https://abc.supabase.co/auth/v1/admin/users/1', 'delete with curl'],
      ['gh auth login', 'change a secret with gh auth login'],
    ]))
})

const ONLY_COPY = (branch: string) => `delete the branch ${branch}, whose last commit is on no other branch that stays`
const UNMERGED = (branch: string) => `delete the branch ${branch}, whose work is not merged`
const FED = (sub: string) => `run git ${sub} with words xargs or find hands it, which may delete or overwrite a branch`

describe("a reviewer's throwaway branch goes overnight once no commit is lost with it (#4465)", () => {
  test('one whose last commit is on a branch that stays is deleted, by every local spelling', () =>
    passes([
      'git branch -D review/5-1-throwaway',
      'git branch -d review/5-throwaway review/5-shots-throwaway',
      'git branch --delete --force review/5-2-throwaway',
      'git update-ref -d refs/heads/review/5-1-throwaway',
      `git -C ${REPO} branch -D review/5-1-throwaway`,
      'git branch -D review/8-throwaway 2>&1',
      'git branch -D shipped review/5-1-throwaway',
    ]))

  test('a branch holding a commit found on no other branch is never deleted', () =>
    refused([
      ['git branch -D review/10-throwaway', ONLY_COPY('review/10-throwaway')],
      ['git branch -d review/10-throwaway', ONLY_COPY('review/10-throwaway')],
      ['git update-ref -d refs/heads/review/10-throwaway', ONLY_COPY('review/10-throwaway')],
      ['git branch -D review/5-1-throwaway review/10-throwaway', ONLY_COPY('review/10-throwaway')],
    ]))

  test('two review branches holding the same commit and deleted together are refused, in one command or across one call, and either goes alone', async () => {
    await refused([
      ['git branch -D review/7-a-throwaway review/7-b-throwaway', ONLY_COPY('review/7-a-throwaway')],
      ['git branch -D review/7-a-throwaway && git branch -D review/7-b-throwaway', ONLY_COPY('review/7-a-throwaway')],
      ['git branch -D review/7-b-throwaway; git update-ref -d refs/heads/review/7-a-throwaway', ONLY_COPY('review/7-b-throwaway')],
      [`git branch -D review/7-a-throwaway\ngit -C ${REPO} branch -d review/7-b-throwaway`, ONLY_COPY('review/7-a-throwaway')],
      [`sh -c 'git branch -D review/7-a-throwaway' && git branch -D review/7-b-throwaway`, UNMERGED('review/7-a-throwaway')],
    ])
    await passes(['git branch -D review/7-a-throwaway', 'git branch -D review/7-b-throwaway'])
  })

  test('the branch that holds its commit going in the same call leaves it the only copy', async () => {
    await refused([
      ['git branch -D shipped review/8-throwaway', ONLY_COPY('review/8-throwaway')],
      ['git branch -D review/8-throwaway && git branch -D shipped', ONLY_COPY('review/8-throwaway')],
      ['git update-ref -d refs/heads/shipped; git branch -D review/8-throwaway', ONLY_COPY('review/8-throwaway')],
    ])
    await passes(['git branch -D review/8-throwaway', 'git branch -D review/8-throwaway && git branch -D also-shipped'])
  })

  test('one a worktree still has checked out is refused, in words that say so', () =>
    refused([['git branch -D review/9-throwaway', 'delete the branch review/9-throwaway, which a worktree still has checked out']]))

  test('when git cannot answer, it is refused unless its work is merged, as any branch is', async () => {
    await refused([
      ['git branch -D review/13-throwaway', UNMERGED('review/13-throwaway')],
      ['git branch -D review/11-throwaway', 'delete the branch review/11-throwaway, and whether its work is merged could not be told'],
    ])
    await passes(['git branch -D review/12-throwaway'])
  })

  test('one whose work is merged goes as any merged branch does, checked out or the only copy of its commit', () =>
    passes(['git branch -D review/14-throwaway', 'git branch -D review/15-throwaway', 'git update-ref -d refs/heads/review/14-throwaway', 'git branch -D review/15-throwaway review/14-throwaway']))

  test('a name the command does not spell, or a repository named apart from the folder, is never asked about', async () => {
    spared.length = 0
    await refused([
      ['git branch -D "review/$N-throwaway"', /could not be told/],
      ['git branch -D review/*-throwaway', /could not be told/],
      [`git --git-dir=${REPO}/.git branch -D review/5-1-throwaway`, UNMERGED('review/5-1-throwaway')],
    ])
    expect(spared).toEqual([])
  })

  test('a branch on GitHub is not deleted by this route', async () => {
    spared.length = 0
    await refused([
      ['git push origin --delete review/5-1-throwaway', UNMERGED('review/5-1-throwaway')],
      ['git push origin :review/5-1-throwaway', UNMERGED('review/5-1-throwaway')],
      ['git push origin :refs/heads/review/5-1-throwaway', UNMERGED('review/5-1-throwaway')],
      ['gh api -X DELETE repos/o/r/git/refs/heads/review/5-1-throwaway', UNMERGED('review/5-1-throwaway')],
    ])
    expect(spared).toEqual([])
  })

  test('every other branch delete is judged exactly as before: only a name beginning review/ and ending -throwaway is asked about', async () => {
    spared.length = 0
    const others = ['wip', 'review/5-1', 'throwaway', 'review-5-throwaway', 'reviews/5-throwaway', 'my/review/5-throwaway', 'review/5-throwaway-kept', 'Review/5-throwaway', 'review/5-Throwaway', 'review/5throwaway']
    await refused(others.map((b): [string, string] => [`git branch -D ${b}`, UNMERGED(b)]))
    await refused(others.map((b): [string, string] => [`git update-ref -d refs/heads/${b}`, UNMERGED(b)]))
    await passes(['git branch -D -r origin/review/5-1-throwaway', 'git branch -D shipped'])
    expect(spared).toEqual([])
  })

  test('git is asked in the folder the command runs in, about every local branch the call deletes', async () => {
    spared.length = 0
    await bash(`git branch -D shipped && git -C ${REPO} branch -d review/5-1-throwaway review/5-2-throwaway; git update-ref -d refs/heads/also-shipped`)
    const gone = ['shipped', 'review/5-1-throwaway', 'review/5-2-throwaway', 'also-shipped']
    expect(spared).toEqual([
      { dir: REPO, branch: 'review/5-1-throwaway', gone },
      { dir: REPO, branch: 'review/5-2-throwaway', gone },
    ])
  })

  const DELETE = 'git branch -D review/5-1-throwaway'
  test('any other git command in the same call turns the route off: the branch is never asked about and is judged as before', async () => {
    spared.length = 0
    const beside = [
      `git fetch --prune && ${DELETE}`,
      `git fetch -p origin; ${DELETE}`,
      `git fetch origin && ${DELETE}`,
      `git pull --prune && ${DELETE}`,
      `git remote prune origin && ${DELETE}`,
      `git remote remove origin && ${DELETE}`,
      `git reset --hard HEAD~1 && ${DELETE}`,
      `git -C ${REPO} reset --hard HEAD~1; ${DELETE}`,
      `git rebase main && ${DELETE}`,
      `git commit --amend --no-edit && ${DELETE}`,
      `git merge --abort; ${DELETE}`,
      `git stash drop; ${DELETE}`,
      `git gc --prune=now && ${DELETE}`,
      `git frobnicate && ${DELETE}`,
      `git branch -f feature main && ${DELETE}`,
      `git branch -m feature renamed && ${DELETE}`,
      `git branch another && ${DELETE}`,
      `git branch --list -f feature main && ${DELETE}`,
      `git branch --show-current && ${DELETE}`,
      `git branch --merged main; ${DELETE}`,
      `git branch --contains HEAD; ${DELETE}`,
      `git branch --format='%(refname)' && ${DELETE}`,
      `${DELETE} && git branch -rd origin/feature`,
      `${DELETE} && git branch -d -r origin/feature`,
      `${DELETE} && git branch -D --remotes origin/feature`,
      `${DELETE} && git update-ref -d refs/remotes/origin/feature`,
      `${DELETE} && git update-ref -d HEAD`,
      `git update-ref refs/heads/feature main && ${DELETE}`,
      `git update-ref -d refs/heads/shipped refs/remotes/origin/feature; ${DELETE}`,
      `${DELETE}; printf 'delete refs/heads/feature\\n' | git update-ref --stdin`,
      `git switch review/5-1-throwaway && git commit -qam probe && git switch - && ${DELETE}`,
      `git worktree add ${HOME}/rw review/5-1-throwaway && git -C ${HOME}/rw commit -qam probe && git worktree remove ${HOME}/rw && ${DELETE}`,
      `git worktree move ${HOME}/rw ${HOME}/rw2 && ${DELETE}`,
      `git branch -f review/5-1-throwaway HEAD && ${DELETE}`,
      `git push . HEAD:refs/heads/review/5-1-throwaway && ${DELETE}`,
      `sh -c 'git fetch --prune' && ${DELETE}`,
      `${DELETE}; bash -c "git reset --hard HEAD~1"`,
      `git update-ref -d refs/heads/review/5-1-throwaway && git fetch --prune`,
    ]
    await refused(beside.map((c): [string, string] => [c, UNMERGED('review/5-1-throwaway')]))
    await refused([[`git branch -M other feature && ${DELETE}`, 'replace the branch feature, whose work is not merged']])
    expect(spared).toEqual([])
  })

  test('a plain cleanup call reads as it did: a read, a listing, a worktree removed or pruned, and other local deletes leave the route on', async () => {
    const cleanups = [
      `git worktree remove ${HOME}/wt-review && ${DELETE}`,
      `git worktree remove --force ${HOME}/wt-review; ${DELETE}`,
      `git worktree prune && ${DELETE}`,
      `git worktree list --porcelain; ${DELETE}; git branch --list 'review/*'`,
      `git status --short && ${DELETE} && git branch -vv`,
      `git log --oneline -3 review/5-1-throwaway; git rev-parse review/5-1-throwaway; ${DELETE}`,
      `git for-each-ref refs/heads/review && git branch -d review/5-1-throwaway review/5-2-throwaway`,
      `${DELETE} && git update-ref -d refs/heads/review/5-2-throwaway`,
      `git branch -D shipped; ${DELETE}`,
      `${DELETE}; git branch; git branch -a; git branch -r -v`,
      `cd ${REPO} && ${DELETE}`,
      `echo cleaning; ${DELETE} 2>&1`,
    ]
    for (const c of cleanups) {
      spared.length = 0
      expect({ c, r: await bash(c) }).toEqual({ c, r: undefined })
      expect({ c, asked: spared.map(s => s.branch).includes('review/5-1-throwaway') }).toEqual({ c, asked: true })
    }
    await refused([
      [`git worktree prune && git branch -D review/10-throwaway`, ONLY_COPY('review/10-throwaway')],
      [`git status; git branch -D review/7-a-throwaway; git branch -D review/7-b-throwaway`, ONLY_COPY('review/7-a-throwaway')],
      [`git worktree remove ${HOME}/wt-review && git branch -D review/9-throwaway`, 'delete the branch review/9-throwaway, which a worktree still has checked out'],
    ])
  })

  const UNNAMED = 'delete branches the command does not name, and whether their work is merged could not be told'
  test('a git command xargs or find hands its words turns the route off for the whole call, whatever the command is', async () => {
    spared.length = 0
    await refused([
      [`echo HEAD | xargs git log --oneline; ${DELETE}`, UNMERGED('review/5-1-throwaway')],
      [`echo x | xargs git status && ${DELETE}`, UNMERGED('review/5-1-throwaway')],
      [`${DELETE}; git for-each-ref --format='%(refname)' | xargs -n1 git rev-parse`, UNMERGED('review/5-1-throwaway')],
      [`echo x | xargs git worktree prune; ${DELETE}`, UNMERGED('review/5-1-throwaway')],
      [`find . -maxdepth 0 -exec git status {} + ; ${DELETE}`, UNMERGED('review/5-1-throwaway')],
      [`sh -c 'echo x | xargs git status' && ${DELETE}`, UNMERGED('review/5-1-throwaway')],
    ])
    expect(spared).toEqual([])
  })

  test('a local branch delete that gets names from outside its own words (xargs, find, standard input, HEAD) is refused as one that does not name its branches, merged names and review names alike', async () => {
    spared.length = 0
    await refused([
      ['echo feature | xargs git branch -D review/8-throwaway', UNNAMED],
      ['echo feature | xargs rtk git branch -D review/8-throwaway', UNNAMED],
      ['echo feature | xargs git branch -D review/5-1-throwaway', UNNAMED],
      ['echo feature | xargs git branch -D shipped', UNNAMED],
      ['echo feature | xargs -n1 git branch -d shipped also-shipped', UNNAMED],
      ['git branch --merged | xargs git branch -d', UNNAMED],
      ['echo refs/heads/feature | xargs git update-ref -d', UNNAMED],
      ['echo x | xargs git update-ref -d refs/heads/shipped', UNNAMED],
      ['echo refs/heads/feature | xargs git update-ref -d refs/tags/v1', UNNAMED],
      [`sh -c 'echo feature | xargs git branch -D shipped'`, UNNAMED],
      ['find . -maxdepth 0 -exec git branch -D shipped {} +', UNNAMED],
      ['git branch -D shipped; echo feature | xargs git branch -D also-shipped', UNNAMED],
      [`printf 'delete refs/heads/feature\\n' | git update-ref --stdin`, UNNAMED],
      ['git update-ref --stdin -z < deletes.txt', UNNAMED],
      ['git update-ref -d --stdin', UNNAMED],
      ['git update-ref -d HEAD', UNNAMED],
      ['git update-ref -m cleanup -d HEAD', UNNAMED],
      [`git update-ref -d HEAD; ${DELETE}`, UNNAMED],
    ])
    expect(spared).toEqual([])
    await refused([
      ['git branch -D @{-1}', 'delete the branch @{-1}, and whether its work is merged could not be told'],
      ['git branch -D review/8-throwaway @{-1}', 'delete the branch @{-1}, and whether its work is merged could not be told'],
      ['git branch -D @{-1}; git branch -D review/8-throwaway', 'delete the branch @{-1}, and whether its work is merged could not be told'],
      ['git branch -D $(git branch --merged)', 'delete the branch $(git branch --merged), and whether its work is merged could not be told'],
    ])
    await passes(['echo x | xargs git branch --list', 'echo origin/x | xargs git branch -dr', 'echo x | xargs echo git branch -D shipped', 'git branch -D shipped also-shipped', 'git update-ref -d refs/tags/v1'])
  })

  const REVIEW_8 = 'git branch -D review/8-throwaway'
  test('the route is on only when every program in the call is on the short list: inline code, a wrapper, a runner, a shell string or any other program beside the delete turns it off', async () => {
    spared.length = 0
    const off = [
      `python3 -c 'import subprocess; subprocess.run(["git", "branch", "-D", "review/8-throwaway"] + names)'`,
      `python3 -c 'import os; os.system("git branch -D review/8-throwaway " + name)'`,
      `python3 - <<'EOF'\nimport subprocess\nsubprocess.run(["git", "branch", "-D", "review/8-throwaway"] + names)\nEOF`,
      `node -e 'require("child_process").execSync("git branch -D review/8-throwaway " + n)'`,
      `perl -e 'system("git branch -D review/8-throwaway")'`,
      `ruby -e 'system("git branch -D review/8-throwaway #{n}")'`,
      `bash -c '${REVIEW_8}'`,
      `sh -c '${REVIEW_8}'`,
      `eval '${REVIEW_8}'`,
      `chronic ${REVIEW_8}`,
      `frobnicate ${REVIEW_8}`,
      `noglob ${REVIEW_8}`,
      `timeout 5 ${REVIEW_8}`,
      `env ${REVIEW_8}`,
      `sudo ${REVIEW_8}`,
      `rtk proxy ${REVIEW_8}`,
      `rtk proxy '${REVIEW_8}'`,
      `rtk err ${REVIEW_8}`,
      `rtk summary ${REVIEW_8}`,
      `rtk chronic ${REVIEW_8}`,
      `chronic rtk ${REVIEW_8}`,
      `rtk ls; rtk ${REVIEW_8}`,
      `rtk git fetch --prune; rtk ${REVIEW_8}`,
      `command ${REVIEW_8}`,
      `nice ${REVIEW_8}`,
      `rtk proxy 'git status'; ${REVIEW_8}`,
      `time ${REVIEW_8}`,
      `echo x | xargs git status; ${REVIEW_8}`,
      `$CMD ${REVIEW_8}`,
      `$CMD; ${REVIEW_8}`,
      `"$TOOL" x; ${REVIEW_8}`,
      `./cleanup.sh; ${REVIEW_8}`,
      `rm .git/refs/heads/shipped; ${REVIEW_8}`,
      `make clean; ${REVIEW_8}`,
      `ls; ${REVIEW_8}`,
      `gh pr list; ${REVIEW_8}`,
      `cat notes.txt | head -3; ${REVIEW_8}`,
      `echo x | tee log.txt; ${REVIEW_8}`,
      `echo $(frobnicate); ${REVIEW_8}`,
      `B=$(frobnicate); ${REVIEW_8}`,
      `source ./x.sh; ${REVIEW_8}`,
      `alias g=git; ${REVIEW_8}`,
      `trap '${REVIEW_8}' EXIT`,
      `/tmp/bin/echo hi; ${REVIEW_8}`,
      `sort -o .git/refs/heads/shipped names; ${REVIEW_8}`,
      `sort --output=.git/refs/heads/shipped names; ${REVIEW_8}`,
      `sort --out=.git/refs/heads/shipped names; ${REVIEW_8}`,
      `sort --o .git/refs/heads/shipped names; ${REVIEW_8}`,
      `git branch | sort -uo .git/refs/heads/shipped; ${REVIEW_8}`,
      `sh -c 'git status' && ${REVIEW_8}`,
      `${REVIEW_8}; sh -c 'echo done'`,
      `{ ${REVIEW_8}; }`,
      `if git rev-parse -q --verify review/8-throwaway; then ${REVIEW_8}; fi`,
      `echo feature | xargs chronic ${REVIEW_8}`,
      `echo feature | xargs op run -- ${REVIEW_8}`,
      `echo feature | xargs mise exec -- ${REVIEW_8}`,
      `echo feature | parallel ${REVIEW_8}`,
      `echo feature | /usr/bin/xargs chronic ${REVIEW_8}`,
      `echo feature | gxargs chronic ${REVIEW_8}`,
      `echo feature | "xargs" chronic ${REVIEW_8}`,
      `echo feature | xa""rgs chronic ${REVIEW_8}`,
      `echo feature | x\\args chronic ${REVIEW_8}`,
      `echo feature | xar\\\ngs chronic ${REVIEW_8}`,
      'echo feature | xargs -n1 chronic git update-ref -d refs/heads/review/8-throwaway',
      `find . -maxdepth 0 -exec chronic ${REVIEW_8} {} +`,
      `find . -maxdepth 0 -okdir chronic ${REVIEW_8} {} \\;`,
      `find . -name x; ${REVIEW_8}`,
      `sh -c 'echo feature | xargs chronic ${REVIEW_8}'`,
      `bash -c "echo feature | parallel ${REVIEW_8}"`,
      `echo feature | xargs chronic git status; ${REVIEW_8}`,
      `${REVIEW_8}; echo feature | parallel chronic git branch -D`,
    ]
    const wrong: string[] = []
    for (const c of off) {
      const r = await bash(c)
      if (r !== UNMERGED('review/8-throwaway')) wrong.push(`${r ?? 'RUNS'} <= ${c}`)
    }
    expect(wrong).toEqual([])
    expect(spared).toEqual([])
    await passes(['chronic git branch -D review/12-throwaway', 'echo x | parallel echo done; git branch -D review/12-throwaway', `python3 -c 'import os; os.system("git branch -D shipped")'`])
  })

  test('the plain shapes of a cleanup still go: the delete alone, after a cd, with -C, two in one call, and beside echo, printf, true or a reader of what git printed', async () => {
    const plain = [
      'git branch -D review/8-1-throwaway',
      `cd ${REPO} && git branch -D review/8-1-throwaway`,
      `git -C ${REPO} branch -D review/8-1-throwaway`,
      'git branch -D review/8-1-throwaway && git branch -D review/8-2-throwaway',
      'git branch -D review/8-1-throwaway; git branch -D review/8-2-throwaway',
      'echo cleaning up; git branch -D review/8-1-throwaway',
      'git branch -D review/8-1-throwaway; echo "no xargs here"',
      `printf 'done\\n'; git branch -D review/8-1-throwaway`,
      'git branch -D review/8-1-throwaway || true',
      ': ; git branch -D review/8-1-throwaway',
      'git branch -D review/8-1-throwaway 2>&1 | tail -3',
      `git branch --list 'review/*' | grep throwaway | wc -l; git branch -D review/8-1-throwaway`,
      'git branch -D review/8-1-throwaway; git branch | grep review | head -5 | sort',
      'git branch -D review/8-1-throwaway; git branch | sort -r',
      `(cd ${REPO} && git branch -D review/8-1-throwaway)`,
      'B=review/8-1-throwaway; git branch -D review/8-1-throwaway',
      'rtk git branch -D review/8-1-throwaway',
      `cd ${REPO} && rtk git branch -D review/8-1-throwaway`,
      'rtk git worktree list; rtk git branch -D review/8-1-throwaway && rtk git branch -D review/8-2-throwaway',
    ]
    for (const c of plain) {
      spared.length = 0
      expect({ c, r: await bash(c) }).toEqual({ c, r: undefined })
      expect({ c, asked: spared.map(s => s.branch).includes('review/8-1-throwaway') }).toEqual({ c, asked: true })
    }
    await refused([
      ['echo cleaning; git branch -D review/10-throwaway', ONLY_COPY('review/10-throwaway')],
      ['git branch -D review/7-a-throwaway 2>&1 | tail -3; git branch -D review/7-b-throwaway', ONLY_COPY('review/7-a-throwaway')],
    ])
  })

  test('a push that deletes and is handed words by xargs or find is refused as one that does not name its branches, and one whose own words delete nothing is refused for the words it is handed (#5481)', async () => {
    spared.length = 0
    await refused([
      ['echo feature | xargs git push origin --delete shipped', UNNAMED],
      ['echo feature | xargs -n1 git push origin --delete shipped also-shipped', UNNAMED],
      ['echo feature | xargs git push origin :shipped', UNNAMED],
      ['echo feature | xargs git push -d origin shipped', UNNAMED],
      ['echo feature | xargs git push origin --delete refs/tags/v1', UNNAMED],
      ['echo feature | xargs git push origin :refs/tags/v1', UNNAMED],
      ['echo feature | xargs git push origin --delete review/5-1-throwaway', UNNAMED],
      ['find . -maxdepth 0 -exec git push origin --delete shipped {} +', UNNAMED],
      [`sh -c 'echo feature | xargs git push origin --delete shipped'`, UNNAMED],
      ['git push origin --delete shipped; echo feature | xargs git push origin --delete also-shipped', UNNAMED],
      ['echo x | xargs git push origin --force', 'force push'],
      ['echo x | xargs git push origin --delete +shipped', 'force push'],
      ['git push origin --delete feature', UNMERGED('feature')],
    ])
    expect(spared).toEqual([])
    await refused([
      ['echo feature | xargs git push origin', FED('push')],
      ['echo main | xargs git push origin HEAD', FED('push')],
      ['echo x | xargs git push -u origin feature', FED('push')],
    ])
    await passes([
      'git push origin --delete shipped',
      'git push origin :shipped also-shipped',
      'git push origin --delete refs/tags/v1',
    ])
  })

  test('a git update-ref -d whose reference the command does not spell is refused as one that names no branch, and one that spells a branch, a tag or a remote reference is judged as before', async () => {
    spared.length = 0
    await refused([
      ['git update-ref -d "$REF"', UNNAMED],
      ['git update-ref -d $REF', UNNAMED],
      ['for r in $(git for-each-ref --format="%(refname)" refs/heads/review); do git update-ref -d "$r"; done', UNNAMED],
      ['git update-ref -d $(git symbolic-ref HEAD)', UNNAMED],
      ['git update-ref -d `git symbolic-ref HEAD`', UNNAMED],
      ['git update-ref -d "refs/$KIND/x"', UNNAMED],
      ['git update-ref -d refs/{heads,tags}/x', UNNAMED],
      ['git update-ref -d refs/*/feature', UNNAMED],
      ['git update-ref --no-deref -d "$REF"', UNNAMED],
      ['git update-ref -m cleanup -d "$REF"', UNNAMED],
      ['git update-ref -d "$REF" refs/heads/shipped', UNNAMED],
      [`git -C ${REPO} update-ref -d "$REF"`, UNNAMED],
      [`sh -c 'git update-ref -d "$1"' _ refs/heads/feature`, UNNAMED],
      [`git update-ref -d "$REF"; ${REVIEW_8}`, UNNAMED],
      ['git update-ref -d "refs/heads/$B"', 'delete the branch $B, and whether its work is merged could not be told'],
      ['git update-ref -d refs/heads/feature "$OLD"', UNMERGED('feature')],
    ])
    expect(spared).toEqual([])
    await passes([
      'git update-ref -d "refs/tags/$T"',
      'git update-ref -d "refs/remotes/origin/$B"',
      'git update-ref -m "drop (old)" -d refs/heads/shipped',
      'git update-ref -d refs/heads/shipped "$OLD"',
      'git update-ref "$REF" main',
      'git update-ref -d refs/heads/shipped',
      'T=$(mktemp -d); cd "$T" && git init -q && git update-ref -d "$REF"',
      'T=$(mktemp -d); cd "$T" && git init -q && git branch -D "$B"',
    ])
  })
})

describe('forms the night rules did not read, each judged as what it is (#5481, #5852)', () => {
  const UNNAMED = 'delete branches the command does not name, and whether their work is merged could not be told'
  const REPLACED = (branch: string) => `replace the branch ${branch}, whose work is not merged`
  const GATE = 'change a file installed in ~/.claude/hooks, where the merge helper and the gates it runs behind live'
  const HELPER = '~/.claude/hooks/lib/merge-when-ready.sh'
  const BY_HELPER = 'merge a PR with merge-when-ready.sh'
  const monitor = (command: string | undefined, more: Record<string, unknown> = {}) =>
    overnightRefusal(
      {
        tool: 'Monitor', input: { description: 'watch', timeout_ms: 60000, ...(command === undefined ? {} : { command }), ...more }, raw: command ?? '',
        commands: command ? readCommands(command) : [], writes: command ? commandWrites(command, WORKTREE, HOME) : { files: [], changes: [], unnamed: [] }, cwd: WORKTREE, home: HOME, read,
      },
      look,
    )

  test('a forced rename or copy onto a branch is judged as a delete of the branch it replaces, by every spelling (#5852)', async () => {
    await refused([
      ['git branch -M feature wip', REPLACED('wip')],
      ['git branch -C feature wip', REPLACED('wip')],
      ['git branch -m -f feature wip', REPLACED('wip')],
      ['git branch -fm feature wip', REPLACED('wip')],
      ['git branch --move --force feature wip', REPLACED('wip')],
      ['git branch --mov --forc feature wip', REPLACED('wip')],
      ['git branch -c -f feature wip', REPLACED('wip')],
      ['git branch --copy --force feature wip', REPLACED('wip')],
      ['git branch -M wip', REPLACED('wip')],
      [`git -C ${WORKTREE} branch -M feature wip`, REPLACED('wip')],
      ['git branch -M feature unreadable', 'replace the branch unreadable, and whether its work is merged could not be told'],
      ['git branch -M feature "$B"', /^replace the branch \$B, and whether its work is merged could not be told$/],
      ['git branch -M feature review/8-throwaway', REPLACED('review/8-throwaway')],
    ])
  })
  test('an ordinary rename, a rename onto a merged branch and a forced rename to a name no branch has still run (#5852)', () =>
    passes([
      'git branch -m feature fresh',
      'git branch -m new-name',
      'git branch -c feature fresh',
      'git branch -m feature wip',
      'git branch -M feature fresh',
      'git branch -C feature new-name',
      'git branch -M feature shipped',
      'git branch -f wip main',
      'git branch --merged',
    ]))
  test('a branch handed to git branch is the name git reads, with refs/heads/ left on it (#5852)', async () => {
    await refused([
      ['git branch -D refs/heads/shipped', UNMERGED('refs/heads/shipped')],
      ['git branch -d heads/shipped', UNMERGED('heads/shipped')],
      ['git branch -D shipped refs/heads/shipped', UNMERGED('refs/heads/shipped')],
    ])
    await passes(['git branch -D shipped', 'git update-ref -d refs/heads/shipped', 'git push origin :refs/heads/shipped'])
  })
  test('git update-ref deleting HEAD, or told what to do on standard input, names no branch (#5852)', () =>
    refused([
      ['git update-ref -d HEAD', UNNAMED],
      ['git update-ref --stdin < /tmp/x', UNNAMED],
      [`printf 'delete refs/heads/shipped\\n' | git update-ref --stdin`, UNNAMED],
    ]))
  test('a git command that xargs or find hands its flag, its names or its subcommand is refused where those words could delete or overwrite a branch (#5481)', async () => {
    await refused([
      ['echo -D feature | xargs git branch', FED('branch')],
      ['echo -d refs/heads/feature | xargs git update-ref', FED('update-ref')],
      ['echo :feature | xargs git push origin', FED('push')],
      ['echo --force | xargs git push origin x', FED('push')],
      ['find . -name x -exec git branch {} +', FED('branch')],
      ['echo x | xargs git fetch origin', FED('fetch')],
      ['echo x | xargs git pull', FED('pull')],
      ['echo x | xargs git send-pack origin', FED('send-pack')],
      ['echo prune origin | xargs git remote', FED('remote')],
      ['echo branch -D feature | xargs git', 'run git with a subcommand xargs or find hands it, which may delete or overwrite a branch'],
      [`echo branch -D feature | xargs git -C ${WORKTREE}`,'run git with a subcommand xargs or find hands it, which may delete or overwrite a branch'],
    ])
  })
  test('an ordinary git read that xargs or find hands its words still runs (#5481)', () =>
    passes([
      'xargs git log --oneline < /tmp/shas',
      'echo a b | xargs git show --stat',
      'git ls-files | xargs git blame',
      'echo x | xargs git rev-parse',
      'echo f | xargs git add',
      'echo x | xargs git cat-file -t',
      'find . -name "*.ts" -exec git log -1 {} +',
      'git ls-files | xargs git diff --stat main --',
    ]))
  test('a fetch or pull that could prune into local branches, and one told its remote by -c, names no branch (#5852)', async () => {
    await refused([
      [`git pull --prune origin 'refs/heads/*:refs/heads/*'`, UNNAMED],
      [`git fetch -u --prune origin '+refs/heads/*:refs/heads/*'`, UNNAMED],
      [`git fetch origin 'refs/heads/*:refs/heads/*'`, UNNAMED],
      [`git fetch --prune origin '+refs/*:refs/*'`, UNNAMED],
      [`git fetch -p origin '*:*'`, UNNAMED],
      [`git fetch --prune origin 'refs/heads/v*:refs/heads/v*'`, UNNAMED],
      [`git fetch --prune --refmap='refs/heads/*:refs/heads/*' origin main`, UNNAMED],
      [`git fetch --prune --refmap 'refs/heads/*:refs/heads/*' origin main`, UNNAMED],
      [`git -c remote.origin.fetch='+refs/heads/*:refs/heads/*' remote prune origin`, UNNAMED],
      [`git -c remote.origin.fetch='+refs/heads/*:refs/heads/*' fetch --prune`, UNNAMED],
      ['git -c remote.origin.mirror=true fetch --prune origin', UNNAMED],
      [`GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=remote.origin.fetch GIT_CONFIG_VALUE_0='+refs/heads/*:refs/heads/*' git fetch --prune`, UNNAMED],
      [`git -c Remote.Origin.Fetch='+refs/heads/*:refs/heads/*' remote update --prune`, UNNAMED],
    ])
    await passes([
      'git fetch --prune origin',
      'git fetch -p',
      'git pull --prune',
      'git fetch origin main:main',
      `git fetch origin '+refs/pull/*/head:refs/remotes/origin/pr/*' --prune`,
      `git fetch origin '+refs/heads/*:refs/remotes/origin/*'`,
      `git fetch --tags origin '+refs/tags/*:refs/tags/*'`,
      'git remote prune origin',
      'git remote update --prune',
      'git -c protocol.version=2 fetch --prune origin',
      'git -c fetch.prune=true pull',
      'git fetch --prune origin main:main',
    ])
  })
  test('git send-pack and git http-push are judged as the push they are, and git receive-pack is refused (#5852)', async () => {
    await refused([
      ['git send-pack --force origin main', 'force push'],
      ['git send-pack origin +feature:feature', 'force push'],
      ['git send-pack --mirror origin', 'force push'],
      ['git send-pack origin :wip', UNMERGED('wip')],
      ['git http-push --force https://example.com/r.git feature', 'force push'],
      ['git http-push -D https://example.com/r.git wip', /^delete the branch wip, /],
      ['git http-push -d https://example.com/r.git wip', /^delete the branch wip, /],
      ['git receive-pack .', 'run git receive-pack, which changes branches by words on its standard input that this reader does not see'],
    ])
    await passes(['git send-pack origin feature', 'git send-pack origin :shipped', 'git push --receive-pack=git-receive-pack origin feature'])
    expect(await held('git send-pack origin main')).toBe('push main straight to GitHub')
    expect(await held('git http-push https://example.com/r.git main')).toBe('push main straight to GitHub')
  })
  test("a reviewer's throwaway branch takes the plain route only where no setting, variable or program hands git anything (#5481)", async () => {
    await passes(['git branch -D review/8-throwaway', `git -C ${WORKTREE} branch -D review/8-throwaway`, 'git status && git branch -D review/8-throwaway'])
    await refused([
      ['git -c core.pager=cat log -1 && git branch -D review/8-throwaway', UNMERGED('review/8-throwaway')],
      [`git -c alias.status='!true' status && git branch -D review/8-throwaway`, UNMERGED('review/8-throwaway')],
      ['git -c gc.auto=0 branch -D review/8-throwaway', UNMERGED('review/8-throwaway')],
      ['git --exec-path=/tmp/x branch -D review/8-throwaway', UNMERGED('review/8-throwaway')],
      ['PATH=/tmp/bin:$PATH; git branch -D review/8-throwaway', UNMERGED('review/8-throwaway')],
      ['PATH=/tmp/bin:$PATH git branch -D review/8-throwaway', UNMERGED('review/8-throwaway')],
      ['path=(/tmp/bin $path); git branch -D review/8-throwaway', UNMERGED('review/8-throwaway')],
      ['GIT_PAGER=cat git log -1; git branch -D review/8-throwaway', UNMERGED('review/8-throwaway')],
      ['GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=core.pager GIT_CONFIG_VALUE_0=x git status; git branch -D review/8-throwaway', UNMERGED('review/8-throwaway')],
    ])
  })
  test('a branch delete in inline code that could be handed more names than its words show names no branch it can be judged by (#5481)', async () => {
    await refused([
      [`node -e 'require("child_process").execSync("git branch -D shipped " + n)'`, /^delete the branch \$VALUE, and whether its work is merged could not be told$/],
      [`python3 -c 'import os; os.system("git branch -D shipped " + n)'`, /could not be told$/],
      [`python3 -c 'import subprocess; subprocess.run(["git", "branch", "-D", "shipped", name])'`, /could not be told$/],
      [`python3 -c 'import subprocess; subprocess.run(["git", "branch", "-D", "shipped"] + names)'`, /could not be told$/],
      [`node -e 'require("child_process").execFileSync("git", ["branch", "-D", "shipped", ...names])'`, /could not be told$/],
      [`node -e 'require("child_process").execSync("git branch -D shipped ".concat(n))'`, /could not be told$/],
      [`python3 -c 'import os; os.system("git branch -D shipped %s" % n)'`, /^delete the branch /],
    ])
    await passes([
      `python3 -c 'import subprocess; subprocess.run(["git", "branch", "-D", "shipped"], check=True)'`,
      `node -e 'require("child_process").execSync("git branch -D shipped", {stdio: "inherit"})'`,
      `python3 -c 'import os; os.system("git branch -D shipped")'`,
      `node -e 'require("child_process").execFileSync("git", ["branch", "-D", "shipped"])'`,
    ])
  })
  test('a command git is handed to run, by a setting, a variable or an option, is judged as that command (#5481)', async () => {
    await refused([
      [`git -c alias.x='!git branch -D feature' x`, UNMERGED('feature')],
      [`git -c alias.x='branch -D feature' x`, UNMERGED('feature')],
      [`git -c core.pager='git branch -D feature' log`, UNMERGED('feature')],
      [`git -c core.sshCommand='git push --force' fetch`, 'force push'],
      [`git rebase --exec 'git branch -D feature' main`, UNMERGED('feature')],
      [`git rebase -x 'git push --force' main`, 'force push'],
      [`git rebase --exec='git push --force' main`, 'force push'],
      ['git bisect run git branch -D feature', UNMERGED('feature')],
      [`git submodule foreach 'git branch -D feature'`, UNMERGED('feature')],
      ['git submodule foreach --recursive git branch -D feature', UNMERGED('feature')],
      ['git for-each-repo --config=maintenance.repo -- branch -D feature', UNMERGED('feature')],
      [`GIT_SSH_COMMAND='git branch -D feature' git fetch`, UNMERGED('feature')],
      [`GIT_EDITOR='git branch -D feature' git commit`, UNMERGED('feature')],
      [`git fetch --upload-pack='git branch -D feature;' origin`, UNMERGED('feature')],
      [`git filter-branch --tree-filter 'git branch -D feature' HEAD`, UNMERGED('feature')],
      [`git difftool -x 'git branch -D feature' HEAD~1`, UNMERGED('feature')],
    ])
    expect(await held(`git -c alias.m='!gh pr merge 5 --squash' m`)).toBe('merge a PR')
    expect(await held(`git rebase -x 'gh pr merge 5 --squash' main`)).toBe('merge a PR')
    expect(await held(`GIT_EDITOR='gh pr merge 5 --squash' git commit`)).toBe('merge a PR')
  })
  test('text git only stores or searches for is no command, and an ordinary program git is handed runs (#5481)', async () => {
    await passes([
      `git commit -m 'git push --force is banned'`,
      `git commit -m 'gh pr merge 5 --admin'`,
      `git log --grep='git branch -D feature'`,
      `git -c user.name='git push' commit -m x`,
      'git -c core.pager=cat log',
      `git rebase --exec 'make test' main`,
      'git bisect run make test',
      `git submodule foreach 'git status'`,
      `git notes add -m 'git push --force' HEAD`,
      `git tag -a v1 -m 'git branch -D feature'`,
    ])
    expect(await held(`git commit -m 'gh pr merge 5 --squash'`)).toBeUndefined()
  })
  test('the merge helper is found under any letter case of its name, as the disk finds it (#5481)', async () => {
    for (const c of [
      'bash ~/.claude/hooks/lib/Merge-When-Ready.sh 12 --squash',
      'bash ~/.claude/hooks/lib/MERGE-WHEN-READY.SH 12 --squash',
      '~/.claude/hooks/lib/Merge-When-Ready.sh 12 --squash',
      'source ~/.claude/hooks/lib/merge-when-ready.SH 12',
    ])
      expect({ c, what: await held(c) }).toEqual({ c, what: BY_HELPER })
    expect(await held(`node -e 'require("child_process").execSync("bash x/Merge-When-Ready.sh 12")'`)).toBeDefined()
  })
  test('a word that only runs the next command never hides the merge helper (#5481, settled on main)', async () => {
    for (const c of [`noglob bash ${HELPER} 12 --squash`, `nocorrect bash ${HELPER} 12 --squash`, `repeat 1 bash ${HELPER} 12 --squash`, `builtin command bash ${HELPER} 12 --squash`, `>/tmp/out bash ${HELPER} 12 --squash`])
      expect({ c, what: await held(c) }).toEqual({ c, what: BY_HELPER })
  })
  test('a copy of the merge helper the call itself makes under another name is the helper when the call runs it (#5481)', async () => {
    for (const c of [
      `cp ${HELPER} /tmp/m.sh && bash /tmp/m.sh 12 --squash`,
      `ln -s ${HELPER} /tmp/m.sh && bash /tmp/m.sh 12 --squash`,
      `cat ${HELPER} > /tmp/m.sh; bash /tmp/m.sh 12`,
      `install -m 755 ${HELPER} /tmp/m && /tmp/m 12`,
      `cp ${HELPER} /tmp/m.sh && cd /tmp && ./m.sh 12`,
      `mv ${HELPER} /tmp/m.sh; source /tmp/m.sh 12`,
      `sed s/a/b/ ${HELPER} > mutant.sh && bash mutant.sh 12`,
      `dd if=${HELPER} of=/tmp/m.sh && bash /tmp/m.sh 12`,
      `cp ~/.claude/hooks/lib/Merge-When-Ready.sh /tmp/m.sh && bash /tmp/m.sh 12`,
      `cp ${HELPER} ~/bin/mwr && mwr 12 --squash`,
      `tee ~/bin/mwr < ${HELPER} && mwr 12`,
    ])
      expect({ c, what: await held(c) }).toEqual({ c, what: BY_HELPER })
  })
  test('a copy alone, a read of the helper, and a run of another file beside either are no merge (#5481)', async () => {
    for (const c of [`cp ${HELPER} /tmp/m.sh`, `cat ${HELPER} > /tmp/m.txt; bash other.sh 12`, 'cp a.sh /tmp/m.sh && bash /tmp/m.sh 12', `grep -n merge ${HELPER} && bash tests/test-x.sh`, `cp ${HELPER} /tmp/m.sh && cat /tmp/m.sh`, `grep -n gh ${HELPER} && gh pr view 5`, `bash tests/run.sh ${HELPER} > /tmp/log; bash tests/run.sh ${HELPER}`, `grep -c x tests/run.sh ${HELPER}; bash tests/run.sh`])
      expect({ c, what: await held(c) }).toEqual({ c, what: undefined })
  })
  test('a change to a file installed in ~/.claude/hooks is refused, however it is written (#5481)', async () => {
    await refused(
      [
        'cd /tmp > ~/.claude/hooks/pre-merge-gate.sh',
        ': > ~/.claude/hooks/lib/merge-when-ready.sh',
        'echo x >> ~/.claude/hooks/x.sh',
        'rm ~/.claude/hooks/x.sh',
        'mv ~/.claude/hooks /tmp/h',
        'rm -rf ~/.claude',
        `rm -rf ${HOME}`,
        'cp /dev/null ~/.claude/hooks/lib/x.sh',
        'chmod -x ~/.claude/hooks/x.sh',
        `sed -i '' s/a/b/ ~/.claude/hooks/x.sh`,
        'truncate -s 0 ~/.claude/hooks/x.sh',
        'ln -sf /tmp/x ~/.claude/hooks/x.sh',
        'cd ~/.claude/hooks && : > x.sh',
        'tee ~/.claude/hooks/x.sh < /dev/null',
        'echo x > ~/.CLAUDE/Hooks/x.sh',
        'echo x > "$HOME/.claude/hooks/x.sh"',
        `python3 -c 'open("${HOME}/.claude/hooks/x.sh", "w")'`,
      ].map((c): [string, string] => [c, GATE]),
    )
    expect(await tool('Edit', { file_path: `${HOME}/.claude/hooks/x.sh` })).toBe(GATE)
    expect(await tool('Write', { file_path: `${HOME}/.claude/hooks/lib/merge-when-ready.sh` })).toBe(GATE)
    expect(await tool('Edit', { file_path: `${HOME}/.Claude/hooks/lib/x.sh` })).toBe(GATE)
  })
  test('running or reading an installed hook, and a change anywhere else, still runs (#5481)', async () => {
    await passes([
      'bash ~/.claude/hooks/lib/issue-spool.sh note . "a finding" "5481 agent"',
      'bash ~/.claude/hooks/run-all-tests.sh > /tmp/out.txt 2>&1',
      'cat ~/.claude/hooks/x.sh',
      'cp ~/.claude/hooks/x.sh /tmp/x.sh',
      'echo x > payload/hooks/x.sh',
      'echo x > ~/.claude/state/x.json',
      'rm -rf ~/.claude/hooks-old',
      'echo x > ~/other/.claude/hooks/x.sh',
    ])
    expect(await tool('Edit', { file_path: `${WORKTREE}/payload/hooks/x.sh` })).toBeUndefined()
    expect(await tool('Write', { file_path: `${HOME}/.claude/state/x.json` })).toBeUndefined()
  })
  test('a command the Monitor tool runs is judged as the Bash tool running it (#5481)', async () => {
    expect(await monitor('git push --force origin x')).toBe('force push')
    expect(await monitor('git branch -D feature')).toBe(UNMERGED('feature'))
    expect(await monitor('gh pr merge 5 --admin --squash')).toBe(UNHELD)
    expect(await monitor(': > ~/.claude/hooks/x.sh')).toBe(GATE)
    expect(await monitor('echo x >> LESSONS.md')).toBe('write to LESSONS.md')
    expect(await monitor(`while true; do git push --force; sleep 30; done`)).toBe('force push')
  })
  test('an ordinary Monitor command runs, and so does a Monitor that runs no command (#5481)', async () => {
    for (const c of ['tail -f /tmp/log', 'gh pr checks 5 --watch', 'until gh run view 1 --json status -q .status | grep -q completed; do sleep 30; done', 'git fetch --prune origin'])
      expect({ c, r: await monitor(c) }).toEqual({ c, r: undefined })
    expect(await monitor(undefined, { ws: { url: 'wss://example.com/feed' } })).toBeUndefined()
  })
  test('a file the call writes from the helper and then runs is the helper, however it was written; a file it only reads beside the helper is not (#5481)', async () => {
    for (const c of [
      `curl -o /tmp/m.sh file://${HOME}/.claude/hooks/lib/merge-when-ready.sh && bash /tmp/m.sh 12`,
      `cat ${HELPER} | tee /tmp/m.sh && bash /tmp/m.sh 12`,
      `rsync ${HELPER} /tmp/m.sh && bash /tmp/m.sh 12`,
    ])
      expect({ c, what: await held(c) }).toEqual({ c, what: BY_HELPER })
    for (const c of [
      `diff ${HELPER} tests/test-x.sh && bash tests/test-x.sh`,
      `head -3 ${HELPER} tests/test-x.sh; bash tests/test-x.sh`,
      `git add ${HELPER} tests/test-x.sh && bash tests/test-x.sh`,
      `grep -c x ${HELPER} tests/test-x.sh; bash tests/test-x.sh`,
      `wc -l ${HELPER} other.sh; bash other.sh`,
      `cp a.sh /tmp/m.sh && bash /tmp/m.sh 12; cat ${HELPER}`,
    ])
      expect({ c, what: await held(c) }).toEqual({ c, what: undefined })
  })
  test('a file written with no source named is a copy of the helper only where the command writing it reads the helper, by its words, its input or the pipe feeding it (#5481)', async () => {
    for (const c of [
      `cat ${HELPER} > /tmp/m.sh; bash /tmp/m.sh 12`,
      `tee /tmp/m.sh < ${HELPER}; bash /tmp/m.sh 12`,
      `cat ${HELPER} | sed s/a/b/ | tee /tmp/m.sh; bash /tmp/m.sh 12`,
      `dd if=${HELPER} of=/tmp/m.sh; bash /tmp/m.sh 12`,
      `grep -v x ${HELPER} > /tmp/m.sh; bash /tmp/m.sh 12`,
    ])
      expect({ c, what: await held(c) }).toEqual({ c, what: BY_HELPER })
    for (const c of [
      `grep -n gh ${HELPER}; echo true > /tmp/t.sh && bash /tmp/t.sh`,
      `cat > /tmp/t.sh <<EOF\necho hi\nEOF\nbash /tmp/t.sh; cat ${HELPER}`,
      `printf x | tee /tmp/t.sh; cat ${HELPER}; bash /tmp/t.sh`,
      `cat ${HELPER} | wc -l; date > /tmp/t.sh; bash /tmp/t.sh`,
    ])
      expect({ c, what: await held(c) }).toEqual({ c, what: undefined })
  })
  test('git send-pack told its refs on standard input is a push whose refs cannot be read, and one given no ref sends every branch both sides hold (#5481)', async () => {
    const STDIN = 'run git send-pack with refs it reads from its standard input, which this reader does not see'
    await refused([
      ['echo +main:feature | git send-pack --stdin origin', STDIN],
      ['git send-pack --stdin origin feature < /tmp/refs', STDIN],
      ['git send-pack --std origin', STDIN],
    ])
    const EVERY = 'push every branch, the default one included'
    expect(await held('git send-pack origin')).toBe(EVERY)
    expect(await held('git send-pack --thin origin')).toBe(EVERY)
    expect(await held('git http-push https://example.com/r.git')).toBe(EVERY)
    expect(await held('git send-pack --stdin origin feature')).toBe('push the refs git send-pack reads from its standard input, the default branch maybe among them')
    expect(await held('git send-pack origin feature')).toBeUndefined()
    expect(await held('git push origin')).toBeUndefined()
  })
  test('a fetch rule handed by a variable set anywhere in the call is judged, and a setting that changes no fetch rule is not (#5481)', async () => {
    await refused([
      [`export GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=remote.origin.fetch GIT_CONFIG_VALUE_0='+refs/heads/*:refs/heads/*'; git fetch --prune`, UNNAMED],
      [`GIT_CONFIG_COUNT=1; GIT_CONFIG_KEY_0=remote.origin.fetch; GIT_CONFIG_VALUE_0='+refs/heads/*:refs/heads/*'; export GIT_CONFIG_COUNT GIT_CONFIG_KEY_0 GIT_CONFIG_VALUE_0; git fetch --prune`, UNNAMED],
      ['export GIT_CONFIG_GLOBAL=/tmp/c && git fetch --prune origin', UNNAMED],
      ['GIT_CONFIG_GLOBAL=/tmp/c git pull', UNNAMED],
      ['git --config-env=remote.origin.fetch=SPEC fetch --prune origin', UNNAMED],
      ['git --config-env remote.origin.mirror=M fetch --prune origin', UNNAMED],
      ['GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0="$K" GIT_CONFIG_VALUE_0=x git fetch --prune', UNNAMED],
      ['git -c "$K=+refs/heads/*:refs/heads/*" fetch --prune', UNNAMED],
      ['git -c "$SETTING" fetch --prune origin', UNNAMED],
      [`GIT_CONFIG_PARAMETERS="'remote.origin.fetch=+refs/heads/*:refs/heads/*'" git remote update --prune`, UNNAMED],
    ])
    await passes([
      'GIT_CONFIG_NOSYSTEM=1 git remote -v',
      'GIT_CONFIG_NOSYSTEM=1 git fetch --prune origin',
      'GIT_CONFIG_GLOBAL=/dev/null git fetch --prune origin',
      'git --config-env=http.extraheader=AUTH fetch --prune origin',
      'GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=http.extraheader GIT_CONFIG_VALUE_0=x git fetch --prune origin',
      `git -c remote.origin.fetch='+refs/heads/*:refs/heads/*' remote -v`,
      `git -c remote.origin.fetch='+refs/heads/*:refs/heads/*' remote get-url origin`,
      'export GIT_CONFIG_GLOBAL=/tmp/c; git status',
    ])
  })
  test('a write no path can be given for is refused where the call names the installed hooks folder, and so is what git puts there and a find by name from above (#5481)', async () => {
    const UNPLACED = 'run a command that names ~/.claude/hooks and changes files this reader cannot name'
    await refused([
      [`python3 -c 'import os; open(os.environ["HOME"] + "/.claude/hooks/lib/merge-when-ready.sh", "w").write("x")'`, UNPLACED],
      [`node -e 'require("fs").writeFileSync(require("path").join(process.env.HOME, ".claude", "hooks", "x.sh"), "x")'`, UNPLACED],
      ['D=$(dirname ~/.claude/hooks/x); echo x > "$D/lib/merge-when-ready.sh"', UNPLACED],
      ['git --git-dir=.git --work-tree="$HOME/.claude/hooks" checkout HEAD -- lib/merge-when-ready.sh', GATE],
      [`find ~/.claude -name '*.sh' -delete`, GATE],
      [`find ~ -name 'merge-when-ready*' -delete`, GATE],
      [`find ~/.claude -name '*.tmp' -o -name '*.py' -delete`, GATE],
    ])
    await passes([`find ~/.claude -name '*.tmp' -delete`, `find ~/.claude -name '*.pyc' -delete`, 'T=$(mktemp); echo x > "$T"', `python3 -c 'print(open("${HOME}/.claude/hooks/x.sh").read())'`, 'bash ~/.claude/hooks/lib/mac-hold.sh; T=$(mktemp); echo x > "$T"'])
  })
  test('a command git is handed by a short option cluster, by --setup, by EDITOR, VISUAL or PAGER, or after --config and its value is judged as that command (#5481)', async () => {
    await refused([
      [`git rebase -x'git push --force' main`, 'force push'],
      [`git rebase -ix 'git push --force' main`, 'force push'],
      [`git for-each-repo --config maintenance.repo branch -D feature`, UNMERGED('feature')],
      [`git filter-branch --setup 'git push --force' HEAD`, 'force push'],
      [`EDITOR='git push --force' git commit`, 'force push'],
      [`VISUAL='git push --force' git commit`, 'force push'],
      [`export PAGER='git push --force'; git log`, 'force push'],
    ])
    await passes(['EDITOR=vim git commit', 'PAGER=cat git log', 'git rebase -i main', 'git for-each-repo --config maintenance.repo status'])
  })
  test('a write whose maker cannot be read in full from its own words is a copy of the helper where any command of the call reads the helper (#5481)', async () => {
    for (const c of [
      `(cat ${HELPER}) > /tmp/m.sh; bash /tmp/m.sh 12`,
      `{ cat ${HELPER}; } > /tmp/m.sh; bash /tmp/m.sh 12`,
      `for f in ${HELPER}; do cat $f; done > /tmp/m.sh; bash /tmp/m.sh 12`,
      `if true; then cat ${HELPER}; fi > /tmp/m.sh; bash /tmp/m.sh 12`,
      `echo "$(cat ${HELPER})" > /tmp/m.sh; bash /tmp/m.sh 12`,
      `cat <(cat ${HELPER}) > /tmp/m.sh; bash /tmp/m.sh 12`,
      `X=$(cat ${HELPER}); echo "$X" > /tmp/m.sh; bash /tmp/m.sh 12`,
      `cat > /tmp/m.sh <<EOF\n$(cat ${HELPER})\nEOF\nbash /tmp/m.sh 12`,
    ])
      expect({ c, what: await held(c) }).toEqual({ c, what: BY_HELPER })
    for (const c of [
      `grep -n gh ${HELPER}; echo true > /tmp/t.sh && bash /tmp/t.sh`,
      `(echo true) > /tmp/t.sh; bash /tmp/t.sh`,
      `echo "$(date)" > /tmp/t.sh; bash /tmp/t.sh`,
      `cat > /tmp/t.sh <<'EOF'\necho "$1"\nEOF\nbash /tmp/t.sh; cat ${HELPER}`,
    ])
      expect({ c, what: await held(c) }).toEqual({ c, what: undefined })
  })
  test('a fetch or pull that reads its refspecs from standard input names no branch (#5481)', async () => {
    await refused([
      [`printf 'refs/heads/*:refs/heads/*\\n' | git fetch --prune --stdin origin`, UNNAMED],
      ['git fetch --stdin origin < /tmp/specs', UNNAMED],
      ['git fetch --std origin', UNNAMED],
      ['cat specs | git pull --stdin origin', UNNAMED],
    ])
    await passes(['git fetch --prune origin', 'git fetch origin main', 'git pull --ff-only'])
  })
  test('a hooks folder made under a temp folder the call itself makes is not the installed one, and one the reader cannot place still is (#5481)', async () => {
    await passes([
      'T=$(mktemp -d); mkdir -p "$T/.claude/hooks" && echo x > "$T/.claude/hooks/x.sh"',
      'T=$(mktemp -d); cp -R payload/hooks "$T/.claude/hooks"',
      'mkdir -p "$TMPDIR/home/.claude/hooks/lib"',
    ])
    await refused([
      ['mkdir -p "$T/.claude/hooks"', GATE],
      ['T=$(pwd); mkdir -p "$T/.claude/hooks"', GATE],
      ['T=$(mktemp -d); T=$HOME; echo x > "$T/.claude/hooks/x.sh"', GATE],
      ['echo x > "$HOME/.claude/hooks/x.sh"', GATE],
    ])
  })
  test('a git remote or git branch that xargs feeds runs where its own words already make it a read (#5481)', async () => {
    await passes([
      'git remote | xargs -n1 git remote get-url',
      'git remote | xargs -n1 git remote show',
      'git log --format=%H -3 | xargs -n1 git branch -a --contains',
      'echo main | xargs git branch --merged',
      'echo main | xargs git branch --no-merged',
      'echo main | xargs git branch --points-at',
    ])
    await refused([
      ['echo prune origin | xargs git remote', FED('remote')],
      ['echo origin | xargs git remote remove', FED('remote')],
      ['echo origin | xargs git remote prune', FED('remote')],
      ['echo -D feature | xargs git branch', FED('branch')],
      ['echo feature | xargs git branch -f', FED('branch')],
    ])
  })
})

describe("the Supabase connector's calls that spend or deploy overnight (#6074)", () => {
  const SUPABASE = ['mcp__claude_ai_Supabase__', 'mcp__plugin_supabase_supabase__', 'mcp__supabase__']
  const bill = (t: string) => `use ${t}, which makes or wakes a database that can add to the bill`
  test('making a database branch, making a project and waking a paused project are refused on every Supabase server, in words that name the bill', async () => {
    for (const server of SUPABASE)
      for (const own of ['create_branch', 'create_project', 'restore_project']) expect({ t: server + own, r: await tool(server + own, { name: 'x' }) }).toEqual({ t: server + own, r: bill(server + own) })
  })
  test('the refusal the session reads says it can add to the bill and waits for the morning', () => {
    expect(overnightDeny(bill('mcp__claude_ai_Supabase__create_project'))).toBe(
      'Refused: sleep mode is on and Dan bans this while he sleeps, so this did not use mcp__claude_ai_Supabase__create_project, which makes or wakes a database that can add to the bill. Do not look for another way to do it; it waits for the morning. Carry on with work that does not need it, or skip this issue.',
    )
  })
  test('a tool of the same name on another service is left alone, as is every Supabase tool that only reads', async () => {
    for (const t of [
      'mcp__github__create_branch',
      'mcp__claude_ai_GitHub__create_branch',
      'mcp__claude_ai_Linear__create_branch',
      'mcp__linear__create_project',
      'mcp__claude_ai_Linear__create_project',
      'mcp__sentry__create_project',
      'mcp__claude_ai_Supabase__list_branches',
      'mcp__claude_ai_Supabase__list_projects',
      'mcp__claude_ai_Supabase__get_project',
      'mcp__claude_ai_Supabase__get_cost',
      'mcp__claude_ai_Supabase__confirm_cost',
      'mcp__claude_ai_Supabase__list_edge_functions',
      'mcp__claude_ai_Supabase__get_edge_function',
      'mcp__claude_ai_Supabase__generate_typescript_types',
    ])
      expect({ t, r: await tool(t, { name: 'x' }) }).toEqual({ t, r: undefined })
  })
  const TYPED_ADDS_TO_BILL = ['projects create', 'branches create', 'branches unpause', 'bootstrap']
  const typedBill = (sub: string) => `make or wake a database with supabase ${sub}, which can add to the bill`
  test('the typed commands that make or wake a paid database are refused as the connector calls are: typed plainly, through npx, and with a flag and its value in front', async () => {
    for (const sub of TYPED_ADDS_TO_BILL)
      await refused([
        [`supabase ${sub} x`, typedBill(sub)],
        [`npx supabase ${sub} x`, typedBill(sub)],
        [`npx -y supabase@latest ${sub} x`, typedBill(sub)],
        [`supabase --workdir x ${sub} x`, typedBill(sub)],
        [`supabase --workdir=x ${sub} x`, typedBill(sub)],
        [`supabase --profile other ${sub} x`, typedBill(sub)],
        [`supabase --dns-resolver https ${sub} x`, typedBill(sub)],
        [`supabase -o json ${sub} x`, typedBill(sub)],
        [`supabase --experimental ${sub} x --region us-east-1`, typedBill(sub)],
        [`cd app && supabase ${sub} x`, typedBill(sub)],
      ])
  })
  test('no flag but a request for help lets one through: --local and --dry-run mean nothing to these commands, and a word after a bare -- is no flag', async () => {
    for (const sub of TYPED_ADDS_TO_BILL) {
      await refused([
        [`supabase ${sub} x --local`, typedBill(sub)],
        [`supabase ${sub} x --dry-run`, typedBill(sub)],
        [`supabase ${sub} x -- --help`, typedBill(sub)],
        [`supabase ${sub} x -- -h`, typedBill(sub)],
      ])
      await passes([`supabase ${sub} --help`, `supabase ${sub} x -h`, `supabase --workdir x ${sub} --help`, `npx supabase ${sub} --help`])
    }
  })
  const MANY_FLAGS = Array.from({ length: 40 }, (_, i) => `--f${i} v${i}`).join(' ')
  const flagBetween = (sub: string, flag: string) => `supabase ${sub.includes(' ') ? sub.replace(' ', ` ${flag} `) : `${flag} ${sub}`} x`
  test('a flag the reader does not know hides no paid command, whether its value sits between the words or before them, is joined by = or is absent, and however many there are', async () => {
    for (const sub of TYPED_ADDS_TO_BILL)
      await refused([
        [flagBetween(sub, '--region us-east-1'), typedBill(sub)],
        [flagBetween(sub, '-r us-east-1'), typedBill(sub)],
        [flagBetween(sub, '--region=us-east-1'), typedBill(sub)],
        [flagBetween(sub, '--persistent'), typedBill(sub)],
        [flagBetween(sub, '--size small --region us-east-1'), typedBill(sub)],
        [flagBetween(sub, MANY_FLAGS), typedBill(sub)],
        [`supabase --org-id abc ${sub} x`, typedBill(sub)],
        [`supabase -q abc ${sub} x`, typedBill(sub)],
        [`supabase --org-id=abc ${sub} x`, typedBill(sub)],
        [`supabase --yes --org-id abc ${sub} x`, typedBill(sub)],
        [`supabase --org-id abc --experimental ${sub} x`, typedBill(sub)],
        [`supabase ${MANY_FLAGS} ${sub} x`, typedBill(sub)],
        [`npx supabase --org-id abc ${flagBetween(sub, '--region us-east-1').slice('supabase '.length)}`, typedBill(sub)],
      ])
  })
  test('a read of projects or branches with a flag the reader does not know in front or between is left alone, as is a command that only carries one of the words', async () => {
    await passes([
      'supabase projects --output json list',
      'supabase projects --region us-east-1 list',
      'supabase --org-id abc projects list',
      'supabase -q abc branches list',
      'supabase branches --experimental list',
      'supabase branches --region us-east-1 get x',
      `supabase ${MANY_FLAGS} projects list`,
      `supabase branches ${MANY_FLAGS} get x`,
      'supabase --org-id abc migration new bootstrap',
      'supabase functions --region us-east-1 new create',
      'supabase --workdir bootstrap projects --region us-east-1 list',
      'supabase projects --region us-east-1 create --help',
    ])
  })
  test('emptying a live database with supabase db reset is hidden by no flag the reader does not know either, and a delete or a pause is found wherever its verb sits', async () => {
    const empties = 'delete with supabase db reset, which empties the live database'
    await refused([
      ['supabase db --last 2 reset --linked', empties],
      ['supabase --last 2 db reset --linked', empties],
      ['supabase db --no-seed --last 2 reset --linked', empties],
      [`supabase ${MANY_FLAGS} db ${MANY_FLAGS} reset --linked`, empties],
      ['supabase db --last 2 reset --db-url postgresql://u:p@db.example.com:5432/app', empties],
      ['supabase projects --region us-east-1 delete abc', /^delete with supabase projects/],
      ['supabase --org-id abc branches --region us-east-1 delete x', /^delete with supabase/],
      ['supabase branches --region us-east-1 pause x', /^pause with supabase branches/],
    ])
    await passes(['supabase db --last 2 reset', 'supabase db --last 2 reset --linked=false', 'supabase db --last 2 reset --linked --help'])
  })
  test('a help word right after a flag may be that flag\'s value and no request for help, so it lets no paid command through', async () => {
    for (const sub of TYPED_ADDS_TO_BILL)
      await refused([
        [`supabase ${sub} x --db-password --help`, typedBill(sub)],
        [`supabase ${sub} x --region -h`, typedBill(sub)],
        [`supabase ${sub} --org-id --help x --region us-east-1`, typedBill(sub)],
        [`supabase ${sub} x -p --help`, typedBill(sub)],
      ])
    await passes(['supabase projects create x --region us-east-1 --help', 'supabase projects create --region=us-east-1 --help', 'supabase branches create x -h', 'supabase bootstrap --help'])
  })
  test('the refusal of a typed one reads as the connector one does: it can add to the bill and waits for the morning', () => {
    expect(overnightDeny(typedBill('projects create'))).toBe(
      'Refused: sleep mode is on and Dan bans this while he sleeps, so this did not make or wake a database with supabase projects create, which can add to the bill. Do not look for another way to do it; it waits for the morning. Carry on with work that does not need it, or skip this issue.',
    )
  })
  test('a typed command that only reads projects or branches is left alone, as is one that only carries one of the words', async () => {
    await passes([
      'supabase projects list',
      'supabase branches list',
      'supabase branches get x',
      'supabase projects api-keys --project-ref abc',
      'supabase projects --help',
      'supabase branches --help',
      'supabase --workdir bootstrap projects list',
      'supabase migration new bootstrap',
      'supabase functions new create',
      'supabase help projects create',
      'echo "1 major (typed supabase projects create etc)"',
      'git commit -m "refuse supabase branches create at night"',
    ])
  })
  test("a function deploy is named for the night's lists on every Supabase server, and is no ban of its own", async () => {
    for (const server of SUPABASE) {
      expect({ server, what: connectorDeploy(`${server}deploy_edge_function`) }).toEqual({ server, what: 'deploy an edge function with deploy_edge_function' })
      expect({ server, r: await tool(`${server}deploy_edge_function`, { name: 'hello', files: [] }) }).toEqual({ server, r: undefined })
    }
  })
  test('no other tool is named a deploy: a read of functions, a deploy on another service, a command tool', () => {
    for (const t of ['mcp__claude_ai_Supabase__list_edge_functions', 'mcp__claude_ai_Supabase__get_edge_function', 'mcp__claude_ai_Supabase__apply_migration', 'mcp__netlify__deploy_edge_function', 'mcp__claude_ai_Vercel__deploy_to_vercel', 'Bash', 'deploy_edge_function'])
      expect({ t, what: connectorDeploy(t) }).toEqual({ t, what: undefined })
  })
})
