import AppKit

// The list as a window that stays open: whether it is open, whether its pin keeps it above other
// apps, where it sits, what this Mac remembers of that, and what the menu bar item shows meanwhile.
// All of it is decided here, so the app's wiring only hands over the real window, the real menu bar
// item and the real screens. What macOS then does with what is asked of it is not decided here.

/// The screens connected, each as its whole frame and the part of it a window may cover, in the
/// screen space macOS uses, where y grows upward. The main screen comes first.
public struct ScreenArrangement: Equatable, Sendable {
  public struct Screen: Equatable, Sendable {
    public let frame: CGRect
    public let visible: CGRect

    public init(frame: CGRect, visible: CGRect) {
      self.frame = frame
      self.visible = visible
    }
  }

  public let screens: [Screen]

  public init(_ screens: [Screen]) {
    self.screens = screens
  }

  /// Names the arrangement: the same screens in the same places give the same key, whatever order
  /// macOS lists them in and wherever the Dock is.
  public var key: String {
    screens.map(\.frame)
      .sorted { ($0.minX, $0.minY, $0.width, $0.height) < ($1.minX, $1.minY, $1.width, $1.height) }
      .map { "\(Int($0.minX)),\(Int($0.minY)),\(Int($0.width)),\(Int($0.height))" }
      .joined(separator: "|")
  }
}

/// What this Mac remembers of the list's window.
public struct ListWindowState: Equatable, Sendable, Codable {
  /// The list's top left corner.
  public struct Place: Equatable, Sendable, Codable {
    public var x: Double
    public var y: Double

    public init(_ point: CGPoint) {
      x = Double(point.x)
      y = Double(point.y)
    }

    public var point: CGPoint { CGPoint(x: x, y: y) }
  }

  public var open: Bool
  /// Whether the list stays above other apps' windows.
  public var pinned: Bool
  /// Where the list was last put, for each arrangement of screens it was put on.
  public var places: [String: Place]

  public init(open: Bool, pinned: Bool, places: [String: Place]) {
    self.open = open
    self.pinned = pinned
    self.places = places
  }

  /// A Mac that has never run this: the list open, its pin on, nowhere remembered.
  public static let firstStart = ListWindowState(open: true, pinned: true, places: [:])
}

/// How much of the list the person can see, as its window reports it at the moment of a press.
public enum ListSight: Equatable, Sendable, CaseIterable {
  case notShowing
  case whollyInView
  case partlyCovered
  case whollyCovered
  case onAnotherDesktop
}

/// A window macOS lists above the list's own, as the window server describes it: where it is, its
/// layer and how see-through it is. Never its name, its owner's name or what it shows.
public struct WindowAbove: Equatable, Sendable {
  /// In the window server's screen space, where y grows downward from the top of the main screen.
  public let frame: CGRect
  public let layer: Int
  /// 0 is wholly see-through.
  public let alpha: Double

  public init(frame: CGRect, layer: Int, alpha: Double) {
    self.frame = frame
    self.layer = layer
    self.alpha = alpha
  }
}

public enum ListSightReading {
  /// The Dock's layer. The Dock's window spans the screen and is mostly see-through, and the menu
  /// bar sits above it, so nothing at this layer or higher counts as covering the list.
  public static let dockLayer = 20

  /// Whether a window above the list hides some of it.
  public static func covers(_ window: WindowAbove, list: CGRect, listLayer: Int) -> Bool {
    window.layer >= listLayer && window.layer < dockLayer && window.alpha > 0 && !window.frame.intersection(list).isEmpty
  }

  /// The list's sight from macOS's answers. `anyPartVisible` is the window server's own answer, false
  /// when the list is wholly covered; `listFrame` is in the same space as the windows above, which
  /// are read only when nothing earlier settles the answer.
  public static func sight(
    shown: Bool, onActiveSpace: Bool, anyPartVisible: Bool, listFrame: CGRect, listLayer: Int, above: () -> [WindowAbove]
  ) -> ListSight {
    guard shown else { return .notShowing }
    guard onActiveSpace else { return .onAnotherDesktop }
    guard anyPartVisible else { return .whollyCovered }
    return above().contains { covers($0, list: listFrame, listLayer: listLayer) } ? .partlyCovered : .whollyInView
  }
}

