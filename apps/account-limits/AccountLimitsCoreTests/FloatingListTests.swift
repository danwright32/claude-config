import AppKit
import Foundation
import SwiftUI
import Testing
@testable import AccountLimitsCore

// The list as a window that stays open: what the app asks of macOS for it, where it opens, how a
// press and a move drag it, what it remembers, and what the menu bar item is asked to show
// meanwhile. A test here can prove what the app asks for and never what macOS then draws, so no
// window is ever shown: the real panel is only read and handed mouse events directly, and
// everything that would show one goes through the two stand ins below.

/// Stands in for the list's window and keeps what the driver asked of it.
@MainActor
final class FakeList: ListWindowSurface {
  var isShown = false
  var topLeft = CGPoint(x: -1, y: -1)
  var size = CGSize(width: 470, height: 300)
  private(set) var look: ListWindowLook?
  private(set) var asked: [String] = []
  var onDragged: (() -> Void)?
  var onDragEnded: (() -> Void)?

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
  func show() { isShown = true; asked.append("show") }
  func hide() { isShown = false; asked.append("hide") }
  func forget() { asked = [] }
}

/// Stands in for the menu bar item as macOS 27.2 was measured to treat it: a press shows the
/// pressed look by itself and clears it once the press's action returns, whatever the action asked.
@MainActor
final class FakeItem: MenuBarItemSurface {
  private(set) var looksPressed = false

  func setPressed(_ pressed: Bool) { looksPressed = pressed }

  func press(_ action: () -> Void) {
    looksPressed = true
    action()
    looksPressed = false
  }

  /// macOS dropping the look for a reason of its own.
  func drop() { looksPressed = false }
}

@MainActor
final class Rig {
  static let paths = AppPaths(home: "/home", bundleID: "local.accountlimits.AccountLimits")
  static let path = paths.listWindow
  static let laptop = ScreenArrangement([.init(frame: CGRect(x: 0, y: 0, width: 1440, height: 900), visible: CGRect(x: 0, y: 0, width: 1440, height: 875))])
  static let withMonitor = ScreenArrangement(laptop.screens + [.init(frame: CGRect(x: 1440, y: 0, width: 1920, height: 1080), visible: CGRect(x: 1440, y: 0, width: 1920, height: 1055))])

  let list = FakeList()
  let item = FakeItem()
  let files = FakeFiles()
  var screens = Rig.laptop
  var mouseDown = false
  var said: [String] = []
  private var turns: [@MainActor () -> Void] = []

  /// The driver as the app makes it at launch, from what this Mac's file holds.
  func launch() -> ListWindowDriver {
    let loaded = ListWindowStore.atLaunch(files: files, paths: Self.paths)
    said.append(contentsOf: loaded.problems)
    let driver = ListWindowDriver(
      state: loaded.state, list: list, item: item,
      world: .init(
        screens: { self.screens },
        mouseIsDown: { self.mouseDown },
        nextTurn: { self.turns.append($0) },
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

  /// Runs what was put off to the next turn of the main loop.
  func nextTurn() {
    let due = turns
    turns = []
    due.forEach { $0() }
  }

  /// A press on the menu bar item, as macOS delivers it.
  func pressItem(_ driver: ListWindowDriver) {
    item.press { driver.itemPressed() }
    nextTurn()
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
        #expect(reduce(state, .itemPressed).open == !open)
        #expect(reduce(state, .itemPressed).pinned == pinned)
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

  // MARK: R48, D35: the menu bar item's pressed look

  @Test func theItemIsAskedToLookPressedExactlyWhileTheListIsOpen() {
    let rig = Rig()
    let driver = rig.launch()
    #expect(rig.item.looksPressed, "at the first start, with the list open")
    #expect(menuBarItemLooksPressed(listOpen: true) && !menuBarItemLooksPressed(listOpen: false))

    driver.pinPressed()
    #expect(rig.item.looksPressed, "with the pin off")
    driver.pinPressed()
    #expect(rig.item.looksPressed, "with the pin back on")

    rig.pressItem(driver)
    #expect(!rig.item.looksPressed, "with the list closed")
    let closed = rig.relaunched()
    #expect(!closed.rig.item.looksPressed, "after a restart with the list closed")

    closed.rig.pressItem(closed.driver)
    #expect(closed.rig.item.looksPressed, "with the list open again")
    #expect(closed.rig.relaunched().rig.item.looksPressed, "after a restart with the list open")
  }

  // macOS clears the pressed look when a press's action returns, so asking inside the action is lost.
  @Test func afterAPressThePressedLookIsAskedForAgainOnTheNextTurnOfTheMainLoop() {
    let rig = Rig()
    let driver = rig.launch()
    rig.pressItem(driver)
    #expect(!driver.state.open)

    rig.item.press { driver.itemPressed() }
    #expect(driver.state.open)
    #expect(!rig.item.looksPressed, "the stand in did not clear the look as macOS does")
    rig.nextTurn()
    #expect(rig.item.looksPressed)
  }

  @Test func aPressedLookThatWasDroppedIsAskedForAgainAtTheNextRedraw() {
    let rig = Rig()
    let driver = rig.launch()
    rig.item.drop()
    driver.sync()
    #expect(rig.item.looksPressed)

    rig.pressItem(driver)
    rig.item.setPressed(true)
    driver.sync()
    #expect(!rig.item.looksPressed, "a closed list's item is put back at rest")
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
    driver.listMoved()
    driver.sync()
    #expect(rig.list.topLeft == place)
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
