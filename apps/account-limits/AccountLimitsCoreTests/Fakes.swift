import Foundation
@testable import AccountLimitsCore

/// Files in memory. `executables` are the paths that exist; every append is kept per path.
final class FakeFiles: FileStore, @unchecked Sendable {
  private let lock = NSLock()
  var contents: [String: Data] = [:]
  var executables: Set<String> = []
  var appended: [String: [String]] = [:]
  var readError: [String: String] = [:]
  var writeError: [String: String] = [:]

  func read(_ path: String) throws -> Data? {
    lock.lock(); defer { lock.unlock() }
    if let why = readError[path] { throw NSError(domain: "fake", code: 1, userInfo: [NSLocalizedDescriptionKey: why]) }
    return contents[path]
  }
  func exists(_ path: String) -> Bool {
    lock.lock(); defer { lock.unlock() }
    return executables.contains(path) || contents[path] != nil
  }
  func append(_ line: String, to path: String) throws {
    lock.lock(); defer { lock.unlock() }
    appended[path, default: []].append(line)
  }
  func write(_ data: Data, to path: String) throws {
    lock.lock(); defer { lock.unlock() }
    if let why = writeError[path] { throw NSError(domain: "fake", code: 1, userInfo: [NSLocalizedDescriptionKey: why]) }
    contents[path] = data
  }
}

/// A random number source that gives the same numbers for the same seed, so a timeline that fails
/// can be run again.
struct Seeded: RandomNumberGenerator {
  private var state: UInt64
  init(_ seed: UInt64) { state = seed }
  mutating func next() -> UInt64 {
    state &+= 0x9E37_79B9_7F4A_7C15
    var z = state
    z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
    z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
    return z ^ (z >> 31)
  }
}

/// Stands in for the system's notifications: it answers the question as told and keeps what it was
/// asked to show.
actor FakeSender: NoticeSending {
  private var allows = true
  private var showFails: String?
  private var askFails: String?
  private(set) var asked = 0
  private(set) var shown: [Notice] = []
  /// The notices it was asked to take back, in order.
  private(set) var withdrawn: [NoticeProblem] = []

  private var gate: Gate?

  func answer(allows: Bool) { self.allows = allows }
  func failToShow(_ why: String?) { showFails = why }
  /// The question cannot be asked: `mayNotify` throws with these words.
  func failToAsk(_ why: String?) { askFails = why }
  /// The question stays unanswered until the test opens the gate.
  func hold(_ gate: Gate) { self.gate = gate }

  func mayNotify() async throws -> Bool {
    asked += 1
    if let gate { await gate.wait() }
    if let askFails { throw NSError(domain: "fake", code: 2, userInfo: [NSLocalizedDescriptionKey: askFails]) }
    return allows
  }

  func show(_ notice: Notice) async throws {
    if let showFails { throw NSError(domain: "fake", code: 1, userInfo: [NSLocalizedDescriptionKey: showFails]) }
    shown.append(notice)
  }

  func withdraw(_ problem: NoticeProblem) async {
    withdrawn.append(problem)
  }
}

/// Collects the lines the code under test says about its own failures.
final class Said: @unchecked Sendable {
  private let lock = NSLock()
  private var kept: [String] = []
  func add(_ line: String) { lock.withLock { kept.append(line) } }
  var lines: [String] { lock.withLock { kept } }
}

/// A process runner that answers from a script and records every spec it was asked to run. With
/// `gate` set, each run waits until the test opens it, so a run can be held in flight.
final class FakeRunner: ProcessRunning, @unchecked Sendable {
  private let lock = NSLock()
  private(set) var specs: [ProcessSpec] = []
  private(set) var timeouts: [Duration] = []
  var answer: @Sendable (ProcessSpec) -> RunOutcome = { _ in .exited(code: 0, stdout: "", stderr: "") }
  var gate: Gate?

  func run(_ spec: ProcessSpec, timeout: Duration) async -> RunOutcome {
    lock.withLock {
      specs.append(spec)
      timeouts.append(timeout)
    }
    if let gate { await gate.wait() }
    return answer(spec)
  }
  var calls: Int { lock.withLock { specs.count } }
}

