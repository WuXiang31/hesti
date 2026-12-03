import Foundation
import Testing
@testable import Photo_Tidy

/// The parts of the rules that don't need a real photo library: when two shots count as
/// similar, and which of them is the better one.
@Suite("Rules")
struct RulesTests {
    let rules = Rules()

    // MARK: - Similar shots

    @Test("A burst (near-identical, seconds apart) is similar")
    func burst() {
        let a = features(dhash: 0b1010_1010)
        let b = features(dhash: 0b1010_1011)   // 1 bit different
        #expect(rules.isSimilar(a, b, seconds: 5))
    }

    @Test("Near-identical but an hour apart is not similar")
    func farApart() {
        let a = features(dhash: 0)
        #expect(!rules.isSimilar(a, a, seconds: 3600))
    }

    @Test("Different pixels but the same scene (Vision embedding) is similar within 10 minutes")
    func sameScene() {
        let a = features(dhash: 0, embedding: unit(0))
        let b = features(dhash: .max, embedding: unit(0))
        #expect(rules.isSimilar(a, b, seconds: 400))
        #expect(!rules.isSimilar(a, b, seconds: 900))
    }

    @Test("Different scenes are not similar")
    func differentScenes() {
        let a = features(dhash: 0, embedding: unit(0))
        let b = features(dhash: .max, embedding: unit(1))
        #expect(!rules.isSimilar(a, b, seconds: 30))
    }

    @Test("Photos out of date order are never grouped")
    func negativeTime() {
        let a = features(dhash: 0)
        #expect(!rules.isSimilar(a, a, seconds: -1))
    }

    // MARK: - Picking the best shot

    @Test("A blown-out shot loses to a normal one")
    func overexposure() {
        let normal = features(brightFraction: 0.02)
        let blownOut = features(brightFraction: 0.40)
        #expect(rules.quality(normal) > rules.quality(blownOut))
    }

    @Test("A little bright sky doesn't count against a photo")
    func brightSkyIsFine() {
        #expect(rules.quality(features(brightFraction: 0.04)) == rules.quality(features(brightFraction: 0)))
    }

    @Test("With people, better faces win even over a slightly nicer photo")
    func faces() {
        let eyesOpen = features(aesthetics: 0.3, faceCount: 2, faceQuality: 0.8)
        let blinking = features(aesthetics: 0.4, faceCount: 2, faceQuality: 0.3)
        #expect(rules.quality(eyesOpen) > rules.quality(blinking))
    }

    @Test("A sharper shot wins when everything else is equal")
    func sharpness() {
        #expect(rules.quality(features(sharpness: 6)) > rules.quality(features(sharpness: 3)))
    }

    // MARK: - Helpers

    private func features(dhash: UInt64 = 0, sharpness: Float = 5, brightFraction: Float? = 0.01,
                          aesthetics: Float? = 0.2, faceCount: Int? = 0, faceQuality: Float? = nil,
                          embedding: Data? = nil) -> PhotoFeatures {
        PhotoFeatures(version: PhotoFeatures.currentVersion, sharpness: sharpness,
                      sharpnessCenter: sharpness, sharpnessPeak: sharpness,
                      brightness: 0.5, darkFraction: 0.01, brightFraction: brightFraction,
                      dhash: dhash, aesthetics: aesthetics, isUtility: false,
                      embedding: embedding, embeddingScale: embedding == nil ? nil : 1,
                      faceCount: faceCount, faceQuality: faceQuality)
    }

    /// A 128-number embedding pointing along one axis (stored the app's way, 1 byte each).
    private func unit(_ axis: Int) -> Data {
        var bytes = [UInt8](repeating: 0, count: ImageAnalyzer.embeddingSize)
        bytes[axis] = 127
        return Data(bytes)
    }
}
