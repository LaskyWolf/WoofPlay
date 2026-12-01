import SwiftUI
import SwiftyTube

enum FeedSource: Hashable {
    case browse(String, params: String? = nil)
    case search(String, params: String? = nil)
    /// A search inside one page, such as a channel or the watch history.
    case scoped(browseId: String, params: String? = nil, query: String)
    case continuation(String)
    case searchContinuation(query: String, token: String)
    /// A /hashtag page. YouTube says which browse page it is.
    case hashtag(String)

    func fetch() async throws -> [String: Any] {
        let tube = InnerTubeClient.woofplay
        switch self {
        case .browse(let id, let params):
            return try await tube.browse(browseId: id, params: params)
        case .search(let query, let params):
            return try await tube.search(query: query, params: params)
        case .scoped(let browseId, let params, let query):
            var body: [String: Any] = ["browseId": browseId, "query": query]
            if let params { body["params"] = params }
            return try await YouTubeAPI.post("browse", body: body)
        case .continuation(let token):
            return try await tube.browse(continuation: token)
        case .searchContinuation(let query, let token):
            return try await tube.search(query: query, continuation: token)
        case .hashtag(let tag):
            let page = try await YouTubeAPI.resolve("/hashtag/" + tag)
            guard let id = JSON.string("browseId", in: page) else {
                throw YouTubeAPIError(errorDescription: "YouTube can't find this hashtag.")
            }
            return try await tube.browse(browseId: id, params: JSON.string("params", in: page))
        }
    }
}

struct FeedChip: Identifiable, Hashable {
    let title: String
    let token: String?
    var id: String { title }
}

/// Loads a feed and its next pages for every list in the app.
/// The channels you're a member of. YouTube's members feed lists their newest videos.
// ponytail: reads that feed's first page, so a membership with no recent videos there is missed.
@MainActor
enum MemberChannels {
    private(set) static var ids: Set<String> = []
    private static var loadedProfile: String?

    static func load() async {
        let profile = ProfileStorage.active
        guard loadedProfile != profile else { return }
        ids = []
        guard let json = try? await FeedSource.browse("FEmemberships").fetch() else { return }
        let items = await offMain { FeedParser.items(in: json) }
        guard ProfileStorage.active == profile else { return }
        ids = Set(items.compactMap { item -> String? in
            if case .video(let video, _) = item { return video.channelId }
            return nil
        })
        loadedProfile = profile
    }
}

@MainActor
@Observable
final class FeedModel {
    private(set) var items: [FeedItem] = []
    private(set) var chips: [FeedChip] = []
    private(set) var isLoading = false
    /// A filter was picked and its videos are on the way, so the old ones give way to the loading rows.
    private(set) var isSwitching = false
    /// False while only the saved Home rows are showing.
    private(set) var didLoadFresh = false
    /// Each `load` and `loadPosts` gets a number, so an older answer knows it's too late.
    private var loadGeneration = 0
    private(set) var errorText: String?
    private var nextToken: String?
    private var nextQuery: String?
    private(set) var isHome = false
    /// The cover someone gave this playlist. Without one, YouTube shows a video's picture.
    private(set) var cover: String?
    private var isPlaylist = false
    private var isSubscriptions = false
    /// Each video's place in YouTube's order, once `sortRows` has changed it.
    @ObservationIgnored private var places: [String: Int] = [:]
    /// Home keeps asking for pages until this many rows are new to the person.
    private static let freshRowsWanted = 8
    private static let pagesToSkip = 3

    private static let pagesToSearch = 3

    /// Tests replace these two with their own answers and file.
    private let fetch: @Sendable (FeedSource) async throws -> [String: Any]
    private let savedHomeFile: () -> URL

    init(
        fetch: @escaping @Sendable (FeedSource) async throws -> [String: Any] = { try await $0.fetch() },
        savedHomeFile: @escaping () -> URL = { SavedHome.file }
    ) {
        self.fetch = fetch
        self.savedHomeFile = savedHomeFile
    }

    var hasMore: Bool { nextToken != nil }
    var isSearch: Bool { nextQuery != nil }

    /// The page's own video rows, without those inside shelves.
    var rowVideos: [YouTubeVideo] {
        items.compactMap {
            if case .video(let video, _) = $0 { return video }
            return nil
        }
    }

    /// A playlist's rows, with the ids that moving or removing them needs.
    var playlistRows: [(video: YouTubeVideo, extras: VideoExtras)] {
        items.compactMap {
            if case .video(let video, let extras) = $0 { return (video, extras) }
            return nil
        }
    }

    /// Every video in page order, with Shorts too.
    var videosAndShorts: [YouTubeVideo] {
        items.flatMap { item -> [YouTubeVideo] in
            switch item {
            case .video(let video, _): return [video]
            case .shelf(_, let videos), .shorts(_, let videos): return videos
            default: return []
            }
        }
    }

    /// History videos the person stopped partway through, by YouTube's count or this phone's.
    var unfinished: [(video: YouTubeVideo, extras: VideoExtras)] {
        items.compactMap { item in
            guard case .video(let video, let extras) = item,
                  let progress = extras.progress ?? WatchPositions.progress(of: video),
                  progress > 0, progress < WatchPositions.finishedFraction else { return nil }
            return (video, extras)
        }
    }

    /// Every video on the page, including those inside shelves.
    var videos: [YouTubeVideo] {
        items.flatMap { item -> [YouTubeVideo] in
            switch item {
            case .video(let video, _): return [video]
            case .shelf(_, let videos): return videos
            default: return []
            }
        }
    }

    func load(_ source: FeedSource, keepChips: Bool = false) async {
        loadGeneration += 1
        let generation = loadGeneration
        let homeFile = savedHomeFile()
        isLoading = true
        defer {
            if generation == loadGeneration {
                isLoading = false
                isSwitching = false
            }
        }
        do {
            let json = try await fetch(source)
            let parsed = await offMain { (FeedParser.items(in: json), FeedParser.continuation(in: json), FeedModel.parseChips(json)) }
            var page = parsed.0
            guard generation == loadGeneration else { return }
            isHome = source == .browse(YouTubeFeeds.home)
            isSubscriptions = source == .browse(YouTubeFeeds.subscriptions)
            if isSubscriptions { await MemberChannels.load() }
            guard generation == loadGeneration else { return }
            page = page.filter(shows)
            if case .browse(let id, _) = source { isPlaylist = id.hasPrefix("VL") } else { isPlaylist = false }
            cover = isPlaylist ? Self.ownCover(in: json) : nil
            // Switching accounts while this loads changes the file, and either account could have been the one that asked.
            if isHome, savedHomeFile() == homeFile {
                await offMain { SavedHome.write(json, to: homeFile) }
                guard generation == loadGeneration else { return }
            }
            var token = parsed.1
            if isHome {
                (page, token) = await freshHomeRows(from: page, token: token)
                guard generation == loadGeneration else { return }
            }
            if !keepChips { chips = parsed.2 }
            nextToken = token
            places = [:]
            page = FeedParser.arrangingShorts(page, keepsOrder: isPlaylist)
            if items.isEmpty {
                withAnimation(.easeOut(duration: 0.25)) { items = page }
            } else {
                withTransaction(\.disablesAnimations, true) { items = page }
            }
            if case .search(let query, _) = source { nextQuery = query } else { nextQuery = nil }
            errorText = nil
            didLoadFresh = true
        } catch {
            guard generation == loadGeneration else { return }
            errorText = error.localizedDescription
            if isSwitching { items = [] }
        }
    }

    func loadMore(after item: FeedItem) async {
        guard item.id == items.last?.id, !isLoading, nextToken != nil else { return }
        let generation = loadGeneration
        isLoading = true
        defer { if generation == loadGeneration { isLoading = false } }
        // A page of Home can hold only seen videos, and an empty result would stop the scrolling.
        for _ in 0...Self.pagesToSkip {
            // Kept until its page arrives, so one that fails or is overtaken by a refresh can be asked for again.
            guard let token = nextToken else { return }
            let source = nextQuery.map { FeedSource.searchContinuation(query: $0, token: token) } ?? .continuation(token)
            guard let json = try? await fetch(source) else { return }
            let (page, next) = await offMain { (FeedParser.items(in: json), FeedParser.continuation(in: json)) }
            guard generation == loadGeneration else { return }
            let known = Set(items.map(\.id))
            let added = FeedParser.arrangingShorts(isHome ? SeenVideos.removing(from: page) : page, keepsOrder: isPlaylist)
                .filter { !known.contains($0.id) && shows($0) }
            items += added
            nextToken = next
            if !added.isEmpty { return }
        }
    }

    /// A filter can leave a page empty, so this looks a little further before giving up.
    func loadUntilMatch(_ keeps: (FeedItem) -> Bool) async {
        for _ in 0..<Self.pagesToSearch {
            await waitForLoading()
            guard !Task.isCancelled, !items.contains(where: keeps), let last = items.last else { return }
            await loadMore(after: last)
        }
    }

    /// Real rows straight away. The next pages wait for the new answer, because these addresses may have expired.
    func showSavedHome() async {
        isLoading = true
        defer { isLoading = false }
        let file = savedHomeFile()
        guard let json = await offMain({ SavedHome.read(file) }) else { return }
        let (page, savedChips) = await offMain { (FeedParser.items(in: json), FeedModel.parseChips(json)) }
        guard items.isEmpty else { return }
        isHome = true
        chips = savedChips
        let fresh = SeenVideos.removing(from: page.filter(shows))
        items = FeedParser.arrangingShorts(fresh.isEmpty ? page : fresh)
    }

    /// Falls back to the page as it came, rather than showing nothing to someone who has seen it all.
    /// Returns the rows and the token for the page after the last one it read.
    private func freshHomeRows(from page: [FeedItem], token: String?) async -> ([FeedItem], String?) {
        var fresh = SeenVideos.removing(from: page)
        var nextToken = token
        var skipped = 0
        while fresh.count < Self.freshRowsWanted, skipped < Self.pagesToSkip, let token = nextToken,
              let json = try? await fetch(.continuation(token)) {
            skipped += 1
            let (more, next) = await offMain { (FeedParser.items(in: json), FeedParser.continuation(in: json)) }
            nextToken = next
            let known = Set(fresh.map(\.id))
            fresh += SeenVideos.removing(from: more).filter { !known.contains($0.id) && shows($0) }
        }
        return (fresh.isEmpty ? page : fresh, nextToken)
    }

    /// Home leaves out Mixes and members-only videos. Subscriptions keep the latter only for channels you're a member of.
    private func shows(_ item: FeedItem) -> Bool {
        switch item {
        case .playlist(let playlist):
            return !(isHome && playlist.playlistId.hasPrefix(Self.mixPrefix))
        case .video(let video, let extras):
            guard extras.isMembersOnly else { return true }
            if isHome { return false }
            if isSubscriptions { return MemberChannels.ids.contains(video.channelId ?? "") }
            return true
        default:
            return true
        }
    }

    private static let mixPrefix = "RD"

    func beginSwitching() {
        isSwitching = true
    }

    func remove(_ item: FeedItem) {
        items.removeAll { $0.id == item.id }
    }

    func removeRows(_ videoIds: Set<String>) {
        items.removeAll {
            if case .video(let video, _) = $0 { return videoIds.contains(video.videoId) }
            return false
        }
    }

    /// Moves a playlist's row and returns the edit that saves it.
    /// Nil when it's back where it was, or YouTube gave no id to save it with, and then nothing moves.
    func movePlaylistRow(from source: IndexSet, to destination: Int) -> [String: Any]? {
        guard source.count == 1, let from = source.first else { return nil }
        let to = destination > from ? destination - 1 : destination
        var rows = playlistRows
        rows.move(fromOffsets: source, toOffset: destination)
        guard to != from, let action = PlaylistActions.moveAction(for: to, in: rows.map(\.extras.setVideoId)) else { return nil }
        reorderRows(rows)
        return action
    }

    /// Anything that isn't a video keeps its place.
    private func reorderRows(_ rows: [(video: YouTubeVideo, extras: VideoExtras)]) {
        var next = rows.makeIterator()
        items = items.map { item in
            guard case .video = item, let row = next.next() else { return item }
            return .video(row.video, row.extras)
        }
    }

