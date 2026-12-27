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
    reduce(AppState(), readOfTheBoard(inUse: inUse, names: names))
  }

  static func readOfTheBoard(inUse: String?, names: [String] = names) -> AppEvent {
    let all = rows(inUse: inUse).filter { names.contains($0.name) }
    let file = BoardFile(
      v: 1, builtAt: At.now, lastGoodReadAt: At.now, inUse: inUse.map { "key-\($0)" }, problems: [],
      entries: [Board(at: At.now, notUpdating: false, rows: all, resetOrder: order.filter { reset in all.contains { $0.key == reset.key } })])
    return .boardRead(.board(file))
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
    #expect(settingsModel(using, now: At.now, hidden: hidden, unsaved: SettingsUnsaved()).rows.first { $0.name == "Personal" }?.on == false)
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
    let model = settingsModel(Self.state(inUse: "Work"), now: At.now, hidden: hidden, unsaved: SettingsUnsaved())
    #expect(model.rows.map(\.name) == Self.names)
    #expect(model.rows.filter { !$0.on }.map(\.name) == ["Lab", "Personal"])
    #expect(model.rows.map(\.id) == Self.names.map { "key-\($0)" })
    // An account the hidden accounts have never held, on a later board.
    let later = settingsModel(Self.state(inUse: "Work", names: Self.names), now: At.now, hidden: Self.keys("Lab"), unsaved: SettingsUnsaved())
    #expect(later.rows.first { $0.name == "Fresh" }?.on == true)
    #expect(model.rows.first { $0.name == "Personal" }?.switchName == "Show in list, Personal")
  }

  @Test func theSettingsWindowHasNothingToWaitForItsRowsComeFromTheBoardTheListAlreadyRead() {
    let state = Self.state(inUse: "Work")
    #expect(settingsModel(state, now: At.now, hidden: [], unsaved: SettingsUnsaved()).rows.count == rowNames(list(state, hidden: [])).count)
    #expect(settingsModel(AppState(), now: At.now, hidden: [], unsaved: SettingsUnsaved()).rows.isEmpty)
    // The window's rows are every row of the board, whatever is hidden.
    #expect(settingsModel(state, now: At.now, hidden: Set(Self.names.map { "key-\($0)" }), unsaved: SettingsUnsaved()).rows.count == Self.names.count)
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

  // MARK: R70, D48: the window says when a switch could not be saved

  /// A Mac that knows the eight accounts and hides Personal, with its Settings window open: the
  /// keeper over its hidden accounts file, the window's words, and what a screen reader was told.
  @MainActor
  final class OpenWindow {
    let files = FakeFiles()
    let said = Said()
    private(set) var state = HiddenAccountsTests.state(inUse: "Work")
    private(set) var now = At.now
    let keeper: HiddenAccountsKeeper
    var unsaved = SettingsUnsaved()
    var spoken: [String] = []
    /// The window as last drawn. Like the app's, it changes only when `redraw` runs.
    private(set) var window = SettingsModel(rows: [])

    /// `unreadable` makes the file one the app could not read as it started.
    init(unreadable: Bool = false) {
      let path = HiddenAccountsTests.paths.hiddenAccounts
      files.contents[path] = Data("{\"v\":1,\"hidden\":[\"key-Personal\"]}\n".utf8)
      if unreadable { files.readError[path] = "permission denied" }
      let launch = HiddenAccountsStore.atLaunch(files: files, paths: HiddenAccountsTests.paths)
      keeper = HiddenAccountsKeeper(hidden: launch.hidden, save: launch.save, report: said.add)
      redraw()
    }

    var file: String? { files.contents[HiddenAccountsTests.paths.hiddenAccounts].map { String(decoding: $0, as: UTF8.self) } }

    func savesFail(_ fail: Bool) { files.writeError[HiddenAccountsTests.paths.hiddenAccounts] = fail ? "the disk is full" : nil }

    /// A press on the account's switch, as the app answers one.
    func press(_ name: String) {
      let row = window.rows.first { $0.name == name }
      unsaved = pressSwitch("key-\(name)", shown: !(row?.on ?? true), keeper: keeper, unsaved: unsaved, say: { self.spoken.append($0) })
      redraw()
    }

    func close() {
      unsaved = unsaved.after(.windowClosed)
      redraw()
    }

    /// The same board read again a second later, as the app reads it whenever the file changes
    /// and draws again every second while the list is open.
    func boardReadAgain() {
      state = reduce(state, HiddenAccountsTests.readOfTheBoard(inUse: "Work"))
      now += 1_000
      redraw()
    }

    /// The window drawn from what the app's own `redraw` hands `settingsModel`.
    private func redraw() { window = settingsModel(state, now: now, hidden: keeper.hidden, unsaved: unsaved) }

    /// The accounts under whose row the window says the switch could not be saved.
    var saysNotSavedUnder: [String] { window.rows.filter(\.notSaved).map(\.name) }

    func isOn(_ name: String) -> Bool? { window.rows.first { $0.name == name }?.on }

    func drawn(_ theme: Theme = .dark) throws -> Picture { try Picture.draw(SettingsView(model: window, theme: theme), scale: 1) }
  }

  /// Where rows start in a picture of the window drawn one pixel a point, and how tall a row is.
  static let firstRowLine = 25, rowTall = 33
  /// How far under a row's line the words about its switch start, and how tall their two lines are.
  static let wordsUnderLine = 31, wordsTall = 30

  /// The smallest box holding every pixel drawn in a red: the red of the words' first sentence, or
  /// a blend of it with the window behind it. Nothing else in the window is red.
  static func redBox(_ picture: Picture) -> (left: Int, top: Int, right: Int, bottom: Int)? {
    var found: (left: Int, top: Int, right: Int, bottom: Int)?
    for y in 0..<picture.height {
      for x in 0..<picture.width {
        let color = picture.color(x, y)
        guard Int(color[0]) - Int(max(color[1], color[2])) > 60 else { continue }
        found = found.map { (min($0.left, x), min($0.top, y), max($0.right, x), max($0.bottom, y)) } ?? (x, y, x, y)
      }
    }
    return found
  }

  /// The stretches of rows of a picture that hold red, from the top: one for each place the red
  /// sentence is drawn.
  static func redStretches(_ picture: Picture) -> [ClosedRange<Int>] {
    var stretches: [ClosedRange<Int>] = []
    for y in 0..<picture.height {
      let red = (0..<picture.width).contains { x in
        let color = picture.color(x, y)
        return Int(color[0]) - Int(max(color[1], color[2])) > 60
      }
      guard red else { continue }
      if let last = stretches.last, last.upperBound == y - 1 {
        stretches[stretches.count - 1] = last.lowerBound...y
      } else {
        stretches.append(y...y)
      }
    }
    return stretches
  }

  /// Whether, in a picture of the dark window with no words over this row, the knob of the row's
  /// switch is at its left, where an off switch has it.
  static func knobIsAtTheLeft(_ picture: Picture, row: Int) -> Bool {
    let text = Palette.of(.dark).text
    let want = [text.red, text.green, text.blue].map { UInt8(($0 * 255).rounded()) }
    return picture.color(320 - 14 - 28 + 6, firstRowLine + row * rowTall + 1 + 8 + 8) == want
  }

  // The settled design's decision D48 names this test as what holds rule R70.
  @MainActor
  @Test func aSwitchThatCouldNotBeSavedStaysWhereItWasAndTheWindowSaysSoUnderItsRowUntilASwitchNextSaves() throws {
    let open = OpenWindow()
    let personal = try #require(Self.names.firstIndex(of: "Personal"))
    let plain = try open.drawn()
    #expect(open.saysNotSavedUnder.isEmpty)
    #expect(Self.redBox(plain) == nil, "a window in which no switch was pressed draws something in red")
    #expect(Self.knobIsAtTheLeft(plain, row: personal))

    open.savesFail(true)
    let before = open.file
    open.press("Personal")
    #expect(open.isOn("Personal") == false, "a switch that could not be saved moved")
    #expect(open.keeper.hidden == Self.keys("Personal"))
    #expect(open.file == before, "a save that failed changed the hidden accounts file")
    #expect(rowNames(list(open.state, hidden: open.keeper.hidden)).contains("Personal") == false, "the list shows an account whose switch could not be saved")
    #expect(open.saysNotSavedUnder == ["Personal"], "the window does not say, under Personal's row, that its switch could not be saved")
    #expect(SettingsWords.notSaved == "Could not save this change.")
    #expect(SettingsWords.notSavedNext == "Ask a Claude Code session to check why.")
    #expect(open.spoken == ["Could not save this change. Ask a Claude Code session to check why."], "a screen reader is not told the words when they appear")
    #expect(open.said.lines.count == 1, "the reason was not reported")

    // The drawn window: the red sentence starts under Personal's name and nowhere else, the window
    // is taller by what the words take, and Personal's switch is still off, where it was.
    let failed = try open.drawn()
    let wordsTop = Self.firstRowLine + personal * Self.rowTall + Self.wordsUnderLine
    let red = try #require(Self.redBox(failed), "the window draws no red words after a press that could not be saved")
    #expect(red.top >= wordsTop && red.bottom < wordsTop + Self.wordsTall / 2, "the red sentence is at rows \(red.top) to \(red.bottom), and the first line under Personal's row is \(wordsTop) to \(wordsTop + Self.wordsTall / 2 - 1)")
    #expect((14...16).contains(red.left), "the red sentence starts at \(red.left), not under Personal's name")
    #expect(failed.height == plain.height + Int(SettingsMetrics.notSavedHeight(lines: 2)))
    #expect(Self.knobIsAtTheLeft(failed, row: personal), "Personal's switch is drawn on after a press that could not be saved")

    open.savesFail(false)
    open.press("Personal")
    #expect(open.isOn("Personal") == true, "a switch that saved did not move")
    #expect(open.saysNotSavedUnder.isEmpty, "the words stay after a switch saved")
    #expect(open.file == "{\"v\":1,\"hidden\":[]}\n")
    #expect(open.spoken.count == 1, "a screen reader is told the words again after a switch saved")
    let saved = try open.drawn()
    #expect(Self.redBox(saved) == nil, "the window still draws the red words after a switch saved")
    #expect(saved.height == plain.height)
    #expect(!Self.knobIsAtTheLeft(saved, row: personal))

    let design = try String(contentsOf: SettledDesign.url, encoding: .utf8)
    #expect(design.contains("the app's test aSwitchThatCouldNotBeSavedStaysWhereItWasAndTheWindowSaysSoUnderItsRowUntilASwitchNextSaves (suite HiddenAccountsTests,"), "the settled design's D48 no longer names this test")
    #expect(design.contains("\(SettingsWords.notSaved) \(SettingsWords.notSavedNext)"), "the settled design's D48 no longer holds the words the app shows")
  }

  @MainActor
  @Test func aSwitchThatSavesMovesAtOnceAndTheWindowShowsNoWords() throws {
    let open = OpenWindow()
    let lab = try #require(Self.names.firstIndex(of: "Lab"))
    #expect(open.isOn("Lab") == true)
    open.press("Lab")
    #expect(open.isOn("Lab") == false, "a switch that saved did not move at once")
    #expect(open.file == "{\"v\":1,\"hidden\":[\"key-Lab\",\"key-Personal\"]}\n")
    #expect(open.saysNotSavedUnder.isEmpty)
    #expect(open.unsaved == SettingsUnsaved())
    #expect(open.spoken.isEmpty)
    #expect(open.said.lines.isEmpty)
    let drawn = try open.drawn()
    #expect(Self.redBox(drawn) == nil, "the window draws red words after a switch that saved")
    #expect(drawn.height == Int(SettingsMetrics.height(rows: Self.names.count)))
    #expect(Self.knobIsAtTheLeft(drawn, row: lab))
    open.press("Lab")
    #expect(open.isOn("Lab") == true)
    #expect(open.saysNotSavedUnder.isEmpty)
  }

  @MainActor
  @Test func aSecondPressThatCouldNotBeSavedMovesTheWordsToThatRowSoTheWindowNeverHoldsTwo() throws {
    let open = OpenWindow()
    let lab = try #require(Self.names.firstIndex(of: "Lab"))
    open.savesFail(true)
    open.press("Personal")
    open.press("Lab")
    #expect(open.saysNotSavedUnder == ["Lab"], "the words did not move to the row pressed last")
    #expect(open.isOn("Lab") == true, "Lab's switch moved though it could not be saved")
    #expect(open.isOn("Personal") == false)
    #expect(open.spoken.count == 2, "a screen reader is not told the words again when they move")
    let drawn = try open.drawn()
    let wordsTop = Self.firstRowLine + lab * Self.rowTall + Self.wordsUnderLine
    let red = try #require(Self.redBox(drawn), "the window draws no red words")
    #expect(red.top >= wordsTop && red.bottom < wordsTop + Self.wordsTall / 2, "the red sentence is at rows \(red.top) to \(red.bottom), not under Lab's row alone")
    #expect(drawn.height == Int(SettingsMetrics.height(rows: Self.names.count) + SettingsMetrics.notSavedHeight(lines: 2)))
    // The same switch pressed again and still not saved keeps the words where they are.
    open.press("Lab")
    #expect(open.saysNotSavedUnder == ["Lab"])
  }

  @MainActor
  @Test func theWordsStayUntilTheWindowClosesAndAWindowOpenedAgainShowsNone() throws {
    let open = OpenWindow()
    open.savesFail(true)
    open.press("Personal")
    #expect(open.saysNotSavedUnder == ["Personal"])
    // The app draws the window again every second while the list is open and whenever the board
    // is read, so a redraw that dropped the words would take them away within a second.
    open.boardReadAgain()
    #expect(open.saysNotSavedUnder == ["Personal"], "the window drawn again after the board was read no longer says Personal's switch could not be saved")
    #expect(open.isOn("Personal") == false, "Personal's switch moved when the window was drawn again")
    // The app's own redraw cannot run in these tests, so its source is held to the same rule: it
    // hands the window the words as they are, and only a press and the window closing change them.
    let wiring = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("AccountLimits/AccountLimitsApp.swift")
    let touching = try String(contentsOf: wiring, encoding: .utf8).components(separatedBy: "\n")
      .filter { $0.contains("settings.unsaved") }.map { $0.trimmingCharacters(in: .whitespaces) }
    #expect(
      touching == [
        "let rows = settingsModel(state, now: now, hidden: hidden, unsaved: settings.unsaved, editing: settings.editing)",
        "settings.unsaved = settings.unsaved.after(.windowClosed)",
        "if (editing.isOpen && !was.isOpen) || asked != nil { settings.unsaved = settings.unsaved.after(.editStarted) }",
        "settings.unsaved = pressSwitch(key, shown: shown, keeper: keeper, unsaved: settings.unsaved, say: announce)",
      ], "the app's lines that read or change the words are not the redraw, the close, an edit and the press alone: \(touching)")
    open.close()
    #expect(open.saysNotSavedUnder.isEmpty, "a window opened again still says a switch could not be saved")
    #expect(open.unsaved == SettingsUnsaved())
    #expect(open.isOn("Personal") == false)

    // The window tells the app when it closes, by its close control or by Command W.
    let window = SettingsWindow()
    var closed = 0
    window.onClose = { closed += 1 }
    window.close()
    #expect(closed == 1, "the Settings window does not say when it closes")
    #expect(!window.isVisible)
  }

  @MainActor
  @Test func aMacWhoseFileCouldNotBeReadAtStartSaysNothingUntilTheFirstPressAndThenSaysItUnderThatRow() {
    let open = OpenWindow(unreadable: true)
    #expect(open.keeper.hidden.isEmpty)
    #expect(open.saysNotSavedUnder.isEmpty, "the window says a switch could not be saved before any switch was pressed")
    #expect(open.spoken.isEmpty)
    open.press("Side")
    #expect(open.isOn("Side") == true, "a switch moved on a Mac that can save none")
    #expect(open.saysNotSavedUnder == ["Side"])
    #expect(open.spoken == [SettingsWords.notSavedSpoken])
  }

  @Test func theWordsFollowOnlyPressesAndTheWindowClosing() {
    let none = SettingsUnsaved()
    #expect(none.account == nil)
    let failed = none.after(.pressed(account: "key-Lab", saved: false))
    #expect(failed.account == "key-Lab")
    #expect(failed.after(.pressed(account: "key-Side", saved: false)).account == "key-Side")
    #expect(failed.after(.pressed(account: "key-Side", saved: true)).account == nil, "a press that saved on another row left the words")
    #expect(failed.after(.pressed(account: "key-Lab", saved: true)).account == nil)
    #expect(failed.after(.windowClosed).account == nil)
    #expect(none.after(.pressed(account: "key-Lab", saved: true)).account == nil)
    #expect(none.after(.windowClosed).account == nil)
    // An account that has left the board takes its words with it, and no other row gets them.
    let state = Self.state(inUse: "Work", names: ["Work", "Lab"])
    #expect(settingsModel(state, now: At.now, hidden: [], unsaved: SettingsUnsaved(account: "key-Side")).rows.allSatisfy { !$0.notSaved })
    #expect(settingsModel(state, now: At.now, hidden: [], unsaved: SettingsUnsaved(account: "key-Lab")).rows.map(\.notSaved) == [false, true])
  }

  /// A window of this many invented accounts with the third one hidden, saying under one row that
  /// its switch could not be saved.
  static func notSavedWindow(count: Int, under row: Int?) -> SettingsModel {
    // The closure's types are written out: Xcode 26's type checker finds `!=` ambiguous here otherwise.
    SettingsModel(rows: (0..<count).map { (i: Int) -> SettingsRow in
      SettingsRow(id: "key-\(i)", name: "Account \(i + 1)", on: i != 2, notSaved: i == row)
    })
  }

  @MainActor
  @Test(arguments: [[7, 2], [7, 6], [12, 2], [12, 11]], Theme.allCases)
  func theWordsStandInOneBlockUnderTheirRowNeverCutAndTheWindowGrowsDownwardByWhatTheyTake(window: [Int], theme: Theme) throws {
    let count = window[0], row = window[1]
    let plain = try Picture.draw(SettingsView(model: Self.notSavedWindow(count: count, under: nil), theme: theme), scale: 1)
    let drawn = try Picture.draw(SettingsView(model: Self.notSavedWindow(count: count, under: row), theme: theme), scale: 1)
    try FileManager.default.createDirectory(at: SnapshotTests.folder, withIntermediateDirectories: true)
    // The picture kept for a person to look at is drawn two pixels a point; the one measured, one.
    try Picture.draw(SettingsView(model: Self.notSavedWindow(count: count, under: row), theme: theme)).png
      .write(to: SnapshotTests.folder.appendingPathComponent("settings-not-saved-row-\(row + 1)-of-\(count)-\(theme).png"))

    // 4 under the row's line of name and switch, two lines of 15, and the row's 6 under them.
    #expect(SettingsMetrics.notSavedHeight(lines: 2) == 34)
    #expect(drawn.width == 320)
    try #require(drawn.height == plain.height + 34, "the window is \(drawn.height) tall, and without the words \(plain.height)")
    let wordsTop = Self.firstRowLine + row * Self.rowTall + Self.wordsUnderLine
    // Everything down to the words is where it was: the title bar's side of the window does not move.
    var above = 0
    for y in 0..<(wordsTop - 4) {
      for x in 0..<320 where Picture.drawnDifferently(plain.color(x, y), drawn.color(x, y)) { above += 1 }
    }
    #expect(above == 0, "\(above) pixels over the words are not where they were")
    // Everything under them is as it was, 34 lower.
    var moved = 0
    for y in (wordsTop - 4)..<plain.height {
      for x in 0..<320 where Picture.drawnDifferently(plain.color(x, y), drawn.color(x, y + 34)) { moved += 1 }
    }
    #expect(moved == 0, "\(moved) pixels under the words are not what was there, 34 lower")

    let palette = Palette.of(theme)
    let background = [palette.window.red, palette.window.green, palette.window.blue].map { UInt8(($0 * 255).rounded()) }
    func marks(rows: Range<Int>, columns: Range<Int>) -> Int {
      var count = 0
      for y in rows { for x in columns where Picture.drawnDifferently(drawn.color(x, y), background) { count += 1 } }
      return count
    }
    // The first sentence in red on the first line, and words on the second line too: it wraps.
    let red = try #require(Self.redBox(drawn), "no red words are drawn")
    #expect(red.top >= wordsTop && red.bottom < wordsTop + 15, "the red sentence is at rows \(red.top) to \(red.bottom)")
    #expect((14...16).contains(red.left), "the red sentence starts at \(red.left)")
    #expect(marks(rows: (wordsTop + 15)..<(wordsTop + 30), columns: 14..<306) > 40, "the words do not go on to a second line")
    // The block is 292 wide: nothing of it is drawn in the window's 14 points at either side.
    #expect(marks(rows: wordsTop..<(wordsTop + 30), columns: 0..<14) == 0)
    #expect(marks(rows: wordsTop..<(wordsTop + 30), columns: 306..<320) == 0, "the words run into the window's right edge")
    // 4 clear points over the words and 6 under them.
    #expect(marks(rows: (wordsTop - 4)..<wordsTop, columns: 0..<270) == 0)
    #expect(marks(rows: (wordsTop + 30)..<(wordsTop + 36), columns: 0..<320) == 0)
  }

  @MainActor
  @Test(arguments: Theme.allCases)
  func theKeyboardRingOnTheSwitchThatCouldNotBeSavedStandsClearOfTheWordsUnderIt(theme: Theme) throws {
    let model = Self.notSavedWindow(count: 7, under: 2)
    let noRing = try Picture.draw(SettingsView(model: model, theme: theme), scale: 1)
    let ring = try Picture.draw(SettingsView(model: model, theme: theme, focus: SettingsFocus(row: 2)), scale: 1)
    try FileManager.default.createDirectory(at: SnapshotTests.folder, withIntermediateDirectories: true)
    try Picture.draw(SettingsView(model: model, theme: theme, focus: SettingsFocus(row: 2))).png
      .write(to: SnapshotTests.folder.appendingPathComponent("settings-not-saved-keyboard-on-row-3-\(theme).png"))
    let box = try #require(ring.boxDiffering(from: noRing), "no ring is drawn round the switch the keyboard is on")
    // Measured from what is drawn: the ring's lowest row against the highest row of the red words.
    let red = try #require(Self.redBox(noRing), "no red words are drawn")
    #expect(box.bottom < red.top, "the ring reaches row \(box.bottom), and the words start at row \(red.top)")
    #expect(Self.redBox(ring).map { [$0.left, $0.top, $0.right, $0.bottom] } == [red.left, red.top, red.right, red.bottom], "the ring changes the words")
    #expect(box.top > Self.firstRowLine + 2 * Self.rowTall, "the ring reaches over the row's own line")
    #expect(box.left >= 320 - 14 - 28 - 3 && box.right <= 320 - 14 + 3, "the ring is at columns \(box.left) to \(box.right)")
  }

  // The window is the app's real one over the real view, made as the app makes it and never shown.
  // macOS sizes it to what it holds a turn of the main loop after the view changes, so each change
  // is waited for by its own outcome, for no longer than a few seconds.
  @MainActor
  @Test func theSettingsWindowGrowsAndShrinksAtItsLowerEdgeSoItsTitleBarStaysWhereItIs() throws {
    let window = SettingsWindow()
    let host = NSHostingController(rootView: SettingsView(model: Self.notSavedWindow(count: 7, under: nil), theme: .dark))
    host.sizingOptions = [.preferredContentSize]
    window.contentViewController = host
    window.fit()
    window.move(origin: CGPoint(x: 300, y: 400))
    let before = window.frame
    #expect(window.contentRect(forFrameRect: before).size == CGSize(width: 320, height: SettingsMetrics.height(rows: 7)))

    func show(wordsUnder row: Int?, untilTheWindowIs tall: CGFloat) {
      host.rootView = SettingsView(model: Self.notSavedWindow(count: 7, under: row), theme: .dark)
      host.view.layoutSubtreeIfNeeded()
      let deadline = Date().addingTimeInterval(5)
      while window.frame.height != tall, Date() < deadline { RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.01)) }
    }
    show(wordsUnder: 2, untilTheWindowIs: before.height + 34)
    #expect(window.frame.height == before.height + 34, "the window did not grow by what the words take: it is \(window.frame.height) tall, and was \(before.height)")
    #expect(window.frame.maxY == before.maxY, "the title bar moved from \(before.maxY) to \(window.frame.maxY) when the window grew")
    #expect(window.frame.minX == before.minX)
    show(wordsUnder: nil, untilTheWindowIs: before.height)
    #expect(window.frame == before, "the window is not back where it was once the words are gone: \(window.frame)")
    #expect(!window.isVisible)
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
      "listModel(state, now: now, zone: .autoupdatingCurrent, hidden: hidden)", "settingsModel(state, now: now, hidden: hidden, unsaved: settings.unsaved, editing: settings.editing)",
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

  @Test func noListAndNoSetOfFactsForTheNotifierCanBeBuiltWithoutSayingWhichAccountsAreHidden() throws {
    let core = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("AccountLimitsCore")
    for (file, declared) in [("ListModel.swift", ["public func listModel("]), ("Notices.swift", ["public func noticeFacts(", "  public init(now: Int64, awakeMs: Int64,"])] {
      let lines = try String(contentsOf: core.appendingPathComponent(file), encoding: .utf8).components(separatedBy: "\n")
      for start in declared {
        let line = try #require(lines.first { $0.hasPrefix(start) }, "\(file) no longer declares \(start)")
        #expect(line.contains("hidden: Set<String>)"), "\(start) in \(file) does not end with the hidden accounts")
        #expect(!line.contains("hidden: Set<String> ="), "\(start) in \(file) lets a caller leave the hidden accounts out")
      }
    }
  }

  @Test func theAppAnswersEveryPressOnASwitchByReadingWhetherItSavedAndForgetsTheWordsWhenTheWindowCloses() throws {
    let wiring = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("AccountLimits/AccountLimitsApp.swift")
    let source = try String(contentsOf: wiring, encoding: .utf8)
    for needed in [
      "settings.unsaved = pressSwitch(key, shown: shown, keeper: keeper, unsaved: settings.unsaved, say: announce)",
      "AccessibilityNotification.Announcement(words).post()",
      "window.onClose = { [weak self] in self?.settingsClosed() }",
      "settings.unsaved = settings.unsaved.after(.windowClosed)",
    ] {
      #expect(source.contains(needed), "the app's wiring does not hold: \(needed)")
    }
    // The mouse and the keyboard both go through the one handler, and nothing asks the keeper to
    // switch an account without reading whether the switch was saved.
    #expect(!source.contains("keeper?.set("), "the app switches an account without reading whether it was saved")
    #expect(!source.contains("keeper.set("), "the app switches an account without reading whether it was saved")
    #expect(source.components(separatedBy: "pressSwitch(").count == 2, "the app answers a press on a switch in more than one place")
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

  @Test func theSettingsWindowAnswersTheArrowsTabSpaceReturnAndEscapeAndNoOtherKey() {
    #expect(SettingsWindow.key(code: 125, shift: false) == .next)
    #expect(SettingsWindow.key(code: 126, shift: false) == .previous)
    #expect(SettingsWindow.key(code: 48, shift: false) == .nextControl)
    #expect(SettingsWindow.key(code: 48, shift: true) == .previousControl)
    #expect(SettingsWindow.key(code: 124, shift: false) == .nextControl)
    #expect(SettingsWindow.key(code: 123, shift: false) == .previousControl)
    #expect(SettingsWindow.key(code: 53, shift: false) == .cancel)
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
