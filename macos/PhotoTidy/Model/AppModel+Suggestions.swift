import Foundation
import Photos

// Turning measurements into suggestions: rules first, then the learned model.
// The heavy work runs off the main thread.
extension AppModel {
    /// Recomputes suggestions in the background (fire and forget).
    func rebuildSuggestions() {
        Task { await refreshSuggestions() }
    }

    /// Recomputes suggestions, keeping the photo you're looking at in front.
    /// Rules find black frames, blur and similar shots; once trained, the learned model adds
    /// photos that look like ones you deleted, drops weak rule picks, and sorts by likelihood.
    /// The work (including PhotoKit lookups) runs off the main thread so the UI never stalls.
    func refreshSuggestions() async {
        suggestionGeneration += 1
        let generation = suggestionGeneration
        let assets = allItems
        let features = self.features
        let decided = Set(decisions.keys)
        let rules = self.rules
        let model = junkModel
        let recall = preferences.targetRecall
        let excluded: Set<String> = [deleteAlbum, reviewAlbum]
        let inLibrary = !isFolder

        let fresh = await AppModel.offMain {
            AppModel.computeCandidates(assets: assets, features: features, decided: decided,
                                       rules: rules, model: model, recall: recall, excludedAlbums: excluded,
                                       inLibrary: inLibrary)
        }
        // A newer refresh started meanwhile, or you decided on photos while this was running.
        guard generation == suggestionGeneration else { return }
        let undecided = fresh.filter { decisions[$0.id] == nil }
        var list = undecided.filter { $0.confidence == .unsure }
        if let currentID = current?.id, let index = list.firstIndex(where: { $0.id == currentID }) {
            list.insert(list.remove(at: index), at: 0)
        }
        candidates = list
        sure = undecided.filter { $0.confidence == .sure }
            .sorted { ($0.kind ?? .learned, $0.date ?? .distantPast) < ($1.kind ?? .learned, $1.date ?? .distantPast) }
        spared.formIntersection(Set(sure.map(\.id)))
        dropped.formIntersection(keeperIDs)
        position = 0
        undoStack = []
        refreshMarkedBytes()
    }

    nonisolated static func computeCandidates(
        assets: [PhotoItem], features: [String: PhotoFeatures], decided: Set<String>,
        rules: Rules, model: JunkModel?, recall: Float, excludedAlbums: Set<String>, inLibrary: Bool
    ) -> [Candidate] {
        // Albums only exist in the Photos library.
        let protectedIDs = inLibrary ? PhotoLibrary.idsInUserAlbums(excluding: excludedAlbums) : []
        let result = rules.suggestions(for: assets, features: features, protectedIDs: protectedIDs)
        let threshold = model?.threshold(recall: recall) ?? 2

        var fresh: [Candidate] = []
        for asset in assets {
            let id = asset.id
            guard !decided.contains(id), let f = features[id] else { continue }
            var why = result.reasons[id] ?? []
            var probability: Float?
            if let model, let x = Learner.vector(f) {
                let p = model.probability(x)
                probability = p
                // With a model, keep only the rule picks it doesn't think are fine.
                why.removeAll { ($0 == "Blurry" || $0 == "Looks accidental") && p < threshold * 0.5 }
                if p >= threshold {
                    let alreadyChecked = result.reasons[id] != nil
                    if alreadyChecked || !rules.isProtected(asset, protectedIDs: protectedIDs) {
                        why.append("Like photos you deleted · \(Int((p * 100).rounded()))%")
                    }
                }
            }
            guard !why.isEmpty else { continue }
            // Sure: a weaker shot in a group of similar ones (the best is always kept), nearly
            // black or blurry, or something the model is confident about. Everything else
            // ("looks accidental", borderline model picks) waits in "Not Sure".
            let kind: SuggestionKind?
            if why.contains(where: { $0.hasPrefix("Screenshot · ") }) {
                // A throwaway screenshot goes even if it's the best of a group of copies.
                kind = .screenshot
            } else if let group = result.groups[id], group.first == id {
                // The best of a group is never deleted without you looking at it, or a whole
                // burst could disappear.
                kind = nil
            } else if result.uncertain.contains(id) {
                // People in it and the faces are about as good as in the best shot.
                kind = nil
            } else if why.contains(where: { $0.hasPrefix("Similar shot") }) {
                kind = .similar
            } else if why.contains("Nearly black") || why.contains("Blurry") {
                kind = .poor
            } else if let probability, probability >= max(threshold, Self.sureProbability) {
                kind = .learned
            } else {
                kind = nil
            }
            fresh.append(Candidate(id: id, photo: asset, reasons: why,
                                   group: result.groups[id], probability: probability,
                                   confidence: kind == nil ? .unsure : .sure, kind: kind,
                                   keepers: result.keepers[id]))
        }
        if model != nil {
            fresh.sort { ($0.probability ?? 0) > ($1.probability ?? 0) }
        }
        return fresh
    }

    /// Runs blocking work on the analysis queue and returns its result.
    nonisolated static func offMain<T>(_ work: @escaping () -> T) async -> T {
        await withCheckedContinuation { continuation in
            analysisQueue.async { continuation.resume(returning: work()) }
        }
    }
}
