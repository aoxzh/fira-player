// ignore: unused_import
import 'package:intl/intl.dart' as intl;

import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for Chinese (`zh`).
class AppLocalizationsZh extends AppLocalizations {
  AppLocalizationsZh([String locale = 'zh']) : super(locale);

  @override
  String get appTitle => '焰狮影院';

  @override
  String get appSubtitle => '本地与 NAS 私人海报墙';

  @override
  String get navHome => '首页';

  @override
  String get navLibrary => '片库';

  @override
  String get navSearch => '搜索';

  @override
  String get navSources => '片源';

  @override
  String get navSettings => '设置';

  @override
  String get homeGreeting => '今晚看点什么';

  @override
  String get homeContinueWatching => '继续观看';

  @override
  String get homeRecentlyAdded => '最近添加';

  @override
  String get homeEmptyTitle => '点亮你的私人影院';

  @override
  String get homeEmptyBody =>
      '免部署服务端，直接添加本机目录、SMB / WebDAV（OpenList）NAS 共享，秒建 4K 海报墙与多端进度同步。';

  @override
  String get actionAddSource => '添加媒体源';

  @override
  String get actionOpenLocalFile => '打开本地视频';

  @override
  String get actionPlay => '立即播放';

  @override
  String get actionResume => '继续观看';

  @override
  String get actionScan => '立即扫描';

  @override
  String get actionDiscoverLan => '发现局域网 NAS';

  @override
  String get libraryAll => '全部';

  @override
  String get libraryMovies => '电影';

  @override
  String get librarySeries => '剧集与番剧';

  @override
  String get searchHint => '搜索片名、拼音首字母、简繁、假名…';

  @override
  String get searchEmptyPrompt => '支持片名、拼音全拼/首字母、简繁互通及日文假名极速检索。';

  @override
  String get searchNoResults => '没有找到匹配的影片';

  @override
  String get sourcesTitle => '媒体源';

  @override
  String get sourcesEmpty => '尚未添加本地目录或 NAS 共享';

  @override
  String get sourcesLocalFolder => '本地文件夹';

  @override
  String get sourcesNetworkShare => 'NAS / SMB / WebDAV';

  @override
  String get settingsTitle => '设置';

  @override
  String get settingsAppearance => '外观与影院主题';

  @override
  String get settingsThemeDark => '焰夜暗曜（深色）';

  @override
  String get settingsThemeOled => '纯黑 OLED 观影';

  @override
  String get settingsThemeLight => '暖象牙白（浅色）';

  @override
  String get settingsThemeSystem => '跟随系统';

  @override
  String get settingsLanguage => '界面语言';

  @override
  String get settingsEngine => '播放内核';

  @override
  String get settingsEngineNote =>
      '全平台统一 libmpv + libass + libplacebo，经 Rust 127.0.0.1 回环 Range 代理直解（LGPL 动态链接）。';

  @override
  String get playerBack => '返回';

  @override
  String get playerSpeed => '倍速';

  @override
  String get playerSubtitles => '字幕';

  @override
  String get playerAudio => '音轨';

  @override
  String get playerProxyBadge => 'Rust 回环代理';

  @override
  String get playerDirectBadge => '本机直通';

  @override
  String get playerNoSubtitles => '关闭字幕';

  @override
  String get sourcesMediaServer => 'Jellyfin / Emby / Plex';

  @override
  String get serverDialogTitleAdd => '添加媒体服务器';

  @override
  String get serverDialogTitleEdit => '编辑媒体服务器';

  @override
  String get serverKind => '服务器类型';

  @override
  String get serverAddress => '服务器地址 URL';

  @override
  String get serverAddressHint => 'http://192.168.1.10:8096';

  @override
  String get serverUsername => '用户名';

  @override
  String get serverPassword => '密码';

  @override
  String get serverPlexToken => 'X-Plex-Token（可选）';

  @override
  String get serverPlexTokenHint => '使用 PIN 登录后留空即可';

  @override
  String get serverCredSaved => '凭据已加密保存在系统钥匙串';

  @override
  String get serverReplaceCred => '更换';

  @override
  String get serverSignIn => '登录';

  @override
  String get serverSignedIn => '登录成功，凭据已写入系统钥匙串';

  @override
  String get serverSignInRequired => '请先登录获取服务器凭据';

  @override
  String get serverPlexPin => '使用 Plex PIN 登录';

  @override
  String get serverName => '显示名称';

  @override
  String get serverTestOk => '连接成功！';

  @override
  String get serverAddScan => '添加并扫描';

  @override
  String get serverSave => '保存修改';

  @override
  String get serverCancel => '取消';

  @override
  String get serverTest => '测试连接';

  @override
  String get plexPinTitle => 'Plex 网页 / PIN 快捷登录';

  @override
  String get plexPinHint => '在浏览器打开 plex.tv/link 输入下方短码，或直接点击一键前往授权页：';

  @override
  String get plexPinOpen => '打开 Plex 授权页';

  @override
  String get plexPinCopyCode => '复制短码';

  @override
  String get plexPinCopyLink => '复制授权链接';

  @override
  String get plexPinWaiting => '正在等待浏览器确认授权…';

  @override
  String get plexPinExpired => '授权码已过期，请重新生成';

  @override
  String get plexPinRetry => '重新生成';

  @override
  String get plexPinChooseServer => '已成功授权 Plex 账号，请选择要连接的服务器：';

  @override
  String get plexPinNoServers => '该账号下未找到 Plex Media Server';

  @override
  String get commonCopied => '已复制到剪贴板';

  @override
  String get serverSavedCredNote => '账号密钥仅加密保存在系统钥匙串，永不回传前端。';

  @override
  String get serverNoCredNote => '密码仅用于换取服务器令牌，令牌加密保存在系统钥匙串。';

  @override
  String get serverAddressRequired => '请先填写服务器地址';

  @override
  String get syncSectionTitle => '跨设备同步';

  @override
  String get syncSectionNote =>
      '通过 NAS 共享目录（.fira/sync）或 HTTP 同步节点在多台设备之间同步观影进度、收藏与设置。凭据仅保存在系统钥匙串。';

  @override
  String get syncEnabled => '启用同步';

  @override
  String get syncChannel => '同步通道';

  @override
  String get syncChannelNas => '共享目录（NAS）';

  @override
  String get syncChannelHttp => 'HTTP 节点';

  @override
  String get syncSourceLabel => '共享目录媒体源';

  @override
  String get syncSourceNone =>
      '暂无文件系统媒体源，请先添加本地 / SMB / WebDAV / NFS / SFTP 媒体源。';

  @override
  String get syncHttpUrl => '节点地址';

  @override
  String get syncHttpUrlHint => 'https://sync.example.com';

  @override
  String get syncHttpToken => '节点令牌（可选）';

  @override
  String get syncHttpTokenSaved => '令牌已保存到系统钥匙串';

  @override
  String get syncHttpTokenClear => '清除令牌';

  @override
  String get syncSave => '保存同步设置';

  @override
  String get syncSaved => '同步设置已保存';

  @override
  String get syncNow => '立即同步';

  @override
  String get syncRunning => '正在同步…';

  @override
  String get syncDisabledHint => '请先启用同步并保存设置';

  @override
  String get syncSourceRequired => '请先选择共享目录媒体源';

  @override
  String get syncDeviceId => '本机设备 ID';

  @override
  String get syncLastSync => '最近同步';

  @override
  String get syncNeverSynced => '尚未同步';

  @override
  String get syncStatsPushed => '已推送';

  @override
  String get syncStatsPulled => '已拉取';

  @override
  String get syncStatsApplied => '已应用';

  @override
  String get syncLastError => '最近错误';

  @override
  String get syncReportDone => '同步完成';

  @override
  String get castTitle => '投屏到设备';

  @override
  String get castSearching => '正在搜索 Chromecast 与 DLNA 设备…';

  @override
  String get castNoDevices => '未发现 Chromecast 或 DLNA 设备';

  @override
  String get castRefresh => '刷新';

  @override
  String get castStop => '停止投屏';

  @override
  String get castNowPlaying => '正在投屏到';

  @override
  String get castDeviceKindChromecast => 'Chromecast';

  @override
  String get castDeviceKindDlna => 'DLNA';

  @override
  String get castPlayCurrent => '投屏当前视频';

  @override
  String get castFailed => '投屏失败';

  @override
  String get connectSectionTitle => '局域网遥控与多设备';

  @override
  String get connectSectionNote =>
      '配对局域网内的其他 Fira Player 设备，即可遥控播放或在另一块屏幕上播放。配对使用 6 位配对码与加密密钥，密钥仅保存于系统钥匙串。';

  @override
  String get connectDeviceName => '设备名称';

  @override
  String get connectAllowControl => '允许远程控制';

  @override
  String get connectAllowControlHint => '已配对的 Fira Player 设备可以控制本机的播放。';

  @override
  String get connectStart => '启用局域网服务';

  @override
  String get connectStop => '停止局域网服务';

  @override
  String get connectRunningOn => '局域网服务端口';

  @override
  String get connectStopped => '未启用';

  @override
  String get connectDeviceId => '设备 ID';

  @override
  String get connectNearby => '附近设备';

  @override
  String get connectNoDevices => '尚未发现其他 Fira Player 设备';

  @override
  String get connectRefresh => '刷新';

  @override
  String get connectPair => '配对';

  @override
  String get connectConnect => '连接';

  @override
  String get connectDisconnect => '断开';

  @override
  String get connectForget => '忘记';

  @override
  String get connectPaired => '已配对';

  @override
  String get connectConnected => '已连接';

  @override
  String get connectAddByAddress => '按 IP 地址添加';

  @override
  String get connectHost => '主机 / IP';

  @override
  String get connectPort => '端口';

  @override
  String get connectAdd => '添加';

  @override
  String get connectPairTitle => '输入配对码';

  @override
  String get connectPairBody => '请输入另一台设备屏幕上显示的 6 位配对码。';

  @override
  String get connectPairCodeLabel => '配对码';

  @override
  String get connectPairConfirm => '配对';

  @override
  String get connectPairFailed => '配对失败';

  @override
  String get connectIncomingPairing => '配对请求';

  @override
  String get connectIncomingPairingBody => '请在另一台设备上输入此 6 位配对码：';

  @override
  String get connectClose => '关闭';

  @override
  String get connectCancel => '取消';

  @override
  String get connectSave => '保存';

  @override
  String get connectSaved => '局域网遥控设置已保存';

  @override
  String get connectRemoteControl => '遥控';

  @override
  String get connectNoActiveDevice => '请先连接一台已配对的设备。';

  @override
  String get connectIdle => '空闲';

  @override
  String get connectPlaying => '播放中';

  @override
  String get connectPaused => '已暂停';

  @override
  String get connectBuffering => '缓冲中';

  @override
  String get connectPlay => '播放';

  @override
  String get connectPause => '暂停';

  @override
  String get connectVolume => '音量';

  @override
  String get connectSeekLabel => '跳转';

  @override
  String get connectOpenRemote => '遥控';

  @override
  String get connectDevicesChanged => '设备列表已更新';

  @override
  String get castFiraDevices => 'Fira 设备（跨屏播放）';

  @override
  String get castPlayingOnFira => '已发送到';

  @override
  String get castActionLabel => '投屏';

  @override
  String get networkFailoverTitle => '家庭 / 外出网络故障转移';

  @override
  String get networkFailoverHome => '在家模式（优先局域网地址）';

  @override
  String get networkFailoverAway => '外出模式（优先公网 / Tailscale 地址）';

  @override
  String get networkManualAway => '手动切换外出模式';

  @override
  String get networkHomeSsids => '家庭 Wi-Fi 名称（SSID）';

  @override
  String get networkHomeSsidsHint => '逗号分隔（如 Home5G, Home2.4G）';

  @override
  String get networkScanLan => '扫描局域网 NAS';

  @override
  String get networkScanNone => '暂未发现局域网 NAS';

  @override
  String get healthTitle => '媒体库健康检查';

  @override
  String get healthDuplicates => '重复片源';

  @override
  String get healthMissingPosters => '缺失海报';

  @override
  String get healthUnmatched => '未匹配元数据';

  @override
  String get healthMissingFiles => '失效文件';

