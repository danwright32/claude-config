import Foundation
import Testing
@testable import AccountLimitsCore

/// The app on one Mac across launches: its files and the system's login item outlive every launch.
struct LoginItemMac {
  let files = FakeFiles()
  let items: FakeLoginItems
  let paths = AppPaths(home: "/home", bundleID: "local.accountlimits.AccountLimits")
  var copy = LoginItemCopy.installed
  var pid: Int32 = 100

  init(_ status: LoginItemStatus = .notRegistered) { items = FakeLoginItems(status) }

  @discardableResult
  mutating func launch() -> LoginItemResult {
    pid += 1
    return settleLoginItem(copy: copy, service: items, files: files, paths: paths, pid: pid, now: 1_000 + Int64(pid))
  }

  var recorded: Bool { files.exists(paths.loginItemAdded) }
  var logLines: [String] { files.appended[paths.loginItemLog] ?? [] }
  func logged(_ key: String) -> Any? {
    guard let line = logLines.last, let object = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any] else { return nil }
    return object[key]
  }
}

@Suite struct LoginItemTests {
  static let release = BuildInfo(infoDictionary: ["AccountLimitsRunsLookups": "YES", "CFBundleIdentifier": "local.accountlimits.AccountLimits"])
  static let debug = BuildInfo(infoDictionary: ["AccountLimitsRunsLookups": "NO", "CFBundleIdentifier": "local.accountlimits.AccountLimits.debug"])

  // MARK: which copy is the installed one

  @Test func theReleaseCopyInApplicationsIsTheInstalledOne() {
    #expect(LoginItemCopy(bundlePath: "/Applications/AccountLimits.app", info: Self.release) == .installed)
    #expect(LoginItemCopy(bundlePath: "/Applications/AccountLimits.app/", info: Self.release) == .installed)
  }

  @Test func aDebugBuildIsNeverTheInstalledOneWhereverItRuns() {
    #expect(LoginItemCopy(bundlePath: "/Applications/AccountLimits.app", info: Self.debug) == .debugBuild)
    #expect(LoginItemCopy(bundlePath: "/private/tmp/dd/Build/Products/Debug/AccountLimits.app", info: Self.debug) == .debugBuild)
    #expect(LoginItemCopy(bundlePath: "/Applications/AccountLimits.app", info: BuildInfo(infoDictionary: [:])) == .debugBuild)
  }

  @Test(arguments: [
    "/private/tmp/account-limits-build/dd/Build/Products/Release/AccountLimits.app",
    "/Applications/Other/AccountLimits.app",
    "/Applications/AccountLimits copy.app",
    "/Applications/AccountLimits.app.new",
    "/private/var/folders/xy/T/AppTranslocation/1234/d/AccountLimits.app",
  ])
  func aReleaseCopyAnywhereButApplicationsIsNotTheInstalledOne(path: String) {
    #expect(LoginItemCopy(bundlePath: path, info: Self.release) == .elsewhere(path))
  }

  // MARK: the rule

  @Test func withNoRecordAnItemTheSystemDoesNotHaveIsAdded() {
    #expect(decideLoginItem(added: false, status: .notRegistered) == .add)
    #expect(decideLoginItem(added: false, status: .notFound) == .add)
  }

  @Test func withNoRecordAnItemTheSystemAlreadyHasIsRecordedWithoutAskingAgain() {
    #expect(decideLoginItem(added: false, status: .enabled) == .record)
    #expect(decideLoginItem(added: false, status: .requiresApproval) == .record)
  }

  @Test func withNoRecordAStatusTheAppDoesNotKnowAddsNothing() {
    #expect(decideLoginItem(added: false, status: .unrecognized(9)) == .leave)
  }

  @Test(arguments: [LoginItemStatus.enabled, .requiresApproval, .notRegistered, .notFound, .unrecognized(9)])
  func onceRecordedTheAppNeverAddsItselfAgainWhateverTheStatus(status: LoginItemStatus) {
    #expect(decideLoginItem(added: true, status: status) == .leave)
  }

  // MARK: across launches

