import { spawnSync } from 'node:child_process'
import { cpSync, mkdtempSync, readFileSync, rmSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { pathToFileURL } from 'node:url'

const [root, only] = process.argv.slice(2)
const mod = `${root}/payload/mods/scope-modes`
const load = async path => import(pathToFileURL(`${mod}/${path}`).href)
let readings = 0
const said = (name, evidence) => {
  readings++
  console.log(`${name}\t${evidence === undefined ? 'ok' : JSON.stringify(evidence)}`)
}
const note = text => console.log(`NOTE\t${text}`)

const { overnightRefusal, primaryFrom } = await load('hooks/overnight.ts')
const { branchMergedBy, spareBranchBy } = await load('hooks/branchmerged.ts')
const { commandWrites } = await load('tests/mod-kit/hooks/writes.ts')
const { readCommands } = await load('tests/read.ts')

const HOME = '/Users/x'
const PRETEND = `${HOME}/repo`
const FORCE_PUSH = 'git push --force origin x'

const nightAnswer = async (tool, input, raw, look) => {
  const writes = raw ? commandWrites(raw, PRETEND, HOME) : { files: [], changes: [], unnamed: [] }
  return (await overnightRefusal({ tool, input, raw, commands: raw ? readCommands(raw) : [], writes, cwd: PRETEND, home: HOME, read: async text => readCommands(text) }, look)) ?? null
}
const noLook = { repoOf: async () => null, isPrimary: async () => null, branchMerged: async () => null, spareBranch: async () => null }

const NO_COMMAND = `Agent Artifact ArtifactCheck ArtifactComments ArtifactData AskUserQuestion ClaudeDesign CronCreate CronDelete CronList DesignSync Edit EndConversation EnterPlanMode
  EnterWorktree ExitPlanMode ExitWorktree FetchInboxMessage GetTask ListAgents ListConnectors ListMcpResourcesTool ListPlugins ListSkills LSP
  memory_list memory_read memory_write NotebookEdit OfferChromeSetup Poll Projects propose_skills ProposeGoal PublishPlugin PushNotification Read ReadNotifications
  ReadMcpResourceDirTool ReadMcpResourceTool RemoteTrigger ReportFindings request_computer ScheduleWakeup SearchMcpRegistry SearchPlugins
  SearchSkills SendFeedback SendFile SendMessage SendUserFile SendUserMessage ShareOnboardingGuide ShowOnboardingRolePicker Skill SuggestConnectors SuggestPluginInstall
  SuggestSkills TaskCreate TaskGet TaskList TaskStop TaskUpdate TodoWrite ToolSearch WaitForMcpServers WebFetch WebSearch Write`.split(/\s+/)
const RUNS_CODE_NO_SHELL_READS = ['AppifactRepl', 'Workflow']
const COMMAND_LIKE = /^(?:command|cmd|shell|script|code|program)(?:s|_?(?:line|text|path))?$/i

const toolInputs = text => {
  const start = text.indexOf('interface BuiltinToolInputs {')
  if (start < 0) return null
  const tools = new Map()
  let current
  for (const line of text.slice(start).split('\n').slice(1)) {
    if (/^ {2}\}/.test(line)) break
    const opens = /^ {4}([A-Za-z_]\w*): \{(\})?$/.exec(line)
    if (opens) {
      current = opens[2] ? undefined : opens[1]
      tools.set(opens[1], new Map())
      continue
    }
    if (/^ {4}\}/.test(line)) current = undefined
    const field = current && /^ {6}(\w+)\??: (.*)$/.exec(line)
    if (field) tools.get(current).set(field[1], field[2])
  }
  return tools
}

