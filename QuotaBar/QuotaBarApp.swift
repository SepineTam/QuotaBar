import AppKit
import Sparkle
import SwiftUI

@main
enum QuotaBarEntryPoint {
    @MainActor
    static func main() {
        _ = QuotaBarApplication.shared
        QuotaBarApp.main()
    }
}

final class QuotaBarApplication: NSApplication {
    override func sendAction(_ action: Selector, to target: Any?, from sender: Any?) -> Bool {
        if action == #selector(NSText.paste(_:)) ||
            action == #selector(NSTextView.pasteAsPlainText(_:)) ||
            action == #selector(NSTextView.pasteAsRichText(_:)) {
            let responder = self.target(forAction: action, to: target, from: sender)
            let editor = responder as? NSTextView ?? (responder as? NSTextField)?.currentEditor() as? NSTextView
            if let editor, pasteAPIKey(into: editor) {
                return true
            }
        }
        return super.sendAction(action, to: target, from: sender)
    }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown,
           event.modifierFlags.intersection([.command, .shift, .option, .control]) == .command,
           event.charactersIgnoringModifiers?.lowercased() == "v",
           let editor = event.window?.firstResponder as? NSTextView, pasteAPIKey(into: editor) {
            return
        }
        super.sendEvent(event)
    }

    private func pasteAPIKey(into editor: NSTextView) -> Bool {
        // Keep the system's secure field editor in charge of masking and copy protection.
        guard let field = editor.delegate as? NSTextField, field is APIKeyInput,
              field.currentEditor() === editor else { return false }
        return APIKeyPaste.insert(from: .general, into: editor)
    }
}

@MainActor
struct QuotaBarApp: App {
    @StateObject private var store: QuotaStore
    private let updaterController: SPUStandardUpdaterController?
    @State private var isMenuBarItemInserted = !QuotaBarApp.isRunningForPreviews

    #if DEBUG
    private static let isRunningForPreviews =
        ProcessInfo.processInfo.environment["XCODE_RUNNING_FOR_PREVIEWS"] == "1"
    #else
    private static let isRunningForPreviews = false
    #endif

    init() {
        if Self.isRunningForPreviews {
            updaterController = nil
        } else {
            let controller = SPUStandardUpdaterController(
                startingUpdater: false,
                updaterDelegate: nil,
                userDriverDelegate: nil
            )
            let interval = controller.updater.updateCheckInterval
            let minimumInterval: TimeInterval = 24 * 60 * 60
            // Sparkle stores user preferences separately from the Info.plist defaults.
            if interval > 0 && interval < minimumInterval {
                controller.updater.updateCheckInterval = minimumInterval
            }
            controller.startUpdater()
            updaterController = controller
        }
        #if DEBUG
        if Self.isRunningForPreviews {
            _store = StateObject(wrappedValue: QuotaStore(previewSnapshots: [:]))
            return
        }
        #endif
        _store = StateObject(wrappedValue: QuotaStore(alerts: .live()))
    }

    var body: some Scene {
        MenuBarExtra(isInserted: $isMenuBarItemInserted) {
            MenuContentView(store: store, updater: updaterController?.updater)
        } label: {
            Image(systemName: "chart.bar.fill")
                .accessibilityLabel("QuotaBar")
                .task {
                    guard !Self.isRunningForPreviews else { return }
                    await store.runAutomaticRefresh()
                }
        }
        .menuBarExtraStyle(.window)
    }
}
