import SwiftUI
import SwiftyTube

enum SyncError: LocalizedError {
    case badCode, unknownCode, noAnswer, keychain, tooLarge, busy, unreadable

    var errorDescription: String? {
        switch self {
        case .badCode: "A sync code has 16 letters and numbers. Check it and try again."
        case .unknownCode: "Woof Cloud doesn’t know this code. Check it and try again."
        case .noAnswer: "Woof Cloud didn’t answer. Check your internet connection, then try again."
        case .keychain: "WoofPlay couldn’t use this iPhone’s Keychain. Restart your iPhone, then try again."
        case .tooLarge: "One week of your recap history is too big for Woof Cloud. It’s still on this iPhone, and the other weeks synced."
        case .busy: "Another device kept syncing at the same time. Try again in a minute."
        case .unreadable: "WoofPlay couldn’t read some of your synced data, so it left it alone. Update WoofPlay on all your devices, then try again."
        }
    }
}

/// The person's sync code. It's the only key to their Woof Cloud account, so it works like a password:
/// it lives in the Keychain, goes only to Woof Cloud, and never into an address, a log or Diagnostics.
@MainActor @Observable
final class SyncAccount {
    static let shared = SyncAccount()

    /// Written as XXXX-XXXX-XXXX-XXXX.
    private(set) var code: String?
    /// Woof Cloud doesn't know the code any more, so what was synced with it is gone.
    private(set) var isLost = false

    @ObservationIgnored private var making: Task<String, Error>?
    /// A new code the Keychain refused. Trying again saves this one instead of making another account.
    @ObservationIgnored private var unsaved: String?

    private static let store = SecureStore(service: "com.laskywolf.woofplay.sync")
    private static let codeKey = "code"
    private static let server = URL(string: "https://woof-cloud.wolflasky.workers.dev/api/sync")!
    /// Keeps no cookies, and nothing on the phone's storage: one answer holds the code.
    private static let network = URLSession(configuration: .ephemeral)
    private static let timeout: TimeInterval = 15
    private static let length = 16

    private struct NewAccount: Decodable {
        let code: String
    }

    private init() {
        code = try? Self.savedCode()
    }

    /// The saved code, or a new one from Woof Cloud if there's none or it's lost. Every request makes an account there,
    /// so a second call waits for the first, and closing the page doesn't stop it.
    func makeCode() async throws -> String {
        if let making { return try await making.value }
        let task = Task { try await makeAndSave() }
        making = task
        defer { making = nil }
        return try await task.value
    }

    private func makeAndSave() async throws -> String {
        // Asks the Keychain again: if it can't be read, a new code must not replace one that may be in it.
        // Only a lost code can be replaced.
        let lost = isLost ? code : nil
        if let saved = try Self.savedCode(), saved != lost {
            code = saved
            return saved
        }
        if unsaved == nil {
            let data = try await send("accounts", method: "POST").data
            guard let answer = try? JSONDecoder().decode(NewAccount.self, from: data),
                  let new = Self.normalized(answer.code) else { throw SyncError.noAnswer }
            unsaved = new
        }
        // Someone who went back may have entered their own code while this one was being made.
        if let code, code != lost { return code }
        guard let new = unsaved else { throw SyncError.noAnswer }
        try save(new)
        unsaved = nil
        return new
    }

    /// Keeps a typed code, but only once Woof Cloud says it exists.
    func use(_ typed: String) async throws {
        guard let typedCode = Self.normalized(typed) else { throw SyncError.badCode }
        _ = try await send("blobs", code: typedCode)
        try save(typedCode)
    }

    /// Syncing finds out. The answer may be about a code that's been replaced since.
    func markLost(_ isLost: Bool, code: String) {
        if code == self.code { self.isLost = isLost }
    }

    private func save(_ new: String) throws {
        do {
            try Self.store.save(Data(new.utf8), for: Self.codeKey)
        } catch {
            throw SyncError.keychain
        }
        code = new
        isLost = false
    }

    private static func savedCode() throws -> String? {
        do {
            return String(decoding: try store.load(for: codeKey), as: UTF8.self)
        } catch SecureStoreError.notFound {
            return nil
        } catch {
            throw SyncError.keychain
        }
    }

