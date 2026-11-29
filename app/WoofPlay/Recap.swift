import Foundation
import SwiftyTube

/// What Woof Recap shows for one period, from the watch log and the account's YouTube history.
struct RecapStats: Sendable {
    struct Video: Sendable {
        let title: String
        let channel: String?
        let cover: String?
        let seconds: Int
        let plays: Int
    }

    struct Channel: Sendable, Identifiable {
        let name: String
        let avatar: String?
        let seconds: Int
        let plays: Int
        var id: String { name }
    }

    let period: DateInterval
    let totalMinutes: Int
    /// Minutes in each 7-day slice of the period, from its first day. The last slice takes the days left over.
    let weeklyMinutes: [Int]
    let topVideo: Video?
    /// Up to five, the most watched first.
    let topChannels: [Channel]
    /// Every badge, as it was at the end of the period.
    let badges: [RecapBadge]

    var isEmpty: Bool { totalMinutes == 0 }
    var earned: [RecapBadge] { badges.filter(\.isEarned) }
    var newBadges: [RecapBadge] { badges.filter { $0.earnedOn.map { $0 >= period.start } ?? false } }
}

struct RecapBadge: Identifiable, Hashable, Sendable {
    enum Kind: String, CaseIterable, Sendable {
        case nightOwl, earlyBird, loyalPup, streak, explorer, streamSage, timeBender
        case firstSteps, thousandClub, hundredHours, marathon, weekendWarrior, lunchBreak, insomniac, ironPaw
        case oldFriend, onRepeat, superfan, deepDiver, collector, varietyPack, livePup, bingeWatcher
    }

    let kind: Kind
    /// When the rule was first met. The badge stays earned after that, as long as the log keeps those records.
    let earnedOn: Date?
    /// From 0 to 1.
    let progress: Double
    /// Such as "4/7 days".
    let progressText: String

    var id: Kind { kind }
    var isEarned: Bool { earnedOn != nil }
}

extension RecapBadge.Kind {
    var name: String {
        switch self {
        case .nightOwl: "Night Owl"
        case .earlyBird: "Early Bird"
        case .loyalPup: "Loyal Pup"
        case .streak: "Streak Dragon"
        case .explorer: "Explorer"
        case .streamSage: "Stream Sage"
        case .timeBender: "Time Bender"
        case .firstSteps: "First Steps"
        case .thousandClub: "Thousand Club"
        case .hundredHours: "Hundred Hours"
        case .marathon: "Marathon"
        case .weekendWarrior: "Weekend Warrior"
        case .lunchBreak: "Lunch Break"
        case .insomniac: "Insomniac"
        case .ironPaw: "Iron Paw"
        case .oldFriend: "Old Friend"
        case .onRepeat: "On Repeat"
        case .superfan: "Superfan"
        case .deepDiver: "Deep Diver"
        case .collector: "Collector"
        case .varietyPack: "Variety Pack"
        case .livePup: "Live Pup"
        case .bingeWatcher: "Binge Watcher"
        }
    }

    var summary: String {
        switch rule {
        case .share(let needed, _):
            let percent = Int(needed * 100)
            return switch self {
            case .nightOwl: "\(percent)% of your watching between midnight and 5 am"
            case .earlyBird: "\(percent)% of your watching between 5 and 9 am"
            case .lunchBreak: "\(percent)% of your watching between noon and 2 pm"
            default: "\(percent)% of your watching on weekends"
            }
        case .count(let goal, _):
            return switch self {
            case .loyalPup: "Watched one video \(goal) times"
            case .streak, .ironPaw: "Watched \(goal) days in a row"
            case .explorer: "Watched \(goal) different channels"
            case .streamSage: "Watched \(goal) hours of live streams"
            case .timeBender: "Watched a video at a speed other than 1×"
            case .firstSteps: "Watched your first \(goal) videos"
            case .thousandClub: "Watched \(goal.formatted()) videos"
            case .hundredHours: "Watched for \(goal) hours"
            case .marathon: "Watched for \(goal / 60) hours in a single day"
            case .insomniac: "Watched between 3 and 5 am on \(goal) nights"
            case .oldFriend: "Watched on \(goal) different days"
            case .onRepeat: "Watched one video \(goal) times in a single day"
            case .superfan: "Watched \(goal) videos from one channel"
            case .deepDiver: "Watched \(goal) different videos from one channel"
            case .collector: "Watched \(goal) different videos"
            case .varietyPack: "Watched \(goal) different channels in a single day"
            case .livePup: "Watched your first hour of live streams"
            default: "Watched \(goal) videos from one channel in a single day"
            }
        }
    }

