import Combine
import Foundation
import Network

/// Takes Twitch's ads out of a media playlist and fills the hole from a second copy of the stream.
/// Twitch stitches ads into the stream as segments whose `#EXTINF` title isn't "live",
/// announced by a `twitch-stitched-ad` date range.
struct TwitchAdFilter {
    struct Segment {
        /// Twitch's number for this moment of the broadcast, the same in every copy of the stream.
        /// The clock in `#EXT-X-PROGRAM-DATE-TIME` isn't: it runs up to two seconds off after an ad.
        let moment: Int
        let map: String?
        let info: String
        let uri: String
    }

    /// What Twitch's playlist says, with the ad segments already left out.
    struct Playlist {
        var targetDuration = "6"
        var isFinished = false
        var adEnds: Date?
        var live: [Segment] = []
        /// How many of `live` come before an ad in the middle. The ones after it are numbered too low,
        /// since Twitch only gives the first live segment's number.
        var liveBeforeAd: Int?
        var hasAds = false
        var newestIsAd = false
    }

    /// The segments mpv is offered, oldest first.
    private var window: [Segment] = []
    /// mpv's number for the first segment in the window. Each segment keeps its number.
    private var firstNumber = 0
    private var newestMoment: Int?

    private static let windowSize = 20
    /// The stream counts as back after an ad when it's at most this many segments behind the second copy.
    private static let catchUpSegments = 3
    /// Further behind than this without an ad, the broadcast restarted and Twitch counts from zero again.
    private static let restartSegments = 30

    static func parse(_ text: String) -> Playlist {
        var parsed = Playlist()
        var firstMoment: Int?
        var mediaSequence = 0
        var map: String?
        var info: String?
        for line in text.split(whereSeparator: \.isNewline).map(String.init) {
            if line.hasPrefix("#EXT-X-TARGETDURATION:") {
                parsed.targetDuration = String(line.dropFirst("#EXT-X-TARGETDURATION:".count))
            } else if line.hasPrefix("#EXT-X-TWITCH-LIVE-SEQUENCE:") {
                firstMoment = Int(line.dropFirst("#EXT-X-TWITCH-LIVE-SEQUENCE:".count))
            } else if line.hasPrefix("#EXT-X-MEDIA-SEQUENCE:") {
                mediaSequence = Int(line.dropFirst("#EXT-X-MEDIA-SEQUENCE:".count)) ?? 0
            } else if line == "#EXT-X-ENDLIST" {
                parsed.isFinished = true
            } else if line.hasPrefix("#EXT-X-DATERANGE:"), line.contains("twitch-stitched-ad"),
                      let start = Twitch.attribute("START-DATE", in: line).flatMap(Self.date),
                      let duration = Twitch.attribute("DURATION", in: line).flatMap(Double.init) {
                parsed.adEnds = max(parsed.adEnds ?? .distantPast, start.addingTimeInterval(duration))
            } else if line.hasPrefix("#EXT-X-MAP:") {
                map = line
            } else if line.hasPrefix("#EXTINF:") {
                info = line
            } else if !line.hasPrefix("#") {
                let info = info ?? "#EXTINF:2.000,live"
                parsed.newestIsAd = !info.hasSuffix(",live")
                if parsed.newestIsAd {
                    parsed.hasAds = true
                    if !parsed.live.isEmpty, parsed.liveBeforeAd == nil { parsed.liveBeforeAd = parsed.live.count }
                } else {
                    // The live sequence is the first live segment's number. Ads don't count.
                    let moment = (firstMoment ?? mediaSequence) + parsed.live.count
                    parsed.live.append(Segment(moment: moment, map: map, info: info, uri: line))
                }
            }
        }
        return parsed
    }

