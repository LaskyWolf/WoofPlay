import SwiftUI
import SwiftyTube

struct ShortsShelf: View {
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
struct NewVideosCard: View {
    let videos: [YouTubeVideo]

    var body: some View {
        NewVideosFrame {
            ForEach(videos, id: \.videoId) { NewVideoRibbon(video: $0) }
        }
    }
}

/// Landscape's New Videos: the same card stood on end, each video a coloured row that scrolls down.
struct NewVideosColumn: View {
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
struct LoadingNewVideos: View {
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
enum ShortAvatars {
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

struct VideoShelf: View {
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

struct PostRow: View {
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
