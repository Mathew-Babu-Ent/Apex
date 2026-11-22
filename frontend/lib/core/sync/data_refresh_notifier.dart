import 'package:flutter/foundation.dart';

/// Domains that can be reactively invalidated and re-queried across modules.
enum RefreshDomain {
  invoices,
  customers,
  accounting,
  journals,
  sales,
  purchases,
  expenses,
  inventory,
  dashboard,
  all,
}

/// Global event bus notifier for reactive 0-click updates across screens.
/// Eliminates the need for manual "Refresh" buttons.
class DataRefreshNotifier extends ChangeNotifier {
  static final DataRefreshNotifier instance = DataRefreshNotifier._();
  DataRefreshNotifier._();

  RefreshDomain? _lastDomain;
  DateTime _lastTimestamp = DateTime.now();

  RefreshDomain? get lastDomain => _lastDomain;
  DateTime get lastTimestamp => _lastTimestamp;

  void notify(RefreshDomain domain) {
    _lastDomain = domain;
    _lastTimestamp = DateTime.now();
    notifyListeners();
  }
}

/// Global convenience accessor
final dataRefreshNotifier = DataRefreshNotifier.instance;
