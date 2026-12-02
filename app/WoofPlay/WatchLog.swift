import Foundation
import SwiftyTube

/// One viewing, or one hour of a longer one. It only changes by growing, on the device that made it,
/// so two copies of it merge by keeping the longer one.
struct Watch: Codable, Equatable, Identifiable, Sendable {
    enum Kind: String, Codable, Sendable {
        case video, short, live
    }

    /// When it began, in milliseconds since 1970.
    let start: Int
    /// How far the phone's clock was from GMT, in seconds. Days and hours stay the ones the person lived.
    let zone: Int
    let videoId: String
    var title = ""
    var channel: String?
    var avatar: String?
    /// Only for videos outside YouTube, whose cover doesn't follow from their ID.
    var cover: String?
    let kind: Kind
    /// Real time, so a minute of video at 2× counts as half a minute.
    var seconds = 0
    var changedSpeed = false
    /// False for the later hours of a viewing, which add time but aren't another play.
    var isPlay = true
    /// False for a video from YouTube's history, which only gives the day. It isn't saved, so old records still open.
    var hasHour = true

    // Short, because every record repeats them.
    private enum CodingKeys: String, CodingKey {
        case start = "t", zone = "z", videoId = "v", title = "n", channel = "c", avatar = "a", cover = "p"
        case kind = "k", seconds = "s", changedSpeed = "x", isPlay = "f"
    }

    var id: String { "\(start)-\(videoId)" }

    /// What the phone's clock showed, to be read with a GMT calendar.
    var wallClock: Date { Date(timeIntervalSince1970: Double(start) / 1000 + Double(zone)) }

    /// Whole days since 1970 on that clock.
    var day: Int { Int((wallClock.timeIntervalSince1970 / 86_400).rounded(.down)) }

    /// A title or channel can arrive after the time stops growing, so they settle a draw the same way on every device.
    fileprivate func isFuller(than other: Watch) -> Bool {
        if seconds != other.seconds { return seconds > other.seconds }
        return [title, channel ?? "", avatar ?? "", cover ?? ""].lexicographicallyPrecedes(
            [other.title, other.channel ?? "", other.avatar ?? "", other.cover ?? ""]
        ) == false
    }
}

/// What one file of the log holds, and what Woof Cloud keeps under one key.
struct WatchLogPage: Codable, Equatable, Sendable {
    static let currentFormat = 1

    var format = WatchLogPage.currentFormat
    /// Records from before this moment were deleted. Only `WatchLog.clearedWeek` uses it.
    var clearedAt = 0
    var watches: [Watch] = []

    var isEmpty: Bool { clearedAt == 0 && watches.isEmpty }

    /// Any order of merging gives the same page, so devices end up with the same log.
    func merged(with other: WatchLogPage, clearedAt cleared: Int) -> WatchLogPage {
        var kept: [String: Watch] = [:]
        for watch in watches + other.watches where watch.start > cleared {
            if let known = kept[watch.id], !watch.isFuller(than: known) { continue }
            kept[watch.id] = watch
        }
        var page = WatchLogPage()
        page.clearedAt = max(clearedAt, other.clearedAt)
        page.watches = kept.values.sorted { ($0.start, $0.videoId) < ($1.start, $1.videoId) }
        return page
    }

    /// The same page always gives the same bytes, so they can be compared.
    func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(self)
    }
}

/// What was read from an account's YouTube history. Every device reads its own, so it never syncs.
struct AccountPage: Codable, Equatable, Sendable {
    var page = WatchLogPage()
    /// The last day a reading got to the end, or to days already here. Nothing before it is missing.
    var completeOn: Int?
}