    /// Sorts Liked Videos. YouTube only sends them newest first and a page at a time, so this gets every page first.
    /// Returns false, and moves nothing, if a page didn't load.
    // ponytail: when this list is playing, pages its queue doesn't have yet join it in the new order.
    // Give the queue its own copy of the list if that matters.
    func sortRows(by sort: LikedSort) async -> Bool {
        if sort == .recentlyAdded, places.isEmpty { return true }
        let watchTimes: [String: Int] = await (sort == .mostPlayed ? Recap.watchTimes() : [:])
        // Nothing waits after this, so a refresh can't change the rows halfway.
        await loadAll()
        guard !Task.isCancelled, !hasMore else { return false }
        let rows = playlistRows
        if places.isEmpty {
            places = Dictionary(zip(rows.map(\.video.videoId), rows.indices), uniquingKeysWith: { first, _ in first })
        }
        reorderRows(sort.sorted(rows, places: places, watchTimes: watchTimes))
        return true
    }

    /// The largest size, which comes last. The address of one YouTube picked from a video has no "pl_c".
    private static func ownCover(in json: [String: Any]) -> String? {
        let sources = JSON.first("sources", in: JSON.first("heroImage", in: json["header"])) as? [[String: Any]]
        guard let url = sources?.last?["url"] as? String, url.contains("/pl_c/") else { return nil }
        return url
    }

    /// The newest posts from these channels. YouTube has no feed of them, so this reads each channel's tab.
    func loadPosts(ofChannels ids: [String]) async {
        struct Page: @unchecked Sendable { let json: [String: Any]? }
        loadGeneration += 1
        let generation = loadGeneration
        isLoading = true
        defer { if generation == loadGeneration { isLoading = false } }
        var pages: [Page] = []
        for start in stride(from: 0, to: ids.count, by: Self.postRequestsAtOnce) {
            let group = ids[start..<min(start + Self.postRequestsAtOnce, ids.count)]
            pages += await withTaskGroup(of: Page.self) { tasks in
                for id in group {
                    tasks.addTask { [fetch] in Page(json: try? await fetch(.browse(id, params: Self.postsTab))) }
                }
                return await tasks.reduce(into: [Page]()) { $0.append($1) }
            }
        }
        let perChannel = Self.postsPerChannel
        let found = await offMain { [pages] in pages.compactMap(\.json).flatMap { FeedParser.items(in: $0).prefix(perChannel) } }
        // A cancelled load has only some of the channels.
        guard generation == loadGeneration, !Task.isCancelled else { return }
        items = found
            .filter { if case .post = $0 { return true } else { return false } }
            .sorted { Self.age(of: $0) < Self.age(of: $1) }
        nextToken = nil
        errorText = nil
    }

    private static let postsTab = "EgVwb3N0c_IGBAoCSgA%3D"
    private static let postRequestsAtOnce = 6
    private static let postsPerChannel = 3

    private static func age(of item: FeedItem) -> Int {
        guard case .post(let post) = item else { return .max }
        return secondsAgo(post.time ?? "")
    }

    /// Reads YouTube's "3 hours ago". Text it can't read sorts last.
    static func secondsAgo(_ text: String) -> Int {
        let units = [("second", 1), ("minute", 60), ("hour", 3600), ("day", 86400), ("week", 604800), ("month", 2592000), ("year", 31536000)]
        let words = text.lowercased().split(separator: " ")
        guard let count = words.compactMap({ Int($0) }).first,
              let unit = units.first(where: { unit in words.contains { $0.hasPrefix(unit.0) } }) else { return .max }
        return count * unit.1
    }

    /// Every page of a playlist.
    static func allVideos(ofPlaylist playlistId: String) async -> [YouTubeVideo] {
        let model = FeedModel()
        await model.load(.browse(YouTubeFeeds.playlistBrowseId(playlistId)))
        await model.loadAll()
        return model.videos
    }

    /// Every page that's left.
    func loadAll() async {
        while true {
            await waitForLoading()
            guard !Task.isCancelled, hasMore, let last = items.last else { return }
            let count = items.count
            let generation = loadGeneration
            await loadMore(after: last)
            // A failed page keeps its token, so stop instead of asking again forever.
            // A refresh drops the page too, but then there are new pages to ask for.
            if items.count == count, generation == loadGeneration { return }
        }
    }

    /// Scrolling or a refresh may have asked for a page already. Also returns when the task is cancelled.
    private func waitForLoading() async {
        while isLoading, !Task.isCancelled { try? await Task.sleep(for: Self.loadingCheck) }
    }

    private static let loadingCheck = Duration.milliseconds(100)

    /// The chip YouTube marks as selected is "All", which is simply the page itself.
    nonisolated private static func parseChips(_ json: [String: Any]) -> [FeedChip] {
        guard let bar = JSON.first("feedFilterChipBarRenderer", in: json) as? [String: Any],
              let contents = bar["contents"] as? [[String: Any]] else { return [] }
        return contents.compactMap { item in
            guard let chip = item["chipCloudChipRenderer"] as? [String: Any],
                  chip["isSelected"] as? Bool != true,
                  let title = JSON.text(chip["text"]) else { return nil }
            return FeedChip(title: title, token: JSON.string("token", in: chip["navigationEndpoint"]))
        }
    }
}

enum HeaderRoute: Hashable {
    case notifications, history, settings
}

/// Woof Music's TabHeaderView: the title, then its buttons.
struct TabHeader: View {
    @State private var addTaps = 0
    @State private var historyTaps = 0
    let title: String
    /// Shows a + button when set, for the Library's new playlist.
    var onAdd: (() -> Void)?
    /// Shows the Incognito button when set, for Search.
    var incognito: Binding<Bool>?
    /// Landscape: a smaller title, with the tab's filters beside it on the same row.
    var isCompact = false
    var inline: AnyView?
    @EnvironmentObject private var session: Session
    /// How far the filters fade out at each end of their row.
    private static let filterFade: CGFloat = 24

    var body: some View {
        HStack(alignment: .center) {
            ZStack(alignment: .leading) {
                if Connectivity.shared.isOffline {
                    OfflineTitle()
                        .transition(.asymmetric(
                            insertion: .scale(scale: 0.7, anchor: .leading).combined(with: .opacity),
                            removal: .opacity
                        ))
                } else {
                    Text(title)
                        .font(isCompact ? .title2 : .largeTitle)
                        .fontWeight(.bold)
                        .transition(.blurReplace)
                }
            }
            .animation(UIAccessibility.isReduceMotionEnabled ? .easeOut(duration: 0.2) : .smooth(duration: 0.5), value: Connectivity.shared.isOffline)
            if let inline {
                ZStack(alignment: .leading) {
                    // Keeps the width when the tab's filters are empty, so the icons stay on the right.
                    Color.clear.frame(height: 0)
                    inline
                        // The chips scroll in from under the title and out under the icons.
                        .mask {
                            HStack(spacing: 0) {
                                LinearGradient(colors: [.clear, .black], startPoint: .leading, endPoint: .trailing)
                                    .frame(width: Self.filterFade)
                                Color.black
                                LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing)
                                    .frame(width: Self.filterFade)
                            }
                        }
                }
            } else {
                Spacer()
            }
            // The targets are 44 pt, so a small gap keeps the icons as far apart as they look.
            HStack(spacing: Layout.cardSpacing) {
                if let onAdd {
                    Button {
                        addTaps += 1
                        onAdd()
                    } label: {
                        Image(systemName: "plus")
                            .font(.title3)
                            .foregroundStyle(.secondary)
                            .glyphMotion(.plusTurn, trigger: addTaps)
                            .frame(width: 44, height: 44)
                            .contentShape(.rect)
                    }
                    .accessibilityLabel("New Playlist")
                }
                if let incognito {
                    Button { incognito.wrappedValue.toggle() } label: {
                        Image(systemName: "eyeglasses")
                            .font(.title3)
                            .foregroundStyle(incognito.wrappedValue ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                            .glyphMotion(incognito.wrappedValue ? .glassesOn : .glassesOff, trigger: incognito.wrappedValue)
                            .frame(width: 44, height: 44)
                            .contentShape(.rect)
                    }
                    .accessibilityLabel(incognito.wrappedValue ? "Turn Off Incognito" : "Turn On Incognito")
                    .sensoryFeedback(.selection, trigger: incognito.wrappedValue)
                }
                NavigationLink(value: HeaderRoute.notifications) {
                    Image(systemName: "bell")
                        .font(.title3)
                        .foregroundStyle(.secondary)
                        .glyphMotion(session.unseenNotifications > 0 ? .bellRing : nil, trigger: session.unseenNotifications)
                        .frame(width: 44, height: 44)
                        .overlay(alignment: .topTrailing) { badge }
                        .contentShape(.rect)
                }
                .accessibilityLabel(session.unseenNotifications > 0 ? "Notifications, \(session.unseenNotifications) unread" : "Notifications")

                NavigationLink(value: HeaderRoute.history) {
                    Image(systemName: "clock.arrow.circlepath")
                        .font(.title3)
                        .foregroundStyle(.secondary)
                        .glyphMotion(.clockBack, trigger: historyTaps)
                        .frame(width: 44, height: 44)
                        .contentShape(.rect)
                }
                .simultaneousGesture(TapGesture().onEnded { historyTaps += 1 })
                .accessibilityLabel("History")

                NavigationLink(value: HeaderRoute.settings) {
                    Avatar(url: session.account?.thumbnailUrl, size: 28)
                        .frame(width: 36, height: 36)
                        .glassEffect(.regular.interactive(), in: .circle)
                        .overlay(alignment: .topTrailing) {
                            if AppUpdate.shared.available != nil {
                                Circle()
                                    .fill(.tint)
                                    .frame(width: 10, height: 10)
                                    .overlay(Circle().stroke(Color(.systemBackground), lineWidth: 2))
                            }
                        }
                        .frame(width: 44, height: 44)
                        .contentShape(.rect)
                }
                .accessibilityLabel(AppUpdate.shared.available != nil ? "Settings, update available" : "Settings")
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, Layout.screenPadding)
        .padding(.vertical, isCompact ? 0 : Layout.chipSpacing)
    }

    @ViewBuilder
    private var badge: some View {
        if session.unseenNotifications > 0 {
            Text(session.unseenNotifications > 9 ? "9+" : "\(session.unseenNotifications)")
                .font(.caption2.bold().monospacedDigit())
                .foregroundStyle(.white)
                .padding(.horizontal, 4)
                .frame(minWidth: 16, minHeight: 16)
                .background(.tint, in: .capsule)
                .offset(x: -2, y: 2)
        }
    }
}

extension View {
    /// For the first screen of a tab, which shows TabHeader instead of a navigation bar.
    func tabRoot(title: String, tab: AppTab, onAdd: (() -> Void)? = nil, incognito: Binding<Bool>? = nil) -> some View {
        tabRoot(title: title, tab: tab, onAdd: onAdd, incognito: incognito) { EmptyView() }
    }

