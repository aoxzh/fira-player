// 4-locale localization helper for Peach-Mitao NSFW Online Hub features.
// Supports English (en), Simplified Chinese (zh), Traditional Chinese (zh-Hant /
// zh-TW / zh-HK), and Japanese (ja) without `zh ?` / `isZh ?` ternaries.

import 'package:material_ui/material_ui.dart';

import 'nsfw_iwara_adapter.dart';
import 'nsfw_online_models.dart';

enum _NsfwLang { en, zhHans, zhHant, ja }

_NsfwLang _resolveLang(Locale locale) {
  switch (locale.languageCode) {
    case 'ja':
      return _NsfwLang.ja;
    case 'zh':
      if (locale.scriptCode == 'Hant' ||
          locale.countryCode == 'TW' ||
          locale.countryCode == 'HK' ||
          locale.countryCode == 'MO') {
        return _NsfwLang.zhHant;
      }
      return _NsfwLang.zhHans;
    default:
      return _NsfwLang.en;
  }
}

/// 4-locale strings for Peach-Mitao Online Hub surfaces.
class NsfwL10n {
  const NsfwL10n._(this._lang);

  factory NsfwL10n.of(BuildContext context) =>
      NsfwL10n._(_resolveLang(Localizations.localeOf(context)));

  factory NsfwL10n.fromLocale(Locale locale) => NsfwL10n._(_resolveLang(locale));

  final _NsfwLang _lang;

  String _pick({
    required String en,
    required String zh,
    required String zhHant,
    required String ja,
  }) => switch (_lang) {
    _NsfwLang.en => en,
    _NsfwLang.zhHans => zh,
    _NsfwLang.zhHant => zhHant,
    _NsfwLang.ja => ja,
  };

  // Sub-tabs
  String get tabDiscover => _pick(
    en: 'Discover',
    zh: '发现',
    zhHant: '探索',
    ja: '発見',
  );
  String get tabSearch => _pick(
    en: 'Search',
    zh: '搜索',
    zhHant: '搜尋',
    ja: '検索',
  );
  String get tabActorsTags => _pick(
    en: 'Actors & Tags',
    zh: '演员与标签',
    zhHant: '演員與標籤',
    ja: '出演・タグ',
  );
  String get tabLibrary => _pick(
    en: 'Library',
    zh: '收藏夹',
    zhHant: '片單庫',
    ja: 'ライブラリ',
  );
  String get tabSurfSave => _pick(
    en: 'Web Save',
    zh: '网页嗅探',
    zhHant: '網頁嗅探',
    ja: 'ウェブ保存',
  );

