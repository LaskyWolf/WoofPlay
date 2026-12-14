import SwiftUI
import SwiftyTube

struct SettingsView: View {
    @EnvironmentObject private var session: Session
    @State private var showsDiagnostics = false

    var body: some View {
        List {
            Section {
                NavigationLink {
                    ProfileView()
                } label: {
                    HStack(spacing: Layout.menuRowSpacing) {
                        Avatar(url: session.account?.thumbnailUrl, size: 48)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(session.account?.name ?? "YouTube").font(.headline).lineLimit(1)
                            Text("YouTube").font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                        }
                        if let release = AppUpdate.shared.available {
                            Spacer(minLength: 0)
                            Text("Update \(release.version)")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.tint)
                        }
                    }
                    .padding(.vertical, Layout.cardSpacing)
                }
                // Hidden: a long press opens Diagnostics.
                .simultaneousGesture(LongPressGesture(minimumDuration: 0.8).onEnded { _ in showsDiagnostics = true })
                .sensoryFeedback(.impact(weight: .medium), trigger: showsDiagnostics) { _, isShown in isShown }
                .accessibilityAction(named: "Diagnostics") { showsDiagnostics = true }
            }
            Section("Appearance") {
                settingsRow("Appearance", icon: "paintpalette") { AppearanceSettingsView() }
            }
            Section("Playback") {
                settingsRow("Player", icon: "play.circle") { PlayerSettingsView() }
                settingsRow("Downloads", icon: "arrow.down.to.line") { DownloadSettingsView() }
            }
            Section("Privacy") {
                settingsRow("Privacy", icon: "hand.raised") { PrivacySettingsView() }
            }
            // Last, as in Woof Music.
            Section("Integrations") {
                settingsRow("Integrations", icon: "puzzlepiece.extension") { IntegrationsSettingsView() }
            }
        }
        .listSectionSpacing(.compact)
        .scrollBounceBehavior(.basedOnSize)
        .navigationDestination(isPresented: $showsDiagnostics) { DiagnosticsView() }
        .navigationTitle("Settings")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
    }

    private func settingsRow<Destination: View>(_ title: String, icon: String, @ViewBuilder destination: @escaping () -> Destination) -> some View {
        NavigationLink(destination: destination) {
            Label {
                Text(title)
            } icon: {
                Image(systemName: icon).foregroundStyle(.tint)
            }
        }
    }
}

