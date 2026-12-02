import AppKit
import SwiftUI
import Testing
@testable import AccountLimitsCore

// Draws each full list frame of the settled design from the design's own fixture, in dark and in
// light, to PNG files, offscreen: no window is shown and no app is started. The pictures go to the
// folder named by ACCOUNT_LIMITS_SNAPSHOT_DIR (passed to xcodebuild as
// TEST_RUNNER_ACCOUNT_LIMITS_SNAPSHOT_DIR), or to a folder in the temporary directory. The tests hold
// that each picture was drawn at its frame's size and that the list is in it; how close a picture is
// to its design frame is scored elsewhere.

/// A design frame around the list: the desktop, and a menu bar holding the item. Everything but the
/// item and the list is macOS's own, drawn as the design draws it, for context.
struct DesignFrameView: View {
  static let width: CGFloat = 860
  static let minHeight: CGFloat = 420
  static let clock = "Mon Nov 30 3:12 PM"

  let fractions: [Double]
  let list: FullListView?
  /// The Settings window, which the design draws as a frame's last block, so on its foot and under
  /// whatever the frame holds between it and the list. Such a frame takes all the height it is given.
  var settings: SettingsModel?
  var theme: Theme = .dark

  private let ink = Color(.sRGB, red: 0.949, green: 0.949, blue: 0.949)

  var body: some View {
    VStack(spacing: 0) {
      HStack(spacing: 14) {
        Text("\u{F8FF}  Finder  File  Edit  View").font(.system(size: 13, weight: .medium))
        Spacer()
        // The item's lighter box is the pressed look, which the app asks for while its list is open.
        MenuBarGaugesView(fractions: fractions, tone: ink)
          .padding(.horizontal, 6).frame(height: 20)
          .background(Color.white.opacity(menuBarItemLooksPressed(listOpen: list != nil) ? 0.28 : 0)).clipShape(RoundedRectangle(cornerRadius: 5))
        ForEach(["\u{25D0}", "\u{25A4}", "\u{25CE}"], id: \.self) { Text($0).font(.system(size: 13)).opacity(0.9) }
        Text(Self.clock).font(.system(size: 13)).monospacedDigit()
      }
      .foregroundStyle(ink)
      .padding(.horizontal, 14).frame(height: 26)
      .background(Color(.sRGB, red: 20 / 255, green: 20 / 255, blue: 22 / 255).opacity(0.78))
      if let list {
        // Composited first, so the shadow is the list's own and not one under each thing inside it.
        list.compositingGroup().shadow(color: .black.opacity(0.45), radius: 20, y: 14)
          .frame(maxWidth: .infinity, alignment: .trailing)
          .padding(.top, 6).padding(.trailing, 150)
      }
      if let settings {
        Spacer(minLength: 0)
        DesignSettingsWindow(model: settings, theme: theme)
          .frame(maxWidth: .infinity, alignment: .leading)
          .padding(.top, 6).padding(.leading, DesignSettingsWindow.left)
      }
    }
    .padding(.bottom, 34)
    .frame(width: Self.width, alignment: .top)
    .frame(minHeight: Self.minHeight, maxHeight: settings == nil ? nil : .infinity, alignment: .top)
    .background(DesignDesktop())
  }
}

/// The design's desktop: linear-gradient(160deg, #5a5d63, #3d4046 60%, #2f3136).
struct DesignDesktop: View {
  var body: some View {
    GeometryReader { box in
      let line = cssGradientLine(degrees: 160, size: box.size)
      LinearGradient(
        stops: [
          .init(color: Color(.sRGB, red: 0x5a / 255, green: 0x5d / 255, blue: 0x63 / 255), location: 0),
          .init(color: Color(.sRGB, red: 0x3d / 255, green: 0x40 / 255, blue: 0x46 / 255), location: 0.6),
          .init(color: Color(.sRGB, red: 0x2f / 255, green: 0x31 / 255, blue: 0x36 / 255), location: 1),
        ],
        startPoint: line.start, endPoint: line.end)
    }
  }
}

