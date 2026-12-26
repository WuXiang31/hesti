import AppKit
import SwiftUI

struct ContentView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        switch model.phase {
        case .needsAccess:
            OnboardingView()
        case .denied:
            DeniedView()
        case .idle:
            ProgressView("Getting ready…")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .task { await model.scan() }
        case let .scanning(done, total):
            ScanningView(done: done, total: total)
        case .ready:
            MainView()
        }
    }
}

struct OnboardingView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(spacing: 18) {
            Image(systemName: "photo.stack")
                .font(.system(size: 56))
                .foregroundStyle(.tint)
            Text("Free up space by clearing out photos you don't want")
                .font(.title2.bold())
                .multilineTextAlignment(.center)
            VStack(alignment: .leading, spacing: 8) {
                Label("Finds blurry, dark, accidental and duplicate shots", systemImage: "sparkle.magnifyingglass")
                Label("Everything runs on this Mac — nothing is uploaded", systemImage: "lock.shield")
                Label("Never deletes anything without asking you first", systemImage: "hand.raised")
                Label("Deleted photos can be restored from Recently Deleted for 30 days", systemImage: "arrow.uturn.backward.circle")
                Label("Learns from what you keep and delete, so suggestions get better over time", systemImage: "brain")
            }
            .foregroundStyle(.secondary)
            Button("Continue") {
                Task { await model.requestAccess() }
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            Button("Or Clean Up a Folder of Photos…") {
                if let url = FolderPicker.choose() { model.useFolder(url) }
            }
            .buttonStyle(.link)
        }
        .padding(40)
        .frame(maxWidth: 520)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct DeniedView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if model.accessRestricted {
            // A device profile or Screen Time: there's no switch to flip in System Settings.
            ContentUnavailableView {
                Label("Access to Photos is restricted", systemImage: "lock")
            } description: {
                Text("A profile or Screen Time on this Mac doesn't allow apps to see your photos. Whoever manages this Mac can change that.")
            } actions: {
                Button("Clean Up a Folder Instead…") {
                    if let url = FolderPicker.choose() { model.useFolder(url) }
                }
            }
        } else {
            denied
        }
    }

    private var denied: some View {
        ContentUnavailableView {
            Label("Hesti can't see your photos", systemImage: "photo.badge.exclamationmark")
        } description: {
            Text("Turn on Hesti in System Settings → Privacy & Security → Photos, then come back.")
        } actions: {
            Button("Open System Settings") {
                if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Photos") {
                    NSWorkspace.shared.open(url)
                }
            }
            Button("Check Again") { model.refreshAuthorization() }
            Button("Clean Up a Folder Instead…") {
                if let url = FolderPicker.choose() { model.useFolder(url) }
            }
        }
    }
}

struct ScanningView: View {
    let done: Int
    let total: Int

