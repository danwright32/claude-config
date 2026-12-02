import CoreGraphics
import Foundation
import Testing
@testable import AccountLimitsCore

@Suite struct MenuBarItemTests {
  // MARK: where the list goes

  /// A menu bar item 34 points wide whose right edge is at `maxX`, above a screen 1440 by 900.
  func item(maxX: CGFloat) -> CGRect { CGRect(x: maxX - 34, y: 876, width: 34, height: 24) }
  let screen = CGRect(x: 0, y: 0, width: 1440, height: 875)
  let list = CGSize(width: 470, height: 300)

  @Test func theListSitsSixPointsUnderTheItemWithItsRightEdgeOnTheItems() {
    #expect(ListPlacement.topLeft(item: item(maxX: 1034), list: list, visible: screen) == CGPoint(x: 564, y: 870))
  }

  @Test func theListIsKeptEightPointsInsideTheScreensRightEdge() {
    #expect(ListPlacement.topLeft(item: item(maxX: 1438), list: list, visible: screen) == CGPoint(x: 962, y: 870))
  }

  @Test func theListIsKeptEightPointsInsideTheScreensLeftEdge() {
    #expect(ListPlacement.topLeft(item: item(maxX: 300), list: list, visible: screen) == CGPoint(x: 8, y: 870))
  }

  @Test func aSecondScreensOwnEdgesAreTheOnesKeptTo() {
    let second = CGRect(x: 1440, y: 0, width: 1920, height: 1055)
    let near = CGRect(x: 1466, y: 1056, width: 34, height: 24)
    #expect(ListPlacement.topLeft(item: near, list: list, visible: second) == CGPoint(x: 1448, y: 1050))
  }

  @Test func withNoScreenKnownTheListStaysUnderTheItem() {
    #expect(ListPlacement.topLeft(item: item(maxX: 300), list: list, visible: nil) == CGPoint(x: -170, y: 870))
  }

  @Test func aListWiderThanTheScreenKeepsItsLeftEdgeWhereTheNamesStart() {
    let narrow = CGRect(x: 0, y: 0, width: 400, height: 875)
    #expect(ListPlacement.topLeft(item: item(maxX: 380), list: list, visible: narrow) == CGPoint(x: 8, y: 870))
  }

  // MARK: which presses close the list

  @Test func aPressOnTheItemOpensAClosedListAndClosesAnOpenOne() {
    #expect(listIsOpen(after: .onItem, wasOpen: false))
    #expect(!listIsOpen(after: .onItem, wasOpen: true))
  }

  @Test func aPressInTheListLeavesItOpen() {
    #expect(listIsOpen(after: .inList, wasOpen: true))
  }

  @Test func aPressElsewhereAndTheEscapeKeyCloseTheList() {
    #expect(!listIsOpen(after: .elsewhere, wasOpen: true))
    #expect(!listIsOpen(after: .escape, wasOpen: true))
  }

  @Test(arguments: [ListPress.inList, .elsewhere, .escape])
  func nothingButAPressOnTheItemOpensAClosedList(press: ListPress) {
    #expect(!listIsOpen(after: press, wasOpen: false))
  }

  // The item's own action answers a press on it. A monitor that answered it too would close the list
  // just before the action opened it again.
  @Test func thePressMonitorsLeaveAPressOnTheItemToTheItemsOwnAction() {
    let list = Window(), item = Window()
    #expect(monitoredPress(in: item, list: list, item: item) == nil)
  }

  @Test func thePressMonitorsTellAPressInTheListFromOneElsewhere() {
    let list = Window(), item = Window()
    #expect(monitoredPress(in: list, list: list, item: item) == .inList)
    #expect(monitoredPress(in: Window(), list: list, item: item) == .elsewhere)
  }

  // A press that landed in no window is not on the item, even while the item has no window either.
  @Test func aPressInNoWindowIsElsewhere() {
    let list = Window()
    #expect(monitoredPress(in: nil, list: list, item: nil) == .elsewhere)
    #expect(monitoredPress(in: nil, list: nil, item: nil) == .elsewhere)
    #expect(monitoredPress(in: nil, list: list, item: Window()) == .elsewhere)
  }

  final class Window {}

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

  @MainActor
  @Test(.timeLimit(.minutes(1)))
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

  // MARK: the item with no picture

  @Test func anItemWhosePictureWasDrawnRecordsWhatItShowsAndHasNoTitle() {
    let shown = menuBarItemShown(fractions: [1, 0.17, 0], pictureDrawn: true)
    #expect(shown == MenuBarItemShown(title: "", drawn: [1, 0.17, 0]))
    #expect(!shown.needsDrawing(for: [1, 0.17, 0]))
    #expect(shown.needsDrawing(for: [1, 0.18, 0]))
  }

  // With no picture and no title the item has no width, so it could not be seen or pressed.
  @Test func anItemWhosePictureCouldNotBeDrawnIsNamedInWordsAndIsDrawnAgainNextTime() {
    let shown = menuBarItemShown(fractions: [1, 0.17, 0], pictureDrawn: false)
    #expect(shown.title == "Claude limits")
    #expect(shown.drawn == nil)
    #expect(shown.needsDrawing(for: [1, 0.17, 0]))
  }

  @Test func anItemNotDrawnYetNeedsDrawing() {
    #expect(MenuBarItemShown.notYet.needsDrawing(for: [0, 0, 0]))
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
