import SwiftUI

// What the Settings window holds under its title bar: one line reading Show in list, and a row for
// every account with its switch. These views draw a SettingsModel with a Palette and decide
// nothing; a press on a switch is handed back to the app.

public struct SettingsView: View {
  public let model: SettingsModel
  public let theme: Theme
  /// The row the keyboard is on, if a key has moved it there.
  public let focus: SettingsFocus
  /// Called with an account's key and what its switch is being set to.
  public let onSwitch: (String, Bool) -> Void

  public init(model: SettingsModel, theme: Theme, focus: SettingsFocus = SettingsFocus(), onSwitch: @escaping (String, Bool) -> Void = { _, _ in }) {
    self.model = model
    self.theme = theme
    self.focus = focus
    self.onSwitch = onSwitch
  }

  private var palette: Palette { .of(theme) }

  public var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      Text(SettingsWords.showInList).font(.system(size: 11)).foregroundStyle(palette.muted.color).lineLimit(1)
        .frame(maxWidth: .infinity, alignment: .trailing)
        .frame(height: SettingsMetrics.headingLine)
        .padding(.top, SettingsMetrics.headingAbove).padding(.bottom, SettingsMetrics.headingBelow)
        .accessibilityAddTraits(.isHeader)
      ForEach(Array(model.rows.enumerated()), id: \.element.id) { index, row in
        SettingsRowView(row: row, palette: palette, focused: focus.row == index) { onSwitch(row.id, !row.on) }
      }
    }
    .padding(EdgeInsets(top: SettingsMetrics.topInset, leading: SettingsMetrics.sideInset, bottom: SettingsMetrics.bottomInset, trailing: SettingsMetrics.sideInset))
    .frame(width: SettingsMetrics.width, alignment: .leading)
    .background(palette.window.color)
  }
}

/// The Settings window's content in the theme the Mac is showing.
public struct ThemedSettingsView: View {
  @Environment(\.colorScheme) private var scheme
  public let model: SettingsModel
  public let focus: SettingsFocus
  public let onSwitch: (String, Bool) -> Void

  public init(model: SettingsModel, focus: SettingsFocus, onSwitch: @escaping (String, Bool) -> Void) {
    self.model = model
    self.focus = focus
    self.onSwitch = onSwitch
  }

  public var body: some View {
    SettingsView(model: model, theme: scheme == .dark ? .dark : .light, focus: focus, onSwitch: onSwitch)
  }
}

struct SettingsRowView: View {
  let row: SettingsRow
  let palette: Palette
  let focused: Bool
  let onPress: () -> Void

  var body: some View {
    VStack(spacing: 0) {
      Rectangle().fill(palette.line.color).frame(height: 1)
      HStack(spacing: SettingsMetrics.nameGap) {
        Text(row.name).font(.system(size: 13, weight: .semibold)).foregroundStyle(palette.text.color)
          .lineLimit(1).truncationMode(.tail)
          .frame(maxWidth: .infinity, alignment: .leading)
          .accessibilityHidden(true)
        ShowSwitch(look: .of(on: row.on, palette: palette), name: row.switchName, focused: focused, ring: palette.blue, onPress: onPress)
          .frame(width: SettingsMetrics.switchCell, alignment: .trailing)
      }
      .frame(height: SettingsMetrics.rowContent)
      .padding(.vertical, SettingsMetrics.rowPadding)
    }
  }
}

/// A Show in list switch. It draws no words: the line over the switches says what they set, and
/// its name for a screen reader adds whose it is.
struct ShowSwitch: View {
  let look: SwitchLook
  let name: String
  let focused: Bool
  let ring: RGBA
  let onPress: () -> Void

  private static let box = RoundedRectangle(cornerRadius: SwitchLook.size.height / 2)

  var body: some View {
    ZStack(alignment: .topLeading) {
      // The fill goes under the edge, as a browser fills a box under its border.
      Self.box.fill(look.fill.color)
      Self.box.strokeBorder(look.edge.color, lineWidth: 1)
      Circle().fill(look.knobColor.color).frame(width: SwitchLook.knob, height: SwitchLook.knob)
        .offset(x: look.knobX, y: SwitchLook.knobInset)
    }
    .frame(width: SwitchLook.size.width, height: SwitchLook.size.height)
    // Where the keyboard is, drawn outside the switch so the switch itself never changes size.
    .overlay {
      if focused {
        RoundedRectangle(cornerRadius: SwitchLook.size.height / 2 + 3).strokeBorder(ring.color, lineWidth: 2).padding(-3)
      }
    }
    .contentShape(Rectangle())
    .onTapGesture(perform: onPress)
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(name)
    .accessibilityValue(look.spoken)
    .accessibilityAddTraits(.isToggle)
    .accessibilityAction { onPress() }
  }
}