    /// Throws for every status that isn't a success or in `accepted`.
    func send(
        _ path: String, method: String = "GET", code: String? = nil, body: Data? = nil, accepting accepted: Set<Int> = []
    ) async throws -> (data: Data, status: Int) {
        var request = URLRequest(url: Self.server.appending(path: path))
        request.httpMethod = method
        request.timeoutInterval = Self.timeout
        if let body {
            request.httpBody = body
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        if let code { request.setValue("Bearer \(code)", forHTTPHeaderField: "Authorization") }
        // No redirects, so the code can't be sent on to another server.
        guard let (data, response) = try? await Self.network.data(for: request, delegate: NoRedirects()),
              let status = (response as? HTTPURLResponse)?.statusCode else { throw SyncError.noAnswer }
        if (200..<300).contains(status) || accepted.contains(status) { return (data, status) }
        switch status {
        case 401: throw SyncError.unknownCode
        case 413: throw SyncError.tooLarge
        default: throw SyncError.noAnswer
        }
    }

    /// Woof Cloud's own clean-up: any spacing and case, and O, I and L read as 0, 1 and 1. Nil unless 16 characters are left.
    static func normalized(_ typed: String) -> String? {
        let characters = Array(typed.uppercased()
            .filter { $0.isASCII && ($0.isLetter || $0.isNumber) }
            .replacingOccurrences(of: "O", with: "0")
            .replacingOccurrences(of: "I", with: "1")
            .replacingOccurrences(of: "L", with: "1"))
        guard characters.count == length else { return nil }
        return stride(from: 0, to: length, by: 4)
            .map { String(characters[$0..<($0 + 4)]) }
            .joined(separator: "-")
    }

    /// Two groups on each line.
    static func onTwoLines(_ code: String) -> String { "\(code.prefix(9))\n\(code.suffix(9))" }

    /// Read out one character at a time.
    static func spoken(_ code: String) -> String {
        "Sync code, " + code.filter { $0 != "-" }.map(String.init).joined(separator: " ")
    }

    static func selfCheck() {
        assert(normalized("w00f dem0-c0de 2026") == "W00F-DEM0-C0DE-2026")
        assert(normalized("WOOF-DEMO-CODE-2O26") == "W00F-DEM0-C0DE-2026")
        assert(normalized("iLiL 1111 1111 1111") == "1111-1111-1111-1111")
        assert(normalized("W00F-DEM0-C0DE") == nil)
        assert(normalized("W00F-DEM0-C0DE-2026-7") == nil)
        assert(normalized(String(repeating: "é", count: length)) == nil)
        assert(spoken("A1-B2") == "Sync code, A 1 B 2")
        assert(onTwoLines("W00F-DEM0-C0DE-2026") == "W00F-DEM0\nC0DE-2026")
    }
}

extension View {
    /// The keyboard for typing a sync code.
    func syncCodeKeyboard() -> some View {
        keyboardType(.asciiCapable)
            .textInputAutocapitalization(.characters)
            .autocorrectionDisabled()
            .submitLabel(.continue)
    }

    /// Asks before making a code. Each new code is a separate account, so two apps with their own codes don't sync together.
    func newCodeAlert(isPresented: Binding<Bool>, onUse: @escaping () -> Void, onMake: @escaping () -> Void) -> some View {
        alert("Does another Woof app have a code?", isPresented: isPresented) {
            Button("Use That Code", action: onUse)
                .keyboardShortcut(.defaultAction)
            Button("Make a New Code", action: onMake)
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("One code works in every Woof app. To find it in Woof Music, open Settings, tap your account, then Settings Sync. A new code would be separate from that one.")
        }
    }

    /// The share sheet for a sync code. `onSave` runs only if the code was really saved or sent somewhere.
    func saveCodeSheet(isPresented: Binding<Bool>, code: String?, onSave: @escaping () -> Void) -> some View {
        sheet(isPresented: isPresented) {
            if let code {
                SaveCodeSheet(code: code) { didSave in
                    isPresented.wrappedValue = false
                    if didSave { onSave() }
                }
                .presentationDetents([.medium, .large])
                .ignoresSafeArea()
            }
        }
    }
}

/// A `ShareLink` can't say whether the person saved anything or closed the sheet.
private struct SaveCodeSheet: UIViewControllerRepresentable {
    let code: String
    let onFinish: (Bool) -> Void

    private static let file = URL.temporaryDirectory.appending(path: "Woof Sync Code.txt")

