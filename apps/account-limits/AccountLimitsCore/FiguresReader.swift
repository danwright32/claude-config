import Foundation

// Starting the board helper. Every collaborator (the process runner, the wall clock, the files) is
// passed in, so the rules here are tested with no real process.

public struct ProcessSpec: Equatable, Sendable {
  public var executable: String
  public var arguments: [String]
  /// The whole environment the child gets; nothing is inherited from the app.
  public var environment: [String: String]

  public init(executable: String, arguments: [String], environment: [String: String]) {
    self.executable = executable
    self.arguments = arguments
    self.environment = environment
  }
}

public enum RunOutcome: Equatable, Sendable {
  case couldNotStart(String)
  /// A child ended by a signal it was not sent by the runner reports 128 plus the signal; one whose
  /// status could not be read reports -1, with why at the end of `stderr`. Both are recorded in
  /// runs.log and `lastRun`, and neither counts as a board written.
  case exited(code: Int32, stdout: String, stderr: String)
  /// It passed its time limit and its whole process group was killed.
  case timedOut
}

public struct RunRecord: Equatable, Sendable {
  public let startedAt: Int64
  public let finishedAt: Int64
  public let outcome: RunOutcome

  public init(startedAt: Int64, finishedAt: Int64, outcome: RunOutcome) {
    self.startedAt = startedAt
    self.finishedAt = finishedAt
    self.outcome = outcome
  }

  /// One line of runs.log: the start, the end, the exit code (null when there was none) and the error.
  public var logLine: String {
    var code: Any = NSNull()
    var error: Any = NSNull()
    switch outcome {
    case .couldNotStart(let why):
      error = "could not start: \(why)"
    case .exited(let c, _, let stderr):
      code = Int(c)
      let kept = KeptErrorOutput(stderr).text
      if !kept.isEmpty { error = kept }
    case .timedOut:
      error = "timed out, and its process group was killed"
    }
    let object: [String: Any] = ["startedAt": startedAt, "finishedAt": finishedAt, "exitCode": code, "error": error]
    let data = (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])) ?? Data()
    return String(decoding: data, as: UTF8.self)
  }
}

public protocol ProcessRunning: Sendable {
  func run(_ spec: ProcessSpec, timeout: Duration) async -> RunOutcome
}

public protocol WallClock: Sendable {
  func nowMs() -> Int64
}

public protocol FileStore: Sendable {
  /// The file's bytes, or nil when there is no file at the path.
  func read(_ path: String) throws -> Data?
  /// Whether a file (not a folder) is at the path.
  func exists(_ path: String) -> Bool
  func append(_ line: String, to path: String) throws
  /// Replaces the file whole, so a reader never sees half of it.
  func write(_ data: Data, to path: String) throws
}

/// Where the app keeps its files. The folder is named by the bundle id, so a Debug build, whose
/// bundle id differs, never touches the installed app's files.
public struct AppPaths: Equatable, Sendable {
  public let home: String
  public let folder: String
  public let board: String
  public let install: String
  public let runs: String
  public let running: String
  /// What the notifications remember: those sent and not yet cleared, and the accounts already seen.
  /// Nothing from a sign in is ever written here.
  public let notices: String
  /// Whether the list is open, whether its pin is on and where it was put. This Mac's own: the
  /// folder is outside everything the two Macs share.
  public let listWindow: String
  /// A list window file the app could not use, kept as it was before the app wrote a new one.
  public let listWindowUnusable: String
  /// The accounts hidden on this Mac. It is in Claude Code's own state folder on this Mac, which is
  /// never carried to the other Mac, because the account room mod reads it there
  /// (`hiddenPath` in its hooks/store.ts).
  public let hiddenAccounts: String
  /// A hidden accounts file the app could not use, kept as it was before the app wrote a new one.
  public let hiddenAccountsUnusable: String

  public init(home: String, bundleID: String) {
    self.home = home
    folder = home + "/Library/Application Support/" + bundleID
    board = folder + "/board.json"
    install = folder + "/install.json"
    runs = folder + "/runs.log"
    running = folder + "/running.json"
    notices = folder + "/notices.json"
    listWindow = folder + "/list-window.json"
    listWindowUnusable = folder + "/list-window.unusable.json"
    hiddenAccounts = home + "/.claude/state/account-room/hidden-accounts.json"
    hiddenAccountsUnusable = home + "/.claude/state/account-room/hidden-accounts.unusable.json"
  }
}

/// What tools/build-account-limits.sh recorded: the full path of each tool, the helper, the checkout
/// the app was built from and the readings repository. An app started at login has no Homebrew on its
/// PATH, so nothing here is ever looked up by name.
public struct InstallRecord: Codable, Equatable, Sendable {
  public var v: Int
  public var node: String
  public var gh: String
  public var claude: String
  public var git: String
  public var helper: String
  public var checkout: String
  public var repo: String

  public static let version = 1

  public enum Load: Equatable, Sendable {
    case record(InstallRecord)
    case refused(String)
  }

