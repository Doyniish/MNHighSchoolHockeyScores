import SafariServices
import SwiftUI

/// Team logo with a monogram placeholder (logos come from SportsEngine's CDN).
struct TeamLogo: View {
    let team: TeamRef
    var size: CGFloat = 36

    var body: some View {
        AsyncImage(url: team.logo, transaction: Transaction(animation: .easeOut(duration: 0.2))) { phase in
            switch phase {
            case .success(let image):
                image.resizable().scaledToFit()
            default:
                TeamMonogram(abbreviation: team.abbreviation, colorHex: team.color, size: size)
            }
        }
        .frame(width: size, height: size)
    }
}

/// Pulsing red "LIVE" marker.
struct LiveDot: View {
    @State private var pulse = false

    var body: some View {
        Circle()
            .fill(Theme.live)
            .frame(width: 7, height: 7)
            .overlay(Circle().stroke(Theme.live.opacity(0.5), lineWidth: 4).scaleEffect(pulse ? 2 : 1).opacity(pulse ? 0 : 1))
            .onAppear {
                withAnimation(.easeOut(duration: 1.2).repeatForever(autoreverses: false)) { pulse = true }
            }
    }
}

/// Status label for a game: live (red, with clock), scheduled (time), final.
struct GameStatusLabel: View {
    let game: GameSummary

    var body: some View {
        switch game.status {
        case .live:
            HStack(spacing: 6) {
                LiveDot()
                Text(game.statusText == "Live" ? "LIVE" : game.statusText)
                    .font(.caption.weight(.bold).monospacedDigit())
                    .foregroundStyle(Theme.live)
            }
        case .final:
            Text(game.statusText.uppercased())
                .font(.caption.weight(.semibold))
                .foregroundStyle(Theme.textSecondary)
        case .postponed:
            Text("PPD")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.orange)
        case .scheduled:
            Text(game.startTime.map { $0.formatted(date: .omitted, time: .shortened) } ?? game.statusText)
                .font(.caption.weight(.semibold).monospacedDigit())
                .foregroundStyle(Theme.textSecondary)
        }
    }
}

struct Card<Content: View>: View {
    var padding: CGFloat = 14
    @ViewBuilder var content: Content

    var body: some View {
        content
            .padding(padding)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}

struct SectionHeader: View {
    let title: String
    var trailing: String?

    var body: some View {
        HStack {
            Text(title.uppercased())
                .font(.caption.weight(.bold))
                .tracking(0.8)
                .foregroundStyle(Theme.textSecondary)
            Spacer()
            if let trailing {
                Text(trailing).font(.caption).foregroundStyle(Theme.textTertiary)
            }
        }
        .padding(.horizontal, 4)
        .padding(.top, 8)
    }
}

/// Loading / error / empty wrapper for async screens.
struct LoadState<Value, Content: View>: View {
    let value: Value?
    let error: String?
    let retry: () async -> Void
    @ViewBuilder var content: (Value) -> Content

    var body: some View {
        if let value {
            content(value)
        } else if let error {
            ContentUnavailableView {
                Label("Couldn't load", systemImage: "wifi.exclamationmark")
            } description: {
                Text(error)
            } actions: {
                Button("Try Again") { Task { await retry() } }
                    .buttonStyle(.borderedProminent)
            }
        } else {
            ProgressView().controlSize(.large).frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

/// In-app browser for news articles and source links.
struct SafariView: UIViewControllerRepresentable {
    let url: URL

    func makeUIViewController(context: Context) -> SFSafariViewController {
        let vc = SFSafariViewController(url: url)
        vc.preferredControlTintColor = UIColor(Theme.ice)
        return vc
    }

    func updateUIViewController(_ vc: SFSafariViewController, context: Context) {}
}

extension URL: @retroactive Identifiable {
    public var id: String { absoluteString }
}