    /// The header and the tab's filters stay on top while the page scrolls under Woof Music's fade.
    func tabRoot<Filters: View>(title: String, tab: AppTab, onAdd: (() -> Void)? = nil, incognito: Binding<Bool>? = nil, @ViewBuilder filters: () -> Filters) -> some View {
        safeAreaInset(edge: .top, spacing: 0) {
            TabRootBar(title: title, onAdd: onAdd, incognito: incognito, filters: filters())
            .background {
                LinearGradient(
                    stops: [
                        .init(color: Color(.systemBackground).opacity(0.92), location: 0),
                        .init(color: Color(.systemBackground).opacity(0.7), location: 0.6),
                        .init(color: Color(.systemBackground).opacity(0), location: 1)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .padding(.bottom, -Layout.headerFadeOverhang)
                .ignoresSafeArea(edges: .top)
                .allowsHitTesting(false)
            }
        }
            .toolbar(.hidden, for: .navigationBar)
            .modifier(TabDestinations(tab: tab))
    }
}

/// The header and filters of a tab: stacked upright, one row in landscape so the page keeps its height.
private struct TabRootBar<Filters: View>: View {
    let title: String
    let onAdd: (() -> Void)?
    let incognito: Binding<Bool>?
    let filters: Filters
    @Environment(\.verticalSizeClass) private var verticalSizeClass

    // Filters ask YouTube for a new page, which can't happen offline.
    private var showsFilters: Bool { !Connectivity.shared.isOffline }

    var body: some View {
        if verticalSizeClass == .compact {
            TabHeader(title: title, onAdd: onAdd, incognito: incognito, isCompact: true, inline: showsFilters ? AnyView(filters) : nil)
        } else {
            VStack(spacing: 0) {
                TabHeader(title: title, onAdd: onAdd, incognito: incognito)
                if showsFilters { filters }
            }
        }
    }
}

/// Woof Music's FilterChipBar.
struct FilterChips: View {
    let titles: [String]
    let selected: String?
    let onTap: (String) -> Void

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: Layout.chipSpacing) {
                ForEach(titles, id: \.self) { title in
                    Button {
                        onTap(title)
                    } label: {
                        Text(title)
                            .font(.subheadline)
                            .fontWeight(.medium)
                            .foregroundStyle(selected == title ? Color.white : Color.primary)
                            .padding(.horizontal, Layout.screenPadding)
                            .padding(.vertical, Layout.rowPadding)
                            .frame(minHeight: Layout.controlHeight)
                            .background {
                                if selected == title {
                                    Capsule().fill(.tint)
                                } else {
                                    Capsule().fill(Color(.systemGray5))
                                }
                            }
                            .contentShape(.capsule)
                    }
                    .buttonStyle(ZoomPressStyle())
                }
            }
            .animation(.smooth(duration: 0.25), value: selected)
            .padding(.horizontal, Layout.screenPadding)
            .padding(.vertical, Layout.chipSpacing)
        }
        .sensoryFeedback(.selection, trigger: selected)
    }
}

struct HomeView: View {
    @EnvironmentObject private var session: Session
    @State private var model = FeedModel()
    @State private var history = FeedModel()
    @State private var wasInBackground = false
    @State private var selectedChip: String?
    @ObservedObject private var twitchLive = TwitchLive.shared
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.verticalSizeClass) private var verticalSizeClass

    var body: some View {
        NavigationStack {
            Group {
                if Connectivity.shared.isOffline {
                    OfflinePage()
                } else if verticalSizeClass == .compact {
                    // Landscape: the extras keep a column of their own and the feed scrolls beside it as rows.
                    HStack(alignment: .top, spacing: 0) {
                        if !showsStreams {
                            ScrollView {
                                VStack(alignment: .leading, spacing: 0) { extras(thumbWidth: Layout.videoSmall) }
                            }
                            .scrollIndicators(.hidden)
                            .frame(width: Layout.sideColumnWidth)
                        }
                        feed(isCompact: true) {
                            if showsStreams { streams } else { Color.clear.frame(height: Layout.sideFeedTopGap) }
                        }
                    }
                } else {
                    feed(isCompact: false) {
                        if showsStreams { streams } else { extras(thumbWidth: Layout.videoMedium) }
                    }
                }
            }
            .tabRoot(title: AppTab.home.title, tab: .home) {
                if !model.chips.isEmpty || !model.isLoading {
                    FilterChips(titles: [Self.streamsChip] + model.chips.map(\.title), selected: selectedChip, onTap: tapChip)
                } else {
                    LoadingChips()
                }
            }
            // Separate tasks, so each part of the page appears as soon as its own answer arrives.
            .task { await session.refreshUnseenNotifications() }
            .task {
                guard !model.didLoadFresh else { return }
                if model.items.isEmpty { await model.showSavedHome() }
                await model.load(.browse(YouTubeFeeds.home))
            }
            .task { if history.items.isEmpty { await history.load(.browse(YouTubeFeeds.history)) } }
            // Here and not in Live Now: an empty section draws nothing, so its task never runs.
            .task { await twitchLive.refresh() }
            // Back online: the page loaded while offline only holds errors.
            .onChange(of: Connectivity.shared.isOffline) { if !Connectivity.shared.isOffline { Task { await reload() } } }
            .onChange(of: scenePhase) {
                // Control Center only makes the app inactive, which changes nothing.
                if scenePhase == .background { wasInBackground = true }
                if scenePhase == .active, wasInBackground {
                    wasInBackground = false
                    Task { await history.load(.browse(YouTubeFeeds.history)) }
                }
            }
        }
    }

    private func feed<Header: View>(isCompact: Bool, @ViewBuilder header: @escaping () -> Header) -> some View {
        FeedContent(
            model: model, retry: { await reload() },
            isCompact: isCompact,
            keeps: feedFilter(hiding: Set(quickPicks.map(\.video.videoId))),
            loading: isCompact ? .compact : .home,
            // A short Home can fit whole in Quick Picks, which isn't "Nothing Here".
            hidesEmptyState: showsStreams ? !twitchStreams.isEmpty : selectedChip == nil && !model.items.isEmpty,
            header: header
        )
    }

    // ponytail: Twitch first, then YouTube's live videos; YouTube's viewer counts are text, so the two aren't sorted together.
    private var streams: some View {
        ForEach(twitchStreams) { channel in
            TwitchStreamRow(channel: channel)
                .padding(.horizontal, Layout.screenPadding)
                .padding(.vertical, Layout.rowSpacing)
        }
    }

    @ViewBuilder
    private func extras(thumbWidth: CGFloat) -> some View {
        RecapHomeCard {
            JumpBackInCard(history: history, thumbWidth: thumbWidth)
        }
        if selectedChip == nil {
            QuickPicksSection(picks: quickPicks)
            LiveNowSection(streams: twitchLive.channels.map { ($0, false) } + twitchLive.suggested.map { ($0, true) })
        }
    }

    private func reload() async {
        selectedChip = nil
        async let feed: Void = model.load(.browse(YouTubeFeeds.home))
        async let watched: Void = history.load(.browse(YouTubeFeeds.history))
        async let streams: Void = TwitchLive.shared.refresh(force: true)
        _ = await (feed, watched, streams)
    }

    /// Tapping the selected chip clears it.
    /// Ours, not YouTube's: only what's live, on Twitch and YouTube.
    private static let streamsChip = "Streams"
    private static let isLive: (FeedItem) -> Bool = {
        if case .video(let video, _) = $0 { return video.isLive } else { return false }
    }

    private var showsStreams: Bool { selectedChip == Self.streamsChip }
    private var quickPicks: [(video: YouTubeVideo, isPinned: Bool)] {
        QuickPicksSection.picks(from: model.items, pinned: QuickPins.shared.videos)
    }

    /// Without a filter, Quick Picks' videos leave the rows below, so none shows twice.
    private func feedFilter(hiding pickIds: Set<String>) -> ((FeedItem) -> Bool)? {
        if showsStreams { return Self.isLive }
        guard selectedChip == nil else { return nil }
        return { !pickIds.contains($0.id) }
    }
    private var twitchStreams: [TwitchChannel] { twitchLive.channels + twitchLive.suggested }

    private func tapChip(_ title: String) {
        let isSelected = selectedChip == title
        // Filters what's already here, so it asks YouTube for nothing.
        if title == Self.streamsChip {
            let wasYouTubeChip = selectedChip != nil && !showsStreams
            selectedChip = isSelected ? nil : title
            if wasYouTubeChip {
                model.beginSwitching()
                Task { await model.load(.browse(YouTubeFeeds.home), keepChips: true) }
            }
            if !isSelected { Task { await twitchLive.refresh() } }
            return
        }
        selectedChip = isSelected ? nil : title
        let token = model.chips.first { $0.title == title }?.token
        model.beginSwitching()
        Task {
            if !isSelected, let token {
                await model.load(.continuation(token), keepChips: true)
            } else {
                await model.load(.browse(YouTubeFeeds.home), keepChips: true)
            }
        }
    }
}

/// A quick way back in: the latest unfinished video. History keeps the full list.
private struct JumpBackInCard: View {
    let history: FeedModel
    var thumbWidth = Layout.videoMedium
    @Environment(Router.self) private var router
    @EnvironmentObject private var settings: AppSettings
    private static let playSize = HeaderRoundIcon.primarySize

    private var main: (video: YouTubeVideo, extras: VideoExtras)? { history.unfinished.first }

    var body: some View {
        Group {
            if history.items.isEmpty, history.isLoading {
                loading
            } else if let main {
                VStack(alignment: .leading, spacing: Layout.rowSpacing) {
                    Text("Jump Back In").font(.title3.bold())
                    resumeRow(main)
                }
                .padding(Layout.rowSpacing)
                .homeCardBackground()
            }
        }
        .onChange(of: router.current?.videoId) { _, videoId in
            if videoId == nil { Task { await history.load(.browse(YouTubeFeeds.history)) } }
        }
    }

    private func resumeRow(_ main: (video: YouTubeVideo, extras: VideoExtras)) -> some View {
        Button { resume(main) } label: {
            HStack(spacing: Layout.rowSpacing) {
                Thumbnail(url: main.video.thumbnailURL, videoId: main.video.videoId, isShort: main.video.isShort)
                    .overlay { WatchProgressLine(video: main.video, extras: main.extras) }
                    .deArrowMark(main.video.videoId, size: 26)
                    .clipShape(.rect(cornerRadius: Layout.tileRadius))
                    .videoZoomSource(main.video.videoId)
                    .coverMarks(main.video.videoId)
                    .frame(width: thumbWidth)
                VStack(alignment: .leading, spacing: Layout.cardSpacing) {
                    VideoTitle(video: main.video)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                    Text(timeLeft(main))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                HeaderRoundIcon(systemImage: "play.fill", primary: settings.accentColor)
            }
            .contentShape(.rect)
        }
        .buttonStyle(ZoomPressStyle(scale: 0.98))
        .accessibilityLabel("Resume \(main.video.title), \(timeLeft(main))")
        .videoMenu(main.video, background: AnyShapeStyle(Color(.secondarySystemBackground)))
    }

    private func timeLeft(_ entry: (video: YouTubeVideo, extras: VideoExtras)) -> String {
        guard let duration = entry.video.durationSeconds,
              let progress = entry.extras.progress ?? WatchPositions.progress(of: entry.video) else { return "Continue" }
        return "\(max(1, Int((1 - progress) * Double(duration) / 60))) min left"
    }

    private func resume(_ entry: (video: YouTubeVideo, extras: VideoExtras)) {
        if let duration = entry.video.durationSeconds, let progress = entry.extras.progress {
            WatchPositions.seed(videoId: entry.video.videoId, time: progress * Double(duration))
        }
        router.openVideo(entry.video)
    }

    private var loading: some View {
        VStack(alignment: .leading, spacing: Layout.rowSpacing) {
            ShimmerBlock(width: 120, height: 22)
            HStack(spacing: Layout.rowSpacing) {
                ShimmerFill(radius: Layout.tileRadius)
                    .aspectRatio(Layout.videoAspect, contentMode: .fit)
                    .frame(width: thumbWidth)
                VStack(alignment: .leading, spacing: Layout.cardSpacing) {
                    LoadingLine(height: 14)
                    LoadingLine(height: 14, shortBy: 20)
                    LoadingLine(height: 11, shortBy: 40)
                }
                ShimmerBlock(width: Self.playSize, height: Self.playSize, radius: Self.playSize / 2)
            }
        }
        .padding(Layout.rowSpacing)
        .homeCardBackground()
        .shimmerClock()
        .accessibilityHidden(true)
    }
}

/// The followed Twitch channels that are live, then suggested ones, as faces in one sideways row.
private struct LiveNowSection: View {
    let streams: [(channel: TwitchChannel, isSuggested: Bool)]
    @Environment(Router.self) private var router

    /// How far each place in the row leans, in degrees. They look random, but a place always leans the same way,
    /// so faces don't jump when the row redraws. The first two lean apart, so even a short row goes both ways.
    private static let tilts: [(face: Double, label: Double)] = [(-7, 5), (4, -9), (9, 3), (-3, 8), (6, -5), (-10, -4), (3, 7)]

