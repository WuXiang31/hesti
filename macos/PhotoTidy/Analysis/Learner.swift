import Foundation

/// A small logistic-regression model of "would you delete this photo?", trained on this Mac
/// from your own choices. Uses only what's in the picture (sharpness, exposure, Apple's
/// aesthetics score and the 128-number content description), so photos imported from the
/// command-line tool and photos in your library are judged the same way.
struct JunkModel: Codable {
    var mean: [Float]
    var scale: [Float]
    var weights: [Float]
    var bias: Float
    /// Held-out photos (never used for training): their scores and true labels.
    var testScores: [Float]
    var testLabels: [Float]
    var averagePrecision: Float
    var junkShare: Float
    var positives: Int
    var negatives: Int
    var imported: Int
    var trainedAt: Date
    /// Accuracy was measured only on photos from your library (not imported ones), so the
    /// two sources can't flatter the score. Needs enough photos you've reviewed in the app.
    var inApp: Bool?
    var version: Int?
    /// Whether imported past deletions were used (they're dropped if they make it worse).
    var usedImported: Bool?

    var measuredInApp: Bool { inApp ?? false }
    var featureVersion: Int { version ?? 0 }

    func probability(_ x: [Float]) -> Float {
        var z = bias
        for i in 0..<min(x.count, weights.count) {
            z += weights[i] * (x[i] - mean[i]) / scale[i]
        }
        return 1 / (1 + exp(-z))
    }

    /// Score above which about `target` of the held-out junk falls.
    func threshold(recall target: Float) -> Float {
        let junk = testLabels.indices.filter { testLabels[$0] > 0.5 }.map { testScores[$0] }.sorted(by: >)
        guard !junk.isEmpty else { return 1.01 }
        let k = min(junk.count - 1, max(0, Int((Float(junk.count) * target).rounded(.up)) - 1))
        return junk[k]
    }

    /// Share of held-out photos scoring at least `threshold` that are junk.
    func precision(at threshold: Float) -> Float {
        let picked = testScores.indices.filter { testScores[$0] >= threshold }
        guard !picked.isEmpty else { return 0 }
        return Float(picked.filter { testLabels[$0] > 0.5 }.count) / Float(picked.count)
    }

    /// Share of held-out junk that scores at least `threshold`.
    func recall(at threshold: Float) -> Float {
        let junk = testLabels.indices.filter { testLabels[$0] > 0.5 }
        guard !junk.isEmpty else { return 0 }
        return Float(junk.filter { testScores[$0] >= threshold }.count) / Float(junk.count)
    }

    /// Suspiciously perfect results usually mean something other than the picture gives the
    /// answer away (that happened with the command-line tool and deleted photos).
    var looksTooGood: Bool { averagePrecision >= 0.98 }
}

enum Learner {
    struct Example {
        let id: String
        let x: [Float]
        let label: Float     // 1 = deleted / junk, 0 = kept
        let weight: Float
    }

    static func vector(_ f: PhotoFeatures) -> [Float]? {
        guard let embedding = f.embeddingVector else { return nil }
        return [
            f.sharpness,
            f.sharpnessCenter,
            f.sharpnessPeak ?? f.sharpnessCenter,
            f.brightness,
            f.darkFraction,
            f.aesthetics ?? 0,
            (f.isUtility ?? false) ? 1 : 0,
            f.aesthetics == nil ? 1 : 0,
        ] + embedding
    }

