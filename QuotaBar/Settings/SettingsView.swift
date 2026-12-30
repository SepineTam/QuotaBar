import AppKit
import Combine
import ServiceManagement
import Sparkle
import SwiftUI

struct SettingsView: View {
    @ObservedObject var store: QuotaStore
    var updater: SPUUpdater? = nil
    @State private var drafts: [QuotaProvider: String] = [:]
    @State private var revealed: Set<QuotaProvider> = []
    @State private var saveErrors: Set<QuotaProvider> = []
    @State private var canCheckForUpdates = false
    @State private var launchAtLoginStatus: SMAppService.Status = .notRegistered
    @State private var launchAtLoginError: String?
    @State private var focus: KeyField?

    private struct KeyField: Hashable {
        let provider: QuotaProvider
        let revealed: Bool
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(spacing: 12) {
                ForEach(QuotaProvider.allCases) { provider in
                    if provider != QuotaProvider.allCases.first {
                        Divider()
                    }
                    providerSection(for: provider)
                }
            }

            Divider()

            QuotaAlertSettingsView(alerts: store.alerts)

            Divider()

            launchAtLoginSection

            Divider()

            HStack {
                if let updater {
                    Button("检查更新…") {
                        NSApp.activate()
                        updater.checkForUpdates()
                    }
                    .buttonStyle(.borderless)
                    .disabled(!canCheckForUpdates)
                    .onReceive(updater.publisher(for: \.canCheckForUpdates)) { canCheckForUpdates = $0 }
                }
                Spacer()
                Button("保存") {
                    save(QuotaProvider.allCases)
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .onAppear {
            drafts = Dictionary(uniqueKeysWithValues: QuotaProvider.allCases.map {
                ($0, store.key(for: $0))
            })
            revealed.removeAll()
            saveErrors.removeAll()
            launchAtLoginError = nil
            refreshLaunchAtLoginStatus()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            refreshLaunchAtLoginStatus()
        }
        .onChange(of: focus?.provider) { previous, _ in
            if let previous { save([previous]) }
        }
        .onDisappear {
            let editedProviders = QuotaProvider.allCases.filter { provider in
                guard let draft = drafts[provider] else { return false }
                return draft.trimmingCharacters(in: .whitespacesAndNewlines) != store.key(for: provider)
            }
            save(editedProviders)
        }
    }

    private var launchAtLoginSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            Toggle("开机自启", isOn: Binding(
                get: { launchAtLoginStatus == .enabled || launchAtLoginStatus == .requiresApproval },
                set: updateLaunchAtLogin
            ))
            .toggleStyle(.switch)
            .controlSize(.small)

            if launchAtLoginStatus == .requiresApproval {
                Text("需要在系统设置中允许 QuotaBar 自启。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Button("打开系统设置") {
                    SMAppService.openSystemSettingsLoginItems()
                }
                .buttonStyle(.borderless)
            }

            if let launchAtLoginError {
                Text(launchAtLoginError)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var isRunningForPreviews: Bool {
        ProcessInfo.processInfo.environment["XCODE_RUNNING_FOR_PREVIEWS"] == "1"
    }

    private func refreshLaunchAtLoginStatus() {
        guard !isRunningForPreviews else { return }
        launchAtLoginStatus = SMAppService.mainApp.status
    }

    private func updateLaunchAtLogin(_ enabled: Bool) {
        launchAtLoginError = nil
        if isRunningForPreviews {
            launchAtLoginStatus = enabled ? .enabled : .notRegistered
            return
        }

        let service = SMAppService.mainApp
        defer { refreshLaunchAtLoginStatus() }
        do {
            if enabled {
                if service.status == .notRegistered || service.status == .notFound {
                    try service.register()
                }
            } else if service.status == .enabled || service.status == .requiresApproval {
                try service.unregister()
            }
        } catch {
            launchAtLoginError = "\(enabled ? "开启" : "关闭")开机自启失败：\(error.localizedDescription)"
        }
    }

    private func providerSection(for provider: QuotaProvider) -> some View {
        let name = provider.name
        let isRevealed = revealed.contains(provider)
        let draft = Binding(
            get: { drafts[provider, default: ""] },
            set: { drafts[provider] = $0 }
        )

        return VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 8) {
                Image(brandIcon(for: provider))
                    .renderingMode(.original)
                    .resizable()
                    .scaledToFit()
                    .frame(width: 20, height: 20)
                    .accessibilityHidden(true)
                Text(name)
                    .font(.callout.weight(.semibold))
                    .accessibilityAddTraits(.isHeader)
            }

            HStack(spacing: 10) {
                Text("API Key")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize()
                    .accessibilityHidden(true)
                keyField(for: provider, draft: draft, isRevealed: isRevealed)
            }
            if let error = error(for: provider) {
                Text(error.message)
                    .font(.caption)
                    .foregroundStyle(error.color)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func keyField(for provider: QuotaProvider, draft: Binding<String>, isRevealed: Bool) -> some View {
        let name = provider.name
        return HStack(spacing: 7) {
            ZStack {
                apiKeyInput(for: provider, draft: draft, isRevealed: false)
                    .opacity(isRevealed ? 0 : 1)
                    .disabled(isRevealed)
                    .accessibilityHidden(isRevealed)

                apiKeyInput(for: provider, draft: draft, isRevealed: true)
                    .opacity(isRevealed ? 1 : 0)
                    .disabled(!isRevealed)
                    .accessibilityHidden(!isRevealed)
            }

            Button {
                let wasEditing = focus?.provider == provider
                if isRevealed {
                    revealed.remove(provider)
                } else {
                    revealed.insert(provider)
                }
                if wasEditing {
                    focus = KeyField(provider: provider, revealed: !isRevealed)
                }
            } label: {
                Image(systemName: isRevealed ? "eye.slash" : "eye")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
                    .frame(width: 24, height: 24)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .focusable(false)
            .accessibilityLabel(isRevealed ? "隐藏 \(name) Key" : "显示 \(name) Key")
        }
        .padding(.leading, 9)
        .padding(.trailing, 4)
        .frame(height: 30)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 7))
        .overlay {
            RoundedRectangle(cornerRadius: 7)
                .strokeBorder(focus?.provider == provider ? Color.accentColor : .primary.opacity(0.10))
                .allowsHitTesting(false)
        }
    }

    private func apiKeyInput(for provider: QuotaProvider, draft: Binding<String>, isRevealed: Bool) -> some View {
        let field = KeyField(provider: provider, revealed: isRevealed)
        let isFocused = Binding(
            get: { focus == field },
            set: { focused in
                if focused {
                    focus = field
                } else if focus == field {
                    focus = nil
                }
            }
        )
        return APIKeyTextField(
            text: draft,
            isFocused: isFocused,
            isSecure: !isRevealed,
            accessibilityLabel: "\(provider.name) API Key"
        )
    }

    private func error(for provider: QuotaProvider) -> (message: String, color: Color)? {
        if saveErrors.contains(provider) {
            return ("保存失败，请再点一次「保存」。", .red)
        }
        let key = store.key(for: provider)
        let draft = drafts[provider, default: key].trimmingCharacters(in: .whitespacesAndNewlines)
        guard draft == key, !store.refreshing.contains(provider), let failure = store.failures[provider] else {
            return nil
        }
        return (failure.localizedDescription, .orange)
    }

    private func brandIcon(for provider: QuotaProvider) -> String {
        switch provider {
        case .deepSeek: "BrandDeepSeek"
        case .kimiCode: "BrandKimi"
        case .miniMax: "BrandMiniMax"
        }
    }

    private func save(_ providers: [QuotaProvider]) {
        var didChange = false
        for provider in providers {
            do {
                if try store.updateKey(drafts[provider, default: ""], for: provider) {
                    didChange = true
                }
                drafts[provider] = store.key(for: provider)
                saveErrors.remove(provider)
            } catch {
                saveErrors.insert(provider)
            }
        }
        if didChange { Task { await store.refresh() } }
    }
}

#if DEBUG
#Preview("设置") {
    SettingsView(store: QuotaStore(previewSnapshots: [:]))
        .padding(14)
        .frame(width: 300)
}
#endif
