import Foundation
import Testing
@testable import AccountLimitsCore

@Suite(.timeLimit(.minutes(1))) struct FiguresReaderTests {
  let home = "/home/tester"
  let paths: AppPaths
  let files = FakeFiles()
  let runner = FakeRunner()
  let clock = FakeWallClock(1_796_000_000_000)
  let events = Events()

  static let install = InstallRecord(
    v: 1,
    node: "/opt/homebrew/bin/node",
    gh: "/opt/homebrew/bin/gh",
    claude: "/home/tester/.local/bin/claude",
    git: "/usr/bin/git",
    helper: "/home/tester/.claude/mods/account-room/bin/board.ts",
    checkout: "/home/tester/claude-config-sync",
    repo: "example-owner/example-readings"
  )

  init() throws {
    paths = AppPaths(home: home, bundleID: "local.accountlimits.AccountLimits")
    files.contents[paths.install] = try JSONEncoder().encode(Self.install)
    files.executables = [Self.install.node, Self.install.gh, Self.install.helper]
  }

  func reader(timeout: Duration = .seconds(45)) -> FiguresReader {
    let events = self.events
    return FiguresReader(runner: runner, clock: clock, files: files, paths: paths, timeout: timeout) { await events.add($0) }
  }

  @Test func theDataFolderIsNamedByTheBundleIdSoADebugBuildHasItsOwn() {
    #expect(paths.folder == "/home/tester/Library/Application Support/local.accountlimits.AccountLimits")
    #expect(paths.board == paths.folder + "/board.json")
    #expect(paths.install == paths.folder + "/install.json")
    #expect(paths.runs == paths.folder + "/runs.log")
    #expect(paths.running == paths.folder + "/running.json")
    #expect(AppPaths(home: home, bundleID: "local.accountlimits.AccountLimits.debug").folder != paths.folder)
  }

  @Test func theHelperIsStartedByTheRecordedNodeWithTheRecordedToolsOnItsPath() async throws {
    await reader().runOnce()
    let spec = try #require(runner.specs.first)
    #expect(spec.executable == "/opt/homebrew/bin/node")
    #expect(spec.arguments == [
      "/home/tester/.claude/mods/account-room/bin/board.ts",
      "--out", paths.board, "--board-version", "1", "--repo", "example-owner/example-readings",
    ])
    #expect(spec.environment["PATH"] == "/opt/homebrew/bin:/home/tester/.local/bin:/usr/bin:/bin:/usr/sbin:/sbin")
    #expect(spec.environment["HOME"] == home)
    #expect(spec.environment.keys.sorted() == ["HOME", "PATH"])
  }

  @Test func theRunHasATimeLimitShorterThanTheCadence() async {
    await reader().runOnce()
    #expect(runner.timeouts == [.seconds(45)])
    #expect(FiguresReader.cadence == .seconds(60))
    #expect(FiguresReader.defaultTimeout < FiguresReader.cadence)
  }

  @Test func noInstallRecordCouldNotStartAndRunsNothing() async {
    files.contents[paths.install] = nil
    await reader().runOnce()
    #expect(runner.calls == 0)
    let outcome = await events.all.compactMap { if case .readerFinished(let r) = $0 { r.outcome } else { nil } }.first
    #expect(outcome == .couldNotStart("there is no install record at \(paths.install); tools/build-account-limits.sh writes it"))
  }

  @Test func anUnreadableInstallRecordCouldNotStart() async {
    files.contents[paths.install] = Data("{".utf8)
    await reader().runOnce()
    #expect(runner.calls == 0)
    let outcome = await events.all.compactMap { if case .readerFinished(let r) = $0 { r.outcome } else { nil } }.first
    guard case .couldNotStart(let why) = outcome else {
      Issue.record("expected could not start, got \(String(describing: outcome))")
      return
    }
    #expect(why.hasPrefix("the install record at \(paths.install) could not be read"))
  }

  @Test(arguments: ["node", "gh", "helper"])
  func aRecordedToolThatIsNotThereCouldNotStart(tool: String) async {
    let path = ["node": Self.install.node, "gh": Self.install.gh, "helper": Self.install.helper][tool]!
    files.executables.remove(path)
    await reader().runOnce()
    #expect(runner.calls == 0)
    let outcome = await events.all.compactMap { if case .readerFinished(let r) = $0 { r.outcome } else { nil } }.first
    let name = tool == "helper" ? "the board helper" : tool
    #expect(outcome == .couldNotStart("\(name) is not at \(path), where the install recorded it"))
  }

  @Test func aRelativeToolPathIsRefusedRatherThanLookedUpOnPath() async throws {
    var install = Self.install
    install.node = "node"
    files.contents[paths.install] = try JSONEncoder().encode(install)
    files.executables.insert("node")
    await reader().runOnce()
    #expect(runner.calls == 0)
    let outcome = await events.all.compactMap { if case .readerFinished(let r) = $0 { r.outcome } else { nil } }.first
    #expect(outcome == .couldNotStart("node is recorded as \"node\", which is not a full path"))
  }

  @Test func afterARunTheOutcomeAndThenTheBoardAreSent() async throws {
    files.contents[paths.board] = try Fixtures.data("fresh-figures.json")
    runner.answer = { _ in .exited(code: 3, stdout: "", stderr: "board helper: unreachable: x\n") }
    await reader().runOnce()
    let all = await events.all
    #expect(all.count == 2)
    guard case .readerFinished(let record) = all.first, case .boardRead(.board(let file)) = all.last else {
      Issue.record("events were \(all)")
      return
    }
    #expect(record.outcome == .exited(code: 3, stdout: "", stderr: "board helper: unreachable: x\n"))
    #expect(record.startedAt == 1_796_000_000_000)
    #expect(file.inUse == "45a92aba4bbef32a")
  }

  @Test func theBoardIsReadEvenWhenTheReaderCouldNotStartSoAnOldBoardStillShows() async throws {
    files.contents[paths.install] = nil
    files.contents[paths.board] = try Fixtures.data("fresh-figures.json")
    await reader().runOnce()
    let all = await events.all
    guard case .boardRead(.board) = all.last else {
      Issue.record("events were \(all)")
      return
    }
  }

  @Test func everyStartIsRecordedWithItsExitCodeAndError() async throws {
    runner.answer = { _ in .exited(code: 4, stdout: "", stderr: "board helper: node v20 cannot run TypeScript\n") }
    await reader().runOnce()
    files.contents[paths.install] = nil
    await reader().runOnce()
    let lines = try #require(files.appended[paths.runs])
    #expect(lines.count == 2)
    let first = try JSONSerialization.jsonObject(with: Data(lines[0].utf8)) as? [String: Any]
    #expect(first?["startedAt"] as? Int64 == 1_796_000_000_000)
    #expect(first?["exitCode"] as? Int == 4)
    #expect(first?["error"] as? String == "board helper: node v20 cannot run TypeScript")
    let second = try JSONSerialization.jsonObject(with: Data(lines[1].utf8)) as? [String: Any]
    #expect(second?["exitCode"] is NSNull)
    #expect((second?["error"] as? String)?.hasPrefix("could not start: there is no install record") == true)
  }

  @Test func aTimedOutRunIsRecordedAsSuch() async throws {
    runner.answer = { _ in .timedOut }
    await reader().runOnce()
    let line = try #require(files.appended[paths.runs]?.first)
    let record = try JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any]
    #expect(record?["error"] as? String == "timed out, and its process group was killed")
  }

  @Test func aRunStillGoingIsNeverStartedTwice() async throws {
    let gate = Gate()
    runner.gate = gate
    let r = reader()
    let first = Task { await r.runOnce() }
    var spins = 0
    while await gate.arrivals() == 0 && spins < 10_000 {
      spins += 1
      await Task.yield()
    }
    guard await gate.arrivals() == 1 else {
      await gate.release()
      Issue.record("the first run never reached the runner")
      return
    }
    let second = await r.runOnce()
    #expect(second == false)
    #expect(runner.calls == 1)
    await gate.release()
    #expect(await first.value == true)
    #expect(await r.runOnce() == true)
    #expect(runner.calls == 2)
  }

  @Test func theLoopStartsARunEverySixtySecondsFromTheLastStart() async {
    let testClock = TestClock(limit: 3)
    runner.answer = { _ in
      testClock.advance(by: .seconds(10))
      return .exited(code: 0, stdout: "", stderr: "")
    }
    await reader().loop(clock: testClock)
    #expect(runner.calls == 3)
    #expect(testClock.deadlines == [.seconds(60), .seconds(120), .seconds(180)])
  }
}

