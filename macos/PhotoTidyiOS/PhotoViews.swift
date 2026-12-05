import Photos
import SwiftUI
import UIKit

// Shared building blocks for the iPhone screens: cached image loading, thumbnails, the
// keep/delete toggle, the full-screen zoomable viewer and the "delete marked" bar.

// MARK: - Image loading

/// Loads previews once and keeps recent ones in memory, so scrolling back, swiping to the
/// next card or opening the viewer shows a picture straight away instead of a spinner.
/// Requests for the same picture while one is loading share that request.
@MainActor
final class ImageLoader {
    static let shared = ImageLoader()

    private let cache = NSCache<NSString, UIImage>()
    private var loading: [String: Task<UIImage?, Never>] = [:]

    private init() {
        cache.totalCostLimit = 120 * 1024 * 1024   // ~120 MB of decoded pixels
    }

    private func key(_ photo: PhotoItem, _ side: CGFloat) -> String { "\(photo.id)#\(Int(side))" }

    /// Already in memory (to show without a placeholder flash).
    func cached(_ photo: PhotoItem, side: CGFloat) -> UIImage? {
        cache.object(forKey: key(photo, side) as NSString)
    }

    func image(_ photo: PhotoItem, side: CGFloat) async -> UIImage? {
        let key = key(photo, side)
        if let image = cache.object(forKey: key as NSString) { return image }
        if let task = loading[key] { return await task.value }
        let task = Task { await photo.image(side: side) }
        loading[key] = task
        let image = await task.value
        loading[key] = nil
        if let image {
            let cost = Int(image.size.width * image.size.height * image.scale * image.scale * 4)
            cache.setObject(image, forKey: key as NSString, cost: cost)
        }
        return image
    }

    /// Starts loading pictures that are about to be shown.
    func prefetch(_ photos: [PhotoItem], side: CGFloat) {
        for photo in photos where cached(photo, side: side) == nil {
            Task { _ = await image(photo, side: side) }
        }
    }
}

/// Preview sizes, so the cache is shared between screens.
enum PreviewSize {
    static let tile: CGFloat = 300
    static let card: CGFloat = 1200
    static let full: CGFloat = 2400
}

// MARK: - Pictures

/// Fills its frame (cropping), for grid tiles and thumbnails.
struct Thumbnail: View {
    let photo: PhotoItem
    var side: CGFloat = PreviewSize.tile
    @State private var image: UIImage?
    @State private var failed = false

    var body: some View {
        Color(.secondarySystemFill)
            .overlay {
                if let image = image ?? ImageLoader.shared.cached(photo, side: side) {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                } else if failed {
                    // Usually a photo kept only in iCloud, with no connection right now.
                    Image(systemName: "icloud.slash")
                        .font(side >= PreviewSize.card ? .largeTitle : .body)
                        .foregroundStyle(.secondary)
                        .accessibilityLabel(Text("Couldn't load this photo"))
                } else if side >= PreviewSize.card {
                    ProgressView()
                }
            }
            .clipped()
            .task(id: photo.id) {
                failed = false
                let loaded = await ImageLoader.shared.image(photo, side: side)
                guard !Task.isCancelled else { return }
                image = loaded
                failed = loaded == nil
            }
    }
}

/// Shows the whole photo (no cropping), for cards and previews.
struct FitImage: View {
    let photo: PhotoItem
    var side: CGFloat = PreviewSize.card
    @State private var image: UIImage?
    @State private var failed = false
    @State private var attempt = 0

    var body: some View {
        ZStack {
            if let image = image ?? ImageLoader.shared.cached(photo, side: side) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
            } else if failed {
                CantLoad { attempt += 1 }
            } else {
                ProgressView()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task(id: "\(photo.id)#\(attempt)") {
            failed = false
            let loaded = await ImageLoader.shared.image(photo, side: side)
            guard !Task.isCancelled else { return }
            image = loaded
            failed = loaded == nil
        }
    }
}

/// For a photo that couldn't be loaded — almost always one kept only in iCloud, with no
/// connection right now.
struct CantLoad: View {
    var dark = false
    let retry: () -> Void

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "icloud.slash")
                .font(.largeTitle)
            Text("Couldn't load this photo from iCloud")
                .font(.subheadline)
                .multilineTextAlignment(.center)
            Button("Try Again", action: retry)
                .buttonStyle(.bordered)
        }
        .foregroundStyle(dark ? Color.white.opacity(0.85) : Color.secondary)
        .padding()
    }
}