  @override
  String get healthRecommendedKeep => '推荐保留';

  @override
  String get healthRemoveEntry => '移出资料库';

  @override
  String get healthDeleteFile => '删除文件';

  @override
  String get healthDeleteConfirmTitle => '删除源文件？';

  @override
  String get healthDeleteConfirmBody => '将从本地磁盘或 NAS 共享中永久删除该视频文件。';

  @override
  String get healthPruneMissing => '清理失效记录';

  @override
  String get healthAllGood => '媒体库非常健康，暂无异常';

  @override
  String get healthEnrichItem => '刮削';

  @override
  String get collectionsTitle => '片单与合集';

  @override
  String get collectionsNewManual => '新建片单';

  @override
  String get collectionsNewSmart => '新建智能片单';

  @override
  String get collectionsSmartBadge => '智能';

  @override
  String get collectionsEmpty => '还没有片单';

  @override
  String get collectionsNameLabel => '片单名称';

  @override
  String get collectionsDescLabel => '简介备注（可选）';

  @override
  String get collectionsAddToList => '加入片单';

  @override
  String get collectionsRemoveFromList => '移出片单';

  @override
  String get collectionsRuleUnwatched => '仅未观看影片';

  @override
  String get collectionsRuleFavorites => '仅已收藏影片';

  @override
  String get collectionsRuleHdr => '仅 HDR / 杜比视界';

  @override
  String get collectionsRule4k => '仅 4K 超高清';

  @override
  String get collectionsRuleMinRating => '评分 8.0 及以上';

  @override
  String get collectionsRuleRecentDays => '最近 7 天入库';

  @override
  String get collectionsPreset4kUnwatched => '未看 4K HDR';

  @override
  String get collectionsPresetTopRated => '高分精选 8.0+';

  @override
  String get collectionsPresetRecent => '最近入库';

  @override
  String get dlnaReceiverTitle => '本机 DLNA 投屏接收端';

  @override
  String get dlnaReceiverNote =>
      '将本机广播为标准 UPnP / DLNA MediaRenderer，手机或第三方视频 App 可直接把视频投屏到本机 Fira Player 播放。';

  @override
  String get dlnaReceiverEnable => '启用本机 DLNA 接收端';

  @override
  String get dlnaReceiverNameLabel => '局域网广播名称';

  @override
  String get dlnaReceiverRunningOn => '监听端口';

  @override
  String get dlnaReceiverStopped => '已停止';

  @override
  String get offlineTitle => '离线缓存';

  @override
  String get offlineEmpty => '还没有离线缓存影片';

  @override
  String get offlineDownload => '离线缓存';

  @override
  String get offlineDownloaded => '已缓存';

  @override
  String get offlineDownloading => '下载中';

  @override
  String get offlineQueued => '排队中';

  @override
  String get offlineFailed => '失败';

  @override
  String get offlineCancelled => '已取消';

  @override
  String get offlineQuota => '容量上限';

  @override
  String get offlineUnlimited => '不限制';

  @override
  String get offlineUsed => '已占用空间';

  @override
  String get offlineRemove => '删除缓存';

  @override
  String get statsTitle => '观影统计';

  @override
  String get statsWatchTime => '累计观影时长';

  @override
  String get statsMovies => '电影';

  @override
  String get statsSeries => '剧集 / 番剧';

  @override
  String get statsEpisodes => '总集数';

  @override
  String get statsWatched => '已看完';

  @override
  String get statsFavorites => '收藏';

  @override
  String get stats4kHdr => '4K / HDR';

  @override
  String get statsLibrarySize => '片库总容量';

  @override
  String get statsRecentWatched => '最近观看';

  @override
  String get statsEmpty => '观看影片后将自动生成你的影院统计';

  @override
  String get cmdPaletteHint => '快速跳转影片、页面或操作… (Ctrl+K)';

  @override
  String get cmdPaletteActions => '快捷操作';

  @override
  String get cmdPaletteMedia => '片库匹配';

  @override
  String get cmdPaletteEmpty => '未找到匹配的影片或操作';

  @override
  String get revealInFolder => '在文件管理器中显示';

  @override
  String get updaterTitle => '应用更新';

  @override
  String get updaterCheck => '检查更新';

  @override
  String get updaterChecking => '正在检查 GitHub Releases…';

  @override
  String get updaterUpToDate => '当前已是最新版本';

  @override
  String get updaterAvailable => '发现新版本';

  @override
  String get updaterDownload => '打开发布页';

  @override
  String get trayTitle => '桌面系统托盘';

  @override
  String get trayEnable => '显示系统托盘图标';

  @override
  String get trayCloseToTray => '关闭窗口时最小化到托盘';

  @override
  String get trayShowWindow => '显示 Fira Player';

  @override
  String get trayQuit => '退出 Fira Player';

  @override
  String get pluginsTitle => '插件与规则';

  @override
  String get pluginsNote =>
      '支持声明式 JSON 社区规则（API 1.3）、QuickJS 与 wasmi WASM 沙箱插件，带域名白名单与 Ed25519 签名校验。应用本身不内置任何第三方版权规则。';

  @override
  String get pluginsEmpty => '尚未安装任何插件或规则';

  @override
  String get pluginsImportRule => '导入规则';

  @override
  String get pluginsInstallFolder => '从文件夹安装';

  @override
  String get pluginsRuleInputHint => '粘贴声明式规则 JSON 或 fira://rule/... 分享码';

  @override
  String get pluginsTestCall => '测试调用';

  @override
  String get pluginsInvokeQuery => '参数 JSON';

  @override
  String get pluginsInvokeRun => '执行';

  @override
  String get pluginsExportCode => '分享码';

  @override
  String get pluginsCopied => '已复制规则分享码';

  @override
  String get pluginsUninstall => '卸载';

  @override
  String get pluginsVerified => '已验签';

  @override
  String get personTitle => '演职员';

  @override
  String get personRoleActor => '演员';

  @override
  String get personRoleDirector => '导演';

  @override
  String get personRoleWriter => '编剧';

  @override
  String get personRoleProducer => '制片';

  @override
  String get personRoleCrew => '幕后';

  @override
  String get personBiography => '人物简介';

  @override
  String get personFilmography => '片库参演作品';

  @override
  String personKnownForCount(int count) {
    return '片库共 $count 部作品';
  }

  @override
  String get personEmptyCredits => '当前片库中暂无该演职员的作品';

  @override
  String get personFilterAll => '全部';

  @override
  String get personFilterMovies => '电影';

  @override
  String get personFilterSeries => '剧集';

  @override
  String get personWatchedBadge => '已看';

  @override
  String personAsCharacter(String character) {
    return '饰 $character';
  }

  @override
  String get externalPlayerTitle => '外部播放器';

  @override
  String get externalPlayerOpenWith => '使用外部播放器打开';

  @override
  String get externalPlayerNote => '将本地文件或 127.0.0.1 回环代理直链一键交给桌面或移动端外部播放器播放。';

  @override
  String get externalPlayerNoneDetected => '未检测到已支持的外部播放器';

  @override
  String get externalPlayerCustomPath => '自定义播放器路径';

  @override
  String get externalPlayerLaunchFailed => '启动外部播放器失败';

  @override
  String externalPlayerLaunched(String player) {
    return '已在 $player 中打开';
  }

  @override
  String get tvModeTitle => 'TV 大屏遥控模式';

  @override
  String get tvModeNote => '切换为 10-foot 左侧图标轨与遥控器 D-Pad 焦点外框，适配客厅大屏。';

  @override
  String get tvModeAuto => '自动识别';

  @override
  String get tvModeEnabled => '强制大屏模式';

  @override
  String get skipIntroButton => '跳过片头';

  @override
  String get skipOutroButton => '跳过片尾';

  @override
  String get skipIntroAutoToggle => '自动跳过片头片尾';

  @override
  String get skipIntroMarkCurrent => '标记当前段落为片头';

  @override
  String get aiSubtitleTitle => 'AI 双语字幕翻译';

  @override
  String get aiSubtitleNote =>
      '调用端侧 HY-MT 或 OpenAI 兼容模型，将 SRT / ASS / VTT 字幕流式或整片翻译为双语并缓存到 SQLite。';

  @override
  String get aiSubtitleTranslateNow => '开始双语翻译';

  @override
  String get aiSubtitleTranslating => '正在翻译字幕…';

  @override
  String get aiSubtitleTargetLang => '目标语言';

  @override
  String get nfoWritebackTitle => 'NFO 与海报写回';

  @override
  String get nfoWritebackNote =>
      '默认仅存本地数据库；可按需写回兼容 Kodi / Jellyfin 的标准 .nfo 与海报侧车文件。';

  @override
  String get nfoWritebackEnable => '启用 .nfo 侧车写回';

  @override
  String get nfoWritebackRun => '立即写回 NFO';

  @override
  String get firaNodeTitle => 'Fira Node 无头节点（可选）';

  @override
  String get firaNodeNote => '可选连接无头 fira-node 节点，获得 7×24 后台扫描、外网硬件转码与远程同步中枢。';

  @override
  String get firaNodeUrlLabel => 'Fira Node 地址';

  @override
  String get firaNodeConnected => '节点已连接';

  @override
  String get firaNodeDisconnected => '未连接节点';

  @override
  String get navAnime => '追番';

  @override
  String get animeHubTitle => '在线追番';

  @override
  String get animeHubSubtitle => '无需本地片库或 NAS，导入 Kazumi JSON 规则即可多源搜索并流畅追番。';

  @override
  String get animeSearchHint => '在已启用的 Kazumi 规则中搜索番剧…';

  @override
  String get animeManageRules => 'Kazumi 规则';

  @override
  String get animeImportRulesCta => '导入 Kazumi 规则开始追番';

  @override
  String get animeEmptyRulesTitle => '尚未导入 Kazumi 番剧规则';

  @override
  String get animeEmptyRulesBody =>
      'Fira Player 不内置任何第三方影视站点规则。可粘贴 Kazumi JSON 规则、导入本地 .json 文件，或输入自定义规则仓库 index.json 地址开始追番。';

  @override
  String get animeScheduleTitle => '本周新番 · 每日放送';

  @override
  String get animeFavoritesTitle => '追番收藏与观看记录';

  @override
  String get animeSearchResults => '多源搜索结果';

  @override
  String get animeNoSearchResults => '已启用的规则均未找到匹配番剧';

  @override
  String animeRouteLabel(int index) {
    return '线路 $index';
  }

  @override
  String get animeTrackFavorite => '追番收藏';

  @override
  String get animeTrackedBadge => '已追番';

  @override
  String get animeResolvingStream => '正在解析播放地址…';

  @override
  String get animeStreamFailed => '未从播放页解析到直连视频流（可能需 WebView 嗅探）';

  @override
  String get animeRulePasteJson => '粘贴 JSON';

  @override
  String get animeRuleImportFile => '导入 .json 文件';

  @override
  String get animeRuleImportUrl => '从 URL / 仓库导入';

  @override
  String get animeRuleTestSearch => '测试';

  @override
  String get animeRuleDisclaimer => '合规提示：应用本身不内置或托管任何第三方站点规则，请仅导入您有权访问的合规规则。';

  @override
  String get animeTryPublicDomain => '试用公共领域示例';

  @override
  String get updaterDownloadInstallApk => '下载并安装 APK';

  @override
  String get updaterDownloadGithub => '前往 GitHub 下载';

  @override
  String get updaterSkipVersion => '跳过此版本';

  @override
  String get updaterRemindLater => '稍后提醒';

  @override
  String get updaterPrerelease => '预发布版';

  @override
  String get updaterStable => '正式版';

  @override
  String get updaterDownloading => '正在下载安装包…';

  @override
  String get updaterVerifyingSha256 => '正在校验 SHA-256 签名…';

  @override
  String get updaterInstallPermissionPrompt => '请在系统设置中允许安装未知来源应用，完成后再次点击安装。';

  @override
  String get updaterLaunchingInstaller => '正在调起系统安装器…';

  @override
  String get updaterNoNotes => '前往 GitHub 发布页查看完整更新日志。';

  @override
  String get navIptv => '直播';

  @override
  String get iptvTitle => '电视直播 (IPTV)';