/// What was watched, which Woof Recap and its badges are worked out from: a file for each week, in a folder for each account.
/// Every call names the account's storage, so a switch to another account can't mix two logs.
// ponytail: a recap reads every week's file. Keep running totals if a log reaches hundreds of thousands of records.
actor WatchLog {
    static let shared = WatchLog()

    /// Week 0 is in 1970, so its file is free to hold when the log was last cleared.
    static let clearedWeek = 0
    private static let weekMilliseconds = 7 * 24 * 60 * 60 * 1000

    /// Whole weeks since 1970, the same on every device.
    static func week(of watch: Watch) -> Int {
        watch.start / weekMilliseconds
    }

    private let root: URL

    init(root: URL = URL.applicationSupportDirectory.appending(path: "WatchLog", directoryHint: .isDirectory)) {
        self.root = root
    }

    func record(_ watch: Watch, in storage: String) {
        do {
            var page = WatchLogPage()
            page.watches = [watch]
            try merge(page, week: Self.week(of: watch), in: storage)
        } catch {
            FileLog.shared.append("recap", "ERROR", "A viewing wasn't saved: \(error.localizedDescription)")
        }
    }

    /// Returns whether it changed the log.
    @discardableResult
    func merge(_ incoming: WatchLogPage, week: Int, in storage: String) throws -> Bool {
        let cleared = try page(Self.clearedWeek, in: storage).clearedAt
        let old = try page(week, in: storage)
        let new = old.merged(with: incoming, clearedAt: cleared)
        guard new != old else { return false }
        // The moment is saved last, so a deletion that fails halfway is tried again.
        if week == Self.clearedWeek { try delete(upTo: new.clearedAt, in: storage) }
        try save(new, week: week, in: storage)
        return true
    }

    private func delete(upTo cleared: Int, in storage: String) throws {
        let folder = folder(storage)
        guard FileManager.default.fileExists(atPath: folder.path) else { return }
        for other in try weeks(in: storage) where other != Self.clearedWeek {
            let kept = try page(other, in: storage).merged(with: WatchLogPage(), clearedAt: cleared)
            try save(kept, week: other, in: storage)
        }
        if FileManager.default.fileExists(atPath: accountFile(storage).path) {
            var account = account(in: storage)
            account.page = account.page.merged(with: WatchLogPage(), clearedAt: cleared)
            try save(account, in: storage)
        }
        // Files that were set aside hold deleted records too.
        for name in try FileManager.default.contentsOfDirectory(atPath: folder.path) where !name.hasSuffix(".json") {
            try FileManager.default.removeItem(at: folder.appending(path: name))
        }
    }

    /// Deletes every record up to this moment. The moment itself stays, so other devices delete theirs as they sync.
    func clear(_ storage: String, at moment: Date = .now) throws {
        var page = WatchLogPage()
        page.clearedAt = Self.milliseconds(moment)
        try merge(page, week: Self.clearedWeek, in: storage)
    }

    func weeks(in storage: String) throws -> [Int] {
        let folder = folder(storage)
        guard FileManager.default.fileExists(atPath: folder.path) else { return [] }
        return try FileManager.default.contentsOfDirectory(atPath: folder.path)
            .filter { $0.hasSuffix(".json") }
            .compactMap { Int($0.dropLast(5)) }
    }

    /// Every record, oldest first.
    func all(in storage: String) throws -> [Watch] {
        try weeks(in: storage)
            .flatMap { try page($0, in: storage).watches }
            .sorted { ($0.start, $0.videoId) < ($1.start, $1.videoId) }
    }

    func page(_ week: Int, in storage: String) throws -> WatchLogPage {
        let file = file(week, storage)
        guard FileManager.default.fileExists(atPath: file.path) else { return WatchLogPage() }
        let data = try Data(contentsOf: file)
        if let page = try? JSONDecoder().decode(WatchLogPage.self, from: data), page.format == WatchLogPage.currentFormat { return page }
        // Set aside instead of overwritten, so one bad file doesn't stop the log.
        FileLog.shared.append("recap", "ERROR", "Week \(week) of the watch log can't be read, so it was set aside")
        try FileManager.default.moveItem(at: file, to: file.appendingPathExtension("unreadable-\(UUID().uuidString)"))
        return WatchLogPage()
    }

    /// Empty if its file can't be read, because YouTube still has everything in it.
    func account(in storage: String) -> AccountPage {
        guard let data = try? Data(contentsOf: accountFile(storage)),
              let account = try? JSONDecoder().decode(AccountPage.self, from: data),
              account.page.format == WatchLogPage.currentFormat else { return AccountPage() }
        return account
    }

    /// Returns whether it added anything. Days up to the last deletion stay out.
    func saveAccount(_ watches: [Watch], completeOn: Int?, in storage: String) throws -> Bool {
        let cleared = try page(Self.clearedWeek, in: storage).clearedAt
        let old = account(in: storage)
        var read = WatchLogPage()
        read.watches = watches
        var new = old
        new.page = old.page.merged(with: read, clearedAt: cleared)
        new.completeOn = completeOn ?? old.completeOn
        guard new != old else { return false }
        try save(new, in: storage)
        return new.page != old.page
    }

    private func save(_ account: AccountPage, in storage: String) throws {
        try FileManager.default.createDirectory(at: folder(storage), withIntermediateDirectories: true)
        try JSONEncoder().encode(account).write(to: accountFile(storage), options: .atomic)
    }

    private func save(_ page: WatchLogPage, week: Int, in storage: String) throws {
        try FileManager.default.createDirectory(at: folder(storage), withIntermediateDirectories: true)
        try page.encoded().write(to: file(week, storage), options: .atomic)
    }

    private func folder(_ storage: String) -> URL {
        root.appending(path: storage == ProfileStorage.original ? "Main" : storage, directoryHint: .isDirectory)
    }

    private func file(_ week: Int, _ storage: String) -> URL {
        folder(storage).appending(path: "\(week).json")
    }

    /// Its name isn't a number, so it's not one of the weeks.
    private func accountFile(_ storage: String) -> URL {
        folder(storage).appending(path: "YouTube.json")
    }

    static func milliseconds(_ date: Date) -> Int {
        Int(date.timeIntervalSince1970 * 1000)
    }

    #if DEBUG
    static func selfCheck() async {
        func watch(_ start: Int, seconds: Int, title: String = "") -> Watch {
            Watch(start: start, zone: 0, videoId: "a", title: title, kind: .video, seconds: seconds)
        }
        var mine = WatchLogPage()
        mine.watches = [watch(2, seconds: 40), watch(1, seconds: 10)]
        var theirs = WatchLogPage()
        theirs.watches = [watch(2, seconds: 60), watch(3, seconds: 5)]
        let merged = mine.merged(with: theirs, clearedAt: 0)
        assert(merged.watches.map(\.start) == [1, 2, 3])
        assert(merged.watches[1].seconds == 60)
        assert(merged == theirs.merged(with: mine, clearedAt: 0))
        assert(merged == merged.merged(with: mine, clearedAt: 0))
        assert(mine.merged(with: theirs, clearedAt: 2).watches.map(\.start) == [3])
        // The same time on both sides, but only one knows the title.
        var named = WatchLogPage()
        named.watches = [watch(2, seconds: 40, title: "A")]
        assert(named.merged(with: mine, clearedAt: 0) == mine.merged(with: named, clearedAt: 0))
        assert(mine.merged(with: named, clearedAt: 0).watches.last?.title == "A")

        let root = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: root) }
        let log = WatchLog(root: root)
        let first = watch(weekMilliseconds + 1, seconds: 30)
        let second = watch(weekMilliseconds * 3, seconds: 30)
        await log.record(second, in: "x")
        await log.record(first, in: "x")
        let saved = try? await log.all(in: "x")
        let others = try? await log.all(in: "y")
        assert(saved == [first, second] && others == [])
        try? await log.clear("x", at: Date(timeIntervalSince1970: Double(first.start) / 1000 + 1))
        // A deleted record doesn't come back from a device that still has it.
        await log.record(first, in: "x")
        let left = try? await log.all(in: "x")
        assert(left == [second])
        // A damaged file is set aside, and goes when the log is cleared.
        let folder = root.appending(path: "x", directoryHint: .isDirectory)
        try? Data("?".utf8).write(to: folder.appending(path: "3.json"))
        let readable = try? await log.all(in: "x")
        assert(readable == [])
        try? await log.clear("x", at: Date(timeIntervalSince1970: Double(second.start) / 1000 + 1))
        let names = try? FileManager.default.contentsOfDirectory(atPath: folder.path)
        assert(names?.allSatisfy { $0.hasSuffix(".json") } == true)
        // What comes from YouTube stays out of the log, and goes when the log is cleared.
        let added = try? await log.saveAccount([first], completeOn: nil, in: "y")
        let addedAgain = try? await log.saveAccount([first], completeOn: 5, in: "y")
        let account = await log.account(in: "y")
        let logged = try? await log.all(in: "y")
        assert(added == true && addedAgain == false && logged == [])
        assert(account.page.watches == [first] && account.completeOn == 5)
        try? await log.clear("y")
        let cleared = await log.account(in: "y")
        assert(cleared.page.watches.isEmpty && cleared.completeOn == 5)
    }
    #endif
}

