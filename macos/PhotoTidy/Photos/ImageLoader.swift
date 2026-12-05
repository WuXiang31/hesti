import Foundation

/// Loads previews once and keeps recent ones in memory, so scrolling back, moving to the next
/// photo or opening the viewer shows a picture straight away instead of a spinner. Requests for
/// the same picture while one is loading share that request. Used on the Mac and on iPhone.
@MainActor
final class ImageLoader {
    static let shared = ImageLoader()

    private let cache = NSCache<NSString, PlatformImage>()
    private var loading: [String: Task<PlatformImage?, Never>] = [:]

    private init() {
        cache.totalCostLimit = 150 * 1024 * 1024   // ~150 MB of decoded pixels
    }

    private func key(_ photo: PhotoItem, _ side: CGFloat) -> String { "\(photo.id)#\(Int(side))" }

    /// Already in memory (to show without a placeholder flash).
    func cached(_ photo: PhotoItem, side: CGFloat) -> PlatformImage? {
        cache.object(forKey: key(photo, side) as NSString)
    }

    /// The picture at this size, loading it if needed. nil if it can't be loaded (usually a
    /// photo kept only in iCloud, with no connection right now) — not remembered, so the next
    /// call tries again.
    func image(_ photo: PhotoItem, side: CGFloat) async -> PlatformImage? {
        let key = key(photo, side)
        if let image = cache.object(forKey: key as NSString) { return image }
        if let task = loading[key] { return await task.value }
        let task = Task { await photo.image(side: side) }
        loading[key] = task
        let image = await task.value
        loading[key] = nil
        if let image {
            let pixels = image.cgImageValue.map { $0.width * $0.height } ?? Int(side * side)
            cache.setObject(image, forKey: key as NSString, cost: pixels * 4)
        }
        return image
    }

    /// Starts loading pictures that are about to be shown.
    func prefetch(_ photos: [PhotoItem], side: CGFloat) {
        for photo in photos where cached(photo, side: side) == nil {
            Task { _ = await image(photo, side: side) }
        }
    }
}

/// Preview sizes (longest edge, in pixels), shared so screens reuse each other's cache.
enum PreviewSize {
    static let tile: CGFloat = 400
    static let card: CGFloat = 1200
    static let full: CGFloat = 2400
}
