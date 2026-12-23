// ignore: unused_import
import 'package:intl/intl.dart' as intl;

import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for English (`en`).
class AppLocalizationsEn extends AppLocalizations {
  AppLocalizationsEn([String locale = 'en']) : super(locale);

  @override
  String get appTitle => 'Fira Player';

  @override
  String get appSubtitle => 'Local & NAS Cinema';

  @override
  String get navHome => 'Home';

  @override
  String get navLibrary => 'Library';

  @override
  String get navSearch => 'Search';

  @override
  String get navSources => 'Sources';

  @override
  String get navSettings => 'Settings';

  @override
  String get homeGreeting => 'Tonight\'s Cinema';

  @override
  String get homeContinueWatching => 'Continue Watching';

  @override
  String get homeRecentlyAdded => 'Recently Added';

  @override
  String get homeEmptyTitle => 'Your Private Cinema Awaits';

  @override
  String get homeEmptyBody =>
      'Add a local folder, NAS (SMB / WebDAV / NFS / SFTP), or Jellyfin server to build your poster wall with zero server setup.';

  @override
  String get actionAddSource => 'Add Media Source';

  @override
  String get actionOpenLocalFile => 'Open Video File';

  @override
  String get actionPlay => 'Play';

  @override
  String get actionResume => 'Resume';

  @override
  String get actionScan => 'Scan Now';

  @override
  String get actionDiscoverLan => 'Discover LAN NAS';

  @override
  String get libraryAll => 'All';

  @override
  String get libraryMovies => 'Movies';

  @override
  String get librarySeries => 'Series & Anime';

  @override
  String get searchHint => 'Search movies, anime, pinyin, kana...';

  @override
  String get searchEmptyPrompt =>
      'Search by title, pinyin initials, simplified/traditional Chinese, or kana.';

  @override
  String get searchNoResults => 'No matching titles found';

  @override
  String get sourcesTitle => 'Media Sources';

  @override
  String get sourcesEmpty => 'No media sources connected yet';

  @override
  String get sourcesLocalFolder => 'Local Folder';

  @override
  String get sourcesNetworkShare => 'NAS / WebDAV / SMB';

  @override
  String get settingsTitle => 'Settings';

  @override
  String get settingsAppearance => 'Appearance';

  @override
  String get settingsThemeDark => 'Ember Night (Dark)';

  @override
  String get settingsThemeOled => 'OLED Pure Black';

  @override
  String get settingsThemeLight => 'Warm Ivory (Light)';

  @override
  String get settingsThemeSystem => 'Follow System';

  @override
  String get settingsLanguage => 'Language';

  @override
  String get settingsEngine => 'Playback Engine';

  @override
  String get settingsEngineNote =>
      'Unified libmpv + libass + libplacebo via local 127.0.0.1 Rust Range Proxy (LGPL dynamic link).';

  @override
  String get playerBack => 'Back';

  @override
  String get playerSpeed => 'Speed';

  @override
  String get playerSubtitles => 'Subtitles';

  @override
  String get playerAudio => 'Audio';

  @override
  String get playerProxyBadge => 'Rust Range Proxy';

  @override
  String get playerDirectBadge => 'Direct File';

  @override
  String get playerNoSubtitles => 'Off';

  @override
  String get sourcesMediaServer => 'Jellyfin / Emby / Plex';

  @override
  String get serverDialogTitleAdd => 'Add Media Server';

  @override
  String get serverDialogTitleEdit => 'Edit Media Server';

  @override
  String get serverKind => 'Server Type';

  @override
  String get serverAddress => 'Server URL';

  @override
  String get serverAddressHint => 'http://192.168.1.10:8096';

  @override
  String get serverUsername => 'Username';

  @override
  String get serverPassword => 'Password';

  @override
  String get serverPlexToken => 'X-Plex-Token (optional)';

  @override
  String get serverPlexTokenHint => 'Leave empty after PIN sign-in';

  @override
  String get serverCredSaved => 'Credential saved in OS keychain';

  @override
  String get serverReplaceCred => 'Replace';

