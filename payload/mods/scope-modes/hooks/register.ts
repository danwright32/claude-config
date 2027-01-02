import { heardOf, interviewRunning } from './mod-kit/needsdan.ts'
import type { EngineInterface, Register } from 'claude-code'
import { cutCall, cutRefusal, cutWhy, neverThrows, withinGrace, type Cut } from './mod-kit/hold.ts'
import { callCutRefusal, cutStops, promptCutRefusal, stopCutRefusal, stopCutWentAhead, type CutStopStore, type StopRun, type TurnEndHeld } from './cutstops.ts'
import type { ModKitGh, ModKitWrites } from '../.claude-plugin/types/mod-kit/index.d.ts'
import { checkRunPagesOf, ghApiOf, judgeAdminMerge, prEndpoint, RUN_PAGES } from './adminmerge.ts'
import { commitFolders, commitsRead, mayBeOwnWork, mergedAtOf, mergesRun, newestOf, NO_WORK, type OwnWork, parsed, writtenOut } from './ownwork.ts'
import { deploysDirOf, judgeDeployStop, oneMergeACall, prOfPinned, stopDeny, type DeployStore } from './deploynight.ts'
import { callKey, readsOnly, refusalNote, whatOf } from './refusals.ts'
import { toolArgs } from './mod-kit/toolargs.ts'
import { COPIED, STATE_FIELDS, answeredSaid, answersReader, questionKey, sessionSaid, unreadSaid, type AnswersReader, type Asked as AnswerAsk, type DansAnswer } from './answered.ts'
import { HANDED_UNFINISHED, REPORT_WAIT_MINUTES, SPLIT_BY_REPOSITORY, leftToOthersSaid, mainFolderOf, notOfferedTold, rowTaker, rowsUnreadSaid, rowsUnreadTold, unreadRowsKey, type RowIo, type Seat as NightSeat, type UnreadNight } from './nightrows.ts'
import { unreadMorningPicker } from './unread.ts'
import type {
  ScopeModes,
  ScopeModesCleanup,
  ScopeModesHeld,
  ScopeModesLeftAsIs,
  ScopeModesLeftBranch,
  ScopeModesNightMerge,
  ScopeModesNightTree,
  ScopeModesOpened,
  ScopeModesPlace,
  ScopeModesPushedInto,
  ScopeModesScope,
  ScopeModesTarget,
} from '../types/index.d.ts'
import { awayAllows, heldCard, heldRefusal, heldTool, isTestBuild, needsTheMac, typedTarget, type TestBuildFs } from './away.ts'
import { EDITORS, ghRepoWritten, ghWords, lessonsEdit, noBuildRefusal, type Cmd } from './nobuild.ts'
import {
  addAnswer,
  closedSentence,
  isListed,
  judgeNight,
  judgeNightChange,
  listedRepos,
  HOLD_MERGES,
  markerText,
  MAY_DEPLOY,
  MERGE_NO_DEPLOY,
  readMarker,
  repoQuestion,
  type Marker,
  needsOf,
  dirsOf,
  type Place,
  pinnedMergesOf,
  type PinnedMerge,
  nightAsksOf,
  type GhSession,
  type NightAsk,
  nightRepos,
  policyOf,
  QUESTION_MS,
  readRepoLists,
  refusalOf,
  REPO_LIST_FILE,
  repoListPath,
  scriptsOf,
  type ClosedRepo,
  type NightRepos,
  type Scripts,
} from './mergedeploy.ts'
import { NEVER_ASKED, awakeMarkRefusal, modeCheckFailed, namesSleepState, overnightDeny, overnightRefusal, primaryFrom, readableWay, repoFromRemotes, type GithubOf, type Look } from './overnight.ts'
import { SEND_AGAIN_RULE } from './sendagain.ts'
import { branchFolder, checkoutApart, checkoutFolder, gitEnvNamed, gitRead, namesPush, type GitRead } from './gitplace.ts'
import { branchMergedBy, spareBranchBy } from './branchmerged.ts'
import { connectorCallKept, connectorDeploy, connectorDeployDeny, expandCommands } from './nightbans.ts'
import { callClosed, callOpened, confirmationNote, confirmations, DECLINED, declinedLine, declineFor, resetConfirmations, tell, type DeclineFor } from './confirmations.ts'
import { asksReader, connectorChange, databaseCard, databaseDeny, heldMark, markOf, namesClient, otherCase, readAnswer, readerArgv, readerFailed, readerPayload, READER_MS, unreadChange, type DatabaseRefusal } from './nightdatabase.ts'
import { nightSaid } from './nightsaid.ts'
import { apiFailureOf, judgeNightAsks, rerunsDirOf, uncheckedAsk, type AskRefusal, type NightApi } from './nightruns.ts'
import { commandOf, runsCommand } from './commandtools.ts'
import { wakeCheck, workedOn } from './wakecheck.ts'
import { lastSource, powerChange, powerOf, sleepRefusal, type Power } from './power.ts'
import {
  answerKey,
  answerPicked,
  type Advice,
  askOptions,
  askText,
  BEDTIME_HEADER,
  decisionComment,
  settledComment,
  GO_TO_SLEEP,
  goalAnswer,
  goalOptions,
  goalIssues,
  goalQuestion,
  goalUnreadQuestion,
  groupQuestions,
  heldGuardsSaid,
  type HeldIssueState,
  lineBeyond,
  lineKind,
  orderQuestions,
  priorityRank,
  questionsIn,
  RECOMMENDED,
  refusedWhy,
  sectionQuestion,
  type Settled,
  settledSaid,
  SKIP_QUESTION,
  unansweredText,
  type IssueQuestion,
  type OpenQuestion,
} from './bedtime.ts'
import {
  LIMITS, SLEEP_START, blockTold, endEvery, overdueClaim, parkedWith, parkedWithUnsaved, stuckWhy, decideFailure, decideStop, driverPath, freshDriver, heldClaim, overnightRules, progressOf, readDriver, releaseTold, resumeDue, resumeWords, sendItselfAsk, startFailBecause, startPrompt, unstartedSaid,
  type ClaimReading, type DriverReading, type DriverRecord, type Note, type Release, type Unstarted, type UnsavedPark,
  seesProgress,
} from './driver.ts'
import { busyNow, noteStartedMonitor } from './busy.ts'
import { overnightData } from './overnightdata.ts'
import { errorText, missingOf, skewNews } from './mod-kit/skew.ts'
import { HOLD_MAX_MS, whileHeld } from './mod-kit/held.ts'
import { type AskedIo, type AskedOptions, recordedAsk } from './mod-kit/asked.ts'
import { asSettled, openQuestionsIn, withItemChecked, withQuestion } from './mod-kit/openquestions.ts'
import { guardQuestion } from './mod-kit/designquestions.ts'
import { askAnyAccount, type GhAccountsAsked } from './mod-kit/ghaccounts.ts'
import { answeredLook, failedLook, nextWaitMs, pollLib, takeLook, type Poll } from './mod-kit/ghpoll.ts'
import { type Parked, parkedIn } from './mod-kit/parked.ts'
import { transcriptPlaces } from './mod-kit/projects.ts'
import { inputTexts } from './mod-kit/inputs.ts'
import { morningId } from './mod-kit/morningpicker.ts'
import { MORNING_TOOL, type KeptMorning } from './morningbatch.ts'
import {
  githubSettles,
  heldSettled,
  morningKeptFor,
  MORNING_PICKER_DESCRIPTION,
  MORNING_PICKER_SCHEMA,
  morningPickerTool,
  askedAlone,
  morningAsked,
  morningEnded,
  morningRecorded,
  morningWaits,
  noteMorningCount,
  numberAsked,
  numbersGiven,
  questionNumbered,
  addMorningQuestions,
  answeredAlone,
  setMorningRows,
  type MorningIo,
  notMatched,
  holdsNumbered,
  numberedIn,
  questionsOf,
  withoutAnswered,
  type Numbered,
  type Answered,
  type Recorded,
  FILED_ALREADY,
} from './morningwire.ts'
import { patchedPaths } from './mod-kit/patch.ts'
import { answerMidTurn, drivenStop, midTurn, midTurnToast, resetMidTurn, startNight, takeNotes, turnEnded } from './midturn.ts'
import { awakeFileOf, bootOf, bootSessionOf, endSaid, endedNameOf, etDate, etWhen, goalOf, interruptedSaid, isDaytimeEt, macReading, needsFileOf, nightOf, nightReportOf, notesOf, readingFor, readSleep, sleepDir, sleepInterrupted, untilOf, type Boot, type SessionReading, type SleepReading, type SleepRecord } from './sleep.ts'
import {
  asksOwn,
  awakeAsk,
  keyFile,
  LESSONS_KEY,
  MORNING_UNANSWERED,
  morningPrompt,
  needsIn,
  othersSaid,
  proposalsIn,
  REPORT_UNREAD_TOAST,
  reportUnreadNote,
  reportUnreadUnknown,
  repoKey,
  SKIPPED_AT_BEDTIME,
  UNATTRIBUTED,
  unskipped,
  withoutQuiet,
  type FiledProposal,
  type NotFiled,
  type NightNeeds,
  type GuardedQuestion,
  type NightQuestion,
  type ProposedIssue,
} from './wake.ts'
import { claimEntry, closeMatchIn, filedEntry, issueLinkIn, judgeProposal, proposalPath, unfiledEntry, type ProposalState } from './proposals.ts'
import { answeredIn, unmatchedIn, distinctQuestions, judgeNamed, linkNumber, linksIn as questionLinks, namedItems, settledKey, type ItemState, type Named } from './settled.ts'
import { ENDED_SAID, MORNING_HEADING, morningStep, pickerAnswered, reviewsIn, stalePending, withDone, withPending, type MorningReview } from './morning.ts'
import { changeLeft, notedSaid, notePicked, picksSaid, placePicked, type PickedIo, type PlaceIo } from './closedecision.ts'
import {
  BRANCH_ANSWERS,
  CLEANUP_ANSWERS,
  MAX_REASON,
  PR_ANSWERS,
  branchHere,
  branchQuestion,
  chosen,
  cleanupAsked,
  cleanupQuestion,
  cleanupRefused,
  coversSaid,
  githubBranch,
  isUnread,
  notAnswered,
  notWhole,
  optionsFor,
  prQuestion,
  readBranchState,
  readCleanupState,
  reasonOf,
  recommendFault,
  shortQuestion,
  type Run,
  type Unread,
} from './branchasked.ts'
import { alreadyPut, ASLEEP_DELIVERY, bannedRows, branchOfReading, comesOffOnceRun, deliveryOf, heldAsleep, heldDatabaseOf, heldUntilWake, isRefused, namesItsFolder, oneCommandAlone, outweighs, ranToItsEnd, type HeldBranch, type HeldDatabase, type HeldDelivery, type HeldMerge, type PutMorning } from './nightheld.ts'
import { reportBase, reportTitle } from './reportname.ts'
import { awakeMark, giveBack, hereMarkDenied, hereMarkUnchecked, hereNote, herePrompt, hereRows, hereUndelivered, leaveNight, notPutHere, ownMarkFinding, placeMark, sleepWhileHere, unexplainedToast, type PutHere, type QueueLeft } from './wakehere.ts'
import { scopesAskedOffIn, triggersIn, type Trigger } from './triggers.ts'
import { acknowledge, ackOff, ackOffSaid, ackOn, ackOnSaid, MODE_DEF } from './modes.ts'
import { isNewer, placeFile, placeSaid, placeText, readPlace, type PlaceHow, type PlaceOutcome } from './place.ts'
import { PAGE_TOOL } from './mod-kit/deliver.ts'
import {
  branchChoiceFor,
  branchesPushedInto,
  branchesTouched,
  choiceFor,
  CLEANUP_TOOL,
  closingComments,
  filesSaid,
  filesWritten,
  inHandSaid,
  isLeftClosed,
  issueRefs,
  LEAVE_BRANCH_TOOL,
  leftByChoice,
  liveRuns,
  mergeRunOf,
  mergeRunsIn,
  NEW_WORK,
  neverMergeSaid,
  neverMergeWhy,
  newBranchOf,
  newWork,
  outstanding,
  pgrepWords,
  porcelainFiles,
  prLinks,
  prRefs,
  quoteOf,
  refSaid,
  runningCommands,
  settledByBranchChoice,
  settledByDan,
  stashTaken,
  STATUS_ARGS,
  whatIsLeft,
  whoseFiles,
  WITH_RECOMMENDATION,
  WRITTEN_PART,
  type DeployState,
  type IssueRead,
  type MergeRun,
  type NeverMerge,
  type PrComment,
  type PrRef,
  type Reading,
} from './winddown.ts'

// Scope modes (#616) and away and home (#621), one mod because they share one state: the status
// bar holds ONE list of modes for the band's amber line (no build or winding down, and away, can be
// on at once), and both are switched by Dan's own words read off the same prompt and both judge the
// same Bash calls. Settled with Dan on 2026-10-04 (docs/mods-design.md): the mode leads the amber
// line in the band in bold; coming home is a boxed card in the band; a message from the phone while
// home gets one line at the end of Claude's reply.
//
// Every mode lives in $.state, which a new session starts without: a new session is at home with no
// scope mode, and session.end (exit or /clear) turns them all off, so nothing carries over. Sleep mode
// (#840) is the one exception: it is the whole Mac's, kept in one record on disk (hooks/sleep.ts),
// read afresh at every decision and never held in $.state.

const MOD = 'scope-modes'
const MIN = 60_000
const RUN_MS = 20_000
const NO_FOLDER = '/dev/null'
const STATE_MS = 8_000
// The report at the end of a night reads GitHub for each repo worked (each gh call bounded at 15 s and all of them at 60 s
// in the script), so it gets longer than an ordinary run.
const REPORT_FINAL_MS = 90_000
const BOOT_MS = 5_000
const PHONE_LINE = "You're on your phone. Reply away to switch every session."
const SCOPE_NAME: Record<ScopeModesScope, string> = { 'NO BUILD': 'No build', 'WINDING DOWN': 'Winding down' }

const scopeRef = { plugin: 'scope-modes', key: 'scope' } as const
const placeRef = { plugin: 'scope-modes', key: 'place' } as const
const heldRef = { plugin: 'scope-modes', key: 'held' } as const
const heldSeqRef = { plugin: 'scope-modes', key: 'heldSeq' } as const
const targetRef = { plugin: 'scope-modes', key: 'target' } as const
const justHomeRef = { plugin: 'scope-modes', key: 'justHome' } as const
const placeSeenRef = { plugin: 'scope-modes', key: 'placeSeen' } as const
const openedRef = { plugin: 'scope-modes', key: 'opened' } as const
const nightTreesRef = { plugin: 'scope-modes', key: 'nightTrees' } as const
const nightMergesRef = { plugin: 'scope-modes', key: 'nightMerges' } as const
const leftOpenRef = { plugin: 'scope-modes', key: 'leftOpen' } as const
const branchesRef = { plugin: 'scope-modes', key: 'branches' } as const
const pushedIntoRef = { plugin: 'scope-modes', key: 'pushedInto' } as const
const leftBranchRef = { plugin: 'scope-modes', key: 'leftBranch' } as const
const cleanupRef = { plugin: 'scope-modes', key: 'cleanup' } as const
const writtenRef = { plugin: 'scope-modes', key: 'written' } as const
const writtenPartsRef = { plugin: 'scope-modes', key: 'writtenParts' } as const
const wakeHeldRef = { plugin: 'scope-modes', key: 'wakeHeld' } as const
const nightSeenRef = { plugin: 'scope-modes', key: 'nightSeen' } as const
const morningPutRef = { plugin: 'scope-modes', key: 'morningPut' } as const
const morningUnansweredRef = { plugin: 'scope-modes', key: 'morningUnanswered' } as const

// Where the last prompt came from, so the turn it started knows whether Dan wrote it on his phone.
let lastOrigin: string | undefined
let ticking = false
let statusNoted = false
// One finish check at a time: the turn end and the minute's tick share whichever is running, except
// that a turn end, which asks GitHub afresh (#1037), never takes a minute's check that may not have.
let checking: Promise<Checked | null> | undefined
let checkingFresh = false
// What the finish check found: what is still to do, the PRs settled by being left as they are on
// Dan's own choice, open (#917) or closed (#1033), and the branches he chose to leave as they are
// (#1074), each said apart from what is outstanding, and the uncommitted files this session did not
// write (#1108), said once it finishes; and the PRs in hand (#2901), unread only because this
// session's own loops used the minute's looks while a merge run of its own is merging each.
type Checked = { left: string[]; kept: ScopeModesLeftAsIs[]; keptBranches: ScopeModesLeftBranch[]; notMine?: string[]; inHand?: string[] }

// An error as words, a member another mod's loaded copy lacks said as the one sentence naming the
// skew and its remedy (#1281, mod-kit's hooks/skew.ts, of which hooks/mod-kit/skew.ts is the copy).
const msg = (err: unknown) => errorText(err, MOD)
// A skew this load of the mod met in the overnight check (#1281): every call is refused while it
// lasts, and the driver reads it at the next Stop. Kept in the module, so a reload, which is what
// can mend it, starts it over.
let skewMet: string | null = null
// What a skew costs the notes winding down reads, said with it once (#1281 lessons review).
const NOTES_LOST = 'Until then scope modes cannot note the branches this session makes or the PRs it opens, so winding down may not finish them.'
// What isTestBuild asks of the Mac (#1269), for a tool call; the noun reads the same in place, since
// the engine refuses handing `built` to a helper. A home that cannot be read is unknown, which
// isTestBuild reads as any folder in /Users.
const testBuildFs = async ($: EngineInterface): Promise<TestBuildFs> => {
  let home: string | undefined
  try {
    home = await $.env.get('HOME')
  } catch {
    home = undefined
  }
  return { home, treeOf: path => $.modkit.workingTree({ path }) }
}

const scopeOf = async ($: EngineInterface) => (await $.state.get(scopeRef)).value ?? null
const placeOf = async ($: EngineInterface): Promise<ScopeModesPlace> => (await $.state.get(placeRef)).value ?? 'home'
const heldOf = async ($: EngineInterface) => (await $.state.get(heldRef)).value ?? []

// ---- Sleep mode (#840): the machine wide record ----

// This boot: its start and its session. A session's process lives inside one boot, so once read
// neither is read again (unlike the record, which is read every time): the session cannot change
// within a boot, and the start, which a clock correction moves by seconds, is only ever judged within
// readSleep's tolerance. A failed read is not kept, and is tried again.
let bootTime: number | undefined
let bootSession: string | undefined
const BOOT_OIDS = ['kern.boottime', 'kern.bootsessionuuid'] as const
type BootOid = (typeof BOOT_OIDS)[number]
const bootUnread = (): BootOid[] => BOOT_OIDS.filter(o => (o === 'kern.boottime' ? bootTime : bootSession) === undefined)
const bootNow = (): Boot => ({ time: bootTime ?? null, session: bootSession ?? null })
// Keeps what `sysctl -n <oid>` answered for this boot; a failed read keeps nothing and says why.
const keepBoot = (oid: BootOid, r: { exitCode: number; stdout: string; stderr: string }): string | undefined => {
  if (oid === 'kern.boottime') {
    const b = r.exitCode === 0 ? bootOf(r.stdout) : null
    if (b !== null) bootTime = b
  } else {
    const s = r.exitCode === 0 ? bootSessionOf(r.stdout) : null
    if (s !== null) bootSession = s
  }
  if ((oid === 'kern.boottime' ? bootTime : bootSession) !== undefined) return undefined
  return r.stderr.trim() || `sysctl answered ${JSON.stringify(r.stdout.trim().slice(0, 80))}`
}
// Whether this session has a person at its prompt, from its start: a -p or detached run never works overnight.
let interactive = false
// The last state the band was given, so the minute's tick redraws it only when sleep began or ended,
// here or for the whole Mac.
type NightBand = 'asleep' | 'awake-here' | 'off'
const nightBand = (r: SessionReading): NightBand => (r.state === 'asleep' || r.state === 'awake-here' ? r.state : 'off')
let shownNight: NightBand | undefined
// The night this session last asked Dan whether he is up (#837), by its generation: once a night. In
// $.state (#1703), which the engine holds for the session across a hot reload: kept in the module, a
// reload asked him again. This module holds the night it asked too, which decides while it holds
// one, so an ask whose record cannot be written (logged) is still made once by this module (push
// review of PR for #1703); a fresh module after a reload reads $.state alone. One that cannot be read
// asks, the way it asked before this was kept.
const askedUpRef = { plugin: 'scope-modes', key: 'askedUp' } as const
let askedUpHere: string | undefined
const askedUpOf = async ($: EngineInterface): Promise<string | null> => {
  if (askedUpHere !== undefined) return askedUpHere
  try {
    return (await $.state.get(askedUpRef)).value ?? null
  } catch (err) {
    $.ui.log(`scope-modes: could not read whether Dan was asked tonight whether he is up: ${msg(err)}`, { to: 'debug' })
    return null
  }
}
const setAskedUp = async ($: EngineInterface, generation: string) => {
  askedUpHere = generation
  try {
    await $.state.set(askedUpRef, generation)
  } catch (err) {
    $.ui.log(`scope-modes: could not record that Dan was asked whether he is up: ${msg(err)}`, { to: 'debug' })
  }
}
// The night this session's own /wake-here wrote its awake mark for, and the night whose unexplained
// mark it has reported (#4498), each by its generation and each kept as the ask above is: in the
// module, which decides while it holds one, and in $.state for a fresh module after a reload. A
// record that cannot be written never stops /wake-here; only a reload then loses it. Null is a
// mark /wake-here set out to write and could not, which is no record of one.
const markedHereRef = { plugin: 'scope-modes', key: 'markedHere' } as const
const markReportedRef = { plugin: 'scope-modes', key: 'markReported' } as const
let markedHere: string | null | undefined
let markReported: string | undefined
const setMarkedHere = async ($: EngineInterface, generation: string | null) => {
  markedHere = generation
  try {
    await $.state.set(markedHereRef, generation)
  } catch (err) {
    $.ui.log(`scope-modes: could not record ${generation === null ? 'that /wake-here did not write' : 'that /wake-here wrote'} this session's awake mark (${msg(err)}), so a reload may read the mark the other way`, { to: 'debug' })
  }
}

const sleepPaths = async ($: EngineInterface) => {
  const home = await $.env.get('HOME')
  if (!home) throw new Error('HOME is not set')
  const dir = sleepDir(home)
  return { home, dir, current: `${dir}/current.json`, ended: `${dir}/ended`, notes: `${dir}/notes`, preparing: `${dir}/preparing` }
}

// This boot, each half read until it answers; `timeWhy` says why the start could not be read.
const thisBoot = async ($: EngineInterface): Promise<{ boot: Boot; timeWhy?: string }> => {
  let timeWhy: string | undefined
  for (const oid of bootUnread()) {
    const why = keepBoot(oid, await run($, ['sysctl', '-n', oid]))
    if (oid === 'kern.boottime') timeWhy = why
  }
  return { boot: bootNow(), ...(timeWhy ? { timeWhy } : {}) }
}

// The one predicate, read live (L83, L175): the record as it stands on disk now, asked of readSleep.
// A failure to read is a reading of its own, never "no record" (L215), and reads as awake.
const macSleepNow = async ($: EngineInterface): Promise<SleepReading> => {
  try {
    const p = await sleepPaths($)
    if (!(await $.fs.exists(p.current))) return { state: 'none' }
    let text: string
    try {
      text = await $.fs.read(p.current)
    } catch (err) {
      // Moved aside between the look and the read (a wake elsewhere) is no record, not a broken one.
      if (!(await $.fs.exists(p.current))) return { state: 'none' }
      return { state: 'unreadable', why: `the sleep record could not be read (${msg(err)})` }
    }
    return readSleep(text, await $.clock.now(), (await thisBoot($)).boot)
  } catch (err) {
    return { state: 'unreadable', why: `the sleep record could not be read (${msg(err)})` }
  }
}
// What this session reads: the Mac's reading, but awake-here once it left the night (#4437). Every
// decision about this session asks this one; what is the Mac's own (the keep awake hold, the
// night's report, ending the night) asks macReading of it.
const sleepNow = async ($: EngineInterface): Promise<SessionReading> => {
  const mac = await macSleepNow($)
  if (mac.state !== 'asleep') return mac
  try {
    return await readingFor(mac, { home: (await sleepPaths($)).home, session: () => $.session.id(), exists: path => $.fs.exists(path) })
  } catch {
    return mac
  }
}
const isAsleep = async ($: EngineInterface) => (await sleepNow($)).state === 'asleep'

// Moves the record aside: the one step that ends a sleep, so of two sessions ending it at once
// exactly one move succeeds and only that one acts (assume it runs twice). `gone` is the other
// having won; anything else is a failure, said, with the record left where it was.
type Moved = { to: string; text: string | null } | { gone: true } | { error: string }
const moveAside = async ($: EngineInterface, label: 'woke' | 'limit'): Promise<Moved> => {
  const p = await sleepPaths($)
  await run($, ['mkdir', '-p', p.ended])
  const to = `${p.ended}/${endedNameOf(await $.clock.now(), label, await $.session.id())}`
  const mv = await run($, ['mv', p.current, to])
  if (mv.exitCode !== 0) return /No such file/i.test(mv.stderr) ? { gone: true } : { error: mv.stderr.trim() || `mv exited ${mv.exitCode}` }
  const text = await $.fs.read(to).catch(() => null)
  return { to, text }
}

// The command appending one note through the one writer (#835), shared by this mod's own notes and
// the noun's (#841), which runs it through its own engine handle, since the engine refuses handing
// that handle to a helper. `record` is the record the note belongs to: current while asleep, or
// the one just moved aside at the end of a night.
const noteArgv = (home: string, record: string, note: Record<string, unknown>) => [
  'python3',
  `${home}/.claude/hooks/lib/sleep-report.py`,
  'note',
  '--record',
  record,
  '--line',
  JSON.stringify(note),
]
const noteFailure = (r: { exitCode: number; stderr: string }) => r.stderr.trim() || `the note could not be written (exit ${r.exitCode})`
// The night's report (#835) and the notes it is built from are written by one script,
// hooks/lib/sleep-report.py, which every other writer reaches through sleep_note in
// hooks/lib/sleep.sh. The mod hands it the record it means (current, or the one just moved aside),
// so a note written after the record has moved still lands in that night's notes.
const report = async ($: EngineInterface, args: string[], timeoutMs = RUN_MS): Promise<string | null> => {
  const p = await sleepPaths($)
  const r = await run($, ['python3', `${p.home}/.claude/hooks/lib/sleep-report.py`, ...args], timeoutMs)
  return r.exitCode === 0 ? null : r.stderr.trim() || `the report script exited ${r.exitCode}`
}

// One line appended to the night's notes, then the report rendered again best effort.
const sleepNote = async ($: EngineInterface, record: string, note: Record<string, unknown>) => {
  const p = await sleepPaths($)
  const r = await run($, noteArgv(p.home, record, note))
  if (r.exitCode !== 0) throw new Error(noteFailure(r))
}

// At the end of a night (wake or its limit): what this session reads of its own usage, then the
// report once more, with done read from GitHub. Each failure is said, never swallowed.
const finishReport = async ($: EngineInterface, record: string, ending: Record<string, unknown>): Promise<string[]> => {
  const problems: string[] = []
  let usage: Record<string, unknown> | undefined
  try {
    const u = await $.session.usage()
    usage = { ...(u.cost ? { costUsd: u.cost.usd } : {}), rateLimits: u.rateLimits.map(r => ({ kind: r.kind, percentUsed: r.percentUsed, ...(r.resetsAt ? { resetsAt: r.resetsAt } : {}) })) }
  } catch (err) {
    problems.push(`this session's usage could not be read (${msg(err)})`)
  }
  try {
    await sleepNote($, record, { ...ending, at: await $.clock.now(), by: await $.session.id(), ...(usage ? { usage } : {}) })
  } catch (err) {
    problems.push(`the note could not be written (${msg(err)})`)
  }
  try {
    const failed = await report($, ['render', '--record', record, '--final'], REPORT_FINAL_MS)
    if (failed) problems.push(`the report could not be finished (${failed})`)
  } catch (err) {
    problems.push(`the report could not be finished (${msg(err)})`)
  }
  return problems
}

// A question for Dan while he is asleep (#841): never asked, noted for his morning. Answers
// null once noted, or why it could not be.
const noteQuestion = async ($: EngineInterface, questions: string[]): Promise<string | null> => {
  try {
    await sleepNote($, (await sleepPaths($)).current, { kind: 'question', at: await $.clock.now(), by: await $.session.id(), cwd: await $.session.cwd(), questions })
    return null
  } catch (err) {
    return msg(err)
  }
}
const ASLEEP_SKIP = 'Leave whatever needs his answer as it is, say in your final message what is waiting on him, and carry on with work that does not need him.'
const askedAsleep = (failed: string | null) =>
  `Not asked: Dan is asleep (sleep mode), so no question reaches him tonight. ${
    failed === null ? 'The question is noted for his morning.' : `It could not be noted for his morning (${failed}), so put the question in your final message.`
  } ${ASLEEP_SKIP}`
// ---- Sleep mode phase 7 (#843): the night's merge and deploy lists (decided in overnight.ts) ----

const readText = async ($: EngineInterface, path: string): Promise<string | null | { error: string }> => {
  try {
    if (!(await $.fs.exists(path))) return null
    return await $.fs.read(path)
  } catch (err) {
    return { error: msg(err) }
  }
}
const readLists = async ($: EngineInterface, path: string) => {
  const t = await readText($, path)
  if (t !== null && typeof t === 'object') return { why: `${REPO_LIST_FILE} could not be read (${t.error})` }
  return readRepoLists(t)
}

type GhRun = { exitCode: number; stdout: string; stderr: string }
const notFoundOnGitHub = (r: { stderr: string }) => /Could not resolve to a Repository/i.test(r.stderr)
const ghSaid = (r: { stderr: string; exitCode: number }) => r.stderr.trim().split('\n')[0] || `gh exited ${r.exitCode}`

const ghAnyAccount = ($: EngineInterface, args: string[], tryNext: (r: GhRun) => boolean = () => true, stdin?: string, timeoutMs = RUN_MS): Promise<{ stdout: string } | { failures: GhRun[]; accounts?: GhAccountsAsked }> =>
  askAnyAccount((argv, env, input) => run($, argv, timeoutMs, env, input), args, tryNext, stdin)

// Whether GitHub knows a repository under any account gh is logged in to.
const resolves = async ($: EngineInterface, repo: string): Promise<string | null> => {
  const r = await ghAnyAccount($, ['repo', 'view', repo, '--json', 'nameWithOwner'])
  if ('stdout' in r) return null
  // Only gh's own not found answer says GitHub does not know it; anything else (no network, a rate
  // limit, a token gh could not use) is a check that could not be made, said as such (L11).
  const other = r.failures.find(f => !notFoundOnGitHub(f))
  if (other) return `${repo} could not be checked with GitHub (${ghSaid(other)})`
  return `GitHub does not know ${repo} under any account gh is logged in to (${ghSaid(r.failures[0] as GhRun)})`
}

// A marker file (the preparing marker, the answers lock), placed whole: written beside itself
// with its owner, time and nonce, then linked into place, so of two at once exactly one is placed
// and a reader never sees half of one. A marker still inside its own `until` time, or one this
// session still holds (its nonce in `live`), is held whatever the registry reads. Past that, one
// whose owner is no open session, or older than `staleMs`, is taken over by moving it aside in one
// rename (only one mover wins) and linking ours, never removed and made again. Each outcome is its own answer, so each is said as itself (L11).
// `here` says the holder is this session itself (#2582): a second /sleep typed while this session's
// own still asked its questions was told another session held it, and offered /wake, which would
// have cleared the night being prepared. Every message built from a held marker reads it from here.
type Claim =
  | { claimed: Marker; tookOver?: Marker }
  | { held: Marker; here: boolean }
  | { unreadable: string }
  | { failed: string }
const readMarkerAt = async ($: EngineInterface, path: string): Promise<Marker | { unreadable: string } | null> => {
  const t = await readText($, path)
  if (t === null) return null
  if (typeof t === 'object') return { unreadable: t.error }
  return readMarker(t)
}
const ownerGone = async ($: EngineInterface, m: Marker, now: number, staleMs: number): Promise<boolean> => {
  // Within its own time a marker is held whatever the registry reads, since a registry that reads a
  // session still at work as closed would otherwise hand its marker to a second holder (#5176).
  if (m.until !== undefined && now < m.until) return false
  if (now - m.at > staleMs) return true
  try {
    const list = await $.sessions.list()
    // A registry that cannot read every record may be missing the owner: never read as gone (L215).
    if (list.unreadable.length) return false
    return !list.open.some(o => o.sessionId === m.owner)
  } catch {
    return false
  }
}
// `abandoned` names a held marker its owner is known to have left (#1677), taken over as one gone is.
// `live` is given this claim's nonce before its marker can be seen, and keeps it only once it is
// placed (#2582), so another call in this session never finds the marker without it there. A marker
// whose nonce is in it is still held here, so it is never taken over (#5176). `liveMs` sets the
// marker's own time (`until`), from its placing.
const claimMarker = async ($: EngineInterface, path: string, staleMs: number, abandoned?: (m: Marker) => boolean, live?: Set<string>, liveMs?: number): Promise<Claim> => {
  const at = await $.clock.now()
  const mine: Marker = { owner: await $.session.id(), at, nonce: Math.random().toString(36).slice(2, 10), ...(liveMs !== undefined ? { until: at + liveMs } : {}) }
  const tmp = `${path}.${mine.nonce}.tmp`
  live?.add(mine.nonce)
  let claim: Claim | undefined
  try {
    claim = await placeMarker($, path, staleMs, mine, tmp, abandoned, live)
    return claim
  } finally {
    if (!claim || !('claimed' in claim)) live?.delete(mine.nonce)
  }
}
const placeMarker = async ($: EngineInterface, path: string, staleMs: number, mine: Marker, tmp: string, abandoned?: (m: Marker) => boolean, live?: Set<string>): Promise<Claim> => {
  try {
    await $.fs.write(tmp, markerText(mine))
  } catch (err) {
    return { failed: msg(err) }
  }
  let tookOver: Marker | undefined
  try {
    for (let attempt = 0; attempt < 3; attempt++) {
      const ln = await run($, ['ln', tmp, path])
      if (ln.exitCode === 0) return { claimed: mine, ...(tookOver ? { tookOver } : {}) }
      if (!/File exists/i.test(ln.stderr)) return { failed: ln.stderr.trim() || `ln exited ${ln.exitCode}` }
      const held = await readMarkerAt($, path)
      if (held === null) continue
      if ('unreadable' in held) return held
      if (live?.has(held.nonce) || (!abandoned?.(held) && !(await ownerGone($, held, mine.at, staleMs)))) return { held, here: held.owner === mine.owner }
      const aside = `${path}.taken-${mine.nonce}`
      const mv = await run($, ['mv', path, aside])
      if (mv.exitCode !== 0) {
        if (/No such file/i.test(mv.stderr)) continue
        return { failed: mv.stderr.trim() || `mv exited ${mv.exitCode}` }
      }
      // What was moved must be the marker judged stale; one placed meanwhile is put back.
      const moved = await readMarkerAt($, aside)
      if (moved && !('unreadable' in moved) && moved.nonce !== held.nonce) {
        await run($, ['mv', '-n', aside, path])
        return { held: moved, here: moved.owner === mine.owner }
      }
      await run($, ['rm', '-f', aside])
      tookOver = held
    }
    return { failed: `${path} kept changing while it was taken` }
  } finally {
    await run($, ['rm', '-f', tmp])
  }
}
// Who holds a marker, as said to Dan: this session itself, or the other session by its id.
const holderSaid = (claim: { held: Marker; here: boolean }) => (claim.here ? 'this session' : `session ${claim.held.owner}`)
// Removes a marker only while it is still this claim's own.
const releaseMarker = async ($: EngineInterface, path: string, mine: Marker) => {
  const now = await readMarkerAt($, path)
  if (now && !('unreadable' in now) && now.nonce === mine.nonce) await run($, ['rm', '-f', path])
}

// How long a writer of the answers waits on another before giving up, and when a lock is stale.
const LOCK_WAIT_MS = 30_000
const LOCK_STALE_MS = 10 * MIN

// A lock in the sleep folder taken for a writer of a shared file, waiting on another writer up to
// LOCK_WAIT_MS: the answers lock, and the morning reviews' (#1107).
const takeLock = async ($: EngineInterface, lock: string): Promise<Claim> => {
  await run($, ['mkdir', '-p', lock.slice(0, lock.lastIndexOf('/'))])
  const waitUntil = (await $.clock.now()) + LOCK_WAIT_MS
  for (;;) {
    const claim = await claimMarker($, lock, LOCK_STALE_MS)
    if (!('held' in claim) || (await $.clock.now()) >= waitUntil) return claim
    await $.clock.sleep(1_000)
  }
}

// A bedtime answer written into this Mac's lists file under the answers lock, so a late answer and
// another never read the same file and write over each other; whole beside it and moved into place,
// so a reader never sees half a file. The file is this Mac's own since claude-config#1568, so the
// other Mac asks about the repository once itself.
const recordAnswer = async ($: EngineInterface, path: string, repo: string, answer: string): Promise<string | null> => {
  const lock = `${sleepDir((await $.env.get('HOME')) ?? '')}/repos.lock`
  const claim = await takeLock($, lock)
  if ('held' in claim) return `the lists are being written by ${holderSaid(claim)} (since ${etWhen(claim.held.at)})`
  if ('unreadable' in claim) return `the answers lock cannot be read (${claim.unreadable})`
  if ('failed' in claim) return `the answers lock could not be taken (${claim.failed})`
  try {
    const t = await readText($, path)
    if (t !== null && typeof t === 'object') return `${REPO_LIST_FILE} could not be read (${t.error})`
    const added = addAnswer(t, repo, answer)
    if ('why' in added) return added.why
    // Written in the sleep folder, which nothing syncs, and moved over: a half written or left over
    // copy never sits in mods/, which the sync mirrors both ways. Both are under ~/.claude, one disk.
    const tmp = `${sleepDir((await $.env.get('HOME')) ?? '')}/.sleep-repos-${claim.claimed.nonce}.tmp`
    try {
      await $.fs.write(tmp, added.text)
    } catch (err) {
      return `it could not be written (${msg(err)})`
    }
    const mv = await run($, ['mv', tmp, path])
    if (mv.exitCode === 0) return null
    await run($, ['rm', '-f', tmp])
    return `it could not be put in place (${mv.stderr.trim() || `mv exited ${mv.exitCode}`})`
  } finally {
    await releaseMarker($, lock, claim.claimed)
  }
}

// The before bed round (#843, #836): every question at /sleep, the repositories' and the issues',
// shares one QUESTION_MS from the first, so /sleep never waits on Dan longer than that in all; and
// once Dan picks going to sleep (GO_TO_SLEEP) on any of them, nothing more is asked.
type Round = { until: number; slept: boolean }

// One bedtime question, waiting `waitMs`, what is left of the round. An answer given after the
// wait is handed to `late`, for the nights after this one; tonight it counts as unanswered.
type Asked = { answer: string } | { unanswered: true } | { failed: string }

// #2132: a wait of this mod's held against mod-kit's reload of scope-modes, which would drop it: a
// prompt the mod sent, waiting to be entered, or a question waiting on Dan. `ms` is the wait's own
// deadline where it has one, else mod-kit's ceiling of an hour.
const heldBy = ($: EngineInterface, id: string, what: string, ms: number = HOLD_MAX_MS) => ({
  mod: 'scope-modes',
  id,
  what,
  ms,
  hold: (input: { mod: string; id: string; what: string; ms: number }) => $.modkit.hold(input),
  release: (input: { mod: string; id: string }) => $.modkit.release(input),
  log: (line: string) => $.ui.log(line, { to: 'debug' }),
})

// A question this mod asks Dan itself, through its own dialog (#3321; Dan, 2026-11-21: "Record,
// then decide"). It reaches the dialog a session's picker does and no session record holds it, so
// mod-kit's one recorder (hooks/mod-kit/asked.ts) notes its size first, never a word of it, and
// asks it whatever the record says. `which` is this mod's short name for the question. Each caller
// hands in its own call of the dialog (`dialog`), written in the one shape the shared parts scan
// allows, so the dialog stays inside the route that asks it: tests/test-sleep-silence.sh finds a
// route by where the dialog is called, and holds each to the sleep predicate or its exemption.
const askingRef = { plugin: 'scope-modes', key: 'asking' } as const
const askDan = ($: EngineInterface, which: string, question: string, options: AskedOptions | undefined, dialog: Pick<AskedIo, 'ask'>): Promise<string> => {
  const io: AskedIo = {
    now: () => $.clock.now(),
    home: () => $.env.get('HOME'),
    write: (path, text) => $.fs.write(path, text),
    list: async dir => (await $.fs.list(dir)).map(entry => entry.name),
    run: argv => $.process.run(argv, { timeoutMs: 5_000 }),
    ask: dialog.ask,
    // The recorder keeps the dialog in this mod's own state for as long as it is open, which only
    // this mod can write, so picker manners never takes it for a session's picker.
    own: { read: () => $.state.get(askingRef), write: (value, ifVersion) => $.state.set(askingRef, value, { ifVersion }) },
    said: line => $.ui.log(line),
  }
  return recordedAsk(io, 'scope-modes', which, question, options)
}

const askOne = async ($: EngineInterface, which: string, question: string, options: string[], header: string, waitMs: number, late: (a: string) => Promise<void>): Promise<Asked> => {
  let isLate = false
  const ask = (): Promise<Asked> => askDan($, which, question, { options, header }, { ask: (question, options) => $.ui.ask(question, options) }).then(
    async (a: string) => {
      if (isLate && a !== GO_TO_SLEEP) await late(a).catch(err => $.ui.toast(`A late answer to "${question}" was not kept: ${msg(err)}`))
      return { answer: a }
    },
    // Dismissed, or the dialog could not be shown: never read as a question left unanswered (L11).
    (err: unknown) => ({ failed: msg(err) }),
  )
  // Held from the asking for the round's wait only: an answer after it is late, kept for the nights
  // after this one, and the hold never outlasts the round.
  const first = await whileHeld(heldBy($, 'bedtime', "Dan's answer to a bedtime question", waitMs), () =>
    Promise.race([ask(), $.clock.sleep(waitMs).then((): Asked => ({ unanswered: true }))]))
  if ('unanswered' in first) isLate = true
  return first
}

// The question about a repository on neither list. A late answer still goes into this Mac's file;
// one that cannot be saved is never dropped (L11): it is noted for the morning as a question
// still to answer, and said in the session when even that fails.
const askRepo = ($: EngineInterface, repo: string, path: string, waitMs: number) =>
  askOne($, 'bedtime repository', repoQuestion(repo), [MERGE_NO_DEPLOY, HOLD_MERGES, MAY_DEPLOY, GO_TO_SLEEP], 'Overnight', waitMs, async a => {
    const failed = await recordAnswer($, path, repo, a).catch(err => msg(err))
    if (!failed) return
    const question = `Your answer about ${repo} ("${a}") was not saved: ${failed}. Choose again at the next /sleep.`
    try {
      await sleepNote($, (await sleepPaths($)).current, { kind: 'question', at: await $.clock.now(), by: await $.session.id(), repo, questions: [question] })
    } catch (err) {
      $.ui.toast(`${question} It could not be noted for the morning either (${msg(err)}).`)
    }
  })

// One remote's GitHub repository, read by mod-kit's one reader (#951): every folder's remotes here
// and the session's own origin are read by it, never by a pattern of this mod's.
const githubOf = ($: EngineInterface): GithubOf => async remote => (await $.modkit.repo({ remote })).github

// The one GitHub repository a folder's remotes name, lower case (repoFromRemotes): null for none,
// more than one, or a folder git cannot read; `unread` when mod-kit's reader fails, kept apart so a
// caller that must not drop a folder can say so (#979 review).
const folderRepoRead = async ($: EngineInterface, dir: string): Promise<{ repo: string | null } | { unread: string }> => {
  const r = await run($, ['git', '-C', dir, 'remote', '-v'])
  if (r.exitCode !== 0) return { repo: null }
  try {
    return { repo: await repoFromRemotes(r.stdout, githubOf($)) }
  } catch (err) {
    return { unread: `the GitHub repository of ${dir} could not be read (${msg(err)})` }
  }
}
// The same for the callers that take any reading they cannot use as untold: the overnight rules
// refuse a write whose repository cannot be resolved, and no build leaves the folder's untold.
const folderRepo = async ($: EngineInterface, dir: string): Promise<string | null> => {
  const f = await folderRepoRead($, dir)
  return 'repo' in f ? f.repo : null
}

// The repository each overnight worker is in, from its folder, by session; null for none. A folder
// mod-kit's reader cannot read is never dropped, which would leave its repository unasked at
// bedtime: it is said.
const workerRepos = async ($: EngineInterface, seats: Seat[]): Promise<Map<string, string | null> | { unread: string }> => {
  const out = new Map<string, string | null>()
  for (const s of seats) {
    if (!s.root) {
      out.set(s.id, null)
      continue
    }
    const f = await folderRepoRead($, s.root)
    if ('unread' in f) return f
    out.set(s.id, f.repo)
  }
  return out
}

// The repositories worked tonight, each once: only the workers with a goal work (#1242).
const reposWorked = (bySeat: Map<string, string | null>, goals: Record<string, string>) => {
  const out = new Map<string, string>()
  for (const [id, slug] of bySeat) if (slug && Object.hasOwn(goals, id) && !out.has(slug.toLowerCase())) out.set(slug.toLowerCase(), slug)
  return [...out.values()]
}

// The night's lists for the sleep record, settled at bedtime: this Mac's file as read, a question
// for each worker's repository on neither list when there is someone to ask, and every entry
// checked with GitHub. Whatever has no answer is closed for the night (L42).
const settleNight = async ($: EngineInterface, home: string, repos: string[], round: Round): Promise<NightRepos> => {
  const path = repoListPath(home)
  let read = await readLists($, path)
  const closed: ClosedRepo[] = []
  for (const repo of repos) {
    if (!('lists' in read)) break
    if (isListed(read.lists, repo)) continue
    if (!interactive) {
      closed.push({ repo, why: `${repo} is on neither list in ${REPO_LIST_FILE}, and nobody was at this session to ask` })
      continue
    }
    if (round.slept) {
      closed.push({ repo, why: `${repo} was not asked: Dan chose to go to sleep first` })
      continue
    }
    const left = round.until - (await $.clock.now())
    if (left <= 0) {
      closed.push({ repo, why: `${repo} was not asked: the 10 minutes for bedtime questions ran out` })
      continue
    }
    const asked = await askRepo($, repo, path, left)
    if ('unanswered' in asked) {
      closed.push({ repo, why: `the question about ${repo} was not answered in 10 minutes` })
      continue
    }
    if ('failed' in asked) {
      closed.push({ repo, why: `the question about ${repo} was dismissed or could not be asked (${asked.failed})` })
      continue
    }
    if (asked.answer === GO_TO_SLEEP) {
      round.slept = true
      closed.push({ repo, why: `Dan chose to go to sleep before answering about ${repo}` })
      continue
    }
    const failed = await recordAnswer($, path, repo, asked.answer)
    if (failed) {
      closed.push({ repo, why: `the answer about ${repo} was not saved: ${failed}` })
      continue
    }
    read = await readLists($, path)
  }
  if ('lists' in read)
    for (const repo of listedRepos(read.lists)) {
      if (closed.some(c => c.repo.toLowerCase() === repo.toLowerCase())) continue
      const why = await resolves($, repo)
      if (why) closed.push({ repo, why })
    }
  return nightRepos(read, closed)
}

// ---- Each worker's goal (#1242) ----
// Dan, 2026-10-16: "it should just work with the built in /goal ... If there's no goal set, prompt me
// to set one and then only work the goal. No random issues." Each worker's goal is read from its
// transcript by mod-kit's one reader of a /goal ($.modkit.goal, #1252, which the goal tracker reads
// too), and a worker with none is asked for one first among the before bed questions, sharing their
// ten minutes: what Dan types is its goal. Left without one, it does no work tonight, and /sleep and
// the morning report say so. A goal that could not be read (#1636: no transcript, a lookup that
// failed, a reader that failed, or a mod-kit loaded before it had the reader, whose TypeError thrown
// at the call is caught since it is asked inside the promise) is `unread`, with why as a clause about
// the worker, and is asked about in its own words, never as a worker with no goal (L10, L11).
type GoalRead = { goal: string } | { none: true } | { unread: string }
const readGoal = async ($: EngineInterface, seat: Seat): Promise<GoalRead> => {
  if (!seat.transcript)
    return { unread: seat.transcriptUnread ? `its transcript could not be looked up: ${seat.transcriptUnread}` : 'its transcript was not found' }
  const transcript = seat.transcript
  const read = () =>
    Promise.resolve()
      .then(() => $.modkit.goal({ transcript }))
      .then(
        g => ({ g, threw: false }),
        err => ({ g: { state: 'unreadable' as const, why: msg(err) }, threw: true }),
      )
  let r = await read()
  // #4381: a read the reader answered as failed (most often one still running at its limit while the
  // Mac is busy) is tried once more before Dan is asked. A reader that could not be called at all is
  // not, since calling it again changes nothing.
  if (r.g.state === 'unreadable' && !r.threw) {
    const first = r.g.why
    r = await read()
    if (r.g.state === 'unreadable') return { unread: `the read of its transcript failed twice: ${r.g.why === first ? first : `first ${first}, then ${r.g.why}`}` }
  }
  const g = r.g
  if (g.state === 'unreadable') return { unread: `the read of its transcript failed: ${g.why}` }
  return g.state === 'set' ? { goal: g.condition } : { none: true }
}

// Who a goal question is about, as Dan knows the session: its repository and what he asked of it.
const seatName = (seat: Seat, self: string, repo: string | null) =>
  seat.id === self ? 'this session' : `${repo ? `the session in ${repo}` : 'another session'}${seat.request ? ` ("${seat.request}")` : ''}`

// `names` is how /sleep names each worker that has a goal, for telling it to start.
type GoalRound = { goals: Record<string, string>; names: Record<string, string>; said: string }
const settleGoals = async ($: EngineInterface, seats: Seat[], repos: Map<string, string | null>, self: string, round: Round): Promise<GoalRound> => {
  const goals: Record<string, string> = {}
  const names: Record<string, string> = {}
  const set: string[] = []
  const without: string[] = []
  const unread: string[] = []
  for (const seat of seats) {
    const who = seatName(seat, self, repos.get(seat.id) ?? null)
    const read = await readGoal($, seat)
    if ('goal' in read) {
      goals[seat.id] = read.goal
      names[seat.id] = who
      set.push(`${who}, "${read.goal}"`)
      continue
    }
    // A goal set but unreadable is said apart, so Dan is not left wondering why he was asked.
    if ('unread' in read) unread.push(`The /goal of ${who} could not be read, because ${read.unread}.`)
    const left = round.until - (await $.clock.now())
    let why: string | null = null
    if (!interactive) why = 'nobody was at this session to ask'
    else if (round.slept) why = 'not asked: you chose to go to sleep first'
    else if (left <= 0) why = 'not asked: the 10 minutes for bedtime questions ran out'
    if (why) {
      without.push(`${who} (${why})`)
      continue
    }
    const question = 'unread' in read ? goalUnreadQuestion(who, read.unread) : goalQuestion(who)
    const asked = await askOne($, 'bedtime goal', question, goalOptions(), BEDTIME_HEADER, left, async a => {
      // Answered after the wait: the night has begun without it, so it is said, never kept silently.
      if (goalAnswer(a).goal !== null) $.ui.toast(`Your goal for ${who} came after the 10 minutes, so it does no work tonight. Set it there with /goal before the next /sleep.`)
    })
    if ('unanswered' in asked) {
      without.push(`${who} (not answered in 10 minutes)`)
      continue
    }
    if ('failed' in asked) {
      without.push(`${who} (the question was dismissed or could not be shown: ${asked.failed})`)
      continue
    }
    const a = goalAnswer(asked.answer)
    if (a.slept) {
      round.slept = true
      without.push(`${who} (you chose to go to sleep first)`)
      continue
    }
    if (a.goal === null) {
      without.push(`${who} (you chose no work for it)`)
      continue
    }
    goals[seat.id] = a.goal
    names[seat.id] = who
    set.push(`${who}, "${a.goal}"`)
  }
  let said = ''
  if (set.length) said += ` Tonight's goals: ${set.join('; ')}.`
  if (without.length) said += ` No goal, so no work tonight: ${without.join('; ')}.`
  if (unread.length) said += ` ${unread.join(' ')}`
  return { goals, names, said }
}

// ---- Sleep mode phase 6 (#836): the before bed questions about the queue's issues ----
// Which questions, in what order, and what is posted are bedtime.ts's; here they are read, asked,
// posted and written down.

type Left = { repo: string; issue: number; text: string; options: string[]; why: string; skippedAt?: number; advice?: Advice }
type IssueRound = {
  /** Every issue whose question went unanswered tonight, for sleep-queue.sh to leave out. */
  left: Left[]
  /** Notes for the morning report, written once the record is in place. */
  notes: Record<string, unknown>[]
  /** What /sleep says about them; empty when there were none. */
  said: string
}

const answersRead = ($: EngineInterface, dir: string): AnswersReader =>
  answersReader({
    names: async () => ((await $.fs.exists(`${dir}/answered`)) ? (await $.fs.list(`${dir}/answered`)).map(entry => entry.name) : []),
    has: name => $.fs.exists(`${dir}/answered/${name}`),
    read: name => $.fs.read(`${dir}/answered/${name}`),
    view: async (item, fields) => {
      const got = await ghAnyAccount($, ['issue', 'view', String(item.number), '--repo', item.repo, '--json', fields], undefined, undefined, fields === STATE_FIELDS ? STATE_MS : RUN_MS)
      return 'stdout' in got ? got : { unread: ghSaid(got.failures.find(f => !notFoundOnGitHub(f)) ?? (got.failures[0] as GhRun)) }
    },
    accounts: async () => {
      const got = await run($, ['gh', 'auth', 'status'])
      const logins = [...new Set([...`${got.stdout}\n${got.stderr}`.matchAll(/account (\S+)/g)].map(m => m[1] as string))]
      return logins.length ? { logins } : { unread: got.stderr.trim().split('\n')[0] || 'gh named no account it is signed in to' }
    },
  })
const askedOnIssue = (q: { repo: string; text: string; at: number }, issue: number): AnswerAsk => ({ key: answerKey(q.repo, issue, q.text), repo: q.repo, issue, text: q.text, at: q.at || null, named: [{ repo: q.repo, number: issue }] })

// Where an issue's answered question is recorded: one file per repository, issue and words, so a
// question is never asked again once its answer is on the issue.
const answeredPath = (dir: string, repo: string, issue: number, text: string) => `${dir}/answered/${answerKey(repo, issue, text)}.json`
// Where a held design round guard question whose issue was found closed is marked (#2585), so its
// issue is not read again; the notes it came from are left whole, and removing the mark restores it.
const closedHoldPath = (dir: string, repo: string, issue: number, text: string) => `${dir}/closed-holds/${answerKey(repo, issue, text)}.json`

const andList = (xs: string[]) => (xs.length <= 1 ? xs.join('') : `${xs.slice(0, -1).join(', ')} and ${xs[xs.length - 1]}`)
const plural = (n: number, one: string) => `${n} ${one}${n === 1 ? '' : 's'}`

// A file written whole beside its place and moved over it, so a reader never sees half of it.
const writeWhole = async ($: EngineInterface, path: string, text: string): Promise<string | null> => {
  const dir = path.slice(0, path.lastIndexOf('/'))
  const mk = await run($, ['mkdir', '-p', dir])
  if (mk.exitCode !== 0) return mk.stderr.trim() || `mkdir exited ${mk.exitCode}`
  const tmp = `${dir}/.${path.slice(dir.length + 1)}.${Math.random().toString(36).slice(2, 10)}.tmp`
  try {
    await $.fs.write(tmp, text)
  } catch (err) {
    return msg(err)
  }
  const mv = await run($, ['mv', tmp, path])
  if (mv.exitCode === 0) return null
  await run($, ['rm', '-f', tmp])
  return mv.stderr.trim() || `mv exited ${mv.exitCode}`
}

const postAnswer = async (
  $: EngineInterface,
  dir: string,
  repo: string,
  issue: number,
  text: string,
  answer: string,
  morning?: { by: string; settled?: boolean },
): Promise<{ posted: true; unkept?: string } | { failed: string }> => {
  const date = etDate(await $.clock.now())
  const body = morning?.settled ? settledComment(text, answer, date) : decisionComment(text, answer, date, morning ? 'morning' : 'bedtime')
  const r = await ghAnyAccount($, ['issue', 'comment', String(issue), '--repo', repo, '--body', body], notFoundOnGitHub)
  if (!('stdout' in r)) return { failed: ghSaid(r.failures.find(f => !notFoundOnGitHub(f)) ?? (r.failures[0] as GhRun)) }
  const kept = await writeWhole($, answeredPath(dir, repo, issue, text), `${JSON.stringify({ repo, issue, text, answer, at: await $.clock.now(), comment: r.stdout.trim(), ...(morning ? { by: morning.by, ...(morning.settled ? { how: 'settled' } : {}) } : {}) })}\n`)
  return kept ? { posted: true, unkept: kept } : { posted: true }
}

const checkOff = async ($: EngineInterface, repo: string, issue: number, text: string, given: string | null, date?: string, settled = false): Promise<string | null> => {
  const answer = given !== null && settled ? asSettled(given) : given
  const r = await ghAnyAccount($, ['issue', 'view', String(issue), '--repo', repo, '--json', 'body'])
  if (!('stdout' in r)) return ghSaid(r.failures.find(f => !notFoundOnGitHub(f)) ?? (r.failures[0] as GhRun))
  let body: string
  try {
    const j = JSON.parse(r.stdout) as { body?: unknown }
    body = typeof j.body === 'string' ? j.body : ''
  } catch {
    return "GitHub's answer was not JSON"
  }
  const next = answer === null ? withItemChecked(body, text) : withQuestion(body, text, { answer, date: date ?? etDate(await $.clock.now()) })
  if (next === body) return null
  const w = await ghAnyAccount($, ['issue', 'edit', String(issue), '--repo', repo, '--body-file', '-'], notFoundOnGitHub, next)
  return 'stdout' in w ? null : ghSaid(w.failures.find(f => !notFoundOnGitHub(f)) ?? (w.failures[0] as GhRun))
}

// The questions earlier nights noted about the workers' repositories, and the open items in the Open
// questions section of each goal's issues (#1279), still open: not yet answered on their issue, and
// their issue not closed. Each failure to read is said, never read as no questions (L215).
type GoalIssue = { repo: string; issue: number }
const doubtKey = (repo: string, issue: number, text: string) => `${repo.toLowerCase()}#${issue}\n${questionKey(text)}`
const checkOffHis = ($: EngineInterface, q: { repo: string; issue: number; text: string }, his: DansAnswer) => (his.date === null ? checkOff($, q.repo, q.issue, q.text, null) : checkOff($, q.repo, q.issue, q.text, his.answer, his.date))
const openQuestions = async ($: EngineInterface, dir: string, repos: string[], goalIssueList: GoalIssue[] = []): Promise<{ questions: OpenQuestion[]; rank: Map<string, number>; problems: string[]; settled: Settled[]; doubts: Map<string, string[]> }> => {
  const problems: string[] = []
  const settled: Settled[] = []
  const found: IssueQuestion[] = []
  const notesDir = `${dir}/notes`
  const ls = await run($, ['ls', '-1', notesDir])
  if (ls.exitCode !== 0 && !/No such file/i.test(ls.stderr)) problems.push(`Questions from earlier nights could not be read (${ls.stderr.trim() || `ls exited ${ls.exitCode}`}), so none were asked.`)
  const wanted = new Set(repos.map(r => r.toLowerCase()))
  let bad = 0
  const unread: string[] = []
  for (const name of ls.exitCode === 0 ? ls.stdout.split('\n').filter(n => n.endsWith('.jsonl')) : []) {
    let text: string
    try {
      text = await $.fs.read(`${notesDir}/${name}`)
    } catch (err) {
      unread.push(`${name} (${msg(err)})`)
      continue
    }
    const r = questionsIn(text)
    bad += r.bad
    found.push(...r.questions.filter(q => wanted.has(q.repo.toLowerCase())))
  }
  if (unread.length) problems.push(`Earlier notes could not be read (${unread.join('; ')}), so a question in them may not have been asked.`)
  if (bad) problems.push(`${plural(bad, 'line')} of earlier notes could not be read, so a question in ${bad === 1 ? 'it' : 'them'} may not have been asked.`)
  const reader = answersRead($, dir)
  const keepSettled = async (q: IssueQuestion, answer: string, how: string, given: { at: number | null; date: string | null }) => {
    const path = answeredPath(dir, q.repo, q.issue, q.text)
    if (await $.fs.exists(path).catch(() => false)) return
    const kept = await writeWhole($, path, `${JSON.stringify({ repo: q.repo, issue: q.issue, text: q.text, answer, ...given, settled: how })}\n`)
    if (kept) problems.push(`${q.repo}#${q.issue}'s Open questions line "${q.text}" is settled, but the record that it is could not be kept (${kept}), so a note of it from an earlier night may still be left for the morning.`)
  }
  for (const g of goalIssueList) {
    const facts = await reader.issue({ repo: g.repo, number: g.issue })
    if ('unread' in facts) {
      problems.push(`The Open questions of ${g.repo}#${g.issue} could not be read (${facts.unread}), so none of them was asked.`)
      continue
    }
    if (facts.closed || facts.pull) continue
    const { body } = facts
    const section = openQuestionsIn(body)
    if (!section.found) {
      problems.push(`${g.repo}#${g.issue} has no Open questions section, so nothing in it was asked.`)
      continue
    }
    // Each item with the answers it names and the one it recommends (#4757), or Yes and No for a yes
    // or no question (#1771); its words without them are the question, as an answer is recorded and
    // checked off by.
    for (const item of section.open) {
      const q = sectionQuestion(g.repo, g.issue, item)
      const kind = lineKind(q.text, item)
      // A line saying there are no open questions asks nothing and records nothing.
      if (kind === 'none') continue
      if (kind !== 'decision') {
        found.push(q)
        continue
      }
      const off = await checkOff($, g.repo, g.issue, q.text, null)
      const line = lineBeyond(q.text, item)
      settled.push({ repo: g.repo, issue: g.issue, text: q.text, ...(line ? { line } : {}), how: 'decided', ...(off ? { failed: off } : {}) })
      await keepSettled(q, q.text, 'decided in its line', { at: null, date: null })
    }
  }
  const open: IssueQuestion[] = []
  // A design round guard question is settled only by the guard's own picker (#2261): asked here, its
  // answer records nothing the guard reads, so it is never asked or checked off, answered or not.
  // One marked as on a closed issue on an earlier night is passed over unread (#2585).
  const guards: IssueQuestion[] = []
  const doubts = new Map<string, string[]>()
  const named = new Set<string>()
  for (const q of found) {
    if (guardQuestion(q.text)) {
      if (!(await $.fs.exists(closedHoldPath(dir, q.repo, q.issue, q.text)))) guards.push(q)
      continue
    }
    const v = await reader.answered(askedOnIssue(q, q.issue))
    const key = doubtKey(q.repo, q.issue, q.text)
    if ('open' in v) {
      open.push(q)
      doubts.set(key, [...v.unchecked, ...v.unread.map(unreadSaid)])
      continue
    }
    const inSection = !!q.inSection?.length
    if ('his' in v && !v.his.exact) {
      if (!inSection && found.some(o => o.inSection?.length && doubtKey(o.repo, o.issue, o.text) === key)) continue
      if (named.has(key)) continue
      named.add(key)
      settled.push(await settledByHim($, q, v.his, inSection))
      await keepSettled(q, v.his.answer, COPIED, { at: v.his.at ?? null, date: v.his.date })
      continue
    }
    if (!inSection) continue
    const recorded = 'bySession' in v && v.bySession === 'decided'
    const off = 'his' in v ? await checkOffHis($, q, v.his) : await checkOff($, q.repo, q.issue, q.text, recorded ? null : v.answer, undefined, !recorded)
    const at = `${q.repo}#${q.issue}, "${q.text}"`
    const what = recorded
      ? `The decision recorded in the line on ${at}, stands`
      : 'his' in v
        ? `Your answer on ${at} ("${v.his.answer}"), is posted`
        : `What a session settled for you on ${at} ("${v.answer}"), is posted`
    if (off) problems.push(`${what} but its Open questions still shows it open, and checking it off failed again (${off}); it is not asked again.`)
  }
  // Each issue read once, the held guard questions' too (#2585): a closed one is no longer in any
  // queue. One that cannot be read is still asked about, ranked last, since dropping its question
  // would hide it (L215), and a held one is named saying it could not be checked.
  const keyOf = (q: { repo: string; issue: number }) => `${q.repo.toLowerCase()}#${q.issue}`
  const rank = new Map<string, number>()
  const closed = new Set<string>()
  const unchecked = new Map<string, string>()
  for (const k of new Set([...open, ...guards].map(keyOf))) {
    const q = [...open, ...guards].find(x => keyOf(x) === k) as IssueQuestion
    const facts = await reader.state({ repo: q.repo, number: q.issue })
    if ('unread' in facts) {
      rank.set(k, 5)
      unchecked.set(k, facts.unread)
      continue
    }
    if (facts.closed) closed.add(k)
    rank.set(k, priorityRank(facts.labels))
  }
  // A held question on a closed issue is marked, so it is not read again; a mark that cannot be
  // written is said, since its issue is then read again next time.
  for (const q of guards.filter(x => closed.has(keyOf(x)))) {
    const kept = await writeWhole($, closedHoldPath(dir, q.repo, q.issue, q.text), `${JSON.stringify({ repo: q.repo, issue: q.issue, text: q.text, state: 'CLOSED', at: await $.clock.now() })}\n`)
    if (kept) problems.push(`${q.repo}#${q.issue} is closed, so "${q.text}" is left out, but the record that it is could not be kept (${kept}), so its issue is read again next time.`)
  }
  const held = heldGuardsSaid(guards, (repo, issue): HeldIssueState => {
    const k = keyOf({ repo, issue })
    const why = unchecked.get(k)
    return why !== undefined ? { state: 'unchecked', why } : closed.has(k) ? { state: 'closed' } : { state: 'open' }
  })
  if (held) problems.push(held)
  const questions = groupQuestions(open.filter(q => !closed.has(`${q.repo.toLowerCase()}#${q.issue}`)))
  return { questions, rank, problems, settled, doubts }
}

const settledByHim = async ($: EngineInterface, q: { repo: string; issue: number; text: string }, his: DansAnswer, inSection: boolean): Promise<Settled> => {
  const off = inSection ? await checkOffHis($, q, his) : null
  return {
    repo: q.repo,
    issue: q.issue,
    text: q.text,
    how: inSection && his.how !== 'saved' ? 'answered' : 'known',
    answer: his.answer,
    ...(his.date ? { date: his.date } : {}),
    ...(off ? { failed: off } : inSection ? { checkedOff: true } : {}),
  }
}
const unansweredIssues = async (reader: AnswersReader, q: OpenQuestion): Promise<{ still: number[]; known: { issue: number; his: DansAnswer }[] }> => {
  const still: number[] = []
  const known: { issue: number; his: DansAnswer }[] = []
  for (const issue of q.issues) {
    const v = await reader.saved(askedOnIssue(q, issue))
    if ('open' in v) still.push(issue)
    else if ('his' in v) known.push({ issue, his: v.his })
  }
  return { still, known }
}
// The before bed questions about the queue's issues, after the repositories' (decided in #836: a
// repository's answer is kept for every night and covers all its issues, while an issue's covers
// one), sharing their round. Every issue a question was left on goes into the night's unanswered
// list; each answer is posted on its issue as Dan's dated decision.
const askIssues = async ($: EngineInterface, dir: string, repos: string[], round: Round, goalIssueList: GoalIssue[] = []): Promise<IssueRound> => {
  const { questions, rank, problems, settled, doubts } = await openQuestions($, dir, repos, goalIssueList)
  const ordered = orderQuestions(questions, (repo, n) => rank.get(`${repo.toLowerCase()}#${n}`) ?? 5)
  const reader = answersRead($, dir)
  const left: Left[] = []
  const notes: Record<string, unknown>[] = []
  const posted: string[] = []
  let answered = 0
  const unposted: string[] = []
  // Every question left is said with why it was not asked or answered (#1279): on 2026-10-16 two
  // were left as "2 questions left for the morning" with no reason, and nothing could tell which
  // way they went.
  const leftSaid: string[] = []
  const leave = (q: OpenQuestion, why: string, issues = q.issues, skippedAt?: number) => {
    // An old note's own "(Recommended)" label goes back with it, so the morning still sees it.
    const options = q.advice || !q.marked ? q.options : q.options.map(o => (o === q.marked ? `${o}${RECOMMENDED}` : o))
    left.push(...issues.map(issue => ({ repo: q.repo, issue, text: q.text, options, why, ...(skippedAt !== undefined ? { skippedAt } : {}), ...(q.advice ? { advice: q.advice } : {}) })))
    leftSaid.push(`${issues.map(issue => `${q.repo}#${issue}`).join(' and ')}, "${q.text}" (${why})`)
  }
  // One with no answers, no question or a broken recommendation is never put to Dan (#4734), an
  // issue's Open questions line with fewer than two answers or no question included, and so is one
  // with more answers than the dialog can offer to pick (#5177); it is left for the morning saying
  // why, its issues out of tonight like any unanswered.
  const refused = new Map(ordered.map(q => [q, refusedWhy(q)]))
  const askedInDoubt = new Map<string, number>()
  for (const [at, listed] of ordered.entries()) {
    let q = listed
    const why = refused.get(q)
    if (why) {
      leave(q, why)
      continue
    }
    const waitMs = round.until - (await $.clock.now())
    if (!interactive || round.slept || waitMs <= 0) {
      leave(q, !interactive ? 'not asked: nobody was at this session to ask' : round.slept ? 'not asked: you chose to go to sleep first' : 'not asked: the 10 minutes for bedtime questions ran out')
      continue
    }
    // The answered records read again just before asking (#5176): another round or a morning picker
    // may have answered it since the list was read, and an answer on record is never asked again.
    // Only its issues still unanswered are asked about; with none left it is not asked at all.
    reader.lookAgain()
    const { still, known } = await unansweredIssues(reader, q)
    for (const k of known) settled.push(await settledByHim($, { repo: q.repo, issue: k.issue, text: q.text }, k.his, q.inSection?.includes(k.issue) === true))
    if (!still.length) continue
    if (still.length < q.issues.length) q = { ...q, issues: still, ...(q.inSection ? { inSection: q.inSection.filter(n => still.includes(n)) } : {}) }
    // The last question offers no skip (#1771): nothing follows it. Nor does one with three
    // answers, so none is hidden (#1792). Last is judged by the answered
    // records as read now, since a later question answered meanwhile is not asked (#5176).
    // An answer picked under its (Recommended) label is posted as the answer itself (#4734).
    let last = true
    for (const later of ordered.slice(at + 1)) {
      if (refused.get(later) || !(await unansweredIssues(reader, later)).still.length) continue
      last = false
      break
    }
    for (const why of new Set(still.flatMap(n => doubts.get(doubtKey(q.repo, n, q.text)) ?? []))) askedInDoubt.set(why, (askedInDoubt.get(why) ?? 0) + 1)
    const asked = await askOne($, 'bedtime issue question', askText(q), askOptions(q, last), BEDTIME_HEADER, waitMs, async picked => {
      // Answered after the wait: posted for the nights after; tonight its issues stay out.
      if (picked === SKIP_QUESTION) return
      const a = answerPicked(q, picked)
      for (const issue of q.issues) {
        const p = await postAnswer($, dir, q.repo, issue, q.text, a)
        if ('failed' in p) {
          $.ui.toast(`Your late answer on ${q.repo}#${issue} ("${a}") could not be posted (${p.failed}); it is asked again next time.`)
          continue
        }
        // Checked off in its issue's Open questions too, as an answer in time is (lessons review).
        const off = q.inSection?.includes(issue) ? await checkOff($, q.repo, issue, q.text, a) : null
        if (off) $.ui.toast(`Your late answer on ${q.repo}#${issue} is posted, but it could not be checked off in its Open questions (${off}), so the issue still shows it open until /sleep next reads that issue and checks it off.`)
      }
    })
    if ('unanswered' in asked) {
      leave(q, 'not answered in the 10 minutes')
      continue
    }
    if ('failed' in asked) {
      leave(q, `the question was dismissed or could not be shown: ${asked.failed}`)
      continue
    }
    // When he skipped it is kept, so the morning that holds it back can say when (#4377).
    if (asked.answer === SKIP_QUESTION) {
      leave(q, SKIPPED_AT_BEDTIME, q.issues, await $.clock.now())
      continue
    }
    if (asked.answer === GO_TO_SLEEP) {
      round.slept = true
      leave(q, 'you chose to go to sleep')
      continue
    }
    let landed = false
    const answer = answerPicked(q, asked.answer)
    for (const issue of q.issues) {
      const p = await postAnswer($, dir, q.repo, issue, q.text, answer)
      if ('failed' in p) {
        const why = `Your answer on ${q.repo}#${issue} ("${answer}") could not be posted (${p.failed}), so the issue is skipped tonight and the question is asked again next time.`
        unposted.push(why)
        notes.push({ kind: 'finding', repo: q.repo, issue, text: why })
        leave(q, 'its answer could not be posted', [issue])
        continue
      }
      posted.push(`${q.repo}#${issue}`)
      landed = true
      // Checked off in the issue's Open questions too, when it was asked from there (#1279). Read
      // afresh and written whole, so an item already checked off by another /sleep stays as it is.
      if (q.inSection?.includes(issue)) {
        const off = await checkOff($, q.repo, issue, q.text, answer)
        if (off) unposted.push(`Your answer on ${q.repo}#${issue} is posted, but it could not be checked off in its Open questions (${off}), so the issue still shows it open; it is not asked again, and /sleep checks it off when it next reads that issue.`)
      }
      if (p.unkept) unposted.push(`Your answer on ${q.repo}#${issue} is posted, but the record that it was could not be kept (${p.unkept}), so it may be asked again.`)
    }
    if (landed) answered++
  }
  for (const [why, n] of askedInDoubt) problems.push(`${n === 1 ? 'One question is' : `${n} questions are`} asked though ${n === 1 ? 'it' : 'each'} may have been answered: ${why}.`)
  for (const s of settled) notes.push({ kind: 'finding', repo: s.repo, issue: s.issue, text: settledSaid([s]).join(' ') })
  // The questions left are noted for the morning report as the same words, with the same answers to
  // pick (#1771) and the same recommendation (#4734), so they are asked again as they were tonight.
  for (const l of left) notes.push({ kind: 'question', repo: l.repo, issue: l.issue, text: l.text, options: l.options, why: l.why, ...(l.skippedAt !== undefined ? { skippedAt: l.skippedAt } : {}), ...(l.advice ? { recommended: l.advice.recommended, reason: l.advice.reason, preference: l.advice.preference } : {}) })
  let said = ''
  if (answered) said += ` Before bed: ${plural(answered, 'question')} answered and posted on ${andList([...new Set(posted)])}.`
  if (leftSaid.length) said += ` Left for the morning, so tonight the queue skips them: ${leftSaid.join('; ')}.`
  for (const s of [...settledSaid(settled), ...unposted, ...problems]) said += ` ${s}`
  return { left, notes, said }
}

const mergeDeployRefusal = async ($: EngineInterface, night: unknown, commands: Cmd[], raw: string, agentId: unknown): Promise<{ over: ReturnType<typeof judgeNight>; pinned: PinnedMerge[]; asks: NightAsk[] }> => {
  // A call with nothing to refuse even judged at its strictest (no folder, branch or scripts known)
  // is most calls, and needs nothing read.
  // A push or a gh call is never let through on that pass: which branch is the default is only
  // known once the folder is read (`develop` is neither main nor master). Nor is a merge helper:
  // one that names its repository has nothing to refuse on that pass, and is still a merge the
  // stop after a failed overnight deploy must be asked about.
  if (!needsOf(commands).branch && !commands.some(c => c.mergeHelper) && !judgeNight(night, commands, commands.map(() => null), undefined, raw)) return { over: undefined, pinned: [], asks: [] }
  const needs = needsOf(commands)
  const home = (await $.env.get('HOME')) ?? ''
  const dirs = dirsOf(commands, (await senderFolder($, agentId)).cwd || NO_FOLDER, home, raw)
  const read = new Map<string, Place>()
  const placeAt = async (dir: string): Promise<Place> => {
    const known = read.get(dir)
    if (known) return known
    // The folder's repository as phase 3 reads it (repoFromRemotes): none, or more than one, is untold.
    const own = (await folderRepo($, dir)) ?? undefined
    let defaultBranch: Place['defaultBranch'] = null
    let currentBranch: string | null = null
    if (needs.branch) {
      // Read by mod-kit's one reader of where a checkout stands (#980). A folder in no checkout has
      // neither branch. One whose branch it cannot give (a detached head among them) gives no
      // default either, so that is said rather than taken as main or master (L42).
      const b = await $.modkit.branch({ path: dir }).catch((err: unknown) => ({ unreadable: msg(err) }))
      if (b && 'unreadable' in b) defaultBranch = { unreadable: b.unreadable }
      else if (b) {
        defaultBranch = b.defaultBranch
        currentBranch = b.branch
      }
    }
    let scripts: Scripts = null
    if (needs.scripts) {
      const t = await readText($, `${dir.replace(/\/+$/, '')}/package.json`)
      const bodies = t !== null && typeof t === 'object' ? { unreadable: t.error } : scriptsOf(t)
      if (bodies === null || 'unreadable' in bodies) scripts = bodies as Scripts
      else {
        // Each body read by mod-kit's one reader, as a command line is (L613).
        const parsed: Record<string, Cmd[]> = {}
        for (const [k, body] of Object.entries(bodies)) parsed[k] = await readCommands($, body as string)
        scripts = parsed
      }
    }
    const place: Place = { defaultBranch, currentBranch, scripts, own }
    read.set(dir, place)
    return place
  }
  const places: (Place | null)[] = []
  for (const d of dirs) places.push(d === null ? null : await placeAt(d))
  const session = await sessionGh($)
  const over = judgeNight(night, commands, places, home, raw, session)
  return { over, pinned: over ? [] : pinnedMergesOf(night, commands, places, home, raw), asks: over ? [] : nightAsksOf(night, commands, places, home, raw, session) }
}

const sessionGh = async ($: EngineInterface): Promise<GhSession> => {
  const spelling = (await $.env.get('GH_REPO')) || undefined
  const ghRepo = spelling === undefined ? undefined : await $.modkit.ghRepo({ spelling }).catch(() => null)
  const ghHost = (await $.env.get('GH_HOST')) || undefined
  return { ...(ghRepo !== undefined ? { ghRepo } : {}), ...(ghHost !== undefined ? { ghHost } : {}) }
}

const nightApiOf = ($: EngineInterface): NightApi => async (endpoint, pick) => {
  const r = await ghAnyAccount($, ['api', endpoint, '--jq', pick])
  if ('failures' in r) return apiFailureOf(r.failures.map(ghSaid), r.accounts)
  try {
    return { json: JSON.parse(r.stdout) as unknown }
  } catch {
    return { why: 'its answer was not JSON' }
  }
}

const nightAskStop = async ($: EngineInterface, record: SleepRecord, asks: NightAsk[]): Promise<AskRefusal | undefined> =>
  judgeNightAsks(asks, { api: nightApiOf($), store: deployStoreOf($, rerunsDirOf((await sleepPaths($)).dir, record.generation)), session: await $.session.id(), now: await $.clock.now() })

const deployStoreOf = ($: EngineInterface, dir: string): DeployStore => ({
  list: async () => ((await $.fs.exists(dir)) ? (await $.fs.list(dir)).map(entry => entry.name) : []),
  read: async name => ((await $.fs.exists(`${dir}/${name}`)) ? await $.fs.read(`${dir}/${name}`) : null),
  create: async (name, text) => {
    const mk = await run($, ['mkdir', '-p', dir])
    if (mk.exitCode !== 0) throw new Error(mk.stderr.trim() || `mkdir exited ${mk.exitCode}`)
    const tmp = `${dir}/${name}.${Math.random().toString(36).slice(2, 10)}.tmp`
    await $.fs.write(tmp, text)
    try {
      const ln = await run($, ['ln', tmp, `${dir}/${name}`])
      if (ln.exitCode === 0) return true
      if (/File exists/i.test(ln.stderr)) return false
      throw new Error(ln.stderr.trim() || `ln exited ${ln.exitCode}`)
    } finally {
      await run($, ['rm', '-f', tmp])
    }
  },
})

// The stop after a failed overnight deploy (#4920), for each merge a call makes where a merge
// deploys: the refusal of the first one held, or undefined once every one is in the night's record.
// A call making more than one merge in such a repository is refused before any is judged. The
// judgement and its words are deploynight.ts's, the same the merge helper asks before its merge.
const deployStop = async ($: EngineInterface, record: SleepRecord, pinned: PinnedMerge[]): Promise<{ what: string; why: string; deny: string; again: boolean } | undefined> => {
  const many = oneMergeACall(pinned)
  if (many) return { what: `make ${many.count} merges in ${many.repo}`, why: many.why, deny: stopDeny(`make ${many.count} merges in ${many.repo}`, many.why, many.next), again: true }
  const store = deployStoreOf($, deploysDirOf((await sleepPaths($)).dir, record.generation))
  const api = ghApiOf(argv => run($, argv))
  for (const m of pinned) {
    const named = prOfPinned(m.command, m.form, m.repo)
    if ('unnamed' in named) return { what: `merge a PR in ${m.repo}`, why: named.unnamed, deny: stopDeny(`merge a PR in ${m.repo}`, named.unnamed), again: true }
    const stop = await judgeDeployStop({ repo: m.repo, pr: named.pr, session: await $.session.id(), now: await $.clock.now(), checks: m.checks }, store, api)
    if (!stop.letThrough) return { what: `merge PR #${named.pr} in ${m.repo}`, why: stop.why, deny: stopDeny(`merge PR #${named.pr} in ${m.repo}`, stop.why, stop.next), again: stop.again }
  }
  return undefined
}

const closedNote = (repo: string | undefined, why: string, at: number, by: string) => ({
  kind: 'question',
  at,
  by,
  ...(repo ? { repo } : {}),
  questions: [repo ? `${repoQuestion(repo)} Tonight it neither merges nor deploys, and applies no database change: ${why}.` : `Merging, deploying and database changes were off for every repository tonight: ${why}. Fix ${REPO_LIST_FILE}.`],
})

// A repository first met after sleep began (on neither list, never asked at bedtime) is noted once a
// night per session, so the morning report asks which list it belongs on (#843). Which were noted is
// in $.state (#1703), which the engine holds for the session across a hot reload: kept in the module,
// a reload noted the same repository again. Claimed by version before the note is written, so two
// calls at once note it once (assume it runs twice), and given back when the note fails. This module
// holds each one it noted too, so a claim that cannot be written (logged) still notes the repository
// once from this module (push review of PR for #1703); a fresh module reads $.state alone.
const firstMetRef = { plugin: 'scope-modes', key: 'firstMet' } as const
const firstMetHere = new Set<string>()
const claimFirstMet = async ($: EngineInterface, k: string, take: boolean): Promise<boolean> => {
  for (let i = 0; i < 5; i++) {
    const held = await $.state.get(firstMetRef)
    const met = held.value ?? []
    if (take === met.includes(k)) return false
    const next = take ? [...met, k] : met.filter(x => x !== k)
    if ((await $.state.set(firstMetRef, next, { ifVersion: held.version })).isSet) return true
  }
  throw new Error('the record of repositories noted kept changing underneath five writes in a row')
}
const noteFirstMet = async ($: EngineInterface, record: SleepRecord, over: { repo?: string; why: string }) => {
  if (!over.repo || !over.why.startsWith(`${over.repo} is on neither list`)) return
  const k = `${record.generation}:${over.repo.toLowerCase()}`
  if (firstMetHere.has(k)) return
  firstMetHere.add(k)
  try {
    if (!(await claimFirstMet($, k, true))) return
  } catch (err) {
    $.ui.log(`scope-modes: could not keep that ${over.repo} was noted tonight, so a reload of the mod may note it again: ${msg(err)}`, { to: 'debug' })
  }
  try {
    await sleepNote($, (await sleepPaths($)).current, closedNote(over.repo, over.why, await $.clock.now(), await $.session.id()))
  } catch (err) {
    firstMetHere.delete(k)
    await claimFirstMet($, k, false).catch(() => undefined)
    $.ui.toast(`Sleep mode could not note that ${over.repo} is on neither list: ${msg(err)}`)
  }
}

// This mod's one notifier, titled Sleep mode: null once sent, else why not, for the caller to say.
// Sent when the night ends by itself (endIfOver), when /sleep refuses to start (#1545), before any
// record is written, and, the one send while asleep, when the Mac's power source changes overnight
// (powerMinute, #1545: Dan asked to be woken for a pulled charger).
const notify = async ($: EngineInterface, message: string): Promise<string | null> => {
  const r = await run($, ['terminal-notifier', '-title', 'Sleep mode', '-message', message])
  return r.exitCode === 0 ? null : r.stderr.trim() || `terminal-notifier exited ${r.exitCode}`
}

const parseRecord = (text: string | null): SleepRecord | null => {
  try {
    const j = JSON.parse(text ?? '') as SleepRecord
    return j && typeof j === 'object' ? j : null
  } catch {
    return null
  }
}

// The wake check (#834): what really happened since sleep began, read from GitHub and the disk,
// each hit and each read that failed written to the night's notes (`outward` and `unmeasured`, which
// the report puts at its top), and said in one sentence for the wake reply or the notification.
// Empty when the night was quiet and every read was made.
const overnightCheck = async ($: EngineInterface, record: SleepRecord | null, recordPath: string): Promise<string> => {
  if (!record || typeof record.since !== 'number') return ''
  const home = (await $.env.get('HOME')) ?? ''
  // Every repository the night's notes name is read, so a private one the events feed leaves out
  // is still checked (#834 review). No notes file is no repositories; one that cannot be read is said.
  const repos: string[] = []
  // The issues and pull requests the notes say a session worked, which explain a milestone they moved (#2393).
  const worked: string[] = []
  const unread: string[] = []
  if (typeof record.generation === 'string') {
    const notes = notesOf(home, record.generation)
    try {
      if (await $.fs.exists(notes))
        for (const line of (await $.fs.read(notes)).split('\n')) {
          try {
            const note = JSON.parse(line) as { repo?: unknown }
            const repo = note?.repo
            if (typeof repo === 'string' && /^[\w.-]+\/[\w.-]+$/.test(repo)) repos.push(repo)
            worked.push(...workedOn(note))
          } catch {
            // A line that is not JSON names no repository; the report says it could not read it.
          }
        }
    } catch (err) {
      unread.push(`the repositories the night's notes name were not read (${msg(err)})`)
    }
  }
  let found
  try {
    // #2016: the installed LESSONS.md is dated by the engine's own stat, which reads the same on Linux.
    found = await wakeCheck((argv, timeoutMs) => run($, argv, timeoutMs), { since: record.since, home, repos, worked, github: githubOf($), now: () => $.clock.now(), mtimeOf: async p => (await $.fs.stat(p)).mtimeMs })
  } catch (err) {
    found = { hits: [], unmeasured: [`the overnight check failed (${msg(err)})`], checked: '', steps: [], stopped: null, filed: [], about: {} }
  }
  found.unmeasured.unshift(...unread)
  const at = await $.clock.now()
  const by = await $.session.id()
  // #3240: a stop at the limit keeps its facts as data on its own note (`limit`), and every run keeps
  // each GitHub read's part and time on the check's one line (`steps`), so the limit can be set from
  // real nights rather than guessed.
  const stopped = found.stopped
  const limit = stopped ? (({ text: _said, ...facts }) => facts)(stopped) : null
  const { about } = found
  const aboutOf = (text: string) => (about[text] ? { about: about[text] } : {})
  try {
    for (const text of found.hits) await sleepNote($, recordPath, { kind: 'outward', at, by, text, ...aboutOf(text) })
    // #3273: an issue filed overnight that needs nothing from Dan, said once under Done, never a row.
    for (const f of found.filed) await sleepNote($, recordPath, { kind: 'filed', at, by, repo: f.repo, issue: f.issue, text: f.title })
    for (const text of found.unmeasured) await sleepNote($, recordPath, { kind: 'unmeasured', at, by, text, ...aboutOf(text), ...(limit && text === stopped?.text ? { limit } : {}) })
    // What it read and left out as healthy (#2766), every time it runs: the report says it under
    // Needs a look, and a final report with no note of the check at all says it did not run.
    if (found.checked) await sleepNote($, recordPath, { kind: 'checked', at, by, text: found.checked, steps: found.steps })
  } catch (err) {
    $.ui.toast(`The overnight check could not write its notes: ${msg(err)}`)
  }
  const parts: string[] = []
  if (found.hits.length) parts.push(`The overnight check found ${found.hits.length === 1 ? 'one thing' : `${found.hits.length} things`} to look at: ${found.hits.join('; ')}.`)
  if (found.unmeasured.length) parts.push(`Not checked: ${found.unmeasured.join('; ')}.`)
  return parts.join(' ')
}

const lookOf = ($: EngineInterface): Look => ({
  repoOf: dir => folderRepo($, dir),
  branchMerged: branchMergedBy({
    run: argv => run($, argv),
    api: ghApiOf(argv => run($, argv)),
    repoOf: dir => folderRepo($, dir),
    github: githubOf($),
    defaultBranchOf: async dir => {
      const b = await $.modkit.branch({ path: dir }).catch(() => null)
      return b && 'defaultBranch' in b ? b.defaultBranch : null
    },
  }),
  spareBranch: spareBranchBy({ run: argv => run($, argv) }),
  isPrimary: async dir => {
    const r = await run($, ['git', '-C', dir, 'rev-parse', '--path-format=absolute', '--git-dir', '--git-common-dir'])
    return r.exitCode === 0 ? primaryFrom(r.stdout) : null
  },
})

// The calls auto mode's check gave no verdict on tonight (#3158), by callKey, each with the
// toolUseIds of its refusals, and a later identical call by its tool_use_id until its result row
// arrives: run without an error, it is noted redone. Kept in memory only, so a refusal made before a
// restart is never matched and stays listed in the morning, which is the side to err on.
const refusedCalls = new Map<string, string[]>()
const redoing = new Map<string, { key: string; tool: string; what: string }>()
// A watched call's result (#3158): run without an error while still asleep, it is noted redone once,
// naming the refusals it made good. An error, a woken Mac or a note that cannot be written notes
// nothing, and the refusal stays listed.
const noteRedone = async ($: EngineInterface, toolUseId: string, isError: boolean) => {
  const r = redoing.get(toolUseId)
  if (!r) return
  redoing.delete(toolUseId)
  const ids = refusedCalls.get(r.key)
  if (isError || !ids) return
  try {
    if ((await sleepNow($)).state !== 'asleep') return
    await sleepNote($, (await sleepPaths($)).current, {
      kind: 'redone', at: await $.clock.now(), by: await $.session.id(), tool: r.tool, redoes: ids, text: `${r.tool} ran after its refusal${r.what ? `: ${r.what}` : ''}`,
    })
    refusedCalls.delete(r.key)
  } catch (err) {
    $.ui.log(`scope-modes: a refused call that later ran could not be noted (${msg(err)}), so the morning report lists it as not done`, { to: 'debug' })
  }
}
const overnightWhy = async ($: EngineInterface, tool: string, input: Record<string, unknown>): Promise<string | undefined> => {
  const raw = commandOf(tool, input)
  const cwd = await $.session.cwd()
  const home = (await $.env.get('HOME')) ?? ''
  const session = await sessionGh($)
  // An admin merge (#2125) is judged by the lists the sleep record carries (none when it is not
  // asleep or cannot be read, which refuses) and GitHub's answers, all in adminmerge.ts.
  const adminMerge = async (g: ModKitGh, repo: string) => {
    const reading = await sleepNow($)
    return judgeAdminMerge(reading.state === 'asleep' ? reading.record.repos : undefined, g, repo, ghApiOf(argv => run($, argv)), checkRunPagesOf(argv => run($, argv, RUN_PAGES * RUN_MS)), link => $.modkit.linkRepo({ link }))
  }
  return overnightRefusal(
    { tool, input, raw, commands: raw ? await readCommands($, raw) : [], writes: raw ? await readWrites($, raw) : NO_WRITES, cwd, home, ...session, read: text => readCommands($, text), adminMerge },
    lookOf($),
  )
}
const senderFolder = async ($: EngineInterface, agentId: unknown): Promise<{ agent: string | undefined; cwd: string }> => {
  const agent = typeof agentId === 'string' && agentId ? agentId : undefined
  const at = agent === undefined ? await $.session.cwd() : ((await $.agent.list()) as readonly { id: string; cwd?: unknown }[]).find(x => x.id === agent)?.cwd
  return { agent, cwd: typeof at === 'string' ? at : '' }
}
const connectorListRefusal = async ($: EngineInterface, night: unknown, tool: string, input: Record<string, unknown>, agentId: unknown): Promise<ReturnType<typeof judgeNightChange>> => {
  const change = connectorChange(tool, input)
  const deploy = connectorDeploy(tool)
  if (change === undefined && deploy === undefined) return undefined
  const { cwd } = await senderFolder($, agentId)
  const repo = cwd ? ((await folderRepo($, cwd)) ?? undefined) : undefined
  if (change !== undefined) return judgeNightChange(night, change, repo)
  if (deploy === undefined) return undefined
  const why = refusalOf({ kind: 'deploy', what: deploy }, policyOf(night, repo))
  return why === undefined ? undefined : { what: deploy, ...(repo ? { repo } : {}), why, deny: connectorDeployDeny(deploy, why) }
}
const expandedOf = async ($: EngineInterface, raw: string): Promise<Cmd[]> => expandCommands(await readCommands($, raw), text => readCommands($, text), await readWrites($, raw))
const nightDatabaseRefusal = async ($: EngineInterface, tool: string, input: Record<string, unknown>, agentId: unknown, expanded?: Cmd[]): Promise<DatabaseRefusal | undefined> => {
  try {
    const unread = unreadChange(tool)
    if (unread) return unread
    const raw = commandOf(tool, input)
    const commands = raw ? (expanded ?? (await expandedOf($, raw))) : []
    if (!asksReader(tool, raw, commands)) return undefined
    const odd = otherCase(commands)
    if (odd) return odd
    const self = await $.session.id()
    const transcript = (await ownTranscript($, self)).path ?? (await $.sessions.list()).open.find(o => o.sessionId === self)?.transcriptPath ?? null
    const { agent, cwd } = await senderFolder($, agentId)
    const home = (await $.env.get('HOME')) ?? ''
    return readAnswer(await run($, readerArgv(home), READER_MS, undefined, readerPayload({ tool, raw, args: toolArgs(input), cwd, session: self, transcript, agent, commands })))
  } catch (err) {
    return readerFailed(msg(err))
  }
}
const heldDatabase = async ($: EngineInterface, tool: string, input: Record<string, unknown>, agentId: unknown, expanded?: Cmd[]): Promise<HeldDatabase | undefined> => {
  try {
    const raw = commandOf(tool, input)
    let commands = expanded
    if (raw && commands === undefined) {
      try {
        commands = await expandedOf($, raw)
      } catch (err) {
        return namesClient(tool, raw) ? heldMark(readerFailed(msg(err))) : undefined
      }
    }
    return heldMark(await nightDatabaseRefusal($, tool, input, agentId, commands))
  } catch (err) {
    return heldMark(readerFailed(msg(err)))
  }
}

// Puts every session back where Dan was before sleep (#840: wake restores placeBefore). Waking, and
// the limit ending the /sleep Dan himself started, record it for the others (#2099).
const restorePlace = async ($: EngineInterface, record: SleepRecord | null, how: 'wake' | 'sleep limit' = 'wake'): Promise<string | null> => {
  const place = record?.placeBefore
  if (place !== 'home' && place !== 'away') return null
  await setPlace($, place)
  return placeSaid(place, await writePlace($, place, how))
}

// A record past its noon or from another boot no longer holds (L523). The first session to see it
// moves it aside, notes why and notifies Dan once; one that loses the move does nothing. A record
// that is no longer the one judged (a new sleep began meanwhile) is put back, never ended.
const endIfOver = async ($: EngineInterface, reading: SessionReading) => {
  if (reading.state !== 'expired' && reading.state !== 'other-boot') return
  const reason = reading.state === 'expired' ? 'it was past noon ET' : 'the Mac restarted'
  const moved = await moveAside($, 'limit')
  if ('gone' in moved) return
  if ('error' in moved) {
    $.ui.toast(`Sleep mode is over (${reason}), but its record could not be moved aside: ${moved.error}`)
    return
  }
  const record = parseRecord(moved.text)
  if (record?.generation !== reading.record.generation) {
    const p = await sleepPaths($)
    await run($, ['mv', '-n', moved.to, p.current])
    return
  }
  await releaseAwake($, (await sleepPaths($)).dir)
  try {
    await setNight($, endedNight(record, await $.session.id()))
  } catch (err) {
    $.ui.log(`scope-modes: the night that ended by itself could not be noted for this session's morning (${msg(err)}), so its proposals are only in the report`, { to: 'debug' })
  }
  // Ending by itself is the review too (#1283): the reminder comes off here, and everywhere at each minute.
  try {
    await endedAtWake($, record)
  } catch (err) {
    $.ui.log(`scope-modes: the reminder to end sleep mode could not be taken off at the noon end (${msg(err)}); each session's minute takes it off`, { to: 'debug' })
  }
  const now = await $.clock.now()
  // Every session is put back first: the overnight check reads GitHub, which may be slow (#834 review).
  await restorePlace($, record, 'sleep limit')
  await showModes($)
  await showHeld($)
  // The overnight check's notes go in before the report is finished, so they are at its top (#834).
  const checked = await overnightCheck($, record, moved.to)
  const problems = await finishReport($, moved.to, { kind: 'limit', reason })
  if (problems.length) $.ui.toast(`Sleep mode ended by itself (${reason}), but ${problems.join('; ')}.`)
  if (typeof record?.generation === 'string' && !isFinal(await needsOfNight($, record.generation))) await handUnfinished($, record.generation)
  const failed = await notify($, `Sleep mode ended by itself at ${etWhen(now)}: ${reason}.${checked ? ` ${checked}` : ''}`)
  if (failed) $.ui.toast(`Sleep mode ended by itself (${reason}), but the notification could not be sent: ${failed}`)
}

type Seat = { id: string; root: string | null; transcript: string | null; transcriptUnread?: string; request: string | null }

// This session's own transcript as Claude Code itself named it (#1636): every classic hook's input
// carries the path, so each one this mod handles notes it, with the session id it was for. /sleep
// reads its own /goal from it, and its own title, without depending on the registry's lookup, which
// failed under load on 2026-10-23. Only for the id it was heard for, so the conversation before a
// /clear is never read as this one; a subagent's event is left out. These hooks run only where the
// managed settings file keeps the security default out of first place (#876); else, and before this
// session's first turn ends, nothing is heard and the registry's path is used as before.
let heard: { id: string; path: string } | null = null
const hear = (e: { session_id?: unknown; transcript_path?: unknown; agent_id?: unknown }) => {
  if (e.agent_id !== undefined) return
  if (typeof e.session_id === 'string' && e.session_id && typeof e.transcript_path === 'string' && e.transcript_path) heard = { id: e.session_id, path: e.transcript_path }
}
const heardFor = (self: string) => (heard?.id === self ? heard.path : null)
// The folder this session started in, from its start (#1678), where Claude Code keys its transcripts.
let startCwd: string | null = null
// In a fresh session, or right after /clear, no classic hook has named the transcript yet (#1678), so
// it is looked for where Claude Code keeps it: ~/.claude/projects/<the folder the session started in,
// spelled as mod-kit's hooks/projects.ts says, a folder past 200 characters included (#1725)>/<session
// id>.jsonl (measured on this Mac 2026-10-25, Claude Code 2.1.307 and 2.1.310). Only a file that is
// really there, never a guessed path. Its current folder is tried too, in case this load began after
// the session moved.
// A check that fails is no answer (L10, L11): it is kept as `unread`, said beside the registry's
// own why when the registry finds nothing either, never read as a transcript that is not there.
type TranscriptFound = { path: string | null; unread?: string }
const atIdsPath = async ($: EngineInterface, self: string): Promise<TranscriptFound> => {
  if (!/^[A-Za-z0-9-]+$/.test(self)) return { path: null }
  let home: string | undefined
  let here: string | null = null
  const unread: string[] = []
  try {
    home = await $.env.get('HOME')
    here = await $.session.cwd()
  } catch (err) {
    unread.push(`where it is kept could not be worked out (${msg(err)})`)
  }
  if (!home && !unread.length) unread.push('where it is kept could not be worked out (HOME is not set)')
  const projects = `${home}/.claude/projects`
  for (const dir of home ? new Set([startCwd, here].filter((d): d is string => !!d)) : []) {
    let places: string[] = []
    try {
      places = await transcriptPlaces(d => $.fs.list(d), projects, dir, self)
    } catch (err) {
      unread.push(`the folders under ${projects} could not be listed (${msg(err)})`)
    }
    for (const path of places) {
      try {
        if (await $.fs.exists(path)) return { path }
      } catch (err) {
        unread.push(`whether it is at ${path} could not be checked (${msg(err)})`)
      }
    }
  }
  return { path: null, ...(unread.length ? { unread: unread.join('; ') } : {}) }
}
// This session's own transcript: the one Claude Code named to it (#1636), else the one at its id's path (#1678).
const ownTranscript = async ($: EngineInterface, self: string): Promise<TranscriptFound> => {
  const named = heardFor(self)
  return named ? { path: named } : atIdsPath($, self)
}
const requestOf = (r: { extra?: Record<string, unknown> }) => {
  const q = (r.extra?.progress as { request?: unknown } | undefined)?.request
  return typeof q === 'string' && q.trim() ? q.trim() : null
}
const parkedNow = ($: EngineInterface): Promise<Parked> => parkedIn({ home: () => $.env.get('HOME'), list: dir => $.fs.list(dir), read: path => $.fs.read(path) })
const parkedForCount = async ($: EngineInterface): Promise<Set<string>> => {
  const parked = await parkedNow($)
  if (parked.unread) $.ui.log(`scope-modes: a window that only shows another session may be counted as open, because ${parked.unread} could not be read`, { to: 'debug' })
  return parked.ids
}
const enrol = async ($: EngineInterface, self: string): Promise<{ workers: string[]; seats: Seat[]; others: number; left: number; parked: number; parkedUnread?: string; unknown?: string }> => {
  const workers = interactive ? [self] : []
  const own: TranscriptFound = interactive ? await ownTranscript($, self) : { path: null }
  const seats: Seat[] = interactive ? [{ id: self, root: null, transcript: own.path, ...(own.unread ? { transcriptUnread: own.unread } : {}), request: null }] : []
  let list
  try {
    list = await $.sessions.list()
  } catch (err) {
    return { workers, seats, others: 0, left: 0, parked: 0, unknown: `the session registry could not be read (${msg(err)})` }
  }
  const parkedWindows = await parkedNow($)
  let left = 0
  let parked = 0
  for (const o of list.open) {
    if (o.sessionId === self) {
      const mine = seats.find(s => s.id === self)
      if (mine && !own.path) {
        mine.transcript = o.transcriptPath ?? null
        const whys = [o.transcriptUnread, own.unread].filter((w): w is string => !!w)
        if (mine.transcript) delete mine.transcriptUnread
        else if (whys.length) mine.transcriptUnread = whys.join('; ')
      }
      continue
    }
    if (parkedWindows.ids.has(o.sessionId)) {
      parked++
      continue
    }
    const said = (o.extra?.[MOD] as { isInteractive?: unknown } | undefined)?.isInteractive
    if (said === true) {
      workers.push(o.sessionId)
      seats.push({ id: o.sessionId, root: o.repoRoot ?? null, transcript: o.transcriptPath ?? null, ...(o.transcriptUnread ? { transcriptUnread: o.transcriptUnread } : {}), request: requestOf(o) })
    } else left++
  }
  const unknown = list.unreadable.length ? `the session registry could not read ${list.unreadable.join(', ')}` : undefined
  return { workers, seats, others: workers.filter(w => w !== self).length, left, parked, ...(parkedWindows.unread ? { parkedUnread: parkedWindows.unread } : {}), ...(unknown ? { unknown } : {}) }
}

// Tells the session registry whether this session has a person at its prompt, for enrolment.
const announce = async ($: EngineInterface) => {
  try {
    await $.sessions.setExtra({ key: MOD, value: { isInteractive: interactive } })
  } catch (err) {
    $.ui.log(`scope-modes: could not tell the session registry whether this session is interactive: ${msg(err)}`, { to: 'debug' })
  }
}
let announced = false

// How old a preparing marker may be before it is taken as left by a session that died: a chosen
// limit, well past the before bed questions' ten minutes each.
const PREPARING_STALE_MS = 2 * 60 * MIN
// How long a preparing marker is held whatever the session registry reads of its owner (#5176):
// the questions' ten minutes, and five more for the reads before and after them. A session that
// crashed while asking holds /sleep off that long at most, unless /wake clears its marker sooner.
const PREPARING_LIVE_MS = QUESTION_MS + 5 * MIN

const startedWhere = async ($: EngineInterface, r: SleepRecord) => `it started at ${etWhen(r.since)} in ${r.startedBy?.cwd ?? 'a session that left no folder'}, and ends at ${endSaid(r.until, await $.clock.now())}`

// /sleep (#840). The record, its workers, the night's merge and deploy lists (#843) and the before
// bed questions on the queue's issues (#836) here: paging (phase 2, #841) and the overnight driver
// (phase 8, #844) build on this record.
// `began` is set once this call placed the record, so the command acknowledges only a sleep it started (#1086).
// `signal` is the command's own (#1677): once it fires, or a step's failure carries the engine's
// refusal of every later call, /sleep says it was interrupted rather than naming the step it was on.
// Nothing can be cleaned up then, since every call is refused, so the preparing marker it may leave
// is remembered here, without a call, and this session's next /sleep takes it over at once (with
// the list of unanswered issues it may have written) rather than waiting for it to go stale.
const abandonedClaims = new Map<string, string>()
// The preparing markers a /sleep in this session holds while it runs, by nonce (#2582): a marker
// this session placed is said as its /sleep still asking only while one here still holds it.
const preparingHere = new Set<string>()
// `began.unstarted` carries what is said about the workers that were not told to start (#2062), so
// the command can put it in Claude's acknowledgement too.
const startSleep = async ($: EngineInterface, began: { is: boolean; unstarted?: string; sendItself?: string } = { is: false }, signal?: AbortSignal): Promise<string> => {
  const held: { claim?: Marker; generation?: string } = {}
  let said: string
  try {
    said = await prepareSleep($, began, held)
  } catch (err) {
    if (!sleepInterrupted(signal, msg(err))) throw err
    said = msg(err)
  } finally {
    if (held.claim) preparingHere.delete(held.claim.nonce)
  }
  if (!sleepInterrupted(signal, said)) return said
  if (!began.is && held.claim && held.generation) abandonedClaims.set(held.claim.nonce, held.generation)
  return interruptedSaid(began.is)
}
const prepareSleep = async ($: EngineInterface, began: { is: boolean; unstarted?: string; sendItself?: string }, held: { claim?: Marker; generation?: string }): Promise<string> => {
  // This boot first: without it no record can be judged, and one that is sound must never be
  // called broken for it (L11), nor a new one written that could not be told from an old boot's.
  // The session is kept beside the start when it can be read; without it the record is judged by
  // its start alone, within readSleep's tolerance.
  const b = await thisBoot($)
  const startedBoot = b.boot.time
  if (startedBoot === null) return `Sleep mode did not start: this boot's start could not be read (${b.timeWhy ?? 'sysctl gave no reason'}).`
  let reading = await sleepNow($)
  if (reading.state === 'asleep') return `Sleep mode is already on: ${await startedWhere($, reading.record)}. Nothing changed.`
  // A session that left the night is not put back by /sleep, and never starts a second night over
  // the one still running for every other session (#4437).
  if (reading.state === 'awake-here') return sleepWhileHere(await startedWhere($, reading.record))
  if (reading.state === 'unreadable') {
    const p = await sleepPaths($).catch(() => null)
    if (p && (await $.fs.exists(p.current))) return `A sleep record is already there but cannot be read (${reading.why}). Nothing changed; /wake clears it.`
  }
  if (reading.state === 'expired' || reading.state === 'other-boot') {
    await endIfOver($, reading)
    reading = await sleepNow($)
    if (reading.state === 'asleep') return `Sleep mode is already on: ${await startedWhere($, reading.record)}. Nothing changed.`
    if (reading.state === 'awake-here') return sleepWhileHere(await startedWhere($, reading.record))
  }
  const p = await sleepPaths($)
  // On battery a night of work drains the Mac, so sleep does not start; unknown power is said, never
  // guessed (#844). The refusal is a notification too, since a /sleep typed while a turn ran answers
  // only once it ends, in a session Dan may not be looking at (#1545). A notifier that fails is said.
  const refused = sleepRefusal(await powerNow($))
  if (refused) {
    const failed = await notify($, refused.notice)
    if (!failed) return refused.text
    $.ui.log(`scope-modes: /sleep was refused, and the notification saying so could not be sent: ${failed}`, { to: 'debug' })
    return `${refused.text} The notification saying so could not be sent: ${failed}.`
  }
  const now = await $.clock.now()
  const self = await $.session.id()
  const night = nightOf(now)
  // The before bed questions hold a preparing marker while they ask, so a second /sleep waits on
  // them: placed whole with its owner and time, and held for PREPARING_LIVE_MS whatever the registry
  // reads. Past that, a marker left by a session that died (its owner gone from the registry, or
  // older than PREPARING_STALE_MS, L523) is taken over in one rename. /wake clears any.
  await run($, ['mkdir', '-p', p.dir])
  const claim = await claimMarker($, p.preparing, PREPARING_STALE_MS, m => abandonedClaims.has(m.nonce), preparingHere, PREPARING_LIVE_MS)
  if ('held' in claim) {
    // This session's own: /wake would clear the night its /sleep is still preparing, so it is not offered.
    if (claim.here && preparingHere.has(claim.held.nonce)) return `This session's own /sleep is still asking its before bed questions, begun at ${etWhen(claim.held.at)}. Nothing changed.`
    if (claim.here) return `A sleep this session began preparing at ${etWhen(claim.held.at)} is no longer asking its questions, but its preparing marker is still there. Nothing changed; /wake clears it.`
    return `Sleep mode is already being prepared in session ${claim.held.owner} since ${etWhen(claim.held.at)}. Nothing changed; if that session has gone, /wake clears it.`
  }
  if ('unreadable' in claim) return `A preparing marker is there but cannot be read (${claim.unreadable}). Nothing changed; /wake clears it.`
  if ('failed' in claim) return `Sleep mode did not start: its preparing marker could not be written (${claim.failed}).`
  // Held from here, so startSleep takes it out of preparingHere however this ends (#2582).
  held.claim = claim.claimed
  // A claim this session's own abandoned /sleep left goes with the unanswered list it may have
  // written, for a night that never began (#1677); it is not news, so it is not said.
  const leftHere = claim.tookOver ? abandonedClaims.get(claim.tookOver.nonce) : undefined
  if (claim.tookOver && leftHere !== undefined) {
    abandonedClaims.delete(claim.tookOver.nonce)
    await run($, ['rm', '-f', `${p.dir}/unanswered/${leftHere}`])
  }
  const leftBy = claim.tookOver?.owner === self ? 'A sleep this session left half prepared' : `A sleep left half prepared by session ${claim.tookOver?.owner}`
  const tookOver = claim.tookOver && leftHere === undefined ? ` ${leftBy} since ${etWhen(claim.tookOver.at)} was taken over.` : ''
  // Another /sleep may have placed its record between the read above and this claim: read it again,
  // so the bedtime questions are never asked for a night that has already begun.
  const again = await macSleepNow($)
  if (again.state === 'asleep') {
    await releaseMarker($, p.preparing, claim.claimed)
    return `Sleep mode is already on: ${await startedWhere($, again.record)}. Nothing changed.`
  }
  // Everything from here until the record is in place is under the marker, so a second /sleep never
  // asks the questions again in between, and it is released however this ends.
  let e: Awaited<ReturnType<typeof enrol>>
  let repos: NightRepos
  let issues: IssueRound
  let goals: GoalRound
  let startedIn: string
  let placeBefore: ScopeModesPlace
  const generation = `${now}-${self}`
  held.generation = generation
  try {
    e = await enrol($, self)
    // This session's own checkout, found by mod-kit's walk from its folder, as the session registry
    // gives every other worker's (rev-parse --show-toplevel from its folder). Never
    // $.session.repo().root, which is the project's main working tree even from a linked worktree
    // (measured on Claude Code 2.1.295, #996). In no checkout there is no repository to ask about; a
    // walk that fails is said, never read as none, which would leave this repository unasked.
    let ownRoot: string | undefined
    try {
      ownRoot = e.workers.includes(self) ? ((await $.modkit.workingTree({ path: await $.session.cwd() })) ?? undefined) : undefined
    } catch (err) {
      await releaseMarker($, p.preparing, claim.claimed)
      return `Sleep mode did not start: this session's checkout could not be read (${msg(err)}).`
    }
    const mine = e.seats.find(s => s.id === self)
    if (mine) mine.root = ownRoot ?? null
    const bySeat = await workerRepos($, e.seats)
    if (!(bySeat instanceof Map)) {
      await releaseMarker($, p.preparing, claim.claimed)
      return `Sleep mode did not start: ${bySeat.unread}.`
    }
    // The before bed questions, one round of QUESTION_MS for them all. Each worker's goal first
    // (#1242), since a worker with none does no work and nothing else about it needs asking. Then the
    // repositories' (#843): an answer there is kept for every night after and covers every issue in
    // it, while an issue's answer covers one issue. Then the open questions on the queue's issues (#836).
    const round: Round = { until: (await $.clock.now()) + QUESTION_MS, slept: false }
    goals = await settleGoals($, e.seats, bySeat, self, round)
    const worked = reposWorked(bySeat, goals.goals)
    // The night's merge and deploy lists (#843), settled before the record exists: this Mac's file,
    // a question for each worker's repository on neither list, every entry checked with GitHub.
    repos = await settleNight($, p.home, worked, round)
    // The issues each worker's goal names, whose Open questions are asked too (#1279).
    const goalIssueList = Object.entries(goals.goals).flatMap(([id, g]) => goalIssues(g, bySeat.get(id) ?? null))
    issues = await askIssues($, p.dir, worked, round, goalIssueList)
    // Read before the list is written, so nothing between the list and the record can throw and
    // leave a list for a night that never began.
    startedIn = await $.session.cwd()
    placeBefore = await placeOf($)
    // The issues whose question went unanswered, in the list sleep-queue.sh leaves out of tonight's
    // queue, in place before the record: a worker never reads a queue without it. Unwritten, sleep
    // does not start, since the queue would then work issues still waiting on Dan (L42).
    const unlisted = await writeWhole($, `${p.dir}/unanswered/${generation}`, unansweredText(issues.left))
    if (unlisted) {
      await releaseMarker($, p.preparing, claim.claimed)
      return `Sleep mode did not start: the list of issues whose before bed question went unanswered could not be written (${unlisted}).`
    }
  } catch (err) {
    await releaseMarker($, p.preparing, claim.claimed)
    throw err
  }
  let ownReportPath: string
  try {
    ownReportPath = await chooseReport($, night, generation)
  } catch (err) {
    // The night never began, so its unanswered list goes with it (lessons review).
    await run($, ['rm', '-f', `${p.dir}/unanswered/${generation}`])
    await releaseMarker($, p.preparing, claim.claimed)
    return `Sleep mode did not start: its report could not be named (${msg(err)}).`
  }
  const record: SleepRecord = {
    v: 1,
    generation,
    since: now,
    until: untilOf(night),
    night,
    bootTime: startedBoot,
    ...(b.boot.session !== null ? { bootSession: b.boot.session } : {}),
    // One report per session with news (#1287, superseding decision 4 of 2026-10-06): this
    // session's own, named by night, project and session; every other session names its own.
    report: ownReportPath,
    reportsPerSession: true,
    startedBy: { sessionId: self, cwd: startedIn },
    workers: e.workers,
    goals: goals.goals,
    placeBefore,
    repos,
  }
  // Written whole beside it, read back, then linked into place: a link fails when a record is
  // already there, so of two /sleep at once exactly one record is placed and never half of one.
  // Its own name per attempt, so two attempts in one millisecond never share it, nor one's cleanup the other's file.
  const tmp = `${p.dir}/.current-${record.generation}-${Math.random().toString(36).slice(2, 10)}.tmp`
  const text = JSON.stringify(record)
  // This night's unanswered list (#836) is only for a record that is placed; one that is not
  // leaves nothing behind, unless the record there is this very night's.
  let placed = false
  try {
    await run($, ['mkdir', '-p', p.dir])
    await $.fs.write(tmp, text)
    if ((await $.fs.read(tmp)) !== text) return 'Sleep mode did not start: the record did not read back as written.'
    const ln = await run($, ['ln', tmp, p.current])
    if (ln.exitCode !== 0) {
      const there = await macSleepNow($)
      if (there.state === 'asleep') {
        placed = there.record.generation === generation
        return `Sleep mode is already on: ${await startedWhere($, there.record)}. Nothing changed.`
      }
      return `Sleep mode did not start: the record could not be put in place (${ln.stderr.trim() || `ln exited ${ln.exitCode}`}).`
    }
    placed = true
    began.is = true
  } catch (err) {
    return `Sleep mode did not start: ${msg(err)}.`
  } finally {
    await run($, ['rm', '-f', tmp])
    if (!placed) await run($, ['rm', '-f', `${p.dir}/unanswered/${generation}`])
    await releaseMarker($, p.preparing, claim.claimed)
  }
  await showModes($)
  await showHeld($)
  // Each repository closed for the night is noted, so the morning report lists it with the question
  // still to answer (#843); a note that cannot be written is said.
  const closedAll = [...repos.closed, ...(repos.listWhy ? [{ repo: undefined, why: repos.listWhy }] : [])]
  const noteFailed: string[] = []
  for (const c of closedAll) {
    try {
      await sleepNote($, p.current, closedNote(c.repo, c.why, now, self))
    } catch (err) {
      noteFailed.push(msg(err))
    }
  }
  let unnoted = noteFailed.length
    ? ` The morning report may miss ${noteFailed.length} of these ${closedAll.length}: ${[...new Set(noteFailed)].join('; ')}.`
    : ''
  // The before bed questions left, and answers that could not be posted, for the morning report (#836).
  const issueNoteFailed: string[] = []
  for (const n of issues.notes) {
    try {
      await sleepNote($, p.current, { ...n, at: now, by: self })
    } catch (err) {
      issueNoteFailed.push(msg(err))
    }
  }
  if (issueNoteFailed.length)
    unnoted += ` The morning report may miss ${issueNoteFailed.length} of the ${issues.notes.length} notes about before bed questions: ${[...new Set(issueNoteFailed)].join('; ')}.`
  // Every other worker with a goal is told to start (#1242): one idle at its prompt has no turn to
  // end, so the driver would never reach it. Its own scope modes starts the turn, once the record it
  // reads to know it is a worker is in place. One that cannot be told is said and noted. A refusal
  // is not sent again from here: mod-kit has already tried it once more, and a send made by a
  // command, outside any request of Claude's, gets the same answer from auto mode however often it
  // is made (#2062, read from the reason Claude Code gives). So it is said first, while Dan can
  // still start that session himself, rather than found in the morning, and a no verdict is handed
  // to Claude to send in its reply, where the check can give one.
  const told: string[] = []
  const untold: (Unstarted & { id: string })[] = []
  const unnotedStarts: string[] = []
  for (const id of Object.keys(goals.goals)) {
    if (id === self) continue
    const who = goals.names[id] ?? 'another session'
    let why: string | null
    try {
      // mod-kit tries a refused send once more, so a refusal here is the second.
      const sent = await $.session.send({ to: { sessionId: id }, text: SLEEP_START })
      why = sent.isDelivered ? null : sent.reason
    } catch (err) {
      why = msg(err)
    }
    if (why === null) {
      told.push(who)
      continue
    }
    untold.push({ who, why, id })
    try {
      await sleepNote($, p.current, { kind: 'finding', at: now, by: self, text: `${who} was not started at bedtime, because ${startFailBecause(why)}, so it may have done no work tonight` })
    } catch (err) {
      unnotedStarts.push(msg(err))
    }
  }
  const startSaid = told.length ? ` Told to start now: ${told.join('; ')}.` : ''
  let unstarted = unstartedSaid(untold)
  if (unstarted && unnotedStarts.length) unstarted += ` The morning report may not say so: ${[...new Set(unnotedStarts)].join('; ')}.`
  if (unstarted) began.unstarted = unstarted
  // A start that got no verdict is handed to Claude to send in its reply, where the same check
  // judges it (#2062); a refusal or a failed send is not.
  const sendItself = sendItselfAsk(untold)
  if (sendItself) began.sendItself = sendItself
  const awake = await holdAwake($, p.dir, record.until, now)
  const others = e.others ? ` and ${e.others} other${e.others === 1 ? '' : 's'}` : ''
  const enrolled = e.workers.includes(self) ? `this session${others}` : e.others ? `${e.others} other session${e.others === 1 ? '' : 's'}` : 'no session'
  let s = `Sleep mode is on until ${endSaid(record.until, now)}.${unstarted ? ` ${unstarted}` : ''} Enrolled to work overnight: ${enrolled}.`
  if (e.left) s += ` Not enrolled: ${e.left} session${e.left === 1 ? '' : 's'} that ${e.left === 1 ? 'is' : 'are'} not interactive or ${e.left === 1 ? 'has' : 'have'} not said.`
  if (e.parked) s += e.parked === 1 ? ' Left out: 1 window that only shows a session resumed from the background. The session it shows is counted as its own.' : ` Left out: ${e.parked} windows that each only show a session resumed from the background. The sessions they show are counted as their own.`
  if (e.parkedUnread) s += ` A window that only shows another session may be counted too, because Claude Code's process files could not all be read: ${e.parkedUnread}.`
  if (e.unknown) s += ` Other sessions may be missing: ${e.unknown}.`
  s += goals.said + startSaid + closedSentence(repos) + issues.said + unnoted + tookOver
  // This session's report, when it works tonight (#1287), is named before the start renders it, so
  // it exists from the first minute, header first, and a night that ends badly still has one (#835, L10).
  const works = e.workers.includes(self)
  const named = works ? await recordReport($, generation, record.report) : null
  if (works && !named) reportNamed.add(generation)
  const started = await report($, ['start', '--record', p.current, '--by', self])
  const problem = named ? `its name could not be recorded (${named}), so it is tried again at the next minute` : started
  // Where the report is is never said (#4613): Dan does not read it; the morning reads it for him.
  if (problem) s += ` The night's report could not be started: ${problem}.`
  if (awake) s += ` The Mac may sleep tonight: ${awake}.`
  return s
}

// Phase 9 (#837), changed by #1285: no session is sent a summary request any more, since each puts
// its own morning to Dan at its next minute. The wake reply says how many others are open and which
// workers have closed since, whose night the session that ends it reads in the report and puts to
// Dan only where it needs him. A registry that cannot be read
// is said, never read as no other session (L215), and never takes the wake's reply with it.
const othersAtWake = async ($: EngineInterface, record: SleepRecord | null, self: string): Promise<string> => {
  const workers = (Array.isArray(record?.workers) ? record.workers : []).filter((w): w is string => typeof w === 'string' && w !== self)
  try {
    const list = await $.sessions.list()
    const ids = new Set(list.open.map(o => o.sessionId))
    const unknown = list.unreadable.length ? `the session registry could not read ${list.unreadable.join(', ')}` : undefined
    const closed = unknown ? 0 : workers.filter(w => !ids.has(w)).length
    const parked = await parkedForCount($)
    return othersSaid({ open: list.open.filter(o => o.sessionId !== self && !parked.has(o.sessionId)).length, closed, ...(unknown ? { unknown } : {}) })
  } catch (err) {
    return othersSaid({ open: 0, closed: 0, unknown: `the session registry's answer could not be read (${msg(err)})` })
  }
}

type Night = { generation: string | null; worker: boolean; offers: boolean; unread?: string }
// The night as the session that ended it notes it, by a wake or its noon end alike: one naming no
// generation is said as unread, never read as a night with nothing in it (lessons review).
const endedNight = (record: SleepRecord | null, self: string): Night => ({
  generation: typeof record?.generation === 'string' ? record.generation : null,
  worker: Array.isArray(record?.workers) && record.workers.includes(self),
  offers: true,
  ...(typeof record?.generation === 'string' ? {} : { unread: 'the sleep record names no generation' }),
})
type HeldItem = HeldDelivery & { why?: string; banned?: true; database?: HeldDatabase; folder?: string; branch?: HeldBranch }

// What the morning picker (#4561) needs of this mod, bound to the session.
const morningIo = ($: EngineInterface): MorningIo => ({
  sleepDir: async () => (await sleepPaths($)).dir,
  writeWhole: (path, text) => writeWhole($, path, text),
  gh: args => ghAnyAccount($, args),
  itemState: item => namedState($, item),
  repo: () => repoOf($),
  home: async () => (await sleepPaths($)).home,
  commands: raw => readCommands($, raw),
  // A worktree of the session's own repository shares its main working tree, which is how one is told.
  branchOf: async dir => {
    const root = (await repoOf($)).root
    if (root === null) return null
    const there = await $.modkit.branch({ path: dir })
    const here = await $.modkit.branch({ path: root })
    if (!there || !here || 'unreadable' in there || 'unreadable' in here) return null
    return { issues: there.issues, own: there.main === here.main }
  },
  questionAnswered: (dir, n, answer) => recordQuestion($, dir, n, answer),
  questionSettled: (dir, n, answer) => recordQuestion($, dir, n, answer, true),
  leftUnfiled: n => leaveUnfiled($, n),
  his: async () => {
    try {
      const said = (await $.state.get({ plugin: 'picker-manners', key: 'said' } as never)).value as unknown
      const interview = (await $.state.get({ plugin: 'picker-manners', key: 'interview' } as never)).value as unknown
      const lastAnswerAt = (await $.state.get({ plugin: 'picker-manners', key: 'interviewAt' } as never)).value as unknown
      const pasted = (await $.state.get({ plugin: 'picker-manners', key: 'pasted' } as never)).value as unknown
      const carried = await $.state.get({ plugin: 'handoff', key: 'carried' } as never).then(({ value }) => value as unknown, err => ({ missing: msg(err) }))
      return { ...heardOf(said, pasted, carried), interview: interviewRunning(interview, lastAnswerAt, await $.clock.now()) }
    } catch (err) {
      $.ui.log(`scope-modes: whether an interview is running could not be read (${msg(err)}), so every question noted overnight is asked`, { to: 'debug' })
      return { said: [], interview: true }
    }
  },
})

const morningOf = async ($: EngineInterface, night: Night, self: string, held: readonly HeldItem[]): Promise<{ prompt: string; anything: boolean }> => {
  const deliveries = held.filter(h => h.why === undefined && !isRefused(h))
  const settled: string[] = []
  const stillNeeded = async <H extends HeldDelivery>(items: readonly H[]): Promise<H[]> => {
    const out: H[] = []
    for (const h of items) {
      const fact = await heldSettled($, morningIo($), h).catch(() => null)
      if (fact === null) out.push(h)
      else settled.push(`${h.label}: not asked, since ${fact}`)
    }
    return out
  }
  const merges = await stillNeeded(held.filter((h): h is HeldMerge => h.why !== undefined && !isRefused(h)))
  const refused = bannedRows(held)
  const unmarked = await stillNeeded(refused.filter(b => b.database === undefined))
  const banned = refused.filter(b => b.database !== undefined || unmarked.includes(b))
  morningGeneration = night.generation
  let read: ReturnType<typeof proposalsIn> | { unread: string }
  if (night.unread !== undefined) read = { unread: night.unread }
  else if (night.generation === null) read = { issues: [], lessons: [], questions: [], skipped: [], bad: 0 }
  else {
    try {
      const path = notesOf((await sleepPaths($)).home, night.generation)
      read = (await $.fs.exists(path)) ? proposalsIn(await $.fs.read(path)) : { issues: [], lessons: [], questions: [], skipped: [], bad: 0 }
    } catch (err) {
      read = { unread: msg(err) }
    }
  }
  let reportAt: string | undefined
  if (night.generation !== null) {
    const own = await ownReport($, night.generation).catch((err: unknown) => {
      $.ui.log(`scope-modes: where this session's report is could not be read (${msg(err)})`, { to: 'debug' })
      return null
    })
    if (own) reportAt = own
  }
  // The whole night's report, which the session that ended the night reads for Dan (#4613), since
  // he no longer reads it. One that is not there is said, never judged as a night with nothing in it.
  let nightJudge: { path: string } | { unread: string } | undefined
  morningJudge = null
  if (night.generation !== null && night.offers) {
    // Where it is depends on HOME, which a wake must survive not reading: that is said instead.
    try {
      const path = nightReportOf((await sleepPaths($)).home, night.generation)
      reportAt = path
      nightJudge = (await $.fs.exists(path)) ? { path } : { unread: 'it was not written' }
      if ('path' in nightJudge) morningJudge = path
    } catch (err) {
      nightJudge = { unread: msg(err) }
    }
  }
  const reportSaid = { ...(nightJudge ? { judge: nightJudge } : {}), ...(reportAt ? { reportAt } : {}) }
  const needs = night.generation === null ? null : await needsOfNight($, night.generation)
  const needRows = needs === null || 'unread' in needs ? [] : [...needs.look, ...needs.parked]
  const notedRows = 'unread' in read ? [] : [...read.questions, ...read.skipped, ...(read.guarded ?? [])]
  const seats = needRows.length || notedRows.length ? await nightSeats($, self) : null
  const stoppedWaiting = night.offers && night.generation !== null ? await handedUnfinished($, night.generation) : null
  const finishedLate = needs !== null && isFinal(needs) && stoppedWaiting !== null && stoppedWaiting !== self
  if (night.offers && night.generation !== null && needs !== null && !isFinal(needs) && stoppedWaiting === null) await handUnfinished($, night.generation)
  const rows = rowTaker(rowIo($), { generation: night.generation, self, waker: night.offers, seats, whole: finishedLate })
  if (night.offers) await rows.shares()
  const look: string[] = []
  const parked: string[] = []
  for (const r of needRows) {
    if (!(await rows.takes('rows', r))) continue
    const isLook = needs !== null && !('unread' in needs) && needs.look.includes(r)
    const fact = r.settled ?? (isLook ? await githubSettles(morningIo($), r.text) : null)
    if (fact !== null) settled.push(`${r.text}: not asked, since ${fact}`)
    else (isLook ? look : parked).push(r.text)
  }
  const needsSaid = (): Pick<Parameters<typeof morningPrompt>[0], 'look' | 'needsUnread' | 'needsUnfinished' | 'finishedLate'> => {
    if (needs === null) return {}
    if ('unread' in needs) return { needsUnread: { why: needs.unread, withLook: night.offers } }
    return { look, ...(night.offers && !needs.final ? { needsUnfinished: true } : {}), ...(finishedLate ? { finishedLate } : {}) }
  }
  const rowsSaid = async (questions: readonly NightQuestion[], guard: { owed: number; waits: (string | null)[] } = { owed: 0, waits: [] }) => {
    await setMorningRows($, { questions, merges: merges.length, look: needsSaid().look ?? [], parked, banned })
    return { ...(settled.length ? { settled } : {}), ...(guard.owed ? { guardOwed: guard.owed } : {}), ...(guard.waits.length ? { guardWaits: guard.waits } : {}), ...(night.offers && rows.left.length ? { leftToOthers: leftToOthersSaid(rows.left, seats !== null) } : {}) }
  }
  const orphaned = (by: string | null) => by !== self && (by === null || (seats !== null && !seats.some(s => s.id === by)))
  if ('unread' in read) {
    // Notes that cannot be read send the session that ended sleep to the report, for its own
    // repository's proposals and the lessons only (lessons review of #1315).
    const p = { issues: [], lessons: [], unread: read.unread }
    const own = night.offers ? (await repoOf($)).slug : null
    return {
      prompt: morningPrompt({ ...needsSaid(), ...(await rowsSaid([])), ...reportSaid, worker: night.worker, offers: night.offers, held: deliveries, merges, banned, parked, questions: [], ...p, ...(own ? { forRepo: own } : {}) }),
      anything: true,
    }
  }
  const mine = (await repoOf($)).slug
  const keys = new Set<string>([...(mine ? [mine] : []), ...(night.offers ? [UNATTRIBUTED, LESSONS_KEY] : [])])
  const mineAsked: NightQuestion[] = []
  for (const q of read.questions) if (await rows.takes('asks', q)) mineAsked.push(q)
  const skipped: NightQuestion[] = []
  for (const q of read.skipped) if (await rows.takes('asks', q)) skipped.push(q)
  const guardOrphans: { g: GuardedQuestion; key: string }[] = []
  for (const g of read.guarded ?? []) {
    if (!orphaned(g.by)) continue
    guardOrphans.push({ g, key: repoKey(g.repo ?? (g.cwd ? await repoOfFolder($, g.cwd) : null)) })
  }
  const has = (key: string) => (key === LESSONS_KEY ? read.lessons.length > 0 : read.issues.some(i => repoKey(i.repo) === key))
  const claimed = new Set<string>()
  if (night.generation !== null) for (const key of keys) if ((has(key) || guardOrphans.some(o => o.key === key)) && (await claimOffer($, night.generation, key))) claimed.add(key)
  // That guard finds a question for its batch by this session or this repository, so a claimed one
  // about this repository is asked through it here. One about anywhere else it asks only in a
  // session working there, so it is said as waiting, with the folder.
  const guardClaimed = guardOrphans.filter(o => claimed.has(o.key))
  const guard = {
    owed: (read.guarded ?? []).filter(g => g.by === self).length + guardClaimed.filter(o => o.key === mine).length,
    waits: guardClaimed.filter(o => o.key !== mine).map(o => o.g.cwd),
  }
  // Each claimed issue is sorted before it is offered (#1389): one already filed is said, one another
  // open session claimed is left to it, and the rest are claimed one by one for this session.
  const sorted = await sortProposals(
    $,
    read.issues.filter(i => claimed.has(repoKey(i.repo))),
    (night.generation !== null ? nightStart(night.generation) : null) ?? (await $.clock.now()) - BACKLOG_MS,
  )
  const issues = sorted.offer
  const lessons = claimed.has(LESSONS_KEY) ? read.lessons : []
  // Only those still open (#3018): not answered on record, and not about closed or merged work.
  const asked = await stillOpen($, mineAsked, settled)
  const questions = await numberAsked($, asked)
  const kept = await rowsSaid(questions, guard)
  const offers = issues.length > 0 || lessons.length > 0 || sorted.filed.length > 0 || sorted.notFiled.length > 0 || sorted.elsewhere > 0 || (night.offers && ![...keys].some(has))
  const said = needsSaid()
  return {
    prompt: morningPrompt({
      ...said,
      ...kept,
      ...reportSaid,
      parked,
      banned,
      worker: night.worker,
      offers,
      held: deliveries,
      merges,
      questions,
      skipped,
      issues,
      lessons,
      bad: read.bad,
      ...(sorted.filed.length ? { filed: sorted.filed } : {}),
      ...(sorted.notFiled.length ? { notFiled: sorted.notFiled } : {}),
      ...(sorted.elsewhere ? { elsewhere: sorted.elsewhere } : {}),
      ...(sorted.unchecked !== undefined ? { unchecked: sorted.unchecked } : {}),
      ...(mine ? { forRepo: mine } : {}),
    }),
    // A needs file that cannot be read starts a turn only where Needs a look would have been handed
    // over; elsewhere it is said in a morning the session has anyway (a worker always has one).
    // The session that ended the night always has a morning, since it reads the report for Dan (#4613).
    anything: nightJudge !== undefined || night.worker || offers || held.length > 0 || questions.length > 0 || skipped.length > 0 || parked.length > 0 || (said.look?.length ?? 0) > 0 || (night.offers && said.needsUnread !== undefined) || settled.length > 0 || (kept.guardOwed ?? 0) > 0 || guard.waits.length > 0,
  }
}

const nightSeats = async ($: EngineInterface, self: string): Promise<NightSeat[] | null> => {
  try {
    const { open } = await $.sessions.list()
    const parkedWindows = await parkedNow($)
    const seats: NightSeat[] = interactive ? [{ id: self, repo: (await repoOf($)).slug }] : []
    for (const o of open) {
      if (o.sessionId === self || parkedWindows.ids.has(o.sessionId)) continue
      const asksHim = (o.extra?.[MOD] as { isInteractive?: unknown } | undefined)?.isInteractive === true
      if (asksHim) seats.push({ id: o.sessionId, repo: o.repoRoot ? await repoOfFolder($, o.repoRoot) : null })
    }
    return seats
  } catch (err) {
    $.ui.log(`scope-modes: which sessions are open could not be read (${msg(err)}), so the night's rows another session noted are left to it`, { to: 'debug' })
    return interactive ? null : []
  }
}
const offeredDir = async ($: EngineInterface, generation: string) => `${(await sleepPaths($)).dir}/offered/${generation.replace(/[^\w.-]/g, '_')}`
type Claimed = 'linked' | 'own' | 'taken' | { error: string }
const claimNight = async ($: EngineInterface, generation: string, key: string): Promise<Claimed> => {
  const dir = await offeredDir($, generation)
  const self = await $.session.id()
  const linked = await linkInto($, dir, keyFile(key), self)
  return linked === 'taken' && (await $.fs.read(`${dir}/${keyFile(key)}`).catch(() => '')) === self ? 'own' : linked
}
const rowIo = ($: EngineInterface): RowIo => ({
  claim: (generation, key) => claimNight($, generation, key),
  repoOf: dir => repoOfFolder($, dir),
  log: text => $.ui.log(`scope-modes: ${text}`, { to: 'debug' }),
})

// The night's needs file (#1665), or why it cannot be read: one that is not there is said too,
// since every render of the report writes it, so its absence means the report was never rendered
// by a script that writes it.
const needsOfNight = async ($: EngineInterface, generation: string): Promise<NightNeeds | { unread: string }> => {
  try {
    const path = needsFileOf((await sleepPaths($)).home, generation)
    if (!(await $.fs.exists(path))) return { unread: "the night's report has not written it" }
    return needsIn(await $.fs.read(path))
  } catch (err) {
    return { unread: msg(err) }
  }
}

const isFinal = (needs: NightNeeds | { unread: string }): boolean => !('unread' in needs) && needs.final
const handedUnfinished = async ($: EngineInterface, generation: string): Promise<string | null> => {
  try {
    const path = `${await offeredDir($, generation)}/${HANDED_UNFINISHED}`
    return (await $.fs.exists(path)) ? await $.fs.read(path) : null
  } catch (err) {
    $.ui.log(`scope-modes: whether the night's rows were handed over from an unfinished report could not be read (${msg(err)})`, { to: 'debug' })
    return null
  }
}
const handUnfinished = async ($: EngineInterface, generation: string): Promise<Claimed> => {
  const got = await claimNight($, generation, HANDED_UNFINISHED).catch((err: unknown) => ({ error: msg(err) }))
  if (typeof got !== 'string') $.ui.log(`scope-modes: that the night's rows are handed over from an unfinished report could not be noted (${got.error}), so another session may hand them over too`, { to: 'debug' })
  return got
}

let reportWait: { generation: string; minutes: number } | undefined
const onceReportFinished = async ($: EngineInterface, night: Night, self: string): Promise<Night | null> => {
  const { generation } = night
  if (generation === null || isFinal(await needsOfNight($, generation))) return night
  const by = await handedUnfinished($, generation)
  if (by !== null) return by === self ? { ...night, offers: true } : night
  if (reportWait?.generation !== generation) reportWait = { generation, minutes: 0 }
  reportWait.minutes++
  if (reportWait.minutes <= REPORT_WAIT_MINUTES) return null
  if (night.offers || !interactive) return night
  return (await handUnfinished($, generation)) === 'taken' ? night : { ...night, offers: true }
}

const claimOffer = async ($: EngineInterface, generation: string, key: string, fresh = false): Promise<boolean> => {
  const linked = await claimNight($, generation, key)
  if (linked === 'linked') return true
  if (linked === 'own') return !fresh
  if (linked === 'taken') return false
  $.ui.log(`scope-modes: the night's proposals for ${key} could not be claimed (${linked.error}), so they are left in the report for a later session`, { to: 'debug' })
  return false
}

const linkInto = async ($: EngineInterface, dir: string, name: string, text: string): Promise<'linked' | 'taken' | { error: string }> => {
  const tmp = `${dir}/.${name}.${Math.random().toString(36).slice(2, 10)}.tmp`
  try {
    await run($, ['mkdir', '-p', dir])
    await $.fs.write(tmp, text)
    const ln = await run($, ['ln', tmp, `${dir}/${name}`])
    if (ln.exitCode === 0) return 'linked'
    if (/File exists/i.test(ln.stderr)) return 'taken'
    return { error: ln.stderr.trim() || `ln exited ${ln.exitCode}` }
  } catch (err) {
    return { error: msg(err) }
  } finally {
    await run($, ['rm', '-f', tmp])
  }
}

// A proposal's entries by number. An absent folder is no entries; one that cannot be listed throws.
const proposalEntries = async ($: EngineInterface, dir: string): Promise<Record<string, string>> => {
  if (!(await $.fs.exists(dir))) return {}
  const ls = await run($, ['ls', dir])
  if (ls.exitCode !== 0) throw new Error(ls.stderr.trim() || `ls exited ${ls.exitCode}`)
  const out: Record<string, string> = {}
  for (const name of ls.stdout.split('\n').map(s => s.trim()).filter(s => /^\d+$/.test(s))) out[name] = await $.fs.read(`${dir}/${name}`)
  return out
}

// The sessions open now, or null when the registry cannot be read: then only a claim's age frees it.
const openSessions = async ($: EngineInterface): Promise<Set<string> | null> => {
  try {
    return new Set((await $.sessions.list()).open.map(o => o.sessionId))
  } catch (err) {
    $.ui.log(`scope-modes: which sessions are open could not be read (${msg(err)}), so another session's claim on a proposal holds until it is a day old`, { to: 'debug' })
    return null
  }
}

// One entry added at the next free number, judged again after a lost race, so two writers never
// share a number. Returns the state the proposal was in when the entry went in, or why it did not.
const addEntry = async (
  $: EngineInterface,
  dir: string,
  open: Set<string> | null,
  entry: (now: number, self: string) => string,
  stopAt: (s: ProposalState) => boolean,
): Promise<{ added: true; before: ProposalState } | { added: false; state: ProposalState } | { error: string }> => {
  const self = await $.session.id()
  for (let attempt = 0; attempt < 5; attempt++) {
    let state: ProposalState
    try {
      state = judgeProposal(await proposalEntries($, dir), self, open, await $.clock.now())
    } catch (err) {
      return { error: msg(err) }
    }
    if (stopAt(state)) return { added: false, state }
    const next = 'next' in state ? state.next : 1
    const linked = await linkInto($, dir, String(next), entry(await $.clock.now(), self))
    if (linked === 'linked') return { added: true, before: state }
    if (linked !== 'taken') return linked
  }
  return { error: 'another session kept writing to this proposal first' }
}

const MILESTONE_CANDIDATES = (home: string) => `${home}/.claude/skills/milestone/milestone-candidates.sh`
const DAY_MS = 24 * 60 * MIN

// Whether GitHub already holds a proposal, by the end of turn review's own duplicate check
// (milestone-candidates.sh, its CLOSE-MATCH, never a second matcher here: L370), over the issues open
// now and those closed since the day before the night it came from: it can only have been filed
// after it was proposed, so nothing closed earlier can be its filing, and the day before covers a
// night that began on the previous date in UTC.
const filedOnGitHub = async ($: EngineInterface, repo: string, title: string, since: number): Promise<{ number: number } | null | { error: string }> => {
  const home = (await sleepPaths($)).home
  const r = await run($, ['bash', MILESTONE_CANDIDATES(home), repo, '--like', title, '--closed-since', new Date(since - DAY_MS).toISOString().slice(0, 10)], 90_000)
  if (r.exitCode === 1) return null
  if (r.exitCode !== 0) return { error: (r.stderr.trim() || r.stdout.trim()).split('\n')[0] || `milestone-candidates.sh exited ${r.exitCode}` }
  const m = closeMatchIn(r.stdout)
  return m ? { number: m.number } : null
}

type SortedProposals = { offer: ProposedIssue[]; filed: FiledProposal[]; notFiled: NotFiled[]; elsewhere: number; unchecked?: string }

const sortProposals = async ($: EngineInterface, issues: readonly ProposedIssue[], since: number): Promise<SortedProposals> => {
  const out: SortedProposals = { offer: [], filed: [], notFiled: [], elsewhere: 0 }
  if (!issues.length) return out
  const sleep = (await sleepPaths($)).dir
  const open = await openSessions($)
  // One proposal written twice (by two nights, or twice in one) is one proposal.
  const seen = new Set<string>()
  type Sorted = { issue: ProposedIssue; dir: string | null; to: 'offer' | 'elsewhere' | 'declined' | 'unfiled'; why?: string } | { issue: ProposedIssue; filed: FiledProposal }
  const each = await Promise.all(
    issues.map(async (issue): Promise<Sorted | null> => {
      const dir = proposalPath(sleep, issue.repo, issue.title)
      if (dir === null) return { issue, dir, to: 'offer' }
      if (seen.has(dir)) return null
      seen.add(dir)
      const self = await $.session.id()
      let state: ProposalState
      try {
        state = judgeProposal(await proposalEntries($, dir), self, open, await $.clock.now())
      } catch (err) {
        $.ui.log(`scope-modes: whether "${issue.title}" was already offered or filed could not be read (${msg(err)}), so it is offered`, { to: 'debug' })
        return { issue, dir, to: 'offer' }
      }
      const settled = (s: ProposalState): Sorted | null =>
        s.state === 'filed' ? { issue, filed: { issue, number: s.number, url: s.url } } : s.state === 'declined' || s.state === 'unfiled' ? { issue, dir, to: s.state } : s.state === 'held' ? { issue, dir, to: 'elsewhere' } : null
      const now = settled(state)
      if (now) return now
      if (state.state === 'mine') return { issue, dir, to: 'offer' }
      let why: string | undefined
      if (issue.repo && issue.title) {
        const found = await filedOnGitHub($, repoKey(issue.repo), issue.title, since)
        if (found && 'error' in found) why = found.error
        // A close match only resembles, and milestone-candidates.sh rules on nothing (lessons review):
        // it is shown with its number, for Dan to correct, and never recorded as filed, so a wrong
        // one hides nothing for good and never refuses a filing he asks for. A later night proposing
        // it again is checked again.
        else if (found) return { issue, filed: { issue, number: found.number, url: null } }
      }
      const r = await addEntry($, dir, open, (at, by) => claimEntry(by, at), s => s.state !== 'free')
      if ('error' in r) $.ui.log(`scope-modes: "${issue.title}" could not be claimed before it is offered (${r.error}); filing claims it again`, { to: 'debug' })
      else if (!r.added) {
        const raced = settled(r.state)
        if (raced) return raced
      }
      return { issue, dir, to: 'offer', ...(why !== undefined ? { why } : {}) }
    }),
  )
  for (const e of each) {
    if (e === null) continue
    if ('filed' in e) out.filed.push(e.filed)
    else if (e.to === 'elsewhere') out.elsewhere++
    else if (e.to !== 'offer') out.notFiled.push({ issue: e.issue, by: e.to === 'declined' ? 'Dan' : 'a session' })
    else {
      out.offer.push({ ...e.issue, n: numberOffered(e.dir) })
      if (e.why !== undefined && out.unchecked === undefined) out.unchecked = e.why
    }
  }
  return out
}

const offeredByNumber = new Map<string, string>()
let proposalsNumbered = 0
const numberOffered = (dir: string | null): string => {
  const had = dir === null ? undefined : [...offeredByNumber].find(([, at]) => at === dir)?.[0]
  if (had !== undefined) return had
  const n = `1.${++proposalsNumbered}`
  if (dir !== null) offeredByNumber.set(n, dir)
  return n
}

const leaveUnfiled = async ($: EngineInterface, n: string): Promise<string | null> => {
  const dir = offeredByNumber.get(n)
  if (dir === undefined) return 'no proposed issue is held under that number (it may have been offered with no title, or before the mods were reloaded)'
  const r = await addEntry($, dir, null, (at, by) => unfiledEntry(by, at), s => s.state === 'filed' || s.state === 'declined' || s.state === 'unfiled')
  if ('error' in r) return r.error
  return !r.added && r.state.state === 'filed' ? FILED_ALREADY : null
}

// ---- #3018: an overnight question is offered only while it is still open (decided in settled.ts) ----

// Where a question's answer is kept: the answered folder the before bed round keeps its answers in.
const answeredQuestionPath = (dir: string, repo: string | null, q: NightQuestion) => `${dir}/answered/${settledKey(repo, q)}.json`

// What GitHub says of one issue or pull request a question names. A pull request's number reads as
// an issue in gh issue view, and a merged one is closed there. Any failure is a check not made.
const namedState = async ($: EngineInterface, item: Named): Promise<ItemState> => {
  const r = await ghAnyAccount($, ['issue', 'view', String(item.number), '--repo', item.repo, '--json', 'state'])
  if (!('stdout' in r)) return { state: 'unchecked', why: ghSaid(r.failures.find(f => !notFoundOnGitHub(f)) ?? (r.failures[0] as GhRun)) }
  let state: string
  try {
    state = String((JSON.parse(r.stdout) as { state?: unknown }).state ?? '').toUpperCase()
  } catch {
    return { state: 'unchecked', why: "GitHub's answer was not JSON" }
  }
  if (state === 'OPEN') return { state: 'open' }
  if (state === 'CLOSED' || state === 'MERGED') return { state: 'closed' }
  return { state: 'unchecked', why: `GitHub gave its state as "${state}"` }
}

const repoOfFolder = async ($: EngineInterface, dir: string): Promise<string | null> => {
  const here = await folderRepo($, dir)
  const main = mainFolderOf(dir)
  return here ?? (main === dir ? null : folderRepo($, main))
}
const placedQuestion = async ($: EngineInterface, q: NightQuestion, known?: string | null): Promise<{ repo: string | null; asked: AnswerAsk; unread: string[] }> => {
  const repo = known !== undefined ? known : (q.repo ?? (q.cwd ? await repoOfFolder($, q.cwd) : null))
  const links: Named[] = []
  const unread: string[] = []
  for (const link of questionLinks(q.text)) {
    const number = linkNumber(link)
    if (number === null) continue
    try {
      const named = await $.modkit.linkRepo({ link })
      if (named) links.push({ repo: named, number })
    } catch (err) {
      unread.push(`which repository ${link} names could not be read: ${msg(err)}`)
    }
  }
  return { repo, asked: { key: settledKey(repo, q), repo, issue: q.issue, text: q.text, at: q.at ?? null, named: namedItems(q, repo, links) }, unread }
}
const stillOpen = async ($: EngineInterface, qs: readonly NightQuestion[], settled: string[]): Promise<{ q: NightQuestion; repo: string | null }[]> => {
  const reader = answersRead($, (await sleepPaths($)).dir)
  const out: { q: NightQuestion; repo: string | null }[] = []
  for (const q of distinctQuestions(qs)) {
    const { repo, asked, unread } = await placedQuestion($, q)
    const v = await reader.answered(asked)
    if (!('open' in v)) {
      settled.push(`${q.text}: not asked, since ${'his' in v ? answeredSaid(v.his) : sessionSaid(v)}`)
      continue
    }
    const judged = judgeNamed(
      await Promise.all(
        asked.named.map(async item => {
          const facts = await reader.issue(item)
          return { item, state: 'unread' in facts ? ({ state: 'unchecked', why: facts.unread } as const) : facts.state }
        }),
      ),
    )
    if (judged.settled && unread.length === 0) {
      settled.push(`${q.text}: not asked, since everything it names is closed or merged`)
      continue
    }
    const why = [...unread, ...v.unchecked, ...(!judged.settled && judged.unchecked ? [judged.unchecked] : v.unread.map(unreadSaid))].join('; ')
    out.push({ q: why ? { ...q, unchecked: why } : q, repo })
  }
  return out
}

const answeredSince = async ($: EngineInterface, asks: ReadonlyMap<string, Numbered>): Promise<{ his: Map<string, DansAnswer>; unchecked: string[] }> => {
  const his = new Map<string, DansAnswer>()
  const unchecked: string[] = []
  if (!asks.size) return { his, unchecked }
  const reader = answersRead($, (await sleepPaths($)).dir)
  for (const [n, a] of asks) {
    const { asked, unread } = await placedQuestion($, a.q, a.repo)
    const v = await reader.answered(asked)
    if ('his' in v) his.set(n, v.his)
    else if ('open' in v) unchecked.push(...[...unread, ...v.unchecked, ...v.unread.map(unreadSaid)].map(why => `${n} is asked, though you may have answered it already: ${why}.`))
  }
  return { his, unchecked }
}
const answeredBeforeAsking = async ($: EngineInterface, input: Record<string, unknown>, own: KeptMorning | undefined): Promise<string | undefined> => {
  const asks = own ? await questionsOf($, own.rows) : await numberedIn($, input.questions)
  let checked: Awaited<ReturnType<typeof answeredSince>>
  try {
    checked = await answeredSince($, asks)
  } catch (err) {
    checked = { his: new Map(), unchecked: [`Whether you already answered ${andList([...asks.keys()])} could not be checked (${msg(err)}), so it is asked.`] }
  }
  for (const line of new Set(checked.unchecked)) $.ui.log(line)
  if (!checked.his.size) return undefined
  const said = [...checked.his].map(([n, his]) => `${n} ("${asks.get(n)?.q.text ?? ''}") is not asked, since ${answeredSaid(his)}`)
  for (const line of said) $.ui.log(`${line}.`)
  const next = own ? await withoutAnswered($, own, [...checked.his.keys()]) : ''
  if (!own) for (const n of checked.his.keys()) await answeredAlone($, n)
  const left = own ? [] : [...asks.keys()].filter(n => !checked.his.has(n))
  return `Not asked: ${said.join('; ')}. Go by his answer, and do not ask ${checked.his.size === 1 ? 'it' : 'them'} again.${left.length ? ` Ask ${andList(left)} in a picker without ${checked.his.size === 1 ? 'it' : 'them'}.` : ''}${next ? ` ${next}` : ''}`
}

const noteAnswered = async ($: EngineInterface, input: Record<string, unknown>, result: { result?: unknown }): Promise<Answered> => {
  const told: string[] = []
  const handed: string[] = []
  const answers = (result.result as { answers?: unknown } | undefined)?.answers
  const { given, asksIt, unread } = await numbersGiven($)
  const found = answeredIn(input.questions, answers, asksIt)
  const why = (n: string): string => {
    const had = given.get(n)
    if (had) return `its words are not those of the question this session numbered ${n} ("${had.q.text}")`
    return unread === null ? 'this session numbered none so' : `the rows this session's morning holds could not be read (${unread})`
  }
  for (const { n, answer } of given.size || unread !== null ? unmatchedIn(input.questions, answers, asksIt) : []) {
    told.push(notMatched(n, answer))
    handed.push(`${n} is recorded for no question: ${why(n)}. His answer is "${answer}": go by it now, and a later morning may offer that question again.`)
  }
  for (const { n, answer } of found) {
    const recorded = await recordQuestion($, (await sleepPaths($)).dir, n, answer)
    told.push(...(recorded.told ?? []))
    handed.push(...recorded.said, ...(!recorded.kept && recorded.again !== undefined ? [recorded.again] : []))
    if (recorded.kept) await answeredAlone($, n)
  }
  return { told, handed }
}

const recordQuestion = async ($: EngineInterface, dir: string, n: string, answer: string, settled = false): Promise<Recorded> => {
  const a = await questionNumbered($, n)
  if (!a) return { told: [notMatched(n, answer)], said: [`${n} is recorded for no question: this session's mods were reloaded since it gave that number. "${answer}" stands here only, so a later morning may offer that question again.`], kept: true }
  const by = await $.session.id()
  if (a.repo !== null && a.q.issue !== null) return postMorningAnswer($, dir, n, a.repo, a.q.issue, a.q, answer, by, settled)
  const record = { repo: a.repo, issue: a.q.issue, text: a.q.text, answer, at: await $.clock.now(), by, ...(settled ? { how: 'settled' } : {}) }
  const path = answeredQuestionPath(dir, a.repo, a.q)
  if (settled) {
    const had = await whoAnswered($, path)
    if (had === 'dan') return { said: [`Dan answered ${n} himself, so what this session settled is not recorded: go by his answer, kept at ${path}.`], kept: true, overruled: true }
    if (typeof had === 'object' && 'settledBy' in had) {
      if (had.settledBy !== by) return { said: [`Another session settled ${n} first, as "${had.answer}", so what this session settled is not recorded: go by that.`], kept: true, overruled: true }
    } else if (typeof had === 'object') return { said: [`Whether Dan answered ${n} himself could not be read (${had.unread}), so what this session settled is not recorded: read ${path}, then name row ${n} to this tool again.`], kept: false }
  }
  const failed = await writeWhole($, path, `${JSON.stringify(record)}\n`)
  if (!failed) return { told: [`Your answer to ${n} is recorded: "${answer}".`], said: [], kept: true }
  if (settled) return { said: [`What this session settled for ${n} could not be recorded (${failed}): name row ${n} to this tool again.`], kept: false }
  return { told: [`Your answer to ${n}, "${answer}", could not be recorded (${failed}), so a later morning may ask it again.`], said: [`Dan's answer to ${n}, "${answer}", could not be recorded (${failed}). Go by it now; a later morning may offer the question again.`], kept: true }
}

const whoAnswered = async ($: EngineInterface, path: string): Promise<'dan' | 'nobody' | { settledBy: string; answer: string } | { unread: string }> => {
  try {
    if (!(await $.fs.exists(path))) return 'nobody'
    const had = JSON.parse(await $.fs.read(path)) as { how?: unknown; by?: unknown; answer?: unknown }
    return had.how === 'settled' ? { settledBy: String(had.by), answer: String(had.answer) } : 'dan'
  } catch (err) {
    return { unread: msg(err) }
  }
}
const hisAnswerLanded = async ($: EngineInterface, path: string): Promise<boolean> => (await whoAnswered($, path)) === 'dan'
const postMorningAnswer = async ($: EngineInterface, dir: string, n: string, repo: string, issue: number, q: NightQuestion, answer: string, by: string, settled = false): Promise<Recorded> => {
  const his = settled ? 'What this session settled for' : "Dan's answer to"
  const yours = settled ? 'What the session settled for you on' : 'Your answer on'
  const where = `${repo}#${issue}`
  const claims = `${dir}/morning-posts`
  const hisClaim = settledKey(repo, q)
  const name = settled ? `${hisClaim}-settled` : hisClaim
  const failed = (why: string): Recorded => {
    const what = `${yours} ${where}, "${q.text}" ("${answer}"), could not be posted (${why}), so it is not recorded`
    $.ui.toast(settled ? `${what}, and the session tries again.` : `${what} as answered and is asked again.`)
    if (settled) return { said: [`${what}: name row ${n} to this tool again.`], kept: false }
    const again = q.options?.length === 2 ? `Call ${MORNING_TOOL} again with row ${n}, and ask with the input it hands back.` : `Ask ${n} again in its own AskUserQuestion picker, its question opening with exactly these words, since his answer is recorded only for them: "${n} ${q.text}".`
    return { told: [`${what} as answered and is asked again.`], said: [`${what} as answered and is asked again.`], again, kept: false }
  }
  if (settled) {
    const had = await whoAnswered($, answeredQuestionPath(dir, repo, q))
    if (had === 'dan') return { said: [`Dan answered ${n} himself, so what this session settled is not posted on ${where}: go by his answer there.`], kept: true, overruled: true }
    if (typeof had === 'object' && 'unread' in had) return failed(`whether Dan answered it himself could not be read: ${had.unread}`)
    const begun = await $.fs.exists(`${claims}/${hisClaim}`).catch((err: unknown) => ({ unread: msg(err) }))
    if (typeof begun !== 'boolean') return failed(`whether Dan answered it himself could not be read: ${begun.unread}`)
    if (begun) return { said: [`A session began posting Dan's own answer to ${n} on ${where}, and no record says his answer landed, so what this session settled is not posted. Check ${where}. Where his decision is there, go by it: nothing more is needed. Where it is not, the post may still be under way: name row ${n} to this tool again in a minute, and if this comes back with his decision still not there, remove ${claims}/${hisClaim} and name the row once more.`], kept: false }
  }
  const linked = await linkInto($, claims, name, by)
  if (linked === 'taken') {
    const holder = await $.fs.read(`${claims}/${name}`).catch((err: unknown) => ({ unread: msg(err) }))
    const who = typeof holder !== 'string' ? `a session that could not be read (${holder.unread})` : holder === by ? 'this session' : 'another session'
    const record = answeredQuestionPath(dir, repo, q)
    const landed = settled ? await $.fs.exists(record).catch(() => false) : await hisAnswerLanded($, record)
    const others = settled && holder !== by
    const said = landed
      ? `${his} ${n} is posted on ${where} already, by ${who}, so it is not posted again here.${others ? ' Go by what is posted there.' : ''}`
      : `${his} ${n} was claimed for posting on ${where} by ${who}, and no record says the post landed (it may still be under way, or have stopped), so it is not posted again here. Check ${where} for the decision.`
    const told = `Your answer to ${n} is ${landed ? `posted on ${where} already, by ${who}` : `claimed for posting on ${where} by ${who}, with no record yet that it landed`}, so it is not posted again here.`
    return { told: [told], said: [said], kept: true, ...(others ? { overruled: true as const } : {}) }
  }
  if (linked !== 'linked') return failed(`the claim that keeps two sessions from posting it could not be written: ${linked.error}`)
  const p = await postAnswer($, dir, repo, issue, q.text, answer, { by, settled })
  if ('failed' in p) {
    const rm = await run($, ['rm', '-f', `${claims}/${name}`])
    return failed(rm.exitCode === 0 ? p.failed : `${p.failed}; its claim could not be taken away either (${rm.stderr.trim() || `rm exited ${rm.exitCode}`}), so it is not posted when asked again until ${claims}/${name} is removed`)
  }
  const off = await checkOff($, repo, issue, q.text, answer, undefined, settled)
  const out = [`${his} ${n} ("${answer}") is posted on ${where} as ${settled ? 'settled without asking him' : 'his dated decision'}${off ? '' : ' and checked off in its Open questions'} by sleep mode: never post it again, and never pass it to another session.`]
  const notes: string[] = []
  if (off) {
    const s = `${yours} ${where} is posted, but it could not be checked off in its Open questions (${off}), so the issue still shows it open.`
    $.ui.toast(s)
    notes.push(s)
  }
  if (p.unkept) notes.push(`${yours} ${where} is posted, but the record that it was could not be kept (${p.unkept}), so a later morning may offer it again; it is not posted a second time.`)
  return { told: [`Your answer to ${n} ("${answer}") is posted on ${where}${off ? '' : ' and checked off in its Open questions'}.`, ...notes], said: [...out, ...notes], kept: true }
}

// When the night a generation names began (its leading time), or null for one named by no time.
const nightStart = (generation: string): number | null => {
  const at = Number(/^(\d+)-/.exec(generation)?.[1])
  return Number.isFinite(at) ? at : null
}

// Before a `gh issue create` whose title is an overnight proposal's (#1389): filed already, or held
// by another open session, it is refused, saying where it is; otherwise this session claims it, so
// a second session filing it at the same moment is refused, and `dir` is where it is recorded filed
// once gh says it was made. A call that names no proposal, or cannot be read, is left alone.
const proposalFiling = async ($: EngineInterface, raw: string): Promise<{ dir: string } | { deny: string } | null> => {
  let cmds: Cmd[]
  try {
    cmds = await readCommands($, raw)
  } catch (err) {
    $.ui.log(`scope-modes: a gh issue create could not be read for an overnight proposal (${msg(err)}), so it runs unclaimed`, { to: 'debug' })
    return null
  }
  const gh = cmds.find(c => c.gh?.sub === 'issue' && c.gh.act === 'create')?.gh
  if (!gh || gh.unreadable) return null
  const title = gh.flags.filter(f => f.name === '--title' || f.name === '-t').pop()?.value
  if (typeof title !== 'string') return null
  const repo = gh.named === undefined ? ((await $.env.get('GH_REPO')) || (await repoOf($)).slug) : gh.named
  if (!repo) return null
  const dir = proposalPath((await sleepPaths($)).dir, repo, title)
  if (dir === null || !(await $.fs.exists(dir))) return null
  const r = await addEntry($, dir, await openSessions($), (now, by) => claimEntry(by, now), s => s.state !== 'free')
  if ('error' in r) {
    $.ui.log(`scope-modes: the overnight proposal "${title}" could not be claimed before filing (${r.error}), so it is filed unclaimed`, { to: 'debug' })
    return { dir }
  }
  if (r.added) return { dir }
  const s = r.state
  if (s.state === 'filed')
    return { deny: `Not filed: this overnight proposal is already filed as ${s.url ?? `${repo}#${s.number ?? '?'}`}. Tell Dan in one line, and do not file it again.` }
  if (s.state === 'held')
    return { deny: 'Not filed: another open session has taken up this overnight proposal, so it is filed from there or left, never twice. Tell Dan in one line.' }
  return { dir }
}

const noteProposalFiled = async ($: EngineInterface, dir: string, result: { text?: string }) => {
  const made = issueLinkIn(String(result.text ?? ''))
  // A link mod-kit's one link reader does not read as a repository's is no issue made (L613).
  if (!made || !(await $.modkit.linkRepo({ link: made.url }).catch(() => null))) return
  const r = await addEntry($, dir, null, (now, by) => filedEntry(by, now, { url: made.url, number: made.number }), s => s.state === 'filed')
  if ('error' in r) $.ui.log(`scope-modes: ${made.url} was filed from an overnight proposal but could not be recorded (${r.error}); a later morning's check against GitHub still finds it`, { to: 'debug' })
}

const BACKLOG_MS = 14 * 24 * 60 * MIN
const REST_MS = 24 * 60 * MIN
const LOOKS_FOR_SHARING = REPORT_WAIT_MINUTES + 5
let backlogChecked = false
let backlogLooks = 0
const offerBacklog = async ($: EngineInterface, reading: SessionReading) => {
  if (backlogChecked || reading.state === 'asleep' || reading.state === 'awake-here' || reading.state === 'unreadable') return
  if (morningInFlight || askingMorning) return
  backlogChecked = true
  let owesItsMorning = true
  try {
    owesItsMorning = (await nightNow($)) !== null
  } finally {
    backlogChecked = !owesItsMorning
  }
  if (owesItsMorning) return
  if ((await lookBack($)) === 'not shared yet' && ++backlogLooks < LOOKS_FOR_SHARING) backlogChecked = false
}
const lookBack = async ($: EngineInterface): Promise<'done' | 'not shared yet'> => {
  const mine = (await repoOf($)).slug
  if (!mine) return 'done'
  const p = await sleepPaths($)
  const ls = await run($, ['ls', p.notes])
  if (ls.exitCode !== 0) return 'done'
  const now = await $.clock.now()
  const claimedIssues: ProposedIssue[] = []
  const questions: NightQuestion[] = []
  // When the oldest night offered here began, for the duplicate check's closed issues (#1389).
  let since = now
  let bad = 0
  const nights = ls.stdout.split('\n').map(s => s.trim()).filter(s => s.endsWith('.jsonl'))
  const startOf = (name: string) => Number(/^(\d+)-/.exec(name.slice(0, -'.jsonl'.length))?.[1])
  // The latest /sleep's night (#4377): a question Dan skipped at its bedtime waits for his next
  // /sleep, so it is offered from no night; one skipped at an earlier bedtime has had its /sleep since.
  const latest = Math.max(-Infinity, ...nights.map(startOf).filter(Number.isFinite))
  const self = await $.session.id()
  let seats: NightSeat[] | null | undefined
  const holdsRows = await holdsNumbered($)
  const look: string[] = []
  const parked: string[] = []
  const settled: string[] = []
  const quiet: NightQuestion[] = []
  const quietMine: NightQuestion[] = []
  const needsUnread: UnreadNight[] = []
  const nowhere = new Set<string>()
  const reports = new Set<string>()
  const wasShared = async (generation: string) => $.fs.exists(`${await offeredDir($, generation)}/${SPLIT_BY_REPOSITORY}`).catch(() => false)
  const newest = nights.find(name => startOf(name) === latest && now - latest <= REST_MS)
  const found = newest !== undefined && !(await wasShared(newest.slice(0, -'.jsonl'.length))) ? 'not shared yet' : 'done'
  const keepsRowsBack = found === 'not shared yet' && backlogLooks + 1 < LOOKS_FOR_SHARING
  for (const name of nights) {
    const generation = name.slice(0, -'.jsonl'.length)
    const at = startOf(name)
    if (!Number.isFinite(at) || now - at > BACKLOG_MS) continue
    let notes: string
    try {
      notes = await $.fs.read(`${p.notes}/${name}`)
    } catch (err) {
      $.ui.log(`scope-modes: an earlier night's notes could not be read (${msg(err)}), so any proposal for ${mine} in them waits in its report`, { to: 'debug' })
      continue
    }
    const read = proposalsIn(notes)
    // Lines that could not be read may hide one of this repository's, so they are counted and said
    // with what is offered, and logged where nothing is (lessons review).
    if (read.bad) {
      bad += read.bad
      $.ui.log(`scope-modes: ${read.bad} line(s) of an earlier night's notes could not be read, so a proposal for ${mine} may be missing; that night's report counts them`, { to: 'debug' })
    }
    const mineHere = read.issues.filter(i => repoKey(i.repo) === mine)
    const offered = await offeredDir($, generation)
    const wasSplit = await wasShared(generation)
    const askedBefore = !wasSplit && (await $.fs.exists(`${offered}/${keyFile(mine)}`).catch(() => false))
    const asks = [...read.questions, ...(at === latest ? [] : read.skipped.map(unskipped))]
    if (seats === undefined) seats = await nightSeats($, self)
    if (seats && !askedBefore) {
      const rows = rowTaker(rowIo($), { generation, self, waker: false, seats, later: { repo: mine, rest: now - at > REST_MS } })
      for (const q of asks) if (await rows.takes('asks', q)) questions.push(q)
      const needs = !wasSplit || holdsRows || keepsRowsBack ? null : await needsOfNight($, generation)
      if (needs !== null && 'unread' in needs) {
        const said = await claimNight($, generation, unreadRowsKey(mine))
        if (said !== 'taken' && said !== 'own') needsUnread.push({ why: needs.unread, report: nightReportOf(p.home, generation) })
        $.ui.log(`scope-modes: the rows of an earlier night's report could not be read (${needs.unread}), so any about ${mine} wait in it`, { to: 'debug' })
      } else if (needs !== null)
        for (const r of [...needs.look, ...needs.parked]) {
          if (!(await rows.takes('rows', r))) continue
          const isLook = needs.look.includes(r)
          const fact = r.settled ?? (isLook ? await githubSettles(morningIo($), r.text) : null)
          if (fact !== null) settled.push(`${r.text}: not asked, since ${fact}`)
          else (isLook ? look : parked).push(r.text)
        }
      for (const r of rows.taken) if (r.repo === null) nowhere.add(r.text)
      if (rows.taken.length) reports.add(nightReportOf(p.home, generation))
    }
    if (at === latest) quiet.push(...read.skipped)
    if (at === latest) for (const q of read.skipped) if ((q.by === null || (seats && !seats.some(seat => seat.id === q.by))) && repoKey(q.repo) === mine) quietMine.push(q)
    if (mineHere.length && (await claimOffer($, generation, mine, true))) {
      claimedIssues.push(...mineHere)
      reports.add(nightReportOf(p.home, generation))
      since = Math.min(since, at)
    }
  }
  const sorted = await sortProposals($, claimedIssues, since)
  const issues = sorted.offer
  const asked = await stillOpen($, withoutQuiet(questions, quiet), settled)
  const stillAsked = await numberAsked($, asked)
  const rowsHere = look.length + parked.length
  if (stillAsked.length || rowsHere) await addMorningQuestions($, stillAsked, { look, parked })
  const sayWithoutPrompt = () => {
    for (const s of settled) $.ui.log(`From an earlier night, ${s}.`)
    if (needsUnread.length) $.ui.log(rowsUnreadTold(mine, needsUnread))
  }
  if (!issues.length && !stillAsked.length && !rowsHere && !sorted.filed.length && !sorted.notFiled.length) {
    sayWithoutPrompt()
    return found
  }
  const aboutNone = [...stillAsked.map(q => q.text), ...look, ...parked].some(text => nowhere.has(text))
  const lead =
    issues.length || stillAsked.length || rowsHere
      ? `${rowsHere ? "Proposals, questions and rows of the night's report" : 'Proposals and questions'} for ${mine}${aboutNone ? ', and about no one repository,' : ''} from an earlier night: no session had taken them up when this one looked, so take them up now, as below.`
      : `Proposals for ${mine} from an earlier night, which no session had taken up when this one looked, turn out to be filed, or left unfiled, already.`
  const unreadRows = needsUnread.length ? ` ${rowsUnreadSaid(mine, needsUnread)}` : ''
  try {
    await whileHeld(heldBy($, 'earlier night', "the prompt offering an earlier night's proposals"), () => $.prompt.submit({
      text: morningPrompt({
        worker: false,
        offers: issues.length > 0 || sorted.filed.length > 0 || sorted.notFiled.length > 0,
        issues,
        lessons: [],
        questions: stillAsked,
        look,
        parked,
        ...(settled.length ? { settled } : {}),
        ...(quietMine.length ? { skipped: quietMine } : {}),
        lead: `${lead}${unreadRows}`,
        forRepo: mine,
        ...(sorted.filed.length ? { filed: sorted.filed } : {}),
        ...(sorted.notFiled.length ? { notFiled: sorted.notFiled } : {}),
        ...(sorted.elsewhere ? { elsewhere: sorted.elsewhere } : {}),
        ...(sorted.unchecked !== undefined ? { unchecked: sorted.unchecked } : {}),
        ...(bad ? { bad } : {}),
      }),
    }))
  } catch (err) {
    const told = notOfferedTold(mine, msg(err), { proposals: issues.map(i => i.title ?? i.text), questions: stillAsked.map(q => q.text), rows: [...look, ...parked], reports: [...reports] })
    if (told === null) $.ui.log(`scope-modes: which of ${mine}'s proposals from an earlier night are filed or left unfiled could not be said (${msg(err)})`, { to: 'debug' })
    else $.ui.log(told)
    sayWithoutPrompt()
  }
  return found
}

// ---- What a session held while asleep (#1284): its decisions are in hooks/nightheld.ts ----

const wakeHeldOf = async ($: EngineInterface): Promise<HeldItem[]> => (await $.state.get(wakeHeldRef)).value ?? []
// What the waking session's own morning turn carries, while it has not gone in, so the minute does
// not put the morning to Dan too and only what it carried is cleared once it does; with the night's
// generation, so the morning is recorded as put by the night it was about (#1383).
let morningInFlight: { generation: string | null; held: HeldItem[] } | null = null
// One asking at a time: a minute's prompt that has not gone in yet is not asked again beside it.
let askingMorning = false
const putHereRef = { plugin: 'scope-modes', key: 'hereDelivered' } as const
let putHere: PutHere | null | undefined
let hereInFlight: PutHere | null = null
const heldForMorning = async ($: EngineInterface, generation: string | null): Promise<HeldItem[]> => {
  const held = [...(await heldList($))]
  let put: PutHere | null = null
  try {
    if (putHere === undefined) putHere = (await $.state.get(putHereRef)).value ?? null
    put = putHere
  } catch (err) {
    $.ui.log(`scope-modes: what /wake-here already put to Dan could not be read from this session's state (${msg(err)}), so its held list is taken whole`, { to: 'debug' })
  }
  const left = notPutHere(put, generation, held)
  if (left.length !== held.length)
    await changeHeld($, h => notPutHere(put, generation, h)).catch(err => $.ui.log(`scope-modes: what /wake-here already put to Dan could not be cleared from this session's held list (${msg(err)})`, { to: 'debug' }))
  return notPutHere(hereInFlight, generation, left)
}
const putHeldHere = async ($: EngineInterface, generation: string): Promise<number> => {
  const held = await heldForMorning($, generation)
  if (!held.length) return 0
  const carried: PutHere = { generation, calls: held.map(h => h.call) }
  const prompt = herePrompt(held)
  const { merges, banned } = hereRows(held)
  hereInFlight = carried
  $.clock.after(0, () => {
    watchMorningPickers(prompt)
    void whileHeld(heldBy($, 'morning', 'the prompt taking up what this session held overnight'), async () => {
      await setMorningRows($, { questions: [], merges: merges.length, look: [], parked: [], banned })
      return $.prompt.submit({ text: prompt })
    })
      .then(
        async () => {
          putHere = { generation, calls: [...(putHere?.generation === generation ? putHere.calls : []), ...carried.calls] }
          await $.state.set(putHereRef, putHere).catch(err => $.ui.log(`scope-modes: what /wake-here put to Dan could not be recorded (${msg(err)}), so a reload may put it to him again`, { to: 'debug' }))
          await changeHeld($, h => without(h, held)).catch(err => $.ui.log(`scope-modes: what /wake-here put to Dan could not be cleared from this session's held list (${msg(err)})`, { to: 'debug' }))
        },
        async err => {
          morningPickers = undefined
          await $.ui.toast(hereUndelivered(msg(err)))
        },
      )
      .catch(err => $.ui.log(`scope-modes: the turn putting to Dan what this session held could not be settled (${msg(err)})`, { to: 'debug' }))
      .finally(() => {
        if (hereInFlight === carried) hereInFlight = null
      })
  })
  return held.length
}
// This session's morning turn, its pickers counted while it runs (#1285): one left unanswered, or a
// turn that ended other than by answering, has the unanswered ones asked again with Dan's next
// message here, by this mod (lessons review: a rule only in the prompt is a hope, L27).
// `judge` is the whole night's report the turn must read for Dan (#4613), and `judged` whether a Read
// of it came back without an error in the turn.
let morningPickers: { turnId?: string; answered: number; unanswered: number; asks: boolean; judge?: string; judged?: boolean } | undefined
// The night the morning being asked follows, which its picker count is kept by (#4561).
let morningGeneration: string | null = null
// The whole night's report the morning being asked tells the session to read (#4613), or null.
let morningJudge: string | null = null
// The Read calls of that report in flight, by tool use id, judged on their result.
const judgeReads = new Set<string>()
// Kept in $.state, so a reload before his next message still carries it (as morningUnanswered is).
const reportUnreadRef = { plugin: 'scope-modes', key: 'reportUnread' } as const
// Kept in $.state too, so a reload between the morning turn and his next message still asks again
// (lessons review); undefined until read from there.
let morningLeftUnanswered: boolean | undefined
const watchMorningPickers = (prompt: string) => {
  const reportToRead = morningJudge !== null && prompt.includes(morningJudge) ? morningJudge : undefined
  morningPickers = { answered: 0, unanswered: 0, asks: asksOwn(prompt), ...(reportToRead ? { judge: reportToRead, judged: false } : {}) }
}
// A morning turn that ended without reading the night's report (#4613) is said at once and carried
// with Dan's next message here, since silence about the night must mean it was read.
const setReportUnread = async ($: EngineInterface, path: string | null) => {
  await $.state.set(reportUnreadRef, path)
}
const reportUnreadOf = async ($: EngineInterface): Promise<string | null> => {
  const v: unknown = (await $.state.get(reportUnreadRef)).value
  return typeof v === 'string' && v ? v : null
}
const leftUnanswered = async ($: EngineInterface): Promise<boolean> => {
  if (morningLeftUnanswered === undefined) morningLeftUnanswered = (await $.state.get(morningUnansweredRef)).value ?? false
  return morningLeftUnanswered
}
const setLeftUnanswered = async ($: EngineInterface, v: boolean) => {
  morningLeftUnanswered = v
  await $.state.set({ plugin: 'scope-modes', key: 'morningUnanswered' }, v)
}
// The list as this session holds it, in memory, read from $.state once (a reload keeps it there),
// then changed here and written whole: two calls held at once (parallel calls, a subagent beside the
// main loop) each saw the same list through their own hook's $.state, and the second write dropped
// the first (lessons review, reproduced with three at once).
let heldNow: HeldItem[] | undefined
let heldLoaded = false
// One read, shared by calls that arrive together before it answers. A read that fails is not kept,
// so the next call reads again; what was held meanwhile stays in memory and is merged in once a
// read answers, never written over a list that could not be read (lessons review).
let heldLoad: Promise<HeldItem[]> | undefined
const loadHeld = async ($: EngineInterface) => {
  if (heldLoaded) return
  try {
    const loaded = await (heldLoad ??= wakeHeldOf($))
    if (heldLoaded) return
    const since = heldNow ?? []
    heldNow = [...loaded.map(l => since.filter(h => h.call === l.call).reduce(heldTwice, l)), ...without(since, loaded)]
    heldLoaded = true
  } catch (err) {
    heldLoad = undefined
    throw err
  }
}
// The list as far as it is known: one that could not be read is what this session held since.
const heldList = async ($: EngineInterface): Promise<HeldItem[]> => {
  try {
    await loadHeld($)
  } catch (err) {
    $.ui.log(`scope-modes: what this session held overnight could not be read from its state (${msg(err)}), so only what it held since is known`, { to: 'debug' })
  }
  return heldNow ?? []
}
const changeHeld = async ($: EngineInterface, fn: (held: HeldItem[]) => HeldItem[]): Promise<void> => {
  let unread: unknown
  try {
    await loadHeld($)
  } catch (err) {
    unread = err
  }
  // Changed from the list as it stands after the read, never from a copy taken before another change.
  heldNow = fn(heldNow ?? [])
  if (unread !== undefined) throw unread
  // The reference written at the call: the engine's reader of state references refused this write
  // through the const, though it reads the others (measured on this branch, #1284).
  await $.state.set({ plugin: 'scope-modes', key: 'wakeHeld' }, heldNow)
}
const without = (held: HeldItem[], gone: readonly HeldItem[]) => held.filter(x => !gone.some(g => g.call === x.call))
// Kept once each, in the order held: the same call held twice is delivered once.
const heldTwice = (was: HeldItem | undefined, h: HeldItem): HeldItem => {
  const database = heldDatabaseOf(h.database)
  const kept = heldDatabaseOf(was?.database)
  const heavier = database !== undefined && kept !== undefined && outweighs(kept, database)
  const said = was !== undefined && (database === undefined || (h.why === undefined && (was.why !== undefined || heavier))) ? was : h
  const mark = database === undefined ? was?.database : heavier ? kept : database
  const folder = was === undefined || was.folder === h.folder ? h.folder : undefined
  const branch = was === undefined || was.branch === h.branch ? h.branch : undefined
  return {
    label: said.label,
    call: h.call,
    ...(said.why !== undefined ? { why: said.why } : {}),
    ...(h.banned || was?.banned ? { banned: true as const } : {}),
    ...(mark !== undefined ? { database: mark } : {}),
    ...(folder ? { folder } : {}),
    ...(branch !== undefined ? { branch } : {}),
  }
}
const sentFrom = async ($: EngineInterface, agentId: unknown): Promise<string> => {
  try {
    return (await senderFolder($, agentId)).cwd
  } catch (err) {
    $.ui.log(`scope-modes: the folder a held call was sent from could not be read (${msg(err)}), so what this session held of it stays for the morning`, { to: 'debug' })
    return ''
  }
}
const branchIn = async ($: EngineInterface, folder: string): Promise<HeldBranch | undefined> => {
  if (!folder) return undefined
  try {
    return branchOfReading(await $.modkit.branch({ path: folder }))
  } catch (err) {
    $.ui.log(`scope-modes: the branch checked out where a held call was sent from could not be read (${msg(err)}), so what this session held of it stays for the morning`, { to: 'debug' })
    return undefined
  }
}
const keepForWake = async ($: EngineInterface, h: HeldItem, agentId: unknown): Promise<void> => {
  const folder = await sentFrom($, agentId)
  const branch = await branchIn($, folder)
  await changeHeld($, held => {
    const was = held.find(x => x.call === h.call)
    const row = heldTwice(was, { ...h, ...(folder ? { folder } : {}), ...(branch !== undefined ? { branch } : {}) })
    return was ? held.map(x => (x === was ? row : x)) : [...held, row]
  })
}
const heldStanding = async ($: EngineInterface, call: string, agentId: unknown): Promise<HeldItem | undefined> => {
  const row = (await heldList($)).find(h => h.call === call)
  if (row === undefined) return undefined
  const folder = await sentFrom($, agentId)
  return comesOffOnceRun(row, { folder, branch: await branchIn($, folder) }) ? row : undefined
}
const noLongerHeld = async ($: EngineInterface, stood: HeldItem, raw: string): Promise<void> => {
  try {
    const commands = raw ? await readCommands($, raw) : []
    if (raw && (!oneCommandAlone(raw, commands) || namesItsFolder(raw, commands))) return
    if (!(await heldList($)).includes(stood)) return
    if ((await sleepNow($)).state !== 'asleep') return
    await changeHeld($, list => list.filter(h => h !== stood))
  } catch (err) {
    $.ui.log(`scope-modes: a held call that then ran could not be taken off what this session held overnight (${msg(err)}); the morning may still name it`, { to: 'debug' })
  }
}
const heldCall = (tool: string, input: Record<string, unknown>, raw: string): string => raw || connectorCallKept(tool, toolArgs(input))
const heldMarked = (call: string): boolean => heldNow?.some(h => h.call === call && h.database !== undefined) ?? false
type RefusedAs = { banned: true; database?: HeldDatabase } | { database: HeldDatabase }
const keepRefused = async ($: EngineInterface, tool: string, input: Record<string, unknown>, raw: string, what: string, how: RefusedAs): Promise<boolean> => {
  if (tool === 'Bash' && !raw.trim()) return false
  const call = heldCall(tool, input, raw)
  try {
    await keepForWake($, { label: what, call, ...how }, input.agentId)
    return true
  } catch (err) {
    const kept = heldNow?.some(h => h.call === call) ?? false
    $.ui.log(`scope-modes: an action refused overnight could not be written to this session's state (${msg(err)}); ${kept ? 'it is kept in memory for the morning' : 'it is not kept'}`, { to: 'debug' })
    return kept
  }
}

// The night this session last saw asleep (#1285), in memory and in $.state for a reload: written by
// this session alone (its minute, its wake, its noon end), so it needs no merging.
let nightSeen: Night | null | undefined
const nightNow = async ($: EngineInterface): Promise<Night | null> => {
  if (nightSeen === undefined) nightSeen = (await $.state.get(nightSeenRef)).value ?? null
  return nightSeen
}
const setNight = async ($: EngineInterface, n: Night | null) => {
  nightSeen = n
  // Whole, `unread` included, so a reload never turns notes that could not be read into none (lessons review).
  await $.state.set({ plugin: 'scope-modes', key: 'nightSeen' }, n ? { generation: n.generation, worker: n.worker, offers: n.offers, ...(n.unread !== undefined ? { unread: n.unread } : {}) } : null)
}
// The last morning this session put to Dan (#1383), in memory and in $.state for a reload, as the
// night is. Memory is set first, so no write that fails undoes it in this copy of the mod.
let morningPut: PutMorning | null | undefined
const putNow = async ($: EngineInterface): Promise<PutMorning | null> => {
  if (morningPut === undefined) morningPut = (await $.state.get(morningPutRef)).value ?? null
  return morningPut
}
// A morning that went in: recorded as put, and the night and what it carried done, each written on
// its own, so one write that fails never keeps another from being done (lessons review). The record
// of it as put is its own write (L561), so a reload reading a night whose clearing failed still
// finds it put (#1383). Resolves to the first failure, and whether that record was written.
const markMorning = async ($: EngineInterface, put: PutMorning, carried: readonly HeldItem[]): Promise<{ failed: unknown; recorded: boolean } | null> => {
  morningPut = put
  const failed: unknown[] = []
  let recorded = true
  await $.state.set({ plugin: 'scope-modes', key: 'morningPut' }, put).catch(err => {
    recorded = false
    failed.push(err)
  })
  await setNight($, null).catch(err => failed.push(err))
  await changeHeld($, held => without(held, carried)).catch(err => failed.push(err))
  return failed.length ? { failed: failed[0], recorded } : null
}
// A mark that fails is said to Dan, once a morning, never only to the debug log (#1383). This copy of
// the mod does not put that morning again, since what it put is kept in memory; only one with fresh
// memory (a reload) could, and only when the record of it as put could not be written either.
let markSaid: string | undefined
const markMorningOrSay = async ($: EngineInterface, put: PutMorning, carried: readonly HeldItem[]) => {
  const r = await markMorning($, put, carried)
  if (!r) return
  $.ui.log(`scope-modes: this session's morning went in, but could not be marked done (${msg(r.failed)})${r.recorded ? '' : ', nor recorded as put, so a reload may put it to Dan again'}`, { to: 'debug' })
  const key = JSON.stringify(put)
  if (markSaid === key) return
  markSaid = key
  try {
    await $.ui.toast(`The morning summary went in, but this session could not record it as done (${msg(r.failed)}). It is not put to you again${r.recorded ? '' : ', unless this session reloads its mods, which may put it once more'}.`)
  } catch (err) {
    $.ui.log(`scope-modes: a morning that could not be marked done could not be said to Dan either (${msg(err)})`, { to: 'debug' })
  }
}
// The waking session's morning turn went in (or did not): recorded as put, and the night and what
// it carried done, or kept for the minute. Memory is what this session reads, so a state write that
// fails after it went in still marks them done here, and is said (#1383).
const morningDone = async ($: EngineInterface, entered: boolean) => {
  const inFlight = morningInFlight
  if (!inFlight) return
  try {
    if (entered) await markMorningOrSay($, { generation: inFlight.generation, calls: inFlight.held.map(h => h.call) }, inFlight.held)
  } finally {
    morningInFlight = null
  }
}
const morningAtMinute = async ($: EngineInterface, reading: SessionReading) => {
  if (morningInFlight || askingMorning) return
  // Taken before the first wait, so two minutes overlapping never both ask (lessons review of #1284).
  askingMorning = true
  try {
    const self = await $.session.id()
    // A session that left the night (#4437) still has that night's morning coming when it ends.
    if (reading.state === 'asleep' || reading.state === 'awake-here') {
      const g = reading.record.generation
      const seen = await nightNow($)
      if (typeof g === 'string' && seen?.generation !== g) await setNight($, { generation: g, worker: Array.isArray(reading.record.workers) && reading.record.workers.includes(self), offers: false })
      return
    }
    if (reading.state !== 'none') return
    const seen = await nightNow($)
    const held = await heldForMorning($, seen?.generation ?? null)
    if (!seen && !held.length) return
    // A morning this session already put (#1383): its night, or what it carried, left in $.state by a
    // mark that failed and read by a copy of the mod with fresh memory. Never put again; only the
    // mark is tried again.
    const put = await putNow($)
    if (put && alreadyPut(put, seen, held)) {
      $.ui.log(`scope-modes: this session's morning${put.generation ? ` for ${put.generation}` : ''} was already put to Dan, so it is not put again; what it left unmarked is marked now`, { to: 'debug' })
      await markMorningOrSay($, put, held)
      return
    }
    const night = await onceReportFinished($, seen ?? { generation: null, worker: false, offers: false }, self)
    if (night === null) return
    const m = await morningOf($, night, self, held)
    if (!m.anything) {
      await setNight($, null)
      return
    }
    watchMorningPickers(m.prompt)
    try {
      await whileHeld(heldBy($, 'morning', 'the prompt putting the morning to Dan'), () => $.prompt.submit({ text: m.prompt }))
    } catch (err) {
      morningPickers = undefined
      $.ui.log(`scope-modes: this session's morning could not be put to Dan (${msg(err)}), so it is tried again at the next minute`, { to: 'debug' })
      return
    }
    await markMorningOrSay($, { generation: seen?.generation ?? null, calls: held.map(h => h.call) }, held)
  } finally {
    askingMorning = false
  }
}

// ---- One report per session with news (#1287): its name is decided in hooks/reportname.ts ----

// This session's title, as its own transcript records it: the last `custom-title` line (what /rename
// and auto naming set), else the last `ai-title`. Read from the transcript rather than the classic
// hooks that carry `session_title`, which Claude Code's security default sends past a mod (#875),
// so no bypass entry is needed. Null when there is none yet, or it cannot be read, which is logged.
const TITLE_LINE = /"(customTitle|aiTitle)":"((?:\\.|[^"\\])*)"/g
const titleNow = async ($: EngineInterface): Promise<string | null> => {
  let path: string | null = null
  try {
    const self = await $.session.id()
    // This session's own transcript first, as for its goal (#1636, #1678).
    const own = await ownTranscript($, self)
    // A check at the id's path that failed is logged, as every other failure of this read is.
    if (own.unread) $.ui.log(`scope-modes: this session's transcript could not be looked for by its id: ${own.unread}`, { to: 'debug' })
    path = own.path ?? (await $.sessions.list()).open.find(o => o.sessionId === self)?.transcriptPath ?? null
  } catch (err) {
    $.ui.log(`scope-modes: this session's title could not be looked up (${msg(err)}), so its report is named by its id`, { to: 'debug' })
    return null
  }
  if (!path) return null
  const r = await run($, ['grep', '-o', '-E', '"(customTitle|aiTitle)":"([^"\\\\]|\\\\.)*"', path])
  // grep exits 1 when nothing matches: no title yet, which is no failure.
  if (r.exitCode !== 0) {
    if (r.exitCode !== 1) $.ui.log(`scope-modes: this session's title could not be read (${r.stderr.trim() || `grep exited ${r.exitCode}`}), so its report is named by its id`, { to: 'debug' })
    return null
  }
  let custom: string | null = null
  let ai: string | null = null
  for (const m of r.stdout.matchAll(TITLE_LINE)) {
    let v: unknown
    try {
      v = JSON.parse(`"${m[2]}"`)
    } catch {
      continue
    }
    if (typeof v !== 'string') continue
    if (m[1] === 'customTitle') custom = v
    else ai = v
  }
  return custom ?? ai
}
const reportsDirOf = async ($: EngineInterface, generation: string) => `${(await sleepPaths($)).dir}/reports/${generation.replace(/[^\w.-]/g, '_')}`
// Where a recorded report is written: under its recorded name in the night's own folder, as the
// report script places it, since a night begun before #4613 recorded names in ~/Downloads.
const placedIn = (dir: string, recorded: string): string | null => {
  const name = recorded.trim().split('/').pop()
  return name ? `${dir}/${name}` : null
}
// This session's report on a night, where it is written, or null when it has none.
const ownReport = async ($: EngineInterface, generation: string): Promise<string | null> => {
  const dir = await reportsDirOf($, generation)
  const f = `${dir}/${await $.session.id()}.path`
  if (!(await $.fs.exists(f))) return null
  return placedIn(dir, await $.fs.read(f))
}
// The paths every other session holds tonight, where they are written.
const othersReports = async ($: EngineInterface, generation: string, self: string): Promise<Set<string>> => {
  const dir = await reportsDirOf($, generation)
  const ls = await run($, ['ls', dir])
  const out = new Set<string>()
  if (ls.exitCode !== 0) return out
  for (const name of ls.stdout.split('\n').map(s => s.trim())) {
    if (!name.endsWith('.path') || name === `${self}.path`) continue
    const at = placedIn(dir, await $.fs.read(`${dir}/${name}`))
    if (at) out.add(at)
  }
  return out
}
// The project a report is named by: its checkout's folder, as Dan names his projects, else the session's.
const projectName = async ($: EngineInterface): Promise<string> => {
  let root: string | null = null
  try {
    root = (await $.session.repo())?.root ?? null
  } catch {
    root = null
  }
  const dir = (root ?? (await $.session.cwd())).replace(/\/+$/, '')
  return dir.split('/').pop() || dir
}
// This session's report for a night, in the night's own folder beside its notes, never Downloads
// (#4613): the first name neither on the disk nor held by another session tonight.
const chooseReport = async ($: EngineInterface, night: string, generation: string): Promise<string> => {
  const dir = await reportsDirOf($, generation)
  const self = await $.session.id()
  const taken = await othersReports($, generation, self)
  const project = await projectName($)
  const title = reportTitle(await titleNow($))
  for (let n = 1; n <= 50; n++) {
    const path = `${dir}/${reportBase({ night, project, title, sessionId: self, n })}.md`
    if (!taken.has(path) && !(await $.fs.exists(path))) return path
  }
  throw new Error('fifty names for it were all taken')
}
// Records where this session's report goes, so the render writes it from then on: linked into place,
// so whichever of this session and the report script (which names a report for a session with news
// that has not named its own) is first keeps the name, fixed from then on. Null once recorded, by
// either; otherwise why not.
const recordReport = async ($: EngineInterface, generation: string, path: string): Promise<string | null> => {
  const dir = await reportsDirOf($, generation)
  const self = await $.session.id()
  const tmp = `${dir}/.${self}.${Math.random().toString(36).slice(2, 10)}.tmp`
  try {
    const mk = await run($, ['mkdir', '-p', dir])
    if (mk.exitCode !== 0) return mk.stderr.trim() || `mkdir exited ${mk.exitCode}`
    await $.fs.write(tmp, path)
    const ln = await run($, ['ln', tmp, `${dir}/${self}.path`])
    if (ln.exitCode === 0 || /File exists/i.test(ln.stderr)) return null
    return ln.stderr.trim() || `ln exited ${ln.exitCode}`
  } catch (err) {
    return msg(err)
  } finally {
    await run($, ['rm', '-f', tmp])
  }
}

// The nights whose report this session has named, or found named: once each.
const reportNamed = new Set<string>()
// Each minute while asleep on a per session night: a session with news, a worker or one that noted
// something, names its report once and renders it, so it exists from that minute. A failure is
// logged and tried again at the next minute.
const reportMinute = async ($: EngineInterface, reading: SleepReading) => {
  if (reading.state !== 'asleep' || reading.record.reportsPerSession !== true) return
  const { generation, night } = reading.record
  if (typeof generation !== 'string' || typeof night !== 'string' || reportNamed.has(generation)) return
  if (await ownReport($, generation)) {
    reportNamed.add(generation)
    return
  }
  const self = await $.session.id()
  const worker = Array.isArray(reading.record.workers) && reading.record.workers.includes(self)
  if (!worker) {
    const p = await sleepPaths($)
    const path = notesOf(p.home, generation)
    const notes = (await $.fs.exists(path)) ? await $.fs.read(path) : ''
    const mine = notes.split('\n').some(l => {
      try {
        return (JSON.parse(l) as { by?: unknown }).by === self
      } catch {
        return false
      }
    })
    if (!mine) return
  }
  const failed = await recordReport($, generation, await chooseReport($, night, generation))
  if (failed) {
    $.ui.log(`scope-modes: this session's sleep report could not be named (${failed}); tried again at the next minute`, { to: 'debug' })
    return
  }
  reportNamed.add(generation)
  const unrendered = await report($, ['render', '--record', (await sleepPaths($)).current])
  if (unrendered) $.ui.log(`scope-modes: this session's sleep report was named but could not be rendered yet (${unrendered})`, { to: 'debug' })
}

// Each minute in a session that reads as out of the night (#4498): a mark its own /wake-here did
// not write is put in the night's report once and said to Dan, and left where it is (ownMarkFinding,
// wakehere.ts). A record that cannot be read throws, so the minute reports nothing it did not
// measure. A note that cannot be written is said once and tried again at the next minute.
let markUnwritten: string | undefined
const markMinute = async ($: EngineInterface, reading: SessionReading) => {
  if (reading.state !== 'awake-here') return
  const p = await sleepPaths($)
  const self = await $.session.id()
  const marked = markedHere !== undefined ? markedHere : ((await $.state.get(markedHereRef)).value ?? null)
  const found = ownMarkFinding(reading, marked, markReported ?? (await $.state.get(markReportedRef)).value ?? null, night => awakeFileOf(p.home, night, self))
  if (!found) return
  try {
    await sleepNote($, p.current, { kind: 'finding', at: await $.clock.now(), by: self, text: found.text })
  } catch (err) {
    if (markUnwritten !== found.night) $.ui.toast(unexplainedToast(found.text, msg(err)))
    markUnwritten = found.night
    return
  }
  markReported = found.night
  await $.state.set(markReportedRef, found.night).catch(err => $.ui.log(`scope-modes: could not record that this session's unexplained awake mark was reported (${msg(err)}), so a reload reports it again`, { to: 'debug' }))
  $.ui.toast(unexplainedToast(found.text))
}

// ---- The morning reminder (#1107): its decisions are in hooks/morning.ts ----

/** The manual steps mod's noun, as its contract has it; it may not be loaded at all. */
type ManualStepsNoun = {
  add: (input: { heading: string; step: ReturnType<typeof morningStep> }) => Promise<{ isShown: boolean; reason?: string }>
  finish: (input: { title: string }) => Promise<{ isFinished: boolean }>
}
// The noun is called in place (the engine refuses one bound or passed), so its absence (the mod not
// loaded) arrives as a TypeError naming the noun call itself, read by the one reader (#1281); any
// other failure is said and tried again, a manual steps whose loaded copy lacks the member among
// them (the skew's own sentence), since its card may still hold the step (lessons review).
const isAbsentNoun = (err: unknown) => {
  const m = missingOf(err)
  return m?.kind === 'noun' && m.noun === 'manualSteps'
}
const STEP_SAID = 'The reminder to end sleep mode'

// The nights whose step this session has pinned on its card (#1283), and taken off, or tried to: once each.
// In $.state (#1703), which the engine holds for the session across a hot reload: kept in the module
// alone, a reload pinned the reminder again (drawing the card again, and adding the step back once
// Dan had checked it off) and took it off again. Each is added by version, so two minutes at once lose
// neither. This module holds each mark it made too, and a night is marked when either says so, so a
// mark that cannot be written (logged) still stops this module repeating it every minute (push review
// of PR for #1703); a fresh module after a reload reads $.state alone. One that cannot be read and was
// not marked here is read as pinned, so the card is not drawn again every minute, and as not taken
// off, so the reminder still comes off.
const pinnedRef = { plugin: 'scope-modes', key: 'pinnedHere' } as const
const takenOffRef = { plugin: 'scope-modes', key: 'takenOff' } as const
const pinnedHere = new Set<string>()
const takenOffHere = new Set<string>()
type OnceSet = {
  here: Set<string>
  get: () => Promise<{ value: string[] | undefined; version: number }>
  set: (value: string[], ifVersion: number) => Promise<{ isSet: boolean }>
}
const pinnedSet = ($: EngineInterface): OnceSet => ({
  here: pinnedHere,
  get: () => $.state.get(pinnedRef),
  set: (value, ifVersion) => $.state.set(pinnedRef, value, { ifVersion }),
})
const takenOffSet = ($: EngineInterface): OnceSet => ({
  here: takenOffHere,
  get: () => $.state.get(takenOffRef),
  set: (value, ifVersion) => $.state.set(takenOffRef, value, { ifVersion }),
})
const markOnce = async ($: EngineInterface, s: OnceSet, generation: string, what: string) => {
  s.here.add(generation)
  try {
    for (let i = 0; i < 5; i++) {
      const held = await s.get()
      const all = held.value ?? []
      if (all.includes(generation)) return
      if ((await s.set([...all, generation], held.version)).isSet) return
    }
    throw new Error('it kept changing underneath five writes in a row')
  } catch (err) {
    $.ui.log(`scope-modes: could not record that the reminder to end sleep mode was ${what} here: ${msg(err)}`, { to: 'debug' })
  }
}
const isMarked = async ($: EngineInterface, s: OnceSet, generation: string, unread: boolean): Promise<boolean> => {
  if (s.here.has(generation)) return true
  try {
    return ((await s.get()).value ?? []).includes(generation)
  } catch (err) {
    $.ui.log(`scope-modes: could not read where the reminder to end sleep mode was pinned or taken off: ${msg(err)}`, { to: 'debug' })
    return unread
  }
}

const reviewsPath = async ($: EngineInterface) => `${(await sleepPaths($)).dir}/morning-review.json`
const readReviews = async ($: EngineInterface): Promise<MorningReview[] | { unreadable: string }> => {
  const path = await reviewsPath($)
  if (!(await $.fs.exists(path))) return []
  return reviewsIn(await $.fs.read(path))
}
// Changed and written whole. A file that cannot be read is never written over (lessons review): it
// is moved aside, kept for whoever reads it, and a new one started, which is logged; a move that
// fails refuses the change. Changed under its own lock, since /sleep in one session and a wake in
// another can change it at once, and the later write would drop the other's night (lessons review).
const changeReviews = async ($: EngineInterface, fn: (all: MorningReview[]) => MorningReview[]): Promise<string | null> => {
  let claim: Claim
  let lock: string
  try {
    lock = `${(await sleepPaths($)).dir}/morning-review.lock`
    claim = await takeLock($, lock)
  } catch (err) {
    return msg(err)
  }
  if ('held' in claim) return `${holderSaid(claim)} has been changing the record of the morning reviews since ${etWhen(claim.held.at)}`
  if ('unreadable' in claim) return `the lock on the record of the morning reviews cannot be read (${claim.unreadable})`
  if ('failed' in claim) return `the lock on the record of the morning reviews could not be taken (${claim.failed})`
  try {
    const path = await reviewsPath($)
    const all = await readReviews($)
    if (!Array.isArray(all)) {
      const aside = `${path}.unreadable-${await $.clock.now()}`
      const mv = await run($, ['mv', path, aside])
      if (mv.exitCode !== 0) return `the record of the morning reviews could not be read (${all.unreadable}) nor moved aside (${mv.stderr.trim() || `mv exited ${mv.exitCode}`})`
      $.ui.log(`scope-modes: the record of the morning reviews could not be read (${all.unreadable}), so it was moved to ${aside} and a new one started`, { to: 'debug' })
    }
    return await writeWhole($, path, JSON.stringify(fn(Array.isArray(all) ? all : [])))
  } catch (err) {
    return msg(err)
  } finally {
    await releaseMarker($, lock, claim.claimed)
  }
}

// The step on this session's card, once a night; the noun's throw is the caller's to read.
const pinStep = async ($: EngineInterface, night: { generation: string; night: string }) => {
  const shown = await ($ as unknown as { manualSteps: ManualStepsNoun }).manualSteps.add({ heading: MORNING_HEADING, step: morningStep(night.night) })
  await markOnce($, pinnedSet($), night.generation, 'pinned')
  return shown
}

// /sleep that began a night pins the step (#1107), in a session with somebody at its prompt, once the
// night is noted as waiting on it, so the step never stands where nothing could take it off. Every
// other live session pins it at its next minute (#1283, reminderMinute).
const pinMorning = async ($: EngineInterface): Promise<string> => {
  if (!interactive) return ''
  const r = await sleepNow($)
  if (r.state !== 'asleep' || typeof r.record.generation !== 'string' || typeof r.record.night !== 'string') return ''
  const night = { generation: r.record.generation, night: r.record.night }
  const failed = await changeReviews($, all => withPending(all, night))
  if (failed) return ` ${STEP_SAID} was not pinned: the night could not be noted as waiting on it (${failed}).`
  try {
    const shown = await pinStep($, night)
    // Shown, the card says it (L605); only a step that is not is said here.
    return shown.isShown ? '' : ` ${STEP_SAID} is kept on the manual steps card but not shown now: ${shown.reason ?? 'no reason given'}.`
  } catch (err) {
    if (isAbsentNoun(err)) await markOnce($, pinnedSet($), night.generation, 'pinned')
    return ` ${STEP_SAID} could not be pinned: ${isAbsentNoun(err) ? 'the manual steps mod is not loaded' : msg(err)}.`
  }
}

// The step off this session's card, by its night's title; the mod not loaded holds no card. Anything
// else is said by the caller, and the night is tried again at the next minute (lessons review): it is
// marked done here only once the call answered.
const takeOff = async ($: EngineInterface, r: { generation: string; night: string }): Promise<string | undefined> => {
  try {
    await ($ as unknown as { manualSteps: ManualStepsNoun }).manualSteps.finish({ title: morningStep(r.night).title })
  } catch (err) {
    if (!isAbsentNoun(err)) return msg(err)
  }
  await markOnce($, takenOffSet($), r.generation, 'taken off')
  return undefined
}

// At the end of a night, by the session that ended it, by a wake or its noon end (#1283): ending sleep
// is the review, so the night is noted ended on disk for every session's card, taken off this one's,
// and said, never gated on pickers answered. A night that pinned no step says nothing of one.
const endedAtWake = async ($: EngineInterface, record: SleepRecord | null): Promise<string> => {
  if (typeof record?.generation !== 'string') return ''
  let all: MorningReview[] | { unreadable: string }
  try {
    all = await readReviews($)
  } catch (err) {
    all = { unreadable: msg(err) }
  }
  if (!Array.isArray(all)) {
    $.ui.log(`scope-modes: the record of the morning reviews could not be read (${all.unreadable}), so the reminder is left to each session's minute`, { to: 'debug' })
    return ''
  }
  const r = all.find(x => x.generation === record.generation)
  if (!r || r.done) return ''
  const at = await $.clock.now()
  const failed = await changeReviews($, a => withDone(a, r, { at, how: 'sleep-ended' }))
  const off = await takeOff($, r)
  return `${ENDED_SAID}${failed ? ` The other sessions could not be told (${failed}), so each takes it off at its next minute once the night reads ended.` : ''}${off ? ` It could not be taken off this session's card (${off}).` : ''}`
}

// The step off the card of a session that left the night (#4437): Dan is at it, so it no longer
// needs telling to end sleep mode. Only this session's own card, and only a step it pinned: the
// night stays noted as waiting on its morning, so every sleeping session keeps its own.
const unpinHere = async ($: EngineInterface, record: SleepRecord) => {
  const { generation, night } = record
  if (typeof generation !== 'string' || typeof night !== 'string') return
  if (!(await isMarked($, pinnedSet($), generation, false)) || (await isMarked($, takenOffSet($), generation, true))) return
  const off = await takeOff($, { generation, night })
  if (off) $.ui.log(`scope-modes: the reminder to end sleep mode could not be taken off the card of this session, which left the night (${off}); tried again at the next minute`, { to: 'debug' })
}

// Each minute, in every session (#1283). Asleep, the night's step is pinned on this session's card
// once, the night noted as waiting first so something always takes it off. Every pending night but
// the one asleep now has ended, however it ended (a session that died mid wake included), so it is
// noted ended; a sleep record that cannot be read may still be asleep, so then nothing is. A session
// that left the night (awake-here) pins nothing: its own step is taken off the card instead
// (unpinHere), while the night stays pending for the sessions still asleep. And a night ended
// anywhere has its step taken off here. A record of the nights that cannot be read changes nothing
// on a guess (L215).
const reminderMinute =async ($: EngineInterface, here: SessionReading) => {
  let all = await readReviews($)
  if (!Array.isArray(all)) {
    $.ui.log(`scope-modes: the record of the morning reviews could not be read (${all.unreadable})`, { to: 'debug' })
    return
  }
  // Which night is running is the Mac's reading: a session that left it must never note it ended.
  const reading = macReading(here)
  const asleep = reading.state === 'asleep' && typeof reading.record.generation === 'string' ? { generation: reading.record.generation, night: reading.record.night } : null
  // A record asleep that names no generation cannot say which night is current, so it closes nothing either (lessons review).
  if (reading.state !== 'unreadable' && !(reading.state === 'asleep' && !asleep)) {
    const stale = stalePending(all, asleep?.generation ?? null)
    if (stale.length) {
      const at = await $.clock.now()
      const close = (a: MorningReview[]) => stale.reduce((x, r) => withDone(x, r, { at, how: 'sleep-ended' }), a)
      const failed = await changeReviews($, close)
      if (failed) $.ui.log(`scope-modes: nights that have ended could not be noted ended (${failed}), so they are tried again at the next minute`, { to: 'debug' })
      else all = close(all)
    }
  }
  if (here.state === 'awake-here') await unpinHere($, here.record)
  else if (interactive && asleep && typeof asleep.night === 'string' && !(await isMarked($, pinnedSet($), asleep.generation, true))) {
    const night = { generation: asleep.generation, night: asleep.night }
    const known = all.find(x => x.generation === night.generation)
    const failed = known ? null : await changeReviews($, a => withPending(a, night))
    if (failed) $.ui.log(`scope-modes: the reminder to end sleep mode was not pinned here: the night could not be noted as waiting on it (${failed}); tried again at the next minute`, { to: 'debug' })
    else if (!known?.done) {
      try {
        const shown = await pinStep($, night)
        if (!shown.isShown) $.ui.log(`scope-modes: the reminder to end sleep mode is kept on this session's card but not shown now: ${shown.reason ?? 'no reason given'}`, { to: 'debug' })
      } catch (err) {
        // The mod not loaded holds no card, so there is nothing to pin; anything else is tried again.
        if (isAbsentNoun(err)) await markOnce($, pinnedSet($), night.generation, 'pinned')
        else $.ui.log(`scope-modes: the reminder to end sleep mode could not be pinned here (${msg(err)}); tried again at the next minute`, { to: 'debug' })
      }
    }
  }
  for (const r of all) {
    if (!r.done || (await isMarked($, takenOffSet($), r.generation, false))) continue
    const off = await takeOff($, r)
    if (off) $.ui.log(`scope-modes: the reminder to end sleep mode could not be taken off this session's card (${off})`, { to: 'debug' })
  }
}

// /wake and "I'm up" (#840): the record is moved aside, and only the session whose move succeeds
// acts. Phase 9 (#837): that session alone finishes the report and comes back with the morning
// prompt (its summary, the pickers, and the whole report to read for Dan, #4613) for its caller to
// start: a turn of its own after /wake, the turn already starting after "I'm up".
// `off` is whether this call turned sleep mode off, so only that is acknowledged as a switch (#1086).
type Woke = { said: string; morning: string | null; off: boolean }
const wake = async ($: EngineInterface): Promise<Woke | null> => {
  const said = (s: string): Woke => ({ said: s, morning: null, off: false })
  const reading = await sleepNow($)
  if (reading.state === 'none') {
    // A preparing marker with no sleep behind it is one a session left when it died mid question.
    const p = await sleepPaths($)
    if (!(await $.fs.exists(p.preparing))) return null
    const rm = await run($, ['rm', '-f', p.preparing])
    return said(rm.exitCode === 0 ? 'Sleep mode was not on. A sleep left half prepared was cleared, so /sleep can start again.' : `Sleep mode was not on, and a sleep left half prepared could not be cleared (${rm.stderr.trim() || `rm exited ${rm.exitCode}`}).`)
  }
  // Read before the record moves, so a read that fails leaves sleep exactly as it was.
  const self = await $.session.id()
  const moved = await moveAside($, 'woke')
  if ('gone' in moved) return said('Sleep mode was already woken by another session.')
  if ('error' in moved) return said(`Sleep mode could not be turned off (${moved.error}). It is still on.`)
  const record = parseRecord(moved.text)
  await releaseAwake($, (await sleepPaths($)).dir)
  await showModes($)
  await showHeld($)
  if (reading.state === 'unreadable') return { ...said(`Sleep mode is off. Its record could not be read (${reading.why}), so where each session delivers is left as it is.`), off: true }
  const placed = await restorePlace($, record)
  // The overnight check's notes go in before the report is finished, so they are at its top (#834).
  const checked = await overnightCheck($, record, moved.to)
  let s = `Sleep mode is off.${record?.since ? ` It began at ${etWhen(record.since)}.` : ''}${placed ? ` ${placed}` : ''}${checked ? ` ${checked}` : ''}`
  // The report once more, checked against GitHub, by the one session that woke it (#835). Nothing
  // opens it or says where it is (#4613): this session's morning reads it for Dan. What could not be
  // finished is said, since the morning then judges a report that may lack the end of the night.
  if (record?.report) {
    const problems = await finishReport($, moved.to, { kind: 'woke' })
    if (problems.length) s += ` The night's report is not complete: ${problems.join('; ')}.`
  } else {
    // Read as sound a moment ago, unreadable once moved: said, never a silent missing report.
    s += ` The night's report was not finished: the record moved aside to ${moved.to} could not be read${record ? ' for where its report is' : ''}.`
  }
  const others = await othersAtWake($, record, self)
  if (others) s += ` ${others}`
  const night = endedNight(record, self)
  const held = await heldForMorning($, night.generation)
  morningInFlight = { generation: night.generation, held }
  try {
    await setNight($, night)
    const morning = await morningOf($, night, self, held)
    // The reminder (#1107): ending sleep is the review, so it comes off now in every session (#1283).
    const cleared = await endedAtWake($, record)
    if (cleared) s += ` ${cleared}`
    return { said: s, morning: morning.prompt, off: true }
  } catch (err) {
    // No morning turn will carry it, so the minute puts it to Dan instead (lessons review of #1284).
    morningInFlight = null
    throw err
  }
}

// The band's amber line, through the status bar: asleep first, then the scope, then away. Asleep
// is read live, and while it holds away is not said again: asleep holds what away holds on the Mac,
// and every result until wake besides (#1284).
const showModes = async ($: EngineInterface) => {
  const scope = await scopeOf($)
  const night = nightBand(await sleepNow($))
  shownNight = night
  const asleep = night === 'asleep'
  const rest = [...(scope ? [scope] : []), ...(!asleep && (await placeOf($)) === 'away' ? ['AWAY' as const] : [])]
  const modes = [...(asleep ? ['ASLEEP' as const] : night === 'awake-here' ? ['AWAKE HERE' as const] : []), ...rest]
  try {
    await $.statusbar.setModes({ modes })
  } catch (err) {
    // A status bar loaded before it knew the label refuses the whole line, which would leave the
    // band saying asleep in a session that left the night: shown without the label instead.
    if (night === 'awake-here') {
      try {
        await $.statusbar.setModes({ modes: rest })
        $.ui.log(`scope-modes: the band could not say this session is awake here (${msg(err)}), so it shows its other modes only`, { to: 'debug' })
        return
      } catch {
        // Said below, with the first refusal's words.
      }
    }
    // The mode still holds; only its label is missing. Said once, never silently (fail loud).
    if (!statusNoted) {
      statusNoted = true
      $.ui.toast(`The mode is on but cannot show in the band: ${msg(err)}`)
    }
  }
}

// The held card shows only at home, where Dan can press it, and never in a session that is asleep
// (#840): nobody is at it, and what was held waits for wake. A session that left the night
// (awake-here) is not asleep, so its card is shown; /wake-here redraws it, and so does the minute
// check when the session's night band changes.
const showHeld = async ($: EngineInterface) => {
  const card = (await placeOf($)) === 'home' && !(await isAsleep($)) ? heldCard(await heldOf($)) : undefined
  try {
    if (card) await $.modkit.bandRow(card)
    else await $.modkit.clearBandRow({ mod: MOD, id: 'held' })
  } catch (err) {
    $.ui.toast(`What was held while you were away cannot show in the band: ${msg(err)}`)
  }
}

const hold = async ($: EngineInterface, label: string, prompt: string) => {
  const held = await heldOf($)
  if (held.some(h => h.prompt === prompt)) return
  const seq = ((await $.state.get(heldSeqRef)).value ?? 0) + 1
  await $.state.set(heldSeqRef, seq)
  await $.state.set(heldRef, [...held, { id: String(seq), label, prompt }])
}

// Every simple command a command tool's call runs, through mod-kit's one reader (#712): each with what a |
// feeds it (#724), the program it runs and what that program can do, a shell's script read as the
// commands it runs (its -c, a heredoc, a here-string, or what echo, printf or cat pipes in), and
// what a find -exec runs read as a command of its own, so this mod keeps no reader of its own
// (L613). Each is given its git reading, and its gh readings (#961): the words it runs gh with, read
// by mod-kit's one reader of gh's arguments, and the merge helper, which mod-kit alone finds and
// reads as the gh pr merge it runs (#1251). Every command is asked, since only mod-kit can say which
// runs the helper; a reading mod-kit cannot give throws, and every check judging a call refuses it
// (or leaves its permission prompt for Dan) on a throw, so no merge is judged unread (L42, #961).
// #3398: the git reading is asked with the settings written in front of the command (GIT_DIR and
// GIT_WORK_TREE reach git as its options do) and carried whole, every way the command names its
// repository included (gitplace.ts), so each rule places it by what it names. Until then only the
// last -C was carried and no setting was handed over. A mod-kit loaded before it could say all of
// that (a mod reloaded before the one it depends on keeps the older copy, #1281) would answer with
// no naming at all, which reads as a command naming nothing, so the reader is first asked about a
// line whose answer is known, and one that cannot give it throws like any reading it cannot give.
// One function asks, for every place that places a git command from the reader's answer: the patch
// note asks the reader for itself, and until it asked this too an older mod-kit had it read a patch
// applied in a repository named apart as landing in the session's checkout (#3398 lessons review).
const GIT_NAMING_PROBE = { words: ['git', '-C', '/a', '-C', 'b', '--git-dir=/x', 'status'], env: ['GIT_WORK_TREE=/y'] }
// Its own kind of error, so a note made after every call can say it once (noteBranches).
class GitNamingSkew extends Error {}
const gitNamingKnown = async ($: EngineInterface): Promise<void> => {
  const known = await $.modkit.git(GIT_NAMING_PROBE)
  if (known?.chained !== '/a/b' || known.gitDir !== '/x' || known.workTree !== '/y')
    throw new GitNamingSkew('the mod-kit loaded in this session does not say which repository a git command names (it is older than scope modes, #3398); /reload-plugins loads the current one')
}
const readCommands = async ($: EngineInterface, raw: string): Promise<Cmd[]> => {
  const out: Cmd[] = []
  let probed = false
  for (const c of await $.modkit.pipeline({ command: raw })) {
    const g = await $.modkit.git({ words: c.words, ...(c.env?.length ? { env: c.env } : {}) })
    if (g && !probed) {
      await gitNamingKnown($)
      probed = true
    }
    const cmd: Cmd = g ? { ...c, git: gitRead(g) } : { ...c }
    const ghAt = ghWords(c.words)
    const gh = ghAt ? await $.modkit.gh({ words: ghAt }) : undefined
    if (gh) cmd.gh = gh
    // A reader that fails is a repository that cannot be read, as for the session's own GH_REPO.
    const written = gh ? ghRepoWritten(c) : undefined
    if (written !== undefined) cmd.ghRepoSet = written === null ? null : await $.modkit.ghRepo({ spelling: written }).catch(() => null)
    const helper = await $.modkit.mergeHelper(c)
    if (helper) cmd.mergeHelper = helper
    out.push(cmd)
  }
  return out
}

// The files a command tool's call changes, from mod-kit's one write reader (#712), in the folder the session
// works in and its home.
const readWrites = async ($: EngineInterface, raw: string) =>
  $.modkit.writes({ command: raw, cwd: await $.session.cwd(), home: (await $.env.get('HOME')) ?? '' })
const NO_WRITES = { files: [], changes: [], unnamed: [] }

const run = async ($: EngineInterface, argv: string[], timeoutMs = RUN_MS, env?: Record<string, string>, stdin?: string) => {
  try {
    return await $.process.run(argv, { timeoutMs, ...(env ? { env } : {}), ...(stdin !== undefined ? { stdin } : {}) })
  } catch (err) {
    return { exitCode: -1, stdout: '', stderr: msg(err), isStdoutTruncated: false, isStderrTruncated: false }
  }
}

// ---- Sleep mode phase 8 (#844): the overnight driver ----
// Every decision is driver.ts's, from recorded state; here it is read for, then carried out. The
// counter is written before anything it allowed is done (assume it runs twice), and a counter that
// cannot be written stops the session rather than block on a count it did not keep.

type Enrolled = { record: SleepRecord; self: string; home: string; dir: string; current: string; now: number }

// Driven only while the Mac sleeps and the record names this session a worker (#840, H4).
// `seen` is a reading this minute already took, so the tick reads the record once (L91).
const enrolledNow = async ($: EngineInterface, seen?: SessionReading): Promise<Enrolled | null> => {
  const reading = seen ?? (await sleepNow($))
  if (reading.state !== 'asleep') return null
  const self = await $.session.id()
  if (!Array.isArray(reading.record.workers) || !reading.record.workers.includes(self)) return null
  const p = await sleepPaths($)
  return { record: reading.record, self, home: p.home, dir: p.dir, current: p.current, now: await $.clock.now() }
}

// What this session's commands did while a turn ran, and the night start /sleep owes it (#3136).
const mid = midTurn()

const confirming = confirmations()
const tellDeclined = (found: DeclineFor, noteFailed: string | null) => {
  const line = declinedLine(found.service, found.tools, noteFailed)
  if (found.calls.length) tell(confirming, found.calls, line)
  else mid.notes.push(line)
}

// Starts this session on the night's work in a turn of its own, as the driver starts one after a wait:
// for a start /sleep sent it from another session (#1242), and for the session /sleep ran in (#3136).
// Started only when the record names it a worker with a goal, read here, and, given `generation`, only
// for that night still. The turn starts once the calling hook is done, never from inside it. `lead` is
// notes for the model that open the prompt: this mod's own prompt passes none of its prompt.submit
// hooks, so held notes ride in its words, and go back to be held when it does not go in.
const startOwnNight = async ($: EngineInterface, generation?: string, lead: string[] = []): Promise<'started' | 'not a worker' | 'no goal' | 'another night'> => {
  const en = await enrolledNow($)
  if (!en) return 'not a worker'
  if (generation !== undefined && en.record.generation !== generation) return 'another night'
  const goal = goalOf(en.record, en.self)
  if (goal === null) return 'no goal'
  const where = await repoOf($)
  const text = [...lead, startPrompt(en.self, where.root ?? (await $.session.cwd()), goal)].join('\n\n')
  $.clock.after(0, () =>
    void whileHeld(heldBy($, 'night start', "the prompt starting the night's work"), () => $.prompt.submit({ text })).catch(err => {
      mid.notes.unshift(...lead)
      $.ui.log(`scope-modes: the night's work could not be started: ${msg(err)}`)
    }),
  )
  return 'started'
}

// A scope mode command typed while a turn runs (#3136): its answer is said at once in a toast, since
// Claude Code prints it only when the turn ends, and its notes are held in `mid` for the model's next
// tool result or prompt. Idle, the answer goes back as it was.
const commandAnswer = <R extends { text?: string; context?: readonly string[] }>($: EngineInterface, r: R): R => {
  if (mid.live && r.text) {
    try {
      $.ui.toast(midTurnToast(r.text))
    } catch (err) {
      $.ui.log(`scope-modes: a command's answer could not be said in a toast mid turn: ${msg(err)}`, { to: 'debug' })
    }
  }
  return answerMidTurn(mid, r)
}
// /sleep began a night: this session is started on it too (#3136), at once when no turn runs, else
// once its turn ends, unless the driver takes that turn on at a Stop first. A start that could not be
// made is said in the answer, with how Dan starts it himself.
const startHere = async ($: EngineInterface): Promise<string> => {
  try {
    const reading = await sleepNow($)
    if (reading.state !== 'asleep' || startNight(mid, reading.record.generation) === 'owed') return ''
    await startOwnNight($, reading.record.generation)
    return ''
  } catch (err) {
    return ` This session could not be started on the night's work (${msg(err)}): type "start the night's work" here to start it.`
  }
}
// The night owed to this session at its turn's end (#3136), started then; a failure is said in a toast,
// and nothing here throws past the turn's end it runs in (lessons review).
const startOwed = async ($: EngineInterface) => {
  const owed = turnEnded(mid)
  if (owed === undefined) return
  const lead = takeNotes(mid)
  try {
    if ((await startOwnNight($, owed, lead)) !== 'started') mid.notes.unshift(...lead)
  } catch (err) {
    mid.notes.unshift(...lead)
    const said = `Sleep mode is on, but this session could not be started on the night's work (${msg(err)}). Type "start the night's work" here to start it.`
    try {
      $.ui.toast(said)
    } catch (toastErr) {
      $.ui.log(`scope-modes: ${said} The toast saying so failed too: ${msg(toastErr)}`)
    }
  }
}

const queueScript = (home: string) => `${home}/.claude/hooks/lib/sleep-queue.sh`

const loadDriver = async ($: EngineInterface, en: Enrolled): Promise<DriverReading> => {
  const path = driverPath(en.dir, en.record.generation, en.self)
  try {
    if (!(await $.fs.exists(path))) return { state: 'none' }
    return readDriver(await $.fs.read(path), en.record.generation, en.self)
  } catch (err) {
    return { state: 'unreadable', why: `the driver's counter could not be read (${msg(err)})` }
  }
}

// null once written and read back whole; otherwise why not.
const saveDriver = async ($: EngineInterface, en: Enrolled, d: DriverRecord): Promise<string | null> => {
  const path = driverPath(en.dir, en.record.generation, en.self)
  const text = JSON.stringify(d)
  try {
    await run($, ['mkdir', '-p', path.slice(0, path.lastIndexOf('/'))])
    await $.fs.write(path, text)
    return (await $.fs.read(path)) === text ? null : 'it did not read back as written'
  } catch (err) {
    return msg(err)
  }
}

// The session's repository: its root, and owner/name from its origin, lower case as the queue keeps it.
// The root is the project's main working tree, which $.session.repo() gives even for a session in a
// linked worktree (measured on Claude Code 2.1.295, #996): the folder the overnight rules name to
// sleep-queue.sh, which claims by repository and makes each claim's worktree beside the primary
// checkout. The origin is read by mod-kit's one reader (#951); a reading that fails leaves the root known.
const repoOf = async ($: EngineInterface): Promise<{ root: string | null; slug: string | null }> => {
  let r: Awaited<ReturnType<EngineInterface['session']['repo']>>
  try {
    r = await $.session.repo()
  } catch {
    return { root: null, slug: null }
  }
  if (!r) return { root: null, slug: null }
  try {
    return { root: r.root, slug: (await $.modkit.repo({ root: r.root, remote: r.remote })).github?.toLowerCase() ?? null }
  } catch {
    return { root: r.root, slug: null }
  }
}

// The weekly reading, null when there is none (never a zero standing in for it, L706).
const usageNow = async ($: EngineInterface): Promise<{ weekly: number | null; usage: Record<string, unknown> | null }> => {
  try {
    const u = await $.session.usage()
    const w = u.rateLimits.find(r => r.kind === 'seven_day')
    return {
      weekly: w && Number.isFinite(w.percentUsed) ? w.percentUsed : null,
      usage: { ...(u.cost ? { costUsd: u.cost.usd } : {}), rateLimits: u.rateLimits.map(r => ({ kind: r.kind, percentUsed: r.percentUsed, ...(r.resetsAt ? { resetsAt: r.resetsAt } : {}) })) },
    }
  } catch {
    return { weekly: null, usage: null }
  }
}

// Tonight's notes as written, '' before the first, null when they cannot be read.
const notesNow = async ($: EngineInterface, en: Enrolled): Promise<string | null> => {
  const path = `${en.dir}/notes/${en.record.generation.replace(/[^\w.-]/g, '_')}.jsonl`
  try {
    return (await $.fs.exists(path)) ? await $.fs.read(path) : ''
  } catch {
    return null
  }
}

const claimNow = async ($: EngineInterface, en: Enrolled): Promise<ClaimReading> => {
  const r = await run($, ['bash', queueScript(en.home), 'claims'])
  if (r.exitCode !== 0) return { state: 'unknown', why: (r.stdout + r.stderr).trim().split('\n')[0]?.replace(/^refused\t-\t/, '') || `sleep-queue.sh claims exited ${r.exitCode}` }
  // Tonight's notes read after the claims (#3330): a session writes its done note before its claim
  // ends, so a claim read as held whose done note is already written is read as ended here.
  return heldClaim(r.stdout, en.self, await notesNow($, en))
}

// The work on the issue this session holds, as the queue reads it (`sleep-queue.sh work`): the tip
// of its sleep/ branch and the commits made in its reserved worktree, so a commit there is progress
// whoever made it, a subagent on a branch of its own included (#1119). Only its own claim: another
// worker's commits on its own claim are not this session's (#844). Nothing held reads as no work;
// null when unreadable.
const refsNow = async ($: EngineInterface, root: string | null, claim: ClaimReading, home: string): Promise<string | null> => {
  if (!root || claim.state !== 'held') return ''
  const r = await run($, ['bash', queueScript(home), 'work', root, String(claim.claim.issue)])
  return r.exitCode === 0 ? r.stdout : null
}

const mergedHere = new Map<string, number>()
const mergeOf = async ($: EngineInterface, pr: { repo: string; number: number }): Promise<OwnWork> => {
  const endpoint = prEndpoint(pr.repo.toLowerCase(), pr.number)
  const known = mergedHere.get(endpoint)
  if (known !== undefined) return { at: known, unread: [] }
  const unread = (why: string): OwnWork => ({ at: null, unread: [`whether PR #${pr.number} in ${pr.repo} merged could not be read: ${why}`] })
  const r = await ghAnyAccount($, ['api', endpoint])
  if ('failures' in r) return unread(ghSaid(r.failures[0] as GhRun))
  const answer = parsed(r.stdout)
  if (answer === undefined) return unread('its answer was not JSON')
  const at = mergedAtOf(answer)
  if (at !== null) mergedHere.set(endpoint, at)
  return { at, unread: [] }
}

const untoldWork = new Set<string>()
const workNow = async ($: EngineInterface, en: Enrolled, driver: DriverReading, fingerprint: string | null): Promise<OwnWork> => {
  if (driver.state !== 'ok' || seesProgress(driver.record, fingerprint, null, en.now)) return NO_WORK
  const night = en.record.generation
  const untold: OwnWork = { at: null, unread: untoldWork.has(night) ? ['this session committed or merged somewhere that could not be told'] : [] }
  const read = async (what: string, reading: () => Promise<OwnWork>): Promise<OwnWork> => {
    try {
      return await reading()
    } catch (err) {
      return { at: null, unread: [`${what} could not be read: ${msg(err)}`] }
    }
  }
  const commits = await read('the commits of this session', async () => {
    const own = await $.modkit.workingTree({ path: await $.session.cwd() })
    const noted = ((await $.state.get(nightTreesRef)).value ?? []).filter(t => t.night === night).map(t => t.root)
    const roots = [...new Set([...(own ? [own] : []), ...noted])]
    const r = await run($, ['bash', queueScript(en.home), 'commits', ...roots])
    if (r.exitCode !== 0) throw new Error(r.stderr.trim().split('\n')[0] || `sleep-queue.sh commits exited ${r.exitCode}`)
    return commitsRead(r.stdout)
  })
  if (seesProgress(driver.record, fingerprint, commits.at, en.now)) return commits
  const merges = await read('the merges of this session', async () => {
    const ran = ((await $.state.get(nightMergesRef)).value ?? []).filter(m => m.night === night)
    const prs = new Map([...(await openedOf($)), ...ran].map(p => [prEndpoint(p.repo.toLowerCase(), p.number), p]))
    return newestOf(await Promise.all([...prs.values()].map(p => mergeOf($, p))))
  })
  return newestOf([commits, merges, untold])
}

type WorkFrom = { night: string; home: string; cwd: string | null }
const workFrom = async ($: EngineInterface, agentId: unknown): Promise<WorkFrom | null> => {
  let at: Omit<WorkFrom, 'cwd'> | null = null
  try {
    const en = await enrolledNow($)
    if (!en) return null
    at = { night: en.record.generation, home: en.home }
    if (agentId === undefined) return { ...at, cwd: await $.session.cwd() }
    const agent = ((await $.agent.list()) as readonly { id: string; cwd?: unknown }[]).find(x => x.id === agentId)
    return { ...at, cwd: typeof agent?.cwd === 'string' ? agent.cwd : null }
  } catch (err) {
    $.ui.log(`scope-modes: the folder this call runs in could not be read (${msg(err)})`, { to: 'debug' })
    return at && { ...at, cwd: null }
  }
}

const noteOwnWork = async ($: EngineInterface, raw: string, from: WorkFrom): Promise<void> => {
  const { night, home, cwd } = from
  try {
    const text = writtenOut(raw, home)
    const commands = await readCommands($, text)
    const dirs = dirsOf(commands, cwd ?? NO_FOLDER, home, text)
    const trees: ScopeModesNightTree[] = []
    for (const dir of new Set(commitFolders(commands, dirs))) {
      const root = dir === null ? null : await $.modkit.workingTree({ path: dir })
      if (root) trees.push({ night, root })
      else untoldWork.add(night)
    }
    const merges: ScopeModesNightMerge[] = []
    for (const m of mergesRun(commands, dirs)) {
      const repo = m.repo === undefined && m.dir !== null ? await folderRepo($, m.dir) : m.repo
      if (repo && m.number !== null) merges.push({ night, repo: repo.toLowerCase(), number: m.number })
      else untoldWork.add(night)
    }
    await addToList({ get: () => $.state.get(nightTreesRef), set: (l, v) => $.state.set(nightTreesRef, l, { ifVersion: v }) }, trees, (a, b) => a.night === b.night && a.root === b.root)
    await addToList({ get: () => $.state.get(nightMergesRef), set: (l, v) => $.state.set(nightMergesRef, l, { ifVersion: v }) }, merges, (a, b) => a.night === b.night && a.repo === b.repo && a.number === b.number)
  } catch (err) {
    untoldWork.add(night)
    $.ui.log(`scope-modes: where this call committed or merged could not be noted (${msg(err)}), so the overnight driver may not count it as progress`, { to: 'debug' })
  }
}

// Ends a claim through the queue, which writes the matching note (#905): null when ended, else why not.
const endClaim = async ($: EngineInterface, en: Enrolled, root: string | null, rel: Omit<Release, 'state'> & { state: Release['state'] | 'free' }): Promise<string | null> => {
  if (!root) return 'this session is not in a repository, so the queue cannot name the claim'
  // Marked as the driver's, so the queue's note of this end is never read back as the session's progress.
  let r
  try {
    r = await $.process.run(['bash', queueScript(en.home), 'release', root, String(rel.issue), en.self, rel.state, rel.why], { timeoutMs: RUN_MS, env: { SLEEP_NOTE_BY_DRIVER: '1' } })
  } catch (err) {
    return `sleep-queue.sh release could not be run (${msg(err)})`
  }
  if (r.exitCode === 0 && r.stdout.startsWith('released')) return null
  return (r.stdout + r.stderr).trim().split('\n')[0] || `sleep-queue.sh release exited ${r.exitCode}`
}

// The finding for a claim the queue would not end, by its issue, with the queue's answer.
const unendedNote = (slug: string | null, rel: Release, answer: string): Note =>
  ({ kind: 'finding', repo: slug, issue: rel.issue, text: `the claim on #${rel.issue} could not be ended as ${rel.state}: ${answer}` })

// Ends every claim a stop lets go of, in turn (#3342), and says each one the queue refused in a
// finding of its own, by issue, so every refusal is said once and none is joined into another's words.
const endEach = async ($: EngineInterface, en: Enrolled, where: { root: string | null; slug: string | null }, releases: readonly Release[]): Promise<Note[]> => {
  const said: Note[] = []
  for (const rel of releases) {
    const ended = await endClaim($, en, where.root, rel)
    if (ended) said.push(unendedNote(where.slug, rel, ended))
  }
  return said
}

// Every note the driver writes is marked as its own, so it is never read back as the session's progress.
const writeNotes = async ($: EngineInterface, en: Enrolled, notes: Note[], extra: Record<string, unknown> = {}) => {
  for (const n of notes) {
    try {
      await sleepNote($, en.current, { ...n, ...(n.kind === 'heartbeat' ? extra : {}), driver: true, at: en.now, by: en.self })
    } catch (err) {
      $.ui.log(`scope-modes: the overnight driver's ${n.kind} note could not be written: ${msg(err)}`, { to: 'debug' })
    }
  }
}

// A night worker leaving the queue at /wake-here (#4437), read from the Mac's record: the session no
// longer reads as asleep, so enrolledNow has stopped naming it a worker. Undefined for a session the
// record does not name one. What it gives back and what it notes are decided in wakehere.ts.
const leaveQueue = async ($: EngineInterface, record: SleepRecord, fresh: boolean): Promise<QueueLeft | undefined> => {
  const self = await $.session.id()
  if (!Array.isArray(record.workers) || !record.workers.includes(self)) return undefined
  const p = await sleepPaths($)
  const en: Enrolled = { record, self, home: p.home, dir: p.dir, current: p.current, now: await $.clock.now() }
  const where = await repoOf($)
  return giveBack({ claims: () => claimNow($, en), free: (issue, why) => endClaim($, en, where.root, { issue, state: 'free', why }), note: notes => writeNotes($, en, notes), repo: where.slug }, fresh)
}

// One at a time in this session: a Stop, an API error and the minute's tick each read the counter,
// decide and write it back, so two interleaved would lose one's count (assume it runs twice).
let driverChain: Promise<unknown> = Promise.resolve()
const oneAtATime = <T>(fn: () => Promise<T>): Promise<T> => {
  const p = driverChain.then(fn, fn)
  driverChain = p.catch(() => undefined)
  return p
}

// The nights this session was let stop, kept here too, so a stop whose counter could not be
// written is still a stop: the next Stop never blocks on the older count it would read back.
const stoppedHere = new Set<string>()
const stopKey = (en: Enrolled) => `${en.record.generation}/${en.self}`
// Parks the watchdog made but could not record on disk, by issue, said at the next Stop all the
// same. Each holds only its own words, never the saved ones joined in, so the Stop cannot say a
// saved park twice.
const parkedHere = new Map<string, Map<number, UnsavedPark>>()
// Each refused park the saved record holds since the last Stop, by issue. The next minute's try
// at the same issue takes the place of these words; the failure is never said a second time.
const refusedHere = new Map<string, Map<number, string>>()

// One Stop of an enrolled session: a block keeping it working, or null to let it stop.
// backgroundTasks is Claude Code's list of the session's work in flight sent with the stop, from which
// a running Monitor this session started is work (#2897, #4580).
const driveStop = ($: EngineInterface, backgroundTasks?: unknown): Promise<{ block: string } | null | 'not-driven'> =>
  oneAtATime(async () => {
    const en = await enrolledNow($)
    if (!en) return 'not-driven' as const
    if (stoppedHere.has(stopKey(en))) return null
    const where = await repoOf($)
    if (!where.root) {
      // The queue claims by repository, so a session in none has nothing to claim: it stops, said.
      stoppedHere.add(stopKey(en))
      await writeNotes($, en, [{ kind: 'stopped', text: 'this session is in no repository, so it has nothing to claim tonight' }])
      return null
    }
    let driver = await loadDriver($, en)
    const unsavedParks = parkedHere.get(stopKey(en))
    if (unsavedParks?.size && driver.state !== 'unreadable') {
      const base = driver.state === 'ok' ? driver.record : freshDriver(en.record.generation, en.self, en.now)
      driver = { state: 'ok', record: { ...base, parked: parkedWithUnsaved(base.parked, unsavedParks.values()) } }
    }
    parkedHere.delete(stopKey(en))
    refusedHere.delete(stopKey(en))
    const notesText = await notesNow($, en)
    const claim = await claimNow($, en)
    const u = await usageNow($)
    const fingerprint = progressOf(notesText, en.self, await refsNow($, where.root, claim, en.home))
    // What this session works toward tonight, as /sleep recorded it (#1242); with none it stops.
    const goal = goalOf(en.record, en.self)
    const busy = await busyNow($, backgroundTasks)
    const work = busy === null ? await workNow($, en, driver, fingerprint) : NO_WORK
    const d = decideStop({
      now: en.now, self: en.self, generation: en.record.generation, repo: where.slug, driver, fingerprint, notesText,
      weekly: u.weekly, claim, goal, rules: goal === null ? '' : overnightRules(en.self, where.root, goal), skew: skewMet,
      busy, workAt: work.at, workUnread: work.unread.join('; '),
    })
    if (d.kind === 'stop') stoppedHere.add(stopKey(en))
    // A rest is for the skew met so far: one met after it, in the turn it starts, is met anew (#1281).
    if (d.kind === 'rest') skewMet = null
    if (d.record) {
      const unsaved = await saveDriver($, en, d.record)
      // A rest that was not recorded would never be resumed, so it is a stop like a block's (#1281).
      if (unsaved && (d.kind === 'block' || d.kind === 'rest')) {
        stoppedHere.add(stopKey(en))
        const why = `the driver's counter could not be written (${unsaved}), so it stopped rather than block on a count it did not keep`
        // Every claim held is ended too, never left held by a session that has stopped (#3342): a
        // park the block decided is kept as decided, every other claim failed with this reason.
        const unended = await endEach($, en, where, endEvery(claim, 'failed', why, d.release))
        await writeNotes($, en, [{ kind: 'stopped', ...(where.slug ? { repo: where.slug } : {}), text: why }, ...unended])
        return null
      }
    }
    // A block ends at most the one claim it parks; a stop ends every claim held (#3342).
    const ended = d.release ? await endClaim($, en, where.root, d.release) : null
    const blockNotes = ended && d.release ? [unendedNote(where.slug, d.release, ended)] : []
    const stopNotes = d.kind === 'stop' ? await endEach($, en, where, d.releases) : []
    await writeNotes($, en, [...d.notes, ...blockNotes, ...stopNotes], u.usage ? { usage: u.usage } : {})
    // Said from what the queue answered, never before it (#925); its answer reaches the block only as data (#922).
    if (d.kind === 'block') return { block: blockTold(d, ended, { root: where.root, self: en.self }) }
    // #2511: a rest on the session's own background work loads nothing again; its report, or the tick, starts it.
    if (d.kind === 'rest' && !d.reload) {
      $.ui.log(`scope-modes: the overnight driver let this session rest: ${d.why}`, { to: 'debug' })
      return null
    }
    if (d.kind === 'rest') {
      // #1281: this mod's own manifest touched, so it loads again once the session is idle, against
      // the mod-kit loaded by then (measured on 2.1.302: a touch alone reloads a mod, at idle). The
      // time alone changes, so the sync carries nothing. A touch that fails leaves only mod-kit's own
      // pass to load it again, said in the night's notes.
      const touched = await run($, ['touch', '-c', `${$.plugin.root}/.claude-plugin/plugin.json`])
      if (touched.exitCode !== 0) await writeNotes($, en, [{ kind: 'finding', ...(where.slug ? { repo: where.slug } : {}), text: `this session's own manifest could not be touched to load its mods again (${touched.stderr.trim() || `touch exited ${touched.exitCode}`})` }])
      $.ui.log(`scope-modes: the overnight driver let this session rest: ${d.why}`, { to: 'debug' })
      return null
    }
    $.ui.log(`scope-modes: the overnight driver let this session stop: ${d.why}`, { to: 'debug' })
    return null
  })

// A turn that ended on an API error: wait it out, or stop, as driver.ts decides.
const driveFailure = ($: EngineInterface, error: string, message: string): Promise<void> =>
  oneAtATime(async () => {
    const en = await enrolledNow($)
    if (!en || stoppedHere.has(stopKey(en))) return
    const where = await repoOf($)
    const u = await usageNow($)
    const driver = await loadDriver($, en)
    const claim = await claimNow($, en)
    const d = decideFailure({ now: en.now, self: en.self, generation: en.record.generation, repo: where.slug, driver, error, message, weekly: u.weekly, claim })
    if (d.kind === 'stop') stoppedHere.add(stopKey(en))
    if (d.record) {
      const unsaved = await saveDriver($, en, d.record)
      if (unsaved) {
        // A wait that was not recorded would never be resumed: said, and the session stops, ending
        // every claim held as the decision would have, or as failed, never leaving one held (#3342).
        stoppedHere.add(stopKey(en))
        const why = `after the ${error} error the driver's counter could not be written (${unsaved}), so no retry was set`
        const unended = await endEach($, en, where, d.kind === 'stop' ? d.releases : endEvery(claim, 'failed', why))
        await writeNotes($, en, [{ kind: 'stopped', ...(where.slug ? { repo: where.slug } : {}), text: why }, ...unended])
        return
      }
    }
    const unended = d.kind === 'stop' ? await endEach($, en, where, d.releases) : []
    await writeNotes($, en, [...d.notes, ...unended])
  })

// Each minute: start a session again once its wait is over, and park a claim held past its active
// time even mid turn (the watchdog), said at the next Stop. The session is started again outside
// the one at a time queue, so the turn it starts can reach its own Stop.
const driverTick = async ($: EngineInterface, seen: SessionReading) => {
  // The words it is started again with, as resumeWords picks them: after an API error's wait, a rest
  // for mods out of step (#1281), or a rest on its own background work (#2511).
  const resume = await oneAtATime(async (): Promise<string | null> => {
    const en = await enrolledNow($, seen)
    if (!en || stoppedHere.has(stopKey(en))) return null
    const r = await loadDriver($, en)
    if (r.state !== 'ok') return null
    const d = { ...r.record }
    if (resumeDue(d, en.now)) {
      // Cleared and saved first, so a second tick never starts it twice.
      d.resumeAt = null
      return (await saveDriver($, en, d)) === null ? resumeWords(d) : null
    }
    if (d.stopped || d.resumeAt !== null) return null
    // Every claim held is timed from its own start, and one its session noted done is not held
    // (#3330). A done note landing after this read races the park below for the claim's next
    // entry, and the queue lets exactly one of the two land; either way the report reads the done.
    const over = overdueClaim(await claimNow($, en), d.waits, en.now)
    if (!over) return null
    const where = await repoOf($)
    const rel: Release = { issue: over.claim.issue, state: 'parked', why: stuckWhy(over.active) }
    // Several claims can now be parked a minute apart before the next Stop says so: each park is
    // added after any not yet said, never written over it (lessons review of feb6dd4).
    // A park the queue refused is tried again next minute, and its words then take the place of
    // that issue's saved refusal, so one failure is not said, and stored, once a minute until
    // the next Stop. A park the record could not take is kept by issue with only its own words,
    // and joined to the saved ones once, at the next Stop (lessons reviews of d137576, defdc10).
    const failed = await endClaim($, en, where.root, rel)
    const told = releaseTold('watchdog', rel, failed, { root: where.root, self: en.self })
    const key = stopKey(en)
    const saved = refusedHere.get(key) ?? new Map<number, string>()
    const unsaved = parkedHere.get(key) ?? new Map<number, UnsavedPark>()
    const earlier = saved.get(rel.issue)
    d.parked = parkedWith(d.parked, told, earlier)
    if ((await saveDriver($, en, d)) === null) {
      unsaved.delete(rel.issue)
      if (failed === null) saved.delete(rel.issue)
      else saved.set(rel.issue, told)
    } else unsaved.set(rel.issue, { told, earlier })
    refusedHere.set(key, saved)
    parkedHere.set(key, unsaved)
    return null
  })
  if (!resume) return
  try {
    await whileHeld(heldBy($, 'resume', "the prompt resuming this session's work after a wait"), () => $.prompt.submit({ text: resume }))
  } catch (err) {
    // Not started: due again at the next minute.
    await oneAtATime(async () => {
      const en = await enrolledNow($)
      if (!en) return
      const r = await loadDriver($, en)
      if (r.state === 'ok') await saveDriver($, en, { ...r.record, resumeAt: en.now })
    })
    $.ui.log(`scope-modes: the overnight driver could not start the session again: ${msg(err)}`, { to: 'debug' })
  }
}

// A rest on the session's own background work (#2511) is over once a main loop turn starts: the
// work's report starts one. Its resume is cleared then, so the minute's tick never starts a turn
// still running with words saying nothing has reported back (#2885 lessons review). The API error's
// wait and the rest for mods out of step expect no turn before their resume, so they are kept.
const restEndsAtTurn = ($: EngineInterface) =>
  oneAtATime(async () => {
    const en = await enrolledNow($)
    if (!en) return
    const r = await loadDriver($, en)
    if (r.state !== 'ok' || !r.record.waitingOn) return
    const unsaved = await saveDriver($, en, { ...r.record, resumeAt: null, waitingOn: null })
    if (unsaved) $.ui.log(`scope-modes: a turn started after a rest on background work, but the rest could not be ended (${unsaved}), so its resume may still start a turn`, { to: 'debug' })
  })

// ---- Power for the night (#844) ----
// /sleep refuses on battery, and holds `caffeinate -i` (no idle sleep) until the record's end, so the
// Mac never sleeps under the work. The hold ends by itself at `until`, and is let go at wake.

const caffeinatePid = (dir: string) => `${dir}/caffeinate.pid`

// What this Mac draws from now, read by power.ts from pmset (#844, #1545).
const powerNow = async ($: EngineInterface): Promise<Power> => powerOf(await run($, ['pmset', '-g', 'batt']))

// The overnight power watch (#1545), each minute in every session while asleep: a change of source
// is recorded as the next numbered file in the night's power folder, placed with `ln`, so of two
// sessions ticking at once exactly one records it, and only that one notifies. Recorded first and
// notified after, so a session started again reads the change and never sends it twice. Anything
// that cannot be read or written is logged and sends nothing, and the next minute tries again; a
// notifier that fails is logged. None of it ever ends sleep mode.
const powerMinute = async ($: EngineInterface, seen: SleepReading) => {
  if (seen.state !== 'asleep') return
  const now = await powerNow($)
  if (now.state === 'unknown') {
    $.ui.log(`scope-modes: the overnight power check could not tell what this Mac draws from: ${now.why}`, { to: 'debug' })
    return
  }
  const folder = `${(await sleepPaths($)).dir}/power/${seen.record.generation.replace(/[^\w.-]/g, '_')}`
  const ls = await run($, ['ls', folder])
  if (ls.exitCode !== 0 && !/No such file/i.test(ls.stderr)) {
    $.ui.log(`scope-modes: the overnight power check could not list tonight's power changes: ${ls.stderr.trim() || `ls exited ${ls.exitCode}`}`, { to: 'debug' })
    return
  }
  const changes: { name: string; text: string }[] = []
  for (const name of ls.exitCode === 0 ? ls.stdout.split('\n').filter(n => /^\d+$/.test(n)) : []) {
    try {
      changes.push({ name, text: await $.fs.read(`${folder}/${name}`) })
    } catch (err) {
      $.ui.log(`scope-modes: the overnight power check could not read tonight's power change ${name}: ${msg(err)}`, { to: 'debug' })
      return
    }
  }
  const last = lastSource(changes)
  if ('unknown' in last) {
    $.ui.log(`scope-modes: the overnight power check could not tell the last power source recorded: ${last.unknown}`, { to: 'debug' })
    return
  }
  const change = powerChange(last.last, now)
  if (!change) return
  const mk = await run($, ['mkdir', '-p', folder])
  if (mk.exitCode !== 0) {
    $.ui.log(`scope-modes: the overnight power check could not make tonight's power folder: ${mk.stderr.trim() || `mkdir exited ${mk.exitCode}`}`, { to: 'debug' })
    return
  }
  const tmp = `${folder}/.${last.n + 1}.${Math.random().toString(36).slice(2, 10)}.tmp`
  try {
    try {
      await $.fs.write(tmp, change.to)
    } catch (err) {
      $.ui.log(`scope-modes: the overnight power check could not record the change onto ${change.to}: ${msg(err)}`, { to: 'debug' })
      return
    }
    const ln = await run($, ['ln', tmp, `${folder}/${last.n + 1}`])
    // Another session recorded it first, and notifies for both.
    if (ln.exitCode !== 0 && /File exists/i.test(ln.stderr)) return
    if (ln.exitCode !== 0) {
      $.ui.log(`scope-modes: the overnight power check could not record the change onto ${change.to}: ${ln.stderr.trim() || `ln exited ${ln.exitCode}`}`, { to: 'debug' })
      return
    }
  } finally {
    await run($, ['rm', '-f', tmp])
  }
  const failed = await notify($, change.notice)
  if (failed) $.ui.log(`scope-modes: the Mac's power changed to ${change.to} while asleep, and the notification saying so could not be sent: ${failed}`, { to: 'debug' })
}

// Starts the hold; null when held, else why not (said in /sleep's answer).
const holdAwake = async ($: EngineInterface, dir: string, untilMs: number, now: number): Promise<string | null> => {
  const secs = Math.max(60, Math.ceil((untilMs - now) / 1000))
  const r = await run($, ['sh', '-c', 'caffeinate -i -t "$1" </dev/null >/dev/null 2>&1 & echo $!', 'sh', String(secs)])
  const pid = r.stdout.trim()
  if (r.exitCode !== 0 || !/^\d+$/.test(pid)) return `caffeinate could not be started (${r.stderr.trim() || `exit ${r.exitCode}`})`
  try {
    // Its number and its time, so wake stops only this hold, never a caffeinate that took the number later.
    await $.fs.write(caffeinatePid(dir), `${pid} ${secs}`)
  } catch (err) {
    return `caffeinate is holding the Mac awake until the night ends, but its process number could not be kept, so wake will not let it go early (${msg(err)})`
  }
  return null
}

// Lets the hold go: only the process recorded, and only while it is still that hold (L1011, L444).
const releaseAwake = async ($: EngineInterface, dir: string) => {
  const file = caffeinatePid(dir)
  try {
    if (!(await $.fs.exists(file))) return
    const [pid, secs] = (await $.fs.read(file)).trim().split(' ')
    if (pid && /^\d+$/.test(pid) && secs && /^\d+$/.test(secs)) {
      // Only while that number is still the very hold /sleep started: the same command, the same time.
      const ps = await run($, ['ps', '-p', pid, '-o', 'args='])
      if (ps.exitCode === 0 && ps.stdout.trim() === `caffeinate -i -t ${secs}`) await run($, ['kill', pid])
    }
    await run($, ['rm', '-f', file])
  } catch (err) {
    $.ui.log(`scope-modes: the night's caffeinate hold could not be let go: ${msg(err)}`, { to: 'debug' })
  }
}

// mod-kit's words for a checkout on no branch. Its branch reader holds a detached head unreadable,
// since a reader deciding what an edit may do must not guess; winding down asks something else,
// what to finish, and a detached head has no branch to finish (as it had before #980). The tests
// read with a byte for byte copy of mod-kit's reader, so a change to these words fails them.
const DETACHED = 'a detached head names no branch'

// What winding down finishes: the branch this session is on, read when it turns on, by mod-kit's one
// reader of where a checkout stands (#980). Not in a repository is an answer (nothing to finish); a
// read that fails is not, and is said (L11).
type TargetRead = ScopeModesTarget | null | { unreadable: string }
const readTarget = async ($: EngineInterface): Promise<TargetRead> => {
  const b = await sessionCheckout($)
  if (!b) return null
  // A read that threw names no checkout at all.
  if (!('root' in b)) return { unreadable: b.unreadable }
  // The checkout winding down reads (gh's folder, the branch and worktree lists, uncommitted work)
  // is the session's own, mod-kit's `root`, a linked worktree's own folder included (#996): the
  // uncommitted work it must finish is there. The branch and worktree lists and gh's repository are
  // the same from any worktree of the project. Not $.session.repo().root, which is the main working
  // tree even from a linked worktree (measured on Claude Code 2.1.295), whose changes are another
  // session's.
  if ('unreadable' in b && b.unreadable !== DETACHED) return { unreadable: b.unreadable }
  const kept = await keptPlace($)
  if ('unreadable' in b) return { root: b.root, branch: '', isDefault: true, issues: [], pr: null, ...kept }
  return { root: b.root, branch: b.branch, isDefault: b.isDefault, issues: b.issues, pr: null, ...kept }
}

// The main working tree, as $.session.repo() names it even from a linked worktree, or undefined
// when it names none or cannot be read.
const mainTree = async ($: EngineInterface): Promise<string | undefined> => {
  try {
    return (await $.session.repo())?.root ?? undefined
  } catch {
    return undefined
  }
}
// Where the finish check reads once the session's own folder is gone (#1059): the main working tree
// and the repository's name, kept with the target when winding down turns on, since a session whose
// folder was removed may no longer be able to say either.
const keptPlace = async ($: EngineInterface): Promise<{ main?: string; repo?: string }> => {
  const main = await mainTree($)
  const repo = await sessionSlug($)
  return { ...(main ? { main } : {}), ...(repo ? { repo } : {}) }
}
// Whether a folder is there. A look that throws counts it there, so the read goes ahead as it did
// before #1059 and a failure is said by the read itself.
const isThere = async ($: EngineInterface, path: string): Promise<boolean> => {
  try {
    return await $.fs.exists(path)
  } catch {
    return true
  }
}

type ClosingRef = { number?: number; repository?: { name?: string; nameWithOwner?: string; owner?: { login?: string } } }
type PrJson = {
  number?: number
  state?: string
  url?: string
  headRefName?: string
  headRefOid?: string
  closingIssuesReferences?: ClosingRef[]
  closedAt?: string
  comments?: PrComment[]
  body?: string
}

type IsItLiveNoun = { verdict: (q: { repo: string; pr: number }) => Promise<{ state: DeployState } | null> }

// The deploy as is it live's card for this PR says (#687), never Claude's word. The repository is
// the one GitHub's own link for the PR names. An absent mod is unmeasured, never live; a read that
// throws (a withheld noun, a state that cannot be read) is said as unreadable.
const readDeploy = async ($: EngineInterface, pr: { number: number; url?: string }): Promise<Reading['deploy']> => {
  // Read by mod-kit's one reader of a github.com link (#961), as is it live keys its cards.
  let repo: string | null
  try {
    repo = pr.url ? await $.modkit.linkRepo({ link: pr.url }) : null
  } catch (err) {
    return { unreadable: `GitHub's link for PR #${pr.number} could not be read (${msg(err)})` }
  }
  if (!repo) return { unreadable: `GitHub gave no link for PR #${pr.number}` }
  try {
    const v = await ($ as unknown as { isItLive: IsItLiveNoun }).isItLive.verdict({ repo, pr: pr.number })
    return v ? { state: v.state } : null
  } catch (err) {
    // A noun of $ may only be spelled at its call site (the engine refuses `in $` or reading
    // $.isItLive as a value), so absence is told by the call: a missing noun is a TypeError from
    // reading .verdict off undefined, while whatever the noun itself throws reaches here wrapped as
    // the engine's HooksError (measured in the tests). Either way it is never live. A loaded is it
    // live whose copy lacks verdict is said as the skew it is (#1281).
    const missing = missingOf(err)
    if (missing?.kind === 'noun') return { unmeasured: 'the is it live mod is not loaded' }
    if (missing) return { unmeasured: msg(err) }
    return { unreadable: msg(err) }
  }
}

// The PR a reading found, and the issues it closes or refers to with Refs (#1812), which the caller
// keeps for later checks and the agent rule; its
// link, when GitHub gave one, is what tells it apart from a PR this session opened (#856).
type Found = { number: number; closes: number[]; url?: string }
// closedAt and comments find a closed PR's recorded reason it will never merge (#1767).
// body names the issues it refers to without closing them, and its stated next step (#1812).
const PR_FIELDS = 'number,state,url,closingIssuesReferences,headRefName,headRefOid,closedAt,comments,body'

// What the finish check reads for one PR: the branch's own (found by its head) or one named by
// number, in `repo` when given (a PR this session opened, read in the repository its link names).
// The branch cleaned is the PR's own head where the target names no branch. A PR in another
// repository than the session's (`elsewhere`) has its branch on GitHub checked there, while its
// local branch and worktree live in a checkout this session cannot see, so they are said to be
// unreadable rather than read as gone from this one (lessons review of #714).
//
// The session's folder can be gone: winding down's own cleanup removes a worktree (#1059). A process
// started in a folder that is not there fails naming the command (posix_spawn 'gh'), never the
// folder, so a finished session was refused for ever, told gh could not start. Gone, the folder is
// wind down's own end state: GitHub is read by the repository's name from a folder that is there,
// the branch and worktree lists from the main working tree, and the uncommitted work went with it.
//
// How often GitHub is asked (#1037): each read spends the GraphQL allowance every gh command on the
// Mac shares (#1014), and the minute's check read every PR the session opened, plus one issue view
// per closing issue of each. So only what can still change is asked again: a merged PR read by its
// number never changes, so it is read once; a closing issue decides nothing until its PR merges, so
// it is read only then,
// and once closed is not read again while winding down stays on. A PR's reading is kept with when it
// was asked: a turn end (`fresh`) always asks again, while the minute's check asks again only once
// `wait` has passed, which starts at a minute and doubles, up to ten, each time the answer has not
// moved (an unchanged PR is waiting on its checks or on Dan). An answer that moved starts it at a
// minute again, and a read that failed keeps nothing, so the next minute asks again.
//
// The issues a merged PR worked are those it closes and those its description refers to with Refs,
// Ref or References (#1812), each read the same way. A number a Refs line names that GitHub
// says is a pull request (`PR`) is no issue to finish, and is not read again. An open issue's last
// comment is kept beside it (`last`), for what is left on it when the PR states no next step.
//
// A PR left as it is on Dan's recorded choice (#2433) can change only by being reopened or pushed to,
// yet a turn end read it again with the rest, every one. On 2026-11-07 a session with 19 folded PRs left
// closed ran out of the minute's looks before the last of them at every stop, said those as unreadable,
// and spent the next minute's looks on the same reads, for over half an hour. So a reading that showed
// one settled by his choice is kept (`keptByChoice`) when the policy holds a turn end's look, and the
// finish check reads those PRs after every other, so the looks go to what can still finish first. With
// a look to spare it is still read, so a PR reopened or pushed to from outside is seen as soon as there
// is one. A reading from before this session last ran a push or a reopen (`moves`, counted after each
// such call) is not kept that way: that call may have been to this PR, so only GitHub's answer now
// settles it. A PR never read is never kept.
type IssueSeen = 'OPEN' | 'CLOSED' | 'PR'
type PrSeen = { pr: PrJson | null; issues: Map<number, IssueSeen>; last: Map<number, string>; worked: number[]; askedAt: number; wait: number; moves: number }
const prSeen = new Map<string, PrSeen>()
// The pushes and reopens this session and its agents have run, counted after each such call ends.
let prMoves = 0
// Where a PR's reading is kept: by repository and number, or branch for the branch's own PR not yet found.
const prKey = (slug: string | undefined, t: Pick<ScopeModesTarget, 'pr' | 'branch'>) => `${(slug ?? '').toLowerCase()}|${t.pr ? `#${t.pr}` : `@${t.branch}`}`
/** Whether this kept reading is of a PR left as it is on Dan's choice, read since the session last pushed or reopened. */
const keptByChoice = (s: PrSeen | undefined, choice: ScopeModesLeftAsIs | undefined): boolean => {
  const pr = s?.pr
  if (!s || !pr || s.moves !== prMoves) return false
  const state = pr.state === 'MERGED' || pr.state === 'CLOSED' ? pr.state : 'OPEN'
  return leftByChoice({ state, ...(typeof pr.headRefOid === 'string' && pr.headRefOid ? { head: pr.headRefOid } : {}) }, choice)
}
const IDLE_MAX_MS = 10 * MIN
// The repository a closing reference's issue is in (#2065). gh answers it as {id, name, owner: {id,
// login}} and carries no nameWithOwner there (measured 2026-11-02), which is read first in case gh
// ever adds it. One naming no repository it can be read from is undefined, and kept as the PR's own.
const closingRepo = (x: ClosingRef): string | undefined => {
  const rp = x.repository
  if (typeof rp?.nameWithOwner === 'string' && rp.nameWithOwner.includes('/')) return rp.nameWithOwner
  const login = rp?.owner?.login
  return typeof login === 'string' && login && typeof rp?.name === 'string' && rp.name ? `${login}/${rp.name}` : undefined
}
// The issues a PR closes in `home`, its own repository. An issue it closes in another repository is
// not this repository's issue of that number (#2065), as a Refs line naming another repository is
// not (#1812): reading only the number held winding down on an unrelated issue here.
const closesOf = (pr: PrJson | null, home: string | undefined) =>
  (pr?.closingIssuesReferences ?? [])
    .filter(x => {
      const named = closingRepo(x)
      return !home || !named || named.toLowerCase() === home.toLowerCase()
    })
    .map(x => x.number)
    .filter((n): n is number => typeof n === 'number')
// The issues a PR worked (#1812): those it closes, then those its description refers to.
const workedOf = (pr: PrJson | null, home: string | undefined, repo: string | undefined) => [...new Set([...closesOf(pr, home), ...issueRefs(typeof pr?.body === 'string' ? pr.body : '', repo)])]
const settledIssue = (s: IssueSeen | undefined) => s === 'CLOSED' || s === 'PR'
// Nothing about it can change: merged, with every issue it worked closed. Only a PR read by its
// number: a lookup by branch asks which PR a branch has, which a new PR on that name changes.
const allSettled = (s: PrSeen, byNumber: boolean) => byNumber && s.pr?.state === 'MERGED' && s.worked.every(n => settledIssue(s.issues.get(n)))
const seenSaid = (s: Pick<PrSeen, 'pr' | 'issues' | 'worked'>) =>
  JSON.stringify([s.pr?.number, s.pr?.state, s.pr?.headRefOid, s.worked, [...s.issues], s.pr?.closedAt, Array.isArray(s.pr?.comments) ? s.pr.comments.length : 0])

// ---- A recorded reason a PR closed without merging will never merge (#1767) ----
// Dan would rather merge a closed PR, so winding down reopens and finishes it unless its closing
// comment, or his own earlier answer, names the PR that superseded it. A number in a comment may be an
// issue (#1716's named only #1702), so GitHub is asked whether each is a PR. The finish check and
// leave_pr_open both ask through closingReason and namedPr below, so they never disagree (L261).
type GhRead = (args: string[]) => Promise<{ exitCode: number; stdout: string; stderr: string }>
// GitHub's words for a number that is an issue, or nothing at all (measured 2026-10-26).
const NOT_A_PR = /Could not resolve to a PullRequest/
// What GitHub answered, by repository and number: a number never stops being a PR or an issue, so
// each is asked once a session.
const prNumbers = new Map<string, boolean>()
// A read of one that failed (#1777), by the same key: when, GitHub's words, and how long until the
// minute's check or a turn end asks again. The wait starts at a minute and is then the polling
// library's, doubled while the read keeps failing, up to winding down's ten minutes, so a number
// GitHub keeps failing on costs a few reads an hour rather than one a minute. leave_pr_open, one call
// Claude makes to put a question to Dan, asks anyway (`retry`).
type PrNumberFailed = { at: number; wait: number; said: string }
const prNumberFailed = new Map<string, PrNumberFailed>()
type Lookup = { retry?: boolean }
// Each read takes a look from the session's shared budget, as every winding down read does (#1482),
// and a failed one's words are handed back to it, so a rate limit answer pauses every loop.
const isPr = async ($: EngineInterface, gh: GhRead, repo: string | undefined, n: number, o: Lookup = {}): Promise<boolean | { unreadable: string }> => {
  const key = `${(repo ?? '').toLowerCase()}#${n}`
  const known = prNumbers.get(key)
  if (known !== undefined) return known
  const now = await $.clock.now()
  const failed = prNumberFailed.get(key)
  if (failed && !o.retry && now < failed.at + failed.wait)
    return { unreadable: `${failed.said}; GitHub is asked again in ${Math.ceil((failed.at + failed.wait - now) / 1000)}s` }
  const poll = await pollOf($)
  const held = await heldLook($, poll, now)
  if (held !== undefined) return { unreadable: held.said }
  const res = await gh(['pr', 'view', String(n), ...(repo ? ['--repo', repo] : []), '--json', 'number'])
  if (res.exitCode === 0 || NOT_A_PR.test(res.stderr)) {
    prNumbers.set(key, res.exitCode === 0)
    prNumberFailed.delete(key)
    if (poll) await answeredLook(poll).catch(err => pollFailed($, err))
    return res.exitCode === 0
  }
  const said = res.stderr.trim() || `gh exited ${res.exitCode}`
  let wait = MIN
  if (poll) {
    await failedLook(poll, now, res.stderr).catch(err => pollFailed($, err))
    if (failed)
      wait = await nextWaitMs(poll, failed.wait, false, { baseMs: MIN, maxMs: IDLE_MAX_MS }).catch(err => {
        pollFailed($, err)
        return MIN
      })
  }
  prNumberFailed.set(key, { at: now, wait, said })
  return { unreadable: said }
}
/** The first of `refs` GitHub says is a PR, undefined for none, or why that could not be read. */
const namedPr = async ($: EngineInterface, gh: GhRead, repo: string | undefined, refs: readonly PrRef[], where: string, o: Lookup = {}): Promise<PrRef | undefined | { unreadable: string }> => {
  for (const ref of refs) {
    const v = await isPr($, gh, ref.repo ?? repo, ref.number, o)
    if (typeof v === 'object') return { unreadable: `whether ${refSaid(ref)}, named in ${where}, is a PR: ${v.unreadable}` }
    if (v) return ref
  }
  return undefined
}
/**
 * Which repository each pull request link in `texts` names (#1777), asked of mod-kit's one reader of
 * a github.com link, which is async; or why one could not be read, never read as naming nothing.
 */
const linksIn = async ($: EngineInterface, texts: readonly string[], where: string): Promise<Map<string, string | null> | { unreadable: string }> => {
  const linked = new Map<string, string | null>()
  for (const text of texts)
    for (const { link } of prLinks(text)) {
      if (linked.has(link)) continue
      try {
        linked.set(link, await $.modkit.linkRepo({ link }))
      } catch (err) {
        return { unreadable: `which repository ${link}, linked in ${where}, names: ${msg(err)}` }
      }
    }
  return linked
}
/** The PRs Dan's own words name (#1767), by number or link (#1777), or why a link could not be read. */
const refsSaid = async ($: EngineInterface, text: string, own: PrRef, where: string): Promise<PrRef[] | { unreadable: string }> => {
  const linked = await linksIn($, [text], where)
  return 'unreadable' in linked ? linked : prRefs(text, own, linked)
}
/** A closed PR's closing comment naming a PR, newest first, quoted; undefined for none; or why it could not be read. */
const closingReason = async ($: EngineInterface, gh: GhRead, repo: string | undefined, pr: PrJson, o: Lookup = {}): Promise<NeverMerge | undefined | { unreadable: string }> => {
  if (typeof pr.number !== 'number') return undefined
  const comments = Array.isArray(pr.comments) ? pr.comments : []
  const where = `PR #${pr.number}'s closing comment`
  const read = { number: pr.number, ...(repo ? { repo } : {}), ...(typeof pr.closedAt === 'string' ? { closedAt: pr.closedAt } : {}), comments }
  // Only the links in the comments that may say why it closed are read: discussion before is not.
  const linked = await linksIn($, closingComments(read).map(c => c.body), where)
  if ('unreadable' in linked) return linked
  for (const c of closingComments(read, linked)) {
    const named = await namedPr($, gh, repo, c.refs, where, o)
    if (named && 'unreadable' in named) return named
    if (named) return { from: 'comment', pr: named, quote: quoteOf(c.body) }
  }
  return undefined
}

// THE ONE POLLING POLICY (#1482, hooks/lib/gh-poll.sh, reached through mod-kit's ghpoll.ts). On
// 2026-10-22 GitHub's burst limit refused every session on the account for about 40 minutes while one
// session's loops polled at once, and this minute's check is one such loop. So each read first takes
// a look from the session's shared budget, a failed read's error is handed back (a rate limit answer
// pauses every loop in the session), and the wait above is the library's: doubled while the PR has
// not moved, a minute again once it has, within winding down's own ceiling of ten minutes. A look the
// policy holds keeps the minute's last reading, never a turn end's, which only GitHub's answer now
// can finish (#1037), except a PR last read as left as it is on Dan's choice (#2433, keptByChoice).
// A policy that cannot be asked never stops the read: it is said once in the debug log, and the wait
// falls back to a minute.
let pollNoted = false
const pollOf = async ($: EngineInterface): Promise<Poll | undefined> => {
  const home = await $.env.get('HOME')
  return home ? { run: (argv, env) => $.process.run(argv, env ? { env } : {}), lib: pollLib(home), session: await $.session.id() } : undefined
}
const pollFailed = ($: EngineInterface, err: unknown) => {
  if (pollNoted) return
  pollNoted = true
  $.ui.log(`scope-modes: the polling policy (gh-poll.sh) could not be asked, so winding down reads its PRs without it: ${msg(err)}`, { to: 'debug' })
}
/**
 * Why the policy holds this look, in words (`said`) and by its cause (`why`: a rate limit pause, or
 * this session's loops having used the minute's looks, #2901), or undefined when the look is taken.
 */
const heldLook = async ($: EngineInterface, poll: Poll | undefined, now: number): Promise<{ said: string; why: 'pause' | 'cap' } | undefined> => {
  if (!poll) return undefined
  try {
    const t = await takeLook(poll, now)
    if (t.take) return undefined
    const secs = Math.ceil(t.waitMs / 1000)
    return t.why === 'pause'
      ? { why: t.why, said: `GitHub is not being asked: this session's looks are paused for its rate limit (${t.said || 'it refused a read'}), for ${secs}s more` }
      : { why: t.why, said: `GitHub is not being asked: this session's loops have used their looks for this minute, so for ${secs}s more` }
  } catch (err) {
    pollFailed($, err)
    return undefined
  }
}

// The merge runs of this session alive now (#2901, winddown.ts says why both halves): those Claude
// Code lists as running work of the session's that a process running the helper on this Mac
// confirms. Anything that cannot be read gives none, so the PR it is about holds the turn end, and
// is said in the debug log.
const mergeRunsAlive = async ($: EngineInterface, inFlight: unknown): Promise<MergeRun[]> => {
  const none = (why: string) => {
    $.ui.log(`scope-modes: no merge run of this session is taken as in hand, since ${why}`, { to: 'debug' })
    return []
  }
  const lines = runningCommands(inFlight)
  if (!lines) return none("Claude Code's list of work in flight sent with the stop is not a list")
  try {
    const listed: MergeRun[] = []
    for (const line of lines) listed.push(...mergeRunsIn(await readCommands($, line)))
    if (!listed.length) return []
    const p = await run($, ['pgrep', '-lf', 'merge-when-ready'])
    // pgrep's exit 1 is no process matched; any other failure is a list that could not be read.
    if (p.exitCode === 1) return []
    if (p.exitCode !== 0) return none(`pgrep could not list the processes running the helper (${p.stderr.trim() || `exit ${p.exitCode}`})`)
    const running: MergeRun[] = []
    for (const words of pgrepWords(p.stdout)) {
      const r = mergeRunOf(await $.modkit.mergeHelper({ words } as Cmd))
      if (r) running.push(r)
    }
    return liveRuns(listed, running)
  } catch (err) {
    return none(`a merge run's words could not be read (${msg(err)})`)
  }
}
/** The PR in hand, as said, when a live merge run of this session is merging PR `n` of `repo` (the session's own when undefined). */
const inHandFor = async ($: EngineInterface, runs: () => Promise<MergeRun[]>, repo: string | undefined, n: number): Promise<string | undefined> => {
  const own = await sessionSlug($)
  const home = repo ?? own
  if (!home) return undefined
  const merging = (await runs()).some(r => r.number === n && (r.repo ?? own?.toLowerCase()) === home.toLowerCase())
  return merging ? `PR #${n} in ${home}` : undefined
}

/** The files uncommitted in a checkout, by git status (#1051), or why they could not be read. */
const uncommittedIn = async ($: EngineInterface, root: string): Promise<string[] | { unreadable: string }> => {
  const st = await run($, ['git', '-C', root, ...STATUS_ARGS])
  return st.exitCode === 0 ? porcelainFiles(st.stdout) : { unreadable: st.stderr.trim() || `git status exited ${st.exitCode}` }
}

// The files this session or its agents wrote (#1108), noted after each call that ran (noteWritten):
// the list kept whole before #3418, which a session reloaded onto #3418 still holds, then each part
// noted since. Every path is kept, one naming nothing on disk included: a file this session removed
// names nothing and is still uncommitted work while git names its removal (#3418).
const writtenOf = async ($: EngineInterface): Promise<string[]> => {
  const out = [...((await $.state.get(writtenRef)).value ?? [])]
  const parts = (await $.state.get(writtenPartsRef)).value ?? 0
  for (let i = 0; i < parts; i++) out.push(...((await $.state.get({ plugin: 'scope-modes', key: 'writtenPart', id: String(i) })).value ?? []))
  return out
}
/**
 * The files uncommitted in a checkout split into this session's own, which it or its agents wrote, and
 * the rest (#1108): in a shared checkout the rest is another session's work, or a job's, never this
 * session's to finish. Every reader of uncommitted work while winding down asks this one.
 */
const uncommittedOwn = async ($: EngineInterface, root: string): Promise<{ own: string[]; others: string[] } | { unreadable: string }> => {
  const all = await uncommittedIn($, root)
  return Array.isArray(all) ? whoseFiles(all, root, await writtenOf($)) : all
}

// `choices` are Dan's recorded answers about PRs (#2433), the one about the PR read found by the
// repository its kept reading's link names and its number, as the finish check finds it.
// `into` are the branches this session pushed the target's branch into (#2533), whose PR is its PR
// when it has none of its own.
// `merging` gives this session's live merge runs (#2901), asked only of a turn end's read the
// minute's looks hold; absent, no PR is ever in hand.
type WindOpts = { repo?: string; elsewhere?: boolean; fresh?: boolean; inherited?: boolean; choices?: readonly ScopeModesLeftAsIs[]; into?: readonly string[]; merging?: () => Promise<MergeRun[]> }
const readWind = async ($: EngineInterface, t: ScopeModesTarget, o: WindOpts = {}): Promise<{ reading: Reading; found?: Found }> => {
  const { repo, elsewhere = false, fresh = false, inherited = false } = o
  const r: Reading = { branch: t.branch, isDefault: t.isDefault, pr: null, branchHere: false, branchOnGitHub: false, worktreeOnBranch: false, deploy: null, dirty: [], ...(inherited ? { inherited } : {}) }
  const gone = !(await isThere($, t.root))
  // Gone, the main working tree, where one is there, holds the branch and worktree lists.
  let main: string | undefined
  if (gone) for (const m of [t.main, await mainTree($)]) if (!main && m && m !== t.root && (await isThere($, m))) main = m
  const slug = repo ?? (gone ? (t.repo ?? (await sessionSlug($))) : undefined)
  const goneSaid = `the session's directory ${t.root} no longer exists`
  // Where a process starts: the session's folder while it is there; gone, a folder that is.
  const cwd = gone ? (main ?? (await $.env.get('HOME')) ?? undefined) : t.root
  const where = slug ? ['--repo', slug] : []
  let prUrl: string | undefined
  let found: Found | undefined
  // A start that fails in a folder gone since it was looked for is said as that folder (#1059).
  const startFailed = async (err: unknown) => {
    const missing = cwd && !(await isThere($, cwd)) ? (cwd === t.root ? goneSaid : `the folder ${cwd} no longer exists`) : undefined
    return { exitCode: -1, stdout: '', stderr: missing ?? msg(err), isStdoutTruncated: false, isStderrTruncated: false }
  }
  const gh = async (args: string[]) => $.process.run(['gh', ...args], { timeoutMs: RUN_MS, ...(cwd ? { cwd } : {}) }).catch(startFailed)
  // git reads the session's folder while it is there, and the main working tree once it is gone.
  const git = async (args: string[]) =>
    gone ? $.process.run(['git', ...(main ? ['-C', main] : []), ...args], { timeoutMs: RUN_MS, ...(cwd ? { cwd } : {}) }).catch(startFailed) : run($, ['git', '-C', t.root, ...args])
  // A branch that is not the session's (#1074) has no PR of the session's to read, and the default
  // branch is not a PR's branch, so neither is looked up on GitHub (#1037); a PR already found is.
  const readsPr = !!t.pr || (!inherited && !t.isDefault && !!t.branch)
  if (gone && !slug && readsPr) return { reading: { ...r, pr: { unreadable: `${goneSaid}, and no repository is named to read its PR in` } } }
  if (readsPr) {
    const now = await $.clock.now()
    const key = prKey(slug, t)
    const seen = prSeen.get(key)
    // Counted before GitHub is asked, so a push that ends during the read leaves this reading unkept.
    const moves = prMoves
    let pr: PrJson | null
    let issues: Map<number, IssueSeen>
    let last: Map<number, string>
    let worked: number[]
    const poll = seen && (allSettled(seen, !!t.pr) || (!fresh && now < seen.askedAt + seen.wait)) ? undefined : await pollOf($)
    const held = poll ? await heldLook($, poll, now) : undefined
    // A held look keeps the minute's last reading; a turn end's, or one with none, says why it has none,
    // unless its last reading was of a PR left as it is on Dan's choice (#2433).
    // One the minute's looks hold while a merge run of this session's is merging it is in hand (#2901).
    if (held !== undefined && (!seen || (fresh && !(t.pr && keptByChoice(seen, await seenChoice($, seen, slug, o.choices)))))) {
      const seenNumber: unknown = seen?.pr?.number
      const n = t.pr ?? (typeof seenNumber === 'number' ? seenNumber : undefined)
      const inHand = held.why === 'cap' && o.merging && typeof n === 'number' ? await inHandFor($, o.merging, slug, n) : undefined
      return { reading: { ...r, pr: { unreadable: held.said }, ...(inHand ? { inHand } : {}) } }
    }
    if (seen && (held !== undefined || allSettled(seen, !!t.pr) || (!fresh && now < seen.askedAt + seen.wait))) {
      pr = seen.pr
      issues = seen.issues
      last = seen.last
      worked = seen.worked
    } else {
      if (t.pr && seen?.pr?.state === 'MERGED') pr = seen.pr
      else {
        // By its number once found; else by its own branch, then by each branch this session pushed
        // it into (#2533), whose PR carries its commits.
        pr = null
        for (const head of t.pr ? [''] : [t.branch, ...(o.into ?? []).filter(b => b !== t.branch)]) {
          const res = t.pr
            ? await gh(['pr', 'view', String(t.pr), ...where, '--json', PR_FIELDS])
            : await gh(['pr', 'list', '--head', head, ...where, '--state', 'all', '--limit', '1', '--json', PR_FIELDS])
          if (res.exitCode !== 0) {
            if (poll) await failedLook(poll, now, res.stderr).catch(err => pollFailed($, err))
            return { reading: { ...r, pr: { unreadable: res.stderr.trim() || `gh exited ${res.exitCode}` } } }
          }
          try {
            const j = JSON.parse(res.stdout) as PrJson | PrJson[]
            const one = Array.isArray(j) ? j[0] : j
            pr = one && typeof one.number === 'number' ? one : null
          } catch {
            return { reading: { ...r, pr: { unreadable: 'gh answered something that is not JSON' } } }
          }
          if (pr) break
        }
      }
      issues = new Map(seen?.issues)
      last = new Map(seen?.last)
      // The PR's own repository, from GitHub's link for it. A link that cannot be read is said by the
      // reading below (#961), never here, so the repository it was read in stands in for it.
      const home = (await repoOfLink($, pr?.url).catch(() => undefined)) ?? slug
      worked = workedOf(pr, home, slug)
      const closing = closesOf(pr, home)
      // Its issues decide nothing until it has merged (outstanding reads them only then).
      if (pr?.state === 'MERGED')
        for (const n of worked) {
          if (settledIssue(issues.get(n))) continue
          const v = await gh(['issue', 'view', String(n), ...where, '--json', 'state,url,comments'])
          if (v.exitCode !== 0) {
            if (poll) await failedLook(poll, now, v.stderr).catch(err => pollFailed($, err))
            return { reading: { ...r, pr: { unreadable: `issue #${n}: ${v.stderr.trim()}` } } }
          }
          // An answer that is not JSON throws, and the finish check refuses the turn end on it.
          const j = JSON.parse(v.stdout) as { state?: string; url?: string; comments?: { body?: string }[] }
          // gh issue view answers for a pull request too, with a pull link: a Refs line naming one
          // names no issue to finish (a closing reference is always an issue).
          if (!closing.includes(n) && typeof j.url === 'string' && /\/pull\/\d+$/.test(j.url)) {
            issues.set(n, 'PR')
            continue
          }
          issues.set(n, j.state === 'CLOSED' ? 'CLOSED' : 'OPEN')
          const comments = Array.isArray(j.comments) ? j.comments : []
          const said = comments.length ? String(comments[comments.length - 1]?.body ?? '') : ''
          if (said.trim()) last.set(n, said)
          else last.delete(n)
        }
      const moved = !seen || seenSaid(seen) !== seenSaid({ pr, issues, worked })
      let wait = MIN
      if (poll) {
        try {
          wait = await nextWaitMs(poll, seen?.wait ?? MIN, moved, { baseMs: MIN, maxMs: IDLE_MAX_MS })
          await answeredLook(poll)
        } catch (err) {
          wait = MIN
          pollFailed($, err)
        }
      }
      prSeen.set(key, { pr, issues, last, worked, askedAt: now, wait, moves })
    }
    if (pr) {
      if (!r.branch && typeof pr.headRefName === 'string') r.branch = pr.headRefName
      const state = pr.state === 'MERGED' || pr.state === 'CLOSED' ? pr.state : 'OPEN'
      const closes = closesOf(pr, (await repoOfLink($, pr.url).catch(() => undefined)) ?? slug)
      const body = typeof pr.body === 'string' ? pr.body : ''
      // Each issue it worked (#1812), a pull request a Refs line named left out; an open one carries
      // what is left on it, from the PR's stated next step or the issue's last comment.
      const issuesSaid = worked.flatMap((n): IssueRead[] => {
        const s = issues.get(n)
        if (s === 'PR') return []
        if (s === 'CLOSED') return [{ number: n, state: 'CLOSED' }]
        const left = whatIsLeft(body, n, last.get(n))
        return [{ number: n, state: 'OPEN', ...(left ? { left } : {}) }]
      })
      r.pr = {
        number: pr.number as number,
        state,
        ...(typeof pr.headRefOid === 'string' && pr.headRefOid ? { head: pr.headRefOid } : {}),
        issues: state === 'MERGED' ? issuesSaid : [],
      }
      prUrl = typeof pr.url === 'string' ? pr.url : undefined
      // An agent may be sent about every issue it worked, one it refers to as much as one it closes
      // (#1812), since winding down holds for both until they are finished.
      found = { number: pr.number as number, closes: [...new Set([...closes, ...worked])], url: prUrl }
      // A closed PR is reopened and finished unless its closing comment names the PR that
      // superseded it (#1767); a number GitHub cannot place is said, never read as no reason.
      if (state === 'CLOSED') {
        const reason = await closingReason($, gh, slug, pr)
        if (reason && 'unreadable' in reason) return { reading: { ...r, pr: { unreadable: reason.unreadable } }, found }
        if (reason && r.pr && !('unreadable' in r.pr)) r.pr = { ...r.pr, neverMerge: reason }
      }
    }
  }
  // The session's own branch with no PR found (#2533): gone both here and from GitHub, nothing of it is
  // left to put in one. Asked here first, so a branch still here costs one git call; a read that fails
  // is never read as gone, so the branch holds as before.
  if (readsPr && !t.pr && r.pr === null && r.branch && !(gone && !main)) {
    if ((await branchHere(git, r.branch)) === false) {
      if ((await githubBranch(git, 'origin', r.branch)) === 'not on GitHub') r.branchGone = true
    }
  }
  // The deploy and the cleanup are read only once the PR is merged, so an open PR costs one gh call a check.
  if (r.pr && !('unreadable' in r.pr) && r.pr.state === 'MERGED') {
    r.deploy = await readDeploy($, { number: r.pr.number, url: prUrl })
    if (!r.branch) {
      // Every branch would match an empty name, so a PR GitHub gives no branch for is said.
      const none = { unreadable: `GitHub named no branch for PR #${r.pr.number}` }
      return { reading: { ...r, branchHere: none, branchOnGitHub: none, worktreeOnBranch: none }, found }
    }
    // Gone with no checkout left to name origin, GitHub is asked by the repository's name.
    const url = (elsewhere || (gone && !main)) && slug ? `https://github.com/${slug}.git` : 'origin'
    const onGitHub = await githubBranch(git, url, r.branch)
    r.branchOnGitHub = isUnread(onGitHub) ? { unreadable: onGitHub.unread } : onGitHub !== 'not on GitHub'
    if (elsewhere) {
      const unseen = { unreadable: `PR #${r.pr.number} is in ${repo ?? 'another repository'}, whose checkout this session cannot see` }
      return { reading: { ...r, branchHere: unseen, worktreeOnBranch: unseen }, found }
    }
    if (gone && !main) {
      // The main working tree kept when winding down turned on is gone too: no checkout of the
      // project is left to hold the branch or a worktree on it. With none kept, nothing says so.
      const lists: boolean | { unreadable: string } = t.main ? false : { unreadable: `${goneSaid}, and no other checkout of its repository is known to read it in` }
      return { reading: { ...r, branchHere: lists, worktreeOnBranch: lists }, found }
    }
    const here = await branchHere(git, r.branch)
    r.branchHere = isUnread(here) ? { unreadable: here.unread } : here
    const wt = await git(['worktree', 'list', '--porcelain'])
    r.worktreeOnBranch = wt.exitCode === 0 ? wt.stdout.split('\n').includes(`branch refs/heads/${r.branch}`) : { unreadable: wt.stderr.trim() }
  }
  // Gone, the folder took its uncommitted work with it: nothing is left there to commit.
  // Only what this session wrote is its unfinished work; the rest is kept to be said once (#1108).
  // With no PR, on any branch: the session's own one gone or left on Dan's answer counts it too (#2533).
  if (r.pr === null && !gone && !t.pr) {
    const split = await uncommittedOwn($, t.root)
    if ('unreadable' in split) r.dirty = split
    else {
      r.dirty = split.own
      if (split.others.length) r.notMine = split.others
    }
  }
  return { reading: r, found }
}

const openedOf = async ($: EngineInterface) => (await $.state.get(openedRef)).value ?? []
// owner/name of the session folder's origin, in the case written, read by mod-kit's one reader
// (#951); undefined when it names none or cannot be read.
const sessionSlug = async ($: EngineInterface): Promise<string | undefined> => {
  try {
    const r = await $.session.repo()
    return (r ? (await $.modkit.repo({ root: r.root, remote: r.remote })).github : null) ?? undefined
  } catch {
    return undefined
  }
}
const sameList = (a: readonly number[] | undefined, b: readonly number[]) => (a ?? []).join(',') === b.join(',')

// The target with the PR a reading found for its branch, kept so later checks and the agent rule
// know it, and so turning winding down on again never loses it (#702).
const keepFound = async ($: EngineInterface, t: ScopeModesTarget, found: Found | undefined): Promise<ScopeModesTarget> => {
  if (!found || (t.pr === found.number && sameList(t.closes, found.closes))) return t
  const kept = { ...t, pr: found.number, closes: found.closes }
  await $.state.set(targetRef, kept)
  return kept
}

// Dan's own pick to close a PR unmerged (#3779), whose rules are closedecision.ts's: this mod's
// record of his answers, its repository and link reader and its one way of asking GitHub whether a
// number is a PR (namedPr, budgeted as every such read is, #1777), each spelled here. gh starts in
// the home folder, since the session's own may be a worktree winding down has removed (#1059).
const pickedIo = ($: EngineInterface, o: Lookup = {}): PickedIo & PlaceIo => {
  const gh: GhRead = async args => {
    const home = await $.env.get('HOME')
    return $.process.run(['gh', ...args], { timeoutMs: RUN_MS, ...(home ? { cwd: home } : {}) }).catch(err => ({ exitCode: -1, stdout: '', stderr: msg(err) }))
  }
  return {
    slug: () => sessionSlug($),
    opened: () => openedOf($),
    // Asked only of a PR he picked to close that a later picker of his names again.
    state: async (repo, number) => {
      const res = await gh(['pr', 'view', String(number), '--repo', repo, '--json', 'state'])
      if (res.exitCode !== 0) return { unreadable: res.stderr.trim() || `gh exited ${res.exitCode}` }
      try {
        return String((JSON.parse(res.stdout) as { state?: unknown }).state ?? '')
      } catch {
        return { unreadable: 'GitHub answered something that is not JSON' }
      }
    },
    linkRepo: link => $.modkit.linkRepo({ link }),
    left: () => $.state.get(leftOpenRef),
    setLeft: (all, ifVersion) => $.state.set(leftOpenRef, all, { ifVersion }),
    log: line => $.ui.log(`scope-modes: ${line}`, { to: 'debug' }),
    named: (repo, refs, where) => namedPr($, gh, repo, refs, where, o),
  }
}
// owner/name a PR's link names, read by mod-kit's one reader of a github.com link (#961), or
// undefined for no link or none it names.
const repoOfLink = async ($: EngineInterface, url: string | undefined): Promise<string | undefined> => (url ? ((await $.modkit.linkRepo({ link: url })) ?? undefined) : undefined)
// Dan's answer about the PR a kept reading is of (#2433): by the repository its link names, else the
// one it was read in, and its number; with neither there is no answer to find, so nothing is kept.
const seenChoice = async ($: EngineInterface, s: PrSeen, slug: string | undefined, choices: readonly ScopeModesLeftAsIs[] = []): Promise<ScopeModesLeftAsIs | undefined> => {
  const n = s.pr?.number
  if (typeof n !== 'number') return undefined
  const home = (await repoOfLink($, typeof s.pr?.url === 'string' ? s.pr.url : undefined).catch(() => undefined)) ?? slug
  return home ? choiceFor(choices, home, n) : undefined
}
// How a PR left as it is on Dan's choice is listed: by number, repository and the reason he was asked
// about, those left open and those left closed (#1033) each in a sentence of its own.
const keptLine = (d: ScopeModesLeftAsIs) => `PR #${d.number} in ${d.repo} (${d.why})`
const keptSaid = (kept: readonly ScopeModesLeftAsIs[], whose: string): string => {
  const open = kept.filter(d => !isLeftClosed(d)).map(keptLine)
  const closed = kept.filter(isLeftClosed).map(keptLine)
  return `${open.length ? ` Left open by ${whose} choice: ${open.join('; ')}.` : ''}${closed.length ? ` Left closed by ${whose} choice: ${closed.join('; ')}.` : ''}`
}
// Every turn end names each PR Dan chose to close unmerged and quotes his answer (#3779), in the
// transcript, where it stays: one the turn end's own refusal lists as left closed is not said twice.
// A record that cannot be read is said too, never passed over.
const sayPicks = async ($: EngineInterface, refusal = '') => {
  try {
    const said = picksSaid((await $.state.get(leftOpenRef)).value ?? [], d => refusal.includes(keptLine(d)))
    if (said) $.ui.log(said)
  } catch (err) {
    $.ui.log(`Scope modes could not read the record of Dan's answers at this turn end (${msg(err)}), so a pull request he chose to close unmerged is not named here.`)
  }
}

// The branches this session made its own (#1074): created, committed to or pushed.
const branchesOf = async ($: EngineInterface) => (await $.state.get(branchesRef)).value ?? []
const leftBranchOf = async ($: EngineInterface) => (await $.state.get(leftBranchRef)).value ?? []
const cleanupOf = async ($: EngineInterface) => (await $.state.get(cleanupRef)).value ?? []
// A branch the checkout is on that this session neither created, committed to nor pushed (#1074): its
// checkout sitting on it says nothing about whose it is, so it has nothing of the session's to finish.
const inheritedBranch = (t: ScopeModesTarget, mine: readonly string[]) => !t.isDefault && !!t.branch && t.pr === null && !mine.includes(t.branch)

// What is still to do and what Dan chose to leave as it is, or null when winding down is not on.
// `fresh` asks GitHub again about everything that can still change (a turn end); the minute's check
// asks only once a PR's wait has passed (#1037). `inFlight` is Claude Code's list of the session's
// work in flight a turn end was sent with (#2901), from which a PR can be in hand.
const check = ($: EngineInterface, fresh = false, inFlight?: unknown): Promise<Checked | null> => {
  if (checking && (checkingFresh || !fresh)) return checking
  // A turn end waits for a minute's check under way, then asks afresh.
  if (checking) return checking.then(() => check($, true, inFlight))
  checkingFresh = fresh
  // Read once a check, and only when a held read asks.
  let runs: Promise<MergeRun[]> | undefined
  const merging = inFlight === undefined ? undefined : () => (runs ??= mergeRunsAlive($, inFlight))
  checking = (async (): Promise<Checked | null> => {
    if ((await scopeOf($)) !== 'WINDING DOWN') return null
    let t = (await $.state.get(targetRef)).value ?? null
    if (t && 'unreadable' in t) {
      const again = await readTarget($)
      await $.state.set(targetRef, again)
      if (again && 'unreadable' in again) return { left: [`what this session is working on could not be read (${again.unreadable})`], kept: [], keptBranches: [] }
      t = again
    }
    // Outside a repository there is no PR, branch or deploy to finish.
    if (!t) return { left: [], kept: [], keptBranches: [] }
    // A check that throws must refuse the turn end: a Stop hook that fails is skipped, which would
    // let the turn end unfinished (L42).
    try {
      const mine = await branchesOf($)
      // On its default branch, or a branch that is not its own (#1074), with no PR, the session may
      // have moved onto a branch since winding down turned on (#702): follow it there.
      if ((t.isDefault || inheritedBranch(t, mine)) && t.pr === null) {
        const now = await readTarget($)
        if (now && !('unreadable' in now) && now.branch !== t.branch) {
          t = now
          await $.state.set(targetRef, t)
        }
      }
      // A PR is left as it is only on Dan's own answer to leave_pr_open, recorded against its
      // repository and number: open at its head (#917), or closed without merging (#1033). With none
      // recorded, #856's default holds and it is outstanding. A branch is left as it is only on his
      // answer to leave_branch, by repository and name (#1074). His own pick to close a PR unmerged
      // (#3779) is on the same record, and counts once GitHub has placed any other number its picker
      // named; why one is still unplaced is said with its PR.
      const { choices, unread: unplaced } = await placePicked(pickedIo($))
      // The branches this session pushed its branch into (#2533): with no PR of its own, theirs is its PR.
      const ownBranch = t.branch
      const into = ((await $.state.get(pushedIntoRef)).value ?? []).filter(p => p.from === ownBranch).map(p => p.to)
      const { reading, found } = await readWind($, t, { fresh, inherited: inheritedBranch(t, mine), choices, into, ...(merging ? { merging } : {}) })
      t = await keepFound($, t, found)
      const branchChoices = await leftBranchOf($)
      const kept: ScopeModesLeftAsIs[] = []
      const keptBranches: ScopeModesLeftBranch[] = []
      const inHand: string[] = []
      const toDo = (r: Reading, repo: string | undefined) => {
        if (r.inHand) inHand.push(r.inHand)
        const pr = r.pr
        const d = repo && pr && !('unreadable' in pr) ? choiceFor(choices, repo, pr.number) : undefined
        const b = repo && r.branch ? branchChoiceFor(branchChoices, repo, r.branch) : undefined
        const choiceUnread = d ? unplaced.get(d) : undefined
        const withChoice: Reading = { ...r, ...(d ? { choice: d } : {}), ...(choiceUnread ? { choiceUnread } : {}), ...(b ? { branchLeft: b } : {}) }
        if (d && settledByDan(withChoice)) kept.push(d)
        // Said as kept by his choice only where his answer settled something (lessons review).
        if (b && settledByBranchChoice(withChoice) && !keptBranches.includes(b)) keptBranches.push(b)
        return outstanding(withChoice)
      }
      const left = toDo(reading, (await repoOfLink($, found?.url)) ?? (choices.length || branchChoices.length ? await sessionSlug($) : undefined))
      // Winding down finalizes everything the session has open, so every PR this session opened is
      // outstanding until merged, whether or not the session's own branch has a PR (#856: a session
      // whose branch PR was finished parked three PRs it had opened "waiting on you"). An agent's in a
      // worktree the session is not in is included (#702). Only PRs this session's own gh pr create
      // printed are here (noteOpened), so another session's PRs never hold it. The branch's own PR,
      // read above, is matched by its link and not read twice.
      const opened = await openedOf($)
      // The session's own repository, to tell a PR opened here from one opened in another; a
      // remote that cannot be read counts every PR as elsewhere, so nothing is read as cleaned.
      const own = opened.length ? await sessionSlug($) : undefined
      const ownLink = found?.url?.toLowerCase()
      // Those last read as left as it is on Dan's choice are read after the rest (#2433), so the
      // minute's looks go first to the PRs that can still finish.
      const keptNow = (o: ScopeModesOpened) => keptByChoice(prSeen.get(prKey(o.repo, { pr: o.number, branch: '' })), choiceFor(choices, o.repo, o.number))
      for (const o of [...opened.filter(x => !keptNow(x)), ...opened.filter(keptNow)]) {
        const elsewhere = !own || own.toLowerCase() !== o.repo.toLowerCase()
        // The branch's own PR by its link, or, where GitHub gave none, by its number in this repository.
        const isBranchPr = ownLink ? ownLink === `https://github.com/${o.repo}/pull/${o.number}`.toLowerCase() : !!found && !elsewhere && found.number === o.number
        if (isBranchPr) continue
        const one = await readWind($, { root: t.root, branch: '', isDefault: false, issues: [], pr: o.number, ...(t.main ? { main: t.main } : {}) }, { repo: o.repo, elsewhere, fresh, choices, ...(merging ? { merging } : {}) })
        if (one.found && !sameList(o.closes, one.found.closes)) {
          const closes = one.found.closes
          await $.state.set(openedRef, (await openedOf($)).map(x => (x.repo === o.repo && x.number === o.number ? { ...x, closes } : x)))
        }
        left.push(...toDo(one.reading, o.repo))
      }
      // One unreadable GitHub answers every read the same way, said once.
      return { left: [...new Set(left)], kept, keptBranches, ...(reading.notMine ? { notMine: reading.notMine } : {}), ...(inHand.length ? { inHand } : {}) }
    } catch (err) {
      return { left: [`the finish check failed (${msg(err)})`], kept: [], keptBranches: [] }
    }
  })().finally(() => {
    checking = undefined
    checkingFresh = false
  })
  return checking
}

// How the branches Dan chose to leave as they are (#1074) are listed, apart from the PRs.
const keptBranchesSaid = (kept: readonly ScopeModesLeftBranch[], whose: string): string =>
  kept.length ? ` Left as it is by ${whose} choice: ${kept.map(b => `the branch ${b.branch} in ${b.repo} (${b.why})`).join('; ')}.` : ''

const finish = async ($: EngineInterface, c: Checked) => {
  await $.state.set(scopeRef, null)
  await $.state.set(targetRef, null)
  await showModes($)
  // Files this session did not write never held it (#1108), and are said here, the once.
  const notMine = c.notMine?.length ? ` Left uncommitted, since this session did not write them: ${filesSaid(c.notMine)}.` : ''
  $.ui.toast(`Wind down finished: safe to close this session.${keptSaid(c.kept, 'your')}${keptBranchesSaid(c.keptBranches, 'your')}${notMine}`)
}

// What the three questions winding down asks Dan about a branch or a pull request share (#3966).
// Their rules are branchasked.ts's: each is asked only with the answer the session recommends and
// why, shows the state read from git and GitHub when it is asked, never the call's account of it,
// and says what each answer does. An answer in Dan's own words is a choice of neither answer.
const stateRun = ($: EngineInterface): Run => argv => $.process.run(argv, { timeoutMs: RUN_MS })
/** The recommendation of a call recommendFault has passed. */
const recommended = (input: Record<string, unknown>) => ({ recommend: String(input.recommend).trim(), reason: reasonOf(input) })
/** Where the checkout holding a folder stands, for a question that reads it: a read that throws is a fact not read, as one that answers unreadable is. */
const checkoutAt = async ($: EngineInterface, path: () => string | Promise<string>) => {
  try {
    return await $.modkit.branch({ path: await path() })
  } catch (err) {
    return { unreadable: msg(err) }
  }
}
/** This session's checkout. */
const sessionCheckout = ($: EngineInterface) => checkoutAt($, () => $.session.cwd())
/** Where this Mac's side of a branch is read from: this session's checkout, and only for a branch of its own repository. */
const readFrom = (own: boolean, at: { root: string } | { unreadable: string } | null | undefined): { root: string } | Unread =>
  !own ? { unread: 'it is in another repository than this checkout' } : !at ? { unread: 'this session is in no repository' } : 'unreadable' in at ? { unread: at.unreadable } : { root: at.root }
const firstLine = (question: string) => question.split('\n')[0] ?? question

// leave_pr_open (#917, #1033): asks Dan whether a PR stays as it is rather than being merged, in the
// state GitHub gives for it when asked: an open PR left open, or a PR closed without merging left
// closed. Only his own "Leave it open" or "Leave it closed" is recorded, one answer per PR by its
// repository and number. Left open is recorded against the head commit read before he was asked, so
// a push after his answer is asked about again; left closed carries no head, since a closed PR
// merges nothing until it is reopened, and reopened it is open, which that answer never covers. Any
// other answer withdraws an earlier choice: with none, winding down waits on the PR until it is
// merged (#856). Nothing is asked while Dan is asleep (#841), nor about a PR that cannot be read or
// is merged, and then nothing is recorded. One table row per state, so both are asked and recorded
// by the one function below.
//
// A closed PR is asked about only on a recorded reason it will never merge (#1767): its closing
// comment, or Dan's own earlier words handed in as dan_said, naming a PR GitHub confirms is one. The
// question quotes that reason, and it is what is recorded and listed. With none, nothing is asked and
// Claude is told to reopen and finish it, as Dan would rather merge it.
//
// The answers are those of the question the PR's state calls for, so the recommendation is checked
// once GitHub has given that state. What is recorded as the reason an open PR was left is the
// session's reason only when leaving was what it recommended.
type AsIs = {
  /** His answer that leaves the PR as it is: the only one recorded. */
  keep: string
  /** The other choice offered, and what Claude is told it means. */
  other: string
  otherSaid: (pr: string) => string
  /** What is recorded from his keep answer, given the head commit read before he was asked. */
  record: (repo: string, number: number, why: string, head: string) => ScopeModesLeftAsIs
  keptSaid: (pr: string, head: string) => string
  /** What the PR would stay as, in the words of the answer ("open", "closed"). */
  as: string
  /** Whether a head commit is needed to record his answer: only an open PR is pushed to. */
  needsHead: boolean
}
const AS_IS: Record<'OPEN' | 'CLOSED', AsIs> = {
  OPEN: {
    keep: PR_ANSWERS.OPEN[0],
    other: PR_ANSWERS.OPEN[1],
    otherSaid: pr => `Dan said merge it: winding down waits on ${pr} until it is merged.`,
    record: (repo, number, why, head) => ({ repo, number, head, why }),
    keptSaid: (pr, head) => `Dan chose to leave ${pr} open at ${head.slice(0, 7)}: winding down counts it settled until it is pushed to again.`,
    as: 'open',
    needsHead: true,
  },
  CLOSED: {
    keep: PR_ANSWERS.CLOSED[0],
    other: PR_ANSWERS.CLOSED[1],
    otherSaid: pr => `Dan said reopen it: winding down waits on ${pr} until it is reopened and merged.`,
    record: (repo, number, why) => ({ repo, number, closed: true, why }),
    keptSaid: pr => `Dan chose to leave ${pr} closed: winding down counts it settled unless it is reopened.`,
    as: 'closed',
    needsHead: false,
  },
}
const leavePrOpen = async ($: EngineInterface, input: Record<string, unknown>): Promise<string> => {
  const number = Number(input.pr)
  if (!Number.isInteger(number) || number <= 0) return `"${String(input.pr ?? '')}" is not a PR number, so Dan was not asked and nothing was recorded.`
  const named = String(input.repo ?? '').trim()
  if (named && !/^[\w.-]+\/[\w.-]+$/.test(named)) return `"${named}" is not a repository (owner/name), so Dan was not asked and nothing was recorded.`
  const repo = named || (await sessionSlug($))
  if (!repo) return "This session's repository could not be read, so name the PR's repository (owner/name). Dan was not asked and nothing was recorded."
  const pr = `PR #${number} in ${repo}`
  const unread = (reason: string) => `${pr} could not be read (${reason}), so Dan was not asked and nothing was recorded: winding down still waits on it.`
  const gh: GhRead = args => $.process.run(['gh', ...args], { timeoutMs: RUN_MS }).catch(err => ({ exitCode: -1, stdout: '', stderr: msg(err) }))
  const res = await gh(['pr', 'view', String(number), '--repo', repo, '--json', 'number,state,url,headRefOid,headRefName,closedAt,comments'])
  if (res.exitCode !== 0) return unread(res.stderr.trim() || `gh exited ${res.exitCode}`)
  let read: PrJson
  try {
    read = JSON.parse(res.stdout) as PrJson
  } catch {
    return unread('GitHub answered something that is not JSON')
  }
  // Asked about the PR as GitHub has it now: a merged PR, or a state it does not know, has nothing to leave.
  const prState = read.state === 'OPEN' || read.state === 'CLOSED' ? read.state : undefined
  if (!prState) return `${pr} is ${String(read.state ?? 'in a state GitHub did not give')}, so there is nothing to leave as it is. Nothing was asked.`
  const asIs = AS_IS[prState]
  const head = typeof read.headRefOid === 'string' ? read.headRefOid : ''
  if (asIs.needsHead && !head) return unread('GitHub gave no head commit')
  // A closed PR is asked about, and recorded, only by a recorded reason it will never merge (#1767).
  let closedAs: string | undefined
  let closedWhy: string | undefined
  if (prState === 'CLOSED') {
    // His own pick to close it unmerged, in a picker that named it (#3779), already settles it, so
    // nothing more is asked; a number of that picker's GitHub could not place is asked about again now.
    const placed = await placePicked(pickedIo($, { retry: true }), d => d.number === number && d.repo.toLowerCase() === repo.toLowerCase())
    const had = choiceFor(placed.choices, repo, number)
    // One not kept as his choice (its picker named a second PR) settles nothing, and is said below.
    const notKept = had && isLeftClosed(had) && had.notKept ? ` ${had.why}, but that answer is not kept as his choice to close it: ${had.notKept}.` : ''
    if (had && isLeftClosed(had) && had.picked && !notKept) {
      const unplaced = placed.unread.get(had)
      return unplaced ? unread(unplaced) : `${pr} is already left closed by Dan's own choice (${had.why}), so he was not asked again: winding down counts it settled unless it is reopened.`
    }
    // Claude asks once, to put a question to Dan, so a read that failed is asked again now (#1777).
    let reason = await closingReason($, gh, repo, { ...read, number }, { retry: true })
    if (reason && 'unreadable' in reason) return unread(reason.unreadable)
    const danSaid = String(input.dan_said ?? '').trim()
    if (!reason && danSaid) {
      const where = "Dan's words given as dan_said"
      const refs = await refsSaid($, danSaid, { repo, number }, where)
      if ('unreadable' in refs) return unread(refs.unreadable)
      const ref = await namedPr($, gh, repo, refs, where, { retry: true })
      if (ref && 'unreadable' in ref) return unread(ref.unreadable)
      if (ref) reason = { from: 'dan', pr: ref, quote: quoteOf(danSaid) }
    }
    if (!reason) {
      const dan = danSaid ? "Dan's words given as dan_said name no PR" : "no words of Dan's naming one were given as dan_said"
      return `${pr} has no recorded reason it will never merge (no closing comment names the PR that superseded it, and ${dan}), so Dan was not asked and nothing was recorded: reopen it (gh pr reopen ${number} --repo ${repo}) and finish it, as he would rather merge it.${notKept}`
    }
    closedAs = neverMergeSaid(reason, true)
    closedWhy = neverMergeWhy(reason)
  }
  // Checked once it is known a question will be asked, so a PR that is asked nothing about says so first.
  const answers = PR_ANSWERS[prState]
  const fault = recommendFault(input, answers)
  if (fault) return `${pr} is ${prState === 'OPEN' ? 'open' : 'closed without merging'}. ${fault} Dan was not asked and nothing was recorded.`
  const rec = recommended(input)
  // The PR's branch, read on this Mac only where this session's checkout is of the PR's repository.
  const headBranch = typeof read.headRefName === 'string' ? read.headRefName : ''
  let from: { root: string } | Unread = { unread: 'GitHub named no branch for it' }
  if (headBranch) {
    const own = repo.toLowerCase() === (await sessionSlug($))?.toLowerCase()
    from = readFrom(own, own ? await sessionCheckout($) : null)
  }
  const branchState = await readBranchState(stateRun($), from, repo, headBranch, { pr: { number, state: prState } })
  const still = `winding down still waits on ${pr}`
  const drawn = prQuestion({ pr, number, state: prState, head, branch: headBranch, branchState, ...(closedAs ? { closedAs } : {}), ...rec })
  if ('fault' in drawn) return notWhole(drawn, still)
  const question = drawn.question
  const asleep = await askedWhileAsleep($, await sleepNow($), shortQuestion(firstLine(question), rec), still)
  if (asleep) return asleep
  let answer: string
  try {
    answer = await whileHeld(heldBy($, 'left open', "Dan's answer about leaving a PR open"), () =>
      askDan($, 'left open', question, optionsFor(answers, rec.recommend), { ask: (question, options) => $.ui.ask(question, options) }),
    )
  } catch (err) {
    return `Dan was not asked (${msg(err)}), so nothing was recorded: ${still}.`
  }
  // One answer per PR: a new one, open or closed, replaces whatever he said about it before, on the
  // record as it stands when written, so an answer of his recorded since is never written over (#3779).
  const others = (all: readonly ScopeModesLeftAsIs[]) => all.filter(d => !(d.number === number && d.repo.toLowerCase() === repo.toLowerCase()))
  const picked = chosen(answer, answers)
  if (picked === asIs.keep) {
    const why = closedWhy ?? (rec.recommend === asIs.keep ? rec.reason : 'chosen over the recommendation to merge it')
    // Recorded against the commit the question showed, as the question hands it back.
    await changeLeft(pickedIo($), all => [...others(all), asIs.record(repo, number, why, drawn.leaves.head)])
    return asIs.keptSaid(pr, drawn.leaves.head)
  }
  // Only his keep answer leaves it as it is: the other choice or anything typed withdraws an earlier one.
  let had = false
  await changeLeft(pickedIo($), all => {
    const rest = others(all)
    had = rest.length < all.length
    return rest
  })
  if (picked === asIs.other) return asIs.otherSaid(pr)
  return notAnswered(answer, `${still}${had ? `, and his earlier answer to leave it ${asIs.as} no longer stands` : ''}`)
}

// A name git takes for a branch, as far as these tools need: never an option, nor a path climbing out.
const isBranchName = (s: string) => /^[\w][\w./-]*$/.test(s) && !s.includes('..') && !s.endsWith('/') && !s.endsWith('.lock')
// A question for Dan while he sleeps is noted for his morning, never asked (#841). Each caller
// reads the sleep predicate itself and hands it in, so the route that asks names it where
// tests/test-sleep-silence.sh reads it.
const askedWhileAsleep = async ($: EngineInterface, sleeping: SessionReading, question: string, still: string): Promise<string | null> => {
  if (sleeping.state !== 'asleep') return null
  const failed = await noteQuestion($, [question])
  return `Dan is asleep (sleep mode), so he was not asked and nothing was recorded: ${still}. ${
    failed === null ? 'The question is noted for his morning.' : `It could not be noted for his morning (${failed}), so put it in your final message.`
  }`
}

// leave_branch (#1074): asks Dan whether a branch stays as it is rather than being cleaned up. On
// 2026-10-11 he answered "leave it as is" twice about a branch a shared checkout sat on, and nothing
// could record it, so every stop was refused again. Only his "Leave it as it is" is recorded, by the
// branch's repository and name: winding down then stops waiting for the branch to be deleted here or
// a worktree on it to go, and, when this session's checkout is on it, for the files this session
// left uncommitted there as he answered. The question names each of those files while the names fit
// the dialog, and his answer then covers no other file; where the question does not show them it says how many there
// are and names none, and his answer covers up to that many. The finish check waits on uncommitted
// files only while it holds no pull request for the session, so the question says of them only that
// winding down does not wait, never that a wait ends or that another file asks again. What is recorded is what the
// question drew (branchasked.ts's Covers). The branch on GitHub is not covered: it holds no
// checkout, so deleting it moves nobody's work. Any other answer withdraws an earlier one. Nothing
// is asked while Dan is asleep (#841).
const leaveBranch = async ($: EngineInterface, input: Record<string, unknown>): Promise<string> => {
  const branch = String(input.branch ?? '').trim()
  if (!isBranchName(branch)) return `"${branch}" is not a branch name git takes, so Dan was not asked and nothing was recorded.`
  const named = String(input.repo ?? '').trim()
  if (named && !/^[\w.-]+\/[\w.-]+$/.test(named)) return `"${named}" is not a repository (owner/name), so Dan was not asked and nothing was recorded.`
  const repo = named || (await sessionSlug($))
  if (!repo) return "This session's repository could not be read, so name the branch's repository (owner/name). Dan was not asked and nothing was recorded."
  const fault = recommendFault(input, BRANCH_ANSWERS)
  if (fault) return `${fault} Dan was not asked and nothing was recorded.`
  const rec = recommended(input)
  const at = await sessionCheckout($)
  const own = !named || named.toLowerCase() === (await sessionSlug($))?.toLowerCase()
  const state = await readBranchState(stateRun($), readFrom(own, at), repo, branch)
  // The files his answer may cover: this session's checkout's, when it is on that branch, and only
  // the ones this session wrote, which alone wind down waits on (#1108). They are picked out of the
  // list the question shows, never read a second time.
  let mine: string[] = []
  if (at && !('unreadable' in at) && at.branch === branch && own) {
    if (isUnread(state.uncommitted)) return `Whether anything is uncommitted in ${at.root} could not be read (${state.uncommitted.unread}), so Dan was not asked and nothing was recorded.`
    mine = whoseFiles(state.uncommitted, at.root, await writtenOf($)).own
  }
  const still = `winding down still waits on the branch ${branch}`
  const drawn = branchQuestion({ branch, repo, state, own: mine, ...rec })
  if ('fault' in drawn) return notWhole(drawn, still)
  const question = drawn.question
  const asleep = await askedWhileAsleep($, await sleepNow($), shortQuestion(firstLine(question), rec), still)
  if (asleep) return asleep
  let answer: string
  try {
    answer = await whileHeld(heldBy($, 'left branch', "Dan's answer about leaving a branch as it is"), () =>
      askDan($, 'left branch', question, optionsFor(BRANCH_ANSWERS, rec.recommend), { ask: (question, options) => $.ui.ask(question, options) }),
    )
  } catch (err) {
    return `Dan was not asked (${msg(err)}), so nothing was recorded: ${still}.`
  }
  // One answer per branch: a new one replaces whatever he said about it before.
  const all = await leftBranchOf($)
  const others = all.filter(d => !(d.branch === branch && d.repo.toLowerCase() === repo.toLowerCase()))
  const [leave, clean] = BRANCH_ANSWERS
  const picked = chosen(answer, BRANCH_ANSWERS)
  if (picked === leave) {
    const why = rec.recommend === leave ? rec.reason : 'chosen over the recommendation to clean it up'
    // Recorded as the question drew it: the names it showed, or the number of the files it could not name.
    const { files, unnamed } = drawn.leaves
    await $.state.set(leftBranchRef, [...others, { repo, branch, files, ...(unnamed ? { unnamed } : {}), why }])
    return `Dan chose to leave the branch ${branch} in ${repo} as it is: winding down counts it settled${coversSaid(drawn.leaves)}.`
  }
  await $.state.set(leftBranchRef, others)
  if (picked === clean) return `Dan said clean it up: winding down waits for the branch ${branch} to be deleted here and any worktree on it to go.`
  return notAnswered(answer, `${still}${others.length < all.length ? ', and his earlier answer to leave it as it is no longer stands' : ''}`)
}

// open_cleanup_branch (#1051): while winding down, a new branch is new work, yet uncommitted changes
// are unfinished, so work that finishing itself needs committed (a reading a monthly job appended to a
// committed record, on 2026-10-09) had no way through but Dan turning winding down off. He is asked,
// with the files git status names in this session's checkout that this session wrote (#1108), the
// answer the session recommends and its reason for it, in lines that show the state read, or, where the files' names leave
// those lines no room, in one sentence naming each file; only his "Open it" is recorded, and lets that one branch start by checkout or switch (which
// carry the changes onto it), once, while nothing else this session wrote is uncommitted. Any other
// branch is still refused. A name a branch on this Mac already has is refused before he is asked:
// his "Open it" would have that branch made, and git makes none under a taken name.
const openCleanupBranch = async ($: EngineInterface, input: Record<string, unknown>): Promise<string> => {
  if ((await scopeOf($)) !== 'WINDING DOWN') return "Winding down is not on, so no branch needs Dan's answer: make it as usual. He was not asked."
  const branch = String(input.branch ?? '').trim()
  if (!isBranchName(branch)) return `"${branch}" is not a branch name git takes, so Dan was not asked.`
  const fault = recommendFault(input, CLEANUP_ANSWERS)
  if (fault) return `${fault} Dan was not asked.`
  const rec = recommended(input)
  const t = (await $.state.get(targetRef)).value ?? null
  if (!t) return 'This session is in no repository, so there is no branch to open. Dan was not asked.'
  if ('unreadable' in t) return `What this session is working on could not be read (${t.unreadable}), so Dan was not asked.`
  // Only the files this session wrote, which alone the finish check lists (#1108): in a shared
  // checkout the rest is another session's, never this branch's to carry.
  const split = await uncommittedOwn($, t.root)
  if ('unreadable' in split) return `Whether anything is uncommitted in ${t.root} could not be read (${split.unreadable}), so Dan was not asked.`
  const files = split.own
  if (!files.length && split.others.length)
    return `Nothing this session wrote is uncommitted in ${t.root} (${filesSaid(split.others)} ${split.others.length === 1 ? 'is' : 'are'} not its own), so there is no cleanup for a branch to commit. Dan was not asked.`
  if (!files.length) return `Nothing is uncommitted in ${t.root}, so there is no cleanup for a branch to commit. Dan was not asked.`
  const asked = cleanupAsked(branch, await readCleanupState(stateRun($), t.root, branch, await checkoutAt($, () => t.root)))
  if ('fault' in asked) return `${asked.fault} Dan was not asked.`
  const state = asked.state
  const still = `winding down still refuses the branch ${branch}`
  const drawn = cleanupQuestion({ branch, root: t.root, files, state, ...rec })
  if ('fault' in drawn) return cleanupRefused(drawn, branch, state)
  const question = drawn.question
  // Asked in one sentence, the question holds the recommendation already.
  const asleep = await askedWhileAsleep($, await sleepNow($), question.includes('\n') ? shortQuestion(firstLine(question), rec) : question, still)
  if (asleep) return asleep
  let answer: string
  try {
    answer = await whileHeld(heldBy($, 'cleanup branch', "Dan's answer about opening a cleanup branch"), () =>
      askDan($, 'cleanup branch', question, optionsFor(CLEANUP_ANSWERS, rec.recommend), { ask: (question, options) => $.ui.ask(question, options) }),
    )
  } catch (err) {
    return `Dan was not asked (${msg(err)}), so nothing was recorded: ${still}.`
  }
  const all = await cleanupOf($)
  const others = all.filter(c => c.branch !== branch)
  const [open, not] = CLEANUP_ANSWERS
  const picked = chosen(answer, CLEANUP_ANSWERS)
  if (picked === open) {
    const why = rec.recommend === open ? rec.reason : 'chosen over the recommendation not to open it'
    // Recorded, and told to the session, as the question named them: every file, none cut short.
    const agreed = drawn.opens.files
    await $.state.set(cleanupRef, [...others, { root: t.root, branch, files: agreed, why }])
    return `Dan agreed: make the branch ${branch} now, with git switch -c ${branch} in ${t.root}, commit only ${agreed.join(', ')} on it, and open its PR. Winding down lets it start once, while nothing else is uncommitted.`
  }
  await $.state.set(cleanupRef, others)
  if (picked === not) return `Dan did not agree to the branch ${branch}, so winding down still refuses it.`
  return notAnswered(answer, `${still}${others.length < all.length ? ', and his earlier answer to open it no longer stands' : ''}`)
}

// Answers the scope mode that was on, which the acknowledgement of the switch names (#1055).
const setScope = async ($: EngineInterface, scope: ScopeModesScope | null): Promise<ScopeModesScope | null> => {
  const was = await scopeOf($)
  await $.state.set(scopeRef, scope)
  // Turning winding down on again keeps what it found, its PR included (#702): reading the target
  // afresh dropped a PR once the session had left its branch. An unreadable target is read again
  // at the next check.
  if (scope !== 'WINDING DOWN') await $.state.set(targetRef, null)
  else if (was !== 'WINDING DOWN') {
    await $.state.set(targetRef, await readTarget($))
    // Each time it turns on, GitHub is read afresh: nothing kept from an earlier wind down (#1037).
    prSeen.clear()
  }
  await showModes($)
  return was
}

// Adds to one of the lists noted after each call what it does not hold yet, read and written with
// ifVersion and again on a miss: the session's calls and its agents' finish at once, and a plain read
// then set lets the later write drop the other's entries (lessons review of #1108). The engine wants
// each state reference spelled where it is read or written, so the caller hands both in.
type ListIo<T> = { get: () => Promise<{ value?: T[] | null; version: number }>; set: (list: T[], ifVersion: number) => Promise<{ isSet: boolean }> }
const addToList = async <T,>(io: ListIo<T>, items: readonly T[], same: (a: T, b: T) => boolean) => {
  for (let attempt = 0; attempt < 10; attempt++) {
    const held = await io.get()
    const now = held.value ?? []
    const fresh = items.filter((x, i) => !now.some(n => same(n, x)) && items.findIndex(y => same(y, x)) === i)
    if (!fresh.length) return
    if ((await io.set([...now, ...fresh], held.version)).isSet) return
  }
  throw new Error('the list changed under every one of 10 attempts to add to it')
}
const sameText = (a: string, b: string) => a === b

// The branches a command tool's call made this session's own (#1074), whatever mode is on, from the session or
// any of its agents: one it created or pushed by name, and for a commit or a push naming none, the
// branch checked out where it ran. That is known only for the session's own call with no `cd` before
// it (an agent works in a folder of its own), in its folder or the one `git -C` names in full: where
// every -C leads, since git reads each from the one before it (#3398; until then the last -C alone
// was read, so `git -C /a -C b commit` named none). A commit into a repository named apart
// (--git-dir, GIT_DIR) is of a branch no folder answers for: until #3398 it made the branch of the
// folder it was typed in the session's own. Each commit, and each push naming no branch, is placed
// by its own reading (#3398 lessons review): until then the first git command in the call that
// named a place answered for every one of them, so `git -C /here log && git --git-dir=/o/.git
// commit` made the branch of /here the session's own, and a commit behind a read of a folder not
// written in full named none. A note that cannot be made is said, since winding down would then not
// finish that branch.
let namingSkewSaid = false
const noteBranches = async ($: EngineInterface, raw: string, agentId: unknown) => {
  try {
    const cmds = await readCommands($, raw)
    const add = [...branchesTouched(cmds).named]
    const into: ScopeModesPushedInto[] = []
    const known = agentId === undefined && !cmds.some(c => c.words[0] === 'cd' || c.words[0] === 'pushd')
    const envNamed = gitEnvNamed(raw, cmds)
    // The session's folder, read once a call and only for a command that names no folder of its own
    // (no -C), the one case `branchFolder` reads it for. Until the review of #3532 it was read ahead
    // of every call with no cd, so one that could not be read cost the note of a branch the call
    // names itself (`git checkout -b`, a push by name) or commits to in a folder written in full,
    // none of which ask for it, and said so on each such call.
    let cwd: string | undefined
    // The branch checked out where one command ran, read only where it is known and needed, once a folder.
    const read = new Map<string, string | undefined>()
    let untold: string | undefined
    const hereOf = async (g: GitRead): Promise<string | undefined> => {
      if (g.dir === undefined) cwd ??= await $.session.cwd()
      const at = branchFolder(g, cwd ?? null, envNamed)
      if (at === 'none') return undefined
      if ('untold' in at) {
        untold ??= at.untold
        return undefined
      }
      if (!read.has(at.path)) {
        const b = await $.modkit.branch({ path: at.path })
        if (b && 'unreadable' in b && b.unreadable !== DETACHED) throw new Error(b.unreadable)
        read.set(at.path, b && !('unreadable' in b) && b.branch ? b.branch : undefined)
      }
      return read.get(at.path)
    }
    for (const c of cmds) {
      const current = branchesTouched([c]).current
      const pushed = branchesPushedInto([c])
      const here = c.git && known && (current || pushed.some(p => p.from === null)) ? await hereOf(c.git) : undefined
      if (current && here) add.push(here)
      // Which branch each push into another came from (#2533), so the finish check reads that one's PR.
      for (const p of pushed) {
        const from = p.from ?? here
        if (from && from !== p.to) into.push({ from, to: p.to })
      }
    }
    await addToList({ get: () => $.state.get(branchesRef), set: (l, v) => $.state.set(branchesRef, l, { ifVersion: v }) }, add, sameText)
    await addToList({ get: () => $.state.get(pushedIntoRef), set: (l, v) => $.state.set(pushedIntoRef, l, { ifVersion: v }) }, into, (a, b) => a.from === b.from && a.to === b.to)
    // Said once the branches the call names are noted, so only the one that cannot be told is lost.
    if (untold) throw new Error(untold)
  } catch (err) {
    // A skew is said once, never on every call that notes a branch (#1281), with what it costs
    // until then, since every later note is dropped too (lessons review).
    if (missingOf(err)?.kind === 'member') {
      const news = skewNews(err, MOD)
      if (news) $.ui.toast(`${news} ${NOTES_LOST}`)
      return
    }
    const said = `Scope modes could not note which branch this call made the session's own (${msg(err)}), so winding down may not finish it.`
    // The same for a mod-kit that cannot say which repository a git command names (#3398): every
    // call that reaches this note fails it the same way until the mods are reloaded.
    if (err instanceof GitNamingSkew) {
      if (namingSkewSaid) $.ui.log(`scope-modes: ${said}`, { to: 'debug' })
      else $.ui.toast(`${said} Until then no call that commits, pushes or starts a branch has its branch noted; later ones go to the debug log.`)
      namingSkewSaid = true
      return
    }
    $.ui.toast(said)
  }
}

// The PR a `gh pr create` opened, from the link gh prints, noted for winding down whatever mode is
// on, from the session or any of its agents (#702). A note that cannot be made is said, since
// winding down would then not know to finish that PR.
const noteOpened = async ($: EngineInterface, raw: string, result: { text?: string }) => {
  try {
    // The last pull request link gh printed, its repository read by mod-kit's one reader of a
    // github.com link (#961).
    const links = [...String(result.text ?? '').matchAll(/https?:\/\/\S+?\/pull\/(\d+)/gi)]
    if (!links.length) return
    // Read as the judge reads it, so `bash -lc 'gh pr create'` is seen too (lessons review of #714),
    // and gh past its global flags (`gh -R o/r pr create`, #961).
    const cmds = await readCommands($, raw)
    if (!cmds.some(c => c.gh?.sub === 'pr' && c.gh.act === 'create')) return
    let found: { repo: string; number: number } | undefined
    for (const l of links) {
      const r = await $.modkit.linkRepo({ link: l[0] })
      if (r) found = { repo: r, number: Number(l[1]) }
    }
    if (!found) return
    await addToList<ScopeModesOpened>(
      { get: () => $.state.get(openedRef), set: (l, v) => $.state.set(openedRef, l, { ifVersion: v }) },
      [found],
      (a, b) => a.repo.toLowerCase() === b.repo.toLowerCase() && a.number === b.number,
    )
  } catch (err) {
    if (missingOf(err)?.kind === 'member') {
      const news = skewNews(err, MOD)
      if (news) $.ui.toast(`${news} ${NOTES_LOST}`)
      return
    }
    $.ui.toast(`Scope modes could not note the PR this call opened (${msg(err)}), so winding down will not know to finish it.`)
  }
}

// The files a call that ran wrote (#1108), noted whatever mode is on, from the session or any of its
// agents, so winding down later counts only those as this session's uncommitted work: an editing
// tool's file, and what mod-kit's one write reader names for a command tool's call. A note that cannot be made
// is said, since winding down would then let that file go uncommitted: once a session, since it runs
// after every command tool's call, read only ones included, so a reader that stays broken would otherwise toast
// on each (lessons review); later ones go to the debug log.
let writeNoteSaid = false
let patchSaid = false
// What the list of written files holds, kept in this copy's memory so a call is checked against it
// without reading the whole list (#3418): read once from $.state on the first call after the mod
// loads, a read that fails being tried again on the next call. A path counts as held only once its
// write landed. A second copy of the mod writing at once (a reload) can add a path twice, which the
// reader takes as once.
let writtenHeld: Promise<Set<string>> | null = null
const heldWritten = ($: EngineInterface) =>
  (writtenHeld ??= writtenOf($).then(
    l => new Set(l),
    err => {
      writtenHeld = null
      throw err
    },
  ))
// Adds what a call wrote to the list of written files (#1108) without reading or writing the whole of
// it (#3418): only to its last part, a new part begun once that holds WRITTEN_PART paths, each write
// made with ifVersion and again on a miss, since the session's calls and its agents' finish at once.
const addWritten = async ($: EngineInterface, files: readonly string[]) => {
  const held = await heldWritten($)
  let rest = [...new Set(files)].filter(f => !held.has(f))
  for (let misses = 0; rest.length; ) {
    if (misses === 10) throw new Error('the list changed under every one of 10 attempts to add to it')
    const parts = await $.state.get(writtenPartsRef)
    const n = parts.value ?? 0
    const last = n ? await $.state.get({ plugin: 'scope-modes', key: 'writtenPart', id: String(n - 1) }) : null
    const now = last?.value ?? []
    if (!last || now.length >= WRITTEN_PART) {
      if (!(await $.state.set(writtenPartsRef, n + 1, { ifVersion: parts.version })).isSet) misses++
      continue
    }
    const add = rest.slice(0, WRITTEN_PART - now.length)
    if (!(await $.state.set({ plugin: 'scope-modes', key: 'writtenPart', id: String(n - 1) }, [...now, ...add], { ifVersion: last.version })).isSet) {
      misses++
      continue
    }
    for (const f of add) held.add(f)
    rest = rest.slice(add.length)
  }
}
const noteWritten =async ($: EngineInterface, tool: string, input: Record<string, unknown>, raw: string, stashed: readonly string[] = []) => {
  try {
    const writes = raw ? await readWrites($, raw) : NO_WRITES
    // A patch that cannot be read is said on its own, never losing the files the call wrote by every
    // other route (#1123 lessons review).
    let patched: string[] = []
    try {
      patched = await patchedFiles($, writes, raw)
    } catch (err) {
      // Reading the patch file and finding the checkout it applies in can each fail; the cause in
      // brackets says which, and the sentence claims only that the files could not be told.
      const said = `Scope modes could not tell which files the patch this call applied changed (${msg(err)}), so winding down may not count them as this session's.`
      if (patchSaid) $.ui.log(`scope-modes: ${said}`, { to: 'debug' })
      else $.ui.toast(`${said} Later failures go to the debug log.`)
      patchSaid = true
    }
    const files = [...filesWritten({ tool, input, writes }), ...patched, ...stashed]
    await addWritten($, files)
  } catch (err) {
    const said = `Scope modes could not note which files this call wrote (${msg(err)}), so winding down may not count them as this session's.`
    if (writeNoteSaid) $.ui.log(`scope-modes: ${said}`, { to: 'debug' })
    else $.ui.toast(`${said} Later failures go to the debug log.`)
    writeNoteSaid = true
  }
}

// The checkout a git command in a call works in (#1123): the folder its -C options lead to, each
// read from the one before it (#3398; until then the last one alone), else the session's. A folder
// spelled with a variable cannot be followed, so it names none, and neither does a folder in no
// checkout, nor a command naming its repository or its working folder apart (--git-dir,
// --work-tree, GIT_DIR, GIT_WORK_TREE; `envNamed` says the call names one of those variables), whose
// files land where only git can say: until #3398 such a stash or patch was read in the session's
// own checkout. A cd earlier in the call is not followed: knowingly loose, since a stash and a patch's
// paths both belong to the whole checkout, so only a cd into another checkout reads the wrong one.
const gitCheckout = async ($: EngineInterface, g: GitRead, envNamed: boolean): Promise<string | null> => {
  const path = checkoutFolder(g, await $.session.cwd(), envNamed)
  return path === null ? null : $.modkit.workingTree({ path })
}

// The files a patch git applies in a call changes (#1123), read from each patch file the write
// reader names, as paths in the checkout git applies it in. A patch read from a device or a fifo is
// never opened (#1765), as a missing one never was: the read waits for ever, so the call's result
// never came back. Its files cannot be told, and those the call wrote by other routes still count.
const patchedFiles = async ($: EngineInterface, writes: ModKitWrites, raw: string): Promise<string[]> => {
  const out: string[] = []
  // Whether the call names GIT_DIR or GIT_WORK_TREE, read once and only for a call applying a patch:
  // the write reader hands on a command's words without the settings in front of it (#3398). The
  // reader is asked about the known line at the same moment, once, as readCommands asks it: this
  // note takes the reader's answer for itself, and one that cannot say which repository a command
  // names would have the patch read in the session's checkout. The call's commands are read as
  // every rule reads them (readCommands), each with its git reading, so what is plain data to the
  // other rules (a commit's message) is plain data here too (the review of #3532).
  let envNamed: boolean | undefined
  let cmds: Cmd[] | undefined
  // What names a patch's repository apart, for the first one in the call that is (see below).
  let apart: string | undefined
  for (const u of writes.unnamed) {
    if (u.what !== 'a patch') continue
    const g = await $.modkit.git({ words: u.words })
    if (g?.sub !== 'apply' && g?.sub !== 'am') continue
    if (envNamed === undefined) await gitNamingKnown($)
    cmds ??= await readCommands($, raw)
    envNamed ??= gitEnvNamed(raw, cmds)
    // The command's own reading among the call's commands, which carries the settings in front of
    // it, where the call holds it word for word; else the reading of its words alone.
    const reading = cmds.find(c => c.git && c.words.length === u.words.length && c.words.every((w, i) => w === u.words[i]))?.git ?? gitRead(g)
    const root = await gitCheckout($, reading, envNamed)
    if (!root) {
      apart ??= checkoutApart(reading, envNamed)
      continue
    }
    const texts = await inputTexts({ exists: p => $.fs.exists(p), stat: (p, o) => $.fs.stat(p, o), read: p => $.fs.read(p) }, u.inputs)
    for (const t of texts) for (const p of patchedPaths(g.args, true, t)) out.push(`${root}/${p}`)
  }
  // A patch applied in a repository or a working folder named apart lands where only git can say,
  // so its files are not counted, and that is said: one line a call, as the branch note says a
  // commit named apart (the review of #3532; until then it dropped with no word). A folder that
  // only cannot be followed names no checkout without a word, as it always did.
  if (apart) $.ui.toast(`Scope modes could not tell which files the patch this call applied changed (${apart}), so winding down may not count them as this session's.`)
  return out
}

// The files the stash a call's git stash pop or apply takes back holds (#1123), read before the call
// runs, since a pop drops it. One that cannot be read is said, as a note that cannot be made is, and
// the call runs all the same.
let stashSaid = false
const stashedFiles = async ($: EngineInterface, raw: string): Promise<string[]> => {
  if (!/\bstash\b/.test(raw)) return []
  const out: string[] = []
  // What names a stash's repository apart, for the first one in the call that is.
  let apart: string | undefined
  try {
    const cmds = await readCommands($, raw)
    const envNamed = gitEnvNamed(raw, cmds)
    for (const c of cmds) {
      const ref = c.git?.sub === 'stash' ? stashTaken(c.git.args) : undefined
      if (!ref || !c.git) continue
      const root = await gitCheckout($, c.git, envNamed)
      if (!root) {
        apart ??= checkoutApart(c.git, envNamed)
        continue
      }
      // -z: one name per NUL, never quoted, so a name with a space or an accent is read as it is.
      const r = await run($, ['git', '-C', root, 'stash', 'show', '--include-untracked', '--name-only', '-z', ref])
      if (r.exitCode !== 0) throw new Error(r.stderr.trim() || `git stash show exited ${r.exitCode}`)
      for (const f of r.stdout.split(/[\0\n]/)) if (f) out.push(`${root}/${f}`)
    }
  } catch (err) {
    const said = `Scope modes could not read which files the stash this call takes holds (${msg(err)}), so winding down may not count them as this session's.`
    if (stashSaid) $.ui.log(`scope-modes: ${said}`, { to: 'debug' })
    else $.ui.toast(`${said} Later failures go to the debug log.`)
    stashSaid = true
  }
  // A stash taken in a repository or a working folder named apart is read from no checkout, so its
  // files are not counted, and that is said: one line a call, as the branch note says a commit
  // named apart (the review of #3532; until then it dropped with no word). Said whether or not
  // another stash in the call could not be read, which is its own cause and has its own line.
  if (apart) $.ui.toast(`Scope modes could not tell which files the stash this call takes holds (${apart}), so winding down may not count them as this session's.`)
  return out
}

// The issue numbers an agent may be sent about while winding down: the branch's, its PR and the
// issues it closes or refers to (#1812), and every PR this session opened with the issues each
// closes or refers to (#702).
const ownNumbers = (t: TargetRead, opened: readonly ScopeModesOpened[]): number[] => [
  ...(t && 'issues' in t ? [...t.issues, ...(t.pr ? [t.pr] : []), ...(t.closes ?? [])] : []),
  ...opened.flatMap(o => [o.number, ...(o.closes ?? [])]),
]

// How many other sessions are open, only to say how many follow a switch (#2099); null when the
// registry cannot say, never read as none (L215). A wrong shaped answer is null too, never thrown:
// at wake that would lose the reply after the record had moved (#837 lessons review).
const othersOpen = async ($: EngineInterface): Promise<number | null> => {
  try {
    const list = await $.sessions.list()
    if (list.unreadable.length) return null
    const parked = await parkedForCount($)
    return list.open.filter(o => o.sessionId !== list.selfId && !parked.has(o.sessionId)).length
  } catch (err) {
    $.ui.log(`scope-modes: the session registry could not be read to count the other sessions (${msg(err)})`, { to: 'debug' })
    return null
  }
}

// A switch Dan made, recorded for every session on this Mac (#2099, Dan's decision of 2026-11-03):
// each reads it at its next prompt or minute, so no message between sessions is needed. Only Dan's
// own switches reach here; this session holds it as seen, so it never takes its own again.
const writePlace = async ($: EngineInterface, place: ScopeModesPlace, how: PlaceHow): Promise<Exclude<PlaceOutcome, { notDans: true }>> => {
  // Seen before it is recorded, so a switch that could not be recorded still holds here over any
  // older one another session recorded (lessons review).
  const at = await $.clock.now()
  await $.state.set(placeSeenRef, at)
  let home: string | undefined
  try {
    home = await $.env.get('HOME')
  } catch (err) {
    return { recorded: false, why: `HOME could not be read: ${msg(err)}` }
  }
  if (!home) return { recorded: false, why: 'HOME is not set' }
  const failed = await writeWhole($, placeFile(home), placeText({ v: 1, place, at, by: await $.session.id(), cwd: await $.session.cwd(), how }))
  if (failed) return { recorded: false, why: failed }
  return { recorded: true, others: await othersOpen($) }
}

// A switch made in another session since this one last took one, applied here; read, never written
// back. A record that cannot be read is said once a session, then logged, and never read as a switch.
let placeUnreadSaid = false
const takeSharedPlace = async ($: EngineInterface): Promise<void> => {
  let text: string
  try {
    const home = await $.env.get('HOME')
    if (!home) return
    const path = placeFile(home)
    if (!(await $.fs.exists(path))) return
    text = await $.fs.read(path)
  } catch (err) {
    placeUnread($, msg(err))
    return
  }
  const r = readPlace(text)
  if ('why' in r) {
    placeUnread($, r.why)
    return
  }
  if (!isNewer(r.record, (await $.state.get(placeSeenRef)).value ?? 0)) return
  // Seen only once it applies (#2154): a switch whose apply throws is taken again at the next prompt
  // or minute, and the throw reaches the caller's log, rather than being marked seen and lost.
  if ((await placeOf($)) !== r.record.place) await setPlace($, r.record.place)
  await $.state.set(placeSeenRef, r.record.at)
}
const placeUnread = ($: EngineInterface, why: string) => {
  const said = `Scope modes could not read the away or home switch typed in another session (${why}), so a switch typed there may not reach this one.`
  if (placeUnreadSaid) $.ui.log(`scope-modes: ${said}`, { to: 'debug' })
  else $.ui.toast(`${said} Later failures go to the debug log.`)
  placeUnreadSaid = true
}

// The place is written last of the two, so a write that throws leaves the old place and the switch
// is applied whole when taken again (#2154 lessons review); justHome is read only at home.
const setPlace = async ($: EngineInterface, place: ScopeModesPlace) => {
  await $.state.set(justHomeRef, place === 'home')
  await $.state.set(placeRef, place)
  await showModes($)
  await showHeld($)
}

// /away and /home (#2099). Only one Dan types is recorded for the other sessions: one a plugin or
// Claude runs switches this session alone, so nothing but Dan can switch a session.
const switchPlace = async ($: EngineInterface, place: ScopeModesPlace, origin: { readonly kind?: string } | undefined) => {
  await setPlace($, place)
  const said = placeSaid(place, (await dansWords($, origin)) ? await writePlace($, place, `/${place}`) : { notDans: true })
  return { text: said, context: [ackOn(place, { first: said })] }
}

/** Ask before saving's noun (#1483), as its contract has it; it may not be loaded at all. */
type AskBeforeSavingNoun = { isApproved: (call: { tool: string; input: Record<string, unknown> }) => Promise<{ isApproved: boolean }> }

// What no build hands noBuildRefusal about the one edit it lets through on an approval (#1483, Dan's
// sign off of 2026-10-22): asked of ask before saving only for the main session's single Edit of
// ~/.claude/LESSONS.md (lessonsEdit), whose approvals and their matching are that mod's alone (L370).
// It only looks; that mod takes the approval as the call passes its own check, so it answers once.
// Not loaded, out of step, or failing is not approved, the edit refused as before, and a failure is
// logged (L42: a guard that cannot check refuses).
const lessonApproval = async ($: EngineInterface, tool: string, input: Record<string, unknown>): Promise<{ home: string; approved: boolean } | undefined> => {
  const home = (await $.env.get('HOME')) ?? ''
  if (input.agentId !== undefined || !lessonsEdit(tool, input, home)) return undefined
  const args = toolArgs(input)
  try {
    // A noun of $ is spelled at its call site, as the engine requires.
    const r = await ($ as unknown as { askBeforeSaving: AskBeforeSavingNoun }).askBeforeSaving.isApproved({ tool, input: args })
    return { home, approved: r.isApproved === true }
  } catch (err) {
    if (missingOf(err)?.kind !== 'noun') $.ui.log(`scope-modes: no build could not ask ask before saving whether Dan approved this edit to LESSONS.md (${msg(err)}), so it stays refused`)
    return { home, approved: false }
  }
}

// What the modes on make of one tool call: the refusal to answer it with, or undefined to let it run,
// or the cleanup answers (#1051) it runs on, which are used up once it has run (useCleanups).
type Judged = { tool: string; input: Record<string, unknown>; toolUseId: string; scope: ScopeModesScope | null; away: boolean; asleep: boolean; expanded?: Cmd[] }
type Verdict = { deny: string } | { cleanups: ScopeModesCleanup[] } | undefined
const judge = async ($: EngineInterface, j: Judged): Promise<Verdict> => {
  const { tool, input, toolUseId, scope, away, asleep } = j
  let cleanupsLet: ScopeModesCleanup[] = []
  const raw = commandOf(tool, input)
  const commands = raw ? await readCommands($, raw) : []

  if (scope === 'NO BUILD') {
    const writes = raw ? await readWrites($, raw) : NO_WRITES
    const r = noBuildRefusal({ tool, input, commands, writes, lesson: await lessonApproval($, tool, input) })
    if (r) {
      await $.modkit.blocked({ toolUseId, guard: 'No build', reason: `No build is on, so this would not ${r.what}.`, safeWay: 'Claude asks you: Switch to build?' })
      return {
        deny: `Blocked: no build is on, so this did not ${r.what}.${r.hint ? ` ${r.hint}` : ''} Ask Dan one question by calling mcp__scope-modes__switch_to_build, naming what you would change; carry on with what no build allows until he says yes.`,
      }
    }
  }
  if (scope === 'WINDING DOWN') {
    let t = (await $.state.get(targetRef)).value ?? null
    const opened = await openedOf($)
    // The cleanup branches Dan agreed to for this checkout (#1051), and of those, the ones whose files
    // cover everything this session wrote that is uncommitted now (#1108: another session's files
    // beside them are not this branch's to carry): read only for a call that starts a branch it moves onto.
    const root = t && 'root' in t ? t.root : undefined
    const agreed = root ? (await cleanupOf($)).filter(c => c.root === root) : []
    let now: string[] | { unreadable: string } | undefined
    if (root && agreed.length && commands.some(c => newBranchOf(c)?.moves)) {
      const split = await uncommittedOwn($, root)
      now = 'unreadable' in split ? split : split.own
    }
    // Nothing uncommitted is no cleanup to carry, so an answer left over covers nothing (lessons review).
    const covered = Array.isArray(now) && now.length ? agreed.filter(c => (now as string[]).every(f => c.files.includes(f))) : []
    // #3398: he agreed to each for this checkout, where the uncommitted files are, so one starts only
    // where the command acts on this checkout: the folder it runs in, a cd and its -C followed as
    // the merge and deploy rule follows them (dirsOf), null where that cannot be followed or the
    // command names its repository apart. Until #3398 the start was placed nowhere, so the same
    // name started in any other repository went through as the cleanup, and used his answer up.
    let elsewhere: { branch: string; where: string | null } | undefined
    if (root && covered.length) {
      const dirs = dirsOf(commands, await $.session.cwd(), (await $.env.get('HOME')) ?? '', raw)
      for (const [i, c] of commands.entries()) {
        const started = newBranchOf(c)
        if (!started?.moves || !started.name || !covered.some(k => k.branch === started.name)) continue
        const at = dirs[i] ?? null
        // A checkout that cannot be looked for is one that cannot be told, which refuses.
        const tree = at === null ? undefined : await $.modkit.workingTree({ path: at }).catch(() => undefined)
        if (tree === root) continue
        elsewhere = { branch: started.name, where: tree === undefined ? null : (tree ?? at) }
        break
      }
    }
    const cleanBranches = covered.filter(c => c.branch !== elsewhere?.branch).map(c => c.branch)
    let r = newWork({ tool, input, commands, issues: ownNumbers(t, opened), cleanBranches })
    // An agent named after this branch's PR or an issue it closes is this issue's work, so a PR not
    // looked up yet is looked up before the agent is refused (#702). A branch that is not the
    // session's (#1074) has no PR of its own to look up.
    if (r && (tool === 'Agent' || tool === 'Task') && t && 'issues' in t && !t.isDefault && t.pr === null && !inheritedBranch(t, await branchesOf($))) {
      t = await keepFound($, t, (await readWind($, t)).found)
      r = newWork({ tool, input, commands, issues: ownNumbers(t, opened), cleanBranches })
    }
    if (r) {
      // A branch Dan agreed to that is refused says why his answer did not cover it.
      const asked = r.branch ? agreed.find(c => c.branch === r?.branch) : undefined
      let why = ''
      if (asked && elsewhere?.branch === asked.branch)
        why = ` Dan agreed to ${asked.branch} for ${root} only, and this would start it ${elsewhere.where === null ? 'where the repository it names could not be told' : `in ${elsewhere.where}`}.`
      else if (asked && now && !Array.isArray(now)) why = ` Dan agreed to ${asked.branch}, but what is uncommitted could not be read (${now.unreadable}).`
      else if (asked && Array.isArray(now) && !now.length) why = ` Dan agreed to ${asked.branch} to commit ${filesSaid(asked.files)}, and nothing is uncommitted now.`
      else if (asked && Array.isArray(now)) {
        const beyond = now.filter(f => !asked.files.includes(f))
        why = ` Dan agreed to ${asked.branch} for ${filesSaid(asked.files)} only, and ${filesSaid(beyond)} ${beyond.length === 1 ? 'is' : 'are'} uncommitted too.`
      } else if (asked) why = ` Dan agreed to ${asked.branch} only by git checkout -b or git switch -c, which carry the uncommitted changes onto it.`
      else if (r.what === NEW_WORK.branch) why = ` If the branch is only to commit uncommitted changes winding down lists, ask Dan first with ${CLEANUP_TOOL}.`
      await $.modkit.blocked({ toolUseId, guard: 'Winding down', reason: `Winding down, so this would not ${r.what}.`, safeWay: 'Claude finishes this issue and files anything else.' })
      return { deny: `Blocked: winding down, so this did not ${r.what}.${why} Finish this issue; file anything new as an issue instead of working on it.` }
    }
    // The cleanup answers this call starts a branch on, used up once it has run (useCleanups).
    const used = covered.filter(c => commands.some(cmd => newBranchOf(cmd)?.name === c.branch))
    if (used.length) cleanupsLet = used
  }
  if (away) {
    // A command tool's call by what its commands do on the Mac; another tool by what it opens (#702). Typing
    // or clicking into a test build runs (#1269), so the app the call types into is looked up first.
    const target = raw ? typedTarget(raw, commands) : undefined
    const testBuild = target !== undefined && (await isTestBuild(target, await testBuildFs($)))
    const label = raw ? needsTheMac({ raw, commands, testBuild }) : heldTool(tool, input)
    if (label) {
      const args = toolArgs(input)
      await hold($, label, `Do it now. What was held: ${raw || `${tool} ${JSON.stringify(args)}`}`)
      // Asleep, nothing is handed to Dan in its place (#1284): away's refusal says to publish a page.
      const held = asleep ? heldAsleep(label) : heldRefusal(label)
      await $.modkit.blocked({ toolUseId, ...held.card })
      return { deny: held.deny }
    }
  }
  // Asleep (#834): what Dan bans while he sleeps is refused in every session, whatever the
  // permission step beneath would say, since a session's own prompts are approved overnight.
  if (asleep) {
    const what = await overnightWhy($, tool, input)
    if (what) {
      const marked = await heldDatabase($, tool, input, input.agentId, j.expanded)
      const kept = await keepRefused($, tool, input, raw, what, { banned: true, ...(marked ? { database: marked } : {}) })
      await $.modkit.blocked({ toolUseId, guard: 'Sleep mode', reason: `Dan is asleep, so this would not ${what}.`, safeWay: 'Claude leaves it for the morning and carries on.' })
      return { deny: overnightDeny(what, kept && heldMarked(heldCall(tool, input, raw)) ? 'asked' : kept) }
    }
    const database = await nightDatabaseRefusal($, tool, input, input.agentId, j.expanded)
    if (database) {
      const kept = !database.retry && (await keepRefused($, tool, input, raw, database.what, { database: markOf(database) }))
      await $.modkit.blocked({ toolUseId, ...databaseCard(database) })
      return { deny: databaseDeny(database, kept) }
    }
  }
  return cleanupsLet.length ? { cleanups: cleanupsLet } : undefined
}

// Dan's cleanup answer (#1051) is used up, and that said, only once the checkout is on its branch
// after the call ran, read from the checkout itself: a call refused beneath this mod, or a switch
// that failed, leaves his answer to be used. A read that fails leaves it too, and is logged.
const useCleanups = async ($: EngineInterface, cleanups: readonly ScopeModesCleanup[]) => {
  for (const c of cleanups) {
    let at
    try {
      at = await $.modkit.branch({ path: c.root })
    } catch (err) {
      $.ui.log(`scope-modes: whether the cleanup branch ${c.branch} started could not be read (${msg(err)}), so Dan's answer is kept`, { to: 'debug' })
      continue
    }
    if (!at || 'unreadable' in at || at.branch !== c.branch) continue
    await $.state.set(cleanupRef, (await cleanupOf($)).filter(x => !(x.root === c.root && x.branch === c.branch)))
    $.ui.toast(`Winding down let the branch ${c.branch} start, for the cleanup Dan agreed to (${filesSaid(c.files)}).`)
  }
}

// What winding down means, said the same way in its note, its command's context and the Stop
// reason (#856): a session read "start nothing new" as permission to park a PR needing Dan.
// #917: the one way a PR stays open, and only on Dan's own answer, never Claude's reading of one.
// #1812: on 2026-10-27 a session held by an open issue offered Dan two ways out, turning winding down
// off or closing the issue unfinished. Dan: "you should finish and merge all work you started ...
// Just don't start any new work". So no way out is ever offered; the issue is finished.
const FINISH_ISSUES =
  'Every issue this session worked is finished, the verification its fix still owes included (a live check, a measurement, a follow up PR the fix needs), and closed only once that is done. Never ask Dan whether to turn winding down off or to close an issue unfinished, and never close one before what is left on it is done: do it. Only new work is refused.'
const FINALIZE_ALL = `Winding down finalizes everything this session has open: every PR it opened is merged, never left open waiting on Dan. A PR stays open only on Dan's own answer to mcp__scope-modes__leave_pr_open, asked when he may want it left (for a reviewer outside this session, say), and a push after he answers asks again. A PR closed without merging is reopened and finished, as Dan would rather merge it, and left closed only on his own answer: his pick of an answer to close it unmerged in a picker that named it, with nothing more asked, or his answer to the same tool, asked only when its closing comment or his own earlier answer names the PR that superseded it. A branch, a worktree on it or uncommitted work stays as it is only on his answer to ${LEAVE_BRANCH_TOOL}, and a new branch to commit uncommitted work starts only on his answer to ${CLEANUP_TOOL}. Each of those three tools is called ${WITH_RECOMMENDATION} (recommend, one of the question's own answers, and reason): recommend merging or cleaning up as readily as leaving, and when Dan answers in his own words, answer what he wrote and ask him again. ${FINISH_ISSUES}`
const ASK_THEN_MERGE = 'When a decision or sign off is needed, ask Dan right then with an AskUserQuestion picker, one question at a time, and merge once he answers; never end the turn waiting on him.'

// Each mode's note opens with its one definition (hooks/modes.ts), the same words the
// acknowledgement of turning it on says to Dan (#1055).
const SCOPE_NOTE: Record<ScopeModesScope, string> = {
  'NO BUILD': `No build is on: ${MODE_DEF['NO BUILD'].will}. Do not ${MODE_DEF['NO BUILD'].willNot}.`,
  'WINDING DOWN':
    `Winding down is on: ${MODE_DEF['WINDING DOWN'].will}. Do not ${MODE_DEF['WINDING DOWN'].willNot}: winding down refuses to ${MODE_DEF['WINDING DOWN'].refuses}. ${FINALIZE_ALL} ${ASK_THEN_MERGE} Fix only what blocks a merge or deploy; file anything else. After each merge, check the deploy and make the is it live card (mcp__is-it-live__card): winding down finishes only once that card says Live or no deploy step recorded.`,
}
const AWAY_NOTE = `Dan is away from the Mac: ${MODE_DEF.away.will} (${PAGE_TOOL}). Do not ${MODE_DEF.away.willNot}. ${MODE_DEF.away.stillFine}`
// What Claude is told on each prompt while the Mac sleeps: only what phase 1 does (L703).
const sleepPromptNote = (r: SleepRecord, self: string, now: number) =>
  `Sleep mode is on until ${endSaid(r.until, now)}. ${r.workers?.includes(self) ? `This session is enrolled to work overnight. ${WORKER_NOTE}` : 'This session is not one of the overnight workers.'} ${nightSaid()} ${ASLEEP_DELIVERY}`
const WORKER_NOTE =
  "Its permission prompts are approved by themselves, except a question for Dan, the plan approval and what Dan bans while he sleeps, which are refused with the reason. A refusal, by that list or by the auto mode classifier, is final: never look for another way to do it; skip that issue. Two exceptions: for a refusal that says auto mode's safety check gave no verdict, or that a guard ran out of time, follow \"One unchanged resend after no verdict\" in ~/.claude/CLAUDE.md. " + SEND_AGAIN_RULE
const HOME_NOTE = `Dan is back at the Mac: ${MODE_DEF.home.will} (${PAGE_TOOL}).`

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
      $.ui.log(`Scope modes could not ask mod-kit whether your message was your own words (${err instanceof Error ? err.message : String(err)}), so it read it as not yours. A new session loads mod-kit again.`)
    }
    return false
  }
}

// ---- A hook that failed before it answered, outside a tool call (#3655) ----

// Claude Code cuts a hook at 10 s of its own time and skips one that throws, and a skipped hook
// refuses nothing. So the hooks at a turn's end, a permission prompt and a refused permission each
// end in a catch, and these are what those catches answer. hooks/cutstops.ts holds how a turn end
// is refused once and never at two running; the count it keeps is read and written here.
const cutStopsRef = { plugin: 'scope-modes', key: 'cutStops' } as const
const cutStopStore = ($: EngineInterface): CutStopStore => ({
  get: () => $.state.get(cutStopsRef),
  set: (value, ifVersion) => $.state.set(cutStopsRef, value, { ifVersion }),
})
const stopCuts = cutStops()
// A line of the session's log that must be written before a catch answers, and can never be why it throws.
const logged = async ($: EngineInterface, text: string, to?: { to: 'debug' }) => {
  try {
    await $.ui.log(text, to)
  } catch {
    // The catch's answer stands without the line.
  }
}
// The hook at a turn's end starts: its run, begun before the first wait, with the count as it began.
const stopBegins = async ($: EngineInterface): Promise<StopRun> => {
  const run = stopCuts.begins()
  try {
    await stopCuts.sees(cutStopStore($), run)
  } catch (err) {
    $.ui.log(`scope-modes: whether this session's last turn end was refused unchecked could not be read (${msg(err)}), so this one takes no such mark off`, { to: 'debug' })
  }
  return run
}
// The hook at a turn's end answered by itself, which ends a run of turn ends refused unchecked.
const stopJudged = async ($: EngineInterface, run: StopRun) => {
  try {
    await stopCuts.judged(cutStopStore($), run)
  } catch (err) {
    $.ui.log(`scope-modes: the mark of a turn end refused unchecked could not be taken off (${msg(err)}), so one later turn end the hook cannot check goes ahead unrefused`, { to: 'debug' })
  }
}
// Why the hook at a turn's end would hold this session's turn ends, asked in its order and of its
// own two readers: the overnight driver's, then winding down's. Null where it holds none.
const turnEndHeld = async ($: EngineInterface): Promise<TurnEndHeld | null> =>
  (await enrolledNow($)) ? 'overnight' : (await scopeOf($)) === 'WINDING DOWN' ? 'winding down' : null

/**
 * What the catch of the hook at a turn's end answers for a turn end the hook had not answered: the
 * refusal, once, where this session is winding down or working overnight, or where that cannot be
 * read; and nothing (the turn ends as the hooks beneath decide) where the hook holds no turn end of
 * this session, where the last one was refused the same way, or where the count cannot be kept.
 */
export const stopCut = async ($: EngineInterface, cut: Cut): Promise<{ block: string } | undefined> => {
  // Before the first wait, so the hook's own lines, still running, take nothing from this answer.
  stopCuts.answers()
  let held: TurnEndHeld | null
  try {
    held = await turnEndHeld($)
  } catch (err) {
    await logged($, `scope-modes: whether this session is winding down or working overnight could not be read for a turn end the hook could not check (${msg(err)})`, { to: 'debug' })
    held = 'unread'
  }
  if (held === null) return undefined
  let counted: 'refused' | 'went ahead'
  try {
    counted = await stopCuts.counts(cutStopStore($))
  } catch (err) {
    await logged($, stopCutWentAhead(cutWhy(cut), `and could not record that (${msg(err)}), so it`))
    return undefined
  }
  if (counted === 'refused') return { block: stopCutRefusal(held, cutWhy(cut)) }
  await logged($, stopCutWentAhead(cutWhy(cut), 'at two turn ends running, so the second'))
  return undefined
}

const cutSaid = async ($: EngineInterface, cut: Cut): Promise<{ deny: string }> => ({ deny: (await isAsleep($)) ? callCutRefusal(cutWhy(cut)) : cutRefusal('scope modes', cut) })

/**
 * What the catch of the hook at a permission prompt answers for a prompt the hook had not answered:
 * a denial for one of the night's workers, whose prompt nobody can answer until morning, and nothing
 * for every other session, whose prompts the hook itself leaves for Dan. A record or an id that
 * cannot be read is not a worker's. It never allows.
 */
export const promptCut = async ($: EngineInterface, e: { tool_name?: unknown }, cut: Cut): Promise<{ decision: { behavior: 'deny'; message: string } } | undefined> => {
  if (!(await enrolledNow($))) return undefined
  const tool = String(e.tool_name)
  await logged($, `scope-modes: a permission prompt for ${tool} was denied unjudged overnight (the hook was cut or threw, #3655)`, { to: 'debug' })
  return { decision: { behavior: 'deny', message: promptCutRefusal(tool, cutWhy(cut)) } }
}

const confirmationCut = async ($: EngineInterface, e: { mcp_server_name?: unknown }, cut: Cut): Promise<{ block: string } | undefined> => {
  if (!(await enrolledNow($))) return undefined
  tellDeclined(declineFor(confirming, e.mcp_server_name), `the hook that declined it was cut short: ${cutWhy(cut)}`)
  await logged($, "scope-modes: a connected service's own confirmation was declined overnight by the hook's catch (the hook was cut or threw, #5968)", { to: 'debug' })
  return { block: DECLINED }
}

/**
 * What the catch of the hook at a refused permission answers: what the hooks beneath answered,
 * without the retry while asleep, as the hook's own last lines do. A hook skipped there would leave
 * the retry standing, and the refused call would run again overnight.
 */
export const deniedCut = async <E, R extends { retry?: unknown }>($: EngineInterface, e: E, next: (e: E) => R | Promise<R>): Promise<R | Omit<R, 'retry'>> => {
  const isNight = await isAsleep($)
  const beneath = await next(e)
  if (!isNight) return beneath
  const { retry: _retry, ...rest } = beneath
  return rest
}

export const register: Register = on => {
  on('engine.create', async ($, e, next) => {
    const built = await next(e)
    // Asleep (#840) holds what away holds on the Mac, whatever a session's own place. The engine refuses
    // handing `built` to a helper, so the record is read here with its own calls, through the same
    // readSleep every other decision asks; a read that fails is awake, as readSleep's unreadable is.
    // A session that left the night reads as awake to every mod asking, by the same readingFor (#4437).
    const nounReading = async (): Promise<{ home: string; reading: SessionReading } | null> => {
      try {
        const home = await built.env.get('HOME')
        if (!home) return null
        const current = `${sleepDir(home)}/current.json`
        if (!(await built.fs.exists(current))) return { home, reading: { state: 'none' } }
        const text = await built.fs.read(current)
        // Under Claude Code's 10 s cut off for a noun call (#744); sysctl answers in milliseconds.
        for (const oid of bootUnread()) keepBoot(oid, await built.process.run(['sysctl', '-n', oid], { timeoutMs: BOOT_MS }))
        const mac = readSleep(text, await built.clock.now(), bootNow())
        return { home, reading: await readingFor(mac, { home, session: () => built.session.id(), exists: path => built.fs.exists(path) }) }
      } catch {
        return null
      }
    }
    const nounSeesAsleep = async (): Promise<boolean> => (await nounReading())?.reading.state === 'asleep'
    const scopeModes: ScopeModes = {
      isAway: async () => ((await built.state.get(placeRef)).value ?? 'home') === 'away' || (await nounSeesAsleep()),
      hold: async ({ label, prompt, action }) => {
        if (((await built.state.get(placeRef)).value ?? 'home') !== 'away' && !(await nounSeesAsleep())) return { isHeld: false }
        // What a guard names that runs while away or asleep (#1269): it goes ahead asking nobody.
        // The engine refuses handing `built` to a helper, so its file system is read in place here.
        if (action) {
          let home: string | undefined
          try {
            home = await built.env.get('HOME')
          } catch {
            home = undefined
          }
          if (await awayAllows(action, { home, treeOf: path => built.modkit.workingTree({ path }) })) return { isHeld: false, isAway: true }
        }
        const held = (await built.state.get(heldRef)).value ?? []
        if (!held.some(h => h.prompt === prompt)) {
          const seq = ((await built.state.get(heldSeqRef)).value ?? 0) + 1
          await built.state.set(heldSeqRef, seq)
          await built.state.set(heldRef, [...held, { id: String(seq), label, prompt }])
        }
        // Asleep, the refusal never tells Claude to publish a page in its place (#1284).
        return { isHeld: true, ...((await nounSeesAsleep()) ? heldAsleep(label) : heldRefusal(label)) }
      },
      isAsleep: nounSeesAsleep,
      sleepNote: async note => {
        const seen = await nounReading()
        if (seen?.reading.state !== 'asleep') return { isNoted: false }
        const line = { ...note, at: await built.clock.now(), by: await built.session.id() }
        // Under Claude Code's 10 s cut off for a noun call (#744); one appended line takes milliseconds.
        const r = await built.process.run(noteArgv(seen.home, `${sleepDir(seen.home)}/current.json`, line), { timeoutMs: BOOT_MS })
        if (r.exitCode !== 0) throw new Error(noteFailure(r))
        return { isNoted: true }
      },
    }
    return { ...built, scopeModes }
  })

  on('session.start', async ($, e, next) => {
    for (const [name, description] of [
      ['nobuild', 'No build: read, research and file only, until /build.'],
      ['winddown', 'Wind down: finish this issue, start nothing new, then stop.'],
      ['build', 'Turn no build or winding down off.'],
      ['away', 'Away: every session publishes pages for the phone and holds what needs you at the Mac.'],
      ['home', 'Home: every session delivers on the Mac again.'],
      ['sleep', 'Sleep: the whole Mac goes quiet until noon ET; interactive sessions are enrolled to work overnight.'],
      ['wake', 'Wake: sleep mode off, every session back where it was.'],
      ['wake-here', 'Wake here: this session leaves sleep mode; every other session sleeps on.'],
    ] as const)
      await $.command.register({ name, description, immediate: true })
    interactive = e.isInteractive === true
    // This module's own marks start afresh, as a reload's fresh module has them (#1703): the session's
    // are read from $.state.
    pinnedHere.clear()
    takenOffHere.clear()
    firstMetHere.clear()
    resetMidTurn(mid)
    resetConfirmations(confirming)
    askedUpHere = undefined
    placeUnreadSaid = false
    // A switch made before this session started is not taken (#2099): it starts at home, as before.
    if ((await $.state.get(placeSeenRef)).value === undefined) await $.state.set(placeSeenRef, await $.clock.now())
    // A transcript heard before this start was another session's or another load's (#1636).
    heard = null
    startCwd = e.cwd
    await $.tool.register({
      name: 'switch_to_build',
      description:
        'While no build is on, ask Dan whether to switch to build. Name the change you would make. Only his yes turns no build off; call it once after a no build refusal, never again for the same change after a no.',
      inputSchema: { type: 'object', properties: { change: { type: 'string', description: 'What you would change, as a short phrase ("edit app.ts to fix the date parse")' } }, required: ['change'] },
    })
    await $.tool.register({
      name: 'leave_pr_open',
      description:
        "Ask Dan whether a PR stays as it is rather than being merged, the question following the PR's state on GitHub: an open PR left open, for when he may want it left (a reviewer outside this session, say), or a PR closed without merging left closed. Dan would rather merge a closed PR, so it is asked about only on a recorded reason it will never merge: its closing comment, or his own earlier words passed as dan_said, naming the PR that superseded it, quoted to him; with neither, nothing is asked, and you reopen it and finish it. A PR he already chose to close unmerged, by picking that answer in a picker that named it, is settled without this tool, and nothing more is asked. Only his \"Leave it open\" (recorded against the PR's current head, and settled until it is pushed to again) or \"Leave it closed\" (settled unless it is reopened) is recorded. Every other PR is merged; never call this to end a turn sooner. Pass recommend, the answer you recommend (for an open PR \"Leave it open\" or \"Merge it\", for a closed one \"Leave it closed\" or \"Reopen it\"), and reason, why you recommend it: recommend merging or reopening as readily as leaving. The tool reads the PR and its branch itself and shows Dan that state with what each answer does, so the reason need not describe the state. An answer in his own words is a choice of neither answer: answer what he wrote, then ask again.",
      inputSchema: {
        type: 'object',
        properties: {
          pr: { type: 'number', description: 'The PR number' },
          repo: { type: 'string', description: "The PR's repository as owner/name; this session's own when left out" },
          recommend: { type: 'string', enum: [...PR_ANSWERS.OPEN, ...PR_ANSWERS.CLOSED], description: 'The answer you recommend to Dan: "Leave it open" or "Merge it" for an open PR, "Leave it closed" or "Reopen it" for a closed one' },
          reason: { type: 'string', description: `Why you recommend it, in one or two plain sentences of at most ${MAX_REASON} characters, shown to Dan beside the answers ("its checks pass and nothing waits on a reviewer")` },
          dan_said: { type: 'string', description: "For a closed PR, Dan's own earlier words naming the PR that superseded it, quoted exactly; used only when no closing comment names one" },
        },
        required: ['pr', 'recommend', 'reason'],
      },
    })
    await $.tool.register({ name: 'morning_picker', description: MORNING_PICKER_DESCRIPTION, inputSchema: MORNING_PICKER_SCHEMA })
    await $.tool.register({
      name: 'leave_branch',
      description:
        "Ask Dan whether a branch stays as it is rather than being cleaned up while winding down: kept here, a worktree on it kept, and, when this session's checkout is on it, the files this session wrote that are uncommitted there left uncommitted. For when another session stands on it, or he has said to leave it. Only his \"Leave it as it is\" is recorded; it covers no uncommitted file beyond those his question showed, and the branch on GitHub is still deleted once its PR merges. Never call this to end a turn sooner. Pass recommend, the answer you recommend (\"Leave it as it is\" or \"Clean it up\"), and reason, why you recommend it: recommend cleaning up as readily as leaving. The tool reads the branch itself and shows Dan that state with what each answer does, so the reason need not describe the state. An answer in his own words is a choice of neither answer: answer what he wrote, then ask again.",
      inputSchema: {
        type: 'object',
        properties: {
          branch: { type: 'string', description: 'The branch name' },
          repo: { type: 'string', description: "The branch's repository as owner/name; this session's own when left out" },
          recommend: { type: 'string', enum: [...BRANCH_ANSWERS], description: 'The answer you recommend to Dan: "Leave it as it is" or "Clean it up"' },
          reason: { type: 'string', description: `Why you recommend it, in one or two plain sentences of at most ${MAX_REASON} characters, shown to Dan beside the answers ("another session stands on it")` },
        },
        required: ['branch', 'recommend', 'reason'],
      },
    })
    await $.tool.register({
      name: 'open_cleanup_branch',
      description:
        "While winding down, ask Dan to let one new branch start whose only purpose is to commit the uncommitted changes the finish check lists (a reading a job appended to a committed file, say). The files are the ones git status names that this session wrote, named to him. Only his \"Open it\" is recorded, and it lets that branch start once, by git switch -c or git checkout -b, while nothing else this session wrote is uncommitted. Never for new work. Pass recommend, the answer you recommend (\"Open it\" or \"Do not\"), and reason, why you recommend it: recommend not opening it as readily as opening it. The tool reads the uncommitted files and the branch they are on itself and shows Dan that state with what each answer does, so the reason need not describe the state. An answer in his own words is a choice of neither answer: answer what he wrote, then ask again.",
      inputSchema: {
        type: 'object',
        properties: {
          branch: { type: 'string', description: 'The branch to start: a name no branch on this Mac has yet' },
          recommend: { type: 'string', enum: [...CLEANUP_ANSWERS], description: 'The answer you recommend to Dan: "Open it" or "Do not"' },
          reason: { type: 'string', description: `Why you recommend it, in one or two plain sentences of at most ${MAX_REASON} characters, shown to Dan beside the answers ("the reading belongs in the committed record")` },
        },
        required: ['branch', 'recommend', 'reason'],
      },
    })
    if (!ticking) {
      ticking = true
      // Winding down ends itself once it is live, watched each minute rather than only at turn end.
      $.clock.every(MIN, async () => {
        try {
          // A kept reading may be minutes old (#1037), so one that looks finished is read afresh
          // before winding down ends: only GitHub's answer now finishes it (lessons review).
          const kept = await check($)
          const c = kept && kept.left.length === 0 ? await check($, true) : kept
          // A PR only in hand (#2901) is not finished: winding down stays on until it is read.
          if (c && c.left.length === 0 && !c.inHand?.length) await finish($, c)
        } catch (err) {
          $.ui.log(`scope-modes: the wind down check failed: ${msg(err)}`, { to: 'debug' })
        }
        // An away or home switch typed in another session, so the band follows without a prompt (#2099).
        try {
          await takeSharedPlace($)
        } catch (err) {
          $.ui.log(`scope-modes: the away or home switch check failed: ${msg(err)}`, { to: 'debug' })
        }
        // Sleep's record read each minute too: the first session to find it over ends it, and the
        // band follows it on and off whichever session started or ended it (#840).
        let seen: SessionReading = { state: 'none' }
        try {
          const reading = await sleepNow($)
          seen = reading
          await endIfOver($, reading)
          if (nightBand(reading) !== shownNight) {
            await showModes($)
            await showHeld($)
          }
        } catch (err) {
          $.ui.log(`scope-modes: the sleep check failed: ${msg(err)}`, { to: 'debug' })
        }
        // The overnight driver's minute (#844): a wait that is over, and a claim held too long.
        try {
          if (seen.state === 'asleep') await driverTick($, seen)
        } catch (err) {
          $.ui.log(`scope-modes: the overnight driver's minute failed: ${msg(err)}`, { to: 'debug' })
        }
        // Asleep, a change of power source is notified once (#1545): the Mac's own night, so a
        // session that left it still takes its turn at the watch.
        try {
          await powerMinute($, macReading(seen))
        } catch (err) {
          $.ui.log(`scope-modes: the overnight power check's minute failed: ${msg(err)}`, { to: 'debug' })
        }
        // The night remembered while asleep, and this session's own morning put to Dan once it is
        // over (#1285), with what it held overnight (#1284).
        try {
          await morningAtMinute($, seen)
        } catch (err) {
          $.ui.log(`scope-modes: the minute's check for this session's morning failed: ${msg(err)}`, { to: 'debug' })
        }
        // Asleep, this session's own report named once it has news (#1287); a session that left the
        // night keeps the report of what it did in it.
        try {
          await reportMinute($, macReading(seen))
        } catch (err) {
          $.ui.log(`scope-modes: the minute's check for this session's sleep report failed: ${msg(err)}`, { to: 'debug' })
        }
        // Out of the night by a mark this session's own /wake-here did not write: reported once (#4498).
        try {
          await markMinute($, seen)
        } catch (err) {
          $.ui.log(`scope-modes: the minute's check of this session's awake mark failed: ${msg(err)}`, { to: 'debug' })
        }
        try {
          await offerBacklog($, seen)
        } catch (err) {
          $.ui.log(`scope-modes: the check for earlier nights' proposals failed: ${msg(err)}`, { to: 'debug' })
        }
        // The reminder to end sleep mode (#1107, #1283): pinned here while asleep, and taken off once
        // the night has ended, wherever and however it ended.
        try {
          await reminderMinute($, seen)
        } catch (err) {
          $.ui.log(`scope-modes: the morning reminder's minute failed: ${msg(err)}`, { to: 'debug' })
        }
      })
    }
    const started = await next(e)
    await announce($)
    // The band shows ASLEEP from the start in a session opened while the Mac sleeps, and AWAKE HERE
    // in one that left the night before its mod was loaded again.
    if (nightBand(await sleepNow($)) !== 'off') await showModes($)
    return started
  })

  // The commands, which say which mode turned on, and confirm the off.
  // Each switch tells Claude to open its reply with what the mode now does (#1055).
  on('command.run', { command: 'nobuild' }, async $ => {
    const was = await setScope($, 'NO BUILD')
    return commandAnswer($, { text: 'No build is on.', context: [`Dan turned on no build. ${ackOn('NO BUILD', { replaced: was })}`, SCOPE_NOTE['NO BUILD']] })
  })
  on('command.run', { command: 'winddown' }, async $ => {
    const was = await setScope($, 'WINDING DOWN')
    return commandAnswer($, { text: 'Winding down is on.', context: [`Dan turned on winding down. ${ackOn('WINDING DOWN', { replaced: was })}`, SCOPE_NOTE['WINDING DOWN']] })
  })
  on('command.run', { command: 'build' }, async $ => {
    const scope = await scopeOf($)
    if (!scope) return commandAnswer($, { text: 'No scope mode was on.' })
    await setScope($, null)
    return commandAnswer($, { text: `${SCOPE_NAME[scope]} is off.`, context: [`Dan turned ${SCOPE_NAME[scope].toLowerCase()} off: build as usual. ${ackOff(scope)}`] })
  })
  // Sleep and waking are acknowledged as every other switch is (#1086), and only when they switched.
  on('command.run', { command: 'sleep' }, async ($, e, next) => {
    const began: { is: boolean; unstarted?: string; sendItself?: string } = { is: false }
    const text = await startSleep($, began, next.signal)
    // A worker that was not started is said in the acknowledgement too, first (#2062), and one whose
    // start got no verdict is handed to Claude to send itself, judged as usual.
    const context = [ackOn('sleep', began.unstarted ? { first: `Sleep mode is on. ${began.unstarted}` } : {}), ...(began.sendItself ? [began.sendItself] : [])]
    // The morning reminder (#1107), only for a night this call began, and never once the command was
    // abandoned, since every call is then refused (#1677).
    if (began.is && text === interruptedSaid(true)) return commandAnswer($, { text, context })
    if (!began.is) return commandAnswer($, { text })
    return commandAnswer($, { text: `${text}${await pinMorning($)}${await startHere($)}`, context })
  })
  on('command.run', { command: 'wake' }, async ($, e) => {
    const woke = await wake($)
    if (!woke) return commandAnswer($, { text: 'Sleep mode was not on.' })
    // The morning turn starts once the command is done: from inside command.run the prompt would
    // wait on the turn this hook holds (as /handoff found).
    const morning = woke.morning
    // This session's morning (#1285) and what it held overnight (#1284) ride in it: done once it goes
    // in, else kept for the minute. Whether it went in is told apart from marking it done, so a mark
    // that fails is never said as a morning turn that could not start (lessons review of #1284).
    if (morning)
      $.clock.after(0, () => {
        watchMorningPickers(morning)
        void whileHeld(heldBy($, 'morning', 'the prompt putting the morning to Dan'), () => $.prompt.submit({ text: morning }))
          .then(
            () => morningDone($, true),
            async err => {
              morningPickers = undefined
              await morningDone($, false)
              $.ui.toast(`Sleep mode is off, but the morning summary and pickers could not start: ${msg(err)}. They are tried again within a minute.`)
            },
          )
          // A mark that fails is said by morningDone itself (#1383); this is anything else that threw.
          .catch(err => $.ui.log(`scope-modes: /wake's morning turn could not be settled (${msg(err)})`, { to: 'debug' }))
      })
    return commandAnswer($, woke.off ? { text: woke.said, context: [ackOn('wake')] } : { text: woke.said })
  })
  // One session out of the night (#4437): what it does, in what order, and what it says are
  // leaveNight's (wakehere.ts); these are the calls that reach the Mac. Only a call that took the
  // session out is acknowledged as a switch.
  on('command.run', { command: 'wake-here' }, async $ => {
    const left = await leaveNight({
      reading: await sleepNow($),
      now: await $.clock.now(),
      mark: async night => {
        const self = await $.session.id()
        const io = { run: (argv: string[]) => run($, argv), write: (path: string, text: string) => $.fs.write(path, text), read: (path: string) => $.fs.read(path) }
        const mark = awakeFileOf((await sleepPaths($)).home, night, self)
        const text = awakeMark(night, self, await $.clock.now())
        // Recorded before the mark is written, so the minute's check never meets this mark with no
        // record of it (#4498), and taken back when the mark could not be placed.
        await setMarkedHere($, night)
        const unwritten = await placeMark(io, mark, text)
        if (unwritten !== null) await setMarkedHere($, null)
        return unwritten
      },
      queue: (record, fresh) => leaveQueue($, record, fresh),
      shown: async record => {
        await showModes($)
        await showHeld($)
        await unpinHere($, record)
      },
      held: night => putHeldHere($, night),
    })
    return commandAnswer($, left.left ? { text: left.said, context: [ackOn('wake-here')] } : { text: left.said })
  })
  on('command.run', { command: 'away' }, async ($, e) => commandAnswer($, await switchPlace($, 'away', e.origin)))
  on('command.run', { command: 'home' }, async ($, e) => commandAnswer($, await switchPlace($, 'home', e.origin)))

  // Dan's own words switch modes; every prompt carries what is on, so Claude never guesses. A
  // message typed while a turn runs fires here too, at Enter, with that turn's id, as the engine's
  // types document it (PromptSubmitInput.turnId), and is read the same way (#805). That delivery is
  // the engine's documented behaviour, not yet seen live: the tests stand in for the engine, so the
  // debug log line below records each mid turn message from Dan and how many modes it switched.
  on('prompt.submit', async ($, e, next) => {
    lastOrigin = e.origin.kind
    // Said again once a turn has run, since the registry may not have had this session's record at start.
    if (!announced) {
      announced = true
      await announce($)
    }
    const notes: string[] = []
    // A switch typed in another session since, taken before this message's own switches, which are newer (#2099).
    try {
      await takeSharedPlace($)
    } catch (err) {
      $.ui.log(`scope-modes: the away or home switch check failed: ${msg(err)}`, { to: 'debug' })
    }
    // Only Dan's own words switch a mode, as mod-kit's one reader says (#1135): what he types, at the
    // Mac or from his phone. Nothing else may (a peer session, a plugin, a handoff's opening prompt, a
    // notification), so a message from elsewhere saying "go ahead and build" cannot lift no build.
    const isDans = await dansWords($, e.origin)
    // Whether this turn is the morning one, carrying what this session held overnight (#1284).
    let carriesMorning = false
    if (isDans) {
      const triggers = triggersIn(e.text) as Trigger[]
      // What each switch says it now does (#1055), opened with once for them all, so a message that
      // switches two modes never gives Claude two competing openings.
      const acks: string[] = []
      let wokeHere = false
      for (const t of triggers) {
        if (t.kind === 'scope') {
          const was = await setScope($, t.scope)
          notes.push(`${SCOPE_NAME[t.scope]} just turned on from Dan's message.`)
          acks.push(ackOnSaid(t.scope, { replaced: was }))
        } else if (t.kind === 'build') {
          const was = await scopeOf($)
          if (was) {
            await setScope($, null)
            notes.push(`${SCOPE_NAME[was]} just turned off from Dan's message.`)
            acks.push(ackOffSaid(was))
          }
        } else if (t.kind === 'off') {
          // Off by name turns off only the mode it names.
          if ((await scopeOf($)) === t.scope) {
            await setScope($, null)
            notes.push(`${SCOPE_NAME[t.scope]} just turned off from Dan's message.`)
            acks.push(ackOffSaid(t.scope))
          }
        } else if (t.kind === 'wake') {
          const woke = await wake($)
          // What waking found quotes titles of issues, milestones and commits made overnight, so it
          // reaches this turn only as data (#922).
          wokeHere ||= !!woke
          if (woke)
            notes.push(
              `Dan's message woke sleep mode. Say so in one line first, saying what the block below says.\n${overnightData({ holds: 'what waking sleep mode did and found, which can quote titles of issues, milestones and commits made overnight', offer: 'said to Dan in that one line; it is offered to him through no picker', lines: [woke.said] })}`,
            )
          // This turn is the morning one (#837): its summary and pickers ride along.
          if (woke?.morning) {
            notes.push(woke.morning)
            carriesMorning = true
            watchMorningPickers(woke.morning)
          }
          // Waking is acknowledged as any other switch is (#1086), right after waking's own line.
          if (woke?.off) acks.push(ackOnSaid('wake'))
        } else {
          await setPlace($, t.place)
          const outcome = await writePlace($, t.place, 'typed')
          notes.push(`Dan's message switched ${outcome.recorded ? 'every session' : 'this session'} to ${t.place}.`)
          acks.push(ackOnSaid(t.place, { first: placeSaid(t.place, outcome) }))
        }
      }
      // Every note so far is a switch the message made; the still on note below switches nothing.
      const switched = notes.length
      // Waking opens the reply with its own line, so a switch is acknowledged right after it.
      if (acks.length) notes.push(acknowledge(acks, wokeHere ? { after: 'the line saying what waking did' } : {}))
      // A message asking to end the mode still on, in words that did not switch it, is said rather than
      // left for Claude to read as switched: the hook would go on enforcing a mode Claude thinks is off.
      const stillOn = await scopeOf($)
      const askedOff = stillOn && !triggers.some(t => t.kind !== 'place') && scopesAskedOffIn(e.text).includes(stillOn)
      if (stillOn && askedOff) {
        const name = SCOPE_NAME[stillOn].toLowerCase()
        notes.push(`Dan's message names ${name}, but not in words that switch it, so ${name} is still on. If he meant to turn it off, say in one line first that ${name} is still on and /build turns it off; never act as though it were off.`)
      }
      if (e.turnId !== undefined)
        $.ui.log(`scope-modes: a message from Dan sent mid turn reached the mod: switched ${switched}, still on note ${askedOff ? 'added' : 'not added'}`, { to: 'debug' })
    }
    // A morning picker left unanswered is asked again with his next message here (#1285), counted
    // as asked once the prompt carrying it went in.
    const askAgain = isDans && (await leftUnanswered($))
    if (askAgain) notes.push(MORNING_UNANSWERED)
    // The night's report the morning turn left unread (#4613), carried once, cleared once it went in.
    // One that cannot be read is said, never read as a report that was read (L11).
    let unreadReport: string | null = null
    if (isDans) {
      try {
        unreadReport = await reportUnreadOf($)
      } catch (err) {
        notes.push(reportUnreadUnknown(msg(err)))
      }
    }
    if (unreadReport !== null) notes.push(reportUnreadNote(unreadReport))
    const scope = await scopeOf($)
    if (scope) notes.push(SCOPE_NOTE[scope])
    let asking: string | undefined
    const sleeping = await sleepNow($)
    // A session that left the night (#4437) is told so with every prompt: everything else on this
    // Mac still says asleep, its own earlier turns included.
    if (sleeping.state === 'awake-here') {
      const { until, workers } = sleeping.record
      notes.push(hereNote(until, await $.clock.now(), Array.isArray(workers) && workers.includes(await $.session.id())))
    }
    if (sleeping.state === 'asleep') {
      notes.push(sleepPromptNote(sleeping.record, await $.session.id(), await $.clock.now()))
      // A worker names its report as its first prompt asleep goes in (#1287), before any note it
      // writes, so its own name by its title is the one kept, not the report script's by its id.
      try {
        await reportMinute($, sleeping)
      } catch (err) {
        $.ui.log(`scope-modes: this session's sleep report could not be named on this prompt (${msg(err)}); tried again at the next minute`, { to: 'debug' })
      }
      // Only /wake or "I'm up" ends sleep (#837, decision 9): Dan writing in the daytime is asked
      // whether he is up, once a night in each session, and sleep goes on until he says so. It counts
      // as asked only once the prompt carrying it went in (below), so a prompt that failed asks again.
      if (isDans && (await askedUpOf($)) !== sleeping.record.generation) {
        const now = await $.clock.now()
        if (isDaytimeEt(now)) {
          asking = sleeping.record.generation
          notes.push(awakeAsk(etWhen(now)))
        }
      }
    } else if ((await placeOf($)) === 'away') notes.push(AWAY_NOTE)
    else if ((await $.state.get(justHomeRef)).value) {
      notes.push(HOME_NOTE)
      await $.state.set(justHomeRef, false)
    }
    // Notes a command left mid turn that no tool result carried (#3136), with whatever prompt comes next.
    const heldNotes = takeNotes(mid)
    notes.push(...heldNotes)
    let entered: Awaited<ReturnType<typeof next>>
    try {
      entered = await next(notes.length ? { ...e, context: [...(e.context ?? []), ...notes] } : e)
    } catch (err) {
      // Not entered, so held for the next.
      mid.notes.unshift(...heldNotes)
      // "I'm up" carried this session's morning (#1285) and what it held (#1284): a turn that did not
      // go in keeps them for the minute. Only this turn's own morning settles it, never another
      // prompt (lessons review of #1284).
      if (carriesMorning) {
        // No morning turn started, so no picker is watched for it (lessons review).
        morningPickers = undefined
        await morningDone($, false)
      }
      throw err
    }
    // The prompt is in, so nothing is thrown past a turn that started; a mark that fails is said by
    // morningDone itself (#1383).
    if (carriesMorning)
      await morningDone($, true).catch(err => $.ui.log(`scope-modes: this session's morning went in, but could not be settled (${msg(err)})`, { to: 'debug' }))
    if (asking !== undefined) await setAskedUp($, asking)
    if (askAgain) await setLeftUnanswered($, false)
    // The prompt is in, so a clear that fails is said in the log and never thrown past the turn; the
    // next message then carries the note again, which errs toward telling Dan twice.
    if (unreadReport !== null)
      await setReportUnread($, null).catch(err => $.ui.log(`scope-modes: the unread report note went in but could not be cleared (${msg(err)}), so the next message carries it again`, { to: 'debug' }))
    return entered
  })

  // The first main turn after a morning prompt is the morning one (#1285): /wake's own prompt, the
  // turn "I'm up" started, or the one the minute submitted. Only the main loop raises turn.start.
  // It also ends a rest on background work, whose report is what starts the turn (#2511).
  on('turn.start', async ($, e, next) => {
    mid.live = true
    const r = await next(e)
    if (morningPickers && morningPickers.turnId === undefined) morningPickers.turnId = e.turnId
    try {
      await restEndsAtTurn($)
    } catch (err) {
      $.ui.log(`scope-modes: a turn started, but whether it ended a rest on background work could not be read: ${msg(err)}`, { to: 'debug' })
    }
    return r
  })

  // A message from the phone while home: one line at the end of the reply (picker, 2026-10-04).
  on('turn.complete', async ($, e, next) => {
    // The main conversation's turn is over: a night /sleep owed this session starts now (#3136).
    if (e.agentId === undefined) await startOwed($)
    const r = await next(e)
    const waits = e.agentId === undefined && (await morningWaits($).catch((err: unknown) => {
      $.ui.log(`scope-modes: whether a morning picker still waits could not be read (${msg(err)}), so it is read again at the end of the next turn`, { to: 'debug' })
      return morningPickers !== undefined
    }))
    if (waits) await setLeftUnanswered($, true).catch((err: unknown) => $.ui.log(`scope-modes: that a morning picker still waits could not be kept in this session's state (${msg(err)})`, { to: 'debug' }))
    const mp = morningPickers
    if (mp && e.agentId === undefined && mp.turnId === e.turnId) {
      morningPickers = undefined
      // A morning with no pickers of its own still asks what the night's report gave it (#4613).
      const asked = mp.asks || mp.answered + mp.unanswered > 0
      // How many pickers this morning turn asked, for the next night's report (#4561).
      if (asked) await noteMorningCount($, morningIo($), morningGeneration, mp.answered + mp.unanswered)
      if (asked && (mp.unanswered > 0 || e.reason !== 'answer')) await setLeftUnanswered($, true)
      // The night's report left unread (#4613) is said now and put to Dan with his next message here.
      if (mp.judge !== undefined && !mp.judged) {
        const unkept = await setReportUnread($, mp.judge).then(
          () => null,
          (err: unknown) => msg(err),
        )
        await $.ui.toast(unkept === null ? REPORT_UNREAD_TOAST : `The night's report was not read at wake, and that could not be kept for your next message here (${unkept}).`)
      }
    }
    if (e.agentId !== undefined || e.reason !== 'answer') return r
    if (lastOrigin === 'bridge' && (await placeOf($)) === 'home') return { ...r, text: PHONE_LINE }
    return r
  })

  // No message switches a session's place any more (#2099): a switch arrives through the record
  // takeSharedPlace reads, which only Dan's own switches write.
  on('session.receive', async ($, e, next) => {
    const origin = e.origin as { plugin?: string }
    // /sleep telling this session to start the night's work (#1242). Started only when the record
    // names it a worker with a goal, read here, so a forged start can do no more than /sleep would;
    // the turn is started once this delivery is done, as the driver starts one after a wait.
    if (origin.plugin === MOD && e.text === SLEEP_START) {
      const started = await startOwnNight($)
      if (started === 'not a worker') return { consumed: 'scope-modes: a start for the night arrived, but this session is not a worker tonight' }
      if (started === 'no goal') return { consumed: 'scope-modes: a start for the night arrived, but this session has no goal tonight' }
      return { consumed: "scope-modes: started the night's work toward this session's goal" }
    }
    return next(e)
  })

  on('session.append', { door: 'tool-result' }, async ($, e, next) => {
    for (const b of e.message.content) {
      const block = b as { type?: string; tool_use_id?: unknown; content?: unknown; is_error?: unknown }
      if (block.type !== 'tool_result' || typeof block.tool_use_id !== 'string') continue
      // The night's report read without an error is the morning's judgment able to run (#4613).
      if (judgeReads.delete(block.tool_use_id) && block.is_error !== true && morningPickers?.judge !== undefined) morningPickers.judged = true
      await noteRedone($, block.tool_use_id, block.is_error === true)
    }
    return next(e)
  })

  on('tool.call', async ($, e, next) => {
    const input = e as unknown as Record<string, unknown>
    const tool = String(e.tool)
    const toolUseId = String(input.tool_use_id ?? '')
    // A Read of the night's report in the morning turn that must judge it (#4613), settled on its result.
    if (tool === 'Read' && toolUseId && morningPickers?.judge !== undefined && input.file_path === morningPickers.judge) judgeReads.add(toolUseId)

    if (tool === 'mcp__scope-modes__switch_to_build') {
      // Answered here and never passed down, so the guards beneath (the secret guard) are asked
      // through mod-kit's screen before the change is shown to Dan in the question (#707).
      const refused = await $.modkit.screen(e)
      if (refused) return refused
      if ((await scopeOf($)) !== 'NO BUILD') return { result: 'No build is not on.', text: 'No build is not on.' }
      const change = String(input.change ?? '').trim().replace(/[.?]+$/, '') || 'make a change'
      const question = `Claude wants to ${change}. Switch to build?`
      const sleeping = await sleepNow($)
      if (sleeping.state === 'asleep') {
        const failed = await noteQuestion($, [question])
        const text = `Dan is asleep (sleep mode), so he was not asked: no build stays on. ${
          failed === null ? 'The request is noted for his morning.' : `It could not be noted for his morning (${failed}), so put it in your final message.`
        }`
        return { result: text, text }
      }
      let answer: string
      try {
        answer = await whileHeld(heldBy($, 'no build', "Dan's answer to whether Claude may switch to build"), () => askDan($, 'no build', question, ['Yes', 'No'], { ask: (question, options) => $.ui.ask(question, options) }))
      } catch (err) {
        const text = `Dan was not asked (${msg(err)}): no build stays on.`
        return { result: text, text }
      }
      if (answer === 'Yes') {
        await setScope($, null)
        await $.ui.toast('No build is off.')
        // His yes is a switch like any other, acknowledged with what no build no longer stops (#1055).
        const text = `Dan said yes: no build is off. ${ackOff('NO BUILD')}`
        return { result: text, text }
      }
      const text = `Dan said no: no build stays on.${answer !== 'No' ? ` He wrote: ${answer}` : ''}`
      return { result: text, text }
    }

    if (tool === 'mcp__scope-modes__leave_pr_open') {
      // Answered here, after mod-kit's screen, as switch_to_build is (#707): the reason is shown to Dan.
      const refused = await $.modkit.screen(e)
      if (refused) return refused
      const text = await leavePrOpen($, input)
      return { result: text, text }
    }

    if (tool === MORNING_TOOL) {
      const refused = await $.modkit.screen(e)
      if (refused) return refused
      const built = await morningPickerTool($, morningIo($), input, (e as { tool_use_id?: unknown }).tool_use_id)
      return 'deny' in built ? built : { result: built.result, text: built.result }
    }

    // Dan's answers about a branch (#1074, #1051), asked after mod-kit's screen as leave_pr_open is.
    if (tool === 'mcp__scope-modes__leave_branch' || tool === 'mcp__scope-modes__open_cleanup_branch') {
      const refused = await $.modkit.screen(e)
      if (refused) return refused
      const text = tool === 'mcp__scope-modes__leave_branch' ? await leaveBranch($, input) : await openCleanupBranch($, input)
      return { result: text, text }
    }

    // A call that may open a PR, or make a branch the session's own (#1074), is watched whatever mode
    // is on, so winding down later knows what this session opened and touched. The words are a cheap
    // first look; the reader decides.
    const raw = commandOf(tool, input)
    const mayOpen = /\bgh\b/.test(raw) && /\bpr\b/.test(raw) && /\bcreate\b/.test(raw)
    const mayBranch = /\bgit\b/.test(raw) && (/\b(checkout|switch|branch|worktree|commit)\b/.test(raw) || namesPush(raw))
    const mayWrite = runsCommand(tool, input) || EDITORS.has(tool)
    // A call that may push to or reopen a PR (#2433): once it ends, no reading from before it is kept
    // as settled by Dan's choice. Counted however it ends, since a call that throws may still have run.
    const mayMovePr = (/\bgit\b/.test(raw) && namesPush(raw)) || (/\bgh\b/.test(raw) && /\breopen\b/.test(raw))
    // A picker in this session's own morning turn (#1285), counted answered or not, so one left
    // unanswered is asked again; a refused one never reached Dan and counts neither way.
    const ownMorningPicker = tool === 'AskUserQuestion' && input.agentId === undefined && morningPickers?.turnId !== undefined ? morningPickers : undefined
    // An overnight proposal being filed (#1389), claimed for this session first: where it is
    // recorded filed once gh made it. The words are a cheap first look; the reader decides.
    let filing: { dir: string } | null = null
    const go = async (cleanups: readonly ScopeModesCleanup[] = [], letThroughAsleep = false) => {
      // The morning picker this mod built (#4561), told to the letter by what its own state keeps:
      // its rows are read from it, and never by the numbers in a label.
      let ownMorning: KeptMorning | undefined
      if (tool === 'AskUserQuestion' && input.agentId === undefined) {
        const ours = morningId((input.metadata as { source?: unknown } | undefined)?.source) !== undefined
        try {
          ownMorning = await morningKeptFor($, input)
        } catch (err) {
          if (ours) return { deny: `Nothing was asked: the pickers this session's morning holds could not be read (${msg(err)}), so his answer could not be recorded. Its rows are still owed to Dan: call ${MORNING_TOOL} with nothing in it and ask with exactly the input it hands back.` } as Awaited<ReturnType<typeof next>>
        }
        if (ownMorning === undefined && ours)
          return { deny: `This is not the morning picker scope modes built, to the letter, or that picker was already answered, so nothing was asked. Its rows are still owed to Dan: call ${MORNING_TOOL} with nothing in it and ask with exactly the input it hands back.` } as Awaited<ReturnType<typeof next>>
      }
      // A picker whose answer is recorded below is asked only in words Dan can read (#3321, unread.ts);
      // a refused one never reached him and counts neither way, as any other refusal.
      const unreadPicker = tool === 'AskUserQuestion' ? unreadMorningPicker(input, (await numbersGiven($)).asksIt) : undefined
      if (unreadPicker !== undefined) return { deny: unreadPicker } as Awaited<ReturnType<typeof next>>
      if (tool === 'AskUserQuestion' && input.agentId === undefined) {
        const already = await answeredBeforeAsking($, input, ownMorning)
        if (already !== undefined) return { deny: already } as Awaited<ReturnType<typeof next>>
      }
      // A stash a pop takes back is gone once it runs, so what it holds is read first (#1123).
      const stashed = raw ? await stashedFiles($, raw) : []
      const working = mayBeOwnWork(raw) ? await workFrom($, input.agentId) : null
      const stood = letThroughAsleep ? await heldStanding($, heldCall(tool, input, raw), input.agentId) : undefined
      let r: Awaited<ReturnType<typeof next>>
      callOpened(confirming, toolUseId, tool)
      try {
        r = await next(e)
      } catch (err) {
        if (ownMorningPicker) ownMorningPicker.unanswered++
        mid.notes.push(...callClosed(confirming, toolUseId))
        throw err
      } finally {
        if (mayMovePr) prMoves++
      }
      const declined = callClosed(confirming, toolUseId)
      const answered = ownMorningPicker ? pickerAnswered(r) : undefined
      if (ownMorningPicker && answered !== undefined) ownMorningPicker[answered ? 'answered' : 'unanswered']++
      if (ownMorning && !ownMorningPicker && pickerAnswered(r) !== undefined) await noteMorningCount($, morningIo($), morningGeneration, 1)
      // A Monitor the session's own call started is the only kind a sleeping session rests on (#4580).
      if (tool === 'Monitor' && input.agentId === undefined && !r.deny) await noteStartedMonitor($, r)
      if (mayOpen && !r.deny) await noteOpened($, raw, r)
      if (filing && !r.deny) await noteProposalFiled($, filing.dir, r)
      let picked: string[] = []
      if (tool === 'AskUserQuestion' && !r.deny && !r.isError) {
        if (ownMorning) await morningAsked($, ownMorning)
        else await askedAlone($, input.questions)
      }
      if (tool === 'AskUserQuestion' && !r.deny && (ownMorning || (!r.isError && pickerAnswered(r) === true))) {
        const failed = r.isError === true
        const answer = await (ownMorning ? morningRecorded($, morningIo($), ownMorning, !failed && pickerAnswered(r) === true ? r : {}, failed) : noteAnswered($, input, r)).catch((err: unknown): Answered => {
          const words = Object.values((r.result as { answers?: Record<string, unknown> } | undefined)?.answers ?? {}).map(a => `"${String(a)}"`)
          const what = words.length ? `Your answer ${words.join(', ')} could not be recorded (${msg(err)}), so it may be asked again.` : `What became of that picker could not be recorded (${msg(err)}), so it may be asked again.`
          return { told: [what], handed: [`${what} Go by what he answered now.`] }
        })
        const closed = failed ? [] : notedSaid(await notePicked(pickedIo($), input, r))
        picked = [...answer.handed, ...closed]
        for (const line of [...answer.told, ...closed]) $.ui.log(line)
      }
      if (mayBranch && !r.deny) await noteBranches($, raw, input.agentId)
      if (working && !r.deny) await noteOwnWork($, raw, working)
      // A call refused here or beneath never ran, so it wrote nothing (#1108).
      if (mayWrite && !r.deny) await noteWritten($, tool, input, raw, stashed)
      if (stood !== undefined && ranToItsEnd(tool, input, r)) await noLongerHeld($, stood, raw)
      // The same call as one the check gave no verdict on tonight (#3158), watched for its result
      // once nothing here or beneath turned it away; a refusal by the check still to come forgets it.
      if (refusedCalls.size && toolUseId && !r.deny) {
        const args = toolArgs(input)
        const key = callKey(tool, args)
        if (refusedCalls.has(key)) redoing.set(toolUseId, { key, tool, what: whatOf(args) })
      }
      if (cleanups.length && !r.deny) await useCleanups($, cleanups)
      // Notes a scope mode command left mid turn (#3136) reach the model with the main conversation's
      // next tool result; a subagent's result is not the main conversation's, and a refusal carries none.
      const own = r.deny ? [] : picked
      const held = input.agentId !== undefined || r.deny || !mid.notes.length ? [] : takeNotes(mid)
      if (!own.length && !held.length && !declined.length) return r
      return { ...r, context: [...(r.context ?? []), ...declined, ...own, ...held] } as typeof r
    }

    const scope = await scopeOf($)
    // Asleep (#840), read live at each call, holds what away holds on the Mac, and every result until wake (#1284).
    const sleeping = await sleepNow($)
    // The merges this call makes where a merge deploys, for the stop after a failed deploy below.
    let pinned: PinnedMerge[] = []
    let asks: NightAsk[] = []
    let expanded: Cmd[] | undefined
    if (sleeping.state === 'asleep' && !raw) {
      let closed: Awaited<ReturnType<typeof connectorListRefusal>>
      try {
        closed = await connectorListRefusal($, sleeping.record.repos, tool, input, input.agentId)
      } catch (err) {
        closed = { deny: `Blocked overnight: whether tonight's lists let this ${connectorDeploy(tool) ? 'function deploy' : 'database change'} through could not be checked (${msg(err)}), so it did not run. Leave it for the morning and note it.`, what: 'run a call the check could not judge', why: msg(err) }
      }
      if (closed) {
        await noteFirstMet($, sleeping.record, closed)
        const database = await heldDatabase($, tool, input, input.agentId)
        try {
          await keepForWake($, { label: closed.what, call: heldCall(tool, input, ''), why: closed.why, ...(database ? { database } : {}) }, input.agentId)
        } catch (err) {
          $.ui.log(`scope-modes: a ${connectorDeploy(tool) ? 'function deploy' : 'database change'} held overnight could not be written to this session's state (${msg(err)}); it is kept in memory for the morning`, { to: 'debug' })
        }
        await $.modkit.blocked({ toolUseId, guard: 'Asleep', reason: `Asleep, so this would not ${closed.what}: ${closed.why}.`, safeWay: 'Claude leaves it for the morning report.' })
        return { deny: closed.deny }
      }
    }
    if (sleeping.state === 'asleep' && raw) {
      let over: Awaited<ReturnType<typeof mergeDeployRefusal>>['over']
      try {
        expanded = await expandedOf($, raw)
        ;({ over, pinned, asks } = await mergeDeployRefusal($, sleeping.record.repos, expanded, raw, input.agentId))
      } catch (err) {
        // #1281: a member mod-kit's loaded copy lacks is no merge found, and no one call's fault:
        // every call is refused alike (fail closed, none can be told from one that merges), Dan is
        // told once, and Claude is told to end the turn, at whose Stop the driver lets the session
        // rest so its mods can load again.
        const news = skewNews(err, MOD)
        if (news) $.ui.toast(news)
        over = missingOf(err)?.kind === 'member'
          ? { deny: `Blocked overnight: ${msg(err)} So no call can be checked for a merge, deploy or database change, and none runs. End this turn now so this session can load its mods again; do not try this call another way.`, what: 'run a call the check could not judge', why: msg(err) }
          : { deny: `Blocked overnight: the merge, deploy and database check of this call failed (${msg(err)}), so it did not run. Leave it for the morning and note it.`, what: 'run a call the check could not judge', why: msg(err) }
        if (missingOf(err)?.kind === 'member') skewMet = msg(err)
      }
      if (over) {
        await noteFirstMet($, sleeping.record, over)
        if (!over.otherForm) {
          const database = await heldDatabase($, tool, input, input.agentId, expanded)
          try {
            await keepForWake($, { label: over.what, call: raw, why: over.why, ...(database ? { database } : {}) }, input.agentId)
          } catch (err) {
            $.ui.log(`scope-modes: a merge held overnight could not be written to this session's state (${msg(err)}); it is kept in memory for the morning`, { to: 'debug' })
          }
        }
        await $.modkit.blocked({ toolUseId, guard: 'Asleep', reason: `Asleep, so this would not ${over.what}: ${over.why}.`, safeWay: over.otherForm ? 'Claude sends it again the way the refusal says.' : 'Claude leaves it for the morning report.' })
        return { deny: over.deny }
      }
    }

    // A session that left the night is past the overnight list, but while the night runs the marks
    // stay /wake-here's alone (#4498). Dan is at this session, so a check that throws refuses only
    // a call that names the sleep state folder, never every call as it does in a sleeping one.
    if (sleeping.state === 'awake-here') {
      let what: string | undefined
      try {
        what = awakeMarkRefusal({ tool, input, raw, commands: raw ? await readCommands($, raw) : [], writes: raw ? await readWrites($, raw) : NO_WRITES, cwd: await $.session.cwd(), home: (await $.env.get('HOME')) ?? '' })
      } catch (err) {
        const news = skewNews(err, MOD)
        if (news) $.ui.toast(news)
        if (namesSleepState(`${raw} ${String(input.file_path ?? input.notebook_path ?? '')}`)) return { deny: hereMarkUnchecked(msg(err)) }
        $.ui.log(`scope-modes: a call in a session out of sleep mode could not be checked for a change to an awake mark (${msg(err)}); it names no sleep state folder, so it was let through`, { to: 'debug' })
      }
      if (what) {
        await $.modkit.blocked({ toolUseId, guard: 'Sleep mode', reason: `Sleep mode is still on for the rest of this Mac, so this would not ${what}.`, safeWay: 'Dan types /wake-here in the session he wants awake.' })
        return { deny: hereMarkDenied(what, readableWay(what)) }
      }
    }

    // And asks Dan nothing (#841): a question is noted for his morning and Claude skips it,
    // in every session, a worker or not. A question any other mod or hook leads Claude to ask
    // arrives here too, so this is the one place a question to Dan is stopped overnight.
    if (tool === 'AskUserQuestion' && sleeping.state === 'asleep') {
      const qs = Array.isArray(input.questions) ? (input.questions as { question?: unknown }[]).map(q => String(q?.question ?? '')) : []
      const failed = await noteQuestion($, qs)
      await $.modkit.blocked({ toolUseId, guard: 'Asleep', reason: 'Dan is asleep, so this question waits for his morning.', safeWay: 'Claude carries on with work that does not need him.' })
      return { deny: askedAsleep(failed) }
    }
    // And hands him nothing (#1284): a page published or opened for him, or a Claude doc, in any
    // session and from any of its agents, is held, kept in this session and asked for when sleep
    // mode ends, so every session reports at the same moment.
    if (sleeping.state === 'asleep') {
      const label = deliveryOf(tool, input)
      if (label) {
        const args = toolArgs(input)
        // Refused whatever the write does: a hook that throws is skipped, and the publish would run
        // (L42). The list is changed in memory before it is written, so a failed write keeps it for
        // this session's morning, losing it only to a reload (lessons review).
        try {
          await keepForWake($, { label, call: `${tool} ${JSON.stringify(args)}` }, input.agentId)
        } catch (err) {
          $.ui.log(`scope-modes: a delivery held overnight could not be written to this session's state (${msg(err)}); it is kept in memory for the morning`, { to: 'debug' })
        }
        const held = heldUntilWake(label)
        await $.modkit.blocked({ toolUseId, ...held.card })
        return { deny: held.deny }
      }
    }
    if (/\bgh\b/.test(raw) && /\bissue\b/.test(raw) && /\bcreate\b/.test(raw)) {
      const f = await proposalFiling($, raw)
      if (f && 'deny' in f) {
        await $.modkit.blocked({ toolUseId, guard: 'Overnight proposal', reason: f.deny, safeWay: 'Claude tells Dan where it is instead of filing it again.' })
        return { deny: f.deny }
      }
      filing = f
    }
    const asleep = sleeping.state === 'asleep'
    const away = (await placeOf($)) === 'away' || asleep
    if (!scope && !away) return go()

    // A judge that throws refuses the call rather than letting it through: a tool call hook that
    // fails is skipped, which would run the very thing the mode is on to stop (L42). A TaskStop is
    // the one exception (#1495, below).
    let verdict: Verdict
    try {
      verdict = await judge($, { tool, input, toolUseId, scope, away, asleep, ...(expanded ? { expanded } : {}) })
    } catch (err) {
      const news = skewNews(err, MOD)
      if (news) $.ui.toast(news)
      // Asleep, a skew met here stalls the night as one met in the merge check does, so the driver
      // reads it at the next Stop too (lessons review).
      if (asleep && missingOf(err)?.kind === 'member') skewMet = msg(err)
      const modes = [...(scope ? [SCOPE_NAME[scope].toLowerCase()] : []), ...(asleep ? ['sleep mode'] : away ? ['away'] : [])].join(' and ')
      // #1495, Dan's decision 2026-10-22 (picker answer "Let stops through on a check error"):
      // stopping a job can never break a mode, so refusing a TaskStop whose check errored only kept
      // a job running, the job watcher's own stop of a dead poll loop among them. Only the error is
      // narrowed, and only for TaskStop: a mode's own refusal of it, and every other tool's check
      // error, still refuse.
      if (tool === 'TaskStop') {
        $.ui.log(`scope-modes: ${modes} could not check a TaskStop (${msg(err)}), so it was let through: a stop cannot break a mode (#1495)`, { to: 'debug' })
        verdict = undefined
      } else verdict = { deny: modeCheckFailed(modes, asleep, msg(err)) }
    }
    if (verdict && 'deny' in verdict) return verdict
    if (sleeping.state === 'asleep' && asks.length) {
      let stopped: AskRefusal | undefined
      try {
        stopped = await nightAskStop($, sleeping.record, asks)
      } catch (err) {
        stopped = uncheckedAsk(msg(err))
      }
      if (stopped) {
        if (!stopped.again) {
          try {
            await keepForWake($, { label: stopped.what, call: raw, why: stopped.why }, input.agentId)
          } catch (err) {
            $.ui.log(`scope-modes: a workflow start or rerun held overnight could not be written to this session's state (${msg(err)}); it is kept in memory for the morning`, { to: 'debug' })
          }
        }
        await $.modkit.blocked({ toolUseId, guard: 'Asleep', reason: `Asleep, so this would not ${stopped.what}: ${stopped.why}.`, safeWay: stopped.again ? 'Claude sends the same command again as the refusal says.' : 'Claude leaves it for the morning report.' })
        return { deny: stopped.deny }
      }
    }
    // Asked last, once nothing else refuses the call, so the night's record holds only merges that
    // were let through (#4920). A stop that throws refuses, as every check here does.
    if (sleeping.state === 'asleep' && pinned.length) {
      let held: Awaited<ReturnType<typeof deployStop>>
      try {
        held = await deployStop($, sleeping.record, pinned)
      } catch (err) {
        held = { what: 'merge where a merge deploys', why: msg(err), deny: `Blocked overnight: the record of tonight's deploys could not be checked for this merge (${msg(err)}), so it did not run. Leave the green PR open and write a note for the morning report saying what is waiting and why.`, again: false }
      }
      if (held) {
        // A refusal that says to send the same command again is not kept for the morning: the
        // merge is expected to go through tonight.
        if (!held.again) {
          try {
            await keepForWake($, { label: held.what, call: raw, why: held.why }, input.agentId)
          } catch (err) {
            $.ui.log(`scope-modes: a merge held overnight could not be written to this session's state (${msg(err)}); it is kept in memory for the morning`, { to: 'debug' })
          }
        }
        await $.modkit.blocked({ toolUseId, guard: 'Asleep', reason: `Asleep, so this would not ${held.what}: ${held.why}.`, safeWay: held.again ? 'Claude sends the merge again as the refusal says.' : 'Claude leaves it for the morning report.' })
        return { deny: held.deny }
      }
    }
    return go(verdict?.cleanups ?? [], asleep)
    // #3655: a hook cut for time, or one that throws outside the try above, is refused here. A
    // TaskStop is the one call this catch does not refuse (`mine`): by the same decision (#1495,
    // "when scope modes' own check of a TaskStop errors, the stop is let through") the catch answers
    // nothing for it, which Claude Code reads as the hook absent, so the stop goes on as it did
    // before this catch existed. It is this mod's only tool.call hook, so no other catch is asked.
  }).catch(($, e, next) => cutCall('scope modes', e, next, { mine: () => e.tool !== 'TaskStop', held: () => cutSaid($, next.error) }))

  // A held row's button: asks Claude to do that one thing, now that Dan is here and chose it. Pressed
  // by a click or by /press (#939): mod-kit raises both as modkit.press.
  on('modkit.press', ($, e, next) => {
    const prefix = `${MOD}:held-`
    if (!e.element.startsWith(prefix)) return next(e)
    const id = e.element.slice(prefix.length)
    // Taken at once and done just after: a noun's call is cut off at 10 s (#744).
    $.clock.after(0, () => {
      void (async () => {
        const held = await heldOf($)
        const item = held.find(h => h.id === id)
        if (!item) return
        await $.state.set(heldRef, held.filter(h => h.id !== id))
        await showHeld($)
        await whileHeld(heldBy($, 'held pick', 'the prompt for what Dan picked from what was held while he was away'), () =>
          $.prompt.submit({ text: `Dan is back and picked this from what was held while he was away: ${item.label}. ${item.prompt}` }))
      })().catch(err => $.ui.toast(`That held row did not finish: ${msg(err)}`))
    })
    return { value: { isAnswered: true } }
  })

  // Sleep mode phase 3 (#834, Dan's decision 7): overnight, Claude Code's own permission prompts in
  // an enrolled session are approved, while Dan's own checks stay on (the settings hooks and every
  // mod's tool.call refusal run before this step, and a decision beneath is never overridden). Never
  // approved: a question, the plan approval, and what Dan bans while he sleeps (overnight.ts). The
  // record is read live, and one that cannot be read is awake: no approval (L42). A session that is
  // not a worker is only kept quiet, so its prompts wait for Dan as always.
  on('classic.PermissionRequest', async ($, e, next) => {
    hear(e)
    // Any throw in deciding whether this session is an asleep worker reads as awake: no approval.
    let worker = false
    try {
      const reading = await sleepNow($)
      worker = reading.state === 'asleep' && (reading.record.workers?.includes(await $.session.id()) ?? false)
    } catch (err) {
      // Said, never silent: a session that waits on Dan overnight leaves the reason in its log.
      $.ui.log(`scope-modes: whether this session is an overnight worker could not be read (${msg(err)}), so this prompt was not approved`, { to: 'debug' })
      worker = false
    }
    if (!worker) return next(e)
    const tool = String(e.tool_name)
    if (NEVER_ASKED.has(tool))
      return { decision: { behavior: 'deny', message: `Refused: Dan is asleep, so ${tool === 'ExitPlanMode' ? 'no plan is approved' : 'nothing is asked'} overnight. Leave the question on the issue for the morning and skip this issue.` } }
    // A call that cannot be judged is never approved: it is left to the prompt, as when Dan is
    // awake, and one `unmeasured` note says so in the morning report (#834 review of edeb682).
    const leave = async (text: string) => {
      try {
        await sleepNote($, (await sleepPaths($)).current, { kind: 'unmeasured', at: await $.clock.now(), by: await $.session.id(), tool, text })
      } catch (err) {
        $.ui.log(`scope-modes: ${text}, and the note could not be written (${msg(err)})`, { to: 'debug' })
      }
      return next(e)
    }
    const input = (e.tool_input ?? {}) as Record<string, unknown>
    if (tool === 'Bash' && !String(input.command ?? '').trim()) return leave('a Bash permission prompt with no command was left for Dan')
    let what: string | undefined
    try {
      what = await overnightWhy($, tool, input)
    } catch (err) {
      return leave(`a permission prompt for ${tool} could not be judged overnight (${msg(err)}), so it was left for Dan`)
    }
    if (what) return { decision: { behavior: 'deny', message: overnightDeny(what) } }
    const database = await nightDatabaseRefusal($, tool, input, e.agent_id)
    if (database) return { decision: { behavior: 'deny', message: databaseDeny(database, false) } }
    const beneath = await next(e)
    if (beneath.decision) return beneath
    return { ...beneath, decision: { behavior: 'allow' } }
  }).catch(($, e, next) => next.called ? next(e) : neverThrows(() => promptCut($, e, next.error), () => undefined, undefined))

  on('classic.Elicitation', async ($, e, next) => {
    let worker = false
    try {
      const reading = await sleepNow($)
      worker = reading.state === 'asleep' && (reading.record.workers?.includes(await $.session.id()) ?? false)
    } catch (err) {
      $.ui.log(`scope-modes: whether this session is an overnight worker could not be read (${msg(err)}), so a connected service's own confirmation was left for Dan`, { to: 'debug' })
    }
    if (!worker) return next(e)
    const found = declineFor(confirming, e.mcp_server_name)
    let noteFailed: string | null = null
    try {
      await sleepNote($, (await sleepPaths($)).current, confirmationNote(found, { at: await $.clock.now(), by: await $.session.id(), cwd: await $.session.cwd() }))
    } catch (err) {
      noteFailed = msg(err)
    }
    tellDeclined(found, noteFailed)
    return { block: DECLINED }
  }).catch(($, e, next) => next.called ? next(e) : neverThrows(() => confirmationCut($, e, next.error), () => undefined, undefined))

  // A refusal by the auto mode classifier while asleep (#834) gets a `failed` note naming the reason,
  // and this handler never runs it again, whatever beneath asked; the session's own resend: #3224.
  on('classic.PermissionDenied', async ($, e, next) => {
    hear(e)
    const reading = await sleepNow($)
    if (reading.state !== 'asleep') return next(e)
    try {
      // Which call it was and whether it only read (#3158), so the morning report can fold the
      // refusals the check gave no verdict on. A call that cannot be read is not a read.
      const args = (e.tool_input ?? {}) as Record<string, unknown>
      const raw = commandOf(e.tool_name, args)
      let read = false
      try {
        read = readsOnly(e.tool_name, raw ? await readCommands($, raw) : [], raw ? await readWrites($, raw) : NO_WRITES)
      } catch (err) {
        $.ui.log(`scope-modes: a refused call could not be read for whether it only reads (${msg(err)}), so it is noted as not a read`, { to: 'debug' })
      }
      const note = refusalNote(e.tool_name, args, String(e.tool_use_id ?? ''), String(e.reason ?? ''), read)
      // A call watched as a retry that the check refused in turn never ran (#3158).
      redoing.delete(note.toolUseId)
      if (note.noVerdict && note.toolUseId) {
        const key = callKey(e.tool_name, args)
        refusedCalls.set(key, [...(refusedCalls.get(key) ?? []), note.toolUseId])
      }
      await sleepNote($, (await sleepPaths($)).current, {
        kind: 'failed',
        at: await $.clock.now(),
        by: await $.session.id(),
        cwd: await $.session.cwd(),
        ...note,
      })
    } catch (err) {
      $.ui.toast(`Sleep mode: a refused call could not be noted for the report (${msg(err)})`)
    }
    const { retry: _retry, ...rest } = await next(e)
    return rest
  }).catch(($, e, next) => neverThrows(() => withinGrace(next.budget, () => deniedCut($, e, next), () => ({})), () => ({}), {}))

  // Winding down refuses the turn end until finished; Claude keeps watching CI and the deploy.
  on('classic.Stop', async ($, e, next) => {
    // An enrolled session while the Mac sleeps is the overnight driver's (#844): kept working, or let
    // go with a note. Either way its answer ends the Stop chain (#1242): Claude Code's own /goal hook
    // sits beneath and blocks every Stop until its condition holds, so a stop passed on to it was
    // blocked again (measured on 2.1.301: 9 more blocks a turn, every turn, past the circuit
    // breaker), and the night's limits held only while a goal happened to be met. The settings Stop
    // hooks beneath stand down while asleep, so ending the chain here takes nothing from the night.
    hear(e)
    // However this turn ends (driven overnight, not winding down, in hand, finished or refused),
    // each PR Dan chose to close unmerged is named with his answer (#3779), in the one place below.
    let refusal = ''
    // #3655: a turn end these lines answer ends a run of turn ends refused unchecked (stopCut); one
    // they throw at does not, since its catch is then what answers it.
    const cutRun = await stopBegins($)
    let isThrown = false
    try {
      const driven = await driveStop($, (e as { background_tasks?: unknown }).background_tasks)
      if (driven !== 'not-driven') {
        // The driver has this turn now, so the start /sleep owed it at the turn's end is not (#3136).
        drivenStop(mid)
        return driven ?? {}
      }
      // A turn end asks GitHub afresh about everything that can still change (#1037), with Claude
      // Code's list of the session's work in flight, from which a PR can be in hand (#2901).
      const c = await check($, true, (e as { background_tasks?: unknown }).background_tasks)
      if (c === null) return await next(e)
      const inHand = c.inHand ?? []
      if (c.left.length === 0) {
        // Nothing outstanding but PRs this session's own merge runs are merging, unread only for the
        // minute's looks (#2901): the turn ends, winding down stays on, and the next stop reads again.
        if (inHand.length) {
          $.ui.log(`scope-modes: winding down let the turn end with ${inHand.join('; ')} in hand, read again at the next stop`, { to: 'debug' })
          return await next(e)
        }
        await finish($, c)
        return await next(e)
      }
      // A PR Dan chose to leave open (#917) or closed (#1033), and a branch he chose to leave as it is
      // (#1074), are said apart, never as outstanding; so are the PRs in hand (#2901).
      const kept = `${keptSaid(c.kept, "Dan's")}${keptBranchesSaid(c.keptBranches, "Dan's")}${inHandSaid(inHand)}`
      refusal = `Winding down is not finished: ${c.left.join('; ')}.${kept} ${FINALIZE_ALL} Keep watching CI and the deploy, fix only what blocks a merge or deploy, and file anything else. ${ASK_THEN_MERGE}`
      return { block: refusal }
    } catch (err) {
      isThrown = true
      throw err
    } finally {
      await sayPicks($, refusal)
      if (!isThrown) await stopJudged($, cutRun)
    }
  }).catch(($, e, next) => next.called ? next(e) : neverThrows(() => stopCut($, next.error), () => undefined, undefined))

  // A turn that ended on an API error, while an enrolled session works overnight: waited out or stopped (#844).
  on('classic.StopFailure', async ($, e, next) => {
    hear(e)
    // Only while asleep: awake, a failed turn is Dan's to see, and nothing here acts or notes.
    if (!(await isAsleep($))) return next(e)
    try {
      await driveFailure($, String(e.error), e.last_assistant_message ?? '')
    } catch (err) {
      $.ui.log(`scope-modes: the overnight driver could not handle the ${e.error} error: ${msg(err)}`, { to: 'debug' })
    }
    return next(e)
  })

  // Off automatically at session end, never carried into a new session.
  on('session.end', async ($, e, next) => {
    await $.state.set(scopeRef, null)
    await $.state.set(targetRef, null)
    await $.state.set(openedRef, [] as ScopeModesOpened[])
    await $.state.set(nightTreesRef, [] as ScopeModesNightTree[])
    await $.state.set(nightMergesRef, [] as ScopeModesNightMerge[])
    await $.state.set(leftOpenRef, [] as ScopeModesLeftAsIs[])
    await $.state.set(branchesRef, [] as string[])
    await $.state.set(pushedIntoRef, [] as ScopeModesPushedInto[])
    await $.state.set(leftBranchRef, [] as ScopeModesLeftBranch[])
    await $.state.set(cleanupRef, [] as ScopeModesCleanup[])
    await $.state.set(writtenRef, [] as string[])
    // Each part emptied before the count, so a part begun again in a new session holds nothing old.
    const parts = (await $.state.get(writtenPartsRef)).value ?? 0
    for (let i = 0; i < parts; i++) await $.state.set({ plugin: 'scope-modes', key: 'writtenPart', id: String(i) }, [] as string[])
    await $.state.set(writtenPartsRef, 0)
    writtenHeld = null
    writeNoteSaid = false
    namingSkewSaid = false
    // What was held overnight, the night seen and the morning put are this session's (#1284, #1285, #1383), so a new session starts with none.
    heldNow = []
    heldLoaded = true
    morningInFlight = null
    nightSeen = null
    morningPut = null
    markSaid = undefined
    morningPickers = undefined
    morningLeftUnanswered = false
    putHere = null
    hereInFlight = null
    await $.state.set(wakeHeldRef, [] as HeldDelivery[])
    await $.state.set(nightSeenRef, null)
    await $.state.set(morningPutRef, null)
    await $.state.set(putHereRef, null)
    await $.state.set(morningUnansweredRef, false)
    await $.state.set(reportUnreadRef, null)
    await morningEnded($)
    judgeReads.clear()
    morningJudge = null
    prSeen.clear()
    await $.state.set(placeRef, 'home')
    await $.state.set(justHomeRef, false)
    await $.state.set(heldRef, [] as ScopeModesHeld[])
    lastOrigin = undefined
    await showModes($)
    await showHeld($)
    return next(e)
  })
}
