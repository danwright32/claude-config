import Foundation
import Testing
@testable import AccountLimitsCore

// The one reset time a list shows: how it reads, which row and gauge carry it, and that the app
// takes it from the board as the helper decided it. `At.now` is Monday Nov 30, 3:12 PM in New York.

/// How a list's rows carry the reset time: each row's name with its gauge and words, or nil.
private func resets(_ model: ListModel) -> [String: RowReset] {
  guard case .rows(let rows) = model.body else { return [:] }
  return Dictionary(uniqueKeysWithValues: rows.compactMap { row in row.reset.map { (row.name, $0) } })
}

@Suite struct ResetWordsTests {
  let when = WhenWords(zone: At.zone, now: At.now)

  @Test func aResetLaterTodayIsTheTimeAlone() {
    #expect(when.reset(At.ms("2026-11-30 15:40")) == "3:40 PM")
    #expect(when.reset(At.ms("2026-11-30 16:10")) == "4:10 PM")
    #expect(when.reset(At.ms("2026-11-30 23:59")) == "11:59 PM")
    // A minute away.
    #expect(when.reset(At.ms("2026-11-30 15:13")) == "3:13 PM")
  }

  @Test func aResetOnTheHourTodayLeavesItsMinutesOut() {
    #expect(when.reset(At.ms("2026-11-30 16:00")) == "4 PM")
    #expect(when.reset(At.ms("2026-11-30 23:00")) == "11 PM")
  }

  @Test func aResetOnAnotherDayIsItsDayAndTheHourRoundedUp() {
    #expect(when.reset(At.ms("2026-12-02 10:40")) == "Wed 11 AM")
    #expect(when.reset(At.ms("2026-12-02 11:01")) == "Wed 12 PM")
    #expect(when.reset(At.ms("2026-12-03 14:15")) == "Thu 3 PM")
    #expect(when.reset(At.ms("2026-12-01 00:01")) == "Tue 1 AM")
  }

  @Test func aResetExactlyOnTheHourOnAnotherDayReadsAsThatHour() {
    #expect(when.reset(At.ms("2026-12-02 11:00")) == "Wed 11 AM")
    #expect(when.reset(At.ms("2026-12-01 00:00")) == "Tue 12 AM")
    #expect(when.reset(At.ms("2026-12-02 12:00")) == "Wed 12 PM")
  }

  @Test func theDayIsTakenAfterRoundingSoALateEveningResetReadsAsTheNextDaysMidnight() {
    #expect(when.reset(At.ms("2026-12-02 23:30")) == "Thu 12 AM")
  }

  @Test func aResetMoreThanSixDaysAwayReadsAsItsDayAndHourLikeAnyOther() {
    #expect(when.reset(At.ms("2026-12-07 15:40")) == "Mon 4 PM")
    #expect(when.reset(At.ms("2026-12-09 09:00")) == "Wed 9 AM")
  }

  @Test func aResetPartWayThroughAMinuteReadsAsTheNextMinuteSoItIsNeverPromisedSooner() {
    #expect(when.reset(At.ms("2026-11-30 15:40") + 20_000) == "3:41 PM")
    #expect(when.reset(At.ms("2026-11-30 15:59") + 1) == "4 PM")
    // The last minute of today rounds into tomorrow, and reads as tomorrow's first hour.
    #expect(when.reset(At.ms("2026-11-30 23:59") + 30_000) == "Tue 12 AM")
    #expect(when.reset(At.ms("2026-12-02 11:00") + 1) == "Wed 12 PM")
  }

