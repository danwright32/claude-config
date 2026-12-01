import Foundation
import Testing
@testable import AccountLimitsCore

// R10: a sign in is never written anywhere but the keychain, a log included. Error output that is not
// the helper's own line could carry one, so it is counted and never kept.
@Suite struct ErrorOutputTests {
  let stray = "refresh credential: not-a-real-credential-0000"

  @Test func onlyTheHelpersOwnLinesAreKeptAndTheRestIsCounted() {
    let kept = KeptErrorOutput("node:internal/process: something\n\(stray)\nboard helper: the readings could not be listed\n    at file:///x.ts:1:1\n")
    #expect(kept.lines == ["board helper: the readings could not be listed"])
    #expect(kept.notKept == 3)
    #expect(kept.text == "board helper: the readings could not be listed\n3 other lines of error output were not kept")
  }

  @Test func oneLineNotKeptIsCountedInTheSingular() {
    #expect(KeptErrorOutput("\(stray)\n").text == "1 other line of error output was not kept")
  }

  @Test func noErrorOutputKeepsNothingAndSaysNothing() {
    #expect(KeptErrorOutput("").text == "")
    #expect(KeptErrorOutput("\n  \n").text == "")
    #expect(KeptErrorOutput("board helper: fine").notKeptSentence == nil)
  }

  @Test func atMostTheLastFiveOfTheHelpersLinesAreKept() {
    let lines = (1...8).map { "board helper: line \($0)" }
    let kept = KeptErrorOutput(lines.joined(separator: "\n"))
    #expect(kept.lines == Array(lines.suffix(5)))
    #expect(kept.notKept == 3)
  }

  @Test func atMostTwoThousandCharactersAreKept() {
    let long = (1...5).map { "board helper: \($0) " + String(repeating: "x", count: 600) }
    let kept = KeptErrorOutput(long.joined(separator: "\n"))
    #expect(kept.lines == Array(long.suffix(3)))
    #expect(kept.lines.joined(separator: "\n").count <= 2_000)
    #expect(kept.notKept == 2)

    let one = KeptErrorOutput("board helper: " + String(repeating: "y", count: 5_000))
    #expect(one.lines.count == 1)
    #expect(one.lines.first?.count == 2_000)
  }

  @Test func aLineThatOnlyHoldsTheHelpersPrefixPartWayAlongIsNotKept() {
    let kept = KeptErrorOutput("Error: board helper: \(stray)\n")
    #expect(kept.lines == [])
    #expect(kept.notKept == 1)
  }

  @Test func theRunnersOwnNoteThatAStatusWasNotReadIsKept() {
    let kept = KeptErrorOutput("\(stray)\n\(unreadStatusPrefix)no child processes")
    #expect(kept.lines == ["its exit status could not be read: no child processes"])
    #expect(kept.notKept == 1)
  }

  @Test func theRunsLogLineNeverCarriesOutputThatIsNotTheHelpersOwn() throws {
    let record = RunRecord(startedAt: 1, finishedAt: 2, outcome: .exited(code: 1, stdout: "", stderr: "\(stray)\nboard helper: the run failed\n"))
    #expect(!record.logLine.contains("not-a-real-credential"))
    let object = try #require(try JSONSerialization.jsonObject(with: Data(record.logLine.utf8)) as? [String: Any])
    #expect(object["error"] as? String == "board helper: the run failed\n1 other line of error output was not kept")
    #expect(object["exitCode"] as? Int == 1)
  }

  @Test func aRefusalsReasonIsOnlyEverTheHelpersOwnLine() {
    let refused = RunRecord(startedAt: 1, finishedAt: 2, outcome: .exited(code: 4, stdout: "", stderr: "board helper: node v20.1.0 cannot run TypeScript\n\(stray)\n"))
    #expect(reduce(AppState(), .readerFinished(refused)).couldNotStart == "node v20.1.0 cannot run TypeScript")

    let silent = RunRecord(startedAt: 1, finishedAt: 2, outcome: .exited(code: 4, stdout: "", stderr: "\(stray)\nmore\n"))
    #expect(reduce(AppState(), .readerFinished(silent)).couldNotStart == "it refused to run, with exit code 4 and no message (2 other lines of error output were not kept)")
  }
}

@Suite struct CodeCheckFailureTests {
  let install = FiguresReaderTests.install
  let commit = "0123456789abcdef0123456789abcdef01234567"

  @Test func gitFailingWithNothingSaidGivesItsExitCode() async {
    let runner = FakeRunner()
    runner.answer = { _ in .exited(code: 128, stdout: "", stderr: " \n") }
    #expect(await CodeCheck.check(builtCommit: commit, install: install, runner: runner) == .unknown("git failed with exit code 128 and said nothing"))
  }

  @Test func gitFailingWithAMessageStillGivesTheMessage() async {
    let runner = FakeRunner()
    runner.answer = { _ in .exited(code: 128, stdout: "", stderr: "fatal: bad revision\n") }
    #expect(await CodeCheck.check(builtCommit: commit, install: install, runner: runner) == .unknown("git said: fatal: bad revision"))
  }
}
