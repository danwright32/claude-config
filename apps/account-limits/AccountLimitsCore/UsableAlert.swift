import Foundation

// The alert that another account can be used while the account in use is at a limit: a green dot on
// the menu bar item and one notification. Whether it is up, which account it names, which limit is
// full and whether the named account's figures are old are decided by one function,
// `decideUsableAlert`, from the board, the accounts hidden on this Mac, the time and what is
// remembered. It reads no clock and no file. What "full", "can be used" and "old" mean is asked of
// the list's own drawing (`gauges(for:)` and `rowWords`), so the alert says nothing of an account
// that the list does not show of it.

/// What the alert says while it is up.
public struct UsableAlert: Equatable, Sendable {
  /// The account in use, by its key on the board.
  public let inUse: String
  public let inUseName: String
  /// The full limit as a sentence names it.
  public let limit: String
  /// The account that can be used, by its key on the board.
  public let account: String
  public let name: String
  /// When the named account's figures were read, as its row writes it after "as of". Nil when its
  /// figures are not old.
  public let lastRead: String?

  public init(inUse: String, inUseName: String, limit: String, account: String, name: String, lastRead: String?) {
    self.inUse = inUse
    self.inUseName = inUseName
    self.limit = limit
    self.account = account
    self.name = name
    self.lastRead = lastRead
  }

  public var title: String {
    lastRead == nil ? NoticeWords.usableTitle(name) : NoticeWords.usableOldTitle(name)
  }

  public var body: String {
    lastRead.map { NoticeWords.usableOldBody(inUse: inUseName, limit: limit, name: name, lastRead: $0) }
      ?? NoticeWords.usableBody(inUse: inUseName, limit: limit, name: name)
  }
}

/// What is remembered of the alert between decisions, and across a restart of the app.
public struct UsableKept: Codable, Equatable, Sendable {
  /// The account in use the alert came up for, by its key on the board.
  public var inUse: String
  /// The person ended it, so it stays away for as long as this account is in use and at a limit.
  public var ended: Bool

  public init(inUse: String, ended: Bool) {
    self.inUse = inUse
    self.ended = ended
  }
}

public struct UsableDecision: Equatable, Sendable {
  public let remembered: UsableKept?
  /// The alert, while it is up.
  public let alert: UsableAlert?
}

/// The limits of a row that the list draws full, in the list's own order.
func fullLimits(_ row: BoardRow) -> [LimitColumn] {
  zip(limitColumns, gauges(for: row)).compactMap { column, gauge in
    if case .figure(_, _, .full) = gauge { column } else { nil }
  }
}

/// Whether the list draws this row with room: a figure on at least one limit, and none of them
/// full. A stale row draws no figure, so it never has room. With `onFable`, its Fable limit must be
/// one of those with a figure.
func drawsRoom(_ row: BoardRow, onFable: Bool) -> Bool {
  var figures = 0
  for (column, gauge) in zip(limitColumns, gauges(for: row)) {
    switch gauge {
    case .figure(_, _, .full): return false
    case .figure: figures += 1
    case .noFigure, .noSuchLimit: if onFable && column.window == fableWindow { return false }
    }
  }
  return figures > 0
}

/// Whether the alert is up, and what it says. `board` is the whole board as it is now, and
/// `remembered` what the last decision left.
///
/// The alert is for the account in use while the list draws one of its limits full, unless that
/// account is hidden on this Mac. It names the first row in the list's order, other than the one in
/// use, that the list draws with room; when Fable is the only full limit of the account in use, that
/// row must have a Fable figure too. When the week is among the full limits it is the one named,
/// since a full week fills the others; otherwise the first full limit in the list's order is.
///
/// An alert the person ended stays away until the account in use changes or is no longer at a limit,
/// either of which forgets everything. An alert that goes down because no account can be used any
/// more is forgotten too, so it comes up again when one can.
public func decideUsableAlert(board: Board, hidden: Set<String>, now: Int64, zone: TimeZone, remembered: UsableKept?) -> UsableDecision {
  let rows = shownOn(board, hidden: hidden).rows
  // A hidden account is shown while it is in use, and nothing is said about it all the same.
  guard let inUse = rows.first(where: \.inUse), !hidden.contains(inUse.key) else {
    return UsableDecision(remembered: nil, alert: nil)
  }
  let full = fullLimits(inUse)
  guard let limit = full.first(where: { $0.window == weekWindow }) ?? full.first else {
    return UsableDecision(remembered: nil, alert: nil)
  }
  // What was remembered of another account in use is nothing to this one.
  let kept = remembered?.inUse == inUse.key ? remembered : nil
  let ended = kept?.ended == true ? kept : nil
  let fableAlone = full.map(\.window) == [fableWindow]
  guard let other = rows.first(where: { !$0.inUse && drawsRoom($0, onFable: fableAlone) }) else {
    return UsableDecision(remembered: ended, alert: nil)
  }
  if let ended { return UsableDecision(remembered: ended, alert: nil) }
  var lastRead: String?
  if case .asOf(let time) = rowWords(for: other, now: now, zone: zone) { lastRead = time }
  return UsableDecision(
    remembered: UsableKept(inUse: inUse.key, ended: false),
    alert: UsableAlert(inUse: inUse.key, inUseName: inUse.name, limit: limit.named, account: other.key, name: other.name, lastRead: lastRead))
}

/// The memory once the person has done something to the menu bar item, the list or the alert's
/// notification. An alert that is up is ended, and its notification is to be withdrawn. With no
/// alert up there is nothing to end, and the memory comes back as it was.
public func endedByPerson(_ memory: NoticeMemory) -> NoticeDecision {
  guard let up = memory.kept.usable, !up.ended else {
    return NoticeDecision(memory: memory, send: [], usable: nil, withdraw: [])
  }
  var memory = memory
  memory.kept.usable = UsableKept(inUse: up.inUse, ended: true)
  let told = memory.kept.sent.remove(NoticeProblem.usable.id) != nil
  return NoticeDecision(memory: memory, send: [], usable: nil, withdraw: told ? [.usable] : [])
}

/// Whether a click on a delivered notification is a click on the alert's, which ends the alert.
public func noticeClickEndsAlert(identifier: String) -> Bool {
  identifier == NoticeProblem.usable.id
}
