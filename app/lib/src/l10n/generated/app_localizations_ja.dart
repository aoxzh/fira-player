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
  String get syncStatsPendingMatch => '一致待ち';

  @override
  String get syncRetryPending => 'スキャン後に再適用';

  @override
  String syncPendingHint(int count) {
    return '$count 件の同期データがメディアスキャン待ちです。スキャン完了後に再適用してください。';
  }

  @override
  String syncRetryPendingDone(int applied, int pending) {
    return '$applied 件を適用、残り一致待ち $pending 件';
  }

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
  String get aboutFollowAuthorXTitle => '作者を X でフォロー';

  @override
  String get aboutLinkWebsite => '公式サイト';

  @override
  String get aboutLinkGithubRepo => 'GitHub リポジトリ';

  @override
  String get aboutLinkReleaseNotes => 'リリースノート';

  @override
  String get aboutLinkReportIssue => '不具合を報告 (Issues)';

  @override
  String get aboutLinkCopiedFallback => 'ブラウザーを開けなかったため、リンクをクリップボードにコピーしました';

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
  String get enginePlaybackBackendLabel => '再生エンジンとネイティブ HDR 出力';

  @override
  String get enginePlaybackBackendAuto => '自動 (スマート HDR / DV)';

  @override
  String get enginePlaybackBackendNativeHdrAndroid =>
      'Media3 直接出力 (HW DV / 真 HDR)';

  @override
  String get enginePlaybackBackendNativeHdrPc => 'gpu-next ネイティブ (10-bit HDR)';

  @override
  String get enginePlaybackBackendLibmpv => 'libmpv (ASS 字幕 / シェーダー)';

  @override
  String get enginePlaybackBackendHint =>
      '自動モードでは Android で 3 段階の Dolby Vision ルーティングを使用します（Tier 3：ディスプレイと HW デコーダーが DV プロファイルまたは HDR10/HLG に対応し ASS・ディスク以外なら Media3 SurfaceView 直接出力、Tier 2：HDR10 画面向け Android libmpv HDR10 Vulkan SurfaceView、Tier 1：libmpv SDR トーンマッピング＋任意の実験的 P5 静的シェーダー）。デスクトップでは Windows は既定で libmpv テクスチャを使用し HDR 有効時の DV P5 で D3D11 ネイティブ HDR10 に切替、macOS EDR と Linux Wayland (wp_color_management) は画面の HDR/EDR 有効時にネイティブ HDR10 で出力します。';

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

  @override
  String get homeOpenUrlShort => 'URL を開く';

  @override
  String get homeOpenDiscShort => 'ディスクを開く';

  @override
  String get homeCustomize => 'ホームをカスタマイズ';

  @override
  String get homeCustomizeTitle => 'ホーム画面をカスタマイズ';

  @override
  String get homeCustomizeSubtitle => 'ドラッグで並び替え、表示切替、コレクションの固定ができます';

  @override
  String get homeCustomizeReset => 'リセット';

  @override
  String get homeShelfHeroBanner => 'ヒーローバナー';

  @override
  String get homeShelfNextUp => '次に観る';

  @override
  String get homeNextUpBadge => '次のエピソード';

  @override
  String get homeShelfFavorites => 'お気に入り';

  @override
  String get homeShelfUnwatched => '未視聴';

  @override
  String get homeShelfTopRated => '高評価';

  @override
  String get homeShelfPinnedCollection => '固定コレクション';

  @override
  String get homeShelfUnpin => '固定を解除';

  @override
  String get homePinCollectionsHeading => 'コレクションをホームに固定';

  @override
  String get mediaMetadataUpdated => 'メタデータとアートワークを更新しました';

  @override
  String get mediaMatchesFoundReview => '候補が見つかりました。確認待ちキューを確認してください';

  @override
  String get mediaAddedToPendingReview => '確認待ちキューに追加しました';

  @override
  String get mediaNoMatchingMetadata => '一致するメタデータが見つかりませんでした';

  @override
  String get mediaPlaybackUnavailable => '再生ソースが利用できません';

  @override
  String mediaPlaybackOpenFailed(String error) {
    return '再生を開始できませんでした：$error';
  }

  @override
  String get libraryAnime => 'アニメ';

  @override
  String get libraryScrapeMetadata => 'メタデータ取得';

  @override
  String libraryPendingCount(int count) {
    return '確認待ち ($count)';
  }

  @override
  String libraryEnrichBatchSummary(int applied, int pending, int unmatched) {
    return '取得完了：適用 $applied 件、確認待ち $pending 件、未一致 $unmatched 件';
  }

  @override
  String get libraryHideWatched => '視聴済みを隠す';

  @override
  String get libraryFavoritesOnly => 'お気に入りのみ';

  @override
  String get libraryAllGenres => 'すべてのジャンル';

  @override
  String get libraryGenre => 'ジャンル';

  @override
  String get libraryYear => '公開年';

  @override
  String get libraryAllYears => 'すべての年';

  @override
  String get libraryYearClassic => '1999年以前';

  @override
  String get librarySortRecentMenu => '追加日時順';

  @override
  String get librarySortRatingMenu => '評価の高い順';

  @override
  String get librarySortYearMenu => '公開年順';

  @override
  String get librarySortTitleMenu => 'タイトル順';

  @override
  String get librarySortRecent => '最近追加';

  @override
  String get librarySortRating => '評価';

  @override
  String get librarySortTitle => 'タイトル';

  @override
  String get librarySortAscTooltip => '昇順（タップで降順に切替）';

  @override
  String get librarySortDescTooltip => '降順（タップで昇順に切替）';

  @override
  String get librarySwitchToListTooltip => 'リスト表示に切替';

  @override
  String get librarySwitchToGridTooltip => 'グリッド表示に切替';

  @override
  String get libraryViewList => 'リスト';

  @override
  String get libraryViewGrid => 'グリッド';

  @override
  String get libraryDensityCompact => 'コンパクト';

  @override
  String get libraryDensityStandard => '標準';

  @override
  String get libraryDensityLarge => '大サイズ';

  @override
  String get libraryNoFilteredTitle => '現在のフィルターに一致する作品がありません';

  @override
  String get libraryNoFilteredBody => 'ジャンル・公開年・解像度・HDR・視聴状態のフィルターを解除してみてください。';

  @override
  String get libraryClearFilters => 'フィルターをクリア';

  @override
  String get libraryLoadMore => 'さらに読み込む';

  @override
  String get mediaActionAddToFavorites => 'お気に入りに追加';

  @override
  String get mediaActionRemoveFromFavorites => 'お気に入りから削除';

  @override
  String get mediaActionFavorite => 'お気に入り';

  @override
  String get mediaActionFavorited => 'お気に入り済み';

  @override
  String get mediaActionUnfavorite => 'お気に入り解除';

  @override
  String get mediaActionMarkWatched => '視聴済みにする';

  @override
  String get mediaActionMarkUnwatched => '未視聴にする';

  @override
  String get mediaActionFixMatch => 'マッチを修正';

  @override
  String get mediaActionEditMetadata => 'メタデータを編集';

  @override
  String get mediaActionMediaInfo => 'メディア情報';

  @override
  String get mediaActionRefreshMetadata => 'メタデータを更新';

  @override
  String get mediaActionWriteNfo => 'NFO を書き出す';

  @override
  String get mediaActionStartOver => '最初から再生';

  @override
  String get mediaActionMore => 'その他の操作';

  @override
  String get mediaActionDownloadSeason => 'シーズン全体をダウンロード';

  @override
  String get mediaSnackAddedFavorites => 'お気に入りに追加しました';

  @override
  String get mediaSnackRemovedFavorites => 'お気に入りから削除しました';

  @override
  String get mediaSnackMarkedWatched => '視聴済みにしました';

  @override
  String get mediaSnackMarkedUnwatched => '未視聴にしました';

  @override
  String mediaSnackMatched(String title, String provider, String id) {
    return 'マッチを適用しました：$title ($provider $id)';
  }

  @override
  String get mediaSnackMetadataSaved => 'メタデータの変更を保存しました';

  @override
  String mediaDetailEpisodesCount(int count) {
    return '全 $count 話';
  }

  @override
  String mediaDetailVersionChip(String label) {
    return 'バージョン: $label';
  }

  @override
  String mediaDetailAudioChip(String label) {
    return '音声: $label';
  }

  @override
  String mediaDetailSubChip(String label) {
    return '字幕: $label';
  }

  @override
  String get mediaRuntimeLessThanMin => '1分未満';

  @override
  String mediaRuntimeHoursMins(int hours, int mins) {
    return '$hours時間$mins分';
  }

  @override
  String mediaRuntimeHours(int hours) {
    return '$hours時間';
  }

  @override
  String mediaRuntimeMins(int mins) {
    return '$mins分';
  }

  @override
  String get mediaDetailSelectVersion => '再生バージョンを選択';

  @override
  String get mediaDetailOfflinePreviewUnavailable =>
      'オフラインプレビューでは再生ソースを利用できません';

  @override
  String mediaDetailResolveFailed(String error) {
    return '再生ソースの解決に失敗しました：$error';
  }

  @override
  String mediaDetailMarkedSeasonWatched(int count) {
    return 'このシーズンの $count 話を視聴済みにしました';
  }

  @override
  String mediaDetailMarkedSeasonUnwatched(int count) {
    return 'このシーズンの $count 話を未視聴にしました';
  }

  @override
  String mediaDetailNfoExists(String path) {
    return 'NFO は既に存在するためスキップしました：$path';
  }

  @override
  String get mediaDetailNfoOverwrite => '上書き';

  @override
  String mediaDetailNfoWritten(String path) {
    return 'NFO を書き出しました：$path';
  }

  @override
  String mediaDetailNfoFailed(String error) {
    return 'NFO の書き出しに失敗しました：$error';
  }

  @override
  String get mediaDetailSpecials => 'スペシャル';

  @override
  String mediaDetailSeasonNumber(int season) {
    return 'シーズン $season';
  }

  @override
  String mediaDetailSeasonMeteredBlocked(int queued) {
    return '従量制ネットワークのため Wi-Fi 限定ダウンロードで一時停止しました（$queued 話をキューに追加済み）';
  }

  @override
  String mediaDetailSeasonDownloadFailed(String error) {
    return 'シーズンダウンロードに失敗しました：$error';
  }

  @override
  String mediaDetailSeasonDownloadQueued(int queued, String seasonTag) {
    return '$seasonTag の $queued 話をオフラインダウンロードキューに追加しました';
  }

  @override
  String get mediaDetailNoUnwatchedPreload => '事前キャッシュする未視聴エピソードはありません';

  @override
  String mediaDetailPreloadQueued(int queued) {
    return '未視聴エピソード $queued 話をダウンロードキューに追加しました';
  }

  @override
  String get mediaDetailMeteredBlocked =>
      '従量制ネットワークのため Wi-Fi 限定ダウンロードによりブロックされました';

  @override
  String mediaDetailPreloadFailed(String error) {
    return 'エピソードの事前キャッシュに失敗しました：$error';
  }

  @override
  String get mediaDetailOverview => 'あらすじ';

  @override
  String get mediaDetailShowLess => '閉じる';

  @override
  String get mediaDetailShowMore => 'もっと見る';

  @override
  String get mediaDetailEpisodesHeading => 'エピソード';

  @override
  String get mediaDetailPreloadNext3 => '次の未視聴3話を事前キャッシュ';

  @override
  String get mediaDetailMarkSeasonWatched => 'シーズンを視聴済みにする';

  @override
  String get mediaDetailMarkSeasonUnwatched => 'シーズンを未視聴にする';

  @override
  String get mediaDetailNoEpisodes => 'エピソードファイルはまだ見つかっていません';

  @override
  String get mediaDetailMoreLikeThis => 'おすすめの関連作品';

  @override
  String get mediaDetailStreamsHeading => 'メディアストリームと字幕';

  @override
  String get mediaDetailVideoStreams => '映像';

  @override
  String get mediaDetailAudioStreams => '音声';

  @override
  String mediaDetailContainerSize(String container, String size) {
    return 'コンテナ：$container · $size';
  }

  @override
  String get editMetaTitleEmptyError => 'タイトルは空にできません';

  @override
  String get editMetaInvalidYearError => '有効な公開年を入力してください（1888〜2100）';

  @override
  String get editMetaInvalidRatingError => '評価は 0.0〜10.0 の範囲で入力してください';

  @override
  String get editMetaInvalidTmdbError => 'TMDB ID は正の整数で入力してください';

  @override
  String get editMetaInvalidImdbError => 'IMDb ID の形式が正しくありません（例：tt1375666）';

  @override
  String get editMetaInvalidBangumiError => 'Bangumi ID は正の整数で入力してください';

  @override
  String get editMetaWillBeCleared => '保存時にクリアされます';

  @override
  String get editMetaOriginalTitle => '原題';

  @override
  String get editMetaRatingLabel => '評価 (0.0〜10.0)';

  @override
  String get editMetaExternalIds => '外部データベース ID';

  @override
  String get editMetaExternalIdsHint =>
      '空欄にすると現在の ID を維持します。解除するには「クリア」を切り替えてください。';

  @override
  String get editMetaSaveChanges => '変更を保存';

  @override
  String get fixMatchInvalidYearError => '有効な4桁の年を入力してください（例：2024）';

  @override
  String get fixMatchInvalidIdError =>
      'ID の形式が正しくありません：TMDB / Bangumi の数値 ID または IMDb の tt 番号を入力してください';

  @override
  String get fixMatchDialogTitle => 'マッチを修正';

  @override
  String get fixMatchSearchTitleTab => 'タイトル検索';

  @override
  String get fixMatchDirectIdTab => 'ID 直接指定';

  @override
  String get fixMatchTitleField => '映画・シリーズ名';

  @override
  String get fixMatchNoCandidates =>
      '候補が見つかりません。「ID 直接指定」に切り替えて TMDB / Bangumi / IMDb ID を入力できます。';

  @override
  String get fixMatchSearchPrompt => 'タイトルと公開年を入力して検索するか、「ID 直接指定」で直接紐づけてください。';

  @override
  String get fixMatchBindMatch => 'マッチを適用';

  @override
  String get fixMatchMetadataSource => 'メタデータソース';

  @override
  String get fixMatchPasteIdLabel => 'TMDB / Bangumi / IMDb ID を入力または貼り付け';

  @override
  String get fixMatchIdHelperText =>
      '数値 ID、tt1375666、または TMDB / Bangumi / IMDb の詳細ページ URL をそのまま貼り付けできます。';

  @override
  String get fixMatchBindAndRefresh => '紐づけてメタデータを更新';

  @override
  String get mediaInfoPathCopied => 'ファイルパスをコピーしました';

  @override
  String get mediaInfoTitle => 'メディア技術仕様';

  @override
  String mediaInfoVideoCount(int count) {
    return '映像トラック ($count)';
  }

  @override
  String mediaInfoAudioCount(int count) {
    return '音声トラック ($count)';
  }

  @override
  String mediaInfoVersionsCount(int count) {
    return 'ファイルとバージョン ($count)';
  }

  @override
  String get mediaInfoFileSpec => 'ファイル仕様';

  @override
  String get mediaInfoActiveBadge => '使用中';

  @override
  String get mediaInfoCopied => 'コピー済み';

  @override
  String get mediaInfoCopyPath => 'パスをコピー';

  @override
  String mediaInfoSubtitlesCount(int count) {
    return '字幕トラック ($count)';
  }

  @override
  String get mediaInfoNoSubtitles => '内蔵・外部字幕は検出されませんでした';

  @override
  String get mediaInfoExternalBadge => '外部';

  @override
  String get mediaInfoEmbeddedBadge => '内蔵';

  @override
  String get downloadsNoWatchedToClean => '削除できる視聴済みキャッシュはありません';

  @override
  String downloadsCleanedCount(int count) {
    return '視聴済みキャッシュを $count 件削除しました';
  }

  @override
  String get downloadsMeteredResumeBlocked =>
      '従量制ネットワークのため「Wi-Fi のみでダウンロード」によりブロックされました。Wi-Fi に接続するか設定をオフにして再開してください。';

  @override
  String get downloadsMeteredPausedNotice =>
      '従量制ネットワークのため「Wi-Fi のみでダウンロード」により一時停止中です。Wi-Fi に接続するか設定をオフにして再開してください。';

  @override
  String get downloadsWifiOnlyToggle => 'Wi-Fi 接続時のみダウンロード';

  @override
  String get downloadsCleanWatchedBtn => '視聴済みをクリーンアップ';

  @override
  String get downloadsAutoCleanWatchedToggle => '視聴後にダウンロードを自動削除';

  @override
  String get downloadsAutoDownloadLabel => '次の未視聴エピソードを自動キャッシュ';

  @override
  String downloadsAutoDownloadNextCount(int count) {
    return '次の $count 話';
  }

  @override
  String get downloadsFilterActive => 'ダウンロード中';

  @override
  String get downloadsFilterCompleted => '完了';

  @override
  String get searchCollectionsSection => 'コレクション';

  @override
  String searchPersonCreditsCount(int count) {
    return '$count 作品';
  }

  @override
  String get searchRecentTitle => '最近の検索';

  @override
  String searchAllCount(int count) {
    return 'すべて ($count)';
  }

  @override
  String get subtitleColorWhite => 'ホワイト';

  @override
  String get subtitleColorWarmYellow => 'ウォームイエロー';

  @override
  String get subtitleColorCyan => 'シアン';

  @override
  String get subtitleColorAmber => 'アンバー';

  @override
  String get subtitleAssOverrideNo => '上書きなし';

  @override
  String get subtitleAssOverrideScale => 'サイズのみ拡大縮小';

  @override
  String get subtitleAssOverrideForce => '強制上書き';

  @override
  String get subtitleFontFamilyLabel => 'フォント (sub-font)';

  @override
  String get subtitleFontDefault => 'システム既定';

  @override
  String get subtitleShadowOffset => '影のオフセット';

  @override
  String get subtitleAssOverrideLabel => 'ASS スタイル上書き (sub-ass-override)';

  @override
  String get playerSettingsTitle => '映像・4K HDR・デコーダー設定';

  @override
  String get playerSettingsAndroidRendererReopen =>
      'Android 映像レンダラー（動画再オープンで反映）';

  @override
  String get playerSettingsAspectFit => '画面フィット';

  @override
  String playerSettingsResetZoom(int pct) {
    return 'ズームをリセット ($pct%)';
  }

  @override
  String get playerSettingsAspectRatio => 'アスペクト比';

  @override
  String get playerSettingsPrevFrame => '前のフレーム (,)';

  @override
  String get playerSettingsNextFrame => '次のフレーム (.)';

  @override
  String get playerSettingsShadersLabel => 'Anime4K / GLSL シェーダー';

  @override
  String get playerSettingsCustomGlsl => 'カスタム .glsl';

  @override
  String get playerSettingsShaderBypass4k => '4K は自動バイパス（1080p 以下のみ適用）';

  @override
  String get playerSettingsPictureEq => '映像カラー調整 (Picture EQ)';

  @override
  String get playerSettingsBrightness => '明るさ';

  @override
  String get playerSettingsContrast => 'コントラスト';

  @override
  String get playerSettingsSaturation => '彩度';

  @override
  String get playerSettingsGamma => 'ガンマ';

  @override
  String get playerSettingsHue => '色相';

  @override
  String get playerSettingsAudioSync => '音声同期オフセット';

  @override
  String get playerSettingsSubtitleSync => '字幕タイミング調整';

  @override
  String get playerSettingsCustomizeSubtitle =>
      '字幕の外観をカスタマイズ（サイズ・縁取り・背景・プレビュー）';

  @override
  String get playerVideoFitContain => '画面に合わせる';

  @override
  String get playerVideoFitCover => '拡大して埋める';

  @override
  String get playerVideoFitFill => '引き伸ばし';

  @override
  String get playerAspectFill => '引き伸ばし';

  @override
  String get playerOsdDiscMenu => 'ディスクメニュー (Ctrl+M)';

  @override
  String get playerOsdChapters => 'チャプター';

  @override
  String get playerOsdDanmakuShortcut => '弾幕 (D)';

  @override
  String get playerOsdDanmaku => '弾幕設定';

  @override
  String get playerOsdScreenshotShortcut => 'スクリーンショット (F12)';

  @override
  String get playerOsdScreenshot => 'スクリーンショット';

  @override
  String get playerOsdProControlsFull => 'プロ機能（A-Bリピート / 回転 / ゲイン）';

  @override
  String get playerOsdProControls => 'プロ機能';

  @override
  String get playerOsdMiniWindow => '最前面ミニウィンドウ';

  @override
  String get playerOsdPip => 'ピクチャ・イン・ピクチャ (PiP)';

  @override
  String get playerOsdVideoShaders => '4K HDR・Anime4K・デコーダー設定';

  @override
  String get playerOsdVideoDecoder => '画質とデコーダー';

  @override
  String get playerOsdStatsHudShortcut => 'メディア統計 HUD (I / Tab)';

  @override
  String get playerOsdStatsHud => 'メディア統計 HUD';

  @override
  String get playerOsdLockScreenShortcut => '画面ロック (L)';

  @override
  String get playerOsdLockScreen => '画面ロック';

  @override
  String get playerOsdMore => 'その他';

  @override
  String get playerOsdSkipOp => '+85秒 OPスキップ';

  @override
  String get playerOsdFitToScreen => '画面に合わせる';

  @override
  String get playerOsdCropToFill => '拡大して埋める';

  @override
  String get playerOsdFullscreenShortcut => 'フルスクリーン (F)';

  @override
  String get playerOsdExitFullscreenShortcut => 'フルスクリーン終了 (F)';

  @override
  String get playerTrackDefault => 'デフォルト';

  @override
  String get playerTrackForced => '強制字幕';

  @override
  String get playerLangAutoLocale => '自動（アプリの言語）';

  @override
  String get playerLangOriginal => 'オリジナル音声';

  @override
  String get playerSubtitlesOff => '字幕オフ';

  @override
  String playerRemoteJump(String text) {
    return '$text へジャンプ';
  }

  @override
  String get playerOnlineSubtitleLoaded => 'オンライン字幕を読み込みました';

  @override
  String get playerDiscFallbackTitle => 'ディスクメニューを起動できなかったため本編を再生します';

  @override
  String get playerDiscFallbackSubtitle =>
      '設定で Blu-ray ランタイムを確認するか、右上のディスクアイコンからタイトル・チャプターを選択できます';

  @override
  String playerPlaybackError(String error) {
    return '再生エラー：$error';
  }

  @override
  String get playerErrorExit => '終了';

  @override
  String get engineLibassAndroidHint => 'Android：/system/fonts＋内蔵フォント';

  @override
  String get enginePreferredAudioLang => '優先する音声言語';

  @override
  String get enginePreferredSubLang => '優先する字幕言語';

  @override
  String get engineAutoForcedSubTitle => '強制字幕を自動選択';

  @override
  String get engineAutoForcedSubSubtitle => '音声が優先言語と一致する場合に強制・看板字幕を有効化';

  @override
  String get enginePreferSdhTitle => 'SDH / クローズドキャプションを優先';

  @override
  String get enginePreferSdhSubtitle => '利用可能な場合に聴覚障害者向け (SDH/CC) 字幕を優先します';

  @override
  String get engineRememberSpeedTitle => '再生速度を記憶';

  @override
  String get engineRememberSpeedSubtitle => '動画やエピソード間で前回の再生速度を自動的に引き継ぎます';

  @override
  String get scrobblerTraktClientSecret => 'Trakt Client Secret';

  @override
  String get scrobblerSimklClientId => 'Simkl Client ID';

  @override
  String get scrobblerSimklAccessToken => 'Simkl アクセストークン';

  @override
  String get scrobblerTraktSyncHistoryBtn => 'Trakt 視聴履歴を同期';

  @override
  String scrobblerTraktSyncSummary(int pulled, int matched, int updated) {
    return 'Trakt 同期完了：取得 $pulled 件、一致 $matched 件、更新 $updated 件';
  }

  @override
  String get syncAutoSyncTitle => '起動・復帰・再生停止時に自動同期';

  @override
  String get syncAutoSyncSubtitle => '同期が有効なときにバックグラウンド実行（30秒クールダウン）';

  @override
  String get syncAutoSyncRunning => 'バックグラウンドで自動同期中…';

  @override
  String syncAutoSyncError(String error) {
    return '自動同期エラー：$error';
  }

  @override
  String syncAutoSyncLast(String time) {
    return '前回の自動同期：$time';
  }

  @override
  String get sourcesSpeedTest => '速度テスト';

  @override
  String get sourcesScanModeLabel => 'スキャンモード';

  @override
  String get sourcesChangeScanModeTooltip => 'スキャンモードを変更';

  @override
  String get sourcesScanModeAll => '全件スキャン';

  @override
  String get sourcesScanModeSelected => '選択フォルダのみ';

  @override
  String get sourcesScanModeBrowseOnly => '参照のみ';

  @override
  String get sourcesScanModeBrowseOnlyLong => '参照のみ／オンデマンド';

  @override
  String sourcesScanModeChanged(String name, String mode) {
    return '「$name」のスキャンモードを変更しました：$mode';
  }

  @override
  String speedTestDialogTitle(String name) {
    return '速度テスト · $name';
  }

  @override
  String get speedTestBenchmarking => 'シーケンシャル読み込み速度を計測中…';

  @override
  String get speedTestReadinessRemux4k => '4K HDR Remux 対応 (>= 100 Mbps)';

  @override
  String get speedTestReadinessStream4k => '4K ストリーム対応 (>= 35 Mbps)';

  @override
  String get speedTestReadinessHd1080p => '1080p HD 対応 (>= 12 Mbps)';

  @override
  String get speedTestReadinessLow => '低帯域 (< 12 Mbps)';

  @override
  String get speedTestFirstByteLatency => '初回バイト遅延';

  @override
  String get speedTestSampleSize => 'サンプルサイズ';

  @override
  String get speedTestElapsedTime => '経過時間';

  @override
  String get speedTestTestedPath => 'テストパス';

  @override
  String get speedTestRunAgain => '再計測';

  @override
  String get serverRemoteUrlLabel => 'リモート / Tailscale URL（任意）';

  @override
  String serverBackupUrlLabel(int index) {
    return 'バックアップ URL #$index';
  }

  @override
  String get serverRemoveUrlTooltip => 'URL を削除';

  @override
  String get serverAddUrlBtn => 'ホーム／外出先 URL を追加';

  @override
  String get connectRoleDesktop => 'デスクトップ';

  @override
  String get connectRoleTablet => 'タブレット';

  @override
  String get connectRoleTv => 'テレビ';

  @override
  String get connectRoleMobile => 'モバイル';

  @override
  String get connectRemoteTouchpad => 'タッチパッド';

  @override
  String get connectRemoteDpad => '方向キー';

  @override
  String get connectRemoteTouchpadHint =>
      'タップ：再生/一時停止 · スワイプ：シーク/音量 · ダブルタップ：全画面';

  @override
  String get connectRemoteFullscreen => 'フルスクリーン';

  @override
  String get connectRemoteVolUpShort => '音量 +';

  @override
  String get connectRemoteVolDownShort => '音量 -';

  @override
  String get connectRemoteDpadUp => '上';

  @override
  String get connectRemoteDpadDown => '下';

  @override
  String get connectRemoteDpadLeft => '左';

  @override
  String get connectRemoteDpadRight => '右';

  @override
  String get connectRemoteMenuInfo => 'メニュー / 情報';

  @override
  String get connectRemoteNextTrack => 'トラック切替';

  @override
  String get connectRemoteSubtitle => '字幕';

  @override
  String get connectRemoteCycle => '切替';

  @override
  String get connectRemoteToggle => '切替';

  @override
  String get connectRemoteKeyboard => 'キーボード';

  @override
  String get connectRemoteJumpText => 'ジャンプ / 文字';

  @override
  String get connectRemoteSwitchDevice => 'デバイスを切替';

  @override
  String get connectRemotePrevEpisode => '前のエピソード';

  @override
  String get connectRemoteNextEpisode => '次のエピソード';

  @override
  String get connectRemotePrevious => '前へ';

  @override
  String get connectRemoteNext => '次へ';

  @override
  String get connectRemoteRewind10 => '10秒戻す';

  @override
  String get connectRemoteForward30 => '30秒送る';

  @override
  String get connectRemoteMute => 'ミュート';

  @override
  String get connectRemoteVolDown => '音量を下げる';

  @override
  String get connectRemoteVolUp => '音量を上げる';

  @override
  String get connectRemoteKeyboardTitle => 'リモートキーボード＆ジャンプ';

  @override
  String get connectRemoteKeyboardLabel => 'タイムスタンプ（例：12:30）または文字';

  @override
  String get connectRemoteKeyboardHint => '12:30、1:05:00、または検索テキスト';

  @override
  String get connectRemoteSend => '送信';

  @override
  String get connectRemoteAudioTrack => '音声トラック';

  @override
  String connectRemoteVolumeHint(int pct) {
    return '音量 $pct%';
  }

  @override
  String connectRemoteSpeedHint(String speed) {
    return '再生速度 $speed';
  }

  @override
  String connectRemoteSeekHint(String time) {
    return 'シーク $time';
  }

  @override
  String connectRemoteSentHint(String text) {
    return '送信済み：$text';
  }

  @override
  String get connectRemotePhoneRemote => 'スマホリモコン';

  @override
  String get connectRemoteFullScreenPad => 'フルスクリーンパッド';

  @override
  String connectRemoteOnScreen(String title) {
    return '再生中 · $title';
  }

  @override
  String get connectRemotePanelSubtitle => 'タッチパッド · 方向キー · シネマ操作';

  @override
  String get connectRemoteQuickPlayPause => 'クイック再生 / 一時停止';

  @override
  String connectRemoteInputReceived(String text) {
    return 'リモート入力：$text';
  }

  @override
  String get engineBackgroundAudioTitle => 'バックグラウンド音声再生';

  @override
  String get engineBackgroundAudioSubtitle =>
      'アプリを離れても音声再生を維持し、ロック画面・Bluetooth・OS のメディア操作に対応します';

  @override
  String get engineAfrTitle => '24p 自動フレームレート同期（AFR）';

  @override
  String get engineAfrSubtitle =>
      '画面リフレッシュレートを動画の fps（例：23.976fps → 47.95/24Hz）に合わせ、3:2 プルダウンのジャダーを軽減します';

  @override
  String get engineAfrAllowNonSeamlessTitle => '非シームレス切替を許可';

  @override
  String get engineAfrAllowNonSeamlessSubtitle =>
      '表示モード切替時に HDMI や画面が一瞬暗転する場合があります';

  @override
  String get playerTabletopMode => 'テーブルトップモード';

  @override
  String get playerExitTabletopMode => 'テーブルトップモードを終了';

  @override
  String get playerVideoFitCropShort => 'クロップ';

  @override
  String get playerTabletopPictureEq => '画質 EQ';

  @override
  String get playerTabletopResetEq => 'EQ をリセット';

  @override
  String get playerTabletopNoAudioTracks => '利用可能な音声トラックがありません';

  @override
  String get playerTabletopNoChapters => 'この動画にチャプターはありません';

  @override
  String get playerTabletopSingleVideo => '単体動画の再生中';

  @override
  String get serverDirectModeTitle => 'ダイレクトモード（ゼロインデックス）';

  @override
  String get serverDirectModeBadge => 'ゼロインデックス';

  @override
  String get serverDirectModeSubtitle =>
      '大規模な Jellyfin / Emby / Plex ライブラリをローカルスキャンなしで即座にライブ閲覧・検索';

  @override
  String get serverAddBrowse => '追加して閲覧';

  @override
  String get sourcesScanModeDirect => 'ダイレクトモード';

  @override
  String get sourcesBrowseDirectBtn => '直接閲覧';

  @override
  String get sourcesSavedSourcesHeading => '保存済みソース';

  @override
  String get sourcesQuickMenuBadge => 'クイックメニュー';

  @override
  String get sourcesDirectModeHint => 'ライブゼロインデックス · ローカルスキャン不要';

  @override
  String directSearchHint(String name) {
    return '$name を直接検索...';
  }

  @override
  String get directClearSearch => '検索をクリア';

  @override
  String get directConnectedTitle => 'ダイレクトモードで接続済み';

  @override
  String get directConnectedSubtitle => '上のライブラリを選ぶか検索して、サーバーをライブ閲覧してください。';

  @override
  String directResultsCount(int count) {
    return '$count 件の結果';
  }

  @override
  String directItemsCount(int count) {
    return '$count 件のアイテム';
  }

  @override
  String get directSortBy => '並び替え';

  @override
  String get directSortTitleAsc => 'タイトル A–Z';

  @override
  String get directSortTitleDesc => 'タイトル Z–A';

  @override
  String directNoMatchingItems(String name) {
    return '$name に一致するアイテムがありません';
  }

  @override
  String get directNoItemsInView => 'このビューにアイテムはありません';

  @override
  String get directLoading => '読み込み中...';

  @override
  String get directServerRequestFailed => 'サーバーリクエストに失敗しました';

  @override
  String get directItemFallbackTitle => 'ダイレクトアイテム';

  @override
  String directUpdateWatchedFailed(String error) {
    return '視聴済み状態の更新に失敗しました：$error';
  }

  @override
  String directUpdateFavoriteFailed(String error) {
    return 'お気に入り状態の更新に失敗しました：$error';
  }

  @override
  String directStartPlaybackFailed(String error) {
    return '再生を開始できませんでした：$error';
  }

  @override
  String get directWatchedBadge => '視聴済み';

  @override
  String directChaptersCount(int count) {
    return '$count チャプター';
  }

  @override
  String get directIntroSkipBadge => 'イントロスキップ';

  @override
  String directResumeAt(String time) {
    return '再開 · $time';
  }

  @override
  String directPlayEpisode(String code) {
    return '$code を再生';
  }

  @override
  String directResumeEpisodeAt(String code, String time) {
    return '$code を再開 · $time';
  }

  @override
  String get directRemoveFavorite => 'お気に入りを解除';

  @override
  String get directReadMore => '続きを読む';

  @override
  String get directMediaTracks => 'メディアトラック';

  @override
  String get directPlayEpisodeTooltip => 'エピソードを再生';

  @override
  String get directLoadItemFailed => 'アイテム詳細の読み込みに失敗しました';

  @override
  String get navCompactRail => 'サイドバーを折りたたむ';

  @override
  String get navExpandRail => 'サイドバーを展開';

  @override
  String get navOpenUrlShortcut => 'URL を開く (Ctrl+U)';

  @override
  String get navToolsTooltip => 'ツール';

  @override
  String get workbenchTitle => 'マッチワークベンチ';

  @override
  String get workbenchSubtitle =>
      'NAS・クラウドの複雑なファイル名を自動解析し、正確にマッチングして Kodi/TMM .nfo を書き出します';

  @override
  String get workbenchSourceLabel => 'ソース';

  @override
  String get workbenchAllSources => 'すべてのソース';

  @override
  String get workbenchFilterUnmatched => '未識別';

  @override
  String get workbenchFilterPendingReview => '確認待ち';

  @override
  String get workbenchFilterMissingPoster => 'ポスターなし';

  @override
  String get workbenchFilterAll => 'すべて';

  @override
  String get workbenchStatusMatched => '一致済み';

  @override
  String get workbenchSmartAutoScrape => 'スマート自動取得';

  @override
  String get workbenchBatchExportNfo => '.nfo 一括書き出し';

  @override
  String get workbenchWriteNfoToggle => '.nfo を同時に書き出す';

  @override
  String get workbenchExportNfo => '.nfo を書き出し';

  @override
  String get workbenchAccept => '承認';

  @override
  String get workbenchDismiss => '候補を却下';

  @override
  String get workbenchPickMatch => '手動マッチ';

  @override
  String get workbenchOpenButton => 'マッチワークベンチを開く';

  @override
  String get workbenchEmpty => 'この表示で識別確認が必要なアイテムはありません';

  @override
  String workbenchSmartScrapeSummary(
    int processed,
    int autoApplied,
    int pendingReview,
    int noMatch,
  ) {
    return 'スマート取得完了：処理 $processed 件、自動一致 $autoApplied 件、確認待ち $pendingReview 件、未一致 $noMatch 件';
  }

  @override
  String workbenchSmartScrapeNfoSuffix(int count) {
    return '、.nfo $count 件を書き出し';
  }

  @override
  String workbenchBatchNfoSummary(
    int written,
    int skipped,
    int episodesWritten,
    int artworkWritten,
  ) {
    return '.nfo 一括書き出し完了：書き出し $written、スキップ $skipped、エピソード $episodesWritten、アートワーク $artworkWritten';
  }

  @override
  String workbenchMatchApplied(String title) {
    return 'マッチを適用しました：$title';
  }

  @override
  String workbenchMatchUpdated(String title) {
    return 'マッチを更新しました：$title';
  }

  @override
  String workbenchExportedNfo(String path) {
    return '.nfo を書き出しました：$path';
  }

  @override
  String get fixMatchApplyToSeries => 'シリーズ全体に適用';

  @override
  String get fixMatchWriteNfoArtwork => 'Kodi/TMM .nfo とアートワークを同時書き出し';

  @override
  String get healthBatchScrapeAll => 'すべて一括取得';

  @override
  String healthBatchScrapeDone(
    int autoApplied,
    int pendingReview,
    int noMatch,
  ) {
    return '一括取得完了：自動適用 $autoApplied 件、確認待ち $pendingReview 件、未一致 $noMatch 件';
  }

  @override
  String healthReviewQueueCount(int count) {
    return '確認待ちキュー ($count)';
  }

  @override
  String get officialPluginsHeaderTitle => '公式モジュラープラグイン';

  @override
  String get officialPluginsHeaderSubtitle => '初期状態はすべてオフ · 純粋なローカル＆NAS シネマコア';

  @override
  String get officialPluginTagOfficial => '公式';

  @override
  String get officialPluginStatusOn => 'オン';

  @override
  String get officialPluginStatusOff => 'オフ';

  @override
  String get officialPluginOnlineAnimeTitle => 'オンラインアニメ（Kazumi ルール）';

  @override
  String get officialPluginOnlineAnimeDesc =>
      'オンラインアニメタブとユーザー提供の Kazumi JSON ルールエンジンを有効化します（内蔵ソースなし）。';

  @override
  String get officialPluginIptvTitle => 'IPTV ライブ TV';

  @override
  String get officialPluginIptvDesc =>
      'ユーザー提供の M3U/M3U8 プレイリストと XMLTV 番組表に対応するライブ TV タブを有効化します（内蔵チャンネルなし）。';

  @override
  String get officialPluginNsfwTitle =>
      'NSFW オンラインメタデータ＆プライベート保管庫（Peach-Mitao + MHTI）';

  @override
  String get officialPluginNsfwDesc =>
      '品番・成人向け解析、任意設定の TMDB R18／カスタムバックエンド、カバー自動切り抜き、隔離保管庫を有効化します（内蔵コンテンツなし）。';

  @override
  String get officialPluginConfigure => '設定';

  @override
  String get officialPluginOpenVault => '保管庫を開く';

  @override
  String get officialPluginTagBlur => 'ぼかし';

  @override
  String get officialPluginTagPin => 'PIN ロック';

  @override
  String get officialPluginNsfwEnabledSnack =>
      '公式 NSFW メタデータ＆プライベート保管庫プラグインを有効にしました';

  @override
  String get officialPluginNsfwDisabledSnack =>
      '公式 NSFW プラグインを無効にし、プライベート保管庫をロックしました';

  @override
  String get pluginsCommunityHeader => 'コミュニティルール＆拡張機能';

  @override
  String get pluginsChannelOpenSource => 'オープンソース';

  @override
  String get pluginsChannelAppStore => 'App Store';

  @override
  String get pluginsInstallPdExampleBtn =>
      'Internet Archive パブリックドメイン映画サンプルを導入';

  @override
  String pluginsInstalledPdExampleSnack(int count) {
    return 'Internet Archive パブリックドメインサンプルを導入しました（$count 件）';
  }

  @override
  String get pluginsAppStorePolicyNote =>
      'App Store 配布ポリシー（PRD 4.8）：サードパーティスクレイピングおよび 18+ プラグインは自動的に非表示になります。';

  @override
  String get nsfwConfigSheetTitle => 'NSFW メタデータ＆プライベート保管庫設定';

  @override
  String get nsfwConfigLocalFirstNote =>
      'ローカル優先：TMDB R18 やカスタムオンラインバックエンドを有効にしなくても、ローカル／NAS 内の .nfo ファイルとカバー画像は完全にオフラインで読み込めます。';

  @override
  String get nsfwConfigOnlineSourcesHeader => 'オンラインメタデータ取得元（任意）';

  @override
  String get nsfwConfigTmdbR18Title => 'TMDB R18 検索（include_adult=true）';

  @override
  String get nsfwConfigTmdbR18Subtitle =>
      'OVA や成人向けタイトルの検索時に TMDB の成人向け結果取得を許可します。';

  @override
  String get nsfwConfigTestR18Btn => 'R18 応答をテスト';

  @override
  String get nsfwConfigTesting => 'テスト中…';

  @override
  String nsfwConfigR18VisibleCount(int count) {
    return 'R18 取得可能 ($count)';
  }

  @override
  String get nsfwConfigR18NotVisible => 'R18 取得不可';

  @override
  String get nsfwConfigCustomBackendTitle => 'カスタム MetaTube / MHTI 互換バックエンド';

  @override
  String get nsfwConfigTokenSavedTag => 'トークン保存済み';

  @override
  String get nsfwConfigBackendUrlLabel => 'バックエンドベース URL';

  @override
  String get nsfwConfigTokenLabel => 'Bearer トークン（OS キーチェーン保存・任意）';

  @override
  String get nsfwConfigTokenHintReplace => '新しいトークンを入力して上書き';

  @override
  String get nsfwConfigTokenHintOptional => '不要な場合は空欄のまま';

  @override
  String get nsfwConfigClearTokenBtn => '保存済みトークンを削除';

  @override
  String get nsfwConfigTokenClearedMsg => 'カスタムエンドポイントのトークンを削除しました';

  @override
  String get nsfwConfigArtworkPrivacyHeader => 'アートワーク＆プライバシー保護';

  @override
  String get nsfwConfigAutoCropTitle => '右半分カバー自動トリミング（47.2%）';

  @override
  String get nsfwConfigAutoCropSubtitle =>
      '横長カバーの右側 47.2% から 2:3 縦長ポスターを自動切り抜きします。';

  @override
  String get nsfwConfigBlurTitle => 'サムネイルぼかしモード';

  @override
  String get nsfwConfigBlurSubtitle =>
      'プライベート保管庫内では、初期状態でポスターとサムネイルにぼかしを適用します。';

  @override
  String get nsfwConfigPinLockHeader => 'プライベート保管庫 PIN ロック';

  @override
  String get nsfwConfigPinActiveTag => 'PIN 有効';

  @override
  String get nsfwConfigPinNoneTag => 'PIN なし';

  @override
  String get nsfwConfigNewPinLabel => '新しい保管庫 PIN（4 文字以上）';

  @override
  String get nsfwConfigSetPinLabel => '保管庫 PIN を設定（4 文字以上）';

  @override
  String get nsfwConfigChangePinBtn => 'PIN を変更';

  @override
  String get nsfwConfigSetPinBtn => 'PIN を設定';

  @override
  String get nsfwConfigClearPinBtn => 'PIN を解除';

  @override
  String get nsfwConfigPinMinCharsError => '保管庫 PIN は 4 文字以上で入力してください';

  @override
  String get nsfwConfigPinUpdatedMsg => '保管庫 PIN を更新しました';

  @override
  String get nsfwConfigPinClearedMsg => '保管庫 PIN を解除しました';

  @override
  String get nsfwConfigSavedMsg => '設定を保存しました';

  @override
  String get nsfwConfigSaveSettingsBtn => '設定を保存';

  @override
  String get nsfwConfigSaving => '保存中…';

  @override
  String get nsfwDisclaimerTitle => '18+ 成人向けメタデータおよび法令遵守免責事項';

  @override
  String get nsfwDisclaimerIntro =>
      '公式 NSFW メタデータ＆プライベート保管庫プラグイン（Peach-Mitao + MHTI）を有効にする前に、以下の 6 条項をすべてお読みのうえ同意してください。';

  @override
  String get nsfwDisclaimerClause1Title => '1. 年齢要件（18 歳以上・法定成人）';

  @override
  String get nsfwDisclaimerClause1Body =>
      '利用者は 18 歳以上であり、居住する国・地域・法域における法定成人年齢に達しており、成人向けメディアのメタデータ閲覧および個人所有ファイルの管理が法的に許可されていることを確認します。未成年者による本プラグインの利用は厳禁です。家族や他者と共有する端末では、必ず事前に保管庫 PIN ロックを設定してください。';

  @override
  String get nsfwDisclaimerClause2Title => '2. 純粋なローカル・個人ライブラリツール（コンテンツ非内蔵）';

  @override
  String get nsfwDisclaimerClause2Body =>
      'Fira Player は純粋なローカルおよび NAS 向けメディアプレーヤーです。本アプリおよび本公式プラグインは、成人向け動画・音声ファイル、配信 URL、トレント／マグネット検索サイト、または事前設定された第三者成人向けスクレイピングサイトを一切内蔵・ホスト・配信・索引しません。オンライン検索を有効にしなくても、ローカル／NAS 内の .nfo ファイルやカバー画像は完全にオフラインで機能します。';

  @override
  String get nsfwDisclaimerClause3Title => '3. 利用者自身の法令・規制遵守責任';

  @override
  String get nsfwDisclaimerClause3Body =>
      '利用者は、ローカルドライブ・NAS・個人サーバーに保存されたすべてのメディアファイルの適法性、所有権、保管および利用について単独で法的・規制的責任を負います。また、利用者が自ら設定する TMDB API キーや自前・第三者の MetaTube/MHTI 互換メタデータエンドポイントについても、適用法令および各サービスの利用規約を遵守する責任を負います。';

  @override
  String get nsfwDisclaimerClause4Title => '4. 第三者メタデータサービスとゼロテレメトリ保護';

  @override
  String get nsfwDisclaimerClause4Body =>
      '利用者が明示的に TMDB R18（include_adult=true）を有効化、またはカスタム MetaTube/MHTI 互換バックエンド URL を設定した場合にのみ、Fira Player はローカルファイル名から解析した品番やタイトルを端末から指定サーバーへ直接送信します。Fira Player は中央中継サーバーを一切運用せず、視聴履歴・ライブラリ一覧・個人識別テレメトリを一切収集しません。';

  @override
  String get nsfwDisclaimerClause5Title => '5. ローカルプライバシーと保管庫の隔離境界';

  @override
  String get nsfwDisclaimerClause5Body =>
      'NSFW としてマークされた作品およびプライベート設定のソースは、通常のホーム・ライブラリ・検索・視聴中・スマートコレクション・視聴統計から厳格に隔離されます。プライベート保管庫はアプリ起動時に常にロック状態で開始し、バックグラウンド移行または非表示時に自動で再ロックされ、任意のソルト付き SHA-256 PIN ロックおよびサムネイルぼかし機能を備えます。端末の物理的保護、OS バックアップ、スクリーンショット、画面共有の管理は利用者自身の責任となります。';

  @override
  String get nsfwDisclaimerClause6Title => '6. いつでも撤回可能なオプトインとストア配布基準';

  @override
  String get nsfwDisclaimerClause6Body =>
      '本公式プラグインは初期状態で完全に無効であり、App Store 向け配布ビルドでは恒久的に非表示です。プラグインハブからいつでもオプトインを撤回でき、無効化するとオンライン NSFW 検索と品番解析は直ちに停止され、セッションがロックされて保管庫 UI の入口も非表示になりますが、ローカルや NAS 上の動画ファイルが削除されることはありません。';

  @override
  String get nsfwDisclaimerAcceptCheckbox =>
      '私は 18 歳以上であり、上記のすべての条項を読み理解したうえで同意します';

  @override
  String get nsfwDisclaimerEnableBtn => '公式プラグインを有効化';

  @override
  String get nsfwPinUnlockTitle => 'プライベート保管庫をロック解除';

  @override
  String get nsfwPinSetTitle => '保管庫 PIN を設定';

  @override
  String get nsfwPinChangeTitle => '保管庫 PIN を変更';

  @override
  String get nsfwPinUnlockSubtitle =>
      '現在のセッションでプライベート項目を表示するには保管庫 PIN を入力してください。';

  @override
  String get nsfwPinSetSubtitle =>
      '4〜12 桁の数字 PIN を設定してください。アプリがバックグラウンドに移行すると保管庫は自動でロックされます。';

  @override
  String get nsfwPinFieldLabel => '保管庫 PIN';

  @override
  String get nsfwPinNewFieldLabel => '新しい PIN';

  @override
  String get nsfwPinConfirmFieldLabel => 'PIN を確認';

  @override
  String get nsfwPinErrorEmpty => 'PIN を入力してください。';

  @override
  String get nsfwPinErrorTooShort => 'PIN は 4 桁以上の数字で入力してください。';

  @override
  String get nsfwPinErrorMismatch => '入力された PIN が一致しません。';

  @override
  String get nsfwPinErrorIncorrect => 'PIN が正しくありません。もう一度お試しください。';

  @override
  String get nsfwPinRemoveBtn => 'PIN を削除';

  @override
  String get nsfwPinUnlockBtn => 'ロック解除';

  @override
  String get nsfwPinSaveBtn => 'PIN を保存';

  @override
  String get nsfwVaultTitle => 'プライベート保管庫';

  @override
  String get nsfwVaultBackTooltip => '戻る';

  @override
  String get nsfwVaultDisabledTitle => 'プライベート保管庫は無効です';

  @override
  String get nsfwVaultDisabledBody =>
      '隔離されたローカル保管庫にアクセスするには、プラグインハブで「公式 NSFW メタデータプラグイン」を有効にしてください。無効時は一切のプライベートデータを照会しません。';

  @override
  String get nsfwVaultBackToLibrary => 'ライブラリに戻る';

  @override
  String get nsfwVaultLockedTitle => 'プライベート保管庫はロックされています';

  @override
  String get nsfwVaultLockedPinBody =>
      'このセッションを解除するには保管庫 PIN を入力してください。アプリがバックグラウンドに移行すると自動で再ロックされます。';

  @override
  String get nsfwVaultLockedNoPinBody =>
      'このセッションをロック解除して、隔離されたローカル保管庫を閲覧します。アプリがバックグラウンドに移行すると自動で再ロックされます。';

  @override
  String get nsfwVaultUnlockBtn => '保管庫をロック解除';

  @override
  String get nsfwVaultUnlockedSession => '現在のセッションは解除済み';

  @override
  String nsfwVaultItemCount(int count) {
    return '隔離アイテム $count 件';
  }

  @override
  String get nsfwVaultBlurTooltipOn => 'サムネイルぼかしをオフ';

  @override
  String get nsfwVaultBlurTooltipOff => 'サムネイルをぼかす';

  @override
  String get nsfwVaultBlurShort => 'ぼかし';

  @override
  String get nsfwVaultBlurredLabel => 'ぼかし中';

  @override
  String get nsfwVaultClearLabel => '鮮明';

  @override
  String get nsfwVaultLockBtn => 'ロック';

  @override
  String get nsfwVaultPinUpdatedSnack => '保管庫 PIN の設定を更新しました。';

  @override
  String get nsfwVaultSearchHint => '品番（例：ABC-123）またはタイトルで検索';

  @override
  String get nsfwVaultSortTooltip => '並び替え';

  @override
  String get nsfwVaultSortRecentlyAdded => '追加日時が新しい順';

  @override
  String get nsfwVaultSortReleaseCode => '品番 A–Z';

  @override
  String get nsfwVaultSortTitle => 'タイトル A–Z';

  @override
  String get nsfwVaultSortYear => '年が新しい順';

  @override
  String get nsfwVaultSortRating => '評価が高い順';

  @override
  String get nsfwVaultFilterSubtitled => '字幕付き (-C)';

  @override
  String get nsfwVaultFilterUncensored => '無修正 (-U)';

  @override
  String get nsfwVaultFilterClear => 'クリア';

  @override
  String get nsfwVaultClearFilters => 'フィルターをクリア';

  @override
  String get nsfwVaultFacetPerformers => '出演者';

  @override
  String get nsfwVaultFacetStudios => 'メーカー・レーベル';

  @override
  String get nsfwVaultFacetSeries => 'シリーズ';

  @override
  String get nsfwVaultLoadFailed => '保管庫の読み込みに失敗しました';

  @override
  String get nsfwVaultRetry => '再試行';

  @override
  String get nsfwVaultEmptyFilteredTitle => '条件に一致する項目がありません';

  @override
  String get nsfwVaultEmptyFilteredBody => '別の品番で検索するか、フィルターをクリアしてみてください。';

  @override
  String get nsfwVaultEmptyTitle => 'プライベート保管庫は空です';

  @override
  String get nsfwVaultEmptyBody => 'ローカルソースや個別の作品をプライベートに設定すると、ここに隔離表示されます。';

  @override
  String get nsfwVaultCropCoverTitle => 'カバーを切り抜き (2:3)';

  @override
  String get nsfwVaultCropCoverSubtitle => '横長ファンアートの右半分から 2:3 縦長ポスターを作成';

  @override
  String get nsfwVaultMoveOutTitle => 'プライベート保管庫から移動';

  @override
  String get nsfwVaultMoveOutSubtitle => 'この作品を通常のライブラリに戻します';

  @override
  String get nsfwVaultMovedOutSnack => 'プライベート保管庫から移動しました。';

  @override
  String get nsfwVaultCoverCroppedSnack => 'カバーを 2:3 縦長ポスターに切り抜きました。';

  @override
  String nsfwVaultCropFailedSnack(String error) {
    return 'カバーの切り抜きに失敗しました：$error';
  }

  @override
  String nsfwVaultActionFailedSnack(String error) {
    return '操作に失敗しました：$error';
  }

  @override
  String get nsfwDetailSectionTitle => 'カタログ＆カバー情報';

  @override
  String get nsfwDetailCropLandscapeBtn => '横長カバーを切り抜き (2:3)';

  @override
  String get nsfwDetailTagSubtitled => '-C 字幕付き';

  @override
  String get nsfwDetailTagUncensored => '-U 無修正';

  @override
  String nsfwDetailTagStudio(String name) {
    return 'メーカー · $name';
  }

  @override
  String nsfwDetailTagMaker(String name) {
    return 'レーベル · $name';
  }

  @override
  String nsfwDetailTagSeries(String name) {
    return 'シリーズ · $name';
  }

  @override
  String get onlineSubTitle => 'オンライン字幕検索';

  @override
  String get onlineSubProvidersSubtitle =>
      'SubtitleCat · Thunder · Shooter · OpenSubtitles';

  @override
  String get onlineSubHashMatchChip => 'ハッシュ一致対応';

  @override
  String get onlineSubQueryHint => '作品タイトルで字幕を検索…';

  @override
  String get onlineSubSearchBtn => '検索';

  @override
  String get onlineSubEnterTitleError => '検索する作品タイトルを入力してください';

  @override
  String get onlineSubCoreUnavailable => 'ネイティブコアが利用できないためオンライン字幕検索を行えません';

  @override
  String get onlineSubNoMatches => '一致する字幕が見つかりませんでした。タイトルを短くするか原題で検索してみてください。';

  @override
  String onlineSubAllProvidersFailed(String error) {
    return 'すべての字幕プロバイダーで検索に失敗しました。ネットワークを確認して再試行してください（$error）';
  }

  @override
  String get onlineSubDownloading => '字幕をダウンロードして適用中…';

  @override
  String get onlineSubDownloadCoreUnavailable => 'ダウンロード失敗：コアサービスが利用できません';

  @override
  String get onlineSubBadgeHashMatch => 'ハッシュ完全一致';

  @override
  String get onlineSubBadgeTrusted => '信頼済み';

  @override
  String get onlineSubDownloadTooltip => 'ダウンロードして適用';

  @override
  String get onlineSubProviderThunder => 'Thunder';

  @override
  String get onlineSubProviderShooter => 'Shooter';

  @override
  String get onlineSubProviderZimuku => 'Zimuku';

  @override
  String get onlineSubLangZhCn => '簡体字';

  @override
  String get onlineSubLangZhTw => '繁体字';

  @override
  String get onlineSubLangEn => '英語';

  @override
  String get onlineSubLangJa => '日本語';

  @override
  String get navNsfw => 'NSFW';

  @override
  String get nsfwHubModeOnline => 'オンライン NSFW';

  @override
  String get nsfwHubModeVault => 'プライベート保管庫';

  @override
  String get nsfwOnlineSearchHint => 'オンライン NSFW ルールを検索（作品名・品番・出演者…）';

  @override
  String get nsfwOnlineManageRules => 'ルール管理';

  @override
  String get nsfwOnlineRulesSheetTitle => 'NSFW オンラインルール管理';

  @override
  String get nsfwOnlineRulesDisclaimer =>
      '法令遵守に関する注意：Fira Player には成人向けサイトや配信ソースは一切含まれていません。Kazumi 互換ルールはすべてユーザーが独自に追加するもので、アニメタブや通常ライブラリから完全に隔離されて保存されます。';

  @override
  String get nsfwOnlineEmptyRulesTitle => 'NSFW ルールが未登録です';

  @override
  String get nsfwOnlineEmptyRulesBody =>
      'ユーザー提供の Kazumi 互換 JSON・Base64・URL ルールをインポートすると、この隔離された空間内でオンライン検索・再生できます。';

  @override
  String get nsfwOnlineTabFavorites => 'お気に入り';

  @override
  String get nsfwOnlineTabHistory => '視聴履歴';

  @override
  String get nsfwOnlineEmptyFavoritesTitle => 'お気に入りはまだありません';

  @override
  String get nsfwOnlineEmptyFavoritesBody =>
      'オンライン作品をブックマークすると、隔離された専用リストで管理できます。';

  @override
  String get nsfwOnlineEmptyHistoryTitle => 'オンライン視聴履歴はありません';

  @override
  String get nsfwOnlineEmptyHistoryBody =>
      'NSFW オンラインルールの再生履歴はこの専用空間にのみ保存され、通常ライブラリやアニメ履歴には共有されません。';

  @override
  String get nsfwOnlineClearHistory => '履歴をクリア';

  @override
  String get nsfwOnlineHistoryCleared => 'オンライン NSFW 視聴履歴をクリアしました';

  @override
  String get nsfwOnlineRuleTestBtn => 'テスト';

  @override
  String nsfwOnlineRuleTestTitle(String name) {
    return 'ルールをテスト：$name';
  }

  @override
  String get nsfwOnlineRuleTestHint => 'テスト用のキーワードまたは品番を入力…';

  @override
  String get nsfwOnlineRuleTestEmpty => 'このキーワードでは 0 件でした。';

  @override
  String get nsfwOnlineCopyBase64 => 'Base64 をコピー';

  @override
  String get nsfwOnlineCopyJson => 'JSON をコピー';

  @override
  String nsfwOnlineImportedCount(int count) {
    return '$count 件の NSFW ルールをインポートしました';
  }

  @override
  String nsfwOnlineSourcesMatched(int hits, int total) {
    return '$hits/$total ソース一致';
  }

  @override
  String nsfwOnlineSearchingSources(int completed, int total) {
    return '検索中 $completed/$total';
  }

  @override
  String nsfwOnlineUnavailableSources(int count) {
    return '$count 件の空結果またはブロックされたソース';
  }

  @override
  String get nsfwOnlineRetrySource => '再試行';

  @override
  String get nsfwOnlineEditKeyword => '語句を変更';

  @override
  String get nsfwOnlineOpenBrowser => 'ブラウザ';

  @override
  String get nsfwOnlineEpisodeList => 'エピソード';

  @override
  String get nsfwOnlineReverseOrder => '逆順';

  @override
  String get nsfwOnlineSwitchSource => 'ソース切替';

  @override
  String get nsfwOnlineNoRoads => 'このページから再生可能なルートやエピソードを解析できませんでした。';

  @override
  String get nsfwOnlineResolvingStream => 'ストリームを解析中…';

  @override
  String get officialPluginOpenNsfwTab => 'NSFW タブを開く';

  @override
  String get officialPluginNsfwTabActiveTag => 'ナビ表示中';

  @override
  String get appWindowTitle => 'Fira Player';

  @override
  String get playerOsdAlwaysOnTop => '常に最前面に表示';

  @override
  String get playerOsdUnpinWindow => '最前面表示を解除';

  @override
  String get playerOsdBookmarks => 'ブックマーク';

  @override
  String get librarySortAscShort => '昇順';

  @override
  String get librarySortDescShort => '降順';

  @override
  String get mediaProfileRestrictedTitle => '視聴制限中';

  @override
  String get mediaProfileRestrictedBody =>
      '現在のファミリープロフィールの年齢制限により、この作品は視聴できません。';

  @override
  String get settingsThemeOledDarkOnlyHint => 'ダークまたはシステムのダークテーマ時に有効になります';

  @override
  String get navMore => 'その他';

  @override
  String get cmdPaletteOpenUrl => 'URL / ストリームを開く';

  @override
  String get cmdPaletteSwitchProfile => 'ファミリープロフィール切替';

  @override
  String get cmdPaletteScanAll => 'すべてのメディアソースをスキャン';

  @override
  String get cmdPaletteToggleTheme => 'テーマを切替（ダーク / ライト / システム）';

  @override
  String get cmdPaletteToggleTvMode => 'TV 10-Foot モードを切替';

  @override
  String get playlistDropEmpty => 'プレイリスト内に再生可能な項目が見つかりませんでした。';

  @override
  String playlistDropFailed(String error) {
    return 'プレイリストを開けませんでした：$error';
  }

  @override
  String get libraryNewCustomLibrary => 'カスタムライブラリを作成';

  @override
  String get navPodcasts => 'ポッドキャスト';

  @override
  String get navDiscover => '発見';

  @override
  String get libraryBatchSelect => '複数選択';

  @override
  String get libraryBatchExitSelect => '選択を終了';

  @override
  String get bookmarksHubTitle => 'ビデオブックマーク';

  @override
  String get openLocalPlaylistLabel => 'ローカルプレイリストを開く';

  @override
  String get shaderStudioTitle => 'シェーダースタジオ';

  @override
  String get castManualIpHint => 'テレビの IP または UPnP URL（例: 192.168.1.88）';

  @override
  String get castManualConnect => '接続';

  @override
  String castManualNotFound(String target) {
    return '$target に DLNA レンダラーが見つかりません';
  }

  @override
  String get castModeDirectBanner => 'ダイレクト再生 · テレビが直接ストリーミング';

  @override
  String get castModeRelayBanner => 'LAN リレー中 · 端末のスリープを防止してください';

  @override
  String get castResumeLocally => 'この端末で続きを再生';

  @override
  String get searchPinyinSuggestionsLabel => 'ローカル検索候補';

  @override
  String get lanPushTitle => 'スマホから送信（LAN QR）';

  @override
  String get lanPushSubtitle =>
      '同じ Wi-Fi 上のスマホでスキャンし、URL・字幕・サーバーアドレス・TMDB キーを送信できます。';

  @override
  String get lanPushScanHint =>
      '同じ Wi-Fi 上のスマホでこのリンクを開くと、匿名化済み Markdown レポートを表示・コピーできます。';

  @override
  String lanPushReceivedToast(String kind) {
    return 'スマホから受信しました：$kind';
  }

  @override
  String get lanPushSecurityNote =>
      'ローカル Wi-Fi 専用・使い捨て 192 ビットトークン。ダイアログを閉じると即座にポートを閉じます。';

  @override
  String get lanPushRetry => '再試行';

  @override
  String get crashBlackboxTitle => 'クラッシュと再生診断';

  @override
  String get crashBlackboxAbnormalExit => '異常終了';

  @override
  String get crashBlackboxNormalExit => '正常終了';

  @override
  String get crashBlackboxQrExport => 'QR エクスポート';

  @override
  String get crashBlackboxQrTitle => 'QR をスキャンしてスマホへ出力';

  @override
  String get crashBlackboxQrUnavailable => 'LAN QR 出力にはアクティブなローカルコアが必要です。';

  @override
  String get crashBlackboxClearLogs => 'ログを消去';

  @override
  String get crashBlackboxClearedToast => 'ローカル診断ログを消去しました。';

  @override
  String get lanSyncTitle => 'LAN 再生履歴同期';

  @override
  String get lanSyncSubtitle =>
      '同じ Wi-Fi 上の Fira Player 端末を自動検出し、NAS やサーバー不要で視聴履歴と再生位置を統合します。';

  @override
  String get lanSyncEnable => 'LAN 再生履歴同期を有効にする';

  @override
  String get lanSyncPrivacyNote => '再生位置のみ · 認証情報ゼロ';

  @override
  String lanSyncPeersOnline(int count) {
    return '$count 台の端末がオンライン';
  }

  @override
  String get lanSyncNoPeers =>
      'ローカル Wi-Fi で待機中… 同じネットワーク上の別端末で Fira Player を開いてください。';

  @override
  String get lanSyncSyncNow => '今すぐ同期';

  @override
  String lanSyncMergedToast(int merged, int peers) {
    return 'LAN 同期完了 · $peers 台の端末から $merged 件の進捗を統合しました';
  }

  @override
  String get playerDoviShaderFallback => '実験的 Dolby Vision P5 静的シェーダー';

  @override
  String get playerDoviShaderFallbackDesc =>
      'Dolby Vision Profile 5 に実験的な静的色変換を適用します。フレーム単位の RPU メタデータは処理しないため、正確でない場合があります。';

  @override
  String get playerLowRamProfileBadge => '低メモリ自動最適化プロファイル';

  @override
  String get playerPgsUnsupportedHint =>
      'このビルドには PGS 画像字幕デコーダーが含まれていません。テキスト字幕トラックを選択してください。';

  @override
  String get playerLinkRefreshedToast => 'ストリーム URL の有効期限が切れたため、自動で再取得しました。';

  @override
  String get playerStallDowngradePrompt =>
      '頻繁なバッファリングを検出しました。滑らかに再生するため画質を下げますか？';

  @override
  String get communitySourceUnofficialBadge => 'コミュニティ · 非公式';

  @override
  String get communityBridgeTitle => 'コミュニティソースブリッジ';

  @override
  String communitySourcesCountSubtitle(int count) {
    return '$count 件のインポート済みソース';
  }

  @override
  String get communityAddSourceTitle => 'コミュニティソースを追加';

  @override
  String get communityAddSourceBtn => 'ソース追加';

  @override
  String get communityRevokeTooltip => '同意を撤回し全ソースを削除';

  @override
  String get communitySourceRevokedSnack =>
      '同意を撤回し、インポート済みのコミュニティソースをすべて削除しました。';

  @override
  String communityImportSuccessSnack(int count) {
    return '$count 件のコミュニティソースをインポートしました。';
  }

  @override
  String get communityUnavailableKidsTitle => 'キッズモードでは利用不可';

  @override
  String get communityUnavailableKidsBody =>
      'キッズモードが有効な間は、サードパーティ製コミュニティソースは自動的に無効化されます。';

  @override
  String get communityUnavailableAppStoreTitle => 'App Store 版では利用不可';

  @override
  String get communityUnavailableAppStoreBody =>
      'コミュニティソースブリッジは App Store 配布ビルドでは無効化されています。';

  @override
  String get communityConsentGateTitle => '初期設定は無効 · 免責事項への同意が必要';

  @override
  String get communityConsentGateBody =>
      'Fira Player には初期フィードや購読リストは含まれません。ご自身でコミュニティ作成の JSON/XML ソースをインポートする場合のみ有効化してください。';

  @override
  String get communityReviewDisclaimerBtn => '免責事項を確認して有効化';

  @override
  String get communityUnofficialBannerBody =>
      'ユーザー提供のサードパーティソース · Fira Player とは無関係であり、検証・ホストされていません。';

  @override
  String communitySearchHint(String name) {
    return '$name 内を検索...';
  }

  @override
  String get communityCategoryAll => 'すべて';

  @override
  String get communityEmptySourcesTitle => 'コミュニティソースが未追加です';

  @override
  String get communityEmptySourcesBody =>
      '上の「ソース追加」から、ご自身で用意した JSON/XML フィード URL や購読マニフェストを追加してください。';

  @override
  String get communitySourcePausedTitle => 'ソースが無効です';

  @override
  String get communityNoResultsTitle => '動画が見つかりません';

  @override
  String get communityPrevPageBtn => '前へ';

  @override
  String get communityNextPageBtn => '次へ';

  @override
  String get communityToggleSourceDisable => 'ソースを無効化';

  @override
  String get communityToggleSourceEnable => 'ソースを有効化';

  @override
  String get communityRemoveSourceMenu => 'ソースを削除';

  @override
  String get communityImportTabFeedUrl => 'フィード URL';

  @override
  String get communityImportTabSubUrl => '購読 URL';

  @override
  String get communityImportTabPasteJson => 'JSON 貼付';

  @override
  String get communitySourceNameLabel => 'ソース名';

  @override
  String get communityPasteJsonLabel => '購読マニフェスト JSON または単一ソース JSON';

  @override
  String get communityQrImportBtn => 'QR / スマホ送信';

  @override
  String get communityImportSubmitBtn => 'インポート';

  @override
  String get communityNoPlayableEpisodes => '再生可能な http/https エピソードがありません。';

  @override
  String get communityDisclaimerTitle => 'コミュニティソースブリッジ免責事項';

  @override
  String get communityDisclaimerIntro =>
      '機能を有効化または外部コミュニティソースをインポートする前に、以下の内容を必ずご確認ください。';

  @override
  String get communityDisclaimerClause1Title => '1. 中立的な汎用プロトコル解析のみを提供';

  @override
  String get communityDisclaimerClause1Body =>
      'Fira Player はコミュニティ作成の汎用 JSON/XML VOD フィードおよび購読マニフェストを解析する中立的なパーサーのみを提供し、第三者のメディア配信をホスト・索引・中継・キャッシュしません。';

  @override
  String get communityDisclaimerClause2Title => '2. すべて非公式のサードパーティ・コミュニティ提供';

  @override
  String get communityDisclaimerClause2Body =>
      'すべてのルール、フィード、購読リスト、メタデータおよび再生 URL はコミュニティまたはユーザー自身の提供によるものであり、Fira Player の公式機能ではなく、提携・検証・推奨されたものではありません。';

  @override
  String get communityDisclaimerClause3Title => '3. プリインストールソースなし・厳格な制限';

  @override
  String get communityDisclaimerClause3Body =>
      'Fira Player には初期設定のコミュニティソースや購読リストは一切含まれません。本機能は初期状態で無効であり、App Store 版およびキッズモードでは利用できません。いつでも同意を撤回し全ソースを削除できます。';

  @override
  String get communityDisclaimerClause4Title => '4. 法令・著作権遵守に関するユーザー責任';

  @override
  String get communityDisclaimerClause4Body =>
      'インポートするすべてのソースおよび再生するストリームが、お住まいの地域の著作権法・ライセンスおよび関連法令に適合していることの確認と責任は、すべてユーザーご自身に帰属します。';

  @override
  String get communityDisclaimerAcceptCheckbox =>
      'すべてのコミュニティソースが Fira Player とは無関係な非公式サードパーティ製であることを理解し、法令・著作権上の全責任を負うことに同意します。';

  @override
  String get communityDisclaimerCancelBtn => 'キャンセル';

  @override
  String get communityDisclaimerConfirmBtn => '同意して有効化';

  @override
  String get commonCancel => 'キャンセル';

  @override
  String get pluginsGenericActionFailed => '操作に失敗しました。しばらくしてから再試行してください。';

  @override
  String get communityQrUnsupportedKind =>
      'この QR データ種別はコミュニティソースのインポートに対応していません。';

  @override
  String get communityStreamBlockedSsrf =>
      '安全でない、またはプライベートネットワークの再生 URL をブロックしました。';

  @override
  String get communityErrSsrfBlocked =>
      'セキュリティポリシーにより安全でない、またはプライベートネットワークの URL をブロックしました。';

  @override
  String get communityErrInvalidUrl =>
      'URL 形式が無効です。正しい http/https アドレスを入力してください。';

  @override
  String get communityErrTimeout => '接続がタイムアウトしました。しばらくしてから再試行してください。';

  @override
  String get communityErrResponseTooLarge => 'リモートフィードの応答が 4 MiB の安全上限を超えました。';

  @override
  String get communityErrRedirectLimit => 'リモートソースのリダイレクト回数が多すぎます。';

  @override
  String get communityErrParseError => 'フィードまたはマニフェスト形式を解析できませんでした。';

  @override
  String get communityErrDisclaimerRequired => '最初に免責事項を確認して同意してください。';

  @override
  String get communityErrUnavailable => 'コミュニティソースブリッジは現在利用できないか無効になっています。';

  @override
  String get communityErrHttpError => 'リモートコミュニティソースに接続できませんでした。';

  @override
  String get communityErrGeneric => '操作に失敗しました。ソースを確認して再試行してください。';

  @override
  String get communityApiUrlLabel => 'API URL (https://...)';

  @override
  String get communitySubManifestUrlLabel => '購読マニフェスト URL (https://...)';

  @override
  String get communityRevokeConfirmBody =>
      'コミュニティソースブリッジを無効化し、インポート済みのすべてのサードパーティソースを完全に削除します。続行しますか？';

  @override
  String get communityRevokeConfirmBtn => 'すべて削除';

  @override
  String communityRemoveConfirmBody(String name) {
    return '「$name」をコミュニティソース一覧から削除しますか？';
  }

  @override
  String get communityRemoveConfirmBtn => '削除';

  @override
  String get communityFeedLoadFailedTitle => 'フィードの読み込みに失敗しました';

  @override
  String get castManualProbeFooterTitle => 'IP / UPnP URL で手動接続';

  @override
  String castManualFoundToast(String name, String host) {
    return '$name（$host）を検出しました';
  }

  @override
  String get lanPushKidsBlocked => 'キッズモードでは LAN スマホ送信は無効です。';

  @override
  String get lanPushInvalidStreamScheme => '無効なストリーム URL スキームのため拒否されました。';

  @override
  String get lanPushIptvImported => 'スマホから IPTV プレイリストをインポートしました。';

  @override
  String lanPushIptvFailed(String error) {
    return 'IPTV のインポートに失敗しました: $error';
  }

  @override
  String lanPushSubtitleSaved(String fileName) {
    return '字幕を保存しました: $fileName';
  }

  @override
  String lanPushSubtitleFailed(String error) {
    return '字幕の保存に失敗しました: $error';
  }

  @override
  String get lanPushServerUrlCopied => 'サーバーアドレスをコピーしました。ソース画面に貼り付けて接続してください。';

  @override
  String get lanPushTmdbSaved => 'TMDB API キーを保存しました。';

  @override
  String lanPushTmdbFailed(String error) {
    return 'TMDB キーの保存に失敗しました: $error';
  }

  @override
  String get lanPushKindStreamUrl => 'ストリーム URL';

  @override
  String get lanPushKindIptvUrl => 'IPTV URL';

  @override
  String get lanPushKindIptvPlaylist => 'IPTV プレイリスト';

  @override
  String get lanPushKindCommunitySource => 'コミュニティソース';

  @override
  String get lanPushKindSubtitle => '字幕';

  @override
  String get lanPushKindServerUrl => 'サーバーアドレス';

  @override
  String get lanPushKindTmdbKey => 'TMDB キー';

  @override
  String get lanPushSessionExpired => 'セキュリティのため QR セッションの有効期限が切れました。';

  @override
  String get lanPushRegenerateBtn => 'QR を再生成';

  @override
  String lanPushExpiresIn(String time) {
    return '有効期限まで $time';
  }

  @override
  String get deepLinkProfileRestricted => 'このタイトルは現在のプロフィールでは制限されているか利用できません。';

  @override
  String get deepLinkKidsBlockedOpenUrl => 'キッズモードでは外部 URL の再生は無効です。';

  @override
  String get deepLinkKidsBlockedRuleImport => 'キッズモードではルールプラグインのインポートは無効です。';

  @override
  String get deepLinkAppStoreBlockedRuleImport =>
      'アプリストア版ではルールプラグインのインポートは無効です。';

  @override
  String get crashBlackboxClearConfirmTitle => '診断ログを消去しますか？';

  @override
  String get crashBlackboxClearConfirmBody =>
      'ローカルのクラッシュ履歴、レンダリング情報、診断ログを完全に削除します。';

  @override
  String get crashBlackboxExitHistoryTitle => 'Android プロセス終了履歴';

  @override
  String get crashBlackboxRenderSnapshotTitle => 'mpv レンダリング情報';

  @override
  String get engineAdvancedTuningTitle => '高度なエンジン調整';

  @override
  String get engineAdvancedTuningSubtitle =>
      'ハードウェアデコード、HDRトーンマッピング、パススルー、キャッシュ、mpv.conf';

  @override
  String get qrPayloadTooLongError => 'リンクが長すぎて QR コードを生成できません。コピーを使用してください。';

  @override
  String get networkReuseSavedHostHeading =>
      '保存済み NAS / サーバーを再利用（IP・パスワード再入力不要）';

  @override
  String get sourcesAddSiblingFolder => '同じホストの別フォルダを追加';

  @override
  String get sourcesForceRescanSource => 'このソースを強制再スキャン';

  @override
  String get sourcesScanErrorDetailTitle => 'スキャンエラー詳細';

  @override
  String get sourcesCopyErrorBtn => 'エラーをコピー';

  @override
  String get sourcesErrorCopied => 'エラー詳細をクリップボードにコピーしました';

  @override
  String get mediaDetailMetadataLocked => 'メタデータロック済み';

  @override
  String get mediaDetailMetadataLockedHint =>
      'ローカル NFO の lockdata で保護されているため、自動取得で上書きされません。';

  @override
  String get homeRemovedFromContinueWatching => '視聴中から削除しました';

  @override
  String get downloadsAutoDownloadOff => 'オフ';

  @override
  String get downloadsReservedLabel => '予約済み';

  @override
  String get downloadsSourceChangedNotice =>
      'ダウンロード開始後にソースファイルが変更されました。再ダウンロードしてください。';

  @override
  String get downloadsRedownloadBtn => '再ダウンロード';

  @override
  String get downloadsPauseAllBtn => 'すべて一時停止';

  @override
  String get downloadsResumeAllBtn => 'すべて再開';

  @override
  String get downloadsRetryFailedBtn => '失敗を再試行';

  @override
  String get downloadsClearCompletedBtn => '完了済みを削除';

  @override
  String downloadsBulkPausedCount(int count) {
    return '$count 件のダウンロードを一時停止しました';
  }

  @override
  String downloadsBulkResumedCount(int count) {
    return '$count 件のダウンロードを再開しました';
  }

  @override
  String downloadsBulkRetriedCount(int count) {
    return '$count 件の失敗したダウンロードを再試行しています';
  }

  @override
  String downloadsBulkClearedCount(int count) {
    return '$count 件の完了済みダウンロードを削除しました';
  }

  @override
  String get downloadsBulkNoneAffected => '対象となるダウンロードはありません';

  @override
  String get sourcesCancelScanBtn => 'スキャンを中止';

  @override
  String get sourcesScanCancelledSnack => 'スキャンを中止しました';

  @override
  String get sourcesDiagnoseBtn => '接続診断';

  @override
  String get sourcesDiagnoseTitle => '接続診断レポート';

  @override
  String sourcesDiagnoseLatency(int ms) {
    return '$ms ms';
  }

  @override
  String sourcesDiagnoseStage(String stage) {
    return 'ステージ：$stage';
  }

  @override
  String sourcesDiagnoseEntryCount(int count) {
    return '$count 件の項目';
  }

  @override
  String get sourcesDiagnoseWritable => '書き込み可';

  @override
  String get sourcesDiagnoseReadOnly => '読み取り専用';

  @override
  String get taskBannerRetryBtn => '再試行';

  @override
  String get taskBannerViewErrorBtn => 'エラー詳細';

  @override
  String get taskBannerErrorDialogTitle => 'バックグラウンドタスクのエラー詳細';

  @override
  String get editMetaWriteNfoTitle => '保存時に .nfo ファイルを書き出す';

  @override
  String get editMetaWriteNfoSubtitle =>
      '更新したタイトル・あらすじ・評価・外部 ID をローカルまたは書き込み可能な NAS の .nfo に保存します。';

  @override
  String editMetaNfoWriteFailed(String error) {
    return 'メタデータは保存されましたが、.nfo の書き出しに失敗しました：$error';
  }

  @override
  String get scrobblerBangumiSyncWatchingBtn => '視聴中を同期';

  @override
  String scrobblerBangumiWatchingSummary(int count) {
    return 'Bangumi 視聴中を同期しました：$count 件の視聴中アニメ';
  }

  @override
  String get scrobblerBangumiWatchingEmpty => 'Bangumi に接続しました（視聴中のアニメはありません）';

  @override
  String get scrobblerSimklSyncHistoryBtn => '履歴を同期';

  @override
  String scrobblerSimklSyncSummary(int pulled, int matched, int updated) {
    return 'Simkl 同期完了：取得 $pulled 件、一致 $matched 件、更新 $updated 件';
  }

  @override
  String get scrobblerSimklSyncOk => 'Simkl の認証を確認し、視聴履歴を同期しました';

  @override
  String get crashBlackboxPerfTelemetryTitle => 'パフォーマンス計測（P95）';

  @override
  String get crashBlackboxPerfTelemetryEmpty => 'このセッションではまだ遅延サンプルが記録されていません。';

  @override
  String get doviWizardEntryTitle => 'Dolby Vision P5 + RPU セルフチェック';

  @override
  String get doviWizardEntrySubtitle =>
      '内蔵 720p24 テストカードとリアルタイム計測で IPTPQc2 再構成を検証';

  @override
  String get doviWizardPageTitle => 'Dolby Vision P5 セルフチェック';

  @override
  String get doviWizardStepProbe => '1. 環境診断';

  @override
  String get doviWizardStepCard => '2. カラーカード';

  @override
  String get doviWizardStepVerdict => '3. 判定結果';

  @override
  String get doviWizardBackBtn => '戻る';

  @override
  String get doviWizardReprobeBtn => '再診断';

  @override
  String get doviWizardStartCardBtn => 'カラーカードを再生';

  @override
  String get doviWizardResolvedRouteTitle => 'Dolby Vision P5 推奨ルート';

  @override
  String get doviWizardRouteTier3Media3 => 'Tier 3 · Android Media3 ハードウェア DV';

  @override
  String get doviWizardRouteTier2AndroidHdr10 =>
      'Tier 2 · Android libmpv HDR10 (Vulkan)';

  @override
  String get doviWizardRouteTier2DesktopHdr =>
      'Tier 2 · デスクトップ ネイティブ HDR10 / EDR';

  @override
  String get doviWizardRouteTier1LibmpvSdr => 'Tier 1 · libmpv SDR トーンマッピング';

  @override
  String get doviWizardManifestSectionTitle => '内蔵 libmpv / libdovi ビルド機能';

  @override
  String get doviWizardManifestPresentLabel => '機能マニフェスト (v2)';

  @override
  String get doviWizardPlHaveDoviLabel => 'libplacebo PL_HAVE_DOVI';

  @override
  String get doviWizardPlHaveLibdoviLabel => 'libplacebo PL_HAVE_LIBDOVI';

  @override
  String get doviWizardLibdoviVersionLabel => 'libdovi バージョン';

  @override
  String doviWizardRpuSymbolsLabel(int present, int total) {
    return 'RPU シンボル ($present/$total)';
  }

  @override
  String get doviWizardPlatformSectionTitle => 'ディスプレイ・デコーダー機能';

  @override
  String get doviWizardAndroidDisplayDvLabel => 'ディスプレイ Dolby Vision';

  @override
  String get doviWizardAndroidDisplayHdr10Label => 'ディスプレイ HDR10 / HDR10+';

  @override
  String get doviWizardAndroidHwDvP5Label => 'MediaCodec HW DV Profile 5';

  @override
  String get doviWizardMaxLuminanceLabel => '最大輝度';

  @override
  String get doviWizardDesktopBackendLabel => 'デスクトップ HDR バックエンド';

  @override
  String get doviWizardDesktopRenderModeLabel => 'レンダリングモード';

  @override
  String get doviWizardDesktopHdrSupportedLabel => 'ディスプレイ HDR 対応';

  @override
  String get doviWizardDesktopHdrActiveLabel => 'OS HDR / EDR 有効';

  @override
  String get doviWizardDesktopAcmLabel => 'Windows ACM 有効';

  @override
  String get doviWizardDesktopSdrWhiteLabel => 'SDR ホワイトレベル';

  @override
  String get doviWizardStatusYes => '対応';

  @override
  String get doviWizardStatusNo => 'なし';

  @override
  String get doviWizardStatusUnavailable => '利用不可';

  @override
  String doviWizardNitsValue(int nits) {
    return '$nits nits';
  }

  @override
  String get doviWizardTierOverrideLabel => 'テストルート';

  @override
  String get doviWizardTierAuto => '自動';

  @override
  String get doviWizardTierMedia3 => 'Tier 3 Media3';

  @override
  String get doviWizardTierAndroidHdr10 => 'Tier 2 HDR10';

  @override
  String get doviWizardTierDesktopHdr => 'デスクトップ HDR';

  @override
  String get doviWizardTierLibmpvSdr => 'Tier 1 libmpv';

  @override
  String get doviWizardUnderlayActiveHint =>
      'ネイティブハードウェアサーフェスが有効です。上の映像と下の基準色見本を比較してください。';

  @override
  String get doviWizardPlaybackStarting =>
      'Dolby Vision Profile 5 カラーカードを起動しています…';

  @override
  String doviWizardPlaybackError(String error) {
    return '再生に失敗しました：$error';
  }

  @override
  String get doviWizardSwatchesTitle => '基準カラー見本（3×2）';

  @override
  String get doviWizardSwatchesSubtitle =>
      '上の映像と下の 6 色を比較します。IPTPQc2 が未変換の場合、赤が紫、青が緑、肌色が青紫に偏ります。';

  @override
  String get doviWizardSwatchDiffuseWhite => '拡散白';

  @override
  String get doviWizardSwatchNeutralGray => '18% ニュートラルグレー';

  @override
  String get doviWizardSwatchCinemaRed => 'シネマレッド';

  @override
  String get doviWizardSwatchEmeraldGreen => 'エメラルドグリーン';

  @override
  String get doviWizardSwatchCobaltBlue => 'コバルトブルー';

  @override
  String get doviWizardSwatchWarmSkin => 'ウォームスキン';

  @override
  String doviWizardUnreshapedCue(String hex) {
    return '未変換時：$hex';
  }

  @override
  String get doviWizardTelemetryTitle => 'リアルタイム計測';

  @override
  String get doviWizardBadgeContainerP5 => 'DV P5 コンテナ検出';

  @override
  String get doviWizardBadgeRpuActive => 'RPU 再構成有効';

  @override
  String get doviWizardBadgeRpuInactive => 'RPU 未適用';

  @override
  String get doviWizardBadgeShaderFallback => '静的シェーダー';

  @override
  String get doviWizardMetricVo => '映像出力 (VO)';

  @override
  String get doviWizardMetricHwdec => 'デコーダー';

  @override
  String get doviWizardMetricMatrix => 'カラーマトリクス';

  @override
  String get doviWizardMetricTransfer => '色域 / 伝達特性';

  @override
  String get doviWizardMetricOutTransfer => '出力ガンマ';

  @override
  String get doviWizardMetricSigPeak => '信号ピーク';

  @override
  String get doviWizardMetricPixFmt => 'ピクセル形式';

  @override
  String get doviWizardMetricFrames => 'フレーム / ドロップ';

  @override
  String get doviWizardVisualCheckPrompt => 'カラーカードの色は正しく表示されていますか？';

  @override
  String get doviWizardConfirmAccurate => '正確';

  @override
  String get doviWizardConfirmColorCast => '紫 / 緑かぶり';

  @override
  String get doviWizardConfirmBlackScreen => '黒画面';

  @override
  String get doviWizardVerdictTier3Title => 'Tier 3 ネイティブ Dolby Vision 検証済み';

  @override
  String get doviWizardVerdictTier3Desc =>
      'Android Media3 ハードウェア Dolby Vision デコーダーと対応ディスプレイで Profile 5 + RPU を正確に表示しました。';

  @override
  String get doviWizardVerdictTier2Title => 'Tier 2 HDR10 RPU 再構成を検証済み';

  @override
  String get doviWizardVerdictTier2Desc =>
      'libmpv + libplacebo が Dolby Vision Profile 5 + RPU をネイティブ 10-bit PQ HDR10 / EDR 出力へ正確に再構成しました。';

  @override
  String get doviWizardVerdictTier1Title => 'Tier 1 SDR RPU 再構成を検証済み';

  @override
  String get doviWizardVerdictTier1Desc =>
      'libmpv + libplacebo が Dolby Vision Profile 5 + RPU を再構成し、SDR 画面向けに正確にトーンマッピングしました。';

  @override
  String get doviWizardVerdictShaderTitle => '実験的静的シェーダーが有効';

  @override
  String get doviWizardVerdictShaderDesc =>
      'vo=gpu 上で Fira の静的 IPT-PQ-c2 GLSL シェーダーにより色変換しています（フレーム単位の動的 RPU 非適用）。対応端末では gpu-next を推奨します。';

  @override
  String get doviWizardVerdictCastTitle => '色かぶり検出（IPTPQc2 未変換）';

  @override
  String get doviWizardVerdictCastDesc =>
      '紫・マゼンタや緑への色偏りは、Dolby Vision Profile 5 の IPTPQc2 フレームが libplacebo または HW DV デコーダーで再構成されていないことを示します。';

  @override
  String get doviWizardVerdictBlackTitle => '黒画面を検出';

  @override
  String get doviWizardVerdictBlackDesc =>
      '選択されたネイティブサーフェスまたはレンダラーで映像フレームが表示されませんでした。libmpv テクスチャまたはソフトウェアデコードへ切り替えて再テストしてください。';

  @override
  String get doviWizardVerdictUnverifiedTitle => 'パイプライン設定不備または未検証';

  @override
  String get doviWizardVerdictUnverifiedDesc =>
      'リアルタイム計測で Dolby Vision Profile 5 解析と RPU 再構成の両方を確認できませんでした。推奨アクションを適用して再テストしてください。';

  @override
  String get doviWizardQuickActionsTitle => '推奨クイックアクション';

  @override
  String get doviWizardActionBackendAuto => '再生エンジンを自動に設定';

  @override
  String get doviWizardActionBackendLibmpv => '再生エンジンを libmpv に切替';

  @override
  String get doviWizardActionAndroidGpuNext => 'Android gpu-next (Vulkan) を使用';

  @override
  String get doviWizardActionHwdecSoftware => 'ソフトウェアデコード (CPU) に切替';

  @override
  String get doviWizardActionEnableShader => '実験的 P5 静的シェーダーを有効化';

  @override
  String get doviWizardActionDisableShader => '実験的 P5 静的シェーダーを無効化';

  @override
  String get doviWizardActionEnableWinHdr => 'Windows システム HDR 自動有効化をオン';

  @override
  String get doviWizardActionRetest => 'カラーカードを再テスト';

  @override
  String doviWizardActionAppliedSnack(String action) {
    return '設定を更新しました：$action';
  }

  @override
  String get doviWizardReportTitle => 'プライバシー保護診断レポート';

  @override
  String get doviWizardReportPrivacyNote =>
      'スキーマ fira.dovi-p5-self-check.v1 — 機能フラグと計測値のみを含み、ホスト名・パス・認証情報は含みません。';

  @override
  String get doviWizardCopyReportBtn => 'JSON レポートをコピー';

  @override
  String get doviWizardReportCopiedSnack => '診断 JSON をクリップボードにコピーしました';

  @override
  String get doviWizardDoneBtn => '完了';

  @override
  String get doviWizardFullscreenPreviewBtn => '全画面プレビュー';

  @override
  String get doviWizardExitFullscreenBtn => 'プレビューを閉じる';
}
