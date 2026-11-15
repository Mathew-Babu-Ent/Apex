import 'package:flutter/material.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_typography.dart';

/// Modal dialog for quick 1-second 4-digit Cashier PIN authentication offline.
class OfflinePinDialog extends StatefulWidget {
  final String title;
  final String subtitle;
  final Future<bool> Function(String pin) onValidatePin;

  const OfflinePinDialog({
    super.key,
    this.title = 'Cashier Quick Unlock',
    this.subtitle = 'Enter 4-digit PIN to unlock register offline',
    required this.onValidatePin,
  });

  @override
  State<OfflinePinDialog> createState() => _OfflinePinDialogState();
}

class _OfflinePinDialogState extends State<OfflinePinDialog> {
  String _pin = '';
  bool _isChecking = false;
  String? _errorMessage;

  void _onDigitPressed(String digit) {
    if (_pin.length < 4 && !_isChecking) {
      setState(() {
        _pin += digit;
        _errorMessage = null;
      });
      if (_pin.length == 4) {
        _submitPin();
      }
    }
  }

  void _onBackspacePressed() {
    if (_pin.isNotEmpty && !_isChecking) {
      setState(() {
        _pin = _pin.substring(0, _pin.length - 1);
        _errorMessage = null;
      });
    }
  }

  void _onClearPressed() {
    if (!_isChecking) {
      setState(() {
        _pin = '';
        _errorMessage = null;
      });
    }
  }

  Future<void> _submitPin() async {
    setState(() => _isChecking = true);
    final isValid = await widget.onValidatePin(_pin);
    if (!mounted) return;

    if (isValid) {
      Navigator.of(context).pop(true);
    } else {
      setState(() {
        _pin = '';
        _isChecking = false;
        _errorMessage = 'Invalid PIN. Please try again.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      backgroundColor: AppColors.surface,
      child: Container(
        width: 320,
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 20),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 48,
                height: 48,
                decoration: const BoxDecoration(
                  color: AppColors.primaryAccentLight,
                  shape: BoxShape.circle,
                ),
                child: const Icon(Icons.lock_outline, color: AppColors.primaryAccent, size: 26),
              ),
              const SizedBox(height: 12),
              Text(widget.title, style: AppTypography.cardHeading, textAlign: TextAlign.center),
              const SizedBox(height: 4),
              Text(widget.subtitle, style: AppTypography.bodySecondary, textAlign: TextAlign.center),
              const SizedBox(height: 16),

              // PIN Dots Indicator
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: List.generate(4, (index) {
                  final isFilled = index < _pin.length;
                  return Container(
                    margin: const EdgeInsets.symmetric(horizontal: 8),
                    width: 14,
                    height: 14,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: isFilled ? AppColors.primaryAccent : Colors.transparent,
                      border: Border.all(
                        color: isFilled ? AppColors.primaryAccent : AppColors.border,
                        width: 2,
                      ),
                    ),
                  );
                }),
              ),

              if (_errorMessage != null) ...[
                const SizedBox(height: 10),
                Text(
                  _errorMessage!,
                  style: AppTypography.metadata.copyWith(color: AppColors.danger, fontWeight: FontWeight.w600),
                ),
              ],

              const SizedBox(height: 16),

              // Keypad Grid (1-9, Clear, 0, Backspace)
              SizedBox(
                width: 220,
                child: Column(
                  children: [
                    for (var row = 0; row < 3; row++)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 10),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            for (var col = 1; col <= 3; col++)
                              _buildKeyButton('${row * 3 + col}'),
                          ],
                        ),
                      ),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        _buildActionKey(
                          icon: Icons.clear,
                          label: 'C',
                          onTap: _onClearPressed,
                        ),
                        _buildKeyButton('0'),
                        _buildActionKey(
                          icon: Icons.backspace_outlined,
                          onTap: _onBackspacePressed,
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildKeyButton(String digit) {
    return InkWell(
      onTap: () => _onDigitPressed(digit),
      borderRadius: BorderRadius.circular(28),
      child: Container(
        width: 56,
        height: 56,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: AppColors.surfaceSubtle,
          shape: BoxShape.circle,
          border: Border.all(color: AppColors.borderSubtle),
        ),
        child: Text(
          digit,
          style: AppTypography.cardHeading.copyWith(fontSize: 20, fontWeight: FontWeight.w600),
        ),
      ),
    );
  }

  Widget _buildActionKey({IconData? icon, String? label, required VoidCallback onTap}) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(28),
      child: Container(
        width: 56,
        height: 56,
        alignment: Alignment.center,
        decoration: const BoxDecoration(
          shape: BoxShape.circle,
        ),
        child: icon != null
            ? Icon(icon, size: 20, color: AppColors.secondaryText)
            : Text(label ?? '', style: AppTypography.cardHeading.copyWith(color: AppColors.secondaryText)),
      ),
    );
  }
}
