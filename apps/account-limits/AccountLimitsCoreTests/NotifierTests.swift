import Foundation
import Testing
@testable import AccountLimitsCore

@Suite struct NotifierTests {
  let files = FakeFiles()
  let sender = FakeSender()
  let said = Said()
  let path = "/app/notices.json"

  /// The app starting: a notifier over the same file, sender and log as the last one.
  func notifier() -> Notifier {
    Notifier(sender: sender, files: files, path: path, zone: At.zone, log: said.add)
  }

  func failing(awake: Int64) -> NoticeFacts {
    NoticeFacts(now: At.now, awakeMs: awake, reader: readerDidNotStart, hidden: [])
  }

  /// The reader fails once a minute for this many minutes, with the Mac awake throughout.
  func fail(_ notifier: Notifier, minutes: Int64, awake: inout Int64) async {
    for _ in 0..<minutes {
      awake += 60_000
      await notifier.consider(failing(awake: awake))
    }
  }

  func kept() throws -> NoticeRecord? {
    try files.read(path).map { try JSONDecoder().decode(NoticeRecord.self, from: $0) }
  }

  /// Waits until `holds` is true, giving up after about five seconds, and says whether it came true.
  func waitUntil(_ holds: @escaping @Sendable () async -> Bool) async throws -> Bool {
    for _ in 0..<2_500 {
      if await holds() { return true }
      try await Task.sleep(for: .milliseconds(2))
    }
    return await holds()
  }

  /// The app starting: the notifier runs, and this waits until the question it asks at its start has
  /// been answered, or for about five seconds when nothing is asked.
  func started(_ notifier: Notifier) async throws -> Task<Void, Never> {
    let running = Task { () -> Void in await notifier.run() }
    let fake = sender
    _ = try await waitUntil { @Sendable () async -> Bool in await fake.asked > 0 }
    await notifier.askingAtStart?.value
    return running
  }

  // R78, R79: the question is asked once at the start with nothing due, and the start sends nothing.
  @Test(.timeLimit(.minutes(1)))
  func startingAsksWhetherItMayNotifyOnceAndSendsNothing() async throws {
    let notifier = notifier()
    let running = try await started(notifier)
    defer { running.cancel() }
    #expect(await sender.asked == 1)
    #expect(await sender.shown == [])
    #expect(await sender.withdrawn == [])
    #expect(try kept() == nil)
    #expect(said.lines == [])
  }

  // R78's still possible: a notice due after an allowed start is shown, after the check before
  // showing it, which is still made because the answer can change while the app runs.
  @Test(.timeLimit(.minutes(1)))
  func aNoticeDueAfterAnAllowedStartIsStillShown() async throws {
    let notifier = notifier()
    let running = try await started(notifier)
    defer { running.cancel() }
    var awake: Int64 = 0
    await fail(notifier, minutes: 62, awake: &awake)
    #expect(await sender.shown.map(\.problem) == [.reader])
    #expect(await sender.asked == 2)
    #expect(try kept()?.sent == ["reader"])
    #expect(said.lines == [])
  }

  // R79: a start refused is said once, in the words a refusal always had, and asks nothing more that
  // run; the notifier goes on deciding, so the menu bar item's alert still comes and goes.
  @Test(.timeLimit(.minutes(1)))
  func aStartThatIsRefusedIsSaidOnceAndTheNotifierStillDecides() async throws {
    await sender.answer(allows: false)
    let alerts = AlertsSaid()
    let notifier = Notifier(sender: sender, files: files, path: path, zone: At.zone, log: said.add, onAlert: alerts.add)
    let running = try await started(notifier)
    defer { running.cancel() }
    #expect(said.lines == ["notifications are not allowed for this app, so none is sent until it starts again; the list still says the problem"])
    var awake: Int64 = 0
    await fail(notifier, minutes: 62, awake: &awake)
    await notifier.consider(UsableAlertTests.facts(UsableAlertTests.full))
    #expect(alerts.all.last == "Side can be used")
    await notifier.consider(UsableAlertTests.facts(UsableAlertTests.room))
    #expect(alerts.all.last == .some(nil))
    #expect(await sender.asked == 1)
    #expect(await sender.shown == [])
    #expect(try kept()?.sent == [])
    #expect(said.lines.count == 1)
  }