private struct PlayerSettingsView: View {
    @Environment(Router.self) private var router
    var body: some View {
        List {
            Section {
                Picker(selection: Bindable(router).maxHeight) {
                    ForEach(Router.qualities, id: \.self) { Text("\($0)p").tag($0) }
                } label: {
                    Label {
                        Text("Maximum Quality")
                    } icon: {
                        Image(systemName: "sparkles.tv").glyphMotion(.qualitySparkle, trigger: router.maxHeight)
                    }
                }
                Toggle(isOn: Bindable(router).autoplay) {
                    Label {
                        Text("Autoplay")
                    } icon: {
                        Image(systemName: "play.square.stack").glyphMotion(router.autoplay ? .nextCard : .pop, trigger: router.autoplay)
                    }
                }
                Toggle("Picture in Picture", systemImage: "pip", isOn: Bindable(router).allowsPictureInPicture)
                Toggle("Stable Volume", systemImage: "speaker.wave.2", isOn: Bindable(router).stableVolume)
            } footer: {
                Text("Autoplay starts the first Up Next video when one ends. Picture in Picture keeps the video in a small window when you leave the app. Stable Volume evens out loud and quiet parts, so you don't have to keep changing the volume.")
            }
        }
        .navigationTitle("Player")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// Services from outside YouTube. Each footer says what it receives.
private struct IntegrationsSettingsView: View {
    @Environment(Router.self) private var router
    @AppStorage(DislikeCounts.enabledKey) private var showsDislikeCounts = true
    @AppStorage(DeArrow.enabledKey) private var usesDeArrow = false

    var body: some View {
        List {
            Section {
                NavigationLink {
                    SponsorBlockSettingsView()
                } label: {
                    LabeledContent {
                        Text(router.usesSponsorBlock ? "On" : "Off")
                    } label: {
                        Label {
                            Text("SponsorBlock")
                        } icon: {
                            Image(systemName: "forward.end").glyphMotion(router.usesSponsorBlock ? .dashAhead : .pop, trigger: router.usesSponsorBlock)
                        }
                    }
                }
                NavigationLink(destination: WatchTogetherView()) {
                    Label {
                        Text("Watch Together")
                    } icon: {
                        Image(systemName: "person.2.wave.2").foregroundStyle(.tint)
                    }
                }
            }
            Section {
                Toggle("Community Titles", systemImage: "text.badge.checkmark", isOn: $usesDeArrow)
            } footer: {
                Text("Uses DeArrow's community titles and thumbnails in place of the originals. Its title list receives part of a code shared by many videos. Its thumbnail server receives the ID of each video with a new thumbnail, also in Incognito.")
            }
            Section {
                Toggle(isOn: $showsDislikeCounts) {
                    Label {
                        Text("Dislike Counts")
                    } icon: {
                        Image(systemName: "hand.thumbsdown").glyphMotion(showsDislikeCounts ? .dislike : .rise, trigger: showsDislikeCounts)
                    }
                }
            } footer: {
                Text("YouTube hides these numbers. They are estimates from Return YouTube Dislike, which receives the ID of each video you open or see in a feed.")
            }
            TVLinkSection()
        }
        .navigationTitle("Integrations")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// What this iPhone and YouTube keep of your searches and viewing.
private struct PrivacySettingsView: View {
    @AppStorage(SearchSettings.tracksHistoryKey) private var tracksSearchHistory = true
    @AppStorage(SearchSettings.tracksWatchHistoryKey) private var tracksWatchHistory = true
    @State private var confirmsDelete = false
    @State private var deleteResult: String?

    var body: some View {
        List {
            Section {
                toggleRow("Track Search History", icon: "magnifyingglass", isOn: $tracksSearchHistory)
                toggleRow("Track Watch History", icon: "clock.arrow.circlepath", isOn: $tracksWatchHistory)
            } footer: {
                Text("When off, searches aren't saved, and videos you watch don't reach your YouTube history, this iPhone's resume points, or your Woof Recap and badges.")
            }
            Section {
                Button("Delete Recap History", role: .destructive) { confirmsDelete = true }
                    .confirmationDialog("Delete this account’s recap history?", isPresented: $confirmsDelete, titleVisibility: .visible) {
                        Button("Delete Recap History", role: .destructive, action: deleteRecapHistory)
                    } message: {
                        Text("Your badges go too. You can’t undo this.")
                    }
            } footer: {
                Text(deleteResult ?? "Deletes what WoofPlay saved for this account’s Woof Recap and badges, including what it read from your YouTube history. They start again from now, and videos from other apps count again from tomorrow. With Sync on, your other devices delete theirs the next time they sync. Your history on YouTube stays.")
            }
        }
        .navigationTitle("Privacy")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func deleteRecapHistory() {
        let storage = ProfileStorage.active
        Task {
            do {
                try await WatchLog.shared.clear(storage)
                deleteResult = "Your recap history was deleted from this iPhone."
                WatchSync.shared.start(force: true)
            } catch {
                deleteResult = "Your recap history wasn’t deleted. Restart WoofPlay, then try again."
                FileLog.shared.append("recap", "ERROR", "The watch log wasn't cleared: \(error.localizedDescription)")
            }
        }
    }

    private func toggleRow(_ title: String, icon: String, isOn: Binding<Bool>) -> some View {
        Toggle(isOn: isOn) {
            Label {
                Text(title)
            } icon: {
                Image(systemName: icon).foregroundStyle(.tint)
            }
        }
    }
}

private struct AppearanceSettingsView: View {
    @EnvironmentObject private var settings: AppSettings

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 14), count: 6)

    var body: some View {
        List {
            Section {
                Picker(selection: $settings.themeMode) {
                    ForEach(ThemeMode.allCases) { Text($0.rawValue).tag($0) }
                } label: {
                    Label {
                        Text("Theme Mode")
                    } icon: {
                        MorphingGlyph(systemName: settings.themeMode.symbol)
                            .glyphMotion(settings.themeMode == .dark ? .moonRise : .sunRise, trigger: settings.themeMode)
                    }
                }
            } header: {
                Text("Theme")
            } footer: {
                Text("Choose how the app follows your device appearance.")
            }

            Section {
                LazyVGrid(columns: columns, spacing: 14) {
                    ForEach(AccentPreset.all) { preset in
                        Button {
                            settings.accentName = preset.name
                            applyAppIcon(of: preset)
                        } label: {
                            ZStack {
                                Circle()
                                    .fill(preset.color)
                                    .frame(width: 34, height: 34)
                                if settings.accentName == preset.name {
                                    Image(systemName: "checkmark")
                                        .font(.system(size: 13, weight: .bold))
                                        .foregroundStyle(.white)
                                }
                            }
                            .frame(minHeight: 44)
                            .contentShape(.rect)
                        }
                        .buttonStyle(ZoomPressStyle())
                        .accessibilityLabel(preset.name)
                    }
                }
                .padding(.vertical, 4)
            } header: {
                Text("Accent Color")
            } footer: {
                Text("Applies to buttons, highlights, selected items, and the app icon.")
            }

            Section("Library") {
                Picker(selection: $settings.libraryLayout) {
                    ForEach(LibraryLayout.allCases) { Text($0.rawValue).tag($0) }
                } label: {
                    Label("Library Layout", systemImage: settings.libraryLayout.symbol)
                }
            }

            Section {
                Picker(selection: $settings.startTab) {
                    ForEach(AppTab.startTabs, id: \.self) { Text($0.title).tag($0) }
                } label: {
                    Label("Start On", systemImage: "rectangle.portrait.on.rectangle.portrait")
                }
                Toggle(isOn: $settings.leftHandedTabBar) {
                    Label("Left-Handed Tab Bar", systemImage: "hand.point.left")
                }
            } header: {
                Text("General")
            } footer: {
                Text("Start On is the tab the app opens on. Left-Handed puts Search on the left, nearer your thumb; Home, Library and Subs keep their order.")
            }
        }
        .id(settings.accentName)
        .navigationTitle("Appearance")
        .navigationBarTitleDisplayMode(.inline)
    }

    /// iOS shows its own message when the icon changes.
    private func applyAppIcon(of preset: AccentPreset) {
        let application = UIApplication.shared
        guard application.supportsAlternateIcons, application.alternateIconName != preset.alternateIconName else { return }
        application.setAlternateIconName(preset.alternateIconName)
    }
}

/// Links a TV once with its code. The player's menu then offers to play there.
private struct TVLinkSection: View {
    @State private var code = ""
    @State private var isWorking = false
    @State private var errorText: String?
    private let link = TVLink.shared

    var body: some View {
        Section {
            if let screen = link.screen {
                LabeledContent {
                    Text(screen.name)
                } label: {
                    Label {
                        Text("TV")
                    } icon: {
                        Image(systemName: "tv").foregroundStyle(.tint)
                    }
                }
                Button("Forget \(screen.name)", role: .destructive) { link.forget() }
            } else {
                TextField("TV Code", text: $code)
                    .keyboardType(.numberPad)
                    .textContentType(.oneTimeCode)
                Button {
                    pair()
                } label: {
                    HStack {
                        Text("Link TV")
                        Spacer(minLength: Layout.chipSpacing)
                        if isWorking { ProgressView() }
                    }
                }
                .disabled(code.filter(\.isNumber).isEmpty || isWorking)
            }
            if let errorText {
                Label(errorText, systemImage: "exclamationmark.triangle")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        } header: {
            Text("TV")
        } footer: {
            Text(link.screen == nil
                ? "In SmartTube, open Settings, then Remote Control. In YouTube on the TV, open Settings, then Link with TV Code."
                : "Play on TV appears in the player's menu. Open YouTube or SmartTube on the TV first.")
        }
    }

    private func pair() {
        isWorking = true
        errorText = nil
        Task {
            do {
                try await link.pair(code: code)
                code = ""
            } catch {
                errorText = error.localizedDescription
            }
            isWorking = false
        }
    }
}
