import Photos
import SwiftUI

/// Similar shots as a feed: one group per screen with its photos side by side, swipe up for
/// the next group (like short videos), swipe sideways through a group, tap a photo to see it
/// full screen. Overview shows every group at once. What you set is what gets deleted, all
/// groups together, when you tap Delete (iOS asks once).
struct SimilarView: View {
    @Environment(AppModel.self) private var model
    @State private var current: String?
    @State private var showingOverview = false
    @State private var viewer: ViewerContext?
    @State private var size: Int64?
    @State private var confirmingWholeGroups = false

    private var groups: [SimilarGroup] { model.similarGroupsToReview }

    private var toDelete: [String] { model.toDelete(in: .similar) }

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
                feed(groups)
            }
        }
        .navigationTitle(Text(SuggestionKind.similar.shortTitle))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    showingOverview = true
                } label: {
                    Label("All Groups", systemImage: "square.grid.2x2")
                }
                .disabled(groups.isEmpty)
            }
            ToolbarItem(placement: .bottomBar) {
                DeleteButton(count: toDelete.count, bytes: size) {
                    if model.wholeGroupsDeleted.isEmpty {
                        Task { await model.deleteSuggested(kind: .similar) }
                    } else {
                        confirmingWholeGroups = true
                    }
                }
            }
        }
        .toolbar(groups.isEmpty ? .hidden : .visible, for: .bottomBar)
        .task(id: toDelete) {
            size = nil
            size = await totalSize(of: toDelete.compactMap { model.photo($0) })
        }
        .sheet(isPresented: $showingOverview) {
            SimilarOverview(groups: groups, current: current) { picked in
                current = picked
                showingOverview = false
            }
        }
        .fullScreenCover(item: $viewer) { PhotoViewer(context: $0) }
        .confirmationDialog(Text("\(model.wholeGroupsDeleted.count) groups of similar shots will be deleted completely."),
                            isPresented: $confirmingWholeGroups, titleVisibility: .visible) {
            Button("Delete Anyway", role: .destructive) {
                Task { await model.deleteSuggested(kind: .similar) }
            }
        } message: {
            Text("In those groups you didn't keep any photo. Open All Groups to check them.")
        }
    }

    private func feed(_ groups: [SimilarGroup]) -> some View {
        ScrollView(.vertical) {
            LazyVStack(spacing: 0) {
                ForEach(Array(groups.enumerated()), id: \.element.id) { index, group in
                    GroupPage(group: group, number: index + 1, total: groups.count, isLast: index == groups.count - 1) { id in
                        viewer = ViewerContext(ids: group.ids, start: id)
                    }
                    .containerRelativeFrame([.horizontal, .vertical])
                    .id(group.id)
                }
            }
            .scrollTargetLayout()
        }
        // One group per swipe, snapping to each group's own page. (.paging moves by the scroll
        // view's height, which isn't quite a page here because of the bars at the top and
        // bottom, so the error added up and a swipe could skip a group.)
        .scrollTargetBehavior(.viewAligned(limitBehavior: .always))
        .scrollPosition(id: $current)
        .scrollIndicators(.hidden)
        .onChange(of: current) { _, id in prefetch(after: id, in: groups) }
        .onAppear { prefetch(after: current ?? groups.first?.id, in: groups) }
    }

    /// Loads the next groups' photos while you look at this one.
    private func prefetch(after id: String?, in groups: [SimilarGroup]) {
        let index = groups.firstIndex { $0.id == id } ?? 0
        let next = groups.dropFirst(index).prefix(2).flatMap(\.ids)
        ImageLoader.shared.prefetch(next.compactMap { model.photo($0) }, side: PreviewSize.card)
    }
}

/// One group, filling the screen: its photos side by side (swipe sideways), and a strip of all
/// of them to jump between and to see at a glance what's kept.
struct GroupPage: View {
    @Environment(AppModel.self) private var model
    let group: SimilarGroup
    let number: Int
    let total: Int
    let isLast: Bool
    let open: (String) -> Void
    /// The photo in front (nil until you swipe: the first, Hesti's pick).
    @State private var focused: String?

