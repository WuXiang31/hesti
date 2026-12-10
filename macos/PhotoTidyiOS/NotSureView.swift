import Photos
import SwiftUI

/// Suggestions Hesti isn't sure about, as a stack of cards: swipe left (or tap ✓) to keep,
/// right (or tap the bin) to mark for deletion. A short flick is enough. Tap the photo to see it
/// full screen. Marked photos are deleted together at the end.
///
/// How it stays smooth:
/// - The top three cards are one `ForEach` keyed by photo ID, so a card keeps its identity (and its
///   loaded image) as it moves from the back of the stack to the front — nothing reloads or pops.
/// - The cards behind grow toward the front as you drag, so by the time you let go the next card
///   is already in place.
/// - A decided card is handed to a separate "flying" layer that finishes the throw at the speed of
///   your finger, while the decision is recorded immediately. You can swipe the next card at once.
/// - Undo brings the card back in from the side it left.
struct NotSureView: View {
    @Environment(AppModel.self) private var model
    /// With Reduce Motion on, cards fade instead of flying off the screen.
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var offset: CGSize = .zero
    @State private var flying: [FlyingCard.Throw] = []
    /// Which side cards left from, newest last — so undo can bring them back the same way.
    @State private var thrownSides: [CGFloat] = []
    /// Side an undone card comes back from (-1 left, 1 right).
    @State private var returnSide: CGFloat = -1
    @State private var thrownCount = 0
    @State private var viewer: ViewerContext?

    /// Let go past this far (or flick) and it counts.
    private let distance: CGFloat = 80
    private let flick: CGFloat = 220
    private let depth = 3

    /// -1 keep, 1 delete, 0 neither: drives the stamp and the haptic tick.
    private var leaning: Int {
        offset.width < -distance ? -1 : offset.width > distance ? 1 : 0
    }

    /// 0 when the top card is centred, 1 once it's dragged far enough to count.
    private var progress: CGFloat { min(abs(offset.width) / (distance * 1.5), 1) }

    /// The current card and the next undecided ones behind it.
    private var stack: [Candidate] {
        guard model.position < model.candidates.count else { return [] }
        return Array(model.candidates[model.position...]
            .lazy.filter { model.decisions[$0.id] == nil }
            .prefix(depth))
    }

    var body: some View {
        Group {
            if model.current != nil || !flying.isEmpty {
                VStack(spacing: 16) {
                    Text("Swipe left to keep, right to delete")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    ZStack {
                        let cards = stack
                        ForEach(Array(cards.enumerated()), id: \.element.id) { index, candidate in
                            stackedCard(candidate, index: index)
                                .zIndex(Double(depth - index))
                                .transition(index == 0
                                    ? .asymmetric(insertion: .offset(x: returnSide * 700).combined(with: .opacity),
                                                  removal: .identity)
                                    : .asymmetric(insertion: .opacity, removal: .identity))
                        }
                        ForEach(flying) { item in
                            FlyingCard(item: item) { flying.removeAll { $0.id == item.id } }
                                .zIndex(Double(depth + 1))
                                .transition(.identity)
                        }
                    }
                    buttons
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 8)
                .sensoryFeedback(.selection, trigger: leaning)
                .sensoryFeedback(.impact(weight: .light), trigger: thrownCount)
                .onAppear { prefetch() }
                .onChange(of: model.position) { prefetch() }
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
                    .contentTransition(.numericText(countsDown: true))
                    .animation(.snappy, value: model.remaining)
            }
        }
        .safeAreaInset(edge: .bottom) { MarkedBar() }
        .fullScreenCover(item: $viewer) { PhotoViewer(context: $0) }
    }

    /// The next few cards load while you look at this one, so swiping never waits.
    private func prefetch() {
        let next = model.candidates.dropFirst(model.position + 1).prefix(4).map(\.photo)
        ImageLoader.shared.prefetch(Array(next), side: PreviewSize.card)
    }

    // MARK: - Cards

