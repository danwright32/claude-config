import AppKit
import Observation
import ServiceManagement
import SwiftUI
import UserNotifications
import AccountLimitsCore

// The app's wiring: it builds the real collaborators, starts the figures reader and the code check,
// keeps AppState by sending every event through `reduce`, and shows what `listModel` makes of it:
// three gauges in the menu bar, and the full list in a window that stays open. It hands that window,
// the menu bar item and the screens to ListWindowDriver, which decides when the list shows, where,
// whether it stays above other apps and when the item looks pressed. The list's Settings button
// opens the Settings window, whose switches it hands to HiddenAccountsKeeper, which keeps this Mac's
// hidden accounts; the list, the menu bar item and the notifier are all given that one set. After
// every event it offers what it knows to the notifier, which decides whether a notification is due
// and whether the alert that another account can be used is up; the app puts that alert's dot on the
// menu bar item, and tells the notifier of everything the person does to the item, the list or the
// alert's notification. At launch it hands the system's login item to `settleLoginItem`, which decides whether to add it.
// No rule lives here.

/// Shows a notice through macOS. The notifier asks whether the app may notify when it starts, and
/// again before showing a notice. A click on a notice is handed on by its identifier.
final class SystemNoticeSender: NSObject, NoticeSending, UNUserNotificationCenterDelegate {
  private let clicked: AsyncStream<String>.Continuation

  init(clicked: AsyncStream<String>.Continuation) {
    self.clicked = clicked
  }

  /// Starts hearing clicks on notices, those of an earlier run of the app included. macOS wants
  /// this before the app has finished launching. It asks the person nothing.
  func listen() {
    UNUserNotificationCenter.current().delegate = self
  }

  func mayNotify() async throws -> Bool {
    let center = UNUserNotificationCenter.current()
    center.delegate = self
    return try await center.requestAuthorization(options: [.alert])
  }

  func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
    guard response.actionIdentifier == UNNotificationDefaultActionIdentifier else { return }
    clicked.yield(response.notification.request.identifier)
  }

  func show(_ notice: Notice) async throws {
    let content = UNMutableNotificationContent()
    content.title = notice.title
    content.body = notice.body
    try await UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: notice.problem.id, content: content, trigger: nil))
  }

  func withdraw(_ problem: NoticeProblem) async {
    UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: [problem.id])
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

/// The list the window is showing, and whether its pin is on.
@MainActor
@Observable
final class ListStore {
  var model: ListModel
  var pinned = true

  init(_ model: ListModel) {
    self.model = model
  }
}

struct ListWindowRoot: View {
  let store: ListStore
  let onPin: () -> Void
  let onSettings: () -> Void

  var body: some View {
    ThemedFullListView(model: store.model, pinned: store.pinned, onPin: onPin, onSettings: onSettings)
  }
}

@MainActor
@Observable
final class SettingsStore {
  var model = SettingsModel(rows: [])
  var keyboard = SettingsKeyboard()
  var unsaved = SettingsUnsaved()
  var editing = AccountEditing()
  var openMenu: String?
}

struct SettingsWindowRoot: View {
  let store: SettingsStore
  let handlers: SettingsHandlers

