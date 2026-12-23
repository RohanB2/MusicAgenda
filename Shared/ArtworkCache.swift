import CryptoKit
import Foundation
import ImageIO
import SwiftUI

/// Album covers. Covers in the library are also kept in the shared folder,
/// so they show offline and the widget never has to download them.
actor ArtworkCache {
    static let shared = ArtworkCache()

    private let memory: NSCache<NSString, CGImage> = {
        let cache = NSCache<NSString, CGImage>()
        cache.totalCostLimit = 80 * 1024 * 1024
        return cache
    }()
    private var inFlight: [String: Task<Data?, Never>] = [:]

    /// iTunes returns a 100px cover; the same URL serves any size.
    nonisolated static func url(_ string: String?, size: Int) -> URL? {
        guard let string else { return nil }
        return URL(string: string.replacingOccurrences(of: "100x100bb", with: "\(size)x\(size)bb"))
    }

    nonisolated private static var folder: URL? {
        LibraryStore.containerURL?.appendingPathComponent("Artwork", isDirectory: true)
    }

    nonisolated private static func fileURL(for url: URL) -> URL? {
        let name = SHA256.hash(data: Data(url.absoluteString.utf8)).map { String(format: "%02x", $0) }.joined()
        return folder?.appendingPathComponent(name + ".jpg")
    }

    /// - Parameter keep: store the file permanently, for albums in the library.
    func image(for url: URL, maxPixels: Int, keep: Bool) async -> CGImage? {
        let key = "\(url.absoluteString)#\(maxPixels)" as NSString
        if let hit = memory.object(forKey: key) { return hit }
        guard let data = await data(for: url, keep: keep), let image = Self.decode(data, maxPixels: maxPixels) else { return nil }
        memory.setObject(image, forKey: key, cost: image.bytesPerRow * image.height)
        return image
    }

    func data(for url: URL, keep: Bool) async -> Data? {
        let file = Self.fileURL(for: url)
        if let file, let data = try? Data(contentsOf: file) { return data }

        let key = url.absoluteString
        let task = inFlight[key] ?? Task {
            let request = URLRequest(url: url, cachePolicy: .returnCacheDataElseLoad, timeoutInterval: 10)
            guard let (data, response) = try? await URLSession.shared.data(for: request),
                  (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
            return data
        }
        inFlight[key] = task
        let data = await task.value
        inFlight[key] = nil

        if keep, let data, let file, let folder = Self.folder {
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try? data.write(to: file, options: .atomic)
        }
        return data
    }

    private static func decode(_ data: Data, maxPixels: Int) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixels,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }
}
