import Foundation
@testable import AccountLimitsCore

// The settled design's decision checks, in Swift. Each reads what the app's rules decided for a
// frame (the list's model, the notifications) and holds it to the words of the decision's own check
// in the design's decision map. Nothing here reads a picture: this file imports no drawing framework,
// and a test holds it to that. What the menu bar item's own picture holds is read from its pixels by
// the adapter and handed in as plain figures.
//
// A check whose sentence also covers a surface that is not built yet (the desktop tile, the buttons)
// reports what it could read and is not ok, naming the issue that builds the rest, so a decision is
// never met on the half that exists.

/// What the app decided for one design frame.
struct FrameFacts {
  let frame: String
  /// The list the frame is drawn from; nil for a frame that shows no list.
  var model: ListModel?
  /// The names of the accounts the frame's fixture scenario shows, in order: every account but a
  /// hidden one, and a hidden one that is in use.
  var accounts: [String] = []
  /// The names of every account in the scenario, in order, and of those hidden in it.
  var allAccounts: [String] = []
  var inUse: [String] = []
  var hidden: [String] = []
  /// The Settings window on this frame; nil for a frame that does not show it.
  var settings: SettingsModel?
  /// The Settings button at the foot of this frame's list, measured from the list's top left
  /// corner; nil for a frame that shows no list.
  var settingsButton: CGRect?
  /// The notifications the app's rule sends for the design's four cases, and the design's own.
  var notices: [Notice] = []
  var settledNotices: [DesignFixture.SettledNotice] = []
  /// The box the app's own rule writes for a reader that cannot start, on the frame that shows it.
  var appBox: ProblemBox?
  /// The list as a window on this frame; nil for a frame that shows no list.
  var window: WindowFacts?
  /// The gauges of a frame that shows the menu bar alone; nil for any other frame.
  var menuBar: [Double]?
  /// The menu bar item as it was read from its own drawn picture, on each menu bar this frame
  /// shows, with the list open and with it closed; empty for a frame that shows no menu bar.
  var item: [ItemRead] = []

  var rows: [RowModel] {
    if case .rows(let rows)? = model?.body { rows } else { [] }
  }
}

/// What was read from the pixels of the menu bar item's own picture, drawn as its button draws it
/// on one menu bar, after the app's own driver was told the list is open or closed.
struct ItemRead: Equatable, Sendable {
  /// The box behind the gauges, read where the gauges do not cover it.
  struct Box: Equatable, Sendable {
    /// Its color as six hex digits, and how strongly it is drawn, in percent.
    var color: String
    var percent: Int
    /// Its width and height, and the radius of its corners, in points.
    var size: [Double]
    var corner: Double
  }

  /// "dark" or "light".
  var bar: String
  var listOpen: Bool
  /// The picture's width and height, in points.
  var size: [Double]
  /// Nil where the picture has no box.
  var box: Box?
  /// The tone of the filled part of the gauges as six hex digits; nil where no gauge has any.
  var gauges: String?

  /// Whether the gauges' tone is nearer white than black.
  var gaugesAreLight: Bool? {
    gauges.flatMap { Int($0.prefix(2), radix: 16) }.map { $0 > 127 }
  }
}

/// What the app decided for a frame's list as a window: its pin, what it asks of macOS, and what
/// opens and closes it. These are what the app asks for. What macOS then shows is not read here.
struct WindowFacts {
  var pinned: Bool
  var theme: Theme
  var pin: PinLook
  /// The pin's box, measured from the list's top left corner.
  var pinFrame: CGRect
  var listWidth: CGFloat
  /// The heading line with the space under it, down to the first line across the list.
  var headingTall: CGFloat
  var lastLabelInset: CGFloat
  /// What the app asks of macOS for the list with this frame's pin.
  var look: ListWindowLook
  var overFullScreenApps: Bool
  var closeControl: Bool
  /// Of everything the app answers, what closes an open list and what opens a closed one.
  var closedBy: [String]
  var openedBy: [String]
  /// Once the pin is switched: whether the list is still open, and still where it was.
  var openAfterPin: Bool
  var samePlaceAfterPin: Bool
  var closedAfterRestart: Bool
}

/// One finding of a check: what was read, and whether it is what the decision says.
struct CheckResult {
  let ok: Bool
  let detail: String

