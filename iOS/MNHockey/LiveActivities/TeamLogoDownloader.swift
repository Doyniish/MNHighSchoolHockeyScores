import Foundation
import ImageIO
import UniformTypeIdentifiers

extension TeamLogoStore {
    /// Downloads any logos that aren't on disk yet. Failures are skipped; the widget falls back to a monogram.
    /// Returns true if at least one new logo was saved.
    @discardableResult
    static func cache(_ logoURLs: [String?], timeout: TimeInterval = 30) async -> Bool {
        let missing = Set(logoURLs.compactMap { $0 }).filter { !isCached($0) }
        return await withTaskGroup(of: Bool.self) { group in
            for url in missing {
                group.addTask { await download(url, timeout: timeout) }
            }
            return await group.reduce(false) { $0 || $1 }
        }
    }

    /// Caches logos for the favorite teams and everyone they play, so activities the server
    /// starts while the app is closed have logos from the first frame.
    static func prefetch(favoriteTeamIds: Set<String>) async {
        for id in favoriteTeamIds {
            guard !Task.isCancelled, let detail = try? await APIClient.shared.team(id: id) else { continue }
            await cache([detail.info.team.logoURL] + detail.schedule.map(\.opponent.logoURL))
        }
    }

    private static func download(_ logoURL: String, timeout: TimeInterval) async -> Bool {
        guard let url = URL(string: logoURL), let file = fileURL(for: logoURL) else { return false }
        // Same session and cache as AsyncImage, so logos already on screen don't download twice.
        let request = URLRequest(url: url, cachePolicy: .returnCacheDataElseLoad, timeoutInterval: timeout)
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let png = thumbnail(data) else { return false }
        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            // Readable while the phone is locked, which is when the Lock Screen needs it.
            try png.write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            return true
        } catch {
            return false
        }
    }

    private static func thumbnail(_ data: Data) -> Data? {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: pixelSize,
        ]
        let output = NSMutableData()
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
              let destination = CGImageDestinationCreateWithData(output, UTType.png.identifier as CFString, 1, nil)
        else { return nil }
        CGImageDestinationAddImage(destination, image, nil)
        return CGImageDestinationFinalize(destination) ? output as Data : nil
    }
}