  @override
  String get serverSignIn => 'Sign In';

  @override
  String get serverSignedIn => 'Signed in — credential stored in OS keychain';

  @override
  String get serverSignInRequired =>
      'Sign in first to obtain a server credential';

  @override
  String get serverPlexPin => 'Sign in with Plex PIN';

  @override
  String get serverName => 'Display Name';

  @override
  String get serverTestOk => 'Connection successful!';

  @override
  String get serverAddScan => 'Add & Scan';

  @override
  String get serverSave => 'Save';

  @override
  String get serverCancel => 'Cancel';

  @override
  String get serverTest => 'Test';

  @override
  String get plexPinTitle => 'Sign in with Plex PIN';

  @override
  String get plexPinHint =>
      'Open plex.tv/link and enter this code, or open the auth page directly:';

  @override
  String get plexPinOpen => 'Open Plex Auth';

  @override
  String get plexPinCopyCode => 'Copy code';

  @override
  String get plexPinCopyLink => 'Copy link';

  @override
  String get plexPinWaiting => 'Waiting for browser authorization…';

  @override
  String get plexPinExpired => 'PIN expired. Generate a new one and try again.';

  @override
  String get plexPinRetry => 'Regenerate';

  @override
  String get plexPinChooseServer =>
      'Plex authorized. Choose a server to connect:';

  @override
  String get plexPinNoServers =>
      'No Plex Media Server was found on this account.';

  @override
  String get commonCopied => 'Copied to clipboard';

  @override
  String get serverSavedCredNote =>
      'Account secret is encrypted in the OS keychain and never shown to the UI.';

  @override
  String get serverNoCredNote =>
      'Password is exchanged for a server token stored only in the OS keychain.';

  @override
  String get serverAddressRequired => 'Enter the server URL first';

  @override
  String get syncSectionTitle => 'Cross-device Sync';

  @override
  String get syncSectionNote =>
      'Sync watch progress, favorites and settings across devices through a shared folder (.fira/sync) on your NAS or an HTTP sync node. Only the server-side keychain holds credentials.';

  @override
  String get syncEnabled => 'Enable sync';

  @override
  String get syncChannel => 'Sync channel';

  @override
  String get syncChannelNas => 'Shared folder (NAS)';

  @override
  String get syncChannelHttp => 'HTTP node';

  @override
  String get syncSourceLabel => 'Shared folder source';

  @override
  String get syncSourceNone =>
      'No filesystem source available. Add a Local / SMB / WebDAV / NFS / SFTP source first.';

  @override
  String get syncHttpUrl => 'Node URL';

  @override
  String get syncHttpUrlHint => 'https://sync.example.com';

  @override
  String get syncHttpToken => 'Node token (optional)';

  @override
  String get syncHttpTokenSaved => 'Token saved in OS keychain';

  @override
  String get syncHttpTokenClear => 'Clear token';

  @override
  String get syncSave => 'Save sync settings';

  @override
  String get syncSaved => 'Sync settings saved';

  @override
  String get syncNow => 'Sync Now';

  @override
  String get syncRunning => 'Syncing…';

  @override
  String get syncDisabledHint => 'Enable sync and save the settings first';

  @override
  String get syncSourceRequired => 'Select a shared folder source first';

  @override
  String get syncDeviceId => 'Device ID';

  @override
  String get syncLastSync => 'Last sync';

  @override
  String get syncNeverSynced => 'Never synced';

  @override
  String get syncStatsPushed => 'Pushed';

  @override
  String get syncStatsPulled => 'Pulled';

  @override
  String get syncStatsApplied => 'Applied';

  @override
  String get syncLastError => 'Last error';

  @override
  String get syncReportDone => 'Sync complete';

  @override
  String get castTitle => 'Cast to device';

  @override
  String get castSearching => 'Searching for Chromecast & DLNA devices…';

  @override
  String get castNoDevices => 'No Chromecast or DLNA devices found';

  @override
  String get castRefresh => 'Refresh';

  @override
  String get castStop => 'Stop casting';

  @override
  String get castNowPlaying => 'Casting on';