// MARK: - Keep or delete

/// A clear, big keep/delete switch for one photo.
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
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
            .background(kept ? Color.green : Color.red, in: Capsule())
            .contentTransition(.symbolEffect(.replace))
        }
        .buttonStyle(.plain)
        .sensoryFeedback(.selection, trigger: kept)
        .accessibilityLabel(kept ? Text("Keeping") : Text("Will be deleted"))
        .accessibilityHint(Text("Double-tap to change"))
    }
}

/// A square tile: tap to switch keep/delete, press and hold for a large preview.
struct GridTile: View {
    @Environment(AppModel.self) private var model
    let photo: PhotoItem
    var onOpen: (() -> Void)?

    var body: some View {
        let kept = model.isKept(photo.id)
        Button {
            model.toggleKeep(photo.id)
        } label: {
            Thumbnail(photo: photo)
                .aspectRatio(1, contentMode: .fit)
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
        .sensoryFeedback(.selection, trigger: kept)
        .contextMenu {
            Button {
                model.toggleKeep(photo.id)
            } label: {
                kept ? Label("Delete This Photo", systemImage: "trash") : Label("Keep This Photo", systemImage: "checkmark.circle")
            }
            if let onOpen {
                Button(action: onOpen) {
                    Label("View Full Screen", systemImage: "arrow.up.left.and.arrow.down.right")
                }
            }
        } preview: {
            FitImage(photo: photo)
                .frame(width: 360, height: 480)
        }
        .accessibilityLabel(kept ? Text("Keeping") : Text("Will be deleted"))
        .accessibilityHint(Text("Double-tap to change"))
    }
}

// MARK: - Full-screen viewer

/// Which photos to page through, starting where.
struct ViewerContext: Identifiable {
    let ids: [String]
    let start: String
    /// Show the keep/delete switch (off for Not Sure, which decides with swipes).
    var canToggle = true
    var id: String { start }
}

/// Full screen, black, pinch or double-tap to zoom, swipe sideways between the photos.
struct PhotoViewer: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let context: ViewerContext
    @State private var current: String

    init(context: ViewerContext) {
        self.context = context
        _current = State(initialValue: context.start)
    }

    var body: some View {
        let photos = context.ids.compactMap { model.photo($0) }
        ZStack {
            Color.black.ignoresSafeArea()
            TabView(selection: $current) {
                ForEach(photos) { photo in
                    ZoomablePhoto(photo: photo)
                        .tag(photo.id)
                        .ignoresSafeArea()
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            .ignoresSafeArea()
        }
        .overlay(alignment: .top) { topBar(count: photos.count) }
        .overlay(alignment: .bottom) { bottomBar }
        .statusBarHidden()
        .onChange(of: current) { _, id in
            // Load the neighbours ahead of the swipe.
            guard let index = context.ids.firstIndex(of: id) else { return }
            let near = [index - 1, index + 1].filter { context.ids.indices.contains($0) }
            ImageLoader.shared.prefetch(near.compactMap { model.photo(context.ids[$0]) }, side: PreviewSize.full)
        }
    }

    private func topBar(count: Int) -> some View {
        HStack {
            Button {
                dismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.headline)
                    .frame(width: 44, height: 44)
                    .background(.ultraThinMaterial, in: Circle())
            }
            .accessibilityLabel(Text("Close"))
            Spacer()
            if count > 1, let index = context.ids.firstIndex(of: current) {
                Text("\(index + 1) of \(count)")
                    .font(.subheadline.weight(.semibold))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(.ultraThinMaterial, in: Capsule())
            }
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 16)
    }

    @ViewBuilder private var bottomBar: some View {
        if let photo = model.photo(current) {
            VStack(spacing: 10) {
                if let date = photo.creationDate {
                    Text(date.formatted(date: .abbreviated, time: .shortened))
                        .font(.footnote)
                        .foregroundStyle(.white.opacity(0.8))
                }
                if context.canToggle {
                    KeepToggle(kept: model.isKept(current)) { model.toggleKeep(current) }
                }
            }
            .padding(.bottom, 12)
        }
    }
}

/// One photo that zooms like Photos does.
struct ZoomablePhoto: View {
    let photo: PhotoItem
    @State private var image: UIImage?
    @State private var failed = false
    @State private var attempt = 0

