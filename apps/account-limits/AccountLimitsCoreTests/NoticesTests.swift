import Foundation
import Testing
@testable import AccountLimitsCore

/// One run of the app as the deciding function sees it: the memory carried from one decision to the
/// next.
struct NoticeRun {
  var memory = NoticeMemory()

  mutating func consider(_ facts: NoticeFacts) -> [Notice] {
    let decided = decideNotices(facts, memory, zone: At.zone)
    memory = decided.memory
    return decided.send
  }

  /// The app starts again: what was in its file is kept and the rest is gone.
  mutating func restart() {
    memory = NoticeMemory(kept: memory.kept)
  }

  /// The reader fails once a minute for this many minutes, with the Mac awake throughout.
  mutating func fail(minutes: Int64, awake: inout Int64) -> [Notice] {
    var told: [Notice] = []
    for _ in 0..<minutes {
      awake += 60_000
      told += consider(NoticeFacts(now: At.now, awakeMs: awake, reader: readerDidNotStart, hidden: []))
    }
    return told
  }
}

let readerDidNotStart = ReaderHealth.failing(since: At.ms("2026-11-30 13:20"), body: ListWords.didNotStart("node was not found"))

@Suite struct NoticesTests {
  static let hour: Int64 = 60 * 60_000
  let design: DesignFixture

  init() throws {
    design = try DesignFixture.load()
  }

  func facts(now: Int64 = At.now, awake: Int64 = 0, reader: ReaderHealth? = nil, accounts: [AccountFact]? = nil, lookups: LookupsFact? = nil) -> NoticeFacts {
    NoticeFacts(now: now, awakeMs: awake, reader: reader, accounts: accounts, lookups: lookups, hidden: [])
  }

  /// One of the four notifications the design's fixture holds, by words of its `when`. The fifth,
  /// the usable alert's, is settled in the design's own text, which UsableAlertTests reads; a fifth
  /// in the fixture fails every test that reads the four.
  func settledNotice(_ words: String) throws -> DesignFixture.SettledNotice {
    #expect(design.scenarios["notices"]?.notices?.count == 4)
    return try design.notice(words)
  }

  // MARK: the four, in the settled words

  // R12, still possible: an expired sign in produces one notification naming the account.
  @Test func anExpiredSignInIsOneNoticeNamingTheAccountInTheSettledWords() throws {
    let settled = try settledNotice("sign in has run out")
    let side = AccountFact(key: "key-Side", name: "Side", lookup: .signInRanOut)
    var run = NoticeRun()
    #expect(run.consider(facts(accounts: [side])) == [Notice(problem: .signIn(account: "key-Side"), title: settled.title, body: settled.body)])
    #expect(run.consider(facts(accounts: [side])) == [])
  }

  @Test func anAccountThatAppearsAfterInstallAndIsNotLiveIsANoticeInTheSettledWords() throws {
    let settled = try settledNotice("is not live")
    let work = AccountFact(key: "key-Work", name: "Work", lookup: .live)
    let client = AccountFact(key: "key-Client", name: "Client", lookup: .notLive)
    var run = NoticeRun()
    #expect(run.consider(facts(accounts: [work])) == [])
    #expect(run.consider(facts(accounts: [work, client])) == [Notice(problem: .notLive(account: "key-Client"), title: settled.title, body: settled.body)])
    #expect(run.consider(facts(accounts: [work, client])) == [])
  }

