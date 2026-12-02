import AVKit
import SwiftUI
import SwiftyTube

/// The channel page's search button grown into a search bar, with the results under it.
private struct ChannelSearchContent: View {
    static let barId = "channelSearchBar"
    /// The code channel pages use for their search tab.
    private static let searchTab = "EgZzZWFyY2jyBgQKAloA"

    let channelId: String
    let channelTitle: String
    let morph: Namespace.ID
    let onClose: () -> Void
    @State private var model = FeedModel()
    @State private var text = ""
    @State private var query = ""
    @FocusState private var isFocused: Bool

    private var source: FeedSource { .scoped(browseId: channelId, params: Self.searchTab, query: query) }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: Layout.chipSpacing) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField(channelTitle.isEmpty ? "Search this channel" : "Search \(channelTitle)", text: $text)
                    .focused($isFocused)
                    .submitLabel(.search)
                    .autocorrectionDisabled()
                Button("Close Search", systemImage: "xmark", action: onClose)
                    .labelStyle(.iconOnly)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 44, height: 44)
                    .contentShape(.rect)
                    .buttonStyle(ZoomPressStyle())
            }
            .padding(.leading, Layout.screenPadding)
            .frame(height: 50)
            .glassEffect(.regular, in: .capsule)
            .matchedGeometryEffect(id: Self.barId, in: morph)
            .padding(.horizontal, Layout.screenPadding)
            .padding(.vertical, Layout.chipSpacing)

            if query.isEmpty {
                ContentUnavailableView("Search This Channel", systemImage: "magnifyingglass")
            } else {
                FeedContent(model: model, retry: { await model.load(source) }, isCompact: true) { EmptyView() }
            }
        }
        .onAppear { isFocused = true }
        .task(id: text) {
            // Waits for a pause in typing, because each change cancels this task.
            if !text.isEmpty { try? await Task.sleep(for: .milliseconds(300)) }
            if !Task.isCancelled { query = text.trimmingCharacters(in: .whitespacesAndNewlines) }
        }
        .task(id: query) {
            if !query.isEmpty { await model.load(source) }
        }
    }
}

/// Woof Music's artist page over the channel's banner, then the pinned or latest video,
/// then the channel's tabs as filters.
struct ChannelView: View {
    @State private var searchTaps = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let channelId: String

    @State private var model = FeedModel()
    @State private var page: YouTubeChannelPage?
    @State private var isSubscribed = false
    @State private var bell: ChannelBell?
    @State private var bellTaps = 0
    @State private var selectedTab: String?
    @State private var isLoading = true
    @State private var featured: YouTubeVideo?
    @State private var isFeaturedPinned = false
    @State private var avatar: String?
    @State private var twitchStream: TwitchChannel?
    @State private var youTubeLive: YouTubeVideo?
    @State private var isSearching = false
    @Namespace private var searchMorph

    /// "streams" is the Live tab. Podcasts and Releases list playlists.
    private static let shownTabs: Set<String> = ["videos", "shorts", "streams", "podcasts", "releases", "playlists", "posts", "community"]
    private var tabs: [YouTubeChannelTab] {
        page?.tabs.filter { tab in
            tab.browseId != nil && Self.tabName(tab).map { Self.shownTabs.contains($0) } == true
        } ?? []
    }

    /// A tab's params hold its English name in any app language: a field tag, the length, then the name.
    private static func tabName(_ tab: YouTubeChannelTab) -> String? {
        guard var text = tab.params?.removingPercentEncoding else { return nil }
        text = text.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        text += String(repeating: "=", count: (4 - text.count % 4) % 4)
        guard let bytes = Data(base64Encoded: text).map({ [UInt8]($0) }), bytes.count > 2, bytes.count >= 2 + Int(bytes[1]) else { return nil }
        return String(decoding: bytes[2..<(2 + Int(bytes[1]))], as: UTF8.self)
    }

    /// SwiftyTube searches the whole header in a random order, so it can return the banner as the
    /// avatar. Old-style headers don't have this key and keep SwiftyTube's answer.
    private static func avatarURL(in json: [String: Any]) -> String? {
        let avatar = JSON.first("decoratedAvatarViewModel", in: json["header"])
        let url = (JSON.first("sources", in: avatar) as? [[String: Any]])?.last?["url"] as? String
        // YouTube's largest is 160 pixels, which is blurry at this size. The address sets the size.
        return url?.replacingOccurrences(of: "=s160-", with: "=s400-")
    }

