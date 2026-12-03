import Photos
import SwiftUI

/// Photo Tidy for iPhone. Shares the analysis, rules, learning and model with the Mac app
/// (PhotoTidy/Analysis, Model, Photos); only the screens here are iPhone-specific.
@main
struct PhotoTidyiOSApp: App {
    @State private var model = AppModel()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
        }
    }
}

struct RootView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        switch model.phase {
        case .needsAccess:
            WelcomeView()
        case .denied:
            DeniedView()
        case .idle:
            ProgressView("Getting ready…")
                .task { await model.scan() }
        case let .scanning(done, total):
            ScanningView(done: done, total: total)
        case .ready:
            HomeView()
        }
    }
}

struct WelcomeView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(spacing: 24) {
            Spacer()
            Image(systemName: "photo.stack")
                .font(.system(size: 64))
                .foregroundStyle(.tint)
                .accessibilityHidden(true)
            Text("Free up space by clearing out photos you don't want")
                .font(.title2.bold())
                .multilineTextAlignment(.center)
            VStack(alignment: .leading, spacing: 12) {
                Label("Finds blurry, dark, accidental and duplicate shots", systemImage: "sparkle.magnifyingglass")
                Label("Everything runs on this iPhone — nothing is uploaded", systemImage: "lock.shield")
                Label("Never deletes anything without asking you first", systemImage: "hand.raised")
            }
            .foregroundStyle(.secondary)
            Spacer()
            Button {
                Task { await model.requestAccess() }
            } label: {
                Text("Allow Access to Photos")
                    .font(.headline)
                    .frame(maxWidth: .infinity, minHeight: 50)
            }
            .buttonStyle(.borderedProminent)
        }
        .padding(24)
    }
}

struct DeniedView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        ContentUnavailableView {
            Label("Photo Tidy can't see your photos", systemImage: "photo.badge.exclamationmark")
        } description: {
            Text("Allow access in Settings › Photo Tidy › Photos, then come back.")
        } actions: {
            Button("Open Settings") {
                if let url = URL(string: UIApplication.openSettingsURLString) {
                    UIApplication.shared.open(url)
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
        VStack(spacing: 16) {
            ProgressView(value: Double(done), total: Double(max(total, 1)))
            Text("Looking at your photos… \(done) of \(total)")
                .font(.headline)
            Text("Only small previews are used, so nothing extra is downloaded or stored.\nYou can start reviewing after the first few hundred photos.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .padding(32)
    }
}