  @override
  String get iptvSubtitle => '支持 Extended M3U/M3U8 频道源与 XMLTV 节目单（EPG），零内置直播源。';

  @override
  String get iptvImportCta => '导入 M3U 频道源';

  @override
  String get iptvEmptyTitle => '尚未导入 IPTV 直播源';

  @override
  String get iptvEmptyBody =>
      'Fira Player 不内置任何频道或第三方直播链接。可粘贴 M3U/M3U8 文本、加载本地 .m3u/.m3u8 文件，或输入自有订阅 URL 开始观看。';

  @override
  String get iptvSearchHint => '搜索频道名称或当前节目…';

  @override
  String get iptvAllGroups => '全部';

  @override
  String get iptvFavoritesOnly => '仅收藏';

  @override
  String get iptvNowPlaying => '正在播出';

  @override
  String get iptvNextUp => '下一档';

  @override
  String get iptvNoEpg => '暂无 EPG 节目单';

  @override
  String get iptvImportPaste => '粘贴 M3U';

  @override
  String get iptvImportFile => '导入 .m3u 文件';

  @override
  String get iptvImportUrl => '从 URL 导入';

  @override
  String get iptvEpgUrlLabel => '可选 XMLTV EPG 节目单地址';

  @override
  String get iptvPlaylistNameLabel => '频道列表名称';

  @override
  String get iptvImportDisclaimer =>
      '合规提示：应用本体不内置任何直播源，请仅导入您拥有访问权限的合规 M3U / XMLTV 地址。';

  @override
  String iptvChannelsCount(int count) {
    return '$count 个频道';
  }

  @override
  String get iptvRefreshEpg => '刷新 EPG';

  @override
  String get iptvDeletePlaylist => '删除列表';

  @override
  String get subtitleStyleTitle => '字幕外观定制';

  @override
  String get subtitleFontSize => '字体大小';

  @override
  String get subtitleBold => '粗体显示';

  @override
  String get subtitleColor => '字体颜色';

  @override
  String get subtitleOutline => '描边粗细';

  @override
  String get subtitleBgOpacity => '背景框不透明度';

  @override
  String get subtitleVerticalPos => '垂直位置';

  @override
  String get subtitleTimeOffset => '时间偏移';

  @override
  String get subtitleResetDefaults => '恢复默认';

  @override
  String get subtitlePreviewSample => '焰狮影院 Fira Player — 实时字幕样式预览';

  @override
  String get animeOpenInBrowser => '在浏览器中打开';

  @override
  String get animePasteStreamUrl => '手动粘贴播放链接';

  @override
  String get animePasteStreamHint => 'https://example.invalid/stream.m3u8';

  @override
  String get animeManualPlayTitle => '该源需要浏览器嗅探视频流';

  @override
  String get scrobblerTitle => 'Trakt / Bangumi 观影进度同步';

  @override
  String get scrobblerSubtitle =>
      '配置 Bangumi 个人令牌或 Trakt Client ID 自动记录追番与观影进度（凭据仅存本机并脱敏展示，绝不写入日志）。';

  @override
  String get scrobblerAutoToggle => '观看满 ≥ 85% 自动同步标记已看';

  @override
  String get scrobblerThresholdNote => '播放进度达到 85% 时自动推送完播状态。';

  @override
  String get scrobblerBangumiSection => 'Bangumi.tv 番组计划';

  @override
  String get scrobblerBangumiUsername => 'Bangumi 用户名';

  @override
  String get scrobblerBangumiToken => 'Personal Access Token';

  @override
  String get scrobblerTraktSection => 'Trakt.tv';

  @override
  String get scrobblerTraktClientId => 'Trakt Client ID';

  @override
  String get scrobblerSaved => '观影同步配置已保存';

  @override
  String get scrobblerConfiguredBadge => '已配置';

  @override
  String get communitySourcesTitle => '是否开启第三方社区公开源？';

  @override
  String get communitySourcesDisclaimerTitle => '第三方社区源免责声明';

  @override
  String get communitySourcesDisclaimerBody =>
      'Fira Player 是开源本地与网络媒体播放器，不托管、不运营、不维护任何第三方视频规则或直播流。开启后将由您的设备直接从外部 GitHub 社区仓库拉取公开索引，请自行评估并遵守当地法律法规。';

  @override
  String get communitySourcesKeepOff => '保持关闭（仅本地/手动导入）';

  @override
  String get communitySourcesAgreeEnable => '同意并启用社区公开源';

  @override
  String get communitySourcesToggleLabel => '社区公开源订阅';

  @override
  String get communitySourcesSyncNow => '一键同步社区源';

  @override
  String get communitySourcesIptvChinese => '中文公开频道 (zho.m3u)';

  @override
  String get communitySourcesIptvGlobal => '全球公开频道 (index.m3u)';

  @override
  String communitySourcesSyncSuccess(int count) {
    return '已同步 $count 条社区源内容';
  }

  @override
  String get communitySourcesSyncedOff => '已关闭社区公开源订阅';

  @override
  String get animeSynopsisTitle => '剧情简介';

  @override
  String get animeEpisodePlotEmpty => '暂无分集剧情简介';

  @override
  String get animeBangumiEnriching => '正在获取 Bangumi 封面与分集信息...';

  @override
  String get animeTabSchedule => '每日放送';

  @override
  String get animeTabTrending => '热门排行';

  @override
  String get animeTabWatchlist => '我的追番';

  @override
  String get animeStatusAll => '全部';

  @override
  String get animeStatusWatching => '在看';

  @override
  String get animeStatusPlan => '想看';

  @override
  String get animeStatusCompleted => '看过';

  @override
  String get animeTagAll => '全部';

  @override
  String get animeWatchlistEmpty => '当前分类暂无追番记录';

  @override
  String get animeSniffingStream => '正在嗅探视频直链...';

  @override
  String get playerRoutesTitle => '线路与选集';

  @override
  String get playerQualityTitle => '画质与码率';

  @override
  String get playerQualityOriginal => '原画';

  @override
  String get playerSleepTimerTitle => '定时关闭';

  @override
  String get playerSleepOff => '关闭';

  @override
  String get playerSleepEndOfEpisode => '播完当前集';

  @override
  String playerSleepActive(String time) {
    return '$time 后暂停';
  }

  @override
  String get syncPlayTitle => '一起看 (SyncPlay)';

  @override
  String get syncPlayCreateRoom => '创建房间';

  @override
  String get syncPlayJoinRoom => '加入房间';

  @override
  String get syncPlayRoomCodeHint => '6 位房间码（如 ABCDEF）';

  @override
  String get syncPlayServerHint => 'fira-node 服务器地址（https://...）';

  @override
  String get syncPlayLeaveRoom => '退出房间';

  @override
  String syncPlayParticipants(int count) {
    return '$count 人一起看';
  }

  @override
  String get syncPlayCopyCode => '复制房间码';

  @override
  String get updaterDownloadAndRestart => '立即更新并重启';

  @override
  String get updaterExtracting => '正在解压更新包…';

  @override
  String get updaterRestarting => '正在应用更新并重启…';

  @override
  String get updaterCancel => '取消';

  @override
  String get updaterRetry => '重试';

  @override
  String get updaterReadOnlyFallbackHint => '当前安装目录无写入权限，请前往 GitHub 手动下载更新。';

  @override
  String get updaterMacOsVolumeFallbackHint =>
      '当前正在从只读镜像运行，请先拖入“应用程序”后再使用应用内更新。';

  @override
  String get updaterAssetMissingFallbackHint =>
      '当前版本未包含适用于此平台的直链更新包，请前往 GitHub 发布页下载。';

  @override
  String get updaterViewReleasePage => '打开发布页';
}

/// The translations for Chinese, using the Han script (`zh_Hant`).
class AppLocalizationsZhHant extends AppLocalizationsZh {
  AppLocalizationsZhHant() : super('zh_Hant');

  @override
  String get appTitle => '焰獅影院';

  @override
  String get appSubtitle => '本機與 NAS 私人海報牆';

  @override
  String get navHome => '首頁';

  @override
  String get navLibrary => '片庫';

  @override
  String get navSearch => '搜尋';

  @override
  String get navSources => '片源';

  @override
  String get navSettings => '設定';

  @override
  String get homeGreeting => '今晚想看什麼';

  @override
  String get homeContinueWatching => '繼續觀看';

  @override
  String get homeRecentlyAdded => '最近新增';

  @override
  String get homeEmptyTitle => '點亮你的私人影院';

  @override
  String get homeEmptyBody =>
      '免部署伺服器，直接新增本機資料夾、SMB / WebDAV（OpenList）NAS 共享，秒建 4K 海報牆與多端進度同步。';

  @override
  String get actionAddSource => '新增媒體來源';

  @override
  String get actionOpenLocalFile => '開啟本機影片';

  @override
  String get actionPlay => '立即播放';

  @override
  String get actionResume => '繼續觀看';

  @override
  String get actionScan => '立即掃描';

  @override
  String get actionDiscoverLan => '探索區域網路 NAS';

  @override
  String get libraryAll => '全部';

  @override
  String get libraryMovies => '電影';

  @override
  String get librarySeries => '影集與番劇';

  @override
  String get searchHint => '搜尋片名、拼音首字母、簡繁、假名…';

  @override
  String get searchEmptyPrompt => '支援片名、拼音全拼/首字母、簡繁互通與日文假名極速檢索。';

  @override
  String get searchNoResults => '找不到符合的影片';

  @override
  String get sourcesTitle => '媒體來源';

  @override
  String get sourcesEmpty => '尚未新增本機資料夾或 NAS 共享';

  @override
  String get sourcesLocalFolder => '本機資料夾';

  @override
  String get sourcesNetworkShare => 'NAS / SMB / WebDAV';

  @override
  String get settingsTitle => '設定';

  @override
  String get settingsAppearance => '外觀與影院主題';

  @override
  String get settingsThemeDark => '焰夜暗曜（深色）';

  @override
  String get settingsThemeOled => '純黑 OLED 觀影';

  @override
  String get settingsThemeLight => '暖象牙白（淺色）';

  @override
  String get settingsThemeSystem => '跟隨系統';

  @override
  String get settingsLanguage => '介面語言';

  @override
  String get settingsEngine => '播放核心';

  @override
  String get settingsEngineNote =>
      '全平台統一 libmpv + libass + libplacebo，經 Rust 127.0.0.1 回環 Range 代理直解（LGPL 動態連結）。';

  @override
  String get playerBack => '返回';

  @override
  String get playerSpeed => '倍速';

  @override
  String get playerSubtitles => '字幕';

  @override
  String get playerAudio => '音軌';

  @override
  String get playerProxyBadge => 'Rust 回環代理';

  @override
  String get playerDirectBadge => '本機直通';

  @override
  String get playerNoSubtitles => '關閉字幕';

  @override
  String get sourcesMediaServer => 'Jellyfin / Emby / Plex';

  @override
  String get serverDialogTitleAdd => '新增媒體伺服器';

  @override
  String get serverDialogTitleEdit => '編輯媒體伺服器';

  @override
  String get serverKind => '伺服器類型';

  @override
  String get serverAddress => '伺服器位址 URL';

  @override
  String get serverAddressHint => 'http://192.168.1.10:8096';

  @override
  String get serverUsername => '使用者名稱';

  @override
  String get serverPassword => '密碼';

  @override
  String get serverPlexToken => 'X-Plex-Token（選填）';

  @override
  String get serverPlexTokenHint => '使用 PIN 登入後留空即可';

  @override
  String get serverCredSaved => '憑證已加密儲存在系統鑰匙圈';

  @override
  String get serverReplaceCred => '更換';

  @override
  String get serverSignIn => '登入';

  @override
  String get serverSignedIn => '登入成功，憑證已寫入系統鑰匙圈';

  @override
  String get serverSignInRequired => '請先登入取得伺服器憑證';

  @override
  String get serverPlexPin => '使用 Plex PIN 登入';

  @override
  String get serverName => '顯示名稱';

  @override
  String get serverTestOk => '連線成功！';

  @override
  String get serverAddScan => '新增並掃描';

  @override
  String get serverSave => '儲存變更';

  @override
  String get serverCancel => '取消';

  @override
  String get serverTest => '測試連線';

  @override
  String get plexPinTitle => 'Plex 網頁 / PIN 快速登入';

