import AppKit
import Foundation
import SwiftUI
@testable import AccountLimitsCore

// The app's side of the design match score. `fill` takes a capture folder whose design side is
// already drawn (capture-web.mjs --design-only) and writes the build's side into it: a picture of
// each frame that is built, drawn through the shared DesignScoreCapture helper at the design
// picture's size, and each frame's decision checks. A frame that is not built gets no picture: it is
// recorded in the capture's own field for a build that could not be drawn, naming the issue that
// builds it, which the score reports as no score for that frame and never as a match. A frame whose
// picture an exception in the design file skips gets no picture and no such record, only its checks.
// A frame this file does not know stops the capture.

/// How a design frame is drawn by the app today.
enum FrameBuild: Equatable {
  /// The full list under the menu bar item, from this fixture scenario.
  case list(scenario: String, theme: Theme)
  /// The Settings window alone, in dark and in light, from this fixture scenario. `unsaved` names
  /// the account whose switch was just pressed and could not be saved, on the frame that draws that,
  /// and `edits` is what the person did to rename or delete an account, with the seconds since.
  case settings(scenario: String, unsaved: String?, edits: [AccountEditEvent] = [], secondsLater: Int64 = 0)
  /// The menu bar alone, the list closed and open, on a light and on a dark menu bar, with the
  /// gauges of this fixture scenario.
  case menuBars(scenario: String)
  /// The right end of the menu bar with the list closed, on a dark and on a light menu bar, each as
  /// settled and then with the dot it wears while another account can be used, with the gauges of
  /// this fixture scenario.
  case markedBars(scenario: String)
  case notBuilt(what: String, issue: Int)
  /// No picture of the build is drawn, because an exception in the design file skips this whole
  /// frame's picture. Its decisions are still checked.
  case pictureExcepted

  var isBuilt: Bool {
    switch self {
    case .list, .settings, .menuBars, .markedBars: true
    case .notBuilt, .pictureExcepted: false
    }
  }
}

/// Every frame of the settled design. A test holds this to the design file's own list of frames.
let designFrameBuilds: [String: FrameBuild] = {
  var all: [String: FrameBuild] = [:]
  for frame in listFrames { all[frame.id] = .list(scenario: frame.scenario, theme: frame.id == "f6" ? .light : .dark) }
  for id in ["f1", "f2", "f3", "f4", "f18"] { all[id] = .notBuilt(what: "the desktop widget's tiles", issue: tilesIssue) }
  all["f14"] = .notBuilt(what: "Go live under way and its buttons", issue: buttonsIssue)
  all["f19"] = .settings(scenario: "hidden", unsaved: nil)
  all["f24"] = .notBuilt(what: "the Stop live buttons in the Settings window", issue: buttonsIssue)
  // macOS draws a notification's banner, so the app has no picture of this frame to give.
  all["f20"] = .pictureExcepted
  // These two show the list beside another app's window, which the app cannot draw.
  for id in windowFrames.keys { all[id] = .pictureExcepted }
  all["f27"] = .menuBars(scenario: "normal")
  all["f28"] = .settings(scenario: "hidden", unsaved: "Personal")
  all["f29"] = .markedBars(scenario: "normal")
  for (id, edits, seconds) in editFrames { all[id] = .settings(scenario: "hidden", unsaved: nil, edits: edits, secondsLater: seconds) }
  return all
}()

let editFrames: [(id: String, edits: [AccountEditEvent], secondsLater: Int64)] = {
  let rename = AccountEditEvent.renameChosen(account: "Client", name: "Client")
  let delete = AccountEditEvent.deleteChosen(account: "Archive", name: "Archive")
  return [
    ("f30", [rename, .typed("Agency")], 0),
    ("f31", [rename, .typed("Agency"), .saveChosen], 3),
    ("f32", [rename, .typed("me@a.example"), .saveChosen, .finished(.rename(account: "Client", to: "me@a.example"), .emailRefused)], 0),
    ("f33", [delete], 0),
    ("f34", [delete, .confirmed], 4),
    ("f35", [delete, .confirmed, .finished(.delete(account: "Archive"), .notSaved)], 0),
  ]
}()

