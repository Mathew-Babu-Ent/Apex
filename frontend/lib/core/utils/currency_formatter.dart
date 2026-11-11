import 'package:intl/intl.dart';

/// Apex standard 3-decimal currency formatter.
/// Strictly utilizes 3 decimal places for high-precision accounting.
class CurrencyFormatter {
  static final NumberFormat _bhdFormat = NumberFormat('#,##0.000', 'en_US');
  static final NumberFormat _compactFormat = NumberFormat.compact(locale: 'en_US');

  /// Formats amount to "BHD 105.000"
  static String formatBHD(double amount, {bool includeSymbol = true}) {
    final formatted = _bhdFormat.format(amount);
    return includeSymbol ? 'BHD $formatted' : formatted;
  }

  /// Compact for large KPI cards: "BHD 24.8K"
  static String formatCompact(double amount) {
    return 'BHD ${_compactFormat.format(amount)}';
  }

  /// Percentage formatter for margins & taxes
  static String formatPercent(double percent) {
    return '${percent.toStringAsFixed(1)}%';
  }
}
