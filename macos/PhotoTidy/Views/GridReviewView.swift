import Photos
import SwiftUI

/// Everything Photo Tidy is sure about, already selected. Skim it, click the few you want to
/// keep, then delete the rest in one go.
struct SuggestedView: View {
    @Environment(AppModel.self) private var model
    @State private var confirming = false

    private let columns = [GridItem(.adaptive(minimum: 150, maximum: 220), spacing: 10)]

    var body: some View {
        let toDelete = model.sureToDelete.count
        let wholeGroups = model.wholeGroupsDeleted.count
        VStack(spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Suggested to Delete")
                        .font(.title2.bold())
                    Text("Everything here is selected. Click the photos you want to keep, then delete the rest. In a group of similar shots, click Photo Tidy’s pick to swap it for another.")
                        .font(.body)
                        .foregroundStyle(.secondary)
                    if wholeGroups > 0 {
                        Label("\(wholeGroups) groups of similar shots will be deleted completely — no photo of them is kept.",
                              systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                    }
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
                                    if kind == .similar {
                                        ForEach(groups(of: items), id: \.first) { ids in
                                            groupGrid(ids)
                                        }
                                    } else {
                                        LazyVGrid(columns: columns, spacing: 10) {
                                            ForEach(items) { item in
                                                SuggestedCell(photo: item.photo, kept: model.isKept(item.id), pick: false,
                                                              reason: Reason.localized(item.reasons.first ?? "")) {
                                                    model.toggleSpared(item.id)
                                                }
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
        .confirmationDialog(model.isFolder ? Text("Move \(toDelete) photos to the Trash?") : Text("Move \(toDelete) photos to Recently Deleted?"),
                            isPresented: $confirming) {
            Button("Delete \(toDelete) Photos", role: .destructive) {
                Task { await model.deleteSuggested() }
            }
        } message: {
            // One Text: a dialog shows a single message.
            (wholeGroups > 0
                ? Text("\(wholeGroups) groups of similar shots will be deleted completely.") + Text(verbatim: " ")
                : Text(verbatim: ""))
            + (model.isFolder
                ? Text("You can restore them from the Trash until you empty it.")
                : Text("You can still restore them from Recently Deleted in Photos for 30 days."))
        }
    }
}

extension SuggestedView {
    /// Each group of similar shots: Photo Tidy's picks first, then the rest of the group that's
    /// suggested for deletion.
    func groups(of items: [Candidate]) -> [[String]] {
        var order: [String] = []
        var members: [String: [String]] = [:]
        for item in items {
            let key = item.group?.first ?? item.id
            if members[key] == nil {
                order.append(key)
                members[key] = item.keepers ?? []
            }
            members[key]?.append(item.id)
        }
        return order.compactMap { members[$0] }
    }

    func groupGrid(_ ids: [String]) -> some View {
        let picks = Set(model.keeperIDs)
        let allGone = ids.first.map { model.wholeGroupsDeleted.contains($0) } ?? false
        return VStack(alignment: .leading, spacing: 8) {
            if allGone {
                Label("This whole group will be deleted", systemImage: "exclamationmark.triangle.fill")
                    .font(.callout)
                    .foregroundStyle(.orange)
            }
            LazyVGrid(columns: columns, spacing: 10) {
            ForEach(ids, id: \.self) { id in
                if let photo = model.photo(id) {
                    let isPick = picks.contains(id)
                    let reason = isPick ? "" : Reason.localized(model.sure.first { $0.id == id }?.reasons.first ?? "")
                    SuggestedCell(photo: photo, kept: model.isKept(id), pick: isPick, reason: reason) {
                        if isPick { model.toggleDropped(id) } else { model.toggleSpared(id) }
                    }
                }
            }
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color.secondary.opacity(0.08)))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(allGone ? Color.orange : Color.clear, lineWidth: 2))
    }
}

/// Photos that will be deleted have a red trash badge; ones being kept are green, and Photo
/// Tidy's pick in a group of similar shots says so.
struct SuggestedCell: View {
    let photo: PhotoItem
    let kept: Bool
    let pick: Bool
    let reason: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 6) {
                PhotoImage(photo: photo, side: 400)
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
                    if pick && kept {
                        Label("Best shot · keeping", systemImage: "star.fill").foregroundStyle(.green)
                    } else if kept {
                        Text("Keeping").foregroundStyle(.green)
                    } else if pick {
                        Text("Deleting instead").foregroundStyle(.red)
                    } else {
                        Text(verbatim: reason).foregroundStyle(.secondary)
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
