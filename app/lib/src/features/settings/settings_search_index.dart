// 设置页快速筛选索引：支持中英文标题与高频技术关键词实时匹配（HDR、Anime4K、hwdec、AFR、OLED、代理、蓝光等）。

/// 设置页可筛选的卡片分区标识。
enum SettingsFilterSection {
  appearance,
  familyProfiles,
  tvExternal,
  metadata,
  integrations,
  sync,
  scrobbler,
  connect,
  dlna,
  playbackEngine,
  keyboardShortcuts,
  storageCache,
  backupRestore,
  bluray,
  desktopTray,
  engineInfo,
  about,
}

const Map<SettingsFilterSection, List<String>> _kSectionKeywords = {
  SettingsFilterSection.appearance: [
    'appearance', 'theme', 'dark', 'light', 'system', 'oled', 'pure black',
    'ivory', 'warm ivory', 'language', 'locale', 'chinese', 'english',
    'japanese', 'font', '外观', '主题', '深色', '浅色', '纯黑', '跟随系统',
    '语言', '简体', '繁體', '中文', '英文', '日文', '界面',
    '外觀', '主題', '淺色', '純黑', '跟隨系統', '語言', '介面',
    '外観', 'テーマ', 'ダーク', 'ライト', '言語', '日本語', 'フォント',
  ],
  SettingsFilterSection.familyProfiles: [
    'profile', 'profiles', 'family', 'kids', 'child', 'parental', 'rating',
    'pin', 'lock', 'user', 'users', 'account', '家庭', '档案', '成员', '儿童',
    '儿童模式', '家长控制', '分级', '内容分级', '密码', '鎖', '兒童', '家長控制',
    '家庭檔案', '成員', '兒童模式', '分級', '內容分級', '密碼',
    'プロフィール', 'ファミリー', 'キッズ', 'ペアレンタル', '年齢制限', '保護者',
  ],
  SettingsFilterSection.tvExternal: [
    'tv', 'remote', 'd-pad', 'dpad', 'external', 'external player', 'vlc',
    'iina', 'potplayer', 'mpv', 'nplayer', '电视', '遥控', '外部播放器', '客厅',
    '電視', '遙控', '客廳', '大螢幕',
    'テレビ', 'リモコン', '外部プレーヤー', 'リビング',
  ],
  SettingsFilterSection.metadata: [
    'library', 'metadata', 'tmdb', 'bangumi', 'enrich', 'scrape', 'poster',
    'scan', 'shared index', 'health', 'plugins', 'review', 'queue', '媒体库',
    '元数据', '刮削', '海报', '扫描', '共享索引', '健康', '体检', '插件', '审核',
    '媒體庫', '片庫', '中繼資料', '海報', '掃描', '外掛', '插件', '審核', '健檢',
    'ライブラリ', 'メタデータ', 'ポスター', 'スキャン', 'プラグイン', '診断',
  ],
  SettingsFilterSection.integrations: [
    'proxy', 'http proxy', 'socks', 'network', 'danmaku', 'dandanplay',
    'subtitles', 'opensubtitles', 'assrt', 'zimuku', 'subhd', 'integrations',
    '代理', '网络代理', '弹幕', '弹弹play', '字幕', '字幕源', '集成', '第三方',
    '網路代理', '彈幕', '整合', '字幕來源',
    'プロキシ', 'ネットワーク', '弾幕', 'コメント', '字幕', '連携',
  ],
  SettingsFilterSection.sync: [
    'sync', 'webdav', 'icloud', 'backup', 'restore', 'progress', 'cloud',
    'auto sync', 'lan', 'p2p', 'wifi', 'wi-fi', 'lan sync', '同步', '云同步',
    '局域网', '局域网同步', '备份', '恢复', '观看进度', '网盘',
    '雲端同步', '區網', '區網同步', '備份', '還原', '觀看進度', '雲碟',
    '同期', 'クラウド同期', 'ローカル同期', '視聴履歴', '進捗', '自動同期',
  ],
  SettingsFilterSection.scrobbler: [
    'scrobbler', 'trakt', 'simkl', 'bangumi', 'anilist', 'watch history',
    'tracking', '追番', '观影记录', '追踪', '打卡', '同步进度',
    '觀影紀錄', '追蹤', '進度同步',
    'スクロブル', '視聴記録', 'トラッキング', 'アニメ記録',
  ],
  SettingsFilterSection.connect: [
    'connect', 'remote', 'remote control', 'lan', 'pair', 'device',
    'qr', 'qr code', 'push', 'phone', 'lan push', 'phone push',
    '互联', '远程控制', '局域网', '配对', '多端', '扫码', '二维码', '手机推送',
    '互聯', '遠端遙控', '區網', '配對', '裝置', '掃碼', '二維碼', '手機推送',
    'コネクト', 'リモート操作', 'ペアリング', 'デバイス', 'ローカル接続', 'スマホ送信',
  ],
  SettingsFilterSection.dlna: [
    'dlna', 'upnp', 'cast', 'receiver', 'renderer', 'airplay',
    '投屏', '接收端', '渲染器',
    '投放', '串流接收', '電視投放',
    'キャスト', 'レシーバー', 'レンダラー', 'ミラーリング',
  ],
  SettingsFilterSection.playbackEngine: [
    'playback', 'engine', 'video', 'audio', 'hdr', 'hdr10', 'dolby',
    'dolby vision', 'dv', 'tone mapping', 'bt.2446a', 'bt2446a', 'spline',
    'hable', 'reinhard', 'mobius', 'anime4k', 'shader', 'upscale', 'hwdec',
    'hardware', 'decode', 'gpu', 'vulkan', 'afr', 'frame rate', 'refresh rate',
    'buffer', 'cache', 'demuxer', 'libass', 'subtitle', 'ass', 'passthrough',
    'atmos', 'dts', 'deband', 'loudnorm', 'deinterlace', 'mpv', 'mpv.conf',
    'speed', 'background', 'quality', 'cinema', 'max quality',
    'cellular', 'mobile data', 'metered', '4g', '5g', 'lte', 'data guard',
    'p5', 'profile 5', 'ipt', 'dovi', 'dovi p5', 'low ram', 'low-ram',
    'self-check', 'self check', 'color card', 'rpu', 'wizard', 'purple',
    'green cast', 'dovi wizard', 'dolby vision test',
    '播放', '引擎', '画质', '硬解', '硬件解码', '色域映射', '亮度', '帧率',
    '缓存', '缓冲', '字幕', '直通', '源码', '去色带', '响度', '反交错',
    '倍速', '后台', '超分', '着色器', '影院', '最高画质', '蜂窝', '流量', '移动网络', '低内存',
    '自检', '色卡', '向导', '杜比视界自检', '发紫', '偏绿', '偏色',
    '畫質', '硬體解碼', '色調映射', '幀率', '快取', '緩衝', '音訊直通', '著色器', '低記憶體',
    '自檢', '色卡', '精靈', '杜比視界自檢', '發紫', '偏綠', '偏色',
    '再生', '画質', 'ハードウェアデコード', 'トーンマッピング', 'フレームレート',
    'シェーダー', 'パススルー', 'オーディオ', 'モバイルデータ', '通信量', '省メモリ',
    'セルフチェック', 'カラーカード', 'ウィザード', '紫', '緑かぶり', '診断',
  ],
  SettingsFilterSection.keyboardShortcuts: [
    'shortcuts', 'shortcut', 'hotkeys', 'hotkey', 'keyboard', 'keybind',
    'keybindings', 'keys', 'bindings', 'controls', 'desktop',
    '快捷键', '热键', '键盘', '按键', '键位',
    '快捷鍵', '熱鍵', '鍵盤', '按鍵',
    'キーボード', 'ショートカット', 'ホットキー', 'キー割り当て',
  ],
  SettingsFilterSection.storageCache: [
    'storage', 'cache', 'clear', 'clean', 'artwork', 'image', 'poster',
    'preview', 'trickplay', 'thumbnail', 'disk', 'quota', 'memory',
    'shader', 'gpu', 'anime4k', 'glsl', 'shader cache',
    'orphan', 'reset', 'wipe', 'app data', 'data',
    '存储', '缓存', '清空', '清理', '空间', '封面', '海报', '预览', '缩略图',
    '着色器', '超分', '清除', '应用数据', '数据', '重置', '孤立', '残留',
    '儲存', '快取', '著色器', '清除資料', '重設', '縮圖',
    'ストレージ', 'キャッシュ', 'シェーダー', 'リセット', '容量', 'サムネイル',
  ],
  SettingsFilterSection.backupRestore: [
    'backup', 'restore', 'export', 'import', 'json', 'settings backup',
    'config', 'migrate', 'migration', 'clipboard', 'diff', 'preferences',
    '备份', '恢复', '导出', '导入', '配置', '迁移', '设置备份', '剪贴板',
    '備份', '還原', '匯出', '匯入', '設定備份', '剪貼簿',
    'バックアップ', '復元', 'エクスポート', 'インポート', '設定移行',
  ],
  SettingsFilterSection.bluray: [
    'blu-ray', 'bluray', 'bdmv', 'iso', 'disc', 'dvd', 'menu', 'libbluray',
    'java', 'bd-j', 'bdj', 'optical', '蓝光', '原盘', '光盘', '导航菜单', '菜单',
    '藍光', '原盤', '光碟', '選單', '導覽選單',
    'ブルーレイ', 'ディスク', 'メニュー', '光学ディスク',
  ],
  SettingsFilterSection.desktopTray: [
    'tray', 'menubar', 'menu bar', 'minimize', 'close', 'autostart',
    'startup', 'shortcut', 'desktop', 'window', 'productivity',
    '托盘', '系统托盘', '菜单栏', '最小化', '开机自启', '桌面', '窗口', '快捷键',
    '系統匣', '選單列', '開機自動啟動', '視窗',
    'トレイ', 'メニューバー', '自動起動', '最小化', 'デスクトップ',
  ],
  SettingsFilterSection.engineInfo: [
    'engine', 'libmpv', 'ffmpeg', 'libplacebo', 'core', 'renderer',
    '内核', '引擎', '解码器', '核心', '解碼器',
    'エンジン', 'デコーダー', 'レンダラー',
  ],
  SettingsFilterSection.about: [
    'about', 'update', 'check update', 'version', 'changelog', 'release',
    'logs', 'diagnostic', 'crash', 'blackbox', 'crash log', 'exit info',
    'export', 'license', 'mpl', 'lgpl', 'mascot',
    'brand', 'github', '关于', '更新', '检查更新', '版本', '日志', '诊断',
    '崩溃', '崩溃日志', '黑匣子', '导出', '开源', '协议', '吉祥物', '品牌',
    '關於', '檢查更新', '日誌', '診斷', '崩潰', '崩潰日誌', '黑盒子', '開源', '授權',
    'について', 'バージョン', 'アップデート', '更新確認', 'ログ', '診断',
    'クラッシュ', 'ブラックボックス', 'ライセンス',
  ],
};

