import Vapor
import Fluent
import Foundation

struct TeamLogoScraper {
    private static let mnHockeyHubBaseURL = "https://stats.mnhockeyhub.com"
    
    /// Scrape team logo from MN Hockey Hub team page
    /// Team IDs can be found at: https://stats.mnhockeyhub.com/page/show/9233955-mshsl-2009-25-2025-2026-?subseason=954110
    /// Example: https://stats.mnhockeyhub.com/page/show/9234043-grand-rapids -> ID is 9234043
    static func scrapeTeamLogo(
        teamID: String,
        for app: Application
    ) async throws -> String? {
        let url = URI(string: "\(mnHockeyHubBaseURL)/page/show/\(teamID)")
        
        do {
            let response = try await app.client.get(url)
            guard response.status == .ok, var body = response.body else {
                app.logger.warning("Failed to fetch team page: status=\(response.status.code)")
                return nil
            }
            
            let bytes = body.readBytes(length: body.readableBytes) ?? []
            let html = String(decoding: bytes, as: UTF8.self)
            
            // Look for team logo in common patterns
            // Pattern 1: <img class="team-logo" src="...">
            if let logoURL = extractLogoFromHTML(html, pattern: #"<img[^>]*class="[^"]*team-logo[^"]*"[^>]*src="([^"]+)""#) {
                return logoURL
            }
            
            // Pattern 2: Look for team image in header
            if let logoURL = extractLogoFromHTML(html, pattern: #"<img[^>]*src="([^"]*team[^"]*\.(?:png|jpg|jpeg))"[^>]*>"#) {
                return logoURL
            }
            
            // Pattern 3: Generic team image
            if let logoURL = extractLogoFromHTML(html, pattern: #"<img[^>]*src="([^"]*images/team[^"]*)"[^>]*>"#) {
                return logoURL
            }
            
            // Pattern 4: Look in the page title/header area
            if let logoURL = extractLogoFromHTML(html, pattern: #"<div[^>]*class="[^"]*team-info[^"]*"[^>]*>.*?<img[^>]*src="([^"]+)"#) {
                return logoURL
            }
            
            app.logger.info("No logo found for team \(teamID)")
            return nil
            
        } catch {
            app.logger.error("Error scraping team logo for \(teamID): \(error.localizedDescription)")
            return nil
        }
    }
    
    private static func extractLogoFromHTML(_ html: String, pattern: String) -> String? {
        let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive, .dotMatchesLineSeparators])
        let range = NSRange(html.startIndex..., in: html)
        
        if let match = regex?.firstMatch(in: html, options: [], range: range),
           let captureRange = Range(match.range(at: 1), in: html) {
            let logoURL = String(html[captureRange])
            // Make relative URLs absolute
            if logoURL.hasPrefix("//") {
                return "https:" + logoURL
            } else if logoURL.hasPrefix("/") {
                return mnHockeyHubBaseURL + logoURL
            }
            return logoURL
        }
        return nil
    }
    
    /// Update team logos in database for all teams in a data source
    static func updateTeamLogos(
        for app: Application,
        dataSource: String,
        on db: Database
    ) async throws {
        // Map common team names to their MN Hockey Hub IDs
        // This is a known mapping of teams we've been tracking
        let knownTeams: [String: String] = [
            "grand rapids": "9234043",
            "mahtomedi": "9234061",
            "delano": "9234168",
            "moorhead": "9234053",
            "warroad": "9234057",
            "rosemount": "9234132",
            "lakeville south": "9234125",
            "edina": "9234033",
            "minnetonka": "9234034",
            "hibbing/chisholm": "9234046",
            "st. cloud cathedral": "9234995",
            "eden prairie": "9234032",
            "wayzata": "9234037",
            "bloomington jefferson": "9234069",
            "st. michael-albertville": "9234035",
            "eastview": "9234122",
            "woodbury": "9234148",
            "maple grove": "9234108",
            "andover": "9234100",
            "centennial": "9234103",
            "blaine": "9234102",
            "anoka": "9234101",
            "duluth east": "9234008",
            "hermantown": "9234045",
            "cloquet/esko/carlton": "9234039",
            "proctor": "9234047",
        ]
        
        for (teamName, mnHubID) in knownTeams {
            do {
                // Try to find existing team
                var team = try await Team.query(on: db)
                    .filter(\.$name, .equal, teamName)
                    .filter(\.$dataSource, .equal, dataSource)
                    .first()
                
                // Scrape logo
                let logoURL = try await scrapeTeamLogo(teamID: mnHubID, for: app)
                
                if team == nil {
                    // Create new team if doesn't exist
                    team = Team(
                        name: teamName,
                        logoURL: logoURL,
                        mnHockeyHubID: mnHubID,
                        dataSource: dataSource
                    )
                } else if let existingTeam = team {
                    // Update existing team
                    existingTeam.logoURL = logoURL
                    existingTeam.mnHockeyHubID = mnHubID
                    team = existingTeam
                }
                
                if let teamToSave = team {
                    try await teamToSave.save(on: db)
                    app.logger.info("Updated team logo for \(teamName)")
                }
            } catch {
                app.logger.warning("Failed to update logo for \(teamName): \(error.localizedDescription)")
            }
        }
    }
}
