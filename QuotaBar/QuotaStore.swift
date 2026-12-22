import Combine
import Foundation
#if DEBUG
import SwiftData
#endif

@MainActor
final class QuotaStore: ObservableObject {
    @Published private(set) var configured: Set<QuotaProvider> = []
    @Published private(set) var snapshots: [QuotaProvider: QuotaSnapshot] = [:]
    @Published private(set) var failures: [QuotaProvider: UsageError] = [:]
    @Published private(set) var refreshing: Set<QuotaProvider> = []
    @Published private(set) var storageNotice: String?
    let alerts: QuotaAlerts

    var lastUpdatedAt: Date? {
        snapshots.values.map(\.fetchedAt).max()
    }

    private let credentials: (any CredentialStore)?
    private let cache: QuotaCache?
    private let defaults: UserDefaults
    private let makeClient: @MainActor (QuotaProvider, String) -> any ProviderBase
    private let isPreview: Bool
    private var keys: [QuotaProvider: String] = [:]
    private var refreshTask: Task<Void, Never>?
    private var configurationChangedDuringRefresh = false

    private static let environmentOptOut = "QuotaBar.environmentOptOut"

    init(
        credentials: (any CredentialStore)? = nil,
        cache: QuotaCache? = nil,
        defaults: UserDefaults = .standard,
        environment: [String: String] = ProcessInfo.processInfo.environment,
        alerts: QuotaAlerts? = nil,
        makeClient: @escaping @MainActor (QuotaProvider, String) -> any ProviderBase = { $0.client(apiKey: $1) }
    ) {
        let credentials = credentials ?? (try? LocalCredentials())
        let cache = cache ?? (try? QuotaCache())
        self.credentials = credentials
        self.cache = cache
        self.defaults = defaults
        self.alerts = alerts ?? QuotaAlerts()
        self.makeClient = makeClient
        isPreview = false
        if cache == nil { storageNotice = "本地缓存暂不可用。" }
        if credentials == nil { storageNotice = "本地 Key 存储暂不可用。" }

        let optedOut = Set(defaults.stringArray(forKey: Self.environmentOptOut) ?? [])
        for provider in QuotaProvider.allCases {
            let environmentKey = optedOut.contains(provider.rawValue) ? nil : provider.environmentKey(in: environment)
            var savedKey: String?
            do {
                savedKey = try credentials?.read(provider)
                if savedKey == nil, let imported = environmentKey, let credentials {
                    try cache?.remove(for: provider)
                    try credentials.save(imported, for: provider)
                }
            } catch {
                storageNotice = "本地 Key 读取或导入失败。"
            }
            guard let key = savedKey ?? environmentKey, !key.isEmpty else { continue }
            keys[provider] = key
            configured.insert(provider)
            guard savedKey != nil else { continue }
            do {
                snapshots[provider] = try cache?.snapshot(for: provider)
            } catch {
                storageNotice = "一条本地缓存无法读取，刷新后会更新。"
            }
        }
    }

    #if DEBUG
    init(previewSnapshots: [QuotaProvider: QuotaSnapshot]) {
        credentials = try? LocalCredentials(configuration: ModelConfiguration(
            "QuotaBarPreviewKeys",
            isStoredInMemoryOnly: true,
            groupContainer: .none,
            cloudKitDatabase: .none
        ))
        cache = nil
        defaults = .standard
        alerts = QuotaAlerts()
        makeClient = { $0.client(apiKey: $1) }
        isPreview = true
        snapshots = previewSnapshots
        configured = Set(previewSnapshots.keys)
    }
    #endif

    func key(for provider: QuotaProvider) -> String {
        keys[provider] ?? ""
    }

    func updateKey(_ value: String, for provider: QuotaProvider) throws -> Bool {
        let updated = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if updated == key(for: provider) {
            if !updated.isEmpty, let credentials, try credentials.read(provider) != updated {
                try credentials.save(updated, for: provider)
            }
            return false
        }
        guard let credentials else { throw CocoaError(.fileWriteUnknown) }

        if updated.isEmpty {
            try credentials.remove(provider)
            keys.removeValue(forKey: provider)
            configured.remove(provider)
        } else {
            try credentials.save(updated, for: provider)
            keys[provider] = updated
            configured.insert(provider)
        }
        if !isPreview {
            setEnvironmentOptOut(updated.isEmpty, for: provider)
        }
        reset(provider)
        return true
    }

