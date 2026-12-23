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
