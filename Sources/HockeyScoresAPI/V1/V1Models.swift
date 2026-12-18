import Vapor

// MARK: - v1 API models
//
// These are the JSON shapes the iOS app consumes. Keep them in sync with
// `iOS/Shared/APIModels.swift`.

enum GameStatus: String, Content, Sendable {
    case scheduled
    case live
    case final
    case postponed
}

struct TeamRef: Content, Sendable, Equatable {
    /// SportsEngine team page id (stable across the season). May be nil for out-of-state opponents.
    let id: String?
    let name: String
    let abbreviation: String
    let logoURL: String?
    /// Primary color as hex ("#8A171B"), when known.
    let color: String?
}

struct GameSummary: Content, Sendable, Equatable {
    let id: String
    let date: String              // YYYY-MM-DD (Central)
    let startTime: Date?          // nil when unknown
    let status: GameStatus
    let statusText: String        // "7:00 PM", "Final", "Final/OT", "2nd 10:32", "Postponed"
    let away: TeamRef
    let home: TeamRef
    let awayScore: Int?
    let homeScore: Int?
    let venue: String?
}

struct Scoreboard: Content, Sendable {
    let date: String
    let games: [GameSummary]
    let updatedAt: Date
}

struct PeriodLine: Content, Sendable {
    let label: String             // "1", "2", "3", "OT"
    let away: Int?
    let home: Int?
}

struct ScoringPlay: Content, Sendable {
    let period: String            // "1st", "2nd", "3rd", "OT"
    let clock: String             // time elapsed in period, e.g. "15:35"
    let teamName: String
    let isHome: Bool
    let scorer: String            // "#21 Bennett Breuer"
    let assists: [String]
    let strength: String?         // "power play", "even strength", "short handed"
    let emptyNet: Bool
    let awayScore: Int
    let homeScore: Int
}

struct PenaltyPlay: Content, Sendable {
    let period: String
    let clock: String
    let teamName: String
    let isHome: Bool
    let description: String       // "#11 Parker Staal Tripping - Minor (2:00)"
}

struct GoalieLine: Content, Sendable {
    let number: String
    let name: String
    let minutes: String
    let shotsAgainst: Int?
    let goalsAgainst: Int?
    let saves: Int?
    let savePct: String?
}

struct SkaterLine: Content, Sendable {
    let number: String
    let name: String
    let goals: Int
    let assists: Int
    let points: Int
    let shots: Int?
    let pim: Int?
}

struct TeamBox: Content, Sendable {
    let powerPlay: String?        // "1 for 4 (25.0%)"
    let skaters: [SkaterLine]
    let goalies: [GoalieLine]
}

struct GameDetail: Content, Sendable {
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

struct StandingRow: Content, Sendable {
    let team: TeamRef
    let wins: Int
    let losses: Int
    let ties: Int
    let points: Int
    let goalsFor: Int
    let goalsAgainst: Int
    let overall: String           // "4-1-0"
}

struct Conference: Content, Sendable {
    let name: String
    let rows: [StandingRow]
}

struct Standings: Content, Sendable {
    let season: String
    let conferences: [Conference]
    let updatedAt: Date
}

struct TeamInfo: Content, Sendable {
    let team: TeamRef
    let conference: String?
    let section: String?          // "Section 6AA"
    let classification: String?   // "A" or "AA"
    let record: String?           // overall "3-2-0"
    let ftpURL: String?
}

struct TeamScheduleGame: Content, Sendable {
    let gameId: String
    let date: String              // YYYY-MM-DD
    let isHome: Bool
    let opponent: TeamRef
    let result: String?           // "W", "L", "T"
    let teamScore: Int?
    let opponentScore: Int?
    let status: GameStatus
    let statusText: String
    let venue: String?
}

struct TeamDetail: Content, Sendable {
    let info: TeamInfo
    let schedule: [TeamScheduleGame]
    let news: [NewsArticle]
}

struct NewsArticle: Content, Sendable {
    let id: String                // "<sourceId>-<post id>", unique across sources
    let title: String
    let excerpt: String
    let url: String
    let imageURL: String?
    let publishedAt: Date
    let categories: [String]
    let source: String            // display name: "Follow The Puck", "Let's Play Hockey"
    let sourceId: String          // "ftp", "lph"

    init(id: Int, title: String, excerpt: String, url: String, imageURL: String?, publishedAt: Date,
         categories: [String], source: String, sourceId: String) {
        self.id = "\(sourceId)-\(id)"
        self.title = title
        self.excerpt = excerpt
        self.url = url
        self.imageURL = imageURL
        self.publishedAt = publishedAt
        self.categories = categories
        self.source = source
        self.sourceId = sourceId
    }
}

struct NewsSourceInfo: Content, Sendable {
    let id: String
    let name: String
    let url: String
}

// MARK: - Live Activity payloads (shared with the iOS widget extension)

/// Must match `GameActivityAttributes.ContentState` in the iOS app.
struct GameActivityContentState: Content, Sendable, Equatable {
    let awayScore: Int
    let homeScore: Int
    let status: GameStatus
    let statusText: String
    let lastEvent: String?
    let awayShots: Int?
    let homeShots: Int?
}

/// Must match `GameActivityAttributes` in the iOS app (used for push-to-start).
struct GameActivityAttributesPayload: Content, Sendable {
    let gameId: String
    let awayName: String
    let homeName: String
    let awayAbbreviation: String
    let homeAbbreviation: String
    let awayColor: String
    let homeColor: String
    let venue: String?
    let awayLogoURL: String?
    let homeLogoURL: String?
}

// MARK: - Device registration

/// Which Apple push service a token belongs to. Builds run from Xcode use development; TestFlight and
/// App Store builds use production. Each service rejects the other's tokens.
enum PushEnvironment: String, Codable, Sendable {
    case development, production
}

struct DeviceRegistration: Content, Sendable, Codable {
    /// Random per-install id generated by the app (stable across launches).
    let installationId: String
    /// APNs device token (hex) for regular alerts.
    var deviceToken: String?
    /// ActivityKit push-to-start token (hex), iOS 17.2+.
    var pushToStartToken: String?
    let favoriteTeamIds: [String]
    let goalAlerts: Bool?
    let finalAlerts: Bool?
    let autoStartLiveActivities: Bool?
    var puckDropAlerts: Bool?
    var closeGameAlerts: Bool?
    var overtimeAlerts: Bool?
    /// Nil from older app versions; the server's `APNS_ENV` applies.
    var pushEnvironment: PushEnvironment?
}

struct LiveActivityRegistration: Content, Sendable {
    let gameId: String
    /// Per-activity push token (hex) from `Activity.pushTokenUpdates`.
    let pushToken: String
    var pushEnvironment: PushEnvironment?
}
