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
    /// Share of pixels that are blown out to white (nil for older measurements).
    var brightFraction: Float?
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
    /// Number of faces found (nil = not looked yet; filled in later for older measurements).
    var faceCount: Int?
    /// Apple Vision face capture quality of the worst face, 0…1 (nil if no faces).
    var faceQuality: Float?
    /// Screenshots only, read once they're old enough: what kind of throwaway it is
    /// ("verification", "order", "delivery", "payment", "code"), "text" if it's mostly text
    /// with nothing throwaway in it, "" if there's little to read. nil = not read yet.
    var screenshotTopic: String?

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

/// How sure Photo Tidy is that you don't want a photo.
enum Confidence {
    /// Shown in "Suggested to Delete", already selected: you only skim and rescue.
    case sure
    /// Shown in "Not Sure", one at a time.
    case unsure
}

/// Why a sure suggestion was made, used to put the "Suggested to Delete" grid into sections.
enum SuggestionKind: Int, CaseIterable, Comparable {
    case similar
    case poor
    case screenshot
    case learned

    static func < (a: SuggestionKind, b: SuggestionKind) -> Bool { a.rawValue < b.rawValue }

    /// Short name, for a card or a button.
    var shortTitle: LocalizedStringResource {
        switch self {
        case .similar: return "Similar shots"
        case .poor: return "Blurry or dark"
        case .screenshot: return "Throwaway screenshots"
        case .learned: return "Like photos you deleted"
        }
    }

    var title: LocalizedStringResource {
        switch self {
        case .similar: return "Similar shots (the best one is kept)"
        case .poor: return "Blurry or dark"
        case .screenshot: return "Throwaway screenshots (older than 3 weeks)"
        case .learned: return "Like photos you deleted"
        }
    }
}

/// A photo the rules think you might not want.
struct Candidate: Identifiable {
    let id: String
    let photo: PhotoItem
    let reasons: [String]
    /// If this photo is part of a burst / near-duplicate group: all IDs in the group, best first.
    let group: [String]?
    /// The learned model's estimate that you'd delete this photo (nil before any training).
    let probability: Float?
    let confidence: Confidence
    /// For sure suggestions: which section of the grid it goes in.
    let kind: SuggestionKind?
    /// For similar shots: the photos of its group that Photo Tidy keeps, best first.
    let keepers: [String]?
    var date: Date? { photo.creationDate }
}

/// You overrode Photo Tidy's pick in a group of similar shots. Kept for learning your taste.
struct GroupChoice: Codable {
    /// Every photo of the group, Photo Tidy's best first.
    var group: [String]
    var suggestedKeep: [String]
    var kept: [String]
    var date: Date
}

/// One group of similar shots to review: every photo in it, Photo Tidy's pick first.
struct SimilarGroup: Identifiable, Hashable {
    let id: String          // the group's best shot
    let ids: [String]
    let pick: String
    let date: Date?
}

enum SidebarItem: Hashable {
    case kind(SuggestionKind)
    case review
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