    /// The playlist for mpv: what's new in the stream, with `backup` where an ad covers it.
    mutating func merge(_ main: Playlist, backup: Playlist? = nil) -> String {
        if !main.hasAds, let newest = newestMoment, let last = main.live.last, last.moment + Self.restartSegments < newest {
            newestMoment = nil
        }
        let newest = newestMoment ?? -1
        var fill = backup?.live ?? []
        // The second copy has the right numbers, so wrong ones only count without it.
        let live = backup == nil ? main.live : Array(main.live.prefix(main.liveBeforeAd ?? main.live.count))
        if !main.newestIsAd, main.liveBeforeAd == nil, let last = live.last, last.moment + Self.catchUpSegments >= newest {
            // Back from the ad: the second copy only bridges up to here, so the picture doesn't flip between both.
            let resumes = live.first { $0.moment > newest }?.moment ?? 0
            fill.removeAll { $0.moment >= resumes }
        }
        var moments: [Int: Segment] = [:]
        for segment in fill + live where segment.moment > newest { moments[segment.moment] = segment }
        for (moment, segment) in moments.sorted(by: { $0.key < $1.key }) {
            newestMoment = moment
            // A segment numbered too low comes back later under its real number.
            if !window.contains(where: { $0.uri == segment.uri }) { window.append(segment) }
        }
        let expired = max(window.count - Self.windowSize, 0)
        window.removeFirst(expired)
        firstNumber += expired
        return text(targetDuration: main.targetDuration, isFinished: main.isFinished)
    }

    private func text(targetDuration: String, isFinished: Bool) -> String {
        var lines = ["#EXTM3U", "#EXT-X-VERSION:6", "#EXT-X-TARGETDURATION:\(targetDuration)", "#EXT-X-MEDIA-SEQUENCE:\(firstNumber)"]
        var writtenMap: String?
        for segment in window {
            if let map = segment.map, map != writtenMap {
                lines.append(map)
                writtenMap = map
            }
            lines += [segment.info, segment.uri]
        }
        if isFinished { lines.append("#EXT-X-ENDLIST") }
        return lines.joined(separator: "\n") + "\n"
    }

    var isEmpty: Bool { window.isEmpty }

    private static func date(_ text: String) -> Date? {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.date(from: text)
    }

