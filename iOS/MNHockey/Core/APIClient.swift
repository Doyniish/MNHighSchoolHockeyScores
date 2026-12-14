import Foundation

/// Talks to the Vapor `/v1` API.
struct APIClient: Sendable {
    var baseURL: URL

    static var configuredBaseURL: URL {
        if let saved = UserDefaults.standard.string(forKey: "apiBaseURL"), let url = URL(string: saved), !saved.isEmpty {
            return url
        }
        if let env = ProcessInfo.processInfo.environment["API_BASE_URL"], let url = URL(string: env) {
            return url
        }
        // Set per build configuration in project.yml (Debug → local server, Release → Fly.io).
        if let plist = Bundle.main.object(forInfoDictionaryKey: "APIBaseURL") as? String,
           !plist.isEmpty, let url = URL(string: plist) {
            return url
        }
        return URL(string: "http://127.0.0.1:8080")!
    }

    static var shared: APIClient { APIClient(baseURL: configuredBaseURL) }

    private static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }()

    private static let encoder = JSONEncoder()

    private static let session: URLSession = {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 20
        config.requestCachePolicy = .useProtocolCachePolicy
        config.urlCache = URLCache(memoryCapacity: 20 << 20, diskCapacity: 100 << 20)
        return URLSession(configuration: config)
    }()

    // MARK: Endpoints

    func scoreboard(date: String) async throws -> Scoreboard {
        try await get("v1/scoreboard", query: ["date": date])
    }

    func game(id: String) async throws -> GameDetail {
        try await get("v1/games/\(id)")
    }

    func standings() async throws -> Standings {
        try await get("v1/standings")
    }

    func teams() async throws -> [TeamInfo] {
        try await get("v1/teams")
    }

    func team(id: String) async throws -> TeamDetail {
        try await get("v1/teams/\(id)")
    }

    /// `limit` is per source; the server merges sources newest-first.
    func news(team: String? = nil, source: String? = nil, limit: Int = 20, page: Int = 1) async throws -> [NewsArticle] {
        var q = ["limit": "\(limit)", "page": "\(page)"]
        if let team { q["team"] = team }
        if let source { q["source"] = source }
        return try await get("v1/news", query: q)
    }

    func register(_ device: DeviceRegistration) async throws {
        try await send("v1/devices", method: "POST", body: device)
    }

    func registerLiveActivity(_ reg: LiveActivityRegistration) async throws {
        try await send("v1/live-activities", method: "POST", body: reg)
    }

    func unregisterLiveActivity(_ reg: LiveActivityRegistration) async throws {
        try await send("v1/live-activities", method: "DELETE", body: reg)
    }

    // MARK: Transport

    private func url(_ path: String, query: [String: String]) -> URL {
        var comps = URLComponents(url: baseURL.appending(path: path), resolvingAgainstBaseURL: false)!
        if !query.isEmpty {
            comps.queryItems = query.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }
        }
        return comps.url!
    }

    private func get<T: Decodable>(_ path: String, query: [String: String] = [:]) async throws -> T {
        var request = URLRequest(url: url(path, query: query))
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let (data, response) = try await Self.session.data(for: request)
        try Self.check(response, data: data)
        return try Self.decoder.decode(T.self, from: data)
    }

    private func send<B: Encodable>(_ path: String, method: String, body: B) async throws {
        var request = URLRequest(url: url(path, query: [:]))
        request.httpMethod = method
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try Self.encoder.encode(body)
        let (data, response) = try await Self.session.data(for: request)
        try Self.check(response, data: data)
    }

    private static func check(_ response: URLResponse, data: Data) throws {
        guard let http = response as? HTTPURLResponse else { throw APIError.badResponse }
        guard (200..<300).contains(http.statusCode) else {
            let reason = (try? JSONDecoder().decode([String: String].self, from: data))?["reason"]
            throw APIError.http(http.statusCode, reason)
        }
    }
}

enum APIError: LocalizedError {
    case badResponse
    case http(Int, String?)

    var errorDescription: String? {
        switch self {
        case .badResponse: "Unexpected response from the server."
        case .http(let code, let reason): reason ?? "Server error (\(code))."
        }
    }
}