    var body: some View {
        GeometryReader { geometry in
            if isSearching {
                ChannelSearchContent(channelId: channelId, channelTitle: page?.channel?.title ?? "", morph: searchMorph) {
                    withAnimation(.snappy) { isSearching = false }
                }
                .transition(.opacity)
            } else {
                content(topInset: geometry.safeAreaInsets.top)
                    .transition(.opacity)
            }
        }
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .task { await load() }
    }

    private func content(topInset: CGFloat) -> some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                if page == nil, isLoading {
                    loadingHeader
                } else {
                    header(topInset: topInset)
                }
                featuredSection
                if tabs.count > 1 {
                    FilterChips(titles: tabs.map(\.title), selected: selectedTab, onTap: select)
                }
                if model.items.isEmpty, model.isLoading || isLoading {
                    LoadingRows(kind: .compact, shortsGrid: isShortsTab)
                }
                FeedRows(model: model, isCompact: true, shortsGrid: isShortsTab)
                aboutSection
            }
            // The banner stays at the screen's top, so the page doesn't pull down past it.
            .noPullAtTop()
        }
        .detailBarTitle(page?.channel?.title ?? "")
    }

    /// A stream, on YouTube or Twitch, takes the featured card; the latest video then stays in the list.
    @ViewBuilder
    private var featuredSection: some View {
        if isLive {
            SectionTitle(title: youTubeLive == nil ? "Live on Twitch" : "Live Now")
            if let live = youTubeLive {
                VideoButton(video: live)
                    .padding(.horizontal, Layout.screenPadding)
                    .padding(.bottom, Layout.rowPadding)
            }
            if let live = twitchStream {
                TwitchStreamRow(channel: live)
                    .padding(.horizontal, Layout.screenPadding)
                    .padding(.bottom, Layout.rowPadding)
            }
        } else if let featured {
            SectionTitle(title: isFeaturedPinned ? "Pinned Video" : "Latest Video")
            VideoButton(video: featured)
                .padding(.horizontal, Layout.screenPadding)
                .padding(.bottom, Layout.rowPadding)
        }
    }

    @ViewBuilder
    private var aboutSection: some View {
        if let description = page?.channel?.description, !description.isEmpty {
            SectionTitle(title: "About")
            Text(description)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .padding(.horizontal, Layout.screenPadding)
                .padding(.bottom, Layout.sectionGap)
        }
    }

    private var isLive: Bool { youTubeLive != nil || twitchStream != nil }

    /// Stands in for the whole header, so the real buttons only ever appear in their final place.
    private var loadingHeader: some View {
        HStack(alignment: .top, spacing: Layout.menuRowSpacing) {
            ShimmerBlock(width: Layout.avatarLarge, height: Layout.avatarLarge, radius: Layout.avatarLarge / 2)
            VStack(alignment: .leading, spacing: Layout.chipSpacing) {
                ShimmerBlock(width: 90, height: 13)
                ShimmerBlock(width: 160, height: 22)
                ShimmerBlock(width: 110, height: 15)
            }
        }
        .padding(.horizontal, Layout.screenPadding)
        .padding(.top, ChannelBanner.contentInset)
        .padding(.bottom, Layout.screenPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .shimmerClock()
        .accessibilityHidden(true)
    }

    private func header(topInset: CGFloat) -> some View {
        let channel = page?.channel
        let banner = page?.bannerURL
        let avatarURL = avatar ?? channel?.thumbnailURL
        return DetailHeaderCard(meta: channel?.handle ?? "Channel", title: channel?.title ?? "", artSize: Layout.avatarLarge) {
            CoverImage(url: avatarURL)
                .clipShape(.circle)
                .overlay(Circle().stroke(Color(.systemBackground), lineWidth: 3))
        } secondary: {
            if let subscribers = channel?.subscriberCountText {
                Text(subscribers)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        } buttons: {
            SubscribeButton(channelId: channelId, isSubscribed: isSubscribed, isLarge: true) { isSubscribed = $0 }
            if isSubscribed, let bell {
                bellMenu(bell)
            }
            Button {
                searchTaps += 1
                Task {
                    try? await Task.sleep(for: .seconds(reduceMotion ? 0 : 0.34))
                    withAnimation(.snappy) { isSearching = true }
                }
            } label: {
                HeaderRoundIcon(systemImage: "magnifyingglass", motion: .lensZoom, trigger: searchTaps)
                    .matchedGeometryEffect(id: ChannelSearchContent.barId, in: searchMorph)
            }
            .accessibilityLabel("Search This Channel")
        }
        .padding(.top, banner == nil ? Layout.screenPadding : ChannelBanner.contentInset)
        .padding(.bottom, Layout.screenPadding)
        .frame(maxWidth: .infinity)
        .background(alignment: .top) {
            ZStack(alignment: .top) {
                BlurredArtworkBackdrop(url: banner ?? avatarURL)
                if let banner {
                    ChannelBanner(url: banner, topInset: topInset)
                }
            }
        }
    }

    /// All, Personalized or None, as YouTube's own bell offers.
    private func bellMenu(_ bell: ChannelBell) -> some View {
        Menu {
            ForEach(bell.options) { option in
                Button {
                    choose(option)
                } label: {
                    Label(option.title, systemImage: option.kind == bell.selected ? "checkmark" : option.systemImage)
                }
            }
        } label: {
            HeaderRoundIcon(systemImage: bell.current?.systemImage ?? "bell", motion: .bellRing, trigger: bellTaps)
        }
        .accessibilityLabel("Notifications: \(bell.current?.title ?? "Unknown")")
    }

    private func choose(_ option: ChannelBell.Option) {
        let previous = bell?.selected
        bell?.selected = option.kind
        bellTaps += 1
        Task {
            if !(await ChannelBell.send(option)) { bell?.selected = previous }
        }
    }

    private var isShortsTab: Bool {
        tabs.first { $0.title == selectedTab }.flatMap(Self.tabName) == "shorts"
    }

    private func select(_ title: String) {
        guard let tab = tabs.first(where: { $0.title == title }) else { return }
        Task { await show(tab) }
    }

    /// The card above the filters already shows one video, so the list leaves it out.
    private func show(_ tab: YouTubeChannelTab) async {
        guard let id = tab.browseId else { return }
        selectedTab = tab.title
        await model.load(.browse(id, params: tab.params), keepChips: true)
        placeFeatured()
    }

    private func placeFeatured() {
        if featured == nil, var latest = model.rowVideos.first {
            latest.channelAvatarURL = nil
            featured = latest
        }
        if !isLive, let featuredId = featured?.videoId, let item = model.items.first(where: { $0.id == featuredId }) {
            model.remove(item)
        }
    }

    /// Opens on Videos, because a channel's Home tab repeats the other tabs in rows.
    private func load() async {
        defer { isLoading = false }
        guard page == nil, let json = try? await InnerTubeClient.woofplay.browse(browseId: channelId) else { return }
        page = await offMain { YouTubeChannelParser.channelPage(in: json) }
        avatar = Self.avatarURL(in: json)
        // The Home tab lists the channel's streams. A shelf can also show other channels' videos.
        youTubeLive = await offMain { [channelId] in
            YouTubeFeedParser.videos(in: json).first { $0.isLive && ($0.channelId == nil || $0.channelId == channelId) }
        }
        let pageText = await offMain { (try? JSONSerialization.data(withJSONObject: json)).map { String(decoding: $0, as: UTF8.self) } ?? "" }
        let channel = page?.channel
        // Asked alongside the videos, and answered before the latest video leaves the list.
        async let stream = Twitch.liveStream(ofYouTubeChannel: channelId, handle: channel?.handle, title: channel?.title, pageText: pageText)
        let (subscribed, trailer) = await offMain {
            (JSON.first("subscribed", in: json) as? Bool == true, JSON.first("channelVideoPlayerRenderer", in: json) as? [String: Any])
        }
        isSubscribed = subscribed || Subscriptions.shared.ids.contains(channelId)
        bell = await offMain { ChannelBell(json: json) }
        if let player = trailer, let id = player["videoId"] as? String {
            featured = YouTubeVideo(
                videoId: id,
                title: JSON.text(player["title"]) ?? "",
                channelTitle: page?.channel?.title,
                channelId: channelId,
                viewCountText: JSON.text(player["viewCountText"]),
                publishedTimeText: JSON.text(player["publishedTimeText"])
            )
            isFeaturedPinned = true
        }
        if let tab = tabs.first(where: { Self.tabName($0) == "videos" }) ?? tabs.first, let id = tab.browseId {
            selectedTab = tab.title
            await model.load(.browse(id, params: tab.params), keepChips: true)
        }
        twitchStream = await stream
        placeFeatured()
    }
}

/// The row that opens a live chat, for YouTube and Twitch alike.
struct LiveChatButton: View {
    @Binding var showsChat: Bool

    var body: some View {
        Button { showsChat = true } label: {
            HStack {
                Label {
                    Text("Live Chat")
                } icon: {
                    Image(systemName: "bubble.left.and.bubble.right")
                        .glyphMotion(showsChat ? .bubblePop : nil, trigger: showsChat)
                }
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
            .padding(Layout.rowSpacing)
            .frame(minHeight: 44)
            .background(Color(.secondarySystemBackground), in: .rect(cornerRadius: Layout.tileRadius))
            .contentShape(.rect)
        }
        .buttonStyle(ZoomPressStyle(scale: 0.98))
    }
}
