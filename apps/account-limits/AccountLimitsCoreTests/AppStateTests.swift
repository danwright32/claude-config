import Foundation
import Testing
@testable import AccountLimitsCore

@Suite struct AppStateTests {
  let fresh: BoardFile
  let empty: BoardFile

  init() throws {
    fresh = try Fixtures.board("fresh-figures.json")
    empty = try Fixtures.board("no-accounts-yet.json")
  }

  func run(_ outcome: RunOutcome) -> AppEvent {
    .readerFinished(RunRecord(startedAt: 1, finishedAt: 2, outcome: outcome))
  }

  @Test func itStartsLoadingWithNothingToSay() {
    let s = AppState()
    #expect(s.content == .loading)
    #expect(s.couldNotStart == nil)
    #expect(s.code == nil)
    #expect(s.boardProblem == nil)
  }

  @Test func aBoardWithRowsIsShown() {
    let s = reduce(AppState(), .boardRead(.board(fresh)))
    #expect(s.content == .board(fresh))
  }

  @Test func aBoardWithNoRowsIsNoAccounts() {
    let s = reduce(AppState(), .boardRead(.board(empty)))
    #expect(s.content == .noAccounts)
  }

  @Test func noBoardFileYetStaysLoading() {
    let s = reduce(AppState(), .boardRead(.missing))
    #expect(s.content == .loading)
    #expect(s.boardProblem == nil)
  }

  // R2: a board the app cannot use never takes away the one it is showing.
  @Test func aBoardInAnUnknownVersionKeepsTheLastBoardAndRecordsWhy() {
    var s = reduce(AppState(), .boardRead(.board(fresh)))
    s = reduce(s, .boardRead(.unknownVersion(2)))
    #expect(s.content == .board(fresh))
    #expect(s.boardProblem == "board.json is in version 2, which this app does not read")
  }

  @Test func anUnreadableBoardKeepsTheLastBoardAndRecordsWhy() {
    var s = reduce(AppState(), .boardRead(.board(fresh)))
    s = reduce(s, .boardRead(.unreadable("not JSON")))
    #expect(s.content == .board(fresh))
    #expect(s.boardProblem == "board.json could not be read: not JSON")
  }

  @Test func aBoardFileThatDisappearsKeepsTheLastBoardAndRecordsWhy() {
    var s = reduce(AppState(), .boardRead(.board(fresh)))
    s = reduce(s, .boardRead(.missing))
    #expect(s.content == .board(fresh))
    #expect(s.boardProblem == "board.json is missing")
  }

  @Test func aGoodBoardAfterABadOneClearsTheProblem() {
    var s = reduce(AppState(), .boardRead(.unreadable("x")))
    #expect(s.content == .loading)
    s = reduce(s, .boardRead(.board(fresh)))
    #expect(s.boardProblem == nil)
    #expect(s.content == .board(fresh))
  }

  @Test func aReaderThatCouldNotStartSaysSoWithItsReason() {
    let s = reduce(AppState(), run(.couldNotStart("node is not at /opt/node, where the install recorded it")))
    #expect(s.couldNotStart == "node is not at /opt/node, where the install recorded it")
    #expect(s.lastRun?.outcome == .couldNotStart("node is not at /opt/node, where the install recorded it"))
  }

  @Test(arguments: [Int32(2), 4, 5])
  func aReaderThatRefusedToRunCouldNotStart(code: Int32) {
    let s = reduce(AppState(), run(.exited(code: code, stdout: "", stderr: "board helper: node v20.1.0 cannot run TypeScript\n")))
    #expect(s.couldNotStart == "node v20.1.0 cannot run TypeScript")
  }

  @Test func aRefusalWithNoMessageStillSaysWhichExit() {
    let s = reduce(AppState(), run(.exited(code: 4, stdout: "", stderr: "")))
    #expect(s.couldNotStart == "it refused to run, with exit code 4 and no message")
  }

  @Test(arguments: [Int32(0), 3])
  func aRunThatWroteTheBoardClearsCouldNotStart(code: Int32) {
    var s = reduce(AppState(), run(.couldNotStart("x")))
    s = reduce(s, run(.exited(code: code, stdout: "", stderr: "")))
    #expect(s.couldNotStart == nil)
  }

  @Test func aRunThatStartedAndFailedIsRecordedButIsNotCouldNotStart() {
    var s = reduce(AppState(), run(.exited(code: 1, stdout: "", stderr: "board helper: the run failed")))
    #expect(s.couldNotStart == nil)
    #expect(s.lastRun?.outcome == .exited(code: 1, stdout: "", stderr: "board helper: the run failed"))
    s = reduce(s, run(.timedOut))
    #expect(s.couldNotStart == nil)
    #expect(s.lastRun?.outcome == .timedOut)
  }

  @Test func theLastCodeCheckIsKept() {
    var s = reduce(AppState(), .codeChecked(.behind))
    #expect(s.code == .behind)
    s = reduce(s, .codeChecked(.current))
    #expect(s.code == .current)
    s = reduce(s, .codeChecked(.unknown("this build carries no commit")))
    #expect(s.code == .unknown("this build carries no commit"))
  }

  @Test func theRunsThatCouldNotStartAreDatedFromTheFirstOfThem() {
    var s = reduce(AppState(), .readerFinished(RunRecord(startedAt: 100, finishedAt: 101, outcome: .couldNotStart("x"))))
    s = reduce(s, .readerFinished(RunRecord(startedAt: 200, finishedAt: 201, outcome: .exited(code: 4, stdout: "", stderr: ""))))
    #expect(s.couldNotStartSince == 100)
    s = reduce(s, .readerFinished(RunRecord(startedAt: 300, finishedAt: 301, outcome: .timedOut)))
    #expect(s.couldNotStartSince == 100)
    s = reduce(s, .readerFinished(RunRecord(startedAt: 400, finishedAt: 401, outcome: .exited(code: 0, stdout: "", stderr: ""))))
    #expect(s.couldNotStartSince == nil)
    s = reduce(s, .readerFinished(RunRecord(startedAt: 500, finishedAt: 501, outcome: .couldNotStart("x"))))
    #expect(s.couldNotStartSince == 500)
  }

  @Test func startingRecordsWhen() {
    #expect(reduce(AppState(), .started(at: 42)).startedAt == 42)
  }

  @Test func theStatesAreIndependent() {
    var s = reduce(AppState(), .boardRead(.board(fresh)))
    s = reduce(s, run(.couldNotStart("x")))
    s = reduce(s, .codeChecked(.behind))
    #expect(s.content == .board(fresh))
    #expect(s.couldNotStart != nil)
    #expect(s.code == .behind)
  }
}
