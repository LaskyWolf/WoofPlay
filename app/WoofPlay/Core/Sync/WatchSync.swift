import CryptoKit
import Foundation
import UIKit

/// Encrypts what goes to Woof Cloud, the same way in every Woof app: woof-cloud's `scripts/sync-crypto.mjs` is the reference.
enum SyncBox {
    /// The blob key is part of the seal, so a box copied to another key doesn't open.
    static func seal(_ data: Data, code: String, blobKey: String, nonce: AES.GCM.Nonce = AES.GCM.Nonce()) throws -> String {
        let box = try AES.GCM.seal(data, using: key(code, for: "aes-256-gcm v1"), nonce: nonce, authenticating: Data(blobKey.utf8))
        // Nil only for a nonce that isn't 12 bytes.
        guard let combined = box.combined else { throw SyncError.unreadable }
        return combined.base64EncodedString()
    }

    static func open(_ box: String, code: String, blobKey: String) throws -> Data {
        guard let combined = Data(base64Encoded: box),
              let sealed = try? AES.GCM.SealedBox(combined: combined),
              let data = try? AES.GCM.open(sealed, using: key(code, for: "aes-256-gcm v1"), authenticating: Data(blobKey.utf8))
        else { throw SyncError.unreadable }
        return data
    }

    /// Names an account in blob keys, which aren't encrypted. Devices with the same code get the same name,
    /// and without the code it doesn't lead back to the account.
    static func accountName(_ accountId: String, code: String) -> String {
        let name = HMAC<SHA256>.authenticationCode(for: Data(accountId.lowercased().utf8), using: key(code, for: "woofplay accounts v1"))
        return name.prefix(16).map { String(format: "%02x", $0) }.joined()
    }

    /// Each use has its own key.
    private static func key(_ code: String, for use: String) -> SymmetricKey {
        HKDF<SHA256>.deriveKey(
            inputKeyMaterial: SymmetricKey(data: Data(code.filter { $0 != "-" }.utf8)),
            salt: Data("woof-cloud-sync".utf8),
            info: Data(use.utf8),
            outputByteCount: 32
        )
    }

    #if DEBUG
    /// The reference's own test. A nonce of zeros is only for this.
    static func selfCheck() {
        let code = "7KQ2-M9XD-4FHT-0WCB"
        let blobKey = "woofmusic.settings"
        let data = Data(#"{"theme":"dark"}"#.utf8)
        let nonce = try? AES.GCM.Nonce(data: Data(count: 12))
        let box = nonce.flatMap { try? seal(data, code: code, blobKey: blobKey, nonce: $0) }
        assert(box == "AAAAAAAAAAAAAAAAlwHs12B3qehWOvQ8qDL3pusxI43HkDDGcdzHdnHWHcM=")
        assert((try? open(box ?? "", code: code, blobKey: blobKey)) == data)
        assert((try? open(box ?? "", code: "0000-0000-0000-0000", blobKey: blobKey)) == nil)
        assert((try? open(box ?? "", code: code, blobKey: "woofmusic.badges")) == nil)

        let name = accountName("Pup@Example.com", code: code)
        assert(name.count == 32 && name == accountName("pup@example.com", code: code))
        assert(name != accountName("pup@example.com", code: "0000-0000-0000-0000"))

        var page = WatchLogPage()
        page.clearedAt = 5
        let run = WatchSyncRun(code: code, storage: "", accountId: "pup@example.com")
        let body = try? run.body(page, blobKey: blobKey, baseVersion: 3)
        let upload = body.flatMap { try? JSONDecoder().decode(WatchSyncRun.Upload.self, from: $0) }
        assert(upload?.baseVersion == 3)
        assert(upload.flatMap { try? run.page(in: $0.data, blobKey: blobKey) } == page)
    }
    #endif
}

/// Keeps the active account's watch log the same on every device with its sync code.
/// Each week of the log is one blob. Devices merge it, so none of them overwrites another's records.
@MainActor @Observable
final class WatchSync {
    static let shared = WatchSync()

    enum State: Equatable {
        case idle, syncing
        case synced(Date)
        case failed(String)
    }

    private(set) var state = State.idle
    /// Goes up when records arrive from another device.
    private(set) var changes = 0

    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var running: WatchSyncRun?
    @ObservationIgnored private var runsAgain = false
    @ObservationIgnored private var last: (run: WatchSyncRun, start: Date)?
    @ObservationIgnored private var backgroundTime = UIBackgroundTaskIdentifier.invalid

    /// Between the syncs that start by themselves.
    private static let pause: TimeInterval = 60

