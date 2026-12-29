// Settings card for Family Profiles & Parental Controls (Infuse P0 #3 / NOD-05).
//
// Supports creating, editing, switching, and deleting family profiles, toggling
// Kids Mode, choosing a maximum content rating ceiling (G / PG / PG-13 / R / TV-*),
// and configuring a 4+ digit PIN (hashed via salted SHA-256 in Rust; never stored
// or displayed in plaintext).

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../bridge/fira_core_service.dart';
import '../../bridge/fira_library_bridge_ext.dart';
import '../../shell/profile_switcher_sheet.dart';
import '../../theme/theme.dart';
import 'settings_card_primitives.dart';

/// Curated avatar palette for family profiles (`#RRGGBB`).
const List<String> kProfileAvatarPalette = <String>[
  '#FF6B1A',
  '#2EC4B6',
  '#3A86FF',
  '#8338EC',
  '#FF006E',
  '#10B981',
  '#F59E0B',
  '#6366F1',
];

/// Supported content rating ceilings matching Rust `ContentRatingTier::parse`.
const List<String> kProfileContentRatings = <String>[
  'G',
  'PG',
  'PG-13',
  'R',
  'TV-Y',
  'TV-Y7',
  'TV-G',
  'TV-PG',
  'TV-14',
  'TV-MA',
];

/// Settings card managing Family Profiles & Parental Controls.
class FamilyProfilesSettingsCard extends ConsumerWidget {
  const FamilyProfilesSettingsCard({super.key});

  Future<bool> _ensureParentAuthorized(
    BuildContext context,
    WidgetRef ref,
    FiraUserProfile active,
    List<FiraUserProfile> profiles, {
    FiraUserProfile? targetProfile,
  }) async {
    final locale = Localizations.localeOf(context);
    final core = ref.read(firaCoreProvider);
    int? alreadyVerifiedProfileId;

    // 1. Kids Mode gate: require Kids PIN or Owner PIN before managing profiles.
    if (active.isKids) {
      final gate = active.hasPin
          ? active
          : profiles.cast<FiraUserProfile?>().firstWhere(
              (p) => p != null && p.isOwner && p.hasPin,
              orElse: () => null,
            );
      if (gate != null) {
        final ok = await showProfilePinPromptDialog(
          context,
          profileToVerify: gate,
          reasonLabel: _familyLocaleText(
            locale,
            en: 'Enter PIN for "${gate.name}" to manage Family Profiles while in Kids Mode.',
            zhHans: '儿童模式下管理家庭档案需验证「${gate.name}」的 PIN 码。',
            zhHant: '兒童模式下管理家庭檔案需驗證「${gate.name}」的 PIN 碼。',
            ja: 'キッズモード中にプロフィールを管理するには「${gate.name}」の PIN が必要です。',
          ),
          onVerify: (pin) => core.verifyProfilePin(gate.id, pin),
        );
        if (!ok || !context.mounted) return false;
        alreadyVerifiedProfileId = gate.id;
      }
    }

    // 2. Target PIN lock gate: editing or deleting another PIN-locked profile
    //    (including Owner when protected) always requires verifying that profile's PIN.
    if (targetProfile != null &&
        targetProfile.hasPin &&
        targetProfile.id != active.id &&
        targetProfile.id != alreadyVerifiedProfileId) {
      final ok = await showProfilePinPromptDialog(
        context,
        profileToVerify: targetProfile,
        reasonLabel: _familyLocaleText(
          locale,
          en: 'Enter PIN for "${targetProfile.name}" to modify or delete this protected profile.',
          zhHans: '修改或删除受保护的档案「${targetProfile.name}」需验证其 PIN 码。',
          zhHant: '修改或刪除受保護的檔案「${targetProfile.name}」需驗證其 PIN 碼。',
          ja: '保護されたプロフィール「${targetProfile.name}」を変更・削除するには PIN が必要です。',
        ),
        onVerify: (pin) => core.verifyProfilePin(targetProfile.id, pin),
      );
      if (!ok || !context.mounted) return false;
    }

    return true;
  }

