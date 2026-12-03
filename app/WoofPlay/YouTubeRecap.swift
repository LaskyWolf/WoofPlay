import SwiftUI

/// YouTube's own look back at the year, from youtube.com/recap. YouTube draws the cards as animations,
/// so this reads the values each animation is fed.
struct YouTubeRecap: Equatable {
    struct Era: Equatable, Identifiable {
        let months, title: String
        let thumbnail: String?
        var id: String { months }
    }

    struct Song: Equatable, Identifiable {
        let name, artist: String
        let image: String?
        var id: String { name + artist }
    }

    var title: String?
    var intro: [String] = []
    var channels: [String] = []
    var eras: [Era] = []
    var songs: [Song] = []

    /// The four parts of the year, by the key names YouTube uses for each.
    private static let periods = [
        ("marApr", "monthsMarApril"), ("mayJun", "monthsMayJun"),
        ("julyAug", "monthsJulAug"), ("septNov", "monthsSeptNov")
    ]

    /// `nil` when the account has no recap, or isn't signed in.
    static func load() async throws -> YouTubeRecap? {
        let json = try await YouTubeAPI.post("browse", body: ["browseId": "FErecap_landing"])
        return parse(json)
    }

    static func parse(_ json: [String: Any]) -> YouTubeRecap? {
        let stories = JSON.first("storiesViewerViewModel", in: json) as? [String: Any]
        let cards = (stories?["storyItems"] as? [[String: Any]] ?? [])
            .compactMap { ($0["storiesItemViewModel"] as? [String: Any]).map(YouTubeRecapCard.init) }
        var recap = YouTubeRecap()
        cards.forEach { recap.read($0) }
        let isEmpty = recap.intro.isEmpty && recap.channels.isEmpty && recap.eras.isEmpty && recap.songs.isEmpty
        return isEmpty ? nil : recap
    }

    /// Takes what this page shows from one card. Cards it doesn't show, like the quiz, add nothing.
    private mutating func read(_ card: YouTubeRecapCard) {
        switch card.type {
        case "DNA_RECAP_COVER": title = card.text("title")
        case "DNA_RECAP_TOTAL_CREATORS": intro = [card.text("intro"), card.text("intro2")].compactMap { $0 }
        case "DNA_RECAP_TOP_CREATORS": channels = Self.channels(in: card)
        case "DNA_RECAP_ERAS_SUMMARY": eras = Self.eras(in: card)
        case "TOP_SONGS": songs = Self.songs(in: card)
        default: break
        }
    }

    private static func channels(in card: YouTubeRecapCard) -> [String] {
        // ponytail: names come only from the comma-joined spoken label, so a name with ", " in it splits in two.
        // Read them from structured fields if YouTube adds some.
        let parts = card.label.components(separatedBy: ", ")
        return Array(parts.dropFirst().suffix(card.number("listLength") ?? 5))
    }

    private static func eras(in card: YouTubeRecapCard) -> [Era] {
        periods.compactMap { prefix, monthsKey in
            guard let months = card.text(monthsKey), let title = card.text(prefix + "title") else { return nil }
            return Era(months: months, title: title, thumbnail: card.image(prefix + "thumb1"))
        }
    }

    private static func songs(in card: YouTubeRecapCard) -> [Song] {
        (1...max(card.number("numStats") ?? 5, 1)).compactMap { rank in
            guard let name = card.text("songName\(rank)") else { return nil }
            return Song(name: name, artist: card.text("artistName\(rank)") ?? "", image: card.image("image\(rank)"))
        }
    }
}

/// One story card: its kind, its spoken label, and the values its animation is fed, by key.
private struct YouTubeRecapCard {
    let type: String
    let label: String
    let values: [String: [String: Any]]

    init(_ card: [String: Any]) {
        type = (card["cardType"] as? String ?? "").replacingOccurrences(of: "CLIENT_STATS_CARD_TYPE_", with: "")
        label = JSON.string("label", in: card["rendererContext"]) ?? ""
        let binding = JSON.first("dataBinding", in: card["foregroundAnimatedAsset"]) as? [String: Any]
        let properties = binding?["properties"] as? [[String: Any]] ?? []
        values = Dictionary(properties.compactMap { property in
            (property["key"] as? String).map { ($0, property) }
        }) { first, _ in first }
    }