public enum ListWindowEvent: Equatable, Sendable {
  /// A press on the menu bar item, with what the person could then see of the list.
  case itemPressed(ListSight)
  case pinPressed
  /// The list was put somewhere while these screens were connected.
  case moved(topLeft: CGPoint, arrangement: String)
}

/// Whether a press on the menu bar item leaves the list open: it closes only a list the person can
/// see all of, and every other press ends with the list open and in front.
public func itemPressLeavesOpen(listOpen: Bool, sight: ListSight) -> Bool {
  !(listOpen && sight == .whollyInView)
}

/// What a press asks of the list's window beyond what `sync` does for the open state.
public enum ListWindowMove: Equatable, Sendable {
  case none
  case toFront
  /// Off the screen and in again: macOS orders a window in on the desktop in use.
  case ontoThisDesktop
}

public func itemPressMove(listOpen: Bool, sight: ListSight) -> ListWindowMove {
  guard itemPressLeavesOpen(listOpen: listOpen, sight: sight), sight != .notShowing else { return .none }
  return sight == .onAnotherDesktop ? .ontoThisDesktop : .toFront
}

/// A press on the menu bar item is the one thing that opens or closes the list.
public func reduce(_ state: ListWindowState, _ event: ListWindowEvent) -> ListWindowState {
  var next = state
  switch event {
  case .itemPressed(let sight): next.open = itemPressLeavesOpen(listOpen: state.open, sight: sight)
  case .pinPressed: next.pinned.toggle()
  case .moved(let topLeft, let arrangement): next.places[arrangement] = .init(topLeft)
  }
  return next
}

/// What the app asks of macOS for the list's window.
public struct ListWindowLook: Equatable, Sendable {
  /// Above the windows of other apps, where an ordinary window is among them.
  public let aboveOtherApps: Bool
  public let onEverySpace: Bool

  public static let overFullScreenApps = false
  public static let takesKeyboard = false
  public static let closeControl = false
  public static let shownInSharing = true

  public static func of(pinned: Bool) -> ListWindowLook {
    ListWindowLook(aboveOtherApps: pinned, onEverySpace: pinned)
  }
}

/// Whether the menu bar item looks pressed, in its box.
public func menuBarItemLooksPressed(listOpen: Bool) -> Bool {
  listOpen
}

/// The pin at the end of the list's heading line: the switch that keeps the list above other apps.
public struct PinLook: Equatable, Sendable {
  /// The pin shows no words, so this is its name for a tooltip and a screen reader.
  public static let name = "Keep on top"
  public static let size = CGSize(width: 24, height: 20)
  /// The pin's drawing inside its box, and how far it stands from the box's left and top.
  public static let drawing: CGFloat = 14
  public static let drawingInset = CGPoint(x: 5, y: 3)

  /// On, a filled box with a solid pin; off, an empty box with the pin as an outline.
  public let solid: Bool
  public let tone: RGBA
  public let fill: RGBA?
  public let edge: RGBA
  /// What a screen reader says the switch is set to.
  public let spoken: String

  public static func of(pinned: Bool, palette: Palette) -> PinLook {
    PinLook(
      solid: pinned, tone: pinned ? palette.blue : palette.quiet, fill: pinned ? palette.buttonFill : nil,
      edge: palette.buttonEdge, spoken: pinned ? "on" : "off")
  }

  /// The pin's box in a list of this width, measured from the list's top left corner with y
  /// growing downward: its right edge on the heading line's right end, its top on that line's top.
  public static func frame(listWidth: CGFloat) -> CGRect {
    CGRect(x: listWidth - ListMetrics.sideInset - size.width, y: ListMetrics.topInset, width: size.width, height: size.height)
  }
}

public enum ListPlacement {
  /// The first place's distance under the menu bar and from the screen's right edge.
  public static let underMenuBar: CGFloat = 10
  public static let fromRightEdge: CGFloat = 16

  /// The top left corner of a list never put anywhere: the top right of the part of the screen a
  /// window may cover.
  public static func firstPlace(list: CGSize, visible: CGRect) -> CGPoint {
    CGPoint(x: visible.maxX - fromRightEdge - list.width, y: visible.maxY - underMenuBar)
  }

