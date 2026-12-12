import AppKit
import Combine
import Sparkle
import SwiftUI

struct MenuContentView: View {
    @ObservedObject var store: QuotaStore
    var updater: SPUUpdater? = nil
    @State private var expanded: Set<QuotaProvider> = []
    @State private var isShowingSettings = false

    var body: some View {
        Group {
            if isShowingSettings {
                settingsPage
            } else {
                quotaPage
            }
        }
        .padding(14)
        .frame(width: 300)
        .fixedSize(horizontal: false, vertical: true)
        .task { await store.refreshIfStale() }
    }

    private var quotaPage: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("额度")
                    .font(.title3.weight(.semibold))
                Spacer()
                if !store.refreshing.isEmpty {
                    ProgressView()
                        .controlSize(.small)
                        .accessibilityLabel("正在刷新")
                }
                Button {
                    Task { await store.refresh() }
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .disabled(store.configured.isEmpty || !store.refreshing.isEmpty)
                .help("刷新")
                .accessibilityLabel("刷新")
                Button {
                    isShowingSettings = true
                } label: {
                    Image(systemName: "gearshape")
                }
                .help("设置")
                .accessibilityLabel("设置")
            }
            .buttonStyle(.borderless)

            if store.configured.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text("添加 API Key 后查看额度")
                        .foregroundStyle(.secondary)
                    Button("打开设置") {
                        isShowingSettings = true
                    }
                }
                .padding(.vertical, 8)
            } else {
                providerRows
            }

            if let notice = store.storageNotice {
                Text(notice)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Divider()

            HStack {
                let updatedAt = store.lastUpdatedAt?.formatted(Date.VerbatimFormatStyle.quotaTimestamp) ?? "—"
                Text("Update at \(updatedAt)")
                    .monospacedDigit()
                Spacer()
                Button("退出") {
                    NSApplication.shared.terminate(nil)
                }
                .buttonStyle(.borderless)
            }
            .foregroundStyle(.secondary)
            .font(.caption)
        }
    }

    private var settingsPage: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Button {
                    isShowingSettings = false
                } label: {
                    Label("返回额度", systemImage: "chevron.left")
                }
                .buttonStyle(.borderless)
                Spacer()
            }
            .overlay {
                Text("设置")
                    .font(.title3.weight(.semibold))
                    .accessibilityAddTraits(.isHeader)
            }

            Divider()
            SettingsView(store: store)

            if let updater {
                Divider()
                CheckForUpdatesButton(updater: updater)
            }
        }
    }

    private var providerRows: some View {
        VStack(spacing: 8) {
            ForEach(QuotaProvider.allCases.filter { store.configured.contains($0) }) { provider in
                ProviderRow(
                    provider: provider,
                    snapshot: store.snapshots[provider],
                    failure: store.failures[provider],
                    isRefreshing: store.refreshing.contains(provider),
                    expanded: Binding(
                        get: { expanded.contains(provider) },
                        set: { if $0 { expanded.insert(provider) } else { expanded.remove(provider) } }
                    )
                )
            }
        }
    }
}

private struct CheckForUpdatesButton: View {
    let updater: SPUUpdater
    @State private var canCheck = false

    var body: some View {
        Button("检查更新…") {
            NSApp.activate()
            updater.checkForUpdates()
        }
        .buttonStyle(.borderless)
        .disabled(!canCheck)
        .onReceive(updater.publisher(for: \.canCheckForUpdates)) { canCheck = $0 }
    }
}

extension Date.VerbatimFormatStyle {
    static let quotaTimestamp = Self(
        format: "\(year: .padded(4))-\(month: .twoDigits)-\(day: .twoDigits) \(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased)):\(minute: .twoDigits)",
        locale: Locale(identifier: "en_US_POSIX"),
        timeZone: .autoupdatingCurrent,
        calendar: Calendar(identifier: .gregorian)
    )
}

#if DEBUG
#Preview("额度窗口") {
    let now = Date.now
    MenuContentView(store: QuotaStore(previewSnapshots: [
        .deepSeek: QuotaSnapshot(
            usage: Usage(balances: [
                AccountBalance(currency: "CNY", total: 42.5, toppedUp: 40, granted: 2.5)
            ]),
            fetchedAt: now
        ),
        .kimiCode: QuotaSnapshot(
            usage: Usage(
                fiveHour: QuotaWindow(remainingRatio: 0.64, resetAt: now.addingTimeInterval(3_600)),
                weekly: QuotaWindow(remainingRatio: 0.81, resetAt: now.addingTimeInterval(172_800))
            ),
            fetchedAt: now
        ),
        .miniMax: QuotaSnapshot(
            usage: Usage(
                fiveHour: QuotaWindow(remainingRatio: 0.78, resetAt: now.addingTimeInterval(7_200)),
                weekly: QuotaWindow(remainingRatio: 0.91, resetAt: now.addingTimeInterval(259_200))
            ),
            fetchedAt: now
        )
    ]))
    .background(.regularMaterial)
}
#endif
