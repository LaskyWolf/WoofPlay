import SwiftUI
import SwiftyTube

struct CommentsSheet: View {
    let token: String

    @StateObject private var model = CommentsModel()
    @State private var draft = ""
    @State private var replyingTo: Comment?
    @State private var editing: Comment?
    @State private var deleting: Comment?
    @State private var detent = PresentationDetent.medium
    @State private var seeks = 0
    @Environment(Router.self) private var router
    @State private var isSending = false
    @FocusState private var isComposing: Bool

    private static let replyInsets = EdgeInsets(top: Layout.rowPadding, leading: Layout.screenPadding + 44, bottom: Layout.rowPadding, trailing: Layout.screenPadding)

    var body: some View {
        NavigationStack {
            list
                .navigationTitle(model.title ?? "Comments")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { sortMenu }
                // A time in a comment plays the video from there, with the sheet lowered to half so it shows.
                .environment(\.openURL, OpenURLAction { router.openDescriptionLink($0) {
                    seeks += 1
                    withAnimation { detent = .medium }
                } })
                .sensoryFeedback(.impact(weight: .medium), trigger: seeks)
                .safeAreaInset(edge: .bottom) { composer }
                .modifier(alerts)
        }
        .presentationDetents([.medium, .large], selection: $detent)
        .presentationDragIndicator(.visible)
        .task { await model.load(token: token) }
    }

    // Split out of `body`, which grew past what the compiler type-checks in time.
    private var list: some View {
        List {
            ForEach(model.comments) { comment in
                CommentRow(comment: comment, model: model, onReply: reply(to:), onEdit: edit, onDelete: { deleting = $0 })
                    .listRowInsets(Layout.rowInsets)
                    .task { await model.loadMore(after: comment) }
                ForEach(comment.replies) { child in
                    CommentRow(comment: child, model: model, onReply: reply(to:), onEdit: edit, onDelete: { deleting = $0 })
                        .listRowInsets(Self.replyInsets)
                }
                if !comment.replies.isEmpty, comment.repliesToken != nil {
                    Button {
                        Task { await model.loadReplies(of: comment) }
                    } label: {
                        Group {
                            if comment.isLoadingReplies {
                                ProgressView()
                            } else {
                                Text("Show More Replies")
                            }
                        }
                        .font(.footnote.weight(.medium))
                        .frame(minHeight: 44)
                        .contentShape(.rect)
                    }
                    .foregroundStyle(.tint)
                    .buttonStyle(ZoomPressStyle())
                    .listRowInsets(Self.replyInsets)
                    .listRowSeparator(.hidden)
                }
            }
        }
        .listStyle(.plain)
        .overlay {
            if model.comments.isEmpty {
                if model.isLoading {
                    LoadingTextRows()
                        .frame(maxHeight: .infinity, alignment: .top)
                        .padding(.top, Layout.rowSpacing)
                } else if model.didFailLoading {
                    ContentUnavailableView {
                        PupLabel(title: "Couldn't Load", page: .error)
                    } actions: {
                        Button("Try Again") { Task { await model.load(token: token) } }
                            .buttonStyle(.bordered)
                    }
                } else {
                    ContentUnavailableView("No Comments", systemImage: "bubble.left")
                }
            }
        }
    }

    @ToolbarContentBuilder
    private var sortMenu: some ToolbarContent {
        if model.sortTokens.count > 1 {
            ToolbarItem(placement: .topBarTrailing) {
                Menu("Sort", systemImage: "arrow.up.arrow.down") {
                    Picker("Sort", selection: Binding(get: { model.sortOrder }, set: { order in Task { await model.sort(by: order) } })) {
                        ForEach(CommentSort.allCases) { Text($0.title).tag($0) }
                    }
                }
            }
        }
    }

    private var alerts: CommentAlerts {
        CommentAlerts(model: model, deleting: $deleting)
    }