    static func selfCheck() {
        /// A playlist from `name`'s copy: numbers are live segments, nil is an ad.
        func playlist(_ name: String, _ moments: [Int?]) -> Playlist {
            var lines = ["#EXTM3U", "#EXT-X-TARGETDURATION:6", "#EXT-X-MEDIA-SEQUENCE:0"]
            if let first = moments.compactMap({ $0 }).first { lines.append("#EXT-X-TWITCH-LIVE-SEQUENCE:\(first)") }
            for (index, moment) in moments.enumerated() {
                lines.append("#EXT-X-MAP:URI=\"\(moment == nil ? "ad" : name)-init\"")
                lines += moment.map { ["#EXTINF:2.000,live", "\(name)\($0)"] } ?? ["#EXTINF:2.000,Amazon|123", "ad\(index)"]
            }
            return parse(lines.joined(separator: "\n"))
        }
        func uris(_ text: String) -> [String] {
            text.split(separator: "\n").filter { !$0.hasPrefix("#") }.map(String.init)
        }

        let ad = parse("""
        #EXTM3U
        #EXT-X-DATERANGE:ID="stitched-ad-1",CLASS="twitch-stitched-ad",START-DATE="2026-11-15T10:05:06.683Z",DURATION=30.235,X-TV-TWITCH-AD-URL="https://www.twitch.tv"
        #EXTINF:2.000,Amazon|123
        https://cdn/ad1.mp4
        """)
        assert(ad.live.isEmpty && ad.newestIsAd && ad.hasAds)
        assert(abs((ad.adEnds ?? .distantPast).timeIntervalSince(date("2026-11-15T10:05:36.918Z")!)) < 0.01)

        // An ad before the stream: the second copy plays at once, then the stream takes over without a repeat.
        var opening = TwitchAdFilter()
        assert(uris(opening.merge(playlist("hd", [nil]))).isEmpty && opening.isEmpty)
        assert(uris(opening.merge(playlist("hd", [nil, nil]), backup: playlist("sd", [10, 11]))) == ["sd10", "sd11"])
        let resumed = opening.merge(playlist("hd", [nil, nil, 13]), backup: playlist("sd", [11, 12, 13, 14]))
        assert(uris(resumed) == ["sd10", "sd11", "sd12", "hd13"], "bridges up to the stream, then leaves the second copy")
        assert(resumed.contains("sd-init") && resumed.contains("hd-init") && !resumed.contains("ad-init"))
        assert(uris(opening.merge(playlist("hd", [nil, nil, 13]), backup: playlist("sd", [12, 13, 14]))).last == "hd13", "waits for the stream")

        // An ad in the middle: segments after it are numbered too low while older ones are listed.
        var middle = TwitchAdFilter()
        _ = middle.merge(playlist("hd", [1, 2]))
        _ = middle.merge(playlist("hd", [1, 2, nil, nil, nil, nil, nil]), backup: playlist("sd", [2, 3, 4, 5, 6, 7]))
        let after = middle.merge(playlist("hd", [1, 2, nil, nil, nil, nil, nil, 8]), backup: playlist("sd", [6, 7, 8]))
        assert(uris(after) == ["hd1", "hd2", "sd3", "sd4", "sd5", "sd6", "sd7", "sd8"])
        assert(uris(middle.merge(playlist("hd", [8, 9]))).suffix(2) == ["sd8", "hd9"])

        // After a short ad the wrong numbers are close to the right ones, and still don't count.
        var short = TwitchAdFilter()
        _ = short.merge(playlist("hd", [1, 2]))
        _ = short.merge(playlist("hd", [1, 2, nil, nil]), backup: playlist("sd", [2, 3, 4]))
        assert(uris(short.merge(playlist("hd", [1, 2, nil, nil, 5, 6]), backup: playlist("sd", [3, 4, 5]))) == ["hd1", "hd2", "sd3", "sd4", "sd5"])

        // Without a second copy the ad leaves a gap, and nothing plays twice.
        var alone = TwitchAdFilter()
        _ = alone.merge(playlist("hd", [1, 2]))
        assert(uris(alone.merge(playlist("hd", [1, 2, nil, nil, nil, 6]))) == ["hd1", "hd2", "hd6"])
        assert(uris(alone.merge(playlist("hd", [6, 7]))) == ["hd1", "hd2", "hd6", "hd7"])

        // Old segments leave, and the rest keep their numbers.
        var long = TwitchAdFilter()
        _ = long.merge(playlist("hd", (100..<120).map { $0 }))
        let moved = long.merge(playlist("hd", (110..<123).map { $0 }))
        assert(uris(moved).first == "hd103" && uris(moved).count == windowSize && moved.contains("#EXT-X-MEDIA-SEQUENCE:3\n"))
        assert(uris(long.merge(playlist("new", [0, 1]))).last == "new1", "a broadcast that restarted keeps playing")

        let finished = long.merge(parse("#EXTM3U\n#EXT-X-MEDIA-SEQUENCE:2\n#EXTINF:2.000,live\nhttps://cdn/last.mp4\n#EXT-X-ENDLIST"))
        assert(finished.hasSuffix("https://cdn/last.mp4\n#EXT-X-ENDLIST\n"), "a finished broadcast stays finished")
    }
}

/// Serves Twitch's media playlist to mpv from 127.0.0.1 with the ads taken out.
/// During an ad the picture comes from a second copy of the stream, asked for as another of Twitch's players.
/// mpv asks again every few seconds, and each time the playlist comes fresh from Twitch.
/// Video segments still come straight from Twitch's servers.
@MainActor
final class TwitchStream: ObservableObject {
    /// Set while an ad plays and no second copy covers it, so the picture waits. `adEnds` is nil when Twitch gave no end time.
    @Published private(set) var isAd = false
    @Published private(set) var adEnds: Date?

    private let channel: String
    private let maxHeight: Int
    private let upstream: URL
    private let listener: NWListener
    private var filter = TwitchAdFilter()
    private static let waitForLive = Duration.seconds(2)

    /// Players to ask as for the second copy, best picture first. `autoplay` only gets 360p, and came without ads.
    private static let backupPlayers = ["embed", "autoplay"]
    private var backupPlayer = 0
    private var backup: URL?
    private var usesBackup = false

