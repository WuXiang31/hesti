import Foundation
import Testing
@testable import Hesti

/// The learning side, with made-up feature vectors instead of real photos: how accuracy is
/// measured, which photos are held out, and that training finds an obvious pattern.
@Suite("Learning")
struct LearnerTests {

    // MARK: - Average precision

    @Test("Junk ranked first scores a perfect 1")
    func perfectRanking() {
        let ap = Learner.averagePrecision(scores: [0.9, 0.8, 0.2, 0.1], labels: [1, 1, 0, 0])
        #expect(abs(ap - 1) < 0.0001)
    }

    @Test("Junk ranked last scores lower than junk ranked first")
    func worstRanking() {
        let best = Learner.averagePrecision(scores: [0.9, 0.8, 0.2, 0.1], labels: [1, 1, 0, 0])
        let worst = Learner.averagePrecision(scores: [0.9, 0.8, 0.2, 0.1], labels: [0, 0, 1, 1])
        #expect(worst < best)
        #expect(worst < 0.6)
    }

    @Test("No junk at all scores 0 instead of dividing by zero")
    func noPositives() {
        #expect(Learner.averagePrecision(scores: [0.5, 0.4], labels: [0, 0]) == 0)
    }

    // MARK: - Held-out photos

    @Test("The same photo is always held out, or always not")
    func heldOutIsStable() {
        for id in ["IMG_0001", "abc/L0/001", "imported:xyz"] {
            #expect(Learner.isHeldOut(id) == Learner.isHeldOut(id))
        }
    }

    @Test("About one photo in five is held out")
    func heldOutShare() {
        let held = (0..<2000).filter { Learner.isHeldOut("photo-\($0)") }.count
        #expect((300...500).contains(held))   // 20% of 2000 is 400
    }

    // MARK: - Training

    @Test("Too few deletions to learn from: no model")
    func tooFewExamples() {
        let examples = (0..<30).map { example($0, junk: $0 < 5) }
        #expect(Learner.train(examples, imported: 0) == nil)
    }

    @Test("An obvious pattern is learned and ranks junk first")
    func learnsObviousPattern() throws {
        let examples = (0..<300).map { example($0, junk: $0 % 3 == 0) }
        let model = try #require(Learner.train(examples, imported: 0))
        #expect(model.averagePrecision > 0.9)
        #expect(model.probability([2, 0]) > model.probability([0, 0]))
        // Holding on to half the junk can't cost more precision than holding on to all of it.
        #expect(model.precision(at: model.threshold(recall: 0.5)) >= model.precision(at: model.threshold(recall: 1)))
        #expect(model.recall(at: model.threshold(recall: 0.5)) >= 0.5)
    }

    // MARK: - Helpers

    /// Junk sits near x = 2, keepers near x = 0; the second number is noise in both.
    private func example(_ i: Int, junk: Bool) -> Learner.Example {
        let wobble = Float((i * 37) % 17) / 17 - 0.5          // −0.5 … 0.5, repeatable
        let noise = Float((i * 53) % 23) / 23 - 0.5
        return Learner.Example(id: "photo-\(i)", x: [(junk ? 2 : 0) + wobble, noise],
                               label: junk ? 1 : 0, weight: 1)
    }
}
