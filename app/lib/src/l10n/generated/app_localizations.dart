import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:intl/intl.dart' as intl;

import 'app_localizations_en.dart';
import 'app_localizations_ja.dart';
import 'app_localizations_zh.dart';

// ignore_for_file: type=lint

/// Callers can lookup localized strings with an instance of AppLocalizations
/// returned by `AppLocalizations.of(context)`.
///
/// Applications need to include `AppLocalizations.delegate()` in their app's
/// `localizationDelegates` list, and the locales they support in the app's
/// `supportedLocales` list. For example:
///
/// ```dart
/// import 'generated/app_localizations.dart';
///
/// return MaterialApp(
///   localizationsDelegates: AppLocalizations.localizationsDelegates,
///   supportedLocales: AppLocalizations.supportedLocales,
///   home: MyApplicationHome(),
/// );
/// ```
///
/// ## Update pubspec.yaml
///
/// Please make sure to update your pubspec.yaml to include the following
/// packages:
///
/// ```yaml
/// dependencies:
///   # Internationalization support.
///   flutter_localizations:
///     sdk: flutter
///   intl: any # Use the pinned version from flutter_localizations
///
///   # Rest of dependencies
/// ```
///
/// ## iOS Applications
///
/// iOS applications define key application metadata, including supported
/// locales, in an Info.plist file that is built into the application bundle.
/// To configure the locales supported by your app, you’ll need to edit this
/// file.
///
/// First, open your project’s ios/Runner.xcworkspace Xcode workspace file.
/// Then, in the Project Navigator, open the Info.plist file under the Runner
/// project’s Runner folder.
///
/// Next, select the Information Property List item, select Add Item from the
/// Editor menu, then select Localizations from the pop-up menu.
///
/// Select and expand the newly-created Localizations item then, for each
/// locale your application supports, add a new item and select the locale
/// you wish to add from the pop-up menu in the Value field. This list should
/// be consistent with the languages listed in the AppLocalizations.supportedLocales
/// property.
abstract class AppLocalizations {
  AppLocalizations(String locale)
    : localeName = intl.Intl.canonicalizedLocale(locale.toString());

  final String localeName;

  static AppLocalizations of(BuildContext context) {
    return Localizations.of<AppLocalizations>(context, AppLocalizations)!;
  }

  static const LocalizationsDelegate<AppLocalizations> delegate =
      _AppLocalizationsDelegate();

  /// A list of this localizations delegate along with the default localizations
  /// delegates.
  ///
  /// Returns a list of localizations delegates containing this delegate along with
  /// GlobalMaterialLocalizations.delegate, GlobalCupertinoLocalizations.delegate,
  /// and GlobalWidgetsLocalizations.delegate.
  ///
  /// Additional delegates can be added by appending to this list in
  /// MaterialApp. This list does not have to be used at all if a custom list
  /// of delegates is preferred or required.
  static const List<LocalizationsDelegate<dynamic>> localizationsDelegates =
      <LocalizationsDelegate<dynamic>>[
        delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
      ];

  /// A list of this localizations delegate's supported locales.
  static const List<Locale> supportedLocales = <Locale>[
    Locale('en'),
    Locale('ja'),
    Locale('zh'),
    Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hant'),
    Locale('zh', 'TW'),
  ];

  /// No description provided for @appTitle.
  ///
  /// In en, this message translates to:
  /// **'Fira Player'**
  String get appTitle;

  /// No description provided for @appSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Local & NAS Cinema'**
  String get appSubtitle;

  /// No description provided for @navHome.
  ///
  /// In en, this message translates to:
  /// **'Home'**
  String get navHome;

  /// No description provided for @navLibrary.
  ///
  /// In en, this message translates to:
  /// **'Library'**
  String get navLibrary;

  /// No description provided for @navSearch.
  ///
  /// In en, this message translates to:
  /// **'Search'**
  String get navSearch;

  /// No description provided for @navSources.
  ///
  /// In en, this message translates to:
  /// **'Sources'**
  String get navSources;

  /// No description provided for @navSettings.
  ///
  /// In en, this message translates to:
  /// **'Settings'**
  String get navSettings;

  /// No description provided for @homeGreeting.
  ///
  /// In en, this message translates to:
  /// **'Tonight\'s Cinema'**
  String get homeGreeting;

  /// No description provided for @homeContinueWatching.
  ///
  /// In en, this message translates to:
  /// **'Continue Watching'**
  String get homeContinueWatching;

  /// No description provided for @homeRecentlyAdded.
  ///
  /// In en, this message translates to:
  /// **'Recently Added'**
  String get homeRecentlyAdded;

  /// No description provided for @homeEmptyTitle.
  ///
  /// In en, this message translates to:
  /// **'Your Private Cinema Awaits'**
  String get homeEmptyTitle;

  /// No description provided for @homeEmptyBody.
  ///
  /// In en, this message translates to:
  /// **'Add a local folder, NAS (SMB / WebDAV / NFS / SFTP), or Jellyfin server to build your poster wall with zero server setup.'**
  String get homeEmptyBody;

  /// No description provided for @actionAddSource.
  ///
  /// In en, this message translates to:
  /// **'Add Media Source'**
  String get actionAddSource;

  /// No description provided for @actionOpenLocalFile.
  ///
  /// In en, this message translates to:
  /// **'Open Video File'**
  String get actionOpenLocalFile;

  /// No description provided for @actionPlay.
  ///
  /// In en, this message translates to:
  /// **'Play'**
  String get actionPlay;

  /// No description provided for @actionResume.
  ///
  /// In en, this message translates to:
  /// **'Resume'**
  String get actionResume;

  /// No description provided for @actionScan.
  ///
  /// In en, this message translates to:
  /// **'Scan Now'**
  String get actionScan;

  /// No description provided for @actionDiscoverLan.
  ///
  /// In en, this message translates to:
  /// **'Discover LAN NAS'**
  String get actionDiscoverLan;

  /// No description provided for @libraryAll.
  ///
  /// In en, this message translates to:
  /// **'All'**
  String get libraryAll;

  /// No description provided for @libraryMovies.
  ///
  /// In en, this message translates to:
  /// **'Movies'**
  String get libraryMovies;

  /// No description provided for @librarySeries.
  ///
  /// In en, this message translates to:
  /// **'Series & Anime'**
  String get librarySeries;

  /// No description provided for @searchHint.
  ///
  /// In en, this message translates to:
  /// **'Search movies, anime, pinyin, kana...'**
  String get searchHint;

  /// No description provided for @searchEmptyPrompt.
  ///
  /// In en, this message translates to:
  /// **'Search by title, pinyin initials, simplified/traditional Chinese, or kana.'**
  String get searchEmptyPrompt;

  /// No description provided for @searchNoResults.
  ///
  /// In en, this message translates to:
  /// **'No matching titles found'**
  String get searchNoResults;

  /// No description provided for @sourcesTitle.
  ///
  /// In en, this message translates to:
  /// **'Media Sources'**
  String get sourcesTitle;

  /// No description provided for @sourcesEmpty.
  ///
  /// In en, this message translates to:
  /// **'No media sources connected yet'**
  String get sourcesEmpty;

  /// No description provided for @sourcesLocalFolder.
  ///
  /// In en, this message translates to:
  /// **'Local Folder'**
  String get sourcesLocalFolder;

  /// No description provided for @sourcesNetworkShare.
  ///
  /// In en, this message translates to:
  /// **'NAS / WebDAV / SMB'**
  String get sourcesNetworkShare;

  /// No description provided for @settingsTitle.
  ///
  /// In en, this message translates to:
  /// **'Settings'**
  String get settingsTitle;

  /// No description provided for @settingsAppearance.
  ///
  /// In en, this message translates to:
  /// **'Appearance'**
  String get settingsAppearance;

  /// No description provided for @settingsThemeDark.
  ///
  /// In en, this message translates to:
  /// **'Ember Night (Dark)'**
  String get settingsThemeDark;

  /// No description provided for @settingsThemeOled.
  ///
  /// In en, this message translates to:
  /// **'OLED Pure Black'**
  String get settingsThemeOled;

  /// No description provided for @settingsThemeLight.
  ///
  /// In en, this message translates to:
  /// **'Warm Ivory (Light)'**
  String get settingsThemeLight;

  /// No description provided for @settingsThemeSystem.
  ///
  /// In en, this message translates to:
  /// **'Follow System'**
  String get settingsThemeSystem;

  /// No description provided for @settingsLanguage.
  ///
  /// In en, this message translates to:
  /// **'Language'**
  String get settingsLanguage;

  /// No description provided for @settingsEngine.
  ///
  /// In en, this message translates to:
  /// **'Playback Engine'**
  String get settingsEngine;

  /// No description provided for @settingsEngineNote.
  ///
  /// In en, this message translates to:
  /// **'Unified libmpv + libass + libplacebo via local 127.0.0.1 Rust Range Proxy (LGPL dynamic link).'**
  String get settingsEngineNote;

  /// No description provided for @playerBack.
  ///
  /// In en, this message translates to:
  /// **'Back'**
  String get playerBack;

  /// No description provided for @playerSpeed.
  ///
  /// In en, this message translates to:
  /// **'Speed'**
  String get playerSpeed;

  /// No description provided for @playerSubtitles.
  ///
  /// In en, this message translates to:
  /// **'Subtitles'**
  String get playerSubtitles;

  /// No description provided for @playerAudio.
  ///
  /// In en, this message translates to:
  /// **'Audio'**
  String get playerAudio;

  /// No description provided for @playerProxyBadge.
  ///
  /// In en, this message translates to:
  /// **'Rust Range Proxy'**
  String get playerProxyBadge;

  /// No description provided for @playerDirectBadge.
  ///
  /// In en, this message translates to:
  /// **'Direct File'**
  String get playerDirectBadge;

  /// No description provided for @playerNoSubtitles.
  ///
  /// In en, this message translates to:
  /// **'Off'**
  String get playerNoSubtitles;

  /// No description provided for @sourcesMediaServer.
  ///
  /// In en, this message translates to:
  /// **'Jellyfin / Emby / Plex'**
  String get sourcesMediaServer;

  /// No description provided for @serverDialogTitleAdd.
  ///
  /// In en, this message translates to:
  /// **'Add Media Server'**
  String get serverDialogTitleAdd;

  /// No description provided for @serverDialogTitleEdit.
  ///
  /// In en, this message translates to:
  /// **'Edit Media Server'**
  String get serverDialogTitleEdit;

  /// No description provided for @serverKind.
  ///
  /// In en, this message translates to:
  /// **'Server Type'**
  String get serverKind;

  /// No description provided for @serverAddress.
  ///
  /// In en, this message translates to:
  /// **'Server URL'**
  String get serverAddress;

  /// No description provided for @serverAddressHint.
  ///
  /// In en, this message translates to:
  /// **'http://192.168.1.10:8096'**
  String get serverAddressHint;

  /// No description provided for @serverUsername.
  ///
  /// In en, this message translates to:
  /// **'Username'**
  String get serverUsername;

  /// No description provided for @serverPassword.
  ///
  /// In en, this message translates to:
  /// **'Password'**
  String get serverPassword;

  /// No description provided for @serverPlexToken.
  ///
  /// In en, this message translates to:
  /// **'X-Plex-Token (optional)'**
  String get serverPlexToken;

  /// No description provided for @serverPlexTokenHint.
  ///
  /// In en, this message translates to:
  /// **'Leave empty after PIN sign-in'**
  String get serverPlexTokenHint;

  /// No description provided for @serverCredSaved.
  ///
  /// In en, this message translates to:
  /// **'Credential saved in OS keychain'**
  String get serverCredSaved;

  /// No description provided for @serverReplaceCred.
  ///
  /// In en, this message translates to:
  /// **'Replace'**
  String get serverReplaceCred;

  /// No description provided for @serverSignIn.
  ///
  /// In en, this message translates to:
  /// **'Sign In'**
  String get serverSignIn;

  /// No description provided for @serverSignedIn.
  ///
  /// In en, this message translates to:
  /// **'Signed in — credential stored in OS keychain'**
  String get serverSignedIn;

  /// No description provided for @serverSignInRequired.
  ///
  /// In en, this message translates to:
  /// **'Sign in first to obtain a server credential'**
  String get serverSignInRequired;

  /// No description provided for @serverPlexPin.
  ///
  /// In en, this message translates to:
  /// **'Sign in with Plex PIN'**
  String get serverPlexPin;

  /// No description provided for @serverName.
  ///
  /// In en, this message translates to:
  /// **'Display Name'**
  String get serverName;

  /// No description provided for @serverTestOk.
  ///
  /// In en, this message translates to:
  /// **'Connection successful!'**
  String get serverTestOk;

  /// No description provided for @serverAddScan.
  ///
  /// In en, this message translates to:
  /// **'Add & Scan'**
  String get serverAddScan;

  /// No description provided for @serverSave.
  ///
  /// In en, this message translates to:
  /// **'Save'**
  String get serverSave;

  /// No description provided for @serverCancel.
  ///
  /// In en, this message translates to:
  /// **'Cancel'**
  String get serverCancel;

  /// No description provided for @serverTest.
  ///
  /// In en, this message translates to:
  /// **'Test'**
  String get serverTest;

  /// No description provided for @plexPinTitle.
  ///
  /// In en, this message translates to:
  /// **'Sign in with Plex PIN'**
  String get plexPinTitle;

  /// No description provided for @plexPinHint.
  ///
  /// In en, this message translates to:
  /// **'Open plex.tv/link and enter this code, or open the auth page directly:'**
  String get plexPinHint;

  /// No description provided for @plexPinOpen.
  ///
  /// In en, this message translates to:
  /// **'Open Plex Auth'**
  String get plexPinOpen;

  /// No description provided for @plexPinCopyCode.
  ///
  /// In en, this message translates to:
  /// **'Copy code'**
  String get plexPinCopyCode;

  /// No description provided for @plexPinCopyLink.
  ///
  /// In en, this message translates to:
  /// **'Copy link'**
  String get plexPinCopyLink;

  /// No description provided for @plexPinWaiting.
  ///
  /// In en, this message translates to:
  /// **'Waiting for browser authorization…'**
  String get plexPinWaiting;

  /// No description provided for @plexPinExpired.
  ///
  /// In en, this message translates to:
  /// **'PIN expired. Generate a new one and try again.'**
  String get plexPinExpired;

  /// No description provided for @plexPinRetry.
  ///
  /// In en, this message translates to:
  /// **'Regenerate'**
  String get plexPinRetry;

  /// No description provided for @plexPinChooseServer.
  ///
  /// In en, this message translates to:
  /// **'Plex authorized. Choose a server to connect:'**
  String get plexPinChooseServer;

  /// No description provided for @plexPinNoServers.
  ///
  /// In en, this message translates to:
  /// **'No Plex Media Server was found on this account.'**
  String get plexPinNoServers;

  /// No description provided for @commonCopied.
  ///
  /// In en, this message translates to:
  /// **'Copied to clipboard'**
  String get commonCopied;

  /// No description provided for @serverSavedCredNote.
  ///
  /// In en, this message translates to:
  /// **'Account secret is encrypted in the OS keychain and never shown to the UI.'**
  String get serverSavedCredNote;

  /// No description provided for @serverNoCredNote.
  ///
  /// In en, this message translates to:
  /// **'Password is exchanged for a server token stored only in the OS keychain.'**
  String get serverNoCredNote;

  /// No description provided for @serverAddressRequired.
  ///
  /// In en, this message translates to:
  /// **'Enter the server URL first'**
  String get serverAddressRequired;

  /// No description provided for @syncSectionTitle.
  ///
  /// In en, this message translates to:
  /// **'Cross-device Sync'**
  String get syncSectionTitle;

  /// No description provided for @syncSectionNote.
  ///
  /// In en, this message translates to:
  /// **'Sync watch progress, favorites and settings across devices through a shared folder (.fira/sync) on your NAS or an HTTP sync node. Only the server-side keychain holds credentials.'**
  String get syncSectionNote;

  /// No description provided for @syncEnabled.
  ///
  /// In en, this message translates to:
  /// **'Enable sync'**
  String get syncEnabled;

  /// No description provided for @syncChannel.
  ///
  /// In en, this message translates to:
  /// **'Sync channel'**
  String get syncChannel;

  /// No description provided for @syncChannelNas.
  ///
  /// In en, this message translates to:
  /// **'Shared folder (NAS)'**
  String get syncChannelNas;

  /// No description provided for @syncChannelHttp.
  ///
  /// In en, this message translates to:
  /// **'HTTP node'**
  String get syncChannelHttp;

  /// No description provided for @syncSourceLabel.
  ///
  /// In en, this message translates to:
  /// **'Shared folder source'**
  String get syncSourceLabel;

  /// No description provided for @syncSourceNone.
  ///
  /// In en, this message translates to:
  /// **'No filesystem source available. Add a Local / SMB / WebDAV / NFS / SFTP source first.'**
  String get syncSourceNone;

  /// No description provided for @syncHttpUrl.
  ///
  /// In en, this message translates to:
  /// **'Node URL'**
  String get syncHttpUrl;

  /// No description provided for @syncHttpUrlHint.
  ///
  /// In en, this message translates to:
  /// **'https://sync.example.com'**
  String get syncHttpUrlHint;

  /// No description provided for @syncHttpToken.
  ///
  /// In en, this message translates to:
  /// **'Node token (optional)'**
  String get syncHttpToken;

  /// No description provided for @syncHttpTokenSaved.
  ///
  /// In en, this message translates to:
  /// **'Token saved in OS keychain'**
  String get syncHttpTokenSaved;

  /// No description provided for @syncHttpTokenClear.
  ///
  /// In en, this message translates to:
  /// **'Clear token'**
  String get syncHttpTokenClear;

  /// No description provided for @syncSave.
  ///
  /// In en, this message translates to:
  /// **'Save sync settings'**
  String get syncSave;

  /// No description provided for @syncSaved.
  ///
  /// In en, this message translates to:
  /// **'Sync settings saved'**
  String get syncSaved;

  /// No description provided for @syncNow.
  ///
  /// In en, this message translates to:
  /// **'Sync Now'**
  String get syncNow;

  /// No description provided for @syncRunning.
  ///
  /// In en, this message translates to:
  /// **'Syncing…'**
  String get syncRunning;

  /// No description provided for @syncDisabledHint.
  ///
  /// In en, this message translates to:
  /// **'Enable sync and save the settings first'**
  String get syncDisabledHint;

  /// No description provided for @syncSourceRequired.
  ///
  /// In en, this message translates to:
  /// **'Select a shared folder source first'**
  String get syncSourceRequired;

  /// No description provided for @syncDeviceId.
  ///
  /// In en, this message translates to:
  /// **'Device ID'**
  String get syncDeviceId;

  /// No description provided for @syncLastSync.
  ///
  /// In en, this message translates to:
  /// **'Last sync'**
  String get syncLastSync;

  /// No description provided for @syncNeverSynced.
  ///
  /// In en, this message translates to:
  /// **'Never synced'**
  String get syncNeverSynced;

  /// No description provided for @syncStatsPushed.
  ///
  /// In en, this message translates to:
  /// **'Pushed'**
  String get syncStatsPushed;

  /// No description provided for @syncStatsPulled.
  ///
  /// In en, this message translates to:
  /// **'Pulled'**
  String get syncStatsPulled;

  /// No description provided for @syncStatsApplied.
  ///
  /// In en, this message translates to:
  /// **'Applied'**
  String get syncStatsApplied;

  /// No description provided for @syncStatsPendingMatch.
  ///
  /// In en, this message translates to:
  /// **'Pending match'**
  String get syncStatsPendingMatch;

  /// No description provided for @syncRetryPending.
  ///
  /// In en, this message translates to:
  /// **'Retry after scan'**
  String get syncRetryPending;

  /// No description provided for @syncPendingHint.
  ///
  /// In en, this message translates to:
  /// **'{count} synced changes are waiting for media scan. Scan your library, then retry matching.'**
  String syncPendingHint(int count);

  /// No description provided for @syncRetryPendingDone.
  ///
  /// In en, this message translates to:
  /// **'Applied {applied}, remaining pending {pending}'**
  String syncRetryPendingDone(int applied, int pending);

  /// No description provided for @syncLastError.
  ///
  /// In en, this message translates to:
  /// **'Last error'**
  String get syncLastError;

  /// No description provided for @syncReportDone.
  ///
  /// In en, this message translates to:
  /// **'Sync complete'**
  String get syncReportDone;

  /// No description provided for @castTitle.
  ///
  /// In en, this message translates to:
  /// **'Cast to device'**
  String get castTitle;

  /// No description provided for @castSearching.
  ///
  /// In en, this message translates to:
  /// **'Searching for Chromecast & DLNA devices…'**
  String get castSearching;

  /// No description provided for @castNoDevices.
  ///
  /// In en, this message translates to:
  /// **'No Chromecast or DLNA devices found'**
  String get castNoDevices;

  /// No description provided for @castRefresh.
  ///
  /// In en, this message translates to:
  /// **'Refresh'**
  String get castRefresh;

  /// No description provided for @castStop.
  ///
  /// In en, this message translates to:
  /// **'Stop casting'**
  String get castStop;

  /// No description provided for @castNowPlaying.
  ///
  /// In en, this message translates to:
  /// **'Casting on'**
  String get castNowPlaying;

  /// No description provided for @castDeviceKindChromecast.
  ///
  /// In en, this message translates to:
  /// **'Chromecast'**
  String get castDeviceKindChromecast;

  /// No description provided for @castDeviceKindDlna.
  ///
  /// In en, this message translates to:
  /// **'DLNA'**
  String get castDeviceKindDlna;

  /// No description provided for @castPlayCurrent.
  ///
  /// In en, this message translates to:
  /// **'Cast current video'**
  String get castPlayCurrent;

  /// No description provided for @castFailed.
  ///
  /// In en, this message translates to:
  /// **'Cast failed'**
  String get castFailed;

  /// No description provided for @connectSectionTitle.
  ///
  /// In en, this message translates to:
  /// **'LAN Remote & Multi-device'**
  String get connectSectionTitle;

  /// No description provided for @connectSectionNote.
  ///
  /// In en, this message translates to:
  /// **'Pair Fira Player devices on your local network to control playback remotely or play media on another screen. Pairing uses a 6-digit code and encrypted keys stored in the OS keychain.'**
  String get connectSectionNote;

  /// No description provided for @connectDeviceName.
  ///
  /// In en, this message translates to:
  /// **'Device name'**
  String get connectDeviceName;

  /// No description provided for @connectAllowControl.
  ///
  /// In en, this message translates to:
  /// **'Allow remote control'**
  String get connectAllowControl;

  /// No description provided for @connectAllowControlHint.
  ///
  /// In en, this message translates to:
  /// **'Paired Fira Player devices can control playback on this device.'**
  String get connectAllowControlHint;

  /// No description provided for @connectStart.
  ///
  /// In en, this message translates to:
  /// **'Enable LAN service'**
  String get connectStart;

  /// No description provided for @connectStop.
  ///
  /// In en, this message translates to:
  /// **'Stop LAN service'**
  String get connectStop;

  /// No description provided for @connectRunningOn.
  ///
  /// In en, this message translates to:
  /// **'LAN service port'**
  String get connectRunningOn;

  /// No description provided for @connectStopped.
  ///
  /// In en, this message translates to:
  /// **'Not enabled'**
  String get connectStopped;

  /// No description provided for @connectDeviceId.
  ///
  /// In en, this message translates to:
  /// **'Device ID'**
  String get connectDeviceId;

  /// No description provided for @connectNearby.
  ///
  /// In en, this message translates to:
  /// **'Nearby devices'**
  String get connectNearby;

  /// No description provided for @connectNoDevices.
  ///
  /// In en, this message translates to:
  /// **'No other Fira Player devices found yet'**
  String get connectNoDevices;

  /// No description provided for @connectRefresh.
  ///
  /// In en, this message translates to:
  /// **'Refresh'**
  String get connectRefresh;

  /// No description provided for @connectPair.
  ///
  /// In en, this message translates to:
  /// **'Pair'**
  String get connectPair;

  /// No description provided for @connectConnect.
  ///
  /// In en, this message translates to:
  /// **'Connect'**
  String get connectConnect;

  /// No description provided for @connectDisconnect.
  ///
  /// In en, this message translates to:
  /// **'Disconnect'**
  String get connectDisconnect;

  /// No description provided for @connectForget.
  ///
  /// In en, this message translates to:
  /// **'Forget'**
  String get connectForget;

  /// No description provided for @connectPaired.
  ///
  /// In en, this message translates to:
  /// **'Paired'**
  String get connectPaired;

  /// No description provided for @connectConnected.
  ///
  /// In en, this message translates to:
  /// **'Connected'**
  String get connectConnected;

  /// No description provided for @connectAddByAddress.
  ///
  /// In en, this message translates to:
  /// **'Add by IP address'**
  String get connectAddByAddress;

  /// No description provided for @connectHost.
  ///
  /// In en, this message translates to:
  /// **'Host / IP'**
  String get connectHost;

  /// No description provided for @connectPort.
  ///
  /// In en, this message translates to:
  /// **'Port'**
  String get connectPort;

  /// No description provided for @connectAdd.
  ///
  /// In en, this message translates to:
  /// **'Add'**
  String get connectAdd;

  /// No description provided for @connectPairTitle.
  ///
  /// In en, this message translates to:
  /// **'Enter pairing code'**
  String get connectPairTitle;

  /// No description provided for @connectPairBody.
  ///
  /// In en, this message translates to:
  /// **'Enter the 6-digit code shown on the other device.'**
  String get connectPairBody;

  /// No description provided for @connectPairCodeLabel.
  ///
  /// In en, this message translates to:
  /// **'Pairing code'**
  String get connectPairCodeLabel;

  /// No description provided for @connectPairConfirm.
  ///
  /// In en, this message translates to:
  /// **'Pair'**
  String get connectPairConfirm;

  /// No description provided for @connectPairFailed.
  ///
  /// In en, this message translates to:
  /// **'Pairing failed'**
  String get connectPairFailed;

  /// No description provided for @connectIncomingPairing.
  ///
  /// In en, this message translates to:
  /// **'Pairing request'**
  String get connectIncomingPairing;

  /// No description provided for @connectIncomingPairingBody.
  ///
  /// In en, this message translates to:
  /// **'Enter this 6-digit code on the other device:'**
  String get connectIncomingPairingBody;

  /// No description provided for @connectClose.
  ///
  /// In en, this message translates to:
  /// **'Close'**
  String get connectClose;

  /// No description provided for @connectCancel.
  ///
  /// In en, this message translates to:
  /// **'Cancel'**
  String get connectCancel;

  /// No description provided for @connectSave.
  ///
  /// In en, this message translates to:
  /// **'Save'**
  String get connectSave;

  /// No description provided for @connectSaved.
  ///
  /// In en, this message translates to:
  /// **'Connect settings saved'**
  String get connectSaved;

  /// No description provided for @connectRemoteControl.
  ///
  /// In en, this message translates to:
  /// **'Remote control'**
  String get connectRemoteControl;

  /// No description provided for @connectNoActiveDevice.
  ///
  /// In en, this message translates to:
  /// **'Connect to a paired device first.'**
  String get connectNoActiveDevice;

  /// No description provided for @connectIdle.
  ///
  /// In en, this message translates to:
  /// **'Idle'**
  String get connectIdle;

  /// No description provided for @connectPlaying.
  ///
  /// In en, this message translates to:
  /// **'Playing'**
  String get connectPlaying;

  /// No description provided for @connectPaused.
  ///
  /// In en, this message translates to:
  /// **'Paused'**
  String get connectPaused;

  /// No description provided for @connectBuffering.
  ///
  /// In en, this message translates to:
  /// **'Buffering'**
  String get connectBuffering;

  /// No description provided for @connectPlay.
  ///
  /// In en, this message translates to:
  /// **'Play'**
  String get connectPlay;

  /// No description provided for @connectPause.
  ///
  /// In en, this message translates to:
  /// **'Pause'**
  String get connectPause;

  /// No description provided for @connectVolume.
  ///
  /// In en, this message translates to:
  /// **'Volume'**
  String get connectVolume;

  /// No description provided for @connectSeekLabel.
  ///
  /// In en, this message translates to:
  /// **'Seek'**
  String get connectSeekLabel;

  /// No description provided for @connectOpenRemote.
  ///
  /// In en, this message translates to:
  /// **'Remote'**
  String get connectOpenRemote;

  /// No description provided for @connectDevicesChanged.
  ///
  /// In en, this message translates to:
  /// **'Device list updated'**
  String get connectDevicesChanged;

  /// No description provided for @castFiraDevices.
  ///
  /// In en, this message translates to:
  /// **'Fira devices (Play on another screen)'**
  String get castFiraDevices;

  /// No description provided for @castPlayingOnFira.
  ///
  /// In en, this message translates to:
  /// **'Sent to'**
  String get castPlayingOnFira;

  /// No description provided for @castActionLabel.
  ///
  /// In en, this message translates to:
  /// **'Cast'**
  String get castActionLabel;

  /// No description provided for @networkFailoverTitle.
  ///
  /// In en, this message translates to:
  /// **'Home / Away Failover'**
  String get networkFailoverTitle;

  /// No description provided for @networkFailoverHome.
  ///
  /// In en, this message translates to:
  /// **'Home mode (LAN address first)'**
  String get networkFailoverHome;

  /// No description provided for @networkFailoverAway.
  ///
  /// In en, this message translates to:
  /// **'Away mode (Remote / Tailscale first)'**
  String get networkFailoverAway;

  /// No description provided for @networkManualAway.
  ///
  /// In en, this message translates to:
  /// **'Force Away mode'**
  String get networkManualAway;

  /// No description provided for @networkHomeSsids.
  ///
  /// In en, this message translates to:
  /// **'Home Wi-Fi SSIDs'**
  String get networkHomeSsids;

  /// No description provided for @networkHomeSsidsHint.
  ///
  /// In en, this message translates to:
  /// **'Comma-separated (e.g. Home5G, Home2.4G)'**
  String get networkHomeSsidsHint;

  /// No description provided for @networkScanLan.
  ///
  /// In en, this message translates to:
  /// **'Scan LAN NAS'**
  String get networkScanLan;

  /// No description provided for @networkScanNone.
  ///
  /// In en, this message translates to:
  /// **'No LAN NAS found yet'**
  String get networkScanNone;

  /// No description provided for @healthTitle.
  ///
  /// In en, this message translates to:
  /// **'Library Health'**
  String get healthTitle;

  /// No description provided for @healthDuplicates.
  ///
  /// In en, this message translates to:
  /// **'Duplicates'**
  String get healthDuplicates;

  /// No description provided for @healthMissingPosters.
  ///
  /// In en, this message translates to:
  /// **'Missing posters'**
  String get healthMissingPosters;

  /// No description provided for @healthUnmatched.
  ///
  /// In en, this message translates to:
  /// **'Unmatched'**
  String get healthUnmatched;

  /// No description provided for @healthMissingFiles.
  ///
  /// In en, this message translates to:
  /// **'Missing files'**
  String get healthMissingFiles;

  /// No description provided for @healthRecommendedKeep.
  ///
  /// In en, this message translates to:
  /// **'Keep'**
  String get healthRecommendedKeep;

  /// No description provided for @healthRemoveEntry.
  ///
  /// In en, this message translates to:
  /// **'Remove'**
  String get healthRemoveEntry;

  /// No description provided for @healthDeleteFile.
  ///
  /// In en, this message translates to:
  /// **'Delete file'**
  String get healthDeleteFile;

  /// No description provided for @healthDeleteConfirmTitle.
  ///
  /// In en, this message translates to:
  /// **'Delete video file?'**
  String get healthDeleteConfirmTitle;

  /// No description provided for @healthDeleteConfirmBody.
  ///
  /// In en, this message translates to:
  /// **'This permanently deletes the file from your disk or NAS share.'**
  String get healthDeleteConfirmBody;

  /// No description provided for @healthPruneMissing.
  ///
  /// In en, this message translates to:
  /// **'Clean up missing'**
  String get healthPruneMissing;

  /// No description provided for @healthAllGood.
  ///
  /// In en, this message translates to:
  /// **'Everything looks clean!'**
  String get healthAllGood;

  /// No description provided for @healthEnrichItem.
  ///
  /// In en, this message translates to:
  /// **'Enrich'**
  String get healthEnrichItem;

  /// No description provided for @collectionsTitle.
  ///
  /// In en, this message translates to:
  /// **'Lists & Collections'**
  String get collectionsTitle;

  /// No description provided for @collectionsNewManual.
  ///
  /// In en, this message translates to:
  /// **'New list'**
  String get collectionsNewManual;

  /// No description provided for @collectionsNewSmart.
  ///
  /// In en, this message translates to:
  /// **'New smart list'**
  String get collectionsNewSmart;

  /// No description provided for @collectionsSmartBadge.
  ///
  /// In en, this message translates to:
  /// **'SMART'**
  String get collectionsSmartBadge;

  /// No description provided for @collectionsEmpty.
  ///
  /// In en, this message translates to:
  /// **'No lists yet'**
  String get collectionsEmpty;

  /// No description provided for @collectionsNameLabel.
  ///
  /// In en, this message translates to:
  /// **'List name'**
  String get collectionsNameLabel;

  /// No description provided for @collectionsDescLabel.
  ///
  /// In en, this message translates to:
  /// **'Description (optional)'**
  String get collectionsDescLabel;

  /// No description provided for @collectionsAddToList.
  ///
  /// In en, this message translates to:
  /// **'Add to list'**
  String get collectionsAddToList;

  /// No description provided for @collectionsRemoveFromList.
  ///
  /// In en, this message translates to:
  /// **'Remove from list'**
  String get collectionsRemoveFromList;

  /// No description provided for @collectionsRuleUnwatched.
  ///
  /// In en, this message translates to:
  /// **'Unwatched only'**
  String get collectionsRuleUnwatched;

  /// No description provided for @collectionsRuleFavorites.
  ///
  /// In en, this message translates to:
  /// **'Favorites only'**
  String get collectionsRuleFavorites;

  /// No description provided for @collectionsRuleHdr.
  ///
  /// In en, this message translates to:
  /// **'HDR / Dolby Vision only'**
  String get collectionsRuleHdr;

  /// No description provided for @collectionsRule4k.
  ///
  /// In en, this message translates to:
  /// **'4K resolution only'**
  String get collectionsRule4k;

  /// No description provided for @collectionsRuleMinRating.
  ///
  /// In en, this message translates to:
  /// **'Rating 8.0+'**
  String get collectionsRuleMinRating;

  /// No description provided for @collectionsRuleRecentDays.
  ///
  /// In en, this message translates to:
  /// **'Added in last 7 days'**
  String get collectionsRuleRecentDays;

  /// No description provided for @collectionsPreset4kUnwatched.
  ///
  /// In en, this message translates to:
  /// **'Unwatched 4K HDR'**
  String get collectionsPreset4kUnwatched;

  /// No description provided for @collectionsPresetTopRated.
  ///
  /// In en, this message translates to:
  /// **'Top Rated 8.0+'**
  String get collectionsPresetTopRated;

  /// No description provided for @collectionsPresetRecent.
  ///
  /// In en, this message translates to:
  /// **'Recently Added'**
  String get collectionsPresetRecent;

  /// No description provided for @dlnaReceiverTitle.
  ///
  /// In en, this message translates to:
  /// **'Local DLNA Receiver'**
  String get dlnaReceiverTitle;

  /// No description provided for @dlnaReceiverNote.
  ///
  /// In en, this message translates to:
  /// **'Advertise this device as a UPnP / DLNA MediaRenderer so phones and third-party apps can cast videos directly to Fira Player.'**
  String get dlnaReceiverNote;

  /// No description provided for @dlnaReceiverEnable.
  ///
  /// In en, this message translates to:
  /// **'Enable DLNA MediaRenderer'**
  String get dlnaReceiverEnable;

  /// No description provided for @dlnaReceiverNameLabel.
  ///
  /// In en, this message translates to:
  /// **'Broadcast device name'**
  String get dlnaReceiverNameLabel;

  /// No description provided for @dlnaReceiverRunningOn.
  ///
  /// In en, this message translates to:
  /// **'Listening on port'**
  String get dlnaReceiverRunningOn;

  /// No description provided for @dlnaReceiverStopped.
  ///
  /// In en, this message translates to:
  /// **'Stopped'**
  String get dlnaReceiverStopped;

  /// No description provided for @offlineTitle.
  ///
  /// In en, this message translates to:
  /// **'Offline Downloads'**
  String get offlineTitle;

  /// No description provided for @offlineEmpty.
  ///
  /// In en, this message translates to:
  /// **'No offline downloads yet'**
  String get offlineEmpty;

  /// No description provided for @offlineDownload.
  ///
  /// In en, this message translates to:
  /// **'Download'**
  String get offlineDownload;

  /// No description provided for @offlineDownloaded.
  ///
  /// In en, this message translates to:
  /// **'Cached'**
  String get offlineDownloaded;

  /// No description provided for @offlineDownloading.
  ///
  /// In en, this message translates to:
  /// **'Downloading'**
  String get offlineDownloading;

  /// No description provided for @offlineQueued.
  ///
  /// In en, this message translates to:
  /// **'Queued'**
  String get offlineQueued;

  /// No description provided for @offlineFailed.
  ///
  /// In en, this message translates to:
  /// **'Failed'**
  String get offlineFailed;

  /// No description provided for @offlineCancelled.
  ///
  /// In en, this message translates to:
  /// **'Cancelled'**
  String get offlineCancelled;

  /// No description provided for @offlineQuota.
  ///
  /// In en, this message translates to:
  /// **'Storage quota'**
  String get offlineQuota;

  /// No description provided for @offlineUnlimited.
  ///
  /// In en, this message translates to:
  /// **'Unlimited'**
  String get offlineUnlimited;

  /// No description provided for @offlineUsed.
  ///
  /// In en, this message translates to:
  /// **'Offline cache used'**
  String get offlineUsed;

  /// No description provided for @offlineRemove.
  ///
  /// In en, this message translates to:
  /// **'Delete cache'**
  String get offlineRemove;

  /// No description provided for @statsTitle.
  ///
  /// In en, this message translates to:
  /// **'Viewing Stats'**
  String get statsTitle;

