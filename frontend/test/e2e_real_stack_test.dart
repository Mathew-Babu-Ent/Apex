import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import '../integration_test/real_stack_e2e_suite.dart';

const bool _runLiveE2E = bool.fromEnvironment('APEX_E2E_LIVE', defaultValue: false);

void main() {
  if (!_runLiveE2E) {
    test('Real-stack live E2E runner (skipped unless -D APEX_E2E_LIVE=true)', () {
      expect(true, isTrue);
    });
    return;
  }

  LiveTestWidgetsFlutterBinding.ensureInitialized();

  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(
    const MethodChannel('plugins.flutter.io/path_provider'),
    (call) async => Directory.systemTemp.path,
  );
  messenger.setMockMethodCallHandler(
    const MethodChannel('dev.fluttercommunity.plus/package_info'),
    (call) async => {
      'appName': 'Apex',
      'packageName': 'bh.apex.pos',
      'version': '1.2.1',
      'buildNumber': '10',
    },
  );
  messenger.setMockMethodCallHandler(
    const MethodChannel('dev.fluttercommunity.plus/connectivity'),
    (call) async => ['wifi'],
  );

  registerApexRealStackE2ETests();
}
