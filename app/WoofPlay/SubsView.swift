import SwiftUI
import SwiftyTube

struct SubsView: View {
    private enum Filter: String, CaseIterable {
        case new = "New"
        case live = "Live"
        case notSeenLately = "Not Seen Lately"
        case videos = "Videos"
        case shorts = "Shorts"
        case posts = "Posts"
    }

    @State private var model = FeedModel()
    @State private var posts = FeedModel()
    private var subscriptions: Subscriptions { .shared }
    @State private var filter: Filter?
    @State private var newVideos: [YouTubeVideo] = []
    @State private var didAddHistory = false
    @ObservedObject private var twitchLive = TwitchLive.shared
    @Environment(Router.self) private var router

    // ponytail: only this many channels get their posts read, one request each. Raise it if posts go missing.
    private static let channelsWithPosts = 30
    private static let newVideosShown = 12

    /// YouTube's Most relevant: the first shelf of videos on this page, whatever the language calls it.
    /// The New Videos card shows it, so it doesn't appear twice.
    private var relevantShelf: FeedItem? {
        model.items.first { if case .shelf = $0 { return true } else { return false } }
    }

    private var relevantVideos: [YouTubeVideo] {
        if case .shelf(_, let videos)? = relevantShelf { return videos }
        return []
    }

    private var keeps: ((FeedItem) -> Bool)? {
        let relevantId = relevantShelf?.id
        switch filter {
        case .new:
            return {
                if case .video(let video, _) = $0 { return video.isNew } else { return false }
            }
        case .live:
            return {
                if case .video(let video, _) = $0 { return video.isLive } else { return false }
            }
        case .notSeenLately:
            let isStale = WatchedChannels.staleCheck()
            return {
                if case .video(let video, _) = $0, let id = video.channelId { return isStale(id) }
                return false
            }
        case .videos:
            return { $0.id != relevantId && $0.isVideoRow }
        case .shorts:
            return { $0.isShortsRow }
        case nil:
            return { $0.id != relevantId }
        case .posts:
            return nil
        }
    }

    private var loadingKind: LoadingKind {
        switch filter {
        case .shorts: .shorts
        case .posts: .posts
        case .new, .live, .notSeenLately, .videos, nil: .videos
        }
    }

    @Environment(\.verticalSizeClass) private var verticalSizeClass

    private var showsNewVideos: Bool { filter == nil || filter == .videos }

    var body: some View {
        NavigationStack {
            Group {
                if verticalSizeClass == .compact {
                    // Landscape: New Videos stands on end at the left, everything else is a list of rows beside it.
                    HStack(alignment: .top, spacing: 0) {
                        if showsNewVideos, !newVideos.isEmpty {
                            NewVideosColumn(videos: newVideos)
                                .frame(width: Layout.sideColumnWidth)
                        }
                        feed(isCompact: true) {
                            // Streams, Shorts and posts bring their own space.
                            if loadingKind == .videos, filter != .live { Color.clear.frame(height: Layout.sideFeedTopGap) }
                            liveStreams
                        }
                    }
                } else {
                    feed(isCompact: false) {
                        liveStreams
                        if showsNewVideos {
                            if !newVideos.isEmpty {
                                NewVideosCard(videos: newVideos)
                            } else if model.items.isEmpty, model.isLoading {
                                LoadingNewVideos()
                            }
                        }
                    }
                }
            }
            .tabRoot(title: AppTab.subs.title, tab: .subs) {
                FilterChips(titles: Filter.allCases.map(\.rawValue), selected: filter?.rawValue) { title in
                    let tapped = Filter(rawValue: title)
                    filter = filter == tapped ? nil : tapped
                }
            }
            .onChange(of: model.videos.count) { refreshNewVideos() }
            .onChange(of: router.current?.videoId) { refreshNewVideos() }
            .onAppear { refreshNewVideos() }
            .task {
                if model.items.isEmpty { await model.load(.browse(YouTubeFeeds.subscriptions)) }
                Subscriptions.shared.add(model.videos.compactMap(\.channelId))
            }
            .task(id: filter) {
                if filter == .notSeenLately, !didAddHistory {
                    await WatchedChannels.addHistory()
                    didAddHistory = true
                }
                if filter == .live { await twitchLive.refresh() }
                if filter == .posts {
                    if posts.items.isEmpty { await loadPosts() }
                } else if let keeps {
                    await model.loadUntilMatch(keeps)
                }
            }
        }
    }

