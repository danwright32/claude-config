import AppKit
import Foundation

public enum AccountEdit: Equatable, Sendable {
  case rename(account: String, to: String)
  case delete(account: String)

  var arguments: [String] {
    switch self {
    case .rename(let account, let name): ["--rename", account, "--name", name]
    case .delete(let account): ["--delete", account]
    }
  }
}

public enum EditOutcome: Equatable, Sendable {
  case saved
  case emailRefused
  case notSaved

  static let savedWithNoBoardCode: Int32 = 8
  static let emailRefusedCode: Int32 = 7

  init(_ outcome: RunOutcome) {
    guard case .exited(let code, _, _) = outcome else {
      self = .notSaved
      return
    }
    switch code {
    case Self.savedWithNoBoardCode: self = .saved
    case Self.emailRefusedCode: self = .emailRefused
    default: self = helperWroteCodes.contains(code) ? .saved : .notSaved
    }
  }
}

public enum AccountEditEvent: Equatable, Sendable {
  case renameChosen(account: String, name: String)
  case deleteChosen(account: String, name: String)
  case typed(String)
  case saveChosen
  case confirmed
  case cancelChosen
  case switchPressed
  case finished(AccountEdit, EditOutcome)
  case boardRead([BoardRow])
  case windowClosed
}

public struct AccountEditing: Equatable, Sendable {
  struct Renaming: Equatable, Sendable {
    enum Phase: Equatable, Sendable {
      case typing
      case saving(since: Int64)
      case refused(RowProblem)
    }

    let account: String
    let from: String
    var text: String
    var phase = Phase.typing

    var name: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
    var edit: AccountEdit { .rename(account: account, to: name) }
  }

  struct Deleting: Equatable, Sendable {
    enum Phase: Equatable, Sendable {
      case asking
      case deleting(since: Int64)
      case failed
    }

    let account: String
    let name: String
    var phase = Phase.asking

    var edit: AccountEdit { .delete(account: account) }
  }

  enum Step: Equatable, Sendable {
    case none
    case renaming(Renaming)
    case deleting(Deleting)
  }

  var step = Step.none

  public init() {}

  private init(_ step: Step) { self.step = step }

  public var isOpen: Bool { step != .none }

  public var isDeleting: Bool {
    if case .deleting = step { true } else { false }
  }

  public var isUnderWay: Bool {
    switch step {
    case .renaming(let r): if case .saving = r.phase { true } else { false }
    case .deleting(let d): if case .deleting = d.phase { true } else { false }
    case .none: false
    }
  }

  public func clearsUnsavedSwitch(after event: AccountEditEvent, asked: AccountEdit?) -> Bool {
    switch event {
    case .renameChosen, .deleteChosen: true
    case .finished: problem != nil
    case .typed, .saveChosen, .confirmed, .cancelChosen, .switchPressed, .boardRead, .windowClosed: asked != nil
    }
  }

  public var problem: String? {
    switch step {
    case .renaming(let r): if case .refused(let why) = r.phase { why.spoken } else { nil }
    case .deleting(let d): d.phase == .failed ? SettingsWords.notDeletedSpoken : nil
    case .none: nil
    }
  }

  public func after(_ event: AccountEditEvent, now: Int64) -> (editing: AccountEditing, edit: AccountEdit?) {
    switch event {
    case .renameChosen(let account, let name):
      guard !isUnderWay else { return (self, nil) }
      let own = SettingsWords.ownName(shownAs: name)
      return (AccountEditing(.renaming(Renaming(account: account, from: own, text: own))), nil)
    case .deleteChosen(let account, let name):
      guard !isUnderWay else { return (self, nil) }
      return (AccountEditing(.deleting(Deleting(account: account, name: name))), nil)
    case .cancelChosen, .windowClosed:
      return (isUnderWay ? self : AccountEditing(), nil)
    case .typed, .saveChosen, .confirmed, .switchPressed, .finished, .boardRead:
      break
    }
    switch step {
    case .none: return (self, nil)
    case .renaming(let renaming): return after(event, renaming, now: now)
    case .deleting(let deleting): return after(event, deleting, now: now)
    }
  }

