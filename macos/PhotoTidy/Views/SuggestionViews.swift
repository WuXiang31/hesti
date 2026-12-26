import Photos
import SwiftUI

// "Suggested to Delete", one page per kind (like the iPhone app): similar shots as rows, one
// group per row with its photos left to right; screenshots, blurry/dark and learned ones as a
// grid. Everything shown is going to be deleted except what you click to keep. Each page
// deletes only its own kind.

// MARK: - Similar shots

struct SimilarShotsView: View {
    @Environment(AppModel.self) private var model
    @State private var viewer: ViewerContext?
    @State private var hovered: String?
    @State private var showingOverview = false
    @State private var confirming = false
    @State private var jumpTo: String?
    /// The group at the top of the list, so the overview opens where you are.
    @State private var visibleGroup: String?

    var body: some View {
        let groups = model.similarGroupsToReview
        let toDelete = model.toDelete(in: .similar)
        let wholeGroups = model.wholeGroupsDeleted.count
        VStack(spacing: 0) {
            SuggestionHeader(
                title: Text(SuggestionKind.similar.shortTitle),
                subtitle: Text("\(groups.count) groups. Hesti keeps the best shot of each (green); the rest are deleted. Click any photo to switch it."),
                warning: wholeGroups > 0
                    ? Text("\(wholeGroups) groups of similar shots will be deleted completely — no photo of them is kept.")
                    : nil,
                count: toDelete.count,
                confirming: $confirming
            ) {
                Button {
                    showingOverview = true
                } label: {
                    Label("All Groups", systemImage: "square.grid.2x2")
                }
                .disabled(groups.isEmpty)
            }

            Divider()

            if groups.isEmpty {
                AllDoneView()
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 18) {
                            ForEach(Array(groups.enumerated()), id: \.element.id) { index, group in
                                SimilarRow(group: group, number: index + 1, total: groups.count,
                                           hovered: $hovered) { id in
                                    viewer = ViewerContext(ids: group.ids, start: id)
                                }
                                .id(group.id)
                            }
                        }
                        .scrollTargetLayout()
                        .padding(20)
                    }
                    .scrollPosition(id: $visibleGroup, anchor: .top)
                    .onChange(of: jumpTo) { _, id in
                        guard let id else { return }
                        withAnimation(.smooth) { proxy.scrollTo(id, anchor: .top) }
                        jumpTo = nil
                    }
                }
            }
        }
        .spaceToView(enabled: viewer == nil && !groups.isEmpty) {
            let group = groups.first { $0.ids.contains(hovered ?? "") } ?? groups[0]
            viewer = ViewerContext(ids: group.ids, start: hovered.flatMap { group.ids.contains($0) ? $0 : nil } ?? group.pick)
        }
        .photoViewer($viewer)
        .sheet(isPresented: $showingOverview) {
            SimilarOverview(groups: groups, current: visibleGroup ?? groups.first?.id) { id in
                showingOverview = false
                jumpTo = id
            }
        }
        .deleteConfirmation(isPresented: $confirming, count: toDelete.count, wholeGroups: wholeGroups) {
            Task { await model.deleteSuggested(kind: .similar) }
        }
    }
}

/// One group: its photos side by side, left to right.
struct SimilarRow: View {
    @Environment(AppModel.self) private var model
    let group: SimilarGroup
    let number: Int
    let total: Int
    @Binding var hovered: String?
    let open: (String) -> Void

    private let cardHeight: CGFloat = 240

    /// Each card takes its photo's shape, so a landscape shot isn't lost in a narrow frame
    /// (and a tall one doesn't float in a wide one). Unknown shape (a folder file): 4:3.
    private func cardWidth(_ photo: PhotoItem) -> CGFloat {
        let ratio = photo.aspectRatio ?? 4.0 / 3.0
        return min(max(cardHeight * ratio, 140), 430)
    }

