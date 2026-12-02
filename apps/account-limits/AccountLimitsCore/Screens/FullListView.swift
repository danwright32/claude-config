import SwiftUI

// The full list and the menu bar item's three gauges. These views draw a ListModel with a Palette
// and decide nothing: no word, level or color is chosen here.

extension RGBA {
  var color: Color { Color(.sRGB, red: red, green: green, blue: blue, opacity: alpha) }
}

/// The settled sizes, in points.
public enum ListMetrics {
  public static let width: CGFloat = 470
  static let gaugeWidth: CGFloat = 66
  static let gaugeHeight: CGFloat = 20
  /// The name's line, a point taller than a gauge, which sits at its top.
  static let nameHeight: CGFloat = 21
  /// The space above a name in its line, which sets the name's letters 23 points under the row's line.
  static let nameInset: CGFloat = 2
  static let columnGap: CGFloat = 10
  /// The space above and below what a row holds, under its line.
  static let rowPadding: CGFloat = 7
  /// The reset time under a bar: the space between the bar and its line of words, and that line.
  static let resetGap: CGFloat = 1
  static let resetLine: CGFloat = 11
  static let resetFontSize: CGFloat = 11
  /// The space between the bar and the top of the time's own line of text, which stands the
  /// time's letters 11 points under the bar: the system font's 11 point line is 14 tall with its
  /// letters standing 11 under its top.
  static let resetInset: CGFloat = 0

  /// What a row holds under its padding: the name's line, and under the one row carrying the reset
  /// time the line that time takes as well.
  static func rowContent(carriesReset: Bool) -> CGFloat {
    nameHeight + (carriesReset ? resetGap + resetLine : 0)
  }

  /// A row from its line to the next row's line.
  static func rowHeight(carriesReset: Bool) -> CGFloat {
    1 + rowPadding + rowContent(carriesReset: carriesReset) + rowPadding
  }

  static let cornerRadius: CGFloat = 12
  /// The space above the heading: the settled padding, and a point for the edge line drawn inside the width.
  static let topInset: CGFloat = 13
  /// The space left and right of what the list holds: the settled padding, and a point for the edge line.
  static let sideInset: CGFloat = 17
  /// The heading's one line, as tall as the pin at its end. Its words are held to this height from
  /// their top, because every row below starts where the heading ends.
  static let headingLine: CGFloat = PinLook.size.height
  /// How far before its gauges' right end the last column's label ends, so it ends before the pin
  /// that lies over the end of that column.
  static let lastLabelInset: CGFloat = 30
  /// The current account's dot, and the box it stands in before the name.
  static let dotSize: CGFloat = 7
  static let dotBox: CGFloat = 8
  /// What a name's line may take past its column. Each text's box is its letters' width rounded up
  /// to a whole point, so a name and its words whose letters fit the column can ask for a point
  /// more. The point comes out of the gap before the first gauge.
  static let nameLineRounding: CGFloat = 1
  /// The space under a problem box.
  static let boxGap: CGFloat = 8
  static let boxFontSize: CGFloat = 12
  /// The settled 1.4 line height of the box's 12 point words.
  static let boxLineHeight: CGFloat = 16.8
  static let emptyFontSize: CGFloat = 11
  /// The settled 1.4 line height of the 11 point sentence under an empty list's title.
  static let emptyLineHeight: CGFloat = 15.4

  static func headingGap(columnLabels: Bool) -> CGFloat {
    columnLabels ? 7 : 6
  }

  /// How far under the list's top edge the first line under the heading is drawn.
  static func firstLine(columnLabels: Bool) -> CGFloat {
    topInset + headingLine + headingGap(columnLabels: columnLabels)
  }

  /// The space that stands lines of system text where a settled line height stands them: `between`
  /// goes between two lines, and `above` over the first one, which is where a line height puts
  /// space and line spacing alone does not. `apart` is how far one line's letters stand under the
  /// line before's, and is 0 when the font's own line already fills the line height.
  struct Leading: Equatable {
    let between: CGFloat
    let above: CGFloat
    let apart: CGFloat

    static let none = Leading(between: 0, above: 0, apart: 0)
  }

