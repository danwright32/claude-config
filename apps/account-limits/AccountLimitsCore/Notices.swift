import Foundation

// The app's notifications. Which are sent, when, and in what words is decided here by one function,
// `decideNotices`, from facts handed to it and what it remembers. It reads no clock, no file and
// nothing of the system. The one thing here that reads a file is `NoticeRecord.load`, which reads the
// kept record through a `FileStore`.

/// What a notification is about. A problem is told once, and again only after it cleared and came
/// back. An account that is not live is told once and never again.
public enum NoticeProblem: Hashable, Sendable {
  /// A live account's sign in has run out.
  case signIn(account: String)
  /// An account that appeared after the app was installed is not live.
  case notLive(account: String)
  /// This Mac's reader has failed for over an hour while the Mac was awake.
  case reader
  /// Lookups have stopped themselves.
  case lookupsStopped
  /// Nothing to fix: the account in use is at a limit and another account can be used. It is told
  /// once each time that alert comes up, and taken back when the alert ends.
  case usable

  static let signInPrefix = "signin:"

  /// The problem's name in the kept record, and the notification's identifier.
  public var id: String {
    switch self {
    case .signIn(let account): "\(Self.signInPrefix)\(account)"
    case .notLive(let account): "notlive:\(account)"
    case .reader: "reader"
    case .lookupsStopped: "lookups"
    case .usable: "usable"
    }
  }
}

public struct Notice: Equatable, Sendable {
  public let problem: NoticeProblem
  public let title: String
  public let body: String

  public init(problem: NoticeProblem, title: String, body: String) {
    self.problem = problem
    self.title = title
    self.body = body
  }
}

public enum NoticeWords {
  public static func signInTitle(_ name: String) -> String { "Sign in again for \(name)" }
  public static let signInBody = "Its sign in ran out, so its limits are no longer read. Open the list and press Sign in."
  public static func notLiveTitle(_ name: String) -> String { "\(name) is not live yet" }
  public static let notLiveBody = "It is read only while you are using it. Open the list and press Go live to have it read every hour."
  public static func notUpdatedTitle(since: String) -> String { "Limits have not updated since \(since)" }
  public static func lookupsStoppedTitle(at: String) -> String { "Lookups stopped at \(at)" }
  public static let lookupsStoppedBody = "One read could not be shown to have sent no message, so none run now. Ask a Claude Code session to check the lookups."
  public static func usableTitle(_ name: String) -> String { "\(name) can be used" }
  public static func usableBody(inUse: String, limit: String, name: String) -> String {
    "\(inUse) is at its \(limit) limit. Switch to \(name) to keep going."
  }
  /// Said in place of "can be used" when the named account's figures are old.
  public static func usableOldTitle(_ name: String) -> String { "\(name) should be usable" }
  public static func usableOldBody(inUse: String, limit: String, name: String, lastRead: String) -> String {
    "\(inUse) is at its \(limit) limit. \(name)'s figures were last read at \(lastRead), so check them after you switch."
  }
}

/// This Mac's reader, judged by its own runs and never by how old the board is.
public enum ReaderHealth: Equatable, Sendable {
  case working
  /// `since` is when the limits stopped being read, where that is known; `body` is the sentence the
  /// full list's box says for the same failure.
  case failing(since: Int64?, body: String)
}

public enum LookupState: Equatable, Sendable {
  /// Read only while in use.
  case notLive
  /// A lookup reads it every hour.
  case live
  /// Live, and its lookup's sign in has run out.
  case signInRanOut
}

public struct AccountFact: Equatable, Sendable {
  /// The account's key on the board.
  public let key: String
  public let name: String
  public let lookup: LookupState

  public init(key: String, name: String, lookup: LookupState) {
    self.key = key
    self.name = name
    self.lookup = lookup
  }
}

public enum LookupsFact: Equatable, Sendable {
  case running
  case stopped(at: Int64)
}

/// What is known as a notification is decided. A fact left nil is not known now, and everything
/// remembered about it is left as it was: nil never reads as the problem having cleared.
public struct NoticeFacts: Equatable, Sendable {
  public var now: Int64
  /// A clock that stops while the Mac is asleep, in milliseconds.
  public var awakeMs: Int64
  /// Nil until a reader run has finished since the app started.
  public var reader: ReaderHealth?
  /// Every account on this Mac's board with its lookup. Nil until a board has been read, so the
  /// accounts of the first board are never taken for new ones.
  public var accounts: [AccountFact]?
  public var lookups: LookupsFact?
  /// The whole board as it is now, hidden accounts included. Nil until a board has been read.
  public var board: Board?
  /// The accounts hidden on this Mac, by key. No notification is about one of them, even while it
  /// is the account in use and so shown.
  public var hidden: Set<String>

