import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../theme/app_colors.dart';
import '../theme/app_typography.dart';

/// Reusable Google-search style table pagination bar.
/// Displays record ranges ("Showing 1–15 of 45 records"), page controls (< 1 2 3 >),
/// and optional page size selection.
class AppTablePagination extends StatelessWidget {
  final int totalRecords;
  final int pageSize;
  final int currentPage; // 1-based index
  final ValueChanged<int> onPageChanged;
  final List<int>? pageSizeOptions;
  final ValueChanged<int>? onPageSizeChanged;

  const AppTablePagination({
    super.key,
    required this.totalRecords,
    required this.pageSize,
    required this.currentPage,
    required this.onPageChanged,
    this.pageSizeOptions,
    this.onPageSizeChanged,
  });

  int get totalPages => totalRecords == 0 ? 1 : (totalRecords / pageSize).ceil();

  @override
  Widget build(BuildContext context) {
    if (totalRecords == 0) return const SizedBox.shrink();

    final startIndex = (currentPage - 1) * pageSize + 1;
    final endIndex = math.min(currentPage * pageSize, totalRecords);

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      decoration: const BoxDecoration(
        color: AppColors.surface,
        border: Border(top: BorderSide(color: AppColors.border, width: 1)),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          // Left: Showing Range
          Row(
            children: [
              Text(
                'Showing $startIndex–$endIndex of $totalRecords records',
                style: AppTypography.metadata.copyWith(color: AppColors.secondaryText),
              ),
              if (pageSizeOptions != null && onPageSizeChanged != null) ...[
                const SizedBox(width: 16),
                Text('Rows per page:', style: AppTypography.metadata),
                const SizedBox(width: 8),
                DropdownButton<int>(
                  value: pageSize,
                  isDense: true,
                  underline: const SizedBox.shrink(),
                  items: pageSizeOptions!.map((sz) {
                    return DropdownMenuItem<int>(
                      value: sz,
                      child: Text('$sz', style: AppTypography.metadata.copyWith(fontWeight: FontWeight.w600)),
                    );
                  }).toList(),
                  onChanged: (val) {
                    if (val != null) onPageSizeChanged!(val);
                  },
                ),
              ],
            ],
          ),

          // Right: Page navigation pills
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              // Previous Page Button
              IconButton(
                icon: const Icon(Icons.chevron_left, size: 20),
                tooltip: 'Previous Page',
                onPressed: currentPage > 1 ? () => onPageChanged(currentPage - 1) : null,
                color: currentPage > 1 ? AppColors.primaryText : AppColors.mutedText.withValues(alpha: 0.35),
              ),

              // Page Pills
              ..._buildPageNumbers(),

              // Next Page Button
              IconButton(
                icon: const Icon(Icons.chevron_right, size: 20),
                tooltip: 'Next Page',
                onPressed: currentPage < totalPages ? () => onPageChanged(currentPage + 1) : null,
                color: currentPage < totalPages ? AppColors.primaryText : AppColors.mutedText.withValues(alpha: 0.35),
              ),
            ],
          ),
        ],
      ),
    );
  }

  List<Widget> _buildPageNumbers() {
    final pills = <Widget>[];
    const maxVisible = 5;

    int startPage = math.max(1, currentPage - 2);
    int endPage = math.min(totalPages, startPage + maxVisible - 1);

    if (endPage - startPage < maxVisible - 1) {
      startPage = math.max(1, endPage - maxVisible + 1);
    }

    if (startPage > 1) {
      pills.add(_pagePill(1));
      if (startPage > 2) {
        pills.add(const Padding(
          padding: EdgeInsets.symmetric(horizontal: 4),
          child: Text('…', style: TextStyle(color: AppColors.secondaryText)),
        ));
      }
    }

    for (int p = startPage; p <= endPage; p++) {
      pills.add(_pagePill(p));
    }

    if (endPage < totalPages) {
      if (endPage < totalPages - 1) {
        pills.add(const Padding(
          padding: EdgeInsets.symmetric(horizontal: 4),
          child: Text('…', style: TextStyle(color: AppColors.secondaryText)),
        ));
      }
      pills.add(_pagePill(totalPages));
    }

    return pills;
  }

  Widget _pagePill(int page) {
    final isSelected = page == currentPage;
    return InkWell(
      onTap: isSelected ? null : () => onPageChanged(page),
      borderRadius: BorderRadius.circular(6),
      child: Container(
        margin: const EdgeInsets.symmetric(horizontal: 2),
        width: 32,
        height: 32,
        decoration: BoxDecoration(
          color: isSelected ? AppColors.primaryAccent : Colors.transparent,
          borderRadius: BorderRadius.circular(6),
          border: Border.all(
            color: isSelected ? AppColors.primaryAccent : AppColors.border,
            width: 1,
          ),
        ),
        child: Center(
          child: Text(
            '$page',
            style: TextStyle(
              fontSize: 12,
              fontWeight: isSelected ? FontWeight.w700 : FontWeight.w500,
              color: isSelected ? Colors.white : AppColors.primaryText,
            ),
          ),
        ),
      ),
    );
  }
}
