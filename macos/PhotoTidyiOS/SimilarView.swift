import Photos
import SwiftUI

/// Similar shots, one group per page: swipe between groups, tap photos to choose which to keep,
/// confirm the group. Confirmed deletions are collected and deleted together at the end, so iOS
/// asks for permission once, not once per group.
struct SimilarView: View {
    @Environment(AppModel.self) private var model
    @State private var page = 0

    /// Each group still to look at: Photo Tidy's picks first, then the shots it would delete.
    private var groups: [[String]] {
        var order: [String] = []
        var members: [String: [String]] = [:]
        for candidate in model.sure where candidate.kind == .similar && model.decisions[candidate.id] == nil {
            let key = candidate.group?.first ?? candidate.id
            if members[key] == nil {
                order.append(key)
                members[key] = (candidate.keepers ?? []).filter { model.decisions[$0] == nil }
            }
            members[key]?.append(candidate.id)
        }
        return order.compactMap { members[$0] }
    }

    var body: some View {
        let groups = self.groups
        Group {
            if groups.isEmpty {
                ContentUnavailableView {
                    Label("All done here", systemImage: "checkmark.circle")
                } description: {
                    Text("Nothing left to clear in this category.")
                }
            } else {
                VStack(spacing: 8) {
                    Text("Group \(min(page, groups.count - 1) + 1) of \(groups.count) · swipe for the next")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    TabView(selection: $page) {
                        ForEach(Array(groups.enumerated()), id: \.element.first) { index, ids in
                            GroupPage(ids: ids)
                                .tag(index)
                        }
                    }
                    .tabViewStyle(.page(indexDisplayMode: .never))
                }
            }
        }
        .navigationTitle(Text(SuggestionKind.similar.shortTitle))
        .navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .bottom) { MarkedBar() }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    model.undo()
                } label: {
                    Label("Undo", systemImage: "arrow.uturn.backward")
                }
                .disabled(!model.canUndo)
            }
        }
        .onChange(of: groups.count) { _, count in
            // A confirmed group disappears; stay on the one that moved into its place.
            page = min(page, max(0, count - 1))
        }
    }
}

/// One group: the photo that will be kept, large, and every shot of the group below.
struct GroupPage: View {
    @Environment(AppModel.self) private var model
    let ids: [String]

    private var kept: [String] { ids.filter { model.isKept($0) } }

    var body: some View {
        let kept = self.kept
        VStack(spacing: 14) {
            if let first = kept.first ?? ids.first, let photo = model.photo(first) {
                FitImage(photo: photo)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .overlay(alignment: .topLeading) {
                        Label(kept.isEmpty ? "All of them will be deleted" : "Keeping",
                              systemImage: kept.isEmpty ? "exclamationmark.triangle.fill" : "star.fill")
                            .font(.footnote.weight(.semibold))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(.ultraThinMaterial, in: Capsule())
                            .padding(10)
                    }
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(ids, id: \.self) { id in
                        if let photo = model.photo(id) {
                            GridTile(photo: photo, kept: model.isKept(id)) { toggle(id) }
                                .frame(width: 84)
                        }
                    }
                }
                .padding(.horizontal, 16)
            }
            .frame(height: 88)

            Text("Tap the photos you want to keep")
                .font(.footnote)
                .foregroundStyle(.secondary)

            HStack(spacing: 10) {
                Button {
                    model.decideGroup(ids, keep: Set(ids))
                } label: {
                    Text("Keep All").frame(maxWidth: .infinity, minHeight: 46)
                }
                .buttonStyle(.bordered)

                Button {
                    model.decideGroup(ids, keep: Set(kept))
                } label: {
                    Group {
                        if kept.isEmpty {
                            Text("Delete All \(ids.count)")
                        } else {
                            Text("Keep \(kept.count), Delete \(ids.count - kept.count)")
                        }
                    }
                    .frame(maxWidth: .infinity, minHeight: 46)
                }
                .buttonStyle(.borderedProminent)
                .tint(.red)
            }
            .font(.headline)
            .padding(.horizontal, 16)
        }
        .padding(.vertical, 8)
    }

    private func toggle(_ id: String) {
        if model.keeperIDs.contains(id) { model.toggleDropped(id) } else { model.toggleSpared(id) }
    }
}

/// Everything marked for deletion so far (here or in Not Sure), deleted in one go.
struct MarkedBar: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let count = model.markedIDs.count
        if count > 0 {
            Button(role: .destructive) {
                Task { await model.deleteMarked() }
            } label: {
                Group {
                    if let bytes = model.markedBytes {
                        Text("Delete \(count) Marked · \(ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file))")
                    } else {
                        Text("Delete \(count) Marked")
                    }
                }
                .font(.headline)
                .frame(maxWidth: .infinity, minHeight: 50)
            }
            .buttonStyle(.borderedProminent)
            .tint(.red)
            .disabled(model.busy)
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .background(.bar)
        }
    }
}

/// A larger preview that shows the whole photo.
struct FitImage: View {
    let photo: PhotoItem
    @State private var image: UIImage?

    var body: some View {
        ZStack {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .clipShape(RoundedRectangle(cornerRadius: 14))
            } else {
                ProgressView()
            }
        }
        .padding(.horizontal, 16)
        .task(id: photo.id) {
            image = await photo.image(side: 1400)
        }
    }
}
