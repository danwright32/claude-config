import Foundation
@testable import AccountLimitsCore

/// The settled design's fixture (docs/design/3978-account-limits-widget.fixture.json), which the
/// design's own frames are drawn from, turned into the models the app's views draw.
struct DesignFixture: Decodable {
  let scenarios: [String: Scenario]

  struct Scenario: Decodable {
    let accounts: [Account]?
    let loading: Int?
    let foot: String?
    let empty: Bool?
    let banner: [String]?
    let footNote: String?
    let notices: [SettledNotice]?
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
    let limits: [Limit]

    private enum Key: String, CodingKey { case name, inUse, stale, words, flag, five, week, fable }

    init(from decoder: Decoder) throws {
      let c = try decoder.container(keyedBy: Key.self)
      name = try c.decode(String.self, forKey: .name)
      inUse = try c.decodeIfPresent(Bool.self, forKey: .inUse) ?? false
      stale = try c.decodeIfPresent(Bool.self, forKey: .stale) ?? false
      words = try c.decode(String.self, forKey: .words)
      flag = try c.decodeIfPresent(String.self, forKey: .flag)
      limits = try [Key.five, .week, .fable].map { key in
        if try c.decodeNil(forKey: key) { return .noFigure }
        if let used = try? c.decode(Double.self, forKey: key) { return .percent(used) }
        guard try c.decode(String.self, forKey: key) == "none" else {
          throw DecodingError.dataCorruptedError(forKey: key, in: c, debugDescription: "a limit is a number, null or \"none\"")
        }
        return .noSuchLimit
      }
    }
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
      ("back at ", RowWords.backAt), ("last seen ", RowWords.lastSeen),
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
}

/// The frames of the settled design that show the full list, each with the scenario it draws. The
/// frames about the tiles, the Lookups window, Go live under way and the notifications are not here.
let listFrames: [(id: String, scenario: String)] = [
  ("f5", "normal"), ("f6", "normal"), ("f7", "many"), ("f8", "loading"), ("f9", "empty"), ("f10", "opening"),
  ("f11", "openfailed"), ("f12", "gaps"), ("f13", "signin"), ("f15", "stopped"), ("f16", "noreader"), ("f17", "behind"),
]

extension DesignFixture {
  /// The list as the app draws this scenario. Starting up and no accounts come from the app's own
  /// state; a scenario with accounts takes its rows, box and foot line from the fixture.
  func listModel(_ name: String) throws -> ListModel {
    guard let scenario = scenarios[name] else { throw DesignFixtureError.noScenario(name) }
    if scenario.loading != nil {
      return AccountLimitsCore.listModel(reduce(AppState(), .started(at: At.now - 8_000)), now: At.now, zone: At.zone)
    }
    if scenario.empty == true {
      return AccountLimitsCore.listModel(reduce(AppState(), .boardRead(.board(boardFile([])))), now: At.now, zone: At.zone)
    }
    let accounts = scenario.accounts ?? []
    let rows = try accounts.enumerated().map { index, account in
      guard let words = Self.settledWords(account.words) else { throw DesignFixtureError.wordsOutsideTheSet(account.words) }
      return RowModel(id: "\(index)", name: account.name, inUse: account.inUse, stale: account.stale, words: words, gauges: account.limits.map(\.gauge))
    }
    let inUse = accounts.first(where: \.inUse)?.limits ?? [.noFigure, .noFigure, .noFigure]
    return ListModel(
      heading: ListWords.heading,
      columns: limitColumns.map(\.label),
      box: scenario.banner.map { ProblemBox(title: $0.first ?? "", body: $0.dropFirst().joined(separator: " ")) },
      body: .rows(rows),
      footNote: scenario.footNote,
      menuBar: inUse.map { if case .figure(_, let fraction, _) = $0.gauge { fraction } else { 0 } })
  }
}
