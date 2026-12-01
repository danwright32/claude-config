import AppKit
import Observation
import SwiftUI
import AccountLimitsCore

// The app's wiring: it builds the real collaborators, starts the figures reader and the code check,
// keeps AppState by sending every event through `reduce`, and shows what `listModel` makes of it:
// three gauges in the menu bar, and the full list in a panel under them. No rule lives here.

/// The list the panel is showing.
@MainActor
@Observable
final class ListStore {
  var model: ListModel

  init(_ model: ListModel) {
    self.model = model
  }
}

struct ListPanelRoot: View {
  let store: ListStore

  var body: some View {
    ThemedFullListView(model: store.model)
  }
}

/// A panel with no title bar, which can still take the keyboard so Escape closes it.
final class ListPanel: NSPanel {
  var onCancel: (() -> Void)?

  override var canBecomeKey: Bool { true }

  override func cancelOperation(_ sender: Any?) {
    onCancel?()
  }
}

@MainActor
final class AppModel: NSObject, NSWindowDelegate {
  private(set) var state = AppState()
  let info: BuildInfo
  let paths: AppPaths
  private let files = DiskFileStore()
  private let runner = PosixProcessRunner()
  private let clock = SystemWallClock()
  private let store: ListStore
  private var tasks: [Task<Void, Never>] = []
  private var redrawing: Task<Void, Never>?
  private var statusItem: NSStatusItem?
  private var shownFractions: [Double]?
  private var panel: ListPanel?
  private var monitors: [Any] = []

  /// How often the code on disk is compared with the commit this app carries.
  static let codeCheckEvery: Duration = .seconds(600)
  /// How often the list is drawn again from the same state, which moves the seconds while starting
  /// up and brings in the board's next entry when its time comes.
  static let redrawEvery: Duration = .seconds(1)
  static let redrawEveryWhenClosed: Duration = .seconds(15)

  init(info: BuildInfo, home: String) {
    self.info = info
    paths = AppPaths(home: home, bundleID: info.bundleID ?? "local.accountlimits.AccountLimits.unknown")
    store = ListStore(listModel(AppState(), now: SystemWallClock().nowMs(), zone: .autoupdatingCurrent))
    super.init()
  }

  func apply(_ event: AppEvent) {
    state = reduce(state, event)
    redraw()
  }

  /// Draws the menu bar item and the list from the state as it is now.
  private func redraw() {
    let model = listModel(state, now: clock.nowMs(), zone: .autoupdatingCurrent)
    if model != store.model { store.model = model }
    if model.menuBar != shownFractions {
      statusItem?.button?.image = menuBarImage(fractions: model.menuBar)
      shownFractions = model.menuBar
    }
  }

  private var listIsOpen: Bool { panel?.isVisible == true }

  /// Started again whenever the list opens or closes, so the pace changes at once.
  private func keepRedrawing() {
    redrawing?.cancel()
    let every = listIsOpen ? Self.redrawEvery : Self.redrawEveryWhenClosed
    redrawing = Task { [weak self] in
      while !Task.isCancelled {
        self?.redraw()
        do { try await Task.sleep(for: every) } catch { return }
      }
    }
  }

  @objc private func toggleList() {
    if listIsOpen { closeList() } else { openList() }
  }

  private func openList() {
    let panel = self.panel ?? makePanel()
    self.panel = panel
    redraw()
    if let view = panel.contentViewController?.view {
      view.layoutSubtreeIfNeeded()
      panel.setContentSize(view.fittingSize)
    }
    place(panel)
    panel.makeKeyAndOrderFront(nil)
    // A press anywhere but the list or the menu bar item closes the list. Presses in other apps
    // reach only the global monitor, and presses in this app only the local one.
    let presses: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
    let global = NSEvent.addGlobalMonitorForEvents(matching: presses) { [weak self] _ in
      MainActor.assumeIsolated { self?.closeList() }
    }
    let local = NSEvent.addLocalMonitorForEvents(matching: presses) { [weak self] event in
      MainActor.assumeIsolated {
        guard let self else { return }
        if event.window !== self.panel, event.window !== self.statusItem?.button?.window { self.closeList() }
      }
      return event
    }
    monitors = [global, local].compactMap { $0 }
    keepRedrawing()
  }

  private func closeList() {
    monitors.forEach(NSEvent.removeMonitor)
    monitors = []
    panel?.orderOut(nil)
    keepRedrawing()
  }

  private func makePanel() -> ListPanel {
    let panel = ListPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
    let host = NSHostingController(rootView: ListPanelRoot(store: store))
    host.sizingOptions = [.preferredContentSize]
    panel.contentViewController = host
    panel.isOpaque = false
    panel.backgroundColor = .clear
    panel.hasShadow = true
    panel.level = .popUpMenu
    panel.isReleasedWhenClosed = false
    panel.collectionBehavior = [.transient, .ignoresCycle]
    panel.delegate = self
    panel.onCancel = { [weak self] in self?.closeList() }
    return panel
  }

  /// Puts the list under the menu bar item, its right edge on the item's, kept on the screen.
  private func place(_ panel: NSPanel) {
    guard let button = statusItem?.button, let window = button.window else { return }
    let anchor = window.convertToScreen(button.convert(button.bounds, to: nil))
    let size = panel.frame.size
    var x = anchor.maxX - size.width
    if let visible = (window.screen ?? NSScreen.main)?.visibleFrame {
      x = min(max(x, visible.minX + 8), visible.maxX - size.width - 8)
    }
    panel.setFrameTopLeftPoint(NSPoint(x: x, y: anchor.minY - 6))
  }

  // The list grows and shrinks downward from the menu bar, so its top is put back after a resize.
  func windowDidResize(_ notification: Notification) {
    guard let panel, listIsOpen else { return }
    place(panel)
    panel.invalidateShadow()
  }

  func start() {
    let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    item.button?.target = self
    item.button?.action = #selector(toggleList)
    item.button?.setAccessibilityLabel("Claude limits")
    statusItem = item
    apply(.started(at: clock.nowMs()))
    keepRedrawing()

    let record = RunningRecord(pid: ProcessInfo.processInfo.processIdentifier, commit: info.commit, startedAt: SystemWallClock().nowMs())
    do {
      try files.write(record.encoded(), to: paths.running)
    } catch {
      FileHandle.standardError.write(Data("account limits: could not write \(paths.running): \(error.localizedDescription)\n".utf8))
    }

    let reader = FiguresReader(runner: runner, clock: SystemWallClock(), files: files, paths: paths) { [weak self] event in
      await self?.apply(event)
    }
    tasks.append(Task { await reader.loop(clock: ContinuousClock()) })

    let files = self.files, runner = self.runner, paths = self.paths, commit = info.commit
    tasks.append(Task { [weak self] in
      while !Task.isCancelled {
        let check: CodeCheck
        switch InstallRecord.load(files: files, path: paths.install) {
        case .record(let install): check = await CodeCheck.check(builtCommit: commit, install: install, runner: runner)
        case .refused(let why): check = .unknown(why)
        }
        self?.apply(.codeChecked(check))
        try? await Task.sleep(for: Self.codeCheckEvery)
      }
    })
  }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
  var model: AppModel?

  func applicationDidFinishLaunching(_ notification: Notification) {
    let model = AppModel(info: BuildInfo(infoDictionary: Bundle.main.infoDictionary ?? [:]), home: NSHomeDirectory())
    model.start()
    self.model = model
  }
}

@main
enum AccountLimitsApp {
  @MainActor
  static func main() {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.setActivationPolicy(.accessory)
    withExtendedLifetime(delegate) { app.run() }
  }
}
