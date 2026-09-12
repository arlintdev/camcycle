import CoreGraphics
import Foundation
import ImageIO
import os.log

private let log = Logger(subsystem: CamCycleConstants.appBundleIdentifier, category: "bookmark")

/// Remembers a user-chosen file across launches and reads it back as an image.
///
/// A path alone breaks when the file moves and, under a hardened runtime, may
/// not be readable at all after a relaunch; a bookmark follows the file and,
/// where macOS grants it, carries the user's consent with it. The security
/// scope is requested and treated as advisory: a non-sandboxed process may be
/// refused it, in which case a plain bookmark still does the following-the-file
/// half of the job.
enum FileBookmark {

    static func make(for url: URL) throws -> Data {
        do {
            return try url.bookmarkData(
                options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil)
        } catch {
            log.info("security-scoped bookmark refused; storing a plain bookmark: \(error.localizedDescription, privacy: .public)")
            return try url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil)
        }
    }

    /// Resolves a stored bookmark. A stale bookmark — the file moved — is
    /// re-created so the caller can persist the fresh one.
    static func resolve(_ data: Data) -> (url: URL, refreshed: Data?)? {
        var isStale = false
        let url: URL
        do {
            url = try URL(
                resolvingBookmarkData: data, options: .withSecurityScope, relativeTo: nil,
                bookmarkDataIsStale: &isStale)
        } catch {
            do {
                url = try URL(
                    resolvingBookmarkData: data, options: [], relativeTo: nil, bookmarkDataIsStale: &isStale)
            } catch {
                log.error("bookmark could not be resolved: \(error.localizedDescription, privacy: .public)")
                return nil
            }
        }
        guard isStale else { return (url, nil) }
        let refreshed = try? withAccess(to: url) { try make(for: url) }
        return (url, refreshed)
    }

    /// Decodes the image downscaled to at most `maxPixelSize` on its longer
    /// side. A 48-megapixel photo is never needed at more than output size,
    /// and decoding it whole would hold hundreds of megabytes for a 720p card.
    static func loadImage(at url: URL, maxPixelSize: Int) -> CGImage? {
        withAccess(to: url) {
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else {
                log.error("no image source at \(url.lastPathComponent, privacy: .public)")
                return nil
            }
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceShouldCacheImmediately: true,
                kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
            ]
            return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
        }
    }

    /// Brackets `body` with the security scope when the URL carries one.
    /// `startAccessingSecurityScopedResource` returns false for a plain URL,
    /// which is not an error here — the file is then simply read directly.
    private static func withAccess<Result>(to url: URL, _ body: () throws -> Result) rethrows -> Result {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        return try body()
    }
}
