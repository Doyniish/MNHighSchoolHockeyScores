import Foundation
import SwiftSoup
import Vapor

/// Follow The Puck (followthepuck.com) — Minnesota high school hockey coverage.
///
/// We only use what they publish for reuse:
///  - News via the public WordPress REST API (see `NewsSources.swift`), always linking back to the article.
///  - The team directory page (`/teams/`) for section/class/conference metadata and logos.
/// Their robots.txt disallows query-string pages (e.g. `/scores/?date=`), so scores come from SportsEngine.
enum FollowThePuck {
    static let baseURL = "https://followthepuck.com"
    static let sourceName = "Follow The Puck"

    struct DirectoryTeam: Sendable {
        let name: String
        let slug: String
        let url: String
        let logoURL: String?
        let section: String?          // "Section 6AA"
        let classification: String?   // "AA"
        let conference: String?
    }

    // MARK: Team directory

    static func parseDirectory(html: String) throws -> [DirectoryTeam] {
        let doc = try SwiftSoup.parse(html)
        return try doc.select("a.teamcard").array().compactMap { card in
            let href = try card.attr("href")
            let name = SportsEngineParser.clean(try card.select(".teamcard-name").first()?.text() ?? "")
            guard !name.isEmpty else { return nil }
            let meta = SportsEngineParser.clean(try card.select(".teamcard-meta").first()?.text() ?? "")
            let parts = meta.components(separatedBy: "·").map { SportsEngineParser.clean($0) }
            let section = parts.first(where: { $0.hasPrefix("Section") })
            let classification = section.flatMap { s -> String? in
                if s.hasSuffix("AA") { return "AA" }
                if s.hasSuffix("A") { return "A" }
                return nil
            }
            let conference = parts.first(where: { !$0.hasPrefix("Section") })
            let slug = href.split(separator: "/").last.map(String.init) ?? ""
            return DirectoryTeam(
                name: name, slug: slug, url: href,
                logoURL: try card.select("img").first()?.attr("src").nilIfEmpty,
                section: section, classification: classification, conference: conference
            )
        }
    }

    static func decodeEntities(_ s: String) -> String {
        // SwiftSoup handles the full HTML entity table (&#8217;, &amp;, &hellip; ...).
        let text = (try? SwiftSoup.parse(s).text()) ?? s
        return SportsEngineParser.clean(text)
    }

    /// Normalize names so "St. Thomas Academy" (FTP) matches "St. Thomas Academy" (SE),
    /// "Hibbing/Chisholm" matches "Hibbing-Chisholm", etc.
    static func normalize(_ name: String) -> String {
        name.lowercased()
            .replacingOccurrences(of: "saint ", with: "st. ")
            .replacingOccurrences(of: "&", with: "and")
            .replacingOccurrences(of: #"[^a-z0-9]"#, with: "", options: .regularExpression)
    }
}
