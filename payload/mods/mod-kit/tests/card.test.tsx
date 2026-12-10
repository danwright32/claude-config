import { expect, mock } from 'claude-code/testing'
import { test } from './hang-ceiling.ts'
import type { On, Register } from 'claude-code'

// A stand-in guard that blocks every Bash call through the kit, as the real guards do.
const guard: { name: string; register: Register } = {
  name: 'fake-guard',
  register: on => {
    on('tool.call', { tool: 'Bash' }, async ($, e) => {
      await $.modkit.blocked({
        toolUseId: String(e.tool_use_id),
        guard: 'Secret guard',
        reason: 'This would print GITHUB_TOKEN.',
        safeWay: 'Check it without printing: test -n, its length, or gh auth status.',
      })
      return { deny: 'Blocked: this would print GITHUB_TOKEN. Check it without printing: test -n, its length, or gh auth status.' }
    })
  },
}

const row = (id: string) => ({
  plugin: 'mod-kit',
  component: 'ToolResult' as const,
  props: { tool_use_id: id, tool: 'Bash', output: 'Blocked: this would print GITHUB_TOKEN.', isErrored: true },
})

test('a blocked call is drawn as the grey card on every surface', { plugins: [guard] }, async ($, on) => {
  on('tool.call', () => ({ result: 'ran', text: 'ran' }) as never)
  // Claude Code's own row, beneath the kit: what is drawn when no guard blocked the call.
  on('ui.render', ($, e) => {
    const { Text } = $.ui.resolve(e)
    return <Text>engine row</Text>
  })
  await $.tool.call({ tool: 'Bash', command: 'echo $GITHUB_TOKEN', tool_use_id: 't1' } as never)
  for (const surface of ['terminal', 'desktop'] as const) {
    const ui = await $.ui.mount({ ...row('t1'), surface } as never)
    expect(await ui.find({ text: 'Blocked by Secret guard' })).toBeDefined()
    expect(await ui.find({ text: 'This would print GITHUB_TOKEN.' })).toBeDefined()
    expect(await ui.find({ text: /test -n/ })).toBeDefined()
    await ui.unmount()
  }
})

// A note under the safe way: something the guard could not do, such as tell the other session.
const noting: { name: string; register: Register } = {
  name: 'noting-guard',
  register: on => {
    on('tool.call', { tool: 'Bash' }, async ($, e) => {
      await $.modkit.blocked({
        toolUseId: String(e.tool_use_id),
        guard: 'Collision guard',
        reason: 'Another session is working on app.ts.',
        safeWay: 'Move this work to its own worktree and redo it there.',
        note: 'The other session could not be told: Classifier unavailable.',
      })
      return { deny: 'Blocked.' }
    })
  },
}

test('a note is drawn on the card under the safe way', { plugins: [noting] }, async ($, on) => {
  on('tool.call', () => ({ result: 'ran', text: 'ran' }) as never)
  on('ui.render', ($, e) => {
    const { Text } = $.ui.resolve(e)
    return <Text>engine row</Text>
  })
  await $.tool.call({ tool: 'Bash', command: 'x', tool_use_id: 'n1' } as never)
  const ui = await $.ui.mount({ ...row('n1'), surface: 'terminal' } as never)
  expect(await ui.find({ text: 'The other session could not be told: Classifier unavailable.' })).toBeDefined()
  await ui.unmount()
})

// #698: the settled look of the blocked card (docs/mods-design.md, Guard surfaces): a grey rounded
// border, the title in bold, the reason in the terminal's own colour, then the safe way and any note
// in dim text. Only the words were checked, so plain text or a coloured border would have passed.
test('the blocked card keeps its settled look on every surface: a grey round border, the safe way and the note dim', { plugins: [noting] }, async ($, on) => {
  on('tool.call', () => ({ result: 'ran', text: 'ran' }) as never)
  on('ui.render', ($, e) => {
    const { Text } = $.ui.resolve(e)
    return <Text>engine row</Text>
  })
  await $.tool.call({ tool: 'Bash', command: 'x', tool_use_id: 'look1' } as never)
  for (const surface of ['terminal', 'desktop'] as const) {
    const ui = await $.ui.mount({ ...row('look1'), surface } as never)
    const box = await ui.find({ type: 'Box' })
    expect(box?.props.borderStyle).toBe('round')
    expect(box?.props.borderColor).toBe('gray')
    const texts = await ui.findAll({ type: 'Text' })
    const leaf = (text: string) => texts.find(t => t.text === text && t.children.every(c => typeof c === 'string'))
    const lineOf = (text: string) => texts.find(t => t.text === text && t.children.some(c => typeof c !== 'string'))
    expect(lineOf('Blocked by Collision guard')?.props.bold).toBe(true)
    expect(leaf('Blocked by Collision guard')?.props.color).toBeUndefined()
    expect(leaf('Another session is working on app.ts.')?.props.dimColor).toBeFalsy()
    expect(leaf('Another session is working on app.ts.')?.props.color).toBeUndefined()
    expect(leaf('Move this work to its own worktree and redo it there.')?.props.dimColor).toBe(true)
    expect(leaf('The other session could not be told: Classifier unavailable.')?.props.dimColor).toBe(true)
    await ui.unmount()
  }
})