    /// A card at its place in the stack. Cards behind sit a little smaller and lower, and slide
    /// one step forward as the top card is dragged away.
    @ViewBuilder
    private func stackedCard(_ candidate: Candidate, index: Int) -> some View {
        if index == 0 {
            CardFace(candidate: candidate, leaning: leaning)
                .modifier(CardThrow(offset: offset))
                .shadow(color: .black.opacity(0.15), radius: 12, y: 6)
                .onTapGesture {
                    viewer = ViewerContext(ids: [candidate.id], start: candidate.id, canToggle: false)
                }
                .gesture(drag)
                .accessibilityElement(children: .combine)
                .accessibilityAction(named: Text("Keep")) { decide(.keep) }
                .accessibilityAction(named: Text("Delete")) { decide(.delete) }
        } else {
            let step = CGFloat(index) - progress
            CardFace(candidate: candidate, leaning: 0)
                .scaleEffect(1 - 0.05 * step)
                .offset(y: 14 * step)
                .overlay(Color.black.opacity(0.08 * step).clipShape(RoundedRectangle(cornerRadius: 20)))
                .shadow(color: .black.opacity(step < 1 ? 0.15 * (1 - step) : 0), radius: 12, y: 6)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }

    private var drag: some Gesture {
        DragGesture(minimumDistance: 8)
            .onChanged { offset = $0.translation }
            .onEnded { value in
                let moved = value.translation.width
                let thrown = value.predictedEndTranslation.width
                if moved < -distance || thrown < -flick {
                    decide(.keep, velocity: value.velocity)
                } else if moved > distance || thrown > flick {
                    decide(.delete, velocity: value.velocity)
                } else {
                    // Spring back carrying the finger's speed, so it doesn't feel like it hit a wall.
                    // (Spring velocity is measured as a fraction of the distance left to travel.)
                    let toward = abs(moved) < 1 ? 0 : value.velocity.width / -moved
                    withAnimation(.interpolatingSpring(stiffness: 300, damping: 26,
                                                       initialVelocity: Double(min(max(toward, -20), 20)))) {
                        offset = .zero
                    }
                }
            }
    }

    // MARK: - Buttons

    private var buttons: some View {
        HStack(spacing: 28) {
            roundButton("checkmark", color: .green, size: 64, label: "Keep") { decide(.keep) }
            roundButton("arrow.uturn.backward", color: .secondary, size: 48, label: "Undo") { undo() }
                .disabled(!model.canUndo)
            roundButton("trash", color: .red, size: 64, label: "Delete") { decide(.delete) }
        }
        .disabled(model.current == nil && !model.canUndo)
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
        .buttonStyle(PressableStyle())
        .accessibilityLabel(Text(label))
    }

    // MARK: - Actions

    /// Records the decision right away and lets the card finish flying off on its own layer.
    private func decide(_ decision: Decision, velocity: CGSize = .zero) {
        guard let candidate = model.current else { return }
        let side: CGFloat = decision == .keep ? -1 : 1
        if !reduceMotion {
            flying.append(.init(candidate: candidate, start: offset, side: side, velocity: velocity))
        }
        thrownSides.append(side)
        thrownCount += 1
        withAnimation(reduceMotion ? .easeInOut(duration: 0.2) : .smooth(duration: 0.32)) {
            offset = .zero
            model.decide(decision)
        }
    }

    private func undo() {
        guard model.canUndo else { return }
        returnSide = thrownSides.popLast() ?? -1
        offset = .zero
        withAnimation(reduceMotion ? .easeInOut(duration: 0.2) : .spring(response: 0.42, dampingFraction: 0.8)) {
            model.undo()
        }
    }
}

// MARK: - Pieces

/// What a card shows: the photo, why it's here, when it was taken, and the Keep / Delete stamp.
private struct CardFace: View {
    let candidate: Candidate
    let leaning: Int

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            Thumbnail(photo: candidate.photo, side: PreviewSize.card)
            VStack(alignment: .leading, spacing: 6) {
                ForEach(candidate.reasons, id: \.self) { reason in
                    chip(Text(verbatim: Reason.localized(reason)).fontWeight(.semibold))
                }
                if let date = candidate.date {
                    chip(Text(date.formatted(date: .abbreviated, time: .shortened)))
                }
            }
            .padding(12)
        }
        .overlay(alignment: .topLeading) { Stamp(title: "Keep", color: .green, tilt: -12, visible: leaning < 0) }
        .overlay(alignment: .topTrailing) { Stamp(title: "Delete", color: .red, tilt: 12, visible: leaning > 0) }
        .clipShape(RoundedRectangle(cornerRadius: 20))
    }

    private func chip(_ text: Text) -> some View {
        text
            .font(.footnote)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(.ultraThinMaterial, in: Capsule())
    }
}

private struct Stamp: View {
    let title: LocalizedStringKey
    let color: Color
    let tilt: Double
    let visible: Bool

    var body: some View {
        Text(title)
            .font(.title2.bold())
            .foregroundStyle(color)
            .padding(.horizontal, 14)
            .padding(.vertical, 6)
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(color, lineWidth: 3))
            .background(.white.opacity(0.85), in: RoundedRectangle(cornerRadius: 8))
            .rotationEffect(.degrees(tilt))
            .padding(18)
            .scaleEffect(visible ? 1 : 0.7)
            .opacity(visible ? 1 : 0)
            .animation(.spring(response: 0.22, dampingFraction: 0.6), value: visible)
    }
}

/// Where a dragged card sits and how it tilts — shared by the top card and the flying layer so the
/// hand-over between them is invisible.
private struct CardThrow: ViewModifier {
    let offset: CGSize

    func body(content: Content) -> some View {
        content
            .rotationEffect(.degrees(Double(offset.width / 24)), anchor: .bottom)
            .offset(x: offset.width, y: offset.height * 0.25)
    }
}

/// A decided card finishing its throw off screen, then removing itself.
private struct FlyingCard: View {
    struct Throw: Identifiable {
        let id = UUID()
        let candidate: Candidate
        let start: CGSize
        let side: CGFloat
        let velocity: CGSize
    }

    let item: Throw
    let done: () -> Void
    @State private var offset: CGSize

    init(item: Throw, done: @escaping () -> Void) {
        self.item = item
        self.done = done
        _offset = State(initialValue: item.start)
    }

    var body: some View {
        CardFace(candidate: item.candidate, leaning: item.side < 0 ? -1 : 1)
            .modifier(CardThrow(offset: offset))
            .shadow(color: .black.opacity(0.15), radius: 12, y: 6)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .onAppear {
                // Keep the finger's speed: a hard flick leaves fast, a button tap glides out.
                let target: CGFloat = 650
                let remaining = target - abs(item.start.width)
                let speed = max(abs(item.velocity.width), 1600)
                let duration = min(max(Double(remaining / speed), 0.18), 0.32)
                withAnimation(.easeOut(duration: duration)) {
                    offset = CGSize(width: item.side * target,
                                    height: item.start.height + item.velocity.height * duration * 0.5)
                } completion: {
                    done()
                }
            }
    }
}

/// Buttons sink a little under the finger.
private struct PressableStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.9 : 1)
            .animation(.spring(response: 0.2, dampingFraction: 0.6), value: configuration.isPressed)
    }
}