    enum Rule {
        /// A part of all the time watched, and what to call it.
        case share(Double, String)
        /// A number to reach, and its unit.
        case count(Int, String)
    }

    /// Shorts add time and days, but not videos or channels: an evening of scrolling would earn most of those.
    var rule: Rule {
        switch self {
        case .nightOwl: .share(0.4, "after midnight")
        case .earlyBird: .share(0.3, "before 9 am")
        case .weekendWarrior: .share(0.4, "on weekends")
        case .lunchBreak: .share(0.25, "at lunch")
        case .loyalPup: .count(10, "times")
        case .streak: .count(7, "days")
        case .explorer: .count(50, "channels")
        case .streamSage: .count(10, "h")
        case .timeBender: .count(1, "videos")
        case .firstSteps: .count(10, "videos")
        case .thousandClub: .count(1000, "videos")
        case .hundredHours: .count(100, "h")
        case .marathon: .count(180, "min in a day")
        case .insomniac: .count(10, "nights")
        case .ironPaw: .count(30, "days")
        case .oldFriend: .count(100, "days")
        case .onRepeat: .count(3, "times in a day")
        case .superfan: .count(100, "videos")
        case .deepDiver: .count(25, "videos")
        case .collector: .count(500, "videos")
        case .varietyPack: .count(15, "channels in a day")
        case .livePup: .count(60, "min")
        case .bingeWatcher: .count(5, "videos in a day")
        }
    }
}

/// Adds up the log one record at a time, oldest first, so each badge gets the day it was earned.
struct BadgeTally {
    /// Shares need this much watching first, so a single late video can't make a Night Owl.
    private static let shareMinutes = 120

    private var earned: [RecapBadge.Kind: Date] = [:]
    private var seconds = 0
    private var shareSeconds: [RecapBadge.Kind: Int] = [:]
    private var liveSeconds = 0
    private var changedSpeed = 0
    private var plays = 0
    private var videoPlays: [String: Int] = [:]
    private var channelPlays: [String: Int] = [:]
    private var channelVideos: [String: Set<String>] = [:]
    private var lateNights = Set<Int>()
    private var days = 0
    private var run = 0

    // The day being added up.
    private var day: Int?
    private var daySeconds = 0
    private var dayVideos: [String: Int] = [:]
    private var dayChannels: [String: Int] = [:]

    /// The most any one video, channel or day has reached.
    private var best: [RecapBadge.Kind: Int] = [:]

    static func badges(of watches: [Watch]) -> [RecapBadge] {
        var tally = BadgeTally()
        for watch in watches { tally.add(watch) }
        return RecapBadge.Kind.allCases.map { tally.badge($0) }
    }

    private mutating func add(_ watch: Watch) {
        let date = watch.wallClock
        let today = Int((date.timeIntervalSince1970 / 86_400).rounded(.down))
        let hour = Recap.calendar.component(.hour, from: date)
        startDay(today)

        seconds += watch.seconds
        daySeconds += watch.seconds
        raise(.marathon, to: daySeconds / 60)
        if hour < 5 { shareSeconds[.nightOwl, default: 0] += watch.seconds }
        if (5..<9).contains(hour) { shareSeconds[.earlyBird, default: 0] += watch.seconds }
        if (12..<14).contains(hour) { shareSeconds[.lunchBreak, default: 0] += watch.seconds }
        if Recap.calendar.isDateInWeekend(date) { shareSeconds[.weekendWarrior, default: 0] += watch.seconds }
        if (3..<5).contains(hour) { lateNights.insert(today) }
        if watch.kind == .live { liveSeconds += watch.seconds }
        if watch.changedSpeed { changedSpeed += 1 }
        if watch.isPlay, watch.kind != .short { addPlay(watch) }

        for kind in RecapBadge.Kind.allCases where earned[kind] == nil && isMet(kind) { earned[kind] = date }
    }