test('a call no guard blocked is left to Claude Code', { plugins: [guard] }, async ($, on) => {
  // Claude Code's own row, beneath the kit: what is drawn when no guard blocked the call.
  on('ui.render', ($, e) => {
    const { Text } = $.ui.resolve(e)
    return <Text>engine row</Text>
  })
  const ui = await $.ui.mount({ ...row('other'), surface: 'terminal' } as never)
  expect(await ui.find({ text: /Blocked by/ })).toBeUndefined()
  expect(await ui.find({ text: 'engine row' })).toBeDefined()
  await ui.unmount()
})

// The shared command reader, reached as a noun so every guard uses the one copy (L613).
const reader: { name: string; register: Register } = {
  name: 'reader',
  register: on => {
    on('tool.call', { tool: 'Bash' }, async ($, e) => ({ deny: JSON.stringify(await $.modkit.commands({ command: String((e as { command?: string }).command) })) }))
  },
}

test('the command reader is shared as $.modkit.commands', { plugins: [reader] }, async ($, on) => {
  on('tool.call', () => ({ result: 'ran', text: 'ran' }) as never)
  const r = (await $.tool.call({ tool: 'Bash', command: 'sudo cat .env && git status' } as never)) as { deny?: string; text?: string }
  expect(JSON.parse(r.deny ?? r.text ?? '[]')).toEqual([['cat', '.env'], ['git', 'status']])
})

// #1834: the write reader reads a line as the shell Claude Code runs it in does, which mod-kit
// finds from the session's environment, so an unquoted value is split into words under bash only.
const writesReader: { name: string; register: Register } = {
  name: 'writes-reader',
  register: on => {
    on('tool.call', { tool: 'Bash' }, async ($, e) => {
      const w = await $.modkit.writes({ command: String((e as { command?: string }).command), cwd: '/w', home: '/h' })
      return { deny: JSON.stringify((w.runs ?? []).map(r => r.args.map(a => a.path))) }
    })
  },
}
const handedUnder = async ($: unknown, on: On, env: Record<string, string>) => {
  mock.env(on, env)
  on('tool.call', () => ({ result: 'ran', text: 'ran' }) as never)
  const r = (await ($ as { tool: { call: (e: never) => Promise<{ deny?: string; text?: string }> } }).tool.call({ tool: 'Bash', command: 'F="a.ts b.ts"; python3 gen.py $F' } as never))
  return JSON.parse(r.deny ?? r.text ?? '[]') as unknown
}
test("$.modkit.writes splits an unquoted value when the session's shell is bash", { plugins: [writesReader] }, async ($, on) => {
  expect(await handedUnder($, on, { SHELL: '/bin/bash', HOME: '/h' })).toEqual([['/w/a.ts', '/w/b.ts']])
})
test("$.modkit.writes keeps an unquoted value whole when the session's shell is zsh", { plugins: [writesReader] }, async ($, on) => {
  expect(await handedUnder($, on, { SHELL: '/bin/zsh', HOME: '/h' })).toEqual([['/w/a.ts b.ts']])
})
test('$.modkit.writes follows CLAUDE_CODE_SHELL over SHELL', { plugins: [writesReader] }, async ($, on) => {
  expect(await handedUnder($, on, { CLAUDE_CODE_SHELL: '/bin/bash', SHELL: '/bin/zsh', HOME: '/h' })).toEqual([['/w/a.ts', '/w/b.ts']])
})
// #4469: each read of the environment is a turn on the session's one hooks worker, so the two are
// asked together and the noun waits behind other mods' work once.
test('$.modkit.writes asks for both shell variables at once, before either is answered', { plugins: [writesReader] }, async ($, on) => {
  const env: Record<string, string> = { CLAUDE_CODE_SHELL: '/bin/bash', SHELL: '/bin/zsh' }
  const seen: string[] = []
  on('env.get', async ($, e) => {
    const name = (e as unknown as { name: string }).name
    seen.push(`asked ${name}`)
    // The first ask is held until the second arrives, for a bounded number of turns of the queue.
    for (let i = 0; i < 100 && seen.filter(s => s.startsWith('asked ') && s.endsWith('SHELL')).length < 2; i++) await Promise.resolve()
    seen.push(`answered ${name}`)
    return { value: env[name] } as never
  })
  on('tool.call', () => ({ result: 'ran', text: 'ran' }) as never)
  const r = (await ($ as unknown as { tool: { call: (e: never) => Promise<{ deny?: string; text?: string }> } }).tool.call({ tool: 'Bash', command: 'F="a.ts b.ts"; python3 gen.py $F' } as never))
  expect(JSON.parse(r.deny ?? r.text ?? '[]')).toEqual([['/w/a.ts', '/w/b.ts']])
  expect(seen.filter(s => s.endsWith('SHELL')).slice(0, 2)).toEqual(['asked CLAUDE_CODE_SHELL', 'asked SHELL'])
})

