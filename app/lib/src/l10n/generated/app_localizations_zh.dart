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
}