/// The frames that show the list as a window among another app's, each with whether its pin is on.
/// Both draw the fixture's ordinary day in the dark theme.
let windowFrames: [String: Bool] = ["f22": true, "f23": false]
let windowFramesScenario = "normal"

/// What the app decides for a list's window with its pin on or off, from the app's own rules.
func windowFacts(pinned: Bool, theme: Theme, columnLabels: Bool) throws -> WindowFacts {
  let events: [(String, ListWindowEvent)] = [
    // The design's list is wholly in view, the one sight in which a press closes it.
    ("a press on the menu bar item", .itemPressed(.whollyInView)), ("a press on the pin", .pinPressed),
    ("a drag of the list", .moved(topLeft: CGPoint(x: 300, y: 500), arrangement: "screens")),
  ]
  let open = ListWindowState(open: true, pinned: pinned, places: ["screens": .init(CGPoint(x: 40, y: 700))])
  let closed = reduce(open, .itemPressed(.whollyInView))
  let switched = reduce(open, .pinPressed)
  // A restart: what was kept is written, and read as a new launch reads it.
  let files = FakeFiles()
  try ListWindowStore.save(closed, files: files, path: "list-window.json")
  return WindowFacts(
    pinned: pinned, theme: theme, pin: .of(pinned: pinned, palette: .of(theme)),
    pinFrame: PinLook.frame(listWidth: ListMetrics.width), listWidth: ListMetrics.width,
    headingTall: ListMetrics.firstLine(columnLabels: columnLabels) - ListMetrics.topInset, lastLabelInset: ListMetrics.lastLabelInset,
    look: .of(pinned: pinned), overFullScreenApps: ListWindowLook.overFullScreenApps, closeControl: ListWindowLook.closeControl,
    closedBy: events.filter { !reduce(open, $0.1).open }.map(\.0), openedBy: events.filter { reduce(closed, $0.1).open }.map(\.0),
    openAfterPin: switched.open, samePlaceAfterPin: switched.places == open.places,
    closedAfterRestart: !ListWindowStore.load(files: files, path: "list-window.json").state.open)
}

extension ItemRead {
  /// Reads the menu bar item's picture as its button draws it on a menu bar of this tone.
  @MainActor
  static func read(_ image: NSImage, bar: DesignBar, listOpen: Bool) throws -> ItemRead {
    guard let appearance = bar.appearance else { throw DesignScoreAdapterError.unreadable("macOS has no \(bar) appearance to draw the menu bar item in") }
    let scale = Picture.scale
    let picture = try Picture.draw(image, in: appearance, scale: scale)
    guard picture.width >= 6 * scale, picture.height >= 6 * scale else {
      throw DesignScoreAdapterError.unreadable("the menu bar item's picture is \(picture.width) by \(picture.height) pixels, too small to hold its gauges")
    }
    /// A pixel's color without its alpha, as six hex digits.
    func hex(_ pixel: [UInt8]) -> String {
      pixel.prefix(3).map { String(format: "%02x", Int((Double($0) * 255 / Double(pixel[3])).rounded())) }.joined()
    }
    func points(_ pixels: Int) -> Double { Double(pixels) / Double(scale) }

    var read = ItemRead(bar: bar.rawValue, listOpen: listOpen, size: [Double(image.size.width), Double(image.size.height)])
    // Two points in and half way down, where no gauge is drawn.
    let clear = picture.rgba(2 * scale, picture.height / 2)
    if clear[3] > 0, let drawn = picture.box(columns: 0..<picture.width, rows: 0..<picture.height, alpha: { $0 > 0 }) {
      // The gauges start six points in, so a square of six points at the top left corner holds
      // nothing but the box. What a rounded corner leaves of it uncovered is its radius squared
      // times (1 - pi / 4).
      var uncovered = 0.0
      for y in 0..<(6 * scale) {
        for x in 0..<(6 * scale) { uncovered += 1 - min(Double(picture.rgba(x, y)[3]) / Double(clear[3]), 1) }
      }
      let radius = (uncovered / (1 - Double.pi / 4)).squareRoot() / Double(scale)
      read.box = Box(
        color: hex(clear), percent: Int((Double(clear[3]) / 255 * 100).rounded()),
        size: [points(drawn.right - drawn.left + 1), points(drawn.bottom - drawn.top + 1)], corner: (radius * 2).rounded() / 2)
    }
    // The filled part of a gauge is the only thing drawn at full strength. The corner of the box
    // around it is on a gauge's rounded end, so the tone is read from the first pixel that is.
    if let fill = picture.box(columns: 0..<picture.width, rows: 0..<picture.height, alpha: { $0 == 255 }),
       let across = (fill.left...fill.right).first(where: { picture.rgba($0, fill.top)[3] == 255 }) {
      read.gauges = hex(picture.rgba(across, fill.top))
    }
    return read
  }
}

