import Foundation
import SwiftData
import Testing
@testable import QuotaBar

struct QuotaBarTests {
    @Test func deepSeekKeepsAmountsAndCurrencies() throws {
        let input = Data("""
        {"is_available":false,"balance_infos":[
          {"currency":"CNY","total_balance":"110.25","granted_balance":"10.25","topped_up_balance":"100.00"},
          {"currency":"USD","total_balance":"2.10","granted_balance":"0","topped_up_balance":"2.10"}
        ]}
        """.utf8)
        let usage = try DeepSeekClient.parse(input)
        #expect(usage.balanceAvailable == false)
        #expect(usage.balances.map(\.currency) == ["CNY", "USD"])
        #expect(usage.balances.first?.total == Decimal(string: "110.25"))
        #expect(usage.balances.first?.toppedUp == 100)
        #expect(usage.weekly == nil)
    }

    @Test func miniMaxUsesGeneralPercentagesEvenWhenCountsAreZero() throws {
        let input = Data("""
        {"base_resp":{"status_code":0},"model_remains":[
          {"model_name":"video","current_interval_remaining_percent":100},
          {"model_name":"general","current_interval_total_count":0,
           "current_interval_remaining_percent":0,"current_weekly_remaining_percent":91,
           "end_time":1796299200000,"weekly_end_time":1796572800000}
        ]}
        """.utf8)
        let usage = try MiniMaxClient.parse(input)
        #expect(usage.fiveHour?.remainingRatio == 0)
        #expect(usage.weekly?.remainingRatio == 0.91)
        #expect(usage.fiveHour?.resetAt == Date(timeIntervalSince1970: 1_796_299_200))
    }

    @Test func miniMaxRejectsServiceErrorsAndUnrelatedModalities() {
        let serviceError = Data("""
        {"base_resp":{"status_code":13},"model_remains":[{"model_name":"general","current_interval_remaining_percent":90}]}
        """.utf8)
        let video = Data("""
        {"base_resp":{"status_code":0},"model_remains":[{"model_name":"video","current_interval_remaining_percent":90}]}
        """.utf8)
        #expect(throws: UsageError.unsupportedResponse) { try MiniMaxClient.parse(serviceError) }
        #expect(throws: UsageError.unsupportedResponse) { try MiniMaxClient.parse(video) }
    }

    @Test func miniMaxConvertsUsedPercentagesToRemainingQuota() throws {
        let input = Data("""
        {"base_resp":{"status_code":0},"model_remains":[
          {"model_name":"general","current_interval_status":1,
           "current_interval_used_percent":"8%","current_interval_total_percent":"100%",
           "current_weekly_status":1,"current_weekly_used_percent":"19%",
           "current_weekly_total_percent":"100%","weekly_end_time":1796572800000}
        ]}
        """.utf8)
        let usage = try MiniMaxClient.parse(input)
        #expect(usage.fiveHour?.remainingRatio == 0.92)
        #expect(usage.weekly?.remainingRatio == 0.81)
        #expect(usage.weekly?.resetAt == Date(timeIntervalSince1970: 1_796_572_800))
    }

    @Test func miniMaxHidesUnlimitedWindowAndKeepsExhaustedWeeklyReset() throws {
        let input = Data("""
        {"base_resp":{"status_code":0},"model_remains":[
          {"model_name":"general","current_interval_status":3,
           "current_interval_used_percent":"0%","current_interval_total_percent":"100%",
           "current_interval_remaining_percent":100,"current_weekly_status":2,
           "weekly_end_time":1796572800000}
        ]}
        """.utf8)
        let usage = try MiniMaxClient.parse(input)
        #expect(usage.fiveHour == nil)
        #expect(usage.weekly?.remainingRatio == 0)
        #expect(usage.weekly?.resetAt == Date(timeIntervalSince1970: 1_796_572_800))
    }

    @Test func kimiReadsExplicitFiveHourAndWeeklyWindows() throws {
        let input = Data("""
        {"usage":{"limit":"1000","remaining":"999"},
         "usages":{"limit_5h":{"used_ratio":0.25,"reset_time":"2026-12-03T20:00:00+08:00"},
                   "limit_7d":{"used_ratio":0.5,"reset_time":"2026-12-07T00:00:00+08:00"}}}
        """.utf8)
        let usage = try KimiClient.parse(input)
        #expect(usage.fiveHour?.remainingRatio == 0.75)
        #expect(usage.weekly?.remainingRatio == 0.5)
        #expect(usage.fiveHour?.resetAt == Date(timeIntervalSince1970: 1_796_299_200))
    }

    @Test func kimiDoesNotTurnUnlabeledUsageIntoWeeklyWhenWindowsAreNamed() throws {
        let input = Data("""
        {"usage":{"limit":"1000","remaining":"999"},"usages":{"limit_5h":{"used_ratio":1.0}}}
        """.utf8)
        let usage = try KimiClient.parse(input)
        #expect(usage.fiveHour?.remainingRatio == 0)
        #expect(usage.weekly == nil)
    }

    @Test func kimiRecognizesLegacyFiveHourWindowInMinutes() throws {
        let input = Data("""
        {"usage":{"limit":"100","remaining":"75"},
         "limits":[{"window":{"duration":300,"timeUnit":"TIME_UNIT_MINUTE"},
                    "detail":{"limit":"20","remaining":"5"}}]}
        """.utf8)
        let usage = try KimiClient.parse(input)
        #expect(usage.fiveHour?.remainingRatio == 0.25)
        #expect(usage.weekly?.remainingRatio == 0.75)
    }