/// A design frame of the Settings window alone: the window in dark and under it in light, on the
/// desktop.
struct DesignSettingsFrameView: View {
  let model: SettingsModel

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      ForEach(Theme.allCases, id: \.self) { theme in
        DesignSettingsWindow(model: model, theme: theme).padding(.top, 6)
      }
    }
    .padding(.leading, DesignSettingsWindow.left).padding(.bottom, 34)
    .frame(width: DesignFrameView.width, alignment: .topLeading)
    .frame(minHeight: DesignFrameView.minHeight, alignment: .top)
    .background(DesignDesktop())
  }
}

/// The Settings window as a design frame draws it. The title bar and the window's edge are macOS's
/// own, drawn as the design draws them, for context; what the window holds is the app's SettingsView.
struct DesignSettingsWindow: View {
  /// How far in from a frame's left edge the design puts the window.
  static let left: CGFloat = 162

  let model: SettingsModel
  let theme: Theme

  var body: some View { window(theme) }

  private func window(_ theme: Theme) -> some View {
    let palette = Palette.of(theme)
    let bar = Color(.sRGB, red: theme == .dark ? 0x2e / 255 : 0xe6 / 255, green: theme == .dark ? 0x2e / 255 : 0xe6 / 255, blue: theme == .dark ? 0x31 / 255 : 0xe9 / 255)
    return VStack(spacing: 0) {
      ZStack {
        bar
        HStack(spacing: 6) {
          ForEach(0..<3, id: \.self) { _ in Circle().fill(palette.dash.color).frame(width: 10, height: 10) }
          Spacer()
        }
        .padding(.leading, 10)
        Text(SettingsWords.title).font(.system(size: 12, weight: .semibold)).foregroundStyle(palette.note.color)
      }
      .frame(height: 28)
      SettingsView(model: model, theme: theme)
    }
    // The real window is as wide as what it holds; the bar would otherwise take the whole frame.
    .frame(width: SettingsMetrics.width)
    .padding(1)
    .background(palette.window.color)
    .clipShape(RoundedRectangle(cornerRadius: 10))
    .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(palette.edge.color, lineWidth: 1))
    .compositingGroup().shadow(color: .black.opacity(0.45), radius: 20, y: 14)
  }
}

/// Where a CSS linear-gradient's line starts and ends across a box, as SwiftUI's unit points. CSS
/// measures the angle clockwise from straight up, runs the line through the box's middle, and makes
/// it long enough that the two corners it leans toward take the end colors, so its ends can lie
/// outside the box.
func cssGradientLine(degrees: Double, size: CGSize) -> (start: UnitPoint, end: UnitPoint) {
  guard size.width > 0, size.height > 0 else { return (.top, .bottom) }
  let radians = degrees * .pi / 180
  let along = (x: sin(radians), y: -cos(radians))
  let half = (abs(size.width * along.x) + abs(size.height * along.y)) / 2
  let reach = (x: half * along.x / size.width, y: half * along.y / size.height)
  return (UnitPoint(x: 0.5 - reach.x, y: 0.5 - reach.y), UnitPoint(x: 0.5 + reach.x, y: 0.5 + reach.y))
}

struct Picture {
  static let scale = 2
  let width: Int
  let height: Int
  /// Four bytes a pixel, row by row from the top.
  let pixels: [UInt8]
  let png: Data

