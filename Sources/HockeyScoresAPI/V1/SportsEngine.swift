import Foundation
import SwiftSoup
import Vapor

/// SportsEngine (legacy.hockey / MN Hockey Hub) is the official MSHSL stats platform and the
/// original source for scores, box scores and standings.
struct SportsEngineConfig: Sendable {
    let baseURL: String
    let leagueInstance: String
    let subseason: String
    /// Page id for the conference standings tree.
    let standingsPage: String
    /// First calendar year of the season (2026 for 2026-27). Used to resolve "Fri Nov 27" dates.
    let seasonStartYear: Int

    static func fromEnvironment() -> SportsEngineConfig {
        let now = Date()
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = .central
        let comps = cal.dateComponents([.year, .month], from: now)
        let defaultStart = (comps.month ?? 1) >= 8 ? (comps.year ?? 2026) : (comps.year ?? 2026) - 1
        return SportsEngineConfig(
            baseURL: Environment.get("SE_BASE_URL") ?? "https://www.legacy.hockey",
            leagueInstance: Environment.get("SE_LEAGUE_INSTANCE") ?? "230869",   // MSHSL 2026-27
            subseason: Environment.get("SE_SUBSEASON") ?? "963021",              // 2026-27 Regular Season
            standingsPage: Environment.get("SE_STANDINGS_PAGE") ?? "9515473",
            seasonStartYear: Environment.get("SE_SEASON_START_YEAR").flatMap(Int.init) ?? defaultStart
        )
    }

    func scheduleURL(for day: DayKey) -> String {
        "\(baseURL)/schedule/day/league_instance/\(leagueInstance)/\(day.year)/\(day.month)/\(day.day)?subseason=\(subseason)"
    }
    func gameURL(_ id: String) -> String { "\(baseURL)/game/show/\(id)?subseason=\(subseason)" }
    var standingsURL: String { "\(baseURL)/standings/show/\(standingsPage)?subseason=\(subseason)" }
    func teamScheduleURL(teamInstance: String) -> String {
        "\(baseURL)/schedule/team_instance/\(teamInstance)?subseason=\(subseason)"
    }
    var seasonLabel: String { "\(seasonStartYear)-\(String(seasonStartYear + 1).suffix(2))" }

    /// Aug 1 of the start year through Jul 31 of the next, the same split `parseShortDate` uses.
    /// Dates outside it can't have games in this league instance.
    func seasonContains(_ day: DayKey) -> Bool {
        let d = (day.year, day.month, day.day)
        return (seasonStartYear, 8, 1) <= d && d <= (seasonStartYear + 1, 7, 31)
    }
}

extension TimeZone {
    static let central = TimeZone(identifier: "America/Chicago")!
}

/// A calendar day in Minnesota (Central time).
struct DayKey: Hashable, Sendable, CustomStringConvertible {
    let year: Int, month: Int, day: Int

    static func today() -> DayKey { DayKey(date: Date()) }

    init(year: Int, month: Int, day: Int) { self.year = year; self.month = month; self.day = day }

    init(date: Date) {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = .central
        let c = cal.dateComponents([.year, .month, .day], from: date)
        self.init(year: c.year!, month: c.month!, day: c.day!)
    }

    init?(string: String) {
        let parts = string.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3, (1...12).contains(parts[1]), (1...31).contains(parts[2]) else { return nil }
        self.init(year: parts[0], month: parts[1], day: parts[2])
    }

    var description: String { String(format: "%04d-%02d-%02d", year, month, day) }

    /// Midnight Central on this day.
    var startDate: Date {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = .central
        return cal.date(from: DateComponents(year: year, month: month, day: day))!
    }
}

// MARK: - Raw parse results (before team enrichment)

struct RawTeam: Sendable, Equatable {
    let pageId: String?
    let name: String
}

struct RawGame: Sendable {
    let id: String
    let away: RawTeam
    let home: RawTeam
    let awayScore: Int?
    let homeScore: Int?
    let status: GameStatus
    let statusText: String
    let startTime: Date?
    let venue: String?
}

struct RawStandingTeam: Sendable {
    let pageId: String
    let teamInstanceId: String
    let name: String
    let abbreviation: String
    let logoURL: String?
    let wins: Int, losses: Int, ties: Int, points: Int, goalsFor: Int, goalsAgainst: Int
    let overall: String
}

