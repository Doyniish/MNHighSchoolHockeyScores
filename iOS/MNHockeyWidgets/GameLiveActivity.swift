import ActivityKit
import SwiftUI
import WidgetKit

@main
struct MNHockeyWidgetsBundle: WidgetBundle {
    var body: some Widget {
        GameLiveActivity()
    }
}

struct GameLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: GameActivityAttributes.self) { context in
            LockScreenView(context: context)
                .activityBackgroundTint(Theme.background.opacity(0.92))
                .activitySystemActionForegroundColor(.white)
                .widgetURL(context.attributes.deepLink)
        } dynamicIsland: { context in
            let a = context.attributes
            let s = context.state
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    IslandTeam(logoURL: a.awayLogoURL, abbreviation: a.awayAbbreviation, color: a.awayColor, score: s.awayScore,
                               dim: s.status == .final && s.awayScore < s.homeScore)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    IslandTeam(logoURL: a.homeLogoURL, abbreviation: a.homeAbbreviation, color: a.homeColor, score: s.homeScore,
                               dim: s.status == .final && s.homeScore < s.awayScore, trailing: true)
                }
                DynamicIslandExpandedRegion(.center) {
                    StatusBadge(state: s)
                        .padding(.top, 6)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(spacing: 4) {
                        if let event = s.lastEvent {
                            Text(event).font(.caption).foregroundStyle(.white.opacity(0.85)).lineLimit(1)
                        }
                        if let sa = s.awayShots, let sh = s.homeShots {
                            Text("Shots \(sa) – \(sh)").font(.caption2).foregroundStyle(.white.opacity(0.55))
                        }
                    }
                }
            } compactLeading: {
                HStack(spacing: 4) {
                    Circle().fill(Color(hex: a.awayColor)).frame(width: 8, height: 8)
                    Text("\(a.awayAbbreviation) \(s.awayScore)").font(.caption.weight(.bold).monospacedDigit())
                }
            } compactTrailing: {
                HStack(spacing: 4) {
                    Text("\(s.homeScore) \(a.homeAbbreviation)").font(.caption.weight(.bold).monospacedDigit())
                    Circle().fill(Color(hex: a.homeColor)).frame(width: 8, height: 8)
                }
            } minimal: {
                Text("\(s.awayScore)-\(s.homeScore)")
                    .font(.caption2.weight(.heavy).monospacedDigit())
                    .foregroundStyle(s.status == .live ? Theme.live : .white)
            }
            .widgetURL(a.deepLink)
            .keylineTint(s.status == .live ? Theme.live : Theme.ice)
        }
    }
}

private struct LockScreenView: View {
    let context: ActivityViewContext<GameActivityAttributes>

    var body: some View {
        let a = context.attributes
        let s = context.state
        VStack(spacing: 10) {
            HStack(alignment: .center) {
                TeamColumn(name: a.awayName, logoURL: a.awayLogoURL, abbreviation: a.awayAbbreviation, color: a.awayColor)
                Spacer()
                VStack(spacing: 4) {
                    HStack(spacing: 12) {
                        ScoreText(value: s.awayScore, dim: s.status == .final && s.awayScore < s.homeScore)
                        Text("–").font(.title2).foregroundStyle(.white.opacity(0.4))
                        ScoreText(value: s.homeScore, dim: s.status == .final && s.homeScore < s.awayScore)
                    }
                    StatusBadge(state: s)
                }
                Spacer()
                TeamColumn(name: a.homeName, logoURL: a.homeLogoURL, abbreviation: a.homeAbbreviation, color: a.homeColor)
            }
            if let event = s.lastEvent {
                HStack(spacing: 6) {
                    Image(systemName: "light.beacon.max.fill").font(.caption2).foregroundStyle(Theme.live)
                    Text(event).font(.caption).foregroundStyle(.white.opacity(0.85)).lineLimit(1)
                    Spacer(minLength: 0)
                    if let sa = s.awayShots, let sh = s.homeShots {
                        Text("SOG \(sa)–\(sh)").font(.caption2.monospacedDigit()).foregroundStyle(.white.opacity(0.55))
                    }
                }
            }
        }
        .padding(16)
        .foregroundStyle(.white)
    }
}