  /// The list's top left corner as it opens: where it was last put, moved only as far as brings
  /// all of it onto a screen. A list on no screen that is connected comes back on the main one,
  /// and a list larger than its screen keeps its top left corner on, where the heading and the
  /// names start. With no screen known there is nothing to keep it on.
  public static func topLeft(remembered: CGPoint?, list: CGSize, screens: ScreenArrangement) -> CGPoint {
    guard let main = screens.screens.first else { return remembered ?? .zero }
    guard let remembered else { return kept(firstPlace(list: list, visible: main.visible), list: list, on: main.visible) }
    let rect = CGRect(x: remembered.x, y: remembered.y - list.height, width: list.width, height: list.height)
    var home = main.visible
    var most: CGFloat = 0
    for screen in screens.screens {
      let shared = screen.visible.intersection(rect)
      let area = shared.isNull ? 0 : shared.width * shared.height
      if area > most {
        most = area
        home = screen.visible
      }
    }
    return kept(remembered, list: list, on: home)
  }

  private static func kept(_ topLeft: CGPoint, list: CGSize, on visible: CGRect) -> CGPoint {
    CGPoint(
      x: max(visible.minX, min(topLeft.x, visible.maxX - list.width)),
      y: min(visible.maxY, max(topLeft.y, visible.minY + list.height)))
  }
}

/// This Mac's file for the list's window. It is read once at launch and written whole.
public enum ListWindowStore {
  public static let version = 1

  public struct Loaded: Equatable, Sendable {
    public let state: ListWindowState
    /// Why the file could not be used, when it is there and could not.
    public let problem: String?
    /// The bytes of a file that was read and could not be used.
    public let unusable: Data?
    /// Whether a file may be there that could not be read at all.
    public let unread: Bool

    init(state: ListWindowState, problem: String? = nil, unusable: Data? = nil, unread: Bool = false) {
      self.state = state
      self.problem = problem
      self.unusable = unusable
      self.unread = unread
    }
  }

  struct CouldNotWrite: Error, CustomStringConvertible {
    let description: String
  }

  private struct File: Codable {
    var v: Int
    var open: Bool
    var pinned: Bool
    var places: [String: ListWindowState.Place]
  }

  /// No file is a Mac's first start. A file that cannot be used also starts the list open and
  /// pinned, where it can be seen, and says why.
  public static func load(files: FileStore, path: String) -> Loaded {
    let data: Data?
    do { data = try files.read(path) } catch {
      return Loaded(state: .firstStart, problem: "could not read \(path): \(error.localizedDescription), so the list starts open with its pin on", unread: true)
    }
    guard let data else { return Loaded(state: .firstStart) }
    guard let file = try? JSONDecoder().decode(File.self, from: data) else {
      return Loaded(state: .firstStart, problem: "\(path) is not a list window file this app can read, so the list starts open with its pin on", unusable: data)
    }
    guard file.v == version else {
      return Loaded(
        state: .firstStart, problem: "\(path) is version \(file.v) and this app reads version \(version), so the list starts open with its pin on",
        unusable: data)
    }
    return Loaded(state: ListWindowState(open: file.open, pinned: file.pinned, places: file.places))
  }

  /// What the app starts from, and the one way it writes the file for the rest of this run.
  public struct AtLaunch: Sendable {
    public let state: ListWindowState
    /// What to say about a file that is there and could not be used.
    public let problems: [String]
    public let save: @Sendable (ListWindowState) throws -> Void
  }

  /// Reads the file as the app starts. A file that is there and cannot be used may be one another
  /// version of the app wrote, or a good one that could not be read this once, so the app never
  /// replaces the only copy of it: a file it read is first kept beside it as it was, and a file it
  /// could not read, or could not keep, is not written over for the rest of this run.
  public static func atLaunch(files: FileStore, paths: AppPaths) -> AtLaunch {
    let path = paths.listWindow
    let loaded = load(files: files, path: path)
    var left: String?
    var said = loaded.problem
    if loaded.unread {
      left = "\(path) could not be read when the app started, so it is left as it is"
    } else if let unusable = loaded.unusable {
      do {
        try files.write(unusable, to: paths.listWindowUnusable)
        said = said.map { "\($0); the file as it was is kept at \(paths.listWindowUnusable)" }
      } catch {
        left = "\(path) could not be used and could not be kept at \(paths.listWindowUnusable) (\(error.localizedDescription)), so it is left as it is"
      }
    }
    let refusal = left
    return AtLaunch(state: loaded.state, problems: said.map { [$0] } ?? []) { state in
      if let refusal { throw CouldNotWrite(description: refusal) }
      try save(state, files: files, path: path)
    }
  }

