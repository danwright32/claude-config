import AppKit
import Foundation
import SwiftUI
import Testing
@testable import AccountLimitsCore

// Accounts hidden on this Mac (claude-config#4052): which accounts each surface shows, this Mac's
// file of them, the Settings window and its switches, and the notifications. Every account here is
// invented.

/// The cases the helper's `shownOn` and the app's own are both held to
/// (payload/mods/account-room/tests/shown-cases.ts, written by tools/account-limits-board.ts). The
/// file is one line of code and then JSON, read here from its first brace on.
struct ShownCases: Decodable {
  struct CaseRow: Decodable {
    let key: String
    let inUse: Bool
    let atLimit: Bool
  }
  struct CaseBoard: Decodable {
    let rows: [CaseRow]
    let resetOrder: [BoardReset]

    var board: Board {
      Board(
        at: At.now, notUpdating: false,
        rows: rows.map { BoardRow(key: $0.key, name: $0.key, room: nil, inUse: $0.inUse, useFirst: false, atLimit: $0.atLimit, neverRead: false, stale: false, notReadSince: nil, cells: []) },
        resetOrder: resetOrder)
    }
  }
  struct Case: Decodable {
    let board: String
    let hidden: [String]
    let rows: [String]
    let resetOrder: [String]
  }
  struct File: Decodable {
    let hidden: [String]
    let text: String
  }

  let boards: [String: CaseBoard]
  let cases: [Case]
  let files: [File]
  let unreadable: [String]

  static let url = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent()
    .appendingPathComponent("../../../payload/mods/account-room/tests/shown-cases.ts")
    .standardizedFileURL

  static func load() throws -> ShownCases {
    let text = try String(contentsOf: url, encoding: .utf8)
    let start = try #require(text.firstIndex(of: "{"), "the shown cases file holds no JSON")
    return try JSONDecoder().decode(ShownCases.self, from: Data(text[start...].utf8))
  }
}

@MainActor
final class FakeSettingsWindow: SettingsWindowSurface {
  var isShown = false
  var size = CGSize(width: 320, height: 300)
  var did: [String] = []

  func fit() { did.append("fit") }
  func move(origin: CGPoint) { did.append("move \(Int(origin.x)) \(Int(origin.y))") }
  func showTakingKeyboard() {
    did.append("show")
    isShown = true
  }
}

@Suite struct HiddenAccountsTests {
  static let figures = [cell("five", 8), cell("week", 22), cell("fable", 41)]

  /// Eight accounts: three at a limit back at three times, and five more.
  static let names = ["Work", "Lab", "Side", "Spare", "Personal", "First", "Archive", "Fresh"]
  static let order = [
    BoardReset(key: "key-Side", window: "five", at: At.now + 58 * 60_000),
    BoardReset(key: "key-Lab", window: "five", at: At.now + 3 * 3_600_000),
    BoardReset(key: "key-Work", window: "week", at: At.now + 2 * 86_400_000),
  ]

  static func rows(inUse: String?) -> [BoardRow] {
    names.map { name in
      row(name, inUse: name == inUse, atLimit: ["Work", "Lab", "Side"].contains(name), cells: [cell("five", name == "Work" ? 100 : 8), cell("week", 22), cell("fable", 41)])
    }
  }

  static func state(inUse: String?, names: [String] = names) -> AppState {
    let all = rows(inUse: inUse).filter { names.contains($0.name) }
    let file = BoardFile(
      v: 1, builtAt: At.now, lastGoodReadAt: At.now, inUse: inUse.map { "key-\($0)" }, problems: [],
      entries: [Board(at: At.now, notUpdating: false, rows: all, resetOrder: order.filter { reset in all.contains { $0.key == reset.key } })])
    return reduce(AppState(), .boardRead(.board(file)))
  }

  static func keys(_ names: String...) -> Set<String> { Set(names.map { "key-\($0)" }) }

  func list(_ state: AppState, hidden: Set<String>) -> ListModel {
    listModel(state, now: At.now, zone: At.zone, hidden: hidden)
  }

  func rowNames(_ model: ListModel) -> [String] {
    guard case .rows(let rows) = model.body else { return ["not rows: \(model.body)"] }
    return rows.map(\.name)
  }

  /// Every set of hidden accounts, with each account in turn in use and with none.
  static func everyMix(_ check: (_ hidden: Set<String>, _ inUse: String?) -> Void) {
    for inUse in [nil] + names.map(Optional.some) {
      for bits in 0..<(1 << names.count) {
        check(Set(names.indices.filter { bits & (1 << $0) != 0 }.map { "key-\(names[$0])" }), inUse)
      }
    }
  }

  // MARK: The helper and the app answer every committed case alike

