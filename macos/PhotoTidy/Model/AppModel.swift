import Foundation
import Observation
import Photos

@MainActor
@Observable
final class AppModel {
    enum Phase: Equatable {
        case needsAccess
        case denied
        case idle
        case scanning(done: Int, total: Int)
        case ready
    }

    // Album names shared with the photo-tidy command-line tool.
    let deleteAlbum = "To Delete"
    let reviewAlbum = "To Review"

    var phase: Phase = .needsAccess
    var candidates: [Candidate] = []
    var position = 0
    var decisions: [String: Decision] = [:]
    var message: String?
    var markedBytes: Int64?
    var busy = false

    @ObservationIgnored private var features: [String: PhotoFeatures] = [:]
    @ObservationIgnored private var assetsByID: [String: PHAsset] = [:]
    private var undoStack: [(id: String, previous: Decision?, position: Int)] = []
    @ObservationIgnored private let store = Store()
    @ObservationIgnored private let rules = Rules()

    init() {
        features = store.load("features.json", as: [String: PhotoFeatures].self) ?? [:]
        decisions = store.load("decisions.json", as: [String: Decision].self) ?? [:]
        refreshAuthorization()
    }

    // MARK: - Access

    func refreshAuthorization() {
        switch PhotoLibrary.authorizationStatus() {
        case .authorized, .limited: phase = .idle
        case .notDetermined: phase = .needsAccess
        default: phase = .denied
        }
    }

    func requestAccess() async {
        _ = await PhotoLibrary.requestAccess()
        refreshAuthorization()
    }

    // MARK: - Scanning

    /// Measures every photo not measured yet (from small previews), then rebuilds suggestions.
    func scan() async {
        let assets = PhotoLibrary.fetchPhotos()
        assetsByID = Dictionary(assets.map { ($0.localIdentifier, $0) }, uniquingKeysWith: { a, _ in a })
        let todo = assets.filter { features[$0.localIdentifier] == nil }
        phase = .scanning(done: 0, total: todo.count)

        var done = 0
        var next = 0
        let parallel = 4
        await withTaskGroup(of: (String, PhotoFeatures?).self) { group in
            while next < min(parallel, todo.count) {
                let asset = todo[next]
                next += 1
                group.addTask { (asset.localIdentifier, await AppModel.measure(asset)) }
            }
            while let result = await group.next() {
                if let measured = result.1 { features[result.0] = measured }
                done += 1
                if done % 20 == 0 || done == todo.count {
                    phase = .scanning(done: done, total: todo.count)
                }
                if done % 500 == 0 { saveFeatures() }
                if next < todo.count {
                    let asset = todo[next]
                    next += 1
                    group.addTask { (asset.localIdentifier, await AppModel.measure(asset)) }
                }
            }
        }
        saveFeatures()
        rebuildSuggestions(assets)
        phase = .ready
    }

    nonisolated static func measure(_ asset: PHAsset) async -> PhotoFeatures? {
        guard let image = await PhotoLibrary.cgImage(for: asset, side: 512) else { return nil }
        return ImageAnalyzer.analyze(image)
    }

    func rescan() {
        phase = .idle   // ContentView starts a scan when idle
    }

    private func rebuildSuggestions(_ assets: [PHAsset]) {
        let protectedIDs = PhotoLibrary.idsInUserAlbums(excluding: [deleteAlbum, reviewAlbum])
        let reasons = rules.suggestions(for: assets, features: features, protectedIDs: protectedIDs)
        candidates = assets.compactMap { asset in
            let id = asset.localIdentifier
            guard let why = reasons[id], decisions[id] == nil else { return nil }
            return Candidate(id: id, asset: asset, reasons: why)
        }
        position = 0
        undoStack = []
        refreshMarkedBytes()
    }

    private func saveFeatures() {
        store.save(features, as: "features.json")
    }

    // MARK: - Reviewing

    var current: Candidate? {
        position < candidates.count ? candidates[position] : nil
    }

    func decide(_ decision: Decision) {
        guard let candidate = current else { return }
        undoStack.append((candidate.id, decisions[candidate.id], position))
        decisions[candidate.id] = decision
        position += 1
        store.save(decisions, as: "decisions.json")
        if decision == .delete { refreshMarkedBytes() }
    }

    func undo() {
        guard let last = undoStack.popLast() else { return }
        decisions[last.id] = last.previous
        position = last.position
        store.save(decisions, as: "decisions.json")
        refreshMarkedBytes()
    }

    var canUndo: Bool { !undoStack.isEmpty }

    // MARK: - Marked for deletion

    var markedIDs: [String] {
        decisions.filter { $0.value == .delete && assetsByID[$0.key] != nil }
            .map(\.key)
            .sorted { (assetsByID[$0]?.creationDate ?? .distantPast) < (assetsByID[$1]?.creationDate ?? .distantPast) }
    }

    func asset(_ id: String) -> PHAsset? { assetsByID[id] }

    func unmark(_ id: String) {
        decisions[id] = .keep
        store.save(decisions, as: "decisions.json")
        refreshMarkedBytes()
    }

    func refreshMarkedBytes() {
        let assets = markedIDs.compactMap { assetsByID[$0] }
        markedBytes = nil
        Task.detached(priority: .utility) {
            let total = assets.reduce(Int64(0)) { $0 + PhotoLibrary.fileSize(of: $1) }
            await MainActor.run { self.markedBytes = total }
        }
    }

    /// Moves the marked photos to Recently Deleted (macOS asks for confirmation first).
    func deleteMarked() async {
        let ids = markedIDs
        let assets = ids.compactMap { assetsByID[$0] }
        guard !assets.isEmpty else { return }
        busy = true
        defer { busy = false }
        do {
            try await PhotoLibrary.delete(assets)
            rememberDeleted(ids)
            for id in ids {
                decisions[id] = nil
                assetsByID[id] = nil
            }
            store.save(decisions, as: "decisions.json")
            candidates.removeAll { ids.contains($0.id) }
            position = min(position, candidates.count)
            message = "Moved \(ids.count) photos to Recently Deleted. You can restore them there for 30 days."
            refreshMarkedBytes()
        } catch {
            message = "Nothing was deleted. (\(error.localizedDescription))"
        }
    }

    /// The command-line workflow: put marked photos into the "To Delete" album instead.
    func addMarkedToAlbum() async {
        let ids = markedIDs
        let assets = ids.compactMap { assetsByID[$0] }
        guard !assets.isEmpty else { return }
        busy = true
        defer { busy = false }
        do {
            try await PhotoLibrary.add(assets, toAlbum: deleteAlbum)
            message = "Added \(ids.count) photos to the “\(deleteAlbum)” album. Nothing was deleted."
        } catch {
            message = "Couldn't add to the album. (\(error.localizedDescription))"
        }
    }

    /// Deleted photos are remembered so the learning step (stage 2) can use them.
    private func rememberDeleted(_ ids: [String]) {
        var junk = Set(store.load("junk.json", as: [String].self) ?? [])
        junk.formUnion(ids)
        store.save(Array(junk), as: "junk.json")
    }

    var cacheSize: Int64 { store.sizeOnDisk() }

    func clearCache() {
        features = [:]
        store.remove("features.json")
        rescan()
    }
}