    func text(_ key: String) -> String? {
        let text = (values[key]?["stringValue"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        return text?.isEmpty == false ? text : nil
    }

    func number(_ key: String) -> Int? {
        (values[key]?["numberValue"] as? NSNumber)?.intValue
    }

    func image(_ key: String) -> String? {
        let url = (values[key]?["imageSource"] as? [String: Any])?["url"] as? String
        return url?.isEmpty == false ? url : nil
    }
}

/// YouTube's Recap as one page: who you watched, the year's chapters and its songs.
struct YouTubeRecapPage: View {
    @State private var recap: YouTubeRecap?
    @State private var message: String?

    private static let chapterColumns = Array(repeating: GridItem(.flexible(), spacing: Layout.rowSpacing, alignment: .top), count: 2)

    var body: some View {
        Group {
            if let recap {
                page(recap)
            } else if let message {
                ContentUnavailableView("No YouTube Recap", systemImage: "sparkles", description: Text(message))
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .navigationTitle("YouTube Recap")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
    }

    private func load() async {
        do {
            recap = try await YouTubeRecap.load()
            message = recap == nil ? "WoofPlay couldn’t find a recap for this YouTube account." : nil
        } catch {
            message = "YouTube didn’t answer. Check your connection and open this page again."
        }
    }

    private func page(_ recap: YouTubeRecap) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 32) {
                hero(recap)
                if !recap.channels.isEmpty {
                    section("Top channels") {
                        ForEach(Array(recap.channels.enumerated()), id: \.offset) { index, name in
                            HStack(alignment: .firstTextBaseline, spacing: Layout.rowSpacing) {
                                rank(index)
                                Text(name).font(.headline)
                            }
                        }
                    }
                }
                if !recap.eras.isEmpty {
                    section("Your year in chapters") {
                        LazyVGrid(columns: Self.chapterColumns, spacing: Layout.rowSpacing) {
                            ForEach(recap.eras) { chapter($0) }
                        }
                    }
                }
                if !recap.songs.isEmpty {
                    section("Top songs") {
                        ForEach(Array(recap.songs.enumerated()), id: \.element.id) { index, song in
                            songRow(song, index: index)
                        }
                    }
                }
                Text("From your YouTube account’s Recap. Videos you watched with history paused don’t count.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            .padding(Layout.screenPadding)
        }
        .refreshable { await load() }
    }

    private func hero(_ recap: YouTubeRecap) -> some View {
        let look = RecapLook.mint
        return VStack(alignment: .leading, spacing: Layout.rowSpacing) {
            Text(recap.title ?? "Your year on YouTube")
                .font(.bricolage(34, relativeTo: .largeTitle))
                .foregroundStyle(look.ink)
                .accessibilityAddTraits(.isHeader)
            ForEach(recap.intro, id: \.self) { line in
                Text(line).font(.body).foregroundStyle(look.soft)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(20)
        .background(look.ground, in: .rect(cornerRadius: Layout.homeCardRadius, style: .continuous))
    }

    private func section(_ title: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: Layout.rowSpacing) {
            Text(title)
                .font(.bricolage(24, relativeTo: .title2))
                .accessibilityAddTraits(.isHeader)
            content()
        }
    }

    private func rank(_ index: Int) -> some View {
        Text("\(index + 1)")
            .font(.bricolage(22, relativeTo: .title3))
            .monospacedDigit()
            .foregroundStyle(.secondary)
            .frame(minWidth: 24, alignment: .leading)
    }

    private func chapter(_ era: YouTubeRecap.Era) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Color.clear
                .aspectRatio(16 / 9, contentMode: .fit)
                .overlay { CachedImage(url: era.thumbnail) }
                .clipShape(.rect(cornerRadius: 10, style: .continuous))
                .accessibilityHidden(true)
            Text(era.title).font(.headline).lineLimit(3)
            Text(era.months).font(.subheadline).foregroundStyle(.secondary)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemBackground), in: .rect(cornerRadius: 14, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    private func songRow(_ song: YouTubeRecap.Song, index: Int) -> some View {
        HStack(spacing: Layout.rowSpacing) {
            rank(index)
            CachedImage(url: song.image, maxPixels: 144)
                .frame(width: 48, height: 48)
                .background(Color(.secondarySystemFill))
                .clipShape(.rect(cornerRadius: 8, style: .continuous))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(song.name).font(.headline).lineLimit(1)
                Text(song.artist).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

#if DEBUG
extension YouTubeRecap {
    static func selfCheck() {
        func card(_ type: String, label: String = "", _ values: [String: Any]) -> [String: Any] {
            let properties = values.map { key, value -> [String: Any] in
                if let number = value as? Int { return ["key": key, "numberValue": number] }
                if let url = value as? URL { return ["key": key, "imageSource": ["url": url.absoluteString]] }
                return ["key": key, "stringValue": value]
            }
            return ["storiesItemViewModel": [
                "cardType": "CLIENT_STATS_CARD_TYPE_" + type,
                "rendererContext": ["accessibilityContext": ["label": label]],
                "foregroundAnimatedAsset": ["animatedAssetViewModel": ["riveAsset": ["dataBinding": ["key": "m", "properties": properties]]]]
            ]]
        }
        let thumb = URL(string: "https://i.ytimg.com/vi/abc/default.jpg")!
        let json: [String: Any] = ["contents": ["storiesViewerViewModel": ["storyItems": [
            card("DNA_RECAP_COVER", ["title": "The Night Owl", "introText": " "]),
            card("DNA_RECAP_TOTAL_CREATORS", ["intro": "You watched 42 channels", "intro2": "  "]),
            card("DNA_RECAP_TOP_CREATORS", label: "YOUR TOP CHANNELS, Pup Plays, Bark Lab, Tail Talk", ["listLength": 3]),
            card("DNA_RECAP_ERAS_SUMMARY", [
                "monthsMarApril": "Mar – Apr", "marAprtitle": "Baking era", "marAprthumb1": thumb,
                "monthsMayJun": "May – Jun", "mayJuntitle": "",
                "monthsSeptNov": "Sep – Nov", "septNovtitle": "Space era"
            ]),
            card("TOP_SONGS", ["numStats": 3, "songName1": "Howl", "artistName1": "The Pups", "image1": thumb, "songName2": "Fetch"]),
            card("DNA_RECAP_TRIVIA", ["intro": "Quiz"])
        ]]]]
        let recap = parse(json)
        assert(recap?.title == "The Night Owl")
        assert(recap?.intro == ["You watched 42 channels"])
        assert(recap?.channels == ["Pup Plays", "Bark Lab", "Tail Talk"])
        assert(recap?.eras.map(\.title) == ["Baking era", "Space era"])
        assert(recap?.eras.first?.thumbnail == thumb.absoluteString)
        assert(recap?.songs.map(\.name) == ["Howl", "Fetch"])
        assert(recap?.songs.last?.artist == "")
        assert(parse(["contents": [String: Any]()]) == nil)
        assert(parse(["contents": ["storiesViewerViewModel": ["storyItems": [card("DNA_RECAP_COVER", ["title": "Only a cover"])]]]]) == nil)
    }
}
#endif
