import Foundation

// What the app shows, changed only by `reduce`. The views send events and draw the state; they hold
// no rule of their own.

public enum Content: Equatable, Sendable {
  /// No board has been read yet.
  case loading
  /// A board was read and it holds no account.
  case noAccounts
  case board(BoardFile)
}

public enum AppEvent: Equatable, Sendable {
  /// The app started, at this time.
  case started(at: Int64)
  case boardRead(BoardRead)
  case readerFinished(RunRecord)
  case codeChecked(CodeCheck)
}

public struct AppState: Equatable, Sendable {
  /// When the app started, from which the starting up line counts.
  public fileprivate(set) var startedAt: Int64?
  /// The last board read whole. A board that cannot be used never replaces it.
  public fileprivate(set) var board: BoardFile?
  /// Why the last board.json could not be used, while the board above is still shown.
  public fileprivate(set) var boardProblem: String?
  /// Why the reader could not start, until a run writes a board again.
  public fileprivate(set) var couldNotStart: String?
  /// When the first of the runs that could not start began.
  public fileprivate(set) var couldNotStartSince: Int64?
  public fileprivate(set) var lastRun: RunRecord?
  public fileprivate(set) var code: CodeCheck?

  public init() {}

  public var content: Content {
    guard let board else { return .loading }
    return board.entries.allSatisfy { $0.rows.isEmpty } ? .noAccounts : .board(board)
  }
}

/// The helper's exit codes for a refusal before anything was read (bin/board.ts): arguments it
/// cannot use, a node that cannot run TypeScript, a test runner. Each one fails the same way on every
/// later start until something changes, so each is the reader not starting.
public let helperRefusalCodes: Set<Int32> = [2, 4, 5]
/// The helper's exit codes for a run that wrote the board, with or without problems recorded in it.
public let helperWroteCodes: Set<Int32> = [0, 3]

public func reduce(_ state: AppState, _ event: AppEvent) -> AppState {
  var s = state
  switch event {
  case .started(let at):
    s.startedAt = at
  case .boardRead(.board(let file)):
    s.board = file
    s.boardProblem = nil
  case .boardRead(.missing):
    if s.board != nil { s.boardProblem = "board.json is missing" }
  case .boardRead(.unknownVersion(let v)):
    s.boardProblem = "board.json is in version \(v), which this app does not read"
  case .boardRead(.unreadable(let why)):
    s.boardProblem = "board.json could not be read: \(why)"
  case .readerFinished(let record):
    s.lastRun = record
    switch record.outcome {
    case .couldNotStart(let why):
      s.couldNotStart = why
      s.couldNotStartSince = state.couldNotStartSince ?? record.startedAt
    case .exited(let code, _, let stderr) where helperRefusalCodes.contains(code):
      s.couldNotStart = refusalReason(code: code, stderr: stderr)
      s.couldNotStartSince = state.couldNotStartSince ?? record.startedAt
    case .exited(let code, _, _) where helperWroteCodes.contains(code):
      s.couldNotStart = nil
      s.couldNotStartSince = nil
    case .exited, .timedOut:
      break
    }
  case .codeChecked(let check):
    s.code = check
  }
  return s
}

private func refusalReason(code: Int32, stderr: String) -> String {
  let kept = KeptErrorOutput(stderr)
  if let reason = kept.lastHelperMessage, !reason.isEmpty { return reason }
  let silent = "it refused to run, with exit code \(code) and no message"
  return kept.notKeptSentence.map { "\(silent) (\($0))" } ?? silent
}