  @override
  String get plexPinHint => '在瀏覽器開啟 plex.tv/link 輸入下方代碼，或直接開啟授權頁面：';

  @override
  String get plexPinOpen => '開啟 Plex 授權頁';

  @override
  String get plexPinCopyCode => '複製代碼';

  @override
  String get plexPinCopyLink => '複製授權連結';

  @override
  String get plexPinWaiting => '正在等待瀏覽器確認授權…';

  @override
  String get plexPinExpired => '授權碼已過期，請重新產生';

  @override
  String get plexPinRetry => '重新產生';

  @override
  String get plexPinChooseServer => '已成功授權 Plex 帳號，請選擇要連線的伺服器：';

  @override
  String get plexPinNoServers => '此帳號下找不到 Plex Media Server';

  @override
  String get commonCopied => '已複製到剪貼簿';

  @override
  String get serverSavedCredNote => '帳號密鑰僅加密儲存在系統鑰匙圈，永不回傳前端。';

  @override
  String get serverNoCredNote => '密碼僅用於換取伺服器權杖，權杖加密儲存在系統鑰匙圈。';

  @override
  String get serverAddressRequired => '請先填寫伺服器位址';

  @override
  String get syncSectionTitle => '跨裝置同步';

  @override
  String get syncSectionNote =>
      '透過 NAS 共享目錄（.fira/sync）或 HTTP 同步節點在多台裝置之間同步觀影進度、收藏與設定。憑證僅儲存在系統鑰匙圈。';

  @override
  String get syncEnabled => '啟用同步';

  @override
  String get syncChannel => '同步通道';

  @override
  String get syncChannelNas => '共享目錄（NAS）';

  @override
  String get syncChannelHttp => 'HTTP 節點';

  @override
  String get syncSourceLabel => '共享目錄媒體來源';

  @override
  String get syncSourceNone =>
      '尚無檔案系統媒體來源，請先新增本機 / SMB / WebDAV / NFS / SFTP 媒體來源。';

  @override
  String get syncHttpUrl => '節點位址';

  @override
  String get syncHttpUrlHint => 'https://sync.example.com';

  @override
  String get syncHttpToken => '節點權杖（選填）';

  @override
  String get syncHttpTokenSaved => '權杖已儲存至系統鑰匙圈';

  @override
  String get syncHttpTokenClear => '清除權杖';

  @override
  String get syncSave => '儲存同步設定';

  @override
  String get syncSaved => '同步設定已儲存';

  @override
  String get syncNow => '立即同步';

  @override
  String get syncRunning => '正在同步…';

  @override
  String get syncDisabledHint => '請先啟用同步並儲存設定';

  @override
  String get syncSourceRequired => '請先選擇共享目錄媒體來源';

  @override
  String get syncDeviceId => '本機裝置 ID';

  @override
  String get syncLastSync => '最近同步';

  @override
  String get syncNeverSynced => '尚未同步';

  @override
  String get syncStatsPushed => '已推送';

  @override
  String get syncStatsPulled => '已拉取';

  @override
  String get syncStatsApplied => '已套用';

  @override
  String get syncLastError => '最近錯誤';

  @override
  String get syncReportDone => '同步完成';

  @override
  String get castTitle => '投放至裝置';

  @override
  String get castSearching => '正在搜尋 Chromecast 與 DLNA 裝置…';

  @override
  String get castNoDevices => '未發現 Chromecast 或 DLNA 裝置';

  @override
  String get castRefresh => '重新整理';

  @override
  String get castStop => '停止投放';

  @override
  String get castNowPlaying => '正在投放至';

  @override
  String get castDeviceKindChromecast => 'Chromecast';

  @override
  String get castDeviceKindDlna => 'DLNA';

  @override
  String get castPlayCurrent => '投放目前影片';

  @override
  String get castFailed => '投放失敗';

  @override
  String get connectSectionTitle => '區網遙控與多裝置';

  @override
  String get connectSectionNote =>
      '配對區網內的其他 Fira Player 裝置，即可遙控播放或在另一塊螢幕上播放。配對使用 6 位配對碼與加密金鑰，金鑰僅儲存於系統鑰匙圈。';

  @override
  String get connectDeviceName => '裝置名稱';

  @override
  String get connectAllowControl => '允許遠端控制';

  @override
  String get connectAllowControlHint => '已配對的 Fira Player 裝置可以控制本機的播放。';

  @override
  String get connectStart => '啟用區網服務';

  @override
  String get connectStop => '停止區網服務';

  @override
  String get connectRunningOn => '區網服務連接埠';

  @override
  String get connectStopped => '未啟用';

  @override
  String get connectDeviceId => '裝置 ID';

  @override
  String get connectNearby => '附近裝置';

  @override
  String get connectNoDevices => '尚未發現其他 Fira Player 裝置';

  @override
  String get connectRefresh => '重新整理';

  @override
  String get connectPair => '配對';

  @override
  String get connectConnect => '連線';

  @override
  String get connectDisconnect => '中斷連線';

  @override
  String get connectForget => '忘記';

  @override
  String get connectPaired => '已配對';

  @override
  String get connectConnected => '已連線';

  @override
  String get connectAddByAddress => '以 IP 位址新增';

  @override
  String get connectHost => '主機 / IP';

  @override
  String get connectPort => '連接埠';

  @override
  String get connectAdd => '新增';

  @override
  String get connectPairTitle => '輸入配對碼';

  @override
  String get connectPairBody => '請輸入另一台裝置螢幕上顯示的 6 位配對碼。';

  @override
  String get connectPairCodeLabel => '配對碼';

  @override
  String get connectPairConfirm => '配對';

  @override
  String get connectPairFailed => '配對失敗';

  @override
  String get connectIncomingPairing => '配對請求';

  @override
  String get connectIncomingPairingBody => '請在另一台裝置上輸入此 6 位配對碼：';

  @override
  String get connectClose => '關閉';

  @override
  String get connectCancel => '取消';

  @override
  String get connectSave => '儲存';

  @override
  String get connectSaved => '區網遙控設定已儲存';

  @override
  String get connectRemoteControl => '遙控';

  @override
  String get connectNoActiveDevice => '請先連線一台已配對的裝置。';

  @override
  String get connectIdle => '閒置';

  @override
  String get connectPlaying => '播放中';

  @override
  String get connectPaused => '已暫停';

  @override
  String get connectBuffering => '緩衝中';

  @override
  String get connectPlay => '播放';

  @override
  String get connectPause => '暫停';

  @override
  String get connectVolume => '音量';

  @override
  String get connectSeekLabel => '跳轉';

  @override
  String get connectOpenRemote => '遙控';

  @override
  String get connectDevicesChanged => '裝置清單已更新';

  @override
  String get castFiraDevices => 'Fira 裝置（跨螢幕播放）';

  @override
  String get castPlayingOnFira => '已傳送至';

  @override
  String get castActionLabel => '投放';

  @override
  String get networkFailoverTitle => '家庭 / 外出網路容錯轉移';

  @override
  String get networkFailoverHome => '在家模式（優先區網位址）';

  @override
  String get networkFailoverAway => '外出模式（優先公網 / Tailscale 位址）';

  @override
  String get networkManualAway => '手動切換外出模式';

  @override
  String get networkHomeSsids => '家庭 Wi-Fi 名稱（SSID）';

  @override
  String get networkHomeSsidsHint => '逗號分隔（如 Home5G, Home2.4G）';

  @override
  String get networkScanLan => '掃描區網 NAS';

  @override
  String get networkScanNone => '暫未發現區網 NAS';

  @override
  String get healthTitle => '媒體庫健康檢查';

  @override
  String get healthDuplicates => '重複片源';

  @override
  String get healthMissingPosters => '缺少海報';

  @override
  String get healthUnmatched => '未配對中繼資料';

  @override
  String get healthMissingFiles => '失效檔案';

  @override
  String get healthRecommendedKeep => '建議保留';

  @override
  String get healthRemoveEntry => '移出資料庫';

  @override
  String get healthDeleteFile => '刪除檔案';

  @override
  String get healthDeleteConfirmTitle => '刪除來源檔案？';

  @override
  String get healthDeleteConfirmBody => '將從本機磁碟或 NAS 共用中永久刪除此影片檔案。';

  @override
  String get healthPruneMissing => '清理失效紀錄';

  @override
  String get healthAllGood => '媒體庫非常健康，目前沒有異常';

  @override
  String get healthEnrichItem => '刮削';

  @override
  String get collectionsTitle => '片單與合集';

  @override
  String get collectionsNewManual => '新建片單';

  @override
  String get collectionsNewSmart => '新建智慧片單';

  @override
  String get collectionsSmartBadge => '智慧';

  @override
  String get collectionsEmpty => '還沒有片單';

  @override
  String get collectionsNameLabel => '片單名稱';

  @override
  String get collectionsDescLabel => '簡介備註（選填）';

  @override
  String get collectionsAddToList => '加入片單';

  @override
  String get collectionsRemoveFromList => '移出片單';

  @override
  String get collectionsRuleUnwatched => '僅未觀看影片';

  @override
  String get collectionsRuleFavorites => '僅已收藏影片';

  @override
  String get collectionsRuleHdr => '僅 HDR / 杜比視界';

  @override
  String get collectionsRule4k => '僅 4K 超高畫質';

  @override
  String get collectionsRuleMinRating => '評分 8.0 及以上';

  @override
  String get collectionsRuleRecentDays => '最近 7 天入庫';

  @override
  String get collectionsPreset4kUnwatched => '未看 4K HDR';

  @override
  String get collectionsPresetTopRated => '高分精選 8.0+';

  @override
  String get collectionsPresetRecent => '最近入庫';

  @override
  String get dlnaReceiverTitle => '本機 DLNA 投放接收端';

  @override
  String get dlnaReceiverNote =>
      '將本機廣播為標準 UPnP / DLNA MediaRenderer，手機或第三方影片 App 可直接將影片投放至本機 Fira Player 播放。';

  @override
  String get dlnaReceiverEnable => '啟用本機 DLNA 接收端';

  @override
  String get dlnaReceiverNameLabel => '區網廣播名稱';

  @override
  String get dlnaReceiverRunningOn => '監聽連接埠';

  @override
  String get dlnaReceiverStopped => '已停止';

  @override
  String get offlineTitle => '離線快取';

  @override
  String get offlineEmpty => '還沒有離線快取影片';

  @override
  String get offlineDownload => '離線快取';

  @override
  String get offlineDownloaded => '已快取';

  @override
  String get offlineDownloading => '下載中';

  @override
  String get offlineQueued => '排隊中';

  @override
  String get offlineFailed => '失敗';

  @override
  String get offlineCancelled => '已取消';

  @override
  String get offlineQuota => '容量上限';

  @override
  String get offlineUnlimited => '不限制';

  @override
  String get offlineUsed => '已佔用空間';

  @override
  String get offlineRemove => '刪除快取';

  @override
  String get statsTitle => '觀影統計';

  @override
  String get statsWatchTime => '累計觀影時長';

  @override
  String get statsMovies => '電影';

  @override
  String get statsSeries => '影集 / 番劇';

  @override
  String get statsEpisodes => '總集數';

  @override
  String get statsWatched => '已看完';

  @override
  String get statsFavorites => '收藏';

  @override
  String get stats4kHdr => '4K / HDR';

  @override
  String get statsLibrarySize => '片庫總容量';

  @override
  String get statsRecentWatched => '最近觀看';

  @override
  String get statsEmpty => '觀看影片後將自動產生你的影院統計';

  @override
  String get cmdPaletteHint => '快速跳轉影片、頁面或操作… (Ctrl+K)';

  @override
  String get cmdPaletteActions => '快捷操作';

  @override
  String get cmdPaletteMedia => '片庫配對';

  @override
  String get cmdPaletteEmpty => '找不到相符的影片或操作';

  @override
  String get revealInFolder => '在檔案管理員中顯示';

  @override
  String get updaterTitle => '應用程式更新';

  @override
  String get updaterCheck => '檢查更新';

  @override
  String get updaterChecking => '正在檢查 GitHub Releases…';

  @override
  String get updaterUpToDate => '目前已是最新版本';

  @override
  String get updaterAvailable => '發現新版本';

