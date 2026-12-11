import Foundation
import Photos

// Reviewing one photo at a time ("Not Sure"), undo, and photos marked for deletion.
extension AppModel {
    // MARK: - Reviewing

    var current: Candidate? {
        position < candidates.count ? candidates[position] : nil
    }

    var remaining: Int {
        candidates[min(position, candidates.count)...].filter { decisions[$0.id] == nil }.count
    }

    func decide(_ decision: Decision) {
        guard let candidate = current else { return }
        apply([(candidate.id, decision)])
    }

    /// For a group of similar shots: keep the chosen ones, mark the rest for deletion.
    func decideGroup(_ ids: [String], keep: Set<String>) {
        apply(ids.map { ($0, keep.contains($0) ? Decision.keep : .delete) })
    }

    func apply(_ changes: [(String, Decision)]) {
        undoStack.append(UndoStep(changes: changes.map { (id: $0.0, previous: decisions[$0.0]) }, position: position))
        for (id, decision) in changes { decisions[id] = decision }
        advance()
        store.save(decisions, as: "decisions.json")
        refreshMarkedBytes()
    }

    /// Moves to the next photo that hasn't been decided yet.
    func advance() {
        while position < candidates.count, decisions[candidates[position].id] != nil {
            position += 1
        }
    }

    func undo() {
        guard let step = undoStack.popLast() else { return }
        for change in step.changes { decisions[change.id] = change.previous }
        position = step.position
        store.save(decisions, as: "decisions.json")
        refreshMarkedBytes()
    }

    var canUndo: Bool { !undoStack.isEmpty }

    /// Direct change from the grid view (nil = undecided).
    func setDecision(_ id: String, _ decision: Decision?) {
        decisions[id] = decision
        store.save(decisions, as: "decisions.json")
        refreshMarkedBytes()
    }

    // MARK: - Marked for deletion

    var markedIDs: [String] {
        decisions.filter { $0.value == .delete && itemsByID[$0.key] != nil }
            .map(\.key)
            .sorted { (itemsByID[$0]?.creationDate ?? .distantPast) < (itemsByID[$1]?.creationDate ?? .distantPast) }
    }

    func photo(_ id: String) -> PhotoItem? { itemsByID[id] }

    func unmark(_ id: String) {
        decisions[id] = .keep
        store.save(decisions, as: "decisions.json")
        refreshMarkedBytes()
    }

    func refreshMarkedBytes() {
        let assets = markedIDs.compactMap { itemsByID[$0] }
        markedBytes = nil
        Task.detached(priority: .utility) {
            let total = assets.reduce(Int64(0)) { $0 + $1.fileSize }
            await MainActor.run { self.markedBytes = total }
        }
    }
}
