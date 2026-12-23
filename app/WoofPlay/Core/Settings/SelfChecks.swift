#if DEBUG
/// Every self-check. The app runs them when it opens, and WoofPlayTests runs them as a test.
/// `DiagnosticsSection` and `Recap` also run `FileLog`'s and `AccountHistory`'s.
@MainActor
enum SelfChecks {
    static func run() async {
        await StreamCache.selfCheck()
        CoverTint.selfCheck()
        Orientation.selfCheck()
        TVLink.selfCheck()
        LTEnvelope.selfCheck()
        GlyphScript.selfCheck()
        WatchSegments.selfCheck()
        EndScreenElement.selfCheck()
        WatchedChannels.selfCheck()
        YouTubeAPI.selfCheck()
        SponsorBlock.selfCheck()
        LockupDetails.selfCheck()
        FeedParser.selfCheck()
        Collaborator.selfCheck()
        PlaylistActions.selfCheck()
        DeArrow.selfCheck()
        DiagnosticsSection.selfCheck()
        YouTubeLink.selfCheck()
        StreamLoader.selfCheck()
        NowPlayingArt.selfCheck()
        YouTubeAdFilter.selfCheck()
        AppUpdate.selfCheck()
        Twitch.selfCheck()
        TwitchAdFilter.selfCheck()
        LiveChatModel.selfCheck()
        IRCLine.selfCheck()
        UMP.selfCheck()
        ChannelBell.selfCheck()
        SyncAccount.selfCheck()
        SyncBox.selfCheck()
        Recap.selfCheck()
        AppSettings.selfCheck()
        AppTab.selfCheck()
        TabHeader.selfCheck()
        LikedSort.selfCheck()
        DownloadStore.selfCheck()
        ProfileStorage.selfCheck()
        CreatorMatch.selfCheck()
        YouTubeSuggestions.selfCheck()
        await WatchLog.selfCheck()
    }
}
#endif
