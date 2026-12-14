import SwiftUI
import SwiftyTube

/// Woof Music's playlist page: header card over the blurred cover, then compact rows.
/// Drag a row to move it, or select several to change them together.
struct PlaylistPage: View {
    let title: String
    let playlistId: String

    @Environment(Router.self) private var router
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @State private var model = FeedModel()
    @State private var selection = VideoSelection()
    @State private var newTitle: String?
    @State private var newCover: String?
    @State private var isEditing = false
    @State private var pendingRemoval: YouTubeVideo?
    @State private var lastSave: Task<Void, Never>?
    /// Whether a move since the page loaded has kept the playlist's order.
    @State private var hasCheckedOrder = false
    /// How the rows are shown. The first choice is the playlist's own order, the only one rows can be dragged in.
    @State private var sort = LikedSort.recentlyAdded
    /// Nil once the videos are in that order.
    @State private var sortTask: Task<Void, Never>?

    private var shownTitle: String { newTitle ?? title }
    private var cover: String? { newCover ?? model.cover ?? videos.first?.thumbnailURL }
    /// It follows your likes, so it can't be edited like a playlist.
    private var isLiked: Bool { playlistId == YouTubeFeeds.likedVideosPlaylistId }

    /// YouTube gives these ids only in playlists you can edit, so an empty one gets the benefit of the doubt.
    private var isEditable: Bool {
        !isLiked && playlistId != YouTubeFeeds.watchLaterPlaylistId && model.didLoadFresh
            && (videos.isEmpty || model.playlistRows.contains { $0.extras.setVideoId != nil })
    }

    private var videos: [YouTubeVideo] { model.rowVideos }

    private var meta: String {
        guard !videos.isEmpty else { return "Playlist" }
        let total = videos.compactMap(\.durationSeconds).reduce(0, +)
        let count = "\(videos.count)\(model.hasMore ? "+" : "") \(videos.count == 1 ? "video" : "videos")"
        return total > 0 ? count + " · " + Double(total).clockText : count
    }

    var body: some View {
        list
            .toolbar { toolbarItems }
            .sheet(isPresented: $isEditing) {
                PlaylistEditSheet(playlistId: playlistId, title: shownTitle, cover: cover) { name in
                    newTitle = name
                } onCover: { url in
                    newCover = url
                    if url == nil { Task { await load() } }
                }
            }
            .confirmationDialog(
                "Remove from this playlist?",
                isPresented: Binding(get: { pendingRemoval != nil }, set: { if !$0 { pendingRemoval = nil } }),
                titleVisibility: .visible,
                presenting: pendingRemoval
            ) { video in
                Button("Remove from Playlist", role: .destructive) { remove([video.videoId]) }
            }
            .sensoryFeedback(.selection, trigger: selection.selected)
            .detailSideHeader(url: cover) { header }
            .detailBarTitle(shownTitle, pinnedTitle: selection.isActive ? "\(selection.selected.count) selected" : nil)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(.visible, for: .navigationBar)
            .tappingRefresh { await load() }
            .task {
                if model.items.isEmpty { await load() }
            }
            .onChange(of: sort) { sortVideos() }
    }

