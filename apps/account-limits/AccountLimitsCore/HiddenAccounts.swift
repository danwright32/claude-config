import AppKit
import Foundation

// Accounts hidden on this Mac: which accounts a surface shows, this Mac's file of hidden accounts,
// and the Settings window's rows, switches, keys and place. The views and the app's wiring draw and
// call what is decided here.
//
// `isShown` and `shownOn` are the app's own copy of the helper's functions of the same names
// (payload/mods/account-room/hooks/board.ts), so the list follows a switch at once instead of
// waiting for the helper's next run. The two are held to each other by one committed file of cases,
// payload/mods/account-room/tests/shown-cases.ts, which the mod's tests and this app's tests read.

/// Whether a surface on this Mac shows an account: every account but a hidden one, and a hidden one
/// all the same while it is the account in use.
public func isShown(key: String, inUse: Bool, hidden: Set<String>) -> Bool {
  inUse || !hidden.contains(key)
}

/// A board as a surface on this Mac draws it: the board without the rows of the accounts out of
/// sight, and without their reset times. So the one reset time and the menu bar item's gauges,
/// taken from the result, are what they would be if those accounts did not exist, and a board with
/// no account out of sight is left exactly as it is. The list, the menu bar item and the one reset
/// time all read this; only the Settings window reads the board whole.
public func shownOn(_ board: Board, hidden: Set<String>) -> Board {
  let outOfSight = Set(board.rows.filter { !isShown(key: $0.key, inUse: $0.inUse, hidden: hidden) }.map(\.key))
  return Board(
    at: board.at, notUpdating: board.notUpdating, rows: board.rows.filter { !outOfSight.contains($0.key) },
    resetOrder: board.resetOrder.filter { !outOfSight.contains($0.key) })
}

/// This Mac's file of hidden accounts, which the account room mod reads (`parseHidden` in its
/// hooks/store.ts) and only this app writes.
public enum HiddenAccountsFile {
  public static let version = 1

  public enum Read: Equatable, Sendable {
    case hidden(Set<String>)
    /// Why the text is no hidden accounts file this app reads. Never read as nothing hidden.
    case refused(String)
  }

  public static func parse(_ data: Data) -> Read {
    guard let json = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) else { return .refused("it is not JSON") }
    // A JSON true or false is a number to NSNumber, and is no version.
    guard let file = json as? [String: Any], let v = file["v"] as? NSNumber, CFGetTypeID(v) != CFBooleanGetTypeID(), let list = file["hidden"] as? [Any] else {
      return .refused("it is not a hidden accounts file")
    }
    guard v.doubleValue == Double(version) else { return .refused("it was written by version \(v) of the app, and this one reads version \(version)") }
    let keys = list.compactMap { $0 as? String }
    guard keys.count == list.count else { return .refused("its list holds something that is not an account") }
    return .hidden(Set(keys))
  }

  /// The file's whole text for these accounts: their keys in order, so the same accounts always
  /// write the same bytes.
  public static func text(_ hidden: Set<String>) -> String {
    let keys = hidden.sorted().map { key in
      (try? JSONEncoder().encode(key)).flatMap { String(data: $0, encoding: .utf8) } ?? "\"\""
    }
    return "{\"v\":\(version),\"hidden\":[\(keys.joined(separator: ","))]}\n"
  }
}

/// This Mac's hidden accounts as the app holds them: read once at launch, written whole at each
/// switch.
public enum HiddenAccountsStore {
  struct CouldNotWrite: Error, CustomStringConvertible {
    let description: String
  }

  public struct AtLaunch: Sendable {
    public let hidden: Set<String>
    /// What to say about a file that is there and could not be used.
    public let problems: [String]
    public let save: @Sendable (Set<String>) throws -> Void
  }

