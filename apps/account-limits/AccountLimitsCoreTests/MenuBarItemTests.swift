import CoreGraphics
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
