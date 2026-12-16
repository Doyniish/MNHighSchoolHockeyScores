import Foundation

/// A push alert for followers of a game.
struct GameAlert: Equatable, Sendable {
    enum Kind: String, Sendable {
        case puckDrop, goal, closeGame, overtime, final

        /// Sent at most once per game, even if the server restarts mid-game.
        var isOncePerGame: Bool { self == .puckDrop || self == .closeGame || self == .overtime }
    }

    let kind: Kind
    let title: String
    let body: String
}

/// Decides which alerts a game has earned each time the poller looks at it. One per game; no I/O.
struct GameAlertTracker: Sendable {
    /// How long to wait for SportsEngine to list the scorer before sending a goal alert without one.
    static let scorerGrace: TimeInterval = 120
    /// Varsity periods are 17 minutes; "close game" starts with 5 left.
    static let lateInThird = 12 * 60
    /// Roughly how long 12 minutes of game time takes. Scorekeepers type clock times in by hand,
    /// so a game can go a long stretch without any clock to read.
    static let lateInThirdRealTime: TimeInterval = 20 * 60

    private var announced: (away: Int, home: Int)?
    private var goalPendingSince: Date?
    private var thirdSeenAt: Date?
    private var lastClock: (period: Int, seconds: Int)?
    /// Unknown until we've seen the clock move within a period.
    private var clockCountsDown: Bool?
    private var sent: Set<GameAlert.Kind> = []

    mutating func alerts(for game: GameDetail, now: Date) -> [GameAlert] {
        let s = game.summary
        let away = s.awayScore ?? 0, home = s.homeScore ?? 0
        let scoreLine = "\(s.away.name) \(away), \(s.home.name) \(home)"
        let isFirstLook = announced == nil
        var out: [GameAlert] = []

        if let body = goalBody(game, away: away, home: home, now: now) {
            out.append(GameAlert(kind: .goal, title: "GOAL — \(scoreLine)", body: body))
        }

        if s.status == .final {
            // If the game was already over when we first saw it, nobody needs to hear about it now.
            if sent.insert(.final).inserted, !isFirstLook {
                out.append(GameAlert(kind: .final, title: s.statusText, body: scoreLine))
            }
            return out
        }
        guard s.status == .live else { return out }

        let period = Self.currentPeriod(game)
        let progress = GameProgress(game)
        let regulationOver = progress.map { $0.period == 3 && $0.isOver } ?? false
        if (period ?? 1) == 1, away + home == 0, sent.insert(.puckDrop).inserted {
            out.append(GameAlert(kind: .puckDrop, title: "\(s.away.name) at \(s.home.name)", body: "Puck drop!"))
        }
        if !regulationOver, isLateInThird(game, period: period, progress: progress, now: now), abs(away - home) <= 1, sent.insert(.closeGame).inserted {
            out.append(GameAlert(kind: .closeGame, title: "CLOSE GAME — \(scoreLine)",
                                 body: away == home ? "Tied late in the 3rd period" : "One-goal game late in the 3rd period"))
        }
        if period == 4 || regulationOver, away == home, sent.insert(.overtime).inserted {
            out.append(GameAlert(kind: .overtime, title: "OVERTIME — \(scoreLine)", body: "Headed to overtime."))
        }
        return out
    }

    // MARK: Goals

