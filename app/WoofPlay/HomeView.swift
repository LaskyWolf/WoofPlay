import SwiftUI
import SwiftyTube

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
                page
            }
            .tabRoot(title: AppTab.home.title, tab: .home) {
                chipsRow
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
            .onChange(of: scenePhase) { sceneChanged() }
        }
    }

    /// Back from the background, History may have gained videos watched elsewhere.
    private func sceneChanged() {
        // Control Center only makes the app inactive, which changes nothing.
        if scenePhase == .background { wasInBackground = true }
        if scenePhase == .active, wasInBackground {
            wasInBackground = false
            Task { await history.load(.browse(YouTubeFeeds.history)) }
        }
    }

    @ViewBuilder
    private var page: some View {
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

    @ViewBuilder
    private var chipsRow: some View {
        if !model.chips.isEmpty || !model.isLoading {
            FilterChips(titles: [Self.streamsChip] + model.chips.map(\.title), selected: selectedChip, onTap: tapChip)
        } else {
            LoadingChips()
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