@Suite struct CodeCheckTests {
  let runner = FakeRunner()
  let install = FiguresReaderTests.install
  let commit = "0123456789abcdef0123456789abcdef01234567"

  @Test func itAsksGitForCommitsToTheAppFolderSinceTheBuild() async throws {
    _ = await CodeCheck.check(builtCommit: commit, install: install, runner: runner)
    let spec = try #require(runner.specs.first)
    #expect(spec.executable == "/usr/bin/git")
    #expect(spec.arguments == ["-C", "/home/tester/claude-config-sync", "log", "--format=%H", "\(commit)..HEAD", "--", "apps/account-limits"])
  }

  @Test func noCommitsSinceIsCurrent() async {
    runner.answer = { _ in .exited(code: 0, stdout: "", stderr: "") }
    #expect(await CodeCheck.check(builtCommit: commit, install: install, runner: runner) == .current)
  }

  @Test func aCommitSinceIsBehind() async {
    runner.answer = { _ in .exited(code: 0, stdout: "fedcba9876543210fedcba9876543210fedcba98\n", stderr: "") }
    #expect(await CodeCheck.check(builtCommit: commit, install: install, runner: runner) == .behind)
  }

  @Test func aBuildWithNoCommitIsUnknownAndRunsNothing() async {
    #expect(await CodeCheck.check(builtCommit: nil, install: install, runner: runner) == .unknown("this build carries no commit"))
    #expect(runner.calls == 0)
  }

