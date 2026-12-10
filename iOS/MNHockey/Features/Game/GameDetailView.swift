import SwiftUI

struct GameDetailView: View {
    let gameId: String

    @Environment(LiveActivityManager.self) private var liveActivities
    @State private var detail: GameDetail?
    @State private var error: String?
    @State private var tab: DetailTab = .summary
    @State private var safariURL: URL?

    enum DetailTab: String, CaseIterable { case summary = "Summary", box = "Box Score" }

    var body: some View {
        LoadState(value: detail, error: error, retry: load) { detail in
            ScrollView {
                VStack(spacing: 16) {
                    GameHeader(detail: detail)
                    followButton(detail.summary)

                    Picker("Section", selection: $tab) {
                        ForEach(DetailTab.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)

                    switch tab {
                    case .summary: SummaryTab(detail: detail)
                    case .box: BoxScoreTab(detail: detail)
                    }

                    Button {
                        safariURL = URL(string: detail.sourceURL)
                    } label: {
                        Label("Full game sheet on SportsEngine", systemImage: "arrow.up.right.square")
                            .font(.footnote)
                    }
                    .padding(.top, 4)
                }
                .padding(16)
            }
            .refreshable { await load() }
        }
        .background(Theme.background)
        .navigationTitle(detail.map { "\($0.summary.away.abbreviation) at \($0.summary.home.abbreviation)" } ?? "Game")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $safariURL) { SafariView(url: $0).ignoresSafeArea() }
        .task { await refreshLoop() }
        .alert("Live Activity", isPresented: .init(get: { liveActivities.lastError != nil },
                                                   set: { if !$0 { liveActivities.lastError = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(liveActivities.lastError ?? "")
        }
    }

    @ViewBuilder
    private func followButton(_ game: GameSummary) -> some View {
        if game.status == .live || game.status == .scheduled {
            let following = liveActivities.isFollowing(game.id)
            Button {
                Task { await liveActivities.toggle(game: game) }
            } label: {
                Label(following ? "Following on Lock Screen" : "Follow Live",
                      systemImage: following ? "checkmark.circle.fill" : "livephoto")
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
            }
            .buttonStyle(.borderedProminent)
            .tint(following ? Theme.cardRaised : Theme.live)
        }
    }

    private func load() async {
        do {
            let d = try await APIClient.shared.game(id: gameId)
            detail = d
            error = nil
            await liveActivities.update(from: d)
        } catch is CancellationError {
        } catch {
            if detail == nil { self.error = error.localizedDescription }
        }
    }

    private func refreshLoop() async {
        await load()
        while !Task.isCancelled, let status = detail?.summary.status,
              status == .live || (status == .scheduled && (detail?.summary.startTime.map { $0.timeIntervalSinceNow < 15 * 60 } ?? false)) {
            try? await Task.sleep(for: .seconds(status == .live ? 15 : 60))
            await load()
        }
    }
}

// MARK: - Header

private struct GameHeader: View {
    let detail: GameDetail
    private var game: GameSummary { detail.summary }

    var body: some View {
        VStack(spacing: 14) {
            HStack(alignment: .center) {
                teamColumn(game.away)
                Spacer()
                VStack(spacing: 6) {
                    if game.status == .scheduled || game.status == .postponed {
                        Text(game.startTime.map { $0.formatted(date: .omitted, time: .shortened) } ?? game.statusText)
                            .font(.title2.weight(.bold).monospacedDigit())
                    } else {
                        HStack(spacing: 14) {
                            score(game.awayScore, dim: game.status == .final && (game.awayScore ?? 0) < (game.homeScore ?? 0))
                            Text("–").font(.title).foregroundStyle(Theme.textTertiary)
                            score(game.homeScore, dim: game.status == .final && (game.homeScore ?? 0) < (game.awayScore ?? 0))
                        }
                    }
                    GameStatusLabel(game: game)
                }
                Spacer()
                teamColumn(game.home)
            }
            if let venue = game.venue {
                Label(venue, systemImage: "mappin.and.ellipse")
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
            }
        }
        .padding(.vertical, 18)
        .padding(.horizontal, 14)
        .frame(maxWidth: .infinity)
        .background {
            ZStack {
                Theme.card
                LinearGradient(colors: [Color(hex: game.away.color).opacity(0.35), .clear, Color(hex: game.home.color).opacity(0.35)],
                               startPoint: .leading, endPoint: .trailing)
            }
            .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        }
    }

    private func teamColumn(_ team: TeamRef) -> some View {
        NavigationLink(value: TeamRoute(id: team.id ?? "")) {
            VStack(spacing: 8) {
                TeamLogo(team: team, size: 58)
                Text(team.name)
                    .font(.caption.weight(.semibold))
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .frame(width: 96)
            }
        }
        .buttonStyle(.plain)
        .disabled(team.id == nil)
    }

    private func score(_ value: Int?, dim: Bool) -> some View {
        Text(value.map(String.init) ?? "0")
            .font(.system(size: 46, weight: .heavy, design: .rounded).monospacedDigit())
            .foregroundStyle(dim ? Theme.textSecondary : Theme.textPrimary)
            .contentTransition(.numericText())
            .animation(.snappy, value: value)
    }
}

// MARK: - Summary

private struct SummaryTab: View {
    let detail: GameDetail

    var body: some View {
        VStack(spacing: 16) {
            if !detail.periods.isEmpty {
                PeriodTable(title: "Scoring", rows: detail.periods,
                            awayTotal: detail.summary.awayScore, homeTotal: detail.summary.homeScore,
                            away: detail.summary.away, home: detail.summary.home)
            }
            if !detail.shots.isEmpty {
                PeriodTable(title: "Shots", rows: detail.shots,
                            awayTotal: detail.awayShotsTotal, homeTotal: detail.homeShotsTotal,
                            away: detail.summary.away, home: detail.summary.home)
            }
            if detail.awayBox.powerPlay != nil || detail.homeBox.powerPlay != nil {
                Card {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("POWER PLAY").font(.caption.weight(.bold)).foregroundStyle(Theme.textSecondary)
                        ppRow(detail.summary.away, detail.awayBox.powerPlay)
                        ppRow(detail.summary.home, detail.homeBox.powerPlay)
                    }
                }
            }
            if !detail.scoring.isEmpty {
                PlayList(title: "Goals", groups: groupByPeriod(detail.scoring, period: \.period)) { goal in
                    GoalRow(goal: goal, game: detail.summary)
                }
            }
            if !detail.penalties.isEmpty {
                PlayList(title: "Penalties", groups: groupByPeriod(detail.penalties, period: \.period)) { p in
                    PenaltyRow(penalty: p, game: detail.summary)
                }
            }
            if detail.periods.isEmpty && detail.scoring.isEmpty {
                ContentUnavailableView("Puck hasn't dropped", systemImage: "clock",
                                       description: Text("Period scores, goals and penalties appear here once the game starts."))
            }
        }
    }

    private func ppRow(_ team: TeamRef, _ value: String?) -> some View {
        HStack {
            TeamLogo(team: team, size: 20)
            Text(team.name).font(.subheadline)
            Spacer()
            Text(value ?? "—").font(.subheadline.monospacedDigit()).foregroundStyle(Theme.textSecondary)
        }
    }
}

private func groupByPeriod<T>(_ items: [T], period: KeyPath<T, String>) -> [(String, [T])] {
    var order: [String] = []
    var groups: [String: [T]] = [:]
    for item in items {
        let p = item[keyPath: period]
        if groups[p] == nil { order.append(p) }
        groups[p, default: []].append(item)
    }
    return order.map { ($0, groups[$0]!) }
}

private struct PeriodTable: View {
    let title: String
    let rows: [PeriodLine]
    let awayTotal: Int?
    let homeTotal: Int?
    let away: TeamRef
    let home: TeamRef

    var body: some View {
        Card {
            Grid(alignment: .trailing, horizontalSpacing: 8, verticalSpacing: 10) {
                GridRow {
                    Text(title.uppercased()).font(.caption.weight(.bold)).foregroundStyle(Theme.textSecondary)
                        .gridColumnAlignment(.leading)
                    ForEach(rows, id: \.label) { Text($0.label).font(.caption.weight(.semibold)).foregroundStyle(Theme.textSecondary).frame(minWidth: 24) }
                    Text("T").font(.caption.weight(.bold)).frame(minWidth: 28)
                }
                Divider().overlay(Theme.separator)
                teamRow(away, values: rows.map(\.away), total: awayTotal)
                teamRow(home, values: rows.map(\.home), total: homeTotal)
            }
        }
    }

    private func teamRow(_ team: TeamRef, values: [Int?], total: Int?) -> some View {
        GridRow {
            HStack(spacing: 8) {
                TeamLogo(team: team, size: 20)
                Text(team.abbreviation).font(.subheadline.weight(.semibold))
            }
            ForEach(Array(values.enumerated()), id: \.offset) { _, v in
                Text(v.map(String.init) ?? "–").font(.subheadline.monospacedDigit())
            }
            Text(total.map(String.init) ?? "–").font(.subheadline.weight(.bold).monospacedDigit())
        }
    }
}

private struct PlayList<Item, Row: View>: View {
    let title: String
    let groups: [(String, [Item])]
    @ViewBuilder let row: (Item) -> Row

    var body: some View {
        Card(padding: 0) {
            VStack(alignment: .leading, spacing: 0) {
                Text(title.uppercased())
                    .font(.caption.weight(.bold)).foregroundStyle(Theme.textSecondary)
                    .padding([.horizontal, .top], 14).padding(.bottom, 6)
                ForEach(groups, id: \.0) { period, items in
                    Text(periodTitle(period))
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(Theme.textTertiary)
                        .padding(.horizontal, 14).padding(.vertical, 6)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Theme.cardRaised.opacity(0.5))
                    ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                        row(item).padding(.horizontal, 14).padding(.vertical, 10)
                    }
                }
            }
        }
    }

