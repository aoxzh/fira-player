// 4-locale localization strings for NSFW Privacy Vault Local/NAS Source Linking
// and Cloudflare Interactive Browser Verification + Upstream Source Attribution.

import 'package:material_ui/material_ui.dart';

enum _NsfwUxLang { en, zhHans, zhHant, ja }

_NsfwUxLang _resolveUxLang(Locale locale) {
  switch (locale.languageCode) {
    case 'ja':
      return _NsfwUxLang.ja;
    case 'zh':
      if (locale.scriptCode == 'Hant' ||
          locale.countryCode == 'TW' ||
          locale.countryCode == 'HK' ||
          locale.countryCode == 'MO') {
        return _NsfwUxLang.zhHant;
      }
      return _NsfwUxLang.zhHans;
    default:
      return _NsfwUxLang.en;
  }
}

/// Dedicated 4-locale strings for Vault local/NAS linking and CF verification UX.
class NsfwUxL10n {
  const NsfwUxL10n._(this._lang);

  factory NsfwUxL10n.of(BuildContext context) =>
      NsfwUxL10n._(_resolveUxLang(Localizations.localeOf(context)));

  factory NsfwUxL10n.fromLocale(Locale locale) =>
      NsfwUxL10n._(_resolveUxLang(locale));

  final _NsfwUxLang _lang;

  String _pick({
    required String en,
    required String zh,
    required String zhHant,
    required String ja,
  }) => switch (_lang) {
    _NsfwUxLang.en => en,
    _NsfwUxLang.zhHans => zh,
    _NsfwUxLang.zhHant => zhHant,
    _NsfwUxLang.ja => ja,
  };