  /// No description provided for @statsWatchTime.
  ///
  /// In en, this message translates to:
  /// **'Watch time'**
  String get statsWatchTime;

  /// No description provided for @statsMovies.
  ///
  /// In en, this message translates to:
  /// **'Movies'**
  String get statsMovies;

  /// No description provided for @statsSeries.
  ///
  /// In en, this message translates to:
  /// **'Series'**
  String get statsSeries;

  /// No description provided for @statsEpisodes.
  ///
  /// In en, this message translates to:
  /// **'Episodes'**
  String get statsEpisodes;

  /// No description provided for @statsWatched.
  ///
  /// In en, this message translates to:
  /// **'Completed'**
  String get statsWatched;

  /// No description provided for @statsFavorites.
  ///
  /// In en, this message translates to:
  /// **'Favorites'**
  String get statsFavorites;

  /// No description provided for @stats4kHdr.
  ///
  /// In en, this message translates to:
  /// **'4K / HDR'**
  String get stats4kHdr;

  /// No description provided for @statsLibrarySize.
  ///
  /// In en, this message translates to:
  /// **'Library size'**
  String get statsLibrarySize;

  /// No description provided for @statsRecentWatched.
  ///
  /// In en, this message translates to:
  /// **'Recently watched'**
  String get statsRecentWatched;

  /// No description provided for @statsEmpty.
  ///
  /// In en, this message translates to:
  /// **'Start watching to build your cinema stats'**
  String get statsEmpty;

  /// No description provided for @cmdPaletteHint.
  ///
  /// In en, this message translates to:
  /// **'Jump to movie, series, or action… (Ctrl+K)'**
  String get cmdPaletteHint;

  /// No description provided for @cmdPaletteActions.
  ///
  /// In en, this message translates to:
  /// **'Quick Actions'**
  String get cmdPaletteActions;

  /// No description provided for @cmdPaletteMedia.
  ///
  /// In en, this message translates to:
  /// **'Library Matches'**
  String get cmdPaletteMedia;

  /// No description provided for @cmdPaletteEmpty.
  ///
  /// In en, this message translates to:
  /// **'No matching items or actions'**
  String get cmdPaletteEmpty;

  /// No description provided for @revealInFolder.
  ///
  /// In en, this message translates to:
  /// **'Show in folder'**
  String get revealInFolder;

  /// No description provided for @updaterTitle.
  ///
  /// In en, this message translates to:
  /// **'App Updates'**
  String get updaterTitle;

  /// No description provided for @updaterCheck.
  ///
  /// In en, this message translates to:
  /// **'Check for updates'**
  String get updaterCheck;

  /// No description provided for @updaterChecking.
  ///
  /// In en, this message translates to:
  /// **'Checking GitHub Releases…'**
  String get updaterChecking;

  /// No description provided for @updaterUpToDate.
  ///
  /// In en, this message translates to:
  /// **'You are up to date'**
  String get updaterUpToDate;

  /// No description provided for @updaterAvailable.
  ///
  /// In en, this message translates to:
  /// **'New version available'**
  String get updaterAvailable;

  /// No description provided for @updaterDownload.
  ///
  /// In en, this message translates to:
  /// **'Open release page'**
  String get updaterDownload;

  /// No description provided for @trayTitle.
  ///
  /// In en, this message translates to:
  /// **'Desktop System Tray'**
  String get trayTitle;

  /// No description provided for @trayEnable.
  ///
  /// In en, this message translates to:
  /// **'Show system tray icon'**
  String get trayEnable;

  /// No description provided for @trayCloseToTray.
  ///
  /// In en, this message translates to:
  /// **'Minimize to tray on window close'**
  String get trayCloseToTray;

  /// No description provided for @trayShowWindow.
  ///
  /// In en, this message translates to:
  /// **'Show Fira Player'**
  String get trayShowWindow;

  /// No description provided for @trayQuit.
  ///
  /// In en, this message translates to:
  /// **'Quit Fira Player'**
  String get trayQuit;

  /// No description provided for @pluginsTitle.
  ///
  /// In en, this message translates to:
  /// **'Plugins & Rules'**
  String get pluginsTitle;

  /// No description provided for @pluginsNote.
  ///
  /// In en, this message translates to:
  /// **'Sandboxed declarative JSON rules (API 1.3), QuickJS, and wasmi WASM plugins with domain allowlists and Ed25519 signature verification. Zero copyrighted third-party rules are bundled.'**
  String get pluginsNote;

  /// No description provided for @pluginsEmpty.
  ///
  /// In en, this message translates to:
  /// **'No plugins or rules installed yet'**
  String get pluginsEmpty;

  /// No description provided for @pluginsImportRule.
  ///
  /// In en, this message translates to:
  /// **'Import rule'**
  String get pluginsImportRule;

  /// No description provided for @pluginsInstallFolder.
  ///
  /// In en, this message translates to:
  /// **'Install folder'**
  String get pluginsInstallFolder;

  /// No description provided for @pluginsRuleInputHint.
  ///
  /// In en, this message translates to:
  /// **'Paste rule JSON or fira://rule/... share code'**
  String get pluginsRuleInputHint;

  /// No description provided for @pluginsTestCall.
  ///
  /// In en, this message translates to:
  /// **'Test'**
  String get pluginsTestCall;

  /// No description provided for @pluginsInvokeQuery.
  ///
  /// In en, this message translates to:
  /// **'Params JSON'**
  String get pluginsInvokeQuery;

  /// No description provided for @pluginsInvokeRun.
  ///
  /// In en, this message translates to:
  /// **'Run'**
  String get pluginsInvokeRun;

  /// No description provided for @pluginsExportCode.
  ///
  /// In en, this message translates to:
  /// **'Share code'**
  String get pluginsExportCode;

  /// No description provided for @pluginsCopied.
  ///
  /// In en, this message translates to:
  /// **'Rule share code copied'**
  String get pluginsCopied;

  /// No description provided for @pluginsUninstall.
  ///
  /// In en, this message translates to:
  /// **'Uninstall'**
  String get pluginsUninstall;

  /// No description provided for @pluginsVerified.
  ///
  /// In en, this message translates to:
  /// **'Verified'**
  String get pluginsVerified;

  /// No description provided for @personTitle.
  ///
  /// In en, this message translates to:
  /// **'Cast & Crew'**
  String get personTitle;

  /// No description provided for @personRoleActor.
  ///
  /// In en, this message translates to:
  /// **'Actor'**
  String get personRoleActor;

  /// No description provided for @personRoleDirector.
  ///
  /// In en, this message translates to:
  /// **'Director'**
  String get personRoleDirector;

  /// No description provided for @personRoleWriter.
  ///
  /// In en, this message translates to:
  /// **'Writer'**
  String get personRoleWriter;

  /// No description provided for @personRoleProducer.
  ///
  /// In en, this message translates to:
  /// **'Producer'**
  String get personRoleProducer;

  /// No description provided for @personRoleCrew.
  ///
  /// In en, this message translates to:
  /// **'Crew'**
  String get personRoleCrew;

  /// No description provided for @personBiography.
  ///
  /// In en, this message translates to:
  /// **'Biography'**
  String get personBiography;

  /// No description provided for @personFilmography.
  ///
  /// In en, this message translates to:
  /// **'In Your Library'**
  String get personFilmography;

  /// No description provided for @personKnownForCount.
  ///
  /// In en, this message translates to:
  /// **'{count} titles in library'**
  String personKnownForCount(int count);

  /// No description provided for @personEmptyCredits.
  ///
  /// In en, this message translates to:
  /// **'No matching titles found in your library'**
  String get personEmptyCredits;

  /// No description provided for @personFilterAll.
  ///
  /// In en, this message translates to:
  /// **'All'**
  String get personFilterAll;

  /// No description provided for @personFilterMovies.
  ///
  /// In en, this message translates to:
  /// **'Movies'**
  String get personFilterMovies;

  /// No description provided for @personFilterSeries.
  ///
  /// In en, this message translates to:
  /// **'Series'**
  String get personFilterSeries;

  /// No description provided for @personWatchedBadge.
  ///
  /// In en, this message translates to:
  /// **'Watched'**
  String get personWatchedBadge;

  /// No description provided for @personAsCharacter.
  ///
  /// In en, this message translates to:
  /// **'as {character}'**
  String personAsCharacter(String character);

  /// No description provided for @externalPlayerTitle.
  ///
  /// In en, this message translates to:
  /// **'External Player'**
  String get externalPlayerTitle;

  /// No description provided for @externalPlayerOpenWith.
  ///
  /// In en, this message translates to:
  /// **'Open in External Player'**
  String get externalPlayerOpenWith;

  /// No description provided for @externalPlayerNote.
  ///
  /// In en, this message translates to:
  /// **'Hand off the local file or 127.0.0.1 Range proxy URL directly to a desktop or mobile player.'**
  String get externalPlayerNote;

  /// No description provided for @externalPlayerNoneDetected.
  ///
  /// In en, this message translates to:
  /// **'No supported external players detected'**
  String get externalPlayerNoneDetected;

  /// No description provided for @externalPlayerCustomPath.
  ///
  /// In en, this message translates to:
  /// **'Custom executable path'**
  String get externalPlayerCustomPath;

  /// No description provided for @externalPlayerLaunchFailed.
  ///
  /// In en, this message translates to:
  /// **'Failed to launch external player'**
  String get externalPlayerLaunchFailed;

  /// No description provided for @externalPlayerLaunched.
  ///
  /// In en, this message translates to:
  /// **'Opened in {player}'**
  String externalPlayerLaunched(String player);

  /// No description provided for @tvModeTitle.
  ///
  /// In en, this message translates to:
  /// **'TV 10-Foot Mode'**
  String get tvModeTitle;

  /// No description provided for @tvModeNote.
  ///
  /// In en, this message translates to:
  /// **'Switch to a 10-foot left icon rail and D-Pad focus highlights for living-room screens.'**
  String get tvModeNote;

  /// No description provided for @tvModeAuto.
  ///
  /// In en, this message translates to:
  /// **'Auto Detect'**
  String get tvModeAuto;

  /// No description provided for @tvModeEnabled.
  ///
  /// In en, this message translates to:
  /// **'Force TV Mode'**
  String get tvModeEnabled;

  /// No description provided for @skipIntroButton.
  ///
  /// In en, this message translates to:
  /// **'Skip Intro'**
  String get skipIntroButton;

  /// No description provided for @skipOutroButton.
  ///
  /// In en, this message translates to:
  /// **'Skip Credits'**
  String get skipOutroButton;

  /// No description provided for @skipIntroAutoToggle.
  ///
  /// In en, this message translates to:
  /// **'Auto-skip intro & credits'**
  String get skipIntroAutoToggle;

  /// No description provided for @skipIntroMarkCurrent.
  ///
  /// In en, this message translates to:
  /// **'Mark current segment as Intro'**
  String get skipIntroMarkCurrent;

  /// No description provided for @aiSubtitleTitle.
  ///
  /// In en, this message translates to:
  /// **'AI Bilingual Subtitles'**
  String get aiSubtitleTitle;

  /// No description provided for @aiSubtitleNote.
  ///
  /// In en, this message translates to:
  /// **'Translate SRT / ASS / VTT tracks into bilingual subtitles using local HY-MT or an OpenAI-compatible endpoint, cached in SQLite.'**
  String get aiSubtitleNote;

  /// No description provided for @aiSubtitleTranslateNow.
  ///
  /// In en, this message translates to:
  /// **'Translate Subtitles'**
  String get aiSubtitleTranslateNow;

  /// No description provided for @aiSubtitleTranslating.
  ///
  /// In en, this message translates to:
  /// **'Translating subtitles…'**
  String get aiSubtitleTranslating;

  /// No description provided for @aiSubtitleTargetLang.
  ///
  /// In en, this message translates to:
  /// **'Target language'**
  String get aiSubtitleTargetLang;

  /// No description provided for @nfoWritebackTitle.
  ///
  /// In en, this message translates to:
  /// **'NFO & Artwork Writeback'**
  String get nfoWritebackTitle;

  /// No description provided for @nfoWritebackNote.
  ///
  /// In en, this message translates to:
  /// **'Optionally write Kodi / Jellyfin compatible .nfo files and sidecar posters back to your media folder.'**
  String get nfoWritebackNote;

  /// No description provided for @nfoWritebackEnable.
  ///
  /// In en, this message translates to:
  /// **'Enable NFO sidecar writeback'**
  String get nfoWritebackEnable;

  /// No description provided for @nfoWritebackRun.
  ///
  /// In en, this message translates to:
  /// **'Write NFO Now'**
  String get nfoWritebackRun;

  /// No description provided for @firaNodeTitle.
  ///
  /// In en, this message translates to:
  /// **'Fira Node (Optional Server)'**
  String get firaNodeTitle;

  /// No description provided for @firaNodeNote.
  ///
  /// In en, this message translates to:
  /// **'Connect an optional headless fira-node for 24/7 background indexing, hardware HLS transcoding, and remote sync.'**
  String get firaNodeNote;

  /// No description provided for @firaNodeUrlLabel.
  ///
  /// In en, this message translates to:
  /// **'Fira Node URL'**
  String get firaNodeUrlLabel;

  /// No description provided for @firaNodeConnected.
  ///
  /// In en, this message translates to:
  /// **'Node connected'**
  String get firaNodeConnected;

  /// No description provided for @firaNodeDisconnected.
  ///
  /// In en, this message translates to:
  /// **'Not connected'**
  String get firaNodeDisconnected;

  /// No description provided for @navAnime.
  ///
  /// In en, this message translates to:
  /// **'Anime'**
  String get navAnime;

  /// No description provided for @animeHubTitle.
  ///
  /// In en, this message translates to:
  /// **'Online Anime'**
  String get animeHubTitle;

  /// No description provided for @animeHubSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Watch via user-imported Kazumi JSON rules with zero local media sources.'**
  String get animeHubSubtitle;

  /// No description provided for @animeSearchHint.
  ///
  /// In en, this message translates to:
  /// **'Search anime across enabled Kazumi rules…'**
  String get animeSearchHint;

  /// No description provided for @animeManageRules.
  ///
  /// In en, this message translates to:
  /// **'Kazumi Rules'**
  String get animeManageRules;

  /// No description provided for @animeImportRulesCta.
  ///
  /// In en, this message translates to:
  /// **'Import Kazumi Rules'**
  String get animeImportRulesCta;

  /// No description provided for @animeEmptyRulesTitle.
  ///
  /// In en, this message translates to:
  /// **'No Kazumi Rules Imported Yet'**
  String get animeEmptyRulesTitle;

  /// No description provided for @animeEmptyRulesBody.
  ///
  /// In en, this message translates to:
  /// **'Fira Player ships zero third-party anime site rules. Paste a Kazumi JSON rule, load a local .json file, or enter a rule repository index.json URL to begin.'**
  String get animeEmptyRulesBody;

  /// No description provided for @animeScheduleTitle.
  ///
  /// In en, this message translates to:
  /// **'Airing Schedule'**
  String get animeScheduleTitle;

  /// No description provided for @animeFavoritesTitle.
  ///
  /// In en, this message translates to:
  /// **'Tracked & Recent'**
  String get animeFavoritesTitle;

  /// No description provided for @animeSearchResults.
  ///
  /// In en, this message translates to:
  /// **'Search Results'**
  String get animeSearchResults;

  /// No description provided for @animeNoSearchResults.
  ///
  /// In en, this message translates to:
  /// **'No matches found across enabled rules'**
  String get animeNoSearchResults;

  /// No description provided for @animeRouteLabel.
  ///
  /// In en, this message translates to:
  /// **'Source {index}'**
  String animeRouteLabel(int index);

  /// No description provided for @animeTrackFavorite.
  ///
  /// In en, this message translates to:
  /// **'Track Anime'**
  String get animeTrackFavorite;

  /// No description provided for @animeTrackedBadge.
  ///
  /// In en, this message translates to:
  /// **'Tracked'**
  String get animeTrackedBadge;

  /// No description provided for @animeResolvingStream.
  ///
  /// In en, this message translates to:
  /// **'Resolving stream…'**
  String get animeResolvingStream;

  /// No description provided for @animeStreamFailed.
  ///
  /// In en, this message translates to:
  /// **'No direct video stream found on episode page'**
  String get animeStreamFailed;

  /// No description provided for @animeRulePasteJson.
  ///
  /// In en, this message translates to:
  /// **'Paste JSON'**
  String get animeRulePasteJson;

  /// No description provided for @animeRuleImportFile.
  ///
  /// In en, this message translates to:
  /// **'Import .json File'**
  String get animeRuleImportFile;

  /// No description provided for @animeRuleImportUrl.
  ///
  /// In en, this message translates to:
  /// **'Import Repo / URL'**
  String get animeRuleImportUrl;

  /// No description provided for @animeRuleTestSearch.
  ///
  /// In en, this message translates to:
  /// **'Test'**
  String get animeRuleTestSearch;

  /// No description provided for @animeRuleDisclaimer.
  ///
  /// In en, this message translates to:
  /// **'Compliance Notice: Users are solely responsible for any third-party Kazumi rules they import. No unofficial anime sources are bundled.'**
  String get animeRuleDisclaimer;

  /// No description provided for @animeTryPublicDomain.
  ///
  /// In en, this message translates to:
  /// **'Try Public-Domain Sample'**
  String get animeTryPublicDomain;

  /// No description provided for @updaterDownloadInstallApk.
  ///
  /// In en, this message translates to:
  /// **'Download & Install APK'**
  String get updaterDownloadInstallApk;

  /// No description provided for @updaterDownloadGithub.
  ///
  /// In en, this message translates to:
  /// **'Download on GitHub'**
  String get updaterDownloadGithub;

  /// No description provided for @updaterSkipVersion.
  ///
  /// In en, this message translates to:
  /// **'Skip This Version'**
  String get updaterSkipVersion;

  /// No description provided for @updaterRemindLater.
  ///
  /// In en, this message translates to:
  /// **'Remind Later'**
  String get updaterRemindLater;

  /// No description provided for @updaterPrerelease.
  ///
  /// In en, this message translates to:
  /// **'Pre-release'**
  String get updaterPrerelease;

  /// No description provided for @updaterStable.
  ///
  /// In en, this message translates to:
  /// **'Stable'**
  String get updaterStable;

  /// No description provided for @updaterDownloading.
  ///
  /// In en, this message translates to:
  /// **'Downloading update…'**
  String get updaterDownloading;

  /// No description provided for @updaterVerifyingSha256.
  ///
  /// In en, this message translates to:
  /// **'Verifying SHA-256 checksum…'**
  String get updaterVerifyingSha256;

  /// No description provided for @updaterInstallPermissionPrompt.
  ///
  /// In en, this message translates to:
  /// **'Allow installing apps from this source in Android Settings, then tap install again.'**
  String get updaterInstallPermissionPrompt;

  /// No description provided for @updaterLaunchingInstaller.
  ///
  /// In en, this message translates to:
  /// **'Launching system installer…'**
  String get updaterLaunchingInstaller;

  /// No description provided for @updaterNoNotes.
  ///
  /// In en, this message translates to:
  /// **'See the GitHub release page for the full changelog.'**
  String get updaterNoNotes;

  /// No description provided for @navIptv.
  ///
  /// In en, this message translates to:
  /// **'Live TV'**
  String get navIptv;

  /// No description provided for @iptvTitle.
  ///
  /// In en, this message translates to:
  /// **'Live TV (IPTV)'**
  String get iptvTitle;

  /// No description provided for @iptvSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Watch M3U/M3U8 live channels with XMLTV EPG timelines — zero bundled streams.'**
  String get iptvSubtitle;

  /// No description provided for @iptvImportCta.
  ///
  /// In en, this message translates to:
  /// **'Import M3U Playlist'**
  String get iptvImportCta;

  /// No description provided for @iptvEmptyTitle.
  ///
  /// In en, this message translates to:
  /// **'No IPTV Playlists Imported Yet'**
  String get iptvEmptyTitle;

  /// No description provided for @iptvEmptyBody.
  ///
  /// In en, this message translates to:
  /// **'Fira Player ships zero bundled channels or streams. Paste an M3U/M3U8 playlist, load a local .m3u/.m3u8 file, or import from your own URL.'**
  String get iptvEmptyBody;

  /// No description provided for @iptvSearchHint.
  ///
  /// In en, this message translates to:
  /// **'Search channels or programs…'**
  String get iptvSearchHint;

  /// No description provided for @iptvAllGroups.
  ///
  /// In en, this message translates to:
  /// **'All'**
  String get iptvAllGroups;

  /// No description provided for @iptvFavoritesOnly.
  ///
  /// In en, this message translates to:
  /// **'Favorites'**
  String get iptvFavoritesOnly;

  /// No description provided for @iptvNowPlaying.
  ///
  /// In en, this message translates to:
  /// **'Now'**
  String get iptvNowPlaying;

  /// No description provided for @iptvNextUp.
  ///
  /// In en, this message translates to:
  /// **'Next'**
  String get iptvNextUp;

  /// No description provided for @iptvNoEpg.
  ///
  /// In en, this message translates to:
  /// **'No EPG schedule loaded'**
  String get iptvNoEpg;

  /// No description provided for @iptvImportPaste.
  ///
  /// In en, this message translates to:
  /// **'Paste M3U'**
  String get iptvImportPaste;

  /// No description provided for @iptvImportFile.
  ///
  /// In en, this message translates to:
  /// **'Load .m3u File'**
  String get iptvImportFile;

  /// No description provided for @iptvImportUrl.
  ///
  /// In en, this message translates to:
  /// **'Import URL'**
  String get iptvImportUrl;

  /// No description provided for @iptvEpgUrlLabel.
  ///
  /// In en, this message translates to:
  /// **'Optional XMLTV EPG URL'**
  String get iptvEpgUrlLabel;

  /// No description provided for @iptvPlaylistNameLabel.
  ///
  /// In en, this message translates to:
  /// **'Playlist Name'**
  String get iptvPlaylistNameLabel;

  /// No description provided for @iptvImportDisclaimer.
  ///
  /// In en, this message translates to:
  /// **'Compliance Notice: Zero channels are bundled. Only import M3U/XMLTV sources you are authorized to access.'**
  String get iptvImportDisclaimer;

  /// No description provided for @iptvChannelsCount.
  ///
  /// In en, this message translates to:
  /// **'{count} channels'**
  String iptvChannelsCount(int count);

  /// No description provided for @iptvRefreshEpg.
  ///
  /// In en, this message translates to:
  /// **'Refresh EPG'**
  String get iptvRefreshEpg;

  /// No description provided for @iptvDeletePlaylist.
  ///
  /// In en, this message translates to:
  /// **'Delete Playlist'**
  String get iptvDeletePlaylist;

  /// No description provided for @subtitleStyleTitle.
  ///
  /// In en, this message translates to:
  /// **'Subtitle Appearance'**
  String get subtitleStyleTitle;

  /// No description provided for @subtitleFontSize.
  ///
  /// In en, this message translates to:
  /// **'Font Size'**
  String get subtitleFontSize;

  /// No description provided for @subtitleBold.
  ///
  /// In en, this message translates to:
  /// **'Bold Text'**
  String get subtitleBold;

  /// No description provided for @subtitleColor.
  ///
  /// In en, this message translates to:
  /// **'Text Color'**
  String get subtitleColor;

  /// No description provided for @subtitleOutline.
  ///
  /// In en, this message translates to:
  /// **'Outline Width'**
  String get subtitleOutline;

  /// No description provided for @subtitleBgOpacity.
  ///
  /// In en, this message translates to:
  /// **'Background Box Opacity'**
  String get subtitleBgOpacity;

  /// No description provided for @subtitleVerticalPos.
  ///
  /// In en, this message translates to:
  /// **'Vertical Position'**
  String get subtitleVerticalPos;

  /// No description provided for @subtitleTimeOffset.
  ///
  /// In en, this message translates to:
  /// **'Time Offset'**
  String get subtitleTimeOffset;

  /// No description provided for @subtitleResetDefaults.
  ///
  /// In en, this message translates to:
  /// **'Reset Defaults'**
  String get subtitleResetDefaults;

  /// No description provided for @subtitlePreviewSample.
  ///
  /// In en, this message translates to:
  /// **'Fira Player — Live Subtitle Preview'**
  String get subtitlePreviewSample;

  /// No description provided for @animeOpenInBrowser.
  ///
  /// In en, this message translates to:
  /// **'Open in Browser'**
  String get animeOpenInBrowser;

  /// No description provided for @animePasteStreamUrl.
  ///
  /// In en, this message translates to:
  /// **'Paste Stream URL'**
  String get animePasteStreamUrl;

  /// No description provided for @animePasteStreamHint.
  ///
  /// In en, this message translates to:
  /// **'https://example.invalid/stream.m3u8'**
  String get animePasteStreamHint;

  /// No description provided for @animeManualPlayTitle.
  ///
  /// In en, this message translates to:
  /// **'Stream Requires Browser Sniffing'**
  String get animeManualPlayTitle;

  /// No description provided for @scrobblerTitle.
  ///
  /// In en, this message translates to:
  /// **'Trakt & Bangumi Watch Sync'**
  String get scrobblerTitle;

  /// No description provided for @scrobblerSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Sync watched progress to Bangumi.tv or Trakt.tv locally (tokens stored masked on device, never logged).'**
  String get scrobblerSubtitle;

  /// No description provided for @scrobblerAutoToggle.
  ///
  /// In en, this message translates to:
  /// **'Auto-scrobble when watched ≥ 85%'**
  String get scrobblerAutoToggle;

  /// No description provided for @scrobblerThresholdNote.
  ///
  /// In en, this message translates to:
  /// **'Marks episodes and movies watched automatically once playback passes 85%.'**
  String get scrobblerThresholdNote;

  /// No description provided for @scrobblerBangumiSection.
  ///
  /// In en, this message translates to:
  /// **'Bangumi.tv'**
  String get scrobblerBangumiSection;

  /// No description provided for @scrobblerBangumiUsername.
  ///
  /// In en, this message translates to:
  /// **'Bangumi Username'**
  String get scrobblerBangumiUsername;

  /// No description provided for @scrobblerBangumiToken.
  ///
  /// In en, this message translates to:
  /// **'Personal Access Token'**
  String get scrobblerBangumiToken;

  /// No description provided for @scrobblerTraktSection.
  ///
  /// In en, this message translates to:
  /// **'Trakt.tv'**
  String get scrobblerTraktSection;

  /// No description provided for @scrobblerTraktClientId.
  ///
  /// In en, this message translates to:
  /// **'Trakt Client ID'**
  String get scrobblerTraktClientId;

  /// No description provided for @scrobblerSaved.
  ///
  /// In en, this message translates to:
  /// **'Watch sync settings saved'**
  String get scrobblerSaved;

  /// No description provided for @scrobblerConfiguredBadge.
  ///
  /// In en, this message translates to:
  /// **'CONFIGURED'**
  String get scrobblerConfiguredBadge;

  /// No description provided for @communitySourcesTitle.
  ///
  /// In en, this message translates to:
  /// **'Enable Third-Party Community Sources?'**
  String get communitySourcesTitle;

  /// No description provided for @communitySourcesDisclaimerTitle.
  ///
  /// In en, this message translates to:
  /// **'Third-Party Community Disclaimer'**
  String get communitySourcesDisclaimerTitle;

  /// No description provided for @communitySourcesDisclaimerBody.
  ///
  /// In en, this message translates to:
  /// **'Fira Player is an open-source local and network media player. It does NOT host, operate, or maintain any third-party video rules or live streams. Enabling this option fetches public index metadata directly from external GitHub community repositories at your own discretion and legal responsibility.'**
  String get communitySourcesDisclaimerBody;

  /// No description provided for @communitySourcesKeepOff.
  ///
  /// In en, this message translates to:
  /// **'Keep Disabled (Local / Manual Only)'**
  String get communitySourcesKeepOff;

  /// No description provided for @communitySourcesAgreeEnable.
  ///
  /// In en, this message translates to:
  /// **'Agree & Enable Community Sources'**
  String get communitySourcesAgreeEnable;

  /// No description provided for @communitySourcesToggleLabel.
  ///
  /// In en, this message translates to:
  /// **'Community Source Subscription'**
  String get communitySourcesToggleLabel;

  /// No description provided for @communitySourcesSyncNow.
  ///
  /// In en, this message translates to:
  /// **'Sync Community Sources'**
  String get communitySourcesSyncNow;

  /// No description provided for @communitySourcesIptvChinese.
  ///
  /// In en, this message translates to:
  /// **'Chinese FTA (zho.m3u)'**
  String get communitySourcesIptvChinese;

  /// No description provided for @communitySourcesIptvGlobal.
  ///
  /// In en, this message translates to:
  /// **'Global FTA (index.m3u)'**
  String get communitySourcesIptvGlobal;

  /// No description provided for @communitySourcesSyncSuccess.
  ///
  /// In en, this message translates to:
  /// **'Synced {count} community items'**
  String communitySourcesSyncSuccess(int count);

  /// No description provided for @communitySourcesSyncedOff.
  ///
  /// In en, this message translates to:
  /// **'Community source subscription disabled'**
  String get communitySourcesSyncedOff;

  /// No description provided for @animeSynopsisTitle.
  ///
  /// In en, this message translates to:
  /// **'Synopsis'**
  String get animeSynopsisTitle;

  /// No description provided for @animeEpisodePlotEmpty.
  ///
  /// In en, this message translates to:
  /// **'No episode summary available yet'**
  String get animeEpisodePlotEmpty;

  /// No description provided for @animeBangumiEnriching.
  ///
  /// In en, this message translates to:
  /// **'Loading Bangumi cover & episode info...'**
  String get animeBangumiEnriching;

  /// No description provided for @animeTabSchedule.
  ///
  /// In en, this message translates to:
  /// **'Airing Schedule'**
  String get animeTabSchedule;

  /// No description provided for @animeTabTrending.
  ///
  /// In en, this message translates to:
  /// **'Trending'**
  String get animeTabTrending;

  /// No description provided for @animeTabWatchlist.
  ///
  /// In en, this message translates to:
  /// **'Watchlist'**
  String get animeTabWatchlist;

  /// No description provided for @animeStatusAll.
  ///
  /// In en, this message translates to:
  /// **'All'**
  String get animeStatusAll;

  /// No description provided for @animeStatusWatching.
  ///
  /// In en, this message translates to:
  /// **'Watching'**
  String get animeStatusWatching;

  /// No description provided for @animeStatusPlan.
  ///
  /// In en, this message translates to:
  /// **'Plan to Watch'**
  String get animeStatusPlan;

  /// No description provided for @animeStatusCompleted.
  ///
  /// In en, this message translates to:
  /// **'Completed'**
  String get animeStatusCompleted;

  /// No description provided for @animeTagAll.
  ///
  /// In en, this message translates to:
  /// **'All'**
  String get animeTagAll;

  /// No description provided for @animeWatchlistEmpty.
  ///
  /// In en, this message translates to:
  /// **'No anime in this list yet'**
  String get animeWatchlistEmpty;

  /// No description provided for @animeSniffingStream.
  ///
  /// In en, this message translates to:
  /// **'Sniffing video stream...'**
  String get animeSniffingStream;

  /// No description provided for @playerRoutesTitle.
  ///
  /// In en, this message translates to:
  /// **'Routes & Episodes'**
  String get playerRoutesTitle;

  /// No description provided for @playerQualityTitle.
  ///
  /// In en, this message translates to:
  /// **'Stream Quality'**
  String get playerQualityTitle;

  /// No description provided for @playerQualityOriginal.
  ///
  /// In en, this message translates to:
  /// **'Original'**
  String get playerQualityOriginal;

  /// No description provided for @playerSleepTimerTitle.
  ///
  /// In en, this message translates to:
  /// **'Sleep Timer'**
  String get playerSleepTimerTitle;

  /// No description provided for @playerSleepOff.
  ///
  /// In en, this message translates to:
  /// **'Off'**
  String get playerSleepOff;

  /// No description provided for @playerSleepEndOfEpisode.
  ///
  /// In en, this message translates to:
  /// **'End of Episode'**
  String get playerSleepEndOfEpisode;

  /// No description provided for @playerSleepActive.
  ///
  /// In en, this message translates to:
  /// **'Sleep in {time}'**
  String playerSleepActive(String time);

  /// No description provided for @syncPlayTitle.
  ///
  /// In en, this message translates to:
  /// **'SyncPlay (Watch Together)'**
  String get syncPlayTitle;

  /// No description provided for @syncPlayCreateRoom.
  ///
  /// In en, this message translates to:
  /// **'Create Room'**
  String get syncPlayCreateRoom;

  /// No description provided for @syncPlayJoinRoom.
  ///
  /// In en, this message translates to:
  /// **'Join Room'**
  String get syncPlayJoinRoom;

  /// No description provided for @syncPlayRoomCodeHint.
  ///
  /// In en, this message translates to:
  /// **'6-char Room Code (e.g. ABCDEF)'**
  String get syncPlayRoomCodeHint;

  /// No description provided for @syncPlayServerHint.
  ///
  /// In en, this message translates to:
  /// **'fira-node Server URL (https://...)'**
  String get syncPlayServerHint;

  /// No description provided for @syncPlayLeaveRoom.
  ///
  /// In en, this message translates to:
  /// **'Leave Room'**
  String get syncPlayLeaveRoom;

  /// No description provided for @syncPlayParticipants.
  ///
  /// In en, this message translates to:
  /// **'{count} watching'**
  String syncPlayParticipants(int count);

  /// No description provided for @syncPlayCopyCode.
  ///
  /// In en, this message translates to:
  /// **'Copy Code'**
  String get syncPlayCopyCode;

  /// No description provided for @updaterDownloadAndRestart.
  ///
  /// In en, this message translates to:
  /// **'Download & Restart'**
  String get updaterDownloadAndRestart;

  /// No description provided for @updaterExtracting.
  ///
  /// In en, this message translates to:
  /// **'Extracting update package…'**
  String get updaterExtracting;

  /// No description provided for @updaterRestarting.
  ///
  /// In en, this message translates to:
  /// **'Applying update & restarting…'**
  String get updaterRestarting;

  /// No description provided for @updaterCancel.
  ///
  /// In en, this message translates to:
  /// **'Cancel'**
  String get updaterCancel;

  /// No description provided for @updaterRetry.
  ///
  /// In en, this message translates to:
  /// **'Retry'**
  String get updaterRetry;

  /// No description provided for @updaterReadOnlyFallbackHint.
  ///
  /// In en, this message translates to:
  /// **'Install folder is read-only — please download and install manually from GitHub.'**
  String get updaterReadOnlyFallbackHint;

  /// No description provided for @updaterMacOsVolumeFallbackHint.
  ///
  /// In en, this message translates to:
  /// **'Running from a read-only disk image — move Fira Player to Applications to enable in-app updates.'**
  String get updaterMacOsVolumeFallbackHint;

  /// No description provided for @updaterAssetMissingFallbackHint.
  ///
  /// In en, this message translates to:
  /// **'No direct self-update package for this platform in this release — open GitHub Releases to download.'**
  String get updaterAssetMissingFallbackHint;

  /// No description provided for @updaterViewReleasePage.
  ///
  /// In en, this message translates to:
  /// **'Release Page'**
  String get updaterViewReleasePage;

  /// No description provided for @commonSave.
  ///
  /// In en, this message translates to:
  /// **'Save'**
  String get commonSave;

  /// No description provided for @commonClear.
  ///
  /// In en, this message translates to:
  /// **'Clear'**
  String get commonClear;

  /// No description provided for @commonCopy.
  ///
  /// In en, this message translates to:
  /// **'Copy'**
  String get commonCopy;

  /// No description provided for @syncOpenWebDashboard.
  ///
  /// In en, this message translates to:
  /// **'Open fira-node Web Dashboard'**
  String get syncOpenWebDashboard;

  /// No description provided for @syncOpenWebDashboardFailed.
  ///
  /// In en, this message translates to:
  /// **'Could not open browser. Dashboard URL copied: {url}'**
  String syncOpenWebDashboardFailed(String url);

  /// No description provided for @aboutDiagnosticsEmpty.
  ///
  /// In en, this message translates to:
  /// **'No diagnostic log entries recorded yet.'**
  String get aboutDiagnosticsEmpty;

  /// No description provided for @aboutDiagnosticsTitle.
  ///
  /// In en, this message translates to:
  /// **'Runtime Diagnostics'**
  String get aboutDiagnosticsTitle;

  /// No description provided for @aboutDiagnosticsCopied.
  ///
  /// In en, this message translates to:
  /// **'Diagnostics copied'**
  String get aboutDiagnosticsCopied;

  /// No description provided for @aboutLicenseFiraDesc.
  ///
  /// In en, this message translates to:
  /// **'Application shell, UI, media library, and Rust core crates.'**
  String get aboutLicenseFiraDesc;

  /// No description provided for @aboutLicenseMpvDesc.
  ///
  /// In en, this message translates to:
  /// **'Dynamically linked LGPL builds (-Dgpl=false / --disable-gpl) powering 4K HDR, HW decode, and Blu-ray HDMV/BD-J menus.'**
  String get aboutLicenseMpvDesc;

  /// No description provided for @aboutLicenseLibassDesc.
  ///
  /// In en, this message translates to:
  /// **'Native ASS/SSA styled subtitle and embedded font renderer.'**
  String get aboutLicenseLibassDesc;

  /// No description provided for @aboutLicenseOpenJdkDesc.
  ///
  /// In en, this message translates to:
  /// **'Minimal jlink JRE isolated inside bdj/jre/ with unmodified legal/ notices, dynamically loaded only by LGPL libbluray for BD-J menus.'**
  String get aboutLicenseOpenJdkDesc;

  /// No description provided for @aboutLicenseDepsDesc.
  ///
  /// In en, this message translates to:
  /// **'Permissive dependencies audited via cargo-deny (axum, tokio, rusqlite, rquickjs, wasmi, Anime4K GLSL shaders).'**
  String get aboutLicenseDepsDesc;

  /// No description provided for @aboutLicensesTitle.
  ///
  /// In en, this message translates to:
  /// **'Open Source & Third-Party Licenses'**
  String get aboutLicensesTitle;

