import SwiftUI

struct ScoresView: View {
    @Environment(AppState.self) private var appState
    @State private var selectedDay: String = DayFormat.key(.now)
    @State private var boards: [String: Scoreboard] = [:]
    @State private var error: String?
    @State private var path = NavigationPath()
    @State private var showingCalendar = false
    @State private var showingSettings = false

    private var board: Scoreboard? { boards[selectedDay] }
    private var isToday: Bool { selectedDay == DayFormat.key(.now) }

    var body: some View {
        NavigationStack(path: $path) {
            VStack(spacing: 0) {
                DateStrip(selected: $selectedDay)
                    .padding(.vertical, 8)
                    .background(Theme.background)

                LoadState(value: board, error: error, retry: { await load(force: true) }) { board in
                    ScrollView {
                        scoreboardContent(board)
                            .padding(.horizontal, 16)
                            .padding(.bottom, 24)
                    }
                    .refreshable { await load(force: true) }
                }
            }
            .background(Theme.background)
            .navigationTitle("Scores")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button { showingSettings = true } label: { Image(systemName: "gearshape") }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button { showingCalendar = true } label: { Image(systemName: "calendar") }
                }
            }
            .navigationDestination(for: GameRoute.self) { GameDetailView(gameId: $0.id) }
            .navigationDestination(for: TeamRoute.self) { TeamDetailView(teamId: $0.id) }
            .sheet(isPresented: $showingCalendar) { CalendarSheet(selected: $selectedDay) }
            .sheet(isPresented: $showingSettings) { SettingsView() }
        }
        .task(id: selectedDay) { await refreshLoop() }
        .onChange(of: appState.pendingGameId, initial: true) { _, id in
            guard let id else { return }
            path.append(GameRoute(id: id))
            appState.pendingGameId = nil
        }
        .onChange(of: appState.pendingTeamId, initial: true) { _, id in
            guard let id else { return }
            path.append(TeamRoute(id: id))
            appState.pendingTeamId = nil
        }
    }

    @ViewBuilder
    private func scoreboardContent(_ board: Scoreboard) -> some View {
        let favorites = board.games.filter { $0.involves(appState.favoriteTeamIds) }
        let others = board.games.filter { !$0.involves(appState.favoriteTeamIds) }
        let live = others.filter { $0.status == .live }
        let upcoming = others.filter { $0.status == .scheduled }
        let finals = others.filter { $0.status == .final || $0.status == .postponed }

        LazyVStack(spacing: 10) {
            if board.games.isEmpty {
                ContentUnavailableView("No games", systemImage: "hockey.puck",
                                       description: Text("There are no MSHSL boys games on this date."))
                    .padding(.top, 60)
            }
            gameSection("My Teams", favorites, icon: "star.fill")
            gameSection("Live", live, icon: nil)
            gameSection(isToday ? "Tonight" : "Scheduled", upcoming, icon: nil)
            gameSection("Final", finals, icon: nil)

            if !board.games.isEmpty {
                Text("Scores via SportsEngine · Updated \(board.updatedAt.formatted(date: .omitted, time: .shortened))")
                    .font(.caption2)
                    .foregroundStyle(Theme.textTertiary)
                    .padding(.top, 12)
            }
        }
    }

    @ViewBuilder
    private func gameSection(_ title: String, _ games: [GameSummary], icon: String?) -> some View {
        if !games.isEmpty {
            SectionHeader(title: title, trailing: "\(games.count)")
            ForEach(games) { game in
                NavigationLink(value: GameRoute(id: game.id)) {
                    GameCard(game: game, highlight: game.involves(appState.favoriteTeamIds))
                }
                .buttonStyle(.plain)
            }
        }
    }

    // MARK: Loading

    private func load(force: Bool = false) async {
        if !force, boards[selectedDay] != nil, !isToday { return }
        do {
            let b = try await APIClient.shared.scoreboard(date: selectedDay)
            boards[b.date] = b
            error = nil
        } catch is CancellationError {
        } catch {
            if boards[selectedDay] == nil { self.error = error.localizedDescription }
        }
    }

    /// Loads the selected day, then keeps it fresh while games are live or about to start.
    private func refreshLoop() async {
        error = nil
        await load()
        while !Task.isCancelled {
            let games = boards[selectedDay]?.games ?? []
            let active = games.contains { $0.status == .live }
            let soon = games.contains { g in
                g.status == .scheduled && (g.startTime.map { $0.timeIntervalSinceNow < 30 * 60 } ?? false)
            }
            guard isToday, active || soon else { return }
            try? await Task.sleep(for: .seconds(active ? 20 : 60))
            await load(force: true)
        }
    }
}

