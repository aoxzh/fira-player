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
}
