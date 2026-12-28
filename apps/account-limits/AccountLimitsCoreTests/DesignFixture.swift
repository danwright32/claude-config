import Foundation
@testable import AccountLimitsCore

/// The settled design's fixture (docs/design/3978-account-limits-widget.fixture.json), which the
/// design's own frames are drawn from, turned into the models the app's views draw.
struct DesignFixture: Decodable {
  /// The moment every frame is drawn at, written as a clock time with no zone: "2026-11-30T15:12".
  let now: String
  let scenarios: [String: Scenario]

  /// A fixture time on the tests' own clock, so a frame reads the same times the design draws.
  static func ms(_ text: String) -> Int64 {
    At.ms(text.replacingOccurrences(of: "T", with: " "))
  }

  struct Scenario: Decodable {
    let accounts: [Account]?
    let loading: Int?
    let foot: String?
    let empty: Bool?
    let banner: [String]?
    let footNote: String?
    let notices: [SettledNotice]?
    /// The accounts hidden on the Mac this scenario draws, by name.
    let hidden: [String]?
  }

  /// A notification as the design settled it: when it is sent, and its words.
  struct SettledNotice: Decodable {
    let when: String
    let title: String
    let body: String
  }

  /// The settled notification whose `when` holds these words.
  func notice(_ words: String) throws -> SettledNotice {
    guard let all = scenarios["notices"]?.notices else { throw DesignFixtureError.noScenario("notices") }
    guard let one = all.first(where: { $0.when.contains(words) }) else { throw DesignFixtureError.noNotice(words) }
    return one
  }

  /// A limit in the fixture: a percent, null for no figure yet, or "none" for a plan without it.
  enum Limit: Equatable {
    case percent(Double)
    case noFigure
    case noSuchLimit

    var gauge: Gauge {
      switch self {
      case .percent(let used): AccountLimitsCore.gauge(used: used)
      case .noFigure: .noFigure
      case .noSuchLimit: .noSuchLimit
      }
    }
  }

  struct Account: Decodable {
    let name: String
    let inUse: Bool
    let stale: Bool
    let words: String
    let flag: String?
    /// The limits as the fixture holds them, which is as they were read.
    let read: [Limit]
    /// When each limit resets, by the fixture's own names for the limits; only limits at 100 have one.
    let resets: [String: String]

    static let limitNames = ["five", "week", "fable"]
    private static let week = 1

    private enum Key: String, CodingKey { case name, inUse, stale, words, flag, five, week, fable, resets }

    init(from decoder: Decoder) throws {
      let c = try decoder.container(keyedBy: Key.self)
      name = try c.decode(String.self, forKey: .name)
      inUse = try c.decodeIfPresent(Bool.self, forKey: .inUse) ?? false
      stale = try c.decodeIfPresent(Bool.self, forKey: .stale) ?? false
      words = try c.decode(String.self, forKey: .words)
      flag = try c.decodeIfPresent(String.self, forKey: .flag)
      resets = try c.decodeIfPresent([String: String].self, forKey: .resets) ?? [:]
      read = try [Key.five, .week, .fable].map { key in
        if try c.decodeNil(forKey: key) { return .noFigure }
        if let used = try? c.decode(Double.self, forKey: key) { return .percent(used) }
        guard try c.decode(String.self, forKey: key) == "none" else {
          throw DecodingError.dataCorruptedError(forKey: key, in: c, debugDescription: "a limit is a number, null or \"none\"")
        }
        return .noSuchLimit
      }
    }

    /// Whether the full week fills this limit: while the week reads 100, a 5 hour or Fable limit
    /// with a figure under 100 is drawn at 100. The design's builder draws its frames by this rule
    /// (`showing` in its source); on the live path the helper applies it before the app sees a figure.
    func filledByTheWeek(_ index: Int) -> Bool {
      guard index != Self.week, case .percent(let used) = read[index], used < 100, case .percent(let week) = read[Self.week] else { return false }
      return week >= 100
    }

    /// The limits as every surface draws them.
    var limits: [Limit] {
      read.indices.map { filledByTheWeek($0) ? .percent(100) : read[$0] }
    }
  }

  /// The one reset time a frame shows, worked out the way the design's builder works it out for
  /// its own pictures (`soonestReset` in its source): of the accounts at a limit, the one back
  /// soonest; for each, the last to reset of the limits that themselves read full; none for an
  /// account with a full limit whose reset is not known; the higher row of two back together.
  /// The app's own answer comes from the helper's board, which the helper's tests hold to the same rule.
  static func soonestReset(_ accounts: [Account], now: Int64) -> (row: Int, column: Int, at: Int64)? {
    var best: (row: Int, column: Int, at: Int64)?
    for (row, account) in accounts.enumerated() {
      var held: (column: Int, at: Int64)?
      var known = true
      for (column, limit) in account.read.enumerated() {
        guard case .percent(let used) = limit, used >= 100 else { continue }
        guard let text = account.resets[Account.limitNames[column]] else { known = false; continue }
        let at = ms(text)
        if at > now, held.map({ at > $0.at }) ?? true { held = (column, at) }
      }
      if known, let held, best.map({ held.at < $0.at }) ?? true { best = (row, held.column, held.at) }
    }
    return best
  }

  static let url = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent()
    .appendingPathComponent("../../../docs/design/3978-account-limits-widget.fixture.json")
    .standardizedFileURL

