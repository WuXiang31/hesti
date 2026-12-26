import AppKit
import Photos
import SwiftUI

/// One photo at a time (← keep, → delete), or a whole group of similar shots at once.
struct ReviewView: View {
    @Environment(AppModel.self) private var model
    @State private var viewer: ViewerContext?

    var body: some View {
        content
            .photoViewer($viewer)
            .onChange(of: model.position) { prefetch() }
            .onAppear { prefetch() }
    }

    @ViewBuilder private var content: some View {
        if let candidate = model.current {
            Group {
                if let group = candidate.group, group.count > 1 {
                    GroupPickerView(candidate: candidate, ids: group) { id in
                        viewer = ViewerContext(ids: group.filter { model.photo($0) != nil }, start: id, canToggle: false)
                    }
                    .id(candidate.id)
                    .transition(.opacity)
                } else {
                    SinglePhotoView(candidate: candidate) {
                        viewer = ViewerContext(ids: [candidate.id], start: candidate.id, canToggle: false)
                    }
                    .transition(.opacity)
                }
            }
            // While the viewer is open, ← → belong to it.
            .disabled(viewer != nil)
        } else {
            ContentUnavailableView {
                Label("All caught up", systemImage: "checkmark.circle")
            } description: {
                Text(model.markedIDs.isEmpty
                     ? LocalizedStringKey("No photos need a look right now.")
                     : LocalizedStringKey("Open “Marked to Delete” to free up the space."))
                    .font(.title3)
            }
        }
    }

    /// The next photos load while you look at this one, so ← and → never wait.
    private func prefetch() {
        let next = model.upcoming(3).dropFirst().map(\.photo)
        ImageLoader.shared.prefetch(Array(next), side: PreviewSize.card)
    }
}

// MARK: - Single photo

struct SinglePhotoView: View {
    @Environment(AppModel.self) private var model
    let candidate: Candidate
    let open: () -> Void
    /// Which way the last photo went (-1 keep / left, 1 delete / right), for its exit.
    @State private var side: CGFloat = 0
    /// With Reduce Motion on, photos fade instead of sliding away.
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 16) {
            ZStack {
                PhotoImage(photo: candidate.photo, side: PreviewSize.card)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .contentShape(Rectangle())
                    .onTapGesture(perform: open)
                    .help("Click or press Space to see it larger")
                    .id(candidate.id)
                    .transition(reduceMotion ? .opacity : .asymmetric(
                        insertion: .scale(scale: 0.94).combined(with: .opacity),
                        removal: .offset(x: side * 500).combined(with: .opacity)))
            }
            .spaceToView(enabled: true, open: open)

            HStack(spacing: 8) {
                ForEach(candidate.reasons, id: \.self) { ReasonChip(text: $0) }
                if let date = candidate.date {
                    Text(date.formatted(date: .abbreviated, time: .shortened))
                        .font(.body)
                        .foregroundStyle(.secondary)
                        .padding(.leading, 6)
                }
            }

            HStack(spacing: 28) {
                Button { decide(.keep) } label: {
                    Label("Keep", systemImage: "arrow.left").font(.title3).frame(minWidth: 130)
                }
                .keyboardShortcut(.leftArrow, modifiers: [])
                .controlSize(.extraLarge)

                ProgressText()

                Button(role: .destructive) { decide(.delete) } label: {
                    Label("Delete", systemImage: "arrow.right").font(.title3).frame(minWidth: 130)
                }
                .keyboardShortcut(.rightArrow, modifiers: [])
                .controlSize(.extraLarge)
                .buttonStyle(.borderedProminent)
                .tint(.red)
            }

            HintBar(items: [(key: "←", label: "keep"), (key: "→", label: "delete"), (key: "Space", label: "larger"), (key: "⌘Z", label: "undo")])
        }
        .padding(24)
    }

    /// The photo slides out to its side while the next one grows in. The side is set first, so
    /// the leaving photo already knows which way to go when it's removed.
    private func decide(_ decision: Decision) {
        side = decision == .keep ? -1 : 1
        DispatchQueue.main.async {
            withAnimation(reduceMotion ? .easeInOut(duration: 0.2) : .smooth(duration: 0.3)) { model.decide(decision) }
        }
    }
}