struct RawConference: Sendable {
    let name: String
    let teams: [RawStandingTeam]
}

struct RawGameDetail: Sendable {
    let game: RawGame
    let awayAbbreviation: String?
    let homeAbbreviation: String?
    let awayColor: String?
    let homeColor: String?
    let awayLogo: String?
    let homeLogo: String?
    let periods: [PeriodLine]
    let shots: [PeriodLine]
    let awayShotsTotal: Int?
    let homeShotsTotal: Int?
    let scoring: [ScoringPlay]
    let penalties: [PenaltyPlay]
    let awayBox: TeamBox
    let homeBox: TeamBox
}

struct RawTeamScheduleGame: Sendable {
    let gameId: String
    let date: DayKey?
    let isHome: Bool
    let opponent: RawTeam
    let result: String?
    let teamScore: Int?
    let opponentScore: Int?
    let status: GameStatus
    let statusText: String
    let venue: String?
}

// MARK: - Parsers

enum SportsEngineParser {

    /// `https://www.legacy.hockey/page/show/9515810-chaska?subseason=...` → "9515810"
    static func pageId(fromHref href: String) -> String? {
        guard let r = href.range(of: #"/page/show/(\d+)"#, options: .regularExpression) else { return nil }
        return href[r].split(separator: "/").last.map(String.init)
    }

    static func clean(_ s: String) -> String {
        s.replacingOccurrences(of: "\u{00A0}", with: " ")
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func int(_ s: String) -> Int? { Int(clean(s)) }

    static func status(fromRowClass cls: String, label: String) -> GameStatus {
        let l = label.lowercased()
        if cls.contains("postponed") || l.contains("postponed") || l.contains("cancel") { return .postponed }
        if cls.contains("completed") || l.hasPrefix("final") { return .final }
        if cls.contains("in_progress") { return .live }
        return .scheduled
    }

    /// "6:00 PM CST" on a given day → Date.
    static func startTime(_ label: String, on day: DayKey) -> Date? {
        let pattern = #"(\d{1,2}):(\d{2})\s*([AP]M)"#
        guard let r = label.range(of: pattern, options: [.regularExpression, .caseInsensitive]) else { return nil }
        let m = String(label[r]).uppercased()
        let comps = m.replacingOccurrences(of: " ", with: "").replacingOccurrences(of: "AM", with: " AM").replacingOccurrences(of: "PM", with: " PM")
        let parts = comps.split(separator: " ")
        let hm = parts[0].split(separator: ":").compactMap { Int($0) }
        guard hm.count == 2 else { return nil }
        var hour = hm[0] % 12
        if parts.count > 1 && parts[1] == "PM" { hour += 12 }
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = .central
        return cal.date(from: DateComponents(year: day.year, month: day.month, day: day.day, hour: hour, minute: hm[1]))
    }

    // MARK: Scoreboard (day schedule)

    static func parseScoreboard(html: String, day: DayKey) throws -> [RawGame] {
        let doc = try SwiftSoup.parse(html)
        var games: [RawGame] = []
        for row in try doc.select("tr[id^=game_list_row_]").array() {
            let id = row.id().replacingOccurrences(of: "game_list_row_", with: "")
            let cls = try row.className()
            let cells = try row.children().array()
            guard cells.count >= 6 else { continue }

            func team(_ cell: Element) throws -> RawTeam? {
                guard let a = try cell.select("a.teamName").first() else { return nil }
                return RawTeam(pageId: pageId(fromHref: try a.attr("href")), name: clean(try a.text()))
            }
            guard let away = try team(cells[0]), let home = try team(cells[2]) else { continue }

            let statusCell = cells[5]
            let imgAlt = try statusCell.select("img").first()?.attr("alt") ?? ""
            let spanText = try statusCell.select("span").first()?.text() ?? ""
            let rawLabel = clean(imgAlt.isEmpty ? (spanText.isEmpty ? try statusCell.text() : spanText) : imgAlt)
            let status = status(fromRowClass: cls, label: rawLabel)

            let statusText: String
            switch status {
            case .final: statusText = prettyFinal(rawLabel)
            case .postponed: statusText = "Postponed"
            case .scheduled: statusText = rawLabel.replacingOccurrences(of: #"\s*C[SD]T$"#, with: "", options: .regularExpression)
            case .live: statusText = rawLabel.isEmpty ? "Live" : rawLabel
            }

            games.append(RawGame(
                id: id,
                away: away,
                home: home,
                awayScore: int(try cells[1].text()),
                homeScore: int(try cells[3].text()),
                status: status,
                statusText: statusText,
                startTime: status == .scheduled || status == .live ? startTime(rawLabel, on: day) : nil,
                venue: clean(try cells[4].text()).nilIfEmpty
            ))
        }
        return games
    }

    /// "FINAL" → "Final", "FINAL/OT" → "Final/OT"
    static func prettyFinal(_ s: String) -> String {
        let up = s.uppercased()
        if up.contains("SO") { return "Final/SO" }
        if let r = up.range(of: #"(\d?)OT"#, options: .regularExpression) { return "Final/\(up[r])" }
        return "Final"
    }

    // MARK: Game detail (box score)

    static func parseGame(html: String, id: String) throws -> RawGameDetail {
        let doc = try SwiftSoup.parse(html)

        let header = try doc.select("div.game-header").first()
        let teamLinks = try header?.select("a.team-name").array() ?? []
        let away = RawTeam(pageId: teamLinks.first.flatMap { try? pageId(fromHref: $0.attr("href")) },
                           name: clean(try teamLinks.first?.text() ?? "Away"))
        let home = RawTeam(pageId: teamLinks.dropFirst().first.flatMap { try? pageId(fromHref: $0.attr("href")) },
                           name: clean(try teamLinks.dropFirst().first?.text() ?? "Home"))
        let awayAbbr = try header?.select("a.team-crest.away .team-abbrev").first()?.text()
        let homeAbbr = try header?.select("a.team-crest.home .team-abbrev").first()?.text()
        let awayScore = int(try header?.select(".scores .away").first()?.text() ?? "")
        let homeScore = int(try header?.select(".scores .home").first()?.text() ?? "")
        let centerStatus = clean(try header?.select(".game-header-center .status").first()?.text() ?? "")
        let barStatus = clean(try doc.select("ul.game_info_bar_v2 li.status").first()?.text() ?? "")
        let venue = clean(try doc.select("ul.game_info_bar_v2 li.location").first()?.text() ?? "").nilIfEmpty
        let dateText = clean(try doc.select("ul.game_info_bar_v2 li.date").first()?.text() ?? "")
        let day = parseLongDate(dateText)

        let label = centerStatus.isEmpty ? barStatus : centerStatus
        let status: GameStatus = {
            let l = (label + " " + barStatus).lowercased()
            if l.contains("postponed") || l.contains("cancel") { return .postponed }
            if l.contains("final") { return .final }
            if awayScore != nil || homeScore != nil || l.contains("period") || l.contains("intermission")
                || l.range(of: #"\d{1,2}:\d{2}(?!\s*[ap]m)"#, options: [.regularExpression, .caseInsensitive]) != nil {
                return .live
            }
            return .scheduled
        }()
        let statusText: String = {
            switch status {
            case .final: return prettyFinal(label)
            case .postponed: return "Postponed"
            case .live: return label.isEmpty ? "Live" : label
            case .scheduled: return label.replacingOccurrences(of: #"\s*C[SD]T$"#, with: "", options: .regularExpression)
            }
        }()

        // Line score: first table.line_score_v2 inside the scoreboard.
        var periods: [PeriodLine] = []
        if let table = try doc.select("#GameShowScoreboardSimple table.line_score_v2").first() {
            periods = try parsePeriodTable(table)
        }

        // Shots / power plays live in the "Game Totals" tables (headers SCORING, POWER PLAYS, SHOTS).
        var shots: [PeriodLine] = []
        var awayPP: String?, homePP: String?
        for table in try doc.select("table.line_score_v2").array() {
            let head = clean(try table.select("thead th.team").first()?.text() ?? "").uppercased()
            if head == "SHOTS" {
                shots = try parsePeriodTable(table)
            } else if head == "POWER PLAYS" {
                let rows = try table.select("tbody tr").array()
                awayPP = try rows.first?.select("td").last()?.text()
                homePP = try rows.dropFirst().first?.select("td").last()?.text()
            }
        }
        let awayShotsTotal = shots.first(where: { $0.label == "T" })?.away
        let homeShotsTotal = shots.first(where: { $0.label == "T" })?.home
        shots.removeAll { $0.label == "T" }
        periods.removeAll { $0.label == "T" }

        // Scoring + penalty summaries share the ul.scoring_summary markup; the preceding <h3> tells which.
        var scoring: [ScoringPlay] = []
        var penalties: [PenaltyPlay] = []
        for h3 in try doc.select("h3").array() {
            let title = clean(try h3.text())
            guard title == "Scoring Summary" || title == "Penalty Summary",
                  let list = try h3.nextElementSibling(), list.hasClass("scoring_summary") else { continue }
            var period = "1st"
            for li in try list.children().array() {
                if li.hasClass("interval_row") {
                    period = clean(try li.select("li span").first()?.text() ?? period)
                    continue
                }
                guard li.hasClass("scoring_info") else { continue }
                let clock = clean(try li.select("li.game_clock").first()?.text() ?? "")
                let teamName = clean(try li.select("li.team_name").first()?.text() ?? "")
                let details = clean(try li.select("li.play_details").first()?.text() ?? "")
                // Scoreless periods get a "NO SCORE" filler row with no team.
                if teamName.isEmpty { continue }
                let isHome = teamName == home.name
                if title == "Scoring Summary" {
                    let scores = try li.select("li.team_score").array().compactMap { int(try $0.text()) }
                    scoring.append(parseGoal(details: details, period: period, clock: clock, teamName: teamName,
                                             isHome: isHome, awayScore: scores.first ?? 0, homeScore: scores.last ?? 0))
                } else {
                    penalties.append(PenaltyPlay(period: period, clock: clock, teamName: teamName, isHome: isHome,
                                                 description: details))
                }
            }
        }

        // Skater + goalie tables, with team colors from the headline border.
        var skaters: [[SkaterLine]] = []
        var goalies: [[GoalieLine]] = []
        var colors: [String] = []
        var logos: [String] = []
        for headline in try doc.select("h3.teamHeadline").array() {
            let title = clean(try headline.text())
            let style = try headline.attr("style")
            if let r = style.range(of: #"#[0-9A-Fa-f]{6}"#, options: .regularExpression), colors.count < 2 {
                colors.append(String(style[r]).uppercased())
            }
            if let logoStyle = try headline.select("a.teamLogo-tiny").first()?.attr("style"),
               let r = logoStyle.range(of: #"url\(([^)]+)\)"#, options: .regularExpression), logos.count < 2 {
                let url = String(logoStyle[r]).dropFirst(4).dropLast()
                logos.append(String(url).replacingOccurrences(of: "_tiny.", with: "_large_square."))
            }
            guard let table = try headline.nextElementSibling(), table.tagName() == "table" else { continue }
            let rows = try table.select("tbody tr").array()
            if title.hasSuffix("Goalies") {
                goalies.append(try rows.map { r in
                    let td = try r.select("td").array().map { clean(try $0.text()) }
                    return GoalieLine(number: td[safe: 0] ?? "", name: td[safe: 1] ?? "", minutes: td[safe: 2] ?? "",
                                      shotsAgainst: td[safe: 3].flatMap(Int.init), goalsAgainst: td[safe: 4].flatMap(Int.init),
                                      saves: td[safe: 5].flatMap(Int.init), savePct: td[safe: 6])
                })
            } else if title.hasSuffix("Skaters") {
                skaters.append(try rows.map { r in
                    let td = try r.select("td").array().map { clean(try $0.text()) }
                    return SkaterLine(number: td[safe: 0] ?? "", name: td[safe: 1] ?? "",
                                      goals: td[safe: 2].flatMap(Int.init) ?? 0, assists: td[safe: 3].flatMap(Int.init) ?? 0,
                                      points: td[safe: 4].flatMap(Int.init) ?? 0, shots: td[safe: 5].flatMap(Int.init),
                                      pim: td[safe: 6].flatMap(Int.init))
                })
            }
        }

        // Live games are only labeled "In Progress"; say which period when the box score tells us.
        let progress = status == .live && GameAlertTracker.period(in: statusText) == nil
            && !statusText.lowercased().contains("intermission")
            ? GameProgress(awayGoalies: goalies[safe: 0] ?? [], homeGoalies: goalies[safe: 1] ?? [], shots: shots, goals: periods)
            : nil

        let game = RawGame(id: id, away: away, home: home, awayScore: awayScore, homeScore: homeScore,
                           status: status, statusText: progress?.text ?? statusText,
                           startTime: day.flatMap { startTime(barStatus, on: $0) }, venue: venue)

        return RawGameDetail(
            game: game,
            awayAbbreviation: awayAbbr.map(clean), homeAbbreviation: homeAbbr.map(clean),
            awayColor: colors[safe: 0], homeColor: colors[safe: 1],
            awayLogo: logos[safe: 0], homeLogo: logos[safe: 1],
            periods: periods, shots: shots,
            awayShotsTotal: awayShotsTotal, homeShotsTotal: homeShotsTotal,
            scoring: scoring, penalties: penalties,
            awayBox: TeamBox(powerPlay: awayPP.map(clean), skaters: skaters[safe: 0] ?? [], goalies: goalies[safe: 0] ?? []),
            homeBox: TeamBox(powerPlay: homePP.map(clean), skaters: skaters[safe: 1] ?? [], goalies: goalies[safe: 1] ?? [])
        )
    }

    static func parsePeriodTable(_ table: Element) throws -> [PeriodLine] {
        let labels = try table.select("thead th").array().dropFirst().map { clean(try $0.text()) }
        let rows = try table.select("tbody tr").array()
        guard rows.count >= 2 else { return [] }
        let away = try rows[0].select("td").array().dropFirst().map { int(try $0.text()) }
        let home = try rows[1].select("td").array().dropFirst().map { int(try $0.text()) }
        return labels.enumerated().map { i, label in
            PeriodLine(label: label, away: away[safe: i] ?? nil, home: home[safe: i] ?? nil)
        }
    }

    /// "#21 Bennett Breuer (power play) (#81 Henry Feltmann , #5 Tommy Trebil ) (empty net)"
    static func parseGoal(details: String, period: String, clock: String, teamName: String,
                          isHome: Bool, awayScore: Int, homeScore: Int) -> ScoringPlay {
        var groups: [String] = []
        var scorer = details
        if let firstParen = details.firstIndex(of: "(") {
            scorer = clean(String(details[..<firstParen]))
            let rest = String(details[firstParen...])
            let regex = try! NSRegularExpression(pattern: #"\(([^)]*)\)"#)
            let ns = rest as NSString
            groups = regex.matches(in: rest, range: NSRange(location: 0, length: ns.length)).map {
                clean(ns.substring(with: $0.range(at: 1)))
            }
        }
        var strength: String?
        var emptyNet = false
        var assists: [String] = []
        for g in groups {
            let l = g.lowercased()
            if l.contains("empty net") { emptyNet = true }
            else if l.contains("strength") || l.contains("power play") || l.contains("short") { strength = l }
            else if g.hasPrefix("#") {
                assists = g.split(separator: ",").map { clean(String($0)) }.filter { !$0.isEmpty }
            }
        }
        return ScoringPlay(period: period, clock: clock, teamName: teamName, isHome: isHome, scorer: scorer,
                           assists: assists, strength: strength, emptyNet: emptyNet,
                           awayScore: awayScore, homeScore: homeScore)
    }

    /// "Wed, Dec 09, 2026" → DayKey
    static func parseLongDate(_ s: String) -> DayKey? {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = .central
        f.dateFormat = "EEE, MMM dd, yyyy"
        return f.date(from: s).map(DayKey.init(date:))
    }

    // MARK: Standings

    static func parseStandings(html: String) throws -> [RawConference] {
        let doc = try SwiftSoup.parse(html)
        var conferences: [RawConference] = []
        for li in try doc.select("li[id^=li_node_]").array() {
            guard let table = try li.select("> table.statTable").first() else { continue }
            let name = clean(try li.select("> div.sportTableLabel h4.teamName a").first()?.text() ?? "")
            var teams: [RawStandingTeam] = []
            for row in try table.select("tbody tr[id^=standing_]").array() {
                // id='standing_10568285_963021' → team instance 10568285
                let instance = row.id().split(separator: "_").dropFirst().first.map(String.init) ?? ""
                let expanded = try row.select("td.name.expandedView").first()
                let condensed = try row.select("td.name.condensedView").first()
                guard let nameLink = try expanded?.select("a.teamName").first() else { continue }
                let pid = pageId(fromHref: try nameLink.attr("href")) ?? ""
                let logoStyle = try expanded?.select("a[class^=teamLogo]").first()?.attr("style") ?? ""
                var logo: String?
                if let r = logoStyle.range(of: #"url\(([^)]+)\)"#, options: .regularExpression) {
                    logo = String(String(logoStyle[r]).dropFirst(4).dropLast())
                        .replacingOccurrences(of: "_small.", with: "_large_square.")
                }
                let nums = try row.select("> td").array()
                    .filter { !$0.hasClass("name") }
                    .map { clean(try $0.text()) }
                teams.append(RawStandingTeam(
                    pageId: pid, teamInstanceId: instance,
                    name: clean(try nameLink.text()),
                    abbreviation: clean(try condensed?.select("a.teamName").first()?.text() ?? ""),
                    logoURL: logo,
                    wins: Int(nums[safe: 0] ?? "") ?? 0, losses: Int(nums[safe: 1] ?? "") ?? 0,
                    ties: Int(nums[safe: 2] ?? "") ?? 0, points: Int(nums[safe: 3] ?? "") ?? 0,
                    goalsFor: Int(nums[safe: 4] ?? "") ?? 0, goalsAgainst: Int(nums[safe: 5] ?? "") ?? 0,
                    overall: nums[safe: 6] ?? ""
                ))
            }
            if !teams.isEmpty { conferences.append(RawConference(name: name, teams: teams)) }
        }
        return conferences
    }

    // MARK: Team schedule

    static func parseTeamSchedule(html: String, seasonStartYear: Int) throws -> [RawTeamScheduleGame] {
        let doc = try SwiftSoup.parse(html)
        var out: [RawTeamScheduleGame] = []
        for row in try doc.select("tr[id^=game_list_row_]").array() {
            let id = row.id().replacingOccurrences(of: "game_list_row_", with: "")
            let cls = try row.className()
            let cells = try row.children().array()
            guard cells.count >= 5 else { continue }
            let dateText = clean(try cells[0].text())          // "Fri Nov 27"
            let result = clean(try cells[1].select(".scheduleListResult").first()?.text() ?? "").nilIfEmpty
            let scoreText = clean(try cells[1].select(".scheduleListScore").first()?.text() ?? "")
            let scoreParts = scoreText.split(separator: "-").compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }
            let teamCell = cells[2]
            let isAway = clean(try teamCell.text()).hasPrefix("@")
            guard let a = try teamCell.select("a.teamName").first() else { continue }
            let opponent = RawTeam(pageId: pageId(fromHref: try a.attr("href")), name: clean(try a.text()))
            let statusCell = cells[cells.count - 1]
            let imgAlt = try statusCell.select("img").first()?.attr("alt") ?? ""
            let spanText = try statusCell.select("span").first()?.text() ?? ""
            let label = clean(imgAlt.isEmpty ? spanText : imgAlt)
            let status = status(fromRowClass: cls, label: label)
            let statusText: String = {
                switch status {
                case .final: return prettyFinal(label)
                case .postponed: return "Postponed"
                default: return label.replacingOccurrences(of: #"\s*C[SD]T$"#, with: "", options: .regularExpression)
                }
            }()
            out.append(RawTeamScheduleGame(
                gameId: id,
                date: parseShortDate(dateText, seasonStartYear: seasonStartYear),
                isHome: !isAway,
                opponent: opponent,
                result: status == .final ? result : nil,
                teamScore: scoreParts.count == 2 ? scoreParts[0] : nil,
                opponentScore: scoreParts.count == 2 ? scoreParts[1] : nil,
                status: status,
                statusText: statusText,
                venue: clean(try cells[3].text()).nilIfEmpty
            ))
        }
        return out
    }

    /// "Fri Nov 27" → DayKey using the season's year split (Aug–Dec = start year).
    static func parseShortDate(_ s: String, seasonStartYear: Int) -> DayKey? {
        let parts = s.split(separator: " ")
        guard parts.count >= 3, let day = Int(parts[2]) else { return nil }
        let months = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]
        guard let mi = months.firstIndex(of: String(parts[1].prefix(3))) else { return nil }
        let month = mi + 1
        return DayKey(year: month >= 8 ? seasonStartYear : seasonStartYear + 1, month: month, day: day)
    }
}

extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}

extension Array {
    subscript(safe i: Int) -> Element? { indices.contains(i) ? self[i] : nil }
}
