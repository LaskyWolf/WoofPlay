import AVFoundation
import Combine
import MediaPlayer
import SwiftUI
import SwiftyTube

/// YouTube hides dislike counts, so this is Return YouTube Dislike's community estimate.
struct VoteCounts {
    let likes: Int
    let dislikes: Int
}

@MainActor
enum DislikeCounts {
    static let enabledKey = "showsDislikeCounts"
    private static var cache: [String: VoteCounts] = [:]
    /// The service limits requests, so a refusal stops them for a while.
    private static var pausedUntil = Date.distantPast

    static func cached(videoId: String) -> VoteCounts? {
        cache[videoId]
    }

    static func votes(videoId: String) async -> VoteCounts? {
        guard !SearchSettings.isIncognito else { return nil }
        if let known = cache[videoId] { return known }
        guard UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? true, Date() > pausedUntil,
              let url = URL(string: "https://returnyoutubedislikeapi.com/votes?videoId=\(videoId)"),
              let (data, response) = try? await URLSession.shared.data(from: url) else { return nil }
        if (response as? HTTPURLResponse)?.statusCode == 429 {
            pausedUntil = Date().addingTimeInterval(60)
            return nil
        }
        guard let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let likes = json["likes"] as? Int, let dislikes = json["dislikes"] as? Int else { return nil }
        let votes = VoteCounts(likes: likes, dislikes: dislikes)
        cache[videoId] = votes
        return votes
    }

    static func fetch(videoId: String) async -> Int? {
        await votes(videoId: videoId)?.dislikes
    }
}