private struct TeamColumn: View {
    let name: String
    let logoURL: String?
    let abbreviation: String
    let color: String

    var body: some View {
        VStack(spacing: 6) {
            CachedTeamLogo(logoURL: logoURL, abbreviation: abbreviation, colorHex: color, size: 40)
            Text(name).font(.caption2.weight(.semibold)).lineLimit(1).frame(width: 84)
        }
    }
}

private struct ScoreText: View {
    let value: Int
    let dim: Bool

    var body: some View {
        Text("\(value)")
            .font(.system(size: 36, weight: .heavy, design: .rounded).monospacedDigit())
            .foregroundStyle(dim ? .white.opacity(0.5) : .white)
            .contentTransition(.numericText(value: Double(value)))
    }
}

private struct StatusBadge: View {
    let state: GameActivityAttributes.ContentState

    var body: some View {
        switch state.status {
        case .live:
            HStack(spacing: 4) {
                Circle().fill(Theme.live).frame(width: 6, height: 6)
                Text(state.statusText == "Live" ? "LIVE" : state.statusText)
            }
            .font(.caption2.weight(.bold).monospacedDigit())
            .foregroundStyle(Theme.live)
        case .final:
            Text(state.statusText.uppercased()).font(.caption2.weight(.bold)).foregroundStyle(.white.opacity(0.7))
        case .scheduled:
            Text(state.statusText).font(.caption2.weight(.semibold)).foregroundStyle(.white.opacity(0.7))
        case .postponed:
            Text("POSTPONED").font(.caption2.weight(.bold)).foregroundStyle(.orange)
        }
    }
}

private struct IslandTeam: View {
    let logoURL: String?
    let abbreviation: String
    let color: String
    let score: Int
    let dim: Bool
    var trailing = false

    var body: some View {
        HStack(spacing: 8) {
            if trailing { scoreText }
            CachedTeamLogo(logoURL: logoURL, abbreviation: abbreviation, colorHex: color, size: 34)
            if !trailing { scoreText }
        }
        .padding(.horizontal, 4)
    }

    private var scoreText: some View {
        Text("\(score)")
            .font(.system(size: 28, weight: .heavy, design: .rounded).monospacedDigit())
            .foregroundStyle(dim ? .white.opacity(0.5) : .white)
            .contentTransition(.numericText(value: Double(score)))
    }
}

// MARK: - Previews

#Preview("Lock Screen", as: .content, using: GameActivityAttributes.preview) {
    GameLiveActivity()
} contentStates: {
    GameActivityAttributes.ContentState(awayScore: 2, homeScore: 3, status: .live, statusText: "3rd 12:41",
                                        lastEvent: "EDI goal · Bode McConnell (3rd 4:19)", awayShots: 24, homeShots: 31)
    GameActivityAttributes.ContentState(awayScore: 2, homeScore: 4, status: .final, statusText: "Final",
                                        lastEvent: "EDI goal · Marcus Matyas (3rd 16:02)", awayShots: 29, homeShots: 35)
}

#Preview("Island", as: .dynamicIsland(.expanded), using: GameActivityAttributes.preview) {
    GameLiveActivity()
} contentStates: {
    GameActivityAttributes.ContentState(awayScore: 2, homeScore: 3, status: .live, statusText: "3rd 12:41",
                                        lastEvent: "EDI goal · Bode McConnell (3rd 4:19)", awayShots: 24, homeShots: 31)
}

extension GameActivityAttributes {
    static let preview = GameActivityAttributes(
        gameId: "1", awayName: "Grand Rapids", homeName: "Edina",
        awayAbbreviation: "GRR", homeAbbreviation: "EDI",
        awayColor: "#1F4E99", homeColor: "#2F5233", venue: "Braemar Arena")
}