  // --- Privacy Vault Local / NAS Import ---
  String get vaultImportMediaBtn => _pick(
    en: 'Import Local / NAS',
    zh: '导入本地 / NAS 片源',
    zhHant: '匯入本機 / NAS 片源',
    ja: 'ローカル / NAS を追加',
  );
  String get vaultImportSheetTitle => _pick(
    en: 'Import Local / NAS Media into Vault',
    zh: '导入本地 / NAS 片源到隐私保密库',
    zhHant: '匯入本機 / NAS 片源至隱私保密庫',
    ja: 'ローカル / NAS をシークレット保管庫へ追加',
  );
  String get vaultTabLocalFolder => _pick(
    en: 'Local Folder',
    zh: '本地文件夹',
    zhHant: '本機資料夾',
    ja: 'ローカルフォルダ',
  );
  String get vaultTabNasSources => _pick(
    en: 'NAS / Sources',
    zh: 'NAS / 已保存源',
    zhHant: 'NAS / 已儲存來源',
    ja: 'NAS / 登録済みソース',
  );
  String get vaultTabExistingLibrary => _pick(
    en: 'From Library',
    zh: '从媒体库移入',
    zhHant: '從媒體庫移入',
    ja: 'ライブラリから移動',
  );
  String get vaultLocalFolderIntro => _pick(
    en: 'Pick a local folder to bind directly into the PIN-locked Privacy Vault. Videos are scanned with thumbnails & metadata and stay hidden from Home, Library, and Search.',
    zh: '选择一个本地文件夹直接绑定到隐私保密库。系统会自动扫描视频、生成缩略图并刮削元数据，同时严格隐藏于首页、普通媒体库和全局搜索之外。',
    zhHant: '選擇一個本機資料夾直接綁定至隱私保密庫。系統會自動掃描影片、產生縮圖並刮削中繼資料，同時嚴格隱藏於首頁、一般媒體庫與全域搜尋之外。',
    ja: 'ローカルフォルダを保管庫に直接紐付けます。動画はサムネイル・メタデータ付きでスキャンされ、ホーム・通常ライブラリ・検索から完全に隔離されます。',
  );
  String get vaultPickLocalFolderBtn => _pick(
    en: 'Choose Local Folder & Scan',
    zh: '选择本地文件夹并导入',
    zhHant: '選擇本機資料夾並匯入',
    ja: 'ローカルフォルダを選択してスキャン',
  );
  String get vaultNasIntro => _pick(
    en: 'Bind an entire saved NAS / SMB / WebDAV / NFS / SFTP source or pick a specific subfolder into the Privacy Vault. Your normal source folders remain untouched.',
    zh: '可将已配置的 NAS / SMB / WebDAV / NFS / SFTP 整源加入隐私保密库，或浏览并仅绑定其中的指定子文件夹（不影响其他正常片源）。',
    zhHant: '可將已設定的 NAS / SMB / WebDAV / NFS / SFTP 整源加入隱私保密庫，或瀏覽並僅綁定其中的指定子資料夾（不影響其他正常片源）。',
    ja: '保存済みの NAS / SMB / WebDAV / NFS / SFTP ソース全体、または特定のサブフォルダだけを保管庫に紐付けられます。',
  );
  String get vaultNoSavedSources => _pick(
    en: 'No NAS or local media sources configured yet. Add one in Sources or pick a local folder above.',
    zh: '尚未配置任何 NAS 或本地媒体源。您可以先在「片源」页添加 NAS，或直接切换到「本地文件夹」导入。',
    zhHant: '尚未設定任何 NAS 或本機媒體源。您可先在「片源」頁新增 NAS，或直接切換至「本機資料夾」匯入。',
    ja: '保存済みの NAS / ローカルソースがありません。「ローカルフォルダ」から追加するか、ソース画面で先に NAS を登録してください。',
  );
  String get vaultBindWholeSource => _pick(
    en: 'Bind Source',
    zh: '整源加入',
    zhHant: '整源加入',
    ja: 'ソース全体を紐付け',
  );
  String get vaultPickSubfolder => _pick(
    en: 'Pick Subfolder',
    zh: '选子文件夹',
    zhHant: '選子資料夾',
    ja: 'サブフォルダ選択',
  );
  String get vaultBoundTag => _pick(
    en: 'In Vault',
    zh: '已在保密库',
    zhHant: '已在保密庫',
    ja: '保管庫に紐付け済',
  );
  String get vaultRescan => _pick(
    en: 'Rescan',
    zh: '刷新片源',
    zhHant: '重新掃描',
    ja: '再スキャン',
  );
  String get vaultRescanAll => _pick(
    en: 'Rescan All',
    zh: '全部刷新',
    zhHant: '全部重新掃描',
    ja: 'すべて再スキャン',
  );
  String get vaultUnbindRestore => _pick(
    en: 'Restore to Library',
    zh: '移出保密库',
    zhHant: '移出保密庫',
    ja: '通常ライブラリへ戻す',
  );
  String get vaultBoundFoldersLabel => _pick(
    en: 'Bound Vault Folders',
    zh: '已绑定保密库片源',
    zhHant: '已綁定保密庫片源',
    ja: '紐付け済みフォルダ',
  );
  String get vaultLibraryIntro => _pick(
    en: 'Select existing library items to move into the PIN-locked Privacy Vault. They will immediately hide from Home, Library, and Search and can be restored anytime.',
    zh: '勾选普通媒体库中的现有影片移入隐私保密库。移入后将立即从首页、媒体库和搜索中隐藏，随时可一键移出恢复。',
    zhHant: '勾選一般媒體庫中的現有影片移入隱私保密庫。移入後將立即從首頁、媒體庫與搜尋中隱藏，隨時可一鍵移出復原。',
    ja: '通常ライブラリの項目を選んで保管庫へ移動します。移動後はホーム・通常ライブラリ・検索から非表示になり、いつでも元に戻せます。',
  );
  String get vaultLibrarySearchHint => _pick(
    en: 'Filter existing library items…',
    zh: '搜索媒体库影片名称…',
    zhHant: '搜尋媒體庫影片名稱…',
    ja: '通常ライブラリを検索…',
  );
  String get vaultLibraryEmpty => _pick(
    en: 'No normal library items available to move.',
    zh: '普通媒体库中暂无可移入的影片。',
    zhHant: '一般媒體庫中暫無可移入的影片。',
    ja: '移動できる通常ライブラリ項目がありません。',
  );
  String get vaultSelectAll => _pick(
    en: 'Select All',
    zh: '全选',
    zhHant: '全選',
    ja: 'すべて選択',
  );
  String get vaultClearSelection => _pick(
    en: 'Clear',
    zh: '取消勾选',
    zhHant: '清除選取',
    ja: '選択解除',
  );
  String vaultMoveSelectedBtn(int count) => _pick(
    en: count > 0 ? 'Move to Vault ($count)' : 'Move to Vault',
    zh: count > 0 ? '移入隐私保密库 ($count)' : '移入隐私保密库',
    zhHant: count > 0 ? '移入隱私保密庫 ($count)' : '移入隱私保密庫',
    ja: count > 0 ? '保管庫へ移動 ($count)' : '保管庫へ移動',
  );
  String vaultLinkedSnack(String name, int added, int updated) => _pick(
    en: 'Linked "$name" to Vault (+$added new, ~$updated updated)',
    zh: '已将「$name」导入隐私保密库（新增 $added，更新 $updated）',
    zhHant: '已將「$name」匯入隱私保密庫（新增 $added，更新 $updated）',
    ja: '「$name」を保管庫に紐付けました（新規 $added / 更新 $updated）',
  );
  String vaultRescannedSnack(String name, int added, int updated) => _pick(
    en: 'Rescanned "$name" (+$added new, ~$updated updated)',
    zh: '已刷新「$name」（新增 $added，更新 $updated）',
    zhHant: '已重新掃描「$name」（新增 $added，更新 $updated）',
    ja: '「$name」を再スキャンしました（新規 $added / 更新 $updated）',
  );
  String vaultMovedItemsSnack(int count) => _pick(
    en: 'Moved $count item(s) into Privacy Vault',
    zh: '已将 $count 部影片移入隐私保密库',
    zhHant: '已將 $count 部影片移入隱私保密庫',
    ja: '$count 件の項目を保管庫へ移動しました',
  );
  String vaultUnboundSnack(String name) => _pick(
    en: 'Restored "$name" back to normal Library',
    zh: '已将「$name」移出保密库并恢复到普通媒体库',
    zhHant: '已將「$name」移出保密庫並復原至一般媒體庫',
    ja: '「$name」を通常ライブラリへ戻しました',
  );
  String get vaultWorking => _pick(
    en: 'Scanning & importing…',
    zh: '正在扫描并导入片源…',
    zhHant: '正在掃描並匯入片源…',
    ja: 'スキャン・取り込み中…',
  );

