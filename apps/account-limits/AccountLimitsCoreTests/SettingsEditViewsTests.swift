import AppKit
import SwiftUI
import Testing
@testable import AccountLimitsCore

@Suite struct SettingsEditViewsTests {
  static let names = ["Work", "Studio", "Lab", "Side", "Spare", "Personal", "First", "Archive", "Fresh", "Pilot", "Office"]

  static func model(count: Int = 11, _ events: [AccountEditEvent] = [], secondsLater: Int64 = 0) -> SettingsModel {
    let rows = names.prefix(count).map { row($0, inUse: $0 == "Work", cells: [cell("five", 8)]) }
    let state = reduce(AppState(), .boardRead(.board(boardFile(rows))))
    let editing = AccountEditsTests.after(events).editing
    return settingsModel(state, now: At.now + secondsLater * 1_000, hidden: ["key-Archive"], unsaved: SettingsUnsaved(), editing: editing)
  }

  static let states: [(name: String, model: SettingsModel, openMenu: String?)] = {
    let rename: [AccountEditEvent] = AccountEditsTests.renamingStudio
    let email: [AccountEditEvent] = [rename[0], .typed("user1@example.com"), .saveChosen, .finished(.rename(account: "key-Studio", to: "user1@example.com"), .emailRefused)]
    let deleting = AccountEditsTests.deletingArchive
    return [
      ("at-rest", model(), nil),
      ("menu-open", model(), "key-Studio"),
      ("renaming", model([rename[0]]), nil),
      ("rename-saving", model(rename + [.saveChosen], secondsLater: 3), nil),
      ("rename-email-refused", model(email), nil),
      ("rename-not-saved", model(rename + [.saveChosen, .finished(AccountEditsTests.theRename, .notSaved)]), nil),
      ("delete-asking", model([deleting[0]]), nil),
      ("deleting", model(deleting, secondsLater: 4), nil),
      ("delete-not-saved", model(deleting + [.finished(AccountEditsTests.theDelete, .notSaved)]), nil),
      ("delete-asking-two-accounts", model(count: 2, [.deleteChosen(account: "key-Studio", name: "Studio")]), nil),
      ("delete-not-saved-two-accounts", model(count: 2, [.deleteChosen(account: "key-Studio", name: "Studio"), .confirmed, .finished(.delete(account: "key-Studio"), .notSaved)]), nil),
    ]
  }()

  @MainActor
  static func draw(_ model: SettingsModel, _ theme: Theme, openMenu: String? = nil, keyboard: SettingsKeyboard = SettingsKeyboard(), scale: Int = 1) throws -> Picture {
    try Picture.draw(SettingsView(model: model, theme: theme, keyboard: keyboard, openMenu: openMenu).environment(\.fieldsDrawnStill, true), scale: scale)
  }

  static func bytes(_ color: RGBA) -> [UInt8] { [color.red, color.green, color.blue].map { UInt8(($0 * 255).rounded()) } }

  @MainActor
  @Test(arguments: Theme.allCases) func everyStateIsDrawnForAPersonToLookAt(theme: Theme) throws {
    try FileManager.default.createDirectory(at: SnapshotTests.folder, withIntermediateDirectories: true)
    for state in Self.states {
      let picture = try Self.draw(state.model, theme, openMenu: state.openMenu, scale: 2)
      #expect(picture.width == 640)
      try picture.png.write(to: SnapshotTests.folder.appendingPathComponent("settings-edit-\(state.name)-\(theme).png"))
    }
  }

  @MainActor
  @Test(arguments: Theme.allCases) func everyRowHasItsMoreButtonBeforeItsSwitchAndTheWindowIsNoTallerForIt(theme: Theme) throws {
    let picture = try Self.draw(Self.model(), theme)
    #expect(picture.height == Int(SettingsMetrics.height(rows: 11)))
    let left = 320 - 14 - 62 - 12 - 20
    for index in 0..<11 {
      let middle = 25 + index * 33 + 1 + 6 + 10
      let dot = [left + 5, left + 6].contains { Picture.drawnDifferently(picture.color($0, middle), Self.bytes(Palette.of(theme).window)) }
      #expect(dot, "row \(index) draws no dots in its button")
      #expect(Picture.drawnDifferently(picture.color(left, middle), Self.bytes(Palette.of(theme).window)), "row \(index)'s button has no edge")
    }
  }