  static func leading(lineHeight: CGFloat, fontSize: CGFloat) -> Leading {
    guard fontSize > 0 else { return .none }
    let font = NSFont.systemFont(ofSize: fontSize)
    let rise = font.ascender
    let fall = -font.descender
    // SwiftUI gives a line of system text its rise and its fall each rounded up to a whole point.
    let ownLine = rise.rounded(.up) + fall.rounded(.up) + font.leading
    // A font whose own line already fills the height gets no space, and never has any taken away.
    guard lineHeight > ownLine else { return .none }
    // The settled design's browser rounds the rise and the fall each to the nearest point, puts
    // half of what the line height leaves over above them, and stands each line of letters on the
    // whole point at or above where that lands.
    let first = (lineHeight - rise.rounded() - fall.rounded()) / 2 + rise.rounded()
    // One line spacing cannot follow a line height that is not a whole number of points the way the
    // browser does, and a part of a point is drawn differently on a screen of one pixel a point and
    // of two. So the lines are set as far apart as the design's first two, in whole points.
    let apart = max(ownLine, (first + lineHeight).rounded(.down) - first.rounded(.down))
    return Leading(between: apart - ownLine, above: max(0, first.rounded(.down) - rise.rounded(.up)), apart: apart)
  }
}

/// Words of the system font in lines a settled distance apart.
struct SettledText: View {
  let text: Text
  let fontSize: CGFloat
  let lineHeight: CGFloat

  var body: some View {
    let leading = ListMetrics.leading(lineHeight: lineHeight, fontSize: fontSize)
    SettledLines(lineHeight: lineHeight, leading: leading) {
      text.font(.system(size: fontSize)).lineSpacing(leading.between).fixedSize(horizontal: false, vertical: true)
    }
  }
}

/// Gives lines of text the height a settled line height gives them: however many lines the text
/// takes, each `lineHeight` tall. The text's own lines are a whole number of points apart, so its
/// own height is not the settled one, and everything under it would start in the wrong place.
struct SettledLines: Layout {
  let lineHeight: CGFloat
  let leading: ListMetrics.Leading

  func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
    guard let text = subviews.first else { return .zero }
    let size = text.sizeThatFits(proposal)
    guard leading.apart > 0, lineHeight > 0 else { return size }
    let lines = max(1, ((size.height + leading.between) / leading.apart).rounded())
    return CGSize(width: size.width, height: lines * lineHeight)
  }

  func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
    subviews.first?.place(
      at: CGPoint(x: bounds.minX, y: bounds.minY + leading.above), anchor: .topLeading,
      proposal: ProposedViewSize(width: bounds.width, height: nil))
  }
}

public struct FullListView: View {
  public let model: ListModel
  public let theme: Theme
  public let pinned: Bool
  public let onPin: () -> Void
  public let onSettings: () -> Void

  public init(model: ListModel, theme: Theme, pinned: Bool = true, onPin: @escaping () -> Void = {}, onSettings: @escaping () -> Void = {}) {
    self.model = model
    self.theme = theme
    self.pinned = pinned
    self.onPin = onPin
    self.onSettings = onSettings
  }

  private var palette: Palette { .of(theme) }

  public var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      heading
      if let box = model.box {
        ProblemBoxView(box: box, palette: palette).padding(.bottom, ListMetrics.boxGap)
      }
      switch model.body {
      case .skeleton(let rows, let foot):
        ForEach(0..<rows, id: \.self) { _ in SkeletonRowView(palette: palette) }
        FootLine(text: foot, color: palette.muted, palette: palette)
      case .empty(let title, let text):
        VStack(alignment: .leading, spacing: 3) {
          Text(title).font(.system(size: 13, weight: .semibold)).foregroundStyle(palette.text.color)
          SettledText(text: Text(text).foregroundStyle(palette.muted.color), fontSize: ListMetrics.emptyFontSize, lineHeight: ListMetrics.emptyLineHeight)
            .frame(maxWidth: 300, alignment: .leading)
        }
        .padding(.top, 8).padding(.bottom, 6)
      case .rows(let rows):
        ForEach(rows) { RowView(row: $0, palette: palette) }
      case .nothing:
        EmptyView()
      }
      if model.settingsButton {
        ListFoot(note: model.footNote, palette: palette, onSettings: onSettings)
      } else if let note = model.footNote {
        FootLine(text: note, color: palette.quiet, palette: palette)
      }
    }
    // Each inset is a point more than the settled padding, for the edge line drawn inside the width.
    .padding(EdgeInsets(top: ListMetrics.topInset, leading: ListMetrics.sideInset, bottom: SettingsButtonLook.below, trailing: ListMetrics.sideInset))
    .frame(width: ListMetrics.width, alignment: .leading)
    .background(palette.background.color)
    .clipShape(RoundedRectangle(cornerRadius: ListMetrics.cornerRadius))
    .overlay(RoundedRectangle(cornerRadius: ListMetrics.cornerRadius).strokeBorder(palette.edge.color, lineWidth: 1))
  }

  // The heading line, with the pin at its right end on every list.
  private var heading: some View {
    HStack(spacing: ListMetrics.columnGap) {
      Text(model.heading).frame(maxWidth: .infinity, alignment: .leading).accessibilityAddTraits(.isHeader)
      ForEach(Array(model.columns.enumerated()), id: \.offset) { index, label in
        // The pin lies over the end of the last column, so that column's label ends before it.
        Text(label).padding(.trailing, index == model.columns.count - 1 ? ListMetrics.lastLabelInset : 0)
          .frame(width: ListMetrics.gaugeWidth, alignment: .trailing)
      }
    }
    .font(.system(size: 11)).foregroundStyle(palette.muted.color).lineLimit(1)
    .frame(height: ListMetrics.headingLine, alignment: .top)
    .overlay(alignment: .topTrailing) { PinView(look: .of(pinned: pinned, palette: palette), onPress: onPin) }
    .padding(.bottom, ListMetrics.headingGap(columnLabels: !model.columns.isEmpty))
  }
}

