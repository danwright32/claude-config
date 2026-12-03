import Darwin
import Foundation

/// Runs a child in a process group of its own, so passing the time limit kills the child and
/// everything it started (the helper starts gh, and gh can hang). The waiting is done on a thread of
/// its own, never on the shared pool that async work runs on.
public struct PosixProcessRunner: ProcessRunning {
  /// How long a group gets between the terminate signal and the kill.
  public static let grace: Duration = .seconds(2)
  /// Output kept from each stream; past it the rest is read and dropped, so the child never blocks.
  static let keep = 256 * 1024

  public init() {}

  public func run(_ spec: ProcessSpec, timeout: Duration) async -> RunOutcome {
    await withCheckedContinuation { continuation in
      Thread.detachNewThread {
        continuation.resume(returning: Self.runBlocking(spec, timeout: timeout))
      }
    }
  }

  static func seconds(_ d: Duration) -> Double {
    Double(d.components.seconds) + Double(d.components.attoseconds) / 1e18
  }

  final class Collected: @unchecked Sendable {
    private let lock = NSLock()
    private var data = Data()
    let done = DispatchSemaphore(value: 0)
    func add(_ chunk: Data) {
      lock.withLock { if data.count < PosixProcessRunner.keep { data.append(chunk.prefix(PosixProcessRunner.keep - data.count)) } }
    }
    var text: String { lock.withLock { String(decoding: data, as: UTF8.self) } }
  }

  static func drain(_ fd: Int32, into box: Collected) {
    Thread.detachNewThread {
      var buffer = [UInt8](repeating: 0, count: 16384)
      while true {
        let n = read(fd, &buffer, buffer.count)
        if n > 0 { box.add(Data(buffer[0..<n])); continue }
        if n < 0 && errno == EINTR { continue }
        break
      }
      close(fd)
      box.done.signal()
    }
  }

