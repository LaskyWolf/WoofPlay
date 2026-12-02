import SwiftUI
import SwiftyTube

/// A comment as SwiftyTube reads it, plus what it leaves out: the reply button, the creator's heart, both like counts.
struct Comment: Identifiable {
    let id: String
    let author: String
    let avatar: String?
    let isCreator: Bool
    let isVerified: Bool
    let runs: [CommentTextRun]
    let time: String?
    let pinnedText: String?
    let likeCount: String
    let likeCountLiked: String
    /// YouTube's own words, such as "722 replies". Past a thousand its count is "1.2K", not a number.
    let repliesLabel: String
    var vote: CommentVoteState
    let likeAction: String?
    let unlikeAction: String?
    let dislikeAction: String?
    let undislikeAction: String?
    let deleteAction: String?
    let editParams: String?
    let reportParams: String?
    let replyParams: String?
    var repliesToken: String?
    var replies: [Comment] = []
    var isLoadingReplies = false
    let isHearted: Bool
    let creatorAvatar: String?
    let heartLabel: String?

    /// Your edit shows at once; YouTube's copy arrives on the next load.
    var editedText: String?

    var plainText: String { editedText ?? CommentsParser.plainText(for: runs) }

    init(_ item: CommentItem, extras: CommentExtras?) {
        id = item.id
        author = item.author.name
        avatar = item.author.avatarURL
        isCreator = item.author.isCreator
        isVerified = item.author.isVerified
        runs = item.runs
        time = item.publishedTime.isEmpty ? nil : item.publishedTime
        pinnedText = item.pinnedText
        likeCount = extras?.likeCount ?? item.likeCountText
        likeCountLiked = extras?.likeCountLiked ?? item.likeCountText
        repliesLabel = extras?.repliesLabel ?? (item.replyCountText.isEmpty ? "Replies" : item.replyCountText)
        vote = item.voteState
        likeAction = item.likeAction
        unlikeAction = item.unlikeAction
        dislikeAction = item.dislikeAction
        undislikeAction = item.undislikeAction
        deleteAction = item.deleteAction
        editParams = item.editParams
        reportParams = item.reportParams
        replyParams = extras?.replyParams
        repliesToken = item.replyContinuation
        isHearted = item.isHearted
        creatorAvatar = extras?.creatorAvatar
        heartLabel = extras?.heartLabel
    }

    /// One you just sent, before YouTube lists it.
    init(own text: String) {
        id = UUID().uuidString
        author = "You"
        avatar = nil
        isCreator = false
        isVerified = false
        runs = [.text(text)]
        time = "Just now"
        pinnedText = nil
        likeCount = ""
        likeCountLiked = ""
        repliesLabel = ""
        vote = .indifferent
        likeAction = nil
        unlikeAction = nil
        dislikeAction = nil
        undislikeAction = nil
        deleteAction = nil
        editParams = nil
        reportParams = nil
        replyParams = nil
        isHearted = false
        creatorAvatar = nil
        heartLabel = nil
    }
}

/// What SwiftyTube's `CommentItem` doesn't carry. A comment's view model links it to its toolbar, which holds the reply button.
struct CommentExtras {
    var replyParams: String?
    var creatorAvatar: String?
    var heartLabel: String?
    var likeCount: String?
    var likeCountLiked: String?
    var repliesLabel: String?