  @override
  String get updaterDownload => '開啟發佈頁';

  @override
  String get trayTitle => '桌面系統匣';

  @override
  String get trayEnable => '顯示系統匣圖示';

  @override
  String get trayCloseToTray => '關閉視窗時最小化到系統匣';

  @override
  String get trayShowWindow => '顯示 Fira Player';

  @override
  String get trayQuit => '結束 Fira Player';

  @override
  String get pluginsTitle => '外掛與規則';

  @override
  String get pluginsNote =>
      '支援宣告式 JSON 社群規則（API 1.3）、QuickJS 與 wasmi WASM 沙箱外掛，具網域白名單與 Ed25519 簽章驗證。應用程式本身不內建任何第三方版權規則。';

  @override
  String get pluginsEmpty => '尚未安裝任何外掛或規則';

  @override
  String get pluginsImportRule => '匯入規則';

  @override
  String get pluginsInstallFolder => '從資料夾安裝';

  @override
  String get pluginsRuleInputHint => '貼上宣告式規則 JSON 或 fira://rule/... 分享碼';

  @override
  String get pluginsTestCall => '測試呼叫';

  @override
  String get pluginsInvokeQuery => '參數 JSON';

  @override
  String get pluginsInvokeRun => '執行';

  @override
  String get pluginsExportCode => '分享碼';

  @override
  String get pluginsCopied => '已複製規則分享碼';

  @override
  String get pluginsUninstall => '移除';

  @override
  String get pluginsVerified => '已驗簽';

  @override
  String get personTitle => '演職員';

  @override
  String get personRoleActor => '演員';

  @override
  String get personRoleDirector => '導演';

  @override
  String get personRoleWriter => '編劇';

  @override
  String get personRoleProducer => '製片';

  @override
  String get personRoleCrew => '幕後';

  @override
  String get personBiography => '人物簡介';

  @override
  String get personFilmography => '片庫參演作品';

  @override
  String personKnownForCount(int count) {
    return '片庫共 $count 部作品';
  }

  @override
  String get personEmptyCredits => '目前片庫中尚無此演職員的作品';

  @override
  String get personFilterAll => '全部';

  @override
  String get personFilterMovies => '電影';

  @override
  String get personFilterSeries => '影集';

  @override
  String get personWatchedBadge => '已看';

  @override
  String personAsCharacter(String character) {
    return '飾 $character';
  }

  @override
  String get externalPlayerTitle => '外部播放器';

  @override
  String get externalPlayerOpenWith => '以外部播放器開啟';

  @override
  String get externalPlayerNote => '將本機檔案或 127.0.0.1 回環代理直連一鍵交給桌面或行動裝置外部播放器播放。';

  @override
  String get externalPlayerNoneDetected => '未偵測到支援的外部播放器';

  @override
  String get externalPlayerCustomPath => '自訂播放器路徑';

  @override
  String get externalPlayerLaunchFailed => '啟動外部播放器失敗';

  @override
  String externalPlayerLaunched(String player) {
    return '已在 $player 中開啟';
  }

  @override
  String get tvModeTitle => 'TV 大螢幕遙控模式';

  @override
  String get tvModeNote => '切換為 10-foot 左側圖示軌與遙控器 D-Pad 焦點外框，適合客廳大螢幕。';

  @override
  String get tvModeAuto => '自動偵測';

  @override
  String get tvModeEnabled => '強制大螢幕模式';

  @override
  String get skipIntroButton => '略過片頭';

  @override
  String get skipOutroButton => '略過片尾';

  @override
  String get skipIntroAutoToggle => '自動略過片頭片尾';

  @override
  String get skipIntroMarkCurrent => '將目前段落標記為片頭';

  @override
  String get aiSubtitleTitle => 'AI 雙語字幕翻譯';

  @override
  String get aiSubtitleNote =>
      '呼叫端側 HY-MT 或 OpenAI 相容模型，將 SRT / ASS / VTT 字幕串流或整片翻譯為雙語並快取至 SQLite。';

  @override
  String get aiSubtitleTranslateNow => '開始雙語翻譯';

  @override
  String get aiSubtitleTranslating => '正在翻譯字幕…';

  @override
  String get aiSubtitleTargetLang => '目標語言';

  @override
  String get nfoWritebackTitle => 'NFO 與海報寫回';

  @override
  String get nfoWritebackNote =>
      '預設僅儲存在本機資料庫；可依需求寫回相容 Kodi / Jellyfin 的標準 .nfo 與海報側車檔案。';

  @override
  String get nfoWritebackEnable => '啟用 .nfo 側車寫回';

  @override
  String get nfoWritebackRun => '立即寫回 NFO';

  @override
  String get firaNodeTitle => 'Fira Node 無頭節點（選用）';

  @override
  String get firaNodeNote => '可選擇連線無頭 fira-node 節點，享有 7×24 背景掃描、外網硬體轉碼與遠端同步中樞。';

  @override
  String get firaNodeUrlLabel => 'Fira Node 位址';

  @override
  String get firaNodeConnected => '節點已連線';

  @override
  String get firaNodeDisconnected => '未連線節點';

  @override
  String get navAnime => '追番';

  @override
  String get animeHubTitle => '線上追番';

  @override
  String get animeHubSubtitle => '無需本機片庫或 NAS，匯入 Kazumi JSON 規則即可多源搜尋並流暢追番。';

  @override
  String get animeSearchHint => '在已啟用的 Kazumi 規則中搜尋番劇…';

  @override
  String get animeManageRules => 'Kazumi 規則';

  @override
  String get animeImportRulesCta => '匯入 Kazumi 規則開始追番';

  @override
  String get animeEmptyRulesTitle => '尚未匯入 Kazumi 番劇規則';

  @override
  String get animeEmptyRulesBody =>
      'Fira Player 不內建任何第三方影視站點規則。可貼上 Kazumi JSON 規則、匯入本機 .json 檔案，或輸入自訂規則倉庫 index.json 網址開始追番。';

  @override
  String get animeScheduleTitle => '本週新番 · 每日放送';

  @override
  String get animeFavoritesTitle => '追番收藏與觀看紀錄';

  @override
  String get animeSearchResults => '多源搜尋結果';

  @override
  String get animeNoSearchResults => '已啟用的規則均未找到相符番劇';

  @override
  String animeRouteLabel(int index) {
    return '線路 $index';
  }

  @override
  String get animeTrackFavorite => '追番收藏';

  @override
  String get animeTrackedBadge => '已追番';

  @override
  String get animeResolvingStream => '正在解析播放位址…';

  @override
  String get animeStreamFailed => '未從播放頁解析到直連影片串流（可能需 WebView 嗅探）';

  @override
  String get animeRulePasteJson => '貼上 JSON';

  @override
  String get animeRuleImportFile => '匯入 .json 檔案';

  @override
  String get animeRuleImportUrl => '從 URL / 倉庫匯入';

  @override
  String get animeRuleTestSearch => '測試';

  @override
  String get animeRuleDisclaimer =>
      '合規提示：應用程式本身不內建或託管任何第三方站點規則，請僅匯入您有權存取的合規規則。';

  @override
  String get animeTryPublicDomain => '試用公共領域範例';

  @override
  String get updaterDownloadInstallApk => '下載並安裝 APK';

  @override
  String get updaterDownloadGithub => '前往 GitHub 下載';

  @override
  String get updaterSkipVersion => '略過此版本';

  @override
  String get updaterRemindLater => '稍後提醒';

  @override
  String get updaterPrerelease => '預發佈版';

  @override
  String get updaterStable => '正式版';

  @override
  String get updaterDownloading => '正在下載安裝包…';

  @override
  String get updaterVerifyingSha256 => '正在驗證 SHA-256 校驗碼…';

  @override
  String get updaterInstallPermissionPrompt => '請在系統設定中允許安裝未知來源應用程式，完成後再次點擊安裝。';

  @override
  String get updaterLaunchingInstaller => '正在開啟系統安裝程式…';

  @override
  String get updaterNoNotes => '前往 GitHub 發佈頁檢視完整更新日誌。';

  @override
  String get navIptv => '直播';

  @override
  String get iptvTitle => '電視直播 (IPTV)';

  @override
  String get iptvSubtitle => '支援 Extended M3U/M3U8 頻道源與 XMLTV 節目單（EPG），零內建直播源。';

  @override
  String get iptvImportCta => '匯入 M3U 頻道源';

  @override
  String get iptvEmptyTitle => '尚未匯入 IPTV 直播源';

  @override
  String get iptvEmptyBody =>
      'Fira Player 不內建任何頻道或第三方直播連結。可貼上 M3U/M3U8 文字、載入本機 .m3u/.m3u8 檔案，或輸入自有訂閱 URL 開始觀看。';

  @override
  String get iptvSearchHint => '搜尋頻道名稱或目前節目…';

  @override
  String get iptvAllGroups => '全部';

  @override
  String get iptvFavoritesOnly => '僅收藏';

  @override
  String get iptvNowPlaying => '正在播出';

  @override
  String get iptvNextUp => '下一檔';

  @override
  String get iptvNoEpg => '暫無 EPG 節目單';

  @override
  String get iptvImportPaste => '貼上 M3U';

  @override
  String get iptvImportFile => '匯入 .m3u 檔案';

  @override
  String get iptvImportUrl => '從 URL 匯入';

  @override
  String get iptvEpgUrlLabel => '選填 XMLTV EPG 節目單網址';

  @override
  String get iptvPlaylistNameLabel => '頻道清單名稱';

  @override
  String get iptvImportDisclaimer =>
      '合規提示：應用程式本體不內建任何直播源，請僅匯入您擁有存取權限的合規 M3U / XMLTV 網址。';

  @override
  String iptvChannelsCount(int count) {
    return '$count 個頻道';
  }

  @override
  String get iptvRefreshEpg => '重新整理 EPG';

  @override
  String get iptvDeletePlaylist => '刪除清單';

  @override
  String get subtitleStyleTitle => '字幕外觀自訂';

  @override
  String get subtitleFontSize => '字體大小';

  @override
  String get subtitleBold => '粗體顯示';

  @override
  String get subtitleColor => '字體顏色';

  @override
  String get subtitleOutline => '外框粗細';

  @override
  String get subtitleBgOpacity => '背景框不透明度';

  @override
  String get subtitleVerticalPos => '垂直位置';

  @override
  String get subtitleTimeOffset => '時間偏移';

  @override
  String get subtitleResetDefaults => '重設預設值';

  @override
  String get subtitlePreviewSample => '焰獅影院 Fira Player — 即時字幕樣式預覽';

  @override
  String get animeOpenInBrowser => '在瀏覽器中開啟';

  @override
  String get animePasteStreamUrl => '手動貼上播放連結';

  @override
  String get animePasteStreamHint => 'https://example.invalid/stream.m3u8';

  @override
  String get animeManualPlayTitle => '該來源需要瀏覽器嗅探串流';

  @override
  String get scrobblerTitle => 'Trakt / Bangumi 觀影進度同步';

  @override
  String get scrobblerSubtitle =>
      '設定 Bangumi 個人權杖或 Trakt Client ID 自動同步追番與觀影進度（憑證僅存本機並遮罩顯示，絕不寫入日誌）。';

  @override
  String get scrobblerAutoToggle => '觀看達 ≥ 85% 自動同步標記已看';

  @override
  String get scrobblerThresholdNote => '播放進度達 85% 時自動回報已觀看。';

  @override
  String get scrobblerBangumiSection => 'Bangumi.tv 番組計畫';

  @override
  String get scrobblerBangumiUsername => 'Bangumi 使用者名稱';

  @override
  String get scrobblerBangumiToken => 'Personal Access Token';

  @override
  String get scrobblerTraktSection => 'Trakt.tv';

  @override
  String get scrobblerTraktClientId => 'Trakt Client ID';

  @override
  String get scrobblerSaved => '觀影同步設定已儲存';

  @override
  String get scrobblerConfiguredBadge => '已設定';

  @override
  String get communitySourcesTitle => '是否開啟第三方社群公開來源？';

  @override
  String get communitySourcesDisclaimerTitle => '第三方社群來源免責聲明';

