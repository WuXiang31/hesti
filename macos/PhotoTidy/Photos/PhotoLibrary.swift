#if canImport(AppKit)
import AppKit
/// NSImage on the Mac, UIImage on iPhone.
typealias PlatformImage = NSImage
#else
import UIKit
// presentLimitedLibraryPicker(from:) lives in PhotosUI, not Photos.
import PhotosUI
typealias PlatformImage = UIImage
#endif
import ImageIO
import Photos

/// Thin wrapper around PhotoKit.
///
/// Important for people who are short on disk space: we only ever request small previews,
/// never the full-size originals, so iCloud "Optimize Mac Storage" libraries don't fill up.
enum PhotoLibrary {
    static func authorizationStatus() -> PHAuthorizationStatus {
        PHPhotoLibrary.authorizationStatus(for: .readWrite)
    }

    static func requestAccess() async -> PHAuthorizationStatus {
        await PHPhotoLibrary.requestAuthorization(for: .readWrite)
    }

    #if os(iOS)
    /// With "Selected Photos" access: lets you add (or remove) photos Hesti may see.
    @MainActor
    static func chooseMorePhotos() {
        let scene = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive }
        guard var top = scene?.keyWindow?.rootViewController else { return }
        while let presented = top.presentedViewController { top = presented }
        PHPhotoLibrary.shared().presentLimitedLibraryPicker(from: top)
    }
    #endif

    /// All still photos (videos excluded), oldest first.
    static func fetchPhotos() -> [PHAsset] {
        let options = PHFetchOptions()
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: true)]
        let result = PHAsset.fetchAssets(with: .image, options: options)
        var assets: [PHAsset] = []
        assets.reserveCapacity(result.count)
        result.enumerateObjects { asset, _, _ in assets.append(asset) }
        return assets
    }

    /// IDs of photos that are in any of your own albums, except the ones photo-tidy manages.
    static func idsInUserAlbums(excluding names: Set<String>) -> Set<String> {
        var ids = Set<String>()
        let albums = PHAssetCollection.fetchAssetCollections(with: .album, subtype: .albumRegular, options: nil)
        albums.enumerateObjects { album, _, _ in
            if let title = album.localizedTitle, names.contains(title) { return }
            let assets = PHAsset.fetchAssets(in: album, options: nil)
            assets.enumerateObjects { asset, _, _ in ids.insert(asset.localIdentifier) }
        }
        return ids
    }

    static func album(named name: String) -> PHAssetCollection? {
        var found: PHAssetCollection?
        let albums = PHAssetCollection.fetchAssetCollections(with: .album, subtype: .albumRegular, options: nil)
        albums.enumerateObjects { album, _, stop in
            if album.localizedTitle == name {
                found = album
                stop.pointee = true
            }
        }
        return found
    }

    /// A downscaled image, at most `side` points on its longest edge.
    static func image(for asset: PHAsset, side: CGFloat) async -> PlatformImage? {
        await withCheckedContinuation { continuation in
            let options = PHImageRequestOptions()
            options.deliveryMode = .highQualityFormat   // exactly one callback
            options.resizeMode = .fast
            options.isNetworkAccessAllowed = true      // small derivatives only, never the original
            options.isSynchronous = false
            options.version = .current
            PHImageManager.default().requestImage(
                for: asset,
                targetSize: CGSize(width: side, height: side),
                contentMode: .aspectFit,
                options: options
            ) { image, _ in
                continuation.resume(returning: image)
            }
        }
    }

    static func cgImage(for asset: PHAsset, side: CGFloat) async -> CGImage? {
        guard let image = await image(for: asset, side: side) else { return nil }
        return image.cgImageValue
    }

    /// Original file name, e.g. "IMG_1234.HEIC".
    static func originalFilename(of asset: PHAsset) -> String {
        PHAssetResource.assetResources(for: asset).first?.originalFilename ?? ""
    }

    /// Bytes freed by deleting this photo (all its resources, e.g. a Live Photo's video too).
    static func fileSize(of asset: PHAsset) -> Int64 {
        PHAssetResource.assetResources(for: asset).reduce(Int64(0)) { total, resource in
            total + ((resource.value(forKey: "fileSize") as? NSNumber)?.int64Value ?? 0)
        }
    }

    /// Moves photos to Recently Deleted. macOS shows its own confirmation dialog first.
    static func delete(_ assets: [PHAsset]) async throws {
        try await PHPhotoLibrary.shared().performChanges {
            PHAssetChangeRequest.deleteAssets(assets as NSArray)
        }
    }

    /// Adds photos to an album, creating it if needed. Nothing is deleted.
    static func add(_ assets: [PHAsset], toAlbum name: String) async throws {
        let existing = album(named: name)
        try await PHPhotoLibrary.shared().performChanges {
            let request: PHAssetCollectionChangeRequest?
            if let existing {
                request = PHAssetCollectionChangeRequest(for: existing)
            } else {
                request = PHAssetCollectionChangeRequest.creationRequestForAssetCollection(withTitle: name)
            }
            request?.addAssets(assets as NSArray)
        }
    }
}

