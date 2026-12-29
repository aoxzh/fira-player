// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

// Per-Profile Source Authorization (ACL) dialog allowing the Owner profile to
// hide specific configured media sources from any non-owner or Kids profile.

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../bridge/fira_core_service.dart';
import '../bridge/fira_library_bridge_ext.dart';
import '../features/library/library_state.dart';
import '../theme/theme.dart';

/// Opens the Owner Source Access (ACL) dialog for a non-owner/Kids [profile].
Future<bool?> showProfileBlockedSourcesDialog(
  BuildContext context, {
  required FiraUserProfile profile,
}) {
  return showDialog<bool>(
    context: context,
    builder: (_) => ProfileBlockedSourcesDialog(profile: profile),
  );
}

/// Modal dialog letting the Owner toggle which configured media sources are
/// hidden from [profile] via `__fira_query__:profile:blocked_sources:` and
/// `__fira_cmd__:profile:set_blocked_sources:`.
class ProfileBlockedSourcesDialog extends ConsumerStatefulWidget {
  const ProfileBlockedSourcesDialog({
    super.key,
    required this.profile,
  });

  final FiraUserProfile profile;

  @override
  ConsumerState<ProfileBlockedSourcesDialog> createState() =>
      _ProfileBlockedSourcesDialogState();
}

class _ProfileBlockedSourcesDialogState
    extends ConsumerState<ProfileBlockedSourcesDialog> {
  Set<int> _blockedIds = <int>{};
  List<FiraSource> _sources = const <FiraSource>[];
  bool _loading = true;
  bool _saving = false;
  String? _errorText;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final core = ref.read(firaCoreProvider);
      final sources = await core.listSources();
      final blocked = await core.getProfileBlockedSources(widget.profile.id);
      if (!mounted) return;
      setState(() {
        _sources = sources;
        _blockedIds = Set<int>.of(blocked);
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _errorText = '$e';
      });
    }
  }

  Future<void> _save() async {
    setState(() {
      _saving = true;
      _errorText = null;
    });
    try {
      final core = ref.read(firaCoreProvider);
      await core.setProfileBlockedSources(
        profileId: widget.profile.id,
        blockedSourceIds: _blockedIds,
      );
      ref.invalidate(familyProfilesProvider);
      ref.invalidate(activeFamilyProfileProvider);
      invalidateAllLibraryProviders(ref);
      if (mounted) Navigator.of(context).pop(true);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _errorText = '$e';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final locale = Localizations.localeOf(context);
    final colors = context.firaColors;

    return AlertDialog(
      key: const Key('profile_blocked_sources_dialog'),
      title: Text(
        _aclLocaleText(
          locale,
          en: 'Source Access · ${widget.profile.name}',
          zhHans: '媒体源访问权限 · ${widget.profile.name}',
          zhHant: '媒體來源存取權限 · ${widget.profile.name}',
          ja: 'ソースアクセス制御・${widget.profile.name}',
        ),
      ),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 440, maxHeight: 420),
        child: _loading
            ? const SizedBox(
                height: 120,
                child: Center(child: CircularProgressIndicator()),
              )
            : _sources.isEmpty
                ? Padding(
                    padding: const EdgeInsets.symmetric(
                      vertical: FiraSpacing.lg,
                    ),
                    child: Text(
                      _aclLocaleText(
                        locale,
                        en: 'No media sources configured yet.',
                        zhHans: '暂未配置任何媒体源。',
                        zhHant: '尚未設定任何媒體來源。',
                        ja: 'メディアソースはまだ登録されていません。',
                      ),
                      style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                  )
                : SingleChildScrollView(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(
                          _aclLocaleText(
                            locale,
                            en: 'Toggle on to hide a source and all of its media from this profile.',
                            zhHans: '开启开关后，该成员档案将无法看到对应媒体源及其全部内容。',
                            zhHant: '開啟開關後，該成員檔案將無法看到對應媒體來源及其全部內容。',
                            ja: 'オンにすると、このプロフィールから対象ソースの全メディアが非表示になります。',
                          ),
                          style: Theme.of(context).textTheme.bodySmall?.copyWith(
                            color: colors.onSurfaceVariant,
                          ),
                        ),
                        const SizedBox(height: FiraSpacing.sm),
                        for (final source in _sources)
                          SwitchListTile(
                            key: Key('profile_acl_source_toggle_${source.id}'),
                            contentPadding: EdgeInsets.zero,
                            title: Row(
                              children: [
                                Flexible(
                                  child: Text(
                                    source.name,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                                const SizedBox(width: FiraSpacing.xs),
                                FiraMetaTag(
                                  label: source.kind.toUpperCase(),
                                ),
                              ],
                            ),
                            subtitle: Text(
                              _blockedIds.contains(source.id)
                                  ? _aclLocaleText(
                                      locale,
                                      en: 'Hidden from this profile',
                                      zhHans: '对该档案隐藏',
                                      zhHant: '對該檔案隱藏',
                                      ja: 'このプロフィールで非表示',
                                    )
                                  : _aclLocaleText(
                                      locale,
                                      en: 'Visible',
                                      zhHans: '可见',
                                      zhHant: '可見',
                                      ja: '表示中',
                                    ),
                              style: Theme.of(context).textTheme.bodySmall
                                  ?.copyWith(
                                    color: _blockedIds.contains(source.id)
                                        ? colors.danger
                                        : colors.onSurfaceVariant,
                                  ),
                            ),
                            value: _blockedIds.contains(source.id),
                            onChanged: _saving
                                ? null
                                : (hide) => setState(() {
                                    if (hide) {
                                      _blockedIds.add(source.id);
                                    } else {
                                      _blockedIds.remove(source.id);
                                    }
                                  }),
                          ),
                        if (_errorText != null) ...[
                          const SizedBox(height: FiraSpacing.sm),
                          Text(
                            _errorText!,
                            key: const Key('profile_acl_error'),
                            style: Theme.of(context).textTheme.bodySmall
                                ?.copyWith(color: colors.danger),
                          ),
                        ],
                      ],
                    ),
                  ),
      ),
      actions: [
        TextButton(
          onPressed: _saving ? null : () => Navigator.of(context).pop(false),
          child: Text(
            _aclLocaleText(
              locale,
              en: 'Cancel',
              zhHans: '取消',
              zhHant: '取消',
              ja: 'キャンセル',
            ),
          ),
        ),
        FilledButton(
          key: const Key('profile_acl_save_btn'),
          onPressed: (_loading || _saving || _sources.isEmpty) ? null : _save,
          child: _saving
              ? const SizedBox.square(
                  dimension: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : Text(
                  _aclLocaleText(
                    locale,
                    en: 'Save',
                    zhHans: '保存',
                    zhHant: '儲存',
                    ja: '保存',
                  ),
                ),
        ),
      ],
    );
  }
}

String _aclLocaleText(
  Locale locale, {
  required String en,
  required String zhHans,
  required String zhHant,
  required String ja,
}) => switch (locale.languageCode.toLowerCase()) {
  'ja' => ja,
  'zh' =>
    (locale.scriptCode == 'Hant' ||
            locale.countryCode == 'TW' ||
            locale.countryCode == 'HK')
        ? zhHant
        : zhHans,
  _ => en,
};
