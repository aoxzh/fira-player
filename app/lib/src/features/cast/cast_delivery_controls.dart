// Smart DLNA cast delivery controls:
// - CastDeliveryMode classifier (Direct green vs LAN Relay amber + wakelock hint)
// - Manual private LAN IP / UPnP URL probe row for mesh / hotel Wi-Fi when SSDP fails
// - "Continue on This Device" local handback button returning final TV positionMs

import 'package:material_ui/material_ui.dart';

import '../../l10n/generated/app_localizations.dart';
import '../../theme/theme.dart';

/// Stream delivery topology used by an active cast session.
enum CastDeliveryMode {
  /// TV fetches the remote HTTP(S) URL directly; phone can sleep.
  direct,

  /// Phone/desktop relays the stream over local LAN HTTP; keep app awake.
  lanRelay,

  /// Mode not reported (older core or non-direct cast session).
  unknown;

  /// Parses the optional `delivery_mode` field returned by Rust `CastPlaybackState`
  /// or `__fira_query__:cast:direct:`.
  static CastDeliveryMode fromJsonValue(String? raw) {
    final normalized = raw?.trim().toLowerCase();
    return switch (normalized) {
      'direct' => CastDeliveryMode.direct,
      'lan_relay' || 'lanrelay' || 'relay' => CastDeliveryMode.lanRelay,
      _ => CastDeliveryMode.unknown,
    };
  }

  /// Legacy UID-prefix fallback used only when backend `delivery_mode` is absent.
  static CastDeliveryMode deliveryModeForUid(String? itemUid) {
    final uid = itemUid?.trim() ?? '';
    if (uid.startsWith('direct-url:')) return CastDeliveryMode.direct;
    if (uid.startsWith('direct-loopback:') ||
        uid.startsWith('direct-proxy:') ||
        uid.startsWith('direct-file:') ||
        uid.isNotEmpty) {
      return CastDeliveryMode.lanRelay;
    }
    return CastDeliveryMode.unknown;
  }

  /// Classifies delivery mode from an explicit backend `delivery_mode` field
  /// (`"direct"` vs `"lan_relay"`), falling back to [deliveryModeForUid] only
  /// when the explicit field is absent or unrecognized.
  static CastDeliveryMode classify({
    String? deliveryMode,
    String? itemUid,
  }) {
    final explicit = fromJsonValue(deliveryMode);
    if (explicit != CastDeliveryMode.unknown) return explicit;
    return deliveryModeForUid(itemUid);
  }

  /// Extracts `delivery_mode` (or `deliveryMode`) from a decoded JSON state map,
  /// falling back to `item_uid` / `itemUid` only when absent.
  static CastDeliveryMode fromStateJson(Map<String, dynamic> json) {
    final rawMode =
        (json['delivery_mode'] as String?) ?? (json['deliveryMode'] as String?);
    final rawUid =
        (json['item_uid'] as String?) ?? (json['itemUid'] as String?);
    return classify(deliveryMode: rawMode, itemUid: rawUid);
  }

  /// Resolves [CastDeliveryMode] from a `CastPlaybackState` instance (or JSON map),
  /// preferring an explicit `deliveryMode` property / `delivery_mode` JSON key
  /// when present and falling back to [deliveryModeForUid] otherwise.
  static CastDeliveryMode fromPlaybackState(
    Object? state, {
    String? explicitDeliveryMode,
  }) {
    final directExplicit = fromJsonValue(explicitDeliveryMode);
    if (directExplicit != CastDeliveryMode.unknown) return directExplicit;
    if (state == null) return CastDeliveryMode.unknown;
    if (state is Map<String, dynamic>) {
      return fromStateJson(state);
    }
    String? stateMode;
    String? stateUid;
    try {
      final dynamic dyn = state;
      final dynamic m = dyn.deliveryMode;
      if (m is String) stateMode = m;
    } catch (_) {}
    try {
      final dynamic dyn = state;
      final dynamic u = dyn.itemUid;
      if (u is String) stateUid = u;
    } catch (_) {}
    return classify(deliveryMode: stateMode, itemUid: stateUid);
  }
}

/// Formats millisecond playback positions as `MM:SS` or `H:MM:SS`.
String formatCastPosition(int positionMs) {
  final totalSeconds = (positionMs / 1000).floor().clamp(0, 86400 * 10);
  final hours = totalSeconds ~/ 3600;
  final minutes = (totalSeconds % 3600) ~/ 60;
  final seconds = totalSeconds % 60;
  String two(int v) => v.toString().padLeft(2, '0');
  return hours > 0
      ? '$hours:${two(minutes)}:${two(seconds)}'
      : '${two(minutes)}:${two(seconds)}';
}

/// Status pill + guidance banner distinguishing Direct cast vs LAN Relay (wakelock).
class CastDeliveryModeBadge extends StatelessWidget {
  const CastDeliveryModeBadge({
    super.key,
    required this.mode,
    this.compact = false,
  });

  final CastDeliveryMode mode;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    if (mode == CastDeliveryMode.unknown) {
      return const SizedBox.shrink();
    }

    final colors = context.firaColors;
    final textTheme = Theme.of(context).textTheme;
    final isDirect = mode == CastDeliveryMode.direct;
    final accent = isDirect ? colors.success : colors.warning;
    final icon = isDirect ? Icons.bolt_rounded : Icons.wifi_tethering_rounded;
    final l10n = Localizations.of<AppLocalizations>(context, AppLocalizations);
    final label = isDirect
        ? (l10n?.castModeDirectBanner ??
              'Direct playback · TV streams directly')
        : (l10n?.castModeRelayBanner ??
              'LAN relay active · keep device awake');

