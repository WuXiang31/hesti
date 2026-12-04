import Photos
import SwiftUI

/// One kind of sure suggestion (screenshots, blurry, …) as a grid. Everything starts selected;
/// tap the ones to keep (press and hold for a large preview), then delete the rest of this kind
/// in one go.
struct SuggestionGridView: View {
    @Environment(AppModel.self) private var model
    let kind: SuggestionKind
    @State private var size: Int64?
    @State private var viewer: ViewerContext?

    private let columns = [GridItem(.adaptive(minimum: 104), spacing: 6)]

    private var items: [Candidate] {
        model.sure.filter { $0.kind == kind && model.decisions[$0.id] == nil }
    }

    private var toDelete: [String] { model.toDelete(in: kind) }

    var body: some View {
        let items = self.items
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
                                GridTile(photo: item.photo) {
                                    viewer = ViewerContext(ids: items.map(\.id), start: item.id)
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
        .task(id: toDelete) {
            size = nil
            size = await totalSize(of: toDelete.compactMap { model.photo($0) })
        }
        .fullScreenCover(item: $viewer) { PhotoViewer(context: $0) }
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
            // Photos asks for confirmation itself, so there's no second dialog here.
            DeleteButton(count: toDelete.count, bytes: size) {
                Task { await model.deleteSuggested(kind: kind) }
            }
            Text("They go to Recently Deleted first, and can be restored there for 30 days. Press and hold a photo to see it larger.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .padding(.horizontal, 16)
        .padding(.top, 10)
        .padding(.bottom, 4)
        .background(.bar)
    }
}