// #3478: where a mv puts a file is read from the words alone. The second fix round settled it
// against the disk, with no deadline on the look; the third took that out, and a reader that words
// a move as one (ask before saving) now does so only when nothing else in the command can remove,
// move, empty or write over anything, so a folder reached through a link cannot be emptied behind
// the move it was told of.
const movesReader: { name: string; register: Register } = {
  name: 'moves-reader',
  register: on => {
    on('tool.call', { tool: 'Bash' }, async ($, e) => {
      const command = String((e as { command?: string }).command)
      // The positive control: a call the kit answers by asking the disk, through the same recorders.
      if (command.startsWith('tree ')) return { deny: JSON.stringify(await $.modkit.workingTree({ path: command.slice(5) })) }
      const w = await $.modkit.writes({ command, cwd: '/w', home: '/h' })
      return { deny: JSON.stringify(w.changes.filter(c => c.to !== undefined).map(c => c.word)) }
    })
  },
}
const movedOn = async ($: unknown, on: On, links: Record<string, string>, command: string) => {
  mock.env(on, { SHELL: '/bin/zsh', HOME: '/h' })
  const folders = ['/', '/h', '/h/Desktop', '/h/Desktop/archive', '/h/notes']
  // Every look at the disk is recorded, whichever way it asks (lessons review of 4ad8a11055: only
  // fs.stat was, so a reader gone back to asking whether a path is there would have passed).
  const asked: string[] = []
  on('fs.exists', ($, e) => {
    asked.push(`exists ${e.path}`)
    return { value: folders.includes(e.path) || links[e.path] !== undefined } as never
  })
  on('fs.list', ($, e) => {
    asked.push(`list ${e.path}`)
    return { value: [] } as never
  })
  on('fs.stat', ($, e) => {
    asked.push(`stat ${e.path}`)
    const leads = links[e.path]
    if (leads === undefined && !folders.includes(e.path)) throw new Error(`ENOENT: ${e.path}`)
    return { value: { kind: 'dir', size: 0, mtimeMs: 0, isLink: leads !== undefined, ...(e.resolve ? { realPath: leads ?? e.path } : {}) } } as never
  })
  on('tool.call', () => ({ result: 'ran', text: 'ran' }) as never)
  const r = await ($ as { tool: { call: (e: never) => Promise<{ deny?: string; text?: string }> } }).tool.call({ tool: 'Bash', command } as never)
  return { moved: JSON.parse(r.deny ?? r.text ?? '[]') as unknown, asked }
}
test('$.modkit.writes reads a move from the words alone, asking the disk nothing, so a link is left for the reader (#3478)', { plugins: [movesReader] }, async ($, on) => {
  const r = await movedOn($, on, { '/h/Desktop/link': '/h/Desktop/archive' }, 'mv ~/notes/*.md ~/Desktop/link/ && rm -rf ~/Desktop/archive')
  expect(r.moved).toEqual(['~/notes/*.md'])
  expect(r.asked).toEqual([])
})
test('$.modkit.writes asks the disk nothing for a command that moves nothing (#3478)', { plugins: [movesReader] }, async ($, on) => {
  expect((await movedOn($, on, {}, 'rm -rf ~/Desktop/archive && echo x > ~/notes/a.md')).asked).toEqual([])
})
// The control for the two above (lessons review of a38570eb00): in the same setup a look the kit does
// make is recorded, so their empty lists are a measurement and not recorders that are never reached.
test('a look the kit does make is recorded by the same setup, so an empty list above means none was made (#3478)', { plugins: [movesReader] }, async ($, on) => {
  const r = await movedOn($, on, {}, 'tree /h/notes/a.md')
  expect(r.moved).toBe(null)
  expect(r.asked).toContain('exists /h/notes/.git')
})

// #698: a reader that judges what a heredoc feeds asks for its body through the kit, as plain data.
const heredocReader: { name: string; register: Register } = {
  name: 'heredoc-reader',
  register: on => {
    on('tool.call', { tool: 'Bash' }, async ($, e) => ({ deny: JSON.stringify(await $.modkit.pipeline({ command: String((e as { command?: string }).command) })) }))
  },
}

// #712: and the program each command runs, read once by the kit, with what that program can do.
test("a heredoc's body, and the program each command runs, are shared on $.modkit.pipeline's commands", { plugins: [heredocReader] }, async ($, on) => {
  on('tool.call', () => ({ result: 'ran', text: 'ran' }) as never)
  const r = (await $.tool.call({ tool: 'Bash', command: "python3 - <<'EOF'\nimport os; os.system('ls')\nEOF" } as never)) as { deny?: string; text?: string }
  expect(JSON.parse(r.deny ?? r.text ?? '[]')).toEqual([
    {
      words: ['python3', '-', '<<EOF'],
      heredocs: [{ word: 2, body: "import os; os.system('ls')", quoted: true }],
      language: 'python',
      program: { text: "import os; os.system('ls')", stdin: true },
      verdict: { does: 'run a process', seen: 'os.system' },
      asWritten: true,
    },
  ])
})

// #3093: a guard that must know every value a line sets asks for the commands that only set one,
// which the kit otherwise leaves out, with or without the folder the call starts in.
const settingReader: { name: string; register: Register } = {
  name: 'setting-reader',
  register: on => {
    on('tool.call', { tool: 'Bash' }, async ($, e) => {
      const command = String((e as { command?: string }).command)
      const words = (cs: { words: string[]; env?: string[] }[]) => cs.map(c => [c.words, c.env ?? null])
      return {
        deny: JSON.stringify({
          plain: words(await $.modkit.pipeline({ command })),
          asked: words(await $.modkit.pipeline({ command, assignments: true })),
          askedIn: words(await $.modkit.pipeline({ command, cwd: '/w', home: '/h', assignments: true })),
        }),
      }
    })
  },
}

