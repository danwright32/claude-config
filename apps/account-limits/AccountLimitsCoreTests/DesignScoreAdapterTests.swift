import AppKit
import Foundation
import Testing
@testable import AccountLimitsCore

/// A list model with some of its parts replaced.
private func changed(_ model: ListModel, heading: String? = nil, box: ProblemBox?? = nil, body: ListBody? = nil, footNote: String?? = nil) -> ListModel {
  ListModel(
    heading: heading ?? model.heading, columns: model.columns, box: box ?? model.box, body: body ?? model.body,
    footNote: footNote ?? model.footNote, settingsButton: model.settingsButton, menuBar: model.menuBar)
}

private func rows(of model: ListModel) -> [RowModel] {
  if case .rows(let rows) = model.body { rows } else { [] }
}

private func changed(_ row: RowModel, words: RowWords? = nil, gauges: [Gauge]? = nil, reset: RowReset?? = nil) -> RowModel {
  RowModel(id: row.id, name: row.name, inUse: row.inUse, stale: row.stale, words: words ?? row.words, gauges: gauges ?? row.gauges, reset: reset ?? row.reset)
}

private func changingRows(_ model: ListModel, _ change: (RowModel) -> RowModel) -> ListModel {
  changed(model, body: .rows(rows(of: model).map(change)))
}

/// A frame's facts changed so that the decision no longer holds, and the words the check then says.
struct Broken: CustomTestStringConvertible, Sendable {
  let decision: String
  let frame: String
  let how: String
  let says: String
  let change: @Sendable (inout FrameFacts) -> Void

  var testDescription: String { "\(decision) on \(frame): \(how)" }

  static func list(_ decision: String, _ frame: String, _ how: String, says: String, _ change: @escaping @Sendable (ListModel) -> ListModel) -> Broken {
    Broken(decision: decision, frame: frame, how: how, says: says) { facts in facts.model = facts.model.map(change) }
  }