  // SurfSave zero-rule web browser & sniffer
  String get surfSaveUrlHint => _pick(
    en: 'Enter or paste any webpage or video URL (no rules needed)',
    zh: '输入或粘贴任意网页 / 视频链接（免写规则，自动嗅探）',
    zhHant: '輸入或貼上任意網頁 / 影片連結（免寫規則，自動嗅探）',
    ja: 'Webページまたは動画URLを入力・貼り付け（ルール不要）',
  );
  String get surfSaveGoSniff => _pick(
    en: 'Open & Sniff',
    zh: '打开并嗅探',
    zhHant: '開啟並嗅探',
    ja: '開いて検出',
  );
  String get surfSaveSniffing => _pick(
    en: 'Sniffing media streams…',
    zh: '正在嗅探页面视频流…',
    zhHant: '正在嗅探頁面視訊串流…',
    ja: 'メディアストリームを検出中…',
  );
  String surfSaveDetectedCount(int count) => _pick(
    en: '$count stream(s) detected',
    zh: '已嗅探到 $count 个视频源',
    zhHant: '已嗅探到 $count 個視訊源',
    ja: '$count 件の動画を検出',
  );
  String get surfSaveNoMediaYet => _pick(
    en: 'Open any webpage above — detected HLS / MP4 / DASH streams appear here for 1-tap playback or offline saving.',
    zh: '在上方打开任意网页，嗅探到的 HLS / MP4 / DASH 视频流会自动显示在此，支持一键在线播放或私密离线保存。',
    zhHant: '在上方開啟任意網頁，嗅探到的 HLS / MP4 / DASH 視訊串流會自動顯示於此，支援一鍵線上播放或私密離線保存。',
    ja: '上のアドレスバーから任意のページを開くと、検出された HLS / MP4 / DASH 動画がここに表示され、ワンタップで再生・保存できます。',
  );
  String get surfSavePlayOnline => _pick(
    en: 'Play',
    zh: '在线播放',
    zhHant: '線上播放',
    ja: '再生',
  );
  String get surfSaveSaveOffline => _pick(
    en: 'Save',
    zh: '保存视频',
    zhHant: '保存影片',
    ja: '保存',
  );
  String get surfSaveQueuedToast => _pick(
    en: 'Added to Private Offline Downloads (Library → Downloads)',
    zh: '已加入私密离线下载队列（收藏夹 → 下载）',
    zhHant: '已加入私密離線下載佇列（片單庫 → 下載）',
    ja: 'プライベート保存キューに追加しました（ライブラリ → ダウンロード）',
  );
  String get surfSaveBookmarksTitle => _pick(
    en: 'Private Bookmarks',
    zh: '私密书签',
    zhHant: '私密書籤',
    ja: 'プライベートブックマーク',
  );
  String get surfSaveHistoryTitle => _pick(
    en: 'Recent Pages',
    zh: '最近浏览',
    zhHant: '最近瀏覽',
    ja: '最近のページ',
  );
  String get surfSaveCookieTitle => _pick(
    en: 'Session Cookie (Optional)',
    zh: '会话 Cookie（可选，用于需登录站点）',
    zhHant: '工作階段 Cookie（選填，用於需登入站點）',
    ja: 'セッション Cookie（任意・ログイン必須サイト用）',
  );
  String get surfSaveCookieHint => _pick(
    en: 'Kept in memory only for this session; never saved to disk.',
    zh: '仅保存在当前内存会话中，退出后自动销毁，绝不落盘。',
    zhHant: '僅保存於目前記憶體工作階段中，離開後自動銷毀，絕不寫入磁碟。',
    ja: '現在のメモリセッションのみ保持され、ディスクには保存されません。',
  );
  String get surfSaveAdBlock => _pick(
    en: 'AdBlock',
    zh: '去广告',
    zhHant: '去廣告',
    ja: '広告ブロック',
  );
  String get surfSaveDesktopUa => _pick(
    en: 'Desktop UA',
    zh: '桌面 UA',
    zhHant: '桌面 UA',
    ja: 'PC版 UA',
  );
  String get surfSaveMobileUa => _pick(
    en: 'Mobile UA',
    zh: '移动 UA',
    zhHant: '行動 UA',
    ja: 'モバイル UA',
  );
  String get surfSaveClearStreams => _pick(
    en: 'Clear',
    zh: '清空列表',
    zhHant: '清空清單',
    ja: 'クリア',
  );
  String get surfSaveCurrentPageOnly => _pick(
    en: 'Current page',
    zh: '仅当前页',
    zhHant: '僅目前頁面',
    ja: '現在のページ',
  );
  String get surfSaveAllPages => _pick(
    en: 'All pages',
    zh: '全部页面',
    zhHant: '全部頁面',
    ja: '全ページ',
  );
  String surfSaveShortFiltered(int count) => _pick(
    en: '$count short (<10s) hidden',
    zh: '已过滤 $count 条 <10s 短视频',
    zhHant: '已過濾 $count 條 <10s 短片',
    ja: '10秒未満 $count 件除外',
  );
  String get surfSaveProbingSize => _pick(
    en: 'Checking…',
    zh: '检测中…',
    zhHant: '偵測中…',
    ja: '確認中…',
  );

