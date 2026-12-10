import Vapor
import Fluent

struct TeamController: RouteCollection {
    func boot(routes: RoutesBuilder) throws {
        let teams = routes.grouped("teams")
        
        // GET /teams -> All teams
        teams.get { req async throws -> [TeamDTO] in
            let teamModels = try await Team.query(on: req.db).all()
            return teamModels.map { $0.toDTO() }
        }
        
        // POST /teams -> Create team
        teams.post { req async throws -> TeamDTO in
            let input = try req.content.decode(TeamDTO.self)
            let team = Team(
                name: input.name,
                logoURL: input.logoURL,
                dataSource: input.dataSource
            )
            try await team.save(on: req.db)
            return team.toDTO()
        }
        
        // GET /teams/search?q=name -> Search teams
        teams.get("search") { req async throws -> [TeamDTO] in
            if let q = try? req.query.get(String.self, at: "q"), !q.isEmpty {
                let teamModels = try await Team.query(on: req.db)
                    .filter(\.$name, .custom("ILIKE"), "%\(q)%")
                    .all()
                
                return teamModels.map { $0.toDTO() }
            }
            return []
        }
        
        // GET /teams/:id -> Get specific team
        teams.get(":id") { req async throws -> TeamDTO in
            guard let id = req.parameters.get("id", as: UUID.self),
                  let team = try await Team.find(id, on: req.db) else {
                throw Abort(.notFound)
            }
            return team.toDTO()
        }
        
        // POST /teams/refresh-logos -> Refresh all team logos from MN Hockey Hub
        teams.post("refresh-logos") { req async throws -> Response in
            try await TeamLogoScraper.updateTeamLogos(
                for: req.application,
                dataSource: "mn_hockey_hub",
                on: req.db
            )
            
            return Response(status: .ok, body: Response.Body(string: "{\"status\":\"updating\",\"message\":\"Team logos queued for update\"}"))
        }
    }
}

// Team stats with game history
struct TeamStatsWithLogo: Content, Codable {
    let team: TeamDTO
    let stats: TeamStats?  // Requires import from StatsController
    let recentGames: [ScoreItem]
}
