import SwiftUI
import SwiftyTube
import WebKit

/// A Google sign-in kept on this phone, to switch back to.
struct SavedAccount: Codable, Identifiable {
    let id: String
    let name: String
    let thumbnailUrl: String?
    let auth: AuthState
}

/// Keeps the signed-in cookies in the Keychain and hands them to the YouTube client.
@MainActor
final class Session: ObservableObject {
    @Published private(set) var isSignedIn = false
    /// True until the saved sign-in has been looked for, so a signed-in person never sees the sign-in page.
    @Published private(set) var isRestoring = true
    @Published var isExpired = false
    @Published private(set) var account: AccountInfo? {
        didSet { AccountHistory.shared.accountId = currentAccountId }
    }
    @Published var unseenNotifications = 0
    @Published private(set) var accounts: [SavedAccount] = []
    /// Changes when another account takes over.
    @Published private(set) var generation = 0
    private var currentAuth = AuthState.guest

    private let store = SecureStore(service: "com.laskywolf.woofplay.session")
    private let key = "auth"
    private let accountsKey = "accounts"
    private static let accountRetryDelay = Duration.seconds(2)
    /// One renewal serves every video that hit the same bot check.
    private var renewal: Task<Bool, Never>?
    private var lastRenewal: Date?
    /// A renewal that didn't help isn't repeated for every video in a row.
    private static let renewalPause: TimeInterval = 10 * 60

    init() {
        StreamLoader.renewSession = { [weak self] in await self?.renewForPlayback() ?? false }
    }

    /// Google can answer as a guest while the session is stale, and that isn't an account.
    var currentAccountId: String? {
        guard let account, !account.name.isEmpty, account.name != "Guest" else { return nil }
        return account.email ?? account.name
    }

    func restore() async {
        defer { DownloadStore.shared.sessionReady() }
        if let data = try? store.load(for: accountsKey) {
            accounts = (try? JSONDecoder().decode([SavedAccount].self, from: data)) ?? []
        }
        guard let data = try? store.load(for: key),
              let auth = try? JSONDecoder().decode(AuthState.self, from: data) else {
            isRestoring = false
            return
        }
        currentAuth = auth
        await InnerTubeClient.woofplay.updateAuth(auth)
        isSignedIn = true
        isRestoring = false
        await refreshIfStale(auth)
        await fillVisitorData()
        await loadAccount()
        openStorageOfCurrentAccount()
    }

    func signIn(_ auth: AuthState) async {
        account = nil
        save(auth)
        await InnerTubeClient.woofplay.updateAuth(auth)
        isSignedIn = true
        await fillVisitorData()
        await loadAccount()
        if currentAccountId == nil {
            try? await Task.sleep(for: Self.accountRetryDelay)
            await loadAccount()
        }
        openStorageOfCurrentAccount()
        accountChanged()
        await clearWebCookies()
    }

    func switchTo(_ saved: SavedAccount) async {
        account = nil
        unseenNotifications = 0
        save(saved.auth)
        // Before the storage, so a queued download never starts with the previous account's sign-in.
        await InnerTubeClient.woofplay.updateAuth(saved.auth)
        openStorage(of: saved.id)
        await refreshIfStale(saved.auth)
        await fillVisitorData()
        await loadAccount()
        accountChanged()
        AccountHistory.shared.start()
    }

    private func clearAccountTraces() {
        HTTPCookieStorage.shared.removeCookies(since: .distantPast)
        ImageStore.clear()
    }

    private func accountChanged() {
        generation += 1
        clearAccountTraces()
        Task { await StreamLoader.forgetAll() }
        Subscriptions.shared.reset()
        Task { await Subscriptions.shared.load() }
    }

    /// The app keeps its own copy of the sign-in, so Google's stays nowhere else on the phone.
    private func clearWebCookies() async {
        await WKWebsiteDataStore.default().removeData(
            ofTypes: [WKWebsiteDataTypeCookies],
            modifiedSince: .distantPast
        )
    }

    /// Google remembers the last sign-in, and this makes it ask for an account again.
    func clearWebSignIn() async {
        await WKWebsiteDataStore.default().removeData(
            ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(),
            modifiedSince: .distantPast
        )
    }

    func refreshUnseenNotifications() async {
        guard let json = try? await YouTubeAPI.post("notification/get_unseen_count", body: [:]) else { return }
        let count = JSON.first("unseenCount", in: json)
        unseenNotifications = count as? Int ?? Int(count as? String ?? "") ?? 0
    }

    // ponytail: if Google still doesn't answer who signed in, the data stays put until the next launch asks again.
    private func openStorageOfCurrentAccount() {
        guard let id = currentAccountId else { return }
        openStorage(of: id)
        AccountHistory.shared.start()
    }