  static func all(_ parts: [CheckResult]) -> CheckResult {
    CheckResult(ok: parts.allSatisfy(\.ok), detail: parts.map(\.detail).joined(separator: "; "))
  }

  static func notBuilt(_ what: String, issue: Int) -> CheckResult {
    CheckResult(ok: false, detail: "\(what) is not built yet (claude-config#\(issue))")
  }

  static func same<T: Equatable>(_ what: String, _ got: T, _ want: T) -> CheckResult {
    got == want ? CheckResult(ok: true, detail: "\(what) is \(want)") : CheckResult(ok: false, detail: "\(what) is \(got), and the design says \(want)")
  }
}

struct DecisionCheck: Sendable {
  let id: String
  /// The finding on a frame, or nil where the frame shows nothing this check can read yet.
  let run: @Sendable (FrameFacts) -> CheckResult?
}

/// A decision the map verifies by a check that has nothing built to read yet.
struct UncheckedDecision {
  let id: String
  let waitsFor: String
  let issue: Int
}

let tilesIssue = 3982
let buttonsIssue = 3983

let uncheckedDecisions: [UncheckedDecision] = [
  UncheckedDecision(id: "D2", waitsFor: "the desktop tile", issue: tilesIssue),
  UncheckedDecision(id: "D6", waitsFor: "the Go live button and its column", issue: buttonsIssue),
  UncheckedDecision(id: "D7", waitsFor: "the Stop live buttons in the Settings window", issue: buttonsIssue),
  UncheckedDecision(id: "D8", waitsFor: "the desktop tile", issue: tilesIssue),
  UncheckedDecision(id: "D14", waitsFor: "Go live under way", issue: buttonsIssue),
  UncheckedDecision(id: "D17", waitsFor: "the desktop tile", issue: tilesIssue),
]

private func isFigure(_ gauge: Gauge) -> Bool {
  if case .figure = gauge { true } else { false }
}

private func keepsItsFigures(_ row: RowModel) -> Bool {
  !row.gauges.isEmpty && row.gauges.allSatisfy(isFigure)
}

