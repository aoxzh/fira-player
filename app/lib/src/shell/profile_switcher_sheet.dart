// Family Profiles & Parental Controls Switcher UI (Infuse P0 #3 / NOD-05).
//
// Provides:
// - [ActiveProfilePill]: TV-DPAD-focusable active profile avatar/pill for Shell;
// - [resolvePinGateProfile]: parental PIN gate resolution when entering a
//   PIN-locked profile or exiting a Kids Mode profile;
// - [showProfilePinPromptDialog]: touch + TV-DPAD 0-9 keypad PIN verification;
// - [showProfileSwitcherSheet]: adaptive modal profile switcher.

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../bridge/fira_core_service.dart';
import '../bridge/fira_custom_library_bridge_ext.dart';
import '../bridge/fira_library_bridge_ext.dart';
import '../features/library/library_state.dart';
import '../layout/tv_focus.dart';
import '../theme/theme.dart';
import '../widgets/fira_adaptive_sheet.dart';
export 'profile_blocked_sources_dialog.dart';

/// Parses `#RRGGBB` avatar hex strings safely, falling back to Fira Flame Orange.
Color parseProfileAvatarColor(String hex) {
  final cleaned = hex.trim().replaceFirst('#', '');
  if (cleaned.length == 6) {
    final value = int.tryParse(cleaned, radix: 16);
    if (value != null) {
      return Color(0xFF000000 | value);
    }
  }
  return FiraPalette.darkAccent;
}

/// Determines which profile's PIN (if any) must be verified before switching
/// from [current] to [target].
///
/// Rules:
/// 1. Switching to the same profile requires no PIN.
/// 2. Entering a PIN-locked target profile requires verifying [target]'s PIN.
/// 3. Leaving a Kids Mode profile into a non-Kids profile requires verifying
///    [current]'s PIN if set, or the `"owner"` profile's PIN if set.
FiraUserProfile? resolvePinGateProfile({
  required FiraUserProfile current,
  required FiraUserProfile target,
  required List<FiraUserProfile> allProfiles,
}) {
  if (current.id == target.id) return null;
  if (target.hasPin) return target;
  if (current.isKids && !target.isKids) {
    if (current.hasPin) return current;
    for (final p in allProfiles) {
      if (p.isOwner && p.hasPin) return p;
    }
  }
  return null;
}

/// Circular profile monogram avatar with optional Kids or PIN lock micro-badge.
class ProfileAvatarBadge extends StatelessWidget {
  const ProfileAvatarBadge({
    super.key,
    required this.profile,
    this.size = 34,
    this.showStatusIcon = true,
  });

  final FiraUserProfile profile;
  final double size;
  final bool showStatusIcon;

