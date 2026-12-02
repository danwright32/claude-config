// The settled colors, in light and in dark, and which of them each thing takes. Gauges are blue,
// yellow when very high and orange at the limit; red is kept for what needs fixing, so no gauge is
// ever red.

public struct RGBA: Equatable, Sendable {
  public let red: Double
  public let green: Double
  public let blue: Double
  public let alpha: Double

  public init(hex: UInt32, alpha: Double = 1) {
    red = Double((hex >> 16) & 0xff) / 255
    green = Double((hex >> 8) & 0xff) / 255
    blue = Double(hex & 0xff) / 255
    self.alpha = alpha
  }
}

public enum Theme: Equatable, Sendable, CaseIterable {
  case dark
  case light
}

public struct Palette: Equatable, Sendable {
  public let background: RGBA
  /// What the Settings window holds stands on this.
  public let window: RGBA
  public let text: RGBA
  public let muted: RGBA
  public let faint: RGBA
  /// The name of an account not read for so long its figures are not to be trusted.
  public let staleName: RGBA
  public let track: RGBA
  public let bone: RGBA
  public let line: RGBA
  public let dash: RGBA
  public let edge: RGBA
  public let quiet: RGBA
  /// A quiet control's box: its edge, and its fill when the control is on.
  public let buttonEdge: RGBA
  public let buttonFill: RGBA
  public let note: RGBA
  public let blue: RGBA
  public let green: RGBA
  public let yellow: RGBA
  public let orange: RGBA
  public let red: RGBA
  /// A number over a blue or an orange fill.
  public let onFill: RGBA
  /// A number over a yellow fill.
  public let onYellow: RGBA

  public static func of(_ theme: Theme) -> Palette {
    switch theme {
    case .dark:
      return Palette(
        background: RGBA(hex: 0x1c1c1e), window: RGBA(hex: 0x232325), text: RGBA(hex: 0xf2f2f2), muted: RGBA(hex: 0x9a9aa0), faint: RGBA(hex: 0x6e6e73),
        staleName: RGBA(hex: 0x8e8e93), track: RGBA(hex: 0xffffff, alpha: 0.12), bone: RGBA(hex: 0xffffff, alpha: 0.07),
        line: RGBA(hex: 0xffffff, alpha: 0.08), dash: RGBA(hex: 0xffffff, alpha: 0.2), edge: RGBA(hex: 0xffffff, alpha: 0.1),
        quiet: RGBA(hex: 0xb4b4ba), buttonEdge: RGBA(hex: 0xffffff, alpha: 0.22), buttonFill: RGBA(hex: 0xffffff, alpha: 0.16), note: RGBA(hex: 0xdedee2),
        blue: RGBA(hex: 0x409cff), green: RGBA(hex: 0x30d158), yellow: RGBA(hex: 0xffd60a), orange: RGBA(hex: 0xff9f0a), red: RGBA(hex: 0xff453a),
        onFill: RGBA(hex: 0x1c1c1e), onYellow: RGBA(hex: 0x1c1c1e))
    case .light:
      return Palette(
        background: RGBA(hex: 0xffffff), window: RGBA(hex: 0xf4f4f6), text: RGBA(hex: 0x1c1c1e), muted: RGBA(hex: 0x6e6e73), faint: RGBA(hex: 0xa0a0a6),
        staleName: RGBA(hex: 0x8e8e93), track: RGBA(hex: 0x000000, alpha: 0.08), bone: RGBA(hex: 0x000000, alpha: 0.05),
        line: RGBA(hex: 0x000000, alpha: 0.09), dash: RGBA(hex: 0x000000, alpha: 0.22), edge: RGBA(hex: 0x000000, alpha: 0.08),
        quiet: RGBA(hex: 0x5c5c62), buttonEdge: RGBA(hex: 0x000000, alpha: 0.2), buttonFill: RGBA(hex: 0x000000, alpha: 0.07), note: RGBA(hex: 0x3a3a3e),
        blue: RGBA(hex: 0x0a62c9), green: RGBA(hex: 0x1d7f3a), yellow: RGBA(hex: 0xf2b600), orange: RGBA(hex: 0xb34a00), red: RGBA(hex: 0xc62828),
        onFill: RGBA(hex: 0xffffff), onYellow: RGBA(hex: 0x1c1c1e))
    }
  }

  public func fill(_ level: GaugeLevel) -> RGBA {
    switch level {
    case .ok: blue
    case .high: yellow
    case .full: orange
    }
  }

  /// The color of the number where the fill is behind it.
  public func numberOnFill(_ level: GaugeLevel) -> RGBA {
    level == .high ? onYellow : onFill
  }

  public func words(_ tone: WordsTone) -> RGBA {
    switch tone {
    case .plain: muted
    case .useFirst: green
    case .problem: red
    }
  }

  /// The mark before the account in use.
  public var inUseMark: RGBA { blue }
}
