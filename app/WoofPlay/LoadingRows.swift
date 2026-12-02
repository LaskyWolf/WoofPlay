import SwiftUI
import SwiftyTube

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
