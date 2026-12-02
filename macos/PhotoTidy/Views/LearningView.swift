import AppKit
import SwiftUI

/// How well Photo Tidy has learned your taste, and ways to teach it more.
struct LearningView: View {
    @Environment(AppModel.self) private var model
    @State private var sensitivity = 0.4

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                Text("Learning your taste")
                    .font(.largeTitle.bold())

                statusSection
                sensitivitySection
                importSection
            }
            .padding(28)
            .frame(maxWidth: 720, alignment: .leading)
        }
        .onAppear { sensitivity = model.preferences.sensitivity }
    }

    // MARK: Status

    @ViewBuilder private var statusSection: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 10) {
                if let m = model.junkModel {
                    HStack(spacing: 28) {
                        Stat(value: "\(Int((m.averagePrecision * 100).rounded()))%", label: "accuracy (average precision)")
                        Stat(value: "\(m.positives)", label: "photos you didn't want")
                        Stat(value: "\(m.negatives)", label: "photos you kept")
                    }
                    let randomScore = max(1, Int((m.junkShare * 100).rounded()))
                    let times = m.junkShare > 0 ? Int((m.averagePrecision / m.junkShare).rounded()) : 0
                    Group {
                        if times > 1 {
                            Text("Measured on photos it wasn't trained on. Guessing at random would score about \(randomScore)% — this is \(times)× better.")
                        } else {
                            Text("Measured on photos it wasn't trained on. Guessing at random would score about \(randomScore)%.")
                        }
                    }
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    if !m.measuredInApp {
                        Label("This number is measured mostly on imported photos, so it may be optimistic. Review and delete some suggestions here and it will switch to a fair measurement on your library.", systemImage: "info.circle")
                            .foregroundStyle(.secondary)
                    }
                    if m.measuredInApp, m.imported > 0 {
                        Group {
                            if m.usedImported ?? true {
                                Text("Your imported past deletions are helping.")
                            } else {
                                Text("Your imported past deletions didn't help on your library, so they're set aside for now.")
                            }
                        }
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    }
                    if m.looksTooGood {
                        Label("This is suspiciously perfect — something other than the photos themselves may be giving the answer away. Please report it on GitHub.", systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                    }
                    let when = m.trainedAt.formatted(date: .abbreviated, time: .shortened)
                    Group {
                        if m.imported > 0 {
                            Text("Last trained \(when) · includes \(m.imported) imported past deletions")
                        } else {
                            Text("Last trained \(when)")
                        }
                    }
                    .font(.callout)
                        .foregroundStyle(.secondary)
                } else {
                    Text("Not trained yet. Review a few hundred photos (or import your past deletions below) and Photo Tidy will learn what you don't want.")
                        .font(.body)
                }
                Button(model.training ? LocalizedStringKey("Training…") : LocalizedStringKey("Train Now")) {
                    Task { await model.train(explain: true) }
                }
                .disabled(model.training)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(8)
        } label: {
            Text("Status").font(.title3.bold())
        }
    }

    // MARK: Sensitivity

    @ViewBuilder private var sensitivitySection: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 10) {
                Slider(value: $sensitivity, in: 0...1) {
                    Text("Suggestions")
                } minimumValueLabel: {
                    Text("Careful").font(.callout)
                } maximumValueLabel: {
                    Text("Thorough").font(.callout)
                } onEditingChanged: { editing in
                    if !editing { model.preferences.sensitivity = sensitivity }
                }
                if let m = model.junkModel {
                    let threshold = m.threshold(recall: Preferences(sensitivity: sensitivity).targetRecall)
                    Text("Catches about \(Int((m.recall(at: threshold) * 100).rounded()))% of the photos you'd delete; about \(Int((m.precision(at: threshold) * 100).rounded()))% of its suggestions will be ones you'd delete.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                } else {
                    Text("Careful shows fewer suggestions that are almost always right; Thorough catches more but you'll keep more of them.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(8)
        } label: {
            Text("How many suggestions").font(.title3.bold())
        }
    }

    // MARK: Import

    @ViewBuilder private var importSection: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 10) {
                Text("Used the photo-tidy command-line tool before? Photos in Recently Deleted can't be seen by apps, but the tool can export small previews of them for Photo Tidy to learn from.")
                    .font(.body)
                Text("Step 1 — in the Terminal app, run:")
                    .font(.body.weight(.semibold))
                HStack(spacing: 10) {
                    Text("photo-tidy export-deleted")
                        .font(.system(.body, design: .monospaced))
                        .textSelection(.enabled)
                        .padding(8)
                        .background(RoundedRectangle(cornerRadius: 6).fill(.quaternary))
                    Button("Copy Command") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString("photo-tidy export-deleted", forType: .string)
                    }
                }
                Text("Step 2 — when it's done, choose the folder it created (photo-tidy-deleted in your home folder):")
                    .font(.body.weight(.semibold))
                HStack {
                    Button("Import Past Deletions…") { chooseFolder() }
                        .disabled(model.importProgress != nil)
                    if let p = model.importProgress {
                        ProgressView(value: Double(p.done), total: Double(max(p.total, 1)))
                            .frame(width: 200)
                        Text("\(p.done) / \(p.total)").monospacedDigit().foregroundStyle(.secondary)
                    } else if model.importedCount > 0 {
                        Text("\(model.importedCount) imported").foregroundStyle(.secondary)
                    }
                }
            }
            .padding(8)
        } label: {
            Text("Import past deletions").font(.title3.bold())
        }
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = String(localized: "Import")
        panel.message = String(localized: "Choose the folder created by “photo-tidy export-deleted” (usually photo-tidy-deleted in your home folder).")
        if panel.runModal() == .OK, let url = panel.url {
            Task { await model.importPastDeletions(from: url) }
        }
    }
}

private struct Stat: View {
    let value: String
    let label: LocalizedStringKey

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value).font(.system(size: 30, weight: .bold, design: .rounded))
            Text(label).font(.callout).foregroundStyle(.secondary)
        }
    }
}