  public init(now: Int64, awakeMs: Int64, reader: ReaderHealth? = nil, accounts: [AccountFact]? = nil, lookups: LookupsFact? = nil, board: Board? = nil, hidden: Set<String>) {
    self.now = now
    self.awakeMs = awakeMs
    self.reader = reader
    self.accounts = accounts
    self.lookups = lookups
    self.board = board
    self.hidden = hidden
  }
}

/// What is kept in notices.json, so a restart of the app sends nothing a second time.
public struct NoticeRecord: Codable, Equatable, Sendable {
  public var v: Int
  /// The problems that can clear and come back, for which a notification was sent and which have
  /// not cleared, by `NoticeProblem.id`. An account that is not live is never here: it is told once
  /// ever, and `knownAccounts` is what remembers it.
  public var sent: Set<String>
  /// The accounts that are not new: those of the first sight, and each one since as it was first
  /// seen, which is when it is told if it is not live. Nil until accounts were first known.
  public var knownAccounts: Set<String>?
  /// The alert that another account can be used, while it is up or was ended by the person. A file
  /// written before the app had that alert holds none, and reads as no alert.
  public var usable: UsableKept?

  public static let version = 1

  public init(sent: Set<String> = [], knownAccounts: Set<String>? = nil, usable: UsableKept? = nil) {
    v = Self.version
    self.sent = sent
    self.knownAccounts = knownAccounts
    self.usable = usable
  }

  public enum Load: Equatable, Sendable {
    /// The record in the file, or an empty one when there is no file.
    case record(NoticeRecord)
    /// The file was written by another version of the app, and is left as it is.
    case anotherVersion(Int)
    case unreadable(String)
  }

  public static func load(files: any FileStore, path: String) -> Load {
    let data: Data?
    do {
      data = try files.read(path)
    } catch {
      return .unreadable(error.localizedDescription)
    }
    guard let data else { return .record(NoticeRecord()) }
    struct Version: Decodable { let v: Int }
    do {
      let version = try JSONDecoder().decode(Version.self, from: data).v
      guard version == Self.version else { return .anotherVersion(version) }
      return .record(try JSONDecoder().decode(NoticeRecord.self, from: data))
    } catch {
      return .unreadable(BoardDecoder.describe(error))
    }
  }
}

/// The reader's failures in a row, as seen by this run of the app.
public struct FailingStreak: Equatable, Sendable {
  /// The time awake since the first of them.
  public var awakeMs: Int64
  /// The awake clock when it was last read.
  public var lastAwake: Int64
  /// The wall clock at the first of them.
  public var began: Int64
}

public struct NoticeMemory: Equatable, Sendable {
  public var kept: NoticeRecord
  /// Not kept in the file: a clock that stops in sleep also starts again from nothing at a restart of
  /// the Mac, so its readings mean nothing to a later run.
  public var failing: FailingStreak?

  public init(kept: NoticeRecord = NoticeRecord(), failing: FailingStreak? = nil) {
    self.kept = kept
    self.failing = failing
  }

  /// The memory as if `notice` had never been decided, for one that could not be shown.
  public func forgetting(_ notice: Notice) -> NoticeMemory {
    var memory = self
    memory.kept.sent.remove(notice.problem.id)
    if case .notLive(let account) = notice.problem { memory.kept.knownAccounts?.remove(account) }
    return memory
  }
}

public struct NoticeDecision: Equatable, Sendable {
  public let memory: NoticeMemory
  public let send: [Notice]
  /// The alert that another account can be used, while it is up. Nil also when no board is known.
  public let usable: UsableAlert?
  /// Notices shown earlier that are to be taken back.
  public let withdraw: [NoticeProblem]
}

/// The reader must have failed for longer than this, awake, before its notification.
public let readerFailingLimitMs: Int64 = 60 * 60 * 1000
/// The most awake time one step may add. The reader runs every minute while the Mac is awake, so a
/// longer step is a clock that counted a sleep, and it is not believed.
public let awakeStepLimitMs: Int64 = 5 * 60 * 1000

