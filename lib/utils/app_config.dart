import 'package:flutter/foundation.dart';

class AppConfig {
  static const bool _devModeFlag = bool.fromEnvironment(
    'DEV_MODE',
    defaultValue: false,
  );

  static const String _compiledApiBaseUrl = String.fromEnvironment(
    'API_BASE_URL',
    defaultValue: '',
  );

  static const bool _useLocalServerFlag = bool.fromEnvironment(
    'USE_LOCAL_SERVER',
    defaultValue: false,
  );

  static bool get devMode => kDebugMode || _devModeFlag;
  static bool get useFirebase => !_useLocalServerFlag;

  static String get defaultApiBaseUrl {
    final trimmed = _compiledApiBaseUrl.trim();
    if (trimmed.isNotEmpty) return trimmed;
    return devMode ? 'http://127.0.0.1:3000/api' : 'https://api.fichapet.com/api';
  }

  static bool isValidServerUrl(String url, {bool? devModeOverride}) {
    final trimmed = url.trim();
    if (trimmed.isEmpty) return false;
    final uri = Uri.tryParse(trimmed);
    if (uri == null || !uri.hasAuthority || uri.host.isEmpty) {
      return false;
    }
    final isDev = devModeOverride ?? devMode;
    if (uri.scheme == 'https') return true;
    if (isDev && uri.scheme == 'http') return true;
    return false;
  }
}