  @override
  String get castDeviceKindChromecast => 'Chromecast';

  @override
  String get castDeviceKindDlna => 'DLNA';

  @override
  String get castPlayCurrent => 'Cast current video';

  @override
  String get castFailed => 'Cast failed';

  @override
  String get connectSectionTitle => 'LAN Remote & Multi-device';

  @override
  String get connectSectionNote =>
      'Pair Fira Player devices on your local network to control playback remotely or play media on another screen. Pairing uses a 6-digit code and encrypted keys stored in the OS keychain.';

  @override
  String get connectDeviceName => 'Device name';

  @override
  String get connectAllowControl => 'Allow remote control';

  @override
  String get connectAllowControlHint =>
      'Paired Fira Player devices can control playback on this device.';

  @override
  String get connectStart => 'Enable LAN service';

  @override
  String get connectStop => 'Stop LAN service';

  @override
  String get connectRunningOn => 'LAN service port';

  @override
  String get connectStopped => 'Not enabled';

  @override
  String get connectDeviceId => 'Device ID';

  @override
  String get connectNearby => 'Nearby devices';

  @override
  String get connectNoDevices => 'No other Fira Player devices found yet';

  @override
  String get connectRefresh => 'Refresh';

  @override
  String get connectPair => 'Pair';

  @override
  String get connectConnect => 'Connect';

  @override
  String get connectDisconnect => 'Disconnect';

  @override
  String get connectForget => 'Forget';

  @override
  String get connectPaired => 'Paired';

  @override
  String get connectConnected => 'Connected';

  @override
  String get connectAddByAddress => 'Add by IP address';

  @override
  String get connectHost => 'Host / IP';

  @override
  String get connectPort => 'Port';

  @override
  String get connectAdd => 'Add';

  @override
  String get connectPairTitle => 'Enter pairing code';

  @override
  String get connectPairBody =>
      'Enter the 6-digit code shown on the other device.';

  @override
  String get connectPairCodeLabel => 'Pairing code';

  @override
  String get connectPairConfirm => 'Pair';

  @override
  String get connectPairFailed => 'Pairing failed';

  @override
  String get connectIncomingPairing => 'Pairing request';

  @override
  String get connectIncomingPairingBody =>
      'Enter this 6-digit code on the other device:';

  @override
  String get connectClose => 'Close';

  @override
  String get connectCancel => 'Cancel';

  @override
  String get connectSave => 'Save';

  @override
  String get connectSaved => 'Connect settings saved';

  @override
  String get connectRemoteControl => 'Remote control';

  @override
  String get connectNoActiveDevice => 'Connect to a paired device first.';

  @override
  String get connectIdle => 'Idle';

  @override
  String get connectPlaying => 'Playing';

  @override
  String get connectPaused => 'Paused';

  @override
  String get connectBuffering => 'Buffering';

  @override
  String get connectPlay => 'Play';

  @override
  String get connectPause => 'Pause';

  @override
  String get connectVolume => 'Volume';

  @override
  String get connectSeekLabel => 'Seek';

  @override
  String get connectOpenRemote => 'Remote';

  @override
  String get connectDevicesChanged => 'Device list updated';

  @override
  String get castFiraDevices => 'Fira devices (Play on another screen)';

  @override
  String get castPlayingOnFira => 'Sent to';

  @override
  String get castActionLabel => 'Cast';

  @override
  String get networkFailoverTitle => 'Home / Away Failover';

  @override
  String get networkFailoverHome => 'Home mode (LAN address first)';

  @override
  String get networkFailoverAway => 'Away mode (Remote / Tailscale first)';

  @override
  String get networkManualAway => 'Force Away mode';

  @override
  String get networkHomeSsids => 'Home Wi-Fi SSIDs';

  @override
  String get networkHomeSsidsHint => 'Comma-separated (e.g. Home5G, Home2.4G)';

  @override
  String get networkScanLan => 'Scan LAN NAS';

  @override
  String get networkScanNone => 'No LAN NAS found yet';

  @override
  String get healthTitle => 'Library Health';

