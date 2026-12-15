import APNS
import APNSCore
import Crypto
import Foundation
import Vapor
import VaporAPNS

// MARK: - Device registry

/// Stores device registrations and Live Activity push tokens.
///
/// Persisted as a JSON file (path from `DEVICE_STORE_PATH`, default `Storage/devices.json`) so the
/// v1 API and live updates run without Postgres. Swap for a Fluent model when you deploy with a DB.
actor DeviceStore {
    struct Snapshot: Codable {
        var devices: [String: DeviceRegistration] = [:]          // installationId → registration
        var activities: [String: Set<String>] = [:]              // gameId → activity push tokens
        var autoStarted: Set<String> = []                        // "installationId:gameId"
    }

    private var state = Snapshot()
    private let path: String
    private let logger: Logger

    init(path: String, logger: Logger) {
        self.path = path
        self.logger = logger
        if let data = FileManager.default.contents(atPath: path),
           let snap = try? JSONDecoder().decode(Snapshot.self, from: data) {
            state = snap
        }
    }

    func register(_ r: DeviceRegistration) { state.devices[r.installationId] = r; save() }
    func unregister(_ installationId: String) { state.devices[installationId] = nil; save() }

    func addActivity(gameId: String, token: String) {
        state.activities[gameId, default: []].insert(token); save()
    }
    func removeActivity(gameId: String, token: String) {
        state.activities[gameId]?.remove(token)
        if state.activities[gameId]?.isEmpty == true { state.activities[gameId] = nil }
        save()
    }
    func endActivities(gameId: String) { state.activities[gameId] = nil; save() }

    func activityTokens(gameId: String) -> Set<String> { state.activities[gameId] ?? [] }
    func watchedGameIds() -> Set<String> { Set(state.activities.keys) }

    func devicesFollowing(teamIds: [String?]) -> [DeviceRegistration] {
        let ids = Set(teamIds.compactMap { $0 })
        return state.devices.values.filter { !ids.isDisjoint(with: $0.favoriteTeamIds) }
    }
    func followedTeamIds() -> Set<String> { Set(state.devices.values.flatMap(\.favoriteTeamIds)) }

    /// Returns true the first time it's called for a (device, game) pair.
    func markAutoStarted(installationId: String, gameId: String) -> Bool {
        state.autoStarted.insert("\(installationId):\(gameId)").inserted ? { save(); return true }() : false
    }

    /// Drop a token APNs told us is dead, wherever it appears.
    func purge(token: String) {
        for (gid, var set) in state.activities where set.contains(token) {
            set.remove(token)
            state.activities[gid] = set.isEmpty ? nil : set
        }
        for (id, d) in state.devices where d.deviceToken == token || d.pushToStartToken == token {
            state.devices[id] = DeviceRegistration(
                installationId: d.installationId,
                deviceToken: d.deviceToken == token ? nil : d.deviceToken,
                pushToStartToken: d.pushToStartToken == token ? nil : d.pushToStartToken,
                favoriteTeamIds: d.favoriteTeamIds, goalAlerts: d.goalAlerts, finalAlerts: d.finalAlerts,
                autoStartLiveActivities: d.autoStartLiveActivities)
        }
        save()
    }

    private func save() {
        do {
            let dir = (path as NSString).deletingLastPathComponent
            try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
            try JSONEncoder().encode(state).write(to: URL(fileURLWithPath: path), options: .atomic)
        } catch {
            logger.error("DeviceStore save failed: \(error)")
        }
    }
}

// MARK: - APNs

/// Thin wrapper over VaporAPNS. Disabled (logs only) unless these env vars are set:
///   APNS_KEY_ID, APNS_TEAM_ID, APNS_TOPIC (app bundle id),
///   APNS_PRIVATE_KEY (contents of the .p8) or APNS_PRIVATE_KEY_PATH, APNS_ENV=development|production
struct PushService: Sendable {
    let app: Application
    let topic: String?
    let enabled: Bool

    static func configure(_ app: Application) -> PushService {
        guard let keyId = Environment.get("APNS_KEY_ID"),
              let teamId = Environment.get("APNS_TEAM_ID"),
              let topic = Environment.get("APNS_TOPIC") else {
            app.logger.notice("APNs not configured — Live Activity/alert pushes will be logged, not sent.")
            return PushService(app: app, topic: Environment.get("APNS_TOPIC"), enabled: false)
        }
        let pem: String? = Environment.get("APNS_PRIVATE_KEY")
            ?? Environment.get("APNS_PRIVATE_KEY_PATH").flatMap { try? String(contentsOfFile: $0, encoding: .utf8) }
        guard let pem, let key = try? P256.Signing.PrivateKey(pemRepresentation: pem) else {
            app.logger.error("APNs private key missing or invalid — pushes disabled.")
            return PushService(app: app, topic: topic, enabled: false)
        }
        let isProduction = Vapor.Environment.get("APNS_ENV") == "production"
        let env: APNSEnvironment = isProduction ? APNSEnvironment.production : APNSEnvironment.development
        let config = APNSClientConfiguration(
            authenticationMethod: .jwt(privateKey: key, keyIdentifier: keyId, teamIdentifier: teamId),
            environment: env
        )
        app.apns.containers.use(config, eventLoopGroupProvider: .shared(app.eventLoopGroup),
                                responseDecoder: JSONDecoder(), requestEncoder: JSONEncoder(), as: .default)
        app.logger.notice("APNs enabled (\(isProduction ? "production" : "development")) for \(topic)")
        return PushService(app: app, topic: topic, enabled: true)
    }

