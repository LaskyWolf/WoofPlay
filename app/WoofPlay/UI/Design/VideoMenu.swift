import SwiftUI
import SwiftyTube

extension View {
    /// The long press menu. Same layout as Woof Music: actions row, queue, then the rest.
    /// `background` is what's behind the view; nil is for a view that fills its own shape.
    func videoMenu(_ video: YouTubeVideo, feedback: [FeedbackAction] = [], collaborators: [Collaborator] = [], background: AnyShapeStyle? = AnyShapeStyle(Color(.systemBackground)), onRemove: (() -> Void)? = nil, onRemoveFromPlaylist: (() -> Void)? = nil, onSelect: (() -> Void)? = nil) -> some View {
        VideoMenuHost(content: self, video: video, feedback: feedback, collaborators: collaborators, background: background, onRemove: onRemove, onRemoveFromPlaylist: onRemoveFromPlaylist, onSelect: onSelect)
    }

    /// A long press lifts only what the view draws, so text would float over the blur. This
    /// background matches what's behind the view, so it only shows once the view is lifted.
    /// The margin goes back after the menu, so the layout doesn't change.
    @ViewBuilder
    func liftedMenu<Items: View>(background: AnyShapeStyle? = AnyShapeStyle(Color(.systemBackground)), @ViewBuilder items: () -> Items) -> some View {
        if let background {
            let shape = RoundedRectangle(cornerRadius: Layout.tileRadius, style: .continuous)
            padding(Layout.rowPadding)
                .background(background, in: shape)
                .contentShape(.contextMenuPreview, shape)
                .contextMenu(menuItems: items)
                .padding(-Layout.rowPadding)
        } else {
            contextMenu(menuItems: items)
        }
    }
}

/// A view that holds the row rather than a modifier, whose content is a placeholder
/// that draws nothing in the lifted copy.
private struct VideoMenuHost<Content: View>: View {
    let content: Content
    let video: YouTubeVideo
    let feedback: [FeedbackAction]
    let collaborators: [Collaborator]
    let background: AnyShapeStyle?
    let onRemove: (() -> Void)?
    let onRemoveFromPlaylist: (() -> Void)?
    let onSelect: (() -> Void)?
    @Environment(Router.self) private var router
    @EnvironmentObject private var settings: AppSettings
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.rowsOverBlur) private var rowsOverBlur
    @State private var showsPlaylists = false
    @State private var size = CGSize.zero

    var body: some View {
        menu
            .sheet(isPresented: $showsPlaylists) {
                PlaylistPickerSheet(videos: [video])
            }
    }

    private var items: some View {
        VideoMenuItems(video: video, feedback: feedback, collaborators: collaborators, onRemove: onRemove, onRemoveFromPlaylist: onRemoveFromPlaylist, onSelect: onSelect, router: router, showsPlaylists: $showsPlaylists)
    }

    /// Over a blurred cover a backing would show at rest, so only the lifted copy gets one.
    @ViewBuilder
    private var menu: some View {
        if rowsOverBlur, let background {
            content
                .onGeometryChange(for: CGSize.self) { $0.size } action: { size = $0 }
                .contextMenu {
                    items
                } preview: {
                    content
                        .frame(width: size.width, height: size.height)
                        .padding(Layout.rowPadding)
                        .background(background, in: RoundedRectangle(cornerRadius: Layout.tileRadius, style: .continuous))
                        // The copy is drawn outside the page, so it needs the page's surroundings.
                        .environment(router)
                        .environmentObject(settings)
                        .tint(settings.accentColor)
                        .environment(\.colorScheme, colorScheme)
                        // The page grows out of the row itself, not this copy.
                        .environment(\.videoZoomSpace, nil)
                }
        } else {
            content.liftedMenu(background: background) { items }
        }
    }
}

