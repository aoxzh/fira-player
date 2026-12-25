// 设置页快速筛选索引：支持中英文标题与高频技术关键词实时匹配（HDR、Anime4K、hwdec、AFR、OLED、代理、蓝光等）。

/// 设置页可筛选的卡片分区标识。
enum SettingsFilterSection {
  appearance,
  tvExternal,
  metadata,
  integrations,
  sync,
  scrobbler,
  connect,
  dlna,
  playbackEngine,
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
    '播放', '引擎', '画质', '硬解', '硬件解码', '色域映射', '亮度', '帧率',
    '缓存', '缓冲', '字幕', '直通', '源码', '去色带', '响度', '反交错',
    '倍速', '后台', '超分', '着色器', '影院', '最高画质',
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
    isChineseLanguageCode(languageCode)
    ? '筛选设置（HDR、Anime4K、硬解、OLED、同步、代理、蓝光…）'
    : 'Filter settings (HDR, Anime4K, hwdec, OLED, sync, proxy, Blu-ray...)';

String settingsQuickSearchCountLabel(String languageCode, int count) =>
    isChineseLanguageCode(languageCode)
    ? '匹配 $count 项设置'
    : '$count matching ${count == 1 ? 'section' : 'sections'}';

String settingsQuickSearchEmptyTitle(String languageCode, String query) =>
    isChineseLanguageCode(languageCode)
    ? '未找到与“$query”相关的设置'
    : 'No settings match "$query"';

String settingsQuickSearchEmptyBody(String languageCode) =>
    isChineseLanguageCode(languageCode)
    ? '试试搜索 HDR、Anime4K、硬解、AFR、OLED、同步、代理、蓝光或托盘。'
    : 'Try searching for HDR, Anime4K, hwdec, AFR, OLED, sync, proxy, Blu-ray, or tray.';

String settingsQuickSearchResetLabel(String languageCode) =>
    isChineseLanguageCode(languageCode) ? '清除筛选' : 'Clear filter';
