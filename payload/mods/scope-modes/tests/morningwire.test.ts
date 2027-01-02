import { expect } from 'claude-code/testing'
import { test } from './mod-kit/tests/hang-ceiling.ts'
import { FILED_ALREADY, heldSettled, githubSettles, leftOutSaid, MORNING_PICKER_DESCRIPTION, noteMorningCount, type MorningIo } from '../hooks/morningwire.ts'
import { readCommands } from './read.ts'

const ROOT = '/w/apps/config'
const TREE = `${ROOT}/.claude/worktrees/fix-4605`
const HOME = '/w/home'
const GREEN = JSON.stringify({ state: 'OPEN', statusCheckRollup: [{ conclusion: 'SUCCESS' }, { conclusion: 'SKIPPED' }] })
const UNCERTAIN = 'run a gh command whose flags cannot be read'
const UNREAD_SCRIPT = 'run the test script, whose body could not be read (package.json is not JSON)'

// One command as mod-kit reads it: a gh call, a run of the merge helper, or any other words.
type Reading = { positionals: string[]; named?: string | null; unreadable?: boolean }
const read = (sub: string, act: string, r: Reading) => ({ sub, act, flags: [], positionals: r.positionals, ...(r.named !== undefined ? { named: r.named } : {}), unreadable: r.unreadable === true })
const gh = (sub: string, act: string, r: Reading) => ({ words: ['gh', sub, act, ...r.positionals], gh: read(sub, act, r) })
const helper = (r: Reading) => ({ words: ['bash', 'merge-when-ready.sh', ...r.positionals], mergeHelper: read('pr', 'merge', r) })
const words = (...w: string[]) => ({ words: w })

// What GitHub and the disk say in one case: the state of each item as owner/name#N, the folders
// that exist, what `gh pr view` answers, the commands the call reads as, and where a folder stands.
type Case = {
  states?: Record<string, 'open' | 'closed'>
  folders?: string[]
  pr?: Record<number, string>
  slug?: string | null
  home?: string | null
  cmds?: unknown[] | Error
  reads?: true
  branches?: Record<string, { issues: number[]; own: boolean } | null>
  asked?: string[]
}
const settledBy = (c: Case, label: string, call = 'the call as written') => {
  const io: MorningIo = {
    sleepDir: async () => '/sleep',
    writeWhole: async () => null,
    gh: async args => {
      c.asked?.push(args.join(' '))
      const n = Number(args[2])
      return args[0] === 'pr' && c.pr?.[n] !== undefined ? { stdout: c.pr[n] as string } : { failures: ['gh exited 1'] }
    },
    itemState: async item => {
      c.asked?.push(`${item.repo}#${item.number}`)
      const s = c.states?.[`${item.repo}#${item.number}`]
      return s === undefined ? { state: 'unchecked', why: 'GitHub did not answer' } : { state: s }
    },
    repo: async () => ({ root: ROOT, slug: c.slug === undefined ? 'o/r' : c.slug }),
    questionAnswered: async () => ({ said: [], kept: true }),
    questionSettled: async () => ({ said: [], kept: true }),
    leftUnfiled: async () => null,
    his: async () => ({ said: [], interview: false }),
    home: async () => {
      if (c.home === null) throw new Error('HOME is not set')
      return c.home ?? HOME
    },
    commands: async raw => {
      if (c.cmds instanceof Error) throw c.cmds
      return (c.cmds ?? (c.reads ? readCommands(raw) : [])) as never
    },
    branchOf: async dir => c.branches?.[dir] ?? null,
  }
  const $ = { fs: { exists: async (p: string) => (c.folders ?? [ROOT]).some(f => f === p) } }
  return heldSettled($ as never, io, { label, call })
}

test('a proposed issue left out is told what became of it, and one filed already is never said to come back (#5715)', () => {
  expect(leftOutSaid('1.1', null)).toBe('1.1 is kept as left unfiled, so no later morning offers it.')
  expect(leftOutSaid('1.1', FILED_ALREADY)).toBe('1.1 is filed already, so no later morning offers it.')
  expect(leftOutSaid('1.1', 'the store could not be read')).toBe('1.1 could not be kept as left unfiled (the store could not be read), so a later morning may bring it up again.')
})