  // --- Cloudflare Human Verification & Upstream Error Attribution ---
  String get cfSheetTitle => _pick(
    en: 'Human Verification · Built-in Browser',
    zh: '人机验证 · 内置浏览器',
    zhHant: '人機驗證 · 內建瀏覽器',
    ja: '人間認証 · 内蔵ブラウザ',
  );
  String get cfSheetGuidance => _pick(
    en: 'The remote site requires manual verification (not a Fira Player bug). Complete the check below, then tap "Done, Retry" to sync cookies and continue.',
    zh: '目标网站开启了 Cloudflare / 人机验证（非 Fira Player 问题）。请在下方内置浏览器中手动完成验证，页面正常打开后点击「已完成验证，继续」。',
    zhHant: '目標網站開啟了 Cloudflare / 人機驗證（非 Fira Player 問題）。請在下方內建瀏覽器中手動完成驗證，頁面正常開啟後點擊「已完成驗證，繼續」。',
    ja: '接続先サイトで人間認証が必要です（Fira Player の不具合ではありません）。下の内蔵ブラウザで手動認証を完了後、「認証完了・再試行」を押してください。',
  );
  String get cfDoneRetryBtn => _pick(
    en: 'Done, Retry',
    zh: '已完成验证，继续',
    zhHant: '已完成驗證，繼續',
    ja: '認証完了・再試行',
  );
  String get cfOpenBrowserBtn => _pick(
    en: 'Open Built-in Browser',
    zh: '在内置浏览器打开验证',
    zhHant: '在內建瀏覽器開啟驗證',
    ja: '内蔵ブラウザで認証',
  );
  String get cfSwitchSourceBtn => _pick(
    en: 'Switch Source',
    zh: '切换其他线路/源',
    zhHant: '切換其他線路/來源',
    ja: '他のソースに切替',
  );
  String get cfReloadTooltip => _pick(
    en: 'Reload',
    zh: '刷新页面',
    zhHant: '重新整理',
    ja: '再読み込み',
  );
  String get cfCopyUrlBtn => _pick(
    en: 'Copy URL',
    zh: '复制网址',
    zhHant: '複製網址',
    ja: 'URL をコピー',
  );
  String get cfUrlCopiedSnack => _pick(
    en: 'URL copied to clipboard',
    zh: '已复制网址到剪贴板',
    zhHant: '已複製網址至剪貼簿',
    ja: 'URL をコピーしました',
  );
  String get cfFallbackTitle => _pick(
    en: 'Embedded WebView Unavailable on This Platform',
    zh: '当前平台暂不支持嵌入式内置浏览器',
    zhHant: '目前平台暫不支援嵌入式內建瀏覽器',
    ja: 'このプラットフォームでは内蔵 WebView を利用できません',
  );
  String get cfFallbackBody => _pick(
    en: 'Open the URL in your system browser to finish verification, then optionally paste the resulting Cookie below and tap "Done, Retry".',
    zh: '您可复制下方链接在系统浏览器中完成验证；如需携带会话 Cookie，可粘贴到下方输入框后点击「已完成验证，继续」。',
    zhHant: '您可複製下方連結於系統瀏覽器完成驗證；如需攜帶工作階段 Cookie，可貼上至下方輸入框後點擊「已完成驗證，繼續」。',
    ja: '下の URL を外部ブラウザで開いて認証を完了し、必要に応じて Cookie を貼り付けて「認証完了・再試行」を押してください。',
  );
  String get cfManualCookieHint => _pick(
    en: 'Optional: paste verified Cookie (e.g. cf_clearance=...)',
    zh: '可选：粘贴验证后的 Cookie（如 cf_clearance=...）',
    zhHant: '選填：貼上驗證後的 Cookie（如 cf_clearance=...）',
    ja: '任意：認証後の Cookie を貼り付け（例: cf_clearance=...）',
  );
  String get cfSurfSaveInlineHint => _pick(
    en: 'Cloudflare human check detected on this website (not a Fira Player issue). Complete verification in the browser below, then tap Retry.',
    zh: '检测到对方网站开启了 Cloudflare 人机验证（非 Fira Player 问题）。请在下方内置浏览器中手动完成验证后点击「重新嗅探」。',
    zhHant: '偵測到對方網站開啟了 Cloudflare 人機驗證（非 Fira Player 問題）。請在下方內建瀏覽器手動完成驗證後點擊「重新嗅探」。',
    ja: '接続先サイトで Cloudflare 人間認証が検出されました（Fira Player の不具合ではありません）。下のブラウザで認証後に再試行してください。',
  );
  String get cfVerifiedSyncedSnack => _pick(
    en: 'Verification session synced — retrying request…',
    zh: '已同步验证会话，正在自动重试…',
    zhHant: '已同步驗證工作階段，正在自動重試…',
    ja: '認証セッションを同期しました。再試行しています…',
  );
}