  /// No file hides nothing. A file that cannot be used hides nothing either and says why, and the
  /// app never replaces the only copy of it: a file it read is first kept beside it as it was, and
  /// a file it could not read, or could not keep, is not written over for the rest of this run.
  public static func atLaunch(files: FileStore, paths: AppPaths) -> AtLaunch {
    let path = paths.hiddenAccounts
    var hidden: Set<String> = []
    var problems: [String] = []
    var refusal: String?
    do {
      if let data = try files.read(path) {
        switch HiddenAccountsFile.parse(data) {
        case .hidden(let read):
          hidden = read
        case .refused(let why):
          do {
            try files.write(data, to: paths.hiddenAccountsUnusable)
            problems.append("\(path) could not be used (\(why)), so no account is hidden; the file as it was is kept at \(paths.hiddenAccountsUnusable)")
          } catch {
            problems.append("\(path) could not be used (\(why)), so no account is hidden")
            refusal = "\(path) could not be used and could not be kept at \(paths.hiddenAccountsUnusable) (\(error.localizedDescription)), so it is left as it is"
          }
        }
      }
    } catch {
      problems.append("could not read \(path): \(error.localizedDescription), so no account is hidden")
      refusal = "\(path) could not be read when the app started, so it is left as it is"
    }
    let left = refusal
    return AtLaunch(hidden: hidden, problems: problems) { hidden in
      if let left { throw CouldNotWrite(description: left) }
      do {
        try files.write(Data(HiddenAccountsFile.text(hidden).utf8), to: path)
      } catch {
        throw CouldNotWrite(description: "could not write \(path): \(error.localizedDescription)")
      }
    }
  }
}

/// The hidden accounts for this run of the app. A switch takes only once the file holds it, so
/// what the app shows and what the account room card reads from that file never differ.
@MainActor
public final class HiddenAccountsKeeper {
  public private(set) var hidden: Set<String>
  private let save: (Set<String>) throws -> Void
  private let report: (String) -> Void

  public init(hidden: Set<String>, save: @escaping (Set<String>) throws -> Void, report: @escaping (String) -> Void) {
    self.hidden = hidden
    self.save = save
    self.report = report
  }

  /// Switches an account's Show in list switch. Returns whether the switch took.
  @discardableResult
  public func set(_ key: String, shown: Bool) -> Bool {
    var next = hidden
    if shown { next.remove(key) } else { next.insert(key) }
    guard next != hidden else { return true }
    do {
      try save(next)
    } catch {
      report("the Show in list switch was not changed: \(error)")
      return false
    }
    hidden = next
    return true
  }
}

public enum SettingsWords {
  public static let title = "Settings"
  /// The button at the list's foot that opens the window.
  public static let button = "Settings\u{2026}"
  public static let showInList = "Show in list"

  /// A switch shows no words, so this is its name for a screen reader.
  public static func switchName(_ account: String) -> String {
    "\(showInList), \(account)"
  }

  /// Under an account's row when its switch could not be saved: what happened, then what to do
  /// about it.
  public static let notSaved = "Could not save this change."
  public static let notSavedNext = "Ask a Claude Code session to check why."
  /// The two sentences as a screen reader is told them when they appear.
  public static let notSavedSpoken = "\(notSaved) \(notSavedNext)"
}

public struct SettingsRow: Equatable, Sendable, Identifiable {
  /// The account's key on the board.
  public let id: String
  public let name: String
  /// Whether the switch is on. It follows the hidden accounts alone, so a hidden account that is
  /// shown because it is in use still has its switch off.
  public let on: Bool
  public let canDelete: Bool
  public let says: RowProblem?
  public let renaming: RenameField?

  public init(id: String, name: String, on: Bool, notSaved: Bool = false, canDelete: Bool = true, says: RowProblem? = nil, renaming: RenameField? = nil) {
    self.id = id
    self.name = name
    self.on = on
    self.canDelete = canDelete
    self.says = says ?? (notSaved ? .notSaved : nil)
    self.renaming = renaming
  }

  public var notSaved: Bool { says == .notSaved }
  public var switchName: String { SettingsWords.switchName(name) }
  public var moreName: String { SettingsWords.moreName(name, canDelete: canDelete) }
}

/// What happens to a Show in list switch, as the words about a switch that could not be saved
/// follow it.
public enum SwitchEvent: Equatable, Sendable {
  /// This account's switch was pressed, and its change was saved or could not be.
  case pressed(account: String, saved: Bool)
  case editStarted
  case windowClosed
}