  @override
  String get healthDuplicates => 'Duplicates';

  @override
  String get healthMissingPosters => 'Missing posters';

  @override
  String get healthUnmatched => 'Unmatched';

  @override
  String get healthMissingFiles => 'Missing files';

  @override
  String get healthRecommendedKeep => 'Keep';

  @override
  String get healthRemoveEntry => 'Remove';

  @override
  String get healthDeleteFile => 'Delete file';

  @override
  String get healthDeleteConfirmTitle => 'Delete video file?';

  @override
  String get healthDeleteConfirmBody =>
      'This permanently deletes the file from your disk or NAS share.';

  @override
  String get healthPruneMissing => 'Clean up missing';

  @override
  String get healthAllGood => 'Everything looks clean!';

  @override
  String get healthEnrichItem => 'Enrich';

  @override
  String get collectionsTitle => 'Lists & Collections';

  @override
  String get collectionsNewManual => 'New list';

  @override
  String get collectionsNewSmart => 'New smart list';

  @override
  String get collectionsSmartBadge => 'SMART';

  @override
  String get collectionsEmpty => 'No lists yet';

  @override
  String get collectionsNameLabel => 'List name';

  @override
  String get collectionsDescLabel => 'Description (optional)';

  @override
  String get collectionsAddToList => 'Add to list';

  @override
  String get collectionsRemoveFromList => 'Remove from list';

  @override
  String get collectionsRuleUnwatched => 'Unwatched only';

  @override
  String get collectionsRuleFavorites => 'Favorites only';

  @override
  String get collectionsRuleHdr => 'HDR / Dolby Vision only';

  @override
  String get collectionsRule4k => '4K resolution only';

  @override
  String get collectionsRuleMinRating => 'Rating 8.0+';

  @override
  String get collectionsRuleRecentDays => 'Added in last 7 days';

  @override
  String get collectionsPreset4kUnwatched => 'Unwatched 4K HDR';

  @override
  String get collectionsPresetTopRated => 'Top Rated 8.0+';

  @override
  String get collectionsPresetRecent => 'Recently Added';

  @override
  String get dlnaReceiverTitle => 'Local DLNA Receiver';

  @override
  String get dlnaReceiverNote =>
      'Advertise this device as a UPnP / DLNA MediaRenderer so phones and third-party apps can cast videos directly to Fira Player.';

  @override
  String get dlnaReceiverEnable => 'Enable DLNA MediaRenderer';

  @override
  String get dlnaReceiverNameLabel => 'Broadcast device name';

  @override
  String get dlnaReceiverRunningOn => 'Listening on port';

  @override
  String get dlnaReceiverStopped => 'Stopped';

  @override
  String get offlineTitle => 'Offline Downloads';

  @override
  String get offlineEmpty => 'No offline downloads yet';

  @override
  String get offlineDownload => 'Download';

  @override
  String get offlineDownloaded => 'Cached';

  @override
  String get offlineDownloading => 'Downloading';

  @override
  String get offlineQueued => 'Queued';

  @override
  String get offlineFailed => 'Failed';

  @override
  String get offlineCancelled => 'Cancelled';

  @override
  String get offlineQuota => 'Storage quota';

  @override
  String get offlineUnlimited => 'Unlimited';

  @override
  String get offlineUsed => 'Offline cache used';

  @override
  String get offlineRemove => 'Delete cache';

  @override
  String get statsTitle => 'Viewing Stats';

  @override
  String get statsWatchTime => 'Watch time';

  @override
  String get statsMovies => 'Movies';

  @override
  String get statsSeries => 'Series';

  @override
  String get statsEpisodes => 'Episodes';

  @override
  String get statsWatched => 'Completed';

  @override
  String get statsFavorites => 'Favorites';

  @override
  String get stats4kHdr => '4K / HDR';

  @override
  String get statsLibrarySize => 'Library size';

  @override
  String get statsRecentWatched => 'Recently watched';

  @override
  String get statsEmpty => 'Start watching to build your cinema stats';

