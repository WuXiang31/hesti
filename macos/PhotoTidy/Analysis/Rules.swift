import Foundation
import Photos

/// Suggestions without any training: black frames, blur, similar shots and shots Apple's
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
        /// photo id → every photo in its group of similar shots, best first
        var groups: [String: [String]] = [:]
        /// Similar shots of people where the best pick isn't clear-cut: never deleted without
        /// you looking at them.
        var uncertain: Set<String> = []
        /// photo id → the photos kept from its group, best first
        var keepers: [String: [String]] = [:]
    }

    var keep = KeepRules()

    // Similar shots. Two photos taken one after the other are in the same group if they are
    // near-identical pixel by pixel (bursts), or show the same scene from a slightly different
    // angle (Vision's description of them is very close).
    var duplicateSeconds: TimeInterval = 180
    var duplicateBits = 10
    var similarSeconds: TimeInterval = 600
    var similarCosine: Float = 0.9

    // How many to keep from a group: always the best one, plus up to two more that are nearly
    // as good, genuinely good photos, and not near-copies of one already kept.
    var maxKeepPerGroup = 3
    var keepMargin: Float = 0.15
    var keepMinAesthetics: Float = 0.3
    var distinctBits = 6

    /// With people in the shot, a weaker photo is only "sure" if its faces are clearly worse.
    var faceQualityGap: Float = 0.1

    /// Screenshots are only suggested once they're this old (3 weeks): a pickup number or a
    /// code is useless by then, but might still be needed today.
    var screenshotAge: TimeInterval = 21 * 24 * 3600

    /// The blurriest this share of your library counts as blurry.
    var blurShare = 0.05
    var accidentalAesthetics: Float = -0.3

    func suggestions(for assets: [PHAsset], features: [String: PhotoFeatures],
                     protectedIDs: Set<String>) -> Result {
        let analysed = assets.filter { features[$0.localIdentifier] != nil }
        var result = Result()
        guard !analysed.isEmpty else { return result }
        func f(_ asset: PHAsset) -> PhotoFeatures { features[asset.localIdentifier]! }

        for group in similarGroups(analysed, features: features) {
            let ranked = group.sorted { quality(f($0)) > quality(f($1)) }
            let ids = ranked.map(\.localIdentifier)
            let best = f(ranked[0])
            let bestQuality = quality(best)
            let hasPeople = ranked.contains { (f($0).faceCount ?? 0) > 0 }

            var kept = [ranked[0]]
            for asset in ranked.dropFirst() where kept.count < maxKeepPerGroup {
                let x = f(asset)
                let nearlyAsGood = quality(x) >= bestQuality - keepMargin
                let good = (x.aesthetics ?? -1) >= keepMinAesthetics
                let distinct = kept.allSatisfy {
                    ImageAnalyzer.hammingDistance(f($0).dhash, x.dhash) > distinctBits
                }
                if nearlyAsGood && good && distinct { kept.append(asset) }
            }
            let keptIDs = Set(kept.map(\.localIdentifier))
            let keeperIDs = kept.map(\.localIdentifier)

            for (index, asset) in ranked.enumerated() {
                let id = asset.localIdentifier
                result.groups[id] = ids
                result.keepers[id] = keeperIDs
                guard !keptIDs.contains(id) else { continue }
                result.reasons[id, default: []].append("Similar shot \(index + 1) of \(group.count)")
                if hasPeople {
                    // Not measured yet, or faces about as good as the best: let a person decide.
                    let x = f(asset)
                    let clearlyWorse: Bool
                    if let mine = x.faceQuality, let theirs = best.faceQuality {
                        clearlyWorse = mine < theirs - faceQualityGap
                    } else {
                        clearlyWorse = false
                    }
                    if !clearlyWorse { result.uncertain.insert(id) }
                }
            }
        }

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
            // Old screenshots: throwaway ones (codes, order numbers…) are sure; ones with
            // little to read go to "Not Sure"; mostly-text ones (chats, notes) are left alone.
            if isOldScreenshot(asset), let topic = x.screenshotTopic {
                switch topic {
                case "text": break
                case "": result.reasons[id, default: []].append("Old screenshot")
                default: result.reasons[id, default: []].append("Screenshot · \(topic)")
                }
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

    /// Groups of two or more similar shots, in date order (photos are compared with the one
    /// taken just before them, so a slowly changing scene doesn't chain into one huge group).
    func similarGroups(_ assets: [PHAsset], features: [String: PhotoFeatures]) -> [[PHAsset]] {
        var groups: [[PHAsset]] = []
        var group: [PHAsset] = []
        for asset in assets {
            guard let x = features[asset.localIdentifier] else { continue }
            if let last = group.last, let y = features[last.localIdentifier],
               let t0 = last.creationDate, let t1 = asset.creationDate,
               isSimilar(x, y, seconds: t1.timeIntervalSince(t0)) {
                group.append(asset)
            } else {
                if group.count > 1 { groups.append(group) }
                group = [asset]
            }
        }
        if group.count > 1 { groups.append(group) }
        return groups
    }

    func isSimilar(_ a: PhotoFeatures, _ b: PhotoFeatures, seconds: TimeInterval) -> Bool {
        guard seconds >= 0 else { return false }
        if seconds <= duplicateSeconds, ImageAnalyzer.hammingDistance(a.dhash, b.dhash) <= duplicateBits {
            return true
        }
        if seconds <= similarSeconds, let u = a.embeddingVector, let v = b.embeddingVector, u.count == v.count {
            var dot: Float = 0
            for i in 0..<u.count { dot += u[i] * v[i] }
            return dot >= similarCosine
        }
        return false
    }

    func isOldScreenshot(_ asset: PHAsset, now: Date = Date()) -> Bool {
        guard asset.mediaSubtypes.contains(.photoScreenshot), let created = asset.creationDate else { return false }
        return now.timeIntervalSince(created) >= screenshotAge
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

    /// Blown-out highlights up to this share of the frame are normal (sky, lamps, white walls).
    var brightAllowance: Float = 0.05
    /// Penalty per unit of blown-out share above the allowance (20% over costs 0.4).
    var overexposurePenalty: Float = 2

    /// How good a shot is: Apple's aesthetics score and sharpness, minus blown-out highlights,
    /// and with people in it, mostly how good their faces came out (sharp, eyes open, looking
    /// at the camera).
    func quality(_ x: PhotoFeatures) -> Float {
        var q = (x.aesthetics ?? 0) + 0.15 * peakSharpness(x) + 0.05 * x.sharpness
        if let bright = x.brightFraction {
            q -= overexposurePenalty * max(0, bright - brightAllowance)
        }
        if (x.faceCount ?? 0) > 0, let face = x.faceQuality {
            q += 1.5 * face
        }
        return q
    }
}
