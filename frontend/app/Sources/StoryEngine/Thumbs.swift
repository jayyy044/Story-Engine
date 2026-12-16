import AppKit
import ImageIO
import SwiftUI

/// Small upright copies of photos, made by ImageIO straight from the originals
/// (JPEG, HEIC, PNG; EXIF rotation applied). Kept in memory, keyed by path + size.
final class ThumbCache: @unchecked Sendable {
    static let shared = ThumbCache()
    private let cache = NSCache<NSString, NSImage>()

    private func key(_ url: URL, _ px: Int) -> NSString { "\(px)|\(url.path)" as NSString }

    func cached(_ url: URL, _ px: Int) -> NSImage? { cache.object(forKey: key(url, px)) }

    /// Long side at most `px` pixels. nil if the file can't be read.
    func load(_ url: URL, _ px: Int) -> NSImage? {
        if let hit = cached(url, px) { return hit }
        guard let cg = Self.decode(url, px) else { return nil }
        let image = NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
        cache.setObject(image, forKey: key(url, px))
        return image
    }
}

extension ThumbCache {
    /// Long side at most `px` pixels, upright, decoded now. Not cached (the scan screen holds only what it shows).
    static func decode(_ url: URL, _ px: Int) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: px,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    /// The whole photo at its own pixel size, upright. Not cached (it's big).
    func loadFullSize(_ url: URL) -> NSImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let w = props[kCGImagePropertyPixelWidth] as? Int,
              let h = props[kCGImagePropertyPixelHeight] as? Int else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: max(w, h),
            kCGImageSourceShouldCacheImmediately: true,   // decode here, not on first draw
        ]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        return NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
    }
}

/// A photo, loaded off the main thread. Shows an empty hairline colour until ready.
struct Thumb: View {
    let url: URL
    let px: Int
    @State private var image: NSImage?

    init(url: URL, px: Int) {
        self.url = url
        self.px = px
        _image = State(initialValue: ThumbCache.shared.cached(url, px))
    }

    var body: some View {
        ZStack {
            if let image {
                Image(nsImage: image).resizable().interpolation(.high).aspectRatio(contentMode: .fit)
            } else {
                Rectangle().fill(Theme.hair)
            }
        }
        .task(id: url) {
            guard image == nil else { return }
            let (u, p) = (url, px)
            image = await Task.detached(priority: .userInitiated) { ThumbCache.shared.load(u, p) }.value
        }
    }
}