  // Source management
  String get manageSources => _pick(
    en: 'Sources',
    zh: '管理源',
    zhHant: '管理來源',
    ja: 'ソース管理',
  );
  String get manageSourcesSheetTitle => _pick(
    en: 'NSFW Online Sources',
    zh: 'NSFW 在线片源',
    zhHant: 'NSFW 線上片源',
    ja: 'NSFW オンラインソース',
  );
  String get addSource => _pick(
    en: 'Add Source',
    zh: '添加片源',
    zhHant: '新增片源',
    ja: 'ソースを追加',
  );
  String get editSource => _pick(
    en: 'Edit Source',
    zh: '编辑片源',
    zhHant: '編輯片源',
    ja: 'ソースを編集',
  );
  String get importJson => _pick(
    en: 'Import JSON',
    zh: '导入 JSON',
    zhHant: '匯入 JSON',
    ja: 'JSON をインポート',
  );
  String get importClipboard => _pick(
    en: 'Clipboard',
    zh: '剪贴板导入',
    zhHant: '剪貼簿匯入',
    ja: 'クリップボード',
  );
  String get exportRedacted => _pick(
    en: 'Export (Redacted)',
    zh: '导出（脱敏）',
    zhHant: '匯出（已脫敏）',
    ja: 'エクスポート（秘匿済）',
  );
  String get exportedRedactedSnack => _pick(
    en: 'Copied secret-redacted source JSON to clipboard',
    zh: '已复制脱敏后的片源 JSON 到剪贴板（不含密钥）',
    zhHant: '已複製脫敏後的片源 JSON 到剪貼簿（不含金鑰）',
    ja: '認証情報を除外したソース JSON をコピーしました',
  );
  String get testConnection => _pick(
    en: 'Test',
    zh: '测速连接',
    zhHant: '測試連線',
    ja: '接続テスト',
  );
  String get testing => _pick(
    en: 'Testing...',
    zh: '测试中…',
    zhHant: '測試中…',
    ja: 'テスト中…',
  );
  String get save => _pick(en: 'Save', zh: '保存', zhHant: '儲存', ja: '保存');
  String get cancel => _pick(en: 'Cancel', zh: '取消', zhHant: '取消', ja: 'キャンセル');
  String get close => _pick(en: 'Close', zh: '关闭', zhHant: '關閉', ja: '閉じる');
  String get delete => _pick(en: 'Delete', zh: '删除', zhHant: '刪除', ja: '削除');
  String get retry => _pick(en: 'Retry', zh: '重试', zhHant: '重試', ja: '再試行');
  String get clear => _pick(en: 'Clear', zh: '清空', zhHant: '清空', ja: 'クリア');
  String get allCategories =>
      _pick(en: 'All', zh: '全部', zhHant: '全部', ja: 'すべて');
  String get loadMore => _pick(
    en: 'Load More',
    zh: '加载更多',
    zhHant: '載入更多',
    ja: 'さらに読み込む',
  );
  String get noSourcesTitle => _pick(
    en: 'No NSFW Sources Configured',
    zh: '尚未配置在线片源',
    zhHant: '尚未設定線上片源',
    ja: 'ソースが未設定です',
  );
  String get noSourcesBody => _pick(
    en: 'Fira Player bundles zero adult websites. Add your own MacCMS v10 JSON API, self-hosted Peach server, custom JSON endpoint, or direct playlist feed.',
    zh: 'Fira Player 零内置任何成人站点。可添加自建 Peach 服务器、AppleCMS/MacCMS v10 JSON 接口、自定义 JSON 映射源或直链播放列表。',
    zhHant: 'Fira Player 零內建任何成人站點。可新增自建 Peach 伺服器、AppleCMS/MacCMS v10 JSON 介面、自訂 JSON 映射源或直鏈播放清單。',
    ja: 'Fira Player は成人向けサイトを同梱していません。MacCMS v10 JSON API、自前 Peach サーバー、カスタム JSON、または直接フィードを追加してください。',
  );
  String get sourcesDisclaimer => _pick(
    en: 'Explicit-call only: zero background traffic while locked. Tokens and cookies stay in local secrets and are always stripped on export or cross-host redirect.',
    zh: '仅在手动操作时发起请求，锁定时零后台联网。Token/Cookie 仅保存在本地隔离密钥文件中，导出与跨域跳转均自动剥离。',
    zhHant: '僅在手動操作時發起請求，鎖定時零背景聯網。Token/Cookie 僅保存在本機隔離金鑰檔中，匯出與跨網域跳轉均自動剝離。',
    ja: '手動操作時のみ通信し、ロック中は通信しません。トークンや Cookie はローカル秘匿ファイルに分離され、エクスポートや別ホスト転送時に自動除去されます。',
  );

  // Adapter names
  String adapterLabel(NsfwSourceAdapterType type) => switch (type) {
    NsfwSourceAdapterType.maccmsJson => _pick(
      en: 'MacCMS v10 JSON',
      zh: 'MacCMS v10 JSON',
      zhHant: 'MacCMS v10 JSON',
      ja: 'MacCMS v10 JSON',
    ),
    NsfwSourceAdapterType.peachServer => _pick(
      en: 'Peach Server',
      zh: 'Peach 自建服务',
      zhHant: 'Peach 自建服務',
      ja: 'Peach サーバー',
    ),
    NsfwSourceAdapterType.customJson => _pick(
      en: 'Custom JSON',
      zh: '自定义 JSON',
      zhHant: '自訂 JSON',
      ja: 'カスタム JSON',
    ),
    NsfwSourceAdapterType.directFeed => _pick(
      en: 'Direct Feed',
      zh: '直链订阅源',
      zhHant: '直鏈訂閱源',
      ja: '直接フィード',
    ),
    NsfwSourceAdapterType.iwaraApi => _pick(
      en: 'Iwara-Compatible API',
      zh: 'Iwara 兼容 API',
      zhHant: 'Iwara 相容 API',
      ja: 'Iwara 互換 API',
    ),
  };

