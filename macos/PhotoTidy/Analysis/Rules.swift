import Foundation
import Photos

/// Stage-1 suggestions without any training: black frames, blur, burst duplicates and shots
/// Apple's aesthetics model rates as accidental — with the same keep rules as the CLI.
struct Rules {
    struct KeepRules {
        var favorites = true
        var edited = true
        var inOtherAlbum = true
        var savedImages = true
    }

    var keep = KeepRules()
    /// Photos within this many seconds and this many dHash bits are near-duplicates.
    var duplicateSeconds: TimeInterval = 180
    var duplicateBits = 10
    /// The blurriest this share of your library counts as blurry.
    var blurShare = 0.05
    var accidentalAesthetics: Float = -0.3

    /// Returns `[photo id: reasons]` for photos worth a look.
    func suggestions(for assets: [PHAsset], features: [String: PhotoFeatures],
                     protectedIDs: Set<String>) -> [String: [String]] {
        let analysed = assets.filter { features[$0.localIdentifier] != nil }
        guard !analysed.isEmpty else { return [:] }
        func f(_ asset: PHAsset) -> PhotoFeatures { features[asset.localIdentifier]! }

        var reasons: [String: [String]] = [:]

        // Near-duplicate groups: consecutive, close in time, visually near-identical.
        var group: [PHAsset] = []
        func closeGroup() {
            defer { group = [] }
            guard group.count > 1 else { return }
            let ranked = group.sorted { quality(f($0)) > quality(f($1)) }
            for (index, asset) in ranked.enumerated() where index > 0 {
                reasons[asset.localIdentifier, default: []]
                    .append("Duplicate \(index + 1) of \(group.count) — not the best shot")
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
        let blurCut = percentile(analysed.map { f($0).sharpnessCenter }, blurShare)
        let wholeBlurCut = percentile(analysed.map { f($0).sharpness }, blurShare * 2)
        for asset in analysed {
            let x = f(asset)
            let id = asset.localIdentifier
            if x.brightness < 0.08 || x.darkFraction > 0.85 {
                reasons[id, default: []].append("Nearly black")
            }
            // Low texture alone isn't blur: a sharp photo of a smooth toy or a wall also scores low.
            // Only call it blurry if the whole frame is soft too AND Apple's model doesn't like it.
            if x.sharpnessCenter < blurCut, x.sharpness < wholeBlurCut, (x.aesthetics ?? -1) < 0 {
                reasons[id, default: []].append("Blurry")
            }
            if let score = x.aesthetics, score < accidentalAesthetics, x.isUtility != true {
                reasons[id, default: []].append("Looks accidental")
            }
        }

        // Keep rules always win.
        let byID = Dictionary(analysed.map { ($0.localIdentifier, $0) }, uniquingKeysWith: { a, _ in a })
        for id in Array(reasons.keys) {
            guard let asset = byID[id] else { continue }
            if isProtected(asset, protectedIDs: protectedIDs) {
                reasons[id] = nil
            }
        }
        return reasons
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
        (x.aesthetics ?? 0) + 0.15 * x.sharpnessCenter + 0.05 * x.sharpness
    }
}
