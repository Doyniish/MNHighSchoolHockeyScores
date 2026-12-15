import Foundation
import Observation
import SwiftUI

/// App-wide user state: favorite teams, alert preferences, navigation from deep links.
@MainActor
@Observable
final class AppState {
    static let shared = AppState()

    private let defaults = UserDefaults.standard

    /// SportsEngine team ids.
    var favoriteTeamIds: Set<String> {
        didSet { defaults.set(Array(favoriteTeamIds), forKey: "favoriteTeamIds"); syncDevice() }
    }
    /// Cached team names for favorites, so we can show them before the directory loads.
    var favoriteTeamNames: [String: String] {
        didSet { defaults.set(favoriteTeamNames, forKey: "favoriteTeamNames") }
    }
    var goalAlerts: Bool { didSet { defaults.set(goalAlerts, forKey: "goalAlerts"); syncDevice() } }
    var finalAlerts: Bool { didSet { defaults.set(finalAlerts, forKey: "finalAlerts"); syncDevice() } }
    var puckDropAlerts: Bool { didSet { defaults.set(puckDropAlerts, forKey: "puckDropAlerts"); syncDevice() } }
    var closeGameAlerts: Bool { didSet { defaults.set(closeGameAlerts, forKey: "closeGameAlerts"); syncDevice() } }
    var overtimeAlerts: Bool { didSet { defaults.set(overtimeAlerts, forKey: "overtimeAlerts"); syncDevice() } }
    var autoStartLiveActivities: Bool {
        didSet { defaults.set(autoStartLiveActivities, forKey: "autoStartLiveActivities"); syncDevice() }
    }

    /// Set by deep links (`barnburner://game/<id>`) and notification taps.
    var pendingGameId: String?
    var pendingTeamId: String?
    var selectedTab: Tab = .scores

    enum Tab: Hashable { case scores, standings, news, teams }

    let installationId: String
    var deviceToken: String? { didSet { syncDevice() } }
    var pushToStartToken: String? { didSet { syncDevice() } }

    private init() {
        favoriteTeamIds = Set(defaults.stringArray(forKey: "favoriteTeamIds") ?? [])
        favoriteTeamNames = defaults.dictionary(forKey: "favoriteTeamNames") as? [String: String] ?? [:]
        goalAlerts = defaults.object(forKey: "goalAlerts") as? Bool ?? true
        finalAlerts = defaults.object(forKey: "finalAlerts") as? Bool ?? true
        puckDropAlerts = defaults.object(forKey: "puckDropAlerts") as? Bool ?? true
        closeGameAlerts = defaults.object(forKey: "closeGameAlerts") as? Bool ?? true
        overtimeAlerts = defaults.object(forKey: "overtimeAlerts") as? Bool ?? true
        autoStartLiveActivities = defaults.object(forKey: "autoStartLiveActivities") as? Bool ?? true
        if let id = defaults.string(forKey: "installationId") {
            installationId = id
        } else {
            installationId = UUID().uuidString.lowercased()
            defaults.set(installationId, forKey: "installationId")
        }
    }

    func isFavorite(_ team: TeamRef) -> Bool { team.id.map(favoriteTeamIds.contains) ?? false }

    func toggleFavorite(_ team: TeamRef) {
        guard let id = team.id else { return }
        if favoriteTeamIds.contains(id) {
            favoriteTeamIds.remove(id)
            favoriteTeamNames[id] = nil
        } else {
            favoriteTeamIds.insert(id)
            favoriteTeamNames[id] = team.name
        }
    }

    func handle(url: URL) {
        guard url.scheme == "barnburner" else { return }
        if url.host() == "game", let id = url.pathComponents.dropFirst().first {
            selectedTab = .scores
            pendingGameId = id
        }
    }

    // MARK: Server sync

    private var syncTask: Task<Void, Never>?

    /// Debounced: tells the server our tokens + favorites so it can send alerts and auto-start activities.
    func syncDevice() {
        syncTask?.cancel()
        let reg = DeviceRegistration(
            installationId: installationId,
            deviceToken: deviceToken,
            pushToStartToken: pushToStartToken,
            favoriteTeamIds: Array(favoriteTeamIds).sorted(),
            goalAlerts: goalAlerts,
            finalAlerts: finalAlerts,
            autoStartLiveActivities: autoStartLiveActivities,
            puckDropAlerts: puckDropAlerts,
            closeGameAlerts: closeGameAlerts,
            overtimeAlerts: overtimeAlerts
        )
        syncTask = Task {
            try? await Task.sleep(for: .milliseconds(600))
            guard !Task.isCancelled else { return }
            try? await APIClient.shared.register(reg)
        }
    }
}
