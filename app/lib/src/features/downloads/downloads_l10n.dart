// 4-locale localization helper (`en` / `zh-Hans` / `zh-Hant` / `ja`) for
// Offline Downloads Queue UX, shared Web Video Sniffer, and Optional `yt-download` Plugin.

import 'package:material_ui/material_ui.dart';

import '../../shared/locale_text.dart';

/// Localized UI strings for the reusable [WebSnifferWorkspace] and its tray/banners.
@immutable
class WebSnifferStrings {
  const WebSnifferStrings({
    required this.urlHint,
    required this.goSniff,
    required this.goCompact,
    required this.sniffing,
    required this.detectedCount,
    required this.noMediaYet,
    required this.playOnline,
    required this.saveOffline,
    required this.queuedToast,
    required this.bookmarksTitle,
    required this.historyTitle,
    required this.cookieTitle,
    required this.cookieHint,
    required this.adBlock,
    required this.desktopUa,
    required this.mobileUa,
    required this.clearStreams,
    required this.currentPageOnly,
    required this.allPages,
    required this.shortFiltered,
    required this.probingSize,
    required this.retry,
    required this.cfInlineHint,
    required this.cfVerifiedSyncedSnack,
    required this.cfOpenBrowserBtn,
    required this.copyUrlTooltip,
    required this.pasteTooltip,
    required this.backTooltip,
    required this.reloadTooltip,
  });

  final String urlHint;
  final String goSniff;
  final String goCompact;
  final String sniffing;
  final String Function(int count) detectedCount;
  final String noMediaYet;
  final String playOnline;
  final String saveOffline;
  final String queuedToast;
  final String bookmarksTitle;
  final String historyTitle;
  final String cookieTitle;
  final String cookieHint;
  final String adBlock;
  final String desktopUa;
  final String mobileUa;
  final String clearStreams;
  final String currentPageOnly;
  final String allPages;
  final String Function(int count) shortFiltered;
  final String probingSize;
  final String retry;
  final String cfInlineHint;
  final String cfVerifiedSyncedSnack;
  final String cfOpenBrowserBtn;
  final String copyUrlTooltip;
  final String pasteTooltip;
  final String backTooltip;
  final String reloadTooltip;

  factory WebSnifferStrings.general(BuildContext context) {
    final l = DownloadsL10n.of(context);
    return WebSnifferStrings(
      urlHint: l.snifferUrlHint,
      goSniff: l.snifferGoBtn,
      goCompact: l.snifferGoCompact,
      sniffing: l.snifferSniffing,
      detectedCount: l.snifferDetectedCount,
      noMediaYet: l.snifferNoMediaYet,
      playOnline: l.snifferPlayOnline,
      saveOffline: l.snifferSaveOffline,
      queuedToast: l.snifferQueuedToast,
      bookmarksTitle: l.snifferBookmarksTitle,
      historyTitle: l.snifferHistoryTitle,
      cookieTitle: l.snifferCookieTitle,
      cookieHint: l.snifferCookieHint,
      adBlock: l.snifferAdBlock,
      desktopUa: l.snifferDesktopUa,
      mobileUa: l.snifferMobileUa,
      clearStreams: l.snifferClearStreams,
      currentPageOnly: l.snifferCurrentPageOnly,
      allPages: l.snifferAllPages,
      shortFiltered: l.snifferShortFiltered,
      probingSize: l.snifferProbingSize,
      retry: l.retry,
      cfInlineHint: l.cfInlineHint,
      cfVerifiedSyncedSnack: l.cfVerifiedSyncedSnack,
      cfOpenBrowserBtn: l.cfOpenBrowserBtn,
      copyUrlTooltip: l.copyUrl,
      pasteTooltip: l.paste,
      backTooltip: l.back,
      reloadTooltip: l.reload,
    );
  }
}

/// 4-locale strings for Offline Downloads, Web Sniffer, and `yt-download` (`yt-dlp`).
class DownloadsL10n {
  const DownloadsL10n._(this._locale);

