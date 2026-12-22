import Combine
import Foundation
import UserNotifications

@MainActor
final class QuotaAlerts: NSObject, ObservableObject, UNUserNotificationCenterDelegate {
    @Published var settings: QuotaAlertSettings {
        didSet {
            persist(settings, forKey: Self.settingsKey)
            if oldValue.enabled && !settings.enabled {
                ledger = QuotaAlertLedger()
                saveLedger()
            }
        }
    }
    @Published private(set) var authorizationStatus: UNAuthorizationStatus = .notDetermined
    @Published private(set) var notificationError: String?

    private let defaults: UserDefaults?
    private let center: UNUserNotificationCenter?
    private var ledger: QuotaAlertLedger
    private var latest: [QuotaProvider: QuotaSnapshot] = [:]
    private var accountVersions: [QuotaProvider: UUID] = [:]
    private var deliveryTask: Task<Void, Never>?
    private var isRequestingPermission = false

    private static let settingsKey = "QuotaBar.alertSettings"
    private static let ledgerKey = "QuotaBar.alertLedger"

    init(defaults: UserDefaults? = nil, center: UNUserNotificationCenter? = nil) {
        self.defaults = defaults
        self.center = center
        settings = defaults?.data(forKey: Self.settingsKey)
            .flatMap { try? JSONDecoder().decode(QuotaAlertSettings.self, from: $0) } ?? QuotaAlertSettings()
        ledger = defaults?.data(forKey: Self.ledgerKey)
            .flatMap { try? JSONDecoder().decode(QuotaAlertLedger.self, from: $0) } ?? QuotaAlertLedger()
        super.init()
        center?.delegate = self
    }

    static func live() -> QuotaAlerts {
        QuotaAlerts(defaults: .standard, center: .current())
    }

    func refreshAuthorization() async {
        guard let center else { return }
        authorizationStatus = await center.notificationSettings().authorizationStatus
    }

    func requestPermission() async {
        guard let center, !isRequestingPermission else { return }
        isRequestingPermission = true
        defer { isRequestingPermission = false }
        await refreshAuthorization()
        guard authorizationStatus == .notDetermined else { return }
        do {
            _ = try await center.requestAuthorization(options: [.alert, .sound])
            notificationError = nil
        } catch {
            notificationError = "无法申请通知权限：\(error.localizedDescription)"
        }
        await refreshAuthorization()
    }

    func observe(_ snapshots: [QuotaProvider: QuotaSnapshot]) {
        latest = snapshots
        guard center != nil, settings.enabled, deliveryTask == nil else { return }
        deliveryTask = Task {
            await deliverAlerts()
            deliveryTask = nil
        }
    }

    func reset(_ provider: QuotaProvider) {
        accountVersions[provider] = UUID()
        latest.removeValue(forKey: provider)
        ledger.reset(provider)
        saveLedger()
    }

    private func pending(for provider: QuotaProvider) -> [QuotaAlert] {
        guard let snapshot = latest[provider] else { return [] }
        return ledger.pending(for: provider, snapshot: snapshot, settings: settings)
    }

    private func deliverAlerts() async {
        guard let center, settings.enabled else { return }
        let pendingProviders = QuotaProvider.allCases.filter { !pending(for: $0).isEmpty }
        guard !pendingProviders.isEmpty else { return }

        await refreshAuthorization()
        if authorizationStatus == .notDetermined { await requestPermission() }
        guard authorizationStatus == .authorized || authorizationStatus == .provisional else { return }

        for provider in QuotaProvider.allCases {
            guard settings.enabled else { continue }
            let alerts = pending(for: provider)
            guard !alerts.isEmpty else { continue }
            let accountVersion = accountVersions[provider]
            let content = UNMutableNotificationContent()
            content.title = "额度提醒"
            content.body = alerts.map(\.message).joined(separator: "\n")
            content.sound = .default
            let request = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
            do {
                try await center.add(request)
                if settings.enabled, accountVersions[provider] == accountVersion {
                    ledger.markDelivered(alerts)
                    saveLedger()
                }
                notificationError = nil
            } catch {
                notificationError = "额度提醒发送失败：\(error.localizedDescription)"
            }
        }
    }

    private func saveLedger() {
        persist(ledger, forKey: Self.ledgerKey)
    }

    private func persist<T: Encodable>(_ value: T, forKey key: String) {
        if let data = try? JSONEncoder().encode(value) {
            defaults?.set(data, forKey: key)
        }
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .list, .sound]
    }
}
