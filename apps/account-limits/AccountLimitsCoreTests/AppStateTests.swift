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
    #expect(s.readerSentence == nil)
    #expect(s.behindSentence == nil)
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
    #expect(s.readerSentence == "could not start the reader: node is not at /opt/node, where the install recorded it")
    #expect(s.lastRun?.outcome == .couldNotStart("node is not at /opt/node, where the install recorded it"))
  }

  @Test(arguments: [Int32(2), 4, 5])
  func aReaderThatRefusedToRunCouldNotStart(code: Int32) {
    let s = reduce(AppState(), run(.exited(code: code, stdout: "", stderr: "board helper: node v20.1.0 cannot run TypeScript\n")))
    #expect(s.readerSentence == "could not start the reader: node v20.1.0 cannot run TypeScript")
  }

  @Test func aRefusalWithNoMessageStillSaysWhichExit() {
    let s = reduce(AppState(), run(.exited(code: 4, stdout: "", stderr: "")))
    #expect(s.readerSentence == "could not start the reader: it refused to run, with exit code 4 and no message")
  }

  @Test(arguments: [Int32(0), 3])
  func aRunThatWroteTheBoardClearsCouldNotStart(code: Int32) {
    var s = reduce(AppState(), run(.couldNotStart("x")))
    s = reduce(s, run(.exited(code: code, stdout: "", stderr: "")))
    #expect(s.readerSentence == nil)
  }

  @Test func aRunThatStartedAndFailedIsRecordedButIsNotCouldNotStart() {
    var s = reduce(AppState(), run(.exited(code: 1, stdout: "", stderr: "board helper: the run failed")))
    #expect(s.readerSentence == nil)
    #expect(s.lastRun?.outcome == .exited(code: 1, stdout: "", stderr: "board helper: the run failed"))
    s = reduce(s, run(.timedOut))
    #expect(s.readerSentence == nil)
    #expect(s.lastRun?.outcome == .timedOut)
  }

  @Test func theAppBehindItsCodeSaysSo() {
    let s = reduce(AppState(), .codeChecked(.behind))
    #expect(s.behindSentence == "the app is behind its code")
  }

  @Test func currentOrUnknownCodeSaysNothing() {
    var s = reduce(AppState(), .codeChecked(.behind))
    s = reduce(s, .codeChecked(.current))
    #expect(s.behindSentence == nil)
    s = reduce(s, .codeChecked(.unknown("this build carries no commit")))
    #expect(s.behindSentence == nil)
    #expect(s.code == .unknown("this build carries no commit"))
  }

  @Test func theStatesAreIndependent() {
    var s = reduce(AppState(), .boardRead(.board(fresh)))
    s = reduce(s, run(.couldNotStart("x")))
    s = reduce(s, .codeChecked(.behind))
    #expect(s.content == .board(fresh))
    #expect(s.readerSentence != nil)
    #expect(s.behindSentence != nil)
  }
}