    static func all(in json: [String: Any]) -> [String: CommentExtras] {
        var replyParams: [String: String] = [:]
        var found: [String: CommentExtras] = [:]
        for mutation in JSON.first("mutations", in: json["frameworkUpdates"]) as? [[String: Any]] ?? [] {
            let payload = mutation["payload"] as? [String: Any] ?? [:]
            if let surface = payload["engagementToolbarSurfaceEntityPayload"] as? [String: Any],
               let key = surface["key"] as? String ?? mutation["entityKey"] as? String {
                replyParams[key] = JSON.string("createReplyParams", in: surface)
            }
            if let entity = payload["commentEntityPayload"] as? [String: Any],
               let id = JSON.string("commentId", in: entity["properties"]) {
                let toolbar = entity["toolbar"] as? [String: Any]
                found[id, default: CommentExtras()].creatorAvatar = toolbar?["creatorThumbnailUrl"] as? String
                found[id, default: CommentExtras()].heartLabel = toolbar?["heartActiveTooltip"] as? String
                found[id, default: CommentExtras()].likeCount = toolbar?["likeCountNotliked"] as? String
                found[id, default: CommentExtras()].likeCountLiked = toolbar?["likeCountLiked"] as? String
                found[id, default: CommentExtras()].repliesLabel = toolbar?["replyCountA11y"] as? String
            }
        }
        func link(_ node: Any?) {
            if let dict = node as? [String: Any] {
                if let id = dict["commentId"] as? String, let key = dict["toolbarSurfaceKey"] as? String {
                    found[id, default: CommentExtras()].replyParams = replyParams[key]
                }
                dict.values.forEach(link)
            } else if let array = node as? [Any] {
                array.forEach(link)
            }
        }
        link(json["onResponseReceivedEndpoints"])
        return found
    }
}

/// Comments are read with SwiftyTube's parser and changed through `YouTubeAPI.post`,
/// which answers as the channel you picked when the account has several.
@MainActor
final class CommentsModel: ObservableObject {
    @Published private(set) var comments: [Comment] = []
    @Published private(set) var title: String?
    @Published private(set) var isLoading = true
    @Published private(set) var sortOrder = CommentSort.top
    @Published private(set) var sortTokens: [CommentSort: String] = [:]
    @Published var reportRequest: ReportRequest?
    @Published var notice: String?
    @Published var errorText: String? {
        didSet {
            if let errorText { FileLog.shared.append("comments", "ERROR", errorText) }
        }
    }
    @Published private(set) var didFailLoading = false
    private(set) var createParams: String?
    private var nextToken: String?
    private var loadGeneration = 0

    struct ReportRequest: Identifiable {
        let comment: Comment
        let panel: CommentsParser.CommentReportPanel
        var id: String { comment.id }
    }

    private struct Page {
        var comments: [Comment]
        var nextToken: String?
        var page: CommentsPage?
    }

    private func page(_ token: String, replies: Bool = false) async throws -> Page {
        let json = try await InnerTubeClient.woofplay.next(continuation: token)
        return await offMain {
            let extras = CommentExtras.all(in: json)
            if replies {
                let page = CommentsParser.parseRepliesPage(json)
                return Page(comments: page.items.map { Comment($0, extras: extras[$0.id]) }, nextToken: page.nextPageToken)
            }
            let page = CommentsParser.parseCommentsPage(json)
            return Page(comments: page.items.map { Comment($0, extras: extras[$0.id]) }, nextToken: page.nextPageToken, page: page)
        }
    }

    /// The first page in this order. A newer call makes an older answer drop out.
    func load(token: String, order: CommentSort = .top) async {
        loadGeneration += 1
        let generation = loadGeneration
        defer { if generation == loadGeneration { isLoading = false } }
        didFailLoading = false
        isLoading = true
        do {
            let result = try await page(token)
            guard generation == loadGeneration else { return }
            sortOrder = order
            comments = result.comments
            nextToken = result.nextToken
            title = result.page?.totalCountText ?? title
            // Only the first page carries these, so a re-sorted page keeps the old ones.
            if let params = result.page?.createCommentParams { createParams = params }
            if let tokens = result.page?.sortTokens, !tokens.isEmpty { sortTokens = tokens }
        } catch {
            guard generation == loadGeneration else { return }
            didFailLoading = true
        }
    }

    func sort(by order: CommentSort) async {
        guard order != sortOrder, let token = sortTokens[order] else { return }
        comments = []
        await load(token: token, order: order)
    }

    func loadMore(after comment: Comment) async {
        guard comment.id == comments.last?.id, let token = nextToken else { return }
        let generation = loadGeneration
        nextToken = nil
        guard let result = try? await page(token) else {
            if generation == loadGeneration { nextToken = token }
            return
        }
        guard generation == loadGeneration else { return }
        comments += result.comments
        nextToken = result.nextToken
    }

