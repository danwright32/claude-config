import Foundation

// Sends what `decideNotices` decides: it keeps the memory between decisions, writes the record that
// survives a restart, and hands each notice to the system once.

/// A clock that stops while the Mac is asleep.
public protocol AwakeClock: Sendable {
  func awakeMs() -> Int64
}

public protocol NoticeSending: Sendable {
  /// Whether the person lets the app notify. The system asks them the first time this is called.
  func mayNotify() async throws -> Bool
  func show(_ notice: Notice) async throws
  /// Takes back a notice shown earlier, from the screen and from Notification Center. It asks the
  /// person nothing, and a notice that is no longer there is not an error.
  func withdraw(_ problem: NoticeProblem) async
}

public actor Notifier {
  /// What the app hands over, considered in the order it was handed over.
  private enum Offered: Sendable {
    case facts(NoticeFacts)
    case interacted
  }

  private let sender: any NoticeSending
  private let files: any FileStore
  private let path: String
  private let zone: TimeZone
  private let log: @Sendable (String) -> Void
  /// Told the alert that another account can be used each time it is decided, and nil when it is
  /// not up.
  private let onAlert: @Sendable (UsableAlert?) -> Void
  private let offered: AsyncStream<Offered>
  private let feed: AsyncStream<Offered>.Continuation
  private(set) var memory: NoticeMemory
  /// The record as the file holds it, or nil when the file is another version's and is never written.
  private var written: NoticeRecord?
  /// Why nothing more is shown in this run of the app, once notifications were refused, could not be
  /// asked about, or a notice could not be shown.
  private var silenced: String?
  private var lastWriteProblem: String?
  /// The question asked when the notifier started, and nil until it starts.
  private(set) var askingAtStart: Task<Void, Never>?

  public static func toStandardError(_ line: String) {
    FileHandle.standardError.write(Data("account limits: \(line)\n".utf8))
  }

  public init(
    sender: any NoticeSending, files: any FileStore, path: String, zone: TimeZone,
    log: @escaping @Sendable (String) -> Void = Notifier.toStandardError,
    onAlert: @escaping @Sendable (UsableAlert?) -> Void = { _ in }
  ) {
    self.sender = sender
    self.files = files
    self.path = path
    self.zone = zone
    self.log = log
    self.onAlert = onAlert
    (offered, feed) = AsyncStream.makeStream(of: Offered.self)
    switch NoticeRecord.load(files: files, path: path) {
    case .record(let record):
      memory = NoticeMemory(kept: record)
      written = record
    case .anotherVersion(let version):
      memory = NoticeMemory()
      written = nil
      log("\(path) is in version \(version), which this app does not read, so it is left as it is and what this run notifies is not kept")
    case .unreadable(let why):
      // Nothing in it can be used, so the first change replaces it.
      memory = NoticeMemory()
      written = NoticeRecord()
      log("\(path) could not be read (\(why)), so a notification already sent may be sent once more")
    }
  }

  /// Hands over facts to be considered in the order they were offered, without waiting.
  public nonisolated func offer(_ facts: NoticeFacts) {
    feed.yield(.facts(facts))
  }

  /// Says the person did something to the menu bar item, the list or the alert's notification,
  /// without waiting. It is taken in its turn among the facts offered.
  public nonisolated func interacted() {
    feed.yield(.interacted)
  }

  /// Asks whether the person lets the app notify, then considers each thing handed over in turn,
  /// until its task is canceled. The question is asked at the start, before any notice is due, so
  /// macOS lists the app in its notification settings from its first run; it sends nothing itself.
  /// Deciding does not wait for the answer, because the person may leave the question unanswered,
  /// until a notice falls due: that notice waits for the answer, and so does what is offered after it.
  public func run() async {
    let asking = Task { await askAtStart() }
    askingAtStart = asking
    defer { asking.cancel() }
    for await offer in offered {
      switch offer {
      case .facts(let facts): await consider(facts)
      case .interacted: await personInteracted()
      }
    }
  }

  private func askAtStart() async {
    // A question ended by the app quitting says nothing about whether the person allows notices.
    guard let why = await whyNotAllowed(), !Task.isCancelled else { return }
    silence(why)
  }

  /// Nil when the person lets the app notify, and otherwise what to say about it.
  private func whyNotAllowed() async -> String? {
    do {
      if try await sender.mayNotify() { return nil }
      return "notifications are not allowed for this app, so none is sent until it starts again; the list still says the problem"
    } catch {
      return "could not ask whether notifications are allowed (\(error.localizedDescription)), so none is sent until the app starts again"
    }
  }

  /// Decides from `facts` and shows what is due. A notice is written to the record before it is
  /// shown, so a crash between the two loses one notice and never sends one twice. A notice that could
  /// not be shown is taken out of the record again, and nothing more is tried in this run.
  public func consider(_ facts: NoticeFacts) async {
    let decided = decideNotices(facts, memory, zone: zone)
    // Set before the first suspension, so a call arriving while the person is being asked finds the
    // notice already decided.
    memory = decided.memory
    onAlert(decided.usable)
    var notShown: [Notice] = []
    if silenced != nil {
      notShown = decided.send
    } else if !decided.send.isEmpty {
      keep()
      notShown = await show(decided.send)
    }
    for notice in notShown { memory = memory.forgetting(notice) }
    keep()
    for problem in decided.withdraw { await sender.withdraw(problem) }
  }

  /// Ends the alert that another account can be used, if it is up, and takes its notice back.
  public func personInteracted() async {
    let decided = endedByPerson(memory)
    guard decided.memory != memory else { return }
    memory = decided.memory
    onAlert(decided.usable)
    keep()
    for problem in decided.withdraw { await sender.withdraw(problem) }
  }

  /// Shows each notice, and returns those that were not shown.
  private func show(_ notices: [Notice]) async -> [Notice] {
    // The start's question is waited for rather than asked a second time alongside it, and once it is
    // answered the question is asked again, since the answer can change while the app runs.
    await askingAtStart?.value
    if silenced != nil { return notices }
    if let why = await whyNotAllowed() {
      silence(why)
      return notices
    }
    for (index, notice) in notices.enumerated() {
      do {
        try await sender.show(notice)
      } catch {
        silence("could not show the notification \"\(notice.title)\" (\(error.localizedDescription)), so none is sent until the app starts again")
        return Array(notices[index...])
      }
    }
    return []
  }

  private func silence(_ why: String) {
    silenced = why
    log(why)
  }

  private func keep() {
    guard let written, written != memory.kept else { return }
    do {
      try files.write(JSONEncoder().encode(memory.kept), to: path)
      self.written = memory.kept
      lastWriteProblem = nil
    } catch {
      let why = "could not write \(path): \(error.localizedDescription)"
      if why != lastWriteProblem { log(why) }
      lastWriteProblem = why
    }
  }
}
