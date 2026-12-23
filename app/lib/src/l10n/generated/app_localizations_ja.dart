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
}
