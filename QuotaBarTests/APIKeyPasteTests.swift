import AppKit
import Testing
@testable import QuotaBar

@MainActor
struct APIKeyPasteTests {
    @Test(arguments: [false, true])
    func pasteTrimsOnlyTheInsertedText(isSecure: Bool) throws {
        try #require(NSApp is QuotaBarApplication)
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 300, height: 60),
            styleMask: [.titled], backing: .buffered, defer: false
        )
        let field: NSTextField = isSecure ? SecureAPIKeyInput() : PlainAPIKeyInput()
        field.frame = NSRect(x: 10, y: 10, width: 280, height: 24)
        field.cell?.wraps = false
        window.contentView?.addSubview(field)
        try #require(window.makeFirstResponder(field))
        let editor = try #require(field.currentEditor() as? NSTextView)
        let pasteboard = NSPasteboard.withUniqueName()
        defer {
            window.makeFirstResponder(nil)
            pasteboard.releaseGlobally()
        }

        for (input, expected) in [
            ("  fake-key  ", "fake-key"),
            ("\tfake-key\r\n", "fake-key"),
            ("fake-key \r\n\n\t", "fake-key"),
            ("\u{00A0}fake \t\r\nkey\u{2003}", "fake \t\r\nkey"),
            (" \t\r\n", ""),
            ("fake-key", "fake-key"),
        ] {
            editor.string = " before after "
            editor.setSelectedRange(NSRange(location: 7, length: 0))
            pasteboard.clearContents()
            try #require(pasteboard.setString(input, forType: .string))
            #expect(APIKeyPaste.insert(from: pasteboard, into: editor))
            #expect(editor.string == " before\(expected) after ")
            #expect(pasteboard.string(forType: .string) == input)
        }

        editor.string = "fake"
        editor.setSelectedRange(NSRange(location: 0, length: 4))
        pasteboard.clearContents()
        try #require(pasteboard.setString(" \t\r\n", forType: .string))
        #expect(APIKeyPaste.insert(from: pasteboard, into: editor))
        #expect(editor.string.isEmpty)

        editor.insertText(" fake ", replacementRange: editor.selectedRange())
        #expect(editor.string == " fake ")
        editor.selectAll(nil)
        #expect(editor.writablePasteboardTypes.isEmpty == isSecure)
    }
}