  @override
  String get cmdPaletteHint => 'Jump to movie, series, or action… (Ctrl+K)';

  @override
  String get cmdPaletteActions => 'Quick Actions';

  @override
  String get cmdPaletteMedia => 'Library Matches';

  @override
  String get cmdPaletteEmpty => 'No matching items or actions';

  @override
  String get revealInFolder => 'Show in folder';

  @override
  String get updaterTitle => 'App Updates';

  @override
  String get updaterCheck => 'Check for updates';

  @override
  String get updaterChecking => 'Checking GitHub Releases…';

  @override
  String get updaterUpToDate => 'You are up to date';

  @override
  String get updaterAvailable => 'New version available';

  @override
  String get updaterDownload => 'Open release page';

  @override
  String get trayTitle => 'Desktop System Tray';

  @override
  String get trayEnable => 'Show system tray icon';

  @override
  String get trayCloseToTray => 'Minimize to tray on window close';

  @override
  String get trayShowWindow => 'Show Fira Player';

  @override
  String get trayQuit => 'Quit Fira Player';

  @override
  String get pluginsTitle => 'Plugins & Rules';

  @override
  String get pluginsNote =>
      'Sandboxed declarative JSON rules (API 1.3), QuickJS, and wasmi WASM plugins with domain allowlists and Ed25519 signature verification. Zero copyrighted third-party rules are bundled.';

  @override
  String get pluginsEmpty => 'No plugins or rules installed yet';

  @override
  String get pluginsImportRule => 'Import rule';

  @override
  String get pluginsInstallFolder => 'Install folder';

  @override
  String get pluginsRuleInputHint =>
      'Paste rule JSON or fira://rule/... share code';

  @override
  String get pluginsTestCall => 'Test';

  @override
  String get pluginsInvokeQuery => 'Params JSON';

  @override
  String get pluginsInvokeRun => 'Run';

  @override
  String get pluginsExportCode => 'Share code';

  @override
  String get pluginsCopied => 'Rule share code copied';

  @override
  String get pluginsUninstall => 'Uninstall';

  @override
  String get pluginsVerified => 'Verified';

  @override
  String get personTitle => 'Cast & Crew';

  @override
  String get personRoleActor => 'Actor';

  @override
  String get personRoleDirector => 'Director';

  @override
  String get personRoleWriter => 'Writer';

  @override
  String get personRoleProducer => 'Producer';

  @override
  String get personRoleCrew => 'Crew';

  @override
  String get personBiography => 'Biography';

  @override
  String get personFilmography => 'In Your Library';

  @override
  String personKnownForCount(int count) {
    return '$count titles in library';
  }

  @override
  String get personEmptyCredits => 'No matching titles found in your library';

  @override
  String get personFilterAll => 'All';

  @override
  String get personFilterMovies => 'Movies';

  @override
  String get personFilterSeries => 'Series';

  @override
  String get personWatchedBadge => 'Watched';

  @override
  String personAsCharacter(String character) {
    return 'as $character';
  }

  @override
  String get externalPlayerTitle => 'External Player';

  @override
  String get externalPlayerOpenWith => 'Open in External Player';

  @override
  String get externalPlayerNote =>
      'Hand off the local file or 127.0.0.1 Range proxy URL directly to a desktop or mobile player.';

  @override
  String get externalPlayerNoneDetected =>
      'No supported external players detected';

  @override
  String get externalPlayerCustomPath => 'Custom executable path';

  @override
  String get externalPlayerLaunchFailed => 'Failed to launch external player';

  @override
  String externalPlayerLaunched(String player) {
    return 'Opened in $player';
  }

  @override
  String get tvModeTitle => 'TV 10-Foot Mode';

  @override
  String get tvModeNote =>
      'Switch to a 10-foot left icon rail and D-Pad focus highlights for living-room screens.';

  @override
  String get tvModeAuto => 'Auto Detect';

  @override
  String get tvModeEnabled => 'Force TV Mode';

  @override
  String get skipIntroButton => 'Skip Intro';

  @override
  String get skipOutroButton => 'Skip Credits';

