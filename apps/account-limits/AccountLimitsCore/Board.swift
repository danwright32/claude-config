import Foundation

// board.json as the helper writes it (BoardFileV1 in payload/mods/account-room/bin/board-core.ts).
// Every string a row carries is already formatted by the helper; the app draws, it decides nothing.
// The helper's own `held` part is not read.

public struct BoardProblem: Equatable, Sendable, Decodable {
  public let kind: String
  public let why: String
  public let mac: String?
}

/// One limit window of a row. `window` stays a string, so a window a newer helper adds still decodes.
public struct BoardCell: Equatable, Sendable, Decodable {
  public let window: String
  public let used: Double?
  public let resetsAt: Int64?
  public let readAt: Int64?
}

public struct BoardRow: Equatable, Sendable, Decodable {
  public let key: String
  public let name: String
  public let room: Double?
  public let inUse: Bool
  public let useFirst: Bool
  public let atLimit: Bool
  public let neverRead: Bool
  public let stale: Bool
  public let notReadSince: Int64?
  public let cells: [BoardCell]
}

/// The board at one instant; `entries` holds the board now and at each later instant it changes by
/// time alone, the last saying the tile is not updating.
public struct Board: Equatable, Sendable, Decodable {
  public let at: Int64
  public let notUpdating: Bool
  public let rows: [BoardRow]
}

/// Times are milliseconds since 1970, as the helper writes them.
public struct BoardFile: Equatable, Sendable, Decodable {
  public let v: Int
  public let builtAt: Int64
  public let lastGoodReadAt: Int64?
  public let inUse: String?
  public let problems: [BoardProblem]
  public let entries: [Board]
}

public enum BoardRead: Equatable, Sendable {
  /// No board.json yet.
  case missing
  case board(BoardFile)
  /// A board in a version this app does not read, so it must not be guessed at.
  case unknownVersion(Int)
  case unreadable(String)
}

public enum BoardDecoder {
  /// The one board version this app reads, and asks the helper for.
  public static let version = 1

  private struct VersionProbe: Decodable { let v: Int }

  public static func read(_ data: Data?) -> BoardRead {
    guard let data else { return .missing }
    let decoder = JSONDecoder()
    let probe: VersionProbe
    do {
      probe = try decoder.decode(VersionProbe.self, from: data)
    } catch {
      return .unreadable(describe(error))
    }
    guard probe.v == version else { return .unknownVersion(probe.v) }
    do {
      let file = try decoder.decode(BoardFile.self, from: data)
      guard !file.entries.isEmpty else { return .unreadable("it holds no board entries") }
      return .board(file)
    } catch {
      return .unreadable(describe(error))
    }
  }

  static func describe(_ error: Error) -> String {
    func path(_ keys: [CodingKey]) -> String {
      keys.isEmpty ? "the file" : keys.map { $0.intValue.map { "[\($0)]" } ?? $0.stringValue }.joined(separator: ".")
    }
    switch error as? DecodingError {
    case .keyNotFound(let key, let context)?:
      return "\(path(context.codingPath + [key])) is missing"
    case .typeMismatch(_, let context)?, .valueNotFound(_, let context)?:
      return "\(path(context.codingPath)) does not hold what a board holds there"
    case .dataCorrupted(let context)?:
      return context.codingPath.isEmpty ? "it is not JSON" : "\(path(context.codingPath)) is not valid"
    default:
      return error.localizedDescription
    }
  }
}
