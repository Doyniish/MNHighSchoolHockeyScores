import Vapor

/// `/v1` — the API the iOS app (and the web app) use.
///
///   GET    /v1/scoreboard?date=YYYY-MM-DD    games for a day (default: today, Central)
///   GET    /v1/games/:id                     box score: periods, shots, scoring, penalties, goalies
///   GET    /v1/standings                     conference standings
///   GET    /v1/teams                         team directory (section/class/conference/logo)
///   GET    /v1/teams/:id                     team info + season schedule + news
///   GET    /v1/news?team=&source=&limit=&page=  Follow The Puck + Let's Play Hockey + Legacy Hockey, newest first
///                                            (limit is per source; source=ftp|lph|legacy narrows it)
///   GET    /v1/news/sources                  available news sources
///   POST   /v1/devices                       register push tokens + favorite teams
///   DELETE /v1/devices/:installationId
///   POST   /v1/live-activities               register a Live Activity push token for a game
///   DELETE /v1/live-activities               body: same as POST
struct V1Controller: RouteCollection {
    func boot(routes: any RoutesBuilder) throws {
        let v1 = routes.grouped("v1").grouped(ClientRateLimitMiddleware.fromEnvironment())

        v1.get("scoreboard") { req async throws -> Response in
            let day: DayKey
            if let s = req.query[String.self, at: "date"] {
                guard let d = DayKey(string: s) else { throw Abort(.badRequest, reason: "date must be YYYY-MM-DD") }
                day = d
            } else {
                day = .today()
            }
            let board = try await req.application.hockeyData.scoreboard(for: day)
            return try await board.encodeResponse(for: req).cacheControl(maxAge: day == .today() ? 15 : 300)
        }

        v1.get("games", ":id") { req async throws -> Response in
            guard let id = req.parameters.get("id"), id.allSatisfy(\.isNumber) else { throw Abort(.badRequest) }
            let game = try await req.application.hockeyData.game(id: id)
            return try await game.encodeResponse(for: req).cacheControl(maxAge: game.summary.status == .live ? 10 : 120)
        }

        v1.get("standings") { req async throws -> Response in
            try await req.application.hockeyData.standings().encodeResponse(for: req).cacheControl(maxAge: 600)
        }

        v1.get("teams") { req async throws -> Response in
            let all = req.query[Bool.self, at: "all"] ?? false
            return try await req.application.hockeyData.teams(includeOutOfState: all)
                .encodeResponse(for: req).cacheControl(maxAge: 3600)
        }

        v1.get("teams", ":id") { req async throws -> Response in
            guard let id = req.parameters.get("id"), id.allSatisfy(\.isNumber) else { throw Abort(.badRequest) }
            return try await req.application.hockeyData.team(id: id).encodeResponse(for: req).cacheControl(maxAge: 300)
        }

        v1.get("news") { req async throws -> Response in
            let team = req.query[String.self, at: "team"]
            let limit = req.query[Int.self, at: "limit"] ?? 20
            let page = max(1, req.query[Int.self, at: "page"] ?? 1)
            let source = req.query[String.self, at: "source"].flatMap { $0.isEmpty || $0 == "all" ? nil : $0 }
            return try await req.application.hockeyData.news(search: team, limit: limit, page: page, sourceId: source)
                .encodeResponse(for: req).cacheControl(maxAge: 300)
        }

        v1.get("news", "sources") { req async throws -> [NewsSourceInfo] in
            HockeyDataService.newsSources
        }

        v1.post("devices") { req async throws -> HTTPStatus in
            let reg = try req.content.decode(DeviceRegistration.self)
            guard !reg.installationId.isEmpty, reg.installationId.count <= 64 else { throw Abort(.badRequest) }
            try validateToken(reg.deviceToken)
            try validateToken(reg.pushToStartToken)
            await req.application.live.devices.register(reg)
            return .noContent
        }

        v1.delete("devices", ":installationId") { req async throws -> HTTPStatus in
            guard let id = req.parameters.get("installationId") else { throw Abort(.badRequest) }
            await req.application.live.devices.unregister(id)
            return .noContent
        }

        v1.post("live-activities") { req async throws -> HTTPStatus in
            let reg = try req.content.decode(LiveActivityRegistration.self)
            try validateToken(reg.pushToken)
            guard reg.gameId.allSatisfy(\.isNumber) else { throw Abort(.badRequest) }
            await req.application.live.devices.addActivity(
                gameId: reg.gameId, token: reg.pushToken, environment: reg.pushEnvironment)
            return .noContent
        }

        v1.delete("live-activities") { req async throws -> HTTPStatus in
            let reg = try req.content.decode(LiveActivityRegistration.self)
            await req.application.live.devices.removeActivity(gameId: reg.gameId, token: reg.pushToken)
            return .noContent
        }
    }

    private func validateToken(_ token: String?) throws {
        guard let token else { return }
        // APNs device tokens are 64 hex chars today, but ActivityKit tokens are much longer and
        // Apple doesn't guarantee lengths, so only bound it loosely.
        guard (16...1024).contains(token.count), token.allSatisfy(\.isHexDigit) else {
            throw Abort(.badRequest, reason: "Push tokens must be hex strings")
        }
    }
}

private extension Response {
    func cacheControl(maxAge: Int) -> Response {
        headers.replaceOrAdd(name: .cacheControl, value: "public, max-age=\(maxAge)")
        return self
    }
}

/// Wire up the v1 data service, device store, APNs and live poller.
func configureV1(_ app: Application) throws {
    app.hockeyData = HockeyDataService(client: app.client, logger: app.logger)
    let devices = DeviceStore(
        path: Environment.get("DEVICE_STORE_PATH") ?? app.directory.workingDirectory + "Storage/devices.json",
        logger: app.logger
    )
    let push = PushService.configure(app)
    app.live = LiveServices(
        devices: devices,
        push: push,
        poller: LivePoller(data: app.hockeyData, devices: devices, push: push, logger: app.logger)
    )
    app.lifecycle.use(LivePollerLifecycle())
    try app.register(collection: V1Controller())
}
