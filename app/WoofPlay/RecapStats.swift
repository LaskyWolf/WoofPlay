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
        addDayTime(watch)
        if watch.hasHour { addClock(watch, at: date) }
        addHabits(watch, at: date)
        if watch.isPlay, watch.kind != .short { addPlay(watch) }

        for kind in RecapBadge.Kind.allCases where earned[kind] == nil && isMet(kind) { earned[kind] = date }
    }

    /// Weekends, the kind of video, Twitch, and speed changes.
    private mutating func addHabits(_ watch: Watch, at date: Date) {
        if Recap.calendar.isDateInWeekend(date) { shareSeconds[.weekendWarrior, default: 0] += watch.seconds }
        addKind(of: watch)
        if Twitch.isTwitch(watch.videoId) { twitchSeconds += watch.seconds }
        if watch.changedSpeed { changedSpeed += 1 }
    }

    /// Time watched today, toward the daily habit and the marathon.
    private mutating func addDayTime(_ watch: Watch) {
        let habit = Self.habitMinutes * 60
        if daySeconds < habit, daySeconds + watch.seconds >= habit { habitDays += 1 }
        daySeconds += watch.seconds
        raise(.marathon, to: daySeconds / 60)
    }

    /// The hour and time zone of a watch that knows its hour.
    private mutating func addClock(_ watch: Watch, at date: Date) {
        addHour(Recap.calendar.component(.hour, from: date), of: watch)
        if zones.insert(watch.zone).inserted {
            raise(.jetSetter, to: ((zones.max() ?? 0) - (zones.min() ?? 0)) / 3600)
        }
    }

    /// What only a live stream, a Short or a video counts toward.
    private mutating func addKind(of watch: Watch) {
        switch watch.kind {
        case .live:
            liveSeconds += watch.seconds
        case .short:
            shortDays.insert(watch.day)
        case .video:
            dayVideoSeconds[watch.videoId, default: 0] += watch.seconds
            raise(.movieNight, to: (dayVideoSeconds[watch.videoId] ?? 0) / 60)
            if watch.changedSpeed { fastVideos.insert(watch.videoId) }
        }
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
        if watch.kind == .video { addVideoPlay(watch) }
        guard let channel = watch.channel, !channel.isEmpty else { return }
        addChannelPlay(watch, channel: channel)
    }

    private mutating func addVideoPlay(_ watch: Watch) {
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

    private mutating func addChannelPlay(_ watch: Watch, channel: String) {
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