    func makeUIViewController(context: Context) -> UIActivityViewController {
        let text = "Woof sync code: \(code)\n\nKeep it private. Anyone who has it can open your synced data.\n"
        // A file, so the sheet also offers Save to Files. It's deleted when the sheet closes.
        var item: Any = text
        if (try? Data(text.utf8).write(to: Self.file, options: [.atomic, .completeFileProtection])) != nil { item = Self.file }
        let sheet = UIActivityViewController(activityItems: [item], applicationActivities: nil)
        sheet.completionWithItemsHandler = { _, isDone, _, _ in onFinish(isDone) }
        return sheet
    }

    func updateUIViewController(_ sheet: UIActivityViewController, context: Context) {}

    static func dismantleUIViewController(_ sheet: UIActivityViewController, coordinator: ()) {
        try? FileManager.default.removeItem(at: file)
    }
}

/// Settings › the account page › Recap Sync: shows and saves the code, makes one, or takes one from another Woof app.
struct SyncSettingsView: View {
    @State private var entry = ""
    @State private var work: Work?
    @State private var isSaving = false
    @State private var isCopied = false
    @State private var confirmsChange = false
    @State private var confirmsNew = false
    @State private var asksForCode = false
    @FocusState private var isEntering: Bool
    @State private var makeError: String?
    @State private var entryError: String?
    private let sync = SyncAccount.shared
    private let watchSync = WatchSync.shared

    private enum Work {
        case making, checking
    }

    var body: some View {
        List {
            codeSection
            if sync.code != nil { status }
            entrySection
        }
        .navigationTitle("Recap Sync")
        .navigationBarTitleDisplayMode(.inline)
        .newCodeAlert(isPresented: $asksForCode, onUse: { isEntering = true }, onMake: makeCode)
        .alert("Replace your lost code?", isPresented: $confirmsNew) {
            Button("Cancel", role: .cancel) {}
            Button("Make a New Code", action: makeCode)
        } message: {
            Text("WoofPlay won’t keep the old one. If another Woof app has a newer code, use that one instead.")
        }
        .saveCodeSheet(isPresented: $isSaving, code: sync.code) {}
        .alert("Replace your sync code?", isPresented: $confirmsChange) {
            Button("Cancel", role: .cancel) {}
            Button("Replace Code", role: .destructive, action: useEntry)
        } message: {
            Text("Save your current code first. WoofPlay won’t keep it, and nobody can get it back for you.")
        }
    }

    @ViewBuilder
    private var codeSection: some View {
        Section {
            if let code = sync.code {
                Text(code)
                    .font(.title3.monospaced().weight(.semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, Layout.chipSpacing)
                    .accessibilityLabel(SyncAccount.spoken(code))
                Button("Save Code", systemImage: "square.and.arrow.up") { isSaving = true }
                Button(isCopied ? "Copied" : "Copy Code", systemImage: isCopied ? "checkmark" : "doc.on.doc") {
                    UIPasteboard.general.string = code
                    isCopied = true
                }
                if sync.isLost { workingButton("Make a New Code", .making) { confirmsNew = true } }
            } else {
                workingButton("Make a Code", .making) { asksForCode = true }
            }
            if let makeError { errorRow(makeError) }
        } header: {
            Text("Your Sync Code")
        } footer: {
            Text(sync.isLost
                ? "Woof Cloud doesn’t know this code any more. Your recap history is still on this iPhone. Make a new code to sync it again, then enter that code on your other devices."
                : "One code works in every Woof app. Anyone who has this code can open your synced data, and if you lose it, nobody can get it back for you. Woof Cloud deletes a code that no Woof app has used for 6 months.")
        }
    }

    @ViewBuilder
    private var entrySection: some View {
        Section {
            TextField("XXXX-XXXX-XXXX-XXXX", text: $entry)
                .font(.body.monospaced())
                .syncCodeKeyboard()
                .focused($isEntering)
                .onSubmit(checkEntry)
                .accessibilityLabel("Sync code")
            workingButton("Use This Code", .checking, action: checkEntry)
                .disabled(entry.isEmpty)
            if let entryError { errorRow(entryError) }
        } header: {
            Text(sync.code == nil ? "Already Have a Code?" : "Use Another Code")
        } footer: {
            Text("If another Woof app has a different code, use one of them in both. To find it in Woof Music, open Settings, tap your account, then Settings Sync.")
        }
    }

    private var status: some View {
        Section {
            LabeledContent("Recap and Badges") {
                if watchSync.state == .syncing { ProgressView() } else { Text(watchSync.summary) }
            }
            Button("Sync Now", systemImage: "arrow.triangle.2.circlepath") { watchSync.start(force: true) }
                .disabled(watchSync.state == .syncing)
            if case .failed(let message) = watchSync.state { errorRow(message) }
        } header: {
            Text("What Syncs")
        } footer: {
            Text("Your recap history, which your badges come from, syncs for the account you’re using on every device with this code. It’s encrypted before it leaves your iPhone. Settings, downloads and sign-ins don’t sync.")
        }
    }

    private func makeCode() {
        run(.making) {
            _ = try await sync.makeCode()
            isCopied = false
        } failed: { makeError = $0 }
    }

    private func workingButton(_ title: String, _ kind: Work, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Text(title)
                Spacer(minLength: Layout.chipSpacing)
                if work == kind { ProgressView() }
            }
        }
        .disabled(work != nil)
    }