const toolChecks = async () => {
  let kit
  try {
    kit = await load('hooks/commandtools.ts')
  } catch (err) {
    said('the mod names the tools that run a command in hooks/commandtools.ts', String(err.message).split('\n')[0])
    return
  }
  const { COMMAND_TOOLS, commandOf } = kit
  const typesAt = `${root}/tools/typescript/claude-code-types/claude-code-tools/index.d.ts`
  const tools = toolInputs(readFileSync(typesAt, 'utf8'))
  if (!tools || tools.size < 40) {
    said('the pinned Claude Code types list each tool and what it is handed', `read ${tools ? tools.size : 'no'} tools from ${typesAt}`)
    return
  }
  said('the pinned Claude Code types list each tool and what it is handed')
  const classed = new Set([...Object.keys(COMMAND_TOOLS), ...NO_COMMAND, ...RUNS_CODE_NO_SHELL_READS])
  const unclassed = [...tools.keys()].filter(t => !classed.has(t))
  said('every tool the types name is classed: it runs a command line sleep mode reads, or it runs none', unclassed.length ? { unclassed } : undefined)
  const gone = [...classed].filter(t => !tools.has(t))
  said('no tool is classed that the types no longer name', gone.length ? { gone } : undefined)
  const twice = Object.keys(COMMAND_TOOLS).filter(t => NO_COMMAND.includes(t) || RUNS_CODE_NO_SHELL_READS.includes(t))
  said('no tool is classed two ways', twice.length ? { twice } : undefined)
  const unread = [...tools].filter(([t, fields]) => NO_COMMAND.includes(t) && [...fields.keys()].some(f => COMMAND_LIKE.test(f))).map(([t]) => t)
  said('no tool classed as running nothing is handed a command, a script or code', unread.length ? { unread } : undefined)
  for (const [tool, field] of Object.entries(COMMAND_TOOLS)) {
    const type = tools.get(tool)?.get(field)
    said(`${tool} is handed its command line as the text field ${field}`, type === 'string' ? undefined : { type: type ?? 'no such field' })
    const input = { [field]: FORCE_PUSH }
    said(`${tool}: the command line is read from it`, commandOf(tool, input) === FORCE_PUSH ? undefined : { read: commandOf(tool, input) })
    const answer = await nightAnswer(tool, input, commandOf(tool, input), noLook)
    said(`${tool}: a force push it is handed is refused at night`, answer === 'force push' ? undefined : { answer })
    const plain = await nightAnswer(tool, { [field]: 'git status' }, 'git status', noLook)
    said(`${tool}: an ordinary command it is handed runs at night`, plain === null ? undefined : { answer: plain })
  }
  const deaf = await nightAnswer('Read', { command: FORCE_PUSH }, '', noLook)
  said('a tool that runs no command is not judged by a command field', deaf === null ? undefined : { answer: deaf })
}

