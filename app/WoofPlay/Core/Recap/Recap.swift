import Foundation
import Observation
import SwiftyTube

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
        let storage = ProfileStorage.active
        await AccountHistory.shared.wait(for: period.start)
        guard let log = await log(in: storage) else { return nil }
        let account = await WatchLog.shared.account(in: storage).page.watches
        return await offMain { stats(log: log, account: account, period: period) }
    }

    /// Every badge as of now, from what's saved so far.
    static func badges() async -> [RecapBadge]? {
        let storage = ProfileStorage.active
        guard let log = await log(in: storage) else { return nil }
        let account = await WatchLog.shared.account(in: storage).page.watches
        return await offMain { BadgeTally.badges(of: combined(log: log, account: account)) }
    }

    /// How many seconds each video was watched, by its ID, from the same history as the recaps.
    static func watchTimes() async -> [String: Int] {
        let storage = ProfileStorage.active
        let log = await log(in: storage) ?? []
        let account = await WatchLog.shared.account(in: storage).page.watches
        return await offMain {
            combined(log: log, account: account).reduce(into: [:]) { times, watch in
                times[watch.videoId, default: 0] += watch.seconds
            }
        }
    }

    static func hasHistory(in period: DateInterval) async -> Bool {
        if await hasSaved(in: period) { return true }
        await AccountHistory.shared.wait(for: period.start)
        return await hasSaved(in: period)
    }

    private static func hasSaved(in period: DateInterval) async -> Bool {
        let storage = ProfileStorage.active
        let log = await log(in: storage) ?? []
        let account = await WatchLog.shared.account(in: storage).page.watches
        return log.contains { isInside(period, $0) } || account.contains { isInside(period, $0) }
    }

    /// The log and YouTube's history in one list, oldest first.
    static func combined(log: [Watch], account: [Watch]) -> [Watch] {
        // YouTube's history has this app's videos too, sometimes a day off around midnight. Those only show the day was
        // a watched one. They're kept, because leaving one out could break a run of days.
        let known = Set(log.flatMap { watch in (-1...1).map { "\(watch.day + $0)-\(watch.videoId)" } })
        var timed = Set<String>()
        var watches = log
        for var watch in account.sorted(by: { $0.start < $1.start }) {
            watch.hasHour = false
            if known.contains("\(watch.day)-\(watch.videoId)") {
                watch.seconds = 0
                watch.isPlay = false
            } else if !timed.insert(watch.videoId).inserted {
                // A video that's there on several days shows the same progress on all of them.
                watch.seconds = 0
            }
            watches.append(watch)
        }
        return watches.sorted { ($0.wallClock, $0.videoId) < ($1.wallClock, $1.videoId) }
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
        let watched = combined(log: log, account: account.filter { isInside(period, $0) })
            .filter { isInside(period, $0) && ($0.seconds > 0 || $0.isPlay) }

        let length = calendar.dateComponents([.day], from: period.start, to: period.end).day ?? 0
        var weekly = Array(repeating: 0, count: max(1, length / 7))
        for watch in watched {
            let day = calendar.dateComponents([.day], from: period.start, to: watch.wallClock).day ?? 0
            weekly[min(max(0, day / 7), weekly.count - 1)] += watch.seconds
        }

        let badges = BadgeTally.badges(of: combined(
            log: log.filter { $0.wallClock < period.end },
            account: account.filter { $0.wallClock < period.end }
        ))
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
            kind: Watch.Kind = .video, speed: Bool = false, isPlay: Bool = true, zone: Int = 7200
        ) -> Watch {
            Watch(
                start: (day * 86_400 + hour * 3600 - zone) * 1000, zone: zone, videoId: id, title: id, channel: channel,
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
        // Halloween, a Friday the 13th and New Year's Day, with more than a week between them.
        assert(earned([20_027, 20_070, 20_089].map { watch($0) }) == [.spookyPup, .blackCat, .newYearPup, .boomerang])
        assert(earned((0..<5).map { watch(20_000 + $0 * 2) }) == [.comfortVideo])
        assert(earned([watch(20_000), watch(20_180)]) == [.boomerang, .throwback])
        assert(earned([watch(20_000, minutes: 45), watch(20_000, hour: 21, minutes: 45, isPlay: false)]) == [.movieNight])
        assert(earned((0..<24).map { watch(20_000, hour: $0, id: "\($0)", minutes: 1) }).isSuperset(of: [.aroundTheClock, .fullBowl]))
        assert(earned((0..<30).map { watch(20_000 + $0, id: "\($0)", minutes: 30) }).isSuperset(of: [.goodHabit, .bestBuddy]))
        // The clocks changing isn't a trip.
        assert(earned([watch(20_000), watch(20_001, zone: 3600)]).isEmpty)
        assert(earned([watch(20_000), watch(20_001, zone: -3600)]) == [.jetSetter])
        let pack = (0..<100).map { watch(20_000 + $0 / 20, id: "\($0)", channel: "\($0 % 10)", minutes: 1) }
        assert(earned(pack).contains(.packLeader) && !earned(Array(pack.dropLast())).contains(.packLeader))
        assert(earned([watch(20_000, id: Twitch.videoIdPrefix + "a", minutes: 300, kind: .live)]).contains(.playerTwo))
        // A share that drops later doesn't take its badge away, and keeps the day it was earned.
        let owl = BadgeTally.badges(of: [watch(20_000, hour: 1, minutes: 130)] + (1..<9).map { watch(20_000 + $0 * 2, minutes: 170, kind: .short) })[0]
        assert(owl.kind == .nightOwl && owl.earnedOn == Date(timeIntervalSince1970: Double(20_000 * day + 3600)))

        // YouTube's history counts for badges that need no hour. This starts on a Friday.
        let history = combined(log: [], account: (0..<10).map { watch(20_000 + $0, hour: 0, id: "\($0)", minutes: 60) })
        assert(Set(BadgeTally.badges(of: history).filter(\.isEarned).map(\.kind)) == [.firstSteps, .streak, .weekendWarrior])
        // A video there on two days is played twice, but its time counts once.
        let repeated = combined(log: [], account: [watch(20_003), watch(20_000)])
        assert(repeated.map(\.day) == [20_000, 20_003] && repeated.map(\.seconds) == [600, 0] && repeated.allSatisfy(\.isPlay))
        // What was watched in this app counts once too, but its day stays.
        let both = combined(log: [watch(20_000)], account: [watch(20_001)])
        assert(both.map(\.seconds) == [600, 0] && both.map(\.isPlay) == [true, false])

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

/// Reads the account's YouTube history, which also has what was played in other apps, and saves it next to the watch log.
/// The first reading goes back as far as it can. Later ones stop at the days already saved.
/// YouTube gives the day and how far each video got, so there are no hours, and the time is an estimate.
@MainActor @Observable
final class AccountHistory {
    static let shared = AccountHistory()

    private struct Page {
        var watches: [Watch] = []
        /// The oldest day so far. Nil if no day could be read.
        var day: Date?
        var next: String?
    }

    /// Goes up when a reading adds something.
    private(set) var changes = 0
    private(set) var isReading = false
    /// Who Google says is signed in. During a sign-in, the open storage can still be the previous account's.
    @ObservationIgnored var accountId: String?
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var storage = ""
    @ObservationIgnored private var finished: Date?
    /// Every day after this one is saved.
    @ObservationIgnored private var reached: Date?

    private static let lifetime: TimeInterval = 15 * 60
    private static let longestWait: TimeInterval = 10
    // ponytail: videos on older pages are never read. Keep the last page's token to go further back.
    private static let maxPages = 200
    private static let pause = Duration.milliseconds(300)
    /// Each save writes the whole file. The first pages are saved one by one, because a recap can be waiting for them.
    private static let pagesPerSave = 10

    /// In English, so the days can be read in any language, and in this time zone, so they start when the phone's days do.
    private static var requestContext: [String: Any] {
        ["hl": "en", "timeZone": TimeZone.current.identifier, "utcOffsetMinutes": TimeZone.current.secondsFromGMT() / 60]
    }

    /// Does nothing while it's reading, or soon after it finished.
    func start() {
        let active = ProfileStorage.active
        guard SearchSettings.recordsWatching, !Connectivity.shared.isOffline, isOpen(active) else { return }
        if storage == active {
            if task != nil { return }
            if let finished, Date.now.timeIntervalSince(finished) < Self.lifetime { return }
        }
        task?.cancel()
        storage = active
        finished = nil
        reached = nil
        isReading = true
        task = Task {
            let isComplete = await read(active)
            // Another account's reading took over.
            guard !Task.isCancelled else { return }
            finished = isComplete ? Date.now : nil
            isReading = false
            task = nil
        }
    }

    /// Starts reading, and gives it a moment to get back past `day`.
    func wait(for day: Date) async {
        start()
        let deadline = Date.now.addingTimeInterval(Self.longestWait)
        while isReading, Date.now < deadline, !Task.isCancelled {
            if let reached, reached < day { return }
            try? await Task.sleep(for: .milliseconds(200))
        }
    }

    /// Whether the signed-in account owns the open storage. Otherwise, its history would be saved as someone else's.
    private func isOpen(_ storage: String) -> Bool {
        guard let accountId, ProfileStorage.active == storage else { return false }
        return ProfileStorage.owner(of: storage) == accountId
    }

    /// Returns whether nothing is missing. If it stops early, what it read is kept, and the next one starts from the top.
    private func read(_ storage: String) async -> Bool {
        let today = Recap.calendar.startOfDay(for: Recap.now)
        guard let known = await knownUntil(in: storage) else { return false }

        var body: [String: Any] = ["browseId": YouTubeFeeds.history]
        var day: Date?
        var unsaved: [Watch] = []
        var total = 0
        var isComplete = false
        for number in 1...Self.maxPages {
            await wait(beforePage: number)
            guard let json = await historyPage(body, in: storage) else { break }
            let previous = day
            let page = await offMain { Self.page(in: json, after: previous, today: today) }
            guard let oldest = page.day else { break }
            day = oldest
            unsaved += page.watches
            total += page.watches.count
            guard let next = Self.continuation(page.next, oldest: oldest, known: known, page: number) else {
                isComplete = true
                break
            }
            body = ["continuation": next]
            guard await saveMidway(&unsaved, page: number, reached: oldest, in: storage) else { return false }
        }
        let isSaved = await saveRest(unsaved, isComplete: isComplete, today: today, in: storage)
        logRead(total: total, readAny: day != nil, isComplete: isComplete)
        return isComplete && isSaved
    }

    /// Saves what's left. A complete read also records today as the day the history was read in full.
    private func saveRest(_ unsaved: [Watch], isComplete: Bool, today: Date, in storage: String) async -> Bool {
        await save(unsaved, completeOn: isComplete ? WatchLog.milliseconds(today) : nil, in: storage)
    }

    /// The next page's token, or nil once the history reaches what's already saved, or the last page allowed.
    private static func continuation(_ next: String?, oldest: Date, known: Int, page number: Int) -> String? {
        guard WatchLog.milliseconds(oldest) >= known, number < maxPages else { return nil }
        return next
    }

    /// Every page after the first waits a moment, to ask YouTube slowly.
    private func wait(beforePage page: Int) async {
        guard page > 1 else { return }
        try? await Task.sleep(for: Self.pause)
    }

    /// Saves what was read so far, on the pages `savesAfter` picks. False when saving failed.
    private func saveMidway(_ unsaved: inout [Watch], page number: Int, reached oldest: Date, in storage: String) async -> Bool {
        guard Self.savesAfter(page: number, every: Self.pagesPerSave) else { return true }
        guard await save(unsaved, completeOn: nil, in: storage) else { return false }
        unsaved = []
        if !Task.isCancelled { reached = oldest }
        return true
    }

    private func logRead(total: Int, readAny: Bool, isComplete: Bool) {
        FileLog.shared.append("recap", "INFO", "YouTube history: \(total) videos, \(Self.outcome(readAny: readAny, isComplete: isComplete))")
    }

    /// Each of the first `every` pages, then every `every` pages.
    nonisolated static func savesAfter(page number: Int, every: Int) -> Bool {
        number <= every || number.isMultiple(of: every)
    }

    nonisolated static func outcome(readAny: Bool, isComplete: Bool) -> String {
        !readAny ? "no days could be read" : isComplete ? "complete" : "stopped early"
    }

    /// The day from which the history is already known. Nil when the saved history couldn't be read.
    private func knownUntil(in storage: String) async -> Int? {
        do {
            // Days before a deletion aren't kept, so they aren't read either.
            let cleared = try await WatchLog.shared.page(WatchLog.clearedWeek, in: storage).clearedAt
            let completeOn = await WatchLog.shared.account(in: storage).completeOn ?? 0
            return max(cleared, completeOn)
        } catch {
            FileLog.shared.append("recap", "ERROR", "YouTube history wasn't read: \(error.localizedDescription)")
            return nil
        }
    }

    private func historyPage(_ body: [String: Any], in storage: String) async -> [String: Any]? {
        // Checked again after the answer, because the account can change while waiting for it.
        guard !Task.isCancelled, isOpen(storage),
              let json = try? await YouTubeAPI.post("browse", body: body, context: Self.requestContext),
              !Task.isCancelled, isOpen(storage),
              // An expired sign-in gets a guest's empty page, which would look like the end.
              JSON.first("loggedOut", in: json["responseContext"]) as? Bool != true else { return nil }
        return json
    }

    private func save(_ watches: [Watch], completeOn: Int?, in storage: String) async -> Bool {
        do {
            if try await WatchLog.shared.saveAccount(watches, completeOn: completeOn, in: storage) { changes += 1 }
            return true
        } catch {
            FileLog.shared.append("recap", "ERROR", "YouTube history wasn't saved: \(error.localizedDescription)")
            return false
        }
    }

    /// Each section of the page is one day. One without a heading carries on with the day before it, such as after a page ends.
    nonisolated private static func page(in json: [String: Any], after previous: Date?, today: Date) -> Page {
        var sections: [[String: Any]] = []
        collect(json, into: &sections)
        var page = Page(day: previous, next: FeedParser.continuation(in: json))
        for section in sections {
            if let title = JSON.text(JSON.first("title", in: section["header"])) {
                guard let found = Self.day(title, today: today) else { continue }
                page.day = found
            }
            guard let day = page.day else { continue }
            let items = FeedParser.items(in: ["contents": section["contents"] ?? [Any]()])
            page.watches += items.compactMap { watch($0, on: day) }
        }
        return page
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
        // The start of the day, because the hour isn't known. Every reading gives the same video the same record.
        return Watch(
            start: WatchLog.milliseconds(day), zone: 0, videoId: video.videoId, title: video.title,
            channel: video.channelTitle, avatar: video.channelAvatarURL, kind: .video, seconds: seconds
        )
    }

    /// Reads "Today", "Yesterday", "Monday", "Nov 3" and "Nov 3, 2025", also with the day first.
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
        // Without a year, it's the last time that day came round.
        let year = calendar.component(.year, from: today)
        for (format, separator) in [("MMM d, yyyy", ", "), ("d MMM yyyy", " ")] {
            formatter.dateFormat = format
            let titles = [title, "\(title)\(separator)\(year)", "\(title)\(separator)\(year - 1)"]
            if let date = titles.compactMap({ formatter.date(from: $0) }).first(where: { $0 <= today }) { return date }
        }
        return nil
    }

    #if DEBUG
    nonisolated static func selfCheck() {
        // A Thursday: 3 October 2024.
        let today = Date(timeIntervalSince1970: 19_999 * 86_400)
        checkDayTitles(today: today)
        checkPages(today: today)
        checkSaving()
    }

    nonisolated private static func checkDayTitles(today: Date) {
        func back(_ title: String) -> Double? { day(title, today: today).map { today.timeIntervalSince($0) / 86_400 } }
        assert(back("Today") == 0 && back("Yesterday") == 1)
        assert(back("Monday") == 3 && back("Thursday") == 7)
        assert(back("Oct 1") == 2 && back("Oct 4") == 365 && back("Oct 3, 2023") == 366)
        assert(back("1 Oct") == 2 && back("3 Oct 2023") == 366)
        assert(back("Watch history") == nil)
    }

    nonisolated private static func checkPages(today: Date) {
        let header: [String: Any] = ["itemSectionHeaderRenderer": ["title": ["runs": [["text": "Yesterday"]]]]]
        var sections: [[String: Any]] = []
        collect(["contents": [["itemSectionRenderer": ["header": header, "contents": [Any]()]]]], into: &sections)
        assert(sections.count == 1 && JSON.text(JSON.first("title", in: sections[0]["header"])) == "Yesterday")
        let headed = page(in: ["itemSectionRenderer": ["header": header]], after: nil, today: today)
        let unheaded = page(in: ["itemSectionRenderer": [String: Any]()], after: headed.day, today: today)
        assert(headed.day == today.addingTimeInterval(-86_400) && unheaded.day == headed.day)
    }

    nonisolated private static func checkSaving() {
        assert((1...10).allSatisfy { savesAfter(page: $0, every: 10) })
        assert(!savesAfter(page: 11, every: 10) && savesAfter(page: 20, every: 10))
        assert(outcome(readAny: false, isComplete: false) == "no days could be read")
        assert(outcome(readAny: true, isComplete: true) == "complete")
        assert(outcome(readAny: true, isComplete: false) == "stopped early")
    }
    #endif
}
