import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import '../theme/app_colors.dart';

enum BadgeVariant {
  success,
  warning,
  danger,
  information,
  neutral,
}

/// Status Badge adhering to Section 3.1 & 3.4 of the Blueprint.
/// Never uses color alone to communicate status; pairs restrained background with clear typography.
class StatusBadge extends StatelessWidget {
  final String label;
  final BadgeVariant variant;
  final IconData? icon;

  const StatusBadge({
    super.key,
    required this.label,
    required this.variant,
    this.icon,
  });

  factory StatusBadge.fromStatus(String status) {
    final lower = status.toLowerCase();
    if (['paid', 'active', 'approved', 'posted', 'completed', 'received'].contains(lower)) {
      return StatusBadge(label: status, variant: BadgeVariant.success, icon: Icons.check_circle_outline);
    } else if (['pending', 'partially paid', 'warning', 'low stock'].contains(lower)) {
      return StatusBadge(label: status, variant: BadgeVariant.warning, icon: Icons.schedule);
    } else if (['failed', 'overdue', 'rejected', 'suspended', 'out of stock', 'cancelled'].contains(lower)) {
      return StatusBadge(label: status, variant: BadgeVariant.danger, icon: Icons.error_outline);
    } else if (['draft', 'ordered', 'review'].contains(lower)) {
      return StatusBadge(label: status, variant: BadgeVariant.information, icon: Icons.edit_note);
    } else {
      return StatusBadge(label: status, variant: BadgeVariant.neutral);
    }
  }

  @override
  Widget build(BuildContext context) {
    Color bg;
    Color border;
    Color text;

    switch (variant) {
      case BadgeVariant.success:
        bg = AppColors.successLight;
        border = AppColors.successBorder;
        text = AppColors.success;
        break;
      case BadgeVariant.warning:
        bg = AppColors.warningLight;
        border = AppColors.warningBorder;
        text = AppColors.warning;
        break;
      case BadgeVariant.danger:
        bg = AppColors.dangerLight;
        border = AppColors.dangerBorder;
        text = AppColors.danger;
        break;
      case BadgeVariant.information:
        bg = AppColors.informationLight;
        border = AppColors.informationBorder;
        text = AppColors.information;
        break;
      case BadgeVariant.neutral:
        bg = AppColors.surfaceSubtle;
        border = AppColors.border;
        text = AppColors.secondaryText;
        break;
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3.5),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(5),
        border: Border.all(color: border, width: 1),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 12, color: text),
            const SizedBox(width: 4),
          ],
          Flexible(
            child: Text(
              label,
              style: GoogleFonts.inter(
                fontSize: 11.5,
                fontWeight: FontWeight.w600,
                color: text,
              ),
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
    );
  }
}
