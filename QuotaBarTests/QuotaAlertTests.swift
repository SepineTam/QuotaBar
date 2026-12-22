import Foundation
import Testing
@testable import QuotaBar

@MainActor
struct QuotaAlertTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private let settings = QuotaAlertSettings()

    @Test func deepSeekUsesRMBAndInclusiveThreshold() {
        var ledger = QuotaAlertLedger()
        let balances = [
            AccountBalance(currency: "USD", total: 1, toppedUp: 1, granted: 0),
            AccountBalance(currency: "CNY", total: 10, toppedUp: 10, granted: 0)
        ]
        let snapshot = QuotaSnapshot(usage: Usage(balances: balances), fetchedAt: now)
        let alerts = ledger.pending(for: .deepSeek, snapshot: snapshot, settings: settings)
        #expect(alerts.map(\.identifier) == ["deepSeek.balance.CNY"])
        #expect(alerts.first?.message.hasPrefix("DeepSeek 账户余额不足") == true)
        ledger.markDelivered(alerts)
        #expect(ledger.pending(for: .deepSeek, snapshot: snapshot, settings: settings).isEmpty)
        let usdOnly = QuotaSnapshot(usage: Usage(balances: [balances[0]]), fetchedAt: now)
        #expect(ledger.pending(for: .deepSeek, snapshot: usdOnly, settings: settings).isEmpty)
    }

    @Test func eachQuotaWindowUsesItsOwnThresholdAndMissingWindowIsIgnored() {
        let ledger = QuotaAlertLedger()
        var settings = settings
        settings.fiveHourPercent = 5
        settings.weeklyPercent = 20
        let usage = Usage(fiveHour: QuotaWindow(remainingRatio: 0.08, resetAt: nil),
                          weekly: QuotaWindow(remainingRatio: 0.20, resetAt: nil))
        let snapshot = QuotaSnapshot(usage: usage, fetchedAt: now)
        #expect(ledger.pending(for: .kimiCode, snapshot: snapshot, settings: settings).map(\.identifier) == ["kimiCode.weekly"])
        let weeklyOnly = QuotaSnapshot(usage: Usage(weekly: usage.weekly), fetchedAt: now)
        #expect(ledger.pending(for: .miniMax, snapshot: weeklyOnly, settings: settings).map(\.identifier) == ["miniMax.weekly"])
    }

    @Test func notificationHistorySurvivesRelaunchAndRearmsAfterRecovery() throws {
        var ledger = QuotaAlertLedger()
        let low = QuotaSnapshot(usage: Usage(weekly: QuotaWindow(remainingRatio: 0.10, resetAt: nil)), fetchedAt: now)
        let alerts = ledger.pending(for: .kimiCode, snapshot: low, settings: settings)
        ledger.markDelivered(alerts)
        var restored = try JSONDecoder().decode(QuotaAlertLedger.self, from: JSONEncoder().encode(ledger))
        #expect(restored.pending(for: .kimiCode, snapshot: low, settings: settings).isEmpty)
        let recovered = QuotaSnapshot(usage: Usage(weekly: QuotaWindow(remainingRatio: 0.50, resetAt: nil)), fetchedAt: now)
        let recovery = restored.pending(for: .kimiCode, snapshot: recovered, settings: settings)
        #expect(recovery.first?.kind == .recovered)
        #expect(recovery.first?.message.hasPrefix("Kimi Code 的额度已恢复") == true)
        #expect(restored.pending(for: .kimiCode, snapshot: recovered, settings: settings).count == 1)
        restored.markDelivered(recovery)
        #expect(restored.pending(for: .kimiCode, snapshot: recovered, settings: settings).isEmpty)
        #expect(restored.pending(for: .kimiCode, snapshot: low, settings: settings).count == 1)
    }

    @Test func aNewQuotaCycleCanNotifyEvenWithoutAnObservedRecovery() {
        var ledger = QuotaAlertLedger()
        let reset = now.addingTimeInterval(300)
        let low = QuotaSnapshot(usage: Usage(fiveHour: QuotaWindow(remainingRatio: 0.05, resetAt: reset)), fetchedAt: now)
        let alerts = ledger.pending(for: .miniMax, snapshot: low, settings: settings)
        ledger.markDelivered(alerts)
        let shifted = QuotaSnapshot(usage: Usage(fiveHour: QuotaWindow(remainingRatio: 0.04, resetAt: reset.addingTimeInterval(1))), fetchedAt: now)
        #expect(ledger.pending(for: .miniMax, snapshot: shifted, settings: settings).isEmpty)
        let nextCycle = QuotaSnapshot(usage: Usage(fiveHour: QuotaWindow(remainingRatio: 0.02, resetAt: reset.addingTimeInterval(18_000))), fetchedAt: reset.addingTimeInterval(60))
        #expect(ledger.pending(for: .miniMax, snapshot: nextCycle, settings: settings).first?.kind == .low)
    }

    @Test func disableAndAccountChangeDoNotShareNotificationHistory() {
        var ledger = QuotaAlertLedger()
        let low = QuotaSnapshot(usage: Usage(weekly: QuotaWindow(remainingRatio: 0, resetAt: nil)), fetchedAt: now)
        let alerts = ledger.pending(for: .miniMax, snapshot: low, settings: settings)
        ledger.markDelivered(alerts)
        var disabled = settings
        disabled.enabled = false
        #expect(ledger.pending(for: .kimiCode, snapshot: low, settings: disabled).isEmpty)
        #expect(ledger.pending(for: .kimiCode, snapshot: low, settings: settings).count == 1)
        ledger.reset(.miniMax)
        #expect(ledger.pending(for: .miniMax, snapshot: low, settings: settings).count == 1)
    }

    @Test func deepSeekRecoveryRequiresAnEarlierBalanceAlert() {
        var ledger = QuotaAlertLedger()
        func snapshot(_ balance: Decimal) -> QuotaSnapshot {
            QuotaSnapshot(usage: Usage(balances: [AccountBalance(currency: "CNY", total: balance, toppedUp: balance, granted: 0)]), fetchedAt: now)
        }
        #expect(ledger.pending(for: .deepSeek, snapshot: snapshot(100), settings: settings).isEmpty)
        let low = ledger.pending(for: .deepSeek, snapshot: snapshot(4), settings: settings)
        ledger.markDelivered(low)
        let recovered = ledger.pending(for: .deepSeek, snapshot: snapshot(100), settings: settings)
        #expect(recovered.first?.kind == .recovered)
        #expect(recovered.first?.message.hasPrefix("DeepSeek 的额度已恢复") == true)
        ledger.markDelivered(recovered)
        #expect(ledger.pending(for: .deepSeek, snapshot: snapshot(100), settings: settings).isEmpty)
    }

    @Test func windowsRecoverIndependentlyAndMissingWindowDoesNotCountAsRecovery() {
        var ledger = QuotaAlertLedger()
        let low = QuotaWindow(remainingRatio: 0.1, resetAt: nil)
        let full = QuotaWindow(remainingRatio: 1, resetAt: nil)
        let bothLow = QuotaSnapshot(usage: Usage(fiveHour: low, weekly: low), fetchedAt: now)
        let alerts = ledger.pending(for: .miniMax, snapshot: bothLow, settings: settings)
        #expect(alerts.count == 2)
        #expect(alerts[0].message.hasPrefix("MiniMax 五小时额度仅剩"))
        #expect(alerts[1].message.hasPrefix("MiniMax 周额度仅剩"))
        ledger.markDelivered(alerts)
        let missing = QuotaSnapshot(usage: Usage(weekly: low), fetchedAt: now)
        #expect(ledger.pending(for: .miniMax, snapshot: missing, settings: settings).isEmpty)
        let oneRecovered = QuotaSnapshot(usage: Usage(fiveHour: full, weekly: low), fetchedAt: now)
        let recovery = ledger.pending(for: .miniMax, snapshot: oneRecovered, settings: settings)
        #expect(recovery.map(\.identifier) == ["miniMax.fiveHour"])
        #expect(recovery.first?.kind == .recovered)
        ledger.markDelivered(recovery)
        #expect(ledger.pending(for: .miniMax, snapshot: oneRecovered, settings: settings).isEmpty)
        let bothRecovered = QuotaSnapshot(usage: Usage(fiveHour: full, weekly: full), fetchedAt: now)
        #expect(ledger.pending(for: .miniMax, snapshot: bothRecovered, settings: settings).map(\.identifier) == ["miniMax.weekly"])
    }
}