    private mutating func addPlay(_ watch: Watch) {
        plays += 1
        // A channel's live stream keeps one ID for good on Twitch, so it isn't a video watched again.
        if watch.kind == .video {
            videoPlays[watch.videoId, default: 0] += 1
            dayVideos[watch.videoId, default: 0] += 1
            raise(.loyalPup, to: videoPlays[watch.videoId] ?? 0)
            raise(.onRepeat, to: dayVideos[watch.videoId] ?? 0)
        }
        guard let channel = watch.channel, !channel.isEmpty else { return }
        channelPlays[channel, default: 0] += 1
        dayChannels[channel, default: 0] += 1
        raise(.superfan, to: channelPlays[channel] ?? 0)
        raise(.bingeWatcher, to: dayChannels[channel] ?? 0)
        raise(.varietyPack, to: dayChannels.count)
        guard watch.kind == .video else { return }
        channelVideos[channel, default: []].insert(watch.videoId)
        raise(.deepDiver, to: channelVideos[channel]?.count ?? 0)
    }

    /// Flying west can bring back the day before, which carries on with the current one.
    private mutating func startDay(_ today: Int) {
        if let day, today <= day { return }
        if let day, today == day + 1 { run += 1 } else { run = 1 }
        day = today
        days += 1
        raise(.streak, to: run)
        daySeconds = 0
        dayVideos = [:]
        dayChannels = [:]
    }

    private mutating func raise(_ kind: RecapBadge.Kind, to value: Int) {
        best[kind] = max(best[kind] ?? 0, value)
    }

    private func count(_ kind: RecapBadge.Kind) -> Int {
        switch kind {
        case .ironPaw: best[.streak] ?? 0
        case .explorer: channelPlays.count
        case .streamSage: liveSeconds / 3600
        case .livePup: liveSeconds / 60
        case .timeBender: changedSpeed
        case .firstSteps, .thousandClub: plays
        case .hundredHours: seconds / 3600
        case .insomniac: lateNights.count
        case .oldFriend: days
        case .collector: videoPlays.count
        default: best[kind] ?? 0
        }
    }

    private func share(_ kind: RecapBadge.Kind) -> Double {
        seconds > 0 ? Double(shareSeconds[kind] ?? 0) / Double(seconds) : 0
    }

    private func isMet(_ kind: RecapBadge.Kind) -> Bool {
        switch kind.rule {
        case .share(let needed, _): seconds >= Self.shareMinutes * 60 && share(kind) >= needed
        case .count(let goal, _): count(kind) >= goal
        }
    }

    private func badge(_ kind: RecapBadge.Kind) -> RecapBadge {
        let progress: Double
        let text: String
        switch kind.rule {
        case .share(let needed, let label):
            let minutes = seconds / 60
            let hasEnough = minutes >= Self.shareMinutes
            progress = share(kind) / needed * min(1, Double(minutes) / Double(Self.shareMinutes))
            text = hasEnough ? "\(Int(share(kind) * 100))% \(label)" : "\(minutes)/\(Self.shareMinutes) min watched"
        case .count(let goal, let unit):
            progress = Double(count(kind)) / Double(goal)
            text = "\(min(count(kind), goal).formatted())/\(goal.formatted()) \(unit)"
        }
        return RecapBadge(kind: kind, earnedOn: earned[kind], progress: min(1, progress), progressText: text)
    }
}

enum Recap {
    /// Reads the wall clocks in the log, which are written as if they were GMT.
    static let calendar: Calendar = {
        var calendar = Calendar.current
        calendar.timeZone = .gmt
        return calendar
    }()

    /// This phone's wall clock, written the same way.
    static var now: Date {
        Date.now.addingTimeInterval(TimeInterval(TimeZone.current.secondsFromGMT()))
    }

    static func month(containing date: Date) -> DateInterval {
        calendar.dateInterval(of: .month, for: date) ?? DateInterval(start: date, duration: 0)
    }

    static func lastMonth() -> DateInterval {
        month(containing: month(containing: now).start.addingTimeInterval(-1))
    }

    static func thisMonth() -> DateInterval {
        let end = now
        return DateInterval(start: month(containing: end).start, end: end)
    }

    /// Such as "November".
    static func monthName(_ period: DateInterval) -> String {
        period.start.formatted(Date.FormatStyle(timeZone: .gmt).month(.wide))
    }

    /// Such as "18 November 2026".
    static func dayName(_ date: Date) -> String {
        date.formatted(Date.FormatStyle(timeZone: .gmt).day().month(.wide).year())
    }

    /// Nil when the log can't be read, which isn't the same as an empty one.
    static func stats(for period: DateInterval) async -> RecapStats? {
        guard let log = await log(in: ProfileStorage.active) else { return nil }
        let account = await AccountHistory.watches(since: period.start)
        return await offMain { stats(log: log, account: account, period: period) }
    }

