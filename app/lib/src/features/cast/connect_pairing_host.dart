// 被控端配对码宿主：收到 PairingCode 事件时在任意页面弹出配对码。

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/generated/app_localizations.dart';
import '../player/video_player_page.dart';
import 'connect_runtime.dart';
import 'pairing_code_dialog.dart';

class ConnectPairingHost extends ConsumerStatefulWidget {
  const ConnectPairingHost({
    super.key,
    required this.child,
    this.startupDelay = Duration.zero,
  });

  final Widget child;

  /// Optional delay before attaching to [connectRuntimeProvider] so app launch
  /// does not eagerly start LAN mDNS/HTTP listeners during first-frame render.
  final Duration startupDelay;

  @override
  ConsumerState<ConnectPairingHost> createState() => _ConnectPairingHostState();
}

class _ConnectPairingHostState extends ConsumerState<ConnectPairingHost> {
  bool _showing = false;
  bool _attached = false;
  Timer? _attachTimer;

  @override
  void initState() {
    super.initState();
    if (widget.startupDelay <= Duration.zero) {
      _attached = true;
    } else {
      _attachTimer = Timer(widget.startupDelay, () {
        if (mounted && !_attached) {
          setState(() => _attached = true);
        }
      });
    }
  }

  @override
  void dispose() {
    _attachTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!_attached) {
      return widget.child;
    }
    ref.listen<ConnectIncomingPairing?>(
      connectRuntimeProvider.select((s) => s.incomingPairing),
      (previous, next) {
        if (next == null) {
          if (_showing) {
            _showing = false;
            Navigator.of(context, rootNavigator: true).maybePop();
          }
        } else if (!_showing) {
          unawaited(_showCode(next));
        }
      },
    );
    ref.listen<ConnectIncomingPlay?>(
      connectRuntimeProvider.select((s) => s.incomingPlay),
      (previous, next) {
        if (next != null) {
          ref.read(connectRuntimeProvider.notifier).clearIncomingPlay();
          unawaited(
            Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => VideoPlayerPage(
                  target: next.target,
                  autoPlay: next.autoPlay,
                ),
              ),
            ),
          );
        }
      },
    );
    ref.listen<ConnectIncomingUiAction?>(
      connectRuntimeProvider.select((s) => s.incomingUiAction),
      (previous, next) {
        if (next != null && next.seq != previous?.seq) {
          ref.read(connectRuntimeProvider.notifier).clearIncomingUiAction();
          _handleRemoteUiAction(context, next);
        }
      },
    );
    return widget.child;
  }

  void _handleRemoteUiAction(
    BuildContext context,
    ConnectIncomingUiAction action,
  ) {
    final primary = FocusManager.instance.primaryFocus;
    switch (action.kind) {
      case 'dpad_up':
        if (!(primary?.focusInDirection(TraversalDirection.up) ?? false)) {
          primary?.previousFocus();
        }
      case 'dpad_down':
        if (!(primary?.focusInDirection(TraversalDirection.down) ?? false)) {
          primary?.nextFocus();
        }
      case 'dpad_left':
        if (!(primary?.focusInDirection(TraversalDirection.left) ?? false)) {
          primary?.previousFocus();
        }
      case 'dpad_right':
        if (!(primary?.focusInDirection(TraversalDirection.right) ?? false)) {
          primary?.nextFocus();
        }
      case 'dpad_select':
        final targetCtx = primary?.context;
        if (targetCtx != null) {
          Actions.maybeInvoke<ActivateIntent>(targetCtx, const ActivateIntent());
        }
      case 'back':
        unawaited(Navigator.of(context).maybePop());
      case 'text':
        final text = action.text;
        if (text != null && text.isNotEmpty) {
          final l10n = AppLocalizations.of(context);
          ScaffoldMessenger.maybeOf(context)?.showSnackBar(
            SnackBar(content: Text(l10n.connectRemoteInputReceived(text))),
          );
        }
    }
  }

  Future<void> _showCode(ConnectIncomingPairing pairing) async {
    _showing = true;
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => IncomingPairingDialog(
        peerName: pairing.peerName.isEmpty ? pairing.peerId : pairing.peerName,
        code: pairing.code,
        onClose: () {
          Navigator.of(ctx).pop();
          ref
              .read(connectRuntimeProvider.notifier)
              .clearIncomingPairing(pairing.peerId);
        },
      ),
    );
    _showing = false;
  }
}
