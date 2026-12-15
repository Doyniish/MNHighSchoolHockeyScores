import SwiftUI

struct RootView: View {
    @Environment(AppState.self) private var appState

    var body: some View {
        @Bindable var appState = appState
        TabView(selection: $appState.selectedTab) {
            ScoresView()
                .tabItem { Label("Scores", systemImage: "hockey.puck.fill") }
                .tag(AppState.Tab.scores)
            StandingsView()
                .tabItem { Label("Standings", systemImage: "list.number") }
                .tag(AppState.Tab.standings)
            NewsView()
                .tabItem { Label("News", systemImage: "newspaper.fill") }
                .tag(AppState.Tab.news)
            TeamsView()
                .tabItem { Label("Teams", systemImage: "star.fill") }
                .tag(AppState.Tab.teams)
        }
        .task(id: appState.favoriteTeamIds) {
            await TeamLogoStore.prefetch(favoriteTeamIds: appState.favoriteTeamIds)
        }
        #if DEBUG
        // Screen-level launch args for Simulator testing:
        //   xcrun simctl launch booted com.barnburnerhockey.app -debugTab standings -debugOpenGame 45925988 -debugOpenTeam 9515810
        .task {
            let d = UserDefaults.standard
            switch d.string(forKey: "debugTab") {
            case "standings": appState.selectedTab = .standings
            case "news": appState.selectedTab = .news
            case "teams": appState.selectedTab = .teams
            default: break
            }
            if let id = d.string(forKey: "debugOpenGame") { appState.pendingGameId = id }
            if let id = d.string(forKey: "debugOpenTeam") { appState.pendingTeamId = id }
            // -debugFollowGame <id>: start a Live Activity as if "Follow Live" was tapped.
            if let id = d.string(forKey: "debugFollowGame"), let game = try? await APIClient.shared.game(id: id) {
                await LiveActivityManager.shared.start(game: game.summary)
                if let error = LiveActivityManager.shared.lastError { print("debugFollowGame: \(error)") }
            }
        }
        #endif
    }
}