  factory DownloadsL10n.of(BuildContext context) =>
      DownloadsL10n._(Localizations.maybeLocaleOf(context));

  factory DownloadsL10n.fromLocale(Locale? locale) => DownloadsL10n._(locale);

  final Locale? _locale;

  String _pick({
    required String en,
    required String zhHans,
    required String zhHant,
    required String ja,
  }) => FiraLocaleText.resolve(
    _locale,
    en: en,
    zhHans: zhHans,
    zhHant: zhHant,
    ja: ja,
  );

  // Common actions
  String get retry => _pick(en: 'Retry', zhHans: '重试', zhHant: '重試', ja: '再試行');
  String get cancel => _pick(en: 'Cancel', zhHans: '取消', zhHant: '取消', ja: 'キャンセル');
  String get close => _pick(en: 'Close', zhHans: '关闭', zhHant: '關閉', ja: '閉じる');
  String get save => _pick(en: 'Save', zhHans: '保存', zhHant: '儲存', ja: '保存');
  String get delete => _pick(en: 'Delete', zhHans: '删除', zhHant: '刪除', ja: '削除');
  String get paste => _pick(en: 'Paste', zhHans: '粘贴', zhHant: '貼上', ja: '貼り付け');
  String get copyUrl => _pick(en: 'Copy URL', zhHans: '复制链接', zhHant: '複製連結', ja: 'URL をコピー');
  String get back => _pick(en: 'Back', zhHans: '后退', zhHant: '返回', ja: '戻る');
  String get reload => _pick(en: 'Reload', zhHans: '刷新', zhHant: '重新整理', ja: '再読み込み');
  String get clear => _pick(en: 'Clear', zhHans: '清空', zhHant: '清空', ja: 'クリア');

  // Offline Downloads tabs
  String get tabQueue => _pick(
    en: 'Downloads',
    zhHans: '下载队列',
    zhHant: '下載佇列',
    ja: 'ダウンロード',
  );
  String get tabWebSniffer => _pick(
    en: 'Web Sniffer',
    zhHans: '网页嗅探',
    zhHant: '網頁嗅探',
    ja: 'ウェブ検出',
  );
  String get tabYtDownload => _pick(
    en: 'yt-download',
    zhHans: 'yt-download',
    zhHant: 'yt-download',
    ja: 'yt-download',
  );