    var body: some View {
        if !streams.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                SectionTitle(title: "Live Now")
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(alignment: .top, spacing: Layout.menuRowSpacing) {
                        ForEach(Array(streams.enumerated()), id: \.element.channel.id) { index, stream in
                            let tilt = Self.tilts[index % Self.tilts.count]
                            Button { router.play(stream.channel.video) } label: {
                                LiveFace(channel: stream.channel, isSuggested: stream.isSuggested, faceTilt: tilt.face, labelTilt: tilt.label)
                            }
                                .buttonStyle(ZoomPressStyle(scale: 0.96))
                                .accessibilityLabel("Watch \(stream.channel.name) live, \(stream.channel.game)")
                                .accessibilityHint(stream.isSuggested ? "Suggested, not followed" : "")
                        }
                    }
                    // Room for the tilted faces and their shadows. With the space below it, the bottom makes `sectionGap`.
                    .padding(.bottom, Layout.chipSpacing)
                    .markRoom()
                }
                .contentMargins(.horizontal, Layout.screenPadding, for: .scrollContent)
                .takesBackMarkRoom()
            }
            .padding(.bottom, Layout.sectionGap - Layout.chipSpacing)
        }
    }
}

/// A live streamer's face as a sticker, with a LIVE sticker across the bottom.
private struct LiveFace: View {
    let channel: TwitchChannel
    /// From a channel you don't follow: white instead of red, like its card's LIVE sticker.
    let isSuggested: Bool
    let faceTilt: Double
    let labelTilt: Double
    private static let size: CGFloat = 56
    private static let edge: CGFloat = 4

    private var status: VideoStatus? {
        VideoStatus(video: channel.video, extras: VideoExtras(isSuggestedStream: isSuggested))
    }

    var body: some View {
        VStack(spacing: Layout.rowSpacing) {
            CachedImage(url: channel.avatar, maxPixels: 168)
                .frame(width: Self.size, height: Self.size)
                .clipShape(.circle)
                .padding(Self.edge)
                .background(.white, in: .circle)
                .stickerShadow()
                .rotationEffect(.degrees(faceTilt))
                .statusSticker(status, size: 12, tilt: labelTilt)
            Text(channel.name)
                .font(.caption.weight(.semibold))
                .lineLimit(1)
                .frame(width: Self.size + Self.edge * 2)
        }
    }
}

/// The shape of the filter row while Home loads.
private struct LoadingChips: View {
    var body: some View {
        HStack(spacing: Layout.chipSpacing) {
            ForEach([56, 84, 70, 92], id: \.self) { width in
                ShimmerBlock(width: CGFloat(width), height: Layout.controlHeight, radius: Layout.controlHeight / 2)
            }
        }
        .padding(.horizontal, Layout.screenPadding)
        .padding(.vertical, Layout.chipSpacing)
        .shimmerClock()
        .accessibilityHidden(true)
    }
}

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

/// A ScrollView like Woof Music's pages: a List row fires every link inside it at once.
struct FeedContent<Header: View>: View {
    let model: FeedModel
    let retry: () async -> Void
    var isCompact = false
    /// Leaves out what a filter doesn't want.
    var keeps: ((FeedItem) -> Bool)?
    /// What the loading rows look like, when it isn't simply a list of videos.
    var loading: LoadingKind?
    /// Shorts in a two-column grid at the big size, when a filter shows only Shorts.
    var shortsGrid = false
    /// Set when the header already fills the page, so "Nothing Here" stays away.
    var hidesEmptyState = false
    /// Live Twitch streams slotted in among the rows, one after every few.
    var mixedIn: [TwitchChannel] = []
    @ViewBuilder let header: () -> Header

    private var loadingKind: LoadingKind { loading ?? (isCompact ? .compact : .videos) }

    /// Woof Music's filters: loading rows at once, then the new rows fade up into place.
    private var shownIds: [String] {
        (keeps.map { model.items.filter($0) } ?? model.items).map(\.id)
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                header()
                if model.isSwitching {
                    LoadingRows(kind: loadingKind, shortsGrid: shortsGrid).transition(.opacity)
                } else {
                    if shownIds.isEmpty, !hidesEmptyState {
                        emptyState
                    }
                    FeedRows(model: model, isCompact: isCompact, shortsGrid: shortsGrid, keeps: keeps, mixedIn: mixedIn)
                }
            }
            .animation(.smooth(duration: 0.4), value: shownIds)
            .animation(.smooth(duration: 0.3), value: model.isSwitching)
        }
        .tappingRefresh { await retry() }
    }

    @ViewBuilder
    private var emptyState: some View {
        if model.isLoading {
            LoadingRows(kind: loadingKind, shortsGrid: shortsGrid)
        } else {
            ContentUnavailableView {
                if model.errorText != nil {
                    PupLabel(title: "Couldn't Load", page: .error)
                } else if model.isSearch {
                    Label("No Results", systemImage: "magnifyingglass")
                } else {
                    Label("Nothing Here", systemImage: "play.rectangle")
                }
            } description: {
                Text(model.errorText ?? (keeps == nil ? "YouTube returned nothing here." : "Nothing here matches this filter."))
            } actions: {
                Button("Try Again") { Task { await retry() } }
                    .buttonStyle(.bordered)
            }
            .padding(.vertical, 48)
        }
    }
}

struct FeedRows: View {
    let model: FeedModel
    var isCompact = false
    var shortsGrid = false
    var keeps: ((FeedItem) -> Bool)?
    var mixedIn: [TwitchChannel] = []
    @Environment(Router.self) private var router
    /// One mixed-in card after this many rows. A Shorts shelf is one row.
    private static let mixEvery = 5

    var body: some View {
        let shown = keeps.map { model.items.filter($0) } ?? model.items
        ForEach(Array(shown.enumerated()), id: \.element.id) { index, item in
            row(item)
                .transition(.asymmetric(insertion: .opacity.combined(with: .offset(y: 24)), removal: .opacity))
                .onScrollVisibilityChange(threshold: 0.6) { isVisible in
                    if isVisible, model.isHome { SeenVideos.mark(item) }
                }
                .task {
                    // The next page follows the last row shown, which a filter can move up.
                    if item.id == shown.last?.id, let last = model.items.last { await model.loadMore(after: last) }
                }
            if let channel = mixed(after: index) {
                TwitchStreamRow(channel: channel)
                    .padding(.horizontal, Layout.screenPadding)
                    .padding(.vertical, isCompact ? Layout.rowPadding : Layout.rowSpacing)
                    .transition(.opacity)
            }
        }
    }

    private func mixed(after index: Int) -> TwitchChannel? {
        let count = index + 1
        guard count % Self.mixEvery == 0, count / Self.mixEvery <= mixedIn.count else { return nil }
        return mixedIn[count / Self.mixEvery - 1]
    }

    @ViewBuilder
    private func row(_ item: FeedItem) -> some View {
        switch item {
        case .video(let video, let extras):
            VideoButton(video: video, extras: extras, isCompact: isCompact, onRemove: { model.remove(item) })
                .padding(.horizontal, Layout.screenPadding)
                .padding(.vertical, isCompact ? Layout.rowPadding : Layout.rowSpacing)
        case .shorts(let title, let videos):
            ShortsShelf(title: title ?? "Shorts", videos: videos, isGrid: shortsGrid)
        case .shelf(let title, let videos):
            VideoShelf(title: title, videos: videos)
        case .post(let post):
            PostRow(post: post)
                .padding(.horizontal, Layout.screenPadding)
                .padding(.vertical, Layout.rowSpacing)
        case .playlist(let playlist):
            ZoomLink {
                PlaylistPage(title: playlist.title, playlistId: playlist.playlistId)
            } label: {
                MediaListRow(url: playlist.thumbnailURL, title: playlist.title, subtitle: playlist.videoCountText)
            }
            .buttonStyle(ZoomPressStyle(scale: 0.98))
            .padding(.horizontal, Layout.screenPadding)
        case .channel(let channel):
            if let id = channel.channelId {
                Button {
                    router.openChannelPage(id)
                } label: {
                    ChannelRow(channel: channel)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(.rect)
                }
                .buttonStyle(ZoomPressStyle(scale: 0.98))
                .padding(.horizontal, Layout.screenPadding)
                .padding(.vertical, Layout.rowPadding)
            }
        }
    }
}

struct VideoButton: View {
    let video: YouTubeVideo
    var extras = VideoExtras()
    var isCompact = false
    var isNarrow = false
    var onRemove: (() -> Void)?
    var onRemoveFromPlaylist: (() -> Void)?
    var onSelect: (() -> Void)?
    var onPlay: (() -> Void)?
    @Environment(Router.self) private var router

    private func play() {
        if let onPlay {
            onPlay()
        } else {
            router.openVideo(video)
        }
    }

    var body: some View {
        Group {
            if isCompact {
                Button(action: play) {
                    CompactVideoRow(video: video, extras: extras)
                }
                .buttonStyle(ZoomPressStyle(scale: 0.98))
            } else {
                VideoRow(video: video, extras: extras, isNarrow: isNarrow, onPlay: play)
            }
        }
        .videoMenu(video, feedback: extras.feedback, collaborators: extras.collaborators, onRemove: onRemove, onRemoveFromPlaylist: onRemoveFromPlaylist, onSelect: onSelect)
    }
}

/// Separate buttons rather than one around the whole row, so the avatar can open the channel.
struct VideoRow: View {
    let video: YouTubeVideo
    var extras = VideoExtras()
    var isNarrow = false
    let onPlay: () -> Void
    @Environment(Router.self) private var router

    private var stats: String {
        [video.viewCountText, video.publishedTimeText]
            .compactMap { $0 }
            .joined(separator: " · ")
    }

    /// Past the notch when there's a picture, near the edge when there isn't.
    private var textInset: CGFloat { hasAvatar ? CoverNotch.textInset : Layout.rowSpacing }

    private var hasAvatar: Bool {
        extras.collaborators.count > 1 || video.channelAvatarURL != nil
    }

    private var status: VideoStatus? { VideoStatus(video: video, extras: extras) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button(action: onPlay) {
                Thumbnail(url: video.thumbnailURL, videoId: video.videoId, isShort: video.isShort)
                    .overlay { WatchProgressLine(video: video, extras: extras) }
                    // The title makes room for the length in the same corner.
                    .overlay(alignment: .bottomLeading) {
                        HStack(alignment: .bottom, spacing: 0) {
                            CoverTitle(video: video, leading: textInset)
                            Spacer(minLength: 0)
                            VideoBadge(video: video, extras: extras)
                        }
                    }
                    .deArrowMark(video.videoId)
                    .clipShape(.rect(cornerRadius: Layout.tileRadius))
                    .notched(isOn: hasAvatar)
                    .videoZoomSource(video.videoId)
                    .coverMarks(video.videoId, status: status, isCompact: isNarrow, hasPicture: hasAvatar)
            }
            .buttonStyle(ZoomPressStyle(scale: 0.98))
            .notchAvatar {
                avatar.statusSticker(hasAvatar ? status : nil, tilt: StickerLabel.mixedTilt(for: video.videoId))
            }
            // Above the lines under it, so the picture's lower half still opens the channel.
            .zIndex(1)
            // Side by side rather than nested, so a tap on Like doesn't also play the video.
            HStack(spacing: Layout.chipSpacing) {
                Button(action: onPlay) {
                    VStack(alignment: .leading, spacing: 2) {
                        if let channel = video.channelTitle {
                            Text(channel)
                                .font(.caption.weight(.semibold))
                                .lineLimit(1)
                        }
                        Text(stats)
                            .font(.caption)
                            .lineLimit(1)
                    }
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: hasAvatar ? CoverNotch.radius : 0, alignment: .topLeading)
                    .contentShape(.rect)
                }
                .buttonStyle(ZoomPressStyle(scale: 0.98))
                // Kept apart from the cover, so the capsule doesn't touch it.
                // Twitch has no likes.
                if !isNarrow, !video.videoId.hasPrefix(Twitch.videoIdPrefix) {
                    VoteButtons(videoId: video.videoId).fixedSize().padding(.top, Layout.rowPadding)
                }
            }
            .padding(.leading, textInset)
            .padding(.trailing, Layout.rowPadding)
            .padding(.top, Layout.cardSpacing)
        }
    }

    @ViewBuilder
    private var avatar: some View {
        if extras.collaborators.count > 1 {
            Menu {
                ForEach(extras.collaborators) { creator in
                    Button(creator.name, systemImage: "person.crop.circle") {
                        router.openChannel(creator.channelId)
                    }
                }
            } label: {
                AvatarStack(urls: extras.collaborators.map(\.avatar), size: CoverNotch.size)
                    .contentShape(.rect)
            }
            .accessibilityLabel("Creators")
        } else if let url = video.channelAvatarURL {
            if let id = video.channelId {
                Button {
                    router.openChannel(id)
                } label: {
                    Avatar(url: url, size: CoverNotch.size)
                }
                .buttonStyle(ZoomPressStyle())
                .accessibilityLabel("Open \(video.channelTitle ?? "Channel")")
            } else {
                Avatar(url: url, size: CoverNotch.size)
            }
        }
    }
}