    return Container(
      key: Key(isDirect ? 'cast_mode_badge_direct' : 'cast_mode_badge_relay'),
      padding: EdgeInsets.symmetric(
        horizontal: compact ? FiraSpacing.sm : FiraSpacing.md,
        vertical: compact ? FiraSpacing.xs : FiraSpacing.sm,
      ),
      decoration: BoxDecoration(
        color: accent.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(FiraRadius.control),
        border: Border.all(
          color: accent.withValues(alpha: 0.42),
          width: 0.9,
        ),
      ),
      child: Row(
        mainAxisSize: compact ? MainAxisSize.min : MainAxisSize.max,
        children: [
          Icon(icon, size: compact ? 14 : 16, color: accent),
          const SizedBox(width: FiraSpacing.xs + 2),
          Flexible(
            child: Text(
              label,
              maxLines: compact ? 1 : 2,
              overflow: TextOverflow.ellipsis,
              style: (compact ? textTheme.labelSmall : textTheme.bodySmall)
                  ?.copyWith(
                    color: accent,
                    fontWeight: FontWeight.w600,
                  ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Manual private LAN IP / UPnP URL probe row for networks where SSDP multicast is blocked.
class CastManualProbeRow extends StatefulWidget {
  const CastManualProbeRow({
    super.key,
    required this.onProbe,
    this.busy = false,
    this.errorText,
    this.clearCounter = 0,
  });

  /// Invoked with the trimmed target string (e.g. `192.168.1.88` or full `http://...`).
  final ValueChanged<String> onProbe;
  final bool busy;
  final String? errorText;

  /// Increment to clear the text input after a successful probe.
  final int clearCounter;

  @override
  State<CastManualProbeRow> createState() => _CastManualProbeRowState();
}

class _CastManualProbeRowState extends State<CastManualProbeRow> {
  final TextEditingController _controller = TextEditingController();

  @override
  void didUpdateWidget(covariant CastManualProbeRow oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.clearCounter != oldWidget.clearCounter) {
      _controller.clear();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    final target = _controller.text.trim();
    if (target.isEmpty || widget.busy) return;
    widget.onProbe(target);
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.firaColors;
    final textTheme = Theme.of(context).textTheme;
    final l10n = Localizations.of<AppLocalizations>(context, AppLocalizations);
    final hintText =
        l10n?.castManualIpHint ?? 'TV IP or UPnP URL (e.g. 192.168.1.88)';
    final connectLabel = l10n?.castManualConnect ?? 'Connect';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            Expanded(
              child: TextField(
                key: const Key('cast_manual_ip_field'),
                controller: _controller,
                enabled: !widget.busy,
                keyboardType: TextInputType.url,
                textInputAction: TextInputAction.done,
                onSubmitted: (_) => _submit(),
                decoration: InputDecoration(
                  hintText: hintText,
                  isDense: true,
                  prefixIcon: const Icon(Icons.router_rounded, size: 18),
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: FiraSpacing.md,
                    vertical: FiraSpacing.sm + 2,
                  ),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(FiraRadius.control),
                  ),
                ),
              ),
            ),
            const SizedBox(width: FiraSpacing.sm),
            FilledButton.tonal(
              key: const Key('cast_manual_connect_btn'),
              onPressed: widget.busy ? null : _submit,
              child: widget.busy
                  ? const SizedBox.square(
                      dimension: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : Text(connectLabel),
            ),
          ],
        ),
        if (widget.errorText != null && widget.errorText!.trim().isNotEmpty) ...[
          const SizedBox(height: FiraSpacing.xs),
          Text(
            widget.errorText!.trim(),
            key: const Key('cast_manual_probe_error'),
            style: textTheme.bodySmall?.copyWith(color: colors.danger),
          ),
        ],
      ],
    );
  }
}

/// Action button that hands active TV playback back to this device at [positionMs].
class CastResumeLocallyButton extends StatelessWidget {
  const CastResumeLocallyButton({
    super.key,
    required this.positionMs,
    required this.onResumeLocally,
    this.busy = false,
  });

  final int positionMs;
  final ValueChanged<int> onResumeLocally;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final base =
        Localizations.of<AppLocalizations>(
          context,
          AppLocalizations,
        )?.castResumeLocally ??
        'Continue on This Device';
    final label = positionMs > 0
        ? '$base (${formatCastPosition(positionMs)})'
        : base;

    return OutlinedButton.icon(
      key: const Key('cast_resume_locally_btn'),
      onPressed: busy ? null : () => onResumeLocally(positionMs),
      icon: const Icon(Icons.phonelink_rounded, size: 18),
      label: Text(
        label,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
    );
  }
}

/// Combined smart DLNA control panel embedding status badge, manual probe row,
/// and optional local resume handback button.
class CastDeliveryControls extends StatelessWidget {
  const CastDeliveryControls({
    super.key,
    required this.deliveryMode,
    required this.onProbeManualIp,
    this.probing = false,
    this.probeError,
    this.activePositionMs,
    this.onResumeLocally,
    this.busy = false,
  });

  final CastDeliveryMode deliveryMode;
  final ValueChanged<String> onProbeManualIp;
  final bool probing;
  final String? probeError;
  final int? activePositionMs;
  final ValueChanged<int>? onResumeLocally;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (deliveryMode != CastDeliveryMode.unknown) ...[
          CastDeliveryModeBadge(mode: deliveryMode),
          const SizedBox(height: FiraSpacing.sm),
        ],
        if (onResumeLocally != null && activePositionMs != null) ...[
          CastResumeLocallyButton(
            positionMs: activePositionMs!,
            onResumeLocally: onResumeLocally!,
            busy: busy,
          ),
          const SizedBox(height: FiraSpacing.sm),
        ],
        CastManualProbeRow(
          onProbe: onProbeManualIp,
          busy: probing,
          errorText: probeError,
        ),
      ],
    );
  }
}