  // Queue UX upgrades (Lekis #5 item 4)
  String get searchDownloadsHint => _pick(
    en: 'Search downloads…',
    zhHans: '搜索离线下载…',
    zhHant: '搜尋離線下載…',
    ja: 'ダウンロードを検索…',
  );
  String get sortTooltip => _pick(
    en: 'Sort downloads',
    zhHans: '排序方式',
    zhHant: '排序方式',
    ja: '並び替え',
  );
  String get sortDefault => _pick(
    en: 'Default',
    zhHans: '默认排序',
    zhHant: '預設排序',
    ja: 'デフォルト',
  );
  String get sortTitle => _pick(
    en: 'Title (A–Z)',
    zhHans: '按标题排序',
    zhHant: '按標題排序',
    ja: 'タイトル順',
  );
  String get sortNewest => _pick(
    en: 'Newest first',
    zhHans: '按最新排序',
    zhHant: '按最新排序',
    ja: '新しい順',
  );
  String get sortLargest => _pick(
    en: 'Largest first',
    zhHans: '按体积排序',
    zhHant: '按大小排序',
    ja: '大きい順',
  );
  String get filterFailed => _pick(
    en: 'Failed',
    zhHans: '失败',
    zhHant: '失敗',
    ja: '失敗',
  );
  String get noMatchingDownloads => _pick(
    en: 'No downloads match your current search or filter.',
    zhHans: '没有符合当前搜索或筛选条件的离线下载。',
    zhHant: '沒有符合目前搜尋或篩選條件的離線下載。',
    ja: '検索またはフィルター条件に一致する項目がありません。',
  );
  String get confirmDeleteTitle => _pick(
    en: 'Delete offline file?',
    zhHans: '删除离线缓存文件？',
    zhHant: '刪除離線快取檔案？',
    ja: 'オフラインファイルを削除しますか？',
  );
  String confirmDeleteBody(String title) => _pick(
    en: 'Remove "$title" and delete its downloaded local file from disk?',
    zhHans: '将移除「$title」并删除已下载到本地的媒体文件，此操作不可撤销。',
    zhHant: '將移除「$title」並刪除已下載至本機的媒體檔案，此操作無法復原。',
    ja: '「$title」とダウンロード済みのローカルファイルを削除しますか？',
  );
  String get actionCopyPath => _pick(
    en: 'Copy file path',
    zhHans: '复制文件路径',
    zhHant: '複製檔案路徑',
    ja: 'ファイルパスをコピー',
  );
  String get actionShowInFolder => _pick(
    en: 'Show in folder',
    zhHans: '在文件夹中显示',
    zhHant: '在資料夾中顯示',
    ja: 'フォルダで表示',
  );
  String get actionOpenDefaultApp => _pick(
    en: 'Open with default app',
    zhHans: '使用系统默认应用打开',
    zhHant: '使用系統預設應用開啟',
    ja: '既定のアプリで開く',
  );
  String get pathCopiedSnack => _pick(
    en: 'File path copied to clipboard',
    zhHans: '已复制文件路径到剪贴板',
    zhHant: '已複製檔案路徑至剪貼簿',
    ja: 'ファイルパスをコピーしました',
  );
  String get couldNotRevealSnack => _pick(
    en: 'Could not reveal file in system file manager',
    zhHans: '无法在系统文件管理器中定位该文件',
    zhHant: '無法在系統檔案管理員中定位該檔案',
    ja: 'ファイルマネージャーで開けませんでした',
  );
  String get couldNotOpenFileSnack => _pick(
    en: 'Could not open file with default app',
    zhHans: '无法使用系统默认应用打开该文件',
    zhHant: '無法使用系統預設應用開啟該檔案',
    ja: '既定のアプリでファイルを開けませんでした',
  );
  String get badgeLibrary => _pick(
    en: 'Library',
    zhHans: '片库',
    zhHant: '片庫',
    ja: 'ライブラリ',
  );
  String get badgeWeb => _pick(
    en: 'Web',
    zhHans: '网页',
    zhHant: '網頁',
    ja: 'ウェブ',
  );
  String get badgeYtDlp => _pick(
    en: 'yt-dlp',
    zhHans: 'yt-dlp',
    zhHant: 'yt-dlp',
    ja: 'yt-dlp',
  );
  String webAndYtUsageSummary(String bytesLabel, int count) => _pick(
    en: 'Web & yt-dlp offline: $bytesLabel ($count completed)',
    zhHans: '网页与 yt-dlp 离线缓存：$bytesLabel（$count 个已完成）',
    zhHant: '網頁與 yt-dlp 離線快取：$bytesLabel（$count 個已完成）',
    ja: 'Web・yt-dlp オフライン保存: $bytesLabel（完了 $count 件）',
  );

