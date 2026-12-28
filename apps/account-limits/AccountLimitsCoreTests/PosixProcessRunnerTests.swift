import Foundation
import Testing
@testable import AccountLimitsCore

// The one collaborator that has to be a real process: these start /bin/sh, never the helper.
@Suite(.timeLimit(.minutes(1))) struct PosixProcessRunnerTests {
  let runner = PosixProcessRunner()

  func sh(_ script: String, env: [String: String] = ["PATH": "/usr/bin:/bin"]) -> ProcessSpec {
    ProcessSpec(executable: "/bin/sh", arguments: ["-c", script], environment: env)
  }

  @Test func itReturnsTheExitCodeAndBothOutputs() async {
    let outcome = await runner.run(sh("echo out; echo err >&2; exit 3"), timeout: .seconds(10))
    #expect(outcome == .exited(code: 3, stdout: "out\n", stderr: "err\n"))
  }

  @Test func theChildGetsExactlyTheEnvironmentGiven() async {
    let outcome = await runner.run(sh("echo \"$PATH|${HOME-unset}\"", env: ["PATH": "/nowhere:/usr/bin:/bin"]), timeout: .seconds(10))
    #expect(outcome == .exited(code: 0, stdout: "/nowhere:/usr/bin:/bin|unset\n", stderr: ""))
  }

  @Test func theChildRunsInAProcessGroupOfItsOwn() async throws {
    let outcome = await runner.run(sh("echo $$ $(ps -o pgid= -p $$)"), timeout: .seconds(10))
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

  // The helper starts gh, and gh can hang; killing only the helper would leave gh running.
  @Test func passingTheLimitKillsTheWholeGroupGrandchildrenIncluded() async throws {
    let pidFile = FileManager.default.temporaryDirectory.appendingPathComponent("al-\(UUID().uuidString).pid").path
    defer { try? FileManager.default.removeItem(atPath: pidFile) }
    let started = ContinuousClock.now
    let outcome = await runner.run(sh("sleep 30 & echo $! > '\(pidFile)'; wait"), timeout: .milliseconds(500))
    #expect(outcome == .timedOut)
    #expect(ContinuousClock.now - started < .seconds(10))
    let grandchild = try #require(Int32(String(contentsOfFile: pidFile, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)))
    var gone = false
    for _ in 0..<40 {
      if kill(grandchild, 0) != 0 && errno == ESRCH { gone = true; break }
      try await Task.sleep(for: .milliseconds(50))
    }
    #expect(gone, "the grandchild \(grandchild) outlived the time limit")
  }

  @Test func aChildThatIgnoresTerminateIsKilled() async {
    let started = ContinuousClock.now
    let outcome = await runner.run(sh("trap '' TERM; sleep 30"), timeout: .milliseconds(300))
    #expect(outcome == .timedOut)
    #expect(ContinuousClock.now - started < .seconds(10))
  }
}