  @override
  Widget build(BuildContext context) {
    final bg = parseProfileAvatarColor(profile.avatarColor);
    final fg = ThemeData.estimateBrightnessForColor(bg) == Brightness.dark
        ? Colors.white
        : Colors.black;
    final badgeSize = (size * 0.42).clamp(12.0, 18.0);

    return SizedBox(
      width: size,
      height: size,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Container(
            width: size,
            height: size,
            decoration: BoxDecoration(
              color: bg,
              shape: BoxShape.circle,
              border: Border.all(
                color: Colors.white.withValues(alpha: 0.22),
                width: 1,
              ),
            ),
            alignment: Alignment.center,
            child: Text(
              profile.initials,
              style: TextStyle(
                color: fg,
                fontWeight: FontWeight.w800,
                fontSize: (size * 0.42).clamp(11.0, 20.0),
                letterSpacing: -0.3,
              ),
            ),
          ),
          if (showStatusIcon && (profile.isKids || profile.hasPin))
            Positioned(
              right: -2,
              bottom: -2,
              child: Container(
                width: badgeSize,
                height: badgeSize,
                decoration: BoxDecoration(
                  color: profile.isKids
                      ? context.firaColors.success
                      : context.firaColors.surfaceElevated,
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: context.firaColors.surfaceElevated,
                    width: 1.5,
                  ),
                ),
                alignment: Alignment.center,
                child: Icon(
                  profile.isKids
                      ? Icons.child_care_rounded
                      : Icons.lock_rounded,
                  size: badgeSize * 0.65,
                  color: profile.isKids
                      ? Colors.white
                      : context.firaColors.onSurface,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Active profile avatar/pill displayed in the Shell (Desktop sidebar, Medium
/// rail, Mobile overlay, and TV 10-foot nav rail).
class ActiveProfilePill extends StatelessWidget {
  const ActiveProfilePill({
    super.key,
    required this.profile,
    required this.onTap,
    this.compact = false,
    this.overBackdrop = false,
  });

  final FiraUserProfile profile;
  final VoidCallback onTap;
  final bool compact;
  final bool overBackdrop;

  @override
  Widget build(BuildContext context) {
    final locale = Localizations.localeOf(context);
    final colors = context.firaColors;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final isTv = context.uiProfile.isTv;
    final tooltip = _profileLocaleText(
      locale,
      en: 'Switch profile (${profile.name})',
      zhHans: '切换家庭档案（${profile.name}）',
      zhHant: '切換家庭檔案（${profile.name}）',
      ja: 'プロフィール切替（${profile.name}）',
    );

    return LayoutBuilder(
      builder: (context, constraints) {
        final effectiveCompact = compact || constraints.maxWidth < 110;
        final compactInteractive = Tooltip(
          message: tooltip,
          child: Material(
            type: MaterialType.transparency,
            child: InkWell(
              key: const Key('active_profile_pill'),
              borderRadius: BorderRadius.circular(FiraRadius.pill),
              onTap: onTap,
              child: Padding(
                padding: EdgeInsets.all(overBackdrop ? 6 : 4),
                child: ProfileAvatarBadge(
                  profile: profile,
                  size: isTv ? 36 : 32,
                ),
              ),
            ),
          ),
        );
        final inner = effectiveCompact
            ? (overBackdrop
                  ? FiraGlassSurface(
                      tier: FiraGlassTier.pill,
                      enableDesktopBlur: true,
                      showShadow: true,
                      tintColor: isDark
                          ? FiraPalette.darkBackground
                          : colors.surfaceElevated,
                      opacity: isDark ? 0.62 : 0.88,
                      borderRadius: BorderRadius.circular(FiraRadius.pill),
                      child: compactInteractive,
                    )
                  : compactInteractive)
            : Tooltip(
                message: tooltip,
                child: Material(
                  type: MaterialType.transparency,
                  child: InkWell(
                    key: const Key('active_profile_pill'),
                    borderRadius: BorderRadius.circular(FiraRadius.control),
                    onTap: onTap,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: FiraSpacing.sm + 2,
                        vertical: FiraSpacing.xs + 3,
                      ),
                      decoration: BoxDecoration(
                        color: colors.surfaceVariant.withValues(alpha: 0.55),
                        borderRadius: BorderRadius.circular(FiraRadius.control),
                        border: Border.all(
                          color: profile.isKids
                              ? colors.success.withValues(alpha: 0.45)
                              : colors.hairlineBorder,
                        ),
                      ),
                      child: Row(
                        children: [
                          ProfileAvatarBadge(profile: profile, size: 28),
                          const SizedBox(width: FiraSpacing.sm),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  profile.name,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: Theme.of(context).textTheme.labelMedium
                                      ?.copyWith(fontWeight: FontWeight.w700),
                                ),
                                if (profile.isKids || profile.maxRating != null)
                                  Text(
                                    [
                                      if (profile.isKids)
                                        _profileLocaleText(
                                          locale,
                                          en: 'Kids',
                                          zhHans: '儿童模式',
                                          zhHant: '兒童模式',
                                          ja: 'キッズ',
                                        ),
                                      if (profile.maxRating != null)
                                        '≤ ${profile.maxRating}',
                                    ].join(' · '),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: Theme.of(context).textTheme.labelSmall
                                        ?.copyWith(
                                          fontSize: 10.5,
                                          color: profile.isKids
                                              ? colors.success
                                              : colors.onSurfaceVariant,
                                        ),
                                  ),
                              ],
                            ),
                          ),
                          Icon(
                            Icons.swap_horiz_rounded,
                            size: 16,
                            color: colors.onSurfaceVariant,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              );

        if (isTv) {
          return TvFocusableCard(
            borderRadius: FiraRadius.pill,
            focusedScale: 1.08,
            onActivate: onTap,
            semanticLabel: tooltip,
            child: inner,
          );
        }
        return inner;
      },
    );
  }
}

/// TV-DPAD & touch-friendly PIN prompt dialog used when entering a PIN-locked
/// profile or exiting Kids Mode.
Future<bool> showProfilePinPromptDialog(
  BuildContext context, {
  required FiraUserProfile profileToVerify,
  required String reasonLabel,
  required Future<bool> Function(String pin) onVerify,
}) async {
  final ok = await showDialog<bool>(
    context: context,
    builder: (_) => _ProfilePinPromptDialog(
      profileToVerify: profileToVerify,
      reasonLabel: reasonLabel,
      onVerify: onVerify,
    ),
  );
  return ok == true;
}

class _ProfilePinPromptDialog extends StatefulWidget {
  const _ProfilePinPromptDialog({
    required this.profileToVerify,
    required this.reasonLabel,
    required this.onVerify,
  });

  final FiraUserProfile profileToVerify;
  final String reasonLabel;
  final Future<bool> Function(String pin) onVerify;

  @override
  State<_ProfilePinPromptDialog> createState() =>
      _ProfilePinPromptDialogState();
}

class _ProfilePinPromptDialogState extends State<_ProfilePinPromptDialog> {
  final TextEditingController _pinCtrl = TextEditingController();
  bool _verifying = false;
  String? _errorText;

  @override
  void dispose() {
    _pinCtrl.dispose();
    super.dispose();
  }

  void _appendDigit(String digit) {
    if (_verifying || _pinCtrl.text.length >= 16) return;
    setState(() {
      _pinCtrl.text = '${_pinCtrl.text}$digit';
      _errorText = null;
    });
  }

  void _backspace() {
    if (_verifying || _pinCtrl.text.isEmpty) return;
    setState(() {
      _pinCtrl.text = _pinCtrl.text.substring(0, _pinCtrl.text.length - 1);
      _errorText = null;
    });
  }

  Future<void> _submit() async {
    final locale = Localizations.localeOf(context);
    final pin = _pinCtrl.text.trim();
    if (pin.length < 4) {
      setState(() {
        _errorText = _profileLocaleText(
          locale,
          en: 'Enter at least 4 digits',
          zhHans: '请输入至少 4 位 PIN 码',
          zhHant: '請輸入至少 4 位 PIN 碼',
          ja: '4桁以上の PIN を入力してください',
        );
      });
      return;
    }
    setState(() {
      _verifying = true;
      _errorText = null;
    });
    try {
      final valid = await widget.onVerify(pin);
      if (!mounted) return;
      if (valid) {
        Navigator.of(context).pop(true);
      } else {
        setState(() {
          _verifying = false;
          _pinCtrl.clear();
          _errorText = _profileLocaleText(
            locale,
            en: 'Incorrect PIN. Try again.',
            zhHans: 'PIN 码错误，请重试。',
            zhHant: 'PIN 碼錯誤，請重試。',
            ja: 'PIN が正しくありません。',
          );
        });
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _verifying = false;
        _errorText = '$e';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final locale = Localizations.localeOf(context);
    final colors = context.firaColors;

    Widget buildKey(String label, VoidCallback onPressed, {Key? key}) {
      return Expanded(
        child: Padding(
          padding: const EdgeInsets.all(3),
          child: SizedBox(
            height: 44,
            child: OutlinedButton(
              key: key,
              onPressed: _verifying ? null : onPressed,
              style: OutlinedButton.styleFrom(
                padding: EdgeInsets.zero,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(FiraRadius.control),
                ),
              ),
              child: Text(
                label,
                style: Theme.of(
                  context,
                ).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
              ),
            ),
          ),
        ),
      );
    }

    return AlertDialog(
      key: const Key('profile_pin_dialog'),
      title: Row(
        children: [
          ProfileAvatarBadge(profile: widget.profileToVerify, size: 32),
          const SizedBox(width: FiraSpacing.sm),
          Expanded(
            child: Text(
              _profileLocaleText(
                locale,
                en: 'PIN Required',
                zhHans: '需要输入 PIN 码',
                zhHant: '需要輸入 PIN 碼',
                ja: 'PIN 入力が必要です',
              ),
            ),
          ),
        ],
      ),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 320),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              widget.reasonLabel,
              style: Theme.of(
                context,
              ).textTheme.bodySmall?.copyWith(color: colors.onSurfaceVariant),
            ),
            const SizedBox(height: FiraSpacing.md),
            TextField(
              key: const Key('profile_pin_input'),
              controller: _pinCtrl,
              enabled: !_verifying,
              obscureText: true,
              keyboardType: TextInputType.number,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                letterSpacing: 6,
                fontWeight: FontWeight.w700,
              ),
              decoration: const InputDecoration(
                hintText: '••••',
                border: OutlineInputBorder(),
                isDense: true,
              ),
              onSubmitted: (_) => _submit(),
            ),
            if (_errorText != null) ...[
              const SizedBox(height: FiraSpacing.xs),
              Text(
                _errorText!,
                key: const Key('profile_pin_error'),
                textAlign: TextAlign.center,
                style: Theme.of(
                  context,
                ).textTheme.bodySmall?.copyWith(color: colors.danger),
              ),
            ],
            const SizedBox(height: FiraSpacing.md),
            // On-screen 0-9 keypad for TV D-Pad & touch convenience
            for (final row in const [
              ['1', '2', '3'],
              ['4', '5', '6'],
              ['7', '8', '9'],
            ])
              Row(
                children: [
                  for (final d in row)
                    buildKey(d, () => _appendDigit(d), key: Key('pin_pad_$d')),
                ],
              ),
            Row(
              children: [
                buildKey(
                  'C',
                  () => setState(() {
                    _pinCtrl.clear();
                    _errorText = null;
                  }),
                  key: const Key('pin_pad_clear'),
                ),
                buildKey(
                  '0',
                  () => _appendDigit('0'),
                  key: const Key('pin_pad_0'),
                ),
                buildKey('⌫', _backspace, key: const Key('pin_pad_backspace')),
              ],
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          key: const Key('profile_pin_cancel_btn'),
          onPressed: _verifying ? null : () => Navigator.of(context).pop(false),
          child: Text(
            _profileLocaleText(
              locale,
              en: 'Cancel',
              zhHans: '取消',
              zhHant: '取消',
              ja: 'キャンセル',
            ),
          ),
        ),
        FilledButton(
          key: const Key('profile_pin_submit_btn'),
          onPressed: _verifying ? null : _submit,
          child: _verifying
              ? const SizedBox.square(
                  dimension: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : Text(
                  _profileLocaleText(
                    locale,
                    en: 'Unlock',
                    zhHans: '验证并切换',
                    zhHant: '驗證並切換',
                    ja: '解除して切替',
                  ),
                ),
        ),
      ],
    );
  }
}

/// Attempts to switch the active family profile from [current] to [target],
/// prompting for PIN verification whenever [resolvePinGateProfile] requires it.
///
/// Returns `true` when the active profile was switched successfully.
Future<bool> switchFamilyProfileWithPinGate({
  required BuildContext context,
  required WidgetRef ref,
  required FiraUserProfile current,
  required FiraUserProfile target,
  required List<FiraUserProfile> allProfiles,
}) async {
  if (current.id == target.id) return false;
  final locale = Localizations.localeOf(context);
  final core = ref.read(firaCoreProvider);
  final pinGate = resolvePinGateProfile(
    current: current,
    target: target,
    allProfiles: allProfiles,
  );
  if (pinGate != null) {
    final reason = current.isKids && !target.isKids
        ? _profileLocaleText(
            locale,
            en: 'Enter PIN for "${pinGate.name}" to exit Kids Mode and switch to "${target.name}".',
            zhHans: '输入「${pinGate.name}」的 PIN 码以退出儿童模式并切换至「${target.name}」。',
            zhHant: '輸入「${pinGate.name}」的 PIN 碼以退出兒童模式並切換至「${target.name}」。',
            ja: 'キッズモードを終了して「${target.name}」へ切り替えるには「${pinGate.name}」の PIN を入力してください。',
          )
        : _profileLocaleText(
            locale,
            en: 'Enter PIN to switch to "${target.name}".',
            zhHans: '输入 PIN 码以切换至「${target.name}」。',
            zhHant: '輸入 PIN 碼以切換至「${target.name}」。',
            ja: '「${target.name}」に切り替えるには PIN を入力してください。',
          );
    final verified = await showProfilePinPromptDialog(
      context,
      profileToVerify: pinGate,
      reasonLabel: reason,
      onVerify: (pin) => core.verifyProfilePin(pinGate.id, pin),
    );
    if (!verified || !context.mounted) return false;
  }

  await core.setActiveProfile(target.id);
  ref.read(activeCustomLibraryIdProvider.notifier).setActive(null);
  // Invalidate profile providers BEFORE bumping libraryRefreshTick so all
  // profile-scoped views (Home, Library, Next Up, Genres, Collections, Stats)
  // re-query against the newly selected profile instead of the cached old one.
  ref.invalidate(activeFamilyProfileProvider);
  ref.invalidate(familyProfilesProvider);
  ref.invalidate(customLibrariesProvider);
  invalidateAllLibraryProviders(ref);
  if (context.mounted) {
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(
        content: Text(
          _profileLocaleText(
            locale,
            en: 'Switched to ${target.name}',
            zhHans: '已切换至档案「${target.name}」',
            zhHant: '已切換至檔案「${target.name}」',
            ja: 'プロフィール「${target.name}」に切り替えました',
          ),
        ),
      ),
    );
  }
  return true;
}

/// Opens the TV-DPAD-friendly Family Profile Switcher modal sheet.
///
/// Safe to invoke after a dialog (such as Command Palette) has popped because
/// the modal sheet body uses its own [ConsumerWidget] [WidgetRef].
Future<void> showProfileSwitcherSheet(
  BuildContext context,
  WidgetRef? ref, {
  VoidCallback? onManageProfiles,
}) async {
  final locale = Localizations.localeOf(context);
  await showFiraAdaptiveSheet<void>(
    context: context,
    title: _profileLocaleText(
      locale,
      en: 'Who is Watching?',
      zhHans: '选择观影成员',
      zhHant: '選擇觀影成員',
      ja: '誰が視聴しますか？',
    ),
    maxDialogWidth: 480,
    preferSideSheetOnWide: false,
    builder: (sheetCtx) => _ProfileSwitcherSheetBody(
      onManageProfiles: onManageProfiles,
    ),
  );
}

class _ProfileSwitcherSheetBody extends ConsumerWidget {
  const _ProfileSwitcherSheetBody({this.onManageProfiles});

  final VoidCallback? onManageProfiles;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final locale = Localizations.localeOf(context);
    final colors = context.firaColors;
    final profilesAsync = ref.watch(familyProfilesProvider);
    final activeAsync = ref.watch(activeFamilyProfileProvider);
    final profiles =
        profilesAsync.value ?? const <FiraUserProfile>[FiraUserProfile.defaultOwner];
    final active = activeAsync.value ?? FiraUserProfile.defaultOwner;

    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(
        FiraSpacing.lg,
        FiraSpacing.sm,
        FiraSpacing.lg,
        FiraSpacing.xl,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var i = 0; i < profiles.length; i++) ...[
            if (i > 0) const SizedBox(height: FiraSpacing.sm),
            Builder(
              builder: (_) {
                final profile = profiles[i];
                final isSelected = profile.id == active.id;
                return TvFocusableCard(
                  key: Key('profile_switcher_item_${profile.id}'),
                  autofocus: isSelected,
                  borderRadius: FiraRadius.card,
                  focusedScale: 1.02,
                  onActivate: () async {
                    if (isSelected) {
                      Navigator.of(context).pop();
                      return;
                    }
                    final switched = await switchFamilyProfileWithPinGate(
                      context: context,
                      ref: ref,
                      current: active,
                      target: profile,
                      allProfiles: profiles,
                    );
                    if (switched && context.mounted) {
                      Navigator.of(context).pop();
                    }
                  },
                  child: FiraSurfaceCard(
                    selected: isSelected,
                    padding: const EdgeInsets.symmetric(
                      horizontal: FiraSpacing.md,
                      vertical: FiraSpacing.sm + 4,
                    ),
                    child: Row(
                      children: [
                        ProfileAvatarBadge(profile: profile, size: 42),
                        const SizedBox(width: FiraSpacing.md),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Flexible(
                                    child: Text(
                                      profile.name,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: Theme.of(context)
                                          .textTheme
                                          .titleSmall
                                          ?.copyWith(
                                            fontWeight: FontWeight.w700,
                                          ),
                                    ),
                                  ),
                                  if (profile.isKids) ...[
                                    const SizedBox(width: FiraSpacing.xs),
                                    FiraMetaTag(
                                      label: _profileLocaleText(
                                        locale,
                                        en: 'KIDS',
                                        zhHans: '儿童',
                                        zhHant: '兒童',
                                        ja: 'キッズ',
                                      ),
                                      tone: FiraMetaTagTone.success,
                                    ),
                                  ],
                                  if (profile.maxRating != null) ...[
                                    const SizedBox(width: FiraSpacing.xs),
                                    FiraMetaTag(label: '≤ ${profile.maxRating}'),
                                  ],
                                ],
                              ),
                              const SizedBox(height: 2),
                              Text(
                                profile.hasPin
                                    ? _profileLocaleText(
                                        locale,
                                        en: 'PIN protected',
                                        zhHans: '已启用 PIN 保护',
                                        zhHant: '已啟用 PIN 保護',
                                        ja: 'PIN 保護あり',
                                      )
                                    : (profile.isOwner
                                          ? _profileLocaleText(
                                              locale,
                                              en: 'Primary account',
                                              zhHans: '主档案',
                                              zhHant: '主檔案',
                                              ja: 'メインプロフィール',
                                            )
                                          : _profileLocaleText(
                                              locale,
                                              en: 'Family member',
                                              zhHans: '家庭成员',
                                              zhHant: '家庭成員',
                                              ja: '家族メンバー',
                                            )),
                                style: Theme.of(context).textTheme.bodySmall
                                    ?.copyWith(color: colors.onSurfaceVariant),
                              ),
                            ],
                          ),
                        ),
                        if (isSelected)
                          Icon(
                            Icons.check_circle_rounded,
                            color: colors.accent,
                            size: 22,
                          )
                        else if (profile.hasPin ||
                            (active.isKids && !profile.isKids))
                          Icon(
                            Icons.lock_outline_rounded,
                            color: colors.onSurfaceVariant,
                            size: 19,
                          ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ],
          if (onManageProfiles != null) ...[
            const SizedBox(height: FiraSpacing.md),
            OutlinedButton.icon(
              key: const Key('profile_switcher_manage_btn'),
              onPressed: () {
                Navigator.of(context).pop();
                onManageProfiles!();
              },
              icon: const Icon(Icons.manage_accounts_rounded, size: 18),
              label: Text(
                _profileLocaleText(
                  locale,
                  en: 'Manage Family Profiles & Parental Controls',
                  zhHans: '管理家庭档案与家长控制',
                  zhHant: '管理家庭檔案與家長控制',
                  ja: 'ファミリープロフィールとペアレンタル管理',
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

String _profileLocaleText(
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