  // Failure taxonomy
  String failureLabel(NsfwSourceFailureCode code) => switch (code) {
    NsfwSourceFailureCode.cloudflareChallenge => _pick(
      en: 'Cloudflare human verification required',
      zh: '目标网站需要 Cloudflare 人机验证',
      zhHant: '目標網站需要 Cloudflare 人機驗證',
      ja: 'Cloudflare 人間認証が必要です',
    ),
    NsfwSourceFailureCode.authRequired => _pick(
      en: 'Auth required (401/403)',
      zh: '需要鉴权或凭据已失效',
      zhHant: '需要驗證或憑證已失效',
      ja: '認証が必要です (401/403)',
    ),
    NsfwSourceFailureCode.rateLimited => _pick(
      en: 'Rate limited (429)',
      zh: '请求过于频繁（限流）',
      zhHant: '請求過於頻繁（限流）',
      ja: 'レート制限中 (429)',
    ),
    NsfwSourceFailureCode.geoRestricted => _pick(
      en: 'Region restricted (451)',
      zh: '地区访问受限',
      zhHant: '地區存取受限',
      ja: '地域制限 (451)',
    ),
    NsfwSourceFailureCode.notFound => _pick(
      en: 'Not found (404)',
      zh: '接口或资源不存在 (404)',
      zhHant: '介面或資源不存在 (404)',
      ja: '見つかりません (404)',
    ),
    NsfwSourceFailureCode.gone => _pick(
      en: 'Content removed (410)',
      zh: '内容已下架 (410)',
      zhHant: '內容已下架 (410)',
      ja: '削除されました (410)',
    ),
    NsfwSourceFailureCode.emptyStream => _pick(
      en: 'No playable stream returned',
      zh: '对方片源未返回有效播放流',
      zhHant: '對方片源未回傳有效播放串流',
      ja: '再生可能なストリームがありません',
    ),
    NsfwSourceFailureCode.parseError => _pick(
      en: 'Invalid payload / parse error',
      zh: '响应解析失败或超出体积限制',
      zhHant: '回應解析失敗或超出大小限制',
      ja: '解析エラー / サイズ超過',
    ),
    NsfwSourceFailureCode.dnsError => _pick(
      en: 'Domain unreachable (DNS)',
      zh: '对方网站域名无法解析 (DNS)',
      zhHant: '對方網站網域無法解析 (DNS)',
      ja: 'ドメイン解決失敗 (DNS)',
    ),
    NsfwSourceFailureCode.tlsError => _pick(
      en: 'SSL/TLS certificate error',
      zh: '对方网站 SSL/TLS 证书异常',
      zhHant: '對方網站 SSL/TLS 憑證異常',
      ja: 'SSL/TLS 証明書エラー',
    ),
    NsfwSourceFailureCode.timeout => _pick(
      en: 'Request timed out',
      zh: '请求超时',
      zhHant: '請求逾時',
      ja: 'タイムアウト',
    ),
    NsfwSourceFailureCode.serverError => _pick(
      en: 'Upstream server error (5xx)',
      zh: '源站服务器异常 (5xx)',
      zhHant: '來源伺服器異常 (5xx)',
      ja: 'サーバーエラー (5xx)',
    ),
    NsfwSourceFailureCode.ssrfBlocked => _pick(
      en: 'Blocked unsafe URL / LAN policy',
      zh: '已拦截不安全地址或局域网策略限制',
      zhHant: '已攔截不安全網址或區網策略限制',
      ja: '安全ポリシーにより URL をブロック',
    ),
    NsfwSourceFailureCode.network => _pick(
      en: 'Network error',
      zh: '网络连接失败',
      zhHant: '網路連線失敗',
      ja: 'ネットワークエラー',
    ),
  };