    var body: some View {
        let keptCount = group.ids.filter { model.isKept($0) }.count
        VStack(spacing: 12) {
            header(keptCount: keptCount)

            ScrollView(.horizontal) {
                LazyHStack(spacing: 12) {
                    ForEach(group.ids, id: \.self) { id in
                        if let photo = model.photo(id) {
                            PhotoCard(photo: photo, pickOf: id == group.pick ? group.ids.count : nil, kept: model.isKept(id),
                                      toggle: { model.toggleKeep(id) }, open: { open(id) })
                                .containerRelativeFrame(.horizontal, count: 10, span: 8, spacing: 12)
                                .id(id)
                        }
                    }
                }
                .scrollTargetLayout()
            }
            .contentMargins(.horizontal, 24, for: .scrollContent)
            .scrollTargetBehavior(.viewAligned)
            .scrollPosition(id: $focused)
            .scrollIndicators(.hidden)

            strip

            Label(isLast ? LocalizedStringKey("Last group") : LocalizedStringKey("Swipe up for the next group"),
                  systemImage: isLast ? "checkmark" : "chevron.up")
                .font(.caption)
                .foregroundStyle(.tertiary)
                .padding(.bottom, 6)
        }
        .padding(.top, 8)
    }

    private func header(keptCount: Int) -> some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Group \(number) of \(total)")
                    .font(.headline)
                if let date = group.date {
                    Text(date.formatted(date: .abbreviated, time: .shortened))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer()
            if keptCount == 0 {
                Label("All deleted", systemImage: "exclamationmark.triangle.fill")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.orange)
            } else {
                Text("Keep \(keptCount) · Delete \(group.ids.count - keptCount)")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 24)
    }

    /// Every photo of the group, small: tap to jump to it. Scrolls sideways when the group is
    /// wider than the screen, so no thumbnail is cut off out of reach.
    private var strip: some View {
        ViewThatFits(in: .horizontal) {
            stripRow   // fits: centred, as before
            ScrollView(.horizontal) { stripRow }
                .scrollIndicators(.hidden)
        }
    }

    private var stripRow: some View {
        HStack(spacing: 6) {
            ForEach(group.ids, id: \.self) { id in
                if let photo = model.photo(id) {
                    let kept = model.isKept(id)
                    let isFocused = (focused ?? group.pick) == id
                    Button {
                        withAnimation { focused = id }
                    } label: {
                        Thumbnail(photo: photo)
                            .frame(width: 48, height: 48)
                            .clipShape(RoundedRectangle(cornerRadius: 6))
                            .overlay(RoundedRectangle(cornerRadius: 6)
                                .stroke(kept ? Color.green : Color.red.opacity(0.7), lineWidth: isFocused ? 3 : 1.5))
                            .opacity(kept ? 1 : 0.6)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(kept ? Text("Keeping") : Text("Will be deleted"))
                }
            }
        }
        .padding(.horizontal, 24)
    }
}

/// One large photo, and under it whether it's Hesti's pick and whether it's kept.
/// Tap the photo to switch keep/delete (like the grids); the small corner button opens it
/// full screen. The card takes the photo's own shape, so a landscape shot isn't lost in a
/// tall white frame.
struct PhotoCard: View {
    let photo: PhotoItem
    /// For Hesti's pick: how many photos it was chosen from.
    let pickOf: Int?
    let kept: Bool
    let toggle: () -> Void
    let open: () -> Void

