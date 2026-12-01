import AppKit
import SwiftUI
import Testing
@testable import AccountLimitsCore

// Where the list's parts sit, and how the test's own desktop is colored, read from drawn pictures and
// held to the numbers the settled design (docs/design/3978-account-limits-widget.html) gives when a
// browser lays it out. Each is drawn at one pixel a point, as the design match score draws it, and at
// two, as a Retina screen does.

extension Picture {
  func color(_ x: Int, _ y: Int) -> [UInt8] {
    let at = (y * width + x) * 4
    return Array(pixels[at..<(at + 3)])
  }

  /// Down one column, the first row of each stretch that is not the list's background.
  func marks(downColumn x: Int, from top: Int) -> [Int] {
    let background = color(x, top)
    var starts: [Int] = []
    var inside = false
    for y in top..<height {
      let marked = color(x, y) != background
      if marked && !inside { starts.append(y) }
      inside = marked
    }
    return starts
  }
}

@MainActor
@Suite struct ListGeometryTests {
  nonisolated static let scales = [1, 2]

  let fixture: DesignFixture

  init() throws {
    fixture = try DesignFixture.load()
  }

  private func list(_ model: ListModel, scale: Int) throws -> Picture {
    try Picture.draw(FullListView(model: model, theme: .dark), scale: scale)
  }

  private func bare(body: ListBody, box: ProblemBox? = nil) -> ListModel {
    ListModel(heading: ListWords.headingAlone, columns: [], box: box, body: body, footNote: nil, menuBar: [0, 0, 0])
  }

  // The design's list starts 32 down its frame and its first row's line is at 64 under a heading with
  // column labels, and at 63 under a heading alone.
  @Test(arguments: scales)
  func theLineUnderTheHeadingIsWhereTheSettledDesignDrawsIt(scale: Int) throws {
    // A column in the gap between the names and the first gauge, which only lines cross.
    let gap = 230 * scale
    let labeled = try list(fixture.listModel("normal"), scale: scale).marks(downColumn: gap, from: 2 * scale)
    #expect(labeled.first == 32 * scale, "under a heading with column labels the first line is \(labeled.first ?? -1) pixels down at \(scale)x")
    let alone = try list(bare(body: .skeleton(rows: 1, foot: "")), scale: scale).marks(downColumn: gap, from: 2 * scale)
    #expect(alone.first == 31 * scale, "under a heading alone the first line is \(alone.first ?? -1) pixels down at \(scale)x")
    #expect(ListMetrics.firstLine(columnLabels: true) == 32)
    #expect(ListMetrics.firstLine(columnLabels: false) == 31)
  }

  /// How tall the box under the heading is drawn, in points, read from where the first row's line lands.
  private func boxHeight(_ model: ListModel, scale: Int) throws -> Double {
    // A column inside the box's padding, left of its words and of the first row's name, read from
    // just under the heading's words.
    let under = Int(ListMetrics.firstLine(columnLabels: !model.columns.isEmpty)) - 3
    let marks = try list(model, scale: scale).marks(downColumn: 22 * scale, from: under * scale)
    // The box's top edge, its bottom edge, then the line of the row under it.
    let top = try #require(marks.first)
    let line = try #require(marks.dropFirst(2).first, "no row line was found under the box")
    return Double(line - top) / Double(scale) - Double(ListMetrics.boxGap)
  }

  // The design's box is a point of edge and 7 of padding above and below its words, whose lines are
  // 16.8 apart (12 point text at 1.4): 32.8 tall with one line, 66.4 with three. SwiftUI sets text in
  // whole points, so the app's box is held to within a point of that.
  @Test(arguments: scales)
  func aProblemBoxIsWithinAPointOfTheHeightTheSettledDesignGivesThatManyLines(scale: Int) throws {
    let rows = try fixture.listModel("noreader").body
    let oneLine = try boxHeight(bare(body: rows, box: ProblemBox(title: "Short.", body: "One line.")), scale: scale)
    #expect(abs(oneLine - 32.8) < 1, "a one line box is \(oneLine) tall at \(scale)x")
    for scenario in ["noreader", "stopped"] {
      let height = try boxHeight(fixture.listModel(scenario), scale: scale)
      let lines = ((height - 16) / 16.8).rounded()
      #expect(lines >= 2, "\(scenario) should take more than one line")
      #expect(abs(height - (16 + 16.8 * lines)) < 1, "\(scenario): a box of \(Int(lines)) lines is \(height) tall at \(scale)x")
    }
  }