  private func after(_ event: AccountEditEvent, _ renaming: Renaming, now: Int64) -> (AccountEditing, AccountEdit?) {
    var next = renaming
    switch event {
    case .typed(let text):
      guard !isUnderWay, text != renaming.text else { return (self, nil) }
      next.text = text
      next.phase = .typing
    case .switchPressed:
      guard case .refused = renaming.phase else { return (self, nil) }
      next.phase = .typing
    case .saveChosen:
      guard !isUnderWay, !renaming.name.isEmpty else { return (self, nil) }
      guard renaming.name != renaming.from else { return (AccountEditing(), nil) }
      next.phase = .saving(since: now)
      return (AccountEditing(.renaming(next)), renaming.edit)
    case .finished(let edit, let outcome):
      guard isUnderWay, edit == renaming.edit else { return (self, nil) }
      switch outcome {
      case .saved: return (AccountEditing(), nil)
      case .emailRefused: next.phase = .refused(.emailRefused)
      case .notSaved: next.phase = .refused(.notSaved)
      }
    case .boardRead(let rows):
      guard let row = rows.first(where: { $0.key == renaming.account }) else { return (AccountEditing(), nil) }
      let wasAsked = isUnderWay || renaming.phase == .refused(.notSaved)
      return (wasAsked && row.name == renaming.name ? AccountEditing() : self, nil)
    case .renameChosen, .deleteChosen, .confirmed, .cancelChosen, .windowClosed:
      return (self, nil)
    }
    return (AccountEditing(.renaming(next)), nil)
  }

  private func after(_ event: AccountEditEvent, _ deleting: Deleting, now: Int64) -> (AccountEditing, AccountEdit?) {
    var next = deleting
    switch event {
    case .confirmed:
      guard !isUnderWay else { return (self, nil) }
      next.phase = .deleting(since: now)
      return (AccountEditing(.deleting(next)), deleting.edit)
    case .finished(let edit, let outcome):
      guard isUnderWay, edit == deleting.edit else { return (self, nil) }
      if outcome == .saved { return (AccountEditing(), nil) }
      next.phase = .failed
      return (AccountEditing(.deleting(next)), nil)
    case .boardRead(let rows):
      guard let row = rows.first(where: { $0.key == deleting.account }) else { return (AccountEditing(), nil) }
      return (row.inUse && !isUnderWay ? AccountEditing() : self, nil)
    case .renameChosen, .deleteChosen, .typed, .saveChosen, .cancelChosen, .switchPressed, .windowClosed:
      return (self, nil)
    }
  }
}

public func accountsRead(by event: AppEvent, _ state: AppState, now: Int64) -> [BoardRow]? {
  guard case .boardRead(.board) = event else { return nil }
  return knownAccounts(state, now: now)
}

public enum RowProblem: Equatable, Sendable {
  case notSaved
  case emailRefused

  var words: (what: String, next: String) {
    switch self {
    case .notSaved: (SettingsWords.notSaved, SettingsWords.notSavedNext)
    case .emailRefused: ("That looks like an email address.", "Names are public, so use another one.")
    }
  }

  var spoken: String { "\(words.what) \(words.next)" }
}

public struct RenameField: Equatable, Sendable {
  public let text: String
  public let save: String
  public let saving: Bool
  public let canSave: Bool
}

public struct DeleteSheet: Equatable, Sendable {
  public let title: String
  public let failed: Bool
  public let underWay: String?

  public var spoken: String { "\(title) \(SettingsWords.deleteBody)" }
  var buttons: [SheetButton] { underWay == nil ? [.cancel, .delete] : [] }
}

public enum SheetButton: Equatable, Sendable {
  case cancel
  case delete

  public static func after(_ key: SettingsKey, from at: SheetButton?, in sheet: DeleteSheet) -> (focus: SheetButton?, pressed: SheetButton?) {
    let buttons = sheet.buttons
    guard let first = buttons.first, let last = buttons.last else { return (nil, nil) }
    switch key {
    case .press: return (at, at)
    case .cancel: return (at, .cancel)
    case .next, .nextControl: return (at == first ? last : first, nil)
    case .previous, .previousControl: return (at == last ? first : last, nil)
    }
  }
}

