import { update } from 'claude-code'
import type { EngineInterface, Hook, MatchedHook, Register } from 'claude-code'
import { errorText } from './mod-kit/skew.ts'
import { cutCall, cutCheck } from './mod-kit/hold.ts'
import { currentText, inputTexts, type Current } from './mod-kit/inputs.ts'
import { toolArgs } from './mod-kit/toolargs.ts'
// The one check of text Dan approves in a picker (#3321), read from mod-kit's copy by name, which
// is how tools/check-mod-shared-parts.sh tells that a mod reading a picker's answers judges it.
import { askFault } from './mod-kit/shown.ts'
import { standingAnswer } from './mod-kit/standing.ts'
import type { AskBeforeSaving, AskBeforeSavingApproval, AskBeforeSavingIndexCover, AskBeforeSavingQuestion, AskBeforeSavingRemoval } from '../types/index.d.ts'
import {
  APPROVAL_MS,
  FOR_GOOD,
  HEADER,
  type InCheckout,
  LESSON_ADD,
  LESSON_CHECK_KEY,
  LESSON_HEADER,
  LESSON_PROJECT,
  LESSON_SHORT_KEY,
  LESSON_SKIP,
  LESSON_SOURCE,
  LOOKS_MS,
  MAX_CHECK,
  MAX_SHORT,
  MAX_SHORT_TEXT,
  MOVE_LOOK_MS,
  NO_ANSWER,
  WORDS_MS,
  madeFirst,
  moveAlone,
  MIN_RULE,
  addsThis,
  readCheckLine,
  readShortLine,
  unindented,
  shownFault,
  lessonAddition,
  lessonPlaced,
  entriesTouched,
  pickerOnly,
  lessonsByShell,
  byShellOnly,
  type LessonFacts,
  NO_FACTS,
  lessonFacts,
  coversFacts,
  unnamed,
  factsSaid,
  factsAsk,
  heldToFacts,
  cannotHold,
  unshownName,
  cannotName,
  notCovered,
  indexLength,
  readsAsShort,
  lessonOptions,
  lessonsFile,
  namesLessons,
  againOf,
  approvalOf,
  pressed,
  ruleText,
  untimed,
  type IsSet,
  NOT_AT_ALL,
  THIS_SESSION,
  addedText,
  askInstruction,
  askedAbout,
  askedBeforeSave,
  asksBeforeTheSave,
  callShown,
  answeredBefore,
  editFirstInstruction,
  noSaveWaiting,
  notTriedByEdit,
  cannotCheck,
  rerunInGrace,
  dialogOptions,
  display,
  editedFile,
  indexLineAdded,
  linksOnlyTo,
  memoryFileOf,
  notAnAppendNote,
  shellAppended,
  lapseWait,
  lastingFiles,
  lastingMemory,
  madePermanent,
  memoryNote,
  mentioned,
  mentionsAny,
  patchNames,
  resolvePath,
  ruleOf,
  saveIdOf,
  saveKey,
  savesThis,
  stands,
  viaMain,
  withoutPythonText,
  writesWhat,
  unknownRemedy,
  type HandedUnknown,
  type Writes,
  KEEP_IT,
  REMOVAL_HEADER,
  agentRemovalRefusal,
  approvedBy,
  approvedFor,
  coversRemoval,
  lessonsAtAnswer,
  removalAsleep,
  removalCandidates,
  type RemovalCandidate,
  removalInstruction,
  removalNote,
  removalOptions,
  removalSaid,
  removalUnread,
  removalWords,
  removalsUnseen,
  removedNames,
  replacedBy,
  splitAtAnswer,
  splitBy,
  splitRefusal,
  takesAway,
  DO_NOT_RUN,
  NOT_RUN,
  RUN_HEADER,
  RUN_IT,
  forCommand,
  nothingDone,
  onlyHands,
  runAgentRefusal,
  runGone,
  runInstruction,
  runLoopNote,
  runNamed,
  runOptions,
  runSaid,
  runWhat,
} from './rules.ts'

// Ask before saving (claude-config#618). Before a standing rule reaches lasting memory, by Write,
// Edit or Bash, Dan decides: For good, Just this session, or Not at all. Settled with Dan on
// 2026-10-03 (the spec), 2026-10-04 (the question's shape) and 2026-10-05 (#777, below).
//
// Since #4336 that question is switched off for every place but a lessons file (rules.ts
// `askedAbout`): a save to the memory folder, MEMORY.md, CLAUDE.md or AGENTS.md goes through
// unasked, and what follows describes what a save naming a lessons file, or a command that names
// lasting memory where the reader cannot name every file it writes (a program's own code, a patch,
// xargs, a script file handed the file, a command it could not read), still meets. Since #5959 a
// command whose words do not name the file it writes is refused with Edit or Write as the next
// step, and that question is asked only once one of those has been seen. A subagent's save, a
// removal and a lesson entry are judged as they were.
//
// Claude Code's own question dialog asks (#777, after #744 decided it for every question): the write
// is refused with an instruction to Claude to ask Dan with AskUserQuestion, naming the file and the
// rule in plain words, tied to the save by `metadata.source`. The mod reads Dan's answer from that
// dialog's own result, the one place it comes from him: For good approves the identical write once
// (#738), and Claude is told so in the same result, so the instruction to send the call again reaches
// the loop that asked and nobody else. The write is never held open while Dan reads: a hook waiting
// on him is cut at its 10 second budget and the write then runs as if the hook were absent.
//
// A subagent's write to lasting memory is refused and never asked about (#777): only the main session
// asks Dan. Its call ran in its own tree and conversation, so neither the question nor the call sent
// again belongs in the main session, where a For good once asked the main loop to run a subagent's
// edit in the wrong checkout. Claude Code's own background loops (the memory writer) carry an id no
// agent list names; their refusal is also told to the main session, which may save it itself.
//
// The question is refused for from tool.check (#875), which the engine raises beneath every mod's
// tool.call hook (#705): a write another guard or a settings hook refuses is refused before Dan is
// asked about it (#707). The skip for Dan's own permanent words stays a tool.call hook, the one place
// the saved result can be read, as does what Claude is told of a save sent again after For good.

const pendingRef = { plugin: 'ask-before-saving', key: 'pending' } as const
const rulesRef = { plugin: 'ask-before-saving', key: 'rules' } as const
const promptRef = { plugin: 'ask-before-saving', key: 'lastPrompt' } as const
const approvalsRef = { plugin: 'ask-before-saving', key: 'approvals' } as const
const coversRef = { plugin: 'ask-before-saving', key: 'covers' } as const

const TOOL_NAMES = ['Write', 'Edit', 'Bash'] as const
const TOOLS: ReadonlySet<string> = new Set(TOOL_NAMES)
const MINUTES = APPROVAL_MS / 60_000

// The saves Dan's own words made permanent, by what they write (saveKey): added by the tool.call
// hook and taken by the tool.check hook beneath it as the call reaches it, so the call passes
// and nothing else does. In memory: both are one dispatch, which a reload cannot come between.
const approved = new Set<string>()
// A subagent's calls the tool.call hook judged and let through, by what they write: the tool.check hook
// beneath, which cannot see which loop a call runs in, never asks the main session about them. A main
// session call with the same key meanwhile is no hole: the key is everything the judgement reads, so
// it writes no lasting memory either. Counted per key, so one of two identical calls finishing never
// clears the other's mark while it is still on its way down (lessons review of #783).
const fromAgent = new Map<string, number>()
// The calls the tool.check hook let through on an approval, For good or from the durable lesson picker
// (#867), by tool_use_id, with that approval: taken from $.state as the call passed, so a second
// matching call meanwhile is asked about, and read back by the tool.call hook above it in the same
// dispatch, to say what became of it and give it back when the write did not land (#1691).
const taken = new Map<string, AskBeforeSavingApproval>()
// The index lines let through on a saved memory file's For good (#1794), by tool_use_id, read back
// by the tool.call hook the same way, to say so and give the cover back when the write did not land.
const coverTaken = new Map<string, AskBeforeSavingIndexCover>()
// The calls among those that the check beneath then refused, by tool_use_id, with its reason: read
// back by the tool.call hook the same way, which is handed that refusal as an errored result with
// no deny, as it is handed a command that ran and failed (#3811).
const refusedBeneath = new Map<string, string>()
// The ids a run's question was asked under (#3811): a question that no longer waits leaves nothing
// in $.state to say which kind it was, and Claude asking under its id again is told so in a run's
// words. Kept past the session's end, which is one of the reasons such a question no longer waits,
// and lost with a reload of the mod, after which such an id is told as a save's is.
const runAsked = new Set<string>()

let saves = 0
// An error as words: a call to another mod's noun that failed for a member its loaded copy lacks is
// said as the two mods out of step, never as the raw TypeError (#1299, mod-kit's hooks/skew.ts).
const message = (err: unknown) => errorText(err, 'ask-before-saving')

// Dan typed an answer instead of choosing one (#1145): nothing is recorded, and mod-kit's one
// wording, shared with the design round guard, tells him so in a toast and tells Claude to say so,
// answer what he said and ask the same question again. A mod-kit that cannot (one loaded before it
// had the member) is said, so Claude knows Dan was not told.
const typedSaid = async ($: EngineInterface, typed: string, parts: { still: string; again: string }): Promise<string> => {
  try {
    return await $.modkit.typedAnswer({ guard: 'Ask before saving', typed, ...parts })
  } catch (err) {
    return `Dan typed "${typed}" instead of choosing, so nothing is recorded, and ${parts.still}; mod-kit could not tell him so (${message(err)}). Tell him that in one line, answer what he said, then ${parts.again}.`
  }
}

/** The scope modes mod's noun (#841) as its contract has it; it may not be loaded at all. */
type ScopeModes = {
  isAsleep: () => Promise<boolean>
  sleepNote: (note: { kind: string } & Record<string, unknown>) => Promise<{ isNoted: boolean }>
}
// A save while the Mac is asleep (sleep mode, #841): noted for Dan's morning report through scope
// modes, which reads the one sleep record, and refused without asking him. Answers the refusal, or
// null while awake. Scope modes not loaded, or a check that fails, is awake: the save is asked about
// as usual, and a question while asleep is refused by scope modes itself.
// `run` says the call is a run that only hands lasting memory to a script (#3811): refused and
// noted the same way, and said as a command that did not run. The note scope modes is handed keeps
// its kind, since how the report words it is that mod's.
const whileAsleep = async ($: EngineInterface, { files, guessed, handed, unknown }: Targets, rule: string, run: boolean): Promise<string | null> => {
  // The noun is spelled out at each call, as the engine requires.
  try {
    if (!(await ($ as unknown as { scopeModes: ScopeModes }).scopeModes.isAsleep())) return null
  } catch {
    return null
  }
  const where = files.join(', ')
  const said = run
    ? { not: NOT_RUN, what: runWhat(files, unknown), noted: 'The command', carry: 'the command', verb: 'run' }
    : { not: 'Not saved', what: writesWhat(files, guessed, handed, unknown), noted: 'The save', carry: 'the rule', verb: 'write' }
  // What to do about a program the write reader does not know (#3323), where the save hands it one.
  const remedy = unknownRemedy(handed, unknown).trimEnd()
  const head = `${said.not}: ${said.what}, and Dan is asleep (sleep mode), so he is not asked tonight.${remedy ? ` ${remedy}` : ''}`
  const tail = `Do not ${said.verb} it any other way; carry on with the rest of the work.`
  try {
    const r = await ($ as unknown as { scopeModes: ScopeModes }).scopeModes.sleepNote({ kind: 'save', files, rule })
    // Woken between the two reads: asked as usual.
    if (!r.isNoted) return null
    return `${head} ${said.noted} is noted for his morning report, where he decides. ${tail}`
  } catch (err) {
    return `${head} It could not be noted for his morning report (${message(err)}), so put ${said.carry} and ${where} in your final message. ${tail}`
  }
}

type Where = { cwd: string; home: string }
const whereOf = async ($: EngineInterface): Promise<Where> => {
  const home = (await $.env.get('HOME')) ?? ''
  return { home, cwd: await $.session.cwd() }
}

// Whether a variable can reach a Bash call's fresh shell without the command naming it (#777): set
// in Claude Code's environment, which every shell it starts inherits, or in a shell profile. Asked
// only for a variable a mention of lasting memory is built from. $.env.get takes literal names alone,
// so the environment is asked through printenv (exit 0: set, exit 1: unset). A printenv that cannot
// run or fails, or a profile that exists and cannot be read, fails the hook, which fails closed.
const PROFILES = ['.zshenv', '.zprofile', '.zshrc', '.bash_profile', '.bashrc', '.profile']
const isSetIn = async ($: EngineInterface, home: string): Promise<IsSet> => {
  let profiles: string | undefined
  return async name => {
    // Exit 0 is set and exit 1 is unset; any other answer is printenv failing, which must refuse the
    // save rather than read as unset (lessons review of #783).
    const env = await $.process.run(['/usr/bin/printenv', name], { timeoutMs: 5000 })
    if (env.exitCode === 0) return true
    if (env.exitCode !== 1) throw new Error(`printenv ${name} failed with exit ${env.exitCode}: ${env.stderr.trim() || 'no message'}`)
    if (profiles === undefined) {
      const texts: string[] = []
      for (const p of PROFILES) {
        const path = `${home.replace(/\/$/, '')}/${p}`
        if (await $.fs.exists(path)) texts.push(await $.fs.read(path))
      }
      profiles = texts.join('\n')
    }
    return new RegExp(`(^|[^$\\w])${name}=`, 'm').test(profiles)
  }
}

// The files a call would save lasting memory to, and among them those taken only from what a Bash
// command mentions, since its words do not name the file it writes (#940), and those found only as a
// file handed to a script as its argument (#1592), each of which the refusal says.
// `writes`, on a Bash call, is what mod-kit's reader said the command changes, kept so the removals
// among its changes are judged from the same read (#3402).
// `asked` is whether the main session is asked about the call at all (#4336, rules.ts `askedAbout`):
// only where it names a lessons file, or names lasting memory where the reader cannot name every
// file the command writes, since nothing says such a call is a save.
type Targets = { files: string[]; guessed: string[]; handed: string[]; unknown: HandedUnknown[]; writes?: Writes; asked: boolean }
// Whether the question is asked about every place again, as it was before #4336: only while Claude
// Code's environment sets the variable rules.ts names ASK_EVERYWHERE to 1. $.env.get takes a
// literal name alone, so it is spelled out here, and the mod's tests hold the two to one spelling.
const asksEverywhere = async ($: EngineInterface): Promise<boolean> => (await $.env.get('ASK_BEFORE_SAVING_EVERYWHERE')) === '1'
// Whether a call is a run that only hands lasting memory to a script (#3811): asked once here, so
// the question, the refusals that ask Dan nothing and the result all read the same answer.
const isRun = (tool: string, targets: Pick<Targets, 'files' | 'handed'>): boolean => tool === 'Bash' && onlyHands(targets.files, targets.handed)

// A Bash command as its mentions are read (#940): each python program in it that only writes files,
// found in the command as written, with the lasting memory its comments and sentences name taken out
// (withoutPythonText), so a script writing prose about CLAUDE.md to another file is not asked about.
// Only a program the shell cannot have changed, as mod-kit's reader says on each command
// (`asWritten`, #1171: this mod worked it out itself before): in any other the shell may have run
// what its text holds, and so in one a command substitution runs (#974), which was always read
// whole. A program that runs a process, or that cannot be found in the command as written, is read
// whole, as before, and so is every program where a mod-kit loaded before it said so gives no answer.
const mentionText = async ($: EngineInterface, command: string): Promise<string> => {
  let text = command
  for (const c of await $.modkit.pipeline({ command })) {
    const p = c.program
    if (!c.asWritten || c.language !== 'python' || c.verdict?.does !== 'write files' || !p || !('text' in p) || !p.text || !text.includes(p.text)) continue
    text = text.split(p.text).join(await withoutText($, p.text))
  }
  return text
}

// What mod-kit's write reader calls a patch it reads (git apply, git am, patch): its `what` for one.
const PATCH = 'a patch'

