import CoreGraphics

// What the menu bar item's picture does, decided here so the app's wiring only calls: how often it
// and the list are drawn again, and what the item shows when its picture cannot be drawn. The list
// as a window, and when the item looks pressed, are in FloatingList.swift.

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