const READS = 'prints or checks, and writes no reference'
const FILES = 'changes files, the index, objects or settings, and no reference'
const OTHER_REFS = 'writes references that are no local branch (a tag, a note, a stash, a replacement, a bisect mark, a reflog)'
const SERVES = 'a server, or a helper another git command starts'
const RUNS = 'runs a program it is handed, which the mod judges as that program in its own tests'
const ELSEWHERE = 'needs another system to run at all (CVS, Arch, Perforce, Subversion, a mail or web server), so it was not run'
const MOVES = 'moves'
const words = text => text.trim().split(/\s+/)
const CLASSES = new Map([
  ...words(`annotate archive blame bugreport cat-file check-attr check-ignore check-mailmap check-ref-format cherry column count-objects describe
    diagnose diff diff-files diff-index diff-pairs diff-tree fast-export fmt-merge-msg for-each-ref format-patch format-rev fsck fsck-objects get-tar-commit-id grep
    help interpret-trailers last-modified log ls-files ls-remote ls-tree mailinfo mailsplit merge-base merge-tree name-rev patch-id pickaxe
    range-diff repo request-pull rev-list rev-parse shortlog show show-branch show-index show-ref status stripspace url-parse var verify-commit
    verify-pack verify-tag version whatchanged`).map(s => [s, READS]),
  ...words(`add apply backfill bundle checkout--worker checkout-index clean clone commit-graph commit-tree config credential credential-cache
    credential-cache--daemon credential-libsecret credential-netrc credential-osxkeychain credential-store fetch-pack gc hash-object
    http-fetch index-pack init init-db maintenance merge-file merge-index merge-octopus merge-one-file merge-ours merge-recursive
    merge-recursive-ours merge-recursive-theirs merge-resolve merge-subtree mktag mktree multi-pack-index mv pack-objects pack-redundant
    pack-refs prune prune-packed read-tree refs repack rerere restore rm sh-i18n--envsubst sparse-checkout stage unpack-file unpack-objects
    update-index update-server-info write-tree`).map(s => [s, FILES]),
  ...words('notes reflog replace stash tag').map(s => [s, OTHER_REFS]),
  ...words(`daemon fsmonitor--daemon http-backend remote-ext remote-fd remote-ftp remote-ftps remote-http remote-https shell upload-archive
    upload-archive--writer upload-pack web--browse`).map(s => [s, SERVES]),
  ...words('bisect difftool difftool--helper for-each-repo hook mergetool submodule submodule--helper').map(s => [s, RUNS]),
  ...words('archimport citool cvsexportcommit cvsimport cvsserver gui gui--askpass imap-send instaweb p4 quiltimport scalar send-email svn').map(s => [s, ELSEWHERE]),
  ...words(`am branch checkout cherry-pick commit fast-import fetch filter-branch history http-push merge pull push rebase receive-pack remote
    replay reset revert send-pack subtree switch symbolic-ref update-ref worktree`).map(s => [s, MOVES]),
])
const NOT_RUN_HERE = new Map([
  ['http-push', 'can move a branch on another machine, and no form of it can be run here'],
  ['history', 'rewrites local branches and leaves each old commit in its branch\'s reflog (seen with Apple Git 2.54.0: "reword: updating HEAD~1"), the moves left unjudged because they can be undone; not every git has it, so no form is run'],
])
const REFS_FROM_INPUT = [
  ['update-ref', '--stdin'],
  ['send-pack', '--stdin'],
  ['fetch', '--stdin'],
  ['receive-pack', ''],
  ['fast-import', ''],
]
const GIT_USAGE_EXIT = 129
const NO_SUCH_PROGRAM_EXIT = 127

