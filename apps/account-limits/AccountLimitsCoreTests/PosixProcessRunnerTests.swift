import Foundation
import Testing
@testable import AccountLimitsCore

@Suite(.timeLimit(.minutes(5))) struct PosixProcessRunnerTests {
  let runner = PosixProcessRunner()
  static let slowRunnerCeiling: Duration = .seconds(90)
  static let childSleepSeconds = 180

  func sh(_ script: String, env: [String: String] = ["PATH": "/usr/bin:/bin"]) -> ProcessSpec {
    ProcessSpec(executable: "/bin/sh", arguments: ["-c", script], environment: env)
  }

  @Test func itReturnsTheExitCodeAndBothOutputs() async {
    let outcome = await runner.run(sh("echo out; echo err >&2; exit 3"), timeout: Self.slowRunnerCeiling)
    #expect(outcome == .exited(code: 3, stdout: "out\n", stderr: "err\n"))
  }

  @Test func theChildGetsExactlyTheEnvironmentGiven() async {
    let outcome = await runner.run(sh("echo \"$PATH|${HOME-unset}\"", env: ["PATH": "/nowhere:/usr/bin:/bin"]), timeout: Self.slowRunnerCeiling)
    #expect(outcome == .exited(code: 0, stdout: "/nowhere:/usr/bin:/bin|unset\n", stderr: ""))
  }

  @Test func theChildRunsInAProcessGroupOfItsOwn() async throws {
    let outcome = await runner.run(sh("echo $$ $(ps -o pgid= -p $$)"), timeout: Self.slowRunnerCeiling)
    guard case .exited(0, let out, _) = outcome else {
      Issue.record("\(outcome)")
      return
    }
    let parts = out.split(whereSeparator: \.isWhitespace).map(String.init)
    #expect(parts.count == 2)
    #expect(parts.first == parts.last, "the child's group is its own pid")
    #expect(parts.first != String(getpgrp()))
  }

  @Test func anExecutableThatIsNotThereCouldNotStart() async {
    let outcome = await runner.run(ProcessSpec(executable: "/nonexistent/node", arguments: [], environment: [:]), timeout: .seconds(5))
    guard case .couldNotStart(let why) = outcome else {
      Issue.record("\(outcome)")
      return
    }
    #expect(why.contains("/nonexistent/node"))
  }

  func runPastItsLimit(
    startingAt firstLimit: Duration, _ script: (_ readyFile: String) -> String
  ) async throws -> (ready: String, started: ContinuousClock.Instant) {
    var limit = firstLimit
    while limit < Self.slowRunnerCeiling {
      let readyFile = FileManager.default.temporaryDirectory.appendingPathComponent("al-\(UUID().uuidString).ready").path
      defer { try? FileManager.default.removeItem(atPath: readyFile) }
      let started = ContinuousClock.now
      let outcome = await runner.run(sh(script(readyFile)), timeout: limit)
      try #require(outcome == .timedOut)
      try #require(ContinuousClock.now - started < Self.slowRunnerCeiling)
      if let written = try? String(contentsOfFile: readyFile, encoding: .utf8), written.hasSuffix("\n") {
        return (written.trimmingCharacters(in: .whitespacesAndNewlines), started)
      }
      limit *= 2
    }
    throw ChildNeverReady(longestLimit: limit / 2)
  }

  struct ChildNeverReady: Error, CustomStringConvertible {
    let longestLimit: Duration
    var description: String {
      "no run got as far as the child saying it was ready, the longest with a limit of \(longestLimit), so the kill was never tested"
    }
  }

  @Test func passingTheLimitKillsTheWholeGroupGrandchildrenIncluded() async throws {
    let (pid, started) = try await runPastItsLimit(startingAt: .milliseconds(500)) { readyFile in
      "sleep \(Self.childSleepSeconds) & echo $! > '\(readyFile)'; wait"
    }
    let grandchild = try #require(Int32(pid))
    var gone = false
    repeat {
      gone = kill(grandchild, 0) != 0 && errno == ESRCH
      if !gone { try await Task.sleep(for: .milliseconds(50)) }
    } while !gone && ContinuousClock.now - started < Self.slowRunnerCeiling
    #expect(gone, "the grandchild \(grandchild) outlived the time limit")
  }

  @Test func aChildThatIgnoresTerminateIsKilled() async throws {
    let (ready, _) = try await runPastItsLimit(startingAt: .milliseconds(300)) { readyFile in
      "trap '' TERM; echo ready > '\(readyFile)'; sleep \(Self.childSleepSeconds)"
    }
    #expect(ready == "ready")
  }
}