  /// No description provided for @aboutLicensesIntro.
  ///
  /// In en, this message translates to:
  /// **'Fira Player maintains strict open-source license boundaries with zero GPL static dependencies.'**
  String get aboutLicensesIntro;

  /// No description provided for @aboutLicensesFullPackages.
  ///
  /// In en, this message translates to:
  /// **'Full Package Licenses'**
  String get aboutLicensesFullPackages;

  /// No description provided for @aboutBrandIconsTitle.
  ///
  /// In en, this message translates to:
  /// **'App Icon Editions (3)'**
  String get aboutBrandIconsTitle;

  /// No description provided for @aboutIconClassicName.
  ///
  /// In en, this message translates to:
  /// **'Classic Flame'**
  String get aboutIconClassicName;

  /// No description provided for @aboutIconClassicDesc.
  ///
  /// In en, this message translates to:
  /// **'Primary mark: flaming lion emblem in Obsidian cinema contrast.'**
  String get aboutIconClassicDesc;

  /// No description provided for @aboutIconReadyName.
  ///
  /// In en, this message translates to:
  /// **'Ready to Play'**
  String get aboutIconReadyName;

  /// No description provided for @aboutIconReadyDesc.
  ///
  /// In en, this message translates to:
  /// **'Alternate icon: poised for instant cinema playback.'**
  String get aboutIconReadyDesc;

  /// No description provided for @aboutIconAudioName.
  ///
  /// In en, this message translates to:
  /// **'Cinema Audio'**
  String get aboutIconAudioName;

  /// No description provided for @aboutIconAudioDesc.
  ///
  /// In en, this message translates to:
  /// **'Alternate icon: celebrating lossless passthrough & spatial audio.'**
  String get aboutIconAudioDesc;

  /// No description provided for @aboutMascotGalleryTitle.
  ///
  /// In en, this message translates to:
  /// **'8-Pose Flame Lion Mascot'**
  String get aboutMascotGalleryTitle;

  /// No description provided for @aboutMascotHappyName.
  ///
  /// In en, this message translates to:
  /// **'Happy'**
  String get aboutMascotHappyName;

  /// No description provided for @aboutMascotHappyNote.
  ///
  /// In en, this message translates to:
  /// **'Warm welcome & adding your first media source.'**
  String get aboutMascotHappyNote;

  /// No description provided for @aboutMascotRoaringName.
  ///
  /// In en, this message translates to:
  /// **'Roaring'**
  String get aboutMascotRoaringName;

  /// No description provided for @aboutMascotRoaringNote.
  ///
  /// In en, this message translates to:
  /// **'4K HDR hardware acceleration & peak cinema hype.'**
  String get aboutMascotRoaringNote;

  /// No description provided for @aboutMascotFlyingName.
  ///
  /// In en, this message translates to:
  /// **'Flying'**
  String get aboutMascotFlyingName;

  /// No description provided for @aboutMascotFlyingNote.
  ///
  /// In en, this message translates to:
  /// **'Scanning folders, scraping artwork & loading streams.'**
  String get aboutMascotFlyingNote;

  /// No description provided for @aboutMascotThinkingName.
  ///
  /// In en, this message translates to:
  /// **'Thinking'**
  String get aboutMascotThinkingName;

  /// No description provided for @aboutMascotThinkingNote.
  ///
  /// In en, this message translates to:
  /// **'Empty search results & metadata review guidance.'**
  String get aboutMascotThinkingNote;

  /// No description provided for @aboutMascotSleepingName.
  ///
  /// In en, this message translates to:
  /// **'Sleeping'**
  String get aboutMascotSleepingName;

  /// No description provided for @aboutMascotSleepingNote.
  ///
  /// In en, this message translates to:
  /// **'Sleep timer & quiet idle library states.'**
  String get aboutMascotSleepingNote;

  /// No description provided for @aboutMascotShockedName.
  ///
  /// In en, this message translates to:
  /// **'Shocked'**
  String get aboutMascotShockedName;

  /// No description provided for @aboutMascotShockedNote.
  ///
  /// In en, this message translates to:
  /// **'Network interruption or playback error alert.'**
  String get aboutMascotShockedNote;

  /// No description provided for @aboutMascotCheeringName.
  ///
  /// In en, this message translates to:
  /// **'Cheering'**
  String get aboutMascotCheeringName;

  /// No description provided for @aboutMascotCheeringNote.
  ///
  /// In en, this message translates to:
  /// **'Scan complete, favorites & viewing milestones.'**
  String get aboutMascotCheeringNote;

  /// No description provided for @aboutMascotSadName.
  ///
  /// In en, this message translates to:
  /// **'Sad'**
  String get aboutMascotSadName;

  /// No description provided for @aboutMascotSadNote.
  ///
  /// In en, this message translates to:
  /// **'Empty library or unreachable offline file.'**
  String get aboutMascotSadNote;

  /// No description provided for @aboutBrandTitle.
  ///
  /// In en, this message translates to:
  /// **'Fira Player · 焰狮影院'**
  String get aboutBrandTitle;

  /// No description provided for @aboutOpenedLogFolder.
  ///
  /// In en, this message translates to:
  /// **'Opened log folder: {path}'**
  String aboutOpenedLogFolder(String path);

  /// No description provided for @aboutLogFolderPath.
  ///
  /// In en, this message translates to:
  /// **'Log folder: {path}'**
  String aboutLogFolderPath(String path);

  /// No description provided for @aboutUnavailable.
  ///
  /// In en, this message translates to:
  /// **'unavailable'**
  String get aboutUnavailable;

  /// No description provided for @aboutExportedDiagnostics.
  ///
  /// In en, this message translates to:
  /// **'Exported diagnostics: {path}'**
  String aboutExportedDiagnostics(String path);

  /// No description provided for @aboutExportDiagnosticsFailed.
  ///
  /// In en, this message translates to:
  /// **'Failed to export diagnostics'**
  String get aboutExportDiagnosticsFailed;

  /// No description provided for @aboutSectionSoftwareUpdates.
  ///
  /// In en, this message translates to:
  /// **'SOFTWARE UPDATES'**
  String get aboutSectionSoftwareUpdates;

  /// No description provided for @aboutSectionDiagnostics.
  ///
  /// In en, this message translates to:
  /// **'DIAGNOSTICS & LOGS'**
  String get aboutSectionDiagnostics;

  /// No description provided for @aboutViewLogsTitle.
  ///
  /// In en, this message translates to:
  /// **'View Diagnostic Logs'**
  String get aboutViewLogsTitle;

  /// No description provided for @aboutViewLogsSubtitleProxy.
  ///
  /// In en, this message translates to:
  /// **'Inspect recent runtime logs · Proxy 127.0.0.1:{port}'**
  String aboutViewLogsSubtitleProxy(int port);

  /// No description provided for @aboutViewLogsSubtitleDefault.
  ///
  /// In en, this message translates to:
  /// **'Inspect recent fira-app.log and fira-core.log output'**
  String get aboutViewLogsSubtitleDefault;

  /// No description provided for @aboutOpenLogsTitle.
  ///
  /// In en, this message translates to:
  /// **'Open Log Folder'**
  String get aboutOpenLogsTitle;

  /// No description provided for @aboutOpenLogsSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Reveal local log directory in file manager'**
  String get aboutOpenLogsSubtitle;

  /// No description provided for @aboutExportLogsTitle.
  ///
  /// In en, this message translates to:
  /// **'Export Diagnostics'**
  String get aboutExportLogsTitle;

  /// No description provided for @aboutExportLogsSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Bundle environment info and recent logs for troubleshooting'**
  String get aboutExportLogsSubtitle;

  /// No description provided for @aboutSectionBrandLegal.
  ///
  /// In en, this message translates to:
  /// **'BRAND & LEGAL'**
  String get aboutSectionBrandLegal;

  /// No description provided for @aboutBrandGalleryTitle.
  ///
  /// In en, this message translates to:
  /// **'Brand Icons & Mascot Gallery'**
  String get aboutBrandGalleryTitle;

  /// No description provided for @aboutBrandGallerySubtitle.
  ///
  /// In en, this message translates to:
  /// **'Preview 3 app icon styles & 8 Flame Lion mascot moods'**
  String get aboutBrandGallerySubtitle;

  /// No description provided for @aboutBrandGalleryBadge.
  ///
  /// In en, this message translates to:
  /// **'3 ICONS · 8 POSES'**
  String get aboutBrandGalleryBadge;

  /// No description provided for @aboutLicensesSubtitle.
  ///
  /// In en, this message translates to:
  /// **'MPL-2.0 · LGPLv2.1+ libmpv · Isolated BD-J OpenJDK 21 LTS'**
  String get aboutLicensesSubtitle;

  /// No description provided for @aboutSectionProjectLinks.
  ///
  /// In en, this message translates to:
  /// **'PROJECT LINKS'**
  String get aboutSectionProjectLinks;

  /// No description provided for @aboutFollowAuthorXTitle.
  ///
  /// In en, this message translates to:
  /// **'Follow Author on X'**
  String get aboutFollowAuthorXTitle;

  /// No description provided for @aboutLinkWebsite.
  ///
  /// In en, this message translates to:
  /// **'Official Website'**
  String get aboutLinkWebsite;

  /// No description provided for @aboutLinkGithubRepo.
  ///
  /// In en, this message translates to:
  /// **'GitHub Repo'**
  String get aboutLinkGithubRepo;

  /// No description provided for @aboutLinkReleaseNotes.
  ///
  /// In en, this message translates to:
  /// **'Release Notes'**
  String get aboutLinkReleaseNotes;

  /// No description provided for @aboutLinkReportIssue.
  ///
  /// In en, this message translates to:
  /// **'Report Issue'**
  String get aboutLinkReportIssue;

  /// No description provided for @aboutLinkCopiedFallback.
  ///
  /// In en, this message translates to:
  /// **'Could not open browser; link copied to clipboard'**
  String get aboutLinkCopiedFallback;

  /// No description provided for @aboutFooterCaption.
  ///
  /// In en, this message translates to:
  /// **'Fira Player v{version} · Licensed under MPL-2.0 · Powered by Flutter, Rust & LGPL libmpv'**
  String aboutFooterCaption(String version);

  /// No description provided for @aboutUpdateInstalledHint.
  ///
  /// In en, this message translates to:
  /// **'Installed v{version} · Check GitHub Releases'**
  String aboutUpdateInstalledHint(String version);

  /// No description provided for @aboutUpdatePillChecking.
  ///
  /// In en, this message translates to:
  /// **'CHECKING'**
  String get aboutUpdatePillChecking;

  /// No description provided for @aboutUpdatePillUpToDate.
  ///
  /// In en, this message translates to:
  /// **'UP TO DATE'**
  String get aboutUpdatePillUpToDate;

  /// No description provided for @aboutUpdatePillRetry.
  ///
  /// In en, this message translates to:
  /// **'RETRY'**
  String get aboutUpdatePillRetry;

  /// No description provided for @blurayBdjPrepSetup.
  ///
  /// In en, this message translates to:
  /// **'Preparing BD-J runtime setup…'**
  String get blurayBdjPrepSetup;

  /// No description provided for @blurayBdjDialogTitle.
  ///
  /// In en, this message translates to:
  /// **'Enable Full BD-J Blu-ray Menu'**
  String get blurayBdjDialogTitle;

  /// No description provided for @blurayBdjJavaTooNewBody.
  ///
  /// In en, this message translates to:
  /// **'This disc uses Java BD-J menus. Java {version} was found, but Java 24+ removed SecurityManager (JEP 486) which libbluray requires.'**
  String blurayBdjJavaTooNewBody(String version);

  /// No description provided for @blurayBdjSetupBody.
  ///
  /// In en, this message translates to:
  /// **'This disc uses Java BD-J interactive menus. Install the official Eclipse Temurin JRE 21 LTS + LGPL libbluray-j2se runtime in one click to boot the full disc menu.'**
  String get blurayBdjSetupBody;

  /// No description provided for @blurayBdjSkipMenu.
  ///
  /// In en, this message translates to:
  /// **'Skip Menu (Play Feature)'**
  String get blurayBdjSkipMenu;

  /// No description provided for @blurayBdjTryAnyway.
  ///
  /// In en, this message translates to:
  /// **'Try Menu Anyway'**
  String get blurayBdjTryAnyway;

  /// No description provided for @blurayBdjInstallBtn.
  ///
  /// In en, this message translates to:
  /// **'1-Click Install BD-J Runtime'**
  String get blurayBdjInstallBtn;

  /// No description provided for @blurayPrepInstall.
  ///
  /// In en, this message translates to:
  /// **'Preparing…'**
  String get blurayPrepInstall;

  /// No description provided for @blurayCardTitle.
  ///
  /// In en, this message translates to:
  /// **'Full Blu-ray Disc Menu · HDMV & BD-J'**
  String get blurayCardTitle;

  /// No description provided for @blurayCardSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Boot straight into the native Blu-ray disc menu (HDMV & BD-J animated backgrounds, chapters, audio/subtitles, extras) for BDMV folders and .iso images.'**
  String get blurayCardSubtitle;

  /// No description provided for @blurayRecheckTooltip.
  ///
  /// In en, this message translates to:
  /// **'Re-check Runtime'**
  String get blurayRecheckTooltip;

  /// No description provided for @blurayAndroidReadyNotice.
  ///
  /// In en, this message translates to:
  /// **'Android Full Blu-ray Menu (HDMV & BD-J) ready: Android ARM64 JRE and libbluray-j2se detected.'**
  String get blurayAndroidReadyNotice;

  /// No description provided for @blurayAndroidPendingNotice.
  ///
  /// In en, this message translates to:
  /// **'Android BD-J runtime pending: Android ARM64 JRE (libjvm.so) or libbluray-enabled libmpv.so not detected yet. Point to a local Android JRE / BD-J JAR directory below, or play with Fira\'s native BDMV Title, Chapter & Extras menu.'**
  String get blurayAndroidPendingNotice;

  /// No description provided for @blurayJavaTooNewWarning.
  ///
  /// In en, this message translates to:
  /// **'Java {version} detected (incompatible with BD-J due to JEP 486). Click below to install Temurin JRE 21 LTS.'**
  String blurayJavaTooNewWarning(String version);

  /// No description provided for @blurayAlwaysBootMenuTitle.
  ///
  /// In en, this message translates to:
  /// **'Always Boot into Full Interactive Disc Menu'**
  String get blurayAlwaysBootMenuTitle;

  /// No description provided for @blurayAlwaysBootMenuSubtitle.
  ///
  /// In en, this message translates to:
  /// **'When off, skips menus and directly plays the main feature'**
  String get blurayAlwaysBootMenuSubtitle;

  /// No description provided for @blurayBypassUoTitle.
  ///
  /// In en, this message translates to:
  /// **'Bypass Disc User-Operation Restrictions'**
  String get blurayBypassUoTitle;

  /// No description provided for @blurayBypassUoSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Allows skipping studio warnings and opening Top/Popup menus freely'**
  String get blurayBypassUoSubtitle;

  /// No description provided for @blurayRegionCodeLabel.
  ///
  /// In en, this message translates to:
  /// **'Blu-ray Region Code'**
  String get blurayRegionCodeLabel;

  /// No description provided for @blurayRegionA.
  ///
  /// In en, this message translates to:
  /// **'Region A'**
  String get blurayRegionA;

  /// No description provided for @blurayRegionB.
  ///
  /// In en, this message translates to:
  /// **'Region B'**
  String get blurayRegionB;

  /// No description provided for @blurayRegionC.
  ///
  /// In en, this message translates to:
  /// **'Region C'**
  String get blurayRegionC;

  /// No description provided for @blurayRegionAuto.
  ///
  /// In en, this message translates to:
  /// **'Auto'**
  String get blurayRegionAuto;

  /// No description provided for @blurayVerifyRuntimeBtn.
  ///
  /// In en, this message translates to:
  /// **'Verify BD-J Runtime'**
  String get blurayVerifyRuntimeBtn;

  /// No description provided for @blurayInstallRuntimeBtn.
  ///
  /// In en, this message translates to:
  /// **'1-Click Install BD-J (JRE 21 + JAR)'**
  String get blurayInstallRuntimeBtn;

  /// No description provided for @blurayPickJavaEmpty.
  ///
  /// In en, this message translates to:
  /// **'Custom JRE 8–21 Path'**
  String get blurayPickJavaEmpty;

  /// No description provided for @blurayPickJavaSet.
  ///
  /// In en, this message translates to:
  /// **'Custom JRE Set'**
  String get blurayPickJavaSet;

  /// No description provided for @blurayPickJarEmpty.
  ///
  /// In en, this message translates to:
  /// **'Custom BD-J JAR'**
  String get blurayPickJarEmpty;

  /// No description provided for @blurayPickJarSet.
  ///
  /// In en, this message translates to:
  /// **'Custom JAR Set'**
  String get blurayPickJarSet;

  /// No description provided for @blurayPickKeydbEmpty.
  ///
  /// In en, this message translates to:
  /// **'AACS KEYDB.cfg (Optional)'**
  String get blurayPickKeydbEmpty;

  /// No description provided for @blurayPickKeydbSet.
  ///
  /// In en, this message translates to:
  /// **'KEYDB.cfg Set'**
  String get blurayPickKeydbSet;

  /// No description provided for @blurayJavaBundled.
  ///
  /// In en, this message translates to:
  /// **'Built-in JRE {major}'**
  String blurayJavaBundled(int major);

  /// No description provided for @blurayJavaDownloaded.
  ///
  /// In en, this message translates to:
  /// **'Downloaded JRE {major}'**
  String blurayJavaDownloaded(int major);

  /// No description provided for @blurayJavaCustom.
  ///
  /// In en, this message translates to:
  /// **'Custom JRE {major}'**
  String blurayJavaCustom(int major);

  /// No description provided for @blurayJavaSystem.
  ///
  /// In en, this message translates to:
  /// **'System JRE {major}'**
  String blurayJavaSystem(int major);

  /// No description provided for @blurayJavaIncompatibleBadge.
  ///
  /// In en, this message translates to:
  /// **'Java {version} Incompatible'**
  String blurayJavaIncompatibleBadge(String version);

  /// No description provided for @blurayJavaAndroidPendingBadge.
  ///
  /// In en, this message translates to:
  /// **'Android ARM64 JRE Pending'**
  String get blurayJavaAndroidPendingBadge;

  /// No description provided for @blurayJavaMissingBadge.
  ///
  /// In en, this message translates to:
  /// **'No JRE 8–21'**
  String get blurayJavaMissingBadge;

  /// No description provided for @blurayJavaUnsupportedBadge.
  ///
  /// In en, this message translates to:
  /// **'BD-J Unsupported'**
  String get blurayJavaUnsupportedBadge;

  /// No description provided for @blurayJarBuiltInPrefix.
  ///
  /// In en, this message translates to:
  /// **'Built-in BD-J JAR '**
  String get blurayJarBuiltInPrefix;

  /// No description provided for @blurayJarMissingBadge.
  ///
  /// In en, this message translates to:
  /// **'Missing BD-J JAR'**
  String get blurayJarMissingBadge;

  /// No description provided for @blurayLibblurayReadyBadge.
  ///
  /// In en, this message translates to:
  /// **'libbluray HDMV/ISO Ready'**
  String get blurayLibblurayReadyBadge;

  /// No description provided for @blurayAndroidFallbackBadge.
  ///
  /// In en, this message translates to:
  /// **'Native BDMV Fallback (Android libbluray pending)'**
  String get blurayAndroidFallbackBadge;

  /// No description provided for @blurayLibmpvNoLibblurayBadge.
  ///
  /// In en, this message translates to:
  /// **'libmpv lacks libbluray'**
  String get blurayLibmpvNoLibblurayBadge;

  /// No description provided for @integrationsCredentialCleared.
  ///
  /// In en, this message translates to:
  /// **'Credential cleared'**
  String get integrationsCredentialCleared;

  /// No description provided for @integrationsSavedToKeychain.
  ///
  /// In en, this message translates to:
  /// **'Saved securely to keychain'**
  String get integrationsSavedToKeychain;

  /// No description provided for @integrationsDandanplayBothRequired.
  ///
  /// In en, this message translates to:
  /// **'Both App ID and App Secret are required'**
  String get integrationsDandanplayBothRequired;

  /// No description provided for @integrationsDandanplayCleared.
  ///
  /// In en, this message translates to:
  /// **'DanDanPlay credentials cleared'**
  String get integrationsDandanplayCleared;

  /// No description provided for @integrationsCardTitle.
  ///
  /// In en, this message translates to:
  /// **'Subtitles, Danmaku & AI Translator Keys'**
  String get integrationsCardTitle;

  /// No description provided for @integrationsCardSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Optional OS-keychain credentials for OpenSubtitles search, DanDanPlay hash matching, and AI bilingual subtitle translation.'**
  String get integrationsCardSubtitle;

  /// No description provided for @integrationsOpensubtitlesSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Online 64-bit hash & title subtitle search (ENR-05)'**
  String get integrationsOpensubtitlesSubtitle;

  /// No description provided for @integrationsConfigureBtn.
  ///
  /// In en, this message translates to:
  /// **'Configure'**
  String get integrationsConfigureBtn;

  /// No description provided for @integrationsDandanplayTitle.
  ///
  /// In en, this message translates to:
  /// **'DanDanPlay Credentials'**
  String get integrationsDandanplayTitle;

  /// No description provided for @integrationsDandanplaySubtitle.
  ///
  /// In en, this message translates to:
  /// **'Hash-based danmaku auto-matching (ENR-07)'**
  String get integrationsDandanplaySubtitle;

  /// No description provided for @integrationsAiTranslatorTitle.
  ///
  /// In en, this message translates to:
  /// **'AI Translator API Key'**
  String get integrationsAiTranslatorTitle;

  /// No description provided for @integrationsAiTranslatorDialogTitle.
  ///
  /// In en, this message translates to:
  /// **'AI Translator API Key'**
  String get integrationsAiTranslatorDialogTitle;

  /// No description provided for @integrationsAiTranslatorSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Bilingual ASS/SRT/VTT translation with SQLite cache (ENR-06)'**
  String get integrationsAiTranslatorSubtitle;

  /// No description provided for @integrationsKeychainNote.
  ///
  /// In en, this message translates to:
  /// **'Stored encrypted in the OS keychain and never persisted in plaintext.'**
  String get integrationsKeychainNote;

  /// No description provided for @integrationsDandanplayPartialError.
  ///
  /// In en, this message translates to:
  /// **'Please provide both App ID and App Secret, or use Clear to remove.'**
  String get integrationsDandanplayPartialError;

  /// No description provided for @integrationsDandanplayEmptyError.
  ///
  /// In en, this message translates to:
  /// **'Enter both App ID and App Secret.'**
  String get integrationsDandanplayEmptyError;

  /// No description provided for @integrationsDandanplayDialogTitle.
  ///
  /// In en, this message translates to:
  /// **'DanDanPlay Credentials'**
  String get integrationsDandanplayDialogTitle;

  /// No description provided for @integrationsDandanplayDialogNote.
  ///
  /// In en, this message translates to:
  /// **'Enables hash-based danmaku auto-matching (stored in OS keychain).'**
  String get integrationsDandanplayDialogNote;

  /// No description provided for @engineCardTitle.
  ///
  /// In en, this message translates to:
  /// **'Video Engine · 4K HDR & Hardware Decode'**
  String get engineCardTitle;

  /// No description provided for @engineCardSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Powered by open-source libmpv + FFmpeg + libplacebo + libass for 4K 10-bit HEVC/AV1 HW decode, HDR10/HLG/Dolby Vision tone mapping, and native ASS subtitles.'**
  String get engineCardSubtitle;

  /// No description provided for @engineHwdecLabel.
  ///
  /// In en, this message translates to:
  /// **'Hardware Decoding'**
  String get engineHwdecLabel;

  /// No description provided for @engineHwdecAuto.
  ///
  /// In en, this message translates to:
  /// **'Auto HW (Safe)'**
  String get engineHwdecAuto;

  /// No description provided for @engineHwdecGpuCopy.
  ///
  /// In en, this message translates to:
  /// **'GPU Copy'**
  String get engineHwdecGpuCopy;

  /// No description provided for @engineHwdecGpuDirect.
  ///
  /// In en, this message translates to:
  /// **'GPU Direct'**
  String get engineHwdecGpuDirect;

  /// No description provided for @engineHwdecSoftware.
  ///
  /// In en, this message translates to:
  /// **'Software (CPU)'**
  String get engineHwdecSoftware;

  /// No description provided for @engineRenderProfileLabel.
  ///
  /// In en, this message translates to:
  /// **'Smoothness & Render Profile'**
  String get engineRenderProfileLabel;

  /// No description provided for @engineRenderSmooth.
  ///
  /// In en, this message translates to:
  /// **'Smooth (4K60)'**
  String get engineRenderSmooth;

  /// No description provided for @engineRenderBalanced.
  ///
  /// In en, this message translates to:
  /// **'Balanced'**
  String get engineRenderBalanced;

  /// No description provided for @engineRenderCinema.
  ///
  /// In en, this message translates to:
  /// **'Cinema HDR'**
  String get engineRenderCinema;

  /// No description provided for @engineAndroidRendererLabel.
  ///
  /// In en, this message translates to:
  /// **'Android Video Renderer (gpu-next recommended)'**
  String get engineAndroidRendererLabel;

  /// No description provided for @engineAndroidRendererAuto.
  ///
  /// In en, this message translates to:
  /// **'Auto (Recommended)'**
  String get engineAndroidRendererAuto;

  /// No description provided for @engineAndroidRendererMediacodec.
  ///
  /// In en, this message translates to:
  /// **'mediacodec_embed'**
  String get engineAndroidRendererMediacodec;

  /// No description provided for @enginePlaybackBackendLabel.
  ///
  /// In en, this message translates to:
  /// **'Playback Kernel & True HDR Output'**
  String get enginePlaybackBackendLabel;

  /// No description provided for @enginePlaybackBackendAuto.
  ///
  /// In en, this message translates to:
  /// **'Auto (Smart True HDR / DV)'**
  String get enginePlaybackBackendAuto;

  /// No description provided for @enginePlaybackBackendNativeHdrAndroid.
  ///
  /// In en, this message translates to:
  /// **'Android Media3 (HW DV / 10-bit HDR)'**
  String get enginePlaybackBackendNativeHdrAndroid;

  /// No description provided for @enginePlaybackBackendNativeHdrPc.
  ///
  /// In en, this message translates to:
  /// **'Native gpu-next (10-bit HDR Surface)'**
  String get enginePlaybackBackendNativeHdrPc;

  /// No description provided for @enginePlaybackBackendLibmpv.
  ///
  /// In en, this message translates to:
  /// **'libmpv (ASS Subtitles / Shaders)'**
  String get enginePlaybackBackendLibmpv;

  /// No description provided for @enginePlaybackBackendHint.
  ///
  /// In en, this message translates to:
  /// **'Auto uses 3-tier Dolby Vision routing on Android (Tier 3: Media3 SurfaceView when display + HW decoder support the DV profile or HDR10/HLG without ASS/disc; Tier 2: Android libmpv HDR10 Vulkan SurfaceView; Tier 1: libmpv SDR tone-mapping with opt-in static P5 shader fallback). On Desktop, Windows defaults to libmpv texture and engages native D3D11 HDR10 for DV P5 on HDR-active displays, while macOS EDR and Linux Wayland (wp_color_management) engage native HDR10 when display HDR/EDR is active.'**
  String get enginePlaybackBackendHint;

  /// No description provided for @engineHdrToneMappingLabel.
  ///
  /// In en, this message translates to:
  /// **'HDR Tone Mapping'**
  String get engineHdrToneMappingLabel;

  /// No description provided for @engineHdrPassthrough.
  ///
  /// In en, this message translates to:
  /// **'HDR Passthrough'**
  String get engineHdrPassthrough;

  /// No description provided for @engineHdrBrightnessLabel.
  ///
  /// In en, this message translates to:
  /// **'HDR→SDR Brightness Preset'**
  String get engineHdrBrightnessLabel;

  /// No description provided for @engineHdrBrightNatural.
  ///
  /// In en, this message translates to:
  /// **'Natural'**
  String get engineHdrBrightNatural;

  /// No description provided for @engineHdrBrightBright.
  ///
  /// In en, this message translates to:
  /// **'Bright'**
  String get engineHdrBrightBright;

  /// No description provided for @engineHdrBrightVivid.
  ///
  /// In en, this message translates to:
  /// **'Vivid'**
  String get engineHdrBrightVivid;

  /// No description provided for @engineHdrBrightRaw.
  ///
  /// In en, this message translates to:
  /// **'Raw Clip'**
  String get engineHdrBrightRaw;

  /// No description provided for @engineDemuxerCacheLabel.
  ///
  /// In en, this message translates to:
  /// **'Demuxer Cache Size'**
  String get engineDemuxerCacheLabel;

  /// No description provided for @engineLibassTitle.
  ///
  /// In en, this message translates to:
  /// **'Native libass ASS/SSA & embedded fonts'**
  String get engineLibassTitle;

  /// No description provided for @engineLibassSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Render complex ASS/SSA animations and embedded MKV fonts natively via libass'**
  String get engineLibassSubtitle;

  /// No description provided for @enginePassthroughLabel.
  ///
  /// In en, this message translates to:
  /// **'HDMI / SPDIF Audio Passthrough'**
  String get enginePassthroughLabel;

  /// No description provided for @enginePassthroughOff.
  ///
  /// In en, this message translates to:
  /// **'Off (PCM)'**
  String get enginePassthroughOff;

  /// No description provided for @enginePassthroughAll.
  ///
  /// In en, this message translates to:
  /// **'All Bitstream'**
  String get enginePassthroughAll;

  /// No description provided for @enginePassthroughDolby.
  ///
  /// In en, this message translates to:
  /// **'Dolby Only'**
  String get enginePassthroughDolby;

  /// No description provided for @enginePassthroughDts.
  ///
  /// In en, this message translates to:
  /// **'DTS Only'**
  String get enginePassthroughDts;

  /// No description provided for @engineDebandTitle.
  ///
  /// In en, this message translates to:
  /// **'Deband Filter'**
  String get engineDebandTitle;

  /// No description provided for @engineDebandSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Smooth color banding in dark scenes'**
  String get engineDebandSubtitle;

  /// No description provided for @engineLoudnormTitle.
  ///
  /// In en, this message translates to:
  /// **'Audio Loudnorm (EBU R128)'**
  String get engineLoudnormTitle;

  /// No description provided for @engineLoudnormSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Normalize perceived loudness across movies and episodes'**
  String get engineLoudnormSubtitle;

  /// No description provided for @engineDeinterlaceLabel.
  ///
  /// In en, this message translates to:
  /// **'Deinterlace'**
  String get engineDeinterlaceLabel;

  /// No description provided for @engineDeinterlaceOff.
  ///
  /// In en, this message translates to:
  /// **'Off'**
  String get engineDeinterlaceOff;

  /// No description provided for @engineDeinterlaceAuto.
  ///
  /// In en, this message translates to:
  /// **'Auto'**
  String get engineDeinterlaceAuto;

  /// No description provided for @engineDeinterlaceOn.
  ///
  /// In en, this message translates to:
  /// **'On'**
  String get engineDeinterlaceOn;

  /// No description provided for @engineCustomMpvLabel.
  ///
  /// In en, this message translates to:
  /// **'Custom mpv.conf overrides (one key=value per line)'**
  String get engineCustomMpvLabel;

  /// No description provided for @engineCustomMpvSaved.
  ///
  /// In en, this message translates to:
  /// **'Saved custom mpv.conf ({count} valid entries)'**
  String engineCustomMpvSaved(int count);

  /// No description provided for @engineCustomMpvApplyBtn.
  ///
  /// In en, this message translates to:
  /// **'Apply mpv.conf'**
  String get engineCustomMpvApplyBtn;

  /// No description provided for @scrobblerTraktDeviceHint.
  ///
  /// In en, this message translates to:
  /// **'Open the verification URL, enter the code above, then tap Verify.'**
  String get scrobblerTraktDeviceHint;

  /// No description provided for @scrobblerTraktAuthSuccessDetail.
  ///
  /// In en, this message translates to:
  /// **'Trakt authorized and token stored securely in keychain.'**
  String get scrobblerTraktAuthSuccessDetail;

  /// No description provided for @scrobblerTraktAuthSuccessSnack.
  ///
  /// In en, this message translates to:
  /// **'Trakt authorized'**
  String get scrobblerTraktAuthSuccessSnack;

  /// No description provided for @scrobblerTraktAuthFailed.
  ///
  /// In en, this message translates to:
  /// **'Authorization {status}. Please request a new code.'**
  String scrobblerTraktAuthFailed(String status);

  /// No description provided for @scrobblerTraktAuthWaiting.
  ///
  /// In en, this message translates to:
  /// **'Waiting for approval ({status}). Tap Verify once approved.'**
  String scrobblerTraktAuthWaiting(String status);

  /// No description provided for @scrobblerOauthLinkedBadge.
  ///
  /// In en, this message translates to:
  /// **'OAUTH LINKED'**
  String get scrobblerOauthLinkedBadge;

  /// No description provided for @scrobblerCopyDeviceCodeTooltip.
  ///
  /// In en, this message translates to:
  /// **'Copy code'**
  String get scrobblerCopyDeviceCodeTooltip;

  /// No description provided for @scrobblerVerifyAuthBtn.
  ///
  /// In en, this message translates to:
  /// **'Verify Authorization'**
  String get scrobblerVerifyAuthBtn;

  /// No description provided for @scrobblerClearSimklBtn.
  ///
  /// In en, this message translates to:
  /// **'Clear Simkl'**
  String get scrobblerClearSimklBtn;

  /// No description provided for @scrobblerTraktDeviceAuthBtn.
  ///
  /// In en, this message translates to:
  /// **'Trakt Device Code Auth'**
  String get scrobblerTraktDeviceAuthBtn;

  /// No description provided for @settingsSecretKeychainNote.
  ///
  /// In en, this message translates to:
  /// **'Stored encrypted in the OS keychain and never echoed back.'**
  String get settingsSecretKeychainNote;

  /// No description provided for @settingsCatAppearance.
  ///
  /// In en, this message translates to:
  /// **'Appearance & TV'**
  String get settingsCatAppearance;

  /// No description provided for @settingsCatLibrary.
  ///
  /// In en, this message translates to:
  /// **'Library & Sources'**
  String get settingsCatLibrary;

  /// No description provided for @settingsCatSync.
  ///
  /// In en, this message translates to:
  /// **'Sync & Scrobbler'**
  String get settingsCatSync;

  /// No description provided for @settingsCatPlayback.
  ///
  /// In en, this message translates to:
  /// **'Playback & Engine'**
  String get settingsCatPlayback;

  /// No description provided for @settingsCatAbout.
  ///
  /// In en, this message translates to:
  /// **'Updates & About'**
  String get settingsCatAbout;

  /// No description provided for @settingsMetadataTitle.
  ///
  /// In en, this message translates to:
  /// **'Metadata & Scraping (Zero-Key)'**
  String get settingsMetadataTitle;

  /// No description provided for @settingsMetadataDesc.
  ///
  /// In en, this message translates to:
  /// **'Works out of the box with zero API keys via Apple iTunes, TVMaze, Bangumi, AniList & IMDb. Optional TMDB key adds richer artwork.'**
  String get settingsMetadataDesc;

  /// No description provided for @settingsAutoEnrichToggle.
  ///
  /// In en, this message translates to:
  /// **'Auto-scrape metadata after scan'**
  String get settingsAutoEnrichToggle;

  /// No description provided for @settingsSharedScanIndexToggle.
  ///
  /// In en, this message translates to:
  /// **'NAS shared scan index (.fira/index)'**
  String get settingsSharedScanIndexToggle;

  /// No description provided for @settingsTmdbDialogTitle.
  ///
  /// In en, this message translates to:
  /// **'TMDB Key (Optional Boost)'**
  String get settingsTmdbDialogTitle;

  /// No description provided for @settingsTmdbConfigured.
  ///
  /// In en, this message translates to:
  /// **'TMDB Configured'**
  String get settingsTmdbConfigured;

  /// No description provided for @settingsTmdbKeyBtn.
  ///
  /// In en, this message translates to:
  /// **'TMDB Key'**
  String get settingsTmdbKeyBtn;

  /// No description provided for @settingsBangumiDialogTitle.
  ///
  /// In en, this message translates to:
  /// **'Bangumi Token (Optional)'**
  String get settingsBangumiDialogTitle;

  /// No description provided for @settingsBangumiConfigured.
  ///
  /// In en, this message translates to:
  /// **'Bangumi Configured'**
  String get settingsBangumiConfigured;

  /// No description provided for @settingsBangumiTokenBtn.
  ///
  /// In en, this message translates to:
  /// **'Bangumi Token'**
  String get settingsBangumiTokenBtn;

  /// No description provided for @settingsReviewQueueBtn.
  ///
  /// In en, this message translates to:
  /// **'Review Queue ({count})'**
  String settingsReviewQueueBtn(int count);

  /// No description provided for @settingsLibraryHealthSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Inspect duplicate versions, missing posters, unmatched items, dead files & BDMV discs'**
  String get settingsLibraryHealthSubtitle;

  /// No description provided for @settingsAboutSectionHeading.
  ///
  /// In en, this message translates to:
  /// **'About & Updates'**
  String get settingsAboutSectionHeading;

  /// No description provided for @discInvalidPathError.
  ///
  /// In en, this message translates to:
  /// **'Selected path is not a valid Blu-ray (BDMV), DVD (VIDEO_TS), or .iso disc'**
  String get discInvalidPathError;

  /// No description provided for @discSubtitleDvdMenu.
  ///
  /// In en, this message translates to:
  /// **'DVD-Video Interactive Menu'**
  String get discSubtitleDvdMenu;

  /// No description provided for @discSubtitleBlurayIsoMenu.
  ///
  /// In en, this message translates to:
  /// **'Blu-ray ISO Full Disc Menu'**
  String get discSubtitleBlurayIsoMenu;

  /// No description provided for @discSubtitleBlurayIsoMain.
  ///
  /// In en, this message translates to:
  /// **'Blu-ray ISO Main Title'**
  String get discSubtitleBlurayIsoMain;

