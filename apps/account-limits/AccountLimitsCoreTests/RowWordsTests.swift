import Foundation
import Testing
@testable import AccountLimitsCore

@Suite struct RowWordsTests {
  let fresh = [cell("five", 12), cell("week", 35)]

  func words(_ row: BoardRow, now: Int64 = At.now, zone: TimeZone = At.zone) -> RowWords {
    rowWords(for: row, now: now, zone: zone)
  }

  @Test func theWordsAreTheSettledSet() {
    #expect(RowWords.nothing.text == "")
    #expect(RowWords.current.text == "current")
    #expect(RowWords.useBy("8:40 PM").text == "use by 8:40 PM")
    #expect(RowWords.asOf("9:14 AM").text == "as of 9:14 AM")
    #expect(RowWords.lastSeen("Nov 20").text == "last seen Nov 20")
    #expect(RowWords.notReadYet.text == "not read yet")
    #expect(RowWords.reading.text == "reading\u{2026}")
    #expect(RowWords.notReadAsOf("9:14 AM").text == "not read, as of 9:14 AM")
    #expect(RowWords.signInAgain.text == "sign in again")
  }

  @Test func onlyUseByIsGreenAndOnlySignInAgainIsAProblem() {
    #expect(RowWords.useBy("8:40 PM").tone == .useFirst)
    #expect(RowWords.signInAgain.tone == .problem)
    let plain: [RowWords] = [.nothing, .current, .asOf("x"), .lastSeen("x"), .notReadYet, .reading, .notReadAsOf("x")]
    for words in plain { #expect(words.tone == .plain) }
  }

  @Test func theAccountInUseSaysCurrent() {
    #expect(words(row("Work", inUse: true, cells: fresh)) == .current)
  }

  @Test func anAccountWithNothingToSaySaysNothing() {
    #expect(words(row("Studio", cells: fresh)) == .nothing)
  }

  @Test func anAccountToUseFirstSaysUseByItsWeeklyReset() {
    let side = row("Side", useFirst: true, cells: [cell("five", 12, resetsAt: At.ms("2026-11-30 17:00")), cell("week", 35, resetsAt: At.ms("2026-11-30 20:40"))])
    #expect(words(side) == .useBy("8:40 PM"))
  }

  // When an account at a limit is back is drawn under a bar, for one row of a surface, and is never
  // among the words after a name.
  @Test func anAccountAtALimitSaysNothingAfterItsNameAboutWhenItIsBack() {
    let client = row("Client", atLimit: true, cells: [cell("five", 100, resetsAt: At.ms("2026-11-30 16:10")), cell("week", 57, resetsAt: At.ms("2026-12-03 09:00"))])
    #expect(words(client) == .nothing)
    let both = row("Client", atLimit: true, cells: [cell("five", 100, resetsAt: At.ms("2026-11-30 16:10")), cell("week", 100, resetsAt: At.ms("2026-11-30 21:30"))])
    #expect(words(both) == .nothing)
  }

  @Test func aFullRowKeepsTheWordsItHasForAnotherReason() {
    let old = At.ms("2026-11-30 13:16")
    let client = row("Client", atLimit: true, cells: [cell("five", 100, resetsAt: At.ms("2026-11-30 16:10"), readAt: old), cell("week", 57)])
    #expect(words(client) == .asOf("1:16 PM"))
    #expect(words(row("Work", inUse: true, atLimit: true, cells: [cell("five", 100, resetsAt: At.ms("2026-11-30 17:55")), cell("week", 17)])) == .current)
  }

  @Test func noRowSaysBackAtWhateverItsFlagsAndTimes() {
    let reset = At.ms("2026-11-30 16:10")
    let read = At.ms("2026-11-30 13:16")
    let since = At.ms("2026-11-20 08:30")
    var said = Set<String>()
    // Every mix of the flags a board row carries, over cells that are full, part used and unread.
    for flags in 0..<32 {
      let on = { (bit: Int) in flags & (1 << bit) != 0 }
      for cells in [
        [cell("five", 100, resetsAt: reset), cell("week", 57, resetsAt: reset)],
        [cell("five", 100, resetsAt: reset, readAt: read), cell("week", 100, resetsAt: reset)],
        [cell("five", 100), cell("week", 100), cell("fable", 100)],
        [cell("five", 12, resetsAt: reset), cell("week", 35, resetsAt: reset)],
        [cell("five", nil), cell("week", nil)],
      ] {
        let one = row("Client", inUse: on(0), useFirst: on(1), atLimit: on(2), neverRead: on(3), stale: on(4), notReadSince: on(4) ? since : nil, cells: cells)
        let text = words(one).text
        said.insert(text.components(separatedBy: " ").prefix(2).joined(separator: " "))
        #expect(!text.lowercased().contains("back"), "\(text)")
      }
    }
    // The rows above reach every kind of words a board row can say today.
    #expect(said == ["", "current", "use by", "as of", "last seen", "not read"])
  }

  @Test func aFullLimitWithNoResetTimeSaysNothingRatherThanAGuess() {
    let unknown = row("Client", atLimit: true, cells: [cell("five", 100), cell("week", 100, resetsAt: At.ms("2026-11-30 21:30"))])
    #expect(words(unknown) == .nothing)
  }

  @Test func anOldFigureSaysAsOfItsReadTimeAndTheOlderOfTwo() {
    let personal = row("Personal", cells: [cell("five", 8, readAt: At.ms("2026-11-30 11:02")), cell("week", 22, readAt: At.ms("2026-11-30 09:14"))])
    #expect(words(personal) == .asOf("9:14 AM"))
    let one = row("Personal", cells: [cell("five", 8), cell("week", 22, readAt: At.ms("2026-11-30 13:12"))])
    #expect(words(one) == .asOf("1:12 PM"))
  }

  @Test func anAccountNotReadForDaysSaysLastSeenItsDate() {
    let since = At.ms("2026-11-20 08:30")
    let archive = row("Archive", stale: true, notReadSince: since, cells: [cell("five", 0, readAt: since), cell("week", 40, readAt: since)])
    #expect(words(archive) == .lastSeen("Nov 20"))
  }

  @Test func anAccountWithNoFigureAtAllSaysNotReadYet() {
    #expect(words(row("Pilot", neverRead: true, cells: [cell("five", nil), cell("week", nil)])) == .notReadYet)
    #expect(words(row("Pilot", neverRead: true, cells: [cell("five", nil), cell("week", nil), cell("fable", nil)])) == .notReadYet)
  }

  // The neverRead flag is set when any one limit lacks a figure, so it is not what decides these words.
  @Test func notReadYetComesFromTheCellsWhateverTheRowsFlagSays() {
    #expect(words(row("Pilot", neverRead: false, cells: [cell("five", nil), cell("week", nil)])) == .notReadYet)
    #expect(words(row("Pilot", inUse: true, neverRead: false, cells: [])) == .notReadYet)
    #expect(words(row("Side", useFirst: true, neverRead: true, cells: [cell("five", 12), cell("week", 35, resetsAt: At.ms("2026-11-30 20:40")), cell("fable", nil)])) == .useBy("8:40 PM"))
  }

  @Test func oneLimitWithNoFigureAmongOthersDoesNotSayNotReadYet() {
    let side = row("Side", neverRead: true, cells: [cell("five", 12), cell("week", 35), cell("fable", nil)])
    #expect(words(side) == .nothing)
    #expect(words(row("Work", inUse: true, neverRead: true, cells: [cell("five", 12), cell("week", 35), cell("fable", nil)])) == .current)
  }

  // When two apply, the order is: last seen, not read yet, as of, current, use by.
  @Test func anOldFigureIsSaidBeforeCurrentAndUseBy() {
    let old = At.ms("2026-11-30 13:19")
    #expect(words(row("Work", inUse: true, cells: [cell("five", 82, readAt: old), cell("week", 15, readAt: old)])) == .asOf("1:19 PM"))
    #expect(words(row("Client", atLimit: true, cells: [cell("five", 100, resetsAt: At.ms("2026-11-30 16:10"), readAt: old), cell("week", 57)])) == .asOf("1:19 PM"))
    #expect(words(row("Side", useFirst: true, cells: [cell("five", 12), cell("week", 35, resetsAt: At.ms("2026-11-30 20:40"), readAt: old)])) == .asOf("1:19 PM"))
  }

  @Test func lastSeenIsSaidBeforeAnOldFigure() {
    let since = At.ms("2026-11-20 08:30")
    #expect(words(row("Archive", inUse: true, atLimit: true, stale: true, notReadSince: since, cells: [cell("five", 100, readAt: since)])) == .lastSeen("Nov 20"))
  }

  @Test func theAccountInUseAtALimitSaysCurrent() {
    let work = row("Work", inUse: true, atLimit: true, cells: [cell("five", 100, resetsAt: At.ms("2026-11-30 16:10")), cell("week", 17)])
    #expect(words(work) == .current)
  }

  // A time is written as the account room card writes it (clockText in the account room mod's
  // room.ts), so one figure's time reads the same on both. `now` is Monday Nov 30, 3:12 PM.
  let when = WhenWords(zone: At.zone, now: At.now)

  @Test func aTimeTodayIsTheBareClockTime() {
    #expect(when.time(At.ms("2026-11-30 15:09")) == "3:09 PM")
    #expect(when.time(At.ms("2026-11-30 00:01")) == "12:01 AM")
    #expect(when.time(At.ms("2026-11-30 23:59")) == "11:59 PM")
    #expect(when.time(At.ms("2026-11-30 12:30")) == "12:30 PM")
  }

  @Test func aTimeOnTheHourLeavesItsMinutesOut() {
    #expect(when.time(At.ms("2026-11-30 09:00")) == "9 AM")
    #expect(when.time(At.ms("2026-11-30 00:00")) == "12 AM")
    #expect(when.time(At.ms("2026-11-30 12:00")) == "12 PM")
    #expect(when.time(At.ms("2026-12-03 09:00")) == "Thu 9 AM")
  }

  @Test func aTimeOnAnotherDayLessThanSixDaysBackCarriesItsWeekday() {
    #expect(when.time(At.ms("2026-11-29 21:14")) == "Sun 9:14 PM")
    #expect(when.time(At.ms("2026-11-28 15:09")) == "Sat 3:09 PM")
    // One minute short of six days.
    #expect(when.time(At.ms("2026-11-24 15:13")) == "Tue 3:13 PM")
  }

  // A weekday alone would name a day of this week, and an old figure must not read as a recent one.
  @Test func aTimeSixDaysBackOrMoreIsItsDateAndTime() {
    #expect(when.time(At.ms("2026-11-24 15:12")) == "Nov 24, 3:12 PM")
    #expect(when.time(At.ms("2026-09-27 15:09")) == "Sep 27, 3:09 PM")
    #expect(when.time(At.ms("2026-01-02 09:00")) == "Jan 2, 9 AM")
  }

  @Test func aTimeSixDaysBackOrMoreInAnotherYearCarriesItsYear() {
    #expect(when.time(At.ms("2025-09-27 15:09")) == "Sep 27 2025, 3:09 PM")
    let january = WhenWords(zone: At.zone, now: At.ms("2027-01-03 10:00"))
    #expect(january.time(At.ms("2026-12-27 15:09")) == "Dec 27 2026, 3:09 PM")
    // Less than six days back keeps its weekday across the new year.
    #expect(january.time(At.ms("2026-12-30 15:09")) == "Wed 3:09 PM")
  }

  // A reset is at most a week off, so the card never writes a coming time as a date.
  @Test func aComingTimeOnAnotherDayCarriesItsWeekdayHoweverFarOff() {
    #expect(when.time(At.ms("2026-12-01 08:40")) == "Tue 8:40 AM")
    #expect(when.time(At.ms("2026-12-06 08:40")) == "Sun 8:40 AM")
    #expect(when.time(At.ms("2026-12-07 20:40")) == "Mon 8:40 PM")
  }

  @Test func lastSeenIsAlwaysTheDateAlone() {
    let lastYear = At.ms("2025-11-20 08:30")
    #expect(words(row("Archive", stale: true, notReadSince: lastYear, cells: [])) == .lastSeen("Nov 20"))
    let yesterday = At.ms("2026-11-29 08:30")
    #expect(words(row("Archive", stale: true, notReadSince: yesterday, cells: [])) == .lastSeen("Nov 29"))
  }

  // The stale flag is the helper's and is trusted: a stale row's old figures are never dated or
  // spoken for, even when the board gives no day it was last seen.
  @Test func aStaleRowWithNoDayItWasLastSeenSaysNothingAboutItsOldFigures() {
    let old = At.ms("2026-11-20 08:30")
    #expect(words(row("Archive", stale: true, cells: [cell("five", 0, readAt: old), cell("week", 40, readAt: old)])) == .nothing)
    #expect(words(row("Archive", inUse: true, stale: true, cells: [cell("five", 12), cell("week", 35)])) == .nothing)
    #expect(words(row("Archive", stale: true, cells: [])) == .nothing)
  }

  @Test func timesAreWrittenInTheZoneGiven() throws {
    let utc = try #require(TimeZone(identifier: "UTC"))
    let tokyo = try #require(TimeZone(identifier: "Asia/Tokyo"))
    let read = At.ms("2026-11-30 16:10")
    let client = row("Client", cells: [cell("five", 50, readAt: read)])
    #expect(words(client, zone: utc) == .asOf("9:10 PM"))
    // Monday afternoon in New York is already Tuesday in Tokyo, where the figure was also read on Tuesday.
    #expect(words(client, zone: tokyo) == .asOf("6:10 AM"))
  }
}
