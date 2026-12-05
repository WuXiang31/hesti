import AppKit
import SwiftUI

// The Mac's Quick Look–style viewer: Space (or the ⤢ button on a photo) opens it over the
// window; ← → move between photos, Return switches keep / delete, Space or Esc closes it.
// Pinch or double-click to zoom, drag to look around.

/// Which photos to page through, starting where.
struct ViewerContext: Identifiable, Equatable {
    let ids: [String]
    let start: String
    /// Show the keep/delete switch (off for Not Sure, which decides with ← and →).
    var canToggle = true
    var id: String { start }
}

struct PhotoViewer: View {
    @Environment(AppModel.self) private var model
    let context: ViewerContext
    let close: () -> Void
    @State private var current: String
    @FocusState private var focused: Bool

    init(context: ViewerContext, close: @escaping () -> Void) {
        self.context = context
        self.close = close
        _current = State(initialValue: context.start)
    }

    private var index: Int { context.ids.firstIndex(of: current) ?? 0 }

    var body: some View {
        ZStack {
            Rectangle()
                .fill(.black.opacity(0.94))
                .onTapGesture(perform: close)
            if let photo = model.photo(current) {
                ZoomablePhoto(photo: photo)
                    .id(current)
                    .padding(.horizontal, 70)
                    .padding(.top, 60)
                    .padding(.bottom, context.canToggle ? 90 : 60)
                    .transition(.opacity)
            }
            HStack {
                arrow("chevron.left", enabled: index > 0) { move(-1) }
                Spacer()
                arrow("chevron.right", enabled: index < context.ids.count - 1) { move(1) }
            }
            .padding(.horizontal, 14)
        }
        .overlay(alignment: .top) { topBar }
        .overlay(alignment: .bottom) { bottomBar }
        .focusable()
        .focused($focused)
        .focusEffectDisabled()
        .onAppear {
            focused = true
            prefetch()
        }
        .onChange(of: current) { prefetch() }
        .onKeyPress(.leftArrow) { move(-1); return .handled }
        .onKeyPress(.rightArrow) { move(1); return .handled }
        .onKeyPress(.escape) { close(); return .handled }
        .onKeyPress(.space) { close(); return .handled }
        .onKeyPress(.return) {
            guard context.canToggle else { return .ignored }
            model.toggleKeep(current)
            return .handled
        }
    }

    private var topBar: some View {
        HStack(spacing: 12) {
            Button(action: close) {
                Image(systemName: "xmark")
                    .font(.headline)
                    .frame(width: 32, height: 32)
                    .background(.white.opacity(0.15), in: Circle())
            }
            .buttonStyle(.plain)
            .help("Close (Space or Esc)")
            if let date = model.photo(current)?.creationDate {
                Text(date.formatted(date: .abbreviated, time: .shortened))
                    .font(.callout)
                    .foregroundStyle(.white.opacity(0.75))
            }
            Spacer()
            if context.ids.count > 1 {
                Text("\(index + 1) of \(context.ids.count)")
                    .font(.callout.weight(.semibold).monospacedDigit())
            }
        }
        .foregroundStyle(.white)
        .padding(16)
    }

    @ViewBuilder private var bottomBar: some View {
        VStack(spacing: 10) {
            if context.canToggle {
                KeepToggle(kept: model.isKept(current)) { model.toggleKeep(current) }
            }
            Text(context.canToggle
                 ? LocalizedStringKey("← → next photo · Return switches keep / delete · Space closes · pinch or double-click to zoom")
                 : LocalizedStringKey("← → next photo · Space closes · pinch or double-click to zoom"))
                .font(.caption)
                .foregroundStyle(.white.opacity(0.55))
        }
        .padding(.bottom, 16)
    }

