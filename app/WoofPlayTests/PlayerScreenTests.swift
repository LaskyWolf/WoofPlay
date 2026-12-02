import XCTest
@testable import WoofPlay

/// The player's decisions, without the views around them.
@MainActor
final class PlayerScreenTests: XCTestCase {
    private var skip: Int { PlayerGesture.skipSeconds }

    func testDoubleTapsOnTheSameSideAddUp() throws {
        let first = try XCTUnwrap(PlayerGesture.doubleTap(isLeading: false, isLive: false, liveDelay: 0, previous: nil))
        XCTAssertEqual(first.action, .skip(by: Double(skip)))
        XCTAssertEqual(first.hint.seconds, skip)
        XCTAssertFalse(first.hint.isLeading)

        let second = try XCTUnwrap(PlayerGesture.doubleTap(isLeading: false, isLive: false, liveDelay: 0, previous: first.hint))
        XCTAssertEqual(second.hint.seconds, 2 * skip)

        let back = try XCTUnwrap(PlayerGesture.doubleTap(isLeading: true, isLive: false, liveDelay: 0, previous: second.hint))
        XCTAssertEqual(back.action, .skip(by: -Double(skip)))
        XCTAssertEqual(back.hint.seconds, skip)
        XCTAssertTrue(back.hint.isLeading)
        XCTAssertFalse(back.hint.goesLive)
    }

    func testDoubleTapOnALiveStream() throws {
        let behind = LiveTag.lagTolerance
        XCTAssertNil(PlayerGesture.doubleTap(isLeading: true, isLive: true, liveDelay: behind, previous: nil))
        XCTAssertNil(PlayerGesture.doubleTap(isLeading: false, isLive: true, liveDelay: behind - 1, previous: nil))

        let catchUp = try XCTUnwrap(PlayerGesture.doubleTap(isLeading: false, isLive: true, liveDelay: behind, previous: nil))
        XCTAssertEqual(catchUp.action, .goLive)
        XCTAssertTrue(catchUp.hint.goesLive)
        XCTAssertFalse(catchUp.hint.isLeading)
        XCTAssertEqual(catchUp.hint.seconds, 0)
    }

    func testDragEnd() {
        let up = PlayerGesture.upNextDistance
        let down = PlayerGesture.exitFullscreenDistance
        XCTAssertEqual(PlayerGesture.dragEnd(height: -up - 1, hasPanel: false), .openUpNext)
        XCTAssertEqual(PlayerGesture.dragEnd(height: -up - 1, hasPanel: true), .openUpNext)
        XCTAssertNil(PlayerGesture.dragEnd(height: -up, hasPanel: false))
        XCTAssertNil(PlayerGesture.dragEnd(height: 0, hasPanel: true))
        XCTAssertNil(PlayerGesture.dragEnd(height: down, hasPanel: false))
        XCTAssertEqual(PlayerGesture.dragEnd(height: down + 1, hasPanel: true), .closePanel)
        XCTAssertEqual(PlayerGesture.dragEnd(height: down + 1, hasPanel: false), .exitFullscreen)
    }

    func testPinch() {
        let margin = PlayerGesture.pinchMargin
        XCTAssertNil(PlayerGesture.fillsScreen(afterPinch: 2, isFullscreen: false))
        XCTAssertNil(PlayerGesture.fillsScreen(afterPinch: 1 + margin / 2, isFullscreen: true))
        XCTAssertNil(PlayerGesture.fillsScreen(afterPinch: 1 - margin / 2, isFullscreen: true))
        XCTAssertEqual(PlayerGesture.fillsScreen(afterPinch: 1 + margin * 2, isFullscreen: true), true)
        XCTAssertEqual(PlayerGesture.fillsScreen(afterPinch: 1 - margin * 2, isFullscreen: true), false)
    }

    func testLikeButtons() {
        var details = WatchDetails(json: [:], videoId: "video")
        let empty = LikeState(details)
        XCTAssertEqual(empty.likeText, "Like")
        XCTAssertNil(empty.dislikeText)

        details.likeCount = "10"
        details.likeCountLiked = "11"
        details.dislikeCount = 5
        let neither = LikeState(details)
        XCTAssertFalse(neither.isLiked)
        XCTAssertFalse(neither.isDisliked)
        XCTAssertEqual(neither.likeText, "10")
        XCTAssertEqual(neither.dislikeText, "5")
        XCTAssertEqual(neither.statusAfterLikeTap, "LIKE")
        XCTAssertEqual(neither.statusAfterDislikeTap, "DISLIKE")

        details.likeStatus = "LIKE"
        let liked = LikeState(details)
        XCTAssertTrue(liked.isLiked)
        XCTAssertEqual(liked.likeText, "11")
        XCTAssertEqual(liked.statusAfterLikeTap, "INDIFFERENT")
        XCTAssertEqual(liked.statusAfterDislikeTap, "DISLIKE")

        details.likeStatus = "DISLIKE"
        let disliked = LikeState(details)
        XCTAssertTrue(disliked.isDisliked)
        XCTAssertEqual(disliked.likeText, "10")
        XCTAssertEqual(disliked.dislikeText, "6")
        XCTAssertEqual(disliked.statusAfterLikeTap, "LIKE")
        XCTAssertEqual(disliked.statusAfterDislikeTap, "INDIFFERENT")
    }

    func testStoryboardFrameArea() throws {
        // 160 × 90 frames, 100 of them, 5 × 5 to a sheet, one a second.
        let storyboard = try XCTUnwrap(Storyboard(spec: "https://example.com/$L/$N.jpg|160#90#100#5#5#1000#M$M#signature"))
        let spot = storyboard.frame(at: 7)
        XCTAssertEqual(spot.column, 2)
        XCTAssertEqual(spot.row, 1)
        XCTAssertEqual(storyboard.area(column: spot.column, row: spot.row), CGRect(x: 320, y: 90, width: 160, height: 90))
    }
}
