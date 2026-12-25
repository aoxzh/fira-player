// Private / NSFW Vault PIN unlock and set/change dialog (Obsidian Cinema).

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../bridge/fira_core_service.dart';
import '../../bridge/fira_nsfw_bridge_ext.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../theme/theme.dart';
import '../../widgets/fira_adaptive_sheet.dart';

/// Operation mode for [NsfwPinDialog].
enum NsfwPinDialogMode {
  /// Prompts the user for the existing Vault PIN and verifies it via Rust core.
  unlock,

  /// Sets, changes, or clears the Vault PIN via Rust core.
  setPin,
}

/// Shows the Obsidian Cinema adaptive Vault PIN dialog.
///
/// Returns `true` when unlocked or when PIN settings were updated, and `null`
/// or `false` when cancelled.
Future<bool?> showNsfwPinDialog(
  BuildContext context, {
  NsfwPinDialogMode mode = NsfwPinDialogMode.unlock,
  bool hasExistingPin = false,
}) => showFiraAdaptiveDialog<bool>(
  context: context,
  barrierDismissible: true,
  builder: (_) => NsfwPinDialog(
    mode: mode,
    hasExistingPin: hasExistingPin,
  ),
);

/// Adaptive dialog for unlocking the Private Vault or setting/changing its PIN.
class NsfwPinDialog extends ConsumerStatefulWidget {
  const NsfwPinDialog({
    super.key,
    this.mode = NsfwPinDialogMode.unlock,
    this.hasExistingPin = false,
  });

  final NsfwPinDialogMode mode;
  final bool hasExistingPin;

  @override
  ConsumerState<NsfwPinDialog> createState() => _NsfwPinDialogState();
}

class _NsfwPinDialogState extends ConsumerState<NsfwPinDialog> {
  final TextEditingController _pinController = TextEditingController();
  final TextEditingController _confirmController = TextEditingController();
  final FocusNode _confirmFocusNode = FocusNode();

  bool _submitting = false;
  String? _errorMessage;

  @override
  void dispose() {
    _pinController.dispose();
    _confirmController.dispose();
    _confirmFocusNode.dispose();
    super.dispose();
  }

  bool get _isSetMode => widget.mode == NsfwPinDialogMode.setPin;

