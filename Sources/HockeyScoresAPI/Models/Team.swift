import Fluent
import Vapor

final class Team: Model, Content, @unchecked Sendable {
    static let schema = "teams"

    @ID(key: .id) var id: UUID?
    @Field(key: "name") var name: String
    @Field(key: "logoURL") var logoURL: String?
    @Field(key: "mnHockeyHubID") var mnHockeyHubID: String?  // For scraping logos
    @Field(key: "dataSource") var dataSource: String  // legacy_hockey, mn_hockey_hub, etc.
    @Timestamp(key: "createdAt", on: .create) var createdAt: Date?
    @Timestamp(key: "updatedAt", on: .update) var updatedAt: Date?

    init() { }

    init(
        name: String,
        logoURL: String? = nil,
        mnHockeyHubID: String? = nil,
        dataSource: String = "unknown"
    ) {
        self.name = name
        self.logoURL = logoURL
        self.mnHockeyHubID = mnHockeyHubID
        self.dataSource = dataSource
    }
}

// Team statistics with logo
struct TeamDTO: Content, Codable {
    let id: UUID?
    let name: String
    let logoURL: String?
    let dataSource: String
}

extension Team {
    func toDTO() -> TeamDTO {
        TeamDTO(
            id: id,
            name: name,
            logoURL: logoURL,
            dataSource: dataSource
        )
    }
}
