// Scroll-safe, TV D-Pad & keyboard accessible informed-consent modal required
// before enabling Community Source Bridge or performing a first external import.
//
// Compliance: Explicitly states that FirePlayer provides only a neutral generic
// protocol parser, ships zero bundled sources, is NOT affiliated with or
// endorsing third-party community feeds, and places legal/copyright compliance
// solely on the user. Styled strictly with tokens.dart semantic colors.

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/generated/app_localizations.dart';
import '../../theme/theme.dart';
import '../../widgets/fira_adaptive_sheet.dart';
import 'plugin_l10n.dart';

/// Shows the mandatory informed-consent disclaimer modal for Community Source
/// Bridge.
///
/// Returns `true` ONLY when the user explicitly checks the acknowledgement box
/// and confirms; returns `false` on cancel or dismissal.
Future<bool> showCommunitySourceDisclaimerDialog(BuildContext context) async {
  final accepted = await showFiraAdaptiveDialog<bool>(
    context: context,
    barrierDismissible: true,
    builder: (_) => const CommunitySourceDisclaimerDialog(),
  );
  return accepted == true;
}

class _ConsentClause {
  const _ConsentClause({required this.title, required this.body});

  final String title;
  final String body;
}

/// Persistent "Community · Unofficial" trust badge styled exclusively with
/// `tokens.dart` semantic tokens.
class CommunityUnofficialBadge extends StatelessWidget {
  const CommunityUnofficialBadge({super.key, this.compact = false});

  final bool compact;

