import Combine
import Foundation
import SwiftyTube

/// The Twitch sign-in, with the device code flow: the phone shows a code, the user types it at twitch.tv/activate.
/// It needs the Client ID of a Twitch app the user registers as a public client.
@MainActor
final class TwitchAccount: ObservableObject {
    static let shared = TwitchAccount()

    struct DeviceCode: Decodable {
        let deviceCode: String
        let userCode: String
        let verificationUri: String
        let interval: Int
        let expiresIn: Int
    }

    private struct Token: Codable {
        var access: String
        var refresh: String
    }

    @Published var clientId: String {
        didSet { UserDefaults.standard.set(clientId, forKey: Self.clientIdKey) }
    }
    @Published private(set) var login: String?
    private var userId: String?
    @Published private var token: Token?

    private let store = SecureStore(service: "com.laskywolf.woofplay.twitch")
    private static let tokenKey = "token"
    private static let clientIdKey = "twitchClientId"
    private static let scopes = "chat:read chat:edit user:read:follows"
    private static let identity = "https://id.twitch.tv/oauth2"
    private static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return decoder
    }()

    private init() {
        clientId = UserDefaults.standard.string(forKey: Self.clientIdKey) ?? ""
        if let data = try? store.load(for: Self.tokenKey) {
            token = try? JSONDecoder().decode(Token.self, from: data)
        }
    }

    var isSignedIn: Bool { token != nil }

    /// A pasted ID can carry spaces or a line break.
    private var appId: String { clientId.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// Looks up who the saved token belongs to. Twitch asks apps to do this when they start and every hour.
    func restore() async {
        guard token != nil else { return }
        _ = try? await validate()
    }

    func requestCode() async throws -> DeviceCode {
        guard !appId.isEmpty else { throw TwitchError("Enter the Client ID of your Twitch app first.") }
        let data = try await post("device", ["client_id": appId, "scopes": Self.scopes])
        do {
            return try Self.decoder.decode(DeviceCode.self, from: data)
        } catch {
            throw TwitchError(Self.message(in: data) ?? "Twitch didn't accept the Client ID.")
        }
    }

    /// Asks every few seconds until the user enters the code on Twitch, or the code expires.
    func waitForApproval(of code: DeviceCode) async throws {
        let deadline = Date().addingTimeInterval(TimeInterval(code.expiresIn))
        while Date() < deadline {
            try await Task.sleep(for: .seconds(code.interval))
            let data = try await post("token", [
                "client_id": appId, "scopes": Self.scopes, "device_code": code.deviceCode,
                "grant_type": "urn:ietf:params:oauth:grant-type:device_code"
            ])
            if let reply = try? Self.decoder.decode(TokenReply.self, from: data) {
                save(Token(access: reply.accessToken, refresh: reply.refreshToken))
                _ = try await validate()
                return
            }
            let message = Self.message(in: data) ?? ""
            guard message == "authorization_pending" else { throw TwitchError("Twitch refused the sign-in: \(message)") }
        }
        throw TwitchError("The code expired. Try again.")
    }

    func signOut() {
        if let access = token?.access {
            let id = appId
            Task { _ = try? await post("revoke", ["client_id": id, "token": access]) }
        }
        save(nil)
        login = nil
        userId = nil
    }

    /// The name and token for the chat, checked first so an expired token is renewed.
    func chatCredentials() async -> (login: String, token: String)? {
        guard (try? await validate()) != nil, let login, let access = token?.access else { return nil }
        return (login, access)
    }

    /// Every channel the user follows, live or not.
    // ponytail: stops at 1,000 follows; page further if someone follows more.
    func followed() async throws -> [TwitchFollow] {
        if userId == nil { _ = try await validate() }
        guard let userId else { return [] }
        struct Channel: Decodable { let broadcaster_login: String }
        struct Cursor: Decodable { let cursor: String? }
        struct Page: Decodable { let data: [Channel]; let pagination: Cursor? }
        var logins: [String] = []
        var cursor: String?
        repeat {
            let data = try await helix("channels/followed?first=100&user_id=\(userId)" + (cursor.map { "&after=\($0)" } ?? ""))
            let page = try JSONDecoder().decode(Page.self, from: data)
            logins += page.data.map(\.broadcaster_login)
            cursor = page.pagination?.cursor
        } while cursor != nil && logins.count < 1000
        return await Twitch.follows(logins)
    }

    /// Whether you follow a channel, or nil when it can't be told, such as signed out.
    func isFollowing(_ login: String) async -> Bool? {
        guard isSignedIn else { return nil }
        if userId == nil { _ = try? await validate() }
        struct User: Decodable { let id: String }
        struct Users: Decodable { let data: [User] }
        guard let userId,
              let data = try? await helix("users?login=\(login)"),
              let broadcaster = (try? JSONDecoder().decode(Users.self, from: data))?.data.first?.id,
              let follows = try? await helix("channels/followed?user_id=\(userId)&broadcaster_id=\(broadcaster)") else { return nil }
        struct Follow: Decodable { let broadcaster_id: String }
        struct Page: Decodable { let data: [Follow] }
        return (try? JSONDecoder().decode(Page.self, from: follows))?.data.isEmpty == false
    }

    func liveFollowed() async throws -> [TwitchChannel] {
        if userId == nil { _ = try await validate() }
        guard let userId else { return [] }
        let data = try await helix("streams/followed?first=100&user_id=\(userId)")
        struct Stream: Decodable {
            let user_login: String, user_name: String, title: String, game_name: String, viewer_count: Int, thumbnail_url: String
        }
        struct Page: Decodable { let data: [Stream] }
        let streams = try JSONDecoder().decode(Page.self, from: data).data
        let avatars = await Twitch.avatars(streams.map(\.user_login))
        return streams.map {
            TwitchChannel(
                login: $0.user_login, name: $0.user_name, title: $0.title, game: $0.game_name, viewers: $0.viewer_count,
                thumbnail: $0.thumbnail_url.replacingOccurrences(of: "{width}", with: "640").replacingOccurrences(of: "{height}", with: "360"),
                avatar: avatars[$0.user_login]
            )
        }
    }

    // MARK: Requests

    private struct TokenReply: Decodable {
        let accessToken: String
        let refreshToken: String
    }

    private var refreshTask: Task<Void, Error>?

    /// Fills `login` and `userId`. A rejected token is renewed once, then the user is signed out.
    private func validate() async throws -> String {
        for attempt in 0..<2 {
            guard let access = token?.access else { throw TwitchError("Not signed in to Twitch.") }
            var request = URLRequest(url: URL(string: "\(Self.identity)/validate")!)
            request.setValue("OAuth \(access)", forHTTPHeaderField: "Authorization")
            let (data, response) = try await URLSession.shared.data(for: request)
            if (response as? HTTPURLResponse)?.statusCode == 401 {
                if attempt == 0, (try? await refresh()) != nil { continue }
                signOut()
                throw TwitchError("The Twitch sign-in expired. Sign in again.")
            }
            struct Reply: Decodable { let login: String; let userId: String }
            let reply = try Self.decoder.decode(Reply.self, from: data)
            login = reply.login
            userId = reply.userId
            return reply.login
        }
        throw TwitchError("The Twitch sign-in expired. Sign in again.")
    }

    /// Twitch accepts each refresh token once, so requests that hit 401 together wait for the same renewal.
    private func refresh() async throws {
        if let refreshTask { return try await refreshTask.value }
        let task = Task { try await renewToken() }
        refreshTask = task
        defer { refreshTask = nil }
        try await task.value
    }

    private func renewToken() async throws {
        guard let refresh = token?.refresh else { throw TwitchError("Not signed in to Twitch.") }
        let data = try await post("token", ["client_id": appId, "grant_type": "refresh_token", "refresh_token": refresh])
        let reply = try Self.decoder.decode(TokenReply.self, from: data)
        save(Token(access: reply.accessToken, refresh: reply.refreshToken))
    }

    private func helix(_ path: String) async throws -> Data {
        for attempt in 0..<2 {
            guard let access = token?.access else { throw TwitchError("Not signed in to Twitch.") }
            var request = URLRequest(url: URL(string: "https://api.twitch.tv/helix/\(path)")!)
            request.setValue(appId, forHTTPHeaderField: "Client-Id")
            request.setValue("Bearer \(access)", forHTTPHeaderField: "Authorization")
            let (data, response) = try await URLSession.shared.data(for: request)
            if (response as? HTTPURLResponse)?.statusCode == 401, attempt == 0 {
                try await refresh()
                continue
            }
            return data
        }
        throw TwitchError("The Twitch sign-in expired. Sign in again.")
    }

    private func post(_ path: String, _ fields: [String: String]) async throws -> Data {
        var request = URLRequest(url: URL(string: "\(Self.identity)/\(path)")!)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        request.httpBody = Data(fields.map { key, value in
            "\(key)=\(value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value)"
        }.joined(separator: "&").utf8)
        return try await URLSession.shared.data(for: request).0
    }

    private func save(_ token: Token?) {
        self.token = token
        if let token, let data = try? JSONEncoder().encode(token) {
            try? store.save(data, for: Self.tokenKey)
        } else {
            try? store.delete(for: Self.tokenKey)
        }
    }

    private static func message(in data: Data) -> String? {
        (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["message"] as? String
    }
}

/// The followed channels that are live, shared by Home and the Twitch tab.
@MainActor
final class TwitchLive: ObservableObject {
    static let shared = TwitchLive()
    @Published private(set) var channels: [TwitchChannel] = []
    /// Live channels not followed, for Home and Up Next. Shown signed out too.
    @Published private(set) var suggested: [TwitchChannel] = []
    private var loadedAt: Date?
    /// Home and the Twitch tab both ask on appear. Within this many seconds the last answer is still good.
    private static let freshFor: TimeInterval = 60

    func refresh(force: Bool = false) async {
        if !force, let loadedAt, Date().timeIntervalSince(loadedAt) < Self.freshFor { return }
        // A failure keeps the last list.
        if let followed = try? await (TwitchAccount.shared.isSignedIn ? TwitchAccount.shared.liveFollowed() : []) {
            channels = followed
        }
        var games: [String] = []
        for game in channels.map(\.game) where !game.isEmpty && !games.contains(game) { games.append(game) }
        suggested = await Twitch.suggestions(games: Array(games.prefix(Self.suggestionGames)), excluding: Set(channels.map(\.login)))
        loadedAt = Date()
    }

    /// The categories suggestions come from: one request each.
    private static let suggestionGames = 3

    func clear() {
        channels = []
        suggested = []
        loadedAt = nil
    }
}