    private func periodTitle(_ p: String) -> String {
        p.uppercased().hasPrefix("OT") ? "OVERTIME" : "\(p.uppercased()) PERIOD"
    }
}

private struct GoalRow: View {
    let goal: ScoringPlay
    let game: GameSummary

    var body: some View {
        let team = goal.isHome ? game.home : game.away
        HStack(alignment: .top, spacing: 10) {
            RoundedRectangle(cornerRadius: 2).fill(Color(hex: team.color)).frame(width: 3)
            TeamLogo(team: team, size: 26)
            VStack(alignment: .leading, spacing: 2) {
                Text(goal.scorer).font(.subheadline.weight(.semibold))
                if !goal.assists.isEmpty {
                    Text("Assists: " + goal.assists.joined(separator: ", "))
                        .font(.caption).foregroundStyle(Theme.textSecondary)
                } else {
                    Text("Unassisted").font(.caption).foregroundStyle(Theme.textSecondary)
                }
                HStack(spacing: 6) {
                    Text(goal.clock).monospacedDigit()
                    if let s = goal.strength, s != "even strength" { tag(s == "power play" ? "PPG" : "SHG") }
                    if goal.emptyNet { tag("EN") }
                }
                .font(.caption2.weight(.semibold))
                .foregroundStyle(Theme.textTertiary)
            }
            Spacer()
            Text("\(goal.awayScore)–\(goal.homeScore)")
                .font(.subheadline.weight(.bold).monospacedDigit())
        }
    }

