@testable import HockeyScoresAPI
import Foundation
import SwiftSoup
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

    /// Captured during the first intermission on 2026-12-15.
    @Test("Live box score: says which period, since the page only says In Progress")
    func liveBoxScore() throws {
        let d = try SportsEngineParser.parseGame(html: fixture("se-game-live-45926111"), id: "45926111")
        #expect(d.game.status == .live)
        #expect(d.game.statusText == "End of 1st")
        #expect(d.game.awayScore == 1 && d.game.homeScore == 1)
    }

    @Test("Box score: NO SCORE filler rows aren't goals")
    func noScoreRows() throws {
        func row(_ clock: String, _ team: String, _ details: String) -> String {
            """
            <li class="scoring_info"><ul><li class="game_clock">\(clock)</li><li class="team_name">\(team)</li>\
            <li class="play_details">\(details)</li><li class="team_score">0</li><li class="team_score">1</li></ul></li>
            """
        }
        let html = "<h3>Scoring Summary</h3><ul class=\"scoring_summary\">"
            + row("", "", "NO SCORE") + row("4:42", "Delano", "#9 Sam Lee") + row("", "", "NO SCORE") + "</ul>"
        let d = try SportsEngineParser.parseGame(html: html, id: "1")
        #expect(d.scoring.map(\.scorer) == ["#9 Sam Lee"])
    }

    /// The poller parses a page every 30 seconds during games, so a leaked page takes the server down.
    @Test("Parsed pages are freed after they're searched")
    func documentsAreFreed() throws {
        let html = try fixture("se-scoreboard-2026-12-10")
        weak var document: Document?
        func search() throws {
            let doc = try SwiftSoup.parse(html)
            document = doc
            #expect(try doc.select("tr[id^=game_list_row_]").array().count == 48)
        }
        try search()
        #expect(document == nil)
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

    @Test("News sources: LPH is filtered to boys HS categories; ids are namespaced per source")
    func newsSources() throws {
        let lph = WordPressNewsSource.letsPlayHockey
        let url = lph.postsURL(search: "Warroad", perPage: 10, page: 2)
        #expect(url.hasPrefix("https://letsplayhockey.com/wp-json/wp/v2/posts?per_page=10&page=2"))
        #expect(url.contains("&categories=27,674,369,368,670,671,419,416,255"))
        #expect(url.hasSuffix("&search=Warroad"))
        #expect(!WordPressNewsSource.followThePuck.postsURL(search: nil, perPage: 5, page: 1).contains("categories="))

        let json = """
        [{"id":12846,"date_gmt":"2026-12-11T17:48:03","link":"https://letsplayhockey.com/x/",
          "title":{"rendered":"Saturday&#8217;s slate"},"excerpt":{"rendered":"<p>Big &amp; bold</p>"},
          "_embedded":{"wp:featuredmedia":[{"source_url":"https://letsplayhockey.com/a.jpg"}],
                       "wp:term":[[{"name":"Boys HS Hockey Recap"}],[]]}}]
        """
        let a = try #require(try lph.decode(Data(json.utf8)).first)
        #expect(a.id == "lph-12846" && a.sourceId == "lph" && a.source == "Let's Play Hockey")
        #expect(a.title == "Saturday\u{2019}s slate")
        #expect(a.excerpt == "Big & bold")
        #expect(a.imageURL == "https://letsplayhockey.com/a.jpg")
        #expect(a.categories == ["Boys HS Hockey Recap"])
    }

    @Test("RSS source: discovers the advertised feed and parses items, images, dates, ids")
    func rssSource() throws {
        let source = RSSNewsSource.legacyHockey
        // Synthetic pages (not copied from the site) in the shape SportsEngine publishes.
        let home = """
        <html><head>
        <link href="/news_rss_feed?tags=111,222" rel="alternate" title="News" type="application/rss+xml" />
        </head><body></body></html>
        """
        #expect(try source.discoverFeedURL(homepageHTML: home) == "https://www.legacy.hockey/news_rss_feed?tags=111,222")
        #expect(try source.discoverFeedURL(homepageHTML: "<html><head></head></html>") == nil)

        let rss = """
        <?xml version="1.0" encoding="UTF-8"?>
        <rss version="2.0" xmlns:media="http://search.yahoo.com/mrss/"><channel><title>News</title>
          <item>
            <title>Sample Team &amp; Friends win opener</title>
            <link>https://www.legacy.hockey/news_article/show/1000001</link>
            <guid>https://www.legacy.hockey/news_article/show/1000001</guid>
            <description>&lt;p&gt;&lt;img src="/images/sample.jpg"&gt;A sample recap paragraph.&lt;/p&gt;</description>
            <pubDate>Thu, 10 Dec 2026 22:15:00 -0600</pubDate>
            <category>Recaps</category>
          </item>
          <item>
            <title>Second sample story</title>
            <link>https://example.com/other-story</link>
            <description>No image here.</description>
            <enclosure url="https://cdn.example.com/photo.png" type="image/png" length="1" />
            <pubDate>Wed, 9 Dec 2026 08:00:00 +0000</pubDate>
          </item>
          <item><title>Missing link is skipped</title></item>
        </channel></rss>
        """
        let items = try source.parse(rss)
        #expect(items.count == 2)
        let a = items[0]
        #expect(a.id == "legacy-1000001" && a.sourceId == "legacy" && a.source == "Legacy Hockey")
        #expect(a.title == "Sample Team & Friends win opener")
        #expect(a.excerpt == "A sample recap paragraph.")
        #expect(a.imageURL == "https://www.legacy.hockey/images/sample.jpg")
        #expect(a.categories == ["Recaps"])
        #expect(a.publishedAt == ISO8601DateFormatter().date(from: "2026-12-11T04:15:00Z"))
        #expect(items[1].imageURL == "https://cdn.example.com/photo.png")
        // Non-SportsEngine links get a stable hashed id.
        #expect(items[1].id == (try source.parse(rss))[1].id)
        #expect(RSSNewsSource.matches(a, search: "sample team"))
        #expect(!RSSNewsSource.matches(a, search: "Warroad"))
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