/// The menu bar item as the app shows it once its driver is told the list is closed and then open:
/// the app's own painter draws on a stand in button, and the picture it left there is read as the
/// button draws it on each of these menu bars.
@MainActor
func itemReads(fractions: [Double], bars: [DesignBar]) throws -> [ItemRead] {
  var reads: [ItemRead] = []
  for bar in bars {
    for open in [false, true] {
      let button = FakeButton()
      let painter = MenuBarItemPainter(button: button)
      painter.show(fractions: fractions)
      let driver = ListWindowDriver(
        state: ListWindowState(open: open, pinned: true, places: [:]), list: FakeList(), item: painter,
        world: .init(screens: { Rig.laptop }, mouseIsDown: { false }, save: { _ in }, report: { _ in }))
      driver.sync()
      guard let image = button.image else { throw DesignScoreAdapterError.unreadable("the menu bar item's button was given no picture") }
      reads.append(try ItemRead.read(image, bar: bar, listOpen: open))
    }
  }
  return reads
}

enum DesignScoreAdapterError: Error, CustomStringConvertible {
  case unreadable(String)
  case unknownFrame(String)

  var description: String {
    switch self {
    case .unreadable(let why): "the design score capture could not be read: \(why)"
    case .unknownFrame(let id): "the capture holds the frame \(id), which the app's frame table does not know, so it is neither drawn nor recorded as not built"
    }
  }
}

/// The settled design file, and the two blocks of it this adapter reads.
struct SettledDesign {
  struct Decision: Decodable {
    let id: String
    let verify: String?
    let frames: [String]?

    var isChecked: Bool { (verify ?? "check") == "check" }
  }

  /// An approved difference from the design, as the design file records it. One with no words,
  /// date or source does not decode, so such a design does not load.
  struct Exception: Decodable {
    let id: String
    let frame: String?
    let region: [Int]?
    let words: String
    let date: String
    let source: String
  }

  let decisions: [Decision]
  let frameIDs: [String]
  /// Each frame's size as the design file states it, which is the size of the design's picture.
  let frameSizes: [String: CGSize]
  let exceptions: [Exception]

  /// The frames an exception skips whole, whose pictures the score never compares.
  var framesExceptedWhole: [String] { exceptions.filter { $0.region == nil }.compactMap(\.frame) }

  static let url = DesignFixture.url.deletingLastPathComponent().appendingPathComponent("3978-account-limits-widget.html")