  /// No description provided for @discSubtitleBlurayBdjMenu.
  ///
  /// In en, this message translates to:
  /// **'Blu-ray Full Menu (BD-J / HDMV)'**
  String get discSubtitleBlurayBdjMenu;

  /// No description provided for @discSubtitleBlurayHdmvMenu.
  ///
  /// In en, this message translates to:
  /// **'Blu-ray Full Menu (HDMV)'**
  String get discSubtitleBlurayHdmvMenu;

  /// No description provided for @discBlurayOpenFailed.
  ///
  /// In en, this message translates to:
  /// **'Blu-ray open failed: {error}'**
  String discBlurayOpenFailed(String error);

  /// No description provided for @discPickerFolderTitle.
  ///
  /// In en, this message translates to:
  /// **'Open Disc Folder (BDMV / VIDEO_TS)'**
  String get discPickerFolderTitle;

  /// No description provided for @discPickerFolderSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Supports interactive Blu-ray HDMV/BD-J & DVD menus'**
  String get discPickerFolderSubtitle;

  /// No description provided for @discPickerIsoTitle.
  ///
  /// In en, this message translates to:
  /// **'Open Disc Image (.iso)'**
  String get discPickerIsoTitle;

  /// No description provided for @discPickerIsoSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Launch Blu-ray / DVD ISO interactive menu directly'**
  String get discPickerIsoSubtitle;

  /// No description provided for @dlnaUrlRequiredError.
  ///
  /// In en, this message translates to:
  /// **'Enter a DLNA device description XML URL (e.g. http://192.168.1.2:8200/rootDesc.xml)'**
  String get dlnaUrlRequiredError;

  /// No description provided for @dlnaDialogTitle.
  ///
  /// In en, this message translates to:
  /// **'Browse DLNA / UPnP Media Server'**
  String get dlnaDialogTitle;

  /// No description provided for @dlnaUrlFieldLabel.
  ///
  /// In en, this message translates to:
  /// **'Device Description XML URL'**
  String get dlnaUrlFieldLabel;

  /// No description provided for @dlnaInspectBtn.
  ///
  /// In en, this message translates to:
  /// **'Inspect'**
  String get dlnaInspectBtn;

  /// No description provided for @dlnaUpLevelTooltip.
  ///
  /// In en, this message translates to:
  /// **'Up one level'**
  String get dlnaUpLevelTooltip;

  /// No description provided for @dlnaEmptyPrompt.
  ///
  /// In en, this message translates to:
  /// **'Enter a LAN DLNA / UPnP MediaServer description URL to inspect and stream media.'**
  String get dlnaEmptyPrompt;

  /// No description provided for @dlnaFolderEmpty.
  ///
  /// In en, this message translates to:
  /// **'This folder is empty'**
  String get dlnaFolderEmpty;

  /// No description provided for @dlnaItemCount.
  ///
  /// In en, this message translates to:
  /// **'{count} items'**
  String dlnaItemCount(int count);

  /// No description provided for @localScanNoFoldersFound.
  ///
  /// In en, this message translates to:
  /// **'No standard local video folders found'**
  String get localScanNoFoldersFound;

  /// No description provided for @localScanDoneSummary.
  ///
  /// In en, this message translates to:
  /// **'Local scan done: {folders} folder(s), +{added} / ~{updated}'**
  String localScanDoneSummary(int folders, int added, int updated);

  /// No description provided for @localScanDialogTitle.
  ///
  /// In en, this message translates to:
  /// **'Auto-Scan Local Videos'**
  String get localScanDialogTitle;

  /// No description provided for @localScanFolderVideoCount.
  ///
  /// In en, this message translates to:
  /// **'{label} ({count} videos)'**
  String localScanFolderVideoCount(String label, int count);

  /// No description provided for @localScanAlreadyAdded.
  ///
  /// In en, this message translates to:
  /// **'Already added · {path}'**
  String localScanAlreadyAdded(String path);

  /// No description provided for @localScanAddAndScanBtn.
  ///
  /// In en, this message translates to:
  /// **'Add & Scan ({count})'**
  String localScanAddAndScanBtn(int count);

  /// No description provided for @openUrlDialogTitle.
  ///
  /// In en, this message translates to:
  /// **'Open URL / Paste to Play'**
  String get openUrlDialogTitle;

  /// No description provided for @openUrlDialogDesc.
  ///
  /// In en, this message translates to:
  /// **'Paste any direct stream URL (MP4 / MKV / M3U8 / RTSP / RTMP) or video webpage URL for automatic stream extraction.'**
  String get openUrlDialogDesc;

  /// No description provided for @openUrlFieldLabel.
  ///
  /// In en, this message translates to:
  /// **'Media or Webpage URL'**
  String get openUrlFieldLabel;

  /// No description provided for @openUrlPasteTooltip.
  ///
  /// In en, this message translates to:
  /// **'Paste'**
  String get openUrlPasteTooltip;

  /// No description provided for @openUrlHeadersToggle.
  ///
  /// In en, this message translates to:
  /// **'Optional HTTP Headers (Referer / User-Agent)'**
  String get openUrlHeadersToggle;

  /// No description provided for @openUrlResolving.
  ///
  /// In en, this message translates to:
  /// **'Resolving…'**
  String get openUrlResolving;

  /// No description provided for @openUrlPlayNow.
  ///
  /// In en, this message translates to:
  /// **'Play Now'**
  String get openUrlPlayNow;

  /// No description provided for @networkHostRequired.
  ///
  /// In en, this message translates to:
  /// **'Enter server host / IP first'**
  String get networkHostRequired;

  /// No description provided for @networkNoSharesReturned.
  ///
  /// In en, this message translates to:
  /// **'No shares returned'**
  String get networkNoSharesReturned;

  /// No description provided for @networkSharesFound.
  ///
  /// In en, this message translates to:
  /// **'Found {count} share(s) — tap one below'**
  String networkSharesFound(int count);

  /// No description provided for @networkShareRequiredBeforeBrowse.
  ///
  /// In en, this message translates to:
  /// **'Pick or enter a share name before browsing folders'**
  String get networkShareRequiredBeforeBrowse;

  /// No description provided for @networkAddressRequired.
  ///
  /// In en, this message translates to:
  /// **'Address is required'**
  String get networkAddressRequired;

  /// No description provided for @networkTestSuccess.
  ///
  /// In en, this message translates to:
  /// **'Connection successful!'**
  String get networkTestSuccess;

  /// No description provided for @networkServerAddressRequired.
  ///
  /// In en, this message translates to:
  /// **'Server address is required'**
  String get networkServerAddressRequired;

  /// No description provided for @networkShareRequiredBeforeSave.
  ///
  /// In en, this message translates to:
  /// **'Please pick or enter a share / export name'**
  String get networkShareRequiredBeforeSave;

  /// No description provided for @networkDialogEditTitle.
  ///
  /// In en, this message translates to:
  /// **'Edit Source'**
  String get networkDialogEditTitle;

  /// No description provided for @networkDialogAddTitle.
  ///
  /// In en, this message translates to:
  /// **'Add Network Source'**
  String get networkDialogAddTitle;

  /// No description provided for @networkProtocolLabel.
  ///
  /// In en, this message translates to:
  /// **'Protocol'**
  String get networkProtocolLabel;

  /// No description provided for @networkServerHostLabel.
  ///
  /// In en, this message translates to:
  /// **'Server Host / IP'**
  String get networkServerHostLabel;

  /// No description provided for @networkServerUrlLabel.
  ///
  /// In en, this message translates to:
  /// **'Server URL'**
  String get networkServerUrlLabel;

  /// No description provided for @networkSmbHostHint.
  ///
  /// In en, this message translates to:
  /// **'192.168.1.10 or nas.local'**
  String get networkSmbHostHint;

  /// No description provided for @networkGuestAccess.
  ///
  /// In en, this message translates to:
  /// **'Guest access'**
  String get networkGuestAccess;

  /// No description provided for @networkUsernameOptional.
  ///
  /// In en, this message translates to:
  /// **'Username (optional)'**
  String get networkUsernameOptional;

  /// No description provided for @networkPasswordSavedInKeychain.
  ///
  /// In en, this message translates to:
  /// **'Password saved in OS keychain'**
  String get networkPasswordSavedInKeychain;

  /// No description provided for @networkReplacePasswordBtn.
  ///
  /// In en, this message translates to:
  /// **'Replace'**
  String get networkReplacePasswordBtn;

  /// No description provided for @networkNewPasswordLabel.
  ///
  /// In en, this message translates to:
  /// **'New Password / Token'**
  String get networkNewPasswordLabel;

  /// No description provided for @networkOpenlistPasswordLabel.
  ///
  /// In en, this message translates to:
  /// **'Password or API Token (OS Keychain)'**
  String get networkOpenlistPasswordLabel;

  /// No description provided for @networkPasswordKeychainLabel.
  ///
  /// In en, this message translates to:
  /// **'Password (OS Keychain)'**
  String get networkPasswordKeychainLabel;

  /// No description provided for @networkSmbShareLabel.
  ///
  /// In en, this message translates to:
  /// **'SMB Share Name'**
  String get networkSmbShareLabel;

  /// No description provided for @networkNfsExportLabel.
  ///
  /// In en, this message translates to:
  /// **'NFS Export Path'**
  String get networkNfsExportLabel;

  /// No description provided for @networkFetchSharesBtn.
  ///
  /// In en, this message translates to:
  /// **'Shares'**
  String get networkFetchSharesBtn;

  /// No description provided for @networkFetchExportsBtn.
  ///
  /// In en, this message translates to:
  /// **'Exports'**
  String get networkFetchExportsBtn;

  /// No description provided for @networkSubfolderLabel.
  ///
  /// In en, this message translates to:
  /// **'Subfolder (optional)'**
  String get networkSubfolderLabel;

  /// No description provided for @networkBrowseFoldersBtn.
  ///
  /// In en, this message translates to:
  /// **'Browse'**
  String get networkBrowseFoldersBtn;

  /// No description provided for @networkDisplayNameLabel.
  ///
  /// In en, this message translates to:
  /// **'Display Name (optional)'**
  String get networkDisplayNameLabel;

  /// No description provided for @networkScanNowTitle.
  ///
  /// In en, this message translates to:
  /// **'Scan library immediately after saving'**
  String get networkScanNowTitle;

  /// No description provided for @networkScanNowSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Uncheck to save for on-demand browsing without an immediate full scan'**
  String get networkScanNowSubtitle;

  /// No description provided for @networkBackupUrlsTitle.
  ///
  /// In en, this message translates to:
  /// **'Advanced: Backup / Failover URLs'**
  String get networkBackupUrlsTitle;

  /// No description provided for @networkBackupUrlsHint.
  ///
  /// In en, this message translates to:
  /// **'One backup address per line (e.g. Tailscale / WAN URL)'**
  String get networkBackupUrlsHint;

  /// No description provided for @networkTestBtn.
  ///
  /// In en, this message translates to:
  /// **'Test'**
  String get networkTestBtn;

  /// No description provided for @networkSaveAndScanBtn.
  ///
  /// In en, this message translates to:
  /// **'Save & Scan'**
  String get networkSaveAndScanBtn;

  /// No description provided for @networkSaveOnlyEditBtn.
  ///
  /// In en, this message translates to:
  /// **'Save Only'**
  String get networkSaveOnlyEditBtn;

  /// No description provided for @networkAddAndScanBtn.
  ///
  /// In en, this message translates to:
  /// **'Add & Scan'**
  String get networkAddAndScanBtn;

  /// No description provided for @networkSaveOnlyAddBtn.
  ///
  /// In en, this message translates to:
  /// **'Save Only'**
  String get networkSaveOnlyAddBtn;

  /// No description provided for @remotePickerTitle.
  ///
  /// In en, this message translates to:
  /// **'Choose Remote Folder'**
  String get remotePickerTitle;

  /// No description provided for @remotePickerUpTooltip.
  ///
  /// In en, this message translates to:
  /// **'Up'**
  String get remotePickerUpTooltip;

  /// No description provided for @remotePickerListFailed.
  ///
  /// In en, this message translates to:
  /// **'Failed to list folder'**
  String get remotePickerListFailed;

  /// No description provided for @remotePickerNoSubfolders.
  ///
  /// In en, this message translates to:
  /// **'No subfolders in this directory'**
  String get remotePickerNoSubfolders;

  /// No description provided for @remotePickerVideoFilesCount.
  ///
  /// In en, this message translates to:
  /// **'{count} video file(s) directly in this folder'**
  String remotePickerVideoFilesCount(int count);

  /// No description provided for @remotePickerRootLabel.
  ///
  /// In en, this message translates to:
  /// **'/'**
  String get remotePickerRootLabel;

  /// No description provided for @remotePickerUseFolderBtn.
  ///
  /// In en, this message translates to:
  /// **'Use This Folder ({path})'**
  String remotePickerUseFolderBtn(String path);

  /// No description provided for @remoteBrowserUpTooltip.
  ///
  /// In en, this message translates to:
  /// **'Up'**
  String get remoteBrowserUpTooltip;

  /// No description provided for @remoteBrowserCannotBrowse.
  ///
  /// In en, this message translates to:
  /// **'Cannot browse directory'**
  String get remoteBrowserCannotBrowse;

  /// No description provided for @remoteBrowserEmptyTitle.
  ///
  /// In en, this message translates to:
  /// **'Empty folder'**
  String get remoteBrowserEmptyTitle;

  /// No description provided for @remoteBrowserEmptyBody.
  ///
  /// In en, this message translates to:
  /// **'No folders or video files found here.'**
  String get remoteBrowserEmptyBody;

  /// No description provided for @remoteBrowserInLibBadge.
  ///
  /// In en, this message translates to:
  /// **'IN LIB'**
  String get remoteBrowserInLibBadge;

  /// No description provided for @sourcesAddFolderFailed.
  ///
  /// In en, this message translates to:
  /// **'Failed to add folder: {error}'**
  String sourcesAddFolderFailed(String error);

  /// No description provided for @sourcesScanNoNewVideos.
  ///
  /// In en, this message translates to:
  /// **'Scan complete: 0 new videos found (check share, subfolder, or permissions)'**
  String get sourcesScanNoNewVideos;

  /// No description provided for @sourcesScanSummary.
  ///
  /// In en, this message translates to:
  /// **'Scan complete: +{added} / ~{updated}'**
  String sourcesScanSummary(int added, int updated);

  /// No description provided for @sourcesScanFailed.
  ///
  /// In en, this message translates to:
  /// **'Scan failed: {error}'**
  String sourcesScanFailed(String error);

  /// No description provided for @sourcesAutoEnrichSummary.
  ///
  /// In en, this message translates to:
  /// **'Auto-enriched: {matched} matched, {pending} pending'**
  String sourcesAutoEnrichSummary(int matched, int pending);

  /// No description provided for @sourcesScanAllWithErrors.
  ///
  /// In en, this message translates to:
  /// **'Scan all finished: +{added} / ~{updated} ({failed} failed)'**
  String sourcesScanAllWithErrors(int added, int updated, int failed);

  /// No description provided for @sourcesScanAllSummary.
  ///
  /// In en, this message translates to:
  /// **'Scan all finished: +{added} / ~{updated}'**
  String sourcesScanAllSummary(int added, int updated);

  /// No description provided for @sourcesDeleteDialogTitle.
  ///
  /// In en, this message translates to:
  /// **'Delete Media Source?'**
  String get sourcesDeleteDialogTitle;

  /// No description provided for @sourcesDeleteDialogBody.
  ///
  /// In en, this message translates to:
  /// **'Remove \"{name}\"? This source and its indexed library entries will be removed (original files on disk/NAS are never deleted).'**
  String sourcesDeleteDialogBody(String name);

  /// No description provided for @sourcesDeleteConfirmBtn.
  ///
  /// In en, this message translates to:
  /// **'Delete'**
  String get sourcesDeleteConfirmBtn;

  /// No description provided for @sourcesCoreUnavailableTitle.
  ///
  /// In en, this message translates to:
  /// **'Native media core unavailable — cannot add or scan NAS sources'**
  String get sourcesCoreUnavailableTitle;

  /// No description provided for @sourcesAutoEnrichingLabel.
  ///
  /// In en, this message translates to:
  /// **'Auto-enriching artwork…'**
  String get sourcesAutoEnrichingLabel;

  /// No description provided for @sourcesAutoScanLocalBtn.
  ///
  /// In en, this message translates to:
  /// **'Auto-Scan Local'**
  String get sourcesAutoScanLocalBtn;

  /// No description provided for @sourcesOpenUrlBtn.
  ///
  /// In en, this message translates to:
  /// **'Open URL'**
  String get sourcesOpenUrlBtn;

  /// No description provided for @sourcesOpenDiscBtn.
  ///
  /// In en, this message translates to:
  /// **'Open Disc (BD / DVD / ISO)'**
  String get sourcesOpenDiscBtn;

  /// No description provided for @sourcesBrowseDlnaBtn.
  ///
  /// In en, this message translates to:
  /// **'Browse DLNA'**
  String get sourcesBrowseDlnaBtn;

  /// No description provided for @sourcesScanAllBtn.
  ///
  /// In en, this message translates to:
  /// **'Scan All Sources'**
  String get sourcesScanAllBtn;

  /// No description provided for @sourcesDiscoveredLanTitle.
  ///
  /// In en, this message translates to:
  /// **'Discovered LAN Services'**
  String get sourcesDiscoveredLanTitle;

  /// No description provided for @sourcesNeverScanned.
  ///
  /// In en, this message translates to:
  /// **'Never scanned'**
  String get sourcesNeverScanned;

  /// No description provided for @sourcesLastScanned.
  ///
  /// In en, this message translates to:
  /// **'Last scanned {timestamp}'**
  String sourcesLastScanned(String timestamp);

  /// No description provided for @sourcesScanningBadge.
  ///
  /// In en, this message translates to:
  /// **'SCANNING'**
  String get sourcesScanningBadge;

  /// No description provided for @sourcesLastScanError.
  ///
  /// In en, this message translates to:
  /// **'Last scan error: {error}'**
  String sourcesLastScanError(String error);

  /// No description provided for @sourcesActionBrowsePlay.
  ///
  /// In en, this message translates to:
  /// **'Browse & Play'**
  String get sourcesActionBrowsePlay;

  /// No description provided for @sourcesActionEdit.
  ///
  /// In en, this message translates to:
  /// **'Edit Source'**
  String get sourcesActionEdit;

  /// No description provided for @sourcesActionDelete.
  ///
  /// In en, this message translates to:
  /// **'Delete Source'**
  String get sourcesActionDelete;

  /// No description provided for @localScanPermissionRequired.
  ///
  /// In en, this message translates to:
  /// **'Storage video permission is required to auto-scan local folders'**
  String get localScanPermissionRequired;

  /// No description provided for @homeOpenUrlShort.
  ///
  /// In en, this message translates to:
  /// **'Open URL'**
  String get homeOpenUrlShort;

  /// No description provided for @homeOpenDiscShort.
  ///
  /// In en, this message translates to:
  /// **'Open Disc'**
  String get homeOpenDiscShort;

  /// No description provided for @homeCustomize.
  ///
  /// In en, this message translates to:
  /// **'Customize Home'**
  String get homeCustomize;

  /// No description provided for @homeCustomizeTitle.
  ///
  /// In en, this message translates to:
  /// **'Customize Home'**
  String get homeCustomizeTitle;

  /// No description provided for @homeCustomizeSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Drag to reorder, toggle visibility, or pin collections'**
  String get homeCustomizeSubtitle;

  /// No description provided for @homeCustomizeReset.
  ///
  /// In en, this message translates to:
  /// **'Reset'**
  String get homeCustomizeReset;

  /// No description provided for @homeShelfHeroBanner.
  ///
  /// In en, this message translates to:
  /// **'Hero Banner'**
  String get homeShelfHeroBanner;

  /// No description provided for @homeShelfNextUp.
  ///
  /// In en, this message translates to:
  /// **'Next Up'**
  String get homeShelfNextUp;

  /// No description provided for @homeNextUpBadge.
  ///
  /// In en, this message translates to:
  /// **'NEXT UP'**
  String get homeNextUpBadge;

  /// No description provided for @homeShelfFavorites.
  ///
  /// In en, this message translates to:
  /// **'Favorites'**
  String get homeShelfFavorites;

  /// No description provided for @homeShelfUnwatched.
  ///
  /// In en, this message translates to:
  /// **'Unwatched'**
  String get homeShelfUnwatched;

  /// No description provided for @homeShelfTopRated.
  ///
  /// In en, this message translates to:
  /// **'Top Rated'**
  String get homeShelfTopRated;

  /// No description provided for @homeShelfPinnedCollection.
  ///
  /// In en, this message translates to:
  /// **'Pinned Collection'**
  String get homeShelfPinnedCollection;

  /// No description provided for @homeShelfUnpin.
  ///
  /// In en, this message translates to:
  /// **'Unpin'**
  String get homeShelfUnpin;

  /// No description provided for @homePinCollectionsHeading.
  ///
  /// In en, this message translates to:
  /// **'Pin Collections to Home'**
  String get homePinCollectionsHeading;

  /// No description provided for @mediaMetadataUpdated.
  ///
  /// In en, this message translates to:
  /// **'Metadata & artwork updated'**
  String get mediaMetadataUpdated;

  /// No description provided for @mediaMatchesFoundReview.
  ///
  /// In en, this message translates to:
  /// **'Matches found — check pending review queue'**
  String get mediaMatchesFoundReview;

  /// No description provided for @mediaAddedToPendingReview.
  ///
  /// In en, this message translates to:
  /// **'Added to pending review queue'**
  String get mediaAddedToPendingReview;

  /// No description provided for @mediaNoMatchingMetadata.
  ///
  /// In en, this message translates to:
  /// **'No matching metadata found'**
  String get mediaNoMatchingMetadata;

  /// No description provided for @mediaPlaybackUnavailable.
  ///
  /// In en, this message translates to:
  /// **'Playback source unavailable'**
  String get mediaPlaybackUnavailable;

  /// No description provided for @mediaPlaybackOpenFailed.
  ///
  /// In en, this message translates to:
  /// **'Failed to open playback: {error}'**
  String mediaPlaybackOpenFailed(String error);

  /// No description provided for @libraryAnime.
  ///
  /// In en, this message translates to:
  /// **'Anime'**
  String get libraryAnime;

  /// No description provided for @libraryScrapeMetadata.
  ///
  /// In en, this message translates to:
  /// **'Scrape Metadata'**
  String get libraryScrapeMetadata;

  /// No description provided for @libraryPendingCount.
  ///
  /// In en, this message translates to:
  /// **'Pending ({count})'**
  String libraryPendingCount(int count);

  /// No description provided for @libraryEnrichBatchSummary.
  ///
  /// In en, this message translates to:
  /// **'Enriched: {applied} applied, {pending} pending, {unmatched} unmatched'**
  String libraryEnrichBatchSummary(int applied, int pending, int unmatched);

  /// No description provided for @libraryHideWatched.
  ///
  /// In en, this message translates to:
  /// **'Hide Watched'**
  String get libraryHideWatched;

  /// No description provided for @libraryFavoritesOnly.
  ///
  /// In en, this message translates to:
  /// **'Favorites'**
  String get libraryFavoritesOnly;

  /// No description provided for @libraryAllGenres.
  ///
  /// In en, this message translates to:
  /// **'All Genres'**
  String get libraryAllGenres;

  /// No description provided for @libraryGenre.
  ///
  /// In en, this message translates to:
  /// **'Genre'**
  String get libraryGenre;

  /// No description provided for @libraryYear.
  ///
  /// In en, this message translates to:
  /// **'Year'**
  String get libraryYear;

  /// No description provided for @libraryAllYears.
  ///
  /// In en, this message translates to:
  /// **'All Years'**
  String get libraryAllYears;

  /// No description provided for @libraryYearClassic.
  ///
  /// In en, this message translates to:
  /// **'Classic (≤1999)'**
  String get libraryYearClassic;

  /// No description provided for @librarySortRecentMenu.
  ///
  /// In en, this message translates to:
  /// **'Recently Added'**
  String get librarySortRecentMenu;

  /// No description provided for @librarySortRatingMenu.
  ///
  /// In en, this message translates to:
  /// **'Highest Rated'**
  String get librarySortRatingMenu;

  /// No description provided for @librarySortYearMenu.
  ///
  /// In en, this message translates to:
  /// **'Year'**
  String get librarySortYearMenu;

  /// No description provided for @librarySortTitleMenu.
  ///
  /// In en, this message translates to:
  /// **'Title'**
  String get librarySortTitleMenu;

  /// No description provided for @librarySortRecent.
  ///
  /// In en, this message translates to:
  /// **'Recent'**
  String get librarySortRecent;

  /// No description provided for @librarySortRating.
  ///
  /// In en, this message translates to:
  /// **'Rating'**
  String get librarySortRating;

  /// No description provided for @librarySortTitle.
  ///
  /// In en, this message translates to:
  /// **'Title'**
  String get librarySortTitle;

  /// No description provided for @librarySortAscTooltip.
  ///
  /// In en, this message translates to:
  /// **'Ascending (tap for Descending)'**
  String get librarySortAscTooltip;

  /// No description provided for @librarySortDescTooltip.
  ///
  /// In en, this message translates to:
  /// **'Descending (tap for Ascending)'**
  String get librarySortDescTooltip;

  /// No description provided for @librarySwitchToListTooltip.
  ///
  /// In en, this message translates to:
  /// **'Switch to List View'**
  String get librarySwitchToListTooltip;

  /// No description provided for @librarySwitchToGridTooltip.
  ///
  /// In en, this message translates to:
  /// **'Switch to Grid View'**
  String get librarySwitchToGridTooltip;

  /// No description provided for @libraryViewList.
  ///
  /// In en, this message translates to:
  /// **'List'**
  String get libraryViewList;

  /// No description provided for @libraryViewGrid.
  ///
  /// In en, this message translates to:
  /// **'Grid'**
  String get libraryViewGrid;

  /// No description provided for @libraryDensityCompact.
  ///
  /// In en, this message translates to:
  /// **'Compact'**
  String get libraryDensityCompact;

  /// No description provided for @libraryDensityStandard.
  ///
  /// In en, this message translates to:
  /// **'Standard'**
  String get libraryDensityStandard;

  /// No description provided for @libraryDensityLarge.
  ///
  /// In en, this message translates to:
  /// **'Large'**
  String get libraryDensityLarge;

  /// No description provided for @libraryNoFilteredTitle.
  ///
  /// In en, this message translates to:
  /// **'No titles match active filters'**
  String get libraryNoFilteredTitle;

  /// No description provided for @libraryNoFilteredBody.
  ///
  /// In en, this message translates to:
  /// **'Try clearing one or more genre, year, resolution, HDR, or watched filters.'**
  String get libraryNoFilteredBody;

  /// No description provided for @libraryClearFilters.
  ///
  /// In en, this message translates to:
  /// **'Clear Filters'**
  String get libraryClearFilters;

  /// No description provided for @libraryLoadMore.
  ///
  /// In en, this message translates to:
  /// **'Load More'**
  String get libraryLoadMore;

  /// No description provided for @mediaActionAddToFavorites.
  ///
  /// In en, this message translates to:
  /// **'Add to Favorites'**
  String get mediaActionAddToFavorites;

  /// No description provided for @mediaActionRemoveFromFavorites.
  ///
  /// In en, this message translates to:
  /// **'Remove from Favorites'**
  String get mediaActionRemoveFromFavorites;

  /// No description provided for @mediaActionFavorite.
  ///
  /// In en, this message translates to:
  /// **'Favorite'**
  String get mediaActionFavorite;

  /// No description provided for @mediaActionFavorited.
  ///
  /// In en, this message translates to:
  /// **'Favorited'**
  String get mediaActionFavorited;

  /// No description provided for @mediaActionUnfavorite.
  ///
  /// In en, this message translates to:
  /// **'Unfavorite'**
  String get mediaActionUnfavorite;

  /// No description provided for @mediaActionMarkWatched.
  ///
  /// In en, this message translates to:
  /// **'Mark Watched'**
  String get mediaActionMarkWatched;

  /// No description provided for @mediaActionMarkUnwatched.
  ///
  /// In en, this message translates to:
  /// **'Mark Unwatched'**
  String get mediaActionMarkUnwatched;

  /// No description provided for @mediaActionFixMatch.
  ///
  /// In en, this message translates to:
  /// **'Fix Match'**
  String get mediaActionFixMatch;

  /// No description provided for @mediaActionEditMetadata.
  ///
  /// In en, this message translates to:
  /// **'Edit Metadata'**
  String get mediaActionEditMetadata;

  /// No description provided for @mediaActionMediaInfo.
  ///
  /// In en, this message translates to:
  /// **'Media Info'**
  String get mediaActionMediaInfo;

  /// No description provided for @mediaActionRefreshMetadata.
  ///
  /// In en, this message translates to:
  /// **'Refresh Metadata'**
  String get mediaActionRefreshMetadata;

  /// No description provided for @mediaActionWriteNfo.
  ///
  /// In en, this message translates to:
  /// **'Write NFO'**
  String get mediaActionWriteNfo;

  /// No description provided for @mediaActionStartOver.
  ///
  /// In en, this message translates to:
  /// **'Start Over'**
  String get mediaActionStartOver;

  /// No description provided for @mediaActionMore.
  ///
  /// In en, this message translates to:
  /// **'More Actions'**
  String get mediaActionMore;

  /// No description provided for @mediaActionDownloadSeason.
  ///
  /// In en, this message translates to:
  /// **'Download Entire Season'**
  String get mediaActionDownloadSeason;

  /// No description provided for @mediaSnackAddedFavorites.
  ///
  /// In en, this message translates to:
  /// **'Added to Favorites'**
  String get mediaSnackAddedFavorites;

  /// No description provided for @mediaSnackRemovedFavorites.
  ///
  /// In en, this message translates to:
  /// **'Removed from Favorites'**
  String get mediaSnackRemovedFavorites;

  /// No description provided for @mediaSnackMarkedWatched.
  ///
  /// In en, this message translates to:
  /// **'Marked as watched'**
  String get mediaSnackMarkedWatched;

  /// No description provided for @mediaSnackMarkedUnwatched.
  ///
  /// In en, this message translates to:
  /// **'Marked as unwatched'**
  String get mediaSnackMarkedUnwatched;

  /// No description provided for @mediaSnackMatched.
  ///
  /// In en, this message translates to:
  /// **'Matched: {title} ({provider} {id})'**
  String mediaSnackMatched(String title, String provider, String id);

  /// No description provided for @mediaSnackMetadataSaved.
  ///
  /// In en, this message translates to:
  /// **'Metadata changes saved'**
  String get mediaSnackMetadataSaved;

  /// No description provided for @mediaDetailEpisodesCount.
  ///
  /// In en, this message translates to:
  /// **'{count} Episodes'**
  String mediaDetailEpisodesCount(int count);

  /// No description provided for @mediaDetailVersionChip.
  ///
  /// In en, this message translates to:
  /// **'Version: {label}'**
  String mediaDetailVersionChip(String label);

  /// No description provided for @mediaDetailAudioChip.
  ///
  /// In en, this message translates to:
  /// **'Audio: {label}'**
  String mediaDetailAudioChip(String label);

  /// No description provided for @mediaDetailSubChip.
  ///
  /// In en, this message translates to:
  /// **'Sub: {label}'**
  String mediaDetailSubChip(String label);

  /// No description provided for @mediaRuntimeLessThanMin.
  ///
  /// In en, this message translates to:
  /// **'< 1m'**
  String get mediaRuntimeLessThanMin;

  /// No description provided for @mediaRuntimeHoursMins.
  ///
  /// In en, this message translates to:
  /// **'{hours}h {mins}m'**
  String mediaRuntimeHoursMins(int hours, int mins);

  /// No description provided for @mediaRuntimeHours.
  ///
  /// In en, this message translates to:
  /// **'{hours}h'**
  String mediaRuntimeHours(int hours);

  /// No description provided for @mediaRuntimeMins.
  ///
  /// In en, this message translates to:
  /// **'{mins}m'**
  String mediaRuntimeMins(int mins);

  /// No description provided for @mediaDetailSelectVersion.
  ///
  /// In en, this message translates to:
  /// **'Select Version'**
  String get mediaDetailSelectVersion;

  /// No description provided for @mediaDetailOfflinePreviewUnavailable.
  ///
  /// In en, this message translates to:
  /// **'Playback source unavailable in offline preview'**
  String get mediaDetailOfflinePreviewUnavailable;

  /// No description provided for @mediaDetailResolveFailed.
  ///
  /// In en, this message translates to:
  /// **'Failed to resolve playback: {error}'**
  String mediaDetailResolveFailed(String error);

  /// No description provided for @mediaDetailMarkedSeasonWatched.
  ///
  /// In en, this message translates to:
  /// **'Marked {count} episodes as watched'**
  String mediaDetailMarkedSeasonWatched(int count);

  /// No description provided for @mediaDetailMarkedSeasonUnwatched.
  ///
  /// In en, this message translates to:
  /// **'Marked {count} episodes as unwatched'**
  String mediaDetailMarkedSeasonUnwatched(int count);

  /// No description provided for @mediaDetailNfoExists.
  ///
  /// In en, this message translates to:
  /// **'NFO already exists: {path}'**
  String mediaDetailNfoExists(String path);

  /// No description provided for @mediaDetailNfoOverwrite.
  ///
  /// In en, this message translates to:
  /// **'Overwrite'**
  String get mediaDetailNfoOverwrite;

  /// No description provided for @mediaDetailNfoWritten.
  ///
  /// In en, this message translates to:
  /// **'NFO written: {path}'**
  String mediaDetailNfoWritten(String path);

  /// No description provided for @mediaDetailNfoFailed.
  ///
  /// In en, this message translates to:
  /// **'Failed to write NFO: {error}'**
  String mediaDetailNfoFailed(String error);

  /// No description provided for @mediaDetailSpecials.
  ///
  /// In en, this message translates to:
  /// **'Specials'**
  String get mediaDetailSpecials;

  /// No description provided for @mediaDetailSeasonNumber.
  ///
  /// In en, this message translates to:
  /// **'Season {season}'**
  String mediaDetailSeasonNumber(int season);

  /// No description provided for @mediaDetailSeasonMeteredBlocked.
  ///
  /// In en, this message translates to:
  /// **'Wi-Fi-only download blocked on metered network ({queued} queued)'**
  String mediaDetailSeasonMeteredBlocked(int queued);

  /// No description provided for @mediaDetailSeasonDownloadFailed.
  ///
  /// In en, this message translates to:
  /// **'Season download failed: {error}'**
  String mediaDetailSeasonDownloadFailed(String error);

  /// No description provided for @mediaDetailSeasonDownloadQueued.
  ///
  /// In en, this message translates to:
  /// **'Queued {queued} episodes from {seasonTag} for offline download'**
  String mediaDetailSeasonDownloadQueued(int queued, String seasonTag);

  /// No description provided for @mediaDetailNoUnwatchedPreload.
  ///
  /// In en, this message translates to:
  /// **'No unwatched episodes to preload'**
  String get mediaDetailNoUnwatchedPreload;

  /// No description provided for @mediaDetailPreloadQueued.
  ///
  /// In en, this message translates to:
  /// **'Queued {queued} unwatched episodes for offline download'**
  String mediaDetailPreloadQueued(int queued);

  /// No description provided for @mediaDetailMeteredBlocked.
  ///
  /// In en, this message translates to:
  /// **'Wi-Fi-only download blocked on metered network'**
  String get mediaDetailMeteredBlocked;

  /// No description provided for @mediaDetailPreloadFailed.
  ///
  /// In en, this message translates to:
  /// **'Failed to preload episodes: {error}'**
  String mediaDetailPreloadFailed(String error);

  /// No description provided for @mediaDetailOverview.
  ///
  /// In en, this message translates to:
  /// **'Overview'**
  String get mediaDetailOverview;

  /// No description provided for @mediaDetailShowLess.
  ///
  /// In en, this message translates to:
  /// **'Show less'**
  String get mediaDetailShowLess;

  /// No description provided for @mediaDetailShowMore.
  ///
  /// In en, this message translates to:
  /// **'Show more'**
  String get mediaDetailShowMore;

  /// No description provided for @mediaDetailEpisodesHeading.
  ///
  /// In en, this message translates to:
  /// **'Episodes'**
  String get mediaDetailEpisodesHeading;

  /// No description provided for @mediaDetailPreloadNext3.
  ///
  /// In en, this message translates to:
  /// **'Preload Next 3 Unwatched'**
  String get mediaDetailPreloadNext3;

  /// No description provided for @mediaDetailMarkSeasonWatched.
  ///
  /// In en, this message translates to:
  /// **'Mark Season Watched'**
  String get mediaDetailMarkSeasonWatched;

  /// No description provided for @mediaDetailMarkSeasonUnwatched.
  ///
  /// In en, this message translates to:
  /// **'Mark Season Unwatched'**
  String get mediaDetailMarkSeasonUnwatched;

  /// No description provided for @mediaDetailNoEpisodes.
  ///
  /// In en, this message translates to:
  /// **'No episodes found yet'**
  String get mediaDetailNoEpisodes;

  /// No description provided for @mediaDetailMoreLikeThis.
  ///
  /// In en, this message translates to:
  /// **'More Like This'**
  String get mediaDetailMoreLikeThis;

  /// No description provided for @mediaDetailStreamsHeading.
  ///
  /// In en, this message translates to:
  /// **'Media Streams & Subtitles'**
  String get mediaDetailStreamsHeading;

  /// No description provided for @mediaDetailVideoStreams.
  ///
  /// In en, this message translates to:
  /// **'Video'**
  String get mediaDetailVideoStreams;

  /// No description provided for @mediaDetailAudioStreams.
  ///
  /// In en, this message translates to:
  /// **'Audio'**
  String get mediaDetailAudioStreams;

  /// No description provided for @mediaDetailContainerSize.
  ///
  /// In en, this message translates to:
  /// **'Container: {container} · {size}'**
  String mediaDetailContainerSize(String container, String size);