    /// Returns false if the token is dead and should be purged.
    @discardableResult
    func updateActivity(token: String, state: GameActivityContentState, end: Bool, alert: String?) async -> Bool {
        guard enabled, let topic else {
            app.logger.info("[push:dry-run] activity \(end ? "end" : "update") \(token.prefix(8))… \(state.statusText) \(state.awayScore)-\(state.homeScore)")
            return true
        }
        let now = Int(Date().timeIntervalSince1970)
        let notification = APNSLiveActivityNotification(
            expiration: .timeIntervalSince1970InSeconds(now + 3600),
            priority: alert == nil ? .consideringDevicePower : .immediately,
            appID: topic,
            contentState: state,
            event: end ? .end : .update,
            timestamp: now,
            dismissalDate: end ? .date(Date().addingTimeInterval(20 * 60)) : .none
        )
        return await send(token: token) {
            try await app.apns.client.sendLiveActivityNotification(notification, deviceToken: token)
        }
    }

    /// Push-to-start (iOS 17.2+): starts a Live Activity on a device with no app interaction.
    @discardableResult
    func startActivity(token: String, attributes: GameActivityAttributesPayload,
                       state: GameActivityContentState, title: String, body: String) async -> Bool {
        guard enabled, let topic else {
            app.logger.info("[push:dry-run] activity start \(token.prefix(8))… \(title)")
            return true
        }
        let now = Int(Date().timeIntervalSince1970)
        let notification = APNSStartLiveActivityNotification(
            expiration: .timeIntervalSince1970InSeconds(now + 3600),
            priority: .immediately,
            appID: topic,
            contentState: state,
            timestamp: now,
            attributes: attributes,
            attributesType: "GameActivityAttributes",
            alert: APNSAlertNotificationContent(title: .raw(title), body: .raw(body))
        )
        let request = APNSRequest(message: notification, deviceToken: token, pushType: .liveactivity,
                                  expiration: notification.expiration, priority: notification.priority,
                                  apnsID: nil, topic: notification.topic, collapseID: nil)
        return await send(token: token) { try await app.apns.client.send(request) }
    }

    @discardableResult
    func alert(token: String, title: String, body: String, gameId: String) async -> Bool {
        guard enabled, let topic else {
            app.logger.info("[push:dry-run] alert \(token.prefix(8))… \(title) — \(body)")
            return true
        }
        struct Payload: Encodable, Sendable { let gameId: String }
        let notification = APNSAlertNotification(
            alert: APNSAlertNotificationContent(title: .raw(title), body: .raw(body)),
            expiration: .timeIntervalSince1970InSeconds(Int(Date().timeIntervalSince1970) + 1800),
            priority: .immediately, topic: topic, payload: Payload(gameId: gameId),
            sound: .default, threadID: "game-\(gameId)"
        )
        return await send(token: token) {
            try await app.apns.client.sendAlertNotification(notification, deviceToken: token)
        }
    }

    private func send(token: String, _ op: () async throws -> APNSResponse) async -> Bool {
        do {
            _ = try await op()
            return true
        } catch let e as APNSError {
            let dead = e.responseStatus == 410 || e.reason == .badDeviceToken || e.reason == .unregistered
            app.logger.warning("APNs \(e.responseStatus) \(e.reason?.reason ?? "") for \(token.prefix(8))…")
            return !dead
        } catch {
            app.logger.warning("APNs send failed: \(error)")
            return true
        }
    }
}

// MARK: - Live poller