/// Every notification to send now, and what to remember. A problem that can clear is told once and
/// then stays in `sent` until its fact says it has cleared. An account that is not live is told once
/// ever, as it joins `knownAccounts`. Either way a retry, a restart of the app or the same facts again
/// send nothing more.
public func decideNotices(_ facts: NoticeFacts, _ memory: NoticeMemory, zone: TimeZone) -> NoticeDecision {
  let when = WhenWords(zone: zone, now: facts.now)
  var memory = memory
  var send: [Notice] = []
  /// Sends a notice for `problem` unless it was already told and has not cleared.
  func tell(_ problem: NoticeProblem, title: @autoclosure () -> String, body: String) {
    if memory.kept.sent.insert(problem.id).inserted { send.append(Notice(problem: problem, title: title(), body: body)) }
  }

  if let accounts = facts.accounts {
    // A hidden account is told nothing. A sign in that ran out is not remembered as told, so it is
    // told once the account is shown again if it still stands. An account that is not live is told
    // only as it first arrives, and a hidden account still joins the known accounts, so one that
    // first arrived while hidden is never told as new.
    let told = accounts.filter { !facts.hidden.contains($0.key) }
    let ranOut = told.filter { $0.lookup == .signInRanOut }
    let stillOut = Set(ranOut.map { NoticeProblem.signIn(account: $0.key).id })
    memory.kept.sent = memory.kept.sent.filter { !$0.hasPrefix(NoticeProblem.signInPrefix) || stillOut.contains($0) }
    for account in ranOut {
      tell(.signIn(account: account.key), title: NoticeWords.signInTitle(account.name), body: NoticeWords.signInBody)
    }
    // The accounts of the first sight are the ones that were there before the app, so none is new.
    if let known = memory.kept.knownAccounts {
      for account in told where account.lookup == .notLive && !known.contains(account.key) {
        send.append(Notice(problem: .notLive(account: account.key), title: NoticeWords.notLiveTitle(account.name), body: NoticeWords.notLiveBody))
      }
    }
    memory.kept.knownAccounts = (memory.kept.knownAccounts ?? []).union(accounts.map(\.key))
  }

  switch facts.reader {
  case nil:
    break
  case .working?:
    memory.failing = nil
    memory.kept.sent.remove(NoticeProblem.reader.id)
  case .failing(let since, let body)?:
    var streak = memory.failing ?? FailingStreak(awakeMs: 0, lastAwake: facts.awakeMs, began: facts.now)
    streak.awakeMs += min(max(0, facts.awakeMs - streak.lastAwake), awakeStepLimitMs)
    streak.lastAwake = facts.awakeMs
    memory.failing = streak
    if streak.awakeMs > readerFailingLimitMs {
      tell(.reader, title: NoticeWords.notUpdatedTitle(since: when.time(since ?? streak.began)), body: body)
    }
  }

  switch facts.lookups {
  case nil:
    break
  case .running?:
    memory.kept.sent.remove(NoticeProblem.lookupsStopped.id)
  case .stopped(let at)?:
    tell(.lookupsStopped, title: NoticeWords.lookupsStoppedTitle(at: when.time(at)), body: NoticeWords.lookupsStoppedBody)
  }

  // The alert that another account can be used is in `sent` exactly while it is up and was told, so
  // it is told once each time it comes up, and taken back when it is up no longer.
  var usable: UsableAlert?
  var withdraw: [NoticeProblem] = []
  if let board = facts.board {
    let decided = decideUsableAlert(board: board, hidden: facts.hidden, now: facts.now, zone: zone, remembered: memory.kept.usable)
    memory.kept.usable = decided.remembered
    usable = decided.alert
    if let alert = decided.alert {
      tell(.usable, title: alert.title, body: alert.body)
    } else if memory.kept.sent.remove(NoticeProblem.usable.id) != nil {
      withdraw.append(.usable)
    }
  }
  return NoticeDecision(memory: memory, send: send, usable: usable, withdraw: withdraw)
}

/// The facts the app has today. Nothing yet says whether an account is live or whether lookups have
/// stopped (#3983), so those two are left unknown. The board is the entry of the last board read
/// whose time has come, which is the one the list draws.
public func noticeFacts(_ state: AppState, now: Int64, awakeMs: Int64, hidden: Set<String>) -> NoticeFacts {
  let reader: ReaderHealth?
  if let failure = readerFailure(state) {
    reader = .failing(since: failure.since, body: failure.body)
  } else {
    reader = state.lastRun == nil ? nil : .working
  }
  return NoticeFacts(now: now, awakeMs: awakeMs, reader: reader, board: state.board.flatMap { currentBoard($0, now: now) }, hidden: hidden)
}