actor Gate {
  private var open = false
  private var waiters: [CheckedContinuation<Void, Never>] = []
  private var arrived = 0
  func wait() async {
    arrived += 1
    if open { return }
    await withCheckedContinuation { waiters.append($0) }
  }
  func release() {
    open = true
    waiters.forEach { $0.resume() }
    waiters = []
  }
  func arrivals() -> Int { arrived }
}

final class FakeWallClock: WallClock, @unchecked Sendable {
  private let lock = NSLock()
  private var now: Int64
  init(_ start: Int64) { now = start }
  func nowMs() -> Int64 { lock.withLock { now } }
  func advance(ms: Int64) { lock.withLock { now += ms } }
}

/// A monotonic clock whose sleeps return at once, recording each deadline and moving time to it.
/// It throws once `limit` sleeps have been asked for, which ends a loop under test.
final class TestClock: Clock, @unchecked Sendable {
  struct Instant: InstantProtocol {
    var offset: Duration
    func advanced(by d: Duration) -> Instant { Instant(offset: offset + d) }
    func duration(to other: Instant) -> Duration { other.offset - offset }
    static func < (a: Instant, b: Instant) -> Bool { a.offset < b.offset }
  }
  private let lock = NSLock()
  private var current = Instant(offset: .zero)
  private(set) var deadlines: [Duration] = []
  let limit: Int
  init(limit: Int) { self.limit = limit }

  var now: Instant { lock.withLock { current } }
  var minimumResolution: Duration { .nanoseconds(1) }
  func advance(by d: Duration) { lock.withLock { current = current.advanced(by: d) } }
  func sleep(until deadline: Instant, tolerance: Duration?) async throws {
    let stop = lock.withLock { () -> Bool in
      deadlines.append(deadline.offset)
      if deadline > current { current = deadline }
      return deadlines.count >= limit
    }
    if stop { throw CancellationError() }
  }
}

/// Collects the events the reader sends, in order.
actor Events {
  private(set) var all: [AppEvent] = []
  func add(_ e: AppEvent) { all.append(e) }
}

/// Stands in for SMAppService.mainApp, behaving as Apple's documentation for `register()` says: a
/// service already registered fails with "already registered", and one the person has not approved
/// (switched off in System Settings) fails with "launch denied by user". It counts every question,
/// so a test can show the real one would never have been asked.
final class FakeLoginItems: LoginItemService, @unchecked Sendable {
  private let lock = NSLock()
  private var current: LoginItemStatus
  private var fails: String?
  private var race = false
  private var afterRegister = LoginItemStatus.enabled
  private var reads = 0
  private var registers = 0

  init(_ status: LoginItemStatus = .notRegistered) { current = status }

  var status: LoginItemStatus { lock.withLock { reads += 1; return current } }
  var statusReads: Int { lock.withLock { reads } }
  var registerCalls: Int { lock.withLock { registers } }

  func register() throws {
    let why: String? = lock.withLock {
      registers += 1
      if race { race = false; current = .enabled }
      if let fails { return fails }
      switch current {
      case .enabled: return "already registered"
      case .requiresApproval: return "launch denied by user"
      default: current = afterRegister; return nil
      }
    }
    if let why { throw NSError(domain: "SMAppServiceErrorDomain", code: 1, userInfo: [NSLocalizedDescriptionKey: why]) }
  }

  /// The next registers fail with this, until it is set back to nil.
  func failRegister(_ why: String?) { lock.withLock { fails = why } }
  /// What the status reads after an add that succeeds.
  func readAfterRegister(_ status: LoginItemStatus) { lock.withLock { afterRegister = status } }
  /// Another launch's add lands between this launch's status read and its own add.
  func loseTheRaceOnRegister() { lock.withLock { race = true } }
  /// The person switches the app off under Login Items in System Settings.
  func switchOffInSystemSettings() { lock.withLock { current = .requiresApproval } }
  /// Something outside the app sets the status (a concurrent launch, an undocumented reading).
  func set(_ status: LoginItemStatus) { lock.withLock { current = status } }
}