// A command's text as a patch it feeds is read (#1883): the body of each heredoc on standard input of
// the command mod-kit's write reader gave as that patch (`words`, matched to its own reading of the
// call), cut to the lines naming the files it changes (patchNames). Only a quoted heredoc, whose body
// the shell leaves exactly as written, so its lines are the patch; an unquoted one may gain a header
// once the shell expands it, and is read whole, as is a body naming no file, one replaced by a later
// redirect, and one that cannot be found as written in the text.
const patchHeredocsCut = async ($: EngineInterface, command: string, text: string, words: readonly string[]): Promise<string> => {
  if (!mentionsAny(text)) return text
  const same = (a: readonly string[]) => a.length === words.length && a.every((w, i) => w === words[i])
  let out = text
  for (const c of await $.modkit.pipeline({ command })) {
    if (!same(c.words)) continue
    for (const h of c.heredocs ?? []) {
      if (!h.quoted || h.fd !== undefined || h.replaced || !h.body || !out.includes(h.body)) continue
      const names = patchNames(h.body)
      if (names !== undefined) out = out.split(h.body).join(names)
    }
  }
  return out
}

// A python program with the lasting memory its sentences name taken out (#940), where it holds text
// read by mod-kit's one scanner (#1171). A mod-kit that cannot say (one loaded before it had the
// member, which a reload can leave, standing rule 5) leaves the program whole, so a program that
// names a memory file is refused, the side that writes nothing unasked; said once in the transcript.
let toldNoScanner = false
const withoutText = async ($: EngineInterface, code: string): Promise<string> => {
  try {
    return withoutPythonText(code, await $.modkit.pythonText({ code }))
  } catch (err) {
    if (!toldNoScanner) {
      toldNoScanner = true
      $.ui.log(`Ask before saving could not ask mod-kit where a python program holds text (${message(err)}), so it read each program whole and refuses every one that names a memory file. A new session loads mod-kit again.`)
    }
    return code
  }
}

// Where a call would save lasting memory, as Dan reads it, or nothing when it saves none. A Bash
// call is read by mod-kit's one reader of what a command writes; a write its words do not name (a
// patch, an inline script) is judged by the lasting memory its text and any patch file it reads
// mention, and so is a target they cannot name, such as a variable (#743, lastingFiles); a mention
// through a variable nothing can set is none (#777), nor is one a python program only holds as text
// (#940, mentionText). An inline program whose text names every file it writes is judged by those
// files alone (#830). A file in a temporary folder counts inside a checkout there, found by mod-kit's
// one walk for it (#726). A file that exists and cannot be read, or a disk that cannot say whether a
// temporary file is in a checkout, fails the hook, and the hook fails closed.
//
// `disk` is what the judgement asks of the disk and the environment, handed in so the reading from
// the words alone (fromWords, #3478) is this same judgement with nothing asked: by default each is
// asked as it always was (diskOf).
type Disk = { inCheckout: InCheckout; isSet: IsSet; texts: (paths: readonly string[]) => Promise<string[]> }
const diskOf = async ($: EngineInterface, home: string): Promise<Disk> => ({
  inCheckout: async abs => (await $.modkit.workingTree({ path: abs })) !== null,
  isSet: await isSetIn($, home),
  texts: paths => inputTexts({ exists: p => $.fs.exists(p), stat: (p, o) => $.fs.stat(p, o), read: p => $.fs.read(p) }, paths),
})
const lastingTargets = async ($: EngineInterface, tool: string, input: Record<string, unknown>, { cwd, home }: Where, disk?: Disk): Promise<Targets> => {
  const { inCheckout, isSet, texts } = disk ?? (await diskOf($, home))
  const everywhere = await asksEverywhere($)
  if (tool !== 'Bash') {
    const abs = resolvePath(String(input.file_path ?? ''), cwd, home)
    const files = (await lastingMemory(abs, home, inCheckout)) ? [display(abs, home)] : []
    return { files, guessed: [], handed: [], unknown: [], asked: askedAbout({ files }, everywhere) }
  }
  const command = String(input.command ?? '')
  const w = await $.modkit.writes({ command, cwd, home })
  // Read only where the command mentions lasting memory at all, the one case it can change anything.
  const text = mentionsAny(command) ? await mentionText($, command) : command
  const guessed: string[] = []
  const handed: string[] = []
  const unknown: HandedUnknown[] = []
  const ran: string[] = []
  const out = await lastingFiles(w, home, inCheckout, command, isSet, { text, guessed, handed, unknown, ran })
  // Whether the reader could not name every file the command writes to lasting memory (#4336,
  // rules.ts `askedAbout`): what such a write does to the file cannot be read, a removal included,
  // so the call is refused wherever the file is. Set by each write below that names lasting
  // memory, whether or not a plain write beside it names the same file.
  let unnamed = ran.length > 0
  for (const u of w.unnamed) {
    // A program whose text names every file it writes is judged by those files, never by every path
    // its text quotes (#830: a heredoc editing a test file quoted a memory path as test data).
    if (u.targets) {
      for (const t of u.targets) if ((await lastingMemory(t, home, inCheckout)) && !out.includes(display(t, home))) out.push(display(t, home))
      continue
    }
    // A program the reader read is guessed at from its own text and arguments, a bare name placed in
    // the folder it runs in (#1155, mod-kit's `program` and `folder` since #1151): never from another
    // command's heredoc data in the same call, nor from the session's folder. Its text is read as
    // mentionText left it, so a sentence in a python program naming lasting memory stays text (#940).
    if (u.program !== undefined) {
      const own = text.includes(u.program) ? u.program : await withoutText($, u.program)
      const said = [own, ...u.words.filter(x => x !== u.program)].join('\n')
      for (const m of await mentioned(said, home, inCheckout, isSet, u.folder, command)) {
        unnamed = true
        if (!out.includes(m)) {
          out.push(m)
          guessed.push(m)
        }
      }
      continue
    }
    // What the command mentions is a guess at the file; what a patch it reads names is what it writes.
    // A patch it reads from a device or a fifo is never opened (#1765), as a missing one never was:
    // the read waits for ever, and one fed on standard input is the heredoc, read in the command.
    // A patch is judged by the lines naming the files it changes (#1883, patchNames), in a patch
    // file and in a heredoc feeding the patch alike; one naming none is read whole, as before.
    const patch = u.what === PATCH
    for (const m of await mentioned(patch ? await patchHeredocsCut($, command, text, u.words) : text, home, inCheckout, isSet)) {
      unnamed = true
      if (!out.includes(m)) {
        out.push(m)
        guessed.push(m)
      }
    }
    const read = await texts(u.inputs)
    for (const t of read)
      for (const m of await mentioned(patch ? (patchNames(t) ?? t) : t, home, inCheckout, isSet)) {
        unnamed = true
        if (!out.includes(m)) out.push(m)
      }
  }
  // #3021: a command mod-kit marks `unread` (eval, a command a value names, an alias, ssh, a trap
  // whose text the shell expands, a word rtk's proxy splits) runs what its words do not say, so its
  // words were read as writing nothing: `eval "printf ... >> AGENTS.md"` saved unasked. Guessed at
  // as a program the reader read is, from the lasting memory its words name, a bare name placed in
  // the folder mod-kit says it runs in, and refused where that cannot be followed (#5959).
  for (const u of w.unread ?? [])
    for (const m of await mentioned(u.words.join('\n'), home, inCheckout, isSet, u.folder, command)) {
      unnamed = true
      if (!out.includes(m)) {
        out.push(m)
        guessed.push(m)
      }
    }
  // A file found only by what the command mentions, beside a target the words cannot name (#743),
  // is in `guessed` already and counts the same.
  return { files: out, guessed, handed, unknown, writes: w, asked: askedAbout({ files: out, unnamed: unnamed || guessed.length > 0 }, everywhere) }
}

// Whether git can bring a file back once it is deleted or emptied (#3402), asked of git itself in the file's
// folder: held with no changes since its last commit ('git'), held with changes since ('changed'),
// or not held, in a repository or in none ('none'). Anything else git says, or a git that cannot
// run, is 'unknown' with its words, never read as held: the question then says it could not be read.
const gitHolds = async ($: EngineInterface, abs: string): Promise<Pick<AskBeforeSavingRemoval, 'back' | 'why'>> => {
  const at = abs.replace(/\/+$/, '').lastIndexOf('/')
  const dir = abs.slice(0, at) || '/'
  const name = abs.replace(/\/+$/, '').slice(at + 1)
  const said = (r: { exitCode: number; stderr: string }) => r.stderr.trim().split('\n')[0] || `git exited ${r.exitCode}`
  try {
    const held = await $.process.run(['git', '-C', dir, '--literal-pathspecs', 'ls-files', '-z', '--', name], { timeoutMs: 5000 })
    if (held.exitCode !== 0) return /not a git repository/i.test(held.stderr) ? { back: 'none' } : { back: 'unknown', why: said(held) }
    if (!held.stdout) return { back: 'none' }
    const changed = await $.process.run(['git', '-C', dir, '--literal-pathspecs', 'status', '--porcelain', '-z', '--', name], { timeoutMs: 5000 })
    if (changed.exitCode !== 0) return { back: 'unknown', why: said(changed) }
    return { back: changed.stdout ? 'changed' : 'git' }
  } catch (err) {
    return { back: 'unknown', why: message(err) }
  }
}

// What is at a path, in the engine's own words ('file', 'dir' for a folder, 'other'), or undefined
// for nothing that can be looked at. The answer keeps the engine's type, so a word it never gives
// fails the type check (the first build compared with a word of its own and never saw a folder).
const kindAt = async ($: EngineInterface, path: string) => {
  try {
    return (await $.fs.stat(path)).kind
  } catch {
    return undefined
  }
}

// What the disk says of where a move lands (#3402, #3478): whether it goes inside a folder, and
// whether a file is there for it to replace.
//
// Onto one name: something is there, and it is not known to be a folder, so it is said as replaced.
// One that cannot be looked at is taken as a file, since "can be moved back" would be the claim
// nothing measured.
//
// Into a folder (the words say so, or the one name it is moved onto is a folder on the disk): the
// file lands inside under its own name, so that is where to look. Until #3478 a note moved onto a
// folder with no trailing slash was said to be one that "can be moved back" whatever the folder
// held. A file named outright replaces the one of its name there. A pattern replaces each name it
// can match that both folders hold. Where that cannot be looked at (a folder no path names, a guess
// at the file, a place that is there and is no folder), it says so, and claims neither.
const movedOnto = async (look: Look, c: RemovalCandidate): Promise<{ into?: true; replaces?: true; unseen?: true }> => {
  const there = c.toPath !== undefined && (await look.exists(c.toPath)) ? ((await look.kind(c.toPath)) ?? 'unread') : undefined
  // Onto one name no path names (a variable): nothing there can be looked at, so nothing is
  // claimed of it, where it used to be said as one that "can be moved back".
  if (!c.into && c.toPath === undefined && c.to !== undefined) return { unseen: true }
  if (!c.into && !(c.onto && there === 'dir')) return there !== undefined && there !== 'dir' ? { replaces: true } : {}
  const into = { into: true as const }
  if (c.toPath === undefined || c.guessed || (there !== undefined && there !== 'dir')) return { ...into, unseen: true }
  // No folder there yet (one the same command makes first): nothing in it to replace.
  if (there === undefined) return into
  if (!c.pattern) {
    if (c.path === undefined) return { ...into, unseen: true }
    const at = `${c.toPath}/${c.path.replace(/\/+$/, '').split('/').pop() ?? ''}`
    return (await look.exists(at)) && (await look.kind(at)) !== 'dir' ? { ...into, replaces: true } : into
  }
  // A pattern: `path` is the folder it is matched in, and its own last part is the pattern.
  if (c.path === undefined || !(await look.exists(c.path))) return { ...into, unseen: true }
  return replacedBy(c.file.split('/').pop() ?? '', await look.names(c.path), await look.names(c.toPath)).length ? { ...into, replaces: true } : into
}

// The looks at the disk a removal's wording rests on: whether something is at a path, what it is,
// and the names a folder holds.
type Look = { exists: (path: string) => Promise<boolean>; kind: (path: string) => ReturnType<typeof kindAt>; names: (folder: string) => Promise<string[]> }
// As main looks: with no time of its own, only the one the hook gives all its looks (LOOKS_MS,
// `judged` below), and a failure failing the hook, which fails closed.
const plainLook = ($: EngineInterface): Look => ({ exists: path => $.fs.exists(path), kind: path => kindAt($, path), names: async folder => (await $.fs.list(folder)).map(e => e.name) })

// A look that failed, or that did not answer inside MOVE_LOOK_MS (#3478, the third fix round).
class LookFailed extends Error {}
// The same looks for a move the reader marked, each bounded: MOVE_LOOK_MS for all of them together,
// on the engine's clock, and a look that fails or is still out when the time is up throws
// LookFailed, as does a clock that cannot be set. Until this, a disk that never answered (a hung
// mount where the archive is) held the hook to its 10 second budget, and a hook cut there lets the
// command run with no question.
const boundedLook = ($: EngineInterface): Look => {
  const late = new Promise<never>((_, reject) => {
    try {
      $.clock.after(MOVE_LOOK_MS, () => reject(new LookFailed('the disk did not answer in time')))
    } catch (err) {
      reject(new LookFailed(message(err)))
    }
  })
  late.catch(() => undefined)
  const within = <T>(read: () => Promise<T>): Promise<T> =>
    Promise.race([
      (async () => {
        try {
          return await read()
        } catch (err) {
          throw new LookFailed(message(err))
        }
      })(),
      late,
    ])
  return { exists: path => within(() => $.fs.exists(path)), kind: path => within(async () => (await $.fs.stat(path)).kind), names: folder => within(async () => (await $.fs.list(folder)).map(e => e.name)) }
}

// Whether the moves mod-kit's reader marked in a command may be worded as moves (#3478, the third
// fix round): the command is the mv and nothing that could take a file away (rules.ts moveAlone),
// every marked move goes to a place a path names that is there now, or that a plain mkdir earlier
// in the command makes under the same text, and each copy before the mv lands where nothing is.
// A destination that is not there is otherwise one the mv cannot be shown to reach: under a name
// that differs only by case it is another command's folder on a disk that ignores case.
const movesStand = async ($: EngineInterface, command: string, w: Writes, look: Look): Promise<boolean> => {
  const alone = moveAlone(command, await $.modkit.pipeline({ command, assignments: true }))
  if (alone === undefined) return false
  for (const c of w.changes ?? []) {
    if (c.to === undefined) continue
    if (c.to.path === undefined) return false
    if (!(await look.exists(c.to.path)) && !madeFirst(alone, c.to.word)) return false
  }
  for (const word of alone.copies) {
    const copy = w.files.find(f => f.word === word)
    if (copy?.path === undefined || (await look.exists(copy.path))) return false
  }
  return true
}
// The same writes with no move marked, which is what main's reader gives: a pattern a mv takes
// away is then a deletion, and a note named outright is said as main says it.
const unmarked = (w: Writes): Writes => ({ ...w, changes: (w.changes ?? []).map(({ to: _to, ...c }) => c) })

