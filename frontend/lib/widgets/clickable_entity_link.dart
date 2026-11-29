import 'package:flutter/material.dart';
import '../core/theme/app_colors.dart';
import '../core/theme/app_typography.dart';
import '../modules/management/customers/customer_360_drawer.dart';

/// Reusable universal clickable link for entities across Apex (Customers, Invoices, Ledgers).
/// Clicking opens the associated drawer or details view without losing screen context.
class ClickableEntityLink extends StatefulWidget {
  final String label;
  final VoidCallback onTap;
  final TextStyle? textStyle;
  final IconData? icon;

  const ClickableEntityLink({
    super.key,
    required this.label,
    required this.onTap,
    this.textStyle,
    this.icon,
  });

  /// Factory constructor for Customer links that open the Customer 360 Drawer.
  factory ClickableEntityLink.customer({
    required BuildContext context,
    required String customerId,
    required String customerName,
    TextStyle? textStyle,
  }) {
    return ClickableEntityLink(
      label: customerName,
      icon: Icons.person_outline,
      textStyle: textStyle,
      onTap: () {
        if (customerId.isNotEmpty) {
          Customer360Drawer.open(context, customerId: customerId, customerName: customerName);
        }
      },
    );
  }

  @override
  State<ClickableEntityLink> createState() => _ClickableEntityLinkState();
}

class _ClickableEntityLinkState extends State<ClickableEntityLink> {
  bool _isHovered = false;

  @override
  Widget build(BuildContext context) {
    final baseStyle = widget.textStyle ?? AppTypography.bodyMedium;
    final linkColor = _isHovered ? AppColors.primaryAccentHover : AppColors.primaryAccent;

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _isHovered = true),
      onExit: (_) => setState(() => _isHovered = false),
      child: GestureDetector(
        onTap: widget.onTap,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            if (widget.icon != null) ...[
              Icon(widget.icon, size: 14, color: linkColor),
              const SizedBox(width: 4),
            ],
            Flexible(
              child: Text(
                widget.label,
                style: baseStyle.copyWith(
                  color: linkColor,
                  fontWeight: FontWeight.w600,
                  decoration: _isHovered ? TextDecoration.underline : TextDecoration.none,
                  decorationColor: linkColor,
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
