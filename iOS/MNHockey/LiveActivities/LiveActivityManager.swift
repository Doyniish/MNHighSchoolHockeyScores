import ActivityKit
import Foundation
import Observation

/// Starts/ends game Live Activities and forwards their push tokens to the server,
/// which sends score updates through APNs.
@MainActor
@Observable
final class LiveActivityManager {
    static let shared = LiveActivityManager()

    /// Game ids with a running activity.
    private(set) var activeGameIds: Set<String> = []
    var lastError: String?

    var areActivitiesEnabled: Bool { ActivityAuthorizationInfo().areActivitiesEnabled }

    private init() {
        refreshActive()
        // Re-attach token observers to activities that survived an app relaunch
        // (including ones the server started with push-to-start).
        for activity in Activity<GameActivityAttributes>.activities {
            observe(activity)
        }
        Task { await observeNewActivities() }
        Task { await observePushToStartToken() }
    }

    func isFollowing(_ gameId: String) -> Bool { activeGameIds.contains(gameId) }

    func toggle(game: GameSummary) async {
        if isFollowing(game.id) {
            await end(gameId: game.id)
        } else {
            await start(game: game)
        }
    }

    func start(game: GameSummary) async {
        guard areActivitiesEnabled else {
            lastError = "Live Activities are turned off for Barnburner in Settings."
            return
        }
        guard !isFollowing(game.id) else { return }
        // Usually instant (the logos are already on screen). On a slow connection, start without
        // them; `observe` adds them when they arrive.
        await TeamLogoStore.cache([game.away.logoURL, game.home.logoURL], timeout: 3)
        guard !isFollowing(game.id) else { return }  // a second tap while we were downloading
        let attributes = GameActivityAttributes(
            gameId: game.id,
            awayName: game.away.name,
            homeName: game.home.name,
            awayAbbreviation: game.away.abbreviation,
            homeAbbreviation: game.home.abbreviation,
            awayColor: game.away.color ?? "#3A3A3C",
            homeColor: game.home.color ?? "#3A3A3C",
            venue: game.venue,
            awayLogoURL: game.away.logoURL,
            homeLogoURL: game.home.logoURL
        )
        let state = GameActivityAttributes.ContentState(
            awayScore: game.awayScore ?? 0,
            homeScore: game.homeScore ?? 0,
            status: game.status,
            statusText: game.statusText,
            lastEvent: nil,
            awayShots: nil,
            homeShots: nil
        )
        do {
            let activity = try Activity.request(
                attributes: attributes,
                content: .init(state: state, staleDate: Date().addingTimeInterval(30 * 60)),
                pushType: .token
            )
            observe(activity)
            refreshActive()
        } catch {
            lastError = error.localizedDescription
        }
    }

    func end(gameId: String) async {
        for activity in Activity<GameActivityAttributes>.activities where activity.attributes.gameId == gameId {
            if let token = activity.pushToken?.hexString {
                try? await APIClient.shared.unregisterLiveActivity(.init(gameId: gameId, pushToken: token))
            }
            await activity.end(nil, dismissalPolicy: .immediate)
        }
        refreshActive()
    }

    /// Local update path, used while the app is open (the server handles background updates).
    func update(from detail: GameDetail) async {
        let s = detail.summary
        for activity in Activity<GameActivityAttributes>.activities where activity.attributes.gameId == s.id {
            let lastGoal = detail.scoring.last.map { g in
                let abbr = g.isHome ? s.home.abbreviation : s.away.abbreviation
                let name = g.scorer.replacingOccurrences(of: #"^#\d+\s*"#, with: "", options: .regularExpression)
                return "\(abbr) goal · \(name) (\(g.period) \(g.clock))"
            }
            let state = GameActivityAttributes.ContentState(
                awayScore: s.awayScore ?? 0, homeScore: s.homeScore ?? 0,
                status: s.status, statusText: s.statusText, lastEvent: lastGoal,
                awayShots: detail.awayShotsTotal, homeShots: detail.homeShotsTotal
            )
            guard state != activity.content.state else { continue }
            let content = ActivityContent(state: state, staleDate: Date().addingTimeInterval(30 * 60))
            if s.status == .final {
                await activity.end(content, dismissalPolicy: .after(Date().addingTimeInterval(20 * 60)))
            } else {
                await activity.update(content)
            }
        }
        refreshActive()
    }

    // MARK: Private

    private func refreshActive() {
        activeGameIds = Set(Activity<GameActivityAttributes>.activities
            .filter { $0.activityState == .active || $0.activityState == .stale }
            .map(\.attributes.gameId))
    }

    private var observed: Set<String> = []

    private func observe(_ activity: Activity<GameActivityAttributes>) {
        guard observed.insert(activity.id).inserted else { return }
        let gameId = activity.attributes.gameId
        let activityId = activity.id
        let logoURLs = [activity.attributes.awayLogoURL, activity.attributes.homeLogoURL]
        Task {
            for await token in activity.pushTokenUpdates {
                try? await APIClient.shared.registerLiveActivity(.init(gameId: gameId, pushToken: token.hexString))
            }
        }
        Task {
            // Covers activities the server started for a team whose logo wasn't prefetched.
            // Re-sending the same content makes the widget draw again, now with the logos.
            guard await TeamLogoStore.cache(logoURLs) else { return }
            for current in Activity<GameActivityAttributes>.activities where current.id == activityId {
                await current.update(current.content)
            }
        }
        Task { [weak self] in
            for await _ in activity.activityStateUpdates {
                self?.refreshActive()
            }
        }
    }

    private func observeNewActivities() async {
        for await activity in Activity<GameActivityAttributes>.activityUpdates {
            observe(activity)
            refreshActive()
        }
    }

    /// iOS 17.2+: lets the server start an activity when a favorite team's game goes live.
    private func observePushToStartToken() async {
        for await token in Activity<GameActivityAttributes>.pushToStartTokenUpdates {
            AppState.shared.pushToStartToken = token.hexString
        }
    }
}

extension Data {
    var hexString: String { map { String(format: "%02x", $0) }.joined() }
}
