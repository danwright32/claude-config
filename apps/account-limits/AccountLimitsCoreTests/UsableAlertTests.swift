import AppKit
import Foundation
import SwiftUI
import Testing
@testable import AccountLimitsCore

// The alert that another account can be used while the account in use is at a limit: what raises
// it, which account and limit it names, its words, the dot on the menu bar item, and everything
// that ends it. The accounts are invented. No notification is sent and nothing is shown: the
// notifier is given a stand in for the system, and every picture is drawn offscreen.

/// Keeps what the notifier said of the alert, in order: its title while it is up, and nil.
final class AlertsSaid: @unchecked Sendable {
  private let lock = NSLock()
  private var kept: [String?] = []
  func add(_ alert: UsableAlert?) { lock.withLock { kept.append(alert?.title) } }
  var all: [String?] { lock.withLock { kept } }
}

@Suite struct UsableAlertTests {
  // MARK: invented boards

  /// A row as the board holds it: its 5 hour, weekly and Fable figures, where nil is a limit that
  /// was never read. `readAt` is set on a row whose figures are old.
  static func account(
    _ name: String, inUse: Bool = false, five: Double?, week: Double?, fable: Double? = nil, readAt: Int64? = nil, stale: Bool = false
  ) -> BoardRow {
    row(name, inUse: inUse, stale: stale, cells: [
      cell("five", five, readAt: five == nil ? nil : readAt), cell("week", week, readAt: week == nil ? nil : readAt),
      cell("fable", fable, readAt: fable == nil ? nil : readAt),
    ])
  }

  static func board(_ rows: [BoardRow]) -> Board { Board(at: At.now, notUpdating: false, rows: rows) }

  static func decide(_ rows: [BoardRow], hidden: Set<String> = [], remembered: UsableKept? = nil) -> UsableDecision {
    decideUsableAlert(board: board(rows), hidden: hidden, now: At.now, zone: At.zone, remembered: remembered)
  }

  static func facts(_ rows: [BoardRow], hidden: Set<String> = []) -> NoticeFacts {
    NoticeFacts(now: At.now, awakeMs: 0, board: board(rows), hidden: hidden)
  }

  /// Work is in use with its 5 hour limit full, and Side has room.
  static let full = [account("Work", inUse: true, five: 100, week: 17), account("Side", five: 40, week: 30)]
  /// The same accounts once Work has room again.
  static let room = [account("Work", inUse: true, five: 60, week: 17), account("Side", five: 40, week: 30)]
  static let workUp = UsableKept(inUse: "key-Work", ended: false)
  static let sideNamed = UsableAlert(inUse: "key-Work", inUseName: "Work", limit: "5 hour", account: "key-Side", name: "Side", lastRead: nil)

  /// Walks `decideNotices` over these facts in turn, from an empty memory, and gives back every
  /// decision.
  static func walk(_ steps: [NoticeFacts], from memory: NoticeMemory = NoticeMemory()) -> [NoticeDecision] {
    var memory = memory
    return steps.map { step in
      let decided = decideNotices(step, memory, zone: At.zone)
      memory = decided.memory
      return decided
    }
  }

  // MARK: R72: what raises the alert, and what ends it

  @Test func theAlertComesUpWhileTheAccountInUseIsFullAndAnotherShownAccountCanBeUsedAndStaysUpUntilItIsEnded() {
    let up = Self.decide(Self.full)
    #expect(up.alert == Self.sideNamed)
    #expect(up.remembered == Self.workUp)
    // It stays up for as long as nothing ends it.
    var remembered = up.remembered
    for _ in 0..<5 {
      let again = Self.decide(Self.full, remembered: remembered)
      #expect(again.alert == Self.sideNamed)
      remembered = again.remembered
    }
    #expect(remembered == Self.workUp)

    // Ended by switching accounts: Side is now the one in use, and it has room.
    let switched = Self.decide([Self.account("Side", inUse: true, five: 40, week: 30), Self.account("Work", five: 100, week: 17)], remembered: remembered)
    #expect(switched.alert == nil)
    #expect(switched.remembered == nil)

    // Ended by the account in use no longer being at 100%.
    let eased = Self.decide(Self.room, remembered: remembered)
    #expect(eased.alert == nil)
    #expect(eased.remembered == nil)

    // Ended by the person: the menu bar item, the list or the notification.
    let ended = endedByPerson(NoticeMemory(kept: NoticeRecord(sent: ["usable"], usable: remembered)))
    #expect(ended.memory.kept.usable == UsableKept(inUse: "key-Work", ended: true))
    #expect(ended.withdraw == [.usable])
    #expect(ended.usable == nil)
    #expect(Self.decide(Self.full, remembered: ended.memory.kept.usable).alert == nil)
  }

  @Test(arguments: [
    (five: 100.0, week: 17.0, fable: 30.0, limit: "5 hour"), (five: 20.0, week: 100.0, fable: 30.0, limit: "weekly"),
    (five: 20.0, week: 17.0, fable: 100.0, limit: "Fable"),
  ])
  func anyOneLimitAt100PercentOnTheAccountInUseRaisesTheAlertAndIsTheLimitNamed(five: Double, week: Double, fable: Double, limit: String) {
    let rows = [Self.account("Work", inUse: true, five: five, week: week, fable: fable), Self.account("Side", five: 40, week: 30, fable: 10)]
    #expect(Self.decide(rows).alert?.limit == limit)
  }

