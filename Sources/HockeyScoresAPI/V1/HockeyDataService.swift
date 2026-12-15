import Foundation
import Vapor

/// Fetches, parses, caches and enriches data from SportsEngine and Follow The Puck.
///
/// Everything here is in-memory so the v1 API works without Postgres. Concurrent requests for the
/// same resource share one upstream fetch, and each resource has a TTL tuned to how often it changes.
actor HockeyDataService {
    private let client: any Client
    private let logger: Logger
    let config: SportsEngineConfig
    private let limiter: UpstreamLimiter

    private struct Entry { let value: any Sendable; let expires: Date }
    private var cache: [String: Entry] = [:]
    private var inFlight: [String: Task<any Sendable, any Error>] = [:]

    /// Team colors learned from box scores (SportsEngine only exposes them there).
    private var learnedColors: [String: String] = [:]

    init(client: any Client, logger: Logger, config: SportsEngineConfig = .fromEnvironment(),
         limiter: UpstreamLimiter = .fromEnvironment()) {
        self.client = client
        self.logger = logger
        self.config = config
        self.limiter = limiter
    }

    // MARK: - Public API

    func scoreboard(for day: DayKey) async throws -> Scoreboard {
        // This league instance only has games in its own season; answer other dates without asking upstream.
        guard config.seasonContains(day) else {
            return Scoreboard(date: day.description, games: [], updatedAt: Date())
        }
        let today = DayKey.today()
        let ttl: TimeInterval = day == today ? 20 : (day.startDate < today.startDate ? 6 * 3600 : 15 * 60)
        let raw: [RawGame] = try await cached("scoreboard:\(day)", ttl: ttl) { [config] in
            let html = try await self.fetch(config.scheduleURL(for: day))
            return try SportsEngineParser.parseScoreboard(html: html, day: day)
        }
        let directory = (try? await teamDirectory()) ?? [:]
        var games: [GameSummary] = []
        for g in raw {
            // Overlay fresher live data (clock/period) from a cached box score when we have one.
            if g.status != .final, let detail: RawGameDetail = peek("game:\(g.id)") {
                games.append(summary(from: detail.game, day: day, directory: directory, detail: detail))
            } else {
                games.append(summary(from: g, day: day, directory: directory, detail: nil))
            }
        }
        games.sort(by: Self.scoreboardOrder)
        return Scoreboard(date: day.description, games: games, updatedAt: Date())
    }

    func game(id: String) async throws -> GameDetail {
        let previous: RawGameDetail? = peek("game:\(id)")
        let ttl: TimeInterval = switch previous?.game.status {
        case .live: 15
        case .final: 3600
        default: 60
        }
        let raw: RawGameDetail = try await cached("game:\(id)", ttl: ttl) { [config] in
            let html = try await self.fetch(config.gameURL(id))
            return try SportsEngineParser.parseGame(html: html, id: id)
        }
        if let p = raw.game.away.pageId, let c = raw.awayColor { learnedColors[p] = c }
        if let p = raw.game.home.pageId, let c = raw.homeColor { learnedColors[p] = c }
        let directory = (try? await teamDirectory()) ?? [:]
        let day = raw.game.startTime.map(DayKey.init(date:)) ?? DayKey.today()
        return GameDetail(
            summary: summary(from: raw.game, day: day, directory: directory, detail: raw),
            periods: raw.periods, shots: raw.shots,
            awayShotsTotal: raw.awayShotsTotal, homeShotsTotal: raw.homeShotsTotal,
            scoring: raw.scoring, penalties: raw.penalties,
            awayBox: raw.awayBox, homeBox: raw.homeBox,
            sourceURL: config.gameURL(id), updatedAt: Date()
        )
    }

    func standings() async throws -> Standings {
        let confs = try await rawStandings()
        let directory = (try? await teamDirectory()) ?? [:]
        return Standings(
            season: config.seasonLabel,
            conferences: confs.map { c in
                Conference(name: c.name, rows: c.teams.map { t in
                    StandingRow(team: teamRef(RawTeam(pageId: t.pageId, name: t.name), directory: directory),
                                wins: t.wins, losses: t.losses, ties: t.ties, points: t.points,
                                goalsFor: t.goalsFor, goalsAgainst: t.goalsAgainst, overall: t.overall)
                })
            },
            updatedAt: Date()
        )
    }

    func teams(includeOutOfState: Bool = false) async throws -> [TeamInfo] {
        let directory = try await teamDirectory()
        return directory.values
            .filter { includeOutOfState || $0.isMinnesota }
            .map(teamInfo)
            .sorted { $0.team.name < $1.team.name }
    }

    func team(id: String) async throws -> TeamDetail {
        let directory = try await teamDirectory()
        guard let entry = directory[id] else { throw Abort(.notFound, reason: "Unknown team \(id)") }
        var schedule: [TeamScheduleGame] = []
        if let instance = entry.teamInstanceId {
            let raw: [RawTeamScheduleGame] = try await cached("teamSchedule:\(instance)", ttl: 10 * 60) { [config] in
                let html = try await self.fetch(config.teamScheduleURL(teamInstance: instance))
                return try SportsEngineParser.parseTeamSchedule(html: html, seasonStartYear: config.seasonStartYear)
            }
            schedule = raw.map { g in
                TeamScheduleGame(
                    gameId: g.gameId, date: g.date?.description ?? "", isHome: g.isHome,
                    opponent: teamRef(g.opponent, directory: directory),
                    result: g.result, teamScore: g.teamScore, opponentScore: g.opponentScore,
                    status: g.status, statusText: g.statusText, venue: g.venue
                )
            }
        }
        let news = (try? await news(search: entry.name, limit: 8)) ?? []
        return TeamDetail(info: teamInfo(entry), schedule: schedule, news: news)
    }

    /// News merged from every source (or one, via `sourceId`), newest first.
    ///
    /// Each page takes `limit` posts from each source and merges them, so pages are ordered
    /// within themselves; a source that's down is skipped rather than failing the whole feed.
    func news(search: String? = nil, limit: Int = 20, page: Int = 1, sourceId: String? = nil) async throws -> [NewsArticle] {
        let perPage = max(1, min(limit, 50))
        let sources = NewsSource.all.filter { sourceId == nil || $0.id == sourceId }
        guard !sources.isEmpty else { throw Abort(.badRequest, reason: "Unknown news source \(sourceId ?? "")") }

        var merged: [NewsArticle] = []
        var failures: [any Error] = []
        await withTaskGroup(of: Result<[NewsArticle], any Error>.self) { group in
            for source in sources {
                group.addTask {
                    do {
                        switch source {
                        case .wordpress(let wp):
                            let key = "news:\(wp.id):\(search ?? ""):\(perPage):\(page)"
                            return .success(try await self.cached(key, ttl: 10 * 60) {
                                try wp.decode(try await self.fetchData(wp.postsURL(search: search, perPage: perPage, page: page)))
                            })
                        case .rss(let rss):
                            return .success(try await self.rssArticles(rss, search: search, perPage: perPage, page: page))
                        }
                    } catch {
                        return .failure(error)
                    }
                }
            }
            for await result in group {
                switch result {
                case .success(let items): merged += items
                case .failure(let error): failures.append(error)
                }
            }
        }
        // WordPress returns 400 for a page past the end; treat "every source failed" as an error only on page 1.
        if merged.isEmpty, let first = failures.first, page == 1 { throw first }
        for f in failures { logger.warning("News source failed: \(f)") }
        merged.sort { $0.publishedAt > $1.publishedAt }
        return merged
    }

    static let newsSources: [NewsSourceInfo] = NewsSource.all.map {
        NewsSourceInfo(id: $0.id, name: $0.name, url: $0.baseURL)
    }

    /// An RSS feed is one fixed list, so we fetch it once (cached), then search and page locally.
    private func rssArticles(_ source: RSSNewsSource, search: String?, perPage: Int, page: Int) async throws -> [NewsArticle] {
        let all: [NewsArticle] = try await cached("rss:\(source.id)", ttl: 15 * 60) {
            // The homepage advertises the feed URL; re-discover it daily since it changes with the season.
            let feedURL: String = try await self.cached("rssFeedURL:\(source.id)", ttl: 24 * 3600) {
                guard let url = try source.discoverFeedURL(homepageHTML: try await self.fetch(source.baseURL + "/")) else {
                    throw Abort(.badGateway, reason: "\(source.name) doesn't advertise an RSS feed")
                }
                return url
            }
            return try source.parse(try await self.fetch(feedURL))
        }
        let filtered = search.map { s in all.filter { RSSNewsSource.matches($0, search: s) } } ?? all
        return Array(filtered.sorted { $0.publishedAt > $1.publishedAt }.dropFirst((page - 1) * perPage).prefix(perPage))
    }

    /// Raw box score access for the live poller (shares the cache).
    func rawGame(id: String) async throws -> RawGameDetail {
        _ = try await game(id: id)
        guard let raw: RawGameDetail = peek("game:\(id)") else { throw Abort(.internalServerError) }
        return raw
    }

    // MARK: - Team directory

    struct DirectoryEntry: Sendable {
        let pageId: String
        let teamInstanceId: String?
        let name: String
        let conference: String?
        let overall: String?
        let seLogo: String?
        let ftp: FollowThePuck.DirectoryTeam?
        let isMinnesota: Bool
    }

    /// Keyed by SportsEngine page id.
    func teamDirectory() async throws -> [String: DirectoryEntry] {
        try await cached("directory", ttl: 30 * 60) {
            let confs = try await self.rawStandings()
            // FTP's robots.txt asks for a 3s crawl delay; we fetch their directory at most once a day.
            let ftpTeams: [FollowThePuck.DirectoryTeam] = (try? await self.cached("ftpDirectory", ttl: 24 * 3600) {
                let html = try await self.fetch("\(FollowThePuck.baseURL)/teams/")
                return try FollowThePuck.parseDirectory(html: html)
            }) ?? []
            let ftpByName = Dictionary(ftpTeams.map { (FollowThePuck.normalize($0.name), $0) }, uniquingKeysWith: { a, _ in a })
            /// Exact normalized match, else a unique containment match
            /// ("Westonka" ↔ "Mound Westonka", "Sartell" ↔ "Sartell-St. Stephen").
            func ftpMatch(_ name: String) -> FollowThePuck.DirectoryTeam? {
                let n = FollowThePuck.normalize(name)
                if let exact = ftpByName[n] { return exact }
                guard n.count >= 5 else { return nil }
                let candidates = ftpByName.filter { $0.key.contains(n) || n.contains($0.key) }
                return candidates.count == 1 ? candidates.first?.value : nil
            }
            var out: [String: DirectoryEntry] = [:]
            for c in confs {
                let outOfState = c.name.lowercased().contains("out of state")
                for t in c.teams where !t.pageId.isEmpty {
                    out[t.pageId] = DirectoryEntry(
                        pageId: t.pageId, teamInstanceId: t.teamInstanceId, name: t.name,
                        conference: c.name, overall: t.overall,
                        seLogo: t.logoURL.flatMap { $0.contains("/app_images/") ? nil : $0 },
                        ftp: outOfState ? nil : ftpMatch(t.name),
                        isMinnesota: !outOfState
                    )
                }
            }
            return out
        }
    }

    private func rawStandings() async throws -> [RawConference] {
        try await cached("standings", ttl: 30 * 60) { [config] in
            let html = try await self.fetch(config.standingsURL)
            return try SportsEngineParser.parseStandings(html: html)
        }
    }

    private func teamInfo(_ e: DirectoryEntry) -> TeamInfo {
        TeamInfo(
            team: teamRef(RawTeam(pageId: e.pageId, name: e.name), directory: [e.pageId: e]),
            conference: e.ftp?.conference ?? e.conference,
            section: e.ftp?.section,
            classification: e.ftp?.classification,
            record: e.overall,
            ftpURL: e.ftp?.url
        )
    }

    // MARK: - Enrichment

    func teamRef(_ raw: RawTeam, directory: [String: DirectoryEntry], abbreviation: String? = nil,
                 color: String? = nil, logo: String? = nil) -> TeamRef {
        let entry = raw.pageId.flatMap { directory[$0] }
        return TeamRef(
            id: raw.pageId,
            name: raw.name,
            abbreviation: Self.abbreviation(for: raw.name),
            logoURL: entry?.ftp?.logoURL ?? entry?.seLogo ?? logo,
            color: color ?? raw.pageId.flatMap { learnedColors[$0] } ?? Self.fallbackColor(for: raw.name)
        )
    }

    private func summary(from g: RawGame, day: DayKey, directory: [String: DirectoryEntry],
                         detail: RawGameDetail?) -> GameSummary {
        GameSummary(
            id: g.id, date: day.description, startTime: g.startTime,
            status: g.status, statusText: g.statusText,
            away: teamRef(g.away, directory: directory, color: detail?.awayColor, logo: detail?.awayLogo),
            home: teamRef(g.home, directory: directory, color: detail?.homeColor, logo: detail?.homeLogo),
            awayScore: g.awayScore, homeScore: g.homeScore, venue: g.venue
        )
    }

    /// Live first, then upcoming by start time, then finals, then postponed.
    static func scoreboardOrder(_ a: GameSummary, _ b: GameSummary) -> Bool {
        func rank(_ s: GameStatus) -> Int {
            switch s { case .live: 0; case .scheduled: 1; case .final: 2; case .postponed: 3 }
        }
        if rank(a.status) != rank(b.status) { return rank(a.status) < rank(b.status) }
        return (a.startTime ?? .distantFuture, a.away.name) < (b.startTime ?? .distantFuture, b.away.name)
    }

    /// Compact scoreboard abbreviation: "Edina" → "EDI", "Lakeville South" → "LKS",
    /// "Hibbing/Chisholm" → "H/C", "St. Thomas Academy" → "STA".
    static func abbreviation(for name: String) -> String {
        let cleaned = name.replacingOccurrences(of: #"\(.*?\)"#, with: "", options: .regularExpression)
        if cleaned.contains("/") {
            let parts = cleaned.split(separator: "/").compactMap { $0.trimmingCharacters(in: .whitespaces).first }
            return parts.prefix(3).map { String($0).uppercased() }.joined(separator: "/")
        }
        let words = cleaned.split(whereSeparator: { $0 == " " || $0 == "-" }).map(String.init).filter { !$0.isEmpty }
        if words.count == 1 { return String(words[0].prefix(3)).uppercased() }
        if words.count == 2, !words[0].hasSuffix("."), words[1].count > 3 {
            // "Lakeville South" → "LKS", "Duluth East" → "DUE"
            let w0 = words[0].uppercased()
            return String(w0.prefix(1)) + String(w0.dropFirst().first(where: { !"AEIOU".contains($0) }) ?? "X") + String(words[1].prefix(1)).uppercased()
        }
        return words.prefix(4).compactMap { $0.first }.map { String($0).uppercased() }.joined()
    }

    /// Deterministic, readable fallback color when SportsEngine hasn't told us the team color yet.
    static func fallbackColor(for name: String) -> String {
        var hash: UInt64 = 5381
        for b in name.utf8 { hash = (hash &* 33) ^ UInt64(b) }
        let palette = ["#1F4E99", "#8A171B", "#0B6E4F", "#5B2A86", "#C25E00", "#1B6CA8",
                       "#7A1F3D", "#2F5233", "#B8860B", "#3D405B", "#9C2C2C", "#00587A"]
        return palette[Int(hash % UInt64(palette.count))]
    }

    // MARK: - Caching

    private func peek<T: Sendable>(_ key: String) -> T? {
        cache[key]?.value as? T
    }

    private func cached<T: Sendable>(_ key: String, ttl: TimeInterval,
                                     _ fetch: @escaping @Sendable () async throws -> T) async throws -> T {
        if let e = cache[key], e.expires > Date(), let v = e.value as? T { return v }
        if let task = inFlight[key] {
            guard let v = try await task.value as? T else { throw Abort(.internalServerError) }
            return v
        }
        let task = Task<any Sendable, any Error> { try await fetch() }
        inFlight[key] = task
        defer { inFlight[key] = nil }
        do {
            let value = try await task.value
            cache[key] = Entry(value: value, expires: Date().addingTimeInterval(ttl))
            guard let v = value as? T else { throw Abort(.internalServerError) }
            return v
        } catch {
            // Serve stale data rather than failing when the upstream site hiccups.
            if let stale = cache[key]?.value as? T {
                logger.warning("Serving stale \(key): \(error)")
                return stale
            }
            throw error
        }
    }

    // MARK: - HTTP

    private static let userAgent = "Barnburner/1.0 (+server)"

    private func fetchData(_ url: String) async throws -> Data {
        try await limiter.acquire(for: url)
        let res = try await client.get(URI(string: url), headers: ["User-Agent": Self.userAgent, "Accept": "*/*"])
        guard res.status == .ok, var body = res.body else {
            throw Abort(.badGateway, reason: "Upstream \(res.status.code) for \(url)")
        }
        return body.readData(length: body.readableBytes) ?? Data()
    }

    private func fetch(_ url: String) async throws -> String {
        String(decoding: try await fetchData(url), as: UTF8.self)
    }
}

extension Application {
    private struct HockeyDataKey: StorageKey { typealias Value = HockeyDataService }

    var hockeyData: HockeyDataService {
        get {
            guard let s = storage[HockeyDataKey.self] else { fatalError("HockeyDataService not configured; call configureV1(app)") }
            return s
        }
        set { storage[HockeyDataKey.self] = newValue }
    }
}