  @MainActor
  static func draw(_ view: some View, scale: Int = Picture.scale) throws -> Picture {
    let renderer = ImageRenderer(content: view)
    renderer.scale = CGFloat(scale)
    return try read(try #require(renderer.cgImage, "the view could not be drawn offscreen"))
  }

  /// A picture read back from a PNG file, such as the one the design score's helper writes.
  static func read(_ url: URL) throws -> Picture {
    let rep = try #require(NSBitmapImageRep(data: Data(contentsOf: url)), "\(url.path) is not a picture")
    return try read(try #require(rep.cgImage, "\(url.path) could not be read"))
  }

  private static func read(_ image: CGImage) throws -> Picture {
    var pixels = [UInt8](repeating: 0, count: image.width * image.height * 4)
    let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
      guard let context = CGContext(
        data: buffer.baseAddress, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4,
        space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
      else { return false }
      context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
      return true
    }
    try #require(drawn, "the picture's pixels could not be read")
    let png = try #require(NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]), "the picture could not be written as PNG")
    return Picture(width: image.width, height: image.height, pixels: pixels, png: png)
  }

  /// How many pixels differ from another picture of the same width, over the rows both have.
  func pixelsDiffering(from other: Picture) -> Int {
    guard width == other.width else { return max(width * height, other.width * other.height) }
    var count = 0
    for index in 0..<(width * min(height, other.height)) {
      let at = index * 4
      if pixels[at..<(at + 4)] != other.pixels[at..<(at + 4)] { count += 1 }
    }
    return count
  }
}

@Suite struct SnapshotTests {
  static let folder: URL = {
    if let named = ProcessInfo.processInfo.environment["ACCOUNT_LIMITS_SNAPSHOT_DIR"], !named.isEmpty {
      return URL(fileURLWithPath: named, isDirectory: true)
    }
    return FileManager.default.temporaryDirectory.appendingPathComponent("account-limits-snapshots", isDirectory: true)
  }()

  static let frameIDs = listFrames.map(\.id)

  let fixture: DesignFixture

  init() throws {
    fixture = try DesignFixture.load()
    try FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
  }

  @MainActor
  @Test(arguments: frameIDs, Theme.allCases)
  func eachListFrameIsDrawnAtItsSizeWithTheListInIt(id: String, theme: Theme) throws {
    let scenario = try #require(listFrames.first { $0.id == id }?.scenario)
    let model = try fixture.listModel(scenario)
    let picture = try Picture.draw(DesignFrameView(fractions: model.menuBar, list: FullListView(model: model, theme: theme)))
    let file = Self.folder.appendingPathComponent("\(id)-\(scenario)-\(theme).png")
    try picture.png.write(to: file)

    #expect(picture.width == Int(DesignFrameView.width) * Picture.scale)
    #expect(picture.height >= Int(DesignFrameView.minHeight) * Picture.scale)
    // Measured against the same frame with no list, so the desktop and the menu bar do not count
    // as the list having been drawn. The smallest list, No accounts yet, covers far more than this.
    let bare = try Picture.draw(DesignFrameView(fractions: model.menuBar, list: nil))
    let differing = picture.pixelsDiffering(from: bare)
    #expect(differing > 40_000, "only \(differing) pixels differ from the frame with no list")
    #expect(try Data(contentsOf: file) == picture.png)
  }

  // The list alone, as its window shows it, at the fixture's ordinary day: its pin on and off in
  // both themes. The pictures are kept for a person to set beside the design's frames.
  @MainActor
  @Test(arguments: Theme.allCases, [true, false])
  func theListIsDrawnWithItsPinOnAndOffInBothThemes(theme: Theme, pinned: Bool) throws {
    let model = try fixture.listModel(windowFramesScenario)
    let picture = try Picture.draw(FullListView(model: model, theme: theme, pinned: pinned))
    let file = Self.folder.appendingPathComponent("list-pin-\(pinned ? "on" : "off")-\(theme).png")
    try picture.png.write(to: file)
    #expect(picture.width == Int(ListMetrics.width) * Picture.scale)
    guard case .rows(let rows) = model.body else {
      Issue.record("the list has no rows")
      return
    }
    #expect(rows.count == fixture.scenarios[windowFramesScenario]?.accounts?.count, "the list is not drawn at the fixture's row count")
    let other = try Picture.draw(FullListView(model: model, theme: theme, pinned: !pinned))
    #expect(picture.pixelsDiffering(from: other) > 100, "the pin on and the pin off are drawn the same")
    #expect(try Data(contentsOf: file) == picture.png)
  }

  // The frame's menu bar item wears its lighter box only while the frame's list is open.
  @MainActor
  @Test func theFramesMenuBarItemLooksPressedOnlyWhileItsListIsOpen() throws {
    let model = try fixture.listModel("normal")
    let open = try Picture.draw(DesignFrameView(fractions: model.menuBar, list: FullListView(model: model, theme: .dark)), scale: 1)
    let closed = try Picture.draw(DesignFrameView(fractions: model.menuBar, list: nil), scale: 1)
    // The menu bar is the frame's first 26 points; the list starts under it.
    let inBar = open.pixelsDiffering(from: closed, columns: 0..<open.width, rows: 0..<26)
    #expect(open.height == closed.height)
    #expect(inBar > 300 && inBar <= 34 * 20, "\(inBar) pixels of the menu bar differ between a frame with its list open and one with it closed")
  }

  @MainActor
  @Test func theMenuBarItemsPictureIsATemplateAtItsSize() throws {
    let image = try #require(menuBarImage(fractions: [1, 0.17, 0.3]))
    #expect(image.isTemplate)
    #expect(image.size == MenuBarGaugesView.size)
    let none = try Picture.draw(MenuBarGaugesView(fractions: [0, 0, 0], tone: .black))
    let some = try Picture.draw(MenuBarGaugesView(fractions: [1, 0.17, 0.3], tone: .black))
    #expect(some.width == Int(MenuBarGaugesView.size.width) * Picture.scale)
    #expect(some.pixelsDiffering(from: none) > 100)
  }

  @Test func everyListFrameNamesAScenarioTheFixtureHolds() {
    for frame in listFrames { #expect(fixture.scenarios[frame.scenario] != nil, "\(frame.id) names \(frame.scenario)") }
  }

  // Requirement 4.3: every word a list frame shows after a name is one of the settled set, in the
  // color its kind takes.
  @Test func everyWordInTheListFramesIsOneOfTheSettledSet() throws {
    var seen = Set<String>()
    for frame in listFrames {
      for account in fixture.scenarios[frame.scenario]?.accounts ?? [] {
        let words = try #require(DesignFixture.settledWords(account.words), "\"\(account.words)\" in \(frame.scenario) is outside the set")
        #expect(words.text == account.words)
        let tone: WordsTone = account.flag == "usefirst" ? .useFirst : account.flag == "problem" ? .problem : .plain
        #expect(words.tone == tone, "\(account.words) in \(frame.scenario)")
        seen.insert(account.words.components(separatedBy: " ").prefix(2).joined(separator: " "))
      }
    }
    #expect(seen.isSuperset(of: ["current", "use by", "as of", "last seen", "not read", "reading\u{2026}", "sign in"]))
    #expect(!seen.contains("back at"))
  }

  // The app's own words for the states the fixture spells out are the fixture's, letter for letter.
  @Test func theAppsWordsForStartingUpTheBoxAndTheFootLineAreTheDesigns() throws {
    let loading = try fixture.listModel("loading")
    #expect(loading.body == .skeleton(rows: try #require(fixture.scenarios["loading"]?.loading), foot: try #require(fixture.scenarios["loading"]?.foot)))

    var state = reduce(AppState(), .boardRead(.board(boardFile([row("Work", inUse: true, cells: [cell("five", 82)])]))))
    state = reduce(state, finished(.couldNotStart("node was not found"), at: At.ms("2026-11-30 13:20")))
    let box = try #require(listModel(state, now: At.now, zone: At.zone).box)
    #expect([box.title, box.body] == fixture.scenarios["noreader"]?.banner)

    #expect(ListWords.behind == fixture.scenarios["behind"]?.footNote)
  }
}
