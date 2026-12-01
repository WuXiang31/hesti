import AppKit
import Photos
import SwiftUI

/// One photo at a time: ← keep, → delete, ⌘Z undo.
struct ReviewView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if let candidate = model.current {
            VStack(spacing: 14) {
                AssetImage(asset: candidate.asset, side: 1600)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .id(candidate.id)

                VStack(spacing: 4) {
                    Text(candidate.reasons.joined(separator: " · "))
                        .font(.headline)
                    if let date = candidate.date {
                        Text(date.formatted(date: .long, time: .shortened))
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                }

                HStack(spacing: 24) {
                    Button { model.decide(.keep) } label: {
                        Label("Keep", systemImage: "arrow.left")
                            .frame(minWidth: 110)
                    }
                    .keyboardShortcut(.leftArrow, modifiers: [])
                    .controlSize(.large)

                    Text("\(model.position + 1) of \(model.candidates.count)")
                        .monospacedDigit()
                        .foregroundStyle(.secondary)

                    Button(role: .destructive) { model.decide(.delete) } label: {
                        Label("Delete", systemImage: "arrow.right")
                            .frame(minWidth: 110)
                    }
                    .keyboardShortcut(.rightArrow, modifiers: [])
                    .controlSize(.large)
                    .buttonStyle(.borderedProminent)
                    .tint(.red)
                }

                Text("← keep · → delete · ⌘Z undo. Nothing is deleted until you confirm under “Marked to Delete”.")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }
            .padding(20)
        } else {
            ContentUnavailableView {
                Label("All caught up", systemImage: "checkmark.circle")
            } description: {
                Text(model.markedIDs.isEmpty
                     ? "No photos need a look right now. New photos are checked when you scan again (⌘R)."
                     : "Go to “Marked to Delete” to free up the space.")
            }
        }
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
