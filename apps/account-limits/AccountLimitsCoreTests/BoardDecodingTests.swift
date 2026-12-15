import Foundation
import Testing
@testable import AccountLimitsCore

// The board fixtures are the exact files the helper writes (tests/fixtures/account-limits-board/),
// shared with the helper's own suite, so the app is tested against what it will really read.
enum Fixtures {
  static let folder = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent()
    .appendingPathComponent("../../../tests/fixtures/account-limits-board")
    .standardizedFileURL

  static func data(_ name: String) throws -> Data {
    try Data(contentsOf: folder.appendingPathComponent(name))
  }

  /// Every board fixture on disk, found by listing the folder rather than from a list kept here.
  static func boardNames() throws -> [String] {
    try FileManager.default.contentsOfDirectory(atPath: folder.path)
      .filter { $0.hasSuffix(".json") && $0 != "states.json" }
      .sorted()
  }

  static func board(_ name: String) throws -> BoardFile {
    guard case .board(let file) = BoardDecoder.read(try data(name)) else {
      Issue.record("\(name) did not decode as a board")
      throw CancellationError()
    }
    return file
  }
}

@Suite struct BoardDecodingTests {
  @Test func everyFixtureOnDiskIsFoundAndDecodesAsABoard() throws {
    let names = try Fixtures.boardNames()
    #expect(names.count >= 10, "found \(names.count) fixtures in \(Fixtures.folder.path)")
    for name in names {
      let read = BoardDecoder.read(try Fixtures.data(name))
      guard case .board = read else {
        Issue.record("\(name): \(read)")
        continue
      }
    }
  }

  @Test func everyFixtureNamedInTheStatesIndexIsOnDisk() throws {
    let index = try JSONSerialization.jsonObject(with: try Fixtures.data("states.json")) as? [String: [String: String]]
    let named = Set((index ?? [:]).values.compactMap { $0["fixture"] })
    #expect(!named.isEmpty)
    #expect(named.isSubset(of: Set(try Fixtures.boardNames())))
  }

  // Each decoded field is compared with the same file read by a different reader (Foundation's
  // untyped JSON), so a field the types drop, rename or misread fails here for every fixture.
  @Test(arguments: try Fixtures.boardNames())
  func everyDecodedFieldMatchesTheFile(name: String) throws {
    let file = try Fixtures.board(name)
    let raw = try #require(try JSONSerialization.jsonObject(with: try Fixtures.data(name)) as? [String: Any])
    #expect(file.v == raw["v"] as? Int)
    #expect(file.builtAt == (raw["builtAt"] as? NSNumber)?.int64Value)
    #expect(file.lastGoodReadAt == (raw["lastGoodReadAt"] as? NSNumber)?.int64Value)
    #expect(file.inUse == raw["inUse"] as? String)
    let problems = try #require(raw["problems"] as? [[String: Any]])
    #expect(file.problems.count == problems.count)
    for (p, r) in zip(file.problems, problems) {
      #expect(p.kind == r["kind"] as? String)
      #expect(p.why == r["why"] as? String)
      #expect(p.mac == r["mac"] as? String)
    }
    let entries = try #require(raw["entries"] as? [[String: Any]])
    #expect(file.entries.count == entries.count)
    for (e, r) in zip(file.entries, entries) {
      #expect(e.at == (r["at"] as? NSNumber)?.int64Value)
      #expect(e.notUpdating == r["notUpdating"] as? Bool)
      let order = try #require(r["resetOrder"] as? [[String: Any]])
      #expect(e.resetOrder.map(\.key) == order.map { $0["key"] as? String })
      #expect(e.resetOrder.map(\.window) == order.map { $0["window"] as? String })
      #expect(e.resetOrder.map(\.at) == order.map { ($0["at"] as? NSNumber)?.int64Value })
      let rows = try #require(r["rows"] as? [[String: Any]])
      #expect(e.rows.count == rows.count)
      for (row, rr) in zip(e.rows, rows) {
        #expect(row.key == rr["key"] as? String)
        #expect(row.name == rr["name"] as? String)
        #expect(row.room == (rr["room"] as? NSNumber)?.doubleValue)
        #expect(row.inUse == rr["inUse"] as? Bool)
        #expect(row.useFirst == rr["useFirst"] as? Bool)
        #expect(row.atLimit == rr["atLimit"] as? Bool)
        #expect(row.neverRead == rr["neverRead"] as? Bool)
        #expect(row.stale == rr["stale"] as? Bool)
        #expect(row.notReadSince == (rr["notReadSince"] as? NSNumber)?.int64Value)
        let cells = try #require(rr["cells"] as? [[String: Any]])
        #expect(row.cells.count == cells.count)
        for (c, rc) in zip(row.cells, cells) {
          #expect(c.window == rc["window"] as? String)
          #expect(c.used == (rc["used"] as? NSNumber)?.doubleValue)
          #expect(c.resetsAt == (rc["resetsAt"] as? NSNumber)?.int64Value)
          #expect(c.readAt == (rc["readAt"] as? NSNumber)?.int64Value)
        }
      }
    }
  }

