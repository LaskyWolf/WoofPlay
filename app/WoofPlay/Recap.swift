import Foundation
import Observation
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
        case primeTime, aroundTheClock, jetSetter, mondayMood, blackCat, spookyPup, newYearPup, allSeasons, diamondPaw
        case dogYear, boomerang, goodHabit, highFive, topDog, summit, movieNight, fullBowl, shortAndSweet
        case globetrotter, bestBuddy, packLeader, comfortVideo, throwback, streamHopper, playerTwo, rocketPup, homeMovies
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
        case .primeTime: "Prime Time"
        case .aroundTheClock: "Around the Clock"
        case .jetSetter: "Jet Setter"
        case .mondayMood: "Monday Mood"
        case .blackCat: "Black Cat"
        case .spookyPup: "Spooky Pup"
        case .newYearPup: "New Year Pup"
        case .allSeasons: "All Seasons"
        case .diamondPaw: "Diamond Paw"
        case .dogYear: "Dog Year"
        case .boomerang: "Boomerang"
        case .goodHabit: "Good Habit"
        case .highFive: "High Five"
        case .topDog: "Top Dog"
        case .summit: "Summit"
        case .movieNight: "Movie Night"
        case .fullBowl: "Full Bowl"
        case .shortAndSweet: "Short and Sweet"
        case .globetrotter: "Globetrotter"
        case .bestBuddy: "Best Buddy"
        case .packLeader: "Pack Leader"
        case .comfortVideo: "Comfort Video"
        case .throwback: "Throwback"
        case .streamHopper: "Stream Hopper"
        case .playerTwo: "Player Two"
        case .rocketPup: "Rocket Pup"
        case .homeMovies: "Home Movies"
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
            case .primeTime: "\(percent)% of your watching between 8 pm and midnight"
            default: "\(percent)% of your watching on weekends"
            }
        case .count(let goal, _):
            return switch self {
            case .loyalPup: "Watched one video \(goal) times"
            case .streak, .ironPaw, .diamondPaw: "Watched \(goal) days in a row"
            case .explorer, .globetrotter: "Watched \(goal) different channels"
            case .streamSage: "Watched \(goal) hours of live streams"
            case .timeBender: "Watched a video at a speed other than 1×"
            case .firstSteps: "Watched your first \(goal) videos"
            case .thousandClub, .highFive, .topDog: "Watched \(goal.formatted()) videos"
            case .hundredHours, .summit: "Watched for \(goal) hours"
            case .marathon: "Watched for \(goal / 60) hours in a single day"
            case .insomniac: "Watched between 3 and 5 am on \(goal) nights"
            case .oldFriend, .dogYear: "Watched on \(goal) different days"
            case .onRepeat: "Watched one video \(goal) times in a single day"
            case .superfan: "Watched \(goal) videos from one channel"
            case .deepDiver: "Watched \(goal) different videos from one channel"
            case .collector: "Watched \(goal) different videos"
            case .varietyPack: "Watched \(goal) different channels in a single day"
            case .livePup: "Watched your first hour of live streams"
            case .aroundTheClock: "Watched at every hour of the day"
            case .jetSetter: "Watched in time zones at least \(goal) hours apart"
            case .mondayMood: "Watched on \(goal) Mondays"
            case .blackCat: "Watched on a Friday the 13th"
            case .spookyPup: "Watched on Halloween"
            case .newYearPup: "Watched on New Year’s Day"
            case .allSeasons: "Watched in all \(goal) months of the year"
            case .boomerang: "Came back after \(goal) days away"
            case .goodHabit: "Watched for \(BadgeTally.habitMinutes) minutes on \(goal) different days"
            case .movieNight: "Watched one video for \(goal) minutes in a single day"
            case .fullBowl: "Watched \(goal) different videos in a single day"
            case .shortAndSweet: "Watched Shorts on \(goal) different days"
            case .bestBuddy: "Watched one channel on \(goal) different days"
            case .packLeader: "Watched \(BadgeTally.packVideos) videos from each of \(goal) channels"
            case .comfortVideo: "Watched one video on \(goal) different days"
            case .throwback: "Watched a video again after \(goal) days"
            case .streamHopper: "Watched live streams from \(goal) different channels"
            case .playerTwo: "Watched Twitch for \(goal) hours"
            case .rocketPup: "Watched \(goal) different videos at a speed other than 1×"
            case .homeMovies: "Watched \(goal) of your own files"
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

    /// What's read from YouTube's history has no hours, time zones, speeds, live streams, Shorts or repeats in one day,
    /// and Twitch and your own files aren't in it, so these only count WoofPlay.
    var onlyCountsWoofPlay: Bool {
        switch self {
        case .nightOwl, .earlyBird, .lunchBreak, .insomniac, .timeBender, .onRepeat, .streamSage, .livePup,
             .primeTime, .aroundTheClock, .jetSetter, .shortAndSweet, .streamHopper, .playerTwo, .rocketPup, .homeMovies: true
        default: false
        }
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
        case .primeTime: .share(0.4, "in the evening")
        case .aroundTheClock: .count(24, "hours")
        case .jetSetter: .count(3, "h apart")
        case .mondayMood: .count(10, "Mondays")
        case .blackCat, .spookyPup, .newYearPup: .count(1, "day")
        case .allSeasons: .count(12, "months")
        case .diamondPaw: .count(100, "days")
        case .dogYear: .count(365, "days")
        case .boomerang: .count(7, "days away")
        case .goodHabit: .count(30, "days")
        case .highFive: .count(100, "videos")
        case .topDog: .count(5000, "videos")
        case .summit: .count(500, "h")
        case .movieNight: .count(90, "min in a day")
        case .fullBowl: .count(20, "videos in a day")
        case .shortAndSweet: .count(7, "days")
        case .globetrotter: .count(200, "channels")
        case .bestBuddy: .count(30, "days")
        case .packLeader: .count(10, "channels")
        case .comfortVideo: .count(5, "days")
        case .throwback: .count(180, "days")
        case .streamHopper: .count(10, "channels")
        case .playerTwo: .count(5, "h")
        case .rocketPup: .count(25, "videos")
        case .homeMovies: .count(5, "files")
        }
    }
}

