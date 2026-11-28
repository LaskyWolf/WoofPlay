import SwiftUI
import SwiftyTube

enum SyncError: LocalizedError {
    case badCode, unknownCode, noAnswer, keychain

    var errorDescription: String? {
        switch self {
        case .badCode: "A sync code has 16 letters and numbers. Check it and try again."
        case .unknownCode: "Woof Cloud doesn’t know this code. Check it and try again."
        case .noAnswer: "Woof Cloud didn’t answer. Check your internet connection, then try again."
        case .keychain: "WoofPlay couldn’t use this iPhone’s Keychain. Restart your iPhone, then try again."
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

    @ObservationIgnored private var making: Task<String, Error>?
    /// A new code the Keychain refused. Trying again saves this one instead of making another account.
    @ObservationIgnored private var unsaved: String?

    private static let store = SecureStore(service: "com.laskywolf.woofplay.sync")
    private static let codeKey = "code"
    private static let lastUseKey = "syncLastUse"
    private static let server = URL(string: "https://woof-cloud.wolflasky.workers.dev/api/sync")!
    /// Keeps no cookies, and nothing on the phone's storage: one answer holds the code.
    private static let network = URLSession(configuration: .ephemeral)
    private static let timeout: TimeInterval = 15
    private static let keepAlivePause: TimeInterval = 7 * 24 * 60 * 60
    private static let length = 16

    private struct NewAccount: Decodable {
        let code: String
    }

    private init() {
        code = try? Self.savedCode()
    }

    /// The saved code, or a new one from Woof Cloud. Every request makes an account there,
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
        if let saved = try Self.savedCode() {
            code = saved
            return saved
        }
        if unsaved == nil {
            let data = try await send("accounts", method: "POST")
            guard let answer = try? JSONDecoder().decode(NewAccount.self, from: data),
                  let new = Self.normalized(answer.code) else { throw SyncError.noAnswer }
            unsaved = new
        }
        // Someone who went back may have entered their own code while this one was being made.
        if let code { return code }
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

    /// Woof Cloud deletes an account that no app has used for 6 months, and any request counts as use.
    // ponytail: doesn't notice an account that's already deleted, and nothing is stored there yet. Syncing must handle that 401.
    func keepAlive() async {
        let lastUse = UserDefaults.standard.object(forKey: Self.lastUseKey) as? Date ?? .distantPast
        guard let code, Date.now.timeIntervalSince(lastUse) > Self.keepAlivePause else { return }
        guard (try? await send("blobs", code: code)) != nil else { return }
        UserDefaults.standard.set(Date.now, forKey: Self.lastUseKey)
    }

    private func save(_ new: String) throws {
        do {
            try Self.store.save(Data(new.utf8), for: Self.codeKey)
        } catch {
            throw SyncError.keychain
        }
        code = new
        // The pause belongs to the code before this one.
        UserDefaults.standard.removeObject(forKey: Self.lastUseKey)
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

    private func send(_ path: String, method: String = "GET", code: String? = nil) async throws -> Data {
        var request = URLRequest(url: Self.server.appending(path: path))
        request.httpMethod = method
        request.timeoutInterval = Self.timeout
        if let code { request.setValue("Bearer \(code)", forHTTPHeaderField: "Authorization") }
        // No redirects, so the code can't be sent on to another server.
        guard let (data, response) = try? await Self.network.data(for: request, delegate: NoRedirects()),
              let status = (response as? HTTPURLResponse)?.statusCode else { throw SyncError.noAnswer }
        switch status {
        case 200..<300: return data
        case 401: throw SyncError.unknownCode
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

/// Settings › Sync: shows and saves the code, makes one, or takes one from another Woof app.
struct SyncSettingsView: View {
    @State private var entry = ""
    @State private var work: Work?
    @State private var isSaving = false
    @State private var isCopied = false
    @State private var confirmsChange = false
    @State private var makeError: String?
    @State private var entryError: String?
    private let sync = SyncAccount.shared

    private enum Work {
        case making, checking
    }

    var body: some View {
        List {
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
                } else {
                    workingButton("Make a Code", .making) {
                        run(.making) { _ = try await sync.makeCode() } failed: { makeError = $0 }
                    }
                }
                if let makeError { errorRow(makeError) }
            } header: {
                Text("Your Sync Code")
            } footer: {
                Text("Your settings don’t sync yet. Keep the code for when they do. Anyone who has it can open your synced data, and if you lose it, nobody can get it back for you. Woof Cloud deletes a code that no Woof app has used for 6 months.")
            }
            Section {
                TextField("XXXX-XXXX-XXXX-XXXX", text: $entry)
                    .font(.body.monospaced())
                    .syncCodeKeyboard()
                    .onSubmit(checkEntry)
                    .accessibilityLabel("Sync code")
                workingButton("Use This Code", .checking, action: checkEntry)
                    .disabled(entry.isEmpty)
                if let entryError { errorRow(entryError) }
            } header: {
                Text(sync.code == nil ? "Already Have a Code?" : "Use Another Code")
            } footer: {
                Text("You’ll find it in the settings of your other Woof apps.")
            }
        }
        .navigationTitle("Sync")
        .navigationBarTitleDisplayMode(.inline)
        .saveCodeSheet(isPresented: $isSaving, code: sync.code) {}
        .alert("Replace your sync code?", isPresented: $confirmsChange) {
            Button("Cancel", role: .cancel) {}
            Button("Replace Code", role: .destructive, action: useEntry)
        } message: {
            Text("Save your current code first. WoofPlay won’t keep it, and nobody can get it back for you.")
        }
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
