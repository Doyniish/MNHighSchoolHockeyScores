import Foundation
import SwiftSoup

/// A site that publishes news as an RSS 2.0 feed (e.g. SportsEngine sites like Legacy Hockey).
///
/// The feed URL is discovered from the homepage's `<link rel="alternate" type="application/rss+xml">`,
/// so it follows the site if the feed's parameters change (SportsEngine bakes team tag ids into it,
/// and those change every season).
///
/// Legacy Hockey's robots.txt allows general clients (`User-agent: *`) with
/// `Content-Signal: search=yes, ai-train=no, use=reference`. We show headlines and short excerpts
/// and always link back to the article, and never use the content for anything else.
struct RSSNewsSource: Sendable {
    let id: String
    let name: String
    let baseURL: String
    /// Used if the homepage doesn't advertise a feed.
    let fallbackFeedPath: String?

    static let legacyHockey = RSSNewsSource(
        id: "legacy", name: "Legacy Hockey", baseURL: "https://www.legacy.hockey", fallbackFeedPath: nil)

    // MARK: Feed discovery

    /// Finds the first RSS `<link rel="alternate">` on a homepage and makes it absolute.
    func discoverFeedURL(homepageHTML: String) throws -> String? {
        let doc = try SwiftSoup.parse(homepageHTML, baseURL)
        let link = try doc.select("link[rel=alternate][type=application/rss+xml]").array().first
        if let href = try link?.attr("href"), !href.isEmpty {
            return absolute(href)
        }
        return fallbackFeedPath.map(absolute)
    }

    private func absolute(_ href: String) -> String {
        if href.hasPrefix("http") { return href }
        if href.hasPrefix("//") { return "https:" + href }
        return baseURL + (href.hasPrefix("/") ? "" : "/") + href
    }

    // MARK: Parsing

    func parse(_ xml: String) throws -> [NewsArticle] {
        let doc = try SwiftSoup.parse(xml, baseURL, Parser.xmlParser())
        return try doc.select("item").array().compactMap { item -> NewsArticle? in
            func text(_ tag: String) throws -> String? {
                try item.getElementsByTag(tag).first()?.text().nilIfEmpty
            }
            guard let title = try text("title"), let link = try text("link") else { return nil }
            let descriptionHTML = try text("description") ?? ""
            let descriptionDoc = try? SwiftSoup.parseBodyFragment(descriptionHTML)
            let excerpt = SportsEngineParser.clean(try descriptionDoc?.text() ?? "")

            // Image: <enclosure type="image/*">, <media:content>/<media:thumbnail>, else first <img> in the description.
            var image: String?
            for enclosure in try item.getElementsByTag("enclosure").array()
            where (try enclosure.attr("type")).hasPrefix("image") {
                image = try enclosure.attr("url").nilIfEmpty
                break
            }
            if image == nil {
                for tag in ["media:content", "media:thumbnail"] {
                    if let url = try item.getElementsByTag(tag).first()?.attr("url").nilIfEmpty { image = url; break }
                }
            }
            if image == nil {
                image = try descriptionDoc?.select("img[src]").first()?.attr("src").nilIfEmpty
            }

            return NewsArticle(
                id: Self.articleId(link: link, guid: try text("guid")),
                title: FollowThePuck.decodeEntities(title),
                excerpt: excerpt.count > 280 ? String(excerpt.prefix(277)) + "…" : excerpt,
                url: link,
                imageURL: image.map(absolute),
                publishedAt: try text("pubDate").flatMap(Self.parseRFC822) ?? Date(),
                categories: try item.getElementsByTag("category").array().map { SportsEngineParser.clean(try $0.text()) }
                    .filter { !$0.isEmpty },
                source: name,
                sourceId: id
            )
        }
    }

    /// SportsEngine article links look like `/news_article/show/1371511`; use that number when present,
    /// otherwise a stable hash of the link/guid.
    static func articleId(link: String, guid: String?) -> Int {
        if let r = link.range(of: #"news_article/show/(\d+)"#, options: .regularExpression),
           let n = Int(link[r].split(separator: "/").last ?? "") {
            return n
        }
        var hash: UInt64 = 1469598103934665603   // FNV-1a, stable across runs (unlike hashValue)
        for b in (guid ?? link).utf8 { hash = (hash ^ UInt64(b)) &* 1099511628211 }
        return Int(hash & 0x7FFF_FFFF_FFFF)
    }

    static func parseRFC822(_ s: String) -> Date? {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        for format in ["EEE, dd MMM yyyy HH:mm:ss Z", "EEE, d MMM yyyy HH:mm:ss Z", "EEE, dd MMM yyyy HH:mm:ss zzz",
                       "dd MMM yyyy HH:mm:ss Z"] {
            f.dateFormat = format
            if let d = f.date(from: s) { return d }
        }
        return nil
    }

    /// RSS has no server-side search, so team pages filter locally by name.
    static func matches(_ article: NewsArticle, search: String) -> Bool {
        let needle = search.lowercased()
        return article.title.lowercased().contains(needle) || article.excerpt.lowercased().contains(needle)
    }
}

/// Every news source the API can merge.
enum NewsSource: Sendable {
    case wordpress(WordPressNewsSource)
    case rss(RSSNewsSource)

    static let all: [NewsSource] = [
        .wordpress(.followThePuck),
        .wordpress(.letsPlayHockey),
        .rss(.legacyHockey),
    ]

    var id: String {
        switch self { case .wordpress(let s): s.id; case .rss(let s): s.id }
    }
    var name: String {
        switch self { case .wordpress(let s): s.name; case .rss(let s): s.name }
    }
    var baseURL: String {
        switch self { case .wordpress(let s): s.baseURL; case .rss(let s): s.baseURL }
    }
}
