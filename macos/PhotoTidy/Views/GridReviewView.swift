import SwiftUI

/// All remaining suggestions at once. Click a photo to cycle: undecided → delete → keep.
struct GridReviewView: View {
    @Environment(AppModel.self) private var model

    private let columns = [GridItem(.adaptive(minimum: 170, maximum: 240), spacing: 12)]

    var body: some View {
        let items = Array(model.candidates.dropFirst(model.position))
        VStack(spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("\(items.count) suggestions")
                        .font(.title2.bold())
                    Text("Click a photo to mark it for deletion; click again to keep it.")
                        .font(.body)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("Keep All Unmarked") {
                    for item in items where model.decisions[item.id] == nil {
                        model.setDecision(item.id, .keep)
                    }
                }
                .controlSize(.large)
                .disabled(items.isEmpty)
            }
            .padding(20)

            Divider()

            if items.isEmpty {
                ContentUnavailableView("Nothing to review", systemImage: "checkmark.circle")
            } else {
                ScrollView {
                    LazyVGrid(columns: columns, spacing: 12) {
                        ForEach(items) { item in
                            GridCell(candidate: item, decision: model.decisions[item.id]) {
                                cycle(item.id)
                            }
                        }
                    }
                    .padding(20)
                }
            }
        }
    }

    private func cycle(_ id: String) {
        switch model.decisions[id] {
        case nil: model.setDecision(id, .delete)
        case .delete?: model.setDecision(id, .keep)
        case .keep?: model.setDecision(id, nil)
        }
    }
}

struct GridCell: View {
    let candidate: Candidate
    let decision: Decision?
    let action: () -> Void

    private var borderColor: Color {
        switch decision {
        case .delete?: return .red
        case .keep?: return .green
        case nil: return .clear
        }
    }

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 6) {
                AssetImage(asset: candidate.asset, side: 400)
                    .frame(height: 160)
                    .frame(maxWidth: .infinity)
                    .background(.quaternary)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(borderColor, lineWidth: 4))
                    .overlay(alignment: .topLeading) {
                        if let decision {
                            Text(decision == .delete ? LocalizedStringKey("DELETE") : LocalizedStringKey("KEEP"))
                                .font(.caption.bold())
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .background(Capsule().fill(decision == .delete ? Color.red : Color.green))
                                .foregroundStyle(.white)
                                .padding(6)
                        }
                    }
                Text(Reason.localized(candidate.reasons.first ?? ""))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .buttonStyle(.plain)
    }
}