extension EnvironmentValues {
    /// The playlist a row belongs to, for downloading its neighbours.
    @Entry var playlistVideos: [YouTubeVideo] = []
    /// Rows on a blurred cover rather than the plain page, where a backing of the page's colour would show at rest.
    @Entry var rowsOverBlur = false
}

struct VideoMenuItems: View {
    let video: YouTubeVideo
    var feedback: [FeedbackAction] = []
    var collaborators: [Collaborator] = []
    var onRemove: (() -> Void)?
    var onRemoveFromPlaylist: (() -> Void)?
    /// Starts picking several videos.
    var onSelect: (() -> Void)?
    let router: Router
    @Binding var showsPlaylists: Bool
    @Environment(\.playlistVideos) private var playlistVideos
    @AppStorage(DeArrow.enabledKey) private var isDeArrowOn = false

    var body: some View {
        ControlGroup {
            Button("Like", systemImage: "hand.thumbsup") {
                router.run { _ = try await InnerTubeClient.woofplay.like(videoId: video.videoId) }
            }
            Button("Add to Playlist", systemImage: "text.badge.plus") { showsPlaylists = true }
            if let url = URL(string: "https://www.youtube.com/watch?v=\(video.videoId)") {
                ShareLink(item: url) {
                    Label("Share", systemImage: "square.and.arrow.up")
                }
            }
        }
        .controlGroupStyle(.compactMenu)

        Section {
            queueButtons
        }

        coverSection

        Section {
            if !video.isShort {
                let isPinned = QuickPins.shared.isPinned(video.videoId)
                Button(isPinned ? "Unpin from Quick Picks" : "Pin to Quick Picks", systemImage: isPinned ? "pin.slash" : "pin") {
                    withAnimation(.smooth) { QuickPins.shared.toggle(video) }
                }
            }
            Button("Save to Watch Later", systemImage: "clock") {
                router.run {
                    try await PlaylistActions.add(video.videoId, to: YouTubeFeeds.watchLaterPlaylistId)
                    // The menu is gone by now, so there is no view to carry the feedback.
                    await MainActor.run { UINotificationFeedbackGenerator().notificationOccurred(.success) }
                }
            }
            downloadButton
            if let onSelect {
                Button("Select", systemImage: "checkmark.circle", action: onSelect)
            }
            if let onRemoveFromPlaylist {
                Button("Remove from Playlist", systemImage: "minus.circle", role: .destructive, action: onRemoveFromPlaylist)
            }
            feedbackMenu
            goToMenu
        }
    }

    @ViewBuilder
    private var queueButtons: some View {
        if !video.isShort {
            Button("Play Next", systemImage: "text.insert") { router.playNext(video) }
            Button("Add to Queue", systemImage: "text.append") { router.addToQueue(video) }
            if WatchTogether.shared.isGuest {
                Button("Suggest to Room", systemImage: "person.2.wave.2") { WatchTogether.shared.suggest(video) }
            }
        }
    }

    @ViewBuilder
    private var coverSection: some View {
        if isDeArrowOn, !OriginalCovers.shared.isMissing(video.videoId), DeArrow.cached(video.videoId)?.usesOwnCover != true {
            Section {
                Button(OriginalCovers.shared.isChosen(video.videoId) ? "Show Community Cover" : "Show Original Cover", systemImage: "photo") {
                    OriginalCovers.shared.toggle(video.videoId)
                }
            }
        }
    }

    @ViewBuilder
    private var downloadButton: some View {
        if let item = DownloadStore.shared.items.first(where: { $0.id == video.videoId }) {
            Button("Delete Download", systemImage: "trash", role: .destructive) {
                DownloadStore.shared.delete(item)
            }
        } else {
            Button("Download", systemImage: "arrow.down.to.line") {
                router.run { try await DownloadStore.shared.download(video, from: playlistVideos, maxHeight: router.maxHeight) }
            }
        }
    }