  @Test func aResetIsWrittenOnTheClockOfTheZoneGiven() throws {
    // Monday 3:12 PM in New York is Tuesday 5:12 AM in Tokyo and Tuesday 1:42 AM in Kolkata.
    let tokyo = WhenWords(zone: try #require(TimeZone(identifier: "Asia/Tokyo")), now: At.now)
    #expect(tokyo.reset(At.ms("2026-11-30 16:10")) == "6:10 AM")
    // Wednesday 10:40 AM in New York is Thursday 12:40 AM in Tokyo.
    #expect(tokyo.reset(At.ms("2026-12-02 10:40")) == "Thu 1 AM")
    // A zone half an hour off: Wednesday 9:10 PM there, whose next full hour is its own 10 PM.
    let kolkata = WhenWords(zone: try #require(TimeZone(identifier: "Asia/Kolkata")), now: At.now)
    #expect(kolkata.reset(At.ms("2026-12-02 10:40")) == "Wed 10 PM")
  }

  /// The words by arithmetic on the instant, apart from the calendar the app's own function uses:
  /// up to the whole minute, then on another day up to the whole hour of a zone `offset` ms from UTC.
  private func byArithmetic(_ at: Int64, now: Int64, zone: TimeZone) -> (text: String, named: Int64, today: Bool) {
    func text(_ pattern: String, _ ms: Int64) -> String {
      let formatter = DateFormatter()
      formatter.locale = Locale(identifier: "en_US_POSIX")
      formatter.timeZone = zone
      formatter.dateFormat = pattern
      return formatter.string(from: Date(timeIntervalSince1970: Double(ms) / 1000))
    }
    let minute = (at + 59_999) / 60_000 * 60_000
    if text("yyyy-MM-dd", minute) == text("yyyy-MM-dd", now) {
      return (text("h:mm a", minute).replacingOccurrences(of: ":00", with: ""), minute, true)
    }
    let offset = Int64(zone.secondsFromGMT(for: Date(timeIntervalSince1970: Double(minute) / 1000))) * 1000
    let hour = (minute + offset + 3_599_999) / 3_600_000 * 3_600_000 - offset
    return (text("EEE h a", hour), hour, false)
  }

  // R52, for every minute of the next eight days, in zones a whole number of hours from UTC, one
  // that changes its clocks inside the days tried, and two that are part of an hour off.
  @Test(arguments: ["America/New_York", "UTC", "Asia/Tokyo", "Asia/Kolkata", "Asia/Kathmandu"])
  func everyResetReadsAsItsTimeTodayOrItsDayAndTheNextFullHourAndNeverSooner(zoneName: String) throws {
    let zone = try #require(TimeZone(identifier: zoneName))
    var today = 0
    var another = 0
    var onTheHour = 0
    // The second start is two days before New York's clocks go back, so the days tried cross it.
    for now in [At.now, At.ms("2026-10-30 21:47")] {
      let when = WhenWords(zone: zone, now: now)
      for minute in 1...(8 * 24 * 60) {
        // Mostly whole minutes, as a reset is, and a few part way through one.
        let at = now + Int64(minute) * 60_000 + (minute % 97 == 0 ? 20_000 : 0)
        let want = byArithmetic(at, now: now, zone: zone)
        let got = when.reset(at)
        guard got == want.text else {
          Issue.record("in \(zoneName) a reset \(minute) minutes after \(now) reads \"\(got)\", and by arithmetic \"\(want.text)\"")
          return
        }
        // The time the words name is never before the reset, and no later than the next minute
        // today or the next full hour on another day.
        #expect(want.named >= at && want.named - at < (want.today ? 60_000 : 3_660_000))
        if want.today { today += 1 } else { another += 1 }
        if !want.today && at % 3_600_000 == 0 && want.named == at { onTheHour += 1 }
      }
    }
    #expect(today > 100 && another > 20_000, "\(today) resets were today and \(another) on another day")
    // Kolkata's and Kathmandu's full hours are not UTC's, so none of theirs are counted here.
    if ["America/New_York", "UTC", "Asia/Tokyo"].contains(zoneName) { #expect(onTheHour > 300, "\(onTheHour) resets were exactly on the hour") }
  }
}

@Suite struct ListResetTests {
  let work = row("Work", inUse: true, atLimit: true, cells: [cell("five", 100, resetsAt: At.ms("2026-11-30 17:55")), cell("week", 17), cell("fable", 30)])
  let side = row("Side", cells: [cell("five", 12), cell("week", 35), cell("fable", 20)])
  let client = row("Client", atLimit: true, cells: [cell("five", 100, resetsAt: At.ms("2026-11-30 16:10")), cell("week", 57), cell("fable", 30)])

  let clientBack = BoardReset(key: "key-Client", window: "five", at: At.ms("2026-11-30 16:10"))
  let workBack = BoardReset(key: "key-Work", window: "five", at: At.ms("2026-11-30 17:55"))

  func model(_ rows: [BoardRow], order: [BoardReset], now: Int64 = At.now) -> ListModel {
    let file = BoardFile(
      v: 1, builtAt: At.now, lastGoodReadAt: At.now, inUse: rows.first(where: \.inUse)?.key, problems: [],
      entries: [Board(at: At.now, notUpdating: false, rows: rows, resetOrder: order)])
    return listModel(reduce(AppState(), .boardRead(.board(file))), now: now, zone: At.zone, hidden: [])
  }

  @Test func theRowTheBoardNamesCarriesTheTimeUnderTheGaugeOfTheLimitItNames() {
    #expect(resets(model([work, side, client], order: [clientBack])) == ["Client": RowReset(column: 0, text: "4:10 PM")])
  }

  // R51: the board carries every account at a limit, and only the first of them is drawn.
  @Test func ofSeveralFullRowsOnlyTheFirstInTheBoardsOrderCarriesATime() {
    #expect(resets(model([work, side, client], order: [clientBack, workBack])) == ["Client": RowReset(column: 0, text: "4:10 PM")])
    // The app takes the helper's order as it is, and never sorts it again.
    #expect(resets(model([work, side, client], order: [workBack, clientBack])) == ["Work": RowReset(column: 0, text: "5:55 PM")])
  }

  @Test func aResetOnAnotherDayIsUnderItsOwnGaugeAsTheDayAndHour() {
    let held = row("Work", inUse: true, atLimit: true, cells: [cell("five", 100, resetsAt: At.ms("2026-12-02 10:40")), cell("week", 100, resetsAt: At.ms("2026-12-02 10:40")), cell("fable", 100, resetsAt: At.ms("2026-12-02 10:40"))])
    let m = model([held, side], order: [BoardReset(key: "key-Work", window: "week", at: At.ms("2026-12-02 10:40"))])
    #expect(resets(m) == ["Work": RowReset(column: 1, text: "Wed 11 AM")])
    #expect(resets(model([held], order: [BoardReset(key: "key-Work", window: "fable", at: At.ms("2026-12-02 10:40"))])) == ["Work": RowReset(column: 2, text: "Wed 11 AM")])
  }

  // The app decides nothing: full rows with no time named by the board show none.
  @Test func withNoTimeNamedByTheBoardNoRowCarriesOneHoweverManyAreFull() {
    #expect(resets(model([work, side, client], order: [])).isEmpty)
  }

  @Test func aFullRowKeepsItsWordsAndGaugesWhenItCarriesTheTime() {
    let m = model([work, client], order: [workBack, BoardReset(key: "key-Client", window: "five", at: At.ms("2026-11-30 18:10"))])
    #expect(m.body == .rows([
      RowModel(
        id: "key-Work", name: "Work", inUse: true, stale: false, words: .current,
        gauges: [.figure(text: "100", fraction: 1, level: .full), .figure(text: "17", fraction: 0.17, level: .ok), .figure(text: "30", fraction: 0.3, level: .ok)],
        reset: RowReset(column: 0, text: "5:55 PM")),
      RowModel(
        id: "key-Client", name: "Client", inUse: false, stale: false, words: .nothing,
        gauges: [.figure(text: "100", fraction: 1, level: .full), .figure(text: "57", fraction: 0.57, level: .ok), .figure(text: "30", fraction: 0.3, level: .ok)]),
    ]))
  }