// MARK: - Group of similar shots

/// Shows a burst / near-duplicate group side by side. Click (or press 1–9) to choose the ones
/// to keep; Return keeps those and marks the rest for deletion.
struct GroupPickerView: View {
    @Environment(AppModel.self) private var model
    let candidate: Candidate
    let ids: [String]
    let open: (String) -> Void
    @State private var keep: Set<String> = []

    var body: some View {
        let members = ids.filter { model.photo($0) != nil }
        VStack(spacing: 16) {
            VStack(spacing: 4) {
                Text("\(members.count) similar shots")
                    .font(.title2.bold())
                Text("Click the ones you want to keep — the best-looking one is already selected. Unselect all to delete them all.")
                    .font(.title3)
                    .foregroundStyle(.secondary)
            }

            ScrollView(.horizontal) {
                HStack(spacing: 12) {
                    ForEach(Array(members.enumerated()), id: \.element) { index, id in
                        if let photo = model.photo(id) {
                            GroupTile(photo: photo, number: index + 1, kept: keep.contains(id),
                                      action: { toggle(id) }, open: { open(id) })
                        }
                    }
                }
                .padding(.horizontal, 4)
                .padding(.vertical, 8)
            }
            .frame(maxHeight: .infinity)

            HStack(spacing: 20) {
                Button("Keep All") { withAnimation(.smooth(duration: 0.3)) { model.decideGroup(members, keep: Set(members)) } }
                    .controlSize(.extraLarge)
                ProgressText()
                Button {
                    withAnimation(.smooth(duration: 0.3)) { model.decideGroup(members, keep: keep) }
                } label: {
                    Group {
                        if keep.isEmpty {
                            Text("Delete All \(members.count)")
                        } else {
                            Text("Keep \(keep.count), Delete \(members.count - keep.count)")
                        }
                    }
                        .font(.title3)
                        .frame(minWidth: 200)
                }
                .keyboardShortcut(.return, modifiers: [])
                .controlSize(.extraLarge)
                .buttonStyle(.borderedProminent)
                .tint(.red)
            }

            HintBar(items: [(key: "1–9", label: "select"), (key: "Return", label: "confirm"), (key: "⌘Z", label: "undo")])
        }
        .padding(24)
        .task(id: candidate.id) {
            keep = Set(ids.prefix(1))   // best shot first
        }
    }

    private func toggle(_ id: String) {
        if keep.contains(id) { keep.remove(id) } else { keep.insert(id) }
    }
}

struct GroupTile: View {
    let photo: PhotoItem
    let number: Int
    let kept: Bool
    let action: () -> Void
    let open: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            PhotoImage(photo: photo, side: PreviewSize.card)
                .frame(width: 300, height: 340)
                .background(.quaternary)
                .clipShape(RoundedRectangle(cornerRadius: 10))
                .overlay(
                    RoundedRectangle(cornerRadius: 10)
                        .stroke(kept ? Color.green : Color.red.opacity(0.6), lineWidth: kept ? 4 : 2)
                )
                .overlay(alignment: .topLeading) {
                    Text(kept ? LocalizedStringKey("KEEP") : LocalizedStringKey("DELETE"))
                        .font(.callout.bold())
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(kept ? Color.green : Color.red))
                        .foregroundStyle(.white)
                        .padding(8)
                }
                .overlay(alignment: .topTrailing) {
                    Text("\(number)")
                        .font(.headline.monospacedDigit())
                        .padding(6)
                        .background(Circle().fill(.black.opacity(0.55)))
                        .foregroundStyle(.white)
                        .padding(8)
                }
        }
        .buttonStyle(.plain)
        .overlay(alignment: .bottomTrailing) {
            if hovering {
                Button(action: open) {
                    Image(systemName: "arrow.up.left.and.arrow.down.right")
                        .font(.callout.weight(.semibold))
                        .frame(width: 30, height: 30)
                        .background(.ultraThinMaterial, in: Circle())
                }
                .buttonStyle(.plain)
                .help("View larger")
                .padding(10)
            }
        }
        .onHover { hovering = $0 }
        .animation(.snappy(duration: 0.18), value: kept)
        .modifier(NumberShortcut(number: number))
    }
}