    /// Without a code or a known account, there's nothing to sync. `force` is for what can't wait for the next time.
    func start(force: Bool = false) {
        let storage = ProfileStorage.active
        guard let code = SyncAccount.shared.code, let accountId = ProfileStorage.owner(of: storage) else {
            stop()
            return
        }
        let run = WatchSyncRun(code: code, storage: storage, accountId: accountId)
        if run == running {
            // It may already be past the week that just changed.
            if force { runsAgain = true }
            return
        }
        if !force, let last, last.run == run, Date.now.timeIntervalSince(last.start) < Self.pause { return }
        task?.cancel()
        begin(run)
    }

    private func begin(_ run: WatchSyncRun) {
        running = run
        runsAgain = false
        last = (run, .now)
        state = .syncing
        if backgroundTime == .invalid {
            backgroundTime = UIApplication.shared.beginBackgroundTask {
                MainActor.assumeIsolated { WatchSync.shared.stop() }
            }
        }
        task = Task {
            let outcome = await run.sync()
            if outcome.didChange { changes += 1 }
            // A newer run took over.
            guard !Task.isCancelled else { return }
            finish(run, outcome)
        }
    }

    private func finish(_ run: WatchSyncRun, _ outcome: WatchSyncRun.Outcome) {
        if let error = outcome.error {
            state = .failed(error.localizedDescription)
            FileLog.shared.append("sync", "ERROR", "Recap history: \(error.localizedDescription)")
        } else {
            state = .synced(.now)
        }
        let isLost = outcome.error as? SyncError == .unknownCode
        if isLost || outcome.error == nil { SyncAccount.shared.markLost(isLost, code: run.code) }
        running = nil
        if runsAgain, outcome.error == nil {
            begin(run)
        } else {
            endBackgroundTime()
        }
    }

    /// Also runs when iOS gives the app no more time. The next sync picks up from here.
    private func stop() {
        task?.cancel()
        task = nil
        running = nil
        last = nil
        state = .idle
        endBackgroundTime()
    }

    /// iOS closes an app that keeps this time too long.
    private func endBackgroundTime() {
        guard backgroundTime != .invalid else { return }
        UIApplication.shared.endBackgroundTask(backgroundTime)
        backgroundTime = .invalid
    }
}

/// One sync of an account's log. None of it runs on the main thread, because weeks take a while to merge and encrypt.
struct WatchSyncRun: Equatable, Sendable {
    let code: String
    let storage: String
    let accountId: String

    struct Outcome: Sendable {
        /// Whether records arrived from another device.
        var didChange = false
        var error: Error?
    }

    /// A blob that was deleted and made again starts over at version 1, so the time counts too.
    struct Stamp: Codable, Equatable {
        let version: Int
        let updatedAt: Int
    }

    struct Sealed: Codable {
        var v = 1
        let box: String
    }

    struct Upload: Codable {
        let data: Sealed
        let baseVersion: Int
    }

    private struct Blob: Decodable {
        let data: Sealed
        let version: Int
        let updatedAt: Int

        var stamp: Stamp { Stamp(version: version, updatedAt: updatedAt) }
    }

    private struct BlobList: Decodable {
        struct Entry: Decodable {
            let key: String
            let version: Int
            let updatedAt: Int
        }

        let blobs: [Entry]
    }

    private struct Conflict: Decodable {
        /// Nil if the blob was deleted.
        let current: Blob?
    }

    /// What Woof Cloud had when this phone last synced. Its stamps tell what changed there, and its digests what changed here.
    private struct Memory: Codable {
        struct Week: Codable {
            let stamp: Stamp
            let digest: String
        }

        /// It's another one with another code, whose blobs have nothing to do with these.
        let accountName: String
        var weeks: [Int: Week] = [:]
    }

    /// Times to merge again after other devices save at the same moment.
    private static let attempts = 5

    private var memoryKey: String { "watchSync.\(storage)" }

    func sync() async -> Outcome {
        var outcome = Outcome()
        do {
            try await sync(&outcome)
        } catch {
            outcome.error = error
        }
        return outcome
    }

    private func sync(_ outcome: inout Outcome) async throws {
        let accountName = SyncBox.accountName(accountId, code: code)
        let prefix = "woofplay.watched.\(accountName)."
        var memory = loadMemory(accountName)

        let answer = try await SyncAccount.shared.send("blobs", code: code)
        let remote = try Self.remoteWeeks(in: answer.data, prefix: prefix)

        // In order, so deletions come first: they're in the lowest week.
        let weeks = Set(try await WatchLog.shared.weeks(in: storage)).union(remote.keys)
        var problem: SyncError?
        for week in weeks.sorted() {
            do {
                let known = memory.weeks[week]
                memory.weeks[week] = try await sync(week, blobKey: prefix + "\(week)", remote: remote[week], known: known, &outcome)
            } catch let error as SyncError where error == .tooLarge || (error == .unreadable && week != WatchLog.clearedWeek) {
                // Left as it is, and the other weeks can still sync.
                problem = error
                continue
            }
            try Task.checkCancellation()
            save(memory)
        }
        if let problem { throw problem }
    }