  static let all: [Broken] = [
    .list("D3", "f5", "a row's words are not the settled ones", says: "and the design says") { model in
      changingRows(model) { $0.words == .useBy("8:40 PM") ? changed($0, words: .useBy("9:00 PM")) : $0 }
    },
    .list("D5", "f5", "an account is left off the list", says: "and the design says") { model in
      changed(model, body: .rows(Array(rows(of: model).dropLast())))
    },
    .list("D5", "f7", "a reset time is written outside a row's words", says: "a time is written outside a row's words and its bars") { model in
      changed(model, heading: "Claude limits, resets 4:10 PM")
    },
    .list("D5", "f5", "a second full row carries a reset time", says: "2 rows carry a reset time, and the design allows one: Work, Client") { model in
      changingRows(model) { $0.name == "Work" ? changed($0, reset: .some(RowReset(column: 0, text: "5:55 PM"))) : $0 }
    },
    .list("D5", "f5", "the reset time is under a bar that is not full", says: "a reset time is not under a full bar: Client") { model in
      changingRows(model) { $0.reset == nil ? $0 : changed($0, reset: .some(RowReset(column: 1, text: "4:10 PM"))) }
    },
    .list("D23", "f5", "the account back later carries the time", says: "and the design says [[\"Client\", \"5 hr\", \"4:10 PM\"]]") { model in
      changingRows(model) { row in
        row.name == "Work" ? changed(row, reset: .some(RowReset(column: 0, text: "5:55 PM"))) : changed(row, reset: .some(nil))
      }
    },
    .list("D23", "f5", "no row carries the time", says: "the reset times the list draws is []") { model in
      changingRows(model) { changed($0, reset: .some(nil)) }
    },
    .list("D23", "f12", "the time is under another limit's bar", says: "the reset times the list draws is [[\"Work\", \"Week\", \"5:55 PM\"]]") { model in
      changingRows(model) { $0.reset == nil ? $0 : changed($0, reset: .some(RowReset(column: 1, text: "5:55 PM"))) }
    },
    .list("D23", "f21", "a reset on another day reads as its exact time", says: "the reset times the list draws is [[\"Work\", \"Week\", \"10:40 AM\"]]") { model in
      changingRows(model) { $0.reset == nil ? $0 : changed($0, reset: .some(RowReset(column: 1, text: "10:40 AM"))) }
    },
    .list("D23", "f5", "a row says back at after its name", says: "rows reading back at: Client") { model in
      changingRows(model) { $0.name == "Client" ? changed($0, words: .asOf("noon, back at 4:10 PM")) : $0 }
    },
    .list("D24", "f5", "two rows carry the time and are tall", says: "how many rows carry the reset time is 2") { model in
      changingRows(model) { $0.name == "Work" ? changed($0, reset: .some(RowReset(column: 0, text: "5:55 PM"))) : $0 }
    },
    .list("D24", "f21", "no row carries the time, so none is tall", says: "how many rows carry the reset time is 0") { model in
      changingRows(model) { changed($0, reset: .some(nil)) }
    },
    .list("D9", "f8", "the list shows two placeholder rows", says: "the list's placeholder rows is 2") { model in
      changed(model, body: .skeleton(rows: 2, foot: "reading your accounts, 8 s"))
    },
    .list("D9", "f8", "the foot does not count the seconds", says: "the list's foot reads \"reading your accounts\"") { model in
      changed(model, body: .skeleton(rows: 3, foot: "reading your accounts"))
    },
    .list("D10", "f9", "the list's title is other words", says: "the list's title is Nothing here") { model in
      changed(model, body: .empty(title: "Nothing here", text: ListWords.noAccountsText))
    },
    .list("D11", "f10", "the row being read loses its figures", says: "does not keep its figures") { model in
      changingRows(model) { $0.words == .reading ? changed($0, gauges: [.noFigure, .noFigure, .noFigure]) : $0 }
    },
    .list("D11", "f11", "the failed read says only as of", says: "0 rows read") { model in
      changingRows(model) { $0.words == .notReadAsOf("9:14 AM") ? changed($0, words: .asOf("9:14 AM")) : $0 }
    },
    .list("D12", "f12", "a limit the plan lacks is drawn as a dashed box", says: "no row has an empty cell") { model in
      changingRows(model) { row in changed(row, gauges: row.gauges.map { $0 == .noSuchLimit ? .noFigure : $0 }) }
    },
    .list("D12", "f12", "an account never read shows a figure", says: "no account that says not read yet is all dashed") { model in
      changingRows(model) { $0.words == .notReadYet ? changed($0, gauges: [gauge(used: 5), .noFigure, .noFigure]) : $0 }
    },
    .list("D13", "f13", "the row does not say sign in again", says: "0 rows read \"sign in again\"") { model in
      changingRows(model) { $0.words == .signInAgain ? changed($0, words: .current) : $0 }
    },
    .list("D15", "f15", "the box says something else", says: "and the design says Lookups stopped at 2:10 PM.") { model in
      changed(model, box: .some(ProblemBox(title: "Lookups stopped.", body: model.box?.body ?? "")))
    },
    .list("D15", "f16", "there is no box", says: "the box's title is no box") { model in
      changed(model, box: .some(nil))
    },
    .list("D15", "f16", "a row loses its figures", says: "rows without their figures: Side") { model in
      changingRows(model) { $0.name == "Side" ? changed($0, gauges: [.noFigure, .noFigure, .noFigure]) : $0 }
    },
    .list("D16", "f17", "the foot line is missing", says: "the list's foot is nothing") { model in
      changed(model, footNote: .some(nil))
    },
    .list("D18", "f7", "the list shows eleven of the twelve", says: "the rows the list shows is 11") { model in
      changed(model, body: .rows(Array(rows(of: model).dropLast())))
    },
    Broken(decision: "D22", frame: "f20", how: "a notification's title is other words", says: "and the design says") { facts in
      facts.notices[3] = Notice(problem: .lookupsStopped, title: "Lookups stopped", body: facts.notices[3].body)
    },
    Broken(decision: "D22", frame: "f20", how: "a fifth notification is sent", says: "and the design says") { facts in
      facts.notices.append(Notice(problem: .reader, title: "One more", body: "One more."))
    },
    Broken(decision: "D25", frame: "f22", how: "a press on another app's window closes the list", says: "what closes the open list is [\"a press on the menu bar item\", \"a press on another app\\'s window\"], and the design says") { facts in
      facts.window?.closedBy.append("a press on another app's window")
    },
    .list("D25", "f23", "an account is left off the list that stays open", says: "and the design says") { model in
      changed(model, body: .rows(Array(rows(of: model).dropLast())))
    },
    Broken(decision: "D26", frame: "f23", how: "the pin switched off is drawn as the pin switched on", says: "the pin switched off is a filled box with a solid pin of 409cff, and the design says an unfilled box with an outlined pin of b4b4ba") { facts in
      facts.window?.pin = .of(pinned: true, palette: .of(.dark))
    },
    Broken(decision: "D26", frame: "f6", how: "the light theme's pin is in the dark theme's blue", says: "and the design says a filled box with a solid pin of 0a62c9") { facts in
      facts.window?.pin = .of(pinned: true, palette: .of(.dark))
    },
    Broken(decision: "D27", frame: "f5", how: "the Fable label runs under the pin", says: "how far before its gauges the Fable label ends is 0.0, and the design says 30.0") { facts in
      facts.window?.lastLabelInset = 0
    },
    Broken(decision: "D27", frame: "f9", how: "the no accounts list's heading line is as tall as the others'", says: "the heading line's height is 27.0, and the design says 26.0") { facts in
      facts.window?.headingTall = 27
    },
    Broken(decision: "D28", frame: "f22", how: "the pin is on and the app asks for an ordinary window", says: "whether the app asks for the list above other apps' windows is false, and the design says true") { facts in
      facts.window?.look = .of(pinned: false)
    },
    Broken(decision: "D29", frame: "f23", how: "the pin is off and the app still asks for the list above other apps", says: "whether the app asks for the list above other apps' windows is true, and the design says false") { facts in
      facts.window?.look = .of(pinned: true)
    },
    Broken(decision: "D29", frame: "f23", how: "switching the pin closes the list", says: "whether the list is open once its pin is switched is false, and the design says true") { facts in
      facts.window?.openAfterPin = false
    },
    Broken(decision: "D34", frame: "f22", how: "a closed list comes back open after a restart", says: "whether a closed list is closed after a restart is false, and the design says true") { facts in
      facts.window?.closedAfterRestart = false
    },
    Broken(decision: "D34", frame: "f23", how: "the list has a close control", says: "whether the list has a close control is true, and the design says false") { facts in
      facts.window?.closeControl = true
    },
    Broken(decision: "D35", frame: "f5", how: "the item's picture has no box while the list is open", says: "the color of the item's box on a dark menu bar with the list open is none, and the design says ffffff") { facts in
      facts.item = facts.item.map { var read = $0; read.box = nil; return read }
    },
    Broken(decision: "D35", frame: "f23", how: "the item still wears its box once the list is closed", says: "the item's box on a dark menu bar with the list closed is ffffff at 28 percent, and the design says none") { facts in
      facts.item = facts.item.map { var read = $0; read.box = ItemRead.Box(color: "ffffff", percent: 28, size: [34, 20], corner: 5); return read }
    },
    Broken(decision: "D35", frame: "f27", how: "the box on a light menu bar is drawn in the gauges' dark tone", says: "the color of the item's box on a light menu bar with the list open is 1c1c1e, and the design says ffffff") { facts in
      facts.item = facts.item.map { var read = $0; if read.bar == "light" { read.box?.color = "1c1c1e" }; return read }
    },
    Broken(decision: "D35", frame: "f27", how: "the box is fainter on a light menu bar", says: "the strength of the item's box on a light menu bar with the list open, in percent is 12, and the design says 28") { facts in
      facts.item = facts.item.map { var read = $0; if read.bar == "light" { read.box?.percent = 12 }; return read }
    },
    Broken(decision: "D35", frame: "f27", how: "the item is narrower at rest than in its box", says: "the item's picture on a light menu bar with the list closed, in points is [22.0, 13.0], and the design says [34.0, 20.0]") { facts in
      facts.item = facts.item.map { var read = $0; if !read.listOpen { read.size = [22, 13] }; return read }
    },
    Broken(decision: "D35", frame: "f27", how: "the gauges on a light menu bar are drawn light", says: "the tone of the item's gauges on a light menu bar with the list open is light, and the design says dark") { facts in
      facts.item = facts.item.map { var read = $0; if read.bar == "light" { read.gauges = "f2f2f2" }; return read }
    },
    Broken(decision: "D35", frame: "f27", how: "the box's corners are square", says: "the corners of the item's box on a dark menu bar with the list open, in points is 0.0, and the design says 5.0") { facts in
      facts.item = facts.item.map { var read = $0; read.box?.corner = 0; return read }
    },
    .list("D37", "f5", "the list's foot has no Settings button", says: "whether the list's foot carries the button is false, and the design says true") { model in
      ListModel(heading: model.heading, columns: model.columns, box: model.box, body: model.body, footNote: model.footNote, settingsButton: false, menuBar: model.menuBar)
    },
    Broken(decision: "D37", frame: "f5", how: "the button ends short of the Fable gauge's right edge", says: "how far the button's right edge is from the Fable gauge's is 6.0, and the design says 0.0") { facts in
      facts.settingsButton = facts.settingsButton?.offsetBy(dx: -6, dy: 0)
    },
    Broken(decision: "D38", frame: "f19", how: "the window leaves the hidden account out", says: "the accounts the window lists is [\"Work\", \"Side\", \"user4@example.com\", \"Studio\", \"Client\", \"Archive\"], and the design says") { facts in
      facts.settings = facts.settings.map { SettingsModel(rows: $0.rows.filter(\.on)) }
    },
    Broken(decision: "D38", frame: "f25", how: "the hidden account's switch is on", says: "the accounts whose switch is off is [], and the design says [\"Personal\"]") { facts in
      facts.settings = facts.settings.map { SettingsModel(rows: $0.rows.map { SettingsRow(id: $0.id, name: $0.name, on: true) }) }
    },
    Broken(decision: "D39", frame: "f25", how: "the hidden account still has a row", says: "and the design says [\"Work\", \"Side\", \"user4@example.com\", \"Studio\", \"Client\", \"Archive\"]") { facts in
      facts.model = facts.model.map { model in
        changed(model, body: .rows(rows(of: model) + [RowModel(id: "x", name: "Personal", inUse: false, stale: false, words: .nothing, gauges: [])]))
      }
    },
    Broken(decision: "D39", frame: "f25", how: "the list says an account is hidden", says: "the list says an account is hidden: 1 hidden") { facts in
      facts.model = facts.model.map { changed($0, footNote: "1 hidden") }
    },
    Broken(decision: "D40", frame: "f26", how: "the hidden account in use has no row", says: "whether Personal's row is on the list marked current is false, and the design says true") { facts in
      facts.model = facts.model.map { model in changed(model, body: .rows(rows(of: model).filter { $0.name != "Personal" })) }
    },
    Broken(decision: "D40", frame: "f26", how: "the hidden account's switch comes on while it is in use", says: "whether Personal's switch is on is true, and the design says false") { facts in
      facts.settings = facts.settings.map { SettingsModel(rows: $0.rows.map { SettingsRow(id: $0.id, name: $0.name, on: true) }) }
    },
  ]
}

