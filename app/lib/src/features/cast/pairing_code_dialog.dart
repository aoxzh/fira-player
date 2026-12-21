// 局域网配对对话框：控制端输入 6 位配对码 / 被控端显示 6 位配对码。

import 'package:flutter/services.dart' show FilteringTextInputFormatter;
import 'package:material_ui/material_ui.dart';

import '../../bridge/fira_core_service.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../theme/theme.dart';

/// 控制端：输入对方屏幕上显示的 6 位配对码。
Future<String?> showPairingCodeInputDialog(
  BuildContext context, {
  required FiraConnectDevice device,
}) {
  return showDialog<String>(
    context: context,
    builder: (_) => _PairingCodeInputDialog(device: device),
  );
}

class _PairingCodeInputDialog extends StatefulWidget {
  const _PairingCodeInputDialog({required this.device});

  final FiraConnectDevice device;

  @override
  State<_PairingCodeInputDialog> createState() =>
      _PairingCodeInputDialogState();
}

class _PairingCodeInputDialogState extends State<_PairingCodeInputDialog> {
  final TextEditingController _controller = TextEditingController();
  final GlobalKey<FormFieldState<String>> _fieldKey =
      GlobalKey<FormFieldState<String>>();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    if (_fieldKey.currentState?.validate() ?? false) {
      Navigator.of(context).pop(_controller.text.trim());
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return AlertDialog(
      title: Text(l10n.connectPairTitle),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(widget.device.name),
          const SizedBox(height: FiraSpacing.sm),
          Text(l10n.connectPairBody),
          const SizedBox(height: FiraSpacing.md),
          TextFormField(
            key: _fieldKey,
            controller: _controller,
            autofocus: true,
            keyboardType: TextInputType.number,
            maxLength: 6,
            textAlign: TextAlign.center,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly],
            style: Theme.of(
              context,
            ).textTheme.headlineSmall?.copyWith(letterSpacing: 8),
            decoration: InputDecoration(
              labelText: l10n.connectPairCodeLabel,
              counterText: '',
              border: const OutlineInputBorder(),
            ),
            validator: (value) =>
                (value ?? '').trim().length == 6 ? null : l10n.castFailed,
            onFieldSubmitted: (_) => _submit(),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(l10n.connectCancel),
        ),
        FilledButton(
          onPressed: _submit,
          child: Text(l10n.connectPairConfirm),
        ),
      ],
    );
  }
}

/// 被控端：显示本次配对请求的 6 位配对码。
class IncomingPairingDialog extends StatelessWidget {
  const IncomingPairingDialog({
    super.key,
    required this.peerName,
    required this.code,
    required this.onClose,
  });

  final String peerName;
  final String code;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = context.firaColors;
    return AlertDialog(
      title: Text(l10n.connectIncomingPairing),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(peerName),
          const SizedBox(height: FiraSpacing.sm),
          Text(l10n.connectIncomingPairingBody),
          const SizedBox(height: FiraSpacing.lg),
          Center(
            child: SelectableText(
              code,
              style: Theme.of(context).textTheme.displaySmall?.copyWith(
                letterSpacing: 10,
                fontWeight: FontWeight.w700,
                color: colors.cinemaCyan,
              ),
            ),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: onClose,
          child: Text(l10n.connectClose),
        ),
      ],
    );
  }
}
