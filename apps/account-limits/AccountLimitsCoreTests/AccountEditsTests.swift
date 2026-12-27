import AppKit
import Foundation
import SwiftUI
import Testing
@testable import AccountLimitsCore

@Suite(.timeLimit(.minutes(1))) struct AccountEditsTests {
  static let work = row("Work", inUse: true, cells: [cell("five", 8)])
  static let studio = row("Studio", cells: [cell("five", 20)])
  static let archive = row("Archive", cells: [cell("five", 0)])
  static let rows = [work, studio, archive]
  static let now = At.now

  static func after(_ events: [AccountEditEvent], from start: AccountEditing = AccountEditing()) -> (editing: AccountEditing, asked: [AccountEdit]) {
    var editing = start
    var asked: [AccountEdit] = []
    for event in events {
      let (next, edit) = editing.after(event, now: now)
      editing = next
      if let edit { asked.append(edit) }
    }
    return (editing, asked)
  }

  static func model(_ editing: AccountEditing, now: Int64 = now, rows: [BoardRow] = rows, unsaved: SettingsUnsaved = SettingsUnsaved()) -> SettingsModel {
    settingsModel(reduce(AppState(), .boardRead(.board(boardFile(rows)))), now: now, hidden: [], unsaved: unsaved, editing: editing)
  }

  static let renamingStudio: [AccountEditEvent] = [.renameChosen(account: "key-Studio", name: "Studio"), .typed("Design studio")]
  static let deletingArchive: [AccountEditEvent] = [.deleteChosen(account: "key-Archive", name: "Archive"), .confirmed]
  static let theRename = AccountEdit.rename(account: "key-Studio", to: "Design studio")
  static let theDelete = AccountEdit.delete(account: "key-Archive")

  @Test func aRenameStartsWithTheNameItHasAndIsAskedForOnceWithWhatWasTyped() throws {
    let start = Self.after([.renameChosen(account: "key-Studio", name: "Studio")])
    let field = try #require(Self.model(start.editing).rows[1].renaming)
    #expect(field == RenameField(text: "Studio", save: "Save", saving: false, canSave: true))
    #expect(Self.model(start.editing).rows.map { $0.renaming != nil } == [false, true, false])
    let saved = Self.after([.typed("  Design studio "), .saveChosen, .saveChosen], from: start.editing)
    #expect(saved.asked == [Self.theRename])
    #expect(saved.editing.isUnderWay)
  }

  @Test func anAccountWithNoNameOfItsOwnStartsWithAnEmptyFieldBecauseAnEmailAddressIsNeverAName() {
    let start = Self.after([.renameChosen(account: "key-Studio", name: "user1@example.com (Org A)")]).editing
    let shown = Self.model(start).rows[1].renaming
    #expect(shown?.text == "")
    #expect(shown?.canSave == false)
  }

  @Test(arguments: ["Work @ Acme", "me@home"])
  func aNameThatOnlyHoldsAnAtSignIsTheAccountsOwnAndStartsInTheField(name: String) {
    let start = Self.after([.renameChosen(account: "key-Studio", name: name)]).editing
    #expect(Self.model(start).rows[1].renaming?.text == name)
  }

  @Test func aBlankNameIsNotSavedAndAnUnchangedOneClosesTheFieldAskingForNothing() {
    let blank = Self.after([.renameChosen(account: "key-Studio", name: "Studio"), .typed("   "), .saveChosen])
    #expect(blank.asked.isEmpty)
    #expect(Self.model(blank.editing).rows[1].renaming?.canSave == false)
    let same = Self.after([.renameChosen(account: "key-Studio", name: "Studio"), .typed(" Studio "), .saveChosen])
    #expect(same.asked.isEmpty)
    #expect(same.editing == AccountEditing())
  }

  @Test func theFieldClosesOnceTheNameIsSavedAndNotBefore() {
    let saving = Self.after(Self.renamingStudio + [.saveChosen]).editing
    #expect(Self.model(saving).rows[1].renaming?.saving == true)
    #expect(Self.after([.typed("x"), .cancelChosen, .renameChosen(account: "key-Work", name: "Work")], from: saving).editing == saving)
    #expect(Self.after([.finished(Self.theRename, .saved)], from: saving).editing == AccountEditing())
  }

  @Test func anEmailRefusedAsANameKeepsWhatWasTypedAndSaysWhyUnderTheRow() {
    let events = [AccountEditEvent.renameChosen(account: "key-Studio", name: "Studio"), .typed("me@example.com"), .saveChosen]
    let refused = Self.after(events + [.finished(.rename(account: "key-Studio", to: "me@example.com"), .emailRefused)]).editing
    let row = Self.model(refused).rows[1]
    #expect(row.says == .emailRefused)
    #expect(row.renaming == RenameField(text: "me@example.com", save: "Save", saving: false, canSave: true))
    #expect(refused.problem == "That looks like an email address. Names are public, so use another one.")
    #expect(Self.model(Self.after([.typed("me")], from: refused).editing).rows[1].says == nil)
  }

  @Test func aRenameThatCouldNotBeSavedSaysSoUnderItsRowKeepsTheFieldAndCanBeSavedAgain() {
    let failed = Self.after(Self.renamingStudio + [.saveChosen, .finished(Self.theRename, .notSaved)]).editing
    #expect(Self.model(failed).rows.map(\.says) == [nil, .notSaved, nil])
    #expect(Self.model(failed).rows[1].name == "Studio")
    #expect(failed.problem == "Could not save this change. Ask a Claude Code session to check why.")
    let again = Self.after([.saveChosen], from: failed)
    #expect(again.asked == [Self.theRename])
    #expect(again.editing.problem == nil)
  }

  @Test func theWindowNeverSaysTwoThingsAtOnce() {
    let failed = Self.after(Self.renamingStudio + [.saveChosen, .finished(Self.theRename, .notSaved)]).editing
    let pressed = Self.after([.switchPressed], from: failed).editing
    #expect(Self.model(pressed, unsaved: SettingsUnsaved(account: "key-Archive")).rows.map(\.says) == [nil, nil, .notSaved])
    #expect(SettingsUnsaved(account: "key-Archive").after(.editStarted).account == nil)
  }

  @Test func anEditThatStartsSavesOrFailsClearsTheWordsOfASwitchThatCouldNotBeSaved() {
    func clears(_ event: AccountEditEvent, from editing: AccountEditing) -> Bool {
      let (after, asked) = editing.after(event, now: Self.now)
      return after.clearsUnsavedSwitch(after: event, asked: asked)
    }
    let open = Self.after(Self.renamingStudio).editing
    let saving = Self.after(Self.renamingStudio + [.saveChosen]).editing
    #expect(clears(.renameChosen(account: "key-Archive", name: "Archive"), from: open))
    #expect(clears(.deleteChosen(account: "key-Archive", name: "Archive"), from: open))
    #expect(clears(.saveChosen, from: open))
    #expect(clears(.finished(Self.theRename, .notSaved), from: saving))
    #expect(!clears(.finished(Self.theRename, .saved), from: saving))
    #expect(!clears(.typed("a"), from: open))
    #expect(!clears(.switchPressed, from: Self.after([.finished(Self.theRename, .notSaved)], from: saving).editing))
  }

  @Test func deletingAsksFirstByNameAndAsksTheHelperOnlyOnceItIsConfirmed() throws {
    let asking = Self.after([.deleteChosen(account: "key-Archive", name: "Archive")])
    #expect(asking.asked.isEmpty)
    let sheet = try #require(Self.model(asking.editing).sheet)
    #expect(sheet == DeleteSheet(title: "Delete Archive?", failed: false, underWay: nil))
    #expect(SettingsWords.deleteBody == "It leaves the list, the menu bar and Settings on both Macs. It comes back only if you sign in to it again.")
    #expect(Self.after([.cancelChosen], from: asking.editing).editing == AccountEditing())
    #expect(Self.after([.confirmed, .confirmed], from: asking.editing).asked == [Self.theDelete])
  }

  @Test func aDeleteUnderWayCountsItsSecondsCannotBeCanceledAndClosesOnceSaved() {
    let deleting = Self.after(Self.deletingArchive).editing
    #expect(Self.model(deleting).sheet?.underWay == "Deleting\u{2026}")
    #expect(Self.model(deleting, now: Self.now + 4_200).sheet?.underWay == "Deleting\u{2026} 4 s")
    #expect(Self.after([.cancelChosen], from: deleting).editing == deleting)
    #expect(Self.after([.finished(Self.theDelete, .saved)], from: deleting).editing == AccountEditing())
    let saving = Self.after(Self.renamingStudio + [.saveChosen]).editing
    #expect(Self.model(saving, now: Self.now + 2_000).rows[1].renaming?.save == "Saving\u{2026} 2 s")
  }

  @Test func aDeleteThatCouldNotBeSavedKeepsTheAccountSaysSoAndCanBeTriedAgain() {
    let failed = Self.after(Self.deletingArchive + [.finished(Self.theDelete, .notSaved)]).editing
    #expect(Self.model(failed).sheet == DeleteSheet(title: "Delete Archive?", failed: true, underWay: nil))
    #expect(Self.model(failed).rows.map(\.name) == ["Work", "Studio", "Archive"])
    #expect(failed.problem == "Could not delete this account. Ask a Claude Code session to check why.")
    #expect(Self.after([.confirmed], from: failed).asked == [Self.theDelete])
    #expect(Self.after([.cancelChosen], from: failed).editing == AccountEditing())
  }

  @Test func aBoardThatAlreadyHoldsTheChangeEndsItEvenWhereTheRunWasTakenAsFailed() {
    let failedDelete = Self.after(Self.deletingArchive + [.finished(Self.theDelete, .notSaved)]).editing
    #expect(Self.after([.boardRead(Self.rows)], from: failedDelete).editing == failedDelete)
    #expect(Self.after([.boardRead([Self.work, Self.studio])], from: failedDelete).editing == AccountEditing())
    let failedRename = Self.after(Self.renamingStudio + [.saveChosen, .finished(Self.theRename, .notSaved)]).editing
    #expect(Self.after([.boardRead(Self.rows)], from: failedRename).editing == failedRename)
    let renamed = BoardRow(key: "key-Studio", name: "Design studio", room: nil, inUse: false, useFirst: false, atLimit: false, neverRead: false, stale: false, notReadSince: nil, cells: [])
    #expect(Self.after([.boardRead([Self.work, renamed])], from: failedRename).editing == AccountEditing())
  }

  @Test func aBoardReadWhileANameIsTypedLeavesTheFieldAloneUnlessItsAccountIsGone() {
    let open = Self.after([.renameChosen(account: "key-Studio", name: "Studio")]).editing
    #expect(Self.after([.boardRead(Self.rows)], from: open).editing == open)
    #expect(Self.after([.boardRead([Self.work])], from: open).editing == AccountEditing())
  }

  @Test func anAccountThatComesIntoUseWhileItsDeleteIsAskedAboutIsNoLongerAskedAbout() {
    let asking = Self.after([.deleteChosen(account: "key-Archive", name: "Archive")]).editing
    let nowInUse = row("Archive", inUse: true, cells: [])
    #expect(Self.after([.boardRead([nowInUse])], from: asking).editing == AccountEditing())
  }

  @Test func closingTheWindowDropsWhatWasNotConfirmedAndKeepsWhatIsUnderWaySoItsFailureIsStillSaid() {
    #expect(Self.after(Self.renamingStudio + [.windowClosed]).editing == AccountEditing())
    #expect(Self.after([.deleteChosen(account: "key-Archive", name: "Archive"), .windowClosed]).editing == AccountEditing())
    let failed = Self.after(Self.deletingArchive + [.windowClosed, .finished(Self.theDelete, .notSaved)]).editing
    #expect(Self.model(failed).sheet?.failed == true)
  }

  @Test func anOutcomeOfAnotherChangeIsNotTakenForThisOne() {
    let deleting = Self.after(Self.deletingArchive).editing
    #expect(Self.after([.finished(.delete(account: "key-Studio"), .saved), .finished(Self.theRename, .saved)], from: deleting).editing == deleting)
  }

  @Test func theAccountInUseCanBeRenamedAndIsNeverOfferedADelete() {
    let rows = Self.model(AccountEditing()).rows
    #expect(rows.map(\.canDelete) == [false, true, true])
    #expect(AccountMenuItem.offered(canDelete: false) == [.rename])
    #expect(AccountMenuItem.offered(canDelete: true) == [.rename, .delete])
    #expect(rows.map(\.moreName) == ["Rename Work", "Rename or delete Studio", "Rename or delete Archive"])
  }

  @MainActor
  @Test func theMenuIsAMacMenuWhoseItemsSayWhatWasChosenWithDeleteInRed() throws {
    var chosen: [AccountMenuItem] = []
    let menu = AccountMenu(canDelete: true) { chosen.append($0) }
    #expect(menu.items.map(\.title) == ["Rename\u{2026}", "Delete\u{2026}"])
    let color = menu.items[1].attributedTitle?.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor
    #expect(color == .systemRed)
    for item in menu.items.reversed() {
      let target = try #require(item.target as? NSObject)
      target.perform(try #require(item.action), with: item)
    }
    #expect(chosen == [.delete, .rename])
    #expect(AccountMenu(canDelete: false) { _ in }.items.map(\.title) == ["Rename\u{2026}"])
  }

  @Test(arguments: [(0, EditOutcome.saved), (3, .saved), (8, .saved), (7, .emailRefused), (6, .notSaved), (1, .notSaved), (2, .notSaved)])
  func theHelpersExitCodeSaysWhetherTheChangeWasSaved(code: Int, outcome: EditOutcome) {
    #expect(EditOutcome(.exited(code: Int32(code), stdout: "", stderr: "")) == outcome)
  }

  @Test func aRunThatNeverStartedOrRanOutOfTimeIsNotTakenAsSaved() {
    #expect(EditOutcome(.timedOut) == .notSaved)
    #expect(EditOutcome(.couldNotStart("no node")) == .notSaved)
  }
}

@Suite(.timeLimit(.minutes(1))) struct AccountEditRunTests {
  let base: FiguresReaderTests
  let rename = AccountEdit.rename(account: "0123456789abcdef", to: "Design studio")
  let delete = AccountEdit.delete(account: "0123456789abcdef")

  init() throws {
    base = try FiguresReaderTests()
    base.files.contents[base.paths.board] = try Fixtures.data("fresh-figures.json")
  }

  private func kinds() async -> [String] {
    await base.events.all.map {
      switch $0 {
      case .readerFinished: "finished"
      case .boardRead: "board"
      default: "other"
      }
    }
  }

  @Test func anEditIsOneRunOfTheHelperWithTheChangeAddedToWhatEveryRunIsGiven() async throws {
    let reader = base.reader()
    #expect(await reader.edit(rename) == .saved)
    #expect(await reader.edit(delete) == .saved)
    let given = base.runner.specs.map(\.arguments)
    let usual = ["/home/tester/.claude/mods/account-room/bin/board.ts", "--out", base.paths.board, "--board-version", "1", "--repo", "example-owner/example-readings"]
    #expect(given == [usual + ["--rename", "0123456789abcdef", "--name", "Design studio"], usual + ["--delete", "0123456789abcdef"]])
    #expect(base.files.appended[base.paths.runs]?.count == 2)
    #expect(await kinds() == ["finished", "board", "finished", "board"])
  }

  @Test(arguments: [6, 7, 1, 2]) func aChangeThatWasNotSavedIsNeverTakenForAReaderThatStopped(code: Int) async {
    base.runner.answer = { _ in .exited(code: Int32(code), stdout: "", stderr: "board helper: no\n") }
    let outcome = await base.reader().edit(delete)
    #expect(outcome == (code == 7 ? .emailRefused : .notSaved))
    #expect(await kinds().isEmpty)
    #expect(base.files.appended[base.paths.runs]?.count == 1)
  }

  @Test func aChangeSavedWithNoBoardWrittenIsFollowedByARunThatWritesOne() async {
    base.runner.answer = { $0.arguments.contains("--delete") ? .exited(code: 8, stdout: "", stderr: "") : .exited(code: 0, stdout: "", stderr: "") }
    #expect(await base.reader().edit(delete) == .saved)
    #expect(base.runner.specs.map { $0.arguments.contains("--delete") } == [true, false])
    #expect(await kinds() == ["finished", "board"])
  }

  @Test func anEditWaitsForTheRunUnderWayAndTheNextRunWaitsForNeither() async {
    let gate = Gate()
    base.runner.gate = gate
    let reader = base.reader()
    async let run = reader.runOnce()
    while await gate.arrivals() == 0 { await Task.yield() }
    async let first = reader.edit(rename)
    async let second = reader.edit(delete)
    while await reader.waiting < 2 { await Task.yield() }
    #expect(base.runner.calls == 1)
    #expect(await reader.runOnce() == false)
    await gate.release()
    #expect(await run)
    #expect(await [first, second] == [.saved, .saved])
    #expect(base.runner.calls == 3)
    #expect(await reader.runOnce())
  }
}
