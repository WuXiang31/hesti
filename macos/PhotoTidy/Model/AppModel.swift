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

    struct UndoStep {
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
    @ObservationIgnored var accessedFolder: URL?
    /// Every source scanned so far (the library, each folder) → the photos it had last time.
    /// Learning uses all of them, so what it learns doesn't depend on which one is open.
    @ObservationIgnored var knownIDs: [String: [String]] = [:]

    var sourceKey: String {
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
    var undoStack: [UndoStep] = []

    @ObservationIgnored var features: [String: PhotoFeatures] = [:]
    @ObservationIgnored var itemsByID: [String: PhotoItem] = [:]
    @ObservationIgnored var allItems: [PhotoItem] = [] {
        didSet { if photoCount != allItems.count { photoCount = allItems.count } }
    }
    /// How many photos Hesti can see. 0: the library is empty (or only has videos), or no
    /// photos were selected with "Selected Photos" access.
    private(set) var photoCount = 0
    /// Screen Time or a device profile blocks access to Photos, so it can't be allowed here.
    private(set) var accessRestricted = false
    @ObservationIgnored var scanning = false
    /// iPhone "Selected Photos" access: Hesti only sees the photos you picked.
    var limitedAccess = false
    @ObservationIgnored var libraryWatcher: LibraryWatcher?
    /// The library changed while a scan was running: look again once it's done.
    @ObservationIgnored var rescanQueued = false
    @ObservationIgnored var suggestionGeneration = 0
    @ObservationIgnored let store = Store()
    @ObservationIgnored var imported: [String: PhotoFeatures] = [:]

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

    var rules: Rules {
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

    static let sourceKey = "source"
    static let bookmarkKey = "folderBookmark"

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
}
