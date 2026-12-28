import Foundation
import Testing
@testable import AccountLimitsCore

@Suite struct ListModelTests {
  let work = row("Work", inUse: true, atLimit: true, cells: [cell("five", 100, resetsAt: At.ms("2026-11-30 16:10")), cell("week", 17), cell("fable", nil)])
  let side = row("Side", useFirst: true, cells: [cell("five", 12), cell("week", 35, resetsAt: At.ms("2026-11-30 20:40")), cell("fable", nil)])

  func model(_ state: AppState, now: Int64 = At.now) -> ListModel {
    listModel(state, now: now, zone: At.zone, hidden: [])
  }

  func showing(_ rows: [BoardRow], builtAt: Int64 = At.now, later: [Board] = []) -> AppState {
    reduce(AppState(), .boardRead(.board(boardFile(rows, builtAt: builtAt, later: later))))
  }

  // MARK: starting up

  @Test func startingUpIsPlaceholderRowsAndALineThatCountsTheSeconds() {
    let m = model(reduce(AppState(), .started(at: At.now - 8_400)))
    #expect(m.heading == "Claude limits, % used")
    #expect(m.columns == ["5 hr", "Week", "Fable"])
    #expect(m.body == .skeleton(rows: 3, foot: "reading your accounts, 8 s"))
    #expect(m.box == nil)
    #expect(m.footNote == nil)
    #expect(m.menuBar == [0, 0, 0])
  }

  @Test func theSecondsGoOnCounting() {
    let state = reduce(AppState(), .started(at: At.now))
    #expect(model(state, now: At.now).body == .skeleton(rows: 3, foot: "reading your accounts, 0 s"))
    #expect(model(state, now: At.now + 31_000).body == .skeleton(rows: 3, foot: "reading your accounts, 31 s"))
  }