    var body: some View {
        VStack(spacing: 14) {
            ProgressView(value: Double(done), total: Double(max(total, 1)))
                .frame(width: 360)
            Text("Looking at your photos… \(done) of \(total)")
                .font(.headline)
            Text("Only small previews are used — your full-size photos are never downloaded.\nYou can start reviewing after the first few hundred photos.")
                .font(.body)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .padding(40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct MainView: View {
    @Environment(AppModel.self) private var model
    @State private var selection: SidebarItem? = .kind(.similar)

    private func count(_ kind: SuggestionKind) -> Int {
        model.sure.filter { $0.kind == kind }.count
    }

    private func kindRow(_ kind: SuggestionKind, icon: String, count: Int) -> some View {
        Label {
            HStack {
                Text(kind.shortTitle)
                Spacer()
                Text(verbatim: "\(count)").foregroundStyle(.secondary)
            }
        } icon: { Image(systemName: icon) }
        .tag(SidebarItem.kind(kind))
    }

    var body: some View {
        NavigationSplitView {
            List(selection: $selection) {
                Section {
                    SourcePicker()
                }
                Section("Suggested to Delete") {
                    kindRow(.similar, icon: "square.on.square", count: model.similarGroupsToReview.count)
                    kindRow(.screenshot, icon: "iphone", count: count(.screenshot))
                    kindRow(.poor, icon: "camera.metering.unknown", count: count(.poor))
                    if count(.learned) > 0 {
                        kindRow(.learned, icon: "wand.and.stars", count: count(.learned))
                    }
                }
                Section {
                    Label {
                        HStack {
                            Text("Not Sure")
                            Spacer()
                            Text(verbatim: "\(model.remaining)").foregroundStyle(.secondary)
                        }
                    } icon: { Image(systemName: "questionmark.square.dashed") }
                    .tag(SidebarItem.review)
                    Label {
                        HStack {
                            Text("Marked to Delete")
                            Spacer()
                            Text("\(model.markedIDs.count)").foregroundStyle(.secondary)
                        }
                    } icon: { Image(systemName: "trash") }
                    .tag(SidebarItem.marked)
                    Label {
                        HStack {
                            Text("Learning")
                            Spacer()
                            if model.training {
                                ProgressView().controlSize(.small)
                            } else if let ap = model.junkModel?.averagePrecision {
                                Text("\(Int((ap * 100).rounded()))%").foregroundStyle(.secondary)
                            }
                        }
                    } icon: { Image(systemName: "brain") }
                    .tag(SidebarItem.learning)
                }
            }
            .safeAreaInset(edge: .bottom) {
                if let progress = model.importProgress {
                    VStack(alignment: .leading, spacing: 6) {
                        ProgressView(value: Double(progress.done), total: Double(max(progress.total, 1)))
                        Text("Importing \(progress.done) of \(progress.total)…")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                    .padding(12)
                } else if let progress = model.scanProgress {
                    VStack(alignment: .leading, spacing: 6) {
                        ProgressView(value: Double(progress.done), total: Double(max(progress.total, 1)))
                        Text("Scanning \(progress.done) of \(progress.total)…")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                        Text("You can start reviewing now.")
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                    }
                    .padding(12)
                }
            }
            .navigationSplitViewColumnWidth(min: 210, ideal: 230)
        } detail: {
            if model.photoCount == 0 && model.scanProgress == nil && selection != .learning {
                EmptyLibraryView()
            } else {
                switch selection ?? .kind(.similar) {
                case .kind(.similar): SimilarShotsView()
                case .kind(let kind): SuggestionGridView(kind: kind)
                case .review: ReviewView()
                case .marked: MarkedView()
                case .learning: LearningView()
                }
            }
        }
        .toolbar {
            ToolbarItem {
                Button { model.rescan() } label: {
                    Label("Scan for New Photos", systemImage: "arrow.clockwise")
                }
            }
        }
        .alert("Hesti", isPresented: Binding(
            get: { model.message != nil },
            set: { if !$0 { model.message = nil } }
        )) {
            Button("OK") { model.message = nil }
        } message: {
            Text(model.message ?? "")
        }
    }
}

/// No photos to look at: a new or empty library (or only videos), or a folder without images.
struct EmptyLibraryView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        ContentUnavailableView {
            Label("No photos yet", systemImage: "photo.on.rectangle.angled")
        } description: {
            if model.isFolder {
                Text("This folder has no photos Hesti can read. Choose another folder, or switch back to the Photos library.")
            } else {
                Text("When there are photos in your library, Hesti will find the ones worth clearing.")
            }
        } actions: {
            Button("Scan for New Photos") { model.rescan() }
            Button("Clean Up a Folder of Photos…") {
                if let url = FolderPicker.choose() { model.useFolder(url) }
            }
        }
    }
}

/// Switch between the Photos library and a folder of image files.
struct SourcePicker: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Menu {
            Button {
                model.usePhotosLibrary()
            } label: {
                Label("Photos Library", systemImage: "photo.on.rectangle")
            }
            if let folder = model.rememberedFolder {
                Button {
                    model.useFolder(folder)
                } label: {
                    Label { Text(verbatim: folder.lastPathComponent) } icon: { Image(systemName: "folder") }
                }
            }
            Divider()
            Button("Choose a Folder…") {
                if let url = FolderPicker.choose() { model.useFolder(url) }
            }
        } label: {
            switch model.source {
            case .photos:
                Label("Photos Library", systemImage: "photo.on.rectangle")
            case .folder(let url):
                Label { Text(verbatim: url.lastPathComponent) } icon: { Image(systemName: "folder") }
            }
        }
        .help("Clean up the Photos library or a folder of photos")
        .disabled(model.scanProgress != nil)
    }
}

enum FolderPicker {
    /// Asks for a folder of photos. Its subfolders are included.
    @MainActor
    static func choose() -> URL? {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = String(localized: "Clean Up This Folder")
        panel.message = String(localized: "Choose a folder of photos (its subfolders are included). Photos you delete go to the Trash.")
        return panel.runModal() == .OK ? panel.url : nil
    }
}
