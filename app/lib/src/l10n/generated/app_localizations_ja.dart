// ignore: unused_import
import 'package:intl/intl.dart' as intl;

import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for Japanese (`ja`).
class AppLocalizationsJa extends AppLocalizations {
  AppLocalizationsJa([String locale = 'ja']) : super(locale);

  @override
  String get appTitle => 'Fira Player';

  @override
  String get appSubtitle => 'ローカル＆NAS シネマ';

  @override
  String get navHome => 'ホーム';

  @override
  String get navLibrary => 'ライブラリ';

  @override
  String get navSearch => '検索';

  @override
  String get navSources => 'ソース';

  @override
  String get navSettings => '設定';

  @override
  String get homeGreeting => '今夜のシアター';

  @override
  String get homeContinueWatching => '視聴を再開';

  @override
  String get homeRecentlyAdded => '最近追加';

  @override
  String get homeEmptyTitle => 'あなた専用のシネマを開こう';

  @override
  String get homeEmptyBody =>
      'サーバー不要でローカルフォルダや SMB / WebDAV（OpenList）に直接接続し、4K ポスターウォールを構築できます。';

  @override
  String get actionAddSource => 'メディアソースを追加';

  @override
  String get actionOpenLocalFile => 'ローカル動画を開く';

  @override
  String get actionPlay => '再生';

  @override
  String get actionResume => '続きから再生';

  @override
  String get actionScan => '今すぐスキャン';

  @override
  String get actionDiscoverLan => 'LAN 内 NAS を検索';

  @override
  String get libraryAll => 'すべて';

  @override
  String get libraryMovies => '映画';

  @override
  String get librarySeries => 'ドラマ・アニメ';

  @override
  String get searchHint => 'タイトル・かな・ローマ字で検索…';

  @override
  String get searchEmptyPrompt => 'タイトル、ひらがな、カタカナ、ローマ字で高速検索できます。';

  @override
  String get searchNoResults => '一致する作品が見つかりませんでした';

  @override
  String get sourcesTitle => 'メディアソース';

  @override
  String get sourcesEmpty => 'メディアソースがまだ登録されていません';

  @override
  String get sourcesLocalFolder => 'ローカルフォルダ';

  @override
  String get sourcesNetworkShare => 'NAS / SMB / WebDAV';

  @override
  String get settingsTitle => '設定';

  @override
  String get settingsAppearance => '外観・シアターテーマ';

  @override
  String get settingsThemeDark => 'エンバーナイト（ダーク）';

  @override
  String get settingsThemeOled => 'OLED ピュアブラック';

  @override
  String get settingsThemeLight => 'ウォームアイボリー（ライト）';

  @override
  String get settingsThemeSystem => 'システムに従う';

  @override
  String get settingsLanguage => '表示言語';

  @override
  String get settingsEngine => '再生エンジン';

  @override
  String get settingsEngineNote =>
      'libmpv + libass + libplacebo をローカル 127.0.0.1 Rust Range プロキシ経由で駆動（LGPL 動的リンク）。';

  @override
  String get playerBack => '戻る';

  @override
  String get playerSpeed => '再生速度';

  @override
  String get playerSubtitles => '字幕';

  @override
  String get playerAudio => '音声トラック';

  @override
  String get playerProxyBadge => 'Rust Range プロキシ';

  @override
  String get playerDirectBadge => 'ダイレクト再生';

  @override
  String get playerNoSubtitles => '字幕オフ';
}
