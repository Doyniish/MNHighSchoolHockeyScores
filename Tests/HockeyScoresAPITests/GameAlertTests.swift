@testable import HockeyScoresAPI
import Foundation
import Logging
import Testing

/// When followers get alerted. No network, APNs or database needed.
@Suite("Game alerts")
struct GameAlertTests {
    private let t0 = Date(timeIntervalSince1970: 1_000_000)

    private func goal(_ period: String, _ clock: String, _ away: Int, _ home: Int, isHome: Bool, _ scorer: String = "#9 Sam Lee") -> ScoringPlay {
        ScoringPlay(period: period, clock: clock, teamName: isHome ? "Delano" : "Monticello", isHome: isHome, scorer: scorer,
                    assists: [], strength: nil, emptyNet: false, awayScore: away, homeScore: home)
    }

    private func game(_ status: GameStatus, _ text: String, _ away: Int? = 0, _ home: Int? = 0,
                      scoring: [ScoringPlay] = [], periods: [String] = ["1", "2", "3"]) -> GameDetail {
        func team(_ id: String, _ name: String, _ abbr: String) -> TeamRef {
            TeamRef(id: id, name: name, abbreviation: abbr, logoURL: nil, color: nil)
        }
        let box = TeamBox(powerPlay: nil, skaters: [], goalies: [])
        return GameDetail(
            summary: GameSummary(id: "1", date: "2026-12-15", startTime: nil, status: status, statusText: text,
                                 away: team("a", "Monticello", "MON"), home: team("h", "Delano", "DEL"),
                                 awayScore: away, homeScore: home, venue: nil),
            periods: periods.map { PeriodLine(label: $0, away: nil, home: nil) }, shots: [],
            awayShotsTotal: nil, homeShotsTotal: nil, scoring: scoring, penalties: [],
            awayBox: box, homeBox: box, sourceURL: "", updatedAt: t0)
    }

