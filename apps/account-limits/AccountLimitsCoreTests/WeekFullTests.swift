import Foundation
import Testing
@testable import AccountLimitsCore

// The helper's own board for accounts whose week is full (week-full.json, written by
// tools/account-limits-board.ts), as the app draws it. The board is built at 00:53:20 UTC; each
// full week resets at 1:13 AM and each 5 hour limit at 3:53 AM.
@Suite struct WeekFullTests {
  let utc = TimeZone(identifier: "UTC")!
  let full = Gauge.figure(text: "100", fraction: 1, level: .full)

  func row(_ board: Board, _ name: String) throws -> BoardRow {
    try #require(board.rows.first { $0.name == name }, "no row named \(name)")
  }

  /// Where the board says this row's reset time goes and how it reads: the limit and the words.
  func back(_ board: Board, _ row: BoardRow) -> [String]? {
    board.resetOrder.first { $0.key == row.key }.map { [$0.window, WhenWords(zone: utc, now: board.at).reset($0.at)] }
  }

  @Test func whileTheWeekIsFullThe5HourAndFableGaugesReadFullAndTheRowIsBackAtTheWeeksReset() throws {
    let board = try #require(try Fixtures.board("week-full.json").entries.first)
    let weekFull = try row(board, "user1@example.com (Org B)")
    #expect(gauges(for: weekFull) == [full, full, full])
    // 20 seconds past 1:13, so the account is not promised at 1:13.
    #expect(back(board, weekFull) == ["week", "1:14 AM"])
    #expect(rowWords(for: weekFull, now: board.at, zone: utc) == .nothing)
  }

  @Test func aFiveHourLimitThatIsItselfFullAndResetsAfterTheWeekSetsWhenTheRowIsBack() throws {
    let board = try #require(try Fixtures.board("week-full.json").entries.first)
    let both = try row(board, "user3@example.com (Org A)")
    #expect(gauges(for: both) == [full, full, full])
    #expect(back(board, both) == ["five", "3:54 AM"])
    #expect(rowWords(for: both, now: board.at, zone: utc) == .nothing)
  }

  @Test func theAccountWithRoomKeepsItsOwnGaugesAndTheMenuBarItemDrawsThem() throws {
    let board = try #require(try Fixtures.board("week-full.json").entries.first)
    let side = try row(board, "user2@example.com")
    #expect(gauges(for: side) == [gauge(used: 10), gauge(used: 30), gauge(used: 25)])
    #expect(menuBarFractions(board.rows) == [0.1, 0.3, 0.25])
  }

  @Test func onceTheWeekResetsEachGaugeReadsItsOwnFigureAgain() throws {
    let entries = try Fixtures.board("week-full.json").entries
    let after = try #require(entries.first { !$0.notUpdating && $0.at > entries[0].at })
    let weekFull = try row(after, "user1@example.com (Org B)")
    #expect(gauges(for: weekFull) == [gauge(used: 30), gauge(used: 0), gauge(used: 40)])
  }
}