  // Shared Web Video Sniffer strings
  String get snifferUrlHint => _pick(
    en: 'Enter or paste any webpage or video URL to sniff & save',
    zhHans: '输入或粘贴任意网页 / 视频链接，自动嗅探可下载视频流',
    zhHant: '輸入或貼上任意網頁 / 影片連結，自動嗅探可下載視訊串流',
    ja: 'Webページまたは動画URLを入力してストリームを検出・保存',
  );
  String get snifferGoBtn => _pick(
    en: 'Open & Sniff',
    zhHans: '打开并嗅探',
    zhHant: '開啟並嗅探',
    ja: '開いて検出',
  );
  String get snifferGoCompact => _pick(
    en: 'Sniff',
    zhHans: '嗅探',
    zhHant: '嗅探',
    ja: '検出',
  );
  String get snifferSniffing => _pick(
    en: 'Sniffing media streams…',
    zhHans: '正在嗅探页面视频流…',
    zhHant: '正在嗅探頁面視訊串流…',
    ja: 'メディアストリームを検出中…',
  );
  String snifferDetectedCount(int count) => _pick(
    en: '$count stream(s) detected',
    zhHans: '已嗅探到 $count 个视频流',
    zhHant: '已嗅探到 $count 個視訊串流',
    ja: '$count 件のストリームを検出',
  );
  String get snifferNoMediaYet => _pick(
    en: 'Open any webpage above — detected HLS (m3u8), MP4, WebM, and DASH streams appear below for 1-tap playback or offline download.',
    zhHans: '在上方打开任意网页，嗅探到的 HLS (m3u8) / MP4 / WebM / DASH 视频流会自动列出，支持一键在线播放或离线下载。',
    zhHant: '在上方開啟任意網頁，嗅探到的 HLS (m3u8) / MP4 / WebM / DASH 視訊串流會自動列出，支援一鍵線上播放或離線下載。',
    ja: '上のアドレスバーからページを開くと、検出された HLS (m3u8) / MP4 / WebM / DASH ストリームが下に表示され、再生やオフライン保存が可能です。',
  );
  String get snifferPlayOnline => _pick(
    en: 'Play',
    zhHans: '在线播放',
    zhHant: '線上播放',
    ja: '再生',
  );
  String get snifferSaveOffline => _pick(
    en: 'Download',
    zhHans: '离线下载',
    zhHant: '離線下載',
    ja: '保存',
  );
  String get snifferQueuedToast => _pick(
    en: 'Added to Offline Downloads queue',
    zhHans: '已加入离线下载队列',
    zhHant: '已加入離線下載佇列',
    ja: 'オフラインダウンロードキューに追加しました',
  );
  String get snifferBookmarksTitle => _pick(
    en: 'Saved Pages',
    zhHans: '常用书签',
    zhHant: '常用書籤',
    ja: 'ブックマーク',
  );
  String get snifferHistoryTitle => _pick(
    en: 'Recent Pages',
    zhHans: '最近嗅探',
    zhHant: '最近嗅探',
    ja: '最近のページ',
  );
  String get snifferCookieTitle => _pick(
    en: 'Session Cookie (Optional)',
    zhHans: '会话 Cookie（可选，用于需登录站点）',
    zhHant: '工作階段 Cookie（選填，用於需登入站點）',
    ja: 'セッション Cookie（任意・ログイン必須サイト用）',
  );
  String get snifferCookieHint => _pick(
    en: 'Kept in memory only for this session; never written to disk.',
    zhHans: '仅保留在当前内存会话中，退出即销毁，不会落盘。',
    zhHant: '僅保留於目前記憶體工作階段中，離開即銷毀，不會寫入磁碟。',
    ja: '現在のメモリセッション内のみ保持され、ディスクには保存されません。',
  );
  String get snifferAdBlock => _pick(
    en: 'AdBlock',
    zhHans: '去广告',
    zhHant: '去廣告',
    ja: '広告ブロック',
  );
  String get snifferDesktopUa => _pick(
    en: 'Desktop UA',
    zhHans: '桌面 UA',
    zhHant: '桌面 UA',
    ja: 'PC版 UA',
  );
  String get snifferMobileUa => _pick(
    en: 'Mobile UA',
    zhHans: '移动 UA',
    zhHant: '行動 UA',
    ja: 'モバイル UA',
  );
  String get snifferClearStreams => _pick(
    en: 'Clear',
    zhHans: '清空',
    zhHant: '清空',
    ja: 'クリア',
  );
  String get snifferCurrentPageOnly => _pick(
    en: 'Current page',
    zhHans: '仅当前页',
    zhHant: '僅目前頁面',
    ja: '現在のページ',
  );
  String get snifferAllPages => _pick(
    en: 'All pages',
    zhHans: '全部页面',
    zhHant: '全部頁面',
    ja: '全ページ',
  );
  String snifferShortFiltered(int count) => _pick(
    en: '$count short (<10s) hidden',
    zhHans: '已过滤 $count 条 <10s 短片段',
    zhHant: '已過濾 $count 條 <10s 短片段',
    ja: '10秒未満 $count 件除外',
  );
  String get snifferProbingSize => _pick(
    en: 'Checking…',
    zhHans: '检测中…',
    zhHant: '偵測中…',
    ja: '確認中…',
  );

