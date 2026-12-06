import Foundation

enum UsageError: Error, Equatable, Sendable, LocalizedError {
    case http(Int)
    case requestFailed
    case unsupportedResponse

    var errorDescription: String? {
        switch self {
        case .http(401), .http(403):
            "服务拒绝了这个 API Key，请检查 Key 和套餐。"
        case .http(429):
            "服务暂时限制查询，请稍后刷新。"
        case .http(let code):
            "查询失败，HTTP \(code)。"
        case .requestFailed:
            "无法连接服务，请检查网络后重试。"
        case .unsupportedResponse:
            "服务没有返回可识别的额度数据。"
        }
    }
}