  Future<void> _openEditor(
    BuildContext context,
    WidgetRef ref, {
    FiraUserProfile? existing,
    required FiraUserProfile active,
    required List<FiraUserProfile> profiles,
  }) async {
    final authorized = await _ensureParentAuthorized(
      context,
      ref,
      active,
      profiles,
      targetProfile: existing,
    );
    if (!authorized || !context.mounted) return;

    final saved = await showDialog<bool>(
      context: context,
      builder: (_) => _ProfileEditorDialog(existing: existing),
    );
    if (saved == true) {
      ref.read(libraryRefreshTickProvider.notifier).bump();
      ref.invalidate(familyProfilesProvider);
      ref.invalidate(activeFamilyProfileProvider);
    }
  }

  Future<void> _confirmDelete(
    BuildContext context,
    WidgetRef ref, {
    required FiraUserProfile profile,
    required FiraUserProfile active,
    required List<FiraUserProfile> profiles,
  }) async {
    if (profile.isOwner) return;
    final authorized = await _ensureParentAuthorized(
      context,
      ref,
      active,
      profiles,
      targetProfile: profile,
    );
    if (!authorized || !context.mounted) return;

    final locale = Localizations.localeOf(context);
    final colors = context.firaColors;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        key: const Key('profile_delete_confirm_dialog'),
        title: Text(
          _familyLocaleText(
            locale,
            en: 'Delete Profile "${profile.name}"?',
            zhHans: '删除档案「${profile.name}」？',
            zhHant: '刪除檔案「${profile.name}」？',
            ja: 'プロフィール「${profile.name}」を削除しますか？',
          ),
        ),
        content: Text(
          _familyLocaleText(
            locale,
            en: 'This permanently removes this profile and its separate watch progress.',
            zhHans: '此操作将永久删除该成员档案及其独立观影进度。',
            zhHant: '此操作將永久刪除該成員檔案及其獨立觀影進度。',
            ja: 'このプロフィールと個別の視聴履歴が完全に削除されます。',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text(
              _familyLocaleText(
                locale,
                en: 'Cancel',
                zhHans: '取消',
                zhHant: '取消',
                ja: 'キャンセル',
              ),
            ),
          ),
          FilledButton(
            key: const Key('profile_delete_confirm_btn'),
            style: FilledButton.styleFrom(backgroundColor: colors.danger),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(
              _familyLocaleText(
                locale,
                en: 'Delete',
                zhHans: '删除',
                zhHant: '刪除',
                ja: '削除',
              ),
            ),
          ),
        ],
      ),
    );
    if (confirmed != true || !context.mounted) return;
    try {
      await ref.read(firaCoreProvider).deleteProfile(profile.id);
      ref.read(libraryRefreshTickProvider.notifier).bump();
      ref.invalidate(familyProfilesProvider);
      ref.invalidate(activeFamilyProfileProvider);
      if (context.mounted) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          SnackBar(
            content: Text(
              _familyLocaleText(
                locale,
                en: 'Deleted profile "${profile.name}"',
                zhHans: '已删除档案「${profile.name}」',
                zhHant: '已刪除檔案「${profile.name}」',
                ja: 'プロフィール「${profile.name}」を削除しました',
              ),
            ),
          ),
        );
      }
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.maybeOf(
          context,
        )?.showSnackBar(SnackBar(content: Text('$e')));
      }
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final locale = Localizations.localeOf(context);
    final colors = context.firaColors;
    final profilesAsync = ref.watch(familyProfilesProvider);
    final activeAsync = ref.watch(activeFamilyProfileProvider);
    final profiles =
        profilesAsync.value ?? const <FiraUserProfile>[FiraUserProfile.defaultOwner];
    final active = activeAsync.value ?? FiraUserProfile.defaultOwner;

    return SettingsCardSurface(
      key: const Key('family_profiles_settings_card'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SettingsCardHeader(
            icon: Icons.family_restroom_rounded,
            tint: colors.accent,
            title: _familyLocaleText(
              locale,
              en: 'Family Profiles & Parental Controls',
              zhHans: '家庭档案与家长控制',
              zhHant: '家庭檔案與家長控制',
              ja: 'ファミリープロフィールとペアレンタル管理',
            ),
            subtitle: _familyLocaleText(
              locale,
              en: 'Separate watch progress, Kids Mode filtering, content rating ceilings, and PIN locks.',
              zhHans: '支持多成员独立观影进度、儿童模式、最高内容分级与 4 位 PIN 访问锁。',
              zhHant: '支援多成員獨立觀影進度、兒童模式、最高內容分級與 4 位 PIN 存取鎖。',
              ja: 'メンバー別の視聴進捗、キッズモード、年齢制限、PIN ロックを設定できます。',
            ),
            trailing: FilledButton.tonalIcon(
              key: const Key('settings_add_profile_btn'),
              onPressed: () => _openEditor(
                context,
                ref,
                active: active,
                profiles: profiles,
              ),
              icon: const Icon(Icons.person_add_alt_1_rounded, size: 17),
              label: Text(
                _familyLocaleText(
                  locale,
                  en: 'Add Profile',
                  zhHans: '新建档案',
                  zhHant: '新增檔案',
                  ja: 'プロフィール追加',
                ),
              ),
            ),
          ),
          const SizedBox(height: FiraSpacing.md),
          SettingsGroupContainer(
            children: [
              for (final p in profiles)
                Padding(
                  key: Key('settings_profile_row_${p.id}'),
                  padding: const EdgeInsets.symmetric(
                    horizontal: FiraSpacing.md,
                    vertical: FiraSpacing.sm + 2,
                  ),
                  child: Row(
                    children: [
                      ProfileAvatarBadge(profile: p, size: 38),
                      const SizedBox(width: FiraSpacing.md),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Wrap(
                              spacing: FiraSpacing.xs,
                              runSpacing: 4,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                Text(
                                  p.name,
                                  style: Theme.of(context).textTheme.titleSmall
                                      ?.copyWith(fontWeight: FontWeight.w700),
                                ),
                                if (p.id == active.id)
                                  FiraMetaTag(
                                    label: _familyLocaleText(
                                      locale,
                                      en: 'Active',
                                      zhHans: '当前',
                                      zhHant: '目前',
                                      ja: '使用中',
                                    ),
                                    tone: FiraMetaTagTone.accent,
                                  ),
                                if (p.isKids)
                                  FiraMetaTag(
                                    label: _familyLocaleText(
                                      locale,
                                      en: 'Kids',
                                      zhHans: '儿童模式',
                                      zhHant: '兒童模式',
                                      ja: 'キッズ',
                                    ),
                                    tone: FiraMetaTagTone.success,
                                  ),
                                if (p.maxRating != null)
                                  FiraMetaTag(label: '≤ ${p.maxRating}'),
                                if (p.hasPin)
                                  FiraMetaTag(
                                    label: _familyLocaleText(
                                      locale,
                                      en: 'PIN',
                                      zhHans: 'PIN 锁',
                                      zhHant: 'PIN 鎖',
                                      ja: 'PIN',
                                    ),
                                  ),
                              ],
                            ),
                          ],
                        ),
                      ),
                      if (p.id != active.id)
                        TextButton(
                          key: Key('settings_profile_switch_${p.id}'),
                          onPressed: () => switchFamilyProfileWithPinGate(
                            context: context,
                            ref: ref,
                            current: active,
                            target: p,
                            allProfiles: profiles,
                          ),
                          child: Text(
                            _familyLocaleText(
                              locale,
                              en: 'Switch',
                              zhHans: '切换',
                              zhHant: '切換',
                              ja: '切替',
                            ),
                          ),
                        ),
                      if (!p.isOwner && active.isOwner)
                        IconButton(
                          key: Key('settings_profile_acl_${p.id}'),
                          tooltip: _familyLocaleText(
                            locale,
                            en: 'Source Access Control',
                            zhHans: '媒体源访问权限',
                            zhHant: '媒體來源存取權限',
                            ja: 'ソースアクセス制御',
                          ),
                          onPressed: () async {
                            final ok = await _ensureParentAuthorized(
                              context,
                              ref,
                              active,
                              profiles,
                              targetProfile: p,
                            );
                            if (!ok || !context.mounted) return;
                            await showProfileBlockedSourcesDialog(
                              context,
                              profile: p,
                            );
                          },
                          icon: const Icon(Icons.folder_off_outlined, size: 18),
                        ),
                      IconButton(
                        key: Key('settings_profile_edit_${p.id}'),
                        tooltip: _familyLocaleText(
                          locale,
                          en: 'Edit Profile',
                          zhHans: '编辑档案',
                          zhHant: '編輯檔案',
                          ja: '編集',
                        ),
                        onPressed: () => _openEditor(
                          context,
                          ref,
                          existing: p,
                          active: active,
                          profiles: profiles,
                        ),
                        icon: const Icon(Icons.edit_outlined, size: 18),
                      ),
                      if (!p.isOwner)
                        IconButton(
                          key: Key('settings_profile_delete_${p.id}'),
                          tooltip: _familyLocaleText(
                            locale,
                            en: 'Delete Profile',
                            zhHans: '删除档案',
                            zhHant: '刪除檔案',
                            ja: '削除',
                          ),
                          onPressed: () => _confirmDelete(
                            context,
                            ref,
                            profile: p,
                            active: active,
                            profiles: profiles,
                          ),
                          icon: Icon(
                            Icons.delete_outline_rounded,
                            size: 18,
                            color: colors.danger,
                          ),
                        ),
                    ],
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class _ProfileEditorDialog extends ConsumerStatefulWidget {
  const _ProfileEditorDialog({this.existing});

  final FiraUserProfile? existing;

  @override
  ConsumerState<_ProfileEditorDialog> createState() =>
      _ProfileEditorDialogState();
}

class _ProfileEditorDialogState extends ConsumerState<_ProfileEditorDialog> {
  late final TextEditingController _nameCtrl;
  late final TextEditingController _pinCtrl;
  late String _avatarColor;
  late bool _isKids;
  String? _maxRating;
  bool _clearPin = false;
  bool _saving = false;
  String? _errorText;

  bool get _isEdit => widget.existing != null;

  @override
  void initState() {
    super.initState();
    final existing = widget.existing;
    _nameCtrl = TextEditingController(text: existing?.name ?? '');
    _pinCtrl = TextEditingController();
    _avatarColor = existing?.avatarColor ?? kProfileAvatarPalette.first;
    _isKids = existing?.isKids ?? false;
    _maxRating = existing?.maxRating;
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _pinCtrl.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final locale = Localizations.localeOf(context);
    final name = _nameCtrl.text.trim();
    if (name.isEmpty) {
      setState(() {
        _errorText = _familyLocaleText(
          locale,
          en: 'Profile name is required',
          zhHans: '请输入档案名称',
          zhHant: '請輸入檔案名稱',
          ja: 'プロフィール名を入力してください',
        );
      });
      return;
    }
    final pinRaw = _pinCtrl.text.trim();
    if (!_clearPin && pinRaw.isNotEmpty && (pinRaw.length < 4 || pinRaw.length > 32)) {
      setState(() {
        _errorText = _familyLocaleText(
          locale,
          en: 'PIN must be at least 4 digits',
          zhHans: 'PIN 码至少需要 4 位数字',
          zhHant: 'PIN 碼至少需要 4 位數字',
          ja: 'PIN は4桁以上の数字で入力してください',
        );
      });
      return;
    }

    setState(() {
      _saving = true;
      _errorText = null;
    });
    try {
      final core = ref.read(firaCoreProvider);
      if (_isEdit) {
        final existing = widget.existing!;
        await core.updateProfile(
          profileId: existing.id,
          name: name,
          avatarColor: _avatarColor,
          isKids: existing.isOwner ? false : _isKids,
          maxRating: _maxRating,
          clearMaxRating: _maxRating == null,
          pin: (!_clearPin && pinRaw.isNotEmpty) ? pinRaw : null,
          clearPin: _clearPin,
        );
      } else {
        await core.createProfile(
          name: name,
          avatarColor: _avatarColor,
          isKids: _isKids,
          maxRating: _maxRating,
          pin: pinRaw.isNotEmpty ? pinRaw : null,
        );
      }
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
    final hasExistingPin = widget.existing?.hasPin ?? false;

    return AlertDialog(
      key: const Key('profile_editor_dialog'),
      title: Text(
        _isEdit
            ? _familyLocaleText(
                locale,
                en: 'Edit Profile',
                zhHans: '编辑家庭档案',
                zhHant: '編輯家庭檔案',
                ja: 'プロフィールを編集',
              )
            : _familyLocaleText(
                locale,
                en: 'Create Family Profile',
                zhHans: '新建家庭档案',
                zhHant: '新增家庭檔案',
                ja: 'ファミリープロフィール作成',
              ),
      ),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(
                key: const Key('profile_editor_name_field'),
                controller: _nameCtrl,
                enabled: !_saving,
                maxLength: 64,
                decoration: InputDecoration(
                  labelText: _familyLocaleText(
                    locale,
                    en: 'Profile Name',
                    zhHans: '档案名称',
                    zhHant: '檔案名稱',
                    ja: 'プロフィール名',
                  ),
                  hintText: _familyLocaleText(
                    locale,
                    en: 'e.g. Kids, Alex, Living Room',
                    zhHans: '例如：儿童、客厅、小明',
                    zhHant: '例如：兒童、客廳、小明',
                    ja: '例：キッズ、リビング',
                  ),
                  counterText: '',
                ),
              ),
              const SizedBox(height: FiraSpacing.md),
              Text(
                _familyLocaleText(
                  locale,
                  en: 'Avatar Color',
                  zhHans: '头像颜色',
                  zhHant: '頭像顏色',
                  ja: 'アバターカラー',
                ),
                style: Theme.of(context).textTheme.labelMedium?.copyWith(
                  color: colors.onSurfaceVariant,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: FiraSpacing.xs),
              Wrap(
                spacing: FiraSpacing.sm,
                runSpacing: FiraSpacing.sm,
                children: [
                  for (final hex in kProfileAvatarPalette)
                    InkWell(
                      key: Key('profile_color_$hex'),
                      borderRadius: BorderRadius.circular(FiraRadius.pill),
                      onTap: _saving
                          ? null
                          : () => setState(() => _avatarColor = hex),
                      child: Container(
                        width: 30,
                        height: 30,
                        decoration: BoxDecoration(
                          color: parseProfileAvatarColor(hex),
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: _avatarColor.toUpperCase() == hex
                                ? Colors.white
                                : Colors.transparent,
                            width: 2.5,
                          ),
                        ),
                        child: _avatarColor.toUpperCase() == hex
                            ? const Icon(
                                Icons.check_rounded,
                                size: 16,
                                color: Colors.white,
                              )
                            : null,
                      ),
                    ),
                ],
              ),
              if (!(widget.existing?.isOwner ?? false)) ...[
                const SizedBox(height: FiraSpacing.md),
                SwitchListTile(
                  key: const Key('profile_editor_kids_switch'),
                  contentPadding: EdgeInsets.zero,
                  title: Text(
                    _familyLocaleText(
                      locale,
                      en: 'Kids Mode',
                      zhHans: '儿童模式',
                      zhHant: '兒童模式',
                      ja: 'キッズモード',
                    ),
                  ),
                  subtitle: Text(
                    _familyLocaleText(
                      locale,
                      en: 'Restricts mature genres and enforces PG or stricter ratings.',
                      zhHans: '过滤成人及恐怖/惊悚类内容，默认限制为 PG 及以下分级。',
                      zhHant: '過濾成人及恐怖/驚悚類內容，預設限制為 PG 及以下分級。',
                      ja: '成人・ホラー系ジャンルを非表示にし、PG 以下に制限します。',
                    ),
                  ),
                  value: _isKids,
                  onChanged: _saving
                      ? null
                      : (v) => setState(() {
                          _isKids = v;
                          if (v && _maxRating == null) {
                            _maxRating = 'PG';
                          }
                        }),
                ),
              ],
              const SizedBox(height: FiraSpacing.sm),
              DropdownButtonFormField<String?>(
                key: const Key('profile_editor_rating_dropdown'),
                initialValue: _maxRating,
                decoration: InputDecoration(
                  labelText: _familyLocaleText(
                    locale,
                    en: 'Max Content Rating',
                    zhHans: '最高允许内容分级',
                    zhHant: '最高允許內容分級',
                    ja: '最大視聴可能レーティング',
                  ),
                  isDense: true,
                ),
                items: [
                  DropdownMenuItem<String?>(
                    value: null,
                    child: Text(
                      _familyLocaleText(
                        locale,
                        en: 'Unlimited',
                        zhHans: '不限分级',
                        zhHant: '不限分級',
                        ja: '制限なし',
                      ),
                    ),
                  ),
                  for (final r in kProfileContentRatings)
                    DropdownMenuItem<String?>(value: r, child: Text(r)),
                ],
                onChanged: _saving
                    ? null
                    : (v) => setState(() => _maxRating = v),
              ),
              const SizedBox(height: FiraSpacing.md),
              if (hasExistingPin)
                SwitchListTile(
                  key: const Key('profile_editor_clear_pin_switch'),
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  title: Text(
                    _familyLocaleText(
                      locale,
                      en: 'Remove Existing PIN Lock',
                      zhHans: '移除当前 PIN 锁',
                      zhHant: '移除目前 PIN 鎖',
                      ja: '設定済みの PIN ロックを解除',
                    ),
                  ),
                  value: _clearPin,
                  onChanged: _saving
                      ? null
                      : (v) => setState(() {
                          _clearPin = v;
                          if (v) _pinCtrl.clear();
                        }),
                ),
              if (!_clearPin)
                TextField(
                  key: const Key('profile_editor_pin_field'),
                  controller: _pinCtrl,
                  enabled: !_saving,
                  obscureText: true,
                  keyboardType: TextInputType.number,
                  inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                  decoration: InputDecoration(
                    labelText: hasExistingPin
                        ? _familyLocaleText(
                            locale,
                            en: 'New 4-Digit PIN (leave blank to keep)',
                            zhHans: '新 4 位 PIN 码（留空则保持不变）',
                            zhHant: '新 4 位 PIN 碼（留空則保持不變）',
                            ja: '新しい4桁 PIN（空欄で維持）',
                          )
                        : _familyLocaleText(
                            locale,
                            en: '4-Digit PIN Lock (Optional)',
                            zhHans: '4 位 PIN 锁（可选）',
                            zhHant: '4 位 PIN 鎖（可選）',
                            ja: '4桁 PIN ロック（任意）',
                          ),
                    hintText: '••••',
                    isDense: true,
                  ),
                ),
              if (_errorText != null) ...[
                const SizedBox(height: FiraSpacing.sm),
                Text(
                  _errorText!,
                  key: const Key('profile_editor_error'),
                  style: Theme.of(
                    context,
                  ).textTheme.bodySmall?.copyWith(color: colors.danger),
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
            _familyLocaleText(
              locale,
              en: 'Cancel',
              zhHans: '取消',
              zhHant: '取消',
              ja: 'キャンセル',
            ),
          ),
        ),
        FilledButton(
          key: const Key('profile_editor_save_btn'),
          onPressed: _saving ? null : _save,
          child: _saving
              ? const SizedBox.square(
                  dimension: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : Text(
                  _familyLocaleText(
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

String _familyLocaleText(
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
