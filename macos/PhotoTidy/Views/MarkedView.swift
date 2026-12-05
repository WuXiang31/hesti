import SwiftUI

/// Everything you marked, with the space it frees and the two ways to finish.
struct MarkedView: View {
    @Environment(AppModel.self) private var model
    @State private var confirming = false

    private let columns = [GridItem(.adaptive(minimum: 150, maximum: 220), spacing: 10)]

    var body: some View {
        let ids = model.markedIDs
        VStack(spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(ids.count) photos marked")
                        .font(.title2.bold())
                    Text(spaceText)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if !model.isFolder {
                    Button("Add to “\(model.deleteAlbum)” Album") {
                        Task { await model.addMarkedToAlbum() }
                    }
                    .disabled(ids.isEmpty || model.busy)
                }
                Button("Delete \(ids.count) Photos…", role: .destructive) {
                    confirming = true
                }
                .buttonStyle(.borderedProminent)
                .tint(.red)
                .disabled(ids.isEmpty || model.busy)
            }
            .padding(20)

            Divider()

            if ids.isEmpty {
                ContentUnavailableView("Nothing marked yet", systemImage: "trash.slash",
                                       description: Text("Press → on a photo in “Not Sure”, or open “Suggested to Delete”."))
            } else {
                ScrollView {
                    LazyVGrid(columns: columns, spacing: 10) {
                        ForEach(ids, id: \.self) { id in
                            if let photo = model.photo(id) {
                                PhotoImage(photo: photo, side: PreviewSize.tile)
                                    .frame(height: 150)
                                    .frame(maxWidth: .infinity)
                                    .background(.quaternary)
                                    .clipShape(RoundedRectangle(cornerRadius: 6))
                                    .overlay(alignment: .topTrailing) {
                                        Button { model.unmark(id) } label: {
                                            Image(systemName: "arrow.uturn.backward.circle.fill")
                                                .font(.title2)
                                                .symbolRenderingMode(.palette)
                                                .foregroundStyle(.white, .black.opacity(0.55))
                                        }
                                        .buttonStyle(.plain)
                                        .help("Keep this one")
                                        .padding(6)
                                    }
                            }
                        }
                    }
                    .padding(20)
                }
            }
        }
        .confirmationDialog(model.isFolder ? Text("Move \(ids.count) photos to the Trash?") : Text("Move \(ids.count) photos to Recently Deleted?"),
                            isPresented: $confirming) {
            Button("Delete \(ids.count) Photos", role: .destructive) {
                Task { await model.deleteMarked() }
            }
        } message: {
            if model.isFolder {
                Text("You can restore them from the Trash until you empty it.")
            } else {
                Text("You can still restore them from Recently Deleted in Photos for 30 days.")
            }
        }
    }

    private var spaceText: String {
        guard let bytes = model.markedBytes else { return String(localized: "Working out how much space this frees…") }
        return String(localized: "Frees about \(ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file))")
    }
}
