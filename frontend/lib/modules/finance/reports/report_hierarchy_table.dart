import 'package:flutter/material.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_typography.dart';

class ReportTableColumnDef {
  final String label;
  final double width;
  final bool isNumeric;

  const ReportTableColumnDef({
    required this.label,
    this.width = 128,
    this.isNumeric = true,
  });
}

class ReportSummaryLine {
  final String label;
  final List<String> values;
  final bool isGrandTotal;
  final Color? highlightColor;

  const ReportSummaryLine({
    required this.label,
    required this.values,
    this.isGrandTotal = false,
    this.highlightColor,
  });
}

/// Renders an expandable/collapsible `AccountGroup` hierarchy table with clickable
/// ledger rows and live client-side search filtering (preserving server-computed totals).
class ReportHierarchyTable extends StatefulWidget {
  final List<Map<String, dynamic>> rootNodes;
  final List<ReportTableColumnDef> numericColumns;
  final List<String> Function(Map<String, dynamic> node, bool isGroup) cellBuilder;
  final String searchQuery;
  final void Function(Map<String, dynamic> accountLeaf)? onAccountTap;
  final List<ReportSummaryLine> summaryLines;
  final String emptyMessage;

  const ReportHierarchyTable({
    super.key,
    required this.rootNodes,
    required this.numericColumns,
    required this.cellBuilder,
    this.searchQuery = '',
    this.onAccountTap,
    this.summaryLines = const [],
    this.emptyMessage = 'No accounts match the current filters.',
  });

  @override
  State<ReportHierarchyTable> createState() => _ReportHierarchyTableState();
}

class _ReportHierarchyTableState extends State<ReportHierarchyTable> {
  final Set<String> _collapsedGroupIds = {};

  void _toggleGroup(String id) {
    setState(() {
      if (_collapsedGroupIds.contains(id)) {
        _collapsedGroupIds.remove(id);
      } else {
        _collapsedGroupIds.add(id);
      }
    });
  }

  void _collectAllIds(List<Map<String, dynamic>> nodes, Set<String> out) {
    for (final n in nodes) {
      final id = n['id']?.toString() ?? '';
      if (id.isNotEmpty) out.add(id);
      final children = (n['children'] as List?)?.cast<Map<String, dynamic>>() ?? const [];
      _collectAllIds(children, out);
    }
  }

