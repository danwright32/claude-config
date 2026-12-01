import Foundation

// The words after an account's name, for every surface that draws a row. A row says one thing from
// one set; nothing else may be written there. The board carries flags and times, never words, so the
// words are chosen here, and the flags are trusted as the helper set them.

public enum WordsTone: Equatable, Sendable {
  case plain
  /// The account to use first.
  case useFirst
  /// Something to fix.
  case problem
}

public enum RowWords: Equatable, Sendable {
  case nothing
  case current
  case useBy(String)
  case asOf(String)
  case backAt(String)
  case lastSeen(String)
  case notReadYet
  // The settled set holds these three and the views draw them, but `rowWords` returns none of them
  // until the board carries the facts they say, which #3983 adds.
  case reading
  case notReadAsOf(String)
  case signInAgain

  public var text: String {
    switch self {
    case .nothing: ""
    case .current: "current"
    case .useBy(let time): "use by \(time)"
    case .asOf(let time): "as of \(time)"
    case .backAt(let time): "back at \(time)"
    case .lastSeen(let date): "last seen \(date)"
    case .notReadYet: "not read yet"
    case .reading: "reading\u{2026}"
    case .notReadAsOf(let time): "not read, as of \(time)"
    case .signInAgain: "sign in again"
    }
  }

  public var tone: WordsTone {
    switch self {
    case .useBy: .useFirst
    case .signInAgain: .problem
    default: .plain
    }
  }
}

/// Clock times and dates as a row writes them, in one time zone.
public struct WhenWords: Sendable {
  public let zone: TimeZone
  public let now: Int64

  public init(zone: TimeZone, now: Int64) {
    self.zone = zone
    self.now = now
  }

  static let sixDays: Int64 = 6 * 24 * 60 * 60 * 1000

  /// A time as the account room card writes it (clockText in the account room mod's room.ts), so one
  /// figure's time reads the same on both: "3:09 PM" on the same day as now, "Sat 3:09 PM" on
  /// another day, and "Sep 27, 3:09 PM" once it is six days back or more, with its year when that is
  /// not this one. A weekday alone would name a day of this week, and an old figure must not read as
  /// a recent one. The minutes are left out on the hour ("9 AM").
  public func time(_ ms: Int64) -> String {
    let calendar = self.calendar
    let then = Date(timeIntervalSince1970: Double(ms) / 1000)
    let today = Date(timeIntervalSince1970: Double(now) / 1000)
    let clock = format(calendar.component(.minute, from: then) == 0 ? "h a" : "h:mm a", then)
    if calendar.isDate(then, inSameDayAs: today) { return clock }
    if now - ms >= Self.sixDays {
      let sameYear = calendar.component(.year, from: then) == calendar.component(.year, from: today)
      return "\(format(sameYear ? "MMM d" : "MMM d yyyy", then)), \(clock)"
    }
    return "\(format("EEE", then)) \(clock)"
  }

  /// "Nov 20", the date alone whatever the year.
  public func date(_ ms: Int64) -> String {
    format("MMM d", Date(timeIntervalSince1970: Double(ms) / 1000))
  }

  private var calendar: Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = zone
    return calendar
  }

  private func format(_ pattern: String, _ date: Date) -> String {
    let formatter = DateFormatter()
    // A fixed locale, so the words are the settled ones whatever the Mac's region is set to.
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.calendar = calendar
    formatter.timeZone = zone
    formatter.dateFormat = pattern
    return formatter.string(from: date)
  }
}

/// The window whose reset an account to use first is used by.
public let useFirstWindow = "week"

/// What a row says, from the board's flags and times. When more than one applies, the first of:
/// last seen (not read for so long its figures are not to be trusted), not read yet (no limit has a
/// figure), as of (a figure old enough that the helper gave its read time, dated by the oldest),
/// current, back at (when the last full limit resets), use by (the weekly reset).
public func rowWords(for row: BoardRow, now: Int64, zone: TimeZone) -> RowWords {
  let when = WhenWords(zone: zone, now: now)
  // A stale row's figures are not drawn, so nothing further down, which is all about figures, is
  // said of it either.
  if row.stale { return row.notReadSince.map { .lastSeen(when.date($0)) } ?? .nothing }
  // Read from the cells and not the row's neverRead flag, which is set when any one limit lacks a
  // figure: one missing figure is said by its own dashed box, and the words are for none at all.
  if row.cells.allSatisfy({ $0.used == nil }) { return .notReadYet }
  if let read = row.cells.compactMap(\.readAt).min() { return .asOf(when.time(read)) }
  if row.inUse { return .current }
  if row.atLimit, let back = backAt(row) { return .backAt(when.time(back)) }
  if row.useFirst, let reset = row.cells.first(where: { $0.window == useFirstWindow })?.resetsAt {
    return .useBy(when.time(reset))
  }
  return .nothing
}

/// When every limit now full has reset; nil when one of them has no reset time, so no time is true.
private func backAt(_ row: BoardRow) -> Int64? {
  let full = row.cells.filter { cell in
    if case .figure(_, _, .full) = gauge(used: cell.used) { return true }
    return false
  }
  let resets = full.compactMap(\.resetsAt)
  guard !full.isEmpty, resets.count == full.count else { return nil }
  return resets.max()
}
