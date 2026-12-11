import Foundation
import Photos

// Learning your taste: training the model and importing past deletions.
extension AppModel {
    // MARK: - Learning

    /// Trains the model from: photos you deleted or marked (junk), photos you chose to keep,
    /// everything else in your library (counted as a weak "keep"), and imported past deletions.
    func train(explain: Bool = false) async {
        guard !training else { return }
        training = true
        defer { training = false }

        let junk = Set(store.load("junk.json", as: [String].self) ?? [])
        // Suggestions you haven't looked at yet (in the open source) aren't counted as kept.
        let pending = Set((candidates + sure).filter { decisions[$0.id] == nil }.map(\.id))
        let known = Set(knownIDs.values.joined())
        var examples: [Learner.Example] = []
        for (id, f) in features where f.isCurrent {
            guard let x = Learner.vector(f) else { continue }
            if decisions[id] == .delete || junk.contains(id) {
                examples.append(.init(id: id, x: x, label: 1, weight: 1))
            } else if decisions[id] == .keep {
                examples.append(.init(id: id, x: x, label: 0, weight: 1))
            } else if known.contains(id), !pending.contains(id) {
                examples.append(.init(id: id, x: x, label: 0, weight: 0.3))
            }
        }
        for (id, f) in imported {
            if let x = Learner.vector(f) {
                examples.append(.init(id: "imported:" + id, x: x, label: 1, weight: 1))
            }
        }
        let importedCount = imported.count
        let model: JunkModel? = await withCheckedContinuation { continuation in
            AppModel.analysisQueue.async {
                continuation.resume(returning: Learner.train(examples, imported: importedCount))
            }
        }
        if let model {
            junkModel = model
            store.save(model, as: "model.json")
            if explain {
                let accuracy = Int((model.averagePrecision * 100).rounded())
                message = model.measuredInApp
                    ? String(localized: "Trained on \(model.positives) photos you didn't want and \(model.negatives) you kept. Accuracy: \(accuracy)%.")
                    : String(localized: "Trained on \(model.positives) photos you didn't want and \(model.negatives) you kept. Accuracy: \(accuracy)% — measured mostly on imported photos, so it may be optimistic. Review some suggestions to get a fair number.")
            }
        } else if explain {
            let junkCount = examples.filter { $0.label > 0.5 }.count
            message = String(localized: "Not enough to learn from yet: \(junkCount) photos you didn't want (it needs at least 20, ideally a few hundred). Import your past deletions, or review and delete more photos first.")
        }
        await refreshSuggestions()
    }

    /// Imports the previews made by `photo-tidy export-deleted` (photos in Recently Deleted,
    /// which the app itself can't see) and learns from them as junk.
    func importPastDeletions(from folder: URL) async {
        let accessing = folder.startAccessingSecurityScopedResource()
        defer { if accessing { folder.stopAccessingSecurityScopedResource() } }
        let files = ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [])
            .filter { ["jpg", "jpeg"].contains($0.pathExtension.lowercased()) }
        guard !files.isEmpty else {
            message = String(localized: "No exported photos in that folder. Run `photo-tidy export-deleted` in Terminal first.")
            return
        }
        let todo = files.filter { imported[$0.deletingPathExtension().lastPathComponent] == nil }
        importProgress = ScanProgress(done: 0, total: todo.count)

        var done = 0
        var next = 0
        let parallel = max(2, ProcessInfo.processInfo.activeProcessorCount - 2)
        await withTaskGroup(of: (String, PhotoFeatures?).self) { group in
            while next < min(parallel, todo.count) {
                let url = todo[next]
                next += 1
                group.addTask { (url.deletingPathExtension().lastPathComponent, await AppModel.measureFile(url)) }
            }
            while let result = await group.next() {
                if let measured = result.1 { imported[result.0] = measured }
                done += 1
                if done % 20 == 0 || done == todo.count {
                    importProgress = ScanProgress(done: done, total: todo.count)
                }
                if next < todo.count {
                    let url = todo[next]
                    next += 1
                    group.addTask { (url.deletingPathExtension().lastPathComponent, await AppModel.measureFile(url)) }
                }
            }
        }
        store.save(imported, as: "imported.json")
        importProgress = nil
        message = String(localized: "Imported \(imported.count) past deletions. Hesti is learning from them now — you can delete that folder.")
        await train()
    }

    nonisolated static func measureFile(_ url: URL) async -> PhotoFeatures? {
        await withCheckedContinuation { continuation in
            analysisQueue.async {
                continuation.resume(returning: ImageAnalyzer.loadImage(at: url).map { ImageAnalyzer.analyze($0) })
            }
        }
    }
}