test('$.modkit.pipeline gives the commands that only set a value when asked for them (#3093)', { plugins: [settingReader] }, async ($, on) => {
  on('tool.call', () => ({ result: 'ran', text: 'ran' }) as never)
  const r = (await $.tool.call({ tool: 'Bash', command: 'A=1; B=2 true' } as never)) as { deny?: string; text?: string }
  const both = [[['A=1'], null], [['true'], ['B=2']]]
  expect(JSON.parse(r.deny ?? r.text ?? '{}')).toEqual({ plain: [[['true'], ['B=2']]], asked: both, askedIn: both })
})

// #726: the working tree a path sits in, asked of the disk through the kit. The reader stands in
// for ask before saving, and the disk is the test's: a .git folder at /tmp/repo and nowhere else.
const treeReader: { name: string; register: Register } = {
  name: 'tree-reader',
  register: on => {
    on('tool.call', { tool: 'Bash' }, async ($, e) => {
      try {
        return { deny: JSON.stringify(await $.modkit.workingTree({ path: String((e as { command?: string }).command) })) }
      } catch (err) {
        return { deny: `refused: ${String((err as Error).message ?? err)}` }
      }
    })
  },
}

test('the working tree a path sits in is shared as $.modkit.workingTree, a look the disk cannot answer refused', { plugins: [treeReader] }, async ($, on) => {
  on('tool.call', () => ({ result: 'ran', text: 'ran' }) as never)
  on('fs.exists', ($, e) => {
    if (e.path === '/locked/.git') throw new Error('the disk is gone')
    return { value: e.path === '/tmp/repo/.git' } as never
  })
  const ask = async (path: string) => {
    const r = (await $.tool.call({ tool: 'Bash', command: path } as never)) as { deny?: string; text?: string }
    return r.deny ?? r.text
  }
  expect(await ask('/tmp/repo/docs/CLAUDE.md')).toBe('"/tmp/repo"')
  expect(await ask('/tmp/backup/CLAUDE.md')).toBe('null')
  // The engine skips a hook that throws, so the failed look reaches the kit as no answer at all;
  // either way it is refused, never taken for "no checkout".
  expect(await ask('/locked/CLAUDE.md')).toMatch(/^refused: /)
  expect(await ask('relative/CLAUDE.md')).toBe('refused: a working tree is found from an absolute path, not relative/CLAUDE.md')
})

// #978: where a checkout stands, read once by the kit for every mod. The reader stands in for the
// design round guard; the disk (a .git folder at /tmp/repo) and git's answers are the test's.
const branchReader: { name: string; register: Register } = {
  name: 'branch-reader',
  register: on => {
    on('tool.call', { tool: 'Bash' }, async ($, e) => {
      try {
        return { deny: JSON.stringify(await $.modkit.branch({ path: String((e as { command?: string }).command) })) }
      } catch (err) {
        return { deny: `refused: ${String((err as Error).message ?? err)}` }
      }
    })
  },
}

test('where a checkout stands is shared as $.modkit.branch: null in no checkout, git asked with a bound in one', { plugins: [branchReader] }, async ($, on) => {
  on('tool.call', () => ({ result: 'ran', text: 'ran' }) as never)
  on('fs.exists', ($, e) => {
    if (e.path === '/locked/.git') throw new Error('the disk is gone')
    return { value: e.path === '/tmp/repo/.git' } as never
  })
  const runs: { argv: string; timeoutMs?: number }[] = []
  const out = (stdout: string) => ({ value: { exitCode: 0, stdout, stderr: '', isStdoutTruncated: false, isStderrTruncated: false } }) as never
  on('process.run', ($, e) => {
    runs.push({ argv: e.argv.join(' '), timeoutMs: e.init?.timeoutMs })
    const sub = e.argv.slice(3).join(' ')
    if (sub === 'branch --show-current') return out('41-header\n')
    if (sub === 'worktree list --porcelain') return out('worktree /tmp/repo\nHEAD a\n')
    if (sub.startsWith('rev-parse --path-format=absolute')) return out('/tmp/repo/.git/HEAD\n/tmp/repo/.git/refs/remotes/origin/HEAD\n/tmp/repo/.git/reftable/tables.list\n/tmp/repo/.git\n')
    return out('origin/main\n')
  })
  // The files the answer stands on (#4469), as the engine's own $.fs reads them.
  const texts: Record<string, string> = { '/tmp/repo/.git/HEAD': 'ref: refs/heads/41-header\n', '/tmp/repo/.git/refs/remotes/origin/HEAD': 'ref: refs/remotes/origin/main\n' }
  on('fs.read', ($, e) => (texts[e.path] === undefined ? ({ deny: `ENOENT: ${e.path}` } as never) : ({ value: texts[e.path] } as never)))
  on('fs.stat', ($, e) => (e.path === '/tmp/repo/.git' ? ({ value: { kind: 'dir', size: 0, mtimeMs: 0, isLink: false } } as never) : ({ deny: `ENOENT: ${e.path}` } as never)))
  const ask = async (path: string) => {
    const r = (await $.tool.call({ tool: 'Bash', command: path } as never)) as { deny?: string; text?: string }
    return r.deny ?? r.text
  }
  const answer = { root: '/tmp/repo', main: '/tmp/repo', branch: '41-header', defaultBranch: 'main', isDefault: false, issues: [41] }
  expect(JSON.parse(String(await ask('/tmp/repo/app/page.tsx')))).toEqual(answer)
  expect(runs.map(r => r.argv).sort()).toEqual([
    'git -C /tmp/repo branch --show-current',
    'git -C /tmp/repo rev-parse --path-format=absolute --git-path HEAD --git-path refs/remotes/origin/HEAD --git-path reftable/tables.list --git-common-dir',
    'git -C /tmp/repo symbolic-ref --short refs/remotes/origin/HEAD',
    'git -C /tmp/repo worktree list --porcelain',
  ])
  // Each read is bounded well inside the 10 seconds a noun has (docs/mods-design.md, standing rule 4).
  for (const r of runs) expect(r.timeoutMs).toBe(3_000)
  // Asked again, for another file of the checkout: the kept answer, and no process started (#4469).
  runs.length = 0
  expect(JSON.parse(String(await ask('/tmp/repo/lib/other.ts')))).toEqual(answer)
  expect(runs).toEqual([])
  // The branch switched since: git is asked again.
  texts['/tmp/repo/.git/HEAD'] = 'ref: refs/heads/52-footer\n'
  await ask('/tmp/repo/app/page.tsx')
  expect(runs.length).toBe(4)
  runs.length = 0
  expect(await ask('/tmp/backup/page.tsx')).toBe('null')
  expect(runs).toEqual([])
  expect(await ask('/locked/page.tsx')).toMatch(/^refused: /)
})