  bool _nodeMatchesSearch(Map<String, dynamic> node, String q) {
    if (q.isEmpty) return true;
    final name = (node['name']?.toString() ?? '').toLowerCase();
    final code = (node['code']?.toString() ?? '').toLowerCase();
    if (name.contains(q) || code.contains(q)) return true;

    final accounts = (node['accounts'] as List?)?.cast<Map<String, dynamic>>() ?? const [];
    for (final a in accounts) {
      final an = (a['name']?.toString() ?? '').toLowerCase();
      final ac = (a['code']?.toString() ?? '').toLowerCase();
      if (an.contains(q) || ac.contains(q)) return true;
    }
    final children = (node['children'] as List?)?.cast<Map<String, dynamic>>() ?? const [];
    for (final c in children) {
      if (_nodeMatchesSearch(c, q)) return true;
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    final q = widget.searchQuery.trim().toLowerCase();
    final rows = <Widget>[];

    void walkGroup(Map<String, dynamic> group, int depth) {
      if (!_nodeMatchesSearch(group, q)) return;

      final id = group['id']?.toString() ?? '';
      final isCollapsed = q.isEmpty && _collapsedGroupIds.contains(id);
      final cells = widget.cellBuilder(group, true);

      rows.add(
        InkWell(
          onTap: () => _toggleGroup(id),
          child: Container(
            color: depth == 0
                ? AppColors.primaryAccent.withValues(alpha: 0.05)
                : AppColors.primaryBackground.withValues(alpha: 0.55),
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            child: Row(
              children: [
                Expanded(
                  child: Padding(
                    padding: EdgeInsets.only(left: depth * 18.0),
                    child: Row(
                      children: [
                        Icon(
                          isCollapsed ? Icons.chevron_right_rounded : Icons.expand_more_rounded,
                          size: 18,
                          color: AppColors.secondaryText,
                        ),
                        const SizedBox(width: 6),
                        if (group['code'] != null) ...[
                          Text(
                            group['code'].toString(),
                            style: AppTypography.metadata.copyWith(
                              fontWeight: FontWeight.w600,
                              color: AppColors.secondaryText,
                            ),
                          ),
                          const SizedBox(width: 8),
                        ],
                        Expanded(
                          child: Text(
                            group['name']?.toString() ?? 'Group',
                            style: depth == 0
                                ? AppTypography.tableHeader.copyWith(fontSize: 13.5)
                                : AppTypography.tableHeader,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                ...List.generate(widget.numericColumns.length, (i) {
                  final col = widget.numericColumns[i];
                  final val = i < cells.length ? cells[i] : '';
                  return SizedBox(
                    width: col.width,
                    child: Text(
                      val,
                      textAlign: TextAlign.right,
                      style: AppTypography.tableHeader.copyWith(
                        color: depth == 0 ? AppColors.primaryAccent : AppColors.primaryText,
                      ),
                    ),
                  );
                }),
              ],
            ),
          ),
        ),
      );
      rows.add(const Divider(height: 1, color: AppColors.border));

      if (isCollapsed) return;

      final children = (group['children'] as List?)?.cast<Map<String, dynamic>>() ?? const [];
      for (final child in children) {
        walkGroup(child, depth + 1);
      }

      final accounts = (group['accounts'] as List?)?.cast<Map<String, dynamic>>() ?? const [];
      for (final acc in accounts) {
        final an = (acc['name']?.toString() ?? '').toLowerCase();
        final ac = (acc['code']?.toString() ?? '').toLowerCase();
        if (q.isNotEmpty && !an.contains(q) && !ac.contains(q)) continue;

        final accCells = widget.cellBuilder(acc, false);
        rows.add(
          InkWell(
            onTap: widget.onAccountTap == null ? null : () => widget.onAccountTap!(acc),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
              child: Row(
                children: [
                  Expanded(
                    child: Padding(
                      padding: EdgeInsets.only(left: (depth + 1) * 18.0 + 24),
                      child: Row(
                        children: [
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                            decoration: BoxDecoration(
                              color: AppColors.primaryBackground,
                              borderRadius: BorderRadius.circular(4),
                              border: Border.all(color: AppColors.border),
                            ),
                            child: Text(
                              acc['code']?.toString() ?? '',
                              style: AppTypography.metadata.copyWith(fontWeight: FontWeight.w600),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              acc['name']?.toString() ?? '',
                              style: AppTypography.body.copyWith(
                                color: widget.onAccountTap != null
                                    ? AppColors.primaryAccent
                                    : AppColors.primaryText,
                                decoration: widget.onAccountTap != null
                                    ? TextDecoration.underline
                                    : null,
                                decorationColor: AppColors.primaryAccent.withValues(alpha: 0.35),
                              ),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  ...List.generate(widget.numericColumns.length, (i) {
                    final col = widget.numericColumns[i];
                    final val = i < accCells.length ? accCells[i] : '';
                    return SizedBox(
                      width: col.width,
                      child: Text(
                        val,
                        textAlign: TextAlign.right,
                        style: AppTypography.body,
                      ),
                    );
                  }),
                ],
              ),
            ),
          ),
        );
        rows.add(const Divider(height: 1, color: AppColors.border));
      }
    }

    for (final root in widget.rootNodes) {
      walkGroup(root, 0);
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final colsWidth = widget.numericColumns.fold<double>(0, (sum, c) => sum + c.width);
        final minWidth = colsWidth + 320;
        final tableWidth = constraints.maxWidth > minWidth ? constraints.maxWidth : minWidth;

        return SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: SizedBox(
            width: tableWidth,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Expand / Collapse Bar + Column Header
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                  decoration: BoxDecoration(
                    color: AppColors.primaryBackground,
                    borderRadius: const BorderRadius.vertical(top: Radius.circular(10)),
                    border: Border.all(color: AppColors.border),
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Row(
                          children: [
                            Text('Account', style: AppTypography.tableHeader),
                            const SizedBox(width: 12),
                            Flexible(
                              child: TextButton.icon(
                                style: TextButton.styleFrom(
                                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                                  minimumSize: Size.zero,
                                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                ),
                                onPressed: () {
                                  setState(() {
                                    if (_collapsedGroupIds.isEmpty) {
                                      _collectAllIds(widget.rootNodes, _collapsedGroupIds);
                                    } else {
                                      _collapsedGroupIds.clear();
                                    }
                                  });
                                },
                                icon: Icon(
                                  _collapsedGroupIds.isEmpty ? Icons.unfold_less : Icons.unfold_more,
                                  size: 16,
                                ),
                                label: Text(
                                  _collapsedGroupIds.isEmpty ? 'Collapse All' : 'Expand All',
                                  style: AppTypography.metadata,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      ...widget.numericColumns.map(
                        (col) => SizedBox(
                          width: col.width,
                          child: Text(
                            col.label,
                            textAlign: TextAlign.right,
                            style: AppTypography.tableHeader,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                Container(
                  decoration: const BoxDecoration(
                    border: Border(
                      left: BorderSide(color: AppColors.border),
                      right: BorderSide(color: AppColors.border),
                      bottom: BorderSide(color: AppColors.border),
                    ),
                    borderRadius: BorderRadius.vertical(bottom: Radius.circular(10)),
                  ),
                  child: rows.isEmpty
                      ? Padding(
                          padding: const EdgeInsets.all(32),
                          child: Center(
                            child: Text(
                              widget.emptyMessage,
                              style: AppTypography.body.copyWith(color: AppColors.secondaryText),
                            ),
                          ),
                        )
                      : Column(
                          children: [
                            ...rows,
                            for (final s in widget.summaryLines)
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                                decoration: BoxDecoration(
                                  color: s.isGrandTotal
                                      ? (s.highlightColor ?? AppColors.primaryAccent).withValues(alpha: 0.09)
                                      : AppColors.primaryBackground,
                                  border: Border(
                                    top: BorderSide(
                                      color: s.isGrandTotal
                                          ? (s.highlightColor ?? AppColors.primaryAccent)
                                          : AppColors.border,
                                      width: s.isGrandTotal ? 1.5 : 1,
                                    ),
                                  ),
                                ),
                                child: Row(
                                  children: [
                                    Expanded(
                                      child: Text(
                                        s.label,
                                        style: s.isGrandTotal
                                            ? AppTypography.cardHeading.copyWith(
                                                color: s.highlightColor ?? AppColors.primaryAccent,
                                              )
                                            : AppTypography.tableHeader,
                                      ),
                                    ),
                                    ...List.generate(widget.numericColumns.length, (i) {
                                      final col = widget.numericColumns[i];
                                      final val = i < s.values.length ? s.values[i] : '';
                                      return SizedBox(
                                        width: col.width,
                                        child: Text(
                                          val,
                                          textAlign: TextAlign.right,
                                          style: s.isGrandTotal
                                              ? AppTypography.cardHeading.copyWith(
                                                  color: s.highlightColor ?? AppColors.primaryAccent,
                                                )
                                              : AppTypography.tableHeader,
                                        ),
                                      );
                                    }),
                                  ],
                                ),
                              ),
                          ],
                        ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