/// The account whose switch was pressed last and could not be saved, which the Settings window
/// says under that account's row. There is none in a window just opened, and none once a press
/// has saved.
public struct SettingsUnsaved: Equatable, Sendable {
  /// The account's key on the board.
  public var account: String?

  public init(account: String? = nil) {
    self.account = account
  }

  public func after(_ event: SwitchEvent) -> SettingsUnsaved {
    switch event {
    case .pressed(let account, let saved): SettingsUnsaved(account: saved ? nil : account)
    case .editStarted, .windowClosed: SettingsUnsaved()
    }
  }
}

/// A press on an account's Show in list switch. The keeper is asked to save it; when it could not,
/// the switch stays where it was, the window says so under that account's row, and a screen reader
/// is told the same words through `say`.
@MainActor
public func pressSwitch(
  _ key: String, shown: Bool, keeper: HiddenAccountsKeeper, unsaved: SettingsUnsaved, say: (String) -> Void
) -> SettingsUnsaved {
  let saved = keeper.set(key, shown: shown)
  if !saved { say(SettingsWords.notSavedSpoken) }
  return unsaved.after(.pressed(account: key, saved: saved))
}

/// The Settings window as its view draws it.
public struct SettingsModel: Equatable, Sendable {
  public let rows: [SettingsRow]
  public let sheet: DeleteSheet?
  public let canEdit: Bool

  public init(rows: [SettingsRow], sheet: DeleteSheet? = nil, canEdit: Bool = true) {
    self.rows = rows
    self.sheet = sheet
    self.canEdit = canEdit
  }
}

/// Every account this Mac knows, in the list's order, each with its switch. It reads the board the
/// list has already read, so there is nothing for the window to wait for. The account `unsaved`
/// names, if it is still on the board, has the words about its switch under its row.
public func settingsModel(_ state: AppState, now: Int64, hidden: Set<String>, unsaved: SettingsUnsaved, editing: AccountEditing = AccountEditing()) -> SettingsModel {
  let rows = knownAccounts(state, now: now).map { row in
    SettingsRow(
      id: row.key, name: row.name, on: !hidden.contains(row.key), notSaved: row.key == unsaved.account, canDelete: !row.inUse,
      says: editing.problem(for: row.key), renaming: editing.field(for: row.key, now: now))
  }
  return SettingsModel(rows: rows, sheet: editing.sheet(now: now), canEdit: !editing.isUnderWay)
}

public func knownAccounts(_ state: AppState, now: Int64) -> [BoardRow] {
  state.board.flatMap { currentBoard($0, now: now) }?.rows ?? []
}

/// A Show in list switch as it is drawn.
public struct SwitchLook: Equatable, Sendable {
  public static let size = CGSize(width: 28, height: 16)
  public static let knob: CGFloat = 12
  /// The knob stands a point inside the switch's one point edge.
  public static let knobInset: CGFloat = 2

  public let fill: RGBA
  public let edge: RGBA
  public let knobColor: RGBA
  /// How far the knob's left side stands from the switch's.
  public let knobX: CGFloat
  /// What a screen reader says the switch is set to.
  public let spoken: String

  public static func of(on: Bool, palette: Palette) -> SwitchLook {
    on
      ? SwitchLook(fill: palette.blue, edge: palette.blue, knobColor: palette.onFill, knobX: size.width - knobInset - knob, spoken: "on")
      : SwitchLook(fill: palette.track, edge: palette.buttonEdge, knobColor: palette.text, knobX: knobInset, spoken: "off")
  }
}

/// The settled sizes of the Settings window, in points.
public enum SettingsMetrics {
  public static let width: CGFloat = 320
  static let sideInset: CGFloat = 14
  static let topInset: CGFloat = 6
  static let bottomInset: CGFloat = 8
  /// The Show in list line: the space above its words, their line, and the space under them.
  static let headingAbove: CGFloat = 2
  static let headingLine: CGFloat = 13
  static let headingBelow: CGFloat = 4
  /// A row under its line: the space above and below what it holds, and what it holds.
  static let rowPadding: CGFloat = 6
  static let rowContent: CGFloat = 20
  static let nameGap: CGFloat = 12
  /// The cell at a row's end that the switch stands in, at its right.
  static let switchCell: CGFloat = 62