    @Test @MainActor func swiftDataCacheKeepsEachProviderSeparate() throws {
        let cache = try QuotaCache(inMemory: true)
        let snapshot = QuotaSnapshot(usage: Usage(fiveHour: QuotaWindow(remainingRatio: 0.75, resetAt: nil)), fetchedAt: .now)
        try cache.save(snapshot, for: .miniMax)
        #expect(try cache.snapshot(for: .miniMax) == snapshot)
        #expect(try cache.snapshot(for: .kimiCode) == nil)
        try cache.remove(for: .miniMax)
        #expect(try cache.snapshot(for: .miniMax) == nil)
    }

    @Test @MainActor func launchImportsConfiguredProvidersAndRemovalSurvivesRelaunch() throws {
        let suite = "QuotaBarTests.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let directory = FileManager.default.temporaryDirectory.appending(path: suite)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let configuration = ModelConfiguration(url: directory.appending(path: "keys.store"), cloudKitDatabase: .none)
        let cache = try QuotaCache(inMemory: true)
        let environment = ["DEEPSEEK_API_KEY": " local-test-key ", "KIMI_API_KEY": "   "]

        func launch(environment: [String: String]) throws -> QuotaStore {
            let keys = try LocalCredentials(configuration: configuration)
            return QuotaStore(credentials: keys, cache: cache, defaults: defaults, environment: environment)
        }

        do {
            let store = try launch(environment: environment)
            #expect(store.configured == [.deepSeek])
            #expect(store.key(for: .deepSeek) == "local-test-key")
            #expect(try !store.updateKey(" local-test-key ", for: .deepSeek))
            #expect(try store.updateKey(" kimi-test-key ", for: .kimiCode))
        }

        do {
            let relaunched = try launch(environment: [:])
            #expect(relaunched.key(for: .deepSeek) == "local-test-key")
            #expect(relaunched.key(for: .kimiCode) == "kimi-test-key")
            #expect(try relaunched.updateKey("  ", for: .deepSeek))
        }

        let relaunched = try launch(environment: environment)
        #expect(relaunched.configured == [.kimiCode])
        #expect(relaunched.key(for: .deepSeek).isEmpty)
        #expect(try relaunched.updateKey(" replacement-key ", for: .deepSeek))
        #expect(try launch(environment: environment).key(for: .deepSeek) == "replacement-key")
    }

    #if DEBUG
    @Test @MainActor func previewCanSaveKeysWithoutUsingLiveStorageOrRequests() async throws {
        let preview = QuotaStore(previewSnapshots: [:])

        #expect(try preview.updateKey(" preview-key ", for: .deepSeek))
        #expect(preview.key(for: .deepSeek) == "preview-key")
        #expect(QuotaStore(previewSnapshots: [:]).key(for: .deepSeek).isEmpty)

        await preview.refresh()
        #expect(preview.snapshots.isEmpty)
        #expect(preview.failures.isEmpty)
        #expect(try preview.updateKey("", for: .deepSeek))
        #expect(preview.key(for: .deepSeek).isEmpty)
    }
    #endif

    @Test @MainActor func staleQuotaRefreshesEveryProviderWithOneUpdateTime() async throws {
        let keys = TestCredentials()
        let cache = try QuotaCache(inMemory: true)
        let usage = Usage(fiveHour: QuotaWindow(remainingRatio: 0.75, resetAt: nil))
        let now = Date.now
        let stale = QuotaSnapshot(usage: usage, fetchedAt: now.addingTimeInterval(-600))
        for provider in QuotaProvider.allCases {
            keys.values[provider] = "test-key"
            let snapshot = provider == .miniMax ? stale : QuotaSnapshot(usage: usage, fetchedAt: now)
            try cache.save(snapshot, for: provider)
        }

        var requested: Set<QuotaProvider> = []
        let store = QuotaStore(credentials: keys, cache: cache, environment: [:]) { provider, _ in
            requested.insert(provider)
            let result: Result<Usage, UsageError> = provider == .miniMax
                ? .failure(.requestFailed)
                : .success(usage)
            return TestUsageClient(result: result)
        }

        await store.refreshIfStale()

        let updatedAt = try #require(store.lastUpdatedAt)
        #expect(requested == Set(QuotaProvider.allCases))
        #expect(store.snapshots[.deepSeek]?.fetchedAt == updatedAt)
        #expect(store.snapshots[.kimiCode]?.fetchedAt == updatedAt)
        #expect(store.snapshots[.miniMax] == stale)
        #expect(store.failures[.miniMax] == .requestFailed)

        let relaunched = QuotaStore(credentials: keys, cache: cache, environment: [:]) { _, _ in
            TestUsageClient(result: .failure(.requestFailed))
        }
        await relaunched.refresh()
        #expect(relaunched.lastUpdatedAt == updatedAt)
    }
}

private struct TestUsageClient: ProviderBase {
    let result: Result<Usage, UsageError>

    func fetchUsage() async throws -> Usage { try result.get() }
}

@MainActor
private final class TestCredentials: CredentialStore {
    var values: [QuotaProvider: String] = [:]

    func read(_ provider: QuotaProvider) throws -> String? { values[provider] }
    func save(_ key: String, for provider: QuotaProvider) throws { values[provider] = key }
    func remove(_ provider: QuotaProvider) throws { values.removeValue(forKey: provider) }
}
