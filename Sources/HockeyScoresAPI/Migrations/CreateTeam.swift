import Fluent

struct CreateTeam: AsyncMigration {
    func prepare(on database: Database) async throws {
        try await database.schema("teams")
            .id()
            .field("name", .string, .required)
            .field("logoURL", .string)
            .field("mnHockeyHubID", .string)
            .field("dataSource", .string, .required)
            .field("createdAt", .datetime)
            .field("updatedAt", .datetime)
            .unique(on: "name", "dataSource")  // Prevent duplicate team entries per source
            .create()
    }

    func revert(on database: Database) async throws {
        try await database.schema("teams").delete()
    }
}