  @override
  String get skipIntroAutoToggle => 'Auto-skip intro & credits';

  @override
  String get skipIntroMarkCurrent => 'Mark current segment as Intro';

  @override
  String get aiSubtitleTitle => 'AI Bilingual Subtitles';

  @override
  String get aiSubtitleNote =>
      'Translate SRT / ASS / VTT tracks into bilingual subtitles using local HY-MT or an OpenAI-compatible endpoint, cached in SQLite.';

  @override
  String get aiSubtitleTranslateNow => 'Translate Subtitles';

  @override
  String get aiSubtitleTranslating => 'Translating subtitles…';

  @override
  String get aiSubtitleTargetLang => 'Target language';

  @override
  String get nfoWritebackTitle => 'NFO & Artwork Writeback';

  @override
  String get nfoWritebackNote =>
      'Optionally write Kodi / Jellyfin compatible .nfo files and sidecar posters back to your media folder.';

  @override
  String get nfoWritebackEnable => 'Enable NFO sidecar writeback';

  @override
  String get nfoWritebackRun => 'Write NFO Now';

  @override
  String get firaNodeTitle => 'Fira Node (Optional Server)';

  @override
  String get firaNodeNote =>
      'Connect an optional headless fira-node for 24/7 background indexing, hardware HLS transcoding, and remote sync.';

  @override
  String get firaNodeUrlLabel => 'Fira Node URL';

  @override
  String get firaNodeConnected => 'Node connected';

  @override
  String get firaNodeDisconnected => 'Not connected';

  @override
  String get navAnime => 'Anime';

  @override
  String get animeHubTitle => 'Online Anime';

  @override
  String get animeHubSubtitle =>
      'Watch via user-imported Kazumi JSON rules with zero local media sources.';

  @override
  String get animeSearchHint => 'Search anime across enabled Kazumi rules…';

  @override
  String get animeManageRules => 'Kazumi Rules';

  @override
  String get animeImportRulesCta => 'Import Kazumi Rules';

  @override
  String get animeEmptyRulesTitle => 'No Kazumi Rules Imported Yet';

  @override
  String get animeEmptyRulesBody =>
      'Fira Player ships zero third-party anime site rules. Paste a Kazumi JSON rule, load a local .json file, or enter a rule repository index.json URL to begin.';

  @override
  String get animeScheduleTitle => 'Airing Schedule';

  @override
  String get animeFavoritesTitle => 'Tracked & Recent';

  @override
  String get animeSearchResults => 'Search Results';

  @override
  String get animeNoSearchResults => 'No matches found across enabled rules';

  @override
  String animeRouteLabel(int index) {
    return 'Source $index';
  }

  @override
  String get animeTrackFavorite => 'Track Anime';

  @override
  String get animeTrackedBadge => 'Tracked';

  @override
  String get animeResolvingStream => 'Resolving stream…';

  @override
  String get animeStreamFailed =>
      'No direct video stream found on episode page';

  @override
  String get animeRulePasteJson => 'Paste JSON';

  @override
  String get animeRuleImportFile => 'Import .json File';

  @override
  String get animeRuleImportUrl => 'Import Repo / URL';

  @override
  String get animeRuleTestSearch => 'Test';

  @override
  String get animeRuleDisclaimer =>
      'Compliance Notice: Users are solely responsible for any third-party Kazumi rules they import. No unofficial anime sources are bundled.';

  @override
  String get animeTryPublicDomain => 'Try Public-Domain Sample';

  @override
  String get updaterDownloadInstallApk => 'Download & Install APK';

  @override
  String get updaterDownloadGithub => 'Download on GitHub';

  @override
  String get updaterSkipVersion => 'Skip This Version';

  @override
  String get updaterRemindLater => 'Remind Later';

  @override
  String get updaterPrerelease => 'Pre-release';

  @override
  String get updaterStable => 'Stable';

  @override
  String get updaterDownloading => 'Downloading update…';

  @override
  String get updaterVerifyingSha256 => 'Verifying SHA-256 checksum…';