  @MainActor
  @Test(arguments: Theme.allCases) func theDeleteQuestionCoversTheRowsAndTheWindowGrowsToHoldAllOfIt(theme: Theme) throws {
    let rest = try Self.draw(Self.model(count: 2), theme)
    let asking = try Self.draw(Self.states[9].model, theme)
    let failed = try Self.draw(Self.states[10].model, theme)
    #expect(rest.height == Int(SettingsMetrics.height(rows: 2)))
    #expect(asking.height > rest.height)
    #expect(failed.height > asking.height)
    for picture in [asking, failed] {
      let red = try #require(HiddenAccountsTests.redBox(picture))
      #expect(red.bottom < picture.height - Int(SettingsMetrics.sheetInset), "the Delete button is cut off by the window's lower edge")
      #expect(picture.color(4, 60) != rest.color(4, 60), "the rows behind the question are not dimmed")
    }
    #expect(try Self.draw(Self.states[6].model, theme).height == Int(SettingsMetrics.height(rows: 11)), "a window tall enough already changed its height")
  }

  @MainActor
  @Test(arguments: Theme.allCases) func theKeyboardsPlaceIsRingedOnTheMoreButtonAndOnTheQuestionsButtons(theme: Theme) throws {
    let plain = try Self.draw(Self.model(), theme)
    let more = try Self.draw(Self.model(), theme, keyboard: SettingsKeyboard(row: SettingsFocus(row: 1, control: .more)))
    let box = try #require(more.boxDiffering(from: plain))
    #expect(box.left >= 320 - 14 - 62 - 12 - 20 - 3 && box.right <= 320 - 14 - 62 - 12 + 3)
    let asking = Self.states[6].model
    let noKey = try Self.draw(asking, theme)
    let cancel = try #require(try Self.draw(asking, theme, keyboard: SettingsKeyboard(sheet: .cancel)).boxDiffering(from: noKey))
    let delete = try #require(try Self.draw(asking, theme, keyboard: SettingsKeyboard(sheet: .delete)).boxDiffering(from: noKey))
    #expect(cancel.right <= delete.left + 6 && cancel.left < delete.left)
  }

  @Test func theKeysReachBothControlsOfEveryRowAndTheQuestionsTwoButtons() {
    var focus = SettingsFocus()
    var seen: [SettingsFocus] = []
    for _ in 0..<5 {
      focus = focus.after(.nextControl, rows: 2).focus
      seen.append(focus)
    }
    #expect(seen == [SettingsFocus(row: 0, control: .more), SettingsFocus(row: 0), SettingsFocus(row: 1, control: .more), SettingsFocus(row: 1), SettingsFocus(row: 0, control: .more)])
    for expected in seen.dropLast().reversed() {
      focus = focus.after(.previousControl, rows: 2).focus
      #expect(focus == expected)
    }
    #expect(SettingsFocus(row: 1, control: .more).after(.next, rows: 2).focus == SettingsFocus(row: 0, control: .more))
    #expect(SettingsFocus(row: 1, control: .more).after(.press, rows: 2).pressed == 1)

    let sheet = DeleteSheet(title: "Delete Archive?", failed: false, underWay: nil)
    #expect(SheetButton.after(.press, from: nil, in: sheet).pressed == nil)
    #expect(SheetButton.after(.nextControl, from: nil, in: sheet).focus == .cancel)
    #expect(SheetButton.after(.nextControl, from: .cancel, in: sheet).focus == .delete)
    #expect(SheetButton.after(.nextControl, from: .delete, in: sheet).focus == .cancel)
    #expect(SheetButton.after(.previousControl, from: nil, in: sheet).focus == .delete)
    #expect(SheetButton.after(.press, from: .delete, in: sheet).pressed == .delete)
    #expect(SheetButton.after(.cancel, from: .delete, in: sheet).pressed == .cancel)
    let underWay = DeleteSheet(title: "Delete Archive?", failed: false, underWay: "Deleting\u{2026}")
    #expect(SheetButton.after(.press, from: .delete, in: underWay).pressed == nil)
    #expect(SheetButton.after(.cancel, from: .delete, in: underWay).pressed == nil)
  }

  @MainActor
  @Test func theMenuOpensUnderItsButtonWithTheirRightEdgesTogether() {
    #expect(AccountMenu.corner(under: CGRect(x: 212, y: 64, width: 20, height: 20), width: 124) == CGPoint(x: 108, y: 88))
  }

  @MainActor
  final class LiveWindow {
    let window = SettingsWindow()
    var editing = AccountEditing()
    var asked: [AccountEdit] = []
    var keys: [SettingsKey] = []
    var places: [String: CGRect] = [:]
    private var host: NSHostingController<SettingsView>?

    init() {
      let host = NSHostingController(rootView: root)
      host.sizingOptions = [.preferredContentSize]
      self.host = host
      window.contentViewController = host
      window.onKey = { [weak self] in self?.keys.append($0) }
      window.fit()
      settle()
    }

    private var root: SettingsView {
      var handlers = SettingsHandlers()
      handlers.onEdit = { [weak self] in self?.send($0) }
      handlers.onMorePlaced = { [weak self] in self?.places[$0] = $1 }
      let state = reduce(AppState(), .boardRead(.board(boardFile(AccountEditsTests.rows))))
      let model = settingsModel(state, now: At.now, hidden: [], unsaved: SettingsUnsaved(), editing: editing)
      return SettingsView(model: model, theme: .dark, keyboard: SettingsKeyboard(), handlers: handlers)
    }

