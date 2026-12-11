import Foundation

/// A WordPress site whose public REST API (`/wp-json/wp/v2/posts`) we read for news.
/// Articles always link back to the publisher's site.
struct WordPressNewsSource: Sendable {
    /// Stable id used in the API (`/v1/news?source=`) and the app.
    let id: String
    let name: String
    let baseURL: String
    /// WordPress category ids to include (empty = all posts). Used to keep general hockey sites
    /// focused on Minnesota boys high school hockey.
    let categoryIds: [Int]

    /// Follow The Puck covers MN high school hockey exclusively, so we take everything.
    static let followThePuck = WordPressNewsSource(
        id: "ftp", name: "Follow The Puck", baseURL: "https://followthepuck.com", categoryIds: [])

    /// Let's Play Hockey covers all levels (Wild, PWHL, college, youth), so we filter to boys high school:
    /// High School Boys (27), Boys HS Hockey Recap (674), Class AA/A Boys State Tournament (369, 368),
    /// Class A/AA Boys Preview (670, 671), Class A/AA Boys Rankings (419, 416), Mr. Hockey (255).
    static let letsPlayHockey = WordPressNewsSource(
        id: "lph", name: "Let's Play Hockey", baseURL: "https://letsplayhockey.com",
        categoryIds: [27, 674, 369, 368, 670, 671, 419, 416, 255])

    static let all: [WordPressNewsSource] = [.followThePuck, .letsPlayHockey]

    func postsURL(search: String?, perPage: Int, page: Int) -> String {
        var url = "\(baseURL)/wp-json/wp/v2/posts?per_page=\(perPage)&page=\(page)&_embed=wp:featuredmedia,wp:term"
            + "&_fields=id,date_gmt,link,title,excerpt,_links,_embedded"
        if !categoryIds.isEmpty {
            url += "&categories=" + categoryIds.map(String.init).joined(separator: ",")
        }
        if let s = search, !s.isEmpty,
           let q = s.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) {
            url += "&search=\(q)"
        }
        return url
    }

    // MARK: Decoding

    private struct WPPost: Decodable {
        struct Rendered: Decodable { let rendered: String }
        struct Embedded: Decodable {
            struct Media: Decodable { let source_url: String? }
            struct Term: Decodable { let name: String }
            let media: [Media]?
            let terms: [[Term]]?
            enum CodingKeys: String, CodingKey {
                case media = "wp:featuredmedia"
                case terms = "wp:term"
            }
        }
        let id: Int
        let date_gmt: String
        let link: String
        let title: Rendered
        let excerpt: Rendered
        let _embedded: Embedded?
    }

    func decode(_ data: Data) throws -> [NewsArticle] {
        let posts = try JSONDecoder().decode([WPPost].self, from: data)
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
        return posts.map { p in
            NewsArticle(
                id: p.id,
                title: FollowThePuck.decodeEntities(p.title.rendered),
                excerpt: FollowThePuck.decodeEntities(
                    p.excerpt.rendered.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)),
                url: p.link,
                imageURL: p._embedded?.media?.first?.source_url,
                publishedAt: f.date(from: p.date_gmt) ?? Date(),
                categories: (p._embedded?.terms?.first ?? []).map { FollowThePuck.decodeEntities($0.name) },
                source: name,
                sourceId: id
            )
        }
    }
}
