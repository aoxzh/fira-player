// 设置页 · 跨设备同步卡片（.fira/sync NAS 共享目录或 HTTP 节点通道）。

import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../bridge/fira_core_service.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../platform/external_url.dart';
import '../../theme/theme.dart';
import 'auto_sync_controller.dart';
import 'settings_card_primitives.dart';

class SyncSettingsCard extends ConsumerStatefulWidget {
  const SyncSettingsCard({super.key, this.openUrl});

  /// Optional test hook overriding [openExternalUrl].
  final Future<bool> Function(String url)? openUrl;

  @override
  ConsumerState<SyncSettingsCard> createState() => _SyncSettingsCardState();
}

class _SyncSettingsCardState extends ConsumerState<SyncSettingsCard> {
  static const Set<String> _filesystemKinds = {
    'local',
    'smb',
    'webdav',
    'nfs',
    'sftp',
  };

  final TextEditingController _httpUrl = TextEditingController();
  final TextEditingController _httpToken = TextEditingController();

  bool _loaded = false;
  bool _enabled = false;
  String _channel = 'nas';
  int? _sourceId;
  bool _tokenSaved = false;
  bool _clearToken = false;
  bool _saving = false;
  bool _syncing = false;
  bool _replayingPending = false;
  FiraSyncConfig? _config;
  FiraSyncReport? _report;
  int? _appliedOverride;
  int? _pendingMatchOverride;
  String? _error;

  @override
  void dispose() {
    _httpUrl.dispose();
    _httpToken.dispose();
    super.dispose();
  }

  void _hydrate(FiraSyncConfig cfg) {
    if (_loaded) return;
    _loaded = true;
    _config = cfg;
    _enabled = cfg.enabled;
    _channel = cfg.channel == 'http' ? 'http' : 'nas';
    _sourceId = cfg.sourceId;
    _httpUrl.text = cfg.httpUrl;
    _tokenSaved = cfg.httpTokenSaved;
  }