    var body: some View {
        // The photo and its labels stay together, centred in the space: a landscape shot
        // doesn't leave its labels stranded at the bottom of the screen.
        VStack(spacing: 12) {
            card
                // Unknown shape (e.g. an image file from a folder): fill the space instead.
                .aspectRatio(photo.aspectRatio, contentMode: .fit)
            HStack(spacing: 8) {
                if let pickOf {
                    // "Best of 8" says Hesti compared them, not just kept the first one.
                    Label("Best of \(pickOf)", systemImage: "star.fill")
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 9)
                        .background(Color(.tertiarySystemFill), in: Capsule())
                }
                KeepToggle(kept: kept, action: toggle)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .animation(.snappy(duration: 0.2), value: kept)
    }

    private var card: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 18)
                .fill(Color(.secondarySystemGroupedBackground))
            Button(action: toggle) {
                FitImage(photo: photo)
                    .padding(6)
                    .saturation(kept ? 1 : 0.4)
                    .opacity(kept ? 1 : 0.7)
            }
            .buttonStyle(.plain)
            .sensoryFeedback(.selection, trigger: kept)
            .accessibilityLabel(kept ? Text("Keeping") : Text("Will be deleted"))
            .accessibilityHint(Text("Double-tap to change"))
        }
        .overlay(RoundedRectangle(cornerRadius: 18).stroke(kept ? Color.green : .clear, lineWidth: 3))
        .overlay(alignment: .topTrailing) {
            Button(action: open) {
                Image(systemName: "arrow.up.left.and.arrow.down.right")
                    .font(.footnote.weight(.semibold))
                    .frame(width: 32, height: 32)
                    .background(.ultraThinMaterial, in: Circle())
                    // A bigger target than it looks.
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(4)
            .accessibilityLabel(Text("View Full Screen"))
        }
    }
}

/// Every group at once, to check what will happen and jump to one.
struct SimilarOverview: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let groups: [SimilarGroup]
    let current: String?
    let jump: (String) -> Void

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                List {
                    Section {
                        ForEach(Array(groups.enumerated()), id: \.element.id) { index, group in
                            Button {
                                jump(group.id)
                            } label: {
                                row(group, number: index + 1)
                            }
                            .buttonStyle(.plain)
                            .listRowBackground(group.id == current ? Color.accentColor.opacity(0.12) : nil)
                            .id(group.id)
                        }
                    } footer: {
                        Text("Tap a group to go to it.")
                    }
                }
                // Open where you are, not at group 1.
                .onAppear {
                    if let current { proxy.scrollTo(current, anchor: .center) }
                }
            }
            .navigationTitle(Text("All Groups"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
                ToolbarItem(placement: .topBarLeading) {
                    Button("Reset") {
                        // Back to Hesti's picks in every group.
                        let ids = Set(groups.flatMap(\.ids))
                        model.spared.subtract(ids)
                        model.dropped.subtract(ids)
                    }
                }
            }
        }
    }

    private func row(_ group: SimilarGroup, number: Int) -> some View {
        let kept = group.ids.filter { model.isKept($0) }.count
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Group \(number)").font(.subheadline.weight(.semibold))
                if let date = group.date {
                    Text(date.formatted(date: .abbreviated, time: .omitted))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if kept == 0 {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                        .accessibilityLabel(Text("All deleted"))
                }
                Text("Keep \(kept) · Delete \(group.ids.count - kept)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            // VoiceOver reads the row as "Group 3, 12 May, Keep 1 · Delete 3"; the thumbnails
            // themselves say nothing a listener can use.
            HStack(spacing: 4) {
                ForEach(group.ids.prefix(6), id: \.self) { id in
                    if let photo = model.photo(id) {
                        let isKept = model.isKept(id)
                        Thumbnail(photo: photo)
                            .frame(width: 52, height: 52)
                            .clipShape(RoundedRectangle(cornerRadius: 6))
                            .overlay(RoundedRectangle(cornerRadius: 6)
                                .stroke(isKept ? Color.green : Color.red.opacity(0.6), lineWidth: 2))
                            .opacity(isKept ? 1 : 0.55)
                    }
                }
                if group.ids.count > 6 {
                    Text(verbatim: "+\(group.ids.count - 6)")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 40)
                }
            }
            .accessibilityHidden(true)
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}
