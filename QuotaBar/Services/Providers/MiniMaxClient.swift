import Foundation

struct MiniMaxClient: ProviderBase {
    let apiKey: String

    func fetchUsage() async throws -> Usage {
        let data = try await UsageHTTP.get(
            URL(string: "https://www.minimaxi.com/v1/token_plan/remains")!,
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
        let fiveHour = window(percent: general.currentIntervalRemainingPercent, end: general.endTime)
        let weekly = window(percent: general.currentWeeklyRemainingPercent, end: general.weeklyEndTime)
        guard fiveHour != nil || weekly != nil else { throw UsageError.unsupportedResponse }
        return Usage(fiveHour: fiveHour, weekly: weekly)
    }

    private static func window(percent: Double?, end: Double?) -> QuotaWindow? {
        guard let percent, (0...100).contains(percent) else { return nil }
        let resetAt = end.flatMap { $0 > 0 && $0.isFinite ? Date(timeIntervalSince1970: $0 / 1000) : nil }
        return QuotaWindow(remainingRatio: percent / 100, resetAt: resetAt)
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
        let currentIntervalRemainingPercent: Double?
        let currentWeeklyRemainingPercent: Double?

        enum CodingKeys: String, CodingKey {
            case modelName = "model_name"
            case endTime = "end_time"
            case weeklyEndTime = "weekly_end_time"
            case currentIntervalRemainingPercent = "current_interval_remaining_percent"
            case currentWeeklyRemainingPercent = "current_weekly_remaining_percent"
        }
    }
}