    /// Each call adds the next page. A failure is shown, because a silent one looks like a dead button.
    func loadReplies(of comment: Comment) async {
        guard let token = comment.repliesToken, !comment.isLoadingReplies else { return }
        update(comment.id) { $0.isLoadingReplies = true }
        defer { update(comment.id) { $0.isLoadingReplies = false } }
        do {
            let result = try await page(token, replies: true)
            if result.comments.isEmpty { errorText = "YouTube returned no replies for this comment." }
            update(comment.id) {
                $0.replies += result.comments
                $0.repliesToken = result.nextToken
            }
        } catch {
            errorText = error.localizedDescription
        }
    }

    /// Tapping the side you already picked takes the vote back.
    func vote(_ comment: Comment, _ side: CommentVoteState) async {
        let target = comment.vote == side ? CommentVoteState.indifferent : side
        let action: String? = switch target {
        case .liked: comment.likeAction
        case .disliked: comment.dislikeAction
        case .indifferent: comment.vote == .liked ? comment.unlikeAction : comment.undislikeAction
        }
        guard let action else {
            errorText = "Sign in to rate comments."
            return
        }
        let before = comment.vote
        update(comment.id) { $0.vote = target }
        do {
            try await perform(action)
        } catch {
            update(comment.id) { $0.vote = before }
            errorText = error.localizedDescription
        }
    }

    /// Returns whether it was sent, so the composer keeps the text after a failure.
    func send(_ text: String, replyingTo parent: Comment?) async -> Bool {
        do {
            if let parent {
                guard let params = parent.replyParams else {
                    throw YouTubeAPIError(errorDescription: "YouTube didn't offer a reply button for this comment.")
                }
                try Self.check(await YouTubeAPI.post("comment/create_comment_reply", body: ["commentText": text, "createReplyParams": params]))
                update(parent.id) { $0.replies.append(Comment(own: text)) }
            } else {
                guard let params = createParams else {
                    throw YouTubeAPIError(errorDescription: "Comments can't be added to this video.")
                }
                try Self.check(await YouTubeAPI.post("comment/create_comment", body: ["commentText": text, "createCommentParams": params]))
                comments.insert(Comment(own: text), at: 0)
            }
            return true
        } catch {
            errorText = error.localizedDescription
            return false
        }
    }

    func edit(_ comment: Comment, to text: String) async -> Bool {
        guard let params = comment.editParams else { return false }
        do {
            let json = try await YouTubeAPI.post("comment/update_comment", body: ["commentText": text, "updateCommentParams": params])
            try Self.checkResults(json)
            update(comment.id) { $0.editedText = text }
            return true
        } catch {
            errorText = error.localizedDescription
            return false
        }
    }

    func delete(_ comment: Comment) async {
        guard let action = comment.deleteAction else { return }
        do {
            try await perform(action)
            comments.removeAll { $0.id == comment.id }
            for index in comments.indices { comments[index].replies.removeAll { $0.id == comment.id } }
        } catch {
            errorText = error.localizedDescription
        }
    }

    /// Opens YouTube's list of reasons. The choice is sent by `report(_:reason:)`.
    func startReport(_ comment: Comment) async {
        guard let params = comment.reportParams else { return }
        do {
            let json = try await YouTubeAPI.post("get_panel", body: ["panelId": "PAabuse_report", "params": params])
            guard let panel = CommentsParser.parseReportPanel(json) else {
                throw YouTubeAPIError(errorDescription: "YouTube didn't offer a way to report this comment.")
            }
            reportRequest = ReportRequest(comment: comment, panel: panel)
        } catch {
            errorText = error.localizedDescription
        }
    }

