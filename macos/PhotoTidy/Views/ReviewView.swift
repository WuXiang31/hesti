import AppKit
import Photos
import SwiftUI

/// One photo at a time (← keep, → delete), or a whole group of similar shots at once.
struct ReviewView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if let candidate = model.current {
            if let group = candidate.group, group.count > 1 {
                GroupPickerView(candidate: candidate, ids: group)
                    .id(candidate.id)
            } else {
                SinglePhotoView(candidate: candidate)
            }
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
}

// MARK: - Single photo

struct SinglePhotoView: View {
    @Environment(AppModel.self) private var model
    let candidate: Candidate

    var body: some View {
        VStack(spacing: 16) {
            AssetImage(asset: candidate.asset, side: 1600)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .id(candidate.id)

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
                Button { model.decide(.keep) } label: {
                    Label("Keep", systemImage: "arrow.left").font(.title3).frame(minWidth: 130)
                }
                .keyboardShortcut(.leftArrow, modifiers: [])
                .controlSize(.extraLarge)

                ProgressText()

                Button(role: .destructive) { model.decide(.delete) } label: {
                    Label("Delete", systemImage: "arrow.right").font(.title3).frame(minWidth: 130)
                }
                .keyboardShortcut(.rightArrow, modifiers: [])
                .controlSize(.extraLarge)
                .buttonStyle(.borderedProminent)
                .tint(.red)
            }

            HintBar(items: [(key: "←", label: "keep"), (key: "→", label: "delete"), (key: "⌘Z", label: "undo")])
        }
        .padding(24)
    }
}

// MARK: - Group of similar shots

/// Shows a burst / near-duplicate group side by side. Click (or press 1–9) to choose the ones
/// to keep; Return keeps those and marks the rest for deletion.
struct GroupPickerView: View {
    @Environment(AppModel.self) private var model
    let candidate: Candidate
    let ids: [String]
    @State private var keep: Set<String> = []

    var body: some View {
        let members = ids.filter { model.asset($0) != nil }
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
                        if let asset = model.asset(id) {
                            GroupTile(asset: asset, number: index + 1, kept: keep.contains(id)) {
                                toggle(id)
                            }
                        }
                    }
                }
                .padding(.horizontal, 4)
                .padding(.vertical, 8)
            }
            .frame(maxHeight: .infinity)

            HStack(spacing: 20) {
                Button("Keep All") { model.decideGroup(members, keep: Set(members)) }
                    .controlSize(.extraLarge)
                ProgressText()
                Button {
                    model.decideGroup(members, keep: keep)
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
    let asset: PHAsset
    let number: Int
    let kept: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            AssetImage(asset: asset, side: 800)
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

/// Loads a downscaled preview from Photos (never the full-size original).
struct AssetImage: View {
    let asset: PHAsset
    var side: CGFloat = 400
    @State private var image: NSImage?

    var body: some View {
        Group {
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .scaledToFit()
            } else {
                ProgressView()
            }
        }
        .task(id: asset.localIdentifier) {
            image = await PhotoLibrary.image(for: asset, side: side)
        }
    }
}
