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
    #expect(RowWords.backAt("4:10 PM").text == "back at 4:10 PM")
    #expect(RowWords.lastSeen("Nov 20").text == "last seen Nov 20")
    #expect(RowWords.notReadYet.text == "not read yet")
    #expect(RowWords.reading.text == "reading\u{2026}")
    #expect(RowWords.notReadAsOf("9:14 AM").text == "not read, as of 9:14 AM")
    #expect(RowWords.signInAgain.text == "sign in again")
  }

  @Test func onlyUseByIsGreenAndOnlySignInAgainIsAProblem() {
    #expect(RowWords.useBy("8:40 PM").tone == .useFirst)
    #expect(RowWords.signInAgain.tone == .problem)
    let plain: [RowWords] = [.nothing, .current, .asOf("x"), .backAt("x"), .lastSeen("x"), .notReadYet, .reading, .notReadAsOf("x")]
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

  @Test func anAccountAtALimitSaysBackAtThatLimitsReset() {
    let client = row("Client", atLimit: true, cells: [cell("five", 100, resetsAt: At.ms("2026-11-30 16:10")), cell("week", 57, resetsAt: At.ms("2026-12-03 09:00"))])
    #expect(words(client) == .backAt("4:10 PM"))
  }

  @Test func twoFullLimitsSayBackAtTheLaterReset() {
    let both = row("Client", atLimit: true, cells: [cell("five", 100, resetsAt: At.ms("2026-11-30 16:10")), cell("week", 100, resetsAt: At.ms("2026-11-30 21:30"))])
    #expect(words(both) == .backAt("9:30 PM"))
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

  // When two apply, the order is: last seen, not read yet, as of, current, back at, use by.
  @Test func anOldFigureIsSaidBeforeCurrentBackAtAndUseBy() {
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

  @Test func aTimeOnAnotherDayCarriesItsWeekdayAndAFarOneIsItsDate() {
    let when = WhenWords(zone: At.zone, now: At.now)
    #expect(when.time(At.ms("2026-11-30 00:00")) == "12:00 AM")
    #expect(when.time(At.ms("2026-11-30 23:59")) == "11:59 PM")
    #expect(when.time(At.ms("2026-11-29 21:14")) == "Sun 9:14 PM")
    #expect(when.time(At.ms("2026-12-01 08:40")) == "Tue 8:40 AM")
    #expect(when.time(At.ms("2026-12-06 08:40")) == "Sun 8:40 AM")
    #expect(when.time(At.ms("2026-12-07 08:40")) == "Dec 7")
    #expect(when.time(At.ms("2026-11-23 09:14")) == "Nov 23")
  }

  @Test func timesAreWrittenInTheZoneGiven() throws {
    let utc = try #require(TimeZone(identifier: "UTC"))
    let tokyo = try #require(TimeZone(identifier: "Asia/Tokyo"))
    let reset = At.ms("2026-11-30 16:10")
    let client = row("Client", atLimit: true, cells: [cell("five", 100, resetsAt: reset)])
    #expect(words(client, zone: utc) == .backAt("9:10 PM"))
    // Monday afternoon in New York is already Tuesday in Tokyo, where the reset is also on Tuesday.
    #expect(words(client, zone: tokyo) == .backAt("6:10 AM"))
  }
}