/// One photo Hesti looks at: from the Photos library, or an image file in a folder.
/// Everything outside this file works with these and doesn't care where a photo comes from.
struct PhotoItem: Identifiable {
    /// What's known about an image file without opening it fully (read while listing).
    struct FileInfo {
        var date: Date?
        var isScreenshot: Bool
        /// Has camera details (EXIF make), so it was taken, not saved from the web or a chat.
        var fromCamera: Bool
        var size: Int64
    }

    enum Source {
        case library(PHAsset)
        case file(URL, FileInfo)
    }

    let source: Source

    init(_ asset: PHAsset) {
        source = .library(asset)
    }

    init(file url: URL, info: FileInfo) {
        source = .file(url, info)
    }

    var id: String {
        switch source {
        case .library(let asset): return asset.localIdentifier
        case .file(let url, _): return "file:" + url.path
        }
    }

    /// The Photos library item, if it comes from there.
    var asset: PHAsset? {
        if case .library(let asset) = source { return asset }
        return nil
    }

    /// The image file, if it comes from a folder.
    var fileURL: URL? {
        if case .file(let url, _) = source { return url }
        return nil
    }

    /// Width ÷ height, when it's known without loading the image (library photos).
    var aspectRatio: CGFloat? {
        guard let asset, asset.pixelWidth > 0, asset.pixelHeight > 0 else { return nil }
        return CGFloat(asset.pixelWidth) / CGFloat(asset.pixelHeight)
    }

    var creationDate: Date? {
        switch source {
        case .library(let asset): return asset.creationDate
        case .file(_, let info): return info.date
        }
    }

    var isScreenshot: Bool {
        switch source {
        case .library(let asset): return asset.mediaSubtypes.contains(.photoScreenshot)
        case .file(_, let info): return info.isScreenshot
        }
    }

    var isFavorite: Bool {
        switch source {
        case .library(let asset): return asset.isFavorite
        case .file: return false
        }
    }

    /// Edited after it was taken.
    var isEdited: Bool {
        switch source {
        case .library(let asset): return asset.hasAdjustments
        case .file: return false
        }
    }

    /// Taken with a camera (nil: unknown, guess from the file name).
    var isFromCamera: Bool? {
        switch source {
        case .library: return nil
        case .file(_, let info): return info.fromCamera
        }
    }

    /// Original file name, e.g. "IMG_1234.HEIC".
    var filename: String {
        switch source {
        case .library(let asset): return PhotoLibrary.originalFilename(of: asset)
        case .file(let url, _): return url.lastPathComponent
        }
    }

    /// Bytes freed by deleting it.
    var fileSize: Int64 {
        switch source {
        case .library(let asset): return PhotoLibrary.fileSize(of: asset)
        case .file(_, let info): return info.size
        }
    }

    /// A downscaled image, at most `side` points on its longest edge.
    func image(side: CGFloat) async -> PlatformImage? {
        switch source {
        case .library(let asset):
            return await PhotoLibrary.image(for: asset, side: side)
        case .file:
            guard let image = await cgImage(side: side) else { return nil }
            return PlatformImage.from(image)
        }
    }

    func cgImage(side: CGFloat) async -> CGImage? {
        switch source {
        case .library:
            guard let image = await image(side: side) else { return nil }
            return image.cgImageValue
        case .file(let url, _):
            return await Task.detached(priority: .utility) { FolderLibrary.thumbnail(url, side: side) }.value
        }
    }

    /// Photos library items go to Recently Deleted (macOS asks first), files to the Trash.
    /// Returns the IDs that were actually removed.
    static func delete(_ items: [PhotoItem]) async throws -> Set<String> {
        var gone = Set<String>()
        let assets = items.compactMap(\.asset)
        if !assets.isEmpty {
            try await PhotoLibrary.delete(assets)
            gone.formUnion(assets.map(\.localIdentifier))
        }
        var firstError: Error?
        for item in items {
            guard let url = item.fileURL else { continue }
            do {
                try FileManager.default.trashItem(at: url, resultingItemURL: nil)
                gone.insert(item.id)
            } catch {
                firstError = firstError ?? error
            }
        }
        if gone.isEmpty, let firstError { throw firstError }
        return gone
    }
}

