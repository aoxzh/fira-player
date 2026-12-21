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

  @override
  String get sourcesMediaServer => 'Jellyfin / Emby / Plex';

  @override
  String get serverDialogTitleAdd => 'メディアサーバーを追加';

  @override
  String get serverDialogTitleEdit => 'メディアサーバーを編集';

  @override
  String get serverKind => 'サーバーの種類';

  @override
  String get serverAddress => 'サーバー URL';

  @override
  String get serverAddressHint => 'http://192.168.1.10:8096';

  @override
  String get serverUsername => 'ユーザー名';

  @override
  String get serverPassword => 'パスワード';

  @override
  String get serverPlexToken => 'X-Plex-Token（任意）';

  @override
  String get serverPlexTokenHint => 'PIN サインイン後は空欄のままで';

  @override
  String get serverCredSaved => '認証情報は OS キーチェーンに暗号化保存済み';

  @override
  String get serverReplaceCred => '変更';

  @override
  String get serverSignIn => 'ログイン';

  @override
  String get serverSignedIn => 'ログイン成功 — 認証情報をキーチェーンに保存しました';

  @override
  String get serverSignInRequired => '先にログインしてサーバー認証情報を取得してください';

  @override
  String get serverPlexPin => 'Plex PIN でサインイン';

  @override
  String get serverName => '表示名';

  @override
  String get serverTestOk => '接続に成功しました！';

  @override
  String get serverAddScan => '追加してスキャン';

  @override
  String get serverSave => '変更を保存';

  @override
  String get serverCancel => 'キャンセル';

  @override
  String get serverTest => '接続テスト';

  @override
  String get plexPinTitle => 'Plex ウェブ / PIN サインイン';

  @override
  String get plexPinHint =>
      'ブラウザで plex.tv/link を開き下のコードを入力するか、認証ページを直接開いてください：';

  @override
  String get plexPinOpen => 'Plex 認証ページを開く';

  @override
  String get plexPinCopyCode => 'コードをコピー';

  @override
  String get plexPinCopyLink => 'リンクをコピー';

  @override
  String get plexPinWaiting => 'ブラウザでの認証を待っています…';

  @override
  String get plexPinExpired => 'PIN の有効期限が切れました。再生成してください';

  @override
  String get plexPinRetry => '再生成';

  @override
  String get plexPinChooseServer => 'Plex の認証に成功しました。接続するサーバーを選択してください：';

  @override
  String get plexPinNoServers => 'このアカウントに Plex Media Server が見つかりません';

  @override
  String get commonCopied => 'クリップボードにコピーしました';

  @override
  String get serverSavedCredNote =>
      'アカウントの認証情報は OS キーチェーンに暗号化保存され、UI には返されません。';

  @override
  String get serverNoCredNote =>
      'パスワードはサーバートークンの取得のみに使用し、トークンは OS キーチェーンに保存されます。';

  @override
  String get serverAddressRequired => '先にサーバー URL を入力してください';

  @override
  String get syncSectionTitle => 'クロスデバイス同期';

  @override
  String get syncSectionNote =>
      'NAS の共有フォルダ（.fira/sync）または HTTP 同期ノード経由で、視聴進捗・お気に入り・設定をデバイス間で同期します。認証情報は OS キーチェーンにのみ保存されます。';

  @override
  String get syncEnabled => '同期を有効にする';

  @override
  String get syncChannel => '同期チャネル';

  @override
  String get syncChannelNas => '共有フォルダ（NAS）';

  @override
  String get syncChannelHttp => 'HTTP ノード';

  @override
  String get syncSourceLabel => '共有フォルダのソース';

  @override
  String get syncSourceNone =>
      '利用可能なファイルシステムソースがありません。先にローカル / SMB / WebDAV / NFS / SFTP ソースを追加してください。';

  @override
  String get syncHttpUrl => 'ノード URL';

  @override
  String get syncHttpUrlHint => 'https://sync.example.com';

  @override
  String get syncHttpToken => 'ノードトークン（任意）';

  @override
  String get syncHttpTokenSaved => 'トークンは OS キーチェーンに保存済み';

  @override
  String get syncHttpTokenClear => 'トークンを削除';

  @override
  String get syncSave => '同期設定を保存';

  @override
  String get syncSaved => '同期設定を保存しました';

  @override
  String get syncNow => '今すぐ同期';

  @override
  String get syncRunning => '同期中…';

  @override
  String get syncDisabledHint => '先に同期を有効にして設定を保存してください';

  @override
  String get syncSourceRequired => '先に共有フォルダのソースを選択してください';

  @override
  String get syncDeviceId => 'デバイス ID';

  @override
  String get syncLastSync => '最終同期';

  @override
  String get syncNeverSynced => '未同期';

  @override
  String get syncStatsPushed => '送信';

  @override
  String get syncStatsPulled => '受信';

  @override
  String get syncStatsApplied => '適用';

  @override
  String get syncLastError => '最後のエラー';

  @override
  String get syncReportDone => '同期完了';
}
