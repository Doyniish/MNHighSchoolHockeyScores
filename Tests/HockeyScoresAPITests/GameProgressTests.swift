@testable import HockeyScoresAPI
import Foundation
import Testing

/// Working out the period of a live game, which SportsEngine only labels "In Progress".
@Suite("Game progress")
struct GameProgressTests {
    private let t0 = Date(timeIntervalSince1970: 1_000_000)

    private func goalies(_ minutes: [String]) -> [GoalieLine] {
        minutes.map { GoalieLine(number: "1", name: "G", minutes: $0, shotsAgainst: nil, goalsAgainst: nil, saves: nil, savePct: nil) }
    }

    private func progress(_ away: [String], _ home: [String], shots: [PeriodLine] = []) -> GameProgress? {
        GameProgress(awayGoalies: goalies(away), homeGoalies: goalies(home), shots: shots, goals: [])
    }

    private func game(_ minutes: String, _ away: Int, _ home: Int) -> GameDetail {
        func team(_ id: String, _ name: String) -> TeamRef {
            TeamRef(id: id, name: name, abbreviation: id, logoURL: nil, color: nil)
        }
        let box = TeamBox(powerPlay: nil, skaters: [], goalies: goalies([minutes]))
        return GameDetail(
            summary: GameSummary(id: "1", date: "2026-12-15", startTime: nil, status: .live, statusText: "In Progress",
                                 away: team("a", "Monticello"), home: team("h", "Delano"),
                                 awayScore: away, homeScore: home, venue: nil),
            periods: [], shots: [], awayShotsTotal: nil, homeShotsTotal: nil, scoring: [], penalties: [],
            awayBox: box, homeBox: box, sourceURL: "", updatedAt: t0)
    }

    @Test("Period from goalie minutes", arguments: [
        ("0:01", "1st period"), ("17:00", "End of 1st"), ("17:01", "2nd period"), ("34:00", "End of 2nd"),
        ("48:46", "3rd period"), ("51:00", "End of 3rd"), ("51:39", "Overtime"), ("59:00", "Overtime"),
    ])
    func text(_ minutes: String, _ expected: String) {
        #expect(progress([minutes], [minutes])?.text == expected)
    }

    @Test("Goalie changes add up, and a pulled goalie doesn't hold the clock back")
    func goalieChanges() {
        #expect(progress(["5:44", "0:00", "30:16"], ["35:10"])?.seconds == 2 * 60)
        #expect(progress(["48:37"], ["51:00"])?.text == "End of 3rd")
    }

    @Test("A shot in the next period counts before the minutes move; nothing recorded means unknown")
    func shots() {
        let second = [PeriodLine(label: "1", away: 16, home: 6), PeriodLine(label: "2", away: 2, home: nil)]
        #expect(progress(["17:00"], ["17:00"], shots: second)?.text == "2nd period")
        #expect(progress(["0:00"], []) == nil)
    }

    @Test("Close game fires from the goalie clock alone, not in a break")
    func closeGame() {
        var t = GameAlertTracker()
        #expect(t.alerts(for: game("34:00", 1, 1), now: t0).isEmpty)
        // A long intermission doesn't count toward the real-time fallback.
        #expect(t.alerts(for: game("34:00", 1, 1), now: t0 + 25 * 60).isEmpty)
        #expect(t.alerts(for: game("45:59", 1, 1), now: t0 + 26 * 60).isEmpty)
        #expect(t.alerts(for: game("46:00", 1, 1), now: t0 + 27 * 60).map(\.kind) == [.closeGame])
        var over = GameAlertTracker()
        #expect(over.alerts(for: game("51:00", 1, 2), now: t0).isEmpty)
    }

    @Test("Overtime fires once, as soon as regulation ends tied")
    func overtime() {
        var t = GameAlertTracker()
        #expect(t.alerts(for: game("51:00", 2, 2), now: t0).map(\.kind) == [.overtime])
        #expect(t.alerts(for: game("51:30", 2, 2), now: t0 + 30).isEmpty)
    }
}
