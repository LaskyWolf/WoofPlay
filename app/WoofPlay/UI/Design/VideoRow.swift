import SwiftUI
import SwiftyTube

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
            likeButton
            Divider().frame(height: 14)
            dislikeButton
        }
        // The player's like capsule, smaller.
        .glassEffect(.regular.interactive(), in: .capsule)
        .sensoryFeedback(.impact(weight: .light), trigger: status)
        .task(id: videoId) { await loadVotes() }
    }

    private func loadVotes() async {
        status = CardRatings.statuses[videoId] ?? "INDIFFERENT"
        guard showsCounts else { return }
        votes = DislikeCounts.cached(videoId: videoId)
        guard votes == nil else { return }
        try? await Task.sleep(for: .milliseconds(300))
        guard !Task.isCancelled else { return }
        votes = await DislikeCounts.votes(videoId: videoId)
    }

    @ViewBuilder
    private var likeButton: some View {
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
    }

    @ViewBuilder
    private var dislikeButton: some View {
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
