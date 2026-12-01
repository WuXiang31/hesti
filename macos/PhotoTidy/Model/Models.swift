import Foundation
import Photos

/// What we measure for each photo. Computed once from a small (≤512 px) preview and cached.
struct PhotoFeatures: Codable {
    /// log(1 + variance of the Laplacian) over the whole frame — higher = sharper.
    var sharpness: Float
    /// Same, over the central half of the frame (where the subject usually is).
    var sharpnessCenter: Float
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
    var date: Date? { asset.creationDate }
}

enum SidebarItem: Hashable {
    case review
    case marked
}