/// LIVE, UPCOMING, or New for a video from a channel you follow, published under a day ago and not started yet.
/// Red for a live channel you follow, white for one you don't, green for New.
struct VideoStatus {
    /// Dark enough for white text on it.
    static let liveRed = Color(hex: 0xd70015)
    static let dark = Color(hex: 0x1c1c1e)

    let text: String
    let fill: Color
    let ink: Color
    /// UPCOMING is too wide for a channel's picture: it would cover the text beside it, so it stays on the cover.
    private(set) var fitsPicture = true

    @MainActor
    init?(video: YouTubeVideo, extras: VideoExtras) {
        let ids = Subscriptions.shared.ids
        let isFollowed = video.isTwitch
            ? !extras.isSuggestedStream
            : video.channelId.map { ids.contains($0) } == true || extras.collaborators.contains { ids.contains($0.channelId) }
        if video.isLive {
            text = "LIVE"
            fill = isFollowed ? Self.liveRed : Color.white
            ink = isFollowed ? Color.white : Color.black
        } else if extras.isUpcoming {
            text = "UPCOMING"
            fitsPicture = false
            fill = Self.dark
            ink = Color.white
        } else if video.isRecent, isFollowed, extras.progress == nil, WatchPositions.progress(of: video) == nil {
            text = "New"
            fill = Color(hex: 0x30d158)
            ink = Color.black
        } else {
            return nil
        }
    }
}

/// The video's stickers on its cover's top corners: Downloaded on the right, and on the left the status,
/// unless it's on the channel's picture.
private struct CoverMarks: View {
    let videoId: String
    let status: VideoStatus?
    let isCompact: Bool
    let hasRowAvatar: Bool
    @AppStorage(DeArrow.enabledKey) private var isDeArrowOn = false

    /// How far they hang over the edge. A card's long-press copy stops 6 points out, so any more would be cut off there.
    private static let overhang: CGFloat = 5
    /// DeArrow's corner button is under the status, so the status moves past it.
    private static let deArrowRoom: CGFloat = 40

    private var leading: CGFloat { isDeArrowOn && !Twitch.isTwitch(videoId) ? Self.deArrowRoom : -Self.overhang }

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            if let status {
                StickerLabel(
                    text: status.text,
                    fill: status.fill,
                    ink: status.ink,
                    size: isCompact ? 11 : 14,
                    style: isCompact ? .caption2 : .caption
                )
                .fixedSize()
                .rotationEffect(.degrees(StickerLabel.tilt))
            }
            // A channel picture on the cover's right edge leaves that corner no room, so both go on the left.
            if !hasRowAvatar { Spacer(minLength: 0) }
            DownloadedBadge(videoId: videoId, isCompact: isCompact)
            if hasRowAvatar { Spacer(minLength: 0) }
        }
        .padding(.leading, leading)
        .padding([.top, .trailing], -Self.overhang)
        .allowsHitTesting(false)
    }
}

extension View {
    /// Goes after the cover's corners and notch are cut, or they'd cut the stickers too.
    /// In a sideways row, also use `markRoom` and `takesBackMarkRoom`.
    /// `hasPicture` is for cards and `hasRowAvatar` for rows. With either, also use `statusSticker` on the channel's picture.
    func coverMarks(
        _ videoId: String, status: VideoStatus? = nil, isCompact: Bool = false, hasPicture: Bool = false, hasRowAvatar: Bool = false
    ) -> some View {
        let isOnPicture = (hasPicture || hasRowAvatar) && status?.fitsPicture == true
        return overlay(alignment: .top) {
            CoverMarks(videoId: videoId, status: isOnPicture ? nil : status, isCompact: isCompact, hasRowAvatar: hasRowAvatar)
        }
    }

    /// LIVE or New as a sticker across the bottom of a channel's picture. Taps go through it to the picture.
    func statusSticker(_ status: VideoStatus?, size: CGFloat = 10, tilt: Double) -> some View {
        overlay(alignment: .bottom) {
            if let status, status.fitsPicture {
                StickerLabel(text: status.text, fill: status.fill, ink: status.ink, size: size, style: .caption2)
                    .fixedSize()
                    .rotationEffect(.degrees(tilt))
                    .offset(y: Layout.chipSpacing)
                    .allowsHitTesting(false)
            }
        }
    }

    /// Goes on a sideways row's cards: a scroll view cuts off what's above its top edge, stickers included.
    func markRoom() -> some View {
        padding(.top, Layout.markRoom)
    }

    /// Goes on the scroll view round that row, so the cards stay where they'd be without the room.
    func takesBackMarkRoom() -> some View {
        padding(.top, -Layout.markRoom)
    }
}

struct VideoBadge: View {
    let video: YouTubeVideo
    let extras: VideoExtras
    var isCompact = false

    private var text: String? {
        guard !video.isLive, !extras.isUpcoming else { return nil }
        return video.durationSeconds.flatMap { $0 > 0 ? Double($0).clockText : nil }
    }

    var body: some View {
        if let text {
            Text(text)
                .font((isCompact ? Font.caption2 : Font.caption).weight(.bold).monospacedDigit())
                .foregroundStyle(.white)
                .padding(.horizontal, isCompact ? Layout.cardSpacing : Layout.rowPadding)
                .padding(.vertical, 2)
                .background(Color.black.opacity(0.78), in: .rect(cornerRadius: Layout.rowPadding, style: .continuous))
                .padding(isCompact ? Layout.cardSpacing : Layout.rowPadding)
                .allowsHitTesting(false)
        }
    }
}

/// Ratings given from cards, so a card scrolled away and back still shows them.
@MainActor
private enum CardRatings {
    static var statuses: [String: String] = [:]
}

/// Like and Dislike under a video card, with the counts. The counts wait a moment, so rows scrolled past don't ask for them.
private struct VoteButtons: View {
    let videoId: String
    @AppStorage(DislikeCounts.enabledKey) private var showsCounts = true
    @Environment(Router.self) private var router
    @State private var votes: VoteCounts?
    @State private var status = "INDIFFERENT"
    @State private var likeTaps = 0
    @State private var dislikeTaps = 0

    private var isLiked: Bool { status == "LIKE" }
    private var isDisliked: Bool { status == "DISLIKE" }

    var body: some View {
        HStack(spacing: 0) {
            Button {
                likeTaps += 1
                rate(isLiked ? "INDIFFERENT" : "LIKE")
            } label: {
                vote(icon: isLiked ? "hand.thumbsup.fill" : "hand.thumbsup",
                     count: votes.map { $0.likes + (isLiked ? 1 : 0) }, isActive: isLiked)
                    .glyphMotion(isLiked ? .like(emojis: []) : .deflate, trigger: likeTaps)
            }
            .accessibilityLabel("Like")
            .accessibilityValue(votes.map { "\($0.likes.compactText)" } ?? "")
            .accessibilityAddTraits(isLiked ? .isSelected : [])
            Divider().frame(height: 14)
            Button {
                dislikeTaps += 1
                rate(isDisliked ? "INDIFFERENT" : "DISLIKE")
            } label: {
                vote(icon: isDisliked ? "hand.thumbsdown.fill" : "hand.thumbsdown",
                     count: votes.map { $0.dislikes + (isDisliked ? 1 : 0) }, isActive: isDisliked)
                    .glyphMotion(isDisliked ? .dislike : .rise, trigger: dislikeTaps)
            }
            .accessibilityLabel("Dislike")
            .accessibilityValue(votes.map { "\($0.dislikes.compactText)" } ?? "")
            .accessibilityAddTraits(isDisliked ? .isSelected : [])
        }
        // The player's like capsule, smaller.
        .glassEffect(.regular.interactive(), in: .capsule)
        .sensoryFeedback(.impact(weight: .light), trigger: status)
        .task(id: videoId) {
            status = CardRatings.statuses[videoId] ?? "INDIFFERENT"
            guard showsCounts else { return }
            votes = DislikeCounts.cached(videoId: videoId)
            guard votes == nil else { return }
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }
            votes = await DislikeCounts.votes(videoId: videoId)
        }
    }

    private func vote(icon: String, count: Int?, isActive: Bool) -> some View {
        HStack(spacing: Layout.cardSpacing) {
            Image(systemName: icon)
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(isActive ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary))
            if showsCounts {
                Text(count?.compactText ?? "–")
                    .font(.caption.weight(.semibold).monospacedDigit())
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, Layout.chipSpacing + Layout.cardSpacing)
        .frame(height: Self.height)
        // Reaches 44 pt, using the space around the capsule.
        .contentShape(Rectangle().inset(by: -(44 - Self.height) / 2))
    }

    private static let height: CGFloat = 32

    private func rate(_ new: String) {
        let previous = status
        status = new
        CardRatings.statuses[videoId] = new
        Task {
            do {
                try await YouTubeAPI.setLike(new, videoId: videoId)
            } catch {
                status = previous
                CardRatings.statuses[videoId] = previous
                router.actionMessage = error.localizedDescription
            }
        }
    }
}


/// How much of the video was watched, along the bottom of its thumbnail.
struct WatchProgressLine: View {
    let video: YouTubeVideo
    let extras: VideoExtras

