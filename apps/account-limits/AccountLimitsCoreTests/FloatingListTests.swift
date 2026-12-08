import AppKit
import Foundation
import SwiftUI
import Testing
@testable import AccountLimitsCore

// The list as a window that stays open: what the app asks of macOS for it, where it opens, how a
// press and a move drag it, and what it remembers. A test here can prove what the app asks for and
// never what macOS then draws, so no window is ever shown: the real panel is only read and handed
// mouse events directly, and everything that would show one goes through the two stand ins below.
// The menu bar item's own picture, which the app draws itself, is read in MenuBarItemTests.

/// Stands in for the list's window and keeps what the driver asked of it.
@MainActor
final class FakeList: ListWindowSurface {
  var isShown = false
  /// What another window or another desktop hides of the list while it is shown. Showing the list
  /// puts it in front, wholly in view.
  var outOfSight: ListSight?
  var sight: ListSight { isShown ? outOfSight ?? .whollyInView : .notShowing }
  var topLeft = CGPoint(x: -1, y: -1)
  var size = CGSize(width: 470, height: 300)
  private(set) var look: ListWindowLook?
  private(set) var asked: [String] = []
  var onDragged: (() -> Void)?
  var onDragEnded: (() -> Void)?
  var onInteracted: (() -> Void)?

  /// The person's drag moved the list to here, as the list's window reports it.
  func drag(to topLeft: CGPoint) {
    self.topLeft = topLeft
    onDragged?()
  }

  /// The drag was let go.
  func letGo() { onDragEnded?() }

  func apply(_ look: ListWindowLook) { self.look = look }
  func fit() { asked.append("fit") }
  func move(topLeft: CGPoint) { self.topLeft = topLeft; asked.append("move") }
  func show() { isShown = true; outOfSight = nil; asked.append("show") }
  func hide() { isShown = false; asked.append("hide") }
  func forget() { asked = [] }
}

/// Stands in for the menu bar item's button and keeps the picture the app's painter gave it. No
/// menu bar item is ever made.
@MainActor
final class FakeButton: MenuBarButtonSurface {
  var image: NSImage? { didSet { handed += 1 } }
  /// How many times it was handed a picture.
  private(set) var handed = 0
  /// What a screen reader would say of it.
  private(set) var spoken: String?

  func setAccessibilityLabel(_ accessibilityLabel: String?) { spoken = accessibilityLabel }
}

@MainActor
final class Rig {
  static let paths = AppPaths(home: "/home", bundleID: "local.accountlimits.AccountLimits")
  static let path = paths.listWindow
  static let laptop = ScreenArrangement([.init(frame: CGRect(x: 0, y: 0, width: 1440, height: 900), visible: CGRect(x: 0, y: 0, width: 1440, height: 875))])
  static let withMonitor = ScreenArrangement(laptop.screens + [.init(frame: CGRect(x: 1440, y: 0, width: 1920, height: 1080), visible: CGRect(x: 1440, y: 0, width: 1920, height: 1055))])
  /// The gauges of the design's ordinary day: the first is full, so its tone can be read.
  static let fractions = [1, 0.17, 0.3]

  let list = FakeList()
  let button = FakeButton()
  /// The app's own painter, drawing on the stand in button.
  let item: MenuBarItemPainter
  let files = FakeFiles()
  var screens = Rig.laptop
  var mouseDown = false
  var said: [String] = []

  init() {
    item = MenuBarItemPainter(button: button)
    item.show(fractions: Self.fractions)
  }

  /// The driver as the app makes it at launch, from what this Mac's file holds.
  func launch() -> ListWindowDriver {
    let loaded = ListWindowStore.atLaunch(files: files, paths: Self.paths)
    said.append(contentsOf: loaded.problems)
    let driver = ListWindowDriver(
      state: loaded.state, list: list, item: item,
      world: .init(
        screens: { self.screens },
        mouseIsDown: { self.mouseDown },
        save: { try loaded.save($0) },
        report: { self.said.append($0) }))
    driver.sync()
    return driver
  }

  /// The app quit and started again: new surfaces, the same file.
  func relaunched() -> (rig: Rig, driver: ListWindowDriver) {
    let next = Rig()
    next.files.contents = files.contents
    next.screens = screens
    return (next, next.launch())
  }

  /// A press on the menu bar item.
  func pressItem(_ driver: ListWindowDriver) {
    driver.itemPressed()
  }

  /// A whole drag of the list: the mouse goes down, the list is moved, and the mouse is let go.
  func drag(to topLeft: CGPoint) {
    mouseDown = true
    list.drag(to: topLeft)
    mouseDown = false
    list.letGo()
  }
}

/// A mouse held down on the list's window, as macOS reports it: where it is on the screen, and each
/// event's place measured in the window from where the window then is. Every event is handed
/// straight to the window, which is never shown: nothing is posted to the system.
@MainActor
final class Hand {
  let panel: FloatingListPanel
  private(set) var onScreen = CGPoint.zero

  init(on panel: FloatingListPanel) {
    self.panel = panel
    panel.mouseOnScreen = { [unowned self] in self.onScreen }
  }

  /// Presses at a point measured from the window's top left corner.
  func press(at point: CGPoint) throws {
    onScreen = CGPoint(x: panel.frame.minX + point.x, y: panel.frame.maxY - point.y)
    try send(.leftMouseDown)
  }