  public static func save(_ state: ListWindowState, files: FileStore, path: String) throws {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys]
    do {
      try files.write(try encoder.encode(File(v: version, open: state.open, pinned: state.pinned, places: state.places)), to: path)
    } catch {
      throw CouldNotWrite(description: "could not write \(path): \(error.localizedDescription)")
    }
  }
}

/// The list's window, as the driver uses it.
@MainActor
public protocol ListWindowSurface: AnyObject {
  var isShown: Bool { get }
  /// What the person can see of the list now.
  var sight: ListSight { get }
  var topLeft: CGPoint { get }
  var size: CGSize { get }
  func apply(_ look: ListWindowLook)
  /// Takes the size of what the list holds now.
  func fit()
  func move(topLeft: CGPoint)
  /// Shows the list without making it the window that takes the keyboard.
  func show()
  func hide()
  /// Called each time the person's drag has moved the list.
  var onDragged: (() -> Void)? { get set }
  /// Called when the press that could drag the list is let go.
  var onDragEnded: (() -> Void)? { get set }
  /// Called for everything the person does to the list: a press, a drag, a scroll or a key.
  var onInteracted: (() -> Void)? { get set }
}

/// The menu bar item, as the driver uses it.
@MainActor
public protocol MenuBarItemSurface: AnyObject {
  var looksPressed: Bool { get }
  func setPressed(_ pressed: Bool)
}

/// Keeps the list's window and the menu bar item as the state says. `sync` may be called at any
/// time and any number of times: it asks only for what is not already so.
@MainActor
public final class ListWindowDriver {
  public struct World {
    public var screens: @MainActor () -> ScreenArrangement
    public var mouseIsDown: @MainActor () -> Bool
    public var save: @MainActor (ListWindowState) throws -> Void
    public var report: @MainActor (String) -> Void

    public init(
      screens: @escaping @MainActor () -> ScreenArrangement, mouseIsDown: @escaping @MainActor () -> Bool,
      save: @escaping @MainActor (ListWindowState) throws -> Void, report: @escaping @MainActor (String) -> Void
    ) {
      self.screens = screens
      self.mouseIsDown = mouseIsDown
      self.save = save
      self.report = report
    }
  }

  public private(set) var state: ListWindowState
  private let list: any ListWindowSurface
  private let item: any MenuBarItemSurface
  private let world: World
  /// What the file holds, and a state whose write failed, which is not tried again until it changes.
  private var saved: ListWindowState
  private var refused: ListWindowState?
  private var syncing = false
  /// Called for everything the person does to the menu bar item or the list: a press on the item,
  /// the pin, and whatever the list's window reports.
  public var onInteracted: (() -> Void)?

  public init(state: ListWindowState, list: any ListWindowSurface, item: any MenuBarItemSurface, world: World) {
    self.state = state
    self.list = list
    self.item = item
    self.world = world
    saved = state
    list.onDragged = { [weak self] in self?.listDragged() }
    list.onDragEnded = { [weak self] in self?.sync() }
    list.onInteracted = { [weak self] in self?.onInteracted?() }
  }

  public func itemPressed() {
    onInteracted?()
    let sight = list.sight
    let move = itemPressMove(listOpen: state.open, sight: sight)
    state = reduce(state, .itemPressed(sight))
    sync()
    switch move {
    case .none: break
    case .toFront: list.show()
    case .ontoThisDesktop:
      list.hide()
      list.show()
    }
  }

  public func pinPressed() {
    onInteracted?()
    state = reduce(state, .pinPressed)
    sync()
  }

  /// The list's window reported a move of its own drag, which is the person putting the list
  /// somewhere; any other move is put back by `sync`. The mouse can already be up when the last
  /// move of a drag is handed over, so this does not ask whether it is down.
  private func listDragged() {
    state = reduce(state, .moved(topLeft: list.topLeft, arrangement: world.screens().key))
  }