// The lasting memory a Bash call would remove, move away or empty (#3402), each as the removal's question
// says it, or none. From the changes mod-kit's reader reported for the command (lastingTargets'
// read), judged by the rule module, then asked of the disk: a file that is not there is no removal,
// a folder taken whole counts only for the lasting memory found under it, a move says whether a
// file is where it lands, and a deletion says what git holds. A disk that cannot say fails the
// hook, which fails closed, but for the looks a marked move's wording rests on: those share
// MOVE_LOOK_MS, and one that fails or runs out of it leaves the question main asks, read with
// main's own looks (below). All of it, those looks and main's alike, runs inside the one time a
// hook gives its looks (LOOKS_MS, `judged` below), past which the call is asked about from its
// words alone.
//
// What the words would remove is read first, and a command that takes no lasting memory away ends
// there, with no look at where anything lands (lessons review of 4800a64ad3: whether a marked move
// stands was asked of the disk for every mv, so a move of any file to a slow place waited on it).
const NO_REMOVALS: AskBeforeSavingRemoval[] = []
const removalsOf = async ($: EngineInterface, tool: string, input: Record<string, unknown>, { home }: Where, w: Writes | undefined): Promise<AskBeforeSavingRemoval[]> => {
  if (tool !== 'Bash' || w === undefined || !(w.changes ?? []).some(c => takesAway(c.does))) return NO_REMOVALS
  const command = String(input.command ?? '')
  const disk = await diskOf($, home)
  const candidates = await candidatesOf($, command, home, w, disk)
  if (!candidates.length) return NO_REMOVALS
  // A move the reader marked is worded as one only while the whole command and the disk bear it
  // out, every look bounded; otherwise, and when a look fails or runs out of time, the removals are
  // read again as main reads them, from writes with no move marked and with main's own looks.
  if (!(w.changes ?? []).some(c => c.to !== undefined)) return removalsRead($, home, candidates, plainLook($))
  const look = boundedLook($)
  try {
    if (await movesStand($, command, w, look)) return await removalsRead($, home, candidates, look)
  } catch (err) {
    if (!(err instanceof LookFailed)) throw err
  }
  return removalsRead($, home, await candidatesOf($, command, home, unmarked(w), disk), plainLook($))
}
// What a command's words would remove (rules.ts removalCandidates), read as its mentions are.
const candidatesOf = async ($: EngineInterface, command: string, home: string, w: Writes, { inCheckout, isSet }: Disk): Promise<RemovalCandidate[]> =>
  removalCandidates(w, home, inCheckout, command, isSet, { text: mentionsAny(command) ? await mentionText($, command) : command })
const removalsRead = async ($: EngineInterface, home: string, candidates: readonly RemovalCandidate[], look: Look): Promise<AskBeforeSavingRemoval[]> => {
  const out: AskBeforeSavingRemoval[] = []
  for (const c of candidates) {
    const found: string[] = []
    if (c.holds) {
      for (const p of c.holds.paths) if (await $.fs.exists(p)) found.push(display(p, home))
      if (c.holds.projects !== undefined && (await $.fs.exists(c.holds.projects)))
        for (const e of await $.fs.list(c.holds.projects)) {
          if (found.length > 3) break
          const memory = `${c.holds.projects}/${e.name}/memory`
          if (await $.fs.exists(memory)) found.push(display(memory, home))
        }
      if (!found.length) continue
    } else if (c.path !== undefined && !(await $.fs.exists(c.path))) continue
    const folder = !c.holds && !c.pattern && c.tree && c.path !== undefined && (await kindAt($, c.path)) === 'dir'
    const shape = {
      file: c.file,
      ...(folder ? { folder: true as const } : {}),
      ...(c.pattern ? { pattern: true as const } : {}),
      ...(c.names ? { names: c.names } : {}),
      ...(found.length ? { holds: found.slice(0, 3), ...(found.length > 3 ? { more: true as const } : {}) } : {}),
      ...(c.guessed ? { guessed: true as const } : {}),
    }
    if (c.how === 'move') {
      const landed = await movedOnto(look, c)
      // A mv told to replace nothing (-n) leaves both files as they are where it would have replaced one.
      const { replaces, ...rest } = landed
      const said = replaces && c.keeps ? { ...rest, stays: true as const } : landed
      out.push({ ...shape, how: 'move', ...(c.to !== undefined ? { to: c.to } : {}), ...said })
    } else
      out.push({
        ...shape,
        how: c.how,
        // A deletion that is a move onto a name another source of the command may take says where it was sent (#3505).
        ...(c.how === 'delete' && c.sharedAt !== undefined ? { sharedAt: c.sharedAt } : {}),
        ...(c.path !== undefined ? await gitHolds($, c.path) : { back: 'unknown' as const, why: 'its path could not be read from the command' }),
      })
  }
  return out
}

// The one time a hook gives all its looks for a Bash call (#3478, the fifth fix round; the list of
// them is in docs/mods-design.md). Every look is a call on the engine that answers later, none
// reads the disk in the hook's own turn, so each can be left behind: `within` answers with the work
// or, once the time is up, throws Late, and the work left waiting changes nothing when it ends,
// since a reading only looks. Until this, only a marked move's looks had a time (MOVE_LOOK_MS);
// the reading that followed them, what git holds, a patch file, a checkout under a temporary
// folder and a shell profile had none, on main as here, so a disk that never answered held the
// hook until Claude Code cut it, and a hook cut there lets the command run with no question.
//
// A clock that cannot be set (a reload drops it) leaves the looks with no time, as they were:
// refusing instead would refuse every Bash call of the session.
class Late extends Error {}
type Due = { within: <T>(work: () => Promise<T>) => Promise<T> }
let toldNoClock = false
const dueIn = ($: EngineInterface, ms: number): Due => {
  // A timer that is never set never comes, so `within` is then the work alone. In this mod's tests
  // the engine keeps such a failure to itself ("$.clock.after refused", in its own report) and the
  // call returns as if set, so the line below is for an engine that throws, which no test reaches.
  const late = new Promise<never>((_, reject) => {
    try {
      $.clock.after(ms, () => reject(new Late(NO_ANSWER.message)))
    } catch (err) {
      if (toldNoClock) return
      toldNoClock = true
      $.ui.log(`Ask before saving could not time its looks at the disk (${message(err)}), so a Bash call waits on a disk that does not answer for as long as it takes. A new session sets the clock again.`)
    }
  })
  late.catch(() => undefined)
  return { within: work => Promise.race([work(), late]) }
}
const dueFor = ($: EngineInterface, tool: string): Due | undefined => (tool === 'Bash' ? dueIn($, LOOKS_MS) : undefined)

// What a call saves and what it removes, as one hook judges it: `targets` and `removes`, or `held`,
// the refusal for a call nothing could be said of. `late` marks a reading made from the words alone.
type Judged = { targets: Targets; removes: AskBeforeSavingRemoval[]; late?: true }
type Held = { held: string }

// A Bash call read from its words alone, once its looks ran out of time (#3478, the fifth fix
// round): the same judgement with nothing asked of the disk, each answer it would have given taken
// on the side that asks. A rules file under a temporary folder counts as in a checkout, a variable
// as set, and every file the words would remove as there (removalsUnseen: a deletion nothing can be
// said to bring back, never a move). A patch or script file the command reads cannot be read, and
// may name any file, so no question could name what the call writes: it is refused outright, as is
// a call whose words name no lasting memory at all, since the look that ran out of time was made
// for something. It never throws and has a time of its own, so a call is never passed, and a hook
// never fails a second time, for want of this.
const fromWords = async ($: EngineInterface, input: Record<string, unknown>, at: Where): Promise<Judged | Held> => {
  const held = (why: string): Held => ({ held: cannotCheck({ message: why }) })
  try {
    return await dueIn($, WORDS_MS).within(async () => {
      const unread = { inputs: false }
      const always = async () => true
      const none: Disk = {
        inCheckout: always,
        isSet: always,
        texts: async paths => {
          if (paths.length) unread.inputs = true
          return []
        },
      }
      const targets = await lastingTargets($, 'Bash', input, at, none)
      if (unread.inputs) return held(NO_ANSWER.message)
      const command = String(input.command ?? '')
      const w = targets.writes
      const removes = w === undefined || !(w.changes ?? []).some(c => takesAway(c.does)) ? NO_REMOVALS : removalsUnseen(await candidatesOf($, command, at.home, unmarked(w), none), at.home)
      return targets.files.length || removes.length ? { targets, removes, late: true as const } : held(NO_ANSWER.message)
    })
  } catch (err) {
    return held(err instanceof Late ? NO_ANSWER.message : `${NO_ANSWER.message}, and its words could not be read either: ${message(err)}`)
  }
}

// One hook's judgement of a call: the files it saves to and, where `wants` says so, what it
// removes, every look a Bash call needs inside `due`. A look that fails still fails the hook, which
// judges once more and then refuses (main's rule, kept: a refusal passes nothing, and a question
// there would let Dan approve what main refuses outright). Only time running out is answered from
// the words.
const judged = async ($: EngineInterface, tool: string, input: Record<string, unknown>, at: Where, due: Due | undefined, wants: (targets: Targets) => boolean = () => true): Promise<Judged | Held> => {
  const read = async (): Promise<Judged> => {
    const targets = await lastingTargets($, tool, input, at)
    return { targets, removes: wants(targets) ? await removalsOf($, tool, input, at, targets.writes) : NO_REMOVALS }
  }
  if (due === undefined) return read()
  try {
    return await due.within(read)
  } catch (err) {
    if (!(err instanceof Late)) throw err
  }
  return fromWords($, input, at)
}

// What would be saved, as the rule's text: a new file's whole text, the lines a rewrite adds, an
// Edit's new text, a Bash command as written. Claude reads it; Dan reads Claude's plain words.
const savedText = async ($: EngineInterface, tool: string, input: Record<string, unknown>, at: Where): Promise<string> => {
  if (tool === 'Edit') return String(input.new_string ?? '')
  if (tool !== 'Write') return String(input.command ?? '')
  // No file there yet: the whole content is what would be saved. One that exists and cannot be read
  // fails the hook, and the hook fails closed. One that is no ordinary file (/dev/stdin, a fifo) is
  // never opened (#1814): what it holds now is unknown, never empty, so the whole content is said,
  // with why its new lines could not be told.
  const abs = resolvePath(String(input.file_path ?? ''), at.cwd, at.home)
  const old = await textNow($, abs)
  if ('unreadable' in old)
    return `${addedText(String(input.content ?? ''), undefined)} (the whole of what it writes: ${display(abs, at.home)} could not be read before it, as ${old.unreadable}, so which lines are new could not be told)`
  return addedText(String(input.content ?? ''), 'text' in old ? old.text : undefined)
}

// What a file a call writes holds now, by mod-kit's one reader of it (#1814), which never opens a
// device or a fifo: a read of one waited for ever, so the call never ran.
const textNow = ($: EngineInterface, path: string): Promise<Current> =>
  currentText({ exists: p => $.fs.exists(p), stat: (p, o) => $.fs.stat(p, o), read: p => $.fs.read(p) }, path)

// A note Claude reads at its next step, never shown to Dan as typed. A note that cannot be added is
// a toast carrying the whole note and why, so Dan sees what Claude was not told.
const tell = async ($: EngineInterface, text: string) => {
  let why: string | undefined
  try {
    const r = (await $.session.append({ message: { type: 'user', content: [{ type: 'text', text }] } })) as { deny?: string }
    if (r && typeof r.deny === 'string') why = r.deny
  } catch (err) {
    why = message(err)
  }
  if (why !== undefined) $.ui.toast(`Claude was not told: ${text} (${why})`, { timeoutMs: 10_000 })
}

// A run as a sentence's first words (#3811): "The command that hands <file> to a script".
const theRun = (files: readonly string[], run: NonNullable<AskBeforeSavingApproval['run']>): string => {
  const named = runNamed(files, run.unknown)
  return `${named.charAt(0).toUpperCase()}${named.slice(1)}`
}

// What Dan reads when an approval lapses: unused, or sent and refused by another guard before it
// was saved, which is never called unused (#764, L11).
const lapsedFor = (x: AskBeforeSavingApproval) => {
  // A removal's approval (#3402) lapses in its own words: no save was approved, and none was lost.
  // So does a run's (#3811).
  if (forCommand(x))
    return x.refused !== undefined
      ? `${approvalOf(x, 'you')} for ${approvedFor(x)} lapsed after ${MINUTES} minutes: Claude sent the command, but it was refused before it ran (${x.refused}), and it did not run within that time.`
      : `${approvalOf(x, 'you')} for ${approvedFor(x)} lapsed after ${MINUTES} minutes unused, so it no longer lets that command through.`
  const where = x.files.join(', ')
  return x.refused !== undefined
    ? `${approvalOf(x, 'you')} for saving to ${where} lapsed after ${MINUTES} minutes: Claude sent the save, but it was refused before it was saved (${x.refused}), and it was not saved within that time.`
    : `${approvalOf(x, 'you')} for saving to ${where} lapsed after ${MINUTES} minutes unused, so it no longer lets that save through.`
}

// Every approval past its time is taken out and said, to Dan and to Claude (L523): one Claude never
// used must not stand open, and must not lapse in silence either.
const lapse = async ($: EngineInterface) => {
  const now = await $.clock.now()
  let gone: AskBeforeSavingApproval[] = []
  await update($, approvalsRef, a => {
    gone = (a ?? []).filter(x => !stands(x.until, now))
    return (a ?? []).filter(x => stands(x.until, now))
  })
  for (const x of gone) {
    const where = x.files.join(', ')
    $.ui.toast(lapsedFor(x), { timeoutMs: 10_000 })
    if (forCommand(x)) {
      await tell(
        $,
        x.refused !== undefined
          ? `${approvalOf(x, 'dan')} on ${approvedFor(x)} lapsed after ${MINUTES} minutes: the command you sent was refused before it ran (${x.refused}), so ${nothingDone(x)}, and ${againOf(x)}.`
          : `${approvalOf(x, 'dan')} on ${approvedFor(x)} lapsed after ${MINUTES} minutes unused: it no longer lets that command through, and ${againOf(x)}.`,
      )
      continue
    }
    await tell(
      $,
      x.refused !== undefined
        ? `${approvalOf(x, 'dan')} on saving this to ${where} lapsed after ${MINUTES} minutes: the save you sent was refused before it was saved (${x.refused}), so nothing was saved, and ${againOf(x)}.`
        : `${approvalOf(x, 'dan')} on saving this to ${where} lapsed after ${MINUTES} minutes unused: it no longer lets that save through, and ${againOf(x)}.`,
    )
  }
}
// Times the lapse, never throwing: a timer that cannot be set is said. The approval is then refused
// on its age where it is used, and said at session end, so only the announcement on time is lost.
// Named by the approval itself, so the toast says the answer Dan pressed (lessons review of #869).
const lapseAfter = ($: EngineInterface, ms: number, x: AskBeforeSavingApproval) => {
  try {
    $.clock.after(Math.max(0, ms), () => void lapse($).catch(err => $.ui.toast(`Ask before saving could not take out an approval past its time: ${message(err)}`)))
  } catch (err) {
    $.ui.toast(untimed(x, message(err)), { timeoutMs: 10_000 })
  }
}

// The approval for this save, taken as the call that uses it arrives, refused on its age there too
// (L567): a timer a reload dropped never said it lapsed. A lapsed one is taken out and said.
// `facts` is what the call does to the lessons file as it stands now (#3343 route 2, NO_FACTS for
// any other save): an approval whose question did not name every one of them does not cover the
// call, whenever it was given, one stored before questions were kept among them. It is left
// standing and handed back as `short`, with the names its question lacks, so the refusal says why
// the call is asked about again.
// `run` says the call is a run that only hands lasting memory to a script (#3811): it takes only a
// Run it, and a save takes only an answer to a save's question, so neither answer stands in for the other.
const takeApproval = async ($: EngineInterface, key: string, facts: LessonFacts, run: boolean) => {
  const now = await $.clock.now()
  let live: AskBeforeSavingApproval | undefined
  let short: AskBeforeSavingApproval | undefined
  let lapsed: AskBeforeSavingApproval[] = []
  await update($, approvalsRef, a => {
    live = undefined
    short = undefined
    lapsed = []
    const keep: AskBeforeSavingApproval[] = []
    for (const x of a ?? []) {
      // An approval of a removal (#3402) is no approval of a save, whatever call it was given for.
      const fits = savesThis(x, key) && !x.removes?.length && (x.run !== undefined) === run
      if (fits && !stands(x.until, now)) lapsed.push(x)
      else if (fits && !coversFacts(facts, x.asked)) {
        short ??= x
        keep.push(x)
      } else if (fits && !live) live = x
      else keep.push(x)
    }
    return keep
  })
  for (const x of lapsed) $.ui.toast(lapsedFor(x), { timeoutMs: 10_000 })
  const lacks = short as AskBeforeSavingApproval | undefined
  return { live: live as AskBeforeSavingApproval | undefined, lapsed: lapsed[0] as AskBeforeSavingApproval | undefined, short: lacks === undefined ? undefined : unnamed(facts, lacks.asked) }
}

