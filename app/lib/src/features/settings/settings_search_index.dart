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
  ],
  SettingsFilterSection.familyProfiles: [
    'profile', 'profiles', 'family', 'kids', 'child', 'parental', 'rating',
    'pin', 'lock', 'user', 'users', 'account', '家庭', '档案', '成员', '儿童',
    '儿童模式', '家长控制', '分级', '内容分级', '密码', '鎖', '兒童', '家長控制',
    'プロフィール', 'ファミリー', 'キッズ', 'ペアレンタル', '年齢制限',
  ],
  SettingsFilterSection.tvExternal: [
    'tv', 'remote', 'd-pad', 'dpad', 'external', 'external player', 'vlc',
    'iina', 'potplayer', 'mpv', 'nplayer', '电视', '遥控', '外部播放器', '客厅',
  ],
  SettingsFilterSection.metadata: [
    'library', 'metadata', 'tmdb', 'bangumi', 'enrich', 'scrape', 'poster',
    'scan', 'shared index', 'health', 'plugins', 'review', 'queue', '媒体库',
    '元数据', '刮削', '海报', '扫描', '共享索引', '健康', '体检', '插件', '审核',
  ],
  SettingsFilterSection.integrations: [
    'proxy', 'http proxy', 'socks', 'network', 'danmaku', 'dandanplay',
    'subtitles', 'opensubtitles', 'assrt', 'zimuku', 'subhd', 'integrations',
    '代理', '网络代理', '弹幕', '弹弹play', '字幕', '字幕源', '集成', '第三方',
  ],
  SettingsFilterSection.sync: [
    'sync', 'webdav', 'icloud', 'backup', 'restore', 'progress', 'cloud',
    'auto sync', '同步', '云同步', '备份', '恢复', '观看进度', '网盘',
  ],
  SettingsFilterSection.scrobbler: [
    'scrobbler', 'trakt', 'simkl', 'bangumi', 'anilist', 'watch history',
    'tracking', '追番', '观影记录', '追踪', '打卡', '同步进度',
  ],
  SettingsFilterSection.connect: [
    'connect', 'remote', 'remote control', 'lan', 'pair', 'device',
    '互联', '远程控制', '局域网', '配对', '多端',
  ],
  SettingsFilterSection.dlna: [
    'dlna', 'upnp', 'cast', 'receiver', 'renderer', 'airplay',
    '投屏', '接收端', '渲染器',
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
    '播放', '引擎', '画质', '硬解', '硬件解码', '色域映射', '亮度', '帧率',
    '缓存', '缓冲', '字幕', '直通', '源码', '去色带', '响度', '反交错',
    '倍速', '后台', '超分', '着色器', '影院', '最高画质', '蜂窝', '流量', '移动网络',
  ],
  SettingsFilterSection.keyboardShortcuts: [
    'shortcuts', 'shortcut', 'hotkeys', 'hotkey', 'keyboard', 'keybind',
    'keybindings', 'keys', 'bindings', 'controls', 'desktop',
    '快捷键', '热键', '键盘', '按键', '键位',
    '快捷鍵', '熱鍵', '鍵盤',
    'キーボード', 'ショートカット', 'ホットキー',
  ],
  SettingsFilterSection.storageCache: [
    'storage', 'cache', 'clear', 'clean', 'artwork', 'image', 'poster',
    'preview', 'trickplay', 'thumbnail', 'disk', 'quota', 'memory',
    'shader', 'gpu', 'anime4k', 'glsl', 'shader cache',
    'orphan', 'reset', 'wipe', 'app data', 'data',
    '存储', '缓存', '清空', '清理', '空间', '封面', '海报', '预览', '缩略图',
    '着色器', '超分', '清除', '应用数据', '数据', '重置', '孤立', '残留',
    '儲存', '快取', '著色器', '清除資料', '重設',
    'ストレージ', 'キャッシュ', 'シェーダー', 'リセット',
  ],
  SettingsFilterSection.backupRestore: [
    'backup', 'restore', 'export', 'import', 'json', 'settings backup',
    'config', 'migrate', 'migration', 'clipboard', 'diff', 'preferences',
    '备份', '恢复', '导出', '导入', '配置', '迁移', '设置备份', '剪贴板',
    '備份', '還原', '匯出', '匯入', '設定備份',
    'バックアップ', '復元', 'エクスポート', 'インポート', '設定移行',
  ],
  SettingsFilterSection.bluray: [
    'blu-ray', 'bluray', 'bdmv', 'iso', 'disc', 'dvd', 'menu', 'libbluray',
    'java', 'bd-j', 'bdj', 'optical', '蓝光', '原盘', '光盘', '导航菜单', '菜单',
  ],
  SettingsFilterSection.desktopTray: [
    'tray', 'menubar', 'menu bar', 'minimize', 'close', 'autostart',
    'startup', 'shortcut', 'desktop', 'window', 'productivity',
    '托盘', '系统托盘', '菜单栏', '最小化', '开机自启', '桌面', '窗口', '快捷键',
  ],
  SettingsFilterSection.engineInfo: [
    'engine', 'libmpv', 'ffmpeg', 'libplacebo', 'core', 'renderer',
    '内核', '引擎', '解码器',
  ],
  SettingsFilterSection.about: [
    'about', 'update', 'check update', 'version', 'changelog', 'release',
    'logs', 'diagnostic', 'export', 'license', 'mpl', 'lgpl', 'mascot',
    'brand', 'github', '关于', '更新', '检查更新', '版本', '日志', '诊断',
    '导出', '开源', '协议', '吉祥物', '品牌',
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

String settingsQuickSearchHint(String languageCode) =>
    switch (languageCode.toLowerCase()) {
      'ja' => '設定を検索（HDR、Anime4K、キャッシュ、OLED、同期、プロキシ…）',
      final c when c.startsWith('zh') =>
        '筛选设置（HDR、Anime4K、硬解、缓存、存储、OLED、同步、代理…）',
      _ => 'Filter settings (HDR, Anime4K, hwdec, cache, storage, OLED, sync...)',
    };

String settingsQuickSearchCountLabel(String languageCode, int count) =>
    switch (languageCode.toLowerCase()) {
      'ja' => '$count 件の設定が一致',
      final c when c.startsWith('zh') => '匹配 $count 项设置',
      _ => '$count matching ${count == 1 ? 'section' : 'sections'}',
    };

String settingsQuickSearchEmptyTitle(String languageCode, String query) =>
    switch (languageCode.toLowerCase()) {
      'ja' => '「$query」に一致する設定が見つかりません',
      final c when c.startsWith('zh') => '未找到与“$query”相关的设置',
      _ => 'No settings match "$query"',
    };

String settingsQuickSearchEmptyBody(String languageCode) =>
    switch (languageCode.toLowerCase()) {
      'ja' => 'HDR、Anime4K、キャッシュ、OLED、同期、プロキシなどで検索してみてください。',
      final c when c.startsWith('zh') =>
        '试试搜索 HDR、Anime4K、硬解、缓存、存储、AFR、OLED、同步、代理或蓝光。',
      _ =>
        'Try searching for HDR, Anime4K, hwdec, cache, storage, AFR, OLED, sync, or Blu-ray.',
    };

String settingsQuickSearchResetLabel(String languageCode) =>
    switch (languageCode.toLowerCase()) {
      'ja' => 'フィルターをクリア',
      final c when c.startsWith('zh') => '清除筛选',
      _ => 'Clear filter',
    };
