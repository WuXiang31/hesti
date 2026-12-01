import Foundation
import Photos

/// Suggestions without any training: black frames, blur, burst duplicates and shots Apple's
/// aesthetics model rates as accidental — with the same keep rules as the CLI.
struct Rules {
    struct KeepRules {
        var favorites = true
        var edited = true
        var inOtherAlbum = true
        var savedImages = true
    }

    struct Result {
        /// photo id → reasons it's worth a look
        var reasons: [String: [String]] = [:]
        /// photo id → every photo in its near-duplicate group, best first
        var groups: [String: [String]] = [:]
    }

    var keep = KeepRules()
    /// Photos within this many seconds and this many dHash bits are near-duplicates.
    var duplicateSeconds: TimeInterval = 180
    var duplicateBits = 10
    /// The blurriest this share of your library counts as blurry.
    var blurShare = 0.05
    var accidentalAesthetics: Float = -0.3

    func suggestions(for assets: [PHAsset], features: [String: PhotoFeatures],
                     protectedIDs: Set<String>) -> Result {
        let analysed = assets.filter { features[$0.localIdentifier] != nil }
        var result = Result()
        guard !analysed.isEmpty else { return result }
        func f(_ asset: PHAsset) -> PhotoFeatures { features[asset.localIdentifier]! }

        // Near-duplicate groups: consecutive, close in time, visually near-identical.
        var group: [PHAsset] = []
        func closeGroup() {
            defer { group = [] }
            guard group.count > 1 else { return }
            let ranked = group.sorted { quality(f($0)) > quality(f($1)) }
            let ids = ranked.map(\.localIdentifier)
            for (index, asset) in ranked.enumerated() {
                result.groups[asset.localIdentifier] = ids
                if index > 0 {
                    result.reasons[asset.localIdentifier, default: []]
                        .append("Similar shot \(index + 1) of \(group.count)")
                }
            }
        }
        for asset in analysed {
            if let last = group.last,
               let t0 = last.creationDate, let t1 = asset.creationDate,
               t1.timeIntervalSince(t0) <= duplicateSeconds,
               ImageAnalyzer.hammingDistance(f(last).dhash, f(asset).dhash) <= duplicateBits {
                group.append(asset)
            } else {
                closeGroup()
                group = [asset]
            }
        }
        closeGroup()

        // Per-photo checks.
        let peakCut = percentile(analysed.map { peakSharpness(f($0)) }, blurShare)
        for asset in analysed {
            let x = f(asset)
            let id = asset.localIdentifier
            if x.brightness < 0.08 || x.darkFraction > 0.85 {
                result.reasons[id, default: []].append("Nearly black")
            }
            // Blurry only if even the sharpest part of the frame is soft (so a sharp subject on
            // a blurred background is fine) and Apple's model doesn't like the photo either.
            if peakSharpness(x) < peakCut, (x.aesthetics ?? -1) < 0 {
                result.reasons[id, default: []].append("Blurry")
            }
            if let score = x.aesthetics, score < accidentalAesthetics, x.isUtility != true {
                result.reasons[id, default: []].append("Looks accidental")
            }
        }

        // Keep rules always win.
        let byID = Dictionary(analysed.map { ($0.localIdentifier, $0) }, uniquingKeysWith: { a, _ in a })
        for id in Array(result.reasons.keys) {
            guard let asset = byID[id] else { continue }
            if isProtected(asset, protectedIDs: protectedIDs) {
                result.reasons[id] = nil
            }
        }
        return result
    }

    func peakSharpness(_ x: PhotoFeatures) -> Float {
        x.sharpnessPeak ?? x.sharpnessCenter
    }

    func isProtected(_ asset: PHAsset, protectedIDs: Set<String>) -> Bool {
        if keep.favorites && asset.isFavorite { return true }
        if keep.edited && asset.hasAdjustments { return true }
        if keep.inOtherAlbum && protectedIDs.contains(asset.localIdentifier) { return true }
        if keep.savedImages && isSavedImage(asset) { return true }
        return false
    }

    /// Saved from the web / chat apps rather than taken with a camera, and not a screenshot.
    func isSavedImage(_ asset: PHAsset) -> Bool {
        if asset.mediaSubtypes.contains(.photoScreenshot) { return false }
        let name = PhotoLibrary.originalFilename(of: asset).uppercased()
        let cameraPrefixes = ["IMG_", "DSC", "_DSC", "PXL_", "DJI_", "GOPR", "P10", "MVIMG"]
        return !cameraPrefixes.contains { name.hasPrefix($0) }
    }

    func percentile(_ values: [Float], _ share: Double) -> Float {
        let sorted = values.sorted()
        guard !sorted.isEmpty else { return 0 }
        return sorted[min(sorted.count - 1, Int(Double(sorted.count) * share))]
    }

    func quality(_ x: PhotoFeatures) -> Float {
        (x.aesthetics ?? 0) + 0.15 * peakSharpness(x) + 0.05 * x.sharpness
    }
}
