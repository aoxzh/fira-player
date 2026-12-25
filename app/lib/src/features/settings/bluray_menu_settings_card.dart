// Settings card & pre-launch BD-J setup prompt for Full Blu-ray Disc Menu
// (HDMV & BD-J) support. Displays real-time libmpv/libbluray, libbluray-j2se JAR,
// and Java 8-21 JVM status, Region Code (A/B/C), UO restriction bypass, and
// 1-click official Eclipse Temurin JRE 21 + LGPL libbluray-j2se installation.

import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../theme/theme.dart';
import '../../widgets/tech_badge.dart';
import '../player/bluray_runtime.dart';

/// User choice returned by [showBlurayBdjSetupPrompt] when opening a BD-J disc
/// before a compatible Java 8-21 JVM or `libbluray-j2se` JAR is installed.
enum BlurayBdjPromptOutcome {
  readyForMenu,
  continueAnyway,
  fallbackDirectPlay,
  cancelled,
}

/// Interactive pre-launch dialog shown when opening a BD-J Blu-ray disc whose
/// Java 8-21 JVM or `libbluray-j2se` JARs are not yet configured.
Future<BlurayBdjPromptOutcome> showBlurayBdjSetupPrompt(
  BuildContext context, {
  required BlurayRuntimeStatus status,
  required BlurayMenuSettings settings,
  required bool hasDirectFallback,
}) async {
  final res = await showDialog<BlurayBdjPromptOutcome>(
    context: context,
    barrierDismissible: false,
    builder: (ctx) => _BlurayBdjSetupDialog(
      initialStatus: status,
      settings: settings,
      hasDirectFallback: hasDirectFallback,
    ),
  );
  return res ?? BlurayBdjPromptOutcome.cancelled;
}

class _BlurayBdjSetupDialog extends StatefulWidget {
  const _BlurayBdjSetupDialog({
    required this.initialStatus,
    required this.settings,
    required this.hasDirectFallback,
  });

  final BlurayRuntimeStatus initialStatus;
  final BlurayMenuSettings settings;
  final bool hasDirectFallback;

  @override
  State<_BlurayBdjSetupDialog> createState() => _BlurayBdjSetupDialogState();
}

class _BlurayBdjSetupDialogState extends State<_BlurayBdjSetupDialog> {
  late BlurayRuntimeStatus _status;
  bool _installing = false;
  double _progress = 0;
  String _stageText = '';
  String? _errorText;

  @override
  void initState() {
    super.initState();
    _status = widget.initialStatus;
  }

