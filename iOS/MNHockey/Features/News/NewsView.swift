import SwiftUI

/// News sources the server offers (`GET /v1/news/sources`). Kept static so the picker
/// renders immediately; ids must match `WordPressNewsSource` on the server.
enum NewsSourceFilter: String, CaseIterable, Identifiable {
    case all, ftp, lph, legacy
    var id: String { rawValue }

    var label: String {
        switch self {
        case .all: "All"
        case .ftp: "Follow The Puck"
        case .lph: "Let's Play Hockey"
        case .legacy: "Legacy Hockey"
        }
    }

    /// Dot color used to credit each publisher on article cards.
    static func color(forSourceId id: String) -> Color {
        switch id {
        case "lph": .orange
        case "legacy": Color(red: 0.55, green: 0.80, blue: 0.35)
        default: Theme.ice
        }
    }

    /// Value for `/v1/news?source=` (nil = every source).
    var apiValue: String? { self == .all ? nil : rawValue }
}

struct NewsView: View {
    @State private var source: NewsSourceFilter = .all
    @State private var articles: [NewsArticle]?
    @State private var error: String?
    @State private var page = 1
    @State private var loadingMore = false
    @State private var reachedEnd = false
    @State private var safariURL: URL?

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                SourceChips(selection: $source)
                    .padding(.bottom, 8)

                LoadState(value: articles, error: error, retry: load) { articles in
                    ScrollView {
                        LazyVStack(spacing: 12) {
                            if articles.isEmpty {
                                ContentUnavailableView("No stories", systemImage: "newspaper")
                                    .padding(.top, 60)
                            }
                            if let lead = articles.first {
                                LeadStory(article: lead).onTapGesture { safariURL = URL(string: lead.url) }
                            }
                            ForEach(articles.dropFirst()) { article in
                                NewsRow(article: article)
                                    .onTapGesture { safariURL = URL(string: article.url) }
                                    .onAppear {
                                        if article.id == articles.last?.id { Task { await loadMore() } }
                                    }
                            }
                            if loadingMore { ProgressView().padding() }
                            Text(footer)
                                .font(.caption2).foregroundStyle(Theme.textTertiary).padding(.top, 8)
                        }
                        .padding(16)
                    }
                    .refreshable { await load() }
                }
            }
            .background(Theme.background)
            .navigationTitle("News")
            .sheet(item: $safariURL) { SafariView(url: $0).ignoresSafeArea() }
        }
        .task(id: source) {
            articles = nil
            await load()
        }
    }

    private var footer: String {
        switch source {
        case .all: "Stories from Follow The Puck, Let's Play Hockey and Legacy Hockey"
        case .ftp: "Stories from followthepuck.com"
        case .lph: "Boys high school stories from letsplayhockey.com"
        case .legacy: "Stories from legacy.hockey"
        }
    }

    private func load() async {
        do {
            let items = try await APIClient.shared.news(source: source.apiValue, limit: 15, page: 1)
            articles = items
            page = 1
            reachedEnd = items.isEmpty
            error = nil
        } catch is CancellationError {
        } catch {
            if articles == nil { self.error = error.localizedDescription }
        }
    }

    private func loadMore() async {
        guard !loadingMore, !reachedEnd else { return }
        loadingMore = true
        defer { loadingMore = false }
        if let more = try? await APIClient.shared.news(source: source.apiValue, limit: 15, page: page + 1) {
            page += 1
            let existing = Set(articles?.map(\.id) ?? [])
            articles?.append(contentsOf: more.filter { !existing.contains($0.id) })
            reachedEnd = more.isEmpty
        } else {
            reachedEnd = true
        }
    }
}

private struct LeadStory: View {
    let article: NewsArticle

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            AsyncImage(url: article.imageURL.flatMap(URL.init(string:))) { image in
                image.resizable().scaledToFill()
            } placeholder: {
                Rectangle().fill(Theme.cardRaised)
            }
            .frame(height: 190)
            .clipped()
            VStack(alignment: .leading, spacing: 6) {
                CategoryLine(article: article)
                Text(article.title).font(.title3.weight(.bold)).foregroundStyle(Theme.textPrimary)
                Text(article.excerpt).font(.subheadline).foregroundStyle(Theme.textSecondary).lineLimit(3)
                SourceLine(article: article)
            }
            .padding(14)
        }
        .background(Theme.card)
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .contentShape(Rectangle())
    }
}

struct NewsRow: View {
    let article: NewsArticle

    var body: some View {
        Card(padding: 12) {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 5) {
                    CategoryLine(article: article)
                    Text(article.title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Theme.textPrimary)
                        .lineLimit(3)
                    Text(article.excerpt).font(.caption).foregroundStyle(Theme.textSecondary).lineLimit(2)
                    SourceLine(article: article)
                }
                Spacer(minLength: 0)
                AsyncImage(url: article.imageURL.flatMap(URL.init(string:))) { image in
                    image.resizable().scaledToFill()
                } placeholder: {
                    Rectangle().fill(Theme.cardRaised)
                }
                .frame(width: 84, height: 84)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
        }
        .contentShape(Rectangle())
    }
}

private struct CategoryLine: View {
    let article: NewsArticle

    var body: some View {
        let generic: Set<String> = ["Hockey", "News", "Featured", "Uncategorized"]
        let category = article.categories.first { !generic.contains($0) } ?? article.categories.first ?? "News"
        HStack(spacing: 6) {
            Text(category.uppercased()).foregroundStyle(Theme.ice)
            Text("·").foregroundStyle(Theme.textTertiary)
            Text(article.publishedAt, format: .relative(presentation: .named)).foregroundStyle(Theme.textTertiary)
        }
        .font(.caption2.weight(.bold))
        .lineLimit(1)
    }
}

/// Publisher credit on every card, so it's always clear whose reporting it is.
private struct SourceLine: View {
    let article: NewsArticle

    var body: some View {
        HStack(spacing: 5) {
            Circle()
                .fill(NewsSourceFilter.color(forSourceId: article.sourceId))
                .frame(width: 6, height: 6)
            Text(article.source)
        }
        .font(.caption2.weight(.semibold))
        .foregroundStyle(Theme.textSecondary)
        .padding(.top, 2)
    }
}

/// Scrollable source filter. Long publisher names don't fit a segmented control.
private struct SourceChips: View {
    @Binding var selection: NewsSourceFilter

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(NewsSourceFilter.allCases) { source in
                    let selected = source == selection
                    Button {
                        withAnimation(.snappy) { selection = source }
                    } label: {
                        HStack(spacing: 6) {
                            if source != .all {
                                Circle().fill(NewsSourceFilter.color(forSourceId: source.rawValue)).frame(width: 7, height: 7)
                            }
                            Text(source.label)
                        }
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 14).padding(.vertical, 8)
                        .foregroundStyle(selected ? Theme.background : Theme.textPrimary)
                        .background(selected ? Theme.ice : Theme.card, in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 16)
        }
    }
}
