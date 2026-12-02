import AVKit
import SwiftUI
import SwiftyTube

struct SeekHint {
    let id = UUID()
    let isLeading: Bool
    /// A live stream jumping to its newest moment.
    var goesLive = false
    /// Double taps in a row add up.
    let seconds: Int
}

/// What the player's gestures ask for, apart from the views so tests can check it.
@MainActor
enum PlayerGesture {
    static let skipSeconds = 10
    static let exitFullscreenDistance: CGFloat = 60
    /// The same distance upward opens Up Next.
    static let upNextDistance: CGFloat = 60
    /// A pinch smaller than this is two fingers resting on the screen.
    static let pinchMargin: CGFloat = 0.05

    enum DoubleTap: Equatable {
        case goLive
        case skip(by: Double)
    }

    enum DragEnd: Equatable {
        case openUpNext, closePanel, exitFullscreen
    }

    /// Nil when the tap does nothing: a live stream can't skip, but its right side catches up with the stream.
    static func doubleTap(isLeading: Bool, isLive: Bool, liveDelay: Double, previous: SeekHint?) -> (action: DoubleTap, hint: SeekHint)? {
        if isLive {
            guard !isLeading, liveDelay >= LiveTag.lagTolerance else { return nil }
            return (.goLive, SeekHint(isLeading: false, goesLive: true, seconds: 0))
        }
        let earlier = previous?.isLeading == isLeading ? previous?.seconds ?? 0 : 0
        return (.skip(by: Double(isLeading ? -skipSeconds : skipSeconds)), SeekHint(isLeading: isLeading, seconds: earlier + skipSeconds))
    }

    static func dragEnd(height: CGFloat, hasPanel: Bool) -> DragEnd? {
        if height < -upNextDistance { return .openUpNext }
        if height > exitFullscreenDistance { return hasPanel ? .closePanel : .exitFullscreen }
        return nil
    }

    /// Whether the video should fill the screen after a pinch. Nil leaves it as it is.
    static func fillsScreen(afterPinch scale: CGFloat, isFullscreen: Bool) -> Bool? {
        guard isFullscreen, abs(scale - 1) > pinchMargin else { return nil }
        return scale > 1
    }
}

/// What the Like and Dislike buttons show, and what a tap on each asks YouTube for.
struct LikeState {
    let isLiked: Bool
    let isDisliked: Bool
    let likeText: String
    /// Nil when YouTube gives no count.
    let dislikeText: String?

    init(_ details: WatchDetails) {
        let liked = details.likeStatus == "LIKE"
        let disliked = details.likeStatus == "DISLIKE"
        isLiked = liked
        isDisliked = disliked
        likeText = (liked ? details.likeCountLiked : details.likeCount) ?? "Like"
        dislikeText = details.dislikeCount.map { ($0 + (disliked ? 1 : 0)).compactText }
    }

    var statusAfterLikeTap: String { isLiked ? "INDIFFERENT" : "LIKE" }
    var statusAfterDislikeTap: String { isDisliked ? "INDIFFERENT" : "DISLIKE" }
}

extension Storyboard {
    /// Where one frame sits on its preview sheet.
    func area(column: Int, row: Int) -> CGRect {
        CGRect(x: frameSize.width * CGFloat(column), y: frameSize.height * CGFloat(row), width: frameSize.width, height: frameSize.height)
    }
}
