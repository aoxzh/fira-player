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

  @override
  String get castTitle => 'デバイスにキャスト';

  @override
  String get castSearching => 'Chromecast / DLNA デバイスを検索中…';

  @override
  String get castNoDevices => 'Chromecast または DLNA デバイスが見つかりません';

  @override
  String get castRefresh => '更新';

  @override
  String get castStop => 'キャスト停止';

  @override
  String get castNowPlaying => 'キャスト中';

  @override
  String get castDeviceKindChromecast => 'Chromecast';

  @override
  String get castDeviceKindDlna => 'DLNA';

  @override
  String get castPlayCurrent => '現在の動画をキャスト';

  @override
  String get castFailed => 'キャストに失敗しました';

  @override
  String get connectSectionTitle => 'LAN リモコンとマルチデバイス';

  @override
  String get connectSectionNote =>
      '同じ LAN 上の Fira Player をペアリングすると、再生を遠隔操作したり別の画面で再生できます。ペアリングは 6 桁コードと OS キーチェーンに保存される暗号化キーを使います。';

  @override
  String get connectDeviceName => 'デバイス名';

  @override
  String get connectAllowControl => 'リモート操作を許可';

  @override
  String get connectAllowControlHint =>
      'ペアリング済みの Fira Player がこのデバイスの再生を操作できます。';

  @override
  String get connectStart => 'LAN サービスを有効化';

  @override
  String get connectStop => 'LAN サービスを停止';

  @override
  String get connectRunningOn => 'LAN サービスポート';

  @override
  String get connectStopped => '無効';

  @override
  String get connectDeviceId => 'デバイス ID';

  @override
  String get connectNearby => '近くのデバイス';

  @override
  String get connectNoDevices => '他の Fira Player デバイスはまだ見つかりません';

  @override
  String get connectRefresh => '更新';

  @override
  String get connectPair => 'ペアリング';

  @override
  String get connectConnect => '接続';

  @override
  String get connectDisconnect => '切断';

  @override
  String get connectForget => '削除';

  @override
  String get connectPaired => 'ペアリング済み';

  @override
  String get connectConnected => '接続済み';

  @override
  String get connectAddByAddress => 'IP アドレスで追加';

  @override
  String get connectHost => 'ホスト / IP';

  @override
  String get connectPort => 'ポート';

  @override
  String get connectAdd => '追加';

  @override
  String get connectPairTitle => 'ペアリングコードを入力';

  @override
  String get connectPairBody => '相手のデバイス画面に表示された 6 桁のコードを入力してください。';

  @override
  String get connectPairCodeLabel => 'ペアリングコード';

  @override
  String get connectPairConfirm => 'ペアリング';

  @override
  String get connectPairFailed => 'ペアリングに失敗しました';

  @override
  String get connectIncomingPairing => 'ペアリング要求';

  @override
  String get connectIncomingPairingBody => '相手のデバイスでこの 6 桁コードを入力してください：';

  @override
  String get connectClose => '閉じる';

  @override
  String get connectCancel => 'キャンセル';

  @override
  String get connectSave => '保存';

  @override
  String get connectSaved => 'リモコン設定を保存しました';

  @override
  String get connectRemoteControl => 'リモート操作';

  @override
  String get connectNoActiveDevice => '先にペアリング済みのデバイスへ接続してください。';

  @override
  String get connectIdle => '待機中';

  @override
  String get connectPlaying => '再生中';

  @override
  String get connectPaused => '一時停止';

  @override
  String get connectBuffering => 'バッファリング中';

  @override
  String get connectPlay => '再生';

  @override
  String get connectPause => '一時停止';

  @override
  String get connectVolume => '音量';

  @override
  String get connectSeekLabel => 'シーク';

  @override
  String get connectOpenRemote => 'リモコン';

  @override
  String get connectDevicesChanged => 'デバイス一覧を更新しました';

  @override
  String get castFiraDevices => 'Fira デバイス（別の画面で再生）';

  @override
  String get castPlayingOnFira => '送信しました';

  @override
  String get castActionLabel => 'キャスト';

  @override
  String get networkFailoverTitle => 'ホーム / 外出先フェイルオーバー';

  @override
  String get networkFailoverHome => 'ホームモード（LAN アドレス優先）';

  @override
  String get networkFailoverAway => '外出先モード（リモート / Tailscale 優先）';

  @override
  String get networkManualAway => '手動で外出先モードにする';

  @override
  String get networkHomeSsids => 'ホーム Wi-Fi SSID';

  @override
  String get networkHomeSsidsHint => 'カンマ区切り（例: Home5G, Home2.4G）';

  @override
  String get networkScanLan => 'LAN 内の NAS をスキャン';

  @override
  String get networkScanNone => 'LAN 内に NAS が見つかりません';

  @override
  String get healthTitle => 'ライブラリ診断';

  @override
  String get healthDuplicates => '重複ファイル';

  @override
  String get healthMissingPosters => 'ポスター未設定';

  @override
  String get healthUnmatched => 'メタデータ未一致';

  @override
  String get healthMissingFiles => '欠損ファイル';

  @override
  String get healthRecommendedKeep => '保持推奨';

  @override
  String get healthRemoveEntry => 'ライブラリから削除';

  @override
  String get healthDeleteFile => 'ファイルを削除';

  @override
  String get healthDeleteConfirmTitle => '動画ファイルを削除しますか？';

  @override
  String get healthDeleteConfirmBody => 'ローカルディスクまたは NAS からこのファイルを完全に削除します。';

  @override
  String get healthPruneMissing => '欠損エントリを整理';

  @override
  String get healthAllGood => '問題は見つかりませんでした';

  @override
  String get healthEnrichItem => '取得';

  @override
  String get collectionsTitle => 'リストとコレクション';

  @override
  String get collectionsNewManual => '新規リスト';

  @override
  String get collectionsNewSmart => '新規スマートリスト';

  @override
  String get collectionsSmartBadge => 'スマート';

  @override
  String get collectionsEmpty => 'リストはまだありません';

  @override
  String get collectionsNameLabel => 'リスト名';

  @override
  String get collectionsDescLabel => '説明（任意）';

  @override
  String get collectionsAddToList => 'リストに追加';

  @override
  String get collectionsRemoveFromList => 'リストから削除';

  @override
  String get collectionsRuleUnwatched => '未視聴のみ';

  @override
  String get collectionsRuleFavorites => 'お気に入りのみ';

  @override
  String get collectionsRuleHdr => 'HDR / Dolby Vision のみ';

  @override
  String get collectionsRule4k => '4K 解像度のみ';

  @override
  String get collectionsRuleMinRating => '評価 8.0 以上';

  @override
  String get collectionsRuleRecentDays => '直近 7 日以内に追加';

  @override
  String get collectionsPreset4kUnwatched => '未視聴 4K HDR';

  @override
  String get collectionsPresetTopRated => '高評価 8.0+';

  @override
  String get collectionsPresetRecent => '最近追加';

  @override
  String get dlnaReceiverTitle => 'ローカル DLNA レシーバー';

  @override
  String get dlnaReceiverNote =>
      'この端末を UPnP / DLNA MediaRenderer として公開し、スマホや他のアプリから Fira Player へ直接動画をキャストできます。';

  @override
  String get dlnaReceiverEnable => 'DLNA MediaRenderer を有効化';

  @override
  String get dlnaReceiverNameLabel => '公開デバイス名';

  @override
  String get dlnaReceiverRunningOn => '待ち受けポート';

  @override
  String get dlnaReceiverStopped => '停止中';

  @override
  String get offlineTitle => 'オフライン保存';

  @override
  String get offlineEmpty => 'オフライン保存された動画はまだありません';

  @override
  String get offlineDownload => 'オフライン保存';

  @override
  String get offlineDownloaded => '保存済み';

  @override
  String get offlineDownloading => 'ダウンロード中';

  @override
  String get offlineQueued => '待機中';

  @override
  String get offlineFailed => '失敗';

  @override
  String get offlineCancelled => 'キャンセル';

  @override
  String get offlineQuota => '容量上限';

  @override
  String get offlineUnlimited => '無制限';

  @override
  String get offlineUsed => '使用容量';

  @override
  String get offlineRemove => 'キャッシュ削除';

  @override
  String get statsTitle => '視聴統計';

  @override
  String get statsWatchTime => '合計視聴時間';

  @override
  String get statsMovies => '映画';

  @override
  String get statsSeries => 'シリーズ';

  @override
  String get statsEpisodes => 'エピソード数';

  @override
  String get statsWatched => '視聴済み';

  @override
  String get statsFavorites => 'お気に入り';

  @override
  String get stats4kHdr => '4K / HDR';

  @override
  String get statsLibrarySize => 'ライブラリ容量';

  @override
  String get statsRecentWatched => '最近視聴した作品';

  @override
  String get statsEmpty => '動画を視聴すると統計が表示されます';

  @override
  String get cmdPaletteHint => '作品・画面・操作を検索… (Ctrl+K)';

  @override
  String get cmdPaletteActions => 'クイックアクション';

  @override
  String get cmdPaletteMedia => 'ライブラリ一致';

  @override
  String get cmdPaletteEmpty => '一致する項目がありません';

  @override
  String get revealInFolder => 'フォルダで表示';

  @override
  String get updaterTitle => 'アプリの更新';

  @override
  String get updaterCheck => '更新を確認';

  @override
  String get updaterChecking => 'GitHub Releases を確認中…';

  @override
  String get updaterUpToDate => '最新バージョンです';

  @override
  String get updaterAvailable => '新しいバージョンがあります';

  @override
  String get updaterDownload => 'リリースページを開く';

  @override
  String get trayTitle => 'デスクトップトレイ';

  @override
  String get trayEnable => 'システムトレイにアイコンを表示';

  @override
  String get trayCloseToTray => 'ウィンドウを閉じるときトレイに格納';

  @override
  String get trayShowWindow => 'Fira Player を表示';

  @override
  String get trayQuit => 'Fira Player を終了';

  @override
  String get pluginsTitle => 'プラグインとルール';

  @override
  String get pluginsNote =>
      '宣言的 JSON ルール（API 1.3）、QuickJS、wasmi WASM プラグインをドメイン許可リストと Ed25519 署名検証付きで実行します。サードパーティ製ルールは同梱されていません。';

  @override
  String get pluginsEmpty => 'インストール済みのプラグインはありません';

  @override
  String get pluginsImportRule => 'ルールをインポート';

  @override
  String get pluginsInstallFolder => 'フォルダから追加';

  @override
  String get pluginsRuleInputHint => 'ルール JSON または fira://rule/... 共有コードを貼り付け';

  @override
  String get pluginsTestCall => 'テスト実行';

  @override
  String get pluginsInvokeQuery => 'パラメータ JSON';

  @override
  String get pluginsInvokeRun => '実行';

  @override
  String get pluginsExportCode => '共有コード';

  @override
  String get pluginsCopied => '共有コードをコピーしました';

  @override
  String get pluginsUninstall => 'アンインストール';

  @override
  String get pluginsVerified => '署名検証済み';

  @override
  String get personTitle => 'キャスト・スタッフ';

  @override
  String get personRoleActor => '出演';

  @override
  String get personRoleDirector => '監督';

  @override
  String get personRoleWriter => '脚本';

  @override
  String get personRoleProducer => 'プロデューサー';

  @override
  String get personRoleCrew => 'スタッフ';

  @override
  String get personBiography => 'プロフィール';

  @override
  String get personFilmography => 'ライブラリ内の出演作';

  @override
  String personKnownForCount(int count) {
    return 'ライブラリ内 $count 作品';
  }

  @override
  String get personEmptyCredits => 'この人物の関連作品はライブラリに見つかりません';

  @override
  String get personFilterAll => 'すべて';

  @override
  String get personFilterMovies => '映画';

  @override
  String get personFilterSeries => 'シリーズ';

  @override
  String get personWatchedBadge => '視聴済';

  @override
  String personAsCharacter(String character) {
    return '$character 役';
  }

  @override
  String get externalPlayerTitle => '外部プレイヤー';

  @override
  String get externalPlayerOpenWith => '外部プレイヤーで開く';

  @override
  String get externalPlayerNote =>
      'ローカルファイルや 127.0.0.1 Range プロキシ URL を外部プレイヤーへ直接渡して再生します。';

  @override
  String get externalPlayerNoneDetected => '対応する外部プレイヤーが見つかりません';

  @override
  String get externalPlayerCustomPath => 'カスタム実行ファイルパス';

  @override
  String get externalPlayerLaunchFailed => '外部プレイヤーの起動に失敗しました';

  @override
  String externalPlayerLaunched(String player) {
    return '$player で開きました';
  }

  @override
  String get tvModeTitle => 'TV 10フィートモード';

  @override
  String get tvModeNote => 'リビングの大画面向けに 10 フィート左レールとリモコン D-Pad フォーカス表示へ切り替えます。';

  @override
  String get tvModeAuto => '自動判定';

  @override
  String get tvModeEnabled => 'TV モードを強制';

  @override
  String get skipIntroButton => 'イントロをスキップ';

  @override
  String get skipOutroButton => 'エンディングをスキップ';

  @override
  String get skipIntroAutoToggle => 'イントロ・エンディングを自動スキップ';

  @override
  String get skipIntroMarkCurrent => '現在の区間をイントロとして登録';

  @override
  String get aiSubtitleTitle => 'AI バイリンガル字幕翻訳';

  @override
  String get aiSubtitleNote =>
      'ローカル HY-MT または OpenAI 互換 API で SRT / ASS / VTT 字幕をバイリンガル翻訳し SQLite にキャッシュします。';

  @override
  String get aiSubtitleTranslateNow => '字幕を翻訳';

  @override
  String get aiSubtitleTranslating => '字幕を翻訳中…';

  @override
  String get aiSubtitleTargetLang => '翻訳先言語';

  @override
  String get nfoWritebackTitle => 'NFO・アートワーク書き戻し';

  @override
  String get nfoWritebackNote =>
      '既定ではローカル DB のみに保存します。必要に応じて Kodi / Jellyfin 互換の .nfo とポスターを書き戻せます。';

  @override
  String get nfoWritebackEnable => '.nfo サイドカー書き戻しを有効化';

  @override
  String get nfoWritebackRun => '今すぐ NFO を書き戻す';

  @override
  String get firaNodeTitle => 'Fira Node（任意サーバー）';

  @override
  String get firaNodeNote =>
      '任意のヘッドレス fira-node に接続し、常時インデックス、ハードウェア HLS トランスコード、外部同期を有効にします。';

  @override
  String get firaNodeUrlLabel => 'Fira Node URL';

  @override
  String get firaNodeConnected => 'ノード接続済み';

  @override
  String get firaNodeDisconnected => '未接続';

  @override
  String get navAnime => 'アニメ';

  @override
  String get animeHubTitle => 'オンラインアニメ';

  @override
  String get animeHubSubtitle =>
      'ローカルライブラリ不要。Kazumi JSON ルールを取り込んでオンライン視聴できます。';

  @override
  String get animeSearchHint => '有効な Kazumi ルールでアニメを検索…';

  @override
  String get animeManageRules => 'Kazumi ルール';

  @override
  String get animeImportRulesCta => 'Kazumi ルールをインポート';

  @override
  String get animeEmptyRulesTitle => 'Kazumi ルールがまだありません';

  @override
  String get animeEmptyRulesBody =>
      'Fira Player はサードパーティのルールを同梱しません。Kazumi JSON の貼り付け、.json ファイル読み込み、またはリポジトリ index.json URL から追加してください。';

  @override
  String get animeScheduleTitle => '今週の放送スケジュール';

  @override
  String get animeFavoritesTitle => 'お気に入り・視聴履歴';

  @override
  String get animeSearchResults => '検索結果';

  @override
  String get animeNoSearchResults => '有効なルールで一致する作品が見つかりませんでした';

  @override
  String animeRouteLabel(int index) {
    return 'ルート $index';
  }

  @override
  String get animeTrackFavorite => 'お気に入り登録';

  @override
  String get animeTrackedBadge => '登録済み';

  @override
  String get animeResolvingStream => 'ストリームを解析中…';

  @override
  String get animeStreamFailed => '直接再生可能な動画ストリームが見つかりませんでした';

  @override
  String get animeRulePasteJson => 'JSON を貼り付け';

  @override
  String get animeRuleImportFile => '.json 読込';

  @override
  String get animeRuleImportUrl => 'URL / リポジトリ';

  @override
  String get animeRuleTestSearch => 'テスト';

  @override
  String get animeRuleDisclaimer =>
      'コンプライアンス案内：サードパーティのルールは同梱されていません。利用権限のあるルールのみインポートしてください。';

  @override
  String get animeTryPublicDomain => 'パブリックドメイン例を試す';

  @override
  String get updaterDownloadInstallApk => 'APK をダウンロードしてインストール';

  @override
  String get updaterDownloadGithub => 'GitHub でダウンロード';

  @override
  String get updaterSkipVersion => 'このバージョンをスキップ';

  @override
  String get updaterRemindLater => 'あとで通知';

  @override
  String get updaterPrerelease => 'プレリリース';

  @override
  String get updaterStable => '安定版';

  @override
  String get updaterDownloading => 'アップデートをダウンロード中…';

  @override
  String get updaterVerifyingSha256 => 'SHA-256 チェックサムを検証中…';

  @override
  String get updaterInstallPermissionPrompt =>
      'Android 設定でこの提供元からのアプリインストールを許可してから再度タップしてください。';

  @override
  String get updaterLaunchingInstaller => 'システムインストーラーを起動中…';

  @override
  String get updaterNoNotes => '変更履歴の詳細は GitHub リリースページをご確認ください。';

  @override
  String get navIptv => 'ライブ TV';

  @override
  String get iptvTitle => 'ライブ TV (IPTV)';

  @override
  String get iptvSubtitle => 'M3U/M3U8 プレイリストと XMLTV 番組表（EPG）に対応。チャンネルは同梱しません。';

  @override
  String get iptvImportCta => 'M3U リストをインポート';

  @override
  String get iptvEmptyTitle => 'IPTV プレイリストがまだありません';

  @override
  String get iptvEmptyBody =>
      'Fira Player にはチャンネルや配信 URL は同梱されていません。M3U/M3U8 の貼り付け、ローカル .m3u ファイルの読み込み、またはご自身の URL から追加してください。';

  @override
  String get iptvSearchHint => 'チャンネルや番組を検索…';

  @override
  String get iptvAllGroups => 'すべて';

  @override
  String get iptvFavoritesOnly => 'お気に入り';

  @override
  String get iptvNowPlaying => '放送中';

  @override
  String get iptvNextUp => '次の番組';

  @override
  String get iptvNoEpg => 'EPG 番組表なし';

  @override
  String get iptvImportPaste => 'M3U を貼り付け';

  @override
  String get iptvImportFile => '.m3u ファイル読込';

  @override
  String get iptvImportUrl => 'URL からインポート';

  @override
  String get iptvEpgUrlLabel => 'XMLTV EPG URL（任意）';

  @override
  String get iptvPlaylistNameLabel => 'プレイリスト名';

  @override
  String get iptvImportDisclaimer =>
      'コンプライアンス案内：配信ソースは同梱されていません。利用権限のある M3U / XMLTV のみ取り込んでください。';

  @override
  String iptvChannelsCount(int count) {
    return '$count チャンネル';
  }

  @override
  String get iptvRefreshEpg => 'EPG を更新';

  @override
  String get iptvDeletePlaylist => 'リストを削除';

  @override
  String get subtitleStyleTitle => '字幕外観カスタマイズ';

  @override
  String get subtitleFontSize => 'フォントサイズ';

  @override
  String get subtitleBold => '太字';

  @override
  String get subtitleColor => '文字色';

  @override
  String get subtitleOutline => '縁取りの太さ';

  @override
  String get subtitleBgOpacity => '背景ボックス不透明度';

  @override
  String get subtitleVerticalPos => '垂直位置';

  @override
  String get subtitleTimeOffset => 'タイミング補正';

  @override
  String get subtitleResetDefaults => '初期設定に戻す';

  @override
  String get subtitlePreviewSample => 'Fira Player — 字幕スタイルリアルタイムプレビュー';

  @override
  String get animeOpenInBrowser => 'ブラウザで開く';

  @override
  String get animePasteStreamUrl => '再生 URL を手動貼り付け';

  @override
  String get animePasteStreamHint => 'https://example.invalid/stream.m3u8';

  @override
  String get animeManualPlayTitle => 'このソースはブラウザ解析が必要です';

  @override
  String get scrobblerTitle => 'Trakt / Bangumi 視聴履歴同期';

  @override
  String get scrobblerSubtitle =>
      'Bangumi パーソナルトークンまたは Trakt Client ID を端末内に保存（マスク表示・ログ非出力）。';

  @override
  String get scrobblerAutoToggle => '視聴 85% 以上で自動的に視聴済み同期';

  @override
  String get scrobblerThresholdNote => '再生が 85% に達すると自動的に視聴済みを送信します。';

  @override
  String get scrobblerBangumiSection => 'Bangumi.tv';

  @override
  String get scrobblerBangumiUsername => 'Bangumi ユーザー名';

  @override
  String get scrobblerBangumiToken => 'Personal Access Token';

  @override
  String get scrobblerTraktSection => 'Trakt.tv';

  @override
  String get scrobblerTraktClientId => 'Trakt Client ID';

  @override
  String get scrobblerSaved => '視聴同期設定を保存しました';

  @override
  String get scrobblerConfiguredBadge => '設定済み';

  @override
  String get communitySourcesTitle => 'サードパーティ公開コミュニティソースを有効にしますか？';

  @override
  String get communitySourcesDisclaimerTitle => 'サードパーティ公開ソース免責事項';

  @override
  String get communitySourcesDisclaimerBody =>
      'Fira Player はオープンソースのローカル／ネットワーク再生プレイヤーであり、サードパーティの動画ルールやライブ配信をホスト・運営・管理していません。有効化すると外部 GitHub コミュニティリポジトリの公開インデックスを直接取得します。利用は各自の責任と法令遵守のもと行ってください。';

  @override
  String get communitySourcesKeepOff => 'オフのまま（ローカル／手動インポートのみ）';

  @override
  String get communitySourcesAgreeEnable => '同意してコミュニティソースを有効化';

  @override
  String get communitySourcesToggleLabel => 'コミュニティソース購読';

  @override
  String get communitySourcesSyncNow => 'コミュニティソースを同期';

  @override
  String get communitySourcesIptvChinese => '中国語公開チャンネル (zho.m3u)';

  @override
  String get communitySourcesIptvGlobal => 'グローバル公開チャンネル (index.m3u)';

  @override
  String communitySourcesSyncSuccess(int count) {
    return '$count 件のコミュニティソースを同期しました';
  }

  @override
  String get communitySourcesSyncedOff => 'コミュニティソース購読をオフにしました';

  @override
  String get animeSynopsisTitle => 'あらすじ';

  @override
  String get animeEpisodePlotEmpty => 'エピソードのあらすじはありません';

  @override
  String get animeBangumiEnriching => 'Bangumi カバーとエピソード情報を取得中...';

  @override
  String get animeTabSchedule => '放送スケジュール';

  @override
  String get animeTabTrending => '人気ランキング';

  @override
  String get animeTabWatchlist => 'マイリスト';

  @override
  String get animeStatusAll => 'すべて';

  @override
  String get animeStatusWatching => '視聴中';

  @override
  String get animeStatusPlan => '見たい';

  @override
  String get animeStatusCompleted => '視聴済み';

  @override
  String get animeTagAll => 'すべて';

  @override
  String get animeWatchlistEmpty => 'このリストにアニメはありません';

  @override
  String get animeSniffingStream => '動画ストリームを取得中...';

  @override
  String get playerRoutesTitle => '回線とエピソード';

  @override
  String get playerQualityTitle => '画質・ビットレート';

  @override
  String get playerQualityOriginal => 'オリジナル';

  @override
  String get playerSleepTimerTitle => 'スリープタイマー';

  @override
  String get playerSleepOff => 'オフ';

  @override
  String get playerSleepEndOfEpisode => 'このエピソードの終了時';

  @override
  String playerSleepActive(String time) {
    return 'あと $time で停止';
  }

  @override
  String get syncPlayTitle => '同時視聴 (SyncPlay)';

  @override
  String get syncPlayCreateRoom => 'ルーム作成';

  @override
  String get syncPlayJoinRoom => 'ルーム参加';

  @override
  String get syncPlayRoomCodeHint => '6桁ルームコード（例: ABCDEF）';

  @override
  String get syncPlayServerHint => 'fira-node サーバー URL (https://...)';

  @override
  String get syncPlayLeaveRoom => '退出';

  @override
  String syncPlayParticipants(int count) {
    return '$count 人が視聴中';
  }

  @override
  String get syncPlayCopyCode => 'コードをコピー';

  @override
  String get updaterDownloadAndRestart => 'ダウンロードして再起動';

  @override
  String get updaterExtracting => 'アップデートを展開中…';

  @override
  String get updaterRestarting => 'アップデートを適用して再起動中…';

  @override
  String get updaterCancel => 'キャンセル';

  @override
  String get updaterRetry => '再試行';

  @override
  String get updaterReadOnlyFallbackHint =>
      'インストール先に書き込み権限がないため、GitHub から手動で更新してください。';

  @override
  String get updaterMacOsVolumeFallbackHint =>
      '読み取り専用ディスクイメージから実行中です。アプリケーションフォルダへ移動するとアプリ内更新が利用できます。';

  @override
  String get updaterAssetMissingFallbackHint =>
      'このリリースには対応パッケージが含まれていません。GitHub リリースページからダウンロードしてください。';

  @override
  String get updaterViewReleasePage => 'リリースページ';

  @override
  String get commonSave => '保存';

  @override
  String get commonClear => 'クリア';

  @override
  String get commonCopy => 'コピー';

  @override
  String get syncOpenWebDashboard => 'fira-node Web ダッシュボードを開く';

  @override
  String syncOpenWebDashboardFailed(String url) {
    return 'ブラウザを開けませんでした。ダッシュボード URL をコピーしました: $url';
  }

  @override
  String get aboutDiagnosticsEmpty => '診断ログはまだ記録されていません（現在の実行環境は正常です）。';

  @override
  String get aboutDiagnosticsTitle => 'ランタイム診断情報';

  @override
  String get aboutDiagnosticsCopied => '診断内容をコピーしました';

  @override
  String get aboutLicenseFiraDesc =>
      'アプリ本体・UI・メディアライブラリおよび Rust コアモジュール（core/crates）。';

  @override
  String get aboutLicenseMpvDesc =>
      '-Dgpl=false / --disable-gpl で動的リンクされた LGPL ビルド。4K HDR・ハードウェアデコード・Blu-ray HDMV / BD-J メニューに対応。';

  @override
  String get aboutLicenseLibassDesc => 'ASS / SSA 装飾字幕と埋め込みフォントのネイティブ描画エンジン。';

  @override
  String get aboutLicenseOpenJdkDesc =>
      'bdj/jre/ に独立配置された最小構成の jlink JRE（純正 legal/ 表記同梱）。BD-J メニュー再生時のみ LGPL libbluray から動的に読み込まれます。';

  @override
  String get aboutLicenseDepsDesc =>
      'cargo-deny によるライセンス監査済みの依存ライブラリ（axum、tokio、rusqlite、rquickjs、wasmi、Anime4K GLSL シェーダーなど）。';

  @override
  String get aboutLicensesTitle => 'オープンソースとサードパーティライセンス';

  @override
  String get aboutLicensesIntro =>
      'Fira Player はオープンソースライセンスの境界を厳格に遵守しており、GPL の静的リンク依存はありません。';

  @override
  String get aboutLicensesFullPackages => 'すべてのパッケージライセンス';

  @override
  String get aboutBrandIconsTitle => 'アプリアイコンバリエーション（3 種）';

  @override
  String get aboutIconClassicName => 'クラシックフレイム';

  @override
  String get aboutIconClassicDesc => 'メインマーク：深いオブシディアンの漆黒に映える炎のライオン。';

  @override
  String get aboutIconReadyName => 'レディ・トゥ・プレイ';

  @override
  String get aboutIconReadyDesc => '別アイコン：ワンタップですぐ上映が始まる軽快なシネマ体験を象徴。';

  @override
  String get aboutIconAudioName => 'シネマオーディオ';

  @override
  String get aboutIconAudioDesc => '別アイコン：ロスレスパススルーと空間オーディオの没入感へのオマージュ。';

  @override
  String get aboutMascotGalleryTitle => '8 種類のフレイムライオン・マスコット';

  @override
  String get aboutMascotHappyName => 'ハッピー';

  @override
  String get aboutMascotHappyNote => 'ようこそ画面や最初のメディアソース追加時の案内。';

  @override
  String get aboutMascotRoaringName => 'ローリング';

  @override
  String get aboutMascotRoaringNote => '4K HDR ハードウェアデコードや最高潮のシーンを演出。';

  @override
  String get aboutMascotFlyingName => 'フライング';

  @override
  String get aboutMascotFlyingNote => 'フォルダスキャン・アートワーク取得・ストリーム読み込み中。';

  @override
  String get aboutMascotThinkingName => 'シンキング';

  @override
  String get aboutMascotThinkingNote => '検索結果なしやメタデータ確認キューの案内。';

  @override
  String get aboutMascotSleepingName => 'スリーピング';

  @override
  String get aboutMascotSleepingNote => 'スリープタイマーや静かな待機状態の寄り添い。';

  @override
  String get aboutMascotShockedName => 'ショック';

  @override
  String get aboutMascotShockedNote => 'ネットワーク切断・ファイル未検出・認証エラー時の警告。';

  @override
  String get aboutMascotCheeringName => 'チアリング';

  @override
  String get aboutMascotCheeringNote => 'スキャン完了・お気に入り登録・視聴マイルストーン達成時。';

  @override
  String get aboutMascotSadName => 'サッド';

  @override
  String get aboutMascotSadNote => 'ライブラリが空、またはオフラインファイルが見つからない時。';

  @override
  String get aboutBrandTitle => 'Fira Player · 炎獅シネマ';

  @override
  String aboutOpenedLogFolder(String path) {
    return 'ログフォルダを開きました: $path';
  }

  @override
  String aboutLogFolderPath(String path) {
    return 'ログフォルダ: $path';
  }

  @override
  String get aboutUnavailable => '利用不可';

  @override
  String aboutExportedDiagnostics(String path) {
    return '診断ログを書き出しました: $path';
  }

  @override
  String get aboutExportDiagnosticsFailed => '診断ログの書き出しに失敗しました';

  @override
  String get aboutSectionSoftwareUpdates => 'ソフトウェアアップデート';

  @override
  String get aboutSectionDiagnostics => '診断とログ';

  @override
  String get aboutViewLogsTitle => '診断ログを表示';

  @override
  String aboutViewLogsSubtitleProxy(int port) {
    return '最近の実行ログを確認 · ローカルプロキシ 127.0.0.1:$port';
  }

  @override
  String get aboutViewLogsSubtitleDefault =>
      '最近の fira-app.log / fira-core.log の出力を確認';

  @override
  String get aboutOpenLogsTitle => 'ログフォルダを開く';

  @override
  String get aboutOpenLogsSubtitle => 'ファイルマネージャーでログフォルダを表示';

  @override
  String get aboutExportLogsTitle => '診断ログを書き出す';

  @override
  String get aboutExportLogsSubtitle => '不具合報告用に環境情報と最新ログのスナップショットをまとめる';

  @override
  String get aboutSectionBrandLegal => 'ブランドとライセンス';

  @override
  String get aboutBrandGalleryTitle => 'ブランドアイコン＆マスコットギャラリー';

  @override
  String get aboutBrandGallerySubtitle => '3 種類のアプリアイコンと 8 表情のフレイムライオンをプレビュー';

  @override
  String get aboutBrandGalleryBadge => '3 アイコン・8 表情';

  @override
  String get aboutLicensesSubtitle =>
      'MPL-2.0 · LGPLv2.1+ libmpv · 独立 BD-J OpenJDK 21 LTS';

  @override
  String get aboutSectionProjectLinks => 'プロジェクトリンク';

  @override
  String get aboutLinkGithubRepo => 'GitHub リポジトリ';

  @override
  String get aboutLinkReleaseNotes => 'リリースノート';

  @override
  String get aboutLinkReportIssue => '不具合を報告 (Issues)';

  @override
  String aboutFooterCaption(String version) {
    return 'Fira Player v$version · MPL-2.0 ライセンス · Flutter + Rust + LGPL libmpv で構築';
  }

  @override
  String aboutUpdateInstalledHint(String version) {
    return '現在 v$version · GitHub Releases の最新バージョンを確認';
  }

  @override
  String get aboutUpdatePillChecking => '確認中';

  @override
  String get aboutUpdatePillUpToDate => '最新';

  @override
  String get aboutUpdatePillRetry => '再試行';

  @override
  String get blurayBdjPrepSetup => 'BD-J ランタイムのセットアップを準備中…';

  @override
  String get blurayBdjDialogTitle => 'Blu-ray BD-J フルメニューを有効化';

  @override
  String blurayBdjJavaTooNewBody(String version) {
    return 'このディスクは Java BD-J 対話メニューを使用します。Java $version が検出されましたが、Java 24+ では libbluray に必要な SecurityManager（JEP 486）が削除されています。';
  }

  @override
  String get blurayBdjSetupBody =>
      'このディスクは Java BD-J 対話メニュー（モーション背景・チャプター・特典）を使用します。公式 Eclipse Temurin JRE 21 LTS と LGPL libbluray-j2se をワンクリックで導入するとフルメニューが起動できます。';

  @override
  String get blurayBdjSkipMenu => 'メニューをスキップして本編再生';

  @override
  String get blurayBdjTryAnyway => 'そのままメニューを開く';

  @override
  String get blurayBdjInstallBtn => 'BD-J ランタイムをワンクリック導入';

  @override
  String get blurayPrepInstall => 'インストールを準備中…';

  @override
  String get blurayCardTitle => 'Blu-ray フルディスクメニュー · HDMV & BD-J';

  @override
  String get blurayCardSubtitle =>
      'BDMV フォルダや .iso イメージ再生時に、据置型 Blu-ray プレーヤーと同様に純正の対話メニュー（モーション背景・チャプター・音声／字幕・特典）を直接起動します（LGPL 準拠）。';

  @override
  String get blurayRecheckTooltip => 'ランタイムを再確認';

  @override
  String get blurayAndroidReadyNotice =>
      'Android Blu-ray フルメニュー（HDMV & BD-J）準備完了：Android ARM64 JRE と libbluray-j2se を検出しました。';

  @override
  String get blurayAndroidPendingNotice =>
      'Android BD-J ランタイム未導入：Android ARM64 JRE (libjvm.so) または libbluray 対応 libmpv.so が検出されません。下からローカルの JRE / BD-J JAR を指定するか、Fira 純正の BDMV タイトル／チャプター／特典メニューで再生できます。';

  @override
  String blurayJavaTooNewWarning(String version) {
    return 'Java $version を検出しました（JEP 486 により BD-J 非互換）。下のボタンから公式 Temurin JRE 21 LTS をインストールしてください。';
  }

  @override
  String get blurayAlwaysBootMenuTitle => '常にフル対話ディスクメニューから起動';

  @override
  String get blurayAlwaysBootMenuSubtitle => 'オフの場合はメニューをスキップして本編タイトルを直接再生します';

  @override
  String get blurayBypassUoTitle => 'ディスク操作禁止制限を解除（UO Bypass）';

  @override
  String get blurayBypassUoSubtitle =>
      '冒頭の著作権警告をスキップし、Top / Popup メニューをいつでも呼び出せます';

  @override
  String get blurayRegionCodeLabel => 'Blu-ray リージョンコード';

  @override
  String get blurayRegionA => 'リージョン A（日本 / 北米 / 台湾 / 香港 / 韓国）';

  @override
  String get blurayRegionB => 'リージョン B（欧州 / アフリカ / 豪州）';

  @override
  String get blurayRegionC => 'リージョン C（中国本土 / ロシア / インド）';

  @override
  String get blurayRegionAuto => '自動';

  @override
  String get blurayVerifyRuntimeBtn => 'BD-J ランタイムを再検証';

  @override
  String get blurayInstallRuntimeBtn => 'BD-J 一括導入（JRE 21 + JAR）';

  @override
  String get blurayPickJavaEmpty => 'カスタム JRE 8–21 を指定';

  @override
  String get blurayPickJavaSet => 'カスタム JRE 設定済み';

  @override
  String get blurayPickJarEmpty => 'カスタム BD-J JAR を指定';

  @override
  String get blurayPickJarSet => 'カスタム JAR 設定済み';

  @override
  String get blurayPickKeydbEmpty => 'AACS KEYDB.cfg を設定（任意）';

  @override
  String get blurayPickKeydbSet => 'KEYDB.cfg 設定済み';

  @override
  String blurayJavaBundled(int major) {
    return '内蔵 JRE $major（設定不要）';
  }

  @override
  String blurayJavaDownloaded(int major) {
    return 'ダウンロード済み JRE $major';
  }

  @override
  String blurayJavaCustom(int major) {
    return 'カスタム JRE $major';
  }

  @override
  String blurayJavaSystem(int major) {
    return 'システム JRE $major';
  }

  @override
  String blurayJavaIncompatibleBadge(String version) {
    return 'Java $version BD-J 非互換';
  }

  @override
  String get blurayJavaAndroidPendingBadge => 'Android ARM64 JRE 未導入';

  @override
  String get blurayJavaMissingBadge => 'JRE 8–21 未インストール';

  @override
  String get blurayJavaUnsupportedBadge => 'BD-J 非対応プラットフォーム';

  @override
  String get blurayJarBuiltInPrefix => '内蔵 BD-J JAR ';

  @override
  String get blurayJarMissingBadge => 'libbluray-j2se.jar 未検出';

  @override
  String get blurayLibblurayReadyBadge => 'libbluray HDMV / ISO 準備完了';

  @override
  String get blurayAndroidFallbackBadge =>
      '純正 BDMV メニューでフォールバック（Android libbluray 未導入）';

  @override
  String get blurayLibmpvNoLibblurayBadge => 'libmpv に libbluray が含まれていません';

  @override
  String get integrationsCredentialCleared => '認証情報を削除しました';

  @override
  String get integrationsSavedToKeychain => 'OS キーチェーンに安全に保存しました';

  @override
  String get integrationsDandanplayBothRequired =>
      'App ID と App Secret の両方を入力してください';

  @override
  String get integrationsDandanplayCleared => 'DanDanPlay 認証情報を削除しました';

  @override
  String get integrationsCardTitle => '字幕・弾幕・AI 翻訳のキーチェーン認証';

  @override
  String get integrationsCardSubtitle =>
      'OpenSubtitles 字幕検索・DanDanPlay ハッシュ照合・AI 二言語字幕翻訳用の任意キー（OS キーチェーンに暗号化保存）。';

  @override
  String get integrationsOpensubtitlesSubtitle =>
      '64-bit ハッシュ＆タイトルによるオンライン字幕検索（ENR-05）';

  @override
  String get integrationsConfigureBtn => '設定';

  @override
  String get integrationsDandanplayTitle => 'DanDanPlay 認証情報';

  @override
  String get integrationsDandanplaySubtitle => '動画ハッシュによるアニメ弾幕の自動照合（ENR-07）';

  @override
  String get integrationsAiTranslatorTitle => 'AI 字幕翻訳 API キー';

  @override
  String get integrationsAiTranslatorDialogTitle => 'AI 字幕翻訳 API キー';

  @override
  String get integrationsAiTranslatorSubtitle =>
      'ASS / SRT / VTT 字幕のリアルタイム二言語翻訳と SQLite キャッシュ（ENR-06）';

  @override
  String get integrationsKeychainNote =>
      'キーは OS キーチェーンに暗号化保存され、平文でディスクに保存されることはありません。';

  @override
  String get integrationsDandanplayPartialError =>
      'App ID と App Secret の両方を入力するか、「クリア」で削除してください。';

  @override
  String get integrationsDandanplayEmptyError =>
      'App ID と App Secret を入力してください。';

  @override
  String get integrationsDandanplayDialogTitle => 'DanDanPlay 認証情報';

  @override
  String get integrationsDandanplayDialogNote =>
      '動画ハッシュによる高精度な弾幕自動照合を有効にします（OS キーチェーンに保存）。';

  @override
  String get engineCardTitle => 'ビデオエンジン · 4K HDR＆ハードウェアデコード';

  @override
  String get engineCardSubtitle =>
      'オープンソースの libmpv + FFmpeg + libplacebo + libass を搭載。4K 10-bit HEVC / AV1 ハードウェアデコード、HDR10 / HLG / Dolby Vision トーンマッピング、ネイティブ ASS 字幕に対応。';

  @override
  String get engineHwdecLabel => 'ハードウェアデコード';

  @override
  String get engineHwdecAuto => '自動 HW（推奨）';

  @override
  String get engineHwdecGpuCopy => 'GPU コピー';

  @override
  String get engineHwdecGpuDirect => 'GPU ダイレクト';

  @override
  String get engineHwdecSoftware => 'ソフトウェア (CPU)';

  @override
  String get engineRenderProfileLabel => '滑らかさとレンダリング品質';

  @override
  String get engineRenderSmooth => 'スムーズ (4K60)';

  @override
  String get engineRenderBalanced => 'バランス（推奨）';

  @override
  String get engineRenderCinema => 'シネマ HDR';

  @override
  String get engineAndroidRendererLabel => 'Android ビデオレンダラー（gpu-next 推奨）';

  @override
  String get engineAndroidRendererAuto => '自動（推奨）';

  @override
  String get engineAndroidRendererMediacodec => 'mediacodec 直接出力';

  @override
  String get engineHdrToneMappingLabel => 'HDR / Dolby Vision トーンマッピング';

  @override
  String get engineHdrPassthrough => 'HDR パススルー';

  @override
  String get engineHdrBrightnessLabel => 'HDR→SDR 輝度プリセット';

  @override
  String get engineHdrBrightNatural => 'ナチュラル';

  @override
  String get engineHdrBrightBright => 'ブライト（推奨）';

  @override
  String get engineHdrBrightVivid => 'ビビッド';

  @override
  String get engineHdrBrightRaw => '元のまま';

  @override
  String get engineDemuxerCacheLabel => 'デマクサーキャッシュ容量（4K は 150 MB 推奨）';

  @override
  String get engineLibassTitle => 'ネイティブ libass ASS / SSA・埋め込みフォント描画';

  @override
  String get engineLibassSubtitle =>
      '複雑なアニメ ASS 装飾字幕・カラオケ演出・MKV 埋め込みフォントを libass でネイティブ描画します';

  @override
  String get enginePassthroughLabel =>
      'HDMI / SPDIF 音声パススルー（Atmos / DTS:X / TrueHD 対応）';

  @override
  String get enginePassthroughOff => 'オフ (PCM)';

  @override
  String get enginePassthroughAll => 'すべてパススルー';

  @override
  String get enginePassthroughDolby => 'Dolby のみ';

  @override
  String get enginePassthroughDts => 'DTS のみ';

  @override
  String get engineDebandTitle => 'デバンドフィルター（階調補正）';

  @override
  String get engineDebandSubtitle => '暗部のカラーバンディングを滑らかに補正します（GPU 負荷がわずかに増加）';

  @override
  String get engineLoudnormTitle => 'ラウドネス正規化（EBU R128）';

  @override
  String get engineLoudnormSubtitle => '作品やエピソード間の音量差を自動調整し、セリフを聞き取りやすくします';

  @override
  String get engineDeinterlaceLabel => 'インターレース解除';

  @override
  String get engineDeinterlaceOff => 'オフ';

  @override
  String get engineDeinterlaceAuto => '自動';

  @override
  String get engineDeinterlaceOn => 'オン';

  @override
  String get engineCustomMpvLabel => 'カスタム mpv.conf 上書き（1 行につき 1 つ key=value）';

  @override
  String engineCustomMpvSaved(int count) {
    return 'カスタム mpv.conf を保存しました（有効な設定 $count 件）';
  }

  @override
  String get engineCustomMpvApplyBtn => 'mpv.conf を適用';

  @override
  String get scrobblerTraktDeviceHint =>
      'ブラウザで認証 URL を開き、上のコードを入力してから「認証を確認」を押してください。';

  @override
  String get scrobblerTraktAuthSuccessDetail =>
      'Trakt の認証が完了し、トークンをキーチェーンに安全に保存しました。';

  @override
  String get scrobblerTraktAuthSuccessSnack => 'Trakt の認証が完了しました';

  @override
  String scrobblerTraktAuthFailed(String status) {
    return '認証に失敗しました（$status）。新しいコードを再発行してください。';
  }

  @override
  String scrobblerTraktAuthWaiting(String status) {
    return '承認待ち（$status）。ブラウザで承認後、もう一度確認を押してください。';
  }

  @override
  String get scrobblerOauthLinkedBadge => 'OAUTH 連携済み';

  @override
  String get scrobblerCopyDeviceCodeTooltip => 'コードをコピー';

  @override
  String get scrobblerVerifyAuthBtn => '認証を確認';

  @override
  String get scrobblerClearSimklBtn => 'Simkl をクリア';

  @override
  String get scrobblerTraktDeviceAuthBtn => 'Trakt デバイスコード認証';

  @override
  String get settingsSecretKeychainNote =>
      '認証情報は OS キーチェーンに暗号化保存され、平文で保持・表示されません。';

  @override
  String get settingsCatAppearance => '外観と TV モード';

  @override
  String get settingsCatLibrary => 'ライブラリとメタデータ';

  @override
  String get settingsCatSync => '同期と視聴履歴';

  @override
  String get settingsCatPlayback => '再生とデコードエンジン';

  @override
  String get settingsCatAbout => 'アップデートとこのアプリについて';

  @override
  String get settingsMetadataTitle => 'メタデータ取得（API キー不要）';

  @override
  String get settingsMetadataDesc =>
      'API キーなしでそのまま自動取得できます（ローカル NFO 優先＋Apple iTunes / TVMaze / Bangumi / AniList / IMDb）。任意の TMDB キーでアートワークをさらに充実できます。';

  @override
  String get settingsAutoEnrichToggle => 'スキャン後に自動でメタデータを取得';

  @override
  String get settingsSharedScanIndexToggle => 'NAS 共有スキャンインデックス（.fira/index）';

  @override
  String get settingsTmdbDialogTitle => 'TMDB キー設定（任意）';

  @override
  String get settingsTmdbConfigured => 'TMDB 設定済み';

  @override
  String get settingsTmdbKeyBtn => 'TMDB キー（任意）';

  @override
  String get settingsBangumiDialogTitle => 'Bangumi トークン設定（任意）';

  @override
  String get settingsBangumiConfigured => 'Bangumi 設定済み';

  @override
  String get settingsBangumiTokenBtn => 'Bangumi トークン';

  @override
  String settingsReviewQueueBtn(int count) {
    return '確認待ちキュー ($count)';
  }

  @override
  String get settingsLibraryHealthSubtitle =>
      '重複バージョン・ポスター欠損・未照合項目・リンク切れ・BDMV ディスクを点検';

  @override
  String get settingsAboutSectionHeading => 'このアプリとアップデート';

  @override
  String get discInvalidPathError =>
      '選択したパスは有効な Blu-ray (BDMV)・DVD (VIDEO_TS)・.iso ディスクではありません';

  @override
  String get discSubtitleDvdMenu => 'DVD-Video 対話メニュー';

  @override
  String get discSubtitleBlurayIsoMenu => 'Blu-ray ISO フルディスクメニュー';

  @override
  String get discSubtitleBlurayIsoMain => 'Blu-ray ISO 本編再生';

  @override
  String get discSubtitleBlurayBdjMenu => 'Blu-ray フルメニュー (BD-J / HDMV)';

  @override
  String get discSubtitleBlurayHdmvMenu => 'Blu-ray フルメニュー (HDMV)';

  @override
  String discBlurayOpenFailed(String error) {
    return 'Blu-ray の読み込みに失敗しました: $error';
  }

  @override
  String get discPickerFolderTitle => 'ディスクフォルダを開く（BDMV / VIDEO_TS）';

  @override
  String get discPickerFolderSubtitle =>
      'Blu-ray HDMV / BD-J および DVD の対話メニュー操作に対応';

  @override
  String get discPickerIsoTitle => 'ディスクイメージを開く (.iso)';

  @override
  String get discPickerIsoSubtitle => 'Blu-ray / DVD ISO の対話メニューを直接起動します';

  @override
  String get dlnaUrlRequiredError =>
      'DLNA デバイス記述 XML の URL を入力してください（例: http://192.168.1.2:8200/rootDesc.xml）';

  @override
  String get dlnaDialogTitle => 'DLNA / UPnP メディアサーバーを参照';

  @override
  String get dlnaUrlFieldLabel => 'デバイス記述 XML URL';

  @override
  String get dlnaInspectBtn => '接続して参照';

  @override
  String get dlnaUpLevelTooltip => '上の階層へ';

  @override
  String get dlnaEmptyPrompt =>
      'LAN 内の DLNA / UPnP メディアサーバー記述 URL を入力すると、参照して直接ストリーミング再生できます。';

  @override
  String get dlnaFolderEmpty => 'このフォルダは空です';

  @override
  String dlnaItemCount(int count) {
    return '$count 件';
  }

  @override
  String get localScanNoFoldersFound =>
      '標準のローカル動画フォルダが見つかりませんでした。手動でフォルダを追加してください';

  @override
  String localScanDoneSummary(int folders, int added, int updated) {
    return 'ローカルスキャン完了：$folders フォルダ取込（新規 +$added / 更新 ~$updated）';
  }

  @override
  String get localScanDialogTitle => 'ローカル動画を自動スキャン';

  @override
  String localScanFolderVideoCount(String label, int count) {
    return '$label（$count 本の動画）';
  }

  @override
  String localScanAlreadyAdded(String path) {
    return '追加済み · $path';
  }

  @override
  String localScanAddAndScanBtn(int count) {
    return '追加してスキャン ($count)';
  }

  @override
  String get openUrlDialogTitle => 'URL を開く / 貼り付けて再生';

  @override
  String get openUrlDialogDesc =>
      '直接ストリーム URL（MP4 / MKV / M3U8 / RTSP / RTMP）または動画ページ URL を貼り付けると自動で再生アドレスを取得します。';

  @override
  String get openUrlFieldLabel => 'メディアまたは Web ページ URL';

  @override
  String get openUrlPasteTooltip => '貼り付け';

  @override
  String get openUrlHeadersToggle => 'カスタム HTTP ヘッダー（Referer / User-Agent・任意）';

  @override
  String get openUrlResolving => '解析中…';

  @override
  String get openUrlPlayNow => '今すぐ再生';

  @override
  String get networkHostRequired => '先にサーバーホストまたは IP を入力してください';

  @override
  String get networkNoSharesReturned => '利用可能な共有が見つかりませんでした。権限を確認するか手動入力してください';

  @override
  String networkSharesFound(int count) {
    return '$count 件の共有が見つかりました。下から選択してください';
  }

  @override
  String get networkShareRequiredBeforeBrowse => 'フォルダを参照する前に共有名を選択または入力してください';

  @override
  String get networkAddressRequired => 'アドレスを入力してください';

  @override
  String get networkTestSuccess => '接続に成功しました！そのまま保存してスキャンできます';

  @override
  String get networkServerAddressRequired => 'サーバーアドレスを入力してください';

  @override
  String get networkShareRequiredBeforeSave => '共有名／エクスポートパスを選択または入力してください';

  @override
  String get networkDialogEditTitle => 'ソースを編集';

  @override
  String get networkDialogAddTitle => 'ネットワークソースを追加';

  @override
  String get networkProtocolLabel => 'プロトコル';

  @override
  String get networkServerHostLabel => 'サーバーホスト / IP';

  @override
  String get networkServerUrlLabel => 'サーバー URL';

  @override
  String get networkSmbHostHint => '192.168.1.10 または nas.local';

  @override
  String get networkGuestAccess => 'ゲストアクセス';

  @override
  String get networkUsernameOptional => 'ユーザー名（任意）';

  @override
  String get networkPasswordSavedInKeychain => 'パスワードは OS キーチェーンに暗号化保存済み';

  @override
  String get networkReplacePasswordBtn => '変更';

  @override
  String get networkNewPasswordLabel => '新しいパスワード / トークン';

  @override
  String get networkOpenlistPasswordLabel => 'パスワードまたは API トークン（キーチェーン保存）';

  @override
  String get networkPasswordKeychainLabel => 'パスワード（キーチェーン保存）';

  @override
  String get networkSmbShareLabel => 'SMB 共有名';

  @override
  String get networkNfsExportLabel => 'NFS エクスポートパス';

  @override
  String get networkFetchSharesBtn => '共有を取得';

  @override
  String get networkFetchExportsBtn => 'エクスポートを取得';

  @override
  String get networkSubfolderLabel => 'サブフォルダ（任意）';

  @override
  String get networkBrowseFoldersBtn => '参照';

  @override
  String get networkDisplayNameLabel => '表示名（任意）';

  @override
  String get networkScanNowTitle => '保存後すぐにライブラリをスキャン';

  @override
  String get networkScanNowSubtitle =>
      'オフにすると即時スキャンを省略して保存します（大容量 NAS でのオンデマンド参照に最適）';

  @override
  String get networkBackupUrlsTitle => '詳細：バックアップ／フェイルオーバー URL';

  @override
  String get networkBackupUrlsHint =>
      '1 行に 1 つのバックアップアドレス（Tailscale IP や外部 WebDAV など）';

  @override
  String get networkTestBtn => '接続テスト';

  @override
  String get networkSaveAndScanBtn => '保存してスキャン';

  @override
  String get networkSaveOnlyEditBtn => '変更のみ保存';

  @override
  String get networkAddAndScanBtn => '追加してスキャン';

  @override
  String get networkSaveOnlyAddBtn => 'ソースのみ保存';

  @override
  String get remotePickerTitle => 'リモートフォルダを選択';

  @override
  String get remotePickerUpTooltip => '上の階層へ';

  @override
  String get remotePickerListFailed => 'フォルダの読み込みに失敗しました';

  @override
  String get remotePickerNoSubfolders => 'このフォルダにサブフォルダはありません';

  @override
  String remotePickerVideoFilesCount(int count) {
    return 'このフォルダ直下の動画ファイル：$count 件';
  }

  @override
  String get remotePickerRootLabel => 'ルート';

  @override
  String remotePickerUseFolderBtn(String path) {
    return 'このフォルダを使用（$path）';
  }

  @override
  String get remoteBrowserUpTooltip => '上へ';

  @override
  String get remoteBrowserCannotBrowse => 'フォルダを参照できません';

  @override
  String get remoteBrowserEmptyTitle => '空のフォルダ';

  @override
  String get remoteBrowserEmptyBody => 'サブフォルダや動画ファイルが見つかりません。';

  @override
  String get remoteBrowserInLibBadge => '登録済み';

  @override
  String sourcesAddFolderFailed(String error) {
    return 'フォルダの追加に失敗しました: $error';
  }

  @override
  String get sourcesScanNoNewVideos =>
      'スキャン完了：新しい動画は見つかりませんでした（共有名・サブフォルダ・権限をご確認ください）';

  @override
  String sourcesScanSummary(int added, int updated) {
    return 'スキャン完了：新規 +$added / 更新 ~$updated';
  }

  @override
  String sourcesScanFailed(String error) {
    return 'スキャンに失敗しました: $error';
  }

  @override
  String sourcesAutoEnrichSummary(int matched, int pending) {
    return '自動メタデータ取得完了：一致 $matched 件・確認待ち $pending 件';
  }

  @override
  String sourcesScanAllWithErrors(int added, int updated, int failed) {
    return '全スキャン完了：新規 +$added / 更新 ~$updated（$failed 件エラー）';
  }

  @override
  String sourcesScanAllSummary(int added, int updated) {
    return '全スキャン完了：新規 +$added / 更新 ~$updated';
  }

  @override
  String get sourcesDeleteDialogTitle => 'メディアソースを削除しますか？';

  @override
  String sourcesDeleteDialogBody(String name) {
    return '「$name」を削除しますか？このソースとライブラリ内のインデックスが削除されます（NAS やローカルの元ファイルは削除されません）。';
  }

  @override
  String get sourcesDeleteConfirmBtn => '削除';

  @override
  String get sourcesCoreUnavailableTitle =>
      'ネイティブメディアコアが利用できないため、NAS ソースの追加・スキャンができません';

  @override
  String get sourcesAutoEnrichingLabel => 'アートワークを自動取得中…';

  @override
  String get sourcesAutoScanLocalBtn => 'ローカル自動スキャン';

  @override
  String get sourcesOpenUrlBtn => 'URL を開く';

  @override
  String get sourcesOpenDiscBtn => 'ディスクを開く（BD / DVD / ISO）';

  @override
  String get sourcesBrowseDlnaBtn => 'DLNA を参照';

  @override
  String get sourcesScanAllBtn => 'すべてスキャン';

  @override
  String get sourcesDiscoveredLanTitle => '検出された LAN サービス';

  @override
  String get sourcesNeverScanned => '未スキャン';

  @override
  String sourcesLastScanned(String timestamp) {
    return '前回スキャン $timestamp';
  }

  @override
  String get sourcesScanningBadge => 'スキャン中';

  @override
  String sourcesLastScanError(String error) {
    return '前回のスキャンエラー: $error';
  }

  @override
  String get sourcesActionBrowsePlay => '参照して再生';

  @override
  String get sourcesActionEdit => 'ソースを編集';

  @override
  String get sourcesActionDelete => 'ソースを削除';

  @override
  String get localScanPermissionRequired =>
      'ローカルフォルダを自動スキャンするには動画ストレージへのアクセス許可が必要です';
}