struct GameRoute: Hashable { let id: String }
struct TeamRoute: Hashable { let id: String }

// MARK: - Game card

struct GameCard: View {
    let game: GameSummary
    var highlight = false

    var body: some View {
        Card {
            HStack(alignment: .center, spacing: 12) {
                VStack(spacing: 10) {
                    TeamScoreRow(team: game.away, score: game.awayScore, game: game, isHome: false)
                    TeamScoreRow(team: game.home, score: game.homeScore, game: game, isHome: true)
                }
                Rectangle().fill(Theme.separator).frame(width: 1).padding(.vertical, 2)
                VStack(alignment: .leading, spacing: 4) {
                    GameStatusLabel(game: game)
                    if let venue = game.venue {
                        Text(venue)
                            .font(.caption2)
                            .foregroundStyle(Theme.textTertiary)
                            .lineLimit(2)
                    }
                }
                .frame(width: 92, alignment: .leading)
            }
        }
        .overlay {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(game.status == .live ? Theme.live.opacity(0.45) : (highlight ? Theme.ice.opacity(0.35) : .clear),
                              lineWidth: 1)
        }
        .accessibilityElement(children: .combine)
    }
}

struct TeamScoreRow: View {
    let team: TeamRef
    let score: Int?
    let game: GameSummary
    let isHome: Bool

    private var opponentScore: Int? { isHome ? game.awayScore : game.homeScore }
    private var isLoser: Bool {
        guard game.status == .final, let s = score, let o = opponentScore else { return false }
        return s < o
    }

    var body: some View {
        HStack(spacing: 10) {
            TeamLogo(team: team, size: 30)
            Text(team.name)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(isLoser ? Theme.textSecondary : Theme.textPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
            Spacer(minLength: 4)
            if game.status != .scheduled && game.status != .postponed {
                Text(score.map(String.init) ?? "–")
                    .font(.title3.weight(.bold).monospacedDigit())
                    .foregroundStyle(isLoser ? Theme.textSecondary : Theme.textPrimary)
                    .contentTransition(.numericText())
                    .animation(.snappy, value: score)
            }
        }
    }
}

// MARK: - Date strip

struct DateStrip: View {
    @Binding var selected: String

    private var days: [Date] {
        let cal = DayFormat.centralCalendar
        let center = DayFormat.date(selected) ?? .now
        return (-10...10).compactMap { cal.date(byAdding: .day, value: $0, to: center) }
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(days, id: \.self) { day in
                        let key = DayFormat.key(day)
                        DateChip(date: day, isSelected: key == selected, isToday: key == DayFormat.key(.now))
                            .id(key)
                            .onTapGesture {
                                withAnimation(.snappy) { selected = key }
                            }
                    }
                }
                .padding(.horizontal, 16)
            }
            .onAppear { proxy.scrollTo(selected, anchor: .center) }
            .onChange(of: selected) { _, key in
                withAnimation(.snappy) { proxy.scrollTo(key, anchor: .center) }
            }
        }
    }
}

private struct DateChip: View {
    let date: Date
    let isSelected: Bool
    let isToday: Bool

    var body: some View {
        VStack(spacing: 2) {
            Text(isToday ? "TODAY" : date.formatted(.dateTime.weekday(.abbreviated)).uppercased())
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(isSelected ? Theme.background : (isToday ? Theme.ice : Theme.textSecondary))
            Text(date.formatted(.dateTime.day()))
                .font(.system(size: 17, weight: .bold, design: .rounded).monospacedDigit())
                .foregroundStyle(isSelected ? Theme.background : Theme.textPrimary)
        }
        .frame(width: 50, height: 50)
        .background(isSelected ? Theme.ice : Theme.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

private struct CalendarSheet: View {
    @Binding var selected: String
    @Environment(\.dismiss) private var dismiss
    @State private var date = Date.now

    var body: some View {
        NavigationStack {
            DatePicker("Date", selection: $date, displayedComponents: .date)
                .datePickerStyle(.graphical)
                .padding()
                .navigationTitle("Jump to Date")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        Button("Today") { selected = DayFormat.key(.now); dismiss() }
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { selected = DayFormat.key(date); dismiss() }
                    }
                }
        }
        .presentationDetents([.medium, .large])
        .onAppear { date = DayFormat.date(selected) ?? .now }
    }
}
