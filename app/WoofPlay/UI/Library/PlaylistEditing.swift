import ImageIO
import PhotosUI
import SwiftUI
import SwiftyTube

// MARK: Bulk editing

/// Woof Music's multi-select, for a playlist's videos.
@MainActor
@Observable
final class VideoSelection {
    private(set) var isActive = false
    private(set) var selected: Set<String> = []
    /// Where each row on screen is, read only while dragging down the checkmarks.
    @ObservationIgnored var rowFrames: [String: CGRect] = [:]
    /// While dragging: true selects the rows passed, false deselects them.
    @ObservationIgnored private var dragSelects: Bool?

    func begin(with video: YouTubeVideo? = nil) {
        selected = video.map { [$0.videoId] } ?? []
        isActive = true
    }

    func end() {
        isActive = false
        selected = []
    }

    func toggle(_ videoId: String) {
        if selected.remove(videoId) == nil { selected.insert(videoId) }
    }

    func picked(from videos: [YouTubeVideo]) -> [YouTubeVideo] {
        videos.filter { selected.contains($0.videoId) }
    }

    func allSelected(in videos: [YouTubeVideo]) -> Bool {
        !videos.isEmpty && videos.allSatisfy { selected.contains($0.videoId) }
    }

    func toggleAll(in videos: [YouTubeVideo]) {
        selected = allSelected(in: videos) ? [] : Set(videos.map(\.videoId))
    }

    func drag(atY y: CGFloat) {
        guard let id = rowFrames.first(where: { $0.value.minY <= y && y < $0.value.maxY })?.key else { return }
        let selects = dragSelects ?? !selected.contains(id)
        dragSelects = selects
        if selects { selected.insert(id) } else { selected.remove(id) }
    }

    func endDrag() { dragSelects = nil }
}

/// A row while selecting. A tap anywhere picks it, and a drag down the checkmarks picks every row it crosses.
struct SelectableVideoRow: View {
    let video: YouTubeVideo
    let extras: VideoExtras
    let selection: VideoSelection

    private static let checkmarkSize: CGFloat = 44

    var body: some View {
        let isSelected = selection.selected.contains(video.videoId)
        Button {
            selection.toggle(video.videoId)
        } label: {
            HStack(spacing: 0) {
                CompactVideoRow(video: video, extras: extras)
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(isSelected ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                    .contentTransition(.symbolEffect(.replace))
                    .glyphMotion(isSelected ? .pop : .deflate, trigger: isSelected)
                    .frame(width: Self.checkmarkSize, height: Self.checkmarkSize)
                    .accessibilityHidden(true)
            }
            .contentShape(.rect)
        }
        .buttonStyle(ZoomPressStyle(scale: 0.98))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .background {
            if isSelected {
                RoundedRectangle(cornerRadius: Layout.tileRadius, style: .continuous)
                    .fill(.tint)
                    .opacity(0.12)
                    .padding(-Layout.cardSpacing)
            }
        }
        .overlay(alignment: .trailing) {
            Color.clear
                .frame(width: Self.checkmarkSize)
                .contentShape(.rect)
                .gesture(
                    DragGesture(minimumDistance: 0, coordinateSpace: .global)
                        .onChanged { selection.drag(atY: $0.location.y) }
                        .onEnded { _ in selection.endDrag() }
                )
        }
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { selection.rowFrames[video.videoId] = $0 }
        // The list reuses its rows, so one scrolled away would keep its old place.
        .onDisappear { selection.rowFrames[video.videoId] = nil }
    }
}

struct SelectAllButton: View {
    let selection: VideoSelection
    let model: FeedModel
    @State private var isLoading = false

    var body: some View {
        let all = selection.allSelected(in: model.rowVideos)
        Button(all ? "Deselect All" : "Select All", systemImage: all ? "checklist.unchecked" : "checklist.checked") {
            toggle(all)
        }
        .disabled(isLoading)
    }

    /// A long playlist arrives in pages, and "all" means every one of them.
    private func toggle(_ all: Bool) {
        guard !all, model.hasMore else {
            selection.toggleAll(in: model.rowVideos)
            return
        }
        isLoading = true
        Task {
            await model.loadAll()
            isLoading = false
            if selection.isActive { selection.toggleAll(in: model.rowVideos) }
        }
    }
}

/// What can be done to the videos picked.
struct VideoSelectionMenu: View {
    let selection: VideoSelection
    let model: FeedModel
    /// Liked Videos, where Like becomes Unlike.
    let isLiked: Bool
    let onUnlike: ([YouTubeVideo]) -> Void
    /// Nil when none of the videos picked can be taken out of this playlist.
    let onRemove: (() -> Void)?
    @Environment(Router.self) private var router
    @State private var showsPlaylists = false
    @State private var confirmsRemoval = false
    @State private var confirmsDownloadRemoval = false

