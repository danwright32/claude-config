import Foundation

/// Whether the app's code on disk has moved on since this app was built.
public enum CodeCheck: Equatable, Sendable {
  case current
  case behind
  /// Not known, and why; never read as current.
  case unknown(String)

  /// The folder whose commits make the app behind. The helper's code is read fresh on every run.
  public static let appFolder = "apps/account-limits"

  /// Asks git, by the path the install recorded, for commits to the app's folder after the one this
  /// app carries.
  public static func check(builtCommit: String?, install: InstallRecord?, runner: any ProcessRunning) async -> CodeCheck {
    guard let commit = builtCommit else { return .unknown("this build carries no commit") }
    guard let install else { return .unknown("there is no install record, so the code on disk is not known") }
    let spec = ProcessSpec(
      executable: install.git,
      arguments: ["-C", install.checkout, "log", "--format=%H", "\(commit)..HEAD", "--", appFolder],
      environment: ["PATH": "/usr/bin:/bin"]
    )
    switch await runner.run(spec, timeout: .seconds(20)) {
    case .exited(0, let out, _):
      return out.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? .current : .behind
    case .exited(let code, _, let err):
      let said = err.trimmingCharacters(in: .whitespacesAndNewlines)
      return .unknown(said.isEmpty ? "git failed with exit code \(code) and said nothing" : "git said: \(said)")
    case .couldNotStart(let why):
      return .unknown("git could not start: \(why)")
    case .timedOut:
      return .unknown("git timed out")
    }
  }
}

/// What the build put in the app's Info.plist.
public struct BuildInfo: Equatable, Sendable {
  /// The full commit the app was built from, or nil for a build that carries none.
  public let commit: String?
  /// YES only in a Release build. The app runs no lookup yet; the code that adds lookups must start
  /// them only when this is true.
  public let runsLookups: Bool
  public let bundleID: String?

  public init(infoDictionary: [String: Any]) {
    let commit = infoDictionary["AccountLimitsCommit"] as? String ?? ""
    // Only a full hex commit: anything else would reach git's arguments as something other than a commit.
    self.commit = commit.count == 40 && commit.allSatisfy { "0123456789abcdef".contains($0) } ? commit : nil
    runsLookups = (infoDictionary["AccountLimitsRunsLookups"] as? String) == "YES"
    bundleID = infoDictionary["CFBundleIdentifier"] as? String
  }
}

/// running.json, written by the app at launch so tools/build-account-limits.sh can read back which
/// commit the running process carries. Keys are sorted and the text compact, which that script's
/// reader relies on.
public struct RunningRecord: Equatable, Sendable {
  public let pid: Int32
  public let commit: String?
  public let startedAt: Int64

  public init(pid: Int32, commit: String?, startedAt: Int64) {
    self.pid = pid
    self.commit = commit
    self.startedAt = startedAt
  }

  public func encoded() -> Data {
    let object: [String: Any] = ["pid": Int(pid), "commit": commit ?? "unknown", "startedAt": startedAt]
    return (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])) ?? Data()
  }
}