/// Keys 1–9 toggle the first nine tiles.
struct NumberShortcut: ViewModifier {
    let number: Int

    @ViewBuilder
    func body(content: Content) -> some View {
        if number <= 9 {
            content.keyboardShortcut(KeyEquivalent(Character("\(number)")), modifiers: [])
        } else {
            content
        }
    }
}

// MARK: - Small pieces

struct ProgressText: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Text("\(model.remaining) left")
            .font(.title3.monospacedDigit())
            .foregroundStyle(.secondary)
            .frame(minWidth: 90)
    }
}

struct ReasonChip: View {
    let text: String

    private var color: Color {
        if text.hasPrefix("Blurry") { return .orange }
        if text.hasPrefix("Nearly black") { return .gray }
        if text.hasPrefix("Similar") { return .blue }
        return .purple
    }

    var body: some View {
        Text(Reason.localized(text))
            .font(.title3.weight(.semibold))
            .padding(.horizontal, 12)
            .padding(.vertical, 5)
            .background(Capsule().fill(color.opacity(0.2)))
            .foregroundStyle(color)
    }
}

struct KeyCap: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.system(.body, design: .rounded).weight(.semibold))
            .padding(.horizontal, 9)
            .padding(.vertical, 3)
            .background(RoundedRectangle(cornerRadius: 6).fill(.quaternary))
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(.secondary.opacity(0.4)))
    }
}

struct HintBar: View {
    let items: [(key: String, label: LocalizedStringKey)]

    var body: some View {
        VStack(spacing: 6) {
            HStack(spacing: 18) {
                ForEach(items.indices, id: \.self) { index in
                    HStack(spacing: 6) {
                        KeyCap(text: items[index].key)
                        Text(items[index].label)
                    }
                }
            }
            .font(.body)
            Text("Nothing is deleted until you confirm under “Marked to Delete”.")
                .font(.callout)
        }
        .foregroundStyle(.secondary)
    }
}

/// A downscaled preview (from Photos: never the full-size original), through the shared cache
/// so moving between screens and photos doesn't reload it. `fallbackSide`: a smaller size to
/// show while this one loads. `fill` crops to fill the frame (for small thumbnails).
struct PhotoImage: View {
    let photo: PhotoItem
    var side: CGFloat = PreviewSize.tile
    var fallbackSide: CGFloat? = nil
    var fill = false
    @State private var image: NSImage?
    @State private var failed = false

    var body: some View {
        let loader = ImageLoader.shared
        Group {
            if let image = image ?? loader.cached(photo, side: side)
                ?? fallbackSide.flatMap({ loader.cached(photo, side: $0) }) {
                Image(nsImage: image)
                    .resizable()
                    .aspectRatio(contentMode: fill ? .fill : .fit)
            } else if failed {
                // Usually a photo kept only in iCloud, with no connection right now.
                Image(systemName: "icloud.slash")
                    .font(.title2)
                    .foregroundStyle(.secondary)
                    .help("Couldn't load this photo from iCloud")
            } else {
                ProgressView().controlSize(.small)
            }
        }
        .task(id: photo.id) {
            failed = false
            let loaded = await loader.image(photo, side: side)
            guard !Task.isCancelled else { return }
            image = loaded
            failed = loaded == nil
        }
    }
}
