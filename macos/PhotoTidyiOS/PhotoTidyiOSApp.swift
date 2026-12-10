import Photos
import SwiftUI

/// Hesti for iPhone. Shares the analysis, rules, learning and model with the Mac app
/// (PhotoTidy/Analysis, Model, Photos); only the screens here are iPhone-specific.
@main
struct PhotoTidyiOSApp: App {
    @State private var model = AppModel()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
                // Keep the screen on while measuring, so a long first scan isn't paused by
                // auto-lock (iOS stops apps soon after they leave the screen).
                .onChange(of: model.scanProgress != nil, initial: true) { _, busy in
                    UIApplication.shared.isIdleTimerDisabled = busy
                }
        }
        .onChange(of: scenePhase) { _, phase in
            switch phase {
            case .background:
                model.saveProgress()
            case .active:
                // Back from Settings after allowing access.
                if case .denied = model.phase { model.refreshAuthorization() }
            default:
                break
            }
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
                Label("Deleted photos can be restored from Recently Deleted for 30 days", systemImage: "arrow.uturn.backward.circle")
            }
            .foregroundStyle(.secondary)
            Spacer()
            Button {
                Task { await model.requestAccess() }
            } label: {
                Text("Continue")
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
        if model.accessRestricted {
            // Screen Time or a device profile: there's no switch to flip in Settings › Hesti.
            ContentUnavailableView {
                Label("Access to Photos is restricted", systemImage: "lock")
            } description: {
                Text("Screen Time or a profile on this iPhone doesn't allow apps to see your photos. Whoever manages it can change that.")
            }
        } else {
            denied
        }
    }

    private var denied: some View {
        ContentUnavailableView {
            Label("Hesti can't see your photos", systemImage: "photo.badge.exclamationmark")
        } description: {
            Text("Allow access in Settings › Hesti › Photos, then come back.")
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
            Text("Only small previews are used — your full-size photos are never downloaded.\nYou can start reviewing after the first few hundred photos.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .padding(32)
        .overlay(alignment: .bottom) {
            Text("Keep Hesti open until this finishes.")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .padding(.bottom, 24)
        }
    }
}