  @Test(arguments: [(11.0, 15.4), (12.0, 16.8)])
  func linesAreSetApartByTheSpaceALineOfTheFontDoesNotAlreadyTake(size: Double, lineHeight: Double) throws {
    // The line the font takes by itself, as SwiftUI draws it.
    let natural = Double(try Picture.draw(Text("Hg").font(.system(size: size)), scale: 1).height)
    let leading = ListMetrics.leading(lineHeight: lineHeight, fontSize: size)
    #expect(natural > size && natural < lineHeight)
    #expect(abs(leading.between + natural - lineHeight) < 0.001, "a line of \(size) point text is \(natural) tall")
    #expect(abs(leading.outside * 2 - leading.between) < 0.001)
  }

  @Test func aLineHeightTheFontAlreadyFillsAddsNoSpaceAndNeverTakesAny() {
    #expect(ListMetrics.leading(lineHeight: 4, fontSize: 12) == ListMetrics.Leading(between: 0, outside: 0))
    #expect(ListMetrics.leading(lineHeight: 0, fontSize: 0) == ListMetrics.Leading(between: 0, outside: 0))
  }

  // The design's desktop is linear-gradient(160deg, #5a5d63, #3d4046 60%, #2f3136). These are its
  // colors as Chrome drew them on a frame 860 by 420, at points the list and its shadow never reach.
  static let desktop: [(x: Int, y: Int, color: [UInt8])] = [
    (10, 30, [87, 90, 96]), (850, 30, [67, 70, 76]), (10, 200, [76, 79, 85]), (850, 200, [57, 60, 66]),
    (120, 300, [67, 70, 76]), (800, 380, [50, 52, 57]), (10, 410, [62, 65, 71]), (850, 410, [47, 49, 54]),
  ]

  @Test func theTestsDesktopIsTheDesignsGradientWithinTheScoresTolerance() throws {
    let picture = try Picture.draw(DesignFrameView(fractions: [0, 0, 0], list: nil), scale: 1)
    #expect(picture.height == 420)
    for point in Self.desktop {
      let drawn = picture.color(point.x, point.y)
      let off = zip(drawn, point.color).map { abs(Int($0) - Int($1)) }.max() ?? 255
      // The score counts a pixel as matching when no channel is more than 8 away.
      #expect(off <= 8, "at \(point.x), \(point.y) the desktop is \(drawn), the design's is \(point.color)")
    }
  }

  @Test func aGradientsLineRunsAtTheAngleCSSGivesItAndReachesTheCorners() {
    // Straight down: top to bottom through the middle.
    let down = cssGradientLine(degrees: 180, size: CGSize(width: 860, height: 420))
    #expect(abs(down.start.x - 0.5) < 0.001 && abs(down.start.y) < 0.001)
    #expect(abs(down.end.x - 0.5) < 0.001 && abs(down.end.y - 1) < 0.001)
    // To the right: left to right through the middle.
    let right = cssGradientLine(degrees: 90, size: CGSize(width: 860, height: 420))
    #expect(abs(right.start.x) < 0.001 && abs(right.start.y - 0.5) < 0.001)
    #expect(abs(right.end.x - 1) < 0.001 && abs(right.end.y - 0.5) < 0.001)
    // 160 degrees leans a little right of straight down, and its line is longer than the box is tall.
    let leaning = cssGradientLine(degrees: 160, size: CGSize(width: 860, height: 420))
    #expect(leaning.end.x > 0.5 && leaning.end.y > 1 && leaning.start.x < 0.5 && leaning.start.y < 0)
    // A box with no size has no line to lean: the plain top to bottom one is given.
    let empty = cssGradientLine(degrees: 160, size: .zero)
    #expect(empty.start == .top && empty.end == .bottom)
  }

  // The design's clock is not set as preformatted text, so a browser shows one space between its
  // words however many the markup holds.
  @Test func theTestsMenuBarClockHasTheSingleSpacesABrowserShows() {
    #expect(!DesignFrameView.clock.contains("  "))
    #expect(DesignFrameView.clock == "Mon Nov 30 3:12 PM")
  }
}