    var body: some View {
        let videos = selection.picked(from: model.rowVideos)
        Menu("Actions for \(videos.count) selected", systemImage: "ellipsis.circle") {
            actions(for: videos)
        }
        .disabled(videos.isEmpty)
        .sheet(isPresented: $showsPlaylists, onDismiss: { selection.end() }) {
            PlaylistPickerSheet(videos: videos)
        }
        .confirmationDialog(
            "Remove \(Self.count(videos)) from this playlist?",
            isPresented: $confirmsRemoval, titleVisibility: .visible
        ) {
            Button("Remove from Playlist", role: .destructive) {
                onRemove?()
                selection.end()
            }
        }
        .confirmationDialog(
            "Delete \(Self.count(Self.downloads(of: videos).map(\.video))) from Downloads?",
            isPresented: $confirmsDownloadRemoval, titleVisibility: .visible
        ) {
            Button("Delete Downloads", role: .destructive) {
                for item in Self.downloads(of: videos) { DownloadStore.shared.delete(item) }
                selection.end()
            }
        }
    }

    @ViewBuilder
    private func actions(for videos: [YouTubeVideo]) -> some View {
        // The player's queue has no Shorts.
        playSections(videos.filter { !$0.isShort })
        likeSection(videos)
        downloadSection(videos)
        removeSection(videos)
    }

    @ViewBuilder
    private func playSections(_ playable: [YouTubeVideo]) -> some View {
        if !playable.isEmpty {
            Section {
                Button("Play", systemImage: "play.fill") {
                    router.playAll(playable)
                    selection.end()
                }
                Button("Shuffle", systemImage: "shuffle") {
                    router.playAll(playable, shuffled: true)
                    selection.end()
                }
            }
            Section {
                Button("Play Next", systemImage: "text.insert") {
                    router.playNext(playable)
                    finish()
                }
                Button("Add to Queue", systemImage: "text.append") {
                    for video in playable { router.addToQueue(video) }
                    finish()
                }
            }
        }
    }

    private func likeSection(_ videos: [YouTubeVideo]) -> some View {
        Section {
            if isLiked {
                Button("Unlike", systemImage: "hand.thumbsup.slash") {
                    onUnlike(videos)
                    selection.end()
                }
            } else {
                Button("Like", systemImage: "hand.thumbsup") {
                    router.run {
                        for video in videos { try await YouTubeAPI.setLike("LIKE", videoId: video.videoId) }
                    }
                    selection.end()
                }
            }
            Button("Add to Playlist…", systemImage: "text.badge.plus") { showsPlaylists = true }
        }
    }

    @ViewBuilder
    private func downloadSection(_ videos: [YouTubeVideo]) -> some View {
        let store = DownloadStore.shared
        let toDownload = videos.filter { !store.isDownloaded($0.videoId) && !store.isQueued($0.videoId) }
        if !toDownload.isEmpty {
            Section {
                Button("Download", systemImage: "arrow.down.to.line") {
                    store.download(toDownload, maxHeight: router.maxHeight)
                    finish()
                }
            }
        }
    }

    @ViewBuilder
    private func removeSection(_ videos: [YouTubeVideo]) -> some View {
        let hasDownloads = !Self.downloads(of: videos).isEmpty
        if onRemove != nil || hasDownloads {
            Section {
                Menu("Remove from…", systemImage: "minus.circle") {
                    if onRemove != nil {
                        Button("from Playlist", systemImage: "play.square.stack", role: .destructive) { confirmsRemoval = true }
                    }
                    if hasDownloads {
                        Button("from Downloads", systemImage: "arrow.down.to.line", role: .destructive) { confirmsDownloadRemoval = true }
                    }
                }
            }
        }
    }

    /// For what starts at once. The others confirm themselves when YouTube answers.
    private func finish() {
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        selection.end()
    }

    private static func downloads(of videos: [YouTubeVideo]) -> [DownloadStore.Item] {
        let ids = Set(videos.map(\.videoId))
        return DownloadStore.shared.items.filter { ids.contains($0.id) }
    }