  // R56 on a board that has stopped being rewritten: the app never draws a time its own clock has
  // passed, and the next account in the board's order has the time.
  @Test func aTimeThatHasPassedIsNotShownAndOneAMinuteAwayStillIs() {
    let at = clientBack.at
    #expect(resets(model([work, client], order: [clientBack], now: at - 60_000)) == ["Client": RowReset(column: 0, text: "4:10 PM")])
    #expect(resets(model([work, client], order: [clientBack], now: at - 1)) == ["Client": RowReset(column: 0, text: "4:10 PM")])
    #expect(resets(model([work, client], order: [clientBack], now: at)).isEmpty)
    #expect(resets(model([work, client], order: [clientBack], now: at + 3_600_000)).isEmpty)
  }

  @Test func onceTheFirstTimeHasPassedTheNextAccountInTheBoardsOrderHasTheTime() {
    let order = [clientBack, workBack]
    #expect(resets(model([work, client], order: order, now: clientBack.at - 1)) == ["Client": RowReset(column: 0, text: "4:10 PM")])
    #expect(resets(model([work, client], order: order, now: clientBack.at)) == ["Work": RowReset(column: 0, text: "5:55 PM")])
    #expect(resets(model([work, client], order: order, now: workBack.at - 1)) == ["Work": RowReset(column: 0, text: "5:55 PM")])
    #expect(resets(model([work, client], order: order, now: workBack.at)).isEmpty)
  }