    private func setEnvironmentOptOut(_ value: Bool, for provider: QuotaProvider) {
        var optedOut = Set(defaults.stringArray(forKey: Self.environmentOptOut) ?? [])
        if value {
            optedOut.insert(provider.rawValue)
        } else {
            optedOut.remove(provider.rawValue)
        }
        defaults.set(optedOut.sorted(), forKey: Self.environmentOptOut)
    }

    private func reset(_ provider: QuotaProvider) {
        if refreshTask != nil { configurationChangedDuringRefresh = true }
        alerts.reset(provider)
        snapshots.removeValue(forKey: provider)
        failures.removeValue(forKey: provider)
        do {
            try cache?.remove(for: provider)
        } catch {
            storageNotice = "旧的额度缓存无法移除。"
        }
    }

    func refreshIfStale() async {
        let now = Date()
        if configured.contains(where: {
            guard let snapshot = snapshots[$0] else { return true }
            return now.timeIntervalSince(snapshot.fetchedAt) >= 300
        }) {
            await refresh()
        }
    }

    func refresh() async {
        if let refreshTask {
            await refreshTask.value
            return
        }
        guard !isPreview, !keys.isEmpty else { return }
        let task = Task { await refreshConfiguredProviders() }
        refreshTask = task
        await task.value
    }

    func runAutomaticRefresh() async {
        await refresh()
        while !Task.isCancelled {
            do {
                try await Task.sleep(for: .seconds(300))
            } catch {
                return
            }
            await refresh()
        }
    }

    private struct Update: Sendable {
        let provider: QuotaProvider
        let result: Result<Usage, UsageError>?
    }

    private func refreshConfiguredProviders() async {
        defer {
            refreshing.removeAll()
            refreshTask = nil
        }

        repeat {
            let requestedKeys = keys
            guard !requestedKeys.isEmpty else { return }
            configurationChangedDuringRefresh = false
            refreshing = Set(requestedKeys.keys)
            let updates = await fetchUsage(for: requestedKeys)
            if !configurationChangedDuringRefresh {
                apply(updates, fetchedAt: .now)
            }
        } while configurationChangedDuringRefresh
    }

    private func fetchUsage(for requestedKeys: [QuotaProvider: String]) async -> [Update] {
        await withTaskGroup(of: Update.self, returning: [Update].self) { group in
            for (provider, key) in requestedKeys {
                let client = makeClient(provider, key)
                group.addTask {
                    let result: Result<Usage, UsageError>?
                    do {
                        let usage = try await client.fetchUsage()
                        try Task.checkCancellation()
                        result = .success(usage)
                    } catch is CancellationError {
                        result = nil
                    } catch let error as UsageError {
                        result = .failure(error)
                    } catch {
                        result = .failure(.requestFailed)
                    }
                    return Update(provider: provider, result: result)
                }
            }
            var updates: [Update] = []
            for await update in group {
                updates.append(update)
            }
            return updates
        }
    }

    private func apply(_ updates: [Update], fetchedAt: Date) {
        var freshSnapshots: [QuotaProvider: QuotaSnapshot] = [:]
        for update in updates {
            let provider = update.provider
            switch update.result {
            case .success(let usage):
                let snapshot = QuotaSnapshot(usage: usage, fetchedAt: fetchedAt)
                snapshots[provider] = snapshot
                freshSnapshots[provider] = snapshot
                failures.removeValue(forKey: provider)
                do {
                    try cache?.save(snapshot, for: provider)
                } catch {
                    storageNotice = "额度已更新，但本地缓存写入失败。"
                }
            case .failure(let error):
                failures[provider] = error
            case .none:
                break
            }
        }
        alerts.observe(freshSnapshots)
    }
}