  /// No description provided for @editMetaTitleEmptyError.
  ///
  /// In en, this message translates to:
  /// **'Title cannot be empty'**
  String get editMetaTitleEmptyError;

  /// No description provided for @editMetaInvalidYearError.
  ///
  /// In en, this message translates to:
  /// **'Enter a valid year (1888–2100)'**
  String get editMetaInvalidYearError;

  /// No description provided for @editMetaInvalidRatingError.
  ///
  /// In en, this message translates to:
  /// **'Rating must be between 0.0 and 10.0'**
  String get editMetaInvalidRatingError;

  /// No description provided for @editMetaInvalidTmdbError.
  ///
  /// In en, this message translates to:
  /// **'TMDB ID must be a positive integer'**
  String get editMetaInvalidTmdbError;

  /// No description provided for @editMetaInvalidImdbError.
  ///
  /// In en, this message translates to:
  /// **'Invalid IMDb ID format (e.g. tt1375666)'**
  String get editMetaInvalidImdbError;

  /// No description provided for @editMetaInvalidBangumiError.
  ///
  /// In en, this message translates to:
  /// **'Bangumi ID must be a positive integer'**
  String get editMetaInvalidBangumiError;

  /// No description provided for @editMetaWillBeCleared.
  ///
  /// In en, this message translates to:
  /// **'Will be cleared'**
  String get editMetaWillBeCleared;

  /// No description provided for @editMetaOriginalTitle.
  ///
  /// In en, this message translates to:
  /// **'Original Title'**
  String get editMetaOriginalTitle;

  /// No description provided for @editMetaRatingLabel.
  ///
  /// In en, this message translates to:
  /// **'Rating (0.0–10.0)'**
  String get editMetaRatingLabel;

  /// No description provided for @editMetaExternalIds.
  ///
  /// In en, this message translates to:
  /// **'External IDs'**
  String get editMetaExternalIds;

  /// No description provided for @editMetaExternalIdsHint.
  ///
  /// In en, this message translates to:
  /// **'Leave blank to keep current ID; toggle Clear to remove it.'**
  String get editMetaExternalIdsHint;

  /// No description provided for @editMetaSaveChanges.
  ///
  /// In en, this message translates to:
  /// **'Save Changes'**
  String get editMetaSaveChanges;

  /// No description provided for @fixMatchInvalidYearError.
  ///
  /// In en, this message translates to:
  /// **'Enter a valid 4-digit year (e.g. 2024)'**
  String get fixMatchInvalidYearError;

  /// No description provided for @fixMatchInvalidIdError.
  ///
  /// In en, this message translates to:
  /// **'Invalid ID format: enter a TMDB/Bangumi numeric ID or IMDb tt-ID'**
  String get fixMatchInvalidIdError;

  /// No description provided for @fixMatchDialogTitle.
  ///
  /// In en, this message translates to:
  /// **'Fix Match'**
  String get fixMatchDialogTitle;

  /// No description provided for @fixMatchSearchTitleTab.
  ///
  /// In en, this message translates to:
  /// **'Search Title'**
  String get fixMatchSearchTitleTab;

  /// No description provided for @fixMatchDirectIdTab.
  ///
  /// In en, this message translates to:
  /// **'Direct ID'**
  String get fixMatchDirectIdTab;

  /// No description provided for @fixMatchTitleField.
  ///
  /// In en, this message translates to:
  /// **'Title'**
  String get fixMatchTitleField;

  /// No description provided for @fixMatchNoCandidates.
  ///
  /// In en, this message translates to:
  /// **'No candidates matched. Switch to \"Direct ID\" to bind via TMDB, Bangumi, or IMDb ID.'**
  String get fixMatchNoCandidates;

  /// No description provided for @fixMatchSearchPrompt.
  ///
  /// In en, this message translates to:
  /// **'Search by custom title & year, or switch to Direct ID to bind directly.'**
  String get fixMatchSearchPrompt;

  /// No description provided for @fixMatchBindMatch.
  ///
  /// In en, this message translates to:
  /// **'Bind Match'**
  String get fixMatchBindMatch;

  /// No description provided for @fixMatchMetadataSource.
  ///
  /// In en, this message translates to:
  /// **'Metadata Source'**
  String get fixMatchMetadataSource;

  /// No description provided for @fixMatchPasteIdLabel.
  ///
  /// In en, this message translates to:
  /// **'Paste TMDB, Bangumi, or IMDb ID'**
  String get fixMatchPasteIdLabel;

  /// No description provided for @fixMatchIdHelperText.
  ///
  /// In en, this message translates to:
  /// **'Supports numeric IDs, tt1375666, or full TMDB / Bangumi / IMDb URLs.'**
  String get fixMatchIdHelperText;

  /// No description provided for @fixMatchBindAndRefresh.
  ///
  /// In en, this message translates to:
  /// **'Bind & Refresh'**
  String get fixMatchBindAndRefresh;

  /// No description provided for @mediaInfoPathCopied.
  ///
  /// In en, this message translates to:
  /// **'File path copied'**
  String get mediaInfoPathCopied;

  /// No description provided for @mediaInfoTitle.
  ///
  /// In en, this message translates to:
  /// **'Media Info'**
  String get mediaInfoTitle;

  /// No description provided for @mediaInfoVideoCount.
  ///
  /// In en, this message translates to:
  /// **'Video ({count})'**
  String mediaInfoVideoCount(int count);

  /// No description provided for @mediaInfoAudioCount.
  ///
  /// In en, this message translates to:
  /// **'Audio ({count})'**
  String mediaInfoAudioCount(int count);

  /// No description provided for @mediaInfoVersionsCount.
  ///
  /// In en, this message translates to:
  /// **'Files & Versions ({count})'**
  String mediaInfoVersionsCount(int count);

  /// No description provided for @mediaInfoFileSpec.
  ///
  /// In en, this message translates to:
  /// **'File Specification'**
  String get mediaInfoFileSpec;

  /// No description provided for @mediaInfoActiveBadge.
  ///
  /// In en, this message translates to:
  /// **'ACTIVE'**
  String get mediaInfoActiveBadge;

  /// No description provided for @mediaInfoCopied.
  ///
  /// In en, this message translates to:
  /// **'Copied'**
  String get mediaInfoCopied;

  /// No description provided for @mediaInfoCopyPath.
  ///
  /// In en, this message translates to:
  /// **'Copy Path'**
  String get mediaInfoCopyPath;

  /// No description provided for @mediaInfoSubtitlesCount.
  ///
  /// In en, this message translates to:
  /// **'Subtitles ({count})'**
  String mediaInfoSubtitlesCount(int count);

  /// No description provided for @mediaInfoNoSubtitles.
  ///
  /// In en, this message translates to:
  /// **'No embedded or external subtitles detected'**
  String get mediaInfoNoSubtitles;

  /// No description provided for @mediaInfoExternalBadge.
  ///
  /// In en, this message translates to:
  /// **'EXTERNAL'**
  String get mediaInfoExternalBadge;

  /// No description provided for @mediaInfoEmbeddedBadge.
  ///
  /// In en, this message translates to:
  /// **'EMBEDDED'**
  String get mediaInfoEmbeddedBadge;

  /// No description provided for @downloadsNoWatchedToClean.
  ///
  /// In en, this message translates to:
  /// **'No watched downloads to clean'**
  String get downloadsNoWatchedToClean;

  /// No description provided for @downloadsCleanedCount.
  ///
  /// In en, this message translates to:
  /// **'Cleaned {count} watched downloads'**
  String downloadsCleanedCount(int count);

  /// No description provided for @downloadsMeteredResumeBlocked.
  ///
  /// In en, this message translates to:
  /// **'Download blocked on metered network while Wi-Fi-only is enabled. Connect to Wi-Fi or turn off Wi-Fi-only to resume.'**
  String get downloadsMeteredResumeBlocked;

  /// No description provided for @downloadsMeteredPausedNotice.
  ///
  /// In en, this message translates to:
  /// **'Paused on metered network while Wi-Fi-only is enabled. Connect to Wi-Fi or turn off Wi-Fi-only to resume.'**
  String get downloadsMeteredPausedNotice;

  /// No description provided for @downloadsWifiOnlyToggle.
  ///
  /// In en, this message translates to:
  /// **'Download on Wi-Fi only'**
  String get downloadsWifiOnlyToggle;

  /// No description provided for @downloadsCleanWatchedBtn.
  ///
  /// In en, this message translates to:
  /// **'Auto-clean watched'**
  String get downloadsCleanWatchedBtn;

  /// No description provided for @downloadsAutoCleanWatchedToggle.
  ///
  /// In en, this message translates to:
  /// **'Auto-clean watched downloads'**
  String get downloadsAutoCleanWatchedToggle;

  /// No description provided for @downloadsAutoDownloadLabel.
  ///
  /// In en, this message translates to:
  /// **'Auto-download next unwatched'**
  String get downloadsAutoDownloadLabel;

  /// No description provided for @downloadsAutoDownloadNextCount.
  ///
  /// In en, this message translates to:
  /// **'Next {count}'**
  String downloadsAutoDownloadNextCount(int count);

  /// No description provided for @downloadsFilterActive.
  ///
  /// In en, this message translates to:
  /// **'Active'**
  String get downloadsFilterActive;

  /// No description provided for @downloadsFilterCompleted.
  ///
  /// In en, this message translates to:
  /// **'Completed'**
  String get downloadsFilterCompleted;

  /// No description provided for @searchCollectionsSection.
  ///
  /// In en, this message translates to:
  /// **'Collections'**
  String get searchCollectionsSection;

  /// No description provided for @searchPersonCreditsCount.
  ///
  /// In en, this message translates to:
  /// **'{count} titles'**
  String searchPersonCreditsCount(int count);

  /// No description provided for @searchRecentTitle.
  ///
  /// In en, this message translates to:
  /// **'Recent Searches'**
  String get searchRecentTitle;

  /// No description provided for @searchAllCount.
  ///
  /// In en, this message translates to:
  /// **'All ({count})'**
  String searchAllCount(int count);

  /// No description provided for @subtitleColorWhite.
  ///
  /// In en, this message translates to:
  /// **'White'**
  String get subtitleColorWhite;

  /// No description provided for @subtitleColorWarmYellow.
  ///
  /// In en, this message translates to:
  /// **'Warm Yellow'**
  String get subtitleColorWarmYellow;

  /// No description provided for @subtitleColorCyan.
  ///
  /// In en, this message translates to:
  /// **'Cyan'**
  String get subtitleColorCyan;

  /// No description provided for @subtitleColorAmber.
  ///
  /// In en, this message translates to:
  /// **'Amber'**
  String get subtitleColorAmber;

  /// No description provided for @subtitleAssOverrideNo.
  ///
  /// In en, this message translates to:
  /// **'No'**
  String get subtitleAssOverrideNo;

  /// No description provided for @subtitleAssOverrideScale.
  ///
  /// In en, this message translates to:
  /// **'Scale'**
  String get subtitleAssOverrideScale;

  /// No description provided for @subtitleAssOverrideForce.
  ///
  /// In en, this message translates to:
  /// **'Force'**
  String get subtitleAssOverrideForce;

  /// No description provided for @subtitleFontFamilyLabel.
  ///
  /// In en, this message translates to:
  /// **'Font Family'**
  String get subtitleFontFamilyLabel;

  /// No description provided for @subtitleFontDefault.
  ///
  /// In en, this message translates to:
  /// **'Default'**
  String get subtitleFontDefault;

  /// No description provided for @subtitleShadowOffset.
  ///
  /// In en, this message translates to:
  /// **'Shadow Offset'**
  String get subtitleShadowOffset;

  /// No description provided for @subtitleAssOverrideLabel.
  ///
  /// In en, this message translates to:
  /// **'ASS Style Override'**
  String get subtitleAssOverrideLabel;

  /// No description provided for @playerSettingsTitle.
  ///
  /// In en, this message translates to:
  /// **'Video, 4K HDR & Decoder'**
  String get playerSettingsTitle;

  /// No description provided for @playerSettingsAndroidRendererReopen.
  ///
  /// In en, this message translates to:
  /// **'Android Video Renderer (reopen video)'**
  String get playerSettingsAndroidRendererReopen;

  /// No description provided for @playerSettingsAspectFit.
  ///
  /// In en, this message translates to:
  /// **'Aspect Fit'**
  String get playerSettingsAspectFit;

  /// No description provided for @playerSettingsResetZoom.
  ///
  /// In en, this message translates to:
  /// **'Reset Zoom ({pct}%)'**
  String playerSettingsResetZoom(int pct);

  /// No description provided for @playerSettingsAspectRatio.
  ///
  /// In en, this message translates to:
  /// **'Aspect Ratio'**
  String get playerSettingsAspectRatio;

  /// No description provided for @playerSettingsPrevFrame.
  ///
  /// In en, this message translates to:
  /// **'Prev Frame (,)'**
  String get playerSettingsPrevFrame;

  /// No description provided for @playerSettingsNextFrame.
  ///
  /// In en, this message translates to:
  /// **'Next Frame (.)'**
  String get playerSettingsNextFrame;

  /// No description provided for @playerSettingsShadersLabel.
  ///
  /// In en, this message translates to:
  /// **'Anime4K / GLSL Shaders'**
  String get playerSettingsShadersLabel;

  /// No description provided for @playerSettingsCustomGlsl.
  ///
  /// In en, this message translates to:
  /// **'Custom .glsl'**
  String get playerSettingsCustomGlsl;

  /// No description provided for @playerSettingsShaderBypass4k.
  ///
  /// In en, this message translates to:
  /// **'Auto-bypass on 4K (apply to ≤1080p only)'**
  String get playerSettingsShaderBypass4k;

  /// No description provided for @playerSettingsPictureEq.
  ///
  /// In en, this message translates to:
  /// **'Video Picture EQ'**
  String get playerSettingsPictureEq;

  /// No description provided for @playerSettingsBrightness.
  ///
  /// In en, this message translates to:
  /// **'Brightness'**
  String get playerSettingsBrightness;

  /// No description provided for @playerSettingsContrast.
  ///
  /// In en, this message translates to:
  /// **'Contrast'**
  String get playerSettingsContrast;

  /// No description provided for @playerSettingsSaturation.
  ///
  /// In en, this message translates to:
  /// **'Saturation'**
  String get playerSettingsSaturation;

  /// No description provided for @playerSettingsGamma.
  ///
  /// In en, this message translates to:
  /// **'Gamma'**
  String get playerSettingsGamma;

  /// No description provided for @playerSettingsHue.
  ///
  /// In en, this message translates to:
  /// **'Hue'**
  String get playerSettingsHue;

  /// No description provided for @playerSettingsAudioSync.
  ///
  /// In en, this message translates to:
  /// **'Audio Sync'**
  String get playerSettingsAudioSync;

  /// No description provided for @playerSettingsSubtitleSync.
  ///
  /// In en, this message translates to:
  /// **'Subtitle Sync'**
  String get playerSettingsSubtitleSync;

  /// No description provided for @playerSettingsCustomizeSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Customize Subtitle Appearance'**
  String get playerSettingsCustomizeSubtitle;

  /// No description provided for @playerVideoFitContain.
  ///
  /// In en, this message translates to:
  /// **'Fit'**
  String get playerVideoFitContain;

  /// No description provided for @playerVideoFitCover.
  ///
  /// In en, this message translates to:
  /// **'Fill Crop'**
  String get playerVideoFitCover;

  /// No description provided for @playerVideoFitFill.
  ///
  /// In en, this message translates to:
  /// **'Stretch'**
  String get playerVideoFitFill;

  /// No description provided for @playerAspectFill.
  ///
  /// In en, this message translates to:
  /// **'Fill'**
  String get playerAspectFill;

  /// No description provided for @playerOsdDiscMenu.
  ///
  /// In en, this message translates to:
  /// **'Disc Menu (Ctrl+M)'**
  String get playerOsdDiscMenu;

  /// No description provided for @playerOsdChapters.
  ///
  /// In en, this message translates to:
  /// **'Chapters'**
  String get playerOsdChapters;

  /// No description provided for @playerOsdDanmakuShortcut.
  ///
  /// In en, this message translates to:
  /// **'Danmaku (D)'**
  String get playerOsdDanmakuShortcut;

  /// No description provided for @playerOsdDanmaku.
  ///
  /// In en, this message translates to:
  /// **'Danmaku'**
  String get playerOsdDanmaku;

  /// No description provided for @playerOsdScreenshotShortcut.
  ///
  /// In en, this message translates to:
  /// **'Screenshot (F12)'**
  String get playerOsdScreenshotShortcut;

  /// No description provided for @playerOsdScreenshot.
  ///
  /// In en, this message translates to:
  /// **'Screenshot'**
  String get playerOsdScreenshot;

  /// No description provided for @playerOsdProControlsFull.
  ///
  /// In en, this message translates to:
  /// **'Pro Controls (A-B / Rotate / DRC)'**
  String get playerOsdProControlsFull;

  /// No description provided for @playerOsdProControls.
  ///
  /// In en, this message translates to:
  /// **'Pro Controls'**
  String get playerOsdProControls;

  /// No description provided for @playerOsdMiniWindow.
  ///
  /// In en, this message translates to:
  /// **'Always-on-Top Mini Window'**
  String get playerOsdMiniWindow;

  /// No description provided for @playerOsdPip.
  ///
  /// In en, this message translates to:
  /// **'Picture-in-Picture'**
  String get playerOsdPip;

  /// No description provided for @playerOsdVideoShaders.
  ///
  /// In en, this message translates to:
  /// **'Video, HDR & Shaders'**
  String get playerOsdVideoShaders;

  /// No description provided for @playerOsdVideoDecoder.
  ///
  /// In en, this message translates to:
  /// **'Video & Decoder'**
  String get playerOsdVideoDecoder;

  /// No description provided for @playerOsdStatsHudShortcut.
  ///
  /// In en, this message translates to:
  /// **'Media Stats HUD (I / Tab)'**
  String get playerOsdStatsHudShortcut;

  /// No description provided for @playerOsdStatsHud.
  ///
  /// In en, this message translates to:
  /// **'Media Stats HUD'**
  String get playerOsdStatsHud;

  /// No description provided for @playerOsdLockScreenShortcut.
  ///
  /// In en, this message translates to:
  /// **'Lock Screen (L)'**
  String get playerOsdLockScreenShortcut;

  /// No description provided for @playerOsdLockScreen.
  ///
  /// In en, this message translates to:
  /// **'Lock Screen'**
  String get playerOsdLockScreen;

  /// No description provided for @playerOsdMore.
  ///
  /// In en, this message translates to:
  /// **'More'**
  String get playerOsdMore;

  /// No description provided for @playerOsdSkipOp.
  ///
  /// In en, this message translates to:
  /// **'+85s OP'**
  String get playerOsdSkipOp;

  /// No description provided for @playerOsdFitToScreen.
  ///
  /// In en, this message translates to:
  /// **'Fit to Screen'**
  String get playerOsdFitToScreen;

  /// No description provided for @playerOsdCropToFill.
  ///
  /// In en, this message translates to:
  /// **'Crop to Fill'**
  String get playerOsdCropToFill;

  /// No description provided for @playerOsdFullscreenShortcut.
  ///
  /// In en, this message translates to:
  /// **'Fullscreen (F)'**
  String get playerOsdFullscreenShortcut;

  /// No description provided for @playerOsdExitFullscreenShortcut.
  ///
  /// In en, this message translates to:
  /// **'Exit Fullscreen (F)'**
  String get playerOsdExitFullscreenShortcut;

  /// No description provided for @playerTrackDefault.
  ///
  /// In en, this message translates to:
  /// **'Default'**
  String get playerTrackDefault;

  /// No description provided for @playerTrackForced.
  ///
  /// In en, this message translates to:
  /// **'Forced'**
  String get playerTrackForced;

  /// No description provided for @playerLangAutoLocale.
  ///
  /// In en, this message translates to:
  /// **'Auto (App Locale)'**
  String get playerLangAutoLocale;

  /// No description provided for @playerLangOriginal.
  ///
  /// In en, this message translates to:
  /// **'Original'**
  String get playerLangOriginal;

  /// No description provided for @playerSubtitlesOff.
  ///
  /// In en, this message translates to:
  /// **'Subtitles Off'**
  String get playerSubtitlesOff;

  /// No description provided for @playerRemoteJump.
  ///
  /// In en, this message translates to:
  /// **'Jump {text}'**
  String playerRemoteJump(String text);

  /// No description provided for @playerOnlineSubtitleLoaded.
  ///
  /// In en, this message translates to:
  /// **'Online Subtitle Loaded'**
  String get playerOnlineSubtitleLoaded;

  /// No description provided for @playerDiscFallbackTitle.
  ///
  /// In en, this message translates to:
  /// **'Disc menu unavailable — playing main title'**
  String get playerDiscFallbackTitle;

  /// No description provided for @playerDiscFallbackSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Check Blu-ray runtime in Settings or use disc icon for titles & chapters'**
  String get playerDiscFallbackSubtitle;

  /// No description provided for @playerPlaybackError.
  ///
  /// In en, this message translates to:
  /// **'Playback error: {error}'**
  String playerPlaybackError(String error);

  /// No description provided for @playerErrorExit.
  ///
  /// In en, this message translates to:
  /// **'Exit'**
  String get playerErrorExit;

  /// No description provided for @engineLibassAndroidHint.
  ///
  /// In en, this message translates to:
  /// **'Android: /system/fonts + embedded fonts'**
  String get engineLibassAndroidHint;

  /// No description provided for @enginePreferredAudioLang.
  ///
  /// In en, this message translates to:
  /// **'Preferred Audio Language'**
  String get enginePreferredAudioLang;

  /// No description provided for @enginePreferredSubLang.
  ///
  /// In en, this message translates to:
  /// **'Preferred Subtitle Language'**
  String get enginePreferredSubLang;

  /// No description provided for @engineAutoForcedSubTitle.
  ///
  /// In en, this message translates to:
  /// **'Auto-select Forced Subtitles'**
  String get engineAutoForcedSubTitle;

  /// No description provided for @engineAutoForcedSubSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Enable forced/signs tracks when audio matches preferred language'**
  String get engineAutoForcedSubSubtitle;

  /// No description provided for @enginePreferSdhTitle.
  ///
  /// In en, this message translates to:
  /// **'Prefer SDH / Closed Captions'**
  String get enginePreferSdhTitle;

  /// No description provided for @enginePreferSdhSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Prefer hearing-impaired (SDH/CC) subtitle tracks when available'**
  String get enginePreferSdhSubtitle;

  /// No description provided for @engineRememberSpeedTitle.
  ///
  /// In en, this message translates to:
  /// **'Remember Playback Speed'**
  String get engineRememberSpeedTitle;

  /// No description provided for @engineRememberSpeedSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Restore last playback speed across videos and episodes'**
  String get engineRememberSpeedSubtitle;

  /// No description provided for @scrobblerTraktClientSecret.
  ///
  /// In en, this message translates to:
  /// **'Trakt Client Secret'**
  String get scrobblerTraktClientSecret;

  /// No description provided for @scrobblerSimklClientId.
  ///
  /// In en, this message translates to:
  /// **'Simkl Client ID'**
  String get scrobblerSimklClientId;

  /// No description provided for @scrobblerSimklAccessToken.
  ///
  /// In en, this message translates to:
  /// **'Simkl Access Token'**
  String get scrobblerSimklAccessToken;

  /// No description provided for @scrobblerTraktSyncHistoryBtn.
  ///
  /// In en, this message translates to:
  /// **'Sync Trakt Watched History'**
  String get scrobblerTraktSyncHistoryBtn;

  /// No description provided for @scrobblerTraktSyncSummary.
  ///
  /// In en, this message translates to:
  /// **'Trakt sync complete: {pulled} pulled, {matched} matched, {updated} updated'**
  String scrobblerTraktSyncSummary(int pulled, int matched, int updated);

  /// No description provided for @syncAutoSyncTitle.
  ///
  /// In en, this message translates to:
  /// **'Auto-sync on launch, resume & playback stop'**
  String get syncAutoSyncTitle;

  /// No description provided for @syncAutoSyncSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Runs silently when sync is enabled (30s cooldown)'**
  String get syncAutoSyncSubtitle;

  /// No description provided for @syncAutoSyncRunning.
  ///
  /// In en, this message translates to:
  /// **'Auto-syncing in background…'**
  String get syncAutoSyncRunning;

  /// No description provided for @syncAutoSyncError.
  ///
  /// In en, this message translates to:
  /// **'Auto-sync error: {error}'**
  String syncAutoSyncError(String error);

  /// No description provided for @syncAutoSyncLast.
  ///
  /// In en, this message translates to:
  /// **'Last auto-sync: {time}'**
  String syncAutoSyncLast(String time);

  /// No description provided for @sourcesSpeedTest.
  ///
  /// In en, this message translates to:
  /// **'Speed Test'**
  String get sourcesSpeedTest;

  /// No description provided for @sourcesScanModeLabel.
  ///
  /// In en, this message translates to:
  /// **'Scan Mode'**
  String get sourcesScanModeLabel;

  /// No description provided for @sourcesChangeScanModeTooltip.
  ///
  /// In en, this message translates to:
  /// **'Change Scan Mode'**
  String get sourcesChangeScanModeTooltip;

  /// No description provided for @sourcesScanModeAll.
  ///
  /// In en, this message translates to:
  /// **'Scan All'**
  String get sourcesScanModeAll;

  /// No description provided for @sourcesScanModeSelected.
  ///
  /// In en, this message translates to:
  /// **'Selected Folders'**
  String get sourcesScanModeSelected;

  /// No description provided for @sourcesScanModeBrowseOnly.
  ///
  /// In en, this message translates to:
  /// **'Browse Only'**
  String get sourcesScanModeBrowseOnly;

  /// No description provided for @sourcesScanModeBrowseOnlyLong.
  ///
  /// In en, this message translates to:
  /// **'Browse Only / On-Demand'**
  String get sourcesScanModeBrowseOnlyLong;

  /// No description provided for @sourcesScanModeChanged.
  ///
  /// In en, this message translates to:
  /// **'{name} scan mode set to: {mode}'**
  String sourcesScanModeChanged(String name, String mode);

  /// No description provided for @speedTestDialogTitle.
  ///
  /// In en, this message translates to:
  /// **'Speed Test · {name}'**
  String speedTestDialogTitle(String name);

  /// No description provided for @speedTestBenchmarking.
  ///
  /// In en, this message translates to:
  /// **'Benchmarking sequential read throughput…'**
  String get speedTestBenchmarking;

  /// No description provided for @speedTestReadinessRemux4k.
  ///
  /// In en, this message translates to:
  /// **'4K HDR Remux Ready (>= 100 Mbps)'**
  String get speedTestReadinessRemux4k;

  /// No description provided for @speedTestReadinessStream4k.
  ///
  /// In en, this message translates to:
  /// **'4K Stream Ready (>= 35 Mbps)'**
  String get speedTestReadinessStream4k;

  /// No description provided for @speedTestReadinessHd1080p.
  ///
  /// In en, this message translates to:
  /// **'1080p HD Ready (>= 12 Mbps)'**
  String get speedTestReadinessHd1080p;

  /// No description provided for @speedTestReadinessLow.
  ///
  /// In en, this message translates to:
  /// **'Low Bandwidth (< 12 Mbps)'**
  String get speedTestReadinessLow;

  /// No description provided for @speedTestFirstByteLatency.
  ///
  /// In en, this message translates to:
  /// **'First-byte Latency'**
  String get speedTestFirstByteLatency;

  /// No description provided for @speedTestSampleSize.
  ///
  /// In en, this message translates to:
  /// **'Sample Size'**
  String get speedTestSampleSize;

  /// No description provided for @speedTestElapsedTime.
  ///
  /// In en, this message translates to:
  /// **'Elapsed Time'**
  String get speedTestElapsedTime;

  /// No description provided for @speedTestTestedPath.
  ///
  /// In en, this message translates to:
  /// **'Tested Path'**
  String get speedTestTestedPath;

  /// No description provided for @speedTestRunAgain.
  ///
  /// In en, this message translates to:
  /// **'Run Again'**
  String get speedTestRunAgain;

  /// No description provided for @serverRemoteUrlLabel.
  ///
  /// In en, this message translates to:
  /// **'Remote / Tailscale URL (optional)'**
  String get serverRemoteUrlLabel;

  /// No description provided for @serverBackupUrlLabel.
  ///
  /// In en, this message translates to:
  /// **'Backup URL #{index}'**
  String serverBackupUrlLabel(int index);

  /// No description provided for @serverRemoveUrlTooltip.
  ///
  /// In en, this message translates to:
  /// **'Remove URL'**
  String get serverRemoveUrlTooltip;

  /// No description provided for @serverAddUrlBtn.
  ///
  /// In en, this message translates to:
  /// **'Add another Home/Away URL'**
  String get serverAddUrlBtn;

  /// No description provided for @connectRoleDesktop.
  ///
  /// In en, this message translates to:
  /// **'Desktop'**
  String get connectRoleDesktop;

  /// No description provided for @connectRoleTablet.
  ///
  /// In en, this message translates to:
  /// **'Tablet'**
  String get connectRoleTablet;

  /// No description provided for @connectRoleTv.
  ///
  /// In en, this message translates to:
  /// **'TV'**
  String get connectRoleTv;

  /// No description provided for @connectRoleMobile.
  ///
  /// In en, this message translates to:
  /// **'Mobile'**
  String get connectRoleMobile;

  /// No description provided for @connectRemoteTouchpad.
  ///
  /// In en, this message translates to:
  /// **'Touchpad'**
  String get connectRemoteTouchpad;

  /// No description provided for @connectRemoteDpad.
  ///
  /// In en, this message translates to:
  /// **'D-Pad'**
  String get connectRemoteDpad;

  /// No description provided for @connectRemoteTouchpadHint.
  ///
  /// In en, this message translates to:
  /// **'Tap: Play/Pause · Swipe: Seek / Volume · 2x Tap: Fullscreen'**
  String get connectRemoteTouchpadHint;

  /// No description provided for @connectRemoteFullscreen.
  ///
  /// In en, this message translates to:
  /// **'Fullscreen'**
  String get connectRemoteFullscreen;

  /// No description provided for @connectRemoteVolUpShort.
  ///
  /// In en, this message translates to:
  /// **'Vol +'**
  String get connectRemoteVolUpShort;

  /// No description provided for @connectRemoteVolDownShort.
  ///
  /// In en, this message translates to:
  /// **'Vol -'**
  String get connectRemoteVolDownShort;

  /// No description provided for @connectRemoteDpadUp.
  ///
  /// In en, this message translates to:
  /// **'Up'**
  String get connectRemoteDpadUp;

  /// No description provided for @connectRemoteDpadDown.
  ///
  /// In en, this message translates to:
  /// **'Down'**
  String get connectRemoteDpadDown;

  /// No description provided for @connectRemoteDpadLeft.
  ///
  /// In en, this message translates to:
  /// **'Left'**
  String get connectRemoteDpadLeft;

  /// No description provided for @connectRemoteDpadRight.
  ///
  /// In en, this message translates to:
  /// **'Right'**
  String get connectRemoteDpadRight;

  /// No description provided for @connectRemoteMenuInfo.
  ///
  /// In en, this message translates to:
  /// **'Menu / Info'**
  String get connectRemoteMenuInfo;

  /// No description provided for @connectRemoteNextTrack.
  ///
  /// In en, this message translates to:
  /// **'Next Track'**
  String get connectRemoteNextTrack;

  /// No description provided for @connectRemoteSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Subtitle'**
  String get connectRemoteSubtitle;

  /// No description provided for @connectRemoteCycle.
  ///
  /// In en, this message translates to:
  /// **'Cycle'**
  String get connectRemoteCycle;

  /// No description provided for @connectRemoteToggle.
  ///
  /// In en, this message translates to:
  /// **'Toggle'**
  String get connectRemoteToggle;

  /// No description provided for @connectRemoteKeyboard.
  ///
  /// In en, this message translates to:
  /// **'Keyboard'**
  String get connectRemoteKeyboard;

  /// No description provided for @connectRemoteJumpText.
  ///
  /// In en, this message translates to:
  /// **'Jump / Text'**
  String get connectRemoteJumpText;

  /// No description provided for @connectRemoteSwitchDevice.
  ///
  /// In en, this message translates to:
  /// **'Switch Device'**
  String get connectRemoteSwitchDevice;

  /// No description provided for @connectRemotePrevEpisode.
  ///
  /// In en, this message translates to:
  /// **'Previous Episode'**
  String get connectRemotePrevEpisode;

  /// No description provided for @connectRemoteNextEpisode.
  ///
  /// In en, this message translates to:
  /// **'Next Episode'**
  String get connectRemoteNextEpisode;

  /// No description provided for @connectRemotePrevious.
  ///
  /// In en, this message translates to:
  /// **'Previous'**
  String get connectRemotePrevious;

  /// No description provided for @connectRemoteNext.
  ///
  /// In en, this message translates to:
  /// **'Next'**
  String get connectRemoteNext;

  /// No description provided for @connectRemoteRewind10.
  ///
  /// In en, this message translates to:
  /// **'Rewind 10s'**
  String get connectRemoteRewind10;

  /// No description provided for @connectRemoteForward30.
  ///
  /// In en, this message translates to:
  /// **'Forward 30s'**
  String get connectRemoteForward30;

  /// No description provided for @connectRemoteMute.
  ///
  /// In en, this message translates to:
  /// **'Mute'**
  String get connectRemoteMute;

  /// No description provided for @connectRemoteVolDown.
  ///
  /// In en, this message translates to:
  /// **'Volume Down'**
  String get connectRemoteVolDown;

  /// No description provided for @connectRemoteVolUp.
  ///
  /// In en, this message translates to:
  /// **'Volume Up'**
  String get connectRemoteVolUp;

  /// No description provided for @connectRemoteKeyboardTitle.
  ///
  /// In en, this message translates to:
  /// **'Remote Keyboard & Jump'**
  String get connectRemoteKeyboardTitle;

  /// No description provided for @connectRemoteKeyboardLabel.
  ///
  /// In en, this message translates to:
  /// **'Timestamp (e.g. 12:30) or text'**
  String get connectRemoteKeyboardLabel;

  /// No description provided for @connectRemoteKeyboardHint.
  ///
  /// In en, this message translates to:
  /// **'12:30, 1:05:00, or search text'**
  String get connectRemoteKeyboardHint;

  /// No description provided for @connectRemoteSend.
  ///
  /// In en, this message translates to:
  /// **'Send'**
  String get connectRemoteSend;

  /// No description provided for @connectRemoteAudioTrack.
  ///
  /// In en, this message translates to:
  /// **'Audio Track'**
  String get connectRemoteAudioTrack;

  /// No description provided for @connectRemoteVolumeHint.
  ///
  /// In en, this message translates to:
  /// **'Volume {pct}%'**
  String connectRemoteVolumeHint(int pct);

  /// No description provided for @connectRemoteSpeedHint.
  ///
  /// In en, this message translates to:
  /// **'Speed {speed}'**
  String connectRemoteSpeedHint(String speed);

  /// No description provided for @connectRemoteSeekHint.
  ///
  /// In en, this message translates to:
  /// **'Seek {time}'**
  String connectRemoteSeekHint(String time);

  /// No description provided for @connectRemoteSentHint.
  ///
  /// In en, this message translates to:
  /// **'Sent: {text}'**
  String connectRemoteSentHint(String text);

  /// No description provided for @connectRemotePhoneRemote.
  ///
  /// In en, this message translates to:
  /// **'Phone Remote'**
  String get connectRemotePhoneRemote;

  /// No description provided for @connectRemoteFullScreenPad.
  ///
  /// In en, this message translates to:
  /// **'Full-Screen Pad'**
  String get connectRemoteFullScreenPad;

  /// No description provided for @connectRemoteOnScreen.
  ///
  /// In en, this message translates to:
  /// **'On Screen · {title}'**
  String connectRemoteOnScreen(String title);

  /// No description provided for @connectRemotePanelSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Touchpad · D-Pad · Cinema Controls'**
  String get connectRemotePanelSubtitle;

  /// No description provided for @connectRemoteQuickPlayPause.
  ///
  /// In en, this message translates to:
  /// **'Quick Play / Pause'**
  String get connectRemoteQuickPlayPause;

  /// No description provided for @connectRemoteInputReceived.
  ///
  /// In en, this message translates to:
  /// **'Remote input: {text}'**
  String connectRemoteInputReceived(String text);

  /// No description provided for @engineBackgroundAudioTitle.
  ///
  /// In en, this message translates to:
  /// **'Background Audio Playback'**
  String get engineBackgroundAudioTitle;

  /// No description provided for @engineBackgroundAudioSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Keep audio playing when leaving the app, with lock-screen, Bluetooth & OS media controls'**
  String get engineBackgroundAudioSubtitle;

  /// No description provided for @engineAfrTitle.
  ///
  /// In en, this message translates to:
  /// **'24p Auto Frame-Rate Matching (AFR)'**
  String get engineAfrTitle;

  /// No description provided for @engineAfrSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Match display refresh rate to video fps (e.g. 23.976fps → 47.95/24Hz) to eliminate 3:2 judder'**
  String get engineAfrSubtitle;

  /// No description provided for @engineAfrAllowNonSeamlessTitle.
  ///
  /// In en, this message translates to:
  /// **'Allow non-seamless mode switch'**
  String get engineAfrAllowNonSeamlessTitle;

  /// No description provided for @engineAfrAllowNonSeamlessSubtitle.
  ///
  /// In en, this message translates to:
  /// **'May cause a brief HDMI or screen blink when switching modes'**
  String get engineAfrAllowNonSeamlessSubtitle;

  /// No description provided for @playerTabletopMode.
  ///
  /// In en, this message translates to:
  /// **'Tabletop Mode'**
  String get playerTabletopMode;

  /// No description provided for @playerExitTabletopMode.
  ///
  /// In en, this message translates to:
  /// **'Exit Tabletop Mode'**
  String get playerExitTabletopMode;

  /// No description provided for @playerVideoFitCropShort.
  ///
  /// In en, this message translates to:
  /// **'Crop'**
  String get playerVideoFitCropShort;

