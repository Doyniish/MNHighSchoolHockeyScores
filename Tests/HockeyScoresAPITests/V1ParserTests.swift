@testable import HockeyScoresAPI
import Foundation
import Testing

/// Parser tests against real pages captured on 2026-12-10. No network or database needed.
/// If SportsEngine or Follow The Puck change their markup, these fail first.
@Suite("v1 parsers")
struct V1ParserTests {
    private func fixture(_ name: String) throws -> String {
        let url = try #require(Bundle.module.url(forResource: name, withExtension: "html", subdirectory: "Fixtures"))
        return try String(contentsOf: url, encoding: .utf8)
    }

    @Test("Scoreboard: finals have scores, winner, venue and team page ids")
    func scoreboardFinals() throws {
        let games = try SportsEngineParser.parseScoreboard(
            html: fixture("se-scoreboard-2026-12-09"), day: DayKey(year: 2026, month: 12, day: 9))
        #expect(games.count == 2)
        let g = try #require(games.first { $0.id == "45925988" })
        #expect(g.away == RawTeam(pageId: "9516047", name: "Southwest Christian/Richfield"))
        #expect(g.home == RawTeam(pageId: "9515810", name: "Chaska"))
        #expect(g.awayScore == 3 && g.homeScore == 5)
        #expect(g.status == .final)
        #expect(g.statusText == "Final")
        #expect(g.venue == "Chaska Community Center, Chaska")
    }

    @Test("Scoreboard: scheduled games get Central start times; postponed is detected")
    func scoreboardScheduled() throws {
        let day = DayKey(year: 2026, month: 12, day: 10)
        let games = try SportsEngineParser.parseScoreboard(html: fixture("se-scoreboard-2026-12-10"), day: day)
        #expect(games.count == 48)
        #expect(games.filter { $0.status == .postponed }.count == 1)
        let g = try #require(games.first { $0.away.name == "St. Cloud" })
        #expect(g.status == .scheduled)
        #expect(g.statusText == "6:00 PM")
        #expect(g.awayScore == nil)
        // 6:00 PM CST == 00:00 UTC the next day
        #expect(g.startTime == ISO8601DateFormatter().date(from: "2026-12-11T00:00:00Z"))
    }

    @Test("Box score: line score, shots, PP, scoring, penalties, goalies, colors")
    func boxScore() throws {
        let d = try SportsEngineParser.parseGame(html: fixture("se-game-45925988"), id: "45925988")
        #expect(d.game.status == .final)
        #expect(d.game.awayScore == 3 && d.game.homeScore == 5)
        #expect(d.periods.map(\.label) == ["1", "2", "3"])
        #expect(d.periods.map(\.away) == [2, 0, 1])
        #expect(d.periods.map(\.home) == [1, 2, 2])
        #expect(d.shots.map(\.home) == [10, 21, 15])
        #expect(d.awayShotsTotal == 31 && d.homeShotsTotal == 46)
        #expect(d.awayBox.powerPlay == "1 for 4 (25.0%)")
        #expect(d.awayColor == "#8A171B" && d.homeColor == "#66017B")

        #expect(d.scoring.count == 8)
        let first = d.scoring[0]
        #expect(first.period == "1st" && first.clock == "0:51" && first.isHome)
        #expect(first.scorer == "#17 Wyatt Connors" && first.assists == ["#28 Cam Rotunda"])
        let ppg = try #require(d.scoring.first { $0.strength == "power play" })
        #expect(ppg.scorer == "#21 Bennett Breuer")
        #expect(d.scoring.last?.emptyNet == true)
        #expect(d.scoring.last.map { ($0.awayScore, $0.homeScore) } ?? (0, 0) == (3, 5))

        #expect(d.penalties.count == 10)
        #expect(d.penalties[0].description == "Too Many Men on the Ice - Minor (2:00)")
        #expect(d.awayBox.goalies.first?.name == "Hudson Tucker")
        #expect(d.awayBox.goalies.first?.saves == 41)
        #expect(d.homeBox.skaters.count == 15)
    }

    @Test("Standings: conferences, team instance ids, records")
    func standings() throws {
        let confs = try SportsEngineParser.parseStandings(html: fixture("se-standings"))
        #expect(confs.count == 21)
        let big9 = try #require(confs.first { $0.name == "Big 9" })
        let owatonna = try #require(big9.teams.first)
        #expect(owatonna.name == "Owatonna")
        #expect(owatonna.pageId == "9515490")
        #expect(owatonna.teamInstanceId == "10568285")
        #expect((owatonna.wins, owatonna.losses, owatonna.ties, owatonna.points) == (2, 0, 0, 6))
        #expect(owatonna.overall == "2-0-0")
        #expect(owatonna.logoURL?.hasPrefix("https://") == true)
    }

    @Test("Team schedule: home/away, results, season-year dates")
    func teamSchedule() throws {
        let games = try SportsEngineParser.parseTeamSchedule(html: fixture("se-team-schedule-chaska"), seasonStartYear: 2026)
        let first = try #require(games.first)
        #expect(first.date == DayKey(year: 2026, month: 11, day: 27))
        #expect(!first.isHome)
        #expect(first.opponent.name == "Windom")
        #expect(first.result == "W" && first.teamScore == 5 && first.opponentScore == 1)
        // January games roll into the next calendar year.
        #expect(games.contains { $0.date?.year == 2027 && $0.date?.month == 1 })
    }

    @Test("Follow The Puck directory: section, class, conference")
    func ftpDirectory() throws {
        let teams = try FollowThePuck.parseDirectory(html: fixture("ftp-teams"))
        #expect(teams.count == 141)
        let edina = try #require(teams.first { $0.name == "Edina" })
        #expect(edina.section == "Section 6AA")
        #expect(edina.classification == "AA")
        #expect(edina.conference == "Lake")
        #expect(edina.slug == "edina")
    }

    @Test("Name normalization and abbreviations")
    func naming() {
        #expect(FollowThePuck.normalize("St. Thomas Academy") == FollowThePuck.normalize("Saint Thomas Academy"))
        #expect(HockeyDataService.abbreviation(for: "Edina") == "EDI")
        #expect(HockeyDataService.abbreviation(for: "Hibbing/Chisholm") == "H/C")
        #expect(HockeyDataService.abbreviation(for: "St. Thomas Academy") == "STA")
        #expect(SportsEngineParser.prettyFinal("FINAL/OT") == "Final/OT")
        #expect(SportsEngineParser.prettyFinal("FINAL") == "Final")
    }
}