  @override
  String get updaterInstallPermissionPrompt =>
      'Allow installing apps from this source in Android Settings, then tap install again.';

  @override
  String get updaterLaunchingInstaller => 'Launching system installer…';

  @override
  String get updaterNoNotes =>
      'See the GitHub release page for the full changelog.';

  @override
  String get navIptv => 'Live TV';

  @override
  String get iptvTitle => 'Live TV (IPTV)';

  @override
  String get iptvSubtitle =>
      'Watch M3U/M3U8 live channels with XMLTV EPG timelines — zero bundled streams.';

  @override
  String get iptvImportCta => 'Import M3U Playlist';

  @override
  String get iptvEmptyTitle => 'No IPTV Playlists Imported Yet';

  @override
  String get iptvEmptyBody =>
      'Fira Player ships zero bundled channels or streams. Paste an M3U/M3U8 playlist, load a local .m3u/.m3u8 file, or import from your own URL.';

  @override
  String get iptvSearchHint => 'Search channels or programs…';

  @override
  String get iptvAllGroups => 'All';

  @override
  String get iptvFavoritesOnly => 'Favorites';

  @override
  String get iptvNowPlaying => 'Now';

  @override
  String get iptvNextUp => 'Next';

  @override
  String get iptvNoEpg => 'No EPG schedule loaded';

  @override
  String get iptvImportPaste => 'Paste M3U';

  @override
  String get iptvImportFile => 'Load .m3u File';

  @override
  String get iptvImportUrl => 'Import URL';

  @override
  String get iptvEpgUrlLabel => 'Optional XMLTV EPG URL';

  @override
  String get iptvPlaylistNameLabel => 'Playlist Name';

  @override
  String get iptvImportDisclaimer =>
      'Compliance Notice: Zero channels are bundled. Only import M3U/XMLTV sources you are authorized to access.';

  @override
  String iptvChannelsCount(int count) {
    return '$count channels';
  }

  @override
  String get iptvRefreshEpg => 'Refresh EPG';

  @override
  String get iptvDeletePlaylist => 'Delete Playlist';

  @override
  String get subtitleStyleTitle => 'Subtitle Appearance';

  @override
  String get subtitleFontSize => 'Font Size';

  @override
  String get subtitleBold => 'Bold Text';

  @override
  String get subtitleColor => 'Text Color';

  @override
  String get subtitleOutline => 'Outline Width';

  @override
  String get subtitleBgOpacity => 'Background Box Opacity';

  @override
  String get subtitleVerticalPos => 'Vertical Position';

  @override
  String get subtitleTimeOffset => 'Time Offset';

  @override
  String get subtitleResetDefaults => 'Reset Defaults';

  @override
  String get subtitlePreviewSample => 'Fira Player — Live Subtitle Preview';

  @override
  String get animeOpenInBrowser => 'Open in Browser';

  @override
  String get animePasteStreamUrl => 'Paste Stream URL';

  @override
  String get animePasteStreamHint => 'https://example.invalid/stream.m3u8';

  @override
  String get animeManualPlayTitle => 'Stream Requires Browser Sniffing';

  @override
  String get scrobblerTitle => 'Trakt & Bangumi Watch Sync';

  @override
  String get scrobblerSubtitle =>
      'Sync watched progress to Bangumi.tv or Trakt.tv locally (tokens stored masked on device, never logged).';

  @override
  String get scrobblerAutoToggle => 'Auto-scrobble when watched ≥ 85%';

  @override
  String get scrobblerThresholdNote =>
      'Marks episodes and movies watched automatically once playback passes 85%.';

  @override
  String get scrobblerBangumiSection => 'Bangumi.tv';

  @override
  String get scrobblerBangumiUsername => 'Bangumi Username';

  @override
  String get scrobblerBangumiToken => 'Personal Access Token';

  @override
  String get scrobblerTraktSection => 'Trakt.tv';

  @override
  String get scrobblerTraktClientId => 'Trakt Client ID';

  @override
  String get scrobblerSaved => 'Watch sync settings saved';

  @override
  String get scrobblerConfiguredBadge => 'CONFIGURED';

