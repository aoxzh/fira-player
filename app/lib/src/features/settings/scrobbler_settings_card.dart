// Trakt.tv, Bangumi.tv & Simkl Watch Sync Settings Card (`SCB-01` client UI).
//
// Security invariant: Tokens & Client IDs are stored EXCLUSIVELY in the Rust OS
// keychain via FRB and are NEVER persisted to plaintext JSON or logged.

import 'dart:async';

import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../bridge/fira_core_service.dart';
import '../../bridge/fira_library_bridge_ext.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../theme/theme.dart';
import 'scrobbler_settings_store.dart';
import 'settings_card_primitives.dart';

export 'scrobbler_settings_store.dart';

/// Settings card for Trakt.tv, Bangumi.tv & Simkl watch progress scrobbling.
class ScrobblerSettingsCard extends ConsumerStatefulWidget {
  const ScrobblerSettingsCard({super.key});

  @override
  ConsumerState<ScrobblerSettingsCard> createState() =>
      _ScrobblerSettingsCardState();
}

class _ScrobblerSettingsCardState extends ConsumerState<ScrobblerSettingsCard> {
  late final TextEditingController _bgmUserCtrl;
  late final TextEditingController _bgmTokenCtrl;
  late final TextEditingController _traktIdCtrl;
  late final TextEditingController _traktSecretCtrl;
  late final TextEditingController _simklIdCtrl;
  late final TextEditingController _simklTokenCtrl;
  bool _obscureTokens = true;
  bool _bgmUserEdited = false;
  String _lastSyncedBgmUser = '';
  bool _requestingDeviceCode = false;
  bool _pollingDeviceToken = false;
  bool _syncingTraktHistory = false;
  bool _syncingBangumiWatching = false;
  bool _syncingSimklHistory = false;
  FiraTraktDeviceCode? _activeDeviceCode;
  String? _deviceAuthStatus;

  @override
  void initState() {
    super.initState();
    final initial = ref.read(scrobblerSettingsProvider);
    _lastSyncedBgmUser = initial.bangumiUsername;
    _bgmUserCtrl = TextEditingController(text: initial.bangumiUsername);
    _bgmTokenCtrl = TextEditingController();
    _traktIdCtrl = TextEditingController();
    _traktSecretCtrl = TextEditingController();
    _simklIdCtrl = TextEditingController();
    _simklTokenCtrl = TextEditingController();
  }

  @override
  void dispose() {
    _bgmUserCtrl.dispose();
    _bgmTokenCtrl.dispose();
    _traktIdCtrl.dispose();
    _traktSecretCtrl.dispose();
    _simklIdCtrl.dispose();
    _simklTokenCtrl.dispose();
    super.dispose();
  }