// #951: a session's repository, read once by the kit for every mod: the GitHub repository and the
// name, each its own answer. The reader stands in for a mod, handing the kit what
// $.session.repo() gives.
const repoReader: { name: string; register: Register } = {
  name: 'repo-reader',
  register: on => {
    on('tool.call', { tool: 'Bash' }, async ($, e) => ({ deny: JSON.stringify(await $.modkit.repo(JSON.parse(String((e as { command?: string }).command)))) }))
  },
}

test("a session's repository is read as $.modkit.repo: its GitHub repository and its name, each its own answer", { plugins: [repoReader] }, async ($, on) => {
  on('tool.call', () => ({ result: 'ran', text: 'ran' }) as never)
  const ask = async (repo: unknown) => {
    const r = (await $.tool.call({ tool: 'Bash', command: JSON.stringify(repo) } as never)) as { deny?: string; text?: string }
    return JSON.parse(r.deny ?? r.text ?? 'null')
  }
  expect(await ask({ root: `${'/Users'}/x/Apps/folder`, remote: 'git@github.com:danwright32/Overture.git' })).toEqual({ github: 'danwright32/Overture', name: 'Overture' })
  expect(await ask({ root: `${'/Users'}/x/Apps/claude-config/.claude/worktrees/agent-1`, remote: null })).toEqual({ github: null, name: 'claude-config' })
  expect(await ask({ remote: 'https://gitlab.com/team/thing.git' })).toEqual({ github: null, name: 'thing' })
})

// #961: a gh command, a repository as gh spells one and a github.com link, each read by the kit for
// every mod. The reader stands in for a mod, naming the noun and its input.
const ghReader: { name: string; register: Register } = {
  name: 'gh-reader',
  register: on => {
    on('tool.call', { tool: 'Bash' }, async ($, e) => {
      const { noun, input } = JSON.parse(String((e as { command?: string }).command)) as { noun: 'gh' | 'ghRepo' | 'linkRepo'; input: never }
      const answer = noun === 'gh' ? await $.modkit.gh(input) : noun === 'ghRepo' ? await $.modkit.ghRepo(input) : await $.modkit.linkRepo(input)
      return { deny: JSON.stringify(answer === undefined ? 'none' : answer) }
    })
  },
}

test('a gh command, a repository gh names and a github.com link are read as $.modkit.gh, ghRepo and linkRepo', { plugins: [ghReader] }, async ($, on) => {
  on('tool.call', () => ({ result: 'ran', text: 'ran' }) as never)
  const ask = async (noun: string, input: unknown) => {
    const r = (await $.tool.call({ tool: 'Bash', command: JSON.stringify({ noun, input }) } as never)) as { deny?: string; text?: string }
    return JSON.parse(r.deny ?? r.text ?? 'null')
  }
  expect(await ask('gh', { words: ['gh', '-R', 'O/R', 'pr', 'merge', '5', '--squash'] })).toEqual({ sub: 'pr', act: 'merge', flags: [{ name: '-R', value: 'O/R' }, { name: '--squash', value: true }], positionals: ['5'], named: 'o/r', unreadable: false })
  expect((await ask('gh', { words: ['gh', 'api', '-X', 'PUT', 'repos/o/r/pulls/5/merge'] })).api).toEqual({ method: 'PUT', endpoint: 'repos/o/r/pulls/5/merge', fields: [], input: false, repo: 'o/r', query: null })
  expect(await ask('gh', { words: ['git', 'status'] })).toBe('none')
  expect(await ask('ghRepo', { spelling: 'git@github.com:O/R.git' })).toBe('o/r')
  expect(await ask('ghRepo', { spelling: 'https://gitlab.com/o/r' })).toBeNull()
  expect(await ask('linkRepo', { link: 'https://github.com/Owner/Repo/pull/5' })).toBe('Owner/Repo')
  expect(await ask('linkRepo', { link: 'https://gitlab.com/o/r/pull/5' })).toBeNull()
})

