import Foundation

struct KimiClient: ProviderBase {
    let apiKey: String

    func fetchUsage() async throws -> Usage {
        let data = try await UsageHTTP.get(URL(string: "https://api.kimi.com/coding/v1/usages")!, apiKey: apiKey)
        return try Self.parse(data)
    }

    static func parse(_ data: Data, fetchedAt: Date = .now) throws -> Usage {
        do {
            let response = try JSONDecoder().decode(KimiUsageResponse.self, from: data)
            return try KimiUsageMapper.makeUsage(from: response, fetchedAt: fetchedAt)
        } catch {
            throw UsageError.unsupportedResponse
        }
    }
}

// MARK: - Kimi API DTO

/// 只描述 Kimi 的原始响应。数字字段可能以字符串形式返回。
private struct KimiUsageResponse: Decodable {
    let usage: KimiQuotaDetail?
    let limits: [KimiLimit]?
    let usages: KimiRatioUsages?
    let data: [KimiQuotaDetail]?
}

private struct KimiQuotaDetail: Decodable {
    let name: String?
    let modelName: String?
    let limit: FlexibleNumber?
    let used: FlexibleNumber?
    let remaining: FlexibleNumber?
    let resetTime: FlexibleResetValue?
    let resetAt: FlexibleResetValue?
    let resetTimeSnake: FlexibleResetValue?
    let resetAtSnake: FlexibleResetValue?
    let resetIn: FlexibleNumber?

    enum CodingKeys: String, CodingKey {
        case name
        case modelName = "model_name"
        case limit
        case used
        case remaining
        case resetTime
        case resetAt = "reset_at"
        case resetTimeSnake = "reset_time"
        case resetAtSnake
        case resetIn = "reset_in"
    }
}

private struct KimiLimit: Decodable {
    let window: KimiTimeWindow?
    let detail: KimiQuotaDetail?
}

private struct KimiTimeWindow: Decodable {
    let duration: FlexibleNumber?
    let timeUnit: String?
    let timeUnitSnake: String?

    enum CodingKeys: String, CodingKey {
        case duration
        case timeUnit
        case timeUnitSnake = "time_unit"
    }
}

private struct KimiRatioUsages: Decodable {
    let limit5h: KimiRatioEntry?
    let limit7d: KimiRatioEntry?

    enum CodingKeys: String, CodingKey {
        case limit5h = "limit_5h"
        case limit7d = "limit_7d"
    }
}

private struct KimiRatioEntry: Decodable {
    let usedRatio: FlexibleNumber?
    let resetTime: FlexibleResetValue?
    let resetAt: FlexibleResetValue?
    let resetTimeSnake: FlexibleResetValue?
    let resetAtSnake: FlexibleResetValue?
    let resetIn: FlexibleNumber?

    enum CodingKeys: String, CodingKey {
        case usedRatio = "used_ratio"
        case resetTime
        case resetAt
        case resetTimeSnake = "reset_time"
        case resetAtSnake = "reset_at"
        case resetIn = "reset_in"
    }
}

private struct FlexibleNumber: Decodable {
    let value: Double?

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()

        if container.decodeNil() {
            value = nil
        } else if let number = try? container.decode(Double.self) {
            value = number
        } else if let string = try? container.decode(String.self) {
            value = Double(string.trimmingCharacters(in: .whitespacesAndNewlines))
        } else {
            value = nil
        }
    }
}

private struct FlexibleResetValue: Decodable {
    let stringValue: String?
    let numberValue: Double?

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()

        if container.decodeNil() {
            stringValue = nil
            numberValue = nil
        } else if let number = try? container.decode(Double.self) {
            stringValue = nil
            numberValue = number
        } else if let string = try? container.decode(String.self) {
            stringValue = string
            numberValue = nil
        } else {
            stringValue = nil
            numberValue = nil
        }
    }
}

// MARK: - DTO → Domain

private enum KimiUsageMappingError: Error, Equatable {
    case noRecognizedUsage
}

private enum KimiUsageMapper {
    static func makeUsage(
        from response: KimiUsageResponse,
        fetchedAt: Date = Date()
    ) throws -> Usage {
        var weekly = ratioWindow(from: response.usages?.limit7d, fetchedAt: fetchedAt)
        var fiveHour = ratioWindow(from: response.usages?.limit5h, fetchedAt: fetchedAt)

        for item in response.limits ?? [] {
            guard let detail = item.detail else {
                continue
            }

            if fiveHour == nil,
               isFiveHourWindow(item.window, name: detail.name) {
                fiveHour = window(from: detail, fetchedAt: fetchedAt)
            }

            if weekly == nil,
               isWeeklyWindow(item.window, name: detail.name) {
                weekly = window(from: detail, fetchedAt: fetchedAt)
            }
        }

        if weekly == nil, response.usages == nil, let dataItems = response.data {
            let summary = dataItems.first {
                $0.modelName == "all"
            } ?? dataItems.first {
                window(from: $0, fetchedAt: fetchedAt) != nil
            }

            weekly = summary.flatMap {
                window(from: $0, fetchedAt: fetchedAt)
            }
        }

        // In the legacy response the standalone usage field represented the
        // weekly window. A newer response can omit the weekly window entirely.
        if weekly == nil, response.usages == nil, let usage = response.usage {
            weekly = window(from: usage, fetchedAt: fetchedAt)
        }

        guard weekly != nil || fiveHour != nil else {
            throw KimiUsageMappingError.noRecognizedUsage
        }

        return Usage(fiveHour: fiveHour, weekly: weekly)
    }

