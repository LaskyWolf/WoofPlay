import Combine
import Foundation
import SwiftyTube

struct TwitchError: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

/// A live Twitch channel. It travels through the app as a `YouTubeVideo` whose id starts with "twitch:",
/// so the player page, the floating player, Picture in Picture and the lock screen treat it like any live video.
struct TwitchChannel: Identifiable, Equatable {
    let login: String
    let name: String
    let title: String
    let game: String
    let viewers: Int
    let thumbnail: String
    var avatar: String?
    /// The channel's About text.
    var bio: String?
    var id: String { login }

    var video: YouTubeVideo {
        YouTubeVideo(
            videoId: Twitch.videoIdPrefix + login, title: title, channelTitle: name, thumbnailURL: thumbnail,
            channelAvatarURL: avatar, viewCountText: "\(viewers.formatted(.number.notation(.compactName))) watching",
            publishedTimeText: game.isEmpty ? nil : game, isLive: true
        )
    }
}

/// A Twitch channel the user follows, live or not.
struct TwitchFollow: Identifiable, Equatable {
    let login: String
    let name: String
    let avatar: String?
    /// What's on now, or nil when offline.
    let live: TwitchChannel?
    /// The YouTube channels among its social links, as lowercased path parts such as "@zwag" or "uc…".
    let youTubeKeys: Set<String>
    var id: String { login }
}

extension YouTubeVideo {
    /// Set for a live Twitch stream.
    var twitchLogin: String? { Twitch.login(inVideoId: videoId) }
    /// Any Twitch item: a live stream, a past broadcast or a clip.
    var isTwitch: Bool { Twitch.isTwitch(videoId) }
}

/// Twitch's playback: a token from its GQL API, then the HLS playlist from its usher server.
enum Twitch {
    /// The ID of Twitch's own web player. GQL accepts no other, so playback can't use the app the user registered.
    private static let webClientId = "kimne78kx3ncx6brgo4mv6wki5h1ko"
    /// Tokens for the pop-out player came with no pre-roll ad, while "site" tokens got one in 6 of 8 tries.
    static let playerType = "popout"

    static let videoIdPrefix = "twitch:"
    /// Past broadcasts and clips play like videos: they have a length and can be sought.
    static let vodPrefix = "twitchvod:"
    static let clipPrefix = "twitchclip:"

    static func isTwitch(_ videoId: String) -> Bool {
        [videoIdPrefix, vodPrefix, clipPrefix].contains { videoId.hasPrefix($0) }
    }

    static func login(inVideoId videoId: String) -> String? {
        videoId.hasPrefix(videoIdPrefix) ? String(videoId.dropFirst(videoIdPrefix.count)) : nil
    }

    /// What's on now. Throws when the channel doesn't exist or isn't live.
    static func channel(_ name: String) async throws -> TwitchChannel {
        let login = name.lowercased()
        let data = try await gql("""
        query($login: String!) {
          user(login: $login) { \(userFields) }
        }
        """, ["login": login])
        guard let user = data["user"] as? [String: Any] else { throw TwitchError("There's no Twitch channel called \(name).") }
        let display = user["displayName"] as? String ?? name
        guard let stream = live(user) else { throw TwitchError("\(display) is offline.") }
        return stream
    }

    private static let userFields = "login displayName description profileImageURL(width: 70) stream { title viewersCount game { displayName } previewImageURL(width: 640, height: 360) }"