  // Cloudflare user-interactive verification (zero bypass)
  String get cfSheetTitle => _pick(
    en: 'Human Verification · Built-in Browser',
    zhHans: '人机验证 · 内置浏览器',
    zhHant: '人機驗證 · 內建瀏覽器',
    ja: '人間認証 · 内蔵ブラウザ',
  );
  String get cfSheetGuidance => _pick(
    en: 'The remote site requires manual verification. Complete the check below, then tap "Done, Retry" to sync cookies and retry.',
    zhHans: '目标网站需要手动人机验证。请在下方内置浏览器中完成验证，页面正常加载后点击「已完成验证，继续」。',
    zhHant: '目標網站需要手動人機驗證。請在下方內建瀏覽器中完成驗證，頁面正常載入後點擊「已完成驗證，繼續」。',
    ja: '接続先サイトで手動認証が必要です。下の内蔵ブラウザで完了後、「認証完了・再試行」を押してください。',
  );
  String get cfDoneRetryBtn => _pick(
    en: 'Done, Retry',
    zhHans: '已完成验证，继续',
    zhHant: '已完成驗證，繼續',
    ja: '認証完了・再試行',
  );
  String get cfOpenBrowserBtn => _pick(
    en: 'Open Built-in Browser',
    zhHans: '内置浏览器验证',
    zhHant: '內建瀏覽器驗證',
    ja: '内蔵ブラウザで認証',
  );
  String get cfInlineHint => _pick(
    en: 'Human verification detected on this site. Complete verification in the browser below, then tap Retry.',
    zhHans: '检测到该站点需要人机验证，请在下方浏览器中手动完成后点击重试。',
    zhHant: '偵測到該站點需要人機驗證，請在下方瀏覽器中手動完成後點擊重試。',
    ja: '人間認証が検出されました。下のブラウザで完了後に再試行してください。',
  );
  String get cfVerifiedSyncedSnack => _pick(
    en: 'Verification session synced — retrying…',
    zhHans: '已同步验证会话，正在重试…',
    zhHant: '已同步驗證工作階段，正在重試…',
    ja: '認証セッションを同期しました。再試行中…',
  );
  String get cfFallbackTitle => _pick(
    en: 'Embedded WebView Unavailable',
    zhHans: '当前平台暂不支持嵌入式 WebView',
    zhHant: '目前平台暫不支援嵌入式 WebView',
    ja: '内蔵 WebView はこのプラットフォームで利用できません',
  );
  String get cfFallbackBody => _pick(
    en: 'Open the URL in your system browser to verify, then optionally paste the resulting Cookie below.',
    zhHans: '请在系统浏览器打开链接完成验证，如需携带会话 Cookie 可粘贴至下方。',
    zhHant: '請在系統瀏覽器開啟連結完成驗證，如需攜帶工作階段 Cookie 可貼上至下方。',
    ja: '外部ブラウザで認証を完了し、必要に応じて Cookie を下に貼り付けてください。',
  );
  String get cfManualCookieHint => _pick(
    en: 'Optional: paste verified Cookie (e.g. cf_clearance=...)',
    zhHans: '可选：粘贴验证后的 Cookie（如 cf_clearance=...）',
    zhHant: '選填：貼上驗證後的 Cookie（如 cf_clearance=...）',
    ja: '任意：認証後の Cookie（例: cf_clearance=...）',
  );

