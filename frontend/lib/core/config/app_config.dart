import 'platform_helper.dart';

/// Compile-time and runtime configuration for the Apex client.
/// Override at release build time using `--dart-define`:
///   `--dart-define=APEX_API_BASE_URL=https://api.yourdomain.com`
///   `--dart-define=APEX_RELEASE_PUBLIC_KEY=base64-raw-32byte-ed25519-key`
///   `--dart-define=APEX_APP_VERSION=1.0.3`
class AppConfig {
  static const String apiBaseUrl = String.fromEnvironment(
    'APEX_API_BASE_URL',
    defaultValue: 'http://localhost:3000',
  );

  static const String defaultAppVersion = String.fromEnvironment(
    'APEX_APP_VERSION',
    defaultValue: '1.1.2',
  );

  static String get appVersion => defaultAppVersion;

  /// Raw 32-byte Ed25519 public key encoded as Base64 for release manifest verification.
  static const String releasePublicKeyBase64 = String.fromEnvironment(
    'APEX_RELEASE_PUBLIC_KEY',
    defaultValue: '',
  );

  static String get platformName => PlatformHelper.platformName;
}