/// Whether text holds a clock time or a date, as a reset time would.
func holdsATime(_ text: String) -> Bool {
  text.range(of: #"[0-9]:[0-9]{2}|\b(AM|PM)\b|\b(Jan|Feb|Mar|Apr|May|Jun|Jul|Aug|Sep|Oct|Nov|Dec) [0-9]"#, options: .regularExpression) != nil
}

/// Everything the list writes outside a row's words.
private func textOutsideTheWords(_ model: ListModel, _ rows: [RowModel]) -> [String] {
  var all = [model.heading] + model.columns + [model.footNote ?? "", model.box?.title ?? "", model.box?.body ?? ""]
  for row in rows {
    all.append(row.name)
    for gauge in row.gauges {
      if case .figure(let text, _, _) = gauge { all.append(text) }
    }
  }
  return all
}

private let listOnly: Set<String> = ["f5", "f6", "f7", "f8", "f9", "f10", "f11", "f12", "f13", "f15", "f16", "f17", "f21", "f22", "f23"]

private let itemPress = "a press on the menu bar item"

private func hex(_ color: RGBA) -> String {
  func part(_ value: Double) -> String { String(format: "%02x", Int((value * 255).rounded())) }
  return part(color.red) + part(color.green) + part(color.blue)
}

private func said(_ pin: PinLook) -> String {
  "\(pin.fill == nil ? "an unfilled" : "a filled") box with \(pin.solid ? "a solid" : "an outlined") pin of \(hex(pin.tone))"
}

/// Runs `body` on a frame that shows the list as a window, and nothing on any other frame.
private func onTheWindow(_ facts: FrameFacts, _ body: (WindowFacts) -> CheckResult) -> CheckResult? {
  guard listOnly.contains(facts.frame), let window = facts.window else { return nil }
  return body(window)
}

/// The rows carrying a reset time, each as its name, the limit whose bar the time is under and the
/// time's words.
private func resetTimes(_ rows: [RowModel]) -> [[String]] {
  rows.compactMap { row in
    row.reset.map { [row.name, limitColumns.indices.contains($0.column) ? limitColumns[$0.column].label : "no limit", $0.text] }
  }
}

/// Whether the one reset time is under a bar that reads full, which is the only place one may be.
private func underAFullBar(_ row: RowModel) -> Bool {
  guard let reset = row.reset, row.gauges.indices.contains(reset.column), case .figure(_, _, .full) = row.gauges[reset.column] else { return false }
  return true
}

/// Runs `body` on a frame that shows the list, and nothing on any other frame.
private func onTheList(_ facts: FrameFacts, _ body: (ListModel) -> CheckResult) -> CheckResult? {
  guard listOnly.contains(facts.frame), let model = facts.model else { return nil }
  return body(model)
}

let decisionChecks: [DecisionCheck] = [
  DecisionCheck(id: "D3") { facts in
    onTheList(facts) { _ in
      .same("the words after the names", facts.rows.map(\.words.text).filter { !$0.isEmpty },
            ["current", "use by 8:40 PM", "as of 9:14 AM", "last seen Nov 20"])
    }
  },
  DecisionCheck(id: "D5") { facts in
    onTheList(facts) { model in
      let timed = textOutsideTheWords(model, facts.rows).filter(holdsATime)
      let carrying = facts.rows.filter { $0.reset != nil }
      let astray = carrying.filter { !underAFullBar($0) }.map(\.name)
      return .all([
        .same("the accounts listed", facts.rows.map(\.name), facts.accounts),
        CheckResult(ok: timed.isEmpty, detail: timed.isEmpty ? "no time is written outside a row's words and its bars" : "a time is written outside a row's words and its bars: \(timed.joined(separator: ", "))"),
        CheckResult(ok: carrying.count <= 1, detail: carrying.count <= 1 ? "\(carrying.count) rows carry a reset time" : "\(carrying.count) rows carry a reset time, and the design allows one: \(carrying.map(\.name).joined(separator: ", "))"),
        CheckResult(ok: astray.isEmpty, detail: astray.isEmpty ? "no reset time is anywhere but under a full bar" : "a reset time is not under a full bar: \(astray.joined(separator: ", "))"),
      ])
    }
  },
  DecisionCheck(id: "D9") { facts in
    onTheList(facts) { model in
      var list = CheckResult(ok: false, detail: "the list is not starting up: \(model.body)")
      if case .skeleton(let rows, let foot) = model.body {
        let counts = foot.range(of: #"^reading your accounts, [0-9]+ s$"#, options: .regularExpression) != nil
        list = .all([.same("the list's placeholder rows", rows, 3), CheckResult(ok: counts, detail: "the list's foot reads \"\(foot)\"")])
      }
      return .all([list, .notBuilt("the tile's three placeholder rows", issue: tilesIssue)])
    }
  },
  DecisionCheck(id: "D10") { facts in
    onTheList(facts) { model in
      var list = CheckResult(ok: false, detail: "the list does not say there are no accounts: \(model.body)")
      if case .empty(let title, let text) = model.body {
        list = .all([
          .same("the list's title", title, "No accounts yet"),
          .same("the sentence under it", text, "An account shows up here once Claude Code has been used with it on either Mac."),
        ])
      }
      return .all([list, .notBuilt("the tile's No accounts yet", issue: tilesIssue)])
    }
  },
  DecisionCheck(id: "D11") { facts in
    onTheList(facts) { _ in
      let want = facts.frame == "f10" ? "reading\u{2026}" : "not read, as of 9:14 AM"
      let said = facts.rows.filter { $0.words.text == want }
      guard said.count == 1 else { return CheckResult(ok: false, detail: "\(said.count) rows read \"\(want)\", and the design shows one") }
      return CheckResult(ok: keepsItsFigures(said[0]), detail: "\(said[0].name) reads \"\(want)\" and \(keepsItsFigures(said[0]) ? "keeps" : "does not keep") its figures")
    }
  },
  DecisionCheck(id: "D12") { facts in
    onTheList(facts) { _ in
      let rows = facts.rows
      let dashedBesideFigures = rows.contains { $0.gauges.contains(.noFigure) && $0.gauges.contains(where: isFigure) }
      let emptyCell = rows.contains { $0.gauges.contains(.noSuchLimit) }
      let neverRead = rows.filter { $0.words == .notReadYet }
      let allDashed = !neverRead.isEmpty && neverRead.allSatisfy { $0.gauges.allSatisfy { $0 == .noFigure } }
      return .all([
        CheckResult(ok: dashedBesideFigures, detail: dashedBesideFigures ? "a limit with no figure is a dashed box" : "no row has a dashed box beside its figures"),
        CheckResult(ok: emptyCell, detail: emptyCell ? "a limit the plan lacks is an empty cell" : "no row has an empty cell for a limit its plan lacks"),
        CheckResult(ok: allDashed, detail: allDashed ? "an account never read says not read yet and is all dashed" : "no account that says not read yet is all dashed"),
      ])
    }
  },
  DecisionCheck(id: "D13") { facts in
    onTheList(facts) { _ in
      let said = facts.rows.filter { $0.words == .signInAgain }
      let toFix = said.first?.words.tone == .problem
      let words = CheckResult(ok: said.count == 1, detail: "\(said.count) rows read \"sign in again\"")
      let tone = CheckResult(ok: toFix, detail: toFix ? "its words are drawn as something to fix" : "its words are not drawn as something to fix")
      return .all([words, tone, .notBuilt("the Sign in button at the end of the row", issue: buttonsIssue), .notBuilt("the tile's row", issue: tilesIssue)])
    }
  },
  DecisionCheck(id: "D15") { facts in
    onTheList(facts) { model in
      let want = facts.frame == "f15" ? "Lookups stopped at 2:10 PM." : "Cannot read limits since 1:20 PM."
      let sentence = model.box?.body ?? ""
      let lost = facts.rows.filter { !keepsItsFigures($0) }.map(\.name)
      // Only the reader that cannot start has a rule in the app that writes its box.
      let own: [CheckResult] = facts.frame == "f16"
        ? [.same("the box the app's own rule writes", [facts.appBox?.title ?? "no box", facts.appBox?.body ?? ""], [want, sentence])]
        : []
      return .all(own + [
        .same("the box's title", model.box?.title ?? "no box", want),
        CheckResult(ok: sentence.hasSuffix("."), detail: sentence.isEmpty ? "the box has no sentence" : "the box's sentence is \"\(sentence)\""),
        CheckResult(ok: !facts.rows.isEmpty && lost.isEmpty, detail: lost.isEmpty ? "\(facts.rows.count) rows keep their figures" : "rows without their figures: \(lost.joined(separator: ", "))"),
      ])
    }
  },
  DecisionCheck(id: "D16") { facts in
    onTheList(facts) { model in
      let want = "This app is older than its code. Ask a Claude Code session to rebuild it."
      return .all([.same("the list's foot", model.footNote ?? "nothing", want), .same("the app's own foot line", ListWords.behind, want)])
    }
  },
  DecisionCheck(id: "D18") { facts in
    onTheList(facts) { _ in .same("the rows the list shows", facts.rows.count, 12) }
  },
  DecisionCheck(id: "D22") { facts in
    guard facts.frame == "f20" else { return nil }
    let titles = ["Sign in again for Side", "Client is not live yet", "Limits have not updated since 1:20 PM", "Lookups stopped at 2:10 PM"]
    return .all([
      .same("the notifications' titles", facts.notices.map(\.title), titles),
      .same("the design's titles", facts.settledNotices.map(\.title), titles),
      .same("the notifications' bodies", facts.notices.map(\.body), facts.settledNotices.map(\.body)),
    ])
  },
  DecisionCheck(id: "D23") { facts in
    onTheList(facts) { _ in
      let want: [String: [String]] = ["f5": ["Client", "5 hr", "4:10 PM"], "f12": ["Work", "5 hr", "5:55 PM"], "f21": ["Work", "Week", "Wed 11 AM"]]
      guard let one = want[facts.frame] else { return CheckResult(ok: false, detail: "the design names no reset time for \(facts.frame)") }
      let saysBackAt = facts.rows.filter { $0.words.text.contains("back at") || $0.spoken.contains("back at") }.map(\.name)
      let astray = facts.rows.filter { $0.reset != nil && !underAFullBar($0) }.map(\.name)
      return .all([
        .same("the reset times the list draws", resetTimes(facts.rows), [one]),
        CheckResult(ok: astray.isEmpty, detail: astray.isEmpty ? "the time is under a bar that reads full" : "the time is under a bar that does not read full: \(astray.joined(separator: ", "))"),
        CheckResult(ok: saysBackAt.isEmpty, detail: saysBackAt.isEmpty ? "no row reads back at" : "rows reading back at: \(saysBackAt.joined(separator: ", "))"),
        .notBuilt("the tile's reset time", issue: tilesIssue),
      ])
    }
  },
  DecisionCheck(id: "D24") { facts in
    onTheList(facts) { _ in
      let tall = facts.rows.filter { ListMetrics.rowHeight(carriesReset: $0.reset != nil) == 48 }.map(\.name)
      let others = Set(facts.rows.filter { $0.reset == nil }.map { ListMetrics.rowHeight(carriesReset: $0.reset != nil) })
      return .all([
        .same("the rows 48 points tall", tall, facts.rows.filter { $0.reset != nil }.map(\.name)),
        .same("how many rows carry the reset time", tall.count, 1),
        .same("the height of every other row", others, [36]),
        .notBuilt("the tile's taller row", issue: tilesIssue),
      ])
    }
  },
  DecisionCheck(id: "D25") { facts in
    onTheWindow(facts) { window in
      .all([
        .same("the accounts in the list that stays open", facts.rows.map(\.name), facts.accounts),
        .same("what closes the open list", window.closedBy, [itemPress]),
      ])
    }
  },
  DecisionCheck(id: "D26") { facts in
    onTheWindow(facts) { window in
      let blue = window.theme == .dark ? "409cff" : "0a62c9", gray = window.theme == .dark ? "b4b4ba" : "5c5c62"
      let want = window.pinned ? "a filled box with a solid pin of \(blue)" : "an unfilled box with an outlined pin of \(gray)"
      return .all([
        .same("the pin's name", PinLook.name, "Keep on top"),
        .same("the pin switched \(window.pinned ? "on" : "off")", said(window.pin), want),
      ])
    }
  },
  DecisionCheck(id: "D27") { facts in
    onTheWindow(facts) { window in
      // Only the no accounts list has a heading with no column labels under it.
      let labeled = facts.frame != "f9"
      return .all([
        .same("the pin's width and height", [window.pinFrame.width, window.pinFrame.height], [24, 20]),
        .same("the pin's right edge, inside the list's", window.listWidth - window.pinFrame.maxX, 17),
        .same("the pin's top, under the list's", window.pinFrame.minY, 13),
        .same("the list's width with no button column", window.listWidth, 470),
        .same("the heading line's height", window.headingTall, labeled ? 27 : 26),
        .same("how far before its gauges the Fable label ends", window.lastLabelInset, 30),
        .same("how far before the pin the Fable label ends", window.lastLabelInset - window.pinFrame.width, 6),
        .notBuilt("the button column, with the list 548 wide and the pin above it", issue: buttonsIssue),
      ])
    }
  },
  DecisionCheck(id: "D28") { facts in
    onTheWindow(facts) { window in
      .all([
        .same("the pin on this frame", window.pinned ? "on" : "off", "on"),
        .same("whether the app asks for the list above other apps' windows", window.look.aboveOtherApps, true),
        .same("whether the app asks for the list on every desktop Space", window.look.onEverySpace, true),
        .same("whether the app asks for the list over an app in full screen", window.overFullScreenApps, false),
      ])
    }
  },
  DecisionCheck(id: "D29") { facts in
    onTheWindow(facts) { window in
      .all([
        .same("the pin on this frame", window.pinned ? "on" : "off", "off"),
        .same("whether the list is open once its pin is switched", window.openAfterPin, true),
        .same("whether the list is where it was once its pin is switched", window.samePlaceAfterPin, true),
        .same("whether the app asks for the list above other apps' windows", window.look.aboveOtherApps, false),
      ])
    }
  },
  DecisionCheck(id: "D34") { facts in
    onTheWindow(facts) { window in
      .all([
        .same("whether the list has a close control", window.closeControl, false),
        .same("what closes the open list", window.closedBy, [itemPress]),
        .same("what opens the closed list", window.openedBy, [itemPress]),
        .same("whether a closed list is closed after a restart", window.closedAfterRestart, true),
      ])
    }
  },
  DecisionCheck(id: "D35") { facts in
    guard !facts.item.isEmpty else { return nil }
    return .all(facts.item.flatMap { read -> [CheckResult] in
      let on = "on a \(read.bar) menu bar with the list \(read.listOpen ? "open" : "closed")"
      let always: [CheckResult] = [
        .same("the item's picture \(on), in points", read.size, [34, 20]),
        .same("the tone of the item's gauges \(on)", read.gaugesAreLight.map { $0 ? "light" : "dark" } ?? "not drawn", read.bar == "dark" ? "light" : "dark"),
      ]
      guard read.listOpen else {
        return always + [.same("the item's box \(on)", read.box.map { "\($0.color) at \($0.percent) percent" } ?? "none", "none")]
      }
      return always + [
        .same("the color of the item's box \(on)", read.box?.color ?? "none", "ffffff"),
        .same("the strength of the item's box \(on), in percent", read.box?.percent ?? 0, 28),
        .same("the item's box \(on), in points", read.box?.size ?? [], [34, 20]),
        .same("the corners of the item's box \(on), in points", read.box?.corner ?? 0, 5),
      ]
    })
  },
  DecisionCheck(id: "D37") { facts in
    if let model = facts.model, let window = facts.window, let button = facts.settingsButton {
      return .all([
        .same("whether the list's foot carries the button", model.settingsButton, true),
        .same("the button's words", SettingsWords.button, "Settings\u{2026}"),
        .same("how far the button's right edge is from the Fable gauge's", window.listWidth - ListMetrics.sideInset - button.maxX, 0),
      ])
    }
    guard facts.settings != nil else { return nil }
    return .same("the window's title", SettingsWords.title, "Settings")
  },
  DecisionCheck(id: "D38") { facts in
    guard let settings = facts.settings else { return nil }
    let fills = Theme.allCases.map { hex(SwitchLook.of(on: true, palette: .of($0)).fill) }
    return .all([
      .same("the accounts the window lists", settings.rows.map(\.name), facts.allAccounts),
      .same("the heading over the switches", SettingsWords.showInList, "Show in list"),
      .same("the accounts whose menu renames and does not delete", settings.rows.filter { AccountMenuItem.offered(canDelete: $0.canDelete) == [.rename] }.map(\.name), facts.inUse),
      .same("the accounts whose menu renames and deletes", settings.rows.filter { AccountMenuItem.offered(canDelete: $0.canDelete) == [.rename, .delete] }.map(\.name), facts.allAccounts.filter { !facts.inUse.contains($0) }),
      .same("the accounts whose switch is off", settings.rows.filter { !$0.on }.map(\.name), facts.hidden),
      .same("the fill of a switch that is on, dark and light", fills, ["409cff", "0a62c9"]),
    ])
  },
  DecisionCheck(id: "D39") { facts in
    guard let model = facts.model, !facts.hidden.isEmpty else { return nil }
    let said = (textOutsideTheWords(model, facts.rows) + facts.rows.map(\.words.text)).filter { $0.localizedCaseInsensitiveContains("hidden") }
    return .all([
      .same("the accounts listed", facts.rows.map(\.name), facts.allAccounts.filter { !facts.hidden.contains($0) }),
      CheckResult(ok: said.isEmpty, detail: said.isEmpty ? "nothing on the list says an account is hidden" : "the list says an account is hidden: \(said.joined(separator: ", "))"),
      .notBuilt("the desktop tile", issue: tilesIssue),
    ])
  },
  DecisionCheck(id: "D40") { facts in
    guard let model = facts.model, let settings = facts.settings, let name = facts.hidden.first else { return nil }
    let row = facts.rows.first { $0.name == name }
    return .all([
      .same("whether \(name)'s row is on the list marked current", row.map { $0.inUse && $0.words == .current } ?? false, true),
      .same("the percents the menu bar item's three gauges show", model.menuBar.map { Int(($0 * 100).rounded()) }, [8, 22, 41]),
      .same("whether \(name)'s switch is on", settings.rows.first { $0.name == name }?.on ?? true, false),
      .notBuilt("the desktop tile", issue: tilesIssue),
    ])
  },
]