// The approval for this removal (#3402), taken as the call that uses it arrives: Dan's Delete, Move
// or Empty for this call, covering exactly what it removes now with the consequence he was told
// (coversRemoval). An approval of a save never fits, and one whose file has changed since (git
// holds it differently, another file is at the move's end) is left to lapse, so he is asked again
// with what is true now. A lapsed one is taken out and said, as a save's is.
const takeRemoval = async ($: EngineInterface, key: string, removes: readonly AskBeforeSavingRemoval[], files: readonly string[]) => {
  const now = await $.clock.now()
  let live: AskBeforeSavingApproval | undefined
  let lapsed: AskBeforeSavingApproval[] = []
  await update($, approvalsRef, a => {
    live = undefined
    lapsed = []
    const keep: AskBeforeSavingApproval[] = []
    for (const x of a ?? []) {
      const fits = savesThis(x, key) && coversRemoval(x, removes, files)
      if (fits && !stands(x.until, now)) lapsed.push(x)
      else if (fits && !live) live = x
      else keep.push(x)
    }
    return keep
  })
  for (const x of lapsed) $.ui.toast(lapsedFor(x), { timeoutMs: 10_000 })
  return { live: live as AskBeforeSavingApproval | undefined, lapsed: lapsed[0] as AskBeforeSavingApproval | undefined }
}

// A removal held while the Mac is asleep (#841, #3402): noted for Dan's morning report as a finding,
// the kind his report has for anything else noticed, and refused without asking him. Null while
// awake, or when scope modes is not loaded or cannot say, as for a save.
const removalWhileAsleep = async ($: EngineInterface, removes: readonly AskBeforeSavingRemoval[], command: string): Promise<string | null> => {
  try {
    if (!(await ($ as unknown as { scopeModes: ScopeModes }).scopeModes.isAsleep())) return null
  } catch {
    return null
  }
  try {
    const r = await ($ as unknown as { scopeModes: ScopeModes }).scopeModes.sleepNote({ kind: 'finding', text: removalNote(removes, command) })
    if (!r.isNoted) return null
    return removalAsleep(removes)
  } catch (err) {
    return removalAsleep(removes, message(err))
  }
}

// The text a call adds to the lessons file, when it is an Edit or Write to that file and all it does
// is add (#867); undefined for anything else. An Edit or Write writes its own file_path and nothing
// else, so the path is the whole judgement of where it saves, and it is judged before anything is
// read: a Bash call is never looked into here (second lessons review of #869, where a refused shell
// call's target reads failed and replaced the refusal that stopped it). A file that exists and cannot
// be read fails the hook, and the hook fails closed.
// `now` reads the file as it is, by mod-kit's currentText, handed in so the noun (#1483), which may
// not pass its engine to a helper, reads through its own. A lessons file that is no ordinary file (a
// fifo, a link to a device) is never opened (#1814), and what a call adds to it cannot be told, so
// no lesson approval covers it.
const lessonAddedBy = async (tool: string, input: Record<string, unknown>, at: Where, now: (file: string) => Promise<Current>): Promise<string | undefined> => {
  if (tool !== 'Edit' && tool !== 'Write') return undefined
  const file = lessonsFile(at.home)
  if (resolvePath(String(input.file_path ?? ''), at.cwd, at.home) !== file) return undefined
  // The file as it is now: an Edit's kept text is judged against it as well as a Write's content.
  const old = await now(file)
  if ('unreadable' in old) return undefined
  return lessonAddition(tool, input, 'text' in old ? old.text : undefined)
}
const lessonAdded = ($: EngineInterface, tool: string, input: Record<string, unknown>, at: Where): Promise<string | undefined> =>
  lessonAddedBy(tool, input, at, file => textNow($, file))

// What an Edit or Write does to the entries of the lessons file (independent review of #3320), from
// one reading of the file: `added`, the one entry it adds at an entry boundary, as lessonAddedBy
// gives it; `touched`, the numbers of the entries it adds or changes (rules.ts entriesTouched); and
// `misplaced`, where a single added entry would land when that is no entry boundary. A write that
// touches an entry is covered by Dan's answer in the lesson picker or by nothing: a For good never
// covers it. A lessons file that cannot be read is judged as if every entry the write holds were
// new, so nothing reaches it unseen behind a failed read.
//
// `facts` is what a write that touches no entry does to the file all the same (#3343 route 2, rules.ts
// lessonFacts): the entries it takes out whole or moves to another section, and the headings it
// changes. Such a write is asked For good as ever, and the question, a For good already standing and
// Dan's own permanent words each cover it only by naming every one of them (coversFacts). They are
// read only for a write that touches no entry, which is the only one ever asked For good; a lessons
// file that cannot be read gives `unread`, which nothing covers.
type LessonEdit = { added: string | undefined; touched: string[]; misplaced: string | undefined; facts: LessonFacts }
const NO_LESSON_EDIT: LessonEdit = { added: undefined, touched: [], misplaced: undefined, facts: NO_FACTS }
const lessonEditBy = async (tool: string, input: Record<string, unknown>, at: Where, now: (file: string) => Promise<Current>): Promise<LessonEdit> => {
  if (tool !== 'Edit' && tool !== 'Write') return NO_LESSON_EDIT
  const file = lessonsFile(at.home)
  if (resolvePath(String(input.file_path ?? ''), at.cwd, at.home) !== file) return NO_LESSON_EDIT
  const old = await now(file)
  if ('unreadable' in old) {
    const touched = entriesTouched(tool, input, undefined)
    return { added: undefined, touched, misplaced: undefined, facts: touched.length ? NO_FACTS : { ...NO_FACTS, unread: old.unreadable } }
  }
  const text = 'text' in old ? old.text : undefined
  const placed = lessonPlaced(tool, input, text)
  const touched = entriesTouched(tool, input, text)
  return { added: placed !== undefined && placed.misplaced === undefined ? placed.entry : undefined, touched, misplaced: placed?.misplaced, facts: touched.length ? NO_FACTS : lessonFacts(tool, input, text) }
}
const lessonEdit = ($: EngineInterface, tool: string, input: Record<string, unknown>, at: Where): Promise<LessonEdit> => lessonEditBy(tool, input, at, file => textNow($, file))

// Whether a shell command writes or may write the installed lessons file (#3343, rules.ts
// lessonsByShell), read from the one judgement of the command (lastingTargets), so every way mod-kit's
// reader finds a write of it counts: its words, a script it is handed to, a mention beside a write
// the words do not name. Such a command is covered by nothing: what it does to an entry cannot be
// read, so neither a For good nor words of Dan's let it through (an index cover never could: it
// covers a call whose one file is a MEMORY.md). Never an Edit or a Write, which are read
// (lessonEdit), nor a command that only reads the file.
const shellLessons = (tool: string, targets: Targets, home: string): boolean => tool === 'Bash' && lessonsByShell(targets.files, home)
// What such a command is refused with, the Edit route named: said where the call is sent, and again
// where a removal's question finds its command has come to be one (#3402).
const shellLessonsRefusal = (targets: Targets, home: string): string => {
  const file = display(lessonsFile(home), home)
  const how = { guessed: targets.guessed.includes(file), handed: targets.handed.includes(file), unknown: targets.unknown }
  return byShellOnly(file, how, targets.files.filter(f => f !== file))
}

// The approval Dan gave in the durable lesson picker for the lesson this text adds, taken as the call
// that uses it arrives, and refused on its age there (L567); one past its time is taken out and said.
const takeLesson = async ($: EngineInterface, added: string) => {
  const now = await $.clock.now()
  let live: AskBeforeSavingApproval | undefined
  let lapsed: AskBeforeSavingApproval[] = []
  await update($, approvalsRef, a => {
    live = undefined
    lapsed = []
    const keep: AskBeforeSavingApproval[] = []
    for (const x of a ?? []) {
      const fits = addsThis(x, added)
      if (fits && !stands(x.until, now)) lapsed.push(x)
      else if (fits && !live) live = x
      else keep.push(x)
    }
    return keep
  })
  for (const x of lapsed) $.ui.toast(lapsedFor(x), { timeoutMs: 10_000 })
  return { live: live as AskBeforeSavingApproval | undefined, lapsed: lapsed[0] as AskBeforeSavingApproval | undefined }
}

// The line a call adds to `index` (#1794), read by every route this mod judges: a Write's content and
// an Edit's result against the index as it is now, and a shell command that only appends text it
// spells out (rules.ts shellAppended, by mod-kit's one reader of what it runs and writes) appended to
// it. Undefined for anything else, which is asked about. An index that exists and cannot be read fails
// the hook, and the hook fails closed; one that is no ordinary file (a fifo, a link to a device) is
// never opened (#1814), and what a call adds to it cannot be told, so it is asked about. A shell
// command to a readable index that shellAppended does not read as a plain append is told apart
// (#2181), so its refusal can say that, rather than read as though Dan had approved nothing.
const NOT_AN_APPEND = Symbol('not an append')
const indexLineOf = async ($: EngineInterface, tool: string, input: Record<string, unknown>, at: Where, index: string): Promise<string | typeof NOT_AN_APPEND | undefined> => {
  const now = await textNow($, index)
  if ('unreadable' in now) return undefined
  const old = 'text' in now ? now.text : undefined
  if (tool === 'Write') return indexLineAdded(old, String(input.content ?? ''))
  if (tool === 'Edit') {
    const edited = editedFile(old, input)
    return edited === undefined ? undefined : indexLineAdded(old, edited)
  }
  const command = String(input.command ?? '')
  const appended = shellAppended(command, await $.modkit.pipeline({ command }), await $.modkit.writes({ command, cwd: at.cwd, home: at.home }), index, at.home)
  return appended === undefined ? NOT_AN_APPEND : indexLineAdded(old, (old ?? '') + appended)
}

// Whether a line of the index already links `name`, read as the guard reads the line it covers
// (linksOnlyTo), inside the time the hook gives its looks (#3478). Undefined when that cannot be
// told: no ordinary file, a read that fails, or a disk that does not answer in time. Nothing is then
// said of the line either way (#3506): whether the index already links the file is unknown, and the
// guard covers no line written to an index it cannot read (indexLineOf).
const indexLinks = async ($: EngineInterface, index: string, name: string): Promise<boolean | undefined> => {
  try {
    const now = await dueIn($, LOOKS_MS).within(() => textNow($, index))
    if ('unreadable' in now) return undefined
    return 'text' in now && now.text.split('\n').some(line => linksOnlyTo(line, name))
  } catch {
    return undefined
  }
}

// A For good on one memory file, once its save lands, also covers the one line in its folder's index
// linking to it (#1794), until the approval itself would lapse. Answers what Claude is told of it, or
// nothing when the save was no memory file's, or more than one file's, which covers no line. The
// cover is made as before in every case; only what Claude reads of it follows the index as it is
// (#3506): an index already linking the file is told so, with a change to that line asked about,
// since a session told a line "may be added" read it as leave to rewrite the one already there.
const coverFor = async ($: EngineInterface, used: AskBeforeSavingApproval): Promise<string | undefined> => {
  if (used.files.length !== 1) return undefined
  const { home } = await whereOf($)
  const file = memoryFileOf(resolvePath(used.files[0] ?? '', '/', home), home)
  if (!file) return undefined
  const made: AskBeforeSavingIndexCover = { ...file, files: used.files, until: used.until }
  await update($, coversRef, a => [...(a ?? []), made])
  const linked = await indexLinks($, file.index, file.name)
  if (linked === undefined) return undefined
  if (linked) return `${display(file.index, home)} already links to ${file.name}, and this For good does not cover changing that line: a change to it is asked about.`
  return `The one line in ${display(file.index, home)} that links to ${file.name} may be added without asking him again until this For good lapses; any other change to that index is asked about.`
}

// The cover a saved memory file's For good gives this call (#1794), taken as the call passes: a write
// whose one target is the index of a cover that still stands, adding only the one line linking that
// cover's file. Covers past their time are dropped in silence, here and wherever the list is written:
// Dan never answered about the index, so there is nothing of his to say lapsed. A shell command not
// read as a plain append takes nothing, and answers the covers that stand for that index (#2181).
// The index is read inside the time the hook gives its looks for a Bash call (`due`, #3478): one
// that does not answer in it covers nothing, so the save is asked about.
const takeCover = async ($: EngineInterface, tool: string, input: Record<string, unknown>, at: Where, { files, guessed, handed }: Targets, due: Due | undefined): Promise<AskBeforeSavingIndexCover | { unread: AskBeforeSavingIndexCover[] } | undefined> => {
  if (files.length !== 1 || guessed.length || handed.length) return undefined
  const now = await $.clock.now()
  const standing = ((await $.state.get(coversRef)).value ?? []).filter(c => stands(c.until, now) && display(c.index, at.home) === files[0])
  const index = standing[0]?.index
  if (index === undefined) return undefined
  const read = () => indexLineOf($, tool, input, at, index)
  const line = await (due === undefined
    ? read()
    : due.within(read).catch((err: unknown) => {
        if (err instanceof Late) return undefined
        throw err
      }))
  if (line === NOT_AN_APPEND) return { unread: standing.filter(c => c.index === index) }
  if (line === undefined) return undefined
  let hit = undefined as AskBeforeSavingIndexCover | undefined
  await update($, coversRef, a => {
    hit = undefined
    return (a ?? []).filter(c => {
      if (!stands(c.until, now)) return false
      if (hit || c.index !== index || !linksOnlyTo(line, c.name)) return true
      hit = c
      return false
    })
  })
  return hit
}

// What Claude reads when the approval for the call it sent has lapsed (#764: never "unused" for one
// it sent that another guard refused).
const lapsedSaveNext = (x: AskBeforeSavingApproval): string =>
  x.standing !== undefined ? againOf(x) : x.editFirst ? 'it no longer lets this command through' : 'he has to be asked again'

const lapsedNote = (x: AskBeforeSavingApproval) =>
  forCommand(x)
    ? x.refused !== undefined
      ? `${approvalOf(x, 'earlier')} on this ${x.run !== undefined ? 'run' : 'removal'} lapsed after ${MINUTES} minutes; the command you sent before was refused (${x.refused}), so ${x.standing !== undefined ? againOf(x) : 'he has to be asked again'}.`
      : `${approvalOf(x, 'earlier')} on this ${x.run !== undefined ? 'run' : 'removal'} lapsed after ${MINUTES} minutes unused, so ${x.standing !== undefined ? againOf(x) : 'he has to be asked again'}.`
    : x.refused !== undefined
    ? `${approvalOf(x, 'earlier')} on this save lapsed after ${MINUTES} minutes; the save you sent before was refused (${x.refused}), so ${lapsedSaveNext(x)}.`
    : `${approvalOf(x, 'earlier')} on this save lapsed after ${MINUTES} minutes unused, so ${lapsedSaveNext(x)}.`

// What a subagent is told when its write would save lasting memory: refused, never asked (#777).
const agentRefusal = ({ files, guessed, handed, unknown, asked }: Targets) =>
  (guessed.length || handed.length
    ? `Not saved: ${writesWhat(files, guessed, handed, unknown)}. ${unknownRemedy(handed, unknown)}Only the main session may write it${viaMain(asked).after}. `
    : `Not saved: this would write lasting memory (${files.join(', ')}), which only the main session may do${viaMain(asked).after}. `) +
  `If this is not a save to memory (a test fixture, or a file whose text only mentions one), make the change with Edit or Write on the file itself. ` +
  `If it is a standing rule, put the rule and the file in your final report, and the main session ${viaMain(asked).will('save it')}.`

type AskInput = { questions?: { question?: unknown; header?: unknown; options?: unknown; multiSelect?: unknown }[]; answers?: unknown; metadata?: { source?: unknown; rule?: unknown; check?: unknown; short?: unknown } }
type AskResult = { answers?: Record<string, unknown>; questions?: { question?: unknown }[]; response?: unknown; afkTimeoutMs?: unknown }