    private func tag(_ s: String) -> some View {
        Text(s).padding(.horizontal, 5).padding(.vertical, 1)
            .background(Theme.ice.opacity(0.18), in: Capsule()).foregroundStyle(Theme.ice)
    }
}

private struct PenaltyRow: View {
    let penalty: PenaltyPlay
    let game: GameSummary

    var body: some View {
        let team = penalty.isHome ? game.home : game.away
        HStack(spacing: 10) {
            Text(penalty.clock).font(.caption.monospacedDigit()).foregroundStyle(Theme.textTertiary).frame(width: 40, alignment: .leading)
            Text(team.abbreviation).font(.caption.weight(.bold)).foregroundStyle(Theme.textPrimary)
                .padding(.leading, 6)
                .overlay(alignment: .leading) { Capsule().fill(Color(hex: team.color)).frame(width: 3) }
                .frame(width: 48, alignment: .leading)
            Text(penalty.description).font(.caption).foregroundStyle(Theme.textSecondary)
            Spacer(minLength: 0)
        }
    }
}

// MARK: - Box score

private struct BoxScoreTab: View {
    let detail: GameDetail

    var body: some View {
        VStack(spacing: 16) {
            teamBox(detail.summary.away, detail.awayBox)
            teamBox(detail.summary.home, detail.homeBox)
        }
    }

    @ViewBuilder
    private func teamBox(_ team: TeamRef, _ box: TeamBox) -> some View {
        Card {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 8) {
                    TeamLogo(team: team, size: 24)
                    Text(team.name).font(.headline)
                }
                if box.skaters.isEmpty && box.goalies.isEmpty {
                    Text("No stats yet").font(.caption).foregroundStyle(Theme.textSecondary)
                }
                if !box.skaters.isEmpty {
                    Grid(alignment: .trailing, horizontalSpacing: 10, verticalSpacing: 6) {
                        GridRow {
                            Text("SKATERS").gridColumnAlignment(.leading)
                            Text("G"); Text("A"); Text("PTS"); Text("SOG"); Text("PIM")
                        }
                        .font(.caption2.weight(.bold)).foregroundStyle(Theme.textSecondary)
                        ForEach(box.skaters.sorted { ($0.points, $0.goals) > ($1.points, $1.goals) }, id: \.self) { s in
                            GridRow {
                                Text("\(s.number)  \(s.name)").lineLimit(1)
                                Text("\(s.goals)"); Text("\(s.assists)")
                                Text("\(s.points)").fontWeight(.bold)
                                Text(s.shots.map(String.init) ?? "–"); Text(s.pim.map(String.init) ?? "–")
                            }
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(s.points > 0 ? Theme.textPrimary : Theme.textSecondary)
                        }
                    }
                }
                if !box.goalies.isEmpty {
                    Divider().overlay(Theme.separator)
                    Grid(alignment: .trailing, horizontalSpacing: 10, verticalSpacing: 6) {
                        GridRow {
                            Text("GOALIES").gridColumnAlignment(.leading)
                            Text("MIN"); Text("SA"); Text("SV"); Text("SV%")
                        }
                        .font(.caption2.weight(.bold)).foregroundStyle(Theme.textSecondary)
                        ForEach(box.goalies, id: \.self) { g in
                            GridRow {
                                Text("\(g.number)  \(g.name)").lineLimit(1)
                                Text(g.minutes)
                                Text(g.shotsAgainst.map(String.init) ?? "–")
                                Text(g.saves.map(String.init) ?? "–")
                                Text(g.savePct ?? "–").fontWeight(.bold)
                            }
                            .font(.caption.monospacedDigit())
                        }
                    }
                }
            }
        }
    }
}