/// The full list in the theme the Mac is showing.
public struct ThemedFullListView: View {
  @Environment(\.colorScheme) private var scheme
  public let model: ListModel
  public let pinned: Bool
  public let onPin: () -> Void
  public let onSettings: () -> Void

  public init(model: ListModel, pinned: Bool, onPin: @escaping () -> Void, onSettings: @escaping () -> Void) {
    self.model = model
    self.pinned = pinned
    self.onPin = onPin
    self.onSettings = onSettings
  }

  public var body: some View {
    FullListView(model: model, theme: scheme == .dark ? .dark : .light, pinned: pinned, onPin: onPin, onSettings: onSettings)
  }
}

/// The pin: its box, and its drawing as the settled design draws it. A press of the mouse on it is
/// answered by the list's window; here it only says what it is and answers a screen reader.
struct PinView: View {
  let look: PinLook
  let onPress: () -> Void

  private static let box = RoundedRectangle(cornerRadius: 5)

  var body: some View {
    ZStack(alignment: .topLeading) {
      // The fill goes under the edge, as a browser fills a box under its border.
      if let fill = look.fill { Self.box.fill(fill.color) }
      Self.box.strokeBorder(look.edge.color, lineWidth: 1)
      drawing.frame(width: PinLook.drawing, height: PinLook.drawing)
        .offset(x: PinLook.drawingInset.x, y: PinLook.drawingInset.y)
    }
    .frame(width: PinLook.size.width, height: PinLook.size.height)
    .help(PinLook.name)
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(PinLook.name)
    .accessibilityValue(look.spoken)
    .accessibilityAddTraits(.isToggle)
    .accessibilityAction { onPress() }
  }

  @ViewBuilder private var drawing: some View {
    if look.solid {
      PinShape(solid: true).fill(look.tone.color)
    } else {
      PinShape(solid: false).stroke(look.tone.color, style: StrokeStyle(lineWidth: 0.9 * PinShape.scale, lineCap: .round, lineJoin: .round))
    }
  }
}

/// The settled design's pin: a drawing 12 units square, turned 40 degrees about its middle. Solid
/// it is four filled parts; as an outline it is the same pin in five strokes.
struct PinShape: Shape {
  let solid: Bool

  /// The 12 unit drawing is shown 14 points square.
  static let scale: CGFloat = PinLook.drawing / 12

  func path(in rect: CGRect) -> Path {
    var pin = Path()
    if solid {
      pin.addRoundedRect(in: CGRect(x: 3.6, y: 0.6, width: 4.8, height: 1.4), cornerSize: CGSize(width: 0.6, height: 0.6))
      pin.move(to: CGPoint(x: 4.5, y: 2))
      pin.addLine(to: CGPoint(x: 7.5, y: 2))
      pin.addLine(to: CGPoint(x: 8, y: 5.3))
      pin.addLine(to: CGPoint(x: 4, y: 5.3))
      pin.closeSubpath()
      pin.addRoundedRect(in: CGRect(x: 2.4, y: 5.3, width: 7.2, height: 1.4), cornerSize: CGSize(width: 0.7, height: 0.7))
      pin.addRoundedRect(in: CGRect(x: 5.55, y: 6.7, width: 0.9, height: 4.6), cornerSize: CGSize(width: 0.45, height: 0.45))
    } else {
      for (from, to) in [
        (CGPoint(x: 4.1, y: 1.1), CGPoint(x: 7.9, y: 1.1)), (CGPoint(x: 4.6, y: 1.1), CGPoint(x: 4.1, y: 5.4)),
        (CGPoint(x: 7.4, y: 1.1), CGPoint(x: 7.9, y: 5.4)), (CGPoint(x: 2.9, y: 5.6), CGPoint(x: 9.1, y: 5.6)),
        (CGPoint(x: 6, y: 5.9), CGPoint(x: 6, y: 11.1)),
      ] {
        pin.move(to: from)
        pin.addLine(to: to)
      }
    }
    let turned = CGAffineTransform(translationX: 6, y: 6).rotated(by: 40 * .pi / 180).translatedBy(x: -6, y: -6)
    return pin.applying(turned).applying(CGAffineTransform(scaleX: Self.scale, y: Self.scale))
  }
}