    /// Moves the app to the account's downloads, watch positions and watch log.
    private func openStorage(of accountId: String) {
        let storage = ProfileStorage.claim(for: accountId)
        guard storage != ProfileStorage.active else { return }
        SeenVideos.save()
        ProfileStorage.activate(storage)
        WatchPositions.reload()
        SeenVideos.reload()
        OriginalCovers.shared.reload()
        DownloadStore.shared.reloadForActiveProfile()
    }

    /// The sign-in page doesn't always give this, and without it YouTube refuses the video clients.
    private func fillVisitorData() async {
        guard currentAuth.visitorData == nil,
              let json = try? await YouTubeAPI.post("guide", body: [:]),
              let visitorData = JSON.string("visitorData", in: json["responseContext"]) else { return }
        var auth = currentAuth
        auth.visitorData = visitorData
        save(auth)
        await InnerTubeClient.woofplay.updateAuth(auth)
    }

    func loadAccount() async {
        account = try? await InnerTubeClient.woofplay.accountInfo()
        rememberCurrentAccount()
    }

    private func rememberCurrentAccount() {
        guard let account, let id = currentAccountId else { return }
        let saved = SavedAccount(id: id, name: account.name, thumbnailUrl: account.thumbnailUrl, auth: currentAuth)
        if let index = accounts.firstIndex(where: { $0.id == id }) {
            accounts[index] = saved
        } else {
            accounts.append(saved)
        }
        saveAccounts()
    }

    private func saveAccounts() {
        if let data = try? JSONEncoder().encode(accounts) {
            try? store.save(data, for: accountsKey)
        }
    }

    /// Removes this account from the phone, and moves to another saved one if there is one.
    /// Also clears the web view's cookies, so the next sign-in can pick another account.
    func signOut() async {
        SavedHome.clear()
        accounts.removeAll { $0.id == currentAccountId || $0.auth == currentAuth }
        saveAccounts()
        await clearWebSignIn()
        isExpired = false
        if let next = accounts.first {
            await switchTo(next)
            return
        }
        try? store.delete(for: key)
        await InnerTubeClient.woofplay.updateAuth(.guest)
        currentAuth = .guest
        isSignedIn = false
        account = nil
        unseenNotifications = 0
        Subscriptions.shared.reset()
        clearAccountTraces()
    }

    /// Google rotates its tokens, and a stale session answers as a guest instead of failing.
    /// A network error says nothing about the session, so it changes nothing here.
    private func refreshIfStale(_ auth: AuthState) async {
        let tube = InnerTubeClient.woofplay
        guard let isValid = try? await tube.verifySession(), !isValid else { return }
        let reissued = await SessionTokenRefresher.shared.refreshRotatedTokens(baseCookies: auth.cookies)
        guard !reissued.isEmpty else {
            isExpired = true
            return
        }
        var refreshed = auth
        refreshed.cookies = reissued
        await tube.updateAuth(refreshed)
        if (try? await tube.verifySession()) == true {
            save(refreshed)
        } else {
            isExpired = true
        }
    }

    /// YouTube asks a stale sign-in to prove it isn't a bot. This rotates Google's tokens and
    /// takes a new visitor ID, then says whether playing again can help.
    func renewForPlayback() async -> Bool {
        if let renewal { return await renewal.value }
        if let lastRenewal, Date().timeIntervalSince(lastRenewal) < Self.renewalPause { return false }
        let task = Task { await renew() }
        renewal = task
        let renewed = await task.value
        renewal = nil
        lastRenewal = Date()
        return renewed
    }

    private func renew() async -> Bool {
        let tube = InnerTubeClient.woofplay
        var auth = currentAuth
        if isSignedIn {
            let reissued = await SessionTokenRefresher.shared.refreshRotatedTokens(baseCookies: auth.cookies)
            if !reissued.isEmpty {
                auth.cookies = reissued
            } else if (try? await tube.verifySession()) == false {
                // Google refused the round trip: only signing in again helps.
                isExpired = true
                return false
            }
        }
        let previousVisitor = auth.visitorData
        auth.visitorData = nil
        save(auth)
        await tube.updateAuth(auth)
        await fillVisitorData()
        // Without a visitor ID YouTube refuses every video client, so the old one is better than none.
        if currentAuth.visitorData == nil, let previousVisitor {
            auth.visitorData = previousVisitor
            save(auth)
            await tube.updateAuth(auth)
        }
        return true
    }

    private func save(_ auth: AuthState) {
        currentAuth = auth
        rememberCurrentAccount()
        if let data = try? JSONEncoder().encode(auth) {
            try? store.save(data, for: key)
        }
    }
}