extension AccountEditing {
  func field(for account: String, now: Int64) -> RenameField? {
    guard case .renaming(let r) = step, r.account == account else { return nil }
    if case .saving(let since) = r.phase {
      return RenameField(text: r.text, save: SettingsWords.underWay(SettingsWords.saving, since: since, now: now), saving: true, canSave: false)
    }
    return RenameField(text: r.text, save: SettingsWords.save, saving: false, canSave: !r.name.isEmpty)
  }

  func problem(for account: String) -> RowProblem? {
    guard case .renaming(let r) = step, r.account == account, case .refused(let why) = r.phase else { return nil }
    return why
  }

  func sheet(now: Int64) -> DeleteSheet? {
    guard case .deleting(let d) = step else { return nil }
    var underWay: String?
    if case .deleting(let since) = d.phase { underWay = SettingsWords.underWay(SettingsWords.deleting, since: since, now: now) }
    return DeleteSheet(title: SettingsWords.deleteTitle(d.name), failed: d.phase == .failed, underWay: underWay)
  }
}

extension SettingsWords {
  static let cancel = "Cancel"
  static let save = "Save"
  static let saving = "Saving\u{2026}"
  static let delete = "Delete"
  static let deleting = "Deleting\u{2026}"
  static let tryAgain = "Try again"
  static let deleteBody = "It leaves the list, the menu bar and Settings on both Macs. It comes back only if you sign in to it again."
  static let notDeleted = "Could not delete this account."
  static let notDeletedSpoken = "\(notDeleted) \(notSavedNext)"

  static func deleteTitle(_ account: String) -> String { "Delete \(account)?" }
  static func fieldName(_ account: String) -> String { "New name for \(account)" }
  static func moreName(_ account: String, canDelete: Bool) -> String { canDelete ? "Rename or delete \(account)" : "Rename \(account)" }

  static func ownName(shownAs name: String) -> String { name.contains(/[^\s@()<>]+@[^\s@()<>]+\.[^\s@()<>]+/) ? "" : name }

  static func underWay(_ what: String, since: Int64, now: Int64) -> String {
    let seconds = (now - since) / 1_000
    return seconds > 0 ? "\(what) \(seconds) s" : what
  }
}

public enum AccountMenuItem: Equatable, Sendable {
  case rename
  case delete

  public static func offered(canDelete: Bool) -> [AccountMenuItem] { canDelete ? [.rename, .delete] : [.rename] }

  var title: String { self == .rename ? "Rename\u{2026}" : "Delete\u{2026}" }
}

@MainActor
public final class AccountMenu: NSMenu {
  private let offered: [AccountMenuItem]
  private let onChoice: (AccountMenuItem) -> Void

  public init(canDelete: Bool, onChoice: @escaping (AccountMenuItem) -> Void) {
    offered = AccountMenuItem.offered(canDelete: canDelete)
    self.onChoice = onChoice
    super.init(title: "")
    for (index, choice) in offered.enumerated() {
      let item = NSMenuItem(title: choice.title, action: #selector(choose), keyEquivalent: "")
      item.target = self
      item.tag = index
      if choice == .delete {
        item.attributedTitle = NSAttributedString(string: choice.title, attributes: [.foregroundColor: NSColor.systemRed, .font: NSFont.menuFont(ofSize: 0)])
      }
      addItem(item)
    }
  }

  public func show(under button: CGRect, in view: NSView) {
    popUp(positioning: nil, at: Self.corner(under: button, width: size.width), in: view)
  }

  static func corner(under button: CGRect, width: CGFloat) -> CGPoint {
    CGPoint(x: button.maxX - width, y: button.maxY + 4)
  }

  @available(*, unavailable)
  required init(coder: NSCoder) { fatalError("made in code alone") }

  @objc private func choose(_ item: NSMenuItem) { onChoice(offered[item.tag]) }
}