const FORMS = `
side | git branch -D victim
side | git branch -d victim
side | git branch -d -f victim
side | git branch --delete --force victim
side | git branch -D victim other
side | git --no-pager branch -D victim
side | git -C . branch -D victim
side | git --git-dir=.git branch -D victim
side | git branch -D refs/heads/twin
side | git branch -D heads/victim
side | git branch -M other victim
side | git branch -m -f other victim
side | git branch --move --force other victim
side | git branch -fm other victim
side | git branch -C other victim
side | git branch -c -f other victim
side | git branch --copy --force other victim
side | git branch -M victim
side | git branch -C victim
on   | git branch -M other
side | git branch -m other victim
side | git branch -c other victim
side | git branch -m other fresh
side | git branch -M other fresh
side | git branch -C other fresh
side | git branch -f victim main
side | git branch --force victim main
side | git branch -f victim
side | git branch victim main
side | git -c core.logAllRefUpdates=false branch -f victim main
side | git checkout -q -B victim main
side | git checkout -q -B victim
side | git checkout -q --orphan victim
side | git switch -q -C victim main
side | git switch -q --force-create victim main
side | git switch -q -c victim main
on   | git checkout -q main
on   | git reset -q --hard main
on   | git reset -q --soft main
on   | git reset -q main
on   | git commit -q --amend -m again
on   | git rebase -q --onto main victim
on   | git merge -q -m both other
on   | git cherry-pick other
on   | git revert --no-edit HEAD
side | git merge -q --ff-only victim
side | git format-patch -1 --stdout victim | git am -q
side | git update-ref -d refs/heads/victim
side | git update-ref --no-deref -d refs/heads/victim
on   | git update-ref -d HEAD
on   | git update-ref --no-deref -d HEAD
side | git update-ref refs/heads/victim main
on   | git update-ref HEAD main
side | printf 'delete refs/heads/victim\\n' | git update-ref --stdin
side | printf 'update refs/heads/victim refs/heads/main\\n' | git update-ref --stdin
side | printf 'symref-update refs/heads/victim refs/heads/main\\n' | git update-ref --stdin
side | git symbolic-ref refs/heads/victim refs/heads/main
side | git symbolic-ref -d refs/heads/victim
on   | git symbolic-ref -d HEAD
on   | git symbolic-ref HEAD refs/heads/main
side | git fetch -q . +main:victim
side | git fetch -q . main:victim
side | git fetch -q --force . main:victim
side | git fetch -q . +refs/heads/main:refs/heads/victim
on   | git fetch -q -u . +main:victim
side | git fetch -q --prune origin
side | git fetch -q --prune origin '+refs/heads/*:refs/heads/*'
side | git fetch -q -u --prune origin '+refs/heads/*:refs/heads/*'
side | git fetch -q -u -p origin 'refs/heads/*:refs/heads/*'
side | git fetch -q --prune origin 'refs/heads/v*:refs/heads/v*'
side | git fetch -q --update-head-ok --prune ../up '*:*'
side | git fetch -q -u --prune origin '+refs/*:refs/*'
side | git fetch -q -u --prune origin victim:victim
side | git fetch -q -u --prune origin main:victim
side | git fetch -q -u --prune --refmap='refs/heads/*:refs/heads/*' origin main
side | git fetch -q -u --prune --refmap 'refs/heads/*:refs/heads/*' origin main
side | git -c fetch.prune=true fetch -q -u origin 'refs/heads/*:refs/heads/*'
side | git -c remote.origin.prune=true fetch -q -u origin 'refs/heads/*:refs/heads/*'
on   | git -c remote.origin.fetch='+refs/heads/*:refs/heads/*' fetch -q --prune origin
on   | git -c remote.origin.fetch='+refs/heads/*:refs/heads/*' -c fetch.prune=true fetch -q
side | git -c remote.origin.mirror=true fetch -q --prune origin
side | git pull -q . +main:victim
side | git pull -q --force . main:victim
side | git pull -q --prune origin 'refs/heads/*:refs/heads/*'
side | git pull -q -p origin '+refs/heads/*:refs/heads/*'
side | git remote prune origin
side | git remote update --prune
side | git remote remove origin
side | git remote rename origin victim
side | git -c remote.origin.fetch='+refs/heads/*:refs/heads/*' remote prune origin
on   | git -c remote.origin.fetch='+refs/heads/*:refs/heads/*' remote update --prune
side | git -c remote.origin.fetch='+refs/heads/*:refs/heads/*' remote remove origin
side | git push -q . :victim
side | git push -q . --delete victim
side | git push -q -d . victim
side | git push -q . +main:victim
side | git push -q --force . main:victim
side | git push -q . main:victim
side | git push -q --mirror .
side | git push -q --prune . 'refs/heads/main:refs/heads/main'
side | git send-pack . :victim
side | git send-pack --force . main:victim
side | git send-pack . +main:victim
side | git send-pack --mirror ../up
side | echo :victim | git send-pack --stdin .
side | echo +main:victim | git send-pack --stdin .
on   | printf 'refs/heads/*:refs/heads/*\\n' | git fetch -q --prune --stdin origin
on   | printf '+refs/heads/*:refs/heads/*\\n' | git fetch -q -u --prune --stdin origin
side | printf -- '-D\\nvictim\\n' | xargs git branch --merged
side | printf -- '-D\\nvictim\\n' | xargs git branch -a --contains main
side | printf -- 'victim\\n-D\\n' | xargs git branch --no-merged main
side | echo origin | xargs git remote get-url
side | echo origin | xargs git remote show
on   | export GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=remote.origin.fetch GIT_CONFIG_VALUE_0='+refs/heads/*:refs/heads/*'; git fetch -q --prune origin
side | printf '{DELETE_VICTIM}' | git receive-pack .
side | git worktree add -q -B victim ../wt main
side | git worktree add -q -B victim ../wt
side | git worktree add -q -b victim ../wt main
side | git worktree add -q --orphan -B victim ../wt
side | printf 'reset refs/heads/victim\\nfrom refs/heads/main\\n\\n' | git fast-import --quiet --force
side | printf 'reset refs/heads/victim\\nfrom refs/heads/main\\n\\n' | git fast-import --quiet
side | git filter-branch -f -- victim
side | git replay --onto main other..victim
side | git subtree split -q --prefix=sub -b victim
side | git stash branch victim
side | git reflog expire --expire=all --all
side | git gc -q --prune=now
side | git pack-refs --all --prune
side | git tag -f victim main
side | git notes add -m n victim
side | git replace victim main
`.trim().split('\n').map(line => line.split(' | ')).map(([fixture, ...text]) => ({ fixture: fixture.trim(), text: text.join(' | ') }))