    private static func count(_ videos: [YouTubeVideo]) -> String {
        videos.count == 1 ? "1 video" : "\(videos.count) videos"
    }
}

// MARK: Edit Playlist

/// Woof Music's Edit Playlist: the cover and the name, like the playlist page's header, saved together with Done.
struct PlaylistEditSheet: View {
    let playlistId: String
    let title: String
    let cover: String?
    let onRename: (String) -> Void
    /// Gets the new cover's address, or nil when YouTube doesn't give it.
    let onCover: (String?) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var image: UIImage?
    @State private var pickedItem: PhotosPickerItem?
    @State private var pendingCrop: PendingCrop?
    @State private var isEditingName = false
    @FocusState private var isNameFocused: Bool
    @State private var isSaving = false
    @State private var errorText: String?

    private struct PendingCrop: Identifiable {
        let id = UUID()
        let image: UIImage
    }

    init(playlistId: String, title: String, cover: String?, onRename: @escaping (String) -> Void, onCover: @escaping (String?) -> Void) {
        self.playlistId = playlistId
        self.title = title
        self.cover = cover
        self.onRename = onRename
        self.onCover = onCover
        _name = State(initialValue: title)
    }

    private var trimmedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Layout.sectionGap) {
                    header
                    if let errorText {
                        Label(errorText, systemImage: "exclamationmark.circle")
                            .font(.subheadline)
                            .foregroundStyle(.red)
                            .padding(.horizontal, Layout.screenPadding)
                    }
                }
                .padding(.vertical, Layout.screenPadding)
            }
            .scrollBounceBehavior(.basedOnSize)
            .background(alignment: .top) { backdrop }
            .navigationTitle("Edit Playlist")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                        .disabled(isSaving)
                }
                ToolbarItem(placement: .confirmationAction) {
                    if isSaving {
                        ProgressView()
                    } else {
                        Button("Done", action: save)
                            .disabled(trimmedName.isEmpty)
                    }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .interactiveDismissDisabled(isSaving)
        .onChange(of: pickedItem) { _, item in
            if let item { load(item) }
        }
        .sheet(item: $pendingCrop) { crop in
            CoverCropSheet(source: crop.image) { image = $0 }
        }
    }

    private var header: some View {
        HStack(alignment: .top, spacing: Layout.menuRowSpacing) {
            coverView
                .frame(width: Layout.artLarge, height: Layout.artLarge)
                .clipShape(.rect(cornerRadius: Layout.cardRadius, style: .continuous))
                .shadow(color: .black.opacity(0.18), radius: 8, y: 3)
            VStack(alignment: .leading, spacing: 3) {
                Text("Name")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                nameField
                Spacer(minLength: 8)
                HStack(spacing: 10) {
                    Spacer(minLength: 0)
                    PhotosPicker(selection: $pickedItem, matching: .images) {
                        HeaderRoundIcon(systemImage: "photo")
                    }
                    .accessibilityLabel("Change Cover")
                    // Only undoes a photo just picked: there's no known way to remove a saved cover.
                    if image != nil {
                        Button { image = nil } label: {
                            HeaderRoundIcon(systemImage: "trash")
                        }
                        .accessibilityLabel("Remove New Cover")
                    }
                }
                .buttonStyle(GlassPressStyle())
            }
            .frame(maxWidth: .infinity, minHeight: Layout.artLarge, alignment: .leading)
        }
        .padding(.horizontal, Layout.screenPadding)
        .disabled(isSaving)
    }

    /// Text with a pencil after it. A tap turns it into a field, and a long name is cut short so the pencil still shows.
    private var nameField: some View {
        HStack(spacing: Layout.rowPadding) {
            if isEditingName {
                TextField("Playlist Name", text: $name)
                    .focused($isNameFocused)
                    .submitLabel(.done)
                    .onSubmit { isEditingName = false }
                    // The field only exists after the tap.
                    .onAppear { isNameFocused = true }
                    .onChange(of: isNameFocused) { _, isFocused in
                        if !isFocused { isEditingName = false }
                    }
            } else {
                Button { isEditingName = true } label: {
                    HStack(spacing: Layout.rowPadding) {
                        Text(trimmedName.isEmpty ? "Playlist Name" : name)
                            .foregroundStyle(trimmedName.isEmpty ? Color.secondary : Color.primary)
                            .lineLimit(1)
                        pencil
                        Spacer(minLength: 0)
                    }
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityHint("Renames the playlist")
            }
            if isEditingName { pencil }
        }
        .font(.title3.weight(.bold))
        .frame(minHeight: 44)
    }

    private var pencil: some View {
        Image(systemName: "pencil")
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.secondary)
            .layoutPriority(1)
            .accessibilityHidden(true)
    }

    @ViewBuilder
    private var coverView: some View {
        if let image {
            Image(uiImage: image)
                .resizable()
                .scaledToFill()
        } else {
            CoverImage(url: cover)
        }
    }

    /// A picked photo has no address yet, so it gets the same blur by hand.
    @ViewBuilder
    private var backdrop: some View {
        if let image {
            Color.clear
                .overlay { Image(uiImage: image).resizable().scaledToFill() }
                .clipped()
                .blur(radius: 40, opaque: true)
                .opacity(0.7)
                .ignoresSafeArea()
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        } else {
            BlurredArtworkBackdrop(url: cover)
        }
    }

    private func load(_ item: PhotosPickerItem) {
        errorText = nil
        Task {
            let data = try? await item.loadTransferable(type: Data.self)
            let picked = await offMain { data.flatMap { PlaylistCover.decode($0) } }
            pickedItem = nil
            if let picked {
                pendingCrop = PendingCrop(image: picked)
            } else {
                errorText = "This photo can't be used. Try a different one."
            }
        }
    }

    private func save() {
        isSaving = true
        errorText = nil
        Task {
            defer { isSaving = false }
            do {
                // Each part is reported once it's saved, so a cover that fails doesn't hide the new name.
                if trimmedName != title {
                    let newName = trimmedName
                    try await PlaylistActions.edit(playlistId, [["action": "ACTION_SET_PLAYLIST_NAME", "playlistName": newName]])
                    onRename(newName)
                }
                if let image {
                    guard let jpeg = PlaylistCover.jpeg(image) else {
                        throw YouTubeAPIError(errorDescription: "This photo can't be used. Try a different one.")
                    }
                    onCover(try await YouTubeAPI.setPlaylistCover(jpeg, of: playlistId))
                }
                dismiss()
            } catch {
                FileLog.shared.append("playlist", "ERROR", error.localizedDescription)
                errorText = error.localizedDescription
            }
        }
    }
}

