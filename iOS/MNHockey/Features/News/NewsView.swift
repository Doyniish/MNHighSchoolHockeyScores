import SwiftUI

struct NewsView: View {
    @Environment(AppState.self) private var appState
    @State private var articles: [NewsArticle]?
    @State private var error: String?
    @State private var page = 1
    @State private var loadingMore = false
    @State private var reachedEnd = false
    @State private var safariURL: URL?

    var body: some View {
        NavigationStack {
            LoadState(value: articles, error: error, retry: { await load(reset: true) }) { articles in
                ScrollView {
                    LazyVStack(spacing: 12) {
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
                        Text("Stories from Follow The Puck · followthepuck.com")
                            .font(.caption2).foregroundStyle(Theme.textTertiary).padding(.top, 8)
                    }
                    .padding(16)
                }
                .refreshable { await load(reset: true) }
            }
            .background(Theme.background)
            .navigationTitle("News")
            .sheet(item: $safariURL) { SafariView(url: $0).ignoresSafeArea() }
        }
        .task { if articles == nil { await load(reset: true) } }
    }

    private func load(reset: Bool) async {
        do {
            let items = try await APIClient.shared.news(limit: 20, page: 1)
            articles = items
            page = 1
            reachedEnd = items.count < 20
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
        if let more = try? await APIClient.shared.news(limit: 20, page: page + 1) {
            page += 1
            let existing = Set(articles?.map(\.id) ?? [])
            articles?.append(contentsOf: more.filter { !existing.contains($0.id) })
            reachedEnd = more.count < 20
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
        let category = article.categories.first { $0 != "Hockey" } ?? article.categories.first ?? article.source
        HStack(spacing: 6) {
            Text(category.uppercased()).foregroundStyle(Theme.ice)
            Text("·").foregroundStyle(Theme.textTertiary)
            Text(article.publishedAt, format: .relative(presentation: .named)).foregroundStyle(Theme.textTertiary)
        }
        .font(.caption2.weight(.bold))
    }
}
