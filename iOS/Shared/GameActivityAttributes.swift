import ActivityKit
import Foundation

/// Game state shared by the app, the API, and the Live Activity.
/// Raw values match the server's `GameStatus`.
enum GameStatus: String, Codable, Hashable, Sendable {
    case scheduled
    case live
    case final
    case postponed
}

/// Live Activity for one game. The server sends `ContentState` in APNs `content-state`,
/// and the full attributes for push-to-start (`attributes-type: "GameActivityAttributes"`),
/// so the property names here must match `GameActivityContentState` /
/// `GameActivityAttributesPayload` in `Sources/HockeyScoresAPI/V1/V1Models.swift`.
struct GameActivityAttributes: ActivityAttributes, Sendable {
    struct ContentState: Codable, Hashable, Sendable {
        var awayScore: Int
        var homeScore: Int
        var status: GameStatus
        var statusText: String
        var lastEvent: String?
        var awayShots: Int?
        var homeShots: Int?
    }

    var gameId: String
    var awayName: String
    var homeName: String
    var awayAbbreviation: String
    var homeAbbreviation: String
    var awayColor: String
    var homeColor: String
    var venue: String?
    /// Key into `TeamLogoStore`. Optional: older servers don't send them.
    var awayLogoURL: String?
    var homeLogoURL: String?
}

extension GameActivityAttributes {
    var deepLink: URL { URL(string: "barnburner://game/\(gameId)")! }
}
