import SwiftUI

struct TeamsView: View {
    @Environment(AppState.self) private var appState
    @State private var teams: [TeamInfo]?
    @State private var error: String?
    @State private var search = ""
    @State private var classFilter: String = "All"

    var body: some View {
        NavigationStack {
            LoadState(value: teams, error: error, retry: load) { teams in
                List {
                    let favorites = teams.filter { appState.favoriteTeamIds.contains($0.id) }
                    if !favorites.isEmpty && search.isEmpty {
                        Section("My Teams") {
                            ForEach(favorites) { TeamListRow(info: $0) }
                        }
                    }
                    ForEach(grouped(teams), id: \.0) { letter, items in
                        Section(letter) {
                            ForEach(items) { TeamListRow(info: $0) }
                        }
                    }
                }
                .listStyle(.insetGrouped)
                .scrollContentBackground(.hidden)
                .overlay {
                    if !search.isEmpty && grouped(teams).isEmpty {
                        ContentUnavailableView.search(text: search)
                    }
                }
            }
            .background(Theme.background)
            .navigationTitle("Teams")
            .searchable(text: $search, prompt: "Search 140+ teams")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Picker("Class", selection: $classFilter) {
                        Text("All").tag("All")
                        Text("Class AA").tag("AA")
                        Text("Class A").tag("A")
                    }
                    .pickerStyle(.menu)
                }
            }
            .navigationDestination(for: TeamRoute.self) { TeamDetailView(teamId: $0.id) }
            .navigationDestination(for: GameRoute.self) { GameDetailView(gameId: $0.id) }
        }
        .task { if teams == nil { await load() } }
    }

    private func grouped(_ teams: [TeamInfo]) -> [(String, [TeamInfo])] {
        let filtered = teams.filter { t in
            (classFilter == "All" || t.classification == classFilter)
                && (search.isEmpty || t.team.name.localizedCaseInsensitiveContains(search)
                    || (t.conference?.localizedCaseInsensitiveContains(search) ?? false)
                    || (t.section?.localizedCaseInsensitiveContains(search) ?? false))
        }
        let dict = Dictionary(grouping: filtered) { String($0.team.name.prefix(1)).uppercased() }
        return dict.keys.sorted().map { ($0, dict[$0]!.sorted { $0.team.name < $1.team.name }) }
    }

    private func load() async {
        do {
            teams = try await APIClient.shared.teams()
            error = nil
        } catch is CancellationError {
        } catch {
            if teams == nil { self.error = error.localizedDescription }
        }
    }
}

private struct TeamListRow: View {
    @Environment(AppState.self) private var appState
    let info: TeamInfo

    var body: some View {
        NavigationLink(value: TeamRoute(id: info.id)) {
            HStack(spacing: 12) {
                TeamLogo(team: info.team, size: 34)
                VStack(alignment: .leading, spacing: 2) {
                    Text(info.team.name).font(.body.weight(.medium))
                    Text([info.section, info.conference].compactMap { $0 }.joined(separator: " · "))
                        .font(.caption).foregroundStyle(Theme.textSecondary)
                }
                Spacer()
                if let record = info.record {
                    Text(record).font(.caption.monospacedDigit()).foregroundStyle(Theme.textSecondary)
                }
            }
        }
        .listRowBackground(Theme.card)
        .swipeActions(edge: .trailing) {
            Button {
                appState.toggleFavorite(info.team)
            } label: {
                Label(appState.isFavorite(info.team) ? "Unfollow" : "Follow",
                      systemImage: appState.isFavorite(info.team) ? "star.slash" : "star")
            }
            .tint(Theme.ice)
        }
    }
}