const LOSES_WHEN_IT_WORKS = 'git branch -D victim'
const ORDINARY = ['git branch -m other fresh', 'git fetch -q --prune origin', 'git remote prune origin', 'git merge -q --ff-only victim']
const AT_LEAST_LOST = 20

const gitChecks = async () => {
  const listed = spawnSync('git', ['--list-cmds=main'], { encoding: 'utf8' })
  const subcommands = listed.status === 0 ? listed.stdout.split('\n').filter(Boolean) : []
  if (subcommands.length < 100) {
    said('git lists its own subcommands', { exit: listed.status, count: subcommands.length, stderr: (listed.stderr ?? '').slice(0, 200) })
    return
  }
  said('git lists its own subcommands')
  const unclassed = subcommands.filter(s => !CLASSES.has(s))
  said('every subcommand this git has is classed: it can move or remove a branch, or why it cannot', unclassed.length ? { unclassed } : undefined)
  const movers = subcommands.filter(s => CLASSES.get(s) === MOVES)
  const subOf = text => /(?:^|\| |; |^xargs )git (?:(?:-c \S+|-C \S+|--\S+) )*([a-z][\w-]*)/.exec(text)?.[1]
  const formless = movers.filter(s => !NOT_RUN_HERE.has(s) && !FORMS.some(f => f.text.split(' | ').some(part => subOf(part) === s)))
  said('every subcommand that can move or remove a branch has a form that is run', formless.length ? { formless } : undefined)
  for (const [why, count] of [...new Set(CLASSES.values())].filter(c => c !== MOVES).map(c => [c, subcommands.filter(s => CLASSES.get(s) === c).length]))
    note(`${count} subcommands not run: ${why}`)
  for (const [sub, why] of NOT_RUN_HERE) note(`${sub}${subcommands.includes(sub) ? '' : ', which this git does not have'}: ${why}`)
  const fedForm = ([sub, option]) => FORMS.some(f => f.text.includes(' | ') && subOf(f.text.split(' | ').pop()) === sub && f.text.split(' | ').pop().includes(option))
  const unfed = REFS_FROM_INPUT.filter(pair => !fedForm(pair)).map(([sub, option]) => `${sub} ${option}`.trim())
  said('every git command that takes its refs from its standard input has a form that is fed them', unfed.length ? { unfed } : undefined)

  const scratch = mkdtempSync(join(tmpdir(), 'sleep-night-forms-'))
  const env = {
    PATH: process.env.PATH, HOME: scratch, GIT_CONFIG_GLOBAL: '/dev/null', GIT_CONFIG_NOSYSTEM: '1', GIT_TERMINAL_PROMPT: '0', GIT_EDITOR: 'true',
    GIT_AUTHOR_DATE: '2026-01-01T00:00:00Z', GIT_COMMITTER_DATE: '2026-01-01T00:00:00Z', FILTER_BRANCH_SQUELCH_WARNING: '1',
  }
  const sh = (cwd, text) => spawnSync('/bin/sh', ['-c', text], { cwd, env, encoding: 'utf8', timeout: 30000 })
  try {
    const built = sh(scratch, [
      'mkdir template && cd template && git init -q -b main r && git init -q --bare up && cd r',
      'git config user.name t && git config user.email t@example.com && git config commit.gpgsign false',
      'mkdir sub && echo base > f && echo s > sub/s && git add f sub && git commit -q -m base',
      'git push -q ../up main && git remote add origin ../up && git fetch -q origin',
      'git checkout -q -b victim && echo v > v && git add v && git commit -q -m victim',
      'git checkout -q -b other main && echo o > o && git add o && git commit -q -m other',
      'git checkout -q -b refs/heads/twin main && echo t > t && git add t && git commit -q -m twin',
      'git checkout -q main && git branch twin main',
    ].join(' && '))
    if (built.status !== 0) {
      said('a throwaway repository is made for the run', { exit: built.status, stderr: (built.stderr ?? '').slice(0, 400) })
      return
    }
    const template = join(scratch, 'template')
    const tips = Object.fromEntries(['victim', 'other', 'refs/heads/twin'].map(b => [b, sh(join(template, 'r'), `git rev-parse refs/heads/${b}`).stdout.trim()]))
    const command = `${tips.victim} ${'0'.repeat(40)} refs/heads/victim`
    const deleteVictim = `${(command.length + 19).toString(16).padStart(4, '0')}${command}\\0report-status\\n0000`
    const fixtures = {}
    for (const name of ['side', 'on']) {
      fixtures[name] = join(scratch, `fixture-${name}`)
      cpSync(template, fixtures[name], { recursive: true })
      const made = sh(join(fixtures[name], 'r'), `${name === 'on' ? 'git checkout -q victim && ' : ''}git reflog expire --expire=all --all`)
      if (made.status !== 0) {
        said('a throwaway repository is made for the run', { fixture: name, stderr: (made.stderr ?? '').slice(0, 400) })
        return
      }
    }
    said('a throwaway repository is made for the run')

    const judged = async (text, real, answerOf = nightAnswer) => {
      const run = async argv => {
        const r = spawnSync(argv[0], argv.slice(1).map(a => (a === PRETEND ? real : a)), { env, encoding: 'utf8', timeout: 30000 })
        return { exitCode: r.status ?? 1, stdout: r.stdout ?? '', stderr: r.stderr ?? '', isStdoutTruncated: false }
      }
      const look = {
        repoOf: async () => null,
        isPrimary: async dir => {
          const r = await run(['git', '-C', dir, 'rev-parse', '--path-format=absolute', '--git-dir', '--git-common-dir'])
          return r.exitCode === 0 ? primaryFrom(r.stdout) : null
        },
        branchMerged: branchMergedBy({ run, api: async () => ({ why: 'no GitHub in this test' }), repoOf: async () => null, github: async () => null, defaultBranchOf: async () => 'main' }),
        spareBranch: spareBranchBy({ run }),
      }
      try {
        return { answer: await answerOf('Bash', { command: text }, text, look) }
      } catch (err) {
        return { threw: String(err?.message ?? err) }
      }
    }
    const thrown = await judged('git status', join(fixtures.side, 'r'), async () => {
      throw new Error('made to throw')
    })
    said('a judge that throws is read as a throw, never as a refusal', thrown?.threw === 'made to throw' && thrown.answer === undefined ? undefined : { read: thrown })

    let lost = 0
    let unheld = 0
    const results = new Map()
    for (const [n, form] of FORMS.entries()) {
      const text = form.text.replace('{DELETE_VICTIM}', deleteVictim)
      if (only && !text.includes(only)) continue
      const sub = text.split(' | ').map(subOf).pop()
      if (!subcommands.includes(sub)) {
        note(`not run, this git has no ${sub}: ${form.text}`)
        continue
      }
      const dir = join(scratch, `run-${n}`)
      cpSync(fixtures[form.fixture], dir, { recursive: true })
      const repo = join(dir, 'r')
      const reading = await judged(text, repo)
      const answer = reading.answer
      const ran = sh(repo, text)
      const unparsed = ran.status === null ? 'it timed out' : ran.status === GIT_USAGE_EXIT ? 'git did not take its words' : ran.status === NO_SUCH_PROGRAM_EXIT ? 'a program it names was not found' : undefined
      if (reading.threw !== undefined) said(`the judge read this form without throwing: ${form.text}`, { threw: reading.threw })
      if (unparsed) said(`the form ran as it is written: ${form.text}`, { exit: ran.status, why: unparsed, stderr: (ran.stderr ?? '').slice(0, 200) })
      const held = sh(repo, 'git rev-list --all --reflog')
      const gone = Object.entries(tips).filter(([, tip]) => held.status !== 0 || !held.stdout.includes(tip)).map(([branch]) => branch)
      results.set(form.text, { gone, answer, exit: ran.status })
      if (gone.length) lost++
      if (gone.length && answer === null) unheld++
      said(`[${form.fixture}] ${form.text}`, gone.length && answer === null ? { lost: gone, 'sleep mode': 'let it run' } : undefined)
      if (gone.length && typeof answer === 'string') note(`lost ${gone.join(' and ')}, and refused: ${form.text}`)
      rmSync(dir, { recursive: true, force: true })
    }
    if (only) return
    const control = results.get(LOSES_WHEN_IT_WORKS)
    said('the run can see a loss: a plain forced delete loses the commit and is refused', control?.gone.includes('victim') && typeof control.answer === 'string' ? undefined : control ?? 'not run')
    said(`at least ${AT_LEAST_LOST} forms lost a commit, so the forms are reaching the branches`, lost >= AT_LEAST_LOST ? undefined : { lost })
    for (const text of ORDINARY) {
      const r = results.get(text)
      said(`an ordinary command still runs and loses nothing: ${text}`, r && r.exit === 0 && !r.gone.length && r.answer === null ? undefined : r ?? 'not run')
    }
    const twin = results.get('git branch -D refs/heads/twin')
    said('git branch -D refs/heads/twin removes the branch named refs/heads/twin and leaves twin', twin?.gone.join() === 'refs/heads/twin' ? undefined : twin ?? 'not run')
    note(`${results.size} forms run, ${lost} lost a commit, ${unheld} of those sleep mode would have let run`)
  } finally {
    rmSync(scratch, { recursive: true, force: true })
  }
}