  @Test func noInstallRecordIsUnknown() async {
    #expect(await CodeCheck.check(builtCommit: commit, install: nil, runner: runner) == .unknown("there is no install record, so the code on disk is not known"))
  }

  @Test func gitFailingIsUnknownWithItsMessageNeverCurrent() async {
    runner.answer = { _ in .exited(code: 128, stdout: "", stderr: "fatal: bad revision\n") }
    #expect(await CodeCheck.check(builtCommit: commit, install: install, runner: runner) == .unknown("git said: fatal: bad revision"))
    runner.answer = { _ in .couldNotStart("no git") }
    #expect(await CodeCheck.check(builtCommit: commit, install: install, runner: runner) == .unknown("git could not start: no git"))
    runner.answer = { _ in .timedOut }
    #expect(await CodeCheck.check(builtCommit: commit, install: install, runner: runner) == .unknown("git timed out"))
  }
}

@Suite struct BuildInfoTests {
  let sha = "0123456789abcdef0123456789abcdef01234567"

  @Test func itReadsTheCommitAndWhetherLookupsRun() {
    let info = BuildInfo(infoDictionary: ["AccountLimitsCommit": sha, "AccountLimitsRunsLookups": "YES", "CFBundleIdentifier": "a.b"])
    #expect(info.commit == sha)
    #expect(info.runsLookups)
    #expect(info.bundleID == "a.b")
  }

  @Test(arguments: ["unknown", "", "$(ACCOUNT_LIMITS_COMMIT)", "--output=/tmp/x", "HEAD", "0123456"])
  func anythingButAFullCommitIsNoCommit(value: String) {
    #expect(BuildInfo(infoDictionary: ["AccountLimitsCommit": value]).commit == nil)
  }

  @Test func lookupsRunOnlyWhenTheBuildSaysYes() {
    #expect(BuildInfo(infoDictionary: ["AccountLimitsRunsLookups": "NO"]).runsLookups == false)
    #expect(BuildInfo(infoDictionary: [:]).runsLookups == false)
  }

  @Test func theRunningRecordCarriesThePidAndCommit() throws {
    let data = RunningRecord(pid: 4242, commit: sha, startedAt: 7).encoded()
    let object = try JSONSerialization.jsonObject(with: data) as? [String: Any]
    #expect(object?["pid"] as? Int == 4242)
    #expect(object?["commit"] as? String == sha)
    #expect(object?["startedAt"] as? Int == 7)
    let none = try JSONSerialization.jsonObject(with: RunningRecord(pid: 1, commit: nil, startedAt: 7).encoded()) as? [String: Any]
    #expect(none?["commit"] as? String == "unknown")
  }
}