  // Form fields
  String get fieldSourceName =>
      _pick(en: 'Source Name', zh: '片源名称', zhHant: '片源名稱', ja: 'ソース名');
  String get fieldAdapterType =>
      _pick(en: 'Adapter Type', zh: '适配器协议', zhHant: '介面類型', ja: 'アダプター種別');
  String get fieldBaseUrl => _pick(
    en: 'Base / API URL',
    zh: '接口 / 站点地址',
    zhHant: '介面 / 站點網址',
    ja: 'ベース / API URL',
  );
  String get fieldAllowLan => _pick(
    en: 'Allow LAN / localhost (self-hosted)',
    zh: '允许局域网 / 本机地址（自建服务）',
    zhHant: '允許區域網路 / 本機位址（自建服務）',
    ja: 'LAN / localhost を許可（自前サーバー）',
  );
  String get fieldToken => _pick(
    en: 'Token / API Key (local secret)',
    zh: 'Token / API 密钥（仅本地保存）',
    zhHant: 'Token / API 金鑰（僅本機保存）',
    ja: 'トークン / API キー（ローカル保存）',
  );
  String get fieldCookie => _pick(
    en: 'Cookie (optional local secret)',
    zh: 'Cookie（可选，仅本地保存）',
    zhHant: 'Cookie（可選，僅本機保存）',
    ja: 'Cookie（任意・ローカル保存）',
  );
  String get fieldListUrl => _pick(
    en: 'List URL Template ({page}, {category})',
    zh: '列表模板 ({page}, {category})',
    zhHant: '列表範本 ({page}, {category})',
    ja: '一覧 URL テンプレート ({page}, {category})',
  );
  String get fieldSearchUrl => _pick(
    en: 'Search URL Template ({query}, {page})',
    zh: '搜索模板 ({query}, {page})',
    zhHant: '搜尋範本 ({query}, {page})',
    ja: '検索 URL テンプレート ({query}, {page})',
  );
  String get fieldDetailUrl => _pick(
    en: 'Detail URL Template ({id}, {code})',
    zh: '详情模板 ({id}, {code})',
    zhHant: '詳情範本 ({id}, {code})',
    ja: '詳細 URL テンプレート ({id}, {code})',
  );
  String get fieldMapJson => _pick(
    en: 'Dot-path Field Map (JSON)',
    zh: '点路径字段映射 (JSON)',
    zhHant: '點路徑欄位映射 (JSON)',
    ja: 'ドットパス項目マップ (JSON)',
  );

  // Search & History
  String get searchHint => _pick(
    en: 'Search title, actor, tag, or code (e.g. ABC-123)...',
    zh: '搜索片名、演员、标签或番号（如 ABC-123）…',
    zhHant: '搜尋片名、演員、標籤或番號（如 ABC-123）…',
    ja: 'タイトル、出演者、タグ、品番 (ABC-123) で検索…',
  );
  String get recentSearches => _pick(
    en: 'Recent Searches',
    zh: '私密搜索历史',
    zhHant: '私密搜尋紀錄',
    ja: '最近の検索',
  );
  String get releaseCodeDetected => _pick(
    en: 'Code',
    zh: '番号',
    zhHant: '番號',
    ja: '品番',
  );
  String get searchEmptyPrompt => _pick(
    en: 'Enter a keyword, performer, or release code to search enabled sources.',
    zh: '输入关键词、演员名或番号，并发搜索已启用的在线片源。',
    zhHant: '輸入關鍵字、演員名或番號，並發搜尋已啟用的線上片源。',
    ja: 'キーワード・出演者・品番を入力して有効なソースを横断検索します。',
  );
  String get noResultsTitle => _pick(
    en: 'No Matches Found',
    zh: '未找到匹配结果',
    zhHant: '找不到符合項目',
    ja: '一致する結果がありません',
  );

  // Actors & Tags
  String get performersSection => _pick(
    en: 'Performers / Actors',
    zh: '演员名录',
    zhHant: '演員名錄',
    ja: '出演者',
  );
  String get tagsSection =>
      _pick(en: 'Tags & Genres', zh: '热门标签', zhHant: '熱門標籤', ja: 'タグ・ジャンル');
  String get studiosSection =>
      _pick(en: 'Studios', zh: '厂牌 / 片商', zhHant: '廠牌 / 片商', ja: 'メーカー');
  String get entitiesEmptyTitle => _pick(
    en: 'No Performers or Tags Yet',
    zh: '暂无演员或标签索引',
    zhHant: '暫無演員或標籤索引',
    ja: '出演者・タグがありません',
  );
  String get entitiesEmptyBody => _pick(
    en: 'Browse a source or save works to populate interactive performer and tag chips.',
    zh: '浏览片源或收藏作品后，将自动聚合可点击的演员与标签云。',
    zhHant: '瀏覽片源或收藏作品後，將自動彙整可點擊的演員與標籤雲。',
    ja: 'ソースを閲覧するか作品を保存すると、出演者やタグのチップが表示されます。',
  );