  @Test func everyCommittedShownCaseIsWhatTheAppsOwnShownOnAnswers() throws {
    let cases = try ShownCases.load()
    #expect(cases.cases.count >= 100, "the shown cases file holds only \(cases.cases.count) cases")
    var hiddenAndInUse = 0
    for one in cases.cases {
      let board = try #require(cases.boards[one.board]?.board, "the case names the board \(one.board), which the file does not hold")
      let hidden = Set(one.hidden)
      let shown = shownOn(board, hidden: hidden)
      #expect(shown.rows.map(\.key) == one.rows, "\(one.board), hidden \(one.hidden): the rows differ from the helper's")
      #expect(shown.resetOrder.map(\.key) == one.resetOrder, "\(one.board), hidden \(one.hidden): the reset order differs from the helper's")
      for row in board.rows {
        #expect(isShown(key: row.key, inUse: row.inUse, hidden: hidden) == one.rows.contains(row.key), "\(one.board), hidden \(one.hidden): \(row.key)")
      }
      if board.rows.contains(where: { $0.inUse && hidden.contains($0.key) }) { hiddenAndInUse += 1 }
    }
    #expect(hiddenAndInUse > 20, "only \(hiddenAndInUse) cases hide the account in use")
  }

  @Test func theHiddenAccountsFileIsWrittenAndReadAsTheCommittedCasesHaveIt() throws {
    let cases = try ShownCases.load()
    #expect(cases.files.count > 2)
    for file in cases.files {
      #expect(HiddenAccountsFile.text(Set(file.hidden)) == file.text)
      #expect(HiddenAccountsFile.parse(Data(file.text.utf8)) == .hidden(Set(file.hidden)))
    }
    #expect(cases.unreadable.count > 5)
    for text in cases.unreadable {
      guard case .refused = HiddenAccountsFile.parse(Data(text.utf8)) else {
        Issue.record("\(text) was read as a hidden accounts file")
        continue
      }
    }
  }

  // MARK: R60, R62, R68: every mix of hidden and shown accounts

  @Test func forEveryMixTheListHasARowForEachAccountNotHiddenAndForTheOneInUseAndForNoOther() {
    var mixes = 0, hiddenAndInUse = 0
    Self.everyMix { hidden, inUse in
      mixes += 1
      // The rule written out apart from the code under test.
      let expected = Self.names.filter { !hidden.contains("key-\($0)") || $0 == inUse }
      let model = list(Self.state(inUse: inUse), hidden: hidden)
      if rowNames(model) != expected { Issue.record("hidden \(hidden.sorted()), in use \(inUse ?? "none"): rows \(rowNames(model))") }
      if let inUse, hidden.contains("key-\(inUse)") {
        hiddenAndInUse += 1
        if case .rows(let rows) = model.body, rows.first(where: { $0.name == inUse })?.inUse != true {
          Issue.record("hidden \(hidden.sorted()): the account in use, \(inUse), is not marked current")
        }
      }
    }
    #expect(mixes == 9 * 256)
    #expect(hiddenAndInUse == 8 * 128)
  }

  @Test func forEveryMixTheOneResetTimeIsTheSoonestAmongTheAccountsShown() {
    var carried = 0, none = 0
    Self.everyMix { hidden, inUse in
      let shownNames = Self.names.filter { !hidden.contains("key-\($0)") || $0 == inUse }
      // What a board holding only the accounts in sight gives, with no hidden set at all.
      let alone = list(Self.state(inUse: inUse, names: shownNames), hidden: [])
      let model = list(Self.state(inUse: inUse), hidden: hidden)
      if shownNames.isEmpty {
        // A board of no accounts is a Mac with none, which is another list; here every one is hidden.
        if model.body != .rows([]) { Issue.record("every account hidden and none in use: \(model.body)") }
        none += 1
        return
      }
      guard case .rows(let rows) = model.body, case .rows(let expected) = alone.body else {
        Issue.record("not rows")
        return
      }
      if rows != expected { Issue.record("hidden \(hidden.sorted()), in use \(inUse ?? "none"): the rows differ from a board of the shown accounts alone") }
      let carrying = rows.filter { $0.reset != nil }.map(\.name)
      let soonest = Self.order.first { reset in shownNames.contains { "key-\($0)" == reset.key } }
      if carrying != (soonest.map { [String($0.key.dropFirst(4))] } ?? []) { Issue.record("hidden \(hidden.sorted()), in use \(inUse ?? "none"): the time is on \(carrying)") }
      carrying.isEmpty ? (none += 1) : (carried += 1)
    }
    #expect(carried > 1_000 && none > 100, "the time was carried in \(carried) mixes and by no row in \(none)")
  }

  // MARK: R60: the list and the menu bar item

  @Test func aHiddenAccountHasNoRowAndSwitchingItBackOnShowsItsRowAndFiguresAtOnce() {
    let state = Self.state(inUse: "Work")
    let hiddenList = list(state, hidden: Self.keys("Personal"))
    #expect(!rowNames(hiddenList).contains("Personal"))
    #expect(rowNames(hiddenList).count == 7)
    // The same state with the switch back on: nothing is read again.
    guard case .rows(let rows) = list(state, hidden: []).body else {
      Issue.record("not rows")
      return
    }
    let personal = rows.first { $0.name == "Personal" }
    #expect(personal?.gauges == gauges(for: Self.rows(inUse: "Work")[4]))
  }