  static func load() throws -> SettledDesign {
    let html = try String(contentsOf: url, encoding: .utf8)
    struct Map: Decodable { let decisions: [Decision] }
    struct Frames: Decodable {
      struct Frame: Decodable {
        let id: String
        let width: Double
        let height: Double
      }
      let frames: [Frame]
    }
    struct Exceptions: Decodable { let exceptions: [Exception] }
    let frames = try JSONDecoder().decode(Frames.self, from: block("design-frames", in: html)).frames
    return SettledDesign(
      decisions: try JSONDecoder().decode(Map.self, from: block("decision-map", in: html)).decisions,
      frameIDs: frames.map(\.id),
      frameSizes: Dictionary(frames.map { ($0.id, CGSize(width: $0.width, height: $0.height)) }, uniquingKeysWith: { first, _ in first }),
      exceptions: try JSONDecoder().decode(Exceptions.self, from: block("design-exceptions", in: html)).exceptions)
  }

  private static func block(_ id: String, in html: String) throws -> Data {
    guard let open = html.range(of: "<script type=\"application/json\" id=\"\(id)\">"),
          let close = html.range(of: "</script>", range: open.upperBound..<html.endIndex) else {
      throw DesignScoreAdapterError.unreadable("the design file has no \(id) block")
    }
    return Data(html[open.upperBound..<close.lowerBound].utf8)
  }
}

extension DesignFixture {
  /// The four notifications as the app's own rule sends them for the design's four cases.
  func sentNotices() -> [Notice] {
    func first(_ facts: [NoticeFacts]) -> [Notice] {
      var memory = NoticeMemory()
      var sent: [Notice] = []
      for fact in facts {
        let decided = decideNotices(fact, memory, zone: At.zone)
        memory = decided.memory
        sent += decided.send
      }
      return sent
    }
    let side = AccountFact(key: "key-Side", name: "Side", lookup: .signInRanOut)
    let work = AccountFact(key: "key-Work", name: "Work", lookup: .live)
    let client = AccountFact(key: "key-Client", name: "Client", lookup: .notLive)
    let failing = ReaderHealth.failing(since: At.ms("2026-11-30 13:20"), body: ListWords.didNotStart("node was not found"))
    // The notifications frame hides no account.
    return first([NoticeFacts(now: At.now, awakeMs: 0, accounts: [side], hidden: [])])
      + first([NoticeFacts(now: At.now, awakeMs: 0, accounts: [work], hidden: []), NoticeFacts(now: At.now, awakeMs: 0, accounts: [work, client], hidden: [])])
      + first((0...61).map { NoticeFacts(now: At.now, awakeMs: Int64($0) * 60_000, reader: failing, hidden: []) })
      + first([NoticeFacts(now: At.now, awakeMs: 0, lookups: .running, hidden: []), NoticeFacts(now: At.now, awakeMs: 0, lookups: .stopped(at: At.ms("2026-11-30 14:10")), hidden: [])])
  }