    @ViewBuilder
    private var feedbackMenu: some View {
        if !feedback.isEmpty {
            Menu("More", systemImage: "ellipsis.circle") {
                ForEach(feedback, id: \.token) { action in
                    Button(action.title) {
                        onRemove?()
                        router.run {
                            _ = try await YouTubeAPI.post("feedback", body: ["feedbackTokens": [action.token]])
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var goToMenu: some View {
        if collaborators.count > 1 {
            Menu("Go To", systemImage: "arrow.forward.circle") {
                ForEach(collaborators) { creator in
                    Button(creator.name, systemImage: "person.crop.circle") {
                        router.openChannel(creator.channelId)
                    }
                }
            }
        } else if let channelId = video.channelId {
            Menu("Go To", systemImage: "arrow.forward.circle") {
                Button(video.channelTitle ?? "Channel", systemImage: "person.crop.circle") {
                    router.openChannel(channelId)
                }
            }
        }
    }
}

struct PlaylistOption: Identifiable {
    let id: String
    let title: String
    var thumbnail: String?
    var count: String?
    /// Whether it has every one of the videos.
    var containsVideo: Bool
    /// Whether some of the videos could already be in it, so adding has to check each one first.
    var mayHaveSome = false
}

enum PlaylistActions {
    static func add(_ videoId: String, to playlistId: String) async throws {
        _ = try await InnerTubeClient.woofplay.editPlaylist(
            playlistId: playlistId,
            actions: [["action": "ACTION_ADD_VIDEO", "addedVideoId": videoId]]
        )
    }

    static func remove(_ videoId: String, from playlistId: String) async throws {
        _ = try await InnerTubeClient.woofplay.editPlaylist(
            playlistId: playlistId,
            actions: [["action": "ACTION_REMOVE_VIDEO_BY_VIDEO_ID", "removedVideoId": videoId]]
        )
    }

    /// YouTube can refuse an edit and still answer normally, so this checks what it says.
    static func edit(_ playlistId: String, _ actions: [[String: Any]]) async throws {
        let json = try await InnerTubeClient.woofplay.editPlaylist(
            playlistId: playlistId.hasPrefix("VL") ? String(playlistId.dropFirst(2)) : playlistId,
            actions: actions
        )
        if json["status"] as? String == "STATUS_FAILED" {
            throw YouTubeAPIError(errorDescription: "YouTube didn't save this change to the playlist.")
        }
    }

    /// YouTube's action for the row now at `index`, placed next to the one above it, or below it at the top.
    /// Nil when YouTube gave no id for the row or its neighbours.
    static func moveAction(for index: Int, in setVideoIds: [String?]) -> [String: Any]? {
        guard let id = setVideoIds[index] else { return nil }
        if index > 0, let above = setVideoIds[index - 1] {
            return ["action": "ACTION_MOVE_VIDEO_AFTER", "setVideoId": id, "movedSetVideoIdPredecessor": above]
        }
        if index + 1 < setVideoIds.count, let below = setVideoIds[index + 1] {
            return ["action": "ACTION_MOVE_VIDEO_BEFORE", "setVideoId": id, "movedSetVideoIdSuccessor": below]
        }
        return nil
    }

    /// The rows after a move from `moveAction`. Nil when one it names isn't there.
    static func moving(_ action: [String: Any], in rowIds: [String]) -> [String]? {
        let above = action["movedSetVideoIdPredecessor"] as? String
        guard let id = action["setVideoId"] as? String,
              let neighbour = above ?? action["movedSetVideoIdSuccessor"] as? String,
              rowIds.contains(id) else { return nil }
        var rows = rowIds.filter { $0 != id }
        guard let index = rows.firstIndex(of: neighbour) else { return nil }
        rows.insert(id, at: above == nil ? index : index + 1)
        return rows
    }

    /// The moves that put `saved` in the `wanted` order. Empty when it already is, even if rows were added
    /// or removed elsewhere. Nil when it isn't and their rows differ, because a row left out would end up
    /// in the wrong place.
    static func repairs(of saved: [String], toMatch wanted: [String]) -> [[String: Any]]? {
        let savedIds = Set(saved)
        let wantedIds = Set(wanted)
        let shared = wanted.filter { savedIds.contains($0) }
        if !shared.isEmpty, shared.count == min(saved.count, wanted.count),
           shared == saved.filter({ wantedIds.contains($0) }) {
            return []
        }
        guard savedIds == wantedIds else { return nil }
        return zip(wanted, wanted.dropFirst()).map { above, id -> [String: Any] in
            ["action": "ACTION_MOVE_VIDEO_AFTER", "setVideoId": id, "movedSetVideoIdPredecessor": above]
        }
    }

    /// Makes a move and keeps every other row where it was. YouTube can show a playlist in a sorted order
    /// and make the move in another one, which then replaces the order it was showing.
    // ponytail: reads the whole playlist twice, and a repair is one request with a move for almost every row.
    // YouTube's limit on moves per request isn't known, so split the repair if long playlists fail.
    // Closing the app between the move and the repair leaves YouTube's other order.
    static func moveKeepingOrder(_ playlistId: String, _ action: [String: Any]) async throws {
        guard let wanted = moving(action, in: try await rowIds(of: playlistId)) else {
            throw YouTubeAPIError(errorDescription: "This playlist has changed, so your move wasn't saved. Try again.")
        }
        try await edit(playlistId, [action])
        // The move is saved from here on, so a failure can't say that it wasn't.
        do {
            if let moves = repairs(of: try await rowIds(of: playlistId), toMatch: wanted) {
                if !moves.isEmpty { try await edit(playlistId, moves) }
                return
            }
        } catch {}
        throw YouTubeAPIError(errorDescription: "Your move was saved, but the other videos may be in a different order. Check the playlist.")
    }

    /// Every row's id, from every page.
    private static func rowIds(of playlistId: String) async throws -> [String] {
        var ids: [String] = []
        var seen = Set<String>()
        var source: FeedSource? = FeedSource.browse(YouTubeFeeds.playlistBrowseId(playlistId))
        while let current = source {
            let json = try await current.fetch()
            let (page, token) = await offMain { (FeedParser.playlistRowIds(in: json), FeedParser.continuation(in: json)) }
            let added = page.filter { seen.insert($0).inserted }
            ids += added
            // A page with no new rows isn't part of the playlist, such as YouTube's suggestions.
            source = added.isEmpty ? nil : token.map { FeedSource.continuation($0) }
        }
        return ids
    }

    static func selfCheck() {
        assert(moveAction(for: 2, in: ["a", "b", "c"])?["movedSetVideoIdPredecessor"] as? String == "b")
        assert(moveAction(for: 0, in: ["a", "b", "c"])?["movedSetVideoIdSuccessor"] as? String == "b")
        assert(moveAction(for: 1, in: [nil, "b", "c"])?["movedSetVideoIdSuccessor"] as? String == "c")
        assert(moveAction(for: 0, in: [nil, "b"]) == nil)
        assert(moveAction(for: 0, in: ["a"]) == nil)

        func moved(_ index: Int, in after: [String], from before: [String]) -> [String]? {
            moveAction(for: index, in: after).flatMap { moving($0, in: before) }
        }
        assert(moved(2, in: ["b", "c", "a"], from: ["a", "b", "c"]) == ["b", "c", "a"])
        assert(moved(0, in: ["c", "a", "b"], from: ["a", "b", "c"]) == ["c", "a", "b"])
        // Only the first two rows are on the page.
        assert(moved(1, in: ["b", "a"], from: ["a", "b", "c"]) == ["b", "a", "c"])
        assert(moved(1, in: ["b", "a"], from: ["a", "c"]) == nil)
        assert(moved(1, in: ["b", "a"], from: ["b", "c"]) == nil)

        assert(repairs(of: ["a", "b", "c"], toMatch: ["a", "b", "c"])?.isEmpty == true)
        assert(repairs(of: ["a", "x", "b"], toMatch: ["a", "b"])?.isEmpty == true)
        assert(repairs(of: ["a", "c"], toMatch: ["a", "b", "c"])?.isEmpty == true)
        assert(repairs(of: ["b", "a", "x"], toMatch: ["a", "b"]) == nil)
        assert(repairs(of: ["x", "y"], toMatch: ["a", "b"]) == nil)
        assert(repairs(of: [], toMatch: ["a", "b"]) == nil)
        let wanted = ["c", "b", "a"]
        let repaired = repairs(of: ["a", "b", "c"], toMatch: wanted)?
            .reduce(["a", "b", "c"]) { rows, action in moving(action, in: rows) ?? [] }
        assert(repaired == wanted)
    }

    /// Your playlists, and whether each one has all these videos.
    static func options(for videoIds: [String]) async -> [PlaylistOption] {
        guard let json = try? await YouTubeAPI.post("playlist/get_add_to_playlist", body: ["videoIds": videoIds, "excludeWatchLater": true]),
              let rows = JSON.first("playlists", in: json) as? [[String: Any]] else { return [] }
        return rows.compactMap { row in
            guard let option = row["playlistAddToOptionRenderer"] as? [String: Any],
                  let id = option["playlistId"] as? String,
                  let title = JSON.text(option["title"]) else { return nil }
            let contains = option["containsSelectedVideos"] as? String
            return PlaylistOption(id: id, title: title, containsVideo: contains == "ALL", mayHaveSome: contains != "ALL" && contains != "NONE")
        }
    }

    /// The videos a playlist doesn't have yet. Throws when YouTube doesn't say, because a guess could add one twice.
    // ponytail: one request per video, only for a playlist that may have some of them.
    static func missing(_ videoIds: [String], from playlistId: String) async throws -> [String] {
        var missing: [String] = []
        for id in videoIds {
            guard let option = await options(for: [id]).first(where: { $0.id == playlistId }) else {
                throw YouTubeAPIError(errorDescription: "YouTube didn't say what's already in this playlist. Check your internet connection, then try again.")
            }
            if !option.containsVideo { missing.append(id) }
        }
        return missing
    }
}

/// Woof Music's Add to Playlist sheet. A playlist that already has the videos is ticked and greyed out,
/// and tapping it takes them out.
struct PlaylistPickerSheet: View {
    let videos: [YouTubeVideo]
    @Environment(\.dismiss) private var dismiss
    @State private var playlists: [PlaylistOption] = []
    /// Playlists with a change on its way.
    @State private var changing: Set<String> = []
    /// Shown here because the app's own error alert can't open over a sheet.
    @State private var problem: String?
    @State private var isLoading = true
    @State private var isCreating = false
    @State private var newTitle = ""

    var body: some View {
        NavigationStack {
            Group {
                if isLoading {
                    LoadingMediaRows(isCircular: false)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                } else if playlists.isEmpty {
                    ContentUnavailableView("No Playlists", systemImage: "list.bullet.rectangle", description: Text("Create one to start collecting videos."))
                } else {
                    List(playlists) { row($0) }
                        .listStyle(.plain)
                }
            }
            .navigationTitle("Add to Playlist")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button("New Playlist", systemImage: "plus") {
                        newTitle = ""
                        isCreating = true
                    }
                }
            }
            .alert("New Playlist", isPresented: $isCreating) {
                TextField("Playlist Name", text: $newTitle)
                Button("Cancel", role: .cancel) {}
                Button("Create") { createAndAdd() }
            } message: {
                Text(videos.count == 1 ? "Adds “\(videos[0].title)” once created." : "Adds \(videos.count) videos once created.")
            }
            .alert("Couldn't Change the Playlist", isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(problem ?? "")
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .task { await load() }
    }

    private func row(_ playlist: PlaylistOption) -> some View {
        Button {
            toggle(playlist)
        } label: {
            HStack(spacing: Layout.rowSpacing) {
                MediaListRow(url: playlist.thumbnail, title: playlist.title, subtitle: playlist.count)
                    .saturation(playlist.containsVideo ? 0 : 1)
                    .opacity(playlist.containsVideo ? 0.4 : 1)
                if changing.contains(playlist.id) {
                    ProgressView()
                } else if playlist.containsVideo {
                    Image(systemName: "checkmark")
                        .fontWeight(.semibold)
                        .foregroundStyle(.green)
                }
            }
        }
        .disabled(changing.contains(playlist.id))
        .accessibilityAddTraits(playlist.containsVideo ? .isSelected : [])
        .accessibilityHint(playlist.containsVideo ? "Removes from this playlist" : "Adds to this playlist")
        .listRowSeparator(.hidden)
        .listRowBackground(Color.clear)
        .listRowInsets(EdgeInsets(top: 0, leading: Layout.screenPadding, bottom: 0, trailing: Layout.screenPadding))
    }

    /// YouTube says which playlists have the video, and the Library page has their covers.
    private func load() async {
        let options = await PlaylistActions.options(for: videos.map(\.videoId))
        let json = try? await InnerTubeClient.woofplay.browse(browseId: "FEplaylist_aggregation")
        let library = json.map { YouTubeFeedParser.playlists(in: $0) } ?? []
        if options.isEmpty {
            playlists = library.map { PlaylistOption(id: $0.playlistId, title: $0.title, thumbnail: $0.thumbnailURL, count: $0.videoCountText, containsVideo: false, mayHaveSome: true) }
        } else {
            playlists = options.map { option in
                var option = option
                let match = library.first { $0.playlistId == option.id }
                option.thumbnail = match?.thumbnailURL
                option.count = match?.videoCountText
                return option
            }
        }
        // The Library's rule: no Watch Later or Liked, which have buttons of their own, and no music playlists.
        playlists.removeAll { LibraryPlaylists.isHidden($0.id) }
        isLoading = false
        for playlist in library where !LibraryPlaylists.isHidden(playlist.playlistId) {
            if await LibraryPlaylists.isMusicOnly(playlist) {
                playlists.removeAll { $0.id == playlist.playlistId }
            }
        }
    }

    private func createAndAdd() {
        let title = newTitle
        run {
            let json = try await InnerTubeClient.woofplay.createPlaylist(title: title)
            guard let id = JSON.string("playlistId", in: json) else { return }
            for video in videos { try await PlaylistActions.add(video.videoId, to: id) }
            playlists.insert(PlaylistOption(id: id, title: title, count: videos.count == 1 ? "1 video" : "\(videos.count) videos", containsVideo: true), at: 0)
        }
    }

    private func toggle(_ playlist: PlaylistOption) {
        guard changing.insert(playlist.id).inserted else { return }
        run {
            defer { changing.remove(playlist.id) }
            let ids = videos.map(\.videoId)
            if playlist.containsVideo {
                try await PlaylistActions.edit(playlist.id, ids.map { ["action": "ACTION_REMOVE_VIDEO_BY_VIDEO_ID", "removedVideoId": $0] })
            } else {
                let missing = try await playlist.mayHaveSome ? PlaylistActions.missing(ids, from: playlist.id) : ids
                if !missing.isEmpty {
                    try await PlaylistActions.edit(playlist.id, missing.map { ["action": "ACTION_ADD_VIDEO", "addedVideoId": $0] })
                }
            }
            // The tick waits for YouTube, so it never shows a change that didn't happen.
            guard let index = playlists.firstIndex(where: { $0.id == playlist.id }) else { return }
            playlists[index].containsVideo = !playlist.containsVideo
            playlists[index].mayHaveSome = false
        }
    }

    private func run(_ action: @escaping @MainActor () async throws -> Void) {
        Task { @MainActor in
            do {
                try await action()
                UINotificationFeedbackGenerator().notificationOccurred(.success)
            } catch {
                problem = error.localizedDescription
            }
        }
    }
}
