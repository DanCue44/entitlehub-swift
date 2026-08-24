import Foundation

// Minimal typed HTTP layer: bearer auth, the SDK-version header, JSON decode, typed errors.
enum HTTP {
    private struct APIError: Decodable { let error: String }

    static func get<T: Decodable>(_ url: URL, apiKey: String) async throws -> T {
        try await perform(url, method: "GET", apiKey: apiKey, body: nil)
    }

    static func post<T: Decodable>(_ url: URL, apiKey: String, body: Data) async throws -> T {
        try await perform(url, method: "POST", apiKey: apiKey, body: body)
    }

    private static func perform<T: Decodable>(_ url: URL, method: String, apiKey: String, body: Data?) async throws -> T {
        var req = URLRequest(url: url)
        req.httpMethod = method
        req.timeoutInterval = 15
        req.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        req.setValue("swift/\(entitleHubSDKVersion)", forHTTPHeaderField: "X-EntitleHub-Client")
        if let body {
            req.httpBody = body
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await URLSession.shared.data(for: req)
        } catch {
            throw EntitleHubError.network(error.localizedDescription)
        }

        guard let http = response as? HTTPURLResponse else {
            throw EntitleHubError.network("No HTTP response.")
        }
        guard (200..<300).contains(http.statusCode) else {
            let message = (try? JSONDecoder().decode(APIError.self, from: data))?.error ?? "HTTP \(http.statusCode)"
            throw EntitleHubError.api(status: http.statusCode, message: message)
        }
        do {
            return try JSONDecoder().decode(T.self, from: data)
        } catch {
            throw EntitleHubError.decoding(String(describing: error))
        }
    }
}