struct DisplayScaleIsNotMeasured: SuiteTrait, TestTrait, TestScoping {
  let isRecursive = true

  func provideScope(for test: Test, testCase: Test.Case?, performing function: @Sendable () async throws -> Void) async throws {
    guard let said = ProcessInfo.processInfo.environment["DESIGN_SCORE_DISPLAY"] else { return try await function() }
    try await withKnownIssue("the display gives a picture of no whole multiple", isIntermittent: true) {
      try await function()
    } matching: { issue in
      guard case .displayScale(let why)? = issue.error as? DesignScoreCaptureError else { return false }
      return (try? Data((why + "\n").utf8).write(to: URL(fileURLWithPath: said), options: .atomic)) != nil
    }
  }
}

@MainActor
@Suite(DisplayScaleIsNotMeasured()) struct DesignScoreAdapterTests {
  let fixture: DesignFixture
  let design: SettledDesign

  init() throws {
    fixture = try DesignFixture.load()
    design = try SettledDesign.load()
    let sizes = ["whole": (200, 120), "broken": (182, 110)]
    if let (wide, high) = ProcessInfo.processInfo.environment["DESIGN_SCORE_PROOF_PLAIN_WINDOW"].flatMap({ sizes[$0] }) {
      let plain = try #require(CGContext(
        data: nil, width: wide, height: high, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?.makeImage())
      DesignScoreCapture.plainHandedBack = { _ in plain }
      DesignScoreCapture.handedBack = { $0.cropping(to: CGRect(x: 0, y: 0, width: $0.width - 1, height: $0.height - 1))! }
    }
  }

  /// A capture folder as the design side's drawing leaves it, with a blank picture for each frame.
  func designOnlyCapture(_ ids: [String]) throws -> URL {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("design-score-adapter-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let rep = try #require(NSBitmapImageRep(
      bitmapDataPlanes: nil, pixelsWide: 860, pixelsHigh: 900, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
      colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
    memset(try #require(rep.bitmapData), 255, rep.bytesPerRow * rep.pixelsHigh)
    let blank = try #require(rep.representation(using: .png, properties: [:]))
    for id in ids { try blank.write(to: folder.appendingPathComponent("\(id)-design.png")) }
    let frames: [[String: Any]] = ids.map { ["id": $0, "designImage": "\($0)-design.png", "builtImage": "\($0)-built.png", "designChecks": [Any]()] }
    let capture: [String: Any] = [
      "format": "design-capture", "version": 1, "platform": "web", "designFile": SettledDesign.url.path, "build": NSNull(),
      "commit": "0000000", "dirty": false, "frames": frames,
    ]
    try JSONSerialization.data(withJSONObject: capture).write(to: folder.appendingPathComponent("capture.json"))
    return folder
  }

  func capture(in folder: URL) throws -> [String: Any] {
    try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: folder.appendingPathComponent("capture.json"))) as? [String: Any])
  }

  @Test(.enabled(if: ProcessInfo.processInfo.environment["DESIGN_SCORE_CAPTURE"] != nil, "no capture folder is named, so there is no design side to fill in"))
  func theCaptureFolderTheRunnerNamesIsFilledIn() throws {
    let named = try #require(ProcessInfo.processInfo.environment["DESIGN_SCORE_CAPTURE"])
    try DesignScoreAdapter.fill(folder: URL(fileURLWithPath: named, isDirectory: true), fixture: fixture, design: design)
  }

  @Test func aFrameThatIsNotBuiltGetsNoPictureAndIsRecordedWithTheIssueThatBuildsIt() throws {
    let folder = try designOnlyCapture(design.frameIDs)
    defer { try? FileManager.default.removeItem(at: folder) }
    try DesignScoreAdapter.fill(folder: folder, fixture: fixture, design: design)

    let written = try capture(in: folder)
    let frames = try #require(written["frames"] as? [[String: Any]])
    #expect(frames.map { $0["id"] as? String } == design.frameIDs)
    var notBuilt: [String] = []
    for frame in frames {
      let id = try #require(frame["id"] as? String)
      guard case .notBuilt(_, let issue)? = designFrameBuilds[id] else { continue }
      notBuilt.append(id)
      let said = frame["builtError"] as? String ?? ""
      #expect(said.hasPrefix("not built yet: "), "\(id) says \"\(said)\"")
      #expect(said.hasSuffix("(claude-config#\(issue))"), "\(id) says \"\(said)\"")
      #expect(!frame.keys.contains("builtImage"), "\(id) names a picture of the build")
      #expect(!FileManager.default.fileExists(atPath: folder.appendingPathComponent("\(id)-built.png").path), "\(id) has a picture of the build")
    }
    #expect(notBuilt == ["f1", "f2", "f3", "f4", "f14", "f18", "f24"])
  }

  @Test func aFrameAnExceptionSkipsWholeGetsNoPictureIsNotCalledNotBuiltAndKeepsItsChecks() throws {
    let folder = try designOnlyCapture(design.frameIDs)
    defer { try? FileManager.default.removeItem(at: folder) }
    try DesignScoreAdapter.fill(folder: folder, fixture: fixture, design: design)

    let frames = try #require(try capture(in: folder)["frames"] as? [[String: Any]])
    var skipped: [String] = []
    for frame in frames {
      let id = try #require(frame["id"] as? String)
      guard designFrameBuilds[id] == .pictureExcepted else { continue }
      skipped.append(id)
      #expect(!frame.keys.contains("builtError"), "\(id) is recorded as not built: \(frame["builtError"] as? String ?? "")")
      #expect(!frame.keys.contains("builtImage"), "\(id) names a picture of the build")
      #expect(!FileManager.default.fileExists(atPath: folder.appendingPathComponent("\(id)-built.png").path), "\(id) has a picture of the build")
    }
    #expect(skipped == ["f20", "f22", "f23"])
    // The two frames beside another app's window keep the checks of the list and the menu bar item.
    for (id, kept) in [("f22", ["D25", "D26", "D28", "D34", "D35"]), ("f23", ["D25", "D26", "D29", "D34", "D35"])] {
      let frame = try #require(frames.first { $0["id"] as? String == id })
      let checks = try #require(frame["checks"] as? [[String: Any]])
      #expect(checks.compactMap { $0["id"] as? String } == kept, "\(id)")
      #expect(checks.allSatisfy { $0["ok"] as? Bool == true }, "\(id): \(checks)")
    }
    let notifications = try #require(frames.first { $0["id"] as? String == "f20" })
    let checks = try #require(notifications["checks"] as? [[String: Any]])
    #expect(checks.map { $0["id"] as? String } == ["D22"])
    #expect(checks.first?["ok"] as? Bool == true)
  }

  @Test func theFramesGivenNoPictureAreTheFramesTheDesignExceptsWhole() {
    let skipped = designFrameBuilds.filter { $0.value == .pictureExcepted }.map(\.key).sorted()
    #expect(skipped == design.framesExceptedWhole.sorted())
    #expect(design.framesExceptedWhole == ["f20", "f22", "f23"])
    for exception in design.exceptions {
      #expect(!exception.words.isEmpty && !exception.date.isEmpty && !exception.source.isEmpty, "\(exception.id)")
    }
  }

  @Test func everyBuiltFrameIsDrawnThroughTheSharedHelperAtItsDesignPicturesSizeFromTheTop() throws {
    let folder = try designOnlyCapture(design.frameIDs)
    defer { try? FileManager.default.removeItem(at: folder) }
    try DesignScoreAdapter.fill(folder: folder, fixture: fixture, design: design)

    let written = try capture(in: folder)
    #expect(written["platform"] as? String == "swiftui")
    // The commit the design side recorded is kept, unless the run names one of its own.
    #expect(written["commit"] as? String == ProcessInfo.processInfo.environment["DESIGN_SCORE_COMMIT"] ?? "0000000")
    let frames = try #require(written["frames"] as? [[String: Any]])
    var built: [String] = []
    for frame in frames {
      let id = try #require(frame["id"] as? String)
      guard designFrameBuilds[id]?.isBuilt == true else { continue }
      built.append(id)
      #expect(!frame.keys.contains("builtError"), "\(id) is recorded as not drawn")
      #expect(frame["builtImage"] as? String == "\(id)-built.png")
      let picture = try #require(NSBitmapImageRep(data: Data(contentsOf: folder.appendingPathComponent("\(id)-built.png"))))
      #expect(picture.pixelsWide == 860, "\(id)")
      #expect(picture.pixelsHigh == 900, "\(id)")
      #expect(picture.colorAt(x: 430, y: 0)?.alphaComponent == 1, "\(id) is not drawn from the top")
      // The two frames that end in the Settings window stand it on the picture's foot.
      if ["f25", "f26"].contains(id) {
        #expect(picture.colorAt(x: 430, y: 899)?.alphaComponent == 1, "\(id) does not reach the picture's foot")
      } else {
        #expect(picture.colorAt(x: 430, y: 899)?.alphaComponent == 0, "\(id) draws something under the frame")
      }
    }
    // Every list frame, the Settings window's eight frames, the frame of the menu bar alone and the
    // frame of the marked item, in the design's order.
    #expect(built == design.frameIDs.filter { id in ["f19", "f27", "f28", "f29"].contains(id) || editFrames.contains { $0.id == id } || listFrames.contains { $0.id == id } })
    #expect(built.count == listFrames.count + editFrames.count + 4)
  }

  // The frame of the Settings window just after a press that could not be saved, as the score draws
  // the app's side of it, one pixel a point: it holds the red sentence once in each of its two
  // windows, and the design's own frame is taller than the plain window's frame by exactly what
  // the words take in the app, twice.
  @Test func theAppsPictureOfTheFrameAfterAPressThatCouldNotBeSavedHoldsTheWordsInBothItsWindows() throws {
    let plain = try #require(design.frameSizes["f19"]), after = try #require(design.frameSizes["f28"])
    #expect(after.height - plain.height == 2 * SettingsMetrics.notSavedHeight(lines: 2), "the design's frame gives the words \(after.height - plain.height) points over its two windows")
    #expect(HiddenAccountsTests.redStretches(try appPicture("f19")).isEmpty, "the plain window's frame holds red")
    let words = HiddenAccountsTests.redStretches(try appPicture("f28"))
    #expect(words.count == 2, "the red sentence is drawn \(words.count) times: \(words)")
    #expect(try fixture.facts(for: "f28").settings?.rows.filter(\.notSaved).map(\.name) == ["Personal"])
    #expect(try fixture.facts(for: "f28").settings?.rows.filter { !$0.on }.map(\.name) == ["Personal"], "the switch that could not be saved is not where it was")
  }

  @Test func theFramesOfRenamingAndDeletingDrawTheAppsOwnStatesAtTheHeightsTheAppGivesThem() throws {
    let plain = try #require(design.frameSizes["f19"])
    let models = try editFrames.map { try #require(try fixture.facts(for: $0.id).settings) }
    for (frame, model) in zip(editFrames, models) {
      let taller = try Theme.allCases.map { theme in
        try Picture.draw(SettingsView(model: model, theme: theme).environment(\.fieldsDrawnStill, true), scale: 1).height - Int(SettingsMetrics.height(rows: model.rows.count))
      }
      let size = try #require(design.frameSizes[frame.id])
      #expect(Int(size.height - plain.height) == taller.reduce(0, +), "\(frame.id) is \(size.height) tall, and the app's two windows take \(taller) more than at rest")
    }
    #expect(models.map { $0.rows.compactMap(\.renaming).map(\.save) } == [["Save"], ["Saving\u{2026} 3 s"], ["Save"], [], [], []])
    #expect(models.map { $0.rows.compactMap(\.says) } == [[], [], [.emailRefused], [], [], []])
    #expect(models.map { $0.sheet?.title } == [nil, nil, nil, "Delete Archive?", "Delete Archive?", "Delete Archive?"])
    #expect(models.map { $0.sheet?.underWay } == [nil, nil, nil, nil, "Deleting\u{2026} 4 s", nil])
    #expect(models.map { $0.sheet?.failed } == [nil, nil, nil, false, false, true])
  }

  // The frame of the menu bar alone, as the score draws the app's side of it, one pixel a point: on
  // each menu bar the bar with the list open differs from the bar with it closed by the item's box
  // and by nothing beside it.
  @Test func theAppsPictureOfTheMenuBarFrameHoldsTheBoxOnBothOpenBarsAndNothingBesideItMoves() throws {
    let picture = try appPicture("f27")
    #expect(picture.height == Int(DesignBarsFrameView.height))
    let tops = DesignBarsFrameView.tops.map { Int($0) }
    let box = (wide: Int(MenuBarItemLook.size.width), tall: Int(MenuBarItemLook.size.height))
    for (closed, open, bar) in [(0, 1, "light"), (2, 3, "dark")] {
      var differing = 0, left = picture.width, right = -1, top = Int.max, bottom = -1
      for y in 0..<Int(DesignMenuBar.height) {
        for x in 0..<picture.width where Picture.drawnDifferently(picture.color(x, tops[closed] + y), picture.color(x, tops[open] + y)) {
          differing += 1
          (left, right, top, bottom) = (min(left, x), max(right, x), min(top, y), max(bottom, y))
        }
      }
      #expect(differing > box.wide * box.tall / 2, "on the \(bar) menu bar only \(differing) pixels differ between the list closed and open")
      // The item can stand part of a pixel off the grid, where its edge is too faint to count.
      #expect((box.wide - 1...box.wide + 1).contains(right - left + 1) && bottom - top + 1 == box.tall, "on the \(bar) menu bar the pixels that differ span \(right - left + 1) by \(bottom - top + 1)")
    }
  }

  /// A length one rule of the design's own stylesheet sets, as `.winwrap { padding-left: 162px; }`
  /// sets 162. The rule is the one that starts a line of the stylesheet with exactly this selector.
  func designLength(_ selector: String, _ property: String) throws -> CGFloat {
    let html = try String(contentsOf: SettledDesign.url, encoding: .utf8)
    let rule = try #require(html.range(of: "\\n\(selector) {"), "the design's stylesheet has no \(selector) rule")
    let close = try #require(html.range(of: "}", range: rule.upperBound..<html.endIndex))
    let body = html[rule.upperBound..<close.lowerBound]
    let pattern = try Regex("(?:^|[;\\s])\(property):\\s*([0-9.]+)px")
    let value = body.firstMatch(of: pattern)?.output[1].substring.flatMap { Double(String($0)) }
    return CGFloat(try #require(value, "\(selector) sets no length for \(property)"))
  }

  /// The app's picture of a frame, drawn by the score's own helper at the design picture's size.
  func appPicture(_ id: String) throws -> Picture {
    let size = try #require(design.frameSizes[id], "the design states no size for \(id)")
    let view = try #require(DesignScoreAdapter.picture(of: designFrameBuilds[id], facts: fixture.facts(for: id)), "\(id) has no picture of the build")
    let file = FileManager.default.temporaryDirectory.appendingPathComponent("design-score-adapter-\(UUID().uuidString)-\(id).png")
    defer { try? FileManager.default.removeItem(at: file) }
    try DesignScoreCapture.render(view, width: Int(size.width), height: Int(size.height), to: file)
    return try Picture.read(file)
  }

  /// Where the dark Settings window's body is in a picture drawn one pixel a point: the columns with
  /// at least 100 pixels of the window's own color, and the longest unbroken run of that color down
  /// any one column. The bottom rows of the body sit a level darker, so a color within 2 counts.
  func windowBody(in picture: Picture) -> (minX: Int, maxX: Int, minY: Int, maxY: Int)? {
    let color = Palette.of(.dark).window
    let want = [color.red, color.green, color.blue].map { Int(($0 * 255).rounded()) }
    func isWindow(_ x: Int, _ y: Int) -> Bool {
      let at = (y * picture.width + x) * 4
      return (0..<3).allSatisfy { abs(Int(picture.pixels[at + $0]) - want[$0]) <= 2 } && picture.pixels[at + 3] == 255
    }
    func longestRun(down x: Int) -> (start: Int, end: Int) {
      var best = (start: 0, end: -1), start: Int?
      for y in 0...picture.height {
        if y < picture.height, isWindow(x, y) {
          if start == nil { start = y }
        } else if let began = start {
          if y - 1 - began > best.end - best.start { best = (began, y - 1) }
          start = nil
        }
      }
      return best
    }
    let counts = (0..<picture.width).map { x in (0..<picture.height).filter { isWindow(x, $0) }.count }
    // The body is read down the column holding the longest run. The column with the most pixels of
    // the color can be one that crosses the window's rows and the list above it in short pieces.
    let runs = (0..<picture.width).map { longestRun(down: $0) }
    guard let tallest = runs.indices.max(by: { runs[$0].end - runs[$0].start < runs[$1].end - runs[$1].start }),
          counts[tallest] >= 100 else { return nil }
    var minX = tallest, maxX = tallest
    while minX > 0, counts[minX - 1] >= 100 { minX -= 1 }
    while maxX < picture.width - 1, counts[maxX + 1] >= 100 { maxX += 1 }
    return (minX, maxX, runs[tallest].start, runs[tallest].end)
  }

  // The design's frames about a hidden account draw the Settings window as their last block: at the
  // window wrap's left padding, its foot the frame's own bottom padding above the frame's foot. The
  // app's pictures of them hold the app's real window there, as wide as the design's window and as
  // tall as the app's own window in the Settings frame.
  @Test(arguments: ["f25", "f26"])
  func theHiddenAccountFramesHoldTheSettingsWindowWhereTheDesignsFramePutsIt(id: String) throws {
    let height = try #require(design.frameSizes[id]?.height)
    let border = try designLength(".win", "border")
    let place = (left: try designLength(".winwrap", "padding-left"), foot: height - (try designLength(".desk9", "padding-bottom")))
    let alone = try #require(windowBody(in: try appPicture("f19")), "the app's Settings frame holds no dark window")

    let body = try #require(windowBody(in: try appPicture(id)), "\(id): the app's picture holds no Settings window")
    #expect(CGFloat(body.minX) == place.left + border, "\(id): the window's body starts at \(body.minX)")
    #expect(CGFloat(body.maxX - body.minX + 1) == (try designLength(".win", "width")), "\(id): the window's body is \(body.maxX - body.minX + 1) wide")
    #expect(CGFloat(body.maxY + 1) + border == place.foot, "\(id): the window's foot is at \(CGFloat(body.maxY + 1) + border), and the design's at \(place.foot)")
    #expect(body.maxY - body.minY == alone.maxY - alone.minY, "\(id): the window's body is \(body.maxY - body.minY + 1) tall, and in the Settings frame \(alone.maxY - alone.minY + 1)")
  }

  @Test func aFrameTheTableDoesNotKnowStopsTheCaptureAndLeavesItAsItWas() throws {
    let folder = try designOnlyCapture(["f5", "f99"])
    defer { try? FileManager.default.removeItem(at: folder) }
    let before = try Data(contentsOf: folder.appendingPathComponent("capture.json"))
    #expect(throws: DesignScoreAdapterError.self) {
      try DesignScoreAdapter.fill(folder: folder, fixture: fixture, design: design)
    }
    #expect(try Data(contentsOf: folder.appendingPathComponent("capture.json")) == before)
    #expect(!FileManager.default.fileExists(atPath: folder.appendingPathComponent("f5-built.png").path))
  }

  @Test func aCaptureThatCannotBeDrawnIsLeftAsItWasWithEveryFrameStillInIt() throws {
    let folder = try designOnlyCapture(["f1", "f5"])
    defer { try? FileManager.default.removeItem(at: folder) }
    try FileManager.default.removeItem(at: folder.appendingPathComponent("f5-design.png"))
    let before = try Data(contentsOf: folder.appendingPathComponent("capture.json"))
    #expect(throws: DesignScoreCaptureError.self) {
      try DesignScoreAdapter.fill(folder: folder, fixture: fixture, design: design)
    }
    #expect(try Data(contentsOf: folder.appendingPathComponent("capture.json")) == before)
  }

  @Test func everyFrameOfTheDesignIsInTheTable() {
    #expect(design.frameIDs.count == 35)
    #expect(Set(design.frameIDs) == Set(designFrameBuilds.keys))
  }

  @Test func everyDecisionVerifiedByACheckHasOneOrIsListedWithTheIssueThatBuildsIt() {
    let checked = design.decisions.filter(\.isChecked).map(\.id)
    #expect(checked.count == 30)
    #expect(Set(decisionChecks.map(\.id)).union(uncheckedDecisions.map(\.id)) == Set(checked))
    #expect(Set(decisionChecks.map(\.id)).isDisjoint(with: uncheckedDecisions.map(\.id)))
    #expect(decisionChecks.count + uncheckedDecisions.count == checked.count)
    for waiting in uncheckedDecisions { #expect([tilesIssue, buttonsIssue].contains(waiting.issue), "\(waiting.id)") }
  }

  @Test func eachCheckRunsOnEveryFrameTheMapNamesForItThatHasSomethingBuilt() throws {
    var ran: [String: [String]] = [:]
    for id in design.frameIDs {
      for check in checks(on: try fixture.facts(for: id), of: design) { ran[check.id, default: []].append(id) }
    }
    #expect(ran == [
      "D3": ["f5"], "D5": ["f5", "f7"], "D9": ["f8"], "D10": ["f9"], "D11": ["f10", "f11"], "D12": ["f12"], "D13": ["f13"],
      "D15": ["f15", "f16"], "D16": ["f17"], "D18": ["f7"], "D22": ["f20"], "D23": ["f5", "f12", "f21"], "D24": ["f5", "f21"],
      "D25": ["f22", "f23"], "D26": ["f5", "f6", "f22", "f23"], "D27": ["f5", "f8", "f9", "f10"], "D28": ["f22"], "D29": ["f23"],
      "D34": ["f22", "f23"], "D35": ["f5", "f22", "f23", "f27"],
      "D37": ["f5", "f19"], "D38": ["f19", "f25"], "D39": ["f25"], "D40": ["f26"],
    ])
    // The frames the map names that no check ran on are the ones that show only a tile.
    for decision in design.decisions where ran[decision.id] != nil {
      for frame in decision.frames ?? [] where ran[decision.id]?.contains(frame) != true {
        #expect(designFrameBuilds[frame] == .notBuilt(what: "the desktop widget's tiles", issue: tilesIssue), "\(decision.id) on \(frame)")
      }
    }
  }

  @Test func onTheDesignsOwnFixtureACheckHoldsUnlessPartOfItsSentenceIsNotBuilt() throws {
    var held: [String: Bool] = [:]
    for id in design.frameIDs {
      for check in checks(on: try fixture.facts(for: id), of: design) {
        held[check.id] = (held[check.id] ?? true) && check.ok
        if !check.ok { #expect(check.detail.contains("is not built yet (claude-config#"), "\(check.id) on \(id): \(check.detail)") }
        #expect(!check.detail.contains("and the design says"), "\(check.id) on \(id): \(check.detail)")
      }
    }
    #expect(held == [
      "D3": true, "D5": true, "D9": false, "D10": false, "D11": true, "D12": true, "D13": false, "D15": true, "D16": true,
      "D18": true, "D22": true, "D23": false, "D24": false,
      // D27's sentence also covers the button column, which is not built.
      "D25": true, "D26": true, "D27": false, "D28": true, "D29": true, "D34": true, "D35": true,
      // D39's and D40's sentences also cover the tiles, which are not built.
      "D37": true, "D38": true, "D39": false, "D40": false,
    ])
  }

  @Test(arguments: Broken.all)
  func aCheckFailsWhenTheAppDecidesOtherThanTheDesign(broken: Broken) throws {
    var facts = try fixture.facts(for: broken.frame)
    let before = try #require(checks(on: facts, of: design).first { $0.id == broken.decision })
    #expect(!before.detail.contains(broken.says), "the check already says so on the design's fixture: \(before.detail)")
    broken.change(&facts)
    let after = try #require(checks(on: facts, of: design).first { $0.id == broken.decision })
    #expect(!after.ok)
    #expect(after.detail.contains(broken.says), "\(after.detail)")
  }

  @Test func everyCheckHasACaseThatBreaksIt() {
    #expect(Set(Broken.all.map(\.decision)) == Set(decisionChecks.map(\.id)))
  }

  @Test func theChecksImportNothingThatDrawsOrReadsAFile() throws {
    let source = try String(contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("DesignDecisionChecks.swift"), encoding: .utf8)
    let imports = source.components(separatedBy: "\n").filter { $0.contains("import ") && !$0.hasPrefix("//") }
    #expect(imports == ["import Foundation", "@testable import AccountLimitsCore"])
    for reader in ["contentsOf", "FileManager", "URL(", "CGImage", "NSImage", "NSBitmapImageRep"] {
      #expect(!source.contains(reader), "the checks use \(reader)")
    }
  }
}
