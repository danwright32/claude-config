import Foundation

// The full list as its view draws it: every word, row and gauge is decided here from AppState and
// the time, and the view decides nothing.

public struct RowModel: Equatable, Sendable, Identifiable {
  /// The account's key on the board.
  public let id: String
  public let name: String
  public let inUse: Bool
  /// Not read for so long that its name is greyed.
  public let stale: Bool
  public let words: RowWords
  /// One per limit column.
  public let gauges: [Gauge]

  /// The row as a screen reader says it.
  public var spoken: String {
    var parts = [name]
    if !words.text.isEmpty { parts.append(words.text) }
    for (column, gauge) in zip(limitColumns, gauges) {
      switch gauge {
      case .figure(let text, _, _): parts.append("\(column.spoken) \(text) percent used")
      // "Yet" would promise a figure for a stale account, which nothing is reading.
      case .noFigure: parts.append("\(column.spoken) \(stale ? "no figure" : "no figure yet")")
      case .noSuchLimit: break
      }
    }
    return parts.joined(separator: ", ")
  }
}

/// The box at the top of the list for something that stops the limits being read.
public struct ProblemBox: Equatable, Sendable {
  public let title: String
  public let body: String
}

public enum ListBody: Equatable, Sendable {
  /// Placeholder rows in the shape of real ones, and the line that counts the seconds.
  case skeleton(rows: Int, foot: String)
  case empty(title: String, text: String)
  case rows([RowModel])
  /// Nothing to show under a problem box: no board was ever read.
  case nothing
}

public struct ListModel: Equatable, Sendable {
  public let heading: String
  /// The limit columns' labels; none when there are no accounts.
  public let columns: [String]
  public let box: ProblemBox?
  public let body: ListBody
  /// The quiet line at the foot.
  public let footNote: String?
  /// How far each of the menu bar item's three gauges fills.
  public let menuBar: [Double]
}

public enum ListWords {
  public static let heading = "Claude limits, % used"
  public static let headingAlone = "Claude limits"
  public static let noAccountsTitle = "No accounts yet"
  public static let noAccountsText = "An account shows up here once Claude Code has been used with it on either Mac."
  public static let behind = "This app is older than its code. Ask a Claude Code session to rebuild it."
  public static let skeletonRows = 3

  /// The starting up line. The seconds show the app is still working on it.
  public static func reading(seconds: Int64?) -> String {
    seconds.map { "reading your accounts, \(max(0, $0)) s" } ?? "reading your accounts"
  }

  public static func cannotReadTitle(since: String?) -> String {
    since.map { "Cannot read limits since \($0)." } ?? "Cannot read limits."
  }

  public static func didNotStart(_ why: String) -> String {
    "The reader did not start: \(sentenceEnd(why)) Ask a Claude Code session to run the account limits install again."
  }

  static let checkTheApp = "Ask a Claude Code session to check the account limits app."

  /// A reason as the end of a sentence, with one full stop however it arrived.
  static func sentenceEnd(_ reason: String) -> String {
    var text = reason.trimmingCharacters(in: .whitespacesAndNewlines)
    while text.hasSuffix(".") { text.removeLast() }
    return text + "."
  }
}

/// The board to draw now: the last entry whose time has come, or the first when none has.
public func currentBoard(_ file: BoardFile, now: Int64) -> Board? {
  file.entries.last { $0.at <= now } ?? file.entries.first
}

public func listModel(_ state: AppState, now: Int64, zone: TimeZone) -> ListModel {
  let when = WhenWords(zone: zone, now: now)
  let board = state.board.flatMap { currentBoard($0, now: now) }
  let rows = board?.rows ?? []
  let box = problemBox(state, showing: board, when: when)
  let body: ListBody
  switch state.content {
  case .loading:
    body = box == nil
      ? .skeleton(rows: ListWords.skeletonRows, foot: ListWords.reading(seconds: state.startedAt.map { (now - $0) / 1000 }))
      : .nothing
  case .noAccounts:
    body = .empty(title: ListWords.noAccountsTitle, text: ListWords.noAccountsText)
  case .board:
    body = .rows(rows.map { row in
      RowModel(id: row.key, name: row.name, inUse: row.inUse, stale: row.stale, words: rowWords(for: row, now: now, zone: zone), gauges: gauges(for: row))
    })
  }
  let alone = state.content == .noAccounts
  return ListModel(
    heading: alone ? ListWords.headingAlone : ListWords.heading,
    columns: alone ? [] : limitColumns.map(\.label),
    box: box,
    body: body,
    footNote: state.code == .behind ? ListWords.behind : nil,
    menuBar: menuBarFractions(rows))
}

/// The box is drawn for a reader that cannot start, which fails the same way on every later start,
/// and for a failure of another kind only once it has left nothing current to show: no board at all,
/// or a board so old the helper marked it as not updating. One failed run between two good ones
/// draws no box.
private func problemBox(_ state: AppState, showing board: Board?, when: WhenWords) -> ProblemBox? {
  guard let failure = readerFailure(state), failure.onEveryStart || board == nil || board?.notUpdating == true else { return nil }
  return ProblemBox(title: ListWords.cannotReadTitle(since: failure.since.map(when.time)), body: failure.body)
}

/// What is stopping this Mac's reader, from its own runs and the board it wrote. The box and the
/// notification both say `body` and count from `since`, so the two never tell it differently.
public struct ReaderFailure: Equatable, Sendable {
  /// When the limits stopped being read, where that is known.
  public let since: Int64?
  public let body: String
  /// The reader cannot start, which fails the same way on every later start.
  public let onEveryStart: Bool
}

public func readerFailure(_ state: AppState) -> ReaderFailure? {
  if let why = state.couldNotStart {
    return ReaderFailure(since: state.couldNotStartSince, body: ListWords.didNotStart(why), onEveryStart: true)
  }
  guard let reason = failure(state) else { return nil }
  return ReaderFailure(since: state.board?.builtAt ?? state.startedAt, body: "\(reason) \(ListWords.checkTheApp)", onEveryStart: false)
}

private func failure(_ state: AppState) -> String? {
  if let problem = state.boardProblem { return "The reader's figures could not be used: \(ListWords.sentenceEnd(problem))" }
  switch state.lastRun?.outcome {
  case .timedOut?: return "The reader ran out of time and was stopped."
  case .exited(let code, _, _)? where !helperWroteCodes.contains(code): return "The reader stopped with exit code \(code)."
  default: return nil
  }
}