  public static func load(files: any FileStore, path: String) -> Load {
    let data: Data?
    do {
      data = try files.read(path)
    } catch {
      return .refused("the install record at \(path) could not be read: \(error.localizedDescription)")
    }
    guard let data else {
      return .refused("there is no install record at \(path); tools/build-account-limits.sh writes it")
    }
    do {
      let record = try JSONDecoder().decode(InstallRecord.self, from: data)
      guard record.v == version else {
        return .refused("the install record at \(path) is in version \(record.v), which this app does not read")
      }
      return .record(record)
    } catch {
      return .refused("the install record at \(path) could not be read: \(BoardDecoder.describe(error))")
    }
  }
}

public actor FiguresReader {
  /// A figures run starts this often.
  public static let cadence: Duration = .seconds(60)
  /// Shorter than the cadence, so a hung run is killed before the next is due.
  public static let defaultTimeout: Duration = .seconds(45)

  private let runner: any ProcessRunning
  private let clock: any WallClock
  private let files: any FileStore
  private let paths: AppPaths
  private let timeout: Duration
  private let send: @Sendable (AppEvent) async -> Void
  private var running = false
  private var turns: [CheckedContinuation<Void, Never>] = []
  var waiting: Int { turns.count }

  public init(
    runner: any ProcessRunning, clock: any WallClock, files: any FileStore, paths: AppPaths,
    timeout: Duration = FiguresReader.defaultTimeout, send: @escaping @Sendable (AppEvent) async -> Void
  ) {
    self.runner = runner
    self.clock = clock
    self.files = files
    self.paths = paths
    self.timeout = timeout
    self.send = send
  }

  /// Runs the helper once, records the start, then reads the board. Returns false, starting nothing,
  /// while a run is still going.
  @discardableResult
  public func runOnce() async -> Bool {
    // Set before the first suspension, so a second call arriving during the run sees it.
    guard !running else { return false }
    running = true
    defer { endTurn() }
    await figures()
    return true
  }

  public func edit(_ edit: AccountEdit) async -> EditOutcome {
    if running {
      await withCheckedContinuation { turns.append($0) }
    } else {
      running = true
    }
    defer { endTurn() }
    let record = await start(edit)
    if case .exited(let code, _, _) = record.outcome {
      if helperWroteCodes.contains(code) { await show(record) }
      if code == EditOutcome.savedWithNoBoardCode { await figures() }
    }
    return EditOutcome(record.outcome)
  }

  private func endTurn() {
    if turns.isEmpty { running = false } else { turns.removeFirst().resume() }
  }

  private func figures() async {
    await show(await start(nil))
  }

  private func start(_ edit: AccountEdit?) async -> RunRecord {
    let startedAt = clock.nowMs()
    let outcome: RunOutcome
    switch spec(edit) {
    case .refused(let why): outcome = .couldNotStart(why)
    case .spec(let spec): outcome = await runner.run(spec, timeout: timeout)
    }
    let record = RunRecord(startedAt: startedAt, finishedAt: clock.nowMs(), outcome: outcome)
    do {
      try files.append(record.logLine, to: paths.runs)
    } catch {
      FileHandle.standardError.write(Data("account limits: could not record a run in \(paths.runs): \(error.localizedDescription)\n".utf8))
    }
    return record
  }

  private func show(_ record: RunRecord) async {
    await send(.readerFinished(record))

    // Read even when the reader did not start, so a board written earlier is still shown.
    let board: BoardRead
    do {
      board = BoardDecoder.read(try files.read(paths.board))
    } catch {
      board = .unreadable(error.localizedDescription)
    }
    await send(.boardRead(board))
  }

  /// Starts a run every `cadence`, counted from each start, until cancelled.
  public func loop<C: Clock>(clock: C) async where C.Duration == Duration {
    while !Task.isCancelled {
      let next = clock.now.advanced(by: Self.cadence)
      await runOnce()
      do {
        try await clock.sleep(until: next, tolerance: nil)
      } catch {
        return
      }
    }
  }

  private enum Prepared {
    case spec(ProcessSpec)
    case refused(String)
  }

  private func spec(_ edit: AccountEdit?) -> Prepared {
    let install: InstallRecord
    switch InstallRecord.load(files: files, path: paths.install) {
    case .refused(let why): return .refused(why)
    case .record(let record): install = record
    }
    for (name, path) in [("node", install.node), ("gh", install.gh), ("the board helper", install.helper)] {
      guard path.hasPrefix("/") else { return .refused("\(name) is recorded as \"\(path)\", which is not a full path") }
      guard files.exists(path) else { return .refused("\(name) is not at \(path), where the install recorded it") }
    }
    // The helper starts gh by name, so the only folders on its PATH are the recorded tools' own.
    var folders: [String] = []
    for tool in [install.node, install.gh, install.claude] where tool.hasPrefix("/") {
      let folder = (tool as NSString).deletingLastPathComponent
      if !folders.contains(folder) { folders.append(folder) }
    }
    folders += ["/usr/bin", "/bin", "/usr/sbin", "/sbin"]
    return .spec(ProcessSpec(
      executable: install.node,
      arguments: [install.helper, "--out", paths.board, "--board-version", String(BoardDecoder.version), "--repo", install.repo] + (edit?.arguments ?? []),
      environment: ["PATH": folders.joined(separator: ":"), "HOME": paths.home]
    ))
  }
}
