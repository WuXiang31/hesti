import Foundation
import Photos

// Sure suggestions by kind, keep/delete choices within groups, and deleting.
extension AppModel {
    /// The learned model has to be at least this sure for a photo to skip "Not Sure".
    nonisolated static let sureProbability: Float = 0.85

    // MARK: - Suggested to delete

    /// Sure suggestions that will be deleted (everything you didn't click to keep).
    var sureToDelete: [String] { toDelete(in: nil) }

    /// Sure suggestions of one kind (nil: all kinds) that will be deleted. Hesti's picks
    /// you clicked away belong to similar shots.
    func toDelete(in kind: SuggestionKind?) -> [String] {
        let suggested = sure.filter { (kind == nil || $0.kind == kind) && !spared.contains($0.id) }.map(\.id)
        return suggested + (kind == nil || kind == .similar ? dropped.sorted() : [])
    }

    /// Groups of similar shots (by their first photo) where every photo is going to be deleted,
    /// because you also clicked away Hesti's pick. Allowed, but worth a warning.
    var wholeGroupsDeleted: Set<String> {
        let deleting = Set(sureToDelete)
        var result = Set<String>()
        for candidate in sure {
            if let group = candidate.group, let first = group.first,
               group.allSatisfy({ deleting.contains($0) }) {
                result.insert(first)
            }
        }
        return result
    }

    /// Groups of similar shots with something suggested, each with every photo still
    /// undecided (Hesti's picks first), in the order they were taken.
    var similarGroupsToReview: [SimilarGroup] {
        var order: [String] = []
        var members: [String: [String]] = [:]
        var dates: [String: Date] = [:]
        for candidate in sure where candidate.kind == .similar && decisions[candidate.id] == nil {
            let key = candidate.group?.first ?? candidate.id
            if members[key] == nil {
                order.append(key)
                members[key] = (candidate.keepers ?? []).filter { decisions[$0] == nil }
                dates[key] = candidate.date
            }
            members[key]?.append(candidate.id)
        }
        return order.compactMap { key in
            guard let ids = members[key], ids.count > 1 else { return nil }
            return SimilarGroup(id: key, ids: ids, pick: key, date: dates[key])
        }
    }

    /// The photo under review and the next undecided ones after it.
    func upcoming(_ count: Int) -> [Candidate] {
        guard position < candidates.count else { return [] }
        return Array(candidates[position...].lazy.filter { self.decisions[$0.id] == nil }.prefix(count))
    }

    /// Whether a photo shown in "Suggested to Delete" is going to be kept.
    func isKept(_ id: String) -> Bool {
        spared.contains(id) || (keeperIDs.contains(id) && !dropped.contains(id))
    }

    /// The photos kept from groups of similar shots that have something suggested.
    var keeperIDs: Set<String> { Set(sure.compactMap(\.keepers).joined()) }

    /// Switch a suggested photo between keep and delete, whether it's Hesti's pick in a
    /// group of similar shots or a photo it suggested deleting.
    func toggleKeep(_ id: String) {
        if keeperIDs.contains(id) { toggleDropped(id) } else { toggleSpared(id) }
    }

    /// Click a photo Hesti kept from a group to delete it instead, and again to keep it.
    func toggleDropped(_ id: String) {
        if dropped.contains(id) { dropped.remove(id) } else { dropped.insert(id) }
    }

    /// Click a photo in "Suggested to Delete" to keep it; click again to delete it after all.
    func toggleSpared(_ id: String) {
        if spared.contains(id) { spared.remove(id) } else { spared.insert(id) }
    }

    /// Deletes every sure suggestion you didn't rescue, and remembers the rescued ones as
    /// "keep" so they aren't suggested again (and so Hesti learns from them).
    /// Only one kind (nil: everything): on iPhone each kind has its own screen, and deleting
    /// there shouldn't touch suggestions you haven't seen.
    func deleteSuggested(kind: SuggestionKind? = nil) async {
        let ids = toDelete(in: kind)
        guard !ids.isEmpty else { return }
        let choices = groupChoices(deleting: Set(ids))
        let deleted = await delete(ids)
        guard deleted else { return }
        rememberGroupChoices(choices)
        let rescued = Set(sure.filter { (kind == nil || $0.kind == kind) && spared.contains($0.id) }.map(\.id))
        for id in rescued { decisions[id] = .keep }
        store.save(decisions, as: "decisions.json")
        sure.removeAll { rescued.contains($0.id) }
        spared.subtract(rescued)
        if kind == nil || kind == .similar { dropped = [] }
    }