  public func sync() {
    // Sizing or moving the list makes its window report back, which must not start this again.
    guard !syncing else { return }
    syncing = true
    defer { syncing = false }
    let pressed = menuBarItemLooksPressed(listOpen: state.open)
    if item.looksPressed != pressed { item.setPressed(pressed) }
    if state.open {
      list.apply(.of(pinned: state.pinned))
      if !list.isShown { list.fit() }
      // A drag under way is never fought: the list is settled once the mouse is let go. A list not
      // yet shown cannot be under a drag, and is placed before anybody sees it.
      if !list.isShown || !world.mouseIsDown() { settle() }
      if !list.isShown { list.show() }
    } else if list.isShown {
      list.hide()
    }
    if !world.mouseIsDown() { keep() }
  }

  /// Puts the list where it was last put for the screens now connected, wholly on a screen, and
  /// remembers that place.
  private func settle() {
    let screens = world.screens()
    let target = ListPlacement.topLeft(remembered: state.places[screens.key]?.point, list: list.size, screens: screens)
    if list.topLeft != target { list.move(topLeft: target) }
    state = reduce(state, .moved(topLeft: target, arrangement: screens.key))
  }

  private func keep() {
    guard state != saved, state != refused else { return }
    do {
      try world.save(state)
      saved = state
      refused = nil
    } catch {
      refused = state
      world.report("the list's place and pin were not kept: \(error)")
    }
  }
}

/// The list's window: no title bar and no close control, never the window that takes the keyboard,
/// dragged by any part of it that is not a control, and still there when another app is the active
/// one. It moves itself under a drag and reports each move, so macOS is not asked to move it.
public final class FloatingListPanel: NSPanel, ListWindowSurface {
  public init() {
    var style: NSWindow.StyleMask = [.borderless, .nonactivatingPanel]
    if ListWindowLook.closeControl { style.insert([.titled, .closable]) }
    super.init(contentRect: .zero, styleMask: style, backing: .buffered, defer: true)
    isOpaque = false
    backgroundColor = .clear
    hasShadow = true
    isReleasedWhenClosed = false
    hidesOnDeactivate = false
  }

  public override var canBecomeKey: Bool { ListWindowLook.takesKeyboard }
  public override var canBecomeMain: Bool { ListWindowLook.takesKeyboard }

  /// A control on the list that a press of the mouse works.
  public enum Control: Equatable, Sendable {
    case pin
    case settings
  }

  /// Called when the pin is pressed and let go.
  public var onPin: (() -> Void)?
  /// Called when the Settings button is pressed and let go.
  public var onSettings: (() -> Void)?
  /// Whether the list being shown carries the Settings button at its foot.
  public var hasSettingsButton = false
  private var pressed: Control?

  public var onDragged: (() -> Void)?
  public var onDragEnded: (() -> Void)?
  public var onInteracted: (() -> Void)?
  /// Where the mouse is on the screen. A drag follows this and not an event's place in the window,
  /// which is measured from where the window was when the event was made and lags a moving window.
  public var mouseOnScreen: () -> CGPoint = { NSEvent.mouseLocation }
  /// Where the mouse and the window's top left corner were when the press that may drag the list
  /// began. The top left corner is the list's place, and the list grows from its lower edge.
  private var grip: (mouse: CGPoint, topLeft: CGPoint)?

  /// Whether an event of this kind is the person doing something to the list: a press, a drag, a
  /// scroll or a key. The mouse passing over the list is not.
  public static func isInteraction(_ type: NSEvent.EventType) -> Bool {
    switch type {
    case .leftMouseDown, .leftMouseUp, .leftMouseDragged, .rightMouseDown, .rightMouseUp, .rightMouseDragged,
         .otherMouseDown, .otherMouseUp, .otherMouseDragged, .scrollWheel, .keyDown, .keyUp:
      true
    default:
      false
    }
  }

  /// Whether a mouse event is over the pin's box.
  public func isOnPin(_ locationInWindow: CGPoint) -> Bool {
    control(at: locationInWindow) == .pin
  }

  /// The control a mouse event is over, if any.
  public func control(at locationInWindow: CGPoint) -> Control? {
    let point = CGPoint(x: locationInWindow.x, y: frame.height - locationInWindow.y)
    if PinLook.frame(listWidth: frame.width).contains(point) { return .pin }
    if hasSettingsButton, SettingsButtonLook.frame(list: frame.size).contains(point) { return .settings }
    return nil
  }

