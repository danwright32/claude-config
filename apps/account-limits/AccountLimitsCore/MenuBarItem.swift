import AppKit

// What the menu bar item's picture does, decided here so the app's wiring only calls: how often it
// and the list are drawn again, what the item's picture holds, how it is drawn, and the keeping of
// it on the item's button. The list as a window, and when the item looks pressed, are in
// FloatingList.swift.

public enum RedrawPace {
  /// How long to wait before the list and the item are drawn again from the same state, which moves
  /// the seconds while starting up and brings in the board's next entry when its time comes. Nobody
  /// reads the seconds of a closed list.
  public static func interval(listOpen: Bool) -> Duration {
    listOpen ? .seconds(1) : .seconds(15)
  }
}

/// Calls `step` at once and again after each pause, until its task is canceled or a pause throws.
@MainActor
public func repeating(every interval: Duration, pause: @Sendable (Duration) async throws -> Void, step: () -> Void) async {
  while !Task.isCancelled {
    step()
    do { try await pause(interval) } catch { return }
  }
}

/// The measures and tones of the menu bar item's picture.
public enum MenuBarItemLook {
  /// The whole picture, which is also the box the item wears while it looks pressed. The picture is
  /// this size at rest too, so the item is the same width either way.
  public static let size = CGSize(width: 34, height: 20)
  public static let boxCorner: CGFloat = 5
  /// The box is white at this strength on a dark and on a light menu bar alike.
  public static let boxStrength = 0.28
  /// The three gauges together, in the middle of the picture.
  public static let gauges = CGSize(width: 22, height: 13)
  public static let gaugeHeight: CGFloat = 3
  public static let gaugeGap: CGFloat = 2
  /// How strongly the unfilled part of a gauge is drawn, in the gauges' tone.
  public static let trackStrength = 0.28

  /// The gauges' one tone: the text tone of the theme that matches the menu bar, so light on a dark
  /// menu bar and dark on a light one.
  public static func ink(onDarkBar: Bool) -> RGBA {
    Palette.of(onDarkBar ? .dark : .light).text
  }

  /// Whether something drawn in this appearance is on a dark menu bar. macOS gives the item's button
  /// the appearance of the menu bar it is on.
  public static func isDarkBar(_ appearance: NSAppearance) -> Bool {
    appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
  }
}

/// What the menu bar item's picture holds.
public struct MenuBarItemPicture: Equatable, Sendable {
  public let fractions: [Double]
  /// Whether the gauges sit in the box.
  public let pressed: Bool

  public init(fractions: [Double], pressed: Bool) {
    self.fractions = fractions
    self.pressed = pressed
  }

  /// Draws the picture with its top left corner at the context's origin and y running down.
  public func draw(in context: CGContext, onDarkBar: Bool) {
    if pressed {
      let corner = MenuBarItemLook.boxCorner
      context.addPath(CGPath(roundedRect: CGRect(origin: .zero, size: MenuBarItemLook.size), cornerWidth: corner, cornerHeight: corner, transform: nil))
      context.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: MenuBarItemLook.boxStrength))
      context.fillPath()
    }
    let ink = MenuBarItemLook.ink(onDarkBar: onDarkBar)
    func tone(_ strength: Double) -> CGColor {
      CGColor(srgbRed: ink.red, green: ink.green, blue: ink.blue, alpha: ink.alpha * strength)
    }
    let gauges = MenuBarItemLook.gauges, tall = MenuBarItemLook.gaugeHeight
    let left = (MenuBarItemLook.size.width - gauges.width) / 2
    var top = (MenuBarItemLook.size.height - gauges.height) / 2
    for fraction in fractions {
      let track = CGRect(x: left, y: top, width: gauges.width, height: tall)
      context.saveGState()
      context.addPath(CGPath(roundedRect: track, cornerWidth: tall / 2, cornerHeight: tall / 2, transform: nil))
      context.clip()
      context.setFillColor(tone(MenuBarItemLook.trackStrength))
      context.fill(track)
      context.setFillColor(tone(1))
      // A figure that is no number draws as an empty gauge, and one out of range stays inside it.
      let filled = fraction.isFinite ? min(max(fraction, 0), 1) : 0
      context.fill(CGRect(x: left, y: top, width: gauges.width * filled, height: tall))
      context.restoreGState()
      top += tall + MenuBarItemLook.gaugeGap
    }
  }
}

/// The picture as the item's button draws it. Its drawing runs for the appearance it is drawn in,
/// so one picture is right on a dark and on a light menu bar, on two screens whose menu bars differ,
/// and after the menu bar changes. It is not a template: macOS draws a template in the menu bar's
/// one tone, box included, and the box is white on every menu bar.
public func menuBarImage(_ picture: MenuBarItemPicture) -> NSImage {
  NSImage(size: MenuBarItemLook.size, flipped: true) { _ in
    guard let context = NSGraphicsContext.current?.cgContext else { return false }
    picture.draw(in: context, onDarkBar: MenuBarItemLook.isDarkBar(NSAppearance.currentDrawing()))
    return true
  }
}

/// The menu bar item's button, as the painter draws on it.
@MainActor
public protocol MenuBarButtonSurface: AnyObject {
  var image: NSImage? { get set }
}

extension NSStatusBarButton: MenuBarButtonSurface {}

/// Keeps the menu bar item's picture on its button: the gauges, in the box while the item looks
/// pressed. The box is part of the app's own picture, so nothing is asked of macOS for it. The
/// button has a picture from the moment the painter is made, so the item is never without a width.
@MainActor
public final class MenuBarItemPainter: MenuBarItemSurface {
  private let button: any MenuBarButtonSurface
  /// The picture on the button now.
  public private(set) var shown: MenuBarItemPicture

  public var looksPressed: Bool { shown.pressed }

  public init(button: any MenuBarButtonSurface) {
    self.button = button
    shown = MenuBarItemPicture(fractions: menuBarFractions([]), pressed: false)
    button.image = menuBarImage(shown)
  }

  public func show(fractions: [Double]) {
    put(MenuBarItemPicture(fractions: fractions, pressed: shown.pressed))
  }

  public func setPressed(_ pressed: Bool) {
    put(MenuBarItemPicture(fractions: shown.fractions, pressed: pressed))
  }

  /// The button is handed a new picture only when what it holds changed.
  private func put(_ picture: MenuBarItemPicture) {
    guard picture != shown else { return }
    shown = picture
    button.image = menuBarImage(picture)
  }
}