    /// Every badge as of now. They only count the log, because YouTube's history gives no hours.
    static func badges() async -> [RecapBadge]? {
        guard let log = await log(in: ProfileStorage.active) else { return nil }
        return await offMain { BadgeTally.badges(of: log) }
    }

    static func hasHistory(in period: DateInterval) async -> Bool {
        let log = await log(in: ProfileStorage.active) ?? []
        if log.contains(where: { isInside(period, $0) }) { return true }
        return await AccountHistory.watches(since: period.start).contains { isInside(period, $0) }
    }

    private static func log(in storage: String) async -> [Watch]? {
        do {
            return try await WatchLog.shared.all(in: storage)
        } catch {
            FileLog.shared.append("recap", "ERROR", "The watch log can't be read: \(error.localizedDescription)")
            return nil
        }
    }

    /// `DateInterval.contains` also takes its end, which is the next month's first moment.
    private static func isInside(_ period: DateInterval, _ watch: Watch) -> Bool {
        watch.wallClock >= period.start && watch.wallClock < period.end
    }

    static func stats(log: [Watch], account: [Watch], period: DateInterval) -> RecapStats {
        let mine = log.filter { isInside(period, $0) }
        // YouTube's history has this app's videos too.
        let known = Set(mine.map(\.videoId))
        let watched = mine + account.filter { isInside(period, $0) && !known.contains($0.videoId) }

        let length = calendar.dateComponents([.day], from: period.start, to: period.end).day ?? 0
        var weekly = Array(repeating: 0, count: max(1, length / 7))
        for watch in watched {
            let day = calendar.dateComponents([.day], from: period.start, to: watch.wallClock).day ?? 0
            weekly[min(max(0, day / 7), weekly.count - 1)] += watch.seconds
        }

        let badges = BadgeTally.badges(of: log.filter { $0.wallClock < period.end })
        return RecapStats(
            period: period,
            totalMinutes: watched.reduce(0) { $0 + $1.seconds } / 60,
            weeklyMinutes: weekly.map { $0 / 60 },
            topVideo: topVideo(watched),
            topChannels: topChannels(watched),
            badges: badges
        )
    }

    private static func topVideo(_ watched: [Watch]) -> RecapStats.Video? {
        let videos = Dictionary(grouping: watched.filter { $0.kind == .video && !$0.title.isEmpty }, by: \.videoId)
        let times = videos.mapValues { $0.reduce(0) { $0 + $1.seconds } }
        // The ID settles a draw, so every device picks the same one.
        guard let top = times.max(by: { ($0.value, $0.key) < ($1.value, $1.key) }),
              let records = videos[top.key], let newest = records.last else { return nil }
        return RecapStats.Video(
            title: newest.title,
            channel: newest.channel,
            cover: newest.cover ?? youTubeCover(newest.videoId),
            seconds: top.value,
            plays: records.filter(\.isPlay).count
        )
    }

    private static func topChannels(_ watched: [Watch]) -> [RecapStats.Channel] {
        let named = watched.filter { $0.kind != .short && !($0.channel ?? "").isEmpty }
        let channels = Dictionary(grouping: named) { $0.channel ?? "" }.map { name, records in
            RecapStats.Channel(
                name: name,
                avatar: records.last { $0.avatar != nil }?.avatar,
                seconds: records.reduce(0) { $0 + $1.seconds },
                plays: records.filter(\.isPlay).count
            )
        }
        return Array(channels.sorted { ($1.seconds, $0.name) < ($0.seconds, $1.name) }.prefix(5))
    }

    private static func youTubeCover(_ videoId: String) -> String? {
        guard !Twitch.isTwitch(videoId), !videoId.hasPrefix(DownloadStore.localPrefix) else { return nil }
        return "https://i.ytimg.com/vi/\(videoId)/hqdefault.jpg"
    }