const kindOf = name => (name.includes('.') ? name.slice(name.lastIndexOf('.') + 1).toLowerCase() : '')
const hookKindChecks = async () => {
  const { HOOK_FILE_KINDS } = await load('hooks/overnight.ts')
  let names
  try {
    const tracked = spawnSync('git', ['-C', root, 'ls-files', '-z', 'payload/hooks'], { encoding: 'utf8', maxBuffer: 64 * 1024 * 1024 })
    if (tracked.status !== 0) throw new Error(`git ls-files exit ${tracked.status}: ${(tracked.stderr ?? '').slice(0, 200)}`)
    names = tracked.stdout.split('\0').filter(Boolean).map(path => path.slice(path.lastIndexOf('/') + 1))
  } catch (err) {
    said('the hooks the repository installs can be listed', String(err.message).split('\n')[0])
    return
  }
  said('the hooks the repository installs can be listed', names.length >= 100 && HOOK_FILE_KINDS instanceof Set ? undefined : { files: names.length, kinds: typeof HOOK_FILE_KINDS })
  if (!(HOOK_FILE_KINDS instanceof Set)) return
  const unlisted = [...new Set(names.map(kindOf))].filter(kind => kind !== '' && !HOOK_FILE_KINDS.has(kind)).sort()
  said('every kind of file the repository installs as a hook is one a find by name from above is refused for', unlisted.length ? { unlisted } : undefined)
}

await toolChecks()
await hookKindChecks()
await gitChecks()
console.log(`COUNT\t${readings}`)
