<div align="center">

<img src=".github/assets/banner.svg" width="100%" alt="WoofPlay: video streaming, built natively in Swift" />

[![iOS 26+](https://img.shields.io/badge/iOS-26%2B-black?logo=apple)](#install)
[![SwiftUI](https://img.shields.io/badge/Swift-SwiftUI-F05138?logo=swift&logoColor=white)](app/WoofPlay)
[![Player: mpv](https://img.shields.io/badge/player-mpv-691f69)](https://mpv.io)
[![License: GPLv3](https://img.shields.io/badge/license-GPLv3-blue)](LICENSE)

**A free, open source video streaming app for iPhone, built from scratch in SwiftUI.**

<img src=".github/assets/home.png" width="31%" alt="Explore" />&nbsp;
<img src=".github/assets/player.png" width="31%" alt="Video page" />&nbsp;
<img src=".github/assets/subs.png" width="31%" alt="Following with New Videos" />

<sub>The app's screens, with video content replaced by placeholders.</sub>

</div>

> [!WARNING]
> **Beta.** WoofPlay is a personal project, provided as is, without any warranty. Expect bugs and missing features. Playback can stop working when YouTube or Twitch change something, until an update fixes it.

## Highlights

| | |
| --- | --- |
| 📺 **YouTube and Twitch** | YouTube videos and Twitch live streams in one app, with one player, one live chat and one Follow button. |
| 🎧 **Background and Picture in Picture** | Audio keeps playing when you lock the phone, and the video can float over other apps. |
| ⏭️ **SponsorBlock** | The seek bar marks sponsors and other segments from the community list, and each kind can skip, show a button or do nothing. Dislike counts come from Return YouTube Dislike. DeArrow can replace clickbait titles and thumbnails. All three are optional. |
| 🧊 **Native iOS 26** | Liquid Glass buttons, zoom transitions, SF Symbols, system menus, tab bar and sheets. Dynamic Type, Dark Mode and Reduce Motion are respected. |

## Features

- Explore and Following feeds that mix YouTube videos and live Twitch streams
- Home starts with Quick Picks (pages of videos, with your pins first) and Live Now (followed Twitch channels on air)
- mpv player with quality, speed, captions, chapters and a floating miniplayer
- Live chat with Super Chats, Bits, subs and raids
- Comments with replies, sorting, editing and reporting
- Shorts, downloads, playlists, Watch Later and History
- Liked Videos sorted by when you liked them, title, channel or how long you've watched them
- Downloaded videos keep their description, chapters and channel for offline viewing
- Your own video and audio files: long press Downloads in Library and choose Add Files
- Torrents: share a magnet link to WoofPlay and its video and audio files land in Downloads
- Offline mode: without a connection, Home shows your downloads and Signal Catch, a minigame where the pup catches Wi-Fi bars, while a sleeping pup takes the title
- Woof Recap: your month as a story with a picture to share, on Home for the first week of the next month and always in Settings > Profile
- 50 sticker badges for how you watch, such as Night Owl, Movie Night and Diamond Paw
- Recap history and badges that sync between your devices, with the sync code in Settings > Profile
- Several Google accounts and a Twitch account
- A welcome screen where the pup brings your sync code on its name tag
- Watch Together, and playback on a TV
- Accent colours that also change the app icon

Removing Twitch's ads breaks Twitch's Terms of Service.

## Speed

- Feeds are parsed away from the main thread, so scrolling doesn't stall while a page loads.
- Explore opens on the last saved page while the new one arrives.
- Images are decoded at the size they are shown and held in a memory-limited cache.
- A stream address is reused for 30 minutes, so reopening a video starts at once.
- While the phone is locked, a playing video's picture stays ready, so it comes back at once when you unlock. This keeps downloading it. On cellular or a hotspot, only the sound downloads after the first minute.

## Privacy

- The app has no analytics. It talks to YouTube and Twitch directly, without a server in between.
- One sync code works in every Woof app. Making a new one creates a separate account on Woof Cloud, the Woof apps' server, so WoofPlay first asks if another Woof app has one. Woof Cloud stores a fingerprint of the code (SHA-256), when the account was made and last used, and what you sync. Settings don't sync.
- For Woof Recap and its badges, WoofPlay saves what you watch on the iPhone, separately for each Google account: the title (also of your own files), channel, pictures' addresses, date, time zone, time watched and whether you changed the speed. It saves nothing in Incognito or with Track Watch History off.
- With Track Watch History on and Incognito off, WoofPlay also reads that account's YouTube history when you sign in, switch accounts, or open the app, your profile or a recap. It sends YouTube your time zone, so the days match. It saves each video's title, channel, channel picture's address, day and about how long you watched it on the iPhone, for recaps and badges. This never syncs, because each device reads its own. The first reading goes back up to 200 pages.
- With a sync code, what you watched in WoofPlay syncs. The iPhone encrypts it with a key made from your code (AES-GCM). Woof Cloud can see how much data there is, which weeks it's from and when it changed. Account names are replaced with a code. Every request includes your sync code, so use Woof Cloud only if you trust it.
- Settings > Privacy > Delete Recap History deletes the current account's saved history and badges, including what came from YouTube. Those days aren't read again, and videos from other apps count again from the next day. With sync, Woof Cloud's copy is emptied and your other devices delete theirs the next time they sync. Your history on YouTube stays.
- WoofPlay keeps your code in the iPhone's Keychain and sends it only to Woof Cloud: when you enter it, and each time it syncs. That's when you open or leave the app, at most once a minute, after you delete your recap history, and when you tap Sync Now. Woof Cloud deletes an account that no app has used for 6 months. You can skip making a code.
- Google and Twitch sign-ins never sync.
- SponsorBlock and Return YouTube Dislike receive the ID of each video you watch. Turn them off in Settings to stop that.
- DeArrow is off by default. When on, its title list receives part of a code shared by many videos, and its thumbnail server receives the ID of each video with a new thumbnail, also in Incognito.
- Watch Together sends your room code, the video and its playback position to a Metrolist server. The server can be changed in Settings > Integrations.
- Torrents connect only with encryption, stop uploading once finished, and skip files that aren't video or audio. Other peers still see your IP address; only a VPN hides it.
- Crash reports stay on the phone until you choose to share them from Settings.

## Install

You need iOS 26 or later.

**From the Flarestore source (easiest):** open https://woof-cloud.wolflasky.workers.dev/woofplay on your iPhone and tap **Add to SideStore** or **Add to AltStore**, or add `https://woof-cloud.wolflasky.workers.dev/flarestore/source.json` as a source by hand. Install the app from there; updates arrive the same way.

**Or build your own:**

1. Fork this repository.
2. Open the **Actions** tab and run the **Native app** workflow.
3. Download the `WoofPlay-native` artifact from the finished run. It contains an unsigned `WoofPlay.ipa` and expires after one day.
4. Sideload it with a tool that re-signs apps with your Apple ID, such as AltStore, SideStore or Sideloadly.
5. Open WoofPlay, save your sync code or skip it, and sign in.

### Build on a Mac

You need Xcode 26.

```bash
brew install xcodegen cmake ninja boost
```

The torrent engine is compiled once from libtorrent's source, for iPhone and the simulator on Apple silicon Macs. This takes several minutes. If you built it before simulator support was added, run this again:

```bash
app/Torrent/build.sh
```

```bash
cd app && xcodegen generate && open WoofPlay.xcodeproj
```

To run the tests on an Apple silicon Mac, open the project, pick an iPhone simulator and press Command-U. On GitHub, run the **Tests** workflow before a release.

## My projects

| Project | What it is |
| --- | --- |
| [WoofMusic](https://github.com/LaskyWolf/WoofMusic) | YouTube Music client for iPhone |
| [WoofMusic Desktop](https://github.com/LaskyWolf/WoofMusicDesktop) | YouTube Music client for Linux and Windows, the companion of WoofMusic |
| **WoofPlay** (this one) | Video player for iPhone: YouTube, Twitch, your own files and torrents |
| [WoofPhoto](https://github.com/LaskyWolf/WoofPhoto) | iPhone client for your Immich photo server |
| [Flarestore](https://github.com/LaskyWolf/flarestore) | SideStore and AltStore source that installs and updates the Woof apps |
| [HowlStore](https://github.com/LaskyWolf/howlstore) | Software store and system updater for Arch Linux, CachyOS, Fedora and Debian |
| [HowlPeek](https://github.com/LaskyWolf/howlpeek) | Quick file previews for KDE Plasma: select a file in Dolphin and press Space |
| [Yiff 'Em All](https://github.com/LaskyWolf/yiff-em-all) | Finds the pictures you saved on Telegram, Twitter and Bluesky on e621 and favorites them |
| [KDE Connect fork](https://github.com/LaskyWolf/kdeconnect-ios) | KDE Connect for iPhone, with media control, PC volume and screen lock |
| [Swiftgram fork](https://github.com/LaskyWolf/Telegram-iOS) | Unofficial Telegram client for iPhone, without ads and without Swiftgram's own server |

## Credits

- [SwiftyTube](https://github.com/686udjie/SwiftyTube): Swift client for YouTube's InnerTube API
- [Trop](https://github.com/686udjie/Trop) and [Woof Music](https://github.com/LaskyWolf/WoofMusic): design and code this app is based on
- [mpv](https://mpv.io) and [MPVKit](https://github.com/streamyfin/MPVKit): video playback
- [libtorrent](https://libtorrent.org) and [Boost](https://www.boost.org): torrent downloads
- [Bricolage Grotesque](https://github.com/ateliertriay/bricolage): the welcome screen's font, under the [SIL Open Font License](app/WoofPlay/Welcome/Bricolage-OFL.txt)
- [SponsorBlock](https://sponsor.ajay.app), [DeArrow](https://dearrow.ajay.app) and [Return YouTube Dislike](https://returnyoutubedislike.com): community data

## License

[GPLv3](LICENSE). WoofPlay is not affiliated with, endorsed or sponsored by Google or YouTube.