    private static func window(
        from detail: KimiQuotaDetail,
        fetchedAt: Date
    ) -> QuotaWindow? {
        guard let limit = detail.limit?.value,
              limit.isFinite,
              limit > 0 else {
            return nil
        }

        let rawUsed = detail.used?.value
        let rawRemaining = detail.remaining?.value

        let remaining: Double
        if let rawRemaining, rawRemaining.isFinite {
            remaining = rawRemaining
        } else if let rawUsed, rawUsed.isFinite {
            remaining = limit - rawUsed
        } else {
            return nil
        }

        let used: Double
        if let rawUsed, rawUsed.isFinite {
            used = rawUsed
        } else {
            used = limit - remaining
        }

        let ratio = remaining / limit
        guard ratio.isFinite else {
            return nil
        }

        return QuotaWindow(
            remainingRatio: min(max(ratio, 0), 1),
            resetAt: resetDate(
                values: [
                    detail.resetTime,
                    detail.resetAt,
                    detail.resetTimeSnake,
                    detail.resetAtSnake,
                ],
                resetIn: detail.resetIn,
                fetchedAt: fetchedAt
            ),
            used: used,
            limit: limit
        )
    }

    private static func ratioWindow(
        from entry: KimiRatioEntry?,
        fetchedAt: Date
    ) -> QuotaWindow? {
        guard let entry,
              let rawRatio = entry.usedRatio?.value,
              rawRatio.isFinite else {
            return nil
        }

        let usedRatio = min(max(rawRatio, 0), 1)

        return QuotaWindow(
            remainingRatio: 1 - usedRatio,
            resetAt: resetDate(
                values: [
                    entry.resetTime,
                    entry.resetAt,
                    entry.resetTimeSnake,
                    entry.resetAtSnake,
                ],
                resetIn: entry.resetIn,
                fetchedAt: fetchedAt
            ),
            used: usedRatio * 100,
            limit: 100
        )
    }

    private static func isFiveHourWindow(
        _ window: KimiTimeWindow?,
        name: String?
    ) -> Bool {
        if let seconds = windowSeconds(window) {
            return abs(seconds - 5 * 60 * 60) < 1
        }

        let normalized = name?.lowercased() ?? ""
        return normalized.contains("5h")
            || normalized.contains("5 hour")
            || normalized.contains("5-hour")
            || normalized.contains("五小时")
    }

    private static func isWeeklyWindow(
        _ window: KimiTimeWindow?,
        name: String?
    ) -> Bool {
        if let seconds = windowSeconds(window) {
            return abs(seconds - 7 * 24 * 60 * 60) < 1
        }

        let normalized = name?.lowercased() ?? ""
        return normalized.contains("week")
            || normalized.contains("7d")
            || normalized.contains("周")
    }

    private static func windowSeconds(
        _ window: KimiTimeWindow?
    ) -> TimeInterval? {
        guard let duration = window?.duration?.value,
              duration.isFinite else {
            return nil
        }

        let unit = (
            window?.timeUnit
                ?? window?.timeUnitSnake
                ?? "SECOND"
        ).uppercased()

        if unit.contains("MINUTE") {
            return duration * 60
        }
        if unit.contains("HOUR") {
            return duration * 60 * 60
        }
        if unit.contains("DAY") {
            return duration * 24 * 60 * 60
        }
        if unit.contains("MONTH") {
            return duration * 30 * 24 * 60 * 60
        }
        return duration
    }

    private static func resetDate(
        values: [FlexibleResetValue?],
        resetIn: FlexibleNumber?,
        fetchedAt: Date
    ) -> Date? {
        for value in values {
            if let date = date(from: value) {
                return date
            }
        }

        if let seconds = resetIn?.value, seconds.isFinite {
            return fetchedAt.addingTimeInterval(seconds)
        }

        return nil
    }

    private static func date(
        from value: FlexibleResetValue?
    ) -> Date? {
        if let timestamp = value?.numberValue {
            return date(fromTimestamp: timestamp)
        }

        guard var string = value?.stringValue?.trimmingCharacters(
            in: .whitespacesAndNewlines
        ), !string.isEmpty else {
            return nil
        }

        if let timestamp = Double(string) {
            return date(fromTimestamp: timestamp)
        }

        string = string.replacingOccurrences(of: " ", with: "T")

        let fractionalFormatter = ISO8601DateFormatter()
        fractionalFormatter.formatOptions = [
            .withInternetDateTime,
            .withFractionalSeconds,
        ]
        if let date = fractionalFormatter.date(from: string) {
            return date
        }

        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        if let date = formatter.date(from: string) {
            return date
        }

        let dateFormatter = DateFormatter()
        dateFormatter.locale = Locale(identifier: "en_US_POSIX")
        dateFormatter.timeZone = TimeZone(secondsFromGMT: 0)

        for format in [
            "yyyy-MM-dd'T'HH:mm:ss.SSSSSSXXXXX",
            "yyyy-MM-dd'T'HH:mm:ss.SSSXXXXX",
            "yyyy-MM-dd'T'HH:mm:ssXXXXX",
        ] {
            dateFormatter.dateFormat = format
            if let date = dateFormatter.date(from: string) {
                return date
            }
        }

        return nil
    }

    private static func date(fromTimestamp timestamp: Double) -> Date? {
        guard timestamp.isFinite else {
            return nil
        }

        // 同时兼容秒级和毫秒级 Unix 时间戳。
        let seconds = abs(timestamp) > 100_000_000_000
            ? timestamp / 1_000
            : timestamp
        return Date(timeIntervalSince1970: seconds)
    }
}
