import SwiftUI
import SwiftyTube

/// Woof Music's library: filters, shortcut tiles, then the sections.
struct LibraryView: View {
    private enum Filter: String, CaseIterable {
        case playlists = "Playlists"
        case channels = "Channels"
        case downloaded = "Downloaded"
        case inProgress = "In Progress"
    }

    @Environment(Router.self) private var router
    @ObservedObject private var downloads = DownloadStore.shared
    private var subscriptions: Subscriptions { .shared }
    /// Followed on Twitch; the ones whose YouTube channel is already here are left out.
    @State private var twitchFollows: [TwitchFollow] = []
    @State private var history = FeedModel()
    @State private var liked = FeedModel()
    /// Coming back from a pushed page or another tab shows what's already here.
    @State private var lastLoad = Date.distantPast
    private static let reloadAfter: TimeInterval = 60
    @State private var watchLater = FeedModel()
    @State private var playlists: [YouTubePlaylist] = []
    /// "12 videos" by playlist id. The list's own line under each playlist only says "View full playlist".
    @State private var videoCounts: [String: String] = [:]
    @EnvironmentObject private var settings: AppSettings
    @State private var isLoadingPlaylists = true
    @State private var musicPlaylistIds: Set<String> = []
    @State private var selectedFilter: Filter?
    @State private var isCreating = false
    @State private var newTitle = ""
    @State private var playlistToDelete: YouTubePlaylist?

    private var shownPlaylists: [YouTubePlaylist] {
        var seen = Set<String>()
        return playlists.filter {
            !LibraryPlaylists.isHidden($0.playlistId)
                && !musicPlaylistIds.contains($0.playlistId)
                && seen.insert($0.playlistId).inserted
        }
    }

    private func shows(_ filter: Filter) -> Bool {
        selectedFilter == nil || selectedFilter == filter
    }

    @Environment(\.verticalSizeClass) private var verticalSizeClass
    /// Landscape's sidebar picks one section to show beside it.
    @State private var sidebarPick = Filter.playlists
    private static let sidebarWidth: CGFloat = 230
    private var isLandscape: Bool { verticalSizeClass == .compact }

