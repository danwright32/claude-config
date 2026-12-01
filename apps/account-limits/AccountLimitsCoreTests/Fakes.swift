import Foundation
@testable import AccountLimitsCore

/// Files in memory. `executables` are the paths that exist; every append is kept per path.
final class FakeFiles: FileStore, @unchecked Sendable {
  private let lock = NSLock()
  var contents: [String: Data] = [:]
  var executables: Set<String> = []
  var appended: [String: [String]] = [:]
  var readError: [String: String] = [:]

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
    contents[path] = data
  }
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