  // R79: a start where the question cannot be asked is said once, in the words already used for it,
  // and the notifier goes on deciding without sending.
  @Test(.timeLimit(.minutes(1)))
  func aStartWhereAskingFailsIsSaidOnceAndTheNotifierStillDecides() async throws {
    await sender.failToAsk("the center is not there")
    let alerts = AlertsSaid()
    let notifier = Notifier(sender: sender, files: files, path: path, zone: At.zone, log: said.add, onAlert: alerts.add)
    let running = try await started(notifier)
    defer { running.cancel() }
    #expect(said.lines == ["could not ask whether notifications are allowed (the center is not there), so none is sent until the app starts again"])
    var awake: Int64 = 0
    await fail(notifier, minutes: 62, awake: &awake)
    await notifier.consider(UsableAlertTests.facts(UsableAlertTests.full))
    #expect(alerts.all.last == "Side can be used")
    #expect(await sender.asked == 1)
    #expect(await sender.shown == [])
    #expect(try kept()?.sent == [])
    #expect(said.lines.count == 1)
  }

  // R79: while the person has not yet answered the question asked at the start, what is offered is
  // still decided, so the menu bar item's alert is not held up; a notice due meanwhile waits for the
  // answer and is shown once.
  @Test(.timeLimit(.minutes(1)))
  func whileTheStartQuestionIsUnansweredTheAlertIsStillDecidedAndItsNoticeWaitsForTheAnswer() async throws {
    let gate = Gate()
    await sender.hold(gate)
    let alerts = AlertsSaid()
    let notifier = Notifier(sender: sender, files: files, path: path, zone: At.zone, log: said.add, onAlert: alerts.add)
    let running = Task { () -> Void in await notifier.run() }
    defer { running.cancel() }
    #expect(try await waitUntil { @Sendable () async -> Bool in await gate.arrivals() == 1 })
    notifier.offer(UsableAlertTests.facts(UsableAlertTests.full))
    #expect(try await waitUntil { @Sendable () async -> Bool in alerts.all == ["Side can be used"] })
    #expect(await sender.shown == [])
    #expect(await sender.asked == 1)
    await gate.release()
    let fake = sender
    #expect(try await waitUntil { @Sendable () async -> Bool in await fake.shown.count == 1 })
    #expect(await sender.shown.map(\.problem) == [.usable])
    #expect(said.lines == [])
  }

  @Test func consideringAsksShowsAndWritesNothingUntilANoticeIsDue() async throws {
    let notifier = notifier()
    var awake: Int64 = 0
    await notifier.consider(NoticeFacts(now: At.now, awakeMs: 0, hidden: []))
    await notifier.consider(NoticeFacts(now: At.now, awakeMs: 0, reader: .working, hidden: []))
    await fail(notifier, minutes: 61, awake: &awake)
    #expect(await sender.asked == 0)
    #expect(await sender.shown == [])
    #expect(try kept() == nil)
    await fail(notifier, minutes: 1, awake: &awake)
    #expect(await sender.asked == 1)
  }

  @Test func theFirstNoticeDueIsAskedForShownOnceAndKeptInTheRecord() async throws {
    let notifier = notifier()
    var awake: Int64 = 0
    await fail(notifier, minutes: 62, awake: &awake)
    #expect(await sender.asked == 1)
    #expect(await sender.shown.map(\.problem) == [.reader])
    #expect(try kept()?.sent == ["reader"])
    await fail(notifier, minutes: 120, awake: &awake)
    #expect(await sender.asked == 1)
    #expect(await sender.shown.count == 1)
    #expect(said.lines == [])
  }

  @Test func aRefusalIsFinalForThatRunAndNothingIsRecordedAsSent() async throws {
    await sender.answer(allows: false)
    let notifier = notifier()
    var awake: Int64 = 0
    await fail(notifier, minutes: 62, awake: &awake)
    #expect(await sender.asked == 1)
    #expect(await sender.shown == [])
    #expect(try kept()?.sent == [])
    #expect(said.lines.count == 1)

    // No second question in this run, for this problem or for another, whatever the answer would be.
    await sender.answer(allows: true)
    await fail(notifier, minutes: 30, awake: &awake)
    await notifier.consider(NoticeFacts(now: At.now, awakeMs: awake, lookups: .stopped(at: At.now), hidden: []))
    #expect(await sender.asked == 1)
    #expect(await sender.shown == [])
    #expect(try kept()?.sent == [])
    #expect(said.lines.count == 1)

    // The next run of the app asks again, and the failure that is still there is shown.
    let next = self.notifier()
    await fail(next, minutes: 62, awake: &awake)
    #expect(await sender.asked == 2)
    #expect(await sender.shown.map(\.problem) == [.reader])
  }

  @Test func afterARestartAFailureAlreadyToldIsNotShownAgainUntilItHasCleared() async throws {
    var awake: Int64 = 0
    let first = notifier()
    await fail(first, minutes: 62, awake: &awake)
    #expect(await sender.shown.count == 1)

    let second = notifier()
    await fail(second, minutes: 120, awake: &awake)
    #expect(await sender.shown.count == 1)

    await second.consider(NoticeFacts(now: At.now, awakeMs: awake, reader: .working, hidden: []))
    #expect(try kept()?.sent == [])
    await fail(second, minutes: 62, awake: &awake)
    #expect(await sender.shown.map(\.problem) == [.reader, .reader])
  }