    var body: some View {
        if let progress = extras.progress ?? WatchPositions.progress(of: video) {
            GeometryReader { geometry in
                VStack(spacing: 0) {
                    Spacer(minLength: 0)
                    Rectangle()
                        .fill(.tint)
                        .frame(width: geometry.size.width * progress, height: 3)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .allowsHitTesting(false)
        }
    }
}

/// The channel's picture across the right edge of a row's cover, half on it and half off.
/// The row's HStack keeps `Layout.rowSpacing` between them, which this takes back.
/// It's centered on that edge, so rows with it put the duration in the bottom-left corner.
struct RowAvatar: View {
    let url: String?
    let videoId: String
    var status: VideoStatus?

    static let size = Layout.avatarSmall
    static let overlap = size / 2 + Layout.rowSpacing

    var body: some View {
        Avatar(url: url, size: Self.size)
            .statusSticker(status, tilt: StickerLabel.mixedTilt(for: videoId))
            .padding(.leading, -Self.overlap)
    }
}

/// A round cut in a cover for the channel's picture, with a gap all round: on the bottom-left corner
/// of cards, where the picture sits half on the cover and half under it, and on the right edge of rows.
enum CoverNotch {
    static let size = Layout.avatarSmall
    static let gap: CGFloat = 3
    static let radius = size / 2 + gap
    /// From the cover's left edge to the picture, on cards.
    static let inset = Layout.rowPadding
    /// Where a card's title and the lines under the cover start, past the notch.
    static let textInset = inset + size / 2 + radius + Layout.rowPadding

    enum Place { case bottomLeading, trailing }

    struct Cut: Shape {
        let place: Place

        func path(in rect: CGRect) -> Path {
            let center = place == .bottomLeading
                ? CGPoint(x: rect.minX + CoverNotch.inset + CoverNotch.size / 2, y: rect.maxY)
                : CGPoint(x: rect.maxX, y: rect.midY)
            var path = Path(rect)
            path.addEllipse(in: CGRect(x: center.x - CoverNotch.radius, y: center.y - CoverNotch.radius, width: CoverNotch.radius * 2, height: CoverNotch.radius * 2))
            return path
        }
    }
}

extension View {
    func notched(_ place: CoverNotch.Place = .bottomLeading, isOn: Bool = true) -> some View {
        mask {
            if isOn {
                CoverNotch.Cut(place: place).fill(style: FillStyle(eoFill: true))
            } else {
                Rectangle()
            }
        }
    }

    /// The channel's picture in a card's notch, half on the cover and half under it.
    func notchAvatar<Picture: View>(@ViewBuilder _ picture: () -> Picture) -> some View {
        overlay(alignment: .bottomLeading) {
            picture()
                .padding(.leading, CoverNotch.inset)
                .offset(y: CoverNotch.size / 2)
        }
    }
}

/// A card's title on the video, next to the notch. A shadow keeps it legible, so the cover needs no fade.
struct CoverTitle: View {
    let video: YouTubeVideo
    var font = Font.subheadline.weight(.semibold)
    var leading = CoverNotch.textInset

    var body: some View {
        VideoTitle(video: video)
            .font(font)
            .foregroundStyle(.white)
            .lineLimit(1)
            .multilineTextAlignment(.leading)
            .shadow(color: .black.opacity(0.85), radius: 1, y: 1)
            .shadow(color: .black.opacity(0.55), radius: 5)
            .padding(.leading, leading)
            .padding([.trailing, .bottom], Layout.chipSpacing)
            .allowsHitTesting(false)
    }
}

extension EnvironmentValues {
    /// Compact rows put the channel's picture on the cover's edge, as on the History page.
    @Entry var showsRowAvatars = false
}

/// Woof Music's playlist row, with a 16:9 cover.
struct CompactVideoRow: View {
    let video: YouTubeVideo
    var extras = VideoExtras()
    @Environment(\.showsRowAvatars) private var showsAvatar
    @State private var avatar: String?

    private var status: VideoStatus? { VideoStatus(video: video, extras: extras) }

    var body: some View {
        HStack(spacing: Layout.rowSpacing) {
            VideoCover(video: video, maxPixels: 336)
                .frame(width: Layout.videoSmall, height: Layout.videoSmall / Layout.videoAspect)
                .overlay { WatchProgressLine(video: video, extras: extras) }
                .deArrowMark(video.videoId, size: 24)
                // The channel's picture takes the right edge, so this moves to the bottom left.
                .overlay(alignment: showsAvatar ? .bottomLeading : .bottomTrailing) {
                    VideoBadge(video: video, extras: extras, isCompact: true)
                }
                .clipShape(.rect(cornerRadius: Layout.cardRadius, style: .continuous))
                .notched(.trailing, isOn: showsAvatar)
                .videoZoomSource(video.videoId)
                .coverMarks(video.videoId, status: status, isCompact: true, hasRowAvatar: showsAvatar)
            if showsAvatar {
                RowAvatar(url: avatar ?? video.channelAvatarURL, videoId: video.videoId, status: status)
                    .padding(.trailing, -Layout.rowSpacing / 2)
            }
            VStack(alignment: .leading, spacing: 2) {
                VideoTitle(video: video)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                if let channel = video.channelTitle {
                    Text(channel)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 0)
        }
        .contentShape(.rect)
        .task(id: showsAvatar) {
            if showsAvatar, video.channelAvatarURL == nil { avatar = await ShortAvatars.url(of: video.videoId) }
        }
    }
}

/// What a feed is about to show.
enum LoadingKind {
    case videos, compact, home, shorts, posts
}

/// The shape of the feed while it loads, so the page doesn't jump when the videos arrive.
struct LoadingRows: View {
    var kind = LoadingKind.videos
    /// Two big Short cards per row, as a Shorts-only filter shows them.
    var shortsGrid = false
    @Environment(\.showsRowAvatars) private var showsAvatar

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if shortsGrid {
                shortsGridRows
            } else {
                switch kind {
                case .videos:
                    ForEach(0..<4, id: \.self) { _ in videoRow }
                case .compact:
                    ForEach(0..<8, id: \.self) { _ in compactRow }
                case .home:
                    videoRow
                    shortsShelf
                    videoRow
                case .shorts:
                    shortsShelf
                    shortsShelf
                case .posts:
                    ForEach(0..<3, id: \.self) { _ in postCard }
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .shimmerClock()
    }

    private var videoRow: some View {
        VStack(alignment: .leading, spacing: 0) {
            ShimmerFill(radius: Layout.tileRadius).aspectRatio(Layout.videoAspect, contentMode: .fit)
                .notched()
                .notchAvatar { notchPicture }
            VStack(alignment: .leading, spacing: Layout.cardSpacing) {
                LoadingLine(height: 11, shortBy: 90)
                LoadingLine(height: 11, shortBy: 150)
            }
            .padding(.leading, CoverNotch.textInset)
            .padding(.top, Layout.cardSpacing + 2)
        }
        .padding(.horizontal, Layout.screenPadding)
        .padding(.vertical, Layout.rowSpacing)
    }

    private var notchPicture: some View {
        ShimmerBlock(width: CoverNotch.size, height: CoverNotch.size, radius: CoverNotch.size / 2)
    }

    private var compactRow: some View {
        HStack(spacing: Layout.rowSpacing) {
            ShimmerBlock(width: Layout.videoSmall, height: Layout.videoSmall / Layout.videoAspect, radius: Layout.cardRadius)
                .notched(.trailing, isOn: showsAvatar)
            if showsAvatar {
                notchPicture
                    .padding(.leading, -RowAvatar.overlap)
                    .padding(.trailing, -Layout.rowSpacing / 2)
            }
            VStack(alignment: .leading, spacing: Layout.cardSpacing) {
                LoadingLine(height: 14)
                LoadingLine(height: 14, shortBy: 50)
                LoadingLine(height: 11, shortBy: 110)
            }
        }
        .padding(.horizontal, Layout.screenPadding)
        .padding(.vertical, Layout.rowPadding)
    }

    private var shortsShelf: some View {
        VStack(alignment: .leading, spacing: Layout.chipSpacing) {
            shortsTitle
            ScrollView(.horizontal) {
                HStack(alignment: .top, spacing: Layout.rowSpacing) {
                    ForEach(0..<3, id: \.self) { _ in shortCard }
                }
                .padding(.horizontal, Layout.screenPadding)
            }
            .scrollDisabled(true)
            .scrollIndicators(.hidden)
        }
        .padding(.bottom, Layout.sectionGap)
    }

    private var shortsTitle: some View {
        ShimmerBlock(width: 90, height: 25)
            .padding(.horizontal, Layout.screenPadding)
            .padding(.top, Layout.chipSpacing)
    }

    private var shortsGridRows: some View {
        VStack(alignment: .leading, spacing: Layout.chipSpacing) {
            shortsTitle
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: Layout.rowSpacing, alignment: .top), count: 2), spacing: Layout.sectionGap) {
                ForEach(0..<6, id: \.self) { _ in shortCard(width: nil) }
            }
            .padding(.horizontal, Layout.screenPadding)
        }
    }

    private var shortCard: some View { shortCard(width: Layout.shortMedium) }

    private func shortCard(width: CGFloat?) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ShimmerFill(radius: Layout.tileRadius).aspectRatio(Layout.shortAspect, contentMode: .fit)
                .notched()
                .notchAvatar { notchPicture }
            VStack(alignment: .leading, spacing: Layout.cardSpacing) {
                LoadingLine(height: 11, shortBy: 10)
                LoadingLine(height: 11, shortBy: 30)
            }
            .padding(.leading, CoverNotch.textInset)
            .padding(.top, Layout.cardSpacing + 2)
        }
        .frame(width: width)
    }

    private var postCard: some View {
        VStack(alignment: .leading, spacing: Layout.rowSpacing) {
            HStack(spacing: Layout.rowSpacing) {
                ShimmerBlock(width: Layout.avatarSmall, height: Layout.avatarSmall, radius: Layout.avatarSmall / 2)
                VStack(alignment: .leading, spacing: Layout.cardSpacing) {
                    ShimmerBlock(width: 120, height: 14)
                    ShimmerBlock(width: 70, height: 11)
                }
            }
            LoadingLine(height: 14)
            LoadingLine(height: 14)
            LoadingLine(height: 14, shortBy: 120)
        }
        .padding(Layout.rowSpacing)
        .background(Color(.secondarySystemBackground), in: .rect(cornerRadius: Layout.tileRadius))
        .padding(.horizontal, Layout.screenPadding)
        .padding(.vertical, Layout.rowSpacing)
    }
}

/// A line of text that follows the width it's given, whatever the phone.
struct LoadingLine: View {
    let height: CGFloat
    var shortBy: CGFloat = 0

    var body: some View {
        ShimmerFill(radius: 4)
            .frame(height: height)
            .padding(.trailing, shortBy)
    }
}

/// Rows of an avatar and text, for comments and notifications.
struct LoadingTextRows: View {
    var showsThumbnail = false

    var body: some View {
        VStack(alignment: .leading, spacing: Layout.rowSpacing + Layout.rowPadding) {
            ForEach(0..<6, id: \.self) { _ in
                if showsThumbnail { notificationRow } else { commentRow }
            }
        }
        .padding(.horizontal, Layout.screenPadding)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .shimmerClock()
    }

    private var commentRow: some View {
        HStack(alignment: .top, spacing: Layout.rowSpacing) {
            ShimmerBlock(width: Layout.avatarSmall, height: Layout.avatarSmall, radius: Layout.avatarSmall / 2)
            VStack(alignment: .leading, spacing: Layout.rowPadding) {
                LoadingLine(height: 12, shortBy: 80)
                LoadingLine(height: 14)
                LoadingLine(height: 14, shortBy: 40)
            }
        }
    }

    /// The cover, the channel's picture on its edge, then the name, message and time.
    private var notificationRow: some View {
        HStack(spacing: Layout.rowSpacing) {
            ShimmerBlock(width: Layout.videoSmall, height: Layout.videoSmall / Layout.videoAspect, radius: Layout.cardRadius)
                .notched(.trailing)
            ShimmerBlock(width: RowAvatar.size, height: RowAvatar.size, radius: RowAvatar.size / 2)
                .padding(.leading, -RowAvatar.overlap)
                .padding(.trailing, -Layout.rowSpacing / 2)
            VStack(alignment: .leading, spacing: Layout.cardSpacing) {
                LoadingLine(height: 14, shortBy: 80)
                LoadingLine(height: 14)
                LoadingLine(height: 11, shortBy: 110)
            }
        }
    }
}

struct Thumbnail: View {
    let url: String?
    let videoId: String
    var isShort = false
    var aspect = Layout.videoAspect
    var maxPixels = ImageStore.feedPixels

    var body: some View {
        Color(.secondarySystemFill)
            .aspectRatio(aspect, contentMode: .fit)
            .overlay { VideoCoverImage(url: url, videoId: videoId, isShort: isShort, maxPixels: maxPixels) }
            .clipShape(.rect(cornerRadius: Layout.tileRadius))
    }
}

/// Up Next on both player pages: a stream, then three cards, while both last. All the Shorts make one carousel, which counts as one card, as on Home.
struct UpNextList: View {
    let videos: [YouTubeVideo]
    var streams: [TwitchChannel] = []
    private static let cardsPerStream = 3

    private enum Entry: Identifiable {
        case stream(TwitchChannel)
        case video(YouTubeVideo)
        case shorts([YouTubeVideo])

        var id: String {
            switch self {
            case .stream(let channel): Twitch.videoIdPrefix + channel.login
            case .video(let video): video.videoId
            case .shorts: "shorts"
            }
        }
    }

    private var entries: [Entry] {
        let shorts = videos.filter(\.isShort)
        // The carousel takes the place of the first Short.
        var cards = videos.compactMap { video -> Entry? in
            guard video.isShort else { return .video(video) }
            return video.videoId == shorts.first?.videoId ? .shorts(shorts) : nil
        }[...]
        var streams = self.streams[...]
        var entries: [Entry] = []
        while !streams.isEmpty || !cards.isEmpty {
            if let stream = streams.popFirst() { entries.append(.stream(stream)) }
            for _ in 0..<Self.cardsPerStream { if let card = cards.popFirst() { entries.append(card) } }
        }
        return entries
    }

    var body: some View {
        // Lazy, so each card asks for its like counts only when it comes into view.
        LazyVStack(spacing: Layout.rowSpacing * 2) {
            ForEach(entries) { entry in
                switch entry {
                case .stream(let channel): TwitchStreamRow(channel: channel)
                case .video(let video): VideoButton(video: video)
                case .shorts(let shorts):
                    // The shelf brings its own side margins.
                    ShortsShelf(title: "Shorts", videos: shorts).padding(.horizontal, -Layout.screenPadding)
                }
            }
        }
    }
}

private struct ShortsShelf: View {
    let title: String
    let videos: [YouTubeVideo]
    var isGrid = false
    @Environment(Router.self) private var router