    var body: some View {
        let kept = group.ids.filter { model.isKept($0) }.count
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text("Group \(number) of \(total)")
                    .font(.headline)
                if let date = group.date {
                    Text(date.formatted(date: .abbreviated, time: .shortened))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if kept == 0 {
                    Label("This whole group will be deleted", systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                } else {
                    Text("Keep \(kept) · Delete \(group.ids.count - kept)")
                        .foregroundStyle(.secondary)
                }
            }
            ScrollView(.horizontal) {
                LazyHStack(spacing: 12) {
                    ForEach(group.ids, id: \.self) { id in
                        if let photo = model.photo(id) {
                            SuggestedCell(photo: photo, kept: model.isKept(id),
                                          pickOf: id == group.pick ? group.ids.count : nil,
                                          reason: "", width: cardWidth(photo), height: cardHeight,
                                          toggle: { model.toggleKeep(id) },
                                          open: { open(id) },
                                          hover: { if $0 { hovered = id } else if hovered == id { hovered = nil } })
                        }
                    }
                }
                .padding(.bottom, 6)
            }
            .scrollIndicators(.automatic)
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 14).fill(Color.secondary.opacity(0.07)))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(kept == 0 ? Color.orange : .clear, lineWidth: 2))
    }
}

/// Every group at once, small, to check what will happen and jump to one.
struct SimilarOverview: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let groups: [SimilarGroup]
    /// The group you were looking at: highlighted, and the overview opens there.
    let current: String?
    let jump: (String) -> Void

    private let columns = [GridItem(.adaptive(minimum: 300), spacing: 12)]

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("All Groups").font(.title2.bold())
                Spacer()
                Button("Reset") {
                    // Back to Hesti's picks in every group.
                    let ids = Set(groups.flatMap(\.ids))
                    model.spared.subtract(ids)
                    model.dropped.subtract(ids)
                }
                .help("Go back to Hesti's picks in every group")
                Button("Done") { dismiss() }
                    .keyboardShortcut(.defaultAction)
            }
            .padding(16)
            Divider()
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVGrid(columns: columns, spacing: 12) {
                        ForEach(Array(groups.enumerated()), id: \.element.id) { index, group in
                            Button { jump(group.id) } label: { tile(group, number: index + 1) }
                                .buttonStyle(.plain)
                                .id(group.id)
                        }
                    }
                    .padding(16)
                }
                // Open where you are, not at group 1.
                .onAppear {
                    if let current { proxy.scrollTo(current, anchor: .center) }
                }
            }
            Text("Click a group to go to it.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .padding(10)
        }
        .frame(minWidth: 680, minHeight: 520)
    }

    private func tile(_ group: SimilarGroup, number: Int) -> some View {
        let kept = group.ids.filter { model.isKept($0) }.count
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Group \(number)").font(.headline)
                if let date = group.date {
                    Text(date.formatted(date: .abbreviated, time: .omitted)).foregroundStyle(.secondary)
                }
                Spacer()
                if kept == 0 {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                }
                Text("Keep \(kept) · Delete \(group.ids.count - kept)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            HStack(spacing: 4) {
                ForEach(group.ids.prefix(5), id: \.self) { id in
                    if let photo = model.photo(id) {
                        let isKept = model.isKept(id)
                        PhotoImage(photo: photo, side: PreviewSize.tile, fill: true)
                            .accessibilityHidden(true)
                            .frame(width: 52, height: 52)
                            .clipShape(RoundedRectangle(cornerRadius: 6))
                            .overlay(RoundedRectangle(cornerRadius: 6)
                                .stroke(isKept ? Color.green : Color.red.opacity(0.6), lineWidth: 2))
                            .opacity(isKept ? 1 : 0.55)
                    }
                }
                if group.ids.count > 5 {
                    Text(verbatim: "+\(group.ids.count - 5)")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 10)
            .fill(group.id == current ? Color.accentColor.opacity(0.14) : Color.secondary.opacity(0.08)))
        .overlay(RoundedRectangle(cornerRadius: 10)
            .stroke(group.id == current ? Color.accentColor : .clear, lineWidth: 2))
        .contentShape(Rectangle())
        // Read as one: "Group 3, 12 May, Keep 1 · Delete 3".
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Other kinds

/// Screenshots, blurry or dark, and learned suggestions: a grid, everything selected.
struct SuggestionGridView: View {
    @Environment(AppModel.self) private var model
    let kind: SuggestionKind
    @State private var viewer: ViewerContext?
    @State private var hovered: String?
    @State private var confirming = false

    private let columns = [GridItem(.adaptive(minimum: 160, maximum: 230), spacing: 10)]

    private var kindExplanation: Text {
        switch kind {
        case .screenshot: return Text("Order numbers, codes, parcels and payment screens.")
        case .poor: return Text("Blurry, very dark or accidental shots.")
        case .learned: return Text("These look like photos you deleted before.")
        case .similar: return Text(verbatim: "")
        }
    }

    var body: some View {
        let items = model.sure.filter { $0.kind == kind }
        let toDelete = model.toDelete(in: kind)
        VStack(spacing: 0) {
            SuggestionHeader(
                title: Text(kind.title),
                subtitle: kindExplanation + Text(verbatim: " ")
                    + Text("Everything here will be deleted. Click the photos you want to keep. Press Space to see the one under the pointer larger."),
                warning: nil,
                count: toDelete.count,
                confirming: $confirming
            ) { EmptyView() }

            Divider()

            if items.isEmpty {
                AllDoneView()
            } else {
                ScrollView {
                    LazyVGrid(columns: columns, spacing: 10) {
                        ForEach(items) { item in
                            SuggestedCell(photo: item.photo, kept: model.isKept(item.id),
                                          reason: Reason.localized(item.reasons.first ?? ""),
                                          toggle: { model.toggleSpared(item.id) },
                                          open: { viewer = ViewerContext(ids: items.map(\.id), start: item.id) },
                                          hover: { if $0 { hovered = item.id } else if hovered == item.id { hovered = nil } })
                        }
                    }
                    .padding(20)
                }
            }
        }
        .spaceToView(enabled: viewer == nil && !items.isEmpty) {
            let ids = items.map(\.id)
            viewer = ViewerContext(ids: ids, start: hovered.flatMap { ids.contains($0) ? $0 : nil } ?? ids[0])
        }
        .photoViewer($viewer)
        .deleteConfirmation(isPresented: $confirming, count: toDelete.count, wholeGroups: 0) {
            Task { await model.deleteSuggested(kind: kind) }
        }
    }
}

// MARK: - Shared pieces

/// Title, explanation, and the delete button for one page.
struct SuggestionHeader<Accessory: View>: View {
    @Environment(AppModel.self) private var model
    let title: Text
    let subtitle: Text
    let warning: Text?
    let count: Int
    @Binding var confirming: Bool
    @ViewBuilder let accessory: () -> Accessory

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                title.font(.title2.bold())
                subtitle.foregroundStyle(.secondary)
                if let warning {
                    Label { warning } icon: { Image(systemName: "exclamationmark.triangle.fill") }
                        .foregroundStyle(.orange)
                }
            }
            Spacer()
            accessory()
                .controlSize(.large)
            Button("Delete \(count) Photos…", role: .destructive) {
                confirming = true
            }
            .buttonStyle(.borderedProminent)
            .tint(.red)
            .controlSize(.large)
            .disabled(count == 0 || model.busy)
        }
        .padding(20)
    }
}