    var body: some View {
        // Show the smaller preview straight away (usually already loaded), then the sharp one.
        let shown = image ?? ImageLoader.shared.cached(photo, side: PreviewSize.full)
            ?? ImageLoader.shared.cached(photo, side: PreviewSize.card)
        ZoomableImage(image: shown)
            .overlay {
                if shown == nil {
                    if failed {
                        CantLoad(dark: true) { attempt += 1 }
                    } else {
                        ProgressView().tint(.white)
                    }
                }
            }
            .task(id: "\(photo.id)#\(attempt)") {
                failed = false
                let loaded = await ImageLoader.shared.image(photo, side: PreviewSize.full)
                guard !Task.isCancelled else { return }
                image = loaded
                failed = loaded == nil
            }
    }
}

/// UIScrollView does pinch-zoom, panning, bouncing and double-tap better than anything built
/// from SwiftUI gestures, so the viewer uses it.
struct ZoomableImage: UIViewRepresentable {
    let image: UIImage?

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> UIScrollView {
        let scrollView = UIScrollView()
        scrollView.delegate = context.coordinator
        scrollView.minimumZoomScale = 1
        scrollView.maximumZoomScale = 4
        scrollView.showsVerticalScrollIndicator = false
        scrollView.showsHorizontalScrollIndicator = false
        scrollView.contentInsetAdjustmentBehavior = .never
        scrollView.backgroundColor = .clear

        let imageView = context.coordinator.imageView
        imageView.contentMode = .scaleAspectFit
        imageView.frame = scrollView.bounds
        imageView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        scrollView.addSubview(imageView)

        let doubleTap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.doubleTapped(_:)))
        doubleTap.numberOfTapsRequired = 2
        scrollView.addGestureRecognizer(doubleTap)
        context.coordinator.scrollView = scrollView
        return scrollView
    }

    func updateUIView(_ scrollView: UIScrollView, context: Context) {
        let imageView = context.coordinator.imageView
        if imageView.image !== image {
            // A sharper version of the same picture arrived: keep the zoom as it is.
            imageView.image = image
        }
    }

    final class Coordinator: NSObject, UIScrollViewDelegate {
        let imageView = UIImageView()
        weak var scrollView: UIScrollView?

        func viewForZooming(in scrollView: UIScrollView) -> UIView? { imageView }

        @objc func doubleTapped(_ gesture: UITapGestureRecognizer) {
            guard let scrollView else { return }
            if scrollView.zoomScale > 1 {
                scrollView.setZoomScale(1, animated: true)
            } else {
                let point = gesture.location(in: imageView)
                let size = CGSize(width: scrollView.bounds.width / 2.5, height: scrollView.bounds.height / 2.5)
                scrollView.zoom(to: CGRect(x: point.x - size.width / 2, y: point.y - size.height / 2,
                                           width: size.width, height: size.height), animated: true)
            }
        }
    }
}

// MARK: - Marked for deletion

/// Everything marked so far (in Not Sure), deleted in one go: iOS asks once.
struct MarkedBar: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let count = model.markedIDs.count
        if count > 0 {
            DeleteButton(count: count, bytes: model.markedBytes, marked: true) {
                Task { await model.deleteMarked() }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .background(.bar)
        }
    }
}

/// The red delete button with a count and the space it frees.
struct DeleteButton: View {
    @Environment(AppModel.self) private var model
    let count: Int
    let bytes: Int64?
    var marked = false
    let action: () -> Void

    var body: some View {
        Button(role: .destructive, action: action) {
            Group {
                switch (marked, bytes) {
                case (true, let bytes?):
                    Text("Delete \(count) Marked · \(ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file))")
                case (true, nil):
                    Text("Delete \(count) Marked")
                case (false, let bytes?):
                    Text("Delete \(count) Photos · \(ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file))")
                case (false, nil):
                    Text("Delete \(count) Photos")
                }
            }
            .font(.headline)
            .frame(maxWidth: .infinity, minHeight: 50)
        }
        .buttonStyle(.borderedProminent)
        .tint(.red)
        .disabled(count == 0 || model.busy)
    }
}

/// Adds up file sizes off the main thread (PhotoKit looks each one up).
func totalSize(of photos: [PhotoItem]) async -> Int64 {
    await Task.detached(priority: .utility) {
        photos.reduce(Int64(0)) { $0 + $1.fileSize }
    }.value
}