    /// "DEL goal · Bode McConnell (3rd 4:19)"
    static func describe(_ g: ScoringPlay, in s: GameSummary) -> String {
        let abbr = g.isHome ? s.home.abbreviation : s.away.abbreviation
        let scorer = g.scorer.replacingOccurrences(of: #"^#\d+\s*"#, with: "", options: .regularExpression)
        return "\(abbr) goal · \(scorer) (\(g.period) \(g.clock))"
    }

    /// Alert text once a score change is ready to announce. The score often updates before the scoring
    /// list, so hold the alert until the list catches up, the wait runs out, or the game ends.
    private mutating func goalBody(_ game: GameDetail, away: Int, home: Int, now: Date) -> String? {
        guard let before = announced, away + home > before.away + before.home else {
            announced = (away, home)  // first look, no change, or a corrected score
            goalPendingSince = nil
            return nil
        }
        let s = game.summary
        if let play = game.scoring.last, play.awayScore == away, play.homeScore == home {
            announced = (away, home)
            goalPendingSince = nil
            return Self.describe(play, in: s)
        }
        let since = goalPendingSince ?? now
        goalPendingSince = since
        guard s.status == .final || now.timeIntervalSince(since) >= Self.scorerGrace else { return nil }
        announced = (away, home)
        goalPendingSince = nil
        // A shootout adds a goal to the score that nobody scored; the final alert covers it.
        if s.status == .final, s.statusText.hasSuffix("/SO") { return nil }
        if away > before.away, home > before.home { return "Both teams scored" }
        return "\(away > before.away ? s.away.abbreviation : s.home.abbreviation) goal"
    }

    // MARK: Periods and clock

    /// 1–3, or 4 for overtime. Nil if the text doesn't say.
    static func period(in text: String) -> Int? {
        let patterns = [(4, #"\b\d?OT\d?\b|overtime"#), (3, #"\b3rd\b|third"#), (2, #"\b2nd\b|second"#), (1, #"\b1st\b|first"#)]
        // Overtime first, so "1st Overtime" isn't read as the 1st period.
        return patterns.first { text.range(of: $0.1, options: [.regularExpression, .caseInsensitive]) != nil }?.0
    }

    /// "3rd 16:02" → 962
    static func clock(in text: String) -> Int? {
        guard let r = text.range(of: #"\b\d{1,2}:\d{2}\b"#, options: .regularExpression) else { return nil }
        let parts = text[r].split(separator: ":").compactMap { Int($0) }
        return parts.count == 2 ? parts[0] * 60 + parts[1] : nil
    }

    /// The latest period mentioned anywhere on the page, since any one of these can lag.
    static func currentPeriod(_ game: GameDetail) -> Int? {
        // The line score always has columns 1–3, but only gains an "OT1" column once overtime is reached.
        let overtime = game.periods.contains { period(in: $0.label) == 4 } ? 4 : nil
        let texts = [game.summary.statusText] + game.scoring.map(\.period) + game.penalties.map(\.period)
        return (texts.map(period(in:)) + [overtime, GameProgress(game)?.period]).compactMap { $0 }.max()
    }

    private mutating func isLateInThird(_ game: GameDetail, period: Int?, progress: GameProgress?, now: Date) -> Bool {
        let text = game.summary.statusText
        let shown = Self.period(in: text).flatMap { p in Self.clock(in: text).map { (period: p, seconds: $0) } }
        if let shown {
            if let last = lastClock, last.period == shown.period, last.seconds != shown.seconds {
                clockCountsDown = shown.seconds < last.seconds
            }
            lastClock = shown
        }
        guard period == 3,
              text.range(of: #"\bend\b|intermission"#, options: [.regularExpression, .caseInsensitive]) == nil
        else { return false }
        let since = thirdSeenAt ?? now
        thirdSeenAt = since

        // Goal and penalty times are always time elapsed.
        let plays = game.scoring.map { ($0.period, $0.clock) } + game.penalties.map { ($0.period, $0.clock) }
        var elapsed = plays.filter { Self.period(in: $0.0) == 3 }.compactMap { Self.clock(in: $0.1) }
        if let progress, progress.period == 3 { elapsed.append(progress.seconds) }
        if let shown, shown.period == 3, let clockCountsDown {
            elapsed.append(clockCountsDown ? 17 * 60 - shown.seconds : shown.seconds)
        }
        return (elapsed.max() ?? 0) >= Self.lateInThird || now.timeIntervalSince(since) >= Self.lateInThirdRealTime
    }
}

extension DeviceRegistration {
    func wants(_ kind: GameAlert.Kind) -> Bool {
        switch kind {
        case .goal: goalAlerts ?? true
        case .final: finalAlerts ?? true
        // Off for app versions that predate these, since they have no switch to turn them off.
        case .puckDrop: puckDropAlerts ?? false
        case .closeGame: closeGameAlerts ?? false
        case .overtime: overtimeAlerts ?? false
        }
    }
}