extension View {
  /// The hairline that separates a row from what is above it, taking a point of its own.
  fileprivate func topLine(_ palette: Palette) -> some View {
    VStack(spacing: 0) {
      Rectangle().fill(palette.line.color).frame(height: 1)
      self
    }
  }
}

struct RowView: View {
  let row: RowModel
  let palette: Palette

  var body: some View {
    HStack(alignment: .top, spacing: ListMetrics.columnGap) {
      HStack(alignment: .firstTextBaseline, spacing: 6) {
        if row.inUse {
          Circle().fill(palette.inUseMark.color).frame(width: ListMetrics.dotSize, height: ListMetrics.dotSize)
            .frame(width: ListMetrics.dotBox, alignment: .leading)
            // The dot hangs a point under the line the name stands on.
            .alignmentGuide(.firstTextBaseline) { $0[.bottom] - 1 }
        }
        Text(row.name).font(.system(size: 13, weight: .semibold))
          .foregroundStyle((row.stale ? palette.staleName : palette.text).color)
          .lineLimit(1).truncationMode(.tail)
        if !row.words.text.isEmpty {
          Text(row.words.text).font(.system(size: 11, weight: row.words.tone == .plain ? .regular : .semibold))
            .foregroundStyle(palette.words(row.words.tone).color)
            .lineLimit(1).fixedSize().layoutPriority(1)
        }
      }
      .padding(.trailing, -ListMetrics.nameLineRounding)
      .padding(.top, ListMetrics.nameInset)
      .frame(maxWidth: .infinity, minHeight: ListMetrics.rowContent(carriesReset: row.reset != nil), alignment: .topLeading)
      ForEach(Array(row.gauges.enumerated()), id: \.offset) { index, gauge in
        GaugeView(gauge: gauge, palette: palette).frame(width: ListMetrics.gaugeWidth, height: ListMetrics.gaugeHeight)
          .overlay(alignment: .top) {
            if let reset = row.reset, reset.column == index { ResetTime(text: reset.text, palette: palette) }
          }
      }
    }
    .padding(.vertical, ListMetrics.rowPadding)
    .topLine(palette)
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(row.spoken)
  }
}

/// The reset time under its bar: the muted grey of the words after a name, in the middle of the
/// bar, on one line that is never cut, wrapped or shrunk. It is laid over the bar's own frame from
/// the bar's top, so it takes no room in the row's line of gauges; the row carrying it is made
/// taller by its name's column.
struct ResetTime: View {
  let text: String
  let palette: Palette

  var body: some View {
    Text(text).font(.system(size: ListMetrics.resetFontSize)).monospacedDigit()
      .foregroundStyle(palette.words(.plain).color)
      .lineLimit(1).fixedSize()
      .padding(.top, ListMetrics.gaugeHeight + ListMetrics.resetInset)
  }
}

struct GaugeView: View {
  let gauge: Gauge
  let palette: Palette

  private static let shape = RoundedRectangle(cornerRadius: 5)

  var body: some View {
    switch gauge {
    case .noSuchLimit:
      Color.clear
    case .noFigure:
      number("\u{00B7}", palette.faint)
        .overlay(Self.shape.strokeBorder(palette.dash.color, style: StrokeStyle(lineWidth: 1, dash: [3, 3])))
    case .figure(let text, let fraction, let level):
      GeometryReader { box in
        ZStack(alignment: .leading) {
          number(text, palette.text).background(palette.track.color)
          // The same number again in the color that reads over the fill, shown only where the fill is.
          number(text, palette.numberOnFill(level)).background(palette.fill(level).color)
            .mask(alignment: .leading) { Rectangle().frame(width: box.size.width * fraction) }
        }
      }
      .clipShape(Self.shape)
    }
  }

  private func number(_ text: String, _ color: RGBA) -> some View {
    Text(text).font(.system(size: 13, weight: .semibold)).monospacedDigit().foregroundStyle(color.color).lineLimit(1)
      .padding(.trailing, 6)
      .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing)
  }
}