    private func errorRow(_ message: String) -> some View {
        Label(message, systemImage: "exclamationmark.triangle")
            .font(.footnote)
            .foregroundStyle(.secondary)
    }

    private func checkEntry() {
        guard !entry.isEmpty, work == nil else { return }
        if SyncAccount.normalized(entry) == nil {
            entryError = SyncError.badCode.localizedDescription
        } else if sync.code == nil {
            useEntry()
        } else {
            confirmsChange = true
        }
    }

    private func useEntry() {
        run(.checking) {
            try await sync.use(entry)
            entry = ""
            isCopied = false
        } failed: { entryError = $0 }
    }

    private func run(_ kind: Work, _ request: @escaping () async throws -> Void, failed: @escaping (String) -> Void) {
        guard work == nil else { return }
        work = kind
        makeError = nil
        entryError = nil
        Task {
            do {
                try await request()
            } catch {
                failed(error.localizedDescription)
            }
            work = nil
        }
    }
}

extension WatchSync {
    var summary: String {
        switch state {
        case .idle: "Not Synced Yet"
        case .syncing: "Syncing…"
        case .synced(let date): "Synced \(date.formatted(date: .abbreviated, time: .shortened))"
        case .failed: "Not Synced"
        }
    }
}

/// Woof Music's way to the sync page: a list row that shows the code, in the gold of the pup's name tag.
struct SyncCodeCard: View {
    private let account = SyncAccount.shared
    private let sync = WatchSync.shared

    private var status: (text: String, isProblem: Bool) {
        if account.code == nil { return ("Make a code, or use the one from another Woof app.", false) }
        if account.isLost { return ("This code no longer works. Tap to replace it.", true) }
        if case .failed = sync.state { return (sync.summary, true) }
        return (sync.summary, false)
    }

    var body: some View {
        NavigationLink {
            SyncSettingsView()
        } label: {
            VStack(alignment: .leading, spacing: Layout.cardSpacing) {
                HStack(spacing: Layout.chipSpacing) {
                    // Not the sync arrows: Check for Updates has them, further down the page.
                    Image(systemName: "icloud")
                        .accessibilityHidden(true)
                    Text("Recap Sync")
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right")
                        .accessibilityHidden(true)
                }
                .font(.subheadline.weight(.semibold))
                codeText
                    .font(.bricolage(34, relativeTo: .largeTitle))
                    .monospacedDigit()
                    .lineLimit(2)
                    .minimumScaleFactor(0.5)
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    if status.isProblem {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .accessibilityHidden(true)
                    }
                    Text(status.text)
                }
                .font(.subheadline)
            }
            .foregroundStyle(PupShape.nose)
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, Layout.cardSpacing)
            .contentShape(.rect)
        }
        // The list's own arrow is too faint on gold, so the card has one.
        .navigationLinkIndicatorVisibility(.hidden)
        .listRowBackground(PupShape.gold)
    }

    @ViewBuilder
    private var codeText: some View {
        if let code = account.code {
            Text(verbatim: SyncAccount.onTwoLines(code))
                .accessibilityLabel(SyncAccount.spoken(code))
        } else {
            Text("No code yet")
        }
    }
}
