import { describe, expect } from 'claude-code/testing'
import { test } from './mod-kit/tests/hang-ceiling.ts'
import { overnightRefusal, type Look } from '../hooks/overnight.ts'
import { commandWrites } from './mod-kit/hooks/writes.ts'
import { readCommands } from './read.ts'

const HOME = `${'/Users'}/x`
const REPO = `${HOME}/repo`
const WORKTREE = `${HOME}/wt`
const OTHER = `${HOME}/theirs`

const MERGED = new Set(['shipped', 'also-shipped'])
const UNKNOWN = new Set(['unreadable'])

const look: Look = {
  repoOf: async dir => (dir === OTHER ? 'other/x' : dir === REPO || dir === WORKTREE ? 'o/r' : null),
  isPrimary: async dir => (dir === WORKTREE ? false : dir === REPO || dir === OTHER ? true : null),
  branchMerged: async (_at, branch) => (UNKNOWN.has(branch) ? null : MERGED.has(branch)),
}

const read = async (text: string) => readCommands(text)
const bash = (command: string, cwd = WORKTREE) =>
  overnightRefusal({ tool: 'Bash', input: { command }, raw: command, commands: readCommands(command), writes: commandWrites(command, cwd, HOME), cwd, home: HOME, read }, look)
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
  test('4. a delete sent by curl, except to this Mac itself', async () => {
    await refused([
      ['curl -X DELETE https://api.example.com/v1/things/5', 'delete with curl'],
      ['curl --request=DELETE https://api.example.com/v1/things/5 -o out.test', 'delete with curl'],
      ['curl -X DELETE https://localhost.example.com/things/5', 'delete with curl'],
    ])
    await passes(['curl -X DELETE http://localhost:3000/api/things/5', 'curl -X DELETE localhost:3000/api/things/5', 'curl -X DELETE http://[::1]:8787/x', 'curl -X DELETE https://app.test/x', 'curl https://api.example.com/v1/things'])
  })
  test('a banned command inside a loop, a shell string or readable code is still found', () =>
    refused([
      [`for sh in /bin/bash /bin/zsh; do $sh -c 'git push --force origin x'; done`, /^force push$/],
      [`bash -c 'gh secret set A --body b'`, /secret/],
      [`python3 -c 'import subprocess; subprocess.run(["git", "push", "--force"])'`, /force push/],
    ]))
})

describe('kept beside the four, because each protects something else', () => {
  test('LESSONS.md, the awake marks and another session\'s checkout', async () => {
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
  test('a merge through the API, or a document that could hold one, is refused; so is loosening the checks a merge waits on', async () => {
    expect(await merge('gh api -X PUT repos/o/r/pulls/5/merge')).toMatch(/not held to green checks/)
    expect(await merge(`gh api graphql -f query='mutation { mergePullRequest(input: {pullRequestId: "x"}) { clientMutationId } }'`)).toBeDefined()
    expect(await merge('gh api graphql --input q.json')).toMatch(/could merge without green checks|not held to green checks/)
    expect(await merge('gh api -X POST repos/o/r/statuses/abc -f state=success')).toMatch(/which green checks rest on/)
    expect(await merge('gh api -X PUT repos/o/r/branches/main/protection')).toMatch(/which green checks rest on/)
  })
})
