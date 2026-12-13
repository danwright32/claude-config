import Foundation
import Testing
@testable import AccountLimitsCore

// A pull installs the helper before anybody rebuilds the app, so for a while an app built before
// boards carried reset times reads boards written by the helper of today. The types below are that
// app's decoder, field for field, kept apart from the app's own so a change to those cannot move
// these. Every board the helper writes must still decode with them, to the same rows.

private struct OlderProblem: Decodable {
  let kind: String
  let why: String
  let mac: String?
}

private struct OlderCell: Decodable {
  let window: String
  let used: Double?
  let resetsAt: Int64?
  let readAt: Int64?
}

private struct OlderRow: Decodable {
  let key: String
  let name: String
  let room: Double?
  let inUse: Bool
  let useFirst: Bool
  let atLimit: Bool
  let neverRead: Bool
  let stale: Bool
  let notReadSince: Int64?
  let cells: [OlderCell]

  /// The same row in the app's own type, for comparing the two decoders' answers.
  var asRow: BoardRow {
    BoardRow(
      key: key, name: name, room: room, inUse: inUse, useFirst: useFirst, atLimit: atLimit, neverRead: neverRead, stale: stale,
      notReadSince: notReadSince,
      cells: cells.map { BoardCell(window: $0.window, used: $0.used, resetsAt: $0.resetsAt, readAt: $0.readAt) })
  }
}

private struct OlderBoard: Decodable {
  let at: Int64
  let notUpdating: Bool
  let rows: [OlderRow]
}

private struct OlderBoardFile: Decodable {
  let v: Int
  let builtAt: Int64
  let lastGoodReadAt: Int64?
  let inUse: String?
  let problems: [OlderProblem]
  let entries: [OlderBoard]
}

/// The one board version that app reads; any other it refuses to draw.
private let olderAppVersion = 1

@Suite struct OlderAppBoardTests {
  @Test(arguments: try Fixtures.boardNames())
  func aBoardTheHelperWritesNowDecodesInTheAppBuiltBeforeResetTimesToTheSameRows(name: String) throws {
    let older = try JSONDecoder().decode(OlderBoardFile.self, from: try Fixtures.data(name))
    #expect(older.v == olderAppVersion, "\(name) is version \(older.v), which that app refuses")
    #expect(!older.entries.isEmpty)
    let now = try Fixtures.board(name)
    #expect(older.builtAt == now.builtAt && older.lastGoodReadAt == now.lastGoodReadAt && older.inUse == now.inUse)
    #expect(older.problems.map(\.kind) == now.problems.map(\.kind) && older.problems.map(\.why) == now.problems.map(\.why))
    #expect(older.entries.map(\.at) == now.entries.map(\.at))
    #expect(older.entries.map(\.notUpdating) == now.entries.map(\.notUpdating))
    #expect(older.entries.map { $0.rows.map(\.asRow) } == now.entries.map(\.rows))
  }

  // The board with three accounts at a limit is the one whose new field holds the most, so it is
  // the one most able to break an older reader.
  @Test func theBoardWithThreeAccountsAtALimitCarriesItsOrderAndStillDecodesInTheOlderApp() throws {
    let data = try Fixtures.data("three-at-a-limit.json")
    #expect(try Fixtures.board("three-at-a-limit.json").entries.first?.resetOrder.count == 3)
    let older = try JSONDecoder().decode(OlderBoardFile.self, from: data)
    #expect(older.entries.first?.rows.filter(\.atLimit).count == 3)
  }

  @Test func theOlderAppsDecoderRefusesABoardWithAFieldItReadsRenamedOrRetyped() throws {
    let whole = try #require(String(data: try Fixtures.data("three-at-a-limit.json"), encoding: .utf8))
    #expect(whole.contains("\"atLimit\""))
    let renamed = whole.replacingOccurrences(of: "\"atLimit\"", with: "\"full\"")
    #expect(throws: DecodingError.self) { try JSONDecoder().decode(OlderBoardFile.self, from: Data(renamed.utf8)) }
    let retyped = whole.replacingOccurrences(of: "\"notUpdating\":false", with: "\"notUpdating\":\"no\"")
    #expect(retyped != whole)
    #expect(throws: DecodingError.self) { try JSONDecoder().decode(OlderBoardFile.self, from: Data(retyped.utf8)) }
  }
}
