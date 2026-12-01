import CoreGraphics
import Foundation

// What the menu bar item and the list under it do, decided here so the app's wiring only calls:
// where the list goes, which presses close it, how often it is drawn again, and what the item shows
// when its picture cannot be drawn.

public enum ListPlacement {
  /// The gap between the menu bar item and the list under it.
  public static let gap: CGFloat = 6
  /// The least distance kept between the list and the screen's side edges.
  public static let margin: CGFloat = 8

  /// The list's top left point, in screen coordinates, where y grows upward: under the item with
  /// their right edges in line, moved sideways only as far as keeps the list on the screen. A list
  /// wider than the screen keeps its left edge on, where the names start.
  public static func topLeft(item: CGRect, list: CGSize, visible: CGRect?) -> CGPoint {
    var x = item.maxX - list.width
    if let visible {
      x = max(min(x, visible.maxX - list.width - margin), visible.minX + margin)
    }
    return CGPoint(x: x, y: item.minY - gap)
  }
}

public enum ListPress: Equatable, Sendable, CaseIterable {
  case inList
  /// On the menu bar item.
  case onItem
  case elsewhere
  case escape
}

/// Whether the list is open after a press or the Escape key.
public func listIsOpen(after press: ListPress, wasOpen: Bool) -> Bool {
  switch press {
  case .inList: wasOpen
  case .onItem: !wasOpen
  case .elsewhere, .escape: false
  }
}

/// A press the app's monitors saw while the list was open, by the window it landed in; nil for one
/// they leave alone. A press on the menu bar item also reaches the item's own action, and a monitor
/// that answered it too would close the list just before that action opened it again.
public func monitoredPress(in window: AnyObject?, list: AnyObject?, item: AnyObject?) -> ListPress? {
  // A press in no window is on neither, even while the item or the list has no window yet.
  guard let window else { return .elsewhere }
  if window === item { return nil }
  return window === list ? .inList : .elsewhere
}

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

/// What the menu bar item is showing.
public struct MenuBarItemShown: Equatable, Sendable {
  /// Written in the item when it has no picture. With neither, the item has no width and cannot be
  /// seen or pressed.
  public let title: String
  /// The fractions the item's picture shows; nil when no picture is up.
  public let drawn: [Double]?

  public static let notYet = MenuBarItemShown(title: "", drawn: nil)

  public init(title: String, drawn: [Double]?) {
    self.title = title
    self.drawn = drawn
  }

  /// A picture that could not be drawn is tried again at every redraw.
  public func needsDrawing(for fractions: [Double]) -> Bool {
    drawn != fractions
  }
}

/// What the item shows once a picture of `fractions` was asked for.
public func menuBarItemShown(fractions: [Double], pictureDrawn: Bool) -> MenuBarItemShown {
  pictureDrawn
    ? MenuBarItemShown(title: "", drawn: fractions)
    : MenuBarItemShown(title: ListWords.headingAlone, drawn: nil)
}