// Any mod's own tool result drawn as the boxed card (#663), from plain data: a title whose runs can
// carry colour (a state word leading it), then body lines. The blocked card is one use of it.
// A plugin in a test runs in its own environment, so the card is spelled inside the hook.
const carder: { name: string; register: Register } = {
  name: 'carder',
  register: on => {
    on('tool.call', { tool: 'Bash' }, async ($, e) => {
      const command = String((e as { command?: string }).command)
      try {
        const live = {
          toolUseId: String(e.tool_use_id),
          title: [{ text: 'Live:', color: 'success', bold: true }, { text: ' Filter bookings by venue' }],
          lines: [[{ text: 'The bookings list now filters by venue.' }], [{ text: 'See it: ' }, { text: 'https://slate.example.com', color: 'suggestion' }], [{ text: 'a dim line', dim: true }]],
        }
        await $.modkit.card(command === 'card' ? live : JSON.parse(command))
      } catch (err) {
        return { deny: `refused: ${String((err as Error).message ?? err)}` }
      }
      return { deny: 'carded' }
    })
  },
}

const resultRow = (id: string) => ({
  plugin: 'mod-kit',
  component: 'ToolResult' as const,
  props: { tool_use_id: id, tool: 'mcp__carder__card', output: 'card text', isErrored: false },
})

test("a mod's own tool result is drawn as the boxed card, its title's runs keeping their colour, on every surface", { plugins: [carder] }, async ($, on) => {
  on('tool.call', () => ({ result: 'ran', text: 'ran' }) as never)
  on('ui.render', ($, e) => {
    const { Text } = $.ui.resolve(e)
    return <Text>engine row</Text>
  })
  const made = (await $.tool.call({ tool: 'Bash', command: 'card', tool_use_id: 'k1' } as never)) as { deny?: string; text?: string }
  expect(made.deny ?? made.text).toBe('carded')
  for (const surface of ['terminal', 'desktop'] as const) {
    const ui = await $.ui.mount({ ...resultRow('k1'), surface } as never)
    expect(await ui.find({ text: 'engine row' })).toBeUndefined()
    const box = await ui.find({ type: 'Box' })
    expect(box?.props.borderStyle).toBe('round')
    expect(box?.props.borderColor).toBe('gray')
    // A run is a leaf Text nested in its line's Text, so a line wraps as one piece of text.
    const texts = await ui.findAll({ type: 'Text' })
    const leaf = (text: string) => texts.find(t => t.text === text && t.children.every(c => typeof c === 'string'))
    const lineOf = (text: string) => texts.find(t => t.text === text && t.children.some(c => typeof c !== 'string'))
    expect(leaf('Live:')?.props.color).toBe('success')
    expect(leaf('Live:')?.props.bold).toBe(true)
    // The whole title is one line of bold text, the state word leading it.
    expect(lineOf('Live: Filter bookings by venue')?.props.bold).toBe(true)
    expect(leaf(' Filter bookings by venue')?.props.color).toBeUndefined()
    expect(leaf('The bookings list now filters by venue.')).toBeDefined()
    expect(lineOf('See it: https://slate.example.com')).toBeDefined()
    expect(leaf('https://slate.example.com')?.props.color).toBe('suggestion')
    expect(leaf('a dim line')?.props.dimColor).toBe(true)
    await ui.unmount()
  }
})

// #1563: the one card drawn with a border of its own colour, the Goal accomplished box Dan asked to
// see green (2026-10-23), named as a theme key so it follows his theme. Every other card stays grey.
test('a card may name its border colour, drawn on every surface; a border that is not a colour is refused (#1563)', { plugins: [carder] }, async ($, on) => {
  on('tool.call', () => ({ result: 'ran', text: 'ran' }) as never)
  on('ui.render', ($, e) => {
    const { Text } = $.ui.resolve(e)
    return <Text>engine row</Text>
  })
  const green = { toolUseId: 'g1', border: 'success', title: [{ text: 'GOAL ACCOMPLISHED', color: 'success', bold: true }], lines: [[{ text: 'Close issue 12' }]] }
  const made = (await $.tool.call({ tool: 'Bash', command: JSON.stringify(green), tool_use_id: 'g1' } as never)) as { deny?: string; text?: string }
  expect(made.deny ?? made.text).toBe('carded')
  for (const surface of ['terminal', 'desktop'] as const) {
    const ui = await $.ui.mount({ ...resultRow('g1'), surface } as never)
    const box = await ui.find({ type: 'Box' })
    expect(box?.props.borderStyle).toBe('round')
    expect(box?.props.borderColor).toBe('success')
    await ui.unmount()
  }
  for (const border of ['', 3, null]) {
    const r = (await $.tool.call({ tool: 'Bash', command: JSON.stringify({ ...green, toolUseId: 'g2', border }), tool_use_id: 'g2' } as never)) as { deny?: string }
    expect(String(r.deny)).toMatch(/refused: .*border/)
  }
})

