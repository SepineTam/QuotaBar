import SwiftUI
import UserNotifications

struct QuotaAlertSettingsView: View {
    @ObservedObject var alerts: QuotaAlerts

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Toggle("额度提醒", isOn: $alerts.settings.enabled)
                .toggleStyle(.switch)
                .controlSize(.small)

            if alerts.settings.enabled {
                Stepper(value: $alerts.settings.deepSeekBalance, in: 0...10_000) {
                    LabeledContent("DeepSeek 余额", value: "¥\(alerts.settings.deepSeekBalance)")
                }
                Text("Kimi Code / MiniMax")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Stepper(value: $alerts.settings.fiveHourPercent, in: 0...100) {
                    LabeledContent("五小时额度", value: "\(alerts.settings.fiveHourPercent)%")
                }
                Stepper(value: $alerts.settings.weeklyPercent, in: 0...100) {
                    LabeledContent("周额度", value: "\(alerts.settings.weeklyPercent)%")
                }

                if alerts.authorizationStatus == .notDetermined {
                    Button("允许系统通知") {
                        Task { await alerts.requestPermission() }
                    }
                    .buttonStyle(.borderless)
                } else if alerts.authorizationStatus == .denied {
                    Text("请在系统设置 → 通知中允许 QuotaBar 通知。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                if let error = alerts.notificationError {
                    Text(error)
                        .font(.caption)
                        .foregroundStyle(.red)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .task { await alerts.refreshAuthorization() }
        .onChange(of: alerts.settings.enabled) { _, enabled in
            if enabled { Task { await alerts.requestPermission() } }
        }
    }
}
