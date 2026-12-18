import Foundation

/// Which Apple push service this build's tokens belong to. Values match the server's `PushEnvironment`.
enum PushEnvironment: String, Codable, Sendable {
    case development, production

    /// Read from the signing profile rather than the build configuration, because a Release build run
    /// from Xcode still uses development. TestFlight and App Store builds use production: their profile says so,
    /// or they have none.
    static let current: PushEnvironment = {
        #if targetEnvironment(simulator)
        return .development
        #else
        guard let url = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision"),
              let data = try? Data(contentsOf: url) else { return .production }
        return from(profile: data)
        #endif
    }()

    /// The profile is a signed blob with a plain-text plist inside.
    static func from(profile data: Data) -> PushEnvironment {
        let text = String(decoding: data, as: UTF8.self)
        let pattern = #"<key>aps-environment</key>\s*<string>development</string>"#
        return text.range(of: pattern, options: .regularExpression) == nil ? .production : .development
    }
}
