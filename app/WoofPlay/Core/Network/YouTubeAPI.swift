import Foundation
import SwiftyTube

private struct Unchecked<Value>: @unchecked Sendable {
    let value: Value
}

/// For long reads of YouTube's pages, so scrolling doesn't stall while they run.
func offMain<Value>(_ work: @escaping @Sendable () -> Value) async -> Value {
    await Task.detached { Unchecked(value: work()) }.value.value
}

/// Small helpers for reading YouTube's deeply nested JSON.
enum JSON {
    static func first(_ key: String, in object: Any?) -> Any? {
        if let dict = object as? [String: Any] {
            if let value = dict[key] { return value }
            for value in dict.values {
                if let found = first(key, in: value) { return found }
            }
        } else if let array = object as? [Any] {
            for value in array {
                if let found = first(key, in: value) { return found }
            }
        }
        return nil
    }

    static func string(_ key: String, in object: Any?) -> String? {
        first(key, in: object) as? String
    }

    /// YouTube writes text as a string, `simpleText`, `content` or a list of `runs`.
    static func text(_ object: Any?) -> String? {
        if let string = object as? String { return string }
        guard let dict = object as? [String: Any] else { return nil }
        if let text = dict["simpleText"] as? String ?? dict["content"] as? String { return text }
        let runs = (dict["runs"] as? [[String: Any]])?.compactMap { $0["text"] as? String }
        return runs?.joined()
    }

    /// A description with its links. YouTube points them at the text by UTF-16 offset, as NSString counts.
    static func linkedText(_ object: Any?) -> AttributedString? {
        guard let dict = object as? [String: Any], let content = dict["content"] as? String else { return nil }
        let text = NSMutableAttributedString(string: content)
        for run in dict["commandRuns"] as? [[String: Any]] ?? [] {
            guard let start = run["startIndex"] as? Int, let length = run["length"] as? Int,
                  start >= 0, length > 0, start + length <= text.length,
                  let address = string("url", in: first("webCommandMetadata", in: run)),
                  let url = linkURL(address) else { continue }
            text.addAttribute(.link, value: url, range: NSRange(location: start, length: length))
        }
        let characters = content as NSString
        let visible = CharacterSet.whitespacesAndNewlines.inverted
        let head = characters.rangeOfCharacter(from: visible)
        guard head.location != NSNotFound else { return nil }
        let tail = characters.rangeOfCharacter(from: visible, options: .backwards)
        return AttributedString(text.attributedSubstring(from: NSRange(location: head.location, length: NSMaxRange(tail) - head.location)))
    }

    /// Links inside YouTube are paths. Outside ones go through its redirect page, which carries the address in q.
    static func linkURL(_ address: String) -> URL? {
        guard let url = URL(string: address, relativeTo: URL(string: "https://www.youtube.com"))?.absoluteURL else { return nil }
        guard url.path == "/redirect",
              let target = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "q" })?.value else { return url }
        return URL(string: target)
    }

    static func lastThumbnail(_ object: Any?) -> String? {
        let thumbnails = first("thumbnails", in: object) as? [[String: Any]]
        guard let url = thumbnails?.last?["url"] as? String else { return nil }
        return url.hasPrefix("//") ? "https:" + url : url
    }
}

struct YouTubeAPIError: LocalizedError {
    let errorDescription: String?
}