// #2512: on 2026-11-09 the Goal accomplished box reached Dan as Claude Code's own collapsed text
// row, its goal and shipped lines hidden under "+5 lines", where the green card should have been.
// The card was kept in the module's memory, and Claude Code reloads a mod's code mid session (a sync
// delivering mod-kit, at a busy session's turn end), running it again in a fresh module whose memory
// is empty, and draws every row again at the load. job-watcher measured the same reload (#1695).
// So a card is kept where the engine holds it for the session, $.state, and a reload still draws it.
const CARD_STATE = (e: unknown) => (e as { plugin?: string }).plugin === 'mod-kit' && (e as { key?: string }).key === 'cards'
const earlierCopy = (on: On, recorded: Record<string, unknown>) =>
  on('state.get', async ($, e, next) => {
    const answer = (await next(e)) as { value?: { version?: number } }
    // What an earlier copy of the module left, until this copy writes the card itself.
    const id = String((e as { id?: string }).id)
    return (CARD_STATE(e) && answer.value?.version === 0 && id in recorded ? { value: { value: recorded[id], version: 1 } } : answer) as never
  })

test('a card an earlier copy of mod-kit recorded is still drawn after a reload, and a malformed one is left to Claude Code (#2512)', { plugins: [carder] }, async ($, on) => {
  on('ui.render', ($, e) => {
    const { Text } = $.ui.resolve(e)
    return <Text>engine row</Text>
  })
  const green = { toolUseId: 'rl1', border: 'success', title: [{ text: 'GOAL ACCOMPLISHED', color: 'success', bold: true }], lines: [[{ text: 'Close issue 12' }]] }
  earlierCopy(on, { rl1: green, rl2: { toolUseId: 'rl2', title: 'not runs', lines: [] } })
  // No card is drawn in this copy of the module: the row is drawn after the reload alone.
  const ui = await $.ui.mount({ ...resultRow('rl1'), surface: 'terminal' } as never)
  expect(await ui.find({ text: 'engine row' })).toBeUndefined()
  expect(await ui.find({ text: 'GOAL ACCOMPLISHED' })).toBeDefined()
  expect(await ui.find({ text: 'Close issue 12' })).toBeDefined()
  expect((await ui.find({ type: 'Box' }))?.props.borderColor).toBe('success')
  await ui.unmount()
  // A value an older copy left that is no card is never drawn as one: Claude Code's row stands.
  const bad = await $.ui.mount({ ...resultRow('rl2'), surface: 'terminal' } as never)
  expect(await bad.find({ text: 'engine row' })).toBeDefined()
  await bad.unmount()
})

test('a card drawn in this copy is kept for the session in $.state, so a reload finds it (#2512)', { plugins: [carder] }, async ($, on) => {
  on('tool.call', () => ({ result: 'ran', text: 'ran' }) as never)
  const writes: unknown[] = []
  on('state.set', async ($, e, next) => {
    if (CARD_STATE(e)) writes.push([(e as { id?: string }).id, (e as { value?: unknown }).value])
    return next(e)
  })
  const made = (await $.tool.call({ tool: 'Bash', command: 'card', tool_use_id: 'kept1' } as never)) as { deny?: string; text?: string }
  expect(made.deny ?? made.text).toBe('carded')
  expect(writes).toHaveLength(1)
  expect((writes[0] as [string, { toolUseId: string }])[0]).toBe('kept1')
  expect((writes[0] as [string, { toolUseId: string }])[1].toolUseId).toBe('kept1')
})

test('a card the session cannot keep is refused, so the mod says so and its text result stands (#2512)', { plugins: [carder] }, async ($, on) => {
  on('tool.call', () => ({ result: 'ran', text: 'ran' }) as never)
  on('state.set', async ($, e, next) => (CARD_STATE(e) ? ({ deny: 'state store unavailable' } as never) : next(e)))
  const r = (await $.tool.call({ tool: 'Bash', command: 'card', tool_use_id: 'lost1' } as never)) as { deny?: string }
  expect(String(r.deny)).toMatch(/^refused: /)
})

// A guard records its blocked card just before it refuses, so a card the session cannot keep must
// never throw there: a guard's hook that throws is skipped, and the call it meant to stop would run.
test("a blocked card the session cannot keep leaves the guard's refusal standing, drawn as Claude Code's row (#2512)", { plugins: [guard] }, async ($, on) => {
  on('tool.call', () => ({ result: 'ran', text: 'ran' }) as never)
  on('state.set', async ($, e, next) => (CARD_STATE(e) ? ({ deny: 'state store unavailable' } as never) : next(e)))
  on('ui.render', ($, e) => {
    const { Text } = $.ui.resolve(e)
    return <Text>engine row</Text>
  })
  const r = (await $.tool.call({ tool: 'Bash', command: 'echo $GITHUB_TOKEN', tool_use_id: 'nb1' } as never)) as { deny?: string; text?: string }
  expect(r.deny).toMatch(/^Blocked: this would print GITHUB_TOKEN/)
  const ui = await $.ui.mount({ ...row('nb1'), surface: 'terminal' } as never)
  expect(await ui.find({ text: 'engine row' })).toBeDefined()
  await ui.unmount()
})

// A mod reading the card kept for a call takes the guard's name on it as that guard's word that the
// call was stopped before it ran (#3811), so `blocked` alone may set it.
const keptCards = (on: On) => {
  const kept: Record<string, { blockedBy?: string } | undefined> = {}
  on('state.set', async ($, e, next) => {
    const x = e as unknown as { id?: string; value?: { blockedBy?: string } }
    if (CARD_STATE(e)) kept[String(x.id)] = x.value
    return next(e)
  })
  return kept
}

