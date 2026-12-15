import MediaPlayer
import SwiftyTube
import UIKit

/// The picture iOS shows for what's playing, on the Lock Screen and in the Dynamic Island.
@MainActor
enum NowPlayingArt {
    /// A stream shows who's streaming, a Short its own upright cover, and a video its thumbnail.
    static func address(for video: YouTubeVideo, isLive: Bool, channelAvatar: String?) -> String {
        if isLive, let avatar = video.channelAvatarURL ?? channelAvatar { return larger(avatar) }
        if video.isShort { return "https://i.ytimg.com/vi/\(video.videoId)/oardefault.jpg" }
        return video.cover
    }

    /// Avatars come small enough for a row, which blurs on the Lock Screen.
    static func larger(_ avatar: String) -> String {
        avatar
            .replacingOccurrences(of: "-70x70.", with: "-300x300.")
            .replacingOccurrences(of: #"=s\d+-"#, with: "=s512-", options: .regularExpression)
    }

    /// The middle square of a picture, so an upright Short fills the square artwork.
    static func squareCrop(width: Int, height: Int) -> CGRect {
        let side = min(width, height)
        return CGRect(x: (width - side) / 2, y: (height - side) / 2, width: side, height: side)
    }

    /// iOS asks for the picture from a background thread, so the closure mustn't belong to the main actor.
    nonisolated static func artwork(_ image: UIImage) -> MPMediaItemArtwork {
        MPMediaItemArtwork(boundsSize: image.size) { _ in image }
    }

    static func squared(_ image: UIImage) -> UIImage {
        guard let picture = image.cgImage,
              let cut = picture.cropping(to: squareCrop(width: picture.width, height: picture.height)) else { return image }
        return UIImage(cgImage: cut, scale: image.scale, orientation: image.imageOrientation)
    }

    #if DEBUG
    static func selfCheck() {
        let twitch = YouTubeVideo(videoId: "twitch:a", title: "", channelAvatarURL: "https://x/a-profile_image-70x70.png", isLive: true)
        assert(address(for: twitch, isLive: true, channelAvatar: nil) == "https://x/a-profile_image-300x300.png")
        let live = YouTubeVideo(videoId: "b", title: "", thumbnailURL: "https://t/b.jpg", isLive: true)
        assert(address(for: live, isLive: true, channelAvatar: "https://yt3/c=s88-c-k") == "https://yt3/c=s512-c-k")
        assert(address(for: live, isLive: false, channelAvatar: nil) == "https://t/b.jpg")
        let short = YouTubeVideo(videoId: "s", title: "", thumbnailURL: "https://t/s.jpg", isShort: true)
        assert(address(for: short, isLive: false, channelAvatar: nil) == "https://i.ytimg.com/vi/s/oardefault.jpg")
        assert(address(for: YouTubeVideo(videoId: "f", title: ""), isLive: false, channelAvatar: nil) == "https://i.ytimg.com/vi/f/hqdefault.jpg")
        assert(squareCrop(width: 720, height: 1280) == CGRect(x: 0, y: 280, width: 720, height: 720))
        assert(squareCrop(width: 1280, height: 720) == CGRect(x: 280, y: 0, width: 720, height: 720))
    }
    #endif
}
