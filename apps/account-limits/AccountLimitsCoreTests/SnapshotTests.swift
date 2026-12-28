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

  var body: some View {
    VStack(spacing: 0) {
      DesignMenuBar(fractions: fractions, listOpen: list != nil, bar: .dark)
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

/// A menu bar as the design draws one: dark, as on every frame that draws the list, or light.
enum DesignBar: String, CaseIterable, Sendable {
  case dark
  case light

  /// The appearance macOS draws the item's button in on such a menu bar.
  var appearance: NSAppearance? { NSAppearance(named: self == .dark ? .darkAqua : .aqua) }
  /// The design's tone for the bar's words and the items beside ours: #f2f2f2, or #1c1c1e.
  var ink: RGBA { RGBA(hex: self == .dark ? 0xf2f2f2 : 0x1c1c1e) }
  /// The bar itself: rgba(20,20,22,.78), or rgba(244,244,246,.78).
  var fill: RGBA { self == .dark ? RGBA(hex: 0x141416, alpha: 0.78) : RGBA(hex: 0xf4f4f6, alpha: 0.78) }
  /// The desktop behind it: linear-gradient(160deg, #5a5d63, #3d4046 60%, #2f3136), or
  /// linear-gradient(160deg, #a2a5ab, #c2c5ca 60%, #d0d2d6).
  var desktop: [RGBA] {
    self == .dark ? [RGBA(hex: 0x5a5d63), RGBA(hex: 0x3d4046), RGBA(hex: 0x2f3136)] : [RGBA(hex: 0xa2a5ab), RGBA(hex: 0xc2c5ca), RGBA(hex: 0xd0d2d6)]
  }
  /// A caption on the desktop: rgba(255,255,255,.8), or rgba(0,0,0,.8).
  var caption: RGBA { RGBA(hex: self == .dark ? 0xffffff : 0x000000, alpha: 0.8) }
}

/// The menu bar item drawn by the app's own drawing of its picture, as it is on such a menu bar.
struct MenuBarItemView: View {
  let picture: MenuBarItemPicture
  let bar: DesignBar
  /// How many times larger than life it is drawn, for a picture a person looks at.
  var times: CGFloat = 1

  var body: some View {
    Canvas { context, _ in
      context.withCGContext {
        $0.scaleBy(x: times, y: times)
        picture.draw(in: $0, onDarkBar: bar == .dark)
      }
    }
    .frame(width: MenuBarItemLook.size.width * times, height: MenuBarItemLook.size.height * times)
  }
}

/// The design's menu bar holding the item. Everything but the item is macOS's own, drawn as the
/// design draws it, for context. The item is in its box exactly when the app says it looks pressed.
struct DesignMenuBar: View {
  static let height: CGFloat = 26

  let fractions: [Double]
  let listOpen: Bool
  let bar: DesignBar
  /// Whether the alert that another account can be used is up.
  var marked = false

  var body: some View {
    HStack(spacing: 14) {
      Text("\u{F8FF}  Finder  File  Edit  View").font(.system(size: 13, weight: .medium))
      Spacer()
      MenuBarItemView(picture: MenuBarItemPicture(fractions: fractions, pressed: menuBarItemLooksPressed(listOpen: listOpen), marked: marked), bar: bar)
        .anchorPreference(key: ItemBoundsKey.self, value: .bounds) { $0 }
      ForEach(["\u{25D0}", "\u{25A4}", "\u{25CE}"], id: \.self) { Text($0).font(.system(size: 13)).opacity(0.9) }
      Text(DesignFrameView.clock).font(.system(size: 13)).monospacedDigit()
    }
    .foregroundStyle(bar.ink.color)
    .padding(.horizontal, 14).frame(height: Self.height)
    .background(bar.fill.color)
  }
}

/// The design's desktop behind a dark or a light menu bar.
struct DesignDesktop: View {
  var bar: DesignBar = .dark

  var body: some View {
    GeometryReader { box in
      let line = cssGradientLine(degrees: 160, size: box.size)
      let tones = bar.desktop
      LinearGradient(
        stops: [.init(color: tones[0].color, location: 0), .init(color: tones[1].color, location: 0.6), .init(color: tones[2].color, location: 1)],
        startPoint: line.start, endPoint: line.end)
    }
  }
}

/// The design's frame of the menu bar alone: the list closed and open on a light menu bar, then on
/// a dark one. Each slice is the top of a whole desktop, so its menu bar stands over the same part
/// of the desktop's picture as on a frame that draws the list.
struct DesignBarsFrameView: View {
  static let sliceHeight: CGFloat = 76
  static let gap: CGFloat = 6
  /// The space between the light pair and the dark pair, over the gap.
  static let betweenBars: CGFloat = 14
  static let slices: [(bar: DesignBar, open: Bool, caption: String)] = [
    (.light, false, "Light menu bar: list closed"), (.light, true, "Light menu bar: list open"),
    (.dark, false, "Dark menu bar, as settled: list closed"), (.dark, true, "Dark menu bar, as settled: list open"),
  ]
  /// How far down the frame each slice starts.
  static let tops: [CGFloat] = slices.indices.map { CGFloat($0) * (sliceHeight + gap) + ($0 >= 2 ? betweenBars : 0) }
  static let height: CGFloat = tops[slices.count - 1] + sliceHeight

  let fractions: [Double]

  var body: some View {
    VStack(spacing: 0) {
      ForEach(Array(Self.slices.enumerated()), id: \.offset) { index, slice in
        VStack(alignment: .leading, spacing: 0) {
          DesignMenuBar(fractions: fractions, listOpen: slice.open, bar: slice.bar)
          Text(slice.caption).font(.system(size: 12)).foregroundStyle(slice.bar.caption.color).padding(.top, 14).padding(.leading, 30)
        }
        .frame(width: DesignFrameView.width, height: DesignFrameView.minHeight, alignment: .topLeading)
        .background(DesignDesktop(bar: slice.bar))
        .frame(height: Self.sliceHeight, alignment: .top).clipped()
        .padding(.top, index == 0 ? 0 : Self.tops[index] - Self.tops[index - 1] - Self.sliceHeight)
      }
    }
    .frame(width: DesignFrameView.width)
    .background(Color(.sRGB, red: 0x70 / 255, green: 0x72 / 255, blue: 0x78 / 255))
  }
}

/// Where the menu bar item stands in the menu bar that holds it.
struct ItemBoundsKey: PreferenceKey {
  static let defaultValue: Anchor<CGRect>? = nil
  static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) { value = value ?? nextValue() }
}

/// The design's frame of the marked item: the right end of the menu bar with the list closed, on a
/// dark menu bar and on a light one, each as settled and then while another account can be used.
/// Beside each the same bar is drawn again four times larger, around the item.
struct DesignMarkedBarsFrameView: View {
  static let sliceHeight: CGFloat = 104
  static let gap: CGFloat = 6
  /// The space between the dark pair and the light pair, over the gap.
  static let betweenBars: CGFloat = 14
  /// How much of the desktop's width a slice shows, from its right edge.
  static let viewWidth: CGFloat = 654
  static let closerWidth: CGFloat = 200
  static let closerTimes: CGFloat = 4
  /// How much of the bar the larger drawing shows on each side of the item.
  static let closerMargin: CGFloat = 8
  static let slices: [(bar: DesignBar, marked: Bool, caption: String)] = [
    (.dark, false, "Dark menu bar, as settled"), (.dark, true, "Dark menu bar, while another account can be used"),
    (.light, false, "Light menu bar, as settled"), (.light, true, "Light menu bar, while another account can be used"),
  ]
  /// How far down the frame each slice starts.
  static let tops: [CGFloat] = slices.indices.map { CGFloat($0) * (sliceHeight + gap) + ($0 >= 2 ? betweenBars : 0) }
  static let height: CGFloat = tops[slices.count - 1] + sliceHeight

  let fractions: [Double]

  /// The top of a whole desktop under such a menu bar, with its caption where the slice shows it.
  private func desk(_ slice: (bar: DesignBar, marked: Bool, caption: String)) -> some View {
    VStack(alignment: .leading, spacing: 0) {
      DesignMenuBar(fractions: fractions, listOpen: false, bar: slice.bar, marked: slice.marked)
      Text(slice.caption).font(.system(size: 12)).foregroundStyle(slice.bar.caption.color)
        .padding(.top, 14).padding(.leading, DesignFrameView.width - Self.viewWidth + 16)
    }
    .frame(width: DesignFrameView.width, height: DesignFrameView.minHeight, alignment: .topLeading)
    .background(DesignDesktop(bar: slice.bar))
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      ForEach(Array(Self.slices.enumerated()), id: \.offset) { index, slice in
        desk(slice)
          .frame(width: Self.viewWidth, height: Self.sliceHeight, alignment: .topTrailing).clipped()
          // The larger drawing is aimed at the item, whose place depends on the words beside it.
          .overlayPreferenceValue(ItemBoundsKey.self, alignment: .topLeading) { item in
            GeometryReader { box in
              if let item {
                let left = box[item].minX + DesignFrameView.width - Self.viewWidth - Self.closerMargin
                desk(slice)
                  .scaleEffect(Self.closerTimes, anchor: .topLeading)
                  .offset(x: -left * Self.closerTimes)
                  .frame(width: Self.closerWidth, height: Self.sliceHeight, alignment: .topLeading).clipped()
                  .offset(x: Self.viewWidth + Self.gap)
              }
            }
          }
          .padding(.top, index == 0 ? 0 : Self.tops[index] - Self.tops[index - 1] - Self.sliceHeight)
      }
    }
    .frame(width: DesignFrameView.width, alignment: .leading)
    .background(Color(.sRGB, red: 0x70 / 255, green: 0x72 / 255, blue: 0x78 / 255))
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
      SettingsView(model: model, theme: theme).environment(\.fieldsDrawnStill, true)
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

  /// A picture as AppKit draws it in an appearance, onto nothing: how the menu bar item's button
  /// draws its picture on a menu bar of that appearance. Nothing is shown.
  @MainActor
  static func draw(_ image: NSImage, in appearance: NSAppearance, scale: Int = Picture.scale) throws -> Picture {
    let width = Int(image.size.width) * scale, height = Int(image.size.height) * scale
    let context = try #require(CGContext(
      data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
      space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    context.scaleBy(x: CGFloat(scale), y: CGFloat(scale))
    appearance.performAsCurrentDrawingAppearance {
      NSGraphicsContext.saveGraphicsState()
      NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
      image.draw(in: CGRect(origin: .zero, size: image.size))
      NSGraphicsContext.restoreGraphicsState()
    }
    return try read(try #require(context.makeImage(), "the picture could not be drawn offscreen"))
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

  /// One pixel's four bytes: red, green and blue multiplied by its alpha, then the alpha.
  func rgba(_ x: Int, _ y: Int) -> [UInt8] {
    let at = (y * width + x) * 4
    return Array(pixels[at..<(at + 4)])
  }

  /// The smallest box holding every pixel of a region whose alpha `marked` accepts: its first and
  /// last column and row, or nil when it accepts none.
  func box(columns: Range<Int>, rows: Range<Int>, alpha marked: (UInt8) -> Bool) -> (left: Int, top: Int, right: Int, bottom: Int)? {
    var found: (left: Int, top: Int, right: Int, bottom: Int)?
    for y in rows.clamped(to: 0..<height) {
      for x in columns.clamped(to: 0..<width) where marked(pixels[(y * width + x) * 4 + 3]) {
        found = found.map { (min($0.left, x), min($0.top, y), max($0.right, x), max($0.bottom, y)) } ?? (x, y, x, y)
      }
    }
    return found
  }

  /// The smallest box holding every pixel drawn differently from another picture of the same size,
  /// or nil when none is.
  func boxDiffering(from other: Picture) -> (left: Int, top: Int, right: Int, bottom: Int)? {
    guard width == other.width, height == other.height else { return nil }
    var found: (left: Int, top: Int, right: Int, bottom: Int)?
    for y in 0..<height {
      for x in 0..<width where Picture.drawnDifferently(color(x, y), other.color(x, y)) {
        found = found.map { (min($0.left, x), min($0.top, y), max($0.right, x), max($0.bottom, y)) } ?? (x, y, x, y)
      }
    }
    return found
  }

  func pixelsDiffering(from other: Picture) -> Int {
    guard width == other.width else { return max(width * height, other.width * other.height) }
    let rowBytes = width * 4
    return pixels.withUnsafeBytes { mine in
      other.pixels.withUnsafeBytes { theirs in
        guard let a = mine.baseAddress, let b = theirs.baseAddress else { return 0 }
        var count = 0
        for row in 0..<min(height, other.height) where memcmp(a + row * rowBytes, b + row * rowBytes, rowBytes) != 0 {
          var at = row * rowBytes
          let end = at + rowBytes
          while at < end {
            if a.loadUnaligned(fromByteOffset: at, as: UInt32.self) != b.loadUnaligned(fromByteOffset: at, as: UInt32.self) { count += 1 }
            at += 4
          }
        }
        return count
      }
    }
  }
}

@Suite struct SnapshotTests {
  @Test func eachPixelThatDiffersInAnyOfItsFourBytesIsCountedOnceOverTheRowsBothPicturesHave() {
    func picture(rows: Int, changed: [Int] = []) -> Picture {
      var pixels = [UInt8](repeating: 7, count: 3 * rows * 4)
      for at in changed { pixels[at] = 8 }
      return Picture(width: 3, height: rows, pixels: pixels, png: Data())
    }
    #expect(picture(rows: 4).pixelsDiffering(from: picture(rows: 4)) == 0)
    #expect(picture(rows: 4, changed: [0, 3, 11, 12, 47]).pixelsDiffering(from: picture(rows: 4)) == 4)
    #expect(picture(rows: 4, changed: [0, 47]).pixelsDiffering(from: picture(rows: 3)) == 1)
  }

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

  // The menu bar with the items beside ours, the list closed and open, on a dark and on a light
  // menu bar, kept for a person to look at. Between closed and open nothing differs but the item's
  // own 34 by 20 points, so nothing beside the item moves.
  @MainActor
  @Test(arguments: DesignBar.allCases)
  func betweenAClosedAndAnOpenListNothingOnTheMenuBarDiffersButTheItemsOwnBox(bar: DesignBar) throws {
    func strip(open: Bool) throws -> Picture {
      let picture = try Picture.draw(
        DesignMenuBar(fractions: Rig.fractions, listOpen: open, bar: bar).frame(width: 420).background(DesignDesktop(bar: bar)))
      try picture.png.write(to: Self.folder.appendingPathComponent("menubar-\(bar)-\(open ? "open" : "closed").png"))
      return picture
    }
    let closed = try strip(open: false), open = try strip(open: true)
    #expect(closed.width == open.width && closed.height == open.height)
    let differing = try #require(open.boxDiffering(from: closed), "the menu bar is drawn the same with the list open and closed")
    let size = MenuBarItemLook.size, scale = CGFloat(Picture.scale)
    let wide = CGFloat(differing.right - differing.left + 1), tall = CGFloat(differing.bottom - differing.top + 1)
    // The item can stand part of a pixel off the grid, where its edge is too faint to count.
    #expect(abs(wide - size.width * scale) <= 1, "the pixels that differ are \(wide) wide")
    #expect(tall == size.height * scale, "the pixels that differ are \(tall) tall")
    // The box stands in the middle of the bar's height.
    #expect(CGFloat(differing.top) == (DesignMenuBar.height - size.height) / 2 * scale)
  }

  // The design's frame of the menu bar alone, as the app draws it, kept for a person to look at.
  @MainActor
  @Test func theMenuBarFrameIsDrawnAtItsDesignSize() throws {
    let design = try SettledDesign.load()
    #expect(design.frameSizes["f27"] == CGSize(width: DesignFrameView.width, height: DesignBarsFrameView.height))
    let picture = try Picture.draw(DesignBarsFrameView(fractions: Rig.fractions))
    let file = Self.folder.appendingPathComponent("f27-menubars.png")
    try picture.png.write(to: file)
    #expect(picture.width == Int(DesignFrameView.width) * Picture.scale)
    #expect(picture.height == Int(DesignBarsFrameView.height) * Picture.scale)
    #expect(try Data(contentsOf: file) == picture.png)
  }

  // A template is drawn by macOS in the menu bar's one tone, box included, which on a light menu
  // bar is the dark box that was not chosen.
  @MainActor
  @Test func theMenuBarItemsPictureIsDrawnInItsOwnColorsAndIsNoTemplate() throws {
    let image = menuBarImage(MenuBarItemPicture(fractions: [1, 0.17, 0.3], pressed: true, marked: false))
    #expect(!image.isTemplate)
    #expect(image.size == MenuBarItemLook.size)
    let dark = try #require(DesignBar.dark.appearance)
    let none = try Picture.draw(menuBarImage(MenuBarItemPicture(fractions: [0, 0, 0], pressed: true, marked: false)), in: dark)
    let some = try Picture.draw(image, in: dark)
    #expect(some.width == Int(MenuBarItemLook.size.width) * Picture.scale)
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
    let box = try #require(listModel(state, now: At.now, zone: At.zone, hidden: []).box)
    #expect([box.title, box.body] == fixture.scenarios["noreader"]?.banner)

    #expect(ListWords.behind == fixture.scenarios["behind"]?.footNote)
  }
}
