// Draws the leave_branch question of scope modes for one real branch, for
// tests/test-winddown-branch-state.sh: git is run for real in the folder given, and GitHub's pull
// requests are answered here by the word given, never by the network.
// Usage: node winddown-branch-state-probe.ts <root> <branch> <none|open|merged|fails> <recommend> <reason>

import { spawnSync } from 'node:child_process'
import { branchQuestion, readBranchState, type Run } from '../payload/mods/scope-modes/hooks/branchasked.ts'

const [root = '', branch = '', gh = 'none', recommend = '', reason = ''] = process.argv.slice(2)
const PRS: Record<string, { number: number; state: string }[]> = { none: [], open: [{ number: 40, state: 'OPEN' }], merged: [{ number: 40, state: 'MERGED' }] }

const run: Run = async argv => {
  if (argv[0] === 'gh') return gh === 'fails' ? { exitCode: 1, stdout: '', stderr: 'error connecting to api.github.com' } : { exitCode: 0, stdout: JSON.stringify(PRS[gh] ?? []), stderr: '' }
  const r = spawnSync(argv[0] as string, argv.slice(1), { encoding: 'utf8' })
  return { exitCode: r.status ?? -1, stdout: r.stdout ?? '', stderr: r.stderr ?? '' }
}

const state = await readBranchState(run, { root }, 'o/r', branch)
const drawn = branchQuestion({ branch, repo: 'o/r', state, files: [], recommend, reason })
console.log('fault' in drawn ? `NOT DRAWN: ${drawn.fault}` : drawn.question)