test("a blocked call's card names the guard that stopped it", { plugins: [guard] }, async ($, on) => {
  on('tool.call', () => ({ result: 'ran', text: 'ran' }) as never)
  const kept = keptCards(on)
  await $.tool.call({ tool: 'Bash', command: 'printenv GITHUB_TOKEN', tool_use_id: 'm1' } as never)
  expect(kept.m1?.blockedBy).toBe('Secret guard')
})

test("a card a mod draws its own way never carries a guard's name as the one that stopped the call, whatever its title says", { plugins: [carder] }, async ($, on) => {
  on('tool.call', () => ({ result: 'ran', text: 'ran' }) as never)
  const kept = keptCards(on)
  const send = async (card: unknown, id: string) => {
    const r = (await $.tool.call({ tool: 'Bash', command: JSON.stringify(card), tool_use_id: id } as never)) as { deny?: string; text?: string }
    return String(r.deny ?? r.text ?? '')
  }
  const titled = { title: [{ text: 'Blocked by Secret guard' }], lines: [[{ text: 'This would print GITHUB_TOKEN.' }]] }
  expect(await send({ toolUseId: 'm2', ...titled, blockedBy: 'Secret guard' }, 'm2')).toMatch(/refused: .*blockedBy/)
  expect('m2' in kept).toBe(false)
  // Titled as a blocked card is, it is kept, and still says nothing of who stopped the call.
  expect(await send({ toolUseId: 'm3', ...titled }, 'm3')).toBe('carded')
  expect('m3' in kept).toBe(true)
  expect(kept.m3?.blockedBy).toBeUndefined()
})

// A guard that holds at the permission check, as the area check does: its card, then its refusal.
const checkGuard: { name: string; register: Register } = {
  name: 'check-guard',
  register: on => {
    on('tool.check', { tool: 'Bash' }, async ($, e, next) => {
      const id = (e as { tool_use_id?: string }).tool_use_id
      const decided = await next(e)
      if (!id || decided.decision === 'deny') return decided
      await $.modkit.blocked({ toolUseId: id, guard: 'Area check', reason: 'notes.md is over its growth bar.' })
      return { decision: 'deny', reason: 'Held: notes.md is over its growth bar.' }
    })
  },
}
// Another mod's tool.call hook, which says in the result's context what the kept card told it.
const cardReader: { name: string; register: Register } = {
  name: 'card-reader',
  register: on => {
    on('tool.call', { tool: 'Bash' }, async ($, e, next) => {
      const r = await next(e)
      // A denied result carries no context, so only a result that came back from the call is annotated.
      if (r.deny !== undefined) return r
      const kept = (await $.state.get({ plugin: 'mod-kit', key: 'cards', id: String((e as { tool_use_id?: string }).tool_use_id) })).value
      return { ...r, context: [`stopped by: ${String(kept?.blockedBy)}`] }
    })
  },
}

test("the card a guard keeps at the permission check tells another mod's tool.call hook which guard stopped the call, where the refusal reaches it as an errored result with no deny (#3811)", { plugins: [checkGuard, cardReader] }, async ($, on) => {
  on('tool.call', () => ({ result: 'ran', text: 'ran' }) as never)
  on('tool.check', () => ({ decision: 'allow' }) as never)
  const r = (await $.tool.call({ tool: 'Bash', command: 'printf x >> notes.md', tool_use_id: 'c1' } as never)) as { deny?: string; isError?: boolean; text?: string; context?: string[] }
  expect(r.text).toContain('Held: notes.md is over its growth bar.')
  expect([r.isError, r.deny]).toEqual([true, undefined])
  expect(r.context).toEqual(['stopped by: Area check'])
})

test('a card with no tool use id, no title or malformed lines is refused by name, and the row is left to Claude Code', { plugins: [carder] }, async ($, on) => {
  on('tool.call', () => ({ result: 'ran', text: 'ran' }) as never)
  on('ui.render', ($, e) => {
    const { Text } = $.ui.resolve(e)
    return <Text>engine row</Text>
  })
  const send = async (card: unknown, id: string) => {
    const r = (await $.tool.call({ tool: 'Bash', command: JSON.stringify(card), tool_use_id: id } as never)) as { deny?: string; text?: string }
    return String(r.deny ?? r.text ?? '')
  }
  expect(await send({ toolUseId: '', title: [{ text: 'x' }], lines: [] }, 'r1')).toMatch(/refused: .*tool use id/)
  expect(await send({ toolUseId: 'r2', title: [], lines: [] }, 'r2')).toMatch(/refused: .*title/)
  expect(await send({ toolUseId: 'r3', title: [{ text: 'x' }], lines: ['a string'] }, 'r3')).toMatch(/refused: .*line 1/)
  expect(await send({ toolUseId: 'r4', title: [{ text: 'x', color: 3 }], lines: [] }, 'r4')).toMatch(/refused: .*colour/)
  expect(await send({ toolUseId: 'r5', title: [{ text: 'x' }], lines: [[{ text: 7 }]] }, 'r5')).toMatch(/refused: .*text/)
  for (const id of ['r2', 'r3', 'r4', 'r5']) {
    const ui = await $.ui.mount({ ...resultRow(id), surface: 'terminal' } as never)
    expect(await ui.find({ text: 'engine row' })).toBeDefined()
    await ui.unmount()
  }
})