  Future<void> _installNow(bool isZh) async {
    if (_installing) return;
    setState(() {
      _installing = true;
      _progress = 0.02;
      _stageText = isZh ? '正在准备安装 BD-J 环境…' : 'Preparing BD-J runtime setup…';
      _errorText = null;
    });
    try {
      final updated = await BlurayRuntimeManager.instance.installBdjRuntime(
        settings: widget.settings,
        isZh: isZh,
        onProgress: (p, label) {
          if (!mounted) return;
          setState(() {
            _progress = p;
            _stageText = label;
          });
        },
      );
      if (!mounted) return;
      setState(() {
        _status = updated;
        _installing = false;
      });
      if (updated.canPlayBdjMenu) {
        Navigator.of(context).pop(BlurayBdjPromptOutcome.readyForMenu);
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _installing = false;
        _errorText = '$e';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final isZh = Localizations.localeOf(context).languageCode.startsWith('zh');
    final colors = context.firaColors;
    final javaTooNew =
        _status.javaReadiness == BlurayJavaReadiness.incompatibleTooNew;
    final incompatibleVer = _status.incompatibleJava?.versionString ?? '24+';

    return AlertDialog(
      key: const Key('bluray_bdj_setup_dialog'),
      title: Row(
        children: [
          Icon(Icons.album_rounded, color: colors.cinemaCyan),
          const SizedBox(width: FiraSpacing.sm),
          Expanded(
            child: Text(
              isZh ? '启用蓝光 BD-J 完整导航菜单' : 'Enable Full BD-J Blu-ray Menu',
            ),
          ),
        ],
      ),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 480),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              javaTooNew
                  ? (isZh
                        ? '当前光盘使用 Java BD-J 交互菜单。检测到本机 Java $incompatibleVer，但 Java 24+ 移除了 SecurityManager (JEP 486) 导致 libbluray 无法加载 BD-J。'
                        : 'This disc uses Java BD-J menus. Java $incompatibleVer was found, but Java 24+ removed SecurityManager (JEP 486) which libbluray requires.')
                  : (isZh
                        ? '当前光盘使用 Java BD-J 交互菜单（含动态背景、选单、章节与花絮）。一键配置官方 Eclipse Temurin JRE 21 LTS 与 LGPL libbluray-j2se 后即可完整进入原盘菜单。'
                        : 'This disc uses Java BD-J interactive menus. Install the official Eclipse Temurin JRE 21 LTS + LGPL libbluray-j2se runtime in one click to boot the full disc menu.'),
              style: Theme.of(context).textTheme.bodyMedium,
            ),
            const SizedBox(height: FiraSpacing.md),
            _RuntimeStatusChipsRow(status: _status, isZh: isZh),
            if (_installing) ...[
              const SizedBox(height: FiraSpacing.md),
              LinearProgressIndicator(value: _progress.clamp(0.0, 1.0)),
              const SizedBox(height: FiraSpacing.xs),
              Text(
                _stageText,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: colors.onSurfaceVariant,
                ),
              ),
            ],
            if (_errorText != null) ...[
              const SizedBox(height: FiraSpacing.sm),
              Text(
                _errorText!,
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(
                  context,
                ).textTheme.bodySmall?.copyWith(color: colors.danger),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _installing
              ? null
              : () =>
                    Navigator.of(context).pop(BlurayBdjPromptOutcome.cancelled),
          child: Text(isZh ? '取消' : 'Cancel'),
        ),
        if (widget.hasDirectFallback)
          TextButton(
            key: const Key('bluray_bdj_prompt_direct_btn'),
            onPressed: _installing
                ? null
                : () => Navigator.of(
                    context,
                  ).pop(BlurayBdjPromptOutcome.fallbackDirectPlay),
            child: Text(isZh ? '跳过菜单直接播正片' : 'Skip Menu (Play Feature)'),
          ),
        OutlinedButton(
          key: const Key('bluray_bdj_prompt_try_anyway_btn'),
          onPressed: _installing
              ? null
              : () => Navigator.of(
                  context,
                ).pop(BlurayBdjPromptOutcome.continueAnyway),
          child: Text(isZh ? '仍尝试打开菜单' : 'Try Menu Anyway'),
        ),
        if (_status.supportsDesktopBdjInstall)
          FilledButton.icon(
            key: const Key('bluray_bdj_prompt_install_btn'),
            onPressed: _installing ? null : () => unawaited(_installNow(isZh)),
            icon: const Icon(Icons.download_rounded, size: 18),
            label: Text(
              isZh ? '一键安装 BD-J 环境' : '1-Click Install BD-J Runtime',
            ),
          ),
      ],
    );
  }
}

/// Settings card for Full Blu-ray Disc Menu (HDMV & BD-J) configuration & runtime management.
class BlurayMenuSettingsCard extends ConsumerStatefulWidget {
  const BlurayMenuSettingsCard({super.key, this.statusOverride});

  /// Optional test override to inspect UI states deterministically without host IO.
  final BlurayRuntimeStatus? statusOverride;

  @override
  ConsumerState<BlurayMenuSettingsCard> createState() =>
      _BlurayMenuSettingsCardState();
}

