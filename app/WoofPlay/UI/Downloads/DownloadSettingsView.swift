import AVFoundation
import Combine
import MPVKit
import Network
import SwiftUI
import SwiftyTube
import UniformTypeIdentifiers

/// The phone's file picker for video and audio files, which go into Downloads.
/// iOS's own picker, not SwiftUI's fileImporter, whose Open button did nothing here. As a copy,
/// iOS fetches the files (iCloud ones too) and hands over finished copies, which are moved in.
@MainActor
final class FilePicker: NSObject, UIDocumentPickerDelegate {
    static let shared = FilePicker()

    /// A long press menu is still closing when its button runs; the picker waits for it.
    private static let retryDelay = 0.1
    private static let maxRetries = 10

    func present(attempt: Int = 0) {
        guard let top = Self.topController() else {
            FileLog.shared.append("downloads", "WARNING", "file picker: no screen to show it on")
            return
        }
        if top.isBeingDismissed, attempt < Self.maxRetries {
            DispatchQueue.main.asyncAfter(deadline: .now() + Self.retryDelay) { self.present(attempt: attempt + 1) }
            return
        }
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: DownloadStore.importTypes, asCopy: true)
        picker.allowsMultipleSelection = true
        picker.delegate = self
        top.present(picker, animated: true)
        FileLog.shared.append("downloads", "INFO", "file picker shown")
    }

    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        FileLog.shared.append("downloads", "INFO", "picked \(urls.count) files")
        DownloadStore.shared.addFiles(urls)
    }

    func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
        FileLog.shared.append("downloads", "INFO", "file picker cancelled")
    }

    private static func topController() -> UIViewController? {
        let scene = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive }
        var top = scene?.keyWindow?.rootViewController
        while let next = top?.presentedViewController { top = next }
        return top
    }
}

/// A torrent in progress: its name, how far along it is, and a button to stop it.
struct TorrentRow: View {
    let job: TorrentStore.Job
    let status: TorrentStore.Status?
    let onCancel: () -> Void

    private var title: String { Self.title(status) }
    private var detail: String { Self.detail(status) }

    /// Also on Library's download card.
    static func title(_ status: TorrentStore.Status?) -> String {
        guard let name = status?.name, !name.isEmpty else { return "Magnet Link" }
        return name
    }

    /// The card shows the percentage on its own, so it leaves it out here.
    static func detail(_ status: TorrentStore.Status?, withPercent: Bool = true) -> String {
        guard let status else { return "Starting" }
        if let error = status.error, !error.isEmpty { return error }
        if status.state == "metadata" { return "Finding the file list · \(status.peers) peers" }
        let rate = ByteCountFormatter.string(fromByteCount: Int64(status.rate), countStyle: .file)
        let speed = "\(rate)/s · \(status.peers) peers"
        return withPercent ? "\(Int(status.progress * 100))% · \(speed)" : speed
    }

    var body: some View {
        HStack(alignment: .center, spacing: Layout.rowSpacing) {
            VStack(alignment: .leading, spacing: Layout.chipSpacing) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(2)
                ProgressView(value: status?.progress ?? 0)
                Text(detail)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            Button("Cancel", systemImage: "xmark.circle.fill", role: .destructive, action: onCancel)
                .labelStyle(.iconOnly)
                .font(.title2)
                .foregroundStyle(.secondary)
        }
    }
}

/// Woof Music's download settings.
struct DownloadSettingsView: View {
    @ObservedObject private var store = DownloadStore.shared
    @AppStorage(DownloadSettings.maxHeightKey) private var maxHeight = 0
    @AppStorage(DownloadSettings.wifiOnlyKey) private var wifiOnly = false
    @AppStorage(DownloadSettings.adjacentKey) private var adjacent = 0

    private static let heights = [1080, 720, 480, 360]

    var body: some View {
        List {
            Section {
                NavigationLink {
                    DownloadsView()
                } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(ByteCountFormatter.string(fromByteCount: store.storageBytes, countStyle: .file))
                            .font(.title2.weight(.bold))
                        Text("\(store.items.count) offline \(store.items.count == 1 ? "video" : "videos")")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, Layout.chipSpacing)
                }
            }
            Section {
                Picker(selection: $maxHeight) {
                    Text("Same as Player").tag(0)
                    ForEach(Self.heights, id: \.self) { Text("\($0)p").tag($0) }
                } label: {
                    Label("Download Quality", systemImage: "sparkles.tv")
                }
                Toggle(isOn: $wifiOnly) {
                    Label("Wi-Fi Only", systemImage: "wifi")
                }
                Picker(selection: $adjacent) {
                    Text("Off").tag(0)
                    ForEach(1...3, id: \.self) { Text("\($0) Each Side").tag($0) }
                } label: {
                    Label("Adjacent Episodes", systemImage: "list.number")
                }
            } header: {
                Text("Preferences")
            } footer: {
                Text("Adjacent Episodes also saves the videos before and after the one you download from a playlist. Wi-Fi Only blocks downloads on cellular data.")
            }
        }
        .navigationTitle("Downloads")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
    }
}
