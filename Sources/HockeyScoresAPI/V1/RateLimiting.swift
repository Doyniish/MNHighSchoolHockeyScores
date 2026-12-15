import Foundation
import Vapor

/// Token buckets keyed by string (a host name or a client IP).
///
/// Each key holds up to `burst` tokens and refills at `ratePerSecond`. `reserve` takes a token and
/// returns how long the caller must wait before using it (0 when one was available).
actor TokenBuckets {
    let ratePerSecond: Double
    let burst: Double
    private var buckets: [String: (tokens: Double, updated: Date)] = [:]

    init(ratePerSecond: Double, burst: Double) {
        self.ratePerSecond = max(ratePerSecond, 0.001)
        self.burst = max(burst, 1)
    }

    /// Takes a token for `key`. Returns the wait in seconds, or nil (and takes nothing) when the
    /// wait would exceed `maxWait`.
    func reserve(_ key: String, maxWait: TimeInterval, now: Date = Date()) -> TimeInterval? {
        var b = buckets[key] ?? (burst, now)
        b.tokens = min(burst, b.tokens + now.timeIntervalSince(b.updated) * ratePerSecond)
        b.updated = now
        let wait = b.tokens >= 1 ? 0 : (1 - b.tokens) / ratePerSecond
        guard wait <= maxWait else {
            buckets[key] = b
            return nil
        }
        b.tokens -= 1
        buckets[key] = b
        if buckets.count > 10_000 { prune(now: now) }
        return wait
    }

    /// Drops buckets that have refilled completely; they behave the same as a new bucket.
    private func prune(now: Date) {
        buckets = buckets.filter { _, b in b.tokens + now.timeIntervalSince(b.updated) * ratePerSecond < burst }
    }
}

/// Caps how often the server requests pages from each source site (legacy.hockey, followthepuck.com,
/// letsplayhockey.com), however many people use the app or however they call the API.
///
/// Requests over the limit wait briefly for their turn; if the wait would be too long they fail
/// with 503, and the cache serves stale data where it has any.
/// Configure with UPSTREAM_RATE (requests per second per site, default 2) and UPSTREAM_BURST (default 30).
struct UpstreamLimiter: Sendable {
    let buckets: TokenBuckets
    let maxWait: TimeInterval

    static func fromEnvironment() -> UpstreamLimiter {
        UpstreamLimiter(
            buckets: TokenBuckets(
                ratePerSecond: Environment.get("UPSTREAM_RATE").flatMap(Double.init) ?? 2,
                burst: Environment.get("UPSTREAM_BURST").flatMap(Double.init) ?? 30
            ),
            maxWait: 5
        )
    }

    func acquire(for url: String) async throws {
        let host = URL(string: url)?.host ?? url
        guard let wait = await buckets.reserve(host, maxWait: maxWait) else {
            throw Abort(.serviceUnavailable, reason: "Busy, try again shortly")
        }
        if wait > 0 { try await Task.sleep(for: .seconds(wait)) }
    }
}

/// Per-client limit on `/v1` requests, so one client can't hog the server or use it to sweep source sites.
///
/// Default: 300 requests a minute per IP with bursts of 120, generous enough for many phones sharing a
/// school or rink Wi-Fi address. Configure with CLIENT_RATE_PER_MINUTE and CLIENT_BURST.
struct ClientRateLimitMiddleware: AsyncMiddleware {
    let buckets: TokenBuckets

    static func fromEnvironment() -> ClientRateLimitMiddleware {
        let perMinute = Environment.get("CLIENT_RATE_PER_MINUTE").flatMap(Double.init) ?? 300
        return ClientRateLimitMiddleware(buckets: TokenBuckets(
            ratePerSecond: perMinute / 60,
            burst: Environment.get("CLIENT_BURST").flatMap(Double.init) ?? 120
        ))
    }

    func respond(to request: Request, chainingTo next: any AsyncResponder) async throws -> Response {
        let key = Self.clientKey(for: request)
        guard await buckets.reserve(key, maxWait: 0) != nil else {
            let retryAfter = max(1, Int((1 / buckets.ratePerSecond).rounded(.up)))
            let res = Response(status: .tooManyRequests)
            res.headers.replaceOrAdd(name: "Retry-After", value: String(retryAfter))
            return res
        }
        return try await next.respond(to: request)
    }

    /// On Fly.io every request arrives through Fly's proxy, which sets Fly-Client-IP to the real client.
    /// That header is only trusted when running on Fly (FLY_APP_NAME is set), since anyone can send it.
    static func clientKey(for request: Request) -> String {
        if Environment.get("FLY_APP_NAME") != nil, let ip = request.headers.first(name: "Fly-Client-IP"), !ip.isEmpty {
            return ip
        }
        return request.remoteAddress?.ipAddress ?? "unknown"
    }
}