  // The pin and the Settings button are answered here, before the window hands the press to its
  // views: a window that is never the key window gives its views a first click only if they ask
  // for it. A press that began on one of them never drags the list.
  public override func sendEvent(_ event: NSEvent) {
    if Self.isInteraction(event.type) { onInteracted?() }
    switch event.type {
    case .leftMouseDown where control(at: event.locationInWindow) != nil:
      pressed = control(at: event.locationInWindow)
    case .leftMouseDragged where pressed != nil:
      break
    case .leftMouseUp where pressed != nil:
      let began = pressed
      pressed = nil
      guard control(at: event.locationInWindow) == began else { break }
      switch began {
      case .pin?: onPin?()
      case .settings?: onSettings?()
      case nil: break
      }
    default:
      drag(with: event)
      super.sendEvent(event)
    }
  }

  // The window moves itself because macOS moves a window by its background only where no view
  // blocks it, and it counts the whole hosted list as blocking.
  private func drag(with event: NSEvent) {
    switch event.type {
    case .leftMouseDown:
      grip = (mouseOnScreen(), topLeft)
    case .leftMouseDragged:
      guard let grip else { return }
      let mouse = mouseOnScreen()
      move(topLeft: CGPoint(x: grip.topLeft.x + mouse.x - grip.mouse.x, y: grip.topLeft.y + mouse.y - grip.mouse.y))
      onDragged?()
    case .leftMouseUp:
      guard grip != nil else { return }
      grip = nil
      onDragEnded?()
    default:
      break
    }
  }

  public var isShown: Bool { isVisible }

  /// Read from macOS's own answers for this window. None of them asks for any permission. When the
  /// windows above cannot be listed, none counts as covering the list, so a press closes it.
  public var sight: ListSight {
    // The window server's space has y growing downward from the top of the main screen.
    let top = NSScreen.screens.first?.frame.maxY ?? frame.maxY
    let listFrame = CGRect(x: frame.minX, y: top - frame.maxY, width: frame.width, height: frame.height)
    return ListSightReading.sight(
      shown: isVisible, onActiveSpace: isOnActiveSpace, anyPartVisible: occlusionState.contains(.visible),
      listFrame: listFrame, listLayer: level.rawValue
    ) { windowsAbove() }
  }

  /// Each window macOS has on screen above this one: its frame, layer and alpha, nothing else.
  private func windowsAbove() -> [WindowAbove] {
    guard windowNumber > 0,
      let windows = CGWindowListCopyWindowInfo(.optionOnScreenAboveWindow, CGWindowID(windowNumber)) as? [[String: Any]]
    else { return [] }
    return windows.compactMap { window in
      guard let layer = window[kCGWindowLayer as String] as? Int,
        let bounds = window[kCGWindowBounds as String] as? NSDictionary,
        let frame = CGRect(dictionaryRepresentation: bounds)
      else { return nil }
      return WindowAbove(frame: frame, layer: layer, alpha: window[kCGWindowAlpha as String] as? Double ?? 1)
    }
  }

  public var topLeft: CGPoint { CGPoint(x: frame.minX, y: frame.maxY) }
  public var size: CGSize { frame.size }

  public func apply(_ look: ListWindowLook) {
    let level: NSWindow.Level = look.aboveOtherApps ? .floating : .normal
    if self.level != level { self.level = level }
    // Never a window of its own in full screen, and never one cycled to from the keyboard.
    var behavior: NSWindow.CollectionBehavior = [.fullScreenNone, .ignoresCycle]
    if look.onEverySpace { behavior.insert(.canJoinAllSpaces) }
    if ListWindowLook.overFullScreenApps { behavior.insert(.fullScreenAuxiliary) }
    if collectionBehavior != behavior { collectionBehavior = behavior }
    let sharing: NSWindow.SharingType = ListWindowLook.shownInSharing ? .readOnly : .none
    if sharingType != sharing { sharingType = sharing }
  }

  public func fit() {
    guard let view = contentViewController?.view else { return }
    view.layoutSubtreeIfNeeded()
    setContentSize(view.fittingSize)
  }

  public func move(topLeft: CGPoint) {
    setFrameTopLeftPoint(topLeft)
  }

  public func show() {
    orderFrontRegardless()
  }

  public func hide() {
    orderOut(nil)
  }
}