/// SwiftyTube keeps its generic POST internal, so endpoints it has no method
/// for are sent from here with the same headers as its WEB client.
enum YouTubeAPI {
    /// Answers in the phone's language. `context` adds to what YouTube is told about the app, or replaces parts of it.
    static func post(_ endpoint: String, body: [String: Any], context: [String: Any] = [:]) async throws -> [String: Any] {
        let auth = await InnerTubeClient.woofplay.currentAuth()
        let client = YouTubeClient.web

        var clientContext: [String: Any] = [
            "clientName": client.clientName,
            "clientVersion": client.clientVersion,
            "hl": Locale.current.language.languageCode?.identifier ?? "en",
            "gl": Locale.current.region?.identifier ?? "US",
            "userAgent": client.userAgent,
            "platform": "DESKTOP"
        ]
        clientContext["visitorData"] = auth.visitorData
        clientContext.merge(context) { $1 }
        var payload = body
        var user: [String: Any] = ["lockedSafetyMode": false]
        // Without this, an account with several channels answers as its main channel.
        user["onBehalfOfUser"] = secondaryChannel(in: auth.dataSyncId)
        payload["context"] = ["client": clientContext, "user": user]

        var request = URLRequest(url: YouTubeService.youtube.baseURL.appendingPathComponent(endpoint))
        request.httpMethod = "POST"
        request.httpBody = try JSONSerialization.data(withJSONObject: payload)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        signIn(&request, auth: auth)

        let (data, response) = try await URLSession.shared.data(for: request)
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200...299).contains(status) else {
            let message = (json["error"] as? [String: Any])?["message"] as? String
            FileLog.shared.append("api", "ERROR", "\(endpoint): HTTP \(status) \(message ?? "")")
            throw YouTubeAPIError(errorDescription: "\(endpoint): \(message ?? "HTTP \(status)")")
        }
        if JSON.string("status", in: json["actionResult"]) == "STATUS_FAILED" {
            throw YouTubeAPIError(errorDescription: JSON.text(JSON.first("feedback", in: json["actionResult"])) ?? "YouTube refused this action.")
        }
        return json
    }

    /// Gives up quickly and says no, because the video is waiting to open.
    static func isShort(videoId: String) async -> Bool {
        await withTaskGroup(of: Bool?.self) { group in
            group.addTask {
                guard let json = try? await post("player", body: ["videoId": videoId]) else { return false }
                return JSON.first("isShortsEligible", in: json) as? Bool ?? false
            }
            group.addTask {
                try? await Task.sleep(for: .seconds(1.5))
                return nil
            }
            let answer = await group.next() ?? nil
            group.cancelAll()
            return answer ?? false
        }
    }

    /// YouTube answers a members-only video with an offer to join the channel.
    static func isMembersOnly(videoId: String) async -> Bool {
        guard let json = try? await post("player", body: ["videoId": videoId]) else { return false }
        return JSON.string("offerId", in: json["playabilityStatus"]) == "sponsors_only_video"
    }

    /// Turns a path such as /@handle into the channel's id.
    static func channelId(at path: String) async throws -> String {
        let endpoint = try? await resolve(path)
        guard let id = JSON.string("browseId", in: endpoint), id.hasPrefix("UC") else {
            throw YouTubeAPIError(errorDescription: "YouTube can't find this channel.")
        }
        return id
    }

    /// Where a youtube.com path leads, such as a browse page or a video.
    static func resolve(_ path: String) async throws -> Any? {
        try await post("navigation/resolve_url", body: ["url": "https://www.youtube.com" + path])["endpoint"]
    }

    /// A clip is a stretch of a video. Its page gives the video and where the stretch starts.
    // ponytail: plays from the start of the clip to the end of the video; stopping at the clip's end needs its player config.
    static func clip(_ id: String) async throws -> (videoId: String, start: Double?) {
        let endpoint = try await resolve("/clip/" + id)
        guard let videoId = JSON.string("videoId", in: endpoint) else {
            throw YouTubeAPIError(errorDescription: "YouTube can't find this clip.")
        }
        return (videoId, (JSON.first("startTimeSeconds", in: endpoint) as? NSNumber)?.doubleValue)
    }

    /// Opens one of the addresses YouTube gives for reporting playback. These carry the sign-in,
    /// so they only ever go to YouTube itself and never follow a redirect elsewhere.
    static func ping(_ url: URL) async throws {
        guard isYouTube(url) else { throw URLError(.badURL) }
        var request = URLRequest(url: url)
        signIn(&request, auth: await InnerTubeClient.woofplay.currentAuth())
        _ = try await URLSession.shared.data(for: request, delegate: NoRedirects())
    }

    /// Google writes this as "channel||account" for a secondary channel and "account||" for the main one.
    static func secondaryChannel(in dataSyncId: String?) -> String? {
        guard let parts = dataSyncId?.components(separatedBy: "||"), parts.count == 2, !parts[1].isEmpty else { return nil }
        return parts[0]
    }

    private static func isYouTube(_ url: URL) -> Bool {
        guard url.scheme == "https", let host = url.host() else { return false }
        return host == "youtube.com" || host.hasSuffix(".youtube.com")
    }

    static func setLike(_ status: String, videoId: String) async throws {
        let tube = InnerTubeClient.woofplay
        switch status {
        case "LIKE": _ = try await tube.like(videoId: videoId)
        case "DISLIKE": _ = try await tube.dislike(videoId: videoId)
        default: _ = try await tube.unlike(videoId: videoId)
        }
    }

    /// Sets a playlist's cover as Woof Music does, the way YouTube Music's own page works: the upload gives
    /// the picture an id, and an edit puts it on the playlist. Returns its address, when YouTube gives one.
    /// YouTube doesn't document this, so each step says when it's the one that fails.
    static func setPlaylistCover(_ jpeg: Data, of playlistId: String) async throws -> String? {
        let auth = await InnerTubeClient.woofplay.currentAuth()
        guard let sapisid = auth.sapisid else {
            throw YouTubeAPIError(errorDescription: "Sign in to change a playlist's cover.")
        }
        let origin = YouTubeService.music.origin

        func refused(_ step: String) -> YouTubeAPIError {
            YouTubeAPIError(errorDescription: "YouTube refused the cover (\(step)).")
        }

        // Carries the sign-in, so it only goes to YouTube itself and never follows a redirect elsewhere.
        func send(_ body: Data?, to url: URL, headers: [String: String], step: String) async throws -> (Data, HTTPURLResponse) {
            guard isYouTube(url) else { throw refused(step) }
            var request = URLRequest(url: url)
            request.httpMethod = "POST"
            request.httpBody = body
            request.httpShouldHandleCookies = false
            request.setValue(auth.cookies.map { "\($0.key)=\($0.value)" }.joined(separator: "; "), forHTTPHeaderField: "Cookie")
            request.setValue(SAPISIDAuth.authorizationHeader(sapisid: sapisid, origin: origin), forHTTPHeaderField: "Authorization")
            request.setValue(origin, forHTTPHeaderField: "Origin")
            request.setValue(origin, forHTTPHeaderField: "X-Origin")
            request.setValue(origin + "/", forHTTPHeaderField: "Referer")
            request.setValue("0", forHTTPHeaderField: "X-Goog-AuthUser")
            request.setValue(secondaryChannel(in: auth.dataSyncId), forHTTPHeaderField: "X-Goog-PageId")
            request.setValue("application/x-www-form-urlencoded;charset=utf-8", forHTTPHeaderField: "Content-Type")
            for (field, value) in headers { request.setValue(value, forHTTPHeaderField: field) }
            let (data, response) = try await URLSession.shared.data(for: request, delegate: NoRedirects())
            guard let response = response as? HTTPURLResponse, response.statusCode == 200 else { throw refused(step) }
            return (data, response)
        }

        guard let start = URL(string: origin + "/playlist_image_upload/playlist_custom_thumbnail") else { throw refused("upload start") }
        let (_, session) = try await send(nil, to: start, headers: [
            "X-Goog-Upload-Protocol": "resumable",
            "X-Goog-Upload-Command": "start",
            "X-Goog-Upload-Header-Content-Length": String(jpeg.count),
        ], step: "upload start")
        guard let upload = session.value(forHTTPHeaderField: "x-goog-upload-url").flatMap({ URL(string: $0) }) else {
            throw refused("upload start")
        }

        let (reply, _) = try await send(jpeg, to: upload, headers: [
            "X-Goog-Upload-Command": "upload, finalize",
            "X-Goog-Upload-Offset": "0",
        ], step: "image upload")
        guard let json = (try? JSONSerialization.jsonObject(with: reply)) as? [String: Any],
              let blobId = json["encryptedBlobId"] as? String else { throw refused("image upload") }

        let response = try await InnerTubeClient(config: .music, auth: auth).editPlaylist(
            playlistId: playlistId.hasPrefix("VL") ? String(playlistId.dropFirst(2)) : playlistId,
            actions: [[
                "action": "ACTION_SET_CUSTOM_THUMBNAIL",
                "addedCustomThumbnail": [
                    "imageKey": ["type": "PLAYLIST_IMAGE_TYPE_CUSTOM_THUMBNAIL", "name": "studio_square_thumbnail"],
                    "playlistScottyEncryptedBlobId": blobId,
                ] as [String: Any],
            ]]
        )
        guard response["status"] as? String == "STATUS_SUCCEEDED" else { throw refused("playlist update") }
        // The header also has the owner's picture, so this reads only the cover's own field.
        let header = JSON.first("musicResponsiveHeaderRenderer", in: response["newHeader"]) as? [String: Any]
        return JSON.lastThumbnail(header?["thumbnail"])
    }

    static func selfCheck() {
        let linked = JSON.linkedText(["content": " Go ▶ here\n", "commandRuns": [
            ["startIndex": 4, "length": 4, "onTap": ["innertubeCommand": ["commandMetadata": ["webCommandMetadata": ["url": "/watch?v=dQw4w9WgXcQ&t=42s"]]]]],
        ]])
        assert(linked.map { String($0.characters) } == "Go ▶ here")
        assert(linked?.runs.compactMap(\.link).first?.absoluteString == "https://www.youtube.com/watch?v=dQw4w9WgXcQ&t=42s")
        assert(JSON.linkURL("https://www.youtube.com/redirect?event=x&q=https%3A%2F%2Flinktr.ee%2Frick")?.absoluteString == "https://linktr.ee/rick")
        assert(isYouTube(URL(string: "https://s.youtube.com/api/stats/watchtime")!))
        assert(isYouTube(URL(string: "https://www.youtube.com/api/stats/playback")!))
        assert(!isYouTube(URL(string: "http://www.youtube.com/")!))
        assert(!isYouTube(URL(string: "https://notyoutube.com/")!))
        assert(!isYouTube(URL(string: "https://youtube.com.example.org/")!))

        assert(secondaryChannel(in: "channel||account") == "channel")
        assert(secondaryChannel(in: "account||") == nil)
        assert(secondaryChannel(in: "account") == nil)
        assert(secondaryChannel(in: nil) == nil)
    }

    private static func signIn(_ request: inout URLRequest, auth: AuthState) {
        let client = YouTubeClient.web
        let origin = YouTubeService.youtube.origin
        request.httpShouldHandleCookies = false
        request.setValue("\(client.clientId)", forHTTPHeaderField: "X-YouTube-Client-Name")
        request.setValue(client.clientVersion, forHTTPHeaderField: "X-YouTube-Client-Version")
        request.setValue(origin, forHTTPHeaderField: "X-Origin")
        request.setValue(origin, forHTTPHeaderField: "Origin")
        request.setValue(origin + "/", forHTTPHeaderField: "Referer")
        request.setValue(client.userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("0", forHTTPHeaderField: "X-Goog-AuthUser")
        request.setValue(secondaryChannel(in: auth.dataSyncId), forHTTPHeaderField: "X-Goog-PageId")
        request.setValue(auth.visitorData, forHTTPHeaderField: "X-Goog-Visitor-Id")
        request.setValue(auth.cookies.map { "\($0.key)=\($0.value)" }.joined(separator: "; "), forHTTPHeaderField: "Cookie")
        if let sapisid = auth.sapisid {
            request.setValue(SAPISIDAuth.authorizationHeader(sapisid: sapisid, origin: origin), forHTTPHeaderField: "Authorization")
        }
    }
}