  @override
  String get communitySourcesDisclaimerBody =>
      'Fira Player 是開源本機與網路媒體播放器，不託管、不營運、不維護任何第三方影片規則或直播串流。開啟後將由您的裝置直接從外部 GitHub 社群倉庫擷取公開索引，請自行評估並遵守當地法規。';

  @override
  String get communitySourcesKeepOff => '保持關閉（僅本機／手動匯入）';

  @override
  String get communitySourcesAgreeEnable => '同意並啟用社群公開來源';

  @override
  String get communitySourcesToggleLabel => '社群公開來源訂閱';

  @override
  String get communitySourcesSyncNow => '一鍵同步社群來源';

  @override
  String get communitySourcesIptvChinese => '中文公開頻道 (zho.m3u)';

  @override
  String get communitySourcesIptvGlobal => '全球公開頻道 (index.m3u)';

  @override
  String communitySourcesSyncSuccess(int count) {
    return '已同步 $count 筆社群來源項目';
  }

  @override
  String get communitySourcesSyncedOff => '已關閉社群公開來源訂閱';

  @override
  String get animeSynopsisTitle => '劇情簡介';

  @override
  String get animeEpisodePlotEmpty => '暫無分集劇情簡介';

  @override
  String get animeBangumiEnriching => '正在取得 Bangumi 封面與分集資訊...';

  @override
  String get animeTabSchedule => '每日放送';

  @override
  String get animeTabTrending => '熱門排行';

  @override
  String get animeTabWatchlist => '我的追番';

  @override
  String get animeStatusAll => '全部';

  @override
  String get animeStatusWatching => '在看';

  @override
  String get animeStatusPlan => '想看';

  @override
  String get animeStatusCompleted => '看過';

  @override
  String get animeTagAll => '全部';

  @override
  String get animeWatchlistEmpty => '目前分類尚無追番紀錄';

  @override
  String get animeSniffingStream => '正在嗅探影片串流...';

  @override
  String get playerRoutesTitle => '線路與選集';

  @override
  String get playerQualityTitle => '畫質與位元率';

  @override
  String get playerQualityOriginal => '原畫';

  @override
  String get playerSleepTimerTitle => '定時關閉';

  @override
  String get playerSleepOff => '關閉';

  @override
  String get playerSleepEndOfEpisode => '播完本集';

  @override
  String playerSleepActive(String time) {
    return '$time 後暫停';
  }

  @override
  String get syncPlayTitle => '一起看 (SyncPlay)';

  @override
  String get syncPlayCreateRoom => '建立房間';

  @override
  String get syncPlayJoinRoom => '加入房間';

  @override
  String get syncPlayRoomCodeHint => '6 碼房間代碼（如 ABCDEF）';

  @override
  String get syncPlayServerHint => 'fira-node 伺服器網址（https://...）';

  @override
  String get syncPlayLeaveRoom => '離開房間';

  @override
  String syncPlayParticipants(int count) {
    return '$count 人一起看';
  }

  @override
  String get syncPlayCopyCode => '複製代碼';

  @override
  String get updaterDownloadAndRestart => '立即更新並重新啟動';

  @override
  String get updaterExtracting => '正在解壓縮更新套件…';

  @override
  String get updaterRestarting => '正在套用更新並重新啟動…';

  @override
  String get updaterCancel => '取消';

  @override
  String get updaterRetry => '重試';

  @override
  String get updaterReadOnlyFallbackHint => '目前安裝目錄無寫入權限，請前往 GitHub 手動下載更新。';

  @override
  String get updaterMacOsVolumeFallbackHint =>
      '目前正從唯讀映像檔執行，請先拖曳至「應用程式」後再使用應用程式內更新。';

  @override
  String get updaterAssetMissingFallbackHint =>
      '目前版本未包含適用於此平台的直鏈更新套件，請前往 GitHub 發佈頁下載。';

  @override
  String get updaterViewReleasePage => '開啟發佈頁';
}

/// The translations for Chinese, as used in Taiwan (`zh_TW`).
class AppLocalizationsZhTw extends AppLocalizationsZh {
  AppLocalizationsZhTw() : super('zh_TW');

  @override
  String get appTitle => '焰獅影院';

  @override
  String get appSubtitle => '本機與 NAS 私人海報牆';

  @override
  String get navHome => '首頁';

  @override
  String get navLibrary => '片庫';

  @override
  String get navSearch => '搜尋';

  @override
  String get navSources => '片源';

  @override
  String get navSettings => '設定';

  @override
  String get homeGreeting => '今晚想看什麼';

  @override
  String get homeContinueWatching => '繼續觀看';

  @override
  String get homeRecentlyAdded => '最近新增';

  @override
  String get homeEmptyTitle => '點亮你的私人影院';

  @override
  String get homeEmptyBody =>
      '免部署伺服器，直接新增本機資料夾、SMB / WebDAV（OpenList）NAS 共享，秒建 4K 海報牆與多端進度同步。';

  @override
  String get actionAddSource => '新增媒體源';

  @override
  String get actionOpenLocalFile => '開啟本機影片';

  @override
  String get actionPlay => '立即播放';

  @override
  String get actionResume => '繼續觀看';

  @override
  String get actionScan => '立即掃描';

  @override
  String get actionDiscoverLan => '探索區域網路 NAS';

  @override
  String get libraryAll => '全部';

  @override
  String get libraryMovies => '電影';

  @override
  String get librarySeries => '影集與番劇';

  @override
  String get searchHint => '搜尋片名、拼音首字母、簡繁、假名…';

  @override
  String get searchEmptyPrompt => '支援片名、拼音全拼/首字母、簡繁互通與日文假名極速檢索。';

  @override
  String get searchNoResults => '找不到符合的影片';

  @override
  String get sourcesTitle => '媒體源';

  @override
  String get sourcesEmpty => '尚未新增本機資料夾或 NAS 共享';

  @override
  String get sourcesLocalFolder => '本機資料夾';

  @override
  String get sourcesNetworkShare => 'NAS / SMB / WebDAV';

  @override
  String get settingsTitle => '設定';

  @override
  String get settingsAppearance => '外觀與影院主題';

  @override
  String get settingsThemeDark => '焰夜暗曜（深色）';

  @override
  String get settingsThemeOled => '純黑 OLED 觀影';

  @override
  String get settingsThemeLight => '暖象牙白（淺色）';

  @override
  String get settingsThemeSystem => '跟隨系統';

  @override
  String get settingsLanguage => '介面語言';

  @override
  String get settingsEngine => '播放核心';

  @override
  String get settingsEngineNote =>
      '全平台統一 libmpv + libass + libplacebo，經 Rust 127.0.0.1 回環 Range 代理直解（LGPL 動態連結）。';

  @override
  String get playerBack => '返回';

  @override
  String get playerSpeed => '倍速';

  @override
  String get playerSubtitles => '字幕';

  @override
  String get playerAudio => '音軌';

  @override
  String get playerProxyBadge => 'Rust 回環代理';

  @override
  String get playerDirectBadge => '本機直通';

  @override
  String get playerNoSubtitles => '關閉字幕';

  @override
  String get sourcesMediaServer => 'Jellyfin / Emby / Plex';

  @override
  String get serverDialogTitleAdd => '新增媒體伺服器';

  @override
  String get serverDialogTitleEdit => '編輯媒體伺服器';

  @override
  String get serverKind => '伺服器類型';

  @override
  String get serverAddress => '伺服器位址 URL';

  @override
  String get serverAddressHint => 'http://192.168.1.10:8096';

  @override
  String get serverUsername => '使用者名稱';

  @override
  String get serverPassword => '密碼';

  @override
  String get serverPlexToken => 'X-Plex-Token（選填）';

  @override
  String get serverPlexTokenHint => '使用 PIN 登入後留空即可';

  @override
  String get serverCredSaved => '憑證已加密儲存在系統鑰匙圈';

  @override
  String get serverReplaceCred => '更換';

  @override
  String get serverSignIn => '登入';

  @override
  String get serverSignedIn => '登入成功，憑證已寫入系統鑰匙圈';

  @override
  String get serverSignInRequired => '請先登入取得伺服器憑證';

  @override
  String get serverPlexPin => '使用 Plex PIN 登入';

  @override
  String get serverName => '顯示名稱';

  @override
  String get serverTestOk => '連線成功！';

  @override
  String get serverAddScan => '新增並掃描';

  @override
  String get serverSave => '儲存變更';

  @override
  String get serverCancel => '取消';

  @override
  String get serverTest => '測試連線';

  @override
  String get plexPinTitle => 'Plex 網頁 / PIN 快速登入';

  @override
  String get plexPinHint => '在瀏覽器開啟 plex.tv/link 輸入下方代碼，或直接開啟授權頁面：';

  @override
  String get plexPinOpen => '開啟 Plex 授權頁';

  @override
  String get plexPinCopyCode => '複製代碼';

  @override
  String get plexPinCopyLink => '複製授權連結';

  @override
  String get plexPinWaiting => '正在等待瀏覽器確認授權…';

  @override
  String get plexPinExpired => '授權碼已過期，請重新產生';

  @override
  String get plexPinRetry => '重新產生';

  @override
  String get plexPinChooseServer => '已成功授權 Plex 帳號，請選擇要連線的伺服器：';

  @override
  String get plexPinNoServers => '此帳號下找不到 Plex Media Server';

  @override
  String get commonCopied => '已複製到剪貼簿';

  @override
  String get serverSavedCredNote => '帳號密鑰僅加密儲存在系統鑰匙圈，永不回傳前端。';

  @override
  String get serverNoCredNote => '密碼僅用於換取伺服器權杖，權杖加密儲存在系統鑰匙圈。';

  @override
  String get serverAddressRequired => '請先填寫伺服器位址';

  @override
  String get syncSectionTitle => '跨裝置同步';

  @override
  String get syncSectionNote =>
      '透過 NAS 共享目錄（.fira/sync）或 HTTP 同步節點在多台裝置之間同步觀影進度、收藏與設定。憑證僅儲存在系統鑰匙圈。';

  @override
  String get syncEnabled => '啟用同步';

  @override
  String get syncChannel => '同步通道';

  @override
  String get syncChannelNas => '共享目錄（NAS）';

  @override
  String get syncChannelHttp => 'HTTP 節點';

  @override
  String get syncSourceLabel => '共享目錄媒體來源';

  @override
  String get syncSourceNone =>
      '尚無檔案系統媒體來源，請先新增本機 / SMB / WebDAV / NFS / SFTP 媒體來源。';

  @override
  String get syncHttpUrl => '節點位址';

  @override
  String get syncHttpUrlHint => 'https://sync.example.com';

  @override
  String get syncHttpToken => '節點權杖（選填）';

  @override
  String get syncHttpTokenSaved => '權杖已儲存至系統鑰匙圈';

  @override
  String get syncHttpTokenClear => '清除權杖';

  @override
  String get syncSave => '儲存同步設定';

  @override
  String get syncSaved => '同步設定已儲存';

  @override
  String get syncNow => '立即同步';

  @override
  String get syncRunning => '正在同步…';

  @override
  String get syncDisabledHint => '請先啟用同步並儲存設定';

  @override
  String get syncSourceRequired => '請先選擇共享目錄媒體來源';

  @override
  String get syncDeviceId => '本機裝置 ID';

  @override
  String get syncLastSync => '最近同步';

  @override
  String get syncNeverSynced => '尚未同步';

  @override
  String get syncStatsPushed => '已推送';

  @override
  String get syncStatsPulled => '已拉取';

  @override
  String get syncStatsApplied => '已套用';

  @override
  String get syncLastError => '最近錯誤';

  @override
  String get syncReportDone => '同步完成';

  @override
  String get castTitle => '投放至裝置';

  @override
  String get castSearching => '正在搜尋 Chromecast 與 DLNA 裝置…';

  @override
  String get castNoDevices => '未發現 Chromecast 或 DLNA 裝置';

  @override
  String get castRefresh => '重新整理';

  @override
  String get castStop => '停止投放';

  @override
  String get castNowPlaying => '正在投放至';

  @override
  String get castDeviceKindChromecast => 'Chromecast';

  @override
  String get castDeviceKindDlna => 'DLNA';

  @override
  String get castPlayCurrent => '投放目前影片';

  @override
  String get castFailed => '投放失敗';