  @Test func theMenuBarItemShowsTheGaugesOfTheAccountInUseEvenWhenItIsHidden() {
    let state = Self.state(inUse: "Personal")
    #expect(list(state, hidden: Self.keys("Personal")).menuBar == list(state, hidden: []).menuBar)
    #expect(list(state, hidden: Self.keys("Personal")).menuBar != [0, 0, 0])
  }

  @Test func withEveryAccountHiddenAndNoneInUseTheMenuBarItemShowsWhatItShowsWhenNoAccountIsInUse() {
    let nobody = Self.state(inUse: nil)
    let unused = list(nobody, hidden: []).menuBar
    #expect(unused == [0, 0, 0])
    #expect(list(nobody, hidden: Set(Self.names.map { "key-\($0)" })).menuBar == unused)
    #expect(list(nobody, hidden: Self.keys("Work")).menuBar == unused)
  }

  // MARK: R62: the hidden account in use

  @Test func aHiddenAccountInUseIsShownMarkedCurrentWithItsSwitchOffAndGoesOutOfSightWhenAnotherIsInUse() {
    let hidden = Self.keys("Personal")
    let using = Self.state(inUse: "Personal")
    guard case .rows(let rows) = list(using, hidden: hidden).body else {
      Issue.record("not rows")
      return
    }
    #expect(rows.first { $0.name == "Personal" }?.inUse == true)
    #expect(rows.first { $0.name == "Personal" }?.words == .current)
    #expect(settingsModel(using, now: At.now, hidden: hidden).rows.first { $0.name == "Personal" }?.on == false)
    #expect(!rowNames(list(Self.state(inUse: "Work"), hidden: hidden)).contains("Personal"))
  }

  // MARK: R69, D46: every account hidden

  @Test func aMacWhoseAccountsAreAllHiddenShowsItsHeadingAndTheSettingsButtonAndNeverNoAccountsYet() {
    let model = list(Self.state(inUse: nil), hidden: Set(Self.names.map { "key-\($0)" }))
    #expect(model.body == .rows([]))
    #expect(model.heading == ListWords.heading)
    #expect(model.columns == limitColumns.map(\.label))
    #expect(model.settingsButton)
    #expect(model.box == nil)
    #expect(model.footNote == nil)
    #expect(!"\(model)".contains(ListWords.noAccountsTitle))
  }

  @Test func theSettingsButtonIsThereWheneverTheMacKnowsAnAccountAndNotBefore() {
    #expect(list(Self.state(inUse: "Work"), hidden: []).settingsButton)
    #expect(list(Self.state(inUse: "Work"), hidden: Self.keys("Lab")).settingsButton)
    #expect(!list(reduce(AppState(), .started(at: At.now)), hidden: []).settingsButton)
    let noAccounts = list(reduce(AppState(), .boardRead(.board(boardFile([])))), hidden: Self.keys("Work"))
    #expect(!noAccounts.settingsButton)
    #expect(noAccounts.body == .empty(title: ListWords.noAccountsTitle, text: ListWords.noAccountsText))
  }

  // MARK: R66, D45: the Settings window's rows

  @Test func theSettingsWindowListsEveryAccountInTheListsOrderEachWithItsSwitchAndANewAccountArrivesOn() {
    let hidden = Self.keys("Personal", "Lab")
    let model = settingsModel(Self.state(inUse: "Work"), now: At.now, hidden: hidden)
    #expect(model.rows.map(\.name) == Self.names)
    #expect(model.rows.filter { !$0.on }.map(\.name) == ["Lab", "Personal"])
    #expect(model.rows.map(\.id) == Self.names.map { "key-\($0)" })
    // An account the hidden accounts have never held, on a later board.
    let later = settingsModel(Self.state(inUse: "Work", names: Self.names), now: At.now, hidden: Self.keys("Lab"))
    #expect(later.rows.first { $0.name == "Fresh" }?.on == true)
    #expect(model.rows.first { $0.name == "Personal" }?.switchName == "Show in list, Personal")
  }

  @Test func theSettingsWindowHasNothingToWaitForItsRowsComeFromTheBoardTheListAlreadyRead() {
    let state = Self.state(inUse: "Work")
    #expect(settingsModel(state, now: At.now, hidden: []).rows.count == rowNames(list(state, hidden: [])).count)
    #expect(settingsModel(AppState(), now: At.now, hidden: []).rows.isEmpty)
    // The window's rows are every row of the board, whatever is hidden.
    #expect(settingsModel(state, now: At.now, hidden: Set(Self.names.map { "key-\($0)" })).rows.count == Self.names.count)
  }

  // MARK: R61, R63, D41, D42: this Mac's file

  static let paths = AppPaths(home: "/home", bundleID: "local.test")