  // A full week fills the other gauges, so when it is among the full limits it is the one to name.
  @Test func whenSeveralLimitsAreFullTheWeekIsNamedAndOtherwiseTheFirstInTheListsOrder() {
    let other = Self.account("Side", five: 40, week: 30, fable: 10)
    #expect(Self.decide([Self.account("Work", inUse: true, five: 100, week: 100, fable: 100), other]).alert?.limit == "weekly")
    #expect(Self.decide([Self.account("Work", inUse: true, five: 100, week: 20, fable: 100), other]).alert?.limit == "5 hour")
  }

  @Test func withNoOtherAccountThatCanBeUsedNoAlertComesUp() {
    let work = Self.account("Work", inUse: true, five: 100, week: 17)
    #expect(Self.decide([work]).alert == nil)
    #expect(Self.decide([work, Self.account("Side", five: 100, week: 30)]).alert == nil, "an account at a limit was named")
    #expect(Self.decide([work, Self.account("Side", five: nil, week: nil)]).alert == nil, "an account never read was named")
    #expect(Self.decide([work, Self.account("Side", five: 40, week: 30, stale: true)]).alert == nil, "an account whose figures the list does not draw was named")
    // The alert that was up is forgotten, so it comes up again when an account can be used.
    #expect(Self.decide([work, Self.account("Side", five: 100, week: 30)], remembered: Self.workUp).remembered == nil)
  }

  @Test func anAccountInUseWhoseFiguresTheListDoesNotDrawRaisesNoAlert() {
    let side = Self.account("Side", five: 40, week: 30)
    #expect(Self.decide([Self.account("Work", inUse: true, five: 100, week: 17, stale: true), side]).alert == nil)
    #expect(Self.decide([Self.account("Work", five: 100, week: 17), side]).alert == nil, "no account is in use")
  }