    /// A GQL user's stream, or nil when they're offline.
    private static func live(_ user: [String: Any]) -> TwitchChannel? {
        guard let login = user["login"] as? String, let stream = user["stream"] as? [String: Any] else { return nil }
        return TwitchChannel(
            login: login, name: user["displayName"] as? String ?? login, title: stream["title"] as? String ?? "",
            game: (stream["game"] as? [String: Any])?["displayName"] as? String ?? "", viewers: stream["viewersCount"] as? Int ?? 0,
            thumbnail: stream["previewImageURL"] as? String ?? "", avatar: user["profileImageURL"] as? String,
            bio: (user["description"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        )
    }

    // MARK: Linked YouTube channels

    /// What the Twitch channel of a YouTube channel streams now, or nil when it's offline or there's none. Each guess (a Twitch link on the channel page, the handle,
    /// the name without spaces) counts only if that Twitch channel lists this YouTube channel among its
    /// social links, so a stranger with the same name never matches.
    static func liveStream(ofYouTubeChannel id: String, handle: String?, title: String?, pageText: String) async -> TwitchChannel? {
        let guesses = loginGuesses(handle: handle, title: title, pageText: pageText)
        guard !guesses.isEmpty,
              let data = try? await gql("query($logins: [String!]) { users(logins: $logins) { \(userFields) channel { socialMedias { url } } } }", ["logins": guesses]),
              let users = data["users"] as? [Any] else { return nil }
        for case let user as [String: Any] in users {
            let urls = (JSON.first("socialMedias", in: user) as? [[String: Any]] ?? []).compactMap { $0["url"] as? String }
            if urls.contains(where: { leads($0, toChannel: id, handle: handle) }) { return live(user) }
        }
        return nil
    }

    /// Twitch links on the page first, then the handle, the name without spaces and each word of the name, once each.
    static func loginGuesses(handle: String?, title: String?, pageText: String) -> [String] {
        var guesses = logins(in: pageText)
        // "TC Zwag" streams as "zwag", so each word of the title is a guess too. The links check every guess.
        let words = title?.split(whereSeparator: { !($0.isLetter || $0.isNumber || $0 == "_") }).map(String.init) ?? []
        guesses += ([handle?.replacingOccurrences(of: "@", with: ""), title?.filter { $0.isLetter || $0.isNumber || $0 == "_" }] + words)
            .compactMap { $0?.lowercased() }
        return guesses.reduce(into: [String]()) { if isLogin($1), !$0.contains($1) { $0.append($1) } }
    }

    /// Profile, stream and YouTube links of these channels, 100 per request as GQL allows.
    static func follows(_ logins: [String]) async -> [TwitchFollow] {
        var found: [TwitchFollow] = []
        for start in stride(from: 0, to: logins.count, by: 100) {
            let chunk = Array(logins[start..<min(start + 100, logins.count)])
            guard let data = try? await gql("query($logins: [String!]) { users(logins: $logins) { \(userFields) channel { socialMedias { url } } } }", ["logins": chunk]),
                  let users = data["users"] as? [Any] else { continue }
            for case let user as [String: Any] in users {
                guard let login = user["login"] as? String else { continue }
                let urls = (JSON.first("socialMedias", in: user) as? [[String: Any]] ?? []).compactMap { $0["url"] as? String }
                let keys = urls.compactMap(youTubePath).flatMap { $0.lowercased().split(separator: "/").map(String.init) }
                found.append(TwitchFollow(
                    login: login, name: user["displayName"] as? String ?? login, avatar: user["profileImageURL"] as? String,
                    live: live(user), youTubeKeys: Set(keys)
                ))
            }
        }
        return found
    }

    // MARK: Suggestions

    /// Live channels the user doesn't follow: the most watched in the categories their followed
    /// channels stream now, or, with none of those, the most watched in the iPhone's language.
    /// A creator's Twitch page: who they are, and what's on now or was on last.
    struct Profile {
        let name: String
        let avatar: String?
        let banner: String?
        let bio: String?
        let followers: Int?
        let live: TwitchChannel?
        let lastTitle: String?
        let lastGame: String?
        let lastStarted: Date?
        let broadcasts: [YouTubeVideo]
        let clips: [YouTubeVideo]
    }

    static func profile(_ login: String) async throws -> Profile {
        let data = try await gql("""
        query($login: String!) {
          user(login: $login) {
            \(userFields) bannerImageURL followers { totalCount } lastBroadcast { title startedAt game { displayName } }
            videos(first: 12, sort: TIME, type: ARCHIVE) { edges { node { id title lengthSeconds viewCount publishedAt previewThumbnailURL(width: 640, height: 360) } } }
            clips(first: 12, criteria: {period: LAST_MONTH, sort: VIEWS_DESC}) { edges { node { slug title durationSeconds viewCount createdAt thumbnailURL(width: 480, height: 272) } } }
          }
        }
        """, ["login": login])
        guard let user = data["user"] as? [String: Any] else { throw TwitchError("There's no Twitch channel called \(login).") }
        let last = user["lastBroadcast"] as? [String: Any]
        let dates = ISO8601DateFormatter()
        dates.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return Profile(
            name: user["displayName"] as? String ?? login,
            avatar: user["profileImageURL"] as? String,
            banner: user["bannerImageURL"] as? String,
            bio: (user["description"] as? String).flatMap { $0.isEmpty ? nil : $0 },
            followers: (user["followers"] as? [String: Any])?["totalCount"] as? Int,
            live: live(user),
            lastTitle: (last?["title"] as? String).flatMap { $0.isEmpty ? nil : $0 },
            lastGame: (last?["game"] as? [String: Any])?["displayName"] as? String,
            lastStarted: (last?["startedAt"] as? String).flatMap { dates.date(from: $0) },
            broadcasts: media(in: user["videos"], prefix: vodPrefix, id: "id", length: "lengthSeconds", date: "publishedAt", thumbnail: "previewThumbnailURL", user: user),
            clips: media(in: user["clips"], prefix: clipPrefix, id: "slug", length: "durationSeconds", date: "createdAt", thumbnail: "thumbnailURL", user: user)
        )
    }

    /// Past broadcasts and clips as videos, so the usual cards show and play them.
    private static func media(in list: Any?, prefix: String, id: String, length: String, date: String, thumbnail: String, user: [String: Any]) -> [YouTubeVideo] {
        let dates = ISO8601DateFormatter()
        let edges = (list as? [String: Any])?["edges"] as? [[String: Any]] ?? []
        return edges.compactMap { edge -> YouTubeVideo? in
            guard let node = edge["node"] as? [String: Any], let key = node[id] as? String else { return nil }
            let views = node["viewCount"] as? Int
            return YouTubeVideo(
                videoId: prefix + key, title: node["title"] as? String ?? "",
                channelTitle: user["displayName"] as? String,
                durationSeconds: node[length] as? Int,
                thumbnailURL: node[thumbnail] as? String,
                channelAvatarURL: user["profileImageURL"] as? String,
                viewCountText: views.map { "\($0.formatted(.number.notation(.compactName))) views" },
                publishedTimeText: (node[date] as? String).flatMap { dates.date(from: $0) }.map { $0.formatted(.relative(presentation: .named)) }
            )
        }
    }

    /// Live channels Twitch finds for a search. Offline ones are left out, since there's nothing to watch.
    static func search(_ query: String) async -> [TwitchChannel] {
        guard let data = try? await gql("query($q: String!) { searchFor(userQuery: $q, platform: \"web\") { channels { edges { item { ... on User { \(userFields) } } } } } }", ["q": query]),
              let edges = JSON.first("edges", in: data) as? [[String: Any]] else { return [] }
        return edges.compactMap { ($0["item"] as? [String: Any]).flatMap(live) }
    }

    static func suggestions(games: [String], excluding followed: Set<String>, count: Int = 6) async -> [TwitchChannel] {
        let fields = "edges { node { title viewersCount previewImageURL(width: 640, height: 360) game { displayName } broadcaster { login displayName description profileImageURL(width: 70) } } }"
        var answers: [Any?] = []
        if games.isEmpty {
            let language = (Locale.current.language.languageCode?.identifier ?? "en").uppercased()
            answers.append(try? await gql("query($language: Language!) { streams(first: \(count * 2), options: { languages: [$language] }) { \(fields) } }", ["language": language]))
        } else {
            for game in games {
                answers.append(try? await gql("query($name: String!) { game(name: $name) { streams(first: \(count)) { \(fields) } } }", ["name": game]))
            }
        }
        var seen = followed
        let found = answers.flatMap { answer in
            (JSON.first("edges", in: answer) as? [[String: Any]] ?? []).compactMap { edge -> TwitchChannel? in
                guard let node = edge["node"] as? [String: Any], let user = node["broadcaster"] as? [String: Any],
                      let login = user["login"] as? String, seen.insert(login).inserted else { return nil }
                return TwitchChannel(
                    login: login, name: user["displayName"] as? String ?? login, title: node["title"] as? String ?? "",
                    game: (node["game"] as? [String: Any])?["displayName"] as? String ?? "", viewers: node["viewersCount"] as? Int ?? 0,
                    thumbnail: node["previewImageURL"] as? String ?? "", avatar: user["profileImageURL"] as? String,
                    bio: (user["description"] as? String).flatMap { $0.isEmpty ? nil : $0 }
                )
            }
        }
        return Array(found.sorted { $0.viewers > $1.viewers }.prefix(count))
    }

    /// The YouTube channel id a Twitch channel links to, if any.
    static func youTubeChannel(of login: String) async -> String? {
        guard let data = try? await gql("query($login: String!) { user(login: $login) { channel { socialMedias { url } } } }", ["login": login.lowercased()]),
              let medias = JSON.first("socialMedias", in: data) as? [[String: Any]] else { return nil }
        for url in medias.compactMap({ $0["url"] as? String }) {
            guard let path = youTubePath(url) else { continue }
            if path.hasPrefix("/channel/") { return String(path.dropFirst("/channel/".count).prefix { $0 != "/" }) }
            if let endpoint = try? await YouTubeAPI.resolve(path), let id = JSON.string("browseId", in: endpoint) { return id }
        }
        return nil
    }

    /// Twitch logins in some text, also inside YouTube's redirect links, where "/" is "%2F".
    static func logins(in text: String) -> [String] {
        let pattern = #/(?i)twitch\.tv(?:\\?/|%2F)([a-z0-9_]{3,25})/#
        return text.matches(of: pattern).map { String($0.1).lowercased() }
    }

    private static func isLogin(_ text: String) -> Bool {
        text.wholeMatch(of: #/[a-z0-9_]{3,25}/#) != nil && !["videos", "directory", "p", "settings"].contains(text)
    }

    /// The path of a YouTube address, such as "/@zwag" or "/channel/UC…". Social links often have no scheme.
    private static func youTubePath(_ url: String) -> String? {
        let parts = URLComponents(string: url.contains("://") ? url : "https://" + url)
        guard let host = parts?.host?.lowercased(), host == "youtube.com" || host.hasSuffix(".youtube.com"), let path = parts?.path, path.count > 1 else { return nil }
        return path
    }

    static func leads(_ url: String, toChannel id: String, handle: String?) -> Bool {
        guard let path = youTubePath(url)?.lowercased() else { return false }
        let parts = path.split(separator: "/").map(String.init)
        return parts.contains(id.lowercased()) || handle.map { parts.contains("@" + $0.lowercased().replacingOccurrences(of: "@", with: "")) } == true
    }

    /// Profile pictures by login, in one request. Missing ones are left out.
    static func avatars(_ logins: [String]) async -> [String: String] {
        guard !logins.isEmpty,
              let data = try? await gql("query($logins: [String!]) { users(logins: $logins) { login profileImageURL(width: 70) } }", ["logins": logins]),
              let users = data["users"] as? [Any] else { return [:] }
        var found: [String: String] = [:]
        // A name that no longer exists comes back as null, in its place in the list.
        for case let user as [String: Any] in users {
            if let login = user["login"] as? String, let url = user["profileImageURL"] as? String { found[login] = url }
        }
        return found
    }

    /// The `data` of a GQL answer.
    private static func gql(_ query: String, _ variables: [String: Any]) async throws -> [String: Any] {
        var request = URLRequest(url: URL(string: "https://gql.twitch.tv/gql")!)
        request.httpMethod = "POST"
        request.setValue(webClientId, forHTTPHeaderField: "Client-ID")
        request.httpBody = try JSONSerialization.data(withJSONObject: ["query": query, "variables": variables] as [String: Any])
        let (data, _) = try await URLSession.shared.data(for: request)
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let answer = json["data"] as? [String: Any] else { throw TwitchError("Twitch didn't answer. Try again.") }
        return answer
    }

    static func playlistURL(channel: String, maxHeight: Int, playerType: String = Twitch.playerType) async throws -> URL {
        let login = channel.lowercased()
        let data = try await gql("""
        query($login: String!, $playerType: String!) {
          streamPlaybackAccessToken(channelName: $login, params: {platform: "web", playerBackend: "mediaplayer", playerType: $playerType}) { value signature }
        }
        """, ["login": login, "playerType": playerType])
        guard let token = data["streamPlaybackAccessToken"] as? [String: Any],
              let value = token["value"] as? String, let signature = token["signature"] as? String else {
            throw TwitchError("Twitch didn't return \(channel). Check the name.")
        }

        var usher = URLComponents(string: "https://usher.ttvnw.net/api/channel/hls/\(login).m3u8")!
        usher.queryItems = [
            .init(name: "sig", value: signature), .init(name: "token", value: value),
            .init(name: "allow_source", value: "true"), .init(name: "fast_bread", value: "true"),
            .init(name: "player_backend", value: "mediaplayer"), .init(name: "p", value: String(Int.random(in: 0..<1_000_000)))
        ]
        let (master, response) = try await URLSession.shared.data(from: usher.url!)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw TwitchError("\(channel) is offline.") }
        guard let variant = bestVariant(String(decoding: master, as: UTF8.self), maxHeight: maxHeight) else {
            throw TwitchError("Twitch sent no stream for \(channel).")
        }
        return variant
    }

    /// A past broadcast or a clip, for a video ID with one of their prefixes.
    static func mediaURL(videoId: String, maxHeight: Int) async throws -> URL? {
        if videoId.hasPrefix(vodPrefix) {
            return try await vodURL(String(videoId.dropFirst(vodPrefix.count)), maxHeight: maxHeight)
        }
        if videoId.hasPrefix(clipPrefix) {
            return try await clipURL(String(videoId.dropFirst(clipPrefix.count)), maxHeight: maxHeight)
        }
        return nil
    }

    private static func vodURL(_ id: String, maxHeight: Int) async throws -> URL {
        let data = try await gql("""
        query($id: ID!, $playerType: String!) {
          videoPlaybackAccessToken(id: $id, params: {platform: "web", playerBackend: "mediaplayer", playerType: $playerType}) { value signature }
        }
        """, ["id": id, "playerType": playerType])
        guard let token = data["videoPlaybackAccessToken"] as? [String: Any],
              let value = token["value"] as? String, let signature = token["signature"] as? String else {
            throw TwitchError("Twitch didn't return this broadcast.")
        }
        var usher = URLComponents(string: "https://usher.ttvnw.net/vod/\(id).m3u8")!
        usher.queryItems = [
            .init(name: "sig", value: signature), .init(name: "token", value: value),
            .init(name: "allow_source", value: "true"), .init(name: "player_backend", value: "mediaplayer"),
            .init(name: "p", value: String(Int.random(in: 0..<1_000_000)))
        ]
        let (master, response) = try await URLSession.shared.data(from: usher.url!)
        // Subscriber-only broadcasts answer 403.
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw TwitchError("This broadcast is for subscribers only, or no longer there.") }
        guard let variant = bestVariant(String(decoding: master, as: UTF8.self), maxHeight: maxHeight) else {
            throw TwitchError("Twitch sent no video for this broadcast.")
        }
        return variant
    }

    /// A clip is a plain MP4 per quality, signed with a token.
    private static func clipURL(_ slug: String, maxHeight: Int) async throws -> URL {
        let data = try await gql("""
        query($slug: ID!) {
          clip(slug: $slug) {
            playbackAccessToken(params: {platform: "web", playerBackend: "mediaplayer", playerType: "site"}) { value signature }
            videoQualities { quality sourceURL }
          }
        }
        """, ["slug": slug])
        guard let clip = data["clip"] as? [String: Any],
              let token = clip["playbackAccessToken"] as? [String: Any],
              let value = token["value"] as? String, let signature = token["signature"] as? String,
              let qualities = clip["videoQualities"] as? [[String: Any]] else { throw TwitchError("Twitch didn't return this clip.") }
        let sources = qualities.compactMap { quality -> (height: Int, url: String)? in
            guard let url = quality["sourceURL"] as? String else { return nil }
            return (Int(quality["quality"] as? String ?? "") ?? 0, url)
        }
        guard let source = sources.filter({ $0.height <= maxHeight }).max(by: { $0.height < $1.height }) ?? sources.min(by: { $0.height < $1.height }),
              var parts = URLComponents(string: source.url) else { throw TwitchError("Twitch sent no video for this clip.") }
        parts.queryItems = [.init(name: "sig", value: signature), .init(name: "token", value: value)]
        guard let url = parts.url else { throw TwitchError("Twitch sent no video for this clip.") }
        return url
    }

    /// The highest bitrate at or under `maxHeight`, or the smallest stream when all are taller.
    static func bestVariant(_ master: String, maxHeight: Int) -> URL? {
        var variants: [(height: Int, bandwidth: Int, url: URL)] = []
        var info: String?
        for line in master.split(whereSeparator: \.isNewline).map(String.init) {
            if line.hasPrefix("#EXT-X-STREAM-INF:") {
                info = line
            } else if let current = info, !line.hasPrefix("#"), let url = URL(string: line) {
                let height = attribute("RESOLUTION", in: current).flatMap { Int($0.split(separator: "x").last ?? "") } ?? 0
                let bandwidth = attribute("BANDWIDTH", in: current).flatMap(Int.init) ?? 0
                // Audio only has no picture.
                if height > 0 { variants.append((height, bandwidth, url)) }
                info = nil
            }
        }
        let fitting = variants.filter { $0.height <= maxHeight }
        return (fitting.max { $0.bandwidth < $1.bandwidth } ?? variants.min { $0.bandwidth < $1.bandwidth })?.url
    }

    /// The value of `NAME=value` or `NAME="value"` in an HLS tag.
    static func attribute(_ name: String, in line: String) -> String? {
        guard let range = line.range(of: "\(name)=") else { return nil }
        let rest = line[range.upperBound...]
        if rest.hasPrefix("\"") {
            return rest.dropFirst().split(separator: "\"", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init)
        }
        return rest.split(separator: ",", maxSplits: 1).first.map(String.init)
    }

    static func selfCheck() {
        let master = """
        #EXTM3U
        #EXT-X-STREAM-INF:BANDWIDTH=8000000,RESOLUTION=1920x1080,CODECS="avc1.64002A,mp4a.40.2",VIDEO="chunked"
        https://a/1080.m3u8
        #EXT-X-STREAM-INF:BANDWIDTH=3000000,RESOLUTION=1280x720,CODECS="avc1.4D401F,mp4a.40.2",VIDEO="720p60"
        https://a/720.m3u8
        #EXT-X-STREAM-INF:BANDWIDTH=160000,CODECS="mp4a.40.2",VIDEO="audio_only"
        https://a/audio.m3u8
        """
        assert(logins(in: #"q=https%3A%2F%2Fwww.twitch.tv%2FZwag&v "https://twitch.tv/other_1""#) == ["zwag", "other_1"])
        assert(logins(in: #""https:\/\/www.twitch.tv\/Zwag""#) == ["zwag"])
        assert(loginGuesses(handle: "@TCZwag", title: "TC Zwag", pageText: "twitch.tv/zwag") == ["zwag", "tczwag"])
        assert(loginGuesses(handle: nil, title: nil, pageText: "").isEmpty)
        assert(leads("https://www.youtube.com/channel/UCpUS8oR-IJSP3gFYrGAWEuQ", toChannel: "UCpUS8oR-IJSP3gFYrGAWEuQ", handle: nil))
        assert(leads("youtube.com/@Zwag", toChannel: "UCx", handle: "@zwag"))
        assert(!leads("https://twitch.tv/@zwag", toChannel: "UCx", handle: "@zwag"))
        assert(bestVariant(master, maxHeight: 2160)?.absoluteString == "https://a/1080.m3u8")
        assert(bestVariant(master, maxHeight: 720)?.absoluteString == "https://a/720.m3u8")
        assert(bestVariant(master, maxHeight: 360)?.absoluteString == "https://a/720.m3u8")
        assert(attribute("CODECS", in: #"#X:BANDWIDTH=1,CODECS="a,b",V=1"#) == "a,b")
    }
}
