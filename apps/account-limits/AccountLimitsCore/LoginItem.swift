import Foundation

// Whether the app starts at login. The installed copy adds itself to macOS Login Items once, the
// first time it runs, and never again by its own choice, so once the person switches it off in
// System Settings it stays off. Only the copy in /Applications built as Release ever asks the system;
// a Debug build, any other copy and the tests never do. The system's service is behind
// LoginItemService: the tests use a fake, and the real one (SMAppService.mainApp) lives only in the
// app target.
//
// Two files in the app's folder hold what happened. login-item-added.json says the app has added
// itself once; it is written only after the system has the item, and the app never removes it.
// login-item.log gets one line per launch, which tools/build-account-limits.sh reads back.

/// What the system says of the app as a login item (SMAppService.Status).
public enum LoginItemStatus: Equatable, Sendable {
  case enabled
  /// Registered, and the person must act in System Settings before it runs. Apple does not say in so
  /// many words that a switched off item reads this, so nothing here depends on it.
  case requiresApproval
  case notRegistered
  case notFound
  /// A status this app was built without knowing, by its raw value.
  case unrecognized(Int)

  public var name: String {
    switch self {
    case .enabled: return "enabled"
    case .requiresApproval: return "requiresApproval"
    case .notRegistered: return "notRegistered"
    case .notFound: return "notFound"
    case .unrecognized(let raw): return "unrecognized(\(raw))"
    }
  }

  /// The system has the item, switched on or off.
  var systemHasIt: Bool { self == .enabled || self == .requiresApproval }
}

public protocol LoginItemService: Sendable {
  var status: LoginItemStatus { get }
  /// Adds the app to Login Items. Throws when the system refuses, with why.
  func register() throws
}

/// Which copy of the app this is, as far as Login Items are concerned.
public enum LoginItemCopy: Equatable, Sendable {
  case installed
  /// A build whose Info.plist does not say Release (AccountLimitsRunsLookups YES), wherever it runs.
  case debugBuild
  /// A Release copy running from this path, which is not the installed one.
  case elsewhere(String)

  public static let installedPath = "/Applications/AccountLimits.app"

  public init(bundlePath: String, info: BuildInfo) {
    guard info.runsLookups else { self = .debugBuild; return }
    var path = bundlePath
    while path.count > 1 && path.hasSuffix("/") { path.removeLast() }
    self = path == Self.installedPath ? .installed : .elsewhere(bundlePath)
  }
}

public enum LoginItemDecision: String, Equatable, Sendable {
  /// Ask the system to add the app.
  case add
  /// The system already has the item (an earlier launch added it and stopped before recording so,
  /// or another launch added it), so only the record is written: adding again would fail.
  case record
  case leave
}

/// What the installed copy does about its login item at launch.
public func decideLoginItem(added: Bool, status: LoginItemStatus) -> LoginItemDecision {
  if added { return .leave }
  switch status {
  case .notRegistered, .notFound: return .add
  case .enabled, .requiresApproval: return .record
  case .unrecognized: return .leave
  }
}

public struct LoginItemResult: Equatable, Sendable {
  /// Nil when the copy is not the installed one, and the system was never asked.
  public var decision: LoginItemDecision?
  /// The status after acting; nil when the system was never asked.
  public var status: LoginItemStatus?
  /// True or false when known; nil when the system gave a status the app does not know.
  public var startsAtLogin: Bool?
  /// Why the add, or writing its record, failed.
  public var error: String?
  /// One line for a person: "yes", or "no, " or "unknown, " and why. It never holds a double quote,
  /// a backslash or a line break, so the build script can take it out of the log line by text.
  public var says: String
  /// Why the log line could not be written, which the app then writes to standard error.
  public var logError: String?
}

