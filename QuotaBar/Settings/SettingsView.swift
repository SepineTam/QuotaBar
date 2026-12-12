import SwiftUI

struct SettingsView: View {
    @ObservedObject var store: QuotaStore
    @State private var drafts: [QuotaProvider: String] = [:]
    @State private var revealed: Set<QuotaProvider> = []
    @State private var saveError: QuotaProvider?
    @FocusState private var focus: KeyField?

    private struct KeyField: Hashable {
        let provider: QuotaProvider
        let revealed: Bool
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("模型配置")
                .font(.title2.weight(.semibold))
                .accessibilityAddTraits(.isHeader)

            VStack(spacing: 12) {
                ForEach(QuotaProvider.allCases) { provider in
                    row(for: provider)
                }
            }

            HStack {
                if let saveError {
                    Label("\(label(for: saveError)) 的 Key 保存失败", systemImage: "exclamationmark.circle")
                        .font(.caption)
                        .foregroundStyle(.red)
                }
                Spacer()
                Button("保存") {
                    save(QuotaProvider.allCases)
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(22)
        .frame(width: 410)
        .onAppear {
            drafts = Dictionary(uniqueKeysWithValues: QuotaProvider.allCases.map {
                ($0, store.key(for: $0))
            })
            revealed.removeAll()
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

    private func row(for provider: QuotaProvider) -> some View {
        let name = label(for: provider)
        let isRevealed = revealed.contains(provider)
        let draft = Binding(
            get: { drafts[provider, default: ""] },
            set: { drafts[provider] = $0 }
        )

        return HStack(spacing: 12) {
            HStack(spacing: 9) {
                Image(brandIcon(for: provider))
                    .renderingMode(.original)
                    .resizable()
                    .scaledToFit()
                    .frame(width: 20, height: 20)
                    .accessibilityHidden(true)
                Text(name)
                    .font(.callout.weight(.medium))
            }
            .frame(width: 96, alignment: .leading)

            HStack(spacing: 7) {
                ZStack {
                    SecureField("输入 Key", text: draft)
                        .focused($focus, equals: KeyField(provider: provider, revealed: false))
                        .opacity(isRevealed ? 0 : 1)
                        .disabled(isRevealed)
                        .accessibilityHidden(isRevealed)

                    TextField("输入 Key", text: draft)
                        .focused($focus, equals: KeyField(provider: provider, revealed: true))
                        .opacity(isRevealed ? 1 : 0)
                        .disabled(!isRevealed)
                        .accessibilityHidden(!isRevealed)
                }
                .textFieldStyle(.plain)
                .font(.system(.body, design: .monospaced))
                .accessibilityLabel("\(name) API Key")
                .onSubmit { focus = nil }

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
    }

    private func label(for provider: QuotaProvider) -> String {
        provider == .kimiCode ? "Kimi" : provider.name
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
                if saveError == provider { saveError = nil }
            } catch {
                saveError = provider
            }
        }
        if didChange { Task { await store.refresh() } }
    }
}

#if DEBUG
#Preview("设置") {
    SettingsView(store: QuotaStore(previewSnapshots: [:]))
}
#endif