  @Test func theInstalledCopysFirstLaunchAddsItAndRecordsIt() {
    var mac = LoginItemMac()
    let result = mac.launch()
    #expect(mac.items.registerCalls == 1)
    #expect(mac.recorded)
    #expect(result.startsAtLogin == true)
    #expect(result.says == "yes, it added itself to Login Items on this launch")
    #expect(mac.logged("decision") as? String == "add")
    #expect(mac.logged("status") as? String == "enabled")
  }

  @Test func theSecondLaunchDoesNothing() {
    var mac = LoginItemMac()
    mac.launch()
    let second = mac.launch()
    #expect(mac.items.registerCalls == 1)
    #expect(second.decision == .leave)
    #expect(second.says == "yes")
    #expect(mac.logLines.count == 2)
  }

  @Test func switchedOffByThePersonItStaysOffOnEveryLaterLaunch() {
    var mac = LoginItemMac()
    mac.launch()
    mac.items.switchOffInSystemSettings()
    for _ in 0..<5 {
      let later = mac.launch()
      #expect(later.decision == .leave)
      #expect(later.startsAtLogin == false)
      #expect(later.says.hasPrefix("no, "))
      #expect(later.says.contains("System Settings"))
    }
    #expect(mac.items.registerCalls == 1)
    #expect(mac.items.status == .requiresApproval)
  }

  @Test(arguments: [LoginItemStatus.notRegistered, .notFound])
  func removedFromLoginItemsAfterTheAddItIsNotPutBack(status: LoginItemStatus) {
    var mac = LoginItemMac()
    mac.launch()
    mac.items.set(status)
    let later = mac.launch()
    #expect(later.decision == .leave)
    #expect(mac.items.registerCalls == 1)
    #expect(later.says.contains("does not add itself again"))
  }

  @Test func aDebugBuildNeverAsksTheSystemAndRecordsNothing() {
    var mac = LoginItemMac()
    mac.copy = .debugBuild
    let result = mac.launch()
    #expect(mac.items.registerCalls == 0)
    #expect(mac.items.statusReads == 0)
    #expect(!mac.recorded)
    #expect(result.decision == nil)
    #expect(result.startsAtLogin == false)
    #expect(result.says == "no, a debug build never adds itself to Login Items")
  }

  @Test func aCopyOutsideApplicationsNeverAsksTheSystemAndRecordsNothing() {
    var mac = LoginItemMac()
    mac.copy = .elsewhere("/private/tmp/build/AccountLimits.app")
    let result = mac.launch()
    #expect(mac.items.registerCalls == 0)
    #expect(mac.items.statusReads == 0)
    #expect(!mac.recorded)
    #expect(result.says.contains("/private/tmp/build/AccountLimits.app"))
  }

  @Test func aFailedAddRecordsNothingLogsTheReasonAndTheNextLaunchTriesAgain() {
    var mac = LoginItemMac()
    mac.items.failRegister("Operation not permitted")
    let failed = mac.launch()
    #expect(!mac.recorded)
    #expect(failed.startsAtLogin == false)
    #expect(failed.error == "Operation not permitted")
    #expect(failed.says.contains("Operation not permitted"))
    #expect(failed.says.contains("the next launch tries again"))
    #expect(mac.logged("error") as? String == "Operation not permitted")
    #expect(mac.logged("decision") as? String == "add")

    mac.items.failRegister(nil)
    let next = mac.launch()
    #expect(mac.items.registerCalls == 2)
    #expect(mac.recorded)
    #expect(next.startsAtLogin == true)
  }

  @Test func aCrashBetweenTheAddAndTheRecordEndsRecordedWithNoSecondAdd() {
    var mac = LoginItemMac()
    mac.files.writeError[mac.paths.loginItemAdded] = "disk full"
    let first = mac.launch()
    #expect(!mac.recorded)
    #expect(first.error?.contains("disk full") == true)
    mac.files.writeError = [:]
    let second = mac.launch()
    #expect(second.decision == .record)
    #expect(mac.recorded)
    let third = mac.launch()
    #expect(third.decision == .leave)
    #expect(mac.items.registerCalls == 1)
  }