  // Values written out by hand, so a mistake shared by both readers above is still caught.
  @Test func freshFiguresDecodesToTheValuesInTheFile() throws {
    let file = try Fixtures.board("fresh-figures.json")
    #expect(file.v == 1)
    #expect(file.builtAt == 1_796_000_000_000)
    #expect(file.lastGoodReadAt == 1_796_000_000_000)
    #expect(file.inUse == "45a92aba4bbef32a")
    #expect(file.problems.isEmpty)
    #expect(file.entries.map(\.at) == [1_796_000_000_000, 1_796_001_800_000])
    #expect(file.entries.map(\.notUpdating) == [false, true])
    let first = try #require(file.entries.first?.rows.first)
    #expect(first.name == "user1@example.com (Org B)")
    #expect(first.room == 60)
    #expect(first.inUse)
    #expect(first.cells.map(\.window) == ["five", "week", "fable"])
    #expect(first.cells.map(\.used) == [20, 40, 25])
    #expect(first.cells.map(\.resetsAt) == [1_796_010_800_000, 1_796_345_600_000, 1_796_432_000_000])
    #expect(first.cells.map(\.readAt) == [nil, nil, nil])
  }

  @Test func neverReadSuccessfullyKeepsItsNullsAndItsProblem() throws {
    let file = try Fixtures.board("never-read-successfully.json")
    #expect(file.lastGoodReadAt == nil)
    #expect(file.problems.first?.kind == "unreachable")
    #expect(file.problems.first?.mac == nil)
    let row = try #require(file.entries.first?.rows.first)
    #expect(row.neverRead)
    #expect(row.room == nil)
    #expect(row.cells.map(\.used) == [nil, nil, nil])
  }

  // Written out by hand: of three accounts at a limit the helper carries all three in the order
  // they are back, and drops the first once its time has passed.
  @Test func threeAtALimitDecodesTheOrderTheHelperCarries() throws {
    let file = try Fixtures.board("three-at-a-limit.json")
    let soonest = BoardReset(key: "73dfb317e3cfe49b", window: "five", at: 1_796_001_200_000)
    let next = BoardReset(key: "c78811eecd73a2c8", window: "week", at: 1_796_208_020_000)
    let last = BoardReset(key: "45a92aba4bbef32a", window: "week", at: 1_796_259_200_000)
    #expect(file.entries.map(\.resetOrder) == [[soonest, next, last], [next, last], [next, last]])
    #expect(try Fixtures.board("fresh-figures.json").entries.map(\.resetOrder) == [[], []])
  }

  // A board written before the helper carried reset times is still a board, with none to show.
  @Test func aBoardWithNoResetOrderDecodesWithNone() throws {
    let text = #"{"v":1,"builtAt":5,"lastGoodReadAt":5,"inUse":null,"problems":[],"entries":[{"at":5,"notUpdating":false,"rows":[]}]}"#
    guard case .board(let file) = BoardDecoder.read(Data(text.utf8)) else {
      Issue.record("a board without a reset order did not decode")
      return
    }
    #expect(file.entries.map(\.resetOrder) == [[]])
  }

  @Test func aResetOrderThatIsNotOneSaysWhere() {
    let text = #"{"v":1,"builtAt":5,"lastGoodReadAt":5,"inUse":null,"problems":[],"entries":[{"at":5,"notUpdating":false,"rows":[],"resetOrder":[{"key":"a","window":"five"}]}]}"#
    #expect(BoardDecoder.read(Data(text.utf8)) == .unreadable("entries.[0].resetOrder.[0].at is missing"))
  }

  @Test func theHelpersOwnHeldPartIsNotNeededToDecode() throws {
    let text = #"{"v":1,"builtAt":5,"lastGoodReadAt":null,"inUse":null,"problems":[],"entries":[{"at":5,"notUpdating":false,"rows":[]}]}"#
    guard case .board(let file) = BoardDecoder.read(Data(text.utf8)) else {
      Issue.record("a board without held did not decode")
      return
    }
    #expect(file.builtAt == 5)
  }

  @Test func aWindowTheAppDoesNotKnowStillDecodes() throws {
    let text = #"{"v":1,"builtAt":5,"lastGoodReadAt":5,"inUse":null,"problems":[],"entries":[{"at":5,"notUpdating":false,"rows":[{"key":"k","name":"n","room":1,"inUse":false,"useFirst":false,"atLimit":false,"neverRead":false,"stale":false,"notReadSince":null,"cells":[{"window":"fable","used":3,"resetsAt":null,"readAt":null}]}]}]}"#
    guard case .board(let file) = BoardDecoder.read(Data(text.utf8)) else {
      Issue.record("a board with a new window did not decode")
      return
    }
    #expect(file.entries.first?.rows.first?.cells.first?.window == "fable")
  }

  @Test func aBoardInAVersionTheAppDoesNotKnowIsNamedAsSuch() {
    let text = #"{"v":2,"builtAt":5,"somethingNew":true}"#
    #expect(BoardDecoder.read(Data(text.utf8)) == .unknownVersion(2))
  }

  @Test func aFileThatIsNotABoardIsUnreadableWithItsReason() {
    for text in ["", "{", #"{"v":"1"}"#, #"{"v":1,"builtAt":5}"#, #"{"v":1,"builtAt":5,"lastGoodReadAt":null,"inUse":null,"problems":[],"entries":[]}"#] {
      guard case .unreadable(let why) = BoardDecoder.read(Data(text.utf8)) else {
        Issue.record("\(text) was not unreadable: \(BoardDecoder.read(Data(text.utf8)))")
        continue
      }
      #expect(!why.isEmpty)
    }
  }

  @Test func noFileIsMissingNotUnreadable() {
    #expect(BoardDecoder.read(nil) == .missing)
  }
}