    private func arrow(_ symbol: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.title2.weight(.semibold))
                .foregroundStyle(.white)
                .frame(width: 44, height: 44)
                .background(.white.opacity(0.12), in: Circle())
        }
        .buttonStyle(.plain)
        .opacity(enabled ? 1 : 0)
        .disabled(!enabled)
    }

    private func move(_ step: Int) {
        let next = index + step
        guard context.ids.indices.contains(next) else { return }
        withAnimation(.easeOut(duration: 0.15)) { current = context.ids[next] }
    }

    /// The photos either side load while you look at this one.
    private func prefetch() {
        let near = [index - 1, index + 1].filter { context.ids.indices.contains($0) }
        ImageLoader.shared.prefetch(near.compactMap { model.photo(context.ids[$0]) }, side: PreviewSize.full)
    }
}

/// One photo that zooms: pinch, or double-click to zoom in on that spot and again to fit.
struct ZoomablePhoto: View {
    let photo: PhotoItem
    @State private var scale: CGFloat = 1
    @State private var pinchStart: CGFloat = 1
    @State private var offset: CGSize = .zero
    @State private var dragStart: CGSize = .zero

    var body: some View {
        GeometryReader { geometry in
            PhotoImage(photo: photo, side: PreviewSize.full, fallbackSide: PreviewSize.card)
                .frame(width: geometry.size.width, height: geometry.size.height)
                .scaleEffect(scale)
                .offset(offset)
                .contentShape(Rectangle())
                .gesture(
                    MagnifyGesture()
                        .onChanged { value in scale = min(max(pinchStart * value.magnification, 1), 6) }
                        .onEnded { _ in
                            pinchStart = scale
                            if scale <= 1.01 { reset() }
                        }
                )
                .simultaneousGesture(
                    DragGesture()
                        .onChanged { value in
                            guard scale > 1 else { return }
                            offset = CGSize(width: dragStart.width + value.translation.width,
                                            height: dragStart.height + value.translation.height)
                        }
                        .onEnded { _ in dragStart = offset }
                )
                .gesture(
                    SpatialTapGesture(count: 2).onEnded { value in
                        withAnimation(.snappy) {
                            if scale > 1 {
                                reset()
                            } else {
                                // Zoom in on the spot that was double-clicked.
                                let zoom: CGFloat = 2.5
                                let center = CGPoint(x: geometry.size.width / 2, y: geometry.size.height / 2)
                                scale = zoom
                                pinchStart = zoom
                                offset = CGSize(width: (center.x - value.location.x) * (zoom - 1),
                                                height: (center.y - value.location.y) * (zoom - 1))
                                dragStart = offset
                            }
                        }
                    }
                )
        }
        .clipped()
    }

    private func reset() {
        scale = 1
        pinchStart = 1
        offset = .zero
        dragStart = .zero
    }
}

/// A clear keep/delete switch for one photo.
struct KeepToggle: View {
    let kept: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label {
                Text(kept ? LocalizedStringKey("Keeping") : LocalizedStringKey("Deleting"))
            } icon: {
                Image(systemName: kept ? "checkmark.circle.fill" : "trash.circle.fill")
            }
            .font(.body.weight(.semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .background(kept ? Color.green : Color.red, in: Capsule())
            .contentTransition(.symbolEffect(.replace))
        }
        .buttonStyle(.plain)
        .animation(.snappy(duration: 0.2), value: kept)
        .help("Switch between keep and delete")
    }
}

extension View {
    /// Shows the viewer over this screen while `context` is set.
    func photoViewer(_ context: Binding<ViewerContext?>) -> some View {
        overlay {
            if let value = context.wrappedValue {
                PhotoViewer(context: value) {
                    withAnimation(.easeOut(duration: 0.15)) { context.wrappedValue = nil }
                }
                .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.15), value: context.wrappedValue)
    }

    /// Space opens the viewer on the photo under the pointer (or the first one).
    func spaceToView(enabled: Bool, open: @escaping () -> Void) -> some View {
        background {
            Button("View Larger", action: open)
                .keyboardShortcut(.space, modifiers: [])
                .disabled(!enabled)
                .opacity(0)
                .frame(width: 0, height: 0)
                .accessibilityHidden(true)
        }
    }
}
