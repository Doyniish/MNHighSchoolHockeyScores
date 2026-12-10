import SwiftUI

struct StandingsView: View {
    @Environment(AppState.self) private var appState
    @State private var standings: Standings?
    @State private var error: String?
    @State private var conferenceFilter: String = "All"

    var body: some View {
        NavigationStack {
            LoadState(value: standings, error: error, retry: load) { standings in
                ScrollView {
                    LazyVStack(spacing: 14) {
                        ForEach(visible(standings)) { conf in
                            ConferenceTable(conference: conf, favorites: appState.favoriteTeamIds)
                        }
                        Text("Conference standings via SportsEngine · \(standings.season)")
                            .font(.caption2).foregroundStyle(Theme.textTertiary).padding(.top, 8)
                    }
                    .padding(16)
                }
                .refreshable { await load() }
            }
            .background(Theme.background)
            .navigationTitle("Standings")
            .toolbar {
                if let standings {
                    ToolbarItem(placement: .topBarTrailing) {
                        Menu {
                            Picker("Conference", selection: $conferenceFilter) {
                                Text("All Conferences").tag("All")
                                if !appState.favoriteTeamIds.isEmpty { Text("My Teams' Conferences").tag("Mine") }
                                Divider()
                                ForEach(standings.conferences) { Text($0.name).tag($0.name) }
                            }
                        } label: {
                            Image(systemName: "line.3.horizontal.decrease.circle")
                        }
                    }
                }
            }
            .navigationDestination(for: TeamRoute.self) { TeamDetailView(teamId: $0.id) }
            .navigationDestination(for: GameRoute.self) { GameDetailView(gameId: $0.id) }
        }
        .task { if standings == nil { await load() } }
    }

    private func visible(_ s: Standings) -> [Conference] {
        switch conferenceFilter {
        case "All":
            return s.conferences.filter { $0.name != "Out of State" }
        case "Mine":
            return s.conferences.filter { $0.rows.contains { r in r.team.id.map(appState.favoriteTeamIds.contains) ?? false } }
        default:
            return s.conferences.filter { $0.name == conferenceFilter }
        }
    }

    private func load() async {
        do {
            standings = try await APIClient.shared.standings()
            error = nil
        } catch is CancellationError {
        } catch {
            if standings == nil { self.error = error.localizedDescription }
        }
    }
}

private struct ConferenceTable: View {
    let conference: Conference
    let favorites: Set<String>

    var body: some View {
        Card(padding: 0) {
            VStack(spacing: 0) {
                HStack {
                    Text(conference.name).font(.headline)
                    Spacer()
                    Group {
                        Text("W-L-T").frame(width: 54)
                        Text("PTS").frame(width: 32)
                        Text("GF-GA").frame(width: 50)
                    }
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(Theme.textSecondary)
                }
                .padding(.horizontal, 14).padding(.vertical, 12)

                ForEach(Array(conference.rows.enumerated()), id: \.offset) { index, row in
                    NavigationLink(value: TeamRoute(id: row.team.id ?? "")) {
                        HStack(spacing: 10) {
                            Text("\(index + 1)")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(Theme.textTertiary)
                                .frame(width: 18, alignment: .trailing)
                            TeamLogo(team: row.team, size: 24)
                            VStack(alignment: .leading, spacing: 1) {
                                HStack(spacing: 4) {
                                    Text(row.team.name).font(.subheadline.weight(.medium)).lineLimit(1)
                                    if isFavorite(row) {
                                        Image(systemName: "star.fill").font(.system(size: 9)).foregroundStyle(Theme.ice)
                                    }
                                }
                                Text("Overall \(row.overall)").font(.caption2).foregroundStyle(Theme.textTertiary)
                            }
                            Spacer()
                            Text("\(row.wins)-\(row.losses)-\(row.ties)").frame(width: 54)
                            Text("\(row.points)").fontWeight(.bold).frame(width: 32)
                            Text("\(row.goalsFor)-\(row.goalsAgainst)").foregroundStyle(Theme.textSecondary).frame(width: 50)
                        }
                        .font(.subheadline.monospacedDigit())
                        .padding(.horizontal, 14).padding(.vertical, 9)
                        .background(isFavorite(row) ? Theme.ice.opacity(0.08) : .clear)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(row.team.id == nil)
                    if index < conference.rows.count - 1 {
                        Divider().overlay(Theme.separator).padding(.leading, 56)
                    }
                }
            }
        }
    }

    private func isFavorite(_ row: StandingRow) -> Bool { row.team.id.map(favorites.contains) ?? false }
}
