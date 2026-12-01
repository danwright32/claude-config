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
  static let columnGap: CGFloat = 10
  static let cornerRadius: CGFloat = 12
  /// The space above the heading: the settled padding, and a point for the edge line drawn inside the width.
  static let topInset: CGFloat = 13
  /// The heading's one line. Its words are held to this height, because the font's own line is
  /// taller and differs with the screen's scale, and every row below starts where the heading ends.
  static let headingLine: CGFloat = 12
  /// The space under a problem box.
  static let boxGap: CGFloat = 8
  static let boxFontSize: CGFloat = 12
  /// The settled 1.4 line height of the box's 12 point words.
  static let boxLineHeight: CGFloat = 16.8

  static func headingGap(columnLabels: Bool) -> CGFloat {
    columnLabels ? 7 : 6
  }

  /// How far under the list's top edge the first line under the heading is drawn.
  static func firstLine(columnLabels: Bool) -> CGFloat {
    topInset + headingLine + headingGap(columnLabels: columnLabels)
  }

  /// The space that sets lines of system text a settled distance apart: `between` goes between two
  /// lines, and `outside`, half of it, above the first line and under the last, which is where a
  /// line height puts it and line spacing alone does not.
  struct Leading: Equatable {
    let between: CGFloat
    let outside: CGFloat
  }

  static func leading(lineHeight: CGFloat, fontSize: CGFloat) -> Leading {
    guard fontSize > 0 else { return Leading(between: 0, outside: 0) }
    let font = NSFont.systemFont(ofSize: fontSize)
    // SwiftUI gives a line of system text its rise and its fall each rounded up to a whole point.
    let extra = lineHeight - (font.ascender.rounded(.up) + (-font.descender).rounded(.up) + font.leading)
    // A font whose own line already fills the height gets no space, and never has any taken away.
    guard extra > 0 else { return Leading(between: 0, outside: 0) }
    return Leading(between: extra, outside: extra / 2)
  }
}

public struct FullListView: View {
  public let model: ListModel
  public let theme: Theme

  public init(model: ListModel, theme: Theme) {
    self.model = model
    self.theme = theme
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
          Text(text).font(.system(size: 11)).foregroundStyle(palette.muted.color).lineSpacing(2)
            .fixedSize(horizontal: false, vertical: true).frame(maxWidth: 300, alignment: .leading)
        }
        .padding(.top, 8).padding(.bottom, 6)
      case .rows(let rows):
        ForEach(rows) { RowView(row: $0, palette: palette) }
      case .nothing:
        EmptyView()
      }
      if let note = model.footNote {
        FootLine(text: note, color: palette.quiet, palette: palette)
      }
    }
    // Each inset is a point more than the settled padding, for the edge line drawn inside the width.
    .padding(EdgeInsets(top: ListMetrics.topInset, leading: 17, bottom: 11, trailing: 17))
    .frame(width: ListMetrics.width, alignment: .leading)
    .background(palette.background.color)
    .clipShape(RoundedRectangle(cornerRadius: ListMetrics.cornerRadius))
    .overlay(RoundedRectangle(cornerRadius: ListMetrics.cornerRadius).strokeBorder(palette.edge.color, lineWidth: 1))
  }

  @ViewBuilder private var heading: some View {
    if model.columns.isEmpty {
      Text(model.heading).font(.system(size: 11)).foregroundStyle(palette.muted.color).lineLimit(1)
        .frame(height: ListMetrics.headingLine).padding(.bottom, ListMetrics.headingGap(columnLabels: false))
        .accessibilityAddTraits(.isHeader)
    } else {
      HStack(spacing: ListMetrics.columnGap) {
        Text(model.heading).frame(maxWidth: .infinity, alignment: .leading).accessibilityAddTraits(.isHeader)
        ForEach(model.columns, id: \.self) { label in
          Text(label).frame(width: ListMetrics.gaugeWidth, alignment: .trailing)
        }
      }
      .font(.system(size: 11)).foregroundStyle(palette.muted.color).lineLimit(1)
      .frame(height: ListMetrics.headingLine).padding(.bottom, ListMetrics.headingGap(columnLabels: true))
    }
  }
}

/// The full list in the theme the Mac is showing.
public struct ThemedFullListView: View {
  @Environment(\.colorScheme) private var scheme
  public let model: ListModel

  public init(model: ListModel) {
    self.model = model
  }

  public var body: some View {
    FullListView(model: model, theme: scheme == .dark ? .dark : .light)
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
          Circle().fill(palette.inUseMark.color).frame(width: 3, height: 3)
            .alignmentGuide(.firstTextBaseline) { $0[.bottom] + 1.5 }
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
      .frame(maxWidth: .infinity, minHeight: ListMetrics.nameHeight, alignment: .leading)
      ForEach(Array(row.gauges.enumerated()), id: \.offset) { _, gauge in
        GaugeView(gauge: gauge, palette: palette).frame(width: ListMetrics.gaugeWidth, height: ListMetrics.gaugeHeight)
      }
    }
    .padding(.vertical, 7)
    .topLine(palette)
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(row.spoken)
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

struct ProblemBoxView: View {
  let box: ProblemBox
  let palette: Palette

  var body: some View {
    let leading = ListMetrics.leading(lineHeight: ListMetrics.boxLineHeight, fontSize: ListMetrics.boxFontSize)
    (Text(box.title).fontWeight(.semibold).foregroundStyle(palette.red.color) + Text(" " + box.body).foregroundStyle(palette.note.color))
      .font(.system(size: ListMetrics.boxFontSize)).lineSpacing(leading.between)
      .fixedSize(horizontal: false, vertical: true)
      .frame(maxWidth: .infinity, alignment: .leading)
      // Each inset is a point more than the settled padding, for the edge line drawn inside the box.
      .padding(.vertical, 8 + leading.outside).padding(.horizontal, 11)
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
