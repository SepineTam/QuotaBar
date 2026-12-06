import Foundation

struct QuotaWindow: Codable, Equatable, Sendable {
    let remainingRatio: Double
    let resetAt: Date?
    let used: Double?
    let limit: Double?

    init(remainingRatio: Double, resetAt: Date?, used: Double? = nil, limit: Double? = nil) {
        self.remainingRatio = min(max(remainingRatio, 0), 1)
        self.resetAt = resetAt
        self.used = used
        self.limit = limit
    }
}

struct AccountBalance: Codable, Equatable, Sendable {
    let currency: String
    let total: Decimal
    let toppedUp: Decimal
    let granted: Decimal
}

struct Usage: Codable, Equatable, Sendable {
    var fiveHour: QuotaWindow?
    var weekly: QuotaWindow?
    var balances: [AccountBalance] = []
    var balanceAvailable: Bool?
}

struct QuotaSnapshot: Codable, Equatable, Sendable {
    let usage: Usage
    let fetchedAt: Date
}
