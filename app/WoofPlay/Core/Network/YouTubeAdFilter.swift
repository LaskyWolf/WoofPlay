import Foundation

/// Takes YouTube's ads out of a page before anything reads it.
/// The parsers find videos anywhere in a page, so a promoted video inside an ad slot would show as a normal one.
enum YouTubeAdFilter {
    /// The blocks YouTube puts ads and its own promotions in. A new kind of ad only needs its name here.
    static let adKeys: Set<String> = [
        "adSlotRenderer", "inFeedAdLayoutRenderer", "promotedVideoRenderer", "compactPromotedVideoRenderer",
        "promotedSparklesWebRenderer", "promotedSparklesTextSearchRenderer", "searchPyvRenderer",
        "videoMastheadAdV3Renderer", "statementBannerRenderer", "brandVideoShelfRenderer",
        "brandVideoSingletonRenderer", "bannerPromoRenderer", "mealbarPromoRenderer", "primetimePromoRenderer",
        "adsEngagementPanelContentRenderer"
    ]

    /// The page without its ads. An item left with nothing but an ad goes too, so no empty row stays behind.
    static func removingAds(from json: [String: Any]) -> [String: Any] {
        clean(json) as? [String: Any] ?? [:]
    }

    /// A Short in the Shorts feed that is an ad: its watch command carries ad details.
    static func isAd(shortsEntry entry: [String: Any]) -> Bool {
        JSON.first("adClientParams", in: entry["command"]) != nil || containsAd(entry)
    }

    private static func clean(_ node: Any) -> Any? {
        if let array = node as? [Any] {
            return array.compactMap(clean)
        }
        guard let dict = node as? [String: Any] else { return node }
        var kept: [String: Any] = [:]
        for (key, value) in dict where !adKeys.contains(key) {
            if let value = clean(value) { kept[key] = value }
        }
        // `richItemRenderer: {content: {adSlotRenderer}}` would otherwise stay as an empty item.
        if kept.isEmpty, !dict.isEmpty, containsAd(dict) { return nil }
        return kept
    }

    private static func containsAd(_ node: Any) -> Bool {
        if let array = node as? [Any] { return array.contains(where: containsAd) }
        guard let dict = node as? [String: Any] else { return false }
        return dict.keys.contains(where: adKeys.contains) || dict.values.contains(where: containsAd)
    }

    #if DEBUG
    static func selfCheck() {
        let video: [String: Any] = ["videoRenderer": ["videoId": "real"]]
        let ad: [String: Any] = ["richItemRenderer": ["content": ["adSlotRenderer": ["videoRenderer": ["videoId": "ad"]]]]]
        let page: [String: Any] = ["contents": [video, ad, ["compactPromotedVideoRenderer": ["videoId": "ad2"]]]]
        let cleaned = removingAds(from: page)
        assert((cleaned["contents"] as? [Any])?.count == 1, "Only the real video is left")
        assert(JSON.first("videoId", in: cleaned) as? String == "real")
        assert(!containsAd(cleaned))
        assert(removingAds(from: ["empty": [String: Any]()])["empty"] != nil, "An empty block that held no ad stays")
        let adShort: [String: Any] = ["command": ["reelWatchEndpoint": ["videoId": "x", "adClientParams": ["isAd": true]]]]
        assert(isAd(shortsEntry: adShort))
        assert(!isAd(shortsEntry: ["command": ["reelWatchEndpoint": ["videoId": "y"]]]))
    }
    #endif
}
