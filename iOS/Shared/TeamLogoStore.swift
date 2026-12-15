import CryptoKit
import SwiftUI
import UIKit

/// Team logos on disk, shared between the app and the widget extension through an App Group.
/// Live Activities can't load remote images, so the app downloads logos
/// (`TeamLogoStore.cache` in LiveActivities/TeamLogoDownloader.swift) and the widget reads them here.
enum TeamLogoStore {
    /// Must match the App Group in both targets' entitlements.
    static let appGroup = "group.com.barnburnerhockey.app"

    /// Files are stored at the largest size the Live Activity draws (40pt @3x). ActivityKit
    /// refuses to show images bigger than the activity itself, so never store originals.
    static let pixelSize = 120

    static func fileURL(for logoURL: String) -> URL? {
        let name = SHA256.hash(data: Data(logoURL.utf8)).map { String(format: "%02x", $0) }.joined()
        return FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroup)?
            .appending(path: "Library/Caches/TeamLogos/\(name).png")
    }

    static func isCached(_ logoURL: String) -> Bool {
        fileURL(for: logoURL).map { FileManager.default.fileExists(atPath: $0.path) } ?? false
    }

    static func image(for logoURL: String?) -> UIImage? {
        guard let logoURL, let file = fileURL(for: logoURL), let data = try? Data(contentsOf: file) else { return nil }
        return UIImage(data: data, scale: 3)
    }
}

/// A team's cached logo, or its monogram if the logo hasn't been downloaded.
struct CachedTeamLogo: View {
    let logoURL: String?
    let abbreviation: String
    let colorHex: String?
    var size: CGFloat = 36

    var body: some View {
        if let logo = TeamLogoStore.image(for: logoURL) {
            Image(uiImage: logo)
                .resizable()
                .scaledToFit()
                .frame(width: size, height: size)
                .accessibilityLabel(abbreviation)
        } else {
            TeamMonogram(abbreviation: abbreviation, colorHex: colorHex, size: size)
        }
    }
}