/// Decides and acts on the login item for one launch, then appends one line to login-item.log.
public func settleLoginItem(copy: LoginItemCopy, service: any LoginItemService, files: any FileStore, paths: AppPaths, pid: Int32, now: Int64) -> LoginItemResult {
  var result: LoginItemResult
  switch copy {
  case .debugBuild:
    result = LoginItemResult(startsAtLogin: false, says: "no, a debug build never adds itself to Login Items")
  case .elsewhere(let path):
    result = LoginItemResult(startsAtLogin: false, says: "no, this copy runs from \(path), and only the copy in \(LoginItemCopy.installedPath) adds itself to Login Items")
  case .installed:
    result = settleInstalled(service: service, files: files, paths: paths, now: now)
  }
  result.says = plainLine(result.says)
  do {
    try files.append(logLine(result, pid: pid, at: now), to: paths.loginItemLog)
  } catch {
    result.logError = "could not write \(paths.loginItemLog): \(error.localizedDescription)"
  }
  return result
}

private func settleInstalled(service: any LoginItemService, files: any FileStore, paths: AppPaths, now: Int64) -> LoginItemResult {
  let added = files.exists(paths.loginItemAdded)
  let decision = decideLoginItem(added: added, status: service.status)
  var error: String?
  var addedNow = false
  if decision == .add {
    do {
      try service.register()
      addedNow = true
    } catch let failure {
      error = failure.localizedDescription
    }
  }
  let after = service.status
  // A failed add still leaves the item in place when another launch added it first.
  if decision == .record || (decision == .add && (addedNow || after.systemHasIt)) {
    let record = (try? JSONSerialization.data(withJSONObject: ["addedAt": now], options: [.sortedKeys])) ?? Data()
    do {
      try files.write(record, to: paths.loginItemAdded)
    } catch let failure {
      let why = "the record at \(paths.loginItemAdded) could not be written: \(failure.localizedDescription)"
      error = error.map { $0 + "; " + why } ?? why
    }
  }

  var result = LoginItemResult(decision: decision, status: after, error: error, says: "")
  let addFailed = decision == .add && !addedNow && !after.systemHasIt
  switch after {
  case .enabled:
    result.startsAtLogin = true
    result.says = addedNow ? "yes, it added itself to Login Items on this launch" : "yes"
  case .requiresApproval:
    result.startsAtLogin = false
    result.says = "no, macOS says it waits to be allowed under Login Items in System Settings, and the app leaves that to you"
  case .notRegistered, .notFound:
    result.startsAtLogin = false
    if addFailed {
      result.says = "no, adding it to Login Items failed (\(error ?? "no reason given")), and the next launch tries again"
    } else {
      result.says = "no, macOS reads it as \(after.name); the app added itself to Login Items once and does not add itself again"
    }
  case .unrecognized(let raw):
    result.startsAtLogin = nil
    if addedNow {
      result.says = "unknown, it added itself to Login Items on this launch, and macOS then gave a status this app does not know (\(raw))"
    } else if added {
      result.says = "unknown, macOS gave a status this app does not know (\(raw))"
    } else {
      result.says = "unknown, macOS gave a status this app does not know (\(raw)), so it added nothing, and the next launch looks again"
    }
  }
  return result
}

private func plainLine(_ text: String) -> String {
  text.replacingOccurrences(of: "\"", with: "'")
    .replacingOccurrences(of: "\\", with: "/")
    .components(separatedBy: .newlines).joined(separator: " ")
}

/// One line of login-item.log. Keys are sorted and slashes left as they are, so "pid" is followed by
/// a comma and "says" is quoted plainly, which tools/build-account-limits.sh relies on.
private func logLine(_ result: LoginItemResult, pid: Int32, at: Int64) -> String {
  var object: [String: Any] = ["at": at, "pid": Int(pid), "says": result.says]
  if let decision = result.decision { object["decision"] = decision.rawValue }
  if let status = result.status { object["status"] = status.name }
  if let starts = result.startsAtLogin { object["startsAtLogin"] = starts }
  if let error = result.error { object["error"] = error }
  let data = (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes])) ?? Data()
  return String(decoding: data, as: UTF8.self)
}

extension AppPaths {
  /// Written once the app has added itself to Login Items; never removed by the app.
  public var loginItemAdded: String { folder + "/login-item-added.json" }
  /// One line per launch: what the app decided about its login item, and why.
  public var loginItemLog: String { folder + "/login-item.log" }
}