  // R10: error output that is not the helper's own line could carry a sign in, so it reaches neither
  // the notification nor the record.
  @Test func theNoticeAndItsRecordCarryOnlyTheHelpersOwnWords() async throws {
    let stderr = "refresh credential: not-a-real-credential-0000\nboard helper: node cannot run TypeScript\n"
    let notifier = notifier()
    var state = reduce(AppState(), .started(at: At.now))
    for minute in Int64(0)...61 {
      state = reduce(state, finished(.exited(code: 4, stdout: "", stderr: stderr), at: At.now + minute * 60_000))
      await notifier.consider(noticeFacts(state, now: At.now + minute * 60_000, awakeMs: minute * 60_000, hidden: []))
    }
    let shown = await sender.shown
    #expect(shown.map(\.body) == ["The reader did not start: node cannot run TypeScript. Ask a Claude Code session to run the account limits install again."])
    #expect(shown.allSatisfy { !$0.title.contains("not-a-real-credential") && !$0.body.contains("not-a-real-credential") })
    let file = String(decoding: try #require(try files.read(path)), as: UTF8.self)
    #expect(!file.contains("not-a-real-credential"))
    #expect(said.lines == [])
  }

  @Test func aNoticeThatCannotBeShownIsSaidOnceAndNotTriedAgainThatRun() async throws {
    await sender.failToShow("the system said no")
    let notifier = notifier()
    var awake: Int64 = 0
    await fail(notifier, minutes: 62, awake: &awake)
    #expect(await sender.shown == [])
    #expect(try kept()?.sent == [])
    #expect(said.lines.count == 1)
    #expect(said.lines.first?.contains("the system said no") == true)

    await sender.failToShow(nil)
    await fail(notifier, minutes: 30, awake: &awake)
    #expect(await sender.asked == 1)
    #expect(await sender.shown == [])
    #expect(said.lines.count == 1)
  }

  @Test func aRecordFromAnotherVersionIsSaidAndLeftAsItIs() async {
    let newer = Data(#"{"v":2,"sent":["reader"],"later":true}"#.utf8)
    files.contents[path] = newer
    let notifier = notifier()
    #expect(said.lines.count == 1)
    #expect(said.lines.first?.contains("version 2") == true)
    var awake: Int64 = 0
    await fail(notifier, minutes: 62, awake: &awake)
    await fail(notifier, minutes: 62, awake: &awake)
    #expect(await sender.shown.count == 1)
    #expect(files.contents[path] == newer)
  }

  @Test func aRecordThatCannotBeWrittenIsSaidOnceAndTheNoticeIsStillShownOnceThatRun() async {
    files.writeError[path] = "the disk is full"
    let notifier = notifier()
    var awake: Int64 = 0
    await fail(notifier, minutes: 62, awake: &awake)
    await fail(notifier, minutes: 62, awake: &awake)
    #expect(await sender.shown.count == 1)
    #expect(said.lines.count == 1)
    #expect(said.lines.first?.contains("the disk is full") == true)
  }

  @Test(.timeLimit(.minutes(1)))
  func aSecondDecisionWhileThePersonIsBeingAskedShowsNothingTwice() async throws {
    let gate = Gate()
    await sender.hold(gate)
    let notifier = notifier()
    var awake: Int64 = 0
    await fail(notifier, minutes: 61, awake: &awake)
    async let first: Void = notifier.consider(failing(awake: awake + 60_000))
    while await gate.arrivals() == 0 { try await Task.sleep(for: .milliseconds(1)) }
    await notifier.consider(failing(awake: awake + 120_000))
    await gate.release()
    await first
    #expect(await sender.asked == 1)
    #expect(await sender.shown.count == 1)
  }

  @Test(.timeLimit(.minutes(1)))
  func factsOfferedAreConsideredInTheOrderTheyCame() async throws {
    let notifier = notifier()
    let running = Task { await notifier.run() }
    defer { running.cancel() }
    // An hour of failures, one run that works, and another hour of failures: two notices in this
    // order, and one or none in any other.
    for minute in Int64(1)...62 { notifier.offer(failing(awake: minute * 60_000)) }
    notifier.offer(NoticeFacts(now: At.now, awakeMs: 63 * 60_000, reader: .working, hidden: []))
    for minute in Int64(64)...125 { notifier.offer(failing(awake: minute * 60_000)) }
    while await sender.shown.count < 2 { try await Task.sleep(for: .milliseconds(2)) }
    #expect(await sender.shown.map(\.problem) == [.reader, .reader])
    #expect(try kept()?.sent == ["reader"])
  }
}
