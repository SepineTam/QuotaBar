import Foundation

enum QuotaProvider: String, CaseIterable, Identifiable, Sendable {
    case deepSeek
    case kimiCode
    case miniMax

    var id: Self { self }

    var name: String {
        switch self {
        case .deepSeek: "DeepSeek"
        case .kimiCode: "Kimi Code"
        case .miniMax: "MiniMax"
        }
    }

    var environmentNames: [String] {
        switch self {
        case .deepSeek: ["DEEPSEEK_API_KEY"]
        case .kimiCode: ["KIMI_CODE_API_KEY", "KIMI_API_KEY"]
        case .miniMax: ["MINIMAX_TOKEN_PLAN_KEY", "MINIMAX_SUBSCRIPTION_KEY", "MINIMAX_API_KEY"]
        }
    }

    func environmentKey(in environment: [String: String]) -> String? {
        environmentNames.lazy.compactMap { name in
            environment[name]?.trimmingCharacters(in: .whitespacesAndNewlines)
        }.first { !$0.isEmpty }
    }

    func client(apiKey: String) -> any ProviderBase {
        switch self {
        case .deepSeek: DeepSeekClient(apiKey: apiKey)
        case .kimiCode: KimiClient(apiKey: apiKey)
        case .miniMax: MiniMaxClient(apiKey: apiKey)
        }
    }
}

protocol ProviderBase: Sendable {
    func fetchUsage() async throws -> Usage
}