private enum PlaylistCover {
    /// Photos are decoded with their long side this size, which leaves the short one above `side` in common shapes.
    private static let decodedSize = 2048
    /// What's sent to YouTube, which serves covers smaller than this.
    private static let side: CGFloat = 1024

    /// Decodes a photo already shrunk. Meant to run off the main thread.
    static func decode(_ data: Data) -> UIImage? {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: decodedSize,
        ]
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        return UIImage(cgImage: image)
    }

    /// The photo is already cropped to a square.
    static func jpeg(_ image: UIImage) -> Data? {
        let length = min(Self.side, image.size.width * image.scale)
        guard length > 0 else { return nil }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let size = CGSize(width: length, height: length)
        return UIGraphicsImageRenderer(size: size, format: format)
            .image { _ in image.draw(in: CGRect(origin: .zero, size: size)) }
            .jpegData(compressionQuality: 0.85)
    }
}

/// Woof Music's square crop: drag and pinch the photo under the window, flip it, or turn it a quarter.
private struct CoverCropSheet: View {
    let source: UIImage
    let onDone: (UIImage) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var shown: UIImage
    @State private var turns = 0
    @State private var isMirrored = false
    @State private var zoom: CGFloat = 1
    @State private var zoomStart: CGFloat = 1
    @State private var offset = CGSize.zero
    @State private var offsetStart = CGSize.zero
    @State private var side: CGFloat = 300

    private static let maxZoom: CGFloat = 5
    private static let maxSide: CGFloat = 360
    /// The title bar, the buttons and the gaps, so the window also fits a phone on its side.
    private static let heightForButtons: CGFloat = 100

    init(source: UIImage, onDone: @escaping (UIImage) -> Void) {
        self.source = source
        self.onDone = onDone
        _shown = State(initialValue: source)
    }

    /// The photo's size when it just fills the window, times the zoom.
    private var displaySize: CGSize {
        let fill = side / max(1, min(shown.size.width, shown.size.height))
        return CGSize(width: shown.size.width * fill * zoom, height: shown.size.height * fill * zoom)
    }