/// Times one viewing and keeps it in the log. It starts counting as a play at `playSeconds`, or halfway through something shorter.
@MainActor
final class WatchTimer {
    private static let playSeconds = 30.0
    private static let saveEverySeconds = 30

    /// The account it started with, even if another one takes over.
    private let storage = ProfileStorage.active
    private var record: Watch?
    /// Real seconds in this record.
    private var seconds = 0.0
    /// Seconds of the video played in the whole viewing.
    private var played = 0.0
    private var isPlay = false
    private var savedSeconds = 0
    private var last: Double?

    /// Runs with each new position of the player. `details` fills in what the video came without.
    func tick(_ time: Double, video: YouTubeVideo, details: WatchDetails?, kind: Watch.Kind, duration: Double, speed: Double) {
        guard SearchSettings.recordsWatching else {
            last = nil
            return
        }
        startOverIfReplayed(at: time, kind: kind, duration: duration)
        let step = last.map { time - $0 } ?? 0
        last = time
        // A seek, or a Short starting over, isn't time spent watching.
        guard step > 0, step <= WatchSegments.longestStep, speed > 0 else { return }
        let now = Date()
        // A new record each hour keeps the time in the right hour and day.
        if isPlay, let record, Self.hour(of: record.start) != Self.hour(of: WatchLog.milliseconds(now)) {
            save()
            self.record = nil
        }
        var current = record ?? begin(video, kind: kind, at: now)
        seconds += step / speed
        played += step
        current.seconds = Int(seconds)
        if speed != 1 { current.changedSpeed = true }
        if !video.title.isEmpty { current.title = video.title }
        current.channel = video.channelTitle ?? details?.channelTitle ?? current.channel
        current.avatar = video.channelAvatarURL ?? details?.channelAvatar ?? current.avatar
        record = current
        saveIfDue(current, kind: kind, duration: duration)
    }

