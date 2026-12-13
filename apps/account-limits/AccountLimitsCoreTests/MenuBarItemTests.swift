import AppKit
import Foundation
import Testing
@testable import AccountLimitsCore

@Suite struct MenuBarItemTests {
  // MARK: how often the list is drawn again

  @Test func anOpenListIsDrawnAgainEverySecondAndAClosedOneEveryFifteen() {
    #expect(RedrawPace.interval(listOpen: true) == .seconds(1))
    #expect(RedrawPace.interval(listOpen: false) == .seconds(15))
  }

  struct Stopped: Error {}

  @MainActor
  @Test func drawingAgainDrawsAtOnceAndAfterEachPauseUntilThePauseIsCutShort() async {
    var drawn = 0
    let pauses = Pauses(stopAfter: 3)
    await repeating(every: .seconds(15), pause: { try await pauses.pause($0) }) { drawn += 1 }
    #expect(drawn == 3)
    #expect(await pauses.asked == [.seconds(15), .seconds(15), .seconds(15)])
  }

  // The limit only stops a hang. It also counts this test's wait for the main actor behind the
  // other tests, so it sits far above that wait and far below the pause.
  @MainActor
  @Test(.timeLimit(.minutes(10)))
  func cancelingItsTaskEndsTheDrawingAgainWithoutWaitingOutThePause() async {
    let drawn = Count()
    let (firstDraw, signal) = AsyncStream<Void>.makeStream()
    let task = Task { @MainActor in
      await repeating(every: .seconds(3600), pause: { try await Task.sleep(for: $0) }) {
        drawn.value += 1
        signal.yield()
      }
      signal.finish()
    }
    for await _ in firstDraw { break }
    task.cancel()
    await task.value
    #expect(drawn.value == 1)
  }

  @MainActor final class Count {
    var value = 0
  }

  // MARK: R48, D35: the item's own picture, read from its pixels
  //
  // Every picture here is the one the app's painter left on a button, drawn as a button draws it in
  // the appearance macOS gives a dark or a light menu bar. No menu bar item is made and nothing is
  // shown: the buttons are stand ins, or a real status bar button that is in no status bar.

  /// The item's picture as it is on each menu bar, after whatever was last done to `rig`.
  @MainActor
  func reads(_ rig: Rig, listOpen: Bool) throws -> [ItemRead] {
    let image = try #require(rig.button.image, "the item's button has no picture")
    return try DesignBar.allCases.map { try ItemRead.read(image, bar: $0, listOpen: listOpen) }
  }

  static let whiteBox = ItemRead.Box(color: "ffffff", percent: 28, size: [34, 20], corner: 5)