  /// No description provided for @playerTabletopPictureEq.
  ///
  /// In en, this message translates to:
  /// **'Picture EQ'**
  String get playerTabletopPictureEq;

  /// No description provided for @playerTabletopResetEq.
  ///
  /// In en, this message translates to:
  /// **'Reset EQ'**
  String get playerTabletopResetEq;

  /// No description provided for @playerTabletopNoAudioTracks.
  ///
  /// In en, this message translates to:
  /// **'No audio tracks available'**
  String get playerTabletopNoAudioTracks;

  /// No description provided for @playerTabletopNoChapters.
  ///
  /// In en, this message translates to:
  /// **'No chapters in this video'**
  String get playerTabletopNoChapters;

  /// No description provided for @playerTabletopSingleVideo.
  ///
  /// In en, this message translates to:
  /// **'Single video playback'**
  String get playerTabletopSingleVideo;

  /// No description provided for @serverDirectModeTitle.
  ///
  /// In en, this message translates to:
  /// **'Direct Mode (Zero-Index)'**
  String get serverDirectModeTitle;

  /// No description provided for @serverDirectModeBadge.
  ///
  /// In en, this message translates to:
  /// **'ZERO-INDEX'**
  String get serverDirectModeBadge;

  /// No description provided for @serverDirectModeSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Instant live browsing & search for large Jellyfin/Emby/Plex libraries without local scanning'**
  String get serverDirectModeSubtitle;

  /// No description provided for @serverAddBrowse.
  ///
  /// In en, this message translates to:
  /// **'Add & Browse'**
  String get serverAddBrowse;

  /// No description provided for @sourcesScanModeDirect.
  ///
  /// In en, this message translates to:
  /// **'Direct Mode'**
  String get sourcesScanModeDirect;

  /// No description provided for @sourcesBrowseDirectBtn.
  ///
  /// In en, this message translates to:
  /// **'Browse Direct'**
  String get sourcesBrowseDirectBtn;

  /// No description provided for @sourcesSavedSourcesHeading.
  ///
  /// In en, this message translates to:
  /// **'Saved Sources'**
  String get sourcesSavedSourcesHeading;

  /// No description provided for @sourcesQuickMenuBadge.
  ///
  /// In en, this message translates to:
  /// **'QUICK MENU'**
  String get sourcesQuickMenuBadge;

  /// No description provided for @sourcesDirectModeHint.
  ///
  /// In en, this message translates to:
  /// **'Live Zero-Index · No local scan required'**
  String get sourcesDirectModeHint;

  /// No description provided for @directSearchHint.
  ///
  /// In en, this message translates to:
  /// **'Search {name} directly...'**
  String directSearchHint(String name);

  /// No description provided for @directClearSearch.
  ///
  /// In en, this message translates to:
  /// **'Clear search'**
  String get directClearSearch;

  /// No description provided for @directConnectedTitle.
  ///
  /// In en, this message translates to:
  /// **'Connected in Direct Mode'**
  String get directConnectedTitle;

  /// No description provided for @directConnectedSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Select a library above or search to browse your server live.'**
  String get directConnectedSubtitle;

  /// No description provided for @directResultsCount.
  ///
  /// In en, this message translates to:
  /// **'{count} results'**
  String directResultsCount(int count);

  /// No description provided for @directItemsCount.
  ///
  /// In en, this message translates to:
  /// **'{count} items'**
  String directItemsCount(int count);

  /// No description provided for @directSortBy.
  ///
  /// In en, this message translates to:
  /// **'Sort by'**
  String get directSortBy;

  /// No description provided for @directSortTitleAsc.
  ///
  /// In en, this message translates to:
  /// **'Title A–Z'**
  String get directSortTitleAsc;

  /// No description provided for @directSortTitleDesc.
  ///
  /// In en, this message translates to:
  /// **'Title Z–A'**
  String get directSortTitleDesc;

  /// No description provided for @directNoMatchingItems.
  ///
  /// In en, this message translates to:
  /// **'No matching items on {name}'**
  String directNoMatchingItems(String name);

  /// No description provided for @directNoItemsInView.
  ///
  /// In en, this message translates to:
  /// **'No items in this view'**
  String get directNoItemsInView;

  /// No description provided for @directLoading.
  ///
  /// In en, this message translates to:
  /// **'Loading...'**
  String get directLoading;

  /// No description provided for @directServerRequestFailed.
  ///
  /// In en, this message translates to:
  /// **'Server request failed'**
  String get directServerRequestFailed;

  /// No description provided for @directItemFallbackTitle.
  ///
  /// In en, this message translates to:
  /// **'Direct Item'**
  String get directItemFallbackTitle;

  /// No description provided for @directUpdateWatchedFailed.
  ///
  /// In en, this message translates to:
  /// **'Failed to update watched state: {error}'**
  String directUpdateWatchedFailed(String error);

  /// No description provided for @directUpdateFavoriteFailed.
  ///
  /// In en, this message translates to:
  /// **'Failed to update favorite state: {error}'**
  String directUpdateFavoriteFailed(String error);

  /// No description provided for @directStartPlaybackFailed.
  ///
  /// In en, this message translates to:
  /// **'Unable to start playback: {error}'**
  String directStartPlaybackFailed(String error);

  /// No description provided for @directWatchedBadge.
  ///
  /// In en, this message translates to:
  /// **'WATCHED'**
  String get directWatchedBadge;

  /// No description provided for @directChaptersCount.
  ///
  /// In en, this message translates to:
  /// **'{count} Chapters'**
  String directChaptersCount(int count);

  /// No description provided for @directIntroSkipBadge.
  ///
  /// In en, this message translates to:
  /// **'Intro Skip'**
  String get directIntroSkipBadge;

  /// No description provided for @directResumeAt.
  ///
  /// In en, this message translates to:
  /// **'Resume · {time}'**
  String directResumeAt(String time);

  /// No description provided for @directPlayEpisode.
  ///
  /// In en, this message translates to:
  /// **'Play {code}'**
  String directPlayEpisode(String code);

  /// No description provided for @directResumeEpisodeAt.
  ///
  /// In en, this message translates to:
  /// **'Resume {code} · {time}'**
  String directResumeEpisodeAt(String code, String time);

  /// No description provided for @directRemoveFavorite.
  ///
  /// In en, this message translates to:
  /// **'Remove Favorite'**
  String get directRemoveFavorite;

  /// No description provided for @directReadMore.
  ///
  /// In en, this message translates to:
  /// **'Read more'**
  String get directReadMore;

  /// No description provided for @directMediaTracks.
  ///
  /// In en, this message translates to:
  /// **'Media Tracks'**
  String get directMediaTracks;

  /// No description provided for @directPlayEpisodeTooltip.
  ///
  /// In en, this message translates to:
  /// **'Play episode'**
  String get directPlayEpisodeTooltip;

  /// No description provided for @directLoadItemFailed.
  ///
  /// In en, this message translates to:
  /// **'Failed to load item details'**
  String get directLoadItemFailed;

  /// No description provided for @navCompactRail.
  ///
  /// In en, this message translates to:
  /// **'Compact Rail'**
  String get navCompactRail;

  /// No description provided for @navExpandRail.
  ///
  /// In en, this message translates to:
  /// **'Expand Rail'**
  String get navExpandRail;

  /// No description provided for @navOpenUrlShortcut.
  ///
  /// In en, this message translates to:
  /// **'Open URL (Ctrl+U)'**
  String get navOpenUrlShortcut;

  /// No description provided for @navToolsTooltip.
  ///
  /// In en, this message translates to:
  /// **'Tools'**
  String get navToolsTooltip;

  /// No description provided for @workbenchTitle.
  ///
  /// In en, this message translates to:
  /// **'Match Workbench'**
  String get workbenchTitle;

  /// No description provided for @workbenchSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Smart-parse messy NAS paths, pick exact matches, and export Kodi/TMM .nfo'**
  String get workbenchSubtitle;

  /// No description provided for @workbenchSourceLabel.
  ///
  /// In en, this message translates to:
  /// **'Source'**
  String get workbenchSourceLabel;

  /// No description provided for @workbenchAllSources.
  ///
  /// In en, this message translates to:
  /// **'All Sources'**
  String get workbenchAllSources;

  /// No description provided for @workbenchFilterUnmatched.
  ///
  /// In en, this message translates to:
  /// **'Unmatched'**
  String get workbenchFilterUnmatched;

  /// No description provided for @workbenchFilterPendingReview.
  ///
  /// In en, this message translates to:
  /// **'Pending Review'**
  String get workbenchFilterPendingReview;

  /// No description provided for @workbenchFilterMissingPoster.
  ///
  /// In en, this message translates to:
  /// **'Missing Poster'**
  String get workbenchFilterMissingPoster;

  /// No description provided for @workbenchFilterAll.
  ///
  /// In en, this message translates to:
  /// **'All'**
  String get workbenchFilterAll;

  /// No description provided for @workbenchStatusMatched.
  ///
  /// In en, this message translates to:
  /// **'Matched'**
  String get workbenchStatusMatched;

  /// No description provided for @workbenchSmartAutoScrape.
  ///
  /// In en, this message translates to:
  /// **'Smart Auto-Scrape'**
  String get workbenchSmartAutoScrape;

  /// No description provided for @workbenchBatchExportNfo.
  ///
  /// In en, this message translates to:
  /// **'Batch Export .nfo'**
  String get workbenchBatchExportNfo;

  /// No description provided for @workbenchWriteNfoToggle.
  ///
  /// In en, this message translates to:
  /// **'Write .nfo'**
  String get workbenchWriteNfoToggle;

  /// No description provided for @workbenchExportNfo.
  ///
  /// In en, this message translates to:
  /// **'Export .nfo'**
  String get workbenchExportNfo;

  /// No description provided for @workbenchAccept.
  ///
  /// In en, this message translates to:
  /// **'Accept'**
  String get workbenchAccept;

  /// No description provided for @workbenchDismiss.
  ///
  /// In en, this message translates to:
  /// **'Dismiss'**
  String get workbenchDismiss;

  /// No description provided for @workbenchPickMatch.
  ///
  /// In en, this message translates to:
  /// **'Pick Match'**
  String get workbenchPickMatch;

  /// No description provided for @workbenchOpenButton.
  ///
  /// In en, this message translates to:
  /// **'Open Match Workbench'**
  String get workbenchOpenButton;

  /// No description provided for @workbenchEmpty.
  ///
  /// In en, this message translates to:
  /// **'No items need match review in this view'**
  String get workbenchEmpty;

  /// No description provided for @workbenchSmartScrapeSummary.
  ///
  /// In en, this message translates to:
  /// **'Smart scrape complete: {processed} processed, {autoApplied} matched, {pendingReview} pending, {noMatch} unmatched'**
  String workbenchSmartScrapeSummary(
    int processed,
    int autoApplied,
    int pendingReview,
    int noMatch,
  );

  /// No description provided for @workbenchSmartScrapeNfoSuffix.
  ///
  /// In en, this message translates to:
  /// **', {count} .nfo written'**
  String workbenchSmartScrapeNfoSuffix(int count);

  /// No description provided for @workbenchBatchNfoSummary.
  ///
  /// In en, this message translates to:
  /// **'Batch .nfo export complete: {written} written, {skipped} skipped, {episodesWritten} episodes, {artworkWritten} artwork'**
  String workbenchBatchNfoSummary(
    int written,
    int skipped,
    int episodesWritten,
    int artworkWritten,
  );

  /// No description provided for @workbenchMatchApplied.
  ///
  /// In en, this message translates to:
  /// **'Match applied: {title}'**
  String workbenchMatchApplied(String title);

  /// No description provided for @workbenchMatchUpdated.
  ///
  /// In en, this message translates to:
  /// **'Updated match: {title}'**
  String workbenchMatchUpdated(String title);

  /// No description provided for @workbenchExportedNfo.
  ///
  /// In en, this message translates to:
  /// **'Exported .nfo: {path}'**
  String workbenchExportedNfo(String path);

  /// No description provided for @fixMatchApplyToSeries.
  ///
  /// In en, this message translates to:
  /// **'Apply to whole series'**
  String get fixMatchApplyToSeries;

  /// No description provided for @fixMatchWriteNfoArtwork.
  ///
  /// In en, this message translates to:
  /// **'Write Kodi/TMM .nfo + artwork'**
  String get fixMatchWriteNfoArtwork;

  /// No description provided for @healthBatchScrapeAll.
  ///
  /// In en, this message translates to:
  /// **'Batch Scrape All'**
  String get healthBatchScrapeAll;

  /// No description provided for @healthBatchScrapeDone.
  ///
  /// In en, this message translates to:
  /// **'Batch scrape done: {autoApplied} applied, {pendingReview} pending, {noMatch} unmatched'**
  String healthBatchScrapeDone(int autoApplied, int pendingReview, int noMatch);

  /// No description provided for @healthReviewQueueCount.
  ///
  /// In en, this message translates to:
  /// **'Review Queue ({count})'**
  String healthReviewQueueCount(int count);

  /// No description provided for @officialPluginsHeaderTitle.
  ///
  /// In en, this message translates to:
  /// **'Official Modular Plugins'**
  String get officialPluginsHeaderTitle;

  /// No description provided for @officialPluginsHeaderSubtitle.
  ///
  /// In en, this message translates to:
  /// **'All OFF by default · Pure Local & NAS Cinema Core'**
  String get officialPluginsHeaderSubtitle;

  /// No description provided for @officialPluginTagOfficial.
  ///
  /// In en, this message translates to:
  /// **'OFFICIAL'**
  String get officialPluginTagOfficial;

  /// No description provided for @officialPluginStatusOn.
  ///
  /// In en, this message translates to:
  /// **'ON'**
  String get officialPluginStatusOn;

  /// No description provided for @officialPluginStatusOff.
  ///
  /// In en, this message translates to:
  /// **'OFF'**
  String get officialPluginStatusOff;

  /// No description provided for @officialPluginOnlineAnimeTitle.
  ///
  /// In en, this message translates to:
  /// **'Online Anime (Kazumi Rules)'**
  String get officialPluginOnlineAnimeTitle;

  /// No description provided for @officialPluginOnlineAnimeDesc.
  ///
  /// In en, this message translates to:
  /// **'Unlocks Online Anime tab & user-supplied Kazumi JSON rule engine (zero bundled streaming sources).'**
  String get officialPluginOnlineAnimeDesc;

  /// No description provided for @officialPluginIptvTitle.
  ///
  /// In en, this message translates to:
  /// **'IPTV Live TV'**
  String get officialPluginIptvTitle;

  /// No description provided for @officialPluginIptvDesc.
  ///
  /// In en, this message translates to:
  /// **'Unlocks Live TV tab for user-supplied M3U/M3U8 playlists & XMLTV EPG (zero bundled channels).'**
  String get officialPluginIptvDesc;

  /// No description provided for @officialPluginNsfwTitle.
  ///
  /// In en, this message translates to:
  /// **'NSFW Online Metadata & Private Vault (Peach-Mitao + MHTI)'**
  String get officialPluginNsfwTitle;

  /// No description provided for @officialPluginNsfwDesc.
  ///
  /// In en, this message translates to:
  /// **'Unlocks Peach/MHTI parsing, opt-in TMDB R18 or custom backend, cover crop & Private Vault (zero bundled content).'**
  String get officialPluginNsfwDesc;

  /// No description provided for @officialPluginConfigure.
  ///
  /// In en, this message translates to:
  /// **'Configure'**
  String get officialPluginConfigure;

  /// No description provided for @officialPluginOpenVault.
  ///
  /// In en, this message translates to:
  /// **'Open Vault'**
  String get officialPluginOpenVault;

  /// No description provided for @officialPluginTagBlur.
  ///
  /// In en, this message translates to:
  /// **'BLUR'**
  String get officialPluginTagBlur;

  /// No description provided for @officialPluginTagPin.
  ///
  /// In en, this message translates to:
  /// **'PIN'**
  String get officialPluginTagPin;

  /// No description provided for @officialPluginNsfwEnabledSnack.
  ///
  /// In en, this message translates to:
  /// **'Official NSFW Metadata & Private Vault enabled'**
  String get officialPluginNsfwEnabledSnack;

  /// No description provided for @officialPluginNsfwDisabledSnack.
  ///
  /// In en, this message translates to:
  /// **'Official NSFW plugin disabled and Private Vault locked'**
  String get officialPluginNsfwDisabledSnack;

  /// No description provided for @pluginsCommunityHeader.
  ///
  /// In en, this message translates to:
  /// **'Community Rules & Extensions'**
  String get pluginsCommunityHeader;

  /// No description provided for @pluginsChannelOpenSource.
  ///
  /// In en, this message translates to:
  /// **'Open Source'**
  String get pluginsChannelOpenSource;

  /// No description provided for @pluginsChannelAppStore.
  ///
  /// In en, this message translates to:
  /// **'App Store'**
  String get pluginsChannelAppStore;

  /// No description provided for @pluginsInstallPdExampleBtn.
  ///
  /// In en, this message translates to:
  /// **'Install Internet Archive Public Domain Example'**
  String get pluginsInstallPdExampleBtn;

  /// No description provided for @pluginsInstalledPdExampleSnack.
  ///
  /// In en, this message translates to:
  /// **'Installed Internet Archive Public Domain example ({count})'**
  String pluginsInstalledPdExampleSnack(int count);

  /// No description provided for @pluginsAppStorePolicyNote.
  ///
  /// In en, this message translates to:
  /// **'App Store channel policy (PRD 4.8): third-party scraping and 18+ plugins are hidden.'**
  String get pluginsAppStorePolicyNote;

  /// No description provided for @nsfwConfigSheetTitle.
  ///
  /// In en, this message translates to:
  /// **'NSFW Metadata & Private Vault Settings'**
  String get nsfwConfigSheetTitle;

  /// No description provided for @nsfwConfigLocalFirstNote.
  ///
  /// In en, this message translates to:
  /// **'Local-first: Your own local and NAS .nfo sidecar files and local covers work cleanly offline even without enabling TMDB R18 or any custom online scraper.'**
  String get nsfwConfigLocalFirstNote;

  /// No description provided for @nsfwConfigOnlineSourcesHeader.
  ///
  /// In en, this message translates to:
  /// **'Online Metadata Sources (Optional)'**
  String get nsfwConfigOnlineSourcesHeader;

  /// No description provided for @nsfwConfigTmdbR18Title.
  ///
  /// In en, this message translates to:
  /// **'TMDB R18 Lookup (include_adult=true)'**
  String get nsfwConfigTmdbR18Title;

  /// No description provided for @nsfwConfigTmdbR18Subtitle.
  ///
  /// In en, this message translates to:
  /// **'Opt in to TMDB adult results when matching OVA or adult titles.'**
  String get nsfwConfigTmdbR18Subtitle;

  /// No description provided for @nsfwConfigTestR18Btn.
  ///
  /// In en, this message translates to:
  /// **'Test R18 Visibility'**
  String get nsfwConfigTestR18Btn;

  /// No description provided for @nsfwConfigTesting.
  ///
  /// In en, this message translates to:
  /// **'Testing…'**
  String get nsfwConfigTesting;

  /// No description provided for @nsfwConfigR18VisibleCount.
  ///
  /// In en, this message translates to:
  /// **'R18 VISIBLE ({count})'**
  String nsfwConfigR18VisibleCount(int count);

  /// No description provided for @nsfwConfigR18NotVisible.
  ///
  /// In en, this message translates to:
  /// **'NOT VISIBLE'**
  String get nsfwConfigR18NotVisible;

  /// No description provided for @nsfwConfigCustomBackendTitle.
  ///
  /// In en, this message translates to:
  /// **'Custom MetaTube / MHTI Backend'**
  String get nsfwConfigCustomBackendTitle;

  /// No description provided for @nsfwConfigTokenSavedTag.
  ///
  /// In en, this message translates to:
  /// **'TOKEN SAVED'**
  String get nsfwConfigTokenSavedTag;

  /// No description provided for @nsfwConfigBackendUrlLabel.
  ///
  /// In en, this message translates to:
  /// **'Backend Base URL'**
  String get nsfwConfigBackendUrlLabel;

  /// No description provided for @nsfwConfigTokenLabel.
  ///
  /// In en, this message translates to:
  /// **'Bearer Token (Keychain, Optional)'**
  String get nsfwConfigTokenLabel;

  /// No description provided for @nsfwConfigTokenHintReplace.
  ///
  /// In en, this message translates to:
  /// **'Enter new token to replace'**
  String get nsfwConfigTokenHintReplace;

  /// No description provided for @nsfwConfigTokenHintOptional.
  ///
  /// In en, this message translates to:
  /// **'Leave empty if not required'**
  String get nsfwConfigTokenHintOptional;

  /// No description provided for @nsfwConfigClearTokenBtn.
  ///
  /// In en, this message translates to:
  /// **'Clear Saved Token'**
  String get nsfwConfigClearTokenBtn;

  /// No description provided for @nsfwConfigTokenClearedMsg.
  ///
  /// In en, this message translates to:
  /// **'Custom endpoint token cleared'**
  String get nsfwConfigTokenClearedMsg;

  /// No description provided for @nsfwConfigArtworkPrivacyHeader.
  ///
  /// In en, this message translates to:
  /// **'Artwork & Discreet Privacy'**
  String get nsfwConfigArtworkPrivacyHeader;

  /// No description provided for @nsfwConfigAutoCropTitle.
  ///
  /// In en, this message translates to:
  /// **'Auto Right-Half Poster Crop (47.2%)'**
  String get nsfwConfigAutoCropTitle;

  /// No description provided for @nsfwConfigAutoCropSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Crop 2:3 portrait posters from the right 47.2% of landscape covers.'**
  String get nsfwConfigAutoCropSubtitle;

  /// No description provided for @nsfwConfigBlurTitle.
  ///
  /// In en, this message translates to:
  /// **'Discreet Blur Mode'**
  String get nsfwConfigBlurTitle;

  /// No description provided for @nsfwConfigBlurSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Blur posters and fanart thumbnails by default inside Private Vault.'**
  String get nsfwConfigBlurSubtitle;

  /// No description provided for @nsfwConfigPinLockHeader.
  ///
  /// In en, this message translates to:
  /// **'Private Vault PIN Lock'**
  String get nsfwConfigPinLockHeader;

  /// No description provided for @nsfwConfigPinActiveTag.
  ///
  /// In en, this message translates to:
  /// **'PIN ACTIVE'**
  String get nsfwConfigPinActiveTag;

  /// No description provided for @nsfwConfigPinNoneTag.
  ///
  /// In en, this message translates to:
  /// **'NO PIN'**
  String get nsfwConfigPinNoneTag;

  /// No description provided for @nsfwConfigNewPinLabel.
  ///
  /// In en, this message translates to:
  /// **'New Vault PIN (4+ chars)'**
  String get nsfwConfigNewPinLabel;

  /// No description provided for @nsfwConfigSetPinLabel.
  ///
  /// In en, this message translates to:
  /// **'Set Vault PIN (4+ chars)'**
  String get nsfwConfigSetPinLabel;

  /// No description provided for @nsfwConfigChangePinBtn.
  ///
  /// In en, this message translates to:
  /// **'Change PIN'**
  String get nsfwConfigChangePinBtn;

  /// No description provided for @nsfwConfigSetPinBtn.
  ///
  /// In en, this message translates to:
  /// **'Set PIN'**
  String get nsfwConfigSetPinBtn;

  /// No description provided for @nsfwConfigClearPinBtn.
  ///
  /// In en, this message translates to:
  /// **'Clear PIN'**
  String get nsfwConfigClearPinBtn;

  /// No description provided for @nsfwConfigPinMinCharsError.
  ///
  /// In en, this message translates to:
  /// **'Vault PIN must be at least 4 characters'**
  String get nsfwConfigPinMinCharsError;

  /// No description provided for @nsfwConfigPinUpdatedMsg.
  ///
  /// In en, this message translates to:
  /// **'Vault PIN updated'**
  String get nsfwConfigPinUpdatedMsg;

  /// No description provided for @nsfwConfigPinClearedMsg.
  ///
  /// In en, this message translates to:
  /// **'Vault PIN cleared'**
  String get nsfwConfigPinClearedMsg;

  /// No description provided for @nsfwConfigSavedMsg.
  ///
  /// In en, this message translates to:
  /// **'Configuration saved'**
  String get nsfwConfigSavedMsg;

  /// No description provided for @nsfwConfigSaveSettingsBtn.
  ///
  /// In en, this message translates to:
  /// **'Save Settings'**
  String get nsfwConfigSaveSettingsBtn;

  /// No description provided for @nsfwConfigSaving.
  ///
  /// In en, this message translates to:
  /// **'Saving…'**
  String get nsfwConfigSaving;

  /// No description provided for @nsfwDisclaimerTitle.
  ///
  /// In en, this message translates to:
  /// **'18+ Adult Metadata & Compliance Disclaimer'**
  String get nsfwDisclaimerTitle;

  /// No description provided for @nsfwDisclaimerIntro.
  ///
  /// In en, this message translates to:
  /// **'Please read all 6 terms below carefully before opting into the Official NSFW Metadata & Private Vault plugin (Peach-Mitao + MHTI).'**
  String get nsfwDisclaimerIntro;

  /// No description provided for @nsfwDisclaimerClause1Title.
  ///
  /// In en, this message translates to:
  /// **'1. Age Requirement (18+ / Legal Majority)'**
  String get nsfwDisclaimerClause1Title;

  /// No description provided for @nsfwDisclaimerClause1Body.
  ///
  /// In en, this message translates to:
  /// **'You confirm that you are at least 18 years old and have reached the age of legal majority in your country, state, or jurisdiction, and that you are legally permitted to access adult-oriented media metadata and manage your own personal media files. This plugin is strictly not intended for minors. On shared or family devices, you should configure a Vault PIN lock before enabling.'**
  String get nsfwDisclaimerClause1Body;

  /// No description provided for @nsfwDisclaimerClause2Title.
  ///
  /// In en, this message translates to:
  /// **'2. Pure Local & Personal Library Tool (Zero Bundled Content)'**
  String get nsfwDisclaimerClause2Title;

  /// No description provided for @nsfwDisclaimerClause2Body.
  ///
  /// In en, this message translates to:
  /// **'Fira Player is a pure local and NAS cinema media player. Neither Fira Player nor this official plugin bundles, hosts, streams, or indexes any adult media files, streaming URLs, torrent or magnet indexers, or pre-configured third-party adult scraping websites. Your own local or NAS .nfo sidecar files and local cover artwork continue to work cleanly offline without any online scraping.'**
  String get nsfwDisclaimerClause2Body;

  /// No description provided for @nsfwDisclaimerClause3Title.
  ///
  /// In en, this message translates to:
  /// **'3. User Legal & Regulatory Responsibility'**
  String get nsfwDisclaimerClause3Title;

  /// No description provided for @nsfwDisclaimerClause3Body.
  ///
  /// In en, this message translates to:
  /// **'You bear sole legal and regulatory responsibility for the legality, ownership, storage, and use of all media files stored on your local drives, NAS, or personal servers. You are likewise solely responsible for any TMDB API keys or external self-hosted or third-party MetaTube/MHTI-compatible metadata endpoints you choose to configure, and for complying with all applicable laws and third-party terms.'**
  String get nsfwDisclaimerClause3Body;

  /// No description provided for @nsfwDisclaimerClause4Title.
  ///
  /// In en, this message translates to:
  /// **'4. Third-Party Metadata Services & Zero-Telemetry Privacy'**
  String get nsfwDisclaimerClause4Title;

  /// No description provided for @nsfwDisclaimerClause4Body.
  ///
  /// In en, this message translates to:
  /// **'Only when you explicitly enable TMDB R18 (include_adult=true) or configure a custom MetaTube/MHTI-compatible metadata backend URL will Fira Player transmit parsed release codes or titles directly from your device to the server you selected. Fira Player operates no central proxy for metadata queries and collects zero telemetry, viewing history, library inventories, or usage logs.'**
  String get nsfwDisclaimerClause4Body;

  /// No description provided for @nsfwDisclaimerClause5Title.
  ///
  /// In en, this message translates to:
  /// **'5. Local Privacy & Discreet Vault Isolation'**
  String get nsfwDisclaimerClause5Title;

  /// No description provided for @nsfwDisclaimerClause5Body.
  ///
  /// In en, this message translates to:
  /// **'Items marked NSFW and sources flagged as private are strictly isolated from standard Home, Library, Search, Continue Watching, Smart Collections, and Viewing Stats views. The Private Vault starts locked on every app launch, automatically re-locks whenever the app is paused or hidden in the background, and supports an optional salted SHA-256 Vault PIN and Discreet Thumbnail Blur. Physical device security, OS-level backups, screenshots, and screen sharing remain your responsibility.'**
  String get nsfwDisclaimerClause5Body;

  /// No description provided for @nsfwDisclaimerClause6Title.
  ///
  /// In en, this message translates to:
  /// **'6. Reversible Opt-In & Store Distribution Compliance'**
  String get nsfwDisclaimerClause6Title;

  /// No description provided for @nsfwDisclaimerClause6Body.
  ///
  /// In en, this message translates to:
  /// **'This official plugin is strictly disabled by default and permanently hidden in App Store distribution builds. Your opt-in is fully reversible at any time from the Plugins Hub: disabling it immediately deactivates online NSFW lookups and filename parsing, locks the session, and hides all Private Vault UI entry points without deleting any of your local or NAS files.'**
  String get nsfwDisclaimerClause6Body;

  /// No description provided for @nsfwDisclaimerAcceptCheckbox.
  ///
  /// In en, this message translates to:
  /// **'I confirm I am 18+ and have read, understood, and agree to all terms above'**
  String get nsfwDisclaimerAcceptCheckbox;

  /// No description provided for @nsfwDisclaimerEnableBtn.
  ///
  /// In en, this message translates to:
  /// **'Enable Official Plugin'**
  String get nsfwDisclaimerEnableBtn;

  /// No description provided for @nsfwPinUnlockTitle.
  ///
  /// In en, this message translates to:
  /// **'Unlock Private Vault'**
  String get nsfwPinUnlockTitle;

  /// No description provided for @nsfwPinSetTitle.
  ///
  /// In en, this message translates to:
  /// **'Set Vault PIN'**
  String get nsfwPinSetTitle;

  /// No description provided for @nsfwPinChangeTitle.
  ///
  /// In en, this message translates to:
  /// **'Change Vault PIN'**
  String get nsfwPinChangeTitle;

  /// No description provided for @nsfwPinUnlockSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Enter your Vault PIN to view private items for this session.'**
  String get nsfwPinUnlockSubtitle;

  /// No description provided for @nsfwPinSetSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Choose a 4–12 digit PIN. The Private Vault locks automatically when the app moves to the background.'**
  String get nsfwPinSetSubtitle;

  /// No description provided for @nsfwPinFieldLabel.
  ///
  /// In en, this message translates to:
  /// **'Vault PIN'**
  String get nsfwPinFieldLabel;

  /// No description provided for @nsfwPinNewFieldLabel.
  ///
  /// In en, this message translates to:
  /// **'New PIN'**
  String get nsfwPinNewFieldLabel;

  /// No description provided for @nsfwPinConfirmFieldLabel.
  ///
  /// In en, this message translates to:
  /// **'Confirm PIN'**
  String get nsfwPinConfirmFieldLabel;

  /// No description provided for @nsfwPinErrorEmpty.
  ///
  /// In en, this message translates to:
  /// **'Please enter a PIN.'**
  String get nsfwPinErrorEmpty;

  /// No description provided for @nsfwPinErrorTooShort.
  ///
  /// In en, this message translates to:
  /// **'PIN must be at least 4 digits.'**
  String get nsfwPinErrorTooShort;

  /// No description provided for @nsfwPinErrorMismatch.
  ///
  /// In en, this message translates to:
  /// **'PIN entries do not match.'**
  String get nsfwPinErrorMismatch;

  /// No description provided for @nsfwPinErrorIncorrect.
  ///
  /// In en, this message translates to:
  /// **'Incorrect PIN. Please try again.'**
  String get nsfwPinErrorIncorrect;

  /// No description provided for @nsfwPinRemoveBtn.
  ///
  /// In en, this message translates to:
  /// **'Remove PIN'**
  String get nsfwPinRemoveBtn;

  /// No description provided for @nsfwPinUnlockBtn.
  ///
  /// In en, this message translates to:
  /// **'Unlock'**
  String get nsfwPinUnlockBtn;

  /// No description provided for @nsfwPinSaveBtn.
  ///
  /// In en, this message translates to:
  /// **'Save PIN'**
  String get nsfwPinSaveBtn;

  /// No description provided for @nsfwVaultTitle.
  ///
  /// In en, this message translates to:
  /// **'Private Vault'**
  String get nsfwVaultTitle;

  /// No description provided for @nsfwVaultBackTooltip.
  ///
  /// In en, this message translates to:
  /// **'Back'**
  String get nsfwVaultBackTooltip;

  /// No description provided for @nsfwVaultDisabledTitle.
  ///
  /// In en, this message translates to:
  /// **'Private Vault Disabled'**
  String get nsfwVaultDisabledTitle;

  /// No description provided for @nsfwVaultDisabledBody.
  ///
  /// In en, this message translates to:
  /// **'Enable the Official NSFW Metadata Plugin in Plugins Hub to access your isolated local Private Vault. No private data is queried while disabled.'**
  String get nsfwVaultDisabledBody;

  /// No description provided for @nsfwVaultBackToLibrary.
  ///
  /// In en, this message translates to:
  /// **'Back to Library'**
  String get nsfwVaultBackToLibrary;

  /// No description provided for @nsfwVaultLockedTitle.
  ///
  /// In en, this message translates to:
  /// **'Private Vault Locked'**
  String get nsfwVaultLockedTitle;

  /// No description provided for @nsfwVaultLockedPinBody.
  ///
  /// In en, this message translates to:
  /// **'Enter your Vault PIN to unlock this session. The vault auto-locks when the app moves to the background.'**
  String get nsfwVaultLockedPinBody;

  /// No description provided for @nsfwVaultLockedNoPinBody.
  ///
  /// In en, this message translates to:
  /// **'Unlock this session to browse your isolated local Private Vault. The vault auto-locks when the app moves to the background.'**
  String get nsfwVaultLockedNoPinBody;

  /// No description provided for @nsfwVaultUnlockBtn.
  ///
  /// In en, this message translates to:
  /// **'Unlock Vault'**
  String get nsfwVaultUnlockBtn;

  /// No description provided for @nsfwVaultUnlockedSession.
  ///
  /// In en, this message translates to:
  /// **'Unlocked for this session'**
  String get nsfwVaultUnlockedSession;

  /// No description provided for @nsfwVaultItemCount.
  ///
  /// In en, this message translates to:
  /// **'{count} private items'**
  String nsfwVaultItemCount(int count);

  /// No description provided for @nsfwVaultBlurTooltipOn.
  ///
  /// In en, this message translates to:
  /// **'Disable Thumbnail Blur'**
  String get nsfwVaultBlurTooltipOn;

  /// No description provided for @nsfwVaultBlurTooltipOff.
  ///
  /// In en, this message translates to:
  /// **'Blur Thumbnails'**
  String get nsfwVaultBlurTooltipOff;

  /// No description provided for @nsfwVaultBlurShort.
  ///
  /// In en, this message translates to:
  /// **'Blur'**
  String get nsfwVaultBlurShort;

  /// No description provided for @nsfwVaultBlurredLabel.
  ///
  /// In en, this message translates to:
  /// **'Blurred'**
  String get nsfwVaultBlurredLabel;

  /// No description provided for @nsfwVaultClearLabel.
  ///
  /// In en, this message translates to:
  /// **'Clear'**
  String get nsfwVaultClearLabel;

  /// No description provided for @nsfwVaultLockBtn.
  ///
  /// In en, this message translates to:
  /// **'Lock'**
  String get nsfwVaultLockBtn;

  /// No description provided for @nsfwVaultPinUpdatedSnack.
  ///
  /// In en, this message translates to:
  /// **'Vault PIN settings updated.'**
  String get nsfwVaultPinUpdatedSnack;

  /// No description provided for @nsfwVaultSearchHint.
  ///
  /// In en, this message translates to:
  /// **'Search release code (ABC-123) or title'**
  String get nsfwVaultSearchHint;

  /// No description provided for @nsfwVaultSortTooltip.
  ///
  /// In en, this message translates to:
  /// **'Sort'**
  String get nsfwVaultSortTooltip;

  /// No description provided for @nsfwVaultSortRecentlyAdded.
  ///
  /// In en, this message translates to:
  /// **'Recently Added'**
  String get nsfwVaultSortRecentlyAdded;

  /// No description provided for @nsfwVaultSortReleaseCode.
  ///
  /// In en, this message translates to:
  /// **'Release Code A–Z'**
  String get nsfwVaultSortReleaseCode;

  /// No description provided for @nsfwVaultSortTitle.
  ///
  /// In en, this message translates to:
  /// **'Title A–Z'**
  String get nsfwVaultSortTitle;

  /// No description provided for @nsfwVaultSortYear.
  ///
  /// In en, this message translates to:
  /// **'Newest Year'**
  String get nsfwVaultSortYear;

  /// No description provided for @nsfwVaultSortRating.
  ///
  /// In en, this message translates to:
  /// **'Highest Rated'**
  String get nsfwVaultSortRating;

  /// No description provided for @nsfwVaultFilterSubtitled.
  ///
  /// In en, this message translates to:
  /// **'Subtitled (-C)'**
  String get nsfwVaultFilterSubtitled;

  /// No description provided for @nsfwVaultFilterUncensored.
  ///
  /// In en, this message translates to:
  /// **'Uncensored (-U)'**
  String get nsfwVaultFilterUncensored;

  /// No description provided for @nsfwVaultFilterClear.
  ///
  /// In en, this message translates to:
  /// **'Clear'**
  String get nsfwVaultFilterClear;

  /// No description provided for @nsfwVaultClearFilters.
  ///
  /// In en, this message translates to:
  /// **'Clear Filters'**
  String get nsfwVaultClearFilters;

  /// No description provided for @nsfwVaultFacetPerformers.
  ///
  /// In en, this message translates to:
  /// **'Performers'**
  String get nsfwVaultFacetPerformers;