// Whether a prompt is Dan's own words, asked of mod-kit's one reader (#1135). One that cannot answer
// (a mod-kit loaded before it had the reader, which a reload can leave, standing rule 5) reads the
// prompt as not his, the side that changes nothing here, said once in the transcript; the prompt
// itself always goes on (L73).
let toldNoReader = false
const dansWords = async ($: EngineInterface, origin: { readonly kind?: string } | undefined): Promise<boolean> => {
  try {
    return await $.modkit.isDans({ origin })
  } catch (err) {
    if (!toldNoReader) {
      toldNoReader = true
      $.ui.log(`Ask before saving could not ask mod-kit whether your message was your own words (${message(err)}), so it read it as not yours. A new session loads mod-kit again.`)
    }
    return false
  }
}

// The guard that kept mod-kit's blocked card for this call, which a guard does just before it
// refuses: its word that the call was stopped before it ran (#3811). Only mod-kit's `blocked` sets
// the name, so no other card and nothing a command prints can say it. A card that cannot be read is
// no card: the answer is then used up, as a failed command's is.
const blockedBy = async ($: EngineInterface, id: string): Promise<string | undefined> => {
  if (!id) return undefined
  try {
    const kept = (await $.state.get({ plugin: 'mod-kit', key: 'cards', id })).value as { blockedBy?: unknown } | undefined
    return typeof kept?.blockedBy === 'string' && kept.blockedBy ? kept.blockedBy : undefined
  } catch (err) {
    $.ui.log(`Ask before saving could not read whether a guard blocked this call (${message(err)}), so it read it as a command that ran and failed: Dan's answer for it is used up.`)
    return undefined
  }
}

const noteEditTried = async ($: EngineInterface, tool: string, input: Record<string, unknown>): Promise<void> => {
  if (tool !== 'Edit' && tool !== 'Write') return
  const waiting = (await $.state.get(pendingRef)).value ?? []
  if (!waiting.some(q => q.editTried === false)) return
  const { files } = await lastingTargets($, tool, input, await whereOf($))
  if (!files.length) return
  await update($, pendingRef, p => (p ?? []).map(q => (q.editTried === false ? { ...q, editTried: true } : q)))
}

const hidesItsTarget = (tool: string, targets: Targets, home: string): boolean =>
  tool === 'Bash' && !isRun(tool, targets) && !shellLessons(tool, targets, home) && targets.guessed.length > 0 && !namesLessons([...targets.files, ...targets.guessed])

const sentToEditFirst = async ($: EngineInterface, tool: string, targets: Targets, home: string): Promise<boolean> =>
  hidesItsTarget(tool, targets, home) && !(await asksEverywhere($))

// One hook over the three tools, matched as any one of them. Named, so its catch can run it again (#2026).
const saveCall: MatchedHook<'tool.call', { tool: typeof TOOL_NAMES }> = async ($, e, next) => {
  const tool = e.tool
  const raw = e as unknown as Record<string, unknown>
  const id = String(raw.tool_use_id ?? '')
  const input = toolArgs(raw)

  // A subagent's call (#777): judged here, where the loop is known, refused when it would save
  // lasting memory, and never asked about. One the tool.check hook beneath must let through.
  if (e.agentId !== undefined) {
    const at = await whereOf($)
    // What it removes is read only where it saves nothing, as it always was. A Bash call whose
    // looks ran out of time is judged from its words, and one nothing can be said of is refused.
    const read = await judged($, tool, input, at, dueFor($, tool), t => !t.files.length)
    if ('held' in read) return { deny: read.held }
    const { targets, removes: gone } = read
    if (targets.files.length) {
      const where = targets.files.join(', ')
      const listed = (await $.agent.list()).some(a => a.id === e.agentId)
      // A run that only hands those files to a script (#3811) is refused the same, and said as a run.
      const run = isRun(tool, targets)
      const asksDan = targets.asked && !(await sentToEditFirst($, tool, targets, at.home))
      // Claude Code's own background loop (the memory writer): the main session decides with Dan.
      if (!listed)
        await tell(
          $,
          run
            ? runLoopNote(targets.files, targets.unknown, await savedText($, tool, input, at), targets.asked)
            : `A background loop of Claude Code's (the memory writer, or another agent no list names) tried to save to ${where} and was refused, so nothing was saved. ` +
                `What it would have saved: ${await savedText($, tool, input, at)}. If it is worth keeping, save it yourself${viaMain(asksDan).told}.`,
        )
      return { deny: run ? runAgentRefusal(targets.files, targets.unknown, targets.asked) : agentRefusal({ ...targets, asked: asksDan }) }
    }
    // Nor does a subagent remove lasting memory, move it away or empty it (#3402): refused, never asked about.
    if (gone.length) return { deny: agentRemovalRefusal(gone) }
    const key = saveKey(tool, input, at.cwd, at.home)
    fromAgent.set(key, (fromAgent.get(key) ?? 0) + 1)
    try {
      return await next(e)
    } finally {
      const left = (fromAgent.get(key) ?? 1) - 1
      if (left > 0) fromAgent.set(key, left)
      else fromAgent.delete(key)
    }
  }

  await noteEditTried($, tool, input)

  // Dan's own words made it permanent: saved without asking, through every other mod's checks, and
  // Claude says what it saved. And a save Dan answered For good, sent again: what became of it is
  // said here, the one place its result can be read.
  let key: string | undefined
  let files: string[] = []
  let handsOnly: AskBeforeSavingApproval['run']
  if (madePermanent((await $.state.get(promptRef)).value)) {
    const at = await whereOf($)
    // His words cover no lesson entry (lessons review of #3320, L450): one added or changed is
    // covered by his answer in the lesson picker or by nothing, so it is left for the tool.check
    // hook to refuse, as it is under a For good. It went on unread here, SHORT line and all.
    // Nor do they cover an entry taken out or moved, or a heading changed, that they do not name
    // (#3343 route 2): they are held to the same facts as the For good question, and what they
    // leave unnamed is left for the tool.check hook to ask about, held to those facts.
    const edit = await lessonEdit($, tool, input, at)
    const entry = edit.touched.length > 0 || !coversFacts(edit.facts, (await $.state.get(promptRef)).value)
    // Nor a Bash call whose looks ran out of time (#3478, the fifth fix round), read from its words
    // alone or not at all: nothing is taken as covered on such a reading, and the tool.check hook
    // judges it again in its own time.
    const read = entry ? undefined : await judged($, tool, input, at, dueFor($, tool), t => t.files.length > 0 && !shellLessons(tool, t, at.home))
    const sure = read === undefined || 'held' in read || read.late ? undefined : read
    // Nor a shell command that writes or may write the lessons file (#3343): left for the
    // tool.check hook to refuse the same way, with the Edit route named.
    // Nor a save nobody is asked about (#4336): there is no question for his words to skip, so the
    // call goes on as any other and nothing is said of it below.
    files = sure === undefined || shellLessons(tool, sure.targets, at.home) || !sure.targets.asked ? [] : sure.targets.files
    // Nor a command that removes lasting memory, moves it away or empties it (#3402): his words made a rule
    // permanent, and said nothing of a file going, so it is left for the tool.check hook to ask about.
    if (files.length && sure?.removes.length) files = []
    if (files.length) approved.add((key = saveKey(tool, input, at.cwd, at.home)))
    // A command that only hands those files to a script (#3811) goes through as it did, and is said
    // below as a run: nothing read says it saved anything.
    if (files.length && sure !== undefined && isRun(tool, sure.targets)) handsOnly = { unknown: sure.targets.unknown }
  }
  let r: Awaited<ReturnType<typeof next>>
  let used: AskBeforeSavingApproval | undefined
  let covered: AskBeforeSavingIndexCover | undefined
  let beneathWhy: string | undefined
  try {
    r = await next(e)
  } finally {
    // Taken by the tool.check hook when the call reached it; dropped here when a guard refused first.
    if (key !== undefined) approved.delete(key)
    used = taken.get(id)
    taken.delete(id)
    covered = coverTaken.get(id)
    coverTaken.delete(id)
    beneathWhy = refusedBeneath.get(id)
    refusedBeneath.delete(id)
  }
  // A shell call sent on an answer and handed back errored with no deny: a command that ran and
  // failed, or a refusal at the permission check after this mod's check passed it, which Claude Code
  // reports the same way. It is read as a refusal, the command never having run, only on a guard's
  // word: this mod's check heard the check beneath refuse, or a guard kept its blocked card for the
  // call. On anything less it is a command that ran (#3811).
  const stopped = tool === 'Bash' && r.isError && r.deny === undefined && (used !== undefined || covered !== undefined) ? (beneathWhy ?? (await blockedBy($, id))) : undefined
  // A save sent on an approval, For good or Dan's Add to LESSONS.md in the durable lesson picker
  // (#867). The approval is spent only once the write lands (#1691, L30): one that did not (an Edit
  // whose text was not found or whose file was not read yet, a guard or settings hook beneath
  // refusing it) gives it back for the rest of its time, so the call sent again is not asked about,
  // and records why, so its lapse never calls it unused; Dan, who answered believing it saved, is
  // told it was not. A shell command that ran and failed may have written part of what it does, so
  // its approval is spent: running it again would write that part twice. One a guard stopped at the
  // permission check never ran (`stopped`), so its approval is given back as any refused call's is.
  // A removal Dan answered Delete, Move or Empty, sent again (#3402): said in its own words. The command
  // that ran is spent, landed or not, as a shell save's is; one refused beneath before it ran gives
  // the approval back for the rest of its time, and Dan, who answered, is told it did not go.
  if (used?.removes?.length) {
    const words = removalWords(used.removes)
    const where = removedNames(used.removes)
    if (r.deny === undefined && !r.isError) return { ...r, context: [...(r.context ?? []), `${words.done} ${where}, as Dan answered ${pressed(used)}.`] }
    const why = String(r.deny ?? r.text ?? 'the tool reported an error')
    const refused = r.deny !== undefined || stopped !== undefined
    // Refused before it ran, nothing went. One that ran and failed may have taken some of its files
    // before it failed, so that is what Dan is told, never that nothing went (L11).
    $.ui.toast(refused ? `${where} ${words.was}: ${why}` : `The command to ${words.verb} ${where} ran and failed, so some of it may have gone: ${why}`, { timeoutMs: 10_000 })
    if (!refused) return r
    const back: AskBeforeSavingApproval = { ...used, refused: why }
    if (!stands(back.until, await $.clock.now())) {
      $.ui.toast(lapsedFor(back), { timeoutMs: 10_000 })
      return r
    }
    await update($, approvalsRef, a => [...(a ?? []), back])
    return r
  }
  if (used !== undefined) {
    const where = used.files.join(', ')
    const lesson = used.lesson !== undefined
    // A run Dan answered Run it for (#3811) is said as a run in every word, and covers no index
    // line: the mod read nothing of what the script wrote, so nothing here says a file was saved.
    const ran = used.run !== undefined ? runNamed(used.files, used.run.unknown) : undefined
    if (r.deny === undefined && !r.isError) {
      if (ran !== undefined) return { ...r, context: [...(r.context ?? []), `Ran ${ran}, as Dan answered ${pressed(used)}. What it did to ${where} was not read.`] }
      const saved = `${lesson ? 'Added' : 'Saved'} to ${where}, ${approvedBy(used)}.`
      const cover = lesson ? undefined : await coverFor($, used)
      return { ...r, context: [...(r.context ?? []), cover ? `${saved} ${cover}` : saved] }
    }
    const why = String(r.deny ?? r.text ?? 'the tool reported an error')
    const not = ran !== undefined ? NOT_RUN : lesson ? 'Not added' : 'Not saved'
    const failed = tool === 'Bash' && r.deny === undefined && stopped === undefined
    $.ui.toast(used.run !== undefined ? `${theRun(used.files, used.run)} ${failed ? 'ran and failed' : 'did not run'}: ${why}` : `${not} to ${where}: ${why}`, { timeoutMs: 10_000 })
    if (failed) return r
    const back: AskBeforeSavingApproval = { ...used, refused: why }
    if (!stands(back.until, await $.clock.now())) {
      $.ui.toast(lapsedFor(back), { timeoutMs: 10_000 })
      return r
    }
    await update($, approvalsRef, a => [...(a ?? []), back])
    // A refusal carries no context: Claude reads the refusal itself.
    if (r.deny !== undefined) return r
    const then = ran !== undefined ? 'it runs' : 'it is saved'
    const again = lesson
      ? 'correct the call and send it again, and it is added'
      : stopped !== undefined
        ? `send the same call again once what refused it is settled, and ${then}`
        : `send the same call again once what failed is put right, and ${then}`
    return { ...r, context: [...(r.context ?? []), `${ran !== undefined ? not : `${not} to ${where}`}. ${approvalOf(used, 'dan')} still stands until it lapses: ${again} without asking him.`] }
  }
  // The index line a saved memory file's For good covered (#1794), spent once it lands. One that did
  // not land gives its cover back for the rest of the approval's time, as the approval itself is
  // given back, but a shell command that ran and failed may have appended part of it, so it is spent.
  if (covered !== undefined) {
    const index = display(covered.index, (await whereOf($)).home)
    if (r.deny === undefined && !r.isError)
      return { ...r, context: [...(r.context ?? []), `Added the line linking ${covered.name} to ${index}, under Dan's For good on saving ${covered.files.join(', ')}.`] }
    if ((tool === 'Bash' && r.deny === undefined && stopped === undefined) || !stands(covered.until, await $.clock.now())) return r
    const back = covered
    await update($, coversRef, a => [...(a ?? []), back])
    return r
  }
  // A save Dan answered For good, sent again, refused before the tool.check hook could take its
  // approval (#764): by another guard's tool.call hook (a deny), or by a settings hook, which since
  // #875 decides before tool.check (an errored result). Dan is told now that it did not go through,
  // and the approval, which still stands for a later send, records why, so its lapse never calls it
  // unused. A call that reached tool.check took its approval, so one still standing was not reached,
  // or was reached and does not cover the call: one that adds or changes a lesson entry (#3320), or
  // takes out, moves or renames what the question Dan answered did not name (#3343 route 2). Either
  // way he answered and nothing was saved, and the refusal he is shown says which.
  const refusedWhy = r.deny ?? (r.isError ? (r.text ?? 'the call was refused') : undefined)
  if (refusedWhy !== undefined && ((await $.state.get(approvalsRef)).value ?? []).length) {
    const at = await whereOf($)
    const k = saveKey(tool, input, at.cwd, at.home)
    // Typed through a cast: the assignment is inside a callback, which narrowing cannot see (lessons review of #806).
    let hit = undefined as AskBeforeSavingApproval | undefined
    // Reset at the top of the callback, as takeApproval does, in case update runs it again.
    await update($, approvalsRef, a => {
      hit = undefined
      return (a ?? []).map(x => (savesThis(x, k) ? (hit = { ...x, refused: refusedWhy }) : x))
    })
    if (hit) {
      // Typed again: the assignment above is inside a callback, which narrowing cannot see.
      const stood = hit as AskBeforeSavingApproval
      $.ui.toast(
        stood.removes?.length
          ? `${removedNames(stood.removes)} ${removalWords(stood.removes).was}: ${refusedWhy}`
          : stood.run !== undefined
            ? `${theRun(stood.files, stood.run)} did not run: ${refusedWhy}`
            : `Not saved to ${stood.files.join(', ')}: ${refusedWhy}`,
        { timeoutMs: 10_000 },
      )
      return r
    }
    // And a lesson Dan approved in the durable lesson picker, added by a call another guard refused
    // before the tool.check hook could take its approval (#867): said the same way.
    const added = await lessonAdded($, tool, input, at)
    if (added === undefined) return r
    const now = await $.clock.now()
    let fit = undefined as AskBeforeSavingApproval | undefined
    await update($, approvalsRef, a => {
      fit = undefined
      return (a ?? []).map(x => (!fit && stands(x.until, now) && addsThis(x, added) ? (fit = { ...x, refused: refusedWhy }) : x))
    })
    if (fit) $.ui.toast(`Not added to ${fit.files.join(', ')}: ${refusedWhy}`, { timeoutMs: 10_000 })
    return r
  }
  if (!files.length || r.deny !== undefined || r.isError) return r
  if (handsOnly !== undefined)
    return { ...r, context: [...(r.context ?? []), `Ran ${runNamed(files, handsOnly.unknown)} without asking, because Dan's message made it a standing rule. What it did to ${files.join(', ')} was not read. Now say in one line what you ran.`] }
  return { ...r, context: [...(r.context ?? []), `Saved to ${files.join(', ')} without asking, because Dan's message made it a standing rule. Now say in one line what you saved and where.`] }
}