  /// Moves the held mouse across the screen, where y grows upward.
  func move(by step: CGVector) throws {
    onScreen = CGPoint(x: onScreen.x + step.dx, y: onScreen.y + step.dy)
    try send(.leftMouseDragged)
  }

  func letGo() throws {
    try send(.leftMouseUp)
  }

  private func send(_ type: NSEvent.EventType) throws {
    let inWindow = CGPoint(x: onScreen.x - panel.frame.minX, y: onScreen.y - panel.frame.minY)
    panel.sendEvent(try #require(NSEvent.mouseEvent(
      with: type, location: inWindow, modifierFlags: [], timestamp: 0,
      windowNumber: panel.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)))
  }
}

@MainActor
@Suite struct FloatingListTests {
  let list = CGSize(width: 470, height: 300)

  // MARK: R46, D30: starts open and pinned, each Mac its own

  @Test func theFirstStartShowsTheListWithItsPinOn() {
    let rig = Rig()
    let driver = rig.launch()
    #expect(driver.state == ListWindowState(open: true, pinned: true, places: driver.state.places))
    #expect(rig.list.isShown)
    #expect(rig.list.look == ListWindowLook.of(pinned: true))
    #expect(rig.said.isEmpty)
  }

  @Test func whetherTheListIsOpenAndWhetherItsPinIsOnAreKeptAcrossARestart() {
    let rig = Rig()
    let driver = rig.launch()
    driver.pinPressed()
    let pinOff = rig.relaunched()
    #expect(pinOff.driver.state.open && !pinOff.driver.state.pinned)
    #expect(pinOff.rig.list.isShown)
    #expect(pinOff.rig.list.look == ListWindowLook.of(pinned: false))

    pinOff.driver.pinPressed()
    pinOff.rig.pressItem(pinOff.driver)
    let closed = pinOff.rig.relaunched()
    #expect(!closed.driver.state.open && closed.driver.state.pinned)
  }

  @Test func theFileIsInThisMacsOwnFolderAndHoldsOnlyTheWindowsOwnFacts() throws {
    let paths = AppPaths(home: "/home", bundleID: "local.accountlimits.AccountLimits")
    #expect(paths.listWindow == "/home/Library/Application Support/local.accountlimits.AccountLimits/list-window.json")
    // Nothing the two Macs share is under the app's own folder: not the synced settings, not iCloud.
    for shared in ["/.claude", "/claude-config-sync", "/Mobile Documents", "/Library/Preferences"] {
      #expect(!paths.listWindow.contains(shared), "the file is under \(shared)")
    }
    let rig = Rig()
    _ = rig.launch()
    let written = try #require(rig.files.contents[Rig.path])
    let fields = try #require(try JSONSerialization.jsonObject(with: written) as? [String: Any])
    #expect(Set(fields.keys) == ["v", "open", "pinned", "places"])
  }

  @Test func aFileThatCannotBeReadStartsTheListOpenAndPinnedAndSaysWhy() {
    for damage in ["{not json", #"{"v":2,"open":false,"pinned":false,"places":{}}"#, #"{"v":1,"open":"no"}"#] {
      let rig = Rig()
      rig.files.contents[Rig.path] = Data(damage.utf8)
      let driver = rig.launch()
      #expect(driver.state.open && driver.state.pinned, "\(damage)")
      #expect(rig.said.count == 1, "\(damage): \(rig.said)")
      #expect(rig.said.first?.contains("list-window.json") == true, "\(rig.said)")
    }
    let unreadable = Rig()
    unreadable.files.readError[Rig.path] = "permission denied"
    _ = unreadable.launch()
    #expect(unreadable.said.first?.contains("permission denied") == true, "\(unreadable.said)")
  }

  @Test func aFileTheAppCannotUseIsKeptBesideItBeforeTheAppWritesANewOne() throws {
    for damage in ["{not json", #"{"v":2,"open":false,"pinned":false,"places":{},"more":1}"#] {
      let rig = Rig()
      rig.files.contents[Rig.path] = Data(damage.utf8)
      let driver = rig.launch()
      driver.pinPressed()
      #expect(rig.files.contents[Rig.paths.listWindowUnusable] == Data(damage.utf8), "\(damage) was not kept")
      // The app's own file is a new one it can read at the next start.
      let again = rig.relaunched()
      #expect(again.driver.state.open && !again.driver.state.pinned, "\(damage)")
      #expect(again.rig.said.isEmpty, "\(again.rig.said)")
      #expect(rig.said.count == 1 && rig.said[0].contains("list-window.unusable.json"), "\(rig.said)")
    }
  }

  @Test func aFileThatCouldNotBeReadIsNeverWrittenOver() throws {
    let before = Rig()
    let first = before.launch()
    first.pinPressed()
    before.pressItem(first)
    let good = try #require(before.files.contents[Rig.path])

    let rig = Rig()
    rig.files.contents[Rig.path] = good
    rig.files.readError[Rig.path] = "permission denied"
    // The list starts open with its pin on, which is not what the file holds, and the pin is switched.
    let driver = rig.launch()
    driver.pinPressed()
    #expect(driver.state.open && !driver.state.pinned)
    #expect(rig.files.contents[Rig.path] == good, "a file that could not be read was written over")
    #expect(rig.files.contents[Rig.paths.listWindowUnusable] == nil)
    #expect(rig.said.contains { $0.contains("left as it is") }, "\(rig.said)")

    // Once the file can be read again, the list is as that file says: closed, its pin off.
    rig.files.readError = [:]
    let again = rig.relaunched()
    #expect(!again.driver.state.open && !again.driver.state.pinned)
  }