  /// What the app decided for a design frame.
  @MainActor
  func facts(for frame: String) throws -> FrameFacts {
    var facts = FrameFacts(frame: frame)
    // Every list the design draws has its pin on, but the one frame that shows it switched off.
    var shown: (scenario: String, theme: Theme, pinned: Bool)?
    if case .list(let scenario, let theme)? = designFrameBuilds[frame] { shown = (scenario, theme, true) }
    if let pinned = windowFrames[frame] { shown = (windowFramesScenario, .dark, pinned) }
    var window: String?
    var unsaved: String?
    var edits: [AccountEditEvent] = []
    var secondsLater: Int64 = 0
    if let shown {
      let model = try listModel(shown.scenario)
      facts.model = model
      facts.window = try windowFacts(pinned: shown.pinned, theme: shown.theme, columnLabels: !model.columns.isEmpty)
      facts.settingsButton = SettingsButtonLook.frame(list: CGSize(width: ListMetrics.width, height: 300))
      // Every frame that draws the list draws it under a dark menu bar.
      facts.item = try itemReads(fractions: model.menuBar, bars: [.dark])
      // The two frames about a hidden account show the window under the list.
      if scenarios[shown.scenario]?.hidden != nil { window = shown.scenario }
    }
    if case .settings(let scenario, let pressed, let done, let seconds)? = designFrameBuilds[frame] { (window, unsaved, edits, secondsLater) = (scenario, pressed, done, seconds) }
    if case .menuBars(let scenario)? = designFrameBuilds[frame] {
      let fractions = try listModel(scenario).menuBar
      facts.menuBar = fractions
      facts.item = try itemReads(fractions: fractions, bars: [.light, .dark])
    }
    if case .markedBars(let scenario)? = designFrameBuilds[frame] { facts.menuBar = try listModel(scenario).menuBar }
    if let window { facts.settings = try settingsModel(window, unsaved: unsaved, edits: edits, secondsLater: secondsLater) }
    if let scenario = scenarios[shown?.scenario ?? window ?? ""] {
      // Which accounts the scenario shows is worked out here from the fixture's own words, apart
      // from the app's rule, so a check that compares the two is not the rule against itself.
      let hidden = scenario.hidden ?? []
      facts.allAccounts = scenario.accounts?.map(\.name) ?? []
      facts.hidden = hidden
      facts.accounts = (scenario.accounts ?? []).filter { $0.inUse || !hidden.contains($0.name) }.map(\.name)
    }
    if frame == "f16" {
      var state = reduce(AppState(), .boardRead(.board(boardFile([row("Work", inUse: true, cells: [cell("five", 82)])]))))
      state = reduce(state, finished(.couldNotStart("node was not found"), at: At.ms("2026-11-30 13:20")))
      facts.appBox = AccountLimitsCore.listModel(state, now: At.now, zone: At.zone, hidden: []).box
    }
    if frame == "f20" {
      facts.notices = sentNotices()
      facts.settledNotices = scenarios["notices"]?.notices ?? []
    }
    return facts
  }
}

/// The checks of every decision the map says shows on `frame`, for the surfaces built today.
func checks(on facts: FrameFacts, of design: SettledDesign) -> [DesignScoreCheck] {
  design.decisions.filter { $0.isChecked && ($0.frames ?? []).contains(facts.frame) }.compactMap { decision in
    guard let check = decisionChecks.first(where: { $0.id == decision.id }), let found = check.run(facts) else { return nil }
    return DesignScoreCheck(decision.id, ok: found.ok, detail: found.detail)
  }
}

@MainActor
enum DesignScoreAdapter {
  static func fill(folder: URL, fixture: DesignFixture, design: SettledDesign) throws {
    let captureURL = folder.appendingPathComponent("capture.json")
    let original: Data
    do { original = try Data(contentsOf: captureURL) } catch {
      throw DesignScoreAdapterError.unreadable("\(captureURL.path) is not there; run capture-web.mjs --design-only first")
    }
    guard var capture = try JSONSerialization.jsonObject(with: original) as? [String: Any],
          let frames = capture["frames"] as? [[String: Any]] else {
      throw DesignScoreAdapterError.unreadable("\(captureURL.path) holds no frames")
    }

    var ids: [String] = []
    var models: [String: AnyView] = [:]
    var found: [String: [DesignScoreCheck]] = [:]
    for frame in frames {
      guard let id = frame["id"] as? String else { throw DesignScoreAdapterError.unreadable("a frame has no id") }
      guard let build = designFrameBuilds[id] else { throw DesignScoreAdapterError.unknownFrame(id) }
      let facts = try fixture.facts(for: id)
      if let picture = picture(of: build, facts: facts) { models[id] = picture }
      found[id] = checks(on: facts, of: design)
      ids.append(id)
    }

    // The helper draws every frame of the capture it is handed, so it is handed the built frames
    // alone, and the frames that are not built are put back around what it wrote.
    capture["frames"] = frames.filter { models[$0["id"] as? String ?? ""] != nil }
    try JSONSerialization.data(withJSONObject: capture).write(to: captureURL, options: .atomic)
    do {
      try DesignScoreCapture.capture(
        folder: folder,
        build: "FullListView",
        commit: ProcessInfo.processInfo.environment["DESIGN_SCORE_COMMIT"] ?? capture["commit"] as? String,
        dirty: ProcessInfo.processInfo.environment["DESIGN_SCORE_DIRTY"].map { $0 == "1" } ?? capture["dirty"] as? Bool,
        view: { models[$0] ?? AnyView(EmptyView()) },
        checks: { found[$0] ?? [] })
      try putBack(ids: ids, frames: frames, found: found, at: captureURL)
    } catch {
      // Whatever stopped it, the capture is left whole rather than holding the built frames alone.
      try original.write(to: captureURL, options: .atomic)
      throw error
    }
  }