    func send(_ event: AccountEditEvent) {
      let (next, edit) = editing.after(event, now: At.now)
      editing = next
      if let edit { asked.append(edit) }
      host?.rootView = root
    }

    func settle(until done: () -> Bool = { false }, seconds: Double = 0.2) {
      let deadline = Date().addingTimeInterval(seconds)
      while !done(), Date() < deadline {
        host?.view.layoutSubtreeIfNeeded()
        RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.01))
      }
    }

    func picture() throws -> Data {
      let view = try #require(host?.view)
      view.appearance = NSAppearance(named: .darkAqua)
      view.layoutSubtreeIfNeeded()
      let bitmap = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
      view.cacheDisplay(in: view.bounds, to: bitmap)
      return try #require(bitmap.representation(using: .png, properties: [:]))
    }

    var fieldEditor: NSTextView? { window.firstResponder as? NSTextView }
  }

  @MainActor
  @Test func theWindowSaysWhereEachMoreButtonIsSoItsMenuOpensThere() throws {
    let live = LiveWindow()
    live.settle(until: { live.places.count == 3 }, seconds: 5)
    let place = try #require(live.places["key-Studio"])
    #expect(place == CGRect(x: 320 - 14 - 62 - 12 - 20, y: 25 + 33 + 1 + 6, width: 20, height: 20))
  }

  @MainActor
  @Test func aNameStopsAt100CharactersAndWhatDoesNotFitIsWhatWasTypedWhereverTheCaretIs() throws {
    let live = LiveWindow()
    live.send(.renameChosen(account: "key-Studio", name: "Studio"))
    live.settle(until: { live.fieldEditor != nil }, seconds: 5)
    let editor = try #require(live.fieldEditor, "the field did not take the keyboard")
    let full = String(repeating: "a", count: 100)
    editor.insertText(String(repeating: "a", count: 5_000), replacementRange: editor.selectedRange())
    live.settle()
    #expect(editor.string == full)
    editor.setSelectedRange(NSRange(location: 40, length: 0))
    editor.insertText("b", replacementRange: editor.selectedRange())
    live.settle()
    #expect(editor.string == full)
    #expect(editor.selectedRange() == NSRange(location: 40, length: 0))
    editor.setSelectedRange(NSRange(location: 40, length: 2))
    editor.insertText("bcd", replacementRange: editor.selectedRange())
    live.settle()
    #expect(editor.string == String(repeating: "a", count: 40) + "bc" + String(repeating: "a", count: 58))
    #expect(editor.selectedRange() == NSRange(location: 42, length: 0))
    editor.doCommand(by: #selector(NSResponder.insertNewline(_:)))
    live.settle(until: { !live.asked.isEmpty }, seconds: 5)
    #expect(live.asked == [.rename(account: "key-Studio", to: String(repeating: "a", count: 40) + "bc" + String(repeating: "a", count: 58))])
  }

  @MainActor
  @Test func theNameIsSelectedReadyToTypeOverAndReturnSavesAndEscapeCancels() throws {
    let live = LiveWindow()
    live.send(.renameChosen(account: "key-Studio", name: "Studio"))
    live.settle(until: { live.fieldEditor != nil }, seconds: 5)
    let editor = try #require(live.fieldEditor, "the field did not take the keyboard")
    #expect(editor.string == "Studio")
    #expect(editor.selectedRange() == NSRange(location: 0, length: 6), "the name is not selected")
    try FileManager.default.createDirectory(at: SnapshotTests.folder, withIntermediateDirectories: true)
    try live.picture().write(to: SnapshotTests.folder.appendingPathComponent("settings-edit-live-field.png"))
    editor.insertText("Design studio", replacementRange: editor.selectedRange())
    live.settle()
    editor.doCommand(by: #selector(NSResponder.insertNewline(_:)))
    live.settle(until: { !live.asked.isEmpty }, seconds: 5)
    #expect(live.asked == [AccountEditsTests.theRename])
    live.send(.finished(AccountEditsTests.theRename, .notSaved))
    live.settle(until: { live.fieldEditor != nil }, seconds: 5)
    let again = try #require(live.fieldEditor, "the field did not take the keyboard back after a save that failed")
    #expect(again.string == "Design studio")
    again.doCommand(by: #selector(NSResponder.cancelOperation(_:)))
    live.settle(until: { live.editing == AccountEditing() && live.fieldEditor == nil }, seconds: 5)
    #expect(live.editing == AccountEditing())
    #expect(live.window.firstResponder === live.window, "the window's own keys do not work once the field has closed")
    #expect(!live.window.isVisible)
  }
}