    private static let gridColumns = Array(repeating: GridItem(.flexible(), spacing: Layout.rowSpacing, alignment: .top), count: 2)

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SectionTitle(title: title)
            if isGrid {
                LazyVGrid(columns: Self.gridColumns, spacing: Layout.sectionGap) {
                    cards(width: nil)
                }
                .padding(.horizontal, Layout.screenPadding)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: Layout.rowSpacing) {
                        cards(width: Layout.shortMedium)
                    }
                    .padding(.horizontal, Layout.screenPadding)
                    .markRoom()
                }
                .takesBackMarkRoom()
            }
        }
        .padding(.bottom, Layout.sectionGap)
    }

    private func cards(width: CGFloat?) -> some View {
        ForEach(videos, id: \.videoId) { video in
            Button {
                router.openShorts(videos, start: video)
            } label: {
                ShortCard(video: video, width: width)
            }
            .buttonStyle(ZoomPressStyle())
            .videoMenu(video)
        }
    }
}

/// The avatar and title straddle the cover's lower edge, and the cover fades into the page behind them.
private struct ShortCard: View {
    let video: YouTubeVideo
    @State private var avatar: String?

    /// Medium in a shelf; nil fills a column of the grid, the big size.
    var width: CGFloat? = Layout.shortMedium
    static let coverPixels = 500

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Thumbnail(url: video.thumbnailURL, videoId: video.videoId, isShort: true, aspect: Layout.shortAspect, maxPixels: Self.coverPixels)
                .overlay(alignment: .bottomLeading) {
                    CoverTitle(video: video, font: .caption.weight(.semibold))
                }
                .deArrowMark(video.videoId, size: 26)
                .clipShape(.rect(cornerRadius: Layout.tileRadius))
                .notched()
                .videoZoomSource(video.videoId)
                .coverMarks(video.videoId)
                .notchAvatar { Avatar(url: avatar ?? video.channelAvatarURL, size: CoverNotch.size) }
            VStack(alignment: .leading, spacing: 0) {
                if let channel = video.channelTitle {
                    Text(channel).font(.caption.weight(.semibold)).lineLimit(1)
                }
                if let views = video.viewCountText {
                    Text(views).font(.caption).lineLimit(1)
                }
            }
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, minHeight: CoverNotch.radius, alignment: .topLeading)
            .padding(.leading, CoverNotch.textInset)
            .padding(.top, Layout.cardSpacing)
        }
        .frame(width: width)
        .contentShape(.rect)
        .task {
            if video.channelAvatarURL == nil { avatar = await ShortAvatars.url(of: video.videoId) }
        }
    }
}

extension View {
    /// The rounded card of a Home section, with the space around it.
    func homeCardBackground(_ color: Color = Color(.secondarySystemBackground)) -> some View {
        background(color, in: .rect(cornerRadius: Layout.homeCardRadius, style: .continuous))
            .padding(.horizontal, Layout.screenPadding)
            .padding(.top, Layout.contentTopGap)
            .padding(.bottom, Layout.sectionGap)
    }
}

/// Today's videos from followed channels: Woof Music's New albums and singles card.
private struct NewVideosCard: View {
    let videos: [YouTubeVideo]

    var body: some View {
        NewVideosFrame {
            ForEach(videos, id: \.videoId) { NewVideoRibbon(video: $0) }
        }
    }
}

/// Landscape's New Videos: the same card stood on end, each video a coloured row that scrolls down.
private struct NewVideosColumn: View {
    let videos: [YouTubeVideo]

    var body: some View {
        VStack(alignment: .leading, spacing: Layout.rowSpacing) {
            Text("New Videos")
                .font(.title3.bold())
                .padding(.horizontal, Layout.rowSpacing)
            ScrollView {
                LazyVStack(spacing: Layout.chipSpacing) {
                    ForEach(videos, id: \.videoId) { NewVideoTile(video: $0) }
                }
                .padding(.horizontal, Layout.rowSpacing)
                .padding(.bottom, Layout.rowSpacing)
            }
            .scrollIndicators(.hidden)
        }
        .padding(.top, Layout.rowSpacing)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(Color(.secondarySystemBackground), in: .rect(cornerRadius: Layout.homeCardRadius, style: .continuous))
        .clipShape(.rect(cornerRadius: Layout.homeCardRadius, style: .continuous))
        .padding(.horizontal, Layout.screenPadding)
        .padding(.top, Layout.contentTopGap)
    }
}

/// A new video in the colour of its own cover, in one row: the cover, then when, title and channel.
private struct NewVideoTile: View {
    let video: YouTubeVideo
    @Environment(Router.self) private var router
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var tint: Color?

    private static let coverWidth: CGFloat = 104
    private static let radius: CGFloat = 16
    private static let fallback = Color(white: 0.22)

    var body: some View {
        let base = tint ?? Self.fallback
        Button {
            SeenVideos.mark(video.videoId)
            router.openVideo(video)
        } label: {
            HStack(spacing: Layout.rowSpacing) {
                VideoCover(video: video, maxPixels: 336)
                    .frame(width: Self.coverWidth, height: Self.coverWidth / Layout.videoAspect)
                    .overlay(alignment: .bottomTrailing) { VideoBadge(video: video, extras: VideoExtras(), isCompact: true) }
                    .clipShape(.rect(cornerRadius: Layout.cardRadius, style: .continuous))
                    .videoZoomSource(video.videoId)
                VStack(alignment: .leading, spacing: 2) {
                    if let when = video.publishedTimeText {
                        Text(when).font(.caption).opacity(0.8).lineLimit(1)
                    }
                    VideoTitle(video: video)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                    if let channel = video.channelTitle {
                        Text(channel).font(.caption).opacity(0.8).lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(Layout.chipSpacing)
            .foregroundStyle(.white)
            .background(
                LinearGradient(colors: [base.mix(with: .black, by: 0.1), base.mix(with: .black, by: 0.45)], startPoint: .topLeading, endPoint: .bottomTrailing),
                in: .rect(cornerRadius: Self.radius, style: .continuous)
            )
            .contentShape(.rect(cornerRadius: Self.radius))
        }
        .buttonStyle(ZoomPressStyle(scale: 0.97))
        // The card is always dark, like the upright New Videos cards.
        .environment(\.colorScheme, .dark)
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
        .videoMenu(video, background: nil)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.4), value: tint)
        .task { tint = await CoverTint.color(of: video.cover) }
    }
}

/// The card and its sideways row, shared with the loading shape.
private struct NewVideosFrame<Cards: View>: View {
    @ViewBuilder let cards: () -> Cards

    var body: some View {
        VStack(alignment: .leading, spacing: Layout.rowSpacing) {
            Text("New Videos")
                .font(.title3.bold())
                .padding(.horizontal, Layout.rowSpacing)
            ScrollView(.horizontal) {
                LazyHStack(spacing: Layout.rowSpacing) { cards() }
                    .scrollTargetLayout()
            }
            .contentMargins(.horizontal, Layout.rowSpacing, for: .scrollContent)
            .scrollIndicators(.hidden)
            .scrollTargetBehavior(.viewAligned)
            .scrollClipDisabled()
        }
        .padding(.vertical, Layout.rowSpacing)
        .clipShape(.rect(cornerRadius: Layout.homeCardRadius, style: .continuous))
        .homeCardBackground()
    }
}

/// The shape of `NewVideosCard` while the page loads.
private struct LoadingNewVideos: View {
    var body: some View {
        NewVideosFrame {
            ForEach(0..<3, id: \.self) { _ in
                ShimmerFill(radius: NewVideoRibbon.radius)
                    .frame(width: NewVideoRibbon.size.width, height: NewVideoRibbon.size.height)
            }
        }
        .scrollDisabled(true)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .shimmerClock()
    }
}

/// A new video in the colour of its own cover: the cover with a margin all round and the
/// channel's picture in its notch, the title on the colour under it, then Play and Watch Later.
private struct NewVideoRibbon: View {
    let video: YouTubeVideo
    @Environment(Router.self) private var router
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @EnvironmentObject private var settings: AppSettings
    @State private var tint: Color?
    @State private var isSaved = false
    @State private var saveTaps = 0

    static let size = CGSize(width: 200, height: 262)
    static let radius: CGFloat = 18
    /// The colour around the cover, so the cover's corners follow the card's.
    static let margin = Layout.chipSpacing
    private static let laterSize: CGFloat = 36
    private static let fallback = Color(white: 0.22)

    private var top: Color { (tint ?? Self.fallback).mix(with: .black, by: 0.1) }
    private var bottom: Color { (tint ?? Self.fallback).mix(with: .black, by: 0.45) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VideoCover(video: video, maxPixels: 450)
                .frame(width: Self.size.width - Self.margin * 2, height: (Self.size.width - Self.margin * 2) / Layout.videoAspect)
                .deArrowMark(video.videoId, size: 26)
                .clipShape(.rect(cornerRadius: Self.radius - Self.margin, style: .continuous))
                .notched(isOn: video.channelAvatarURL != nil)
                .videoZoomSource(video.videoId)
                .coverMarks(video.videoId)
                .notchAvatar { avatar }
                .zIndex(1)
            Text(facts)
                .font(.caption)
                .opacity(0.8)
                .lineLimit(1)
                .frame(maxWidth: .infinity, minHeight: CoverNotch.radius, alignment: .topLeading)
                .padding(.leading, video.channelAvatarURL != nil ? CoverNotch.textInset : Layout.cardSpacing)
                .padding(.top, Layout.cardSpacing)
            VideoTitle(video: video)
                .font(.subheadline.weight(.semibold))
                .lineLimit(1)
                .multilineTextAlignment(.leading)
                .padding(.horizontal, Layout.cardSpacing)
                .padding(.top, Layout.cardSpacing)
            Spacer(minLength: Layout.chipSpacing)
            // Both on the right, where the thumb lands: Watch Later just before Play.
            HStack(spacing: Layout.chipSpacing) {
                Spacer(minLength: 0)
                Button(action: toggleWatchLater) {
                    ClockGlyph(isSaved: isSaved, trigger: saveTaps)
                        .frame(width: Self.laterSize, height: Self.laterSize)
                        .background(.white.opacity(0.18), in: .circle)
                        .frame(width: 44, height: 44)
                        .contentShape(.circle)
                }
                .accessibilityLabel(isSaved ? "Remove from Watch Later" : "Save to Watch Later")
                .sensoryFeedback(.success, trigger: isSaved) { _, saved in saved }
                Button {
                    SeenVideos.mark(video.videoId)
                    router.play(video, expand: false)
                } label: {
                    HeaderRoundIcon(systemImage: "play.fill", primary: settings.accentColor)
                }
                .accessibilityLabel("Play \(video.title)")
            }
            .buttonStyle(ZoomPressStyle(scale: 0.92))
        }
        .padding([.horizontal, .top], Self.margin)
        .padding(.bottom, Self.margin)
        .foregroundStyle(.white)
        // The card is always dark, so the clock's outline reads white in light mode too.
        .environment(\.colorScheme, .dark)
        .frame(width: Self.size.width, height: Self.size.height, alignment: .topLeading)
        .background {
            ZStack {
                LinearGradient(colors: [top, bottom], startPoint: .topLeading, endPoint: .bottomTrailing)
                LinearGradient(stops: [.init(color: .clear, location: 0.35), .init(color: .black.opacity(0.4), location: 1)], startPoint: .top, endPoint: .bottom)
            }
        }
        .clipShape(.rect(cornerRadius: Self.radius, style: .continuous))
        .shadow(color: bottom.opacity(0.5), radius: 8, y: 5)
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
        .contentShape(.rect(cornerRadius: Self.radius))
        .onTapGesture {
            SeenVideos.mark(video.videoId)
            router.openVideo(video)
        }
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isButton)
        .videoMenu(video, background: nil)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.4), value: tint)
        .task { tint = await CoverTint.color(of: video.cover) }
    }

    /// Channel · when, beside the picture.
    private var facts: AttributedString {
        var line = AttributedString(video.channelTitle ?? "")
        line.font = .caption.weight(.semibold)
        if let when = video.publishedTimeText {
            line += AttributedString(line.characters.isEmpty ? when : " · " + when)
        }
        return line
    }

    @ViewBuilder private var avatar: some View {
        if let url = video.channelAvatarURL {
            if let id = video.channelId {
                Button {
                    router.openChannel(id)
                } label: {
                    Avatar(url: url, size: CoverNotch.size)
                }
                .buttonStyle(ZoomPressStyle())
                .accessibilityLabel("Open \(video.channelTitle ?? "Channel")")
            } else {
                Avatar(url: url, size: CoverNotch.size)
            }
        }
    }

    private func toggleWatchLater() {
        let wasSaved = isSaved
        saveTaps += 1
        isSaved.toggle()
        router.run {
            do {
                if wasSaved {
                    try await PlaylistActions.remove(video.videoId, from: YouTubeFeeds.watchLaterPlaylistId)
                } else {
                    try await PlaylistActions.add(video.videoId, to: YouTubeFeeds.watchLaterPlaylistId)
                }
            } catch {
                isSaved = wasSaved
                throw error
            }
        }
    }
}