    /// Each week Woof Cloud holds for this account, by the number at the end of its key.
    private static func remoteWeeks(in data: Data, prefix: String) throws -> [Int: Stamp] {
        var remote: [Int: Stamp] = [:]
        for blob in try decode(BlobList.self, from: data).blobs where blob.key.hasPrefix(prefix) {
            guard let week = Int(blob.key.dropFirst(prefix.count)) else { continue }
            remote[week] = Stamp(version: blob.version, updatedAt: blob.updatedAt)
        }
        return remote
    }

    private func sync(_ week: Int, blobKey: String, remote: Stamp?, known: Memory.Week?, _ outcome: inout Outcome) async throws -> Memory.Week? {
        var stamp = remote
        // What's in the blob, if it hasn't changed since the last sync.
        var digest = remote == known?.stamp ? known?.digest : nil
        var needsMerge = remote != nil
        for _ in 0..<Self.attempts {
            try Task.checkCancellation()
            let page = try await WatchLog.shared.page(week, in: storage)
            if page.isEmpty, stamp == nil { return nil }
            let mine = try Self.digest(of: page)
            if let stamp, mine == digest { return Memory.Week(stamp: stamp, digest: mine) }
            // Even when only this phone's copy changed: if its file was lost, the blob has the only copy of those records.
            if needsMerge {
                needsMerge = false
                let answer = try await SyncAccount.shared.send("blobs/\(blobKey)", code: code, accepting: [404])
                let blob = answer.status == 404 ? nil : try Self.decode(Blob.self, from: answer.data)
                digest = try await merge(blob, week, blobKey, &outcome)
                stamp = blob?.stamp
                continue
            }
            let upload = try body(page, blobKey: blobKey, baseVersion: stamp?.version ?? 0)
            let answer = try await SyncAccount.shared.send("blobs/\(blobKey)", method: "PUT", code: code, body: upload, accepting: [409])
            if answer.status != 409 {
                return Memory.Week(stamp: try Self.decode(Stamp.self, from: answer.data), digest: mine)
            }
            // Another device was faster.
            let current = try Self.decode(Conflict.self, from: answer.data).current
            digest = try await merge(current, week, blobKey, &outcome)
            stamp = current?.stamp
        }
        throw SyncError.busy
    }

    /// Adds the blob's records to the log, and says what the blob holds. A blob that can't be read stops here,
    /// so nothing replaces it: a newer WoofPlay may have written it.
    private func merge(_ blob: Blob?, _ week: Int, _ blobKey: String, _ outcome: inout Outcome) async throws -> String? {
        guard let blob else { return nil }
        let page = try page(in: blob.data, blobKey: blobKey)
        try Task.checkCancellation()
        if try await WatchLog.shared.merge(page, week: week, in: storage) { outcome.didChange = true }
        return try Self.digest(of: page)
    }

    // MARK: Data

    fileprivate func body(_ page: WatchLogPage, blobKey: String, baseVersion: Int) throws -> Data {
        let packed = try (page.encoded() as NSData).compressed(using: .zlib) as Data
        let box = try SyncBox.seal(packed, code: code, blobKey: blobKey)
        return try JSONEncoder().encode(Upload(data: Sealed(box: box), baseVersion: baseVersion))
    }

    fileprivate func page(in sealed: Sealed, blobKey: String) throws -> WatchLogPage {
        guard sealed.v == 1 else { throw SyncError.unreadable }
        let packed = try SyncBox.open(sealed.box, code: code, blobKey: blobKey)
        guard let data = try? (packed as NSData).decompressed(using: .zlib) as Data,
              let page = try? JSONDecoder().decode(WatchLogPage.self, from: data),
              page.format == WatchLogPage.currentFormat else { throw SyncError.unreadable }
        return page
    }

    private static func digest(of page: WatchLogPage) throws -> String {
        Data(SHA256.hash(data: try page.encoded())).base64EncodedString()
    }

    private static func decode<Value: Decodable>(_ type: Value.Type, from data: Data) throws -> Value {
        guard let value = try? JSONDecoder().decode(type, from: data) else { throw SyncError.unreadable }
        return value
    }

    private func loadMemory(_ accountName: String) -> Memory {
        if let data = UserDefaults.standard.data(forKey: memoryKey),
           let memory = try? JSONDecoder().decode(Memory.self, from: data),
           memory.accountName == accountName { return memory }
        return Memory(accountName: accountName)
    }

    private func save(_ memory: Memory) {
        guard let data = try? JSONEncoder().encode(memory) else { return }
        UserDefaults.standard.set(data, forKey: memoryKey)
    }
}