/// 判断某个设置分区是否匹配用户的多词筛选输入（大小写不敏感，空格分词全匹配）。
bool matchesSettingsFilter({
  required SettingsFilterSection section,
  required String query,
  String extraTitle = '',
}) {
  final trimmed = query.trim().toLowerCase();
  if (trimmed.isEmpty) return true;
  final tokens = trimmed.split(RegExp(r'\s+')).where((t) => t.isNotEmpty);
  final keywords = _kSectionKeywords[section] ?? const <String>[];
  final haystack = '${extraTitle.toLowerCase()} ${keywords.join(' ')}';
  for (final token in tokens) {
    if (!haystack.contains(token)) return false;
  }
  return true;
}

/// 区域化快捷筛选提示文案（复用现有 Locale，不改动 ARB）。
bool isChineseLanguageCode(String languageCode) =>
    languageCode.toLowerCase().startsWith('zh');

bool _isTraditionalChineseTag(
  String languageTag, {
  String? scriptCode,
  String? countryCode,
}) {
  final norm = languageTag.toLowerCase().replaceAll('_', '-');
  if (!norm.startsWith('zh')) return false;
  if (scriptCode?.toLowerCase() == 'hant') return true;
  final cc = countryCode?.toUpperCase();
  if (cc == 'TW' || cc == 'HK' || cc == 'MO') return true;
  return norm.contains('-hant') ||
      norm.endsWith('-tw') ||
      norm.endsWith('-hk') ||
      norm.endsWith('-mo');
}

