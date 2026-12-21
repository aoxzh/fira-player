// 被控端配对码宿主：收到 PairingCode 事件时在任意页面弹出配对码。

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'connect_runtime.dart';
import 'pairing_code_dialog.dart';

class ConnectPairingHost extends ConsumerStatefulWidget {
  const ConnectPairingHost({super.key, required this.child});

  final Widget child;

  @override
  ConsumerState<ConnectPairingHost> createState() => _ConnectPairingHostState();
}

class _ConnectPairingHostState extends ConsumerState<ConnectPairingHost> {
  bool _showing = false;

  @override
  Widget build(BuildContext context) {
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
    return widget.child;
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