    private var composer: some View {
        VStack(alignment: .leading, spacing: Layout.chipSpacing) {
            if let banner = editing.map({ _ in "Editing your comment" }) ?? replyingTo.map({ "Replying to \($0.author)" }) {
                HStack(spacing: Layout.chipSpacing) {
                    Text(banner)
                        .font(.footnote.weight(.medium))
                        .lineLimit(1)
                    Spacer(minLength: 0)
                    Button("Cancel", systemImage: "xmark.circle.fill") {
                        if editing != nil { draft = "" }
                        editing = nil
                        replyingTo = nil
                    }
                        .labelStyle(.iconOnly)
                        .buttonStyle(ZoomPressStyle())
                        .foregroundStyle(.secondary)
                        .frame(width: 44, height: 44)
                        .contentShape(.rect)
                }
                .padding(.leading, Layout.screenPadding)
                .background(.regularMaterial, in: .capsule)
            }
            HStack(alignment: .bottom, spacing: Layout.chipSpacing) {
                TextField("Add a comment", text: $draft, axis: .vertical)
                    .lineLimit(1...5)
                    .focused($isComposing)
                    .padding(.horizontal, Layout.screenPadding)
                    .padding(.vertical, 10)
                    .glassEffect(.regular, in: .rect(cornerRadius: 20))
                Button("Send", systemImage: "arrow.up") {
                    Task { await send() }
                }
                .labelStyle(.iconOnly)
                .buttonStyle(.glassProminent)
                .buttonBorderShape(.circle)
                .controlSize(.large)
                .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isSending)
            }
        }
        .padding(.horizontal, Layout.screenPadding)
        .padding(.vertical, Layout.chipSpacing)
    }

    private func reply(to comment: Comment) {
        editing = nil
        replyingTo = comment
        isComposing = true
    }

    private func edit(_ comment: Comment) {
        replyingTo = nil
        editing = comment
        draft = comment.plainText
        isComposing = true
    }

    private func send() async {
        isSending = true
        defer { isSending = false }
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        let sent: Bool
        if let editing {
            sent = await model.edit(editing, to: text)
        } else {
            sent = await model.send(text, replyingTo: replyingTo)
        }
        if sent {
            draft = ""
            editing = nil
            replyingTo = nil
            isComposing = false
        }
    }
}

/// The report, delete and error dialogs of the comments sheet.
private struct CommentAlerts: ViewModifier {
    @ObservedObject var model: CommentsModel
    @Binding var deleting: Comment?