    private func clamped(_ value: CGSize) -> CGSize {
        let maxX = max(0, (displaySize.width - side) / 2)
        let maxY = max(0, (displaySize.height - side) / 2)
        return CGSize(width: min(max(value.width, -maxX), maxX), height: min(max(value.height, -maxY), maxY))
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: Layout.sectionGap) {
                Spacer(minLength: 0)
                Image(uiImage: shown)
                    .resizable()
                    .frame(width: displaySize.width, height: displaySize.height)
                    .offset(offset)
                    .frame(width: side, height: side)
                    .clipShape(.rect(cornerRadius: Layout.tileRadius, style: .continuous))
                    .contentShape(.rect)
                    .gesture(
                        DragGesture()
                            .onChanged {
                                offset = clamped(CGSize(width: offsetStart.width + $0.translation.width, height: offsetStart.height + $0.translation.height))
                            }
                            .onEnded { _ in offsetStart = offset }
                    )
                    .simultaneousGesture(
                        MagnifyGesture()
                            .onChanged {
                                zoom = min(max(zoomStart * $0.magnification, 1), Self.maxZoom)
                                offset = clamped(offset)
                            }
                            .onEnded { _ in
                                zoomStart = zoom
                                offsetStart = offset
                            }
                    )
                    .accessibilityLabel("Cover preview")
                HStack(spacing: Layout.screenPadding) {
                    Button {
                        isMirrored.toggle()
                        reload()
                    } label: {
                        HeaderRoundIcon(systemImage: "arrow.left.and.right.righttriangle.left.righttriangle.right")
                    }
                    .accessibilityLabel("Flip")
                    Button {
                        turns += 1
                        reload()
                    } label: {
                        HeaderRoundIcon(systemImage: "rotate.right")
                    }
                    .accessibilityLabel("Rotate")
                }
                .buttonStyle(GlassPressStyle())
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .onGeometryChange(for: CGSize.self) { $0.size } action: { size in
                let newSide = max(1, min(size.width - Layout.screenPadding * 2, size.height - Self.heightForButtons, Self.maxSide))
                // The drag is in points of the window, so it grows or shrinks with it.
                let change = newSide / side
                offset = CGSize(width: offset.width * change, height: offset.height * change)
                offsetStart = offset
                side = newSide
            }
            .navigationTitle("Crop Cover")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        if let cropped = crop() { onDone(cropped) }
                        dismiss()
                    }
                }
            }
        }
        .presentationDetents([.large])
        .interactiveDismissDisabled()
    }

    /// Redraws the photo for the new flip or turn, and puts the window back in the middle.
    private func reload() {
        shown = Self.oriented(source, turns: turns, isMirrored: isMirrored)
        zoom = 1
        zoomStart = 1
        offset = .zero
        offsetStart = .zero
    }

    /// The photo turned that many quarters clockwise, then flipped left to right.
    private static func oriented(_ image: UIImage, turns: Int, isMirrored: Bool) -> UIImage {
        let quarter = turns % 4
        let size = image.size
        let turnedSize = quarter % 2 == 1 ? CGSize(width: size.height, height: size.width) : size
        let format = UIGraphicsImageRendererFormat()
        format.scale = image.scale
        return UIGraphicsImageRenderer(size: turnedSize, format: format).image { renderer in
            let context = renderer.cgContext
            context.translateBy(x: turnedSize.width / 2, y: turnedSize.height / 2)
            if isMirrored { context.scaleBy(x: -1, y: 1) }
            context.rotate(by: CGFloat(quarter) * .pi / 2)
            image.draw(in: CGRect(x: -size.width / 2, y: -size.height / 2, width: size.width, height: size.height))
        }
    }

    /// What's inside the window, cut from the photo at its full size.
    private func crop() -> UIImage? {
        guard let image = shown.cgImage, displaySize.width > 0 else { return nil }
        let factor = CGFloat(image.width) / displaySize.width
        let window = CGRect(
            x: ((displaySize.width - side) / 2 - offset.width) * factor,
            y: ((displaySize.height - side) / 2 - offset.height) * factor,
            width: side * factor,
            height: side * factor
        )
        let rect = window.integral.intersection(CGRect(x: 0, y: 0, width: image.width, height: image.height))
        guard !rect.isEmpty, let cropped = image.cropping(to: rect) else { return nil }
        return UIImage(cgImage: cropped)
    }
}