    /// YouTube's report form goes reason → optional details → confirmation. The details step is sent empty.
    func report(_ request: ReportRequest, reason: CommentsParser.CommentReportReason) async {
        var state = request.panel.flowState
        var key = request.panel.flowStateEntityKey
        var route = (flowId: request.panel.flowId, targetId: request.panel.targetId)
        guard var abuse = state["abuseReportFlowState"] as? [String: Any] else {
            errorText = "YouTube's report form changed, so WoofPlay can't send it."
            return
        }
        abuse["reasonKey"] = reason.key
        abuse["navigationEnabled"] = true
        abuse["isReportFormDirty"] = true
        abuse["navigationCommand"] = reason.command
        state["abuseReportFlowState"] = abuse
        do {
            // Reason, then details: two steps reach the confirmation; the third is slack.
            for _ in 0..<3 {
                let json = try await YouTubeAPI.post("flow", body: [
                    "flowId": route.flowId, "targetId": route.targetId, "flowState": state, "flowStateEntityKey": key
                ])
                let update = CommentsParser.parseReportFlowUpdate(json)
                let steps = try Self.reportSteps(in: update)
                if let next = update.flowState { state = next }
                if let next = update.flowStateEntityKey { key = next }
                if let command = (state["abuseReportFlowState"] as? [String: Any])?["navigationCommand"] as? [String: Any], !command.isEmpty {
                    let next = CommentsParser.flowRoute(from: command)
                    route = (next.flowId, next.targetId)
                }
                if try isConfirmed(after: Self.currentPage(of: steps, state: state), state: &state) { return }
            }
            throw YouTubeAPIError(errorDescription: "YouTube didn't finish the report.")
        } catch {
            errorText = error.localizedDescription
        }
    }

    /// The steps YouTube moved the report to, or the error it gave instead.
    private static func reportSteps(in update: CommentsParser.CommentReportFlowUpdate) throws -> [[String: Any]] {
        guard case .steps(let steps) = update.outcome else {
            if case .failure(let text) = update.outcome { throw YouTubeAPIError(errorDescription: text ?? "YouTube didn't accept the report.") }
            throw YouTubeAPIError(errorDescription: "YouTube didn't accept the report.")
        }
        return steps
    }

    /// The page of the step YouTube says is current, or the last step when it names none.
    private static func currentPage(of steps: [[String: Any]], state: [String: Any]) -> CommentsParser.CommentReportStep.Page? {
        let parsed = steps.map(CommentsParser.parseReportStep)
        let step = parsed.first { $0.stepId != nil && $0.stepId == state["currentStepId"] as? String } ?? parsed.last
        return step?.page
    }

    /// True on the confirmation. The details step is answered in `state`, and any other page is an error.
    private func isConfirmed(after page: CommentsParser.CommentReportStep.Page?, state: inout [String: Any]) throws -> Bool {
        switch page {
        case .confirmation:
            notice = "Thanks. YouTube will review this comment."
            return true
        case .details:
            state["flowFormState"] = ["isValid": true]
            return false
        case .signIn:
            throw YouTubeAPIError(errorDescription: "Sign in to report comments.")
        default:
            throw YouTubeAPIError(errorDescription: "YouTube's report form changed, so WoofPlay can't send it.")
        }
    }

    private func perform(_ action: String) async throws {
        try Self.checkResults(await YouTubeAPI.post("comment/perform_comment_action", body: ["actions": [action]]))
    }

    /// Votes, edits and deletes answer with `actionResults`.
    private static func checkResults(_ json: [String: Any]) throws {
        let status = (json["actionResults"] as? [[String: Any]])?.first?["status"] as? String
        guard status == nil || status == "STATUS_SUCCEEDED" else {
            throw YouTubeAPIError(errorDescription: "YouTube refused this action.")
        }
    }

    /// A new comment or reply is refused with an error toast instead.
    private static func check(_ json: [String: Any]) throws {
        if let error = JSON.first("showErrorAction", in: json) {
            throw YouTubeAPIError(errorDescription: JSON.text(JSON.first("text", in: error)) ?? "YouTube refused this comment.")
        }
    }

    private func update(_ id: String, _ change: (inout Comment) -> Void) {
        for index in comments.indices {
            if comments[index].id == id {
                change(&comments[index])
                return
            }
            if let reply = comments[index].replies.firstIndex(where: { $0.id == id }) {
                change(&comments[index].replies[reply])
                return
            }
        }
    }
}