    func body(content: Content) -> some View {
        content
            .confirmationDialog(
                model.reportRequest?.panel.pageHeader ?? "Report Comment",
                isPresented: Binding(get: { model.reportRequest != nil }, set: { if !$0 { model.reportRequest = nil } }),
                titleVisibility: .visible,
                presenting: model.reportRequest
            ) { request in
                ForEach(request.panel.reasons, id: \.key) { reason in
                    Button(reason.text ?? reason.key) { Task { await model.report(request, reason: reason) } }
                }
                Button("Cancel", role: .cancel) {}
            }
            .confirmationDialog(
                "Delete this comment?",
                isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                titleVisibility: .visible,
                presenting: deleting
            ) { comment in
                Button("Delete", role: .destructive) { Task { await model.delete(comment) } }
            }
            .alert(model.notice ?? "", isPresented: Binding(get: { model.notice != nil }, set: { if !$0 { model.notice = nil } })) {
                Button("OK", role: .cancel) {}
            }
            .alert("That Didn't Work", isPresented: Binding(get: { model.errorText != nil }, set: { if !$0 { model.errorText = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(model.errorText ?? "")
            }
    }
}

private struct CommentRow: View {
    let comment: Comment
    @ObservedObject var model: CommentsModel
    let onReply: (Comment) -> Void
    let onEdit: (Comment) -> Void
    let onDelete: (Comment) -> Void
    @Environment(Router.self) private var router

    private static let heartAvatarSize: CGFloat = 24

    var body: some View {
        HStack(alignment: .top, spacing: Layout.rowSpacing) {
            Avatar(url: comment.avatar, size: Layout.avatarSmall)
            VStack(alignment: .leading, spacing: Layout.rowPadding) {
                if let pinned = comment.pinnedText {
                    Label(pinned, systemImage: "pin.fill")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(.secondary)
                }
                HStack(spacing: 4) {
                    // The creator's name sits on a pill, as on YouTube.
                    Text(comment.author)
                        .foregroundStyle(comment.isCreator ? AnyShapeStyle(Color.white) : AnyShapeStyle(.secondary))
                        .padding(.horizontal, comment.isCreator ? Layout.cardSpacing + 2 : 0)
                        .background(comment.isCreator ? Color.secondary : .clear, in: .capsule)
                    if comment.isVerified {
                        Image(systemName: "checkmark.seal.fill")
                            .accessibilityLabel("Verified")
                    }
                    if let time = comment.time {
                        Text("· \(time)")
                    }
                }
                .font(.footnote)
                .foregroundStyle(.secondary)
                Text(text)
                    .font(.subheadline)
                    .tint(.accentColor)
                    .textSelection(.enabled)
                HStack(spacing: 16) {
                    voteButton(.liked)
                    voteButton(.disliked)
                    if comment.replyParams != nil {
                        Button {
                            onReply(comment)
                        } label: {
                            Text("Reply").frame(minHeight: 44).contentShape(.rect)
                        }
                    }
                    if comment.repliesToken != nil, comment.replies.isEmpty {
                        Button {
                            Task { await model.loadReplies(of: comment) }
                        } label: {
                            Group {
                                if comment.isLoadingReplies {
                                    ProgressView()
                                } else {
                                    Text(comment.repliesLabel)
                                }
                            }
                            .frame(minHeight: 44)
                            .contentShape(.rect)
                        }
                    }
                    if comment.isHearted {
                        ZStack(alignment: .bottomTrailing) {
                            Avatar(url: comment.creatorAvatar, size: Self.heartAvatarSize)
                            Image(systemName: "heart.fill")
                                .font(.system(size: 11))
                                .foregroundStyle(.red)
                                .offset(x: 3, y: 3)
                        }
                        .accessibilityElement()
                        .accessibilityLabel(comment.heartLabel ?? "Hearted by the creator")
                    }
                }
                .font(.footnote.weight(.medium))
                .foregroundStyle(.tint)
                .buttonStyle(ZoomPressStyle())
                .foregroundStyle(.secondary)
                .sensoryFeedback(.impact(weight: .light), trigger: comment.vote)
            }
        }
        .contextMenu {
            Button("Copy", systemImage: "doc.on.doc") {
                UIPasteboard.general.string = comment.plainText
            }
            if comment.editParams != nil {
                Button("Edit", systemImage: "pencil") { onEdit(comment) }
            }
            if comment.deleteAction != nil {
                Button("Delete", systemImage: "trash", role: .destructive) { onDelete(comment) }
            }
            if comment.reportParams != nil {
                Button("Report", systemImage: "flag") { Task { await model.startReport(comment) } }
            }
        }
        .listRowSeparator(.hidden)
    }

    /// Links open in the app, and a time like 1:23 jumps there in the video.
    private var text: AttributedString {
        if let edited = comment.editedText { return AttributedString(edited) }
        var out = AttributedString()
        for run in comment.runs {
            switch run {
            case .text(let text):
                out += AttributedString(text)
            case .link(let text, let url):
                var part = AttributedString(text)
                part.link = url
                out += part
            case .timestamp(let text, let seconds, let videoId):
                var part = AttributedString(text)
                if let id = videoId ?? router.current?.videoId {
                    part.link = URL(string: "https://www.youtube.com/watch?v=\(id)&t=\(Int(seconds))s")
                }
                out += part
            }
        }
        return out
    }

    /// The count sits by the thumb up only, as YouTube shows no dislike count.
    private func voteButton(_ side: CommentVoteState) -> some View {
        let isOn = comment.vote == side
        let isLike = side == .liked
        let symbol = isLike ? "hand.thumbsup" : "hand.thumbsdown"
        return Button {
            Task { await model.vote(comment, side) }
        } label: {
            Label {
                if isLike { Text(isOn ? comment.likeCountLiked : comment.likeCount) }
            } icon: {
                Image(systemName: isOn ? symbol + ".fill" : symbol)
                    .glyphMotion(isOn ? .pop : .deflate, trigger: isOn)
            }
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(.rect)
        }
        .accessibilityLabel(isLike ? "Like" : "Dislike")
        .accessibilityValue(isLike ? (isOn ? comment.likeCountLiked : comment.likeCount) : "")
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}
