import AppKit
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
    static func image(for asset: PHAsset, side: CGFloat) async -> NSImage? {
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
        return image.cgImage(forProposedRect: nil, context: nil, hints: nil)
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

/// One photo Photo Tidy looks at. Everything outside this file works with these, so photos can
/// come from somewhere other than the Photos library (a folder, later).
struct PhotoItem: Identifiable {
    enum Source {
        case library(PHAsset)
    }

    let source: Source

    init(_ asset: PHAsset) {
        source = .library(asset)
    }

    var id: String {
        switch source {
        case .library(let asset): return asset.localIdentifier
        }
    }

    /// The Photos library item, if it comes from there.
    var asset: PHAsset? {
        switch source {
        case .library(let asset): return asset
        }
    }

    var creationDate: Date? {
        switch source {
        case .library(let asset): return asset.creationDate
        }
    }

    var isScreenshot: Bool {
        switch source {
        case .library(let asset): return asset.mediaSubtypes.contains(.photoScreenshot)
        }
    }

    var isFavorite: Bool {
        switch source {
        case .library(let asset): return asset.isFavorite
        }
    }

    /// Edited after it was taken.
    var isEdited: Bool {
        switch source {
        case .library(let asset): return asset.hasAdjustments
        }
    }

    /// Original file name, e.g. "IMG_1234.HEIC".
    var filename: String {
        switch source {
        case .library(let asset): return PhotoLibrary.originalFilename(of: asset)
        }
    }

    /// Bytes freed by deleting it.
    var fileSize: Int64 {
        switch source {
        case .library(let asset): return PhotoLibrary.fileSize(of: asset)
        }
    }

    /// A downscaled image, at most `side` points on its longest edge.
    func image(side: CGFloat) async -> NSImage? {
        switch source {
        case .library(let asset): return await PhotoLibrary.image(for: asset, side: side)
        }
    }

    func cgImage(side: CGFloat) async -> CGImage? {
        guard let image = await image(side: side) else { return nil }
        return image.cgImage(forProposedRect: nil, context: nil, hints: nil)
    }
}
