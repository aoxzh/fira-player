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
  String get syncStatsPendingMatch => 'Pending match';

  @override
  String get syncRetryPending => 'Retry after scan';

  @override
  String syncPendingHint(int count) {
    return '$count synced changes are waiting for media scan. Scan your library, then retry matching.';
  }

  @override
  String syncRetryPendingDone(int applied, int pending) {
    return 'Applied $applied, remaining pending $pending';
  }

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

  @override
  String get commonSave => 'Save';

  @override
  String get commonClear => 'Clear';

  @override
  String get commonCopy => 'Copy';

  @override
  String get syncOpenWebDashboard => 'Open fira-node Web Dashboard';

  @override
  String syncOpenWebDashboardFailed(String url) {
    return 'Could not open browser. Dashboard URL copied: $url';
  }

  @override
  String get aboutDiagnosticsEmpty => 'No diagnostic log entries recorded yet.';

  @override
  String get aboutDiagnosticsTitle => 'Runtime Diagnostics';

  @override
  String get aboutDiagnosticsCopied => 'Diagnostics copied';

  @override
  String get aboutLicenseFiraDesc =>
      'Application shell, UI, media library, and Rust core crates.';

  @override
  String get aboutLicenseMpvDesc =>
      'Dynamically linked LGPL builds (-Dgpl=false / --disable-gpl) powering 4K HDR, HW decode, and Blu-ray HDMV/BD-J menus.';

  @override
  String get aboutLicenseLibassDesc =>
      'Native ASS/SSA styled subtitle and embedded font renderer.';

  @override
  String get aboutLicenseOpenJdkDesc =>
      'Minimal jlink JRE isolated inside bdj/jre/ with unmodified legal/ notices, dynamically loaded only by LGPL libbluray for BD-J menus.';

  @override
  String get aboutLicenseDepsDesc =>
      'Permissive dependencies audited via cargo-deny (axum, tokio, rusqlite, rquickjs, wasmi, Anime4K GLSL shaders).';

  @override
  String get aboutLicensesTitle => 'Open Source & Third-Party Licenses';

  @override
  String get aboutLicensesIntro =>
      'Fira Player maintains strict open-source license boundaries with zero GPL static dependencies.';

  @override
  String get aboutLicensesFullPackages => 'Full Package Licenses';

  @override
  String get aboutBrandIconsTitle => 'App Icon Editions (3)';

  @override
  String get aboutIconClassicName => 'Classic Flame';

  @override
  String get aboutIconClassicDesc =>
      'Primary mark: flaming lion emblem in Obsidian cinema contrast.';

  @override
  String get aboutIconReadyName => 'Ready to Play';

  @override
  String get aboutIconReadyDesc =>
      'Alternate icon: poised for instant cinema playback.';

  @override
  String get aboutIconAudioName => 'Cinema Audio';

  @override
  String get aboutIconAudioDesc =>
      'Alternate icon: celebrating lossless passthrough & spatial audio.';

  @override
  String get aboutMascotGalleryTitle => '8-Pose Flame Lion Mascot';

  @override
  String get aboutMascotHappyName => 'Happy';

  @override
  String get aboutMascotHappyNote =>
      'Warm welcome & adding your first media source.';

  @override
  String get aboutMascotRoaringName => 'Roaring';

  @override
  String get aboutMascotRoaringNote =>
      '4K HDR hardware acceleration & peak cinema hype.';

  @override
  String get aboutMascotFlyingName => 'Flying';

  @override
  String get aboutMascotFlyingNote =>
      'Scanning folders, scraping artwork & loading streams.';

  @override
  String get aboutMascotThinkingName => 'Thinking';

  @override
  String get aboutMascotThinkingNote =>
      'Empty search results & metadata review guidance.';

  @override
  String get aboutMascotSleepingName => 'Sleeping';

  @override
  String get aboutMascotSleepingNote =>
      'Sleep timer & quiet idle library states.';

  @override
  String get aboutMascotShockedName => 'Shocked';

  @override
  String get aboutMascotShockedNote =>
      'Network interruption or playback error alert.';

  @override
  String get aboutMascotCheeringName => 'Cheering';

  @override
  String get aboutMascotCheeringNote =>
      'Scan complete, favorites & viewing milestones.';

  @override
  String get aboutMascotSadName => 'Sad';

  @override
  String get aboutMascotSadNote => 'Empty library or unreachable offline file.';

  @override
  String get aboutBrandTitle => 'Fira Player · 焰狮影院';

  @override
  String aboutOpenedLogFolder(String path) {
    return 'Opened log folder: $path';
  }

  @override
  String aboutLogFolderPath(String path) {
    return 'Log folder: $path';
  }

  @override
  String get aboutUnavailable => 'unavailable';

  @override
  String aboutExportedDiagnostics(String path) {
    return 'Exported diagnostics: $path';
  }

  @override
  String get aboutExportDiagnosticsFailed => 'Failed to export diagnostics';

  @override
  String get aboutSectionSoftwareUpdates => 'SOFTWARE UPDATES';

  @override
  String get aboutSectionDiagnostics => 'DIAGNOSTICS & LOGS';

  @override
  String get aboutViewLogsTitle => 'View Diagnostic Logs';

  @override
  String aboutViewLogsSubtitleProxy(int port) {
    return 'Inspect recent runtime logs · Proxy 127.0.0.1:$port';
  }

  @override
  String get aboutViewLogsSubtitleDefault =>
      'Inspect recent fira-app.log and fira-core.log output';

  @override
  String get aboutOpenLogsTitle => 'Open Log Folder';

  @override
  String get aboutOpenLogsSubtitle =>
      'Reveal local log directory in file manager';

  @override
  String get aboutExportLogsTitle => 'Export Diagnostics';

  @override
  String get aboutExportLogsSubtitle =>
      'Bundle environment info and recent logs for troubleshooting';

  @override
  String get aboutSectionBrandLegal => 'BRAND & LEGAL';

  @override
  String get aboutBrandGalleryTitle => 'Brand Icons & Mascot Gallery';

  @override
  String get aboutBrandGallerySubtitle =>
      'Preview 3 app icon styles & 8 Flame Lion mascot moods';

  @override
  String get aboutBrandGalleryBadge => '3 ICONS · 8 POSES';

  @override
  String get aboutLicensesSubtitle =>
      'MPL-2.0 · LGPLv2.1+ libmpv · Isolated BD-J OpenJDK 21 LTS';

  @override
  String get aboutSectionProjectLinks => 'PROJECT LINKS';

  @override
  String get aboutFollowAuthorXTitle => 'Follow Author on X';

  @override
  String get aboutLinkWebsite => 'Official Website';

  @override
  String get aboutLinkGithubRepo => 'GitHub Repo';

  @override
  String get aboutLinkReleaseNotes => 'Release Notes';

  @override
  String get aboutLinkReportIssue => 'Report Issue';

  @override
  String get aboutLinkCopiedFallback =>
      'Could not open browser; link copied to clipboard';

  @override
  String aboutFooterCaption(String version) {
    return 'Fira Player v$version · Licensed under MPL-2.0 · Powered by Flutter, Rust & LGPL libmpv';
  }

  @override
  String aboutUpdateInstalledHint(String version) {
    return 'Installed v$version · Check GitHub Releases';
  }

  @override
  String get aboutUpdatePillChecking => 'CHECKING';

  @override
  String get aboutUpdatePillUpToDate => 'UP TO DATE';

  @override
  String get aboutUpdatePillRetry => 'RETRY';

  @override
  String get blurayBdjPrepSetup => 'Preparing BD-J runtime setup…';

  @override
  String get blurayBdjDialogTitle => 'Enable Full BD-J Blu-ray Menu';

  @override
  String blurayBdjJavaTooNewBody(String version) {
    return 'This disc uses Java BD-J menus. Java $version was found, but Java 24+ removed SecurityManager (JEP 486) which libbluray requires.';
  }

  @override
  String get blurayBdjSetupBody =>
      'This disc uses Java BD-J interactive menus. Install the official Eclipse Temurin JRE 21 LTS + LGPL libbluray-j2se runtime in one click to boot the full disc menu.';

  @override
  String get blurayBdjSkipMenu => 'Skip Menu (Play Feature)';

  @override
  String get blurayBdjTryAnyway => 'Try Menu Anyway';

  @override
  String get blurayBdjInstallBtn => '1-Click Install BD-J Runtime';

  @override
  String get blurayPrepInstall => 'Preparing…';

  @override
  String get blurayCardTitle => 'Full Blu-ray Disc Menu · HDMV & BD-J';

  @override
  String get blurayCardSubtitle =>
      'Boot straight into the native Blu-ray disc menu (HDMV & BD-J animated backgrounds, chapters, audio/subtitles, extras) for BDMV folders and .iso images.';

  @override
  String get blurayRecheckTooltip => 'Re-check Runtime';

  @override
  String get blurayAndroidReadyNotice =>
      'Android Full Blu-ray Menu (HDMV & BD-J) ready: Android ARM64 JRE and libbluray-j2se detected.';

  @override
  String get blurayAndroidPendingNotice =>
      'Android BD-J runtime pending: Android ARM64 JRE (libjvm.so) or libbluray-enabled libmpv.so not detected yet. Point to a local Android JRE / BD-J JAR directory below, or play with Fira\'s native BDMV Title, Chapter & Extras menu.';

  @override
  String blurayJavaTooNewWarning(String version) {
    return 'Java $version detected (incompatible with BD-J due to JEP 486). Click below to install Temurin JRE 21 LTS.';
  }

  @override
  String get blurayAlwaysBootMenuTitle =>
      'Always Boot into Full Interactive Disc Menu';

  @override
  String get blurayAlwaysBootMenuSubtitle =>
      'When off, skips menus and directly plays the main feature';

  @override
  String get blurayBypassUoTitle => 'Bypass Disc User-Operation Restrictions';

  @override
  String get blurayBypassUoSubtitle =>
      'Allows skipping studio warnings and opening Top/Popup menus freely';

  @override
  String get blurayRegionCodeLabel => 'Blu-ray Region Code';

  @override
  String get blurayRegionA => 'Region A';

  @override
  String get blurayRegionB => 'Region B';

  @override
  String get blurayRegionC => 'Region C';

  @override
  String get blurayRegionAuto => 'Auto';

  @override
  String get blurayVerifyRuntimeBtn => 'Verify BD-J Runtime';

  @override
  String get blurayInstallRuntimeBtn => '1-Click Install BD-J (JRE 21 + JAR)';

  @override
  String get blurayPickJavaEmpty => 'Custom JRE 8–21 Path';

  @override
  String get blurayPickJavaSet => 'Custom JRE Set';

  @override
  String get blurayPickJarEmpty => 'Custom BD-J JAR';

  @override
  String get blurayPickJarSet => 'Custom JAR Set';

  @override
  String get blurayPickKeydbEmpty => 'AACS KEYDB.cfg (Optional)';

  @override
  String get blurayPickKeydbSet => 'KEYDB.cfg Set';

  @override
  String blurayJavaBundled(int major) {
    return 'Built-in JRE $major';
  }

  @override
  String blurayJavaDownloaded(int major) {
    return 'Downloaded JRE $major';
  }

  @override
  String blurayJavaCustom(int major) {
    return 'Custom JRE $major';
  }

  @override
  String blurayJavaSystem(int major) {
    return 'System JRE $major';
  }

  @override
  String blurayJavaIncompatibleBadge(String version) {
    return 'Java $version Incompatible';
  }

  @override
  String get blurayJavaAndroidPendingBadge => 'Android ARM64 JRE Pending';

  @override
  String get blurayJavaMissingBadge => 'No JRE 8–21';

  @override
  String get blurayJavaUnsupportedBadge => 'BD-J Unsupported';

  @override
  String get blurayJarBuiltInPrefix => 'Built-in BD-J JAR ';

  @override
  String get blurayJarMissingBadge => 'Missing BD-J JAR';

  @override
  String get blurayLibblurayReadyBadge => 'libbluray HDMV/ISO Ready';

  @override
  String get blurayAndroidFallbackBadge =>
      'Native BDMV Fallback (Android libbluray pending)';

  @override
  String get blurayLibmpvNoLibblurayBadge => 'libmpv lacks libbluray';

  @override
  String get integrationsCredentialCleared => 'Credential cleared';

  @override
  String get integrationsSavedToKeychain => 'Saved securely to keychain';

  @override
  String get integrationsDandanplayBothRequired =>
      'Both App ID and App Secret are required';

  @override
  String get integrationsDandanplayCleared => 'DanDanPlay credentials cleared';

  @override
  String get integrationsCardTitle => 'Subtitles, Danmaku & AI Translator Keys';

  @override
  String get integrationsCardSubtitle =>
      'Optional OS-keychain credentials for OpenSubtitles search, DanDanPlay hash matching, and AI bilingual subtitle translation.';

  @override
  String get integrationsOpensubtitlesSubtitle =>
      'Online 64-bit hash & title subtitle search (ENR-05)';

  @override
  String get integrationsConfigureBtn => 'Configure';

  @override
  String get integrationsDandanplayTitle => 'DanDanPlay Credentials';

  @override
  String get integrationsDandanplaySubtitle =>
      'Hash-based danmaku auto-matching (ENR-07)';

  @override
  String get integrationsAiTranslatorTitle => 'AI Translator API Key';

  @override
  String get integrationsAiTranslatorDialogTitle => 'AI Translator API Key';

  @override
  String get integrationsAiTranslatorSubtitle =>
      'Bilingual ASS/SRT/VTT translation with SQLite cache (ENR-06)';

  @override
  String get integrationsKeychainNote =>
      'Stored encrypted in the OS keychain and never persisted in plaintext.';

  @override
  String get integrationsDandanplayPartialError =>
      'Please provide both App ID and App Secret, or use Clear to remove.';

  @override
  String get integrationsDandanplayEmptyError =>
      'Enter both App ID and App Secret.';

  @override
  String get integrationsDandanplayDialogTitle => 'DanDanPlay Credentials';

  @override
  String get integrationsDandanplayDialogNote =>
      'Enables hash-based danmaku auto-matching (stored in OS keychain).';

  @override
  String get engineCardTitle => 'Video Engine · 4K HDR & Hardware Decode';

  @override
  String get engineCardSubtitle =>
      'Powered by open-source libmpv + FFmpeg + libplacebo + libass for 4K 10-bit HEVC/AV1 HW decode, HDR10/HLG/Dolby Vision tone mapping, and native ASS subtitles.';

  @override
  String get engineHwdecLabel => 'Hardware Decoding';

  @override
  String get engineHwdecAuto => 'Auto HW (Safe)';

  @override
  String get engineHwdecGpuCopy => 'GPU Copy';

  @override
  String get engineHwdecGpuDirect => 'GPU Direct';

  @override
  String get engineHwdecSoftware => 'Software (CPU)';

  @override
  String get engineRenderProfileLabel => 'Smoothness & Render Profile';

  @override
  String get engineRenderSmooth => 'Smooth (4K60)';

  @override
  String get engineRenderBalanced => 'Balanced';

  @override
  String get engineRenderCinema => 'Cinema HDR';

  @override
  String get engineAndroidRendererLabel =>
      'Android Video Renderer (gpu-next recommended)';

  @override
  String get engineAndroidRendererAuto => 'Auto (Recommended)';

  @override
  String get engineAndroidRendererMediacodec => 'mediacodec_embed';

  @override
  String get enginePlaybackBackendLabel => 'Playback Kernel & True HDR Output';

  @override
  String get enginePlaybackBackendAuto => 'Auto (Smart True HDR / DV)';

  @override
  String get enginePlaybackBackendNativeHdrAndroid =>
      'Android Media3 (HW DV / 10-bit HDR)';

  @override
  String get enginePlaybackBackendNativeHdrPc =>
      'Native gpu-next (10-bit HDR Surface)';

  @override
  String get enginePlaybackBackendLibmpv => 'libmpv (ASS Subtitles / Shaders)';

  @override
  String get enginePlaybackBackendHint =>
      'Auto uses 3-tier Dolby Vision routing on Android (Tier 3: Media3 SurfaceView when display + HW decoder support the DV profile or HDR10/HLG without ASS/disc; Tier 2: Android libmpv HDR10 Vulkan SurfaceView; Tier 1: libmpv SDR tone-mapping with opt-in static P5 shader fallback). On Desktop, Windows defaults to libmpv texture and engages native D3D11 HDR10 for DV P5 on HDR-active displays, while macOS EDR and Linux Wayland (wp_color_management) engage native HDR10 when display HDR/EDR is active.';

  @override
  String get engineHdrToneMappingLabel => 'HDR Tone Mapping';

  @override
  String get engineHdrPassthrough => 'HDR Passthrough';

  @override
  String get engineHdrBrightnessLabel => 'HDR→SDR Brightness Preset';

  @override
  String get engineHdrBrightNatural => 'Natural';

  @override
  String get engineHdrBrightBright => 'Bright';

  @override
  String get engineHdrBrightVivid => 'Vivid';

  @override
  String get engineHdrBrightRaw => 'Raw Clip';

  @override
  String get engineDemuxerCacheLabel => 'Demuxer Cache Size';

  @override
  String get engineLibassTitle => 'Native libass ASS/SSA & embedded fonts';

  @override
  String get engineLibassSubtitle =>
      'Render complex ASS/SSA animations and embedded MKV fonts natively via libass';

  @override
  String get enginePassthroughLabel => 'HDMI / SPDIF Audio Passthrough';

  @override
  String get enginePassthroughOff => 'Off (PCM)';

  @override
  String get enginePassthroughAll => 'All Bitstream';

  @override
  String get enginePassthroughDolby => 'Dolby Only';

  @override
  String get enginePassthroughDts => 'DTS Only';

  @override
  String get engineDebandTitle => 'Deband Filter';

  @override
  String get engineDebandSubtitle => 'Smooth color banding in dark scenes';

  @override
  String get engineLoudnormTitle => 'Audio Loudnorm (EBU R128)';

  @override
  String get engineLoudnormSubtitle =>
      'Normalize perceived loudness across movies and episodes';

  @override
  String get engineDeinterlaceLabel => 'Deinterlace';

  @override
  String get engineDeinterlaceOff => 'Off';

  @override
  String get engineDeinterlaceAuto => 'Auto';

  @override
  String get engineDeinterlaceOn => 'On';

  @override
  String get engineCustomMpvLabel =>
      'Custom mpv.conf overrides (one key=value per line)';

  @override
  String engineCustomMpvSaved(int count) {
    return 'Saved custom mpv.conf ($count valid entries)';
  }

  @override
  String get engineCustomMpvApplyBtn => 'Apply mpv.conf';

  @override
  String get scrobblerTraktDeviceHint =>
      'Open the verification URL, enter the code above, then tap Verify.';

  @override
  String get scrobblerTraktAuthSuccessDetail =>
      'Trakt authorized and token stored securely in keychain.';

  @override
  String get scrobblerTraktAuthSuccessSnack => 'Trakt authorized';

  @override
  String scrobblerTraktAuthFailed(String status) {
    return 'Authorization $status. Please request a new code.';
  }

  @override
  String scrobblerTraktAuthWaiting(String status) {
    return 'Waiting for approval ($status). Tap Verify once approved.';
  }

  @override
  String get scrobblerOauthLinkedBadge => 'OAUTH LINKED';

  @override
  String get scrobblerCopyDeviceCodeTooltip => 'Copy code';

  @override
  String get scrobblerVerifyAuthBtn => 'Verify Authorization';

  @override
  String get scrobblerClearSimklBtn => 'Clear Simkl';

  @override
  String get scrobblerTraktDeviceAuthBtn => 'Trakt Device Code Auth';

  @override
  String get settingsSecretKeychainNote =>
      'Stored encrypted in the OS keychain and never echoed back.';

  @override
  String get settingsCatAppearance => 'Appearance & TV';

  @override
  String get settingsCatLibrary => 'Library & Sources';

  @override
  String get settingsCatSync => 'Sync & Scrobbler';

  @override
  String get settingsCatPlayback => 'Playback & Engine';

  @override
  String get settingsCatAbout => 'Updates & About';

  @override
  String get settingsMetadataTitle => 'Metadata & Scraping (Zero-Key)';

  @override
  String get settingsMetadataDesc =>
      'Works out of the box with zero API keys via Apple iTunes, TVMaze, Bangumi, AniList & IMDb. Optional TMDB key adds richer artwork.';

  @override
  String get settingsAutoEnrichToggle => 'Auto-scrape metadata after scan';

  @override
  String get settingsSharedScanIndexToggle =>
      'NAS shared scan index (.fira/index)';

  @override
  String get settingsTmdbDialogTitle => 'TMDB Key (Optional Boost)';

  @override
  String get settingsTmdbConfigured => 'TMDB Configured';

  @override
  String get settingsTmdbKeyBtn => 'TMDB Key';

  @override
  String get settingsBangumiDialogTitle => 'Bangumi Token (Optional)';

  @override
  String get settingsBangumiConfigured => 'Bangumi Configured';

  @override
  String get settingsBangumiTokenBtn => 'Bangumi Token';

  @override
  String settingsReviewQueueBtn(int count) {
    return 'Review Queue ($count)';
  }

  @override
  String get settingsLibraryHealthSubtitle =>
      'Inspect duplicate versions, missing posters, unmatched items, dead files & BDMV discs';

  @override
  String get settingsAboutSectionHeading => 'About & Updates';

  @override
  String get discInvalidPathError =>
      'Selected path is not a valid Blu-ray (BDMV), DVD (VIDEO_TS), or .iso disc';

  @override
  String get discSubtitleDvdMenu => 'DVD-Video Interactive Menu';

  @override
  String get discSubtitleBlurayIsoMenu => 'Blu-ray ISO Full Disc Menu';

  @override
  String get discSubtitleBlurayIsoMain => 'Blu-ray ISO Main Title';

  @override
  String get discSubtitleBlurayBdjMenu => 'Blu-ray Full Menu (BD-J / HDMV)';

  @override
  String get discSubtitleBlurayHdmvMenu => 'Blu-ray Full Menu (HDMV)';

  @override
  String discBlurayOpenFailed(String error) {
    return 'Blu-ray open failed: $error';
  }

  @override
  String get discPickerFolderTitle => 'Open Disc Folder (BDMV / VIDEO_TS)';

  @override
  String get discPickerFolderSubtitle =>
      'Supports interactive Blu-ray HDMV/BD-J & DVD menus';

  @override
  String get discPickerIsoTitle => 'Open Disc Image (.iso)';

  @override
  String get discPickerIsoSubtitle =>
      'Launch Blu-ray / DVD ISO interactive menu directly';

  @override
  String get dlnaUrlRequiredError =>
      'Enter a DLNA device description XML URL (e.g. http://192.168.1.2:8200/rootDesc.xml)';

  @override
  String get dlnaDialogTitle => 'Browse DLNA / UPnP Media Server';

  @override
  String get dlnaUrlFieldLabel => 'Device Description XML URL';

  @override
  String get dlnaInspectBtn => 'Inspect';

  @override
  String get dlnaUpLevelTooltip => 'Up one level';

  @override
  String get dlnaEmptyPrompt =>
      'Enter a LAN DLNA / UPnP MediaServer description URL to inspect and stream media.';

  @override
  String get dlnaFolderEmpty => 'This folder is empty';

  @override
  String dlnaItemCount(int count) {
    return '$count items';
  }

  @override
  String get localScanNoFoldersFound => 'No standard local video folders found';

  @override
  String localScanDoneSummary(int folders, int added, int updated) {
    return 'Local scan done: $folders folder(s), +$added / ~$updated';
  }

  @override
  String get localScanDialogTitle => 'Auto-Scan Local Videos';

  @override
  String localScanFolderVideoCount(String label, int count) {
    return '$label ($count videos)';
  }

  @override
  String localScanAlreadyAdded(String path) {
    return 'Already added · $path';
  }

  @override
  String localScanAddAndScanBtn(int count) {
    return 'Add & Scan ($count)';
  }

  @override
  String get openUrlDialogTitle => 'Open URL / Paste to Play';

  @override
  String get openUrlDialogDesc =>
      'Paste any direct stream URL (MP4 / MKV / M3U8 / RTSP / RTMP) or video webpage URL for automatic stream extraction.';

  @override
  String get openUrlFieldLabel => 'Media or Webpage URL';

  @override
  String get openUrlPasteTooltip => 'Paste';

  @override
  String get openUrlHeadersToggle =>
      'Optional HTTP Headers (Referer / User-Agent)';

  @override
  String get openUrlResolving => 'Resolving…';

  @override
  String get openUrlPlayNow => 'Play Now';

  @override
  String get networkHostRequired => 'Enter server host / IP first';

  @override
  String get networkNoSharesReturned => 'No shares returned';

  @override
  String networkSharesFound(int count) {
    return 'Found $count share(s) — tap one below';
  }

  @override
  String get networkShareRequiredBeforeBrowse =>
      'Pick or enter a share name before browsing folders';

  @override
  String get networkAddressRequired => 'Address is required';

  @override
  String get networkTestSuccess => 'Connection successful!';

  @override
  String get networkServerAddressRequired => 'Server address is required';

  @override
  String get networkShareRequiredBeforeSave =>
      'Please pick or enter a share / export name';

  @override
  String get networkDialogEditTitle => 'Edit Source';

  @override
  String get networkDialogAddTitle => 'Add Network Source';

  @override
  String get networkProtocolLabel => 'Protocol';

  @override
  String get networkServerHostLabel => 'Server Host / IP';

  @override
  String get networkServerUrlLabel => 'Server URL';

  @override
  String get networkSmbHostHint => '192.168.1.10 or nas.local';

  @override
  String get networkGuestAccess => 'Guest access';

  @override
  String get networkUsernameOptional => 'Username (optional)';

  @override
  String get networkPasswordSavedInKeychain => 'Password saved in OS keychain';

  @override
  String get networkReplacePasswordBtn => 'Replace';

  @override
  String get networkNewPasswordLabel => 'New Password / Token';

  @override
  String get networkOpenlistPasswordLabel =>
      'Password or API Token (OS Keychain)';

  @override
  String get networkPasswordKeychainLabel => 'Password (OS Keychain)';

  @override
  String get networkSmbShareLabel => 'SMB Share Name';

  @override
  String get networkNfsExportLabel => 'NFS Export Path';

  @override
  String get networkFetchSharesBtn => 'Shares';

  @override
  String get networkFetchExportsBtn => 'Exports';

  @override
  String get networkSubfolderLabel => 'Subfolder (optional)';

  @override
  String get networkBrowseFoldersBtn => 'Browse';

  @override
  String get networkDisplayNameLabel => 'Display Name (optional)';

  @override
  String get networkScanNowTitle => 'Scan library immediately after saving';

  @override
  String get networkScanNowSubtitle =>
      'Uncheck to save for on-demand browsing without an immediate full scan';

  @override
  String get networkBackupUrlsTitle => 'Advanced: Backup / Failover URLs';

  @override
  String get networkBackupUrlsHint =>
      'One backup address per line (e.g. Tailscale / WAN URL)';

  @override
  String get networkTestBtn => 'Test';

  @override
  String get networkSaveAndScanBtn => 'Save & Scan';

  @override
  String get networkSaveOnlyEditBtn => 'Save Only';

  @override
  String get networkAddAndScanBtn => 'Add & Scan';

  @override
  String get networkSaveOnlyAddBtn => 'Save Only';

  @override
  String get remotePickerTitle => 'Choose Remote Folder';

  @override
  String get remotePickerUpTooltip => 'Up';

  @override
  String get remotePickerListFailed => 'Failed to list folder';

  @override
  String get remotePickerNoSubfolders => 'No subfolders in this directory';

  @override
  String remotePickerVideoFilesCount(int count) {
    return '$count video file(s) directly in this folder';
  }

  @override
  String get remotePickerRootLabel => '/';

  @override
  String remotePickerUseFolderBtn(String path) {
    return 'Use This Folder ($path)';
  }

  @override
  String get remoteBrowserUpTooltip => 'Up';

  @override
  String get remoteBrowserCannotBrowse => 'Cannot browse directory';

  @override
  String get remoteBrowserEmptyTitle => 'Empty folder';

  @override
  String get remoteBrowserEmptyBody => 'No folders or video files found here.';

  @override
  String get remoteBrowserInLibBadge => 'IN LIB';

  @override
  String sourcesAddFolderFailed(String error) {
    return 'Failed to add folder: $error';
  }

  @override
  String get sourcesScanNoNewVideos =>
      'Scan complete: 0 new videos found (check share, subfolder, or permissions)';

  @override
  String sourcesScanSummary(int added, int updated) {
    return 'Scan complete: +$added / ~$updated';
  }

  @override
  String sourcesScanFailed(String error) {
    return 'Scan failed: $error';
  }

  @override
  String sourcesAutoEnrichSummary(int matched, int pending) {
    return 'Auto-enriched: $matched matched, $pending pending';
  }

  @override
  String sourcesScanAllWithErrors(int added, int updated, int failed) {
    return 'Scan all finished: +$added / ~$updated ($failed failed)';
  }

  @override
  String sourcesScanAllSummary(int added, int updated) {
    return 'Scan all finished: +$added / ~$updated';
  }

  @override
  String get sourcesDeleteDialogTitle => 'Delete Media Source?';

  @override
  String sourcesDeleteDialogBody(String name) {
    return 'Remove \"$name\"? This source and its indexed library entries will be removed (original files on disk/NAS are never deleted).';
  }

  @override
  String get sourcesDeleteConfirmBtn => 'Delete';

  @override
  String get sourcesCoreUnavailableTitle =>
      'Native media core unavailable — cannot add or scan NAS sources';

  @override
  String get sourcesAutoEnrichingLabel => 'Auto-enriching artwork…';

  @override
  String get sourcesAutoScanLocalBtn => 'Auto-Scan Local';

  @override
  String get sourcesOpenUrlBtn => 'Open URL';

  @override
  String get sourcesOpenDiscBtn => 'Open Disc (BD / DVD / ISO)';

  @override
  String get sourcesBrowseDlnaBtn => 'Browse DLNA';

  @override
  String get sourcesScanAllBtn => 'Scan All Sources';

  @override
  String get sourcesDiscoveredLanTitle => 'Discovered LAN Services';

  @override
  String get sourcesNeverScanned => 'Never scanned';

  @override
  String sourcesLastScanned(String timestamp) {
    return 'Last scanned $timestamp';
  }

  @override
  String get sourcesScanningBadge => 'SCANNING';

  @override
  String sourcesLastScanError(String error) {
    return 'Last scan error: $error';
  }

  @override
  String get sourcesActionBrowsePlay => 'Browse & Play';

  @override
  String get sourcesActionEdit => 'Edit Source';

  @override
  String get sourcesActionDelete => 'Delete Source';

  @override
  String get localScanPermissionRequired =>
      'Storage video permission is required to auto-scan local folders';

  @override
  String get homeOpenUrlShort => 'Open URL';

  @override
  String get homeOpenDiscShort => 'Open Disc';

  @override
  String get homeCustomize => 'Customize Home';

  @override
  String get homeCustomizeTitle => 'Customize Home';

  @override
  String get homeCustomizeSubtitle =>
      'Drag to reorder, toggle visibility, or pin collections';

  @override
  String get homeCustomizeReset => 'Reset';

  @override
  String get homeShelfHeroBanner => 'Hero Banner';

  @override
  String get homeShelfNextUp => 'Next Up';

  @override
  String get homeNextUpBadge => 'NEXT UP';

  @override
  String get homeShelfFavorites => 'Favorites';

  @override
  String get homeShelfUnwatched => 'Unwatched';

  @override
  String get homeShelfTopRated => 'Top Rated';

  @override
  String get homeShelfPinnedCollection => 'Pinned Collection';

  @override
  String get homeShelfUnpin => 'Unpin';

  @override
  String get homePinCollectionsHeading => 'Pin Collections to Home';

  @override
  String get mediaMetadataUpdated => 'Metadata & artwork updated';

  @override
  String get mediaMatchesFoundReview =>
      'Matches found — check pending review queue';

  @override
  String get mediaAddedToPendingReview => 'Added to pending review queue';

  @override
  String get mediaNoMatchingMetadata => 'No matching metadata found';

  @override
  String get mediaPlaybackUnavailable => 'Playback source unavailable';

  @override
  String mediaPlaybackOpenFailed(String error) {
    return 'Failed to open playback: $error';
  }

  @override
  String get libraryAnime => 'Anime';

  @override
  String get libraryScrapeMetadata => 'Scrape Metadata';

  @override
  String libraryPendingCount(int count) {
    return 'Pending ($count)';
  }

  @override
  String libraryEnrichBatchSummary(int applied, int pending, int unmatched) {
    return 'Enriched: $applied applied, $pending pending, $unmatched unmatched';
  }

  @override
  String get libraryHideWatched => 'Hide Watched';

  @override
  String get libraryFavoritesOnly => 'Favorites';

  @override
  String get libraryAllGenres => 'All Genres';

  @override
  String get libraryGenre => 'Genre';

  @override
  String get libraryYear => 'Year';

  @override
  String get libraryAllYears => 'All Years';

  @override
  String get libraryYearClassic => 'Classic (≤1999)';

  @override
  String get librarySortRecentMenu => 'Recently Added';

  @override
  String get librarySortRatingMenu => 'Highest Rated';

  @override
  String get librarySortYearMenu => 'Year';

  @override
  String get librarySortTitleMenu => 'Title';

  @override
  String get librarySortRecent => 'Recent';

  @override
  String get librarySortRating => 'Rating';

  @override
  String get librarySortTitle => 'Title';

  @override
  String get librarySortAscTooltip => 'Ascending (tap for Descending)';

  @override
  String get librarySortDescTooltip => 'Descending (tap for Ascending)';

  @override
  String get librarySwitchToListTooltip => 'Switch to List View';

  @override
  String get librarySwitchToGridTooltip => 'Switch to Grid View';

  @override
  String get libraryViewList => 'List';

  @override
  String get libraryViewGrid => 'Grid';

  @override
  String get libraryDensityCompact => 'Compact';

  @override
  String get libraryDensityStandard => 'Standard';

  @override
  String get libraryDensityLarge => 'Large';

  @override
  String get libraryNoFilteredTitle => 'No titles match active filters';

  @override
  String get libraryNoFilteredBody =>
      'Try clearing one or more genre, year, resolution, HDR, or watched filters.';

  @override
  String get libraryClearFilters => 'Clear Filters';

  @override
  String get libraryLoadMore => 'Load More';

  @override
  String get mediaActionAddToFavorites => 'Add to Favorites';

  @override
  String get mediaActionRemoveFromFavorites => 'Remove from Favorites';

  @override
  String get mediaActionFavorite => 'Favorite';

  @override
  String get mediaActionFavorited => 'Favorited';

  @override
  String get mediaActionUnfavorite => 'Unfavorite';

  @override
  String get mediaActionMarkWatched => 'Mark Watched';

  @override
  String get mediaActionMarkUnwatched => 'Mark Unwatched';

  @override
  String get mediaActionFixMatch => 'Fix Match';

  @override
  String get mediaActionEditMetadata => 'Edit Metadata';

  @override
  String get mediaActionMediaInfo => 'Media Info';

  @override
  String get mediaActionRefreshMetadata => 'Refresh Metadata';

  @override
  String get mediaActionWriteNfo => 'Write NFO';

  @override
  String get mediaActionStartOver => 'Start Over';

  @override
  String get mediaActionMore => 'More Actions';

  @override
  String get mediaActionDownloadSeason => 'Download Entire Season';

  @override
  String get mediaSnackAddedFavorites => 'Added to Favorites';

  @override
  String get mediaSnackRemovedFavorites => 'Removed from Favorites';

  @override
  String get mediaSnackMarkedWatched => 'Marked as watched';

  @override
  String get mediaSnackMarkedUnwatched => 'Marked as unwatched';

  @override
  String mediaSnackMatched(String title, String provider, String id) {
    return 'Matched: $title ($provider $id)';
  }

  @override
  String get mediaSnackMetadataSaved => 'Metadata changes saved';

  @override
  String mediaDetailEpisodesCount(int count) {
    return '$count Episodes';
  }

  @override
  String mediaDetailVersionChip(String label) {
    return 'Version: $label';
  }

  @override
  String mediaDetailAudioChip(String label) {
    return 'Audio: $label';
  }

  @override
  String mediaDetailSubChip(String label) {
    return 'Sub: $label';
  }

  @override
  String get mediaRuntimeLessThanMin => '< 1m';

  @override
  String mediaRuntimeHoursMins(int hours, int mins) {
    return '${hours}h ${mins}m';
  }

  @override
  String mediaRuntimeHours(int hours) {
    return '${hours}h';
  }

  @override
  String mediaRuntimeMins(int mins) {
    return '${mins}m';
  }

  @override
  String get mediaDetailSelectVersion => 'Select Version';

  @override
  String get mediaDetailOfflinePreviewUnavailable =>
      'Playback source unavailable in offline preview';

  @override
  String mediaDetailResolveFailed(String error) {
    return 'Failed to resolve playback: $error';
  }

  @override
  String mediaDetailMarkedSeasonWatched(int count) {
    return 'Marked $count episodes as watched';
  }

  @override
  String mediaDetailMarkedSeasonUnwatched(int count) {
    return 'Marked $count episodes as unwatched';
  }

  @override
  String mediaDetailNfoExists(String path) {
    return 'NFO already exists: $path';
  }

  @override
  String get mediaDetailNfoOverwrite => 'Overwrite';

  @override
  String mediaDetailNfoWritten(String path) {
    return 'NFO written: $path';
  }

  @override
  String mediaDetailNfoFailed(String error) {
    return 'Failed to write NFO: $error';
  }

  @override
  String get mediaDetailSpecials => 'Specials';

  @override
  String mediaDetailSeasonNumber(int season) {
    return 'Season $season';
  }

  @override
  String mediaDetailSeasonMeteredBlocked(int queued) {
    return 'Wi-Fi-only download blocked on metered network ($queued queued)';
  }

  @override
  String mediaDetailSeasonDownloadFailed(String error) {
    return 'Season download failed: $error';
  }

  @override
  String mediaDetailSeasonDownloadQueued(int queued, String seasonTag) {
    return 'Queued $queued episodes from $seasonTag for offline download';
  }

  @override
  String get mediaDetailNoUnwatchedPreload =>
      'No unwatched episodes to preload';

  @override
  String mediaDetailPreloadQueued(int queued) {
    return 'Queued $queued unwatched episodes for offline download';
  }

  @override
  String get mediaDetailMeteredBlocked =>
      'Wi-Fi-only download blocked on metered network';

  @override
  String mediaDetailPreloadFailed(String error) {
    return 'Failed to preload episodes: $error';
  }

  @override
  String get mediaDetailOverview => 'Overview';

  @override
  String get mediaDetailShowLess => 'Show less';

  @override
  String get mediaDetailShowMore => 'Show more';

  @override
  String get mediaDetailEpisodesHeading => 'Episodes';

  @override
  String get mediaDetailPreloadNext3 => 'Preload Next 3 Unwatched';

  @override
  String get mediaDetailMarkSeasonWatched => 'Mark Season Watched';

  @override
  String get mediaDetailMarkSeasonUnwatched => 'Mark Season Unwatched';

  @override
  String get mediaDetailNoEpisodes => 'No episodes found yet';

  @override
  String get mediaDetailMoreLikeThis => 'More Like This';

  @override
  String get mediaDetailStreamsHeading => 'Media Streams & Subtitles';

  @override
  String get mediaDetailVideoStreams => 'Video';

  @override
  String get mediaDetailAudioStreams => 'Audio';

  @override
  String mediaDetailContainerSize(String container, String size) {
    return 'Container: $container · $size';
  }

  @override
  String get editMetaTitleEmptyError => 'Title cannot be empty';

  @override
  String get editMetaInvalidYearError => 'Enter a valid year (1888–2100)';

  @override
  String get editMetaInvalidRatingError =>
      'Rating must be between 0.0 and 10.0';

  @override
  String get editMetaInvalidTmdbError => 'TMDB ID must be a positive integer';

  @override
  String get editMetaInvalidImdbError =>
      'Invalid IMDb ID format (e.g. tt1375666)';

  @override
  String get editMetaInvalidBangumiError =>
      'Bangumi ID must be a positive integer';

  @override
  String get editMetaWillBeCleared => 'Will be cleared';

  @override
  String get editMetaOriginalTitle => 'Original Title';

  @override
  String get editMetaRatingLabel => 'Rating (0.0–10.0)';

  @override
  String get editMetaExternalIds => 'External IDs';

  @override
  String get editMetaExternalIdsHint =>
      'Leave blank to keep current ID; toggle Clear to remove it.';

  @override
  String get editMetaSaveChanges => 'Save Changes';

  @override
  String get fixMatchInvalidYearError =>
      'Enter a valid 4-digit year (e.g. 2024)';

  @override
  String get fixMatchInvalidIdError =>
      'Invalid ID format: enter a TMDB/Bangumi numeric ID or IMDb tt-ID';

  @override
  String get fixMatchDialogTitle => 'Fix Match';

  @override
  String get fixMatchSearchTitleTab => 'Search Title';

  @override
  String get fixMatchDirectIdTab => 'Direct ID';

  @override
  String get fixMatchTitleField => 'Title';

  @override
  String get fixMatchNoCandidates =>
      'No candidates matched. Switch to \"Direct ID\" to bind via TMDB, Bangumi, or IMDb ID.';

  @override
  String get fixMatchSearchPrompt =>
      'Search by custom title & year, or switch to Direct ID to bind directly.';

  @override
  String get fixMatchBindMatch => 'Bind Match';

  @override
  String get fixMatchMetadataSource => 'Metadata Source';

  @override
  String get fixMatchPasteIdLabel => 'Paste TMDB, Bangumi, or IMDb ID';

  @override
  String get fixMatchIdHelperText =>
      'Supports numeric IDs, tt1375666, or full TMDB / Bangumi / IMDb URLs.';

  @override
  String get fixMatchBindAndRefresh => 'Bind & Refresh';

  @override
  String get mediaInfoPathCopied => 'File path copied';

  @override
  String get mediaInfoTitle => 'Media Info';

  @override
  String mediaInfoVideoCount(int count) {
    return 'Video ($count)';
  }

  @override
  String mediaInfoAudioCount(int count) {
    return 'Audio ($count)';
  }

  @override
  String mediaInfoVersionsCount(int count) {
    return 'Files & Versions ($count)';
  }

  @override
  String get mediaInfoFileSpec => 'File Specification';

  @override
  String get mediaInfoActiveBadge => 'ACTIVE';

  @override
  String get mediaInfoCopied => 'Copied';

  @override
  String get mediaInfoCopyPath => 'Copy Path';

  @override
  String mediaInfoSubtitlesCount(int count) {
    return 'Subtitles ($count)';
  }

  @override
  String get mediaInfoNoSubtitles =>
      'No embedded or external subtitles detected';

  @override
  String get mediaInfoExternalBadge => 'EXTERNAL';

  @override
  String get mediaInfoEmbeddedBadge => 'EMBEDDED';

  @override
  String get downloadsNoWatchedToClean => 'No watched downloads to clean';

  @override
  String downloadsCleanedCount(int count) {
    return 'Cleaned $count watched downloads';
  }

  @override
  String get downloadsMeteredResumeBlocked =>
      'Download blocked on metered network while Wi-Fi-only is enabled. Connect to Wi-Fi or turn off Wi-Fi-only to resume.';

  @override
  String get downloadsMeteredPausedNotice =>
      'Paused on metered network while Wi-Fi-only is enabled. Connect to Wi-Fi or turn off Wi-Fi-only to resume.';

  @override
  String get downloadsWifiOnlyToggle => 'Download on Wi-Fi only';

  @override
  String get downloadsCleanWatchedBtn => 'Auto-clean watched';

  @override
  String get downloadsAutoCleanWatchedToggle => 'Auto-clean watched downloads';

  @override
  String get downloadsAutoDownloadLabel => 'Auto-download next unwatched';

  @override
  String downloadsAutoDownloadNextCount(int count) {
    return 'Next $count';
  }

  @override
  String get downloadsFilterActive => 'Active';

  @override
  String get downloadsFilterCompleted => 'Completed';

  @override
  String get searchCollectionsSection => 'Collections';

  @override
  String searchPersonCreditsCount(int count) {
    return '$count titles';
  }

  @override
  String get searchRecentTitle => 'Recent Searches';

  @override
  String searchAllCount(int count) {
    return 'All ($count)';
  }

  @override
  String get subtitleColorWhite => 'White';

  @override
  String get subtitleColorWarmYellow => 'Warm Yellow';

  @override
  String get subtitleColorCyan => 'Cyan';

  @override
  String get subtitleColorAmber => 'Amber';

  @override
  String get subtitleAssOverrideNo => 'No';

  @override
  String get subtitleAssOverrideScale => 'Scale';

  @override
  String get subtitleAssOverrideForce => 'Force';

  @override
  String get subtitleFontFamilyLabel => 'Font Family';

  @override
  String get subtitleFontDefault => 'Default';

  @override
  String get subtitleShadowOffset => 'Shadow Offset';

  @override
  String get subtitleAssOverrideLabel => 'ASS Style Override';

  @override
  String get playerSettingsTitle => 'Video, 4K HDR & Decoder';

  @override
  String get playerSettingsAndroidRendererReopen =>
      'Android Video Renderer (reopen video)';

  @override
  String get playerSettingsAspectFit => 'Aspect Fit';

  @override
  String playerSettingsResetZoom(int pct) {
    return 'Reset Zoom ($pct%)';
  }

  @override
  String get playerSettingsAspectRatio => 'Aspect Ratio';

  @override
  String get playerSettingsPrevFrame => 'Prev Frame (,)';

  @override
  String get playerSettingsNextFrame => 'Next Frame (.)';

  @override
  String get playerSettingsShadersLabel => 'Anime4K / GLSL Shaders';

  @override
  String get playerSettingsCustomGlsl => 'Custom .glsl';

  @override
  String get playerSettingsShaderBypass4k =>
      'Auto-bypass on 4K (apply to ≤1080p only)';

  @override
  String get playerSettingsPictureEq => 'Video Picture EQ';

  @override
  String get playerSettingsBrightness => 'Brightness';

  @override
  String get playerSettingsContrast => 'Contrast';

  @override
  String get playerSettingsSaturation => 'Saturation';

  @override
  String get playerSettingsGamma => 'Gamma';

  @override
  String get playerSettingsHue => 'Hue';

  @override
  String get playerSettingsAudioSync => 'Audio Sync';

  @override
  String get playerSettingsSubtitleSync => 'Subtitle Sync';

  @override
  String get playerSettingsCustomizeSubtitle => 'Customize Subtitle Appearance';

  @override
  String get playerVideoFitContain => 'Fit';

  @override
  String get playerVideoFitCover => 'Fill Crop';

  @override
  String get playerVideoFitFill => 'Stretch';

  @override
  String get playerAspectFill => 'Fill';

  @override
  String get playerOsdDiscMenu => 'Disc Menu (Ctrl+M)';

  @override
  String get playerOsdChapters => 'Chapters';

  @override
  String get playerOsdDanmakuShortcut => 'Danmaku (D)';

  @override
  String get playerOsdDanmaku => 'Danmaku';

  @override
  String get playerOsdScreenshotShortcut => 'Screenshot (F12)';

  @override
  String get playerOsdScreenshot => 'Screenshot';

  @override
  String get playerOsdProControlsFull => 'Pro Controls (A-B / Rotate / DRC)';

  @override
  String get playerOsdProControls => 'Pro Controls';

  @override
  String get playerOsdMiniWindow => 'Always-on-Top Mini Window';

  @override
  String get playerOsdPip => 'Picture-in-Picture';

  @override
  String get playerOsdVideoShaders => 'Video, HDR & Shaders';

  @override
  String get playerOsdVideoDecoder => 'Video & Decoder';

  @override
  String get playerOsdStatsHudShortcut => 'Media Stats HUD (I / Tab)';

  @override
  String get playerOsdStatsHud => 'Media Stats HUD';

  @override
  String get playerOsdLockScreenShortcut => 'Lock Screen (L)';

  @override
  String get playerOsdLockScreen => 'Lock Screen';

  @override
  String get playerOsdMore => 'More';

  @override
  String get playerOsdSkipOp => '+85s OP';

  @override
  String get playerOsdFitToScreen => 'Fit to Screen';

  @override
  String get playerOsdCropToFill => 'Crop to Fill';

  @override
  String get playerOsdFullscreenShortcut => 'Fullscreen (F)';

  @override
  String get playerOsdExitFullscreenShortcut => 'Exit Fullscreen (F)';

  @override
  String get playerTrackDefault => 'Default';

  @override
  String get playerTrackForced => 'Forced';

  @override
  String get playerLangAutoLocale => 'Auto (App Locale)';

  @override
  String get playerLangOriginal => 'Original';

  @override
  String get playerSubtitlesOff => 'Subtitles Off';

  @override
  String playerRemoteJump(String text) {
    return 'Jump $text';
  }

  @override
  String get playerOnlineSubtitleLoaded => 'Online Subtitle Loaded';

  @override
  String get playerDiscFallbackTitle =>
      'Disc menu unavailable — playing main title';

  @override
  String get playerDiscFallbackSubtitle =>
      'Check Blu-ray runtime in Settings or use disc icon for titles & chapters';

  @override
  String playerPlaybackError(String error) {
    return 'Playback error: $error';
  }

  @override
  String get playerErrorExit => 'Exit';

  @override
  String get engineLibassAndroidHint =>
      'Android: /system/fonts + embedded fonts';

  @override
  String get enginePreferredAudioLang => 'Preferred Audio Language';

  @override
  String get enginePreferredSubLang => 'Preferred Subtitle Language';

  @override
  String get engineAutoForcedSubTitle => 'Auto-select Forced Subtitles';

  @override
  String get engineAutoForcedSubSubtitle =>
      'Enable forced/signs tracks when audio matches preferred language';

  @override
  String get enginePreferSdhTitle => 'Prefer SDH / Closed Captions';

  @override
  String get enginePreferSdhSubtitle =>
      'Prefer hearing-impaired (SDH/CC) subtitle tracks when available';

  @override
  String get engineRememberSpeedTitle => 'Remember Playback Speed';

  @override
  String get engineRememberSpeedSubtitle =>
      'Restore last playback speed across videos and episodes';

  @override
  String get scrobblerTraktClientSecret => 'Trakt Client Secret';

  @override
  String get scrobblerSimklClientId => 'Simkl Client ID';

  @override
  String get scrobblerSimklAccessToken => 'Simkl Access Token';

  @override
  String get scrobblerTraktSyncHistoryBtn => 'Sync Trakt Watched History';

  @override
  String scrobblerTraktSyncSummary(int pulled, int matched, int updated) {
    return 'Trakt sync complete: $pulled pulled, $matched matched, $updated updated';
  }

  @override
  String get syncAutoSyncTitle => 'Auto-sync on launch, resume & playback stop';

  @override
  String get syncAutoSyncSubtitle =>
      'Runs silently when sync is enabled (30s cooldown)';

  @override
  String get syncAutoSyncRunning => 'Auto-syncing in background…';

  @override
  String syncAutoSyncError(String error) {
    return 'Auto-sync error: $error';
  }

  @override
  String syncAutoSyncLast(String time) {
    return 'Last auto-sync: $time';
  }

  @override
  String get sourcesSpeedTest => 'Speed Test';

  @override
  String get sourcesScanModeLabel => 'Scan Mode';

  @override
  String get sourcesChangeScanModeTooltip => 'Change Scan Mode';

  @override
  String get sourcesScanModeAll => 'Scan All';

  @override
  String get sourcesScanModeSelected => 'Selected Folders';

  @override
  String get sourcesScanModeBrowseOnly => 'Browse Only';

  @override
  String get sourcesScanModeBrowseOnlyLong => 'Browse Only / On-Demand';

  @override
  String sourcesScanModeChanged(String name, String mode) {
    return '$name scan mode set to: $mode';
  }

  @override
  String speedTestDialogTitle(String name) {
    return 'Speed Test · $name';
  }

  @override
  String get speedTestBenchmarking =>
      'Benchmarking sequential read throughput…';

  @override
  String get speedTestReadinessRemux4k => '4K HDR Remux Ready (>= 100 Mbps)';

  @override
  String get speedTestReadinessStream4k => '4K Stream Ready (>= 35 Mbps)';

  @override
  String get speedTestReadinessHd1080p => '1080p HD Ready (>= 12 Mbps)';

  @override
  String get speedTestReadinessLow => 'Low Bandwidth (< 12 Mbps)';

  @override
  String get speedTestFirstByteLatency => 'First-byte Latency';

  @override
  String get speedTestSampleSize => 'Sample Size';

  @override
  String get speedTestElapsedTime => 'Elapsed Time';

  @override
  String get speedTestTestedPath => 'Tested Path';

  @override
  String get speedTestRunAgain => 'Run Again';

  @override
  String get serverRemoteUrlLabel => 'Remote / Tailscale URL (optional)';

  @override
  String serverBackupUrlLabel(int index) {
    return 'Backup URL #$index';
  }

  @override
  String get serverRemoveUrlTooltip => 'Remove URL';

  @override
  String get serverAddUrlBtn => 'Add another Home/Away URL';

  @override
  String get connectRoleDesktop => 'Desktop';

  @override
  String get connectRoleTablet => 'Tablet';

  @override
  String get connectRoleTv => 'TV';

  @override
  String get connectRoleMobile => 'Mobile';

  @override
  String get connectRemoteTouchpad => 'Touchpad';

  @override
  String get connectRemoteDpad => 'D-Pad';

  @override
  String get connectRemoteTouchpadHint =>
      'Tap: Play/Pause · Swipe: Seek / Volume · 2x Tap: Fullscreen';

  @override
  String get connectRemoteFullscreen => 'Fullscreen';

  @override
  String get connectRemoteVolUpShort => 'Vol +';

  @override
  String get connectRemoteVolDownShort => 'Vol -';

  @override
  String get connectRemoteDpadUp => 'Up';

  @override
  String get connectRemoteDpadDown => 'Down';

  @override
  String get connectRemoteDpadLeft => 'Left';

  @override
  String get connectRemoteDpadRight => 'Right';

  @override
  String get connectRemoteMenuInfo => 'Menu / Info';

  @override
  String get connectRemoteNextTrack => 'Next Track';

  @override
  String get connectRemoteSubtitle => 'Subtitle';

  @override
  String get connectRemoteCycle => 'Cycle';

  @override
  String get connectRemoteToggle => 'Toggle';

  @override
  String get connectRemoteKeyboard => 'Keyboard';

  @override
  String get connectRemoteJumpText => 'Jump / Text';

  @override
  String get connectRemoteSwitchDevice => 'Switch Device';

  @override
  String get connectRemotePrevEpisode => 'Previous Episode';

  @override
  String get connectRemoteNextEpisode => 'Next Episode';

  @override
  String get connectRemotePrevious => 'Previous';

  @override
  String get connectRemoteNext => 'Next';

  @override
  String get connectRemoteRewind10 => 'Rewind 10s';

  @override
  String get connectRemoteForward30 => 'Forward 30s';

  @override
  String get connectRemoteMute => 'Mute';

  @override
  String get connectRemoteVolDown => 'Volume Down';

  @override
  String get connectRemoteVolUp => 'Volume Up';

  @override
  String get connectRemoteKeyboardTitle => 'Remote Keyboard & Jump';

  @override
  String get connectRemoteKeyboardLabel => 'Timestamp (e.g. 12:30) or text';

  @override
  String get connectRemoteKeyboardHint => '12:30, 1:05:00, or search text';

  @override
  String get connectRemoteSend => 'Send';

  @override
  String get connectRemoteAudioTrack => 'Audio Track';

  @override
  String connectRemoteVolumeHint(int pct) {
    return 'Volume $pct%';
  }

  @override
  String connectRemoteSpeedHint(String speed) {
    return 'Speed $speed';
  }

  @override
  String connectRemoteSeekHint(String time) {
    return 'Seek $time';
  }

  @override
  String connectRemoteSentHint(String text) {
    return 'Sent: $text';
  }

  @override
  String get connectRemotePhoneRemote => 'Phone Remote';

  @override
  String get connectRemoteFullScreenPad => 'Full-Screen Pad';

  @override
  String connectRemoteOnScreen(String title) {
    return 'On Screen · $title';
  }

  @override
  String get connectRemotePanelSubtitle => 'Touchpad · D-Pad · Cinema Controls';

  @override
  String get connectRemoteQuickPlayPause => 'Quick Play / Pause';

  @override
  String connectRemoteInputReceived(String text) {
    return 'Remote input: $text';
  }

  @override
  String get engineBackgroundAudioTitle => 'Background Audio Playback';

  @override
  String get engineBackgroundAudioSubtitle =>
      'Keep audio playing when leaving the app, with lock-screen, Bluetooth & OS media controls';

  @override
  String get engineAfrTitle => '24p Auto Frame-Rate Matching (AFR)';

  @override
  String get engineAfrSubtitle =>
      'Match display refresh rate to video fps (e.g. 23.976fps → 47.95/24Hz) to eliminate 3:2 judder';

  @override
  String get engineAfrAllowNonSeamlessTitle => 'Allow non-seamless mode switch';

  @override
  String get engineAfrAllowNonSeamlessSubtitle =>
      'May cause a brief HDMI or screen blink when switching modes';

  @override
  String get playerTabletopMode => 'Tabletop Mode';

  @override
  String get playerExitTabletopMode => 'Exit Tabletop Mode';

  @override
  String get playerVideoFitCropShort => 'Crop';

  @override
  String get playerTabletopPictureEq => 'Picture EQ';

  @override
  String get playerTabletopResetEq => 'Reset EQ';

  @override
  String get playerTabletopNoAudioTracks => 'No audio tracks available';

  @override
  String get playerTabletopNoChapters => 'No chapters in this video';

  @override
  String get playerTabletopSingleVideo => 'Single video playback';

  @override
  String get serverDirectModeTitle => 'Direct Mode (Zero-Index)';

  @override
  String get serverDirectModeBadge => 'ZERO-INDEX';

  @override
  String get serverDirectModeSubtitle =>
      'Instant live browsing & search for large Jellyfin/Emby/Plex libraries without local scanning';

  @override
  String get serverAddBrowse => 'Add & Browse';

  @override
  String get sourcesScanModeDirect => 'Direct Mode';

  @override
  String get sourcesBrowseDirectBtn => 'Browse Direct';

  @override
  String get sourcesSavedSourcesHeading => 'Saved Sources';

  @override
  String get sourcesQuickMenuBadge => 'QUICK MENU';

  @override
  String get sourcesDirectModeHint =>
      'Live Zero-Index · No local scan required';

  @override
  String directSearchHint(String name) {
    return 'Search $name directly...';
  }

  @override
  String get directClearSearch => 'Clear search';

  @override
  String get directConnectedTitle => 'Connected in Direct Mode';

  @override
  String get directConnectedSubtitle =>
      'Select a library above or search to browse your server live.';

  @override
  String directResultsCount(int count) {
    return '$count results';
  }

  @override
  String directItemsCount(int count) {
    return '$count items';
  }

  @override
  String get directSortBy => 'Sort by';

  @override
  String get directSortTitleAsc => 'Title A–Z';

  @override
  String get directSortTitleDesc => 'Title Z–A';

  @override
  String directNoMatchingItems(String name) {
    return 'No matching items on $name';
  }

  @override
  String get directNoItemsInView => 'No items in this view';

  @override
  String get directLoading => 'Loading...';

  @override
  String get directServerRequestFailed => 'Server request failed';

  @override
  String get directItemFallbackTitle => 'Direct Item';

  @override
  String directUpdateWatchedFailed(String error) {
    return 'Failed to update watched state: $error';
  }

  @override
  String directUpdateFavoriteFailed(String error) {
    return 'Failed to update favorite state: $error';
  }

  @override
  String directStartPlaybackFailed(String error) {
    return 'Unable to start playback: $error';
  }

  @override
  String get directWatchedBadge => 'WATCHED';

  @override
  String directChaptersCount(int count) {
    return '$count Chapters';
  }

  @override
  String get directIntroSkipBadge => 'Intro Skip';

  @override
  String directResumeAt(String time) {
    return 'Resume · $time';
  }

  @override
  String directPlayEpisode(String code) {
    return 'Play $code';
  }

  @override
  String directResumeEpisodeAt(String code, String time) {
    return 'Resume $code · $time';
  }

  @override
  String get directRemoveFavorite => 'Remove Favorite';

  @override
  String get directReadMore => 'Read more';

  @override
  String get directMediaTracks => 'Media Tracks';

  @override
  String get directPlayEpisodeTooltip => 'Play episode';

  @override
  String get directLoadItemFailed => 'Failed to load item details';

  @override
  String get navCompactRail => 'Compact Rail';

  @override
  String get navExpandRail => 'Expand Rail';

  @override
  String get navOpenUrlShortcut => 'Open URL (Ctrl+U)';

  @override
  String get navToolsTooltip => 'Tools';

  @override
  String get workbenchTitle => 'Match Workbench';

  @override
  String get workbenchSubtitle =>
      'Smart-parse messy NAS paths, pick exact matches, and export Kodi/TMM .nfo';

  @override
  String get workbenchSourceLabel => 'Source';

  @override
  String get workbenchAllSources => 'All Sources';

  @override
  String get workbenchFilterUnmatched => 'Unmatched';

  @override
  String get workbenchFilterPendingReview => 'Pending Review';

  @override
  String get workbenchFilterMissingPoster => 'Missing Poster';

  @override
  String get workbenchFilterAll => 'All';

  @override
  String get workbenchStatusMatched => 'Matched';

  @override
  String get workbenchSmartAutoScrape => 'Smart Auto-Scrape';

  @override
  String get workbenchBatchExportNfo => 'Batch Export .nfo';

  @override
  String get workbenchWriteNfoToggle => 'Write .nfo';

  @override
  String get workbenchExportNfo => 'Export .nfo';

  @override
  String get workbenchAccept => 'Accept';

  @override
  String get workbenchDismiss => 'Dismiss';

  @override
  String get workbenchPickMatch => 'Pick Match';

  @override
  String get workbenchOpenButton => 'Open Match Workbench';

  @override
  String get workbenchEmpty => 'No items need match review in this view';

  @override
  String workbenchSmartScrapeSummary(
    int processed,
    int autoApplied,
    int pendingReview,
    int noMatch,
  ) {
    return 'Smart scrape complete: $processed processed, $autoApplied matched, $pendingReview pending, $noMatch unmatched';
  }

  @override
  String workbenchSmartScrapeNfoSuffix(int count) {
    return ', $count .nfo written';
  }

  @override
  String workbenchBatchNfoSummary(
    int written,
    int skipped,
    int episodesWritten,
    int artworkWritten,
  ) {
    return 'Batch .nfo export complete: $written written, $skipped skipped, $episodesWritten episodes, $artworkWritten artwork';
  }

  @override
  String workbenchMatchApplied(String title) {
    return 'Match applied: $title';
  }

  @override
  String workbenchMatchUpdated(String title) {
    return 'Updated match: $title';
  }

  @override
  String workbenchExportedNfo(String path) {
    return 'Exported .nfo: $path';
  }

  @override
  String get fixMatchApplyToSeries => 'Apply to whole series';

  @override
  String get fixMatchWriteNfoArtwork => 'Write Kodi/TMM .nfo + artwork';

  @override
  String get healthBatchScrapeAll => 'Batch Scrape All';

  @override
  String healthBatchScrapeDone(
    int autoApplied,
    int pendingReview,
    int noMatch,
  ) {
    return 'Batch scrape done: $autoApplied applied, $pendingReview pending, $noMatch unmatched';
  }

  @override
  String healthReviewQueueCount(int count) {
    return 'Review Queue ($count)';
  }

  @override
  String get officialPluginsHeaderTitle => 'Official Modular Plugins';

  @override
  String get officialPluginsHeaderSubtitle =>
      'All OFF by default · Pure Local & NAS Cinema Core';

  @override
  String get officialPluginTagOfficial => 'OFFICIAL';

  @override
  String get officialPluginStatusOn => 'ON';

  @override
  String get officialPluginStatusOff => 'OFF';

  @override
  String get officialPluginOnlineAnimeTitle => 'Online Anime (Kazumi Rules)';

  @override
  String get officialPluginOnlineAnimeDesc =>
      'Unlocks Online Anime tab & user-supplied Kazumi JSON rule engine (zero bundled streaming sources).';

  @override
  String get officialPluginIptvTitle => 'IPTV Live TV';

  @override
  String get officialPluginIptvDesc =>
      'Unlocks Live TV tab for user-supplied M3U/M3U8 playlists & XMLTV EPG (zero bundled channels).';

  @override
  String get officialPluginNsfwTitle =>
      'NSFW Online Metadata & Private Vault (Peach-Mitao + MHTI)';

  @override
  String get officialPluginNsfwDesc =>
      'Unlocks Peach/MHTI parsing, opt-in TMDB R18 or custom backend, cover crop & Private Vault (zero bundled content).';

  @override
  String get officialPluginConfigure => 'Configure';

  @override
  String get officialPluginOpenVault => 'Open Vault';

  @override
  String get officialPluginTagBlur => 'BLUR';

  @override
  String get officialPluginTagPin => 'PIN';

  @override
  String get officialPluginNsfwEnabledSnack =>
      'Official NSFW Metadata & Private Vault enabled';

  @override
  String get officialPluginNsfwDisabledSnack =>
      'Official NSFW plugin disabled and Private Vault locked';

  @override
  String get pluginsCommunityHeader => 'Community Rules & Extensions';

  @override
  String get pluginsChannelOpenSource => 'Open Source';

  @override
  String get pluginsChannelAppStore => 'App Store';

  @override
  String get pluginsInstallPdExampleBtn =>
      'Install Internet Archive Public Domain Example';

  @override
  String pluginsInstalledPdExampleSnack(int count) {
    return 'Installed Internet Archive Public Domain example ($count)';
  }

  @override
  String get pluginsAppStorePolicyNote =>
      'App Store channel policy (PRD 4.8): third-party scraping and 18+ plugins are hidden.';

  @override
  String get nsfwConfigSheetTitle => 'NSFW Metadata & Private Vault Settings';

  @override
  String get nsfwConfigLocalFirstNote =>
      'Local-first: Your own local and NAS .nfo sidecar files and local covers work cleanly offline even without enabling TMDB R18 or any custom online scraper.';

  @override
  String get nsfwConfigOnlineSourcesHeader =>
      'Online Metadata Sources (Optional)';

  @override
  String get nsfwConfigTmdbR18Title => 'TMDB R18 Lookup (include_adult=true)';

  @override
  String get nsfwConfigTmdbR18Subtitle =>
      'Opt in to TMDB adult results when matching OVA or adult titles.';

  @override
  String get nsfwConfigTestR18Btn => 'Test R18 Visibility';

  @override
  String get nsfwConfigTesting => 'Testing…';

  @override
  String nsfwConfigR18VisibleCount(int count) {
    return 'R18 VISIBLE ($count)';
  }

  @override
  String get nsfwConfigR18NotVisible => 'NOT VISIBLE';

  @override
  String get nsfwConfigCustomBackendTitle => 'Custom MetaTube / MHTI Backend';

  @override
  String get nsfwConfigTokenSavedTag => 'TOKEN SAVED';

  @override
  String get nsfwConfigBackendUrlLabel => 'Backend Base URL';

  @override
  String get nsfwConfigTokenLabel => 'Bearer Token (Keychain, Optional)';

  @override
  String get nsfwConfigTokenHintReplace => 'Enter new token to replace';

  @override
  String get nsfwConfigTokenHintOptional => 'Leave empty if not required';

  @override
  String get nsfwConfigClearTokenBtn => 'Clear Saved Token';

  @override
  String get nsfwConfigTokenClearedMsg => 'Custom endpoint token cleared';

  @override
  String get nsfwConfigArtworkPrivacyHeader => 'Artwork & Discreet Privacy';

  @override
  String get nsfwConfigAutoCropTitle => 'Auto Right-Half Poster Crop (47.2%)';

  @override
  String get nsfwConfigAutoCropSubtitle =>
      'Crop 2:3 portrait posters from the right 47.2% of landscape covers.';

  @override
  String get nsfwConfigBlurTitle => 'Discreet Blur Mode';

  @override
  String get nsfwConfigBlurSubtitle =>
      'Blur posters and fanart thumbnails by default inside Private Vault.';

  @override
  String get nsfwConfigPinLockHeader => 'Private Vault PIN Lock';

  @override
  String get nsfwConfigPinActiveTag => 'PIN ACTIVE';

  @override
  String get nsfwConfigPinNoneTag => 'NO PIN';

  @override
  String get nsfwConfigNewPinLabel => 'New Vault PIN (4+ chars)';

  @override
  String get nsfwConfigSetPinLabel => 'Set Vault PIN (4+ chars)';

  @override
  String get nsfwConfigChangePinBtn => 'Change PIN';

  @override
  String get nsfwConfigSetPinBtn => 'Set PIN';

  @override
  String get nsfwConfigClearPinBtn => 'Clear PIN';

  @override
  String get nsfwConfigPinMinCharsError =>
      'Vault PIN must be at least 4 characters';

  @override
  String get nsfwConfigPinUpdatedMsg => 'Vault PIN updated';

  @override
  String get nsfwConfigPinClearedMsg => 'Vault PIN cleared';

  @override
  String get nsfwConfigSavedMsg => 'Configuration saved';

  @override
  String get nsfwConfigSaveSettingsBtn => 'Save Settings';

  @override
  String get nsfwConfigSaving => 'Saving…';

  @override
  String get nsfwDisclaimerTitle =>
      '18+ Adult Metadata & Compliance Disclaimer';

  @override
  String get nsfwDisclaimerIntro =>
      'Please read all 6 terms below carefully before opting into the Official NSFW Metadata & Private Vault plugin (Peach-Mitao + MHTI).';

  @override
  String get nsfwDisclaimerClause1Title =>
      '1. Age Requirement (18+ / Legal Majority)';

  @override
  String get nsfwDisclaimerClause1Body =>
      'You confirm that you are at least 18 years old and have reached the age of legal majority in your country, state, or jurisdiction, and that you are legally permitted to access adult-oriented media metadata and manage your own personal media files. This plugin is strictly not intended for minors. On shared or family devices, you should configure a Vault PIN lock before enabling.';

  @override
  String get nsfwDisclaimerClause2Title =>
      '2. Pure Local & Personal Library Tool (Zero Bundled Content)';

  @override
  String get nsfwDisclaimerClause2Body =>
      'Fira Player is a pure local and NAS cinema media player. Neither Fira Player nor this official plugin bundles, hosts, streams, or indexes any adult media files, streaming URLs, torrent or magnet indexers, or pre-configured third-party adult scraping websites. Your own local or NAS .nfo sidecar files and local cover artwork continue to work cleanly offline without any online scraping.';

  @override
  String get nsfwDisclaimerClause3Title =>
      '3. User Legal & Regulatory Responsibility';

  @override
  String get nsfwDisclaimerClause3Body =>
      'You bear sole legal and regulatory responsibility for the legality, ownership, storage, and use of all media files stored on your local drives, NAS, or personal servers. You are likewise solely responsible for any TMDB API keys or external self-hosted or third-party MetaTube/MHTI-compatible metadata endpoints you choose to configure, and for complying with all applicable laws and third-party terms.';

  @override
  String get nsfwDisclaimerClause4Title =>
      '4. Third-Party Metadata Services & Zero-Telemetry Privacy';

  @override
  String get nsfwDisclaimerClause4Body =>
      'Only when you explicitly enable TMDB R18 (include_adult=true) or configure a custom MetaTube/MHTI-compatible metadata backend URL will Fira Player transmit parsed release codes or titles directly from your device to the server you selected. Fira Player operates no central proxy for metadata queries and collects zero telemetry, viewing history, library inventories, or usage logs.';

  @override
  String get nsfwDisclaimerClause5Title =>
      '5. Local Privacy & Discreet Vault Isolation';

  @override
  String get nsfwDisclaimerClause5Body =>
      'Items marked NSFW and sources flagged as private are strictly isolated from standard Home, Library, Search, Continue Watching, Smart Collections, and Viewing Stats views. The Private Vault starts locked on every app launch, automatically re-locks whenever the app is paused or hidden in the background, and supports an optional salted SHA-256 Vault PIN and Discreet Thumbnail Blur. Physical device security, OS-level backups, screenshots, and screen sharing remain your responsibility.';

  @override
  String get nsfwDisclaimerClause6Title =>
      '6. Reversible Opt-In & Store Distribution Compliance';

  @override
  String get nsfwDisclaimerClause6Body =>
      'This official plugin is strictly disabled by default and permanently hidden in App Store distribution builds. Your opt-in is fully reversible at any time from the Plugins Hub: disabling it immediately deactivates online NSFW lookups and filename parsing, locks the session, and hides all Private Vault UI entry points without deleting any of your local or NAS files.';

  @override
  String get nsfwDisclaimerAcceptCheckbox =>
      'I confirm I am 18+ and have read, understood, and agree to all terms above';

  @override
  String get nsfwDisclaimerEnableBtn => 'Enable Official Plugin';

  @override
  String get nsfwPinUnlockTitle => 'Unlock Private Vault';

  @override
  String get nsfwPinSetTitle => 'Set Vault PIN';

  @override
  String get nsfwPinChangeTitle => 'Change Vault PIN';

  @override
  String get nsfwPinUnlockSubtitle =>
      'Enter your Vault PIN to view private items for this session.';

  @override
  String get nsfwPinSetSubtitle =>
      'Choose a 4–12 digit PIN. The Private Vault locks automatically when the app moves to the background.';

  @override
  String get nsfwPinFieldLabel => 'Vault PIN';

  @override
  String get nsfwPinNewFieldLabel => 'New PIN';

  @override
  String get nsfwPinConfirmFieldLabel => 'Confirm PIN';

  @override
  String get nsfwPinErrorEmpty => 'Please enter a PIN.';

  @override
  String get nsfwPinErrorTooShort => 'PIN must be at least 4 digits.';

  @override
  String get nsfwPinErrorMismatch => 'PIN entries do not match.';

  @override
  String get nsfwPinErrorIncorrect => 'Incorrect PIN. Please try again.';

  @override
  String get nsfwPinRemoveBtn => 'Remove PIN';

  @override
  String get nsfwPinUnlockBtn => 'Unlock';

  @override
  String get nsfwPinSaveBtn => 'Save PIN';

  @override
  String get nsfwVaultTitle => 'Private Vault';

  @override
  String get nsfwVaultBackTooltip => 'Back';

  @override
  String get nsfwVaultDisabledTitle => 'Private Vault Disabled';

  @override
  String get nsfwVaultDisabledBody =>
      'Enable the Official NSFW Metadata Plugin in Plugins Hub to access your isolated local Private Vault. No private data is queried while disabled.';

  @override
  String get nsfwVaultBackToLibrary => 'Back to Library';

  @override
  String get nsfwVaultLockedTitle => 'Private Vault Locked';

  @override
  String get nsfwVaultLockedPinBody =>
      'Enter your Vault PIN to unlock this session. The vault auto-locks when the app moves to the background.';

  @override
  String get nsfwVaultLockedNoPinBody =>
      'Unlock this session to browse your isolated local Private Vault. The vault auto-locks when the app moves to the background.';

  @override
  String get nsfwVaultUnlockBtn => 'Unlock Vault';

  @override
  String get nsfwVaultUnlockedSession => 'Unlocked for this session';

  @override
  String nsfwVaultItemCount(int count) {
    return '$count private items';
  }

  @override
  String get nsfwVaultBlurTooltipOn => 'Disable Thumbnail Blur';

  @override
  String get nsfwVaultBlurTooltipOff => 'Blur Thumbnails';

  @override
  String get nsfwVaultBlurShort => 'Blur';

  @override
  String get nsfwVaultBlurredLabel => 'Blurred';

  @override
  String get nsfwVaultClearLabel => 'Clear';

  @override
  String get nsfwVaultLockBtn => 'Lock';

  @override
  String get nsfwVaultPinUpdatedSnack => 'Vault PIN settings updated.';

  @override
  String get nsfwVaultSearchHint => 'Search release code (ABC-123) or title';

  @override
  String get nsfwVaultSortTooltip => 'Sort';

  @override
  String get nsfwVaultSortRecentlyAdded => 'Recently Added';

  @override
  String get nsfwVaultSortReleaseCode => 'Release Code A–Z';

  @override
  String get nsfwVaultSortTitle => 'Title A–Z';

  @override
  String get nsfwVaultSortYear => 'Newest Year';

  @override
  String get nsfwVaultSortRating => 'Highest Rated';

  @override
  String get nsfwVaultFilterSubtitled => 'Subtitled (-C)';

  @override
  String get nsfwVaultFilterUncensored => 'Uncensored (-U)';

  @override
  String get nsfwVaultFilterClear => 'Clear';

  @override
  String get nsfwVaultClearFilters => 'Clear Filters';

  @override
  String get nsfwVaultFacetPerformers => 'Performers';

  @override
  String get nsfwVaultFacetStudios => 'Studios / Makers';

  @override
  String get nsfwVaultFacetSeries => 'Series';

  @override
  String get nsfwVaultLoadFailed => 'Failed to Load Vault';

  @override
  String get nsfwVaultRetry => 'Retry';

  @override
  String get nsfwVaultEmptyFilteredTitle => 'No Matching Vault Items';

  @override
  String get nsfwVaultEmptyFilteredBody =>
      'Try a different release code or clear active filters.';

  @override
  String get nsfwVaultEmptyTitle => 'Private Vault is Empty';

  @override
  String get nsfwVaultEmptyBody =>
      'Mark a local source or individual item as private to keep it isolated here.';

  @override
  String get nsfwVaultCropCoverTitle => 'Crop Cover (2:3)';

  @override
  String get nsfwVaultCropCoverSubtitle =>
      'Crop right half of landscape fanart to 2:3 portrait';

  @override
  String get nsfwVaultMoveOutTitle => 'Move out of Private Vault';

  @override
  String get nsfwVaultMoveOutSubtitle =>
      'Return this item to the standard library';

  @override
  String get nsfwVaultMovedOutSnack => 'Moved out of Private Vault.';

  @override
  String get nsfwVaultCoverCroppedSnack => 'Cover cropped to 2:3 portrait.';

  @override
  String nsfwVaultCropFailedSnack(String error) {
    return 'Failed to crop cover: $error';
  }

  @override
  String nsfwVaultActionFailedSnack(String error) {
    return 'Action failed: $error';
  }

  @override
  String get nsfwDetailSectionTitle => 'Catalog & Cover';

  @override
  String get nsfwDetailCropLandscapeBtn => 'Crop Landscape Cover (2:3)';

  @override
  String get nsfwDetailTagSubtitled => '-C Subtitled';

  @override
  String get nsfwDetailTagUncensored => '-U Uncensored';

  @override
  String nsfwDetailTagStudio(String name) {
    return 'Studio · $name';
  }

  @override
  String nsfwDetailTagMaker(String name) {
    return 'Maker · $name';
  }

  @override
  String nsfwDetailTagSeries(String name) {
    return 'Series · $name';
  }

  @override
  String get onlineSubTitle => 'Online Subtitles';

  @override
  String get onlineSubProvidersSubtitle =>
      'SubtitleCat · Thunder · Shooter · OpenSubtitles';

  @override
  String get onlineSubHashMatchChip => 'Hash Match';

  @override
  String get onlineSubQueryHint => 'Search subtitles by title…';

  @override
  String get onlineSubSearchBtn => 'Search';

  @override
  String get onlineSubEnterTitleError => 'Enter a title to search';

  @override
  String get onlineSubCoreUnavailable =>
      'Native core unavailable for online subtitle search';

  @override
  String get onlineSubNoMatches =>
      'No matching subtitles found. Try simplifying the title or using the original title.';

  @override
  String onlineSubAllProvidersFailed(String error) {
    return 'All subtitle providers failed. Check your network and retry ($error)';
  }

  @override
  String get onlineSubDownloading => 'Downloading & mounting subtitle…';

  @override
  String get onlineSubDownloadCoreUnavailable =>
      'Download failed: core unavailable';

  @override
  String get onlineSubBadgeHashMatch => 'HASH MATCH';

  @override
  String get onlineSubBadgeTrusted => 'TRUSTED';

  @override
  String get onlineSubDownloadTooltip => 'Download & Mount';

  @override
  String get onlineSubProviderThunder => 'Thunder';

  @override
  String get onlineSubProviderShooter => 'Shooter';

  @override
  String get onlineSubProviderZimuku => 'Zimuku';

  @override
  String get onlineSubLangZhCn => 'ZH-CN';

  @override
  String get onlineSubLangZhTw => 'ZH-TW';

  @override
  String get onlineSubLangEn => 'EN';

  @override
  String get onlineSubLangJa => 'JA';

  @override
  String get navNsfw => 'NSFW';

  @override
  String get nsfwHubModeOnline => 'Online NSFW';

  @override
  String get nsfwHubModeVault => 'Private Vault';

  @override
  String get nsfwOnlineSearchHint =>
      'Search online NSFW rules (title, code, actress…)';

  @override
  String get nsfwOnlineManageRules => 'NSFW Rules';

  @override
  String get nsfwOnlineRulesSheetTitle => 'NSFW Online Rules';

  @override
  String get nsfwOnlineRulesDisclaimer =>
      'Compliance Notice: Fira Player bundles zero adult websites or streams. All Kazumi-compatible rules are user-supplied and strictly isolated from the Anime tab and standard library.';

  @override
  String get nsfwOnlineEmptyRulesTitle => 'No NSFW Rules Imported';

  @override
  String get nsfwOnlineEmptyRulesBody =>
      'Import user-supplied Kazumi-compatible JSON, Base64, or URL rule collections to search and stream online inside this private space.';

  @override
  String get nsfwOnlineTabFavorites => 'Favorites';

  @override
  String get nsfwOnlineTabHistory => 'History';

  @override
  String get nsfwOnlineEmptyFavoritesTitle => 'No Saved Favorites Yet';

  @override
  String get nsfwOnlineEmptyFavoritesBody =>
      'Bookmark any online title to build an isolated private watchlist.';

  @override
  String get nsfwOnlineEmptyHistoryTitle => 'No Online Watch History';

  @override
  String get nsfwOnlineEmptyHistoryBody =>
      'Watch history from online NSFW rules stays strictly isolated inside this private space.';

  @override
  String get nsfwOnlineClearHistory => 'Clear History';

  @override
  String get nsfwOnlineHistoryCleared => 'Online NSFW history cleared';

  @override
  String get nsfwOnlineRuleTestBtn => 'Test';

  @override
  String nsfwOnlineRuleTestTitle(String name) {
    return 'Test Rule: $name';
  }

  @override
  String get nsfwOnlineRuleTestHint => 'Enter test keyword or code…';

  @override
  String get nsfwOnlineRuleTestEmpty => '0 matches returned for this keyword.';

  @override
  String get nsfwOnlineCopyBase64 => 'Copy Base64';

  @override
  String get nsfwOnlineCopyJson => 'Copy JSON';

  @override
  String nsfwOnlineImportedCount(int count) {
    return 'Imported $count NSFW rule(s)';
  }

  @override
  String nsfwOnlineSourcesMatched(int hits, int total) {
    return '$hits/$total sources matched';
  }

  @override
  String nsfwOnlineSearchingSources(int completed, int total) {
    return 'Searching $completed/$total';
  }

  @override
  String nsfwOnlineUnavailableSources(int count) {
    return '$count empty or blocked source(s)';
  }

  @override
  String get nsfwOnlineRetrySource => 'Retry';

  @override
  String get nsfwOnlineEditKeyword => 'Edit Keyword';

  @override
  String get nsfwOnlineOpenBrowser => 'Browser';

  @override
  String get nsfwOnlineEpisodeList => 'Episodes';

  @override
  String get nsfwOnlineReverseOrder => 'Reverse';

  @override
  String get nsfwOnlineSwitchSource => 'Switch Source';

  @override
  String get nsfwOnlineNoRoads =>
      'No playable routes or episodes were parsed from this page.';

  @override
  String get nsfwOnlineResolvingStream => 'Resolving stream…';

  @override
  String get officialPluginOpenNsfwTab => 'Open NSFW Tab';

  @override
  String get officialPluginNsfwTabActiveTag => 'Sidebar Tab On';

  @override
  String get appWindowTitle => 'Fira Player';

  @override
  String get playerOsdAlwaysOnTop => 'Always on Top';

  @override
  String get playerOsdUnpinWindow => 'Unpin Window';

  @override
  String get playerOsdBookmarks => 'Bookmarks';

  @override
  String get librarySortAscShort => 'ASC';

  @override
  String get librarySortDescShort => 'DESC';

  @override
  String get mediaProfileRestrictedTitle => 'Content Restricted';

  @override
  String get mediaProfileRestrictedBody =>
      'This title is restricted by the active family profile content rating.';

  @override
  String get settingsThemeOledDarkOnlyHint =>
      'Available in Dark or System Dark theme';

  @override
  String get navMore => 'More';

  @override
  String get cmdPaletteOpenUrl => 'Open Stream / URL';

  @override
  String get cmdPaletteSwitchProfile => 'Switch Family Profile';

  @override
  String get cmdPaletteScanAll => 'Scan All Media Sources';

  @override
  String get cmdPaletteToggleTheme => 'Cycle Theme (Dark / Light / System)';

  @override
  String get cmdPaletteToggleTvMode => 'Toggle 10-Foot TV Mode';

  @override
  String get playlistDropEmpty => 'No playable items found in playlist.';

  @override
  String playlistDropFailed(String error) {
    return 'Failed to open playlist: $error';
  }

  @override
  String get libraryNewCustomLibrary => 'New Custom Library';

  @override
  String get navPodcasts => 'Podcasts';

  @override
  String get navDiscover => 'Discover';

  @override
  String get libraryBatchSelect => 'Select Items';

  @override
  String get libraryBatchExitSelect => 'Done Selecting';

  @override
  String get bookmarksHubTitle => 'Video Bookmarks';

  @override
  String get openLocalPlaylistLabel => 'Open Local Playlist';

  @override
  String get shaderStudioTitle => 'Shader Studio';

  @override
  String get castManualIpHint => 'TV IP or UPnP URL (e.g. 192.168.1.88)';

  @override
  String get castManualConnect => 'Connect';

  @override
  String castManualNotFound(String target) {
    return 'No DLNA renderer found at $target';
  }

  @override
  String get castModeDirectBanner => 'Direct playback · TV streams directly';

  @override
  String get castModeRelayBanner => 'LAN relay active · keep device awake';

  @override
  String get castResumeLocally => 'Continue on This Device';

  @override
  String get searchPinyinSuggestionsLabel => 'Local Suggestions';

  @override
  String get lanPushTitle => 'Send from Phone (LAN QR)';

  @override
  String get lanPushSubtitle =>
      'Scan with your phone camera on the same Wi-Fi to send URLs, subtitles, server addresses, or a TMDB key.';

  @override
  String get lanPushScanHint =>
      'Open this link on a phone on the same Wi-Fi to view and copy the sanitized Markdown report.';

  @override
  String lanPushReceivedToast(String kind) {
    return 'Received from phone: $kind';
  }

  @override
  String get lanPushSecurityNote =>
      'One-time 192-bit token on local Wi-Fi only. Port closes immediately when this dialog closes.';

  @override
  String get lanPushRetry => 'Retry';

  @override
  String get crashBlackboxTitle => 'Crash & Playback Diagnostics';

  @override
  String get crashBlackboxAbnormalExit => 'ABNORMAL EXIT';

  @override
  String get crashBlackboxNormalExit => 'NORMAL EXIT';

  @override
  String get crashBlackboxQrExport => 'QR Export';

  @override
  String get crashBlackboxQrTitle => 'Scan QR to Export to Phone';

  @override
  String get crashBlackboxQrUnavailable =>
      'LAN QR export requires an active local core.';

  @override
  String get crashBlackboxClearLogs => 'Clear Logs';

  @override
  String get crashBlackboxClearedToast => 'Local diagnostic logs cleared.';

  @override
  String get lanSyncTitle => 'LAN Watch-Progress Sync';

  @override
  String get lanSyncSubtitle =>
      'Automatically discover Fira Player devices on the same Wi-Fi to merge watch history and resume positions without a NAS or server.';

  @override
  String get lanSyncEnable => 'Enable LAN progress sync';

  @override
  String get lanSyncPrivacyNote => 'Progress Only · Zero Credentials';

  @override
  String lanSyncPeersOnline(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count devices online',
      one: '1 device online',
    );
    return '$_temp0';
  }

  @override
  String get lanSyncNoPeers =>
      'Listening on local Wi-Fi… Open Fira Player on another device on the same network.';

  @override
  String get lanSyncSyncNow => 'Sync Now';

  @override
  String lanSyncMergedToast(int merged, int peers) {
    return 'LAN sync complete · merged $merged updates from $peers devices';
  }

  @override
  String get playerDoviShaderFallback =>
      'Experimental Dolby Vision P5 Static Shader';

  @override
  String get playerDoviShaderFallbackDesc =>
      'Applies an experimental static color transform for Dolby Vision Profile 5. It does not apply frame-level RPU metadata and may be inaccurate.';

  @override
  String get playerLowRamProfileBadge => 'Low-RAM Adaptive Profile';

  @override
  String get playerPgsUnsupportedHint =>
      'This build lacks a PGS bitmap subtitle decoder; select a text subtitle track instead.';

  @override
  String get playerLinkRefreshedToast =>
      'Stream link expired — refreshed automatically.';

  @override
  String get playerStallDowngradePrompt =>
      'Frequent buffering detected. Lower stream quality for smoother playback?';

  @override
  String get communitySourceUnofficialBadge => 'Community · Unofficial';

  @override
  String get communityBridgeTitle => 'Community Source Bridge';

  @override
  String communitySourcesCountSubtitle(int count) {
    return '$count user-imported source(s)';
  }

  @override
  String get communityAddSourceTitle => 'Add Community Source';

  @override
  String get communityAddSourceBtn => 'Add Source';

  @override
  String get communityRevokeTooltip => 'Revoke consent & clear sources';

  @override
  String get communitySourceRevokedSnack =>
      'Consent revoked and all imported community sources cleared.';

  @override
  String communityImportSuccessSnack(int count) {
    return 'Imported $count community source(s).';
  }

  @override
  String get communityUnavailableKidsTitle => 'Blocked in Kids Mode';

  @override
  String get communityUnavailableKidsBody =>
      'Third-party community sources are automatically disabled while Kids Mode is active.';

  @override
  String get communityUnavailableAppStoreTitle =>
      'Unavailable on App Store Build';

  @override
  String get communityUnavailableAppStoreBody =>
      'Community Source Bridge is disabled in App Store distribution builds.';

  @override
  String get communityConsentGateTitle =>
      'Disabled by Default · Informed Consent Required';

  @override
  String get communityConsentGateBody =>
      'Fira Player ships zero built-in feeds or subscriptions. Enable this neutral parser only if you intend to import your own community-authored JSON/XML sources.';

  @override
  String get communityReviewDisclaimerBtn => 'Review Disclaimer & Enable';

  @override
  String get communityUnofficialBannerBody =>
      'User-supplied third-party feeds · Not affiliated with, verified, or hosted by Fira Player.';

  @override
  String communitySearchHint(String name) {
    return 'Search inside $name...';
  }

  @override
  String get communityCategoryAll => 'All';

  @override
  String get communityEmptySourcesTitle => 'No Community Sources Added';

  @override
  String get communityEmptySourcesBody =>
      'Tap \"Add Source\" above to import a user-supplied JSON/XML feed URL or subscription manifest.';

  @override
  String get communitySourcePausedTitle => 'Source Disabled';

  @override
  String get communityNoResultsTitle => 'No Videos Found';

  @override
  String get communityPrevPageBtn => 'Prev';

  @override
  String get communityNextPageBtn => 'Next';

  @override
  String get communityToggleSourceDisable => 'Disable Source';

  @override
  String get communityToggleSourceEnable => 'Enable Source';

  @override
  String get communityRemoveSourceMenu => 'Remove Source';

  @override
  String get communityImportTabFeedUrl => 'Feed URL';

  @override
  String get communityImportTabSubUrl => 'Subscription';

  @override
  String get communityImportTabPasteJson => 'Paste JSON';

  @override
  String get communitySourceNameLabel => 'Source Name';

  @override
  String get communityPasteJsonLabel =>
      'Subscription Manifest JSON or Source JSON';

  @override
  String get communityQrImportBtn => 'QR / Phone Push';

  @override
  String get communityImportSubmitBtn => 'Import';

  @override
  String get communityNoPlayableEpisodes =>
      'No playable http/https episodes available for this item.';

  @override
  String get communityDisclaimerTitle => 'Community Source Bridge Disclaimer';

  @override
  String get communityDisclaimerIntro =>
      'Please read carefully before enabling or importing any external community source.';

  @override
  String get communityDisclaimerClause1Title =>
      '1. Neutral Protocol Parser Only';

  @override
  String get communityDisclaimerClause1Body =>
      'Fira Player only provides a neutral, generic protocol parser for community-authored JSON/XML VOD feeds and subscription manifests. Fira Player does not host, index, proxy, or cache third-party media streams.';

  @override
  String get communityDisclaimerClause2Title =>
      '2. Strictly Unofficial Third-Party Origin';

  @override
  String get communityDisclaimerClause2Body =>
      'All rules, feeds, subscriptions, metadata, and playback URLs come exclusively from community or user-supplied sources. They are NOT official, NOT affiliated with, NOT verified, and NOT endorsed by Fira Player.';

  @override
  String get communityDisclaimerClause3Title =>
      '3. Zero Bundled Content & Strict Gating';

  @override
  String get communityDisclaimerClause3Body =>
      'Fira Player ships with zero built-in community sources or default subscriptions. This bridge is disabled by default, unavailable on App Store builds, blocked in Kids Mode, and can be revoked at any time to clear all imported sources.';

  @override
  String get communityDisclaimerClause4Title =>
      '4. User Legal & Copyright Responsibility';

  @override
  String get communityDisclaimerClause4Body =>
      'You are solely responsible for verifying that every source you import and every stream you play complies with applicable copyright, licensing, and local laws in your jurisdiction.';

  @override
  String get communityDisclaimerAcceptCheckbox =>
      'I understand all community sources are unofficial third-party content not provided by Fira Player, and I accept full legal & copyright responsibility.';

  @override
  String get communityDisclaimerCancelBtn => 'Cancel';

  @override
  String get communityDisclaimerConfirmBtn => 'Accept & Enable';

  @override
  String get commonCancel => 'Cancel';

  @override
  String get pluginsGenericActionFailed =>
      'Operation failed. Please try again.';

  @override
  String get communityQrUnsupportedKind =>
      'Unsupported QR payload type for Community Sources.';

  @override
  String get communityStreamBlockedSsrf =>
      'Blocked unsafe or private-network stream URL.';

  @override
  String get communityErrSsrfBlocked =>
      'Blocked unsafe or private-network URL by security policy.';

  @override
  String get communityErrInvalidUrl =>
      'Invalid URL format. Please enter a valid http/https address.';

  @override
  String get communityErrTimeout =>
      'Connection timed out. Please try again later.';

  @override
  String get communityErrResponseTooLarge =>
      'Remote feed response exceeded the 4 MiB safety limit.';

  @override
  String get communityErrRedirectLimit =>
      'Too many HTTP redirects from remote source.';

  @override
  String get communityErrParseError =>
      'Unable to parse feed or manifest format.';

  @override
  String get communityErrDisclaimerRequired =>
      'Please review and accept the disclaimer first.';

  @override
  String get communityErrUnavailable =>
      'Community Source Bridge is currently unavailable or disabled.';

  @override
  String get communityErrHttpError =>
      'Unable to reach the remote community source.';

  @override
  String get communityErrGeneric =>
      'Operation failed. Please check the source and try again.';

  @override
  String get communityApiUrlLabel => 'API URL (https://...)';

  @override
  String get communitySubManifestUrlLabel =>
      'Subscription Manifest URL (https://...)';

  @override
  String get communityRevokeConfirmBody =>
      'This will disable Community Source Bridge and permanently remove all imported third-party sources. Continue?';

  @override
  String get communityRevokeConfirmBtn => 'Clear All';

  @override
  String communityRemoveConfirmBody(String name) {
    return 'Remove \"$name\" from your Community Source list?';
  }

  @override
  String get communityRemoveConfirmBtn => 'Remove';

  @override
  String get communityFeedLoadFailedTitle => 'Failed to Load Feed';

  @override
  String get castManualProbeFooterTitle => 'Connect Manually by IP / UPnP URL';

  @override
  String castManualFoundToast(String name, String host) {
    return 'Found $name ($host)';
  }

  @override
  String get lanPushKidsBlocked => 'LAN phone push is disabled in Kids Mode.';

  @override
  String get lanPushInvalidStreamScheme =>
      'Rejected invalid stream URL scheme.';

  @override
  String get lanPushIptvImported => 'IPTV playlist imported from phone.';

  @override
  String lanPushIptvFailed(String error) {
    return 'IPTV import failed: $error';
  }

  @override
  String lanPushSubtitleSaved(String fileName) {
    return 'Subtitle saved: $fileName';
  }

  @override
  String lanPushSubtitleFailed(String error) {
    return 'Subtitle save failed: $error';
  }

  @override
  String get lanPushServerUrlCopied =>
      'Server URL copied. Paste it in Sources to connect.';

  @override
  String get lanPushTmdbSaved => 'TMDB API key saved.';

  @override
  String lanPushTmdbFailed(String error) {
    return 'Failed to save TMDB key: $error';
  }

  @override
  String get lanPushKindStreamUrl => 'Stream URL';

  @override
  String get lanPushKindIptvUrl => 'IPTV URL';

  @override
  String get lanPushKindIptvPlaylist => 'IPTV Playlist';

  @override
  String get lanPushKindCommunitySource => 'Community Source';

  @override
  String get lanPushKindSubtitle => 'Subtitle';

  @override
  String get lanPushKindServerUrl => 'Server URL';

  @override
  String get lanPushKindTmdbKey => 'TMDB Key';

  @override
  String get lanPushSessionExpired => 'QR session expired for security.';

  @override
  String get lanPushRegenerateBtn => 'Regenerate QR';

  @override
  String lanPushExpiresIn(String time) {
    return 'Expires in $time';
  }

  @override
  String get deepLinkProfileRestricted =>
      'This title is restricted or unavailable for the active profile.';

  @override
  String get deepLinkKidsBlockedOpenUrl =>
      'External URL playback is disabled in Kids Mode.';

  @override
  String get deepLinkKidsBlockedRuleImport =>
      'Rule plugin import is disabled in Kids Mode.';

  @override
  String get deepLinkAppStoreBlockedRuleImport =>
      'Rule plugins are disabled in App Store builds.';

  @override
  String get crashBlackboxClearConfirmTitle => 'Clear Diagnostic Logs?';

  @override
  String get crashBlackboxClearConfirmBody =>
      'This permanently deletes local crash breadcrumbs, render snapshots, and diagnostic logs.';

  @override
  String get crashBlackboxExitHistoryTitle => 'Android Exit History';

  @override
  String get crashBlackboxRenderSnapshotTitle => 'mpv Render Snapshot';

  @override
  String get engineAdvancedTuningTitle => 'Advanced Engine Tuning';

  @override
  String get engineAdvancedTuningSubtitle =>
      'Hardware decoding, HDR tone mapping, passthrough, cache & mpv.conf';

  @override
  String get qrPayloadTooLongError =>
      'Link is too long for a QR code. Use Copy instead.';

  @override
  String get networkReuseSavedHostHeading =>
      'Reuse saved NAS / server (skip IP & password)';

  @override
  String get sourcesAddSiblingFolder => 'Add another folder on this host';

  @override
  String get sourcesForceRescanSource => 'Force Rescan Source';

  @override
  String get sourcesScanErrorDetailTitle => 'Scan Error Details';

  @override
  String get sourcesCopyErrorBtn => 'Copy Error';

  @override
  String get sourcesErrorCopied => 'Error details copied to clipboard';

  @override
  String get mediaDetailMetadataLocked => 'Metadata Locked';

  @override
  String get mediaDetailMetadataLockedHint =>
      'Protected by local NFO lockdata — automatic scraping will not overwrite it.';

  @override
  String get homeRemovedFromContinueWatching =>
      'Removed from Continue Watching';

  @override
  String get downloadsAutoDownloadOff => 'Off';

  @override
  String get downloadsReservedLabel => 'Reserved';

  @override
  String get downloadsSourceChangedNotice =>
      'Source file changed since download started. Please re-download.';

  @override
  String get downloadsRedownloadBtn => 'Re-download';

  @override
  String get downloadsPauseAllBtn => 'Pause All';

  @override
  String get downloadsResumeAllBtn => 'Resume All';

  @override
  String get downloadsRetryFailedBtn => 'Retry Failed';

  @override
  String get downloadsClearCompletedBtn => 'Clear Completed';

  @override
  String downloadsBulkPausedCount(int count) {
    return 'Paused $count download(s)';
  }

  @override
  String downloadsBulkResumedCount(int count) {
    return 'Resumed $count download(s)';
  }

  @override
  String downloadsBulkRetriedCount(int count) {
    return 'Retrying $count failed download(s)';
  }

  @override
  String downloadsBulkClearedCount(int count) {
    return 'Cleared $count completed download(s)';
  }

  @override
  String get downloadsBulkNoneAffected => 'No matching downloads in queue';

  @override
  String get sourcesCancelScanBtn => 'Cancel Scan';

  @override
  String get sourcesScanCancelledSnack => 'Scan cancelled';

  @override
  String get sourcesDiagnoseBtn => 'Diagnose';

  @override
  String get sourcesDiagnoseTitle => 'Connection Diagnostics';

  @override
  String sourcesDiagnoseLatency(int ms) {
    return '$ms ms';
  }

  @override
  String sourcesDiagnoseStage(String stage) {
    return 'Stage: $stage';
  }

  @override
  String sourcesDiagnoseEntryCount(int count) {
    return '$count entries';
  }

  @override
  String get sourcesDiagnoseWritable => 'Writable';

  @override
  String get sourcesDiagnoseReadOnly => 'Read-only';

  @override
  String get taskBannerRetryBtn => 'Retry';

  @override
  String get taskBannerViewErrorBtn => 'View Error';

  @override
  String get taskBannerErrorDialogTitle => 'Background Task Error';

  @override
  String get editMetaWriteNfoTitle => 'Write .nfo file on save';

  @override
  String get editMetaWriteNfoSubtitle =>
      'Export updated title, overview, rating, and external IDs to local or writable NAS .nfo sidecar.';

  @override
  String editMetaNfoWriteFailed(String error) {
    return 'Metadata saved, but writing .nfo failed: $error';
  }

  @override
  String get scrobblerBangumiSyncWatchingBtn => 'Sync Watching';

  @override
  String scrobblerBangumiWatchingSummary(int count) {
    return 'Bangumi watching synced: $count anime in progress';
  }

  @override
  String get scrobblerBangumiWatchingEmpty =>
      'Bangumi connected — no watching anime found';

  @override
  String get scrobblerSimklSyncHistoryBtn => 'Sync History';

  @override
  String scrobblerSimklSyncSummary(int pulled, int matched, int updated) {
    return 'Simkl sync complete: $pulled pulled, $matched matched, $updated updated';
  }

  @override
  String get scrobblerSimklSyncOk =>
      'Simkl credentials verified and history synced';

  @override
  String get crashBlackboxPerfTelemetryTitle => 'Performance Telemetry (P95)';

  @override
  String get crashBlackboxPerfTelemetryEmpty =>
      'No latency samples recorded in this session yet.';

  @override
  String get doviWizardEntryTitle => 'Dolby Vision P5 + RPU Self-Check';

  @override
  String get doviWizardEntrySubtitle =>
      'Verify IPTPQc2 color reshaping with the built-in 720p24 test card & live telemetry';

  @override
  String get doviWizardPageTitle => 'Dolby Vision P5 Self-Check';

  @override
  String get doviWizardStepProbe => '1. Probe';

  @override
  String get doviWizardStepCard => '2. Color Card';

  @override
  String get doviWizardStepVerdict => '3. Verdict';

  @override
  String get doviWizardBackBtn => 'Back';

  @override
  String get doviWizardReprobeBtn => 'Re-probe';

  @override
  String get doviWizardStartCardBtn => 'Run Live Color Card';

  @override
  String get doviWizardResolvedRouteTitle => 'Resolved Dolby Vision P5 Route';

  @override
  String get doviWizardRouteTier3Media3 =>
      'Tier 3 · Android Media3 Hardware DV';

  @override
  String get doviWizardRouteTier2AndroidHdr10 =>
      'Tier 2 · Android libmpv HDR10 (Vulkan)';

  @override
  String get doviWizardRouteTier2DesktopHdr =>
      'Tier 2 · Desktop Native HDR10 / EDR';

  @override
  String get doviWizardRouteTier1LibmpvSdr => 'Tier 1 · libmpv SDR Tone-Mapped';

  @override
  String get doviWizardManifestSectionTitle =>
      'Bundled libmpv & libdovi Capability';

  @override
  String get doviWizardManifestPresentLabel => 'Capability Manifest';

  @override
  String get doviWizardPlHaveDoviLabel => 'libplacebo PL_HAVE_DOVI';

  @override
  String get doviWizardPlHaveLibdoviLabel => 'libplacebo PL_HAVE_LIBDOVI';

  @override
  String get doviWizardLibdoviVersionLabel => 'libdovi Version';

  @override
  String doviWizardRpuSymbolsLabel(int present, int total) {
    return 'RPU Symbols ($present/$total)';
  }

  @override
  String get doviWizardPlatformSectionTitle => 'Display & Decoder Capabilities';

  @override
  String get doviWizardAndroidDisplayDvLabel => 'Display Dolby Vision';

  @override
  String get doviWizardAndroidDisplayHdr10Label => 'Display HDR10 / HDR10+';

  @override
  String get doviWizardAndroidHwDvP5Label => 'MediaCodec HW DV Profile 5';

  @override
  String get doviWizardMaxLuminanceLabel => 'Peak Luminance';

  @override
  String get doviWizardDesktopBackendLabel => 'Desktop HDR Backend';

  @override
  String get doviWizardDesktopRenderModeLabel => 'Render Mode';

  @override
  String get doviWizardDesktopHdrSupportedLabel => 'Display HDR Supported';

  @override
  String get doviWizardDesktopHdrActiveLabel => 'OS HDR / EDR Active';

  @override
  String get doviWizardDesktopAcmLabel => 'Windows ACM Active';

  @override
  String get doviWizardDesktopSdrWhiteLabel => 'SDR White Level';

  @override
  String get doviWizardStatusYes => 'Yes';

  @override
  String get doviWizardStatusNo => 'No';

  @override
  String get doviWizardStatusUnavailable => 'Unavailable';

  @override
  String doviWizardNitsValue(int nits) {
    return '$nits nits';
  }

  @override
  String get doviWizardTierOverrideLabel => 'Test Route';

  @override
  String get doviWizardTierAuto => 'Auto';

  @override
  String get doviWizardTierMedia3 => 'Tier 3 Media3';

  @override
  String get doviWizardTierAndroidHdr10 => 'Tier 2 HDR10';

  @override
  String get doviWizardTierDesktopHdr => 'Desktop HDR';

  @override
  String get doviWizardTierLibmpvSdr => 'Tier 1 libmpv';

  @override
  String get doviWizardUnderlayActiveHint =>
      'Native hardware surface active — compare the video above with the calibrated swatches below.';

  @override
  String get doviWizardPlaybackStarting =>
      'Starting Dolby Vision Profile 5 color card…';

  @override
  String doviWizardPlaybackError(String error) {
    return 'Playback failed: $error';
  }

  @override
  String get doviWizardSwatchesTitle => 'Calibrated Reference Swatches (3×2)';

  @override
  String get doviWizardSwatchesSubtitle =>
      'Compare the live card against these 6 calibrated targets. Unreshaped IPTPQc2 shifts Red to magenta, Blue to green, and Skin to violet.';

  @override
  String get doviWizardSwatchDiffuseWhite => 'Diffuse White';

  @override
  String get doviWizardSwatchNeutralGray => 'Neutral Gray 18%';

  @override
  String get doviWizardSwatchCinemaRed => 'Cinema Red';

  @override
  String get doviWizardSwatchEmeraldGreen => 'Emerald Green';

  @override
  String get doviWizardSwatchCobaltBlue => 'Cobalt Blue';

  @override
  String get doviWizardSwatchWarmSkin => 'Warm Skin';

  @override
  String doviWizardUnreshapedCue(String hex) {
    return 'Unreshaped: $hex';
  }

  @override
  String get doviWizardTelemetryTitle => 'Live Pipeline Telemetry';

  @override
  String get doviWizardBadgeContainerP5 => 'DV P5 Container';

  @override
  String get doviWizardBadgeRpuActive => 'RPU Active';

  @override
  String get doviWizardBadgeRpuInactive => 'RPU Inactive';

  @override
  String get doviWizardBadgeShaderFallback => 'Static Shader';

  @override
  String get doviWizardMetricVo => 'Video Out';

  @override
  String get doviWizardMetricHwdec => 'Decoder';

  @override
  String get doviWizardMetricMatrix => 'Color Matrix';

  @override
  String get doviWizardMetricTransfer => 'Primaries / Transfer';

  @override
  String get doviWizardMetricOutTransfer => 'Output Gamma';

  @override
  String get doviWizardMetricSigPeak => 'Signal Peak';

  @override
  String get doviWizardMetricPixFmt => 'Pixel Format';

  @override
  String get doviWizardMetricFrames => 'Frames / Dropped';

  @override
  String get doviWizardVisualCheckPrompt =>
      'How does the live color card look?';

  @override
  String get doviWizardConfirmAccurate => 'Accurate';

  @override
  String get doviWizardConfirmColorCast => 'Purple / Green Cast';

  @override
  String get doviWizardConfirmBlackScreen => 'Black Screen';

  @override
  String get doviWizardVerdictTier3Title =>
      'Tier 3 Native Dolby Vision Verified';

  @override
  String get doviWizardVerdictTier3Desc =>
      'Android Media3 hardware Dolby Vision decoder and DV-capable display rendered Profile 5 + RPU accurately.';

  @override
  String get doviWizardVerdictTier2Title =>
      'Tier 2 HDR10 RPU Reshaping Verified';

  @override
  String get doviWizardVerdictTier2Desc =>
      'libmpv + libplacebo reshaped Dolby Vision Profile 5 + RPU into native 10-bit PQ HDR10 / EDR output with accurate colors.';

  @override
  String get doviWizardVerdictTier1Title => 'Tier 1 SDR RPU Reshaping Verified';

  @override
  String get doviWizardVerdictTier1Desc =>
      'libmpv + libplacebo reshaped Dolby Vision Profile 5 + RPU and tone-mapped accurately for SDR display output.';

  @override
  String get doviWizardVerdictShaderTitle =>
      'Experimental Static Shader Active';

  @override
  String get doviWizardVerdictShaderDesc =>
      'Colors are converted via Fira\'s static IPT-PQ-c2 GLSL fallback shader on vo=gpu without dynamic per-frame RPU metadata. Prefer gpu-next when supported.';

  @override
  String get doviWizardVerdictCastTitle =>
      'Color Cast Detected (Unreshaped IPTPQc2)';

  @override
  String get doviWizardVerdictCastDesc =>
      'Purple/magenta or green color cast indicates Dolby Vision Profile 5 IPTPQc2 frames were not reshaped by libplacebo or a hardware DV decoder.';

  @override
  String get doviWizardVerdictBlackTitle => 'Black Screen Detected';

  @override
  String get doviWizardVerdictBlackDesc =>
      'The selected native surface or renderer did not present visible frames. Switch back to libmpv texture or software decode and re-test.';

  @override
  String get doviWizardVerdictUnverifiedTitle =>
      'Pipeline Misconfigured or Unverified';

  @override
  String get doviWizardVerdictUnverifiedDesc =>
      'Live telemetry did not confirm Dolby Vision Profile 5 container parsing and active RPU reshaping. Apply a recommended fix and re-test.';

  @override
  String get doviWizardQuickActionsTitle => 'Recommended Quick Actions';

  @override
  String get doviWizardActionBackendAuto => 'Set Playback Kernel to Auto';

  @override
  String get doviWizardActionBackendLibmpv =>
      'Switch Playback Kernel to libmpv';

  @override
  String get doviWizardActionAndroidGpuNext => 'Use Android gpu-next (Vulkan)';

  @override
  String get doviWizardActionHwdecSoftware =>
      'Switch Decoder to Software (CPU)';

  @override
  String get doviWizardActionEnableShader =>
      'Enable Experimental P5 Static Shader';

  @override
  String get doviWizardActionDisableShader =>
      'Disable Experimental P5 Static Shader';

  @override
  String get doviWizardActionEnableWinHdr => 'Enable Auto Windows System HDR';

  @override
  String get doviWizardActionRetest => 'Re-test Color Card';

  @override
  String doviWizardActionAppliedSnack(String action) {
    return 'Setting updated: $action';
  }

  @override
  String get doviWizardReportTitle => 'Privacy-Clean Diagnostic Report';

  @override
  String get doviWizardReportPrivacyNote =>
      'Schema fira.dovi-p5-self-check.v1 — contains capability flags and telemetry only (no hostnames, paths, or secrets).';

  @override
  String get doviWizardCopyReportBtn => 'Copy JSON Report';

  @override
  String get doviWizardReportCopiedSnack =>
      'Diagnostic JSON copied to clipboard';

  @override
  String get doviWizardDoneBtn => 'Done';

  @override
  String get doviWizardFullscreenPreviewBtn => 'Full-Screen Preview';

  @override
  String get doviWizardExitFullscreenBtn => 'Exit Preview';
}