// Refused at tool.check (#875), which the engine raises inside tool.call once every mod's tool.call
// hook and the settings PreToolUse hooks have passed the call on, so Claude is told to ask only
// about a write every guard lets through. It was classic.PreToolUse, which never ran: Claude Code's
// built-in security default sends every classic event past the user tier this mod loads in, for a
// Team or Enterprise organization (a headless debug run, 2026-10-06), and the built-in's own
// tool.check hook runs this tier first and keeps a refusal.
const saveCheck: Hook<'tool.check'> = async ($, e, next) => {
  const tool = e.tool
  if (!TOOLS.has(tool)) return next(e)
  // A query ($.tool.check) carries no call id and runs nothing: no question waits on a save that is
  // only being looked at, and the real call is judged when it is made.
  if (e.tool_use_id === undefined) return next(e)
  const raw: Record<string, unknown> = { ...((e.input ?? {}) as Record<string, unknown>), tool, tool_use_id: e.tool_use_id }
  const input = toolArgs(raw)
  const at = await whereOf($)
  const key = saveKey(tool, input, at.cwd, at.home)
  if (approved.delete(key) || fromAgent.has(key)) return next(e)
  // A call let through on an answer goes on beneath, and a refusal there is kept for the tool.call
  // hook, which cannot tell it from a command that ran and failed (#3811).
  const onAnswer = async () => {
    const beneath = await next(e)
    if (beneath.decision === 'deny') refusedBeneath.set(String(raw.tool_use_id ?? ''), String(beneath.reason ?? 'the permission check refused it'))
    return beneath
  }
  // Every look this hook makes for a Bash call shares one time (#3478, the fifth fix round): past
  // it the call is judged from its words alone, and one nothing can be said of is refused.
  const due = dueFor($, tool)
  const read = await judged($, tool, input, at, due)
  if ('held' in read) return { decision: 'deny', reason: read.held }
  const { targets, removes } = read
  const { files } = targets
  // A command that removes lasting memory, moves it away or empties it (#3402) is judged by itself, under the
  // removal's own question and approval: nothing below, which is all about a save, is reached.
  // The one exception is a command that also writes the lessons file by shell (a move that lands on
  // it among them): that was refused outright before #3402, with no question waiting (#3343), and it
  // still is, below, so no Delete, Move or Empty can approve what no For good could.
  if (removes.length && !shellLessons(tool, targets, at.home)) {
    const id = String(raw.tool_use_id ?? '')
    const mine = await takeRemoval($, key, removes, files)
    if (mine.live) {
      taken.set(id, mine.live)
      return onAnswer()
    }
    // The settings hooks beneath decide first, as for a save (#707).
    const beneath = await next(e)
    if (beneath.decision === 'deny') return beneath
    // One question cannot cover a removal and a save that is not where its move lands, nor files
    // taken away in more than one way (deleted, moved, emptied): refused whole, and no question waits.
    const others = splitBy(removes, files)
    if (others !== undefined) return { decision: 'deny', reason: splitRefusal(removes, others, targets.asked) }
    const night = await removalWhileAsleep($, removes, String(input.command ?? ''))
    if (night !== null) return { decision: 'deny', reason: night }
    const q: AskBeforeSavingQuestion = { id: id || `save-${++saves}`, tool: tool as AskBeforeSavingQuestion['tool'], input, files, key, removes }
    await update($, pendingRef, p => [...(p ?? []).filter(x => x.key !== key), q])
    const ask = removalInstruction(q.id, removes)
    return { decision: 'deny', reason: mine.lapsed ? `${lapsedNote(mine.lapsed)} ${ask}` : ask }
  }
  // The question before a save is switched off (#4336): only a save that names a lessons file, or
  // a command where the reader cannot name every file it writes, is refused below, and any other
  // goes on to the checks beneath. Nothing below is reached for it.
  if (!targets.asked) return next(e)
  // What the call does to the entries of the lessons file. One that adds or changes an entry is
  // covered by Dan's answer in the lesson picker or by nothing (independent review of #3320): a For
  // good is neither taken for it here nor asked for below.
  const edit = await lessonEdit($, tool, input, at)
  // A shell command that writes or may write the lessons file (#3343): what it does to an entry
  // cannot be read, so no approval of any kind is taken for it and no question is asked below.
  const byShell = shellLessons(tool, targets, at.home)
  // A save Dan answered For good, sent again: on to the settings hooks and the permission check
  // beneath (the auto mode classifier among them), never asked about again.
  // Nor is one taken whose question did not name what the call takes out of that file, moves or
  // renames, as the file stands now (#3343 route 2): `short` is what that question lacks.
  // A command that only hands lasting memory to a script (#3811) is a run, asked about and answered
  // as one: no answer to a save's question lets it through, and its answer lets no save through.
  const run = isRun(tool, targets)
  const { live, lapsed, short } = edit.touched.length || byShell ? { live: undefined, lapsed: undefined, short: undefined } : await takeApproval($, key, edit.facts, run)
  if (live) {
    taken.set(String(raw.tool_use_id ?? ''), live)
    return onAnswer()
  }
  // A lesson Dan answered Add to LESSONS.md for in the durable lesson picker (#867), added by a call
  // that only adds it to the lessons file: on beneath like a For good save, never asked about again.
  const added = edit.added
  const lesson = added === undefined ? { live: undefined, lapsed: undefined } : await takeLesson($, added)
  if (lesson.live) {
    taken.set(String(raw.tool_use_id ?? ''), lesson.live)
    return onAnswer()
  }
  // The one index line a saved memory file's For good covers (#1794): on beneath the same way.
  const byCover = await takeCover($, tool, input, at, targets, due)
  const cover = byCover && !('unread' in byCover) ? byCover : undefined
  if (cover) {
    coverTaken.set(String(raw.tool_use_id ?? ''), cover)
    return onAnswer()
  }
  // The settings hooks beneath (the payload write gate among them) decide first, so Dan is never
  // asked about a save one of them refuses (#707). next(e) here runs those hooks, never the write.
  const decided = await next(e)
  if (decided.decision === 'deny') return decided

  const hidesTarget = await sentToEditFirst($, tool, targets, at.home)
  const waitingHere = hidesTarget ? ((await $.state.get(pendingRef)).value ?? []).find(x => x.key === key) : undefined
  if (waitingHere?.declined !== undefined) return { decision: 'deny', reason: answeredBefore(waitingHere.declined, files) }
  const editTried = waitingHere?.editTried === true
  if (hidesTarget && !editTried) {
    const untried: AskBeforeSavingQuestion = { id: String(raw.tool_use_id ?? '') || `save-${++saves}`, tool: tool as AskBeforeSavingQuestion['tool'], input, files, key, editTried: false }
    await update($, pendingRef, p => [...(p ?? []).filter(x => x.key !== key), untried])
    const first = editFirstInstruction(files, targets.guessed, targets.handed, targets.unknown)
    return { decision: 'deny', reason: lapsed ? `${lapsedNote({ ...lapsed, editFirst: true })} ${first}` : first }
  }

  // Dan is asleep (#841): he is not asked tonight. The save goes to his morning report instead,
  // and nothing waits on an answer.
  // What the write takes out of the lessons file, moves or renames is said first in the note (#3343
  // route 2): the text an Edit adds says nothing of what it removes.
  const does = factsSaid(edit.facts)
  const saved = await savedText($, tool, input, at)
  const asleep = await whileAsleep($, targets, does ? `This ${tool} ${does}.${saved ? ` ${saved}` : ''}` : saved, run)
  if (asleep !== null) return { decision: 'deny', reason: asleep }

  // An entry of the lessons file added or changed with no answer in the lesson picker covering it:
  // refused in words that send Claude there, and no question waits, so no For good can be given.
  if (edit.touched.length) {
    const only = pickerOnly(display(lessonsFile(at.home), at.home), tool, edit.touched, edit.misplaced)
    return { decision: 'deny', reason: lesson.lapsed ? `${lapsedNote(lesson.lapsed)} ${only}` : only }
  }
  // A shell command that writes or may write the lessons file (#3343): refused the same way, with
  // the Edit route named, where the write is read. No question waits, so no For good can be given.
  if (byShell) return { decision: 'deny', reason: shellLessonsRefusal(targets, at.home) }
  // A write to a lessons file that could not be read (#3343 route 2): what it takes out cannot be
  // told, so no question can be held to it. Refused, and no question waits.
  if (edit.facts.unread !== undefined) return { decision: 'deny', reason: cannotHold(display(lessonsFile(at.home), at.home), tool, edit.facts.unread) }
  // Nor can a question name a heading Dan could not read as it is written: refused the same way,
  // saying which, before any question waits on a name no question may hold.
  const unshown = unshownName(edit.facts)
  if (unshown !== undefined) return { decision: 'deny', reason: cannotName(display(lessonsFile(at.home), at.home), unshown) }

  const id = String(raw.tool_use_id ?? '') || `save-${++saves}`
  const q: AskBeforeSavingQuestion = { id, tool: tool as AskBeforeSavingQuestion['tool'], input, files, key, ...(run ? { run: { unknown: targets.unknown } } : {}), ...(editTried ? { editTried } : {}) }
  if (run) runAsked.add(id)
  // One waiting question per save: the same save refused again replaces the one before.
  await update($, pendingRef, p => [...(p ?? []).filter(x => x.key !== key), q])
  // What the write takes out of the lessons file, moves or renames (#3343 route 2): the question
  // must name each, and is refused where it is asked until it does, so the instruction says which.
  // A run is told to ask the run's own question (#3811).
  const asked = run ? runInstruction(id, files, targets.unknown) : askInstruction(id, files, targets.guessed, targets.handed, factsAsk(tool, edit.facts), targets.unknown)
  // A shell command to an index a cover stands for, not read as a plain append (#2181): said first.
  const unread = byCover && 'unread' in byCover ? byCover.unread : []
  const ask = unread.length ? `${notAnAppendNote(unread.map(c => ({ name: c.name, files: c.files })), files[0] ?? '')} ${asked}` : asked
  // A For good that stands for this call and does not cover it: said first, so the question asked
  // again is not read as his answer gone missing.
  const held = short?.length ? `${notCovered(display(lessonsFile(at.home), at.home), short)} ${ask}` : ask
  const late = lapsed ?? lesson.lapsed
  return { decision: 'deny', reason: late ? `${lapsedNote(late)} ${held}` : held }
}