    @Test("Puck drop: once, when the game goes live")
    func puckDrop() {
        var t = GameAlertTracker()
        #expect(t.alerts(for: game(.scheduled, "7:15 PM", nil, nil), now: t0).isEmpty)
        #expect(t.alerts(for: game(.live, "Live"), now: t0) ==
            [GameAlert(kind: .puckDrop, title: "Monticello at Delano", body: "Puck drop!")])
        #expect(t.alerts(for: game(.live, "1st 2:00"), now: t0).isEmpty)
    }

    @Test("No puck drop alert for a game first seen in progress")
    func puckDropLate() {
        var t = GameAlertTracker()
        #expect(t.alerts(for: game(.live, "2nd 2:00"), now: t0).isEmpty)
    }

    @Test("Goal: waits for the scorer instead of naming the previous one")
    func goalWaitsForScorer() {
        let first = goal("1st", "3:00", 0, 1, isHome: true, "#17 Wyatt Connors")
        let second = goal("2nd", "4:19", 1, 1, isHome: false, "#12 Bode McConnell")
        var t = GameAlertTracker()
        _ = t.alerts(for: game(.live, "2nd", 0, 1, scoring: [first]), now: t0)
        #expect(t.alerts(for: game(.live, "2nd", 1, 1, scoring: [first]), now: t0 + 30).isEmpty)
        #expect(t.alerts(for: game(.live, "2nd", 1, 1, scoring: [first, second]), now: t0 + 60) ==
            [GameAlert(kind: .goal, title: "GOAL — Monticello 1, Delano 1", body: "MON goal · Bode McConnell (2nd 4:19)")])
        #expect(t.alerts(for: game(.live, "2nd", 1, 1, scoring: [first, second]), now: t0 + 90).isEmpty)
    }

    @Test("Goal: first goal is still announced if the scorer never shows up")
    func goalWithoutScorer() {
        var t = GameAlertTracker()
        _ = t.alerts(for: game(.live, "1st"), now: t0)
        #expect(t.alerts(for: game(.live, "1st", 0, 1), now: t0 + 30).isEmpty)
        #expect(t.alerts(for: game(.live, "1st", 0, 1), now: t0 + 150).map(\.body) == ["DEL goal"])
        #expect(t.alerts(for: game(.live, "1st", 0, 1), now: t0 + 180).isEmpty)
    }

    @Test("A corrected score isn't a goal")
    func correction() {
        var t = GameAlertTracker()
        _ = t.alerts(for: game(.live, "2nd", 0, 2), now: t0)
        #expect(t.alerts(for: game(.live, "2nd", 0, 1), now: t0 + 30).isEmpty)
    }

    @Test("Overtime winner and final in the same check send both alerts")
    func goalAndFinal() {
        var t = GameAlertTracker()
        _ = t.alerts(for: game(.live, "OT1", 2, 2), now: t0)
        let alerts = t.alerts(for: game(.final, "Final/OT", 2, 3, scoring: [goal("OT1", "0:59", 2, 3, isHome: true)]), now: t0 + 30)
        #expect(alerts.map(\.kind) == [.goal, .final])
        #expect(alerts.last == GameAlert(kind: .final, title: "Final/OT", body: "Monticello 2, Delano 3"))
    }

    @Test("No final alert for a game that was already over")
    func alreadyFinal() {
        var t = GameAlertTracker()
        #expect(t.alerts(for: game(.final, "Final", 2, 3), now: t0).isEmpty)
    }

    @Test("Close game: a play with 5 minutes left in the 3rd, within one goal, once")
    func closeGameFromPlay() {
        func late(_ clock: String, _ away: Int, _ home: Int) -> GameDetail {
            game(.live, "3rd", away, home, scoring: [goal("3rd", clock, away, home, isHome: true)])
        }
        var t = GameAlertTracker()
        #expect(t.alerts(for: late("11:59", 1, 2), now: t0).isEmpty)
        #expect(t.alerts(for: late("12:00", 1, 2), now: t0 + 30) ==
            [GameAlert(kind: .closeGame, title: "CLOSE GAME — Monticello 1, Delano 2", body: "One-goal game late in the 3rd period")])
        #expect(t.alerts(for: late("12:00", 1, 2), now: t0 + 60).isEmpty)
        var blowout = GameAlertTracker()
        #expect(blowout.alerts(for: late("13:00", 1, 3), now: t0).isEmpty)
    }

    @Test("Close game: reads the live clock whichever way it counts", arguments: [
        ["1st 2:00", "1st 5:00", "3rd 4:00", "3rd 12:30"],   // elapsed
        ["1st 15:00", "1st 12:00", "3rd 13:00", "3rd 4:30"], // remaining
    ])
    func closeGameFromClock(_ texts: [String]) {
        var t = GameAlertTracker()
        for text in texts.dropLast() {
            #expect(!t.alerts(for: game(.live, text, 1, 1), now: t0).contains { $0.kind == .closeGame })
        }
        #expect(t.alerts(for: game(.live, texts.last!, 1, 1), now: t0).map(\.body) == ["Tied late in the 3rd period"])
    }

    @Test("Close game: falls back to real time when nobody updates the clock")
    func closeGameFallback() {
        var t = GameAlertTracker()
        #expect(t.alerts(for: game(.live, "3rd", 1, 1), now: t0).isEmpty)
        #expect(t.alerts(for: game(.live, "3rd", 1, 1), now: t0 + 19 * 60).isEmpty)
        #expect(t.alerts(for: game(.live, "3rd", 1, 1), now: t0 + 20 * 60).map(\.kind) == [.closeGame])
    }

    @Test("Overtime: from the status text or the line score, once")
    func overtime() {
        var a = GameAlertTracker()
        #expect(a.alerts(for: game(.live, "1st Overtime", 2, 2), now: t0).map(\.kind) == [.overtime])
        #expect(a.alerts(for: game(.live, "1st Overtime", 2, 2), now: t0 + 30).isEmpty)
        var b = GameAlertTracker()
        #expect(b.alerts(for: game(.live, "Live", 2, 2, periods: ["1", "2", "3", "OT1"]), now: t0).map(\.kind) == [.overtime])
    }

    @Test("Device store: old files load, once-per-game alerts survive a restart, purge keeps settings")
    func deviceStore() async throws {
        let path = FileManager.default.temporaryDirectory.appending(path: "devices-\(UUID()).json").path
        defer { try? FileManager.default.removeItem(atPath: path) }
        // Written by the version before puck drop / close game / overtime alerts.
        try Data(#"{"devices":{"x":{"installationId":"x","deviceToken":"aa","favoriteTeamIds":["h"],"goalAlerts":true}},"activities":{},"autoStarted":[]}"#.utf8)
            .write(to: URL(fileURLWithPath: path))
        let store = DeviceStore(path: path, logger: Logger(label: "test"))
        let old = try #require(await store.devicesFollowing(teamIds: ["h"]).first)
        #expect(old.wants(.goal) && !old.wants(.closeGame))

        #expect(await store.markAlertSent(.closeGame, gameId: "1"))
        await store.register(DeviceRegistration(
            installationId: "x", deviceToken: "aa", pushToStartToken: "bb", favoriteTeamIds: ["h"], goalAlerts: true,
            finalAlerts: true, autoStartLiveActivities: true, puckDropAlerts: false, closeGameAlerts: true, overtimeAlerts: true))
        await store.purge(token: "aa")

        let reloaded = DeviceStore(path: path, logger: Logger(label: "test"))
        #expect(await reloaded.markAlertSent(.closeGame, gameId: "1") == false)
        #expect(await reloaded.markAlertSent(.overtime, gameId: "1"))
        let d = try #require(await reloaded.devicesFollowing(teamIds: ["h"]).first)
        #expect(d.deviceToken == nil && d.pushToStartToken == "bb")
        #expect(d.wants(.closeGame) && !d.wants(.puckDrop))
    }

    @Test("Device store remembers which push service each token uses")
    func pushEnvironments() async throws {
        let path = FileManager.default.temporaryDirectory.appending(path: "devices-\(UUID()).json").path
        defer { try? FileManager.default.removeItem(atPath: path) }
        let store = DeviceStore(path: path, logger: Logger(label: "test"))
        await store.addActivity(gameId: "1", token: "aa", environment: .production)
        await store.addActivity(gameId: "1", token: "bb", environment: .development)
        await store.addActivity(gameId: "1", token: "cc", environment: nil)  // older app version
        let json = #"{"installationId":"x","favoriteTeamIds":["h"],"pushEnvironment":"production"}"#
        await store.register(try JSONDecoder().decode(DeviceRegistration.self, from: Data(json.utf8)))

        let reloaded = DeviceStore(path: path, logger: Logger(label: "test"))
        #expect(await reloaded.activityEnvironment(token: "aa") == .production)
        #expect(await reloaded.activityEnvironment(token: "bb") == .development)
        #expect(await reloaded.activityEnvironment(token: "cc") == nil)
        #expect(await reloaded.devicesFollowing(teamIds: ["h"]).first?.pushEnvironment == .production)
        await reloaded.endActivities(gameId: "1")
        #expect(await reloaded.activityEnvironment(token: "aa") == nil)
    }
}
