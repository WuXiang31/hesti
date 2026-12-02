import SwiftUI

/// Everything Photo Tidy is sure about, already selected. Skim it, click the few you want to
/// keep, then delete the rest in one go.
struct SuggestedView: View {
    @Environment(AppModel.self) private var model
    @State private var confirming = false

    private let columns = [GridItem(.adaptive(minimum: 150, maximum: 220), spacing: 10)]

    var body: some View {
        let toDelete = model.sureToDelete.count
        VStack(spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Suggested to Delete")
                        .font(.title2.bold())
                    Text("Everything here is selected. Click the photos you want to keep, then delete the rest.")
                        .font(.body)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("Delete \(toDelete) Photos…", role: .destructive) {
                    confirming = true
                }
                .buttonStyle(.borderedProminent)
                .tint(.red)
                .controlSize(.large)
                .disabled(toDelete == 0 || model.busy)
            }
            .padding(20)

            Divider()

            if model.sure.isEmpty {
                ContentUnavailableView {
                    Label("Nothing obvious to delete", systemImage: "checkmark.circle")
                } description: {
                    Text(model.remaining > 0
                         ? LocalizedStringKey("Have a look at “Not Sure” for the rest.")
                         : LocalizedStringKey("No photos need a look right now."))
                }
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 24, pinnedViews: [.sectionHeaders]) {
                        ForEach(SuggestionKind.allCases, id: \.self) { kind in
                            let items = model.sure.filter { $0.kind == kind }
                            if !items.isEmpty {
                                Section {
                                    LazyVGrid(columns: columns, spacing: 10) {
                                        ForEach(items) { item in
                                            SuggestedCell(candidate: item, kept: model.spared.contains(item.id)) {
                                                model.toggleSpared(item.id)
                                            }
                                        }
                                    }
                                } header: {
                                    HStack(alignment: .firstTextBaseline) {
                                        Text(kind.title)
                                            .font(.headline)
                                        Text(verbatim: "\(items.count)")
                                            .foregroundStyle(.secondary)
                                        Spacer()
                                    }
                                    .padding(.vertical, 6)
                                    .background(.background)
                                }
                            }
                        }
                    }
                    .padding(20)
                }
            }
        }
        .confirmationDialog("Move \(toDelete) photos to Recently Deleted?", isPresented: $confirming) {
            Button("Delete \(toDelete) Photos", role: .destructive) {
                Task { await model.deleteSuggested() }
            }
        } message: {
            Text("You can still restore them from Recently Deleted in Photos for 30 days.")
        }
    }
}

/// Selected photos have a red trash badge; one you clicked to keep turns green.
struct SuggestedCell: View {
    let candidate: Candidate
    let kept: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 6) {
                AssetImage(asset: candidate.asset, side: 400)
                    .frame(height: 150)
                    .frame(maxWidth: .infinity)
                    .background(.quaternary)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                    .overlay(RoundedRectangle(cornerRadius: 8)
                        .stroke(kept ? Color.green : Color.red.opacity(0.7), lineWidth: kept ? 4 : 2))
                    .overlay(alignment: .topTrailing) {
                        Image(systemName: kept ? "checkmark.circle.fill" : "trash.circle.fill")
                            .font(.title2)
                            .symbolRenderingMode(.palette)
                            .foregroundStyle(.white, kept ? Color.green : Color.red)
                            .padding(6)
                    }
                Group {
                    if kept {
                        Text("Keeping").foregroundStyle(.green)
                    } else {
                        Text(verbatim: Reason.localized(candidate.reasons.first ?? "")).foregroundStyle(.secondary)
                    }
                }
                .font(.callout)
                .lineLimit(1)
            }
        }
        .buttonStyle(.plain)
        .help(kept ? LocalizedStringKey("Click to delete this one after all") : LocalizedStringKey("Click to keep this one"))
        .accessibilityLabel(kept ? Text("Keeping") : Text("Will be deleted"))
    }
}