  @Test func theHiddenAccountsFileIsThisMacsOwnInClaudeCodesStateFolderWhereTheAccountRoomModReadsIt() {
    #expect(Self.paths.hiddenAccounts == "/home/.claude/state/account-room/hidden-accounts.json")
    #expect(!Self.paths.hiddenAccounts.contains("/mods/"))
    #expect(Self.paths.hiddenAccountsUnusable == "/home/.claude/state/account-room/hidden-accounts.unusable.json")
  }

  @MainActor
  @Test func aSwitchWritesTheHiddenAccountsFileAndNothingElseAndTheNextStartReadsItBack() throws {
    let files = FakeFiles()
    files.contents[Self.paths.board] = Data("the board".utf8)
    let before = files.contents
    let launch = HiddenAccountsStore.atLaunch(files: files, paths: Self.paths)
    #expect(launch.hidden.isEmpty)
    #expect(launch.problems.isEmpty)
    let said = Said()
    let keeper = HiddenAccountsKeeper(hidden: launch.hidden, save: launch.save, report: said.add)
    #expect(keeper.set("key-Personal", shown: false))
    #expect(keeper.set("key-Lab", shown: false))
    #expect(keeper.set("key-Lab", shown: true))
    #expect(keeper.hidden == ["key-Personal"])
    var after = files.contents
    #expect(after.removeValue(forKey: Self.paths.hiddenAccounts) == Data("{\"v\":1,\"hidden\":[\"key-Personal\"]}\n".utf8))
    #expect(after == before, "a switch wrote something other than the hidden accounts file")
    #expect(files.appended.isEmpty)
    #expect(said.lines.isEmpty)
    #expect(HiddenAccountsStore.atLaunch(files: files, paths: Self.paths).hidden == ["key-Personal"])
  }

  @MainActor
  @Test func aSwitchThatCannotBeSavedDoesNotTakeAndSaysWhy() {
    let files = FakeFiles()
    files.writeError[Self.paths.hiddenAccounts] = "the disk is full"
    let launch = HiddenAccountsStore.atLaunch(files: files, paths: Self.paths)
    let said = Said()
    let keeper = HiddenAccountsKeeper(hidden: launch.hidden, save: launch.save, report: said.add)
    #expect(!keeper.set("key-Personal", shown: false))
    #expect(keeper.hidden.isEmpty)
    #expect(said.lines.count == 1)
    #expect(said.lines.first?.contains("the disk is full") == true)
  }

  @MainActor
  @Test func aHiddenAccountsFileThatCannotBeUsedHidesNothingSaysWhyAndIsKeptBesideTheNewOne() throws {
    let files = FakeFiles()
    let other = Data("{\"v\":2,\"hidden\":[\"key-Work\"]}".utf8)
    files.contents[Self.paths.hiddenAccounts] = other
    let launch = HiddenAccountsStore.atLaunch(files: files, paths: Self.paths)
    #expect(launch.hidden.isEmpty)
    #expect(launch.problems.count == 1)
    #expect(launch.problems.first?.contains("version 2") == true)
    #expect(files.contents[Self.paths.hiddenAccountsUnusable] == other)
    try launch.save(["key-Lab"])
    #expect(files.contents[Self.paths.hiddenAccounts] == Data("{\"v\":1,\"hidden\":[\"key-Lab\"]}\n".utf8))
    #expect(files.contents[Self.paths.hiddenAccountsUnusable] == other)
  }

  @MainActor
  @Test func aHiddenAccountsFileThatCouldNotBeReadOrKeptIsNeverWrittenOver() {
    let unread = FakeFiles()
    unread.readError[Self.paths.hiddenAccounts] = "permission denied"
    let first = HiddenAccountsStore.atLaunch(files: unread, paths: Self.paths)
    #expect(first.hidden.isEmpty)
    #expect(first.problems.first?.contains("permission denied") == true)
    #expect(throws: (any Error).self) { try first.save(["key-Lab"]) }
    #expect(unread.contents[Self.paths.hiddenAccounts] == nil)

    let unkept = FakeFiles()
    let other = Data("not a file".utf8)
    unkept.contents[Self.paths.hiddenAccounts] = other
    unkept.writeError[Self.paths.hiddenAccountsUnusable] = "the disk is full"
    let second = HiddenAccountsStore.atLaunch(files: unkept, paths: Self.paths)
    #expect(second.problems.count == 1)
    #expect(throws: (any Error).self) { try second.save(["key-Lab"]) }
    #expect(unkept.contents[Self.paths.hiddenAccounts] == other)
  }

  // MARK: R65, D44: notifications

  static func facts(_ accounts: [AccountFact], hidden: Set<String>) -> NoticeFacts {
    NoticeFacts(now: At.now, awakeMs: 0, accounts: accounts, hidden: hidden)
  }