    /// Played again after its end. A Short starts over by itself, so that's still the same viewing.
    private func startOverIfReplayed(at time: Double, kind: Watch.Kind, duration: Double) {
        guard kind == .video, let last, duration > 0, last >= duration * WatchPositions.finishedFraction,
              time < WatchSegments.longestStep else { return }
        save()
        record = nil
        played = 0
        isPlay = false
    }

    /// The first save makes it a play. After that, it saves every `saveEverySeconds`.
    private func saveIfDue(_ current: Watch, kind: Watch.Kind, duration: Double) {
        let isShorter = kind != .live && duration > 0 && duration / 2 < Self.playSeconds
        if !isPlay, played >= (isShorter ? duration / 2 : Self.playSeconds) {
            isPlay = true
            save()
        } else if isPlay, current.seconds - savedSeconds >= Self.saveEverySeconds {
            save()
        }
    }

    /// Safe to call at any time: a longer copy of the same record replaces the shorter one.
    func save() {
        guard isPlay, let record, record.seconds > savedSeconds else { return }
        savedSeconds = record.seconds
        Task { [storage] in await WatchLog.shared.record(record, in: storage) }
    }

    private func begin(_ video: YouTubeVideo, kind: Watch.Kind, at now: Date) -> Watch {
        seconds = 0
        savedSeconds = 0
        return Watch(
            start: WatchLog.milliseconds(now),
            zone: TimeZone.current.secondsFromGMT(for: now),
            videoId: video.videoId,
            cover: video.isTwitch ? video.thumbnailURL : nil,
            kind: kind,
            isPlay: !isPlay
        )
    }

    private static func hour(of milliseconds: Int) -> Int {
        let zone = TimeZone.current.secondsFromGMT(for: Date(timeIntervalSince1970: Double(milliseconds) / 1000))
        return (milliseconds / 1000 + zone) / 3600
    }
}
