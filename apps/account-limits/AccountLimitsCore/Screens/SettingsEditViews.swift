import AppKit
import SwiftUI

extension EnvironmentValues {
  @Entry var fieldsDrawnStill = false
}

extension View {
  func keyboardRing(_ on: Bool, cornerRadius: CGFloat, palette: Palette) -> some View {
    overlay {
      if on {
        RoundedRectangle(cornerRadius: cornerRadius + 3).strokeBorder(palette.blue.color, lineWidth: 2).padding(-3)
      }
    }
  }
}

struct MoreButton: View {
  let name: String
  let open: Bool
  let enabled: Bool
  let focused: Bool
  let palette: Palette
  let onPress: () -> Void

  private static let box = RoundedRectangle(cornerRadius: SettingsMetrics.buttonCorner)

  var body: some View {
    HStack(spacing: SettingsMetrics.moreDotGap) {
      ForEach(0..<3, id: \.self) { _ in
        Circle().fill(open ? palette.text.color : palette.quiet.color).frame(width: SettingsMetrics.moreDot, height: SettingsMetrics.moreDot)
      }
    }
    .frame(width: SettingsMetrics.more, height: SettingsMetrics.more)
    .background(Self.box.fill(open ? palette.buttonFill.color : .clear))
    .overlay(Self.box.strokeBorder(palette.buttonEdge.color, lineWidth: 1))
    .keyboardRing(focused, cornerRadius: SettingsMetrics.buttonCorner, palette: palette)
    .opacity(enabled ? 1 : SettingsMetrics.held)
    .contentShape(Rectangle())
    .onTapGesture { if enabled { onPress() } }
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(name)
    .accessibilityAddTraits(.isButton)
    .accessibilityAction { onPress() }
    .disabled(!enabled)
  }
}

struct WordButton: View {
  enum Kind {
    case quiet
    case save
    case delete
  }

  let words: String
  let kind: Kind
  let palette: Palette
  var enabled = true
  var focused = false
  let onPress: () -> Void

  private static let box = RoundedRectangle(cornerRadius: SettingsMetrics.buttonCorner)

  private var fill: Color {
    switch kind {
    case .quiet: .clear
    case .save: palette.blue.color
    case .delete: palette.red.color
    }
  }

  var body: some View {
    Text(words).font(.system(size: 11, weight: kind == .quiet ? .medium : .semibold)).monospacedDigit()
      .foregroundStyle(kind == .quiet ? palette.quiet.color : palette.onFill.color)
      .lineLimit(1).fixedSize()
      .padding(.horizontal, 9)
      .frame(height: SettingsMetrics.rowContent)
      .background(Self.box.fill(fill))
      .overlay(Self.box.strokeBorder(kind == .quiet ? palette.buttonEdge.color : fill, lineWidth: 1))
      .keyboardRing(focused, cornerRadius: SettingsMetrics.buttonCorner, palette: palette)
      .opacity(enabled ? 1 : SettingsMetrics.held)
      .contentShape(Rectangle())
      .onTapGesture { if enabled { onPress() } }
      .accessibilityElement(children: .ignore)
      .accessibilityLabel(words)
      .accessibilityAddTraits(.isButton)
      .accessibilityAction { onPress() }
      .disabled(!enabled)
  }
}

struct RenameFieldView: View {
  @Environment(\.fieldsDrawnStill) private var still

  let account: String
  let field: RenameField
  let palette: Palette
  let theme: Theme
  let onEdit: (AccountEditEvent) -> Void

  private static let box = RoundedRectangle(cornerRadius: SettingsMetrics.buttonCorner)

  var body: some View {
    HStack(spacing: SettingsMetrics.nameGap) {
      words
        .font(.system(size: 13, weight: .semibold)).foregroundStyle(palette.text.color).lineLimit(1)
        .padding(.horizontal, SettingsMetrics.fieldInset)
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(height: SettingsMetrics.field)
        .background(Self.box.fill(theme == .dark ? palette.background.color : .white))
        .overlay(Self.box.strokeBorder(field.saving ? palette.buttonEdge.color : palette.blue.color, lineWidth: 1))
        .overlay {
          if !field.saving {
            RoundedRectangle(cornerRadius: SettingsMetrics.buttonCorner + 2).strokeBorder(palette.blue.color.opacity(0.35), lineWidth: 2).padding(-2)
          }
        }
        .opacity(field.saving ? SettingsMetrics.held : 1)
        .padding(.leading, -SettingsMetrics.fieldInset)
      HStack(spacing: SettingsMetrics.pairGap) {
        if !field.saving {
          WordButton(words: SettingsWords.cancel, kind: .quiet, palette: palette) { onEdit(.cancelChosen) }
        }
        WordButton(words: field.save, kind: .save, palette: palette, enabled: field.canSave) { onEdit(.saveChosen) }
      }
    }
  }

  @ViewBuilder private var words: some View {
    if still {
      Text(field.text)
    } else {
      NameField(text: field.text, enabled: !field.saving, color: palette.text, label: SettingsWords.fieldName(account), onEdit: onEdit)
        .padding(.horizontal, -NameField.ownInset)
    }
  }
}