  static let more: CGFloat = 20
  static let moreDot: CGFloat = 2.4
  static let moreDotGap: CGFloat = 1.6
  static let buttonCorner: CGFloat = 5
  static let held = 0.6

  static let field: CGFloat = 22
  static let fieldInset: CGFloat = 7
  static let pairGap: CGFloat = 6

  static let sheetInset: CGFloat = 24
  static let sheetTop: CGFloat = 68
  static let sheetCorner: CGFloat = 10
  static let sheetFontSize: CGFloat = 12
  static let sheetLineHeight: CGFloat = 17

  static let rowHeight: CGFloat = 1 + rowPadding + rowContent + rowPadding

  /// The words under a row whose switch could not be saved: the space between the row's line of
  /// name and switch and the words, their size, and the height of each line they take.
  static let notSavedAbove: CGFloat = 4
  static let notSavedFontSize: CGFloat = 11
  static let notSavedLineHeight: CGFloat = 15

  /// What the window holds under its title bar, for this many accounts.
  public static func height(rows: Int) -> CGFloat {
    topInset + headingAbove + headingLine + headingBelow + CGFloat(rows) * rowHeight + bottomInset
  }

  /// How much taller a row is, and so the window, while the words stand under it on this many lines.
  public static func notSavedHeight(lines: Int) -> CGFloat {
    notSavedAbove + CGFloat(lines) * notSavedLineHeight
  }
}

/// The Settings button at the list's foot.
public enum SettingsButtonLook {
  public static let size = CGSize(width: 72, height: 20)
  /// The space between the line over the foot and the button, and under the button to the list's edge.
  static let above: CGFloat = 8
  static let below: CGFloat = 11

  /// The button's box in a list of this size, measured from the list's top left corner with y
  /// growing downward: its right edge on the gauges' right end, at the list's foot.
  public static func frame(list: CGSize) -> CGRect {
    CGRect(x: list.width - ListMetrics.sideInset - size.width, y: list.height - below - size.height, width: size.width, height: size.height)
  }
}

/// A key pressed in the Settings window.
public enum SettingsKey: Equatable, Sendable {
  case next
  case previous
  case nextControl
  case previousControl
  case press
  case cancel
}

public struct SettingsFocus: Equatable, Sendable {
  public enum Control: Equatable, Sendable {
    case more
    case show
  }

  public var row: Int?
  public var control: Control

  public init(row: Int? = nil, control: Control = .show) {
    self.row = row
    self.control = control
  }

  public func after(_ key: SettingsKey, rows: Int) -> (focus: SettingsFocus, pressed: Int?) {
    guard rows > 0 else { return (SettingsFocus(), nil) }
    let at = row.map { min($0, rows - 1) }
    switch key {
    case .next: return (SettingsFocus(row: at.map { ($0 + 1) % rows } ?? 0, control: control), nil)
    case .previous: return (SettingsFocus(row: at.map { ($0 + rows - 1) % rows } ?? rows - 1, control: control), nil)
    case .nextControl:
      guard let at else { return (SettingsFocus(row: 0, control: .more), nil) }
      return (control == .more ? SettingsFocus(row: at, control: .show) : SettingsFocus(row: (at + 1) % rows, control: .more), nil)
    case .previousControl:
      guard let at else { return (SettingsFocus(row: rows - 1, control: .show), nil) }
      return (control == .show ? SettingsFocus(row: at, control: .more) : SettingsFocus(row: (at + rows - 1) % rows, control: .show), nil)
    case .press: return (SettingsFocus(row: at, control: control), at)
    case .cancel: return (self, nil)
    }
  }
}

/// What the app asks of macOS for the Settings window: an ordinary window.
public enum SettingsWindowLook {
  public static let aboveOtherApps = false
  public static let onEverySpace = false
  public static let takesKeyboard = true
  public static let closeControl = true