  @Test func theOneTimeShownIsTheFirstOfTheOrderStillAhead() {
    let board = Board(at: At.now, notUpdating: false, rows: [], resetOrder: [clientBack, workBack])
    #expect(shownReset(board, now: At.now) == clientBack)
    #expect(shownReset(board, now: clientBack.at - 1) == clientBack)
    #expect(shownReset(board, now: clientBack.at) == workBack)
    #expect(shownReset(board, now: workBack.at) == nil)
    #expect(shownReset(Board(at: At.now, notUpdating: false, rows: []), now: At.now) == nil)
  }

  // The one time belongs to the soonest account: when that row or limit is not on the list, no
  // other row takes it.
  @Test func aTimeForARowOrALimitTheListDoesNotShowIsNotDrawnAnywhere() {
    #expect(resets(model([work, client], order: [BoardReset(key: "key-Gone", window: "five", at: At.ms("2026-11-30 16:10")), workBack])).isEmpty)
    #expect(resets(model([work, client], order: [BoardReset(key: "key-Client", window: "month", at: At.ms("2026-11-30 16:10")), workBack])).isEmpty)
  }

  // A row not read for 8 days draws no bars, so there is no bar for a time to go under.
  @Test func aRowThatShowsNoFiguresCarriesNoTime() {
    let old = row("Archive", atLimit: true, stale: true, notReadSince: At.ms("2026-11-20 09:00"), cells: [cell("five", 100, resetsAt: At.ms("2026-11-30 16:10")), cell("week", 57), cell("fable", 30)])
    #expect(resets(model([work, old], order: [BoardReset(key: "key-Archive", window: "five", at: At.ms("2026-11-30 16:10")), workBack])).isEmpty)
  }

  // Under a bar the time is drawn with no word; by ear a bare time means nothing, so it is said with one.
  @Test func theTimeIsSpokenWithItsWordStraightAfterTheLimitItIsUnder() {
    let m = model([work, client], order: [clientBack, workBack])
    guard case .rows(let rows) = m.body else { Issue.record("no rows"); return }
    #expect(rows.map(\.spoken) == [
      "Work, current, 5 hour 100 percent used, week 17 percent used, Fable 30 percent used",
      "Client, 5 hour 100 percent used, resets 4:10 PM, week 57 percent used, Fable 30 percent used",
    ])
    let held = row("Work", inUse: true, atLimit: true, cells: [cell("five", 100, resetsAt: At.ms("2026-12-02 10:40")), cell("week", 100, resetsAt: At.ms("2026-12-02 10:40")), cell("fable", 100, resetsAt: At.ms("2026-12-02 10:40"))])
    guard case .rows(let other) = model([held], order: [BoardReset(key: "key-Work", window: "week", at: At.ms("2026-12-02 10:40"))]).body else { Issue.record("no rows"); return }
    #expect(other.map(\.spoken) == ["Work, current, 5 hour 100 percent used, week 100 percent used, resets Wed 11 AM, Fable 100 percent used"])
  }
}

// The helper's own boards (tests/fixtures/account-limits-board, written by
// tools/account-limits-board.ts), as the list draws them. Every board is built at 00:53:20 UTC on
// Monday Nov 30.
@Suite struct HelperBoardResetTests {
  let utc = TimeZone(identifier: "UTC")!

  func list(_ file: BoardFile, at now: Int64) -> ListModel {
    listModel(reduce(AppState(), .boardRead(.board(file))), now: now, zone: utc, hidden: [])
  }

  // Three accounts at a limit, the one in use among them: one time, for the account back soonest,
  // and once that time has come the next one back, whose full week holds it until Wednesday.
  @Test func ofThreeAccountsAtALimitTheListShowsOneTimeForTheOneBackSoonestThenTheNext() throws {
    let file = try Fixtures.board("three-at-a-limit.json")
    let first = try #require(file.entries.first)
    #expect(resets(list(file, at: first.at)) == ["user2@example.com": RowReset(column: 0, text: "1:14 AM")])
    #expect(resets(list(file, at: first.at + 19 * 60_000)) == ["user2@example.com": RowReset(column: 0, text: "1:14 AM")])
    let second = try #require(file.entries.dropFirst().first)
    #expect(second.at == first.at + 20 * 60_000)
    #expect(resets(list(file, at: second.at)) == ["user3@example.com (Org A)": RowReset(column: 1, text: "Wed 11 AM")])
  }