  // Official yt-download (yt-dlp) plugin copy
  String get ytPluginTitle => _pick(
    en: 'yt-download (yt-dlp Downloader)',
    zhHans: 'yt-download 视频下载插件（yt-dlp）',
    zhHant: 'yt-download 影片下載外掛（yt-dlp）',
    ja: 'yt-download 動画ダウンローダー (yt-dlp)',
  );
  String get ytPluginDesc => _pick(
    en: 'Optional built-in yt-dlp downloader integrated into Offline Downloads: inspect formats, pick quality/audio/subtitles, and track live download progress (Desktop binary; Web Sniffer fallback on mobile).',
    zhHans: '可选内置 yt-dlp 下载插件，无缝集成至「离线下载」：解析视频格式、自选清晰度/纯音频/字幕与实时进度控制（桌面端支持本地或一键安装官方 yt-dlp，移动端自动引导使用网页嗅探）。',
    zhHant: '可選內建 yt-dlp 下載外掛，無縫整合至「離線下載」：解析影片格式、自選畫質/純音訊/字幕與即時進度控制（桌面端支援本機或一鍵安裝官方 yt-dlp，行動端自動引導使用網頁嗅探）。',
    ja: 'オフラインダウンロードに統合される任意 yt-dlp プラグイン。画質・音声のみ・字幕選択とリアルタイム進捗に対応（デスクトップ向け・モバイルはウェブ検出へ案内）。',
  );
  String get ytOpenInDownloadsBtn => _pick(
    en: 'Open in Downloads',
    zhHans: '在离线下载中使用',
    zhHant: '在離線下載中使用',
    ja: 'ダウンロードで開く',
  );
  String get ytConfigureBtn => _pick(
    en: 'Configure & Check',
    zhHans: '配置与检测',
    zhHant: '設定與檢測',
    ja: '設定と確認',
  );
  String get ytConfigSheetTitle => _pick(
    en: 'yt-download (yt-dlp) Settings',
    zhHans: 'yt-download（yt-dlp）插件设置',
    zhHant: 'yt-download（yt-dlp）外掛設定',
    ja: 'yt-download (yt-dlp) 設定',
  );
  String get ytUrlHint => _pick(
    en: 'Paste a video URL (YouTube, Bilibili, Vimeo, etc.)',
    zhHans: '粘贴视频页面链接（支持 yt-dlp 兼容站点）',
    zhHant: '貼上影片頁面連結（支援 yt-dlp 相容站點）',
    ja: '動画ページの URL を貼り付け（yt-dlp 対応サイト）',
  );
  String get ytProbeBtn => _pick(
    en: 'Inspect Formats',
    zhHans: '解析格式',
    zhHant: '解析格式',
    ja: '形式を取得',
  );
  String get ytProbing => _pick(
    en: 'Fetching video metadata & formats…',
    zhHans: '正在解析视频信息与可选格式…',
    zhHant: '正在解析影片資訊與可選格式…',
    ja: '動画情報と形式を取得中…',
  );
  String get ytDownloadBtn => _pick(
    en: 'Download Offline',
    zhHans: '加入离线下载',
    zhHant: '加入離線下載',
    ja: 'オフライン保存',
  );
  String get ytQuickPresets => _pick(
    en: 'Quality Presets',
    zhHans: '推荐清晰度',
    zhHant: '推薦畫質',
    ja: '画質プリセット',
  );
  String get ytAllFormats => _pick(
    en: 'All Available Formats',
    zhHans: '全部可用格式',
    zhHant: '全部可用格式',
    ja: 'すべての形式',
  );
  String get ytSubtitlesHeader => _pick(
    en: 'Subtitles',
    zhHans: '字幕选项',
    zhHant: '字幕選項',
    ja: '字幕オプション',
  );
  String get ytEmbedSubtitles => _pick(
    en: 'Embed subtitles into video',
    zhHans: '将字幕封装进视频文件',
    zhHant: '將字幕封裝進影片檔案',
    ja: '動画に字幕を埋め込む',
  );
  String get ytAudioOnlyTag => _pick(
    en: 'Audio only',
    zhHans: '仅音频',
    zhHant: '僅音訊',
    ja: '音声のみ',
  );
  String get ytNeedsFfmpegWarn => _pick(
    en: 'ffmpeg not detected — separate video+audio streams require ffmpeg to merge. Muxed MP4 formats work without ffmpeg.',
    zhHans: '未检测到 ffmpeg：音视频分离的高清流需要 ffmpeg 合并；未安装时建议优先选择已封装的单文件 MP4 格式。',
    zhHant: '未偵測到 ffmpeg：影音分離的高畫質串流需要 ffmpeg 合併；未安裝時建議優先選擇單檔 MP4 格式。',
    ja: 'ffmpeg が未検出のため、映像+音声分離ストリームの結合には ffmpeg が必要です。単一 MP4 形式はそのまま保存できます。',
  );
  String get ytInstallBinaryBtn => _pick(
    en: 'Install Official yt-dlp',
    zhHans: '一键安装官方 yt-dlp',
    zhHant: '一鍵安裝官方 yt-dlp',
    ja: '公式 yt-dlp を導入',
  );
  String get ytUpdateBinaryBtn => _pick(
    en: 'Update Managed yt-dlp',
    zhHans: '更新托管 yt-dlp',
    zhHant: '更新託管 yt-dlp',
    ja: '管理版 yt-dlp を更新',
  );
  String get ytInstallingBinary => _pick(
    en: 'Downloading & verifying SHA-256…',
    zhHans: '正在下载并校验 SHA-256…',
    zhHant: '正在下載並校驗 SHA-256…',
    ja: 'ダウンロードと SHA-256 検証中…',
  );
  String get ytBinaryMissingTitle => _pick(
    en: 'yt-dlp binary not found',
    zhHans: '尚未检测到 yt-dlp 可执行文件',
    zhHant: '尚未偵測到 yt-dlp 執行檔',
    ja: 'yt-dlp 実行ファイルが見つかりません',
  );
  String get ytBinaryMissingDesc => _pick(
    en: 'Install the official SHA-256 verified binary into FirePlayer\'s tools folder, add yt-dlp to system PATH, or configure a custom executable path.',
    zhHans: '点击下方按钮自动下载经 SHA-256 校验的官方 yt-dlp，或在设置中指定本机 yt-dlp 路径 / 加入系统 PATH。',
    zhHant: '點擊下方按鈕自動下載經 SHA-256 校驗的官方 yt-dlp，或在設定中指定本機 yt-dlp 路徑 / 加入系統 PATH。',
    ja: '公式の SHA-256 検証済み yt-dlp を自動導入するか、システム PATH またはカスタムパスを設定してください。',
  );
  String get ytMobileFallbackTitle => _pick(
    en: 'Desktop Binary Execution Restricted on Mobile',
    zhHans: '移动端受系统沙箱限制，无法运行本地 yt-dlp 程序',
    zhHant: '行動端受系統沙盒限制，無法執行本機 yt-dlp 程式',
    ja: 'モバイル環境ではローカル yt-dlp 実行が制限されています',
  );
  String get ytMobileFallbackDesc => _pick(
    en: 'Android and iOS sandboxes restrict executing external yt-dlp binaries. Use FirePlayer\'s built-in Web Sniffer instead to detect and save HLS/MP4 streams directly.',
    zhHans: 'Android / iOS 系统安全沙箱限制运行外部 yt-dlp 二进制文件。您可以使用内置「网页嗅探」直接解析并离线保存网页中的 HLS / MP4 视频流。',
    zhHant: 'Android / iOS 系統安全沙盒限制執行外部 yt-dlp 執行檔。您可以使用內建「網頁嗅探」直接解析並離線保存網頁中的 HLS / MP4 視訊串流。',
    ja: 'Android / iOS のサンドボックス制約により外部 yt-dlp バイナリは実行できません。代わりに内蔵の「ウェブ検出」で HLS / MP4 を直接保存できます。',
  );
  String get ytAppStoreRestrictedTitle => _pick(
    en: 'Unavailable in App Store Channel',
    zhHans: '应用商店合规渠道暂不提供 yt-download',
    zhHant: '應用程式商店合規通路暫不提供 yt-download',
    ja: 'アプリストア版では利用できません',
  );
  String get ytSwitchToWebSnifferBtn => _pick(
    en: 'Open in Web Sniffer',
    zhHans: '改用网页嗅探打开',
    zhHant: '改用網頁嗅探開啟',
    ja: 'ウェブ検出で開く',
  );
  String get ytStatusMerging => _pick(
    en: 'Merging…',
    zhHans: '合并封装中…',
    zhHant: '合併封裝中…',
    ja: '結合中…',
  );
  String get ytStatusProbing => _pick(
    en: 'Preparing…',
    zhHans: '解析中…',
    zhHant: '解析中…',
    ja: '準備中…',
  );
  String get ytConfigBinaryPathLabel => _pick(
    en: 'Custom yt-dlp binary path (optional)',
    zhHans: '自定义 yt-dlp 可执行文件路径（可选）',
    zhHant: '自訂 yt-dlp 執行檔路徑（選填）',
    ja: 'カスタム yt-dlp パス（任意）',
  );
  String get ytConfigFfmpegPathLabel => _pick(
    en: 'Custom ffmpeg path (optional)',
    zhHans: '自定义 ffmpeg 路径（可选）',
    zhHant: '自訂 ffmpeg 路徑（選填）',
    ja: 'カスタム ffmpeg パス（任意）',
  );
  String get ytConfigDefaultFormatLabel => _pick(
    en: 'Default format preset',
    zhHans: '默认下载清晰度',
    zhHant: '預設下載畫質',
    ja: 'デフォルト画質プリセット',
  );
  String get ytConfigSubLangsLabel => _pick(
    en: 'Preferred subtitle languages',
    zhHans: '优先字幕语言（逗号分隔）',
    zhHant: '優先字幕語言（逗號分隔）',
    ja: '優先字幕言語（カンマ区切り）',
  );
  String get ytConfigCookiesBrowserLabel => _pick(
    en: 'Read cookies from browser (optional)',
    zhHans: '从本机浏览器读取 Cookie（可选）',
    zhHant: '從本機瀏覽器讀取 Cookie（選填）',
    ja: 'ブラウザから Cookie を読む（任意）',
  );
  String get ytConfigOutputDirLabel => _pick(
    en: 'Custom download folder (optional)',
    zhHans: '自定义下载保存目录（可选）',
    zhHant: '自訂下載儲存目錄（選填）',
    ja: 'カスタム保存フォルダ（任意）',
  );
  String get ytConfigSavedSnack => _pick(
    en: 'yt-download settings saved',
    zhHans: 'yt-download 设置已保存',
    zhHant: 'yt-download 設定已儲存',
    ja: 'yt-download 設定を保存しました',
  );
  String get ytQueuedSnack => _pick(
    en: 'Added to yt-download offline queue',
    zhHans: '已加入 yt-download 离线下载队列',
    zhHant: '已加入 yt-download 離線下載佇列',
    ja: 'yt-download オフラインキューに追加しました',
  );
  String get ytRecentTasksTitle => _pick(
    en: 'yt-download Queue',
    zhHans: 'yt-download 任务队列',
    zhHant: 'yt-download 任務佇列',
    ja: 'yt-download キュー',
  );
  String get ytSelectFileTooltip => _pick(
    en: 'Browse file',
    zhHans: '选择文件',
    zhHant: '選擇檔案',
    ja: 'ファイルを選択',
  );
  String get ytSelectFolderTooltip => _pick(
    en: 'Browse folder',
    zhHans: '选择文件夹',
    zhHant: '選擇資料夾',
    ja: 'フォルダを選択',
  );
}