  // Library (Favorites / Wanted / History)
  String get segFavorites =>
      _pick(en: 'Favorites', zh: '收藏', zhHant: '收藏', ja: 'お気に入り');
  String get segWanted =>
      _pick(en: 'Wanted', zh: '想看清单', zhHant: '想看清單', ja: 'ウォッチリスト');
  String get segHistory =>
      _pick(en: 'History', zh: '历史', zhHant: '歷史', ja: '履歴');
  String get addWantedCode => _pick(
    en: 'Add Code',
    zh: '添加番号',
    zhHant: '新增番號',
    ja: '品番を追加',
  );
  String get wantedCodeHint => _pick(
    en: 'e.g. ABC-123 or work title',
    zh: '输入番号（如 ABC-123）或片名',
    zhHant: '輸入番號（如 ABC-123）或片名',
    ja: '例: ABC-123 またはタイトル',
  );
  String get wantedEmptyTitle => _pick(
    en: 'Wanted List Is Empty',
    zh: '想看清单为空',
    zhHant: '想看清單為空',
    ja: 'ウォッチリストは空です',
  );
  String get wantedEmptyBody => _pick(
    en: 'Track release codes manually or tap Want on any work to find it quickly later.',
    zh: '可手动登记想看的番号，或在作品详情中点击「想看」，随时一键跨源检索。',
    zhHant: '可手動登記想看的番號，或在作品詳情中點擊「想看」，隨時一鍵跨源檢索。',
    ja: '品番を手動登録するか作品詳細で「見たい」を押すと、後ですぐ横断検索できます。',
  );

  // Detail & playback
  String get play => _pick(en: 'Play', zh: '播放', zhHant: '播放', ja: '再生');
  String get resume => _pick(en: 'Resume', zh: '继续播放', zhHant: '繼續播放', ja: '再開');
  String get previewTrailer => _pick(
    en: 'Trailer',
    zh: '预告片',
    zhHant: '預告片',
    ja: '予告編',
  );
  String get favorite => _pick(en: 'Favorite', zh: '收藏', zhHant: '收藏', ja: 'お気に入り');
  String get want => _pick(en: 'Want', zh: '想看', zhHant: '想看', ja: '見たい');
  String get streamsHeader => _pick(
    en: 'Streams & Quality',
    zh: '画质与播放线路',
    zhHant: '畫質與播放線路',
    ja: 'ストリーム・画質',
  );
  String get sampleStillsHeader => _pick(
    en: 'Sample Stills',
    zh: '剧照预览',
    zhHant: '劇照預覽',
    ja: 'サンプル画像',
  );
  String get synopsisHeader =>
      _pick(en: 'Synopsis', zh: '简介', zhHant: '簡介', ja: 'あらすじ');
  String get noStreamsAvailable => _pick(
    en: 'No playable streams found for this work.',
    zh: '该作品暂未返回可用直链流。',
    zhHant: '該作品暫未回傳可用直鏈串流。',
    ja: '再生可能なストリームが見つかりません。',
  );
  String connectionOk(int latencyMs, int categories, int samples) => _pick(
    en: 'OK · ${latencyMs}ms · $categories cats · $samples items',
    zh: '连接正常 · ${latencyMs}ms · $categories 分类 · $samples 条目',
    zhHant: '連線正常 · ${latencyMs}ms · $categories 分類 · $samples 項目',
    ja: '接続成功 · ${latencyMs}ms · $categories カテゴリ · $samples 件',
  );
  String sourcesImported(int count) => _pick(
    en: 'Imported $count source(s)',
    zh: '已导入 $count 个片源',
    zhHant: '已匯入 $count 個片源',
    ja: '$count 件のソースをインポートしました',
  );
  String get invalidJsonPreview => _pick(
    en: 'Invalid source JSON format',
    zh: 'JSON 格式无效或缺少必填字段 (name / baseUrl)',
    zhHant: 'JSON 格式無效或缺少必填欄位 (name / baseUrl)',
    ja: 'JSON 形式が不正です (name / baseUrl が必要)',
  );
  String get statusOnline => _pick(en: 'OK', zh: '正常', zhHant: '正常', ja: '正常');
  String get statusError =>
      _pick(en: 'Error', zh: '异常', zhHant: '異常', ja: 'エラー');
  String get statusIdle =>
      _pick(en: 'Ready', zh: '就绪', zhHant: '就緒', ja: '待機');