String _pickSearchIndexLocale(
  String languageTag, {
  String? scriptCode,
  String? countryCode,
  required String en,
  required String zhHans,
  required String zhHant,
  required String ja,
}) {
  final norm = languageTag.toLowerCase().replaceAll('_', '-');
  if (norm == 'ja' || norm.startsWith('ja-')) return ja;
  if (norm.startsWith('zh')) {
    return _isTraditionalChineseTag(
          norm,
          scriptCode: scriptCode,
          countryCode: countryCode,
        )
        ? zhHant
        : zhHans;
  }
  return en;
}

String settingsQuickSearchHint(
  String languageCode, {
  String? scriptCode,
  String? countryCode,
}) => _pickSearchIndexLocale(
  languageCode,
  scriptCode: scriptCode,
  countryCode: countryCode,
  ja: '設定を検索（HDR、Anime4K、キャッシュ、OLED、同期、プロキシ…）',
  zhHans: '筛选设置（HDR、Anime4K、硬解、缓存、存储、OLED、同步、代理…）',
  zhHant: '篩選設定（HDR、Anime4K、硬解、快取、儲存、OLED、同步、代理…）',
  en: 'Filter settings (HDR, Anime4K, hwdec, cache, storage, OLED, sync...)',
);

String settingsQuickSearchCountLabel(
  String languageCode,
  int count, {
  String? scriptCode,
  String? countryCode,
}) => _pickSearchIndexLocale(
  languageCode,
  scriptCode: scriptCode,
  countryCode: countryCode,
  ja: '$count 件の設定が一致',
  zhHans: '匹配 $count 项设置',
  zhHant: '符合 $count 項設定',
  en: '$count matching ${count == 1 ? 'section' : 'sections'}',
);