  @Test func aHiddenAccountRaisesNoNotificationAndAShownOneStillDoes() {
    let accounts = [
      AccountFact(key: "key-Personal", name: "Personal", lookup: .signInRanOut),
      AccountFact(key: "key-Work", name: "Work", lookup: .signInRanOut),
      AccountFact(key: "key-New", name: "New", lookup: .notLive),
      AccountFact(key: "key-Other", name: "Other", lookup: .notLive),
    ]
    let known = NoticeMemory(kept: NoticeRecord(sent: [], knownAccounts: ["key-Personal", "key-Work"]))
    let decided = decideNotices(Self.facts(accounts, hidden: Self.keys("Personal", "New")), known, zone: At.zone)
    #expect(decided.send.map(\.title) == [NoticeWords.signInTitle("Work"), NoticeWords.notLiveTitle("Other")])
    #expect(!decided.send.contains { $0.title.contains("Personal") || $0.title.contains("New") })
  }

  @Test func aProblemThatStillStandsIsToldOnceTheAccountIsShownAgainAndShowingItNeverMakesItANewAccount() {
    let accounts = [
      AccountFact(key: "key-Personal", name: "Personal", lookup: .signInRanOut),
      AccountFact(key: "key-New", name: "New", lookup: .notLive),
    ]
    let start = NoticeMemory(kept: NoticeRecord(sent: [], knownAccounts: ["key-Personal"]))
    let whileHidden = decideNotices(Self.facts(accounts, hidden: Self.keys("Personal", "New")), start, zone: At.zone)
    #expect(whileHidden.send.isEmpty)
    let shownAgain = decideNotices(Self.facts(accounts, hidden: []), whileHidden.memory, zone: At.zone)
    #expect(shownAgain.send.map(\.title) == [NoticeWords.signInTitle("Personal")])
    #expect(decideNotices(Self.facts(accounts, hidden: []), shownAgain.memory, zone: At.zone).send.isEmpty)
  }

  @Test func theFactsTheNotifierIsOfferedCarryThisMacsHiddenAccounts() {
    #expect(noticeFacts(Self.state(inUse: "Personal"), now: At.now, awakeMs: 0, hidden: Self.keys("Personal")).hidden == Self.keys("Personal"))
  }

  // MARK: The wiring

