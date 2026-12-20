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
}
