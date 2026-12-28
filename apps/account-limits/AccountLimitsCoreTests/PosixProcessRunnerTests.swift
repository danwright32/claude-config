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

  @Test func passingTheLimitKillsTheWholeGroupGrandchildrenIncluded() async throws {
    let pidFile = FileManager.default.temporaryDirectory.appendingPathComponent("al-\(UUID().uuidString).pid").path
    defer { try? FileManager.default.removeItem(atPath: pidFile) }
    let started = ContinuousClock.now
    let outcome = await runner.run(sh("sleep \(Self.childSleepSeconds) & echo $! > '\(pidFile)'; wait"), timeout: .milliseconds(500))
    #expect(outcome == .timedOut)
    #expect(ContinuousClock.now - started < Self.slowRunnerCeiling)
    let grandchild = try #require(Int32(String(contentsOfFile: pidFile, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)))
    var gone = false
    repeat {
      gone = kill(grandchild, 0) != 0 && errno == ESRCH
      if !gone { try await Task.sleep(for: .milliseconds(50)) }
    } while !gone && ContinuousClock.now - started < Self.slowRunnerCeiling
    #expect(gone, "the grandchild \(grandchild) outlived the time limit")
  }

  @Test func aChildThatIgnoresTerminateIsKilled() async {
    let started = ContinuousClock.now
    let outcome = await runner.run(sh("trap '' TERM; sleep \(Self.childSleepSeconds)"), timeout: .milliseconds(300))
    #expect(outcome == .timedOut)
    #expect(ContinuousClock.now - started < Self.slowRunnerCeiling)
  }
}
