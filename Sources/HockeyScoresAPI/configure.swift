import NIOSSL
import Fluent
import FluentPostgresDriver
import Leaf
import Vapor

// configures your application
public func configure(_ app: Application) async throws {
    // Old web page in /Public (it calls the legacy /scores endpoints, so it goes with them)
    if legacyRoutesEnabled(app) {
        app.middleware.use(FileMiddleware(publicDirectory: app.directory.publicDirectory))
    }

    app.databases.use(DatabaseConfigurationFactory.postgres(configuration: .init(
        hostname: Environment.get("DATABASE_HOST") ?? "localhost",
        port: Environment.get("DATABASE_PORT").flatMap(Int.init(_:)) ?? SQLPostgresConfiguration.ianaPortNumber,
        username: Environment.get("DATABASE_USERNAME") ?? "vapor_username",
        password: Environment.get("DATABASE_PASSWORD") ?? "vapor_password",
        database: Environment.get("DATABASE_NAME") ?? "vapor_database",
        tls: .prefer(try .init(configuration: .clientDefault)))
    ), as: .psql)

    app.migrations.add(CreateTodo())
    app.migrations.add(CreateGame())
    app.migrations.add(CreateTeam())

    app.views.use(.leaf)

    // register routes
    if legacyRoutesEnabled(app) {
        try routes(app)
    } else {
        app.get { _ in "Barnburner API" }
    }

    // v1 API for the iOS app: SportsEngine scores + Follow The Puck news, live polling, APNs
    try configureV1(app)
}


/// The endpoints from before the `/v1` API (/scores, /stats, /ai, /teams, /todos and the old web page).
///
/// The iOS app doesn't use them, and several fetch source sites on every request without caching,
/// so they're off in production (the Fly.io deploy) and on everywhere else, e.g. `swift run ... serve`.
/// LEGACY_ROUTES=on or LEGACY_ROUTES=off overrides that.
func legacyRoutesEnabled(_ app: Application) -> Bool {
    switch Environment.get("LEGACY_ROUTES")?.lowercased() {
    case "on", "true", "1": return true
    case "off", "false", "0": return false
    default: return app.environment != .production
    }
}