  @override
  String get communitySourcesTitle => 'Enable Third-Party Community Sources?';

  @override
  String get communitySourcesDisclaimerTitle =>
      'Third-Party Community Disclaimer';

  @override
  String get communitySourcesDisclaimerBody =>
      'Fira Player is an open-source local and network media player. It does NOT host, operate, or maintain any third-party video rules or live streams. Enabling this option fetches public index metadata directly from external GitHub community repositories at your own discretion and legal responsibility.';

  @override
  String get communitySourcesKeepOff => 'Keep Disabled (Local / Manual Only)';

  @override
  String get communitySourcesAgreeEnable => 'Agree & Enable Community Sources';

  @override
  String get communitySourcesToggleLabel => 'Community Source Subscription';

  @override
  String get communitySourcesSyncNow => 'Sync Community Sources';

  @override
  String get communitySourcesIptvChinese => 'Chinese FTA (zho.m3u)';

  @override
  String get communitySourcesIptvGlobal => 'Global FTA (index.m3u)';

  @override
  String communitySourcesSyncSuccess(int count) {
    return 'Synced $count community items';
  }

  @override
  String get communitySourcesSyncedOff =>
      'Community source subscription disabled';

  @override
  String get animeSynopsisTitle => 'Synopsis';

  @override
  String get animeEpisodePlotEmpty => 'No episode summary available yet';

  @override
  String get animeBangumiEnriching => 'Loading Bangumi cover & episode info...';

  @override
  String get animeTabSchedule => 'Airing Schedule';

  @override
  String get animeTabTrending => 'Trending';

  @override
  String get animeTabWatchlist => 'Watchlist';

  @override
  String get animeStatusAll => 'All';

  @override
  String get animeStatusWatching => 'Watching';

  @override
  String get animeStatusPlan => 'Plan to Watch';

  @override
  String get animeStatusCompleted => 'Completed';

  @override
  String get animeTagAll => 'All';

  @override
  String get animeWatchlistEmpty => 'No anime in this list yet';

  @override
  String get animeSniffingStream => 'Sniffing video stream...';

  @override
  String get playerRoutesTitle => 'Routes & Episodes';

  @override
  String get playerQualityTitle => 'Stream Quality';

  @override
  String get playerQualityOriginal => 'Original';

  @override
  String get playerSleepTimerTitle => 'Sleep Timer';

  @override
  String get playerSleepOff => 'Off';

  @override
  String get playerSleepEndOfEpisode => 'End of Episode';

  @override
  String playerSleepActive(String time) {
    return 'Sleep in $time';
  }

  @override
  String get syncPlayTitle => 'SyncPlay (Watch Together)';

  @override
  String get syncPlayCreateRoom => 'Create Room';

  @override
  String get syncPlayJoinRoom => 'Join Room';

  @override
  String get syncPlayRoomCodeHint => '6-char Room Code (e.g. ABCDEF)';

  @override
  String get syncPlayServerHint => 'fira-node Server URL (https://...)';

  @override
  String get syncPlayLeaveRoom => 'Leave Room';

  @override
  String syncPlayParticipants(int count) {
    return '$count watching';
  }

  @override
  String get syncPlayCopyCode => 'Copy Code';

  @override
  String get updaterDownloadAndRestart => 'Download & Restart';

  @override
  String get updaterExtracting => 'Extracting update package…';

  @override
  String get updaterRestarting => 'Applying update & restarting…';

  @override
  String get updaterCancel => 'Cancel';

  @override
  String get updaterRetry => 'Retry';

  @override
  String get updaterReadOnlyFallbackHint =>
      'Install folder is read-only — please download and install manually from GitHub.';

  @override
  String get updaterMacOsVolumeFallbackHint =>
      'Running from a read-only disk image — move Fira Player to Applications to enable in-app updates.';

  @override
  String get updaterAssetMissingFallbackHint =>
      'No direct self-update package for this platform in this release — open GitHub Releases to download.';

  @override
  String get updaterViewReleasePage => 'Release Page';
}
