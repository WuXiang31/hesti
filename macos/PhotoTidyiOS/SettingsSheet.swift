import SwiftUI

/// How many suggestions, what's never suggested, and what Photo Tidy has learned — the same
/// settings as the Mac app, without the technical numbers.
struct SettingsSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var sensitivity = 0.4

    var body: some View {
        @Bindable var model = model
        NavigationStack {
            Form {
                Section {
                    VStack(alignment: .leading, spacing: 8) {
                        Slider(value: $sensitivity, in: 0...1) {
                            Text("How many suggestions")
                        } minimumValueLabel: {
                            Text("Careful").font(.caption)
                        } maximumValueLabel: {
                            Text("Thorough").font(.caption)
                        } onEditingChanged: { editing in
                            if !editing { model.preferences.sensitivity = sensitivity }
                        }
                        if let catches = catchesPercent {
                            Text("Finds about \(catches)% of the photos you'd delete.")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                    }
                } header: {
                    Text("How many suggestions")
                } footer: {
                    Text("Careful suggests fewer photos and is rarely wrong; Thorough finds more but needs a closer look.")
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
                }

                Section {
                    Label {
                        if let learned = model.junkModel?.positives, learned > 0 {
                            Text("Learned from \(learned) photos you deleted. Suggestions get better the more you use it.")
                        } else {
                            Text("Photo Tidy learns from what you keep and delete. Delete a few dozen photos and its suggestions start to follow your taste.")
                        }
                    } icon: {
                        Image(systemName: "brain")
                    }
                    .font(.subheadline)
                } header: {
                    Text("Learning")
                }
            }
            .navigationTitle(Text("Settings"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .onAppear { sensitivity = model.preferences.sensitivity }
        }
    }

    /// Share of your junk the learned model would catch at this setting (nil before training).
    private var catchesPercent: Int? {
        guard let m = model.junkModel else { return nil }
        let threshold = m.threshold(recall: Preferences(sensitivity: sensitivity).targetRecall)
        return Int((m.recall(at: threshold) * 100).rounded())
    }
}
