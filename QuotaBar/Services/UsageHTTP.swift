import Foundation

// The endpoints are configured in code and their canonical URLs need no redirect.
private final class NoUsageRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }
}

enum UsageHTTP {
    static func get(_ url: URL, apiKey: String) async throws -> Data {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await URLSession.shared.data(for: request, delegate: NoUsageRedirects())
        } catch {
            try Task.checkCancellation()
            throw UsageError.requestFailed
        }
        guard let http = response as? HTTPURLResponse else { throw UsageError.requestFailed }
        guard (200..<300).contains(http.statusCode) else { throw UsageError.http(http.statusCode) }
        return data
    }
}