    /// Every 5th photo (by a stable hash of its ID) is held out to measure accuracy honestly.
    static func isHeldOut(_ id: String) -> Bool {
        var hash: UInt64 = 0xcbf29ce484222325
        for byte in id.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x100000001b3
        }
        return hash % 5 == 0
    }

    static func train(_ examples: [Example], imported: Int) -> JunkModel? {
        let heldOut = examples.filter { isHeldOut($0.id) }
        let positives = examples.filter { $0.label > 0.5 }.count
        let negatives = examples.count - positives
        guard positives >= 20, negatives >= 20,
              heldOut.contains(where: { $0.label > 0.5 }),
              let dims = examples.first?.x.count
        else { return nil }

        // Measure on library photos only when there are enough of your own deletions held out;
        // imported photos are always junk, so mixing them in makes the score look too good.
        let libraryTest = heldOut.filter { !$0.id.hasPrefix("imported:") }
        let inApp = libraryTest.filter { $0.label > 0.5 }.count >= 15
        let test = inApp ? libraryTest : heldOut
        let train = examples.filter { !isHeldOut($0.id) }

        var best = fit(train, dims: dims)
        var bestAP = averagePrecision(scores: test.map { best.probability($0.x) }, labels: test.map(\.label))
        var usedImported = imported > 0
        // When it can be measured fairly, check whether imported photos actually help.
        if inApp, imported > 0 {
            let own = train.filter { !$0.id.hasPrefix("imported:") }
            if own.contains(where: { $0.label > 0.5 }) {
                let alt = fit(own, dims: dims)
                let altAP = averagePrecision(scores: test.map { alt.probability($0.x) }, labels: test.map(\.label))
                if altAP > bestAP { best = alt; bestAP = altAP; usedImported = false }
            }
        }

        var model = best
        model.testScores = test.map { model.probability($0.x) }
        model.testLabels = test.map(\.label)
        model.averagePrecision = bestAP
        model.junkShare = Float(test.filter { $0.label > 0.5 }.count) / Float(max(test.count, 1))
        model.positives = positives
        model.negatives = negatives
        model.imported = imported
        model.inApp = inApp
        model.usedImported = usedImported
        return model
    }

    /// Weighted logistic regression, full-batch gradient descent with L2 regularisation.
    static func fit(_ train: [Example], dims: Int) -> JunkModel {
        var mean = [Float](repeating: 0, count: dims)
        var scale = [Float](repeating: 0, count: dims)
        for e in train { for j in 0..<dims { mean[j] += e.x[j] } }
        let n = Float(max(train.count, 1))
        for j in 0..<dims { mean[j] /= n }
        for e in train { for j in 0..<dims { let d = e.x[j] - mean[j]; scale[j] += d * d } }
        for j in 0..<dims { scale[j] = max(sqrt(scale[j] / n), 1e-4) }

        var xs = [Float](repeating: 0, count: train.count * dims)
        for (i, e) in train.enumerated() {
            for j in 0..<dims { xs[i * dims + j] = (e.x[j] - mean[j]) / scale[j] }
        }
        let ys = train.map(\.label)

        // Balance the classes so a few hundred deletions aren't drowned by thousands of keeps.
        let posWeight = train.filter { $0.label > 0.5 }.reduce(Float(0)) { $0 + $1.weight }
        let negWeight = train.filter { $0.label <= 0.5 }.reduce(Float(0)) { $0 + $1.weight }
        let ws = train.map { $0.label > 0.5 ? $0.weight * negWeight / max(posWeight, 1e-6) : $0.weight }
        let totalWeight = max(ws.reduce(0, +), 1e-6)

        var w = [Float](repeating: 0, count: dims)
        var b: Float = 0
        let rate: Float = 0.5
        let l2: Float = 0.01
        var grad = [Float](repeating: 0, count: dims)
        for _ in 0..<300 {
            for j in 0..<dims { grad[j] = 0 }
            var gradB: Float = 0
            for i in 0..<train.count {
                let row = i * dims
                var z = b
                for j in 0..<dims { z += w[j] * xs[row + j] }
                let p = 1 / (1 + exp(-z))
                let err = (p - ys[i]) * ws[i]
                gradB += err
                for j in 0..<dims { grad[j] += err * xs[row + j] }
            }
            for j in 0..<dims { w[j] -= rate * (grad[j] / totalWeight + l2 * w[j]) }
            b -= rate * gradB / totalWeight
        }
        return JunkModel(mean: mean, scale: scale, weights: w, bias: b,
                         testScores: [], testLabels: [], averagePrecision: 0, junkShare: 0,
                         positives: 0, negatives: 0, imported: 0, trainedAt: Date(),
                         inApp: nil, version: PhotoFeatures.currentVersion)
    }

    static func averagePrecision(scores: [Float], labels: [Float]) -> Float {
        let order = scores.indices.sorted { scores[$0] > scores[$1] }
        let totalPositives = labels.filter { $0 > 0.5 }.count
        guard totalPositives > 0 else { return 0 }
        var tp: Float = 0
        var sum: Float = 0
        for (rank, i) in order.enumerated() where labels[i] > 0.5 {
            tp += 1
            sum += tp / Float(rank + 1)
        }
        return sum / Float(totalPositives)
    }
}
