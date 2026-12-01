import SwiftUI

/// Photo Tidy ▸ Settings… (⌘,)
struct SettingsView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        Form {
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
