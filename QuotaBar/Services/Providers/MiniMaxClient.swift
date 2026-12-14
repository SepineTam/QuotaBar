import Foundation

struct MiniMaxClient: ProviderBase {
    let apiKey: String

    func fetchUsage() async throws -> Usage {
        let data = try await UsageHTTP.get(
            URL(string: "https://api.minimax.cn/backend/account/token_plan/remains_percent")!,
            apiKey: apiKey
        )
        return try Self.parse(data)
    }

    static func parse(_ data: Data) throws -> Usage {
        guard let response = try? JSONDecoder().decode(Response.self, from: data),
              response.baseResp.statusCode == 0,
              let general = response.modelRemains.first(where: { $0.modelName == "general" }) else {
            throw UsageError.unsupportedResponse
        }
        let fiveHour = window(
            status: general.intervalStatus, used: general.intervalUsedPercent,
            total: general.intervalTotalPercent, legacyRemaining: general.intervalRemainingPercent,
            end: general.endTime
        )
        let weekly = window(
            status: general.weeklyStatus, used: general.weeklyUsedPercent,
            total: general.weeklyTotalPercent, legacyRemaining: general.weeklyRemainingPercent,
            end: general.weeklyEndTime
        )
        guard fiveHour != nil || weekly != nil else { throw UsageError.unsupportedResponse }
        return Usage(fiveHour: fiveHour, weekly: weekly)
    }

    private static func window(
        status: Int?, used: String?, total: String?, legacyRemaining: Double?, end: Double?
    ) -> QuotaWindow? {
        let remaining: Double
        switch status {
        case 2:
            remaining = 0
        case 1, nil:
            if let used, let total {
                guard let usedPercent = percentage(used), let totalPercent = percentage(total),
                      totalPercent > 0, usedPercent <= totalPercent else { return nil }
                remaining = (totalPercent - usedPercent) / totalPercent
            } else {
                guard used == nil, total == nil,
                      let legacyRemaining, (0...100).contains(legacyRemaining) else { return nil }
                remaining = legacyRemaining / 100
            }
        default:
            // Status 3 means this window has no limit.
            return nil
        }
        let resetAt = end.flatMap { $0 > 0 && $0.isFinite ? Date(timeIntervalSince1970: $0 / 1000) : nil }
        return QuotaWindow(remainingRatio: remaining, resetAt: resetAt)
    }

    private static func percentage(_ value: String) -> Double? {
        guard value.hasSuffix("%"), let number = Double(value.dropLast()),
              (0...100).contains(number) else { return nil }
        return number
    }

    private struct Response: Decodable {
        let baseResp: Status
        let modelRemains: [Remaining]

        enum CodingKeys: String, CodingKey {
            case baseResp = "base_resp"
            case modelRemains = "model_remains"
        }
    }

    private struct Status: Decodable {
        let statusCode: Int

        enum CodingKeys: String, CodingKey {
            case statusCode = "status_code"
        }
    }

    private struct Remaining: Decodable {
        let modelName: String
        let endTime: Double?
        let weeklyEndTime: Double?
        let intervalStatus: Int?
        let weeklyStatus: Int?
        let intervalUsedPercent: String?
        let intervalTotalPercent: String?
        let weeklyUsedPercent: String?
        let weeklyTotalPercent: String?
        let intervalRemainingPercent: Double?
        let weeklyRemainingPercent: Double?

        enum CodingKeys: String, CodingKey {
            case modelName = "model_name"
            case endTime = "end_time"
            case weeklyEndTime = "weekly_end_time"
            case intervalStatus = "current_interval_status"
            case weeklyStatus = "current_weekly_status"
            case intervalUsedPercent = "current_interval_used_percent"
            case intervalTotalPercent = "current_interval_total_percent"
            case weeklyUsedPercent = "current_weekly_used_percent"
            case weeklyTotalPercent = "current_weekly_total_percent"
            case intervalRemainingPercent = "current_interval_remaining_percent"
            case weeklyRemainingPercent = "current_weekly_remaining_percent"
        }
    }
}
