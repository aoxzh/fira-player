// Private / NSFW Vault PIN unlock and set/change dialog (Obsidian Cinema).

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../bridge/fira_core_service.dart';
import '../../bridge/fira_nsfw_bridge_ext.dart';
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
    final zh = Localizations.localeOf(context).languageCode.startsWith('zh');
    final pin = _pinController.text.trim();

    if (pin.isEmpty) {
      setState(() {
        _errorMessage = zh ? '请输入 PIN 码。' : 'Please enter a PIN.';
      });
      return;
    }

    if (_isSetMode) {
      if (pin.length < 4) {
        setState(() {
          _errorMessage = zh
              ? 'PIN 码至少需要 4 位数字。'
              : 'PIN must be at least 4 digits.';
        });
        return;
      }
      final confirm = _confirmController.text.trim();
      if (confirm != pin) {
        setState(() {
          _errorMessage = zh
              ? '两次输入的 PIN 码不一致。'
              : 'PIN entries do not match.';
        });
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
            _errorMessage = zh
                ? 'PIN 码错误，请重试。'
                : 'Incorrect PIN. Please try again.';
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
    final zh = Localizations.localeOf(context).languageCode.startsWith('zh');
    final colors = context.firaColors;
    final textTheme = Theme.of(context).textTheme;

    final titleText = _isSetMode
        ? (widget.hasExistingPin
              ? (zh ? '修改隐私库 PIN 码' : 'Change Vault PIN')
              : (zh ? '设置隐私库 PIN 码' : 'Set Vault PIN'))
        : (zh ? '解锁隐私片库' : 'Unlock Private Vault');

    final subtitleText = _isSetMode
        ? (zh
              ? '设置 4–12 位数字 PIN 码。应用进入后台时隐私片库将自动锁定。'
              : 'Choose a 4–12 digit PIN. The Private Vault locks automatically when the app moves to the background.')
        : (zh
              ? '请输入隐私库 PIN 码以在当前会话中查看内容。'
              : 'Enter your Vault PIN to view private items for this session.');

    final submitLabel = _isSetMode
        ? (zh ? '保存 PIN 码' : 'Save PIN')
        : (zh ? '解锁' : 'Unlock');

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
                    ? (zh ? '新 PIN 码' : 'New PIN')
                    : (zh ? 'PIN 码' : 'Vault PIN'),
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
                  labelText: zh ? '确认 PIN 码' : 'Confirm PIN',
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
            child: Text(zh ? '移除 PIN' : 'Remove PIN'),
          ),
        TextButton(
          key: const Key('nsfw_pin_cancel_btn'),
          onPressed: _submitting ? null : () => Navigator.of(context).pop(false),
          child: Text(zh ? '取消' : 'Cancel'),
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
