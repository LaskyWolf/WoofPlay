import AVKit
import SwiftUI
import SwiftyTube

struct WatchDetailsView: View {
    @Binding var showsComments: Bool
    @Environment(Router.self) private var router
    @ObservedObject private var downloads = DownloadStore.shared
    @State private var showsDescription = false
    @State private var showsPlaylists = false
    @ObservedObject private var twitchLive = TwitchLive.shared
    /// Started with the video, so the chat is already full when it opens.
    @StateObject private var chat = LiveChatModel()
    @State private var showsChat = false
    @State private var confirmsDeleteDownload = false
    @State private var likeTaps = 0
    @State private var dislikeTaps = 0
    @State private var shareTaps = 0
    @State private var laterTaps = 0
    @State private var finishedDownloads = 0

    var body: some View {
        if let video = router.current, video.twitchLogin != nil {
            TwitchWatchDetails(video: video)
                .id(video.videoId)
        } else if let video = router.current, video.isTwitch {
            TwitchMediaDetails(video: video)
        } else {
            youTubeDetails
        }
    }

    private var youTubeDetails: some View {
        VStack(alignment: .leading, spacing: Layout.sectionSpacing) {
            infoHeader
            PlaybackFailure(player: router.player)
            if let details = router.details {
                detailCards(details)
            }
        }
        .padding(Layout.screenPadding)
        .sheet(isPresented: $showsChat) {
            LiveChatSheet(model: chat)
        }
        .task(id: router.liveChatToken) {
            guard let token = router.liveChatToken else { return }
            chat.reset()
            await chat.run(.youTube(token: token))
        }
        .sheet(isPresented: $showsPlaylists) {
            if let video = router.current {
                PlaylistPickerSheet(videos: [video])
            }
        }
    }

    @ViewBuilder
    private func detailCards(_ details: WatchDetails) -> some View {
        descriptionCard(details)
        if router.isLive, router.liveChatToken != nil {
            LiveChatButton(showsChat: $showsChat)
        }
        if details.commentsToken != nil {
            CommentsCard(details: details) { showsComments = true }
        }
        if !router.queue.isEmpty {
            QueueCard()
        }
        if !details.related.isEmpty {
            upNextSection(details)
        }
    }

    @ViewBuilder
    private func upNextSection(_ details: WatchDetails) -> some View {
        if !router.queue.isEmpty {
            Rectangle()
                .fill(Color.primary.opacity(0.2))
                .frame(height: 1)
                .padding(.vertical, Layout.chipSpacing)
                .accessibilityHidden(true)
        }
        Text("Up Next")
            .font(.title3.bold())
            .padding(.top, Layout.chipSpacing)
        UpNextList(videos: details.related.filter { video in !router.queue.contains { $0.videoId == video.videoId } }, streams: twitchLive.channels + twitchLive.suggested)
    }