  @override
  Widget build(BuildContext context) {
    final colors = context.firaColors;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final l10n = Localizations.of<AppLocalizations>(context, AppLocalizations);
    final label =
        l10n?.communitySourceUnofficialBadge ??
        pluginText(
          context,
          en: 'Community · Unofficial',
          zhHans: '社区 · 非官方',
          zhHant: '社群 · 非官方',
          ja: 'コミュニティ · 非公式',
        );
    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: compact ? FiraSpacing.xs + 2 : FiraSpacing.sm,
        vertical: compact ? 2 : FiraSpacing.xs,
      ),
      decoration: BoxDecoration(
        color: colors.warning.withValues(alpha: isDark ? 0.16 : 0.12),
        borderRadius: BorderRadius.circular(FiraRadius.tag),
        border: Border.all(
          color: colors.warning.withValues(alpha: isDark ? 0.42 : 0.36),
          width: 0.75,
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            Icons.shield_outlined,
            size: compact ? 11 : 13,
            color: colors.warning,
          ),
          const SizedBox(width: FiraSpacing.xs),
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: compact ? 10 : 11,
                height: 1.15,
                fontWeight: FontWeight.w700,
                letterSpacing: 0.2,
                color: colors.warning,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Hinge-safe, scroll-safe, TV D-Pad & keyboard accessible informed-consent
/// dialog for Community Source Bridge.
class CommunitySourceDisclaimerDialog extends StatefulWidget {
  const CommunitySourceDisclaimerDialog({super.key});

  @override
  State<CommunitySourceDisclaimerDialog> createState() =>
      _CommunitySourceDisclaimerDialogState();
}

class _CommunitySourceDisclaimerDialogState
    extends State<CommunitySourceDisclaimerDialog> {
  final ScrollController _scrollController = ScrollController();
  final FocusNode _clauseFocusNode = FocusNode(
    debugLabel: 'community_disclaimer_clauses',
  );
  bool _clausesFocused = false;
  bool _checkboxFocused = false;
  bool _accepted = false;

  @override
  void dispose() {
    _clauseFocusNode.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  /// Attempts to scroll the clauses list by [delta]. Returns `true` if the
  /// scroll position actually had room to move (so D-Pad Up/Down scrolls
  /// clauses first and passes focus to the checkbox/actions once at an edge).
  bool _scrollBy(double delta) {
    if (!_scrollController.hasClients) return false;
    final pos = _scrollController.position;
    final current = pos.pixels;
    final target = (current + delta).clamp(0.0, pos.maxScrollExtent);
    if ((target - current).abs() < 1.0) return false;
    _scrollController.animateTo(
      target,
      duration: FiraDurations.fast,
      curve: FiraCurves.standard,
    );
    return true;
  }

  KeyEventResult _handleClauseKeyEvent(FocusNode _, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.arrowDown) {
      return _scrollBy(96)
          ? KeyEventResult.handled
          : KeyEventResult.ignored;
    }
    if (key == LogicalKeyboardKey.arrowUp) {
      return _scrollBy(-96)
          ? KeyEventResult.handled
          : KeyEventResult.ignored;
    }
    if (key == LogicalKeyboardKey.pageDown) {
      return _scrollBy(180)
          ? KeyEventResult.handled
          : KeyEventResult.ignored;
    }
    if (key == LogicalKeyboardKey.pageUp) {
      return _scrollBy(-180)
          ? KeyEventResult.handled
          : KeyEventResult.ignored;
    }
    return KeyEventResult.ignored;
  }

  List<_ConsentClause> _clauses(BuildContext context) {
    final l10n = Localizations.of<AppLocalizations>(context, AppLocalizations);
    return [
      _ConsentClause(
        title:
            l10n?.communityDisclaimerClause1Title ??
            pluginText(
              context,
              en: '1. Neutral Protocol Parser Only',
              zhHans: '1. 仅提供中立的通用协议解析器',
              zhHant: '1. 僅提供中立的通用協定解析器',
              ja: '1. 中立的な汎用プロトコル解析のみを提供',
            ),
        body:
            l10n?.communityDisclaimerClause1Body ??
            pluginText(
              context,
              en: 'FirePlayer only provides a neutral, generic protocol parser for community-authored JSON/XML VOD feeds and subscription manifests. FirePlayer does not host, index, proxy, or cache third-party media streams.',
              zhHans: 'FirePlayer 仅提供用于解析社区编写的通用 JSON/XML 点播源与订阅清单的中立协议解析器，不托管、不索引、不代理也不缓存任何第三方媒体流。',
              zhHant: 'FirePlayer 僅提供用於解析社群編寫的通用 JSON/XML 隨選來源與訂閱清單的中立協定解析器，不託管、不索引、不代理亦不快取任何第三方媒體串流。',
              ja: 'FirePlayer はコミュニティ作成の汎用 JSON/XML VOD フィードおよび購読マニフェストを解析する中立的なパーサーのみを提供し、第三者のメディア配信をホスト・索引・中継・キャッシュしません。',
            ),
      ),
      _ConsentClause(
        title:
            l10n?.communityDisclaimerClause2Title ??
            pluginText(
              context,
              en: '2. Strictly Unofficial Third-Party Origin',
              zhHans: '2. 全部来源均来自第三方社区（非官方）',
              zhHant: '2. 全部來源均來自第三方社群（非官方）',
              ja: '2. すべて非公式のサードパーティ・コミュニティ提供',
            ),
        body:
            l10n?.communityDisclaimerClause2Body ??
            pluginText(
              context,
              en: 'All rules, feeds, subscriptions, metadata, and playback URLs come exclusively from community or user-supplied sources. They are NOT official, NOT affiliated with, NOT verified, and NOT endorsed by FirePlayer.',
              zhHans: '所有规则、点播源、订阅清单、元数据及播放地址均完全由社区或用户自行提供，并非官方内容，与 FirePlayer 没有任何关联，也不代表 FirePlayer 的认可或担保。',
              zhHant: '所有規則、隨選來源、訂閱清單、中繼資料與播放網址皆完全由社群或使用者自行提供，並非官方內容，與 FirePlayer 無任何關聯，亦不代表 FirePlayer 之認可或擔保。',
              ja: 'すべてのルール、フィード、購読リスト、メタデータおよび再生 URL はコミュニティまたはユーザー自身の提供によるものであり、FirePlayer の公式機能ではなく、提携・検証・推奨されたものではありません。',
            ),
      ),
      _ConsentClause(
        title:
            l10n?.communityDisclaimerClause3Title ??
            pluginText(
              context,
              en: '3. Zero Bundled Content & Strict Gating',
              zhHans: '3. 零内置源与严格访问隔离',
              zhHant: '3. 零內建來源與嚴格存取隔離',
              ja: '3. プリインストールソースなし・厳格な制限',
            ),
        body:
            l10n?.communityDisclaimerClause3Body ??
            pluginText(
              context,
              en: 'FirePlayer ships with zero built-in community sources or default subscriptions. This bridge is disabled by default, unavailable on App Store builds, blocked in Kids Mode, and can be revoked at any time to clear all imported sources.',
              zhHans: 'FirePlayer 不内置任何社区源或默认订阅列表。该桥接模块默认关闭，在 App Store 版本中完全不可用，在儿童模式下自动屏蔽，且您可随时撤回同意并一键清空所有已导入源。',
              zhHant: 'FirePlayer 不內建任何社群來源或預設訂閱清單。此橋接模組預設關閉，於 App Store 版本完全隱藏不可用，於兒童模式自動封鎖，且您可隨時撤回同意並一鍵清除所有已匯入來源。',
              ja: 'FirePlayer には初期設定のコミュニティソースや購読リストは一切含まれません。本機能は初期状態で無効であり、App Store 版およびキッズモードでは利用できません。いつでも同意を撤回し全ソースを削除できます。',
            ),
      ),
      _ConsentClause(
        title:
            l10n?.communityDisclaimerClause4Title ??
            pluginText(
              context,
              en: '4. User Legal & Copyright Responsibility',
              zhHans: '4. 用户自行承担法律与版权合规责任',
              zhHant: '4. 使用者自行承擔法律與著作權合規責任',
              ja: '4. 法令・著作権遵守に関するユーザー責任',
            ),
        body:
            l10n?.communityDisclaimerClause4Body ??
            pluginText(
              context,
              en: 'You are solely responsible for verifying that every source you import and every stream you play complies with applicable copyright, licensing, and local laws in your jurisdiction.',
              zhHans: '您需自行核实并承担所导入的每一个第三方源及播放内容在您所在地区的版权、许可及相关法律法规合规责任。',
              zhHant: '您須自行查核並承擔所匯入的每一個第三方來源與播放內容在您所在地區的著作權、授權及相關法律法規合規責任。',
              ja: 'インポートするすべてのソースおよび再生するストリームが、お住まいの地域の著作権法・ライセンスおよび関連法令に適合していることの確認と責任は、すべてユーザーご自身に帰属します。',
            ),
      ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final l10n = Localizations.of<AppLocalizations>(context, AppLocalizations);
    final colors = context.firaColors;
    final textTheme = Theme.of(context).textTheme;
    final clauses = _clauses(context);

    final title =
        l10n?.communityDisclaimerTitle ??
        pluginText(
          context,
          en: 'Community Source Bridge Disclaimer',
          zhHans: '通用社区源桥接免责声明',
          zhHant: '通用社群來源橋接免責聲明',
          ja: 'コミュニティソースブリッジ免責事項',
        );
    final intro =
        l10n?.communityDisclaimerIntro ??
        pluginText(
          context,
          en: 'Please read carefully before enabling or importing any external community source.',
          zhHans: '在启用该功能或导入任何外部社区源之前，请仔细阅读以下条款。',
          zhHant: '在啟用此功能或匯入任何外部社群來源之前，請仔細閱讀以下條款。',
          ja: '機能を有効化または外部コミュニティソースをインポートする前に、以下の内容を必ずご確認ください。',
        );
    final checkboxLabel =
        l10n?.communityDisclaimerAcceptCheckbox ??
        pluginText(
          context,
          en: 'I understand all community sources are unofficial third-party content not provided by FirePlayer, and I accept full legal & copyright responsibility.',
          zhHans: '我已了解所有社区源均为非官方第三方内容，与 FirePlayer 无关，并愿自行承担全部法律与版权合规责任。',
          zhHant: '我已瞭解所有社群來源均為非官方第三方內容，與 FirePlayer 無關，並願自行承擔全部法律與著作權合規責任。',
          ja: 'すべてのコミュニティソースが FirePlayer とは無関係な非公式サードパーティ製であることを理解し、法令・著作権上の全責任を負うことに同意します。',
        );
    final cancelLabel =
        l10n?.communityDisclaimerCancelBtn ??
        pluginText(
          context,
          en: 'Cancel',
          zhHans: '取消',
          zhHant: '取消',
          ja: 'キャンセル',
        );
    final confirmLabel =
        l10n?.communityDisclaimerConfirmBtn ??
        pluginText(
          context,
          en: 'Accept & Enable',
          zhHans: '同意并启用',
          zhHant: '同意並啟用',
          ja: '同意して有効化',
        );

    return CallbackShortcuts(
      bindings: <ShortcutActivator, VoidCallback>{
        const SingleActivator(LogicalKeyboardKey.escape): () =>
            Navigator.of(context).pop(false),
        const SingleActivator(LogicalKeyboardKey.pageDown): () =>
            _scrollBy(180),
        const SingleActivator(LogicalKeyboardKey.pageUp): () => _scrollBy(-180),
      },
      child: FocusTraversalGroup(
        policy: OrderedTraversalPolicy(),
        child: FiraAdaptiveDialog(
          key: const Key('community_source_disclaimer_dialog'),
          maxWidth: 600,
          padding: const EdgeInsets.all(FiraSpacing.lg),
          title: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Icon(Icons.gavel_rounded, size: 20, color: colors.warning),
                  const SizedBox(width: FiraSpacing.sm),
                  Expanded(
                    child: Text(
                      title,
                      style: textTheme.titleLarge?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: FiraSpacing.xs),
              const CommunityUnofficialBadge(compact: true),
            ],
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                intro,
                style: textTheme.bodySmall?.copyWith(
                  color: colors.onSurfaceVariant,
                  height: 1.45,
                ),
              ),
              const SizedBox(height: FiraSpacing.md),
              Flexible(
                child: FocusTraversalOrder(
                  order: const NumericFocusOrder(1),
                  child: Focus(
                    key: const Key('community_disclaimer_clauses_focus'),
                    focusNode: _clauseFocusNode,
                    autofocus: true,
                    onFocusChange: (f) => setState(() => _clausesFocused = f),
                    onKeyEvent: _handleClauseKeyEvent,
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxHeight: 340),
                      child: AnimatedContainer(
                        duration: FiraDurations.fast,
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(FiraRadius.card),
                          border: Border.all(
                            color: _clausesFocused
                                ? colors.accent
                                : Colors.transparent,
                            width: _clausesFocused ? 1.5 : 0,
                          ),
                        ),
                        child: FiraSurfaceCard(
                          padding: EdgeInsets.zero,
                          child: Scrollbar(
                            controller: _scrollController,
                            thumbVisibility: true,
                            child: SingleChildScrollView(
                              key: const Key('community_disclaimer_scroll_view'),
                              controller: _scrollController,
                              padding: const EdgeInsets.all(FiraSpacing.md),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  for (var i = 0; i < clauses.length; i++) ...[
                                    if (i > 0) ...[
                                      const SizedBox(height: FiraSpacing.md),
                                      Divider(
                                        height: 1,
                                        color: colors.hairlineBorder,
                                      ),
                                      const SizedBox(height: FiraSpacing.md),
                                    ],
                                    Text(
                                      clauses[i].title,
                                      style: textTheme.titleSmall?.copyWith(
                                        fontWeight: FontWeight.w600,
                                        color: colors.onSurface,
                                      ),
                                    ),
                                    const SizedBox(height: FiraSpacing.xs),
                                    Text(
                                      clauses[i].body,
                                      style: textTheme.bodySmall?.copyWith(
                                        color: colors.onSurfaceVariant,
                                        height: 1.5,
                                      ),
                                    ),
                                  ],
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: FiraSpacing.md),
              FocusTraversalOrder(
                order: const NumericFocusOrder(2),
                child: Semantics(
                  checked: _accepted,
                  label: checkboxLabel,
                  child: Material(
                    color: colors.surfaceElevated,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(FiraRadius.card),
                      side: BorderSide(
                        color: _checkboxFocused
                            ? colors.accent
                            : colors.hairlineBorder,
                        width: _checkboxFocused ? 1.5 : 0.75,
                      ),
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: InkWell(
                      key: const Key('community_disclaimer_checkbox'),
                      onFocusChange: (f) =>
                          setState(() => _checkboxFocused = f),
                      onTap: () => setState(() => _accepted = !_accepted),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: FiraSpacing.sm,
                          vertical: FiraSpacing.xs,
                        ),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.center,
                          children: [
                            ExcludeFocus(
                              child: Checkbox(
                                value: _accepted,
                                onChanged: (v) =>
                                    setState(() => _accepted = v ?? false),
                              ),
                            ),
                            const SizedBox(width: FiraSpacing.xs),
                            Expanded(
                              child: Text(
                                checkboxLabel,
                                style: textTheme.bodySmall?.copyWith(
                                  color: colors.onSurface,
                                  fontWeight: FontWeight.w500,
                                  height: 1.35,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
          actions: [
            FocusTraversalOrder(
              order: const NumericFocusOrder(3),
              child: TextButton(
                key: const Key('community_disclaimer_cancel_btn'),
                onPressed: () => Navigator.of(context).pop(false),
                child: Text(cancelLabel),
              ),
            ),
            FocusTraversalOrder(
              order: const NumericFocusOrder(4),
              child: FilledButton(
                key: const Key('community_disclaimer_confirm_btn'),
                onPressed: _accepted
                    ? () => Navigator.of(context).pop(true)
                    : null,
                child: Text(confirmLabel),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
