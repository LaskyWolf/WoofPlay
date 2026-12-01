import XCTest
@testable import WoofPlay

/// Feeds whose requests overlap. Nothing here reaches YouTube: each request waits until its test answers it,
/// so a test decides the order the answers arrive in.
@MainActor
final class FeedModelTests: XCTestCase {
    private let youTube = FakeYouTube()

    private func makeModel() -> FeedModel {
        let youTube = youTube
        return FeedModel(fetch: { try await youTube.fetch($0).json })
    }

    // MARK: Loading a page

    func testNewerLoadWins() async throws {
        let newerFirst = makeModel()
        let older = Work { await newerFirst.load(.browse("older")) }
        try await youTube.waitForRequests(1)
        let newer = Work { await newerFirst.load(.browse("newer")) }
        try await youTube.waitForRequests(2)
        youTube.answer(1, with: page("new"))
        try await newer.finish()
        youTube.answer(0, with: page("old"))
        try await older.finish()
        XCTAssertEqual(newerFirst.items.map(\.id), ["new"])
        XCTAssertFalse(newerFirst.isLoading)

        let olderFirst = makeModel()
        let first = Work { await olderFirst.load(.browse("older")) }
        try await youTube.waitForRequests(3)
        let second = Work { await olderFirst.load(.browse("newer")) }
        try await youTube.waitForRequests(4)
        youTube.answer(2, with: page("old"))
        try await first.finish()
        XCTAssertTrue(olderFirst.items.isEmpty)
        XCTAssertTrue(olderFirst.isLoading)
        youTube.answer(3, with: page("new"))
        try await second.finish()
        XCTAssertEqual(olderFirst.items.map(\.id), ["new"])
        XCTAssertFalse(olderFirst.isLoading)
    }

    func testOlderFailureIsIgnored() async throws {
        let model = makeModel()
        let older = Work { await model.load(.browse("older")) }
        try await youTube.waitForRequests(1)
        let newer = Work { await model.load(.browse("newer")) }
        try await youTube.waitForRequests(2)
        youTube.answer(1, with: page("new"))
        try await newer.finish()
        youTube.fail(0)
        try await older.finish()
        XCTAssertEqual(model.items.map(\.id), ["new"])
        XCTAssertNil(model.errorText)
    }

    func testHomeIsNotSavedForAnotherAccount() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let firstAccount = folder.appending(path: "first.json")
        let secondAccount = folder.appending(path: "second.json")
        var file = firstAccount
        let youTube = youTube
        let model = FeedModel(fetch: { try await youTube.fetch($0).json }, savedHomeFile: { file })
        // SwiftyTube's `YouTubeFeeds.home`. The test doesn't link that package.
        let home = FeedSource.browse("FEwhat_to_watch")

        let usual = Work { await model.load(home) }
        try await youTube.waitForRequests(1)
        youTube.answer(0, with: page("a"))
        try await usual.finish()
        XCTAssertTrue(FileManager.default.fileExists(atPath: firstAccount.path))
        try? FileManager.default.removeItem(at: firstAccount)