  void _snack(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(content: Text(msg)),
    );
  }

  Future<void> _flushPendingTraktInputs() async {
    if (_traktIdCtrl.text.trim().isEmpty &&
        _traktSecretCtrl.text.trim().isEmpty) {
      return;
    }
    await ref
        .read(scrobblerSettingsProvider.notifier)
        .saveCredentials(
          bangumiUsername: _bgmUserCtrl.text,
          traktClientId: _traktIdCtrl.text,
          traktClientSecret: _traktSecretCtrl.text,
        );
    _traktIdCtrl.clear();
    _traktSecretCtrl.clear();
  }

  Future<void> _flushPendingBangumiInputs() async {
    final trimmedUser = _bgmUserCtrl.text.trim();
    final hasToken = _bgmTokenCtrl.text.trim().isNotEmpty;
    if (!hasToken && trimmedUser == _lastSyncedBgmUser) return;
    await ref
        .read(scrobblerSettingsProvider.notifier)
        .saveCredentials(
          bangumiUsername: _bgmUserCtrl.text,
          bangumiToken: _bgmTokenCtrl.text,
        );
    _bgmUserEdited = false;
    _lastSyncedBgmUser = trimmedUser;
    _bgmTokenCtrl.clear();
  }

  Future<void> _flushPendingSimklInputs() async {
    if (_simklIdCtrl.text.trim().isEmpty &&
        _simklTokenCtrl.text.trim().isEmpty) {
      return;
    }
    await ref
        .read(scrobblerSettingsProvider.notifier)
        .saveCredentials(
          bangumiUsername: _bgmUserCtrl.text,
          simklClientId: _simklIdCtrl.text,
          simklAccessToken: _simklTokenCtrl.text,
        );
    _simklIdCtrl.clear();
    _simklTokenCtrl.clear();
  }

  Future<void> _save() async {
    await ref
        .read(scrobblerSettingsProvider.notifier)
        .saveCredentials(
          bangumiUsername: _bgmUserCtrl.text,
          bangumiToken: _bgmTokenCtrl.text,
          traktClientId: _traktIdCtrl.text,
          traktClientSecret: _traktSecretCtrl.text,
          simklClientId: _simklIdCtrl.text,
          simklAccessToken: _simklTokenCtrl.text,
        );
    _bgmUserEdited = false;
    _lastSyncedBgmUser = _bgmUserCtrl.text.trim();
    _bgmTokenCtrl.clear();
    _traktIdCtrl.clear();
    _traktSecretCtrl.clear();
    _simklIdCtrl.clear();
    _simklTokenCtrl.clear();
    if (!mounted) return;
    _snack(AppLocalizations.of(context).scrobblerSaved);
  }

  Future<void> _startTraktDeviceAuth() async {
    if (_requestingDeviceCode) return;
    final l10n = AppLocalizations.of(context);
    setState(() {
      _requestingDeviceCode = true;
      _deviceAuthStatus = null;
    });
    try {
      await _flushPendingTraktInputs();
      final code = await ref.read(firaCoreProvider).traktRequestDeviceCode();
      if (!mounted) return;
      setState(() {
        _activeDeviceCode = code;
        _deviceAuthStatus = l10n.scrobblerTraktDeviceHint;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _deviceAuthStatus = '$e');
    } finally {
      if (mounted) setState(() => _requestingDeviceCode = false);
    }
  }

  Future<void> _pollTraktDeviceToken() async {
    final code = _activeDeviceCode;
    if (code == null || _pollingDeviceToken) return;
    final l10n = AppLocalizations.of(context);
    setState(() => _pollingDeviceToken = true);
    try {
      await _flushPendingTraktInputs();
      final poll = await ref
          .read(firaCoreProvider)
          .traktPollDeviceToken(code.deviceCode);
      if (!mounted) return;
      if (poll.authorized || poll.status == 'authorized') {
        await ref
            .read(scrobblerSettingsProvider.notifier)
            .markTraktAuthorized();
        if (!mounted) return;
        setState(() {
          _activeDeviceCode = null;
          _deviceAuthStatus = l10n.scrobblerTraktAuthSuccessDetail;
        });
        _snack(l10n.scrobblerTraktAuthSuccessSnack);
      } else if (poll.status == 'expired' || poll.status == 'denied') {
        setState(() {
          _activeDeviceCode = null;
          _deviceAuthStatus = l10n.scrobblerTraktAuthFailed(poll.status);
        });
      } else {
        setState(() {
          _deviceAuthStatus = l10n.scrobblerTraktAuthWaiting(poll.status);
        });
      }
    } catch (e) {
      if (!mounted) return;
      setState(() => _deviceAuthStatus = '$e');
    } finally {
      if (mounted) setState(() => _pollingDeviceToken = false);
    }
  }

  Future<void> _syncTraktWatchedHistory() async {
    if (_syncingTraktHistory) return;
    setState(() => _syncingTraktHistory = true);
    try {
      final report = await ref.read(firaCoreProvider).traktSyncWatchedHistory();
      if (report.updated > 0) {
        ref.read(libraryRefreshTickProvider.notifier).bump();
      }
      if (!mounted) return;
      final l10n = AppLocalizations.of(context);
      _snack(
        l10n.scrobblerTraktSyncSummary(
          report.pulled,
          report.matched,
          report.updated,
        ),
      );
    } catch (e) {
      _snack('$e');
    } finally {
      if (mounted) setState(() => _syncingTraktHistory = false);
    }
  }

  Future<void> _syncBangumiWatching() async {
    if (_syncingBangumiWatching) return;
    setState(() => _syncingBangumiWatching = true);
    try {
      await _flushPendingBangumiInputs();
      final watching = await ref.read(firaCoreProvider).fetchBangumiWatching();
      if (watching.isNotEmpty) {
        ref.read(libraryRefreshTickProvider.notifier).bump();
      }
      if (!mounted) return;
      final l10n = AppLocalizations.of(context);
      _snack(
        watching.isEmpty
            ? l10n.scrobblerBangumiWatchingEmpty
            : l10n.scrobblerBangumiWatchingSummary(watching.length),
      );
    } catch (e) {
      _snack('$e');
    } finally {
      if (mounted) setState(() => _syncingBangumiWatching = false);
    }
  }

  Future<void> _syncSimklHistory() async {
    if (_syncingSimklHistory) return;
    setState(() => _syncingSimklHistory = true);
    try {
      await _flushPendingSimklInputs();
      final report = await ref.read(firaCoreProvider).syncSimklHistory();
      if (report.updated > 0) {
        ref.read(libraryRefreshTickProvider.notifier).bump();
      }
      if (!mounted) return;
      final l10n = AppLocalizations.of(context);
      if (!report.ok && report.error != null) {
        _snack(report.error!);
      } else if (report.hasCounts) {
        _snack(
          l10n.scrobblerSimklSyncSummary(
            report.pulled,
            report.matched,
            report.updated,
          ),
        );
      } else {
        _snack(l10n.scrobblerSimklSyncOk);
      }
    } catch (e) {
      _snack('$e');
    } finally {
      if (mounted) setState(() => _syncingSimklHistory = false);
    }
  }

  static String? _maskedHint(bool configured, String mask) =>
      configured ? (mask.isNotEmpty ? mask : '••••••••') : null;

  Widget _responsivePair(Widget first, Widget second) => LayoutBuilder(
    builder: (context, constraints) => constraints.maxWidth < 520
        ? Column(
            children: [first, const SizedBox(height: FiraSpacing.sm), second],
          )
        : Row(
            children: [
              Expanded(child: first),
              const SizedBox(width: FiraSpacing.sm),
              Expanded(child: second),
            ],
          ),
  );

  Widget _buildTraktDeviceCodeBox(
    AppLocalizations l10n,
    FiraColors colors,
    TextTheme textTheme,
  ) {
    final code = _activeDeviceCode!;
    return Container(
      key: const Key('scrobbler_trakt_device_box'),
      padding: const EdgeInsets.all(FiraSpacing.md),
      decoration: BoxDecoration(
        color: colors.surfaceVariant,
        borderRadius: BorderRadius.circular(FiraRadius.control),
        border: Border.all(color: colors.hairlineBorder),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              SelectableText(
                code.userCode,
                key: const Key('scrobbler_trakt_user_code'),
                style: textTheme.headlineSmall?.copyWith(
                  fontWeight: FontWeight.w700,
                  letterSpacing: 2,
                  color: colors.onSurface,
                ),
              ),
              const SizedBox(width: FiraSpacing.sm),
              IconButton(
                tooltip: l10n.scrobblerCopyDeviceCodeTooltip,
                onPressed: () {
                  unawaited(
                    Clipboard.setData(ClipboardData(text: code.userCode)),
                  );
                },
                icon: const Icon(Icons.copy_rounded, size: 18),
              ),
            ],
          ),
          SelectableText(
            code.verificationUrl,
            style: textTheme.bodySmall?.copyWith(
              color: colors.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: FiraSpacing.sm),
          Wrap(
            spacing: FiraSpacing.sm,
            children: [
              FilledButton.tonalIcon(
                key: const Key('scrobbler_trakt_poll_btn'),
                onPressed: _pollingDeviceToken ? null : _pollTraktDeviceToken,
                icon: _pollingDeviceToken
                    ? const SizedBox.square(
                        dimension: 15,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.verified_rounded, size: 17),
                label: Text(l10n.scrobblerVerifyAuthBtn),
              ),
              TextButton(
                key: const Key('scrobbler_trakt_cancel_auth_btn'),
                onPressed: () => setState(() {
                  _activeDeviceCode = null;
                  _deviceAuthStatus = null;
                }),
                child: Text(l10n.serverCancel),
              ),
            ],
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = context.firaColors;
    final textTheme = Theme.of(context).textTheme;
    final settings = ref.watch(scrobblerSettingsProvider);
    if (!_bgmUserEdited && settings.bangumiUsername != _lastSyncedBgmUser) {
      _lastSyncedBgmUser = settings.bangumiUsername;
      _bgmUserCtrl.text = settings.bangumiUsername;
    }

    return SettingsCardSurface(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SettingsCardHeader(
            icon: Icons.sync_alt_rounded,
            title: l10n.scrobblerTitle,
            subtitle: l10n.scrobblerSubtitle,
            trailing: Wrap(
              spacing: FiraSpacing.xs,
              runSpacing: FiraSpacing.xs,
              children: [
                if (settings.hasTraktAccessToken)
                  FiraMetaTag(label: l10n.scrobblerOauthLinkedBadge),
                if (settings.isAnyConfigured)
                  FiraMetaTag(label: l10n.scrobblerConfiguredBadge),
              ],
            ),
          ),
          SwitchListTile(
            dense: true,
            visualDensity: VisualDensity.compact,
            contentPadding: EdgeInsets.zero,
            title: Text(l10n.scrobblerAutoToggle),
            subtitle: Text(l10n.scrobblerThresholdNote),
            value: settings.autoScrobble,
            onChanged: (v) => ref
                .read(scrobblerSettingsProvider.notifier)
                .updateConfig(autoScrobble: v),
          ),
          const Divider(height: FiraSpacing.sm),

          Wrap(
            spacing: FiraSpacing.sm,
            runSpacing: FiraSpacing.xs,
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              SettingsSubLabel(l10n.scrobblerBangumiSection),
              OutlinedButton.icon(
                key: const Key('scrobbler_bangumi_sync_watching_btn'),
                style: OutlinedButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                ),
                onPressed: _syncingBangumiWatching
                    ? null
                    : _syncBangumiWatching,
                icon: _syncingBangumiWatching
                    ? const SizedBox.square(
                        dimension: 14,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.live_tv_rounded, size: 16),
                label: Text(l10n.scrobblerBangumiSyncWatchingBtn),
              ),
            ],
          ),
          const SizedBox(height: FiraSpacing.xs),
          _responsivePair(
            TextField(
              key: const Key('scrobbler_bgm_username'),
              controller: _bgmUserCtrl,
              onChanged: (_) => _bgmUserEdited = true,
              decoration: InputDecoration(
                labelText: l10n.scrobblerBangumiUsername,
                isDense: true,
                border: const OutlineInputBorder(),
              ),
            ),
            TextField(
              key: const Key('scrobbler_bgm_token'),
              controller: _bgmTokenCtrl,
              obscureText: _obscureTokens,
              decoration: InputDecoration(
                labelText: l10n.scrobblerBangumiToken,
                hintText: _maskedHint(
                  settings.hasBangumi,
                  settings.bangumiTokenMask,
                ),
                isDense: true,
                border: const OutlineInputBorder(),
                suffixIcon: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      onPressed: () =>
                          setState(() => _obscureTokens = !_obscureTokens),
                      icon: Icon(
                        _obscureTokens
                            ? Icons.visibility_outlined
                            : Icons.visibility_off_outlined,
                        size: 18,
                      ),
                    ),
                    if (settings.hasBangumi)
                      IconButton(
                        onPressed: () => ref
                            .read(scrobblerSettingsProvider.notifier)
                            .clearBangumiToken(),
                        icon: const Icon(Icons.clear_rounded, size: 18),
                      ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(height: FiraSpacing.sm),

          SettingsSubLabel(l10n.scrobblerTraktSection),
          _responsivePair(
            TextField(
              key: const Key('scrobbler_trakt_client_id'),
              controller: _traktIdCtrl,
              obscureText: _obscureTokens,
              decoration: InputDecoration(
                labelText: l10n.scrobblerTraktClientId,
                hintText: _maskedHint(
                  settings.hasTraktClientId,
                  settings.traktClientIdMask,
                ),
                isDense: true,
                border: const OutlineInputBorder(),
              ),
            ),
            TextField(
              key: const Key('scrobbler_trakt_client_secret'),
              controller: _traktSecretCtrl,
              obscureText: _obscureTokens,
              decoration: InputDecoration(
                labelText: l10n.scrobblerTraktClientSecret,
                hintText: _maskedHint(
                  settings.hasTraktClientSecret,
                  settings.traktClientSecretMask,
                ),
                isDense: true,
                border: const OutlineInputBorder(),
                suffixIcon: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      key: const Key('scrobbler_trakt_secret_toggle_btn'),
                      onPressed: () =>
                          setState(() => _obscureTokens = !_obscureTokens),
                      icon: Icon(
                        _obscureTokens
                            ? Icons.visibility_outlined
                            : Icons.visibility_off_outlined,
                        size: 18,
                      ),
                    ),
                    if (settings.hasTrakt)
                      IconButton(
                        onPressed: () => ref
                            .read(scrobblerSettingsProvider.notifier)
                            .clearTraktClientId(),
                        icon: const Icon(Icons.clear_rounded, size: 18),
                      ),
                  ],
                ),
              ),
            ),
          ),
          if (_activeDeviceCode != null) ...[
            const SizedBox(height: FiraSpacing.sm),
            _buildTraktDeviceCodeBox(l10n, colors, textTheme),
          ],
          if (_deviceAuthStatus != null) ...[
            const SizedBox(height: FiraSpacing.xs),
            Text(
              _deviceAuthStatus!,
              key: const Key('scrobbler_trakt_auth_status'),
              style: textTheme.bodySmall?.copyWith(
                color: colors.onSurfaceVariant,
              ),
            ),
          ],
          const SizedBox(height: FiraSpacing.sm),

          Wrap(
            spacing: FiraSpacing.sm,
            runSpacing: FiraSpacing.xs,
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              const SettingsSubLabel('Simkl'),
              Wrap(
                spacing: FiraSpacing.xs,
                runSpacing: FiraSpacing.xs,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  OutlinedButton.icon(
                    key: const Key('scrobbler_simkl_sync_history_btn'),
                    style: OutlinedButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                    ),
                    onPressed: _syncingSimklHistory ? null : _syncSimklHistory,
                    icon: _syncingSimklHistory
                        ? const SizedBox.square(
                            dimension: 14,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.sync_rounded, size: 16),
                    label: Text(l10n.scrobblerSimklSyncHistoryBtn),
                  ),
                  if (settings.hasSimkl)
                    TextButton(
                      key: const Key('scrobbler_simkl_clear_btn'),
                      onPressed: () => ref
                          .read(scrobblerSettingsProvider.notifier)
                          .clearSimklCredentials(),
                      child: Text(l10n.scrobblerClearSimklBtn),
                    ),
                ],
              ),
            ],
          ),
          const SizedBox(height: FiraSpacing.xs),
          _responsivePair(
            TextField(
              key: const Key('scrobbler_simkl_client_id'),
              controller: _simklIdCtrl,
              obscureText: _obscureTokens,
              decoration: InputDecoration(
                labelText: l10n.scrobblerSimklClientId,
                hintText: _maskedHint(
                  settings.hasSimklClientId,
                  settings.simklClientIdMask,
                ),
                isDense: true,
                border: const OutlineInputBorder(),
              ),
            ),
            TextField(
              key: const Key('scrobbler_simkl_token'),
              controller: _simklTokenCtrl,
              obscureText: _obscureTokens,
              decoration: InputDecoration(
                labelText: l10n.scrobblerSimklAccessToken,
                hintText: _maskedHint(
                  settings.hasSimklAccessToken,
                  settings.simklTokenMask,
                ),
                isDense: true,
                border: const OutlineInputBorder(),
              ),
            ),
          ),
          const SizedBox(height: FiraSpacing.sm),

          Wrap(
            spacing: FiraSpacing.sm,
            runSpacing: FiraSpacing.xs,
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              OutlinedButton.icon(
                key: const Key('scrobbler_trakt_device_auth_btn'),
                onPressed: _requestingDeviceCode
                    ? null
                    : _startTraktDeviceAuth,
                icon: _requestingDeviceCode
                    ? const SizedBox.square(
                        dimension: 15,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.phonelink_lock_rounded, size: 17),
                label: Text(l10n.scrobblerTraktDeviceAuthBtn),
              ),
              OutlinedButton.icon(
                key: const Key('scrobbler_trakt_sync_history_btn'),
                onPressed: _syncingTraktHistory
                    ? null
                    : _syncTraktWatchedHistory,
                icon: _syncingTraktHistory
                    ? const SizedBox.square(
                        dimension: 15,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.history_rounded, size: 17),
                label: Text(l10n.scrobblerTraktSyncHistoryBtn),
              ),
              FilledButton.icon(
                key: const Key('scrobbler_save_btn'),
                onPressed: _save,
                icon: const Icon(Icons.save_rounded, size: 18),
                label: Text(l10n.serverSave),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