  @override
  String get connectSectionTitle => '區網遙控與多裝置';

  @override
  String get connectSectionNote =>
      '配對區網內的其他 Fira Player 裝置，即可遙控播放或在另一塊螢幕上播放。配對使用 6 位配對碼與加密金鑰，金鑰僅儲存於系統鑰匙圈。';

  @override
  String get connectDeviceName => '裝置名稱';

  @override
  String get connectAllowControl => '允許遠端控制';

  @override
  String get connectAllowControlHint => '已配對的 Fira Player 裝置可以控制本機的播放。';

  @override
  String get connectStart => '啟用區網服務';

  @override
  String get connectStop => '停止區網服務';

  @override
  String get connectRunningOn => '區網服務連接埠';

  @override
  String get connectStopped => '未啟用';

  @override
  String get connectDeviceId => '裝置 ID';

  @override
  String get connectNearby => '附近裝置';

  @override
  String get connectNoDevices => '尚未發現其他 Fira Player 裝置';

  @override
  String get connectRefresh => '重新整理';

  @override
  String get connectPair => '配對';

  @override
  String get connectConnect => '連線';

  @override
  String get connectDisconnect => '中斷連線';

  @override
  String get connectForget => '忘記';

  @override
  String get connectPaired => '已配對';

  @override
  String get connectConnected => '已連線';

  @override
  String get connectAddByAddress => '以 IP 位址新增';

  @override
  String get connectHost => '主機 / IP';

  @override
  String get connectPort => '連接埠';

  @override
  String get connectAdd => '新增';

  @override
  String get connectPairTitle => '輸入配對碼';

  @override
  String get connectPairBody => '請輸入另一台裝置螢幕上顯示的 6 位配對碼。';

  @override
  String get connectPairCodeLabel => '配對碼';

  @override
  String get connectPairConfirm => '配對';

  @override
  String get connectPairFailed => '配對失敗';

  @override
  String get connectIncomingPairing => '配對請求';

  @override
  String get connectIncomingPairingBody => '請在另一台裝置上輸入此 6 位配對碼：';

  @override
  String get connectClose => '關閉';

  @override
  String get connectCancel => '取消';

  @override
  String get connectSave => '儲存';

  @override
  String get connectSaved => '區網遙控設定已儲存';

  @override
  String get connectRemoteControl => '遙控';

  @override
  String get connectNoActiveDevice => '請先連線一台已配對的裝置。';

  @override
  String get connectIdle => '閒置';

  @override
  String get connectPlaying => '播放中';

  @override
  String get connectPaused => '已暫停';

  @override
  String get connectBuffering => '緩衝中';

  @override
  String get connectPlay => '播放';

  @override
  String get connectPause => '暫停';

  @override
  String get connectVolume => '音量';

  @override
  String get connectSeekLabel => '跳轉';

  @override
  String get connectOpenRemote => '遙控';

  @override
  String get connectDevicesChanged => '裝置清單已更新';

  @override
  String get castFiraDevices => 'Fira 裝置（跨螢幕播放）';

  @override
  String get castPlayingOnFira => '已傳送至';

  @override
  String get castActionLabel => '投放';

  @override
  String get networkFailoverTitle => '家庭 / 外出網路容錯轉移';

  @override
  String get networkFailoverHome => '在家模式（優先區網位址）';

  @override
  String get networkFailoverAway => '外出模式（優先公網 / Tailscale 位址）';

  @override
  String get networkManualAway => '手動切換外出模式';

  @override
  String get networkHomeSsids => '家庭 Wi-Fi 名稱（SSID）';

  @override
  String get networkHomeSsidsHint => '逗號分隔（如 Home5G, Home2.4G）';

  @override
  String get networkScanLan => '掃描區網 NAS';

  @override
  String get networkScanNone => '暫未發現區網 NAS';

  @override
  String get healthTitle => '媒體庫健康檢查';

  @override
  String get healthDuplicates => '重複片源';

  @override
  String get healthMissingPosters => '缺少海報';

  @override
  String get healthUnmatched => '未配對中繼資料';

  @override
  String get healthMissingFiles => '失效檔案';

  @override
  String get healthRecommendedKeep => '建議保留';

  @override
  String get healthRemoveEntry => '移出資料庫';

  @override
  String get healthDeleteFile => '刪除檔案';

  @override
  String get healthDeleteConfirmTitle => '刪除來源檔案？';

  @override
  String get healthDeleteConfirmBody => '將從本機磁碟或 NAS 共用中永久刪除此影片檔案。';

  @override
  String get healthPruneMissing => '清理失效紀錄';

  @override
  String get healthAllGood => '媒體庫非常健康，目前沒有異常';

  @override
  String get healthEnrichItem => '刮削';

  @override
  String get collectionsTitle => '片單與合集';

  @override
  String get collectionsNewManual => '新建片單';

  @override
  String get collectionsNewSmart => '新建智慧片單';

  @override
  String get collectionsSmartBadge => '智慧';

  @override
  String get collectionsEmpty => '還沒有片單';

  @override
  String get collectionsNameLabel => '片單名稱';

  @override
  String get collectionsDescLabel => '簡介備註（選填）';

  @override
  String get collectionsAddToList => '加入片單';

  @override
  String get collectionsRemoveFromList => '移出片單';

  @override
  String get collectionsRuleUnwatched => '僅未觀看影片';

  @override
  String get collectionsRuleFavorites => '僅已收藏影片';

  @override
  String get collectionsRuleHdr => '僅 HDR / 杜比視界';

  @override
  String get collectionsRule4k => '僅 4K 超高畫質';

  @override
  String get collectionsRuleMinRating => '評分 8.0 及以上';

  @override
  String get collectionsRuleRecentDays => '最近 7 天入庫';

  @override
  String get collectionsPreset4kUnwatched => '未看 4K HDR';

  @override
  String get collectionsPresetTopRated => '高分精選 8.0+';

  @override
  String get collectionsPresetRecent => '最近入庫';

  @override
  String get dlnaReceiverTitle => '本機 DLNA 投放接收端';

  @override
  String get dlnaReceiverNote =>
      '將本機廣播為標準 UPnP / DLNA MediaRenderer，手機或第三方影片 App 可直接將影片投放至本機 Fira Player 播放。';

  @override
  String get dlnaReceiverEnable => '啟用本機 DLNA 接收端';

  @override
  String get dlnaReceiverNameLabel => '區網廣播名稱';

  @override
  String get dlnaReceiverRunningOn => '監聽連接埠';

  @override
  String get dlnaReceiverStopped => '已停止';

  @override
  String get offlineTitle => '離線快取';

  @override
  String get offlineEmpty => '還沒有離線快取影片';

  @override
  String get offlineDownload => '離線快取';

  @override
  String get offlineDownloaded => '已快取';

  @override
  String get offlineDownloading => '下載中';

  @override
  String get offlineQueued => '排隊中';

  @override
  String get offlineFailed => '失敗';

  @override
  String get offlineCancelled => '已取消';

  @override
  String get offlineQuota => '容量上限';

  @override
  String get offlineUnlimited => '不限制';

  @override
  String get offlineUsed => '已佔用空間';

  @override
  String get offlineRemove => '刪除快取';

  @override
  String get statsTitle => '觀影統計';

  @override
  String get statsWatchTime => '累計觀影時長';

  @override
  String get statsMovies => '電影';

  @override
  String get statsSeries => '劇集 / 番劇';

  @override
  String get statsEpisodes => '總集數';

  @override
  String get statsWatched => '已看完';

  @override
  String get statsFavorites => '收藏';

  @override
  String get stats4kHdr => '4K / HDR';

  @override
  String get statsLibrarySize => '片庫總容量';

  @override
  String get statsRecentWatched => '最近觀看';

  @override
  String get statsEmpty => '觀看影片後將自動產生你的影院統計';

  @override
  String get cmdPaletteHint => '快速跳轉影片、頁面或操作… (Ctrl+K)';

  @override
  String get cmdPaletteActions => '快捷操作';

  @override
  String get cmdPaletteMedia => '片庫配對';

  @override
  String get cmdPaletteEmpty => '找不到相符的影片或操作';

  @override
  String get revealInFolder => '在檔案管理員中顯示';

  @override
  String get updaterTitle => '應用程式更新';

  @override
  String get updaterCheck => '檢查更新';

  @override
  String get updaterChecking => '正在檢查 GitHub Releases…';

  @override
  String get updaterUpToDate => '目前已是最新版本';

  @override
  String get updaterAvailable => '發現新版本';

  @override
  String get updaterDownload => '開啟發佈頁';

  @override
  String get trayTitle => '桌面系統匣';

  @override
  String get trayEnable => '顯示系統匣圖示';

  @override
  String get trayCloseToTray => '關閉視窗時最小化到系統匣';

  @override
  String get trayShowWindow => '顯示 Fira Player';

  @override
  String get trayQuit => '結束 Fira Player';

  @override
  String get pluginsTitle => '外掛與規則';

  @override
  String get pluginsNote =>
      '支援宣告式 JSON 社群規則（API 1.3）、QuickJS 與 wasmi WASM 沙箱外掛，具網域白名單與 Ed25519 簽章驗證。應用程式本身不內建任何第三方版權規則。';

  @override
  String get pluginsEmpty => '尚未安裝任何外掛或規則';

  @override
  String get pluginsImportRule => '匯入規則';

  @override
  String get pluginsInstallFolder => '從資料夾安裝';

  @override
  String get pluginsRuleInputHint => '貼上宣告式規則 JSON 或 fira://rule/... 分享碼';

  @override
  String get pluginsTestCall => '測試呼叫';

  @override
  String get pluginsInvokeQuery => '參數 JSON';

  @override
  String get pluginsInvokeRun => '執行';

  @override
  String get pluginsExportCode => '分享碼';

  @override
  String get pluginsCopied => '已複製規則分享碼';

  @override
  String get pluginsUninstall => '移除';

  @override
  String get pluginsVerified => '已驗簽';

  @override
  String get personTitle => '演職員';

  @override
  String get personRoleActor => '演員';

  @override
  String get personRoleDirector => '導演';

  @override
  String get personRoleWriter => '編劇';

  @override
  String get personRoleProducer => '製片';

  @override
  String get personRoleCrew => '幕後';

  @override
  String get personBiography => '人物簡介';

  @override
  String get personFilmography => '片庫參演作品';

  @override
  String personKnownForCount(int count) {
    return '片庫共 $count 部作品';
  }

  @override
  String get personEmptyCredits => '目前片庫中尚無此演職員的作品';

  @override
  String get personFilterAll => '全部';

  @override
  String get personFilterMovies => '電影';

  @override
  String get personFilterSeries => '影集';

  @override
  String get personWatchedBadge => '已看';

  @override
  String personAsCharacter(String character) {
    return '飾 $character';
  }

  @override
  String get externalPlayerTitle => '外部播放器';

  @override
  String get externalPlayerOpenWith => '以外部播放器開啟';

  @override
  String get externalPlayerNote => '將本機檔案或 127.0.0.1 回環代理直連一鍵交給桌面或行動裝置外部播放器播放。';

  @override
  String get externalPlayerNoneDetected => '未偵測到支援的外部播放器';

  @override
  String get externalPlayerCustomPath => '自訂播放器路徑';

  @override
  String get externalPlayerLaunchFailed => '啟動外部播放器失敗';

  @override
  String externalPlayerLaunched(String player) {
    return '已在 $player 中開啟';
  }

  @override
  String get tvModeTitle => 'TV 大螢幕遙控模式';

  @override
  String get tvModeNote => '切換為 10-foot 左側圖示軌與遙控器 D-Pad 焦點外框，適合客廳大螢幕。';

  @override
  String get tvModeAuto => '自動偵測';

  @override
  String get tvModeEnabled => '強制大螢幕模式';

  @override
  String get skipIntroButton => '略過片頭';

  @override
  String get skipOutroButton => '略過片尾';

  @override
  String get skipIntroAutoToggle => '自動略過片頭片尾';

  @override
  String get skipIntroMarkCurrent => '將目前段落標記為片頭';

  @override
  String get aiSubtitleTitle => 'AI 雙語字幕翻譯';

