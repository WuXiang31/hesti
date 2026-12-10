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
        case scanning(done: Int, total: Int)   // only shown before there is anything to review
        case ready
    }

    struct ScanProgress: Equatable {
        var done: Int
        var total: Int
    }

    private struct UndoStep {
        var changes: [(id: String, previous: Decision?)]
        var position: Int
    }

    /// Where the photos come from: the Photos library, or a folder you chose. Each is cleaned
    /// up on its own.
    enum Source: Equatable {
        case photos
        case folder(URL)
    }

    private(set) var source: Source = .photos
    /// The last folder you chose (kept when you switch back to the Photos library).
    private(set) var rememberedFolder: URL?
    @ObservationIgnored private var accessedFolder: URL?
    /// Every source scanned so far (the library, each folder) → the photos it had last time.
    /// Learning uses all of them, so what it learns doesn't depend on which one is open.
    @ObservationIgnored private var knownIDs: [String: [String]] = [:]

    private var sourceKey: String {
        switch source {
        case .photos: return "photos"
        case .folder(let url): return "folder:" + url.path
        }
    }

    var isFolder: Bool {
        if case .folder = source { return true }
        return false
    }

    // Album names shared with the photo-tidy command-line tool.
    let deleteAlbum = "To Delete"
    let reviewAlbum = "To Review"

    var phase: Phase = .needsAccess
    /// Non-nil while a scan is running in the background.
    var scanProgress: ScanProgress?
    /// Suggestions Hesti isn't sure about, reviewed one at a time ("Not Sure").
    var candidates: [Candidate] = []
    /// Suggestions it is sure about, shown all at once and pre-selected ("Suggested to Delete").
    var sure: [Candidate] = []
    /// Sure suggestions you clicked to keep. They're saved as "keep" when you delete the rest.
    var spared: Set<String> = []
    /// Photos Hesti chose to keep from a group of similar shots, that you clicked to
    /// delete instead (because you prefer another shot of the group).
    var dropped: Set<String> = []
    var position = 0
    var decisions: [String: Decision] = [:]
    var message: String?
    var markedBytes: Int64?
    var busy = false
    private var undoStack: [UndoStep] = []

    @ObservationIgnored private var features: [String: PhotoFeatures] = [:]
    @ObservationIgnored private var itemsByID: [String: PhotoItem] = [:]
    @ObservationIgnored private var allItems: [PhotoItem] = [] {
        didSet { if photoCount != allItems.count { photoCount = allItems.count } }
    }
    /// How many photos Hesti can see. 0: the library is empty (or only has videos), or no
    /// photos were selected with "Selected Photos" access.
    private(set) var photoCount = 0
    /// Screen Time or a device profile blocks access to Photos, so it can't be allowed here.
    private(set) var accessRestricted = false
    @ObservationIgnored private var scanning = false
    /// iPhone "Selected Photos" access: Hesti only sees the photos you picked.
    var limitedAccess = false
    @ObservationIgnored private var libraryWatcher: LibraryWatcher?
    /// The library changed while a scan was running: look again once it's done.
    @ObservationIgnored private var rescanQueued = false
    @ObservationIgnored private let store = Store()
    @ObservationIgnored private var imported: [String: PhotoFeatures] = [:]

    /// The learned model, once there's enough to learn from.
    var junkModel: JunkModel?
    var training = false
    /// Non-nil while importing past deletions.
    var importProgress: ScanProgress?
    var importedCount: Int { imported.count }

    var preferences = Preferences() {
        didSet {
            guard preferences != oldValue else { return }
            store.save(preferences, as: "preferences.json")
            rebuildSuggestions()
        }
    }

    private var rules: Rules {
        var rules = Rules()
        rules.keep.favorites = preferences.keepFavorites
        rules.keep.edited = preferences.keepEdited
        rules.keep.inOtherAlbum = preferences.keepInOtherAlbum
        rules.keep.savedImages = preferences.keepSavedImages
        return rules
    }

    init() {
        #if os(macOS)
        _ = AppLanguage.atLaunch
        #endif
        features = store.load("features.json", as: [String: PhotoFeatures].self) ?? [:]
        decisions = store.load("decisions.json", as: [String: Decision].self) ?? [:]
        knownIDs = store.load("known-ids.json", as: [String: [String]].self) ?? [:]
        imported = store.load("imported.json", as: [String: PhotoFeatures].self) ?? [:]
        junkModel = store.load("model.json", as: JunkModel.self)
        if imported.values.contains(where: { !$0.isCurrent }) || (junkModel?.featureVersion ?? 0) < PhotoFeatures.currentVersion {
            // Measured the old way: they'd no longer match photos measured from the library.
            imported = imported.filter { $0.value.isCurrent }
            store.save(imported, as: "imported.json")
            junkModel = nil
            store.remove("model.json")
        }
        preferences = store.load("preferences.json", as: Preferences.self) ?? Preferences()
        rememberedFolder = Self.loadFolderBookmark()
        if UserDefaults.standard.string(forKey: Self.sourceKey) == "folder", let folder = rememberedFolder {
            useFolder(folder)
        } else {
            refreshAuthorization()
        }
    }

    // MARK: - Source

    private static let sourceKey = "source"
    private static let bookmarkKey = "folderBookmark"

    /// Clean up the image files in a folder (and its subfolders) instead of the Photos library.
    func useFolder(_ url: URL) {
        guard !scanning else { return }
        stopFolderAccess()
        if url.startAccessingSecurityScopedResource() { accessedFolder = url }
        #if os(macOS)
        if let bookmark = try? url.bookmarkData(options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil) {
            UserDefaults.standard.set(bookmark, forKey: Self.bookmarkKey)
        }
        #endif
        UserDefaults.standard.set("folder", forKey: Self.sourceKey)
        rememberedFolder = url
        switchSource(to: .folder(url))
        phase = .idle
    }

    func usePhotosLibrary() {
        guard !scanning else { return }
        stopFolderAccess()
        UserDefaults.standard.set("photos", forKey: Self.sourceKey)
        switchSource(to: .photos)
        refreshAuthorization()
    }

    private func switchSource(to newSource: Source) {
        source = newSource
        allItems = []
        itemsByID = [:]
        candidates = []
        sure = []
        spared = []
        dropped = []
        position = 0
        undoStack = []
        markedBytes = nil
    }

    private func stopFolderAccess() {
        accessedFolder?.stopAccessingSecurityScopedResource()
        accessedFolder = nil
    }

    /// The folder you chose last time (the sandbox only lets the app back in with a bookmark).
    private static func loadFolderBookmark() -> URL? {
        #if os(macOS)
        guard let data = UserDefaults.standard.data(forKey: bookmarkKey) else { return nil }
        var stale = false
        return try? URL(resolvingBookmarkData: data, options: .withSecurityScope,
                        relativeTo: nil, bookmarkDataIsStale: &stale)
        #else
        return nil   // iOS: photos come from the library only
        #endif
    }

    // MARK: - Access

    func refreshAuthorization() {
        guard !isFolder else { return }
        let status = PhotoLibrary.authorizationStatus()
        limitedAccess = status == .limited
        accessRestricted = status == .restricted
        switch status {
        case .authorized, .limited:
            phase = .idle
            watchLibrary()
        case .notDetermined: phase = .needsAccess
        default: phase = .denied
        }
    }

    func requestAccess() async {
        _ = await PhotoLibrary.requestAccess()
        refreshAuthorization()
    }

    /// Photos taken, deleted or edited elsewhere, or a change to which photos Hesti may
    /// see: look again. Only new photos get measured, so this is cheap. Without this, a photo
    /// deleted in Photos would still be suggested here, and deleting it would fail.
    private func watchLibrary() {
        guard libraryWatcher == nil else { return }
        libraryWatcher = LibraryWatcher { [weak self] in self?.libraryChanged() }
    }

    private func libraryChanged() {
        guard !isFolder else { return }
        limitedAccess = PhotoLibrary.authorizationStatus() == .limited
        guard case .ready = phase else { return }   // the first scan picks everything up anyway
        if scanning { rescanQueued = true } else { rescan() }
    }

    /// Writes what's been measured so far (e.g. when the app goes to the background and may
    /// be closed by the system), so the next launch carries on instead of starting over.
    func saveProgress() {
        saveFeatures()
    }

    // MARK: - Scanning

    /// Measures every photo not measured yet (from small previews). You can start reviewing
    /// as soon as the first few hundred are done; suggestions refresh as the scan goes on.
    func scan() async {
        guard !scanning else { return }
        scanning = true
        defer {
            scanning = false
            if rescanQueued {
                rescanQueued = false
                rescan()
            }
        }

        let source = self.source
        let assets = await AppModel.offMain {
            switch source {
            case .photos: return PhotoLibrary.fetchPhotos().map(PhotoItem.init)
            case .folder(let url): return FolderLibrary.fetchPhotos(in: url)
            }
        }
        allItems = assets
        itemsByID = Dictionary(assets.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        knownIDs[sourceKey] = assets.map(\.id)
        store.save(knownIDs, as: "known-ids.json")
        let todo = assets.filter { !(features[$0.id]?.isCurrent ?? false) }

        if todo.isEmpty {
            await refreshSuggestions()
            phase = .ready
            await measureGroupExtras()
            await readOldScreenshots()
            if junkModel == nil { await train() }
            return
        }
        // With a usable cache, show the review screen right away and scan in the background.
        if features.count > 200 {
            await refreshSuggestions()
            phase = .ready
        } else {
            phase = .scanning(done: 0, total: todo.count)
        }
        scanProgress = ScanProgress(done: 0, total: todo.count)

        var done = 0
        var next = 0
        // Leave a couple of cores free so the app (and your Mac) stay responsive while scanning.
        let parallel = max(2, ProcessInfo.processInfo.activeProcessorCount - 2)
        await withTaskGroup(of: (String, PhotoFeatures?).self) { group in
            while next < min(parallel, todo.count) {
                let asset = todo[next]
                next += 1
                group.addTask { (asset.id, await AppModel.measure(asset)) }
            }
            while let result = await group.next() {
                if let measured = result.1 { features[result.0] = measured }
                done += 1
                if done % 20 == 0 || done == todo.count {
                    scanProgress = ScanProgress(done: done, total: todo.count)
                    if case .scanning = phase { phase = .scanning(done: done, total: todo.count) }
                }
                if done % 500 == 0 {
                    saveFeatures()
                    await refreshSuggestions()
                    phase = .ready
                }
                if next < todo.count {
                    let asset = todo[next]
                    next += 1
                    group.addTask { (asset.id, await AppModel.measure(asset)) }
                }
            }
        }
        saveFeatures()
        await refreshSuggestions()
        scanProgress = nil
        phase = .ready
        await measureGroupExtras()
        await readOldScreenshots()
        await train()
    }

    /// Photos measured before Hesti looked at faces and blown-out highlights: measure
    /// those for the ones in a group of similar shots (only they need it, to pick the best).
    private func measureGroupExtras() async {
        let assets = allItems
        let features = self.features
        let rules = self.rules
        let todo: [PhotoItem] = await AppModel.offMain {
            rules.similarGroups(assets, features: features)
                .flatMap { $0 }
                .filter { features[$0.id]?.faceCount == nil || features[$0.id]?.brightFraction == nil }
        }
        guard !todo.isEmpty else { return }
        scanProgress = ScanProgress(done: 0, total: todo.count)
        defer { scanProgress = nil }

        var done = 0
        var next = 0
        let parallel = max(2, ProcessInfo.processInfo.activeProcessorCount - 2)
        await withTaskGroup(of: (String, ImageAnalyzer.GroupExtras?).self) { group in
            while next < min(parallel, todo.count) {
                let asset = todo[next]
                next += 1
                group.addTask { (asset.id, await AppModel.measureGroupExtras(asset)) }
            }
            while let result = await group.next() {
                if let extras = result.1, var f = self.features[result.0] {
                    f.faceCount = extras.faceCount
                    f.faceQuality = extras.faceQuality
                    f.brightFraction = extras.brightFraction
                    self.features[result.0] = f
                }
                done += 1
                if done % 20 == 0 || done == todo.count {
                    scanProgress = ScanProgress(done: done, total: todo.count)
                }
                if done % 100 == 0 { await refreshSuggestions() }
                if next < todo.count {
                    let asset = todo[next]
                    next += 1
                    group.addTask { (asset.id, await AppModel.measureGroupExtras(asset)) }
                }
            }
        }
        saveFeatures()
        await refreshSuggestions()
    }

    /// Reads screenshots older than three weeks (on this Mac, with Apple's text recognition)
    /// to find throwaway ones. Newer screenshots aren't read at all.
    private func readOldScreenshots() async {
        let rules = self.rules
        let inLibrary = !isFolder
        let excluded: Set<String> = [deleteAlbum, reviewAlbum]
        // Screenshots your keep rules protect (favorites, in an album…) are never suggested,
        // so there's no point reading them.
        let protectedIDs = inLibrary
            ? await AppModel.offMain { PhotoLibrary.idsInUserAlbums(excluding: excluded) }
            : []
        let old = allItems.filter {
            rules.isOldScreenshot($0) && features[$0.id] != nil
                && features[$0.id]?.screenshotTopic == nil
        }
        let todo = old.filter { !rules.isProtected($0, protectedIDs: protectedIDs) }
        guard !todo.isEmpty else { return }
        scanProgress = ScanProgress(done: 0, total: todo.count)
        defer { scanProgress = nil }

        var done = 0
        var next = 0
        var timing = ScreenshotTiming()
        let started = ContinuousClock.now
        let parallel = max(2, ProcessInfo.processInfo.activeProcessorCount - 2)
        await withTaskGroup(of: (String, ScreenshotReading?).self) { group in
            while next < min(parallel, todo.count) {
                let asset = todo[next]
                next += 1
                group.addTask { (asset.id, await AppModel.readScreenshot(asset)) }
            }
            while let result = await group.next() {
                if let reading = result.1, var f = self.features[result.0] {
                    f.screenshotTopic = reading.topic
                    self.features[result.0] = f
                    timing.add(reading)
                }
                done += 1
                if done % 20 == 0 || done == todo.count {
                    scanProgress = ScanProgress(done: done, total: todo.count)
                }
                if done % 200 == 0 { saveFeatures() }
                // Show what's found so far instead of waiting for the end.
                if done % 50 == 0 { await refreshSuggestions() }
                if next < todo.count {
                    let asset = todo[next]
                    next += 1
                    group.addTask { (asset.id, await AppModel.readScreenshot(asset)) }
                }
            }
        }
        // Where the time goes, in Xcode's console (to know what's worth speeding up).
        let total = ContinuousClock.now - started
        print("[Hesti] Read \(todo.count) old screenshots (skipped \(old.count - todo.count) protected) "
              + "in \(total.formatted(.units(allowed: [.seconds], fractionalPart: .show(length: 1)))) "
              + "with \(parallel) at a time · per screenshot: getting the image \(timing.averageFetch) ms, "
              + "reading it \(timing.averageRead) ms")
        saveFeatures()
        await refreshSuggestions()
    }

    /// One screenshot read: what kind it is, and how long each half took.
    struct ScreenshotReading: Sendable {
        var topic: String
        var fetch: Duration
        var read: Duration
    }

    private struct ScreenshotTiming {
        var count = 0
        var fetch: Duration = .zero
        var read: Duration = .zero

        mutating func add(_ reading: ScreenshotReading) {
            count += 1
            fetch += reading.fetch
            read += reading.read
        }

        var averageFetch: Int { milliseconds(fetch) }
        var averageRead: Int { milliseconds(read) }

        private func milliseconds(_ d: Duration) -> Int {
            guard count > 0 else { return 0 }
            let (seconds, attoseconds) = d.components
            return Int((Double(seconds) + Double(attoseconds) / 1e18) * 1000 / Double(count))
        }
    }

    nonisolated static func readScreenshot(_ asset: PhotoItem) async -> ScreenshotReading? {
        let clock = ContinuousClock()
        let start = clock.now
        // Big enough for text to be readable (512 px is not), small enough to read quickly.
        guard let image = await asset.cgImage(side: 1200) else { return nil }
        let fetched = clock.now
        let topic: String = await withCheckedContinuation { continuation in
            analysisQueue.async {
                continuation.resume(returning: ImageAnalyzer.screenshotTopic(image))
            }
        }
        return ScreenshotReading(topic: topic, fetch: fetched - start, read: clock.now - fetched)
    }

    nonisolated static func measureGroupExtras(_ asset: PhotoItem) async -> ImageAnalyzer.GroupExtras? {
        guard let image = await asset.cgImage(side: 512) else { return nil }
        return await withCheckedContinuation { continuation in
            analysisQueue.async {
                continuation.resume(returning: ImageAnalyzer.groupExtras(image))
            }
        }
    }

    /// Heavy, blocking work (pixels + Vision) runs on its own queue so it never ties up Swift's
    /// shared task threads — otherwise the previews in the UI wait until the scan is finished.
    nonisolated private static let analysisQueue =
        DispatchQueue(label: "PhotoTidy.analysis", qos: .utility, attributes: .concurrent)

    nonisolated static func measure(_ asset: PhotoItem) async -> PhotoFeatures? {
        guard let image = await asset.cgImage(side: 512) else { return nil }
        return await withCheckedContinuation { continuation in
            analysisQueue.async {
                continuation.resume(returning: ImageAnalyzer.analyze(image))
            }
        }
    }

    func rescan() {
        guard !scanning else { return }
        Task { await scan() }
    }

    /// Recomputes suggestions in the background (fire and forget).
    private func rebuildSuggestions() {
        Task { await refreshSuggestions() }
    }

    @ObservationIgnored private var suggestionGeneration = 0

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

    nonisolated private static func computeCandidates(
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

    private func saveFeatures() {
        store.save(features, as: "features.json")
    }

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

    private func apply(_ changes: [(String, Decision)]) {
        undoStack.append(UndoStep(changes: changes.map { (id: $0.0, previous: decisions[$0.0]) }, position: position))
        for (id, decision) in changes { decisions[id] = decision }
        advance()
        store.save(decisions, as: "decisions.json")
        refreshMarkedBytes()
    }

    /// Moves to the next photo that hasn't been decided yet.
    private func advance() {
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
    private func groupChoices(deleting: Set<String>) -> [GroupChoice] {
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

    private func rememberGroupChoices(_ choices: [GroupChoice]) {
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
    private func delete(_ ids: [String]) async -> Bool {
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
    private func rememberDeleted(_ ids: [String]) {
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