  /// No description provided for @nsfwVaultFacetStudios.
  ///
  /// In en, this message translates to:
  /// **'Studios / Makers'**
  String get nsfwVaultFacetStudios;

  /// No description provided for @nsfwVaultFacetSeries.
  ///
  /// In en, this message translates to:
  /// **'Series'**
  String get nsfwVaultFacetSeries;

  /// No description provided for @nsfwVaultLoadFailed.
  ///
  /// In en, this message translates to:
  /// **'Failed to Load Vault'**
  String get nsfwVaultLoadFailed;

  /// No description provided for @nsfwVaultRetry.
  ///
  /// In en, this message translates to:
  /// **'Retry'**
  String get nsfwVaultRetry;

  /// No description provided for @nsfwVaultEmptyFilteredTitle.
  ///
  /// In en, this message translates to:
  /// **'No Matching Vault Items'**
  String get nsfwVaultEmptyFilteredTitle;

  /// No description provided for @nsfwVaultEmptyFilteredBody.
  ///
  /// In en, this message translates to:
  /// **'Try a different release code or clear active filters.'**
  String get nsfwVaultEmptyFilteredBody;

  /// No description provided for @nsfwVaultEmptyTitle.
  ///
  /// In en, this message translates to:
  /// **'Private Vault is Empty'**
  String get nsfwVaultEmptyTitle;

  /// No description provided for @nsfwVaultEmptyBody.
  ///
  /// In en, this message translates to:
  /// **'Mark a local source or individual item as private to keep it isolated here.'**
  String get nsfwVaultEmptyBody;

  /// No description provided for @nsfwVaultCropCoverTitle.
  ///
  /// In en, this message translates to:
  /// **'Crop Cover (2:3)'**
  String get nsfwVaultCropCoverTitle;

  /// No description provided for @nsfwVaultCropCoverSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Crop right half of landscape fanart to 2:3 portrait'**
  String get nsfwVaultCropCoverSubtitle;

  /// No description provided for @nsfwVaultMoveOutTitle.
  ///
  /// In en, this message translates to:
  /// **'Move out of Private Vault'**
  String get nsfwVaultMoveOutTitle;

  /// No description provided for @nsfwVaultMoveOutSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Return this item to the standard library'**
  String get nsfwVaultMoveOutSubtitle;

  /// No description provided for @nsfwVaultMovedOutSnack.
  ///
  /// In en, this message translates to:
  /// **'Moved out of Private Vault.'**
  String get nsfwVaultMovedOutSnack;

  /// No description provided for @nsfwVaultCoverCroppedSnack.
  ///
  /// In en, this message translates to:
  /// **'Cover cropped to 2:3 portrait.'**
  String get nsfwVaultCoverCroppedSnack;

  /// No description provided for @nsfwVaultCropFailedSnack.
  ///
  /// In en, this message translates to:
  /// **'Failed to crop cover: {error}'**
  String nsfwVaultCropFailedSnack(String error);

  /// No description provided for @nsfwVaultActionFailedSnack.
  ///
  /// In en, this message translates to:
  /// **'Action failed: {error}'**
  String nsfwVaultActionFailedSnack(String error);

  /// No description provided for @nsfwDetailSectionTitle.
  ///
  /// In en, this message translates to:
  /// **'Catalog & Cover'**
  String get nsfwDetailSectionTitle;

  /// No description provided for @nsfwDetailCropLandscapeBtn.
  ///
  /// In en, this message translates to:
  /// **'Crop Landscape Cover (2:3)'**
  String get nsfwDetailCropLandscapeBtn;

  /// No description provided for @nsfwDetailTagSubtitled.
  ///
  /// In en, this message translates to:
  /// **'-C Subtitled'**
  String get nsfwDetailTagSubtitled;

  /// No description provided for @nsfwDetailTagUncensored.
  ///
  /// In en, this message translates to:
  /// **'-U Uncensored'**
  String get nsfwDetailTagUncensored;

  /// No description provided for @nsfwDetailTagStudio.
  ///
  /// In en, this message translates to:
  /// **'Studio · {name}'**
  String nsfwDetailTagStudio(String name);

  /// No description provided for @nsfwDetailTagMaker.
  ///
  /// In en, this message translates to:
  /// **'Maker · {name}'**
  String nsfwDetailTagMaker(String name);

  /// No description provided for @nsfwDetailTagSeries.
  ///
  /// In en, this message translates to:
  /// **'Series · {name}'**
  String nsfwDetailTagSeries(String name);

  /// No description provided for @onlineSubTitle.
  ///
  /// In en, this message translates to:
  /// **'Online Subtitles'**
  String get onlineSubTitle;

  /// No description provided for @onlineSubProvidersSubtitle.
  ///
  /// In en, this message translates to:
  /// **'SubtitleCat · Thunder · Shooter · OpenSubtitles'**
  String get onlineSubProvidersSubtitle;

  /// No description provided for @onlineSubHashMatchChip.
  ///
  /// In en, this message translates to:
  /// **'Hash Match'**
  String get onlineSubHashMatchChip;

  /// No description provided for @onlineSubQueryHint.
  ///
  /// In en, this message translates to:
  /// **'Search subtitles by title…'**
  String get onlineSubQueryHint;

  /// No description provided for @onlineSubSearchBtn.
  ///
  /// In en, this message translates to:
  /// **'Search'**
  String get onlineSubSearchBtn;

  /// No description provided for @onlineSubEnterTitleError.
  ///
  /// In en, this message translates to:
  /// **'Enter a title to search'**
  String get onlineSubEnterTitleError;

  /// No description provided for @onlineSubCoreUnavailable.
  ///
  /// In en, this message translates to:
  /// **'Native core unavailable for online subtitle search'**
  String get onlineSubCoreUnavailable;

  /// No description provided for @onlineSubNoMatches.
  ///
  /// In en, this message translates to:
  /// **'No matching subtitles found. Try simplifying the title or using the original title.'**
  String get onlineSubNoMatches;

  /// No description provided for @onlineSubAllProvidersFailed.
  ///
  /// In en, this message translates to:
  /// **'All subtitle providers failed. Check your network and retry ({error})'**
  String onlineSubAllProvidersFailed(String error);

  /// No description provided for @onlineSubDownloading.
  ///
  /// In en, this message translates to:
  /// **'Downloading & mounting subtitle…'**
  String get onlineSubDownloading;

  /// No description provided for @onlineSubDownloadCoreUnavailable.
  ///
  /// In en, this message translates to:
  /// **'Download failed: core unavailable'**
  String get onlineSubDownloadCoreUnavailable;

  /// No description provided for @onlineSubBadgeHashMatch.
  ///
  /// In en, this message translates to:
  /// **'HASH MATCH'**
  String get onlineSubBadgeHashMatch;

  /// No description provided for @onlineSubBadgeTrusted.
  ///
  /// In en, this message translates to:
  /// **'TRUSTED'**
  String get onlineSubBadgeTrusted;

  /// No description provided for @onlineSubDownloadTooltip.
  ///
  /// In en, this message translates to:
  /// **'Download & Mount'**
  String get onlineSubDownloadTooltip;

  /// No description provided for @onlineSubProviderThunder.
  ///
  /// In en, this message translates to:
  /// **'Thunder'**
  String get onlineSubProviderThunder;

  /// No description provided for @onlineSubProviderShooter.
  ///
  /// In en, this message translates to:
  /// **'Shooter'**
  String get onlineSubProviderShooter;

  /// No description provided for @onlineSubProviderZimuku.
  ///
  /// In en, this message translates to:
  /// **'Zimuku'**
  String get onlineSubProviderZimuku;

  /// No description provided for @onlineSubLangZhCn.
  ///
  /// In en, this message translates to:
  /// **'ZH-CN'**
  String get onlineSubLangZhCn;

  /// No description provided for @onlineSubLangZhTw.
  ///
  /// In en, this message translates to:
  /// **'ZH-TW'**
  String get onlineSubLangZhTw;

  /// No description provided for @onlineSubLangEn.
  ///
  /// In en, this message translates to:
  /// **'EN'**
  String get onlineSubLangEn;

  /// No description provided for @onlineSubLangJa.
  ///
  /// In en, this message translates to:
  /// **'JA'**
  String get onlineSubLangJa;

  /// No description provided for @navNsfw.
  ///
  /// In en, this message translates to:
  /// **'NSFW'**
  String get navNsfw;

  /// No description provided for @nsfwHubModeOnline.
  ///
  /// In en, this message translates to:
  /// **'Online NSFW'**
  String get nsfwHubModeOnline;

  /// No description provided for @nsfwHubModeVault.
  ///
  /// In en, this message translates to:
  /// **'Private Vault'**
  String get nsfwHubModeVault;

  /// No description provided for @nsfwOnlineSearchHint.
  ///
  /// In en, this message translates to:
  /// **'Search online NSFW rules (title, code, actress…)'**
  String get nsfwOnlineSearchHint;

  /// No description provided for @nsfwOnlineManageRules.
  ///
  /// In en, this message translates to:
  /// **'NSFW Rules'**
  String get nsfwOnlineManageRules;

  /// No description provided for @nsfwOnlineRulesSheetTitle.
  ///
  /// In en, this message translates to:
  /// **'NSFW Online Rules'**
  String get nsfwOnlineRulesSheetTitle;

  /// No description provided for @nsfwOnlineRulesDisclaimer.
  ///
  /// In en, this message translates to:
  /// **'Compliance Notice: Fira Player bundles zero adult websites or streams. All Kazumi-compatible rules are user-supplied and strictly isolated from the Anime tab and standard library.'**
  String get nsfwOnlineRulesDisclaimer;

  /// No description provided for @nsfwOnlineEmptyRulesTitle.
  ///
  /// In en, this message translates to:
  /// **'No NSFW Rules Imported'**
  String get nsfwOnlineEmptyRulesTitle;

  /// No description provided for @nsfwOnlineEmptyRulesBody.
  ///
  /// In en, this message translates to:
  /// **'Import user-supplied Kazumi-compatible JSON, Base64, or URL rule collections to search and stream online inside this private space.'**
  String get nsfwOnlineEmptyRulesBody;

  /// No description provided for @nsfwOnlineTabFavorites.
  ///
  /// In en, this message translates to:
  /// **'Favorites'**
  String get nsfwOnlineTabFavorites;

  /// No description provided for @nsfwOnlineTabHistory.
  ///
  /// In en, this message translates to:
  /// **'History'**
  String get nsfwOnlineTabHistory;

  /// No description provided for @nsfwOnlineEmptyFavoritesTitle.
  ///
  /// In en, this message translates to:
  /// **'No Saved Favorites Yet'**
  String get nsfwOnlineEmptyFavoritesTitle;

  /// No description provided for @nsfwOnlineEmptyFavoritesBody.
  ///
  /// In en, this message translates to:
  /// **'Bookmark any online title to build an isolated private watchlist.'**
  String get nsfwOnlineEmptyFavoritesBody;

  /// No description provided for @nsfwOnlineEmptyHistoryTitle.
  ///
  /// In en, this message translates to:
  /// **'No Online Watch History'**
  String get nsfwOnlineEmptyHistoryTitle;

  /// No description provided for @nsfwOnlineEmptyHistoryBody.
  ///
  /// In en, this message translates to:
  /// **'Watch history from online NSFW rules stays strictly isolated inside this private space.'**
  String get nsfwOnlineEmptyHistoryBody;

  /// No description provided for @nsfwOnlineClearHistory.
  ///
  /// In en, this message translates to:
  /// **'Clear History'**
  String get nsfwOnlineClearHistory;

  /// No description provided for @nsfwOnlineHistoryCleared.
  ///
  /// In en, this message translates to:
  /// **'Online NSFW history cleared'**
  String get nsfwOnlineHistoryCleared;

  /// No description provided for @nsfwOnlineRuleTestBtn.
  ///
  /// In en, this message translates to:
  /// **'Test'**
  String get nsfwOnlineRuleTestBtn;

  /// No description provided for @nsfwOnlineRuleTestTitle.
  ///
  /// In en, this message translates to:
  /// **'Test Rule: {name}'**
  String nsfwOnlineRuleTestTitle(String name);

  /// No description provided for @nsfwOnlineRuleTestHint.
  ///
  /// In en, this message translates to:
  /// **'Enter test keyword or code…'**
  String get nsfwOnlineRuleTestHint;

  /// No description provided for @nsfwOnlineRuleTestEmpty.
  ///
  /// In en, this message translates to:
  /// **'0 matches returned for this keyword.'**
  String get nsfwOnlineRuleTestEmpty;

  /// No description provided for @nsfwOnlineCopyBase64.
  ///
  /// In en, this message translates to:
  /// **'Copy Base64'**
  String get nsfwOnlineCopyBase64;

  /// No description provided for @nsfwOnlineCopyJson.
  ///
  /// In en, this message translates to:
  /// **'Copy JSON'**
  String get nsfwOnlineCopyJson;

  /// No description provided for @nsfwOnlineImportedCount.
  ///
  /// In en, this message translates to:
  /// **'Imported {count} NSFW rule(s)'**
  String nsfwOnlineImportedCount(int count);

  /// No description provided for @nsfwOnlineSourcesMatched.
  ///
  /// In en, this message translates to:
  /// **'{hits}/{total} sources matched'**
  String nsfwOnlineSourcesMatched(int hits, int total);

  /// No description provided for @nsfwOnlineSearchingSources.
  ///
  /// In en, this message translates to:
  /// **'Searching {completed}/{total}'**
  String nsfwOnlineSearchingSources(int completed, int total);

  /// No description provided for @nsfwOnlineUnavailableSources.
  ///
  /// In en, this message translates to:
  /// **'{count} empty or blocked source(s)'**
  String nsfwOnlineUnavailableSources(int count);

  /// No description provided for @nsfwOnlineRetrySource.
  ///
  /// In en, this message translates to:
  /// **'Retry'**
  String get nsfwOnlineRetrySource;

  /// No description provided for @nsfwOnlineEditKeyword.
  ///
  /// In en, this message translates to:
  /// **'Edit Keyword'**
  String get nsfwOnlineEditKeyword;

  /// No description provided for @nsfwOnlineOpenBrowser.
  ///
  /// In en, this message translates to:
  /// **'Browser'**
  String get nsfwOnlineOpenBrowser;

  /// No description provided for @nsfwOnlineEpisodeList.
  ///
  /// In en, this message translates to:
  /// **'Episodes'**
  String get nsfwOnlineEpisodeList;

  /// No description provided for @nsfwOnlineReverseOrder.
  ///
  /// In en, this message translates to:
  /// **'Reverse'**
  String get nsfwOnlineReverseOrder;

  /// No description provided for @nsfwOnlineSwitchSource.
  ///
  /// In en, this message translates to:
  /// **'Switch Source'**
  String get nsfwOnlineSwitchSource;

  /// No description provided for @nsfwOnlineNoRoads.
  ///
  /// In en, this message translates to:
  /// **'No playable routes or episodes were parsed from this page.'**
  String get nsfwOnlineNoRoads;

  /// No description provided for @nsfwOnlineResolvingStream.
  ///
  /// In en, this message translates to:
  /// **'Resolving stream…'**
  String get nsfwOnlineResolvingStream;

  /// No description provided for @officialPluginOpenNsfwTab.
  ///
  /// In en, this message translates to:
  /// **'Open NSFW Tab'**
  String get officialPluginOpenNsfwTab;

  /// No description provided for @officialPluginNsfwTabActiveTag.
  ///
  /// In en, this message translates to:
  /// **'Sidebar Tab On'**
  String get officialPluginNsfwTabActiveTag;

  /// No description provided for @appWindowTitle.
  ///
  /// In en, this message translates to:
  /// **'Fira Player'**
  String get appWindowTitle;

  /// No description provided for @playerOsdAlwaysOnTop.
  ///
  /// In en, this message translates to:
  /// **'Always on Top'**
  String get playerOsdAlwaysOnTop;

  /// No description provided for @playerOsdUnpinWindow.
  ///
  /// In en, this message translates to:
  /// **'Unpin Window'**
  String get playerOsdUnpinWindow;

  /// No description provided for @playerOsdBookmarks.
  ///
  /// In en, this message translates to:
  /// **'Bookmarks'**
  String get playerOsdBookmarks;

  /// No description provided for @librarySortAscShort.
  ///
  /// In en, this message translates to:
  /// **'ASC'**
  String get librarySortAscShort;

  /// No description provided for @librarySortDescShort.
  ///
  /// In en, this message translates to:
  /// **'DESC'**
  String get librarySortDescShort;

  /// No description provided for @mediaProfileRestrictedTitle.
  ///
  /// In en, this message translates to:
  /// **'Content Restricted'**
  String get mediaProfileRestrictedTitle;

  /// No description provided for @mediaProfileRestrictedBody.
  ///
  /// In en, this message translates to:
  /// **'This title is restricted by the active family profile content rating.'**
  String get mediaProfileRestrictedBody;

  /// No description provided for @settingsThemeOledDarkOnlyHint.
  ///
  /// In en, this message translates to:
  /// **'Available in Dark or System Dark theme'**
  String get settingsThemeOledDarkOnlyHint;

  /// No description provided for @navMore.
  ///
  /// In en, this message translates to:
  /// **'More'**
  String get navMore;

  /// No description provided for @cmdPaletteOpenUrl.
  ///
  /// In en, this message translates to:
  /// **'Open Stream / URL'**
  String get cmdPaletteOpenUrl;

  /// No description provided for @cmdPaletteSwitchProfile.
  ///
  /// In en, this message translates to:
  /// **'Switch Family Profile'**
  String get cmdPaletteSwitchProfile;

  /// No description provided for @cmdPaletteScanAll.
  ///
  /// In en, this message translates to:
  /// **'Scan All Media Sources'**
  String get cmdPaletteScanAll;

  /// No description provided for @cmdPaletteToggleTheme.
  ///
  /// In en, this message translates to:
  /// **'Cycle Theme (Dark / Light / System)'**
  String get cmdPaletteToggleTheme;

  /// No description provided for @cmdPaletteToggleTvMode.
  ///
  /// In en, this message translates to:
  /// **'Toggle 10-Foot TV Mode'**
  String get cmdPaletteToggleTvMode;

  /// No description provided for @playlistDropEmpty.
  ///
  /// In en, this message translates to:
  /// **'No playable items found in playlist.'**
  String get playlistDropEmpty;

  /// No description provided for @playlistDropFailed.
  ///
  /// In en, this message translates to:
  /// **'Failed to open playlist: {error}'**
  String playlistDropFailed(String error);

  /// No description provided for @libraryNewCustomLibrary.
  ///
  /// In en, this message translates to:
  /// **'New Custom Library'**
  String get libraryNewCustomLibrary;

  /// No description provided for @navPodcasts.
  ///
  /// In en, this message translates to:
  /// **'Podcasts'**
  String get navPodcasts;

  /// No description provided for @navDiscover.
  ///
  /// In en, this message translates to:
  /// **'Discover'**
  String get navDiscover;

  /// No description provided for @libraryBatchSelect.
  ///
  /// In en, this message translates to:
  /// **'Select Items'**
  String get libraryBatchSelect;

  /// No description provided for @libraryBatchExitSelect.
  ///
  /// In en, this message translates to:
  /// **'Done Selecting'**
  String get libraryBatchExitSelect;

  /// No description provided for @bookmarksHubTitle.
  ///
  /// In en, this message translates to:
  /// **'Video Bookmarks'**
  String get bookmarksHubTitle;

  /// No description provided for @openLocalPlaylistLabel.
  ///
  /// In en, this message translates to:
  /// **'Open Local Playlist'**
  String get openLocalPlaylistLabel;

  /// No description provided for @shaderStudioTitle.
  ///
  /// In en, this message translates to:
  /// **'Shader Studio'**
  String get shaderStudioTitle;

  /// No description provided for @castManualIpHint.
  ///
  /// In en, this message translates to:
  /// **'TV IP or UPnP URL (e.g. 192.168.1.88)'**
  String get castManualIpHint;

  /// No description provided for @castManualConnect.
  ///
  /// In en, this message translates to:
  /// **'Connect'**
  String get castManualConnect;

  /// No description provided for @castManualNotFound.
  ///
  /// In en, this message translates to:
  /// **'No DLNA renderer found at {target}'**
  String castManualNotFound(String target);

  /// No description provided for @castModeDirectBanner.
  ///
  /// In en, this message translates to:
  /// **'Direct playback · TV streams directly'**
  String get castModeDirectBanner;

  /// No description provided for @castModeRelayBanner.
  ///
  /// In en, this message translates to:
  /// **'LAN relay active · keep device awake'**
  String get castModeRelayBanner;

  /// No description provided for @castResumeLocally.
  ///
  /// In en, this message translates to:
  /// **'Continue on This Device'**
  String get castResumeLocally;

  /// No description provided for @searchPinyinSuggestionsLabel.
  ///
  /// In en, this message translates to:
  /// **'Local Suggestions'**
  String get searchPinyinSuggestionsLabel;

  /// No description provided for @lanPushTitle.
  ///
  /// In en, this message translates to:
  /// **'Send from Phone (LAN QR)'**
  String get lanPushTitle;

  /// No description provided for @lanPushSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Scan with your phone camera on the same Wi-Fi to send URLs, subtitles, server addresses, or a TMDB key.'**
  String get lanPushSubtitle;

  /// No description provided for @lanPushScanHint.
  ///
  /// In en, this message translates to:
  /// **'Open this link on a phone on the same Wi-Fi to view and copy the sanitized Markdown report.'**
  String get lanPushScanHint;

  /// No description provided for @lanPushReceivedToast.
  ///
  /// In en, this message translates to:
  /// **'Received from phone: {kind}'**
  String lanPushReceivedToast(String kind);

  /// No description provided for @lanPushSecurityNote.
  ///
  /// In en, this message translates to:
  /// **'One-time 192-bit token on local Wi-Fi only. Port closes immediately when this dialog closes.'**
  String get lanPushSecurityNote;

  /// No description provided for @lanPushRetry.
  ///
  /// In en, this message translates to:
  /// **'Retry'**
  String get lanPushRetry;

  /// No description provided for @crashBlackboxTitle.
  ///
  /// In en, this message translates to:
  /// **'Crash & Playback Diagnostics'**
  String get crashBlackboxTitle;

  /// No description provided for @crashBlackboxAbnormalExit.
  ///
  /// In en, this message translates to:
  /// **'ABNORMAL EXIT'**
  String get crashBlackboxAbnormalExit;

  /// No description provided for @crashBlackboxNormalExit.
  ///
  /// In en, this message translates to:
  /// **'NORMAL EXIT'**
  String get crashBlackboxNormalExit;

  /// No description provided for @crashBlackboxQrExport.
  ///
  /// In en, this message translates to:
  /// **'QR Export'**
  String get crashBlackboxQrExport;

  /// No description provided for @crashBlackboxQrTitle.
  ///
  /// In en, this message translates to:
  /// **'Scan QR to Export to Phone'**
  String get crashBlackboxQrTitle;

  /// No description provided for @crashBlackboxQrUnavailable.
  ///
  /// In en, this message translates to:
  /// **'LAN QR export requires an active local core.'**
  String get crashBlackboxQrUnavailable;

  /// No description provided for @crashBlackboxClearLogs.
  ///
  /// In en, this message translates to:
  /// **'Clear Logs'**
  String get crashBlackboxClearLogs;

  /// No description provided for @crashBlackboxClearedToast.
  ///
  /// In en, this message translates to:
  /// **'Local diagnostic logs cleared.'**
  String get crashBlackboxClearedToast;

  /// No description provided for @lanSyncTitle.
  ///
  /// In en, this message translates to:
  /// **'LAN Watch-Progress Sync'**
  String get lanSyncTitle;

  /// No description provided for @lanSyncSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Automatically discover Fira Player devices on the same Wi-Fi to merge watch history and resume positions without a NAS or server.'**
  String get lanSyncSubtitle;

  /// No description provided for @lanSyncEnable.
  ///
  /// In en, this message translates to:
  /// **'Enable LAN progress sync'**
  String get lanSyncEnable;

  /// No description provided for @lanSyncPrivacyNote.
  ///
  /// In en, this message translates to:
  /// **'Progress Only · Zero Credentials'**
  String get lanSyncPrivacyNote;

  /// No description provided for @lanSyncPeersOnline.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 device online} other{{count} devices online}}'**
  String lanSyncPeersOnline(int count);

  /// No description provided for @lanSyncNoPeers.
  ///
  /// In en, this message translates to:
  /// **'Listening on local Wi-Fi… Open Fira Player on another device on the same network.'**
  String get lanSyncNoPeers;

  /// No description provided for @lanSyncSyncNow.
  ///
  /// In en, this message translates to:
  /// **'Sync Now'**
  String get lanSyncSyncNow;

  /// No description provided for @lanSyncMergedToast.
  ///
  /// In en, this message translates to:
  /// **'LAN sync complete · merged {merged} updates from {peers} devices'**
  String lanSyncMergedToast(int merged, int peers);

  /// No description provided for @playerDoviShaderFallback.
  ///
  /// In en, this message translates to:
  /// **'Experimental Dolby Vision P5 Static Shader'**
  String get playerDoviShaderFallback;

  /// No description provided for @playerDoviShaderFallbackDesc.
  ///
  /// In en, this message translates to:
  /// **'Applies an experimental static color transform for Dolby Vision Profile 5. It does not apply frame-level RPU metadata and may be inaccurate.'**
  String get playerDoviShaderFallbackDesc;

  /// No description provided for @playerLowRamProfileBadge.
  ///
  /// In en, this message translates to:
  /// **'Low-RAM Adaptive Profile'**
  String get playerLowRamProfileBadge;

  /// No description provided for @playerPgsUnsupportedHint.
  ///
  /// In en, this message translates to:
  /// **'This build lacks a PGS bitmap subtitle decoder; select a text subtitle track instead.'**
  String get playerPgsUnsupportedHint;

  /// No description provided for @playerLinkRefreshedToast.
  ///
  /// In en, this message translates to:
  /// **'Stream link expired — refreshed automatically.'**
  String get playerLinkRefreshedToast;

  /// No description provided for @playerStallDowngradePrompt.
  ///
  /// In en, this message translates to:
  /// **'Frequent buffering detected. Lower stream quality for smoother playback?'**
  String get playerStallDowngradePrompt;

  /// No description provided for @communitySourceUnofficialBadge.
  ///
  /// In en, this message translates to:
  /// **'Community · Unofficial'**
  String get communitySourceUnofficialBadge;

  /// No description provided for @communityBridgeTitle.
  ///
  /// In en, this message translates to:
  /// **'Community Source Bridge'**
  String get communityBridgeTitle;

  /// No description provided for @communitySourcesCountSubtitle.
  ///
  /// In en, this message translates to:
  /// **'{count} user-imported source(s)'**
  String communitySourcesCountSubtitle(int count);

  /// No description provided for @communityAddSourceTitle.
  ///
  /// In en, this message translates to:
  /// **'Add Community Source'**
  String get communityAddSourceTitle;

  /// No description provided for @communityAddSourceBtn.
  ///
  /// In en, this message translates to:
  /// **'Add Source'**
  String get communityAddSourceBtn;

  /// No description provided for @communityRevokeTooltip.
  ///
  /// In en, this message translates to:
  /// **'Revoke consent & clear sources'**
  String get communityRevokeTooltip;

  /// No description provided for @communitySourceRevokedSnack.
  ///
  /// In en, this message translates to:
  /// **'Consent revoked and all imported community sources cleared.'**
  String get communitySourceRevokedSnack;

  /// No description provided for @communityImportSuccessSnack.
  ///
  /// In en, this message translates to:
  /// **'Imported {count} community source(s).'**
  String communityImportSuccessSnack(int count);

  /// No description provided for @communityUnavailableKidsTitle.
  ///
  /// In en, this message translates to:
  /// **'Blocked in Kids Mode'**
  String get communityUnavailableKidsTitle;

  /// No description provided for @communityUnavailableKidsBody.
  ///
  /// In en, this message translates to:
  /// **'Third-party community sources are automatically disabled while Kids Mode is active.'**
  String get communityUnavailableKidsBody;

  /// No description provided for @communityUnavailableAppStoreTitle.
  ///
  /// In en, this message translates to:
  /// **'Unavailable on App Store Build'**
  String get communityUnavailableAppStoreTitle;

  /// No description provided for @communityUnavailableAppStoreBody.
  ///
  /// In en, this message translates to:
  /// **'Community Source Bridge is disabled in App Store distribution builds.'**
  String get communityUnavailableAppStoreBody;

  /// No description provided for @communityConsentGateTitle.
  ///
  /// In en, this message translates to:
  /// **'Disabled by Default · Informed Consent Required'**
  String get communityConsentGateTitle;

  /// No description provided for @communityConsentGateBody.
  ///
  /// In en, this message translates to:
  /// **'Fira Player ships zero built-in feeds or subscriptions. Enable this neutral parser only if you intend to import your own community-authored JSON/XML sources.'**
  String get communityConsentGateBody;

  /// No description provided for @communityReviewDisclaimerBtn.
  ///
  /// In en, this message translates to:
  /// **'Review Disclaimer & Enable'**
  String get communityReviewDisclaimerBtn;

  /// No description provided for @communityUnofficialBannerBody.
  ///
  /// In en, this message translates to:
  /// **'User-supplied third-party feeds · Not affiliated with, verified, or hosted by Fira Player.'**
  String get communityUnofficialBannerBody;

  /// No description provided for @communitySearchHint.
  ///
  /// In en, this message translates to:
  /// **'Search inside {name}...'**
  String communitySearchHint(String name);

  /// No description provided for @communityCategoryAll.
  ///
  /// In en, this message translates to:
  /// **'All'**
  String get communityCategoryAll;

  /// No description provided for @communityEmptySourcesTitle.
  ///
  /// In en, this message translates to:
  /// **'No Community Sources Added'**
  String get communityEmptySourcesTitle;

  /// No description provided for @communityEmptySourcesBody.
  ///
  /// In en, this message translates to:
  /// **'Tap \"Add Source\" above to import a user-supplied JSON/XML feed URL or subscription manifest.'**
  String get communityEmptySourcesBody;

  /// No description provided for @communitySourcePausedTitle.
  ///
  /// In en, this message translates to:
  /// **'Source Disabled'**
  String get communitySourcePausedTitle;

  /// No description provided for @communityNoResultsTitle.
  ///
  /// In en, this message translates to:
  /// **'No Videos Found'**
  String get communityNoResultsTitle;

  /// No description provided for @communityPrevPageBtn.
  ///
  /// In en, this message translates to:
  /// **'Prev'**
  String get communityPrevPageBtn;

  /// No description provided for @communityNextPageBtn.
  ///
  /// In en, this message translates to:
  /// **'Next'**
  String get communityNextPageBtn;

  /// No description provided for @communityToggleSourceDisable.
  ///
  /// In en, this message translates to:
  /// **'Disable Source'**
  String get communityToggleSourceDisable;

  /// No description provided for @communityToggleSourceEnable.
  ///
  /// In en, this message translates to:
  /// **'Enable Source'**
  String get communityToggleSourceEnable;

  /// No description provided for @communityRemoveSourceMenu.
  ///
  /// In en, this message translates to:
  /// **'Remove Source'**
  String get communityRemoveSourceMenu;

  /// No description provided for @communityImportTabFeedUrl.
  ///
  /// In en, this message translates to:
  /// **'Feed URL'**
  String get communityImportTabFeedUrl;

  /// No description provided for @communityImportTabSubUrl.
  ///
  /// In en, this message translates to:
  /// **'Subscription'**
  String get communityImportTabSubUrl;

  /// No description provided for @communityImportTabPasteJson.
  ///
  /// In en, this message translates to:
  /// **'Paste JSON'**
  String get communityImportTabPasteJson;

  /// No description provided for @communitySourceNameLabel.
  ///
  /// In en, this message translates to:
  /// **'Source Name'**
  String get communitySourceNameLabel;

  /// No description provided for @communityPasteJsonLabel.
  ///
  /// In en, this message translates to:
  /// **'Subscription Manifest JSON or Source JSON'**
  String get communityPasteJsonLabel;

  /// No description provided for @communityQrImportBtn.
  ///
  /// In en, this message translates to:
  /// **'QR / Phone Push'**
  String get communityQrImportBtn;

  /// No description provided for @communityImportSubmitBtn.
  ///
  /// In en, this message translates to:
  /// **'Import'**
  String get communityImportSubmitBtn;

  /// No description provided for @communityNoPlayableEpisodes.
  ///
  /// In en, this message translates to:
  /// **'No playable http/https episodes available for this item.'**
  String get communityNoPlayableEpisodes;

  /// No description provided for @communityDisclaimerTitle.
  ///
  /// In en, this message translates to:
  /// **'Community Source Bridge Disclaimer'**
  String get communityDisclaimerTitle;

  /// No description provided for @communityDisclaimerIntro.
  ///
  /// In en, this message translates to:
  /// **'Please read carefully before enabling or importing any external community source.'**
  String get communityDisclaimerIntro;

  /// No description provided for @communityDisclaimerClause1Title.
  ///
  /// In en, this message translates to:
  /// **'1. Neutral Protocol Parser Only'**
  String get communityDisclaimerClause1Title;

  /// No description provided for @communityDisclaimerClause1Body.
  ///
  /// In en, this message translates to:
  /// **'Fira Player only provides a neutral, generic protocol parser for community-authored JSON/XML VOD feeds and subscription manifests. Fira Player does not host, index, proxy, or cache third-party media streams.'**
  String get communityDisclaimerClause1Body;

  /// No description provided for @communityDisclaimerClause2Title.
  ///
  /// In en, this message translates to:
  /// **'2. Strictly Unofficial Third-Party Origin'**
  String get communityDisclaimerClause2Title;

  /// No description provided for @communityDisclaimerClause2Body.
  ///
  /// In en, this message translates to:
  /// **'All rules, feeds, subscriptions, metadata, and playback URLs come exclusively from community or user-supplied sources. They are NOT official, NOT affiliated with, NOT verified, and NOT endorsed by Fira Player.'**
  String get communityDisclaimerClause2Body;

  /// No description provided for @communityDisclaimerClause3Title.
  ///
  /// In en, this message translates to:
  /// **'3. Zero Bundled Content & Strict Gating'**
  String get communityDisclaimerClause3Title;

  /// No description provided for @communityDisclaimerClause3Body.
  ///
  /// In en, this message translates to:
  /// **'Fira Player ships with zero built-in community sources or default subscriptions. This bridge is disabled by default, unavailable on App Store builds, blocked in Kids Mode, and can be revoked at any time to clear all imported sources.'**
  String get communityDisclaimerClause3Body;

  /// No description provided for @communityDisclaimerClause4Title.
  ///
  /// In en, this message translates to:
  /// **'4. User Legal & Copyright Responsibility'**
  String get communityDisclaimerClause4Title;

  /// No description provided for @communityDisclaimerClause4Body.
  ///
  /// In en, this message translates to:
  /// **'You are solely responsible for verifying that every source you import and every stream you play complies with applicable copyright, licensing, and local laws in your jurisdiction.'**
  String get communityDisclaimerClause4Body;

  /// No description provided for @communityDisclaimerAcceptCheckbox.
  ///
  /// In en, this message translates to:
  /// **'I understand all community sources are unofficial third-party content not provided by Fira Player, and I accept full legal & copyright responsibility.'**
  String get communityDisclaimerAcceptCheckbox;

  /// No description provided for @communityDisclaimerCancelBtn.
  ///
  /// In en, this message translates to:
  /// **'Cancel'**
  String get communityDisclaimerCancelBtn;

  /// No description provided for @communityDisclaimerConfirmBtn.
  ///
  /// In en, this message translates to:
  /// **'Accept & Enable'**
  String get communityDisclaimerConfirmBtn;

  /// No description provided for @commonCancel.
  ///
  /// In en, this message translates to:
  /// **'Cancel'**
  String get commonCancel;

  /// No description provided for @pluginsGenericActionFailed.
  ///
  /// In en, this message translates to:
  /// **'Operation failed. Please try again.'**
  String get pluginsGenericActionFailed;

  /// No description provided for @communityQrUnsupportedKind.
  ///
  /// In en, this message translates to:
  /// **'Unsupported QR payload type for Community Sources.'**
  String get communityQrUnsupportedKind;

  /// No description provided for @communityStreamBlockedSsrf.
  ///
  /// In en, this message translates to:
  /// **'Blocked unsafe or private-network stream URL.'**
  String get communityStreamBlockedSsrf;

  /// No description provided for @communityErrSsrfBlocked.
  ///
  /// In en, this message translates to:
  /// **'Blocked unsafe or private-network URL by security policy.'**
  String get communityErrSsrfBlocked;

  /// No description provided for @communityErrInvalidUrl.
  ///
  /// In en, this message translates to:
  /// **'Invalid URL format. Please enter a valid http/https address.'**
  String get communityErrInvalidUrl;

  /// No description provided for @communityErrTimeout.
  ///
  /// In en, this message translates to:
  /// **'Connection timed out. Please try again later.'**
  String get communityErrTimeout;

  /// No description provided for @communityErrResponseTooLarge.
  ///
  /// In en, this message translates to:
  /// **'Remote feed response exceeded the 4 MiB safety limit.'**
  String get communityErrResponseTooLarge;

  /// No description provided for @communityErrRedirectLimit.
  ///
  /// In en, this message translates to:
  /// **'Too many HTTP redirects from remote source.'**
  String get communityErrRedirectLimit;

  /// No description provided for @communityErrParseError.
  ///
  /// In en, this message translates to:
  /// **'Unable to parse feed or manifest format.'**
  String get communityErrParseError;

  /// No description provided for @communityErrDisclaimerRequired.
  ///
  /// In en, this message translates to:
  /// **'Please review and accept the disclaimer first.'**
  String get communityErrDisclaimerRequired;

  /// No description provided for @communityErrUnavailable.
  ///
  /// In en, this message translates to:
  /// **'Community Source Bridge is currently unavailable or disabled.'**
  String get communityErrUnavailable;

  /// No description provided for @communityErrHttpError.
  ///
  /// In en, this message translates to:
  /// **'Unable to reach the remote community source.'**
  String get communityErrHttpError;