    private var infoHeader: some View {
        VStack(alignment: .leading, spacing: Layout.rowSpacing) {
            if let video = router.current {
                VideoTitle(video: video)
                    .font(.title3.bold())
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let details = router.details {
                channelRow(details)
                actions(details)
            } else if !router.detailsUnavailable {
                VStack(alignment: .leading, spacing: Layout.rowSpacing) {
                    HStack(spacing: Layout.rowSpacing) {
                        ShimmerBlock(width: Layout.avatarSmall, height: Layout.avatarSmall, radius: Layout.avatarSmall / 2)
                        VStack(alignment: .leading, spacing: Layout.chipSpacing) {
                            ShimmerBlock(width: 140, height: 14)
                            ShimmerBlock(width: 90, height: 12)
                        }
                        Spacer(minLength: 0)
                        ShimmerBlock(width: 96, height: 38, radius: 19)
                    }
                    HStack(spacing: 10) {
                        ShimmerFill(radius: 19).frame(height: 38)
                        ForEach(0..<4, id: \.self) { _ in
                            ShimmerBlock(width: 38, height: 38, radius: 19)
                        }
                    }
                    ForEach(0..<2, id: \.self) { _ in
                        ShimmerFill(radius: Layout.sheetRadius).frame(height: 88)
                    }
                }
                .shimmerClock()
                .accessibilityHidden(true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func channelLabel(_ details: WatchDetails) -> some View {
        HStack(spacing: Layout.rowSpacing) {
            if details.collaborators.count > 1 {
                AvatarStack(urls: details.collaborators.map(\.avatar), size: Layout.avatarSmall)
            } else {
                Avatar(url: details.channelAvatar, size: Layout.avatarSmall)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(details.channelTitle ?? "")
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                Text(details.subscribers ?? (details.collaborators.count > 1 ? "\(details.collaborators.count) creators" : ""))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .contentShape(.rect)
    }

    @ViewBuilder
    private func channelRow(_ details: WatchDetails) -> some View {
        if let id = details.channelId {
            HStack(spacing: Layout.rowSpacing) {
                if details.collaborators.count > 1 {
                    Menu {
                        ForEach(details.collaborators) { creator in
                            Menu {
                                Button("Open Channel", systemImage: "person.crop.circle") {
                                    router.openChannelPage(creator.channelId)
                                }
                                Button("Follow", systemImage: "person.badge.plus") {
                                    router.run { _ = try await InnerTubeClient.woofplay.subscribe(channelId: creator.channelId) }
                                }
                                Button("Unfollow", systemImage: "person.badge.minus") {
                                    router.run { _ = try await InnerTubeClient.woofplay.unsubscribe(channelId: creator.channelId) }
                                }
                            } label: {
                                Text(creator.name)
                                Text(creator.subtitle)
                            }
                        }
                    } label: {
                        channelLabel(details)
                    }
                    .buttonStyle(ZoomPressStyle(scale: 0.98))
                } else {
                    Button {
                        router.openChannelPage(id)
                    } label: {
                        channelLabel(details)
                    }
                    .buttonStyle(ZoomPressStyle(scale: 0.98))
                }
                Spacer(minLength: 0)
                SubscribeButton(channelId: id, isSubscribed: details.isSubscribed) { value in
                    router.setDetails { $0.isSubscribed = value }
                }
            }
        }
    }

    private func actions(_ details: WatchDetails) -> some View {
        // Spacing 0 keeps the shapes apart instead of letting nearby glass merge.
        GlassEffectContainer(spacing: 0) {
            HStack(spacing: 10) {
                likeButtons(LikeState(details))
                if let id = router.current?.videoId, let url = URL(string: "https://www.youtube.com/watch?v=\(id)") {
                    ShareLink(item: url) {
                        HeaderRoundIcon(systemImage: "square.and.arrow.up")
                            .symbolEffect(.bounce.up.byLayer, value: shareTaps)
                    }
                    .simultaneousGesture(TapGesture().onEnded { shareTaps += 1 })
                    .accessibilityLabel("Share")
                    Button {
                        laterTaps += 1
                        toggleWatchLater(id, isSaved: details.isInWatchLater)
                    } label: {
                        ClockGlyph(isSaved: details.isInWatchLater, trigger: laterTaps)
                            .frame(width: 38, height: 38)
                            .glassEffect(.regular.interactive(), in: .circle)
                            // Reaches 44 pt, using the gap between neighbouring buttons.
                            .contentShape(Circle().inset(by: -3))
                    }
                    .accessibilityLabel(details.isInWatchLater ? "Remove from Watch Later" : "Save to Watch Later")
                    Button {
                        showsPlaylists = true
                    } label: {
                        HeaderRoundIcon(systemImage: "text.badge.plus")
                            .symbolEffect(.bounce.byLayer, value: showsPlaylists)
                    }
                    .accessibilityLabel("Add to Playlist")
                    if let video = router.current {
                        downloadButton(video, id: id)
                    }
                }
            }
            .buttonStyle(GlassPressStyle())
            .sensoryFeedback(.impact(weight: .light), trigger: details.likeStatus)
            .sensoryFeedback(.success, trigger: details.isInWatchLater) { _, saved in saved }
        }
    }

    /// Like and Dislike share one capsule.
    private func likeButtons(_ like: LikeState) -> some View {
        HStack(spacing: 0) {
            Button {
                likeTaps += 1
                setLike(like.statusAfterLikeTap)
            } label: {
                likeLabel(
                    icon: like.isLiked ? "hand.thumbsup.fill" : "hand.thumbsup",
                    text: like.likeText,
                    isActive: like.isLiked,
                    motion: like.isLiked ? .like(emojis: VideoFlavor.emojis(for: router.current?.title)) : .deflate,
                    taps: likeTaps
                )
            }
            .accessibilityLabel("Like")
            Divider().frame(height: 18)
            Button {
                dislikeTaps += 1
                setLike(like.statusAfterDislikeTap)
            } label: {
                likeLabel(
                    icon: like.isDisliked ? "hand.thumbsdown.fill" : "hand.thumbsdown",
                    text: like.dislikeText,
                    isActive: like.isDisliked,
                    motion: like.isDisliked ? .dislike : .rise,
                    taps: dislikeTaps
                )
            }
            .accessibilityLabel("Dislike")
        }
        .frame(maxWidth: .infinity)
        .glassEffect(.regular.interactive(), in: .capsule)
    }

    @ViewBuilder
    private func downloadButton(_ video: YouTubeVideo, id: String) -> some View {
        let isSaved = downloads.isDownloaded(id)
        let isSaving = downloads.isQueued(id)
        Button {
            if isSaved {
                confirmsDeleteDownload = true
            } else {
                router.run { try await downloads.download(video, from: router.playlistVideos, maxHeight: router.maxHeight) }
            }
        } label: {
            if isSaving {
                DownloadRing(fraction: downloads.active.first { $0.id == id }?.fraction ?? 0)
            } else {
                HeaderRoundIcon(systemImage: isSaved ? "checkmark" : "arrow.down.to.line", motion: .checkStamp, trigger: finishedDownloads)
            }
        }
        .disabled(isSaving)
        .onChange(of: isSaving) { wasSaving, _ in
            if wasSaving, isSaved { finishedDownloads += 1 }
        }
        .accessibilityLabel(isSaved ? "Delete Download" : isSaving ? "Downloading" : "Download")
        .confirmationDialog("Delete this download?", isPresented: $confirmsDeleteDownload, titleVisibility: .visible) {
            Button("Delete Download", role: .destructive) {
                if let item = downloads.items.first(where: { $0.id == id }) { downloads.delete(item) }
            }
        }
    }

    private func likeLabel(icon: String, text: String?, isActive: Bool, motion: GlyphScript, taps: Int) -> some View {
        HStack(spacing: Layout.rowPadding) {
            Image(systemName: icon)
                .font(.system(size: 15, weight: .bold))
                .foregroundStyle(isActive ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary))
                .glyphMotion(motion, trigger: taps)
            if let text {
                Text(text)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
        }
        .padding(.horizontal, Layout.chipSpacing)
        .frame(maxWidth: .infinity)
        .frame(height: 38)
        // Reaches 44 pt, using the space around the capsule.
        .contentShape(Rectangle().inset(by: -3))
    }

    /// Closed, the whole card opens it. Open, it isn't a button, so its links can take taps.
    @ViewBuilder
    private func descriptionCard(_ details: WatchDetails) -> some View {
        if showsDescription {
            VStack(alignment: .leading, spacing: Layout.cardSpacing) {
                descriptionText(details)
                Button("Show Less") { toggleDescription() }
                    .font(.subheadline.weight(.semibold))
                    .frame(minHeight: 44)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .materialCard()
            .environment(\.openURL, OpenURLAction { router.openDescriptionLink($0) })
        } else {
            Button {
                toggleDescription()
            } label: {
                descriptionText(details)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .materialCard()
            }
            .buttonStyle(ZoomPressStyle(scale: 0.98))
        }
    }

    private func descriptionText(_ details: WatchDetails) -> some View {
        VStack(alignment: .leading, spacing: Layout.cardSpacing) {
            let metadata = [details.views, details.age ?? router.current?.publishedTimeText, details.date].compactMap { $0 }
            if !metadata.isEmpty {
                Text(metadata.joined(separator: " · ")).font(.subheadline.weight(.semibold))
            }
            if let description = details.description {
                Text(description)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(showsDescription ? nil : 2)
                    .multilineTextAlignment(.leading)
            }
        }
    }

    private func toggleDescription() {
        withAnimation(UIAccessibility.isReduceMotionEnabled ? nil : .snappy) { showsDescription.toggle() }
    }

    private func toggleWatchLater(_ id: String, isSaved: Bool) {
        router.setDetails { $0.isInWatchLater = !isSaved }
        Task {
            do {
                if isSaved {
                    try await PlaylistActions.remove(id, from: YouTubeFeeds.watchLaterPlaylistId)
                } else {
                    try await PlaylistActions.add(id, to: YouTubeFeeds.watchLaterPlaylistId)
                }
            } catch {
                if router.current?.videoId == id { router.setDetails { $0.isInWatchLater = isSaved } }
                router.actionMessage = error.localizedDescription
            }
        }
    }

    private func setLike(_ status: String) {
        guard let id = router.current?.videoId, let previous = router.details?.likeStatus else { return }
        router.setDetails { $0.likeStatus = status }
        Task {
            do {
                try await YouTubeAPI.setLike(status, videoId: id)
            } catch {
                if router.current?.videoId == id { router.setDetails { $0.likeStatus = previous } }
                router.actionMessage = error.localizedDescription
            }
        }
    }
}

/// The real progress of this video's download, around the arrow that's coming in.
private struct DownloadRing: View {
    let fraction: Double

    var body: some View {
        ZStack {
            Circle().stroke(Color.primary.opacity(0.15), lineWidth: 2.5)
            Circle()
                .trim(from: 0, to: CGFloat(max(fraction, 0.03)))
                .stroke(.tint, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(.linear(duration: 0.2), value: fraction)
            Image(systemName: "arrow.down")
                .font(.system(size: 13, weight: .bold))
                .glyphMotion(.arrowDrop, trigger: 0, playsOnAppear: true)
        }
        .padding(5)
        .frame(width: 38, height: 38)
        .glassEffect(.regular, in: .circle)
    }
}

/// The most relevant comment, in a card that opens the rest. For videos and Shorts.
struct CommentsCard: View {
    /// Nil until it loads. The card already shows, so the page around it doesn't jump.
    let details: WatchDetails?
    var commentLines = 2
    /// Keeps the comment's place while it loads.
    var isLoading = false
    let onTap: () -> Void

    var body: some View {
        Button(action: onTap) {
            VStack(alignment: .leading, spacing: Layout.chipSpacing) {
                HStack(spacing: Layout.rowPadding) {
                    Text("Comments").font(.subheadline.weight(.semibold))
                    if let count = details?.commentCount {
                        Text(count)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                if let comment = details?.topComment {
                    HStack(alignment: .top, spacing: Layout.chipSpacing) {
                        Avatar(url: comment.avatar, size: Layout.avatarSmall)
                        Text(comment.plainText)
                            .font(.footnote)
                            .lineLimit(commentLines)
                            .multilineTextAlignment(.leading)
                    }
                } else if isLoading {
                    HStack(spacing: Layout.chipSpacing) {
                        Circle()
                            .fill(Color(.secondarySystemFill))
                            .frame(width: 24, height: 24)
                        Text("The most relevant comment goes here")
                            .font(.footnote)
                            .lineLimit(1)
                            .redacted(reason: .placeholder)
                    }
                    .accessibilityHidden(true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(.rect)
            .materialCard()
        }
        .buttonStyle(ZoomPressStyle(scale: 0.98))
        .disabled(details == nil)
    }
}

/// What plays next, apart from YouTube's suggestions below. A long playlist stays short until opened.
private struct QueueCard: View {
    @Environment(Router.self) private var router
    @State private var showsAll = false
    /// Two lines of title and one of channel, which large text makes taller than the cover.
    @ScaledMetric(relativeTo: .subheadline) private var textHeight: CGFloat = 60

    private static let collapsedCount = 4
    /// Opened, the card scrolls inside past this many, so a drag can carry a row further than the screen.
    private static let openCount = 7

    /// The list is inside the page's own scrolling, so it needs its height from here.
    private var rowHeight: CGFloat {
        max(Layout.videoSmall / Layout.videoAspect, textHeight) + Layout.rowPadding * 2
    }

    private var visibleCount: Int {
        min(router.queue.count, showsAll ? Self.openCount : Self.collapsedCount)
    }

    /// A unique id per row: the video's, plus a counter for repeats, since a video can be queued twice.
    private var rows: [(id: String, video: YouTubeVideo)] {
        var seen: [String: Int] = [:]
        return (showsAll ? router.queue : Array(router.queue.prefix(Self.collapsedCount))).map { video in
            let count = seen[video.videoId, default: 0]
            seen[video.videoId] = count + 1
            return (count == 0 ? video.videoId : "\(video.videoId)#\(count)", video)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Layout.rowSpacing) {
            VStack(alignment: .leading, spacing: 2) {
                Text(router.playlistTitle ?? "Queue")
                    .font(.title3.bold())
                    .lineLimit(2)
                Text("\(router.queue.count)\(router.playlistTitle == nil ? "" : "+") next")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            List {
                ForEach(rows, id: \.id) { row in
                    HStack(spacing: Layout.rowSpacing) {
                        Button {
                            router.playFromQueue(row.video)
                        } label: {
                            CompactVideoRow(video: row.video)
                        }
                        .buttonStyle(ZoomPressStyle(scale: 0.98))
                        .videoMenu(row.video, background: AnyShapeStyle(Color(.secondarySystemBackground)))
                        ReorderGrip()
                    }
                    .padding(.horizontal, Layout.rowSpacing)
                    .frame(height: rowHeight)
                    .bareListRow()
                }
                .onMove { router.moveInQueue(from: $0, to: $1) }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .contentMargins(.vertical, 0, for: .scrollContent)
            .scrollIndicators(.hidden)
            .scrollDisabled(!showsAll || router.queue.count <= visibleCount)
            .scrollBounceBehavior(.basedOnSize)
            .environment(\.defaultMinListRowHeight, rowHeight)
            // The card's material shows through the rows, so only a lifted row gets a backing.
            .environment(\.rowsOverBlur, true)
            .frame(height: rowHeight * CGFloat(visibleCount))
            // Out to the card's edges, which leaves room around a lifted row.
            .padding(.horizontal, -Layout.rowSpacing)
            if router.queue.count > Self.collapsedCount {
                Button(showsAll ? "Show Less" : "Show All") {
                    withAnimation(UIAccessibility.isReduceMotionEnabled ? nil : .snappy) { showsAll.toggle() }
                }
                .font(.subheadline.weight(.semibold))
                .frame(maxWidth: .infinity, minHeight: 44)
                .contentShape(.rect)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .materialCard()
    }
}

extension View {
    /// The cards on the video page, over the blurred thumbnail.
    func materialCard() -> some View {
        padding(Layout.rowSpacing)
            .background(.regularMaterial, in: .rect(cornerRadius: Layout.sheetRadius, style: .continuous))
            .clipShape(.rect(cornerRadius: Layout.sheetRadius, style: .continuous))
    }
}

/// Follow for YouTube and Twitch alike: accent-tinted until you follow, then plain.
struct FollowButton: View {
    let isFollowing: Bool
    var isLarge = false
    let action: () -> Void
    @EnvironmentObject private var settings: AppSettings
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var taps = 0

    var body: some View {
        Button {
            taps += 1
            action()
        } label: {
            buttonLabel
        }
        .buttonStyle(GlassPressStyle())
        .glyphMotion(isFollowing ? .subscribed : .unsubscribed, trigger: taps)
        .animation(reduceMotion ? nil : .snappy, value: isFollowing)
        .accessibilityLabel(isFollowing ? "Unfollow" : "Follow")
        .sensoryFeedback(.selection, trigger: isFollowing)
    }

    @ViewBuilder
    private var buttonLabel: some View {
        if isLarge {
            Label(isFollowing ? "Following" : "Follow", systemImage: isFollowing ? "person.fill.checkmark" : "person.badge.plus")
                .font(.subheadline.weight(.semibold))
                .lineLimit(1)
                .foregroundStyle(isFollowing ? Color.primary : Color.white)
                .contentTransition(.symbolEffect(.replace))
                .frame(maxWidth: .infinity)
                .frame(height: 44)
                .glassEffect(Glass.regular.tint(isFollowing ? nil : settings.accentColor).interactive(), in: .capsule)
                .contentShape(.capsule)
        } else {
            Text(isFollowing ? "Following" : "Follow")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(isFollowing ? Color.primary : Color.white)
                .contentTransition(.interpolate)
                .padding(.horizontal, Layout.screenPadding)
                .frame(height: 38)
                .glassEffect(Glass.regular.tint(isFollowing ? nil : settings.accentColor).interactive(), in: .capsule)
                .contentShape(.capsule)
        }
    }
}

/// YouTube's follow: the shared button, which tells YouTube straight away.
struct SubscribeButton: View {
    let channelId: String
    let isSubscribed: Bool
    /// Spelled out with an icon and as wide as it can be, for the channel page's header.
    var isLarge = false
    let onChange: (Bool) -> Void

    var body: some View {
        FollowButton(isFollowing: isSubscribed, isLarge: isLarge, action: toggle)
    }

    private func toggle() {
        Self.set(!isSubscribed, channelId: channelId, onChange: onChange)
    }

    /// Shows the change straight away, and takes it back if YouTube refuses.
    static func set(_ target: Bool, channelId: String, onChange: @escaping (Bool) -> Void) {
        onChange(target)
        Subscriptions.shared.setSubscribed(channelId, target)
        Task {
            let tube = InnerTubeClient.woofplay
            do {
                _ = target ? try await tube.subscribe(channelId: channelId) : try await tube.unsubscribe(channelId: channelId)
            } catch {
                onChange(!target)
                Subscriptions.shared.setSubscribed(channelId, !target)
            }
        }
    }
}
