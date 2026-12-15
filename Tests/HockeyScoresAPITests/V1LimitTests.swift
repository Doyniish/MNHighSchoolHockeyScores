@testable import HockeyScoresAPI
import Foundation
import Testing
import Vapor

/// Guards that keep the public server from sweeping source sites. No network needed.
@Suite("v1 limits")
struct V1LimitTests {
    private let config = SportsEngineConfig(
        baseURL: "https://example.invalid", leagueInstance: "1", subseason: "1",
        standingsPage: "1", seasonStartYear: 2026)

    @Test("Season window: Aug 1 through Jul 31")
    func seasonWindow() {
        #expect(config.seasonContains(DayKey(year: 2026, month: 8, day: 1)))
        #expect(config.seasonContains(DayKey(year: 2026, month: 12, day: 15)))
        #expect(config.seasonContains(DayKey(year: 2027, month: 3, day: 14)))
        #expect(config.seasonContains(DayKey(year: 2027, month: 7, day: 31)))
        #expect(!config.seasonContains(DayKey(year: 2026, month: 7, day: 31)))
        #expect(!config.seasonContains(DayKey(year: 2027, month: 8, day: 1)))
        #expect(!config.seasonContains(DayKey(year: 1999, month: 12, day: 1)))
    }

    @Test("Out-of-season scoreboard dates return empty without fetching")
    func outOfSeasonScoreboard() async throws {
        // The client would fail any request; an empty board proves no fetch happened.
        let service = HockeyDataService(client: FailingClient(), logger: .init(label: "test"), config: config)
        let board = try await service.scoreboard(for: DayKey(year: 2031, month: 1, day: 5))
        #expect(board.games.isEmpty)
        #expect(board.date == "2031-01-05")
    }

    @Test("Token buckets: burst, then wait, then refuse past maxWait, then refill")
    func tokenBuckets() async {
        let buckets = TokenBuckets(ratePerSecond: 1, burst: 3)
        let t0 = Date(timeIntervalSince1970: 1_000_000)
        for _ in 0..<3 { #expect(await buckets.reserve("a", maxWait: 0, now: t0) == 0) }
        #expect(await buckets.reserve("a", maxWait: 0, now: t0) == nil)          // empty, no waiting allowed
        #expect(await buckets.reserve("b", maxWait: 0, now: t0) == 0)            // other keys unaffected
        let wait = await buckets.reserve("a", maxWait: 5, now: t0)
        #expect(wait.map { abs($0 - 1) < 0.001 } == true)                       // next token in 1s
        #expect(await buckets.reserve("a", maxWait: 0, now: t0.addingTimeInterval(10)) == 0)  // refilled
    }
}

private struct FailingClient: Client {
    var eventLoop: any EventLoop { fatalError("not used") }
    func delegating(to eventLoop: any EventLoop) -> any Client { self }
    func send(_ request: ClientRequest) -> EventLoopFuture<ClientResponse> {
        fatalError("Unexpected upstream request: \(request.url)")
    }
}