/// Image files in a folder (and its subfolders) you chose.
enum FolderLibrary {
    /// Still images only: no videos, and no RAW files (they're usually kept on purpose).
    static let extensions: Set<String> = ["jpg", "jpeg", "heic", "heif", "png", "tif", "tiff", "webp"]

    /// Every image in the folder, oldest first.
    static func fetchPhotos(in folder: URL) -> [PhotoItem] {
        let keys: [URLResourceKey] = [.isRegularFileKey, .fileSizeKey, .creationDateKey, .contentModificationDateKey]
        guard let enumerator = FileManager.default.enumerator(
            at: folder, includingPropertiesForKeys: keys,
            options: [.skipsHiddenFiles, .skipsPackageDescendants]
        ) else { return [] }

        var items: [PhotoItem] = []
        for case let url as URL in enumerator {
            guard extensions.contains(url.pathExtension.lowercased()),
                  let values = try? url.resourceValues(forKeys: Set(keys)),
                  values.isRegularFile == true else { continue }
            let meta = metadata(url)
            // Copying a file resets its creation date, so take the earliest date we can find.
            let date = [meta.date, values.creationDate, values.contentModificationDate].compactMap { $0 }.min()
            let name = url.lastPathComponent.lowercased()
            let namedLikeScreenshot = ["screenshot", "screen shot", "截屏", "屏幕快照", "截图"].contains { name.contains($0) }
            items.append(PhotoItem(file: url, info: PhotoItem.FileInfo(
                date: date,
                isScreenshot: meta.isScreenshot || namedLikeScreenshot,
                fromCamera: meta.fromCamera,
                size: Int64(values.fileSize ?? 0)
            )))
        }
        return items.sorted { ($0.creationDate ?? .distantPast) < ($1.creationDate ?? .distantPast) }
    }

    /// Reads only the file's header: when it was taken, whether iOS marked it as a screenshot,
    /// and whether a camera made it.
    static func metadata(_ url: URL) -> (date: Date?, isScreenshot: Bool, fromCamera: Bool) {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        else { return (nil, false, false) }
        let exif = properties[kCGImagePropertyExifDictionary] as? [CFString: Any] ?? [:]
        let tiff = properties[kCGImagePropertyTIFFDictionary] as? [CFString: Any] ?? [:]
        let date = (exif[kCGImagePropertyExifDateTimeOriginal] as? String).flatMap { exifDate.date(from: $0) }
        let screenshot = (exif[kCGImagePropertyExifUserComment] as? String) == "Screenshot"
        let camera = tiff[kCGImagePropertyTIFFMake] != nil
        return (date, screenshot, camera)
    }

    private static let exifDate: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy:MM:dd HH:mm:ss"
        return formatter
    }()

    /// A downscaled, correctly rotated image straight from the file.
    static func thumbnail(_ url: URL, side: CGFloat) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: Int(side),
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }
}

extension PlatformImage {
    static func from(_ image: CGImage) -> PlatformImage {
        #if canImport(AppKit)
        NSImage(cgImage: image, size: .zero)
        #else
        UIImage(cgImage: image)
        #endif
    }

    var cgImageValue: CGImage? {
        #if canImport(AppKit)
        cgImage(forProposedRect: nil, context: nil, hints: nil)
        #else
        cgImage
        #endif
    }
}

/// Tells Hesti when the Photos library changes (new photos, deletions, edits, or a change
/// to which photos it may see). Bursts of changes are combined into one call.
final class LibraryWatcher: NSObject, PHPhotoLibraryChangeObserver, @unchecked Sendable {
    private let onChange: @MainActor () -> Void
    private var pending: DispatchWorkItem?

    init(onChange: @escaping @MainActor () -> Void) {
        self.onChange = onChange
        super.init()
        PHPhotoLibrary.shared().register(self)
    }

    deinit {
        PHPhotoLibrary.shared().unregisterChangeObserver(self)
    }

    func photoLibraryDidChange(_ changeInstance: PHChange) {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.pending?.cancel()
            let onChange = self.onChange
            let work = DispatchWorkItem { MainActor.assumeIsolated { onChange() } }
            self.pending = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5, execute: work)
        }
    }
}