    /// For each group of similar shots where you overrode Hesti's pick: what you kept
    /// and what you deleted. Saved for later, so it can learn which shot you prefer.
    func groupChoices(deleting: Set<String>) -> [GroupChoice] {
        var seen = Set<String>()
        var choices: [GroupChoice] = []
        for candidate in sure {
            guard let group = candidate.group, let keepers = candidate.keepers,
                  let first = group.first, seen.insert(first).inserted else { continue }
            let overridden = group.contains { spared.contains($0) || dropped.contains($0) }
            guard overridden else { continue }
            choices.append(GroupChoice(group: group, suggestedKeep: keepers,
                                       kept: group.filter { !deleting.contains($0) },
                                       date: Date()))
        }
        return choices
    }

    func rememberGroupChoices(_ choices: [GroupChoice]) {
        guard !choices.isEmpty else { return }
        var all = store.load("group-choices.json", as: [GroupChoice].self) ?? []
        all.append(contentsOf: choices)
        store.save(all, as: "group-choices.json")
    }

    /// Moves the marked photos to Recently Deleted (macOS asks for confirmation first).
    func deleteMarked() async {
        await delete(markedIDs)
    }

    /// Moves these photos to Recently Deleted. Returns false if nothing was deleted.
    @discardableResult
    func delete(_ ids: [String]) async -> Bool {
        let assets = ids.compactMap { itemsByID[$0] }
        guard !assets.isEmpty else { return false }
        busy = true
        defer { busy = false }
        do {
            let gone = try await PhotoItem.delete(assets)
            let ids = ids.filter { gone.contains($0) }
            rememberDeleted(ids)
            for id in ids {
                decisions[id] = nil
                itemsByID[id] = nil
            }
            allItems.removeAll { gone.contains($0.id) }
            store.save(decisions, as: "decisions.json")
            let currentID = current?.id
            candidates.removeAll { gone.contains($0.id) }
            sure.removeAll { gone.contains($0.id) }
            spared.subtract(gone)
            dropped.subtract(gone)
            position = currentID.flatMap { id in candidates.firstIndex { $0.id == id } } ?? min(position, candidates.count)
            advance()
            undoStack = []
            if isFolder {
                message = String(localized: "Moved \(ids.count) photos to the Trash.")
            } else {
                message = String(localized: "Moved \(ids.count) photos to Recently Deleted. You can restore them there for 30 days.")
            }
            refreshMarkedBytes()
            Task { await train() }
            return true
        } catch {
            message = String(localized: "Nothing was deleted. (\(error.localizedDescription))")
            return false
        }
    }

    /// The command-line workflow: put marked photos into the "To Delete" album instead.
    func addMarkedToAlbum() async {
        let ids = markedIDs
        let assets = ids.compactMap { itemsByID[$0] }
        guard !assets.isEmpty else { return }
        busy = true
        defer { busy = false }
        do {
            try await PhotoLibrary.add(assets.compactMap(\.asset), toAlbum: deleteAlbum)
            message = String(localized: "Added \(ids.count) photos to the “\(deleteAlbum)” album. Nothing was deleted.")
        } catch {
            message = String(localized: "Couldn't add to the album. (\(error.localizedDescription))")
        }
    }

    /// Deleted photos are remembered (with their features) so the learning step can use them.
    func rememberDeleted(_ ids: [String]) {
        var junk = Set(store.load("junk.json", as: [String].self) ?? [])
        junk.formUnion(ids)
        store.save(Array(junk), as: "junk.json")
    }

    var cacheSize: Int64 { store.sizeOnDisk() }

    func clearCache() {
        guard !scanning else { return }
        features = [:]
        store.remove("features.json")
        rescan()
    }
}