/// Adds up `Recap.combined` one record at a time, oldest first, so each badge gets the day it was earned.
struct BadgeTally {
    /// Shares need this much watching first, so a single late video can't make a Night Owl.
    private static let shareMinutes = 120
    /// Watching this much makes a day count for Good Habit.
    static let habitMinutes = 30
    /// Watching this many of its videos makes a channel count for Pack Leader.
    static let packVideos = 10
    /// The special days are on this calendar, whichever one the phone uses.
    private static let gregorian: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        return calendar
    }()

    private var earned: [RecapBadge.Kind: Date] = [:]
    private var seconds = 0
    private var secondsWithHour = 0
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
    private var hours = Set<Int>()
    private var zones = Set<Int>()
    private var months = Set<Int>()
    private var mondays = 0
    private var habitDays = 0
    private var shortDays = Set<Int>()
    private var channelDays: [String: Int] = [:]
    private var packChannels = 0
    private var videoDays: [String: Int] = [:]
    private var lastPlayed: [String: Int] = [:]
    private var liveChannels = Set<String>()
    private var twitchSeconds = 0
    private var fastVideos = Set<String>()
    private var ownFiles = Set<String>()

    // The day being added up.
    private var day: Int?
    private var daySeconds = 0
    private var dayVideoSeconds: [String: Int] = [:]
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
        startDay(watch.day, date)

        seconds += watch.seconds
        let habit = Self.habitMinutes * 60
        if daySeconds < habit, daySeconds + watch.seconds >= habit { habitDays += 1 }
        daySeconds += watch.seconds
        raise(.marathon, to: daySeconds / 60)
        if watch.hasHour { addHour(Recap.calendar.component(.hour, from: date), of: watch) }
        if watch.hasHour, zones.insert(watch.zone).inserted {
            raise(.jetSetter, to: ((zones.max() ?? 0) - (zones.min() ?? 0)) / 3600)
        }
        if Recap.calendar.isDateInWeekend(date) { shareSeconds[.weekendWarrior, default: 0] += watch.seconds }
        if watch.kind == .live { liveSeconds += watch.seconds }
        if watch.kind == .short { shortDays.insert(watch.day) }
        if watch.kind == .video {
            dayVideoSeconds[watch.videoId, default: 0] += watch.seconds
            raise(.movieNight, to: (dayVideoSeconds[watch.videoId] ?? 0) / 60)
            if watch.changedSpeed { fastVideos.insert(watch.videoId) }
        }
        if Twitch.isTwitch(watch.videoId) { twitchSeconds += watch.seconds }
        if watch.changedSpeed { changedSpeed += 1 }
        if watch.isPlay, watch.kind != .short { addPlay(watch) }

        for kind in RecapBadge.Kind.allCases where earned[kind] == nil && isMet(kind) { earned[kind] = date }
    }

    private mutating func addHour(_ hour: Int, of watch: Watch) {
        secondsWithHour += watch.seconds
        hours.insert(hour)
        if hour < 5 { shareSeconds[.nightOwl, default: 0] += watch.seconds }
        if (5..<9).contains(hour) { shareSeconds[.earlyBird, default: 0] += watch.seconds }
        if (12..<14).contains(hour) { shareSeconds[.lunchBreak, default: 0] += watch.seconds }
        if hour >= 20 { shareSeconds[.primeTime, default: 0] += watch.seconds }
        if (3..<5).contains(hour) { lateNights.insert(watch.day) }
    }

    private mutating func addPlay(_ watch: Watch) {
        plays += 1
        // A channel's live stream keeps one ID for good on Twitch, so it isn't a video watched again.
        if watch.kind == .video {
            videoPlays[watch.videoId, default: 0] += 1
            dayVideos[watch.videoId, default: 0] += 1
            raise(.loyalPup, to: videoPlays[watch.videoId] ?? 0)
            raise(.onRepeat, to: dayVideos[watch.videoId] ?? 0)
            raise(.fullBowl, to: dayVideos.count)
            if dayVideos[watch.videoId] == 1 { videoDays[watch.videoId, default: 0] += 1 }
            raise(.comfortVideo, to: videoDays[watch.videoId] ?? 0)
            if let last = lastPlayed[watch.videoId] { raise(.throwback, to: watch.day - last) }
            lastPlayed[watch.videoId] = watch.day
            if watch.videoId.hasPrefix(DownloadStore.localPrefix) { ownFiles.insert(watch.videoId) }
        }
        guard let channel = watch.channel, !channel.isEmpty else { return }
        channelPlays[channel, default: 0] += 1
        dayChannels[channel, default: 0] += 1
        if channelPlays[channel] == Self.packVideos { packChannels += 1 }
        if dayChannels[channel] == 1 { channelDays[channel, default: 0] += 1 }
        raise(.bestBuddy, to: channelDays[channel] ?? 0)
        if watch.kind == .live { liveChannels.insert(channel) }
        raise(.superfan, to: channelPlays[channel] ?? 0)
        raise(.bingeWatcher, to: dayChannels[channel] ?? 0)
        raise(.varietyPack, to: dayChannels.count)
        guard watch.kind == .video else { return }
        channelVideos[channel, default: []].insert(watch.videoId)
        raise(.deepDiver, to: channelVideos[channel]?.count ?? 0)
    }

    private mutating func startDay(_ today: Int, _ date: Date) {
        guard today != day else { return }
        if let day { raise(.boomerang, to: today - day - 1) }
        addDate(date)
        run = day == today - 1 ? run + 1 : 1
        day = today
        days += 1
        raise(.streak, to: run)
        daySeconds = 0
        dayVideoSeconds = [:]
        dayVideos = [:]
        dayChannels = [:]
    }

    private mutating func addDate(_ date: Date) {
        let month = Self.gregorian.component(.month, from: date)
        let monthDay = Self.gregorian.component(.day, from: date)
        // 1 is Sunday.
        let weekday = Self.gregorian.component(.weekday, from: date)
        months.insert(month)
        if weekday == 2 { mondays += 1 }
        if weekday == 6, monthDay == 13 { raise(.blackCat, to: 1) }
        if month == 10, monthDay == 31 { raise(.spookyPup, to: 1) }
        if month == 1, monthDay == 1 { raise(.newYearPup, to: 1) }
    }

    private mutating func raise(_ kind: RecapBadge.Kind, to value: Int) {
        best[kind] = max(best[kind] ?? 0, value)
    }

    private func count(_ kind: RecapBadge.Kind) -> Int {
        switch kind {
        case .ironPaw, .diamondPaw: best[.streak] ?? 0
        case .explorer, .globetrotter: channelPlays.count
        case .streamSage: liveSeconds / 3600
        case .livePup: liveSeconds / 60
        case .timeBender: changedSpeed
        case .firstSteps, .highFive, .thousandClub, .topDog: plays
        case .hundredHours, .summit: seconds / 3600
        case .insomniac: lateNights.count
        case .oldFriend, .dogYear: days
        case .collector: videoPlays.count
        case .aroundTheClock: hours.count
        case .mondayMood: mondays
        case .allSeasons: months.count
        case .goodHabit: habitDays
        case .shortAndSweet: shortDays.count
        case .packLeader: packChannels
        case .streamHopper: liveChannels.count
        case .playerTwo: twitchSeconds / 3600
        case .rocketPup: fastVideos.count
        case .homeMovies: ownFiles.count
        default: best[kind] ?? 0
        }
    }

    /// The time a share is part of. Only weekends can be told without the hour.
    private func shareTotal(_ kind: RecapBadge.Kind) -> Int {
        kind == .weekendWarrior ? seconds : secondsWithHour
    }

    private func share(_ kind: RecapBadge.Kind) -> Double {
        let total = shareTotal(kind)
        return total > 0 ? Double(shareSeconds[kind] ?? 0) / Double(total) : 0
    }

    private func isMet(_ kind: RecapBadge.Kind) -> Bool {
        switch kind.rule {
        case .share(let needed, _): shareTotal(kind) >= Self.shareMinutes * 60 && share(kind) >= needed
        case .count(let goal, _): count(kind) >= goal
        }
    }

    private func badge(_ kind: RecapBadge.Kind) -> RecapBadge {
        let progress: Double
        let text: String
        switch kind.rule {
        case .share(let needed, let label):
            let minutes = shareTotal(kind) / 60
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
            if number > 1 { try? await Task.sleep(for: Self.pause) }
            guard let json = await historyPage(body, in: storage) else { break }
            let previous = day
            let page = await offMain { Self.page(in: json, after: previous, today: today) }
            guard let oldest = page.day else { break }
            day = oldest
            unsaved += page.watches
            total += page.watches.count
            guard let next = page.next, WatchLog.milliseconds(oldest) >= known, number < Self.maxPages else {
                isComplete = true
                break
            }
            body = ["continuation": next]
            if number <= Self.pagesPerSave || number.isMultiple(of: Self.pagesPerSave) {
                guard await save(unsaved, completeOn: nil, in: storage) else { return false }
                unsaved = []
                if !Task.isCancelled { reached = oldest }
            }
        }
        let isSaved = await save(unsaved, completeOn: isComplete ? WatchLog.milliseconds(today) : nil, in: storage)
        let result = day == nil ? "no days could be read" : isComplete ? "complete" : "stopped early"
        FileLog.shared.append("recap", "INFO", "YouTube history: \(total) videos, \(result)")
        return isComplete && isSaved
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
        func back(_ title: String) -> Double? { day(title, today: today).map { today.timeIntervalSince($0) / 86_400 } }
        assert(back("Today") == 0 && back("Yesterday") == 1)
        assert(back("Monday") == 3 && back("Thursday") == 7)
        assert(back("Oct 1") == 2 && back("Oct 4") == 365 && back("Oct 3, 2023") == 366)
        assert(back("1 Oct") == 2 && back("3 Oct 2023") == 366)
        assert(back("Watch history") == nil)

        let header: [String: Any] = ["itemSectionHeaderRenderer": ["title": ["runs": [["text": "Yesterday"]]]]]
        var sections: [[String: Any]] = []
        collect(["contents": [["itemSectionRenderer": ["header": header, "contents": [Any]()]]]], into: &sections)
        assert(sections.count == 1 && JSON.text(JSON.first("title", in: sections[0]["header"])) == "Yesterday")
        let headed = page(in: ["itemSectionRenderer": ["header": header]], after: nil, today: today)
        let unheaded = page(in: ["itemSectionRenderer": [String: Any]()], after: headed.day, today: today)
        assert(headed.day == today.addingTimeInterval(-86_400) && unheaded.day == headed.day)
    }
    #endif
}
