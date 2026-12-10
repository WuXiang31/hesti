import Photos
import SwiftUI

/// What's worth clearing, by kind, with how much space each frees. Tapping a card opens it.
struct HomeView: View {
    @Environment(AppModel.self) private var model
    @State private var sizes: [SuggestionKind: Int64] = [:]
    @State private var askingLanguage = false
    @State private var showingSettings = false
    /// The big "can go" number grows with the text size people choose.
    @ScaledMetric(relativeTo: .largeTitle) private var totalSize: CGFloat = 40

    /// The language the app is showing, as a short label for the language button.
    private var languageLabel: String {
        (Bundle.main.preferredLocalizations.first ?? "en").hasPrefix("zh") ? "中文" : "EN"
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    if model.limitedAccess { limitedBanner }
                    if model.photoCount == 0 && model.scanProgress == nil {
                        emptyLibrary
                    } else {
                        suggestions
                    }
                    Label("Everything is analysed on this iPhone — nothing is uploaded", systemImage: "lock")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity)
                        .padding(.top, 8)
                }
                .padding(16)
            }
            .background(Color(.systemGroupedBackground))
            .safeAreaInset(edge: .bottom) { MarkedBar() }
            .navigationTitle("Hesti")
            .toolbar { toolbarItems }
            // iPhone apps change language the iOS way (Settings › Hesti › Language); apps
            // can't open that row directly, so say where it is before going there.
            .sheet(isPresented: $showingSettings) { SettingsSheet() }
            .alert("Change Language", isPresented: $askingLanguage) {
                Button("Open Settings") {
                    if let url = URL(string: UIApplication.openSettingsURLString) {
                        UIApplication.shared.open(url)
                    }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("In Settings, tap Hesti › Language and pick English or 简体中文. Hesti reopens in that language.")
            }
            .refreshable { model.rescan() }
            .task(id: model.sure.count) { await measureSizes() }
        }
    }

    /// No photos to look at: a new or empty library, only videos, or none selected.
    private var emptyLibrary: some View {
        ContentUnavailableView {
            Label("No photos yet", systemImage: "photo.on.rectangle.angled")
        } description: {
            if model.limitedAccess {
                Text("You haven't selected any photos for Hesti yet.")
            } else {
                Text("When there are photos in your library, Hesti will find the ones worth clearing. Pull down to look again.")
            }
        }
        .padding(.vertical, 40)
    }

    @ViewBuilder
    private var suggestions: some View {
        summary
        VStack(spacing: 10) {
            card(.similar, icon: "square.on.square", tint: .blue,
                 detail: Text("\(similarGroups) groups · best kept"))
            card(.screenshot, icon: "iphone", tint: .orange,
                 detail: Text("\(count(.screenshot)) · order numbers, codes…"))
            card(.poor, icon: "camera.metering.unknown", tint: .gray,
                 detail: Text("\(count(.poor)) · including accidental shots"))
            if count(.learned) > 0 {
                card(.learned, icon: "brain", tint: .purple,
                     detail: Text("\(count(.learned)) · like photos you deleted"))
            }
            notSureCard
        }
    }

    @ToolbarContentBuilder
    private var toolbarItems: some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) {
            Button {
                showingSettings = true
            } label: {
                Label("Settings", systemImage: "gearshape")
            }
        }
        ToolbarItem(placement: .topBarTrailing) {
            Button {
                askingLanguage = true
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "translate")
                    Text(verbatim: languageLabel)
                        .font(.subheadline.weight(.semibold))
                }
            }
            .accessibilityLabel(Text("Language"))
        }
    }

    // MARK: - Summary

    private var total: Int64 { sizes.values.reduce(0, +) }

    private var summary: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("About this much can go")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            if total > 0 {
                Text(ByteCountFormatter.string(fromByteCount: total, countStyle: .file))
                    .font(.system(size: totalSize, weight: .bold))
                    .contentTransition(.numericText())
            } else {
                Text("Nothing to clear right now")
                    .font(.title2.bold())
            }
            GeometryReader { proxy in
                HStack(spacing: 0) {
                    ForEach(SuggestionKind.allCases, id: \.self) { kind in
                        Rectangle()
                            .fill(color(kind))
                            .frame(width: proxy.size.width * share(kind))
                    }
                    Spacer(minLength: 0)
                }
            }
            .frame(height: 10)
            .background(Color(.systemFill))
            .clipShape(Capsule())
            .accessibilityHidden(true)
            // Faces, highlights and old screenshots are checked after the first scan; the
            // numbers above grow while that runs, so say so.
            if let progress = model.scanProgress {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Still checking photos… \(progress.done) of \(progress.total)")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(18)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
    }

    private func share(_ kind: SuggestionKind) -> CGFloat {
        total > 0 ? CGFloat(sizes[kind] ?? 0) / CGFloat(total) : 0
    }

    private func color(_ kind: SuggestionKind) -> Color {
        switch kind {
        case .similar: return .blue
        case .screenshot: return .orange
        case .poor: return .gray
        case .learned: return .purple
        }
    }

    // MARK: - Cards

    /// Not counting photos you've already decided on (e.g. confirmed groups waiting to be deleted).
    private var open: [Candidate] { model.sure.filter { model.decisions[$0.id] == nil } }

    private func count(_ kind: SuggestionKind) -> Int {
        open.filter { $0.kind == kind }.count
    }

    private var similarGroups: Int {
        Set(open.filter { $0.kind == .similar }.compactMap { $0.group?.first }).count
    }

    private func card(_ kind: SuggestionKind, icon: String, tint: Color, detail: Text) -> some View {
        NavigationLink {
            if kind == .similar {
                SimilarView()
            } else {
                SuggestionGridView(kind: kind)
            }
        } label: {
            CardRow(icon: icon, tint: tint, title: Text(kind.shortTitle), detail: detail,
                    trailing: sizes[kind].map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) })
        }
        .buttonStyle(.plain)
        .disabled(count(kind) == 0)
    }

    private var notSureCard: some View {
        NavigationLink {
            NotSureView()
        } label: {
            CardRow(icon: "questionmark.circle", tint: .gray, title: Text("Not Sure"),
                    detail: Text("\(model.remaining) · swipe through them"), trailing: nil)
        }
        .buttonStyle(.plain)
        .disabled(model.remaining == 0)
    }

    /// Adds up file sizes off the main thread (PhotoKit looks each one up).
    private func measureSizes() async {
        let byKind = Dictionary(grouping: model.sure.compactMap { c in c.kind.map { ($0, c.photo) } }, by: \.0)
        let result = await Task.detached(priority: .utility) {
            byKind.mapValues { pairs in pairs.reduce(Int64(0)) { $0 + $1.1.fileSize } }
        }.value
        withAnimation { sizes = result }
    }

    /// With "Selected Photos" access Hesti only sees what you picked — say so, or people
    /// wonder why it found so little.
    private var limitedBanner: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("Hesti can only see the photos you selected", systemImage: "photo.badge.exclamationmark")
                .font(.subheadline.weight(.semibold))
            Text("To find everything worth clearing, allow access to all photos.")
                .font(.footnote)
                .foregroundStyle(.secondary)
            HStack {
                Button("Choose More Photos") { PhotoLibrary.chooseMorePhotos() }
                    .buttonStyle(.bordered)
                Button("Allow All Photos") {
                    if let url = URL(string: UIApplication.openSettingsURLString) {
                        UIApplication.shared.open(url)
                    }
                }
                .buttonStyle(.borderedProminent)
            }
            .font(.footnote.weight(.semibold))
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14))
    }
}

struct CardRow: View {
    let icon: String
    let tint: Color
    let title: Text
    let detail: Text
    let trailing: String?

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: icon)
                .font(.title3)
                .foregroundStyle(tint)
                .frame(width: 44, height: 44)
                .background(tint.opacity(0.15), in: RoundedRectangle(cornerRadius: 12))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                title.font(.headline)
                detail.font(.subheadline).foregroundStyle(.secondary)
            }
            Spacer()
            if let trailing {
                Text(trailing)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.tint)
            }
            Image(systemName: "chevron.right")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.tertiary)
                .accessibilityHidden(true)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
        .contentShape(RoundedRectangle(cornerRadius: 16))
    }
}