    var body: some View {
        NavigationStack {
            Group {
                if isLandscape {
                    // Like Music on iPad: the sections in a list, the picked one beside it.
                    HStack(alignment: .top, spacing: Layout.screenPadding) {
                        ScrollView { sidebar }
                            // The tiles' coloured shadows reach past the column.
                            .scrollClipDisabled()
                            .scrollIndicators(.hidden)
                            .frame(width: Self.sidebarWidth)
                        ScrollView {
                            LazyVStack(alignment: .leading, spacing: 0) {
                                LibraryDownloadCard()
                                switch sidebarPick {
                                case .playlists: playlistsSection
                                case .channels: channelsSection
                                case .downloaded, .inProgress: inProgressSection
                                }
                            }
                        }
                    }
                    .padding(.leading, Layout.screenPadding)
                } else {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 0) {
                            shortcuts
                            LibraryDownloadCard()
                            if shows(.playlists) {
                                playlistsSection
                            }
                            if shows(.channels) {
                                channelsSection
                            }
                            if selectedFilter == .downloaded {
                                videoSection(
                                    title: "Downloaded",
                                    videos: downloads.items.map { ($0.video, VideoExtras()) },
                                    emptyText: "Long press a video and choose Download."
                                )
                            }
                            if selectedFilter == .inProgress {
                                inProgressSection
                            }
                        }
                        .animation(.smooth(duration: 0.4), value: selectedFilter)
                    }
                }
            }
            // Inside the header, the chips' sideways row would also take the pull and bounce up and down.
            .tappingRefresh { await load() }
            .tabRoot(title: "Library", tab: .library, onAdd: {
                newTitle = ""
                isCreating = true
            }, filters: {
                // The sidebar does the chips' job in landscape.
                if !isLandscape {
                    FilterChips(titles: Filter.allCases.map(\.rawValue), selected: selectedFilter?.rawValue) { title in
                        let filter = Filter(rawValue: title)
                        selectedFilter = selectedFilter == filter ? nil : filter
                    }
                }
            })
            .task {
                guard Date().timeIntervalSince(lastLoad) > Self.reloadAfter else { return }
                lastLoad = Date()
                await load()
            }
            .alert("New Playlist", isPresented: $isCreating) {
                TextField("Title", text: $newTitle)
                Button("Cancel", role: .cancel) {}
                Button("Create") {
                    let title = newTitle
                    router.run {
                        _ = try await InnerTubeClient.woofplay.createPlaylist(title: title)
                        await loadPlaylists()
                    }
                }
            }
            .confirmationDialog(
                "Delete \"\(playlistToDelete?.title ?? "")\"?",
                isPresented: Binding(get: { playlistToDelete != nil }, set: { if !$0 { playlistToDelete = nil } }),
                titleVisibility: .visible
            ) {
                Button("Delete", role: .destructive) {
                    guard let id = playlistToDelete?.playlistId else { return }
                    router.run {
                        _ = try await InnerTubeClient.woofplay.deletePlaylist(playlistId: id)
                        await loadPlaylists()
                    }
                }
            }
        }
    }

    private func load() async {
        async let historyLoad: Void = history.load(.browse(YouTubeFeeds.history))
        async let likedLoad: Void = liked.load(.browse(YouTubeFeeds.playlistBrowseId(YouTubeFeeds.likedVideosPlaylistId)))
        async let laterLoad: Void = watchLater.load(.browse(YouTubeFeeds.playlistBrowseId(YouTubeFeeds.watchLaterPlaylistId)))
        async let channelsLoad: Void = subscriptions.load()
        async let followsLoad = (try? await TwitchAccount.shared.followed()) ?? []
        await loadPlaylists()
        _ = await (historyLoad, likedLoad, laterLoad, channelsLoad)
        twitchFollows = await followsLoad
        if liked.videos.isEmpty {
            await liked.load(.browse(YouTubeFeeds.playlistBrowseId(YouTubeFeeds.likedVideosPlaylistId)))
        }
    }

    private func loadPlaylists() async {
        let json = try? await InnerTubeClient.woofplay.browse(browseId: "FEplaylist_aggregation")
        // A failed refresh leaves the list on screen.
        if let json {
            (playlists, videoCounts) = await offMain { (YouTubeFeedParser.playlists(in: json), Self.videoCounts(in: json)) }
        }
        isLoadingPlaylists = false
        for playlist in playlists where !LibraryPlaylists.isHidden(playlist.playlistId) {
            if await LibraryPlaylists.isMusicOnly(playlist) {
                musicPlaylistIds.insert(playlist.playlistId)
            }
        }
    }

    // MARK: Sidebar

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 2) {
            VStack(spacing: Layout.chipSpacing) {
                ZoomLink(wholeLabel: true) {
                    PlaylistPage(title: "Liked Videos", playlistId: YouTubeFeeds.likedVideosPlaylistId)
                } label: {
                    ShortcutTile(title: "Liked Videos", subtitle: "Synced", icon: "hand.thumbsup.fill", tint: .lime, covers: likedCovers, isWide: true)
                }
                ZoomLink(wholeLabel: true) {
                    PlaylistPage(title: "Watch Later", playlistId: YouTubeFeeds.watchLaterPlaylistId)
                } label: {
                    ShortcutTile(title: "Watch Later", subtitle: countText(watchLater), icon: "clock.fill", tint: .yellow, covers: covers(watchLater.videos), isWide: true)
                }
                ZoomLink(wholeLabel: true) {
                    DownloadsView()
                } label: {
                    ShortcutTile(title: "Downloads", subtitle: downloadsSubtitle, icon: "arrow.down.circle.fill", tint: .violet, covers: covers(downloads.items.map(\.video)), isWide: true)
                }
                .contextMenu {
                    Button("Add Files…", systemImage: "folder.badge.plus") { FilePicker.shared.present() }
                    Button("Download Torrent…", systemImage: "link.badge.plus") { router.torrentLink = "" }
                }
            }
            .buttonStyle(ZoomPressStyle())
            Spacer().frame(height: Layout.rowSpacing)
            pickRow(.playlists, title: "Playlists", icon: "list.bullet.rectangle.fill", count: shownPlaylists.count)
            pickRow(.channels, title: "Channels", icon: "person.2.fill", count: channelEntries.count)
            pickRow(.inProgress, title: "In Progress", icon: "play.circle.fill", count: history.unfinished.count)
        }
        .buttonStyle(ZoomPressStyle(scale: 0.98))
        .padding(.top, Layout.contentTopGap)
    }

    private func pickRow(_ filter: Filter, title: String, icon: String, count: Int) -> some View {
        Button { sidebarPick = filter } label: {
            sidebarRow(title, icon: icon, count: count, isPicked: sidebarPick == filter)
        }
        .accessibilityAddTraits(sidebarPick == filter ? .isSelected : [])
    }

    private func sidebarRow(_ title: String, icon: String, count: Int, isPicked: Bool) -> some View {
        HStack(spacing: Layout.rowSpacing - 2) {
            Image(systemName: icon)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.white)
                .frame(width: 28, height: 28)
                .background(Color(.systemGray), in: .rect(cornerRadius: Layout.cardRadius - 1, style: .continuous))
            Text(title).foregroundStyle(Color.primary).lineLimit(1)
            Spacer(minLength: 0)
            Text("\(count)").font(.subheadline).foregroundStyle(.secondary)
        }
        .padding(.horizontal, Layout.rowSpacing - 2)
        .frame(minHeight: 44)
        .background(isPicked ? Color(.systemGray5) : .clear, in: .rect(cornerRadius: Layout.cardRadius + 2, style: .continuous))
        .contentShape(.rect)
    }

    // MARK: Shortcuts

    private var shortcuts: some View {
        HStack(spacing: 10) {
            ZoomLink(wholeLabel: true) {
                PlaylistPage(title: "Liked Videos", playlistId: YouTubeFeeds.likedVideosPlaylistId)
            } label: {
                ShortcutTile(title: "Liked Videos", subtitle: "Synced", icon: "hand.thumbsup.fill", tint: .lime, covers: likedCovers)
            }
            ZoomLink(wholeLabel: true) {
                PlaylistPage(title: "Watch Later", playlistId: YouTubeFeeds.watchLaterPlaylistId)
            } label: {
                ShortcutTile(title: "Watch Later", subtitle: countText(watchLater), icon: "clock.fill", tint: .yellow, covers: covers(watchLater.videos))
            }
            ZoomLink(wholeLabel: true) {
                DownloadsView()
            } label: {
                ShortcutTile(title: "Downloads", subtitle: downloadsSubtitle, icon: "arrow.down.circle.fill", tint: .violet, covers: covers(downloads.items.map(\.video)))
            }
            .contextMenu {
                Button("Add Files…", systemImage: "folder.badge.plus") { FilePicker.shared.present() }
                Button("Download Torrent…", systemImage: "link.badge.plus") { router.torrentLink = "" }
            }
        }
        .buttonStyle(ZoomPressStyle())
        .padding(.horizontal, Layout.screenPadding)
        .padding(.top, Layout.contentTopGap)
        .padding(.bottom, Layout.sectionGap)
    }

    private var downloadsSubtitle: String {
        if downloads.importing > 0 { return "Adding files…" }
        let count = downloads.items.count
        return count == 0 ? "Offline" : "\(count) \(count == 1 ? "video" : "videos")"
    }

    /// Built from the video's id, because YouTube sends some list entries with an unusable picture.
    /// A file added from the phone counts once its picture has been made.
    private func covers(_ videos: [YouTubeVideo]) -> [String] {
        videos.lazy
            .filter { !$0.videoId.hasPrefix(DownloadStore.localPrefix) || FileManager.default.fileExists(atPath: DownloadStore.coverFile(of: $0.videoId).path) }
            .prefix(2)
            .map { YouTubeVideo.cover(of: $0.videoId) }
    }

    /// The hidden Liked Videos playlist has a cover of its own, for when its videos don't load.
    private var likedCovers: [String] {
        let loaded = covers(liked.videos)
        guard loaded.isEmpty else { return loaded }
        let playlist = playlists.first { $0.playlistId == YouTubeFeeds.likedVideosPlaylistId || $0.playlistId == "VL" + YouTubeFeeds.likedVideosPlaylistId }
        return [playlist?.thumbnailURL].compactMap { $0 }
    }

    /// YouTube sends a page at a time, so a long list shows the first page and a plus.
    private func countText(_ model: FeedModel) -> String? {
        let count = model.videos.count
        guard count > 0 else { return nil }
        return "\(count)\(model.hasMore ? "+" : "") \(count == 1 ? "video" : "videos")"
    }

    // MARK: Sections

    /// The count on each playlist's cover badge, by playlist id.
    nonisolated private static func videoCounts(in json: Any) -> [String: String] {
        var counts: [String: String] = [:]
        func walk(_ node: Any) {
            if let dict = node as? [String: Any] {
                if let lockup = dict["lockupViewModel"] as? [String: Any], let id = lockup["contentId"] as? String,
                   let text = JSON.string("text", in: JSON.first("thumbnailBadgeViewModel", in: lockup)) {
                    counts[id] = text
                }
                dict.values.forEach(walk)
            } else if let array = node as? [Any] {
                array.forEach(walk)
            }
        }
        walk(json)
        return counts
    }

    private func countText(of playlist: YouTubePlaylist) -> String? {
        let id = playlist.playlistId
        return videoCounts[id] ?? videoCounts[String(id.dropFirst(id.hasPrefix("VL") ? 2 : 0))] ?? playlist.videoCountText
    }

    private static let gridColumns = Array(repeating: GridItem(.flexible(), spacing: Layout.sectionGap, alignment: .top), count: 2)
    private static let wideGridColumns = Array(repeating: GridItem(.flexible(), spacing: Layout.sectionGap, alignment: .top), count: 4)

    private var inProgressSection: some View {
        videoSection(title: "In Progress", videos: history.unfinished, emptyText: "Videos you stop partway through show up here.")
    }

    private var playlistsSection: some View {
        VStack(alignment: .leading, spacing: 0) {
            SectionTitle(title: "Playlists", count: shownPlaylists.count)
            if isLoadingPlaylists {
                LoadingMediaRows(isCircular: false)
            }
            if settings.libraryLayout == .grid {
                LazyVGrid(columns: isLandscape ? Self.wideGridColumns : Self.gridColumns, spacing: Layout.sectionGap) {
                    playlistItems
                }
                .padding(.horizontal, Layout.screenPadding)
            } else {
                LazyVStack(spacing: 0) {
                    playlistItems
                }
            }
        }
        .padding(.bottom, Layout.sectionGap)
    }

    private var playlistItems: some View {
                ForEach(shownPlaylists, id: \.playlistId) { playlist in
                    ZoomLink {
                        PlaylistPage(title: playlist.title, playlistId: playlist.playlistId)
                    } label: {
                        if settings.libraryLayout == .grid {
                            PlaylistGridCell(url: playlist.thumbnailURL, title: playlist.title, subtitle: countText(of: playlist))
                        } else {
                            MediaListRow(url: playlist.thumbnailURL, title: playlist.title, subtitle: countText(of: playlist))
                        }
                    }
                    .buttonStyle(ZoomPressStyle(scale: 0.98))
                    .padding(.horizontal, settings.libraryLayout == .grid ? 0 : Layout.screenPadding)
                    .liftedMenu {
                        Button("Download", systemImage: "arrow.down.to.line") {
                            Task {
                                downloads.download(await FeedModel.allVideos(ofPlaylist: playlist.playlistId), maxHeight: router.maxHeight)
                            }
                        }
                        Button("Delete Playlist", systemImage: "trash", role: .destructive) {
                            playlistToDelete = playlist
                        }
                    }
                }
    }

    private var channelsSection: some View {
        VStack(alignment: .leading, spacing: 0) {
            let entries = channelEntries
            SectionTitle(title: "Channels", count: entries.count)
            if entries.isEmpty {
                if subscriptions.isLoading {
                    LoadingMediaRows(isCircular: true)
                } else {
                    Text("YouTube didn't send your channels. Pull down to try again.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, Layout.screenPadding)
                }
            }
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(entries) { entry in
                    Group {
                        switch entry {
                        case .youTube(let channel):
                            Button {
                                if let id = channel.channelId { router.openChannelPage(id) }
                            } label: {
                                ChannelRow(channel: channel, avatarSize: Layout.avatarMedium, showsGenre: true)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .contentShape(.rect)
                            }
                            .buttonStyle(ZoomPressStyle(scale: 0.98))
                        case .twitch(let follow):
                            ZoomLink(wholeLabel: true) {
                                TwitchCreatorPage(login: follow.login, name: follow.name, avatar: follow.avatar)
                            } label: {
                                TwitchFollowRow(follow: follow)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .contentShape(.rect)
                            }
                            .buttonStyle(ZoomPressStyle(scale: 0.98))
                        }
                    }
                    .padding(.horizontal, Layout.screenPadding)
                    .padding(.vertical, Layout.rowPadding)
                }
            }
        }
        .padding(.bottom, Layout.sectionGap)
    }

    private enum ChannelEntry: Identifiable {
        case youTube(YouTubeChannel)
        case twitch(TwitchFollow)

        var id: String {
            switch self {
            case .youTube(let channel): channel.channelId ?? channel.title
            case .twitch(let follow): Twitch.videoIdPrefix + follow.login
            }
        }

        var name: String {
            switch self {
            case .youTube(let channel): channel.title
            case .twitch(let follow): follow.name
            }
        }
    }

    /// YouTube's channels in their order, with each Twitch-only creator slotted in by name.
    private var channelEntries: [ChannelEntry] {
        let keys = Set(subscriptions.channels.flatMap { channel in
            [channel.channelId, channel.handle.map { "@" + $0.replacingOccurrences(of: "@", with: "") }].compactMap { $0?.lowercased() }
        })
        var entries = subscriptions.channels.map(ChannelEntry.youTube)
        for follow in twitchFollows where follow.youTubeKeys.isDisjoint(with: keys) {
            let index = entries.firstIndex { $0.name.localizedCaseInsensitiveCompare(follow.name) == .orderedDescending } ?? entries.count
            entries.insert(.twitch(follow), at: index)
        }
        return entries
    }

    /// A live Twitch channel plays; an offline one opens on Twitch, since only live streams play here.
    private func videoSection(title: String, videos: [(video: YouTubeVideo, extras: VideoExtras)], emptyText: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            SectionTitle(title: title, count: videos.count)
            if videos.isEmpty {
                Text(emptyText)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, Layout.screenPadding)
            }
            LazyVStack(spacing: 0) {
                ForEach(videos, id: \.video.videoId) { entry in
                    VideoButton(video: entry.video, extras: entry.extras, isCompact: true)
                        .padding(.horizontal, Layout.screenPadding)
                        .padding(.vertical, Layout.rowPadding)
                }
            }
            // The channel's picture on the cover's edge, as on the History page.
            .environment(\.showsRowAvatars, true)
        }
        .padding(.bottom, Layout.sectionGap)
    }
}