  Future<void> _submit() async {
    if (_submitting) return;
    final l10n = AppLocalizations.of(context);
    final pin = _pinController.text.trim();

    if (pin.isEmpty) {
      setState(() => _errorMessage = l10n.nsfwPinErrorEmpty);
      return;
    }

    if (_isSetMode) {
      if (pin.length < 4) {
        setState(() => _errorMessage = l10n.nsfwPinErrorTooShort);
        return;
      }
      final confirm = _confirmController.text.trim();
      if (confirm != pin) {
        setState(() => _errorMessage = l10n.nsfwPinErrorMismatch);
        return;
      }
    }

    setState(() {
      _submitting = true;
      _errorMessage = null;
    });

    try {
      final core = ref.read(firaCoreProvider);
      if (_isSetMode) {
        await core.setNsfwVaultPin(pin);
        if (!mounted) return;
        Navigator.of(context).pop(true);
      } else {
        final verified = await core.verifyNsfwVaultPin(pin);
        if (!mounted) return;
        if (verified) {
          Navigator.of(context).pop(true);
        } else {
          setState(() {
            _submitting = false;
            _errorMessage = l10n.nsfwPinErrorIncorrect;
          });
          _pinController.clear();
        }
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _submitting = false;
        _errorMessage = '$e';
      });
    }
  }

  Future<void> _clearPin() async {
    if (_submitting) return;
    setState(() {
      _submitting = true;
      _errorMessage = null;
    });
    try {
      await ref.read(firaCoreProvider).setNsfwVaultPin(null);
      if (!mounted) return;
      Navigator.of(context).pop(true);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _submitting = false;
        _errorMessage = '$e';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = context.firaColors;
    final textTheme = Theme.of(context).textTheme;

    final titleText = _isSetMode
        ? (widget.hasExistingPin
              ? l10n.nsfwPinChangeTitle
              : l10n.nsfwPinSetTitle)
        : l10n.nsfwPinUnlockTitle;

    final subtitleText = _isSetMode
        ? l10n.nsfwPinSetSubtitle
        : l10n.nsfwPinUnlockSubtitle;

    final submitLabel = _isSetMode
        ? l10n.nsfwPinSaveBtn
        : l10n.nsfwPinUnlockBtn;

    final digitFormatters = <TextInputFormatter>[
      FilteringTextInputFormatter.digitsOnly,
      LengthLimitingTextInputFormatter(12),
    ];

    return FiraAdaptiveDialog(
      maxWidth: 420,
      title: Row(
        children: [
          Icon(
            _isSetMode ? Icons.pin_outlined : Icons.lock_outline_rounded,
            size: 22,
            color: colors.onSurface,
          ),
          const SizedBox(width: FiraSpacing.sm),
          Expanded(child: Text(titleText)),
        ],
      ),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              subtitleText,
              style: textTheme.bodySmall?.copyWith(
                color: colors.onSurfaceVariant,
                height: 1.5,
              ),
            ),
            const SizedBox(height: FiraSpacing.lg),
            TextField(
              key: const Key('nsfw_pin_input'),
              controller: _pinController,
              autofocus: true,
              obscureText: true,
              enableSuggestions: false,
              autocorrect: false,
              keyboardType: TextInputType.number,
              textInputAction: _isSetMode
                  ? TextInputAction.next
                  : TextInputAction.done,
              inputFormatters: digitFormatters,
              onChanged: (_) {
                if (_errorMessage != null) {
                  setState(() => _errorMessage = null);
                }
              },
              onSubmitted: (_) {
                if (_isSetMode) {
                  _confirmFocusNode.requestFocus();
                } else {
                  _submit();
                }
              },
              decoration: InputDecoration(
                labelText: _isSetMode
                    ? l10n.nsfwPinNewFieldLabel
                    : l10n.nsfwPinFieldLabel,
                hintText: '••••',
                prefixIcon: const Icon(Icons.password_rounded, size: 18),
              ),
            ),
            if (_isSetMode) ...[
              const SizedBox(height: FiraSpacing.md),
              TextField(
                key: const Key('nsfw_pin_confirm_input'),
                controller: _confirmController,
                focusNode: _confirmFocusNode,
                obscureText: true,
                enableSuggestions: false,
                autocorrect: false,
                keyboardType: TextInputType.number,
                textInputAction: TextInputAction.done,
                inputFormatters: digitFormatters,
                onChanged: (_) {
                  if (_errorMessage != null) {
                    setState(() => _errorMessage = null);
                  }
                },
                onSubmitted: (_) => _submit(),
                decoration: InputDecoration(
                  labelText: l10n.nsfwPinConfirmFieldLabel,
                  hintText: '••••',
                  prefixIcon: const Icon(Icons.verified_user_outlined, size: 18),
                ),
              ),
            ],
            if (_errorMessage != null) ...[
              const SizedBox(height: FiraSpacing.md),
              FiraSurfaceCard(
                key: const Key('nsfw_pin_error'),
                isError: true,
                padding: const EdgeInsets.symmetric(
                  horizontal: FiraSpacing.md,
                  vertical: FiraSpacing.sm,
                ),
                child: Row(
                  children: [
                    Icon(
                      Icons.error_outline_rounded,
                      size: 16,
                      color: colors.danger,
                    ),
                    const SizedBox(width: FiraSpacing.sm),
                    Expanded(
                      child: Text(
                        _errorMessage!,
                        style: textTheme.bodySmall?.copyWith(
                          color: colors.danger,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
      actions: [
        if (_isSetMode && widget.hasExistingPin)
          TextButton(
            key: const Key('nsfw_pin_clear_btn'),
            onPressed: _submitting ? null : _clearPin,
            style: TextButton.styleFrom(foregroundColor: colors.danger),
            child: Text(l10n.nsfwPinRemoveBtn),
          ),
        TextButton(
          key: const Key('nsfw_pin_cancel_btn'),
          onPressed: _submitting ? null : () => Navigator.of(context).pop(false),
          child: Text(l10n.connectCancel),
        ),
        FilledButton(
          key: const Key('nsfw_pin_submit_btn'),
          onPressed: _submitting ? null : _submit,
          child: _submitting
              ? const SizedBox.square(
                  dimension: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : Text(submitLabel),
        ),
      ],
    );
  }
}
