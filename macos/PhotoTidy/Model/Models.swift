import Foundation
import Photos

/// What we measure for each photo. Computed once from a small (≤512 px) preview and cached.
struct PhotoFeatures: Codable {
    /// Bump when the measurements change; older entries are re-measured on the next scan.
    static let currentVersion = 4

    var version: Int?
    /// log(1 + variance of the Laplacian) over the whole frame — higher = sharper.
    var sharpness: Float
    /// Same, over the central half of the frame.
    var sharpnessCenter: Float
    /// Same, for the sharpest of 16 tiles. A sharp subject on a blurred (bokeh) background
    /// still scores high here, so shallow depth of field isn't mistaken for blur.
    var sharpnessPeak: Float?
    /// Mean brightness, 0…1.
    var brightness: Float
    /// Share of pixels that are nearly black.
    var darkFraction: Float
    /// 64-bit difference hash, for spotting near-identical shots.
    var dhash: UInt64
    /// Apple Vision aesthetics score, -1…1 (nil if unavailable).
    var aesthetics: Float?
    /// Apple Vision: "utility" image (document, receipt, screenshot…), not a memory.
    var isUtility: Bool?
    /// Compact description of what's in the photo (Vision feature print, projected to 128
    /// numbers and stored as 128 bytes). Used by the learning step.
    var embedding: Data?
    var embeddingScale: Float?

    var isCurrent: Bool { (version ?? 1) >= PhotoFeatures.currentVersion }

    /// The embedding as floats (unit length), or nil.
    var embeddingVector: [Float]? {
        guard let embedding, let embeddingScale else { return nil }
        return embedding.map { Float(Int8(bitPattern: $0)) / 127 * embeddingScale }
    }
}

enum Decision: String, Codable {
    case keep
    case delete
}

/// A photo the rules think you might not want.
struct Candidate: Identifiable {
    let id: String
    let asset: PHAsset
    let reasons: [String]
    /// If this photo is part of a burst / near-duplicate group: all IDs in the group, best first.
    let group: [String]?
    /// The learned model's estimate that you'd delete this photo (nil before any training).
    let probability: Float?
    var date: Date? { asset.creationDate }
}

enum SidebarItem: Hashable {
    case review
    case grid
    case marked
    case learning
}

/// Settings, saved between launches.
struct Preferences: Codable, Equatable {
    var keepFavorites = true
    var keepEdited = true
    var keepInOtherAlbum = true
    var keepSavedImages = true
    /// 0 = only suggest what it's very sure about … 1 = suggest more, catch more junk.
    var sensitivity = 0.4

    /// Share of the junk the learned model should try to catch.
    var targetRecall: Float { Float(0.2 + 0.6 * sensitivity) }
}
