import Foundation

// Mirrors Sources/HockeyScoresAPI/V1/V1Models.swift. Optional fields may be omitted by the server.

struct TeamRef: Codable, Hashable, Sendable {
    let id: String?
    let name: String
    let abbreviation: String
    let logoURL: String?
    let color: String?

    var logo: URL? { logoURL.flatMap(URL.init(string:)) }
}

struct GameSummary: Codable, Hashable, Identifiable, Sendable {
    let id: String
    let date: String
    let startTime: Date?
    let status: GameStatus
    let statusText: String
    let away: TeamRef
    let home: TeamRef
    let awayScore: Int?
    let homeScore: Int?
    let venue: String?

    func involves(_ teamIds: Set<String>) -> Bool {
        [away.id, home.id].contains { $0.map(teamIds.contains) ?? false }
    }
}

struct Scoreboard: Codable, Sendable {
    let date: String
    let games: [GameSummary]
    let updatedAt: Date
}

struct PeriodLine: Codable, Hashable, Sendable {
    let label: String
    let away: Int?
    let home: Int?
}

struct ScoringPlay: Codable, Hashable, Sendable {
    let period: String
    let clock: String
    let teamName: String
    let isHome: Bool
    let scorer: String
    let assists: [String]
    let strength: String?
    let emptyNet: Bool
    let awayScore: Int
    let homeScore: Int
}

struct PenaltyPlay: Codable, Hashable, Sendable {
    let period: String
    let clock: String
    let teamName: String
    let isHome: Bool
    let description: String
}

struct GoalieLine: Codable, Hashable, Sendable {
    let number: String
    let name: String
    let minutes: String
    let shotsAgainst: Int?
    let goalsAgainst: Int?
    let saves: Int?
    let savePct: String?
}

struct SkaterLine: Codable, Hashable, Sendable {
    let number: String
    let name: String
    let goals: Int
    let assists: Int
    let points: Int
    let shots: Int?
    let pim: Int?
}

struct TeamBox: Codable, Hashable, Sendable {
    let powerPlay: String?
    let skaters: [SkaterLine]
    let goalies: [GoalieLine]
}

struct GameDetail: Codable, Sendable {
    let summary: GameSummary
    let periods: [PeriodLine]
    let shots: [PeriodLine]
    let awayShotsTotal: Int?
    let homeShotsTotal: Int?
    let scoring: [ScoringPlay]
    let penalties: [PenaltyPlay]
    let awayBox: TeamBox
    let homeBox: TeamBox
    let sourceURL: String
    let updatedAt: Date
}

struct StandingRow: Codable, Hashable, Sendable {
    let team: TeamRef
    let wins: Int
    let losses: Int
    let ties: Int
    let points: Int
    let goalsFor: Int
    let goalsAgainst: Int
    let overall: String
}

struct Conference: Codable, Hashable, Identifiable, Sendable {
    let name: String
    let rows: [StandingRow]
    var id: String { name }
}

struct Standings: Codable, Sendable {
    let season: String
    let conferences: [Conference]
    let updatedAt: Date
}

struct TeamInfo: Codable, Hashable, Identifiable, Sendable {
    let team: TeamRef
    let conference: String?
    let section: String?
    let classification: String?
    let record: String?
    let ftpURL: String?
    var id: String { team.id ?? team.name }
}

struct TeamScheduleGame: Codable, Hashable, Identifiable, Sendable {
    let gameId: String
    let date: String
    let isHome: Bool
    let opponent: TeamRef
    let result: String?
    let teamScore: Int?
    let opponentScore: Int?
    let status: GameStatus
    let statusText: String
    let venue: String?
    var id: String { gameId }
}

struct TeamDetail: Codable, Sendable {
    let info: TeamInfo
    let schedule: [TeamScheduleGame]
    let news: [NewsArticle]
}

struct NewsArticle: Codable, Hashable, Identifiable, Sendable {
    let id: String              // "<sourceId>-<post id>"
    let title: String
    let excerpt: String
    let url: String
    let imageURL: String?
    let publishedAt: Date
    let categories: [String]
    let source: String          // "Follow The Puck", "Let's Play Hockey"
    let sourceId: String        // "ftp", "lph"
}

struct DeviceRegistration: Codable, Sendable {
    let installationId: String
    let deviceToken: String?
    let pushToStartToken: String?
    let favoriteTeamIds: [String]
    let goalAlerts: Bool
    let finalAlerts: Bool
    let autoStartLiveActivities: Bool
    let puckDropAlerts: Bool
    let closeGameAlerts: Bool
    let overtimeAlerts: Bool
    var pushEnvironment = PushEnvironment.current
}

struct LiveActivityRegistration: Codable, Sendable {
    let gameId: String
    let pushToken: String
    var pushEnvironment = PushEnvironment.current
}

// MARK: - Date helpers (Minnesota time)

extension TimeZone {
    static let central = TimeZone(identifier: "America/Chicago")!
}

enum DayFormat {
    private static let key: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = .central
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    static func key(_ date: Date) -> String { key.string(from: date) }
    static func date(_ key: String) -> Date? { self.key.date(from: key) }

    static var centralCalendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = .central
        return c
    }
}