    #if DEBUG
    static func selfCheck() {
        let day = 86_400
        func watch(
            _ day: Int, hour: Int = 20, id: String = "a", channel: String = "A", minutes: Int = 10,
            kind: Watch.Kind = .video, speed: Bool = false, isPlay: Bool = true
        ) -> Watch {
            Watch(
                start: (day * 86_400 + hour * 3600 - 7200) * 1000, zone: 7200, videoId: id, title: id, channel: channel,
                kind: kind, seconds: minutes * 60, changedSpeed: speed, isPlay: isPlay
            )
        }
        func earned(_ watches: [Watch]) -> Set<RecapBadge.Kind> {
            Set(BadgeTally.badges(of: watches).filter(\.isEarned).map(\.kind))
        }
        // 20,000 days after 1970 is a Friday. Two hours ahead of GMT, these start before midnight there.
        assert(earned((0..<2).map { watch(20_000 + $0, hour: 0, minutes: 60) }).contains(.nightOwl))
        assert(earned([watch(20_000, hour: 0, minutes: 119)]).isDisjoint(with: [.nightOwl]))
        assert(earned((0..<7).map { watch(20_000 + $0, id: "\($0)") }).contains(.streak))
        assert(!earned([0, 1, 2, 3, 5, 6, 7].map { watch(20_000 + $0, id: "\($0)") }).contains(.streak))
        assert(earned((0..<3).map { watch(20_000, hour: 8 + $0) }) == [.onRepeat])
        assert(earned((0..<3).map { watch(20_000, hour: 8 + $0, isPlay: $0 == 0) }).isEmpty)
        // Shorts earn days and time, not videos or channels.
        assert(earned((0..<20).map { watch(20_000, id: "\($0)", channel: "\($0)", minutes: 1, kind: .short) }).isEmpty)
        assert(earned((0..<15).map { watch(20_000, id: "\($0)", channel: "\($0)", minutes: 1) }) == [.firstSteps, .varietyPack])
        assert(earned([watch(20_000, minutes: 60, kind: .live, speed: true)]) == [.livePup, .timeBender])
        // A share that drops later doesn't take its badge away, and keeps the day it was earned.
        let owl = BadgeTally.badges(of: [watch(20_000, hour: 1, minutes: 130)] + (1..<9).map { watch(20_000 + $0 * 2, minutes: 170, kind: .short) })[0]
        assert(owl.kind == .nightOwl && owl.earnedOn == Date(timeIntervalSince1970: Double(20_000 * day + 3600)))

        let period = DateInterval(start: Date(timeIntervalSince1970: Double(20_000 * day)), duration: Double(30 * day))
        let log = [watch(19_999, minutes: 99), watch(20_000, minutes: 20), watch(20_029, id: "b", channel: "B", minutes: 30), watch(20_030, minutes: 99)]
        let account = [watch(20_001, minutes: 50), watch(20_001, id: "c", channel: "C", minutes: 5)]
        let stats = stats(log: log, account: account, period: period)
        assert(stats.totalMinutes == 55 && stats.weeklyMinutes == [25, 0, 0, 30])
        assert(stats.topVideo?.title == "b" && stats.topChannels.map(\.name) == ["B", "A", "C"])
        AccountHistory.selfCheck()
    }
    #endif
}

/// The account's YouTube history, which also has what was played in other apps. YouTube only says the day and how far each
/// video got, so these count towards a recap but not towards badges. It's read again for each recap and never saved.
@MainActor
enum AccountHistory {
    private struct Saved {
        let storage: String
        let start: Date
        let loaded: Date
        let watches: [Watch]
    }

    private static var saved: Saved?
    private static let lifetime: TimeInterval = 15 * 60
    // ponytail: a busy month can have more pages than this, so its first days can be missing.
    private static let maxPages = 8
    private static let timeLimit = Duration.seconds(10)

    /// Empty when YouTube doesn't answer. After the time limit, it's what has arrived.
    static func watches(since start: Date) async -> [Watch] {
        let storage = ProfileStorage.active
        if let saved, saved.storage == storage, saved.start <= start, Date.now.timeIntervalSince(saved.loaded) < lifetime {
            return saved.watches
        }
        guard SearchSettings.recordsWatching, !Connectivity.shared.isOffline else { return [] }
        let loading = Task { await load(since: start) }
        let timer = Task {
            try? await Task.sleep(for: timeLimit)
            if !Task.isCancelled { loading.cancel() }
        }
        let loaded = await loading.value
        timer.cancel()
        // Another account's history must not go into this one's recap.
        guard let loaded, ProfileStorage.active == storage else { return [] }
        saved = Saved(storage: storage, start: start, loaded: .now, watches: loaded)
        return loaded
    }