    private var list: some View {
        let rows = model.playlistRows
        return List {
            headerRow
            if !rows.isEmpty {
                sortMenu.bareListRow()
            }
            if rows.isEmpty, model.isLoading {
                LoadingRows(kind: .compact).bareListRow()
            }
            if rows.isEmpty, !model.isLoading {
                unavailableRow
            }
            ForEach(rows, id: \.video.videoId) { item in
                row(item.video, item.extras, isLast: item.video.videoId == rows.last?.video.videoId)
                    .bareListRow()
                    .moveDisabled(!canMove(item.extras))
            }
            .onMove(perform: moveRow)
            if model.items.contains(where: Self.isOther) {
                VStack(spacing: 0) {
                    FeedRows(model: model, isCompact: true, keeps: Self.isOther)
                }
                .bareListRow()
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .environment(\.defaultMinListRowHeight, 1)
        .environment(\.playlistVideos, videos)
        .scrollingBackdrop(url: cover)
    }

    @ViewBuilder
    private var headerRow: some View {
        // In landscape the header sits in its own column instead.
        if verticalSizeClass != .compact {
            header
                .padding(.bottom, Layout.chipSpacing)
                .bareListRow()
        }
    }

    @ViewBuilder
    private var unavailableRow: some View {
        ContentUnavailableView {
            if model.errorText == nil {
                Label("No Videos", systemImage: "play.rectangle")
            } else {
                PupLabel(title: "Couldn't Load", page: .error)
            }
        } description: {
            if let errorText = model.errorText { Text(errorText) }
        }
        .bareListRow()
    }

    private var toolbarItems: some ToolbarContent {
        ToolbarItemGroup(placement: .primaryAction) {
            if selection.isActive {
                SelectAllButton(selection: selection, model: model)
                VideoSelectionMenu(
                    selection: selection, model: model, isLiked: isLiked,
                    onUnlike: { unlike($0) },
                    onRemove: pickedRemoval
                )
                Button("Done") { selection.end() }
            } else {
                if !videos.isEmpty {
                    Button("Select", systemImage: "checkmark.circle") { selection.begin() }
                }
                Menu("Options", systemImage: "ellipsis") {
                    Button("Download", systemImage: "arrow.down.to.line") {
                        Task {
                            DownloadStore.shared.download(await FeedModel.allVideos(ofPlaylist: playlistId), maxHeight: router.maxHeight)
                        }
                    }
                    if isEditable {
                        Button("Edit Playlist", systemImage: "pencil") { isEditing = true }
                    }
                }
            }
        }
    }

    private func row(_ video: YouTubeVideo, _ extras: VideoExtras, isLast: Bool) -> some View {
        HStack(spacing: Layout.rowSpacing) {
            if selection.isActive {
                SelectableVideoRow(video: video, extras: extras, selection: selection)
            } else {
                VideoButton(
                    video: video, extras: extras, isCompact: true,
                    onRemove: { model.removeRows([video.videoId]) },
                    onRemoveFromPlaylist: isLiked || extras.setVideoId == nil ? nil : { pendingRemoval = video },
                    onSelect: { selection.begin(with: video) },
                    onPlay: { router.playPlaylist(video, title: shownTitle, model: model) }
                )
                // Outside the menu, so a long press here only drags.
                if canMove(extras) { ReorderGrip() }
            }
        }
        .padding(.horizontal, Layout.screenPadding)
        .padding(.vertical, Layout.rowPadding)
        // Moving another row to the end asks for the next page too.
        .task(id: isLast) {
            if isLast, let last = model.items.last { await model.loadMore(after: last) }
        }
    }

    /// Anything YouTube adds to the page besides its videos goes after them, so it can't be dragged.
    private static func isOther(_ item: FeedItem) -> Bool {
        if case .video = item { return false }
        return true
    }

    private var header: some View {
        VideoListHeader(meta: meta, title: shownTitle, cover: cover, videos: videos, showsBackdrop: false) {
            if let first = videos.first {
                router.playPlaylist(first, title: shownTitle, model: model)
            }
        }
    }

    private var sortMenu: some View {
        HStack {
            Spacer()
            if sortTask != nil {
                ProgressView()
                    .accessibilityLabel("Sorting")
            }
            Picker("Sort", selection: $sort) {
                ForEach(LikedSort.allCases) { Text(sortName($0)).tag($0) }
            }
            .pickerStyle(.menu)
        }
        .padding(.horizontal, Layout.screenPadding)
        .padding(.bottom, Layout.chipSpacing)
    }

    /// Liked Videos come newest first. Other playlists come in the order their owner gave them.
    private func sortName(_ sort: LikedSort) -> String {
        sort == .recentlyAdded && !isLiked ? "Playlist Order" : sort.rawValue
    }

    private func load() async {
        sortTask?.cancel()
        hasCheckedOrder = false
        await model.load(.browse(YouTubeFeeds.playlistBrowseId(playlistId)))
        // They arrive in YouTube's order again.
        if sort != .recentlyAdded { sortVideos() }
    }

    /// A new choice takes over from one still loading.
    private func sortVideos() {
        sortTask?.cancel()
        let picked = sort
        sortTask = Task {
            let didSort = await model.sortRows(by: picked)
            guard !Task.isCancelled else { return }
            sortTask = nil
            if !didSort {
                // They're still in this order.
                sort = .recentlyAdded
                router.actionMessage = "Some videos in this playlist didn’t load, so they can’t be sorted. Check your internet connection, then try again."
            }
        }
    }

    // MARK: Changes

    /// A move is saved next to its neighbours, so rows only move in the playlist's own order.
    private var isInOwnOrder: Bool { sort == .recentlyAdded && sortTask == nil }

    private func canMove(_ extras: VideoExtras) -> Bool {
        !isLiked && !selection.isActive && isInOwnOrder && extras.setVideoId != nil
    }

    private var moveRow: ((IndexSet, Int) -> Void)? {
        guard !isLiked, !selection.isActive, isInOwnOrder else { return nil }
        return { source, destination in
            guard let action = model.movePlaylistRow(from: source, to: destination) else { return }
            // The list already gave its own haptic when the row dropped.
            save(confirms: false) { try await saveMove(action) }
        }
    }

    /// The first move since the page loaded can change the order of the whole playlist, so it's checked.
    private func saveMove(_ action: [String: Any]) async throws {
        guard !hasCheckedOrder else { return try await PlaylistActions.edit(playlistId, [action]) }
        // Before the move, so scrolling can't add a page in the other order.
        await model.loadAll()
        try await PlaylistActions.moveKeepingOrder(playlistId, action)
        hasCheckedOrder = true
    }

    /// Removes the videos picked, when at least one of them can be.
    private var pickedRemoval: (() -> Void)? {
        let ids = selection.selected
        guard !isLiked, model.playlistRows.contains(where: { ids.contains($0.video.videoId) && $0.extras.setVideoId != nil }) else { return nil }
        return { remove(ids) }
    }

    private func remove(_ videoIds: Set<String>) {
        let removed = model.playlistRows.filter { videoIds.contains($0.video.videoId) && $0.extras.setVideoId != nil }
        let actions: [[String: Any]] = removed.compactMap { row in
            row.extras.setVideoId.map { ["action": "ACTION_REMOVE_VIDEO", "setVideoId": $0] }
        }
        guard !actions.isEmpty else { return }
        model.removeRows(Set(removed.map(\.video.videoId)))
        save { try await PlaylistActions.edit(playlistId, actions) }
    }

    private func unlike(_ videos: [YouTubeVideo]) {
        model.removeRows(Set(videos.map(\.videoId)))
        save {
            for video in videos { try await YouTubeAPI.setLike("INDIFFERENT", videoId: video.videoId) }
        }
    }

    /// The page has already changed. Edits go one at a time and in order, because a move names the row
    /// next to it. When one fails, the page goes back to what YouTube has.
    private func save(confirms: Bool = true, _ edit: @escaping () async throws -> Void) {
        let previous = lastSave
        lastSave = Task {
            await previous?.value
            do {
                try await edit()
                if confirms { UINotificationFeedbackGenerator().notificationOccurred(.success) }
            } catch {
                router.actionMessage = error.localizedDescription
                await load()
            }
        }
    }
}

/// A Twitch channel among the YouTube ones: the same row, with a LIVE sticker on the picture while it streams.
struct TwitchFollowRow: View {
    let follow: TwitchFollow

    var body: some View {
        HStack(spacing: Layout.rowSpacing) {
            Avatar(url: follow.avatar, size: Layout.avatarMedium)
                .statusSticker(
                    follow.live.flatMap { VideoStatus(video: $0.video, extras: VideoExtras()) },
                    size: 12,
                    tilt: StickerLabel.mixedTilt(for: follow.id)
                )
            VStack(alignment: .leading, spacing: Layout.cardSpacing) {
                Text(follow.name)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                Text(follow.live.map { [$0.game, "Twitch"].filter { !$0.isEmpty }.joined(separator: " · ") } ?? "Twitch")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
    }
}

/// A playlist in Library's grid, as in Woof Music: the cover with two cards stacked behind it,
/// the title on two lines and the video count.
struct PlaylistGridCell: View {
    let url: String?
    let title: String
    let subtitle: String?
    /// How far each card behind the cover peeks out, and how much narrower it is.
    private static let step: CGFloat = 4
    private static let inset: CGFloat = 12

    var body: some View {
        VStack(alignment: .leading, spacing: Layout.cardSpacing) {
            CoverImage(url: url)
                .aspectRatio(Layout.videoAspect, contentMode: .fit)
                .clipShape(.rect(cornerRadius: Layout.tileRadius, style: .continuous))
                .zoomLinkCover()
                .background {
                    ZStack {
                        RoundedRectangle(cornerRadius: Layout.tileRadius, style: .continuous)
                            .fill(Color(.systemGray4))
                            .padding(.horizontal, Self.inset * 2)
                            .offset(y: -2 * Self.step)
                        RoundedRectangle(cornerRadius: Layout.tileRadius, style: .continuous)
                            .fill(Color(.systemGray2))
                            .padding(.horizontal, Self.inset)
                            .offset(y: -Self.step)
                    }
                    .accessibilityHidden(true)
                }
                .padding(.top, Self.step * 2)
            Text(title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.primary)
                .lineLimit(2)
                .multilineTextAlignment(.leading)
            if let subtitle, !subtitle.isEmpty {
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(.rect)
    }
}