  static func runBlocking(_ spec: ProcessSpec, timeout: Duration) -> RunOutcome {
    var outPipe: [Int32] = [-1, -1]
    var errPipe: [Int32] = [-1, -1]
    guard pipe(&outPipe) == 0 else { return .couldNotStart("no pipe for its output: \(String(cString: strerror(errno)))") }
    guard pipe(&errPipe) == 0 else {
      close(outPipe[0]); close(outPipe[1])
      return .couldNotStart("no pipe for its errors: \(String(cString: strerror(errno)))")
    }

    var actions = posix_spawn_file_actions_t(nil as OpaquePointer?)
    posix_spawn_file_actions_init(&actions)
    defer { posix_spawn_file_actions_destroy(&actions) }
    posix_spawn_file_actions_addopen(&actions, 0, "/dev/null", O_RDONLY, 0)
    posix_spawn_file_actions_adddup2(&actions, outPipe[1], 1)
    posix_spawn_file_actions_adddup2(&actions, errPipe[1], 2)

    var attributes = posix_spawnattr_t(nil as OpaquePointer?)
    posix_spawnattr_init(&attributes)
    defer { posix_spawnattr_destroy(&attributes) }
    posix_spawnattr_setpgroup(&attributes, 0)
    var noSignals = sigset_t()
    sigemptyset(&noSignals)
    posix_spawnattr_setsigmask(&attributes, &noSignals)
    var allSignals = sigset_t()
    sigfillset(&allSignals)
    posix_spawnattr_setsigdefault(&attributes, &allSignals)
    // A group of its own, default signals, and no descriptor of the app's but the three above.
    posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_SETPGROUP | POSIX_SPAWN_SETSIGMASK | POSIX_SPAWN_SETSIGDEF | POSIX_SPAWN_CLOEXEC_DEFAULT))

    let argv: [UnsafeMutablePointer<CChar>?] = ([spec.executable] + spec.arguments).map { strdup($0) } + [nil]
    let envp: [UnsafeMutablePointer<CChar>?] = spec.environment.sorted { $0.key < $1.key }.map { strdup("\($0.key)=\($0.value)") } + [nil]
    defer {
      argv.forEach { free($0) }
      envp.forEach { free($0) }
    }

    var pid: pid_t = 0
    let spawned = posix_spawn(&pid, spec.executable, &actions, &attributes, argv, envp)
    close(outPipe[1])
    close(errPipe[1])
    guard spawned == 0 else {
      close(outPipe[0]); close(errPipe[0])
      return .couldNotStart("\(spec.executable) could not be started: \(String(cString: strerror(spawned)))")
    }

    let out = Collected()
    let err = Collected()
    drain(outPipe[0], into: out)
    drain(errPipe[0], into: err)

    // Waits for the child to end without reaping it, so its pid, and so its group id, stays reserved
    // until the group has been swept below.
    let ended = DispatchSemaphore(value: 0)
    let child = pid
    Thread.detachNewThread {
      var info = siginfo_t()
      while waitid(P_PID, id_t(child), &info, WEXITED | WNOWAIT) != 0 && errno == EINTR {}
      ended.signal()
    }

    var timedOut = false
    if ended.wait(timeout: .now() + seconds(timeout)) == .timedOut {
      timedOut = true
      killpg(pid, SIGTERM)
      if ended.wait(timeout: .now() + seconds(grace)) == .timedOut {
        killpg(pid, SIGKILL)
        ended.wait()
      }
    }
    // Whatever the child left running in its group goes with it, on every path.
    killpg(pid, SIGKILL)
    var status: Int32 = 0
    var reaped: pid_t
    repeat { reaped = waitpid(pid, &status, 0) } while reaped < 0 && errno == EINTR
    let reapError = reaped < 0 ? String(cString: strerror(errno)) : nil

    // A process that left the group can hold the pipes open; its output is not waited for.
    _ = out.done.wait(timeout: .now() + seconds(grace))
    _ = err.done.wait(timeout: .now() + seconds(grace))

    if timedOut { return .timedOut }
    // Without its status the run is not known to have succeeded, so it is never reported as exit 0.
    if let reapError {
      return .exited(code: -1, stdout: out.text, stderr: err.text + "\n\(unreadStatusPrefix)\(reapError)")
    }
    let signal = status & 0x7f
    let code = signal == 0 ? (status >> 8) & 0xff : 128 + signal
    return .exited(code: code, stdout: out.text, stderr: err.text)
  }
}

/// The disk, as the reader needs it.
public struct DiskFileStore: FileStore {
  /// runs.log is cut to its newer half once it passes this size.
  public static let runsLogLimit = 1_000_000

  public init() {}

  public func read(_ path: String) throws -> Data? {
    do {
      return try Data(contentsOf: URL(fileURLWithPath: path))
    } catch CocoaError.fileReadNoSuchFile, CocoaError.fileNoSuchFile {
      return nil
    }
  }

  public func exists(_ path: String) -> Bool {
    var folder: ObjCBool = false
    return FileManager.default.fileExists(atPath: path, isDirectory: &folder) && !folder.boolValue
  }

  public func append(_ line: String, to path: String) throws {
    let url = URL(fileURLWithPath: path)
    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    var text = (try read(path)).map { String(decoding: $0, as: UTF8.self) } ?? ""
    text += line + "\n"
    if text.utf8.count > Self.runsLogLimit {
      let lines = text.split(separator: "\n", omittingEmptySubsequences: true)
      text = lines.suffix(lines.count / 2).joined(separator: "\n") + "\n"
    }
    try Data(text.utf8).write(to: url, options: .atomic)
  }

  public func write(_ data: Data, to path: String) throws {
    let url = URL(fileURLWithPath: path)
    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try data.write(to: url, options: .atomic)
  }
}

public struct SystemWallClock: WallClock {
  public init() {}
  public func nowMs() -> Int64 { Int64((Date().timeIntervalSince1970 * 1000).rounded()) }
}

/// The system's uptime clock, which does not move while the Mac is asleep.
public struct SystemAwakeClock: AwakeClock {
  public init() {}
  public func awakeMs() -> Int64 { Int64(clock_gettime_nsec_np(CLOCK_UPTIME_RAW) / 1_000_000) }
}
