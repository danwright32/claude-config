// One limit as a gauge: what is written inside it, how far it fills and which of three levels it is
// at. The percent is the helper's own figure, written as it came and never rounded again here, so one
// reading shows as the same percent on every surface.

public enum GaugeLevel: Equatable, Sendable, CaseIterable {
  case ok
  /// Very high: 90 and up, below 100.
  case high
  /// At its limit.
  case full
}

public enum Gauge: Equatable, Sendable {
  case figure(text: String, fraction: Double, level: GaugeLevel)
  /// No figure yet: a dashed box.
  case noFigure
  /// The plan has no such limit: nothing is drawn.
  case noSuchLimit
}

public struct LimitColumn: Equatable, Sendable {
  /// The window's name in a board cell.
  public let window: String
  public let label: String
  public let spoken: String
  /// The limit as a sentence names it, before the word "limit".
  public let named: String
}

/// The window whose full figure fills the others: a used up week stops the account.
public let weekWindow = "week"
/// The window of the Fable limit, which fills no other.
public let fableWindow = "fable"

/// The limits a row shows, in order.
public let limitColumns: [LimitColumn] = [
  LimitColumn(window: "five", label: "5 hr", spoken: "5 hour", named: "5 hour"),
  LimitColumn(window: weekWindow, label: "Week", spoken: "week", named: "weekly"),
  LimitColumn(window: fableWindow, label: "Fable", spoken: "Fable", named: "Fable"),
]

public func gauge(used: Double?) -> Gauge {
  guard let used, used.isFinite else { return .noFigure }
  let level: GaugeLevel = used >= 100 ? .full : used >= 90 ? .high : .ok
  // Every Double this large is a whole number, and one past Int's range cannot be converted at all.
  let whole = used == used.rounded() && abs(used) < 1e15
  let text = whole ? String(Int(used)) : String(used)
  return .figure(text: text, fraction: min(1, max(0, used / 100)), level: level)
}

/// A row's gauges, one per column. A window the row carries no cell for has no figure yet: the board
/// has no way to say a plan lacks a limit, so nothing here is ever `noSuchLimit`. A row the board
/// flags stale shows no figure in any gauge: the board still carries its old figures, and they are
/// not to be read as its limits now.
public func gauges(for row: BoardRow) -> [Gauge] {
  limitColumns.map { column in
    row.stale ? .noFigure : gauge(used: row.cells.first { $0.window == column.window }?.used)
  }
}

/// How far each of the menu bar item's three gauges fills, for the account in use. With no account
/// in use, or a limit with no figure, a gauge is empty.
public func menuBarFractions(_ rows: [BoardRow]) -> [Double] {
  guard let row = rows.first(where: \.inUse) else { return limitColumns.map { _ in 0 } }
  return gauges(for: row).map { gauge in
    if case .figure(_, let fraction, _) = gauge { fraction } else { 0 }
  }
}