class _BlurayMenuSettingsCardState
    extends ConsumerState<BlurayMenuSettingsCard> {
  BlurayRuntimeStatus? _status;
  bool _probing = false;
  bool _installing = false;
  double _installProgress = 0;
  String _installStage = '';
  String? _installError;

  @override
  void initState() {
    super.initState();
    _status = widget.statusOverride ?? BlurayRuntimeManager.instance.lastStatus;
    final inWidgetTest =
        WidgetsBinding.instance.runtimeType.toString().contains('Test');
    if (widget.statusOverride == null && !inWidgetTest) {
      unawaited(_refreshStatus(showSpinner: false));
    }
  }

  Future<void> _refreshStatus({bool showSpinner = true}) async {
    if (_probing) return;
    if (showSpinner) {
      setState(() => _probing = true);
    } else {
      _probing = true;
    }
    try {
      final settings = ref.read(blurayMenuSettingsProvider);
      final st = await BlurayRuntimeManager.instance.syncWithSettings(settings);
      if (mounted) setState(() => _status = st);
    } catch (_) {
    } finally {
      if (mounted) {
        if (showSpinner) {
          setState(() => _probing = false);
        } else {
          _probing = false;
        }
      }
    }
  }

  Future<void> _runInstaller(bool isZh) async {
    if (_installing) return;
    setState(() {
      _installing = true;
      _installProgress = 0.02;
      _installStage = isZh ? '正在准备安装…' : 'Preparing…';
      _installError = null;
    });
    try {
      final settings = ref.read(blurayMenuSettingsProvider);
      final st = await BlurayRuntimeManager.instance.installBdjRuntime(
        settings: settings,
        isZh: isZh,
        onProgress: (p, stage) {
          if (!mounted) return;
          setState(() {
            _installProgress = p;
            _installStage = stage;
          });
        },
      );
      if (mounted) {
        setState(() {
          _status = st;
          _installing = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _installing = false;
          _installError = '$e';
        });
      }
    }
  }

  Future<void> _pickCustomJavaHome() async {
    // ignore: deprecated_member_use
    final dir = await FilePicker.getDirectoryPath();
    if (dir == null || dir.trim().isEmpty || !mounted) return;
    final cur = ref.read(blurayMenuSettingsProvider);
    await ref
        .read(blurayMenuSettingsProvider.notifier)
        .update(cur.copyWith(customJavaHome: dir.trim()));
    await _refreshStatus();
  }

  Future<void> _pickCustomJar() async {
    final picked = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: const ['jar'],
    );
    final path = picked.isEmpty ? null : picked.first.path;
    if (path == null || path.trim().isEmpty || !mounted) return;
    final cur = ref.read(blurayMenuSettingsProvider);
    await ref
        .read(blurayMenuSettingsProvider.notifier)
        .update(cur.copyWith(customLibblurayJar: path.trim()));
    await _refreshStatus();
  }

  Future<void> _pickKeyDbFile() async {
    final picked = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: const ['cfg', 'txt'],
    );
    final path = picked.isEmpty ? null : picked.first.path;
    if (path == null || path.trim().isEmpty || !mounted) return;
    final cur = ref.read(blurayMenuSettingsProvider);
    await ref
        .read(blurayMenuSettingsProvider.notifier)
        .update(cur.copyWith(keyFilePath: path.trim()));
  }

  @override
  Widget build(BuildContext context) {
    final isZh = Localizations.localeOf(context).languageCode.startsWith('zh');
    final colors = context.firaColors;
    final settings = ref.watch(blurayMenuSettingsProvider);
    final notifier = ref.read(blurayMenuSettingsProvider.notifier);
    final status = widget.statusOverride ?? _status;

    return Card(
      key: const Key('settings_bluray_menu_card'),
      child: Padding(
        padding: const EdgeInsets.all(FiraSpacing.lg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.album_rounded, color: colors.cinemaCyan),
                const SizedBox(width: FiraSpacing.sm),
                Expanded(
                  child: Text(
                    isZh
                        ? '蓝光原盘完整导航菜单 · HDMV & BD-J'
                        : 'Full Blu-ray Disc Menu · HDMV & BD-J',
                    style: Theme.of(context).textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                IconButton(
                  key: const Key('settings_bluray_refresh_btn'),
                  tooltip: isZh ? '重新检测运行环境' : 'Re-check Runtime',
                  onPressed: _probing ? null : () => unawaited(_refreshStatus()),
                  icon: _probing
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.refresh_rounded, size: 18),
                ),
              ],
            ),
            const SizedBox(height: FiraSpacing.xs),
            Text(
              isZh
                  ? '加载 BDMV 文件夹或 .iso 镜像时像实体蓝光机一样优先进入原盘开场交互界面（动态背景、正片播放、章节、音轨字幕与花絮），全程 LGPL 合规。'
                  : 'Boot straight into the native Blu-ray disc menu (HDMV & BD-J animated backgrounds, chapters, audio/subtitles, extras) for BDMV folders and .iso images.',
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: colors.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: FiraSpacing.md),

            if (status != null) ...[
              _RuntimeStatusChipsRow(status: status, isZh: isZh),
              if (status.isAndroid && status.canPlayBdjMenu) ...[
                const SizedBox(height: FiraSpacing.xs),
                Text(
                  key: const Key('settings_bluray_android_ready_notice'),
                  isZh
                      ? 'Android 蓝光完整导航菜单 (HDMV & BD-J) 已就绪：已检测到 Android ARM64 JRE 与 libbluray-j2se。'
                      : 'Android Full Blu-ray Menu (HDMV & BD-J) ready: Android ARM64 JRE and libbluray-j2se detected.',
                  style: Theme.of(
                    context,
                  ).textTheme.bodySmall?.copyWith(color: colors.cinemaCyan),
                ),
              ] else if (status.isAndroid && !status.canPlayBdjMenu) ...[
                const SizedBox(height: FiraSpacing.xs),
                Text(
                  key: const Key('settings_bluray_android_pending_notice'),
                  isZh
                      ? 'Android BD-J 运行时待安装：尚未检测到 Android ARM64 JRE (libjvm.so) 或含 libbluray 的 libmpv.so。可在下方指定本地 Android JRE / BD-J JAR 目录；未配置前打开原盘将自动使用原生 BDMV 标题 / 章节 / 花絮菜单播放。'
                      : 'Android BD-J runtime pending: Android ARM64 JRE (libjvm.so) or libbluray-enabled libmpv.so not detected yet. Point to a local Android JRE / BD-J JAR directory below, or play with Fira\'s native BDMV Title, Chapter & Extras menu.',
                  style: Theme.of(
                    context,
                  ).textTheme.bodySmall?.copyWith(color: colors.onSurfaceVariant),
                ),
              ],
              if (status.javaReadiness ==
                  BlurayJavaReadiness.incompatibleTooNew) ...[
                const SizedBox(height: FiraSpacing.xs),
                Text(
                  isZh
                      ? '检测到 Java ${status.incompatibleJava?.versionString ?? "24+"}（JEP 486 移除 SecurityManager，不兼容 BD-J）。请点击下方一键安装官方 Temurin JRE 21 LTS。'
                      : 'Java ${status.incompatibleJava?.versionString ?? "24+"} detected (incompatible with BD-J due to JEP 486). Click below to install Temurin JRE 21 LTS.',
                  style: Theme.of(
                    context,
                  ).textTheme.bodySmall?.copyWith(color: colors.flameGold),
                ),
              ],
              if (status.activeJava != null) ...[
                const SizedBox(height: FiraSpacing.xs),
                Text(
                  key: const Key('settings_bluray_java_source_line'),
                  '${_javaSourcePrefix(status.activeJava!, isZh)} · ${status.activeJava!.versionString ?? "Java ${status.activeJava!.majorVersion ?? ""}"} · ${status.activeJava!.javaHome}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: status.hasBundledJre
                        ? colors.cinemaCyan
                        : colors.onSurfaceVariant,
                  ),
                ),
              ],
              const SizedBox(height: FiraSpacing.sm),
            ],

            SwitchListTile(
              key: const Key('settings_bluray_enable_menu_switch'),
              contentPadding: EdgeInsets.zero,
              title: Text(
                isZh
                    ? '优先进入原盘完整交互菜单（不跳过菜单）'
                    : 'Always Boot into Full Interactive Disc Menu',
              ),
              subtitle: Text(
                isZh
                    ? '关闭时将跳过光盘菜单并直接播放最长主正片'
                    : 'When off, skips menus and directly plays the main feature',
              ),
              value: settings.enableFullDiscMenu,
              onChanged: (v) =>
                  notifier.update(settings.copyWith(enableFullDiscMenu: v)),
            ),

            SwitchListTile(
              key: const Key('settings_bluray_uo_bypass_switch'),
              contentPadding: EdgeInsets.zero,
              title: Text(
                isZh
                    ? '解除光盘禁止操作限制（UO Bypass）'
                    : 'Bypass Disc User-Operation Restrictions',
              ),
              subtitle: Text(
                isZh
                    ? '允许随时跳过片头版权警告并自由呼出 Top / Popup 菜单'
                    : 'Allows skipping studio warnings and opening Top/Popup menus freely',
              ),
              value: settings.bypassUoRestrictions,
              onChanged: (v) =>
                  notifier.update(settings.copyWith(bypassUoRestrictions: v)),
            ),

            const SizedBox(height: FiraSpacing.xs),
            Text(
              isZh ? '蓝光区码（Region Code）' : 'Blu-ray Region Code',
              style: Theme.of(context).textTheme.labelMedium?.copyWith(
                color: colors.onSurfaceVariant,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: FiraSpacing.xs),
            Wrap(
              spacing: FiraSpacing.xs,
              runSpacing: FiraSpacing.xs,
              children: [
                for (final r in BlurayRegionCode.values)
                  ChoiceChip(
                    key: Key('settings_bluray_region_${r.mpvValue}'),
                    label: Text(r.label(isZh)),
                    selected: settings.regionCode == r,
                    onSelected: (_) =>
                        notifier.update(settings.copyWith(regionCode: r)),
                  ),
              ],
            ),

            const SizedBox(height: FiraSpacing.md),
            if (_installing) ...[
              LinearProgressIndicator(value: _installProgress.clamp(0.0, 1.0)),
              const SizedBox(height: FiraSpacing.xs),
              Text(
                _installStage,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: colors.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: FiraSpacing.sm),
            ],
            if (_installError != null) ...[
              Text(
                _installError!,
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(
                  context,
                ).textTheme.bodySmall?.copyWith(color: colors.danger),
              ),
              const SizedBox(height: FiraSpacing.sm),
            ],

            Wrap(
              spacing: FiraSpacing.sm,
              runSpacing: FiraSpacing.xs,
              children: [
                if ((status == null && BlurayHostOs.current() != BlurayHostOs.android) ||
                    (status != null && status.supportsDesktopBdjInstall))
                  FilledButton.tonalIcon(
                    key: const Key('settings_bluray_install_bdj_btn'),
                    onPressed: _installing
                        ? null
                        : () => unawaited(_runInstaller(isZh)),
                    icon: Icon(
                      (status?.canPlayBdjMenu ?? false)
                          ? Icons.verified_outlined
                          : Icons.download_for_offline_outlined,
                      size: 18,
                    ),
                    label: Text(
                      (status?.canPlayBdjMenu ?? false)
                          ? (isZh ? '重新校验 BD-J 运行环境' : 'Verify BD-J Runtime')
                          : (isZh
                                ? '一键安装 BD-J 环境 (JRE 21 + JAR)'
                                : '1-Click Install BD-J (JRE 21 + JAR)'),
                    ),
                  ),
                OutlinedButton.icon(
                  key: const Key('settings_bluray_pick_java_btn'),
                  onPressed: _pickCustomJavaHome,
                  icon: const Icon(Icons.coffee_rounded, size: 16),
                  label: Text(
                    settings.customJavaHome.isEmpty
                        ? (isZh ? '指定本地 JRE 8–21 目录' : 'Custom JRE 8–21 Path')
                        : (isZh ? '已指定 JRE 目录' : 'Custom JRE Set'),
                  ),
                ),
                OutlinedButton.icon(
                  key: const Key('settings_bluray_pick_jar_btn'),
                  onPressed: _pickCustomJar,
                  icon: const Icon(Icons.archive_outlined, size: 16),
                  label: Text(
                    settings.customLibblurayJar.isEmpty
                        ? (isZh ? '指定 libbluray-j2se.jar' : 'Custom BD-J JAR')
                        : (isZh ? '已指定 BD-J JAR' : 'Custom JAR Set'),
                  ),
                ),
                OutlinedButton.icon(
                  key: const Key('settings_bluray_pick_keydb_btn'),
                  onPressed: _pickKeyDbFile,
                  icon: const Icon(Icons.key_outlined, size: 16),
                  label: Text(
                    settings.keyFilePath.isEmpty
                        ? (isZh ? '配置 AACS KEYDB.cfg（可选）' : 'AACS KEYDB.cfg (Optional)')
                        : (isZh ? '已配置 KEYDB.cfg' : 'KEYDB.cfg Set'),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

String _javaSourcePrefix(JavaRuntimeCandidate java, bool isZh) {
  final major = java.majorVersion ?? 21;
  return switch (java.javaSource) {
    BlurayJavaSource.bundled =>
      isZh ? '内置极简 JRE $major (免配置)' : 'Built-in JRE $major',
    BlurayJavaSource.downloaded =>
      isZh ? '已下载 JRE $major' : 'Downloaded JRE $major',
    BlurayJavaSource.custom =>
      isZh ? '自定义 JRE $major' : 'Custom JRE $major',
    BlurayJavaSource.system =>
      isZh ? '系统 JRE $major' : 'System JRE $major',
  };
}

class _RuntimeStatusChipsRow extends StatelessWidget {
  const _RuntimeStatusChipsRow({required this.status, required this.isZh});

  final BlurayRuntimeStatus status;
  final bool isZh;

  @override
  Widget build(BuildContext context) {
    final activeJava = status.activeJava;
    final javaLabel = switch (status.javaReadiness) {
      BlurayJavaReadiness.ready when activeJava != null =>
        _javaSourcePrefix(activeJava, isZh),
      BlurayJavaReadiness.ready => 'JRE OK',
      BlurayJavaReadiness.incompatibleTooNew =>
        isZh
            ? 'Java ${status.incompatibleJava?.majorVersion ?? "24+"} 不兼容 BD-J'
            : 'Java ${status.incompatibleJava?.majorVersion ?? "24+"} Incompatible',
      BlurayJavaReadiness.missing =>
        status.isAndroid
            ? (isZh ? 'Android ARM64 JRE 待安装' : 'Android ARM64 JRE Pending')
            : (isZh ? '未安装 JRE 8–21' : 'No JRE 8–21'),
      BlurayJavaReadiness.unsupportedOs =>
        isZh ? '当前平台不支持 BD-J' : 'BD-J Unsupported',
    };

    final jarLabel = status.hasBdjJars
        ? '${status.bdjJars!.isBundled ? (isZh ? "内置 BD-J JAR " : "Built-in BD-J JAR ") : "BD-J JAR "}${status.bdjJars!.version ?? "OK"}${status.bdjJars!.hasAwtJar ? " + AWT" : ""}'
        : (isZh ? '缺少 libbluray-j2se.jar' : 'Missing BD-J JAR');

    return Wrap(
      spacing: FiraSpacing.xs,
      runSpacing: FiraSpacing.xs,
      children: [
        TechBadge(
          label: status.hasLibbluray
              ? (isZh ? 'libbluray HDMV / ISO 就绪' : 'libbluray HDMV/ISO Ready')
              : (status.isAndroid
                    ? (isZh
                          ? '原生 BDMV 菜单回退 (待接入 Android libbluray)'
                          : 'Native BDMV Fallback (Android libbluray pending)')
                    : (isZh ? 'libmpv 未含 libbluray' : 'libmpv lacks libbluray')),
          tone: status.hasLibbluray ? TechBadgeTone.cyan : TechBadgeTone.flame,
        ),
        TechBadge(
          label: jarLabel,
          tone: status.hasBdjJars ? TechBadgeTone.cyan : TechBadgeTone.gold,
        ),
        TechBadge(
          label: javaLabel,
          tone: status.javaReadiness == BlurayJavaReadiness.ready
              ? TechBadgeTone.cyan
              : TechBadgeTone.gold,
        ),
      ],
    );
  }
}