  @Test func whenAFileTheAppCannotUseCannotBeKeptItIsNotWrittenOver() {
    let damage = Data(#"{"v":2,"open":false,"pinned":false,"places":{}}"#.utf8)
    let rig = Rig()
    rig.files.contents[Rig.path] = damage
    rig.files.writeError[Rig.paths.listWindowUnusable] = "disk full"
    let driver = rig.launch()
    driver.pinPressed()
    #expect(driver.state.open && !driver.state.pinned)
    #expect(rig.files.contents[Rig.path] == damage, "the only copy of the file was written over")
    #expect(rig.said.contains { $0.contains("disk full") }, "\(rig.said)")
  }

  @Test func aFileThatCannotBeWrittenIsSaidAndTheListStillDoesWhatWasAsked() {
    let rig = Rig()
    let driver = rig.launch()
    rig.files.writeError[Rig.path] = "disk full"
    rig.pressItem(driver)
    #expect(!driver.state.open)
    #expect(!rig.list.isShown)
    #expect(rig.said.contains { $0.contains("disk full") && $0.contains("list-window.json") }, "\(rig.said)")
  }

  // MARK: R47, D25, D36: only the menu bar item closes the list

  @Test func nothingButAPressOnTheMenuBarItemClosesOrOpensTheList() {
    let others: [ListWindowEvent] = [.pinPressed, .moved(topLeft: CGPoint(x: 40, y: 700), arrangement: Rig.laptop.key), .moved(topLeft: .zero, arrangement: "")]
    for open in [true, false] {
      for pinned in [true, false] {
        let state = ListWindowState(open: open, pinned: pinned, places: [:])
        for event in others { #expect(reduce(state, event).open == open, "\(event) with the list \(open ? "open" : "closed")") }
        #expect(reduce(state, .itemPressed(open ? .whollyInView : .notShowing)).open == !open)
        for sight in ListSight.allCases { #expect(reduce(state, .itemPressed(sight)).pinned == pinned, "\(sight)") }
      }
    }
  }

  @Test func theAppWatchesNoPressAndNoKeyThatCouldCloseTheList() throws {
    let wiring = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("AccountLimits/AccountLimitsApp.swift")
    let source = try String(contentsOf: wiring, encoding: .utf8)
    #expect(source.contains("ListWindowDriver"), "the app's wiring does not use the driver")
    for watcher in ["addGlobalMonitorForEvents", "addLocalMonitorForEvents", "cancelOperation", "keyDown", "orderOut", ".transient"] {
      #expect(!source.contains(watcher), "the app's wiring uses \(watcher)")
    }
  }

  @Test func theListDoesNotHideWhenTheAppStopsBeingTheActiveOne() {
    #expect(!FloatingListPanel().hidesOnDeactivate)
  }

  // MARK: R43, D32: the click, never the keyboard

  @Test func theListCanNeverTakeTheKeyboardAndStillTakesAClick() throws {
    let panel = FloatingListPanel()
    #expect(!panel.canBecomeKey)
    #expect(!panel.canBecomeMain)
    #expect(panel.styleMask.contains(.nonactivatingPanel))
    #expect(!panel.ignoresMouseEvents)
    #expect(!ListWindowLook.takesKeyboard)
    let wiring = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("AccountLimits/AccountLimitsApp.swift")
    let source = try String(contentsOf: wiring, encoding: .utf8)
    for taker in ["makeKeyAndOrderFront", "makeKey(", ".activate("] {
      #expect(!source.contains(taker), "the app's wiring uses \(taker)")
    }
  }

  @Test func theListHasNoTitleBarAndNoCloseControl() {
    let panel = FloatingListPanel()
    for part in [NSWindow.StyleMask.titled, .closable, .miniaturizable, .resizable] {
      #expect(!panel.styleMask.contains(part))
    }
    #expect(!ListWindowLook.closeControl)
  }

  // MARK: D33: shown in sharing

  @Test(arguments: [true, false])
  func theListShowsInScreenSharingRecordingsAndScreenshots(pinned: Bool) {
    let panel = FloatingListPanel()
    panel.apply(.of(pinned: pinned))
    #expect(panel.sharingType != .none)
    #expect(ListWindowLook.shownInSharing)
  }

  // MARK: R40, R41, R42, D28, D29: the pin

  @Test func whileThePinIsOnTheAppAsksForTheListAboveOtherAppsOnEverySpace() {
    let look = ListWindowLook.of(pinned: true)
    #expect(look.aboveOtherApps && look.onEverySpace)
    let panel = FloatingListPanel()
    panel.apply(look)
    #expect(panel.level == .floating)
    #expect(panel.collectionBehavior.contains(.canJoinAllSpaces))
    #expect(!panel.isVisible)
  }

  @Test(arguments: [true, false])
  func theAppNeverAsksForTheListOverAnAppInFullScreen(pinned: Bool) {
    #expect(!ListWindowLook.overFullScreenApps)
    let panel = FloatingListPanel()
    panel.apply(.of(pinned: pinned))
    #expect(!panel.collectionBehavior.contains(.fullScreenAuxiliary))
    #expect(panel.collectionBehavior.contains(.fullScreenNone))
  }

  @Test func withThePinOffTheAppAsksForAnOrdinaryWindowOthersCanCover() {
    let look = ListWindowLook.of(pinned: false)
    #expect(!look.aboveOtherApps && !look.onEverySpace)
    let panel = FloatingListPanel()
    panel.apply(.of(pinned: true))
    panel.apply(look)
    #expect(panel.level == .normal)
    #expect(!panel.collectionBehavior.contains(.canJoinAllSpaces))
  }

  @Test func switchingThePinOffLeavesTheListOpenWhereItIsAndBackOnPutsItAboveAgain() {
    let rig = Rig()
    let driver = rig.launch()
    let place = rig.list.topLeft
    rig.list.forget()

    driver.pinPressed()
    #expect(driver.state.open && !driver.state.pinned)
    #expect(rig.list.isShown)
    #expect(rig.list.topLeft == place)
    #expect(rig.list.asked.isEmpty, "the list was asked to \(rig.list.asked)")
    #expect(rig.list.look == ListWindowLook.of(pinned: false))

    driver.pinPressed()
    #expect(driver.state.open && driver.state.pinned)
    #expect(rig.list.isShown && rig.list.topLeft == place)
    #expect(rig.list.look == ListWindowLook.of(pinned: true))
  }

  // MARK: D26: the pin answers a press of the mouse

  /// A mouse event in the list's window, at a point measured from the window's top left corner.
  /// It is handed straight to the window, which is never shown: nothing is posted to the system.
  private func mouse(_ type: NSEvent.EventType, at point: CGPoint, in panel: FloatingListPanel) throws -> NSEvent {
    try #require(NSEvent.mouseEvent(
      with: type, location: CGPoint(x: point.x, y: panel.frame.height - point.y), modifierFlags: [], timestamp: 0,
      windowNumber: panel.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
  }

  @Test func aPressLetGoOnThePinSwitchesItAndAPressLetGoElsewhereDoesNot() throws {
    let panel = FloatingListPanel()
    panel.setContentSize(CGSize(width: 470, height: 300))
    var presses = 0
    panel.onPin = { presses += 1 }
    let onPin = CGPoint(x: 470 - 17 - 12, y: 13 + 10), elsewhere = CGPoint(x: 100, y: 150)
    #expect(PinLook.frame(listWidth: 470) == CGRect(x: 429, y: 13, width: 24, height: 20))
    #expect(panel.isOnPin(CGPoint(x: onPin.x, y: 300 - onPin.y)))
    #expect(!panel.isOnPin(CGPoint(x: elsewhere.x, y: 300 - elsewhere.y)))

    panel.sendEvent(try mouse(.leftMouseDown, at: onPin, in: panel))
    #expect(presses == 0, "the pin switched before the press was let go")
    panel.sendEvent(try mouse(.leftMouseUp, at: onPin, in: panel))
    #expect(presses == 1)

    panel.sendEvent(try mouse(.leftMouseDown, at: onPin, in: panel))
    panel.sendEvent(try mouse(.leftMouseDragged, at: elsewhere, in: panel))
    panel.sendEvent(try mouse(.leftMouseUp, at: elsewhere, in: panel))
    #expect(presses == 1, "a press let go outside the pin switched it")
    #expect(!panel.isVisible)
    #expect(PinLook.name == "Keep on top")
  }

  // MARK: R44, D31: a press and a move on the list drag it

  /// The list's real window over the real list, made as the app makes it and never shown.
  private func listWindow() throws -> FloatingListPanel {
    let model = try DesignFixture.load().listModel(windowFramesScenario)
    let panel = FloatingListPanel()
    let host = NSHostingController(rootView: ThemedFullListView(model: model, pinned: true, onPin: {}, onSettings: {}))
    host.sizingOptions = [.preferredContentSize]
    panel.contentViewController = host
    panel.hasSettingsButton = true
    panel.fit()
    panel.move(topLeft: CGPoint(x: 300, y: 700))
    return panel
  }

  /// A part of the list a drag can start on, as a point from the list's top left corner.
  enum Grip: String, CaseIterable, Sendable {
    case headingLine, aRowsName, aRowsGauge

    var point: CGPoint {
      let firstRow = ListMetrics.firstLine(columnLabels: true) + ListMetrics.rowHeight(carriesReset: false) / 2
      switch self {
      case .headingLine: return CGPoint(x: 100, y: ListMetrics.topInset + ListMetrics.headingLine / 2)
      case .aRowsName: return CGPoint(x: 60, y: firstRow)
      case .aRowsGauge: return CGPoint(x: 300, y: firstRow)
      }
    }
  }

  @Test(arguments: Grip.allCases)
  func aPressAndAMoveOnTheHeadingLineOrOnARowMoveTheList(grip: Grip) throws {
    let panel = try listWindow()
    let hand = Hand(on: panel)
    var moves = 0, ends = 0
    panel.onDragged = { moves += 1 }
    panel.onDragEnded = { ends += 1 }
    let start = panel.topLeft
    #expect(panel.size.width == ListMetrics.width && panel.size.height > 200, "the list was not laid out: \(panel.size)")
    #expect(panel.control(at: CGPoint(x: grip.point.x, y: panel.size.height - grip.point.y)) == nil)

    try hand.press(at: grip.point)
    #expect(panel.topLeft == start, "a press alone moved the list")
    try hand.move(by: CGVector(dx: 40, dy: -30))
    #expect(panel.topLeft == CGPoint(x: start.x + 40, y: start.y - 30), "a press and a move on \(grip.rawValue) left the list at \(panel.topLeft)")
    try hand.move(by: CGVector(dx: -55, dy: 12))
    #expect(panel.topLeft == CGPoint(x: start.x - 15, y: start.y - 18))
    #expect(moves == 2, "the list reported \(moves) moves of its drag")
    try hand.letGo()
    #expect(panel.topLeft == CGPoint(x: start.x - 15, y: start.y - 18), "letting go moved the list")
    #expect(ends == 1, "the list reported the end of its drag \(ends) times")
    #expect(!panel.isVisible)
  }

  // The app moves the list itself, so macOS is not also asked to move it by its background.
  @Test func onlyTheAppMovesTheListAndAPressLetGoWithNoMoveLeavesItWhereItIs() throws {
    let panel = try listWindow()
    let hand = Hand(on: panel)
    var moves = 0
    panel.onDragged = { moves += 1 }
    let start = panel.topLeft
    #expect(!panel.isMovableByWindowBackground)

    try hand.press(at: Grip.headingLine.point)
    try hand.letGo()
    #expect(panel.topLeft == start)
    #expect(moves == 0)
    // With no press held, a move of the mouse is nobody dragging.
    try hand.move(by: CGVector(dx: 25, dy: 25))
    #expect(panel.topLeft == start, "the list followed a mouse that was not pressed on it")
    #expect(moves == 0)
  }

  // The list grows and shrinks from its lower edge as rows come and go, and its place is its top
  // left corner, so that corner is what follows the mouse.
  @Test func aListThatGrowsWhileItIsDraggedKeepsItsTopLeftCornerWithTheMouse() throws {
    let panel = try listWindow()
    let hand = Hand(on: panel)
    let start = panel.topLeft
    try hand.press(at: Grip.headingLine.point)
    try hand.move(by: CGVector(dx: 10, dy: -10))
    var taller = panel.frame
    taller.size.height += 36
    panel.setFrame(taller, display: false)
    #expect(panel.topLeft == CGPoint(x: start.x + 10, y: start.y - 10 + 36), "the list did not grow from its lower edge")
    try hand.move(by: CGVector(dx: 5, dy: -5))
    #expect(panel.topLeft == CGPoint(x: start.x + 15, y: start.y - 15))
    try hand.letGo()
  }

  @Test(arguments: [FloatingListPanel.Control.pin, .settings])
  func aPressOnThePinOrTheSettingsButtonNeverDragsTheListAndStillWorksIt(control: FloatingListPanel.Control) throws {
    let panel = try listWindow()
    let hand = Hand(on: panel)
    var worked: [FloatingListPanel.Control] = [], moves = 0
    panel.onPin = { worked.append(.pin) }
    panel.onSettings = { worked.append(.settings) }
    panel.onDragged = { moves += 1 }
    let start = panel.topLeft
    let box = control == .pin ? PinLook.frame(listWidth: panel.size.width) : SettingsButtonLook.frame(list: panel.size)
    let on = CGPoint(x: box.midX, y: box.midY)
    #expect(panel.control(at: CGPoint(x: on.x, y: panel.size.height - on.y)) == control)

    try hand.press(at: on)
    try hand.move(by: CGVector(dx: -120, dy: -60))
    try hand.letGo()
    #expect(panel.topLeft == start, "a press on the \(control) dragged the list")
    #expect(moves == 0)
    #expect(worked.isEmpty, "a press let go off the \(control) worked it")

    try hand.press(at: on)
    try hand.letGo()
    #expect(worked == [control])
    #expect(panel.topLeft == start)
    #expect(!panel.isVisible)
  }

  // MARK: R71: a press closes the list only when all of it can be seen

  @Test func aPressWhileTheOpenListIsCoveredByAnotherAppsWindowBringsItForwardInsteadOfClosingIt() {
    let rig = Rig()
    let driver = rig.launch()
    #expect(rig.list.isShown && driver.state.open)
    driver.pinPressed()
    #expect(!driver.state.pinned)
    // The list is open and ordered in, and another app's window now covers it.
    rig.list.outOfSight = .whollyCovered
    rig.list.forget()
    rig.pressItem(driver)
    #expect(rig.list.isShown, "a press on the item closed a list the person could not see")
    #expect(driver.state.open, "a press on the item recorded a covered list as closed")
    #expect(rig.list.asked.last == "show", "the covered list was not put in front: \(rig.list.asked)")
    #expect(rig.list.sight == .whollyInView)
    #expect(rig.item.looksPressed, "the list is open, so the item looks pressed")
  }

  @Test func aPressClosesTheListOnlyWhenAllOfItCanBeSeenAndOtherwisePutsItInFront() {
    for pinned in [true, false] {
      for sight in ListSight.allCases {
        let rig = Rig()
        let driver = rig.launch()
        if !pinned { driver.pinPressed() }
        if sight == .notShowing { rig.pressItem(driver) } else if sight != .whollyInView { rig.list.outOfSight = sight }
        #expect(rig.list.sight == sight, "the stand in was not put in \(sight)")
        rig.list.forget()
        rig.pressItem(driver)
        let what = "\(sight), pin \(pinned ? "on" : "off")"
        #expect(driver.state.pinned == pinned, "\(what)")
        if sight == .whollyInView {
          #expect(!driver.state.open, "\(what): a list wholly in view was not closed")
          #expect(rig.list.asked == ["hide"], "\(what): \(rig.list.asked)")
          #expect(!rig.item.looksPressed, "\(what)")
        } else {
          #expect(driver.state.open, "\(what): the press left the list closed")
          #expect(rig.list.sight == .whollyInView, "\(what): the list was not put in front")
          #expect(rig.list.asked.last == "show", "\(what): \(rig.list.asked)")
          #expect(rig.item.looksPressed, "\(what): the list is open, so the item looks pressed")
          // Now all of it can be seen, so the next press closes it and the one after opens it.
          rig.pressItem(driver)
          #expect(!driver.state.open && !rig.list.isShown, "\(what): the next press did not close it")
          rig.pressItem(driver)
          #expect(driver.state.open && rig.list.sight == .whollyInView, "\(what): the press after did not open it")
        }
      }
    }
  }

  @Test func aPressLeavesTheListOpenUnlessItWasOpenAndWhollyInView() {
    for open in [true, false] {
      for pinned in [true, false] {
        for sight in ListSight.allCases {
          let after = reduce(ListWindowState(open: open, pinned: pinned, places: [:]), .itemPressed(sight))
          #expect(after.open == !(open && sight == .whollyInView), "\(open ? "open" : "closed"), pin \(pinned ? "on" : "off"), \(sight)")
        }
      }
    }
  }

  @Test func aPressOnAListOnAnotherDesktopOrdersItInAgainAndACoveredOneOnlyComesToTheFront() {
    let asked: [ListSight: [String]] = [
      .onAnotherDesktop: ["hide", "show"], .partlyCovered: ["show"], .whollyCovered: ["show"],
    ]
    for (sight, expected) in asked {
      let rig = Rig()
      let driver = rig.launch()
      driver.pinPressed()
      rig.list.outOfSight = sight
      rig.list.forget()
      rig.pressItem(driver)
      #expect(rig.list.asked == expected, "\(sight): \(rig.list.asked)")
      #expect(driver.state.open && rig.list.sight == .whollyInView, "\(sight)")
      #expect(rig.item.looksPressed, "\(sight)")
    }
  }

  @Test func whatAPressAsksOfTheWindowIsAFunctionOfWhatCouldBeSeen() {
    for open in [true, false] {
      for sight in ListSight.allCases {
        let expected: ListWindowMove =
          switch sight {
          case .notShowing: .none
          case .whollyInView: open ? .none : .toFront
          case .partlyCovered, .whollyCovered: .toFront
          case .onAnotherDesktop: .ontoThisDesktop
          }
        #expect(itemPressMove(listOpen: open, sight: sight) == expected, "\(open ? "open" : "closed"), \(sight)")
      }
    }
  }

  @Test func aPressOnAListThatMacOSHidWhileItWasOpenShowsIt() {
    let rig = Rig()
    let driver = rig.launch()
    rig.list.isShown = false
    rig.pressItem(driver)
    #expect(driver.state.open)
    #expect(rig.list.sight == .whollyInView)
  }

  static let listFrame = CGRect(x: 954, y: 35, width: 470, height: 316)

  @Test func aWindowAboveCoversTheListOnlyWhenItOverlapsItIsNotSeeThroughAndIsBelowTheDock() {
    let frame = Self.listFrame
    let cases: [(String, WindowAbove, listLayer: Int, covers: Bool)] = [
      ("an ordinary window over part of it", .init(frame: CGRect(x: 1200, y: 200, width: 800, height: 600), layer: 0, alpha: 1), 0, true),
      ("an ordinary window over all of it", .init(frame: CGRect(x: 0, y: 0, width: 1440, height: 900), layer: 0, alpha: 1), 0, true),
      ("a floating window over an unpinned list", .init(frame: frame, layer: 3, alpha: 1), 0, true),
      ("a half see-through window", .init(frame: frame, layer: 0, alpha: 0.5), 0, true),
      ("a window above that does not overlap it", .init(frame: CGRect(x: 0, y: 35, width: 400, height: 300), layer: 0, alpha: 1), 0, false),
      ("a window that only touches its edge", .init(frame: CGRect(x: 554, y: 35, width: 400, height: 300), layer: 0, alpha: 1), 0, false),
      ("the Dock's window, the whole screen", .init(frame: CGRect(x: 0, y: 0, width: 1440, height: 900), layer: 20, alpha: 1), 0, false),
      ("the menu bar", .init(frame: CGRect(x: 0, y: 0, width: 1440, height: 900), layer: 24, alpha: 1), 0, false),
      ("a wholly see-through window", .init(frame: frame, layer: 0, alpha: 0), 0, false),
      ("a window below the list's level", .init(frame: frame, layer: -1, alpha: 1), 0, false),
      ("an ordinary window under a pinned list", .init(frame: frame, layer: 0, alpha: 1), 3, false),
      ("a floating window over a pinned list", .init(frame: frame, layer: 3, alpha: 1), 3, true),
    ]
    for (what, window, listLayer, covers) in cases {
      #expect(ListSightReading.covers(window, list: frame, listLayer: listLayer) == covers, "\(what)")
    }
  }

  @Test func theListsSightIsReadFromMacOSsAnswersAndTheWindowsAboveOnlyWhenNeeded() {
    let frame = Self.listFrame
    let over = WindowAbove(frame: CGRect(x: 1200, y: 200, width: 800, height: 600), layer: 0, alpha: 1)
    let harmless = [
      WindowAbove(frame: CGRect(x: 0, y: 0, width: 1440, height: 900), layer: 20, alpha: 1),
      WindowAbove(frame: frame, layer: 0, alpha: 0),
      WindowAbove(frame: CGRect(x: 0, y: 35, width: 400, height: 300), layer: 0, alpha: 1),
    ]
    var read = 0
    func sight(shown: Bool = true, space: Bool = true, visible: Bool = true, layer: Int = 0, _ above: [WindowAbove] = []) -> ListSight {
      ListSightReading.sight(shown: shown, onActiveSpace: space, anyPartVisible: visible, listFrame: frame, listLayer: layer) {
        read += 1
        return above
      }
    }
    #expect(sight(shown: false, space: false, visible: false, [over]) == .notShowing)
    #expect(sight(space: false, visible: false, [over]) == .onAnotherDesktop)
    #expect(sight(visible: false, [over]) == .whollyCovered)
    #expect(read == 0, "the windows above were read when macOS's own answer settled it")
    #expect(sight(harmless + [over]) == .partlyCovered)
    #expect(sight(harmless) == .whollyInView)
    #expect(sight() == .whollyInView)
    #expect(read == 3)
  }

  @Test func aPressOnAPinnedListInViewStillClosesIt() {
    // With the pin on the list floats above other apps' windows, which therefore never cover it.
    let underIt = WindowAbove(frame: Self.listFrame, layer: 0, alpha: 1)
    let sight = ListSightReading.sight(shown: true, onActiveSpace: true, anyPartVisible: true, listFrame: Self.listFrame, listLayer: 3) { [underIt] }
    #expect(sight == .whollyInView)
    #expect(!reduce(.firstStart, .itemPressed(sight)).open)
  }

  @Test func aListThatWasNeverShownReadsAsNotShowing() {
    #expect(FloatingListPanel().sight == .notShowing)
  }

  @Test func readingWhatCoversTheListNeverReadsAWindowsNameOrPictureOrAsksForPermission() throws {
    let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("AccountLimitsCore/FloatingList.swift")
    let source = try String(contentsOf: file, encoding: .utf8)
    #expect(source.contains("CGWindowListCopyWindowInfo"), "the list's window does not read the windows above it")
    for forbidden in [
      "kCGWindowName", "kCGWindowOwnerName", "CGWindowListCreateImage", "ScreenCaptureKit", "SCShareableContent",
      "CGPreflightScreenCaptureAccess", "CGRequestScreenCaptureAccess", "AXIsProcessTrusted",
    ] {
      #expect(!source.contains(forbidden), "the list's window uses \(forbidden)")
    }
  }

  // MARK: R45, D34: closed stays closed

  @Test func aListThatWasClosedStaysClosedAcrossRestartsUntilTheItemIsPressed() {
    let rig = Rig()
    let driver = rig.launch()
    rig.pressItem(driver)
    #expect(!rig.list.isShown)

    var again = rig.relaunched()
    #expect(!again.driver.state.open)
    #expect(!again.rig.list.isShown)
    #expect(!again.rig.list.asked.contains("show"))
    again = again.rig.relaunched()
    #expect(!again.rig.list.isShown)

    again.rig.pressItem(again.driver)
    #expect(again.driver.state.open)
    #expect(again.rig.list.isShown)
    #expect(again.rig.relaunched().rig.list.isShown)
  }

  // MARK: R44, D31: where the list opens

  @Test func theListsFirstPlaceIsTheTopRightTenUnderTheMenuBarAndSixteenFromTheEdge() {
    let rig = Rig()
    _ = rig.launch()
    #expect(rig.list.topLeft == CGPoint(x: 1440 - 16 - 470, y: 875 - 10))
    #expect(rig.list.asked == ["fit", "move", "show"], "the list is sized, then placed, then shown: \(rig.list.asked)")
    #expect(ListPlacement.firstPlace(list: list, visible: Rig.withMonitor.screens[1].visible) == CGPoint(x: 3360 - 16 - 470, y: 1055 - 10))
  }

  @Test func aDragIsNotFoughtWhileTheMouseIsDownAndTheListOpensThereAfterARestart() throws {
    let rig = Rig()
    let driver = rig.launch()
    let put = CGPoint(x: 120, y: 640)

    rig.mouseDown = true
    rig.list.drag(to: CGPoint(x: 400, y: 700))
    rig.list.forget()
    driver.sync()
    #expect(rig.list.asked.isEmpty, "the list was asked to \(rig.list.asked) during a drag")
    rig.list.drag(to: put)
    rig.mouseDown = false
    rig.list.letGo()
    #expect(rig.list.topLeft == put)
    #expect(driver.state.places[Rig.laptop.key]?.point == put)

    let again = rig.relaunched()
    #expect(again.rig.list.topLeft == put)
    // Closed and opened again on the same run, it is where it was put.
    again.rig.pressItem(again.driver)
    again.rig.list.topLeft = CGPoint(x: -1, y: -1)
    again.rig.pressItem(again.driver)
    #expect(again.rig.list.topLeft == put)
  }

  @Test func aMoveThatIsNotADragIsPutBackWhereTheListWasPut() {
    let rig = Rig()
    let driver = rig.launch()
    let place = rig.list.topLeft
    // The list grew, which moves its top left corner with no press of the mouse.
    rig.list.topLeft = CGPoint(x: place.x, y: place.y + 36)
    driver.sync()
    #expect(rig.list.topLeft == place)
    #expect(driver.state.places[Rig.laptop.key]?.point == place, "a move that was no drag was remembered as where the list was put")
  }

  @Test func aListDraggedPartlyOffAScreenIsBroughtWhollyBackOnWhenTheDragEnds() {
    let rig = Rig()
    let driver = rig.launch()
    rig.mouseDown = true
    rig.list.drag(to: CGPoint(x: 1300, y: 120))
    #expect(rig.list.topLeft == CGPoint(x: 1300, y: 120), "the list was pulled back while it was being dragged")
    rig.mouseDown = false
    rig.list.letGo()
    #expect(rig.list.topLeft == CGPoint(x: 1440 - 470, y: 300))
    #expect(driver.state.places[Rig.laptop.key]?.point == CGPoint(x: 1440 - 470, y: 300))
    #expect(rig.relaunched().rig.list.topLeft == CGPoint(x: 1440 - 470, y: 300))
  }

  // The mouse can be up before the window is handed the last move of a drag.
  @Test func aDragsLastMoveIsKeptWhenTheMouseIsAlreadyUp() {
    let rig = Rig()
    let driver = rig.launch()
    let put = CGPoint(x: 200, y: 600)
    rig.mouseDown = false
    rig.list.drag(to: put)
    rig.list.letGo()
    #expect(rig.list.topLeft == put)
    driver.sync()
    #expect(rig.list.topLeft == put)
    #expect(rig.relaunched().rig.list.topLeft == put)
  }

  @Test func aPlaceIsRememberedForEachArrangementOfScreens() {
    let rig = Rig()
    let driver = rig.launch()
    let onLaptop = CGPoint(x: 200, y: 500)
    rig.drag(to: onLaptop)

    rig.screens = Rig.withMonitor
    driver.sync()
    #expect(rig.list.topLeft == ListPlacement.firstPlace(list: rig.list.size, visible: Rig.laptop.screens[0].visible), "an arrangement never seen starts at the first place on the main screen")
    let onMonitor = CGPoint(x: 2000, y: 900)
    rig.drag(to: onMonitor)

    rig.screens = Rig.laptop
    driver.sync()
    #expect(rig.list.topLeft == onLaptop)
    rig.screens = Rig.withMonitor
    driver.sync()
    #expect(rig.list.topLeft == onMonitor)
    #expect(Rig.laptop.key != Rig.withMonitor.key)
  }

  @Test func aPlaceOnAScreenThatIsGoneComesBackWhollyOnTheMainScreen() {
    let gone = CGPoint(x: 2000, y: 900)
    let back = ListPlacement.topLeft(remembered: gone, list: list, screens: Rig.laptop)
    #expect(back == CGPoint(x: 1440 - 470, y: 875))
  }

  @Test func aListLargerThanItsScreenKeepsItsTopLeftCornerOn() {
    let small = ScreenArrangement([.init(frame: CGRect(x: 0, y: 0, width: 400, height: 250), visible: CGRect(x: 0, y: 0, width: 400, height: 225))])
    #expect(ListPlacement.topLeft(remembered: CGPoint(x: 90, y: 100), list: list, screens: small) == CGPoint(x: 0, y: 225))
    #expect(ListPlacement.topLeft(remembered: nil, list: list, screens: small) == CGPoint(x: 0, y: 225))
  }

  @Test func withNoScreenKnownTheListStaysWhereItWasPut() {
    let none = ScreenArrangement([])
    #expect(ListPlacement.topLeft(remembered: CGPoint(x: 5, y: 6), list: list, screens: none) == CGPoint(x: 5, y: 6))
    #expect(ListPlacement.topLeft(remembered: nil, list: list, screens: none) == .zero)
  }

  @Test func whereverTheListWasPutAndWhateverScreensAreConnectedItOpensWhollyOnAScreen() {
    var random = Seeded(4033)
    for run in 0..<3000 {
      var screens: [ScreenArrangement.Screen] = []
      var x: CGFloat = CGFloat(Int.random(in: -3000...0, using: &random))
      for _ in 0..<Int.random(in: 1...3, using: &random) {
        let size = CGSize(width: CGFloat(Int.random(in: 800...3840, using: &random)), height: CGFloat(Int.random(in: 600...2160, using: &random)))
        let y = CGFloat(Int.random(in: -1200...1200, using: &random))
        let frame = CGRect(origin: CGPoint(x: x, y: y), size: size)
        let dock = CGFloat(Int.random(in: 0...90, using: &random)), bar = CGFloat(Int.random(in: 24...40, using: &random))
        screens.append(.init(frame: frame, visible: CGRect(x: frame.minX, y: frame.minY + dock, width: frame.width, height: frame.height - dock - bar)))
        x += size.width
      }
      let arrangement = ScreenArrangement(screens)
      let size = CGSize(width: Bool.random(using: &random) ? 470 : 548, height: CGFloat(Int.random(in: 60...460, using: &random)))
      let remembered: CGPoint? = Int.random(in: 0...4, using: &random) == 0
        ? nil : CGPoint(x: CGFloat(Int.random(in: -6000...9000, using: &random)), y: CGFloat(Int.random(in: -3000...4000, using: &random)))

      let at = ListPlacement.topLeft(remembered: remembered, list: size, screens: arrangement)
      let rect = CGRect(x: at.x, y: at.y - size.height, width: size.width, height: size.height)
      #expect(screens.contains { $0.visible.contains(rect) }, "run \(run): the list at \(rect) is on no screen of \(screens.map(\.visible))")
      // A place already wholly on a screen is where the list opens.
      if let remembered {
        let was = CGRect(x: remembered.x, y: remembered.y - size.height, width: size.width, height: size.height)
        if screens.contains(where: { $0.visible.contains(was) }) { #expect(at == remembered, "run \(run)") }
      }
    }
  }
}
