import AVFoundation
import Combine
import MediaPlayer
import SwiftUI
import SwiftyTube

/// Where each video was left, on this device.
enum WatchPositions {
    static func reload() {
        positions = ProfileStorage.defaults.dictionary(forKey: key) as? [String: Double] ?? [:]
    }

    private static let key = "watchPositions"
    private static let minimumPosition = 10.0
    static let finishedFraction = 0.95
    private static let saveEverySeconds = 5
    // ponytail: grows by one number per video watched; prune by date if it ever gets large.
    private static var positions = ProfileStorage.defaults.dictionary(forKey: key) as? [String: Double] ?? [:]

    static func start(for video: YouTubeVideo) -> Double {
        positions[video.videoId] ?? 0
    }

    /// Reports go out every 30 seconds and YouTube's progress is a whole percent, so a smaller
    /// difference than this is the same viewing. A bigger one is another device.
    static func handoff(local: Double, account: Double?, duration: Double?) -> Double {
        guard let account else { return local }
        if let duration, duration > 0, account / duration >= finishedFraction { return local }
        let margin = max(handoffMargin, (duration ?? 0) * 0.02)
        return abs(account - local) > margin ? account : local
    }

    private static let handoffMargin = 45.0

    /// YouTube's own progress, for a video this phone has no position for.
    static func seed(videoId: String, time: Double) {
        if positions[videoId] == nil { positions[videoId] = time }
    }

    /// From 0 to 1, for the line on a thumbnail.
    static func progress(of video: YouTubeVideo) -> Double? {
        guard let position = positions[video.videoId], let duration = video.durationSeconds, duration > 0 else { return nil }
        return min(position / Double(duration), 1)
    }

    static func save(videoId: String, time: Double, duration: Double) {
        guard SearchSettings.recordsWatching else { return }
        if time / duration >= finishedFraction {
            guard positions.removeValue(forKey: videoId) != nil else { return }
        } else if time >= minimumPosition, Int(time) % saveEverySeconds == 0, Int(positions[videoId] ?? -1) != Int(time) {
            positions[videoId] = time
        } else {
            return
        }
        ProfileStorage.defaults.set(positions, forKey: key)
    }
}