/// Decides which playlists the Library leaves out. Watch Later and Liked Videos have
/// their own tiles, and music belongs in Woof Music.
enum LibraryPlaylists {
    private static let hiddenIds: Set<String> = ["WL", "LL", "LM"]
    private static let musicPrefixes = ["OLAK5uy_", "RDCLAK"]
    private static let checksKey = "musicPlaylistChecks2"
    private static let sampleSize = 6

    static func isHidden(_ playlistId: String) -> Bool {
        let id = playlistId.hasPrefix("VL") ? String(playlistId.dropFirst(2)) : playlistId
        return hiddenIds.contains(id)
    }

    /// YouTube doesn't mark music playlists, and official artist channels carry no marker in
    /// their name, so this asks for the category of a few videos spread across the first page.
    /// One video in five may differ, because music videos are sometimes filed under other
    /// categories. The answer is kept until the playlist's video count changes.
    @MainActor
    static func isMusicOnly(_ playlist: YouTubePlaylist) async -> Bool {
        let id = playlist.playlistId
        if musicPrefixes.contains(where: id.hasPrefix) { return true }
        let key = id + "|" + (playlist.videoCountText ?? "")
        var checks = UserDefaults.standard.dictionary(forKey: checksKey) as? [String: Bool] ?? [:]
        if let known = checks[key] { return known }
        guard let json = try? await FeedSource.browse(YouTubeFeeds.playlistBrowseId(id)).fetch() else { return false }
        let videos = await offMain { YouTubeFeedParser.videos(in: json) }
        let step = max(videos.count / sampleSize, 1)
        let sample = stride(from: 0, to: videos.count, by: step).prefix(sampleSize).map { videos[$0] }
        let answers = await withTaskGroup(of: Bool?.self) { group in
            for video in sample {
                group.addTask { await isMusic(video) }
            }
            return await group.reduce(into: [Bool]()) { answers, answer in
                if let answer { answers.append(answer) }
            }
        }
        guard !answers.isEmpty, !Task.isCancelled else { return false }
        let result = answers.filter { !$0 }.count * 5 <= answers.count
        checks = UserDefaults.standard.dictionary(forKey: checksKey) as? [String: Bool] ?? [:]
        checks[key] = result
        UserDefaults.standard.set(checks, forKey: checksKey)
        return result
    }