  // Iwara-compatible API sort, rating & auth
  String iwaraSortLabel(NsfwIwaraSort sort) => switch (sort) {
    NsfwIwaraSort.date => _pick(
      en: 'Latest',
      zh: '最新',
      zhHant: '最新',
      ja: '最新',
    ),
    NsfwIwaraSort.trending => _pick(
      en: 'Trending',
      zh: '趋势',
      zhHant: '趨勢',
      ja: 'トレンド',
    ),
    NsfwIwaraSort.popularity => _pick(
      en: 'Popular',
      zh: '热门',
      zhHant: '熱門',
      ja: '人気',
    ),
    NsfwIwaraSort.views => _pick(
      en: 'Views',
      zh: '播放最多',
      zhHant: '觀看最多',
      ja: '再生数',
    ),
    NsfwIwaraSort.likes => _pick(
      en: 'Likes',
      zh: '点赞最多',
      zhHant: '按讚最多',
      ja: 'いいね数',
    ),
    NsfwIwaraSort.following => _pick(
      en: 'Following',
      zh: '关注动态',
      zhHant: '追蹤動態',
      ja: 'フォロー中',
    ),
  };

  String iwaraRatingLabel(NsfwIwaraRating rating) => switch (rating) {
    NsfwIwaraRating.all => _pick(
      en: 'All',
      zh: '全部',
      zhHant: '全部',
      ja: 'すべて',
    ),
    NsfwIwaraRating.ecchi => _pick(
      en: 'Ecchi',
      zh: 'R18',
      zhHant: 'R18',
      ja: 'R18',
    ),
    NsfwIwaraRating.general => _pick(
      en: 'General',
      zh: '全年龄',
      zhHant: '全年齡',
      ja: '一般',
    ),
  };

  String get iwaraAccountSignIn => _pick(
    en: 'Account Sign-In (Optional)',
    zh: '账号登录（可选）',
    zhHant: '帳號登入（可選）',
    ja: 'アカウントログイン（任意）',
  );
  String get iwaraUsernameOrEmail => _pick(
    en: 'Username or Email',
    zh: '用户名或邮箱',
    zhHant: '使用者名稱或信箱',
    ja: 'ユーザー名またはメール',
  );
  String get iwaraPassword => _pick(
    en: 'Password',
    zh: '密码',
    zhHant: '密碼',
    ja: 'パスワード',
  );
  String get iwaraSignInBtn => _pick(
    en: 'Sign In & Fetch Token',
    zh: '登录并获取令牌',
    zhHant: '登入並取得權杖',
    ja: 'ログインしてトークン取得',
  );
  String get iwaraSigningIn => _pick(
    en: 'Signing in...',
    zh: '正在登录…',
    zhHant: '登入中…',
    ja: 'ログイン中…',
  );
  String get iwaraSignInOk => _pick(
    en: 'Signed in. Token saved to local secrets.',
    zh: '登录成功，令牌已存入本地隔离密钥。',
    zhHant: '登入成功，權杖已存入本機隔離金鑰。',
    ja: 'ログイン成功。トークンをローカル秘匿領域に保存しました。',
  );
  String get fieldRefreshToken => _pick(
    en: 'Refresh Token (optional local secret)',
    zh: 'Refresh Token（可选，仅本地保存）',
    zhHant: 'Refresh Token（可選，僅本機保存）',
    ja: 'リフレッシュトークン（任意・ローカル保存）',
  );
  String get iwaraBearerTokenField => _pick(
    en: 'Bearer Access Token (optional local secret)',
    zh: 'Bearer 访问令牌（可选，仅本地保存）',
    zhHant: 'Bearer 存取權杖（可選，僅本機保存）',
    ja: 'Bearer アクセストークン（任意・ローカル保存）',
  );

  // Creator Profile
  String get creatorProfileTitle => _pick(
    en: 'Creator Profile',
    zh: '创作者主页',
    zhHant: '創作者主頁',
    ja: 'クリエイター',
  );
  String get creatorFollow => _pick(
    en: 'Follow',
    zh: '关注',
    zhHant: '追蹤',
    ja: 'フォロー',
  );
  String get creatorFollowing => _pick(
    en: 'Following',
    zh: '已关注',
    zhHant: '已追蹤',
    ja: 'フォロー中',
  );
  String creatorFollowersCount(int n) => _pick(
    en: '$n Followers',
    zh: '$n 关注者',
    zhHant: '$n 追蹤者',
    ja: 'フォロワー $n',
  );
  String creatorVideosCount(int n) => _pick(
    en: '$n Videos',
    zh: '$n 部作品',
    zhHant: '$n 部作品',
    ja: '動画 $n 件',
  );
  String get creatorVideosEmpty => _pick(
    en: 'No videos found for this creator.',
    zh: '该创作者暂无可展示作品。',
    zhHant: '該創作者暫無可展示作品。',
    ja: 'このクリエイターの動画はありません。',
  );
  String get signInRequiredAction => _pick(
    en: 'Sign in or configure a Bearer token in Sources first.',
    zh: '请先在「管理源」中登录账号或配置 Bearer 令牌。',
    zhHant: '請先在「管理來源」中登入帳號或設定 Bearer 權杖。',
    ja: '先にソース管理でログインまたは Bearer トークンを設定してください。',
  );