  // R56 with the reader stopped: nothing rewrites the board, its last entry stays, and the list
  // still moves the time on to the next account as each time passes.
  @Test func onABoardNobodyRewritesTheTimeMovesToTheNextAccountAsEachTimePasses() throws {
    let file = try Fixtures.board("three-at-a-limit.json")
    let last = try #require(file.entries.last)
    #expect(last.notUpdating)
    #expect(last.resetOrder.map(\.key).count == 2)
    let wednesday = try #require(last.resetOrder.first).at
    let thursday = try #require(last.resetOrder.last).at
    #expect(resets(list(file, at: last.at + 3_600_000)) == ["user3@example.com (Org A)": RowReset(column: 1, text: "Wed 11 AM")])
    // On the day itself the same reset reads as its time, 20 seconds past 10:40 being 10:41.
    #expect(resets(list(file, at: wednesday - 1)) == ["user3@example.com (Org A)": RowReset(column: 1, text: "10:41 AM")])
    #expect(resets(list(file, at: wednesday)) == ["user1@example.com (Org B)": RowReset(column: 1, text: "Thu 1 AM")])
    #expect(resets(list(file, at: thursday - 1)) == ["user1@example.com (Org B)": RowReset(column: 1, text: "12:54 AM")])
    #expect(resets(list(file, at: thursday)).isEmpty)
  }

  @Test func whileTheWeekIsFullTheTimeIsUnderTheWeekGaugeThenUnderTheLimitThatItselfReadFull() throws {
    let file = try Fixtures.board("week-full.json")
    let first = try #require(file.entries.first)
    #expect(resets(list(file, at: first.at)) == ["user1@example.com (Org B)": RowReset(column: 1, text: "1:14 AM")])
    let after = try #require(file.entries.first { !$0.notUpdating && $0.at > first.at })
    #expect(resets(list(file, at: after.at)) == ["user3@example.com (Org A)": RowReset(column: 0, text: "3:54 AM")])
  }

  // R51 and R54 over every board the helper writes, at every instant its timeline holds: at most one
  // row carries a time, it is the row and the limit the board names, and no row says back at.
  @Test(arguments: try Fixtures.boardNames())
  func onEveryBoardTheHelperWritesAtMostOneRowCarriesATimeAndItIsTheOneTheBoardNames(name: String) throws {
    let file = try Fixtures.board(name)
    for entry in file.entries {
      guard case .rows(let rows) = list(file, at: entry.at).body else { continue }
      let timed = rows.filter { $0.reset != nil }
      #expect(timed.count <= 1, "\(name) at \(entry.at): \(timed.map(\.name)) each carry a time")
      // At its own instant an entry's first time is still ahead: the helper carries none that has passed.
      #expect(entry.resetOrder.allSatisfy { $0.at > entry.at }, "\(name) at \(entry.at) carries a time that has passed")
      if let named = entry.resetOrder.first {
        #expect(timed.map(\.id) == [named.key], "\(name) at \(entry.at): the board names \(named.key)")
        #expect(timed.first?.reset?.column == limitColumns.firstIndex { $0.window == named.window })
        // The time is under a gauge that reads full.
        if let row = timed.first, let reset = row.reset, case .figure(_, _, let level) = row.gauges[reset.column] {
          #expect(level == .full, "\(name) at \(entry.at): the time is under a gauge that is not full")
        } else {
          Issue.record("\(name) at \(entry.at): the time is under no figure")
        }
      } else {
        #expect(timed.isEmpty, "\(name) at \(entry.at): the board names no time")
      }
      for row in rows { #expect(!row.words.text.contains("back at") && !row.spoken.contains("back at"), "\(name): \(row.spoken)") }
    }
  }

  @Test func theBoardsTriedHoldAFullRowWithATimeAndFullRowsWithout() throws {
    var withTime = 0
    var fullWithout = 0
    for name in try Fixtures.boardNames() {
      let file = try Fixtures.board(name)
      for entry in file.entries {
        guard case .rows(let rows) = list(file, at: entry.at).body else { continue }
        for row in rows where row.gauges.contains(where: { if case .figure(_, _, .full) = $0 { true } else { false } }) {
          if row.reset == nil { fullWithout += 1 } else { withTime += 1 }
        }
      }
    }
    #expect(withTime >= 6 && fullWithout >= 4, "\(withTime) full rows carried a time and \(fullWithout) did not")
  }
}