        let switched = Work { await model.load(home) }
        try await youTube.waitForRequests(2)
        file = secondAccount
        youTube.answer(1, with: page("b"))
        try await switched.finish()
        XCTAssertFalse(FileManager.default.fileExists(atPath: secondAccount.path), "One account's Home was saved for another")
        XCTAssertFalse(FileManager.default.fileExists(atPath: firstAccount.path))
    }

    // MARK: Next pages

    func testRefreshOvertakesNextPage() async throws {
        let model = makeModel()
        let first = Work { await model.load(.browse("feed")) }
        try await youTube.waitForRequests(1)
        youTube.answer(0, with: page("a", next: "old page 2"))
        try await first.finish()

        let last = try XCTUnwrap(model.items.last)
        let more = Work { await model.loadMore(after: last) }
        try await youTube.waitForRequests(2)
        let refresh = Work { await model.load(.browse("feed")) }
        try await youTube.waitForRequests(3)
        youTube.answer(2, with: page("b", next: "new page 2"))
        try await refresh.finish()
        youTube.answer(1, with: page("old", next: "old page 3"))
        try await more.finish()
        XCTAssertEqual(model.items.map(\.id), ["b"])

        let newLast = try XCTUnwrap(model.items.last)
        let next = Work { await model.loadMore(after: newLast) }
        try await youTube.waitForRequests(4)
        XCTAssertEqual(youTube.requests[3], .continuation("new page 2"))
        youTube.answer(3, with: page("c"))
        try await next.finish()
        XCTAssertEqual(model.items.map(\.id), ["b", "c"])
    }

    func testNextPageIsAskedForOnceAndAgainAfterFailing() async throws {
        let model = makeModel()
        let first = Work { await model.load(.search("cats")) }
        try await youTube.waitForRequests(1)
        youTube.answer(0, with: page("a", next: "page 2"))
        try await first.finish()

        let last = try XCTUnwrap(model.items.last)
        let more = Work { await model.loadMore(after: last) }
        try await youTube.waitForRequests(2)
        let again = Work { await model.loadMore(after: last) }
        try await again.finish()
        XCTAssertEqual(youTube.requests.count, 2)
        youTube.fail(1)
        try await more.finish()
        XCTAssertTrue(model.hasMore)

        let retry = Work { await model.loadMore(after: last) }
        try await youTube.waitForRequests(3)
        let page2 = FeedSource.searchContinuation(query: "cats", token: "page 2")
        XCTAssertEqual(Array(youTube.requests.dropFirst()), [page2, page2])
        youTube.answer(2, with: page("b"))
        try await retry.finish()
        XCTAssertEqual(model.items.map(\.id), ["a", "b"])
    }

    func testFilterWaitsForThePage() async throws {
        let model = makeModel()
        let load = Work { await model.load(.browse("feed")) }
        try await youTube.waitForRequests(1)
        let search = Work { await model.loadUntilMatch { $0.id == "wanted" } }
        try await waitUntil("the search to start") { search.hasStarted }
        youTube.answer(0, with: page("a", next: "page 2"))
        try await load.finish()

        try await waitUntil("the search to ask for a page or stop") { search.isDone || self.youTube.requests.count > 1 }
        guard youTube.requests.count == 2 else { return XCTFail("The search stopped before the page loaded") }
        youTube.answer(1, with: page("wanted"))
        try await search.finish()
        XCTAssertEqual(model.items.map(\.id), ["a", "wanted"])
    }

    func testLoadingEveryPageContinuesAfterARefresh() async throws {
        let model = makeModel()
        let first = Work { await model.load(.browse("feed")) }
        try await youTube.waitForRequests(1)
        youTube.answer(0, with: page("a", next: "old page 2"))
        try await first.finish()

        let all = Work { await model.loadAll() }
        try await youTube.waitForRequests(2)
        let refresh = Work { await model.load(.browse("feed")) }
        try await youTube.waitForRequests(3)
        youTube.answer(1, with: page("old"))
        youTube.answer(2, with: page("b", next: "new page 2"))
        try await refresh.finish()

        try await waitUntil("loadAll to ask for a page or stop") { all.isDone || self.youTube.requests.count > 3 }
        guard youTube.requests.count == 4 else { return XCTFail("loadAll stopped when the refresh overtook it") }
        XCTAssertEqual(youTube.requests[3], .continuation("new page 2"))
        youTube.answer(3, with: page("c"))
        try await all.finish()
        XCTAssertEqual(model.items.map(\.id), ["b", "c"])
        XCTAssertFalse(model.hasMore)
    }

    // MARK: Posts

    func testNewerPostsWin() async throws {
        let model = makeModel()
        let older = Work { await model.loadPosts(ofChannels: ["older"]) }
        try await youTube.waitForRequests(1)
        let newer = Work { await model.loadPosts(ofChannels: ["newer"]) }
        try await youTube.waitForRequests(2)
        youTube.answer(1, with: post("new"))
        try await newer.finish()
        youTube.answer(0, with: post("old"))
        try await older.finish()
        XCTAssertEqual(model.items.map(\.id), ["new"])
        XCTAssertFalse(model.isLoading)
    }

    func testCancelledPostsAreNotShown() async throws {
        let model = makeModel()
        // One more channel than `loadPosts` asks for at once, so cancelling leaves the last one out.
        let firstGroup = 6
        let channels = (0...firstGroup).map { "channel \($0)" }
        let posts = Work { await model.loadPosts(ofChannels: channels) }
        try await youTube.waitForRequests(firstGroup)
        for index in 0..<firstGroup { youTube.answer(index, with: post("post \(index)")) }
        try await youTube.waitForRequests(firstGroup + 1)
        posts.cancel()
        youTube.fail(firstGroup)
        try await posts.finish()
        XCTAssertTrue(model.items.isEmpty, "A cancelled load showed only some of the posts")
        XCTAssertFalse(model.isLoading)
    }

    // MARK: Answers

    private func page(_ videoIds: String..., next: String? = nil) -> [String: Any] {
        var items: [[String: Any]] = videoIds.map { ["videoRenderer": ["videoId": $0]] }
        if let next {
            items.append(["continuationItemRenderer": ["continuationEndpoint": ["continuationCommand": ["token": next]]]])
        }
        return ["items": items]
    }

    private func post(_ id: String) -> [String: Any] {
        ["items": [["backstagePostRenderer": ["postId": id]]]]
    }
}

private struct TimedOut: Error {}

/// Fails the test instead of leaving it stuck.
@MainActor
private func waitUntil(_ what: String, isReady: () -> Bool) async throws {
    let deadline = ContinuousClock.now + .seconds(10)
    while !isReady() {
        guard ContinuousClock.now < deadline else {
            XCTFail("Timed out waiting for \(what)")
            throw TimedOut()
        }
        try await Task.sleep(for: .milliseconds(5))
    }
}

/// Something the app does while the test carries on.
@MainActor
private final class Work {
    private(set) var hasStarted = false
    private(set) var isDone = false
    private var task: Task<Void, Never>?

    init(_ work: @escaping @MainActor () async -> Void) {
        task = Task {
            hasStarted = true
            await work()
            isDone = true
        }
    }

    func cancel() { task?.cancel() }

    func finish() async throws {
        try await waitUntil("the work to finish") { isDone }
    }
}

/// Holds each request until the test answers it. Requests are numbered from 0, in the order they arrive.
@MainActor
private final class FakeYouTube {
    struct Answer: @unchecked Sendable { let json: [String: Any] }

    private(set) var requests: [FeedSource] = []
    private var waiting: [Int: CheckedContinuation<Answer, Error>] = [:]

    func fetch(_ source: FeedSource) async throws -> Answer {
        try await withCheckedThrowingContinuation { continuation in
            waiting[requests.count] = continuation
            requests.append(source)
        }
    }

    func answer(_ request: Int, with json: [String: Any]) {
        waiting.removeValue(forKey: request)?.resume(returning: Answer(json: json))
    }

    func fail(_ request: Int) {
        waiting.removeValue(forKey: request)?.resume(throwing: URLError(.notConnectedToInternet))
    }

    func waitForRequests(_ count: Int) async throws {
        try await waitUntil("request \(count)") { requests.count >= count }
    }
}