final class NoRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest) async -> URLRequest? {
        nil
    }
}

struct Chapter: Hashable {
    let title: String
    let start: Double
}

/// Everything on the video page that SwiftyTube's watch parser leaves out.
struct WatchDetails {
    var description: AttributedString?
    var views: String?
    /// How long ago it was published, such as "3 days ago".
    var age: String?
    var date: String?
    var channelTitle: String?
    var channelId: String?
    var channelAvatar: String?
    var subscribers: String?
    var isSubscribed = false
    var likeCount: String?
    var likeCountLiked: String?
    var likeStatus = "INDIFFERENT"
    var related: [YouTubeVideo] = []
    var commentsToken: String?
    var collaborators: [Collaborator] = []
    var commentCount: String?
    var dislikeCount: Int?
    var topComment: Comment?
    var isInWatchLater = false
    var chapters: [Chapter] = []

    init(json page: [String: Any], videoId: String) {
        // Up Next would otherwise list the promoted videos YouTube puts among the suggestions.
        let json = YouTubeAdFilter.removingAds(from: page)
        let secondary = JSON.first("videoSecondaryInfoRenderer", in: json)
        let primary = JSON.first("videoPrimaryInfoRenderer", in: json)
        let owner = JSON.first("videoOwnerRenderer", in: secondary)
        let subscribeButton = JSON.first("subscribeButtonRenderer", in: secondary) as? [String: Any]
        let likeButton = JSON.first("segmentedLikeDislikeButtonViewModel", in: json)
        // The like and dislike buttons have the same shape, so this names the like side.
        let toggle = JSON.first("toggleButtonViewModel", in: JSON.first("likeButtonViewModel", in: likeButton))

        description = JSON.linkedText(JSON.first("attributedDescription", in: secondary))
        views = JSON.text(JSON.first("viewCount", in: JSON.first("videoViewCountRenderer", in: primary)))
        age = JSON.text(JSON.first("relativeDateText", in: primary))
        date = JSON.text(JSON.first("dateText", in: primary))
        collaborators = Collaborator.all(in: owner)
        // A video with several creators has only attributedTitle, and its collaborator list also has titles.
        channelTitle = JSON.text((owner as? [String: Any])?["attributedTitle"]) ?? JSON.text(JSON.first("title", in: owner))
        channelId = subscribeButton?["channelId"] as? String ?? JSON.string("browseId", in: JSON.first("navigationEndpoint", in: owner))
        channelAvatar = JSON.lastThumbnail(JSON.first("thumbnail", in: owner)) ?? collaborators.first?.avatar
        subscribers = JSON.text(JSON.first("subscriberCountText", in: owner))
        isSubscribed = subscribeButton?["subscribed"] as? Bool ?? false
        likeCount = JSON.string("title", in: JSON.first("defaultButtonViewModel", in: toggle))
        likeCountLiked = JSON.string("title", in: JSON.first("toggledButtonViewModel", in: toggle))
        likeStatus = JSON.string("likeStatus", in: likeButton) ?? "INDIFFERENT"

        let watch = YouTubeWatchParser.watch(in: json, videoId: videoId)
        let panels = json["engagementPanels"] as? [[String: Any]] ?? []
        let commentsPanel = panels.first { JSON.string("panelIdentifier", in: $0) == "engagement-panel-comments-section" }
        commentCount = JSON.text(JSON.first("contextualInfo", in: commentsPanel))
        let markers = JSON.first("markersMap", in: json) as? [[String: Any]] ?? []
        let chapterMap = markers.first { $0["key"] as? String == "DESCRIPTION_CHAPTERS" }
        let chapterList = JSON.first("chapters", in: chapterMap) as? [[String: Any]] ?? []
        chapters = chapterList.compactMap { item in
            guard let chapter = item["chapterRenderer"] as? [String: Any],
                  let title = JSON.text(chapter["title"]),
                  let milliseconds = chapter["timeRangeStartMillis"] as? Double else { return nil }
            return Chapter(title: title, start: milliseconds / 1000)
        }
        if chapters.isEmpty {
            let autoPanel = panels.first { JSON.string("panelIdentifier", in: $0) == "engagement-panel-macro-markers-auto-chapters" }
            let markerList = JSON.first("contents", in: JSON.first("macroMarkersListRenderer", in: autoPanel)) as? [[String: Any]] ?? []
            chapters = markerList.compactMap { item in
                guard let marker = item["macroMarkersListItemRenderer"] as? [String: Any],
                      let title = JSON.text(marker["title"]),
                      let start = JSON.first("startTimeSeconds", in: marker["onTap"]) as? Double else { return nil }
                return Chapter(title: title, start: start)
            }
        }
        related = LockupDetails.fixed(watch.related, in: json["contents"])
        commentsToken = watch.commentsContinuation
    }
}
