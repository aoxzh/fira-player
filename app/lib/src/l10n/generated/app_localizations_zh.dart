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
}