  @Test func aStallWhileStartingUpBecomesTheBoxAndStopsCounting() {
    var state = reduce(AppState(), .started(at: At.ms("2026-11-30 13:19")))
    state = reduce(state, finished(.couldNotStart("node was not found"), at: At.ms("2026-11-30 13:20")))
    let m = model(state)
    #expect(m.body == .nothing)
    #expect(m.box == ProblemBox(
      title: "Cannot read limits since 1:20 PM.",
      body: "The reader did not start: node was not found. Ask a Claude Code session to run the account limits install again."))
  }

  @Test func aReaderThatTimedOutBeforeAnyBoardIsABoxSinceTheAppStarted() {
    var state = reduce(AppState(), .started(at: At.ms("2026-11-30 13:19")))
    state = reduce(state, finished(.timedOut))
    #expect(model(state).box == ProblemBox(
      title: "Cannot read limits since 1:19 PM.",
      body: "The reader ran out of time and was stopped. Ask a Claude Code session to check the account limits app."))
    #expect(model(state).body == .nothing)
  }

  @Test func aBoardThatCannotBeUsedBeforeAnyBoardIsABox() {
    var state = reduce(AppState(), .started(at: At.ms("2026-11-30 13:19")))
    state = reduce(state, .boardRead(.unknownVersion(2)))
    #expect(model(state).box?.body == "The reader's figures could not be used: board.json is in version 2, which this app does not read. Ask a Claude Code session to check the account limits app.")
  }

  // MARK: no accounts

  @Test func noAccountsYetIsSaidInWordsUnderABareHeading() {
    let m = model(showing([]))
    #expect(m.heading == "Claude limits")
    #expect(m.columns == [])
    #expect(m.body == .empty(title: "No accounts yet", text: "An account shows up here once Claude Code has been used with it on either Mac."))
    #expect(m.box == nil)
  }

  // MARK: rows

  @Test func everyAccountIsARowInTheBoardsOrderWithItsWordsAndGauges() {
    let m = model(showing([work, side]))
    #expect(m.heading == "Claude limits, % used")
    #expect(m.body == .rows([
      RowModel(id: "key-Work", name: "Work", inUse: true, stale: false, words: .current, gauges: [.figure(text: "100", fraction: 1, level: .full), .figure(text: "17", fraction: 0.17, level: .ok), .noFigure]),
      RowModel(id: "key-Side", name: "Side", inUse: false, stale: false, words: .useBy("8:40 PM"), gauges: [.figure(text: "12", fraction: 0.12, level: .ok), .figure(text: "35", fraction: 0.35, level: .ok), .noFigure]),
    ]))
    #expect(m.menuBar == [1, 0.17, 0])
    #expect(m.box == nil)
    #expect(m.footNote == nil)
  }

  @Test func aStaleAccountsRowIsMarkedSoItsNameIsGreyed() {
    let since = At.ms("2026-11-20 08:30")
    let m = model(showing([row("Archive", stale: true, notReadSince: since, cells: [cell("five", 0, readAt: since)])]))
    guard case .rows(let rows) = m.body else { Issue.record("no rows"); return }
    #expect(rows.map(\.stale) == [true])
    #expect(rows.map(\.words) == [.lastSeen("Nov 20")])
  }

  @Test func aStaleAccountsRowIsLastSeenOverDashedBoxesAndIsSpokenWithNoFigure() {
    let since = At.ms("2026-11-20 08:30")
    let archive = row("Archive", stale: true, notReadSince: since, cells: [cell("five", 0, readAt: since), cell("week", 40, readAt: since), cell("fable", 12, readAt: since)])
    let m = model(showing([archive]))
    #expect(m.body == .rows([
      RowModel(id: "key-Archive", name: "Archive", inUse: false, stale: true, words: .lastSeen("Nov 20"), gauges: [.noFigure, .noFigure, .noFigure]),
    ]))
    guard case .rows(let rows) = m.body else { Issue.record("no rows"); return }
    // "Yet" would promise a figure for an account nothing is reading.
    #expect(rows.first?.spoken == "Archive, last seen Nov 20, 5 hour no figure, week no figure, Fable no figure")
  }

  @Test func theBoardDrawnIsTheEntryWhoseTimeHasCome() {
    let reset = At.ms("2026-11-30 16:10")
    let after = Board(at: reset, notUpdating: false, rows: [row("Work", inUse: true, cells: [cell("five", 0), cell("week", 17)])])
    let state = showing([work], builtAt: At.now, later: [after])
    #expect(model(state, now: reset - 1).menuBar == [1, 0.17, 0])
    #expect(model(state, now: reset).menuBar == [0, 0.17, 0])
    #expect(model(state, now: At.now - 60_000).menuBar == [1, 0.17, 0])
  }

  @Test func aRowIsSpokenWithItsWordsAndEachLimit() {
    let m = model(showing([work]))
    guard case .rows(let rows) = m.body else { Issue.record("no rows"); return }
    #expect(rows.first?.spoken == "Work, current, 5 hour 100 percent used, week 17 percent used, Fable no figure yet")
  }

  // MARK: the box

  @Test func aReaderThatCannotStartIsABoxAndEveryRowKeepsItsFigures() {
    var state = showing([work, side])
    state = reduce(state, finished(.couldNotStart("node was not found."), at: At.ms("2026-11-30 13:20")))
    state = reduce(state, finished(.couldNotStart("node was not found."), at: At.ms("2026-11-30 13:21")))
    let m = model(state)
    #expect(m.box == ProblemBox(
      title: "Cannot read limits since 1:20 PM.",
      body: "The reader did not start: node was not found. Ask a Claude Code session to run the account limits install again."))
    guard case .rows(let rows) = m.body else { Issue.record("the rows were dropped"); return }
    #expect(rows.map(\.name) == ["Work", "Side"])
    #expect(rows.first?.gauges.first == .figure(text: "100", fraction: 1, level: .full))
  }

  @Test func theBoxGoesOnceARunWritesTheBoardAgain() {
    var state = showing([work])
    state = reduce(state, finished(.couldNotStart("x")))
    state = reduce(state, finished(.exited(code: 0, stdout: "", stderr: "")))
    #expect(model(state).box == nil)
  }

  @Test func oneFailedRunWhileTheBoardIsCurrentDrawsNoBox() {
    var state = showing([work])
    state = reduce(state, finished(.timedOut))
    #expect(model(state).box == nil)
    state = reduce(state, finished(.exited(code: 1, stdout: "", stderr: "board helper: the run failed")))
    #expect(model(state).box == nil)
  }

  @Test func aBoardGoneOldBehindAFailingReaderIsABoxSinceItWasBuilt() {
    let built = At.ms("2026-11-30 13:20")
    let old = Board(at: built + 30 * 60_000, notUpdating: true, rows: [work])
    var state = showing([work], builtAt: built, later: [old])
    state = reduce(state, finished(.exited(code: 1, stdout: "", stderr: "")))
    #expect(model(state).box == ProblemBox(
      title: "Cannot read limits since 1:20 PM.",
      body: "The reader stopped with exit code 1. Ask a Claude Code session to check the account limits app."))
    #expect(model(state, now: built + 60_000).box == nil)
  }

  @Test func aBoardGoneOldWithNoFailureRecordedDrawsNoBox() {
    let built = At.ms("2026-11-30 13:20")
    let old = Board(at: built + 30 * 60_000, notUpdating: true, rows: [work])
    var state = showing([work], builtAt: built, later: [old])
    #expect(model(state).box == nil)
    state = reduce(state, finished(.exited(code: 3, stdout: "", stderr: "")))
    #expect(model(state).box == nil)
  }

  // MARK: behind

  @Test func theAppBehindItsCodeIsAQuietLineAtTheFoot() {
    let state = reduce(showing([work]), .codeChecked(.behind))
    #expect(model(state).footNote == "This app is older than its code. Ask a Claude Code session to rebuild it.")
    #expect(model(state).box == nil)
  }

  @Test func currentOrUnknownCodeSaysNothing() {
    #expect(model(reduce(showing([work]), .codeChecked(.current))).footNote == nil)
    #expect(model(reduce(showing([work]), .codeChecked(.unknown("this build carries no commit")))).footNote == nil)
    #expect(model(showing([work])).footNote == nil)
  }

  @Test func theBoxAndTheFootLineAreIndependent() {
    var state = reduce(showing([work]), .codeChecked(.behind))
    state = reduce(state, finished(.couldNotStart("x")))
    #expect(model(state).box != nil)
    #expect(model(state).footNote != nil)
  }
}
