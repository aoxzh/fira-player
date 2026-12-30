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
  String get syncStatsPendingMatch => '待匹配';

  @override
  String get syncRetryPending => '扫库后重试匹配';

  @override
  String syncPendingHint(int count) {
    return '有 $count 条同步记录等待本地扫库匹配，完成扫库后可点击重试。';
  }

  @override
  String syncRetryPendingDone(int applied, int pending) {
    return '已应用 $applied 条，仍待匹配 $pending 条';
  }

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

  @override
  String get commonSave => '保存';

  @override
  String get commonClear => '清除';

  @override
  String get commonCopy => '复制';

  @override
  String get syncOpenWebDashboard => '打开 fira-node Web 控制台';

  @override
  String syncOpenWebDashboardFailed(String url) {
    return '无法直接打开浏览器，已复制控制台地址：$url';
  }

  @override
  String get aboutDiagnosticsEmpty => '暂无运行时诊断日志记录（当前运行环境干净）。';

  @override
  String get aboutDiagnosticsTitle => '运行诊断信息';

  @override
  String get aboutDiagnosticsCopied => '已复制诊断内容';

  @override
  String get aboutLicenseFiraDesc => '应用主程序、UI、片库与 Rust 核心模块（core/crates）。';

  @override
  String get aboutLicenseMpvDesc =>
      '采用 -Dgpl=false / --disable-gpl 动态链接构建；完整支持 4K HDR、硬解与蓝光原盘 HDMV / BD-J 菜单。';

  @override
  String get aboutLicenseLibassDesc => '高精度 ASS / SSA 特效字幕与内嵌字体原生渲染引擎。';

  @override
  String get aboutLicenseOpenJdkDesc =>
      '独立存放于 bdj/jre/ 目录的最小化 jlink 运行时（附原始 legal/ 声明），仅在开启 BD-J 蓝光交互菜单时由 LGPL libbluray 动态加载。';

  @override
  String get aboutLicenseDepsDesc =>
      '全部依赖均通过 cargo-deny 许可白名单审计（axum、tokio、rusqlite、rquickjs、wasmi、Anime4K GLSL 着色器等）。';

  @override
  String get aboutLicensesTitle => '开源许可与第三方声明';

  @override
  String get aboutLicensesIntro => 'Fira Player 严格遵守开源许可协议边界，客户端零 GPL 静态链接依赖。';

  @override
  String get aboutLicensesFullPackages => '完整组件许可列表';

  @override
  String get aboutBrandIconsTitle => '应用徽标系列 (3 款)';

  @override
  String get aboutIconClassicName => '经典焰狮';

  @override
  String get aboutIconClassicDesc => '主品牌标志：深邃影院黑曜石背景中的金色火焰雄狮。';

  @override
  String get aboutIconReadyName => '蓄势开映';

  @override
  String get aboutIconReadyDesc => '备选徽标：影院开场瞬间，象征即点即播的丝滑体验。';

  @override
  String get aboutIconAudioName => '声临其境';

  @override
  String get aboutIconAudioDesc => '备选徽标：致敬无损源码直通与杜比全景声沉浸听感。';

  @override
  String get aboutMascotGalleryTitle => '8 态烈焰小狮情绪插画';

  @override
  String get aboutMascotHappyName => '开心起舞';

  @override
  String get aboutMascotHappyNote => '欢迎光临与添加新片源时的欢快引导。';

  @override
  String get aboutMascotRoaringName => '烈焰咆哮';

  @override
  String get aboutMascotRoaringNote => '开启 4K HDR 硬解与高光时刻的满燃状态。';

  @override
  String get aboutMascotFlyingName => '展翅飞翔';

  @override
  String get aboutMascotFlyingNote => '扫描片库、免 Key 自动刮削与缓冲加载中。';

  @override
  String get aboutMascotThinkingName => '托腮思考';

  @override
  String get aboutMascotThinkingNote => '搜索无结果或待确认刮削队列时的贴心提示。';

  @override
  String get aboutMascotSleepingName => '蜷缩打盹';

  @override
  String get aboutMascotSleepingNote => '睡眠定时与观影历史空闲时的静谧陪伴。';

  @override
  String get aboutMascotShockedName => '惊讶警觉';

  @override
  String get aboutMascotShockedNote => '网络中断、文件失联或鉴权异常时的即时提醒。';

  @override
  String get aboutMascotCheeringName => '星星眼欢呼';

  @override
  String get aboutMascotCheeringNote => '扫库完成、收藏影片与解锁观影里程碑。';

  @override
  String get aboutMascotSadName => '失落叹气';

  @override
  String get aboutMascotSadNote => '空片库或离线媒体不可达时的温柔提示。';

  @override
  String get aboutBrandTitle => 'Fira Player · 焰狮影院';

  @override
  String aboutOpenedLogFolder(String path) {
    return '已打开日志目录：$path';
  }

  @override
  String aboutLogFolderPath(String path) {
    return '日志目录：$path';
  }

  @override
  String get aboutUnavailable => '不可用';

  @override
  String aboutExportedDiagnostics(String path) {
    return '已导出诊断日志：$path';
  }

  @override
  String get aboutExportDiagnosticsFailed => '导出诊断日志失败';

  @override
  String get aboutSectionSoftwareUpdates => '软件更新';

  @override
  String get aboutSectionDiagnostics => '诊断与日志';

  @override
  String get aboutViewLogsTitle => '查看运行诊断日志';

  @override
  String aboutViewLogsSubtitleProxy(int port) {
    return '预览最近运行日志 · 本地代理 127.0.0.1:$port';
  }

  @override
  String get aboutViewLogsSubtitleDefault =>
      '预览最近 fira-app.log 与 fira-core.log 运行摘要';

  @override
  String get aboutOpenLogsTitle => '打开日志目录';

  @override
  String get aboutOpenLogsSubtitle => '在系统文件管理器中定位本机日志文件夹';

  @override
  String get aboutExportLogsTitle => '导出诊断日志';

  @override
  String get aboutExportLogsSubtitle => '打包系统信息与最近日志快照用于问题反馈';

  @override
  String get aboutSectionBrandLegal => '品牌与开源许可';

  @override
  String get aboutBrandGalleryTitle => '品牌图标与烈焰小狮画廊';

  @override
  String get aboutBrandGallerySubtitle => '浏览 3 款应用徽标与 8 态烈焰小狮情绪插画（PRD 4.5.2）';

  @override
  String get aboutBrandGalleryBadge => '3 图标 · 8 态';

  @override
  String get aboutLicensesSubtitle =>
      'MPL-2.0 · LGPLv2.1+ libmpv · 独立 BD-J OpenJDK 21 LTS';

  @override
  String get aboutSectionProjectLinks => '项目链接';

  @override
  String get aboutFollowAuthorXTitle => '关注作者 X';

  @override
  String get aboutLinkWebsite => '官方网站';

  @override
  String get aboutLinkGithubRepo => 'GitHub 仓库';

  @override
  String get aboutLinkReleaseNotes => '版本发布日志';

  @override
  String get aboutLinkReportIssue => '问题反馈 (Issues)';

  @override
  String get aboutLinkCopiedFallback => '无法直接打开浏览器，已复制链接到剪贴板';

  @override
  String aboutFooterCaption(String version) {
    return 'Fira Player v$version · MPL-2.0 开源许可 · Flutter + Rust + LGPL libmpv 驱动';
  }

  @override
  String aboutUpdateInstalledHint(String version) {
    return '当前版本 v$version · 检查 GitHub Releases 新版本';
  }

  @override
  String get aboutUpdatePillChecking => '检查中';

  @override
  String get aboutUpdatePillUpToDate => '已是最新';

  @override
  String get aboutUpdatePillRetry => '重试';

  @override
  String get blurayBdjPrepSetup => '正在准备安装 BD-J 环境…';

  @override
  String get blurayBdjDialogTitle => '启用蓝光 BD-J 完整导航菜单';

  @override
  String blurayBdjJavaTooNewBody(String version) {
    return '当前光盘使用 Java BD-J 交互菜单。检测到本机 Java $version，但 Java 24+ 移除了 SecurityManager (JEP 486) 导致 libbluray 无法加载 BD-J。';
  }

  @override
  String get blurayBdjSetupBody =>
      '当前光盘使用 Java BD-J 交互菜单（含动态背景、选单、章节与花絮）。一键配置官方 Eclipse Temurin JRE 21 LTS 与 LGPL libbluray-j2se 后即可完整进入原盘菜单。';

  @override
  String get blurayBdjSkipMenu => '跳过菜单直接播正片';

  @override
  String get blurayBdjTryAnyway => '仍尝试打开菜单';

  @override
  String get blurayBdjInstallBtn => '一键安装 BD-J 环境';

  @override
  String get blurayPrepInstall => '正在准备安装…';

  @override
  String get blurayCardTitle => '蓝光原盘完整导航菜单 · HDMV & BD-J';

  @override
  String get blurayCardSubtitle =>
      '加载 BDMV 文件夹或 .iso 镜像时像实体蓝光机一样优先进入原盘开场交互界面（动态背景、正片播放、章节、音轨字幕与花絮），全程 LGPL 合规。';

  @override
  String get blurayRecheckTooltip => '重新检测运行环境';

  @override
  String get blurayAndroidReadyNotice =>
      'Android 蓝光完整导航菜单 (HDMV & BD-J) 已就绪：已检测到 Android ARM64 JRE 与 libbluray-j2se。';

  @override
  String get blurayAndroidPendingNotice =>
      'Android BD-J 运行时待安装：尚未检测到 Android ARM64 JRE (libjvm.so) 或含 libbluray 的 libmpv.so。可在下方指定本地 Android JRE / BD-J JAR 目录；未配置前打开原盘将自动使用原生 BDMV 标题 / 章节 / 花絮菜单播放。';

  @override
  String blurayJavaTooNewWarning(String version) {
    return '检测到 Java $version（JEP 486 移除 SecurityManager，不兼容 BD-J）。请点击下方一键安装官方 Temurin JRE 21 LTS。';
  }

  @override
  String get blurayAlwaysBootMenuTitle => '优先进入原盘完整交互菜单（不跳过菜单）';

  @override
  String get blurayAlwaysBootMenuSubtitle => '关闭时将跳过光盘菜单并直接播放最长主正片';

  @override
  String get blurayBypassUoTitle => '解除光盘禁止操作限制（UO Bypass）';

  @override
  String get blurayBypassUoSubtitle => '允许随时跳过片头版权警告并自由呼出 Top / Popup 菜单';

  @override
  String get blurayRegionCodeLabel => '蓝光区码（Region Code）';

  @override
  String get blurayRegionA => 'A 区（美洲 / 日 / 港 / 台 / 韩）';

  @override
  String get blurayRegionB => 'B 区（欧洲 / 非洲 / 澳洲）';

  @override
  String get blurayRegionC => 'C 区（中国大陆 / 俄 / 印）';

  @override
  String get blurayRegionAuto => '自动';

  @override
  String get blurayVerifyRuntimeBtn => '重新校验 BD-J 运行环境';

  @override
  String get blurayInstallRuntimeBtn => '一键安装 BD-J 环境 (JRE 21 + JAR)';

  @override
  String get blurayPickJavaEmpty => '指定本地 JRE 8–21 目录';

  @override
  String get blurayPickJavaSet => '已指定 JRE 目录';

  @override
  String get blurayPickJarEmpty => '指定 libbluray-j2se.jar';

  @override
  String get blurayPickJarSet => '已指定 BD-J JAR';

  @override
  String get blurayPickKeydbEmpty => '配置 AACS KEYDB.cfg（可选）';

  @override
  String get blurayPickKeydbSet => '已配置 KEYDB.cfg';

  @override
  String blurayJavaBundled(int major) {
    return '内置极简 JRE $major (免配置)';
  }

  @override
  String blurayJavaDownloaded(int major) {
    return '已下载 JRE $major';
  }

  @override
  String blurayJavaCustom(int major) {
    return '自定义 JRE $major';
  }

  @override
  String blurayJavaSystem(int major) {
    return '系统 JRE $major';
  }

  @override
  String blurayJavaIncompatibleBadge(String version) {
    return 'Java $version 不兼容 BD-J';
  }

  @override
  String get blurayJavaAndroidPendingBadge => 'Android ARM64 JRE 待安装';

  @override
  String get blurayJavaMissingBadge => '未安装 JRE 8–21';

  @override
  String get blurayJavaUnsupportedBadge => '当前平台不支持 BD-J';

  @override
  String get blurayJarBuiltInPrefix => '内置 BD-J JAR ';

  @override
  String get blurayJarMissingBadge => '缺少 libbluray-j2se.jar';

  @override
  String get blurayLibblurayReadyBadge => 'libbluray HDMV / ISO 就绪';

  @override
  String get blurayAndroidFallbackBadge =>
      '原生 BDMV 菜单回退 (待接入 Android libbluray)';

  @override
  String get blurayLibmpvNoLibblurayBadge => 'libmpv 未含 libbluray';

  @override
  String get integrationsCredentialCleared => '已清除凭据';

  @override
  String get integrationsSavedToKeychain => '已安全保存到系统钥匙串';

  @override
  String get integrationsDandanplayBothRequired => '请同时填写 App ID 和 App Secret';

  @override
  String get integrationsDandanplayCleared => '已清除弹弹Play凭据';

  @override
  String get integrationsCardTitle => '字幕、弹幕与 AI 翻译钥匙串凭据';

  @override
  String get integrationsCardSubtitle =>
      '按需配置 OpenSubtitles、弹弹Play 与 AI 双语字幕翻译密钥，均存入系统加密钥匙串。';

  @override
  String get integrationsOpensubtitlesSubtitle => '在线匹配下载多语言外挂字幕（ENR-05）';

  @override
  String get integrationsConfigureBtn => '配置';

  @override
  String get integrationsDandanplayTitle => '弹弹Play (DanDanPlay)';

  @override
  String get integrationsDandanplaySubtitle => '视频哈希自动匹配番剧弹幕（ENR-07）';

  @override
  String get integrationsAiTranslatorTitle => 'AI 双语字幕翻译密钥';

  @override
  String get integrationsAiTranslatorDialogTitle => 'AI 双语字幕翻译 API Key';

  @override
  String get integrationsAiTranslatorSubtitle =>
      '支持 ASS/SRT/VTT 远端与本地双语字幕实时缓存翻译（ENR-06）';

  @override
  String get integrationsKeychainNote => '密钥仅加密写入本机系统钥匙串，永不明文落盘。';

  @override
  String get integrationsDandanplayPartialError =>
      '请同时填写 App ID 和 App Secret，或全部留空后清除。';

  @override
  String get integrationsDandanplayEmptyError => '请输入 App ID 和 App Secret。';

  @override
  String get integrationsDandanplayDialogTitle => '弹弹Play (DanDanPlay) 凭据';

  @override
  String get integrationsDandanplayDialogNote =>
      '用于基于视频哈希自动精准匹配弹幕（凭据仅写入系统钥匙串）。';

  @override
  String get engineCardTitle => '视频引擎 · 4K HDR 与硬解调优';

  @override
  String get engineCardSubtitle =>
      '基于开源 libmpv + FFmpeg + libplacebo + libass，支持 4K 10bit HEVC/AV1 硬解、HDR10/HLG/杜比视界色域映射、16 MiB 代理预读与完整 ASS 特效字幕。';

  @override
  String get engineHwdecLabel => '硬件解码模式';

  @override
  String get engineHwdecAuto => '自动硬解 (推荐)';

  @override
  String get engineHwdecGpuCopy => 'GPU 拷贝硬解';

  @override
  String get engineHwdecGpuDirect => 'GPU 直通硬解';

  @override
  String get engineHwdecSoftware => '纯软解 (CPU)';

  @override
  String get engineRenderProfileLabel => '流畅度与渲染档位';

  @override
  String get engineRenderSmooth => '极致流畅 (4K60)';

  @override
  String get engineRenderBalanced => '均衡画质 (推荐)';

  @override
  String get engineRenderCinema => '影院高画质';

  @override
  String get engineAndroidRendererLabel => 'Android 渲染后端（骁龙旗舰推荐自动 / gpu-next）';

  @override
  String get engineAndroidRendererAuto => '自动 (推荐)';

  @override
  String get engineAndroidRendererMediacodec => 'mediacodec 直出';

  @override
  String get enginePlaybackBackendLabel => '播放内核与真 HDR 硬件直出';

  @override
  String get enginePlaybackBackendAuto => '自动 (智能真 HDR / 杜比视界)';

  @override
  String get enginePlaybackBackendNativeHdrAndroid =>
      'Media3 硬件直出 (杜比视界 / 真 HDR)';

  @override
  String get enginePlaybackBackendNativeHdrPc => 'gpu-next 原生表面 (10-bit 真 HDR)';

  @override
  String get enginePlaybackBackendLibmpv => 'libmpv (ASS 特效字幕 / 着色器)';

  @override
  String get enginePlaybackBackendHint =>
      '自动模式下：Android 端采用 3 级杜比视界路由（Tier 3：屏幕与硬解支持当前 DV Profile 或 HDR10/HLG 且无 ASS/光盘时走 Media3 SurfaceView 直出；Tier 2：HDR10 屏幕走 Android libmpv HDR10 Vulkan SurfaceView；Tier 1：libmpv SDR 色调映射，老设备可选静态 P5 着色器回退）。桌面端：Windows 默认走 libmpv 纹理，HDR 屏幕播 DV P5 自动切 D3D11 原生 HDR10；macOS EDR 与 Linux Wayland (wp_color_management) 在系统 HDR/EDR 开启时自动直出真 HDR10。';

  @override
  String get engineHdrToneMappingLabel => 'HDR / 杜比视界 色调映射';

  @override
  String get engineHdrPassthrough => 'HDR 直出';

  @override
  String get engineHdrBrightnessLabel => 'HDR→SDR 亮度预设（改善普通显示器发灰偏暗）';

  @override
  String get engineHdrBrightNatural => '自然';

  @override
  String get engineHdrBrightBright => '明亮 (推荐)';

  @override
  String get engineHdrBrightVivid => '更亮';

  @override
  String get engineHdrBrightRaw => '原始映射';

  @override
  String get engineDemuxerCacheLabel => '解封装缓冲上限（推荐 4K 设为 150 MB）';

  @override
  String get engineLibassTitle => '原生 libass 特效字幕与内嵌字体渲染';

  @override
  String get engineLibassSubtitle =>
      '桌面端 GPU 原生渲染复杂番剧 ASS 屏幕字、卡拉 OK 特效与 MKV 内嵌字体';

  @override
  String get enginePassthroughLabel =>
      'HDMI / SPDIF 源码音频直通（含 Atmos / DTS:X / TrueHD）';

  @override
  String get enginePassthroughOff => '关闭 (PCM)';

  @override
  String get enginePassthroughAll => '全部直通';

  @override
  String get enginePassthroughDolby => '仅 Dolby';

  @override
  String get enginePassthroughDts => '仅 DTS';

  @override
  String get engineDebandTitle => '去色带滤镜 (Deband)';

  @override
  String get engineDebandSubtitle => '平滑低码率番剧暗部色阶断层（轻度增加 GPU 负载）';

  @override
  String get engineLoudnormTitle => '音频响度均衡 (Loudnorm)';

  @override
  String get engineLoudnormSubtitle => '自动平衡不同片源音量差异，防止爆炸声过响或人声过小';

  @override
  String get engineDeinterlaceLabel => '去隔行扫描 (Deinterlace)';

  @override
  String get engineDeinterlaceOff => '关闭';

  @override
  String get engineDeinterlaceAuto => '自动';

  @override
  String get engineDeinterlaceOn => '强制开启';

  @override
  String get engineCustomMpvLabel => '自定义 mpv.conf 原始参数（每行一条 key=value）';

  @override
  String engineCustomMpvSaved(int count) {
    return '已保存自定义 mpv.conf（有效项 $count 条）';
  }

  @override
  String get engineCustomMpvApplyBtn => '应用 mpv.conf';

  @override
  String get scrobblerTraktDeviceHint => '请在浏览器打开链接并输入上方设备码，然后点击「验证授权」。';

  @override
  String get scrobblerTraktAuthSuccessDetail => 'Trakt 设备码授权成功，访问令牌已加密存入系统钥匙串。';

  @override
  String get scrobblerTraktAuthSuccessSnack => 'Trakt 授权成功';

  @override
  String scrobblerTraktAuthFailed(String status) {
    return '授权已失效或被拒绝（$status），请重新发起。';
  }

  @override
  String scrobblerTraktAuthWaiting(String status) {
    return '等待确认中（状态：$status），请完成网页授权后再次点击验证。';
  }

  @override
  String get scrobblerOauthLinkedBadge => 'OAUTH 已授权';

  @override
  String get scrobblerCopyDeviceCodeTooltip => '复制设备码';

  @override
  String get scrobblerVerifyAuthBtn => '验证授权状态';

  @override
  String get scrobblerClearSimklBtn => '清除 Simkl';

  @override
  String get scrobblerTraktDeviceAuthBtn => 'Trakt 设备码授权';

  @override
  String get settingsSecretKeychainNote => '凭据仅加密写入本机系统钥匙串，永不回传前端或明文落盘。';

  @override
  String get settingsCatAppearance => '外观与 TV 模式';

  @override
  String get settingsCatLibrary => '片库与刮削源';

  @override
  String get settingsCatSync => '同步与观影记录';

  @override
  String get settingsCatPlayback => '播放与解码引擎';

  @override
  String get settingsCatAbout => '更新与关于';

  @override
  String get settingsMetadataTitle => '元数据刮削（免 Key 开箱可用）';

  @override
  String get settingsMetadataDesc =>
      '无需 API Key 即可开箱自动刮削：本地 NFO 优先，串联 Apple iTunes、TVMaze、Bangumi、AniList 与 IMDb；填写个人 TMDB Key 可进一步增强。';

  @override
  String get settingsAutoEnrichToggle => '扫库后自动免 Key 联网刮削';

  @override
  String get settingsSharedScanIndexToggle => 'NAS 共享扫描索引（.fira/index）';

  @override
  String get settingsTmdbDialogTitle => '配置 TMDB Key（可选增强）';

  @override
  String get settingsTmdbConfigured => 'TMDB 已配置';

  @override
  String get settingsTmdbKeyBtn => 'TMDB Key（可选）';

  @override
  String get settingsBangumiDialogTitle => '配置 Bangumi Token（可选）';

  @override
  String get settingsBangumiConfigured => 'Bangumi 已配置';

  @override
  String get settingsBangumiTokenBtn => 'Bangumi Token';

  @override
  String settingsReviewQueueBtn(int count) {
    return '待确认队列 ($count)';
  }

  @override
  String get settingsLibraryHealthSubtitle =>
      '检查重复版本、缺失海报、未匹配元数据、失效文件与蓝光原盘 BDMV 索引';

  @override
  String get settingsAboutSectionHeading => '关于与更新';

  @override
  String get discInvalidPathError =>
      '所选路径不是有效的蓝光原盘 (BDMV)、DVD (VIDEO_TS) 或 .iso 镜像';

  @override
  String get discSubtitleDvdMenu => 'DVD 原盘交互式菜单';

  @override
  String get discSubtitleBlurayIsoMenu => '蓝光 ISO 完整导航菜单';

  @override
  String get discSubtitleBlurayIsoMain => '蓝光 ISO 正片播放';

  @override
  String get discSubtitleBlurayBdjMenu => '蓝光完整导航菜单 (BD-J / HDMV)';

  @override
  String get discSubtitleBlurayHdmvMenu => '蓝光完整导航菜单 (HDMV)';

  @override
  String discBlurayOpenFailed(String error) {
    return '蓝光原盘解析失败：$error';
  }

  @override
  String get discPickerFolderTitle => '打开光盘文件夹（BDMV / VIDEO_TS）';

  @override
  String get discPickerFolderSubtitle => '支持蓝光 HDMV / BD-J 与 DVD 交互式鼠标/键盘菜单导航';

  @override
  String get discPickerIsoTitle => '打开光盘镜像文件 (.iso)';

  @override
  String get discPickerIsoSubtitle => '直接挂载 Blu-ray / DVD ISO 原盘菜单';

  @override
  String get dlnaUrlRequiredError =>
      '请输入 DLNA 设备描述 XML 地址（如 http://192.168.1.2:8200/rootDesc.xml）';

  @override
  String get dlnaDialogTitle => '浏览 DLNA / UPnP 媒体服务器';

  @override
  String get dlnaUrlFieldLabel => '设备描述 XML 地址';

  @override
  String get dlnaInspectBtn => '连接浏览';

  @override
  String get dlnaUpLevelTooltip => '返回上级目录';

  @override
  String get dlnaEmptyPrompt =>
      '输入局域网 DLNA / UPnP MediaServer 描述地址后即可浏览并直接串流播放。';

  @override
  String get dlnaFolderEmpty => '当前目录为空';

  @override
  String dlnaItemCount(int count) {
    return '$count 项';
  }

  @override
  String get localScanNoFoldersFound => '未检测到标准本机视频目录，请手动添加文件夹';

  @override
  String localScanDoneSummary(int folders, int added, int updated) {
    return '本机视频扫描完成：导入 $folders 个目录，新增 $added，更新 $updated';
  }

  @override
  String get localScanDialogTitle => '一键扫描本机视频';

  @override
  String localScanFolderVideoCount(String label, int count) {
    return '$label ($count 个视频)';
  }

  @override
  String localScanAlreadyAdded(String path) {
    return '已添加 · $path';
  }

  @override
  String localScanAddAndScanBtn(int count) {
    return '添加并扫描 ($count)';
  }

  @override
  String get openUrlDialogTitle => '打开链接 / 粘贴播放';

  @override
  String get openUrlDialogDesc =>
      '支持直链（MP4 / MKV / M3U8 / RTSP / RTMP）或视频网页链接（自动提取播放地址）。';

  @override
  String get openUrlFieldLabel => '媒体或网页 URL';

  @override
  String get openUrlPasteTooltip => '粘贴剪贴板';

  @override
  String get openUrlHeadersToggle => '自定义 HTTP 请求头（Referer / User-Agent，可选）';

  @override
  String get openUrlResolving => '解析中…';

  @override
  String get openUrlPlayNow => '立即播放';

  @override
  String get networkHostRequired => '请先填写服务器主机或 IP';

  @override
  String get networkNoSharesReturned => '未找到可用共享，请检查账号权限或手动输入';

  @override
  String networkSharesFound(int count) {
    return '已找到 $count 个共享，点击下方名称即可选中';
  }

  @override
  String get networkShareRequiredBeforeBrowse => '请先选择或填写共享名称后再浏览子文件夹';

  @override
  String get networkAddressRequired => '请先填写地址';

  @override
  String get networkTestSuccess => '连接成功！可以直接保存并扫描';

  @override
  String get networkServerAddressRequired => '请填写服务器地址';

  @override
  String get networkShareRequiredBeforeSave => '请先点击「获取共享列表」点选或填写共享名';

  @override
  String get networkDialogEditTitle => '编辑媒体源';

  @override
  String get networkDialogAddTitle => '添加网络媒体源';

  @override
  String get networkProtocolLabel => '协议类型';

  @override
  String get networkServerHostLabel => '服务器 IP 或主机名';

  @override
  String get networkServerUrlLabel => '服务器地址 URL';

  @override
  String get networkSmbHostHint => '192.168.1.10 或 nas.local';

  @override
  String get networkGuestAccess => '访客匿名访问';

  @override
  String get networkUsernameOptional => '用户名（可选）';

  @override
  String get networkPasswordSavedInKeychain => '密码已加密保存在系统钥匙串';

  @override
  String get networkReplacePasswordBtn => '修改密码';

  @override
  String get networkNewPasswordLabel => '新密码 / Token';

  @override
  String get networkOpenlistPasswordLabel => '密码或 API Token（写入系统钥匙串）';

  @override
  String get networkPasswordKeychainLabel => '密码（写入系统钥匙串）';

  @override
  String get networkSmbShareLabel => '共享文件夹名';

  @override
  String get networkNfsExportLabel => 'NFS 导出路径';

  @override
  String get networkFetchSharesBtn => '获取共享';

  @override
  String get networkFetchExportsBtn => '获取导出';

  @override
  String get networkSubfolderLabel => '子目录路径（留空为根目录）';

  @override
  String get networkBrowseFoldersBtn => '浏览文件夹';

  @override
  String get networkDisplayNameLabel => '显示名称（可选）';

  @override
  String get networkScanNowTitle => '保存后立即扫描入库';

  @override
  String get networkScanNowSubtitle => '取消勾选可仅保存源（按需浏览，适合超大网盘 / NAS 共享）';

  @override
  String get networkBackupUrlsTitle => '高级：备用/外网故障转移地址';

  @override
  String get networkBackupUrlsHint => '每行一个备用地址（如 Tailscale IP 或公网 WebDAV）';

  @override
  String get networkTestBtn => '测试连接';

  @override
  String get networkSaveAndScanBtn => '保存并扫描';

  @override
  String get networkSaveOnlyEditBtn => '仅保存修改';

  @override
  String get networkAddAndScanBtn => '添加并扫描';

  @override
  String get networkSaveOnlyAddBtn => '仅保存源';

  @override
  String get remotePickerTitle => '浏览并选择远端目录';

  @override
  String get remotePickerUpTooltip => '返回上一级';

  @override
  String get remotePickerListFailed => '读取目录失败';

  @override
  String get remotePickerNoSubfolders => '此目录没有更多子文件夹';

  @override
  String remotePickerVideoFilesCount(int count) {
    return '当前目录直属视频文件：$count 个';
  }

  @override
  String get remotePickerRootLabel => '根目录';

  @override
  String remotePickerUseFolderBtn(String path) {
    return '使用当前目录（$path）';
  }

  @override
  String get remoteBrowserUpTooltip => '上一级';

  @override
  String get remoteBrowserCannotBrowse => '无法浏览目录';

  @override
  String get remoteBrowserEmptyTitle => '目录为空';

  @override
  String get remoteBrowserEmptyBody => '没有找到子文件夹或视频文件。';

  @override
  String get remoteBrowserInLibBadge => '已入库';

  @override
  String sourcesAddFolderFailed(String error) {
    return '添加目录失败：$error';
  }

  @override
  String get sourcesScanNoNewVideos => '扫描完成：未发现新视频（请检查共享名、子目录或权限）';

  @override
  String sourcesScanSummary(int added, int updated) {
    return '扫描完成：新增 $added，更新 $updated';
  }

  @override
  String sourcesScanFailed(String error) {
    return '扫描失败：$error';
  }

  @override
  String sourcesAutoEnrichSummary(int matched, int pending) {
    return '免 Key 自动刮削完成：匹配 $matched，待确认 $pending';
  }

  @override
  String sourcesScanAllWithErrors(int added, int updated, int failed) {
    return '全部扫库完成：新增 $added，更新 $updated（$failed 个源出错）';
  }

  @override
  String sourcesScanAllSummary(int added, int updated) {
    return '全部扫库完成：新增 $added，更新 $updated';
  }

  @override
  String get sourcesDeleteDialogTitle => '删除媒体源？';

  @override
  String sourcesDeleteDialogBody(String name) {
    return '确定移除「$name」吗？该媒体源及其已索引的片库条目将被移除（不会删除 NAS 或本地原始文件）。';
  }

  @override
  String get sourcesDeleteConfirmBtn => '删除源';

  @override
  String get sourcesCoreUnavailableTitle => '原生媒体引擎未加载，无法添加或扫描 NAS 源';

  @override
  String get sourcesAutoEnrichingLabel => '正在免 Key 自动刮削海报…';

  @override
  String get sourcesAutoScanLocalBtn => '一键扫描本机视频';

  @override
  String get sourcesOpenUrlBtn => '打开链接播放';

  @override
  String get sourcesOpenDiscBtn => '打开光盘 (蓝光 / DVD / ISO)';

  @override
  String get sourcesBrowseDlnaBtn => '浏览 DLNA';

  @override
  String get sourcesScanAllBtn => '全部扫库';

  @override
  String get sourcesDiscoveredLanTitle => '局域网发现的服务';

  @override
  String get sourcesNeverScanned => '尚未扫描';

  @override
  String sourcesLastScanned(String timestamp) {
    return '上次扫描 $timestamp';
  }

  @override
  String get sourcesScanningBadge => '扫描中';

  @override
  String sourcesLastScanError(String error) {
    return '上次扫描出错: $error';
  }

  @override
  String get sourcesActionBrowsePlay => '浏览文件并直接播放';

  @override
  String get sourcesActionEdit => '编辑源配置';

  @override
  String get sourcesActionDelete => '删除源';

  @override
  String get localScanPermissionRequired => '需要本机视频读取权限才能自动发现文件夹';

  @override
  String get homeOpenUrlShort => '打开链接';

  @override
  String get homeOpenDiscShort => '打开光盘';

  @override
  String get homeCustomize => '自定义首页';

  @override
  String get homeCustomizeTitle => '自定义首页栏目';

  @override
  String get homeCustomizeSubtitle => '拖动调整顺序，开关控制显示或固定自定义片单';

  @override
  String get homeCustomizeReset => '恢复默认';

  @override
  String get homeShelfHeroBanner => '顶部推荐横幅';

  @override
  String get homeShelfNextUp => '接下来看';

  @override
  String get homeNextUpBadge => '待播剧集';

  @override
  String get homeShelfFavorites => '我的收藏';

  @override
  String get homeShelfUnwatched => '未观看';

  @override
  String get homeShelfTopRated => '高分精选';

  @override
  String get homeShelfPinnedCollection => '固定片单';

  @override
  String get homeShelfUnpin => '取消固定';

  @override
  String get homePinCollectionsHeading => '固定片单到首页';

  @override
  String get mediaMetadataUpdated => '已自动更新海报与元数据';

  @override
  String get mediaMatchesFoundReview => '已找到候选匹配，请前往待确认队列查看';

  @override
  String get mediaAddedToPendingReview => '已写入待确认候选队列';

  @override
  String get mediaNoMatchingMetadata => '未找到更高置信度的匹配';

  @override
  String get mediaPlaybackUnavailable => '当前媒体暂无可用播放源';

  @override
  String mediaPlaybackOpenFailed(String error) {
    return '无法打开播放源：$error';
  }

  @override
  String get libraryAnime => '番剧';

  @override
  String get libraryScrapeMetadata => '刮削元数据';

  @override
  String libraryPendingCount(int count) {
    return '待确认 ($count)';
  }

  @override
  String libraryEnrichBatchSummary(int applied, int pending, int unmatched) {
    return '刮削完成：自动匹配 $applied，待确认 $pending，未命中 $unmatched';
  }

  @override
  String get libraryHideWatched => '隐藏已看';

  @override
  String get libraryFavoritesOnly => '仅收藏';

  @override
  String get libraryAllGenres => '全部类型';

  @override
  String get libraryGenre => '类型';

  @override
  String get libraryYear => '年份';

  @override
  String get libraryAllYears => '全部年份';

  @override
  String get libraryYearClassic => '1999 及以前';

  @override
  String get librarySortRecentMenu => '按最近添加';

  @override
  String get librarySortRatingMenu => '按评分最高';

  @override
  String get librarySortYearMenu => '按年份排序';

  @override
  String get librarySortTitleMenu => '按标题排序';

  @override
  String get librarySortRecent => '最近添加';

  @override
  String get librarySortRating => '评分';

  @override
  String get librarySortTitle => '标题';

  @override
  String get librarySortAscTooltip => '升序（点击切换降序）';

  @override
  String get librarySortDescTooltip => '降序（点击切换升序）';

  @override
  String get librarySwitchToListTooltip => '切换列表视图';

  @override
  String get librarySwitchToGridTooltip => '切换海报网格';

  @override
  String get libraryViewList => '列表';

  @override
  String get libraryViewGrid => '网格';

  @override
  String get libraryDensityCompact => '紧凑';

  @override
  String get libraryDensityStandard => '标准';

  @override
  String get libraryDensityLarge => '大图';

  @override
  String get libraryNoFilteredTitle => '没有符合当前筛选条件的影片';

  @override
  String get libraryNoFilteredBody => '尝试取消部分类型、年份、分辨率、HDR 或观看状态筛选条件';

  @override
  String get libraryClearFilters => '清除筛选';

  @override
  String get libraryLoadMore => '加载更多';

  @override
  String get mediaActionAddToFavorites => '加入收藏';

  @override
  String get mediaActionRemoveFromFavorites => '取消收藏';

  @override
  String get mediaActionFavorite => '收藏';

  @override
  String get mediaActionFavorited => '已收藏';

  @override
  String get mediaActionUnfavorite => '取消收藏';

  @override
  String get mediaActionMarkWatched => '标记为已看';

  @override
  String get mediaActionMarkUnwatched => '标记为未看';

  @override
  String get mediaActionFixMatch => '手动匹配';

  @override
  String get mediaActionEditMetadata => '编辑元数据';

  @override
  String get mediaActionMediaInfo => '媒体规格';

  @override
  String get mediaActionRefreshMetadata => '重新刮削';

  @override
  String get mediaActionWriteNfo => '写回 NFO';

  @override
  String get mediaActionStartOver => '从头播放';

  @override
  String get mediaActionMore => '更多操作';

  @override
  String get mediaActionDownloadSeason => '下载整季';

  @override
  String get mediaSnackAddedFavorites => '已加入收藏';

  @override
  String get mediaSnackRemovedFavorites => '已取消收藏';

  @override
  String get mediaSnackMarkedWatched => '已标记为已看';

  @override
  String get mediaSnackMarkedUnwatched => '已标记为未看';

  @override
  String mediaSnackMatched(String title, String provider, String id) {
    return '已绑定匹配：$title ($provider $id)';
  }

  @override
  String get mediaSnackMetadataSaved => '已保存元数据更改';

  @override
  String mediaDetailEpisodesCount(int count) {
    return '共 $count 集';
  }

  @override
  String mediaDetailVersionChip(String label) {
    return '版本: $label';
  }

  @override
  String mediaDetailAudioChip(String label) {
    return '音轨: $label';
  }

  @override
  String mediaDetailSubChip(String label) {
    return '字幕: $label';
  }

  @override
  String get mediaRuntimeLessThanMin => '< 1 分钟';

  @override
  String mediaRuntimeHoursMins(int hours, int mins) {
    return '$hours 小时 $mins 分钟';
  }

  @override
  String mediaRuntimeHours(int hours) {
    return '$hours 小时';
  }

  @override
  String mediaRuntimeMins(int mins) {
    return '$mins 分钟';
  }

  @override
  String get mediaDetailSelectVersion => '选择播放版本';

  @override
  String get mediaDetailOfflinePreviewUnavailable => '当前未检测到可用播放源（离线/预览模式）';

  @override
  String mediaDetailResolveFailed(String error) {
    return '无法解析播放地址：$error';
  }

  @override
  String mediaDetailMarkedSeasonWatched(int count) {
    return '已标记本季 $count 集为已观看';
  }

  @override
  String mediaDetailMarkedSeasonUnwatched(int count) {
    return '已标记本季 $count 集为未观看';
  }

  @override
  String mediaDetailNfoExists(String path) {
    return 'NFO 已存在，已跳过：$path';
  }

  @override
  String get mediaDetailNfoOverwrite => '覆盖写入';

  @override
  String mediaDetailNfoWritten(String path) {
    return '已写回 NFO：$path';
  }

  @override
  String mediaDetailNfoFailed(String error) {
    return '写回 NFO 失败：$error';
  }

  @override
  String get mediaDetailSpecials => '特别篇';

  @override
  String mediaDetailSeasonNumber(int season) {
    return '第 $season 季';
  }

  @override
  String mediaDetailSeasonMeteredBlocked(int queued) {
    return '当前为移动网络，仅 Wi-Fi 下载已阻止整季缓存（已入队 $queued 集）';
  }

  @override
  String mediaDetailSeasonDownloadFailed(String error) {
    return '整季下载失败：$error';
  }

  @override
  String mediaDetailSeasonDownloadQueued(int queued, String seasonTag) {
    return '已将$seasonTag共 $queued 集加入离线下载队列';
  }

  @override
  String get mediaDetailNoUnwatchedPreload => '没有待缓存的未观看剧集';

  @override
  String mediaDetailPreloadQueued(int queued) {
    return '已加入 $queued 集到离线缓存队列';
  }

  @override
  String get mediaDetailMeteredBlocked => '当前为移动网络，仅 Wi-Fi 下载已阻止缓存';

  @override
  String mediaDetailPreloadFailed(String error) {
    return '预缓存剧集失败：$error';
  }

  @override
  String get mediaDetailOverview => '剧情简介';

  @override
  String get mediaDetailShowLess => '收起简介';

  @override
  String get mediaDetailShowMore => '展开全部';

  @override
  String get mediaDetailEpisodesHeading => '分集列表';

  @override
  String get mediaDetailPreloadNext3 => '预缓存未看下 3 集';

  @override
  String get mediaDetailMarkSeasonWatched => '标记整季已看';

  @override
  String get mediaDetailMarkSeasonUnwatched => '标记整季未看';

  @override
  String get mediaDetailNoEpisodes => '暂未扫描到分集文件';

  @override
  String get mediaDetailMoreLikeThis => '相似推荐';

  @override
  String get mediaDetailStreamsHeading => '媒体轨道与字幕';

  @override
  String get mediaDetailVideoStreams => '视频轨';

  @override
  String get mediaDetailAudioStreams => '音轨';

  @override
  String mediaDetailContainerSize(String container, String size) {
    return '容器：$container · $size';
  }

  @override
  String get editMetaTitleEmptyError => '标题不能为空';

  @override
  String get editMetaInvalidYearError => '请输入有效年份（1888–2100）';

  @override
  String get editMetaInvalidRatingError => '评分需在 0.0 至 10.0 之间';

  @override
  String get editMetaInvalidTmdbError => 'TMDB ID 必须为正整数';

  @override
  String get editMetaInvalidImdbError => 'IMDb ID 格式无效（例如 tt1375666）';

  @override
  String get editMetaInvalidBangumiError => 'Bangumi ID 必须为正整数';

  @override
  String get editMetaWillBeCleared => '保存时将清除';

  @override
  String get editMetaOriginalTitle => '原始标题';

  @override
  String get editMetaRatingLabel => '评分 (0.0–10.0)';

  @override
  String get editMetaExternalIds => '外部数据库 ID';

  @override
  String get editMetaExternalIdsHint => '留空将保留现有 ID；勾选“清除”可解绑对应 ID。';

  @override
  String get editMetaSaveChanges => '保存更改';

  @override
  String get fixMatchInvalidYearError => '请输入 4 位有效年份（例如 2024）';

  @override
  String get fixMatchInvalidIdError =>
      '无效的 ID 格式：请输入 TMDB / Bangumi 数字 ID 或 IMDb tt 编号';

  @override
  String get fixMatchDialogTitle => '手动修正匹配';

  @override
  String get fixMatchSearchTitleTab => '搜索片名';

  @override
  String get fixMatchDirectIdTab => '指定 ID';

  @override
  String get fixMatchTitleField => '影片或剧集名称';

  @override
  String get fixMatchNoCandidates =>
      '未找到匹配候选，可切换到「指定 ID」直接输入 TMDB / Bangumi / IMDb 编号';

  @override
  String get fixMatchSearchPrompt => '输入更准确的片名和年份后点击「搜索」，或切换到「指定 ID」直接绑定';

  @override
  String get fixMatchBindMatch => '绑定匹配';

  @override
  String get fixMatchMetadataSource => '选择数据源';

  @override
  String get fixMatchPasteIdLabel => '输入或粘贴 TMDB / Bangumi / IMDb ID';

  @override
  String get fixMatchIdHelperText =>
      '支持直接粘贴数字 ID、tt1375666 或 TMDB / Bangumi / IMDb 详情页链接。';

  @override
  String get fixMatchBindAndRefresh => '绑定并刷新元数据';

  @override
  String get mediaInfoPathCopied => '已复制文件路径';

  @override
  String get mediaInfoTitle => '媒体技术规格';

  @override
  String mediaInfoVideoCount(int count) {
    return '视频轨 ($count)';
  }

  @override
  String mediaInfoAudioCount(int count) {
    return '音轨 ($count)';
  }

  @override
  String mediaInfoVersionsCount(int count) {
    return '文件与版本 ($count)';
  }

  @override
  String get mediaInfoFileSpec => '文件信息';

  @override
  String get mediaInfoActiveBadge => '当前版本';

  @override
  String get mediaInfoCopied => '已复制';

  @override
  String get mediaInfoCopyPath => '复制路径';

  @override
  String mediaInfoSubtitlesCount(int count) {
    return '字幕轨 ($count)';
  }

  @override
  String get mediaInfoNoSubtitles => '暂未检测到内嵌或外挂字幕';

  @override
  String get mediaInfoExternalBadge => '外挂';

  @override
  String get mediaInfoEmbeddedBadge => '内嵌';

  @override
  String get downloadsNoWatchedToClean => '没有可清理的已观看离线缓存';

  @override
  String downloadsCleanedCount(int count) {
    return '已清理 $count 个已观看离线缓存';
  }

  @override
  String get downloadsMeteredResumeBlocked =>
      '当前为计量/蜂窝网络且已开启「仅 Wi-Fi 下载」，无法继续。请连接 Wi-Fi 或关闭该开关。';

  @override
  String get downloadsMeteredPausedNotice =>
      '当前为计量/蜂窝网络，已因「仅 Wi-Fi 下载」暂停。连接 Wi-Fi 或关闭该开关后可继续。';

  @override
  String get downloadsWifiOnlyToggle => '仅在 Wi-Fi 下离线下载';

  @override
  String get downloadsCleanWatchedBtn => '清理已看缓存';

  @override
  String get downloadsAutoCleanWatchedToggle => '看完后自动清理缓存';

  @override
  String get downloadsAutoDownloadLabel => '自动缓存未看集数';

  @override
  String downloadsAutoDownloadNextCount(int count) {
    return '后续 $count 集';
  }

  @override
  String get downloadsFilterActive => '下载中';

  @override
  String get downloadsFilterCompleted => '已完成';

  @override
  String get searchCollectionsSection => '片单';

  @override
  String searchPersonCreditsCount(int count) {
    return '$count 部作品';
  }

  @override
  String get searchRecentTitle => '最近搜索';

  @override
  String searchAllCount(int count) {
    return '全部 ($count)';
  }

  @override
  String get subtitleColorWhite => '纯白';

  @override
  String get subtitleColorWarmYellow => '暖黄';

  @override
  String get subtitleColorCyan => '影院青';

  @override
  String get subtitleColorAmber => '琥珀焰';

  @override
  String get subtitleAssOverrideNo => '保持原样式';

  @override
  String get subtitleAssOverrideScale => '仅缩放字号';

  @override
  String get subtitleAssOverrideForce => '强制覆盖';

  @override
  String get subtitleFontFamilyLabel => '字幕字体 (sub-font)';

  @override
  String get subtitleFontDefault => '系统默认';

  @override
  String get subtitleShadowOffset => '阴影偏移';

  @override
  String get subtitleAssOverrideLabel => 'ASS 特效样式覆盖 (sub-ass-override)';

  @override
  String get playerSettingsTitle => '画质 · 4K HDR 与解码设置';

  @override
  String get playerSettingsAndroidRendererReopen => 'Android 渲染后端（重新打开视频生效）';

  @override
  String get playerSettingsAspectFit => '画面比例填充';

  @override
  String playerSettingsResetZoom(int pct) {
    return '重置缩放 ($pct%)';
  }

  @override
  String get playerSettingsAspectRatio => '画面纵横比 (mpv aspect)';

  @override
  String get playerSettingsPrevFrame => '上一帧 (,)';

  @override
  String get playerSettingsNextFrame => '下一帧 (.)';

  @override
  String get playerSettingsShadersLabel => 'Anime4K / GLSL 超分着色器';

  @override
  String get playerSettingsCustomGlsl => '导入 .glsl';

  @override
  String get playerSettingsShaderBypass4k => '仅对 ≤1080p 视频自动开启（4K 自动旁路）';

  @override
  String get playerSettingsPictureEq => '画面色彩均衡器 (Picture EQ)';

  @override
  String get playerSettingsBrightness => '亮度';

  @override
  String get playerSettingsContrast => '对比度';

  @override
  String get playerSettingsSaturation => '饱和度';

  @override
  String get playerSettingsGamma => '伽马';

  @override
  String get playerSettingsHue => '色调';

  @override
  String get playerSettingsAudioSync => '音画同步偏移';

  @override
  String get playerSettingsSubtitleSync => '字幕时间微调';

  @override
  String get playerSettingsCustomizeSubtitle => '字幕外观定制（字号 / 描边 / 背景 / 预览）';

  @override
  String get playerVideoFitContain => '原始比例';

  @override
  String get playerVideoFitCover => '铺满裁剪';

  @override
  String get playerVideoFitFill => '拉伸全屏';

  @override
  String get playerAspectFill => '拉伸填充';

  @override
  String get playerOsdDiscMenu => '光盘菜单 (Ctrl+M)';

  @override
  String get playerOsdChapters => '章节导航';

  @override
  String get playerOsdDanmakuShortcut => '弹幕 (D)';

  @override
  String get playerOsdDanmaku => '弹幕设置';

  @override
  String get playerOsdScreenshotShortcut => '截图 (F12)';

  @override
  String get playerOsdScreenshot => '画面截图';

  @override
  String get playerOsdProControlsFull => 'A-B 复读 / 旋转 / 音频增益';

  @override
  String get playerOsdProControls => 'A-B 复读 / 旋转 / 增益';

  @override
  String get playerOsdMiniWindow => '置顶小窗';

  @override
  String get playerOsdPip => '画中画 (PiP)';

  @override
  String get playerOsdVideoShaders => '4K HDR / Anime4K 与解码设置';

  @override
  String get playerOsdVideoDecoder => '画质与解码';

  @override
  String get playerOsdStatsHudShortcut => '媒体信息 HUD (I / Tab)';

  @override
  String get playerOsdStatsHud => '媒体信息 HUD';

  @override
  String get playerOsdLockScreenShortcut => '锁定屏幕 (L)';

  @override
  String get playerOsdLockScreen => '锁定屏幕';

  @override
  String get playerOsdMore => '更多功能';

  @override
  String get playerOsdSkipOp => '+85s 跳过片头';

  @override
  String get playerOsdFitToScreen => '切换原始比例';

  @override
  String get playerOsdCropToFill => '铺满裁剪';

  @override
  String get playerOsdFullscreenShortcut => '全屏 (F)';

  @override
  String get playerOsdExitFullscreenShortcut => '退出全屏 (F)';

  @override
  String get playerTrackDefault => '默认';

  @override
  String get playerTrackForced => '强制';

  @override
  String get playerLangAutoLocale => '自动（跟随应用）';

  @override
  String get playerLangOriginal => '原声默认';

  @override
  String get playerSubtitlesOff => '字幕已关闭';

  @override
  String playerRemoteJump(String text) {
    return '跳转 $text';
  }

  @override
  String get playerOnlineSubtitleLoaded => '在线字幕已挂载';

  @override
  String get playerDiscFallbackTitle => '原盘交互菜单启动失败，已回退正片播放';

  @override
  String get playerDiscFallbackSubtitle => '可在设置检查蓝光菜单环境，或点右上角光盘图标切换标题与章节';

  @override
  String playerPlaybackError(String error) {
    return '播放出错: $error';
  }

  @override
  String get playerErrorExit => '退出';

  @override
  String get engineLibassAndroidHint => 'Android：/system/fonts 与内嵌字体';

  @override
  String get enginePreferredAudioLang => '首选音轨语言';

  @override
  String get enginePreferredSubLang => '首选字幕语言';

  @override
  String get engineAutoForcedSubTitle => '自动选择强制字幕';

  @override
  String get engineAutoForcedSubSubtitle => '音轨与首选语言一致时自动启用强制/屏幕字字幕';

  @override
  String get enginePreferSdhTitle => '优先选择听障字幕 (SDH / CC)';

  @override
  String get enginePreferSdhSubtitle => '有可用轨道时优先选择带音效描述的听障字幕 (SDH/CC)';

  @override
  String get engineRememberSpeedTitle => '记住播放倍速';

  @override
  String get engineRememberSpeedSubtitle => '在不同视频与剧集间自动恢复上次使用的播放倍速';

  @override
  String get scrobblerTraktClientSecret => 'Trakt Client Secret';

  @override
  String get scrobblerSimklClientId => 'Simkl Client ID';

  @override
  String get scrobblerSimklAccessToken => 'Simkl Access Token';

  @override
  String get scrobblerTraktSyncHistoryBtn => '同步 Trakt 观看记录';

  @override
  String scrobblerTraktSyncSummary(int pulled, int matched, int updated) {
    return 'Trakt 同步完成：拉取 $pulled 条，匹配 $matched 条，更新 $updated 条';
  }

  @override
  String get syncAutoSyncTitle => '启动、切回前台与停止播放时自动同步';

  @override
  String get syncAutoSyncSubtitle => '开启同步后静默运行（30 秒冷却防抖）';

  @override
  String get syncAutoSyncRunning => '正在后台自动同步…';

  @override
  String syncAutoSyncError(String error) {
    return '自动同步出错：$error';
  }

  @override
  String syncAutoSyncLast(String time) {
    return '上次自动同步：$time';
  }

  @override
  String get sourcesSpeedTest => '网络测速';

  @override
  String get sourcesScanModeLabel => '扫描模式';

  @override
  String get sourcesChangeScanModeTooltip => '切换扫描模式';

  @override
  String get sourcesScanModeAll => '扫描全部';

  @override
  String get sourcesScanModeSelected => '指定目录';

  @override
  String get sourcesScanModeBrowseOnly => '仅浏览';

  @override
  String get sourcesScanModeBrowseOnlyLong => '仅按需浏览（不自动扫库）';

  @override
  String sourcesScanModeChanged(String name, String mode) {
    return '「$name」扫描模式已设为：$mode';
  }

  @override
  String speedTestDialogTitle(String name) {
    return '网络测速 · $name';
  }

  @override
  String get speedTestBenchmarking => '正在测试连续读取吞吐速率…';

  @override
  String get speedTestReadinessRemux4k => '畅享 4K HDR 原盘 (>= 100 Mbps)';

  @override
  String get speedTestReadinessStream4k => '流畅 4K 串流 (>= 35 Mbps)';

  @override
  String get speedTestReadinessHd1080p => '流畅 1080p 高清 (>= 12 Mbps)';

  @override
  String get speedTestReadinessLow => '带宽偏低 (< 12 Mbps)';

  @override
  String get speedTestFirstByteLatency => '首字节延迟';

  @override
  String get speedTestSampleSize => '测试样本大小';

  @override
  String get speedTestElapsedTime => '总耗时';

  @override
  String get speedTestTestedPath => '测试文件';

  @override
  String get speedTestRunAgain => '重新测速';

  @override
  String get serverRemoteUrlLabel => '外网 / Tailscale 地址（可选）';

  @override
  String serverBackupUrlLabel(int index) {
    return '备用地址 #$index';
  }

  @override
  String get serverRemoveUrlTooltip => '移除地址';

  @override
  String get serverAddUrlBtn => '添加更多内外网切换地址';

  @override
  String get connectRoleDesktop => '桌面端';

  @override
  String get connectRoleTablet => '平板';

  @override
  String get connectRoleTv => '电视';

  @override
  String get connectRoleMobile => '手机';

  @override
  String get connectRemoteTouchpad => '触控板';

  @override
  String get connectRemoteDpad => '方向盘';

  @override
  String get connectRemoteTouchpadHint => '单击：播放/暂停 · 滑动：进度/音量 · 双击：全屏';

  @override
  String get connectRemoteFullscreen => '全屏';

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
  String get connectRemoteMenuInfo => '菜单 / 信息';

  @override
  String get connectRemoteNextTrack => '切换音轨';

  @override
  String get connectRemoteSubtitle => '字幕';

  @override
  String get connectRemoteCycle => '轮换';

  @override
  String get connectRemoteToggle => '切换';

  @override
  String get connectRemoteKeyboard => '键盘';

  @override
  String get connectRemoteJumpText => '跳转 / 输入';

  @override
  String get connectRemoteSwitchDevice => '切换目标设备';

  @override
  String get connectRemotePrevEpisode => '上一集';

  @override
  String get connectRemoteNextEpisode => '下一集';

  @override
  String get connectRemotePrevious => '上一个';

  @override
  String get connectRemoteNext => '下一个';

  @override
  String get connectRemoteRewind10 => '快退 10 秒';

  @override
  String get connectRemoteForward30 => '快进 30 秒';

  @override
  String get connectRemoteMute => '静音';

  @override
  String get connectRemoteVolDown => '降低音量';

  @override
  String get connectRemoteVolUp => '提高音量';

  @override
  String get connectRemoteKeyboardTitle => '远程键盘与时间跳转';

  @override
  String get connectRemoteKeyboardLabel => '时间戳（如 12:30）或文本';

  @override
  String get connectRemoteKeyboardHint => '12:30、1:05:00 或搜索关键词';

  @override
  String get connectRemoteSend => '发送';

  @override
  String get connectRemoteAudioTrack => '音轨';

  @override
  String connectRemoteVolumeHint(int pct) {
    return '音量 $pct%';
  }

  @override
  String connectRemoteSpeedHint(String speed) {
    return '倍速 $speed';
  }

  @override
  String connectRemoteSeekHint(String time) {
    return '跳转 $time';
  }

  @override
  String connectRemoteSentHint(String text) {
    return '已发送：$text';
  }

  @override
  String get connectRemotePhoneRemote => '手机遥控器';

  @override
  String get connectRemoteFullScreenPad => '全屏遥控器';

  @override
  String connectRemoteOnScreen(String title) {
    return '正在播放 · $title';
  }

  @override
  String get connectRemotePanelSubtitle => '触控板 · 方向盘 · 影院播控';

  @override
  String get connectRemoteQuickPlayPause => '快速播放 / 暂停';

  @override
  String connectRemoteInputReceived(String text) {
    return '收到遥控输入：$text';
  }

  @override
  String get engineBackgroundAudioTitle => '后台音频播放';

  @override
  String get engineBackgroundAudioSubtitle => '切出应用后保持音频继续播放，并支持锁屏、蓝牙与系统媒体播控';

  @override
  String get engineAfrTitle => '24p 自动帧率匹配（AFR）';

  @override
  String get engineAfrSubtitle =>
      '自动将屏幕刷新率匹配至影片帧率（如 23.976fps → 47.95/24Hz），消除 3:2 下拉抖动';

  @override
  String get engineAfrAllowNonSeamlessTitle => '允许非无缝刷新率切换';

  @override
  String get engineAfrAllowNonSeamlessSubtitle => '切换显示模式时可能导致 HDMI 或屏幕短暂黑屏闪烁';

  @override
  String get playerTabletopMode => '桌面悬停模式';

  @override
  String get playerExitTabletopMode => '退出桌面悬停模式';

  @override
  String get playerVideoFitCropShort => '裁切';

  @override
  String get playerTabletopPictureEq => '画面均衡';

  @override
  String get playerTabletopResetEq => '重置均衡';

  @override
  String get playerTabletopNoAudioTracks => '当前无可选音轨';

  @override
  String get playerTabletopNoChapters => '当前影片未包含章节信息';

  @override
  String get playerTabletopSingleVideo => '当前为单集/电影播放';

  @override
  String get serverDirectModeTitle => '直连模式（零扫库）';

  @override
  String get serverDirectModeBadge => '零扫库';

  @override
  String get serverDirectModeSubtitle =>
      '专为大型 Jellyfin/Emby/Plex 媒体库设计，免本地扫库即时在线浏览与搜索';

  @override
  String get serverAddBrowse => '添加并直连浏览';

  @override
  String get sourcesScanModeDirect => '直连模式';

  @override
  String get sourcesBrowseDirectBtn => '直连浏览';

  @override
  String get sourcesSavedSourcesHeading => '已保存媒体源';

  @override
  String get sourcesQuickMenuBadge => '快捷菜单';

  @override
  String get sourcesDirectModeHint => '在线零扫库 · 无需本地扫描索引';

  @override
  String directSearchHint(String name) {
    return '直连搜索 $name...';
  }

  @override
  String get directClearSearch => '清空搜索';

  @override
  String get directConnectedTitle => '已进入直连模式';

  @override
  String get directConnectedSubtitle => '选择上方媒体库或输入关键词，实时浏览服务器内容。';

  @override
  String directResultsCount(int count) {
    return '$count 条结果';
  }

  @override
  String directItemsCount(int count) {
    return '$count 项内容';
  }

  @override
  String get directSortBy => '排序方式';

  @override
  String get directSortTitleAsc => '标题 A–Z';

  @override
  String get directSortTitleDesc => '标题 Z–A';

  @override
  String directNoMatchingItems(String name) {
    return '在 $name 中未找到匹配内容';
  }

  @override
  String get directNoItemsInView => '当前视图暂无内容';

  @override
  String get directLoading => '加载中...';

  @override
  String get directServerRequestFailed => '服务器请求失败';

  @override
  String get directItemFallbackTitle => '直连项目';

  @override
  String directUpdateWatchedFailed(String error) {
    return '更新已看状态失败：$error';
  }

  @override
  String directUpdateFavoriteFailed(String error) {
    return '更新收藏状态失败：$error';
  }

  @override
  String directStartPlaybackFailed(String error) {
    return '无法启动播放：$error';
  }

  @override
  String get directWatchedBadge => '已看';

  @override
  String directChaptersCount(int count) {
    return '$count 个章节';
  }

  @override
  String get directIntroSkipBadge => '跳过片头';

  @override
  String directResumeAt(String time) {
    return '续播 · $time';
  }

  @override
  String directPlayEpisode(String code) {
    return '播放 $code';
  }

  @override
  String directResumeEpisodeAt(String code, String time) {
    return '续播 $code · $time';
  }

  @override
  String get directRemoveFavorite => '取消收藏';

  @override
  String get directReadMore => '展开全部';

  @override
  String get directMediaTracks => '媒体轨道';

  @override
  String get directPlayEpisodeTooltip => '播放此集';

  @override
  String get directLoadItemFailed => '加载项目详情失败';

  @override
  String get navCompactRail => '收起侧栏';

  @override
  String get navExpandRail => '展开侧栏';

  @override
  String get navOpenUrlShortcut => '打开链接 (Ctrl+U)';

  @override
  String get navToolsTooltip => '工具';

  @override
  String get workbenchTitle => '影片识别工作台';

  @override
  String get workbenchSubtitle => '智能解析 NAS / 网盘命名、精准匹配元数据并导出 Kodi/TMM .nfo';

  @override
  String get workbenchSourceLabel => '媒体源';

  @override
  String get workbenchAllSources => '全部媒体源';

  @override
  String get workbenchFilterUnmatched => '未识别';

  @override
  String get workbenchFilterPendingReview => '待确认';

  @override
  String get workbenchFilterMissingPoster => '缺失海报';

  @override
  String get workbenchFilterAll => '全部';

  @override
  String get workbenchStatusMatched => '已匹配';

  @override
  String get workbenchSmartAutoScrape => '一键智能刮削';

  @override
  String get workbenchBatchExportNfo => '批量导出 .nfo';

  @override
  String get workbenchWriteNfoToggle => '同时写入 .nfo';

  @override
  String get workbenchExportNfo => '导出 .nfo';

  @override
  String get workbenchAccept => '采纳';

  @override
  String get workbenchDismiss => '忽略候选';

  @override
  String get workbenchPickMatch => '手动识别';

  @override
  String get workbenchOpenButton => '打开识别工作台';

  @override
  String get workbenchEmpty => '当前筛选下没有需要修正识别的影片';

  @override
  String workbenchSmartScrapeSummary(
    int processed,
    int autoApplied,
    int pendingReview,
    int noMatch,
  ) {
    return '智能刮削完成：已处理 $processed，自动匹配 $autoApplied，待确认 $pendingReview，未命中 $noMatch';
  }

  @override
  String workbenchSmartScrapeNfoSuffix(int count) {
    return '，写入 $count 份 .nfo';
  }

  @override
  String workbenchBatchNfoSummary(
    int written,
    int skipped,
    int episodesWritten,
    int artworkWritten,
  ) {
    return '批量导出 .nfo 完成：写入 $written，跳过 $skipped，分集 $episodesWritten，海报/背景 $artworkWritten';
  }

  @override
  String workbenchMatchApplied(String title) {
    return '已应用匹配：$title';
  }

  @override
  String workbenchMatchUpdated(String title) {
    return '已更新匹配：$title';
  }

  @override
  String workbenchExportedNfo(String path) {
    return '已导出 .nfo：$path';
  }

  @override
  String get fixMatchApplyToSeries => '应用到整部剧集';

  @override
  String get fixMatchWriteNfoArtwork => '同时写入 Kodi/TMM .nfo 与海报';

  @override
  String get healthBatchScrapeAll => '一键批量刮削';

  @override
  String healthBatchScrapeDone(
    int autoApplied,
    int pendingReview,
    int noMatch,
  ) {
    return '批量刮削完成：自动匹配 $autoApplied，待确认 $pendingReview，未命中 $noMatch';
  }

  @override
  String healthReviewQueueCount(int count) {
    return '待确认队列 ($count)';
  }

  @override
  String get officialPluginsHeaderTitle => '官方模块化插件';

  @override
  String get officialPluginsHeaderSubtitle => '默认全部关闭 · 保持纯净本地与 NAS 影院核心';

  @override
  String get officialPluginTagOfficial => '官方';

  @override
  String get officialPluginStatusOn => '已启用';

  @override
  String get officialPluginStatusOff => '默认关闭';

  @override
  String get officialPluginOnlineAnimeTitle => '在线番剧（Kazumi 规则）';

  @override
  String get officialPluginOnlineAnimeDesc =>
      '解锁在线番剧标签页与用户自备 Kazumi JSON 规则引擎（零内置片源）。';

  @override
  String get officialPluginIptvTitle => 'IPTV 直播电视';

  @override
  String get officialPluginIptvDesc =>
      '解锁直播标签页，支持用户自备 M3U/M3U8 列表与 XMLTV 节目单（零内置频道）。';

  @override
  String get officialPluginNsfwTitle => 'NSFW 在线元数据与私密库（Peach + MHTI）';

  @override
  String get officialPluginNsfwDesc =>
      '解锁番号/里番元数据、可选 TMDB R18 / 自定义后端、封面裁剪与私密库隔离（零内置内容）。';

  @override
  String get officialPluginConfigure => '配置';

  @override
  String get officialPluginOpenVault => '打开隐私片库';

  @override
  String get officialPluginTagBlur => '缩略图模糊';

  @override
  String get officialPluginTagPin => 'PIN 锁';

  @override
  String get officialPluginNsfwEnabledSnack => '已启用官方 NSFW 元数据与私密库插件';

  @override
  String get officialPluginNsfwDisabledSnack => '已停用官方 NSFW 插件并锁定私密库';

  @override
  String get pluginsCommunityHeader => '社区规则与第三方插件';

  @override
  String get pluginsChannelOpenSource => '开源渠道';

  @override
  String get pluginsChannelAppStore => '商店渠道';

  @override
  String get pluginsInstallPdExampleBtn => '一键安装 Internet Archive 公版电影示例';

  @override
  String pluginsInstalledPdExampleSnack(int count) {
    return '已安装 Internet Archive 公版电影示例规则（$count 条）';
  }

  @override
  String get pluginsAppStorePolicyNote =>
      '商店渠道策略：按 PRD 4.8 仅展示合规内置扩展，自动隐藏第三方解析源与 18+ 插件。';

  @override
  String get nsfwConfigSheetTitle => 'NSFW 元数据与私密库配置';

  @override
  String get nsfwConfigLocalFirstNote =>
      '本地优先：即使不启用 TMDB R18 或自定义在线后端，您本地与 NAS 目录中自备的 .nfo 侧车文件与本地封面图片仍可完整离线识别。';

  @override
  String get nsfwConfigOnlineSourcesHeader => '在线元数据来源（可选）';

  @override
  String get nsfwConfigTmdbR18Title => 'TMDB R18 查询（include_adult=true）';

  @override
  String get nsfwConfigTmdbR18Subtitle => '允许在刮削里番/成人向条目时向 TMDB 请求 R18 结果。';

  @override
  String get nsfwConfigTestR18Btn => '测试 R18 可见性';

  @override
  String get nsfwConfigTesting => '检测中…';

  @override
  String nsfwConfigR18VisibleCount(int count) {
    return 'R18 可用 ($count)';
  }

  @override
  String get nsfwConfigR18NotVisible => 'R18 不可见';

  @override
  String get nsfwConfigCustomBackendTitle => '自定义 MetaTube / MHTI 兼容后端';

  @override
  String get nsfwConfigTokenSavedTag => '已存令牌';

  @override
  String get nsfwConfigBackendUrlLabel => '后端基础地址（URL）';

  @override
  String get nsfwConfigTokenLabel => 'Bearer 令牌（存入系统钥匙串，可选）';

  @override
  String get nsfwConfigTokenHintReplace => '输入新令牌以覆盖';

  @override
  String get nsfwConfigTokenHintOptional => '留空表示无鉴权';

  @override
  String get nsfwConfigClearTokenBtn => '清除已存令牌';

  @override
  String get nsfwConfigTokenClearedMsg => '已清除后端 Keychain 令牌';

  @override
  String get nsfwConfigArtworkPrivacyHeader => '海报裁剪与隐私保护';

  @override
  String get nsfwConfigAutoCropTitle => '自动右半封面裁剪（47.2%）';

  @override
  String get nsfwConfigAutoCropSubtitle => '自动从横版封面右侧 47.2% 裁剪 2:3 竖版海报。';

  @override
  String get nsfwConfigBlurTitle => '隐私模糊模式';

  @override
  String get nsfwConfigBlurSubtitle => '进入私密库时默认对海报与背景缩略图应用高斯模糊。';

  @override
  String get nsfwConfigPinLockHeader => '私密库 PIN 锁';

  @override
  String get nsfwConfigPinActiveTag => '已设置';

  @override
  String get nsfwConfigPinNoneTag => '未设置';

  @override
  String get nsfwConfigNewPinLabel => '新 PIN（至少 4 位）';

  @override
  String get nsfwConfigSetPinLabel => '设置 PIN（至少 4 位）';

  @override
  String get nsfwConfigChangePinBtn => '修改 PIN';

  @override
  String get nsfwConfigSetPinBtn => '设置 PIN';

  @override
  String get nsfwConfigClearPinBtn => '清除 PIN';

  @override
  String get nsfwConfigPinMinCharsError => 'PIN 至少需要 4 位字符或数字';

  @override
  String get nsfwConfigPinUpdatedMsg => '私密库 PIN 已更新';

  @override
  String get nsfwConfigPinClearedMsg => '私密库 PIN 已清除';

  @override
  String get nsfwConfigSavedMsg => '配置已保存';

  @override
  String get nsfwConfigSaveSettingsBtn => '保存配置';

  @override
  String get nsfwConfigSaving => '保存中…';

  @override
  String get nsfwDisclaimerTitle => '18+ 成人内容与合规免责声明';

  @override
  String get nsfwDisclaimerIntro =>
      '启用官方 NSFW 元数据与私密库插件（Peach-Mitao + MHTI）前，请完整阅读以下 6 项条款并勾选确认。';

  @override
  String get nsfwDisclaimerClause1Title => '1. 年龄要求（18+ / 法定成年）';

  @override
  String get nsfwDisclaimerClause1Body =>
      '您确认自己已年满 18 周岁，并已达到您所在国家、地区或司法管辖区规定的法定成年年龄，依法有权查阅成人向媒体元数据及管理个人私有影音文件。本插件严禁未成年人启用；若当前设备由家庭成员或他人共用，请务必配置私密库 PIN 锁并谨慎启用。';

  @override
  String get nsfwDisclaimerClause2Title => '2. 纯净本地与个人片库工具（零内置内容）';

  @override
  String get nsfwDisclaimerClause2Body =>
      'Fira Player 是一款纯粹的本地与 NAS 影音播放器。本应用及本官方插件均不内置、不托管、不分发、也不索引任何成人音视频媒体、在线播放地址、磁力/种子搜索站或预置第三方成人刮削站点。即使不启用任何在线元数据查询，您本地或 NAS 目录中自备的 .nfo 文件与封面图片仍可完全离线读取与展示。';

  @override
  String get nsfwDisclaimerClause3Title => '3. 用户自身法律与合规责任';

  @override
  String get nsfwDisclaimerClause3Body =>
      '您对个人本地硬盘、NAS 或私有服务器中存储的所有媒体文件的合法来源、持有权限与使用行为承担全部法律及监管合规责任。对于您自行填写的 TMDB API 密钥或自定义 MetaTube / MHTI 兼容后端服务，您亦须自行确保其符合当地法律法规及目标服务的条款要求。';

  @override
  String get nsfwDisclaimerClause4Title => '4. 第三方元数据服务与零遥测隐私保护';

  @override
  String get nsfwDisclaimerClause4Body =>
      '仅当您明确开启 TMDB R18（include_adult=true）或配置自定义 MetaTube / MHTI 兼容元数据接口时，Fira Player 才会将从本地文件名解析出的发行番号或标题直接发送至您指定的服务器。Fira Player 不运行任何中心中转服务器，不收集、不上传也不记录您的片库目录、观影日志或个人身份遥测数据。';

  @override
  String get nsfwDisclaimerClause5Title => '5. 本地隐私隔离与私密库安全边界';

  @override
  String get nsfwDisclaimerClause5Body =>
      '标记为 NSFW 的影片及私密媒体源将与常规首页、片库、全局搜索、继续观看、智能合集及观影统计严格隔离。私密库每次启动默认处于锁定状态，并在应用切入后台或隐藏时自动重新上锁，同时支持可选加盐 SHA-256 PIN 密码锁与缩略图隐私模糊模式。但设备的物理安全、系统截屏权限、屏幕共享与系统级备份仍由您自行负责保护。';

  @override
  String get nsfwDisclaimerClause6Title => '6. 可随时撤销的自愿启用与商店合规声明';

  @override
  String get nsfwDisclaimerClause6Body =>
      '本官方插件默认严格关闭，且在 App Store 等应用商店分发渠道中永久隐藏。您随时可以在“插件与规则”页面关闭本插件：关闭后将立即停用在线 NSFW 元数据查询与番号/里番解析规则，并立即锁定且隐藏私密库 UI 入口，而不会删除您本地或 NAS 中的任何原始视频文件。';

  @override
  String get nsfwDisclaimerAcceptCheckbox =>
      '我确认本人已年满 18 周岁，并已完整阅读、理解并同意上述全部条款';

  @override
  String get nsfwDisclaimerEnableBtn => '启用官方插件';

  @override
  String get nsfwPinUnlockTitle => '解锁隐私片库';

  @override
  String get nsfwPinSetTitle => '设置隐私库 PIN 码';

  @override
  String get nsfwPinChangeTitle => '修改隐私库 PIN 码';

  @override
  String get nsfwPinUnlockSubtitle => '请输入隐私库 PIN 码以在当前会话中查看内容。';

  @override
  String get nsfwPinSetSubtitle => '设置 4–12 位数字 PIN 码。应用进入后台时隐私片库将自动锁定。';

  @override
  String get nsfwPinFieldLabel => 'PIN 码';

  @override
  String get nsfwPinNewFieldLabel => '新 PIN 码';

  @override
  String get nsfwPinConfirmFieldLabel => '确认 PIN 码';

  @override
  String get nsfwPinErrorEmpty => '请输入 PIN 码。';

  @override
  String get nsfwPinErrorTooShort => 'PIN 码至少需要 4 位数字。';

  @override
  String get nsfwPinErrorMismatch => '两次输入的 PIN 码不一致。';

  @override
  String get nsfwPinErrorIncorrect => 'PIN 码错误，请重试。';

  @override
  String get nsfwPinRemoveBtn => '移除 PIN';

  @override
  String get nsfwPinUnlockBtn => '解锁';

  @override
  String get nsfwPinSaveBtn => '保存 PIN 码';

  @override
  String get nsfwVaultTitle => '隐私片库';

  @override
  String get nsfwVaultBackTooltip => '返回';

  @override
  String get nsfwVaultDisabledTitle => '隐私片库未启用';

  @override
  String get nsfwVaultDisabledBody =>
      '请先在插件中心启用「官方 NSFW 元数据插件」以访问隔离的本地隐私片库。未启用时不会加载或显示任何隐私数据。';

  @override
  String get nsfwVaultBackToLibrary => '返回片库';

  @override
  String get nsfwVaultLockedTitle => '隐私片库已锁定';

  @override
  String get nsfwVaultLockedPinBody => '输入隐私库 PIN 码以解锁当前会话。应用退到后台时会自动重新锁定。';

  @override
  String get nsfwVaultLockedNoPinBody => '解锁当前会话以浏览隔离的本地隐私片库。应用退到后台时会自动重新锁定。';

  @override
  String get nsfwVaultUnlockBtn => '解锁隐私片库';

  @override
  String get nsfwVaultUnlockedSession => '当前会话已解锁';

  @override
  String nsfwVaultItemCount(int count) {
    return '共 $count 项隔离内容';
  }

  @override
  String get nsfwVaultBlurTooltipOn => '关闭封面模糊';

  @override
  String get nsfwVaultBlurTooltipOff => '开启封面模糊';

  @override
  String get nsfwVaultBlurShort => '模糊';

  @override
  String get nsfwVaultBlurredLabel => '已模糊';

  @override
  String get nsfwVaultClearLabel => '清晰';

  @override
  String get nsfwVaultLockBtn => '锁定';

  @override
  String get nsfwVaultPinUpdatedSnack => '隐私库 PIN 码设置已更新。';

  @override
  String get nsfwVaultSearchHint => '搜索番号 (如 ABC-123) 或标题';

  @override
  String get nsfwVaultSortTooltip => '排序';

  @override
  String get nsfwVaultSortRecentlyAdded => '最近添加';

  @override
  String get nsfwVaultSortReleaseCode => '番号 A–Z';

  @override
  String get nsfwVaultSortTitle => '标题 A–Z';

  @override
  String get nsfwVaultSortYear => '年份倒序';

  @override
  String get nsfwVaultSortRating => '评分最高';

  @override
  String get nsfwVaultFilterSubtitled => '中字 (-C)';

  @override
  String get nsfwVaultFilterUncensored => '无码 (-U)';

  @override
  String get nsfwVaultFilterClear => '清除筛选';

  @override
  String get nsfwVaultClearFilters => '清除筛选';

  @override
  String get nsfwVaultFacetPerformers => '演员';

  @override
  String get nsfwVaultFacetStudios => '片商 / 厂牌';

  @override
  String get nsfwVaultFacetSeries => '系列';

  @override
  String get nsfwVaultLoadFailed => '加载失败';

  @override
  String get nsfwVaultRetry => '重试';

  @override
  String get nsfwVaultEmptyFilteredTitle => '没有匹配的隐私项目';

  @override
  String get nsfwVaultEmptyFilteredBody => '尝试调整番号搜索词或清除筛选条件。';

  @override
  String get nsfwVaultEmptyTitle => '隐私片库为空';

  @override
  String get nsfwVaultEmptyBody => '将本地目录或单个影片标记为隐私项目后，它们将仅显示于此隔离视图。';

  @override
  String get nsfwVaultCropCoverTitle => '裁剪封面 (2:3)';

  @override
  String get nsfwVaultCropCoverSubtitle => '从本地横版封面右侧自动裁剪 2:3 海报';

  @override
  String get nsfwVaultMoveOutTitle => '移出隐私片库';

  @override
  String get nsfwVaultMoveOutSubtitle => '恢复显示在常规片库中';

  @override
  String get nsfwVaultMovedOutSnack => '已移出隐私片库。';

  @override
  String get nsfwVaultCoverCroppedSnack => '封面已裁剪为 2:3 竖版海报。';

  @override
  String nsfwVaultCropFailedSnack(String error) {
    return '裁剪封面失败：$error';
  }

  @override
  String nsfwVaultActionFailedSnack(String error) {
    return '操作失败：$error';
  }

  @override
  String get nsfwDetailSectionTitle => '发行与封面信息';

  @override
  String get nsfwDetailCropLandscapeBtn => '裁剪封面 (2:3)';

  @override
  String get nsfwDetailTagSubtitled => '-C 中字';

  @override
  String get nsfwDetailTagUncensored => '-U 无码';

  @override
  String nsfwDetailTagStudio(String name) {
    return '片商 · $name';
  }

  @override
  String nsfwDetailTagMaker(String name) {
    return '厂牌 · $name';
  }

  @override
  String nsfwDetailTagSeries(String name) {
    return '系列 · $name';
  }

  @override
  String get onlineSubTitle => '在线字幕检索';

  @override
  String get onlineSubProvidersSubtitle =>
      'SubtitleCat · 迅雷 · 射手 · OpenSubtitles';

  @override
  String get onlineSubHashMatchChip => '支持文件哈希匹配';

  @override
  String get onlineSubQueryHint => '输入影片标题搜索字幕…';

  @override
  String get onlineSubSearchBtn => '搜索';

  @override
  String get onlineSubEnterTitleError => '请输入片名关键词进行检索';

  @override
  String get onlineSubCoreUnavailable => '原生核心未加载，暂无法联网检索字幕';

  @override
  String get onlineSubNoMatches => '未找到匹配字幕，请尝试精简片名或使用英文原名搜索';

  @override
  String onlineSubAllProvidersFailed(String error) {
    return '所有字幕源均检索失败，请检查网络连接后重试（$error）';
  }

  @override
  String get onlineSubDownloading => '正在下载并挂载字幕…';

  @override
  String get onlineSubDownloadCoreUnavailable => '下载失败：核心服务未就绪';

  @override
  String get onlineSubBadgeHashMatch => '哈希精确匹配';

  @override
  String get onlineSubBadgeTrusted => '可信来源';

  @override
  String get onlineSubDownloadTooltip => '下载并挂载';

  @override
  String get onlineSubProviderThunder => '迅雷';

  @override
  String get onlineSubProviderShooter => '射手';

  @override
  String get onlineSubProviderZimuku => '字幕库';

  @override
  String get onlineSubLangZhCn => '简体中文';

  @override
  String get onlineSubLangZhTw => '繁体中文';

  @override
  String get onlineSubLangEn => '英文';

  @override
  String get onlineSubLangJa => '日文';

  @override
  String get navNsfw => '成人';

  @override
  String get nsfwHubModeOnline => '在线 NSFW';

  @override
  String get nsfwHubModeVault => '私密保险库';

  @override
  String get nsfwOnlineSearchHint => '搜索在线 NSFW 规则（片名、番号、演员…）';

  @override
  String get nsfwOnlineManageRules => '管理规则';

  @override
  String get nsfwOnlineRulesSheetTitle => 'NSFW 在线规则管理';

  @override
  String get nsfwOnlineRulesDisclaimer =>
      '合规声明：Fira Player 不内置任何成人站点或片源。所有 Kazumi 兼容规则均由用户自行导入，并与追番标签及常规片库完全隔离存储。';

  @override
  String get nsfwOnlineEmptyRulesTitle => '尚未导入 NSFW 在线规则';

  @override
  String get nsfwOnlineEmptyRulesBody =>
      '请导入用户自备的 Kazumi 兼容 JSON、Base64 或 URL 规则订阅，即可在此隔离私密空间内在线检索与播放。';

  @override
  String get nsfwOnlineTabFavorites => '我的收藏';

  @override
  String get nsfwOnlineTabHistory => '观看历史';

  @override
  String get nsfwOnlineEmptyFavoritesTitle => '暂无收藏条目';

  @override
  String get nsfwOnlineEmptyFavoritesBody => '收藏任意在线条目，即可在此私密空间内独立管理追看列表。';

  @override
  String get nsfwOnlineEmptyHistoryTitle => '暂无在线观看记录';

  @override
  String get nsfwOnlineEmptyHistoryBody =>
      '在线 NSFW 规则的播放记录严格隔离保存在此私密空间内，不会泄露至主片库或追番历史。';

  @override
  String get nsfwOnlineClearHistory => '清空历史';

  @override
  String get nsfwOnlineHistoryCleared => '已清空在线 NSFW 观看历史';

  @override
  String get nsfwOnlineRuleTestBtn => '测试';

  @override
  String nsfwOnlineRuleTestTitle(String name) {
    return '测试规则：$name';
  }

  @override
  String get nsfwOnlineRuleTestHint => '输入测试关键词或番号…';

  @override
  String get nsfwOnlineRuleTestEmpty => '该关键词返回 0 条结果。';

  @override
  String get nsfwOnlineCopyBase64 => '复制 Base64';

  @override
  String get nsfwOnlineCopyJson => '复制 JSON';

  @override
  String nsfwOnlineImportedCount(int count) {
    return '已导入 $count 条 NSFW 规则';
  }

  @override
  String nsfwOnlineSourcesMatched(int hits, int total) {
    return '$hits/$total 源命中';
  }

  @override
  String nsfwOnlineSearchingSources(int completed, int total) {
    return '检索中 $completed/$total';
  }

  @override
  String nsfwOnlineUnavailableSources(int count) {
    return '$count 个空结果或受限规则源';
  }

  @override
  String get nsfwOnlineRetrySource => '重试';

  @override
  String get nsfwOnlineEditKeyword => '改词';

  @override
  String get nsfwOnlineOpenBrowser => '浏览器';

  @override
  String get nsfwOnlineEpisodeList => '选集列表';

  @override
  String get nsfwOnlineReverseOrder => '倒序';

  @override
  String get nsfwOnlineSwitchSource => '切换来源';

  @override
  String get nsfwOnlineNoRoads => '未从该页面解析到可播放线路或剧集。';

  @override
  String get nsfwOnlineResolvingStream => '正在嗅探视频流…';

  @override
  String get officialPluginOpenNsfwTab => '前往 NSFW 标签';

  @override
  String get officialPluginNsfwTabActiveTag => '导航栏已启用';

  @override
  String get appWindowTitle => 'Fira Player · 焰狮影院';

  @override
  String get playerOsdAlwaysOnTop => '窗口置顶';

  @override
  String get playerOsdUnpinWindow => '取消窗口置顶';

  @override
  String get playerOsdBookmarks => '视频书签';

  @override
  String get librarySortAscShort => '升序';

  @override
  String get librarySortDescShort => '降序';

  @override
  String get mediaProfileRestrictedTitle => '内容已受限';

  @override
  String get mediaProfileRestrictedBody => '当前家庭档案的内容分级限制了该影片的访问。';

  @override
  String get settingsThemeOledDarkOnlyHint => '仅在深色或跟随系统深色模式下生效';

  @override
  String get navMore => '更多';

  @override
  String get cmdPaletteOpenUrl => '打开网络链接 / 串流';

  @override
  String get cmdPaletteSwitchProfile => '切换家庭档案';

  @override
  String get cmdPaletteScanAll => '扫描全部媒体源';

  @override
  String get cmdPaletteToggleTheme => '切换外观主题（深色 / 浅色 / 跟随系统）';

  @override
  String get cmdPaletteToggleTvMode => '切换 TV 大屏遥控模式';

  @override
  String get playlistDropEmpty => '播放列表中未找到可播放的条目。';

  @override
  String playlistDropFailed(String error) {
    return '打开播放列表失败：$error';
  }

  @override
  String get libraryNewCustomLibrary => '新建自定义媒体库';

  @override
  String get navPodcasts => '播客';

  @override
  String get navDiscover => '发现';

  @override
  String get libraryBatchSelect => '批量多选';

  @override
  String get libraryBatchExitSelect => '退出多选';

  @override
  String get bookmarksHubTitle => '视频书签中心';

  @override
  String get openLocalPlaylistLabel => '打开本地播放列表';

  @override
  String get shaderStudioTitle => '着色器工坊';

  @override
  String get castManualIpHint => '电视 IP 或 UPnP 地址（如 192.168.1.88）';

  @override
  String get castManualConnect => '连接';

  @override
  String castManualNotFound(String target) {
    return '在 $target 未发现 DLNA 投屏设备';
  }

  @override
  String get castModeDirectBanner => '直连播放 · 电视直接拉流';

  @override
  String get castModeRelayBanner => '局域网中转中 · 请保持设备唤醒';

  @override
  String get castResumeLocally => '在本机继续播放';

  @override
  String get searchPinyinSuggestionsLabel => '本地联想建议';

  @override
  String get lanPushTitle => '手机扫码推送（局域网）';

  @override
  String get lanPushSubtitle => '在同一 Wi-Fi 下使用手机扫码，即可推送链接、字幕、服务器地址或 TMDB 密钥。';

  @override
  String get lanPushScanHint => '在同一 Wi-Fi 下用手机打开此链接，即可查看并复制已脱敏的 Markdown 报告。';

  @override
  String lanPushReceivedToast(String kind) {
    return '已收到手机推送：$kind';
  }

  @override
  String get lanPushSecurityNote => '仅限局域网并采用一次性 192 位令牌，关闭此弹窗后立即关闭端口。';

  @override
  String get lanPushRetry => '重试';

  @override
  String get crashBlackboxTitle => '崩溃与播放诊断';

  @override
  String get crashBlackboxAbnormalExit => '异常退出';

  @override
  String get crashBlackboxNormalExit => '正常退出';

  @override
  String get crashBlackboxQrExport => '扫码导出';

  @override
  String get crashBlackboxQrTitle => '扫码导出报告到手机';

  @override
  String get crashBlackboxQrUnavailable => '局域网扫码导出需要本地核心处于运行状态。';

  @override
  String get crashBlackboxClearLogs => '清空日志';

  @override
  String get crashBlackboxClearedToast => '本地诊断日志已清空。';

  @override
  String get lanSyncTitle => '局域网进度同步';

  @override
  String get lanSyncSubtitle =>
      '自动发现同一 Wi-Fi 下的 Fira Player 设备，无需 NAS 或服务器即可合并观影记录与续播进度。';

  @override
  String get lanSyncEnable => '启用局域网进度同步';

  @override
  String get lanSyncPrivacyNote => '仅同步进度 · 零凭据传输';

  @override
  String lanSyncPeersOnline(int count) {
    return '已发现 $count 台在线设备';
  }

  @override
  String get lanSyncNoPeers => '正在监听本地 Wi-Fi… 请在同一网络下的另一台设备上打开 Fira Player。';

  @override
  String get lanSyncSyncNow => '立即同步';

  @override
  String lanSyncMergedToast(int merged, int peers) {
    return '局域网同步完成 · 已合并来自 $peers 台设备的 $merged 条进度';
  }

  @override
  String get playerDoviShaderFallback => '实验性杜比视界 P5 静态着色器';

  @override
  String get playerDoviShaderFallbackDesc =>
      '对杜比视界 Profile 5 应用实验性静态颜色转换，不处理逐帧 RPU 元数据，结果可能不准确。';

  @override
  String get playerLowRamProfileBadge => '低内存自适应档位';

  @override
  String get playerPgsUnsupportedHint => '当前播放引擎缺少 PGS 图形字幕解码器，请改选文本字幕轨。';

  @override
  String get playerLinkRefreshedToast => '播放链接已过期，已自动静默刷新。';

  @override
  String get playerStallDowngradePrompt => '检测到频繁卡顿缓冲，是否降低画质以获得更流畅播放？';

  @override
  String get communitySourceUnofficialBadge => '社区 · 非官方';

  @override
  String get communityBridgeTitle => '通用社区源桥接';

  @override
  String communitySourcesCountSubtitle(int count) {
    return '已导入 $count 个用户自选源';
  }

  @override
  String get communityAddSourceTitle => '添加社区源';

  @override
  String get communityAddSourceBtn => '添加源';

  @override
  String get communityRevokeTooltip => '撤回同意并清空全部源';

  @override
  String get communitySourceRevokedSnack => '已撤回同意并清空全部已导入的社区源。';

  @override
  String communityImportSuccessSnack(int count) {
    return '已导入 $count 个社区源。';
  }

  @override
  String get communityUnavailableKidsTitle => '儿童模式下已屏蔽';

  @override
  String get communityUnavailableKidsBody => '启用儿童模式时，所有第三方社区源均会自动关闭并隐藏。';

  @override
  String get communityUnavailableAppStoreTitle => 'App Store 版本不可用';

  @override
  String get communityUnavailableAppStoreBody =>
      '通用社区源桥接在 App Store 发行版中已完全关闭。';

  @override
  String get communityConsentGateTitle => '默认关闭 · 需阅读并同意免责声明';

  @override
  String get communityConsentGateBody =>
      'Fira Player 零内置任何点播源或订阅列表。仅当您希望自行导入第三方社区编写的通用 JSON/XML 源时再启用此中立解析器。';

  @override
  String get communityReviewDisclaimerBtn => '阅读免责声明并启用';

  @override
  String get communityUnofficialBannerBody =>
      '用户自备第三方社区源 · 与 Fira Player 无关，非官方审核或托管内容。';

  @override
  String communitySearchHint(String name) {
    return '在 $name 中搜索...';
  }

  @override
  String get communityCategoryAll => '全部';

  @override
  String get communityEmptySourcesTitle => '尚未添加社区源';

  @override
  String get communityEmptySourcesBody =>
      '点击上方“添加源”，导入您自备的通用 JSON/XML 点播源地址或订阅清单。';

  @override
  String get communitySourcePausedTitle => '该源已停用';

  @override
  String get communityNoResultsTitle => '暂无匹配内容';

  @override
  String get communityPrevPageBtn => '上一页';

  @override
  String get communityNextPageBtn => '下一页';

  @override
  String get communityToggleSourceDisable => '停用该源';

  @override
  String get communityToggleSourceEnable => '启用该源';

  @override
  String get communityRemoveSourceMenu => '删除该源';

  @override
  String get communityImportTabFeedUrl => '点播源 URL';

  @override
  String get communityImportTabSubUrl => '订阅链接';

  @override
  String get communityImportTabPasteJson => '粘贴 JSON';

  @override
  String get communitySourceNameLabel => '源名称';

  @override
  String get communityPasteJsonLabel => '订阅清单 JSON 或单源 JSON';

  @override
  String get communityQrImportBtn => '扫码 / 手机推送';

  @override
  String get communityImportSubmitBtn => '导入';

  @override
  String get communityNoPlayableEpisodes => '该条目暂无可用的 http/https 播放剧集。';

  @override
  String get communityDisclaimerTitle => '通用社区源桥接免责声明';

  @override
  String get communityDisclaimerIntro => '在启用该功能或导入任何外部社区源之前，请仔细阅读以下条款。';

  @override
  String get communityDisclaimerClause1Title => '1. 仅提供中立的通用协议解析器';

  @override
  String get communityDisclaimerClause1Body =>
      'Fira Player 仅提供用于解析社区编写的通用 JSON/XML 点播源与订阅清单的中立协议解析器，不托管、不索引、不代理也不缓存任何第三方媒体流。';

  @override
  String get communityDisclaimerClause2Title => '2. 全部来源均来自第三方社区（非官方）';

  @override
  String get communityDisclaimerClause2Body =>
      '所有规则、点播源、订阅清单、元数据及播放地址均完全由社区或用户自行提供，并非官方内容，与 Fira Player 没有任何关联，也不代表 Fira Player 的认可或担保。';

  @override
  String get communityDisclaimerClause3Title => '3. 零内置源与严格访问隔离';

  @override
  String get communityDisclaimerClause3Body =>
      'Fira Player 不内置任何社区源或默认订阅列表。该桥接模块默认关闭，在 App Store 版本中完全不可用，在儿童模式下自动屏蔽，且您可随时撤回同意并一键清空所有已导入源。';

  @override
  String get communityDisclaimerClause4Title => '4. 用户自行承担法律与版权合规责任';

  @override
  String get communityDisclaimerClause4Body =>
      '您需自行核实并承担所导入的每一个第三方源及播放内容在您所在地区的版权、许可及相关法律法规合规责任。';

  @override
  String get communityDisclaimerAcceptCheckbox =>
      '我已了解所有社区源均为非官方第三方内容，与 Fira Player 无关，并愿自行承担全部法律与版权合规责任。';

  @override
  String get communityDisclaimerCancelBtn => '取消';

  @override
  String get communityDisclaimerConfirmBtn => '同意并启用';

  @override
  String get commonCancel => '取消';

  @override
  String get pluginsGenericActionFailed => '操作失败，请稍后重试。';

  @override
  String get communityQrUnsupportedKind => '该二维码数据类型不适用于社区源导入。';

  @override
  String get communityStreamBlockedSsrf => '已拦截不安全或内网播放地址。';

  @override
  String get communityErrSsrfBlocked => '安全策略已拦截不安全或内网地址。';

  @override
  String get communityErrInvalidUrl => '链接格式无效，请输入合法的 http/https 地址。';

  @override
  String get communityErrTimeout => '连接超时，请稍后重试。';

  @override
  String get communityErrResponseTooLarge => '远端源返回内容超出 4 MiB 安全上限。';

  @override
  String get communityErrRedirectLimit => '远端源重定向次数过多。';

  @override
  String get communityErrParseError => '无法解析该点播源或订阅清单格式。';

  @override
  String get communityErrDisclaimerRequired => '请先阅读并同意免责声明。';

  @override
  String get communityErrUnavailable => '通用社区源桥接当前不可用或已停用。';

  @override
  String get communityErrHttpError => '无法连接远端社区源，请检查网络或地址。';

  @override
  String get communityErrGeneric => '操作失败，请检查社区源配置后重试。';

  @override
  String get communityApiUrlLabel => '接口地址（https://...）';

  @override
  String get communitySubManifestUrlLabel => '订阅清单地址（https://...）';

  @override
  String get communityRevokeConfirmBody =>
      '此操作将关闭通用社区源桥接，并永久清空全部已导入的第三方源。确认继续？';

  @override
  String get communityRevokeConfirmBtn => '确认清空';

  @override
  String communityRemoveConfirmBody(String name) {
    return '确认从社区源列表中删除「$name」？';
  }

  @override
  String get communityRemoveConfirmBtn => '删除';

  @override
  String get communityFeedLoadFailedTitle => '加载社区源失败';

  @override
  String get castManualProbeFooterTitle => '通过局域网 IP / UPnP 地址手动连接';

  @override
  String castManualFoundToast(String name, String host) {
    return '已发现 $name（$host）';
  }

  @override
  String get lanPushKidsBlocked => '儿童模式下已禁用局域网手机推送。';

  @override
  String get lanPushInvalidStreamScheme => '已拒绝不支持的流媒体协议链接。';

  @override
  String get lanPushIptvImported => '已从手机导入 IPTV 播放列表。';

  @override
  String lanPushIptvFailed(String error) {
    return 'IPTV 导入失败：$error';
  }

  @override
  String lanPushSubtitleSaved(String fileName) {
    return '字幕已保存：$fileName';
  }

  @override
  String lanPushSubtitleFailed(String error) {
    return '字幕保存失败：$error';
  }

  @override
  String get lanPushServerUrlCopied => '服务器地址已复制，请在片源页面粘贴连接。';

  @override
  String get lanPushTmdbSaved => 'TMDB API 密钥已保存。';

  @override
  String lanPushTmdbFailed(String error) {
    return '保存 TMDB 密钥失败：$error';
  }

  @override
  String get lanPushKindStreamUrl => '流媒体链接';

  @override
  String get lanPushKindIptvUrl => 'IPTV 链接';

  @override
  String get lanPushKindIptvPlaylist => 'IPTV 播放列表';

  @override
  String get lanPushKindCommunitySource => '社区源';

  @override
  String get lanPushKindSubtitle => '字幕文件';

  @override
  String get lanPushKindServerUrl => '服务器地址';

  @override
  String get lanPushKindTmdbKey => 'TMDB 密钥';

  @override
  String get lanPushSessionExpired => '安全起见，二维码会话已过期。';

  @override
  String get lanPushRegenerateBtn => '重新生成二维码';

  @override
  String lanPushExpiresIn(String time) {
    return '剩余有效时间 $time';
  }

  @override
  String get deepLinkProfileRestricted => '该影片受当前家庭档案分级限制或不可访问。';

  @override
  String get deepLinkKidsBlockedOpenUrl => '儿童模式下禁止打开外部网络链接。';

  @override
  String get deepLinkKidsBlockedRuleImport => '儿童模式下禁止导入规则插件。';

  @override
  String get deepLinkAppStoreBlockedRuleImport => '应用商店版本不支持导入社区规则插件。';

  @override
  String get crashBlackboxClearConfirmTitle => '清空诊断日志？';

  @override
  String get crashBlackboxClearConfirmBody => '此操作将永久删除本地崩溃记录、渲染快照与诊断日志。';

  @override
  String get crashBlackboxExitHistoryTitle => 'Android 进程退出记录';

  @override
  String get crashBlackboxRenderSnapshotTitle => 'mpv 渲染快照';

  @override
  String get engineAdvancedTuningTitle => '高级引擎调优';

  @override
  String get engineAdvancedTuningSubtitle => '硬件解码、HDR 色调映射、源码直通、缓冲与 mpv.conf';

  @override
  String get qrPayloadTooLongError => '链接过长，无法生成二维码，请直接复制链接。';

  @override
  String get networkReuseSavedHostHeading => '复用已保存的 NAS / 服务器（免重复输入 IP 与密码）';

  @override
  String get sourcesAddSiblingFolder => '添加同主机其他文件夹';

  @override
  String get sourcesForceRescanSource => '强制重新扫描此源';

  @override
  String get sourcesScanErrorDetailTitle => '扫描异常详情';

  @override
  String get sourcesCopyErrorBtn => '复制错误';

  @override
  String get sourcesErrorCopied => '已复制错误详情到剪贴板';

  @override
  String get mediaDetailMetadataLocked => '元数据已锁定';

  @override
  String get mediaDetailMetadataLockedHint =>
      '受本地 NFO lockdata 保护，自动刮削不会覆盖当前元数据。';

  @override
  String get homeRemovedFromContinueWatching => '已从继续观看移除';

  @override
  String get downloadsAutoDownloadOff => '关闭';

  @override
  String get downloadsReservedLabel => '预留';

  @override
  String get downloadsSourceChangedNotice => '源文件已变更，已中止续传以避免文件损坏，请重新下载。';

  @override
  String get downloadsRedownloadBtn => '重新下载';

  @override
  String get downloadsPauseAllBtn => '全部暂停';

  @override
  String get downloadsResumeAllBtn => '全部继续';

  @override
  String get downloadsRetryFailedBtn => '重试失败';

  @override
  String get downloadsClearCompletedBtn => '清理已完成';

  @override
  String downloadsBulkPausedCount(int count) {
    return '已暂停 $count 项下载';
  }

  @override
  String downloadsBulkResumedCount(int count) {
    return '已恢复 $count 项下载';
  }

  @override
  String downloadsBulkRetriedCount(int count) {
    return '已重新排队 $count 项失败任务';
  }

  @override
  String downloadsBulkClearedCount(int count) {
    return '已清理 $count 项已完成缓存';
  }

  @override
  String get downloadsBulkNoneAffected => '队列中没有可操作的任务';

  @override
  String get sourcesCancelScanBtn => '取消扫描';

  @override
  String get sourcesScanCancelledSnack => '已取消扫描';

  @override
  String get sourcesDiagnoseBtn => '连接诊断';

  @override
  String get sourcesDiagnoseTitle => '连接诊断报告';

  @override
  String sourcesDiagnoseLatency(int ms) {
    return '$ms ms';
  }

  @override
  String sourcesDiagnoseStage(String stage) {
    return '阶段：$stage';
  }

  @override
  String sourcesDiagnoseEntryCount(int count) {
    return '$count 项条目';
  }

  @override
  String get sourcesDiagnoseWritable => '可写';

  @override
  String get sourcesDiagnoseReadOnly => '只读';

  @override
  String get taskBannerRetryBtn => '重试';

  @override
  String get taskBannerViewErrorBtn => '查看错误';

  @override
  String get taskBannerErrorDialogTitle => '后台任务错误详情';

  @override
  String get editMetaWriteNfoTitle => '保存时同步写入 .nfo 文件';

  @override
  String get editMetaWriteNfoSubtitle =>
      '将修改后的标题、简介、评分及外部 ID 导出为本地或可写 NAS 的 .nfo 侧车文件。';

  @override
  String editMetaNfoWriteFailed(String error) {
    return '元数据已保存，但写入 .nfo 失败：$error';
  }

  @override
  String get scrobblerBangumiSyncWatchingBtn => '同步在看番剧';

  @override
  String scrobblerBangumiWatchingSummary(int count) {
    return 'Bangumi 在看同步完成：共 $count 部在看番剧';
  }

  @override
  String get scrobblerBangumiWatchingEmpty => 'Bangumi 已连通，当前暂无在看番剧';

  @override
  String get scrobblerSimklSyncHistoryBtn => '同步观看历史';

  @override
  String scrobblerSimklSyncSummary(int pulled, int matched, int updated) {
    return 'Simkl 同步完成：拉取 $pulled 条，匹配 $matched 条，更新 $updated 条';
  }

  @override
  String get scrobblerSimklSyncOk => 'Simkl 凭据验证通过，观看历史已同步';

  @override
  String get crashBlackboxPerfTelemetryTitle => '性能遥测（P95 延迟）';

  @override
  String get crashBlackboxPerfTelemetryEmpty => '本次会话暂未采集到延迟样本。';

  @override
  String get doviWizardEntryTitle => '杜比视界 P5 + RPU 本机自检';

  @override
  String get doviWizardEntrySubtitle => '使用内置 720p24 合成色卡与实时遥测验证 IPTPQc2 重塑链路';

  @override
  String get doviWizardPageTitle => '杜比视界 P5 自检向导';

  @override
  String get doviWizardStepProbe => '1. 环境探测';

  @override
  String get doviWizardStepCard => '2. 实时色卡';

  @override
  String get doviWizardStepVerdict => '3. 诊断结论';

  @override
  String get doviWizardBackBtn => '返回';

  @override
  String get doviWizardReprobeBtn => '重新探测';

  @override
  String get doviWizardStartCardBtn => '开始色卡实测';

  @override
  String get doviWizardResolvedRouteTitle => '当前解析的杜比视界 P5 路由';

  @override
  String get doviWizardRouteTier3Media3 => 'Tier 3 · Android Media3 硬件杜比视界';

  @override
  String get doviWizardRouteTier2AndroidHdr10 =>
      'Tier 2 · Android libmpv HDR10 (Vulkan)';

  @override
  String get doviWizardRouteTier2DesktopHdr => 'Tier 2 · 桌面原生 HDR10 / EDR';

  @override
  String get doviWizardRouteTier1LibmpvSdr => 'Tier 1 · libmpv SDR 色调映射';

  @override
  String get doviWizardManifestSectionTitle => '内置 libmpv 与 libdovi 构建能力';

  @override
  String get doviWizardManifestPresentLabel => '能力清单 (Manifest v2)';

  @override
  String get doviWizardPlHaveDoviLabel => 'libplacebo PL_HAVE_DOVI';

  @override
  String get doviWizardPlHaveLibdoviLabel => 'libplacebo PL_HAVE_LIBDOVI';

  @override
  String get doviWizardLibdoviVersionLabel => 'libdovi 版本';

  @override
  String doviWizardRpuSymbolsLabel(int present, int total) {
    return 'RPU 关键符号 ($present/$total)';
  }

  @override
  String get doviWizardPlatformSectionTitle => '显示与硬件解码能力';

  @override
  String get doviWizardAndroidDisplayDvLabel => '屏幕支持杜比视界';

  @override
  String get doviWizardAndroidDisplayHdr10Label => '屏幕支持 HDR10 / HDR10+';

  @override
  String get doviWizardAndroidHwDvP5Label => 'MediaCodec 硬件 DV P5';

  @override
  String get doviWizardMaxLuminanceLabel => '峰值亮度';

  @override
  String get doviWizardDesktopBackendLabel => '桌面 HDR 后端';

  @override
  String get doviWizardDesktopRenderModeLabel => '渲染模式';

  @override
  String get doviWizardDesktopHdrSupportedLabel => '显示器支持 HDR';

  @override
  String get doviWizardDesktopHdrActiveLabel => '系统 HDR / EDR 已开启';

  @override
  String get doviWizardDesktopAcmLabel => 'Windows ACM 已开启';

  @override
  String get doviWizardDesktopSdrWhiteLabel => 'SDR 白点亮度';

  @override
  String get doviWizardStatusYes => '支持';

  @override
  String get doviWizardStatusNo => '否';

  @override
  String get doviWizardStatusUnavailable => '不可用';

  @override
  String doviWizardNitsValue(int nits) {
    return '$nits nits';
  }

  @override
  String get doviWizardTierOverrideLabel => '测试通道';

  @override
  String get doviWizardTierAuto => '自动';

  @override
  String get doviWizardTierMedia3 => 'Tier 3 Media3';

  @override
  String get doviWizardTierAndroidHdr10 => 'Tier 2 HDR10';

  @override
  String get doviWizardTierDesktopHdr => '桌面原生 HDR';

  @override
  String get doviWizardTierLibmpvSdr => 'Tier 1 libmpv';

  @override
  String get doviWizardUnderlayActiveHint => '原生硬件底层表面已挂载——请对比上方实时画面与下方基准色块。';

  @override
  String get doviWizardPlaybackStarting => '正在启动杜比视界 Profile 5 色卡…';

  @override
  String doviWizardPlaybackError(String error) {
    return '播放失败：$error';
  }

  @override
  String get doviWizardSwatchesTitle => '校准基准色卡（3×2）';

  @override
  String get doviWizardSwatchesSubtitle =>
      '将实时画面与下方 6 块校准色标比对。若未完成 IPTPQc2 重塑，红块会发紫、蓝块会发绿、肤色会偏紫。';

  @override
  String get doviWizardSwatchDiffuseWhite => '漫反射白';

  @override
  String get doviWizardSwatchNeutralGray => '18% 中性灰';

  @override
  String get doviWizardSwatchCinemaRed => '影院红';

  @override
  String get doviWizardSwatchEmeraldGreen => '祖母绿';

  @override
  String get doviWizardSwatchCobaltBlue => '钴蓝';

  @override
  String get doviWizardSwatchWarmSkin => '暖肤色';

  @override
  String doviWizardUnreshapedCue(String hex) {
    return '异常发色：$hex';
  }

  @override
  String get doviWizardTelemetryTitle => '实时管线遥测';

  @override
  String get doviWizardBadgeContainerP5 => '已识别 DV P5 容器';

  @override
  String get doviWizardBadgeRpuActive => 'RPU 重塑生效';

  @override
  String get doviWizardBadgeRpuInactive => 'RPU 未生效';

  @override
  String get doviWizardBadgeShaderFallback => '静态着色器回退';

  @override
  String get doviWizardMetricVo => '视频输出 (VO)';

  @override
  String get doviWizardMetricHwdec => '解码器';

  @override
  String get doviWizardMetricMatrix => '色彩矩阵';

  @override
  String get doviWizardMetricTransfer => '色域 / 传递函数';

  @override
  String get doviWizardMetricOutTransfer => '输出 Gamma';

  @override
  String get doviWizardMetricSigPeak => '信号峰值';

  @override
  String get doviWizardMetricPixFmt => '像素格式';

  @override
  String get doviWizardMetricFrames => '已解码 / 丢帧';

  @override
  String get doviWizardVisualCheckPrompt => '上方色卡画面色彩是否准确？';

  @override
  String get doviWizardConfirmAccurate => '色彩准确';

  @override
  String get doviWizardConfirmColorCast => '发紫 / 偏绿';

  @override
  String get doviWizardConfirmBlackScreen => '黑屏无画面';

  @override
  String get doviWizardVerdictTier3Title => 'Tier 3 原生硬件杜比视界已验证';

  @override
  String get doviWizardVerdictTier3Desc =>
      'Android Media3 硬件杜比视界解码器与杜比视界屏幕已准确渲染 Profile 5 + RPU 画面。';

  @override
  String get doviWizardVerdictTier2Title => 'Tier 2 HDR10 动态 RPU 重塑已验证';

  @override
  String get doviWizardVerdictTier2Desc =>
      'libmpv + libplacebo 已将杜比视界 Profile 5 + RPU 准确重塑并直出至 10-bit PQ HDR10 / EDR 显示表面。';

  @override
  String get doviWizardVerdictTier1Title => 'Tier 1 SDR 动态 RPU 重塑已验证';

  @override
  String get doviWizardVerdictTier1Desc =>
      'libmpv + libplacebo 已完成杜比视界 Profile 5 + RPU 重塑并准确色调映射至 SDR 显示输出。';

  @override
  String get doviWizardVerdictShaderTitle => '实验性静态着色器回退生效中';

  @override
  String get doviWizardVerdictShaderDesc =>
      '当前通过 Fira 静态 IPT-PQ-c2 GLSL 着色器在 vo=gpu 上转换色彩，不含逐帧动态 RPU 元数据；设备支持时优先使用 gpu-next。';

  @override
  String get doviWizardVerdictCastTitle => '检测到偏色（IPTPQc2 未重塑）';

  @override
  String get doviWizardVerdictCastDesc =>
      '画面偏紫或发绿表明杜比视界 Profile 5 的 IPTPQc2 帧未被 libplacebo 或硬件杜比视界解码器正确重塑。';

  @override
  String get doviWizardVerdictBlackTitle => '检测到黑屏';

  @override
  String get doviWizardVerdictBlackDesc =>
      '当前原生渲染表面或解码通道未能正常出帧。建议切回 libmpv 纹理或软件解码后重测。';

  @override
  String get doviWizardVerdictUnverifiedTitle => '管线配置异常或未通过遥测校验';

  @override
  String get doviWizardVerdictUnverifiedDesc =>
      '实时遥测未同时确认杜比视界 Profile 5 容器解析与 RPU 重塑生效。请先应用下方推荐修复后重测。';

  @override
  String get doviWizardQuickActionsTitle => '一键修复与建议操作';

  @override
  String get doviWizardActionBackendAuto => '将播放内核设为自动';

  @override
  String get doviWizardActionBackendLibmpv => '将播放内核切换为 libmpv';

  @override
  String get doviWizardActionAndroidGpuNext => '启用 Android gpu-next (Vulkan)';

  @override
  String get doviWizardActionHwdecSoftware => '将解码切换为纯软解 (CPU)';

  @override
  String get doviWizardActionEnableShader => '开启实验性 P5 静态着色器';

  @override
  String get doviWizardActionDisableShader => '关闭实验性 P5 静态着色器';

  @override
  String get doviWizardActionEnableWinHdr => '开启播放时自动启用 Windows HDR';

  @override
  String get doviWizardActionRetest => '重新测试色卡';

  @override
  String doviWizardActionAppliedSnack(String action) {
    return '已更新设置：$action';
  }

  @override
  String get doviWizardReportTitle => '无隐私诊断报告';

  @override
  String get doviWizardReportPrivacyNote =>
      '格式 fira.dovi-p5-self-check.v1 —— 仅包含能力标记与管线遥测，不含主机名、本地路径或凭据。';

  @override
  String get doviWizardCopyReportBtn => '复制 JSON 报告';

  @override
  String get doviWizardReportCopiedSnack => '诊断 JSON 已复制到剪贴板';

  @override
  String get doviWizardDoneBtn => '完成';

  @override
  String get doviWizardFullscreenPreviewBtn => '全屏查看色卡';

  @override
  String get doviWizardExitFullscreenBtn => '退出全屏';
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
  String get syncStatsPendingMatch => '待比對';

  @override
  String get syncRetryPending => '掃庫後重試比對';

  @override
  String syncPendingHint(int count) {
    return '有 $count 筆同步紀錄等待本機掃庫比對，完成掃庫後可點擊重試。';
  }

  @override
  String syncRetryPendingDone(int applied, int pending) {
    return '已套用 $applied 筆，仍待比對 $pending 筆';
  }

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

  @override
  String get commonSave => '儲存';

  @override
  String get commonClear => '清除';

  @override
  String get commonCopy => '複製';

  @override
  String get syncOpenWebDashboard => '開啟 fira-node Web 控制台';

  @override
  String syncOpenWebDashboardFailed(String url) {
    return '無法直接開啟瀏覽器，已複製控制台網址：$url';
  }

  @override
  String get aboutDiagnosticsEmpty => '尚無執行期診斷日誌紀錄（目前執行環境乾淨）。';

  @override
  String get aboutDiagnosticsTitle => '執行診斷資訊';

  @override
  String get aboutDiagnosticsCopied => '已複製診斷內容';

  @override
  String get aboutLicenseFiraDesc => '應用程式主程式、UI、媒體庫與 Rust 核心模組（core/crates）。';

  @override
  String get aboutLicenseMpvDesc =>
      '採用 -Dgpl=false / --disable-gpl 動態連結建置；完整支援 4K HDR、硬體解碼與藍光原盤 HDMV / BD-J 選單。';

  @override
  String get aboutLicenseLibassDesc => '高精度 ASS / SSA 特效字幕與內嵌字型原生算繪引擎。';

  @override
  String get aboutLicenseOpenJdkDesc =>
      '獨立存放於 bdj/jre/ 資料夾的精簡 jlink 執行環境（附原始 legal/ 聲明），僅於開啟 BD-J 藍光互動選單時由 LGPL libbluray 動態載入。';

  @override
  String get aboutLicenseDepsDesc =>
      '所有相依套件皆通過 cargo-deny 授權白名單稽核（axum、tokio、rusqlite、rquickjs、wasmi、Anime4K GLSL 著色器等）。';

  @override
  String get aboutLicensesTitle => '開源授權與第三方聲明';

  @override
  String get aboutLicensesIntro => 'Fira Player 嚴格遵守開源授權邊界，用戶端零 GPL 靜態連結相依。';

  @override
  String get aboutLicensesFullPackages => '完整套件授權清單';

  @override
  String get aboutBrandIconsTitle => '應用程式圖示系列（3 款）';

  @override
  String get aboutIconClassicName => '經典焰獅';

  @override
  String get aboutIconClassicDesc => '主品牌標誌：深邃影院黑曜石背景中的金色火焰雄獅。';

  @override
  String get aboutIconReadyName => '蓄勢開映';

  @override
  String get aboutIconReadyDesc => '備選圖示：影院開場瞬間，象徵即點即播的流暢體驗。';

  @override
  String get aboutIconAudioName => '聲歷其境';

  @override
  String get aboutIconAudioDesc => '備選圖示：致敬無損原始碼直通與杜比全景聲沉浸聽感。';

  @override
  String get aboutMascotGalleryTitle => '8 態烈焰小獅情緒插畫';

  @override
  String get aboutMascotHappyName => '開心起舞';

  @override
  String get aboutMascotHappyNote => '歡迎光臨與新增片源時的歡快引導。';

  @override
  String get aboutMascotRoaringName => '烈焰咆哮';

  @override
  String get aboutMascotRoaringNote => '開啟 4K HDR 硬體解碼與高光時刻的滿燃狀態。';

  @override
  String get aboutMascotFlyingName => '展翅飛翔';

  @override
  String get aboutMascotFlyingNote => '掃描媒體庫、免 Key 自動刮削與緩衝載入中。';

  @override
  String get aboutMascotThinkingName => '托腮思考';

  @override
  String get aboutMascotThinkingNote => '搜尋無結果或待確認刮削佇列時的貼心提示。';

  @override
  String get aboutMascotSleepingName => '蜷縮打盹';

  @override
  String get aboutMascotSleepingNote => '睡眠定時與觀影紀錄空閒時的靜謐陪伴。';

  @override
  String get aboutMascotShockedName => '驚訝警覺';

  @override
  String get aboutMascotShockedNote => '網路中斷、檔案失聯或驗證異常時的即時提醒。';

  @override
  String get aboutMascotCheeringName => '星星眼歡呼';

  @override
  String get aboutMascotCheeringNote => '掃描完成、收藏影片與解鎖觀影里程碑。';

  @override
  String get aboutMascotSadName => '失落嘆氣';

  @override
  String get aboutMascotSadNote => '空媒體庫或離線媒體無法存取時的溫柔提示。';

  @override
  String get aboutBrandTitle => 'Fira Player · 焰獅影院';

  @override
  String aboutOpenedLogFolder(String path) {
    return '已開啟日誌資料夾：$path';
  }

  @override
  String aboutLogFolderPath(String path) {
    return '日誌資料夾：$path';
  }

  @override
  String get aboutUnavailable => '無法使用';

  @override
  String aboutExportedDiagnostics(String path) {
    return '已匯出診斷日誌：$path';
  }

  @override
  String get aboutExportDiagnosticsFailed => '匯出診斷日誌失敗';

  @override
  String get aboutSectionSoftwareUpdates => '軟體更新';

  @override
  String get aboutSectionDiagnostics => '診斷與日誌';

  @override
  String get aboutViewLogsTitle => '檢視執行診斷日誌';

  @override
  String aboutViewLogsSubtitleProxy(int port) {
    return '預覽最近執行日誌 · 本機代理 127.0.0.1:$port';
  }

  @override
  String get aboutViewLogsSubtitleDefault =>
      '預覽最近 fira-app.log 與 fira-core.log 執行摘要';

  @override
  String get aboutOpenLogsTitle => '開啟日誌資料夾';

  @override
  String get aboutOpenLogsSubtitle => '在系統檔案管理員中定位本機日誌資料夾';

  @override
  String get aboutExportLogsTitle => '匯出診斷日誌';

  @override
  String get aboutExportLogsSubtitle => '打包系統資訊與最近日誌快照供問題回報使用';

  @override
  String get aboutSectionBrandLegal => '品牌與開源授權';

  @override
  String get aboutBrandGalleryTitle => '品牌圖示與烈焰小獅畫廊';

  @override
  String get aboutBrandGallerySubtitle =>
      '瀏覽 3 款應用程式圖示與 8 態烈焰小獅情緒插畫（PRD 4.5.2）';

  @override
  String get aboutBrandGalleryBadge => '3 圖示 · 8 態';

  @override
  String get aboutLicensesSubtitle =>
      'MPL-2.0 · LGPLv2.1+ libmpv · 獨立 BD-J OpenJDK 21 LTS';

  @override
  String get aboutSectionProjectLinks => '專案連結';

  @override
  String get aboutFollowAuthorXTitle => '追蹤作者 X';

  @override
  String get aboutLinkWebsite => '官方網站';

  @override
  String get aboutLinkGithubRepo => 'GitHub 倉庫';

  @override
  String get aboutLinkReleaseNotes => '版本發佈紀錄';

  @override
  String get aboutLinkReportIssue => '問題回報 (Issues)';

  @override
  String get aboutLinkCopiedFallback => '無法直接開啟瀏覽器，已複製連結到剪貼簿';

  @override
  String aboutFooterCaption(String version) {
    return 'Fira Player v$version · MPL-2.0 開源授權 · Flutter + Rust + LGPL libmpv 驅動';
  }

  @override
  String aboutUpdateInstalledHint(String version) {
    return '目前版本 v$version · 檢查 GitHub Releases 新版本';
  }

  @override
  String get aboutUpdatePillChecking => '檢查中';

  @override
  String get aboutUpdatePillUpToDate => '已是最新';

  @override
  String get aboutUpdatePillRetry => '重試';

  @override
  String get blurayBdjPrepSetup => '正在準備安裝 BD-J 執行環境…';

  @override
  String get blurayBdjDialogTitle => '啟用藍光 BD-J 完整導覽選單';

  @override
  String blurayBdjJavaTooNewBody(String version) {
    return '目前光碟使用 Java BD-J 互動選單。偵測到本機 Java $version，但 Java 24+ 已移除 SecurityManager (JEP 486)，導致 libbluray 無法載入 BD-J。';
  }

  @override
  String get blurayBdjSetupBody =>
      '目前光碟使用 Java BD-J 互動選單（含動態背景、選單、章節與花絮）。一鍵設定官方 Eclipse Temurin JRE 21 LTS 與 LGPL libbluray-j2se 後即可完整進入原盤選單。';

  @override
  String get blurayBdjSkipMenu => '略過選單直接播放正片';

  @override
  String get blurayBdjTryAnyway => '仍嘗試開啟選單';

  @override
  String get blurayBdjInstallBtn => '一鍵安裝 BD-J 環境';

  @override
  String get blurayPrepInstall => '正在準備安裝…';

  @override
  String get blurayCardTitle => '藍光原盤完整導覽選單 · HDMV & BD-J';

  @override
  String get blurayCardSubtitle =>
      '載入 BDMV 資料夾或 .iso 映像檔時如實體藍光機般優先進入原盤開場互動介面（動態背景、正片播放、章節、音軌字幕與花絮），全程 LGPL 合規。';

  @override
  String get blurayRecheckTooltip => '重新偵測執行環境';

  @override
  String get blurayAndroidReadyNotice =>
      'Android 藍光完整導覽選單 (HDMV & BD-J) 已就緒：已偵測到 Android ARM64 JRE 與 libbluray-j2se。';

  @override
  String get blurayAndroidPendingNotice =>
      'Android BD-J 執行環境待安裝：尚未偵測到 Android ARM64 JRE (libjvm.so) 或含 libbluray 的 libmpv.so。可在下方指定本機 Android JRE / BD-J JAR 資料夾；未設定前開啟原盤將自動使用原生 BDMV 標題 / 章節 / 花絮選單播放。';

  @override
  String blurayJavaTooNewWarning(String version) {
    return '偵測到 Java $version（JEP 486 移除 SecurityManager，不相容 BD-J）。請點擊下方一鍵安裝官方 Temurin JRE 21 LTS。';
  }

  @override
  String get blurayAlwaysBootMenuTitle => '優先進入原盤完整互動選單（不略過選單）';

  @override
  String get blurayAlwaysBootMenuSubtitle => '關閉時將略過光碟選單並直接播放最長主正片';

  @override
  String get blurayBypassUoTitle => '解除光碟禁止操作限制（UO Bypass）';

  @override
  String get blurayBypassUoSubtitle => '允許隨時略過片頭版權警告並自由呼出 Top / Popup 選單';

  @override
  String get blurayRegionCodeLabel => '藍光區碼（Region Code）';

  @override
  String get blurayRegionA => 'A 區（美洲 / 日 / 港 / 台 / 韓）';

  @override
  String get blurayRegionB => 'B 區（歐洲 / 非洲 / 澳洲）';

  @override
  String get blurayRegionC => 'C 區（中國大陸 / 俄 / 印）';

  @override
  String get blurayRegionAuto => '自動';

  @override
  String get blurayVerifyRuntimeBtn => '重新驗證 BD-J 執行環境';

  @override
  String get blurayInstallRuntimeBtn => '一鍵安裝 BD-J 環境 (JRE 21 + JAR)';

  @override
  String get blurayPickJavaEmpty => '指定本機 JRE 8–21 資料夾';

  @override
  String get blurayPickJavaSet => '已指定 JRE 資料夾';

  @override
  String get blurayPickJarEmpty => '指定 libbluray-j2se.jar';

  @override
  String get blurayPickJarSet => '已指定 BD-J JAR';

  @override
  String get blurayPickKeydbEmpty => '設定 AACS KEYDB.cfg（選填）';

  @override
  String get blurayPickKeydbSet => '已設定 KEYDB.cfg';

  @override
  String blurayJavaBundled(int major) {
    return '內建精簡 JRE $major（免設定）';
  }

  @override
  String blurayJavaDownloaded(int major) {
    return '已下載 JRE $major';
  }

  @override
  String blurayJavaCustom(int major) {
    return '自訂 JRE $major';
  }

  @override
  String blurayJavaSystem(int major) {
    return '系統 JRE $major';
  }

  @override
  String blurayJavaIncompatibleBadge(String version) {
    return 'Java $version 不相容 BD-J';
  }

  @override
  String get blurayJavaAndroidPendingBadge => 'Android ARM64 JRE 待安裝';

  @override
  String get blurayJavaMissingBadge => '未安裝 JRE 8–21';

  @override
  String get blurayJavaUnsupportedBadge => '目前平台不支援 BD-J';

  @override
  String get blurayJarBuiltInPrefix => '內建 BD-J JAR ';

  @override
  String get blurayJarMissingBadge => '缺少 libbluray-j2se.jar';

  @override
  String get blurayLibblurayReadyBadge => 'libbluray HDMV / ISO 就緒';

  @override
  String get blurayAndroidFallbackBadge =>
      '原生 BDMV 選單回退（待接入 Android libbluray）';

  @override
  String get blurayLibmpvNoLibblurayBadge => 'libmpv 未含 libbluray';

  @override
  String get integrationsCredentialCleared => '已清除憑證';

  @override
  String get integrationsSavedToKeychain => '已安全儲存至系統鑰匙圈';

  @override
  String get integrationsDandanplayBothRequired => '請同時填寫 App ID 與 App Secret';

  @override
  String get integrationsDandanplayCleared => '已清除彈彈Play憑證';

  @override
  String get integrationsCardTitle => '字幕、彈幕與 AI 翻譯鑰匙圈憑證';

  @override
  String get integrationsCardSubtitle =>
      '依需求設定 OpenSubtitles、彈彈Play 與 AI 雙語字幕翻譯金鑰，皆安全存入系統加密鑰匙圈。';

  @override
  String get integrationsOpensubtitlesSubtitle => '線上比對下載多語言外掛字幕（ENR-05）';

  @override
  String get integrationsConfigureBtn => '設定';

  @override
  String get integrationsDandanplayTitle => '彈彈Play (DanDanPlay)';

  @override
  String get integrationsDandanplaySubtitle => '影片雜湊自動比對番劇彈幕（ENR-07）';

  @override
  String get integrationsAiTranslatorTitle => 'AI 雙語字幕翻譯金鑰';

  @override
  String get integrationsAiTranslatorDialogTitle => 'AI 雙語字幕翻譯 API Key';

  @override
  String get integrationsAiTranslatorSubtitle =>
      '支援 ASS/SRT/VTT 遠端與本機雙語字幕即時快取翻譯（ENR-06）';

  @override
  String get integrationsKeychainNote => '金鑰僅加密寫入本機系統鑰匙圈，絕不以明文寫入磁碟。';

  @override
  String get integrationsDandanplayPartialError =>
      '請同時填寫 App ID 與 App Secret，或點選清除來移除。';

  @override
  String get integrationsDandanplayEmptyError => '請輸入 App ID 與 App Secret。';

  @override
  String get integrationsDandanplayDialogTitle => '彈彈Play (DanDanPlay) 憑證';

  @override
  String get integrationsDandanplayDialogNote =>
      '用於依據影片雜湊自動精準比對彈幕（憑證僅寫入系統鑰匙圈）。';

  @override
  String get engineCardTitle => '視訊引擎 · 4K HDR 與硬體解碼調校';

  @override
  String get engineCardSubtitle =>
      '基於開源 libmpv + FFmpeg + libplacebo + libass，支援 4K 10bit HEVC/AV1 硬體解碼、HDR10/HLG/杜比視界色域映射、16 MiB 代理預讀與完整 ASS 特效字幕。';

  @override
  String get engineHwdecLabel => '硬體解碼模式';

  @override
  String get engineHwdecAuto => '自動硬解（推薦）';

  @override
  String get engineHwdecGpuCopy => 'GPU 複製硬解';

  @override
  String get engineHwdecGpuDirect => 'GPU 直通硬解';

  @override
  String get engineHwdecSoftware => '純軟解 (CPU)';

  @override
  String get engineRenderProfileLabel => '流暢度與算繪檔位';

  @override
  String get engineRenderSmooth => '極致流暢 (4K60)';

  @override
  String get engineRenderBalanced => '均衡畫質（推薦）';

  @override
  String get engineRenderCinema => '影院高畫質';

  @override
  String get engineAndroidRendererLabel => 'Android 算繪後端（旗艦機推薦自動 / gpu-next）';

  @override
  String get engineAndroidRendererAuto => '自動（推薦）';

  @override
  String get engineAndroidRendererMediacodec => 'mediacodec 直出';

  @override
  String get enginePlaybackBackendLabel => '播放核心與真 HDR 硬體直出';

  @override
  String get enginePlaybackBackendAuto => '自動 (智慧真 HDR / 杜比視界)';

  @override
  String get enginePlaybackBackendNativeHdrAndroid =>
      'Media3 硬體直出 (杜比視界 / 真 HDR)';

  @override
  String get enginePlaybackBackendNativeHdrPc => 'gpu-next 原生表面 (10-bit 真 HDR)';

  @override
  String get enginePlaybackBackendLibmpv => 'libmpv (ASS 特效字幕 / 著色器)';

  @override
  String get enginePlaybackBackendHint =>
      '自動模式下：Android 端採用 3 級杜比視界路由（Tier 3：螢幕與硬解支援目前 DV Profile 或 HDR10/HLG 且無 ASS/光碟時走 Media3 SurfaceView 直出；Tier 2：HDR10 螢幕走 Android libmpv HDR10 Vulkan SurfaceView；Tier 1：libmpv SDR 色調映射，舊裝置可選靜態 P5 著色器回退）。桌面端：Windows 預設走 libmpv 紋理，HDR 螢幕播放 DV P5 自動切 D3D11 原生 HDR10；macOS EDR 與 Linux Wayland (wp_color_management) 在系統 HDR/EDR 開啟時自動直出真 HDR10。';

  @override
  String get engineHdrToneMappingLabel => 'HDR / 杜比視界 色調映射';

  @override
  String get engineHdrPassthrough => 'HDR 直出';

  @override
  String get engineHdrBrightnessLabel => 'HDR→SDR 亮度預設（改善一般螢幕偏暗泛灰）';

  @override
  String get engineHdrBrightNatural => '自然';

  @override
  String get engineHdrBrightBright => '明亮（推薦）';

  @override
  String get engineHdrBrightVivid => '更亮';

  @override
  String get engineHdrBrightRaw => '原始映射';

  @override
  String get engineDemuxerCacheLabel => '解封裝緩衝上限（4K 建議設為 150 MB）';

  @override
  String get engineLibassTitle => '原生 libass 特效字幕與內嵌字型算繪';

  @override
  String get engineLibassSubtitle =>
      '桌面端 GPU 原生算繪複雜番劇 ASS 螢幕字、卡拉 OK 特效與 MKV 內嵌字型';

  @override
  String get enginePassthroughLabel =>
      'HDMI / SPDIF 原始碼音訊直通（含 Atmos / DTS:X / TrueHD）';

  @override
  String get enginePassthroughOff => '關閉 (PCM)';

  @override
  String get enginePassthroughAll => '全部直通';

  @override
  String get enginePassthroughDolby => '僅 Dolby';

  @override
  String get enginePassthroughDts => '僅 DTS';

  @override
  String get engineDebandTitle => '去色帶濾鏡 (Deband)';

  @override
  String get engineDebandSubtitle => '平滑低位元率番劇暗部色階斷層（略增 GPU 負載）';

  @override
  String get engineLoudnormTitle => '音訊響度均衡 (Loudnorm)';

  @override
  String get engineLoudnormSubtitle => '自動平衡不同片源音量差異，避免爆炸聲過響或人聲過小';

  @override
  String get engineDeinterlaceLabel => '去交錯掃描 (Deinterlace)';

  @override
  String get engineDeinterlaceOff => '關閉';

  @override
  String get engineDeinterlaceAuto => '自動';

  @override
  String get engineDeinterlaceOn => '強制開啟';

  @override
  String get engineCustomMpvLabel => '自訂 mpv.conf 原始參數（每行一筆 key=value）';

  @override
  String engineCustomMpvSaved(int count) {
    return '已儲存自訂 mpv.conf（有效項目 $count 筆）';
  }

  @override
  String get engineCustomMpvApplyBtn => '套用 mpv.conf';

  @override
  String get scrobblerTraktDeviceHint => '請在瀏覽器開啟連結並輸入上方裝置碼，接著點選「驗證授權」。';

  @override
  String get scrobblerTraktAuthSuccessDetail => 'Trakt 裝置碼授權成功，存取權杖已加密存入系統鑰匙圈。';

  @override
  String get scrobblerTraktAuthSuccessSnack => 'Trakt 授權成功';

  @override
  String scrobblerTraktAuthFailed(String status) {
    return '授權已失效或遭拒絕（$status），請重新發起。';
  }

  @override
  String scrobblerTraktAuthWaiting(String status) {
    return '等待確認中（狀態：$status），請完成網頁授權後再次點選驗證。';
  }

  @override
  String get scrobblerOauthLinkedBadge => 'OAUTH 已授權';

  @override
  String get scrobblerCopyDeviceCodeTooltip => '複製裝置碼';

  @override
  String get scrobblerVerifyAuthBtn => '驗證授權狀態';

  @override
  String get scrobblerClearSimklBtn => '清除 Simkl';

  @override
  String get scrobblerTraktDeviceAuthBtn => 'Trakt 裝置碼授權';

  @override
  String get settingsSecretKeychainNote => '憑證僅加密寫入本機系統鑰匙圈，絕不回傳前端或明文寫入磁碟。';

  @override
  String get settingsCatAppearance => '外觀與 TV 模式';

  @override
  String get settingsCatLibrary => '媒體庫與刮削來源';

  @override
  String get settingsCatSync => '同步與觀影紀錄';

  @override
  String get settingsCatPlayback => '播放與解碼引擎';

  @override
  String get settingsCatAbout => '更新與關於';

  @override
  String get settingsMetadataTitle => '中繼資料刮削（免 Key 開箱可用）';

  @override
  String get settingsMetadataDesc =>
      '無需 API Key 即可開箱自動刮削：本機 NFO 優先，串聯 Apple iTunes、TVMaze、Bangumi、AniList 與 IMDb；填寫個人 TMDB Key 可進一步增強。';

  @override
  String get settingsAutoEnrichToggle => '掃描後自動免 Key 連網刮削';

  @override
  String get settingsSharedScanIndexToggle => 'NAS 共享掃描索引（.fira/index）';

  @override
  String get settingsTmdbDialogTitle => '設定 TMDB Key（選填增強）';

  @override
  String get settingsTmdbConfigured => 'TMDB 已設定';

  @override
  String get settingsTmdbKeyBtn => 'TMDB Key（選填）';

  @override
  String get settingsBangumiDialogTitle => '設定 Bangumi Token（選填）';

  @override
  String get settingsBangumiConfigured => 'Bangumi 已設定';

  @override
  String get settingsBangumiTokenBtn => 'Bangumi Token';

  @override
  String settingsReviewQueueBtn(int count) {
    return '待確認佇列 ($count)';
  }

  @override
  String get settingsLibraryHealthSubtitle =>
      '檢查重複版本、缺少海報、未比對中繼資料、失效檔案與藍光原盤 BDMV 索引';

  @override
  String get settingsAboutSectionHeading => '關於與更新';

  @override
  String get discInvalidPathError =>
      '所選路徑不是有效的藍光原盤 (BDMV)、DVD (VIDEO_TS) 或 .iso 映像檔';

  @override
  String get discSubtitleDvdMenu => 'DVD 原盤互動式選單';

  @override
  String get discSubtitleBlurayIsoMenu => '藍光 ISO 完整導覽選單';

  @override
  String get discSubtitleBlurayIsoMain => '藍光 ISO 正片播放';

  @override
  String get discSubtitleBlurayBdjMenu => '藍光完整導覽選單 (BD-J / HDMV)';

  @override
  String get discSubtitleBlurayHdmvMenu => '藍光完整導覽選單 (HDMV)';

  @override
  String discBlurayOpenFailed(String error) {
    return '藍光原盤解析失敗：$error';
  }

  @override
  String get discPickerFolderTitle => '開啟光碟資料夾（BDMV / VIDEO_TS）';

  @override
  String get discPickerFolderSubtitle => '支援藍光 HDMV / BD-J 與 DVD 互動式滑鼠／鍵盤選單導覽';

  @override
  String get discPickerIsoTitle => '開啟光碟映像檔 (.iso)';

  @override
  String get discPickerIsoSubtitle => '直接掛載 Blu-ray / DVD ISO 原盤選單';

  @override
  String get dlnaUrlRequiredError =>
      '請輸入 DLNA 裝置描述 XML 網址（如 http://192.168.1.2:8200/rootDesc.xml）';

  @override
  String get dlnaDialogTitle => '瀏覽 DLNA / UPnP 媒體伺服器';

  @override
  String get dlnaUrlFieldLabel => '裝置描述 XML 網址';

  @override
  String get dlnaInspectBtn => '連線瀏覽';

  @override
  String get dlnaUpLevelTooltip => '返回上層資料夾';

  @override
  String get dlnaEmptyPrompt =>
      '輸入區域網路 DLNA / UPnP MediaServer 描述網址即可瀏覽並直接串流播放。';

  @override
  String get dlnaFolderEmpty => '目前資料夾為空';

  @override
  String dlnaItemCount(int count) {
    return '$count 個項目';
  }

  @override
  String get localScanNoFoldersFound => '未偵測到標準本機影片資料夾，請手動新增資料夾';

  @override
  String localScanDoneSummary(int folders, int added, int updated) {
    return '本機影片掃描完成：匯入 $folders 個資料夾，新增 $added，更新 $updated';
  }

  @override
  String get localScanDialogTitle => '一鍵掃描本機影片';

  @override
  String localScanFolderVideoCount(String label, int count) {
    return '$label（$count 部影片）';
  }

  @override
  String localScanAlreadyAdded(String path) {
    return '已新增 · $path';
  }

  @override
  String localScanAddAndScanBtn(int count) {
    return '新增並掃描 ($count)';
  }

  @override
  String get openUrlDialogTitle => '開啟連結 / 貼上播放';

  @override
  String get openUrlDialogDesc =>
      '支援直連串流（MP4 / MKV / M3U8 / RTSP / RTMP）或影片網頁連結（自動擷取播放網址）。';

  @override
  String get openUrlFieldLabel => '媒體或網頁 URL';

  @override
  String get openUrlPasteTooltip => '貼上剪貼簿';

  @override
  String get openUrlHeadersToggle => '自訂 HTTP 請求標頭（Referer / User-Agent，選填）';

  @override
  String get openUrlResolving => '解析中…';

  @override
  String get openUrlPlayNow => '立即播放';

  @override
  String get networkHostRequired => '請先填寫伺服器主機或 IP';

  @override
  String get networkNoSharesReturned => '找不到可用共享，請檢查帳號權限或手動輸入';

  @override
  String networkSharesFound(int count) {
    return '已找到 $count 個共享，點擊下方名稱即可選取';
  }

  @override
  String get networkShareRequiredBeforeBrowse => '請先選擇或填寫共享名稱後再瀏覽子資料夾';

  @override
  String get networkAddressRequired => '請先填寫位址';

  @override
  String get networkTestSuccess => '連線成功！可直接儲存並掃描';

  @override
  String get networkServerAddressRequired => '請填寫伺服器位址';

  @override
  String get networkShareRequiredBeforeSave => '請先點選「取得共享」或手動填寫共享名稱';

  @override
  String get networkDialogEditTitle => '編輯媒體來源';

  @override
  String get networkDialogAddTitle => '新增網路媒體來源';

  @override
  String get networkProtocolLabel => '通訊協定類型';

  @override
  String get networkServerHostLabel => '伺服器 IP 或主機名稱';

  @override
  String get networkServerUrlLabel => '伺服器網址 URL';

  @override
  String get networkSmbHostHint => '192.168.1.10 或 nas.local';

  @override
  String get networkGuestAccess => '訪客匿名存取';

  @override
  String get networkUsernameOptional => '使用者名稱（選填）';

  @override
  String get networkPasswordSavedInKeychain => '密碼已加密儲存於系統鑰匙圈';

  @override
  String get networkReplacePasswordBtn => '變更密碼';

  @override
  String get networkNewPasswordLabel => '新密碼 / Token';

  @override
  String get networkOpenlistPasswordLabel => '密碼或 API Token（寫入系統鑰匙圈）';

  @override
  String get networkPasswordKeychainLabel => '密碼（寫入系統鑰匙圈）';

  @override
  String get networkSmbShareLabel => '共享資料夾名稱';

  @override
  String get networkNfsExportLabel => 'NFS 匯出路徑';

  @override
  String get networkFetchSharesBtn => '取得共享';

  @override
  String get networkFetchExportsBtn => '取得匯出';

  @override
  String get networkSubfolderLabel => '子資料夾路徑（留空為根目錄）';

  @override
  String get networkBrowseFoldersBtn => '瀏覽資料夾';

  @override
  String get networkDisplayNameLabel => '顯示名稱（選填）';

  @override
  String get networkScanNowTitle => '儲存後立即掃描入庫';

  @override
  String get networkScanNowSubtitle => '取消勾選可僅儲存來源（依需求瀏覽，適合大型雲端硬碟 / NAS 共享）';

  @override
  String get networkBackupUrlsTitle => '進階：備用／外網故障轉移網址';

  @override
  String get networkBackupUrlsHint => '每行一個備用位址（如 Tailscale IP 或公網 WebDAV）';

  @override
  String get networkTestBtn => '測試連線';

  @override
  String get networkSaveAndScanBtn => '儲存並掃描';

  @override
  String get networkSaveOnlyEditBtn => '僅儲存變更';

  @override
  String get networkAddAndScanBtn => '新增並掃描';

  @override
  String get networkSaveOnlyAddBtn => '僅儲存來源';

  @override
  String get remotePickerTitle => '瀏覽並選擇遠端資料夾';

  @override
  String get remotePickerUpTooltip => '返回上一層';

  @override
  String get remotePickerListFailed => '讀取資料夾失敗';

  @override
  String get remotePickerNoSubfolders => '此資料夾沒有更多子資料夾';

  @override
  String remotePickerVideoFilesCount(int count) {
    return '目前資料夾直屬影片檔案：$count 個';
  }

  @override
  String get remotePickerRootLabel => '根目錄';

  @override
  String remotePickerUseFolderBtn(String path) {
    return '使用目前資料夾（$path）';
  }

  @override
  String get remoteBrowserUpTooltip => '上一層';

  @override
  String get remoteBrowserCannotBrowse => '無法瀏覽資料夾';

  @override
  String get remoteBrowserEmptyTitle => '資料夾為空';

  @override
  String get remoteBrowserEmptyBody => '找不到子資料夾或影片檔案。';

  @override
  String get remoteBrowserInLibBadge => '已入庫';

  @override
  String sourcesAddFolderFailed(String error) {
    return '新增資料夾失敗：$error';
  }

  @override
  String get sourcesScanNoNewVideos => '掃描完成：未發現新影片（請檢查共享名稱、子資料夾或權限）';

  @override
  String sourcesScanSummary(int added, int updated) {
    return '掃描完成：新增 $added，更新 $updated';
  }

  @override
  String sourcesScanFailed(String error) {
    return '掃描失敗：$error';
  }

  @override
  String sourcesAutoEnrichSummary(int matched, int pending) {
    return '免 Key 自動刮削完成：比對 $matched，待確認 $pending';
  }

  @override
  String sourcesScanAllWithErrors(int added, int updated, int failed) {
    return '全部掃描完成：新增 $added，更新 $updated（$failed 個來源發生錯誤）';
  }

  @override
  String sourcesScanAllSummary(int added, int updated) {
    return '全部掃描完成：新增 $added，更新 $updated';
  }

  @override
  String get sourcesDeleteDialogTitle => '刪除媒體來源？';

  @override
  String sourcesDeleteDialogBody(String name) {
    return '確定要移除「$name」嗎？此媒體來源與其已索引的媒體庫項目將會移除（絕不會刪除 NAS 或本機原始檔案）。';
  }

  @override
  String get sourcesDeleteConfirmBtn => '刪除來源';

  @override
  String get sourcesCoreUnavailableTitle => '原生媒體核心未載入，無法新增或掃描 NAS 來源';

  @override
  String get sourcesAutoEnrichingLabel => '正在免 Key 自動刮削海報…';

  @override
  String get sourcesAutoScanLocalBtn => '一鍵掃描本機影片';

  @override
  String get sourcesOpenUrlBtn => '開啟連結播放';

  @override
  String get sourcesOpenDiscBtn => '開啟光碟（藍光 / DVD / ISO）';

  @override
  String get sourcesBrowseDlnaBtn => '瀏覽 DLNA';

  @override
  String get sourcesScanAllBtn => '全部掃描';

  @override
  String get sourcesDiscoveredLanTitle => '區域網路探索到的服務';

  @override
  String get sourcesNeverScanned => '尚未掃描';

  @override
  String sourcesLastScanned(String timestamp) {
    return '上次掃描 $timestamp';
  }

  @override
  String get sourcesScanningBadge => '掃描中';

  @override
  String sourcesLastScanError(String error) {
    return '上次掃描錯誤：$error';
  }

  @override
  String get sourcesActionBrowsePlay => '瀏覽檔案並直接播放';

  @override
  String get sourcesActionEdit => '編輯來源設定';

  @override
  String get sourcesActionDelete => '刪除來源';

  @override
  String get localScanPermissionRequired => '需要本機影片讀取權限才能自動探索資料夾';

  @override
  String get homeOpenUrlShort => '開啟連結';

  @override
  String get homeOpenDiscShort => '開啟光碟';

  @override
  String get homeCustomize => '自訂首頁';

  @override
  String get homeCustomizeTitle => '自訂首頁欄目';

  @override
  String get homeCustomizeSubtitle => '拖動調整順序，開關控制顯示或釘選自訂片單';

  @override
  String get homeCustomizeReset => '恢復預設';

  @override
  String get homeShelfHeroBanner => '頂部推薦橫幅';

  @override
  String get homeShelfNextUp => '接下來看';

  @override
  String get homeNextUpBadge => '待播劇集';

  @override
  String get homeShelfFavorites => '我的收藏';

  @override
  String get homeShelfUnwatched => '未觀看';

  @override
  String get homeShelfTopRated => '高分精選';

  @override
  String get homeShelfPinnedCollection => '釘選片單';

  @override
  String get homeShelfUnpin => '取消釘選';

  @override
  String get homePinCollectionsHeading => '釘選片單到首頁';

  @override
  String get mediaMetadataUpdated => '已自動更新海報與中繼資料';

  @override
  String get mediaMatchesFoundReview => '已找到候選匹配，請前往待確認佇列查看';

  @override
  String get mediaAddedToPendingReview => '已寫入待確認候選佇列';

  @override
  String get mediaNoMatchingMetadata => '未找到更高置信度的匹配';

  @override
  String get mediaPlaybackUnavailable => '目前媒體暫無可用播放來源';

  @override
  String mediaPlaybackOpenFailed(String error) {
    return '無法開啟播放來源：$error';
  }

  @override
  String get libraryAnime => '番劇';

  @override
  String get libraryScrapeMetadata => '刮削中繼資料';

  @override
  String libraryPendingCount(int count) {
    return '待確認 ($count)';
  }

  @override
  String libraryEnrichBatchSummary(int applied, int pending, int unmatched) {
    return '刮削完成：自動匹配 $applied，待確認 $pending，未命中 $unmatched';
  }

  @override
  String get libraryHideWatched => '隱藏已看';

  @override
  String get libraryFavoritesOnly => '僅收藏';

  @override
  String get libraryAllGenres => '全部類型';

  @override
  String get libraryGenre => '類型';

  @override
  String get libraryYear => '年份';

  @override
  String get libraryAllYears => '全部年份';

  @override
  String get libraryYearClassic => '1999 及以前';

  @override
  String get librarySortRecentMenu => '按最近新增';

  @override
  String get librarySortRatingMenu => '按評分最高';

  @override
  String get librarySortYearMenu => '按年份排序';

  @override
  String get librarySortTitleMenu => '按標題排序';

  @override
  String get librarySortRecent => '最近新增';

  @override
  String get librarySortRating => '評分';

  @override
  String get librarySortTitle => '標題';

  @override
  String get librarySortAscTooltip => '升序（點擊切換降序）';

  @override
  String get librarySortDescTooltip => '降序（點擊切換升序）';

  @override
  String get librarySwitchToListTooltip => '切換列表檢視';

  @override
  String get librarySwitchToGridTooltip => '切換海報網格';

  @override
  String get libraryViewList => '列表';

  @override
  String get libraryViewGrid => '網格';

  @override
  String get libraryDensityCompact => '緊湊';

  @override
  String get libraryDensityStandard => '標準';

  @override
  String get libraryDensityLarge => '大圖';

  @override
  String get libraryNoFilteredTitle => '沒有符合目前篩選條件的影片';

  @override
  String get libraryNoFilteredBody => '嘗試取消部分類型、年份、解像度、HDR 或觀看狀態篩選條件';

  @override
  String get libraryClearFilters => '清除篩選';

  @override
  String get libraryLoadMore => '載入更多';

  @override
  String get mediaActionAddToFavorites => '加入收藏';

  @override
  String get mediaActionRemoveFromFavorites => '取消收藏';

  @override
  String get mediaActionFavorite => '收藏';

  @override
  String get mediaActionFavorited => '已收藏';

  @override
  String get mediaActionUnfavorite => '取消收藏';

  @override
  String get mediaActionMarkWatched => '標記為已看';

  @override
  String get mediaActionMarkUnwatched => '標記為未看';

  @override
  String get mediaActionFixMatch => '手動匹配';

  @override
  String get mediaActionEditMetadata => '編輯中繼資料';

  @override
  String get mediaActionMediaInfo => '媒體規格';

  @override
  String get mediaActionRefreshMetadata => '重新刮削';

  @override
  String get mediaActionWriteNfo => '寫回 NFO';

  @override
  String get mediaActionStartOver => '從頭播放';

  @override
  String get mediaActionMore => '更多操作';

  @override
  String get mediaActionDownloadSeason => '下載整季';

  @override
  String get mediaSnackAddedFavorites => '已加入收藏';

  @override
  String get mediaSnackRemovedFavorites => '已取消收藏';

  @override
  String get mediaSnackMarkedWatched => '已標記為已看';

  @override
  String get mediaSnackMarkedUnwatched => '已標記為未看';

  @override
  String mediaSnackMatched(String title, String provider, String id) {
    return '已綁定匹配：$title ($provider $id)';
  }

  @override
  String get mediaSnackMetadataSaved => '已儲存中繼資料變更';

  @override
  String mediaDetailEpisodesCount(int count) {
    return '共 $count 集';
  }

  @override
  String mediaDetailVersionChip(String label) {
    return '版本: $label';
  }

  @override
  String mediaDetailAudioChip(String label) {
    return '音軌: $label';
  }

  @override
  String mediaDetailSubChip(String label) {
    return '字幕: $label';
  }

  @override
  String get mediaRuntimeLessThanMin => '< 1 分鐘';

  @override
  String mediaRuntimeHoursMins(int hours, int mins) {
    return '$hours 小時 $mins 分鐘';
  }

  @override
  String mediaRuntimeHours(int hours) {
    return '$hours 小時';
  }

  @override
  String mediaRuntimeMins(int mins) {
    return '$mins 分鐘';
  }

  @override
  String get mediaDetailSelectVersion => '選擇播放版本';

  @override
  String get mediaDetailOfflinePreviewUnavailable => '目前未偵測到可用播放來源（離線／預覽模式）';

  @override
  String mediaDetailResolveFailed(String error) {
    return '無法解析播放地址：$error';
  }

  @override
  String mediaDetailMarkedSeasonWatched(int count) {
    return '已標記本季 $count 集為已觀看';
  }

  @override
  String mediaDetailMarkedSeasonUnwatched(int count) {
    return '已標記本季 $count 集為未觀看';
  }

  @override
  String mediaDetailNfoExists(String path) {
    return 'NFO 已存在，已略過：$path';
  }

  @override
  String get mediaDetailNfoOverwrite => '覆蓋寫入';

  @override
  String mediaDetailNfoWritten(String path) {
    return '已寫回 NFO：$path';
  }

  @override
  String mediaDetailNfoFailed(String error) {
    return '寫回 NFO 失敗：$error';
  }

  @override
  String get mediaDetailSpecials => '特別篇';

  @override
  String mediaDetailSeasonNumber(int season) {
    return '第 $season 季';
  }

  @override
  String mediaDetailSeasonMeteredBlocked(int queued) {
    return '目前為流動網絡，僅 Wi-Fi 下載已阻止整季快取（已加入佇列 $queued 集）';
  }

  @override
  String mediaDetailSeasonDownloadFailed(String error) {
    return '整季下載失敗：$error';
  }

  @override
  String mediaDetailSeasonDownloadQueued(int queued, String seasonTag) {
    return '已將$seasonTag共 $queued 集加入離線下載佇列';
  }

  @override
  String get mediaDetailNoUnwatchedPreload => '沒有待快取的未觀看劇集';

  @override
  String mediaDetailPreloadQueued(int queued) {
    return '已加入 $queued 集到離線快取佇列';
  }

  @override
  String get mediaDetailMeteredBlocked => '目前為流動網絡，僅 Wi-Fi 下載已阻止快取';

  @override
  String mediaDetailPreloadFailed(String error) {
    return '預快取劇集失敗：$error';
  }

  @override
  String get mediaDetailOverview => '劇情簡介';

  @override
  String get mediaDetailShowLess => '收起簡介';

  @override
  String get mediaDetailShowMore => '展開全部';

  @override
  String get mediaDetailEpisodesHeading => '分集列表';

  @override
  String get mediaDetailPreloadNext3 => '預快取未看下 3 集';

  @override
  String get mediaDetailMarkSeasonWatched => '標記整季已看';

  @override
  String get mediaDetailMarkSeasonUnwatched => '標記整季未看';

  @override
  String get mediaDetailNoEpisodes => '暫未掃描到分集檔案';

  @override
  String get mediaDetailMoreLikeThis => '相似推薦';

  @override
  String get mediaDetailStreamsHeading => '媒體軌道與字幕';

  @override
  String get mediaDetailVideoStreams => '視訊軌';

  @override
  String get mediaDetailAudioStreams => '音軌';

  @override
  String mediaDetailContainerSize(String container, String size) {
    return '容器：$container · $size';
  }

  @override
  String get editMetaTitleEmptyError => '標題不能為空';

  @override
  String get editMetaInvalidYearError => '請輸入有效年份（1888–2100）';

  @override
  String get editMetaInvalidRatingError => '評分需在 0.0 至 10.0 之間';

  @override
  String get editMetaInvalidTmdbError => 'TMDB ID 必須為正整數';

  @override
  String get editMetaInvalidImdbError => 'IMDb ID 格式無效（例如 tt1375666）';

  @override
  String get editMetaInvalidBangumiError => 'Bangumi ID 必須為正整數';

  @override
  String get editMetaWillBeCleared => '儲存時將清除';

  @override
  String get editMetaOriginalTitle => '原始標題';

  @override
  String get editMetaRatingLabel => '評分 (0.0–10.0)';

  @override
  String get editMetaExternalIds => '外部資料庫 ID';

  @override
  String get editMetaExternalIdsHint => '留空將保留現有 ID；勾選「清除」可解除綁定對應 ID。';

  @override
  String get editMetaSaveChanges => '儲存變更';

  @override
  String get fixMatchInvalidYearError => '請輸入 4 位有效年份（例如 2024）';

  @override
  String get fixMatchInvalidIdError =>
      '無效的 ID 格式：請輸入 TMDB / Bangumi 數字 ID 或 IMDb tt 編號';

  @override
  String get fixMatchDialogTitle => '手動修正匹配';

  @override
  String get fixMatchSearchTitleTab => '搜尋片名';

  @override
  String get fixMatchDirectIdTab => '指定 ID';

  @override
  String get fixMatchTitleField => '影片或劇集名稱';

  @override
  String get fixMatchNoCandidates =>
      '未找到匹配候選，可切換到「指定 ID」直接輸入 TMDB / Bangumi / IMDb 編號';

  @override
  String get fixMatchSearchPrompt => '輸入更準確的片名和年份後點擊「搜尋」，或切換到「指定 ID」直接綁定';

  @override
  String get fixMatchBindMatch => '綁定匹配';

  @override
  String get fixMatchMetadataSource => '選擇資料來源';

  @override
  String get fixMatchPasteIdLabel => '輸入或貼上 TMDB / Bangumi / IMDb ID';

  @override
  String get fixMatchIdHelperText =>
      '支援直接貼上數字 ID、tt1375666 或 TMDB / Bangumi / IMDb 詳情頁連結。';

  @override
  String get fixMatchBindAndRefresh => '綁定並重新整理中繼資料';

  @override
  String get mediaInfoPathCopied => '已複製檔案路徑';

  @override
  String get mediaInfoTitle => '媒體技術規格';

  @override
  String mediaInfoVideoCount(int count) {
    return '視訊軌 ($count)';
  }

  @override
  String mediaInfoAudioCount(int count) {
    return '音軌 ($count)';
  }

  @override
  String mediaInfoVersionsCount(int count) {
    return '檔案與版本 ($count)';
  }

  @override
  String get mediaInfoFileSpec => '檔案資訊';

  @override
  String get mediaInfoActiveBadge => '目前版本';

  @override
  String get mediaInfoCopied => '已複製';

  @override
  String get mediaInfoCopyPath => '複製路徑';

  @override
  String mediaInfoSubtitlesCount(int count) {
    return '字幕軌 ($count)';
  }

  @override
  String get mediaInfoNoSubtitles => '暫未偵測到內嵌或外掛字幕';

  @override
  String get mediaInfoExternalBadge => '外掛';

  @override
  String get mediaInfoEmbeddedBadge => '內嵌';

  @override
  String get downloadsNoWatchedToClean => '沒有可清理的已觀看離線快取';

  @override
  String downloadsCleanedCount(int count) {
    return '已清理 $count 個已觀看離線快取';
  }

  @override
  String get downloadsMeteredResumeBlocked =>
      '目前為計量／流動網絡且已開啟「僅 Wi-Fi 下載」，無法繼續。請連接 Wi-Fi 或關閉該開關。';

  @override
  String get downloadsMeteredPausedNotice =>
      '目前為計量／流動網絡，已因「僅 Wi-Fi 下載」暫停。連接 Wi-Fi 或關閉該開關後可繼續。';

  @override
  String get downloadsWifiOnlyToggle => '僅在 Wi-Fi 下離線下載';

  @override
  String get downloadsCleanWatchedBtn => '清理已看快取';

  @override
  String get downloadsAutoCleanWatchedToggle => '看完後自動清理快取';

  @override
  String get downloadsAutoDownloadLabel => '自動快取未看集數';

  @override
  String downloadsAutoDownloadNextCount(int count) {
    return '後續 $count 集';
  }

  @override
  String get downloadsFilterActive => '下載中';

  @override
  String get downloadsFilterCompleted => '已完成';

  @override
  String get searchCollectionsSection => '片單';

  @override
  String searchPersonCreditsCount(int count) {
    return '$count 部作品';
  }

  @override
  String get searchRecentTitle => '最近搜尋';

  @override
  String searchAllCount(int count) {
    return '全部 ($count)';
  }

  @override
  String get subtitleColorWhite => '純白';

  @override
  String get subtitleColorWarmYellow => '暖黃';

  @override
  String get subtitleColorCyan => '影院青';

  @override
  String get subtitleColorAmber => '琥珀焰';

  @override
  String get subtitleAssOverrideNo => '保持原樣式';

  @override
  String get subtitleAssOverrideScale => '僅縮放字號';

  @override
  String get subtitleAssOverrideForce => '強制覆蓋';

  @override
  String get subtitleFontFamilyLabel => '字幕字體 (sub-font)';

  @override
  String get subtitleFontDefault => '系統預設';

  @override
  String get subtitleShadowOffset => '陰影偏移';

  @override
  String get subtitleAssOverrideLabel => 'ASS 特效樣式覆蓋 (sub-ass-override)';

  @override
  String get playerSettingsTitle => '畫質 · 4K HDR 與解碼設定';

  @override
  String get playerSettingsAndroidRendererReopen => 'Android 渲染後端（重新開啟影片生效）';

  @override
  String get playerSettingsAspectFit => '畫面比例填滿';

  @override
  String playerSettingsResetZoom(int pct) {
    return '重設縮放 ($pct%)';
  }

  @override
  String get playerSettingsAspectRatio => '畫面長寬比 (mpv aspect)';

  @override
  String get playerSettingsPrevFrame => '上一影格 (,)';

  @override
  String get playerSettingsNextFrame => '下一影格 (.)';

  @override
  String get playerSettingsShadersLabel => 'Anime4K / GLSL 超分著色器';

  @override
  String get playerSettingsCustomGlsl => '匯入 .glsl';

  @override
  String get playerSettingsShaderBypass4k => '僅對 ≤1080p 影片自動開啟（4K 自動旁路）';

  @override
  String get playerSettingsPictureEq => '畫面色彩均衡器 (Picture EQ)';

  @override
  String get playerSettingsBrightness => '亮度';

  @override
  String get playerSettingsContrast => '對比度';

  @override
  String get playerSettingsSaturation => '飽和度';

  @override
  String get playerSettingsGamma => '伽瑪';

  @override
  String get playerSettingsHue => '色調';

  @override
  String get playerSettingsAudioSync => '音畫同步偏移';

  @override
  String get playerSettingsSubtitleSync => '字幕時間微調';

  @override
  String get playerSettingsCustomizeSubtitle => '字幕外觀自訂（字號 / 描邊 / 背景 / 預覽）';

  @override
  String get playerVideoFitContain => '原始比例';

  @override
  String get playerVideoFitCover => '填滿裁剪';

  @override
  String get playerVideoFitFill => '拉伸全螢幕';

  @override
  String get playerAspectFill => '拉伸填滿';

  @override
  String get playerOsdDiscMenu => '光碟選單 (Ctrl+M)';

  @override
  String get playerOsdChapters => '章節導覽';

  @override
  String get playerOsdDanmakuShortcut => '彈幕 (D)';

  @override
  String get playerOsdDanmaku => '彈幕設定';

  @override
  String get playerOsdScreenshotShortcut => '截圖 (F12)';

  @override
  String get playerOsdScreenshot => '畫面截圖';

  @override
  String get playerOsdProControlsFull => 'A-B 複讀 / 旋轉 / 音訊增益';

  @override
  String get playerOsdProControls => 'A-B 複讀 / 旋轉 / 增益';

  @override
  String get playerOsdMiniWindow => '置頂小窗';

  @override
  String get playerOsdPip => '畫中畫 (PiP)';

  @override
  String get playerOsdVideoShaders => '4K HDR / Anime4K 與解碼設定';

  @override
  String get playerOsdVideoDecoder => '畫質與解碼';

  @override
  String get playerOsdStatsHudShortcut => '媒體資訊 HUD (I / Tab)';

  @override
  String get playerOsdStatsHud => '媒體資訊 HUD';

  @override
  String get playerOsdLockScreenShortcut => '鎖定螢幕 (L)';

  @override
  String get playerOsdLockScreen => '鎖定螢幕';

  @override
  String get playerOsdMore => '更多功能';

  @override
  String get playerOsdSkipOp => '+85s 略過片頭';

  @override
  String get playerOsdFitToScreen => '切換原始比例';

  @override
  String get playerOsdCropToFill => '填滿裁剪';

  @override
  String get playerOsdFullscreenShortcut => '全螢幕 (F)';

  @override
  String get playerOsdExitFullscreenShortcut => '退出全螢幕 (F)';

  @override
  String get playerTrackDefault => '預設';

  @override
  String get playerTrackForced => '強制';

  @override
  String get playerLangAutoLocale => '自動（跟隨應用）';

  @override
  String get playerLangOriginal => '原聲預設';

  @override
  String get playerSubtitlesOff => '字幕已關閉';

  @override
  String playerRemoteJump(String text) {
    return '跳轉 $text';
  }

  @override
  String get playerOnlineSubtitleLoaded => '線上字幕已掛載';

  @override
  String get playerDiscFallbackTitle => '原碟互動選單啟動失敗，已退回正片播放';

  @override
  String get playerDiscFallbackSubtitle => '可在設定檢查藍光選單環境，或點右上角光碟圖示切換標題與章節';

  @override
  String playerPlaybackError(String error) {
    return '播放出錯: $error';
  }

  @override
  String get playerErrorExit => '退出';

  @override
  String get engineLibassAndroidHint => 'Android：/system/fonts 與內嵌字體';

  @override
  String get enginePreferredAudioLang => '首選音軌語言';

  @override
  String get enginePreferredSubLang => '首選字幕語言';

  @override
  String get engineAutoForcedSubTitle => '自動選擇強制字幕';

  @override
  String get engineAutoForcedSubSubtitle => '音軌與首選語言一致時自動啟用強制／螢幕字字幕';

  @override
  String get enginePreferSdhTitle => '優先選擇聽障字幕 (SDH / CC)';

  @override
  String get enginePreferSdhSubtitle => '有可用軌道時優先選擇帶音效描述的聽障字幕 (SDH/CC)';

  @override
  String get engineRememberSpeedTitle => '記住播放倍速';

  @override
  String get engineRememberSpeedSubtitle => '在不同影片與劇集間自動恢復上次使用的播放倍速';

  @override
  String get scrobblerTraktClientSecret => 'Trakt Client Secret';

  @override
  String get scrobblerSimklClientId => 'Simkl Client ID';

  @override
  String get scrobblerSimklAccessToken => 'Simkl Access Token';

  @override
  String get scrobblerTraktSyncHistoryBtn => '同步 Trakt 觀看記錄';

  @override
  String scrobblerTraktSyncSummary(int pulled, int matched, int updated) {
    return 'Trakt 同步完成：拉取 $pulled 條，匹配 $matched 條，更新 $updated 條';
  }

  @override
  String get syncAutoSyncTitle => '啟動、切回前景與停止播放時自動同步';

  @override
  String get syncAutoSyncSubtitle => '開啟同步後靜默執行（30 秒冷卻）';

  @override
  String get syncAutoSyncRunning => '正在背景自動同步…';

  @override
  String syncAutoSyncError(String error) {
    return '自動同步出錯：$error';
  }

  @override
  String syncAutoSyncLast(String time) {
    return '上次自動同步：$time';
  }

  @override
  String get sourcesSpeedTest => '網絡測速';

  @override
  String get sourcesScanModeLabel => '掃描模式';

  @override
  String get sourcesChangeScanModeTooltip => '切換掃描模式';

  @override
  String get sourcesScanModeAll => '掃描全部';

  @override
  String get sourcesScanModeSelected => '指定目錄';

  @override
  String get sourcesScanModeBrowseOnly => '僅瀏覽';

  @override
  String get sourcesScanModeBrowseOnlyLong => '僅按需瀏覽（不自動掃庫）';

  @override
  String sourcesScanModeChanged(String name, String mode) {
    return '「$name」掃描模式已設為：$mode';
  }

  @override
  String speedTestDialogTitle(String name) {
    return '網絡測速 · $name';
  }

  @override
  String get speedTestBenchmarking => '正在測試連續讀取吞吐速率…';

  @override
  String get speedTestReadinessRemux4k => '暢享 4K HDR 原碟 (>= 100 Mbps)';

  @override
  String get speedTestReadinessStream4k => '流暢 4K 串流 (>= 35 Mbps)';

  @override
  String get speedTestReadinessHd1080p => '流暢 1080p 高清 (>= 12 Mbps)';

  @override
  String get speedTestReadinessLow => '頻寬偏低 (< 12 Mbps)';

  @override
  String get speedTestFirstByteLatency => '首字節延遲';

  @override
  String get speedTestSampleSize => '測試樣本大小';

  @override
  String get speedTestElapsedTime => '總耗時';

  @override
  String get speedTestTestedPath => '測試檔案';

  @override
  String get speedTestRunAgain => '重新測速';

  @override
  String get serverRemoteUrlLabel => '外網 / Tailscale 位址（選填）';

  @override
  String serverBackupUrlLabel(int index) {
    return '備用位址 #$index';
  }

  @override
  String get serverRemoveUrlTooltip => '移除位址';

  @override
  String get serverAddUrlBtn => '新增更多內外網切換位址';

  @override
  String get connectRoleDesktop => '桌面端';

  @override
  String get connectRoleTablet => '平板';

  @override
  String get connectRoleTv => '電視';

  @override
  String get connectRoleMobile => '手機';

  @override
  String get connectRemoteTouchpad => '觸控板';

  @override
  String get connectRemoteDpad => '方向盤';

  @override
  String get connectRemoteTouchpadHint => '單擊：播放/暫停 · 滑動：進度/音量 · 雙擊：全螢幕';

  @override
  String get connectRemoteFullscreen => '全螢幕';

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
  String get connectRemoteMenuInfo => '選單 / 資訊';

  @override
  String get connectRemoteNextTrack => '切換音軌';

  @override
  String get connectRemoteSubtitle => '字幕';

  @override
  String get connectRemoteCycle => '輪換';

  @override
  String get connectRemoteToggle => '切換';

  @override
  String get connectRemoteKeyboard => '鍵盤';

  @override
  String get connectRemoteJumpText => '跳轉 / 輸入';

  @override
  String get connectRemoteSwitchDevice => '切換目標裝置';

  @override
  String get connectRemotePrevEpisode => '上一集';

  @override
  String get connectRemoteNextEpisode => '下一集';

  @override
  String get connectRemotePrevious => '上一個';

  @override
  String get connectRemoteNext => '下一個';

  @override
  String get connectRemoteRewind10 => '倒退 10 秒';

  @override
  String get connectRemoteForward30 => '快進 30 秒';

  @override
  String get connectRemoteMute => '靜音';

  @override
  String get connectRemoteVolDown => '降低音量';

  @override
  String get connectRemoteVolUp => '提高音量';

  @override
  String get connectRemoteKeyboardTitle => '遠端鍵盤與時間跳轉';

  @override
  String get connectRemoteKeyboardLabel => '時間戳（如 12:30）或文字';

  @override
  String get connectRemoteKeyboardHint => '12:30、1:05:00 或搜尋關鍵字';

  @override
  String get connectRemoteSend => '傳送';

  @override
  String get connectRemoteAudioTrack => '音軌';

  @override
  String connectRemoteVolumeHint(int pct) {
    return '音量 $pct%';
  }

  @override
  String connectRemoteSpeedHint(String speed) {
    return '倍速 $speed';
  }

  @override
  String connectRemoteSeekHint(String time) {
    return '跳轉 $time';
  }

  @override
  String connectRemoteSentHint(String text) {
    return '已傳送：$text';
  }

  @override
  String get connectRemotePhoneRemote => '手機遙控器';

  @override
  String get connectRemoteFullScreenPad => '全螢幕遙控器';

  @override
  String connectRemoteOnScreen(String title) {
    return '正在播放 · $title';
  }

  @override
  String get connectRemotePanelSubtitle => '觸控板 · 方向盤 · 影院播控';

  @override
  String get connectRemoteQuickPlayPause => '快速播放 / 暫停';

  @override
  String connectRemoteInputReceived(String text) {
    return '收到遙控輸入：$text';
  }

  @override
  String get engineBackgroundAudioTitle => '背景音訊播放';

  @override
  String get engineBackgroundAudioSubtitle =>
      '切出應用程式後保持音訊繼續播放，並支援鎖定畫面、藍牙與系統媒體控制';

  @override
  String get engineAfrTitle => '24p 自動幀率匹配（AFR）';

  @override
  String get engineAfrSubtitle =>
      '自動將螢幕更新率匹配至影片幀率（如 23.976fps → 47.95/24Hz），消除 3:2 下拉抖動';

  @override
  String get engineAfrAllowNonSeamlessTitle => '允許非無縫模式切換';

  @override
  String get engineAfrAllowNonSeamlessSubtitle => '切換顯示模式時可能導致 HDMI 或螢幕短暫閃爍';

  @override
  String get playerTabletopMode => '桌面懸停模式';

  @override
  String get playerExitTabletopMode => '退出桌面懸停模式';

  @override
  String get playerVideoFitCropShort => '裁切';

  @override
  String get playerTabletopPictureEq => '畫面均衡';

  @override
  String get playerTabletopResetEq => '重設均衡';

  @override
  String get playerTabletopNoAudioTracks => '目前無可選音軌';

  @override
  String get playerTabletopNoChapters => '目前影片未包含章節資訊';

  @override
  String get playerTabletopSingleVideo => '目前為單集／電影播放';

  @override
  String get serverDirectModeTitle => '直連模式（零掃庫）';

  @override
  String get serverDirectModeBadge => '零掃庫';

  @override
  String get serverDirectModeSubtitle =>
      '專為大型 Jellyfin/Emby/Plex 媒體庫設計，免本地掃描即時線上瀏覽與搜尋';

  @override
  String get serverAddBrowse => '新增並直連瀏覽';

  @override
  String get sourcesScanModeDirect => '直連模式';

  @override
  String get sourcesBrowseDirectBtn => '直連瀏覽';

  @override
  String get sourcesSavedSourcesHeading => '已儲存媒體源';

  @override
  String get sourcesQuickMenuBadge => '快捷選單';

  @override
  String get sourcesDirectModeHint => '線上零掃庫 · 無需本地掃描索引';

  @override
  String directSearchHint(String name) {
    return '直連搜尋 $name...';
  }

  @override
  String get directClearSearch => '清除搜尋';

  @override
  String get directConnectedTitle => '已進入直連模式';

  @override
  String get directConnectedSubtitle => '選擇上方媒體庫或輸入關鍵字，即時瀏覽伺服器內容。';

  @override
  String directResultsCount(int count) {
    return '$count 筆結果';
  }

  @override
  String directItemsCount(int count) {
    return '$count 個項目';
  }

  @override
  String get directSortBy => '排序方式';

  @override
  String get directSortTitleAsc => '標題 A–Z';

  @override
  String get directSortTitleDesc => '標題 Z–A';

  @override
  String directNoMatchingItems(String name) {
    return '在 $name 中找不到相符內容';
  }

  @override
  String get directNoItemsInView => '目前檢視沒有項目';

  @override
  String get directLoading => '載入中...';

  @override
  String get directServerRequestFailed => '伺服器請求失敗';

  @override
  String get directItemFallbackTitle => '直連項目';

  @override
  String directUpdateWatchedFailed(String error) {
    return '更新已觀看狀態失敗：$error';
  }

  @override
  String directUpdateFavoriteFailed(String error) {
    return '更新收藏狀態失敗：$error';
  }

  @override
  String directStartPlaybackFailed(String error) {
    return '無法開始播放：$error';
  }

  @override
  String get directWatchedBadge => '已觀看';

  @override
  String directChaptersCount(int count) {
    return '$count 個章節';
  }

  @override
  String get directIntroSkipBadge => '略過片頭';

  @override
  String directResumeAt(String time) {
    return '續播 · $time';
  }

  @override
  String directPlayEpisode(String code) {
    return '播放 $code';
  }

  @override
  String directResumeEpisodeAt(String code, String time) {
    return '續播 $code · $time';
  }

  @override
  String get directRemoveFavorite => '移除收藏';

  @override
  String get directReadMore => '展開更多';

  @override
  String get directMediaTracks => '媒體軌道';

  @override
  String get directPlayEpisodeTooltip => '播放此集';

  @override
  String get directLoadItemFailed => '載入項目詳情失敗';

  @override
  String get navCompactRail => '收合側欄';

  @override
  String get navExpandRail => '展開側欄';

  @override
  String get navOpenUrlShortcut => '開啟連結 (Ctrl+U)';

  @override
  String get navToolsTooltip => '工具';

  @override
  String get workbenchTitle => '影片識別工作台';

  @override
  String get workbenchSubtitle => '智慧解析 NAS / 雲端硬碟命名、精準配對中繼資料並匯出 Kodi/TMM .nfo';

  @override
  String get workbenchSourceLabel => '媒體源';

  @override
  String get workbenchAllSources => '全部媒體源';

  @override
  String get workbenchFilterUnmatched => '未識別';

  @override
  String get workbenchFilterPendingReview => '待確認';

  @override
  String get workbenchFilterMissingPoster => '缺失海報';

  @override
  String get workbenchFilterAll => '全部';

  @override
  String get workbenchStatusMatched => '已配對';

  @override
  String get workbenchSmartAutoScrape => '一鍵智慧刮削';

  @override
  String get workbenchBatchExportNfo => '批次匯出 .nfo';

  @override
  String get workbenchWriteNfoToggle => '同時寫入 .nfo';

  @override
  String get workbenchExportNfo => '匯出 .nfo';

  @override
  String get workbenchAccept => '採納';

  @override
  String get workbenchDismiss => '忽略候選';

  @override
  String get workbenchPickMatch => '手動識別';

  @override
  String get workbenchOpenButton => '開啟識別工作台';

  @override
  String get workbenchEmpty => '目前篩選下沒有需要修正識別的影片';

  @override
  String workbenchSmartScrapeSummary(
    int processed,
    int autoApplied,
    int pendingReview,
    int noMatch,
  ) {
    return '智慧刮削完成：已處理 $processed，自動配對 $autoApplied，待確認 $pendingReview，未命中 $noMatch';
  }

  @override
  String workbenchSmartScrapeNfoSuffix(int count) {
    return '，寫入 $count 份 .nfo';
  }

  @override
  String workbenchBatchNfoSummary(
    int written,
    int skipped,
    int episodesWritten,
    int artworkWritten,
  ) {
    return '批次匯出 .nfo 完成：寫入 $written，略過 $skipped，分集 $episodesWritten，海報/背景 $artworkWritten';
  }

  @override
  String workbenchMatchApplied(String title) {
    return '已套用配對：$title';
  }

  @override
  String workbenchMatchUpdated(String title) {
    return '已更新配對：$title';
  }

  @override
  String workbenchExportedNfo(String path) {
    return '已匯出 .nfo：$path';
  }

  @override
  String get fixMatchApplyToSeries => '套用到整部劇集';

  @override
  String get fixMatchWriteNfoArtwork => '同時寫入 Kodi/TMM .nfo 與海報';

  @override
  String get healthBatchScrapeAll => '一鍵批次刮削';

  @override
  String healthBatchScrapeDone(
    int autoApplied,
    int pendingReview,
    int noMatch,
  ) {
    return '批次刮削完成：自動配對 $autoApplied，待確認 $pendingReview，未命中 $noMatch';
  }

  @override
  String healthReviewQueueCount(int count) {
    return '待確認佇列 ($count)';
  }

  @override
  String get officialPluginsHeaderTitle => '官方模組化外掛';

  @override
  String get officialPluginsHeaderSubtitle => '預設全部關閉 · 維持純淨本地與 NAS 影院核心';

  @override
  String get officialPluginTagOfficial => '官方';

  @override
  String get officialPluginStatusOn => '已啟用';

  @override
  String get officialPluginStatusOff => '預設關閉';

  @override
  String get officialPluginOnlineAnimeTitle => '線上番劇（Kazumi 規則）';

  @override
  String get officialPluginOnlineAnimeDesc =>
      '解鎖線上番劇分頁與使用者自備 Kazumi JSON 規則引擎（零內建片源）。';

  @override
  String get officialPluginIptvTitle => 'IPTV 直播電視';

  @override
  String get officialPluginIptvDesc =>
      '解鎖直播分頁，支援使用者自備 M3U/M3U8 清單與 XMLTV 節目表（零內建頻道）。';

  @override
  String get officialPluginNsfwTitle => 'NSFW 線上中繼資料與私密庫（Peach + MHTI）';

  @override
  String get officialPluginNsfwDesc =>
      '解鎖番號／成人動畫中繼資料、可選 TMDB R18／自訂後端、封面裁切與私密庫隔離（零內建內容）。';

  @override
  String get officialPluginConfigure => '設定';

  @override
  String get officialPluginOpenVault => '開啟隱私片庫';

  @override
  String get officialPluginTagBlur => '縮圖模糊';

  @override
  String get officialPluginTagPin => 'PIN 鎖';

  @override
  String get officialPluginNsfwEnabledSnack => '已啟用官方 NSFW 中繼資料與私密庫外掛';

  @override
  String get officialPluginNsfwDisabledSnack => '已停用官方 NSFW 外掛並鎖定私密庫';

  @override
  String get pluginsCommunityHeader => '社群規則與第三方外掛';

  @override
  String get pluginsChannelOpenSource => '開源渠道';

  @override
  String get pluginsChannelAppStore => '商店渠道';

  @override
  String get pluginsInstallPdExampleBtn => '一鍵安裝 Internet Archive 公版電影範例';

  @override
  String pluginsInstalledPdExampleSnack(int count) {
    return '已安裝 Internet Archive 公版電影範例規則（$count 筆）';
  }

  @override
  String get pluginsAppStorePolicyNote =>
      '商店渠道策略：依 PRD 4.8 僅顯示合規內建擴充，自動隱藏第三方解析源與 18+ 外掛。';

  @override
  String get nsfwConfigSheetTitle => 'NSFW 中繼資料與私密庫設定';

  @override
  String get nsfwConfigLocalFirstNote =>
      '本地優先：即使不啟用 TMDB R18 或自訂線上後端，您本地與 NAS 目錄中自備的 .nfo 側車檔案與本地封面圖片仍可完整離線識別。';

  @override
  String get nsfwConfigOnlineSourcesHeader => '線上中繼資料來源（可選）';

  @override
  String get nsfwConfigTmdbR18Title => 'TMDB R18 查詢（include_adult=true）';

  @override
  String get nsfwConfigTmdbR18Subtitle => '允許在刮削成人動畫／成人向項目時向 TMDB 請求 R18 結果。';

  @override
  String get nsfwConfigTestR18Btn => '測試 R18 可見性';

  @override
  String get nsfwConfigTesting => '檢測中…';

  @override
  String nsfwConfigR18VisibleCount(int count) {
    return 'R18 可用 ($count)';
  }

  @override
  String get nsfwConfigR18NotVisible => 'R18 不可見';

  @override
  String get nsfwConfigCustomBackendTitle => '自訂 MetaTube / MHTI 相容後端';

  @override
  String get nsfwConfigTokenSavedTag => '已存權杖';

  @override
  String get nsfwConfigBackendUrlLabel => '後端基礎位址（URL）';

  @override
  String get nsfwConfigTokenLabel => 'Bearer 權杖（存入系統鑰匙圈，可選）';

  @override
  String get nsfwConfigTokenHintReplace => '輸入新權杖以覆蓋';

  @override
  String get nsfwConfigTokenHintOptional => '留空表示無驗證';

  @override
  String get nsfwConfigClearTokenBtn => '清除已存權杖';

  @override
  String get nsfwConfigTokenClearedMsg => '已清除後端 Keychain 權杖';

  @override
  String get nsfwConfigArtworkPrivacyHeader => '海報裁切與隱私保護';

  @override
  String get nsfwConfigAutoCropTitle => '自動右半封面裁切（47.2%）';

  @override
  String get nsfwConfigAutoCropSubtitle => '自動從橫版封面右側 47.2% 裁切 2:3 豎版海報。';

  @override
  String get nsfwConfigBlurTitle => '隱私模糊模式';

  @override
  String get nsfwConfigBlurSubtitle => '進入私密庫時預設對海報與背景縮圖套用高斯模糊。';

  @override
  String get nsfwConfigPinLockHeader => '私密庫 PIN 鎖';

  @override
  String get nsfwConfigPinActiveTag => '已設定';

  @override
  String get nsfwConfigPinNoneTag => '未設定';

  @override
  String get nsfwConfigNewPinLabel => '新 PIN（至少 4 位）';

  @override
  String get nsfwConfigSetPinLabel => '設定 PIN（至少 4 位）';

  @override
  String get nsfwConfigChangePinBtn => '修改 PIN';

  @override
  String get nsfwConfigSetPinBtn => '設定 PIN';

  @override
  String get nsfwConfigClearPinBtn => '清除 PIN';

  @override
  String get nsfwConfigPinMinCharsError => 'PIN 至少需要 4 位字元或數字';

  @override
  String get nsfwConfigPinUpdatedMsg => '私密庫 PIN 已更新';

  @override
  String get nsfwConfigPinClearedMsg => '私密庫 PIN 已清除';

  @override
  String get nsfwConfigSavedMsg => '設定已儲存';

  @override
  String get nsfwConfigSaveSettingsBtn => '儲存設定';

  @override
  String get nsfwConfigSaving => '儲存中…';

  @override
  String get nsfwDisclaimerTitle => '18+ 成人內容與合規免責聲明';

  @override
  String get nsfwDisclaimerIntro =>
      '啟用官方 NSFW 中繼資料與私密庫外掛（Peach-Mitao + MHTI）前，請完整閱讀以下 6 項條款並勾選確認。';

  @override
  String get nsfwDisclaimerClause1Title => '1. 年齡要求（18+ / 法定成年）';

  @override
  String get nsfwDisclaimerClause1Body =>
      '您確認自己已年滿 18 週歲，並已達到您所在國家、地區或司法管轄區規定的法定成年年齡，依法有權查閱成人向媒體中繼資料及管理個人私有影音檔案。本外掛嚴禁未成年人啟用；若目前裝置由家庭成員或他人共用，請務必設定私密庫 PIN 鎖並謹慎啟用。';

  @override
  String get nsfwDisclaimerClause2Title => '2. 純淨本地與個人片庫工具（零內建內容）';

  @override
  String get nsfwDisclaimerClause2Body =>
      'Fira Player 是一款純粹的本地與 NAS 影音播放器。本應用程式及本官方外掛均不內建、不託管、不散佈、也不索引任何成人影音媒體、線上播放網址、磁力／種子搜尋站或預置第三方成人刮削網站。即使不啟用任何線上中繼資料查詢，您本地或 NAS 目錄中自備的 .nfo 檔案與封面圖片仍可完全離線讀取與展示。';

  @override
  String get nsfwDisclaimerClause3Title => '3. 使用者自身法律與合規責任';

  @override
  String get nsfwDisclaimerClause3Body =>
      '您對個人本地硬碟、NAS 或私有伺服器中儲存的所有媒體檔案的合法來源、持有權限與使用行為承擔全部法律及監管合規責任。對於您自行填寫的 TMDB API 金鑰或自訂 MetaTube / MHTI 相容後端服務，您亦須自行確保其符合當地法律法規及目標服務的條款要求。';

  @override
  String get nsfwDisclaimerClause4Title => '4. 第三方中繼資料服務與零遙測隱私保護';

  @override
  String get nsfwDisclaimerClause4Body =>
      '僅當您明確開啟 TMDB R18（include_adult=true）或設定自訂 MetaTube / MHTI 相容中繼資料介面時，Fira Player 才會將從本地檔名解析出的發行番號或標題直接傳送至您指定的伺服器。Fira Player 不運行任何中心中轉伺服器，不收集、不上傳也不記錄您的片庫目錄、觀影日誌或個人身份遙測資料。';

  @override
  String get nsfwDisclaimerClause5Title => '5. 本地隱私隔離與私密庫安全邊界';

  @override
  String get nsfwDisclaimerClause5Body =>
      '標記為 NSFW 的影片及私密媒體源將與一般首頁、片庫、全域搜尋、繼續觀看、智慧合集及觀影統計嚴格隔離。私密庫每次啟動預設處於鎖定狀態，並在應用程式切入背景或隱藏時自動重新上鎖，同時支援可選加鹽 SHA-256 PIN 密碼鎖與縮圖隱私模糊模式。但裝置的實體安全、系統截圖權限、螢幕分享與系統級備份仍由您自行負責保護。';

  @override
  String get nsfwDisclaimerClause6Title => '6. 可隨時撤銷的自願啟用與商店合規聲明';

  @override
  String get nsfwDisclaimerClause6Body =>
      '本官方外掛預設嚴格關閉，且在 App Store 等應用程式商店分發渠道中永久隱藏。您隨時可以在「外掛與規則」頁面關閉本外掛：關閉後將立即停用線上 NSFW 中繼資料查詢與番號／成人動畫解析規則，並立即鎖定且隱藏私密庫 UI 入口，而不會刪除您本地或 NAS 中的任何原始影片檔案。';

  @override
  String get nsfwDisclaimerAcceptCheckbox =>
      '我確認本人已年滿 18 週歲，並已完整閱讀、理解並同意上述全部條款';

  @override
  String get nsfwDisclaimerEnableBtn => '啟用官方外掛';

  @override
  String get nsfwPinUnlockTitle => '解鎖隱私片庫';

  @override
  String get nsfwPinSetTitle => '設定隱私庫 PIN 碼';

  @override
  String get nsfwPinChangeTitle => '修改隱私庫 PIN 碼';

  @override
  String get nsfwPinUnlockSubtitle => '請輸入隱私庫 PIN 碼以於目前工作階段檢視內容。';

  @override
  String get nsfwPinSetSubtitle => '設定 4–12 位數字 PIN 碼。應用程式進入背景時隱私片庫將自動鎖定。';

  @override
  String get nsfwPinFieldLabel => 'PIN 碼';

  @override
  String get nsfwPinNewFieldLabel => '新 PIN 碼';

  @override
  String get nsfwPinConfirmFieldLabel => '確認 PIN 碼';

  @override
  String get nsfwPinErrorEmpty => '請輸入 PIN 碼。';

  @override
  String get nsfwPinErrorTooShort => 'PIN 碼至少需要 4 位數字。';

  @override
  String get nsfwPinErrorMismatch => '兩次輸入的 PIN 碼不一致。';

  @override
  String get nsfwPinErrorIncorrect => 'PIN 碼錯誤，請重試。';

  @override
  String get nsfwPinRemoveBtn => '移除 PIN';

  @override
  String get nsfwPinUnlockBtn => '解鎖';

  @override
  String get nsfwPinSaveBtn => '儲存 PIN 碼';

  @override
  String get nsfwVaultTitle => '隱私片庫';

  @override
  String get nsfwVaultBackTooltip => '返回';

  @override
  String get nsfwVaultDisabledTitle => '隱私片庫未啟用';

  @override
  String get nsfwVaultDisabledBody =>
      '請先在外掛中心啟用「官方 NSFW 中繼資料外掛」以存取隔離的本地隱私片庫。未啟用時不會載入或顯示任何隱私資料。';

  @override
  String get nsfwVaultBackToLibrary => '返回片庫';

  @override
  String get nsfwVaultLockedTitle => '隱私片庫已鎖定';

  @override
  String get nsfwVaultLockedPinBody => '輸入隱私庫 PIN 碼以解鎖目前工作階段。應用程式退至背景時會自動重新鎖定。';

  @override
  String get nsfwVaultLockedNoPinBody =>
      '解鎖目前工作階段以瀏覽隔離的本地隱私片庫。應用程式退至背景時會自動重新鎖定。';

  @override
  String get nsfwVaultUnlockBtn => '解鎖隱私片庫';

  @override
  String get nsfwVaultUnlockedSession => '目前工作階段已解鎖';

  @override
  String nsfwVaultItemCount(int count) {
    return '共 $count 項隔離內容';
  }

  @override
  String get nsfwVaultBlurTooltipOn => '關閉封面模糊';

  @override
  String get nsfwVaultBlurTooltipOff => '開啟封面模糊';

  @override
  String get nsfwVaultBlurShort => '模糊';

  @override
  String get nsfwVaultBlurredLabel => '已模糊';

  @override
  String get nsfwVaultClearLabel => '清晰';

  @override
  String get nsfwVaultLockBtn => '鎖定';

  @override
  String get nsfwVaultPinUpdatedSnack => '隱私庫 PIN 碼設定已更新。';

  @override
  String get nsfwVaultSearchHint => '搜尋番號（如 ABC-123）或標題';

  @override
  String get nsfwVaultSortTooltip => '排序';

  @override
  String get nsfwVaultSortRecentlyAdded => '最近新增';

  @override
  String get nsfwVaultSortReleaseCode => '番號 A–Z';

  @override
  String get nsfwVaultSortTitle => '標題 A–Z';

  @override
  String get nsfwVaultSortYear => '年份倒序';

  @override
  String get nsfwVaultSortRating => '評分最高';

  @override
  String get nsfwVaultFilterSubtitled => '中字 (-C)';

  @override
  String get nsfwVaultFilterUncensored => '無碼 (-U)';

  @override
  String get nsfwVaultFilterClear => '清除篩選';

  @override
  String get nsfwVaultClearFilters => '清除篩選';

  @override
  String get nsfwVaultFacetPerformers => '演員';

  @override
  String get nsfwVaultFacetStudios => '片商 / 廠牌';

  @override
  String get nsfwVaultFacetSeries => '系列';

  @override
  String get nsfwVaultLoadFailed => '載入失敗';

  @override
  String get nsfwVaultRetry => '重試';

  @override
  String get nsfwVaultEmptyFilteredTitle => '沒有相符的隱私項目';

  @override
  String get nsfwVaultEmptyFilteredBody => '嘗試調整番號搜尋詞或清除篩選條件。';

  @override
  String get nsfwVaultEmptyTitle => '隱私片庫為空';

  @override
  String get nsfwVaultEmptyBody => '將本地目錄或單一影片標記為隱私項目後，它們將僅顯示於此隔離檢視。';

  @override
  String get nsfwVaultCropCoverTitle => '裁切封面 (2:3)';

  @override
  String get nsfwVaultCropCoverSubtitle => '從本地橫版封面右側自動裁切 2:3 海報';

  @override
  String get nsfwVaultMoveOutTitle => '移出隱私片庫';

  @override
  String get nsfwVaultMoveOutSubtitle => '恢復顯示於一般片庫中';

  @override
  String get nsfwVaultMovedOutSnack => '已移出隱私片庫。';

  @override
  String get nsfwVaultCoverCroppedSnack => '封面已裁切為 2:3 豎版海報。';

  @override
  String nsfwVaultCropFailedSnack(String error) {
    return '裁切封面失敗：$error';
  }

  @override
  String nsfwVaultActionFailedSnack(String error) {
    return '操作失敗：$error';
  }

  @override
  String get nsfwDetailSectionTitle => '發行與封面資訊';

  @override
  String get nsfwDetailCropLandscapeBtn => '裁切封面 (2:3)';

  @override
  String get nsfwDetailTagSubtitled => '-C 中字';

  @override
  String get nsfwDetailTagUncensored => '-U 無碼';

  @override
  String nsfwDetailTagStudio(String name) {
    return '片商 · $name';
  }

  @override
  String nsfwDetailTagMaker(String name) {
    return '廠牌 · $name';
  }

  @override
  String nsfwDetailTagSeries(String name) {
    return '系列 · $name';
  }

  @override
  String get onlineSubTitle => '線上字幕檢索';

  @override
  String get onlineSubProvidersSubtitle =>
      'SubtitleCat · 迅雷 · 射手 · OpenSubtitles';

  @override
  String get onlineSubHashMatchChip => '支援檔案雜湊配對';

  @override
  String get onlineSubQueryHint => '輸入影片標題搜尋字幕…';

  @override
  String get onlineSubSearchBtn => '搜尋';

  @override
  String get onlineSubEnterTitleError => '請輸入片名關鍵字進行檢索';

  @override
  String get onlineSubCoreUnavailable => '原生核心未載入，暫無法連線檢索字幕';

  @override
  String get onlineSubNoMatches => '未找到相符字幕，請嘗試精簡片名或使用英文原名搜尋';

  @override
  String onlineSubAllProvidersFailed(String error) {
    return '所有字幕源均檢索失敗，請檢查網路連線後重試（$error）';
  }

  @override
  String get onlineSubDownloading => '正在下載並掛載字幕…';

  @override
  String get onlineSubDownloadCoreUnavailable => '下載失敗：核心服務未就緒';

  @override
  String get onlineSubBadgeHashMatch => '雜湊精確配對';

  @override
  String get onlineSubBadgeTrusted => '可信來源';

  @override
  String get onlineSubDownloadTooltip => '下載並掛載';

  @override
  String get onlineSubProviderThunder => '迅雷';

  @override
  String get onlineSubProviderShooter => '射手';

  @override
  String get onlineSubProviderZimuku => '字幕庫';

  @override
  String get onlineSubLangZhCn => '簡體中文';

  @override
  String get onlineSubLangZhTw => '繁體中文';

  @override
  String get onlineSubLangEn => '英文';

  @override
  String get onlineSubLangJa => '日文';

  @override
  String get navNsfw => '成人';

  @override
  String get nsfwHubModeOnline => '線上 NSFW';

  @override
  String get nsfwHubModeVault => '私密保險庫';

  @override
  String get nsfwOnlineSearchHint => '檢索線上 NSFW 規則（片名、番號、演員…）';

  @override
  String get nsfwOnlineManageRules => '管理規則';

  @override
  String get nsfwOnlineRulesSheetTitle => 'NSFW 線上規則管理';

  @override
  String get nsfwOnlineRulesDisclaimer =>
      '合規聲明：Fira Player 不內建任何成人站點或片源。所有 Kazumi 相容規則均由使用者自行匯入，並與追番標籤及常規片庫完全隔離儲存。';

  @override
  String get nsfwOnlineEmptyRulesTitle => '尚未匯入 NSFW 線上規則';

  @override
  String get nsfwOnlineEmptyRulesBody =>
      '請匯入使用者自備的 Kazumi 相容 JSON、Base64 或 URL 規則訂閱，即可在此隔離私密空間內線上檢索與播放。';

  @override
  String get nsfwOnlineTabFavorites => '我的收藏';

  @override
  String get nsfwOnlineTabHistory => '觀看歷史';

  @override
  String get nsfwOnlineEmptyFavoritesTitle => '暫無收藏條目';

  @override
  String get nsfwOnlineEmptyFavoritesBody => '收藏任意線上條目，即可在此私密空間內獨立管理清單。';

  @override
  String get nsfwOnlineEmptyHistoryTitle => '暫無線上觀看記錄';

  @override
  String get nsfwOnlineEmptyHistoryBody =>
      '線上 NSFW 規則的播放記錄嚴格隔離保存在此私密空間內，不會洩露至主片庫或追番歷史。';

  @override
  String get nsfwOnlineClearHistory => '清空歷史';

  @override
  String get nsfwOnlineHistoryCleared => '已清空線上 NSFW 觀看歷史';

  @override
  String get nsfwOnlineRuleTestBtn => '測試';

  @override
  String nsfwOnlineRuleTestTitle(String name) {
    return '測試規則：$name';
  }

  @override
  String get nsfwOnlineRuleTestHint => '輸入測試關鍵詞或番號…';

  @override
  String get nsfwOnlineRuleTestEmpty => '該關鍵詞返回 0 條結果。';

  @override
  String get nsfwOnlineCopyBase64 => '複製 Base64';

  @override
  String get nsfwOnlineCopyJson => '複製 JSON';

  @override
  String nsfwOnlineImportedCount(int count) {
    return '已匯入 $count 條 NSFW 規則';
  }

  @override
  String nsfwOnlineSourcesMatched(int hits, int total) {
    return '$hits/$total 源命中';
  }

  @override
  String nsfwOnlineSearchingSources(int completed, int total) {
    return '檢索中 $completed/$total';
  }

  @override
  String nsfwOnlineUnavailableSources(int count) {
    return '$count 個空結果或受限規則源';
  }

  @override
  String get nsfwOnlineRetrySource => '重試';

  @override
  String get nsfwOnlineEditKeyword => '改詞';

  @override
  String get nsfwOnlineOpenBrowser => '瀏覽器';

  @override
  String get nsfwOnlineEpisodeList => '選集列表';

  @override
  String get nsfwOnlineReverseOrder => '倒序';

  @override
  String get nsfwOnlineSwitchSource => '切換來源';

  @override
  String get nsfwOnlineNoRoads => '未從該頁面解析到可播放線路或劇集。';

  @override
  String get nsfwOnlineResolvingStream => '正在嗅探視訊流…';

  @override
  String get officialPluginOpenNsfwTab => '前往 NSFW 標籤';

  @override
  String get officialPluginNsfwTabActiveTag => '導覽欄已啟用';

  @override
  String get appWindowTitle => 'Fira Player · 焰獅影院';

  @override
  String get playerOsdAlwaysOnTop => '視窗置頂';

  @override
  String get playerOsdUnpinWindow => '取消視窗置頂';

  @override
  String get playerOsdBookmarks => '影片書籤';

  @override
  String get librarySortAscShort => '升序';

  @override
  String get librarySortDescShort => '降序';

  @override
  String get mediaProfileRestrictedTitle => '內容已受限';

  @override
  String get mediaProfileRestrictedBody => '目前家庭檔案的內容分級限制了該影片的存取。';

  @override
  String get settingsThemeOledDarkOnlyHint => '僅在深色或跟隨系統深色模式下生效';

  @override
  String get navMore => '更多';

  @override
  String get cmdPaletteOpenUrl => '開啟網路連結 / 串流';

  @override
  String get cmdPaletteSwitchProfile => '切換家庭檔案';

  @override
  String get cmdPaletteScanAll => '掃描全部媒體來源';

  @override
  String get cmdPaletteToggleTheme => '切換外觀主題（深色 / 淺色 / 跟隨系統）';

  @override
  String get cmdPaletteToggleTvMode => '切換 TV 大螢幕遙控模式';

  @override
  String get playlistDropEmpty => '播放清單中未找到可播放的項目。';

  @override
  String playlistDropFailed(String error) {
    return '開啟播放清單失敗：$error';
  }

  @override
  String get libraryNewCustomLibrary => '建立自訂媒體庫';

  @override
  String get navPodcasts => '播客';

  @override
  String get navDiscover => '探索';

  @override
  String get libraryBatchSelect => '批次多選';

  @override
  String get libraryBatchExitSelect => '結束多選';

  @override
  String get bookmarksHubTitle => '影片書籤中心';

  @override
  String get openLocalPlaylistLabel => '開啟本機播放清單';

  @override
  String get shaderStudioTitle => '著色器工坊';

  @override
  String get castManualIpHint => '電視 IP 或 UPnP 位址（如 192.168.1.88）';

  @override
  String get castManualConnect => '連線';

  @override
  String castManualNotFound(String target) {
    return '在 $target 未發現 DLNA 投放裝置';
  }

  @override
  String get castModeDirectBanner => '直連播放 · 電視直接串流';

  @override
  String get castModeRelayBanner => '區域網路中繼中 · 請保持裝置喚醒';

  @override
  String get castResumeLocally => '在本機繼續播放';

  @override
  String get searchPinyinSuggestionsLabel => '本機聯想建議';

  @override
  String get lanPushTitle => '手機掃碼推送（區域網路）';

  @override
  String get lanPushSubtitle => '在同一 Wi-Fi 下使用手機掃碼，即可推送網址、字幕、伺服器位址或 TMDB 金鑰。';

  @override
  String get lanPushScanHint =>
      '在同一 Wi-Fi 下用手機開啟此連結，即可檢視並複製已去識別化的 Markdown 報告。';

  @override
  String lanPushReceivedToast(String kind) {
    return '已收到手機推送：$kind';
  }

  @override
  String get lanPushSecurityNote => '僅限區域網路並採用一次性 192 位元權杖，關閉此視窗後立即關閉連接埠。';

  @override
  String get lanPushRetry => '重試';

  @override
  String get crashBlackboxTitle => '當機與播放診斷';

  @override
  String get crashBlackboxAbnormalExit => '異常結束';

  @override
  String get crashBlackboxNormalExit => '正常結束';

  @override
  String get crashBlackboxQrExport => '掃碼匯出';

  @override
  String get crashBlackboxQrTitle => '掃碼匯出報告到手機';

  @override
  String get crashBlackboxQrUnavailable => '區域網路掃碼匯出需要本機核心處於執行狀態。';

  @override
  String get crashBlackboxClearLogs => '清除日誌';

  @override
  String get crashBlackboxClearedToast => '本機診斷日誌已清除。';

  @override
  String get lanSyncTitle => '區域網路進度同步';

  @override
  String get lanSyncSubtitle =>
      '自動偵測同一 Wi-Fi 下的 Fira Player 裝置，無需 NAS 或伺服器即可合併觀影紀錄與續播進度。';

  @override
  String get lanSyncEnable => '啟用區域網路進度同步';

  @override
  String get lanSyncPrivacyNote => '僅同步進度 · 零憑證傳輸';

  @override
  String lanSyncPeersOnline(int count) {
    return '已找到 $count 台線上裝置';
  }

  @override
  String get lanSyncNoPeers => '正在監聽本機 Wi-Fi… 請在同一網路下的另一台裝置上開啟 Fira Player。';

  @override
  String get lanSyncSyncNow => '立即同步';

  @override
  String lanSyncMergedToast(int merged, int peers) {
    return '區域網路同步完成 · 已合併來自 $peers 台裝置的 $merged 筆進度';
  }

  @override
  String get playerDoviShaderFallback => '實驗性杜比視界 P5 靜態著色器';

  @override
  String get playerDoviShaderFallbackDesc =>
      '對杜比視界 Profile 5 套用實驗性靜態色彩轉換，不處理逐幀 RPU 中繼資料，結果可能不準確。';

  @override
  String get playerLowRamProfileBadge => '低記憶體自適應設定檔';

  @override
  String get playerPgsUnsupportedHint => '目前播放引擎缺少 PGS 圖形字幕解碼器，請改選文字字幕軌。';

  @override
  String get playerLinkRefreshedToast => '串流連結已過期，已自動靜默重新整理。';

  @override
  String get playerStallDowngradePrompt => '偵測到頻繁緩衝卡頓，是否降低畫質以獲得更流暢播放？';

  @override
  String get communitySourceUnofficialBadge => '社群 · 非官方';

  @override
  String get communityBridgeTitle => '通用社群來源橋接';

  @override
  String communitySourcesCountSubtitle(int count) {
    return '已匯入 $count 個使用者自選來源';
  }

  @override
  String get communityAddSourceTitle => '新增社群來源';

  @override
  String get communityAddSourceBtn => '新增來源';

  @override
  String get communityRevokeTooltip => '撤回同意並清除全部來源';

  @override
  String get communitySourceRevokedSnack => '已撤回同意並清除全部已匯入的社群來源。';

  @override
  String communityImportSuccessSnack(int count) {
    return '已匯入 $count 個社群來源。';
  }

  @override
  String get communityUnavailableKidsTitle => '兒童模式下已封鎖';

  @override
  String get communityUnavailableKidsBody => '啟用兒童模式時，所有第三方社群來源均會自動關閉並隱藏。';

  @override
  String get communityUnavailableAppStoreTitle => 'App Store 版本不可用';

  @override
  String get communityUnavailableAppStoreBody =>
      '通用社群來源橋接在 App Store 發行版中已完全關閉。';

  @override
  String get communityConsentGateTitle => '預設關閉 · 須閱讀並同意免責聲明';

  @override
  String get communityConsentGateBody =>
      'Fira Player 零內建任何隨選來源或訂閱清單。僅當您希望自行匯入第三方社群編寫的通用 JSON/XML 來源時再啟用此中立解析器。';

  @override
  String get communityReviewDisclaimerBtn => '閱讀免責聲明並啟用';

  @override
  String get communityUnofficialBannerBody =>
      '使用者自備第三方社群來源 · 與 Fira Player 無關，非官方審核或託管內容。';

  @override
  String communitySearchHint(String name) {
    return '在 $name 中搜尋...';
  }

  @override
  String get communityCategoryAll => '全部';

  @override
  String get communityEmptySourcesTitle => '尚未新增社群來源';

  @override
  String get communityEmptySourcesBody =>
      '點擊上方「新增來源」，匯入您自備的通用 JSON/XML 隨選來源網址或訂閱清單。';

  @override
  String get communitySourcePausedTitle => '此來源已停用';

  @override
  String get communityNoResultsTitle => '暫無相符內容';

  @override
  String get communityPrevPageBtn => '上一頁';

  @override
  String get communityNextPageBtn => '下一頁';

  @override
  String get communityToggleSourceDisable => '停用此來源';

  @override
  String get communityToggleSourceEnable => '啟用此來源';

  @override
  String get communityRemoveSourceMenu => '移除此來源';

  @override
  String get communityImportTabFeedUrl => '隨選來源 URL';

  @override
  String get communityImportTabSubUrl => '訂閱連結';

  @override
  String get communityImportTabPasteJson => '貼上 JSON';

  @override
  String get communitySourceNameLabel => '來源名稱';

  @override
  String get communityPasteJsonLabel => '訂閱清單 JSON 或單一來源 JSON';

  @override
  String get communityQrImportBtn => '掃碼 / 手機推送';

  @override
  String get communityImportSubmitBtn => '匯入';

  @override
  String get communityNoPlayableEpisodes => '此項目暫無可用的 http/https 播放劇集。';

  @override
  String get communityDisclaimerTitle => '通用社群來源橋接免責聲明';

  @override
  String get communityDisclaimerIntro => '在啟用此功能或匯入任何外部社群來源之前，請仔細閱讀以下條款。';

  @override
  String get communityDisclaimerClause1Title => '1. 僅提供中立的通用協定解析器';

  @override
  String get communityDisclaimerClause1Body =>
      'Fira Player 僅提供用於解析社群編寫的通用 JSON/XML 隨選來源與訂閱清單的中立協定解析器，不託管、不索引、不代理亦不快取任何第三方媒體串流。';

  @override
  String get communityDisclaimerClause2Title => '2. 全部來源均來自第三方社群（非官方）';

  @override
  String get communityDisclaimerClause2Body =>
      '所有規則、隨選來源、訂閱清單、中繼資料與播放網址皆完全由社群或使用者自行提供，並非官方內容，與 Fira Player 無任何關聯，亦不代表 Fira Player 之認可或擔保。';

  @override
  String get communityDisclaimerClause3Title => '3. 零內建來源與嚴格存取隔離';

  @override
  String get communityDisclaimerClause3Body =>
      'Fira Player 不內建任何社群來源或預設訂閱清單。此橋接模組預設關閉，於 App Store 版本完全隱藏不可用，於兒童模式自動封鎖，且您可隨時撤回同意並一鍵清除所有已匯入來源。';

  @override
  String get communityDisclaimerClause4Title => '4. 使用者自行承擔法律與著作權合規責任';

  @override
  String get communityDisclaimerClause4Body =>
      '您須自行查核並承擔所匯入的每一個第三方來源與播放內容在您所在地區的著作權、授權及相關法律法規合規責任。';

  @override
  String get communityDisclaimerAcceptCheckbox =>
      '我已瞭解所有社群來源均為非官方第三方內容，與 Fira Player 無關，並願自行承擔全部法律與著作權合規責任。';

  @override
  String get communityDisclaimerCancelBtn => '取消';

  @override
  String get communityDisclaimerConfirmBtn => '同意並啟用';

  @override
  String get commonCancel => '取消';

  @override
  String get pluginsGenericActionFailed => '操作失敗，請稍後重試。';

  @override
  String get communityQrUnsupportedKind => '此 QR Code 資料類型不適用於社群來源匯入。';

  @override
  String get communityStreamBlockedSsrf => '已攔截不安全或內網播放位址。';

  @override
  String get communityErrSsrfBlocked => '安全策略已攔截不安全或內網位址。';

  @override
  String get communityErrInvalidUrl => '連結格式無效，請輸入合法的 http/https 位址。';

  @override
  String get communityErrTimeout => '連線逾時，請稍後重試。';

  @override
  String get communityErrResponseTooLarge => '遠端來源回傳內容超出 4 MiB 安全上限。';

  @override
  String get communityErrRedirectLimit => '遠端來源重新導向次數過多。';

  @override
  String get communityErrParseError => '無法解析此隨選來源或訂閱清單格式。';

  @override
  String get communityErrDisclaimerRequired => '請先閱讀並同意免責聲明。';

  @override
  String get communityErrUnavailable => '通用社群來源橋接目前無法使用或已停用。';

  @override
  String get communityErrHttpError => '無法連線至遠端社群來源，請檢查網路或位址。';

  @override
  String get communityErrGeneric => '操作失敗，請檢查社群來源設定後重試。';

  @override
  String get communityApiUrlLabel => '介面網址（https://...）';

  @override
  String get communitySubManifestUrlLabel => '訂閱清單網址（https://...）';

  @override
  String get communityRevokeConfirmBody =>
      '此操作將關閉通用社群來源橋接，並永久清除全部已匯入的第三方來源。確定繼續？';

  @override
  String get communityRevokeConfirmBtn => '確認清除';

  @override
  String communityRemoveConfirmBody(String name) {
    return '確定從社群來源清單中移除「$name」？';
  }

  @override
  String get communityRemoveConfirmBtn => '移除';

  @override
  String get communityFeedLoadFailedTitle => '載入社群來源失敗';

  @override
  String get castManualProbeFooterTitle => '透過區網 IP / UPnP 位址手動連線';

  @override
  String castManualFoundToast(String name, String host) {
    return '已找到 $name（$host）';
  }

  @override
  String get lanPushKidsBlocked => '兒童模式下已停用區域網路手機推送。';

  @override
  String get lanPushInvalidStreamScheme => '已拒絕不支援的串流協定連結。';

  @override
  String get lanPushIptvImported => '已從手機匯入 IPTV 播放清單。';

  @override
  String lanPushIptvFailed(String error) {
    return 'IPTV 匯入失敗：$error';
  }

  @override
  String lanPushSubtitleSaved(String fileName) {
    return '字幕已儲存：$fileName';
  }

  @override
  String lanPushSubtitleFailed(String error) {
    return '字幕儲存失敗：$error';
  }

  @override
  String get lanPushServerUrlCopied => '伺服器位址已複製，請在片源頁面貼上連線。';

  @override
  String get lanPushTmdbSaved => 'TMDB API 金鑰已儲存。';

  @override
  String lanPushTmdbFailed(String error) {
    return '儲存 TMDB 金鑰失敗：$error';
  }

  @override
  String get lanPushKindStreamUrl => '串流連結';

  @override
  String get lanPushKindIptvUrl => 'IPTV 連結';

  @override
  String get lanPushKindIptvPlaylist => 'IPTV 播放清單';

  @override
  String get lanPushKindCommunitySource => '社群來源';

  @override
  String get lanPushKindSubtitle => '字幕檔案';

  @override
  String get lanPushKindServerUrl => '伺服器位址';

  @override
  String get lanPushKindTmdbKey => 'TMDB 金鑰';

  @override
  String get lanPushSessionExpired => '基於安全考量，QR Code 工作階段已過期。';

  @override
  String get lanPushRegenerateBtn => '重新產生 QR Code';

  @override
  String lanPushExpiresIn(String time) {
    return '剩餘有效時間 $time';
  }

  @override
  String get deepLinkProfileRestricted => '此影片受目前家庭檔案分級限制或無法存取。';

  @override
  String get deepLinkKidsBlockedOpenUrl => '兒童模式下禁止開啟外部網路連結。';

  @override
  String get deepLinkKidsBlockedRuleImport => '兒童模式下禁止匯入規則外掛。';

  @override
  String get deepLinkAppStoreBlockedRuleImport => '應用程式商店版本不支援匯入社群規則外掛。';

  @override
  String get crashBlackboxClearConfirmTitle => '清除診斷日誌？';

  @override
  String get crashBlackboxClearConfirmBody => '此操作將永久刪除本機崩潰紀錄、渲染快照與診斷日誌。';

  @override
  String get crashBlackboxExitHistoryTitle => 'Android 處理程序退出紀錄';

  @override
  String get crashBlackboxRenderSnapshotTitle => 'mpv 算繪快照';

  @override
  String get engineAdvancedTuningTitle => '進階引擎調校';

  @override
  String get engineAdvancedTuningSubtitle => '硬體解碼、HDR 色調映射、音訊直通、快取與 mpv.conf';

  @override
  String get qrPayloadTooLongError => '連結過長，無法產生 QR Code，請直接複製連結。';

  @override
  String get networkReuseSavedHostHeading => '複用已儲存的 NAS / 伺服器（免重複輸入 IP 與密碼）';

  @override
  String get sourcesAddSiblingFolder => '新增同主機其他資料夾';

  @override
  String get sourcesForceRescanSource => '強制重新掃描此來源';

  @override
  String get sourcesScanErrorDetailTitle => '掃描異常詳情';

  @override
  String get sourcesCopyErrorBtn => '複製錯誤';

  @override
  String get sourcesErrorCopied => '已複製錯誤詳情至剪貼簿';

  @override
  String get mediaDetailMetadataLocked => '中繼資料已鎖定';

  @override
  String get mediaDetailMetadataLockedHint =>
      '受本機 NFO lockdata 保護，自動刮削不會覆蓋目前中繼資料。';

  @override
  String get homeRemovedFromContinueWatching => '已從繼續觀看移除';

  @override
  String get downloadsAutoDownloadOff => '關閉';

  @override
  String get downloadsReservedLabel => '預留';

  @override
  String get downloadsSourceChangedNotice => '來源檔案已變更，已中止續傳以避免檔案損壞，請重新下載。';

  @override
  String get downloadsRedownloadBtn => '重新下載';

  @override
  String get downloadsPauseAllBtn => '全部暫停';

  @override
  String get downloadsResumeAllBtn => '全部繼續';

  @override
  String get downloadsRetryFailedBtn => '重試失敗';

  @override
  String get downloadsClearCompletedBtn => '清理已完成';

  @override
  String downloadsBulkPausedCount(int count) {
    return '已暫停 $count 項下載';
  }

  @override
  String downloadsBulkResumedCount(int count) {
    return '已恢復 $count 項下載';
  }

  @override
  String downloadsBulkRetriedCount(int count) {
    return '已重新排隊 $count 項失敗任務';
  }

  @override
  String downloadsBulkClearedCount(int count) {
    return '已清理 $count 項已完成快取';
  }

  @override
  String get downloadsBulkNoneAffected => '佇列中沒有可操作的任務';

  @override
  String get sourcesCancelScanBtn => '取消掃描';

  @override
  String get sourcesScanCancelledSnack => '已取消掃描';

  @override
  String get sourcesDiagnoseBtn => '連線診斷';

  @override
  String get sourcesDiagnoseTitle => '連線診斷報告';

  @override
  String sourcesDiagnoseLatency(int ms) {
    return '$ms ms';
  }

  @override
  String sourcesDiagnoseStage(String stage) {
    return '階段：$stage';
  }

  @override
  String sourcesDiagnoseEntryCount(int count) {
    return '$count 項條目';
  }

  @override
  String get sourcesDiagnoseWritable => '可寫入';

  @override
  String get sourcesDiagnoseReadOnly => '唯讀';

  @override
  String get taskBannerRetryBtn => '重試';

  @override
  String get taskBannerViewErrorBtn => '檢視錯誤';

  @override
  String get taskBannerErrorDialogTitle => '背景任務錯誤詳情';

  @override
  String get editMetaWriteNfoTitle => '儲存時同步寫入 .nfo 檔案';

  @override
  String get editMetaWriteNfoSubtitle =>
      '將修改後的標題、簡介、評分及外部 ID 匯出為本機或可寫入 NAS 的 .nfo 側車檔案。';

  @override
  String editMetaNfoWriteFailed(String error) {
    return '中繼資料已儲存，但寫入 .nfo 失敗：$error';
  }

  @override
  String get scrobblerBangumiSyncWatchingBtn => '同步在看番劇';

  @override
  String scrobblerBangumiWatchingSummary(int count) {
    return 'Bangumi 在看同步完成：共 $count 部在看番劇';
  }

  @override
  String get scrobblerBangumiWatchingEmpty => 'Bangumi 已連通，目前尚無在看番劇';

  @override
  String get scrobblerSimklSyncHistoryBtn => '同步觀看歷史';

  @override
  String scrobblerSimklSyncSummary(int pulled, int matched, int updated) {
    return 'Simkl 同步完成：拉取 $pulled 筆，比對 $matched 筆，更新 $updated 筆';
  }

  @override
  String get scrobblerSimklSyncOk => 'Simkl 憑證驗證通過，觀看歷史已同步';

  @override
  String get crashBlackboxPerfTelemetryTitle => '效能遙測（P95 延遲）';

  @override
  String get crashBlackboxPerfTelemetryEmpty => '本次工作階段尚未採集到延遲樣本。';

  @override
  String get doviWizardEntryTitle => '杜比視界 P5 + RPU 本機自檢';

  @override
  String get doviWizardEntrySubtitle => '使用內建 720p24 合成色卡與即時遙測驗證 IPTPQc2 重塑鏈路';

  @override
  String get doviWizardPageTitle => '杜比視界 P5 自檢精靈';

  @override
  String get doviWizardStepProbe => '1. 環境探測';

  @override
  String get doviWizardStepCard => '2. 即時色卡';

  @override
  String get doviWizardStepVerdict => '3. 診斷結論';

  @override
  String get doviWizardBackBtn => '返回';

  @override
  String get doviWizardReprobeBtn => '重新探測';

  @override
  String get doviWizardStartCardBtn => '開始色卡實測';

  @override
  String get doviWizardResolvedRouteTitle => '目前解析的杜比視界 P5 路由';

  @override
  String get doviWizardRouteTier3Media3 => 'Tier 3 · Android Media3 硬體杜比視界';

  @override
  String get doviWizardRouteTier2AndroidHdr10 =>
      'Tier 2 · Android libmpv HDR10 (Vulkan)';

  @override
  String get doviWizardRouteTier2DesktopHdr => 'Tier 2 · 桌面原生 HDR10 / EDR';

  @override
  String get doviWizardRouteTier1LibmpvSdr => 'Tier 1 · libmpv SDR 色調映射';

  @override
  String get doviWizardManifestSectionTitle => '內建 libmpv 與 libdovi 建置能力';

  @override
  String get doviWizardManifestPresentLabel => '能力清單 (Manifest v2)';

  @override
  String get doviWizardPlHaveDoviLabel => 'libplacebo PL_HAVE_DOVI';

  @override
  String get doviWizardPlHaveLibdoviLabel => 'libplacebo PL_HAVE_LIBDOVI';

  @override
  String get doviWizardLibdoviVersionLabel => 'libdovi 版本';

  @override
  String doviWizardRpuSymbolsLabel(int present, int total) {
    return 'RPU 關鍵符號 ($present/$total)';
  }

  @override
  String get doviWizardPlatformSectionTitle => '顯示與硬體解碼能力';

  @override
  String get doviWizardAndroidDisplayDvLabel => '螢幕支援杜比視界';

  @override
  String get doviWizardAndroidDisplayHdr10Label => '螢幕支援 HDR10 / HDR10+';

  @override
  String get doviWizardAndroidHwDvP5Label => 'MediaCodec 硬體 DV P5';

  @override
  String get doviWizardMaxLuminanceLabel => '峰值亮度';

  @override
  String get doviWizardDesktopBackendLabel => '桌面 HDR 後端';

  @override
  String get doviWizardDesktopRenderModeLabel => '算繪模式';

  @override
  String get doviWizardDesktopHdrSupportedLabel => '顯示器支援 HDR';

  @override
  String get doviWizardDesktopHdrActiveLabel => '系統 HDR / EDR 已開啟';

  @override
  String get doviWizardDesktopAcmLabel => 'Windows ACM 已開啟';

  @override
  String get doviWizardDesktopSdrWhiteLabel => 'SDR 白點亮度';

  @override
  String get doviWizardStatusYes => '支援';

  @override
  String get doviWizardStatusNo => '否';

  @override
  String get doviWizardStatusUnavailable => '不可用';

  @override
  String doviWizardNitsValue(int nits) {
    return '$nits nits';
  }

  @override
  String get doviWizardTierOverrideLabel => '測試通道';

  @override
  String get doviWizardTierAuto => '自動';

  @override
  String get doviWizardTierMedia3 => 'Tier 3 Media3';

  @override
  String get doviWizardTierAndroidHdr10 => 'Tier 2 HDR10';

  @override
  String get doviWizardTierDesktopHdr => '桌面原生 HDR';

  @override
  String get doviWizardTierLibmpvSdr => 'Tier 1 libmpv';

  @override
  String get doviWizardUnderlayActiveHint => '原生硬體底層表面已掛載——請對比上方即時畫面與下方基準色塊。';

  @override
  String get doviWizardPlaybackStarting => '正在啟動杜比視界 Profile 5 色卡…';

  @override
  String doviWizardPlaybackError(String error) {
    return '播放失敗：$error';
  }

  @override
  String get doviWizardSwatchesTitle => '校準基準色卡（3×2）';

  @override
  String get doviWizardSwatchesSubtitle =>
      '將即時畫面與下方 6 塊校準色標比對。若未完成 IPTPQc2 重塑，紅塊會偏紫、藍塊會偏綠、膚色會偏紫。';

  @override
  String get doviWizardSwatchDiffuseWhite => '漫反射白';

  @override
  String get doviWizardSwatchNeutralGray => '18% 中性灰';

  @override
  String get doviWizardSwatchCinemaRed => '影院紅';

  @override
  String get doviWizardSwatchEmeraldGreen => '祖母綠';

  @override
  String get doviWizardSwatchCobaltBlue => '鈷藍';

  @override
  String get doviWizardSwatchWarmSkin => '暖膚色';

  @override
  String doviWizardUnreshapedCue(String hex) {
    return '異常發色：$hex';
  }

  @override
  String get doviWizardTelemetryTitle => '即時管線遙測';

  @override
  String get doviWizardBadgeContainerP5 => '已識別 DV P5 容器';

  @override
  String get doviWizardBadgeRpuActive => 'RPU 重塑生效';

  @override
  String get doviWizardBadgeRpuInactive => 'RPU 未生效';

  @override
  String get doviWizardBadgeShaderFallback => '靜態著色器回退';

  @override
  String get doviWizardMetricVo => '視訊輸出 (VO)';

  @override
  String get doviWizardMetricHwdec => '解碼器';

  @override
  String get doviWizardMetricMatrix => '色彩矩陣';

  @override
  String get doviWizardMetricTransfer => '色域 / 傳遞函式';

  @override
  String get doviWizardMetricOutTransfer => '輸出 Gamma';

  @override
  String get doviWizardMetricSigPeak => '訊號峰值';

  @override
  String get doviWizardMetricPixFmt => '像素格式';

  @override
  String get doviWizardMetricFrames => '已解碼 / 掉幀';

  @override
  String get doviWizardVisualCheckPrompt => '上方色卡畫面色彩是否準確？';

  @override
  String get doviWizardConfirmAccurate => '色彩準確';

  @override
  String get doviWizardConfirmColorCast => '偏紫 / 偏綠';

  @override
  String get doviWizardConfirmBlackScreen => '黑畫面無影像';

  @override
  String get doviWizardVerdictTier3Title => 'Tier 3 原生硬體杜比視界已驗證';

  @override
  String get doviWizardVerdictTier3Desc =>
      'Android Media3 硬體杜比視界解碼器與杜比視界螢幕已準確算繪 Profile 5 + RPU 畫面。';

  @override
  String get doviWizardVerdictTier2Title => 'Tier 2 HDR10 動態 RPU 重塑已驗證';

  @override
  String get doviWizardVerdictTier2Desc =>
      'libmpv + libplacebo 已將杜比視界 Profile 5 + RPU 準確重塑並直出至 10-bit PQ HDR10 / EDR 顯示表面。';

  @override
  String get doviWizardVerdictTier1Title => 'Tier 1 SDR 動態 RPU 重塑已驗證';

  @override
  String get doviWizardVerdictTier1Desc =>
      'libmpv + libplacebo 已完成杜比視界 Profile 5 + RPU 重塑並準確色調映射至 SDR 顯示輸出。';

  @override
  String get doviWizardVerdictShaderTitle => '實驗性靜態著色器回退生效中';

  @override
  String get doviWizardVerdictShaderDesc =>
      '目前透過 Fira 靜態 IPT-PQ-c2 GLSL 著色器在 vo=gpu 上轉換色彩，不含逐幀動態 RPU 中繼資料；裝置支援時建議優先使用 gpu-next。';

  @override
  String get doviWizardVerdictCastTitle => '偵測到偏色（IPTPQc2 未重塑）';

  @override
  String get doviWizardVerdictCastDesc =>
      '畫面偏紫或偏綠表示杜比視界 Profile 5 的 IPTPQc2 影格未被 libplacebo 或硬體杜比視界解碼器正確重塑。';

  @override
  String get doviWizardVerdictBlackTitle => '偵測到黑畫面';

  @override
  String get doviWizardVerdictBlackDesc =>
      '目前原生算繪表面或解碼通道未能正常輸出影格。建議切回 libmpv 紋理或軟體解碼後重測。';

  @override
  String get doviWizardVerdictUnverifiedTitle => '管線組態異常或未通過遙測校驗';

  @override
  String get doviWizardVerdictUnverifiedDesc =>
      '即時遙測未同時確認杜比視界 Profile 5 容器解析與 RPU 重塑生效。請先套用下方建議修復後重測。';

  @override
  String get doviWizardQuickActionsTitle => '一鍵修復與建議操作';

  @override
  String get doviWizardActionBackendAuto => '將播放核心設為自動';

  @override
  String get doviWizardActionBackendLibmpv => '將播放核心切換為 libmpv';

  @override
  String get doviWizardActionAndroidGpuNext => '啟用 Android gpu-next (Vulkan)';

  @override
  String get doviWizardActionHwdecSoftware => '將解碼切換為純軟解 (CPU)';

  @override
  String get doviWizardActionEnableShader => '開啟實驗性 P5 靜態著色器';

  @override
  String get doviWizardActionDisableShader => '關閉實驗性 P5 靜態著色器';

  @override
  String get doviWizardActionEnableWinHdr => '開啟播放時自動啟用 Windows HDR';

  @override
  String get doviWizardActionRetest => '重新測試色卡';

  @override
  String doviWizardActionAppliedSnack(String action) {
    return '已更新設定：$action';
  }

  @override
  String get doviWizardReportTitle => '無隱私診斷報告';

  @override
  String get doviWizardReportPrivacyNote =>
      '格式 fira.dovi-p5-self-check.v1 —— 僅包含能力標記與管線遙測，不含主機名稱、本機路徑或憑證。';

  @override
  String get doviWizardCopyReportBtn => '複製 JSON 報告';

  @override
  String get doviWizardReportCopiedSnack => '診斷 JSON 已複製到剪貼簿';

  @override
  String get doviWizardDoneBtn => '完成';

  @override
  String get doviWizardFullscreenPreviewBtn => '全螢幕檢視色卡';

  @override
  String get doviWizardExitFullscreenBtn => '結束全螢幕';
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
  String get syncStatsPendingMatch => '待比對';

  @override
  String get syncRetryPending => '掃庫後重試比對';

  @override
  String syncPendingHint(int count) {
    return '有 $count 筆同步紀錄等待本機掃庫比對，完成掃庫後可點擊重試。';
  }

  @override
  String syncRetryPendingDone(int applied, int pending) {
    return '已套用 $applied 筆，仍待比對 $pending 筆';
  }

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

  @override
  String get commonSave => '儲存';

  @override
  String get commonClear => '清除';

  @override
  String get commonCopy => '複製';

  @override
  String get syncOpenWebDashboard => '開啟 fira-node Web 控制台';

  @override
  String syncOpenWebDashboardFailed(String url) {
    return '無法直接開啟瀏覽器，已複製控制台網址：$url';
  }

  @override
  String get aboutDiagnosticsEmpty => '尚無執行期診斷日誌紀錄（目前執行環境乾淨）。';

  @override
  String get aboutDiagnosticsTitle => '執行診斷資訊';

  @override
  String get aboutDiagnosticsCopied => '已複製診斷內容';

  @override
  String get aboutLicenseFiraDesc => '應用程式主程式、UI、媒體庫與 Rust 核心模組（core/crates）。';

  @override
  String get aboutLicenseMpvDesc =>
      '採用 -Dgpl=false / --disable-gpl 動態連結建置；完整支援 4K HDR、硬體解碼與藍光原盤 HDMV / BD-J 選單。';

  @override
  String get aboutLicenseLibassDesc => '高精度 ASS / SSA 特效字幕與內嵌字型原生算繪引擎。';

  @override
  String get aboutLicenseOpenJdkDesc =>
      '獨立存放於 bdj/jre/ 資料夾的精簡 jlink 執行環境（附原始 legal/ 聲明），僅於開啟 BD-J 藍光互動選單時由 LGPL libbluray 動態載入。';

  @override
  String get aboutLicenseDepsDesc =>
      '所有相依套件皆通過 cargo-deny 授權白名單稽核（axum、tokio、rusqlite、rquickjs、wasmi、Anime4K GLSL 著色器等）。';

  @override
  String get aboutLicensesTitle => '開源授權與第三方聲明';

  @override
  String get aboutLicensesIntro => 'Fira Player 嚴格遵守開源授權邊界，用戶端零 GPL 靜態連結相依。';

  @override
  String get aboutLicensesFullPackages => '完整套件授權清單';

  @override
  String get aboutBrandIconsTitle => '應用程式圖示系列（3 款）';

  @override
  String get aboutIconClassicName => '經典焰獅';

  @override
  String get aboutIconClassicDesc => '主品牌標誌：深邃影院黑曜石背景中的金色火焰雄獅。';

  @override
  String get aboutIconReadyName => '蓄勢開映';

  @override
  String get aboutIconReadyDesc => '備選圖示：影院開場瞬間，象徵即點即播的流暢體驗。';

  @override
  String get aboutIconAudioName => '聲歷其境';

  @override
  String get aboutIconAudioDesc => '備選圖示：致敬無損原始碼直通與杜比全景聲沉浸聽感。';

  @override
  String get aboutMascotGalleryTitle => '8 態烈焰小獅情緒插畫';

  @override
  String get aboutMascotHappyName => '開心起舞';

  @override
  String get aboutMascotHappyNote => '歡迎光臨與新增片源時的歡快引導。';

  @override
  String get aboutMascotRoaringName => '烈焰咆哮';

  @override
  String get aboutMascotRoaringNote => '開啟 4K HDR 硬體解碼與高光時刻的滿燃狀態。';

  @override
  String get aboutMascotFlyingName => '展翅飛翔';

  @override
  String get aboutMascotFlyingNote => '掃描媒體庫、免 Key 自動刮削與緩衝載入中。';

  @override
  String get aboutMascotThinkingName => '托腮思考';

  @override
  String get aboutMascotThinkingNote => '搜尋無結果或待確認刮削佇列時的貼心提示。';

  @override
  String get aboutMascotSleepingName => '蜷縮打盹';

  @override
  String get aboutMascotSleepingNote => '睡眠定時與觀影紀錄空閒時的靜謐陪伴。';

  @override
  String get aboutMascotShockedName => '驚訝警覺';

  @override
  String get aboutMascotShockedNote => '網路中斷、檔案失聯或驗證異常時的即時提醒。';

  @override
  String get aboutMascotCheeringName => '星星眼歡呼';

  @override
  String get aboutMascotCheeringNote => '掃描完成、收藏影片與解鎖觀影里程碑。';

  @override
  String get aboutMascotSadName => '失落嘆氣';

  @override
  String get aboutMascotSadNote => '空媒體庫或離線媒體無法存取時的溫柔提示。';

  @override
  String get aboutBrandTitle => 'Fira Player · 焰獅影院';

  @override
  String aboutOpenedLogFolder(String path) {
    return '已開啟日誌資料夾：$path';
  }

  @override
  String aboutLogFolderPath(String path) {
    return '日誌資料夾：$path';
  }

  @override
  String get aboutUnavailable => '無法使用';

  @override
  String aboutExportedDiagnostics(String path) {
    return '已匯出診斷日誌：$path';
  }

  @override
  String get aboutExportDiagnosticsFailed => '匯出診斷日誌失敗';

  @override
  String get aboutSectionSoftwareUpdates => '軟體更新';

  @override
  String get aboutSectionDiagnostics => '診斷與日誌';

  @override
  String get aboutViewLogsTitle => '檢視執行診斷日誌';

  @override
  String aboutViewLogsSubtitleProxy(int port) {
    return '預覽最近執行日誌 · 本機代理 127.0.0.1:$port';
  }

  @override
  String get aboutViewLogsSubtitleDefault =>
      '預覽最近 fira-app.log 與 fira-core.log 執行摘要';

  @override
  String get aboutOpenLogsTitle => '開啟日誌資料夾';

  @override
  String get aboutOpenLogsSubtitle => '在系統檔案管理員中定位本機日誌資料夾';

  @override
  String get aboutExportLogsTitle => '匯出診斷日誌';

  @override
  String get aboutExportLogsSubtitle => '打包系統資訊與最近日誌快照供問題回報使用';

  @override
  String get aboutSectionBrandLegal => '品牌與開源授權';

  @override
  String get aboutBrandGalleryTitle => '品牌圖示與烈焰小獅畫廊';

  @override
  String get aboutBrandGallerySubtitle =>
      '瀏覽 3 款應用程式圖示與 8 態烈焰小獅情緒插畫（PRD 4.5.2）';

  @override
  String get aboutBrandGalleryBadge => '3 圖示 · 8 態';

  @override
  String get aboutLicensesSubtitle =>
      'MPL-2.0 · LGPLv2.1+ libmpv · 獨立 BD-J OpenJDK 21 LTS';

  @override
  String get aboutSectionProjectLinks => '專案連結';

  @override
  String get aboutFollowAuthorXTitle => '追蹤作者 X';

  @override
  String get aboutLinkWebsite => '官方網站';

  @override
  String get aboutLinkGithubRepo => 'GitHub 倉庫';

  @override
  String get aboutLinkReleaseNotes => '版本發佈紀錄';

  @override
  String get aboutLinkReportIssue => '問題回報 (Issues)';

  @override
  String get aboutLinkCopiedFallback => '無法直接開啟瀏覽器，已複製連結到剪貼簿';

  @override
  String aboutFooterCaption(String version) {
    return 'Fira Player v$version · MPL-2.0 開源授權 · Flutter + Rust + LGPL libmpv 驅動';
  }

  @override
  String aboutUpdateInstalledHint(String version) {
    return '目前版本 v$version · 檢查 GitHub Releases 新版本';
  }

  @override
  String get aboutUpdatePillChecking => '檢查中';

  @override
  String get aboutUpdatePillUpToDate => '已是最新';

  @override
  String get aboutUpdatePillRetry => '重試';

  @override
  String get blurayBdjPrepSetup => '正在準備安裝 BD-J 執行環境…';

  @override
  String get blurayBdjDialogTitle => '啟用藍光 BD-J 完整導覽選單';

  @override
  String blurayBdjJavaTooNewBody(String version) {
    return '目前光碟使用 Java BD-J 互動選單。偵測到本機 Java $version，但 Java 24+ 已移除 SecurityManager (JEP 486)，導致 libbluray 無法載入 BD-J。';
  }

  @override
  String get blurayBdjSetupBody =>
      '目前光碟使用 Java BD-J 互動選單（含動態背景、選單、章節與花絮）。一鍵設定官方 Eclipse Temurin JRE 21 LTS 與 LGPL libbluray-j2se 後即可完整進入原盤選單。';

  @override
  String get blurayBdjSkipMenu => '略過選單直接播放正片';

  @override
  String get blurayBdjTryAnyway => '仍嘗試開啟選單';

  @override
  String get blurayBdjInstallBtn => '一鍵安裝 BD-J 環境';

  @override
  String get blurayPrepInstall => '正在準備安裝…';

  @override
  String get blurayCardTitle => '藍光原盤完整導覽選單 · HDMV & BD-J';

  @override
  String get blurayCardSubtitle =>
      '載入 BDMV 資料夾或 .iso 映像檔時如實體藍光機般優先進入原盤開場互動介面（動態背景、正片播放、章節、音軌字幕與花絮），全程 LGPL 合規。';

  @override
  String get blurayRecheckTooltip => '重新偵測執行環境';

  @override
  String get blurayAndroidReadyNotice =>
      'Android 藍光完整導覽選單 (HDMV & BD-J) 已就緒：已偵測到 Android ARM64 JRE 與 libbluray-j2se。';

  @override
  String get blurayAndroidPendingNotice =>
      'Android BD-J 執行環境待安裝：尚未偵測到 Android ARM64 JRE (libjvm.so) 或含 libbluray 的 libmpv.so。可在下方指定本機 Android JRE / BD-J JAR 資料夾；未設定前開啟原盤將自動使用原生 BDMV 標題 / 章節 / 花絮選單播放。';

  @override
  String blurayJavaTooNewWarning(String version) {
    return '偵測到 Java $version（JEP 486 移除 SecurityManager，不相容 BD-J）。請點擊下方一鍵安裝官方 Temurin JRE 21 LTS。';
  }

  @override
  String get blurayAlwaysBootMenuTitle => '優先進入原盤完整互動選單（不略過選單）';

  @override
  String get blurayAlwaysBootMenuSubtitle => '關閉時將略過光碟選單並直接播放最長主正片';

  @override
  String get blurayBypassUoTitle => '解除光碟禁止操作限制（UO Bypass）';

  @override
  String get blurayBypassUoSubtitle => '允許隨時略過片頭版權警告並自由呼出 Top / Popup 選單';

  @override
  String get blurayRegionCodeLabel => '藍光區碼（Region Code）';

  @override
  String get blurayRegionA => 'A 區（美洲 / 日 / 港 / 台 / 韓）';

  @override
  String get blurayRegionB => 'B 區（歐洲 / 非洲 / 澳洲）';

  @override
  String get blurayRegionC => 'C 區（中國大陸 / 俄 / 印）';

  @override
  String get blurayRegionAuto => '自動';

  @override
  String get blurayVerifyRuntimeBtn => '重新驗證 BD-J 執行環境';

  @override
  String get blurayInstallRuntimeBtn => '一鍵安裝 BD-J 環境 (JRE 21 + JAR)';

  @override
  String get blurayPickJavaEmpty => '指定本機 JRE 8–21 資料夾';

  @override
  String get blurayPickJavaSet => '已指定 JRE 資料夾';

  @override
  String get blurayPickJarEmpty => '指定 libbluray-j2se.jar';

  @override
  String get blurayPickJarSet => '已指定 BD-J JAR';

  @override
  String get blurayPickKeydbEmpty => '設定 AACS KEYDB.cfg（選填）';

  @override
  String get blurayPickKeydbSet => '已設定 KEYDB.cfg';

  @override
  String blurayJavaBundled(int major) {
    return '內建精簡 JRE $major（免設定）';
  }

  @override
  String blurayJavaDownloaded(int major) {
    return '已下載 JRE $major';
  }

  @override
  String blurayJavaCustom(int major) {
    return '自訂 JRE $major';
  }

  @override
  String blurayJavaSystem(int major) {
    return '系統 JRE $major';
  }

  @override
  String blurayJavaIncompatibleBadge(String version) {
    return 'Java $version 不相容 BD-J';
  }

  @override
  String get blurayJavaAndroidPendingBadge => 'Android ARM64 JRE 待安裝';

  @override
  String get blurayJavaMissingBadge => '未安裝 JRE 8–21';

  @override
  String get blurayJavaUnsupportedBadge => '目前平台不支援 BD-J';

  @override
  String get blurayJarBuiltInPrefix => '內建 BD-J JAR ';

  @override
  String get blurayJarMissingBadge => '缺少 libbluray-j2se.jar';

  @override
  String get blurayLibblurayReadyBadge => 'libbluray HDMV / ISO 就緒';

  @override
  String get blurayAndroidFallbackBadge =>
      '原生 BDMV 選單回退（待接入 Android libbluray）';

  @override
  String get blurayLibmpvNoLibblurayBadge => 'libmpv 未含 libbluray';

  @override
  String get integrationsCredentialCleared => '已清除憑證';

  @override
  String get integrationsSavedToKeychain => '已安全儲存至系統鑰匙圈';

  @override
  String get integrationsDandanplayBothRequired => '請同時填寫 App ID 與 App Secret';

  @override
  String get integrationsDandanplayCleared => '已清除彈彈Play憑證';

  @override
  String get integrationsCardTitle => '字幕、彈幕與 AI 翻譯鑰匙圈憑證';

  @override
  String get integrationsCardSubtitle =>
      '依需求設定 OpenSubtitles、彈彈Play 與 AI 雙語字幕翻譯金鑰，皆安全存入系統加密鑰匙圈。';

  @override
  String get integrationsOpensubtitlesSubtitle => '線上比對下載多語言外掛字幕（ENR-05）';

  @override
  String get integrationsConfigureBtn => '設定';

  @override
  String get integrationsDandanplayTitle => '彈彈Play (DanDanPlay)';

  @override
  String get integrationsDandanplaySubtitle => '影片雜湊自動比對番劇彈幕（ENR-07）';

  @override
  String get integrationsAiTranslatorTitle => 'AI 雙語字幕翻譯金鑰';

  @override
  String get integrationsAiTranslatorDialogTitle => 'AI 雙語字幕翻譯 API Key';

  @override
  String get integrationsAiTranslatorSubtitle =>
      '支援 ASS/SRT/VTT 遠端與本機雙語字幕即時快取翻譯（ENR-06）';

  @override
  String get integrationsKeychainNote => '金鑰僅加密寫入本機系統鑰匙圈，絕不以明文寫入磁碟。';

  @override
  String get integrationsDandanplayPartialError =>
      '請同時填寫 App ID 與 App Secret，或點選清除來移除。';

  @override
  String get integrationsDandanplayEmptyError => '請輸入 App ID 與 App Secret。';

  @override
  String get integrationsDandanplayDialogTitle => '彈彈Play (DanDanPlay) 憑證';

  @override
  String get integrationsDandanplayDialogNote =>
      '用於依據影片雜湊自動精準比對彈幕（憑證僅寫入系統鑰匙圈）。';

  @override
  String get engineCardTitle => '視訊引擎 · 4K HDR 與硬體解碼調校';

  @override
  String get engineCardSubtitle =>
      '基於開源 libmpv + FFmpeg + libplacebo + libass，支援 4K 10bit HEVC/AV1 硬體解碼、HDR10/HLG/杜比視界色域映射、16 MiB 代理預讀與完整 ASS 特效字幕。';

  @override
  String get engineHwdecLabel => '硬體解碼模式';

  @override
  String get engineHwdecAuto => '自動硬解（推薦）';

  @override
  String get engineHwdecGpuCopy => 'GPU 複製硬解';

  @override
  String get engineHwdecGpuDirect => 'GPU 直通硬解';

  @override
  String get engineHwdecSoftware => '純軟解 (CPU)';

  @override
  String get engineRenderProfileLabel => '流暢度與算繪檔位';

  @override
  String get engineRenderSmooth => '極致流暢 (4K60)';

  @override
  String get engineRenderBalanced => '均衡畫質（推薦）';

  @override
  String get engineRenderCinema => '影院高畫質';

  @override
  String get engineAndroidRendererLabel => 'Android 算繪後端（旗艦機推薦自動 / gpu-next）';

  @override
  String get engineAndroidRendererAuto => '自動（推薦）';

  @override
  String get engineAndroidRendererMediacodec => 'mediacodec 直出';

  @override
  String get enginePlaybackBackendLabel => '播放核心與真 HDR 硬體直出';

  @override
  String get enginePlaybackBackendAuto => '自動 (智慧真 HDR / 杜比視界)';

  @override
  String get enginePlaybackBackendNativeHdrAndroid =>
      'Media3 硬體直出 (杜比視界 / 真 HDR)';

  @override
  String get enginePlaybackBackendNativeHdrPc => 'gpu-next 原生表面 (10-bit 真 HDR)';

  @override
  String get enginePlaybackBackendLibmpv => 'libmpv (ASS 特效字幕 / 著色器)';

  @override
  String get enginePlaybackBackendHint =>
      '自動模式下：Android 端採用 3 級杜比視界路由（Tier 3：螢幕與硬解支援目前 DV Profile 或 HDR10/HLG 且無 ASS/光碟時走 Media3 SurfaceView 直出；Tier 2：HDR10 螢幕走 Android libmpv HDR10 Vulkan SurfaceView；Tier 1：libmpv SDR 色調映射，舊裝置可選靜態 P5 著色器回退）。桌面端：Windows 預設走 libmpv 紋理，HDR 螢幕播放 DV P5 自動切 D3D11 原生 HDR10；macOS EDR 與 Linux Wayland (wp_color_management) 在系統 HDR/EDR 開啟時自動直出真 HDR10。';

  @override
  String get engineHdrToneMappingLabel => 'HDR / 杜比視界 色調映射';

  @override
  String get engineHdrPassthrough => 'HDR 直出';

  @override
  String get engineHdrBrightnessLabel => 'HDR→SDR 亮度預設（改善一般螢幕偏暗泛灰）';

  @override
  String get engineHdrBrightNatural => '自然';

  @override
  String get engineHdrBrightBright => '明亮（推薦）';

  @override
  String get engineHdrBrightVivid => '更亮';

  @override
  String get engineHdrBrightRaw => '原始映射';

  @override
  String get engineDemuxerCacheLabel => '解封裝緩衝上限（4K 建議設為 150 MB）';

  @override
  String get engineLibassTitle => '原生 libass 特效字幕與內嵌字型算繪';

  @override
  String get engineLibassSubtitle =>
      '桌面端 GPU 原生算繪複雜番劇 ASS 螢幕字、卡拉 OK 特效與 MKV 內嵌字型';

  @override
  String get enginePassthroughLabel =>
      'HDMI / SPDIF 原始碼音訊直通（含 Atmos / DTS:X / TrueHD）';

  @override
  String get enginePassthroughOff => '關閉 (PCM)';

  @override
  String get enginePassthroughAll => '全部直通';

  @override
  String get enginePassthroughDolby => '僅 Dolby';

  @override
  String get enginePassthroughDts => '僅 DTS';

  @override
  String get engineDebandTitle => '去色帶濾鏡 (Deband)';

  @override
  String get engineDebandSubtitle => '平滑低位元率番劇暗部色階斷層（略增 GPU 負載）';

  @override
  String get engineLoudnormTitle => '音訊響度均衡 (Loudnorm)';

  @override
  String get engineLoudnormSubtitle => '自動平衡不同片源音量差異，避免爆炸聲過響或人聲過小';

  @override
  String get engineDeinterlaceLabel => '去交錯掃描 (Deinterlace)';

  @override
  String get engineDeinterlaceOff => '關閉';

  @override
  String get engineDeinterlaceAuto => '自動';

  @override
  String get engineDeinterlaceOn => '強制開啟';

  @override
  String get engineCustomMpvLabel => '自訂 mpv.conf 原始參數（每行一筆 key=value）';

  @override
  String engineCustomMpvSaved(int count) {
    return '已儲存自訂 mpv.conf（有效項目 $count 筆）';
  }

  @override
  String get engineCustomMpvApplyBtn => '套用 mpv.conf';

  @override
  String get scrobblerTraktDeviceHint => '請在瀏覽器開啟連結並輸入上方裝置碼，接著點選「驗證授權」。';

  @override
  String get scrobblerTraktAuthSuccessDetail => 'Trakt 裝置碼授權成功，存取權杖已加密存入系統鑰匙圈。';

  @override
  String get scrobblerTraktAuthSuccessSnack => 'Trakt 授權成功';

  @override
  String scrobblerTraktAuthFailed(String status) {
    return '授權已失效或遭拒絕（$status），請重新發起。';
  }

  @override
  String scrobblerTraktAuthWaiting(String status) {
    return '等待確認中（狀態：$status），請完成網頁授權後再次點選驗證。';
  }

  @override
  String get scrobblerOauthLinkedBadge => 'OAUTH 已授權';

  @override
  String get scrobblerCopyDeviceCodeTooltip => '複製裝置碼';

  @override
  String get scrobblerVerifyAuthBtn => '驗證授權狀態';

  @override
  String get scrobblerClearSimklBtn => '清除 Simkl';

  @override
  String get scrobblerTraktDeviceAuthBtn => 'Trakt 裝置碼授權';

  @override
  String get settingsSecretKeychainNote => '憑證僅加密寫入本機系統鑰匙圈，絕不回傳前端或明文寫入磁碟。';

  @override
  String get settingsCatAppearance => '外觀與 TV 模式';

  @override
  String get settingsCatLibrary => '媒體庫與刮削來源';

  @override
  String get settingsCatSync => '同步與觀影紀錄';

  @override
  String get settingsCatPlayback => '播放與解碼引擎';

  @override
  String get settingsCatAbout => '更新與關於';

  @override
  String get settingsMetadataTitle => '中繼資料刮削（免 Key 開箱可用）';

  @override
  String get settingsMetadataDesc =>
      '無需 API Key 即可開箱自動刮削：本機 NFO 優先，串聯 Apple iTunes、TVMaze、Bangumi、AniList 與 IMDb；填寫個人 TMDB Key 可進一步增強。';

  @override
  String get settingsAutoEnrichToggle => '掃描後自動免 Key 連網刮削';

  @override
  String get settingsSharedScanIndexToggle => 'NAS 共享掃描索引（.fira/index）';

  @override
  String get settingsTmdbDialogTitle => '設定 TMDB Key（選填增強）';

  @override
  String get settingsTmdbConfigured => 'TMDB 已設定';

  @override
  String get settingsTmdbKeyBtn => 'TMDB Key（選填）';

  @override
  String get settingsBangumiDialogTitle => '設定 Bangumi Token（選填）';

  @override
  String get settingsBangumiConfigured => 'Bangumi 已設定';

  @override
  String get settingsBangumiTokenBtn => 'Bangumi Token';

  @override
  String settingsReviewQueueBtn(int count) {
    return '待確認佇列 ($count)';
  }

  @override
  String get settingsLibraryHealthSubtitle =>
      '檢查重複版本、缺少海報、未比對中繼資料、失效檔案與藍光原盤 BDMV 索引';

  @override
  String get settingsAboutSectionHeading => '關於與更新';

  @override
  String get discInvalidPathError =>
      '所選路徑不是有效的藍光原盤 (BDMV)、DVD (VIDEO_TS) 或 .iso 映像檔';

  @override
  String get discSubtitleDvdMenu => 'DVD 原盤互動式選單';

  @override
  String get discSubtitleBlurayIsoMenu => '藍光 ISO 完整導覽選單';

  @override
  String get discSubtitleBlurayIsoMain => '藍光 ISO 正片播放';

  @override
  String get discSubtitleBlurayBdjMenu => '藍光完整導覽選單 (BD-J / HDMV)';

  @override
  String get discSubtitleBlurayHdmvMenu => '藍光完整導覽選單 (HDMV)';

  @override
  String discBlurayOpenFailed(String error) {
    return '藍光原盤解析失敗：$error';
  }

  @override
  String get discPickerFolderTitle => '開啟光碟資料夾（BDMV / VIDEO_TS）';

  @override
  String get discPickerFolderSubtitle => '支援藍光 HDMV / BD-J 與 DVD 互動式滑鼠／鍵盤選單導覽';

  @override
  String get discPickerIsoTitle => '開啟光碟映像檔 (.iso)';

  @override
  String get discPickerIsoSubtitle => '直接掛載 Blu-ray / DVD ISO 原盤選單';

  @override
  String get dlnaUrlRequiredError =>
      '請輸入 DLNA 裝置描述 XML 網址（如 http://192.168.1.2:8200/rootDesc.xml）';

  @override
  String get dlnaDialogTitle => '瀏覽 DLNA / UPnP 媒體伺服器';

  @override
  String get dlnaUrlFieldLabel => '裝置描述 XML 網址';

  @override
  String get dlnaInspectBtn => '連線瀏覽';

  @override
  String get dlnaUpLevelTooltip => '返回上層資料夾';

  @override
  String get dlnaEmptyPrompt =>
      '輸入區域網路 DLNA / UPnP MediaServer 描述網址即可瀏覽並直接串流播放。';

  @override
  String get dlnaFolderEmpty => '目前資料夾為空';

  @override
  String dlnaItemCount(int count) {
    return '$count 個項目';
  }

  @override
  String get localScanNoFoldersFound => '未偵測到標準本機影片資料夾，請手動新增資料夾';

  @override
  String localScanDoneSummary(int folders, int added, int updated) {
    return '本機影片掃描完成：匯入 $folders 個資料夾，新增 $added，更新 $updated';
  }

  @override
  String get localScanDialogTitle => '一鍵掃描本機影片';

  @override
  String localScanFolderVideoCount(String label, int count) {
    return '$label（$count 部影片）';
  }

  @override
  String localScanAlreadyAdded(String path) {
    return '已新增 · $path';
  }

  @override
  String localScanAddAndScanBtn(int count) {
    return '新增並掃描 ($count)';
  }

  @override
  String get openUrlDialogTitle => '開啟連結 / 貼上播放';

  @override
  String get openUrlDialogDesc =>
      '支援直連串流（MP4 / MKV / M3U8 / RTSP / RTMP）或影片網頁連結（自動擷取播放網址）。';

  @override
  String get openUrlFieldLabel => '媒體或網頁 URL';

  @override
  String get openUrlPasteTooltip => '貼上剪貼簿';

  @override
  String get openUrlHeadersToggle => '自訂 HTTP 請求標頭（Referer / User-Agent，選填）';

  @override
  String get openUrlResolving => '解析中…';

  @override
  String get openUrlPlayNow => '立即播放';

  @override
  String get networkHostRequired => '請先填寫伺服器主機或 IP';

  @override
  String get networkNoSharesReturned => '找不到可用共享，請檢查帳號權限或手動輸入';

  @override
  String networkSharesFound(int count) {
    return '已找到 $count 個共享，點擊下方名稱即可選取';
  }

  @override
  String get networkShareRequiredBeforeBrowse => '請先選擇或填寫共享名稱後再瀏覽子資料夾';

  @override
  String get networkAddressRequired => '請先填寫位址';

  @override
  String get networkTestSuccess => '連線成功！可直接儲存並掃描';

  @override
  String get networkServerAddressRequired => '請填寫伺服器位址';

  @override
  String get networkShareRequiredBeforeSave => '請先點選「取得共享」或手動填寫共享名稱';

  @override
  String get networkDialogEditTitle => '編輯媒體來源';

  @override
  String get networkDialogAddTitle => '新增網路媒體來源';

  @override
  String get networkProtocolLabel => '通訊協定類型';

  @override
  String get networkServerHostLabel => '伺服器 IP 或主機名稱';

  @override
  String get networkServerUrlLabel => '伺服器網址 URL';

  @override
  String get networkSmbHostHint => '192.168.1.10 或 nas.local';

  @override
  String get networkGuestAccess => '訪客匿名存取';

  @override
  String get networkUsernameOptional => '使用者名稱（選填）';

  @override
  String get networkPasswordSavedInKeychain => '密碼已加密儲存於系統鑰匙圈';

  @override
  String get networkReplacePasswordBtn => '變更密碼';

  @override
  String get networkNewPasswordLabel => '新密碼 / Token';

  @override
  String get networkOpenlistPasswordLabel => '密碼或 API Token（寫入系統鑰匙圈）';

  @override
  String get networkPasswordKeychainLabel => '密碼（寫入系統鑰匙圈）';

  @override
  String get networkSmbShareLabel => '共享資料夾名稱';

  @override
  String get networkNfsExportLabel => 'NFS 匯出路徑';

  @override
  String get networkFetchSharesBtn => '取得共享';

  @override
  String get networkFetchExportsBtn => '取得匯出';

  @override
  String get networkSubfolderLabel => '子資料夾路徑（留空為根目錄）';

  @override
  String get networkBrowseFoldersBtn => '瀏覽資料夾';

  @override
  String get networkDisplayNameLabel => '顯示名稱（選填）';

  @override
  String get networkScanNowTitle => '儲存後立即掃描入庫';

  @override
  String get networkScanNowSubtitle => '取消勾選可僅儲存來源（依需求瀏覽，適合大型雲端硬碟 / NAS 共享）';

  @override
  String get networkBackupUrlsTitle => '進階：備用／外網故障轉移網址';

  @override
  String get networkBackupUrlsHint => '每行一個備用位址（如 Tailscale IP 或公網 WebDAV）';

  @override
  String get networkTestBtn => '測試連線';

  @override
  String get networkSaveAndScanBtn => '儲存並掃描';

  @override
  String get networkSaveOnlyEditBtn => '僅儲存變更';

  @override
  String get networkAddAndScanBtn => '新增並掃描';

  @override
  String get networkSaveOnlyAddBtn => '僅儲存來源';

  @override
  String get remotePickerTitle => '瀏覽並選擇遠端資料夾';

  @override
  String get remotePickerUpTooltip => '返回上一層';

  @override
  String get remotePickerListFailed => '讀取資料夾失敗';

  @override
  String get remotePickerNoSubfolders => '此資料夾沒有更多子資料夾';

  @override
  String remotePickerVideoFilesCount(int count) {
    return '目前資料夾直屬影片檔案：$count 個';
  }

  @override
  String get remotePickerRootLabel => '根目錄';

  @override
  String remotePickerUseFolderBtn(String path) {
    return '使用目前資料夾（$path）';
  }

  @override
  String get remoteBrowserUpTooltip => '上一層';

  @override
  String get remoteBrowserCannotBrowse => '無法瀏覽資料夾';

  @override
  String get remoteBrowserEmptyTitle => '資料夾為空';

  @override
  String get remoteBrowserEmptyBody => '找不到子資料夾或影片檔案。';

  @override
  String get remoteBrowserInLibBadge => '已入庫';

  @override
  String sourcesAddFolderFailed(String error) {
    return '新增資料夾失敗：$error';
  }

  @override
  String get sourcesScanNoNewVideos => '掃描完成：未發現新影片（請檢查共享名稱、子資料夾或權限）';

  @override
  String sourcesScanSummary(int added, int updated) {
    return '掃描完成：新增 $added，更新 $updated';
  }

  @override
  String sourcesScanFailed(String error) {
    return '掃描失敗：$error';
  }

  @override
  String sourcesAutoEnrichSummary(int matched, int pending) {
    return '免 Key 自動刮削完成：比對 $matched，待確認 $pending';
  }

  @override
  String sourcesScanAllWithErrors(int added, int updated, int failed) {
    return '全部掃描完成：新增 $added，更新 $updated（$failed 個來源發生錯誤）';
  }

  @override
  String sourcesScanAllSummary(int added, int updated) {
    return '全部掃描完成：新增 $added，更新 $updated';
  }

  @override
  String get sourcesDeleteDialogTitle => '刪除媒體來源？';

  @override
  String sourcesDeleteDialogBody(String name) {
    return '確定要移除「$name」嗎？此媒體來源與其已索引的媒體庫項目將會移除（絕不會刪除 NAS 或本機原始檔案）。';
  }

  @override
  String get sourcesDeleteConfirmBtn => '刪除來源';

  @override
  String get sourcesCoreUnavailableTitle => '原生媒體核心未載入，無法新增或掃描 NAS 來源';

  @override
  String get sourcesAutoEnrichingLabel => '正在免 Key 自動刮削海報…';

  @override
  String get sourcesAutoScanLocalBtn => '一鍵掃描本機影片';

  @override
  String get sourcesOpenUrlBtn => '開啟連結播放';

  @override
  String get sourcesOpenDiscBtn => '開啟光碟（藍光 / DVD / ISO）';

  @override
  String get sourcesBrowseDlnaBtn => '瀏覽 DLNA';

  @override
  String get sourcesScanAllBtn => '全部掃描';

  @override
  String get sourcesDiscoveredLanTitle => '區域網路探索到的服務';

  @override
  String get sourcesNeverScanned => '尚未掃描';

  @override
  String sourcesLastScanned(String timestamp) {
    return '上次掃描 $timestamp';
  }

  @override
  String get sourcesScanningBadge => '掃描中';

  @override
  String sourcesLastScanError(String error) {
    return '上次掃描錯誤：$error';
  }

  @override
  String get sourcesActionBrowsePlay => '瀏覽檔案並直接播放';

  @override
  String get sourcesActionEdit => '編輯來源設定';

  @override
  String get sourcesActionDelete => '刪除來源';

  @override
  String get localScanPermissionRequired => '需要本機影片讀取權限才能自動探索資料夾';

  @override
  String get homeOpenUrlShort => '開啟連結';

  @override
  String get homeOpenDiscShort => '開啟光碟';

  @override
  String get homeCustomize => '自訂首頁';

  @override
  String get homeCustomizeTitle => '自訂首頁欄目';

  @override
  String get homeCustomizeSubtitle => '拖曳調整順序，開關控制顯示或釘選自訂片單';

  @override
  String get homeCustomizeReset => '重設為預設';

  @override
  String get homeShelfHeroBanner => '頂部推薦橫幅';

  @override
  String get homeShelfNextUp => '接下來看';

  @override
  String get homeNextUpBadge => '待播劇集';

  @override
  String get homeShelfFavorites => '我的收藏';

  @override
  String get homeShelfUnwatched => '未觀看';

  @override
  String get homeShelfTopRated => '高分精選';

  @override
  String get homeShelfPinnedCollection => '釘選片單';

  @override
  String get homeShelfUnpin => '取消釘選';

  @override
  String get homePinCollectionsHeading => '釘選片單至首頁';

  @override
  String get mediaMetadataUpdated => '已自動更新海報與中繼資料';

  @override
  String get mediaMatchesFoundReview => '已找到候選配對，請前往待確認佇列查看';

  @override
  String get mediaAddedToPendingReview => '已加入待確認候選佇列';

  @override
  String get mediaNoMatchingMetadata => '找不到符合的中繼資料';

  @override
  String get mediaPlaybackUnavailable => '目前媒體暫無可用播放來源';

  @override
  String mediaPlaybackOpenFailed(String error) {
    return '無法開啟播放來源：$error';
  }

  @override
  String get libraryAnime => '動畫';

  @override
  String get libraryScrapeMetadata => '取得中繼資料';

  @override
  String libraryPendingCount(int count) {
    return '待確認 ($count)';
  }

  @override
  String libraryEnrichBatchSummary(int applied, int pending, int unmatched) {
    return '取得完成：自動配對 $applied，待確認 $pending，未命中 $unmatched';
  }

  @override
  String get libraryHideWatched => '隱藏已觀看';

  @override
  String get libraryFavoritesOnly => '僅收藏';

  @override
  String get libraryAllGenres => '全部類型';

  @override
  String get libraryGenre => '類型';

  @override
  String get libraryYear => '年份';

  @override
  String get libraryAllYears => '全部年份';

  @override
  String get libraryYearClassic => '1999 及以前';

  @override
  String get librarySortRecentMenu => '依最近新增';

  @override
  String get librarySortRatingMenu => '依評分最高';

  @override
  String get librarySortYearMenu => '依年份排序';

  @override
  String get librarySortTitleMenu => '依標題排序';

  @override
  String get librarySortRecent => '最近新增';

  @override
  String get librarySortRating => '評分';

  @override
  String get librarySortTitle => '標題';

  @override
  String get librarySortAscTooltip => '遞增（點擊切換遞減）';

  @override
  String get librarySortDescTooltip => '遞減（點擊切換遞增）';

  @override
  String get librarySwitchToListTooltip => '切換清單檢視';

  @override
  String get librarySwitchToGridTooltip => '切換海報格狀檢視';

  @override
  String get libraryViewList => '清單';

  @override
  String get libraryViewGrid => '格狀';

  @override
  String get libraryDensityCompact => '精簡';

  @override
  String get libraryDensityStandard => '標準';

  @override
  String get libraryDensityLarge => '大圖';

  @override
  String get libraryNoFilteredTitle => '沒有符合目前篩選條件的影片';

  @override
  String get libraryNoFilteredBody => '請嘗試取消部分類型、年份、解析度、HDR 或觀看狀態篩選條件';

  @override
  String get libraryClearFilters => '清除篩選';

  @override
  String get libraryLoadMore => '載入更多';

  @override
  String get mediaActionAddToFavorites => '加入收藏';

  @override
  String get mediaActionRemoveFromFavorites => '取消收藏';

  @override
  String get mediaActionFavorite => '收藏';

  @override
  String get mediaActionFavorited => '已收藏';

  @override
  String get mediaActionUnfavorite => '取消收藏';

  @override
  String get mediaActionMarkWatched => '標記為已觀看';

  @override
  String get mediaActionMarkUnwatched => '標記為未觀看';

  @override
  String get mediaActionFixMatch => '手動修正配對';

  @override
  String get mediaActionEditMetadata => '編輯中繼資料';

  @override
  String get mediaActionMediaInfo => '媒體資訊';

  @override
  String get mediaActionRefreshMetadata => '重新取得中繼資料';

  @override
  String get mediaActionWriteNfo => '寫入 NFO';

  @override
  String get mediaActionStartOver => '從頭播放';

  @override
  String get mediaActionMore => '更多動作';

  @override
  String get mediaActionDownloadSeason => '下載整季';

  @override
  String get mediaSnackAddedFavorites => '已加入收藏';

  @override
  String get mediaSnackRemovedFavorites => '已取消收藏';

  @override
  String get mediaSnackMarkedWatched => '已標記為已觀看';

  @override
  String get mediaSnackMarkedUnwatched => '已標記為未觀看';

  @override
  String mediaSnackMatched(String title, String provider, String id) {
    return '已綁定配對：$title ($provider $id)';
  }

  @override
  String get mediaSnackMetadataSaved => '已儲存中繼資料變更';

  @override
  String mediaDetailEpisodesCount(int count) {
    return '共 $count 集';
  }

  @override
  String mediaDetailVersionChip(String label) {
    return '版本: $label';
  }

  @override
  String mediaDetailAudioChip(String label) {
    return '音軌: $label';
  }

  @override
  String mediaDetailSubChip(String label) {
    return '字幕: $label';
  }

  @override
  String get mediaRuntimeLessThanMin => '< 1 分鐘';

  @override
  String mediaRuntimeHoursMins(int hours, int mins) {
    return '$hours 小時 $mins 分鐘';
  }

  @override
  String mediaRuntimeHours(int hours) {
    return '$hours 小時';
  }

  @override
  String mediaRuntimeMins(int mins) {
    return '$mins 分鐘';
  }

  @override
  String get mediaDetailSelectVersion => '選擇播放版本';

  @override
  String get mediaDetailOfflinePreviewUnavailable => '目前未偵測到可用播放來源（離線／預覽模式）';

  @override
  String mediaDetailResolveFailed(String error) {
    return '無法解析播放位址：$error';
  }

  @override
  String mediaDetailMarkedSeasonWatched(int count) {
    return '已標記本季 $count 集為已觀看';
  }

  @override
  String mediaDetailMarkedSeasonUnwatched(int count) {
    return '已標記本季 $count 集為未觀看';
  }

  @override
  String mediaDetailNfoExists(String path) {
    return 'NFO 已存在，已略過：$path';
  }

  @override
  String get mediaDetailNfoOverwrite => '覆寫';

  @override
  String mediaDetailNfoWritten(String path) {
    return '已寫入 NFO：$path';
  }

  @override
  String mediaDetailNfoFailed(String error) {
    return '寫入 NFO 失敗：$error';
  }

  @override
  String get mediaDetailSpecials => '特別篇';

  @override
  String mediaDetailSeasonNumber(int season) {
    return '第 $season 季';
  }

  @override
  String mediaDetailSeasonMeteredBlocked(int queued) {
    return '目前為行動網路，僅 Wi-Fi 下載已阻止整季快取（已加入佇列 $queued 集）';
  }

  @override
  String mediaDetailSeasonDownloadFailed(String error) {
    return '整季下載失敗：$error';
  }

  @override
  String mediaDetailSeasonDownloadQueued(int queued, String seasonTag) {
    return '已將$seasonTag共 $queued 集加入離線下載佇列';
  }

  @override
  String get mediaDetailNoUnwatchedPreload => '沒有待快取的未觀看劇集';

  @override
  String mediaDetailPreloadQueued(int queued) {
    return '已將 $queued 集加入離線快取佇列';
  }

  @override
  String get mediaDetailMeteredBlocked => '目前為行動網路，僅 Wi-Fi 下載已阻止快取';

  @override
  String mediaDetailPreloadFailed(String error) {
    return '預先快取劇集失敗：$error';
  }

  @override
  String get mediaDetailOverview => '劇情簡介';

  @override
  String get mediaDetailShowLess => '收合簡介';

  @override
  String get mediaDetailShowMore => '展開全部';

  @override
  String get mediaDetailEpisodesHeading => '集數列表';

  @override
  String get mediaDetailPreloadNext3 => '預先快取後續 3 集';

  @override
  String get mediaDetailMarkSeasonWatched => '標記整季已觀看';

  @override
  String get mediaDetailMarkSeasonUnwatched => '標記整季未觀看';

  @override
  String get mediaDetailNoEpisodes => '尚未掃描到分集檔案';

  @override
  String get mediaDetailMoreLikeThis => '相似推薦';

  @override
  String get mediaDetailStreamsHeading => '媒體軌與字幕';

  @override
  String get mediaDetailVideoStreams => '視訊軌';

  @override
  String get mediaDetailAudioStreams => '音軌';

  @override
  String mediaDetailContainerSize(String container, String size) {
    return '容器：$container · $size';
  }

  @override
  String get editMetaTitleEmptyError => '標題不可為空';

  @override
  String get editMetaInvalidYearError => '請輸入有效年份（1888–2100）';

  @override
  String get editMetaInvalidRatingError => '評分必須介於 0.0 至 10.0 之間';

  @override
  String get editMetaInvalidTmdbError => 'TMDB ID 必須為正整數';

  @override
  String get editMetaInvalidImdbError => 'IMDb ID 格式無效（例如 tt1375666）';

  @override
  String get editMetaInvalidBangumiError => 'Bangumi ID 必須為正整數';

  @override
  String get editMetaWillBeCleared => '儲存時將清除';

  @override
  String get editMetaOriginalTitle => '原始標題';

  @override
  String get editMetaRatingLabel => '評分 (0.0–10.0)';

  @override
  String get editMetaExternalIds => '外部資料庫 ID';

  @override
  String get editMetaExternalIdsHint => '留空將保留現有 ID；勾選「清除」即可解除綁定。';

  @override
  String get editMetaSaveChanges => '儲存變更';

  @override
  String get fixMatchInvalidYearError => '請輸入 4 位有效年份（例如 2024）';

  @override
  String get fixMatchInvalidIdError =>
      '無效的 ID 格式：請輸入 TMDB / Bangumi 數字 ID 或 IMDb tt 編號';

  @override
  String get fixMatchDialogTitle => '手動修正配對';

  @override
  String get fixMatchSearchTitleTab => '搜尋片名';

  @override
  String get fixMatchDirectIdTab => '指定 ID';

  @override
  String get fixMatchTitleField => '影片或劇集名稱';

  @override
  String get fixMatchNoCandidates =>
      '找不到配對候選，可切換至「指定 ID」直接輸入 TMDB / Bangumi / IMDb 編號';

  @override
  String get fixMatchSearchPrompt => '輸入更準確的片名與年份後點擊「搜尋」，或切換至「指定 ID」直接綁定';

  @override
  String get fixMatchBindMatch => '綁定配對';

  @override
  String get fixMatchMetadataSource => '選擇資料來源';

  @override
  String get fixMatchPasteIdLabel => '輸入或貼上 TMDB / Bangumi / IMDb ID';

  @override
  String get fixMatchIdHelperText =>
      '支援直接貼上數字 ID、tt1375666 或 TMDB / Bangumi / IMDb 頁面網址。';

  @override
  String get fixMatchBindAndRefresh => '綁定並重新整理中繼資料';

  @override
  String get mediaInfoPathCopied => '已複製檔案路徑';

  @override
  String get mediaInfoTitle => '媒體技術規格';

  @override
  String mediaInfoVideoCount(int count) {
    return '視訊軌 ($count)';
  }

  @override
  String mediaInfoAudioCount(int count) {
    return '音軌 ($count)';
  }

  @override
  String mediaInfoVersionsCount(int count) {
    return '檔案與版本 ($count)';
  }

  @override
  String get mediaInfoFileSpec => '檔案資訊';

  @override
  String get mediaInfoActiveBadge => '目前版本';

  @override
  String get mediaInfoCopied => '已複製';

  @override
  String get mediaInfoCopyPath => '複製路徑';

  @override
  String mediaInfoSubtitlesCount(int count) {
    return '字幕軌 ($count)';
  }

  @override
  String get mediaInfoNoSubtitles => '尚未偵測到內嵌或外掛字幕';

  @override
  String get mediaInfoExternalBadge => '外掛';

  @override
  String get mediaInfoEmbeddedBadge => '內嵌';

  @override
  String get downloadsNoWatchedToClean => '沒有可清理的已觀看離線快取';

  @override
  String downloadsCleanedCount(int count) {
    return '已清理 $count 個已觀看離線快取';
  }

  @override
  String get downloadsMeteredResumeBlocked =>
      '目前為計量／行動網路且已開啟「僅 Wi-Fi 下載」，無法繼續。請連接 Wi-Fi 或關閉此開關。';

  @override
  String get downloadsMeteredPausedNotice =>
      '目前為計量／行動網路，已因「僅 Wi-Fi 下載」暫停。連接 Wi-Fi 或關閉此開關後即可繼續。';

  @override
  String get downloadsWifiOnlyToggle => '僅在 Wi-Fi 下離線下載';

  @override
  String get downloadsCleanWatchedBtn => '清理已看快取';

  @override
  String get downloadsAutoCleanWatchedToggle => '看完後自動清理快取';

  @override
  String get downloadsAutoDownloadLabel => '自動快取未看集數';

  @override
  String downloadsAutoDownloadNextCount(int count) {
    return '後續 $count 集';
  }

  @override
  String get downloadsFilterActive => '下載中';

  @override
  String get downloadsFilterCompleted => '已完成';

  @override
  String get searchCollectionsSection => '片單';

  @override
  String searchPersonCreditsCount(int count) {
    return '$count 部作品';
  }

  @override
  String get searchRecentTitle => '最近搜尋';

  @override
  String searchAllCount(int count) {
    return '全部 ($count)';
  }

  @override
  String get subtitleColorWhite => '純白';

  @override
  String get subtitleColorWarmYellow => '暖黃';

  @override
  String get subtitleColorCyan => '影院青';

  @override
  String get subtitleColorAmber => '琥珀焰';

  @override
  String get subtitleAssOverrideNo => '保留原樣式';

  @override
  String get subtitleAssOverrideScale => '僅縮放字級';

  @override
  String get subtitleAssOverrideForce => '強制覆寫';

  @override
  String get subtitleFontFamilyLabel => '字幕字型 (sub-font)';

  @override
  String get subtitleFontDefault => '系統預設';

  @override
  String get subtitleShadowOffset => '陰影偏移';

  @override
  String get subtitleAssOverrideLabel => 'ASS 特效樣式覆寫 (sub-ass-override)';

  @override
  String get playerSettingsTitle => '畫質 · 4K HDR 與解碼設定';

  @override
  String get playerSettingsAndroidRendererReopen => 'Android 算繪後端（重新開啟影片生效）';

  @override
  String get playerSettingsAspectFit => '畫面比例填滿';

  @override
  String playerSettingsResetZoom(int pct) {
    return '重設縮放 ($pct%)';
  }

  @override
  String get playerSettingsAspectRatio => '畫面長寬比 (mpv aspect)';

  @override
  String get playerSettingsPrevFrame => '上一影格 (,)';

  @override
  String get playerSettingsNextFrame => '下一影格 (.)';

  @override
  String get playerSettingsShadersLabel => 'Anime4K / GLSL 超解析著色器';

  @override
  String get playerSettingsCustomGlsl => '匯入 .glsl';

  @override
  String get playerSettingsShaderBypass4k => '僅對 ≤1080p 影片自動啟用（4K 自動略過）';

  @override
  String get playerSettingsPictureEq => '畫面色彩等化器 (Picture EQ)';

  @override
  String get playerSettingsBrightness => '亮度';

  @override
  String get playerSettingsContrast => '對比度';

  @override
  String get playerSettingsSaturation => '飽和度';

  @override
  String get playerSettingsGamma => '伽瑪';

  @override
  String get playerSettingsHue => '色調';

  @override
  String get playerSettingsAudioSync => '影音同步偏移';

  @override
  String get playerSettingsSubtitleSync => '字幕時間微調';

  @override
  String get playerSettingsCustomizeSubtitle => '字幕外觀自訂（字級 / 外框 / 背景 / 預覽）';

  @override
  String get playerVideoFitContain => '原始比例';

  @override
  String get playerVideoFitCover => '填滿裁切';

  @override
  String get playerVideoFitFill => '延展全螢幕';

  @override
  String get playerAspectFill => '延展填滿';

  @override
  String get playerOsdDiscMenu => '光碟選單 (Ctrl+M)';

  @override
  String get playerOsdChapters => '章節導覽';

  @override
  String get playerOsdDanmakuShortcut => '彈幕 (D)';

  @override
  String get playerOsdDanmaku => '彈幕設定';

  @override
  String get playerOsdScreenshotShortcut => '截圖 (F12)';

  @override
  String get playerOsdScreenshot => '畫面截圖';

  @override
  String get playerOsdProControlsFull => 'A-B 區段循環 / 旋轉 / 音訊增益';

  @override
  String get playerOsdProControls => 'A-B 循環 / 旋轉 / 增益';

  @override
  String get playerOsdMiniWindow => '置頂小視窗';

  @override
  String get playerOsdPip => '子母畫面 (PiP)';

  @override
  String get playerOsdVideoShaders => '4K HDR / Anime4K 與解碼設定';

  @override
  String get playerOsdVideoDecoder => '畫質與解碼';

  @override
  String get playerOsdStatsHudShortcut => '媒體資訊 HUD (I / Tab)';

  @override
  String get playerOsdStatsHud => '媒體資訊 HUD';

  @override
  String get playerOsdLockScreenShortcut => '鎖定螢幕 (L)';

  @override
  String get playerOsdLockScreen => '鎖定螢幕';

  @override
  String get playerOsdMore => '更多功能';

  @override
  String get playerOsdSkipOp => '+85s 略過片頭';

  @override
  String get playerOsdFitToScreen => '切換原始比例';

  @override
  String get playerOsdCropToFill => '填滿裁切';

  @override
  String get playerOsdFullscreenShortcut => '全螢幕 (F)';

  @override
  String get playerOsdExitFullscreenShortcut => '離開全螢幕 (F)';

  @override
  String get playerTrackDefault => '預設';

  @override
  String get playerTrackForced => '強制';

  @override
  String get playerLangAutoLocale => '自動（跟隨應用程式）';

  @override
  String get playerLangOriginal => '原聲預設';

  @override
  String get playerSubtitlesOff => '已關閉字幕';

  @override
  String playerRemoteJump(String text) {
    return '跳轉 $text';
  }

  @override
  String get playerOnlineSubtitleLoaded => '已載入線上字幕';

  @override
  String get playerDiscFallbackTitle => '光碟互動選單啟動失敗，已改播正片';

  @override
  String get playerDiscFallbackSubtitle => '可在設定檢查藍光選單環境，或點擊右上角光碟圖示切換標題與章節';

  @override
  String playerPlaybackError(String error) {
    return '播放錯誤：$error';
  }

  @override
  String get playerErrorExit => '離開';

  @override
  String get engineLibassAndroidHint => 'Android：/system/fonts 與內嵌字型';

  @override
  String get enginePreferredAudioLang => '偏好音軌語言';

  @override
  String get enginePreferredSubLang => '偏好字幕語言';

  @override
  String get engineAutoForcedSubTitle => '自動選擇強制字幕';

  @override
  String get engineAutoForcedSubSubtitle => '音軌與偏好語言相符時自動啟用強制／螢幕字字幕';

  @override
  String get enginePreferSdhTitle => '優先選擇聽障字幕 (SDH / CC)';

  @override
  String get enginePreferSdhSubtitle => '有可用軌道時優先選擇含音效描述的聽障字幕 (SDH/CC)';

  @override
  String get engineRememberSpeedTitle => '記住播放倍速';

  @override
  String get engineRememberSpeedSubtitle => '在不同影片與劇集間自動恢復上次使用的播放倍速';

  @override
  String get scrobblerTraktClientSecret => 'Trakt Client Secret';

  @override
  String get scrobblerSimklClientId => 'Simkl Client ID';

  @override
  String get scrobblerSimklAccessToken => 'Simkl Access Token';

  @override
  String get scrobblerTraktSyncHistoryBtn => '同步 Trakt 觀看紀錄';

  @override
  String scrobblerTraktSyncSummary(int pulled, int matched, int updated) {
    return 'Trakt 同步完成：拉取 $pulled 筆，配對 $matched 筆，更新 $updated 筆';
  }

  @override
  String get syncAutoSyncTitle => '啟動、返回前景與停止播放時自動同步';

  @override
  String get syncAutoSyncSubtitle => '啟用同步後靜默執行（30 秒冷卻）';

  @override
  String get syncAutoSyncRunning => '正在背景自動同步…';

  @override
  String syncAutoSyncError(String error) {
    return '自動同步錯誤：$error';
  }

  @override
  String syncAutoSyncLast(String time) {
    return '上次自動同步：$time';
  }

  @override
  String get sourcesSpeedTest => '網路測速';

  @override
  String get sourcesScanModeLabel => '掃描模式';

  @override
  String get sourcesChangeScanModeTooltip => '切換掃描模式';

  @override
  String get sourcesScanModeAll => '掃描全部';

  @override
  String get sourcesScanModeSelected => '指定資料夾';

  @override
  String get sourcesScanModeBrowseOnly => '僅瀏覽';

  @override
  String get sourcesScanModeBrowseOnlyLong => '僅按需瀏覽（不自動掃庫）';

  @override
  String sourcesScanModeChanged(String name, String mode) {
    return '「$name」掃描模式已設為：$mode';
  }

  @override
  String speedTestDialogTitle(String name) {
    return '網路測速 · $name';
  }

  @override
  String get speedTestBenchmarking => '正在測試連續讀取傳輸速率…';

  @override
  String get speedTestReadinessRemux4k => '暢享 4K HDR 原盤 (>= 100 Mbps)';

  @override
  String get speedTestReadinessStream4k => '流暢 4K 串流 (>= 35 Mbps)';

  @override
  String get speedTestReadinessHd1080p => '流暢 1080p 高畫質 (>= 12 Mbps)';

  @override
  String get speedTestReadinessLow => '頻寬偏低 (< 12 Mbps)';

  @override
  String get speedTestFirstByteLatency => '首位元組延遲';

  @override
  String get speedTestSampleSize => '測試樣本大小';

  @override
  String get speedTestElapsedTime => '總耗時';

  @override
  String get speedTestTestedPath => '測試檔案';

  @override
  String get speedTestRunAgain => '重新測速';

  @override
  String get serverRemoteUrlLabel => '外網 / Tailscale 位址（選填）';

  @override
  String serverBackupUrlLabel(int index) {
    return '備用位址 #$index';
  }

  @override
  String get serverRemoveUrlTooltip => '移除位址';

  @override
  String get serverAddUrlBtn => '新增更多內外網切換位址';

  @override
  String get connectRoleDesktop => '電腦';

  @override
  String get connectRoleTablet => '平板';

  @override
  String get connectRoleTv => '電視';

  @override
  String get connectRoleMobile => '手機';

  @override
  String get connectRemoteTouchpad => '觸控板';

  @override
  String get connectRemoteDpad => '方向鍵';

  @override
  String get connectRemoteTouchpadHint => '點擊：播放/暫停 · 滑動：進度/音量 · 連點兩下：全螢幕';

  @override
  String get connectRemoteFullscreen => '全螢幕';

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
  String get connectRemoteMenuInfo => '選單 / 資訊';

  @override
  String get connectRemoteNextTrack => '切換音軌';

  @override
  String get connectRemoteSubtitle => '字幕';

  @override
  String get connectRemoteCycle => '輪替';

  @override
  String get connectRemoteToggle => '切換';

  @override
  String get connectRemoteKeyboard => '鍵盤';

  @override
  String get connectRemoteJumpText => '跳轉 / 輸入';

  @override
  String get connectRemoteSwitchDevice => '切換目標裝置';

  @override
  String get connectRemotePrevEpisode => '上一集';

  @override
  String get connectRemoteNextEpisode => '下一集';

  @override
  String get connectRemotePrevious => '上一個';

  @override
  String get connectRemoteNext => '下一個';

  @override
  String get connectRemoteRewind10 => '倒轉 10 秒';

  @override
  String get connectRemoteForward30 => '快轉 30 秒';

  @override
  String get connectRemoteMute => '靜音';

  @override
  String get connectRemoteVolDown => '調低音量';

  @override
  String get connectRemoteVolUp => '調高音量';

  @override
  String get connectRemoteKeyboardTitle => '遠端鍵盤與時間跳轉';

  @override
  String get connectRemoteKeyboardLabel => '時間戳記（如 12:30）或文字';

  @override
  String get connectRemoteKeyboardHint => '12:30、1:05:00 或搜尋關鍵字';

  @override
  String get connectRemoteSend => '傳送';

  @override
  String get connectRemoteAudioTrack => '音軌';

  @override
  String connectRemoteVolumeHint(int pct) {
    return '音量 $pct%';
  }

  @override
  String connectRemoteSpeedHint(String speed) {
    return '倍速 $speed';
  }

  @override
  String connectRemoteSeekHint(String time) {
    return '跳轉 $time';
  }

  @override
  String connectRemoteSentHint(String text) {
    return '已傳送：$text';
  }

  @override
  String get connectRemotePhoneRemote => '手機遙控器';

  @override
  String get connectRemoteFullScreenPad => '全螢幕遙控器';

  @override
  String connectRemoteOnScreen(String title) {
    return '正在播放 · $title';
  }

  @override
  String get connectRemotePanelSubtitle => '觸控板 · 方向鍵 · 劇院播控';

  @override
  String get connectRemoteQuickPlayPause => '快速播放 / 暫停';

  @override
  String connectRemoteInputReceived(String text) {
    return '收到遙控輸入：$text';
  }

  @override
  String get engineBackgroundAudioTitle => '背景音訊播放';

  @override
  String get engineBackgroundAudioSubtitle => '離開應用程式後維持音訊播放，並支援鎖定畫面、藍牙與系統媒體控制';

  @override
  String get engineAfrTitle => '24p 自動幀率匹配（AFR）';

  @override
  String get engineAfrSubtitle =>
      '自動將螢幕更新率匹配至影片幀率（例如 23.976fps → 47.95/24Hz），消除 3:2 抖動';

  @override
  String get engineAfrAllowNonSeamlessTitle => '允許非無縫模式切換';

  @override
  String get engineAfrAllowNonSeamlessSubtitle => '切換顯示模式時可能會造成 HDMI 或螢幕短暫閃爍';

  @override
  String get playerTabletopMode => '桌面懸停模式';

  @override
  String get playerExitTabletopMode => '離開桌面懸停模式';

  @override
  String get playerVideoFitCropShort => '裁切';

  @override
  String get playerTabletopPictureEq => '畫面均衡';

  @override
  String get playerTabletopResetEq => '重設均衡';

  @override
  String get playerTabletopNoAudioTracks => '目前沒有可用的音軌';

  @override
  String get playerTabletopNoChapters => '此影片未包含章節資訊';

  @override
  String get playerTabletopSingleVideo => '目前為單支影片播放';

  @override
  String get serverDirectModeTitle => '直連模式（零索引）';

  @override
  String get serverDirectModeBadge => '零索引';

  @override
  String get serverDirectModeSubtitle =>
      '專為大型 Jellyfin/Emby/Plex 媒體庫設計，免本機掃描即可即時線上瀏覽與搜尋';

  @override
  String get serverAddBrowse => '新增並直接瀏覽';

  @override
  String get sourcesScanModeDirect => '直連模式';

  @override
  String get sourcesBrowseDirectBtn => '直接瀏覽';

  @override
  String get sourcesSavedSourcesHeading => '已儲存的媒體來源';

  @override
  String get sourcesQuickMenuBadge => '快速選單';

  @override
  String get sourcesDirectModeHint => '線上零索引 · 無需本機掃描';

  @override
  String directSearchHint(String name) {
    return '直接搜尋 $name...';
  }

  @override
  String get directClearSearch => '清除搜尋';

  @override
  String get directConnectedTitle => '已連線至直連模式';

  @override
  String get directConnectedSubtitle => '選擇上方媒體庫或輸入關鍵字，即可即時瀏覽伺服器內容。';

  @override
  String directResultsCount(int count) {
    return '$count 筆結果';
  }

  @override
  String directItemsCount(int count) {
    return '$count 個項目';
  }

  @override
  String get directSortBy => '排序方式';

  @override
  String get directSortTitleAsc => '標題 A–Z';

  @override
  String get directSortTitleDesc => '標題 Z–A';

  @override
  String directNoMatchingItems(String name) {
    return '在 $name 中找不到相符的項目';
  }

  @override
  String get directNoItemsInView => '此檢視目前沒有項目';

  @override
  String get directLoading => '載入中...';

  @override
  String get directServerRequestFailed => '伺服器要求失敗';

  @override
  String get directItemFallbackTitle => '直連項目';

  @override
  String directUpdateWatchedFailed(String error) {
    return '更新已觀看狀態失敗：$error';
  }

  @override
  String directUpdateFavoriteFailed(String error) {
    return '更新收藏狀態失敗：$error';
  }

  @override
  String directStartPlaybackFailed(String error) {
    return '無法開始播放：$error';
  }

  @override
  String get directWatchedBadge => '已觀看';

  @override
  String directChaptersCount(int count) {
    return '$count 個章節';
  }

  @override
  String get directIntroSkipBadge => '略過片頭';

  @override
  String directResumeAt(String time) {
    return '繼續播放 · $time';
  }

  @override
  String directPlayEpisode(String code) {
    return '播放 $code';
  }

  @override
  String directResumeEpisodeAt(String code, String time) {
    return '繼續播放 $code · $time';
  }

  @override
  String get directRemoveFavorite => '移除收藏';

  @override
  String get directReadMore => '顯示更多';

  @override
  String get directMediaTracks => '媒體軌道';

  @override
  String get directPlayEpisodeTooltip => '播放此集';

  @override
  String get directLoadItemFailed => '載入項目詳細資訊失敗';

  @override
  String get navCompactRail => '收合側邊欄';

  @override
  String get navExpandRail => '展開側邊欄';

  @override
  String get navOpenUrlShortcut => '開啟網址 (Ctrl+U)';

  @override
  String get navToolsTooltip => '工具';

  @override
  String get workbenchTitle => '影片識別工作台';

  @override
  String get workbenchSubtitle => '智慧解析 NAS / 雲端硬碟命名、精準配對中繼資料並匯出 Kodi/TMM .nfo';

  @override
  String get workbenchSourceLabel => '媒體來源';

  @override
  String get workbenchAllSources => '所有媒體來源';

  @override
  String get workbenchFilterUnmatched => '未識別';

  @override
  String get workbenchFilterPendingReview => '待確認';

  @override
  String get workbenchFilterMissingPoster => '缺少海報';

  @override
  String get workbenchFilterAll => '全部';

  @override
  String get workbenchStatusMatched => '已配對';

  @override
  String get workbenchSmartAutoScrape => '一鍵智慧刮削';

  @override
  String get workbenchBatchExportNfo => '批次匯出 .nfo';

  @override
  String get workbenchWriteNfoToggle => '同時寫入 .nfo';

  @override
  String get workbenchExportNfo => '匯出 .nfo';

  @override
  String get workbenchAccept => '套用';

  @override
  String get workbenchDismiss => '忽略候選';

  @override
  String get workbenchPickMatch => '手動識別';

  @override
  String get workbenchOpenButton => '開啟識別工作台';

  @override
  String get workbenchEmpty => '目前篩選條件下沒有需要修正識別的影片';

  @override
  String workbenchSmartScrapeSummary(
    int processed,
    int autoApplied,
    int pendingReview,
    int noMatch,
  ) {
    return '智慧刮削完成：已處理 $processed，自動配對 $autoApplied，待確認 $pendingReview，未命中 $noMatch';
  }

  @override
  String workbenchSmartScrapeNfoSuffix(int count) {
    return '，已寫入 $count 份 .nfo';
  }

  @override
  String workbenchBatchNfoSummary(
    int written,
    int skipped,
    int episodesWritten,
    int artworkWritten,
  ) {
    return '批次匯出 .nfo 完成：寫入 $written，略過 $skipped，分集 $episodesWritten，海報/背景 $artworkWritten';
  }

  @override
  String workbenchMatchApplied(String title) {
    return '已套用配對：$title';
  }

  @override
  String workbenchMatchUpdated(String title) {
    return '已更新配對：$title';
  }

  @override
  String workbenchExportedNfo(String path) {
    return '已匯出 .nfo：$path';
  }

  @override
  String get fixMatchApplyToSeries => '套用到整部影集';

  @override
  String get fixMatchWriteNfoArtwork => '同時寫入 Kodi/TMM .nfo 與海報';

  @override
  String get healthBatchScrapeAll => '一鍵批次刮削';

  @override
  String healthBatchScrapeDone(
    int autoApplied,
    int pendingReview,
    int noMatch,
  ) {
    return '批次刮削完成：自動配對 $autoApplied，待確認 $pendingReview，未命中 $noMatch';
  }

  @override
  String healthReviewQueueCount(int count) {
    return '待確認佇列 ($count)';
  }

  @override
  String get officialPluginsHeaderTitle => '官方模組化外掛';

  @override
  String get officialPluginsHeaderSubtitle => '預設全部關閉 · 維持純淨本機與 NAS 劇院核心';

  @override
  String get officialPluginTagOfficial => '官方';

  @override
  String get officialPluginStatusOn => '已啟用';

  @override
  String get officialPluginStatusOff => '預設關閉';

  @override
  String get officialPluginOnlineAnimeTitle => '線上動畫（Kazumi 規則）';

  @override
  String get officialPluginOnlineAnimeDesc =>
      '解鎖線上動畫分頁與使用者自備 Kazumi JSON 規則引擎（零內建片源）。';

  @override
  String get officialPluginIptvTitle => 'IPTV 直播電視';

  @override
  String get officialPluginIptvDesc =>
      '解鎖直播分頁，支援使用者自備 M3U/M3U8 播放清單與 XMLTV 節目表（零內建頻道）。';

  @override
  String get officialPluginNsfwTitle => 'NSFW 線上中繼資料與隱私片庫（Peach + MHTI）';

  @override
  String get officialPluginNsfwDesc =>
      '解鎖番號／成人動畫中繼資料、可選 TMDB R18／自訂後端、封面裁切與隱私片庫隔離（零內建內容）。';

  @override
  String get officialPluginConfigure => '設定';

  @override
  String get officialPluginOpenVault => '開啟隱私片庫';

  @override
  String get officialPluginTagBlur => '縮圖模糊';

  @override
  String get officialPluginTagPin => 'PIN 鎖';

  @override
  String get officialPluginNsfwEnabledSnack => '已啟用官方 NSFW 中繼資料與隱私片庫外掛';

  @override
  String get officialPluginNsfwDisabledSnack => '已停用官方 NSFW 外掛並鎖定隱私片庫';

  @override
  String get pluginsCommunityHeader => '社群規則與第三方外掛';

  @override
  String get pluginsChannelOpenSource => '開源通道';

  @override
  String get pluginsChannelAppStore => '商店通道';

  @override
  String get pluginsInstallPdExampleBtn => '一鍵安裝 Internet Archive 公版電影範例';

  @override
  String pluginsInstalledPdExampleSnack(int count) {
    return '已安裝 Internet Archive 公版電影範例規則（$count 筆）';
  }

  @override
  String get pluginsAppStorePolicyNote =>
      '商店通道原則：依 PRD 4.8 僅顯示合規內建擴充功能，自動隱藏第三方解析來源與 18+ 外掛。';

  @override
  String get nsfwConfigSheetTitle => 'NSFW 中繼資料與隱私片庫設定';

  @override
  String get nsfwConfigLocalFirstNote =>
      '本機優先：即使不啟用 TMDB R18 或自訂線上後端，您本機與 NAS 目錄中自備的 .nfo 側車檔案與本機封面圖片仍可完整離線識別。';

  @override
  String get nsfwConfigOnlineSourcesHeader => '線上中繼資料來源（選填）';

  @override
  String get nsfwConfigTmdbR18Title => 'TMDB R18 查詢（include_adult=true）';

  @override
  String get nsfwConfigTmdbR18Subtitle => '允許在刮削成人動畫／成人向項目時向 TMDB 要求 R18 結果。';

  @override
  String get nsfwConfigTestR18Btn => '測試 R18 可見性';

  @override
  String get nsfwConfigTesting => '測試中…';

  @override
  String nsfwConfigR18VisibleCount(int count) {
    return 'R18 可用 ($count)';
  }

  @override
  String get nsfwConfigR18NotVisible => 'R18 不可見';

  @override
  String get nsfwConfigCustomBackendTitle => '自訂 MetaTube / MHTI 相容後端';

  @override
  String get nsfwConfigTokenSavedTag => '已儲存權杖';

  @override
  String get nsfwConfigBackendUrlLabel => '後端基礎網址（URL）';

  @override
  String get nsfwConfigTokenLabel => 'Bearer 權杖（存於系統鑰匙圈，選填）';

  @override
  String get nsfwConfigTokenHintReplace => '輸入新權杖以取代';

  @override
  String get nsfwConfigTokenHintOptional => '留空表示無需驗證';

  @override
  String get nsfwConfigClearTokenBtn => '清除已儲存權杖';

  @override
  String get nsfwConfigTokenClearedMsg => '已清除後端鑰匙圈權杖';

  @override
  String get nsfwConfigArtworkPrivacyHeader => '海報裁切與隱私保護';

  @override
  String get nsfwConfigAutoCropTitle => '自動右半封面裁切（47.2%）';

  @override
  String get nsfwConfigAutoCropSubtitle => '自動從橫式封面右側 47.2% 裁切 2:3 直式海報。';

  @override
  String get nsfwConfigBlurTitle => '隱私模糊模式';

  @override
  String get nsfwConfigBlurSubtitle => '進入隱私片庫時預設對海報與背景縮圖套用高斯模糊。';

  @override
  String get nsfwConfigPinLockHeader => '隱私片庫 PIN 鎖';

  @override
  String get nsfwConfigPinActiveTag => '已設定';

  @override
  String get nsfwConfigPinNoneTag => '未設定';

  @override
  String get nsfwConfigNewPinLabel => '新 PIN 碼（至少 4 位）';

  @override
  String get nsfwConfigSetPinLabel => '設定 PIN 碼（至少 4 位）';

  @override
  String get nsfwConfigChangePinBtn => '變更 PIN';

  @override
  String get nsfwConfigSetPinBtn => '設定 PIN';

  @override
  String get nsfwConfigClearPinBtn => '清除 PIN';

  @override
  String get nsfwConfigPinMinCharsError => 'PIN 碼至少需要 4 位字元或數字';

  @override
  String get nsfwConfigPinUpdatedMsg => '隱私片庫 PIN 碼已更新';

  @override
  String get nsfwConfigPinClearedMsg => '隱私片庫 PIN 碼已清除';

  @override
  String get nsfwConfigSavedMsg => '設定已儲存';

  @override
  String get nsfwConfigSaveSettingsBtn => '儲存設定';

  @override
  String get nsfwConfigSaving => '儲存中…';

  @override
  String get nsfwDisclaimerTitle => '18+ 成人內容與合規免責聲明';

  @override
  String get nsfwDisclaimerIntro =>
      '啟用官方 NSFW 中繼資料與隱私片庫外掛（Peach-Mitao + MHTI）前，請完整閱讀以下 6 項條款並勾選確認。';

  @override
  String get nsfwDisclaimerClause1Title => '1. 年齡限制（18+ / 法定成年）';

  @override
  String get nsfwDisclaimerClause1Body =>
      '您確認自己已年滿 18 歲，並達到您所在國家、地區或司法管轄區規定的法定成年年齡，依法有權檢視成人向媒體中繼資料並管理個人私有影音檔案。本外掛嚴禁未成年人啟用；若目前裝置與家人或他人共用，請務必設定隱私片庫 PIN 鎖並謹慎使用。';

  @override
  String get nsfwDisclaimerClause2Title => '2. 純淨本機與個人片庫工具（零內建內容）';

  @override
  String get nsfwDisclaimerClause2Body =>
      'Fira Player 是一款純粹的本機與 NAS 影音播放器。本應用程式與本官方外掛皆不內建、不託管、不散佈、也不索引任何成人影音檔案、串流網址、磁力／種子搜尋站或預設第三方成人刮削網站。即使不啟用任何線上中繼資料查詢，您本機或 NAS 目錄中自備的 .nfo 檔案與封面圖片仍可完整離線讀取與顯示。';

  @override
  String get nsfwDisclaimerClause3Title => '3. 使用者自身法律與合規責任';

  @override
  String get nsfwDisclaimerClause3Body =>
      '您對個人本機硬碟、NAS 或私有伺服器中儲存之所有媒體檔案的合法來源、持有權限與使用行為承擔全部法律與法規遵循責任。對於您自行填寫的 TMDB API 金鑰或自訂 MetaTube / MHTI 相容後端服務，您亦須自行確保其符合當地法令與目標服務之使用條款。';

  @override
  String get nsfwDisclaimerClause4Title => '4. 第三方中繼資料服務與零遙測隱私保護';

  @override
  String get nsfwDisclaimerClause4Body =>
      '僅當您明確開啟 TMDB R18（include_adult=true）或設定自訂 MetaTube / MHTI 相容中繼資料介面時，Fira Player 才會將由本機檔名解析出的番號或標題直接傳送至您指定的伺服器。Fira Player 不營運任何中央中繼伺服器，且不蒐集、不上傳、也不記錄您的片庫清單、觀看紀錄或任何遙測資料。';

  @override
  String get nsfwDisclaimerClause5Title => '5. 本機隱私隔離與隱私片庫安全邊界';

  @override
  String get nsfwDisclaimerClause5Body =>
      '標記為 NSFW 的影片及隱私媒體來源將與一般首頁、片庫、全域搜尋、繼續觀看、智慧合集與觀看統計嚴格隔離。隱私片庫每次啟動預設皆為鎖定狀態，且於應用程式退至背景或隱藏時自動重新上鎖，並支援選用加鹽 SHA-256 PIN 碼鎖與縮圖模糊模式。惟裝置實體安全、系統截圖、螢幕分享與系統層級備份仍由您自行負責。';

  @override
  String get nsfwDisclaimerClause6Title => '6. 可隨時撤銷的自願啟用與商店合規聲明';

  @override
  String get nsfwDisclaimerClause6Body =>
      '本官方外掛預設嚴格關閉，且在 App Store 等商店通道版本中永久隱藏。您隨時可在「外掛與規則」頁面停用本外掛：停用後會立即停止線上 NSFW 中繼資料查詢與番號／成人動畫解析規則、立即鎖定工作階段並隱藏所有隱私片庫入口，且不會刪除您本機或 NAS 中的任何原始影片檔案。';

  @override
  String get nsfwDisclaimerAcceptCheckbox => '我確認本人已年滿 18 歲，並已完整閱讀、理解且同意上述全部條款';

  @override
  String get nsfwDisclaimerEnableBtn => '啟用官方外掛';

  @override
  String get nsfwPinUnlockTitle => '解鎖隱私片庫';

  @override
  String get nsfwPinSetTitle => '設定隱私片庫 PIN 碼';

  @override
  String get nsfwPinChangeTitle => '變更隱私片庫 PIN 碼';

  @override
  String get nsfwPinUnlockSubtitle => '請輸入隱私片庫 PIN 碼以在本次工作階段檢視內容。';

  @override
  String get nsfwPinSetSubtitle => '請設定 4–12 位數字 PIN 碼。應用程式退至背景時隱私片庫將自動鎖定。';

  @override
  String get nsfwPinFieldLabel => 'PIN 碼';

  @override
  String get nsfwPinNewFieldLabel => '新 PIN 碼';

  @override
  String get nsfwPinConfirmFieldLabel => '確認 PIN 碼';

  @override
  String get nsfwPinErrorEmpty => '請輸入 PIN 碼。';

  @override
  String get nsfwPinErrorTooShort => 'PIN 碼至少需要 4 位數字。';

  @override
  String get nsfwPinErrorMismatch => '兩次輸入的 PIN 碼不相符。';

  @override
  String get nsfwPinErrorIncorrect => 'PIN 碼錯誤，請再試一次。';

  @override
  String get nsfwPinRemoveBtn => '移除 PIN';

  @override
  String get nsfwPinUnlockBtn => '解鎖';

  @override
  String get nsfwPinSaveBtn => '儲存 PIN 碼';

  @override
  String get nsfwVaultTitle => '隱私片庫';

  @override
  String get nsfwVaultBackTooltip => '返回';

  @override
  String get nsfwVaultDisabledTitle => '隱私片庫未啟用';

  @override
  String get nsfwVaultDisabledBody =>
      '請先在外掛中心啟用「官方 NSFW 中繼資料外掛」以存取隔離的本機隱私片庫。未啟用時不會查詢或顯示任何隱私資料。';

  @override
  String get nsfwVaultBackToLibrary => '返回片庫';

  @override
  String get nsfwVaultLockedTitle => '隱私片庫已鎖定';

  @override
  String get nsfwVaultLockedPinBody =>
      '請輸入隱私片庫 PIN 碼以解鎖本次工作階段。應用程式退至背景時會自動重新鎖定。';

  @override
  String get nsfwVaultLockedNoPinBody =>
      '解鎖本次工作階段以瀏覽隔離的本機隱私片庫。應用程式退至背景時會自動重新鎖定。';

  @override
  String get nsfwVaultUnlockBtn => '解鎖隱私片庫';

  @override
  String get nsfwVaultUnlockedSession => '本次工作階段已解鎖';

  @override
  String nsfwVaultItemCount(int count) {
    return '共 $count 個隔離項目';
  }

  @override
  String get nsfwVaultBlurTooltipOn => '關閉封面模糊';

  @override
  String get nsfwVaultBlurTooltipOff => '開啟封面模糊';

  @override
  String get nsfwVaultBlurShort => '模糊';

  @override
  String get nsfwVaultBlurredLabel => '已模糊';

  @override
  String get nsfwVaultClearLabel => '清晰';

  @override
  String get nsfwVaultLockBtn => '鎖定';

  @override
  String get nsfwVaultPinUpdatedSnack => '隱私片庫 PIN 碼設定已更新。';

  @override
  String get nsfwVaultSearchHint => '搜尋番號（如 ABC-123）或標題';

  @override
  String get nsfwVaultSortTooltip => '排序';

  @override
  String get nsfwVaultSortRecentlyAdded => '最近新增';

  @override
  String get nsfwVaultSortReleaseCode => '番號 A–Z';

  @override
  String get nsfwVaultSortTitle => '標題 A–Z';

  @override
  String get nsfwVaultSortYear => '最新年份';

  @override
  String get nsfwVaultSortRating => '評分最高';

  @override
  String get nsfwVaultFilterSubtitled => '中字 (-C)';

  @override
  String get nsfwVaultFilterUncensored => '無碼 (-U)';

  @override
  String get nsfwVaultFilterClear => '清除篩選';

  @override
  String get nsfwVaultClearFilters => '清除篩選';

  @override
  String get nsfwVaultFacetPerformers => '演員';

  @override
  String get nsfwVaultFacetStudios => '片商 / 廠牌';

  @override
  String get nsfwVaultFacetSeries => '系列';

  @override
  String get nsfwVaultLoadFailed => '載入失敗';

  @override
  String get nsfwVaultRetry => '重試';

  @override
  String get nsfwVaultEmptyFilteredTitle => '找不到相符的隱私項目';

  @override
  String get nsfwVaultEmptyFilteredBody => '請嘗試調整番號搜尋關鍵字或清除篩選條件。';

  @override
  String get nsfwVaultEmptyTitle => '隱私片庫目前為空';

  @override
  String get nsfwVaultEmptyBody => '將本機目錄或單一影片標記為隱私項目後，它們將僅顯示於此隔離檢視中。';

  @override
  String get nsfwVaultCropCoverTitle => '裁切封面 (2:3)';

  @override
  String get nsfwVaultCropCoverSubtitle => '從本機橫式封面右側自動裁切 2:3 直式海報';

  @override
  String get nsfwVaultMoveOutTitle => '移出隱私片庫';

  @override
  String get nsfwVaultMoveOutSubtitle => '恢復顯示於一般片庫中';

  @override
  String get nsfwVaultMovedOutSnack => '已移出隱私片庫。';

  @override
  String get nsfwVaultCoverCroppedSnack => '封面已裁切為 2:3 直式海報。';

  @override
  String nsfwVaultCropFailedSnack(String error) {
    return '裁切封面失敗：$error';
  }

  @override
  String nsfwVaultActionFailedSnack(String error) {
    return '操作失敗：$error';
  }

  @override
  String get nsfwDetailSectionTitle => '發行與封面資訊';

  @override
  String get nsfwDetailCropLandscapeBtn => '裁切封面 (2:3)';

  @override
  String get nsfwDetailTagSubtitled => '-C 中字';

  @override
  String get nsfwDetailTagUncensored => '-U 無碼';

  @override
  String nsfwDetailTagStudio(String name) {
    return '片商 · $name';
  }

  @override
  String nsfwDetailTagMaker(String name) {
    return '廠牌 · $name';
  }

  @override
  String nsfwDetailTagSeries(String name) {
    return '系列 · $name';
  }

  @override
  String get onlineSubTitle => '線上字幕搜尋';

  @override
  String get onlineSubProvidersSubtitle =>
      'SubtitleCat · 迅雷 · 射手 · OpenSubtitles';

  @override
  String get onlineSubHashMatchChip => '支援檔案雜湊配對';

  @override
  String get onlineSubQueryHint => '輸入影片標題搜尋字幕…';

  @override
  String get onlineSubSearchBtn => '搜尋';

  @override
  String get onlineSubEnterTitleError => '請輸入片名關鍵字進行搜尋';

  @override
  String get onlineSubCoreUnavailable => '原生核心未載入，暫時無法線上搜尋字幕';

  @override
  String get onlineSubNoMatches => '找不到相符的字幕，請嘗試精簡片名或使用英文原名搜尋';

  @override
  String onlineSubAllProvidersFailed(String error) {
    return '所有字幕來源皆搜尋失敗，請檢查網路連線後重試（$error）';
  }

  @override
  String get onlineSubDownloading => '正在下載並掛載字幕…';

  @override
  String get onlineSubDownloadCoreUnavailable => '下載失敗：核心服務尚未就緒';

  @override
  String get onlineSubBadgeHashMatch => '雜湊精準配對';

  @override
  String get onlineSubBadgeTrusted => '可信來源';

  @override
  String get onlineSubDownloadTooltip => '下載並掛載';

  @override
  String get onlineSubProviderThunder => '迅雷';

  @override
  String get onlineSubProviderShooter => '射手';

  @override
  String get onlineSubProviderZimuku => '字幕庫';

  @override
  String get onlineSubLangZhCn => '簡體中文';

  @override
  String get onlineSubLangZhTw => '繁體中文';

  @override
  String get onlineSubLangEn => '英文';

  @override
  String get onlineSubLangJa => '日文';

  @override
  String get navNsfw => '成人';

  @override
  String get nsfwHubModeOnline => '線上 NSFW';

  @override
  String get nsfwHubModeVault => '私密保險庫';

  @override
  String get nsfwOnlineSearchHint => '搜尋線上 NSFW 規則（片名、番號、演員…）';

  @override
  String get nsfwOnlineManageRules => '管理規則';

  @override
  String get nsfwOnlineRulesSheetTitle => 'NSFW 線上規則管理';

  @override
  String get nsfwOnlineRulesDisclaimer =>
      '合規聲明：Fira Player 不內建任何成人網站或片源。所有 Kazumi 相容規則皆由使用者自行匯入，並與追番分頁及一般片庫完全隔離儲存。';

  @override
  String get nsfwOnlineEmptyRulesTitle => '尚未匯入 NSFW 線上規則';

  @override
  String get nsfwOnlineEmptyRulesBody =>
      '請匯入使用者自備的 Kazumi 相容 JSON、Base64 或 URL 規則訂閱，即可在此隔離私密空間內線上搜尋與播放。';

  @override
  String get nsfwOnlineTabFavorites => '我的收藏';

  @override
  String get nsfwOnlineTabHistory => '觀看紀錄';

  @override
  String get nsfwOnlineEmptyFavoritesTitle => '尚無收藏項目';

  @override
  String get nsfwOnlineEmptyFavoritesBody => '收藏任意線上項目，即可在此私密空間內獨立管理清單。';

  @override
  String get nsfwOnlineEmptyHistoryTitle => '尚無線上觀看紀錄';

  @override
  String get nsfwOnlineEmptyHistoryBody =>
      '線上 NSFW 規則的播放紀錄嚴格隔離儲存在此私密空間內，不會外洩至主片庫或追番紀錄。';

  @override
  String get nsfwOnlineClearHistory => '清除紀錄';

  @override
  String get nsfwOnlineHistoryCleared => '已清除線上 NSFW 觀看紀錄';

  @override
  String get nsfwOnlineRuleTestBtn => '測試';

  @override
  String nsfwOnlineRuleTestTitle(String name) {
    return '測試規則：$name';
  }

  @override
  String get nsfwOnlineRuleTestHint => '輸入測試關鍵字或番號…';

  @override
  String get nsfwOnlineRuleTestEmpty => '此關鍵字回傳 0 筆結果。';

  @override
  String get nsfwOnlineCopyBase64 => '複製 Base64';

  @override
  String get nsfwOnlineCopyJson => '複製 JSON';

  @override
  String nsfwOnlineImportedCount(int count) {
    return '已匯入 $count 筆 NSFW 規則';
  }

  @override
  String nsfwOnlineSourcesMatched(int hits, int total) {
    return '$hits/$total 來源命中';
  }

  @override
  String nsfwOnlineSearchingSources(int completed, int total) {
    return '搜尋中 $completed/$total';
  }

  @override
  String nsfwOnlineUnavailableSources(int count) {
    return '$count 個無結果或受限來源';
  }

  @override
  String get nsfwOnlineRetrySource => '重試';

  @override
  String get nsfwOnlineEditKeyword => '改詞';

  @override
  String get nsfwOnlineOpenBrowser => '瀏覽器';

  @override
  String get nsfwOnlineEpisodeList => '集數列表';

  @override
  String get nsfwOnlineReverseOrder => '倒序';

  @override
  String get nsfwOnlineSwitchSource => '切換來源';

  @override
  String get nsfwOnlineNoRoads => '無法從此頁面解析可播放線路或集數。';

  @override
  String get nsfwOnlineResolvingStream => '正在嗅探影片串流…';

  @override
  String get officialPluginOpenNsfwTab => '前往 NSFW 分頁';

  @override
  String get officialPluginNsfwTabActiveTag => '導覽列已啟用';

  @override
  String get appWindowTitle => 'Fira Player · 焰獅影院';

  @override
  String get playerOsdAlwaysOnTop => '視窗置頂';

  @override
  String get playerOsdUnpinWindow => '取消視窗置頂';

  @override
  String get playerOsdBookmarks => '影片書籤';

  @override
  String get librarySortAscShort => '升序';

  @override
  String get librarySortDescShort => '降序';

  @override
  String get mediaProfileRestrictedTitle => '內容已受限';

  @override
  String get mediaProfileRestrictedBody => '目前家庭檔案的內容分級限制了該影片的存取。';

  @override
  String get settingsThemeOledDarkOnlyHint => '僅在深色或跟隨系統深色模式下生效';

  @override
  String get navMore => '更多';

  @override
  String get cmdPaletteOpenUrl => '開啟網路連結 / 串流';

  @override
  String get cmdPaletteSwitchProfile => '切換家庭檔案';

  @override
  String get cmdPaletteScanAll => '掃描全部媒體來源';

  @override
  String get cmdPaletteToggleTheme => '切換外觀主題（深色 / 淺色 / 跟隨系統）';

  @override
  String get cmdPaletteToggleTvMode => '切換 TV 大螢幕遙控模式';

  @override
  String get playlistDropEmpty => '播放清單中未找到可播放的項目。';

  @override
  String playlistDropFailed(String error) {
    return '開啟播放清單失敗：$error';
  }

  @override
  String get libraryNewCustomLibrary => '建立自訂媒體庫';

  @override
  String get navPodcasts => 'Podcast';

  @override
  String get navDiscover => '探索';

  @override
  String get libraryBatchSelect => '批次多選';

  @override
  String get libraryBatchExitSelect => '結束多選';

  @override
  String get bookmarksHubTitle => '影片書籤中心';

  @override
  String get openLocalPlaylistLabel => '開啟本機播放清單';

  @override
  String get shaderStudioTitle => '著色器工坊';

  @override
  String get castManualIpHint => '電視 IP 或 UPnP 位址（如 192.168.1.88）';

  @override
  String get castManualConnect => '連線';

  @override
  String castManualNotFound(String target) {
    return '在 $target 未發現 DLNA 投放裝置';
  }

  @override
  String get castModeDirectBanner => '直連播放 · 電視直接串流';

  @override
  String get castModeRelayBanner => '區域網路中繼中 · 請保持裝置喚醒';

  @override
  String get castResumeLocally => '在本機繼續播放';

  @override
  String get searchPinyinSuggestionsLabel => '本機聯想建議';

  @override
  String get lanPushTitle => '手機掃碼推送（區域網路）';

  @override
  String get lanPushSubtitle => '在同一 Wi-Fi 下使用手機掃碼，即可推送網址、字幕、伺服器位址或 TMDB 金鑰。';

  @override
  String get lanPushScanHint =>
      '在同一 Wi-Fi 下用手機開啟此連結，即可檢視並複製已去識別化的 Markdown 報告。';

  @override
  String lanPushReceivedToast(String kind) {
    return '已收到手機推送：$kind';
  }

  @override
  String get lanPushSecurityNote => '僅限區域網路並採用一次性 192 位元權杖，關閉此視窗後立即關閉連接埠。';

  @override
  String get lanPushRetry => '重試';

  @override
  String get crashBlackboxTitle => '當機與播放診斷';

  @override
  String get crashBlackboxAbnormalExit => '異常結束';

  @override
  String get crashBlackboxNormalExit => '正常結束';

  @override
  String get crashBlackboxQrExport => '掃碼匯出';

  @override
  String get crashBlackboxQrTitle => '掃碼匯出報告到手機';

  @override
  String get crashBlackboxQrUnavailable => '區域網路掃碼匯出需要本機核心處於執行狀態。';

  @override
  String get crashBlackboxClearLogs => '清除日誌';

  @override
  String get crashBlackboxClearedToast => '本機診斷日誌已清除。';

  @override
  String get lanSyncTitle => '區域網路進度同步';

  @override
  String get lanSyncSubtitle =>
      '自動偵測同一 Wi-Fi 下的 Fira Player 裝置，無需 NAS 或伺服器即可合併觀影紀錄與續播進度。';

  @override
  String get lanSyncEnable => '啟用區域網路進度同步';

  @override
  String get lanSyncPrivacyNote => '僅同步進度 · 零憑證傳輸';

  @override
  String lanSyncPeersOnline(int count) {
    return '已找到 $count 台線上裝置';
  }

  @override
  String get lanSyncNoPeers => '正在監聽本機 Wi-Fi… 請在同一網路下的另一台裝置上開啟 Fira Player。';

  @override
  String get lanSyncSyncNow => '立即同步';

  @override
  String lanSyncMergedToast(int merged, int peers) {
    return '區域網路同步完成 · 已合併來自 $peers 台裝置的 $merged 筆進度';
  }

  @override
  String get playerDoviShaderFallback => '實驗性杜比視界 P5 靜態著色器';

  @override
  String get playerDoviShaderFallbackDesc =>
      '對杜比視界 Profile 5 套用實驗性靜態色彩轉換，不處理逐幀 RPU 中繼資料，結果可能不準確。';

  @override
  String get playerLowRamProfileBadge => '低記憶體自適應設定檔';

  @override
  String get playerPgsUnsupportedHint => '目前播放引擎缺少 PGS 圖形字幕解碼器，請改選文字字幕軌。';

  @override
  String get playerLinkRefreshedToast => '串流連結已過期，已自動靜默重新整理。';

  @override
  String get playerStallDowngradePrompt => '偵測到頻繁緩衝卡頓，是否降低畫質以獲得更流暢播放？';

  @override
  String get communitySourceUnofficialBadge => '社群 · 非官方';

  @override
  String get communityBridgeTitle => '通用社群來源橋接';

  @override
  String communitySourcesCountSubtitle(int count) {
    return '已匯入 $count 個使用者自選來源';
  }

  @override
  String get communityAddSourceTitle => '新增社群來源';

  @override
  String get communityAddSourceBtn => '新增來源';

  @override
  String get communityRevokeTooltip => '撤回同意並清除全部來源';

  @override
  String get communitySourceRevokedSnack => '已撤回同意並清除全部已匯入的社群來源。';

  @override
  String communityImportSuccessSnack(int count) {
    return '已匯入 $count 個社群來源。';
  }

  @override
  String get communityUnavailableKidsTitle => '兒童模式下已封鎖';

  @override
  String get communityUnavailableKidsBody => '啟用兒童模式時，所有第三方社群來源均會自動關閉並隱藏。';

  @override
  String get communityUnavailableAppStoreTitle => 'App Store 版本不可用';

  @override
  String get communityUnavailableAppStoreBody =>
      '通用社群來源橋接在 App Store 發行版中已完全關閉。';

  @override
  String get communityConsentGateTitle => '預設關閉 · 須閱讀並同意免責聲明';

  @override
  String get communityConsentGateBody =>
      'Fira Player 零內建任何隨選來源或訂閱清單。僅當您希望自行匯入第三方社群編寫的通用 JSON/XML 來源時再啟用此中立解析器。';

  @override
  String get communityReviewDisclaimerBtn => '閱讀免責聲明並啟用';

  @override
  String get communityUnofficialBannerBody =>
      '使用者自備第三方社群來源 · 與 Fira Player 無關，非官方審核或託管內容。';

  @override
  String communitySearchHint(String name) {
    return '在 $name 中搜尋...';
  }

  @override
  String get communityCategoryAll => '全部';

  @override
  String get communityEmptySourcesTitle => '尚未新增社群來源';

  @override
  String get communityEmptySourcesBody =>
      '點擊上方「新增來源」，匯入您自備的通用 JSON/XML 隨選來源網址或訂閱清單。';

  @override
  String get communitySourcePausedTitle => '此來源已停用';

  @override
  String get communityNoResultsTitle => '暫無相符內容';

  @override
  String get communityPrevPageBtn => '上一頁';

  @override
  String get communityNextPageBtn => '下一頁';

  @override
  String get communityToggleSourceDisable => '停用此來源';

  @override
  String get communityToggleSourceEnable => '啟用此來源';

  @override
  String get communityRemoveSourceMenu => '移除此來源';

  @override
  String get communityImportTabFeedUrl => '隨選來源 URL';

  @override
  String get communityImportTabSubUrl => '訂閱連結';

  @override
  String get communityImportTabPasteJson => '貼上 JSON';

  @override
  String get communitySourceNameLabel => '來源名稱';

  @override
  String get communityPasteJsonLabel => '訂閱清單 JSON 或單一來源 JSON';

  @override
  String get communityQrImportBtn => '掃碼 / 手機推送';

  @override
  String get communityImportSubmitBtn => '匯入';

  @override
  String get communityNoPlayableEpisodes => '此項目暫無可用的 http/https 播放劇集。';

  @override
  String get communityDisclaimerTitle => '通用社群來源橋接免責聲明';

  @override
  String get communityDisclaimerIntro => '在啟用此功能或匯入任何外部社群來源之前，請仔細閱讀以下條款。';

  @override
  String get communityDisclaimerClause1Title => '1. 僅提供中立的通用協定解析器';

  @override
  String get communityDisclaimerClause1Body =>
      'Fira Player 僅提供用於解析社群編寫的通用 JSON/XML 隨選來源與訂閱清單的中立協定解析器，不託管、不索引、不代理亦不快取任何第三方媒體串流。';

  @override
  String get communityDisclaimerClause2Title => '2. 全部來源均來自第三方社群（非官方）';

  @override
  String get communityDisclaimerClause2Body =>
      '所有規則、隨選來源、訂閱清單、中繼資料與播放網址皆完全由社群或使用者自行提供，並非官方內容，與 Fira Player 無任何關聯，亦不代表 Fira Player 之認可或擔保。';

  @override
  String get communityDisclaimerClause3Title => '3. 零內建來源與嚴格存取隔離';

  @override
  String get communityDisclaimerClause3Body =>
      'Fira Player 不內建任何社群來源或預設訂閱清單。此橋接模組預設關閉，於 App Store 版本完全隱藏不可用，於兒童模式自動封鎖，且您可隨時撤回同意並一鍵清除所有已匯入來源。';

  @override
  String get communityDisclaimerClause4Title => '4. 使用者自行承擔法律與著作權合規責任';

  @override
  String get communityDisclaimerClause4Body =>
      '您須自行查核並承擔所匯入的每一個第三方來源與播放內容在您所在地區的著作權、授權及相關法律法規合規責任。';

  @override
  String get communityDisclaimerAcceptCheckbox =>
      '我已瞭解所有社群來源均為非官方第三方內容，與 Fira Player 無關，並願自行承擔全部法律與著作權合規責任。';

  @override
  String get communityDisclaimerCancelBtn => '取消';

  @override
  String get communityDisclaimerConfirmBtn => '同意並啟用';

  @override
  String get commonCancel => '取消';

  @override
  String get pluginsGenericActionFailed => '操作失敗，請稍後重試。';

  @override
  String get communityQrUnsupportedKind => '此 QR Code 資料類型不適用於社群來源匯入。';

  @override
  String get communityStreamBlockedSsrf => '已攔截不安全或內網播放位址。';

  @override
  String get communityErrSsrfBlocked => '安全原則已攔截不安全或內網位址。';

  @override
  String get communityErrInvalidUrl => '連結格式無效，請輸入有效的 http/https 位址。';

  @override
  String get communityErrTimeout => '連線逾時，請稍後重試。';

  @override
  String get communityErrResponseTooLarge => '遠端來源回傳內容超出 4 MiB 安全上限。';

  @override
  String get communityErrRedirectLimit => '遠端來源重新導向次數過多。';

  @override
  String get communityErrParseError => '無法解析此隨選來源或訂閱清單格式。';

  @override
  String get communityErrDisclaimerRequired => '請先閱讀並同意免責聲明。';

  @override
  String get communityErrUnavailable => '通用社群來源橋接目前無法使用或已停用。';

  @override
  String get communityErrHttpError => '無法連線至遠端社群來源，請檢查網路或位址。';

  @override
  String get communityErrGeneric => '操作失敗，請檢查社群來源設定後重試。';

  @override
  String get communityApiUrlLabel => '介面網址（https://...）';

  @override
  String get communitySubManifestUrlLabel => '訂閱清單網址（https://...）';

  @override
  String get communityRevokeConfirmBody =>
      '此操作將關閉通用社群來源橋接，並永久清除全部已匯入的第三方來源。確定繼續？';

  @override
  String get communityRevokeConfirmBtn => '確認清除';

  @override
  String communityRemoveConfirmBody(String name) {
    return '確定從社群來源清單中移除「$name」？';
  }

  @override
  String get communityRemoveConfirmBtn => '移除';

  @override
  String get communityFeedLoadFailedTitle => '載入社群來源失敗';

  @override
  String get castManualProbeFooterTitle => '透過區網 IP / UPnP 位址手動連線';

  @override
  String castManualFoundToast(String name, String host) {
    return '已找到 $name（$host）';
  }

  @override
  String get lanPushKidsBlocked => '兒童模式下已停用區域網路手機推送。';

  @override
  String get lanPushInvalidStreamScheme => '已拒絕不支援的串流協定連結。';

  @override
  String get lanPushIptvImported => '已從手機匯入 IPTV 播放清單。';

  @override
  String lanPushIptvFailed(String error) {
    return 'IPTV 匯入失敗：$error';
  }

  @override
  String lanPushSubtitleSaved(String fileName) {
    return '字幕已儲存：$fileName';
  }

  @override
  String lanPushSubtitleFailed(String error) {
    return '字幕儲存失敗：$error';
  }

  @override
  String get lanPushServerUrlCopied => '伺服器位址已複製，請在片源頁面貼上連線。';

  @override
  String get lanPushTmdbSaved => 'TMDB API 金鑰已儲存。';

  @override
  String lanPushTmdbFailed(String error) {
    return '儲存 TMDB 金鑰失敗：$error';
  }

  @override
  String get lanPushKindStreamUrl => '串流連結';

  @override
  String get lanPushKindIptvUrl => 'IPTV 連結';

  @override
  String get lanPushKindIptvPlaylist => 'IPTV 播放清單';

  @override
  String get lanPushKindCommunitySource => '社群來源';

  @override
  String get lanPushKindSubtitle => '字幕檔案';

  @override
  String get lanPushKindServerUrl => '伺服器位址';

  @override
  String get lanPushKindTmdbKey => 'TMDB 金鑰';

  @override
  String get lanPushSessionExpired => '基於安全考量，QR Code 工作階段已過期。';

  @override
  String get lanPushRegenerateBtn => '重新產生 QR Code';

  @override
  String lanPushExpiresIn(String time) {
    return '剩餘有效時間 $time';
  }

  @override
  String get deepLinkProfileRestricted => '此影片受目前家庭檔案分級限制或無法存取。';

  @override
  String get deepLinkKidsBlockedOpenUrl => '兒童模式下禁止開啟外部網路連結。';

  @override
  String get deepLinkKidsBlockedRuleImport => '兒童模式下禁止匯入規則外掛。';

  @override
  String get deepLinkAppStoreBlockedRuleImport => '應用程式商店版本不支援匯入社群規則外掛。';

  @override
  String get crashBlackboxClearConfirmTitle => '清除診斷日誌？';

  @override
  String get crashBlackboxClearConfirmBody => '此操作將永久刪除本機崩潰紀錄、渲染快照與診斷日誌。';

  @override
  String get crashBlackboxExitHistoryTitle => 'Android 處理程序退出紀錄';

  @override
  String get crashBlackboxRenderSnapshotTitle => 'mpv 算繪快照';

  @override
  String get engineAdvancedTuningTitle => '進階引擎調校';

  @override
  String get engineAdvancedTuningSubtitle => '硬體解碼、HDR 色調映射、音訊直通、快取與 mpv.conf';

  @override
  String get qrPayloadTooLongError => '連結過長，無法產生 QR Code，請直接複製連結。';

  @override
  String get networkReuseSavedHostHeading => '複用已儲存的 NAS / 伺服器（免重複輸入 IP 與密碼）';

  @override
  String get sourcesAddSiblingFolder => '新增同主機其他資料夾';

  @override
  String get sourcesForceRescanSource => '強制重新掃描此來源';

  @override
  String get sourcesScanErrorDetailTitle => '掃描異常詳情';

  @override
  String get sourcesCopyErrorBtn => '複製錯誤';

  @override
  String get sourcesErrorCopied => '已複製錯誤詳情至剪貼簿';

  @override
  String get mediaDetailMetadataLocked => '中繼資料已鎖定';

  @override
  String get mediaDetailMetadataLockedHint =>
      '受本機 NFO lockdata 保護，自動刮削不會覆蓋目前中繼資料。';

  @override
  String get homeRemovedFromContinueWatching => '已從繼續觀看移除';

  @override
  String get downloadsAutoDownloadOff => '關閉';

  @override
  String get downloadsReservedLabel => '預留';

  @override
  String get downloadsSourceChangedNotice => '來源檔案已變更，已中止續傳以避免檔案損壞，請重新下載。';

  @override
  String get downloadsRedownloadBtn => '重新下載';

  @override
  String get downloadsPauseAllBtn => '全部暫停';

  @override
  String get downloadsResumeAllBtn => '全部再開';

  @override
  String get downloadsRetryFailedBtn => '重試失敗';

  @override
  String get downloadsClearCompletedBtn => '清理已完成';

  @override
  String downloadsBulkPausedCount(int count) {
    return '已暫停 $count 項下載';
  }

  @override
  String downloadsBulkResumedCount(int count) {
    return '已恢復 $count 項下載';
  }

  @override
  String downloadsBulkRetriedCount(int count) {
    return '已重新排程 $count 項失敗任務';
  }

  @override
  String downloadsBulkClearedCount(int count) {
    return '已清理 $count 項已完成快取';
  }

  @override
  String get downloadsBulkNoneAffected => '佇列中沒有可操作的任務';

  @override
  String get sourcesCancelScanBtn => '取消掃描';

  @override
  String get sourcesScanCancelledSnack => '已取消掃描';

  @override
  String get sourcesDiagnoseBtn => '連線診斷';

  @override
  String get sourcesDiagnoseTitle => '連線診斷報告';

  @override
  String sourcesDiagnoseLatency(int ms) {
    return '$ms ms';
  }

  @override
  String sourcesDiagnoseStage(String stage) {
    return '階段：$stage';
  }

  @override
  String sourcesDiagnoseEntryCount(int count) {
    return '$count 項條目';
  }

  @override
  String get sourcesDiagnoseWritable => '可寫入';

  @override
  String get sourcesDiagnoseReadOnly => '唯讀';

  @override
  String get taskBannerRetryBtn => '重試';

  @override
  String get taskBannerViewErrorBtn => '檢視錯誤';

  @override
  String get taskBannerErrorDialogTitle => '背景任務錯誤詳情';

  @override
  String get editMetaWriteNfoTitle => '儲存時同步寫入 .nfo 檔案';

  @override
  String get editMetaWriteNfoSubtitle =>
      '將修改後的標題、簡介、評分及外部 ID 匯出為本機或可寫入 NAS 的 .nfo 側車檔案。';

  @override
  String editMetaNfoWriteFailed(String error) {
    return '中繼資料已儲存，但寫入 .nfo 失敗：$error';
  }

  @override
  String get scrobblerBangumiSyncWatchingBtn => '同步在看動畫';

  @override
  String scrobblerBangumiWatchingSummary(int count) {
    return 'Bangumi 在看同步完成：共 $count 部在看動畫';
  }

  @override
  String get scrobblerBangumiWatchingEmpty => 'Bangumi 已連通，目前尚無在看動畫';

  @override
  String get scrobblerSimklSyncHistoryBtn => '同步觀看紀錄';

  @override
  String scrobblerSimklSyncSummary(int pulled, int matched, int updated) {
    return 'Simkl 同步完成：擷取 $pulled 筆，比對 $matched 筆，更新 $updated 筆';
  }

  @override
  String get scrobblerSimklSyncOk => 'Simkl 憑證驗證通過，觀看紀錄已同步';

  @override
  String get crashBlackboxPerfTelemetryTitle => '效能遙測（P95 延遲）';

  @override
  String get crashBlackboxPerfTelemetryEmpty => '本次工作階段尚未採集到延遲樣本。';

  @override
  String get doviWizardEntryTitle => '杜比視界 P5 + RPU 本機自檢';

  @override
  String get doviWizardEntrySubtitle => '使用內建 720p24 合成色卡與即時遙測驗證 IPTPQc2 重塑鏈路';

  @override
  String get doviWizardPageTitle => '杜比視界 P5 自檢精靈';

  @override
  String get doviWizardStepProbe => '1. 環境探測';

  @override
  String get doviWizardStepCard => '2. 即時色卡';

  @override
  String get doviWizardStepVerdict => '3. 診斷結論';

  @override
  String get doviWizardBackBtn => '返回';

  @override
  String get doviWizardReprobeBtn => '重新探測';

  @override
  String get doviWizardStartCardBtn => '開始色卡實測';

  @override
  String get doviWizardResolvedRouteTitle => '目前解析的杜比視界 P5 路由';

  @override
  String get doviWizardRouteTier3Media3 => 'Tier 3 · Android Media3 硬體杜比視界';

  @override
  String get doviWizardRouteTier2AndroidHdr10 =>
      'Tier 2 · Android libmpv HDR10 (Vulkan)';

  @override
  String get doviWizardRouteTier2DesktopHdr => 'Tier 2 · 桌面原生 HDR10 / EDR';

  @override
  String get doviWizardRouteTier1LibmpvSdr => 'Tier 1 · libmpv SDR 色調映射';

  @override
  String get doviWizardManifestSectionTitle => '內建 libmpv 與 libdovi 建置能力';

  @override
  String get doviWizardManifestPresentLabel => '能力清單 (Manifest v2)';

  @override
  String get doviWizardPlHaveDoviLabel => 'libplacebo PL_HAVE_DOVI';

  @override
  String get doviWizardPlHaveLibdoviLabel => 'libplacebo PL_HAVE_LIBDOVI';

  @override
  String get doviWizardLibdoviVersionLabel => 'libdovi 版本';

  @override
  String doviWizardRpuSymbolsLabel(int present, int total) {
    return 'RPU 關鍵符號 ($present/$total)';
  }

  @override
  String get doviWizardPlatformSectionTitle => '顯示與硬體解碼能力';

  @override
  String get doviWizardAndroidDisplayDvLabel => '螢幕支援杜比視界';

  @override
  String get doviWizardAndroidDisplayHdr10Label => '螢幕支援 HDR10 / HDR10+';

  @override
  String get doviWizardAndroidHwDvP5Label => 'MediaCodec 硬體 DV P5';

  @override
  String get doviWizardMaxLuminanceLabel => '峰值亮度';

  @override
  String get doviWizardDesktopBackendLabel => '桌面 HDR 後端';

  @override
  String get doviWizardDesktopRenderModeLabel => '算繪模式';

  @override
  String get doviWizardDesktopHdrSupportedLabel => '顯示器支援 HDR';

  @override
  String get doviWizardDesktopHdrActiveLabel => '系統 HDR / EDR 已開啟';

  @override
  String get doviWizardDesktopAcmLabel => 'Windows ACM 已開啟';

  @override
  String get doviWizardDesktopSdrWhiteLabel => 'SDR 白點亮度';

  @override
  String get doviWizardStatusYes => '支援';

  @override
  String get doviWizardStatusNo => '否';

  @override
  String get doviWizardStatusUnavailable => '不可用';

  @override
  String doviWizardNitsValue(int nits) {
    return '$nits nits';
  }

  @override
  String get doviWizardTierOverrideLabel => '測試通道';

  @override
  String get doviWizardTierAuto => '自動';

  @override
  String get doviWizardTierMedia3 => 'Tier 3 Media3';

  @override
  String get doviWizardTierAndroidHdr10 => 'Tier 2 HDR10';

  @override
  String get doviWizardTierDesktopHdr => '桌面原生 HDR';

  @override
  String get doviWizardTierLibmpvSdr => 'Tier 1 libmpv';

  @override
  String get doviWizardUnderlayActiveHint => '原生硬體底層表面已掛載——請對比上方即時畫面與下方基準色塊。';

  @override
  String get doviWizardPlaybackStarting => '正在啟動杜比視界 Profile 5 色卡…';

  @override
  String doviWizardPlaybackError(String error) {
    return '播放失敗：$error';
  }

  @override
  String get doviWizardSwatchesTitle => '校準基準色卡（3×2）';

  @override
  String get doviWizardSwatchesSubtitle =>
      '將即時畫面與下方 6 塊校準色標比對。若未完成 IPTPQc2 重塑，紅塊會偏紫、藍塊會偏綠、膚色會偏紫。';

  @override
  String get doviWizardSwatchDiffuseWhite => '漫反射白';

  @override
  String get doviWizardSwatchNeutralGray => '18% 中性灰';

  @override
  String get doviWizardSwatchCinemaRed => '影院紅';

  @override
  String get doviWizardSwatchEmeraldGreen => '祖母綠';

  @override
  String get doviWizardSwatchCobaltBlue => '鈷藍';

  @override
  String get doviWizardSwatchWarmSkin => '暖膚色';

  @override
  String doviWizardUnreshapedCue(String hex) {
    return '異常發色：$hex';
  }

  @override
  String get doviWizardTelemetryTitle => '即時管線遙測';

  @override
  String get doviWizardBadgeContainerP5 => '已識別 DV P5 容器';

  @override
  String get doviWizardBadgeRpuActive => 'RPU 重塑生效';

  @override
  String get doviWizardBadgeRpuInactive => 'RPU 未生效';

  @override
  String get doviWizardBadgeShaderFallback => '靜態著色器回退';

  @override
  String get doviWizardMetricVo => '視訊輸出 (VO)';

  @override
  String get doviWizardMetricHwdec => '解碼器';

  @override
  String get doviWizardMetricMatrix => '色彩矩陣';

  @override
  String get doviWizardMetricTransfer => '色域 / 傳遞函式';

  @override
  String get doviWizardMetricOutTransfer => '輸出 Gamma';

  @override
  String get doviWizardMetricSigPeak => '訊號峰值';

  @override
  String get doviWizardMetricPixFmt => '像素格式';

  @override
  String get doviWizardMetricFrames => '已解碼 / 掉幀';

  @override
  String get doviWizardVisualCheckPrompt => '上方色卡畫面色彩是否準確？';

  @override
  String get doviWizardConfirmAccurate => '色彩準確';

  @override
  String get doviWizardConfirmColorCast => '偏紫 / 偏綠';

  @override
  String get doviWizardConfirmBlackScreen => '黑畫面無影像';

  @override
  String get doviWizardVerdictTier3Title => 'Tier 3 原生硬體杜比視界已驗證';

  @override
  String get doviWizardVerdictTier3Desc =>
      'Android Media3 硬體杜比視界解碼器與杜比視界螢幕已準確算繪 Profile 5 + RPU 畫面。';

  @override
  String get doviWizardVerdictTier2Title => 'Tier 2 HDR10 動態 RPU 重塑已驗證';

  @override
  String get doviWizardVerdictTier2Desc =>
      'libmpv + libplacebo 已將杜比視界 Profile 5 + RPU 準確重塑並直出至 10-bit PQ HDR10 / EDR 顯示表面。';

  @override
  String get doviWizardVerdictTier1Title => 'Tier 1 SDR 動態 RPU 重塑已驗證';

  @override
  String get doviWizardVerdictTier1Desc =>
      'libmpv + libplacebo 已完成杜比視界 Profile 5 + RPU 重塑並準確色調映射至 SDR 顯示輸出。';

  @override
  String get doviWizardVerdictShaderTitle => '實驗性靜態著色器回退生效中';

  @override
  String get doviWizardVerdictShaderDesc =>
      '目前透過 Fira 靜態 IPT-PQ-c2 GLSL 著色器在 vo=gpu 上轉換色彩，不含逐幀動態 RPU 中繼資料；裝置支援時建議優先使用 gpu-next。';

  @override
  String get doviWizardVerdictCastTitle => '偵測到偏色（IPTPQc2 未重塑）';

  @override
  String get doviWizardVerdictCastDesc =>
      '畫面偏紫或偏綠表示杜比視界 Profile 5 的 IPTPQc2 影格未被 libplacebo 或硬體杜比視界解碼器正確重塑。';

  @override
  String get doviWizardVerdictBlackTitle => '偵測到黑畫面';

  @override
  String get doviWizardVerdictBlackDesc =>
      '目前原生算繪表面或解碼通道未能正常輸出影格。建議切回 libmpv 紋理或軟體解碼後重測。';

  @override
  String get doviWizardVerdictUnverifiedTitle => '管線組態異常或未通過遙測校驗';

  @override
  String get doviWizardVerdictUnverifiedDesc =>
      '即時遙測未同時確認杜比視界 Profile 5 容器解析與 RPU 重塑生效。請先套用下方建議修復後重測。';

  @override
  String get doviWizardQuickActionsTitle => '一鍵修復與建議操作';

  @override
  String get doviWizardActionBackendAuto => '將播放核心設為自動';

  @override
  String get doviWizardActionBackendLibmpv => '將播放核心切換為 libmpv';

  @override
  String get doviWizardActionAndroidGpuNext => '啟用 Android gpu-next (Vulkan)';

  @override
  String get doviWizardActionHwdecSoftware => '將解碼切換為純軟解 (CPU)';

  @override
  String get doviWizardActionEnableShader => '開啟實驗性 P5 靜態著色器';

  @override
  String get doviWizardActionDisableShader => '關閉實驗性 P5 靜態著色器';

  @override
  String get doviWizardActionEnableWinHdr => '開啟播放時自動啟用 Windows HDR';

  @override
  String get doviWizardActionRetest => '重新測試色卡';

  @override
  String doviWizardActionAppliedSnack(String action) {
    return '已更新設定：$action';
  }

  @override
  String get doviWizardReportTitle => '無隱私診斷報告';

  @override
  String get doviWizardReportPrivacyNote =>
      '格式 fira.dovi-p5-self-check.v1 —— 僅包含能力標記與管線遙測，不含主機名稱、本機路徑或憑證。';

  @override
  String get doviWizardCopyReportBtn => '複製 JSON 報告';

  @override
  String get doviWizardReportCopiedSnack => '診斷 JSON 已複製到剪貼簿';

  @override
  String get doviWizardDoneBtn => '完成';

  @override
  String get doviWizardFullscreenPreviewBtn => '全螢幕檢視色卡';

  @override
  String get doviWizardExitFullscreenBtn => '結束全螢幕';
}
