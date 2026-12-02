import SwiftUI
import SwiftyTube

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
