import SwiftUI
import SwiftyTube

/// Woof Music's account page: picture, name and email, Woof Recap, the badges, Recap Sync,
/// the accounts saved on this phone and the app's version.
struct ProfileView: View {
    @EnvironmentObject private var session: Session
    @Environment(Router.self) private var router
    @State private var confirmsSignOut = false
    @State private var choosesPlatform = false
    @State private var adding: AccountPlatform?
    @ObservedObject private var downloads = DownloadStore.shared
    @ObservedObject private var twitch = TwitchAccount.shared
    @State private var twitchAvatar: String?
    @State private var isEditingPicture = false
    @State private var recap = RecapShelf()

    var body: some View {
        List {
            profileHeader
            if let email = session.account?.email {
                Section {
                    LabeledContent("Email", value: email)
                }
            }
            RecapSections(shelf: recap)
            Section {
                SyncCodeCard()
            } header: {
                Text("Sync")
            }
            accountsSection
            Section {
                Button("Sign Out", role: .destructive) { confirmsSignOut = true }
                    .disabled(!downloads.active.isEmpty)
            }
            appSection
        }
        .listSectionSpacing(.compact)
        .recapShelf(recap)
        .navigationTitle("Profile")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $adding) { platform in
            switch platform {
            case .youTube: AddAccountSheet()
            case .twitch: TwitchSignInView()
            }
        }
        .task(id: twitch.login) {
            await twitch.restore()
            if let login = twitch.login { twitchAvatar = await Twitch.avatars([login])[login] }
        }
        .sheet(isPresented: $isEditingPicture, onDismiss: { Task { await session.loadAccount() } }) {
            NavigationStack {
                ProfilePictureWebView()
                    .ignoresSafeArea(edges: .bottom)
                    .navigationTitle("YouTube Studio")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Done") { isEditingPicture = false }
                        }
                    }
            }
        }
        .confirmationDialog("Which account do you want to sign out of?", isPresented: $confirmsSignOut, titleVisibility: .visible) {
            Button("\(session.account?.name ?? "YouTube") · YouTube", role: .destructive) {
                router.close()
                Task { await session.signOut() }
            }
            if twitch.isSignedIn {
                Button("\(twitch.login ?? "Twitch") · Twitch", role: .destructive) {
                    twitch.signOut()
                    TwitchLive.shared.clear()
                }
            }
        }
    }

    @ViewBuilder
    private var profileHeader: some View {
        Section {
            VStack(spacing: 10) {
                Button {
                    isEditingPicture = true
                } label: {
                    Avatar(url: session.account?.thumbnailUrl, size: 96).overlay(alignment: .bottomTrailing) {
                        Image(systemName: "pencil")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundStyle(.primary)
                            .frame(width: 32, height: 32)
                            .glassEffect(.regular, in: .circle)
                    }
                }
                .buttonStyle(ZoomPressStyle())
                .accessibilityLabel("Change Profile Picture")
                Text(session.account?.name ?? "YouTube").font(.title2.bold())
                if let handle = session.account?.channelHandle {
                    Text(handle).font(.subheadline).foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity)
            .listRowBackground(Color.clear)
        }
    }

    @ViewBuilder
    private var accountsSection: some View {
        Section {
            ForEach(session.accounts) { saved in
                Button {
                    guard saved.id != session.currentAccountId else { return }
                    router.close()
                    Task { await session.switchTo(saved) }
                } label: {
                    HStack(spacing: Layout.rowSpacing) {
                        Avatar(url: saved.thumbnailUrl, size: 32)
                        Text(saved.name).foregroundStyle(.primary).lineLimit(1)
                        Spacer(minLength: 0)
                        if saved.id == session.currentAccountId {
                            Image(systemName: "checkmark").foregroundStyle(.tint)
                        }
                    }
                    .contentShape(.rect)
                }
                .accessibilityAddTraits(saved.id == session.currentAccountId ? .isSelected : [])
            }
            // Shown only: Twitch holds one account, and Sign Out below removes it.
            if twitch.isSignedIn {
                HStack(spacing: Layout.rowSpacing) {
                    Avatar(url: twitchAvatar, size: 32)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(twitch.login ?? "Signed In").lineLimit(1)
                        Text(AccountPlatform.twitch.rawValue).font(.caption).foregroundStyle(.secondary)
                    }
                }
                .accessibilityElement(children: .combine)
            }
            Button("Add Account", systemImage: "person.badge.plus") { choosesPlatform = true }
                .confirmationDialog("Add an account from", isPresented: $choosesPlatform, titleVisibility: .visible) {
                    ForEach(AccountPlatform.allCases) { platform in
                        // Twitch holds one account at a time.
                        if platform != .twitch || !twitch.isSignedIn {
                            Button(platform.rawValue) { adding = platform }
                        }
                    }
                }
        } header: {
            Text("Accounts")
        } footer: {
            Text(downloads.active.isEmpty
                ? "Each account keeps its own downloads, watch progress, recaps and badges."
                : "You can change account when your downloads finish.")
        }
        .disabled(!downloads.active.isEmpty)
    }

    @ViewBuilder
    private var appSection: some View {
        Section {
            LabeledContent("Version", value: "\(AppUpdate.currentVersion) (\(AppUpdate.currentBuild))")
            if let release = AppUpdate.shared.available {
                Link(destination: release.page) {
                    Label("WoofPlay \(release.version) Is Available", systemImage: "arrow.down.app")
                }
            } else {
                Button {
                    Task { await AppUpdate.shared.check() }
                } label: {
                    HStack {
                        Label("Check for Updates", systemImage: "arrow.triangle.2.circlepath")
                        Spacer(minLength: Layout.chipSpacing)
                        if AppUpdate.shared.isChecking {
                            ProgressView()
                        } else if AppUpdate.shared.didCheck {
                            Text(AppUpdate.shared.errorText ?? "Up to Date")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .disabled(AppUpdate.shared.isChecking)
            }
        } header: {
            Text("App")
        } footer: {
            Text("Compares this version with the newest release on GitHub.")
        }
    }
}

/// The services an account can be added for. Another one is a case here and a sheet in `ProfileView`.
enum AccountPlatform: String, CaseIterable, Identifiable {
    case youTube = "YouTube"
    case twitch = "Twitch"

    var id: Self { self }
}
