import Foundation

struct QuotaAlertSettings: Codable, Equatable {
    var enabled = true
    var deepSeekBalance = 10
    var fiveHourPercent = 10
    var weeklyPercent = 10
}

struct QuotaAlert {
    enum Kind {
        case low
        case recovered
    }

    let identifier: String
    let kind: Kind
    let message: String
    let resetAt: Date?
}

struct QuotaAlertLedger: Codable {
    private struct Record: Codable {
        let resetAt: Date?
    }

    private var notified: [String: Record] = [:]

    func pending(
        for provider: QuotaProvider,
        snapshot: QuotaSnapshot,
        settings: QuotaAlertSettings
    ) -> [QuotaAlert] {
        guard settings.enabled else { return [] }
        let usage = snapshot.usage
        let prefix = provider.rawValue + "."
        var alerts: [QuotaAlert] = []

        func evaluate(_ identifier: String, isLow: Bool, lowMessage: String, recoveryDetail: String, resetAt: Date?) {
            if !isLow {
                if notified[identifier] != nil {
                    alerts.append(QuotaAlert(identifier: identifier, kind: .recovered,
                                             message: "\(provider.name) 的额度已恢复（\(recoveryDetail)）", resetAt: nil))
                }
                return
            }
            if let previous = notified[identifier] {
                guard let previousReset = previous.resetAt, let resetAt,
                      snapshot.fetchedAt >= previousReset, resetAt > previousReset else { return }
            }
            alerts.append(QuotaAlert(identifier: identifier, kind: .low,
                                     message: lowMessage, resetAt: resetAt))
        }

        switch provider {
        case .deepSeek:
            if let balance = usage.balances.first(where: { $0.currency.uppercased() == "CNY" }) {
                let amount = balance.total.formatted(.currency(code: "CNY"))
                let threshold = Decimal(settings.deepSeekBalance).formatted(.currency(code: "CNY"))
                evaluate(prefix + "balance.CNY", isLow: balance.total <= Decimal(settings.deepSeekBalance),
                         lowMessage: "\(provider.name) 账户余额不足 \(threshold)，当前剩余 \(amount)",
                         recoveryDetail: "余额 \(amount)",
                         resetAt: nil)
            }
        case .kimiCode, .miniMax:
            if let fiveHour = usage.fiveHour {
                let remaining = fiveHour.remainingRatio.formatted(.percent.precision(.fractionLength(0...1)))
                evaluate(prefix + "fiveHour", isLow: fiveHour.remainingRatio <= Double(settings.fiveHourPercent) / 100,
                         lowMessage: "\(provider.name) 五小时额度仅剩 \(remaining)",
                         recoveryDetail: "五小时额度剩余 \(remaining)",
                         resetAt: fiveHour.resetAt)
            }
            if let weekly = usage.weekly {
                let remaining = weekly.remainingRatio.formatted(.percent.precision(.fractionLength(0...1)))
                evaluate(prefix + "weekly", isLow: weekly.remainingRatio <= Double(settings.weeklyPercent) / 100,
                         lowMessage: "\(provider.name) 周额度仅剩 \(remaining)",
                         recoveryDetail: "周额度剩余 \(remaining)",
                         resetAt: weekly.resetAt)
            }
        }
        return alerts
    }

    mutating func markDelivered(_ alerts: [QuotaAlert]) {
        for alert in alerts {
            switch alert.kind {
            case .low:
                notified[alert.identifier] = Record(resetAt: alert.resetAt)
            case .recovered:
                notified.removeValue(forKey: alert.identifier)
            }
        }
    }

    mutating func reset(_ provider: QuotaProvider) {
        let prefix = provider.rawValue + "."
        notified = notified.filter { !$0.key.hasPrefix(prefix) }
    }
}