/// A cover's average colour, made strong enough to be noticed and dark enough for white text.
@MainActor
enum CoverTint {
    private static let samplePixels = 16

    static func color(of url: String) async -> Color? {
        var image = ImageStore.image(for: url, maxPixels: samplePixels)
        if image == nil { image = try? await ImageStore.load(url, maxPixels: samplePixels) }
        guard let cover = image?.cgImage else { return nil }
        var pixel = [UInt8](repeating: 0, count: 4)
        let drawn: Void? = pixel.withUnsafeMutableBytes { bytes in
            CGContext(data: bytes.baseAddress, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?
                .draw(cover, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        }
        guard drawn != nil else { return nil }
        let strong = vivid(red: Double(pixel[0]) / 255, green: Double(pixel[1]) / 255, blue: Double(pixel[2]) / 255)
        return Color(hue: strong.hue, saturation: strong.saturation, brightness: strong.brightness)
    }

    nonisolated static func vivid(red: Double, green: Double, blue: Double) -> (hue: Double, saturation: Double, brightness: Double) {
        var hue: CGFloat = 0, saturation: CGFloat = 0, brightness: CGFloat = 0
        UIColor(red: red, green: green, blue: blue, alpha: 1).getHue(&hue, saturation: &saturation, brightness: &brightness, alpha: nil)
        return (hue, min(saturation * 1.6 + 0.15, 0.85), min(max(brightness, 0.38), 0.55))
    }

    nonisolated static func selfCheck() {
        assert(vivid(red: 1, green: 1, blue: 1).brightness == 0.55)
        assert(vivid(red: 0, green: 0, blue: 0).brightness == 0.38)
        assert(vivid(red: 0.5, green: 0.4, blue: 0.4).saturation > 0.3)
    }
}

/// YouTube's Shorts shelves name no creator, so each card asks once, when it comes into view.
@MainActor
private enum ShortAvatars {
    private static var known: [String: String] = [:]

    static func url(of videoId: String) async -> String? {
        if let url = known[videoId] { return url }
        // Scrolling past a shelf cancels this before it costs a request.
        try? await Task.sleep(for: .milliseconds(300))
        guard !Task.isCancelled, let json = try? await InnerTubeClient.woofplay.next(videoId: videoId),
              let url = await offMain({ WatchDetails(json: json, videoId: videoId).channelAvatar }) else { return nil }
        known[videoId] = url
        return url
    }
}

private struct VideoShelf: View {
    let title: String?
    let videos: [YouTubeVideo]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let title {
                SectionTitle(title: title)
            }
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: Layout.rowSpacing) {
                    ForEach(videos, id: \.videoId) { video in
                        VideoButton(video: video, isNarrow: true).frame(width: Layout.videoMedium)
                    }
                }
                .padding(.horizontal, Layout.screenPadding)
                .markRoom()
            }
            .takesBackMarkRoom()
        }
        // A title brings its own space above it.
        .padding(.top, title == nil ? Layout.rowSpacing : 0)
        .padding(.bottom, Layout.sectionGap)
    }
}

private struct PostRow: View {
    let post: CommunityPost
    @Environment(Router.self) private var router
    @State private var isExpanded = false
    @State private var isLiked: Bool?
    /// The choice picked here. It stays nil until the first tap, then `post` no longer decides.
    @State private var pickedChoice: String??

    private var showsLiked: Bool { isLiked ?? post.isLiked }
    private var shownChoice: String? {
        pickedChoice ?? post.pollChoices.first(where: \.isSelected)?.title
    }

    /// YouTube counts in words past a thousand, so only an exact number can follow the tap.
    private var shownLikes: String {
        guard let likes = post.likes, let count = Int(likes), showsLiked != post.isLiked else { return post.likes ?? "" }
        return String(count + (showsLiked ? 1 : -1))
    }

    /// Shows the change at once and takes it back if YouTube refuses.
    private func perform(_ action: String?, change: () -> Void, undo: @escaping () -> Void) {
        guard let action else {
            router.actionMessage = "YouTube didn't offer this action for the post."
            return
        }
        change()
        Task {
            do {
                _ = try await YouTubeAPI.post("comment/perform_comment_action", body: ["actions": [action]])
            } catch {
                undo()
                router.actionMessage = error.localizedDescription
            }
        }
    }

    private func vote(_ choice: PollChoice) {
        let previous = pickedChoice
        let isVoted = shownChoice == choice.title
        perform(isVoted ? choice.deselectAction : choice.selectAction) {
            pickedChoice = .some(isVoted ? nil : choice.title)
        } undo: {
            pickedChoice = previous
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Layout.rowSpacing) {
            Button {
                if let id = post.channelId { router.openChannel(id) }
            } label: {
                HStack(spacing: Layout.rowSpacing) {
                    Avatar(url: post.authorAvatar, size: Layout.avatarSmall)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(post.author).font(.subheadline.weight(.semibold)).lineLimit(1)
                        if let time = post.time {
                            Text(time).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                .contentShape(.rect)
            }
            .buttonStyle(ZoomPressStyle())

            if !post.text.isEmpty {
                Text(post.text)
                    .font(.subheadline)
                    .lineLimit(isExpanded ? nil : 5)
                    .onTapGesture { isExpanded.toggle() }
            }
            images
            if let video = post.video {
                VideoButton(video: video, isCompact: true)
            }
            ForEach(post.pollChoices, id: \.title) { choice in
                let isVoted = shownChoice == choice.title
                let hasVote = shownChoice != nil
                Button {
                    vote(choice)
                } label: {
                    HStack {
                        Text(choice.title).multilineTextAlignment(.leading)
                        Spacer(minLength: 0)
                        if isVoted {
                            Image(systemName: "checkmark").foregroundStyle(.tint)
                        }
                        if hasVote, let percent = isVoted ? choice.percentIfSelected : choice.percentIfNotSelected {
                            Text(percent).foregroundStyle(.secondary).monospacedDigit()
                        }
                    }
                    .font(.subheadline)
                    .padding(Layout.rowSpacing)
                    .frame(minHeight: 44)
                    .background(alignment: .leading) {
                        if hasVote, let ratio = isVoted ? choice.ratioIfSelected : choice.ratioIfNotSelected {
                            GeometryReader { geometry in
                                Rectangle().fill(.tint.opacity(0.25)).frame(width: geometry.size.width * ratio)
                            }
                        }
                    }
                    .background(Color(.secondarySystemFill))
                    .clipShape(.rect(cornerRadius: Layout.tileRadius))
                    .contentShape(.rect)
                }
                .buttonStyle(ZoomPressStyle(scale: 0.98))
                .sensoryFeedback(.selection, trigger: isVoted)
                .accessibilityAddTraits(isVoted ? .isSelected : [])
            }
            HStack(spacing: Layout.screenPadding) {
                Button {
                    let wasLiked = showsLiked
                    perform(wasLiked ? post.unlikeAction : post.likeAction) {
                        isLiked = !wasLiked
                    } undo: {
                        isLiked = wasLiked
                    }
                } label: {
                    Label {
                        Text(shownLikes)
                    } icon: {
                        Image(systemName: showsLiked ? "hand.thumbsup.fill" : "hand.thumbsup")
                            .foregroundStyle(showsLiked ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                            .glyphMotion(showsLiked ? .pop : .deflate, trigger: showsLiked)
                    }
                    .frame(minHeight: 44)
                    .contentShape(.rect)
                }
                .buttonStyle(ZoomPressStyle())
                .accessibilityLabel("Like")
                .accessibilityValue(shownLikes)
                .accessibilityAddTraits(showsLiked ? .isSelected : [])
                if let comments = post.comments {
                    Label(comments, systemImage: "bubble.left")
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        .padding(Layout.rowSpacing)
        .background(Color(.secondarySystemBackground), in: .rect(cornerRadius: Layout.tileRadius))
    }

    @ViewBuilder
    private var images: some View {
        if post.images.count == 1, let image = post.images.first {
            postImage(image)
        } else if post.images.count > 1 {
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: Layout.chipSpacing) {
                    ForEach(post.images, id: \.self) { image in
                        postImage(image).frame(width: 240)
                    }
                }
            }
        }
    }

    private func postImage(_ url: String) -> some View {
        Color(.secondarySystemFill)
            .aspectRatio(1, contentMode: .fit)
            .overlay { CachedImage(url: url) }
            .clipShape(.rect(cornerRadius: Layout.tileRadius))
    }
}

/// Overlapping avatars for a video with several creators.
struct AvatarStack: View {
    let urls: [String?]
    let size: CGFloat
    private static let maxShown = 3

    var body: some View {
        HStack(spacing: -size * 0.45) {
            ForEach(Array(urls.prefix(Self.maxShown).enumerated()), id: \.offset) { _, url in
                Avatar(url: url, size: size)
                    .overlay(Circle().stroke(Color(.systemBackground), lineWidth: 2))
            }
        }
    }
}

struct ChannelRow: View {
    let channel: YouTubeChannel
    var avatarSize = Layout.avatarSmall
    /// The Library's rows say what a channel is about instead of its subscribers.
    var showsGenre = false
    @State private var genre: String?

    init(channel: YouTubeChannel, avatarSize: CGFloat = Layout.avatarSmall, showsGenre: Bool = false) {
        self.channel = channel
        self.avatarSize = avatarSize
        self.showsGenre = showsGenre
        // The saved genre shows from the first frame, so the subtitle doesn't change as the Library opens.
        _genre = State(initialValue: showsGenre ? channel.channelId.flatMap(ChannelGenres.cached) : nil)
    }

    private var subtitle: String? {
        showsGenre ? genre ?? channel.subscriberCountText : channel.subscriberCountText
    }

    var body: some View {
        HStack(spacing: Layout.rowSpacing) {
            Avatar(url: channel.thumbnailURL, size: avatarSize)
            VStack(alignment: .leading, spacing: Layout.cardSpacing) {
                Text(channel.title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                if let subtitle {
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
        }
        .task(id: showsGenre ? channel.channelId : nil) {
            guard showsGenre, let id = channel.channelId, ChannelGenres.cached(id) == nil else { return }
            // Waits a moment, so rows scrolled past don't ask.
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }
            genre = await ChannelGenres.genre(of: id)
        }
    }
}

/// A channel's genre: the category YouTube files its latest upload under. Kept on the phone, since it rarely changes.
@MainActor
enum ChannelGenres {
    private static let key = "channelGenres"
    private static var stored: [String: String] { UserDefaults.standard.dictionary(forKey: key) as? [String: String] ?? [:] }

    static func cached(_ channelId: String) -> String? { stored[channelId] }

    static func genre(of channelId: String) async -> String? {
        if let known = cached(channelId) { return known }
        // A channel's uploads playlist is its ID with UU in place of UC.
        guard channelId.hasPrefix("UC"),
              let json = try? await FeedSource.browse(YouTubeFeeds.playlistBrowseId("UU" + channelId.dropFirst(2))).fetch() else { return nil }
        let videos = await offMain { YouTubeFeedParser.videos(in: json) }
        guard let latest = videos.first,
              let player = try? await YouTubeAPI.post("player", body: ["videoId": latest.videoId]),
              let category = JSON.string("category", in: player["microformat"]) else { return nil }
        var all = stored
        all[channelId] = category
        UserDefaults.standard.set(all, forKey: key)
        return category
    }
}

struct Avatar: View {
    let url: String?
    let size: CGFloat

    var body: some View {
        CachedImage(url: url, maxPixels: Int(size * 3))
        .frame(width: size, height: size)
        .background {
            Color(.secondarySystemFill)
                .overlay {
                    Image(systemName: "person.fill")
                        .foregroundStyle(.secondary)
                }
        }
        .clipShape(.circle)
    }
}
