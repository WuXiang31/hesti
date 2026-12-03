import Photos
import SwiftUI

/// Suggestions Photo Tidy isn't sure about, one card at a time: swipe left (or tap ✓) to keep,
/// right (or tap the bin) to mark for deletion. Marked photos are deleted together at the end.
struct NotSureView: View {
    @Environment(AppModel.self) private var model
    @State private var offset: CGSize = .zero

    /// How far to drag before letting go counts as a decision.
    private let threshold: CGFloat = 110

    var body: some View {
        Group {
            if let candidate = model.current {
                VStack(spacing: 16) {
                    Text("Swipe left to keep, right to delete")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    card(candidate)
                        .id(candidate.id)
                    buttons
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 8)
            } else {
                ContentUnavailableView {
                    Label("All done here", systemImage: "checkmark.circle")
                } description: {
                    Text("Nothing left to clear in this category.")
                }
            }
        }
        .navigationTitle(Text("Not Sure"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Text("\(model.remaining) left")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
        .safeAreaInset(edge: .bottom) { MarkedBar() }
    }

    private func card(_ candidate: Candidate) -> some View {
        ZStack(alignment: .bottomLeading) {
            Thumbnail(photo: candidate.photo, side: 1400)
            VStack(alignment: .leading, spacing: 6) {
                ForEach(candidate.reasons, id: \.self) { reason in
                    Text(verbatim: Reason.localized(reason))
                        .font(.footnote.weight(.semibold))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(.ultraThinMaterial, in: Capsule())
                }
                if let date = candidate.date {
                    Text(date.formatted(date: .abbreviated, time: .shortened))
                        .font(.footnote)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(.ultraThinMaterial, in: Capsule())
                }
            }
            .padding(12)
        }
        .overlay(alignment: .topLeading) { stamp("Keep", color: .green, visible: offset.width < -30) }
        .overlay(alignment: .topTrailing) { stamp("Delete", color: .red, visible: offset.width > 30) }
        .clipShape(RoundedRectangle(cornerRadius: 20))
        .shadow(color: .black.opacity(0.12), radius: 12, y: 6)
        .offset(x: offset.width, y: offset.height * 0.2)
        .rotationEffect(.degrees(Double(offset.width / 20)))
        .gesture(
            DragGesture()
                .onChanged { offset = $0.translation }
                .onEnded { value in
                    if value.translation.width < -threshold {
                        decide(.keep)
                    } else if value.translation.width > threshold {
                        decide(.delete)
                    } else {
                        withAnimation(.spring) { offset = .zero }
                    }
                }
        )
        .accessibilityElement(children: .combine)
        .accessibilityAction(named: Text("Keep")) { decide(.keep) }
        .accessibilityAction(named: Text("Delete")) { decide(.delete) }
    }

    private func stamp(_ title: LocalizedStringKey, color: Color, visible: Bool) -> some View {
        Text(title)
            .font(.title2.bold())
            .foregroundStyle(color)
            .padding(.horizontal, 14)
            .padding(.vertical, 6)
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(color, lineWidth: 3))
            .background(.white.opacity(0.85), in: RoundedRectangle(cornerRadius: 8))
            .rotationEffect(.degrees(color == .green ? -12 : 12))
            .padding(18)
            .opacity(visible ? 1 : 0)
    }

    private var buttons: some View {
        HStack(spacing: 28) {
            roundButton("checkmark", color: .green, size: 64, label: "Keep") { decide(.keep) }
            roundButton("arrow.uturn.backward", color: .secondary, size: 48, label: "Undo") {
                withAnimation { model.undo() }
            }
            .disabled(!model.canUndo)
            roundButton("trash", color: .red, size: 64, label: "Delete") { decide(.delete) }
        }
    }

    private func roundButton(_ symbol: String, color: Color, size: CGFloat, label: LocalizedStringKey,
                             action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: size * 0.38, weight: .semibold))
                .foregroundStyle(color)
                .frame(width: size, height: size)
                .background(Color(.secondarySystemGroupedBackground), in: Circle())
                .shadow(color: .black.opacity(0.1), radius: 6, y: 2)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(label))
    }

    /// Flies the card off to its side, then records the decision.
    private func decide(_ decision: Decision) {
        withAnimation(.easeIn(duration: 0.2)) {
            offset = CGSize(width: decision == .keep ? -600 : 600, height: 0)
        } completion: {
            model.decide(decision)
            offset = .zero
        }
    }
}