  @override
  String get aiSubtitleNote =>
      '呼叫端側 HY-MT 或 OpenAI 相容模型，將 SRT / ASS / VTT 字幕串流或整片翻譯為雙語並快取至 SQLite。';

  @override
  String get aiSubtitleTranslateNow => '開始雙語翻譯';

  @override
  String get aiSubtitleTranslating => '正在翻譯字幕…';

  @override
  String get aiSubtitleTargetLang => '目標語言';

  @override
  String get nfoWritebackTitle => 'NFO 與海報寫回';

  @override
  String get nfoWritebackNote =>
      '預設僅儲存在本機資料庫；可依需求寫回相容 Kodi / Jellyfin 的標準 .nfo 與海報側車檔案。';

  @override
  String get nfoWritebackEnable => '啟用 .nfo 側車寫回';

  @override
  String get nfoWritebackRun => '立即寫回 NFO';

  @override
  String get firaNodeTitle => 'Fira Node 無頭節點（選用）';

  @override
  String get firaNodeNote => '可選擇連線無頭 fira-node 節點，享有 7×24 背景掃描、外網硬體轉碼與遠端同步中樞。';

  @override
  String get firaNodeUrlLabel => 'Fira Node 位址';

  @override
  String get firaNodeConnected => '節點已連線';

  @override
  String get firaNodeDisconnected => '未連線節點';

  @override
  String get navAnime => '追番';

  @override
  String get animeHubTitle => '線上追番';

  @override
  String get animeHubSubtitle => '無需本機片庫或 NAS，匯入 Kazumi JSON 規則即可多源搜尋並流暢追番。';

  @override
  String get animeSearchHint => '在已啟用的 Kazumi 規則中搜尋番劇…';

  @override
  String get animeManageRules => 'Kazumi 規則';

  @override
  String get animeImportRulesCta => '匯入 Kazumi 規則開始追番';

  @override
  String get animeEmptyRulesTitle => '尚未匯入 Kazumi 番劇規則';

  @override
  String get animeEmptyRulesBody =>
      'Fira Player 不內建任何第三方影視站點規則。可貼上 Kazumi JSON 規則、匯入本機 .json 檔案，或輸入自訂規則倉庫 index.json 網址開始追番。';

  @override
  String get animeScheduleTitle => '本週新番 · 每日放送';

  @override
  String get animeFavoritesTitle => '追番收藏與觀看紀錄';

  @override
  String get animeSearchResults => '多源搜尋結果';

  @override
  String get animeNoSearchResults => '已啟用的規則均未找到相符番劇';

  @override
  String animeRouteLabel(int index) {
    return '線路 $index';
  }

  @override
  String get animeTrackFavorite => '追番收藏';

  @override
  String get animeTrackedBadge => '已追番';

  @override
  String get animeResolvingStream => '正在解析播放位址…';

  @override
  String get animeStreamFailed => '未從播放頁解析到直連影片串流（可能需 WebView 嗅探）';

  @override
  String get animeRulePasteJson => '貼上 JSON';

  @override
  String get animeRuleImportFile => '匯入 .json 檔案';

  @override
  String get animeRuleImportUrl => '從 URL / 倉庫匯入';

  @override
  String get animeRuleTestSearch => '測試';

  @override
  String get animeRuleDisclaimer =>
      '合規提示：應用程式本身不內建或託管任何第三方站點規則，請僅匯入您有權存取的合規規則。';

  @override
  String get animeTryPublicDomain => '試用公共領域範例';

  @override
  String get updaterDownloadInstallApk => '下載並安裝 APK';

  @override
  String get updaterDownloadGithub => '前往 GitHub 下載';

  @override
  String get updaterSkipVersion => '略過此版本';

  @override
  String get updaterRemindLater => '稍後提醒';

  @override
  String get updaterPrerelease => '預發佈版';

  @override
  String get updaterStable => '正式版';

  @override
  String get updaterDownloading => '正在下載安裝包…';

  @override
  String get updaterVerifyingSha256 => '正在驗證 SHA-256 校驗碼…';

  @override
  String get updaterInstallPermissionPrompt => '請在系統設定中允許安裝未知來源應用程式，完成後再次點擊安裝。';

  @override
  String get updaterLaunchingInstaller => '正在開啟系統安裝程式…';

  @override
  String get updaterNoNotes => '前往 GitHub 發佈頁檢視完整更新日誌。';

  @override
  String get navIptv => '直播';

  @override
  String get iptvTitle => '電視直播 (IPTV)';

  @override
  String get iptvSubtitle => '支援 Extended M3U/M3U8 頻道源與 XMLTV 節目單（EPG），零內建直播源。';

  @override
  String get iptvImportCta => '匯入 M3U 頻道源';

  @override
  String get iptvEmptyTitle => '尚未匯入 IPTV 直播源';

  @override
  String get iptvEmptyBody =>
      'Fira Player 不內建任何頻道或第三方直播連結。可貼上 M3U/M3U8 文字、載入本機 .m3u/.m3u8 檔案，或輸入自有訂閱 URL 開始觀看。';

  @override
  String get iptvSearchHint => '搜尋頻道名稱或目前節目…';

  @override
  String get iptvAllGroups => '全部';

  @override
  String get iptvFavoritesOnly => '僅收藏';

  @override
  String get iptvNowPlaying => '正在播出';

  @override
  String get iptvNextUp => '下一檔';

  @override
  String get iptvNoEpg => '暫無 EPG 節目單';

  @override
  String get iptvImportPaste => '貼上 M3U';

  @override
  String get iptvImportFile => '匯入 .m3u 檔案';

  @override
  String get iptvImportUrl => '從 URL 匯入';

  @override
  String get iptvEpgUrlLabel => '選填 XMLTV EPG 節目單網址';

  @override
  String get iptvPlaylistNameLabel => '頻道清單名稱';

  @override
  String get iptvImportDisclaimer =>
      '合規提示：應用程式本體不內建任何直播源，請僅匯入您擁有存取權限的合規 M3U / XMLTV 網址。';

  @override
  String iptvChannelsCount(int count) {
    return '$count 個頻道';
  }

  @override
  String get iptvRefreshEpg => '重新整理 EPG';

  @override
  String get iptvDeletePlaylist => '刪除清單';

  @override
  String get subtitleStyleTitle => '字幕外觀自訂';

  @override
  String get subtitleFontSize => '字體大小';

  @override
  String get subtitleBold => '粗體顯示';

  @override
  String get subtitleColor => '字體顏色';

  @override
  String get subtitleOutline => '外框粗細';

  @override
  String get subtitleBgOpacity => '背景框不透明度';

  @override
  String get subtitleVerticalPos => '垂直位置';

  @override
  String get subtitleTimeOffset => '時間偏移';

  @override
  String get subtitleResetDefaults => '重設預設值';

  @override
  String get subtitlePreviewSample => '焰獅影院 Fira Player — 即時字幕樣式預覽';

  @override
  String get animeOpenInBrowser => '在瀏覽器中開啟';

  @override
  String get animePasteStreamUrl => '手動貼上播放連結';

  @override
  String get animePasteStreamHint => 'https://example.invalid/stream.m3u8';

  @override
  String get animeManualPlayTitle => '該來源需要瀏覽器嗅探串流';

  @override
  String get scrobblerTitle => 'Trakt / Bangumi 觀影進度同步';

  @override
  String get scrobblerSubtitle =>
      '設定 Bangumi 個人權杖或 Trakt Client ID 自動同步追番與觀影進度（憑證僅存本機並遮罩顯示，絕不寫入日誌）。';

  @override
  String get scrobblerAutoToggle => '觀看達 ≥ 85% 自動同步標記已看';

  @override
  String get scrobblerThresholdNote => '播放進度達 85% 時自動回報已觀看。';

  @override
  String get scrobblerBangumiSection => 'Bangumi.tv 番組計畫';

  @override
  String get scrobblerBangumiUsername => 'Bangumi 使用者名稱';

  @override
  String get scrobblerBangumiToken => 'Personal Access Token';

  @override
  String get scrobblerTraktSection => 'Trakt.tv';

  @override
  String get scrobblerTraktClientId => 'Trakt Client ID';

  @override
  String get scrobblerSaved => '觀影同步設定已儲存';

  @override
  String get scrobblerConfiguredBadge => '已設定';

  @override
  String get communitySourcesTitle => '是否開啟第三方社群公開來源？';

  @override
  String get communitySourcesDisclaimerTitle => '第三方社群來源免責聲明';

  @override
  String get communitySourcesDisclaimerBody =>
      'Fira Player 是開源本機與網路媒體播放器，不託管、不營運、不維護任何第三方影片規則或直播串流。開啟後將由您的裝置直接從外部 GitHub 社群倉庫擷取公開索引，請自行評估並遵守當地法規。';

  @override
  String get communitySourcesKeepOff => '保持關閉（僅本機／手動匯入）';

  @override
  String get communitySourcesAgreeEnable => '同意並啟用社群公開來源';

  @override
  String get communitySourcesToggleLabel => '社群公開來源訂閱';

  @override
  String get communitySourcesSyncNow => '一鍵同步社群來源';

  @override
  String get communitySourcesIptvChinese => '中文公開頻道 (zho.m3u)';

  @override
  String get communitySourcesIptvGlobal => '全球公開頻道 (index.m3u)';

  @override
  String communitySourcesSyncSuccess(int count) {
    return '已同步 $count 筆社群來源項目';
  }

  @override
  String get communitySourcesSyncedOff => '已關閉社群公開來源訂閱';

  @override
  String get animeSynopsisTitle => '劇情簡介';

  @override
  String get animeEpisodePlotEmpty => '暫無分集劇情簡介';

  @override
  String get animeBangumiEnriching => '正在取得 Bangumi 封面與分集資訊...';

  @override
  String get animeTabSchedule => '每日放送';

  @override
  String get animeTabTrending => '熱門排行';

  @override
  String get animeTabWatchlist => '我的追番';

  @override
  String get animeStatusAll => '全部';

  @override
  String get animeStatusWatching => '在看';

  @override
  String get animeStatusPlan => '想看';

  @override
  String get animeStatusCompleted => '看過';

  @override
  String get animeTagAll => '全部';

  @override
  String get animeWatchlistEmpty => '目前分類尚無追番紀錄';

  @override
  String get animeSniffingStream => '正在嗅探影片串流...';

  @override
  String get playerRoutesTitle => '線路與選集';

  @override
  String get playerQualityTitle => '畫質與位元率';

  @override
  String get playerQualityOriginal => '原畫';

  @override
  String get playerSleepTimerTitle => '定時關閉';

  @override
  String get playerSleepOff => '關閉';

  @override
  String get playerSleepEndOfEpisode => '播完本集';

  @override
  String playerSleepActive(String time) {
    return '$time 後暫停';
  }

  @override
  String get syncPlayTitle => '一起看 (SyncPlay)';

  @override
  String get syncPlayCreateRoom => '建立房間';

  @override
  String get syncPlayJoinRoom => '加入房間';

  @override
  String get syncPlayRoomCodeHint => '6 碼房間代碼（如 ABCDEF）';

  @override
  String get syncPlayServerHint => 'fira-node 伺服器網址（https://...）';

  @override
  String get syncPlayLeaveRoom => '離開房間';

  @override
  String syncPlayParticipants(int count) {
    return '$count 人一起看';
  }

  @override
  String get syncPlayCopyCode => '複製代碼';

  @override
  String get updaterDownloadAndRestart => '立即更新並重新啟動';

  @override
  String get updaterExtracting => '正在解壓縮更新套件…';

  @override
  String get updaterRestarting => '正在套用更新並重新啟動…';

  @override
  String get updaterCancel => '取消';

  @override
  String get updaterRetry => '重試';

  @override
  String get updaterReadOnlyFallbackHint => '目前安裝目錄無寫入權限，請前往 GitHub 手動下載更新。';

  @override
  String get updaterMacOsVolumeFallbackHint =>
      '目前正從唯讀映像檔執行，請先拖曳至「應用程式」後再使用應用程式內更新。';

  @override
  String get updaterAssetMissingFallbackHint =>
      '目前版本未包含適用於此平台的直鏈更新套件，請前往 GitHub 發佈頁下載。';

  @override
  String get updaterViewReleasePage => '開啟發佈頁';
}
