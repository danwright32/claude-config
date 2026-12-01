import Foundation
import Testing
@testable import AccountLimitsCore

@Suite struct GaugeTests {
  func level(_ used: Double) -> GaugeLevel? {
    if case .figure(_, _, let level) = gauge(used: used) { return level }
    return nil
  }

  @Test(arguments: [0.0, 1, 50, 89])
  func aGaugeBelowNinetyIsOrdinary(used: Double) {
    #expect(level(used) == .ok)
  }

  @Test(arguments: [90.0, 95, 99])
  func aGaugeFromNinetyToNinetyNineIsVeryHigh(used: Double) {
    #expect(level(used) == .high)
  }

  @Test(arguments: [100.0, 101, 140])
  func aGaugeAtOneHundredOrOverIsFull(used: Double) {
    #expect(level(used) == .full)
  }

  // R14: the percent is the helper's figure as it came, so every surface writes the same one.
  @Test func thePercentIsWrittenAsTheHelperGaveItAndNeverRoundedAgain() {
    #expect(gauge(used: 82) == .figure(text: "82", fraction: 0.82, level: .ok))
    #expect(gauge(used: 0) == .figure(text: "0", fraction: 0, level: .ok))
    #expect(gauge(used: 100) == .figure(text: "100", fraction: 1, level: .full))
    #expect(gauge(used: 82.5) == .figure(text: "82.5", fraction: 0.825, level: .ok))
    #expect(gauge(used: 99.5) == .figure(text: "99.5", fraction: 0.995, level: .high))
  }

  @Test func theFillStaysInsideTheGauge() {
    #expect(gauge(used: 140) == .figure(text: "140", fraction: 1, level: .full))
    #expect(gauge(used: -3) == .figure(text: "-3", fraction: 0, level: .ok))
  }

  // A whole number too large for Int cannot be converted, and one such figure must not stop the app.
  @Test func aFigureFarBeyondAnyPercentIsWrittenAndStopsNothing() {
    #expect(gauge(used: 1_000_000) == .figure(text: "1000000", fraction: 1, level: .full))
    #expect(gauge(used: 1e30) == .figure(text: "1e+30", fraction: 1, level: .full))
    #expect(gauge(used: -1e30) == .figure(text: "-1e+30", fraction: 0, level: .ok))
  }

  @Test func noFigureIsADashedBoxNeverZero() {
    #expect(gauge(used: nil) == .noFigure)
    #expect(gauge(used: .nan) == .noFigure)
    #expect(gauge(used: .infinity) == .noFigure)
  }

  @Test func aRowsGaugesFollowTheColumnsWhateverOrderItsCellsComeIn() {
    let studio = row("Studio", cells: [cell("fable", 12), cell("week", 71), cell("five", 64)])
    #expect(gauges(for: studio) == [
      .figure(text: "64", fraction: 0.64, level: .ok), .figure(text: "71", fraction: 0.71, level: .ok), .figure(text: "12", fraction: 0.12, level: .ok),
    ])
  }

  @Test func aLimitTheRowCarriesNoCellForHasNoFigureYet() {
    let side = row("Side", cells: [cell("five", 12), cell("week", 35)])
    #expect(gauges(for: side) == [.figure(text: "12", fraction: 0.12, level: .ok), .figure(text: "35", fraction: 0.35, level: .ok), .noFigure])
    #expect(gauges(for: row("Pilot", cells: [])) == [.noFigure, .noFigure, .noFigure])
  }

  // The stale flag is the helper's and is trusted; the board still carries a stale row's old figures.
  @Test func aRowTheBoardFlagsStaleDrawsTheDashedBoxInEveryGaugeAndNeverItsOldFigures() {
    let since = At.ms("2026-11-20 08:30")
    let archive = row("Archive", stale: true, notReadSince: since, cells: [cell("five", 0, readAt: since), cell("week", 40, readAt: since), cell("fable", 100, readAt: since)])
    #expect(gauges(for: archive) == [.noFigure, .noFigure, .noFigure])
    #expect(gauges(for: row("Archive", stale: true, cells: [cell("five", 12)])) == [.noFigure, .noFigure, .noFigure])
  }

  @Test func theMenuBarItemIsEmptyWhenTheAccountInUseIsStale() {
    let since = At.ms("2026-11-20 08:30")
    let rows = [row("Archive", inUse: true, stale: true, notReadSince: since, cells: [cell("five", 82), cell("week", 40)])]
    #expect(menuBarFractions(rows) == [0, 0, 0])
  }

  @Test func theColumnsAreFiveHourWeekAndFable() {
    #expect(limitColumns.map(\.label) == ["5 hr", "Week", "Fable"])
    #expect(limitColumns.map(\.window) == ["five", "week", "fable"])
  }

  @Test func theMenuBarItemShowsTheAccountInUse() {
    let rows = [
      row("Side", cells: [cell("five", 12), cell("week", 35), cell("fable", 20)]),
      row("Work", inUse: true, cells: [cell("five", 140), cell("week", 17), cell("fable", nil)]),
    ]
    #expect(menuBarFractions(rows) == [1, 0.17, 0])
  }

  @Test func theMenuBarItemIsEmptyWithNoAccountInUse() {
    #expect(menuBarFractions([row("Side", cells: [cell("five", 12), cell("week", 35)])]) == [0, 0, 0])
    #expect(menuBarFractions([]) == [0, 0, 0])
  }
}

