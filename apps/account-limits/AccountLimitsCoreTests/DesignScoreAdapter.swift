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
  /// The Settings window alone, in dark and in light, from this fixture scenario.
  case settings(scenario: String)
  case notBuilt(what: String, issue: Int)
  /// No picture of the build is drawn, because an exception in the design file skips this whole
  /// frame's picture. Its decisions are still checked.
  case pictureExcepted

  var isBuilt: Bool {
    switch self {
    case .list, .settings: true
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
  all["f19"] = .settings(scenario: "hidden")
  all["f24"] = .notBuilt(what: "the Stop live buttons in the Settings window", issue: buttonsIssue)
  // macOS draws a notification's banner, so the app has no picture of this frame to give.
  all["f20"] = .pictureExcepted
  // These two show the list beside another app's window, which the app cannot draw.
  for id in windowFrames.keys { all[id] = .pictureExcepted }
  return all
}()

/// The frames that show the list as a window among another app's, each with whether its pin is on.
/// Both draw the fixture's ordinary day in the dark theme.
let windowFrames: [String: Bool] = ["f22": true, "f23": false]
let windowFramesScenario = "normal"

/// What the app decides for a list's window with its pin on or off, from the app's own rules.
func windowFacts(pinned: Bool, theme: Theme, columnLabels: Bool) throws -> WindowFacts {
  let events: [(String, ListWindowEvent)] = [
    ("a press on the menu bar item", .itemPressed), ("a press on the pin", .pinPressed),
    ("a drag of the list", .moved(topLeft: CGPoint(x: 300, y: 500), arrangement: "screens")),
  ]
  let open = ListWindowState(open: true, pinned: pinned, places: ["screens": .init(CGPoint(x: 40, y: 700))])
  let closed = reduce(open, .itemPressed)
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
    closedAfterRestart: !ListWindowStore.load(files: files, path: "list-window.json").state.open,
    itemPressedWhileOpen: menuBarItemLooksPressed(listOpen: true), itemPressedWhileClosed: menuBarItemLooksPressed(listOpen: false))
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
    return first([NoticeFacts(now: At.now, awakeMs: 0, accounts: [side])])
      + first([NoticeFacts(now: At.now, awakeMs: 0, accounts: [work]), NoticeFacts(now: At.now, awakeMs: 0, accounts: [work, client])])
      + first((0...61).map { NoticeFacts(now: At.now, awakeMs: Int64($0) * 60_000, reader: failing) })
      + first([NoticeFacts(now: At.now, awakeMs: 0, lookups: .running), NoticeFacts(now: At.now, awakeMs: 0, lookups: .stopped(at: At.ms("2026-11-30 14:10")))])
  }

  /// What the app decided for a design frame.
  func facts(for frame: String) throws -> FrameFacts {
    var facts = FrameFacts(frame: frame)
    // Every list the design draws has its pin on, but the one frame that shows it switched off.
    var shown: (scenario: String, theme: Theme, pinned: Bool)?
    if case .list(let scenario, let theme)? = designFrameBuilds[frame] { shown = (scenario, theme, true) }
    if let pinned = windowFrames[frame] { shown = (windowFramesScenario, .dark, pinned) }
    var window: String?
    if let shown {
      let model = try listModel(shown.scenario)
      facts.model = model
      facts.window = try windowFacts(pinned: shown.pinned, theme: shown.theme, columnLabels: !model.columns.isEmpty)
      facts.settingsButton = SettingsButtonLook.frame(list: CGSize(width: ListMetrics.width, height: 300))
      // The two frames about a hidden account show the window under the list.
      if scenarios[shown.scenario]?.hidden != nil { window = shown.scenario }
    }
    if case .settings(let scenario)? = designFrameBuilds[frame] { window = scenario }
    if let window { facts.settings = try settingsModel(window) }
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
      facts.appBox = AccountLimitsCore.listModel(state, now: At.now, zone: At.zone).box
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
      case .list?, .settings?, nil:
        guard let helpers = drawn.first(where: { $0["id"] as? String == id }) else {
          throw DesignScoreAdapterError.unreadable("the helper wrote no frame \(id)")
        }
        return helpers
      }
    }
    try JSONSerialization.data(withJSONObject: written, options: [.prettyPrinted, .sortedKeys]).write(to: captureURL, options: .atomic)
  }
}
