import SwiftUI

struct TeamDetailView: View {
    let teamId: String

    @Environment(AppState.self) private var appState
    @State private var detail: TeamDetail?
    @State private var error: String?
    @State private var tab: TeamTab = .schedule
    @State private var safariURL: URL?

    enum TeamTab: String, CaseIterable { case schedule = "Schedule", news = "News" }

    var body: some View {
        LoadState(value: detail, error: error, retry: load) { detail in
            ScrollView {
                VStack(spacing: 16) {
                    header(detail.info)
                    Picker("Section", selection: $tab) {
                        ForEach(TeamTab.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)

                    switch tab {
                    case .schedule: schedule(detail)
                    case .news: news(detail)
                    }
                }
                .padding(16)
            }
            .refreshable { await load() }
        }
        .background(Theme.background)
        .navigationTitle(detail?.info.team.name ?? "Team")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $safariURL) { SafariView(url: $0).ignoresSafeArea() }
        .task { if detail == nil { await load() } }
    }

    private func header(_ info: TeamInfo) -> some View {
        let following = appState.isFavorite(info.team)
        return VStack(spacing: 12) {
            TeamLogo(team: info.team, size: 84)
            Text(info.team.name).font(.title2.weight(.bold))
            HStack(spacing: 8) {
                if let c = info.classification { pill("Class \(c)") }
                if let s = info.section { pill(s) }
                if let c = info.conference { pill(c) }
            }
            if let record = info.record {
                Text(record).font(.system(.title3, design: .rounded).weight(.semibold).monospacedDigit())
                    .foregroundStyle(Theme.textSecondary)
            }
            Button {
                let wasFollowing = following
                appState.toggleFavorite(info.team)
                if !wasFollowing { Task { await AppDelegate.requestPushIfAuthorized(prompt: true) } }
            } label: {
                Label(following ? "Following" : "Follow", systemImage: following ? "star.fill" : "star")
                    .font(.subheadline.weight(.semibold))
                    .padding(.horizontal, 22).padding(.vertical, 8)
            }
            .buttonStyle(.borderedProminent)
            .tint(following ? Theme.cardRaised : Theme.ice)
            .foregroundStyle(following ? Theme.ice : Theme.background)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 20)
        .background {
            LinearGradient(colors: [Color(hex: info.team.color).opacity(0.55), Theme.card],
                           startPoint: .top, endPoint: .bottom)
                .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        }
    }

    private func pill(_ text: String) -> some View {
        Text(text).font(.caption2.weight(.semibold))
            .padding(.horizontal, 8).padding(.vertical, 4)
            .background(.white.opacity(0.12), in: Capsule())
    }

    @ViewBuilder
    private func schedule(_ detail: TeamDetail) -> some View {
        let today = DayFormat.key(.now)
        let past = detail.schedule.filter { $0.status == .final || $0.date < today }
        let upcoming = detail.schedule.filter { !past.contains($0) }
        if detail.schedule.isEmpty {
            ContentUnavailableView("No schedule", systemImage: "calendar")
        }
        if !upcoming.isEmpty {
            SectionHeader(title: "Upcoming")
            Card(padding: 0) { rows(Array(upcoming)) }
        }
        if !past.isEmpty {
            SectionHeader(title: "Results")
            Card(padding: 0) { rows(Array(past.reversed())) }
        }
    }

    private func rows(_ games: [TeamScheduleGame]) -> some View {
        VStack(spacing: 0) {
            ForEach(Array(games.enumerated()), id: \.element.id) { index, g in
                NavigationLink(value: GameRoute(id: g.gameId)) {
                    ScheduleRow(game: g)
                        .padding(.horizontal, 14).padding(.vertical, 10)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                if index < games.count - 1 { Divider().overlay(Theme.separator).padding(.leading, 14) }
            }
        }
    }

    @ViewBuilder
    private func news(_ detail: TeamDetail) -> some View {
        if detail.news.isEmpty {
            ContentUnavailableView("No stories yet", systemImage: "newspaper")
        }
        ForEach(detail.news) { article in
            NewsRow(article: article).onTapGesture { safariURL = URL(string: article.url) }
        }
        if let ftp = detail.info.ftpURL, let url = URL(string: ftp) {
            Button { safariURL = url } label: {
                Label("More on Follow The Puck", systemImage: "arrow.up.right.square").font(.footnote)
            }
        }
    }

    private func load() async {
        do {
            detail = try await APIClient.shared.team(id: teamId)
            error = nil
        } catch is CancellationError {
        } catch {
            if detail == nil { self.error = error.localizedDescription }
        }
    }
}

private struct ScheduleRow: View {
    let game: TeamScheduleGame

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 1) {
                Text(dayLabel).font(.caption.weight(.semibold))
                Text(weekday).font(.caption2).foregroundStyle(Theme.textTertiary)
            }
            .frame(width: 48, alignment: .leading)
            Text(game.isHome ? "vs" : "@").font(.caption).foregroundStyle(Theme.textTertiary).frame(width: 18)
            TeamLogo(team: game.opponent, size: 26)
            Text(game.opponent.name).font(.subheadline.weight(.medium)).lineLimit(1)
            Spacer()
            trailing
        }
    }

    @ViewBuilder
    private var trailing: some View {
        if game.status == .final, let r = game.result, let a = game.teamScore, let b = game.opponentScore {
            HStack(spacing: 6) {
                Text(r).font(.caption.weight(.heavy))
                    .foregroundStyle(r == "W" ? Theme.win : (r == "L" ? Theme.live : Theme.textSecondary))
                Text("\(a)-\(b)").font(.subheadline.weight(.semibold).monospacedDigit())
                if game.statusText != "Final" {
                    Text(game.statusText.replacingOccurrences(of: "Final/", with: ""))
                        .font(.caption2).foregroundStyle(Theme.textTertiary)
                }
            }
        } else {
            Text(game.statusText).font(.caption.monospacedDigit()).foregroundStyle(Theme.textSecondary)
        }
    }

    private var date: Date? { DayFormat.date(game.date) }
    private var dayLabel: String { date?.formatted(.dateTime.month(.abbreviated).day()) ?? game.date }
    private var weekday: String { date?.formatted(.dateTime.weekday(.abbreviated)) ?? "" }
}