    private static func isMusic(_ video: YouTubeVideo) async -> Bool? {
        let channel = video.channelTitle ?? ""
        if channel.hasSuffix(" - Topic") || channel.hasSuffix("VEVO") { return true }
        guard let json = try? await YouTubeAPI.post("player", body: ["videoId": video.videoId]),
              let category = JSON.string("category", in: json["microformat"]) else { return nil }
        return category == "Music"
    }
}

extension Color {
    static let lime = Color(red: 0.48, green: 0.74, blue: 0.08)
    static let violet = Color(red: 0.55, green: 0.36, blue: 0.96)
}

/// Woof Music's shortcut tile: two fanned covers over a large symbol the corner crops.
struct ShortcutTile: View {
    let title: String
    let subtitle: String?
    let icon: String
    let tint: Color
    let covers: [String]
    /// Landscape's sidebar: one short row, the text on the left and the covers on the right.
    var isWide = false

    private static let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
    private static let height: CGFloat = 116
    private static let wideHeight: CGFloat = 58
    private static let coverWidth: CGFloat = 56
    private static let fanShift: CGFloat = 24

    var body: some View {
        Group {
            if isWide {
                HStack(spacing: Layout.chipSpacing) {
                    labels
                    fannedCovers
                        // The front cover sits this far right of the back one, past the ZStack's own width.
                        .frame(width: Self.coverWidth + Self.fanShift, alignment: .leading)
                        .accessibilityHidden(true)
                }
                .padding(.horizontal, Layout.rowSpacing)
                .frame(height: Self.wideHeight)
            } else {
                VStack(alignment: .leading, spacing: 0) {
                    fannedCovers
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                        .accessibilityHidden(true)
                    labels
                }
                .padding(10)
                .frame(height: Self.height)
            }
        }
        .frame(maxWidth: .infinity)
        .background {
            LinearGradient(colors: [tint, tint.mix(with: .black, by: 0.3)], startPoint: .topLeading, endPoint: .bottomTrailing)
                .overlay {
                    LinearGradient(colors: [.white.opacity(0.16), .clear], startPoint: .top, endPoint: .center)
                }
                // An overlay, so the icon can't make the background taller than the tile.
                .overlay(alignment: .trailing) {
                    Image(systemName: icon)
                        .font(.system(size: isWide ? 48 : 66, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.3))
                        .rotationEffect(.degrees(-18))
                        .offset(x: isWide ? 12 : 19, y: isWide ? 6 : 9)
                }
                .clipShape(Self.shape)
            .shadow(color: tint.opacity(0.4), radius: 6, y: 4)
            .accessibilityHidden(true)
        }
        .contentShape(Self.shape)
        .accessibilityElement(children: .combine)
    }

