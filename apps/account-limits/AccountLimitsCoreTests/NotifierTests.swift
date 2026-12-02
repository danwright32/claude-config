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

  @Test func nothingIsAskedShownOrWrittenUntilANoticeIsDue() async throws {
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