  // R72, still possible.
  @MainActor
  @Test func withNoAlertUpTheItemShowsItsThreeGaugesWithNoDotAndNothingIsSent() throws {
    let decided = decideNotices(Self.facts(Self.room), NoticeMemory(), zone: At.zone)
    #expect(decided.send == [])
    #expect(decided.usable == nil)
    #expect(decided.withdraw == [])
    #expect(decided.memory.kept == NoticeRecord())

    let button = FakeButton()
    let painter = MenuBarItemPainter(button: button)
    painter.show(fractions: [0.6, 0.17, 0])
    painter.setAlert(decided.usable?.title)
    #expect(!painter.shown.marked)
    #expect(button.spoken == "Claude limits")
    let dark = try #require(DesignBar.dark.appearance)
    let picture = try Picture.draw(try #require(button.image), in: dark)
    let scale = Picture.scale, dot = MenuBarItemLook.dot
    let inTheCorner = picture.box(
      columns: Int(dot.minX) * scale..<Int(dot.maxX) * scale, rows: Int(dot.minY) * scale..<Int(dot.maxY) * scale, alpha: { (alpha: UInt8) -> Bool in alpha > 0 })
    #expect(inTheCorner == nil, "something is drawn where the dot goes")
    // The three gauges are there: each one's track is drawn across the middle of the picture.
    for top in [3.5, 8.5, 13.5] {
      #expect(picture.rgba(picture.width / 2, Int((top + 1.5) * Double(scale)))[3] > 0, "no gauge \(top) points down")
    }
  }

  // MARK: R73: an ended alert stays away, and the notification is sent once each time

  @Test func anAlertThatWasEndedStaysAwayUntilTheAccountInUseHasRoomOrChangesAndItsNotificationIsSentOnceEachTimeItComesUp() {
    let up = Self.walk([Self.facts(Self.full), Self.facts(Self.full), Self.facts(Self.full)])
    #expect(up.map { $0.send.map(\.problem) } == [[.usable], [], []], "the notification was not sent once")
    #expect(up.map { $0.usable == Self.sideNamed } == [true, true, true])

    let ended = endedByPerson(up[2].memory)
    #expect(ended.memory.kept.usable == UsableKept(inUse: "key-Work", ended: true))
    // Still full, and then with another account to name: it does not come back.
    let third = Self.full + [Self.account("Third", five: 5, week: 5)]
    let sideFullToo = [Self.full[0], Self.account("Side", five: 100, week: 30), Self.account("Third", five: 5, week: 5)]
    let away = Self.walk([Self.facts(Self.full), Self.facts(third), Self.facts(sideFullToo), Self.facts(Self.full)], from: ended.memory)
    #expect(away.map(\.send) == [[], [], [], []])
    #expect(away.map(\.usable) == [nil, nil, nil, nil])
    #expect(away[3].memory.kept.usable == UsableKept(inUse: "key-Work", ended: true))

    // The account in use stops being at 100%: the ending is forgotten.
    #expect(Self.walk([Self.facts(Self.room)], from: away[3].memory)[0].memory.kept.usable == nil)
    // He switches accounts, to one that is full too while Work can be used again: a new alert.
    let onSide = [Self.account("Side", inUse: true, five: 100, week: 30), Self.account("Work", five: 0, week: 17)]
    let switched = Self.walk([Self.facts(onSide)], from: away[3].memory)[0]
    #expect(switched.send.map(\.title) == ["Work can be used"])
    #expect(switched.memory.kept.usable == UsableKept(inUse: "key-Side", ended: false))
  }

  // R73, still possible.
  @Test func theAlertComesUpAgainTheNextTimeTheAccountInUseFills() {
    let first = Self.walk([Self.facts(Self.full)])[0]
    let ended = endedByPerson(first.memory)
    let later = Self.walk([Self.facts(Self.full), Self.facts(Self.room), Self.facts(Self.full), Self.facts(Self.full)], from: ended.memory)
    #expect(later.map { $0.send.map(\.problem) } == [[], [], [.usable], []])
    #expect(later.map { $0.usable != nil } == [false, false, true, true])
    // One that was never ended, and went down because the account in use got room, comes up again too.
    let unended = Self.walk([Self.facts(Self.full), Self.facts(Self.room), Self.facts(Self.full)])
    #expect(unended.map { $0.send.count } == [1, 0, 1])
    #expect(unended[1].withdraw == [.usable], "the first notification was left in Notification Center")
  }

  // The alert did not go down, so nothing more is sent, whoever it names now.
  @Test func whileTheAlertStaysUpAChangeOfTheAccountNamedSendsNothingMore() {
    let sideFullToo = [Self.full[0], Self.account("Side", five: 100, week: 30), Self.account("Third", five: 5, week: 5)]
    let steps = Self.walk([Self.facts(Self.full + [Self.account("Third", five: 5, week: 5)]), Self.facts(sideFullToo)])
    #expect(steps.map { $0.send.count } == [1, 0])
    #expect(steps.map { $0.usable?.name } == ["Side", "Third"])
    #expect(steps[1].withdraw == [])
  }

  @Test func withNoBoardKnownNothingRememberedOfTheAlertChanges() {
    let up = Self.walk([Self.facts(Self.full)])[0]
    let unknown = decideNotices(NoticeFacts(now: At.now, awakeMs: 0, hidden: []), up.memory, zone: At.zone)
    #expect(unknown.memory == up.memory)
    #expect(unknown.send == [] && unknown.withdraw == [])
    #expect(up.memory.kept.sent == ["usable"])
  }

  // MARK: R74: hidden accounts, and which account is named

  @Test func aHiddenAccountNeverRaisesTheAlertAndIsNeverNamedAndTheAccountNamedIsTheHighestInTheListsOrder() {
    let rows = [
      Self.account("Work", inUse: true, five: 100, week: 17), Self.account("Personal", five: 30, week: 30), Self.account("Side", five: 40, week: 30),
      Self.account("Third", five: 5, week: 5),
    ]
    #expect(Self.decide(rows).alert?.name == "Personal", "the first row with room was not the one named")
    #expect(Self.decide(rows, hidden: ["key-Personal"]).alert?.name == "Side")
    #expect(Self.decide(rows, hidden: ["key-Personal", "key-Side"]).alert?.name == "Third")
    #expect(Self.decide(rows, hidden: ["key-Personal", "key-Side", "key-Third"]).alert == nil, "hidden accounts alone raised the alert")
    // The account in use is shown while it is hidden, and no notification is about it all the same.
    #expect(Self.decide(rows, hidden: ["key-Work"]).alert == nil)

    // Whichever accounts are hidden, none of them is the one in the title or the body.
    let keys = rows.map(\.key)
    for mask in 0..<(1 << keys.count) {
      let hidden = Set(keys.indices.filter { mask & (1 << $0) != 0 }.map { (index: Int) -> String in keys[index] })
      let decided = decideNotices(Self.facts(rows, hidden: hidden), NoticeMemory(), zone: At.zone)
      for notice in decided.send {
        for row in rows where hidden.contains(row.key) {
          #expect(!notice.title.contains(row.name) && !notice.body.contains(row.name), "\(row.name) is hidden and the notification says \(notice.title). \(notice.body)")
        }
      }
      if let alert = decided.usable {
        #expect(!hidden.contains(alert.account) && !hidden.contains(alert.inUse))
        // The one named is the first row the list shows, after the one in use, that has room.
        let shown = shownOn(Self.board(rows), hidden: hidden).rows.filter { (row: BoardRow) -> Bool in !row.inUse }
        #expect(alert.account == shown.first?.key)
      }
    }
  }

  // R74, still possible.
  @Test func aShownAccountRaisesTheAlertWhileAHiddenAccountCanAlsoBeUsed() {
    let rows = Self.full + [Self.account("Personal", five: 1, week: 1)]
    let decided = decideNotices(Self.facts(rows, hidden: ["key-Personal"]), NoticeMemory(), zone: At.zone)
    #expect(decided.usable == Self.sideNamed)
    #expect(decided.send.map(\.title) == ["Side can be used"])
  }

  // MARK: R75: the Fable limit alone

  @Test func whenFableAloneIsFullAnotherAccountCountsOnlyIfItsFableLimitWasReadAndHasRoom() {
    let work = Self.account("Work", inUse: true, five: 20, week: 30, fable: 100)
    let neverRead = Self.account("Side", five: 10, week: 10)
    let fableFull = Self.account("Third", five: 10, week: 10, fable: 100)
    let fableRoom = Self.account("Fourth", five: 10, week: 10, fable: 40)
    #expect(Self.decide([work, neverRead]).alert == nil, "an account whose Fable limit was never read was named")
    #expect(Self.decide([work, fableFull]).alert == nil, "an account whose Fable limit is full was named")
    #expect(Self.decide([work, neverRead, fableFull, fableRoom]).alert?.name == "Fourth")
    #expect(Self.decide([work, neverRead, fableFull, fableRoom]).alert?.limit == "Fable")
    // With another limit full as well, an account counts on the limits that were read, as in the list.
    let fiveToo = Self.account("Work", inUse: true, five: 100, week: 30, fable: 100)
    #expect(Self.decide([fiveToo, neverRead, fableRoom]).alert?.name == "Side")
  }

  // R75, still possible.
  @Test func anAccountWithFableRoomRaisesTheAlertWhenFableAloneIsFull() {
    let rows = [Self.account("Work", inUse: true, five: 20, week: 30, fable: 100), Self.account("Side", five: 10, week: 10, fable: 99)]
    let decided = decideNotices(Self.facts(rows), NoticeMemory(), zone: At.zone)
    #expect(decided.send.map(\.title) == ["Side can be used"])
    #expect(decided.send.map(\.body) == ["Work is at its Fable limit. Switch to Side to keep going."])
  }

  // MARK: R76: the words, for fresh figures and for old ones

  @Test func oldFiguresSayShouldBeUsableAndWhenTheyWereLastReadAndFreshFiguresSayCanBeUsed() throws {
    let fresh = decideNotices(Self.facts(Self.full), NoticeMemory(), zone: At.zone)
    #expect(fresh.send == [Notice(problem: .usable, title: "Side can be used", body: "Work is at its 5 hour limit. Switch to Side to keep going.")])

    let read = At.ms("2026-11-30 09:14")
    let oldSide = Self.account("Side", five: 40, week: 30, readAt: read)
    let old = decideNotices(Self.facts([Self.full[0], oldSide]), NoticeMemory(), zone: At.zone)
    #expect(old.send == [Notice(
      problem: .usable, title: "Side should be usable",
      body: "Work is at its 5 hour limit. Side's figures were last read at 9:14 AM, so check them after you switch.")])
    // The time is the one the list writes on Side's row, in the list's own words.
    #expect(rowWords(for: oldSide, now: At.now, zone: At.zone) == .asOf(try #require(old.usable?.lastRead)))

    // "Can be used" is never said of figures the list marks as old, and "should be usable" never of fresh ones.
    for readAt in [nil, read, At.ms("2026-11-28 15:09"), At.ms("2026-09-27 15:09")] {
      let side = Self.account("Side", five: 40, week: 30, readAt: readAt)
      let notice = try #require(decideNotices(Self.facts([Self.full[0], side]), NoticeMemory(), zone: At.zone).send.first)
      let isOld = rowWords(for: side, now: At.now, zone: At.zone).text.hasPrefix("as of")
      #expect(notice.title == (isOld ? "Side should be usable" : "Side can be used"))
      #expect(notice.body.contains("figures were last read at") == isOld)
    }
    // An old reading of the account in use changes nothing: the words are about the account named.
    let oldWork = Self.account("Work", inUse: true, five: 100, week: 17, readAt: read)
    #expect(decideNotices(Self.facts([oldWork, Self.full[1]]), NoticeMemory(), zone: At.zone).send.map(\.title) == ["Side can be used"])
  }

  // R76, still possible. The board the helper writes once a reset has passed draws that limit at 0,
  // with the time its figures were read: an entry of the board's own timeline, whose time has come.
  @Test func anAccountWhoseResetHasPassedInAnOldReadingStillRaisesTheAlert() {
    let read = At.ms("2026-11-30 09:14"), reset = At.now + 10 * 60_000
    let work = Self.account("Work", inUse: true, five: 100, week: 17)
    let held = row("Side", cells: [cell("five", 100, resetsAt: reset, readAt: read), cell("week", 60, readAt: read), cell("fable", nil)])
    let back = row("Side", cells: [cell("five", 0, readAt: read), cell("week", 60, readAt: read), cell("fable", nil)])
    let file = boardFile([work, held], later: [Board(at: reset, notUpdating: false, rows: [work, back])])
    let state = reduce(AppState(), .boardRead(.board(file)))

    let before = decideNotices(noticeFacts(state, now: reset - 1, awakeMs: 0, hidden: []), NoticeMemory(), zone: At.zone)
    #expect(before.usable == nil && before.send == [], "the alert came up before Side's reset")
    let after = decideNotices(noticeFacts(state, now: reset, awakeMs: 0, hidden: []), NoticeMemory(), zone: At.zone)
    #expect(after.send.map(\.title) == ["Side should be usable"])
    #expect(after.send.map(\.body) == ["Work is at its 5 hour limit. Side's figures were last read at 9:14 AM, so check them after you switch."])
  }

  // MARK: R77: the dot on the menu bar item

  /// The item's picture as its button draws it on such a menu bar.
  @MainActor
  static func drawn(_ picture: MenuBarItemPicture, on bar: DesignBar, scale: Int = Picture.scale) throws -> Picture {
    try Picture.draw(menuBarImage(picture), in: try #require(bar.appearance), scale: scale)
  }

  @MainActor
  @Test(arguments: DesignBar.allCases)
  func theItemIsTheSameSizeWithTheDotTheDotCoversNoGaugeAndItNeverShowsWhileTheListIsOpen(bar: DesignBar) throws {
    let fractions = [1, 0.17, 0.3]
    let plain = MenuBarItemPicture(fractions: fractions, pressed: false, marked: false)
    let marked = MenuBarItemPicture(fractions: fractions, pressed: false, marked: true)
    #expect(menuBarImage(marked).size == CGSize(width: 34, height: 20))
    #expect(menuBarImage(marked).size == menuBarImage(plain).size)
    let scale = Picture.scale
    let without = try Self.drawn(plain, on: bar), with = try Self.drawn(marked, on: bar)
    #expect(with.width == without.width && with.height == without.height)

    // Everything that differs is the dot: 5 points across, in the top right corner.
    let differing = try #require(with.boxDiffering(from: without), "the picture with the dot is the picture without it")
    #expect(differing.left == 29 * scale && differing.right == 34 * scale - 1, "the dot spans \(differing.left) to \(differing.right) across")
    #expect(differing.top == 0 && differing.bottom == 5 * scale - 1, "the dot spans \(differing.top) to \(differing.bottom) down")
    // The gauges are 22 points wide in the middle of the picture, and 13 tall. The dot is clear of
    // them, and their pixels are the same with it and without it.
    let gauges = (columns: 6 * scale..<28 * scale, rows: 3 * scale..<17 * scale)
    #expect(differing.left >= gauges.columns.upperBound, "the dot reaches into the gauges")
    #expect(with.pixelsDiffering(from: without, columns: gauges.columns, rows: gauges.rows) == 0)
    #expect(without.box(columns: gauges.columns, rows: gauges.rows, alpha: { (alpha: UInt8) -> Bool in alpha > 0 }) != nil, "no gauge was drawn to compare")

    // Its color is the green of the theme that matches the menu bar, at full strength in its middle.
    let green = Palette.of(bar == .dark ? .dark : .light).green
    let middle = with.rgba(Int(31.5 * Double(scale)), Int(2.5 * Double(scale)))
    #expect(middle == [UInt8((green.red * 255).rounded()), UInt8((green.green * 255).rounded()), UInt8((green.blue * 255).rounded()), 255])
    #expect([green.red, green.green, green.blue].map { Int(($0 * 255).rounded()) } == (bar == .dark ? [0x30, 0xd1, 0x58] : [0x1d, 0x7f, 0x3a]))

    // While the list is open the item is in its box and wears no dot, whatever is asked for.
    let open = MenuBarItemPicture(fractions: fractions, pressed: true, marked: true)
    #expect(!open.marked)
    let pressed = try Self.drawn(MenuBarItemPicture(fractions: fractions, pressed: true, marked: false), on: bar)
    #expect(try Self.drawn(open, on: bar).pixelsDiffering(from: pressed) == 0, "the pressed item is drawn differently while the alert is up")

    // Through the app's own painter and driver: the alert is up, and the list is opened.
    let button = FakeButton()
    let painter = MenuBarItemPainter(button: button)
    painter.show(fractions: fractions)
    painter.setAlert("Side can be used")
    #expect(painter.shown == marked)
    #expect(try Picture.draw(try #require(button.image), in: try #require(bar.appearance)).pixelsDiffering(from: with) == 0)
    let driver = ListWindowDriver(
      state: ListWindowState(open: false, pinned: true, places: [:]), list: FakeList(), item: painter,
      world: .init(screens: { Rig.laptop }, mouseIsDown: { false }, save: { (_: ListWindowState) -> Void in }, report: { (_: String) -> Void in }))
    driver.sync()
    #expect(painter.shown.marked)
    driver.itemPressed()
    #expect(driver.state.open && painter.looksPressed)
    #expect(!painter.shown.marked, "the dot shows while the list is open")
    #expect(try Picture.draw(try #require(button.image), in: try #require(bar.appearance)).pixelsDiffering(from: pressed) == 0)
  }

  // R77, still possible.
  @MainActor
  @Test func theItemStillLooksPressedWhileTheListIsOpenWithTheAlertUp() throws {
    let button = FakeButton()
    let painter = MenuBarItemPainter(button: button)
    painter.show(fractions: [1, 0.17, 0.3])
    painter.setAlert("Side can be used")
    painter.setPressed(true)
    #expect(painter.looksPressed)
    let picture = try Picture.draw(try #require(button.image), in: try #require(DesignBar.dark.appearance))
    // Two points in and half way down, where no gauge is drawn, the box is.
    #expect(picture.rgba(2 * Picture.scale, picture.height / 2)[3] > 0, "the item's box is not drawn")
    // Let go, with the alert still up, the dot is back.
    painter.setPressed(false)
    #expect(painter.shown.marked)
  }

  // MARK: a screen reader

  @MainActor
  @Test func aScreenReaderSaysAnotherAccountCanBeUsedWhileTheDotIsUpInTheNotificationsOwnWords() throws {
    let button = FakeButton()
    let painter = MenuBarItemPainter(button: button)
    #expect(button.spoken == "Claude limits")
    let fresh = try #require(Self.decide(Self.full).alert)
    painter.setAlert(fresh.title)
    #expect(button.spoken == "Claude limits, Side can be used")
    #expect(painter.spoken == "Claude limits, \(fresh.title)")
    // The dot is not up while the list is open, so it is not said either.
    painter.setPressed(true)
    #expect(button.spoken == "Claude limits")
    painter.setPressed(false)
    #expect(button.spoken == "Claude limits, Side can be used")
    let old = try #require(Self.decide([Self.full[0], Self.account("Side", five: 40, week: 30, readAt: At.ms("2026-11-30 09:14"))]).alert)
    painter.setAlert(old.title)
    #expect(button.spoken == "Claude limits, Side should be usable")
    painter.setAlert(nil)
    #expect(button.spoken == "Claude limits")
    #expect(!painter.shown.marked)
  }

  // MARK: everything the person can do that ends it

  @MainActor
  @Test func everyPressOnTheItemAndEveryPressDragScrollAndKeyInTheListIsReportedAsThePersonsOwn() throws {
    let panel = FloatingListPanel()
    panel.setContentSize(CGSize(width: 470, height: 300))
    panel.hasSettingsButton = true
    panel.mouseOnScreen = { CGPoint.zero }
    let painter = MenuBarItemPainter(button: FakeButton())
    let driver = ListWindowDriver(
      state: ListWindowState(open: false, pinned: true, places: [:]), list: FakeList(), item: painter,
      world: .init(screens: { Rig.laptop }, mouseIsDown: { false }, save: { (_: ListWindowState) -> Void in }, report: { (_: String) -> Void in }))
    var count = 0
    driver.onInteracted = { count += 1 }
    driver.itemPressed()
    #expect(count == 1, "a press on the menu bar item was not reported")
    driver.pinPressed()
    #expect(count == 2, "a press on the pin was not reported")

    // The list's real window, never shown, handed each event directly, with a driver of its own.
    let real = ListWindowDriver(
      state: ListWindowState(open: false, pinned: true, places: [:]), list: panel, item: painter,
      world: .init(screens: { Rig.laptop }, mouseIsDown: { false }, save: { (_: ListWindowState) -> Void in }, report: { (_: String) -> Void in }))
    var inList = 0
    real.onInteracted = { inList += 1 }
    func mouse(_ type: NSEvent.EventType, at point: CGPoint) throws -> NSEvent {
      try #require(NSEvent.mouseEvent(
        with: type, location: CGPoint(x: point.x, y: panel.frame.height - point.y), modifierFlags: [], timestamp: 0,
        windowNumber: panel.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
    }
    let body = CGPoint(x: 100, y: 150)
    let pin = PinLook.frame(listWidth: panel.frame.width), settings = SettingsButtonLook.frame(list: panel.frame.size)
    let places: [(String, CGPoint)] = [("the list's body", body), ("the pin", CGPoint(x: pin.midX, y: pin.midY)), ("the Settings button", CGPoint(x: settings.midX, y: settings.midY))]
    for (name, place) in places {
      for type in [NSEvent.EventType.leftMouseDown, .leftMouseDragged, .leftMouseUp] {
        let before = inList
        panel.sendEvent(try mouse(type, at: place))
        #expect(inList == before + 1, "\(type) on \(name) was not reported")
      }
    }
    // Every kind of press, drag, scroll and key counts, and the mouse passing over does not.
    let counted: [NSEvent.EventType] = [
      .leftMouseDown, .leftMouseUp, .leftMouseDragged, .rightMouseDown, .rightMouseUp, .rightMouseDragged, .otherMouseDown, .otherMouseUp,
      .otherMouseDragged, .scrollWheel, .keyDown, .keyUp,
    ]
    for type in counted { #expect(FloatingListPanel.isInteraction(type), "\(type) is not counted") }
    for type in [NSEvent.EventType.mouseMoved, .mouseEntered, .mouseExited, .flagsChanged, .appKitDefined] {
      #expect(!FloatingListPanel.isInteraction(type), "\(type) is counted")
    }
    let before = inList
    panel.sendEvent(try mouse(.mouseMoved, at: body))
    #expect(inList == before)
  }

  @Test func aClickOnTheAlertsNotificationEndsItAndAClickOnAnyOtherDoesNot() {
    #expect(noticeClickEndsAlert(identifier: NoticeProblem.usable.id))
    for other in [NoticeProblem.signIn(account: "key-Side"), .notLive(account: "key-Side"), .reader, .lookupsStopped] {
      #expect(!noticeClickEndsAlert(identifier: other.id))
    }
    #expect(NoticeProblem.usable.id == "usable")
  }

  @Test func withNoAlertUpThereIsNothingForThePersonToEnd() {
    for kept in [nil, UsableKept(inUse: "key-Work", ended: true)] {
      let memory = NoticeMemory(kept: NoticeRecord(sent: ["reader"], usable: kept))
      let decided = endedByPerson(memory)
      #expect(decided.memory == memory)
      #expect(decided.withdraw == [] && decided.send == [])
    }
  }

  // MARK: the notifier: one notification, taken back when the alert ends, and kept across a restart

  struct Rigged {
    let files = FakeFiles()
    let sender = FakeSender()
    let said = Said()
    let alerts = AlertsSaid()
    let path = "/app/notices.json"

    /// The app starting: a notifier over the same file, sender and log as the last one.
    func notifier() -> Notifier {
      Notifier(sender: sender, files: files, path: path, zone: At.zone, log: said.add, onAlert: alerts.add)
    }

    func kept() throws -> NoticeRecord? {
      try files.read(path).map { try JSONDecoder().decode(NoticeRecord.self, from: $0) }
    }
  }

  @Test func theNotifierSendsTheAlertOnceTakesItBackWhenItEndsAndARestartNeitherSendsAgainNorBringsItBack() async throws {
    let rig = Rigged()
    var notifier = rig.notifier()
    await notifier.consider(Self.facts(Self.full))
    await notifier.consider(Self.facts(Self.full))
    #expect(await rig.sender.shown == [Notice(problem: .usable, title: "Side can be used", body: "Work is at its 5 hour limit. Switch to Side to keep going.")])
    #expect(rig.alerts.all == ["Side can be used", "Side can be used"])
    #expect(try rig.kept() == NoticeRecord(sent: ["usable"], usable: Self.workUp))

    // The app starts again while the alert is up: the dot is back, and nothing is sent again.
    notifier = rig.notifier()
    await notifier.consider(Self.facts(Self.full))
    #expect(await rig.sender.shown.count == 1)
    #expect(rig.alerts.all.last == "Side can be used")

    // The person ends it: the dot goes and the notification is taken back.
    await notifier.personInteracted()
    #expect(rig.alerts.all.last == .some(nil))
    #expect(await rig.sender.withdrawn == [.usable])
    #expect(try rig.kept() == NoticeRecord(usable: UsableKept(inUse: "key-Work", ended: true)))
    await notifier.personInteracted()
    #expect(await rig.sender.withdrawn == [.usable], "an alert already ended was ended again")

    // The app starts again: an alert he ended does not come back.
    notifier = rig.notifier()
    await notifier.consider(Self.facts(Self.full))
    #expect(await rig.sender.shown.count == 1)
    #expect(rig.alerts.all.last == .some(nil))

    // Work gets room, then fills again: the alert comes up again, with a notification of its own.
    await notifier.consider(Self.facts(Self.room))
    #expect(try rig.kept() == NoticeRecord())
    await notifier.consider(Self.facts(Self.full))
    #expect(await rig.sender.shown.count == 2)
    #expect(rig.alerts.all.last == "Side can be used")
    // It goes down by itself when Work has room, and its notification is taken back then too.
    await notifier.consider(Self.facts(Self.room))
    #expect(await rig.sender.withdrawn == [.usable, .usable])
    #expect(rig.alerts.all.last == .some(nil))
    #expect(rig.said.lines == [])
  }

  // The dot does not depend on the notification: where notifications are not allowed the alert is
  // still up, can still be ended, and still stays away.
  @Test func whereNotificationsAreNotAllowedTheAlertIsStillUpAndCanStillBeEnded() async throws {
    let rig = Rigged()
    await rig.sender.answer(allows: false)
    let notifier = rig.notifier()
    await notifier.consider(Self.facts(Self.full))
    #expect(await rig.sender.shown == [])
    #expect(rig.alerts.all == ["Side can be used"])
    #expect(rig.said.lines.count == 1, "the refusal was not said: \(rig.said.lines)")
    #expect(try rig.kept()?.usable == Self.workUp)
    #expect(try rig.kept()?.sent == [], "a notification that was not shown is recorded as sent")
    await notifier.personInteracted()
    await notifier.consider(Self.facts(Self.full))
    #expect(rig.alerts.all == ["Side can be used", nil, nil])
    #expect(try rig.kept()?.usable == UsableKept(inUse: "key-Work", ended: true))
  }

  @Test(.timeLimit(.minutes(1)))
  func whatThePersonDoesIsTakenInItsTurnAmongTheFactsOffered() async throws {
    let rig = Rigged()
    let notifier = rig.notifier()
    let running = Task { await notifier.run() }
    defer { running.cancel() }
    notifier.offer(Self.facts(Self.full))
    notifier.interacted()
    notifier.offer(Self.facts(Self.full))
    while rig.alerts.all.count < 3 { try await Task.sleep(for: .milliseconds(2)) }
    #expect(rig.alerts.all == ["Side can be used", nil, nil])
    #expect(await rig.sender.shown.count == 1)
    #expect(await rig.sender.withdrawn == [.usable])
  }

  // A file written before the app had this alert holds no word of it, and must still be read: an
  // app that could not read it would send every notification it remembers a second time.
  @Test func aNoticesFileWrittenBeforeTheAlertStillReadsAndHoldsNoAlert() throws {
    let files = FakeFiles()
    try files.write(Data(#"{"v":1,"sent":["reader"],"knownAccounts":["key-Work"]}"#.utf8), to: "/app/notices.json")
    #expect(NoticeRecord.load(files: files, path: "/app/notices.json") == .record(NoticeRecord(sent: ["reader"], knownAccounts: ["key-Work"])))
    // And what this app writes reads back whole.
    let now = NoticeRecord(sent: ["usable"], knownAccounts: ["key-Work"], usable: Self.workUp)
    try files.write(JSONEncoder().encode(now), to: "/app/notices.json")
    #expect(NoticeRecord.load(files: files, path: "/app/notices.json") == .record(now))
  }

  // MARK: the settled design

  @Test func theSealedDesignNamesTheTestsThatProveTheAlertAndHoldsTheAppsOwnWordsAndGreens() throws {
    let html = try String(contentsOf: SettledDesign.url, encoding: .utf8)
    #expect(html.contains("UsableAlertTests"))
    #expect(html.contains("theAlertComesUpWhileTheAccountInUseIsFullAndAnotherShownAccountCanBeUsedAndStaysUpUntilItIsEnded"))
    #expect(html.contains("theItemIsTheSameSizeWithTheDotTheDotCoversNoGaugeAndItNeverShowsWhileTheListIsOpen"))
    let fresh = try #require(Self.decide(Self.full).alert)
    let old = try #require(Self.decide([Self.full[0], Self.account("Side", five: 40, week: 30, readAt: At.ms("2026-11-30 09:14"))]).alert)
    #expect(html.contains(fresh.title) && html.contains(fresh.body))
    #expect(html.contains(old.title))
    // The old body holds an apostrophe, which the file may write another way, so it is read from after it.
    #expect(html.contains(String(try #require(old.body.split(separator: "'").last))))
    for theme in Theme.allCases {
      let green = Palette.of(theme).green
      let hex = [green.red, green.green, green.blue].map { (part: Double) -> String in String(format: "%02x", Int((part * 255).rounded())) }.joined()
      #expect(html.contains("#\(hex)"), "the design does not hold the \(theme) green #\(hex)")
    }
  }

  // The design's frame of the marked item as the app draws it, and the item alone on each menu bar,
  // at its real size and enlarged, kept for a person to look at.
  @MainActor
  @Test func theMarkedItemsFrameIsDrawnAtItsDesignSizeAndItsPicturesAreKept() throws {
    let design = try SettledDesign.load()
    #expect(design.frameSizes["f29"] == CGSize(width: DesignFrameView.width, height: DesignMarkedBarsFrameView.height))
    #expect(designFrameBuilds["f29"] == .markedBars(scenario: "normal"))
    let fixture = try DesignFixture.load()
    let fractions = try fixture.listModel("normal").menuBar
    #expect(fractions.first == 1, "the design's account in use is not at a limit")
    let frame = try Picture.draw(DesignMarkedBarsFrameView(fractions: fractions))
    try FileManager.default.createDirectory(at: SnapshotTests.folder, withIntermediateDirectories: true)
    try frame.png.write(to: SnapshotTests.folder.appendingPathComponent("f29-marked.png"))
    #expect(frame.width == Int(DesignFrameView.width) * Picture.scale)
    #expect(frame.height == Int(DesignMarkedBarsFrameView.height) * Picture.scale)
    // The app's own dot is in the frame, in each menu bar's green: in the slices that draw the
    // alert up, and in none of the others.
    let tops = DesignMarkedBarsFrameView.tops.map { Int($0) * Picture.scale }
    let tall = Int(DesignMarkedBarsFrameView.sliceHeight) * Picture.scale
    for (index, slice) in DesignMarkedBarsFrameView.slices.enumerated() {
      let green = Palette.of(slice.bar == .dark ? .dark : .light).green
      let tone = [UInt8((green.red * 255).rounded()), UInt8((green.green * 255).rounded()), UInt8((green.blue * 255).rounded()), 255]
      var found = 0
      for y in tops[index]..<(tops[index] + tall) {
        for x in 0..<frame.width where frame.rgba(x, y) == tone { found += 1 }
      }
      #expect((found > 0) == slice.marked, "\(slice.caption): \(found) pixels are in the dot's green")
    }

    for bar in DesignBar.allCases {
      for (name, picture) in [
        ("rest", MenuBarItemPicture(fractions: fractions, pressed: false, marked: false)), ("dot", MenuBarItemPicture(fractions: fractions, pressed: false, marked: true)),
        ("open-with-the-alert-up", MenuBarItemPicture(fractions: fractions, pressed: true, marked: true)),
      ] {
        for (size, times) in [("real-size", 1), ("enlarged", 12)] {
          let strip = MenuBarItemView(picture: picture, bar: bar, times: CGFloat(times))
            .padding(.horizontal, 14 * CGFloat(times)).frame(height: DesignMenuBar.height * CGFloat(times))
            .background(bar.fill.color).background(DesignDesktop(bar: bar))
          let drawn = try Picture.draw(strip)
          try drawn.png.write(to: SnapshotTests.folder.appendingPathComponent("item-\(name)-\(bar)-\(size).png"))
          #expect(drawn.width == (34 + 28) * times * Picture.scale)
        }
      }
    }
  }
}