    /// Nil if YouTube didn't answer, so the next recap asks again.
    private static func load(since start: Date) async -> [Watch]? {
        let today = Recap.calendar.startOfDay(for: Recap.now)
        var found: [Watch] = []
        var seen = Set<String>()
        var body: [String: Any] = ["browseId": YouTubeFeeds.history]
        for page in 0..<maxPages {
            // In English, so the days can be read in any language.
            guard let json = try? await YouTubeAPI.post("browse", body: body, language: "en") else {
                if page == 0 { return nil }
                break
            }
            let (watched, next) = await offMain { (watches(in: json, today: today), FeedParser.continuation(in: json)) }
            // A video that's there twice has the same progress both times.
            found += watched.filter { seen.insert($0.videoId).inserted }
            guard let next, let oldest = watched.map(\.wallClock).min(), oldest >= start else { break }
            body = ["continuation": next]
        }
        FileLog.shared.append("recap", "INFO", "YouTube history: \(found.count) videos")
        return found
    }

    /// Each section of the page is one day.
    nonisolated private static func watches(in json: [String: Any], today: Date) -> [Watch] {
        var sections: [[String: Any]] = []
        collect(json, into: &sections)
        return sections.flatMap { section -> [Watch] in
            guard let title = JSON.text(JSON.first("title", in: section["header"])), let day = day(title, today: today) else { return [] }
            return FeedParser.items(in: ["contents": section["contents"] ?? []]).compactMap { watch($0, on: day) }
        }
    }

    nonisolated private static func collect(_ node: Any, into sections: inout [[String: Any]]) {
        if let array = node as? [Any] {
            array.forEach { collect($0, into: &sections) }
        } else if let dict = node as? [String: Any] {
            if let section = dict["itemSectionRenderer"] as? [String: Any] { sections.append(section) }
            dict.values.forEach { collect($0, into: &sections) }
        }
    }

    /// Nil for a Short, and for a video that was only opened.
    nonisolated private static func watch(_ item: FeedItem, on day: Date) -> Watch? {
        guard case .video(let video, let extras) = item, !video.isShort, !video.isLive,
              let length = video.durationSeconds, let progress = extras.progress else { return nil }
        let seconds = Int(Double(length) * progress)
        guard seconds >= min(30, length / 2), seconds > 0 else { return nil }
        // The hour isn't known, and noon stays inside the day.
        return Watch(
            start: WatchLog.milliseconds(day) + 12 * 3600 * 1000, zone: 0, videoId: video.videoId, title: video.title,
            channel: video.channelTitle, avatar: video.channelAvatarURL, kind: .video, seconds: seconds
        )
    }

    /// Reads "Today", "Yesterday", "Monday", "Nov 3" and "Nov 3, 2025".
    nonisolated static func day(_ title: String, today: Date) -> Date? {
        let calendar = Recap.calendar
        func daysAgo(_ days: Int) -> Date? { calendar.date(byAdding: .day, value: -days, to: today) }
        if title == "Today" { return today }
        if title == "Yesterday" { return daysAgo(1) }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .gmt
        if let weekday = formatter.weekdaySymbols.firstIndex(of: title) {
            let back = (calendar.component(.weekday, from: today) - 1 - weekday + 7) % 7
            return daysAgo(back == 0 ? 7 : back)
        }
        formatter.dateFormat = "MMM d, yyyy"
        if let date = formatter.date(from: title) { return date }
        // Without a year, it's the last time that day came round.
        let year = calendar.component(.year, from: today)
        return [year, year - 1]
            .compactMap { formatter.date(from: "\(title), \($0)") }
            .first { $0 <= today }
    }

    #if DEBUG
    nonisolated static func selfCheck() {
        // A Thursday: 3 October 2024.
        let today = Date(timeIntervalSince1970: 19_999 * 86_400)
        func back(_ title: String) -> Double? { day(title, today: today).map { today.timeIntervalSince($0) / 86_400 } }
        assert(back("Today") == 0 && back("Yesterday") == 1)
        assert(back("Monday") == 3 && back("Thursday") == 7)
        assert(back("Oct 1") == 2 && back("Oct 4") == 365 && back("Oct 3, 2023") == 366)
        assert(back("Watch history") == nil)

        let header: [String: Any] = ["itemSectionHeaderRenderer": ["title": ["runs": [["text": "Yesterday"]]]]]
        var sections: [[String: Any]] = []
        collect(["contents": [["itemSectionRenderer": ["header": header, "contents": [Any]()]]]], into: &sections)
        assert(sections.count == 1 && JSON.text(JSON.first("title", in: sections[0]["header"])) == "Yesterday")
    }
    #endif
}
