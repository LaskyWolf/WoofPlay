# WoofPlay native app

A SwiftUI player for YouTube, Twitch, your own video files and torrents.

## Build

Building needs Xcode 26. Linux users can use the `Native app` GitHub Actions workflow, which produces an unsigned IPA that lasts one day.

On a Mac:

```bash
brew install xcodegen cmake ninja boost
cd app
Torrent/build.sh
xcodegen generate
open WoofPlay.xcodeproj
```

If you built the torrent engine before simulator support was added, run `Torrent/build.sh` again.

## Test

The tests make a debug build and run the app's self-checks and feed tests in an iPhone simulator. They don't play videos or use an account, but the app opens too, so on a Mac use a simulator where you haven't signed in.

- On GitHub: run the **Tests** workflow before a release. It only starts by hand.
- On an Apple silicon Mac: pick an iPhone simulator in Xcode and press Command-U.

To add a check, write a `selfCheck()` next to the code it tests and add it to `WoofPlay/Core/Settings/SelfChecks.swift`. If one fails, later checks and tests don't run until it's fixed.

`WoofPlayTests/FeedModelTests.swift` covers feed requests that overlap. It uses made-up answers, so a test can choose the order they arrive in.

## Account risk

Google can challenge or restrict an account used in an unofficial app, and posting comments is more visible than watching. Test with a second account.

## Twitch

WoofPlay plays Twitch live channels and takes Twitch's ads out of the stream. This breaks Twitch's Terms of Service.

Signing in needs your own Twitch app: register one at [dev.twitch.tv/console](https://dev.twitch.tv/console) with the **Public** client type and paste its Client ID in the sign-in sheet.

## License

GPL-3.0, because it uses [SwiftyTube](https://github.com/686udjie/SwiftyTube) and code from [Trop](https://github.com/686udjie/Trop).