struct NameField: NSViewRepresentable {
  static let ownInset: CGFloat = 2
  static let longestName = 100

  let text: String
  let enabled: Bool
  let color: RGBA
  let label: String
  let onEdit: (AccountEditEvent) -> Void

  final class Field: NSTextField {
    override func viewDidMoveToWindow() {
      super.viewDidMoveToWindow()
      takeKeyboard()
    }

    func takeKeyboard() {
      if isEnabled { window?.makeFirstResponder(self) }
    }
  }

  @MainActor
  final class Coordinator: NSObject, NSTextFieldDelegate {
    var onEdit: (AccountEditEvent) -> Void

    private let limit: Int

    init(startingWith text: String, onEdit: @escaping (AccountEditEvent) -> Void) {
      self.onEdit = onEdit
      limit = max(NameField.longestName, (text as NSString).length)
    }

    func controlTextDidChange(_ notification: Notification) {
      guard let field = notification.object as? NSTextField else { return }
      if let editor = field.currentEditor() { dropWhatDoesNotFit(in: editor) }
      onEdit(.typed(field.stringValue))
    }

    private func dropWhatDoesNotFit(in editor: NSText) {
      let text = editor.string as NSString
      let caret = editor.selectedRange.location
      let start = max(0, caret - (text.length - limit))
      guard text.length > limit, start < caret else { return }
      editor.replaceCharacters(in: text.rangeOfComposedCharacterSequences(for: NSRange(location: start, length: caret - start)), with: "")
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy command: Selector) -> Bool {
      switch command {
      case #selector(NSResponder.insertNewline(_:)): onEdit(.saveChosen)
      case #selector(NSResponder.cancelOperation(_:)): onEdit(.cancelChosen)
      default: return false
      }
      return true
    }
  }

  func makeCoordinator() -> Coordinator { Coordinator(startingWith: text, onEdit: onEdit) }

  func makeNSView(context: Context) -> Field {
    let field = Field(string: text)
    field.isBordered = false
    field.drawsBackground = false
    field.focusRingType = .none
    field.font = .systemFont(ofSize: 13, weight: .semibold)
    field.usesSingleLineMode = true
    field.cell?.isScrollable = true
    field.cell?.wraps = false
    field.setContentHuggingPriority(.defaultLow, for: .horizontal)
    field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    field.setAccessibilityLabel(label)
    field.delegate = context.coordinator
    return field
  }

  func updateNSView(_ field: Field, context: Context) {
    context.coordinator.onEdit = onEdit
    field.textColor = NSColor(color.color)
    if field.stringValue != text { field.stringValue = text }
    if field.isEnabled != enabled {
      field.isEnabled = enabled
      field.takeKeyboard()
    }
  }
}

struct DeleteSheetView: View {
  let sheet: DeleteSheet
  let palette: Palette
  let theme: Theme
  let focus: SheetButton?
  let onEdit: (AccountEditEvent) -> Void

  private static let box = RoundedRectangle(cornerRadius: SettingsMetrics.sheetCorner)

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      Text(sheet.title).font(.system(size: 13, weight: .semibold)).foregroundStyle(palette.text.color)
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityAddTraits(.isHeader)
        .padding(.bottom, 5)
      SettledText(text: Text(SettingsWords.deleteBody).foregroundStyle(palette.note.color), fontSize: SettingsMetrics.sheetFontSize, lineHeight: SettingsMetrics.sheetLineHeight)
        .padding(.bottom, 12)
      if sheet.failed {
        ProblemWords(
          what: SettingsWords.notDeleted, next: SettingsWords.notSavedNext, palette: palette,
          fontSize: SettingsMetrics.sheetFontSize, lineHeight: SettingsMetrics.sheetLineHeight
        )
        .padding(.bottom, 12)
      }
      HStack(spacing: 8) {
        Spacer(minLength: 0)
        if let underWay = sheet.underWay {
          WordButton(words: underWay, kind: .delete, palette: palette, enabled: false) {}
        } else {
          WordButton(words: SettingsWords.cancel, kind: .quiet, palette: palette, focused: focus == .cancel) { onEdit(.cancelChosen) }
          WordButton(words: sheet.failed ? SettingsWords.tryAgain : SettingsWords.delete, kind: .delete, palette: palette, focused: focus == .delete) { onEdit(.confirmed) }
        }
      }
    }
    .padding(EdgeInsets(top: 15, leading: 17, bottom: 13, trailing: 17))
    .background(Self.box.fill(theme == .dark ? palette.window.color : .white).shadow(color: .black.opacity(0.5), radius: 20, y: 14))
    .overlay(Self.box.strokeBorder(palette.dash.color, lineWidth: 1))
    .padding(.horizontal, SettingsMetrics.sheetInset)
    .padding(.top, SettingsMetrics.sheetTop).padding(.bottom, SettingsMetrics.sheetInset)
    .accessibilityElement(children: .contain)
    .accessibilityAddTraits(.isModal)
  }
}
