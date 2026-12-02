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

  /// The smallest box holding every pixel of a region that `marked` accepts: its first and last
  /// column and row, or nil when it accepts none.
  func box(columns: Range<Int>, rows: Range<Int>, where marked: ([UInt8]) -> Bool) -> (left: Int, top: Int, right: Int, bottom: Int)? {
    var found: (left: Int, top: Int, right: Int, bottom: Int)?
    for y in rows.clamped(to: 0..<height) {
      for x in columns.clamped(to: 0..<width) where marked(color(x, y)) {
        found = found.map { (min($0.left, x), min($0.top, y), max($0.right, x), max($0.bottom, y)) } ?? (x, y, x, y)
      }
    }
    return found
  }

  /// Whether two pixels are drawn differently. An early draw in a process can come out a color level
  /// off a later draw of the same view, so a few levels apart is the same pixel.
  static func drawnDifferently(_ one: [UInt8], _ other: [UInt8]) -> Bool {
    zip(one, other).contains { abs(Int($0) - Int($1)) > 4 }
  }

  /// How many pixels are drawn differently from another picture over the same region of both.
  func pixelsDiffering(from other: Picture, columns: Range<Int>, rows: Range<Int>) -> Int {
    guard width == other.width, height == other.height else { return width * height }
    var count = 0
    for y in rows.clamped(to: 0..<height) {
      for x in columns.clamped(to: 0..<width) where Self.drawnDifferently(color(x, y), other.color(x, y)) { count += 1 }
    }
    return count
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

  // The design's list starts 32 down its frame and its heading line is as tall as the pin, 20, so
  // its first row's line is at 72 under a heading with column labels, and at 71 under a heading alone.
  @Test(arguments: scales)
  func theLineUnderTheHeadingIsWhereTheSettledDesignDrawsIt(scale: Int) throws {
    // A column in the gap between the names and the first gauge, which only lines cross.
    let gap = 230 * scale
    let labeled = try list(fixture.listModel("normal"), scale: scale).marks(downColumn: gap, from: 2 * scale)
    #expect(labeled.first == 40 * scale, "under a heading with column labels the first line is \(labeled.first ?? -1) pixels down at \(scale)x")
    let alone = try list(bare(body: .skeleton(rows: 1, foot: "")), scale: scale).marks(downColumn: gap, from: 2 * scale)
    #expect(alone.first == 39 * scale, "under a heading alone the first line is \(alone.first ?? -1) pixels down at \(scale)x")
    #expect(ListMetrics.firstLine(columnLabels: true) == 40)
    #expect(ListMetrics.firstLine(columnLabels: false) == 39)
  }

  // MARK: the pin

  private static let pinLeft = 470 - 17 - 24
  private static let pinTop = 13

  /// The list drawn twice, with its pin on and with it off.
  private func pinPictures(_ model: ListModel, theme: Theme, scale: Int) throws -> (on: Picture, off: Picture) {
    (try Picture.draw(FullListView(model: model, theme: theme, pinned: true), scale: scale),
     try Picture.draw(FullListView(model: model, theme: theme, pinned: false), scale: scale))
  }

  // The design's pin is a box 24 by 20 whose right edge is the heading line's right end, 17 inside
  // the list's edge, and whose top is the heading line's top, 13 under the list's. On, the box is
  // filled, under its edge as a browser fills it; off, it is not: so the two pictures differ over
  // the whole box and nowhere else.
  @Test(arguments: ["normal", "loading", "empty"], scales)
  func thePinIsABox24By20AtTheEndOfTheHeadingLineOfEveryList(scenario: String, scale: Int) throws {
    for theme in Theme.allCases {
      let drawn = try pinPictures(fixture.listModel(scenario), theme: theme, scale: scale)
      #expect(drawn.on.width == 470 * scale)
      #expect(drawn.on.height == drawn.off.height)
      let differs = try #require(differing(drawn.on, drawn.off), "\(scenario) \(theme): the pin on and off are drawn the same at \(scale)x")
      let left = Self.pinLeft * scale, top = Self.pinTop * scale
      #expect(differs.left == left, "\(scenario) \(theme): the box starts \(differs.left) across at \(scale)x")
      #expect(differs.right == left + 24 * scale - 1, "\(scenario) \(theme): the box ends \(differs.right) across at \(scale)x")
      #expect(differs.top == top, "\(scenario) \(theme): the box starts \(differs.top) down at \(scale)x")
      #expect(differs.bottom == top + 20 * scale - 1, "\(scenario) \(theme): the box ends \(differs.bottom) down at \(scale)x")
      // The box has its edge on and off, and nothing of the pin is drawn past the box.
      let background = drawn.on.color(4 * scale, 20 * scale)
      for picture in [drawn.on, drawn.off] {
        for (x, y) in [(left, top + 10 * scale), (left + 24 * scale - 1, top + 10 * scale), (left + 12 * scale, top), (left + 12 * scale, top + 20 * scale - 1)] {
          #expect(Picture.drawnDifferently(picture.color(x, y), background), "\(scenario) \(theme): no edge at \(x), \(y) at \(scale)x")
        }
        #expect(!Picture.drawnDifferently(picture.color(left - 1, top + 10 * scale), background), "\(scenario) \(theme): something is drawn just left of the pin at \(scale)x")
        #expect(!Picture.drawnDifferently(picture.color(left + 24 * scale, top + 10 * scale), background), "\(scenario) \(theme): something is drawn just right of the pin at \(scale)x")
      }
    }
  }

  /// The smallest box holding every pixel two pictures of one size draw differently.
  private func differing(_ one: Picture, _ other: Picture) -> (left: Int, top: Int, right: Int, bottom: Int)? {
    guard one.width == other.width, one.height == other.height else { return nil }
    var found: (left: Int, top: Int, right: Int, bottom: Int)?
    for y in 0..<one.height {
      for x in 0..<one.width where Picture.drawnDifferently(one.color(x, y), other.color(x, y)) {
        found = found.map { (min($0.left, x), min($0.top, y), max($0.right, x), max($0.bottom, y)) } ?? (x, y, x, y)
      }
    }
    return found
  }

  // On, the pin is solid in the accent blue; off, it is a thin outline in the quiet control gray,
  // so the two differ in shape as well as in color. The colors are the design's, read from the
  // middle of the pin's own drawing, 14 by 14, 5 in from the box's left and 3 under its top.
  @Test(arguments: Theme.allCases)
  func thePinIsSolidBlueWhenOnAndAGrayOutlineWhenOff(theme: Theme) throws {
    let scale = 2
    let drawn = try pinPictures(fixture.listModel("normal"), theme: theme, scale: scale)
    let columns = ((Self.pinLeft + 5) * scale)..<((Self.pinLeft + 19) * scale), rows = ((Self.pinTop + 3) * scale)..<((Self.pinTop + 17) * scale)
    let blue: [UInt8] = theme == .dark ? [64, 156, 255] : [10, 98, 201]
    let gray: [UInt8] = theme == .dark ? [180, 180, 186] : [92, 92, 98]
    func count(_ picture: Picture, _ want: [UInt8]) -> Int {
      var found = 0
      for y in rows { for x in columns where !Picture.drawnDifferently(picture.color(x, y), want) { found += 1 } }
      return found
    }
    let solid = count(drawn.on, blue), outline = count(drawn.off, gray)
    #expect(solid > 60, "\(theme): only \(solid) pixels of the pin on are its blue")
    #expect(count(drawn.off, blue) == 0, "\(theme): the pin off has blue in it")
    #expect(count(drawn.on, gray) == 0, "\(theme): the pin on has the outline's gray in it")
    #expect(outline > 8 && outline < solid, "\(theme): \(outline) pixels of the pin off are its gray, against \(solid) of the solid pin")
    // The drawing stays inside its 14 by 14.
    let inked = try #require(drawn.on.box(columns: (Self.pinLeft * scale)..<((Self.pinLeft + 24) * scale), rows: (Self.pinTop * scale)..<((Self.pinTop + 20) * scale)) { !Picture.drawnDifferently($0, blue) })
    #expect(inked.left >= columns.lowerBound && inked.right < columns.upperBound && inked.top >= rows.lowerBound && inked.bottom < rows.upperBound)
  }

  // With no button column the pin lies over the end of the Fable column, so that label ends 30
  // before its gauges and 6 before the pin, and 5 hr and Week still end where their gauges end.
  @Test(arguments: scales)
  func theFableLabelEndsBeforeThePinAndTheOtherLabelsEndWhereTheirGaugesDo(scale: Int) throws {
    let picture = try list(fixture.listModel("normal"), scale: scale)
    let rows = (Self.pinTop * scale)..<((Self.pinTop + 14) * scale)
    // Each label's letters, looked for across its own column of gauges; the pin's box is left out.
    func letters(endingAt right: Int) throws -> Int {
      let columns = ((right - 66) * scale)..<(min(right, Self.pinLeft) * scale)
      return try #require(picture.box(columns: columns, rows: rows) { $0[0] > 120 }, "no label was drawn before \(right) at \(scale)x").right
    }
    let fable = Double(try letters(endingAt: 453) + 1) / Double(scale)
    #expect(fable <= 423 && fable >= 420, "the Fable label ends \(fable) across at \(scale)x, and the design's ends 423, 30 before its gauges and 6 before the pin")
    for right in [301, 377] {
      let ends = Double(try letters(endingAt: right) + 1) / Double(scale)
      #expect(ends <= Double(right) && ends >= Double(right) - 3, "the label over the gauges ending \(right) ends \(ends) across at \(scale)x")
    }
  }

  /// Where the box under the heading starts under the list's top edge and how tall it is drawn, in
  /// points, read from its own edge and from where the first row's line lands.
  private func box(_ model: ListModel, scale: Int) throws -> (top: Double, height: Double) {
    // A column inside the box's padding, left of its words and of the first row's name, read from
    // just under the heading's words.
    let marks = try list(model, scale: scale).marks(downColumn: 22 * scale, from: 28 * scale)
    // The box's top edge, its bottom edge, then the line of the row under it.
    let top = try #require(marks.first)
    let line = try #require(marks.dropFirst(2).first, "no row line was found under the box")
    return (Double(top) / Double(scale), Double(line - top) / Double(scale) - Double(ListMetrics.boxGap))
  }

  // The design's box is a point of edge and 7 of padding above and below its words, whose lines are
  // 16.8 apart (12 point text at 1.4): 32.8 tall with one line, 66.4 with three. The app's box is held
  // to within half a point of that, the nearest a picture at one pixel a point can show, so the row
  // under a box starts where the design's does. Both of the design's boxes start where a first row
  // would, 72 down the frame, and take three lines.
  @Test(arguments: scales)
  func aProblemBoxIsTheHeightTheSettledDesignGivesThatManyLines(scale: Int) throws {
    let rows = try fixture.listModel("noreader").body
    let oneLine = try box(bare(body: rows, box: ProblemBox(title: "Short.", body: "One line.")), scale: scale)
    #expect(abs(oneLine.height - 32.8) <= 0.5, "a one line box is \(oneLine.height) tall at \(scale)x, and the design's is 32.8")
    for scenario in ["noreader", "stopped"] {
      let drawn = try box(fixture.listModel(scenario), scale: scale)
      #expect(drawn.top == 40, "\(scenario): the box starts \(drawn.top) under the list's top edge at \(scale)x")
      let lines = ((drawn.height - 16) / 16.8).rounded()
      #expect(lines == 3, "\(scenario): the box takes \(Int(lines)) lines at \(scale)x, and the design's takes 3")
      #expect(abs(drawn.height - 66.39) <= 0.5, "\(scenario): the box is \(drawn.height) tall at \(scale)x, and the design's is 66.39")
    }
  }

  /// The line a region's letters stand on, in points down the picture: the row under the last one
  /// that holds a letter's full ink. The words drawn there must hang nothing under their line.
  private func standsOn(_ picture: Picture, columns: Range<Int>, rows: Range<Int>, scale: Int) throws -> Double {
    let ink = try #require(picture.box(columns: columns, rows: rows) { $0[0] > 120 }, "no letters were drawn at \(scale)x")
    return Double(ink.bottom + 1) / Double(scale)
  }

  // Read from the design drawn at eight pixels a point: the three lines of a box's words stand 20,
  // 37 and 54 points under the box's top edge.
  @Test(arguments: scales)
  func aBoxsWordsStandOnTheLineTheSettledDesignSetsThemOn(scale: Int) throws {
    let model = bare(body: .nothing, box: ProblemBox(title: "HALT.", body: "ONE LINE"))
    let top = Int(ListMetrics.firstLine(columnLabels: false))
    // Inside the box's edge and above its lower edge, which is as red as its first words.
    let line = try standsOn(list(model, scale: scale), columns: (28 * scale)..<(440 * scale), rows: ((top + 2) * scale)..<((top + 30) * scale), scale: scale)
    #expect(line - Double(top) == 20, "the box's first line stands \(line - Double(top)) under its top edge at \(scale)x, and the design's 20")
  }

  // Read the same way: the heading's letters stand 24 points under the list's top edge, a name's 23
  // under its row's line, and the words after a name stand on the name's line.
  @Test(arguments: scales)
  func theHeadingAndANameAndItsWordsStandOnTheLinesTheSettledDesignSetsThemOn(scale: Int) throws {
    let gauges: [AccountLimitsCore.Gauge] = [.noFigure, .noFigure, .noFigure]
    let picture = try list(oneRow(RowModel(id: "0", name: "Studio", inUse: false, stale: false, words: .lastSeen("Nov 20"), gauges: gauges)), scale: scale)
    let under = Double(ListMetrics.firstLine(columnLabels: true))
    // The column labels, 5 hr, Week and Fable, hang nothing under their line; the heading's comma does.
    // The band stops before the pin, whose box is taller than the labels.
    let heading = try standsOn(picture, columns: ((17 + 218) * scale)..<(Self.pinLeft * scale), rows: (4 * scale)..<(Int(under) * scale), scale: scale)
    #expect(heading == 24, "the heading stands \(heading) under the list's top edge at \(scale)x, and the design's 24")
    let name = try standsOn(picture, columns: (17 * scale)..<((17 + 44) * scale), rows: rowBand(scale: scale), scale: scale) - under
    #expect(name == 23, "the name stands \(name) under its row's line at \(scale)x, and the design's 23")
    // The words are grey, lighter than the list and darker than the name.
    let words = try #require(picture.box(columns: ((17 + 48) * scale)..<((17 + 208) * scale), rows: rowBand(scale: scale)) { $0[0] > 90 })
    #expect(Double(words.bottom + 1) / Double(scale) - under == name, "the words stand \(Double(words.bottom + 1) / Double(scale) - under) under the row's line at \(scale)x, and the name \(name)")
  }

  private func oneRow(_ row: RowModel) -> ListModel {
    ListModel(heading: ListWords.heading, columns: limitColumns.map(\.label), box: nil, body: .rows([row]), footNote: nil, menuBar: [0, 0, 0])
  }

  /// The rows of pixels of a list's one row, under its line.
  private func rowBand(scale: Int) -> Range<Int> {
    let line = Int(ListMetrics.firstLine(columnLabels: true))
    return ((line + 1) * scale)..<((line + 36) * scale)
  }

  // Each text's box is its letters' width rounded up to a whole point, so the design's longest line,
  // user4@example.com as of 1:14 PM, whose letters take the whole 208 points of the name column, asks
  // for 209. The design shows the name whole.
  @Test(arguments: scales)
  func theSettledDesignsLongestNameIsShownWholeBesideItsWords(scale: Int) throws {
    guard case .rows(let rows) = try fixture.listModel("stopped").body else {
      Issue.record("the stopped scenario has no rows")
      return
    }
    let longest = try #require(rows.max { $0.name.count + $0.words.text.count < $1.name.count + $1.words.text.count })
    #expect(longest.name == "user4@example.com" && longest.words.text == "as of 1:14 PM")
    let alone = RowModel(id: longest.id, name: longest.name, inUse: longest.inUse, stale: longest.stale, words: .nothing, gauges: longest.gauges)
    let beside = try list(oneRow(longest), scale: scale)
    let whole = try list(oneRow(alone), scale: scale)
    // The name's letters end within 133 points of the column's left edge, and its words start after them.
    let name = (17 * scale)..<((17 + 133) * scale)
    let differing = beside.pixelsDiffering(from: whole, columns: name, rows: rowBand(scale: scale))
    #expect(differing == 0, "beside its words the name differs from the name alone in \(differing) pixels at \(scale)x, so it is cut")
    // The comparison can see a cut: a name a few letters wider is cut beside the same words.
    let longer = RowModel(id: longest.id, name: "Studio and Personal too", inUse: false, stale: false, words: longest.words, gauges: longest.gauges)
    let longerAlone = RowModel(id: longest.id, name: longer.name, inUse: false, stale: false, words: .nothing, gauges: longest.gauges)
    let cut = try list(oneRow(longer), scale: scale).pixelsDiffering(from: list(oneRow(longerAlone), scale: scale), columns: name, rows: rowBand(scale: scale))
    #expect(cut > 0, "a longer name beside the same words is drawn the same as alone at \(scale)x")
  }

  // The point a name's line may take past its column comes out of the 10 point gap before the first
  // gauge. A name too long for the column is still cut inside it, and its words stay whole.
  @Test(arguments: scales)
  func aNameTooLongForItsColumnIsCutBeforeTheGaugesAndItsWordsStayWhole(scale: Int) throws {
    let gauges: [AccountLimitsCore.Gauge] = [.figure(text: "31", fraction: 0.31, level: .ok), .figure(text: "48", fraction: 0.48, level: .ok), .noFigure]
    func row(_ name: String, _ words: RowWords) -> RowModel {
      RowModel(id: "0", name: name, inUse: false, stale: false, words: words, gauges: gauges)
    }
    let long = try list(oneRow(row("An account name too long for its column to hold", .asOf("1:14 PM"))), scale: scale)
    let short = try list(oneRow(row("Side", .asOf("1:14 PM"))), scale: scale)
    let band = rowBand(scale: scale)
    // From 2 points past the name column's end to the list's right edge: the gap, then the gauges.
    let pastColumn = ((17 + 208 + 2) * scale)..<(470 * scale)
    let reached = long.pixelsDiffering(from: short, columns: pastColumn, rows: band)
    #expect(reached == 0, "a long name's row differs from a short name's in \(reached) pixels past its column at \(scale)x")
    // The words are the last thing on the name's line. Read back from where they end, the 64 points
    // before it are the same pixels after a cut name as after a short one.
    let line = (17 * scale)..<((17 + 208 + 2) * scale)
    func wordsEnd(_ picture: Picture) throws -> Int {
      try #require(picture.box(columns: line, rows: band) { $0[0] > 60 }).right
    }
    let afterLong = try wordsEnd(long)
    let afterShort = try wordsEnd(short)
    var differing = 0
    for y in band {
      for back in 0..<(64 * scale) where Picture.drawnDifferently(long.color(afterLong - back, y), short.color(afterShort - back, y)) { differing += 1 }
    }
    #expect(differing == 0, "the words after a cut name differ from the same words after a short name in \(differing) pixels at \(scale)x")
    // And the long name takes the room it has: its line ends further in than the short name's.
    #expect(afterLong > afterShort, "a long name's line ends \(afterLong) pixels in at \(scale)x, and a short name's \(afterShort)")
    // A cut name gives up whole letters, so its line ends within a letter or so of the column's end.
    #expect(Double(afterLong) / Double(scale) > 17 + 190, "a cut name's line ends \(Double(afterLong) / Double(scale)) points in at \(scale)x, well short of its column's end")
  }

  // The design draws the current account's dot as a letter of the system font: a disc 6.5 points
  // across in a box 7.75 wide, its middle 3.8 in from the names' left edge and 20.1 under the row's
  // line, so the name after it starts 13.75 in. The app keeps whole points: 7 across in a box of 8.
  @Test(arguments: scales)
  func theCurrentAccountsDotIsTheSettledDesignsSizeAndPlace(scale: Int) throws {
    let gauges: [AccountLimitsCore.Gauge] = [.noFigure, .noFigure, .noFigure]
    let current = try list(oneRow(RowModel(id: "0", name: "Work", inUse: true, stale: false, words: .current, gauges: gauges)), scale: scale)
    let other = try list(oneRow(RowModel(id: "0", name: "Work", inUse: false, stale: false, words: .current, gauges: gauges)), scale: scale)
    let band = rowBand(scale: scale)
    let names = (17 * scale)..<((17 + 208) * scale)
    // More than half covered by the dot's blue, which nothing else in a row's name line is.
    let dot = try #require(
      current.box(columns: names, rows: band) { Int($0[2]) - Int($0[0]) > 96 }, "no dot was drawn at \(scale)x")
    let across = Double(dot.right - dot.left + 1) / Double(scale)
    let tall = Double(dot.bottom - dot.top + 1) / Double(scale)
    #expect(across == 7 && tall == 7, "the dot is \(across) by \(tall) points at \(scale)x, and the design's is 6.5 across")
    let pixels = Double(scale)
    let middleIn: Double = Double(dot.left + dot.right + 1) / 2 / pixels - 17
    let middleDown: Double = Double(dot.top + dot.bottom + 1) / 2 / pixels - Double(ListMetrics.firstLine(columnLabels: true))
    #expect(abs(middleIn - 3.77) <= 0.5, "the dot's middle is \(middleIn) in from the names' edge at \(scale)x, and the design's is 3.77")
    #expect(abs(middleDown - 20.14) <= 0.5, "the dot's middle is \(middleDown) under the row's line at \(scale)x, and the design's is 20.14")
    // The name's letters are light on the list's dark background, and the dot is not.
    func nameStart(_ picture: Picture) throws -> Int {
      try #require(picture.box(columns: names, rows: band) { $0[0] > 120 }).left
    }
    let moved = Double(try nameStart(current) - nameStart(other)) / Double(scale)
    #expect(moved == 14, "the dot moves the name \(moved) points in at \(scale)x, and the design's moves it 13.75")
  }

  // Read from the design: the empty list's title, then a sentence of 11 point words in lines 15.4
  // apart. Under a heading line as tall as the pin, the sentence's two lines of letters stand 78 and
  // 93 points under the list's top edge, and the two lines are 30.78 tall, so what comes under an
  // empty list starts 102.78 under the top.
  @Test(arguments: scales)
  func theEmptyListsSentenceStandsOnTheSettledDesignsLinesAndIsItsHeight(scale: Int) throws {
    // Words that hang nothing under their line, and a foot note, whose line shows where the sentence ends.
    let model = ListModel(
      heading: ListWords.headingAlone, columns: [], box: nil, body: .empty(title: "NONE", text: "HALT\nHALT"), footNote: "NOTE", menuBar: [0, 0, 0])
    let picture = try list(model, scale: scale)
    let words = (17 * scale)..<(300 * scale)
    let first = try standsOn(picture, columns: words, rows: (65 * scale)..<(81 * scale), scale: scale)
    let second = try standsOn(picture, columns: words, rows: (82 * scale)..<(98 * scale), scale: scale)
    #expect(first == 78, "the sentence's first line stands \(first) under the list's top edge at \(scale)x, and the design's 78")
    #expect(second == 93, "the sentence's second line stands \(second) under the list's top edge at \(scale)x, and the design's 93")
    // A column right of every word, which only the foot note's line crosses.
    let line = try #require(picture.marks(downColumn: 400 * scale, from: 2 * scale).first, "no line was drawn under the empty list at \(scale)x")
    let under = Double(line) / Double(scale)
    #expect(abs(under - 102.78) <= 0.5, "what is under the empty list starts \(under) under the list's top edge at \(scale)x, and the design's 102.78")
  }

  /// Text sizes and line heights the design uses, with where its browser stands each line of letters
  /// under the top of the words: read from the empty list's sentence and from a problem box's words.
  /// The browser stands every line on a whole point, at one pixel a point and at eight.
  nonisolated static let settledLines: [(size: Double, lineHeight: Double, standOn: [Double])] = [
    (11, 15.4, [12, 27]), (12, 16.8, [12, 29, 46]),
  ]

  @Test(arguments: settledLines)
  func linesOfWordsStandOnTheSettledDesignsPointsAndTakeItsLineHeight(size: Double, lineHeight: Double, standOn: [Double]) throws {
    // The line the font takes by itself, as SwiftUI draws it.
    let natural = Double(try Picture.draw(Text("Hg").font(.system(size: size)), scale: 1).height)
    let leading = ListMetrics.leading(lineHeight: lineHeight, fontSize: size)
    #expect(natural > size && natural < lineHeight)
    // However many lines the words take, they are given that many settled lines.
    for lines in 1...4 {
      let words = Text(Array(repeating: "Hg", count: lines).joined(separator: "\n")).font(.system(size: size)).lineSpacing(leading.between)
      let drawn = try Picture.draw(SettledLines(lineHeight: lineHeight, leading: leading) { words }, scale: 10)
      #expect(abs(Double(drawn.height) / 10 - lineHeight * Double(lines)) <= 0.1, "\(lines) lines of \(size) point text are \(Double(drawn.height) / 10) tall")
    }
    // Each line of letters stands on the point the design's browser stands it on, on either screen.
    for scale in Self.scales {
      let words = Text(Array(repeating: "HE", count: standOn.count).joined(separator: "\n")).font(.system(size: size)).lineSpacing(leading.between)
      let drawn = try Picture.draw(
        SettledLines(lineHeight: lineHeight, leading: leading) { words.foregroundStyle(.white) }.background(.black), scale: scale)
      for (index, wanted) in standOn.enumerated() {
        let rows = Int(lineHeight * Double(index) * Double(scale))..<Int(lineHeight * Double(index + 1) * Double(scale))
        let line = try standsOn(drawn, columns: 0..<drawn.width, rows: rows, scale: scale)
        #expect(line == wanted, "line \(index + 1) of \(size) point text stands \(line) under the top of its words at \(scale)x, and the design's \(wanted)")
      }
    }
  }

  @Test func aLineHeightTheFontAlreadyFillsAddsNoSpaceAndNeverTakesAny() throws {
    #expect(ListMetrics.leading(lineHeight: 4, fontSize: 12) == .none)
    #expect(ListMetrics.leading(lineHeight: 0, fontSize: 0) == .none)
    // A line only a little taller than the font's own never gets less than nothing above it or
    // between its lines, and its words are still given that line height.
    let tight = ListMetrics.leading(lineHeight: 15.2, fontSize: 12)
    #expect(tight.above == 0 && tight.between == 0, "\(tight)")
    let two = Text("Hg\nHg").font(.system(size: 12)).lineSpacing(tight.between)
    let tall = Double(try Picture.draw(SettledLines(lineHeight: 15.2, leading: tight) { two }, scale: 10).height) / 10
    #expect(abs(tall - 30.4) <= 0.1, "two lines in settled lines of 15.2 are \(tall) tall")
    // With no space to add, the words keep the height they have by themselves.
    let own = try Picture.draw(Text("Hg\nHg").font(.system(size: 12)), scale: 1).height
    let kept = try Picture.draw(SettledLines(lineHeight: 4, leading: .none) { Text("Hg\nHg").font(.system(size: 12)) }, scale: 1).height
    #expect(kept == own && own > 8, "two lines are \(own) tall alone and \(kept) in settled lines of 4")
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

  /// A list's rows with where each row's line is drawn, in pixels down the picture, read from the
  /// gap between the names and the first gauge, which only lines cross.
  private func rowLines(_ model: ListModel, in picture: Picture, scale: Int) throws -> [(row: RowModel, line: Int)] {
    guard case .rows(let rows) = model.body else { Issue.record("the list holds no rows"); return [] }
    let lines = picture.marks(downColumn: 230 * scale, from: 2 * scale)
    try #require(lines.count >= rows.count, "\(lines.count) lines were found for \(rows.count) rows at \(scale)x")
    return Array(zip(rows, lines))
  }

  /// The same list with no row carrying the reset time.
  private func withNoResetTime(_ model: ListModel) -> ListModel {
    guard case .rows(let rows) = model.body else { return model }
    let plain = rows.map { RowModel(id: $0.id, name: $0.name, inUse: $0.inUse, stale: $0.stale, words: $0.words, gauges: $0.gauges) }
    return ListModel(heading: model.heading, columns: model.columns, box: model.box, body: .rows(plain), footNote: model.footNote, menuBar: model.menuBar)
  }

  // Read from the design's own pictures of the list at one pixel a point (frames f5 and f21): each
  // row's line is 36 under the line before it, but for the one row carrying the reset time, whose
  // next line is 48 under its own. With no row carrying the time every row is 36.
  @Test(arguments: scales)
  func theRowCarryingTheResetTimeIs48TallAndEveryOtherRowIs36(scale: Int) throws {
    for scenario in ["normal", "otherday"] {
      let model = try fixture.listModel(scenario)
      let rows = try rowLines(model, in: list(model, scale: scale), scale: scale)
      #expect(rows.filter { $0.row.reset != nil }.count == 1, "\(scenario) has \(rows.filter { $0.row.reset != nil }.count) rows carrying the time")
      let apart = zip(rows, rows.dropFirst()).map { ($0.row.name, Double($1.line - $0.line) / Double(scale)) }
      let want = rows.dropLast().map { ($0.row.name, $0.row.reset == nil ? 36.0 : 48.0) }
      #expect(apart.map(\.0) == want.map(\.0) && apart.map(\.1) == want.map(\.1), "\(scenario) at \(scale)x: the rows are \(apart), and the design's \(want)")
      #expect(want.map(\.1).contains(48), "\(scenario): the row carrying the time is the last, so its height is not read here")

      let plain = withNoResetTime(model)
      let even = try rowLines(plain, in: list(plain, scale: scale), scale: scale)
      #expect(zip(even, even.dropFirst()).allSatisfy { $1.line - $0.line == 36 * scale }, "\(scenario) at \(scale)x with no time: the rows are not all 36")
    }
    #expect(ListMetrics.rowHeight(carriesReset: true) == 48)
    #expect(ListMetrics.rowHeight(carriesReset: false) == 36)
  }

  // Read from the design's picture of f5 at one pixel a point: under Client's 5 hr bar the letters
  // of 4:10 PM stand 39 under the row's line (a point of line, 7, the 20 bar, and 11 more), are 8
  // tall, lie within half a point of the middle of the bar, and are the muted grey of the words
  // after a name. Nothing is drawn under any other bar.
  @Test(arguments: scales)
  func theResetTimeStandsUnderItsBarWhereTheSettledDesignDrawsIt(scale: Int) throws {
    let muted = Palette.of(.dark).words(.plain)
    let grey = [muted.red, muted.green, muted.blue].map { Int(($0 * 255).rounded()) }
    for scenario in ["normal", "otherday"] {
      let model = try fixture.listModel(scenario)
      let picture = try list(model, scale: scale)
      let rows = try rowLines(model, in: picture, scale: scale)
      let timed = try #require(rows.first { $0.row.reset != nil }, "\(scenario) has no row carrying the time")
      let reset = try #require(timed.row.reset)
      // Under the bars: from the bar's lower edge to the row's last pixel.
      let under = (timed.line + 28 * scale)..<(timed.line + 48 * scale)
      for column in limitColumns.indices {
        let left = 17 + 208 + 10 + column * 76
        let bar = (left * scale)..<((left + 66) * scale)
        // Anything lighter than the list under this bar, looked for a little past its sides too.
        let drawn = picture.box(columns: ((left - 5) * scale)..<((left + 71) * scale), rows: under) { $0[0] > 60 }
        guard column == reset.column else {
          #expect(drawn == nil, "\(scenario) at \(scale)x: something is drawn under the \(limitColumns[column].label) bar, which carries no time")
          continue
        }
        let all = try #require(drawn, "\(scenario) at \(scale)x: no time is drawn under the \(limitColumns[column].label) bar")
        #expect(bar.contains(all.left) && bar.contains(all.right), "\(scenario) at \(scale)x: the time runs from \(all.left) to \(all.right), past its bar \(bar)")
        let ink = try #require(picture.box(columns: bar, rows: under) { $0[0] > 120 })
        let stands = Double(ink.bottom + 1 - timed.line) / Double(scale)
        #expect(stands == 39, "\(scenario) at \(scale)x: the time stands \(stands) under its row's line, and the design's 39")
        let tall = Double(ink.bottom + 1 - ink.top) / Double(scale)
        #expect(abs(tall - 8) <= 0.5, "\(scenario) at \(scale)x: the time's letters are \(tall) tall, and the design's 8")
        let middle = Double(all.left + all.right + 1) / 2 / Double(scale)
        #expect(abs(middle - Double(left + 33)) <= 1, "\(scenario) at \(scale)x: the time's middle is at \(middle), and its bar's at \(left + 33)")
        // Its lightest pixel is the muted grey itself, and none is lighter, as the white of a name is.
        var lightest = [0, 0, 0]
        for y in under { for x in bar where Int(picture.color(x, y)[0]) > lightest[0] { lightest = picture.color(x, y).map(Int.init) } }
        #expect(zip(lightest, grey).allSatisfy { abs($0 - $1) <= 6 }, "\(scenario) at \(scale)x: the time's lightest pixel is \(lightest), and the muted grey \(grey)")
      }
    }
  }

  // The widest time a list can show is under its bar whole: the bar is 66 wide and the time is
  // never cut, wrapped or shrunk.
  @Test(arguments: scales)
  func theWidestResetTimeIsDrawnWholeUnderItsBar(scale: Int) throws {
    let gauges: [AccountLimitsCore.Gauge] = [.figure(text: "100", fraction: 1, level: .full), .figure(text: "100", fraction: 1, level: .full), .figure(text: "100", fraction: 1, level: .full)]
    func drawn(_ text: String, column: Int) throws -> (left: Int, top: Int, right: Int, bottom: Int) {
      let model = oneRow(RowModel(id: "0", name: "Work", inUse: false, stale: false, words: .nothing, gauges: gauges, reset: RowReset(column: column, text: text)))
      let line = Int(ListMetrics.firstLine(columnLabels: true))
      let left = 17 + 208 + 10 + column * 76
      return try #require(try list(model, scale: scale).box(columns: ((left - 20) * scale)..<((left + 86) * scale), rows: ((line + 28) * scale)..<((line + 48) * scale)) { $0[0] > 60 })
    }
    for column in limitColumns.indices {
      let left = 17 + 208 + 10 + column * 76
      let wide = try drawn("Wed 12 AM", column: column)
      #expect(wide.left >= left * scale && wide.right < (left + 66) * scale, "Wed 12 AM under bar \(column) runs from \(wide.left) to \(wide.right) at \(scale)x")
      // A shorter time is narrower, so the wide one was not shrunk to the short one's size or cut to it.
      let short = try drawn("4 PM", column: column)
      #expect(wide.right - wide.left > 2 * (short.right - short.left), "Wed 12 AM is \(wide.right - wide.left) wide and 4 PM \(short.right - short.left) at \(scale)x")
      #expect(wide.bottom - wide.top >= short.bottom - short.top, "the wide time's letters are shorter than the short one's at \(scale)x")
    }
  }

  // The design's clock is not set as preformatted text, so a browser shows one space between its
  // words however many the markup holds.
  @Test func theTestsMenuBarClockHasTheSingleSpacesABrowserShows() {
    #expect(!DesignFrameView.clock.contains("  "))
    #expect(DesignFrameView.clock == "Mon Nov 30 3:12 PM")
  }
}
