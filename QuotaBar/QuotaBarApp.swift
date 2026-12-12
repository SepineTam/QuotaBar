import Sparkle
import SwiftUI

@main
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
        updaterController = Self.isRunningForPreviews ? nil : SPUStandardUpdaterController(
            startingUpdater: true,
            updaterDelegate: nil,
            userDriverDelegate: nil
        )
        #if DEBUG
        if Self.isRunningForPreviews {
            _store = StateObject(wrappedValue: QuotaStore(previewSnapshots: [:]))
            return
        }
        #endif
        _store = StateObject(wrappedValue: QuotaStore())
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