  /// The app's picture of a frame as the score draws it at the design picture's size, or nil for a
  /// frame with no picture of the build.
  static func picture(of build: FrameBuild?, facts: FrameFacts) -> AnyView? {
    let drawn: AnyView
    switch build {
    case .list(_, let theme)?:
      guard let model = facts.model else { return nil }
      // A list frame the fixture gives a Settings window to holds it too, in the list's theme.
      drawn = AnyView(DesignFrameView(fractions: model.menuBar, list: FullListView(model: model, theme: theme), settings: facts.settings, theme: theme))
    case .settings?:
      guard let settings = facts.settings else { return nil }
      drawn = AnyView(DesignSettingsFrameView(model: settings))
    case .menuBars?:
      guard let fractions = facts.menuBar else { return nil }
      drawn = AnyView(DesignBarsFrameView(fractions: fractions))
    case .markedBars?:
      guard let fractions = facts.menuBar else { return nil }
      drawn = AnyView(DesignMarkedBarsFrameView(fractions: fractions))
    case .notBuilt?, .pictureExcepted?, nil:
      return nil
    }
    // The design draws its frame from the top of the page, so the app's is put there too.
    // Whatever the design's picture holds below the frame is left undrawn here, unless the frame
    // ends in the Settings window, which takes all the picture's height to stand on its foot.
    return AnyView(drawn.frame(maxHeight: .infinity, alignment: .top))
  }

  /// Writes the capture with every frame in its place: the helper's for a built frame, a record that
  /// it is not built for one that is not, and neither for one whose picture an exception skips.
  private static func putBack(ids: [String], frames: [[String: Any]], found: [String: [DesignScoreCheck]], at captureURL: URL) throws {
    guard var written = try JSONSerialization.jsonObject(with: Data(contentsOf: captureURL)) as? [String: Any],
          let drawn = written["frames"] as? [[String: Any]] else {
      throw DesignScoreAdapterError.unreadable("the helper left no capture at \(captureURL.path)")
    }
    written["frames"] = try zip(ids, frames).map { id, frame -> [String: Any] in
      var row = frame
      row.removeValue(forKey: "builtImage")
      row.removeValue(forKey: "designChecks")
      row["checks"] = (found[id] ?? []).map { ["id": $0.id, "ok": $0.ok, "detail": $0.detail] }
      switch designFrameBuilds[id] {
      case .notBuilt(let what, let issue)?:
        row["builtError"] = "not built yet: \(what) (claude-config#\(issue))"
        return row
      case .pictureExcepted?:
        // Saying this frame is not built would be dropped unread: the score skips an excepted
        // frame's picture before it reads why a build could not be drawn.
        return row
      case .list?, .settings?, .menuBars?, .markedBars?, nil:
        guard let helpers = drawn.first(where: { $0["id"] as? String == id }) else {
          throw DesignScoreAdapterError.unreadable("the helper wrote no frame \(id)")
        }
        return helpers
      }
    }
    try JSONSerialization.data(withJSONObject: written, options: [.prettyPrinted, .sortedKeys]).write(to: captureURL, options: .atomic)
  }
}
