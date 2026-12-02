import AVFoundation
import Combine
import MPVKit
import Network
import SwiftUI
import SwiftyTube
import UniformTypeIdentifiers

/// The download sticker on a saved video's cover. `coverMarks` places it. Only this video's answer redraws it.
struct DownloadedBadge: View {
    let videoId: String
    let isCompact: Bool
    @State private var isDownloaded: Bool

    private static let size: CGFloat = 36
    private static let compactSize: CGFloat = 28
    private static let tilt = 8.0

    init(videoId: String, isCompact: Bool) {
        self.videoId = videoId
        self.isCompact = isCompact
        _isDownloaded = State(initialValue: DownloadStore.shared.isDownloaded(videoId))
    }

    var body: some View {
        // The ZStack stays when empty: it keeps the subscription, at no width.
        ZStack {
            if isDownloaded {
                let size = isCompact ? Self.compactSize : Self.size
                Sticker(art: .download)
                    .frame(width: size, height: size)
                    .rotationEffect(.degrees(Self.tilt))
                    .accessibilityElement()
                    .accessibilityLabel("Downloaded")
            }
        }
        .glyphMotion(isDownloaded ? .arrowDrop : nil, trigger: isDownloaded)
        .onReceive(DownloadStore.shared.$items.map { [videoId] in $0.contains { $0.id == videoId } }.removeDuplicates()) {
            isDownloaded = $0
        }
    }
}

/// Woof Music's card under the Library's tiles. It stays after the last video until it's
/// opened or closed, so the result isn't missed on another tab.
struct LibraryDownloadCard: View {
    @ObservedObject private var store = DownloadStore.shared
    @ObservedObject private var torrents = TorrentStore.shared
    private let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)

    var body: some View {
        VStack(spacing: Layout.chipSpacing) {
            if let batch = store.batch {
                link {
                    card(symbol: symbol(batch), isWarning: batch.failed > 0 && batch.isDone, title: title(batch), detail: detail(batch),
                         fraction: batch.isDone ? nil : store.batchFraction,
                         // Room for the close button once it's done.
                         trailingRoom: batch.isDone ? 28 : 0)
                }
                .overlay(alignment: .trailing) {
                    if batch.isDone {
                        Button("Close", systemImage: "xmark") {
                            withAnimation(.smooth(duration: 0.3)) { store.clearFinishedBatch() }
                        }
                        .labelStyle(.iconOnly)
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.secondary)
                        .frame(width: 44, height: 44)
                        .contentShape(.rect)
                        .buttonStyle(ZoomPressStyle())
                    }
                }
            }
            // A torrent's card goes once its files have moved into Downloads.
            ForEach(torrents.jobs) { job in
                let status = torrents.statuses[job.id]
                link {
                    card(symbol: "arrow.down.to.line", isWarning: status?.error?.isEmpty == false,
                         title: TorrentRow.title(status), detail: TorrentRow.detail(status, withPercent: false), fraction: status?.progress ?? 0)
                }
            }
        }
        .padding(.horizontal, Layout.screenPadding)
        .padding(.bottom, store.batch == nil && torrents.jobs.isEmpty ? 0 : Layout.sectionGap)
        .animation(.smooth(duration: 0.3), value: torrents.jobs.map(\.id))
    }

    private func link<Label: View>(@ViewBuilder _ label: () -> Label) -> some View {
        NavigationLink {
            DownloadsView().onAppear { store.clearFinishedBatch() }
        } label: {
            label()
        }
        .buttonStyle(ZoomPressStyle(scale: 0.98))
        .accessibilityHint("Opens Downloads")
        .transition(.opacity)
    }

    /// `fraction` is nil once the work is done, which hides the percentage and the fill.
    private func card(symbol: String, isWarning: Bool, title: String, detail: String, fraction: Double?, trailingRoom: CGFloat = 0) -> some View {
        HStack(spacing: Layout.rowSpacing) {
            Image(systemName: symbol)
                .font(.title3.weight(.semibold))
                .foregroundStyle(isWarning ? AnyShapeStyle(.orange) : AnyShapeStyle(.tint))
                .contentTransition(.symbolEffect(.replace))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
            }
            Spacer(minLength: Layout.chipSpacing)
            if let fraction {
                Text("\(Int(fraction * 100))%")
                    .font(.subheadline.weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(.tint)
            }
        }
        .padding(Layout.rowSpacing)
        .padding(.trailing, trailingRoom)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background { progressFill(fraction) }
        .background(Color(.secondarySystemBackground))
        .clipShape(shape)
        .contentShape(shape)
    }

    /// A tinted fill growing with a solid bar under it.
    private func progressFill(_ fraction: Double?) -> some View {
        GeometryReader { geometry in
            if let fraction {
                let width = geometry.size.width * fraction
                ZStack(alignment: .bottomLeading) {
                    Rectangle().fill(TintShapeStyle.tint.opacity(0.18)).frame(width: width)
                    Rectangle().fill(.tint).frame(width: width, height: 3)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            }
        }
        .animation(.linear(duration: 0.2), value: fraction)
    }

    private func symbol(_ batch: DownloadStore.Batch) -> String {
        guard batch.isDone else { return "arrow.down.to.line" }
        return batch.failed > 0 ? "exclamationmark.circle.fill" : "checkmark.circle.fill"
    }

    private func title(_ batch: DownloadStore.Batch) -> String {
        let videos = batch.total == 1 ? "video" : "videos"
        guard batch.isDone else { return "Downloading \(batch.total) \(videos)" }
        return batch.failed > 0 ? "\(batch.completed) of \(batch.total) \(videos) downloaded" : "\(batch.total) \(videos) downloaded"
    }

    private func detail(_ batch: DownloadStore.Batch) -> String {
        guard batch.isDone else { return "\(batch.completed + batch.failed) of \(batch.total) done" }
        guard batch.failed > 0 else { return "Ready to watch offline" }
        return batch.failureReason.map { "\(batch.failed) failed. \($0)" } ?? "\(batch.failed) failed."
    }
}

