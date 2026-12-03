import Photos
import SwiftUI

/// One kind of sure suggestion (screenshots, blurry, …) as a grid. Everything starts selected;
/// tap the ones to keep, then delete the rest of this kind in one go.
struct SuggestionGridView: View {
    @Environment(AppModel.self) private var model
    let kind: SuggestionKind
    @State private var size: Int64?

    private let columns = [GridItem(.adaptive(minimum: 104), spacing: 6)]

    private var items: [Candidate] { model.sure.filter { $0.kind == kind } }
    private var toDelete: [String] { model.toDelete(in: kind) }

    var body: some View {
        Group {
            if items.isEmpty {
                ContentUnavailableView {
                    Label("All done here", systemImage: "checkmark.circle")
                } description: {
                    Text("Nothing left to clear in this category.")
                }
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        Text(explanation)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 4)
                        LazyVGrid(columns: columns, spacing: 6) {
                            ForEach(items) { item in
                                GridTile(photo: item.photo, kept: model.spared.contains(item.id)) {
                                    model.toggleSpared(item.id)
                                }
                            }
                        }
                    }
                    .padding(12)
                }
                .safeAreaInset(edge: .bottom) { deleteBar }
            }
        }
        .navigationTitle(Text(kind.shortTitle))
        .navigationBarTitleDisplayMode(.large)
        .task(id: toDelete.count) { await measure() }
    }

    private var explanation: LocalizedStringKey {
        switch kind {
        case .screenshot: return "Screenshots older than 3 weeks: order numbers, codes, parcels. All selected — tap the ones you want to keep."
        case .poor: return "Blurry, very dark or accidental shots. All selected — tap the ones you want to keep."
        case .learned: return "These look like photos you deleted before. All selected — tap the ones you want to keep."
        case .similar: return "All selected — tap the ones you want to keep."
        }
    }

    private var deleteBar: some View {
        VStack(spacing: 6) {
            Button(role: .destructive) {
                Task { await model.deleteSuggested(kind: kind) }
            } label: {
                Group {
                    if let size {
                        Text("Delete \(toDelete.count) Photos · \(ByteCountFormatter.string(fromByteCount: size, countStyle: .file))")
                    } else {
                        Text("Delete \(toDelete.count) Photos")
                    }
                }
                .font(.headline)
                .frame(maxWidth: .infinity, minHeight: 50)
            }
            .buttonStyle(.borderedProminent)
            .tint(.red)
            .disabled(toDelete.isEmpty || model.busy)
            // Photos asks for confirmation itself, so there's no second dialog here.
            Text("They go to Recently Deleted first, and can be restored there for 30 days.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .padding(.horizontal, 16)
        .padding(.top, 10)
        .padding(.bottom, 4)
        .background(.bar)
    }

    private func measure() async {
        let photos = toDelete.compactMap { model.photo($0) }
        size = nil
        let total = await Task.detached(priority: .utility) {
            photos.reduce(Int64(0)) { $0 + $1.fileSize }
        }.value
        size = total
    }
}

/// A square thumbnail: a red trash badge while it's going to be deleted, green when kept.
struct GridTile: View {
    let photo: PhotoItem
    let kept: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Thumbnail(photo: photo, side: 300)
                .aspectRatio(1, contentMode: .fill)
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(kept ? Color.green : .clear, lineWidth: 3))
                .overlay(alignment: .topTrailing) {
                    Image(systemName: kept ? "checkmark.circle.fill" : "trash.circle.fill")
                        .font(.title3)
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(.white, kept ? Color.green : Color.red)
                        .padding(5)
                }
                .opacity(kept ? 1 : 0.88)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(kept ? Text("Keeping") : Text("Will be deleted"))
        .accessibilityHint(Text("Double-tap to change"))
    }
}

/// Loads a small preview (never the full-size original) and fills its square.
struct Thumbnail: View {
    let photo: PhotoItem
    var side: CGFloat = 300
    @State private var image: UIImage?

    var body: some View {
        Color(.secondarySystemFill)
            .overlay {
                if let image {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                }
            }
            .clipped()
            .task(id: photo.id) {
                image = await photo.image(side: side)
            }
    }
}