/// Polls SportsEngine while games are on, detects score/period changes, and fans out:
///  - Live Activity updates to every activity token registered for the game
///  - Push-to-start Live Activities for devices that follow a team when its game goes live
///  - Goal / final alerts for devices that follow either team
///
/// It only fetches box scores for games someone is following, to stay polite to SportsEngine.
actor LivePoller {
    private let data: HockeyDataService
    private let devices: DeviceStore
    private let push: PushService
    private let logger: Logger
    private var lastState: [String: GameActivityContentState] = [:]
    private var task: Task<Void, Never>?

    init(data: HockeyDataService, devices: DeviceStore, push: PushService, logger: Logger) {
        self.data = data
        self.devices = devices
        self.push = push
        self.logger = logger
    }

    func start() {
        guard task == nil else { return }
        task = Task { [weak self] in
            while !Task.isCancelled {
                let delay = await self?.tick() ?? 300
                try? await Task.sleep(for: .seconds(delay))
            }
        }
    }

    func stop() { task?.cancel(); task = nil }

    /// One polling pass. Returns seconds until the next pass.
    func tick() async -> Double {
        let board: Scoreboard
        do { board = try await data.scoreboard(for: .today()) } catch {
            logger.warning("LivePoller scoreboard failed: \(error)")
            return 120
        }
        let now = Date()
        let watched = await devices.watchedGameIds()
        let followed = await devices.followedTeamIds()

        // A game is "active" if SportsEngine says live, or its start time has passed and it isn't final.
        let active = board.games.filter { g in
            g.status == .live || (g.status == .scheduled && (g.startTime.map { $0 <= now } ?? false))
        }
        let interesting = active.filter { g in
            watched.contains(g.id) || [g.away.id, g.home.id].contains { $0.map(followed.contains) ?? false }
        }
        // Also catch games that just went final so we can end their activities.
        let justFinished = board.games.filter { $0.status == .final && lastState[$0.id] != nil && lastState[$0.id]?.status != .final }

        for g in interesting + justFinished {
            await process(gameId: g.id)
        }

        // Poll fast while anything is live; otherwise wake up around the next puck drop.
        if !active.isEmpty { return 30 }
        let next = board.games.compactMap(\.startTime).filter { $0 > now }.min()
        if let next { return max(30, min(600, next.timeIntervalSince(now) - 60)) }
        return 600
    }

    private func process(gameId: String) async {
        guard let raw = try? await data.rawGame(id: gameId),
              let detail = try? await data.game(id: gameId) else { return }
        let s = detail.summary
        let lastGoal = raw.scoring.last
        let state = GameActivityContentState(
            awayScore: s.awayScore ?? 0,
            homeScore: s.homeScore ?? 0,
            status: s.status,
            statusText: s.statusText,
            lastEvent: lastGoal.map { g in
                let abbr = g.isHome ? s.home.abbreviation : s.away.abbreviation
                return "\(abbr) goal · \(g.scorer.replacingOccurrences(of: #"^#\d+\s*"#, with: "", options: .regularExpression)) (\(g.period) \(g.clock))"
            },
            awayShots: detail.awayShotsTotal,
            homeShots: detail.homeShotsTotal
        )
        let previous = lastState[gameId]
        guard state != previous else { return }
        lastState[gameId] = state

        let isFinal = state.status == .final
        let goalScored = previous.map { state.awayScore + state.homeScore > $0.awayScore + $0.homeScore } ?? false
        let alertText = goalScored ? state.lastEvent : (isFinal ? "Final" : nil)

        // 1) Live Activity updates
        for token in await devices.activityTokens(gameId: gameId) {
            let alive = await push.updateActivity(token: token, state: state, end: isFinal, alert: alertText)
            if !alive { await devices.purge(token: token) }
        }
        if isFinal { await devices.endActivities(gameId: gameId) }

        // 2) Followers: auto-start activities + goal/final alerts
        let followers = await devices.devicesFollowing(teamIds: [s.away.id, s.home.id])
        let scoreLine = "\(s.away.name) \(state.awayScore), \(s.home.name) \(state.homeScore)"
        for d in followers {
            if state.status == .live, d.autoStartLiveActivities ?? true, let t = d.pushToStartToken,
               await devices.markAutoStarted(installationId: d.installationId, gameId: gameId) {
                let attrs = GameActivityAttributesPayload(
                    gameId: gameId, awayName: s.away.name, homeName: s.home.name,
                    awayAbbreviation: s.away.abbreviation, homeAbbreviation: s.home.abbreviation,
                    awayColor: s.away.color ?? "#3A3A3C", homeColor: s.home.color ?? "#3A3A3C", venue: s.venue,
                    awayLogoURL: s.away.logoURL, homeLogoURL: s.home.logoURL)
                if !(await push.startActivity(token: t, attributes: attrs, state: state,
                                              title: "\(s.away.name) at \(s.home.name)", body: "Puck drop! Follow live.")) {
                    await devices.purge(token: t)
                }
            }
            guard let token = d.deviceToken else { continue }
            if goalScored, d.goalAlerts ?? true, let event = state.lastEvent {
                if !(await push.alert(token: token, title: "GOAL — \(scoreLine)", body: event, gameId: gameId)) {
                    await devices.purge(token: token)
                }
            } else if isFinal, previous != nil, d.finalAlerts ?? true {
                if !(await push.alert(token: token, title: state.statusText, body: scoreLine, gameId: gameId)) {
                    await devices.purge(token: token)
                }
            }
        }
    }
}

// MARK: - App wiring

struct LiveServices: Sendable {
    let devices: DeviceStore
    let push: PushService
    let poller: LivePoller
}

extension Application {
    private struct LiveKey: StorageKey { typealias Value = LiveServices }
    var live: LiveServices {
        get {
            guard let s = storage[LiveKey.self] else { fatalError("LiveServices not configured; call configureV1(app)") }
            return s
        }
        set { storage[LiveKey.self] = newValue }
    }
}

/// Starts/stops the poller with the app lifecycle (skipped for `migrate` and other commands).
struct LivePollerLifecycle: LifecycleHandler {
    func didBootAsync(_ app: Application) async throws {
        guard Environment.get("LIVE_POLLER") != "off" else { return }
        await app.live.poller.start()
    }
    func shutdownAsync(_ app: Application) async {
        await app.live.poller.stop()
    }
}
