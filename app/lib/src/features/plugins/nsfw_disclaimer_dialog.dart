// Long, scrollable 6-clause 18+ Legal & Compliance Disclaimer required before
// enabling the default-OFF Official NSFW Metadata & Private Vault plugin.

import 'package:material_ui/material_ui.dart';

import '../../bridge/fira_official_plugins_provider.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../theme/theme.dart';
import '../../widgets/fira_adaptive_sheet.dart';

/// Displays the mandatory 18+ compliance disclaimer dialog.
///
/// Returns `true` ONLY when the user checks the confirmation box and explicitly
/// taps "Enable Official Plugin"; otherwise returns `false`.
Future<bool> showNsfwDisclaimerDialog(BuildContext context) async {
  final accepted = await showFiraAdaptiveDialog<bool>(
    context: context,
    barrierDismissible: true,
    builder: (_) => const NsfwDisclaimerDialog(),
  );
  return accepted == true;
}

class _DisclaimerClause {
  const _DisclaimerClause({required this.title, required this.body});

  final String title;
  final String body;
}

/// Hinge-safe Obsidian Cinema dialog containing the full 6-clause 18+ legal and
/// privacy compliance disclaimer with a mandatory confirmation checkbox.
class NsfwDisclaimerDialog extends StatefulWidget {
  const NsfwDisclaimerDialog({super.key});

  @override
  State<NsfwDisclaimerDialog> createState() => _NsfwDisclaimerDialogState();
}

class _NsfwDisclaimerDialogState extends State<NsfwDisclaimerDialog> {
  final ScrollController _scrollController = ScrollController();
  bool _accepted = false;

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  List<_DisclaimerClause> _clauses(AppLocalizations l10n) => [
    _DisclaimerClause(
      title: l10n.nsfwDisclaimerClause1Title,
      body: l10n.nsfwDisclaimerClause1Body,
    ),
    _DisclaimerClause(
      title: l10n.nsfwDisclaimerClause2Title,
      body: l10n.nsfwDisclaimerClause2Body,
    ),
    _DisclaimerClause(
      title: l10n.nsfwDisclaimerClause3Title,
      body: l10n.nsfwDisclaimerClause3Body,
    ),
    _DisclaimerClause(
      title: l10n.nsfwDisclaimerClause4Title,
      body: l10n.nsfwDisclaimerClause4Body,
    ),
    _DisclaimerClause(
      title: l10n.nsfwDisclaimerClause5Title,
      body: l10n.nsfwDisclaimerClause5Body,
    ),
    _DisclaimerClause(
      title: l10n.nsfwDisclaimerClause6Title,
      body: l10n.nsfwDisclaimerClause6Body,
    ),
  ];

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = context.firaColors;
    final textTheme = Theme.of(context).textTheme;
    final clauses = _clauses(l10n);

    return FiraAdaptiveDialog(
      key: const Key('nsfw_disclaimer_dialog'),
      maxWidth: 580,
      padding: const EdgeInsets.all(FiraSpacing.lg),
      title: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Icon(
            Icons.verified_user_outlined,
            size: 22,
            color: colors.onSurfaceVariant,
          ),
          const SizedBox(width: FiraSpacing.sm),
          Expanded(
            child: Text(
              l10n.nsfwDisclaimerTitle,
              style: textTheme.titleLarge?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          const SizedBox(width: FiraSpacing.xs),
          const FiraMetaTag(label: '18+ · $kOfficialNsfwDisclaimerVersion'),
        ],
      ),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            l10n.nsfwDisclaimerIntro,
            style: textTheme.bodySmall?.copyWith(
              color: colors.onSurfaceVariant,
              height: 1.45,
            ),
          ),
          const SizedBox(height: FiraSpacing.md),
          Flexible(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 340),
              child: FiraSurfaceCard(
                padding: EdgeInsets.zero,
                child: Scrollbar(
                  controller: _scrollController,
                  thumbVisibility: true,
                  child: SingleChildScrollView(
                    key: const Key('nsfw_disclaimer_scroll_view'),
                    controller: _scrollController,
                    padding: const EdgeInsets.all(FiraSpacing.md),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        for (var i = 0; i < clauses.length; i++) ...[
                          if (i > 0) ...[
                            const SizedBox(height: FiraSpacing.md),
                            Divider(height: 1, color: colors.hairlineBorder),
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
          const SizedBox(height: FiraSpacing.md),
          FiraSurfaceCard(
            padding: const EdgeInsets.symmetric(
              horizontal: FiraSpacing.sm,
              vertical: FiraSpacing.xs,
            ),
            onTap: () => setState(() => _accepted = !_accepted),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Checkbox(
                  key: const Key('nsfw_disclaimer_accept_checkbox'),
                  value: _accepted,
                  onChanged: (v) => setState(() => _accepted = v ?? false),
                ),
                const SizedBox(width: FiraSpacing.xs),
                Expanded(
                  child: Text(
                    l10n.nsfwDisclaimerAcceptCheckbox,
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
        ],
      ),
      actions: [
        TextButton(
          key: const Key('nsfw_disclaimer_cancel_btn'),
          onPressed: () => Navigator.of(context).pop(false),
          child: Text(l10n.connectCancel),
        ),
        FilledButton(
          key: const Key('nsfw_disclaimer_confirm_btn'),
          onPressed: _accepted ? () => Navigator.of(context).pop(true) : null,
          child: Text(l10n.nsfwDisclaimerEnableBtn),
        ),
      ],
    );
  }
}