  /// Where the window's lower left corner goes so the window stands in the middle of what a screen shows.
  public static func origin(window: CGSize, visible: CGRect) -> CGPoint {
    CGPoint(x: (visible.midX - window.width / 2).rounded(), y: (visible.midY - window.height / 2).rounded())
  }
}

/// The Settings window, as the opener uses it.
@MainActor
public protocol SettingsWindowSurface: AnyObject {
  var isShown: Bool { get }
  var size: CGSize { get }
  func fit()
  func move(origin: CGPoint)
  /// Brings the window in front and gives it the keyboard.
  func showTakingKeyboard()
}

/// Opens the Settings window: in the middle of the main screen when it is not already open, and in
/// front with the keyboard either way.
@MainActor
public func openSettings(_ window: SettingsWindowSurface, visible: CGRect?) {
  if !window.isShown {
    window.fit()
    if let visible { window.move(origin: SettingsWindowLook.origin(window: window.size, visible: visible)) }
  }
  window.showTakingKeyboard()
}

/// The Settings window: an ordinary titled window with a close control, which takes the keyboard
/// and stays among other apps' windows.
public final class SettingsWindow: NSWindow, SettingsWindowSurface {
  /// Called with each key the window's rows answer.
  public var onKey: ((SettingsKey) -> Void)?
  /// Called once the window has closed, by its close control or by Command W.
  public var onClose: (() -> Void)?

  public init() {
    var style: NSWindow.StyleMask = [.titled]
    if SettingsWindowLook.closeControl { style.insert(.closable) }
    super.init(contentRect: .zero, styleMask: style, backing: .buffered, defer: true)
    title = SettingsWords.title
    isReleasedWhenClosed = false
    level = SettingsWindowLook.aboveOtherApps ? .floating : .normal
    collectionBehavior = SettingsWindowLook.onEverySpace ? [.canJoinAllSpaces] : []
  }

  public override var canBecomeKey: Bool { SettingsWindowLook.takesKeyboard }
  public override var canBecomeMain: Bool { SettingsWindowLook.takesKeyboard }

  /// The key a key press stands for in this window; nil for a key it does not answer.
  public static func key(code: UInt16, shift: Bool) -> SettingsKey? {
    switch code {
    case 125: .next
    case 126: .previous
    case 48: shift ? .previousControl : .nextControl
    case 124: .nextControl
    case 123: .previousControl
    case 49, 36, 76: .press
    case 53: .cancel
    default: nil
    }
  }

  private static let textCommands: [String: Selector] = [
    "x": #selector(NSText.cut(_:)), "c": #selector(NSText.copy(_:)), "v": #selector(NSText.paste(_:)), "a": #selector(NSText.selectAll(_:)),
  ]

  public override func performKeyEquivalent(with event: NSEvent) -> Bool {
    if event.modifierFlags.intersection(.deviceIndependentFlagsMask).subtracting(.capsLock) == .command, let letter = event.charactersIgnoringModifiers?.lowercased() {
      if letter == "w" {
        performClose(nil)
        return true
      }
      if let editor = firstResponder as? NSText, let command = Self.textCommands[letter] { return editor.tryToPerform(command, with: nil) }
    }
    return super.performKeyEquivalent(with: event)
  }

  public override func keyDown(with event: NSEvent) {
    guard let key = Self.key(code: event.keyCode, shift: event.modifierFlags.contains(.shift)) else { return super.keyDown(with: event) }
    onKey?(key)
  }

  public override func close() {
    super.close()
    onClose?()
  }

  public var isShown: Bool { isVisible }
  public var size: CGSize { frame.size }

  public func fit() {
    guard let view = contentViewController?.view else { return }
    view.layoutSubtreeIfNeeded()
    setContentSize(view.fittingSize)
  }

  public func move(origin: CGPoint) {
    setFrameOrigin(origin)
  }

  public func showTakingKeyboard() {
    NSApp.activate(ignoringOtherApps: true)
    makeKeyAndOrderFront(nil)
  }
}