@Suite struct PaletteTests {
  @Test func theDarkColorsAreTheSettledOnes() {
    let dark = Palette.of(.dark)
    #expect(dark.blue == RGBA(hex: 0x409cff))
    #expect(dark.yellow == RGBA(hex: 0xffd60a))
    #expect(dark.orange == RGBA(hex: 0xff9f0a))
    #expect(dark.green == RGBA(hex: 0x30d158))
    #expect(dark.red == RGBA(hex: 0xff453a))
    #expect(dark.background == RGBA(hex: 0x1c1c1e))
    #expect(dark.text == RGBA(hex: 0xf2f2f2))
  }

  @Test func theLightColorsAreTheSettledOnes() {
    let light = Palette.of(.light)
    #expect(light.blue == RGBA(hex: 0x0a62c9))
    #expect(light.yellow == RGBA(hex: 0xf2b600))
    #expect(light.orange == RGBA(hex: 0xb34a00))
    #expect(light.green == RGBA(hex: 0x1d7f3a))
    #expect(light.red == RGBA(hex: 0xc62828))
    #expect(light.background == RGBA(hex: 0xffffff))
    #expect(light.text == RGBA(hex: 0x1c1c1e))
  }

  @Test(arguments: Theme.allCases)
  func gaugesAreBlueThenYellowThenOrangeAndNeverRed(theme: Theme) {
    let palette = Palette.of(theme)
    #expect(palette.fill(.ok) == palette.blue)
    #expect(palette.fill(.high) == palette.yellow)
    #expect(palette.fill(.full) == palette.orange)
    for level in GaugeLevel.allCases { #expect(palette.fill(level) != palette.red) }
    #expect(palette.red != palette.orange)
  }

  @Test func theNumberOverLightYellowIsDark() {
    let light = Palette.of(.light)
    #expect(light.numberOnFill(.high) == RGBA(hex: 0x1c1c1e))
    #expect(light.numberOnFill(.ok) == RGBA(hex: 0xffffff))
    #expect(light.numberOnFill(.full) == RGBA(hex: 0xffffff))
    #expect(Palette.of(.dark).numberOnFill(.high) == RGBA(hex: 0x1c1c1e))
  }

  @Test(arguments: Theme.allCases)
  func useByIsGreenProblemsAreRedAndTheAccountInUseIsBlue(theme: Theme) {
    let palette = Palette.of(theme)
    #expect(palette.words(.useFirst) == palette.green)
    #expect(palette.words(.problem) == palette.red)
    #expect(palette.words(.plain) == palette.muted)
    #expect(palette.inUseMark == palette.blue)
    #expect(palette.green != palette.muted)
  }
}