  var body: some View {
    ThemedSettingsView(model: store.model, keyboard: store.keyboard, openMenu: store.openMenu, handlers: handlers)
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
  private let sender: SystemNoticeSender
  private let notifier: Notifier
  /// The alert that another account can be used, as the notifier last decided it, and the
  /// notices the person clicked, by identifier.
  private let alerts: AsyncStream<UsableAlert?>
  private let clicks: AsyncStream<String>
  private let store: ListStore
  private var tasks: [Task<Void, Never>] = []
  private var redrawing: Task<Void, Never>?
  private var statusItem: NSStatusItem?
  private var painter: MenuBarItemPainter?
  private var panel: FloatingListPanel?
  private var driver: ListWindowDriver?
  private var screensChanged: NSObjectProtocol?
  private var keeper: HiddenAccountsKeeper?
  private let settings = SettingsStore()
  private var settingsWindow: SettingsWindow?
  private var morePlaces: [String: CGRect] = [:]
  private var reader: FiguresReader?

  private var hidden: Set<String> { keeper?.hidden ?? [] }

  /// How often the code on disk is compared with the commit this app carries.
  static let codeCheckEvery: Duration = .seconds(600)

  init(info: BuildInfo, home: String) {
    self.info = info
    let paths = AppPaths(home: home, bundleID: info.bundleID ?? "local.accountlimits.AccountLimits.unknown")
    self.paths = paths
    let (alerts, alertFeed) = AsyncStream.makeStream(of: UsableAlert?.self)
    let (clicks, clickFeed) = AsyncStream.makeStream(of: String.self)
    self.alerts = alerts
    self.clicks = clicks
    sender = SystemNoticeSender(clicked: clickFeed)
    notifier = Notifier(
      sender: sender, files: DiskFileStore(), path: paths.notices, zone: .autoupdatingCurrent, onAlert: { alertFeed.yield($0) })
    // The list of an app that has read nothing yet: it knows no account, so there is none to hide.
    store = ListStore(listModel(AppState(), now: SystemWallClock().nowMs(), zone: .autoupdatingCurrent, hidden: []))
    super.init()
  }

  func apply(_ event: AppEvent) {
    state = reduce(state, event)
    if let rows = accountsRead(by: event, state, now: clock.nowMs()) { edited(.boardRead(rows)) }
    redraw()
    notifier.offer(noticeFacts(state, now: clock.nowMs(), awakeMs: awake.awakeMs(), hidden: hidden))
  }

  /// Draws the menu bar item and the list from the state as it is now.
  private func redraw() {
    let now = clock.nowMs()
    let model = listModel(state, now: now, zone: .autoupdatingCurrent, hidden: hidden)
    if model != store.model { store.model = model }
    panel?.hasSettingsButton = model.settingsButton
    let rows = settingsModel(state, now: now, hidden: hidden, unsaved: settings.unsaved, editing: settings.editing)
    if rows != settings.model { settings.model = rows }
    painter?.show(fractions: model.menuBar)
  }

  private var showingList: Bool { driver?.state.open == true }

  /// Started again whenever the list opens or closes, so the pace changes at once. Each turn also
  /// has the driver put the list back wherever macOS moved it.
  private func keepRedrawing() {
    redrawing?.cancel()
    let every = RedrawPace.interval(listOpen: showingList)
    redrawing = Task { [weak self] in
      await repeating(every: every, pause: { try await Task.sleep(for: $0) }) {
        self?.redraw()
        self?.driver?.sync()
      }
    }
  }

  @objc private func itemPressed() {
    driver?.itemPressed()
    keepRedrawing()
  }

  /// The person did something to the menu bar item, the list or the alert's notification, which
  /// ends the alert that another account can be used. The dot goes at once, and the notifier, which
  /// keeps the alert, is told.
  private func interacted() {
    painter?.setAlert(nil)
    notifier.interacted()
  }

  private func pinPressed() {
    guard let driver else { return }
    driver.pinPressed()
    store.pinned = driver.state.pinned
  }

  /// Opens the Settings window, which is made the first time it is asked for.
  private func settingsPressed() {
    interacted()
    let window = settingsWindow ?? makeSettingsWindow()
    if !window.isShown { settings.keyboard = SettingsKeyboard() }
    openSettings(window, visible: NSScreen.screens.first?.visibleFrame)
  }

  private func makeSettingsWindow() -> SettingsWindow {
    let window = SettingsWindow()
    var handlers = SettingsHandlers()
    handlers.onSwitch = { [weak self] key, shown in self?.switchPressed(key, shown: shown) }
    handlers.onMore = { [weak self] row in self?.morePressed(row) }
    handlers.onMorePlaced = { [weak self] key, place in self?.morePlaces[key] = place }
    handlers.onEdit = { [weak self] event in self?.edited(event) }
    let host = NSHostingController(rootView: SettingsWindowRoot(store: settings, handlers: handlers))
    host.sizingOptions = [.preferredContentSize]
    window.contentViewController = host
    window.onKey = { [weak self] key in self?.settingsKey(key) }
    window.onClose = { [weak self] in self?.settingsClosed() }
    settingsWindow = window
    return window
  }

  private func settingsClosed() {
    settings.unsaved = settings.unsaved.after(.windowClosed)
    edited(.windowClosed)
  }

  private func settingsKey(_ key: SettingsKey) {
    if let sheet = settings.model.sheet {
      let (focus, pressed) = SheetButton.after(key, from: settings.keyboard.sheet, in: sheet)
      settings.keyboard.sheet = focus
      if let pressed { edited(pressed == .delete ? .confirmed : .cancelChosen) }
      return
    }
    if key == .cancel { return edited(.cancelChosen) }
    let (focus, pressed) = settings.keyboard.row.after(key, rows: settings.model.rows.count)
    settings.keyboard.row = focus
    if let pressed, settings.model.rows.indices.contains(pressed) {
      let row = settings.model.rows[pressed]
      switch focus.control {
      case .more: morePressed(row)
      case .show: switchPressed(row.id, shown: !row.on)
      }
    }
  }

  private func morePressed(_ row: SettingsRow) {
    guard settings.model.canEdit, row.renaming == nil else { return }
    settings.openMenu = row.id
    RunLoop.main.perform(inModes: [.common]) { [weak self] in
      MainActor.assumeIsolated { self?.showMenu(for: row) }
    }
  }

  private func showMenu(for row: SettingsRow) {
    defer { settings.openMenu = nil }
    guard let place = morePlaces[row.id], let view = settingsWindow?.contentView else { return say("the place of an account's menu is not known") }
    AccountMenu(canDelete: row.canDelete) { [weak self] chosen in
      self?.edited(chosen == .rename ? .renameChosen(account: row.id, name: row.name) : .deleteChosen(account: row.id, name: row.name))
    }.show(under: place, in: view)
  }

  private func edited(_ event: AccountEditEvent) {
    let was = settings.editing
    let (editing, asked) = was.after(event, now: clock.nowMs())
    settings.editing = editing
    if editing.clearsUnsavedSwitch(after: event, asked: asked) { settings.unsaved = settings.unsaved.after(.editStarted) }
    if editing.isDeleting && !was.isDeleting { settings.keyboard.sheet = nil }
    redraw()
    if editing.isDeleting && !was.isDeleting, let sheet = settings.model.sheet { announce(sheet.spoken) }
    if let problem = editing.problem, problem != was.problem { announce(problem) }
    if let asked { save(asked) }
  }

  private func save(_ edit: AccountEdit) {
    let seconds = Task { [weak self] in
      await repeating(every: .seconds(1), pause: { try await Task.sleep(for: $0) }) { self?.redraw() }
    }
    Task { [weak self, reader] in
      let outcome = await reader?.edit(edit) ?? .notSaved
      seconds.cancel()
      self?.edited(.finished(edit, outcome))
    }
  }

  private func announce(_ words: String) {
    AccessibilityNotification.Announcement(words).post()
  }

  private func switchPressed(_ key: String, shown: Bool) {
    guard let keeper else { return say("a Show in list switch was pressed before the hidden accounts were read") }
    settings.unsaved = pressSwitch(key, shown: shown, keeper: keeper, unsaved: settings.unsaved, say: announce)
    edited(.switchPressed)
  }

  /// Makes the list's window and the driver that keeps it and the menu bar item as this Mac's file says.
  private func makeList(item: MenuBarItemPainter) {
    let loaded = ListWindowStore.atLaunch(files: files, paths: paths)
    for problem in loaded.problems { say(problem) }
    store.pinned = loaded.state.pinned

    let panel = FloatingListPanel()
    let host = NSHostingController(rootView: ListWindowRoot(
      store: store, onPin: { [weak self] in self?.pinPressed() }, onSettings: { [weak self] in self?.settingsPressed() }))
    host.sizingOptions = [.preferredContentSize]
    panel.contentViewController = host
    panel.delegate = self
    panel.onPin = { [weak self] in self?.pinPressed() }
    panel.onSettings = { [weak self] in self?.settingsPressed() }
    panel.hasSettingsButton = store.model.settingsButton
    self.panel = panel

    let driver = ListWindowDriver(
      state: loaded.state, list: panel, item: item,
      world: .init(
        // The first screen is the one with the menu bar.
        screens: { ScreenArrangement(NSScreen.screens.map { .init(frame: $0.frame, visible: $0.visibleFrame) }) },
        mouseIsDown: { NSEvent.pressedMouseButtons != 0 },
        save: { try loaded.save($0) },
        report: { [weak self] in self?.say($0) }))
    driver.onInteracted = { [weak self] in self?.interacted() }
    self.driver = driver
    screensChanged = NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
      MainActor.assumeIsolated { self?.driver?.sync() }
    }
    driver.sync()
  }