    private var labels: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title)
                .font(.subheadline.weight(.bold))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            if let subtitle {
                Text(subtitle)
                    .font(.caption2.weight(.semibold))
                    .opacity(0.85)
                    .lineLimit(1)
            }
        }
        .foregroundStyle(.white)
        .shadow(color: .black.opacity(0.3), radius: 2, y: 1)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private var fannedCovers: some View {
        if let first = covers.first {
            ZStack(alignment: .topLeading) {
                if covers.count > 1 {
                    cover(covers[1])
                        .rotationEffect(.degrees(-8))
                        .offset(x: 2, y: 8)
                }
                cover(first)
                    .rotationEffect(.degrees(covers.count > 1 ? 6 : 0))
                    .offset(x: covers.count > 1 ? Self.fanShift : 2, y: 2)
            }
        }
    }

    private func cover(_ url: String) -> some View {
        CoverImage(url: url)
            .frame(width: Self.coverWidth, height: 32)
            .clipShape(.rect(cornerRadius: Layout.rowPadding, style: .continuous))
            .shadow(color: .black.opacity(0.3), radius: 3, y: 2)
    }
}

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
    }

    private var list: some View {
        let rows = model.playlistRows
        return List {
            // In landscape the header sits in its own column instead.
            if verticalSizeClass != .compact {
                header.bareListRow()
            }
            if rows.isEmpty, model.isLoading {
                LoadingRows(kind: .compact).bareListRow()
            }
            if rows.isEmpty, !model.isLoading {
                ContentUnavailableView {
                    Label(model.errorText == nil ? "No Videos" : "Couldn't Load", systemImage: "play.rectangle")
                } description: {
                    if let errorText = model.errorText { Text(errorText) }
                }
                .bareListRow()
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

    private func load() async {
        await model.load(.browse(YouTubeFeeds.playlistBrowseId(playlistId)))
    }

    // MARK: Changes

    private func canMove(_ extras: VideoExtras) -> Bool {
        !isLiked && !selection.isActive && extras.setVideoId != nil
    }

    private var moveRow: ((IndexSet, Int) -> Void)? {
        guard !isLiked, !selection.isActive else { return nil }
        return { source, destination in
            guard let action = model.movePlaylistRow(from: source, to: destination) else { return }
            // The list already gave its own haptic when the row dropped.
            save(confirms: false) { try await PlaylistActions.edit(playlistId, [action]) }
        }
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

/// A Twitch channel among the YouTube ones: the same row, with LIVE on the picture while it streams.
private struct TwitchFollowRow: View {
    let follow: TwitchFollow

    var body: some View {
        HStack(spacing: Layout.menuRowSpacing) {
            Avatar(url: follow.avatar, size: Layout.avatarMedium)
                .overlay(alignment: .bottom) {
                    if follow.live != nil {
                        Text("LIVE")
                            .font(.caption2.weight(.heavy))
                            .foregroundStyle(.white)
                            .padding(.horizontal, Layout.cardSpacing + 1)
                            .background(.tint, in: .capsule)
                            .offset(y: Layout.rowPadding)
                    }
                }
            VStack(alignment: .leading, spacing: Layout.cardSpacing) {
                Text(follow.name)
                    .font(.body.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                Text(follow.live.map { [$0.game, "Twitch"].filter { !$0.isEmpty }.joined(separator: " · ") } ?? "Twitch")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
    }
}

/// A playlist in Library's grid, as in Woof Music: the cover with two cards stacked behind it,
/// the title on two lines and the video count.
private struct PlaylistGridCell: View {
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
