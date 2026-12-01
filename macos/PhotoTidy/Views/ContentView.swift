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
            }
            .foregroundStyle(.secondary)
            Button("Allow Access to Photos") {
                Task { await model.requestAccess() }
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
        }
        .padding(40)
        .frame(maxWidth: 520)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct DeniedView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        ContentUnavailableView {
            Label("Photo Tidy can't see your photos", systemImage: "photo.badge.exclamationmark")
        } description: {
            Text("Turn on Photo Tidy in System Settings → Privacy & Security → Photos, then come back.")
        } actions: {
            Button("Open System Settings") {
                if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Photos") {
                    NSWorkspace.shared.open(url)
                }
            }
            Button("Check Again") { model.refreshAuthorization() }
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
            Text("Only small previews are used, so nothing extra is downloaded or stored.\nThe first scan takes a while; later scans only look at new photos.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .padding(40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct MainView: View {
    @Environment(AppModel.self) private var model
    @State private var selection: SidebarItem? = .review

    var body: some View {
        NavigationSplitView {
            List(selection: $selection) {
                Label {
                    HStack {
                        Text("To Review")
                        Spacer()
                        Text("\(max(0, model.candidates.count - model.position))").foregroundStyle(.secondary)
                    }
                } icon: { Image(systemName: "rectangle.stack") }
                .tag(SidebarItem.review)
                Label {
                    HStack {
                        Text("Marked to Delete")
                        Spacer()
                        Text("\(model.markedIDs.count)").foregroundStyle(.secondary)
                    }
                } icon: { Image(systemName: "trash") }
                .tag(SidebarItem.marked)
            }
            .navigationSplitViewColumnWidth(min: 200, ideal: 220)
        } detail: {
            switch selection ?? .review {
            case .review: ReviewView()
            case .marked: MarkedView()
            }
        }
        .toolbar {
            ToolbarItem {
                Button { model.rescan() } label: {
                    Label("Scan for New Photos", systemImage: "arrow.clockwise")
                }
            }
        }
        .alert("Photo Tidy", isPresented: Binding(
            get: { model.message != nil },
            set: { if !$0 { model.message = nil } }
        )) {
            Button("OK") { model.message = nil }
        } message: {
            Text(model.message ?? "")
        }
    }
}