  private func say(_ what: String) {
    FileHandle.standardError.write(Data("account limits: \(what)\n".utf8))
  }

  // The list grows and shrinks from its lower edge, so the driver puts its top left corner back.
  func windowDidResize(_ notification: Notification) {
    driver?.sync()
    panel?.invalidateShadow()
  }

  func start() {
    let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    item.button?.target = self
    item.button?.action = #selector(itemPressed)
    statusItem = item
    painter = item.button.map { MenuBarItemPainter(button: $0) }
    let kept = HiddenAccountsStore.atLaunch(files: files, paths: paths)
    for problem in kept.problems { say(problem) }
    keeper = HiddenAccountsKeeper(hidden: kept.hidden, save: kept.save, report: { [weak self] in self?.say($0) })
    apply(.started(at: clock.nowMs()))
    if let painter {
      makeList(item: painter)
    } else {
      say("the menu bar item has no button, so the list cannot be shown")
    }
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
    self.reader = reader
    tasks.append(Task { await reader.loop(clock: ContinuousClock()) })
    sender.listen()
    tasks.append(Task { [notifier] in await notifier.run() })
    tasks.append(Task { [weak self, alerts] in
      for await alert in alerts { self?.painter?.setAlert(alert?.title) }
    })
    tasks.append(Task { [weak self, clicks] in
      for await identifier in clicks where noticeClickEndsAlert(identifier: identifier) { self?.interacted() }
    })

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