  static func load() throws -> DesignFixture {
    try JSONDecoder().decode(DesignFixture.self, from: Data(contentsOf: url))
  }

  /// The words after a name, read back into the one set; nil for words outside it.
  static func settledWords(_ text: String) -> RowWords? {
    switch text {
    case "": return RowWords.nothing
    case "current": return .current
    case "not read yet": return .notReadYet
    case "reading\u{2026}": return .reading
    case "sign in again": return .signInAgain
    default: break
    }
    let timed: [(String, (String) -> RowWords)] = [
      ("use by ", RowWords.useBy), ("not read, as of ", RowWords.notReadAsOf), ("as of ", RowWords.asOf),
      ("last seen ", RowWords.lastSeen),
    ]
    for (prefix, make) in timed where text.hasPrefix(prefix) && text.count > prefix.count {
      return make(String(text.dropFirst(prefix.count)))
    }
    return nil
  }
}

enum DesignFixtureError: Error {
  case noScenario(String)
  case wordsOutsideTheSet(String)
  case noNotice(String)
  case noAccount(String, scenario: String)
}

/// The frames of the settled design that show the full list, each with the scenario it draws. The
/// frames about the tiles, the Settings window alone, Go live under way and the notifications are
/// not here. The two frames about a hidden account also hold the tiles and the Settings window.
let listFrames: [(id: String, scenario: String)] = [
  ("f5", "normal"), ("f6", "normal"), ("f7", "many"), ("f8", "loading"), ("f9", "empty"), ("f10", "opening"),
  ("f11", "openfailed"), ("f12", "gaps"), ("f13", "signin"), ("f15", "stopped"), ("f16", "noreader"), ("f17", "behind"),
  ("f21", "otherday"), ("f25", "hidden"), ("f26", "hiddeninuse"),
]

extension DesignFixture {
  /// The list as the app draws this scenario. Starting up and no accounts come from the app's own
  /// state; a scenario with accounts takes its rows, box and foot line from the fixture.
  func listModel(_ name: String) throws -> ListModel {
    guard let scenario = scenarios[name] else { throw DesignFixtureError.noScenario(name) }
    if scenario.loading != nil {
      return AccountLimitsCore.listModel(reduce(AppState(), .started(at: At.now - 8_000)), now: At.now, zone: At.zone, hidden: [])
    }
    if scenario.empty == true {
      return AccountLimitsCore.listModel(reduce(AppState(), .boardRead(.board(boardFile([])))), now: At.now, zone: At.zone, hidden: [])
    }
    // The fixture names its accounts and its hidden ones by name, so the name stands for the key.
    let hidden = Set(scenario.hidden ?? [])
    let accounts = (scenario.accounts ?? []).filter { isShown(key: $0.name, inUse: $0.inUse, hidden: hidden) }
    let clock = Self.ms(now)
    let soonest = Self.soonestReset(accounts, now: clock)
    let when = WhenWords(zone: At.zone, now: clock)
    let rows = try accounts.enumerated().map { index, account in
      guard let words = Self.settledWords(account.words) else { throw DesignFixtureError.wordsOutsideTheSet(account.words) }
      let reset = soonest.flatMap { $0.row == index ? RowReset(column: $0.column, text: when.reset($0.at)) : nil }
      return RowModel(id: "\(index)", name: account.name, inUse: account.inUse, stale: account.stale, words: words, gauges: account.limits.map(\.gauge), reset: reset)
    }
    let inUse = accounts.first(where: \.inUse)?.limits ?? [.noFigure, .noFigure, .noFigure]
    return ListModel(
      heading: ListWords.heading,
      columns: limitColumns.map(\.label),
      box: scenario.banner.map { ProblemBox(title: $0.first ?? "", body: $0.dropFirst().joined(separator: " ")) },
      body: .rows(rows),
      footNote: scenario.footNote,
      settingsButton: scenario.accounts?.isEmpty == false,
      menuBar: inUse.map { if case .figure(_, let fraction, _) = $0.gauge { fraction } else { 0 } })
  }

  /// The Settings window as the app draws this scenario: every account, hidden or not. `unsaved`
  /// names the account whose switch was just pressed and could not be saved, if the frame draws that.
  func settingsModel(_ name: String, unsaved: String?, edits: [AccountEditEvent] = [], secondsLater: Int64 = 0) throws -> SettingsModel {
    guard let scenario = scenarios[name] else { throw DesignFixtureError.noScenario(name) }
    let hidden = Set(scenario.hidden ?? [])
    let accounts = scenario.accounts ?? []
    if let unsaved, !accounts.contains(where: { $0.name == unsaved }) { throw DesignFixtureError.noAccount(unsaved, scenario: name) }
    let editing = edits.reduce(AccountEditing()) { $0.after($1, now: At.now).editing }
    let now = At.now + secondsLater * 1_000
    return SettingsModel(
      rows: accounts.map {
        SettingsRow(
          id: $0.name, name: $0.name, on: !hidden.contains($0.name), notSaved: $0.name == unsaved, canDelete: !$0.inUse,
          says: editing.problem(for: $0.name), renaming: editing.field(for: $0.name, now: now))
      },
      sheet: editing.sheet(now: now), canEdit: !editing.isUnderWay)
  }
}
