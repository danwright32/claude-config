import SwiftUI

public struct SettingsHandlers {
  public var onSwitch: (String, Bool) -> Void = { _, _ in }
  public var onMore: (SettingsRow) -> Void = { _ in }
  public var onMorePlaced: (String, CGRect) -> Void = { _, _ in }
  public var onEdit: (AccountEditEvent) -> Void = { _ in }

  public init() {}
}

public struct SettingsKeyboard: Equatable, Sendable {
  public var row = SettingsFocus()
  public var sheet: SheetButton?

  public init(row: SettingsFocus = SettingsFocus(), sheet: SheetButton? = nil) {
    self.row = row
    self.sheet = sheet
  }
}

public struct SettingsView: View {
  public let model: SettingsModel
  public let theme: Theme
  public let keyboard: SettingsKeyboard
  public let openMenu: String?
  public let handlers: SettingsHandlers

  private static let space = "settings"

  public init(model: SettingsModel, theme: Theme, keyboard: SettingsKeyboard, openMenu: String? = nil, handlers: SettingsHandlers = SettingsHandlers()) {
    self.model = model
    self.theme = theme
    self.keyboard = keyboard
    self.openMenu = openMenu
    self.handlers = handlers
  }

  public init(model: SettingsModel, theme: Theme, focus: SettingsFocus = SettingsFocus(), openMenu: String? = nil) {
    self.init(model: model, theme: theme, keyboard: SettingsKeyboard(row: focus), openMenu: openMenu)
  }

  private var palette: Palette { .of(theme) }

  public var body: some View {
    ZStack(alignment: .top) {
      rows.accessibilityHidden(model.sheet != nil)
      if let sheet = model.sheet {
        sheetView(sheet).hidden()
      }
    }
    .overlay(alignment: .top) {
      if let sheet = model.sheet {
        ZStack(alignment: .top) {
          Color.black.opacity(theme == .dark ? 0.42 : 0.22).contentShape(Rectangle()).onTapGesture {}
          sheetView(sheet)
        }
      }
    }
    .frame(width: SettingsMetrics.width, alignment: .top)
    .background(palette.window.color)
    .clipped()
    .coordinateSpace(name: Self.space)
  }

  private func sheetView(_ sheet: DeleteSheet) -> some View {
    DeleteSheetView(sheet: sheet, palette: palette, theme: theme, focus: keyboard.sheet, onEdit: handlers.onEdit)
  }

  private var rows: some View {
    VStack(alignment: .leading, spacing: 0) {
      Text(SettingsWords.showInList).font(.system(size: 11)).foregroundStyle(palette.muted.color).lineLimit(1)
        .frame(maxWidth: .infinity, alignment: .trailing)
        .frame(height: SettingsMetrics.headingLine)
        .padding(.top, SettingsMetrics.headingAbove).padding(.bottom, SettingsMetrics.headingBelow)
        .accessibilityAddTraits(.isHeader)
      ForEach(Array(model.rows.enumerated()), id: \.element.id) { index, row in
        SettingsRowView(
          row: row, palette: palette, theme: theme, focused: keyboard.row.row == index ? keyboard.row.control : nil,
          menuOpen: openMenu == row.id, canEdit: model.canEdit, space: Self.space, handlers: handlers)
      }
    }
    .padding(EdgeInsets(top: SettingsMetrics.topInset, leading: SettingsMetrics.sideInset, bottom: SettingsMetrics.bottomInset, trailing: SettingsMetrics.sideInset))
    .frame(width: SettingsMetrics.width, alignment: .leading)
  }
}

/// The Settings window's content in the theme the Mac is showing.
public struct ThemedSettingsView: View {
  @Environment(\.colorScheme) private var scheme
  public let model: SettingsModel
  public let keyboard: SettingsKeyboard
  public let openMenu: String?
  public let handlers: SettingsHandlers

  public init(model: SettingsModel, keyboard: SettingsKeyboard, openMenu: String?, handlers: SettingsHandlers) {
    self.model = model
    self.keyboard = keyboard
    self.openMenu = openMenu
    self.handlers = handlers
  }

  public var body: some View {
    SettingsView(model: model, theme: scheme == .dark ? .dark : .light, keyboard: keyboard, openMenu: openMenu, handlers: handlers)
  }
}

struct SettingsRowView: View {
  let row: SettingsRow
  let palette: Palette
  let theme: Theme
  let focused: SettingsFocus.Control?
  let menuOpen: Bool
  let canEdit: Bool
  let space: String
  let handlers: SettingsHandlers

  var body: some View {
    VStack(spacing: 0) {
      Rectangle().fill(palette.line.color).frame(height: 1)
      HStack(spacing: SettingsMetrics.nameGap) {
        if let field = row.renaming {
          RenameFieldView(account: row.name, field: field, palette: palette, theme: theme, onEdit: handlers.onEdit)
        } else {
          Text(row.name).font(.system(size: 13, weight: .semibold)).foregroundStyle(palette.text.color)
            .lineLimit(1).truncationMode(.tail)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityHidden(true)
          MoreButton(name: row.moreName, open: menuOpen, enabled: canEdit, focused: focused == .more, palette: palette) { handlers.onMore(row) }
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(space)) } action: { handlers.onMorePlaced(row.id, $0) }
        }
        ShowSwitch(look: .of(on: row.on, palette: palette), name: row.switchName, focused: focused == .show, palette: palette) { handlers.onSwitch(row.id, !row.on) }
          .frame(width: SettingsMetrics.switchCell, alignment: .trailing)
      }
      .frame(height: SettingsMetrics.rowContent)
      .padding(.top, SettingsMetrics.rowPadding)
      if let words = row.says?.words {
        ProblemWords(what: words.what, next: words.next, palette: palette, fontSize: SettingsMetrics.notSavedFontSize, lineHeight: SettingsMetrics.notSavedLineHeight)
          .padding(.top, SettingsMetrics.notSavedAbove)
      }
    }
    .padding(.bottom, SettingsMetrics.rowPadding)
  }
}

struct ProblemWords: View {
  let what: String
  let next: String
  let palette: Palette
  let fontSize: CGFloat
  let lineHeight: CGFloat

  var body: some View {
    SettledText(
      text: Text(what).fontWeight(.semibold).foregroundStyle(palette.red.color) + Text(" " + next).foregroundStyle(palette.note.color),
      fontSize: fontSize, lineHeight: lineHeight
    )
    .frame(maxWidth: .infinity, alignment: .leading)
  }
}

/// A Show in list switch. It draws no words: the line over the switches says what they set, and
/// its name for a screen reader adds whose it is.
struct ShowSwitch: View {
  let look: SwitchLook
  let name: String
  let focused: Bool
  let palette: Palette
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
    .keyboardRing(focused, cornerRadius: SwitchLook.size.height / 2, palette: palette)
    .contentShape(Rectangle())
    .onTapGesture(perform: onPress)
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(name)
    .accessibilityValue(look.spoken)
    .accessibilityAddTraits(.isToggle)
    .accessibilityAction { onPress() }
  }
}
