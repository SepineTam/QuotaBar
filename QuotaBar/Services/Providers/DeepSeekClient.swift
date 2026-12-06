import Foundation

struct DeepSeekClient: ProviderBase {
    let apiKey: String

    func fetchUsage() async throws -> Usage {
        let data = try await UsageHTTP.get(URL(string: "https://api.deepseek.com/user/balance")!, apiKey: apiKey)
        return try Self.parse(data)
    }

    static func parse(_ data: Data) throws -> Usage {
        do {
            let response = try JSONDecoder().decode(Response.self, from: data)
            guard !response.balanceInfos.isEmpty else { throw UsageError.unsupportedResponse }
            let balances = try response.balanceInfos.map { info in
                let locale = Locale(identifier: "en_US_POSIX")
                guard let total = Decimal(string: info.totalBalance, locale: locale),
                      let toppedUp = Decimal(string: info.toppedUpBalance, locale: locale),
                      let granted = Decimal(string: info.grantedBalance, locale: locale) else {
                    throw UsageError.unsupportedResponse
                }
                return AccountBalance(currency: info.currency, total: total, toppedUp: toppedUp, granted: granted)
            }
            return Usage(balances: balances, balanceAvailable: response.isAvailable)
        } catch {
            throw UsageError.unsupportedResponse
        }
    }

    private struct Response: Decodable {
        let isAvailable: Bool
        let balanceInfos: [Balance]

        enum CodingKeys: String, CodingKey {
            case isAvailable = "is_available"
            case balanceInfos = "balance_infos"
        }
    }

    private struct Balance: Decodable {
        let currency: String
        let totalBalance: String
        let grantedBalance: String
        let toppedUpBalance: String

        enum CodingKeys: String, CodingKey {
            case currency
            case totalBalance = "total_balance"
            case grantedBalance = "granted_balance"
            case toppedUpBalance = "topped_up_balance"
        }
    }
}
