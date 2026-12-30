import AppKit
import SwiftUI

struct APIKeyTextField: NSViewRepresentable {
    @Environment(\.isEnabled) private var isEnabled
    @Binding var text: String
    @Binding var isFocused: Bool
    let isSecure: Bool
    let accessibilityLabel: String

    func makeNSView(context: Context) -> NSTextField {
        let field: NSTextField = isSecure ? SecureAPIKeyInput() : PlainAPIKeyInput()
        (field as? APIKeyInput)?.didFocus = { [weak coordinator = context.coordinator, weak field] in
            guard let field else { return }
            coordinator?.didFocus(field)
        }
        field.placeholderString = "输入密钥"
        field.setAccessibilityLabel(accessibilityLabel)
        field.isEditable = true
        field.isSelectable = true
        field.isBordered = false
        field.drawsBackground = false
        field.font = .monospacedSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
        field.cell?.wraps = false
        field.delegate = context.coordinator
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        return field
    }

    func updateNSView(_ field: NSTextField, context: Context) {
        context.coordinator.parent = self
        if field.currentEditor() == nil, field.stringValue != text {
            field.stringValue = text
        }
        field.isEnabled = isEnabled
        if isFocused, field.currentEditor() == nil {
            DispatchQueue.main.async { [weak field, weak coordinator = context.coordinator] in
                guard let field, coordinator?.parent.isFocused == true,
                      field.isEnabled, field.currentEditor() == nil else { return }
                field.window?.makeFirstResponder(field)
            }
        } else if !isFocused, let editor = field.currentEditor(), field.window?.firstResponder === editor {
            field.window?.makeFirstResponder(nil)
        }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: APIKeyTextField

        init(_ parent: APIKeyTextField) {
            self.parent = parent
        }

        func didFocus(_ field: NSTextField) {
            Task { @MainActor in
                guard let editor = field.currentEditor(), field.window?.firstResponder === editor else { return }
                parent.isFocused = true
            }
        }

        func controlTextDidChange(_ notification: Notification) {
            guard let field = notification.object as? NSTextField else { return }
            parent.text = field.currentEditor()?.string ?? field.stringValue
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy command: Selector) -> Bool {
            guard command == #selector(NSResponder.insertNewline(_:)) else { return false }
            control.window?.makeFirstResponder(nil)
            return true
        }

        func controlTextDidEndEditing(_ notification: Notification) {
            guard let field = notification.object as? NSTextField else { return }
            Task { @MainActor in
                if field.currentEditor() == nil, parent.isFocused {
                    parent.isFocused = false
                }
            }
        }
    }
}

protocol APIKeyInput: AnyObject {
    var didFocus: (() -> Void)? { get set }
}

final class PlainAPIKeyInput: NSTextField, APIKeyInput {
    var didFocus: (() -> Void)?

    override func becomeFirstResponder() -> Bool {
        guard super.becomeFirstResponder() else { return false }
        didFocus?()
        return true
    }
}

final class SecureAPIKeyInput: NSSecureTextField, APIKeyInput {
    var didFocus: (() -> Void)?

    override func becomeFirstResponder() -> Bool {
        guard super.becomeFirstResponder() else { return false }
        didFocus?()
        return true
    }
}

enum APIKeyPaste {
    static func insert(from pasteboard: NSPasteboard, into editor: NSTextView) -> Bool {
        guard let pasted = pasteboard.string(forType: .string) else { return false }
        let text = pasted.trimmingCharacters(in: .whitespacesAndNewlines)
        let range = editor.selectedRange()
        if range.length == 0 && text.isEmpty { return true }
        guard let storage = editor.textStorage,
              editor.shouldChangeText(in: range, replacementString: text) else { return true }
        storage.replaceCharacters(in: range, with: text)
        editor.setSelectedRange(NSRange(location: range.location + text.utf16.count, length: 0))
        editor.didChangeText()
        return true
    }
}
