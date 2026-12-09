import 'dart:ui';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'tracing_http_client.dart';

/// Global Flutter framework + async zone error trap for E2E steps.
class ErrorTrap {
  FlutterExceptionHandler? _origFlutterOnError;
  ErrorCallback? _origPlatformOnError;
  bool _installed = false;

  final List<String> trappedFlutterErrors = [];
  final List<String> trappedAsyncErrors = [];

  void install() {
    if (_installed) return;
    _installed = true;
    _origFlutterOnError = FlutterError.onError;
    _origPlatformOnError = PlatformDispatcher.instance.onError;

    FlutterError.onError = (FlutterErrorDetails details) {
      final msg = details.exceptionAsString();
      trappedFlutterErrors.add(msg);
      _origFlutterOnError?.call(details);
    };

    PlatformDispatcher.instance.onError = (Object error, StackTrace stack) {
      trappedAsyncErrors.add('$error\n$stack');
      if (_origPlatformOnError != null) {
        return _origPlatformOnError!(error, stack);
      }
      return false;
    };
  }

  void uninstall() {
    if (!_installed) return;
    FlutterError.onError = _origFlutterOnError;
    PlatformDispatcher.instance.onError = _origPlatformOnError;
    _installed = false;
  }

  void clear() {
    trappedFlutterErrors.clear();
    trappedAsyncErrors.clear();
  }

  void assertZeroTrappedErrors(
    String stepName, {
    TracingHttpClient? httpTracer,
    bool failOnUnexpected4xx = false,
  }) {
    final issues = <String>[];
    if (trappedFlutterErrors.isNotEmpty) {
      issues.add('Flutter errors (${trappedFlutterErrors.length}): ${trappedFlutterErrors.first}');
    }
    if (trappedAsyncErrors.isNotEmpty) {
      issues.add('Uncaught async errors (${trappedAsyncErrors.length}): ${trappedAsyncErrors.first}');
    }
    if (httpTracer != null && httpTracer.trapped5xx.isNotEmpty) {
      final first = httpTracer.trapped5xx.first;
      issues.add('HTTP 5xx (${httpTracer.trapped5xx.length}): ${first.method} ${first.url} -> ${first.statusCode}');
    }
    if (failOnUnexpected4xx && httpTracer != null && httpTracer.trapped4xx.isNotEmpty) {
      final first = httpTracer.trapped4xx.first;
      issues.add('Unexpected HTTP 4xx (${httpTracer.trapped4xx.length}): ${first.method} ${first.url} -> ${first.statusCode}');
    }
    if (issues.isNotEmpty) {
      throw TestFailure('[$stepName] Trapped runtime error(s):\n${issues.join("\n")}');
    }
  }
}