    init(channel: String, maxHeight: Int, upstream: URL) throws {
        self.channel = channel
        self.maxHeight = maxHeight
        self.upstream = upstream
        let parameters = NWParameters.tcp
        // Only this phone can connect, never another device on the Wi-Fi.
        parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: .any)
        listener = try NWListener(using: parameters)
    }

    /// Starts the server and returns the address for mpv once there's a picture that isn't an ad.
    func start() async throws -> String {
        listener.newConnectionHandler = { [weak self] connection in
            Task { @MainActor in self?.serve(connection) }
        }
        let port: UInt16 = try await withCheckedThrowingContinuation { continuation in
            // Cleared after the first answer, so the continuation resumes once.
            listener.stateUpdateHandler = { [weak listener = self.listener] state in
                switch state {
                case .ready:
                    listener?.stateUpdateHandler = nil
                    continuation.resume(returning: listener?.port?.rawValue ?? 0)
                case .failed(let error):
                    listener?.stateUpdateHandler = nil
                    continuation.resume(throwing: error)
                case .cancelled:
                    listener?.stateUpdateHandler = nil
                    continuation.resume(throwing: CancellationError())
                default:
                    break
                }
            }
            listener.start(queue: .main)
        }
        // mpv gives up on a playlist with nothing in it, so a pre-roll that no second copy covers is waited out here.
        while true {
            let playlist = try await fetch()
            guard playlist.status == 200 else { throw TwitchError("Twitch didn't send the stream (error \(playlist.status)).") }
            if !filter.isEmpty { break }
            try await Task.sleep(for: Self.waitForLive)
        }
        return "http://127.0.0.1:\(port)/live.m3u8"
    }

    func stop() {
        listener.cancel()
    }

    private func fetch() async throws -> (status: Int, body: String) {
        let (status, text) = try await Self.download(upstream)
        guard status == 200 else {
            if status == 404 { throw TwitchError("The stream has ended.") }
            return (status, "")
        }
        let main = TwitchAdFilter.parse(text)
        var second: TwitchAdFilter.Playlist?
        // Kept until the ad has left the playlist: the stream may need a moment to catch up.
        if main.newestIsAd || (usesBackup && main.hasAds) {
            second = await backupPlaylist()
            if second != nil, !usesBackup {
                usesBackup = true
                FileLog.shared.append("twitch", "INFO", "Ad covered by the \(Self.backupPlayers[backupPlayer]) player")
            }
        } else {
            usesBackup = false
            backup = nil
            backupPlayer = 0
        }
        let waits = main.newestIsAd && second == nil
        if waits, !isAd { FileLog.shared.append("twitch", "WARNING", "No player is without the ad") }
        isAd = waits
        adEnds = isAd ? main.adEnds : nil
        return (status, filter.merge(main, backup: second))
    }

    /// The second copy of the stream, or nil when Twitch puts ads in every one.
    private func backupPlaylist() async -> TwitchAdFilter.Playlist? {
        while backupPlayer < Self.backupPlayers.count {
            if backup == nil {
                backup = try? await Twitch.playlistURL(channel: channel, maxHeight: maxHeight, playerType: Self.backupPlayers[backupPlayer])
            }
            if let backup, let (status, text) = try? await Self.download(backup), status == 200 {
                let playlist = TwitchAdFilter.parse(text)
                if !playlist.newestIsAd, !playlist.live.isEmpty { return playlist }
            }
            backup = nil
            backupPlayer += 1
        }
        // The next request starts over.
        backupPlayer = 0
        return nil
    }

    private static func download(_ url: URL) async throws -> (status: Int, text: String) {
        var request = URLRequest(url: url)
        request.cachePolicy = .reloadIgnoringLocalCacheData
        let (data, response) = try await URLSession.shared.data(for: request)
        return ((response as? HTTPURLResponse)?.statusCode ?? 502, String(decoding: data, as: UTF8.self))
    }

    /// Answers every request with the playlist, whatever path mpv asked for, then closes the connection.
    private func serve(_ connection: NWConnection) {
        connection.start(queue: .main)
        connection.receive(minimumIncompleteLength: 1, maximumLength: 16_384) { _, _, _, _ in
            Task { @MainActor [weak self] in
                guard let self else { return connection.cancel() }
                let reply: (status: Int, body: String) = (try? await self.fetch()) ?? (404, "")
                let body = Data(reply.body.utf8)
                let reason = reply.status == 200 ? "OK" : "Error"
                let head = "HTTP/1.1 \(reply.status) \(reason)\r\nContent-Type: application/vnd.apple.mpegurl\r\nContent-Length: \(body.count)\r\nCache-Control: no-cache\r\nConnection: close\r\n\r\n"
                connection.send(content: Data(head.utf8) + body, completion: .contentProcessed { _ in connection.cancel() })
            }
        }
    }
}
