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

    /// Feeds, search, playlists and channels, without YouTube's ads.
    func fetch() async throws -> [String: Any] {
        YouTubeAdFilter.removingAds(from: try await page())
    }

    private func page() async throws -> [String: Any] {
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
        defer { endLoad(generation) }
        do {
            let json = try await fetch(source)
            let parsed = await offMain { (FeedParser.items(in: json), FeedParser.continuation(in: json), FeedModel.parseChips(json)) }
            guard generation == loadGeneration else { return }
            await noteKind(of: source)
            guard generation == loadGeneration else { return }
            let page = parsed.0.filter(shows)
            notePlaylist(source, json: json)
            await saveHome(json, to: homeFile)
            guard generation == loadGeneration else { return }
            let (rows, token) = await isHome ? freshHomeRows(from: page, token: parsed.1) : (page, parsed.1)
            guard generation == loadGeneration else { return }
            show(rows, token: token, chips: keepChips ? nil : parsed.2, from: source)
        } catch {
            failLoad(error, generation: generation)
        }
    }

    private func endLoad(_ generation: Int) {
        guard generation == loadGeneration else { return }
        isLoading = false
        isSwitching = false
    }

    private func failLoad(_ error: Error, generation: Int) {
        guard generation == loadGeneration else { return }
        errorText = error.localizedDescription
        if isSwitching { items = [] }
    }

    /// Whether the page is Home or Subscriptions. Subscriptions needs the member channels first.
    private func noteKind(of source: FeedSource) async {
        isHome = source == .browse(YouTubeFeeds.home)
        isSubscriptions = source == .browse(YouTubeFeeds.subscriptions)
        if isSubscriptions { await MemberChannels.load() }
    }

    /// Keeps Home for the next launch.
    /// Switching accounts while this loads changes the file, and either account could have been the one that asked.
    private func saveHome(_ json: [String: Any], to homeFile: URL) async {
        guard isHome, savedHomeFile() == homeFile else { return }
        await offMain { SavedHome.write(json, to: homeFile) }
    }

    /// Whether the page is a playlist, and the cover someone gave it.
    private func notePlaylist(_ source: FeedSource, json: [String: Any]) {
        if case .browse(let id, _) = source { isPlaylist = id.hasPrefix("VL") } else { isPlaylist = false }
        cover = isPlaylist ? Self.ownCover(in: json) : nil
    }

    /// Puts a fresh first page on screen. Nil `newChips` keeps the filters already showing.
    private func show(_ page: [FeedItem], token: String?, chips newChips: [FeedChip]?, from source: FeedSource) {
        if let newChips { chips = newChips }
        nextToken = token
        places = [:]
        let page = FeedParser.arrangingShorts(page, keepsOrder: isPlaylist)
        if items.isEmpty {
            withAnimation(.easeOut(duration: 0.25)) { items = page }
        } else {
            withTransaction(\.disablesAnimations, true) { items = page }
        }
        if case .search(let query, _) = source { nextQuery = query } else { nextQuery = nil }
        errorText = nil
        didLoadFresh = true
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
            if appendPage(page, next: next) { return }
        }
    }

    /// Adds the rows not on the page yet. False when none were new, so the next page is worth asking for.
    private func appendPage(_ page: [FeedItem], next: String?) -> Bool {
        let known = Set(items.map(\.id))
        let added = FeedParser.arrangingShorts(isHome ? SeenVideos.removing(from: page) : page, keepsOrder: isPlaylist)
            .filter { !known.contains($0.id) && shows($0) }
        items += added
        nextToken = next
        return !added.isEmpty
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
        // The playlist's own order has changed, so the next sort reads it again.
        places = [:]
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

    /// Sorts a playlist's rows. YouTube sends them a page at a time, so this gets every page first.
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