test('a merge behind a wrapper or in inline code is still asked about once the item beside it closed (review of #4583)', async () => {
  const states = { 'o/r#10': 'closed' as const, 'o/r#5': 'open' as const }
  for (const merge of ['noglob gh pr merge 5', `python3 -c 'import os; os.system("gh pr merge 5")'`])
    expect(await settledBy({ reads: true, states }, 'merge a PR', `gh issue close 10 && ${merge}`)).toBeNull()
  expect(await settledBy({ reads: true, states }, 'merge a PR', 'gh issue close 10')).toMatch(/#10/)
})

// A call read as a session reads it: its commands by mod-kit's reader, each in the folder the call itself moves to.
const settledAsRead = (c: Case, label: string, call: string) => settledBy({ ...c, cmds: readCommands(call) }, label, call)
const GONE_SAID = 'the worktree it ran in, fix-4605, is gone'

test('a held call whose effect could not be told, every command of which ran in a worktree that is gone, is settled by that, said with the folder name', async () => {
  const gone = { folders: [ROOT] }
  expect(await settledAsRead(gone, UNREAD_SCRIPT, `cd ${TREE} && bash payload/hooks/test-sleep-report.sh`)).toBe(GONE_SAID)
  expect(await settledAsRead(gone, UNREAD_SCRIPT, `cd ${TREE}/payload/mods/scope-modes && git status && bun test`)).toBe(GONE_SAID)
  expect(await settledAsRead({ folders: [] }, UNREAD_SCRIPT, 'cd ~/apps/x/.claude/worktrees/fix-4605 && bun test')).toBe(GONE_SAID)
  for (const merge of ['noglob gh pr merge "$N"', `python3 -c 'import os; os.system("gh pr merge 5")'`]) expect(await settledBy({ ...gone, reads: true }, UNREAD_SCRIPT, `cd ${TREE} && ${merge}`)).toBeNull()
  // A worktree that stands is not gone.
  expect(await settledAsRead({ folders: [ROOT, TREE] }, UNREAD_SCRIPT, `cd ${TREE} && bun test`)).toBeNull()
})

test('a held call that also acts outside the gone worktree it ran in is asked: a gh command, the merge helper, a push, a git command on the shared repository', async () => {
  const gone = { folders: [ROOT], states: { 'o/r#44': 'open' as const } }
  expect(await settledAsRead(gone, 'merge a PR', `cd ${TREE} && gh pr merge 44`)).toBeNull()
  expect(await settledAsRead(gone, UNCERTAIN, `cd ${TREE} && gh pr merge 44 "$FLAGS"`)).toBeNull()
  expect(await settledAsRead(gone, UNREAD_SCRIPT, `cd ${TREE} && bun test && gh issue close 44`)).toBeNull()
  expect(await settledAsRead(gone, UNREAD_SCRIPT, `cd ${TREE} && bun test && bash ~/.claude/hooks/lib/merge-when-ready.sh 44 --repo o/r --squash`)).toBeNull()
  expect(await settledAsRead(gone, 'push a branch that could not be read', `cd ${TREE} && git push origin fix/4605`)).toBeNull()
  expect(await settledAsRead(gone, 'push a branch that could not be read', `git -C ${TREE} push origin fix/4605`)).toBeNull()
  expect(await settledAsRead(gone, UNREAD_SCRIPT, `cd ${TREE} && bun test && git branch -D replaced-fix`)).toBeNull()
  // A call held for an effect the reader did read acts on something the worktree's end says nothing of.
  expect(await settledAsRead(gone, 'delete a branch', `cd ${TREE} && git branch -D replaced-fix`)).toBeNull()
  expect(await settledAsRead(gone, 'write to LESSONS.md', `cd ${TREE} && echo x >> ~/.claude/LESSONS.md`)).toBeNull()
})

test('a held call that only mentions a gone worktree, or ran any command outside it, is asked: the folder is where its commands ran, never a path in its text', async () => {
  const gone = { folders: [ROOT] }
  expect(await settledAsRead(gone, UNREAD_SCRIPT, `bash payload/hooks/run-all-tests.sh --against ${TREE}`)).toBeNull()
  expect(await settledAsRead(gone, UNREAD_SCRIPT, `ls ${TREE} && bun test`)).toBeNull()
  expect(await settledAsRead(gone, UNREAD_SCRIPT, `bun test && cd ${TREE} && bun test`)).toBeNull()
  expect(await settledAsRead(gone, UNREAD_SCRIPT, `cd ${TREE} && bun test; cd ${ROOT} && bun run deploy`)).toBeNull()
  expect(await settledAsRead(gone, UNREAD_SCRIPT, `cd ${TREE} && bun test && cd ../fix-4606 && bun test`)).toBeNull()
  expect(await settledAsRead(gone, UNREAD_SCRIPT, `cd "$TREE" && bun test # ${TREE}`)).toBeNull()
  // A home folder that cannot be read leaves every folder unplaced.
  expect(await settledAsRead({ folders: [], home: null }, UNREAD_SCRIPT, 'cd ~/apps/x/.claude/worktrees/fix-4605 && bun test')).toBeNull()
  expect(await settledAsRead({ ...gone, home: null }, UNREAD_SCRIPT, `cd ${TREE} && bun test`)).toBeNull()
})

test('a held call in a worktree that stands is settled when every issue its branch names is closed, and only for a checkout of this repository', async () => {
  const call = `cd ${TREE} && bash payload/hooks/test-merge-when-ready.sh`
  const stands = { folders: [ROOT, TREE], cmds: [words('cd', TREE), words('bash', 'payload/hooks/test-merge-when-ready.sh')] }
  const own = { [TREE]: { issues: [4605], own: true } }
  expect(await settledBy({ ...stands, branches: own, states: { 'o/r#4605': 'closed' } }, 'run a script whose body could not be read', call)).toBe('#4605 is closed or merged')
  expect(await settledBy({ ...stands, branches: own, states: { 'o/r#4605': 'open' } }, 'run a script whose body could not be read', call)).toBeNull()
  // A worktree of another repository names another repository's numbers.
  expect(await settledBy({ ...stands, branches: { [TREE]: { issues: [4605], own: false } }, states: { 'o/r#4605': 'closed' } }, 'run a script whose body could not be read', call)).toBeNull()
  // A branch that could not be read, or that names no issue, settles nothing.
  expect(await settledBy({ ...stands, states: { 'o/r#4605': 'closed' } }, 'run a script whose body could not be read', call)).toBeNull()
  expect(await settledBy({ ...stands, branches: { [TREE]: { issues: [], own: true } } }, 'run a script whose body could not be read', call)).toBeNull()
  // A call that also acts outside the worktree, or only mentions it, is not settled by its branch's issue.
  const closed = { folders: [ROOT, TREE], branches: own, states: { 'o/r#4605': 'closed' as const } }
  expect(await settledAsRead(closed, UNREAD_SCRIPT, `cd ${TREE} && bun test`)).toBe('#4605 is closed or merged')
  expect(await settledAsRead(closed, 'delete a branch', `cd ${TREE} && git push origin --delete replaced-fix`)).toBeNull()
  expect(await settledAsRead(closed, UNREAD_SCRIPT, `cd ${TREE} && bun test && git push origin --delete replaced-fix`)).toBeNull()
  expect(await settledAsRead(closed, UNREAD_SCRIPT, `bun test ${TREE}/payload`)).toBeNull()
})

test('a held call is settled when every pull request or issue its commands name is closed or merged, and asked when any one is open or could not be read', async () => {
  const one = [gh('pr', 'merge', { positionals: ['44'] })]
  const two = [gh('pr', 'close', { positionals: ['44'] }), gh('issue', 'close', { positionals: ['45'] })]
  expect(await settledBy({ cmds: one, states: { 'o/r#44': 'closed' } }, 'merge a PR')).toBe('#44 is closed or merged')
  expect(await settledBy({ cmds: [helper({ positionals: ['44'] })], states: { 'o/r#44': 'closed' } }, 'merge a PR')).toBe('#44 is closed or merged')
  expect(await settledBy({ cmds: two, states: { 'o/r#44': 'closed', 'o/r#45': 'closed' } }, 'close a pull request')).toBe('#44 is closed or merged, and #45 is closed or merged')
  expect(await settledBy({ cmds: two, states: { 'o/r#44': 'closed', 'o/r#45': 'open' } }, 'close a pull request')).toBeNull()
  expect(await settledBy({ cmds: one, states: {} }, 'merge a PR')).toBeNull()
  expect(await settledBy({ cmds: one, states: { 'o/r#44': 'closed' }, slug: null }, 'merge a PR')).toBeNull()
  expect(await settledBy({ cmds: new Error('the reader threw'), states: { 'o/r#44': 'closed' } }, 'merge a PR')).toBeNull()
})

test('a merge whose pull request is open and green is still asked: only a call whose effect could not be told, and whose words name no merge, is settled by a green pull request', async () => {
  const c = { states: { 'o/r#31': 'open' as const }, pr: { 31: GREEN } }
  expect(await settledBy({ ...c, cmds: [gh('pr', 'merge', { positionals: ['31'] })] }, 'merge a PR', 'gh pr merge 31 --squash')).toBeNull()
  expect(await settledBy({ ...c, cmds: [gh('pr', 'ready', { positionals: ['31'] })] }, UNCERTAIN, 'gh pr ready 31 "$FLAGS"')).toBe('pull request #31 is open with every check green')
  // The reader could not tell what it does, and its own words say merge: the merge has not happened, so Dan is asked.
  expect(await settledBy({ ...c, cmds: [gh('pr', 'merge', { positionals: ['31'] })] }, UNCERTAIN, 'gh pr merge 31 "$FLAGS"')).toBeNull()
  expect(await settledBy({ ...c, cmds: [gh('pr', 'view', { positionals: ['31'] })] }, UNCERTAIN, 'gh pr view 31 && gh api graphql -f query="$Q" # mergePullRequest')).toBeNull()
})

test('a pull request with a check that failed, one still running, one with no check at all, and one GitHub would not show are each still asked', async () => {
  const cmds = [gh('pr', 'ready', { positionals: ['31'] })]
  const call = 'gh pr ready 31 "$FLAGS"'
  const withChecks = (checks: unknown[], state = 'OPEN') => ({ cmds, states: { 'o/r#31': 'open' as const }, pr: { 31: JSON.stringify({ state, statusCheckRollup: checks }) } })
  expect(await settledBy(withChecks([{ conclusion: 'SUCCESS' }, { conclusion: 'FAILURE' }]), UNCERTAIN, call)).toBeNull()
  expect(await settledBy(withChecks([{ conclusion: '', state: 'PENDING' }]), UNCERTAIN, call)).toBeNull()
  expect(await settledBy(withChecks([]), UNCERTAIN, call)).toBeNull()
  expect(await settledBy({ cmds, states: { 'o/r#31': 'open' } }, UNCERTAIN, call)).toBeNull()
  expect(await settledBy({ cmds, states: { 'o/r#31': 'open' }, pr: { 31: 'not json' } }, UNCERTAIN, call)).toBeNull()
})

test('a number is read in the repository its command names, and a command whose repository or number cannot be told settles nothing', async () => {
  const here = { 'o/r#44': 'closed' as const }
  // Named apart: this repository's #44 being closed says nothing of the other's.
  expect(await settledBy({ cmds: [gh('pr', 'merge', { positionals: ['44'], named: 'Other/Thing' })], states: here }, 'merge a PR')).toBeNull()
  expect(await settledBy({ cmds: [gh('pr', 'merge', { positionals: ['44'], named: 'Other/Thing' })], states: { 'other/thing#44': 'closed' } }, 'merge a PR')).toBe('other/thing#44 is closed or merged')
  // A repository the reader could not read, a call it could not read, a line that changes folder first, and a call naming no one number.
  expect(await settledBy({ cmds: [gh('pr', 'merge', { positionals: ['44'], named: null })], states: here }, 'merge a PR')).toBeNull()
  expect(await settledBy({ cmds: [helper({ positionals: ['44'], unreadable: true })], states: here }, 'merge a PR')).toBeNull()
  expect(await settledBy({ cmds: [words('cd', '/w/apps/other'), gh('pr', 'merge', { positionals: ['44'] })], states: here }, 'merge a PR')).toBeNull()
  expect(await settledBy({ cmds: [gh('pr', 'merge', { positionals: [] })], states: here }, 'merge a PR')).toBeNull()
  expect(await settledBy({ cmds: [gh('pr', 'merge', { positionals: ['44', '45'] })], states: { ...here, 'o/r#45': 'closed' } }, 'merge a PR')).toBeNull()
  // One command that can be read beside one that cannot is still not settled.
  expect(await settledBy({ cmds: [gh('pr', 'close', { positionals: ['44'] }), gh('pr', 'merge', { positionals: [] })], states: here }, 'merge a PR')).toBeNull()
})

test('a held call that names no pull request, issue or worktree is asked, with GitHub never read: a number that is something else is no issue', async () => {
  const asked: string[] = []
  expect(await settledBy({ asked, cmds: [words('git', 'push', 'origin', '--delete', 'replaced-fix')] }, 'delete a branch')).toBeNull()
  expect(await settledBy({ asked, cmds: [gh('run', 'rerun', { positionals: ['44'] })], states: { 'o/r#44': 'closed' } }, 'rerun a workflow')).toBeNull()
  expect(await settledBy({ asked, cmds: [words('git', 'commit', '-m', 'Fix the gate (#44)')], states: { 'o/r#44': 'closed' } }, 'commit')).toBeNull()
  expect(asked).toEqual([])
})

test('a row saying GitHub could not be read is settled only by the same read answering now: who is signed in, or the one repository the row names', async () => {
  const asked: string[] = []
  const io = (answers: (args: string[]) => boolean) =>
    ({
      gh: async (args: string[]) => {
        asked.push(args.join(' '))
        return answers(args) ? { stdout: 'ok\n' } : { failures: ['gh exited 1'] }
      },
    }) as unknown as MorningIo
  const login = 'Not checked overnight: GitHub was not checked at all: the gh login could not be read (error connecting to api.github.com)'
  const repo = 'Merged pull requests could not be read from GitHub for o/s: HTTP 502.'
  expect(await githubSettles(io(() => true), login)).toBe('GitHub answers now')
  expect(await githubSettles(io(() => false), login)).toBeNull()
  expect(asked).toEqual(['api user --jq .login', 'api user --jq .login'])
  // A repository's own read may have failed for a reason of its own, so it is that repository that must answer.
  expect(await githubSettles(io(a => a[1] === 'repos/o/s'), repo)).toBe('GitHub answers for o/s now')
  expect(await githubSettles(io(a => a[1] === 'user'), repo)).toBeNull()
  expect(asked.slice(2)).toEqual(['api repos/o/s --jq .full_name', 'api repos/o/s --jq .full_name'])
  // Any other row is settled by nothing here, with GitHub never asked, and a gh that throws settles nothing.
  asked.length = 0
  expect(await githubSettles(io(() => true), 'Done overnight, check it: Milestone touched overnight: o/r "Ungrouped"')).toBeNull()
  expect(asked).toEqual([])
  expect(await githubSettles({ gh: async () => Promise.reject(new Error('spawn failed')) } as unknown as MorningIo, login)).toBeNull()
})

// Every open session keeps its morning's count in the same minute, and the only write there is
// replaces a whole file. `between` runs in the gap between one writer's read and its write.
const counting = (files: Record<string, string>, session: string, between?: () => Promise<void>) => {
  const io = {
    sleepDir: async () => '/sleep',
    writeWhole: async (path: string, text: string) => {
      files[path] = text
      return null
    },
  } as unknown as MorningIo
  const $ = {
    fs: {
      exists: async (p: string) => p in files,
      read: async (p: string) => {
        const had = files[p] as string
        await between?.()
        return had
      },
    },
    clock: { now: async () => 1000 },
    session: { id: async () => session },
    ui: { log: () => undefined },
  }
  return { $: $ as never, io }
}
const countsIn = (files: Record<string, string>) =>
  Object.values(files)
    .flatMap(text => text.trim().split('\n'))
    .map(l => JSON.parse(l) as { by: string; asked: number })
    .map(c => `${c.by}:${c.asked}`)
    .sort()

test('two sessions keeping their morning counts in the same moment lose neither: each writes a file of its own for the night', async () => {
  const files: Record<string, string> = {}
  const b = counting(files, 'sb')
  await noteMorningCount(b.$, b.io, 'g/1', 1)
  const first = counting(files, 'sa')
  await noteMorningCount(first.$, first.io, 'g/1', 1)
  // Session sa has read what is kept when sb, another process, adds a line to the file it keeps
  // its count in, and sa writes after it.
  const theirs = Object.keys(files).find(p => files[p]?.includes('"sb"')) as string
  const a = counting(files, 'sa', async () => {
    files[theirs] += `${JSON.stringify({ at: 1000, by: 'sb', asked: 2 })}\n`
  })
  await noteMorningCount(a.$, a.io, 'g/1', 3)
  expect(countsIn(files)).toEqual(['sa:1', 'sa:3', 'sb:1', 'sb:2'])
  expect(Object.keys(files).sort()).toEqual(['/sleep/morning-pickers/g_1/sa.jsonl', '/sleep/morning-pickers/g_1/sb.jsonl'])
})

test('one session keeping two counts at once keeps both, and a night with no generation keeps none', async () => {
  const files: Record<string, string> = {}
  const a = counting(files, 'sa')
  await Promise.all([noteMorningCount(a.$, a.io, 'g1', 1), noteMorningCount(a.$, a.io, 'g1', 2)])
  expect(countsIn(files)).toEqual(['sa:1', 'sa:2'])
  await noteMorningCount(a.$, a.io, null, 5)
  expect(countsIn(files)).toEqual(['sa:1', 'sa:2'])
})

test('a command that still acts on a closed pull request or issue is asked: only a merge, a close, a ready or a branch update is settled by the item being closed', async () => {
  const closed = { 'o/r#44': 'closed' as const }
  const one = (sub: string, act: string) => settledBy({ cmds: [gh(sub, act, { positionals: ['44'] })], states: closed }, `${act} it`)
  for (const [sub, act] of [['pr', 'reopen'], ['issue', 'reopen'], ['pr', 'comment'], ['issue', 'comment'], ['pr', 'edit'], ['issue', 'edit'], ['issue', 'delete'], ['pr', 'review']] as const) expect(await one(sub, act)).toBeNull()
  for (const [sub, act] of [['pr', 'merge'], ['pr', 'close'], ['pr', 'ready'], ['pr', 'update-branch'], ['issue', 'close']] as const) expect(await one(sub, act)).toBe('#44 is closed or merged')
  // One number named by a command the closing settles and by one it does not is still asked.
  expect(await settledBy({ cmds: [gh('pr', 'close', { positionals: ['44'] }), gh('pr', 'reopen', { positionals: ['44'] })], states: closed }, 'close a pull request')).toBeNull()
})

const MERGED_12 = { 'o/r#12': 'closed' as const }
const heldMerge = (call: string) => settledBy({ reads: true, states: MERGED_12 }, 'merge a PR', call)
const MERGE_12 = 'gh pr merge 12 --squash'
const HELPER_12 = 'bash ~/.claude/hooks/lib/merge-when-ready.sh 12 --squash'

test('a merged pull request settles only the merge: a held call that also holds a command the merge does not answer for is asked (#6133)', async () => {
  for (const call of [
    `${MERGE_12} && supabase db push`,
    `${MERGE_12} && npx supabase db push`,
    `${MERGE_12} && psql -f x.sql`,
    `${MERGE_12} && gh workflow run deploy.yml`,
    `${MERGE_12} && gh run rerun 55`,
    `${MERGE_12} && wrangler deploy`,
    `${MERGE_12} && npm run deploy`,
    `${MERGE_12} && git push`,
    `${MERGE_12} && git branch -D fix-12`,
    `${MERGE_12} && ./release.sh`,
    `${MERGE_12} && echo merged > status.txt`,
    `${MERGE_12} && echo merged >> ~/notes.txt`,
    `${MERGE_12} && time git pull`,
    `${MERGE_12}; gh api -X POST repos/o/r/dispatches`,
    `${MERGE_12} && python3 -c "import os"`,
    `${MERGE_12} && tmux new -d x`,
    `${MERGE_12} && rm -rf build`,
    `${MERGE_12} && ls | xargs git rm`,
    `${MERGE_12} && ls | xargs git clean`,
    `${HELPER_12} && supabase db push`,
    `supabase db push && ${HELPER_12}`,
    "bash -c 'gh pr merge 12 && supabase db push'",
  ])
    expect({ call, settled: await heldMerge(call) }).toEqual({ call, settled: null })
})

test('a merged pull request settles a held call whose other commands leave nothing undone: a move between folders, a print, a wait, a git command that stays in its working tree, a plain GitHub read (#6133)', async () => {
  for (const call of [
    MERGE_12,
    HELPER_12,
    `${MERGE_12} && git pull`,
    `${MERGE_12} && git checkout main && git pull`,
    `cd /w/apps/config && ${MERGE_12} --repo o/r`,
    `pushd /w/apps/config && ${MERGE_12} --repo o/r`,
    `${MERGE_12} && echo merged`,
    `${MERGE_12} && printf 'merged\n'`,
    `${MERGE_12} 2>&1 | tail -5`,
    `sleep 30 && ${MERGE_12}`,
    `${MERGE_12}; wait`,
    `${MERGE_12} && gh run list --limit 3`,
    `${MERGE_12}; gh run watch 55`,
    `${MERGE_12} && git status > /dev/null 2>&1`,
    `rtk ${MERGE_12} && rtk git pull`,
    `(${MERGE_12})`,
  ])
    expect({ call, settled: await heldMerge(call) }).toEqual({ call, settled: '#12 is closed or merged' })
})

test('a plain read of the pull request a held call merges leaves nothing undone, so the merge still settles the call; a read of another one, a read with no merge beside it and a change to it do not (#6133)', async () => {
  for (const call of [`${MERGE_12} && gh pr view 12`, `${MERGE_12} && gh pr view 12 --json state`, `${HELPER_12} && gh pr view 12 --json state`, `${MERGE_12} && gh pr checks 12`, `gh pr view 12 && ${MERGE_12}`, `${MERGE_12} && gh pr close 12`])
    expect({ call, settled: await heldMerge(call) }).toEqual({ call, settled: '#12 is closed or merged' })
  const bothClosed = { reads: true as const, states: { 'o/r#12': 'closed' as const, 'o/r#13': 'closed' as const } }
  for (const call of [`${MERGE_12} && gh pr view 13`, 'gh pr view 12', 'gh pr view 12 --json state && echo ok', `${MERGE_12} && gh pr comment 12 --body done`, `${MERGE_12} && gh pr edit 12 --add-label shipped`])
    expect({ call, settled: await settledBy(bothClosed, 'merge a PR', call) }).toEqual({ call, settled: null })
  const closed = { reads: true as const, states: { 'o/r#31': 'closed' as const } }
  for (const call of ['gh pr ready 31 && gh pr view 31 && ./notify.sh', 'gh pr view 31 && ./notify.sh'])
    expect({ call, settled: await settledBy(closed, UNCERTAIN, call) }).toEqual({ call, settled: null })
})

test('a call the reader could not tell is settled as before by its pull request or its worktree, except where it plainly holds a database change, a deploy or a workflow start (#6133)', async () => {
  const green = { reads: true as const, states: { 'o/r#31': 'open' as const }, pr: { 31: GREEN } }
  const closed = { reads: true as const, states: { 'o/r#31': 'closed' as const } }
  const gone = { reads: true as const, folders: [ROOT] }
  const READY = 'gh pr ready 31'
  for (const more of ['./notify.sh', 'make lint', 'git push origin fix-31']) {
    expect({ more, settled: await settledBy(green, UNCERTAIN, `${READY} && ${more}`) }).toEqual({ more, settled: 'pull request #31 is open with every check green' })
    expect({ more, settled: await settledBy(closed, UNCERTAIN, `${READY} && ${more}`) }).toEqual({ more, settled: '#31 is closed or merged' })
  }
  expect(await settledBy(gone, UNREAD_SCRIPT, `cd ${TREE} && bun test && ./notify.sh`)).toBe(GONE_SAID)
  for (const more of ['supabase db push', 'npx supabase db push', 'psql -f x.sql', 'gh workflow run deploy.yml', 'gh run rerun 55', 'wrangler deploy', 'npm run deploy']) {
    expect({ more, settled: await settledBy(green, UNCERTAIN, `${READY} && ${more}`) }).toEqual({ more, settled: null })
    expect({ more, settled: await settledBy(closed, UNCERTAIN, `${READY} && ${more}`) }).toEqual({ more, settled: null })
  }
  for (const more of ['supabase db push', 'psql -f x.sql', 'wrangler deploy', 'npm run deploy'])
    expect({ more, settled: await settledBy(gone, UNREAD_SCRIPT, `cd ${TREE} && bun test && ${more}`) }).toEqual({ more, settled: null })
})

test('the morning picker tool says a held database change is always asked, whatever is recommended (#6116)', () => {
  expect(MORNING_PICKER_DESCRIPTION).toContain(
    'A row that gives no reason he is needed is settled on your recommendation instead, and he is not asked; a row already put to him, a 3.n question during an interview he asked for, and a database change sleep mode held because it deletes data or could not be told to delete nothing, are asked all the same, and such a database change is refused unless its "needs" is "cannot-be-undone".',
  )
})
