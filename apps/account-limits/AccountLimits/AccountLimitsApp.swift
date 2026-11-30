import AppKit
import AccountLimitsCore

// The app's wiring: it builds the real collaborators, starts the figures reader and the code check,
// and keeps AppState by sending every event through `reduce`. The menu bar item here is a bare
// placeholder; its design, and the full list, draw from `model.state` (#3981, item 11b).

@MainActor
final class AppModel {
  private(set) var state = AppState()
  let info: BuildInfo
  let paths: AppPaths
  private let files = DiskFileStore()
  private let runner = PosixProcessRunner()
  private var tasks: [Task<Void, Never>] = []
  private var statusItem: NSStatusItem?

  /// How often the code on disk is compared with the commit this app carries.
  static let codeCheckEvery: Duration = .seconds(600)

  init(info: BuildInfo, home: String) {
    self.info = info
    paths = AppPaths(home: home, bundleID: info.bundleID ?? "local.accountlimits.AccountLimits.unknown")
  }

  func apply(_ event: AppEvent) {
    state = reduce(state, event)
  }

  func start() {
    let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    item.button?.image = NSImage(systemSymbolName: "gauge", accessibilityDescription: nil)
    statusItem = item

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