export const register: Register = on => {
  // The noun (#1483): whether a call carries a live, unspent approval Dan gave for exactly what it
  // writes, For good by what it saves (savesThis) or in the durable lesson picker by the lesson it
  // adds (addsThis), matched as the tool.check hook below matches a call sent again. It only looks:
  // the approval is taken there, as the call passes, so it is spent once whoever asked. No build asks
  // it before letting the one Edit of ~/.claude/LESSONS.md through. The engine refuses handing
  // `built` to a helper, so everything is read here with its own calls.
  on('engine.create', async ($, e, next) => {
    const built = await next(e)
    const askBeforeSaving: AskBeforeSaving = {
      isApproved: async ({ tool, input }) => {
        const home = (await built.env.get('HOME')) ?? ''
        const at: Where = { home, cwd: await built.session.cwd() }
        const key = saveKey(tool, input, at.cwd, at.home)
        const edit = await lessonEditBy(tool, input, at, file =>
          currentText({ exists: p => built.fs.exists(p), stat: (p, o) => built.fs.stat(p, o), read: p => built.fs.read(p) }, file),
        )
        const now = await built.clock.now()
        const approvals = (await built.state.get(approvalsRef)).value ?? []
        // A For good covers no call that adds or changes a lesson entry (independent review of #3320).
        // A Bash call is answered by its For good alone: what the command writes is not read here,
        // so one that writes the lessons file, which tool.check refuses whatever stands for it
        // (#3343), can be answered true. Nobody asks about a Bash call today (no build asks for the
        // one Edit of the lessons file), and the types say so for whoever does.
        // Nor one that takes an entry out, moves one or changes a heading under a question that did
        // not name it (#3343 route 2).
        // Nor is an approval of a removal (#3402) an approval of a save: it answers false here.
        // Nor is a Run it for a run that only hands lasting memory to a script (#3811).
        return { isApproved: approvals.some(x => stands(x.until, now) && !forCommand(x) && ((edit.touched.length === 0 && savesThis(x, key) && coversFacts(edit.facts, x.asked)) || addsThis(x, edit.added))) }
      },
    }
    return { ...built, askBeforeSaving }
  })

  // Dan's latest message of his own, typed or from his phone as mod-kit's one reader says (#1135),
  // read for the words that already make a rule permanent. A peer session's or a plugin's message,
  // a handoff's opening prompt included, never counts.
  on('prompt.submit', async ($, e, next) => {
    if (await dansWords($, e.origin)) {
      // Noting his words never holds up his message (L73): a note that cannot be made is said, and
      // words in it that make a rule permanent then do not skip the question.
      try {
        await $.state.set(promptRef, e.text)
      } catch (err) {
        $.ui.log(`Ask before saving could not note your message (${message(err)}), so words in it that make a rule permanent will not skip the question.`)
      }
    }
    return next(e)
  })

  // A hook that failed before it could judge a call is run once more from its catch, and the call is
  // held only when that fails too (#2026). On 2026-11-01 a subagent's read only python run was
  // refused as a possible save because Claude Code's hooks worker missed a heartbeat under load, and
  // the same call passed when sent again: a stall passes, so the second look usually judges the call
  // as it would have been judged, a call writing no lasting memory going on and a save held or asked
  // about as ever. It is the same judgement, through the same readers (mod-kit's for what a command
  // writes), never a second one. The engine runs a catch in a fresh copy of the module when the worker
  // was lost, and its own time there is short (a second, its $ calls not counted); the judgement's own
  // time is a few string scans, everything slow in it a $ call. A second failure holds the call,
  // whatever the first was, so a save is never let through unjudged, and a refusal that fails to
  // build holds it with the fixed words built here, so the catch never throws (neverThrows, #2039).
  const heldCall = { deny: cannotCheck(undefined) }
  const heldCheck = { decision: 'deny' as const, reason: cannotCheck(undefined) }
  // A catch's rerun starts only while half its 1,000 ms grace is left (rerunInGrace, built on
  // withinGrace, #2039): one cut at the grace lets the call run unjudged, so with less left the call
  // is held, in the engine's own words for a hook out of time.

  // A hook that failed after passing the call on had it judged beneath, by the tool.check hook and
  // every guard there, and maybe run: its result is replayed, never refused as a save it may already
  // be (`next` there runs nothing again). One that failed before is judged once more (#2026). The
  // replay runs OUTSIDE neverThrows: the call already ran beneath, so a refusal saying it did not run
  // would be untrue and could make Claude run it twice, and the tool's own failure reaches Claude
  // instead. Every catch before next stays inside neverThrows (#2039).
  on('tool.call', { tool: TOOL_NAMES }, saveCall).catch(($, e, next) => cutCall('Ask before saving', e, next, { work: () => rerunInGrace(next.budget, () => saveCall($, e, next), reason => ({ deny: reason })), held: () => ({ deny: cannotCheck(next.error) }), last: heldCall }))

  // At tool.check `next` only reads the verdict beneath and runs nothing, so a failed check is judged
  // once more whether or not it had read it (#2026).
  on('tool.check', saveCheck).catch(($, e, next) => cutCheck('Ask before saving', next, { work: () => rerunInGrace(next.budget, () => saveCheck($, e, next), reason => ({ decision: 'deny' as const, reason })), held: () => ({ decision: 'deny' as const, reason: cannotCheck(next.error) }), last: heldCheck }))

  // Claude asks in Claude Code's own dialog (#777). A question tied to a waiting save is checked and
  // given the mod's own answers, and Dan's answer is read from the dialog's result.
  on('tool.call', { tool: 'AskUserQuestion' }, async ($, e, next) => {
    const ask = e as unknown as AskInput & Record<string, unknown>
    // The durable lesson check's picker (#867): Dan's answer may approve the lesson's write. The mod
    // sets the picker's answers, so the label read back is one of its own, and an approval comes
    // only from the answer the dialog hands back: never from a call carrying its own, a rule the
    // question Dan reads does not state, his own typed words, or a dialog that closed while he was away.
    const lessonAsked = async () => {
      // A subagent never writes lasting memory (#777), so its picker approves nothing.
      if (e.agentId !== undefined) return next(e)
      const { home } = await whereOf($)
      const file = display(lessonsFile(home), home)
      const questions = Array.isArray(ask.questions) ? ask.questions : []
      const rule = typeof ask.metadata?.rule === 'string' ? ruleText(ask.metadata.rule) : ''
      if (rule.length < MIN_RULE)
        return { deny: `Put the whole rule, word for word as it will be added to ${file}, in metadata "rule" (at least ${MIN_RULE} characters), and state it in the question.` }
      // His answer covers the rule because he read it (#3295), so one holding what he cannot see, or
      // what a surface may draw as less than its text, is refused before he is asked, as it was sent:
      // the comparisons below fold white space, which would read a tab or a no break space as a space.
      const hidden = shownFault(String(ask.metadata?.rule))
      if (hidden !== undefined) return { deny: `Metadata "rule" would not reach Dan as written: ${hidden}. He approves only text he can read, so reword the rule without it, in the metadata and in the question alike, and ask again.` }
      if (questions.length !== 1 || typeof questions[0]?.question !== 'string')
        return { deny: `Ask one question about this lesson, stating the rule word for word as metadata "rule" carries it.` }
      const question = questions[0].question as string
      if (!ruleText(question).includes(rule)) return { deny: `The question must state the rule word for word as metadata "rule" carries it, so Dan approves the text that is added to ${file}.` }
      // The lesson's check line (#3245), when the picker carries one: his answer covers it only as a
      // line he read whole, so it must read as a check line and stand on a line of its own in the
      // question. One that does neither stops the picker rather than being dropped, or the entry's
      // check line would be asked about a second time with nothing saying why.
      // It is refused here, before Dan is asked anything, when it holds what he could not see or
      // read whole (security review of #3245), and the refusal says which, so the line can be reworded.
      const given = (ask.metadata as Record<string, unknown> | undefined)?.[LESSON_CHECK_KEY]
      const read = given === undefined ? undefined : readCheckLine(given)
      const check = read !== undefined && 'line' in read ? read.line : undefined
      if (read !== undefined && 'fault' in read)
        return {
          deny: `Metadata "${LESSON_CHECK_KEY}" reads as no check line: ${read.fault}. Put the lesson's one check line there, word for word as it will be added to ${file}, on one line of plain ASCII, at most ${MAX_CHECK} characters: "CHECK: <path> (full)", "CHECK: <path> (partial)" or "NO CHECK: <why no check can hold it>". Leave "${LESSON_CHECK_KEY}" out to ask about the rule alone.`,
        }
      if (check !== undefined && !question.split('\n').some(l => unindented(l) === check))
        return { deny: `The question must state the check line word for word on a line of its own, as metadata "${LESSON_CHECK_KEY}" carries it, so Dan approves the line that is added to ${file}.` }
      // The entry's SHORT line (#3320): the one line the index carries into every session, which the
      // picker once never showed, so an entry went through under his answer with a SHORT line that
      // said something else. It is carried and shown as the check line is, and judged by the one
      // function every shown text is (readShortLine). Each fault stops the picker and says why,
      // before he is asked anything: a line in no shape or one he could not read as written; a rule
      // too long for the index line that brings no SHORT line, whose entry would need one nobody
      // was shown; a line the question does not state on a line of its own; and any other line
      // starting SHORT: in the question, which he would read as the entry's and the entry could not carry.
      const givenShort = (ask.metadata as Record<string, unknown> | undefined)?.[LESSON_SHORT_KEY]
      const readShort = givenShort === undefined ? undefined : readShortLine(givenShort)
      const short = readShort !== undefined && 'line' in readShort ? readShort.line : undefined
      const shortShape = `"SHORT: <the rule in one line>", its text at most ${MAX_SHORT_TEXT} bytes (a character outside ASCII counts two to four), on one line he can read as written`
      if (readShort !== undefined && 'fault' in readShort)
        return {
          deny: `Metadata "${LESSON_SHORT_KEY}" reads as no SHORT line: ${readShort.fault}. Put the entry's SHORT line there, word for word as it will be added to ${file}: ${shortShape}. Leave "${LESSON_SHORT_KEY}" out only when the rule itself is at most ${MAX_SHORT_TEXT} bytes, so the lessons index can hold it as it is.`,
        }
      // Counted as the index cap counts a line, in bytes (independent review of #3320): a rule of
      // accented text within the cap in characters was asked with no SHORT line, and its entry was
      // then refused by the send.
      if (short === undefined && indexLength(rule) > MAX_SHORT_TEXT)
        return {
          deny: `The rule is ${indexLength(rule)} bytes, the unit the lessons index counts a line in (a character outside ASCII is two to four), and the index holds one line a lesson, at most ${MAX_SHORT_TEXT} after its number, so this entry needs a SHORT line, and that line is what every session loads. Dan approves it only by reading it: put it in metadata "${LESSON_SHORT_KEY}" as ${shortShape}, and state it word for word on a line of its own in the question.`,
        }
      // Every line that reads as a SHORT line once drawn, in bold, in a list or in a quote too
      // (readsAsShort): he would read each as the entry's, and the entry carries the one.
      const shortLines = question.split('\n').map(unindented).filter(readsAsShort)
      if (short !== undefined && !shortLines.includes(short))
        return { deny: `The question must state the SHORT line word for word on a line of its own, as metadata "${LESSON_SHORT_KEY}" carries it, so Dan approves the line that is added to ${file} and loaded into every session.` }
      if (shortLines.some(l => l !== short))
        return {
          deny:
            short !== undefined
              ? `The question holds another line starting "SHORT:" beside the one metadata "${LESSON_SHORT_KEY}" carries, and the entry takes one SHORT line, the one Dan approves. State that one line and no other.`
              : `The question holds a line starting "SHORT:", and metadata "${LESSON_SHORT_KEY}" carries none, so Dan would read a SHORT line his answer does not cover. Put the line in metadata "${LESSON_SHORT_KEY}" too, as ${shortShape}, or take it out of the question when the rule needs none.`,
        }
      // The whole question is what he reads (#3295): one holding what he cannot see, or longer than
      // the dialog shows, where the rule or the check line could stand past the cut, is not asked.
      // Every text of the call is judged as the dialog will get it, the mod's own header and answers
      // in place (security review of #3295: the fields beside the question went to it unjudged).
      const shown = { ...e, questions: [{ ...questions[0], header: LESSON_HEADER, options: lessonOptions(file), multiSelect: false }] } as typeof e
      const unread = askFault(shown as unknown as Record<string, unknown>, [file])
      if (unread !== undefined) return { deny: `${unread.what} would not reach Dan as written: ${unread.fault}. He approves only text he can read whole, so reword it and ask again.` }
      if (ask.answers !== undefined && (typeof ask.answers !== 'object' || ask.answers === null || Object.keys(ask.answers).length > 0))
        return { deny: 'Ask Dan without answers already filled in: only his choice in the dialog decides this lesson.' }

      const approve = async (standing?: string): Promise<string> => {
        const byHim = standing === undefined
        const made: AskBeforeSavingApproval = { id: `lesson-${++saves}`, key: `lesson:${rule}`, files: [file], until: (await $.clock.now()) + APPROVAL_MS, lesson: rule, ...(byHim ? {} : { standing }), ...(check !== undefined ? { check } : {}), ...(short !== undefined ? { short } : {}) }
        await update($, approvalsRef, a => [...(a ?? []), made])
        lapseAfter($, APPROVAL_MS, made)
        const exactly = byHim ? 'exactly as he read it' : 'exactly as you sent it'
        const checked = check !== undefined ? ` its check line ${exactly}, "${check}", on a line of its own just before the SHORT line (last, when the entry has none),` : ''
        const shortened =
          short !== undefined
            ? ` and its SHORT line ${exactly}, "${short}", as the entry's last line, which with its "- L<number>. " is at most ${MAX_SHORT} bytes`
            : ` and no SHORT line, since ${byHim ? 'he was shown none' : 'you sent none'}: the rule itself is the lesson's line in the index, which renders what is in bold, so set the whole rule in bold and nothing else, "- **L<number>. <the rule>**" with the bold closed after the rule's last word and before the provenance, which with its "- L<number>. " is at most ${MAX_SHORT} bytes`
        return (
          `Add it now with one Edit to ${file}: old_string one or more whole lines of the file found once (a section heading, say), ` +
          `new_string that text, a newline and the entry, or the entry, a newline and that text. Put it at an entry boundary, never inside another entry: straight after another entry's last line or under a section heading, ` +
          `with another entry's first line, a section heading or the end of the file as the next line that is not blank. The entry is "- **L<number>." then the rule word for word as ${byHim ? 'he approved it' : 'you sent it'} (line wrapping is fine), ` +
          `then nothing but its provenance, (repo#N, YYYY-MM-DD),${checked}${shortened}, with no blank line inside it. That is saved without asking him${byHim ? ' again' : ''}. Any other Edit or Write that adds or changes a lesson entry in that file, by a SHORT line ${byHim ? 'he did not read' : 'this picker did not carry'} or one word of a rule, ` +
          `is refused, and he is not asked For good about it: an entry is approved only in this picker. If it is not added within ${MINUTES} minutes, this lapses.`
        )
      }
      const settled = await standingAnswer({ home: async () => home, exists: path => $.fs.exists(path), read: path => $.fs.read(path) }, 'lessons')
      if (settled !== undefined) {
        const told = await approve(settled.on)
        $.ui.log(`Decided for you under your standing answer: this lesson is approved for ${file}. ${rule} Say so to have it left out.`)
        return { deny: `Not asked, and not refused: Dan's standing answer of ${settled.on} approves this lesson. ${told} Then list the rule under "Decided for you" in your reply, so he can have it taken out.` }
      }

      const r = await next(shown)
      if (r.deny !== undefined || r.isError) return r
      const out = (r.result ?? {}) as AskResult
      const asked = typeof out.questions?.[0]?.question === 'string' ? (out.questions[0].question as string) : question
      const chosen = out.answers?.[asked] ?? out.answers?.[question]
      const say = (text: string) => ({ ...r, context: [...(r.context ?? []), text] })
      if (out.afkTimeoutMs !== undefined) return say(`Dan did not answer: the dialog closed by itself while he was away, so the lesson is not approved. Ask him again when he is back.`)
      if (chosen === LESSON_PROJECT) return say(`Dan answered ${LESSON_PROJECT}: do not add it to ${file}. Save it to this project's memory instead${(await asksEverywhere($)) ? '; that save is asked about as usual' : ''}.`)
      if (chosen === LESSON_SKIP) return say(`Dan answered ${LESSON_SKIP}: nothing is saved.`)
      if (typeof chosen === 'string' && chosen.trim() && chosen !== LESSON_ADD)
        return say(await typedSaid($, chosen, { still: 'the lesson is not approved', again: 'ask him the same question again, with the same metadata and the rule as it then stands' }))
      if (chosen !== LESSON_ADD) return say(`Dan did not choose ${LESSON_ADD}, and gave no answer, so the lesson is not approved. Ask him again, or leave it.`)
      return say(`Dan answered ${LESSON_ADD}. ${await approve()}`)
    }
    if (ask.metadata?.source === LESSON_SOURCE) {
      try {
        return await lessonAsked()
      } catch (err) {
        return { deny: `Ask before saving could not read Dan's answer about the lesson (${message(err)}), so nothing is approved. Ask him again.` }
      }
    }
    const id = saveIdOf(ask.metadata?.source)
    // A question about no save is Claude Code's alone, its failures included (lessons review of #783:
    // a catch over the whole hook reported them as a save whose answer could not be read). One asked
    // before the save it is about (#3293) is refused before Dan reads it: his answer could approve
    // nothing, and he would be asked it again. Judged by the question alone, so it needs no read
    // of the disk.
    if (id === undefined) return e.agentId === undefined && asksBeforeTheSave(ask, await asksEverywhere($)) ? { deny: askedBeforeSave } : next(e)
    // The removal's question (#3402): Claude's sentence names what goes and says why, and the mod
    // adds what it measures as Dan is asked, where a move puts the file or whether git can bring a
    // deleted or emptied one back, with its own header and answers. What goes is read again here,
    // so the question says what is true now, and the approval holds exactly that. Keep as is and a
    // typed answer approve nothing, and neither does any answer of a save's question.
    const removalAnswered = async (q: AskBeforeSavingQuestion) => {
      const at = await whereOf($)
      // Read in the one time a hook gives its looks, as when the call was sent (#3478, the fifth
      // fix round): a disk that still does not answer leaves the question the words alone give,
      // which says so, and his answer then holds exactly that.
      const read = await judged($, q.tool, q.input, at, dueFor($, q.tool))
      if ('held' in read) return { deny: `Ask before saving could not read what this removal takes now (${NO_ANSWER.message}), so nothing is approved. Ask him again.` }
      const { targets, removes } = read
      const waitsNoMore = () => update($, pendingRef, p => (p ?? []).filter(x => x.id !== id))
      if (!removes.length) {
        await waitsNoMore()
        return { deny: `Nothing waits under ${id} any more: ${removedNames(q.removes ?? [])} is no longer there to remove. Do not ask Dan about it.` }
      }
      // The refusals the call passed when it was first sent, applied again to what it does now
      // (lessons review of #3430). The command's words are the same, and what they do is read from
      // the disk: a file its other half takes away can have arrived since, or the patch it applies
      // come to name lasting memory. Asked here, Dan's Delete ran a deletion and a move together,
      // "Deletes" said of both; or he answered and the call was refused whole all the same. So such
      // a command is refused before he reads it, as one first sent now is, and nothing waits.
      if (shellLessons(q.tool, targets, at.home)) {
        await waitsNoMore()
        return { deny: lessonsAtAnswer(id, shellLessonsRefusal(targets, at.home)) }
      }
      const others = splitBy(removes, targets.files)
      if (others !== undefined) {
        await waitsNoMore()
        return { deny: splitAtAnswer(id, removes, others, targets.asked) }
      }
      const words = removalWords(removes)
      const where = removedNames(removes)
      const questions = Array.isArray(ask.questions) ? ask.questions : []
      const example = `"${words.lead} ${removes[0]?.file}: <why>?"`
      if (questions.length !== 1 || typeof questions[0]?.question !== 'string') return { deny: `Ask one question about this removal, naming ${where} and saying why in one plain sentence, such as ${example}.` }
      const question = (questions[0].question as string).trim()
      const missing = removes.map(r => r.file).filter(f => !question.includes(f))
      if (missing.length) return { deny: `The question must name what would go (${missing.join(', ')}) and say why in one plain sentence, such as ${example}.` }
      const full = `${question} ${removalSaid(removes)}`
      const shown = { ...e, questions: [{ ...questions[0], question: full, header: REMOVAL_HEADER, options: removalOptions(removes), multiSelect: false }] } as typeof e
      // The mod's own text in the question, set aside before it is judged: what goes, where a move
      // puts it, what a folder holds, and the place a file is sent to where another may land on its
      // name (#3505), which ends in the file's own name and so in whatever that name holds.
      const unread = askFault(shown as unknown as Record<string, unknown>, removes.flatMap(r => [r.file, ...(r.to !== undefined ? [r.to] : []), ...(r.sharedAt !== undefined ? [r.sharedAt] : []), ...(r.holds ?? [])]))
      if (unread !== undefined) return { deny: `${unread.what} would not reach Dan as written: ${unread.fault}. He decides on the words he can read whole, so reword it and ask again, with the same metadata. If it is too long, remove fewer files in one command.` }
      if (ask.answers !== undefined && (typeof ask.answers !== 'object' || ask.answers === null || Object.keys(ask.answers).length > 0))
        return { deny: 'Ask Dan without answers already filled in: only his choice in the dialog decides this removal.' }

      const r = await next(shown)
      if (r.deny !== undefined || r.isError) return r
      const out = (r.result ?? {}) as AskResult
      const asked = typeof out.questions?.[0]?.question === 'string' ? (out.questions[0].question as string) : full
      const chosen = out.answers?.[asked] ?? out.answers?.[full]
      const say = (text: string) => ({ ...r, context: [...(r.context ?? []), text] })
      if (out.afkTimeoutMs !== undefined) return say(`Dan did not answer: the dialog closed by itself while he was away, so ${words.nothing}. Ask him again about ${words.doing} ${where} when he is back.`)
      if (typeof chosen !== 'string' || !chosen.trim()) return say(`Dan gave no answer about ${words.doing} ${where}, so ${words.nothing}. Ask him again, or leave it.`)
      if (chosen !== KEEP_IT && chosen !== words.label) return say(await typedSaid($, chosen, { still: `${where} ${words.was}`, again: 'ask him the same question again, with the same metadata' }))
      await update($, pendingRef, p => (p ?? []).filter(x => x.id !== id))
      if (chosen === KEEP_IT) return say(`Dan answered ${KEEP_IT} to ${words.doing} ${where}: ${words.nothing}. Do not ${words.verb} it.`)
      const key: string = q.key ?? saveKey(q.tool, q.input, at.cwd, at.home)
      // The lasting memory the approved call may write is what a move of its own landed on both when
      // it was first sent and as Dan was asked: never more than it was before the answer read it again.
      const made: AskBeforeSavingApproval = { id: q.id, key, files: q.files.filter(f => targets.files.includes(f)), until: (await $.clock.now()) + APPROVAL_MS, asked: full, removes }
      await update($, approvalsRef, a => [...(a ?? []).filter(x => x.key !== key), made])
      lapseAfter($, APPROVAL_MS, made)
      return say(
        `Dan answered ${words.label} to ${words.doing} ${where}. Send the same ${q.tool} call again now, unchanged, and it runs without asking him again: ` +
          `${callShown(q.tool, q.input)}. If it is not sent within ${MINUTES} minutes, or what he was told of the file changes first, this lapses and he is asked again.`,
      )
    }
    // The run's question (#3811): a command that only hands lasting memory to a script or a program.
    // Claude's sentence names the file and says what the command does and why; the mod adds what it
    // measured, with its own header and two answers, and reads Dan's answer from the dialog alone.
    // Run it lets that one command through once. Do not run it, a typed answer, an answer of a
    // save's question and no answer at all approve nothing.
    const runAnswered = async (q: AskBeforeSavingQuestion, run: NonNullable<AskBeforeSavingQuestion['run']>) => {
      const named = runNamed(q.files, run.unknown)
      const questions = Array.isArray(ask.questions) ? ask.questions : []
      const example = `"Run <what the command does> on ${q.files[0]}: <why>?"`
      if (questions.length !== 1 || typeof questions[0]?.question !== 'string')
        return { deny: `Ask one question about this run, naming ${q.files.join(', ')} and saying in one plain sentence what the command does and why, such as ${example}.` }
      const question = (questions[0].question as string).trim()
      const missing = q.files.filter(f => !question.includes(f))
      if (missing.length) return { deny: `The question must name the file the command hands over (${missing.join(', ')}) and say in one plain sentence what the command does and why, such as ${example}.` }
      const full = `${question} ${runSaid(q.files, run.unknown)}`
      const shown = { ...e, questions: [{ ...questions[0], question: full, header: RUN_HEADER, options: runOptions(), multiSelect: false }] } as typeof e
      // The mod's own names in the question are set aside before it is judged: the files, and the
      // programs they are handed to.
      const unread = askFault(shown as unknown as Record<string, unknown>, [...q.files, ...run.unknown.map(u => u.program)])
      if (unread !== undefined) return { deny: `${unread.what} would not reach Dan as written: ${unread.fault}. He decides on the words he can read whole, so reword it and ask again, with the same metadata.` }
      if (ask.answers !== undefined && (typeof ask.answers !== 'object' || ask.answers === null || Object.keys(ask.answers).length > 0))
        return { deny: 'Ask Dan without answers already filled in: only his choice in the dialog decides this run.' }

      const r = await next(shown)
      if (r.deny !== undefined || r.isError) return r
      const out = (r.result ?? {}) as AskResult
      const asked = typeof out.questions?.[0]?.question === 'string' ? (out.questions[0].question as string) : full
      const chosen = out.answers?.[asked] ?? out.answers?.[full]
      const say = (text: string) => ({ ...r, context: [...(r.context ?? []), text] })
      if (out.afkTimeoutMs !== undefined) return say(`Dan did not answer: the dialog closed by itself while he was away, so nothing ran. Ask him again about running ${named} when he is back.`)
      if (typeof chosen !== 'string' || !chosen.trim()) return say(`Dan gave no answer about running ${named}, so nothing ran. Ask him again, or leave it.`)
      if (chosen !== RUN_IT && chosen !== DO_NOT_RUN) return say(await typedSaid($, chosen, { still: `${named} did not run`, again: 'ask him the same question again, with the same metadata' }))
      await update($, pendingRef, p => (p ?? []).filter(x => x.id !== id))
      if (chosen === DO_NOT_RUN) return say(`Dan answered ${DO_NOT_RUN} to running ${named}: nothing ran. Do not run it.`)
      const key: string = q.key ?? (await whereOf($).then(w => saveKey(q.tool, q.input, w.cwd, w.home)))
      const made: AskBeforeSavingApproval = { id: q.id, key, files: q.files, until: (await $.clock.now()) + APPROVAL_MS, asked: full, run }
      await update($, approvalsRef, a => [...(a ?? []).filter(x => x.key !== key), made])
      lapseAfter($, APPROVAL_MS, made)
      return say(
        `Dan answered ${RUN_IT} to running ${named}. Send the same ${q.tool} call again now, unchanged, and it runs once without asking him again: ` +
          `${callShown(q.tool, q.input)}. If it is not sent within ${MINUTES} minutes, this lapses and he is asked again.`,
      )
    }
    const answered = async () => {
      if (e.agentId !== undefined) return { deny: 'Only the main session asks Dan about saving to lasting memory. Put the rule and the file in your final report instead.' }
      const q = ((await $.state.get(pendingRef)).value ?? []).find(x => x.id === id)
      if (!q || q.declined !== undefined) return { deny: runAsked.has(id) ? runGone(id) : noSaveWaiting(id) }
      // A removal's question (#3402) is its own, in every word Dan reads and every answer he can give.
      // One that cannot be read is refused as a save's is, below, in the removal's words: nothing
      // was to be saved, so "Not saved" would say the wrong thing was kept.
      if (q.removes?.length) {
        try {
          return await removalAnswered(q)
        } catch (err) {
          return { deny: removalUnread(q.removes, message(err)) }
        }
      }
      // A run's question (#3811) is its own too: its header, its two answers and every word said of it.
      if (q.run !== undefined) {
        try {
          return await runAnswered(q, q.run)
        } catch (err) {
          return { deny: `${NOT_RUN}: Ask before saving could not read Dan's answer (${message(err)}). Ask him again.` }
        }
      }
      if (q.editTried === false) return { deny: notTriedByEdit(id, q.files) }
      const where = q.files.join(', ')
      const questions = Array.isArray(ask.questions) ? ask.questions : []
      if (questions.length !== 1 || typeof questions[0]?.question !== 'string')
        return { deny: `Ask one question about this save, naming ${where} and stating the rule in one plain sentence.` }
      const question = questions[0].question as string
      const missing = q.files.filter(f => !question.includes(f))
      if (missing.length) return { deny: `The question must name the file the rule would go to (${missing.join(', ')}) and state the rule in one plain sentence, such as "Save to ${q.files[0]} for good: <the rule>?".` }
      // A write that takes an entry out of the lessons file, moves one to another section or
      // changes a heading (#3343 route 2; Dan, 2026-11-20: "For good, held to facts"): he decides
      // on the entries and headings themselves, so a question that does not name each is refused
      // before he is asked, as the lesson picker refuses one that does not state the rule. Read
      // from the file as it stands now; the call is held to the same once more as it is sent.
      const at = await whereOf($)
      const { facts } = await lessonEdit($, q.tool, q.input, at)
      const lessons = display(lessonsFile(at.home), at.home)
      if (facts.unread !== undefined) return { deny: cannotHold(lessons, q.tool, facts.unread) }
      const unshown = unshownName(facts)
      if (unshown !== undefined) return { deny: cannotName(lessons, unshown) }
      const lacks = unnamed(facts, question)
      if (lacks.length) return { deny: heldToFacts(lessons, q.tool, facts, lacks) }
      // He decides on the words he reads (#3295), and Just this session puts them in the system
      // prompt, so a question holding what he cannot see, or longer than the dialog shows, is not
      // asked. A file's own name is the mod's to show, in the answers too, so one that holds such a
      // character is set aside first, or its save could never be asked about at all (L665).
      const shown = { ...e, questions: [{ ...questions[0], header: HEADER, options: dialogOptions(q.files), multiSelect: false }] } as typeof e
      const unread = askFault(shown as unknown as Record<string, unknown>, q.files)
      if (unread !== undefined) return { deny: `${unread.what} would not reach Dan as written: ${unread.fault}. He decides on the words he can read whole, so reword it and ask again, with the same metadata.` }
      // An answer only Dan's dialog may give: one the call already carries is refused, never read.
      if (ask.answers !== undefined && (typeof ask.answers !== 'object' || ask.answers === null || Object.keys(ask.answers).length > 0))
        return { deny: 'Ask Dan without answers already filled in: only his choice in the dialog decides this save.' }

      const r = await next(shown)
      if (r.deny !== undefined || r.isError) return r
      const out = (r.result ?? {}) as AskResult
      const asked = typeof out.questions?.[0]?.question === 'string' ? (out.questions[0].question as string) : question
      const chosen = out.answers?.[asked] ?? out.answers?.[question]
      const say = (text: string) => ({ ...r, context: [...(r.context ?? []), text] })
      // The dialog resolved itself while Dan was away: no answer of his, so the save waits to be asked again.
      if (out.afkTimeoutMs !== undefined) return say(`Dan did not answer: the dialog closed by itself while he was away, so nothing was saved. Ask him again about saving to ${where} when he is back.`)
      if (typeof chosen !== 'string' || !chosen.trim()) return say(`Dan gave no answer about saving to ${where}, so nothing was saved. Ask him again, or leave it.`)

      // A typed answer is no answer of his to this save (#1145): the save stays waiting on the same
      // question, which Claude is told to ask again.
      if (chosen !== NOT_AT_ALL && chosen !== THIS_SESSION && chosen !== FOR_GOOD)
        return say(await typedSaid($, chosen, { still: `nothing was saved to ${where}`, again: 'ask him the same question again, with the same metadata' }))

      const declined = q.editTried === undefined ? undefined : chosen === NOT_AT_ALL ? NOT_AT_ALL : chosen === THIS_SESSION ? THIS_SESSION : undefined
      await update($, pendingRef, p => (declined === undefined ? (p ?? []).filter(x => x.id !== id) : (p ?? []).map(x => (x.id === id ? { ...x, declined } : x))))
      if (chosen === NOT_AT_ALL) return say(`Dan answered Not at all to saving this to ${where}: nothing was saved. Do not save it.`)
      if (chosen === THIS_SESSION) {
        const rule = ruleOf(question, q.files)
        await update($, rulesRef, x => [...(x ?? []), rule])
        $.ui.invalidate('prompt.section')
        return say(`Dan answered Just this session to saving this to ${where}: nothing was written. It is in your system prompt as a rule for this session only.`)
      }
      // For good (#738): approved by what it saves (the key taken where the save was refused, so the
      // file named), for a while, and Claude told, in this result, to send the call again, given whole
      // since a compaction may take the call out of its context.
      const now = await $.clock.now()
      // Typed, or `??` gives the then q.key's own type, possibly undefined, to infer from.
      const key: string = q.key ?? (await whereOf($).then(w => saveKey(q.tool, q.input, w.cwd, w.home)))
      // The question he answered is kept with the approval (#3343 route 2): the call sent again is
      // held to what that question named, as the lessons file stands then. His later answer about
      // the same save replaces an earlier one that did not cover it, which would otherwise lapse
      // as though he had answered and nothing was saved.
      const made: AskBeforeSavingApproval = { id: q.id, key, files: q.files, until: now + APPROVAL_MS, asked: question, ...(q.editTried !== undefined ? { editFirst: true as const } : {}) }
      await update($, approvalsRef, a => [...(a ?? []).filter(x => x.key !== key), made])
      lapseAfter($, APPROVAL_MS, made)
      return say(
        `Dan answered For good to saving this to ${where}. Send the same ${q.tool} call again now, unchanged, and it is saved without asking him again: ` +
          `${callShown(q.tool, q.input)}. If it is not sent within ${MINUTES} minutes, this lapses.`,
      )
    }
    try {
      return await answered()
    } catch (err) {
      return { deny: `Not saved: Ask before saving could not read Dan's answer (${message(err)}). Ask him again.` }
    }
  }).catch(($, e, next) => cutCall('Ask before saving', e, next))

  // A reload drops the module's timers, never its approvals: each one waiting is timed again.
  on('session.start', async ($, e, next) => {
    const r = await next(e)
    const waiting = (await $.state.get(approvalsRef)).value ?? []
    if (waiting.length) {
      const now = await $.clock.now()
      for (const x of waiting) lapseAfter($, lapseWait(x.until, now), x)
    }
    return r
  })

  // The rules Dan gave for this session only ride the system prompt's memory section, which is
  // assembled afresh for every request, so a compaction of the conversation keeps them. The same
  // section says where a lesson entry is approved. Only where the question is asked about every
  // place (`everywhere`, #4336) does it also tell a session to send a save before asking (#3293).
  on('prompt.section', { name: 'memory' }, async ($, e, next) => {
    const r = await next(e)
    const note = memoryNote(await asksEverywhere($))
    const base = r.text ? `${r.text}\n\n${note}` : note
    const rules = (await $.state.get(rulesRef)).value ?? []
    if (!rules.length) return { text: base }
    const section = ['# Rules for this session only', 'Dan gave these for this session only. Follow them until the session ends, and never save them to memory.', ...rules.map(x => `- ${x.replace(/\n/g, '\n  ')}`)].join('\n')
    return { text: `${base}\n\n${section}` }
  })

  // Dropped at session end, a /clear included: nothing of this session's answers outlives it.
  on('session.end', async ($, e, next) => {
    const unused = (await $.state.get(approvalsRef)).value ?? []
    await $.state.set(rulesRef, [])
    await $.state.set(pendingRef, [])
    await $.state.set(promptRef, null)
    await $.state.set(approvalsRef, [])
    await $.state.set(coversRef, [])
    $.ui.invalidate('prompt.section')
    // Dan answered For good believing it saved; one Claude never sent again is said, not dropped quietly.
    // One Claude sent that another guard refused was used, and says why it was not saved (#764, L11).
    for (const x of unused)
      $.ui.toast(
        forCommand(x)
          ? x.refused !== undefined
            ? `${approvalOf(x, 'you')} for ${approvedFor(x)} ended with the session: Claude sent the command, but it was refused before it ran (${x.refused}), so ${nothingDone(x)}.`
            : `${approvalOf(x, 'you')} for ${approvedFor(x)} was never used before the session ended, so it no longer lets that command through.`
          : x.refused !== undefined
          ? `${approvalOf(x, 'you')} for saving to ${x.files.join(', ')} ended with the session: Claude sent the save, but it was refused before it was saved (${x.refused}), so nothing was saved.`
          : `${approvalOf(x, 'you')} for saving to ${x.files.join(', ')} was never used before the session ended, so it no longer lets that save through.`,
        { timeoutMs: 10_000 },
      )
    return next(e)
  })
}
