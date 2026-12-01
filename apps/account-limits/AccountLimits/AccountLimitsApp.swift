import AppKit
import Observation
import ServiceManagement
import SwiftUI
import UserNotifications
import AccountLimitsCore

// The app's wiring: it builds the real collaborators, starts the figures reader and the code check,
// keeps AppState by sending every event through `reduce`, and shows what `listModel` makes of it:
// three gauges in the menu bar, and the full list in a panel under them. After every event it offers
// what it knows to the notifier, which decides whether a notification is due. At launch it hands the
// system's login item to `settleLoginItem`, which decides whether to add it. No rule lives here.

/// Shows a notice through macOS. The notification center is first touched when a notice is due, so
/// the person is asked whether the app may notify then and never at launch.
final class SystemNoticeSender: NSObject, NoticeSending, UNUserNotificationCenterDelegate {
  func mayNotify() async throws -> Bool {
    let center = UNUserNotificationCenter.current()
    center.delegate = self
    return try await center.requestAuthorization(options: [.alert])
  }

  func show(_ notice: Notice) async throws {
    let content = UNMutableNotificationContent()
    content.title = notice.title
    content.body = notice.body
    try await UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: notice.problem.id, content: content, trigger: nil))
  }

  // Without this a notice that arrives while the app is the active one is put in Notification Center
  // with no banner.
  func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
    [.banner, .list]
  }
}

/// The app itself as a macOS login item. The only place the real SMAppService is used.
struct SystemLoginItems: LoginItemService {
  var status: LoginItemStatus {
    let status = SMAppService.mainApp.status
    switch status {
    case .enabled: return .enabled
    case .requiresApproval: return .requiresApproval
    case .notRegistered: return .notRegistered
    case .notFound: return .notFound
    @unknown default: return .unrecognized(status.rawValue)
    }
  }

  func register() throws {
    try SMAppService.mainApp.register()
  }
}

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
  private let awake = SystemAwakeClock()
  private let notifier: Notifier
  private let store: ListStore
  private var tasks: [Task<Void, Never>] = []
  private var redrawing: Task<Void, Never>?
  private var statusItem: NSStatusItem?
  private var itemShown = MenuBarItemShown.notYet
  private var panel: ListPanel?
  private var monitors: [Any] = []

  /// How often the code on disk is compared with the commit this app carries.
  static let codeCheckEvery: Duration = .seconds(600)

  init(info: BuildInfo, home: String) {
    self.info = info
    let paths = AppPaths(home: home, bundleID: info.bundleID ?? "local.accountlimits.AccountLimits.unknown")
    self.paths = paths
    notifier = Notifier(sender: SystemNoticeSender(), files: DiskFileStore(), path: paths.notices, zone: .autoupdatingCurrent)
    store = ListStore(listModel(AppState(), now: SystemWallClock().nowMs(), zone: .autoupdatingCurrent))
    super.init()
  }

  func apply(_ event: AppEvent) {
    state = reduce(state, event)
    redraw()
    notifier.offer(noticeFacts(state, now: clock.nowMs(), awakeMs: awake.awakeMs()))
  }

  /// Draws the menu bar item and the list from the state as it is now.
  private func redraw() {
    let model = listModel(state, now: clock.nowMs(), zone: .autoupdatingCurrent)
    if model != store.model { store.model = model }
    guard let button = statusItem?.button, itemShown.needsDrawing(for: model.menuBar) else { return }
    let image = menuBarImage(fractions: model.menuBar)
    itemShown = menuBarItemShown(fractions: model.menuBar, pictureDrawn: image != nil)
    button.image = image
    button.title = itemShown.title
  }

  private var showingList: Bool { panel?.isVisible == true }

  /// Started again whenever the list opens or closes, so the pace changes at once.
  private func keepRedrawing() {
    redrawing?.cancel()
    let every = RedrawPace.interval(listOpen: showingList)
    redrawing = Task { [weak self] in
      await repeating(every: every, pause: { try await Task.sleep(for: $0) }) { self?.redraw() }
    }
  }

  @objc private func itemPressed() {
    pressed(.onItem)
  }

  private func pressed(_ press: ListPress) {
    let open = listIsOpen(after: press, wasOpen: showingList)
    if open == showingList { return }
    if open { openList() } else { closeList() }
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
    // Presses in other apps reach only the global monitor, and presses in this app only the local one.
    let presses: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
    let global = NSEvent.addGlobalMonitorForEvents(matching: presses) { [weak self] _ in
      MainActor.assumeIsolated { self?.pressed(.elsewhere) }
    }
    let local = NSEvent.addLocalMonitorForEvents(matching: presses) { [weak self] event in
      MainActor.assumeIsolated {
        guard let self, let press = monitoredPress(in: event.window, list: self.panel, item: self.statusItem?.button?.window) else { return }
        self.pressed(press)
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
    panel.onCancel = { [weak self] in self?.pressed(.escape) }
    return panel
  }

  private func place(_ panel: NSPanel) {
    guard let button = statusItem?.button, let window = button.window else { return }
    let item = window.convertToScreen(button.convert(button.bounds, to: nil))
    let visible = (window.screen ?? NSScreen.main)?.visibleFrame
    panel.setFrameTopLeftPoint(ListPlacement.topLeft(item: item, list: panel.frame.size, visible: visible))
  }

  // The list grows and shrinks downward from the menu bar, so its top is put back after a resize.
  func windowDidResize(_ notification: Notification) {
    guard let panel, showingList else { return }
    place(panel)
    panel.invalidateShadow()
  }

  func start() {
    let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    item.button?.target = self
    item.button?.action = #selector(itemPressed)
    item.button?.setAccessibilityLabel("Claude limits")
    statusItem = item
    apply(.started(at: clock.nowMs()))
    keepRedrawing()

    let pid = ProcessInfo.processInfo.processIdentifier
    // Before running.json, so the build script finds this launch's login item line once it sees that.
    let copy = LoginItemCopy(bundlePath: Bundle.main.bundlePath, info: info)
    let loginItem = settleLoginItem(copy: copy, service: SystemLoginItems(), files: files, paths: paths, pid: pid, now: clock.nowMs())
    if let why = loginItem.logError {
      FileHandle.standardError.write(Data("account limits: \(why); starts at login: \(loginItem.says)\n".utf8))
    }

    let record = RunningRecord(pid: pid, commit: info.commit, startedAt: SystemWallClock().nowMs())
    do {
      try files.write(record.encoded(), to: paths.running)
    } catch {
      FileHandle.standardError.write(Data("account limits: could not write \(paths.running): \(error.localizedDescription)\n".utf8))
    }

    let reader = FiguresReader(runner: runner, clock: SystemWallClock(), files: files, paths: paths) { [weak self] event in
      await self?.apply(event)
    }
    tasks.append(Task { await reader.loop(clock: ContinuousClock()) })
    tasks.append(Task { [notifier] in await notifier.run() })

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