struct SkeletonRowView: View {
  let palette: Palette

  var body: some View {
    HStack(spacing: ListMetrics.columnGap) {
      GeometryReader { box in
        RoundedRectangle(cornerRadius: 4).fill(palette.track.color)
          .frame(width: box.size.width * 0.62, height: 10)
          .frame(maxHeight: .infinity, alignment: .center)
      }
      .frame(maxWidth: .infinity)
      ForEach(0..<limitColumns.count, id: \.self) { _ in
        RoundedRectangle(cornerRadius: 5).fill(palette.bone.color).frame(width: ListMetrics.gaugeWidth)
      }
    }
    .frame(height: ListMetrics.gaugeHeight)
    // The same height as a real row, so nothing moves when the figures land.
    .frame(height: ListMetrics.nameHeight, alignment: .top)
    .padding(.vertical, 7)
    .topLine(palette)
    .accessibilityHidden(true)
  }
}

struct FootLine: View {
  let text: String
  let color: RGBA
  let palette: Palette

  var body: some View {
    Text(text).font(.system(size: 11)).monospacedDigit().foregroundStyle(color.color)
      .fixedSize(horizontal: false, vertical: true)
      .frame(maxWidth: .infinity, alignment: .leading)
      .padding(.top, 8)
      .topLine(palette)
  }
}

/// The foot of a list that carries the Settings button: the button at the right, on the gauges'
/// right end, and the quiet line, when there is one, at the left of the same line. A press of the
/// mouse on the button is answered by the list's window; here it only says what it is and answers
/// a screen reader.
struct ListFoot: View {
  let note: String?
  let palette: Palette
  let onSettings: () -> Void

  var body: some View {
    // The list's window answers a press at SettingsButtonLook.frame, at the list's foot, so the button
    // sits on the row's bottom however many lines the note wraps to. The note is centered in a box at
    // least as tall as the button, so a one line note reads as centered on it.
    HStack(alignment: .bottom, spacing: 12) {
      if let note {
        Text(note).font(.system(size: 11)).foregroundStyle(palette.quiet.color).fixedSize(horizontal: false, vertical: true)
          .frame(minHeight: SettingsButtonLook.size.height)
      }
      Spacer(minLength: 0)
      Text(SettingsWords.button).font(.system(size: 11, weight: .medium)).foregroundStyle(palette.text.color).lineLimit(1)
        .frame(width: SettingsButtonLook.size.width, height: SettingsButtonLook.size.height)
        .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(palette.buttonEdge.color, lineWidth: 1))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(SettingsWords.button)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { onSettings() }
    }
    .padding(.top, SettingsButtonLook.above)
    .topLine(palette)
  }
}

struct ProblemBoxView: View {
  let box: ProblemBox
  let palette: Palette

  var body: some View {
    SettledText(
      text: Text(box.title).fontWeight(.semibold).foregroundStyle(palette.red.color) + Text(" " + box.body).foregroundStyle(palette.note.color),
      fontSize: ListMetrics.boxFontSize, lineHeight: ListMetrics.boxLineHeight
    )
    .frame(maxWidth: .infinity, alignment: .leading)
    // Each inset is a point more than the settled padding, for the edge line drawn inside the box.
    .padding(.vertical, 8).padding(.horizontal, 11)
    .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(palette.red.color, lineWidth: 1))
  }
}

/// The menu bar item: three small gauges in one tone.
public struct MenuBarGaugesView: View {
  public static let size = CGSize(width: 22, height: 13)

  public let fractions: [Double]
  public let tone: Color

  public init(fractions: [Double], tone: Color) {
    self.fractions = fractions
    self.tone = tone
  }

  public var body: some View {
    VStack(spacing: 2) {
      ForEach(Array(fractions.enumerated()), id: \.offset) { _, fraction in
        ZStack(alignment: .leading) {
          tone.opacity(0.28)
          tone.frame(width: Self.size.width * fraction)
        }
        .frame(width: Self.size.width, height: 3)
        .clipShape(RoundedRectangle(cornerRadius: 1.5))
      }
    }
    .frame(width: Self.size.width, height: Self.size.height)
  }
}

/// The menu bar item's picture, as a template so macOS draws it in the menu bar's one tone.
@MainActor
public func menuBarImage(fractions: [Double]) -> NSImage? {
  let renderer = ImageRenderer(content: MenuBarGaugesView(fractions: fractions, tone: .black))
  renderer.scale = 2
  guard let image = renderer.nsImage else { return nil }
  image.isTemplate = true
  return image
}