    private func feed<Header: View>(isCompact: Bool, @ViewBuilder header: @escaping () -> Header) -> some View {
        FeedContent(
            model: filter == .posts ? posts : model, retry: reload, isCompact: isCompact, keeps: keeps,
            loading: isCompact && loadingKind == .videos ? .compact : loadingKind, shortsGrid: filter == .shorts,
            hidesEmptyState: filter == .live && !twitchLive.channels.isEmpty,
            header: header
        )
    }

    // ponytail: Twitch first, then YouTube; YouTube's viewer counts are text, so the two aren't sorted together.
    @ViewBuilder
    private var liveStreams: some View {
        if filter == .live {
            ForEach(twitchLive.channels) { channel in
                TwitchStreamRow(channel: channel)
                    .padding(.horizontal, Layout.screenPadding)
                    .padding(.vertical, Layout.rowSpacing)
            }
        }
    }

    private func refreshNewVideos() {
        var known = Set<String>()
        // YouTube's own choice first, then whatever else came out today.
        let fresh = (relevantVideos + model.videos.filter(\.isRecent)).filter {
            !$0.isLive && !SeenVideos.contains($0.videoId) && known.insert($0.videoId).inserted
        }
        withAnimation(UIAccessibility.isReduceMotionEnabled ? nil : .default) { newVideos = Array(fresh.prefix(Self.newVideosShown)) }
    }

    private func reload() async {
        if filter == .posts {
            await loadPosts()
        } else {
            await model.load(.browse(YouTubeFeeds.subscriptions))
        }
    }

    /// Channels that uploaded lately come first, because the list has a limit.
    private func loadPosts() async {
        var seen = Set<String>()
        let recent = model.videos.compactMap(\.channelId)
        let ids = (recent + subscriptions.channels.compactMap(\.channelId)).filter { seen.insert($0).inserted }
        await posts.loadPosts(ofChannels: Array(ids.prefix(Self.channelsWithPosts)))
    }
}

/// A list with a search field for one page: the whole list until something is searched.
struct ScopedSearchPage: View {
    private enum Filter: String, CaseIterable {
        case videos = "Videos"
        case shorts = "Shorts"
        case inProgress = "In Progress"
        case finished = "Finished"
    }

    let title: String
    let prompt: String
    let browseId: String
    @State private var model = FeedModel()
    @State private var text = ""
    @State private var submitted = ""
    @State private var filter: Filter?

    private var source: FeedSource {
        submitted.isEmpty ? .browse(browseId) : .scoped(browseId: browseId, query: submitted)
    }

    private var keeps: ((FeedItem) -> Bool)? {
        switch filter {
        case .videos:
            return { $0.isVideoRow }
        case .shorts:
            return { $0.isShortsRow }
        case .inProgress:
            return { ($0.watchedFraction ?? 0) > 0 && ($0.watchedFraction ?? 0) < WatchPositions.finishedFraction }
        case .finished:
            return { ($0.watchedFraction ?? 0) >= WatchPositions.finishedFraction }
        case nil:
            return nil
        }
    }

    private func searchFurther() async {
        if let keeps { await model.loadUntilMatch(keeps) }
    }

    var body: some View {
        FeedContent(model: model, retry: { await model.load(source) }, isCompact: true, keeps: keeps, shortsGrid: filter == .shorts) {
            FilterChips(titles: Filter.allCases.map(\.rawValue), selected: filter?.rawValue) { title in
                let tapped = Filter(rawValue: title)
                filter = filter == tapped ? nil : tapped
            }
        }
        .environment(\.showsRowAvatars, true)
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .searchable(text: $text, placement: .navigationBarDrawer(displayMode: .always), prompt: prompt)
        .task(id: text) {
            // Waits for a pause in typing, because each change cancels this task.
            if !text.isEmpty { try? await Task.sleep(for: .milliseconds(300)) }
            if !Task.isCancelled { submitted = text.trimmingCharacters(in: .whitespacesAndNewlines) }
        }
        .task(id: submitted) {
            await model.load(source)
            await searchFurther()
        }
        .task(id: filter) { await searchFurther() }
    }
}

/// The videos YouTube files under one hashtag.
struct HashtagPage: View {
    let tag: String
    @State private var model = FeedModel()

    var body: some View {
        FeedContent(model: model, retry: { await model.load(.hashtag(tag)) }) { EmptyView() }
            .environment(\.showsRowAvatars, true)
            .navigationTitle("#" + tag)
            .navigationBarTitleDisplayMode(.inline)
            .task { await model.load(.hashtag(tag)) }
    }
}