  /// No description provided for @communityErrGeneric.
  ///
  /// In en, this message translates to:
  /// **'Operation failed. Please check the source and try again.'**
  String get communityErrGeneric;

  /// No description provided for @communityApiUrlLabel.
  ///
  /// In en, this message translates to:
  /// **'API URL (https://...)'**
  String get communityApiUrlLabel;

  /// No description provided for @communitySubManifestUrlLabel.
  ///
  /// In en, this message translates to:
  /// **'Subscription Manifest URL (https://...)'**
  String get communitySubManifestUrlLabel;

  /// No description provided for @communityRevokeConfirmBody.
  ///
  /// In en, this message translates to:
  /// **'This will disable Community Source Bridge and permanently remove all imported third-party sources. Continue?'**
  String get communityRevokeConfirmBody;

  /// No description provided for @communityRevokeConfirmBtn.
  ///
  /// In en, this message translates to:
  /// **'Clear All'**
  String get communityRevokeConfirmBtn;

  /// No description provided for @communityRemoveConfirmBody.
  ///
  /// In en, this message translates to:
  /// **'Remove \"{name}\" from your Community Source list?'**
  String communityRemoveConfirmBody(String name);

  /// No description provided for @communityRemoveConfirmBtn.
  ///
  /// In en, this message translates to:
  /// **'Remove'**
  String get communityRemoveConfirmBtn;

  /// No description provided for @communityFeedLoadFailedTitle.
  ///
  /// In en, this message translates to:
  /// **'Failed to Load Feed'**
  String get communityFeedLoadFailedTitle;

  /// No description provided for @castManualProbeFooterTitle.
  ///
  /// In en, this message translates to:
  /// **'Connect Manually by IP / UPnP URL'**
  String get castManualProbeFooterTitle;

  /// No description provided for @castManualFoundToast.
  ///
  /// In en, this message translates to:
  /// **'Found {name} ({host})'**
  String castManualFoundToast(String name, String host);

  /// No description provided for @lanPushKidsBlocked.
  ///
  /// In en, this message translates to:
  /// **'LAN phone push is disabled in Kids Mode.'**
  String get lanPushKidsBlocked;

  /// No description provided for @lanPushInvalidStreamScheme.
  ///
  /// In en, this message translates to:
  /// **'Rejected invalid stream URL scheme.'**
  String get lanPushInvalidStreamScheme;

  /// No description provided for @lanPushIptvImported.
  ///
  /// In en, this message translates to:
  /// **'IPTV playlist imported from phone.'**
  String get lanPushIptvImported;

  /// No description provided for @lanPushIptvFailed.
  ///
  /// In en, this message translates to:
  /// **'IPTV import failed: {error}'**
  String lanPushIptvFailed(String error);

  /// No description provided for @lanPushSubtitleSaved.
  ///
  /// In en, this message translates to:
  /// **'Subtitle saved: {fileName}'**
  String lanPushSubtitleSaved(String fileName);

  /// No description provided for @lanPushSubtitleFailed.
  ///
  /// In en, this message translates to:
  /// **'Subtitle save failed: {error}'**
  String lanPushSubtitleFailed(String error);

  /// No description provided for @lanPushServerUrlCopied.
  ///
  /// In en, this message translates to:
  /// **'Server URL copied. Paste it in Sources to connect.'**
  String get lanPushServerUrlCopied;

  /// No description provided for @lanPushTmdbSaved.
  ///
  /// In en, this message translates to:
  /// **'TMDB API key saved.'**
  String get lanPushTmdbSaved;

  /// No description provided for @lanPushTmdbFailed.
  ///
  /// In en, this message translates to:
  /// **'Failed to save TMDB key: {error}'**
  String lanPushTmdbFailed(String error);

  /// No description provided for @lanPushKindStreamUrl.
  ///
  /// In en, this message translates to:
  /// **'Stream URL'**
  String get lanPushKindStreamUrl;

  /// No description provided for @lanPushKindIptvUrl.
  ///
  /// In en, this message translates to:
  /// **'IPTV URL'**
  String get lanPushKindIptvUrl;

  /// No description provided for @lanPushKindIptvPlaylist.
  ///
  /// In en, this message translates to:
  /// **'IPTV Playlist'**
  String get lanPushKindIptvPlaylist;

  /// No description provided for @lanPushKindCommunitySource.
  ///
  /// In en, this message translates to:
  /// **'Community Source'**
  String get lanPushKindCommunitySource;

  /// No description provided for @lanPushKindSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Subtitle'**
  String get lanPushKindSubtitle;

  /// No description provided for @lanPushKindServerUrl.
  ///
  /// In en, this message translates to:
  /// **'Server URL'**
  String get lanPushKindServerUrl;

  /// No description provided for @lanPushKindTmdbKey.
  ///
  /// In en, this message translates to:
  /// **'TMDB Key'**
  String get lanPushKindTmdbKey;

  /// No description provided for @lanPushSessionExpired.
  ///
  /// In en, this message translates to:
  /// **'QR session expired for security.'**
  String get lanPushSessionExpired;

  /// No description provided for @lanPushRegenerateBtn.
  ///
  /// In en, this message translates to:
  /// **'Regenerate QR'**
  String get lanPushRegenerateBtn;

  /// No description provided for @lanPushExpiresIn.
  ///
  /// In en, this message translates to:
  /// **'Expires in {time}'**
  String lanPushExpiresIn(String time);

  /// No description provided for @deepLinkProfileRestricted.
  ///
  /// In en, this message translates to:
  /// **'This title is restricted or unavailable for the active profile.'**
  String get deepLinkProfileRestricted;

  /// No description provided for @deepLinkKidsBlockedOpenUrl.
  ///
  /// In en, this message translates to:
  /// **'External URL playback is disabled in Kids Mode.'**
  String get deepLinkKidsBlockedOpenUrl;

  /// No description provided for @deepLinkKidsBlockedRuleImport.
  ///
  /// In en, this message translates to:
  /// **'Rule plugin import is disabled in Kids Mode.'**
  String get deepLinkKidsBlockedRuleImport;

  /// No description provided for @deepLinkAppStoreBlockedRuleImport.
  ///
  /// In en, this message translates to:
  /// **'Rule plugins are disabled in App Store builds.'**
  String get deepLinkAppStoreBlockedRuleImport;

  /// No description provided for @crashBlackboxClearConfirmTitle.
  ///
  /// In en, this message translates to:
  /// **'Clear Diagnostic Logs?'**
  String get crashBlackboxClearConfirmTitle;

  /// No description provided for @crashBlackboxClearConfirmBody.
  ///
  /// In en, this message translates to:
  /// **'This permanently deletes local crash breadcrumbs, render snapshots, and diagnostic logs.'**
  String get crashBlackboxClearConfirmBody;

  /// No description provided for @crashBlackboxExitHistoryTitle.
  ///
  /// In en, this message translates to:
  /// **'Android Exit History'**
  String get crashBlackboxExitHistoryTitle;

  /// No description provided for @crashBlackboxRenderSnapshotTitle.
  ///
  /// In en, this message translates to:
  /// **'mpv Render Snapshot'**
  String get crashBlackboxRenderSnapshotTitle;

  /// No description provided for @engineAdvancedTuningTitle.
  ///
  /// In en, this message translates to:
  /// **'Advanced Engine Tuning'**
  String get engineAdvancedTuningTitle;

  /// No description provided for @engineAdvancedTuningSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Hardware decoding, HDR tone mapping, passthrough, cache & mpv.conf'**
  String get engineAdvancedTuningSubtitle;

  /// No description provided for @qrPayloadTooLongError.
  ///
  /// In en, this message translates to:
  /// **'Link is too long for a QR code. Use Copy instead.'**
  String get qrPayloadTooLongError;

  /// No description provided for @networkReuseSavedHostHeading.
  ///
  /// In en, this message translates to:
  /// **'Reuse saved NAS / server (skip IP & password)'**
  String get networkReuseSavedHostHeading;

  /// No description provided for @sourcesAddSiblingFolder.
  ///
  /// In en, this message translates to:
  /// **'Add another folder on this host'**
  String get sourcesAddSiblingFolder;

  /// No description provided for @sourcesForceRescanSource.
  ///
  /// In en, this message translates to:
  /// **'Force Rescan Source'**
  String get sourcesForceRescanSource;

  /// No description provided for @sourcesScanErrorDetailTitle.
  ///
  /// In en, this message translates to:
  /// **'Scan Error Details'**
  String get sourcesScanErrorDetailTitle;

  /// No description provided for @sourcesCopyErrorBtn.
  ///
  /// In en, this message translates to:
  /// **'Copy Error'**
  String get sourcesCopyErrorBtn;

  /// No description provided for @sourcesErrorCopied.
  ///
  /// In en, this message translates to:
  /// **'Error details copied to clipboard'**
  String get sourcesErrorCopied;

  /// No description provided for @mediaDetailMetadataLocked.
  ///
  /// In en, this message translates to:
  /// **'Metadata Locked'**
  String get mediaDetailMetadataLocked;

  /// No description provided for @mediaDetailMetadataLockedHint.
  ///
  /// In en, this message translates to:
  /// **'Protected by local NFO lockdata — automatic scraping will not overwrite it.'**
  String get mediaDetailMetadataLockedHint;

  /// No description provided for @homeRemovedFromContinueWatching.
  ///
  /// In en, this message translates to:
  /// **'Removed from Continue Watching'**
  String get homeRemovedFromContinueWatching;

  /// No description provided for @downloadsAutoDownloadOff.
  ///
  /// In en, this message translates to:
  /// **'Off'**
  String get downloadsAutoDownloadOff;

  /// No description provided for @downloadsReservedLabel.
  ///
  /// In en, this message translates to:
  /// **'Reserved'**
  String get downloadsReservedLabel;

  /// No description provided for @downloadsSourceChangedNotice.
  ///
  /// In en, this message translates to:
  /// **'Source file changed since download started. Please re-download.'**
  String get downloadsSourceChangedNotice;

  /// No description provided for @downloadsRedownloadBtn.
  ///
  /// In en, this message translates to:
  /// **'Re-download'**
  String get downloadsRedownloadBtn;

  /// No description provided for @downloadsPauseAllBtn.
  ///
  /// In en, this message translates to:
  /// **'Pause All'**
  String get downloadsPauseAllBtn;

  /// No description provided for @downloadsResumeAllBtn.
  ///
  /// In en, this message translates to:
  /// **'Resume All'**
  String get downloadsResumeAllBtn;

  /// No description provided for @downloadsRetryFailedBtn.
  ///
  /// In en, this message translates to:
  /// **'Retry Failed'**
  String get downloadsRetryFailedBtn;

  /// No description provided for @downloadsClearCompletedBtn.
  ///
  /// In en, this message translates to:
  /// **'Clear Completed'**
  String get downloadsClearCompletedBtn;

  /// No description provided for @downloadsBulkPausedCount.
  ///
  /// In en, this message translates to:
  /// **'Paused {count} download(s)'**
  String downloadsBulkPausedCount(int count);

  /// No description provided for @downloadsBulkResumedCount.
  ///
  /// In en, this message translates to:
  /// **'Resumed {count} download(s)'**
  String downloadsBulkResumedCount(int count);

  /// No description provided for @downloadsBulkRetriedCount.
  ///
  /// In en, this message translates to:
  /// **'Retrying {count} failed download(s)'**
  String downloadsBulkRetriedCount(int count);

  /// No description provided for @downloadsBulkClearedCount.
  ///
  /// In en, this message translates to:
  /// **'Cleared {count} completed download(s)'**
  String downloadsBulkClearedCount(int count);

  /// No description provided for @downloadsBulkNoneAffected.
  ///
  /// In en, this message translates to:
  /// **'No matching downloads in queue'**
  String get downloadsBulkNoneAffected;

  /// No description provided for @sourcesCancelScanBtn.
  ///
  /// In en, this message translates to:
  /// **'Cancel Scan'**
  String get sourcesCancelScanBtn;

  /// No description provided for @sourcesScanCancelledSnack.
  ///
  /// In en, this message translates to:
  /// **'Scan cancelled'**
  String get sourcesScanCancelledSnack;

  /// No description provided for @sourcesDiagnoseBtn.
  ///
  /// In en, this message translates to:
  /// **'Diagnose'**
  String get sourcesDiagnoseBtn;

  /// No description provided for @sourcesDiagnoseTitle.
  ///
  /// In en, this message translates to:
  /// **'Connection Diagnostics'**
  String get sourcesDiagnoseTitle;

  /// No description provided for @sourcesDiagnoseLatency.
  ///
  /// In en, this message translates to:
  /// **'{ms} ms'**
  String sourcesDiagnoseLatency(int ms);

  /// No description provided for @sourcesDiagnoseStage.
  ///
  /// In en, this message translates to:
  /// **'Stage: {stage}'**
  String sourcesDiagnoseStage(String stage);

  /// No description provided for @sourcesDiagnoseEntryCount.
  ///
  /// In en, this message translates to:
  /// **'{count} entries'**
  String sourcesDiagnoseEntryCount(int count);

  /// No description provided for @sourcesDiagnoseWritable.
  ///
  /// In en, this message translates to:
  /// **'Writable'**
  String get sourcesDiagnoseWritable;

  /// No description provided for @sourcesDiagnoseReadOnly.
  ///
  /// In en, this message translates to:
  /// **'Read-only'**
  String get sourcesDiagnoseReadOnly;

  /// No description provided for @taskBannerRetryBtn.
  ///
  /// In en, this message translates to:
  /// **'Retry'**
  String get taskBannerRetryBtn;

  /// No description provided for @taskBannerViewErrorBtn.
  ///
  /// In en, this message translates to:
  /// **'View Error'**
  String get taskBannerViewErrorBtn;

  /// No description provided for @taskBannerErrorDialogTitle.
  ///
  /// In en, this message translates to:
  /// **'Background Task Error'**
  String get taskBannerErrorDialogTitle;

  /// No description provided for @editMetaWriteNfoTitle.
  ///
  /// In en, this message translates to:
  /// **'Write .nfo file on save'**
  String get editMetaWriteNfoTitle;

  /// No description provided for @editMetaWriteNfoSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Export updated title, overview, rating, and external IDs to local or writable NAS .nfo sidecar.'**
  String get editMetaWriteNfoSubtitle;

  /// No description provided for @editMetaNfoWriteFailed.
  ///
  /// In en, this message translates to:
  /// **'Metadata saved, but writing .nfo failed: {error}'**
  String editMetaNfoWriteFailed(String error);

  /// No description provided for @scrobblerBangumiSyncWatchingBtn.
  ///
  /// In en, this message translates to:
  /// **'Sync Watching'**
  String get scrobblerBangumiSyncWatchingBtn;

  /// No description provided for @scrobblerBangumiWatchingSummary.
  ///
  /// In en, this message translates to:
  /// **'Bangumi watching synced: {count} anime in progress'**
  String scrobblerBangumiWatchingSummary(int count);

  /// No description provided for @scrobblerBangumiWatchingEmpty.
  ///
  /// In en, this message translates to:
  /// **'Bangumi connected — no watching anime found'**
  String get scrobblerBangumiWatchingEmpty;

  /// No description provided for @scrobblerSimklSyncHistoryBtn.
  ///
  /// In en, this message translates to:
  /// **'Sync History'**
  String get scrobblerSimklSyncHistoryBtn;

  /// No description provided for @scrobblerSimklSyncSummary.
  ///
  /// In en, this message translates to:
  /// **'Simkl sync complete: {pulled} pulled, {matched} matched, {updated} updated'**
  String scrobblerSimklSyncSummary(int pulled, int matched, int updated);

  /// No description provided for @scrobblerSimklSyncOk.
  ///
  /// In en, this message translates to:
  /// **'Simkl credentials verified and history synced'**
  String get scrobblerSimklSyncOk;

  /// No description provided for @crashBlackboxPerfTelemetryTitle.
  ///
  /// In en, this message translates to:
  /// **'Performance Telemetry (P95)'**
  String get crashBlackboxPerfTelemetryTitle;

  /// No description provided for @crashBlackboxPerfTelemetryEmpty.
  ///
  /// In en, this message translates to:
  /// **'No latency samples recorded in this session yet.'**
  String get crashBlackboxPerfTelemetryEmpty;

  /// No description provided for @doviWizardEntryTitle.
  ///
  /// In en, this message translates to:
  /// **'Dolby Vision P5 + RPU Self-Check'**
  String get doviWizardEntryTitle;

  /// No description provided for @doviWizardEntrySubtitle.
  ///
  /// In en, this message translates to:
  /// **'Verify IPTPQc2 color reshaping with the built-in 720p24 test card & live telemetry'**
  String get doviWizardEntrySubtitle;

  /// No description provided for @doviWizardPageTitle.
  ///
  /// In en, this message translates to:
  /// **'Dolby Vision P5 Self-Check'**
  String get doviWizardPageTitle;

  /// No description provided for @doviWizardStepProbe.
  ///
  /// In en, this message translates to:
  /// **'1. Probe'**
  String get doviWizardStepProbe;

  /// No description provided for @doviWizardStepCard.
  ///
  /// In en, this message translates to:
  /// **'2. Color Card'**
  String get doviWizardStepCard;

  /// No description provided for @doviWizardStepVerdict.
  ///
  /// In en, this message translates to:
  /// **'3. Verdict'**
  String get doviWizardStepVerdict;

  /// No description provided for @doviWizardBackBtn.
  ///
  /// In en, this message translates to:
  /// **'Back'**
  String get doviWizardBackBtn;

  /// No description provided for @doviWizardReprobeBtn.
  ///
  /// In en, this message translates to:
  /// **'Re-probe'**
  String get doviWizardReprobeBtn;

  /// No description provided for @doviWizardStartCardBtn.
  ///
  /// In en, this message translates to:
  /// **'Run Live Color Card'**
  String get doviWizardStartCardBtn;

  /// No description provided for @doviWizardResolvedRouteTitle.
  ///
  /// In en, this message translates to:
  /// **'Resolved Dolby Vision P5 Route'**
  String get doviWizardResolvedRouteTitle;

  /// No description provided for @doviWizardRouteTier3Media3.
  ///
  /// In en, this message translates to:
  /// **'Tier 3 · Android Media3 Hardware DV'**
  String get doviWizardRouteTier3Media3;

  /// No description provided for @doviWizardRouteTier2AndroidHdr10.
  ///
  /// In en, this message translates to:
  /// **'Tier 2 · Android libmpv HDR10 (Vulkan)'**
  String get doviWizardRouteTier2AndroidHdr10;

  /// No description provided for @doviWizardRouteTier2DesktopHdr.
  ///
  /// In en, this message translates to:
  /// **'Tier 2 · Desktop Native HDR10 / EDR'**
  String get doviWizardRouteTier2DesktopHdr;

  /// No description provided for @doviWizardRouteTier1LibmpvSdr.
  ///
  /// In en, this message translates to:
  /// **'Tier 1 · libmpv SDR Tone-Mapped'**
  String get doviWizardRouteTier1LibmpvSdr;

  /// No description provided for @doviWizardManifestSectionTitle.
  ///
  /// In en, this message translates to:
  /// **'Bundled libmpv & libdovi Capability'**
  String get doviWizardManifestSectionTitle;

  /// No description provided for @doviWizardManifestPresentLabel.
  ///
  /// In en, this message translates to:
  /// **'Capability Manifest'**
  String get doviWizardManifestPresentLabel;

  /// No description provided for @doviWizardPlHaveDoviLabel.
  ///
  /// In en, this message translates to:
  /// **'libplacebo PL_HAVE_DOVI'**
  String get doviWizardPlHaveDoviLabel;

  /// No description provided for @doviWizardPlHaveLibdoviLabel.
  ///
  /// In en, this message translates to:
  /// **'libplacebo PL_HAVE_LIBDOVI'**
  String get doviWizardPlHaveLibdoviLabel;

  /// No description provided for @doviWizardLibdoviVersionLabel.
  ///
  /// In en, this message translates to:
  /// **'libdovi Version'**
  String get doviWizardLibdoviVersionLabel;

  /// No description provided for @doviWizardRpuSymbolsLabel.
  ///
  /// In en, this message translates to:
  /// **'RPU Symbols ({present}/{total})'**
  String doviWizardRpuSymbolsLabel(int present, int total);

  /// No description provided for @doviWizardPlatformSectionTitle.
  ///
  /// In en, this message translates to:
  /// **'Display & Decoder Capabilities'**
  String get doviWizardPlatformSectionTitle;

  /// No description provided for @doviWizardAndroidDisplayDvLabel.
  ///
  /// In en, this message translates to:
  /// **'Display Dolby Vision'**
  String get doviWizardAndroidDisplayDvLabel;

  /// No description provided for @doviWizardAndroidDisplayHdr10Label.
  ///
  /// In en, this message translates to:
  /// **'Display HDR10 / HDR10+'**
  String get doviWizardAndroidDisplayHdr10Label;

  /// No description provided for @doviWizardAndroidHwDvP5Label.
  ///
  /// In en, this message translates to:
  /// **'MediaCodec HW DV Profile 5'**
  String get doviWizardAndroidHwDvP5Label;

  /// No description provided for @doviWizardMaxLuminanceLabel.
  ///
  /// In en, this message translates to:
  /// **'Peak Luminance'**
  String get doviWizardMaxLuminanceLabel;

  /// No description provided for @doviWizardDesktopBackendLabel.
  ///
  /// In en, this message translates to:
  /// **'Desktop HDR Backend'**
  String get doviWizardDesktopBackendLabel;

  /// No description provided for @doviWizardDesktopRenderModeLabel.
  ///
  /// In en, this message translates to:
  /// **'Render Mode'**
  String get doviWizardDesktopRenderModeLabel;

  /// No description provided for @doviWizardDesktopHdrSupportedLabel.
  ///
  /// In en, this message translates to:
  /// **'Display HDR Supported'**
  String get doviWizardDesktopHdrSupportedLabel;

  /// No description provided for @doviWizardDesktopHdrActiveLabel.
  ///
  /// In en, this message translates to:
  /// **'OS HDR / EDR Active'**
  String get doviWizardDesktopHdrActiveLabel;

  /// No description provided for @doviWizardDesktopAcmLabel.
  ///
  /// In en, this message translates to:
  /// **'Windows ACM Active'**
  String get doviWizardDesktopAcmLabel;

  /// No description provided for @doviWizardDesktopSdrWhiteLabel.
  ///
  /// In en, this message translates to:
  /// **'SDR White Level'**
  String get doviWizardDesktopSdrWhiteLabel;

  /// No description provided for @doviWizardStatusYes.
  ///
  /// In en, this message translates to:
  /// **'Yes'**
  String get doviWizardStatusYes;

  /// No description provided for @doviWizardStatusNo.
  ///
  /// In en, this message translates to:
  /// **'No'**
  String get doviWizardStatusNo;

  /// No description provided for @doviWizardStatusUnavailable.
  ///
  /// In en, this message translates to:
  /// **'Unavailable'**
  String get doviWizardStatusUnavailable;

  /// No description provided for @doviWizardNitsValue.
  ///
  /// In en, this message translates to:
  /// **'{nits} nits'**
  String doviWizardNitsValue(int nits);

  /// No description provided for @doviWizardTierOverrideLabel.
  ///
  /// In en, this message translates to:
  /// **'Test Route'**
  String get doviWizardTierOverrideLabel;

  /// No description provided for @doviWizardTierAuto.
  ///
  /// In en, this message translates to:
  /// **'Auto'**
  String get doviWizardTierAuto;

  /// No description provided for @doviWizardTierMedia3.
  ///
  /// In en, this message translates to:
  /// **'Tier 3 Media3'**
  String get doviWizardTierMedia3;

  /// No description provided for @doviWizardTierAndroidHdr10.
  ///
  /// In en, this message translates to:
  /// **'Tier 2 HDR10'**
  String get doviWizardTierAndroidHdr10;

  /// No description provided for @doviWizardTierDesktopHdr.
  ///
  /// In en, this message translates to:
  /// **'Desktop HDR'**
  String get doviWizardTierDesktopHdr;

  /// No description provided for @doviWizardTierLibmpvSdr.
  ///
  /// In en, this message translates to:
  /// **'Tier 1 libmpv'**
  String get doviWizardTierLibmpvSdr;

  /// No description provided for @doviWizardUnderlayActiveHint.
  ///
  /// In en, this message translates to:
  /// **'Native hardware surface active — compare the video above with the calibrated swatches below.'**
  String get doviWizardUnderlayActiveHint;

  /// No description provided for @doviWizardPlaybackStarting.
  ///
  /// In en, this message translates to:
  /// **'Starting Dolby Vision Profile 5 color card…'**
  String get doviWizardPlaybackStarting;

  /// No description provided for @doviWizardPlaybackError.
  ///
  /// In en, this message translates to:
  /// **'Playback failed: {error}'**
  String doviWizardPlaybackError(String error);

  /// No description provided for @doviWizardSwatchesTitle.
  ///
  /// In en, this message translates to:
  /// **'Calibrated Reference Swatches (3×2)'**
  String get doviWizardSwatchesTitle;

  /// No description provided for @doviWizardSwatchesSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Compare the live card against these 6 calibrated targets. Unreshaped IPTPQc2 shifts Red to magenta, Blue to green, and Skin to violet.'**
  String get doviWizardSwatchesSubtitle;

  /// No description provided for @doviWizardSwatchDiffuseWhite.
  ///
  /// In en, this message translates to:
  /// **'Diffuse White'**
  String get doviWizardSwatchDiffuseWhite;

  /// No description provided for @doviWizardSwatchNeutralGray.
  ///
  /// In en, this message translates to:
  /// **'Neutral Gray 18%'**
  String get doviWizardSwatchNeutralGray;

  /// No description provided for @doviWizardSwatchCinemaRed.
  ///
  /// In en, this message translates to:
  /// **'Cinema Red'**
  String get doviWizardSwatchCinemaRed;

  /// No description provided for @doviWizardSwatchEmeraldGreen.
  ///
  /// In en, this message translates to:
  /// **'Emerald Green'**
  String get doviWizardSwatchEmeraldGreen;

  /// No description provided for @doviWizardSwatchCobaltBlue.
  ///
  /// In en, this message translates to:
  /// **'Cobalt Blue'**
  String get doviWizardSwatchCobaltBlue;

  /// No description provided for @doviWizardSwatchWarmSkin.
  ///
  /// In en, this message translates to:
  /// **'Warm Skin'**
  String get doviWizardSwatchWarmSkin;

  /// No description provided for @doviWizardUnreshapedCue.
  ///
  /// In en, this message translates to:
  /// **'Unreshaped: {hex}'**
  String doviWizardUnreshapedCue(String hex);

  /// No description provided for @doviWizardTelemetryTitle.
  ///
  /// In en, this message translates to:
  /// **'Live Pipeline Telemetry'**
  String get doviWizardTelemetryTitle;

  /// No description provided for @doviWizardBadgeContainerP5.
  ///
  /// In en, this message translates to:
  /// **'DV P5 Container'**
  String get doviWizardBadgeContainerP5;

  /// No description provided for @doviWizardBadgeRpuActive.
  ///
  /// In en, this message translates to:
  /// **'RPU Active'**
  String get doviWizardBadgeRpuActive;

  /// No description provided for @doviWizardBadgeRpuInactive.
  ///
  /// In en, this message translates to:
  /// **'RPU Inactive'**
  String get doviWizardBadgeRpuInactive;

  /// No description provided for @doviWizardBadgeShaderFallback.
  ///
  /// In en, this message translates to:
  /// **'Static Shader'**
  String get doviWizardBadgeShaderFallback;

  /// No description provided for @doviWizardMetricVo.
  ///
  /// In en, this message translates to:
  /// **'Video Out'**
  String get doviWizardMetricVo;

  /// No description provided for @doviWizardMetricHwdec.
  ///
  /// In en, this message translates to:
  /// **'Decoder'**
  String get doviWizardMetricHwdec;

  /// No description provided for @doviWizardMetricMatrix.
  ///
  /// In en, this message translates to:
  /// **'Color Matrix'**
  String get doviWizardMetricMatrix;

  /// No description provided for @doviWizardMetricTransfer.
  ///
  /// In en, this message translates to:
  /// **'Primaries / Transfer'**
  String get doviWizardMetricTransfer;

  /// No description provided for @doviWizardMetricOutTransfer.
  ///
  /// In en, this message translates to:
  /// **'Output Gamma'**
  String get doviWizardMetricOutTransfer;

  /// No description provided for @doviWizardMetricSigPeak.
  ///
  /// In en, this message translates to:
  /// **'Signal Peak'**
  String get doviWizardMetricSigPeak;

  /// No description provided for @doviWizardMetricPixFmt.
  ///
  /// In en, this message translates to:
  /// **'Pixel Format'**
  String get doviWizardMetricPixFmt;

  /// No description provided for @doviWizardMetricFrames.
  ///
  /// In en, this message translates to:
  /// **'Frames / Dropped'**
  String get doviWizardMetricFrames;

  /// No description provided for @doviWizardVisualCheckPrompt.
  ///
  /// In en, this message translates to:
  /// **'How does the live color card look?'**
  String get doviWizardVisualCheckPrompt;

  /// No description provided for @doviWizardConfirmAccurate.
  ///
  /// In en, this message translates to:
  /// **'Accurate'**
  String get doviWizardConfirmAccurate;

  /// No description provided for @doviWizardConfirmColorCast.
  ///
  /// In en, this message translates to:
  /// **'Purple / Green Cast'**
  String get doviWizardConfirmColorCast;

  /// No description provided for @doviWizardConfirmBlackScreen.
  ///
  /// In en, this message translates to:
  /// **'Black Screen'**
  String get doviWizardConfirmBlackScreen;

  /// No description provided for @doviWizardVerdictTier3Title.
  ///
  /// In en, this message translates to:
  /// **'Tier 3 Native Dolby Vision Verified'**
  String get doviWizardVerdictTier3Title;

  /// No description provided for @doviWizardVerdictTier3Desc.
  ///
  /// In en, this message translates to:
  /// **'Android Media3 hardware Dolby Vision decoder and DV-capable display rendered Profile 5 + RPU accurately.'**
  String get doviWizardVerdictTier3Desc;

  /// No description provided for @doviWizardVerdictTier2Title.
  ///
  /// In en, this message translates to:
  /// **'Tier 2 HDR10 RPU Reshaping Verified'**
  String get doviWizardVerdictTier2Title;

  /// No description provided for @doviWizardVerdictTier2Desc.
  ///
  /// In en, this message translates to:
  /// **'libmpv + libplacebo reshaped Dolby Vision Profile 5 + RPU into native 10-bit PQ HDR10 / EDR output with accurate colors.'**
  String get doviWizardVerdictTier2Desc;

  /// No description provided for @doviWizardVerdictTier1Title.
  ///
  /// In en, this message translates to:
  /// **'Tier 1 SDR RPU Reshaping Verified'**
  String get doviWizardVerdictTier1Title;

  /// No description provided for @doviWizardVerdictTier1Desc.
  ///
  /// In en, this message translates to:
  /// **'libmpv + libplacebo reshaped Dolby Vision Profile 5 + RPU and tone-mapped accurately for SDR display output.'**
  String get doviWizardVerdictTier1Desc;

  /// No description provided for @doviWizardVerdictShaderTitle.
  ///
  /// In en, this message translates to:
  /// **'Experimental Static Shader Active'**
  String get doviWizardVerdictShaderTitle;

  /// No description provided for @doviWizardVerdictShaderDesc.
  ///
  /// In en, this message translates to:
  /// **'Colors are converted via Fira\'s static IPT-PQ-c2 GLSL fallback shader on vo=gpu without dynamic per-frame RPU metadata. Prefer gpu-next when supported.'**
  String get doviWizardVerdictShaderDesc;

  /// No description provided for @doviWizardVerdictCastTitle.
  ///
  /// In en, this message translates to:
  /// **'Color Cast Detected (Unreshaped IPTPQc2)'**
  String get doviWizardVerdictCastTitle;

  /// No description provided for @doviWizardVerdictCastDesc.
  ///
  /// In en, this message translates to:
  /// **'Purple/magenta or green color cast indicates Dolby Vision Profile 5 IPTPQc2 frames were not reshaped by libplacebo or a hardware DV decoder.'**
  String get doviWizardVerdictCastDesc;

  /// No description provided for @doviWizardVerdictBlackTitle.
  ///
  /// In en, this message translates to:
  /// **'Black Screen Detected'**
  String get doviWizardVerdictBlackTitle;

  /// No description provided for @doviWizardVerdictBlackDesc.
  ///
  /// In en, this message translates to:
  /// **'The selected native surface or renderer did not present visible frames. Switch back to libmpv texture or software decode and re-test.'**
  String get doviWizardVerdictBlackDesc;

  /// No description provided for @doviWizardVerdictUnverifiedTitle.
  ///
  /// In en, this message translates to:
  /// **'Pipeline Misconfigured or Unverified'**
  String get doviWizardVerdictUnverifiedTitle;

  /// No description provided for @doviWizardVerdictUnverifiedDesc.
  ///
  /// In en, this message translates to:
  /// **'Live telemetry did not confirm Dolby Vision Profile 5 container parsing and active RPU reshaping. Apply a recommended fix and re-test.'**
  String get doviWizardVerdictUnverifiedDesc;

  /// No description provided for @doviWizardQuickActionsTitle.
  ///
  /// In en, this message translates to:
  /// **'Recommended Quick Actions'**
  String get doviWizardQuickActionsTitle;

  /// No description provided for @doviWizardActionBackendAuto.
  ///
  /// In en, this message translates to:
  /// **'Set Playback Kernel to Auto'**
  String get doviWizardActionBackendAuto;

  /// No description provided for @doviWizardActionBackendLibmpv.
  ///
  /// In en, this message translates to:
  /// **'Switch Playback Kernel to libmpv'**
  String get doviWizardActionBackendLibmpv;

  /// No description provided for @doviWizardActionAndroidGpuNext.
  ///
  /// In en, this message translates to:
  /// **'Use Android gpu-next (Vulkan)'**
  String get doviWizardActionAndroidGpuNext;

  /// No description provided for @doviWizardActionHwdecSoftware.
  ///
  /// In en, this message translates to:
  /// **'Switch Decoder to Software (CPU)'**
  String get doviWizardActionHwdecSoftware;

  /// No description provided for @doviWizardActionEnableShader.
  ///
  /// In en, this message translates to:
  /// **'Enable Experimental P5 Static Shader'**
  String get doviWizardActionEnableShader;

  /// No description provided for @doviWizardActionDisableShader.
  ///
  /// In en, this message translates to:
  /// **'Disable Experimental P5 Static Shader'**
  String get doviWizardActionDisableShader;

  /// No description provided for @doviWizardActionEnableWinHdr.
  ///
  /// In en, this message translates to:
  /// **'Enable Auto Windows System HDR'**
  String get doviWizardActionEnableWinHdr;

  /// No description provided for @doviWizardActionRetest.
  ///
  /// In en, this message translates to:
  /// **'Re-test Color Card'**
  String get doviWizardActionRetest;

  /// No description provided for @doviWizardActionAppliedSnack.
  ///
  /// In en, this message translates to:
  /// **'Setting updated: {action}'**
  String doviWizardActionAppliedSnack(String action);

  /// No description provided for @doviWizardReportTitle.
  ///
  /// In en, this message translates to:
  /// **'Privacy-Clean Diagnostic Report'**
  String get doviWizardReportTitle;

  /// No description provided for @doviWizardReportPrivacyNote.
  ///
  /// In en, this message translates to:
  /// **'Schema fira.dovi-p5-self-check.v1 — contains capability flags and telemetry only (no hostnames, paths, or secrets).'**
  String get doviWizardReportPrivacyNote;

  /// No description provided for @doviWizardCopyReportBtn.
  ///
  /// In en, this message translates to:
  /// **'Copy JSON Report'**
  String get doviWizardCopyReportBtn;

  /// No description provided for @doviWizardReportCopiedSnack.
  ///
  /// In en, this message translates to:
  /// **'Diagnostic JSON copied to clipboard'**
  String get doviWizardReportCopiedSnack;

  /// No description provided for @doviWizardDoneBtn.
  ///
  /// In en, this message translates to:
  /// **'Done'**
  String get doviWizardDoneBtn;

  /// No description provided for @doviWizardFullscreenPreviewBtn.
  ///
  /// In en, this message translates to:
  /// **'Full-Screen Preview'**
  String get doviWizardFullscreenPreviewBtn;

  /// No description provided for @doviWizardExitFullscreenBtn.
  ///
  /// In en, this message translates to:
  /// **'Exit Preview'**
  String get doviWizardExitFullscreenBtn;
}

class _AppLocalizationsDelegate
    extends LocalizationsDelegate<AppLocalizations> {
  const _AppLocalizationsDelegate();

  @override
  Future<AppLocalizations> load(Locale locale) {
    return SynchronousFuture<AppLocalizations>(lookupAppLocalizations(locale));
  }

  @override
  bool isSupported(Locale locale) =>
      <String>['en', 'ja', 'zh'].contains(locale.languageCode);

  @override
  bool shouldReload(_AppLocalizationsDelegate old) => false;
}

AppLocalizations lookupAppLocalizations(Locale locale) {
  // Lookup logic when language+script codes are specified.
  switch (locale.languageCode) {
    case 'zh':
      {
        switch (locale.scriptCode) {
          case 'Hant':
            return AppLocalizationsZhHant();
        }
        break;
      }
  }

  // Lookup logic when language+country codes are specified.
  switch (locale.languageCode) {
    case 'zh':
      {
        switch (locale.countryCode) {
          case 'TW':
            return AppLocalizationsZhTw();
        }
        break;
      }
  }

  // Lookup logic when only language code is specified.
  switch (locale.languageCode) {
    case 'en':
      return AppLocalizationsEn();
    case 'ja':
      return AppLocalizationsJa();
    case 'zh':
      return AppLocalizationsZh();
  }

  throw FlutterError(
    'AppLocalizations.delegate failed to load unsupported locale "$locale". This is likely '
    'an issue with the localizations generation tool. Please file an issue '
    'on GitHub with a reproducible sample app and the gen-l10n configuration '
    'that was used.',
  );
}