struct AllDoneView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        ContentUnavailableView {
            Label("All done here", systemImage: "checkmark.circle")
        } description: {
            Text(model.remaining > 0
                 ? LocalizedStringKey("Have a look at “Not Sure” for the rest.")
                 : LocalizedStringKey("Nothing left to clear in this category."))
        }
    }
}

extension View {
    func deleteConfirmation(isPresented: Binding<Bool>, count: Int, wholeGroups: Int,
                            action: @escaping () -> Void) -> some View {
        modifier(DeleteConfirmation(isPresented: isPresented, count: count, wholeGroups: wholeGroups, action: action))
    }
}

struct DeleteConfirmation: ViewModifier {
    @Environment(AppModel.self) private var model
    @Binding var isPresented: Bool
    let count: Int
    let wholeGroups: Int
    let action: () -> Void

    func body(content: Content) -> some View {
        content.confirmationDialog(
            model.isFolder ? Text("Move \(count) photos to the Trash?") : Text("Move \(count) photos to Recently Deleted?"),
            isPresented: $isPresented
        ) {
            Button("Delete \(count) Photos", role: .destructive, action: action)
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

/// A suggested photo: green outline when it's kept, red trash badge when it'll be deleted.
/// Click to switch. Hover shows a button to see it larger (or press Space).
struct SuggestedCell: View {
    let photo: PhotoItem
    let kept: Bool
    /// For Hesti's pick of a group of similar shots: how many photos it was chosen from.
    var pickOf: Int? = nil
    let reason: String
    var width: CGFloat? = nil
    var height: CGFloat = 150
    let toggle: () -> Void
    let open: () -> Void
    var hover: (Bool) -> Void = { _ in }
    @State private var hovering = false

    private var pick: Bool { pickOf != nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            PhotoImage(photo: photo, side: height > 200 ? PreviewSize.card : PreviewSize.tile)
                .frame(width: width, height: height)
                .frame(maxWidth: width == nil ? .infinity : nil)
                .background(.quaternary)
                .saturation(kept ? 1 : 0.6)
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8)
                    .stroke(kept ? Color.green : Color.red.opacity(0.7), lineWidth: kept ? 4 : 2))
                .overlay(alignment: .topTrailing) {
                    Image(systemName: kept ? "checkmark.circle.fill" : "trash.circle.fill")
                        .font(.title2)
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(.white, kept ? Color.green : Color.red)
                        .contentTransition(.symbolEffect(.replace))
                        .padding(6)
                }
                .overlay(alignment: .topLeading) {
                    if let pickOf {
                        // "Best of 8" says Hesti compared them, not just kept the first one.
                        Label("Best of \(pickOf)", systemImage: "star.fill")
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(.ultraThinMaterial, in: Capsule())
                            .padding(6)
                    }
                }
                .overlay(alignment: .bottomTrailing) {
                    if hovering {
                        Button(action: open) {
                            Image(systemName: "arrow.up.left.and.arrow.down.right")
                                .font(.callout.weight(.semibold))
                                .frame(width: 28, height: 28)
                                .background(.ultraThinMaterial, in: Circle())
                        }
                        .buttonStyle(.plain)
                        .help("View larger (Space)")
                        .padding(6)
                        .transition(.opacity)
                    }
                }
                .contentShape(Rectangle())
                .onTapGesture(perform: toggle)

            Group {
                if kept {
                    Text("Keeping").foregroundStyle(.green)
                } else if pick {
                    Text("Deleting instead").foregroundStyle(.red)
                } else if !reason.isEmpty {
                    Text(verbatim: reason).foregroundStyle(.secondary)
                } else {
                    Text("Deleting").foregroundStyle(.secondary)
                }
            }
            .font(.callout)
            .lineLimit(1)
        }
        .frame(width: width)
        .animation(.snappy(duration: 0.18), value: kept)
        .onHover { inside in
            withAnimation(.easeOut(duration: 0.12)) { hovering = inside }
            hover(inside)
        }
        .help(kept ? LocalizedStringKey("Click to delete this one after all") : LocalizedStringKey("Click to keep this one"))
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel(kept ? Text("Keeping") : Text("Will be deleted"))
        .accessibilityAction(named: Text("View Larger"), open)
    }
}
