import Foundation

/// How far along a live game is.
///
/// SportsEngine labels every live game "In Progress", with no period or clock. The box score gives it away:
/// a team's goalie minutes add up to the game time of the latest recorded event, and stop on the period's
/// final second when it ends (17:00, 34:00, 51:00).
struct GameProgress: Equatable, Sendable {
    /// Varsity periods are 17 minutes.
    static let periodLength = 17 * 60

    /// 1–3, or 4 for overtime.
    let period: Int
    /// Time elapsed in the period as of the latest recorded event. The real clock is at or past this.
    let seconds: Int
    /// The period is over and nothing from the next one has been recorded.
    let isOver: Bool

    /// Nil until the scorekeeper records something.
    init?(awayGoalies: [GoalieLine], homeGoalies: [GoalieLine], shots: [PeriodLine], goals: [PeriodLine]) {
        // A team that pulls its goalie falls behind the clock, so trust whichever team has more.
        let elapsed = max(Self.totalSeconds(awayGoalies), Self.totalSeconds(homeGoalies))
        var period = 0, seconds = 0
        if elapsed > 0 {
            period = min((elapsed - 1) / Self.periodLength + 1, 4)
            seconds = elapsed - (period - 1) * Self.periodLength
        }
        // A shot or goal can show up in a period's column before the minutes move.
        let latest = (shots + goals).filter { ($0.away ?? 0) + ($0.home ?? 0) > 0 }
            .compactMap { Self.period(column: $0.label) }.max() ?? 0
        if latest > period { (period, seconds) = (latest, 0) }

        guard period > 0 else { return nil }
        self.period = period
        self.seconds = seconds
        isOver = period <= 3 && seconds == Self.periodLength
    }

    init?(_ game: GameDetail) {
        self.init(awayGoalies: game.awayBox.goalies, homeGoalies: game.homeBox.goalies, shots: game.shots, goals: game.periods)
    }

    /// "2nd period", "End of 2nd" or "Overtime"
    var text: String {
        guard period <= 3 else { return "Overtime" }
        let name = ["1st", "2nd", "3rd"][period - 1]
        return isOver ? "End of \(name)" : "\(name) period"
    }

    private static func period(column label: String) -> Int? {
        if label.uppercased().hasPrefix("OT") { return 4 }
        return Int(label).flatMap { (1...3).contains($0) ? $0 : nil }
    }

    private static func totalSeconds(_ goalies: [GoalieLine]) -> Int {
        goalies.reduce(0) { total, goalie in
            let parts = goalie.minutes.split(separator: ":").compactMap { Int($0) }
            return parts.count == 2 ? total + parts[0] * 60 + parts[1] : total
        }
    }
}
