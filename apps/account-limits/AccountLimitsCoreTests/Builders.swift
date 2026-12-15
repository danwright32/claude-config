import Foundation
@testable import AccountLimitsCore

/// Times for the tests, in one named zone so a clock time in a test reads as the row will write it.
enum At {
  static let zone = TimeZone(identifier: "America/New_York")!

  /// "2026-11-30 15:12" in `zone`, as milliseconds since 1970.
  static func ms(_ text: String, in zone: TimeZone = zone) -> Int64 {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.timeZone = zone
    formatter.dateFormat = "yyyy-MM-dd HH:mm"
    guard let date = formatter.date(from: text) else { preconditionFailure("\(text) is not a time") }
    return Int64(date.timeIntervalSince1970 * 1000)
  }

  /// A Monday afternoon.
  static let now = ms("2026-11-30 15:12")
}

func cell(_ window: String, _ used: Double?, resetsAt: Int64? = nil, readAt: Int64? = nil) -> BoardCell {
  BoardCell(window: window, used: used, resetsAt: resetsAt, readAt: readAt)
}

func row(
  _ name: String, inUse: Bool = false, useFirst: Bool = false, atLimit: Bool = false, neverRead: Bool = false,
  stale: Bool = false, notReadSince: Int64? = nil, cells: [BoardCell]
) -> BoardRow {
  BoardRow(
    key: "key-\(name)", name: name, room: nil, inUse: inUse, useFirst: useFirst, atLimit: atLimit, neverRead: neverRead,
    stale: stale, notReadSince: notReadSince, cells: cells)
}

/// A board file built at `builtAt` whose one entry holds `rows`, followed by `later` entries.
func boardFile(_ rows: [BoardRow], builtAt: Int64 = At.now, later: [Board] = []) -> BoardFile {
  BoardFile(
    v: 1, builtAt: builtAt, lastGoodReadAt: builtAt, inUse: rows.first(where: \.inUse)?.key, problems: [],
    entries: [Board(at: builtAt, notUpdating: false, rows: rows)] + later)
}

func finished(_ outcome: RunOutcome, at startedAt: Int64 = At.now) -> AppEvent {
  .readerFinished(RunRecord(startedAt: startedAt, finishedAt: startedAt + 1_000, outcome: outcome))
}