  @Test func aReaderFailingForOverAnAwakeHourIsANoticeInTheSettledWords() throws {
    let settled = try settledNotice("reader has failed")
    let first = At.ms("2026-11-30 13:20")
    var state = reduce(AppState(), .started(at: At.ms("2026-11-30 13:19")))
    var run = NoticeRun()
    var sent: [Notice] = []
    for minute in Int64(0)...61 {
      let at = first + minute * 60_000
      state = reduce(state, finished(.couldNotStart("node was not found"), at: at))
      let told = run.consider(noticeFacts(state, now: at, awakeMs: minute * 60_000, hidden: []))
      if minute <= 60 { #expect(told == [], "after \(minute) minutes") }
      sent += told
    }
    #expect(sent == [Notice(problem: .reader, title: settled.title, body: settled.body)])
  }

  @Test func lookupsStoppingThemselvesIsANoticeInTheSettledWordsAndAgainOnlyAfterTheyRan() throws {
    let settled = try settledNotice("stopped themselves")
    let stopped = facts(lookups: .stopped(at: At.ms("2026-11-30 14:10")))
    var run = NoticeRun()
    #expect(run.consider(facts(lookups: .running)) == [])
    #expect(run.consider(stopped) == [Notice(problem: .lookupsStopped, title: settled.title, body: settled.body)])
    #expect(run.consider(stopped) == [])
    #expect(run.consider(facts(lookups: .running)) == [])
    #expect(run.consider(stopped).map(\.problem) == [.lookupsStopped])
  }

  @Test func theReaderNoticeSaysWhatTheListsBoxSaysForTheSameFailure() {
    let started = reduce(AppState(), .started(at: At.ms("2026-11-30 13:19")))
    let failures: [AppEvent] = [
      finished(.couldNotStart("node was not found"), at: At.ms("2026-11-30 13:20")),
      finished(.timedOut),
      finished(.exited(code: 1, stdout: "", stderr: "")),
      .boardRead(.unknownVersion(2)),
    ]
    for failure in failures {
      let state = reduce(started, failure)
      guard let box = listModel(state, now: At.now, zone: At.zone, hidden: []).box else {
        Issue.record("no box for \(failure)")
        continue
      }
      var run = NoticeRun()
      var told: [Notice] = []
      for minute in Int64(0)...61 {
        told += run.consider(noticeFacts(state, now: At.now, awakeMs: minute * 60_000, hidden: []))
      }
      #expect(told.map(\.body) == [box.body])
      let time = box.title.dropFirst("Cannot read limits since ".count).dropLast()
      #expect(told.map(\.title) == ["Limits have not updated since \(time)"])
    }
  }

  // MARK: once per problem, awake time only, first launch

  @Test func theSameFailureIsToldOnceAndAgainOnlyAfterItCleared() {
    var run = NoticeRun()
    var awake: Int64 = 0
    #expect(run.fail(minutes: 62, awake: &awake).map(\.problem) == [.reader])
    #expect(run.fail(minutes: 600, awake: &awake) == [])
    run.restart()
    #expect(run.fail(minutes: 600, awake: &awake) == [])
    #expect(run.consider(facts(awake: awake, reader: .working)) == [])
    #expect(run.fail(minutes: 61, awake: &awake) == [])
    #expect(run.fail(minutes: 1, awake: &awake).map(\.problem) == [.reader])
  }

  @Test func aMacAsleepForEightHoursSendsNothingOnWakingAndCountsOnlyTheTimeAwake() {
    let before = At.ms("2026-11-30 22:00")
    var run = NoticeRun()
    var awake: Int64 = 0
    #expect(run.fail(minutes: 31, awake: &awake) == [])
    // Asleep: the wall clock moves eight hours and the awake clock does not move.
    let woke = before + 8 * Self.hour
    #expect(run.consider(facts(now: woke, awake: awake, reader: readerDidNotStart)) == [])
    #expect(run.fail(minutes: 30, awake: &awake) == [])
    #expect(run.fail(minutes: 1, awake: &awake).map(\.problem) == [.reader])
  }

  @Test func aClockThatCountedTheSleepAddsNoMoreThanFiveMinutes() {
    var run = NoticeRun()
    var awake: Int64 = 0
    #expect(run.consider(facts(awake: awake, reader: readerDidNotStart)) == [])
    awake += 8 * Self.hour
    #expect(run.consider(facts(awake: awake, reader: readerDidNotStart)) == [])
    #expect(run.fail(minutes: 55, awake: &awake) == [])
    #expect(run.fail(minutes: 1, awake: &awake).map(\.problem) == [.reader])
  }

  @Test func aFirstLaunchWithNoHistorySendsNothingByItself() {
    let there = [
      AccountFact(key: "key-Work", name: "Work", lookup: .notLive),
      AccountFact(key: "key-Side", name: "Side", lookup: .live),
    ]
    var run = NoticeRun()
    #expect(run.consider(facts()) == [])
    #expect(run.consider(facts(reader: .working, accounts: there, lookups: .running)) == [])
    #expect(run.consider(facts(reader: readerDidNotStart, accounts: there, lookups: .running)) == [])
    run.restart()
    #expect(run.consider(facts(accounts: there)) == [])
    #expect(run.memory.kept.knownAccounts == ["key-Work", "key-Side"])
  }

  @Test func aFactThatIsNotKnownClearsNothing() {
    let side = AccountFact(key: "key-Side", name: "Side", lookup: .signInRanOut)
    var run = NoticeRun()
    var awake: Int64 = 0
    _ = run.fail(minutes: 62, awake: &awake)
    _ = run.consider(facts(awake: awake, accounts: [side], lookups: .stopped(at: At.now)))
    let told = run.memory.kept.sent
    #expect(told == ["reader", "signin:key-Side", "lookups"])
    #expect(run.consider(facts(awake: awake)) == [])
    #expect(run.memory.kept.sent == told)
  }

  @Test func aNoticeThatCouldNotBeShownIsForgottenSoItCanBeDecidedAgain() {
    let work = AccountFact(key: "key-Work", name: "Work", lookup: .live)
    let client = AccountFact(key: "key-Client", name: "Client", lookup: .notLive)
    var run = NoticeRun()
    _ = run.consider(facts(accounts: [work]))
    let first = run.consider(facts(accounts: [work, client], lookups: .stopped(at: At.now)))
    #expect(first.map(\.problem) == [.notLive(account: "key-Client"), .lookupsStopped])
    for notice in first { run.memory = run.memory.forgetting(notice) }
    #expect(run.consider(facts(accounts: [work, client], lookups: .stopped(at: At.now))) == first)
  }

  // R12, over retries, sleep and restarts: the reader's notice goes out exactly when its failures
  // have lasted over an hour of awake time in one run of the app, once until a run works again.
  @Test func overRetriesSleepAndRestartsTheReaderNoticeComesOncePerProblemAfterAnAwakeHour() {
    var notices = 0
    var afterASleep = 0
    var afterARestart = 0
    for seed in UInt64(1)...300 {
      var rng = Seeded(seed)
      var run = NoticeRun()
      var now = At.now
      var awake = Int64.random(in: 0...10_000_000, using: &rng)
      // The test's own count, kept apart from the code's: awake time since this run of the app first
      // saw the failure, and whether the failure has been told and has not cleared.
      var awakeFailing: Int64?
      var told = false
      var slept = false
      var restarted = false
      for step in 0..<250 {
        let roll = Int.random(in: 0..<1000, using: &rng)
        if roll < 60 {
          now += Int64.random(in: 60_000...(12 * Self.hour), using: &rng)
          if awakeFailing != nil { slept = true }
          continue
        }
        if roll < 70 {
          run.restart()
          awakeFailing = nil
          slept = false
          if told { restarted = true }
          #expect(run.consider(facts(now: now, awake: awake)) == [], "seed \(seed) step \(step)")
          continue
        }
        let gap = Int64.random(in: 0...180_000, using: &rng)
        now += gap
        awake += gap
        let works = roll < 85
        if works {
          awakeFailing = nil
          told = false
          slept = false
          restarted = false
        } else {
          awakeFailing = awakeFailing.map { $0 + gap } ?? 0
        }
        let due = !works && !told && (awakeFailing ?? 0) > Self.hour
        let sent = run.consider(facts(now: now, awake: awake, reader: works ? .working : readerDidNotStart))
        // The first timeline that goes wrong is enough to say; the rest would bury it.
        guard sent.map(\.problem) == (due ? [.reader] : []) else {
          Issue.record("seed \(seed) step \(step): sent \(sent.map(\.problem)) where \(due ? "one reader notice" : "nothing") was due, \(awakeFailing ?? 0) ms awake into the failure, already told: \(told)")
          return
        }
        if due {
          told = true
          notices += 1
          if slept { afterASleep += 1 }
        }
        if !works, told, restarted, (awakeFailing ?? 0) > Self.hour { afterARestart += 1 }
      }
    }
    // The timelines did reach what they are about: notices, sleeps inside a failure that was then
    // told, and failures that went on past an hour after a restart without a second notice.
    #expect(notices > 300)
    #expect(afterASleep > 50)
    #expect(afterARestart > 50)
  }

  // R12, over accounts coming, going and changing, and first launch: a sign in that ran out is told
  // once until it is good again, and an account is told as not live only if it appeared after the
  // first accounts were known, once ever.
  @Test func overAccountsComingAndGoingEachProblemIsToldOnceAndNeverForAnAccountThereAtFirstLaunch() {
    let states: [LookupState] = [.notLive, .live, .signInRanOut]
    var signIns = 0
    var notLives = 0
    for seed in UInt64(1)...200 {
      var rng = Seeded(seed)
      var run = NoticeRun()
      var accounts: [String: LookupState] = [:]
      for index in 0..<Int.random(in: 0...3, using: &rng) { accounts["first\(index)"] = states.randomElement(using: &rng) }
      let atFirstLaunch = Set(accounts.keys)
      var seen: Set<String> = []
      var ranOutAndTold: Set<String> = []
      var toldNotLive: Set<String> = []
      var gone: [String] = []
      for step in 0..<120 {
        if step > 0 {
          let key = accounts.keys.sorted().randomElement(using: &rng)
          switch Int.random(in: 0..<10, using: &rng) {
          case 0, 1: accounts["later\(step)"] = states.randomElement(using: &rng)
          case 2:
            if let key {
              accounts[key] = nil
              gone.append(key)
            }
          case 3:
            if let back = gone.randomElement(using: &rng) { accounts[back] = states.randomElement(using: &rng) }
          case 4: run.restart()
          default:
            if let key { accounts[key] = states.randomElement(using: &rng) }
          }
        }
        var due: Set<NoticeProblem> = []
        for (key, state) in accounts {
          if state == .signInRanOut, !ranOutAndTold.contains(key) { due.insert(.signIn(account: key)) }
          if state == .notLive, step > 0, !seen.contains(key) { due.insert(.notLive(account: key)) }
        }
        ranOutAndTold = Set(accounts.filter { $0.value == .signInRanOut }.keys)
        seen.formUnion(accounts.keys)
        let sent = run.consider(facts(accounts: accounts.keys.sorted().map { AccountFact(key: $0, name: $0, lookup: accounts[$0] ?? .live) }))
        guard Set(sent.map(\.problem)) == due, sent.count == due.count else {
          Issue.record("seed \(seed) step \(step): sent \(sent.map(\.problem)) where \(due) was due")
          return
        }
        for notice in sent {
          switch notice.problem {
          case .notLive(let key):
            notLives += 1
            #expect(!atFirstLaunch.contains(key), "seed \(seed) step \(step)")
            #expect(toldNotLive.insert(key).inserted, "seed \(seed) step \(step)")
          case .signIn: signIns += 1
          case .reader, .lookupsStopped, .usable: Issue.record("seed \(seed) step \(step): \(notice.problem) was sent with no such fact")
          }
        }
      }
    }
    #expect(signIns > 200)
    #expect(notLives > 200)
  }

  // MARK: what the app can send today

  // The board is a fact the app has, so the usable notice may be sent; the accounts and lookups
  // facts wait on #3983, so no notice needing them may be.
  @Test func withWhatTheAppKnowsTodayOnlyTheReaderAndUsableNoticesCanBeSent() throws {
    let board = try Fixtures.board("fresh-figures.json")
    let events: [AppEvent] = [
      .started(at: At.now), .boardRead(.board(board)), .boardRead(.board(boardFile([]))), .boardRead(.missing),
      .boardRead(.unknownVersion(2)), .boardRead(.unreadable("not JSON")), .codeChecked(.behind), .codeChecked(.current),
      finished(.couldNotStart("node was not found")), finished(.timedOut),
      finished(.exited(code: 0, stdout: "", stderr: "")), finished(.exited(code: 1, stdout: "", stderr: "")),
      finished(.exited(code: 2, stdout: "", stderr: "board helper: no")), finished(.exited(code: 3, stdout: "", stderr: "")),
    ]
    var readerNotices = 0
    for seed in UInt64(1)...100 {
      var rng = Seeded(seed)
      var state = AppState()
      // A record that already knows accounts must not let out a notice that needs an accounts or a lookups fact.
      var run = NoticeRun(memory: NoticeMemory(kept: NoticeRecord(sent: [], knownAccounts: ["key-Work"])))
      var awake: Int64 = 0
      // Failures come in runs, as a broken reader's do.
      var failing = false
      for step in 0..<400 {
        if Int.random(in: 0..<100, using: &rng) < 2 { failing.toggle() }
        let event = failing ? finished(.timedOut) : events.randomElement(using: &rng) ?? .started(at: At.now)
        state = reduce(state, event)
        awake += 60_000
        let facts = noticeFacts(state, now: At.now + awake, awakeMs: awake, hidden: [])
        let sent = run.consider(facts)
        guard facts.accounts == nil, facts.lookups == nil, sent.allSatisfy({ $0.problem == .reader || $0.problem == .usable }) else {
          Issue.record("seed \(seed) step \(step): the facts held \(String(describing: facts.accounts)) and \(String(describing: facts.lookups)), and \(sent.map(\.problem)) was sent")
          return
        }
        readerNotices += sent.filter { $0.problem == .reader }.count
      }
    }
    #expect(readerNotices > 50)
  }

  // R12: never because the other Mac is asleep or no account was used. Both leave an old board
  // behind a reader whose runs still work.
  @Test func anOldBoardBehindAWorkingReaderIsNeverANotice() {
    let built = At.now - 72 * Self.hour
    let idle = row("Work", stale: true, cells: [cell("five", 40), cell("week", 17), cell("fable", nil)])
    let boards: [BoardFile?] = [
      boardFile([idle], builtAt: built, later: [Board(at: built + 30 * 60_000, notUpdating: true, rows: [idle])]),
      boardFile([], builtAt: built),
      nil,
    ]
    for board in boards {
      var state = reduce(AppState(), .started(at: At.now))
      var run = NoticeRun()
      for minute in Int64(0)..<600 {
        state = reduce(state, finished(.exited(code: minute % 2 == 0 ? 0 : 3, stdout: "", stderr: ""), at: At.now + minute * 60_000))
        let read: BoardRead = board.map { .board($0) } ?? .missing
        state = reduce(state, .boardRead(read))
        let facts = noticeFacts(state, now: At.now + minute * 60_000, awakeMs: minute * 60_000, hidden: [])
        let sent = run.consider(facts)
        guard facts.reader == .working, sent == [] else {
          Issue.record("minute \(minute): the reader read as \(String(describing: facts.reader)) and \(sent.map(\.problem)) was sent")
          return
        }
      }
    }
  }

  @Test func beforeAnyRunHasFinishedTheReaderIsNotKnown() {
    let state = reduce(AppState(), .started(at: At.now))
    #expect(noticeFacts(state, now: At.now, awakeMs: 0, hidden: []).reader == nil)
    #expect(noticeFacts(reduce(state, .codeChecked(.behind)), now: At.now, awakeMs: 0, hidden: []).reader == nil)
    let ran = reduce(state, finished(.exited(code: 0, stdout: "", stderr: "")))
    #expect(noticeFacts(ran, now: At.now, awakeMs: 0, hidden: []).reader == .working)
  }

  // MARK: the kept record

  let path = "/app/notices.json"

  @Test func aKeptRecordIsReadBackAsItWasWrittenAndNoFileIsAnEmptyRecord() throws {
    let record = NoticeRecord(sent: ["reader", "signin:key-Side"], knownAccounts: ["key-Work"])
    let files = FakeFiles()
    #expect(NoticeRecord.load(files: files, path: path) == .record(NoticeRecord()))
    files.contents[path] = try JSONEncoder().encode(record)
    #expect(NoticeRecord.load(files: files, path: path) == .record(record))
  }

  @Test func aRecordFromAnotherVersionOrThatCannotBeReadIsNotUsed() {
    let files = FakeFiles()
    files.contents[path] = Data(#"{"v":2,"sent":["reader"]}"#.utf8)
    #expect(NoticeRecord.load(files: files, path: path) == .anotherVersion(2))
    files.contents[path] = Data("not JSON".utf8)
    guard case .unreadable = NoticeRecord.load(files: files, path: path) else {
      Issue.record("a file that is not a record was used")
      return
    }
    files.readError[path] = "permission denied"
    #expect(NoticeRecord.load(files: files, path: path) == .unreadable("permission denied"))
  }

  @Test func theRecordIsKeptInTheAppsOwnFolder() {
    let paths = AppPaths(home: "/home", bundleID: "local.test")
    #expect(paths.notices == "/home/Library/Application Support/local.test/notices.json")
  }

  // MARK: the awake clock

  @Test func theAwakeClockMovesForwardAndNeverPassesTheClockThatCountsSleep() {
    let clock = SystemAwakeClock()
    let first = clock.awakeMs()
    let countingSleep = Int64(clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW) / 1_000_000)
    let second = clock.awakeMs()
    #expect(first > 0)
    #expect(second >= first)
    #expect(first <= countingSleep)
  }
}