  @Test func theRecordWrittenTwiceIsHarmless() throws {
    var mac = LoginItemMac(.enabled)
    mac.launch()
    let once = try #require(mac.files.contents[mac.paths.loginItemAdded])
    mac.files.contents[mac.paths.loginItemAdded] = nil
    mac.launch()
    let twice = try #require(mac.files.contents[mac.paths.loginItemAdded])
    #expect(try JSONSerialization.jsonObject(with: once) is [String: Any])
    #expect(try JSONSerialization.jsonObject(with: twice) is [String: Any])
    #expect(mac.launch().decision == .leave)
    #expect(mac.items.registerCalls == 0)
  }

  @Test func anAddThatFailsBecauseAnotherLaunchAddedItFirstIsRecorded() {
    var mac = LoginItemMac()
    mac.items.loseTheRaceOnRegister()
    let result = mac.launch()
    #expect(result.decision == .add)
    #expect(result.error == "already registered")
    #expect(mac.recorded)
    #expect(result.startsAtLogin == true)
    #expect(mac.launch().decision == .leave)
    #expect(mac.items.registerCalls == 1)
  }

  @Test func aStatusTheAppDoesNotKnowAddsNothingAndSaysSo() {
    var mac = LoginItemMac(.unrecognized(9))
    let result = mac.launch()
    #expect(mac.items.registerCalls == 0)
    #expect(!mac.recorded)
    #expect(result.startsAtLogin == nil)
    #expect(result.says.contains("9"))
  }

  @Test func anAddFollowedByAStatusTheAppDoesNotKnowIsRecordedAndSaysItAdded() {
    var mac = LoginItemMac()
    mac.items.readAfterRegister(.unrecognized(9))
    let result = mac.launch()
    #expect(mac.items.registerCalls == 1)
    #expect(mac.recorded)
    #expect(result.startsAtLogin == nil)
    #expect(!result.says.contains("added nothing"))
    #expect(result.says.contains("it added itself to Login Items on this launch"))
    #expect(mac.launch().decision == .leave)
  }

  // MARK: the log line tools/build-account-limits.sh reads

  @Test func theLogLineCarriesThePidFirstFollowedByAComma() {
    var mac = LoginItemMac()
    mac.launch()
    #expect(mac.logLines.count == 1)
    let line = mac.logLines.last ?? ""
    #expect(line.contains("\"pid\":101,"))
    #expect(!line.contains("\\/"))
    #expect(line.contains("\"says\":\"yes, it added itself to Login Items on this launch\""))
  }

  @Test func whatTheLineSaysNeverHoldsAQuoteOrABackslashWhateverTheError() {
    var mac = LoginItemMac()
    mac.items.failRegister("the \"service\" at C:\\x\nfailed")
    let result = mac.launch()
    #expect(!result.says.contains("\""))
    #expect(!result.says.contains("\\"))
    #expect(!result.says.contains("\n"))
    let line = mac.logLines.last ?? ""
    let says = line.components(separatedBy: "\"says\":\"").last?.components(separatedBy: "\"").first
    #expect(says == result.says)
  }

  @Test func aLogThatCannotBeWrittenIsReportedNotSwallowed() {
    final class NoAppend: FileStore, @unchecked Sendable {
      let inner = FakeFiles()
      func read(_ path: String) throws -> Data? { try inner.read(path) }
      func exists(_ path: String) -> Bool { inner.exists(path) }
      func append(_ line: String, to path: String) throws { throw NSError(domain: "fake", code: 1, userInfo: [NSLocalizedDescriptionKey: "read only"]) }
      func write(_ data: Data, to path: String) throws { try inner.write(data, to: path) }
    }
    let files = NoAppend()
    let result = settleLoginItem(copy: .installed, service: FakeLoginItems(), files: files, paths: AppPaths(home: "/home", bundleID: "local.test"), pid: 1, now: 1)
    #expect(result.logError?.contains("read only") == true)
  }

  @Test func theFilesLiveInTheAppsOwnFolder() {
    let paths = AppPaths(home: "/home", bundleID: "local.accountlimits.AccountLimits")
    #expect(paths.loginItemAdded == paths.folder + "/login-item-added.json")
    #expect(paths.loginItemLog == paths.folder + "/login-item.log")
  }
}