  // Detail: Download, Like, Comments, Related
  String get downloadAction => _pick(
    en: 'Download',
    zh: '下载',
    zhHant: '下載',
    ja: 'ダウンロード',
  );
  String get chooseDownloadQuality => _pick(
    en: 'Choose Download Quality',
    zh: '选择下载清晰度',
    zhHant: '選擇下載畫質',
    ja: 'ダウンロード画質を選択',
  );
  String downloadQueuedSnack(String label) => _pick(
    en: 'Added to NSFW Downloads ($label)',
    zh: '已加入私密离线下载队列（$label）',
    zhHant: '已加入私密離線下載佇列（$label）',
    ja: 'NSFW オフラインダウンロードに追加しました（$label）',
  );
  String get likeAction => _pick(
    en: 'Like',
    zh: '点赞',
    zhHant: '按讚',
    ja: 'いいね',
  );
  String get likedAction => _pick(
    en: 'Liked',
    zh: '已赞',
    zhHant: '已讚',
    ja: 'いいね済',
  );
  String get commentsHeader => _pick(
    en: 'Comments',
    zh: '评论区',
    zhHant: '留言區',
    ja: 'コメント',
  );
  String get noCommentsYet => _pick(
    en: 'No comments yet.',
    zh: '暂无评论。',
    zhHant: '暫無留言。',
    ja: 'コメントはまだありません。',
  );
  String get relatedVideosHeader => _pick(
    en: 'Related Videos',
    zh: '相关推荐',
    zhHant: '相關推薦',
    ja: '関連動画',
  );

  // Offline Downloads Tab
  String get segDownloads => _pick(
    en: 'Downloads',
    zh: '下载',
    zhHant: '下載',
    ja: '保存済',
  );
  String get downloadsEmptyTitle => _pick(
    en: 'No Offline Downloads Yet',
    zh: '暂无离线下载作品',
    zhHant: '暫無離線下載作品',
    ja: 'オフライン保存がありません',
  );
  String get downloadsEmptyBody => _pick(
    en: 'Downloaded NSFW videos are stored privately inside the isolated vault directory and wiped automatically when vault data is cleared.',
    zh: '已下载的视频严格保存在独立的私密目录中，支持离线直放，清空私密数据时会自动彻底删除。',
    zhHant: '已下載的影片嚴格保存在獨立的私密目錄中，支援離線直放，清空私密資料時會自動徹底刪除。',
    ja: '保存した動画は独立した秘密ディレクトリに隔離され、オフライン再生に対応し、データ消去時に自動削除されます。',
  );
  String get playOffline => _pick(
    en: 'Play Offline',
    zh: '离线播放',
    zhHant: '離線播放',
    ja: 'オフライン再生',
  );
  String get pauseDownload => _pick(
    en: 'Pause',
    zh: '暂停',
    zhHant: '暫停',
    ja: '一時停止',
  );
  String get resumeDownload => _pick(
    en: 'Resume',
    zh: '继续',
    zhHant: '繼續',
    ja: '再開',
  );
  String get statusDownloading => _pick(
    en: 'Downloading',
    zh: '下载中',
    zhHant: '下載中',
    ja: 'ダウンロード中',
  );
  String get statusPaused => _pick(
    en: 'Paused',
    zh: '已暂停',
    zhHant: '已暫停',
    ja: '一時停止中',
  );
  String get statusCompleted => _pick(
    en: 'Offline Ready',
    zh: '已就绪',
    zhHant: '已就緒',
    ja: 'オフライン再生可',
  );
  String get statusFailed => _pick(
    en: 'Failed',
    zh: '失败',
    zhHant: '失敗',
    ja: '失敗',
  );
  String get statusCancelled => _pick(
    en: 'Cancelled',
    zh: '已取消',
    zhHant: '已取消',
    ja: 'キャンセル済',
  );
}