/// Woof Music's downloads page: the header card, what's downloading, then the saved videos.
struct DownloadsView: View {
    @ObservedObject private var store = DownloadStore.shared
    @Environment(Router.self) private var router
    @State private var confirmsRemoveAll = false
    @ObservedObject private var torrents = TorrentStore.shared
    @Environment(\.verticalSizeClass) private var verticalSizeClass

    private var videos: [YouTubeVideo] { store.items.map(\.video) }
    private var cover: String? { videos.first.map { YouTubeVideo.cover(of: $0.videoId) } }
    private var size: String { ByteCountFormatter.string(fromByteCount: store.storageBytes, countStyle: .file) }

    private var meta: String {
        let total = videos.compactMap(\.durationSeconds).reduce(0, +)
        let count = "\(videos.count) \(videos.count == 1 ? "video" : "videos")"
        guard !videos.isEmpty else { return "Downloads" }
        return ([count] + (total > 0 ? [Double(total).clockText] : []) + [size]).joined(separator: " · ")
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                if store.items.isEmpty, store.active.isEmpty, store.waiting.isEmpty, torrents.jobs.isEmpty, store.importing == 0 {
                    ContentUnavailableView {
                        PupLabel(title: "No Downloads Yet", page: .downloads)
                    } description: {
                        Text("Long press a video and choose Download.")
                    } actions: {
                        NavigationLink { DownloadSettingsView() } label: { Text("Download Settings") }
                            .buttonStyle(.borderedProminent)
                    }
                    .padding(.vertical, 48)
                } else if verticalSizeClass != .compact || store.items.isEmpty {
                    // In landscape the header sits in its own column instead.
                    header
                }
                if store.importing > 0 {
                    HStack(spacing: Layout.chipSpacing) {
                        ProgressView()
                        Text("Adding \(store.importing) \(store.importing == 1 ? "file" : "files")…")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, Layout.screenPadding)
                    .padding(.vertical, Layout.rowSpacing)
                }
                if !torrents.jobs.isEmpty {
                    SectionTitle(title: "Torrents", count: torrents.jobs.count)
                    ForEach(torrents.jobs) { job in
                        TorrentRow(job: job, status: torrents.statuses[job.id]) { torrents.cancel(job) }
                            .padding(.horizontal, Layout.screenPadding)
                            .padding(.vertical, Layout.rowPadding)
                    }
                }
                if !store.active.isEmpty || !store.waiting.isEmpty {
                    SectionTitle(title: "Downloading", count: store.active.count + store.waiting.count)
                    ForEach(store.active) { active in
                        VStack(alignment: .leading, spacing: Layout.chipSpacing) {
                            CompactVideoRow(video: active.video)
                            HStack(spacing: Layout.chipSpacing) {
                                ProgressView(value: active.fraction)
                                Text("\(Int(active.fraction * 100))%")
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .padding(.horizontal, Layout.screenPadding)
                        .padding(.vertical, Layout.rowPadding)
                    }
                    ForEach(store.waiting, id: \.videoId) { video in
                        VStack(alignment: .leading, spacing: Layout.chipSpacing) {
                            CompactVideoRow(video: video)
                            Text("Waiting")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        .padding(.horizontal, Layout.screenPadding)
                        .padding(.vertical, Layout.rowPadding)
                    }
                    Button("Cancel All", systemImage: "xmark", role: .destructive) { store.cancelAll() }
                        .buttonStyle(.bordered)
                        .controlSize(.large)
                        .padding(.horizontal, Layout.screenPadding)
                        .padding(.vertical, Layout.rowPadding)
                }
                ForEach(store.items) { item in
                    VideoButton(video: item.video, isCompact: true)
                        .padding(.horizontal, Layout.screenPadding)
                        .padding(.vertical, Layout.rowPadding)
                }
            }
        }
        .detailSideHeader(url: cover, isShown: !store.items.isEmpty) { header }
        .detailBarTitle("Downloads")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .toolbar {
            Menu("More", systemImage: "ellipsis") {
                Button("Add Files…", systemImage: "folder.badge.plus") { FilePicker.shared.present() }
                Button("Download Torrent…", systemImage: "link.badge.plus") { router.torrentLink = "" }
                Button("Add to Queue", systemImage: "text.append") {
                    for video in videos { router.addToQueue(video) }
                }
                .disabled(videos.isEmpty)
                NavigationLink {
                    DownloadSettingsView()
                } label: {
                    Label("Download Settings", systemImage: "gearshape")
                }
                Button("Remove All Downloads", systemImage: "trash", role: .destructive) {
                    confirmsRemoveAll = true
                }
                .disabled(videos.isEmpty)
            }
        }
        .confirmationDialog("Remove All Downloads?", isPresented: $confirmsRemoveAll, titleVisibility: .visible) {
            Button("Remove All", role: .destructive) { store.deleteAll() }
        } message: {
            Text("This permanently deletes all saved videos from your device.")
        }
    }

    private var header: some View {
        VideoListHeader(meta: meta, title: "Downloads", cover: cover, videos: videos) { router.playAll(videos) }
    }
}
