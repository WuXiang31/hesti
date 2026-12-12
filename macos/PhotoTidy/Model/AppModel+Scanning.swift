import Foundation
import Photos

// Scanning: measuring each photo from a small preview, then the slower extras
// (faces, highlights, text in old screenshots) for the photos that need them.
extension AppModel {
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
    func measureGroupExtras() async {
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

    /// Reads screenshots (on this device, with Apple's text recognition) to find throwaway
    /// ones. Only screenshots old enough to suggest (Rules.screenshotAge) are read.
    func readOldScreenshots() async {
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

        func milliseconds(_ d: Duration) -> Int {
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
    nonisolated static let analysisQueue =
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

    func saveFeatures() {
        store.save(features, as: "features.json")
    }
}