  Future<void> _save(AppLocalizations l10n) async {
    if (_saving) return;
    if (_channel == 'nas' && _sourceId == null) {
      setState(() => _error = l10n.syncSourceRequired);
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final core = ref.read(firaCoreProvider);
      final token = _httpToken.text.trim();
      final updated = await core.configureSync(
        enabled: _enabled,
        channel: _channel,
        sourceId: _channel == 'nas' ? _sourceId : null,
        httpUrl: _channel == 'http' ? _httpUrl.text.trim() : null,
        httpToken: token.isEmpty ? null : token,
        clearHttpToken: _clearToken,
      );
      if (!mounted) return;
      setState(() {
        _config = updated;
        _enabled = updated.enabled;
        _channel = updated.channel == 'http' ? 'http' : 'nas';
        _sourceId = updated.sourceId;
        _tokenSaved = updated.httpTokenSaved;
        _clearToken = false;
        _httpToken.clear();
      });
      ref.read(libraryRefreshTickProvider.notifier).bump();
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(l10n.syncSaved)));
      }
    } catch (e) {
      if (mounted) setState(() => _error = _cleanError(e));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _syncNow(AppLocalizations l10n) async {
    if (_syncing) return;
    if (_config?.enabled != true) {
      setState(() => _error = l10n.syncDisabledHint);
      return;
    }
    setState(() {
      _syncing = true;
      _error = null;
    });
    try {
      final report = await ref.read(firaCoreProvider).syncNow();
      if (!mounted) return;
      setState(() {
        _report = report;
        _appliedOverride = null;
        _pendingMatchOverride = report.pendingMatch;
      });
      ref.invalidate(syncConfigProvider);
      ref.read(libraryRefreshTickProvider.notifier).bump();
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(l10n.syncReportDone)));
      }
    } catch (e) {
      if (mounted) setState(() => _error = _cleanError(e));
    } finally {
      if (mounted) setState(() => _syncing = false);
    }
  }

  Future<void> _retryPending(AppLocalizations l10n, int currentApplied) async {
    if (_replayingPending) return;
    setState(() {
      _replayingPending = true;
      _error = null;
    });
    try {
      final replay = await ref.read(firaCoreProvider).replayPendingSyncOps();
      if (!mounted) return;
      setState(() {
        _appliedOverride = currentApplied + replay.applied;
        _pendingMatchOverride = replay.pendingMatch;
      });
      ref.invalidate(syncConfigProvider);
      if (replay.applied > 0) {
        ref.read(libraryRefreshTickProvider.notifier).bump();
      }
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              l10n.syncRetryPendingDone(replay.applied, replay.pendingMatch),
            ),
          ),
        );
      }
    } catch (e) {
      if (mounted) setState(() => _error = _cleanError(e));
    } finally {
      if (mounted) setState(() => _replayingPending = false);
    }
  }

  static String _cleanError(Object e) {
    final raw = e.toString();
    return raw.startsWith('Exception: ') ? raw.substring(11) : raw;
  }

  static String _formatTime(int? ms) {
    if (ms == null || ms <= 0) return '';
    final dt = DateTime.fromMillisecondsSinceEpoch(ms);
    String two(int n) => n.toString().padLeft(2, '0');
    return '${dt.year}-${two(dt.month)}-${two(dt.day)} ${two(dt.hour)}:${two(dt.minute)}';
  }

  /// Resolves the fira-node Web Dashboard base URL from the configured HTTP sync URL.
  String? _dashboardBaseUrl(FiraSyncConfig cfg) {
    final raw = _httpUrl.text.trim().isNotEmpty
        ? _httpUrl.text.trim()
        : cfg.httpUrl.trim();
    if (raw.isEmpty) return null;
    final uri = Uri.tryParse(raw);
    if (uri == null ||
        !(uri.scheme == 'http' || uri.scheme == 'https') ||
        uri.host.isEmpty) {
      return null;
    }
    var path = uri.path;
    for (final suffix in const ['/api/v1/sync', '/v1/sync', '/api/sync', '/sync']) {
      if (path.endsWith(suffix)) {
        path = path.substring(0, path.length - suffix.length);
        break;
      }
    }
    final cleanUri = Uri(
      scheme: uri.scheme,
      userInfo: uri.userInfo,
      host: uri.host,
      port: uri.hasPort ? uri.port : null,
      path: path.isEmpty ? '/' : path,
    );
    return cleanUri.toString();
  }

  Future<void> _openWebDashboard(String url, AppLocalizations l10n) async {
    final launcher = widget.openUrl ?? openExternalUrl;
    final opened = await launcher(url);
    if (!opened && mounted) {
      await Clipboard.setData(ClipboardData(text: url));
      if (!mounted) return;
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(content: Text(l10n.syncOpenWebDashboardFailed(url))),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = context.firaColors;
    final configAsync = ref.watch(syncConfigProvider);
    final sourcesAsync = ref.watch(sourcesProvider);
    final autoSync = ref.watch(autoSyncControllerProvider);
    final loadedCfg = configAsync.value;
    final cfg = loadedCfg ?? const FiraSyncConfig();
    if (loadedCfg != null) {
      _hydrate(loadedCfg);
    }
    final fsSources = (sourcesAsync.value ?? const <FiraSource>[])
        .where((s) => _filesystemKinds.contains(s.kind))
        .toList();
    final selectedSource = fsSources.any((s) => s.id == _sourceId)
        ? _sourceId
        : null;
    final lastSyncText = _formatTime(cfg.lastSyncAt);
    final report = _report;
    final pushed = report?.pushed ?? cfg.lastPushed;
    final pulled = report?.pulled ?? cfg.lastPulled;
    final applied = _appliedOverride ?? report?.applied ?? cfg.lastApplied;
    final pendingMatch =
        _pendingMatchOverride ??
        report?.pendingMatch ??
        cfg.pendingMatchCount;
    final lastError = _error ?? cfg.lastError;
    final dashboardUrl = _channel == 'http' ? _dashboardBaseUrl(cfg) : null;

    return SettingsCardSurface(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SettingsCardHeader(
            icon: Icons.sync_rounded,
            title: l10n.syncSectionTitle,
            subtitle: l10n.syncSectionNote,
            trailing: _enabled
                ? FiraMetaTag(label: _channel.toUpperCase())
                : null,
          ),
          const SizedBox(height: FiraSpacing.sm),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(l10n.syncEnabled),
              value: _enabled,
              onChanged: _saving
                  ? null
                  : (v) => setState(() => _enabled = v),
            ),
            SwitchListTile(
              key: const Key('sync_auto_sync_switch'),
              contentPadding: EdgeInsets.zero,
              dense: true,
              title: Text(l10n.syncAutoSyncTitle),
              subtitle: Text(l10n.syncAutoSyncSubtitle),
              value: autoSync.autoSyncEnabled,
              onChanged: _saving
                  ? null
                  : (v) => ref
                        .read(autoSyncControllerProvider.notifier)
                        .setAutoSyncEnabled(v),
            ),
            const SizedBox(height: FiraSpacing.xs),
            Text(
              l10n.syncChannel,
              style: Theme.of(context).textTheme.labelLarge,
            ),
            const SizedBox(height: FiraSpacing.xs),
            SegmentedButton<String>(
              segments: [
                ButtonSegment(
                  value: 'nas',
                  icon: const Icon(Icons.folder_shared_outlined, size: 18),
                  label: Text(l10n.syncChannelNas),
                ),
                ButtonSegment(
                  value: 'http',
                  icon: const Icon(Icons.cloud_outlined, size: 18),
                  label: Text(l10n.syncChannelHttp),
                ),
              ],
              selected: {_channel},
              onSelectionChanged: _saving
                  ? null
                  : (set) => setState(() => _channel = set.first),
            ),
            const SizedBox(height: FiraSpacing.md),
            if (_channel == 'nas')
              if (fsSources.isEmpty)
                Text(
                  l10n.syncSourceNone,
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: colors.onSurfaceVariant,
                  ),
                )
              else
                DropdownButtonFormField<int>(
                  initialValue: selectedSource,
                  decoration: InputDecoration(
                    labelText: l10n.syncSourceLabel,
                    border: const OutlineInputBorder(),
                  ),
                  items: [
                    for (final s in fsSources)
                      DropdownMenuItem(value: s.id, child: Text(s.name)),
                  ],
                  onChanged: _saving
                      ? null
                      : (v) => setState(() => _sourceId = v),
                )
            else ...[
              TextField(
                controller: _httpUrl,
                enabled: !_saving,
                onChanged: (_) => setState(() {}),
                decoration: InputDecoration(
                  labelText: l10n.syncHttpUrl,
                  hintText: l10n.syncHttpUrlHint,
                  border: const OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: FiraSpacing.sm),
              TextField(
                controller: _httpToken,
                enabled: !_saving,
                obscureText: true,
                onChanged: (_) {
                  if (_clearToken) setState(() => _clearToken = false);
                },
                decoration: InputDecoration(
                  labelText: l10n.syncHttpToken,
                  border: const OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: FiraSpacing.xs),
              Row(
                children: [
                  if (_tokenSaved && !_clearToken) ...[
                    Icon(
                      Icons.verified_user_rounded,
                      size: 16,
                      color: colors.success,
                    ),
                    const SizedBox(width: 4),
                    Expanded(
                      child: Text(
                        l10n.syncHttpTokenSaved,
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                    ),
                    TextButton(
                      onPressed: _saving
                          ? null
                          : () => setState(() {
                              _clearToken = true;
                              _tokenSaved = false;
                              _httpToken.clear();
                            }),
                      child: Text(l10n.syncHttpTokenClear),
                    ),
                  ],
                ],
              ),
            ],
            const SizedBox(height: FiraSpacing.md),
            Wrap(
              spacing: FiraSpacing.sm,
              runSpacing: FiraSpacing.sm,
              children: [
                FilledButton.icon(
                  onPressed: _saving ? null : () => _save(l10n),
                  icon: _saving
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.save_outlined, size: 18),
                  label: Text(l10n.syncSave),
                ),
                OutlinedButton.icon(
                  onPressed: (_saving || _syncing || !cfg.enabled)
                      ? null
                      : () => _syncNow(l10n),
                  icon: _syncing
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.sync_rounded, size: 18),
                  label: Text(_syncing ? l10n.syncRunning : l10n.syncNow),
                ),
                if (dashboardUrl != null)
                  OutlinedButton.icon(
                    key: const Key('sync_open_dashboard_btn'),
                    onPressed: _saving
                        ? null
                        : () => _openWebDashboard(dashboardUrl, l10n),
                    icon: const Icon(Icons.open_in_new_rounded, size: 18),
                    label: Text(l10n.syncOpenWebDashboard),
                  ),
              ],
            ),
            if (lastError != null && lastError.trim().isNotEmpty) ...[
              const SizedBox(height: FiraSpacing.sm),
              Text(
                '${l10n.syncLastError}: $lastError',
                style: Theme.of(
                  context,
                ).textTheme.bodySmall?.copyWith(color: colors.danger),
              ),
            ],
            const SizedBox(height: FiraSpacing.md),
            Divider(color: colors.outline),
            const SizedBox(height: FiraSpacing.xs),
            if (cfg.deviceId.isNotEmpty)
              Row(
                children: [
                  Text(
                    '${l10n.syncDeviceId}: ',
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                  Expanded(
                    child: SelectableText(
                      cfg.deviceId,
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        fontFamily: 'monospace',
                      ),
                    ),
                  ),
                ],
              ),
            const SizedBox(height: FiraSpacing.xs),
            Text(
              '${l10n.syncLastSync}: ${lastSyncText.isEmpty ? l10n.syncNeverSynced : lastSyncText}',
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: colors.onSurfaceVariant,
              ),
            ),
            if (autoSync.syncing ||
                autoSync.lastAutoSyncAt != null ||
                autoSync.lastError != null) ...[
              const SizedBox(height: 2),
              Text(
                autoSync.syncing
                    ? l10n.syncAutoSyncRunning
                    : autoSync.lastError != null
                    ? l10n.syncAutoSyncError(autoSync.lastError!)
                    : l10n.syncAutoSyncLast(
                        _formatTime(
                          autoSync.lastAutoSyncAt!.millisecondsSinceEpoch,
                        ),
                      ),
                key: const Key('sync_auto_sync_status'),
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: autoSync.lastError != null
                      ? colors.danger
                      : colors.onSurfaceVariant,
                ),
              ),
            ],
            const SizedBox(height: FiraSpacing.sm),
            Wrap(
              spacing: FiraSpacing.lg,
              runSpacing: FiraSpacing.xs,
              children: [
                _stat(context, l10n.syncStatsPushed, pushed),
                _stat(context, l10n.syncStatsPulled, pulled),
                _stat(
                  context,
                  l10n.syncStatsApplied,
                  applied,
                  valueKey: const Key('sync_stat_applied_value'),
                ),
                _stat(
                  context,
                  l10n.syncStatsPendingMatch,
                  pendingMatch,
                  valueKey: const Key('sync_stat_pending_match_value'),
                ),
              ],
            ),
            if (pendingMatch > 0) ...[
              const SizedBox(height: FiraSpacing.sm),
              Text(
                l10n.syncPendingHint(pendingMatch),
                key: const Key('sync_pending_hint'),
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: colors.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: FiraSpacing.xs),
              OutlinedButton.icon(
                key: const Key('sync_retry_pending_btn'),
                onPressed: (_saving || _syncing || _replayingPending)
                    ? null
                    : () => _retryPending(l10n, applied),
                icon: _replayingPending
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.replay_rounded, size: 18),
                label: Text(l10n.syncRetryPending),
              ),
            ],
          ],
        ),
      );
  }

  Widget _stat(
    BuildContext context,
    String label,
    int value, {
    Key? valueKey,
  }) {
    final colors = context.firaColors;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: Theme.of(
            context,
          ).textTheme.bodySmall?.copyWith(color: colors.onSurfaceVariant),
        ),
        Text(
          '$value',
          key: valueKey,
          style: Theme.of(
            context,
          ).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
        ),
      ],
    );
  }
}