  @Test func theAppGivesTheListTheNotifierAndTheSettingsWindowTheOneSetOfHiddenAccounts() throws {
    let wiring = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("AccountLimits/AccountLimitsApp.swift")
    let source = try String(contentsOf: wiring, encoding: .utf8)
    for needed in [
      "listModel(state, now: now, zone: .autoupdatingCurrent, hidden: hidden)", "settingsModel(state, now: now, hidden: hidden)",
      "awakeMs: awake.awakeMs(), hidden: hidden)", "HiddenAccountsStore.atLaunch(files: files, paths: paths)", "panel.onSettings",
      "panel?.hasSettingsButton = model.settingsButton", "openSettings(window",
    ] {
      #expect(source.contains(needed), "the app's wiring does not hold: \(needed)")
    }
    // Every list and every set of facts is given the hidden accounts: none is built without them.
    #expect(
      source.components(separatedBy: "listModel(state").count == source.components(separatedBy: "listModel(state, now: now, zone: .autoupdatingCurrent, hidden: hidden)").count,
      "a list is built from the state with no hidden accounts")
    #expect(!source.contains("awakeMs: awake.awakeMs())"), "the notifier is offered facts with no hidden accounts")
  }

  // MARK: D37, R69: the Settings button on the list

  @MainActor
  @Test func aPressOnTheSettingsButtonAtTheListsFootIsAnsweredByTheListsWindowOnlyWhereTheButtonIs() {
    let panel = FloatingListPanel()
    panel.setContentSize(CGSize(width: ListMetrics.width, height: 300))
    let button = SettingsButtonLook.frame(list: CGSize(width: ListMetrics.width, height: 300))
    #expect(button.maxX == ListMetrics.width - 17)
    #expect(button.maxY == 289, "the button is at \(button)")
    #expect(button.size == CGSize(width: 72, height: 20))
    // A window's own points grow upward from its lower edge.
    let inside = CGPoint(x: button.midX, y: 300 - button.midY)
    #expect(panel.control(at: inside) == nil, "a list with no Settings button answered a press where one would be")
    panel.hasSettingsButton = true
    #expect(panel.control(at: inside) == .settings)
    #expect(panel.control(at: CGPoint(x: button.minX - 2, y: 300 - button.midY)) == nil)
    #expect(panel.control(at: CGPoint(x: button.midX, y: 300 - button.minY + 2)) == nil)
    let pin = PinLook.frame(listWidth: ListMetrics.width)
    #expect(panel.control(at: CGPoint(x: pin.midX, y: 300 - pin.midY)) == .pin)
    #expect(!panel.canBecomeKey)
  }

  @MainActor
  @Test func theListDrawsTheSettingsButtonAtItsFootWithItsRightEdgeOnTheGaugesRightEnd() throws {
    let state = Self.state(inUse: "Work")
    let with = try Picture.draw(FullListView(model: list(state, hidden: []), theme: .dark), scale: 1)
    let model = list(state, hidden: [])
    let without = try Picture.draw(
      FullListView(model: ListModel(heading: model.heading, columns: model.columns, box: nil, body: model.body, footNote: nil, settingsButton: false, menuBar: model.menuBar), theme: .dark), scale: 1)
    // The foot is a line, 8 points, and the 20 point button.
    #expect(with.height == without.height + 1 + 8 + 20)
    let frame = SettingsButtonLook.frame(list: CGSize(width: with.width, height: with.height))
    func lit(_ picture: Picture, x: Int, y: Int) -> Bool {
      let at = (y * picture.width + x) * 4
      // Lighter than the list's own dark background.
      return picture.pixels[at] > 0x40
    }
    // The button's edge runs down its left and right sides, and nothing is drawn right of it.
    #expect(lit(with, x: Int(frame.minX), y: Int(frame.midY)))
    #expect(lit(with, x: Int(frame.maxX) - 1, y: Int(frame.midY)))
    #expect(!lit(with, x: Int(frame.maxX) + 1, y: Int(frame.midY)))
    #expect(!lit(with, x: Int(frame.minX) - 2, y: Int(frame.midY)))
    #expect((Int(frame.minX)..<Int(frame.maxX)).contains { lit(with, x: $0, y: Int(frame.midY)) && $0 > Int(frame.minX) + 8 && $0 < Int(frame.maxX) - 8 }, "the button holds no words")
  }

  /// The rows a column of a picture is lit in, near the box the list's window answers for the button.
  static func litRows(_ picture: Picture, x: Int, from: Int, to: Int) -> [Int] {
    (max(0, from)..<min(picture.height, to)).filter { picture.pixels[($0 * picture.width + x) * 4] > 0x40 }
  }

  // The window answers a press at SettingsButtonLook.frame, so the button must be drawn there even
  // when the quiet line beside it wraps, as the line saying the app is older than its code does.
  @MainActor
  @Test func theSettingsButtonIsDrawnOnTheBoxTheWindowAnswersWhenTheQuietLineBesideItWraps() throws {
    let state = reduce(Self.state(inUse: "Work"), .codeChecked(.behind))
    let model = list(state, hidden: [])
    #expect(model.footNote == ListWords.behind)
    #expect(model.settingsButton)
    let picture = try Picture.draw(FullListView(model: model, theme: .dark), scale: 1)
    #expect(picture.width == Int(ListMetrics.width))
    let frame = SettingsButtonLook.frame(list: CGSize(width: picture.width, height: picture.height))
    // Past the left corner and before the word, the column crosses only the button's top and bottom edges.
    let x = Int(frame.minX) + 6
    let lit = Self.litRows(picture, x: x, from: Int(frame.minY) - 6, to: Int(frame.maxY) + 4)
    #expect(lit.first == Int(frame.minY), "the button's edges are drawn in rows \(lit), the window answers \(frame)")
    #expect(lit.last == Int(frame.maxY) - 1, "the button's edges are drawn in rows \(lit), the window answers \(frame)")
    // Pictures to look at: the list in this state, and with a one line note and with none.
    let shortNote = ListModel(heading: model.heading, columns: model.columns, box: nil, body: model.body, footNote: "Rebuild soon.", settingsButton: true, menuBar: model.menuBar)
    let noNote = ListModel(heading: model.heading, columns: model.columns, box: nil, body: model.body, footNote: nil, settingsButton: true, menuBar: model.menuBar)
    try FileManager.default.createDirectory(at: SnapshotTests.folder, withIntermediateDirectories: true)
    for theme in Theme.allCases {
      for (name, drawn) in [("list-behind-settings", model), ("list-short-note-settings", shortNote), ("list-no-note-settings", noNote)] {
        try Picture.draw(FullListView(model: drawn, theme: theme)).png.write(to: SnapshotTests.folder.appendingPathComponent("\(name)-\(theme).png"))
      }
    }
  }

  // MARK: D38: the switches

  @Test(arguments: Theme.allCases)
  func aSwitchThatIsOnIsFilledBlueWithItsKnobAtTheRightAndOneThatIsOffIsQuietWithItsKnobAtTheLeft(theme: Theme) {
    let palette = Palette.of(theme)
    let on = SwitchLook.of(on: true, palette: palette)
    #expect(on.fill == palette.blue)
    #expect(on.edge == palette.blue)
    #expect(on.knobColor == RGBA(hex: theme == .dark ? 0x1c1c1e : 0xffffff))
    #expect(on.knobX == 14)
    #expect(on.spoken == "on")
    let off = SwitchLook.of(on: false, palette: palette)
    #expect(off.fill == palette.track)
    #expect(off.edge == palette.buttonEdge)
    #expect(off.knobColor == RGBA(hex: theme == .dark ? 0xf2f2f2 : 0x1c1c1e))
    #expect(off.knobX == 2)
    #expect(off.spoken == "off")
    #expect(SwitchLook.size == CGSize(width: 28, height: 16))
    #expect(SwitchLook.knob == 12)
  }

  @MainActor
  @Test(arguments: [7, 12], Theme.allCases)
  func theSettingsWindowIsDrawnAtItsSettledSizeWithEachSwitchInItsPlace(count: Int, theme: Theme) throws {
    let names = (1...count).map { "Account \($0)" }
    let hiddenRow = 2
    let model = SettingsModel(rows: names.enumerated().map { SettingsRow(id: "key-\($1)", name: $1, on: $0 != hiddenRow) })
    let picture = try Picture.draw(SettingsView(model: model, theme: theme), scale: 1)
    try FileManager.default.createDirectory(at: SnapshotTests.folder, withIntermediateDirectories: true)
    try picture.png.write(to: SnapshotTests.folder.appendingPathComponent("settings-\(count)-accounts-\(theme).png"))
    #expect(picture.width == 320)
    #expect(picture.height == Int(SettingsMetrics.height(rows: count)))
    #expect(SettingsMetrics.height(rows: 7) == 264)

    let palette = Palette.of(theme)
    func pixel(x: Int, y: Int) -> [UInt8] {
      let at = (y * picture.width + x) * 4
      return Array(picture.pixels[at..<(at + 3)])
    }
    func bytes(_ color: RGBA) -> [UInt8] { [color.red, color.green, color.blue].map { UInt8(($0 * 255).rounded()) } }
    for index in 0..<count {
      // The row's line is 25 under the window's top; the switch stands 8 under it, ending 14 from the right.
      let top = 25 + index * 33 + 1 + 8
      let left = 320 - 14 - 28
      // Inside the switch on the side its knob is not on.
      let onSide = pixel(x: left + 6, y: top + 8)
      let offSide = pixel(x: left + 22, y: top + 8)
      if index == hiddenRow {
        #expect(onSide == bytes(palette.text), "row \(index): the knob of a switch that is off is not at its left")
        #expect(offSide != bytes(palette.blue))
      } else {
        #expect(onSide == bytes(palette.blue), "row \(index): a switch that is on is not filled blue")
        #expect(offSide == bytes(palette.onFill), "row \(index): the knob of a switch that is on is not at its right")
      }
    }
  }

  @MainActor
  @Test func theDesignFrameOfTheSettingsWindowDrawsTheWindowAsWideAsWhatItHolds() throws {
    let model = SettingsModel(rows: (1...7).map { SettingsRow(id: "key-\($0)", name: "Account \($0)", on: true) })
    let picture = try Picture.draw(DesignSettingsFrameView(model: model), scale: 1)
    func pixel(x: Int, y: Int) -> [UInt8] {
      let at = (y * picture.width + x) * 4
      return Array(picture.pixels[at..<(at + 3)])
    }
    // The dark window's title bar, 20 points under the frame's top: the window starts 162 points in
    // and is 320 wide with an edge on each side.
    let bar: [UInt8] = [0x2e, 0x2e, 0x31]
    #expect(pixel(x: 240, y: 20) == bar)
    #expect(pixel(x: 470, y: 20) == bar)
    #expect(pixel(x: 600, y: 20) != bar, "the title bar runs on past the 320 points the window's content takes")
  }

  // MARK: The keyboard

  @MainActor
  @Test(arguments: [0, 2], Theme.allCases)
  func theSwitchTheKeyboardIsOnHasABlueRingRoundItAndNoOtherSwitchHasOneAndNothingChangesSize(row: Int, theme: Theme) throws {
    let offRow = 2
    let model = SettingsModel(rows: (0..<7).map { SettingsRow(id: "key-\($0)", name: "Account \($0 + 1)", on: $0 != offRow) })
    let plain = try Picture.draw(SettingsView(model: model, theme: theme), scale: 1)
    let withKeyboard = try Picture.draw(SettingsView(model: model, theme: theme, focus: SettingsFocus(row: row)), scale: 1)
    try FileManager.default.createDirectory(at: SnapshotTests.folder, withIntermediateDirectories: true)
    try withKeyboard.png.write(to: SnapshotTests.folder.appendingPathComponent("settings-keyboard-on-row-\(row + 1)-\(theme).png"))
    #expect(withKeyboard.width == plain.width)
    #expect(withKeyboard.height == plain.height)

    let palette = Palette.of(theme)
    func bytes(_ color: RGBA) -> [UInt8] { [color.red, color.green, color.blue].map { UInt8(($0 * 255).rounded()) } }
    for index in 0..<7 {
      // Two points left of the switch at its middle: inside the ring's line, outside the switch.
      let x = 320 - 14 - 28 - 2
      let y = 25 + index * 33 + 1 + 8 + 8
      let at = (y * plain.width + x) * 4
      #expect(Array(plain.pixels[at..<(at + 3)]) == bytes(palette.window), "row \(index): something is drawn beside a switch the keyboard is not on")
      #expect(
        Array(withKeyboard.pixels[at..<(at + 3)]) == bytes(index == row ? palette.blue : palette.window),
        "row \(index), with the keyboard on row \(row)")
    }
  }

  @Test func theKeysMoveThroughTheRowsAndRoundAndSpaceSwitchesTheRowTheKeyboardIsOn() {
    var focus = SettingsFocus()
    #expect(focus.after(.press, rows: 3).pressed == nil, "a press before any row has the keyboard switched one")
    focus = focus.after(.next, rows: 3).focus
    #expect(focus.row == 0)
    #expect(focus.after(.press, rows: 3).pressed == 0)
    focus = focus.after(.next, rows: 3).focus.after(.next, rows: 3).focus
    #expect(focus.row == 2)
    #expect(focus.after(.next, rows: 3).focus.row == 0)
    #expect(SettingsFocus(row: 0).after(.previous, rows: 3).focus.row == 2)
    #expect(SettingsFocus().after(.previous, rows: 3).focus.row == 2)
    // The board lost rows while the window was open.
    #expect(SettingsFocus(row: 5).after(.press, rows: 3).pressed == 2)
    #expect(SettingsFocus(row: 1).after(.next, rows: 0).focus.row == nil)
    #expect(SettingsFocus(row: 1).after(.press, rows: 0).pressed == nil)
  }

  @Test func theSettingsWindowAnswersTheArrowsTabSpaceAndReturnAndNoOtherKey() {
    #expect(SettingsWindow.key(code: 125, shift: false) == .next)
    #expect(SettingsWindow.key(code: 126, shift: false) == .previous)
    #expect(SettingsWindow.key(code: 48, shift: false) == .next)
    #expect(SettingsWindow.key(code: 48, shift: true) == .previous)
    #expect(SettingsWindow.key(code: 49, shift: false) == .press)
    #expect(SettingsWindow.key(code: 36, shift: false) == .press)
    #expect(SettingsWindow.key(code: 0, shift: false) == nil)
  }

  // MARK: D47: an ordinary window in the middle of the screen

  @MainActor
  @Test func theSettingsWindowIsAnOrdinaryWindowThatTakesTheKeyboardAndDoesNotFloat() {
    let window = SettingsWindow()
    #expect(window.title == "Settings")
    #expect(window.level == .normal)
    #expect(window.styleMask.contains(.titled))
    #expect(window.styleMask.contains(.closable))
    #expect(!window.styleMask.contains(.nonactivatingPanel))
    #expect(window.canBecomeKey)
    #expect(!window.collectionBehavior.contains(.canJoinAllSpaces))
    #expect(!window.isReleasedWhenClosed)
    #expect(!window.isVisible)
    #expect(!SettingsWindowLook.aboveOtherApps)
    #expect(SettingsWindowLook.takesKeyboard)
  }

  /// Answers the window's close request with no, so a test sees it asked without the window closing.
  @MainActor
  final class CloseAsked: NSObject, NSWindowDelegate {
    var asked = 0
    func windowShouldClose(_ sender: NSWindow) -> Bool {
      asked += 1
      return false
    }
  }

  // The key events are made here and handed to the window object; nothing is posted to the system.
  @MainActor
  @Test func commandWClosesTheSettingsWindowWithCapsLockOnOrOffAndNeitherWAloneNorCommandQDoes() throws {
    let window = SettingsWindow()
    let closeAsked = CloseAsked()
    window.delegate = closeAsked
    func key(_ letter: String, code: UInt16, _ flags: NSEvent.ModifierFlags) throws -> NSEvent {
      try #require(NSEvent.keyEvent(
        with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0,
        windowNumber: window.windowNumber, context: nil, characters: letter,
        charactersIgnoringModifiers: letter, isARepeat: false, keyCode: code))
    }
    #expect(!window.performKeyEquivalent(with: try key("w", code: 13, [])))
    #expect(!window.performKeyEquivalent(with: try key("q", code: 12, .command)))
    #expect(closeAsked.asked == 0)
    #expect(window.performKeyEquivalent(with: try key("w", code: 13, .command)))
    #expect(closeAsked.asked == 1)
    #expect(window.performKeyEquivalent(with: try key("w", code: 13, [.command, .capsLock])))
    #expect(closeAsked.asked == 2)
    #expect(!window.performKeyEquivalent(with: try key("w", code: 13, [.command, .shift])))
    #expect(closeAsked.asked == 2)
  }

  @MainActor
  @Test func theSettingsWindowOpensInTheMiddleOfTheScreenAndOneAlreadyOpenIsBroughtForwardWhereItIs() {
    let visible = CGRect(x: 0, y: 40, width: 1440, height: 860)
    #expect(SettingsWindowLook.origin(window: CGSize(width: 320, height: 300), visible: visible) == CGPoint(x: 560, y: 320))
    let window = FakeSettingsWindow()
    openSettings(window, visible: visible)
    #expect(window.did == ["fit", "move 560 320", "show"])
    window.did = []
    openSettings(window, visible: visible)
    #expect(window.did == ["show"])
    let noScreen = FakeSettingsWindow()
    openSettings(noScreen, visible: nil)
    #expect(noScreen.did == ["fit", "show"])
  }
}