String settingsQuickSearchEmptyTitle(
  String languageCode,
  String query, {
  String? scriptCode,
  String? countryCode,
}) => _pickSearchIndexLocale(
  languageCode,
  scriptCode: scriptCode,
  countryCode: countryCode,
  ja: '「$query」に一致する設定が見つかりません',
  zhHans: '未找到与“$query”相关的设置',
  zhHant: '找不到與「$query」相關的設定',
  en: 'No settings match "$query"',
);

String settingsQuickSearchEmptyBody(
  String languageCode, {
  String? scriptCode,
  String? countryCode,
}) => _pickSearchIndexLocale(
  languageCode,
  scriptCode: scriptCode,
  countryCode: countryCode,
  ja: 'HDR、Anime4K、キャッシュ、OLED、同期、プロキシなどで検索してみてください。',
  zhHans: '试试搜索 HDR、Anime4K、硬解、缓存、存储、AFR、OLED、同步、代理或蓝光。',
  zhHant: '試試搜尋 HDR、Anime4K、硬解、快取、儲存、AFR、OLED、同步、代理或藍光。',
  en: 'Try searching for HDR, Anime4K, hwdec, cache, storage, AFR, OLED, sync, or Blu-ray.',
);

String settingsQuickSearchResetLabel(
  String languageCode, {
  String? scriptCode,
  String? countryCode,
}) => _pickSearchIndexLocale(
  languageCode,
  scriptCode: scriptCode,
  countryCode: countryCode,
  ja: 'フィルターをクリア',
  zhHans: '清除筛选',
  zhHant: '清除篩選',
  en: 'Clear filter',
);
