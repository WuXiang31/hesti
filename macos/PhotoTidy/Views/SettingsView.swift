import AppKit
import SwiftUI

/// Photo Tidy ▸ Settings… (⌘,)
struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @State private var language = AppLanguage.current

    var body: some View {
        @Bindable var model = model
        Form {
            Section {
                Picker("Language", selection: $language) {
                    ForEach(AppLanguage.allCases) { option in
                        Text(verbatim: option.label).tag(option)
                    }
                }
                .onChange(of: language) { _, newValue in newValue.apply() }
                if language != AppLanguage.atLaunch {
                    HStack {
                        // Shown in both languages: the person may not read the current one.
                        Text(verbatim: "Takes effect after reopening · 重新打开后生效")
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button {
                            AppLanguage.relaunch()
                        } label: {
                            Text(verbatim: "Reopen Now · 立即重新打开")
                        }
                    }
                }
            }

            Section {
                Toggle("Favorites", isOn: $model.preferences.keepFavorites)
                Toggle("Edited photos", isOn: $model.preferences.keepEdited)
                Toggle("Photos that are in any of your albums", isOn: $model.preferences.keepInOtherAlbum)
                Toggle("Saved images (downloaded or from chat apps)", isOn: $model.preferences.keepSavedImages)
            } header: {
                Text("Never suggest")
            } footer: {
                Text("Tip: put photos you always want to keep (e.g. movie stills, receipts) into an album.")
                    .foregroundStyle(.secondary)
            }

            Section("Storage") {
                LabeledContent("Photo Tidy's own data") {
                    Text(ByteCountFormatter.string(fromByteCount: model.cacheSize, countStyle: .file))
                }
                Button("Clear Measurements and Rescan") { model.clearCache() }
                Text("Your decisions, imported deletions and what it learned are kept.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .frame(width: 480)
        .padding(.vertical, 8)
    }
}

/// The app's own language setting, separate from the system language. Stored the standard
/// macOS way (this app's "AppleLanguages" default), which takes effect on the next launch.
enum AppLanguage: String, CaseIterable, Identifiable {
    case system
    case english = "en"
    case chinese = "zh-Hans"

    var id: String { rawValue }

    /// Each language is named in itself, so you can find yours whatever the app is showing.
    var label: String {
        switch self {
        case .system: return String(localized: "Same as System")
        case .english: return "English"
        case .chinese: return "简体中文"
        }
    }

    private static let key = "AppleLanguages"

    /// The setting the app was opened with (read once, at launch), to tell whether the
    /// choice in Settings still needs a restart.
    static let atLaunch = AppLanguage.current

    static var current: AppLanguage {
        // Only this app's own setting, not the system-wide list.
        let domain = Bundle.main.bundleIdentifier.flatMap { UserDefaults.standard.persistentDomain(forName: $0) }
        guard let first = (domain?[key] as? [String])?.first else { return .system }
        if first.hasPrefix("zh") { return .chinese }
        if first.hasPrefix("en") { return .english }
        return .system
    }

    func apply() {
        if self == .system {
            UserDefaults.standard.removeObject(forKey: Self.key)
        } else {
            UserDefaults.standard.set([rawValue], forKey: Self.key)
        }
    }

    /// Opens a fresh copy of the app, then quits this one.
    static func relaunch() {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.createsNewApplicationInstance = true
        NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: configuration) { _, _ in
            DispatchQueue.main.async { NSApp.terminate(nil) }
        }
    }
}