  // The settled design's decision D35 names this test as what holds it.
  @MainActor
  @Test func theItemWearsItsWhiteBoxExactlyWhileTheListIsOpenOnADarkAndOnALightMenuBar() throws {
    func expectBox(_ rig: Rig, _ when: String) throws {
      for read in try reads(rig, listOpen: true) { #expect(read.box == Self.whiteBox, "\(when), on a \(read.bar) menu bar") }
    }
    func expectNoBox(_ rig: Rig, _ when: String) throws {
      for read in try reads(rig, listOpen: false) { #expect(read.box == nil, "\(when), on a \(read.bar) menu bar") }
    }
    let rig = Rig()
    try expectNoBox(rig, "before the list is there")
    let driver = rig.launch()
    try expectBox(rig, "at the first start, with the list open")

    driver.pinPressed()
    try expectBox(rig, "with the pin off")
    driver.pinPressed()
    try expectBox(rig, "with the pin back on")

    rig.pressItem(driver)
    try expectNoBox(rig, "with the list closed")
    driver.sync()
    try expectNoBox(rig, "with the list closed, at the next redraw")
    let closed = rig.relaunched()
    try expectNoBox(closed.rig, "after a restart with the list closed")

    closed.rig.pressItem(closed.driver)
    try expectBox(closed.rig, "with the list open again")
    closed.driver.sync()
    try expectBox(closed.rig, "with the list open again, at the next redraw")
    try expectBox(closed.rig.relaunched().rig, "after a restart with the list open")

    let design = try String(contentsOf: SettledDesign.url, encoding: .utf8)
    #expect(design.contains("the app's test theItemWearsItsWhiteBoxExactlyWhileTheListIsOpenOnADarkAndOnALightMenuBar (suite MenuBarItemTests,"), "the settled design's D35 no longer names this test")
  }

  @MainActor
  @Test func theItemsPictureIsTheSameSizeOpenAndClosedSoTheItemIsTheSameWidth() throws {
    let rig = Rig()
    let driver = rig.launch()
    let open = try #require(rig.button.image)
    rig.pressItem(driver)
    let closed = try #require(rig.button.image)
    #expect(open !== closed)
    #expect(open.size == CGSize(width: 34, height: 20))
    #expect(closed.size == CGSize(width: 34, height: 20))

    // A real status bar button, in no status bar, asks for the same room around either picture.
    let button = NSStatusBarButton(frame: CGRect(x: 0, y: 0, width: 40, height: 24))
    button.image = open
    let whenOpen = button.fittingSize
    button.image = closed
    #expect(button.fittingSize == whenOpen)
    #expect(whenOpen.width >= 34)
  }

  @MainActor
  @Test func theGaugesAreLightOnADarkMenuBarAndDarkOnALightOneAndTheBoxIsWhiteOnBoth() throws {
    let rig = Rig()
    _ = rig.launch()
    let reads = try reads(rig, listOpen: true)
    #expect(reads.map(\.bar) == ["dark", "light"])
    #expect(reads.map(\.gauges) == ["f2f2f2", "1c1c1e"])
    #expect(reads.map(\.gaugesAreLight) == [true, false])
    #expect(reads.map(\.box) == [Self.whiteBox, Self.whiteBox])
    #expect(reads.map(\.size) == [[34, 20], [34, 20]])
  }

  /// What a real status bar button, in no status bar, draws of its picture at this many pixels to the
  /// point: a point of the box clear of the gauges, and a point of the first gauge, which is full.
  /// The bitmap is made here at a stated scale, because the one the button offers takes the main
  /// screen's, and the points are read as pixels at that scale.
  @MainActor
  func drawn(by button: NSStatusBarButton, scale: Int) throws -> (box: NSColor, gauge: NSColor) {
    let bounds = button.bounds
    let rep = try #require(NSBitmapImageRep(
      bitmapDataPlanes: nil, pixelsWide: Int(bounds.width) * scale, pixelsHigh: Int(bounds.height) * scale,
      bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
      colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
    rep.size = bounds.size
    button.cacheDisplay(in: bounds, to: rep)
    let size = try #require(button.image?.size)
    let left = Int((bounds.width - size.width) / 2), top = Int((bounds.height - size.height) / 2)
    func color(_ x: Int, _ y: Int) throws -> NSColor {
      try #require(rep.colorAt(x: (left + x) * scale, y: (top + y) * scale)?.usingColorSpace(.sRGB))
    }
    return (try color(2, 12), try color(16, 5))
  }

  // The app never asks which menu bar the item is on: the one picture is drawn for the appearance
  // its button has at that moment, so a menu bar that changes while the app runs is followed.
  @MainActor
  @Test func theSamePictureFollowsItsButtonsAppearanceWhenTheMenuBarChangesWhileTheAppRuns() throws {
    let button = NSStatusBarButton(frame: CGRect(x: 0, y: 0, width: 40, height: 24))
    let painter = MenuBarItemPainter(button: button)
    painter.show(fractions: Rig.fractions)
    painter.setPressed(true)
    let picture = try #require(button.image)

    // The names macOS gives a menu bar's appearance, and back again to the first.
    let turns: [(NSAppearance.Name, dark: Bool)] = [
      (.darkAqua, true), (.aqua, false), (.vibrantDark, true), (.vibrantLight, false),
      (.accessibilityHighContrastDarkAqua, true), (.accessibilityHighContrastAqua, false), (.darkAqua, true),
    ]
    for (name, dark) in turns {
      button.appearance = try #require(NSAppearance(named: name))
      for scale in [1, 2] {
        let seen = try drawn(by: button, scale: scale)
        let gauge = Int((seen.gauge.redComponent * 255).rounded())
        #expect(dark ? gauge >= 240 : gauge <= 30, "on \(name.rawValue) at \(scale)x the gauge is drawn at \(gauge) of 255")
        #expect(seen.gauge.alphaComponent == 1, "on \(name.rawValue) at \(scale)x the gauge is drawn at \(seen.gauge.alphaComponent)")
        #expect([seen.box.redComponent, seen.box.greenComponent, seen.box.blueComponent].allSatisfy { $0 > 0.99 }, "on \(name.rawValue) at \(scale)x the box is not white: \(seen.box)")
        #expect(abs(seen.box.alphaComponent - 0.28) < 0.005, "on \(name.rawValue) at \(scale)x the box is drawn at \(seen.box.alphaComponent)")
      }
    }
    #expect(button.image === picture, "the button was handed another picture for the change")
  }

  @MainActor
  @Test func theBoxIsDrawnBehindTheGaugesAndChangesNothingOfThem() throws {
    let rig = Rig()
    let driver = rig.launch()
    let open = try #require(rig.button.image)
    rig.pressItem(driver)
    let closed = try #require(rig.button.image)
    for bar in DesignBar.allCases {
      let appearance = try #require(bar.appearance)
      let boxed = try Picture.draw(open, in: appearance), bare = try Picture.draw(closed, in: appearance)
      #expect(boxed.pixelsDiffering(from: bare) > 1000, "on a \(bar) menu bar the picture with the list open has no box to be behind anything")
      var solid = 0
      for y in 0..<bare.height {
        for x in 0..<bare.width {
          let one = bare.rgba(x, y), other = boxed.rgba(x, y)
          // Whatever the gauges draw at full strength is the same pixel with the box behind it.
          if one[3] == 255 || other[3] == 255 {
            solid += 1
            #expect(one == other, "on a \(bar) menu bar the pixel at \(x), \(y) is \(one) at rest and \(other) in the box")
          }
          // The box only ever adds: nothing is drawn fainter for it.
          #expect(other[3] >= one[3])
        }
      }
      #expect(solid > 200, "only \(solid) pixels of the gauges are drawn at full strength")
    }
  }

  // The first of the three figures is the top gauge, whichever way up the picture is drawn.
  @MainActor
  @Test func theFirstGaugeIsTheTopOne() throws {
    let dark = try #require(DesignBar.dark.appearance)
    let picture = try Picture.draw(menuBarImage(MenuBarItemPicture(fractions: [1, 0, 0], pressed: false, marked: false)), in: dark)
    try #require(picture.height == 20 * Picture.scale, "the picture is \(picture.height) pixels tall")
    let across = picture.width / 2
    // The gauges are three points tall, two apart, and start three and a half points down.
    #expect(picture.rgba(across, 5 * Picture.scale)[3] == 255, "the top gauge is not the full one")
    #expect(picture.rgba(across, 15 * Picture.scale)[3] < 255, "the bottom gauge is drawn full")
  }

  // MARK: the painter

  @MainActor
  @Test func theItemHasAPictureAtItsSizeFromTheMomentItsPainterIsMade() throws {
    let button = FakeButton()
    let painter = MenuBarItemPainter(button: button)
    #expect(try #require(button.image).size == CGSize(width: 34, height: 20))
    #expect(painter.shown == MenuBarItemPicture(fractions: [0, 0, 0], pressed: false, marked: false))
    #expect(!painter.looksPressed)
  }

  // The list is drawn again every second, and the item's button is not handed a picture each time.
  @MainActor
  @Test func theButtonIsHandedANewPictureOnlyWhenWhatItShowsChanges() {
    let button = FakeButton()
    let painter = MenuBarItemPainter(button: button)
    #expect(button.handed == 1)
    painter.show(fractions: [1, 0.17, 0])
    painter.show(fractions: [1, 0.17, 0])
    painter.setPressed(false)
    #expect(button.handed == 2)
    painter.setPressed(true)
    painter.setPressed(true)
    painter.show(fractions: [1, 0.17, 0])
    #expect(button.handed == 3)
    #expect(painter.shown == MenuBarItemPicture(fractions: [1, 0.17, 0], pressed: true, marked: false))
    painter.show(fractions: [1, 0.18, 0])
    #expect(button.handed == 4)
    #expect(painter.looksPressed, "new figures took the item out of its box")
  }

  // A figure outside 0 to 1 is drawn as an empty or a full gauge, never past the gauge's ends.
  @MainActor
  @Test func aFigureOutsideItsRangeIsDrawnInsideTheGauge() throws {
    let dark = try #require(DesignBar.dark.appearance)
    func drawn(_ fractions: [Double]) throws -> Picture { try Picture.draw(menuBarImage(MenuBarItemPicture(fractions: fractions, pressed: false, marked: false)), in: dark) }
    #expect(try drawn([7, -3, .nan]).pixelsDiffering(from: try drawn([1, 0, 0])) == 0)
  }
}

/// A pause that records what it was asked for and throws on the call numbered `stopAfter`.
actor Pauses {
  let stopAfter: Int
  private(set) var asked: [Duration] = []

  init(stopAfter: Int) {
    self.stopAfter = stopAfter
  }

  func pause(_ interval: Duration) throws {
    asked.append(interval)
    if asked.count >= stopAfter { throw MenuBarItemTests.Stopped() }
  }
}
